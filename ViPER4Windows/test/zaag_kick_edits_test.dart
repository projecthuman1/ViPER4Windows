// Single-kick edits: the JSON (old files included), the planner playing
// them exactly (deleted, added, moved, re-pitched, kept kicks), Regenerate
// touching only its bars and never a kept kick, the guidance leaning to the
// kept kicks' key, "follow exactly" copying their bar, and plans without
// kick edits as they were.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_golden_test.dart' show goldenSongs, goldenPlan;
import 'zaag_plan_checks.dart';

// 16 quiet, 32 loud, 16 quiet, 32 loud, 8 quiet bars (26 blocks), A minor,
// the chords going A, F, C, G bar by bar.
Analysis _song() {
  const bpm = 150.0;
  final barDb = [
    ...List.filled(16, -30.0),
    ...List.filled(32, -12.0),
    ...List.filled(16, -26.0),
    ...List.filled(32, -12.0),
    ...List.filled(8, -28.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    barRoots: [
      for (var b = 0; b < barDb.length; b++) const [9, 5, 0, 7][b % 4],
    ],
    duration: beats.last,
  );
}

ZaagPlan _plan(Analysis a, ZaagOptions o, [ZaagEdits? e]) =>
    planKicks(a, 1, o, edits: e);

String _hit(KickHit h) =>
    '${(h.t * 1e4).round()}|${h.bank}|${h.step}|${h.rise}|${h.shift}|'
    '${h.gain.toStringAsFixed(4)}|${h.hp.round()}|${h.lp.round()}|'
    '${h.skip.toStringAsFixed(4)}';

void main() {
  final a = _song();
  final o = ZaagOptions();
  final base = _plan(a, o);
  final edits0 = ZaagEdits.empty('song', a.bars ~/ 4);
  final kicks = planKicksOf(base, a);
  // A kick in the middle of the first drop.
  final firstOn = base.blockOn.indexOf(true);
  final inDrop = kicks.where((k) => k.block == firstOn + 1).toList();

  group('JSON', () {
    test('round trip of every field', () {
      final snap = KickSnap.of(inDrop.first.planned);
      final k = const KickEdits()
          .put(KickEdit(4.25, mark: KickMark.keep, snap: snap, semi: 2))
          .put(KickEdit(8, mark: KickMark.bad))
          .put(KickEdit(9.5, deleted: true))
          .put(KickEdit(12.75, snap: snap, from: 12.5, mark: KickMark.keep))
          .put(KickEdit(13, snap: snap, added: true, mark: KickMark.keep))
          .put(KickEdit(14, snap: snap, gen: true, semi: -1))
          .withOwned({3});
      final e = edits0.withKicks(k);
      final j = jsonDecode(jsonEncode(e.toJson())) as Map;
      final back = ZaagEdits.fromJson(j);
      expect(jsonEncode(back.toJson()), jsonEncode(e.toJson()));
      expect(back.kicks.hits.length, 6);
      expect(back.kicks.owned, {3});
      final kept = back.kicks.at(tickOf(4.25))!;
      expect(kept.mark, KickMark.keep);
      expect(kept.semi, 2);
      expect(jsonEncode(kept.snap!.toJson()), jsonEncode(snap.toJson()));
      expect(back.kicks.at(tickOf(12.75))!.from, 12.5);
      expect(back.kicks.at(tickOf(13))!.added, isTrue);
      expect(back.kicks.at(tickOf(14))!.gen, isTrue);
      expect(back.kicks.at(tickOf(9.5))!.deleted, isTrue);
    });

    test('old files: no kick edits, written as before', () {
      final old = {
        'v': 1,
        'input': 'song',
        'blocks': 26,
        'pitch': 2,
        'parts': {
          '3': {'k': true},
        },
        'arrangement': null,
      };
      final e = ZaagEdits.fromJson(old);
      expect(e.kicks.isEmpty, isTrue);
      expect(jsonEncode(e.toJson()), jsonEncode(old));
      expect(e.toJson().containsKey('hits'), isFalse);
    });

    test('unreadable kick edits are left out, the rest stays', () {
      final e = ZaagEdits.fromJson({
        'v': 1,
        'input': 'song',
        'blocks': 26,
        'pitch': 0,
        'parts': <String, dynamic>{},
        'hits': {
          'k': [
            {'p': 'x'},
            {
              'p': 4,
              's': [1, 2],
            }, // a broken snapshot
            {'p': 8, 'm': 'bad'},
            {'p': 9, 'd': 1},
            {'p': 10}, // nothing in it
            42,
          ],
          'own': [2, -1, 'z'],
        },
      });
      expect(e.kicks.hits.keys.toSet(), {tickOf(8), tickOf(9)});
      expect(e.kicks.owned, {2});
      expect(
        ZaagEdits.fromJson({...e.toJson(), 'hits': 'junk'}).kicks.isEmpty,
        isTrue,
      );
    });
  });

  group('the planner plays them exactly', () {
    test('a deleted kick is gone, nothing else moves', () {
      final k = inDrop[3];
      final e = edits0.withKicks(
        const KickEdits().put(KickEdit(k.pos, deleted: true)),
      );
      final p = _plan(a, o, e);
      expect(p.hits.length, base.hits.length - 1);
      expect(p.hits.any((h) => (h.t - k.hit.t).abs() < 1e-6), isFalse);
      final rest = [
        for (final h in base.hits)
          if ((h.t - k.hit.t).abs() > 1e-6) _hit(h),
      ];
      // Lengths aside (the kick before rings on into the gap).
      expect([for (final h in p.hits) _hit(h)], rest);
    });

    test('an added kick plays its snapshot where it was put', () {
      final src = inDrop.first;
      final pos = src.pos + 0.5; // an 8th later
      final snap = KickSnap.of(src.planned);
      final e = edits0.withKicks(
        const KickEdits().put(
          KickEdit(pos, snap: snap, added: true, mark: KickMark.keep, semi: 3),
        ),
      );
      final p = _plan(a, o, e);
      final t = kickTimeOf(a, pos);
      final h = p.hits.singleWhere((h) => (h.t - t).abs() < 1e-6);
      expect(h.bank, snap.bank);
      expect(h.step, snap.step);
      expect(h.rise, snap.rise);
      expect(h.gain, snap.gain);
      expect(h.shift, 3); // its own semitones (no part pitch)
      expect(p.hits.length, base.hits.length + 1);
    });

    test(
      'a moved kick leaves its old spot; its semitones ride on the part',
      () {
        final k = inDrop[2];
        final to = k.pos + 0.25;
        final e = edits0
            .withKicks(
              const KickEdits().put(
                KickEdit(
                  to,
                  snap: KickSnap.of(k.planned),
                  from: k.pos,
                  mark: KickMark.keep,
                  semi: -2,
                ),
              ),
            )
            .updateBlocks([k.block], (b) => b.copyWith(pitch: 1));
        final p = _plan(a, o, e);
        expect(p.hits.any((h) => (h.t - k.hit.t).abs() < 1e-6), isFalse);
        final h = p.hits.singleWhere(
          (h) => (h.t - kickTimeOf(a, to)).abs() < 1e-6,
        );
        expect(h.shift, -2 + 1);
        expect(p.hits.length, base.hits.length);
      },
    );

    test('kept kicks stay exactly through new dice for their part', () {
      final keep = [inDrop[0], inDrop[5], inDrop[9]];
      var ke = const KickEdits();
      for (final k in keep) {
        ke = ke.put(
          KickEdit(k.pos, snap: KickSnap.of(k.planned), mark: KickMark.keep),
        );
      }
      final p0 = _plan(a, o, edits0.withKicks(ke));
      final d = base.blockOn.indexOf(false, firstOn);
      final rolled = edits0.withKicks(ke).updateBlocks([
        for (var b = firstOn; b < d; b++) b,
      ], (b) => b.copyWith(reroll: 777));
      final p1 = _plan(a, o, rolled);
      for (final k in keep) {
        String at(ZaagPlan p) =>
            _hit(p.hits.singleWhere((h) => (h.t - k.hit.t).abs() < 1e-6));
        expect(at(p1), at(p0));
        expect(at(p0), _hit(k.hit));
      }
    });

    test('kept as it is, every kick sounds as before: in the later drops, '
        'and the one the edit ends on', () {
      var up = 0, landed = 0;
      for (final style in ['Uptempo', 'Rawstyle', 'Frenchcore']) {
        final o = preset(style)
          ..randomize = Randomize.some
          ..dropMoves = DropMoves.on
          ..stepUp = StepUp.beforeDrops
          ..landing = Landing.home;
        // Loud to its end, so the edit ends on a kick.
        final s = Analysis(
          bpm: a.bpm,
          beats: a.beats.sublist(0, 96 * 4 + 1),
          downbeat: 0,
          key: a.key,
          barDb: a.barDb.sublist(0, 96),
          barRoots: a.barRoots.sublist(0, 96),
          duration: a.beats[96 * 4],
        );
        for (var take = 1; take <= 3; take++) {
          ZaagPlan plan([ZaagEdits? e]) =>
              planKicks(s, 1, o, take: take, edits: e);
          final p = plan();
          var ke = const KickEdits();
          for (final k in planKicksOf(p, s)) {
            ke = ke.put(
              KickEdit(
                k.pos,
                snap: KickSnap.of(k.planned),
                semi: k.planned.shift,
                mark: KickMark.keep,
              ),
            );
          }
          final q = plan(ZaagEdits.empty('song', s.bars ~/ 4).withKicks(ke));
          String all(ZaagPlan p) => [
            for (final h in p.hits)
              '${_hit(h)}|${h.stepUp}|${h.hold?.toJson()}',
          ].join('\n');
          expect(all(q), all(p), reason: '$style $take');
          up += p.hits.where((h) => h.stepUp > 0).length;
          if (p.endTime != null &&
              p.hits.any((h) => h.t >= p.endTime! - 0.005)) {
            landed++;
          }
        }
      }
      expect(up, greaterThan(100));
      expect(landed, greaterThan(0));
    });

    test('marks alone change nothing that is heard', () {
      final e = edits0.withKicks(
        const KickEdits().put(KickEdit(inDrop[1].pos, mark: KickMark.bad)),
      );
      expect(planKey(_plan(a, o, e)), planKey(base));
    });
  });

  test('without kick edits every plan is as it was (and is keyed so)', () {
    for (final s in goldenSongs.values) {
      for (final p in zaagPresets.take(4)) {
        final plain = goldenPlan(s, p, 1);
        final o = ZaagOptions();
        p.apply(o);
        o.randomize = Randomize.off;
        final withEdits = planKicks(
          s,
          tempoPlanFor(s.bpm, o).kickRatio,
          o,
          take: 1,
          edits: ZaagEdits.fromJson(
            jsonDecode(jsonEncode(ZaagEdits.empty('x', s.bars ~/ 4).toJson()))
                as Map,
          ),
        );
        expect(planKey(withEdits), planKey(plain), reason: p.name);
        // The planner's own record of the hits is the hits before their
        // lengths and the parts' pitch.
        expect(withEdits.planned.length, withEdits.hits.length);
      }
    }
  });

  group('Regenerate', () {
    // The plan's kicks in bars [bars] (as strings) and the rest.
    (List<String>, List<String>) split(ZaagPlan p, Set<int> bars) {
      final ks = planKicksOf(p, a);
      return (
        [
          for (final k in ks)
            if (bars.contains(k.bar)) _hit(k.hit),
        ],
        [
          for (final k in ks)
            if (!bars.contains(k.bar)) _hit(k.hit),
        ],
      );
    }

    List<ZaagPlan> ideas(ZaagEdits e, int n) => [
      for (var i = 0; i < n; i++)
        _plan(
          a,
          o,
          e.updateBlocks([
            for (var b = 0; b < e.blocks; b++) b,
          ], (x) => x.copyWith(reroll: 100 + 37 * i)),
        ),
    ];

    test('only its bars change, kept kicks never', () {
      final keep = inDrop[4];
      final ke = const KickEdits().put(
        KickEdit(
          keep.pos,
          snap: KickSnap.of(keep.planned),
          mark: KickMark.keep,
        ),
      );
      final e = edits0.withKicks(ke);
      final p0 = _plan(a, o, e);
      final bars = {for (var b = 4 * firstOn; b < 4 * firstOn + 8; b++) b};
      for (var seed = 0; seed < 5; seed++) {
        final r = regenerateKicks(
          a: a,
          plan: p0,
          ideas: ideas(e, 5),
          edits: ke,
          bars: bars,
          seed: seed,
        );
        final p1 = _plan(a, o, e.withKicks(r.kicks));
        expect(split(p1, bars).$2, split(p0, bars).$2, reason: 'seed $seed');
        expect(
          _hit(p1.hits.singleWhere((h) => (h.t - keep.hit.t).abs() < 1e-6)),
          _hit(keep.hit),
        );
        expect(r.kicks.at(keep.tick)!.locked, isTrue);
        expect(r.kicks.owned, bars);
        // Nothing lands right next to the kept kick.
        expect(p1.hits.where((h) => (h.t - keep.hit.t).abs() < 0.05).length, 1);
      }
    });

    test('bad kicks lose their note on their spot', () {
      final bad = inDrop.take(6).toList();
      var ke = const KickEdits();
      for (final k in bad) {
        ke = ke.put(KickEdit(k.pos, mark: KickMark.bad));
      }
      final e = edits0.withKicks(ke);
      final bars = {for (final k in bad) k.bar};
      final r = regenerateKicks(
        a: a,
        plan: _plan(a, o, e),
        ideas: ideas(e, 3),
        edits: ke,
        bars: bars,
        seed: 3,
      );
      expect(r.fixed, bad.length);
      final p1 = planKicksOf(_plan(a, o, e.withKicks(r.kicks)), a);
      var still = 0;
      for (final k in bad) {
        final now = p1.where((x) => x.tick == k.tick);
        if (now.isEmpty) continue; // gone is fine
        still++;
        expect((now.first.rel - k.rel) % 12, isNot(0), reason: 'bar ${k.bar}');
      }
      expect(still, greaterThan(0));
      // The marks are used up.
      expect(r.kicks.hits.values.where((x) => x.mark == KickMark.bad), isEmpty);
    });

    test('kept kicks lead the notes toward their key', () {
      // A hand-made plan: bars 0-3 on A (the song's root, step 0), each
      // with four kicks on A, B, C and E; bar 0's kicks are kept: A, Bb, C,
      // D, F (D minor's notes, Bb is not A minor's).
      final hits = <KickHit>[];
      final planned = <KickHit>[];
      void add(int bar, double beat, int rise) {
        final h = KickHit(
          a.barStart(bar) + beat * a.beatSec,
          1,
          0,
          0.5,
          rise: rise,
        );
        hits.add(h);
        planned.add(h);
      }

      for (var b = 0; b < 8; b++) {
        add(b, 0, 0);
        add(b, 1, 2);
        add(b, 2, 3);
        add(b, 3, 7);
      }
      final p = ZaagPlan(
        hits,
        const [],
        const [],
        a.beatSec,
        planned: planned,
        blockOn: [for (var i = 0; i < 26; i++) i < 2],
      );
      final ks = planKicksOf(p, a);
      var ke = const KickEdits();
      for (final (i, semi) in [(0, 0), (1, -1), (2, 0), (3, -2)]) {
        final k = ks[i];
        ke = ke.put(
          KickEdit(
            k.pos,
            snap: KickSnap.of(k.planned),
            mark: KickMark.keep,
            semi: semi,
          ),
        );
      }
      final dMinor = scaleOf(2, true);
      double share(KickEdits k) {
        var inKey = 0, all = 0;
        for (final e in k.hits.values) {
          if (!e.gen) continue;
          all++;
          if (dMinor.contains((9 + e.snap!.note + e.semi) % 12)) inKey++;
        }
        return inKey / all;
      }

      final target = {for (var b = 1; b < 8; b++) b};
      final guided = regenerateKicks(
        a: a,
        plan: p,
        ideas: const [],
        edits: ke,
        bars: target,
        seed: 1,
      );
      final plain = regenerateKicks(
        a: a,
        plan: p,
        ideas: const [],
        edits: const KickEdits(),
        bars: target,
        seed: 1,
      );
      expect(guideKey([9, 10, 0, 2, 5], a.key).toString(), 'Dm');
      expect(share(guided.kicks), greaterThan(share(plain.kicks)));
      expect(share(guided.kicks), 1.0);
      // The song's key alone keeps B (A minor has it).
      expect(share(plain.kicks), lessThan(1.0));
    });

    test('"follow exactly" copies the kept bar into every bar', () {
      final keepBar = inDrop.first.bar;
      var ke = const KickEdits();
      final guide = kicks.where((k) => k.bar == keepBar).toList();
      for (final k in guide) {
        ke = ke.put(
          KickEdit(k.pos, snap: KickSnap.of(k.planned), mark: KickMark.keep),
        );
      }
      final e = edits0.withKicks(ke);
      final p0 = _plan(a, o, e);
      final bars = {for (var b = keepBar + 1; b < keepBar + 8; b++) b};
      final r = regenerateKicks(
        a: a,
        plan: p0,
        ideas: ideas(e, 2),
        edits: ke,
        bars: bars,
        exact: true,
      );
      final p1 = planKicksOf(_plan(a, o, e.withKicks(r.kicks)), a);
      final figure = {for (final k in guide) k.tick - tickOf(4.0 * keepBar)};
      final stepOf = {for (final k in guide) k.tick - tickOf(4.0 * keepBar): k};
      var compared = 0;
      for (final b in bars) {
        final inBar = p1.where((k) => k.bar == b).toList();
        if (inBar.isEmpty) continue; // a stop
        compared++;
        final ticks = {for (final k in inBar) k.tick - tickOf(4.0 * b)};
        expect(ticks.difference(figure), isEmpty, reason: 'bar $b');
        // The same climb on each kick, on this bar's chord.
        for (final k in inBar) {
          final g = stepOf[k.tick - tickOf(4.0 * b)]!;
          expect(k.planned.rise, g.planned.rise);
        }
      }
      expect(compared, greaterThanOrEqualTo(4));
      expect(r.changed, greaterThan(0));
    });
  });

  group('controller', () {
    late Directory tmp;
    late ZaagService z;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('zaag_kicks');
      z = ZaagService.instance
        ..settingsPath = '${tmp.path}/zaag.json'
        ..libraryDir = '${tmp.path}/library'
        ..builtInDir = '${tmp.path}/builtin';
      z.options = ZaagOptions();
      z.edits = null;
      z.result = ZaagResult(
        output: '${tmp.path}\\out.mp3',
        songBpm: 150,
        kickBpm: 150,
        speed: 1,
        kicksPerBeat: 1,
        key: 'Am',
        kickName: 'Kick 01',
        kickSemitones: 0,
        sections: 2,
        drops: 2,
        seconds: 1,
        stats: const RenderStats(0, 0, 0, 0, 0),
        input: '${tmp.path}\\song.mp3',
        analysis: a.toJson(),
        options: z.options.toJson(),
        envelope: List.filled(400, -20.0),
      );
    });
    tearDown(() {
      z.result = null;
      z.edits = null;
      tmp.deleteSync(recursive: true);
    });

    test('regenerate is one undo step and only touches its section', () {
      final c = ZaagEditorController(z);
      final k = c.kicks.firstWhere((k) => k.block == firstOn + 1);
      c.selectKick(k.tick);
      c.markKicks(KickMark.keep);
      final before = jsonEncode(c.edits.toJson());
      final bars = c.regenBars();
      expect(bars, isNotEmpty);
      final outside = [
        for (final x in c.kicks)
          if (!bars.contains(x.bar)) _hit(x.hit),
      ];
      c.regenerate();
      expect(jsonEncode(c.edits.toJson()), isNot(before));
      expect([
        for (final x in c.kicks)
          if (!bars.contains(x.bar)) _hit(x.hit),
      ], outside);
      expect(_hit(c.kickAt(k.tick)!.hit), _hit(k.hit));
      expect(c.unheard, greaterThan(0));
      c.undo();
      expect(jsonEncode(c.edits.toJson()), before);
      c.dispose();
    });

    test('keep, bad, clear, delete, add, move, note', () {
      final c = ZaagEditorController(z);
      final ks = c.kicks.where((k) => k.block == firstOn + 1).toList();
      c.selectKick(ks[0].tick);
      c.selectKick(ks[2].tick, toggle: true);
      expect(c.hitSel.length, 2);
      c.markKicks(KickMark.bad);
      expect(c.editAt(ks[0].tick)!.mark, KickMark.bad);
      c.markKicks(KickMark.none);
      expect(c.editAt(ks[0].tick), isNull);

      // Delete one, then bring it back with Clear.
      final n = c.kicks.length;
      c.selectKick(ks[1].tick);
      c.deleteKicks();
      expect(c.kicks.length, n - 1);
      expect(c.deletedKicks.single.tick, ks[1].tick);
      c.selectKick(ks[1].tick);
      c.markKicks(KickMark.none);
      expect(c.kicks.length, n);

      // Add one on two free 16ths after the first: kept, on the grid.
      final q = [for (var q = 1; q < 14; q++) q].firstWhere(
        (q) =>
            c.kickAt(tickOf(ks[0].pos + q / 4)) == null &&
            c.kickAt(tickOf(ks[0].pos + (q + 1) / 4)) == null,
      );
      final t = kickTimeOf(c.a, ks[0].pos + q / 4) + 0.004;
      expect(c.addKickAt(t), isTrue);
      final added = c.kickAt(tickOf(ks[0].pos + q / 4))!;
      expect(c.editAt(added.tick)!.added, isTrue);
      expect(c.editAt(added.tick)!.mark, KickMark.keep);
      expect(c.kicks.length, n + 1);

      // Move it a 16th later and two semitones up (snap off).
      z.editorSnapToScale = false;
      c.selectKick(added.tick);
      c.moveKicks(0.25, 2);
      final moved = c.kickAt(tickOf(ks[0].pos + (q + 1) / 4))!;
      expect(c.kickAt(added.tick), isNull);
      expect(c.editAt(moved.tick)!.semi, 2);
      expect(moved.hit.shift, 2);
      expect(c.kicks.length, n + 1);

      // A planner kick moved: its old spot is empty.
      c.selectKick(ks[3].tick);
      c.moveKicks(0.25, 0);
      expect(c.kickAt(ks[3].tick), isNull);
      expect(c.editAt(tickOf(ks[3].pos + 0.25))!.from, ks[3].pos);

      // A note up, kept on the key: never off A minor.
      z.editorSnapToScale = true;
      c.selectKick(ks[4].tick);
      c.nudgeKickNote(1);
      final up = c.kickAt(ks[4].tick)!;
      expect(c.editAt(up.tick)!.mark, KickMark.keep);
      expect(scaleOf(9, true).contains((9 + up.rel) % 12), isTrue);
      expect(up.rel, greaterThan(ks[4].rel));
      expect(c.kickInfo(up), contains('kept'));

      // Every step undoes.
      while (c.canUndo) {
        c.undo();
      }
      expect(c.edits.kicks.isEmpty, isTrue);
      c.dispose();
    });

    test('fix off-key kicks moves them into the key', () {
      final c = ZaagEditorController(z);
      final ks = c.kicks.where((k) => k.block == firstOn + 1).toList();
      // Two kicks a semitone off: G# and C# over A minor.
      z.editorSnapToScale = false;
      c.selectKick(ks[1].tick);
      c.nudgeKickNoteBy(((8 - 9 - ks[1].rel) % 12 + 12) % 12 - 12);
      c.selectKick(ks[2].tick);
      c.nudgeKickNoteBy(((1 - 9 - ks[2].rel) % 12 + 12) % 12);
      // (Kept ones are the user's: off-key on purpose. Clear the keeps.)
      c.selectKicks([ks[1].tick, ks[2].tick]);
      c.markKicks(KickMark.none);
      expect(offKeyKicks(c.a, c.kicks).length, greaterThanOrEqualTo(2));
      c.clearKickSelection();
      c.fixOffKeyKicks();
      expect(offKeyKicks(c.a, c.kicks), isEmpty);
      c.dispose();
    });
  });
}
