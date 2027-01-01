// The Latin chops kick program (Fills.phrase): every 4th bar of a part a
// chop bar (never the same kind twice in a row), beat-4 events between,
// full-level rolls, gated kicks that stop about 30 ms before the next
// hit, octave pickups that never fold down, kicks at least 50 ms apart at
// every kick ratio, and nothing of it in any other style.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_kick_tekk.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_golden_test.dart' show goldenSongs;
import 'zaag_plan_checks.dart';

/// A slow Latin zaag style: 110 BPM slow kicks, straight, the program,
/// subtle (no riffs), some pauses, ending on the last kick.
ZaagOptions latinStyle({Randomize randomize = Randomize.off}) =>
    preset('Zaag bounce', randomize: randomize)
      ..setKickTempo(110)
      ..minBpm = 100
      ..maxBpm = 120
      ..pattern = KickPattern.straight
      ..fills = Fills.phrase
      ..sidechain = 0.65
      ..variation = Variation.subtle
      ..ending = Ending.lastKick;

/// A steady F minor song at 110 BPM: intro, a long drop, a break, a drop.
/// The chords move under the beat-4 bars too, so the kick's tail plays
/// F1 (room for the octave), C2 (a fifth) and C#2 (neither: the fifth
/// below).
final _bars = [
  ...List.filled(8, -30.0),
  ...List.filled(24, -10.0),
  ...List.filled(8, -28.0),
  ...List.filled(24, -10.0),
];
const _roots = [5, 5, 1, 0, 5, 0, 1, 0, 5, 1, 8, 0];
final _song = steadySong(
  110,
  _bars,
  key: const SongKey(5, true, 0.8),
  barRoots: [for (var b = 0; b < _bars.length; b++) _roots[b % 12]],
);

/// The bar of [a] that [t] falls in (a downbeat belongs to its bar).
int _barOf(Analysis a, double t) =>
    ((t - a.beats.first) / (a.beatSec * 4) + 1e-6).floor();

/// Hits of [p] from [from] to [to].
List<KickHit> _hitsIn(ZaagPlan p, double from, double to) => [
  for (final h in p.hits)
    if (h.t >= from - 1e-6 && h.t < to - 1e-6) h,
];

/// Where hit [h] sits in its bar, in 16ths (0-16).
double _step(ZaagPlan p, Analysis a, KickHit h) {
  final bar = _barOf(a, h.t);
  return (h.t - a.barStart(bar)) / (a.beatSec * 4) * 16;
}

/// The program's bar kinds per kick part, in bar order ('-' for a plain
/// bar), from the part's first bar.
List<List<LatinBar>> _partKinds(ZaagPlan p, Analysis a) => [
  for (final s in p.kickSections)
    [
      for (
        var bar = _barOf(a, s.start);
        a.barStart(bar) < s.end - a.beatSec * 0.5;
        bar++
      )
        p.latinBars
                .where((b) => (b.start - a.barStart(bar)).abs() < 1e-3)
                .firstOrNull
                ?.kind ??
            LatinBar.plain,
    ],
];

/// The bars only Latin zaag in phrases has (see zaag_latin_phrases_test).
const _ofPhrases = {LatinBar.call, LatinBar.callBack, LatinBar.halfStops};

/// The checks every Latin chops plan passes: gated kicks (each stops at
/// least [kGateLead] (or half the room) before the next and fades over at
/// most half its length), at least [kMinKickGap] apart inside the parts,
/// and nothing sounding in a kick-free span. [why]: the failure reason.
void _expectGated(ZaagPlan p, String why, {bool legato = false}) {
  final hits = p.hits;
  for (var i = 0; i < hits.length; i++) {
    final h = hits[i];
    if (h.gate <= 0) continue;
    final at = '$why: hit at ${h.t.toStringAsFixed(3)}';
    final next = i + 1 < hits.length ? hits[i + 1].t : double.infinity;
    final room = next - h.t;
    // (A rolling line's own 16ths keep the old choke, right at the next, and
    // so do the kicks of a flavor.)
    // [legato]: Latin zaag in phrases, whose whole kicks ring right into the
    // next.
    final whole = legato && h.gate >= kMaxRing - 1e-6;
    final lead = h.gateFade <= kChokeFade
        ? 0.0
        : math.min(whole ? 0.004 : kGateLead, room / 2);
    expect(h.maxLen, greaterThan(0), reason: at);
    expect(h.maxLen, lessThanOrEqualTo(h.gate + 1e-9), reason: at);
    expect(h.maxLen, lessThanOrEqualTo(room - lead + 1e-9), reason: at);
    expect(h.gateFade, lessThanOrEqualTo(h.maxLen / 2 + 1e-9), reason: at);
    expect(h.gateFade, lessThanOrEqualTo(kEarlyGateFade), reason: at);
    // Inside the program's parts (builds aside): never two kicks closer
    // than 50 ms.
    if (i > 0 && hits[i - 1].gate > 0) {
      expect(
        h.t - hits[i - 1].t,
        greaterThanOrEqualTo(kMinKickGap - 1e-9),
        reason: at,
      );
    }
  }
  for (final s in p.kickFree) {
    for (final h in p.hits) {
      final sounds = h.t < s.end - 1e-6 && h.t + h.maxLen > s.start + 1e-6;
      expect(
        sounds,
        isFalse,
        reason:
            '$why: hit at ${h.t.toStringAsFixed(3)} rings into the '
            'kick-free span ${s.start.toStringAsFixed(3)}',
      );
    }
  }
}

