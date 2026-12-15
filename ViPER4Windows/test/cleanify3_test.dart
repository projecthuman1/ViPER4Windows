// Cleanify Studio's tone, grain and per-stem tuning stages on synthetic
// stems: the pitch tracker reads a held note to the cent, a part off the
// others is found and moved back (and nothing else is touched), the
// tonal balance adds punch only to dance and only where it is missing,
// the sub's harmonics land at 70-220 Hz, and the de-grain deepens the
// valleys between partials while leaving the partials (and a clean stem)
// alone.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/clean/clean_analysis.dart';
import 'package:viper4windows/services/clean/clean_degrain.dart';
import 'package:viper4windows/services/clean/clean_dsp.dart';
import 'package:viper4windows/services/clean/clean_stemtune.dart';
import 'package:viper4windows/services/clean/clean_tone.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart'
    show estimateTuning;

const _sr = 44100;

/// A stereo harmonic tone (6 partials, 1/h) whose pitch is [hz] at time
/// t (s), [seconds] long, at [amp].
Float32List _tone(
  double Function(double t) hz,
  double seconds, {
  double amp = 0.2,
  int partials = 6,
}) {
  final n = (seconds * _sr).round();
  final out = Float32List(2 * n);
  var ph = 0.0;
  for (var i = 0; i < n; i++) {
    ph += 2 * math.pi * hz(i / _sr) / _sr;
    var v = 0.0;
    for (var h = 1; h <= partials; h++) {
      v += math.sin(h * ph) / h;
    }
    out[2 * i] = amp * v;
    out[2 * i + 1] = amp * v;
  }
  return out;
}

double _hzAt(double note, double cents) =>
    440 * math.pow(2, (note * 100 + cents) / 1200).toDouble();

/// Notes of a scale, a new one every [noteSec].
double Function(double) _melody(double cents, {double noteSec = 0.5}) {
  const steps = [0, 2, 4, 5, 7, 9, 7, 4];
  return (t) => _hzAt(steps[(t / noteSec).floor() % 8] - 9, cents);
}

double _bandDb(Float32List x, double lo, double hi) {
  final p = bandPowersOf(x, lo, hi);
  return dbOf(p);
}

/// Power of [x]'s mono sum in [lo, hi] Hz (one long FFT average).
double bandPowersOf(Float32List x, double lo, double hi) {
  final bp = bandPowers(x, _sr);
  var s = 0.0;
  for (var b = 0; b < toneBands.length; b++) {
    final c = toneBands[b];
    if (c < lo || c > hi) continue;
    for (final v in bp[b]) {
      s += v;
    }
  }
  return s;
}

