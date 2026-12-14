// The percussion layer (zaag_perc.dart): the synthesised voices sound like
// their targets (spectra, decays, no clicks), the planner lays them between
// the kicks without touching a kick, and the render mixes them under the
// kicks without moving the kick level or its rules.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

import 'zaag_plan_checks.dart';

const _sr = 44100;

Float64List _mono(Float32List s) =>
    Float64List.fromList([for (var i = 0; i < s.length ~/ 2; i++) s[2 * i]]);

/// Power spectrum of [x] (zero-padded to 16384), bin width sr / 16384.
Float64List _power(Float64List x, {int sr = _sr}) {
  const n = 16384;
  final re = Float64List(n), im = Float64List(n);
  for (var i = 0; i < math.min(n, x.length); i++) {
    re[i] = x[i];
  }
  Fft(n).run(re, im);
  return Float64List.fromList([
    for (var b = 0; b < n ~/ 2; b++) re[b] * re[b] + im[b] * im[b],
  ]);
}

const _thirds = [
  400, 500, 630, 800, 1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, //
  6300, 8000, 10000, 12500,
];

/// Third-octave band levels of [x], dB under the loudest band.
Map<int, double> _bands(Float64List x, {int sr = _sr}) {
  final p = _power(x, sr: sr);
  final n = p.length * 2;
  final out = <int, double>{};
  for (final fc in _thirds) {
    final lo = fc / math.pow(2, 1 / 6), hi = fc * math.pow(2, 1 / 6);
    var s = 0.0;
    for (var b = (lo * n / sr).ceil(); b <= (hi * n / sr).floor(); b++) {
      if (b < p.length) s += p[b];
    }
    out[fc] = 10 * math.log(s + 1e-30) / math.ln10;
  }
  final mx = out.values.reduce(math.max);
  return {for (final e in out.entries) e.key: e.value - mx};
}

double _centroid(Float64List x, {int sr = _sr}) {
  final p = _power(x, sr: sr);
  final n = p.length * 2;
  var s = 0.0, w = 0.0;
  for (var b = 1; b < p.length; b++) {
    s += p[b] * b * sr / n;
    w += p[b];
  }
  return s / w;
}

/// RMS level (dB under the loudest 5 ms) of each 5 ms of [x].
List<double> _env(Float64List x, {int sr = _sr}) {
  final w = (0.005 * sr).round();
  final rms = <double>[];
  for (var i = 0; i + w <= x.length; i += w) {
    var p = 0.0;
    for (var k = i; k < i + w; k++) {
      p += x[k] * x[k];
    }
    rms.add(math.sqrt(p / w));
  }
  final mx = rms.reduce(math.max);
  return [for (final r in rms) 20 * math.log(r / mx + 1e-12) / math.ln10];
}

/// The level at [ms] (the 5 ms window it falls in).
double _at(List<double> env, double ms) => env[(ms / 5).floor()];

void _expectClean(Float32List s, String why) {
  final m = _mono(s);
  final peak = m.fold(0.0, (a, v) => math.max(a, v.abs()));
  // No click: starts and ends at (almost) zero; no DC.
  expect(m.first.abs(), lessThan(0.01 * peak), reason: '$why start');
  expect(m.last.abs(), lessThan(0.01 * peak), reason: '$why end');
  final mean = m.reduce((a, b) => a + b) / m.length;
  expect(mean.abs(), lessThan(0.002 * peak), reason: '$why DC');
  for (var i = 0; i < s.length; i += 2) {
    expect(s[i], s[i + 1], reason: '$why mono');
    expect(s[i].isFinite, isTrue, reason: why);
  }
}

// ---------------------------------------------------------------- plans

/// 110 BPM, E minor: a quiet 16-bar intro, a 32-bar drop, a quiet 16-bar
/// break, a 24-bar drop and an 8-bar outro.
Analysis _song() => steadySong(110, [
  for (var b = 0; b < 16; b++) -34.0,
  for (var b = 0; b < 32; b++) -10.0,
  for (var b = 0; b < 16; b++) -34.0,
  for (var b = 0; b < 24; b++) -10.0,
  for (var b = 0; b < 8; b++) -34.0,
], key: const SongKey(4, true, 0.8));

/// Slowtempo at 110 BPM with [perc].
ZaagOptions _latin(Percussion perc, {Randomize randomize = Randomize.off}) =>
    preset('Slowtempo', randomize: randomize)
      ..setKickTempo(110)
      ..perc = perc;

/// The 16th step (0-15) of the song bar [t] falls in, and whether it is
/// on that step (within 2 ms).
(int, bool) _step(Analysis a, double t) {
  final x = (t - a.beats.first) / a.beatSec / 4 * 16;
  final s = x.round();
  return (s % 16, (x - s).abs() * a.beatSec / 4 < 0.002);
}

