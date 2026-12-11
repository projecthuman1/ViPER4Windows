// Fills that don't repeat, and riffs whose answer differs from the call.
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_golden_test.dart' show goldenSongs, goldenPlan;
import 'zaag_plan_checks.dart';

/// The planner's dice, for driving [fillPlan] in tests.
int Function(int) dice(int seed) {
  var s = seed & 0x7fffffff;
  return (n) {
    s = (s * 1103515245 + 12345) & 0x7fffffff;
    return (s >> 8) % n;
  };
}

List<KickHit> inBar(ZaagPlan p, Analysis a, int bar) => [
  for (final h in p.hits)
    if (h.t >= a.barStart(bar) - 1e-6 && h.t < a.barStart(bar + 1) - 1e-6) h,
];

void main() {
  group('fill plan', () {
    const sets = [
      ([0, 1, 7, 8, 10], {7, 8}), // rolling
      ([0, 1, 2, 3], {2}), // subtle
      ([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10], {2, 6, 7, 8}),
    ];
    test('no repeats, one breath at most, a big fill to end on', () {
      for (final (kinds, heavy) in sets) {
        for (var seed = 0; seed < 1000; seed++) {
          final count = seed % 9;
          final plan = fillPlan(count, kinds, heavy, dice(seed * 7919 + 1));
          final why = '$kinds seed $seed: $plan';
          expect(plan.length, count, reason: why);
          expect(plan.every(kinds.contains), isTrue, reason: why);
          for (var i = 1; i < plan.length; i++) {
            expect(plan[i], isNot(plan[i - 1]), reason: why);
          }
          expect(
            plan.where((k) => k == 7).length,
            lessThanOrEqualTo(1),
            reason: why,
          );
          if (count >= 2) {
            expect(heavy.contains(plan.last), isTrue, reason: why);
          }
        }
      }
    });

    test('every kind still shows up', () {
      for (final (kinds, heavy) in sets) {
        final seen = <int>{};
        for (var seed = 0; seed < 300; seed++) {
          seen.addAll(fillPlan(4, kinds, heavy, dice(seed)));
        }
        expect(seen, kinds.toSet());
      }
    });

    test('a single kind or none still plans', () {
      expect(fillPlan(3, const [5], const {}, dice(1)), [5, 5, 5]);
      expect(fillPlan(3, const [], const {}, dice(1)), isEmpty);
      expect(fillPlan(0, const [0, 1], const {1}, dice(1)), isEmpty);
    });
  });

  // A plain part over a steady E minor song: one kick part, no builds or
  // stops, so bars 1 and 3 play riff A and riff B.
  final a = steadySong(160, List.filled(64, -12.0));
  final plain = ZaagOptions(
    targetBpm: 160,
    fills: Fills.off,
    builds: false,
    structure: Structure.off,
    pauses: Pauses.off,
    variation: Variation.lively,
  );

  test('lively: riff B always answers riff A with something else', () {
    for (var take = 0; take <= 20; take++) {
      final p = planKicks(a, 1, plain, take: take);
      final call = [for (final h in inBar(p, a, 1)) h.rise];
      final answer = [for (final h in inBar(p, a, 3)) h.rise];
      expect(call.length, 4);
      expect(answer.length, 4);
      expect(call, isNot(answer), reason: 'take $take');
    }
  });

  test('rolling: pair B differs from A, pair C from B', () {
    final o = copyOf(plain)..pattern = KickPattern.roll;
    for (var take = 0; take <= 20; take++) {
      final p = planKicks(a, 1, o, take: take);
      String pair(int bar) {
        final h = inBar(p, a, bar);
        return '${h[0].rise},${h[2].rise}';
      }

      expect(pair(2), isNot(pair(1)), reason: 'take $take: B vs A');
      expect(pair(3), isNot(pair(2)), reason: 'take $take: C vs B');
    }
  });

  test('in a plan: phrase ends never repeat a fill back to back', () {
    // Fills lots on a long part: the phrase-end bars of one part never
    // play the same thing twice in a row (compared as kick rhythms and
    // notes, relative to the bar).
    final o = copyOf(plain)..fills = Fills.lots;
    for (var take = 0; take <= 10; take++) {
      final p = planKicks(a, 1, o, take: take);
      String shape(int bar) => [
        for (final h in inBar(p, a, bar))
          '${((h.t - a.barStart(bar)) / a.beatSec).toStringAsFixed(3)}:'
              '${h.rise}:${h.gain.toStringAsFixed(2)}',
      ].join(' ');
      var repeats = 0;
      for (var bar = 7; bar + 4 < 63; bar += 4) {
        // Same riff notes can make two different fills look alike only
        // when both are plain; count exact repeats.
        if (shape(bar) == shape(bar + 4)) repeats++;
      }
      expect(repeats, lessThanOrEqualTo(1), reason: 'take $take');
    }
  });

  test('notes stay in key and builds don\'t rub, in every style', () {
    for (final s in goldenSongs.entries) {
      for (final preset in zaagPresets) {
        for (var t = 0; t <= 3; t++) {
          final p = goldenPlan(s.value, preset, t);
          expectInKey(p, s.value, '${s.key} ${preset.name} take $t');
          expectNoRub(p, s.value, '${s.key} ${preset.name} take $t');
        }
      }
    }
  });

  test('a push fill never doubles the next bar\'s first kick', () {
    for (final s in goldenSongs.entries) {
      for (final preset in zaagPresets) {
        for (var t = 0; t <= 3; t++) {
          final p = goldenPlan(s.value, preset, t);
          for (var i = 1; i < p.hits.length; i++) {
            expect(
              p.hits[i].t - p.hits[i - 1].t,
              greaterThan(1e-6),
              reason: '${s.key} ${preset.name} take $t at ${p.hits[i].t}',
            );
          }
        }
      }
    }
  });
}
