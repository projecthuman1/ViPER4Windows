// Cleanify Studio's kick shape, tone gate and stem consistency on
// synthetic stems: a pro-style kick meets its reference and is left
// alone, a muddy kick's tail ring and boom are eased with its sub kept,
// the kind of kick is read from the tempo and the grid (a slow kick's
// tempo too), a mix off its tonal target in one band only is left alone
// while an imbalance is corrected, a part off the others is brought to
// them while a bend they all make is kept, the stems end up in tune with
// each other, only the part further off moves, a correction that takes a
// stem further off is given back, the bass's sub notes follow the parts
// around them, Rebuild moves only the bass's sub (the whole bass when
// its partials are off too), and a part a quarter tone off all song is
// no yardstick for the others.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/clean/clean_dsp.dart';
import 'package:viper4windows/services/clean/clean_dynamics.dart';
import 'package:viper4windows/services/clean/clean_kickshape.dart';
import 'package:viper4windows/services/clean/clean_rebuild.dart';
import 'package:viper4windows/services/clean/clean_rebuild_notes.dart';
import 'package:viper4windows/services/clean/clean_stemtune.dart';
import 'package:viper4windows/services/clean/clean_tone.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart'
    show estimateTuning;

const _sr = 44100;

double _hz(double midi) => 440 * math.pow(2, (midi - 69) / 12).toDouble();

/// A four-on-the-floor kick track at [bpm] for [seconds]: each hit a
/// pitch sweep from 900 Hz down to a 55 Hz sub that rings until the next
/// hit (a hard-dance kick); [ring] and [boom] add a 450 Hz and a 120 Hz
/// partial that sustain through the tail (an AI kick's muddy tail).
/// Returns the stereo track and the hits' starts.
({Float32List x, List<int> starts}) _kicks(
  double bpm,
  double seconds, {
  double ring = 0,
  double boom = 0,
}) {
  final n = (seconds * _sr).round();
  final x = Float32List(2 * n);
  final beat = (60 / bpm * _sr).round();
  final starts = <int>[];
  for (var o = (0.1 * _sr).round(); o + beat < n; o += beat) {
    starts.add(o);
    var ph = 0.0;
    for (var i = 0; i < beat; i++) {
      final t = i / _sr;
      final f = 55 + 845 * math.exp(-t / 0.02);
      ph += 2 * math.pi * f / _sr;
      final env = math.min(1.0, i / 20) * math.exp(-t / 0.25);
      var v = 0.6 * math.sin(ph) * env;
      // The tail's partials swell in after the head.
      final tail = math.min(1.0, t / 0.06) * math.exp(-t / 0.3);
      v += ring * math.sin(2 * math.pi * 450 * t) * tail;
      v += boom * math.sin(2 * math.pi * 120 * t) * tail;
      x[2 * (o + i)] = v;
      x[2 * (o + i) + 1] = v;
    }
  }
  return (x: x, starts: starts);
}

/// The energy of [x]'s mono sum in [lo]-[hi] Hz over the frames of
/// [from]..[to] after each of [starts].
double _bandAfter(
  Float32List x,
  List<int> starts,
  double lo,
  double hi,
  double from,
  double to,
) {
  final y = filterMono(monoOf(x), [
    Biquad.highpass(lo, _sr),
    Biquad.highpass(lo, _sr),
    Biquad.lowpass(hi, _sr),
    Biquad.lowpass(hi, _sr),
  ]);
  var e = 0.0;
  for (final s in starts) {
    for (var i = s + (from * _sr).round(); i < s + (to * _sr).round(); i++) {
      if (i < y.length) e += y[i] * y[i];
    }
  }
  return e;
}