int _barOf(Analysis a, double t) =>
    ((t - a.beats.first) / a.beatSec / 4 + 1e-6).floor();

// --------------------------------------------------------------- render

/// Noise music with a 55 Hz bass, its level per bar from [a].
Float32List _music(Analysis a, int sr, {List<int> snareSteps = const []}) {
  final n = (a.duration * sr).round();
  final x = Float32List(n * 2);
  final rnd = math.Random(7);
  var lp = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    final bar = _barOf(a, t).clamp(0, a.bars - 1);
    final g = math.pow(10, (a.barDb[bar] + 12) / 20).toDouble();
    final w = rnd.nextDouble() * 2 - 1;
    // A dark song (a low rumble, a little air): the layer's band is free.
    lp += 0.03 * (w - lp);
    x[2 * i] = x[2 * i + 1] =
        g * (0.02 * w + 0.8 * lp + 0.3 * math.sin(2 * math.pi * 55 * t));
  }
  // The song's own snare on [snareSteps] of every bar.
  if (snareSteps.isNotEmpty) {
    final s = dembowSnare(1, sr: sr);
    for (var bar = 0; bar < a.bars; bar++) {
      for (final st in snareSteps) {
        final i0 = ((a.barStart(bar) + st * a.beatSec / 4) * sr).round();
        for (var k = 0; k < s.length ~/ 2 && i0 + k < n; k++) {
          x[2 * (i0 + k)] += 0.6 * s[2 * k];
          x[2 * (i0 + k) + 1] += 0.6 * s[2 * k + 1];
        }
      }
    }
  }
  return x;
}

Float32List _kick(int sr) {
  final k = Float32List((0.4 * sr).round() * 2);
  for (var i = 0; i < k.length ~/ 2; i++) {
    final t = i / sr;
    k[2 * i] = k[2 * i + 1] =
        math.exp(-t * 6) * math.sin(2 * math.pi * 50 * t) +
        0.1 * math.exp(-t * 40) * math.sin(2 * math.pi * 1200 * t);
  }
  return k;
}

/// Mean power (dB) of [x] in 1-4 kHz over [len] s from each of [times].
double _bandAt(Float32List x, int sr, List<double> times, {double len = 0.05}) {
  final hp = _bq(1000, sr, high: true), lp = _bq(4000, sr, high: false);
  final n = x.length ~/ 2;
  final y = Float64List(n);
  for (var i = 0; i < n; i++) {
    y[i] = lp(hp((x[2 * i] + x[2 * i + 1]) / 2));
  }
  var p = 0.0;
  var c = 0;
  for (final t in times) {
    final a = (t * sr).round();
    for (var i = a; i < math.min(n, a + (len * sr).round()); i++) {
      p += y[i] * y[i];
      c++;
    }
  }
  return 10 * math.log(p / math.max(1, c) + 1e-15) / math.ln10;
}

/// A 2nd-order Butterworth high- or low-pass, as a function.
double Function(double) _bq(double f, int sr, {required bool high}) {
  final w = 2 * math.pi * f / sr,
      c = math.cos(w),
      al = math.sin(w) / math.sqrt2;
  final a0 = 1 + al;
  final b0 = (high ? (1 + c) / 2 : (1 - c) / 2) / a0;
  final b1 = (high ? -(1 + c) : 1 - c) / a0;
  final b2 = b0, a1 = -2 * c / a0, a2 = (1 - al) / a0;
  var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0;
  return (x) {
    final y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
    x2 = x1;
    x1 = x;
    y2 = y1;
    y1 = y;
    return y;
  };
}

