// The singing of a song on its own, for the editor's mixer: taken out of the
// song once by the stem model (minutes, only when asked for), kept in a file,
// and from there part of every edit of that song.
//
// Two files. The voice as it is in the song ([voiceStemFor]) goes through all
// that an edit does to the song before the mix, sample for sample in step with
// it (see [timeStretch]), so that song less voice is the song without it. And
// the voice as it sounds in one finished edit ([liveVoiceFor]), for the
// editor's live sound and its waveform ([liveVoiceEnvelopeFor]).

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../clean/clean_stems.dart';
import 'zaag_stretch.dart' show FastFft;

/// Takes the voice out of a song (interleaved stereo at [stemSampleRate]):
/// as long as that. A top-level function, as it runs in the background.
typedef VoiceSeparator =
    Future<Float32List> Function(
      Float32List stereo, {
      required String exe,
      required String model,
      void Function(double done)? progress,
      void Function(int pid, bool running)? onPid,
    });

/// The voice as the stem model hears it.
Future<Float32List> separateVoice(
  Float32List stereo, {
  required String exe,
  required String model,
  void Function(double done)? progress,
  void Function(int pid, bool running)? onPid,
}) async {
  final m = await HelperStemModel.start(exe, model, onPid: onPid);
  var ok = false;
  try {
    final stems = await separateStems(stereo, m, progress: progress);
    ok = true;
    return stems[Stem.vocals.index];
  } finally {
    ok ? await m.close() : m.kill();
  }
}

/// The voice is saved this much quieter (a peak over full scale stays whole).
const kStemSavedAt = 0.5;

String _hash(String s) {
  var h = 0x811c9dc5, g = 0x01000193;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
    g = ((g + c) * 0x5bd1e995) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0') +
      g.toRadixString(16).padLeft(8, '0');
}

/// Where the voice of the song at [input] is kept in [dir], by its path, size
/// and date; null when there is no such song.
String? voiceStemFor(String input, String dir) {
  try {
    final s = File(input).statSync();
    if (s.type != FileSystemEntityType.file) return null;
    final key =
        '${input.toLowerCase()}|${s.size}|${s.modified.millisecondsSinceEpoch}';
    return '$dir${Platform.pathSeparator}voice-${_hash(key)}.flac';
  } catch (_) {
    return null;
  }
}

String _beside(String bed, String end) {
  final dot = bed.lastIndexOf('.');
  return '${dot < 0 ? bed : bed.substring(0, dot)}$end';
}

/// The voice as it sounds in the edit whose live file is [bed].
String liveVoiceFor(String bed) => _beside(bed, '.voice.flac');

/// Its loudness, for drawing.
String liveVoiceEnvelopeFor(String bed) => _beside(bed, '.voice.env');

/// The edit whose live file is [bed] without its mixer (only for one with a
/// mixer): the live sound tells by it how loud its kicks are.
String livePlainFor(String bed) => _beside(bed, '.plain.mp3');

/// Whether [file] is there and was made for the live file [bed] that is there
/// now (or, without one, for the [output] itself).
bool madeAfter(String file, String bed, String output) {
  try {
    final f = File(file);
    if (!f.existsSync()) return false;
    final of = File(bed).existsSync() ? File(bed) : File(output);
    return !of.existsSync() ||
        !f.lastModifiedSync().isBefore(
          of.lastModifiedSync().subtract(const Duration(seconds: 2)),
        );
  } catch (_) {
    return false;
  }
}

