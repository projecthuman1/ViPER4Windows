// Makes the Slow / Hardstyle / Tekk / Oldschool kicks in kicks/ from
// Freesound downloads. Every source below is Creative Commons 0 (public
// domain, checked per sound in each pack's _readme_and_license.txt), so the
// files can ship with the app. Packs:
//   Slow:      CAT-FOX_ALEX "Zaag Kicks Pack"            freesound.org/people/CAT-FOX_ALEX/packs/45367
//   Hardstyle: Harha "Harha's Hardstyle Kicks"          freesound.org/people/Harha/packs/18234
//              Sorinious_Genious "HQ Hardstyle Kicks 1" freesound.org/people/Sorinious_Genious/packs/31497
//              ArcTis "Hardstyle Kicks"                 freesound.org/people/ArcTis/packs/17200
//   Tekk:      KA1 417001, 428541, 433922;
//              smokum "Hardcore kicks"                  freesound.org/people/smokum/packs/7058
//   Oldschool: CAT-FOX_ALEX "Hardstyle Oldshool Kick Ultimate Collection"
//                                                       freesound.org/people/CAT-FOX_ALEX/packs/44301
//              smokum "Hardcore kicks"
//
//   dart run tools/make_kicks.dart <ffmpeg> <folder with the downloads> [out]
//
// Files are found by their Freesound id (the "<id>__user__name" prefix).
// Output: 16-bit 44.1 kHz stereo WAV with nothing but the audio, named
// "<Kind> Kick NN <note>.wav" by the measured tail pitch, peak -0.3 dBFS.
// Slow kicks come from 150-155 BPM zaag kick loops: the first beat, its
// steady tail made longer (whole cycles repeated, crossfaded on cycle
// boundaries) so it fills a 100-128 BPM slowtempo beat.
// Only kicks whose tail rings in octave 1 (32-62 Hz) are used: the app tunes
// by note name and assumes that octave (see kickTuning in zaag_render.dart).

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const sr = 44100;
const names = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];

/// (kind, Freesound id, loop bpm or 0 for a one-shot, max seconds)
final recipes = <(String, int, double, double)>[
  // Slow: zaag kick loops (first beat, tail extended) and one long kick.
  ('Slow', 873711, 155, 1.2), // Zaag Kick 14
  ('Slow', 873949, 155, 1.2), // Zaag Kick 15
  ('Slow', 873950, 155, 1.2),
  ('Slow', 873951, 155, 1.2),
  ('Slow', 878092, 150, 1.2), // Zaag Kick 18
  ('Slow', 878095, 150, 1.2),
  ('Slow', 878106, 150, 1.2), // Zaag Kick 19
  ('Slow', 878107, 150, 1.2),
  ('Slow', 878287, 150, 1.2), // Zaag Kick 20
  ('Slow', 878288, 150, 1.2), // Zaag Kick 21
  ('Slow', 866539, 150, 1.2), // Krach Kick 1
  ('Slow', 851720, 0, 1.4), // Zaag Kick 10 (one long kick)
  // Hardstyle one-shots.
  for (final id in [
    324804, 324805, 324806, 324807, 324808, 324809, 324810, //
    324811, 324812, 324813, 324814, 324815, 324816, 324817,
  ])
    ('Hardstyle', id, 0, 1.0),
  for (final id in [
    561122, 561123, 561124, 561125, 561126, 561127, 561128, 561129, //
    561130, 561131, 561132, 561133, 561134, 561135, 561136, 561137,
    561138, 561139, 561140, 561146, 561147, 561150, 561151, 561155,
  ])
    ('Hardstyle', id, 0, 1.0),
  for (final id in [
    278994, 339956, 346851, 347543, 347653, 347654, 348785, //
    351223, 389973, 399814, 399816, 399820, 484970,
  ])
    ('Hardstyle', id, 0, 1.0),
  // Tekk: short, punchy.
  for (final id in [417001, 428541, 433922]) ('Tekk', id, 0, 0.6),
  for (final id in [
    111745,
    111749,
    111751,
    111752,
    111755,
    111759,
    111760,
    111762,
    111763,
    111764,
  ])
    ('Tekk', id, 0, 0.6),
  // Oldschool / gabber.
  for (final id in [
    827109, 828480, 828481, 848567, // (817331-4: tails in octave 2)
    849597, 849598, 849599, 850080, 850081, 850141, 859469, 872457, 883378,
  ])
    ('Oldschool', id, 0, 1.2),
  for (final id in [
    111767,
    111775,
    111778,
    111779,
    111780,
    111783,
    111784,
    111786,
    111793,
    111796,
  ])
    ('Oldschool', id, 0, 1.2),
];