void main() {
  group('kick shape', () {
    test('a pro-style hard-dance kick meets its reference and is left '
        'unchanged', () {
      final k = _kicks(150, 20);
      final ref = kickRefFor(bpm: 150, regularity: 1, hits: k.starts.length);
      expect(ref, same(KickRef.hardDance));
      final shape = measureKickShape(k.x, _sr, k.starts);
      expect(shape.valid, isTrue);
      final plan = planKickShape(shape, ref!, 1);
      expect(plan.any, isFalse, reason: '$shape');
      // Applied anyway, a plan of nothing changes nothing.
      final y = Float32List.fromList(k.x);
      shapeKicks(y, _sr, k.starts, plan);
      for (var i = 0; i < y.length; i++) {
        expect(y[i], k.x[i]);
      }
    });

    test('a muddy kick has its tail ring and boom eased, its sub and '
        'head kept', () {
      final k = _kicks(150, 20, ring: 0.25, boom: 0.5);
      final shape = measureKickShape(k.x, _sr, k.starts);
      final plan = planKickShape(shape, KickRef.hardDance, 1);
      expect(plan.ringDb, greaterThan(3));
      expect(plan.boomDb, greaterThan(1));
      expect(plan.tokDb, 0);
      final y = Float32List.fromList(k.x);
      shapeKicks(y, _sr, k.starts, plan);
      final after = measureKickShape(y, _sr, k.starts);
      expect(after.ring, lessThan(shape.ring - 3));
      expect(after.boom, lessThan(shape.boom - 1));
      // The sub tail (35-80 Hz, 100-300 ms) and the head (0-40 ms) stay.
      double db(double e) => 10 * math.log(e) / math.ln10;
      expect(
        db(_bandAfter(y, k.starts, 35, 80, 0.1, 0.3)) -
            db(_bandAfter(k.x, k.starts, 35, 80, 0.1, 0.3)),
        closeTo(0, 0.5),
      );
      expect(
        db(_bandAfter(y, k.starts, 35, 2000, 0, 0.04)) -
            db(_bandAfter(k.x, k.starts, 35, 2000, 0, 0.04)),
        closeTo(0, 0.5),
      );
    });

    test('a slow kick (85 BPM, every beat) reads its tempo', () {
      final k = _kicks(85, 30);
      final s = findKicks(monoOf(k.x), _sr);
      expect(s.bpm, closeTo(85, 2));
      expect(s.regularity, greaterThan(0.9));
      // ... and is no kind of dance kick.
      expect(
        kickRefFor(bpm: s.bpm, regularity: s.regularity, hits: 200),
        isNull,
      );
    });

    test('the kind of kick comes from the tempo and the grid', () {
      expect(kickRefFor(bpm: 150, regularity: 0.8, hits: 200), isNotNull);
      expect(kickRefFor(bpm: 124, regularity: 0.9, hits: 200), KickRef.dance);
      // Broken beats, ballads, too few hits: none.
      expect(kickRefFor(bpm: 150, regularity: 0.3, hits: 200), isNull);
      expect(kickRefFor(bpm: 95, regularity: 0.9, hits: 200), isNull);
      expect(kickRefFor(bpm: 150, regularity: 0.9, hits: 10), isNull);
      // Every hit on a grid of 150 BPM (one missing: two beats).
      final beat = 60 / 150 * _sr;
      final grid = [
        for (var q = 0; q < 64; q++)
          if (q != 20) (q * beat).round(),
      ];
      expect(hitRegularity(grid, _sr, 150), closeTo(1, 1e-9));
      final rnd = math.Random(3);
      var t = 0.0;
      final loose = <int>[];
      for (var q = 0; q < 64; q++) {
        t += beat * (0.6 + 0.9 * rnd.nextDouble());
        loose.add(t.round());
      }
      expect(hitRegularity(loose, _sr, 150), lessThan(0.4));
    });
  });

  group('tone', () {
    // 20 s of pink-ish noise (close to the pop target) plus a sine at
    // [hz] Hz, [amp].
    Float32List pinkWith(double hz, double amp) {
      final r = math.Random(5);
      final n = 20 * _sr;
      final x = Float32List(2 * n);
      var b0 = 0.0, b1 = 0.0, b2 = 0.0, lp = 0.0;
      for (var i = 0; i < n; i++) {
        final w = r.nextDouble() - 0.5;
        b0 = 0.99765 * b0 + w * 0.0990460;
        b1 = 0.96300 * b1 + w * 0.2965164;
        b2 = 0.57000 * b2 + w * 1.0526913;
        // Its top eased a little (a 10 kHz one-pole low-pass).
        lp += 0.76 * (0.2 * (b0 + b1 + b2 + w * 0.1848) - lp);
        var v = lp;
        v += amp * math.sin(2 * math.pi * hz * i / _sr);
        x[2 * i] = v;
        x[2 * i + 1] = v;
      }
      return x;
    }

    test('one band off its target is the mix\'s own: left alone', () {
      final x = pinkWith(80, 0.25);
      final z = Float32List(x.length);
      final plan = planTone([z, z, x, z], _sr, dance: false);
      expect(plan.measured[1] - ToneTarget.pop.level[1], greaterThan(5));
      expect(plan.any, isFalse);
    });

    test('two bands off is an imbalance: corrected', () {
      final x = pinkWith(80, 0.25);
      // ... and a heavy 40 Hz sub as well.
      for (var i = 0; i < x.length ~/ 2; i++) {
        final v = 0.4 * math.sin(2 * math.pi * 40 * i / _sr);
        x[2 * i] += v;
        x[2 * i + 1] += v;
      }
      final z = Float32List(x.length);
      final plan = planTone([z, z, x, z], _sr, dance: false);
      expect(plan.any, isTrue);
      expect(plan.correction[1], lessThan(-0.5));
    });
  });

  group('stem consistency', () {
    StemTuning tuning(List<double> cents, [double strength = 0.8]) =>
        StemTuning(
          [for (var i = 0; i < cents.length; i++) 3.0 + 3 * i],
          cents,
          [for (final _ in cents) strength],
        );

    test('a part off the others is brought to them; a bend they all '
        'make is kept', () {
      // 16 windows: the synths 16 cents sharp in 4-8; every part 30 cents
      // flat in 11-13 (a pitch dive).
      List<double> line(double Function(int i) f) => [
        for (var i = 0; i < 16; i++) f(i),
      ];
      double dive(int i) => i >= 11 && i <= 13 ? -30 : 0;
      final stems = [
        tuning(line(dive)),
        tuning(line((i) => dive(i) + 1)),
        tuning(line((i) => dive(i) + (i >= 4 && i <= 8 ? 16 : 0))),
      ];
      for (var s = 0; s < 3; s++) {
        final c = stemCorrection(
          stems[s],
          0,
          local: localReference(stems, s, 0),
        );
        for (var i = 0; i < 16; i++) {
          if (s == 2 && i >= 4 && i <= 8) {
            expect(c[i], closeTo(-16, 2.5), reason: 'synths window $i');
          } else {
            expect(c[i], 0, reason: 'stem $s window $i');
          }
        }
      }
      // Against the song's average alone the dive would have been
      // "corrected" (that is what the local reference prevents).
      final plain = stemCorrection(stems[0], 0);
      expect(plain.sublist(11, 14).any((v) => v != 0), isTrue);
    });

    test('the stems end up in tune with each other', () {
      // A bass and synths 30 s long; the synths 18 cents sharp from 6 to
      // 24 s.
      final bass = Float32List(2 * 30 * _sr);
      final synths = Float32List(2 * 30 * _sr);
      for (var i = 0; i < 30 * _sr; i++) {
        final t = i / _sr;
        var b = 0.0, s = 0.0;
        for (final h in [1, 2, 3, 4]) {
          b += 0.15 / h * math.sin(2 * math.pi * h * _hz(45) * t);
        }
        final off = t >= 6 && t < 24 ? 18 : 0;
        for (final m in [60, 64, 67]) {
          s += 0.1 * math.sin(2 * math.pi * _hz(m + off / 100) * t);
        }
        bass[2 * i] = bass[2 * i + 1] = b;
        synths[2 * i] = synths[2 * i + 1] = s;
      }
      final t = [peakTuning(bass, _sr), peakTuning(synths, _sr)];
      final ref = referenceTuning([...t, ...t])!;
      final corr = stemCorrection(t[1], ref, local: localReference(t, 1, ref));
      final fixed = applyStemTuning(synths, _sr, t[1], corr);
      final after = peakTuning(fixed, _sr);
      // Per window where both read: how far apart the two are (cents).
      List<double> apart(StemTuning a, StemTuning b) => [
        for (var i = 0; i < math.min(a.cents.length, b.cents.length); i++)
          if (a.strength[i] > 0 && b.strength[i] > 0)
            () {
              final d = (a.cents[i] - b.cents[i]).abs() % 100;
              return math.min(d, 100 - d);
            }(),
      ];
      final was = apart(t[0], t[1]), now = apart(t[0], after);
      expect(was.reduce(math.max), greaterThan(14));
      expect(percentile(now, 0.5), lessThan(3));
      expect(now.reduce(math.max), lessThan(was.reduce(math.max) / 2));
    });

    test('two parts measured against each other: only the one further '
        'off moves', () {
      // Bass at the song's tuning, synths 16 cents sharp, no vocal: each
      // reads off the other.
      final stems = [
        tuning(List.filled(8, 0.0), 0),
        tuning(List.filled(8, -2.0)),
        tuning([for (var i = 0; i < 8; i++) i >= 2 && i <= 5 ? 14.0 : -2]),
      ];
      final c = [
        for (var s = 0; s < 3; s++)
          stemCorrection(stems[s], -2, local: localReference(stems, s, -2)),
      ];
      final one = oneMovesPerWindow(c);
      for (var i = 0; i < 8; i++) {
        expect(one[1][i], 0);
        expect(one[2][i], i >= 2 && i <= 5 ? closeTo(-16, 3) : 0);
      }
    });

    test('a part a quarter tone off the whole song is no yardstick', () {
      // Vocals and synths on the grid; the bass's partials 35 cents flat
      // all song (not moved: sharp or flat cannot be told).
      final stems = [
        tuning(List.filled(10, 0.0)),
        tuning(List.filled(10, -35.0)),
        tuning(List.filled(10, 1.0)),
      ];
      final loc = localReference(stems, 2, 0);
      for (final v in loc) {
        expect(v, closeTo(0, 1));
      }
      expect(
        stemCorrection(stems[2], 0, local: loc).every((c) => c == 0),
        isTrue,
      );
      expect(stemCorrection(stems[1], 0).every((c) => c == 0), isTrue);
    });

    test('a correction that takes a stem further off is given back', () {
      final before = tuning([0, 0, 10, 10, 0]);
      final after = tuning([0, 0, -2, 25, 0]);
      final local = <double>[0, 0, 0, 0, 0];
      final k = keepConsistent([0, 0, -10, 15, 0], before, after, local, local);
      expect(k.corr, [0, 0, -10, 0, 0]);
      expect(k.undone, 1);
    });

    test('the bass sub follows the parts around it', () {
      final notes = [
        for (var q = 0; q < 20; q++)
          RbNote(q * 0.5, q * 0.5 + 0.4, _hz(33 + 0.2)),
      ];
      // Everywhere the others play at the grid: every note moves 20 cents.
      final p = planBassShifts(notes);
      expect(p.moved, 20);
      // Where the others play 20 cents sharp (from 5 s on) those notes
      // already sit with them and stay.
      final q = planBassShifts(notes, targetAt: (s) => s >= 5 ? 20 : 0);
      expect(q.moved, 10);
      for (final n in notes) {
        expect(n.shift, n.start >= 5 ? 0 : closeTo(-20, 0.5));
      }
    });

    test('a bass on the grid with its notes scattered (slides, vibrato) '
        'keeps them', () {
      final rnd = math.Random(7);
      final notes = [
        for (var q = 0; q < 40; q++)
          RbNote(
            q * 0.5,
            q * 0.5 + 0.4,
            _hz(33 + (rnd.nextDouble() * 2 - 1) * 0.3),
          ),
      ];
      final p = planBassShifts(notes);
      expect(p.median.abs(), lessThan(8));
      expect(p.moved, 0);
    });

    /// A bass whose sub sits 20 cents sharp, its upper partials [upCents]
    /// off, over synths on the grid, through Rebuild ([whole]: moved
    /// whole).
    Future<({Float32List bass, Float32List out, RebuildReport report})>
    rebuildBass(double upCents, {bool whole = false}) async {
      const secs = 10;
      final bass = Float32List(2 * secs * _sr);
      for (var q = 0; q < 26; q++) {
        final at = (0.1 * _sr + q * 0.37 * _sr).round();
        final f0 = _hz(33.0 + 0.2 + q % 3);
        final up = _hz(69.0 + upCents / 100 + q % 3);
        for (var i = 0; i < (0.33 * _sr).round(); i++) {
          final env =
              math.min(1.0, i / 80) * math.min(1.0, (0.33 * _sr - i) / 200);
          var v = 0.5 * math.sin(2 * math.pi * f0 * i / _sr);
          v += 0.12 * math.sin(2 * math.pi * up * i / _sr);
          v += 0.06 * math.sin(2 * math.pi * 2 * up * i / _sr);
          bass[2 * (at + i)] = v * env;
          bass[2 * (at + i) + 1] = v * env;
        }
      }
      // Synths on the grid (the song precise: no consensus, only the
      // notes move).
      final synths = Float32List(bass.length);
      for (var i = 0; i < secs * _sr; i++) {
        var v = 0.0;
        for (final m in [60, 64, 67]) {
          v += 0.1 * math.sin(2 * math.pi * _hz(m.toDouble()) * i / _sr);
        }
        synths[2 * i] = synths[2 * i + 1] = v;
      }
      final r = await rebuildStems(
        Float32List(bass.length),
        bass,
        synths,
        _sr,
        1,
        refCents: 0,
        wholeBass: whole,
      );
      return (bass: bass, out: r.bass, report: r.report);
    }

    Float32List high(Float32List x) => filterMono(monoOf(x), [
      Biquad.highpass(300, _sr),
      Biquad.highpass(300, _sr),
    ]);

    test('Rebuild moves only the bass sub, its upper partials stay', () async {
      // (An AI bass whose sub and partials disagree: the partials on the
      // grid.)
      final r = await rebuildBass(0);
      final bass = r.bass;
      expect(r.report.consensus, 0);
      expect(r.report.moved, greaterThan(20));
      expect(r.report.bassCents, closeTo(20, 2));
      // The sub's notes are on the grid now.
      final again = bassNotes(monoOf(bassSub(r.out, _sr)), _sr);
      final dev = percentile([for (final n in again) n.cents.abs()], 0.5);
      expect(dev, lessThan(5));
      // Over 300 Hz the stem is as it was.
      final h0 = high(bass), h1 = high(r.out);
      var e = 0.0, d = 0.0;
      for (var i = 0; i < h0.length; i++) {
        e += h0[i] * h0[i];
        d += (h1[i] - h0[i]) * (h1[i] - h0[i]);
      }
      expect(10 * math.log(d / e) / math.ln10, lessThan(-25));
      expect(estimateTuning(h1, _sr).cents.abs(), lessThan(3));
    });

    test('a bass off as a whole (its partials too) is moved whole', () async {
      final r = await rebuildBass(20, whole: true);
      expect(r.report.moved, greaterThan(20));
      expect(estimateTuning(high(r.bass), _sr).cents, closeTo(20, 3));
      expect(estimateTuning(high(r.out), _sr).cents.abs(), lessThan(4));
    });
  });
}
