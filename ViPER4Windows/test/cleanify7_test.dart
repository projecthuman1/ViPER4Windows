// Cleanify Studio v7: the AI vocal's warble steadied (its vibrato kept),
// its grain between the harmonics and its harshest frames taken down
// (clean frames untouched), the synths' bleed moved back to the synths;
// smeared snares sharpened (a sharp one, and the kick, left alone); the
// vocal's repeated lines rebuilt from their other takes (a glitched copy
// filled in, a different melody or different words never merged), the
// synths' bars matched on their notes; a human or pro track left alone.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/clean/clean_analysis.dart';
import 'package:viper4windows/services/clean/clean_attack.dart';
import 'package:viper4windows/services/clean/clean_dsp.dart';
import 'package:viper4windows/services/clean/clean_rebuild.dart';
import 'package:viper4windows/services/clean/clean_rebuild_bars.dart';
import 'package:viper4windows/services/clean/clean_spectral.dart';
import 'package:viper4windows/services/clean/clean_studio.dart';
import 'package:viper4windows/services/clean/clean_vocal.dart';
import 'package:viper4windows/services/clean/clean_voxfix.dart';

const _sr = 44100;

/// Formants (Hz) of two vowels.
const _ah = <double>[700, 1200, 2600], _ee = <double>[300, 2300, 3000];

/// A sung voice (centred stereo): [notes] (Hz, [noteSec] each), its
/// harmonics shaped by [vowel]'s formants; vibrato [vibC] cents at 5.5
/// Hz; random pitch jitter [jitC] cents (new every 25 ms) and level
/// jitter [ampJit] dB per partial; breath noise [noise] (linear) between
/// the harmonics.
Float32List _voice(
  List<double> notes, {
  double noteSec = 0.5,
  List<double> vowel = _ah,
  double vibC = 0,
  double jitC = 0,
  double ampJit = 0,
  double noise = 0,
  int seed = 1,
  double level = 0.1,
}) {
  final per = (noteSec * _sr).round();
  final n = notes.length * per;
  final x = Float32List(2 * n);
  final r = math.Random(seed);
  const hs = 30;
  final ph = List.filled(hs, 0.0);
  final aj = List.filled(hs, 0.0), at = List.filled(hs, 0.0);
  var jit = 0.0, jt = 0.0;
  final step = (0.025 * _sr).round();
  double formant(double f) {
    var g = 0.0;
    for (final c in vowel) {
      final d = math.log(f / c) / 0.18;
      g += math.exp(-d * d);
    }
    return (0.05 + g) * math.pow(f / 200, -0.5);
  }

  for (var i = 0; i < n; i++) {
    if (i % step == 0) {
      jt = (r.nextDouble() * 2 - 1) * jitC;
      for (var h = 0; h < hs; h++) {
        at[h] = (r.nextDouble() * 2 - 1) * ampJit;
      }
    }
    jit += (jt - jit) * 0.004;
    final f0 =
        notes[i ~/ per] *
        math.pow(
          2,
          (vibC * math.sin(2 * math.pi * 5.5 * i / _sr) + jit) / 1200,
        );
    var s = 0.0;
    for (var h = 0; h < hs; h++) {
      final f = f0 * (h + 1);
      if (f > 9000) break;
      aj[h] += (at[h] - aj[h]) * 0.004;
      ph[h] += 2 * math.pi * f / _sr;
      s += formant(f) * math.pow(10, aj[h] / 20) * math.sin(ph[h]);
    }
    s = level * s + noise * (r.nextDouble() * 2 - 1);
    x[2 * i] = s;
    x[2 * i + 1] = s;
  }
  return x;
}

/// A guard that hears a voice everywhere, at [notes] ([noteSec] each).
VocalTrack _track(Float32List x, List<double> notes, {double noteSec = 0.5}) {
  final frames = (x.length ~/ 2 + stftSize ~/ 2) ~/ stftHop + 1;
  final p = Float32List(frames)..fillRange(0, frames, 1);
  final f = Float32List(frames);
  for (var k = 0; k < frames; k++) {
    final i = (k * stftHop / (noteSec * _sr)).floor();
    f[k] = notes[i.clamp(0, notes.length - 1)];
  }
  return VocalTrack(stftHop, _sr, p, f);
}

