// Re-pitching a recorded kick: nothing folds back, and no change at 0.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

void main() {
  chokeTests();
  const sr = 44100;
  Float32List tone(List<(double, double)> parts) {
    const n = 22050;
    final x = Float32List(2 * n);
    for (var i = 0; i < n; i++) {
      var v = 0.0;
      for (final (hz, amp) in parts) {
        v += amp * math.sin(2 * math.pi * hz * i / sr + 0.3);
      }
      x[2 * i] = x[2 * i + 1] = v;
    }
    return x;
  }

  /// The level of everything in [x] but its tone on [hz], against all of
  /// it, dB.
  double topDb(Float32List x, [double hz = 200 * 1.5874010519681994]) {
    final a = 2000, b = x.length ~/ 2 - 2000;
    var ss = 0.0, cc = 0.0, sc = 0.0, xs = 0.0, xc = 0.0, all = 0.0;
    for (var i = a; i < b; i++) {
      final s = math.sin(2 * math.pi * hz * i / sr);
      final c = math.cos(2 * math.pi * hz * i / sr);
      final v = x[2 * i];
      ss += s * s;
      cc += c * c;
      sc += s * c;
      xs += v * s;
      xc += v * c;
      all += v * v;
    }
    final det = ss * cc - sc * sc;
    final p = (xs * cc - xc * sc) / det, q = (xc * ss - xs * sc) / det;
    var rest = 0.0;
    for (var i = a; i < b; i++) {
      final v =
          x[2 * i] -
          p * math.sin(2 * math.pi * hz * i / sr) -
          q * math.cos(2 * math.pi * hz * i / sr);
      rest += v * v;
    }
    return 10 * math.log(rest / all + 1e-30) / math.ln10;
  }

  test('pitched up, what would pass half the rate is gone instead of '
      'folding back', () {
    // 17 kHz up 8 semitones would be 27 kHz: above what the rate holds.
    final up = prepareKick(tone([(200, 0.6), (17000, 0.4)]), 8);
    expect(topDb(up), lessThan(-40));
    // What fits stays: 5 kHz becomes 7.9 kHz.
    final kept = prepareKick(tone([(200, 0.6), (5000, 0.4)]), 8);
    expect(topDb(kept), greaterThan(-8));
  });

  test('at 0 semitones the kick is not resampled', () {
    final x = tone([(200, 0.6), (9000, 0.3)]);
    final a = prepareKick(x, 0), b = prepareKick(x, 0);
    expect(a, b);
    // Pitched a hair, it is all but the same sound.
    final c = prepareKick(x, 0.001);
    expect((topDb(c, 200) - topDb(a, 200)).abs(), lessThan(0.5));
  });
}

// (The fade of a kick the next one cuts.)
void chokeTests() {
  test('a cut kick fades over a period of its note, a third of it at most, '
      'and never shorter than before', () {
    const sr = 44100;
    final was = (kChokeFade * sr).round();
    // F1 (43.65 Hz) with room: a whole period, 23 ms.
    expect(chokeFadeFrames(43.65, sr, sr), (sr / 43.65).round());
    // A higher note: a shorter fade, its period.
    expect(chokeFadeFrames(69.3, sr, sr), (sr / 69.3).round());
    // A 16th at a fast tempo: a third of what is heard.
    expect(chokeFadeFrames(43.65, 2400, sr), 800);
    // Almost nothing heard: the old 4 ms.
    expect(chokeFadeFrames(43.65, 300, sr), was);
    // No note known: as for the lowest kick note.
    expect(chokeFadeFrames(null, sr, sr), (sr / 37).round());
  });
}
