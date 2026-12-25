// The editor's per-part changes as the planner plays them: a part's own
// style, kick level, the build into it and "new idea" dice. Each change
// stays inside its part.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_golden_test.dart' show goldenSongs;
import 'zaag_plan_checks.dart';

String hitKey(KickHit h) =>
    '${h.t.toStringAsFixed(5)}|${h.gain.toStringAsFixed(4)}|'
    '${h.maxLen.toStringAsFixed(4)}|${h.duck}|${h.bank}|${h.step}|'
    '${h.rise}|${h.hp.toStringAsFixed(2)}|${h.lp.toStringAsFixed(2)}|'
    '${h.skip}|${h.shift}';

List<String> keysIn(ZaagPlan p, double from, double to) => [
  for (final h in p.hits)
    if (h.t >= from - 1e-6 && h.t < to - 1e-6) hitKey(h),
];

String sectionsKey(ZaagPlan p) =>
    [for (final s in p.kickSections) '${s.start}-${s.end}'].join(' ');

String pausesKey(ZaagPlan p) => [
  for (final s in p.pauses) '${s.start}-${s.end}:${s.cutKicks}${s.cutMusic}',
].join(' ');

/// The kick parts (block ranges) of [p].
List<Part> drops(ZaagPlan p) => [
  for (final part in partsOf(p.blockOn))
    if (part.kicks) part,
];

/// Edits that set [be] on every block of kick part [drop] of [p].
ZaagEdits editDrop(ZaagPlan p, int drop, BlockEdit be) {
  final part = drops(p)[drop];
  return ZaagEdits(
    input: 'song',
    blocks: p.blockOn.length,
    parts: {for (var b = part.from; b < part.to; b++) b: be},
  );
}

/// Where kick part [i] starts, and where its build (if any) starts.
double partStart(ZaagPlan p, int i) => p.kickSections[i].start;
double leadIn(ZaagPlan p, int i) {
  final s = p.kickSections[i].start;
  for (final b in p.builds) {
    if ((b.end - s).abs() < 1e-6) return b.start;
  }
  return s;
}

ZaagPlan plan(
  Analysis a,
  ZaagOptions o, {
  ZaagEdits? edits,
  int take = 1,
  num? k,
}) => planKicks(
  a,
  k ?? tempoPlanFor(a.bpm, o).kickRatio,
  o,
  edits: edits,
  take: take,
  styleLib: presetLibrary(),
);