Future<Float32List> decode(String ff, String path) async {
  final p = await Process.run(ff, [
    '-v',
    'error',
    '-i',
    path,
    '-ac',
    '2',
    '-ar',
    '$sr',
    '-f',
    'f32le',
    '-',
  ], stdoutEncoding: null);
  if (p.exitCode != 0) throw 'ffmpeg failed on $path: ${p.stderr}';
  final b = Uint8List.fromList(p.stdout as List<int>);
  return Float32List.view(b.buffer, 0, b.length ~/ 4);
}

/// Tail pitch in Hz (autocorrelation, 25-100 Hz; the shortest lag nearly
/// as good as the best, so harmonics don't win), or 0.
double tailHz(Float32List st, double from, double to) {
  final a = (from * sr).round();
  final e = math.min(st.length ~/ 2, (to * sr).round());
  if (e - a < sr ~/ 20) return 0;
  final x = [for (var i = a; i < e; i++) st[2 * i] + st[2 * i + 1]];
  final c = <int, double>{};
  var best = -1.0, bl = 0;
  for (var lag = sr ~/ 100; lag <= sr ~/ 25; lag++) {
    var s = 0.0, e1 = 0.0, e2 = 0.0;
    for (var i = 0; i < x.length - lag; i++) {
      s += x[i] * x[i + lag];
      e1 += x[i] * x[i];
      e2 += x[i + lag] * x[i + lag];
    }
    c[lag] = s / math.sqrt(e1 * e2 + 1e-12);
    if (c[lag]! > best) {
      best = c[lag]!;
      bl = lag;
    }
  }
  for (var lag = sr ~/ 100 + 1; lag < bl; lag++) {
    if (c[lag]! > 0.9 * best &&
        c[lag]! >= c[lag - 1]! &&
        c[lag]! >= c[lag + 1]!) {
      bl = lag;
      break;
    }
  }
  return best < 0.5 ? 0 : sr / bl;
}

/// Last frame within 40 dB of the loudest 10 ms.
int effectiveEnd(Float32List st) {
  final n = st.length ~/ 2;
  const w = 441;
  final env = <double>[];
  for (var i = 0; i + w <= n; i += w) {
    var s = 0.0;
    for (var j = i; j < i + w; j++) {
      s += st[2 * j] * st[2 * j] + st[2 * j + 1] * st[2 * j + 1];
    }
    env.add(s / w);
  }
  final top = env.reduce(math.max);
  var last = 0;
  for (var i = 0; i < env.length; i++) {
    if (env[i] > top * 1e-4) last = i;
  }
  return math.min(n, (last + 1) * w);
}

/// Lengthens a sustained tail to [total] frames: repeats the last 0.2 s
/// before [segEnd] in whole cycles of [period], crossfaded over one cycle.
Float32List extendTail(Float32List st, int segEnd, int period, int total) {
  final m = math.max(2, ((0.2 * sr) / period).round());
  final segLen = m * period;
  final segStart = math.max(0, segEnd - segLen);
  final y = Float32List(total * 2);
  for (var i = 0; i < segEnd && i < total; i++) {
    final g = i < segEnd - period ? 1.0 : (segEnd - i) / period;
    y[2 * i] = st[2 * i] * g;
    y[2 * i + 1] = st[2 * i + 1] * g;
  }
  for (var pos = segEnd - period; pos < total; pos += segLen - period) {
    for (var j = 0; j < segLen && pos + j < total; j++) {
      final g = j < period
          ? j / period
          : j >= segLen - period
          ? (segLen - j) / period
          : 1.0;
      y[2 * (pos + j)] += st[2 * (segStart + j)] * g;
      y[2 * (pos + j) + 1] += st[2 * (segStart + j) + 1] * g;
    }
  }
  // Gentle decay over the added part (-4 dB).
  for (var i = segEnd; i < total; i++) {
    final g = math.pow(10, -4 * (i - segEnd) / (total - segEnd) / 20);
    y[2 * i] *= g;
    y[2 * i + 1] *= g;
  }
  return y;
}

