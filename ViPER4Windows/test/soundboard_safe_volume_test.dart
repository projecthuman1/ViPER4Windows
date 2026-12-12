import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/soundboard/safe_volume.dart';
import 'package:viper4windows/services/soundboard/soundboard_models.dart';

const _sr = 48000;

/// [seconds] of a [hz] sine at [amp], in the left / right channel.
Float32List _sine(
  double seconds,
  double amp, {
  double hz = 1000,
  bool left = true,
  bool right = true,
}) {
  final n = (seconds * _sr).round();
  final out = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final v = amp * math.sin(2 * math.pi * hz * i / _sr);
    if (left) out[2 * i] = v;
    if (right) out[2 * i + 1] = v;
  }
  return out;
}

SoundAnalysis _a(double lufs, double short, double mom) => SoundAnalysis(
  lufs: lufs,
  maxMomentary: mom,
  maxShortTerm: short,
  peakDb: 0,
  duration: 5,
);

double _peak(Float32List x) => x.fold(0.0, (m, v) => math.max(m, v.abs()));

void main() {
  group('loudness meter (BS.1770)', () {
    test('a 1 kHz sine at 0.1 in both channels is -20 LUFS', () {
      final a = measureLoudness(_sine(5, 0.1));
      expect(a.lufs, closeTo(-20, 0.2));
      expect(a.maxMomentary, closeTo(-20, 0.2));
      expect(a.maxShortTerm, closeTo(-20, 0.2));
      expect(a.peakDb, closeTo(-20, 0.05));
      expect(a.duration, closeTo(5, 1e-9));
    });

    test('the same sine in one channel is -23 LUFS', () {
      final a = measureLoudness(_sine(5, 0.1, right: false));
      expect(a.lufs, closeTo(-23, 0.2));
    });

    test('silence is -120 and gets no gain', () {
      final a = measureLoudness(Float32List(2 * _sr));
      expect(a.lufs, kSilenceLufs);
      expect(a.maxMomentary, kSilenceLufs);
      expect(a.peakDb, kSilenceLufs);
      expect(safeGainDb(a), 0);
      expect(measureLoudness(Float32List(0)).lufs, kSilenceLufs);
    });

    test('a clip under 0.4 s is one ungated block', () {
      final a = measureLoudness(_sine(0.2, 0.1));
      expect(a.lufs, closeTo(-20, 0.3));
      expect(a.maxMomentary, a.lufs);
      expect(a.maxShortTerm, a.lufs);
    });

    test('gating ignores silence; bursts show in the maxima', () {
      // 1 s loud, 4 s silent: integrated is about the loud part (the
      // blocks across its end count, a little quieter).
      final x = Float32List(2 * 5 * _sr)..setAll(0, _sine(1, 0.1));
      final a = measureLoudness(x);
      expect(a.lufs, closeTo(-20, 1));
      // 4 s quiet (-40), then a 1 s burst at 1.0 (0 dB).
      final y = Float32List(2 * 5 * _sr)
        ..setAll(0, _sine(4, 0.01))
        ..setAll(2 * 4 * _sr, _sine(1, 1));
      final b = measureLoudness(y);
      expect(b.maxMomentary, closeTo(0, 0.3));
      expect(b.maxShortTerm, greaterThan(-6));
      expect(b.maxShortTerm, lessThan(b.maxMomentary));
    });
  });

  group('safe gain', () {
    test('the worked examples', () {
      expect(safeGainDb(_a(-4, -3, -1)), closeTo(-12, 1e-9));
      expect(safeGainDb(_a(-30, -28, -25)), closeTo(6, 1e-9)); // boost cap
      expect(safeGainDb(_a(-20, -6, -6)), closeTo(-4, 1e-9)); // short-term
      expect(safeGainDb(_a(-16, -16, -2)), closeTo(-6, 1e-9)); // a burst
      // Near silence is never boosted.
      expect(safeGainDb(_a(-60, -58, -55)), 0);
      // Never below -40 dB.
      expect(safeGainDb(_a(30, 30, 30)), -40);
    });

    test('loud badge', () {
      expect(isLoud(_a(-9, -9, -9)), isTrue);
      expect(isLoud(_a(-20, -12, -4)), isTrue);
      expect(isLoud(_a(-16, -12, -8)), isFalse);
    });
  });

  group('peak limiter', () {
    test('a full-scale square stays under -1.5 dBFS, same length', () {
      final n = _sr;
      final sq = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        sq[2 * i] = sq[2 * i + 1] = (i ~/ 24).isEven ? 1.0 : -1.0;
      }
      final out = limitPeaks(sq);
      expect(out.length, sq.length);
      expect(_peak(out), lessThanOrEqualTo(0.8414));
      expect(_peak(out), greaterThan(0.83));
    });

    test('quiet audio passes unchanged', () {
      final x = _sine(1, 0.5);
      final out = limitPeaks(x);
      for (var i = 0; i < x.length; i++) {
        expect(out[i], closeTo(x[i], 1e-6));
      }
    });

    test('a single spike is caught and the rest recovers', () {
      final x = _sine(1, 0.5);
      x[2 * 24000] = 1.0;
      x[2 * 24000 + 1] = -1.0;
      final out = limitPeaks(x);
      expect(_peak(out), lessThanOrEqualTo(0.8414));
      // Far from the spike the sine is untouched.
      expect(out[2 * 100], closeTo(x[2 * 100], 1e-6));
      expect(out[2 * 47000], closeTo(x[2 * 47000], 1e-3));
    });

    test('the safe stage brings a loud sound to voice level', () {
      final loud = _sine(5, 0.9);
      final a = measureLoudness(loud);
      final out = applySafeVolume(loud, a);
      expect(_peak(out), lessThanOrEqualTo(0.8414));
      expect(measureLoudness(out).lufs, closeTo(kTarget, 0.5));
    });
  });
}
