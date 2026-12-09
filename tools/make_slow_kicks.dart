// Makes the "Slow Kick NN <note>.wav" one-shots in kicks/: zaag kicks for
// slowtempo / zaagahton / downtempo edits (90-130 BPM), synthesized here so
// they carry no sample-pack licence.
//
//   dart run tools/make_slow_kicks.dart
//
// Each kick: a click, a hard pitch-drop punch into the note, then a long
// distorted tail mixing a sine body with a saw edge. The saw part runs
// through a low-pass that wobbles (the "sawing" zaag movement) and the tail
// can bend down at the end. Everything is mono in the low end; the saw edge
// gets a little width.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const sr = 44100;

class Recipe {
  final String note;
  final double hz; // tail pitch
  final double length; // seconds
  final double punch; // start pitch / tail pitch
  final double punchMs; // pitch-drop time constant
  final double drive; // distortion
  final double saw; // 0 = clean sine tail, 1 = full saw edge
  final double wobbleHz; // zaag movement rate (0 = none)
  final double wobbleDepth; // 0..1
  final double bend; // semitones the tail bends at the end (negative = down)
  final double decay; // tail level drop over the length, dB
  const Recipe(
    this.note,
    this.hz,
    this.length, {
    this.punch = 8,
    this.punchMs = 12,
    this.drive = 5,
    this.saw = 0.5,
    this.wobbleHz = 14,
    this.wobbleDepth = 0.6,
    this.bend = 0,
    this.decay = 6,
  });
}

// Tail notes around the 2nd octave (77-104 Hz), where zaag tails sit.
const recipes = [
  Recipe('F', 87.31, 0.62),
  Recipe('F', 87.31, 0.78, drive: 8, saw: 0.8, wobbleHz: 9, bend: -3),
  Recipe('F#', 92.50, 0.70, saw: 0.3, wobbleHz: 18, wobbleDepth: 0.4),
  Recipe('G', 98.00, 0.66, drive: 7, saw: 0.7, wobbleHz: 12, decay: 3),
  Recipe('G', 98.00, 0.85, punch: 10, punchMs: 16, saw: 0.9, wobbleHz: 7,
      wobbleDepth: 0.8, bend: -5, decay: 9),
  Recipe('E', 82.41, 0.72, drive: 6, saw: 0.6, wobbleHz: 16),
  Recipe('E', 82.41, 0.60, punch: 6, punchMs: 9, drive: 9, saw: 0.4,
      wobbleHz: 0, decay: 4),
  Recipe('D#', 77.78, 0.80, drive: 6, saw: 0.75, wobbleHz: 10, bend: -2),
  Recipe('G#', 103.83, 0.64, drive: 5, saw: 0.55, wobbleHz: 20,
      wobbleDepth: 0.5),
  Recipe('F#', 92.50, 0.90, punch: 9, drive: 8, saw: 1.0, wobbleHz: 6,
      wobbleDepth: 0.9, bend: -7, decay: 10),
  Recipe('A#', 116.54, 0.58, punch: 7, drive: 7, saw: 0.5, wobbleHz: 15,
      bend: -12, decay: 5),
  Recipe('D', 73.42, 0.75, punch: 11, punchMs: 14, drive: 4, saw: 0.35,
      wobbleHz: 8, wobbleDepth: 0.5, decay: 7),
];