double _diffDb(Float32List a, Float32List b, [int from = 0, int? to]) {
  var d = 0.0, e = 0.0;
  for (var i = from; i < (to ?? a.length); i++) {
    d += (a[i] - b[i]) * (a[i] - b[i]);
    e += a[i] * a[i];
  }
  return dbOf(d) - dbOf(e);
}

/// Power of [x] (interleaved) in [lo]-[hi] Hz over sample frames
/// [from, to) (dB).
double _bandDb(Float32List x, double lo, double hi, int from, int to) {
  final seg = Float32List.sublistView(x, 2 * from, 2 * to);
  final b = filterStereo(Float32List.fromList(seg), [
    Biquad.highpass(lo, _sr),
    Biquad.highpass(lo, _sr),
    Biquad.lowpass(hi, _sr),
    Biquad.lowpass(hi, _sr),
  ]);
  var s = 0.0;
  for (var i = b.length ~/ 4; i < b.length; i++) {
    s += b[i] * b[i];
  }
  return dbOf(s);
}

/// Snares: [count] noise bursts every 0.5 s rising over [riseMs]
/// (quadratically) and decaying over 40 ms.
Float32List _snares(double riseMs, {int count = 79, int seed = 3}) {
  final n = ((count + 1) * 0.5 * _sr).round();
  final x = Float32List(2 * n);
  final r = math.Random(seed);
  for (var h = 0; h < count; h++) {
    final o = (0.25 * _sr + h * 0.5 * _sr).round();
    final lvl = 0.3 + 0.2 * r.nextDouble();
    for (var i = 0; i < (0.25 * _sr).round(); i++) {
      final t = i / _sr * 1000;
      final env = t < riseMs
          ? math.pow(t / riseMs, 2).toDouble()
          : math.exp(-(t - riseMs) / 40);
      final v = lvl * env * (r.nextDouble() * 2 - 1);
      x[2 * (o + i)] += v;
      x[2 * (o + i) + 1] += v;
    }
  }
  return x;
}