Float32List finish(Float32List st, double maxSec) {
  final n = math.min(st.length ~/ 2, (maxSec * sr).round());
  final out = Float32List.fromList(st.sublist(0, n * 2));
  // Fade out: 30 ms, or the last 25 % of a length cap that cut the kick.
  final fade = st.length ~/ 2 > n
      ? math.min(n ~/ 4, (0.3 * sr).round())
      : (0.03 * sr).round();
  for (var i = n - fade; i < n; i++) {
    if (i < 0) continue;
    final g = math.pow((n - i) / fade, 2).toDouble();
    out[2 * i] *= g;
    out[2 * i + 1] *= g;
  }
  var peak = 0.0;
  for (final v in out) {
    peak = math.max(peak, v.abs());
  }
  final g = peak > 0 ? 0.966 / peak : 1.0;
  for (var i = 0; i < out.length; i++) {
    out[i] *= g;
  }
  return out;
}

void writeWav(String path, Float32List st) {
  final n = st.length ~/ 2;
  final d = ByteData(44 + n * 4);
  void str(int o, String s) {
    for (var i = 0; i < s.length; i++) {
      d.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  d.setUint32(4, 36 + n * 4, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  d.setUint32(16, 16, Endian.little);
  d.setUint16(20, 1, Endian.little);
  d.setUint16(22, 2, Endian.little);
  d.setUint32(24, sr, Endian.little);
  d.setUint32(28, sr * 4, Endian.little);
  d.setUint16(32, 4, Endian.little);
  d.setUint16(34, 16, Endian.little);
  str(36, 'data');
  d.setUint32(40, n * 4, Endian.little);
  for (var i = 0; i < st.length; i++) {
    d.setInt16(
      44 + i * 2,
      (st[i].clamp(-1.0, 1.0) * 32767).round(),
      Endian.little,
    );
  }
  File(path).writeAsBytesSync(d.buffer.asUint8List());
}

String noteName(double hz) {
  if (hz <= 0) return '';
  final m = (12 * math.log(hz / 440) / math.ln2 + 69).round();
  return ' ${names[m % 12]}';
}

Future<void> main(List<String> args) async {
  final ff = args[0];
  final src = args[1];
  final out = args.length > 2 ? args[2] : 'kicks';
  final files = {
    for (final f in Directory(src).listSync(recursive: true).whereType<File>())
      if (RegExp(r'[\\/](\d+)__[^\\/]+$').firstMatch(f.path) case final m?)
        int.parse(m.group(1)!): f.path,
  };
  final count = <String, int>{};
  for (final (kind, id, bpm, maxSec) in recipes) {
    final path = files[id];
    if (path == null) throw 'missing Freesound sound $id in $src';
    var st = await decode(ff, path);
    double hz;
    if (bpm > 0) {
      // First beat of the loop, ending 5 ms before the next kick.
      final beat = (60 / bpm * sr).round() - (0.005 * sr).round();
      // Pitch of the stretch that gets repeated (the sustained tail).
      hz = tailHz(st, beat / sr - 0.22, beat / sr);
      final period = (hz > 0 ? sr / hz : sr / 45).round();
      final segEnd = beat - (0.01 * sr).round();
      st = extendTail(st, segEnd, period, (maxSec * sr).round());
    } else {
      final end = effectiveEnd(st);
      st = Float32List.fromList(st.sublist(0, end * 2));
      hz = tailHz(st, 0.08, math.min(0.45, end / sr));
    }
    st = finish(st, maxSec);
    final n = count[kind] = (count[kind] ?? 0) + 1;
    final name = '$kind Kick ${n.toString().padLeft(2, '0')}${noteName(hz)}';
    writeWav('$out/$name.wav', st);
    stdout.writeln(
      '$name <- $id (${hz.toStringAsFixed(1)} Hz, '
      '${(st.length / 2 / sr).toStringAsFixed(2)} s)',
    );
  }
}
