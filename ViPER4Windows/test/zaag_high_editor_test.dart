// The high zaag's long kicks and the phrases around them in the editor:
// Regenerate leaves no holes, a kick moved or added keeps its octave and a
// note of the key, the synth alone stays one, and a click plays what the
// render plays.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_dj.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_hit_preview.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart' show kickFit;
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

/// 8 quiet, 32 loud, 8 quiet, 32 loud bars in A minor, on chords of two bars
/// and of one.
Analysis _song() {
  const bpm = 150.0;
  final barDb = [
    ...List.filled(8, -30.0),
    ...List.filled(32, -12.0),
    ...List.filled(8, -28.0),
    ...List.filled(32, -12.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    barRoots: [
      for (var b = 0; b < barDb.length; b++)
        const [9, 9, 5, 0, 7, 7, 9, 4][b % 8],
    ],
    duration: beats.last,
  );
}

bool _sings(PlanKick k) => (k.hit.hold?.high ?? HighTone.none) != HighTone.none;

/// A synth on its own over a resting beat.
bool _alone(PlanKick k) => _sings(k) && k.planned.hp > 0 && k.planned.duck == 0;

void main() {
  final a = _song();
  late Directory tmp;
  late ZaagService z;
  late ZaagEditorController c;

  ZaagResult made(int take, ZaagOptions o, [DjEdges? dj]) => ZaagResult(
    output: '${tmp.path}\\out.mp3',
    songBpm: 150,
    kickBpm: 150,
    speed: 1,
    kicksPerBeat: 1,
    key: 'Am',
    kickName: 'Kick',
    kickSemitones: 0,
    sections: 2,
    drops: 2,
    seconds: 1,
    stats: const RenderStats(0, 0, 0, 0, 0),
    input: '${tmp.path}\\song.mp3',
    analysis: {...a.toJson(), if (dj != null) 'djEdges': dj.toJson()},
    options: o.toJson(),
    envelope: const [],
    bankNames: [SynthBank(styleVoice(kHighStyle), 0).name],
    take: take,
  );

  void open(int take, [DjEdges? dj]) {
    c.dispose();
    z
      ..edits = null
      ..result = made(take, z.options, dj);
    c = ZaagEditorController(z);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('zaag_high_editor');
    final o = ZaagOptions();
    presetNamed(kHighStyle)!.apply(o);
    z = ZaagService.instance
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin';
    z
      ..options = (o..randomize = Randomize.some)
      ..edits = null
      ..error = null
      ..result = made(1, o);
    c = ZaagEditorController(z);
  });
  tearDown(() {
    c.dispose();
    z
      ..result = null
      ..edits = null;
    tmp.deleteSync(recursive: true);
  });

  /// The longest stretch of a drop (in beats) with no kick sounding, outside
  /// its stops.
  double hole() {
    var most = 0.0;
    final ks = c.kicks;
    for (var i = 0; i + 1 < ks.length; i++) {
      final from = ks[i].hit.t + ks[i].hit.maxLen, to = ks[i + 1].hit.t;
      if (ks[i + 1].pos - ks[i].pos > 12) continue; // a break
      if (c.plan.pauses.any((s) => s.start < to && s.end > from - 0.1)) {
        continue;
      }
      most = math.max(most, (to - from) / a.beatSec);
    }
    return most;
  }

  test('Regenerate leaves no holes where a high long kick was', () {
    var over = 0; // the bars of another chord it rings on into
    for (var take = 1; take <= 4; take++) {
      open(take);
      expect(c.kicks.where(_sings), isNotEmpty);
      final was = hole();
      for (var press = 0; press < 5; press++) {
        c.regenerate(song: true);
        expect(
          hole(),
          lessThanOrEqualTo(math.max(was, 1.3)),
          reason: 'take $take, press $press',
        );
        expect(c.kicks.where(_sings), isNotEmpty);
        // On the notes the song is on, whether it is held or struck again.
        for (final k in c.kicks) {
          final h = k.hit.hold;
          if (h == null || !_sings(k)) continue;
          for (var b = k.bar + 1; 4.0 * b < k.pos + h.beats - 0.01; b++) {
            if (c.plan.barNotes[b] != c.plan.barNotes[k.bar]) over++;
            expect(
              kickFits(a, b, k),
              isTrue,
              reason: 'take $take, bar $b, a kick from bar ${k.bar}',
            );
          }
        }
      }
    }
    expect(over, greaterThan(20));
  });

  test(
    'Regenerate over a chord a high long kick does not fit: struck again',
    () {
      // A hand-made plan: a long kick on A over bars 0 and 1; the song goes to
      // F there (A rings on over C, not over F or G).
      // [then]: the beat a plain kick plays on.
      ZaagPlan plan(
        HighTone high,
        double beats,
        List<int> notes, [
        double? then,
      ]) {
        final h = KickHit(
          0,
          1,
          beats * a.beatSec,
          0.5,
          low: true,
        ).withHold(KickHold(beats, beatSec: a.beatSec, high: high, at: 3));
        final hits = [
          h,
          if (then != null) KickHit(then * a.beatSec, 1, 0.3, 0.5, step: 5),
        ];
        return ZaagPlan(
          hits,
          const [],
          const [],
          a.beatSec,
          planned: hits,
          blockOn: [for (var i = 0; i < a.bars ~/ 4; i++) i < 1],
          barNotes: [...notes, for (var b = notes.length; b < a.bars; b++) 9],
        );
      }

      List<(double, double?, int)> got(
        HighTone high,
        double beats,
        List<int> notes, {
        Set<int> bars = const {0, 1, 2, 3},
        double? then,
      }) {
        final song = Analysis(
          bpm: a.bpm,
          beats: a.beats,
          downbeat: 0,
          key: a.key,
          barDb: a.barDb,
          barRoots: [...notes, for (var b = notes.length; b < a.bars; b++) 9],
          duration: a.duration,
        );
        final r = regenerateKicks(
          a: song,
          plan: plan(high, beats, notes, then),
          ideas: const [],
          edits: const KickEdits(),
          bars: bars,
          seed: 1,
        );
        return [
          for (final e in r.kicks.hits.values)
            if (e.gen)
              (
                e.pos,
                switch (e.snap!.hold?.beats) {
                  final x? => (x * 100).round() / 100,
                  null => null,
                },
                e.snap!.step + e.semi,
              ),
        ]..sort((x, y) => x.$1.compareTo(y.$1));
      }

      const ring = HighTone.ring;
      // F: cut at the bar, struck again on F. G: the same, on G.
      expect(got(ring, 8, [9, 5, 9, 9]), [(0.0, 4.0, 0), (4.0, 4.0, -4)]);
      expect(got(ring, 8, [9, 7, 9, 9]), [(0.0, 4.0, 0), (4.0, 4.0, -2)]);
      // C: it rings on.
      expect(got(ring, 8, [9, 0, 9, 9]), [(0.0, 8.0, 0)]);
      // Too short for a long one: a plain kick, or none for a last bit.
      expect(got(ring, 5, [9, 5, 9, 9]), [(0.0, 4.0, 0), (4.0, null, -4)]);
      expect(got(ring, 4.25, [9, 5, 9, 9]), [(0.0, 4.0, 0)]);
      // Up to the next kick there.
      expect(got(ring, 8, [9, 5, 9, 9], then: 6).take(2), [
        (0.0, 4.0, 0),
        (4.0, 2.0, -4),
      ]);
      expect(got(ring, 8, [9, 5, 9, 9], then: 4).first, (0.0, 4.0, 0));
      expect(got(ring, 8, [9, 5, 9, 9], then: 4).length, 2);
      // A bar that keeps its kicks gets none.
      expect(got(ring, 8, [9, 5, 9, 9], bars: {0}), [(0.0, 4.0, 0)]);
      // The other long kicks ring on over no other note.
      const none = HighTone.none;
      expect(got(none, 8, [9, 5, 9, 9]), [(0.0, 4.0, 0), (4.0, 4.0, -4)]);
      expect(got(none, 8, [9, 0, 9, 9]), [(0.0, 4.0, 0), (4.0, 4.0, 3)]);
      expect(got(none, 8, [9, 9, 9, 9]), [(0.0, 8.0, 0)]);
    },
  );

  group('Regenerate and the long kicks its bars count on', () {
    // A hand-made plan: a kick per (beat, the beats it is held, its step),
    // on A unless [notes] (the first bars') say otherwise.
    ZaagPlan plan(
      List<(double, double?, int)> kicks, {
      List<int> notes = const [],
      List<Pause> rests = const [],
    }) {
      final hits = [
        for (final (at, long, step) in kicks)
          long == null
              ? KickHit(at * a.beatSec, 1, 0.3, 0.5, step: step)
              : KickHit(
                  at * a.beatSec,
                  1,
                  long * a.beatSec,
                  0.5,
                  step: step,
                ).withHold(KickHold(long, beatSec: a.beatSec)),
      ];
      return ZaagPlan(
        hits,
        const [],
        const [],
        a.beatSec,
        planned: hits,
        pauses: rests,
        blockOn: [for (var i = 0; i < a.bars ~/ 4; i++) i < 4],
        barNotes: [...notes, for (var b = notes.length; b < a.bars; b++) 9],
      );
    }

    // A kick on every beat of bars [from] up to [to].
    List<(double, double?, int)> beats(int from, int to, [int step = 0]) => [
      for (var i = 4 * from; i < 4 * to; i++) (i + 0.0, null, step),
    ];

    double round(double x) => (x * 100).round() / 100;
    List<(double, double?, int)> got(RegenResult r) => [
      for (final e in r.kicks.hits.values)
        if (e.gen)
          (
            round(e.pos),
            switch (e.snap!.hold?.beats) {
              final x? => round(x),
              null => null,
            },
            e.snap!.step + e.semi,
          ),
    ]..sort((x, y) => x.$1.compareTo(y.$1));

    // Copies bars [bars] of [p] into bars [to].
    List<(double, double?, int)> copied(
      ZaagPlan p,
      Set<int> bars, [
      Set<int> to = const {2, 3, 4, 5},
    ]) => got(
      regenerateKicks(
        a: a,
        plan: p,
        ideas: const [],
        edits: const KickEdits(),
        bars: to,
        exact: true,
        seed: 1,
        guides: [
          for (final k in planKicksOf(p, a))
            if (bars.contains(k.bar)) k,
        ],
      ),
    );

    test('copied without it: struck where it rang on', () {
      // Held over two beats of bar 1, which has two kicks of its own.
      final p = plan([(0, 6, 0), (6, null, 0), (7, null, 0), ...beats(2, 8)]);
      expect(copied(p, {1}), [
        for (final b in [2, 3, 4, 5]) ...[
          (4.0 * b, 2.0, 0),
          (4.0 * b + 2, null, 0),
          (4.0 * b + 3, null, 0),
        ],
      ]);
      // With it: once.
      expect(copied(p, {0, 1}), [
        for (final b in [2, 4]) ...[
          (4.0 * b, 6.0, 0),
          (4.0 * b + 6, null, 0),
          (4.0 * b + 7, null, 0),
        ],
      ]);
    });

    test('a bar it rings on over, copied to another note: on that one', () {
      // Bars 2 and 3 are one long kick; bars 4 and 5 are on F.
      const notes = [9, 9, 9, 9, 5, 5, 9, 9];
      final p = plan([
        ...beats(0, 2),
        (8, 8, 0),
        ...beats(4, 6, -4),
        ...beats(6, 8),
      ], notes: notes);
      // (From bar 1 on: bar 4 copies bar 3, with nothing ringing into it.)
      expect(copied(p, {2}, {1, 2, 3, 4, 5}), [
        (4.0, 8.0, 0),
        (8.0, 8.0, 0),
        (16.0, 4.0, -4),
        (20.0, 4.0, -4),
      ]);
    });

    test('a bar that ends on the next one\'s note: moved as its own', () {
      // Bar 1 is on A, and leads to F with more kicks than it has itself.
      final p = plan(
        [
          ...beats(0, 1),
          (4, null, 0),
          for (final x in [6.0, 6.5, 7.0, 7.5]) (x, null, -4),
          ...beats(2, 4, 3),
          ...beats(4, 8),
        ],
        notes: const [9, 9, 0, 0, 9, 9, 9, 9],
      );
      expect(copied(p, {0, 1}, {2, 3}), [
        for (var q = 8; q < 12; q++) (q.toDouble(), null, 3),
        (12.0, null, 3),
        for (final x in [14.0, 14.5, 15.0, 15.5]) (x, null, -1),
      ]);
    });

    test('an idea for its bars alone: struck on the first of them', () {
      final idea = plan([
        ...beats(0, 3),
        (12, 8, 0), // over bars 3 and 4
        for (var b = 5; b < 8; b++) ...[
          (4.0 * b, null, 0),
          (4.0 * b + 1, null, 0),
          (4.0 * b + 2.5, null, 0),
          (4.0 * b + 3.5, null, 0),
        ],
      ]);
      RegenResult make(Set<int> bars) => regenerateKicks(
        a: a,
        plan: plan(beats(0, 8)),
        ideas: [idea],
        edits: const KickEdits(),
        bars: bars,
        seed: 1,
      );
      final block = got(make({4, 5, 6, 7}));
      expect(block.first, (16.0, 4.0, 0));
      expect(block.length, 13);
      // (Bar 3 with it: it rings on from there.)
      final both = got(make({3, 4, 5, 6, 7}));
      expect(both.first, (12.0, 8.0, 0));
      expect(both.length, 13);
    });

    test('struck again: not on the note of a kick marked bad', () {
      final now = plan(
        [...beats(0, 1), ...beats(1, 2, -4), ...beats(2, 4)],
        notes: const [9, 5, 9, 9],
      );
      final bad = planKicksOf(now, a).firstWhere((k) => k.pos == 4);
      final r = regenerateKicks(
        a: a,
        plan: now,
        ideas: [
          plan([(0, 8, 0), ...beats(2, 4)], notes: const [9, 5, 9, 9]),
        ],
        edits: const KickEdits().put(KickEdit(bad.pos, mark: KickMark.bad)),
        bars: const {0, 1},
        seed: 1,
      );
      final all = got(r);
      expect(all.first, (0.0, 4.0, 0));
      expect(all.length, 2);
      expect((all.last.$1, all.last.$2), (4.0, 4.0));
      expect((all.last.$3 - bad.rel) % 12, isNot(0));
      final key = a.keyAt(1);
      expect(
        scaleOf(key.root, key.minor),
        contains((a.key.root + all.last.$3) % 12),
      );
    });

    test('a stop in a copied one: it goes on after it', () {
      final p = plan(
        [(0, 8, 0), ...beats(2, 8)],
        rests: [Pause(11 * a.beatSec, 12 * a.beatSec)],
      );
      // (The stop cuts it: it keeps its length for the next copy.)
      expect(copied(p, {0}), [(8.0, 8.0, 0), (12.0, 4.0, 0), (16.0, 8.0, 0)]);
      // A stop where the kicks come from: those of the bar it answers.
      final r = plan(
        [
          for (final b in [0, 1, 2]) (4.0 * b, null, 0),
          (12, null, 0),
          (14, null, 0),
          for (final b in [4, 5, 6]) (4.0 * b + 1, null, 0),
          (28.5, null, 0),
          ...beats(8, 16),
        ],
        rests: [Pause(30 * a.beatSec, 32 * a.beatSec)],
      );
      final whole = copied(
        r,
        {0, 1, 2, 3, 4, 5, 6, 7},
        {8, 9, 10, 11, 12, 13, 14, 15},
      );
      expect(whole.map((x) => x.$1 - 32), [
        ...[0, 4, 8, 12, 14, 17, 21, 25],
        ...[28.5, 30],
      ]);
      // (One that takes no kick away changes nothing.)
      final s = plan(
        [
          ...beats(0, 3),
          (12, null, 0),
          (13.5, null, 0),
          (15, null, 0),
          ...beats(4, 8),
        ],
        rests: [Pause(15.5 * a.beatSec, 16 * a.beatSec)],
      );
      expect(copied(s, {2, 3}, {4, 5, 6, 7}).map((x) => x.$1 - 16), [
        0,
        1,
        2,
        3,
        4,
        5.5,
        7,
        8,
        9,
        10,
        11,
        12,
        13.5,
        15,
      ]);
      // One in the song alone: the kicks play through.
      final q = plan(
        [(0, 8, 0), ...beats(2, 8)],
        rests: [Pause(11 * a.beatSec, 12 * a.beatSec, cutKicks: false)],
      );
      expect(copied(q, {0}), [(8.0, 8.0, 0), (16.0, 8.0, 0)]);
    });
  });

  test('DJ mode: its intro and outro stay plain', () {
    const dj = DjEdges(8, 72, 80, 72);
    z.options.djMode = true;
    var edges = 0, copies = 0;
    for (var take = 1; take <= 4; take++) {
      for (final exact in [false, true]) {
        open(take, dj);
        void plain(String what) {
          for (final k in c.kicks) {
            if (!dj.edge(k.bar)) continue;
            edges++;
            expect(
              k.hit.hold != null || choppedKick(k.hit),
              isFalse,
              reason: 'take $take, exact $exact, $what: ${k.pos}',
            );
          }
        }

        plain('as made');
        c.followExactly = exact;
        // New kicks for the whole song that follow a long one.
        final k = c.kicks.firstWhere(_sings);
        c
          ..selectKick(k.tick)
          ..markKicks(KickMark.keep)
          ..regenerate(song: true);
        expect(c.edits.kicks.owned.any(dj.edge), isTrue);
        plain('new kicks');
        // And for the intro alone.
        c
          ..undo()
          ..selectKicks(const {})
          ..selectRange(0, 1);
        expect(c.regenBars().every(dj.edge), isTrue);
        c.regenerate();
        expect(c.edits.kicks.owned, isNotEmpty);
        plain('new kicks for the intro');
        c.clearSelection();
        c
          ..undo()
          ..undo();
        // A plain bar the user kept there may be copied over the rest of it.
        if (exact) {
          final its = c.kicks.where((k) => k.bar == 4).toList();
          c
            ..selectKicks([for (final k in its) k.tick])
            ..markKicks(KickMark.keep)
            ..selectKicks(const {})
            ..selectRange(0, 1)
            ..regenerate()
            ..clearSelection();
          expect(c.status, contains('copied from your ${its.length} kept'));
          plain('a plain bar over the intro');
          // (The last bar ends in the stop before the drop.)
          for (var b = 0; b < 7; b++) {
            expect(
              [
                for (final k in c.kicks)
                  if (k.bar == b) k.tick - 4 * kTicksPerBeat * b,
              ],
              [for (final k in its) k.tick - 16 * kTicksPerBeat],
              reason: 'take $take, bar $b',
            );
          }
          c
            ..undo()
            ..undo();
        }
        final drops = c.parts.where((p) => p.kicks).toList();
        expect(drops.length, 2);
        for (final (i, p) in drops.indexed) {
          c.copyKicksToOtherDrops(fallback: p.from);
          copies++;
          plain('copied from ${p.from}');
          // (The drop's phrases, not the plain kicks of its intro.)
          final to = drops[1 - i];
          expect(
            c.kicks.where(
              (k) => _sings(k) && k.bar >= 4 * to.from && k.bar < 4 * to.to,
            ),
            isNotEmpty,
            reason: 'take $take, exact $exact: from ${p.from}',
          );
          c.undo();
        }
      }
    }
    expect(edges, greaterThan(200));
    expect(copies, greaterThan(8));
  });

  test('copied to the other drops: no holes, and the same phrases', () {
    var rung = 0; // bars a long kick rings on over
    for (var take = 1; take <= 8; take++) {
      for (final exact in [false, true]) {
        open(take);
        final was = hole();
        final drops = c.parts.where((p) => p.kicks).toList();
        expect(drops.length, 2);
        final from = 4.0 * 4 * drops[0].from, to = 4.0 * 4 * drops[1].from;
        // The kicks of a drop's first eight bars.
        List<PlanKick> first(double at) => [
          for (final k in c.kicks)
            if (k.pos > at - 0.01 && k.pos < at + 31.99) k,
        ];
        final src = first(from);
        c
          ..followExactly = exact
          ..copyKicksToOtherDrops(fallback: drops[0].from);
        expect(c.edits.kicks.isEmpty, isFalse);
        expect(
          hole(),
          lessThanOrEqualTo(math.max(was, 1.3)),
          reason: 'take $take, exact $exact',
        );
        if (!exact) continue;
        final struck = {for (final k in src) k.bar};
        for (var b = 1; b < 8; b++) {
          if (!struck.contains(src.first.bar + b)) rung++;
        }
        // (A long kick over a chord it doesn't fit is struck again there,
        // and the stops of the other drop take kicks out.)
        final got = [for (final k in first(to)) k.pos - to];
        for (final k in src) {
          final at = k.pos - from, t = kickTimeOf(a, to + at);
          if (c.plan.pauses.any((s) => t > s.start - 0.01 && t < s.end)) {
            continue;
          }
          expect(
            got.any((x) => (x - at).abs() < 0.01),
            isTrue,
            reason: 'take $take: no kick $at beats into the other drop',
          );
        }
        for (final x in got) {
          expect(
            x % 4 < 0.01 || src.any((k) => (k.pos - from - x).abs() < 0.01),
            isTrue,
            reason: 'take $take: a kick $x beats into the other drop',
          );
        }
      }
    }
    expect(rung, greaterThan(3));
  });

  test('a kick moved to another note still sings one of the key', () {
    var changed = 0;
    for (var take = 1; take <= 4; take++) {
      open(take);
      for (final k in c.kicks.where(_sings).take(24).toList()) {
        for (final d in [2, 5]) {
          c.selectKick(k.tick);
          c.nudgeKickNote(d);
          final now = c.kickAt(k.tick)!;
          final h = now.hit.hold!;
          expect(h.high, k.hit.hold!.high);
          // (0: the synth's own choice, the kick's root or fifth.)
          final over = h.at > 0 ? overtoneStep(h.at.round()) : 0;
          final key = a.keyAt(now.bar);
          if (over != 0 && over != 7) {
            expect(
              scaleOf(key.root, key.minor),
              contains((a.key.root + now.rel + over) % 12),
              reason: 'take $take at ${k.pos}, +$d',
            );
          }
          if (h.at != k.hit.hold!.at) changed++;
          c.undo();
        }
        expect(c.kickAt(k.tick)!.hit.hold!.at, k.hit.hold!.at);
      }
    }
    expect(changed, greaterThan(0));
  });

  test(
    'a kick added in a phrase: a plain one, in the octave of the others',
    () {
      var added = 0, byTheSynth = 0;
      for (var take = 1; take <= 12; take++) {
        open(take);
        for (final k in c.kicks.where(_alone).take(3).toList()) {
          // Right on top of the synth: the kicks around it are what it is
          // like.
          final n = c.kicks.length;
          if (!c.addKickAt(kickTimeOf(a, k.pos + 0.5))) continue;
          byTheSynth++;
          expect(c.kicks.length, n + 1);
          final now = c.kickAt(tickOf(k.pos + 0.5))!;
          expect(now.hit.hold, isNull);
          expect(now.hit.hp, 0);
          expect(now.hit.duck, greaterThan(0));
          c.undo();
        }
        for (final k in c.kicks.where((k) => _sings(k) && !_alone(k)).take(6)) {
          final at = k.pos + k.hit.hold!.beats - 0.5;
          if (at.floor() ~/ 4 != k.bar) continue;
          if (!c.addKickAt(kickTimeOf(a, at))) continue;
          added++;
          final now = c.kickAt(tickOf(at))!;
          expect(now.hit.low, isTrue);
          double semis(KickHit h) => kickSemis(
            kickPc: kSynthKickPc,
            notePc: (a.key.root + h.step) % 12,
            pitchShift: 0,
            h: h,
            homePc: a.key.root,
          );
          expect((semis(now.hit) - semis(k.hit)).abs(), lessThan(6.6));
          c.undo();
        }
      }
      expect(added, greaterThan(10));
      expect(byTheSynth, greaterThan(3));
    },
  );

  test('the synth on its own stays one when it is made longer or shorter', () {
    var n = 0;
    for (var take = 1; take <= 12 && n < 5; take++) {
      open(take);
      for (final k in c.kicks.where(_alone).take(2).toList()) {
        for (final d in [0.5, -0.25]) {
          c.selectKick(k.tick);
          c.setHold(growl: HoldGrowl.half);
          c.resizeKicks(d);
          final now = c.kickAt(k.tick)!;
          expect(_sings(now), isTrue, reason: '$d');
          // (To the nearest 16th.)
          expect(now.hit.hold!.beats, closeTo(k.hit.hold!.beats + d, 0.13));
          expect(now.hit.hp, k.hit.hp);
          expect(now.hit.duck, 0);
          c
            ..undo()
            ..undo();
        }
        n++;
      }
    }
    expect(n, greaterThan(3));
  });

  test('a long kick that stutters out is not one that fades', () {
    final k = c.kicks.firstWhere((k) => _sings(k) && !_alone(k));
    c.selectKick(k.tick);
    int fades() => c.fadingHolds.where((x) => x.tick == k.tick).length;
    for (final (end, n) in [
      (HoldEnd.fade, 1),
      (HoldEnd.dive, 1),
      (HoldEnd.stutter, 0),
      (HoldEnd.cut, 0),
    ]) {
      c.setHold(end: end);
      expect(fades(), n, reason: end.name);
    }
  });

  test('its octave is saved with a kick; files from before read as before', () {
    final k = c.kicks.firstWhere((k) => _sings(k) && !_alone(k));
    final snap = KickSnap.of(k.planned);
    expect(snap.low, isTrue);
    final j = jsonDecode(jsonEncode(snap.toJson())) as List;
    final back = KickSnap.fromJson(j)!;
    expect((back.low, back.lift), (true, snap.lift));
    expect(back.hold!.high, snap.hold!.high);
    expect(back.hold!.at, snap.hold!.at);
    for (final (v, lift, low) in [
      (0, false, false),
      (1, true, false),
      (2, false, true),
      (3, true, true),
    ]) {
      final x = KickSnap.fromJson([...j.take(11), v])!;
      expect((x.lift, x.low), (lift, low));
      expect(x.toJson()[11], v);
    }
    // And with the edits of a song.
    c.selectKick(k.tick);
    c.markKicks(KickMark.keep);
    final again = ZaagEdits.fromJson(
      jsonDecode(jsonEncode(z.edits!.toJson())) as Map,
    );
    expect(again.kicks.at(k.tick)!.snap!.low, isTrue);
  });

  test('a click plays the octave the render plays', () async {
    final p = ZaagHitPreview(z);
    double at(Float32List x, double hz) {
      const sr = ZaagHitPreview.outRate;
      var re = 0.0, im = 0.0;
      final from = (0.12 * sr).round(), n = (0.25 * sr).round();
      for (var i = 0; i < n; i++) {
        final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
        final v = w * (x[2 * (from + i)] + x[2 * (from + i) + 1]);
        re += v * math.cos(2 * math.pi * hz * i / sr);
        im += v * math.sin(2 * math.pi * hz * i / sr);
      }
      return math.sqrt(re * re + im * im);
    }

    // D under a home on A: D2 for a kick of its own, D1 in a phrase around a
    // long kick, and the long kick itself.
    const d1 = 36.708, d2 = 73.416;
    final r = c.result!;
    final own = (await p.hit(r, a, const KickHit(1, 1, 0.4, 0.5, step: 5)))!;
    expect(at(own, d2), greaterThan(4 * at(own, d1)));
    final low = (await p.hit(
      r,
      a,
      const KickHit(1, 1, 0.4, 0.5, step: 5, low: true),
    ))!;
    expect(at(low, d1), greaterThan(1.5 * at(low, d2)));
    final held = (await p.hit(
      r,
      a,
      const KickHit(
        1,
        1,
        0.8,
        0.5,
        step: 5,
        low: true,
      ).withHold(const KickHold(2, beatSec: 0.4, high: HighTone.ring)),
    ))!;
    expect(at(held, d1), greaterThan(1.5 * at(held, d2)));
  });
}

/// Whether the song in [bar] takes the note of long kick [k].
bool kickFits(Analysis a, int bar, PlanKick k) =>
    kickFit(a, bar, (a.key.root + k.rel) % 12) >= kRingOnFit;
