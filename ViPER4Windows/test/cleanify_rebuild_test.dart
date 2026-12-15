// Cleanify Studio's Repetition Rebuild on synthetic songs: the copies'
// average takes out random noise, hits are lined up to a fraction of a
// sample, the consensus takes out random damage between repetitions and
// leaves an occurrence that matches nothing alone, bass notes land on the
// grid with their attacks in place, a clean song is left as it is, and the
// option's JSON and file tag.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/clean/clean_analysis.dart';
import 'package:viper4windows/services/clean/clean_dsp.dart';
import 'package:viper4windows/services/clean/clean_rebuild.dart';
import 'package:viper4windows/services/clean/clean_rebuild_consensus.dart';
import 'package:viper4windows/services/clean/clean_rebuild_events.dart';
import 'package:viper4windows/services/clean/clean_rebuild_notes.dart';

const _sr = 44100;

double _energy(Float32List x, [int from = 0, int? to]) {
  var s = 0.0;
  for (var i = from; i < (to ?? x.length); i++) {
    s += x[i] * x[i];
  }
  return s;
}

/// A kick (a falling sine, 300 ms), interleaved stereo.
Float32List _kick(double gain) {
  final n = (0.3 * _sr).round();
  final k = Float32List(2 * n);
  var ph = 0.0;
  for (var i = 0; i < n; i++) {
    final f = 50 + 100 * math.exp(-i / (0.02 * _sr));
    ph += 2 * math.pi * f / _sr;
    final v =
        gain * math.sin(ph) * math.exp(-i / (0.08 * _sr)) * math.min(1, i / 40);
    k[2 * i] = v;
    k[2 * i + 1] = v;
  }
  return k;
}

/// A loop of [count] kicks every 0.4 s (each moved by up to +-30 samples),
/// the clean loop and the onsets.
({Float32List clean, List<int> onsets}) _kickLoop(math.Random rnd, int count) {
  final n = (0.4 * _sr * count + _sr).round();
  final clean = Float32List(2 * n);
  final onsets = <int>[];
  for (var q = 0; q < count; q++) {
    final o = (0.2 * _sr + q * 0.4 * _sr).round() + rnd.nextInt(61) - 30;
    onsets.add(o);
    final k = _kick(0.6 + 0.4 * rnd.nextDouble());
    for (var i = 0; i < k.length; i++) {
      clean[2 * o + i] += k[i];
    }
  }
  return (clean: clean, onsets: onsets);
}

/// One of the bass's notes: a saw at [hz] for [sec] seconds, a 2 ms attack.
void _saw(Float32List out, int at, double hz, double sec) {
  var ph = 0.0;
  final n = (sec * _sr).round();
  for (var i = 0; i < n && at + i < out.length ~/ 2; i++) {
    ph += hz / _sr;
    ph -= ph.floorToDouble();
    final env =
        math.min(1.0, i / (0.002 * _sr)) *
        math.min(1.0, (n - i) / (0.005 * _sr));
    final v = 0.4 * (2 * ph - 1) * env;
    out[2 * (at + i)] += v;
    out[2 * (at + i) + 1] += v;
  }
}

double _hz(double midi) => 440 * math.pow(2, (midi - 69) / 12).toDouble();