void main() {
  group('vocal warble', () {
    const notes = <double>[220.0, 220, 220, 220, 220, 220, 220, 220];
    test('vibrato alone is a live voice: left as it is, nearly', () {
      final x = _voice(notes, vibC: 40);
      final t = _track(x, notes);
      final p = readPartials(x, _sr, t);
      final m = measureVox(x, _sr, t, p);
      expect(m.held, greaterThan(0.9));
      expect(m.warbleCents, lessThan(VoxRef.warbleCents));
      // (A few weak upper partials read past a human voice's jitter: they
      // move a hair.)
      final w = smoothWarble(x, _sr, p, 1);
      expect(w.share, lessThan(0.05));
      expect(_diffDb(x, w.audio, _sr, x.length - _sr), lessThan(-40));
    });

    test('random jitter over a vibrato is steadied, the vibrato kept', () {
      final x = _voice(notes, vibC: 40, jitC: 40, ampJit: 4);
      final t = _track(x, notes);
      final p = readPartials(x, _sr, t);
      final before = measureVox(x, _sr, t, p);
      expect(before.warbleCents, greaterThan(VoxRef.warbleCents));
      final w = smoothWarble(x, _sr, p, 1);
      expect(w.share, greaterThan(0.3));
      final p2 = readPartials(w.audio, _sr, t);
      final after = measureVox(w.audio, _sr, t, p2);
      expect(after.warbleCents, lessThan(before.warbleCents - 0.5));
      expect(after.swirlDb, lessThan(before.swirlDb));
      // The vibrato (the fundamental's swing) is still there, as wide.
      double swing(VoxPartials q) {
        final f = <double>[];
        for (var k = 20; k < q.frames - 20; k++) {
          if (q.bin[k * q.maxH] >= 0) f.add(q.freq[k * q.maxH].toDouble());
        }
        return percentile(f, 0.95) - percentile(f, 0.05);
      }

      expect(swing(p2), closeTo(swing(p), 0.15 * swing(p)));
      // A gentle change: the voice is the voice.
      expect(_diffDb(x, w.audio, _sr, x.length - _sr), lessThan(-12));
    });
  });

  group('vocal grain, harshness and bleed', () {
    const notes = <double>[220.0, 247, 262, 294, 330, 294, 262, 247];
    test('grain between the harmonics is taken down, the partials kept', () {
      final x = _voice(notes, noise: 0.05);
      final t = _track(x, notes);
      final p = readPartials(x, _sr, t);
      final before = measureVox(x, _sr, t, p);
      expect(before.valleyDb, greaterThan(VoxRef.valleyDb));
      final y = deepenValleys(x, _sr, p, amount: 1);
      final after = measureVox(y, _sr, t, readPartials(y, _sr, t));
      expect(after.valleyDb, lessThan(before.valleyDb - 1.5));
      // The voice itself (its partials) is where it was: what of the
      // output is the clean voice is all of it.
      final v0 = _voice(notes);
      var yv = 0.0, vv = 0.0;
      for (var i = 2 * _sr; i < 2 * 3 * _sr; i++) {
        yv += y[i] * v0[i];
        vv += v0[i] * v0[i];
      }
      expect(ampDb(yv / vv).abs(), lessThan(0.5));
    });

    test('a clean vocal has no valleys to deepen', () {
      final x = _voice(notes);
      final t = _track(x, notes);
      final m = measureVox(x, _sr, t);
      expect(m.valleyDb, lessThan(VoxRef.valleyDb));
    });

    test('harsh frames are held under the ceiling, clean frames untouched', () {
      // Four seconds of a voice; its second second shouts in 2-6 kHz.
      final x = _voice(notes.sublist(0, 8));
      final harsh = filterStereo(Float32List.fromList(x), [
        Biquad.highpass(2500, _sr),
        Biquad.highpass(2500, _sr),
        Biquad.lowpass(5000, _sr),
      ]);
      for (var i = _sr; i < 2 * _sr; i++) {
        x[2 * i] += 6 * harsh[2 * i];
        x[2 * i + 1] += 6 * harsh[2 * i + 1];
      }
      final t = _track(x, notes);
      const o = CleanOptions(studio: true);
      final plain = repairVocals(x, _sr, o, t, StudioReport(), CleanReport());
      final r = CleanReport();
      final ai = repairVocals(x, _sr, o, t, StudioReport(), r, ai: 1);
      final h0 = _bandDb(plain, 2000, 6000, _sr + 4096, 2 * _sr - 4096);
      final h1 = _bandDb(ai, 2000, 6000, _sr + 4096, 2 * _sr - 4096);
      expect(h1, lessThan(h0 - 1.5));
      // The clean seconds after it (once the cut has been released): the
      // same as without the ceiling.
      expect(
        _diffDb(plain, ai, 2 * (2.7 * _sr).round(), 2 * 4 * _sr - 2 * 4096),
        lessThan(-60),
      );
      expect(r.notes.any((n) => n.contains('ceiling')), isTrue);
    });

    test(
      'synth bleed in the vocal goes back to the synths, all of it kept',
      () {
        final v = _voice(notes);
        // Stabs: a chord in noise, on and off every 125 ms.
        final n = v.length ~/ 2;
        final r = math.Random(9);
        final other = Float32List(v.length);
        for (var i = 0; i < n; i++) {
          final on = (i ~/ (0.125 * _sr)) % 2 == 0 ? 1.0 : 0.0;
          var s = 0.0;
          for (final f in const [523.0, 659, 784, 1046, 1318, 1568]) {
            s += math.sin(2 * math.pi * f * i / _sr + f);
          }
          final w = on * (0.03 * s + 0.02 * (r.nextDouble() * 2 - 1));
          other[2 * i] = w;
          other[2 * i + 1] = w;
        }
        final stem = Float32List(v.length);
        for (var i = 0; i < v.length; i++) {
          stem[i] = v[i] + 0.3 * other[i];
        }
        final t = _track(stem, notes);
        final p = readPartials(stem, _sr, t);
        final b = readBleed(stem, other, _sr, t, p);
        expect(b.meanCorr, greaterThan(0.3));
        final out = takeBleed(stem, other, _sr, t, p, b, 1);
        final b2 = readBleed(out.vocal, other, _sr, t, p);
        expect(b2.meanCorr, lessThan(b.meanCorr - 0.05));
        // Nothing lost: the vocal and what was taken sum to the stem.
        for (var i = 0; i < stem.length; i += 997) {
          expect(out.vocal[i] + out.taken[i], closeTo(stem[i], 1e-6));
        }
      },
    );
  });

  group('attacks', () {
    test('smeared snares are sharpened, without adding anything', () {
      final x = _snares(15);
      final r = restoreAttacks(
        x,
        _sr,
        lo: 1500,
        hi: 6000,
        refCrest: AttackRef.snapCrest,
        refRise: AttackRef.snapRise,
        amount: 1,
      );
      expect(r.changed, isTrue);
      expect(r.after.riseMs, lessThan(r.before.riseMs - 1));
      // Only taken down: the stem is no louder anywhere.
      var e0 = 0.0, e1 = 0.0;
      for (var i = 0; i < x.length; i++) {
        e0 += x[i] * x[i];
        e1 += r.audio[i] * r.audio[i];
      }
      expect(e1, lessThanOrEqualTo(e0 * 1.001));
    });

    test('sharp snares are left as they are', () {
      final x = _snares(1);
      final r = restoreAttacks(
        x,
        _sr,
        lo: 1500,
        hi: 6000,
        refCrest: AttackRef.snapCrest,
        refRise: AttackRef.snapRise,
        amount: 1,
      );
      expect(r.changed, isFalse);
      expect(identical(r.audio, x), isTrue);
    });

    test('hits on the kick are the kick\'s: left alone', () {
      final x = _snares(15);
      final kicks = [
        for (var h = 0; h < 79; h++) (0.25 * _sr + h * 0.5 * _sr).round(),
      ];
      final r = restoreAttacks(
        x,
        _sr,
        lo: 1500,
        hi: 6000,
        refCrest: AttackRef.snapCrest,
        refRise: AttackRef.snapRise,
        amount: 1,
        kicks: kicks,
      );
      expect(identical(r.audio, x), isTrue);
    });
  });

  group('rebuild: vocals and synths', () {
    // Six 2 s bars: A B A B A B (A and B other melodies).
    const a = <double>[262, 294, 330, 294], b = <double>[392, 349, 330, 349];
    const bar = 2 * _sr;
    List<int> starts() => [for (var i = 0; i < 6; i++) i * bar];
    Float32List song({List<double> vowelA4 = _ah, bool glitch = true}) {
      final parts = <Float32List>[
        for (var i = 0; i < 6; i++)
          _voice(
            i.isEven ? a : b,
            vowel: i == 4 ? vowelA4 : _ah,
            seed: 10 + i,
            vibC: 15,
          ),
      ];
      final x = Float32List(6 * 2 * bar);
      for (var i = 0; i < 6; i++) {
        x.setAll(i * 2 * bar, parts[i]);
      }
      if (glitch) {
        // Bar 4 (A): a dropout at 900-2500 Hz for 0.4 s.
        final from = 4 * bar + (0.6 * _sr).round();
        final to = from + (0.4 * _sr).round();
        final seg = Float32List.sublistView(x, 2 * from, 2 * to);
        final band = filterStereo(Float32List.fromList(seg), [
          Biquad.highpass(900, _sr),
          Biquad.lowpass(2500, _sr),
        ]);
        for (var i = 0; i < seg.length; i++) {
          seg[i] -= 0.95 * band[i];
        }
      }
      return x;
    }

    VocalTrack track(Float32List x) =>
        _track(x, [for (var i = 0; i < 6; i++) ...(i.isEven ? a : b)]);

    test('a glitched take is filled in from its other takes', () {
      final x = song();
      final r = rebuildVocalBars(x, _sr, starts(), track(x), 1);
      expect(r.linked, greaterThanOrEqualTo(3));
      expect(r.undone, isFalse);
      final from = 4 * bar + (0.65 * _sr).round();
      final to = from + (0.3 * _sr).round();
      final ref = _bandDb(x, 1000, 2400, from - 4 * bar, to - 4 * bar);
      final was = _bandDb(x, 1000, 2400, from, to);
      final now = _bandDb(r.audio, 1000, 2400, from, to);
      expect(ref - was, greaterThan(3));
      expect(now, greaterThan(was + 1));
      // The B bars (another melody) are not touched by the A bars.
      expect(
        _diffDb(x, r.audio, 2 * bar + 8192, 2 * 2 * bar - 8192),
        lessThan(-40),
      );
    });

    test('different melodies are never matched', () {
      final x = song(glitch: false);
      final bars = barOccurrences(
        monoOf(x),
        _sr,
        starts(),
        minSimilarity: rbVocalSimilarity,
        minChroma: rbVocalChroma,
        minTimbre: rbVocalTimbre,
        minRefs: 1,
      );
      for (var i = 0; i < 6; i++) {
        for (final ref in bars.occ[i].refs) {
          expect(ref.index.isEven, i.isEven, reason: 'bar $i ~ ${ref.index}');
        }
      }
    });

    test('the same melody with other words is left as it is', () {
      final x = song(vowelA4: _ee);
      final r = rebuildVocalBars(x, _sr, starts(), track(x), 1);
      // Bar 4 sings other words: it keeps its own sound.
      expect(
        _diffDb(x, r.audio, 2 * 4 * bar + 8192, 2 * 5 * bar - 8192),
        lessThan(-40),
      );
    });

    test('synth bars with other chords are not repetitions', () {
      // The same rhythm and sound, other notes: C major and A minor.
      Float32List chord(List<double> fs, int seed) {
        final r = math.Random(seed);
        final x = Float32List(2 * bar);
        for (var i = 0; i < bar; i++) {
          final gate = (i ~/ (0.25 * _sr)) % 2 == 0 ? 1.0 : 0.3;
          var s = 0.0;
          for (final f in fs) {
            for (var h = 1; h <= 6; h++) {
              s += math.sin(2 * math.pi * f * h * i / _sr) / h;
            }
          }
          final v = gate * (0.02 * s + 0.002 * (r.nextDouble() * 2 - 1));
          x[2 * i] = v;
          x[2 * i + 1] = v;
        }
        return x;
      }

      final c = [261.6, 329.6, 392.0], am = [220.0, 261.6, 329.6];
      final x = Float32List(6 * 2 * bar);
      for (var i = 0; i < 6; i++) {
        x.setAll(i * 2 * bar, chord(i.isEven ? c : am, i));
      }
      final bars = barOccurrences(
        monoOf(x),
        _sr,
        starts(),
        minSimilarity: rbSynthSimilarity,
        minChroma: rbSynthChroma,
      );
      for (var i = 0; i < 6; i++) {
        for (final ref in bars.occ[i].refs) {
          expect(ref.index.isEven, i.isEven, reason: 'bar $i ~ ${ref.index}');
        }
      }
      expect(bars.linked, 6);
    });
  });

  group('human and pro tracks', () {
    test(
      'the AI score is 0 for a human-made stem\'s depth, 1 for an AI one',
      () {
        expect(aiRender(15.5), 0);
        expect(aiRender(21.7), 0);
        expect(aiRender(13.5), 1);
        expect(aiRender(11.2), 1);
      // Grainy synths but crisp snares: a dense pro mix, not an AI render.
      expect(aiRender(11.2, 6.8), 0);
      expect(aiRender(12.3, 2.7), 1);
      },
    );

    test('a score of 0 leaves the vocal and the drums as they are', () {
      const notes = <double>[220.0, 247, 262, 294];
      final x = _voice(notes, jitC: 40, noise: 0.004);
      final v = refineVocals(x, x, _sr, _track(x, notes), 0);
      expect(identical(v.vocal, x), isTrue);
      expect(v.toOther, isNull);
      final s = _snares(15);
      final at = restoreAttacks(
        s,
        _sr,
        lo: 1500,
        hi: 6000,
        refCrest: AttackRef.snapCrest,
        refRise: AttackRef.snapRise,
        amount: 0,
      );
      expect(identical(at.audio, s), isTrue);
      final rv = repairVocals(
        x,
        _sr,
        const CleanOptions(studio: true),
        _track(x, notes),
        StudioReport(),
        CleanReport(),
      );
      final rv0 = repairVocals(
        x,
        _sr,
        const CleanOptions(studio: true),
        _track(x, notes),
        StudioReport(),
        CleanReport(),
        ai: 0,
      );
      expect(_diffDb(rv, rv0), lessThan(-120));
    });
  });
}