void main() {
  group('pitch', () {
    test('a held note is read to the cent', () {
      final x = _tone((_) => _hzAt(-9, 23), 3);
      final p = trackPitch(x, _sr);
      final notes = heldNotes(p);
      expect(notes, isNotEmpty);
      expect(notes.first.offset, closeTo(23, 2));
      expect(notes.first.end - notes.first.start, greaterThan(2.5));
    });

    test('a melody 17 cents flat reads 17 cents flat in every window', () {
      final x = _tone(_melody(-17), 30);
      final st = vocalTuning(heldNotes(trackPitch(x, _sr)), 30);
      final read = [
        for (var i = 0; i < st.cents.length; i++)
          if (st.strength[i] > 0) st.cents[i],
      ];
      expect(read.length, greaterThanOrEqualTo(4));
      for (final c in read) {
        expect(c, closeTo(-17, 5));
      }
    });

    test('silence and noise give no notes', () {
      expect(heldNotes(trackPitch(Float32List(2 * _sr * 2), _sr)), isEmpty);
      final r = math.Random(3);
      final noise = Float32List.fromList([
        for (var i = 0; i < 2 * _sr * 2; i++) (r.nextDouble() - 0.5) * 0.3,
      ]);
      expect(heldNotes(trackPitch(noise, _sr)).length, lessThan(2));
    });
  });

  group('per-stem tuning', () {
    // 48 s: the bass and the synths on A440; the synths 18 cents sharp
    // from 18 to 33 s.
    const len = 48.0;
    final bass = _tone(_melody(0, noteSec: 1), len, partials: 10);
    final synths = _tone(
      (t) => _melody(0)(t) * (t >= 18 && t < 33 ? math.pow(2, 18 / 1200) : 1),
      len,
    );

    test('the sharp part is found and only it is corrected', () {
      final tb = peakTuning(bass, _sr), ts = peakTuning(synths, _sr);
      final ref = referenceTuning([tb, ts]);
      expect(ref, isNotNull);
      expect(ref!.abs(), lessThan(6));
      expect(stemCorrection(tb, ref).every((c) => c == 0), isTrue);
      final cs = stemCorrection(ts, ref);
      final spans = correctedSpans(ts, cs);
      expect(spans, hasLength(1));
      expect(spans.first.cents, closeTo(-16, 5));
      expect(spans.first.start, greaterThanOrEqualTo(12));
      expect(spans.first.end, lessThanOrEqualTo(39));
      // Moved back: the part reads near the rest, and the parts that
      // needed nothing are the original, sample for sample.
      final fixed = applyStemTuning(synths, _sr, ts, cs);
      expect(fixed.length, synths.length);
      final mid = Float32List.sublistView(fixed, 2 * 22 * _sr, 2 * 29 * _sr);
      final m = Float32List(mid.length ~/ 2);
      for (var i = 0; i < m.length; i++) {
        m[i] = mid[2 * i];
      }
      expect(estimateTuning(m, _sr).cents.abs(), lessThan(7));
      for (var i = 0; i < 2 * 5 * _sr; i++) {
        expect(fixed[i], synths[i]);
      }
    });

    test('a stem in tune is returned as it is', () {
      final tb = peakTuning(bass, _sr);
      final same = applyStemTuning(
        bass,
        _sr,
        tb,
        List.filled(tb.times.length, 0),
      );
      expect(identical(same, bass), isTrue);
    });

    test('a stem near half a semitone off is ambiguous: left alone', () {
      final off = _tone(_melody(46), 30);
      final st = peakTuning(off, _sr);
      expect(stemCorrection(st, 0).every((c) => c == 0), isTrue);
    });

    test('a whole stem off by a steady amount is moved by that amount', () {
      final off = _tone(_melody(-22), 30);
      final st = peakTuning(off, _sr);
      final c = stemCorrection(st, 0);
      final on = c.where((v) => v != 0).toList();
      expect(on.length, greaterThan(c.length ~/ 2));
      for (final v in on) {
        expect(v, closeTo(22, 4));
      }
    });
  });

  group('tone', () {
    // 20 s of "stems": a kick-less sub (45 Hz) on the bass, a mid-heavy
    // synth, a little top on the drums.
    Float32List sine(double hz, double amp, double s) {
      final n = (s * _sr).round();
      final o = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final v = amp * math.sin(2 * math.pi * hz * i / _sr);
        o[2 * i] = v;
        o[2 * i + 1] = v;
      }
      return o;
    }

    Float32List noise(double amp, double s, int seed) {
      final r = math.Random(seed);
      final n = (s * _sr).round();
      return Float32List.fromList([
        for (var i = 0; i < 2 * n; i++) (r.nextDouble() - 0.5) * amp,
      ]);
    }

    test('dance with no punch: the drums and bass lift 70-200 Hz', () {
      final drums = noise(0.05, 20, 1);
      final kick = sine(120, 0.02, 20);
      for (var i = 0; i < drums.length; i++) {
        drums[i] += kick[i];
      }
      final bass = sine(45, 0.4, 20);
      final other = noise(0.2, 20, 2);
      final vocals = Float32List(other.length);
      final plan = planTone([drums, bass, other, vocals], _sr, dance: true);
      expect(plan.correction[1], greaterThan(1));
      expect(plan.stemDb[0][1], greaterThan(0));
      // The vocal's body is never moved.
      expect(plan.stemDb[3].take(5).every((g) => g == 0), isTrue);
      final out = applyTone(drums, _sr, plan, 0);
      expect(_bandDb(out, 79, 161) - _bandDb(drums, 79, 161), greaterThan(1));
    });

    test('pop never gets low-end punch added', () {
      final bass = sine(45, 0.4, 20);
      final other = noise(0.2, 20, 2);
      final plan = planTone(
        [noise(0.05, 20, 1), bass, other, Float32List(other.length)],
        _sr,
        dance: false,
      );
      for (var b = 0; b <= 2; b++) {
        expect(plan.correction[b], lessThanOrEqualTo(0));
      }
    });

    test('a mix on the target is left alone', () {
      // Pink-ish noise is close to the pop target everywhere.
      final r = math.Random(5);
      final n = 20 * _sr;
      final pink = Float32List(2 * n);
      var b0 = 0.0, b1 = 0.0, b2 = 0.0;
      for (var i = 0; i < n; i++) {
        final w = r.nextDouble() - 0.5;
        b0 = 0.99765 * b0 + w * 0.0990460;
        b1 = 0.96300 * b1 + w * 0.2965164;
        b2 = 0.57000 * b2 + w * 1.0526913;
        final v = 0.2 * (b0 + b1 + b2 + w * 0.1848);
        pink[2 * i] = v;
        pink[2 * i + 1] = v;
      }
      final z = Float32List(pink.length);
      final plan = planTone([z, z, pink, z], _sr, dance: false);
      for (final c in plan.correction) {
        expect(c.abs(), lessThan(1.6));
      }
    });

    test('the sub\'s harmonics land at 70-220 Hz; silence makes none', () {
      final bass = sine(45, 0.4, 10);
      final h = subHarmonics(bass, _sr);
      final hBand = _bandDb(h, 79, 161);
      expect(hBand - _bandDb(h, 39, 41), greaterThan(10));
      expect(hBand, greaterThan(_bandDb(bass, 79, 161) + 10));
      final quiet = subHarmonics(Float32List(2 * _sr), _sr);
      expect(quiet.every((v) => v == 0), isTrue);
      // Out of the kick's way: nothing in the 50 ms after a kick.
      final ducked = subHarmonics(bass, _sr, kicks: [_sr * 2]);
      for (var i = 2 * _sr * 2; i < 2 * (_sr * 2 + _sr ~/ 20); i++) {
        expect(ducked[i], 0);
      }
    });
  });

  group('de-grain', () {
    // A 220 Hz tone with a grain floor between its partials.
    Float32List grainy(double floor) {
      final t = _tone((_) => 220, 8, amp: 0.2, partials: 30);
      final r = math.Random(7);
      for (var i = 0; i < t.length; i++) {
        t[i] += (r.nextDouble() - 0.5) * floor;
      }
      return t;
    }

    test('valleys go deeper, the partials stay', () {
      final x = grainy(0.01);
      final y = degrain(x, _sr, amount: 1);
      expect(peakToValley(y, _sr) - peakToValley(x, _sr), greaterThan(1));
      // The partials' level (220 Hz band and the 1 kHz region) holds.
      expect(
        (_bandDb(y, 159, 316) - _bandDb(x, 159, 316)).abs(),
        lessThan(0.5),
      );
      expect(
        (_bandDb(y, 1249, 2501) - _bandDb(x, 1249, 2501)).abs(),
        lessThan(1.5),
      );
    });

    test('a clean stem needs none; amount 0 returns it as it is', () {
      expect(grainNeed(17), 0);
      expect(grainNeed(13), 1);
      final x = grainy(0.01);
      expect(identical(degrain(x, _sr, amount: 0), x), isTrue);
    });
  });

  test('Studio masters quieter than the fast mode, stronger louder', () {
    for (final s in CleanStrength.values) {
      final o = CleanOptions(strength: s);
      expect(o.studioTargetLufs, lessThan(o.targetLufs));
    }
    expect(
      const CleanOptions(strength: CleanStrength.strong).studioTargetLufs,
      greaterThan(const CleanOptions().studioTargetLufs),
    );
  });
}
