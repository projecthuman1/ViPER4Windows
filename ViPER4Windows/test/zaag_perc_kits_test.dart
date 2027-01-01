// The percussion kits (zaag_perc.dart): the drum voices are sane and sound
// like their targets, each kit's planner lays its hits on the right steps of
// the kick grid and follows the kicks (drops, stops, builds, x2 and 3:2),
// the same on every run; each style plays the kit made for it, and the
// options save and load (old values too).

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

const _sr = 44100;

Float64List _mono(Float32List s) =>
    Float64List.fromList([for (var i = 0; i < s.length ~/ 2; i++) s[2 * i]]);

/// Power spectrum of [x] (zero-padded to 16384), bin width sr / 16384.
Float64List _power(Float64List x) {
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

double _centroid(Float64List x) {
  final p = _power(x);
  final n = p.length * 2;
  var s = 0.0, w = 0.0;
  for (var b = 1; b < p.length; b++) {
    s += p[b] * b * _sr / n;
    w += p[b];
  }
  return s / w;
}

/// Share of [x]'s power (first 16384 samples) between [lo] and [hi] Hz.
double _share(Float64List x, double lo, double hi) {
  final p = _power(x);
  final n = p.length * 2;
  var inBand = 0.0, all = 0.0;
  for (var b = 1; b < p.length; b++) {
    final f = b * _sr / n;
    all += p[b];
    if (f >= lo && f < hi) inBand += p[b];
  }
  return inBand / all;
}

/// RMS level of the 10 ms at [ms] of [x], dB under its loudest 10 ms.
double _levelAt(Float64List x, double ms) {
  final w = (0.01 * _sr).round();
  double rms(int a) {
    var p = 0.0;
    for (var i = a; i < math.min(x.length, a + w); i++) {
      p += x[i] * x[i];
    }
    return math.sqrt(p / w);
  }

  var top = 0.0;
  for (var a = 0; a + w <= x.length; a += w) {
    top = math.max(top, rms(a));
  }
  return 20 *
      math.log(rms((ms / 1000 * _sr).round()) / top + 1e-12) /
      math.ln10;
}

/// A song with a steady beat at [bpm]: a quiet 16-bar intro, a 32-bar drop,
/// a quiet 16-bar break, a 24-bar drop and an 8-bar outro.
Analysis _song(double bpm) => steadySong(bpm, [
  for (var b = 0; b < 16; b++) -34.0,
  for (var b = 0; b < 32; b++) -10.0,
  for (var b = 0; b < 16; b++) -34.0,
  for (var b = 0; b < 24; b++) -10.0,
  for (var b = 0; b < 8; b++) -34.0,
]);

/// The kits with a preset that plays each, at the preset's own tempo.
const _kitStyles = {
  Percussion.hardstyle: 'Hardstyle',
  Percussion.uptempo: 'Uptempo',
  Percussion.frenchcore: 'Frenchcore',
  Percussion.hardcore: 'Happy hardcore',
  Percussion.tekk: 'Hardtekk',
  Percussion.industrial: 'Industrial',
};

/// The 16th of the part's kick bar [t] falls on (the part from [start],
/// kicks [kb] apart), and how far off it is in seconds.
(int, double) _step(double t, double start, double kb) {
  final x = (t - start) / (kb / 4);
  final s = x.round();
  return (((s % 16) + 16) % 16, (x - s).abs() * kb / 4);
}

bool _inPart(ZaagPlan p, double t) =>
    p.kickSections.any((s) => t >= s.start && t < s.end);

Section? _partOf(ZaagPlan p, double t) {
  for (final s in p.kickSections) {
    if (t >= s.start && t < s.end) return s;
  }
  return null;
}

/// Checks every kit hit of [p] follows the kicks: never in a stop or a
/// silent gap, never after the end, rings no longer than its voice may,
/// sorted; in a kick part it sits on a kick or between two kicks at most
/// [maxGapBeats] kick beats apart; outside one, only the build's snare roll
/// ([roll]) plays (inside a build), and [inBreaks] before it. Returns the hits
/// checked.
int _expectKitSane(
  ZaagPlan p,
  String why, {
  double maxGapBeats = 1.6,
  PercVoice roll = PercVoice.snare909,
  PercVoice? inBreaks,
}) {
  final kt = [for (final k in p.hits) k.t];
  for (var i = 0; i < p.perc.length; i++) {
    final h = p.perc[i];
    final at = '$why: ${h.voice.name} at ${h.t.toStringAsFixed(3)}';
    expect(h.voice.latin, isFalse, reason: at);
    expect(h.gain.isFinite && h.gain > 0, isTrue, reason: at);
    expect(h.maxLen, inInclusiveRange(0, h.voice.maxRing), reason: at);
    if (i > 0) expect(h.t, greaterThanOrEqualTo(p.perc[i - 1].t), reason: at);
    for (final s in p.pauses) {
      expect(
        h.t >= s.start - 0.002 && h.t < s.end - 0.002,
        isFalse,
        reason: '$at in a stop',
      );
    }
    for (final m in p.muteSpans) {
      expect(h.t >= m.start && h.t < m.end, isFalse, reason: '$at in a breath');
    }
    if (p.endTime != null) expect(h.t, lessThan(p.endTime!), reason: at);
    if (!_inPart(p, h.t)) {
      if (h.voice == inBreaks) continue;
      expect(h.voice, roll, reason: '$at outside the parts');
      expect(
        p.builds.any((b) => h.t >= b.start - 1e-3 && h.t < b.end + 1e-3),
        isTrue,
        reason: '$at outside a build',
      );
      continue;
    }
    final onKick = kt.any((k) => (k - h.t).abs() <= 0.03);
    if (onKick) continue;
    final j = kt.lastIndexWhere((k) => k <= h.t);
    expect(j >= 0 && j + 1 < kt.length, isTrue, reason: '$at past the kicks');
    expect(
      kt[j + 1] - kt[j],
      lessThanOrEqualTo(maxGapBeats * p.kickBeat + 1e-3),
      reason: '$at where the kicks stopped',
    );
  }
  return p.perc.length;
}

/// Noise music with a 55 Hz bass, its level per bar from [a]; with
/// [clapSteps] the song's own clap on those 16ths of every bar.
Float32List _music(Analysis a, int sr, {List<int> clapSteps = const []}) {
  final n = (a.duration * sr).round();
  final x = Float32List(n * 2);
  final rnd = math.Random(7);
  var lp = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    final bar = ((t - a.beats.first) / a.beatSec / 4 + 1e-6).floor().clamp(
      0,
      a.bars - 1,
    );
    final g = math.pow(10, (a.barDb[bar] + 12) / 20).toDouble();
    final w = rnd.nextDouble() * 2 - 1;
    lp += 0.03 * (w - lp);
    x[2 * i] = x[2 * i + 1] =
        g * (0.02 * w + 0.8 * lp + 0.3 * math.sin(2 * math.pi * 55 * t));
  }
  if (clapSteps.isNotEmpty) {
    final s = clap(1, sr: sr);
    for (var bar = 0; bar < a.bars; bar++) {
      for (final st in clapSteps) {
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
  final k = Float32List((0.3 * sr).round() * 2);
  for (var i = 0; i < k.length ~/ 2; i++) {
    final t = i / sr;
    k[2 * i] = k[2 * i + 1] =
        math.exp(-t * 8) * math.sin(2 * math.pi * 50 * t) +
        0.1 * math.exp(-t * 40) * math.sin(2 * math.pi * 1200 * t);
  }
  return k;
}

void main() {
  group('synthesis', () {
    final voices = <String, Float32List Function(int v)>{
      'clap': (v) => clap(v),
      'closed hat': (v) => closedHat(v),
      'open hat': (v) => openHat(v),
      'ride': (v) => ride(v),
      'crash': (v) => crash(v),
      'snare909': (v) => snare909(v),
      'hiss': (v) => hissHat(v),
      'clink': (v) => clink(v),
      'anvil': (v) => anvil(v),
      'steam': (v) => steam(v),
    };

    test('every voice: finite, bounded, clean, the same on every call', () {
      for (final e in voices.entries) {
        for (final v in [0, 1]) {
          final s = e.value(v);
          final why = '${e.key} $v';
          expect(s, e.value(v), reason: '$why repeat');
          final m = _mono(s);
          var peak = 0.0;
          for (var i = 0; i < s.length; i += 2) {
            expect(s[i].isFinite, isTrue, reason: why);
            expect(s[i], s[i + 1], reason: '$why mono');
            peak = math.max(peak, s[i].abs());
          }
          expect(peak, inInclusiveRange(0.05, 1.0), reason: '$why peak');
          // No click at either end; no DC.
          expect(m.first.abs(), lessThan(0.02 * peak), reason: '$why start');
          expect(m.last.abs(), lessThan(0.01 * peak), reason: '$why end');
          final mean = m.reduce((a, b) => a + b) / m.length;
          expect(mean.abs(), lessThan(0.002 * peak), reason: '$why DC');
        }
        expect(e.value(1), isNot(e.value(0)), reason: '${e.key} variants');
      }
      // At a lower rate too (every filter stays under Nyquist).
      for (final s in [
        clap(0, sr: 22050),
        openHat(0, sr: 22050),
        crash(0, sr: 22050),
        snare909(0, sr: 22050),
        clink(1, sr: 22050),
        anvil(1, sr: 22050),
        steam(0, sr: 22050),
      ]) {
        expect(s.every((x) => x.isFinite && x.abs() <= 1), isTrue);
      }
    });

    test('they sit at the snare\'s hit loudness', () {
      final snare = percHitDb(dembowSnare(0), _sr, len: 0.04);
      for (final e in voices.entries) {
        expect(
          percHitDb(e.value(0), _sr, len: 0.04),
          closeTo(snare, 0.5),
          reason: e.key,
        );
      }
    });

    test('the clap: its bursts, a 0.8-4 kHz body, a short tail', () {
      final m = _mono(clap(0));
      expect(_share(m, 700, 4000), greaterThan(0.6));
      expect(_share(m, 0, 400), lessThan(0.02));
      expect(_centroid(m), inInclusiveRange(1200, 3500));
      // Bursts about 10 ms apart: the level dips between them (1 ms RMS).
      double at(double ms) {
        final a = (ms / 1000 * _sr).round(), w = (0.001 * _sr).round();
        var p = 0.0;
        for (var i = a; i < a + w; i++) {
          p += m[i] * m[i];
        }
        return math.sqrt(p / w);
      }

      expect(at(7), lessThan(0.7 * at(10)));
      expect(_levelAt(m, 150), lessThan(-18));
      expect(_levelAt(m, 280), lessThan(-30));
    });

    test('the hats: metal over 6 kHz; the open one rings longer', () {
      final c = _mono(closedHat(0)), o = _mono(openHat(0));
      for (final (name, m) in [('closed', c), ('open', o)]) {
        expect(_share(m, 0, 3000), lessThan(0.03), reason: name);
        expect(_centroid(m), greaterThan(7000), reason: name);
      }
      expect(_levelAt(c, 40), lessThan(-20));
      expect(_levelAt(o, 100), greaterThan(-20));
      expect(_levelAt(o, 100), greaterThan(_levelAt(c, 40) + 6));
    });

    test('the ride: bright, a bell, a long wash', () {
      final m = _mono(ride(0));
      expect(_share(m, 0, 2000), lessThan(0.03));
      expect(_centroid(m), inInclusiveRange(4000, 11000));
      expect(_levelAt(m, 300), greaterThan(-20));
      expect(_levelAt(m, 780), lessThan(-12));
      // The bell: a peak near 3.1 kHz over the band around it.
      final p = _power(m);
      const n = 16384;
      double band(double lo, double hi) {
        var s = 0.0;
        for (var b = (lo * n / _sr).round(); b < hi * n / _sr; b++) {
          s += p[b];
        }
        return s / (hi - lo);
      }

      expect(band(3050, 3150), greaterThan(3 * band(2600, 3000)));
    });

    test('the crash: bright noise, a long tail', () {
      final m = _mono(crash(0));
      expect(m.length, (2.0 * _sr).round());
      expect(_share(m, 0, 1500), lessThan(0.03));
      expect(_centroid(m), greaterThan(5000));
      expect(_levelAt(m, 1000), inInclusiveRange(-24, -6));
      expect(_levelAt(m, 1950), lessThan(-20));
    });

    test('the 909 snare: its body on the pitch, a snappy top', () {
      for (final hz in [175.0, 220.0]) {
        final m = _mono(snare909(0, pitchHz: hz));
        final p = _power(m);
        const n = 16384;
        var best = (100 * n / _sr).round();
        for (var b = best; b < 400 * n / _sr; b++) {
          if (p[b] > p[best]) best = b;
        }
        expect(best * _sr / n, closeTo(hz, hz * 0.06), reason: '$hz Hz');
        expect(_share(m, 2000, 12000), greaterThan(0.2), reason: '$hz');
        expect(_levelAt(m, 200), lessThan(-20), reason: '$hz Hz');
      }
    });

    test('the kit makes each voice and keeps it', () {
      final kit = percKit();
      for (final v in PercVoice.values.where((v) => !v.latin)) {
        final h = PercHit(0, 1, v);
        expect(identical(kit(h), kit(h)), isTrue, reason: v.name);
        expect(kit(h).every((x) => x.isFinite), isTrue, reason: v.name);
      }
      expect(kit(const PercHit(0, 1, PercVoice.clap)), clap(0));
      expect(
        kit(const PercHit(0, 1, PercVoice.snare909, pitchHz: 220)),
        snare909(0, pitchHz: 220),
      );
    });
  });

  group('planning', () {
    for (final e in _kitStyles.entries) {
      final kit = e.key, name = e.value;
      test('$name: the ${kit.name} kit on its steps, with the kicks', () {
        final o = preset(name);
        expect(o.percKit, kit);
        final spec = percKits[kit]!;
        // (Kicks that ring themselves leave the struck metal of a kit out.)
        if (spec.back.struck) o.kickFlavor = 'industrial_grind';
        final a = _song(o.targetBpm);
        final plan = planFor(a, o);
        expect(
          _expectKitSane(
            plan,
            name,
            roll: spec.roll,
            inBreaks: spec.back.struck ? spec.crash : null,
          ),
          greaterThan(200),
        );
        final kb = plan.kickBeat;
        final kt = [for (final k in plan.hits) k.t];
        final steps = <PercVoice, Set<int>>{};
        var backOnKick = 0, back = 0;
        for (final h in plan.perc) {
          final sec = _partOf(plan, h.t);
          if (sec == null) continue;
          final (s, off) = _step(h.t, sec.start, kb);
          expect(off, lessThan(0.002), reason: '$name ${h.voice.name}');
          (steps[h.voice] ??= {}).add(s);
          if (h.voice == spec.back && spec.backSteps.contains(s)) {
            back++;
            if (kt.any((k) => (k - h.t).abs() < 0.03)) backOnKick++;
          }
        }
        // The backbeat on 2 and 4 (and the phrase fills on 13-15), on the
        // kicks there.
        expect(steps[spec.back], containsAll(spec.backSteps), reason: name);
        expect(
          steps[spec.back]!.difference({
            ...spec.backSteps,
            if (spec.fill == null) ...{13, 14, 15},
          }),
          isEmpty,
          reason: name,
        );
        // (Or, of a kit that keeps off them, on none.)
        expect(
          backOnKick,
          spec.offKicks ? 0 : greaterThan(0.9 * back),
          reason: name,
        );
        // The hats on the off-beats (the tekk kit's softer 16ths between).
        final hats = <int>{
          ...?steps[PercVoice.openHat],
          ...?steps[PercVoice.closedHat],
          ...?steps[PercVoice.ride],
          ...?steps[PercVoice.hiss],
        };
        expect(hats, containsAll(spec.hatSteps), reason: name);
        expect(
          hats.difference({...spec.hatSteps, ...spec.ghostSteps}),
          isEmpty,
          reason: name,
        );
        if (spec.ghostSteps.isNotEmpty) {
          expect(steps[spec.ghost], containsAll(spec.ghostSteps));
        }
        // (No off-beat of a kit is left empty.)
        expect(
          {...spec.hatSteps, ...spec.backSteps},
          containsAll(kOffBeats),
          reason: name,
        );
        // A crash where each drop comes in, on its first kick.
        final crashes = [
          for (final h in plan.perc)
            if (h.voice == spec.crash) h.t,
        ];
        for (final sec in plan.kickSections) {
          final first = kt.firstWhere((k) => k >= sec.start - 0.005);
          if (first >= sec.end) continue;
          expect(
            crashes.any((c) => (c - first).abs() < 1e-6),
            isTrue,
            reason: '$name: crash at ${sec.start}',
          );
        }
        for (final c in crashes) {
          // (One in a break answers its kicks.)
          if (spec.back.struck && !_inPart(plan, c)) continue;
          expect(kt.any((k) => (k - c).abs() < 0.03), isTrue, reason: name);
        }
        // A snare roll up the builds, getting louder and denser.
        final roll = [
          for (final h in plan.perc)
            if (!_inPart(plan, h.t) &&
                !(spec.back.struck && h.voice == spec.crash))
              h,
        ];
        expect(roll, isNotEmpty, reason: '$name: a roll');
        for (final b in plan.builds) {
          final r = [
            for (final h in roll)
              if (h.t >= b.start - 1e-3 && h.t < b.end + 1e-3) h,
          ];
          for (var i = 1; i < r.length; i++) {
            expect(r[i].gain, greaterThanOrEqualTo(r[i - 1].gain - 1e-9));
            // (A stop in the build silences it too.)
            if (plan.pauses.any(
              (p) => p.start < r[i].t + 1e-3 && p.end > r[i - 1].t,
            )) {
              continue;
            }
            expect(
              r[i].t - r[i - 1].t,
              lessThanOrEqualTo(kb + 1e-3),
              reason: '$name roll',
            );
          }
          if (r.length >= 8) {
            // 16ths toward the end.
            var least = double.infinity;
            for (var i = 1; i < r.length; i++) {
              least = math.min(least, r[i].t - r[i - 1].t);
            }
            expect(least, closeTo(kb / 4, 2e-3), reason: '$name roll');
          }
        }
      });
    }

    test('stops, chops and holes: the kit stops with the kicks', () {
      for (final name in ['Hard', 'Rawstyle', 'Terror', 'Tekk bounce']) {
        final o = preset(name);
        final a = _song(o.targetBpm);
        final plan = planFor(a, o);
        expect(plan.pauses, isNotEmpty, reason: name);
        // Grooves move kicks off the beat: their gaps may be 1.5 beats.
        final gap = o.groove == Groove.onBeat ? 1.6 : 2.5;
        expect(_expectKitSane(plan, name, maxGapBeats: gap), greaterThan(100));
        // Rings stop at a stop.
        for (final h in plan.perc) {
          for (final s in plan.pauses) {
            if (s.start > h.t + 0.002) {
              expect(h.t + h.maxLen, lessThanOrEqualTo(s.start + 1e-6));
            }
          }
        }
      }
    });

    test('the kicks never move; the plan is the same on every run', () {
      final a = rechnungSong();
      for (final name in ['Uptempo', 'Hardstyle', 'Frenchcore', 'Hardtekk']) {
        for (final take in [0, 1, 2]) {
          for (final r in [Randomize.off, Randomize.some]) {
            final on = preset(name, randomize: r);
            final off = copyOf(on)..perc = Percussion.off;
            final pOn = planFor(a, on, take: take);
            final pOff = planFor(a, off, take: take);
            final why = '$name take $take ${r.name}';
            expect(pOff.perc, isEmpty, reason: why);
            expect(pOn.perc, isNotEmpty, reason: why);
            expect(planKey(pOn).split('\nperc').first, planKey(pOff));
            expect(
              planKey(planFor(a, copyOf(on), take: take)),
              planKey(pOn),
              reason: '$why again',
            );
            _expectKitSane(pOn, why, maxGapBeats: 2.5);
          }
        }
      }
    });

    test('take 0 plays the kit as it comes; randomized takes vary it', () {
      final a = _song(150);
      final keys = <String>{};
      for (var take = 0; take < 6; take++) {
        final p = planFor(
          a,
          preset('Hardstyle', randomize: Randomize.lots),
          take: take,
        );
        keys.add(
          [for (final h in p.perc) '${h.voice.index}@${h.t.toStringAsFixed(3)}']
              .join(' '),
        );
      }
      expect(keys.length, greaterThan(1));
      final plain = planFor(a, preset('Hardstyle'));
      expect(plain.perc.any((h) => h.voice == PercVoice.openHat), isTrue);
      expect(plain.perc.any((h) => h.voice == PercVoice.closedHat), isFalse);
    });

    test('two kicks a beat: the kit on the kick grid', () {
      // Uptempo's 200 BPM kicks on a 100 BPM song: two kicks a song beat.
      final a = _song(100);
      final o = preset('Uptempo');
      final plan = planFor(a, o);
      expect(plan.kickBeat, closeTo(a.beatSec / 2, 1e-3));
      expect(_expectKitSane(plan, 'x2'), greaterThan(300));
      final kt = [for (final k in plan.hits) k.t];
      var claps = 0, onKick = 0;
      for (final h in plan.perc) {
        final sec = _partOf(plan, h.t);
        if (sec == null) continue;
        final (s, off) = _step(h.t, sec.start, plan.kickBeat);
        expect(off, lessThan(0.002));
        if (h.voice == PercVoice.clap && (s == 4 || s == 12)) {
          claps++;
          if (kt.any((k) => (k - h.t).abs() < 0.005)) onKick++;
        }
        if (h.voice == PercVoice.ride) expect(kOffBeats, contains(s));
      }
      expect(onKick, greaterThan(0.9 * claps));
      // Two claps per kick bar: about one per song beat in the drops.
      expect(claps, greaterThan(40 * 4 * 0.8));
    });

    test('3:2: the hats between the kicks, the backbeat on them', () {
      final a = _song(100);
      final o = before44(preset('Hardstyle'))..ratio = TempoRatio.triplet;
      final plan = planFor(a, o);
      expect(plan.kickBeat, closeTo(a.beatSec * 2 / 3, 1e-3));
      expect(_expectKitSane(plan, '3:2'), greaterThan(200));
      final kt = [for (final k in plan.hits) k.t];
      var hats = 0, between = 0;
      for (final h in plan.perc) {
        if (!_inPart(plan, h.t)) continue;
        if (h.voice == PercVoice.openHat) {
          hats++;
          final j = kt.lastIndexWhere((k) => k < h.t);
          if (j >= 0 &&
              j + 1 < kt.length &&
              (h.t - (kt[j] + kt[j + 1]) / 2).abs() < 0.005) {
            between++;
          }
        }
      }
      expect(between, greaterThan(0.9 * hats));
    });

    test('a style mixed in plays its own kit; the editor sets one drop', () {
      final a = _song(150);
      final o = preset('Hardstyle');
      final plain = planFor(a, copyOf(o)..perc = Percussion.off);
      expect(plain.kickSections.length, greaterThanOrEqualTo(2));
      final blocks = a.bars ~/ 4;
      final second = (plain.kickSections[1].start / (a.beatSec * 16)).round();
      final e = ZaagEdits(
        input: 'song.mp3',
        blocks: blocks,
        parts: {
          for (var b = second; b < blocks; b++)
            b: const BlockEdit(perc: Percussion.tekk),
        },
      );
      final off = copyOf(o)..perc = Percussion.off;
      final plan = planFor(a, off, edits: e);
      expect(plan.perc, isNotEmpty);
      for (final h in plan.perc) {
        expect(h.t, greaterThan(plain.kickSections[0].end));
      }
      expect(plan.perc.any((h) => h.voice == PercVoice.closedHat), isTrue);
      expect(planKey(plan).split('\nperc').first, planKey(plain));
      // "Style kit" on a drop: the kit of that drop's style.
      final e2 = ZaagEdits(
        input: 'song.mp3',
        blocks: blocks,
        parts: {
          for (var b = second; b < blocks; b++)
            b: const BlockEdit(perc: Percussion.style),
        },
      );
      final plan2 = planFor(a, off, edits: e2);
      expect(plan2.perc.any((h) => h.voice == PercVoice.openHat), isTrue);
    });
  });

  group('recorded kits', () {
    double rmsDb(Float32List x, double from, double to) {
      final a = (from * _sr).round(),
          b = math.min(x.length ~/ 2, (to * _sr).round());
      var p = 0.0;
      for (var i = 2 * a; i < 2 * b; i++) {
        p += x[i] * x[i];
      }
      return 10 * math.log(p / math.max(1, 2 * (b - a)) + 1e-20) / math.ln10;
    }

    test('every recording: there, stereo, finite, at most 2 s', () {
      // The ones the kits play, and no others (cut to what plays).
      expect(kLiveLayers, ['medium', 'hard']);
      final shipped = {
        for (final f in Directory('assets/live_drums').listSync())
          if (f.path.endsWith('.wav')) f.uri.pathSegments.last,
      };
      expect(shipped, {
        for (final d in kLiveDrums)
          for (final l in kLiveLayers) '${d}_$l.wav',
      });
      for (final d in kLiveDrums) {
        for (final l in kLiveLayers) {
          final name = '${d}_$l';
          final file = File('assets/live_drums/$name.wav');
          expect(file.existsSync(), isTrue);
          // A 44-byte header and at most 2 s of 24-bit stereo.
          expect(
            file.lengthSync(),
            lessThanOrEqualTo(44 + kLiveMaxSec * 48000 * 6),
            reason: name,
          );
          final x = liveDrum(name);
          expect(x.length, lessThanOrEqualTo(2 * kLiveMaxSec * _sr));
          expect(x.length, greaterThan(0.2 * _sr), reason: name);
          expect(x.every((v) => v.isFinite), isTrue, reason: name);
          // A stereo mix: the channels differ.
          var diff = 0.0;
          for (var i = 0; i < x.length; i += 2) {
            diff = math.max(diff, (x[i] - x[i + 1]).abs());
          }
          expect(diff, greaterThan(1e-4), reason: name);
          // No click at the end.
          expect(x[x.length - 2].abs(), lessThan(1e-3), reason: name);
        }
      }
    });

    test('a drum\'s layers keep their recorded levels, its medium hit at '
        'the snare\'s', () {
      final snare = percHitDb(dembowSnare(0), _sr, len: 0.04);
      for (final d in kLiveDrums) {
        final medium = rmsDb(liveDrum('${d}_medium'), 0, 0.04);
        final hard = rmsDb(liveDrum('${d}_hard'), 0, 0.04);
        expect(
          percHitDb(liveDrum('${d}_medium'), _sr, len: 0.04),
          closeTo(snare, 0.5),
          reason: d,
        );
        expect(hard, greaterThan(medium), reason: '$d hard');
      }
    });

    test('a cymbal cut at 2 s fades out, not off', () {
      for (final name in ['crash_hard', 'china_hard', 'ride_medium']) {
        final x = liveDrum(name);
        expect(x.length, 2 * kLiveMaxSec * _sr, reason: name);
        final ring = rmsDb(x, 1.3, 1.4);
        // Still ringing before the fade, gone by the end, smoothly.
        expect(ring, greaterThan(rmsDb(x, 0, 0.04) - 40), reason: name);
        expect(rmsDb(x, 1.98, 2.0), lessThan(ring - 25), reason: name);
        expect(rmsDb(x, 1.8, 1.85), lessThan(ring - 3), reason: name);
        expect(rmsDb(x, 1.8, 1.85), greaterThan(ring - 20), reason: name);
      }
    });

    test('the kit plays them as liveDrum gives them, made once', () {
      final kit = percKit();
      const h = PercHit(0, 1, PercVoice.snare909, recording: 'snare_hard');
      final s = kit(h);
      expect(identical(kit(h), s), isTrue);
      expect(s, liveDrum('snare_hard'));
      // A synthesised kit's hit plays no recording.
      expect(kit(const PercHit(0, 1, PercVoice.snare909)), snare909(0));
    });

    for (final kit in [Percussion.studio, Percussion.metal]) {
      test(
        '${kit.name}: recorded drums on the kit\'s steps, with the kicks',
        () {
          final metal = kit == Percussion.metal;
          final o = preset('Hardstyle')..perc = kit;
          expect(kit.recorded, isTrue);
          final a = _song(o.targetBpm);
          final plan = planFor(a, o);
          expect(_expectKitSane(plan, kit.name), greaterThan(200));
          final kb = plan.kickBeat;
          final seen = <String, Set<int>>{};
          final roll = <String>[];
          for (final h in plan.perc) {
            final r = h.recording;
            expect(r, isNotNull, reason: '${h.voice} at ${h.t}');
            expect(File('assets/live_drums/$r.wav').existsSync(), isTrue);
            final sec = _partOf(plan, h.t);
            if (sec == null) {
              // The roll up a build: the snare, hard over its 16ths.
              expect(r, anyOf('snare_medium', 'snare_hard'));
              roll.add(r!);
              continue;
            }
            final (s, _) = _step(h.t, sec.start, kb);
            (seen[r!] ??= {}).add(s);
          }
          final back = metal ? 'rimshot_hard' : 'snare_hard';
          expect(seen[back], {4, 12});
          expect(seen['${metal ? 'china' : 'crash'}_hard'], isNotEmpty);
          if (metal) {
            expect(seen['ride_bell_medium'], {2});
            expect(seen['ride_medium'], {6, 10, 14});
          } else {
            expect(seen['open_hat_medium'], {14});
            expect(seen['loose_hat_medium'], {2, 6, 10});
          }
          expect(seen['closed_hat_medium'], percKits[kit]!.ghostSteps.toSet());
          expect(seen['tom_14_medium'], {13});
          expect(seen['tom_15_medium'], {14});
          expect(seen['tom_18_hard'], {15});
          expect(roll, contains('snare_medium'));
          expect(roll.last, 'snare_hard');
          // Only these (no other drum).
          expect(
            seen.keys.toSet().difference({
              back,
              '${metal ? 'china' : 'crash'}_hard',
              'ride_bell_medium',
              'ride_medium',
              'open_hat_medium',
              'loose_hat_medium',
              'closed_hat_medium',
              'tom_14_medium',
              'tom_15_medium',
              'tom_18_hard',
            }),
            isEmpty,
          );
          // The plan's kicks and hit times are the synthesised kit's.
          final synth = planFor(a, copyOf(o)..perc = Percussion.frenchcore);
          expect(
            planKey(plan).split('\nperc').first,
            planKey(synth).split('\nperc').first,
          );
        },
      );
    }

    test('a synthesised kit plays no recordings; the editor gives one drop a '
        'recorded kit', () {
      for (final k in percKits.keys) {
        if (k.recorded) continue;
        final o = preset('Hardstyle')..perc = k;
        final plan = planFor(_song(150), o);
        expect(plan.perc.every((h) => h.recording == null), isTrue);
      }
      final a = _song(150);
      final o = preset('Hardstyle');
      final plain = planFor(a, copyOf(o)..perc = Percussion.off);
      final blocks = a.bars ~/ 4;
      final second = (plain.kickSections[1].start / (a.beatSec * 16)).round();
      final e = ZaagEdits(
        input: 'song.mp3',
        blocks: blocks,
        parts: {
          for (var b = second; b < blocks; b++)
            b: const BlockEdit(perc: Percussion.metal),
        },
      );
      final plan = planFor(a, copyOf(o), edits: e);
      final first = plain.kickSections[0];
      expect(
        plan.perc
            .where((h) => h.t >= first.start && h.t < first.end)
            .every((h) => h.recording == null),
        isTrue,
      );
      expect(
        plan.perc.any((h) => h.t > first.end && h.recording == 'rimshot_hard'),
        isTrue,
      );
    });
  });

  group('the song', () {
    test('a backbeat and hats are found; a plain song has neither', () {
      final a = _song(150);
      final plan = planFor(a, preset('Hardstyle'));
      expect(plan.percBars.length, greaterThan(30));
      const sr = 22050;
      final plain = songKitParts(_music(a, sr), sr, plan.percBars);
      expect(plain.backbeat, isFalse);
      expect(plain.hats, isFalse);
      final back = songKitParts(
        _music(a, sr, clapSteps: const [4, 12]),
        sr,
        plan.percBars,
      );
      expect(back.backbeat, isTrue);
      expect(back.hats, isFalse);
      final hats = songKitParts(
        _music(a, sr, clapSteps: kOffBeats),
        sr,
        plan.percBars,
      );
      expect(hats.hats, isTrue);
      expect(hats.backbeat, isFalse);
      final sixteenths = songKitParts(
        _music(a, sr, clapSteps: const [1, 3, 5, 7, 9, 11, 13, 15]),
        sr,
        plan.percBars,
      );
      expect(sixteenths.hats, isTrue);
      expect(songKitParts(_music(a, sr), sr, const []).backbeat, isFalse);
    });

    test('a kit mixes in: the kicks as without it, the drops get it, a song '
        'with its own backbeat gets a quieter one', () {
      const sr = 22050;
      final a = _song(150);
      final o = preset('Hardstyle');
      final plan = planFor(a, o);
      final dry = _music(a, sr);
      final without = Float32List.fromList(dry);
      final s0 = renderZaag(without, sr, plan, (_) => _kick(sr), o);
      final withP = Float32List.fromList(dry);
      final s1 = renderZaag(
        withP,
        sr,
        plan,
        (_) => _kick(sr),
        o,
        percFor: percKit(sr: sr),
      );
      expect(s1.percHits, plan.perc.length);
      expect(s1.kickHitVsMusicK, s0.kickHitVsMusicK);
      expect(s1.rawHitK, s0.rawHitK);
      expect(s1.kickCorrDb, s0.kickCorrDb);
      expect(s1.kickTrackDb, s0.kickTrackDb);
      expect(s1.songKit, isNotNull);
      expect(s1.songKit!.backbeat, isFalse);
      expect(s1.percVsKickLu, inInclusiveRange(-30, 0));
      expect(s1.percVsMixLu, lessThan(s1.percVsKickLu + 1e-9));
      expect(withP.every((v) => v.isFinite && v.abs() <= 0.8412), isTrue);
      expect(s1.outPeak, lessThanOrEqualTo(0.8412));

      final own = _music(a, sr, clapSteps: const [4, 12]);
      final s2 = renderZaag(
        Float32List.fromList(own),
        sr,
        plan,
        (_) => _kick(sr),
        o,
        percFor: percKit(sr: sr),
      );
      expect(s2.songKit!.backbeat, isTrue);
      // Off: nothing changes.
      final off = copyOf(o)..perc = Percussion.off;
      final x = Float32List.fromList(dry);
      renderZaag(x, sr, planFor(a, off), (_) => _kick(sr), off);
      expect(x, without);
    });
  });

  group('options', () {
    test('every style plays its kit, on by default', () {
      const want = {
        'Uptempo': Percussion.uptempo,
        'Zaagphoric': Percussion.uptempo,
        'Hard': Percussion.uptempo,
        'Raw uptempo': Percussion.uptempo,
        'Long zaag': Percussion.uptempo,
        'High zaag': Percussion.uptempo,
        'Frenchcore': Percussion.frenchcore,
        'Hardstyle': Percussion.hardstyle,
        'Rawstyle': Percussion.hardstyle,
        'Euphoric hardstyle': Percussion.hardstyle,
        'Hardtekk': Percussion.tekk,
        'Tekk bounce': Percussion.tekk,
        'Oldschool hardcore': Percussion.hardcore,
        'Terror': Percussion.uptempo,
        'Industrial': Percussion.industrial,
        'Switch-up': Percussion.uptempo,
        'Mix up': Percussion.off,
        'KRACH': Percussion.off,
        'Slowtempo': Percussion.dembow,
        'Zaagahton': Percussion.full,
        'Zaag bounce': Percussion.dembow,
        'Latin zaag': Percussion.dembow,
        'Latin Growl': Percussion.dembow,
        'Downtempo': Percussion.dembow,
        'Sped up': Percussion.uptempo,
        'Happy hardcore': Percussion.hardcore,
        'Drops only': Percussion.uptempo,
      };
      expect(zaagPresets.map((p) => p.name).toSet(), want.keys.toSet());
      for (final p in zaagPresets) {
        final o = ZaagOptions();
        p.apply(o);
        // (Mix up has no drums: they would cover what tells its sounds apart.)
        final none = want[p.name] == Percussion.off;
        expect(
          o.perc,
          none ? Percussion.off : Percussion.style,
          reason: p.name,
        );
        expect(o.percKit, want[p.name], reason: p.name);
        expect(o.percDb, 0, reason: p.name);
      }
      // Each switch-up part and each style the editor can pick plays its
      // style's kit.
      final su = ZaagOptions();
      presetNamed('Switch-up')!.apply(su);
      for (final x in switchUpStyles(su, 0)) {
        expect(x.percKit, Percussion.uptempo);
      }
      for (final e in presetLibrary().entries) {
        expect(e.value.percKit, want[e.key], reason: e.key);
      }
    });

    test('no style: the kit by tempo and kick type', () {
      expect(ZaagOptions(perc: Percussion.style).percKit, Percussion.uptempo);
      expect(
        ZaagOptions(perc: Percussion.style, targetBpm: 110).percKit,
        Percussion.dembow,
      );
      expect(
        ZaagOptions(
          perc: Percussion.style,
          targetBpm: 150,
          kicks: KickKind.hardstyle,
        ).percKit,
        Percussion.hardstyle,
      );
      expect(
        ZaagOptions(perc: Percussion.style, kicks: KickKind.tekk).percKit,
        Percussion.tekk,
      );
      expect(
        ZaagOptions(perc: Percussion.style, kicks: KickKind.oldschool).percKit,
        Percussion.frenchcore,
      );
      // A kit picked by name plays whatever the style.
      final o = ZaagOptions(perc: Percussion.frenchcore)..style = 'Hardstyle';
      expect(o.percKit, Percussion.frenchcore);
      expect(ZaagOptions().perc, Percussion.off);
      expect(ZaagOptions().percKit, Percussion.off);
    });

    test('save and load, old values too', () {
      for (final p in Percussion.values) {
        final o = ZaagOptions(perc: p, percDb: -3)..style = 'Frenchcore';
        final back = ZaagOptions.fromJson(o.toJson());
        expect(back.perc, p);
        expect(back.percKit, o.percKit);
        expect(back.percDb, -3);
      }
      // Edits and takes (read with fromJson alone) play as they were saved:
      // off, dembow and full as they were, and without percussion (saved
      // before it existed) off.
      for (final (name, want) in [
        ('off', Percussion.off),
        ('dembow', Percussion.dembow),
        ('full', Percussion.full),
      ]) {
        final o = ZaagOptions.fromJson({'perc': name, 'style': 'Hardstyle'});
        expect(o.perc, want);
        expect(o.percKit, want);
      }
      expect(ZaagOptions.fromJson(const {}).perc, Percussion.off);
      expect(ZaagOptions.fromJson({'perc': 'cowbell'}).perc, Percussion.off);
      // The editor's per-drop choice too.
      for (final p in Percussion.values) {
        final b = BlockEdit(perc: p);
        expect(BlockEdit.fromJson(b.toJson()).perc, p);
      }
    });

    test('a saved style keeps its percussion', () {
      final o = ZaagOptions();
      presetNamed('Hardtekk')!.apply(o);
      o.perc = Percussion.hardcore;
      final u = UserStyle('Mine', o.toJson());
      final back = UserStyle.fromJson(u.toJson())!;
      expect(back.zaagOptions.perc, Percussion.hardcore);
      expect(back.matches(o), isTrue);
      final st = styleStateOf(o, const []);
      expect(st.base, 'Hardtekk');
      expect(st.modified, isTrue);
      expect(
        styleChanges(o, st),
        contains('Percussion: ${Percussion.hardcore.label}'),
      );
    });

    test('the menu offers off, the style kit, then every kit', () {
      expect(Percussion.menu.first, Percussion.off);
      expect(Percussion.menu[1], Percussion.style);
      expect(Percussion.menu.toSet(), Percussion.values.toSet());
      expect(Percussion.menu.length, Percussion.values.length);
      for (final k in percKits.keys) {
        expect(k.latin, isFalse);
      }
      // Every kit as "Name: what it plays".
      for (final k in percKits.keys) {
        expect(k.label, matches(RegExp(r'^[A-Z][a-z ]+: [a-z0-9]')));
      }
      expect(percKits.keys.toSet(), {
        Percussion.hardstyle,
        Percussion.uptempo,
        Percussion.frenchcore,
        Percussion.hardcore,
        Percussion.tekk,
        Percussion.studio,
        Percussion.metal,
        Percussion.industrial,
      });
    });
  });

  // 2.17.0 saved off, dembow or full, off for every style but Latin zaag
  // (the default then): settings and saved styles written before the kits
  // ('percV' below 2) play their style's kit for an off; written since, an
  // off is the user's.
  group('settings from before the kits', () {
    late Directory dir;
    final z = ZaagService.instance;

    setUp(() {
      dir = zaagTempDir('zaag_perc_settings_');
      z
        ..settingsPath = '${dir.path}\\zaag.json'
        ..libraryDir = '${dir.path}\\library'
        ..builtInDir = '${dir.path}\\builtin';
    });

    /// The options [style] had in 2.17.0 (its perc [perc], or none).
    Map<String, dynamic> old(String style, String? perc) {
      final o = ZaagOptions();
      presetNamed(style)!.apply(o);
      final j = o.toJson();
      if (perc == null) {
        j.remove('perc');
      } else {
        j['perc'] = perc;
      }
      return j;
    }

    ZaagOptions loaded(Map<String, dynamic> settings) {
      File(z.settingsPath).writeAsStringSync(jsonEncode(settings));
      z.load(force: true);
      return z.options;
    }

    test('2.17 settings: a style with off plays its kit, as it comes', () {
      for (final (style, kit) in [
        ('Hardstyle', Percussion.hardstyle),
        ('Uptempo', Percussion.uptempo),
        ('Terror', Percussion.uptempo),
        ('Zaagahton', Percussion.full),
        ('Zaag bounce', Percussion.dembow),
      ]) {
        final o = loaded({'options': old(style, 'off')});
        expect(o.perc, Percussion.style, reason: style);
        expect(o.percKit, kit, reason: style);
        expect(z.styleState.base, style);
        expect(z.styleState.modified, isFalse, reason: style);
      }
      // A saved style too: it plays its kit and is still itself.
      final saved = {
        'name': 'Mine',
        'options': old('Frenchcore', 'off')..['kickDb'] = 2.0,
        'styleMix': <String>[],
      };
      loaded({
        'options': old('Frenchcore', 'off')..['kickDb'] = 2.0,
        'userStyles': [saved],
        'userStyle': 'Mine',
      });
      final u = z.userStyles.single;
      expect(u.zaagOptions.percKit, Percussion.frenchcore);
      expect(z.options.percKit, Percussion.frenchcore);
      expect(z.styleState.base, 'Mine');
      expect(z.styleState.modified, isFalse);
      // And the same read on its own.
      expect(UserStyle.fromJson(saved)!.zaagOptions.perc, Percussion.style);
    });

    test('settings with no percussion play the kit', () {
      final o = loaded({'options': old('Hardtekk', null)});
      expect(o.perc, Percussion.style);
      expect(o.percKit, Percussion.tekk);
      expect(z.styleState.modified, isFalse);
      // Without a built-in style: the kit by tempo and kick type.
      final custom = old('Hardstyle', null)..['style'] = '';
      expect(loaded({'options': custom}).percKit, Percussion.hardstyle);
      final u = UserStyle.fromJson({
        'name': 'Old',
        'options': {'style': 'Hardstyle'},
      })!;
      expect(u.zaagOptions.perc, Percussion.style);
      expect(u.zaagOptions.percKit, Percussion.hardstyle);
    });

    test('an off saved since stays off', () {
      final o = ZaagOptions();
      presetNamed('Hardstyle')!.apply(o);
      z.options = o..perc = Percussion.off;
      z.userStyles = [UserStyle('Quiet', o.toJson())];
      z.save();
      final saved = jsonDecode(File(z.settingsPath).readAsStringSync()) as Map;
      expect(saved['percV'], kPercVersion);
      expect((saved['userStyles'] as List).single['percV'], kPercVersion);
      z.load(force: true);
      expect(z.options.perc, Percussion.off);
      expect(z.options.percKit, Percussion.off);
      expect(z.styleState.modified, isTrue);
      expect(z.userStyles.single.zaagOptions.perc, Percussion.off);
      expect(
        withStylePerc(old('Hardstyle', 'off'), current: true)['perc'],
        'off',
      );
    });

    test('2.17 Latin zaag with the dembow loads as it was', () {
      // The settings as 2.17.0 wrote them.
      final latin = {
        'options': {
          'targetBpm': 110.0,
          'minBpm': 100.0,
          'maxBpm': 120.0,
          'feel': 'auto',
          'pitchWithSpeed': false,
          'amount': 'auto',
          'kickDb': 0.0,
          'sidechain': 0.65,
          'builds': true,
          'dropStops': true,
          'followChords': true,
          'variety': 'perDrop',
          'fills': 'phrase',
          'pattern': 'straight',
          'ending': 'lastKick',
          'variation': 'subtle',
          'vocalDb': 4.0,
          'kicks': 'slow',
          'structure': 'built',
          'pauses': 'some',
          'tone': 'open',
          'groove': 'onBeat',
          'ratio': 'classic',
          'switchUp': false,
          'style': 'Latin zaag',
          'randomize': 'some',
          'intro': 'auto',
          'opener': 'auto',
          'buildStyle': 'auto',
          'dropLen': 'auto',
          'breakLen': 'auto',
          'stopAmount': 'auto',
          'perc': 'dembow',
          'percDb': 0.0,
          'kickSub': true,
          'pump': 'hold',
        },
        'kick': 'auto',
        'useBuiltIn': true,
        'styleMix': <String>[],
        'bpmHints': <String, double>{},
        'userStyles': <Object>[],
        'userStyle': '',
        'sfx': {'v': 1, 'on': false, 'sounds': <Object>[]},
      };
      final o = loaded(latin);
      expect(o.perc, Percussion.dembow);
      expect(o.percKit, Percussion.dembow);
      // (Long kicks, their sound, the melody and the power came later: at
      // their defaults.)
      expect(o.toJson(), {
        ...(latin['options'] as Map).cast<String, dynamic>(),
        'longKicks': 'auto',
        'longSound': 'kick',
        'kickSource': 'synth',
        'latinVoice': 'original',
        'growlEngine': 'v2',
        'growlBass': 'higher',
        'kickEngine': 'auto',
        'kickSound': 'style',
        // (v3.6's sound, the default since.)
        'kickFinish': 'studio',
        'dropMoves': 'on',
        'stepUp': 'beforeDrops',
        'melodyWriting': 'written',
        'landing': 'home',
        'shortKicks': 'tight',
        // (Later still.)
        'highZaag': 'auto',
        'kickChops': 'some',
        'shape': 'auto',
        'closer': true,
        'beatCare': true,
        'ownFrench': true,
        'newHard': true,
        'newMixUp': true,
        'newUptempo': true,
        'moreUptempo': true,
        'shortBreaks': true,
        'smoothVolume': true,
        'autoFx': true,
        'latinPhrases': true,
        'holdMix': 'steady',
        'longKrach': 'driven',
        'extraGallops': 'some',
        'vocalAhead': 3.0,
        'vocalPump': 'off',
        'songPlace': 'clear',
        'screech': false,
        'melody': 'song',
        'power': 'front',
      });
      // (Its kick too, the one from before the style took Long zaag's:
      // shown as a changed Latin zaag.)
      expect(z.styleState.base, 'Latin zaag');
      expect(z.styleState.modified, isTrue);
      expect(z.changesFromStyle, isNotEmpty);
      // Full stays too.
      final full = old('Latin zaag', 'full');
      expect(loaded({'options': full}).perc, Percussion.full);
      expect(z.styleState.modified, isTrue);
    });
  });
}