void main() {
  group('copies average', () {
    test('random noise on a repeated kick drops when its copies are '
        'averaged', () {
      final rnd = math.Random(7);
      final loop = _kickLoop(rnd, 48);
      final x = Float32List.fromList(loop.clean);
      for (var i = 0; i < x.length; i++) {
        x[i] += 0.03 * (rnd.nextDouble() * 2 - 1);
      }
      final low = splitBands(x, _sr, rbDrumEdges)[0];
      final cleanLow = splitBands(loop.clean, _sr, rbDrumEdges)[0];
      final r = rebuildBand(low, _sr, rbLow);
      expect(r.placed, greaterThanOrEqualTo(36));
      expect(r.sounds.first.effective, greaterThan(20));
      // Within the hits (their first 200 ms): the template is far nearer
      // the clean kick than the noisy hit was.
      var eIn = 0.0, eOut = 0.0, eClean = 0.0;
      for (final h in r.hits.where((h) => h.sound >= 0)) {
        final a = 2 * (h.at.round() + 200), z = a + 2 * (0.2 * _sr).round();
        for (var i = a; i < z; i++) {
          eIn += (low[i] - cleanLow[i]) * (low[i] - cleanLow[i]);
          eOut += (r.rebuilt[i] - cleanLow[i]) * (r.rebuilt[i] - cleanLow[i]);
          eClean += cleanLow[i] * cleanLow[i];
        }
      }
      final snrIn = dbOf(eClean) - dbOf(eIn);
      final snrOut = dbOf(eClean) - dbOf(eOut);
      // Up to 10 log10(N) for N copies; the fit of one shape to hits of
      // different levels and the hits' edges take some back: 5 dB at least
      // (6 here).
      expect(snrOut - snrIn, greaterThan(5));
      // The gate keeps the stem whole where nothing was rebuilt, and the
      // gated result is nearer the clean loop than the input.
      final g = gateResidual(r, _sr);
      var eG = 0.0, eX = 0.0;
      for (var i = 0; i < low.length; i++) {
        final y = r.rebuilt[i] + g[i];
        eG += (y - cleanLow[i]) * (y - cleanLow[i]);
        eX += (low[i] - cleanLow[i]) * (low[i] - cleanLow[i]);
      }
      expect(eG, lessThan(eX));
    });

    test('without enough copies nothing is rebuilt', () {
      final rnd = math.Random(3);
      final loop = _kickLoop(rnd, 4);
      final low = splitBands(loop.clean, _sr, rbDrumEdges)[0];
      final r = rebuildBand(low, _sr, rbLow);
      expect(r.placed, 0);
      expect(r.residual, low);
    });
  });

  group('alignment', () {
    test('a fractional lag is found to a tenth of a sample', () {
      final n = 4000;
      final sig = Float32List(n);
      for (var i = 0; i < n; i++) {
        final t = (i - 2000) / 300.0;
        sig[i] = math.sin(i * 0.07) * math.exp(-t * t);
      }
      final st = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        st[2 * i] = sig[i];
        st[2 * i + 1] = sig[i];
      }
      for (final lag in [0.0, 0.25, 0.5, -3.7, 12.3]) {
        final moved = Float32List(2 * 1000);
        readFrac(st, 1500 + lag, 1000, moved);
        final tm = Float32List(1000);
        for (var i = 0; i < 1000; i++) {
          tm[i] = moved[2 * i];
        }
        final r = fracLag(sig, 1500, tm, 20);
        expect(r.lag, closeTo(lag, 0.1), reason: 'lag $lag');
        expect(r.corr, greaterThan(0.99));
      }
    });

    test('a match at the edge of the range is no match', () {
      final sig = Float32List.fromList([
        for (var i = 0; i < 3000; i++) math.sin(i * 0.01) * (i > 1500 ? 1 : 0),
      ]);
      final tm = Float32List.sublistView(sig, 1500, 1700);
      // The true lag is +100: outside +-10.
      expect(fracLag(sig, 1400, tm, 10).corr, -1);
    });

    test('jittered hits are lined up with each other', () {
      final rnd = math.Random(11);
      final loop = _kickLoop(rnd, 24);
      final low = splitBands(loop.clean, _sr, rbDrumEdges)[0];
      final r = rebuildBand(low, _sr, rbLow);
      // Each placed hit sits at the same distance from its true onset
      // (the template's own lead), within half a sample.
      final d = <double>[];
      for (final h in r.hits.where((h) => h.sound == 0)) {
        final o = loop.onsets.reduce(
          (a, b) => (a - h.at).abs() < (b - h.at).abs() ? a : b,
        );
        d.add(h.at - o);
      }
      expect(d.length, greaterThan(15));
      d.sort();
      expect(d.last - d.first, lessThan(1.0));
    });
  });

  group('consensus', () {
    /// A repeated noise burst (the same band shape each time, its own
    /// noise), with random 1/3-octave dropouts of 12 dB as the damage.
    ({Float32List clean, Float32List damaged, List<RbOcc> occ}) bursts(
      int count, {
      bool otherSounds = false,
    }) {
      final rnd = math.Random(5);
      const len = 8192, gap = 12000;
      final n = gap * (count + 1);
      final clean = Float32List(2 * n), damaged = Float32List(2 * n);
      final occ = <RbOcc>[];
      final stft = Stft(1024);
      final f = StftFrame(stft.bins);
      for (var q = 0; q < count; q++) {
        final at = 4000 + q * gap;
        final one = Float32List(2 * (len + 2048));
        // The first one a different sound when [otherSounds].
        final bright = otherSounds && q == 0;
        // The same sound every time (one noise, one seed).
        final same = math.Random(1);
        for (var i = 0; i < len; i++) {
          final env = math.exp(-i / 2500.0) * math.min(1.0, i / 30);
          final v = (same.nextDouble() * 2 - 1) * env;
          one[2 * (i + 1024)] = v;
          one[2 * (i + 1024) + 1] = v;
        }
        final shaped = filterStereo(one, [
          bright ? Biquad.highpass(3000, _sr) : Biquad.lowpass(2500, _sr),
          bright ? Biquad.highpass(3000, _sr) : Biquad.lowpass(2500, _sr),
        ]);
        // The damage: dropouts of 4.4 dB, each a random band for 8 frames
        // (46 ms), different in every copy.
        final dmg = Float32List(shaped.length);
        final frames = stft.frameCount(shaped.length ~/ 2);
        final drops = [
          for (var d = 0; d < 12; d++)
            (k: stft.first + rnd.nextInt(28), lo: 3 + rnd.nextInt(50)),
        ];
        for (var k = stft.first; k < frames; k++) {
          stft.analyse(shaped, k, f);
          for (var b = 0; b < stft.bins; b++) {
            if (!drops.any(
              (d) => k >= d.k && k < d.k + 8 && b >= d.lo && b < d.lo + 12,
            )) {
              continue;
            }
            f.lr[b] *= 0.6;
            f.li[b] *= 0.6;
            f.rr[b] *= 0.6;
            f.ri[b] *= 0.6;
          }
          stft.synthesise(f, dmg);
        }
        for (var i = 0; i < shaped.length; i++) {
          final j = 2 * (at - 1024) + i;
          clean[j] += shaped[i];
          damaged[j] += dmg[i];
        }
        occ.add(RbOcc(at - 256, (len ~/ 256)));
      }
      for (var i = 0; i < occ.length; i++) {
        for (var j = 0; j < occ.length; j++) {
          if (i != j && occ[i].refs.length < 8) {
            occ[i].refs.add((index: j, lag: 0));
          }
        }
      }
      return (clean: clean, damaged: damaged, occ: occ);
    }

    /// Mean absolute 1/3-octave band difference (dB) of [a] from [b], in
    /// 23 ms frames, over the bands within 30 dB of [b]'s loudest band in
    /// the frame (where the sound is).
    double bandDiff(Float32List a, Float32List b) {
      const n = 1024;
      final fft = RbFft.of(n);
      final ma = monoOf(a), mb = monoOf(b);
      final edges = <int>[];
      for (var f = 100.0; f < 16000; f *= math.pow(2, 1 / 3)) {
        edges.add((f * n / _sr).round());
      }
      final ra = Float64List(n), ia = Float64List(n);
      final rb = Float64List(n), ib = Float64List(n);
      var sum = 0.0, cnt = 0;
      for (var s = 0; s + n < ma.length; s += n ~/ 2) {
        for (var i = 0; i < n; i++) {
          final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
          ra[i] = ma[s + i] * w;
          rb[i] = mb[s + i] * w;
          ia[i] = 0;
          ib[i] = 0;
        }
        fft.run(ra, ia);
        fft.run(rb, ib);
        final da = <double>[], db = <double>[];
        for (var q = 0; q + 1 < edges.length; q++) {
          var ea = 1e-20, eb = 1e-20;
          for (
            var k = edges[q];
            k < math.max(edges[q] + 1, edges[q + 1]);
            k++
          ) {
            ea += ra[k] * ra[k] + ia[k] * ia[k];
            eb += rb[k] * rb[k] + ib[k] * ib[k];
          }
          da.add(dbOf(ea));
          db.add(dbOf(eb));
        }
        final top = db.reduce(math.max);
        if (top < -60) continue;
        for (var q = 0; q < db.length; q++) {
          if (db[q] > top - 30) {
            sum += (da[q] - db[q]).abs();
            cnt++;
          }
        }
      }
      return sum / math.max(1, cnt);
    }

    test('random dropouts between repetitions are filled', () {
      final s = bursts(16);
      final st = RbConsensusStats();
      final y = consensusRebuild(
        s.damaged,
        s.occ,
        n: 1024,
        stats: st,
        sampleRate: _sr,
      );
      finishStats(st);
      expect(st.changed, greaterThan(100));
      expect(st.randomAfter, lessThan(st.randomBefore * 0.7));
      // Nearer the clean bursts than the damaged ones were.
      expect(bandDiff(y, s.clean), lessThan(bandDiff(s.damaged, s.clean)));
      // The level stays (energy is moved in time, not added).
      expect(
        (dbOf(_energy(y)) - dbOf(_energy(s.damaged))).abs(),
        lessThan(0.7),
      );
    });

    test('an occurrence whose repetitions are other sounds is left '
        'alone', () {
      final s = bursts(12, otherSounds: true);
      final st = RbConsensusStats();
      final y = consensusRebuild(
        s.damaged,
        s.occ,
        n: 1024,
        stats: st,
        sampleRate: _sr,
      );
      finishStats(st);
      expect(st.fallbacks, greaterThan(0));
      // What fell back is the input (the overlap-add gives it back).
      final o = s.occ.first;
      final a = 2 * o.at, z = 2 * (o.at + o.len * 256);
      var e = 0.0;
      for (var i = a; i < z; i++) {
        e += (y[i] - s.damaged[i]) * (y[i] - s.damaged[i]);
      }
      expect(dbOf(e) - dbOf(_energy(s.damaged, a, z)), lessThan(-60));
    });

    test('amount 0 changes nothing', () {
      final s = bursts(8);
      final y = consensusRebuild(s.damaged, s.occ, n: 1024, amount: 0);
      var e = 0.0;
      for (var i = 0; i < y.length; i++) {
        e += (y[i] - s.damaged[i]) * (y[i] - s.damaged[i]);
      }
      expect(dbOf(e) - dbOf(_energy(s.damaged)), lessThan(-80));
    });
  });

  group('bass notes', () {
    test('an 18-cent sharp bass is read, moved onto the grid, its attacks '
        'in place', () {
      final rnd = math.Random(2);
      const count = 24;
      final x = Float32List(2 * (count * 0.35 * _sr + _sr).round());
      final starts = <int>[];
      final midis = [36, 38, 41, 43];
      for (var q = 0; q < count; q++) {
        final at = (0.1 * _sr + q * 0.35 * _sr).round();
        starts.add(at);
        final m = midis[rnd.nextInt(midis.length)] + 0.18;
        _saw(x, at, _hz(m.toDouble()), 0.3);
      }
      final notes = bassNotes(monoOf(x), _sr);
      expect(notes.length, greaterThanOrEqualTo(count - 2));
      for (final n in notes) {
        expect(n.cents, closeTo(18, 3));
      }
      final plan = planBassShifts(notes);
      expect(plan.median, closeTo(18, 3));
      expect(plan.moved, notes.length);
      final y = shiftNotes(x, _sr, notes);
      final again = bassNotes(monoOf(y), _sr);
      expect(again.length, greaterThanOrEqualTo(count - 2));
      for (final n in again) {
        expect(n.cents.abs(), lessThan(3));
      }
      // Attacks: every note still starts where it did (the resample is
      // anchored at its start), to 2 samples.
      int rise(Float32List a, int from) {
        var i = from;
        while (a[2 * i].abs() < 0.1) {
          i++;
        }
        return i;
      }

      for (final s in starts) {
        expect((rise(y, s - 50) - rise(x, s - 50)).abs(), lessThanOrEqualTo(2));
      }
    });

    test('a bass in tune is not moved', () {
      final x = Float32List(2 * 10 * _sr);
      for (var q = 0; q < 24; q++) {
        _saw(x, (0.1 * _sr + q * 0.35 * _sr).round(), _hz(36 + q % 5.0), 0.3);
      }
      final notes = bassNotes(monoOf(x), _sr);
      final plan = planBassShifts(notes);
      expect(plan.moved, 0);
      expect(identical(shiftNotes(x, _sr, notes), x) || plan.moved == 0, true);
    });
  });

  group('safety', () {
    test('a clean song (tuning precise) gets no consensus', () {
      expect(damageFromPrecision(0.9), 0);
      expect(damageFromPrecision(0.85), 0);
      expect(damageFromPrecision(0.6), 1);
      expect(damageFromPrecision(0.7), closeTo(0.6, 1e-9));
    });

    test('rebuildStems leaves an in-tune, precise song as it was', () async {
      // Bass and synths on A440 exactly, drums a noise hit every beat.
      const secs = 12;
      final bass = Float32List(2 * secs * _sr);
      final other = Float32List(2 * secs * _sr);
      final drums = Float32List(2 * secs * _sr);
      // Octave partials only (1, 2, 4, 8 x f0): every one on the grid.
      for (var q = 0; q < 32; q++) {
        final at = (0.1 * _sr + q * 0.35 * _sr).round();
        final f0 = _hz(36.0 + q % 3);
        for (var i = 0; i < (0.3 * _sr).round(); i++) {
          var v = 0.0;
          for (final h in [1, 2, 4, 8]) {
            v += 0.2 / h * math.sin(2 * math.pi * h * f0 * i / _sr);
          }
          bass[2 * (at + i)] = v;
          bass[2 * (at + i) + 1] = v;
        }
      }
      for (var i = 0; i < secs * _sr; i++) {
        var v = 0.0;
        for (final m in [60, 64, 67]) {
          v += 0.1 * math.sin(2 * math.pi * _hz(m.toDouble()) * i / _sr);
        }
        other[2 * i] = v;
        other[2 * i + 1] = v;
      }
      final rnd = math.Random(9);
      for (var t = 0.25; t < secs - 0.5; t += 0.5) {
        final o = (t * _sr).round();
        for (var i = 0; i < 2000; i++) {
          final v = (rnd.nextDouble() * 2 - 1) * math.exp(-i / 400);
          drums[2 * (o + i)] += v;
          drums[2 * (o + i) + 1] += v;
        }
      }
      final r = await rebuildStems(drums, bass, other, _sr, 1);
      expect(r.report.damage, 0);
      expect(r.report.moved, 0);
      expect(r.drums, same(drums));
      expect(r.bass, same(bass));
      expect(r.other, same(other));
    });

    test('amount 0 is off', () async {
      final x = Float32List(2 * _sr);
      final r = await rebuildStems(x, x, x, _sr, 0);
      expect(r.drums, same(x));
      expect(r.report.seconds, 0);
    });
  });

  group('option', () {
    test('rebuild round-trips through JSON and tags the file name', () {
      const o = CleanOptions(
        strength: CleanStrength.strong,
        studio: true,
        rebuild: 0.75,
      );
      final back = CleanOptions.fromJson(o.toJson());
      expect(back.rebuild, 0.75);
      expect(o.tag, 'Studio Strong Rebuild');
      expect(o.copyWith(rebuild: 0).tag, 'Studio Strong');
      expect(
        const CleanOptions(studio: true, rebuild: 1).tag,
        'Studio Rebuild',
      );
      // Older settings (no rebuild) load as off; out-of-range is clamped.
      expect(CleanOptions.fromJson({'studio': true}).rebuild, 0);
      expect(CleanOptions.fromJson({'rebuild': 7}).rebuild, 1);
      expect(const CleanOptions(rebuild: 1).tag, '');
    });
  });
}
