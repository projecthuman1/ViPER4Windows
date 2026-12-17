// Makes the Long Zaag kicks in kicks/: real zaag kicks that hold their note
// for beats, cut from recordings on Freesound. Every source is Creative
// Commons 0 (public domain, checked per sound in the pack's
// _readme_and_license.txt), so the files can ship with the app:
//   CAT-FOX_ALEX "Zaag Kicks Pack"  freesound.org/people/CAT-FOX_ALEX/packs/45367
//
//   dart run tools/make_long_kicks.dart <ffmpeg> <folder with the pack> [out]
//
// Nothing is synthesized and nothing is filtered: each file is one stretch
// of its recording, from a hit to a while into the tail. Cut away are the
// short stabs some of them open with (their pitch falls: a laser). The app
// plays a hold longer than the file by going round in the tail (see
// loopKick in zaag_long_kick.dart).
// Output: 16-bit 44.1 kHz stereo WAV, "Long Zaag Kick NN <note>.wav", every
// file's held tail equally loud.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const sr = 44100;
const names = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];

/// (Freesound id, where the hit starts, where the cut ends), seconds.
const recipes = <(int, double, double)>[
  (872404, 0.0, 2.7), // Karsh 2 A
  (872405, 0.0, 2.7), // Karsh 2 F
  (872406, 0.0, 2.7), // Karsh 2 G
  (872407, 0.0, 2.7), // Karsh 2 A, harder
  (878290, 0.0, 2.6), // Karsh 3 F: the growl first, then the sub
  (878291, 0.0, 2.55), // Karsh 4 G: the same
  (884515, 0.27, 3.0), // Karsh 8 G, after its stabs
  (884516, 0.27, 3.0), // Karsh 8 F
  (884550, 0.07, 2.1), // Karsh 10 A
  (884552, 0.07, 2.35), // Karsh 11 A
  (884557, 0.27, 3.0), // Karsh 12 A
  (884558, 0.27, 3.0), // Karsh 13 A
];

Float32List decode(String ff, String path) {
  final p = Process.runSync(ff, [
    ...['-v', 'error', '-i', path, '-ac', '2', '-ar', '$sr'],
    ...['-f', 'f32le', '-'],
  ], stdoutEncoding: null);
  if (p.exitCode != 0) throw 'ffmpeg failed on $path: ${p.stderr}';
  final b = Uint8List.fromList(p.stdout as List<int>);
  return Float32List.view(b.buffer, 0, b.length ~/ 4);
}

/// The level at [hz] of the middle of [x] over [a, b) seconds (Hann).
double tone(Float32List x, double hz, double a, double b) {
  final from = (a * sr).round(), n = ((b - a) * sr).round();
  var re = 0.0, im = 0.0;
  for (var i = 0; i < n; i++) {
    final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
    final v = (x[2 * (from + i)] + x[2 * (from + i) + 1]) * 0.5 * w;
    re += v * math.cos(2 * math.pi * hz * i / sr);
    im += v * math.sin(2 * math.pi * hz * i / sr);
  }
  return 4 * math.sqrt(re * re + im * im) / n;
}

void writeWav(String path, Float32List st) {
  final d = ByteData(44 + st.length * 2);
  void str(int o, String s) {
    for (var i = 0; i < s.length; i++) {
      d.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  d.setUint32(4, 36 + st.length * 2, Endian.little);
  str(8, 'WAVEfmt ');
  d.setUint32(16, 16, Endian.little);
  d.setUint16(20, 1, Endian.little);
  d.setUint16(22, 2, Endian.little);
  d.setUint32(24, sr, Endian.little);
  d.setUint32(28, sr * 4, Endian.little);
  d.setUint16(32, 4, Endian.little);
  d.setUint16(34, 16, Endian.little);
  str(36, 'data');
  d.setUint32(40, st.length * 2, Endian.little);
  for (var i = 0; i < st.length; i++) {
    final v = (st[i].clamp(-1.0, 1.0) * 32767).round();
    d.setInt16(44 + i * 2, v, Endian.little);
  }
  File(path).writeAsBytesSync(d.buffer.asUint8List());
}

void main(List<String> args) {
  final out = args.length > 2 ? args[2] : 'kicks';
  final files = {
    for (final f in Directory(args[1]).listSync(recursive: true))
      if (f is File)
        if (RegExp(r'[\\/](\d+)__[^\\/]+$').firstMatch(f.path) case final m?)
          int.parse(m.group(1)!): f.path,
  };
  final made = <(String, Float32List, double)>[];
  for (final (id, from, to) in recipes) {
    final path = files[id];
    if (path == null) throw 'missing Freesound sound $id';
    final all = decode(args[0], path);
    final a = (from * sr).round();
    final b = math.min(all.length ~/ 2, (to * sr).round());
    final x = Float32List.fromList(all.sublist(2 * a, 2 * b));
    final n = b - a;
    // 2 ms in where the cut is inside the sound, 12 ms out.
    final fi = a > 0 ? (0.002 * sr).round() : 0, fo = (0.012 * sr).round();
    for (var i = 0; i < n; i++) {
      final g =
          math.min(1.0, fi == 0 ? 1.0 : i / fi) * math.min(1.0, (n - i) / fo);
      x[2 * i] *= g;
      x[2 * i + 1] *= g;
    }
    // Its note, over a second of the tail: the loudest between 32 and 66 Hz.
    var hz = 0.0, top = 0.0;
    final end = n / sr - 0.1;
    for (var s = 0.0; s < 12.5; s += 0.05) {
      final f = 32.0 * math.pow(2, s / 12);
      final v = tone(x, f, end - 1.2, end);
      if (v > top) (hz, top) = (f, v);
    }
    final m = 12 * math.log(hz / 440) / math.ln2 + 69;
    made.add((names[m.round() % 12], x, top));
    stdout.writeln(
      '$id ${names[m.round() % 12]} ${hz.toStringAsFixed(2)} Hz '
      '(${((m - m.round()) * 100).round()} c), ${(n / sr).toStringAsFixed(2)} s',
    );
  }
  // As loud as the one with the least room allows.
  double room((String, Float32List, double) k) =>
      k.$3 * 0.966 / k.$2.fold(0.0, (m, v) => math.max(m, v.abs()));
  final level = made.map(room).reduce(math.min);
  for (final (i, k) in made.indexed) {
    for (var j = 0; j < k.$2.length; j++) {
      k.$2[j] *= level / k.$3;
    }
    final no = '${i + 1}'.padLeft(2, '0');
    writeWav('$out/Long Zaag Kick $no ${k.$1}.wav', k.$2);
  }
  stdout.writeln('tails at ${level.toStringAsFixed(3)}');
}