void main() {
  group('synthesis', () {
    test('every voice is the same on every call; variants differ', () {
      expect(dembowSnare(0), dembowSnare(0));
      expect(dembowSnare(1), isNot(dembowSnare(0)));
      expect(rim(0), rim(0));
      expect(shaker(0), shaker(0));
      expect(shaker(1), isNot(shaker(0)));
      expect(conga808(220), conga808(220));
    });

    test('no clicks, no DC, mono', () {
      for (final v in [0, 1]) {
        _expectClean(dembowSnare(v), 'snare $v');
        _expectClean(rim(v), 'rim $v');
        _expectClean(shaker(v), 'shaker $v');
      }
      for (final f in [165.0, 220.0, 440.0]) {
        _expectClean(conga808(f), 'conga $f');
      }
      // At a lower rate too (every filter stays under Nyquist).
      _expectClean(shaker(0, sr: 22050), 'shaker 22k');
      _expectClean(dembowSnare(0, sr: 22050), 'snare 22k');
    });

    test('the snare: loudest at 1.6-2 kHz, a dark top, the measured decay', () {
      for (final v in [0, 1]) {
        final m = _mono(dembowSnare(v));
        final bands = _bands(m);
        final top = bands.entries.firstWhere((e) => e.value == 0).key;
        expect(top, inInclusiveRange(1250, 2500), reason: 'peak band $v');
        // 0.8-4 kHz within about 7 dB of it (measured: within 5).
        for (final f in [1000, 1250, 1600, 2000, 2500, 3150]) {
          expect(bands[f]!, greaterThan(-7), reason: '$f Hz, variant $v');
        }
        // Shelved down: 10 kHz 10-20 dB under (measured: 14).
        expect(bands[10000]!, inInclusiveRange(-20, -10), reason: '10k $v');
        expect(bands[400]!, lessThan(-10), reason: 'low cut $v');
        expect(_centroid(m), inInclusiveRange(1800, 3000), reason: 'v$v');
        final env = _env(m);
        // Attack and hold at the top, -6 dB at about 45 ms, -12 at about 80.
        expect(env.take(4).reduce(math.max), closeTo(0, 1e-6));
        expect(_at(env, 45), inInclusiveRange(-9, -4), reason: '45 ms $v');
        expect(_at(env, 80), inInclusiveRange(-16, -9), reason: '80 ms $v');
        expect(_at(env, 120), lessThan(-20), reason: 'gated $v');
        expect(m.length, (0.13 * _sr).round());
        final peak = m.fold(0.0, (a, x) => math.max(a, x.abs()));
        expect(peak, closeTo(kPercPeak, 0.02));
      }
    });

    test('the snare body plays the given pitch', () {
      double low(double hz) {
        final p = _power(_mono(dembowSnare(0, pitchHz: hz)));
        const n = 16384;
        var best = 0;
        for (var b = (100 * n / _sr).round(); b < (400 * n / _sr); b++) {
          if (p[b] > p[best]) best = b;
        }
        return best * _sr / n;
      }

      expect(low(195), closeTo(195, 8));
      expect(low(165), closeTo(165, 8));
    });

    test('the rim: a 1.6-2.5 kHz tone gone in about 25 ms', () {
      final m = _mono(rim(0));
      final bands = _bands(m);
      final top = bands.entries.firstWhere((e) => e.value == 0).key;
      expect(top, inInclusiveRange(1600, 2500));
      final env = _env(m);
      expect(_at(env, 25), lessThan(-25));
    });

    test('the shaker: over 5 kHz, a soft accent, about 60 ms', () {
      final m = _mono(shaker(0));
      final bands = _bands(m);
      for (final f in [400, 1000, 2500]) {
        expect(bands[f]!, lessThan(-25), reason: '$f Hz');
      }
      expect(_centroid(m), greaterThan(6000));
      final env = _env(m);
      // Not at its loudest right away (an accent, not a click).
      final top = env.indexOf(env.reduce(math.max));
      expect(top, greaterThanOrEqualTo(1));
      expect(_at(env, 60), lessThan(-20));
    });

    test('the conga: its note, falling into tune, ringing about 180 ms', () {
      for (final f in [165.0, 247.0, 392.0]) {
        final m = _mono(conga808(f));
        final p = _power(m);
        const n = 16384;
        var best = 1;
        for (var b = 1; b < p.length; b++) {
          if (p[b] > p[best]) best = b;
        }
        expect(best * _sr / n, closeTo(f, f * 0.04), reason: '$f Hz');
        // Sharp at first: its first period is shorter than one 50 ms in
        // (rising zero crossings, interpolated).
        final ups = <double>[];
        for (var i = 1; i < m.length; i++) {
          if (m[i - 1] < 0 && m[i] >= 0) {
            ups.add((i - 1 + m[i - 1] / (m[i - 1] - m[i])) / _sr);
          }
        }
        final early = ups[1] - ups[0];
        final i50 = ups.indexWhere((t) => t >= 0.05);
        final late = ups[i50 + 1] - ups[i50];
        expect(late / early, inInclusiveRange(1.04, 1.16), reason: '$f Hz');
        expect(1 / late, closeTo(f, f * 0.01), reason: '$f Hz in tune');
        final env = _env(m);
        expect(_at(env, 100), inInclusiveRange(-28, -12), reason: '$f Hz');
        expect(_at(env, 180), lessThan(-30), reason: '$f Hz');
      }
    });

    test('voices sit at the snare\'s hit loudness', () {
      final snare = percHitDb(dembowSnare(0), _sr, len: 0.04);
      for (final s in [rim(0), shaker(0), conga808(220)]) {
        expect(percHitDb(s, _sr, len: 0.04), closeTo(snare, 0.5));
      }
    });

    test('a low-pass ramp muffles the snare as it muffles the music', () {
      // Snares at 0.5 s (cutoff about 700 Hz), 3.7 s (opening back up) and
      // 4.5 s (after the ramp) under a 400 Hz -> 20 kHz ramp over 0-4 s.
      const ramp = FilterRamp(0, 4, lowPass: true, fromHz: 400, toHz: 20000);
      final s = dembowSnare(0);
      final frames = 5 * _sr;
      Float32List track() {
        final x = Float32List(2 * frames);
        for (final t in const [0.5, 3.7, 4.5]) {
          final a = (t * _sr).round();
          x.setRange(2 * a, 2 * a + s.length, s);
        }
        return x;
      }

      final dry = track(), wet = track();
      percLowPass(wet, _sr, const [ramp]);
      double top(Float32List x, double t) {
        final a = (t * _sr).round();
        final m = Float64List.fromList([
          for (var i = a; i < a + (0.08 * _sr).round(); i++) x[2 * i],
        ]);
        final p = _power(m);
        final n = p.length * 2;
        var e = 0.0;
        for (var b = (2000 * n / _sr).round(); b < p.length; b++) {
          e += p[b];
        }
        return 10 * math.log(e + 1e-30) / math.ln10;
      }

      expect(top(wet, 0.5) - top(dry, 0.5), lessThan(-15));
      expect(top(wet, 3.7) - top(dry, 3.7), inInclusiveRange(-3, 0.5));
      expect(top(wet, 4.5), closeTo(top(dry, 4.5), 1e-6));
      for (var i = 0; i < wet.length; i += 2) {
        expect(wet[i], wet[i + 1]);
        expect(wet[i].isFinite, isTrue);
      }
      // No ramps: untouched.
      final same = track();
      percLowPass(same, _sr, const []);
      expect(same, dry);
    });

    test('the kit caches and tunes', () {
      final kit = percKit();
      const h = PercHit(0, 1, PercVoice.conga, pitchHz: 220);
      expect(identical(kit(h), kit(h)), isTrue);
      expect(kit(h), conga808(220));
      final up = percKit(semitones: 12);
      expect(up(h), conga808(440));
      expect(snarePitch(7), closeTo(196, 0.5)); // G: its root
      // E: its fifth B (247) is nearer 195 than E (165).
      expect(snarePitch(4), anyOf(closeTo(164.8, 0.5), closeTo(246.9, 0.5)));
      for (var k = 0; k < 12; k++) {
        expect(snarePitch(k), inInclusiveRange(195 / math.sqrt2, 195 * 1.42));
      }
    });
  });

  group('planning', () {
    test('a style without percussion plans none; its kicks never move', () {
      final a = _song();
      for (final p in Percussion.values) {
        for (final take in [0, 1, 2]) {
          final off = planFor(a, _latin(Percussion.off), take: take);
          final on = planFor(a, _latin(p), take: take);
          expect(off.perc, isEmpty);
          expect(planKey(on).split('\nperc').first, planKey(off));
          if (p == Percussion.off) expect(on.perc, isEmpty);
          if (p != Percussion.off) expect(on.perc, isNotEmpty);
        }
      }
    });

    test('the snare plays the dembow steps between the kicks', () {
      final a = _song();
      final plan = planFor(a, _latin(Percussion.dembow));
      expect(expectPercSane(plan, 'dembow'), greaterThan(100));
      final sec = plan.kickSections.first;
      final steps = <int>{};
      for (final h in plan.perc) {
        if (h.t < sec.start || h.t >= sec.end) continue;
        expect(h.voice, PercVoice.snare);
        final (s, on) = _step(a, h.t);
        expect(on, isTrue);
        steps.add(s);
        expect(h.pitchHz, snarePitch(a.key.root));
      }
      expect(steps, {3, 6, 11, 14});
      // Round robin: the variants alternate.
      for (var i = 1; i < plan.perc.length; i++) {
        expect(plan.perc[i].variant, isNot(plan.perc[i - 1].variant));
      }
      // Every bar of the drop has its four (no kick sits on them).
      final first = _barOf(a, sec.start) + 1;
      final inBar = plan.perc.where((h) => _barOf(a, h.t) == first).length;
      expect(inBar, 4);
    });

    test('the snare comes up where the kicks stop', () {
      final a = _song();
      final o = _latin(Percussion.dembow)..pauses = Pauses.lots;
      final plan = planFor(a, o);
      expectPercSane(plan, 'lots of stops');
      final stops = [
        for (final p in plan.pauses)
          if (p.cutKicks && !p.cutMusic) p,
      ];
      expect(stops, isNotEmpty);
      var loud = 0;
      for (final h in plan.perc) {
        final inStop = stops.any((p) => h.t >= p.start && h.t < p.end);
        final inPart = plan.kickSections.any(
          (s) => h.t >= s.start && h.t < s.end,
        );
        if (inStop && inPart) {
          expect(h.gain, closeTo(kPercFreeGain, 1e-9));
          loud++;
        }
      }
      expect(loud, greaterThan(0));
      // With the kicks playing, the plain level.
      final plain = plan.perc.where(
        (h) =>
            plan.kickSections.any((s) => h.t >= s.start + 2 && h.t < s.end) &&
            !stops.any((p) => h.t >= p.start - 0.6 && h.t < p.end + 0.6),
      );
      expect(plain, isNotEmpty);
      for (final h in plain) {
        expect(h.gain, 1, reason: '${h.t}');
      }
    });

    test('the intro: the snare alone 4 bars before the first drop, the '
        'bar before its lead-in silent; no break percussion at take 0', () {
      final a = _song();
      final plan = planFor(a, _latin(Percussion.dembow));
      final first = plan.kickSections.first.start;
      final intro = plan.perc.where((h) => h.t < first).toList();
      expect(intro, isNotEmpty);
      for (final h in intro) {
        expect(h.gain, closeTo(kPercFreeGain, 1e-9));
      }
      final bars = {for (final h in intro) _barOf(a, h.t)};
      // 4 bars before the drop, the last one silent: 3 bars of snare.
      expect(bars.length, 3);
      final lead = [
        first,
        ...plan.builds.where((b) => b.end > first - 0.05).map((b) => b.start),
        ...plan.hits.where((h) => h.t < first).map((h) => h.t),
      ].reduce(math.min);
      expect(intro.last.t, lessThan(lead - a.beatSec * 4 * 0.9));
      // The break before the second drop: nothing at take 0.
      final s1 = plan.kickSections[1];
      expect(
        plan.perc.where(
          (h) => h.t >= plan.kickSections[0].end && h.t < s1.start,
        ),
        isEmpty,
      );
    });

    test('randomized takes draw the intro, teases and extras; take 0 and '
        'Randomize off do not', () {
      final a = _song();
      final introBars = <int>{};
      var teased = false;
      for (var take = 1; take <= 8; take++) {
        final plan = planFor(
          a,
          _latin(Percussion.full, randomize: Randomize.some),
          take: take,
        );
        expectPercSane(plan, 'take $take');
        final first = plan.kickSections.first.start;
        introBars.add(
          {
            for (final h in plan.perc)
              if (h.t < first) _barOf(a, h.t),
          }.length,
        );
        for (var s = 1; s < plan.kickSections.length; s++) {
          if (plan.perc.any(
            (h) =>
                h.t >= plan.kickSections[s - 1].end &&
                h.t < plan.kickSections[s].start,
          )) {
            teased = true;
          }
        }
      }
      expect(introBars.length, greaterThan(1));
      expect(teased, isTrue);
      // Randomize off: every take is take 0's script.
      final k0 = planKey(planFor(a, _latin(Percussion.full)));
      final k3 = planFor(a, _latin(Percussion.full), take: 3);
      expect(
        {
          for (final h in k3.perc)
            if (h.t < k3.kickSections.first.start) _barOf(a, h.t),
        }.length,
        3,
      );
      expect(k0, isNotEmpty);
      expect(PercScript.draw(() => 0.5).key, isNot(''));
      expect(PercScript.standard.key, '');
      expect(PercScript.standard.isStandard, isTrue);
    });

    test('full: the rim in bars 2-3 of each 4, the shaker on the off 8ths, '
        'conga fills in the 4th bars that chop', () {
      final a = steadySong(
        110,
        [
          for (var b = 0; b < 16; b++) -34.0,
          for (var b = 0; b < 32; b++) -10.0,
          for (var b = 0; b < 16; b++) -34.0,
          for (var b = 0; b < 32; b++) -10.0,
          for (var b = 0; b < 8; b++) -34.0,
        ],
        key: const SongKey(9, true, 0.8),
        barRoots: [for (var b = 0; b < 104; b++) b % 8 < 4 ? 9 : 5],
      );
      var rims = 0, shakers = 0, congas = 0;
      for (var take = 0; take < 6; take++) {
        final o = _latin(Percussion.full)..fills = Fills.lots;
        final plan = planFor(a, o, take: take);
        expectPercSane(plan, 'full take $take');
        for (final sec in plan.kickSections) {
          final b0 = _barOf(a, sec.start);
          for (final h in plan.perc) {
            if (h.t < sec.start || h.t >= sec.end) continue;
            final r = (_barOf(a, h.t) - b0) % 4;
            final (s, _) = _step(a, h.t);
            switch (h.voice) {
              case PercVoice.rim:
                rims++;
                expect(r == 1 || r == 2, isTrue, reason: 'rim bar $r');
                expect([7, 15], contains(s));
                expect(h.gain, closeTo(0.5, 1e-9));
              case PercVoice.shaker:
                shakers++;
                expect([2, 6, 10, 14], contains(s));
                expect(h.gain, closeTo(0.25, 1e-9));
              case PercVoice.conga:
                congas++;
                expect(r, 3, reason: 'conga bar');
                expect([8, 10, 11, 13, 14, 15], contains(s));
                // Root, fifth or octave of the bar's chord.
                final bar = _barOf(a, h.t);
                final root = pcHz(a.barRoots[bar], 160);
                final semis = 12 * math.log(h.pitchHz / root) / math.ln2;
                expect(
                  [0, 7, 12].any((x) => (semis - x).abs() < 0.01),
                  isTrue,
                  reason: '${h.pitchHz} over ${a.barRoots[bar]}',
                );
              case PercVoice.snare:
                break;
              default:
                fail('a kit voice in the latin layer: ${h.voice}');
            }
          }
        }
      }
      expect(rims, greaterThan(0));
      expect(shakers, greaterThan(0));
      expect(congas, greaterThan(0));
    });

    test('a groove is no chop: the conga fills fall in the same bars as on '
        'the beat', () {
      final a = _song();
      // The bars (from the song's first) with a conga fill.
      Set<int> congaBars(Groove g, Variation v, int take) {
        final o = _latin(Percussion.full)
          ..groove = g
          ..variation = v;
        final plan = planFor(a, o, take: take);
        return {
          for (final h in plan.perc)
            if (h.voice == PercVoice.conga) _barOf(a, h.t),
        };
      }

      for (final v in [Variation.subtle, Variation.lively]) {
        for (final take in [0, 1]) {
          final plain = congaBars(Groove.onBeat, v, take);
          for (final g in [Groove.syncopated, Groove.broken]) {
            expect(congaBars(g, v, take), plain, reason: '$g $v take $take');
          }
        }
      }
    });

    test('3:2 and two kicks a beat: the cell on the kick grid, clear of the '
        'kicks, never in the drop\'s last half beat', () {
      // (song BPM, style, ratio, kick beats per song bar)
      final cases = [
        (110.0, 'Slowtempo', TempoRatio.triplet, 6),
        (128.04, 'Uptempo', TempoRatio.triplet, 6),
        (100.0, 'Uptempo', TempoRatio.classic, 8),
        (110.0, 'Slowtempo', TempoRatio.classic, 4),
      ];
      for (final (bpm, name, ratio, perBar) in cases) {
        final a = steadySong(bpm, [
          for (var b = 0; b < 16; b++) -34.0,
          for (var b = 0; b < 32; b++) -10.0,
          for (var b = 0; b < 8; b++) -34.0,
          for (var b = 0; b < 21; b++) -10.0, // ends mid-phrase
        ]);
        for (final take in [0, 1, 2]) {
          final o = preset(name, randomize: Randomize.some)
            ..ratio = ratio
            ..perc = Percussion.full;
          final plan = planFor(a, o, take: take);
          final why = '$name $bpm $ratio take $take';
          expect(
            plan.barSec / plan.kickBeat,
            closeTo(perBar.toDouble(), 1e-6),
            reason: why,
          );
          expect(expectPercSane(plan, why), greaterThan(50), reason: why);
          final kb = plan.kickBeat;
          var snares = 0;
          for (final sec in plan.kickSections) {
            for (final h in plan.perc) {
              if (h.t < sec.start || h.t >= sec.end) continue;
              final at = '$why ${h.voice.name} at ${h.t}';
              // On a kick-grid 16th, counted from the part's first bar.
              expect(onKickGrid(h.t, sec.start, kb), isTrue, reason: at);
              expect(h.t, lessThan(sec.end - kb * 0.5 + 1e-6), reason: at);
              if (h.voice != PercVoice.snare) continue;
              final step = ((h.t - sec.start) / (kb / 4)).round() % 16;
              expect(dembowSteps, contains(step), reason: at);
              snares++;
            }
          }
          // Most of the cell plays (only kick-adjacent steps drop out).
          final bars = plan.kickSections.fold(
            0.0,
            (n, s) => n + (s.end - s.start) / (4 * kb),
          );
          expect(snares, greaterThan(bars * 4 * 0.6), reason: why);
        }
      }
    });

    test('the drop bars the detection folds are whole song bars', () {
      // The second drop ends 3 beats into a bar (the song does).
      final a = steadySong(110, [
        for (var b = 0; b < 16; b++) -34.0,
        for (var b = 0; b < 32; b++) -10.0,
        for (var b = 0; b < 8; b++) -34.0,
        for (var b = 0; b < 22; b++) -10.0,
      ]);
      final short = Analysis(
        bpm: a.bpm,
        beats: a.beats.sublist(0, a.beats.length - 5),
        downbeat: 0,
        key: a.key,
        barDb: a.barDb,
        barLowDb: a.barDb,
        duration: a.beats[a.beats.length - 5],
      );
      final plan = planFor(short, _latin(Percussion.dembow));
      expect(plan.percBars.length, greaterThan(30));
      for (final b in plan.percBars) {
        expect(b.end - b.start, closeTo(plan.barSec, 1e-6), reason: '$b');
        expect(
          plan.kickSections.any(
            (s) => b.start >= s.start - 1e-6 && b.end <= s.end + 1e-3,
          ),
          isTrue,
          reason: '$b',
        );
      }
    });

    test('a kick tease under the intro: the snare stays at its plain level '
        'there, and comes up where it plays alone', () {
      var under = 0, alone = 0;
      for (final (a, name, intro, take) in [
        for (final a in [_song(), rechnungSong()])
          for (final name in ['Slowtempo', 'Hardstyle'])
            for (final intro in [IntroStyle.kicks, IntroStyle.clean])
              for (var take = 0; take < 4; take++) (a, name, intro, take),
      ]) {
        final o = preset(name, randomize: Randomize.lots)
          ..intro = intro
          ..perc = Percussion.dembow;
        final plan = planFor(a, o, take: take);
        expectPercSane(plan, '$intro $name take $take');
        final kb = plan.kickBeat;
        final first = plan.kickSections.first.start;
        for (final h in plan.perc.where((h) => h.t < first)) {
          // A kick tease beat just before it or a kick right after.
          final near = plan.hits.any(
            (k) =>
                (h.t - k.t > 0 && h.t - k.t <= 0.8 * kb) ||
                (k.t - h.t >= 0 && k.t - h.t <= 0.55 * kb),
          );
          final at = '$name take $take at ${h.t}';
          if (near) {
            under++;
            expect(h.gain, closeTo(1, 1e-9), reason: at);
          } else {
            alone++;
            expect(h.gain, closeTo(kPercFreeGain, 1e-9), reason: at);
          }
        }
      }
      expect(under, greaterThan(0));
      expect(alone, greaterThan(0));
    });

    test('perc dice never move the riffs: every style, every take', () {
      final a = rechnungSong();
      for (final name in ['Uptempo', 'Hard', 'Terror', 'Slowtempo']) {
        for (final take in [0, 1, 2]) {
          final base = preset(name, randomize: Randomize.some)
            ..perc = Percussion.off;
          final on = copyOf(base)..perc = Percussion.full;
          final pOff = planFor(a, base, take: take);
          final pOn = planFor(a, on, take: take);
          expect(
            planKey(pOn).split('\nperc').first,
            planKey(pOff),
            reason: '$name take $take',
          );
          expectPercSane(pOn, '$name take $take');
        }
      }
    });

    test('the editor turns it on for one drop only', () {
      final a = _song();
      final o = _latin(Percussion.off);
      final plain = planFor(a, o);
      expect(plain.kickSections.length, greaterThanOrEqualTo(2));
      final blocks = a.bars ~/ 4;
      final second = (plain.kickSections[1].start / (a.beatSec * 16)).round();
      final e = ZaagEdits(
        input: 'song.mp3',
        blocks: blocks,
        parts: {
          for (var b = second; b < blocks; b++)
            b: const BlockEdit(perc: Percussion.dembow),
        },
      );
      final plan = planFor(a, o, edits: e);
      expect(plan.perc, isNotEmpty);
      expectPercSane(plan, 'edited');
      for (final h in plan.perc) {
        expect(h.t, greaterThan(plain.kickSections[0].end), reason: '${h.t}');
      }
      expect(planKey(plan).split('\nperc').first, planKey(plain));
    });
  });

  group('render', () {
    const sr = 22050;

    test('the kicks mix exactly as without percussion; the snare fills the '
        '1-4 kHz band on its steps', () {
      final a = _song();
      final o = _latin(Percussion.dembow);
      final plan = planFor(a, o);
      final kick = _kick(sr);
      final dry = _music(a, sr);
      final without = Float32List.fromList(dry);
      final s0 = renderZaag(without, sr, plan, (_) => kick, o);
      final withP = Float32List.fromList(dry);
      final s1 = renderZaag(
        withP,
        sr,
        plan,
        (_) => kick,
        o,
        percFor: percKit(sr: sr),
      );
      expect(s1.percHits, plan.perc.length);
      expect(s0.percHits, 0);
      // The kick level and its rules measured the same kicks.
      expect(s1.kickHitVsMusicK, s0.kickHitVsMusicK);
      expect(s1.onHitVoiceDb, s0.onHitVoiceDb);
      expect(s1.rawHitK, s0.rawHitK);
      expect(s1.kickCorrDb, s0.kickCorrDb);
      expect(s1.carveDb, s0.carveDb);
      expect(s1.kickTrackDb, s0.kickTrackDb);
      expect(s1.hpHz, s0.hpHz);
      expect(s1.songDembow, isFalse);
      // On the snare steps of the drops the 1-4 kHz band comes up.
      final times = [
        for (final h in plan.perc)
          if (plan.kickSections.any((s) => h.t > s.start && h.t < s.end)) h.t,
      ];
      double rise(List<double> at) =>
          _bandAt(withP, sr, at, len: 0.04) -
          _bandAt(without, sr, at, len: 0.04);
      final up = rise(times);
      expect(up, greaterThan(3));
      // Not on the off-beat 16ths it leaves out (1 and 9).
      final others = [
        for (final b in plan.percBars)
          for (final s in const [1, 9]) b.start + (b.end - b.start) * s / 16,
      ];
      expect(rise(others), lessThan(up - 2.5));
    });

    test('3:2 and two kicks a beat render clean, the snare on its steps', () {
      final a = steadySong(100, [
        for (var b = 0; b < 8; b++) -34.0,
        for (var b = 0; b < 16; b++) -10.0,
        for (var b = 0; b < 8; b++) -34.0,
        for (var b = 0; b < 13; b++) -10.0,
      ]);
      for (final (name, ratio) in [
        ('Slowtempo', TempoRatio.triplet),
        ('Uptempo', TempoRatio.classic),
      ]) {
        final o = preset(name)
          ..ratio = ratio
          ..perc = Percussion.full;
        final plan = planFor(a, o);
        expect(plan.perc, isNotEmpty, reason: name);
        final dry = _music(a, sr);
        final without = Float32List.fromList(dry);
        renderZaag(without, sr, plan, (_) => _kick(sr), o);
        final withP = Float32List.fromList(dry);
        final s = renderZaag(
          withP,
          sr,
          plan,
          (_) => _kick(sr),
          o,
          percFor: percKit(sr: sr),
        );
        expect(s.percHits, plan.perc.length, reason: name);
        expect(withP.every((v) => v.isFinite && v.abs() <= 1), isTrue);
        final snares = [
          for (final h in plan.perc)
            if (h.voice == PercVoice.snare &&
                plan.kickSections.any((s) => h.t > s.start && h.t < s.end))
              h.t,
        ];
        expect(snares, isNotEmpty, reason: name);
        // (Two kicks a beat leave the snare less room than one: the kicks'
        // own top rings under more of it.)
        expect(
          _bandAt(withP, sr, snares, len: 0.04) -
              _bandAt(without, sr, snares, len: 0.04),
          greaterThan(2),
          reason: name,
        );
      }
    });

    test('without a kit the percussion plan changes nothing', () {
      final a = _song();
      final dry = _music(a, sr);
      final off = _latin(Percussion.off), on = _latin(Percussion.full);
      final x = Float32List.fromList(dry), y = Float32List.fromList(dry);
      renderZaag(x, sr, planFor(a, off), (_) => _kick(sr), off);
      renderZaag(y, sr, planFor(a, on), (_) => _kick(sr), on);
      expect(y, x);
    });

    test(
      'a song with its own dembow snare: found, and the snare goes down',
      () {
        final a = _song();
        final o = _latin(Percussion.dembow);
        final plan = planFor(a, o);
        expect(plan.percBars.length, greaterThan(30));
        final own = _music(a, sr, snareSteps: dembowSteps);
        final plainSong = _music(a, sr);
        // A song with a backbeat (2 and 4) and 16th hats has no dembow.
        final backbeat = _music(a, sr, snareSteps: const [4, 12]);
        final hats = _music(
          a,
          sr,
          snareSteps: [for (var s = 0; s < 16; s++) s],
        );
        final rOwn = songDembowRatio(own, sr, plan.percBars);
        expect(rOwn, greaterThan(kSongDembowRatio));
        for (final (name, song) in [
          ('plain', plainSong),
          ('backbeat', backbeat),
          ('16ths', hats),
        ]) {
          expect(
            songDembowRatio(song, sr, plan.percBars),
            lessThan(kSongDembowRatio),
            reason: name,
          );
        }
        final stats = renderZaag(
          own,
          sr,
          plan,
          (_) => _kick(sr),
          o,
          percFor: percKit(sr: sr),
        );
        expect(stats.songDembow, isTrue);
        expect(stats.dembowRatio, rOwn);
        expect(songDembowRatio(own, sr, const []), 0);
      },
    );
  });
}