Float32List make(Recipe r, int seed) {
  final n = (r.length * sr).round();
  final out = Float32List(n * 2);
  final rnd = math.Random(seed);
  var phase = 0.0;
  // One-pole low-pass state for the saw edge, per channel.
  final lp = [0.0, 0.0];
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    final u = t / r.length;
    // Pitch: punch drop, then an optional bend over the last 40 %.
    final bendSemis = u > 0.6 ? r.bend * math.pow((u - 0.6) / 0.4, 2) : 0.0;
    final wob = r.wobbleHz > 0
        ? math.sin(2 * math.pi * r.wobbleHz * t) * r.wobbleDepth
        : 0.0;
    final hz = r.hz *
        (1 + (r.punch - 1) * math.exp(-t * 1000 / r.punchMs)) *
        math.pow(2, (bendSemis + 0.25 * wob * u) / 12);
    phase += 2 * math.pi * hz / sr;
    if (phase > 2 * math.pi) phase -= 2 * math.pi;
    final body = math.sin(phase);
    final sawWave = phase / math.pi - 1; // -1..1 ramp
    // Amplitude: 0.5 ms attack, tail falls by r.decay dB, 25 ms release.
    final attack = math.min(1.0, t / 0.0005);
    final release = math.min(1.0, (r.length - t) / 0.025);
    final level = math.pow(10, -r.decay * u / 20).toDouble();
    final amp = attack * release * level;
    // Click: 1.5 ms of noise plus a 3 kHz blip.
    final click = t < 0.0015
        ? (rnd.nextDouble() * 2 - 1) * 0.25 +
            math.sin(2 * math.pi * 3000 * t) * 0.2
        : 0.0;
    for (var c = 0; c < 2; c++) {
      // The saw edge through a wobbling low-pass: the "sawing" movement.
      // The right channel's wobble runs a little behind (width).
      final w = r.wobbleHz > 0
          ? 0.5 +
              0.5 *
                  math.sin(2 * math.pi * r.wobbleHz * t - (c == 1 ? 0.6 : 0)) *
                  r.wobbleDepth
          : 0.7;
      final cutoff = 300 + 3500 * w * (0.4 + 0.6 * u);
      final a = 1 - math.exp(-2 * math.pi * cutoff / sr);
      lp[c] += a * (sawWave - lp[c]);
      final x = body * (1 - 0.5 * r.saw) + lp[c] * r.saw;
      // Punch gets extra drive at the start.
      final drive = r.drive * (1 + 1.5 * math.exp(-t / 0.03));
      final y = _tanh(drive * x) / _tanh(drive);
      out[2 * i + c] = (y * amp + click).toDouble();
    }
  }
  // Peak to -0.3 dBFS.
  var peak = 0.0;
  for (final v in out) {
    peak = math.max(peak, v.abs());
  }
  final g = 0.966 / peak;
  for (var i = 0; i < out.length; i++) {
    out[i] *= g;
  }
  return out;
}

double _tanh(double x) {
  final e = math.exp(2 * x);
  return (e - 1) / (e + 1);
}

/// 16-bit PCM WAV: just the format and data chunks, nothing else.
void writeWav(String path, Float32List stereo) {
  final frames = stereo.length ~/ 2;
  final data = ByteData(44 + frames * 4);
  void str(int o, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  data.setUint32(4, 36 + frames * 4, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little); // PCM
  data.setUint16(22, 2, Endian.little); // stereo
  data.setUint32(24, sr, Endian.little);
  data.setUint32(28, sr * 4, Endian.little);
  data.setUint16(32, 4, Endian.little);
  data.setUint16(34, 16, Endian.little);
  str(36, 'data');
  data.setUint32(40, frames * 4, Endian.little);
  for (var i = 0; i < stereo.length; i++) {
    final v = (stereo[i].clamp(-1.0, 1.0) * 32767).round();
    data.setInt16(44 + i * 2, v, Endian.little);
  }
  File(path).writeAsBytesSync(data.buffer.asUint8List());
}

void main(List<String> args) {
  final dir = args.isNotEmpty ? args.first : 'kicks';
  Directory(dir).createSync(recursive: true);
  for (var k = 0; k < recipes.length; k++) {
    final r = recipes[k];
    final name = 'Slow Kick ${(k + 1).toString().padLeft(2, '0')} ${r.note}';
    writeWav('$dir/$name.wav', make(r, k + 1));
    stdout.writeln(name);
  }
}
