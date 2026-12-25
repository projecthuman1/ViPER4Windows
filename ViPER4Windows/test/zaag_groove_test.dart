// Grooves: kicks off the 1:1 grid that stay locked to the song. Every
// groove keeps the plain bars that hold a part together (a phrase's first
// bar, phrase ends, stops, the part's last bar), so drops, stops, builds
// and fills line up as on the beat.
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

import 'zaag_golden_test.dart' show goldenSongs;
import 'zaag_plan_checks.dart';

/// A style for [p]: Uptempo's, Raw uptempo's (gallop) or Terror's (roll),
/// with lively variation (Wild's push would stack on the groove).
ZaagOptions styleFor(KickPattern p, Groove g, {Fills? fills}) {
  final o = before44(
    preset(switch (p) {
      KickPattern.roll => 'Terror',
      KickPattern.gallop => 'Raw uptempo',
      _ => 'Uptempo',
    }),
  );
  o
    ..pattern = p
    ..groove = g
    ..variation = Variation.lively;
  if (fills != null) o.fills = fills;
  return o;
}

const patterns = [KickPattern.straight, KickPattern.gallop, KickPattern.roll];

String hitKey(KickHit h) =>
    '${h.t.toStringAsFixed(5)}|${h.gain.toStringAsFixed(4)}|${h.rise}|'
    '${h.step}|${h.skip}|${h.duck.toStringAsFixed(4)}|${h.lp}|${h.hp}|'
    '${h.bank}';

/// Song bars of every kick section: (section, bar in the part, its start).
Iterable<(Section, int, double)> partBars(ZaagPlan p, Analysis a) sync* {
  for (final s in p.kickSections) {
    final b0 = (s.start / (4 * a.beatSec)).round();
    for (var b = b0; b < a.bars && a.barStart(b) < s.end - 1e-6; b++) {
      yield (s, b - b0, a.barStart(b));
    }
  }
}

List<String> barHits(ZaagPlan p, Analysis a, double from) => [
  for (final h in p.hits)
    if (h.t >= from - 1e-6 && h.t < from + 4 * a.beatSec - 1e-6) hitKey(h),
];

