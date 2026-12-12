// Levels and endings in renderZaag on synthetic songs: the natural
// ending of a source that stops dead.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

/// RMS (dBFS) of interleaved stereo [x] over frames [a, b).
double _rmsDb(Float32List x, int a, int b) {
  var s = 0.0;
  for (var i = 2 * a; i < 2 * b; i++) {
    s += x[i] * x[i];
  }
  return 10 * math.log(s / (2 * (b - a)) + 1e-20) / math.ln10;
}

/// A noise song at [level] (peak) that, with [fadeOut], fades to silence
/// over its last 3 s.
Float32List _noise(
  int frames,
  double level, {
  bool fadeOut = false,
  int sr = 8000,
}) {
  final x = Float32List(frames * 2);
  final rnd = math.Random(3);
  for (var i = 0; i < frames; i++) {
    final left = (frames - i) / sr;
    final g = fadeOut ? (left / 3).clamp(0.0, 1.0) : 1.0;
    x[2 * i] = x[2 * i + 1] = level * g * (rnd.nextDouble() * 2 - 1);
  }
  return x;
}

void main() {
  group('natural ending', () {
    const sr = 8000;

    test('a hard cut at full level fades out over its last bar', () {
      final x = _noise(20 * sr, 0.5);
      naturalEndFade(x, sr, 1.5, outroStart: 12);
      // Silent at the very end, untouched before the fade.
      expect(_rmsDb(x, 20 * sr - sr ~/ 20, 20 * sr), lessThan(-50));
      final y = _noise(20 * sr, 0.5);
      for (var i = 0; i < 2 * (20 * sr - (1.5 * sr).round()); i++) {
        expect(x[i], y[i]);
      }
      // The last 300 ms fall in every 50 ms step.
      var last = double.infinity;
      for (var k = 6; k >= 1; k--) {
        final b = 20 * sr - (k - 1) * sr ~/ 20;
        final v = _rmsDb(x, b - sr ~/ 20, b);
        expect(v, lessThan(last));
        last = v;
      }
    });

    test('the fade is at most 2 s and 30 % of the outro (or the edit)', () {
      // A slow bar: 2 s at most.
      final a = _noise(20 * sr, 0.5);
      naturalEndFade(a, sr, 3.0, outroStart: 10);
      final b = _noise(20 * sr, 0.5);
      final from = 20 * sr - 2 * sr;
      expect(a[2 * from - 2], b[2 * from - 2]);
      expect(a[2 * from + 2 * sr ~/ 2], isNot(b[2 * from + 2 * sr ~/ 2]));
      // A 2 s outro: 0.6 s.
      final c = _noise(20 * sr, 0.5);
      naturalEndFade(c, sr, 1.5, outroStart: 18);
      final f = 20 * sr - (0.6 * sr).round();
      expect(c[2 * (f - 1)], b[2 * (f - 1)]);
      expect(c[2 * (f + 100)], isNot(b[2 * (f + 100)]));
      // Kicks to the very end (no outro): 30 % of the edit, so the bar.
      final d = _noise(20 * sr, 0.5);
      naturalEndFade(d, sr, 1.5, outroStart: 20);
      final g = 20 * sr - (1.5 * sr).round();
      expect(d[2 * (g - 1)], b[2 * (g - 1)]);
      expect(d[2 * (g + 100)], isNot(b[2 * (g + 100)]));
    });

    test('a song that ends quietly keeps its ending exactly', () {
      final x = _noise(20 * sr, 0.5, fadeOut: true);
      final y = Float32List.fromList(x);
      naturalEndFade(x, sr, 1.5, outroStart: 12);
      expect(x, y);
    });

    test('renderZaag fades a loud natural end, and only that', () {
      const bpm = 150.0;
      const beat = 60 / bpm;
      const bars = 24;
      final a = Analysis(
        bpm: bpm,
        beats: [for (var i = 0; i < bars * 4 + 1; i++) i * beat],
        downbeat: 0,
        key: const SongKey(7, false, 0.8),
        barDb: List.filled(bars, -12.0),
        duration: bars * 4 * beat,
      );
      final o = ZaagOptions(
        ending: Ending.natural,
        structure: Structure.off,
        pauses: Pauses.off,
      );
      final plan = planKicks(a, 1, o);
      final frames = (a.duration * sr).round();
      final kick = Float32List((0.2 * sr).round() * 2);
      for (var i = 0; i < kick.length ~/ 2; i++) {
        kick[2 * i] = kick[2 * i + 1] =
            math.exp(-12 * i / sr) * math.sin(2 * math.pi * 55 * i / sr);
      }
      final loud = _noise(frames, 0.4);
      final s = renderZaag(loud, sr, plan, (_) => kick, o, adaptiveMix: false);
      expect(s.frames, frames);
      expect(_rmsDb(loud, frames - sr ~/ 20, frames), lessThan(-50));
      // The same song fading out by itself ends as it did.
      final quiet = _noise(frames, 0.4, fadeOut: true);
      renderZaag(quiet, sr, plan, (_) => kick, o, adaptiveMix: false);
      expect(_rmsDb(quiet, frames - sr ~/ 10, frames), lessThan(-40));
    });
  });
}