/// Deletes what belongs to the live file [bed] and to an edit before this one.
void dropLiveExtras(String bed) {
  for (final p in [
    liveVoiceFor(bed),
    liveVoiceEnvelopeFor(bed),
    livePlainFor(bed),
  ]) {
    try {
      final f = File(p);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {
      // in use: it is older than the live file, and not taken for this one's
    }
  }
}

/// The middle of [stereo].
Float32List middleOf(Float32List stereo) {
  final out = Float32List(stereo.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = 0.5 * (stereo[2 * i] + stereo[2 * i + 1]);
  }
  return out;
}

/// [voice] (interleaved stereo) as it sounds in the finished edit [mixed],
/// which was made of a song whose middle is [song], the voice in it. What the
/// mix did to the song at a moment and a pitch is read by holding the two
/// against each other, and done to the voice.
Float32List voiceInMix(Float32List voice, Float32List song, Float32List mixed) {
  const size = 2048, hop = size ~/ 4, half = size ~/ 2;
  // (Over so much around each bin of each frame: the kicks and the drums that
  // are only in the mix say nothing about the song, and even out.)
  const near = 2, wide = 4;
  final frames = math.min(
    voice.length ~/ 2,
    math.min(song.length, mixed.length ~/ 2),
  );
  final out = Float32List(voice.length);
  if (frames < size) return out;
  final fft = FastFft(size);
  final win = Float64List.fromList([
    for (var i = 0; i < size; i++)
      math.sqrt(0.5 - 0.5 * math.cos(2 * math.pi * i / size)),
  ]);
  final re = Float64List(size), im = Float64List(size);
  const bins = half + 1;
  final count = (frames + size) ~/ hop;
  // The last frames of the products, in a ring.
  const keep = 2 * near + 1;
  final cross = [for (var k = 0; k < keep; k++) Float64List(bins)];
  final turned = [for (var k = 0; k < keep; k++) Float64List(bins)];
  final power = [for (var k = 0; k < keep; k++) Float64List(bins)];
  final sr = Float64List(bins), si = Float64List(bins), sp = Float64List(bins);
  double at(Float32List x, int i) => i >= 0 && i < x.length ? x[i] : 0;
  void read(int f) {
    final r = cross[f % keep], q = turned[f % keep], p = power[f % keep];
    if (f >= count) {
      r.fillRange(0, bins, 0);
      q.fillRange(0, bins, 0);
      p.fillRange(0, bins, 0);
      return;
    }
    // (Both in one transform: the song real, the mix imaginary.)
    final s = f * hop - half;
    for (var i = 0; i < size; i++) {
      re[i] = at(song, s + i) * win[i];
      im[i] =
          0.5 * (at(mixed, 2 * (s + i)) + at(mixed, 2 * (s + i) + 1)) * win[i];
    }
    fft.run(re, im);
    for (var b = 0; b < bins; b++) {
      final n = b == 0 ? 0 : size - b;
      final ar = 0.5 * (re[b] + re[n]), ai = 0.5 * (im[b] - im[n]);
      final br = 0.5 * (im[b] + im[n]), bi = 0.5 * (re[n] - re[b]);
      r[b] = br * ar + bi * ai;
      q[b] = bi * ar - br * ai;
      p[b] = ar * ar + ai * ai;
    }
  }

  for (var f = 0; f < near; f++) {
    read(f);
  }
  final hr = Float64List(size), hi = Float64List(size);
  for (var f = 0; f < count; f++) {
    read(f + near);
    sr.fillRange(0, bins, 0);
    si.fillRange(0, bins, 0);
    sp.fillRange(0, bins, 0);
    for (var k = math.max(0, f - near); k <= f + near; k++) {
      final r = cross[k % keep], q = turned[k % keep], p = power[k % keep];
      for (var b = 0; b < bins; b++) {
        sr[b] += r[b];
        si[b] += q[b];
        sp[b] += p[b];
      }
    }
    // The gain (and turn) of each bin, over its neighbours.
    var r = 0.0, q = 0.0, p = 0.0;
    for (var b = 0; b < wide; b++) {
      r += sr[b];
      q += si[b];
      p += sp[b];
    }
    for (var b = 0; b < bins; b++) {
      if (b + wide < bins) {
        r += sr[b + wide];
        q += si[b + wide];
        p += sp[b + wide];
      }
      if (b - wide - 1 >= 0) {
        r -= sr[b - wide - 1];
        q -= si[b - wide - 1];
        p -= sp[b - wide - 1];
      }
      var x = p <= 1e-9 ? 0.0 : r / p, y = p <= 1e-9 ? 0.0 : q / p;
      final m = math.sqrt(x * x + y * y);
      if (m > 16) {
        x *= 16 / m;
        y *= 16 / m;
      }
      hr[b] = x;
      hi[b] = b == 0 || b == half ? 0 : y;
    }
    final s = f * hop - half;
    var any = false;
    for (var i = 0; i < size; i++) {
      final l = at(voice, 2 * (s + i)), v = at(voice, 2 * (s + i) + 1);
      re[i] = l * win[i];
      im[i] = v * win[i];
      any = any || l != 0 || v != 0;
    }
    if (!any) continue;
    fft.run(re, im);
    for (var b = 0; b < bins; b++) {
      final n = b == 0 ? 0 : size - b;
      final gr = hr[b], gi = hi[b];
      final ar = re[b] * gr - im[b] * gi, ai = re[b] * gi + im[b] * gr;
      final br = re[n] * gr + im[n] * gi, bi = im[n] * gr - re[n] * gi;
      re[b] = ar;
      im[b] = -ai;
      if (n != b) {
        re[n] = br;
        im[n] = -bi;
      }
    }
    fft.run(re, im);
    // (Four windows overlap, squared: they add up to 2.)
    const by = 1 / (2 * size);
    for (var i = math.max(0, -s); i < size && s + i < frames; i++) {
      out[2 * (s + i)] += re[i] * win[i] * by;
      out[2 * (s + i) + 1] -= im[i] * win[i] * by;
    }
  }
  return out;
}

/// Saves the loudness [db] (one value per step of the edit's waveform).
void saveVoiceEnvelope(String path, List<double> db) =>
    File(path).writeAsBytesSync(Float32List.fromList(db).buffer.asUint8List());

/// What [saveVoiceEnvelope] saved; null for nothing.
Float32List? readVoiceEnvelope(String path) {
  try {
    final b = File(path).readAsBytesSync();
    return Uint8List.fromList(b).buffer.asFloat32List(0, b.length ~/ 4);
  } catch (_) {
    return null;
  }
}