void main() {
  for (final song in goldenSongs.entries) {
    final a = song.value;
    for (final pat in patterns) {
      for (final k in [1, 2]) {
        final name = '${song.key} ${pat.name} x$k';
        final kb = a.beatSec / k;

        test('$name: every song bar opens on a kick', () {
          for (final g in Groove.values) {
            for (var take = 0; take <= 3; take++) {
              final plan = planKicks(a, k, styleFor(pat, g), take: take);
              for (final (s, bar, t) in partBars(plan, a)) {
                if (t >= s.end - kb * 0.5) continue;
                if (plan.endTime != null && t >= plan.endTime! - 0.01) {
                  continue;
                }
                if (plan.pauses.any(
                  (p) => t >= p.start - 0.002 && t < p.end - 0.002,
                )) {
                  continue;
                }
                // 3 over 4 starts its second bar off the 1 (one kick bar
                // per song bar).
                if (g == Groove.threeOverFour && k == 1 && bar % 4 == 2) {
                  continue;
                }
                expect(
                  plan.hits.any((h) => (h.t - t).abs() < 1e-3),
                  isTrue,
                  reason: '${g.name} take $take bar $bar',
                );
              }
            }
          }
        });

        test('$name: kicks on the kick 16th grid, whole kicks an 8th '
            'apart', () {
          for (final g in Groove.values) {
            for (var take = 0; take <= 3; take++) {
              final plan = planKicks(
                a,
                k,
                styleFor(pat, g, fills: Fills.off),
                take: take,
              );
              for (final s in plan.kickSections) {
                final inside = [
                  for (final h in plan.hits)
                    if (h.t >= s.start - 1e-6 && h.t < s.end) h,
                ];
                for (final h in inside) {
                  expect(
                    onKickGrid(h.t, s.start, kb),
                    isTrue,
                    reason: '${g.name} take $take at ${h.t}',
                  );
                }
                final whole = [
                  for (final h in inside)
                    if (h.skip == 0) h.t,
                ];
                for (var i = 1; i < whole.length; i++) {
                  expect(
                    whole[i] - whole[i - 1],
                    greaterThanOrEqualTo(kb / 2 - 1e-6),
                    reason: '${g.name} take $take at ${whole[i]}',
                  );
                }
              }
            }
          }
        });

        test('$name: plain bars stay as on the beat; the rest moves', () {
          for (final g in Groove.values) {
            if (g == Groove.onBeat) continue;
            var moved = 0, free = 0;
            for (var take = 0; take <= 3; take++) {
              final o = styleFor(pat, g);
              final plan = planKicks(a, k, o, take: take);
              final plain = planKicks(
                a,
                k,
                copyOf(o)..groove = Groove.onBeat,
                take: take,
              );
              final phraseLen = o.fills == Fills.lots ? 4 : 8;
              for (final (s, bar, t) in partBars(plan, a)) {
                final lastBar = t + 4 * a.beatSec >= s.end - kb * 0.5;
                final got = barHits(plan, a, t), was = barHits(plain, a, t);
                if (bar % phraseLen == 0 ||
                    bar % phraseLen == phraseLen - 1 ||
                    lastBar) {
                  expect(got, was, reason: '${g.name} take $take bar $bar');
                } else {
                  free++;
                  if (got.join() != was.join()) moved++;
                }
              }
            }
            expect(free, greaterThan(0));
            expect(
              moved / free,
              greaterThanOrEqualTo(0.25),
              reason: '${g.name}: $moved of $free bars moved',
            );
          }
        });

        test('$name: notes in key, builds don\'t rub', () {
          for (final g in Groove.values) {
            for (var take = 0; take <= 3; take++) {
              final plan = planKicks(a, k, styleFor(pat, g), take: take);
              expectInKey(plan, a, '${g.name} take $take');
              expectNoRub(plan, a, '${g.name} take $take');
            }
          }
        });
      }
    }
  }

  test('rolling: every 16th still sounds; the cell picks the whole kicks', () {
    final a = goldenSongs['E']!;
    for (final k in [1, 2]) {
      for (final g in Groove.values) {
        final o = styleFor(KickPattern.roll, g, fills: Fills.off);
        final plan = planKicks(a, k, o, take: 2);
        final plain = planKicks(
          a,
          k,
          copyOf(o)..groove = Groove.onBeat,
          take: 2,
        );
        expect(
          [for (final h in plan.hits) h.t.toStringAsFixed(6)],
          [for (final h in plain.hits) h.t.toStringAsFixed(6)],
          reason: '${g.name} x$k',
        );
        for (final h in plan.hits) {
          if (h.skip > 0) {
            expect(h.skip, closeTo(0.08, 1e-9));
            expect(h.duck, 0);
          }
        }
        if (g != Groove.onBeat) {
          // Some whole kicks moved off the beat.
          final moved = [
            for (var i = 0; i < plan.hits.length; i++)
              if (plan.hits[i].skip != plain.hits[i].skip) i,
          ];
          expect(moved, isNotEmpty, reason: '${g.name} x$k');
        }
      }
    }
  });

  test('broken: a new cell every phrase, never the same twice in a row', () {
    List<int> whole(int phrase, int start) => [
      for (var kb = 1; kb <= 2; kb++)
        ...?grooveCell(
          Groove.broken,
          KickPattern.straight,
          bar: kb,
          kickBar: kb,
          m: 1,
          anchor: false,
          phrase: phrase,
          start: start,
        )?.map((s) => s + 16 * (kb - 1)),
    ];
    for (var start = 0; start < 5; start++) {
      for (var p = 0; p < 12; p++) {
        expect(whole(p, start), isNot(whole(p + 1, start)));
      }
    }
  });

  test('cells: only on patterns that play the beats, never on anchors', () {
    for (final g in Groove.values) {
      for (final p in KickPattern.values) {
        for (final anchor in [false, true]) {
          final c = grooveCell(
            g,
            p,
            bar: 1,
            kickBar: 1,
            m: 1,
            anchor: anchor,
            phrase: 0,
            start: 0,
          );
          final applies =
              g != Groove.onBeat &&
              !anchor &&
              [
                KickPattern.straight,
                KickPattern.gallop,
                KickPattern.roll,
              ].contains(p);
          expect(c != null, applies, reason: '${g.name} ${p.name} $anchor');
          if (c != null) {
            expect(c.first, 0, reason: 'starts on the 1');
            expect(c.every((s) => s >= 0 && s < 16), isTrue);
          }
        }
      }
    }
  });

  test('the kick bar formula plays every pattern as before', () {
    // The old per-bar groove, frozen.
    // (A groove of four bars plays the next one of them in every kick bar.)
    List<double> old(KickPattern p, int k, int bar) => [
      for (var j = 0; j < k; j++)
        for (final s in p.cells?[(bar * k + j) % 4] ?? p.sixteenths)
          (j + s / 16) / k,
    ];
    for (final p in KickPattern.values) {
      for (final k in [1, 2]) {
        for (var bar = 0; bar < 5; bar++) {
          expect(
            kickPositions(p, bar, 4 * k),
            old(p, k, bar),
            reason: '$p x$k',
          );
        }
      }
    }
  });

  test('a song without a clear groove reading still plans (no NaN)', () {
    final a = steadySong(150, List.filled(64, -12.0));
    for (final g in Groove.values) {
      final plan = planKicks(a, 1, styleFor(KickPattern.straight, g));
      expect(plan.hits.every((h) => h.t.isFinite && h.gain.isFinite), isTrue);
    }
  });
}