void main() {
  final g = goldenSongs['G']!;
  final e = goldenSongs['E']!;

  test('empty edits plan exactly as no edits, in every style', () {
    for (final a in [g, e]) {
      for (final p in zaagPresets) {
        final o = ZaagOptions();
        p.apply(o);
        if (o.switchUp) continue;
        final none = plan(a, o);
        final empty = plan(
          a,
          o,
          edits: ZaagEdits.empty('song', none.blockOn.length),
        );
        expect(
          [for (final h in empty.hits) hitKey(h)],
          [for (final h in none.hits) hitKey(h)],
          reason: p.name,
        );
        expect(pausesKey(empty), pausesKey(none), reason: p.name);
      }
    }
  });

  group('a part\'s own style', () {
    final o = preset('Uptempo');
    final base = plan(g, o);

    test('the song has drops to work with', () {
      expect(drops(base).length, greaterThanOrEqualTo(3));
      expect(base.buildKinds.length, base.kickSections.length);
    });

    test('Terror on drop 2 rolls there; the other drops stay', () {
      // (Before the flavors, whose rhythms are their own.)
      final o = before44(preset('Uptempo')), base = plan(g, o);
      final p = plan(
        g,
        o,
        edits: editDrop(base, 1, const BlockEdit(style: 'Terror')),
      );
      final s1 = p.kickSections[1];
      final rolled = [
        for (final h in p.hits)
          if (h.t >= s1.start && h.t < s1.end && h.skip > 0) h,
      ];
      expect(rolled, isNotEmpty, reason: 'rolling 16ths in drop 2');
      expect(rolled.every((h) => h.skip == 0.08 && h.duck == 0), isTrue);
      // Drop 1 (with its build) and drop 3 (with its build) are untouched.
      expect(keysIn(p, 0, leadIn(p, 1)), keysIn(base, 0, leadIn(base, 1)));
      expect(
        keysIn(p, leadIn(p, 2), p.kickSections[2].end),
        keysIn(base, leadIn(base, 2), base.kickSections[2].end),
      );
      expect(sectionsKey(p), sectionsKey(base));
      expect(pausesKey(p), pausesKey(base));
    });

    test('the song\'s own style keeps its kick ratio', () {
      // Uptempo at 128 BPM by its kick tempo alone would play two kicks a
      // beat; picked as the part's style it keeps the plan's one.
      final one = plan(g, o, k: 1);
      final same = plan(
        g,
        o,
        k: 1,
        edits: editDrop(one, 1, const BlockEdit(style: 'Uptempo')),
      );
      expect(
        [for (final h in same.hits) hitKey(h)],
        [for (final h in one.hits) hitKey(h)],
      );
    });

    test('pattern, fills and groove on one part', () {
      final p = plan(
        g,
        o,
        edits: editDrop(
          base,
          0,
          const BlockEdit(pattern: KickPattern.halfTime, fills: Fills.off),
        ),
      );
      final s0 = p.kickSections[0];
      final b0 = base.kickSections[0];
      expect(
        keysIn(p, s0.start, s0.end).length,
        lessThan(keysIn(base, b0.start, b0.end).length * 0.7),
        reason: 'half-time plays fewer kicks',
      );
      expect(
        keysIn(p, leadIn(p, 1), p.kickSections[1].end),
        keysIn(base, leadIn(base, 1), base.kickSections[1].end),
      );
    });
  });

  test('kick level +6 dB on drop 1: the hits stay, the part gets a span', () {
    final o = preset('Uptempo');
    final base = plan(g, o);
    expect(base.partKickDb, isEmpty);
    final p = plan(g, o, edits: editDrop(base, 0, const BlockEdit(kickDb: 6)));
    // The level is not in the hits (the mix would measure it and undo it
    // over every part), but on the part's span of the kick track.
    expect(
      [for (final h in p.hits) hitKey(h)],
      [for (final h in base.hits) hitKey(h)],
    );
    expect(p.partKickDb.length, 1);
    final s = p.partKickDb.single;
    expect(s.db, 6);
    // From the part's first kick (its build) to the next part's first.
    final first = base.hits.firstWhere((h) => h.t >= leadIn(base, 0) - 1e-6);
    expect(s.start, closeTo(first.t, 1e-9));
    final next = base.hits.firstWhere((h) => h.t >= leadIn(base, 1) - 1e-6);
    expect(s.end, closeTo(next.t, 1e-9));
    expect(s.end, greaterThanOrEqualTo(base.kickSections[0].end - 1e-6));
  });

  test('per-part level: 5 ms ramps before the edges, exact inside', () {
    const sr = 1000;
    final x = Float32List(2 * 3 * sr)..fillRange(0, 2 * 3 * sr, 1);
    applyPartKickDb(x, sr, const [(start: 1.0, end: 2.0, db: 6.0)]);
    final g = math.pow(10, 6 / 20);
    expect(x[2 * 994], 1); // before the ramp
    expect(x[2 * 997], inExclusiveRange(1, g)); // ramping up
    expect(x[2 * 1000], closeTo(g, 1e-6)); // the part's first kick: whole
    expect(x[2 * 1500 + 1], closeTo(g, 1e-6));
    expect(x[2 * 1997], inExclusiveRange(1, g)); // ramping down
    expect(x[2 * 2000], 1); // the next part's first kick: untouched
  });

  test('per-part level: the mix measures the kicks without it', () {
    // Three drops; drop 2 turned up 6 dB. The level match and the rules
    // see the same kicks as without the change, so they move nothing
    // (they used to pull every drop down to make up for it).
    final a = steadySong(160, [
      ...List.filled(8, -30.0),
      for (var d = 0; d < 3; d++) ...[
        ...List.filled(16, -12.0),
        ...List.filled(8, -26.0),
      ],
    ]);
    const sr = 8000;
    final frames = (a.duration * sr).round();
    final rnd = math.Random(3);
    final music = Float32List(2 * frames);
    for (var i = 0; i < frames; i++) {
      music[2 * i] = music[2 * i + 1] =
          0.2 * (rnd.nextDouble() * 2 - 1) +
          0.3 * math.sin(2 * math.pi * 50 * i / sr);
    }
    final kick = Float32List(2 * (0.3 * sr).round());
    for (var i = 0; i < kick.length ~/ 2; i++) {
      final t = i / sr;
      kick[2 * i] = kick[2 * i + 1] =
          math.exp(-t * 9) * math.sin(2 * math.pi * 55 * t) +
          0.6 * math.exp(-t * 30) * math.sin(2 * math.pi * 1500 * t);
    }
    final o = preset('Uptempo');
    final base = plan(a, o, k: 1);
    expect(drops(base).length, 3);
    final up = plan(
      a,
      o,
      k: 1,
      edits: editDrop(base, 1, const BlockEdit(kickDb: 6)),
    );
    RenderStats render(ZaagPlan p) =>
        renderZaag(Float32List.fromList(music), sr, p, (_) => kick, o);
    final s0 = render(base), s1 = render(up);
    expect(s1.kickTrackDb, closeTo(s0.kickTrackDb, 1e-9));
    expect(s1.rawHitK, closeTo(s0.rawHitK, 1e-9));
    expect(s1.kickCorrDb, closeTo(s0.kickCorrDb, 1e-9));
    expect(s1.carveDb, closeTo(s0.carveDb, 1e-9));
  });

  group('the build into a drop', () {
    final o = preset('Uptempo');
    final base = plan(g, o);

    test('no build: no roll, no filter; the drop plays as before', () {
      final p = plan(
        g,
        o,
        edits: editDrop(base, 1, const BlockEdit(build: BuildStyle.none)),
      );
      expect(p.builds.length, base.builds.length - 1);
      expect(p.buildKinds[1], BuildStyle.none);
      final d = partStart(p, 1);
      expect(
        p.hits.any(
          (h) => h.t >= d - 9 * g.beatSec && h.t < d - 1e-6 && h.hp > 0,
        ),
        isFalse,
      );
      expect(
        p.filters.any((f) => !f.lowPass && (f.end - d).abs() < 3 * g.beatSec),
        isFalse,
      );
      expect(keysIn(p, d, g.duration), keysIn(base, d, g.duration));
      // The gap before the drop is still there.
      expect(pausesKey(p), pausesKey(base));
    });

    test('short: a 2-bar roll', () {
      final p = plan(
        g,
        o,
        edits: editDrop(base, 1, const BlockEdit(build: BuildStyle.short)),
      );
      final b = p.builds.firstWhere(
        (b) => (b.end - partStart(p, 1)).abs() < 1e-6,
      );
      final kb = p.kickBeat;
      // 8 kick beats on the bar grid, the gap (2 here) cut from its tail.
      expect((b.end - b.start) / kb, closeTo(8, 1e-6));
      expect(p.buildKinds[1], BuildStyle.short);
    });

    test('long: 8 bars where the break has room (tight styles too)', () {
      final bars = [
        ...List.filled(8, -30.0),
        ...List.filled(16, -12.0),
        ...List.filled(24, -30.0),
        ...List.filled(16, -12.0),
        ...List.filled(8, -30.0),
      ];
      final a = steadySong(200, bars);
      final tight = preset('Uptempo')..structure = Structure.tight;
      final auto = plan(a, tight, k: 1);
      final ab = auto.builds.last;
      expect((ab.end - ab.start) / auto.kickBeat, lessThan(16 + 4 + 1e-6));
      final p = plan(
        a,
        tight,
        k: 1,
        edits: editDrop(auto, 1, const BlockEdit(build: BuildStyle.long)),
      );
      final b = p.builds.last;
      expect((b.end - b.start) / p.kickBeat, greaterThan(32 - 1e-6));
      expect(p.buildKinds.last, BuildStyle.long);
    });

    test('dive on drop 1 rolls (there is nothing to dive from)', () {
      final roll = plan(
        g,
        o,
        edits: editDrop(base, 0, const BlockEdit(build: BuildStyle.roll)),
      );
      final dive = plan(
        g,
        o,
        edits: editDrop(base, 0, const BlockEdit(build: BuildStyle.dive)),
      );
      expect(
        [for (final h in dive.hits) hitKey(h)],
        [for (final h in roll.hits) hitKey(h)],
      );
      expect(dive.buildKinds[0], BuildStyle.roll);
    });

    test('a dive on a later drop falls by the key', () {
      final p = plan(
        g,
        o,
        edits: editDrop(base, 2, const BlockEdit(build: BuildStyle.dive)),
      );
      expect(p.buildKinds[2], BuildStyle.dive);
      expectInKey(p, g, 'dive');
      expectNoRub(p, g, 'dive');
    });

    test('the first build still fades in from the intro', () {
      for (final b in [BuildStyle.short, BuildStyle.long]) {
        final p = plan(g, o, edits: editDrop(base, 0, BlockEdit(build: b)));
        final first = p.hits.firstWhere((h) => h.t >= p.builds.first.start);
        expect(first.gain, lessThan(0.3), reason: b.name);
        expect(first.lp, inExclusiveRange(0, 1000), reason: b.name);
      }
    });
  });

  group('new idea for a part', () {
    test('new dice in drop 2 only; the same count plays the same', () {
      for (final (a, name) in [(g, 'Uptempo'), (e, 'Uptempo'), (e, 'Hard')]) {
        final o = preset(name);
        final base = plan(a, o);
        var differs = 0;
        for (var r = 1; r <= 5; r++) {
          final ed = editDrop(base, 1, BlockEdit(reroll: r));
          final p = plan(a, o, edits: ed);
          expect(
            keysIn(p, 0, leadIn(p, 1)),
            keysIn(base, 0, leadIn(base, 1)),
            reason: '$name reroll $r: drop 1 stays',
          );
          if (p.kickSections.length > 2) {
            expect(
              keysIn(p, leadIn(p, 2), a.duration),
              keysIn(base, leadIn(base, 2), a.duration),
              reason: '$name reroll $r: later drops stay',
            );
          }
          final s = p.kickSections[1];
          if (keysIn(p, s.start, s.end).join() !=
              keysIn(base, s.start, s.end).join()) {
            differs++;
          }
          final again = plan(a, o, edits: ed);
          expect(
            [for (final h in again.hits) hitKey(h)],
            [for (final h in p.hits) hitKey(h)],
          );
          expectInKey(p, a, '$name reroll $r');
          expectNoRub(p, a, '$name reroll $r');
          // Song E's bass is unclear on every 3rd bar: only root, fifth
          // and octave (and the chord's third) there.
          if (identical(a, e)) {
            for (final h in p.hits) {
              final bar = (h.t / (4 * a.beatSec)).floor();
              if (bar % 3 != 0 || inBuild(p, h.t)) continue;
              expect(
                const {1, 2, 6, 8, 9, 10, 11}.contains((h.rise % 12 + 12) % 12),
                isFalse,
                reason: '$name reroll $r at ${h.t}: rise ${h.rise}',
              );
            }
          }
        }
        expect(differs, greaterThanOrEqualTo(1), reason: name);
      }
    });

    test('Terror: tone-only 16ths stay; the calm pair opens each cell', () {
      final o = preset('Terror');
      final base = plan(e, o);
      const calm = {'0,5', '0,7', '7,12', '5,0'};
      for (var r = 0; r <= 5; r++) {
        final p = plan(e, o, edits: editDrop(base, 1, BlockEdit(reroll: r)));
        for (final h in p.hits) {
          if (h.skip > 0) {
            expect(h.skip, 0.08);
            expect(h.duck, 0);
          }
        }
        // Bars 0-1 of each 4 play pair A: two notes per kick beat.
        final s = p.kickSections[1];
        final b0 = (s.start / (4 * e.beatSec)).round();
        for (var bar = b0; bar < b0 + 12; bar++) {
          if ((bar - b0) % 4 > 1) continue;
          final inBar = [
            for (final h in p.hits)
              if (h.t >= e.barStart(bar) - 1e-6 &&
                  h.t < e.barStart(bar + 1) - 1e-6)
                h,
          ];
          if (inBar.length != 16) continue; // a hole or a stop
          final pair = '${inBar[4].rise},${inBar[6].rise}';
          expect(calm.contains(pair), isTrue, reason: 'reroll $r bar $bar');
        }
      }
    });

    test('run seeds differ by block and by count', () {
      final seen = <int>{};
      for (var b = 0; b < 8; b++) {
        for (var r = 0; r < 8; r++) {
          final s = runSeed(12345, b, r);
          expect(s, inInclusiveRange(0, 0x7fffffff));
          seen.add(s);
        }
      }
      expect(seen.length, 64);
      expect(runSeed(7, 3, 2), runSeed(7, 3, 2));
    });
  });

  test('build kinds: one per drop, none where the drop has no build', () {
    for (final p in zaagPresets) {
      final o = ZaagOptions();
      p.apply(o);
      for (final a in [g, e]) {
        final pl = planKicks(
          a,
          tempoPlanFor(a.bpm, o).kickRatio,
          o,
          mix: o.switchUp ? switchUpStyles(o, 1) : const [],
          take: 1,
        );
        final starts = pl.kickSections.where((s) => s.start > 0.01).length;
        expect(pl.buildKinds.length, starts, reason: p.name);
        expect(
          pl.buildKinds.where((k) => k != BuildStyle.none).length,
          pl.builds.length,
          reason: p.name,
        );
        expect(pl.buildKinds.contains(BuildStyle.auto), isFalse);
      }
    }
  });
}
