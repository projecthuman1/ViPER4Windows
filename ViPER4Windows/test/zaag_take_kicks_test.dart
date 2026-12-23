// What the user plays on the keyboard as kicks: how a take lands (on the
// beat, in the key, short or held), that it plays anywhere in the song and
// alone in its bars, and the kicks "Re-create" makes from it.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_take_kicks.dart';

Analysis _song({double bpm = 150}) {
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

int _mod(int x) => (x % 12 + 12) % 12;

void main() {
  final a = _song();
  final o = ZaagOptions();
  ZaagPlan plan(ZaagEdits? e, [ZaagOptions? op]) =>
      planKicks(a, 1, op ?? o, edits: e);
  final base = plan(null);
  final empty = ZaagEdits.empty('song', a.bars ~/ 4);
  final drop = 4 * base.blockOn.indexOf(true);

  ZaagEdits withTake(Take t, [ZaagEdits? on]) {
    final e = on ?? empty;
    var k = e.kicks;
    for (final x in landKicks(a: a, plan: base, take: t, shiftAt: e.shiftAt)) {
      k = k.put(x);
    }
    final (from, to) = t.bars;
    return e
        .withTakes([...e.takes, t])
        .withKicks(
          k.withPlayed({
            ...k.played,
            if (t.alone)
              for (var b = from; b < to; b++) b,
          }),
        );
  }

  List<PlanKick> inBars(ZaagPlan p, int from, int to) => [
    for (final k in planKicksOf(p, a))
      if (k.pos > 4 * from - 0.05 && k.pos < 4 * to - 0.05) k,
  ];

  Take take(
    List<TakeNote> n, {
    int id = 1,
    bool alone = true,
    TakeTidy? tidy,
  }) => Take(
    id: id,
    kind: TakeKind.kicks,
    notes: n,
    alone: alone,
    tidy: tidy ?? TakeTidy.tight,
  );

  // Two bars: three taps and a long one, then two long ones.
  List<TakeNote> riff(int bar) => [
    TakeNote(4.0 * bar + 0.03, 0.2, 33),
    TakeNote(4.0 * bar + 0.98, 0.2, 33),
    TakeNote(4.0 * bar + 1.52, 0.15, 36),
    TakeNote(4.0 * bar + 2.04, 1.7, 33),
    TakeNote(4.0 * bar + 4.0, 1.9, 33),
    TakeNote(4.0 * bar + 6.02, 1.6, 28),
  ];

  test('a take is saved with the edits, and edits without one as before', () {
    final e = withTake(take(riff(drop + 4)));
    final back = ZaagEdits.fromJson(jsonDecode(jsonEncode(e.toJson())) as Map);
    expect(jsonEncode(back.toJson()), jsonEncode(e.toJson()));
    expect(back.takes.single.notes, hasLength(6));
    expect(back.kicks.played, {drop + 4, drop + 5});
    expect(back.kicks.hits.values.every((x) => x.take == 1), isTrue);
    expect(empty.toJson().containsKey('takes'), isFalse);
    expect(const KickEdits().toJson().containsKey('play'), isFalse);
  });

  test('taps are short kicks, held keys long ones, on the beat', () {
    final p = plan(withTake(take(riff(drop + 4))));
    final k = inBars(p, drop + 4, drop + 6);
    expect(
      [for (final x in k) x.pos - 4 * (drop + 4)],
      [
        for (final v in const [0, 1, 1.5, 2, 4, 6]) closeTo(v, 1e-6),
      ],
    );
    expect(
      [for (final x in k) x.planned.hold != null],
      [false, false, false, true, true, true],
    );
    expect(k[3].planned.hold!.beats, closeTo(1.75, 0.01));
    // The keys' own notes: A, A, C, A, A, E.
    expect([for (final x in k) _mod(a.key.root + x.rel)], [9, 9, 0, 9, 9, 4]);
    // Everything else is as it was.
    String of(ZaagPlan p, int from, int to) => [
      for (final x in inBars(p, from, to))
        '${x.tick} ${x.rel} ${x.planned.gain} ${x.hit.maxLen.toStringAsFixed(3)}',
    ].join(',');
    expect(of(p, 0, drop + 3), of(base, 0, drop + 3));
    expect(of(p, drop + 6, a.bars), of(base, drop + 6, a.bars));
  });

  test('as I played it keeps the times, a little goes half way', () {
    final n = [TakeNote(4.0 * drop + 1.1, 0.2, 33)];
    double at(TakeTidy t) => landKicks(
      a: a,
      plan: base,
      take: take(n, tidy: t),
    ).single.pos;
    expect(at(TakeTidy.off), closeTo(4.0 * drop + 1.1, 1e-9));
    expect(at(TakeTidy.gentle), closeTo(4.0 * drop + 1.05, 1e-9));
    expect(at(TakeTidy.tight), closeTo(4.0 * drop + 1.0, 1e-9));
  });

  test('it plays in a quiet part too, and over a stop', () {
    final quiet = base.blockOn.lastIndexOf(false, 14) * 4;
    final e = withTake(
      take([TakeNote(4.0 * quiet, 0.2, 33), TakeNote(4.0 * quiet + 1, 3, 33)]),
    );
    final p = plan(e);
    expect(p.blockOn, base.blockOn);
    final k = inBars(p, quiet, quiet + 1);
    expect(k, hasLength(2));
    expect(k.last.hit.maxLen, closeTo(3 * a.beatSec, 0.02));

    final stop = base.pauses.firstWhere((x) => x.cutKicks);
    final at = (kickPosOf(a, stop.start) + 0.25).ceilToDouble();
    final s = plan(withTake(take([TakeNote(at - 0.5, 3, 33)])));
    final held = planKicksOf(s, a).firstWhere((x) => x.pos == at - 0.5);
    expect(held.hit.maxLen, closeTo(3 * a.beatSec, 0.02));
  });

  test('with the kicks that are there: both play', () {
    final e = withTake(
      take([TakeNote(4.0 * (drop + 4) + 0.75, 0.2, 33)], alone: false),
    );
    final n = inBars(base, drop + 4, drop + 5).length;
    expect(
      inBars(plan(e), drop + 4, drop + 5).length,
      inInclusiveRange(n, n + 1),
    );
    expect(e.kicks.played, isEmpty);
  });

  test('a kept note stays put whatever the part is pitched to', () {
    final e = empty.withPitch(3);
    final p = plan(withTake(take(riff(drop + 4)), e));
    final k = inBars(p, drop + 4, drop + 6);
    expect(
      [
        for (final x in k)
          _mod(a.key.root + x.hit.step + x.hit.rise + x.hit.shift),
      ],
      [9, 9, 0, 9, 9, 4],
    );
  });

  test('off-key keys go to the key, unless they may not', () {
    final n = [TakeNote(4.0 * drop, 0.2, 34)]; // A#
    int pc(bool inKey) {
      final k = landKicks(
        a: a,
        plan: base,
        take: Take(id: 1, kind: TakeKind.kicks, notes: n, inKey: inKey),
      ).single;
      return _mod(a.key.root + k.snap!.note + k.semi);
    }

    expect(pc(true), 9);
    expect(pc(false), 10);
  });

  group('Re-create', () {
    RecreatedKicks make(
      ZaagEdits e,
      RecreateHow how, {
      int seed = 1,
      Set<int>? bars,
      ZaagPlan? on,
    }) => recreateKicks(
      a: a,
      base: on ?? base,
      edits: e.kicks,
      phrases: kickPhrases(
        a,
        base,
        e.kicks.hits.values.where((x) => x.take > 0),
      ),
      bars: bars ?? {for (var b = 0; b < a.bars; b++) b},
      keep: e.kicks.played,
      how: how,
      seed: seed,
    );

    test('just like I played it: the same figure on every chord', () {
      final e = withTake(take(riff(drop + 4)));
      final r = make(e, RecreateHow.exact);
      final p = plan(e.withKicks(r.kicks));
      List<String> fig(int bar) => [
        for (final k in inBars(p, bar, bar + 2))
          if (k.planned.hold == null)
            's${k.tick - 48 * 4 * bar}'
          else
            'l${k.tick - 48 * 4 * bar}',
      ];
      var same = 0, all = 0;
      for (var b = drop; b + 2 <= drop + 32; b += 2) {
        if (b == drop + 4) continue;
        all++;
        if (fig(b).join() == fig(drop + 4).join()) same++;
      }
      // (All but where the drop rests.)
      expect(same / all, greaterThan(0.7));
      // Every note is in the key.
      final sc = scaleOf(9, true);
      for (final k in planKicksOf(p, a)) {
        if (r.bars.contains(k.bar)) {
          expect(sc, contains(_mod(a.key.root + k.rel)), reason: '$k ${k.pos}');
        }
      }
      // Again: the same.
      expect(
        jsonEncode(make(e, RecreateHow.exact, seed: 9).kicks.toJson()),
        jsonEncode(r.kicks.toJson()),
      );
    });

    test('what the user played stays, bars outside the choice too', () {
      final e = withTake(take(riff(drop + 4)));
      final bars = {for (var b = drop; b < drop + 8; b++) b};
      final r = make(e, RecreateHow.close, bars: bars);
      expect(r.bars, bars.difference({drop + 4, drop + 5}));
      for (final x in e.kicks.hits.entries) {
        expect(r.kicks.hits[x.key], same(x.value));
      }
      final p = plan(e.withKicks(r.kicks)), was = plan(e);
      String of(ZaagPlan p, int from, int to) =>
          [for (final x in inBars(p, from, to)) '${x.tick} ${x.rel}'].join(',');
      expect(of(p, drop + 8, a.bars), of(was, drop + 8, a.bars));
      expect(of(p, 0, drop - 1), of(was, 0, drop - 1));
    });

    test('inspired by it: recognisable, another one with every press', () {
      final e = withTake(take(riff(drop + 4)));
      Set<int> ticks(ZaagPlan p, int bar) => {
        for (final k in inBars(p, bar, bar + 1)) k.tick - 48 * 4 * bar,
      };
      final seen = <String>{};
      for (final how in [RecreateHow.close, RecreateHow.free]) {
        for (var seed = 0; seed < 40; seed++) {
          final r = make(e, how, seed: seed);
          seen.add('$how ${jsonEncode(r.kicks.toJson())}');
          final p = plan(e.withKicks(r.kicks));
          var sim = 0.0, n = 0;
          for (final b in r.bars) {
            final x = ticks(p, b), y = ticks(p, drop + 4 + b % 2);
            if (x.isEmpty) continue;
            sim += x.intersection(y).length / x.union(y).length;
            n++;
          }
          expect(
            sim / n,
            greaterThan(how == RecreateHow.close ? 0.65 : 0.4),
            reason: '$how $seed',
          );
          // No kick on top of another, none too long, nothing off the key.
          final ks = planKicksOf(p, a);
          for (var i = 0; i + 1 < ks.length; i++) {
            if (!r.bars.contains(ks[i].bar)) continue;
            expect(ks[i + 1].pos - ks[i].pos, greaterThan(0.1));
            expect(ks[i].hit.maxLen, lessThan(16.1 * a.beatSec));
          }
        }
      }
      expect(seen, hasLength(80));
    });

    test('from one tap, from many takes, from odd lengths', () {
      final rnd = math.Random(4);
      for (var i = 0; i < 60; i++) {
        var e = empty;
        final takes = 1 + rnd.nextInt(3);
        for (var t = 0; t < takes; t++) {
          final at = 4.0 * (drop + rnd.nextInt(24));
          final n = i == 0 ? 1 : 1 + rnd.nextInt(40);
          var pos = at;
          e = withTake(
            take([
              for (var j = 0; j < n; j++)
                () {
                  final x = TakeNote(
                    pos,
                    rnd.nextDouble() * (rnd.nextBool() ? 0.3 : 6),
                    rnd.nextInt(5) == 0 ? kSongNote : 26 + rnd.nextInt(12),
                  );
                  pos += 0.1 + rnd.nextDouble() * 1.5;
                  return x;
                }(),
            ], id: t + 1),
            e,
          );
        }
        for (final how in RecreateHow.values) {
          final r = make(e, how, seed: i);
          final p = plan(e.withKicks(r.kicks));
          expect(p.hits, isNotEmpty);
          for (final k in p.hits) {
            expect(k.maxLen, greaterThan(0));
          }
        }
      }
    });

    test('pressing it again leaves nothing of the last one', () {
      final e = withTake(take(riff(drop + 4)));
      final once = make(e, RecreateHow.free, seed: 3);
      final twice = make(
        e.withKicks(make(e, RecreateHow.free, seed: 8).kicks),
        RecreateHow.free,
        seed: 3,
      );
      expect(jsonEncode(twice.kicks.toJson()), jsonEncode(once.kicks.toJson()));
    });
  });
}