void main() {
  group('the bar plan', () {
    test('every 4th bar a chop, never the same kind twice in a row', () {
      for (var seed = 0; seed < 400; seed++) {
        final bars = 8 + seed % 29;
        final plan = latinBarPlan(bars, seed * 7919 + 3);
        final why = 'seed $seed: $plan';
        expect(plan.length, bars, reason: why);
        LatinBar? last;
        for (var bar = 0; bar < bars; bar++) {
          final k = plan[bar];
          if (bar == bars - 1) {
            expect(k, LatinBar.plain, reason: why);
            continue;
          }
          switch (bar % 4) {
            case 0:
              expect(
                [
                  LatinBar.plain,
                  if (bar >= 4) LatinBar.downbeatStutter,
                  LatinBar.eighths,
                  LatinBar.cut,
                  LatinBar.swell,
                ],
                contains(k),
                reason: why,
              );
            case 1:
              expect(
                [
                  LatinBar.plain,
                  LatinBar.pickup,
                  LatinBar.ghosts,
                  LatinBar.eighths,
                  LatinBar.octavePickup,
                ],
                contains(k),
                reason: why,
              );
            case 2:
              expect(
                [
                  LatinBar.plain,
                  LatinBar.roll,
                  LatinBar.beat3Run,
                  LatinBar.eighths,
                ],
                contains(k),
                reason: why,
              );
            case 3:
              expect(k.isChop, isTrue, reason: why);
              expect(k, isNot(last), reason: why);
              last = k;
          }
          // Never three plain bars in a row.
          if (bar >= 2) {
            expect(
              [
                plan[bar - 2],
                plan[bar - 1],
                k,
              ].every((b) => b == LatinBar.plain),
              isFalse,
              reason: '$why bar $bar',
            );
          }
        }
      }
    });

    test('the draws come out near their weights', () {
      final count = <int, Map<LatinBar, int>>{0: {}, 1: {}, 2: {}};
      var r1 = 0, r2 = 0, r0 = 0, groove = 0, varied = 0;
      for (var seed = 0; seed < 2000; seed++) {
        final plan = latinBarPlan(33, seed);
        for (var bar = 0; bar < 32; bar++) {
          final r = bar % 4;
          if (r == 3) continue;
          if (r == 0 && bar < 4) continue;
          final c = count[r]!;
          c[plan[bar]] = (c[plan[bar]] ?? 0) + 1;
          if (r == 1) r1++;
          if (r == 2) r2++;
          if (r == 0) r0++;
          groove++;
          if (plan[bar] != LatinBar.plain) varied++;
        }
      }
      double share(int r, LatinBar k, int of) => (count[r]![k] ?? 0) / of;
      // r = 1: 95 % an event, split 35/20/30/15.
      expect(share(1, LatinBar.pickup, r1), closeTo(0.95 * 0.35, 0.02));
      expect(share(1, LatinBar.ghosts, r1), closeTo(0.95 * 0.20, 0.02));
      expect(share(1, LatinBar.eighths, r1), closeTo(0.95 * 0.30, 0.02));
      expect(share(1, LatinBar.octavePickup, r1), closeTo(0.95 * 0.15, 0.02));
      // r = 2: 90 % an event (a little more: a third plain bar varies),
      // 45 % a roll, 20 % 16ths on beat 3, 25 % 8ths.
      expect(share(2, LatinBar.plain, r2), closeTo(0.10, 0.02));
      expect(share(2, LatinBar.roll, r2), closeTo(0.45, 0.02));
      expect(share(2, LatinBar.beat3Run, r2), closeTo(0.20, 0.02));
      expect(share(2, LatinBar.eighths, r2), closeTo(0.25, 0.02));
      // r = 0 after the first phrase: a stutter 15 %, else 55 % a beat-4
      // event (8ths 45 %, a cut 30 %, a swell 25 %): 70 % vary.
      expect(share(0, LatinBar.downbeatStutter, r0), closeTo(0.15, 0.02));
      expect(share(0, LatinBar.eighths, r0), closeTo(0.55 * 0.45, 0.02));
      expect(share(0, LatinBar.cut, r0), closeTo(0.55 * 0.30, 0.02));
      expect(share(0, LatinBar.swell, r0), closeTo(0.55 * 0.25, 0.02));
      // The reference varies 83 % of its groove bars.
      expect(varied / groove, inInclusiveRange(0.8, 0.9));
      final chopCount = <LatinBar, int>{};
      for (var seed = 0; seed < 2000; seed++) {
        final plan = latinBarPlan(33, seed);
        for (var bar = 3; bar < 32; bar += 4) {
          chopCount[plan[bar]] = (chopCount[plan[bar]] ?? 0) + 1;
        }
      }
      // Every chop kind plays, the bar roll most and the stutter least.
      final chops = [
        for (final k in LatinBar.values)
          if (k.isChop && !_ofPhrases.contains(k)) chopCount[k] ?? 0,
      ];
      expect(chops.every((c) => c > 0), isTrue);
      expect(chops.first, greaterThan(chops.last * 2));
    });

    test('never three plain bars in a row, the plain drop end counted', () {
      for (var seed = 0; seed < 3000; seed++) {
        final bars = 5 + seed % 31;
        for (final endChop in [false, true]) {
          final plan = latinBarPlan(bars, seed * 31 + 7, endChop: endChop);
          var run = 0;
          for (final k in plan) {
            run = k == LatinBar.plain ? run + 1 : 0;
            expect(run, lessThan(3), reason: 'seed $seed: $plan');
          }
        }
      }
    });

    test('the last bar is plain, or a staccato chop before the last kick', () {
      for (var seed = 0; seed < 50; seed++) {
        expect(latinBarPlan(12, seed).last, LatinBar.plain);
        expect(latinBarPlan(12, seed, endChop: true).last, LatinBar.staccato);
      }
    });

    test('never two chop bars in a row before the last kick', () {
      var seen = 0;
      for (var seed = 0; seed < 500; seed++) {
        // Bar 15 would be a chop bar (r = 3), right before the staccato end
        // bar: it plays plain (one chop, not two).
        final plan = latinBarPlan(17, seed, endChop: true);
        expect(plan[16], LatinBar.staccato, reason: 'seed $seed');
        expect(plan[15], LatinBar.plain, reason: 'seed $seed');
        // The bars before it as without the end chop (bar 14 aside: it
        // varies where it would make three plain bars with bar 15).
        final open = latinBarPlan(17, seed);
        expect(plan.sublist(0, 14), open.sublist(0, 14), reason: 'seed $seed');
        // Without the end chop it stays a chop bar.
        expect(open[15].isChop, isTrue, reason: 'seed $seed');
        if (open[15] == LatinBar.staccato) seen++;
      }
      expect(seen, greaterThan(0));
    });

    test('a skipped bar is plain and moves no other bar', () {
      for (var seed = 0; seed < 100; seed++) {
        final plain = latinBarPlan(16, seed);
        // A beat-4 bar (r = 1) kept as it is: every other bar stays.
        final skipped = latinBarPlan(16, seed, skip: (b) => b == 5);
        expect(skipped[5], LatinBar.plain);
        for (var b = 0; b < 16; b++) {
          if (b != 5) expect(skipped[b], plain[b], reason: 'seed $seed bar $b');
        }
      }
    });

    test('the same seed plays the same, other seeds differ', () {
      final a = latinBarPlan(24, 11);
      expect(latinBarPlan(24, 11), a);
      final others = {
        for (var s = 12; s < 30; s++) latinBarPlan(24, s).join(','),
      };
      expect(others.length, greaterThan(12));
    });
  });

  group('the bar layout', () {
    const step = 0.136; // a 16th at 110 BPM
    final straight = [0.0, 0.25, 0.5, 0.75];
    double s(double p) => p * 16;

    test('beat-4 events and their gates', () {
      final pickup = latinBarKicks(LatinBar.pickup, straight, step);
      expect(pickup.pos.map(s), [0, 4, 8, 15]);
      expect(pickup.free, [(0.75, 15 / 16)]);
      expect(pickup.gate[15 / 16], closeTo(step - 0.020, 1e-9));

      final ghosts = latinBarKicks(LatinBar.ghosts, straight, step);
      expect(ghosts.pos.map(s), [0, 4, 8, 12, 13, 14, 15]);
      for (var x = 12; x < 16; x++) {
        expect(ghosts.gain[x / 16], kGhostGain);
      }

      final eighths = latinBarKicks(LatinBar.eighths, straight, step);
      expect(eighths.pos.map(s), [0, 4, 8, 12, 14]);

      final octave = latinBarKicks(LatinBar.octavePickup, straight, step);
      expect(octave.pos.map(s), [0, 4, 8, 12, 15.5]);
      expect(octave.up, {15.5 / 16});
      expect(octave.gate[15.5 / 16], 0.050);
      expect(octave.hard, {15.5 / 16});

      final roll = latinBarKicks(LatinBar.roll, straight, step);
      expect(roll.pos.map(s), [0, 4, 8, 12, 13, 14, 15]);
      // Full level, never the fading stutter.
      expect(roll.gain.values.toSet(), {1.0});

      final run = latinBarKicks(LatinBar.beat3Run, straight, step);
      expect(run.pos.map(s), [0, 4, 8, 9, 10, 11, 12, 14]);

      final stutter = latinBarKicks(LatinBar.downbeatStutter, straight, step);
      expect(stutter.pos.map(s), [0, 1, 2, 3, 4, 8, 12]);
      for (var x = 0; x < 4; x++) {
        expect(stutter.gate[x / 16], closeTo(0.75 * step, 1e-9));
        expect(stutter.hard, contains(x / 16));
      }
    });

    test('chop bars', () {
      final barRoll = latinBarKicks(LatinBar.barRoll, straight, step);
      expect(barRoll.pos.map(s), [12, 13, 14]);
      expect(barRoll.free, [(0.0, 0.75), (15 / 16, 1.0)]);
      expect(barRoll.hard, {14 / 16});

      final half = latinBarKicks(LatinBar.halfBar, straight, step);
      expect(half.pos.map(s), [0, 4, 15]);
      expect(half.free, [(0.5, 15 / 16)]);

      final staccato = latinBarKicks(LatinBar.staccato, straight, step);
      expect(staccato.pos.map(s), [0, 4, 8, 12]);
      for (final p in staccato.pos) {
        expect(staccato.gate[p], closeTo(0.8 * step, 1e-9));
        expect(staccato.hard, contains(p));
      }
      expect(staccato.free.length, 4);

      final stutter = latinBarKicks(LatinBar.stutter, straight, step);
      expect(stutter.pos.map(s), [0, 4, 8, 10, 10.5, 11, 11.5, 12, 14]);
      for (final x in [10, 10.5, 11, 11.5]) {
        expect(stutter.hard, contains(x / 16));
      }
    });

    test('at 3:2 and x2 it plays one kick bar of the kick\'s own 16ths', () {
      // Kick 16ths per song bar: 24 at 3:2 (six kick beats), 32 at x2.
      for (final n in [24, 32]) {
        final base = [for (var x = 0; x < n ~/ 4; x++) 4 * x / n];
        List<double> steps(List<double> ps) => [for (final p in ps) p * n];
        final w = (n - 16).toDouble(); // the last kick bar starts here
        for (final k in LatinBar.values) {
          final l = latinBarKicks(k, base, 0.1, kickBars: n / 16);
          for (final p in l.pos) {
            final g = p * n * 2; // 32nds of the kick
            expect((g - g.round()).abs(), lessThan(1e-9), reason: '$k at $p');
          }
          expect(l.pos, [...l.pos]..sort(), reason: '$k');
          // The groove before the program's kick bar plays on.
          if (k != LatinBar.downbeatStutter) {
            for (final p in base) {
              if (p * n < w - 1e-9) expect(l.pos, contains(p), reason: '$k');
            }
          }
        }
        final before = [for (var x = 0.0; x < w; x += 4) x];
        final roll = latinBarKicks(LatinBar.roll, base, 0.1, kickBars: n / 16);
        expect(steps(roll.pos), [
          ...before,
          w,
          w + 4,
          w + 8,
          w + 12,
          w + 13,
          w + 14,
          w + 15,
        ]);
        // 16ths of the kick, at full level.
        expect(roll.gain.values.toSet(), {1.0});
        final barRoll = latinBarKicks(
          LatinBar.barRoll,
          base,
          0.1,
          kickBars: n / 16,
        );
        expect(steps(barRoll.pos), [...before, w + 12, w + 13, w + 14]);
        expect(barRoll.free, [(w / n, (w + 12) / n), ((w + 15) / n, 1.0)]);
        final staccato = latinBarKicks(
          LatinBar.staccato,
          base,
          0.1,
          kickBars: n / 16,
        );
        expect(steps(staccato.pos), [...before, w, w + 4, w + 8, w + 12]);
        for (final g in staccato.gate.values) {
          expect(g, closeTo(0.08, 1e-9)); // 0.8 of a kick 16th
        }
        final stutter = latinBarKicks(
          LatinBar.stutter,
          base,
          0.1,
          kickBars: n / 16,
        );
        expect(steps(stutter.pos).sublist(before.length), [
          w,
          w + 4,
          w + 8,
          w + 10,
          w + 10.5,
          w + 11,
          w + 11.5,
          w + 12,
          w + 14,
        ]);
        // The downbeat stutter: on the first kick beat, the groove on.
        final db = latinBarKicks(
          LatinBar.downbeatStutter,
          base,
          0.1,
          kickBars: n / 16,
        );
        expect(steps(db.pos), [0, 1, 2, 3, for (var x = 4.0; x < n; x += 4) x]);
      }
    });
  });

  group('in a plan', () {
    final o = latinStyle();
    final plans = {for (var t = 0; t <= 3; t++) t: planFor(_song, o, take: t)};

    test('the song plays at its own speed (the checks read its bars)', () {
      final tp = tempoPlanFor(_song.bpm, o);
      expect(tp.speed, 1.0);
      expect(tp.kickRatio, 1);
    });

    test('every 4th bar of a part is a chop bar, no kind twice in a row', () {
      for (final MapEntry(key: take, value: p) in plans.entries) {
        final parts = _partKinds(p, _song);
        expect(parts, isNotEmpty);
        var chops = 0;
        for (final kinds in parts) {
          LatinBar? last;
          for (var bar = 0; bar < kinds.length; bar++) {
            final why = 'take $take bar $bar of ${kinds.length}: $kinds';
            if (bar == kinds.length - 1) {
              // The drop's end, or the staccato chop before the last kick.
              expect(
                [LatinBar.plain, LatinBar.staccato],
                contains(kinds[bar]),
                reason: why,
              );
              continue;
            }
            if (bar % 4 != 3) {
              expect(kinds[bar].isChop, isFalse, reason: why);
              continue;
            }
            expect(kinds[bar].isChop, isTrue, reason: why);
            expect(kinds[bar], isNot(last), reason: why);
            last = kinds[bar];
            chops++;
          }
        }
        expect(chops, greaterThanOrEqualTo(4), reason: 'take $take');
        // The song ends on a staccato chop, then the last kick.
        expect(parts.last.last, LatinBar.staccato, reason: 'take $take');
        expect(p.endTime, isNotNull);
        expect(p.hits.last.t, closeTo(p.endTime!, 1e-6));
      }
    });

    test('kicks are gated, 50 ms apart, quiet in the kick-free spans', () {
      for (final MapEntry(key: take, value: p) in plans.entries) {
        _expectGated(p, 'take $take');
        expect(p.kickFree, isNotEmpty);
        // Every kick of the parts is gated; the builds keep ringing.
        for (final s in p.kickSections) {
          for (final h in _hitsIn(p, s.start, s.end)) {
            expect(h.gate, greaterThan(0), reason: 'take $take at ${h.t}');
          }
        }
        for (final b in p.builds) {
          for (final h in _hitsIn(p, b.start, b.end)) {
            expect(h.gate, 0, reason: 'take $take build at ${h.t}');
            // (The short Latin builds cap their kicks with a hard gate.)
            expect(h.gateFade, anyOf(kChokeFade, kHardGateFade));
          }
        }
      }
    });

    test('the kinds play as laid out: rolls full, pickups on 15, gates', () {
      final a = _song;
      final stepSec = a.beatSec / 4;
      final seen = <LatinBar>{};
      for (var t = 0; t <= 20; t++) {
        final p = t <= 3 ? plans[t]! : planFor(a, o, take: t);
        for (final b in p.latinBars) {
          final why = 'take $t ${b.kind.name} at ${b.start.toStringAsFixed(2)}';
          seen.add(b.kind);
          final hs = _hitsIn(p, b.start, b.end);
          final steps = [for (final h in hs) _step(p, a, h)];
          switch (b.kind) {
            case LatinBar.roll:
              final roll = [
                for (final h in hs)
                  if (_step(p, a, h) >= 12 - 1e-6) h,
              ];
              expect(roll.length, 4, reason: why);
              for (final h in roll) {
                expect(h.gain, closeTo(1.0, 1e-9), reason: why);
                // Gated 30 ms before the next hit.
                expect(h.maxLen, closeTo(stepSec - kGateLead, 1e-3));
              }
            case LatinBar.pickup || LatinBar.halfBar:
              expect(steps.last, closeTo(15, 1e-6), reason: why);
              // The kick before the hole stops before it.
              final before = hs[hs.length - 2];
              final hole = b.kind == LatinBar.pickup ? 12 : 8;
              expect(
                before.t + before.maxLen,
                lessThanOrEqualTo(
                  a.barStart(_barOf(a, b.start)) +
                      hole * stepSec -
                      kGateLead +
                      1e-6,
                ),
                reason: why,
              );
            case LatinBar.octavePickup:
              expect(steps.last, closeTo(15.5, 1e-6), reason: why);
              expect(hs.last.maxLen, lessThanOrEqualTo(0.050 + 1e-9));
              expect(hs.last.gateFade, lessThanOrEqualTo(kHardGateFade));
            case LatinBar.staccato:
              expect(
                steps,
                [0, 4, 8, 12].map((x) => closeTo(x, 1e-6)).toList(),
              );
              for (final h in hs) {
                expect(h.maxLen, closeTo(0.8 * stepSec, 1e-3), reason: why);
                expect(h.gateFade, kHardGateFade, reason: why);
              }
            case LatinBar.barRoll:
              expect(steps, [12, 13, 14].map((x) => closeTo(x, 1e-6)).toList());
              for (final h in hs) {
                expect(h.gain, closeTo(1.0, 1e-9), reason: why);
              }
              // Silence on step 15, before the downbeat.
              final last = hs.last;
              expect(
                last.t + last.maxLen,
                lessThanOrEqualTo(b.start + 15 * stepSec + 1e-6),
              );
            case LatinBar.ghosts:
              final ghosts = [
                for (final h in hs)
                  if (h.gain < 0.5) h,
              ];
              expect(ghosts.length, 4, reason: why);
              for (final h in ghosts) {
                expect(h.gain, closeTo(kGhostGain, 1e-9), reason: why);
              }
            case LatinBar.downbeatStutter:
              expect(
                steps.take(5).toList(),
                [0, 1, 2, 3, 4].map((x) => closeTo(x, 1e-6)).toList(),
              );
              for (final h in hs.take(4)) {
                expect(h.maxLen, closeTo(0.75 * stepSec, 1e-3), reason: why);
              }
            case LatinBar.stutter:
              expect(
                steps,
                [
                  0,
                  4,
                  8,
                  10,
                  10.5,
                  11,
                  11.5,
                  12,
                  14,
                ].map((x) => closeTo(x, 1e-6)).toList(),
              );
            case LatinBar.eighths:
              expect(
                steps,
                [0, 4, 8, 12, 14].map((x) => closeTo(x, 1e-6)).toList(),
              );
            case LatinBar.beat3Run:
              expect(
                steps,
                [
                  0,
                  4,
                  8,
                  9,
                  10,
                  11,
                  12,
                  14,
                ].map((x) => closeTo(x, 1e-6)).toList(),
              );
            case LatinBar.cut:
              // Beat 4 empty: the beat-3 kick stops before it.
              expect(steps, [0, 4, 8].map((x) => closeTo(x, 1e-6)).toList());
              expect(
                hs.last.t + hs.last.maxLen,
                lessThanOrEqualTo(b.start + 12 * stepSec - kGateLead + 1e-6),
                reason: why,
              );
            case LatinBar.swell:
              expect(
                steps,
                [
                  0,
                  4,
                  8,
                  12,
                  13.5,
                  14,
                  14.5,
                  15,
                  15.5,
                ].map((x) => closeTo(x, 1e-6)).toList(),
                reason: why,
              );
              // The swell: dark, from inside the kick, rising, not ducking,
              // gone 10 ms before the 1.
              final sw = hs.sublist(4);
              for (var i = 0; i < sw.length; i++) {
                expect(sw[i].skip, kSwellSkip, reason: why);
                expect(sw[i].lp, kSwellLp, reason: why);
                expect(sw[i].duck, 0, reason: why);
                if (i > 0) {
                  expect(sw[i].gain, greaterThan(sw[i - 1].gain), reason: why);
                }
              }
              expect(
                sw.last.t + sw.last.maxLen,
                lessThanOrEqualTo(b.start + 16 * stepSec - 0.010 + 1e-6),
                reason: why,
              );
            case LatinBar.plain:
              fail('$why: a plain bar is not listed');
            case LatinBar.call || LatinBar.callBack || LatinBar.halfStops:
              fail('$why: only Latin zaag in phrases has these');
          }
        }
      }
      expect(
        seen,
        LatinBar.values.toSet().difference({LatinBar.plain, ..._ofPhrases}),
      );
    });

    test('a staccato chop on a drifting beat: every kick rings 0.8 of its '
        'own 16th, right up to its hole', () {
      // The song's beats alternate 8 ms long and short (a live drummer).
      final s = _song;
      final beats = [
        for (var i = 0; i < s.beats.length; i++)
          s.beats[i] + (i.isOdd && i < s.beats.length - 1 ? 0.008 : 0.0),
      ];
      final a = Analysis(
        bpm: s.bpm,
        beats: beats,
        downbeat: s.downbeat,
        key: s.key,
        barDb: s.barDb,
        barRoots: s.barRoots,
        duration: s.duration,
      );
      var n = 0;
      for (var t = 0; t <= 6; t++) {
        final p = planFor(a, o, take: t);
        for (final b in p.latinBars) {
          if (b.kind != LatinBar.staccato) continue;
          for (final h in _hitsIn(p, b.start, b.end)) {
            // Its beat's length (it sits on the beat).
            final i = beats.indexWhere((x) => (x - h.t).abs() < 1e-6);
            expect(i, greaterThanOrEqualTo(0), reason: '${h.t}');
            final own = (beats[i + 1] - beats[i]) / 4;
            expect(
              h.maxLen,
              closeTo(0.8 * own, 1e-6),
              reason: 'take $t at ${h.t.toStringAsFixed(3)}',
            );
            n++;
          }
        }
        _expectGated(p, 'drift take $t');
      }
      expect(n, greaterThanOrEqualTo(8));
    });

    test('octave pickups never fold down: a fifth instead (up, else the one '
        'below), no thirds, always a jump', () {
      const kickPc = 5; // an F kick
      var octaves = 0, fifths = 0, fifthsBelow = 0;
      for (var t = 0; t <= 40; t++) {
        final p = planFor(_song, o, take: t);
        expectInKey(p, _song, 'take $t');
        for (final b in p.latinBars) {
          if (b.kind != LatinBar.octavePickup) continue;
          final bar = _hitsIn(p, b.start, b.end);
          final h = bar.last;
          final notePc = ((_song.key.root + h.step) % 12 + 12) % 12;
          // As played, the pickup is its rise over the bar's own note,
          // also where that note is on C1 (see liftFigure).
          double played(KickHit x) =>
              kickSemis(kickPc: kickPc, notePc: notePc, pitchShift: 0, h: x);
          expect(bar.first.rise, 0);
          expect(played(h) - played(bar.first), h.rise, reason: '$t played');
          // (The planner picks it in the tails' octave, D1..C#2: a C here
          // plays C1, the planner's C2.)
          final c1 = kickTuning(kickPc, notePc);
          final base = kickPc + c1 < 1.5 ? c1 + 12 : c1;
          final why = 'take $t at ${b.start.toStringAsFixed(2)} step ${h.step}';
          // (A fourth up only where the fifth is out of key: not in this
          // song's chords.)
          expect([12, 7, -5], contains(h.rise), reason: why);
          expect(
            kickTuningWithRise(kickPc, base, h.rise),
            base + h.rise,
            reason: '$why folds',
          );
          final tail = kickPc + base;
          if (tail + 12 <= 19) expect(h.rise, 12, reason: why);
          if (tail + 12 > 19 && tail + 7 <= 19) expect(h.rise, 7, reason: why);
          if (h.rise == 12) octaves++;
          if (h.rise == 7) fifths++;
          if (h.rise == -5) fifthsBelow++;
        }
        // Every other kick plays the bar's own note.
        for (final h in p.hits) {
          if (h.gate > 0 && h.rise != 0) {
            expect(
              p.latinBars.any(
                (b) =>
                    b.kind == LatinBar.octavePickup &&
                    (h.t - (b.end - _song.beatSec / 8)).abs() < 1e-6,
              ),
              isTrue,
              reason: 'take $t: a riff at ${h.t}',
            );
          }
        }
      }
      expect(octaves, greaterThan(0));
      expect(fifths, greaterThan(0));
      // The C#2 bars (no room for an octave or a fifth up).
      expect(fifthsBelow, greaterThan(0));
    });

    test('octave pickup over a chord whose fifth is out of key: a fourth, '
        'never the bar\'s own note', () {
      // C major, a B chord in every bar (its fifth F# is out of the key).
      final a = steadySong(
        110,
        _bars,
        key: const SongKey(0, false, 0.8),
        barRoots: List.filled(_bars.length, 11),
      );
      var n = 0;
      for (var t = 0; t <= 40; t++) {
        final p = planFor(a, o, take: t);
        for (final b in p.latinBars) {
          if (b.kind != LatinBar.octavePickup) continue;
          final h = _hitsIn(p, b.start, b.end).last;
          expect(h.rise, 5, reason: 'take $t at ${b.start}');
          n++;
        }
      }
      expect(n, greaterThan(0));
    });

    test('take 0 is fixed, the takes differ', () {
      expect(planKey(planFor(_song, o)), planKey(plans[0]!));
      final kinds = {
        for (final p in plans.values)
          p.latinBars.map((b) => '${b.start}:${b.kind.name}').join(' '),
      };
      expect(kinds.length, plans.length);
    });

    test('no stops or holes inside the parts, the drop ends stay', () {
      var dropEnds = 0, gaps = 0;
      for (final pauses in [Pauses.some, Pauses.lots, Pauses.chops]) {
        for (final rnd in [Randomize.off, Randomize.lots]) {
          for (var t = 0; t <= 4; t++) {
            final x = latinStyle(randomize: rnd)..pauses = pauses;
            final p = planFor(_song, x, take: t);
            final why = '${pauses.name} ${rnd.name} take $t';
            for (var si = 0; si < p.kickSections.length; si++) {
              final s = p.kickSections[si];
              // The Latin group's bass-cut drop end: one short kick, then
              // the kicks out to the end of the bar.
              final bassCutEnd = p.script.part(si).end == DropEnd.bassCut;
              for (final q in p.pauses) {
                if (q.start <= s.start + 1e-6 || q.start >= s.end - 1e-6) {
                  continue;
                }
                // Only the drop's end (the last beat or two of the part).
                expect(q.end, closeTo(s.end, 1e-3), reason: why);
                expect(
                  s.end - q.start,
                  lessThan((bassCutEnd ? 4 : 2.2) * _song.beatSec),
                  reason: why,
                );
                dropEnds++;
              }
            }
            // The gap before a drop, as in every style, or the Latin group's
            // short bass-cut build running straight into it.
            gaps += [
              for (final d in p.dropTimes)
                for (final q in p.pauses)
                  if (q.end <= d + 1e-3 && q.end > d - 2 * _song.beatSec) q,
            ].length;
            gaps += p.throughDrops.length;
            _expectGated(p, why);
          }
        }
      }
      expect(dropEnds, greaterThan(0));
      expect(gaps, greaterThan(0));
    });

    test('the result card says so', () {
      final p = plans[1]!;
      final notes = planNotes(p, _song, o);
      final chops = p.latinBars.where((b) => b.kind.isChop).length;
      expect(notes, contains('Kicks: latin chops, $chops chop bars'));
    });
  });

  group('kick ratios', () {
    final o = latinStyle();
    for (final (k, grid) in [(2.0, 32), (1.5, 24)]) {
      test('x$k: on the kick grid, 50 ms apart, chops every 4th bar', () {
        var rolls = 0, chops = 0;
        for (var t = 0; t <= 6; t++) {
          final p = planKicks(_song, k, o, take: t);
          final why = 'x$k take $t';
          _expectGated(p, why);
          final parts = _partKinds(p, _song);
          for (final kinds in parts) {
            for (var bar = 3; bar < kinds.length - 1; bar += 4) {
              expect(kinds[bar].isChop, isTrue, reason: '$why bar $bar');
            }
          }
          for (final s in p.kickSections) {
            for (final h in _hitsIn(p, s.start, s.end)) {
              // On the program's grid, in halves (its 32nds).
              final g = _step(p, _song, h) / 16 * grid * 2;
              expect(
                (g - g.round()).abs(),
                lessThan(1e-6),
                reason: '$why at ${h.t}',
              );
            }
          }
          // The kick's own 16ths, as at x1: a roll runs in them into the
          // next downbeat, a staccato chop rings 0.8 of one.
          final kick16 = _song.beatSec * 4 / grid;
          for (final b in p.latinBars) {
            final hs = _hitsIn(p, b.start, b.end);
            final at = '$why ${b.kind.name} at ${b.start.toStringAsFixed(2)}';
            switch (b.kind) {
              case LatinBar.roll:
                final roll = hs.sublist(hs.length - 4);
                for (var i = 0; i < 4; i++) {
                  expect(
                    roll[i].t,
                    closeTo(b.end - (4 - i) * kick16, 1e-6),
                    reason: at,
                  );
                  expect(roll[i].gain, closeTo(1, 1e-9), reason: at);
                }
                rolls++;
              case LatinBar.staccato:
                final chop = hs.sublist(hs.length - 4);
                for (var i = 0; i < 4; i++) {
                  expect(
                    chop[i].t,
                    closeTo(b.end - (16 - 4 * i) * kick16, 1e-6),
                    reason: at,
                  );
                  expect(chop[i].maxLen, closeTo(0.8 * kick16, 1e-6));
                }
                // The groove plays on before the chopped kick bar.
                expect(hs.first.t, closeTo(b.start, 1e-6), reason: at);
                chops++;
              default:
            }
          }
        }
        expect(rolls, greaterThan(0));
        expect(chops, greaterThan(0));
      });
    }

    test('a rolling line keeps its legato 16ths, the program chops it', () {
      // Rolling 16ths (terror) with the program: the line's own 16ths ring
      // right up to the next one (gated 30 ms early, the bass line would
      // stutter), the program's kicks gate as everywhere, and nothing
      // rings into a kick-free span.
      final x = before44(preset('Terror'))..fills = Fills.phrase;
      expect(x.pattern, KickPattern.roll);
      var legato = 0, own = 0;
      for (var t = 0; t <= 3; t++) {
        final p = planKicks(_song, 1, x, take: t);
        _expectGated(p, 'take $t');
        expect(p.latinBars, isNotEmpty);
        for (var i = 0; i + 1 < p.hits.length; i++) {
          final h = p.hits[i];
          if (h.gate <= 0) continue;
          final inBar = p.latinBars.any(
            (b) => h.t >= b.start - 1e-6 && h.t < b.end - 1e-6,
          );
          if (h.gateFade == kChokeFade) {
            final room = p.hits[i + 1].t - h.t;
            final cut = p.kickFree.any(
              (s) => s.start > h.t && s.start < p.hits[i + 1].t,
            );
            final stop = p.pauses.any(
              (s) => s.cutKicks && s.start > h.t && s.start < h.t + room,
            );
            if (!cut && !stop) {
              expect(h.maxLen, closeTo(room, 1e-9), reason: 'take $t');
              legato++;
            }
          } else {
            expect(inBar, isTrue, reason: 'take $t at ${h.t}');
            own++;
          }
        }
      }
      expect(legato, greaterThan(100));
      expect(own, greaterThan(10));
    });

    test('a fast kick tempo leaves out what does not fit', () {
      // 32nds at 200 BPM kicks are 37.5 ms: never played.
      final fast = steadySong(200, List.filled(48, -10.0));
      final x = latinStyle()..setKickTempo(200);
      for (var t = 0; t <= 6; t++) {
        _expectGated(planKicks(fast, 1, x, take: t), 'take $t');
      }
    });
  });

  group('any style', () {
    test('every preset with the program: in key, no rubs, no doubled kick', () {
      for (final s in goldenSongs.entries) {
        for (final pr in zaagPresets) {
          for (var t = 0; t <= 1; t++) {
            final x = preset(pr.name)..fills = Fills.phrase;
            final why = '${s.key} ${pr.name} take $t';
            // On the song as it is (as the golden plans are made), so the
            // key and chord checks read the plan's own bars.
            final p = planKicks(
              s.value,
              tempoPlanFor(s.value.bpm, x).kickRatio,
              x,
              mix: x.switchUp ? switchUpStyles(x, t) : const [],
              take: t,
            );
            expectInKey(p, s.value, why);
            expectNoRub(p, s.value, why);
            _expectGated(p, why, legato: x.phrasesIn(x));
            for (var i = 1; i < p.hits.length; i++) {
              expect(
                p.hits[i].t - p.hits[i - 1].t,
                greaterThan(1e-6),
                reason: why,
              );
            }
          }
        }
      }
    });

    test('no other style plays any of it', () {
      for (final s in goldenSongs.entries) {
        for (final pr in zaagPresets) {
          // (The style made for it plays it.)
          if (arrangeStyle(pr.name) == 'Latin zaag') continue;
          final p = planFor(s.value, before44(preset(pr.name)), take: 1);
          expect(p.latinBars, isEmpty);
          expect(p.kickFree, isEmpty);
          for (final h in p.hits) {
            expect(h.gate, 0);
            // (A kick that holds for beats ends softer.)
            if (h.hold == null && pr.name != 'Long zaag') {
              // (The tekk beat has a cut of its own.)
              expect(
                h.gateFade,
                isTekkStyle(pr.name)
                    ? lessThanOrEqualTo(kTekkStopFade)
                    : kChokeFade,
              );
            }
          }
        }
      }
    });

    test('one drop switched to it in the editor plays it alone', () {
      final g = goldenSongs['G']!;
      final o = preset('Uptempo');
      final base = planFor(g, o, take: 1);
      final drop = [
        for (final part in partsOf(base.blockOn))
          if (part.kicks) part,
      ][1];
      final p = planFor(
        g,
        o,
        take: 1,
        edits: ZaagEdits(
          input: 'song',
          blocks: base.blockOn.length,
          parts: {
            for (var b = drop.from; b < drop.to; b++)
              b: const BlockEdit(fills: Fills.phrase),
          },
        ),
      );
      final s = p.kickSections[1];
      expect(p.latinBars, isNotEmpty);
      for (final b in p.latinBars) {
        expect(b.start, greaterThanOrEqualTo(s.start - 1e-6));
        expect(b.end, lessThanOrEqualTo(s.end + 1e-6));
      }
      // The other drops play as before.
      final s0 = p.kickSections[0];
      expect(
        [for (final h in _hitsIn(p, s0.start, s0.end)) '${h.t}:${h.maxLen}'],
        [for (final h in _hitsIn(base, s0.start, s0.end)) '${h.t}:${h.maxLen}'],
      );
      _expectGated(p, 'edited');
      final notes = planNotes(p, g, o);
      expect(notes.any((n) => n.contains('latin chops')), isTrue);
    });
  });

  test('the render fades a gated kick out over its own fade', () {
    // Two renders of the same kicks, one with the old 4 ms choke and one
    // with the program's 15 ms: they differ only in the last 15 ms of each
    // kick.
    const sr = 16000;
    const beat = 0.5;
    final n = (8.0 * sr).round();
    Float32List song() {
      final x = Float32List(n * 2);
      final rnd = math.Random(3);
      for (var i = 0; i < n; i++) {
        x[2 * i] = x[2 * i + 1] = 0.05 * (rnd.nextDouble() * 2 - 1);
      }
      return x;
    }

    final kick = Float32List((0.6 * sr).round() * 2);
    for (var i = 0; i < kick.length ~/ 2; i++) {
      kick[2 * i] = kick[2 * i + 1] = math.sin(2 * math.pi * 50 * i / sr);
    }
    ZaagPlan plan(double fade) => ZaagPlan(
      [
        for (var b = 2; b < 14; b++)
          KickHit(b * beat, 1, 0.4, 0, gate: 0.4, gateFade: fade),
      ],
      const [Section(1, 7.5)],
      const [],
      beat,
      barSec: 4 * beat,
    );
    final o = latinStyle();
    final a = song(), b = song();
    renderZaag(a, sr, plan(kChokeFade), (_) => kick, o, adaptiveMix: false);
    renderZaag(b, sr, plan(kEarlyGateFade), (_) => kick, o, adaptiveMix: false);
    double maxDiff(double from, double to) {
      var m = 0.0;
      for (var hit = 2; hit < 14; hit++) {
        final t0 = hit * beat;
        for (
          var i = ((t0 + from) * sr).round();
          i < ((t0 + to) * sr).round();
          i++
        ) {
          m = math.max(m, (a[2 * i] - b[2 * i]).abs());
        }
      }
      return m;
    }

    final body = maxDiff(0.05, 0.38);
    final tail = maxDiff(0.388, 0.396);
    expect(tail, greaterThan(body * 4 + 1e-4), reason: 'body $body tail $tail');
  });

  test('the song\'s bass plays on in the holes longer than a beat', () {
    // A 60 Hz bass under kicks on every beat but for a hole of 3 beats
    // (beats 8-10) and one of half a beat: the long hole gets the song's
    // bass back (the high-pass under the kicks out), the short one and
    // everything else play as before.
    const sr = 16000;
    const beat = 0.5;
    final n = (10.0 * sr).round();
    Float32List song() {
      final x = Float32List(n * 2);
      for (var i = 0; i < n; i++) {
        x[2 * i] = x[2 * i + 1] = 0.3 * math.sin(2 * math.pi * 60 * i / sr);
      }
      return x;
    }

    final kick = Float32List((0.3 * sr).round() * 2);
    for (var i = 0; i < kick.length ~/ 2; i++) {
      kick[2 * i] = kick[2 * i + 1] =
          math.exp(-i / sr * 12) * math.sin(2 * math.pi * 50 * i / sr);
    }
    const long = Section(4.0, 5.5), short = Section(6.0, 6.25);
    ZaagPlan plan(List<Section> free) => ZaagPlan(
      [
        for (var b = 2; b < 18; b++)
          if (b < 8 || b > 10) KickHit(b * beat, 1, 0.4, 0, gate: 0.3),
      ],
      const [Section(1, 9.5)],
      const [],
      beat,
      barSec: 4 * beat,
      kickFree: free,
    );
    final o = latinStyle();
    final a = song(), b = song();
    renderZaag(
      a,
      sr,
      plan(const [long, short]),
      (_) => kick,
      o,
      adaptiveMix: false,
    );
    renderZaag(b, sr, plan(const []), (_) => kick, o, adaptiveMix: false);
    double rms(Float32List x, double t0, double t1) {
      var s = 0.0;
      final i0 = (t0 * sr).round(), i1 = (t1 * sr).round();
      for (var i = i0; i < i1; i++) {
        s += x[2 * i] * x[2 * i];
      }
      return 10 * math.log(s / (i1 - i0) + 1e-20) / math.ln10;
    }

    // The master level follows the whole edit: compare against the part
    // before the hole.
    final offset = rms(a, 1.2, 3.9) - rms(b, 1.2, 3.9);
    expect(offset.abs(), lessThan(1));
    double gain(double t0, double t1) => rms(a, t0, t1) - rms(b, t0, t1);
    // The long hole: the bass back, 6 dB and more over the high-passed.
    expect(gain(long.start + 0.05, long.end - 0.05), greaterThan(offset + 6));
    // The short one and the rest as before.
    expect(gain(short.start, short.end), closeTo(offset, 0.5));
    expect(gain(long.end + 0.2, 9.4), closeTo(offset, 0.5));
  });

  test('the option and the editor\'s per-drop fills round-trip as JSON', () {
    // Saved by name ('phrase'), appended last (the editor combos use the
    // index), and an unknown name reads as the default.
    expect(Fills.phrase.index, Fills.values.length - 1);
    final o = latinStyle();
    final back = ZaagOptions.fromJson(
      jsonDecode(jsonEncode(o.toJson())) as Map,
    );
    expect(back.fills, Fills.phrase);
    expect(back.toJson(), o.toJson());
    final e = BlockEdit.fromJson(
      jsonDecode(jsonEncode(const BlockEdit(fills: Fills.phrase).toJson()))
          as Map,
    );
    expect(e.fills, Fills.phrase);
    expect(
      ZaagOptions.fromJson({
        ...o.toJson(),
        'fills': 'chopsFromTheFuture',
      }).fills,
      ZaagOptions().fills,
    );
  });
}
