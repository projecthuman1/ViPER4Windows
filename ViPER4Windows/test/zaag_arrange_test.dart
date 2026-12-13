// Breaks and drops on the song's own section changes: a break that starts
// where the song falls back, or ends where it lifts, wins over an equally
// good one elsewhere. Songs without clear steps arrange as before.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';

import 'zaag_golden_test.dart' show goldenSongs;
import 'zaag_plan_checks.dart';

String pattern(List<bool> on) => [for (final b in on) b ? '#' : '.'].join();

void main() {
  // 0.3 s beats: 4-block intro, drops of 4 to 8 blocks, 4-block breaks
  // (Built) or 2-block ones (Tight).
  final built = StructureShape.of(ZaagOptions(), 0.3);
  final tight = StructureShape.of(ZaagOptions(structure: Structure.tight), 0.3);
  final whole = StructureShape.of(
    ZaagOptions()..amount = KickAmount.whole,
    0.3,
  );
  List<bool> allOn(int n) => List.filled(n, true);

  test('the drop comes in where the song lifts', () {
    // A part 3 dB quieter at blocks 6-11 that lifts at 12. Before, the
    // break went on 12-15 (equally quiet on average, nearer the even
    // split), so the drop came in 4 blocks after the lift.
    final score = [for (var i = 0; i < 24; i++) i >= 6 && i < 12 ? -3.0 : 0.0];
    final now = pattern(arrangeBlocks(allOn(24), score, built).on);
    expect(now, '....####....####..####..');
    expect(now.substring(8, 12), '....', reason: 'break on 8-11');
    expect(now[12], '#', reason: 'drop on the lift');
    expect(pattern(_oldArrange(allOn(24), score, built).on), isNot(now));
  });

  test('a break on a dip covers it, and the drop comes in on the lift', () {
    // A 6 dB dip at 10-11, loud again at 12. The break grid only allows
    // breaks starting on even blocks after the intro (4 blocks long on
    // Built). A lift into the drop counts twice what a fall into the
    // break does: the break takes the dip and ends where the song lifts.
    final score = [for (var i = 0; i < 24; i++) i >= 10 && i < 12 ? -6.0 : 0.0];
    final on = arrangeBlocks(allOn(24), score, built).on;
    expect(on[7], isTrue);
    expect(on.sublist(8, 12), everyElement(isFalse));
    expect(on[12], isTrue, reason: 'drop on the lift');
  });

  test('without clear steps, it arranges exactly as before', () {
    final r = math.Random(7);
    var skipped = 0, lifted = 0, quiet = 0;
    for (var t = 0; t < 500; t++) {
      final (:score, :input, :locks) = _randomCase(r, t);
      final s = [built, tight, whole][t % 3];
      final now = arrangeBlocks(input, score, s, locks: locks);
      final old = _oldArrange(input, score, s, locks: locks);
      if (pattern(now.on) != pattern(old.on) ||
          now.introForced != old.introForced) {
        // A slow drift can still make a lift or a quiet stretch the drops
        // follow (see the lift tests).
        if (_liftCase(score, s)) {
          lifted++;
          continue;
        }
        // Or a drop on the quietest block moved off it (see
        // moveOffQuietest).
        final moved = [...old.on];
        if (moveOffQuietest(
              moved,
              score,
              s,
              (k) => k < locks.length && locks[k] != null,
            ) &&
            pattern(moved) == pattern(now.on)) {
          quiet++;
          continue;
        }
        // Otherwise only where the old split put a break on loud music (or
        // one at least as loud as the drop after it).
        final hi = hiScore(score);
        expect(
          _breaks(
            old.on,
          ).any((b) => splitPenalty(score, b.g0, b.g1 - b.g0, hi) > 0),
          isTrue,
          reason:
              'case $t moved without a loud break: $score\n'
              '${pattern(old.on)}\n${pattern(now.on)}',
        );
        skipped++;
      }
    }
    // ignore: avoid_print
    print(
      'moved by the loud-break rule: $skipped of 500, by a lift: $lifted, '
      'off the quietest block: $quiet',
    );
    expect(skipped, lessThan(150));
  });

  group('drops start where the song lifts', () {
    test('the first drop moves on to a lift within two blocks', () {
      // A quiet intro of its own (0-3), a half-loud lead-in (4-5), the
      // drop at 6: the kicks came in at 4, over the lead-in.
      final score = [
        for (var i = 0; i < 24; i++)
          i < 4
              ? -10.0
              : i < 6
              ? -5.0
              : 0.0,
      ];
      final r = arrangeBlocks(allOn(24), score, built);
      expect(r.on.indexOf(true), 6);
      expect(r.introForced, isTrue);
      expect(_oldArrange(allOn(24), score, built).on.indexOf(true), 4);
    });

    test('a later drop starts on the lift, its first block goes to the '
        'build', () {
      // The song's own break at 10-11, a half-loud block at 12, loud again
      // from 13.
      final score = [
        for (var i = 0; i < 24; i++)
          i == 10 || i == 11
              ? -6.0
              : i == 12
              ? -3.0
              : 0.0,
      ];
      final input = [for (var i = 0; i < 24; i++) i != 10 && i != 11];
      final on = arrangeBlocks(input, score, built).on;
      expect(on.sublist(10, 13), everyElement(isFalse));
      expect(on[13], isTrue);
      expect(_oldArrange(input, score, built).on[12], isTrue);
      // Not when the drop after it would be too short.
      final short = [for (var i = 0; i < 24; i++) i < 10 || i == 12 || i == 13];
      expect(arrangeBlocks(short, score, built).on[12], isTrue);
    });

    test('a lift makes a break at most breakLen + 1, once per drop', () {
      // A 2-block break (8-9), then a steady climb over three blocks: the
      // rule may take the drop's first block (a 3-block break), not two.
      const s = StructureShape(
        intro: 2,
        maxDrop: 8,
        minDrop: 4,
        breakLen: 2,
        outro: 0,
        whole: false,
      );
      final score = <double>[
        for (var i = 0; i < 8; i++) 20,
        10,
        10,
        12.5,
        15,
        17.5,
        for (var i = 13; i < 22; i++) 20,
      ];
      final input = [for (var i = 0; i < score.length; i++) i < 8 || i > 9];
      final on = arrangeBlocks(input, score, s).on;
      var run = 0, longest = 0;
      for (var i = on.indexOf(true); i < on.length; i++) {
        run = on[i] ? 0 : run + 1;
        longest = math.max(longest, run);
      }
      expect(longest, lessThanOrEqualTo(s.breakLen + 1), reason: pattern(on));
      expect(on[11], isTrue, reason: pattern(on));
    });

    test('a pinned block never moves for a lift', () {
      final score = [
        for (var i = 0; i < 24; i++)
          i < 4
              ? -10.0
              : i < 6
              ? -5.0
              : 0.0,
      ];
      final locks = <bool?>[for (var i = 0; i < 24; i++) i == 5 ? true : null];
      final on = arrangeBlocks(allOn(24), score, built, locks: locks).on;
      expect(on[5], isTrue);
    });

    test('"Whole song" also frees a quieter stretch that dips deep', () {
      // 5, 9 and 5 under: no two blocks 8 under, but 6.3 under on average.
      // 12 blocks: one drop after the intro, no break made.
      final score = [
        for (var i = 0; i < 12; i++)
          i == 7
              ? -9.0
              : i == 6 || i == 8
              ? -5.0
              : 0.0,
      ];
      final on = arrangeBlocks(allOn(12), score, whole).on;
      expect(on.sublist(6, 9), everyElement(isFalse));
      expect(
        _oldArrange(allOn(12), score, whole).on.sublist(6, 9),
        everyElement(isTrue),
      );
      // A stretch that never dips under 8 stays.
      final mild = [for (final v in score) v == -9.0 ? -7.0 : v];
      expect(
        arrangeBlocks(allOn(12), mild, whole).on.sublist(6, 9),
        everyElement(isTrue),
      );
    });
  });

  test('Rechnung: the break goes on the song\'s own dip, not on 1:39', () {
    final o = preset('Slowtempo');
    final on = arrangeBlocks(
      chooseKickBlocks(rechnungBlocks, o.amount),
      rechnungBlocks,
      StructureShape.of(o, 60 / 128.04),
    ).on;
    // Drop 1 on 8-10, the dip at 11 is the break (the build fills it),
    // drop 2 from the biggest drop at 12, the song's own break 18-22.
    expect(pattern(on), '........###.######.....####.');
    expect(on[11], isFalse, reason: 'the dip break survives step 5');
    expect(on[10], isTrue);
    // Before: the break went on 12-13, the loudest blocks.
    expect(
      pattern(
        _oldArrange(
          chooseKickBlocks(rechnungBlocks, o.amount),
          rechnungBlocks,
          StructureShape.of(o, 60 / 128.04),
        ).on,
      ).substring(12, 14),
      '..',
    );
  });

  test('for every song: carved breaks are quiet or known to be loud', () {
    final r = math.Random(7);
    final songs = <String, List<double>>{
      for (var t = 0; t < 500; t++) 'random $t': _randomCase(r, t).score,
      for (final e in goldenSongs.entries) e.key: blockScores(e.value),
    };
    // On near-flat random songs many breaks are as loud as the drop after
    // them (nothing quieter exists): those must be known loud breaks,
    // which get the filter-down so the drop still hits harder.
    var breaks = 0, asLoud = 0;
    final unhandled = <String>[];
    for (final MapEntry(key: name, value: score) in songs.entries) {
      final hi = hiScore(score);
      for (final structure in [Structure.built, Structure.tight]) {
        for (final amount in [KickAmount.auto, KickAmount.whole]) {
          for (final bs in [60 / 100, 60 / 128, 60 / 174]) {
            final o = ZaagOptions(structure: structure, amount: amount);
            final input = chooseKickBlocks(score, amount);
            final on = arrangeBlocks(input, score, StructureShape.of(o, bs)).on;
            final loud = loudBreakBlocks(on, score);
            for (final b in _breaks(on)) {
              final span = score.sublist(b.g0, b.g1);
              // Carved: the planner took the kicks off (not a gap in the
              // song's own loud parts, not a "Whole song" breakdown).
              if (!input.sublist(b.g0, b.g1).every((x) => x)) continue;
              if (amount == KickAmount.whole && span.every((x) => x < hi - 8)) {
                continue;
              }
              breaks++;
              final mean = span.reduce((x, y) => x + y) / span.length;
              final why = '$name $structure $amount $bs ${pattern(on)} $b';
              expect(mean < hi - 1 || loud.contains(b), isTrue, reason: why);
              final next = b.g1 + 1 < score.length && on[b.g1 + 1]
                  ? (score[b.g1] + score[b.g1 + 1]) / 2
                  : score[b.g1];
              if (mean < next) continue;
              asLoud++;
              if (!loud.contains(b)) unhandled.add(why);
            }
          }
        }
      }
    }
    // ignore: avoid_print
    print(
      '$breaks carved breaks, $asLoud at least as loud as the drop after '
      'them, ${unhandled.length} of those not a known loud break:\n'
      '${unhandled.join('\n')}',
    );
    expect(breaks, greaterThan(1000));
    expect(unhandled.length, lessThanOrEqualTo(breaks * 0.05));
    // Ordinary and real songs: none.
    expect(unhandled.where((u) => !u.startsWith('random')), isEmpty);
  });

  test('a loud plateau breaks on its quieter block, not the even split', () {
    // 14 loud blocks after a quiet intro, one 3 units quieter at 9.
    final score = [
      ...List.filled(4, -40.0),
      for (var k = 4; k < 18; k++) k == 9 ? -23.0 : -20.0,
      ...List.filled(2, -40.0),
    ];
    for (final bs in [0.3, 60 / 128, 60 / 174]) {
      final s = StructureShape.of(ZaagOptions(), bs);
      final on = arrangeBlocks(
        chooseKickBlocks(score, KickAmount.auto),
        score,
        s,
      ).on;
      expect(on[9], isFalse, reason: '${pattern(on)} at $bs');
      expect(on.sublist(4, 18).where((b) => b).length, greaterThan(8));
    }
  });

  test('drop and break length options', () {
    for (final (bpm, auto, tightAuto) in [
      (128.0, (6, 2), (2, 2)),
      (200.0, (8, 4), (4, 2)),
    ]) {
      final bs = 60 / bpm;
      StructureShape of(DropLength d, BreakLength b, {bool t = false}) =>
          StructureShape.of(
            ZaagOptions(
              structure: t ? Structure.tight : Structure.built,
              dropLen: d,
              breakLen: b,
            ),
            bs,
          );
      // Auto: today's numbers (Built and Tight).
      final a = of(DropLength.auto, BreakLength.auto);
      expect((a.maxDrop, a.breakLen), auto, reason: '$bpm');
      final at = of(DropLength.auto, BreakLength.auto, t: true);
      expect((at.maxDrop, at.breakLen), tightAuto, reason: '$bpm tight');
      final b = 16 * bs;
      int ev(double sec, int pairs) =>
          2 * (sec / (2 * b)).round().clamp(1, pairs);
      expect(
        of(DropLength.short, BreakLength.auto).maxDrop,
        math.max(ev(20, 4), 4),
      );
      expect(of(DropLength.long, BreakLength.auto).maxDrop, ev(54, 4));
      expect(of(DropLength.auto, BreakLength.short).breakLen, ev(12, 2));
      expect(of(DropLength.auto, BreakLength.long).breakLen, ev(30, 3));
      // Tight with a long drop is long.
      expect(of(DropLength.long, BreakLength.auto, t: true).maxDrop, ev(54, 4));
    }
    // Short is about 16 bars (4 blocks) on the slow presets too (Downtempo
    // 90, Zaag bounce 100, Slowtempo 115 BPM), where 20 s rounds to 8 bars,
    // and at 128; Tight and Built, short or auto breaks.
    for (final bpm in [90.0, 100.0, 115.0, 128.0, 165.0]) {
      for (final t in Structure.values.where((x) => x != Structure.off)) {
        for (final b in BreakLength.values) {
          final s = StructureShape.of(
            ZaagOptions(structure: t, dropLen: DropLength.short, breakLen: b),
            60 / bpm,
          );
          expect(s.maxDrop, 4, reason: '$bpm $t $b');
        }
      }
    }
    // A flat 10-block run at those tempos: two 16-bar drops (before:
    // 8-bar ones).
    final flat = [
      ...List.filled(2, -40.0),
      ...List.filled(10, -20.0),
      ...List.filled(2, -40.0),
    ];
    for (final bpm in [90.0, 100.0, 115.0]) {
      final s = StructureShape.of(
        ZaagOptions(dropLen: DropLength.short),
        60 / bpm,
      );
      final on = arrangeBlocks(
        chooseKickBlocks(flat, KickAmount.auto),
        flat,
        s,
      ).on;
      expect(pattern(on), '..####..####..', reason: '$bpm');
    }
  });

  test('pins never move, steps or not, dips and loud plateaus too', () {
    final r = math.Random(11);
    for (var t = 0; t < 500; t++) {
      final n = 8 + r.nextInt(40);
      // Steps; a loud plateau with one-block dips (the dip try) after a
      // quiet intro; the Rechnung blocks.
      final score = switch (t % 3) {
        0 => [for (var k = 0; k < n; k++) -20.0 + r.nextInt(5) * 3.0],
        1 => [
          for (var k = 0; k < n; k++)
            k < 4
                ? -40.0
                : r.nextInt(6) == 0
                ? -23.0
                : -20.0 + r.nextDouble(),
        ],
        _ => [for (var k = 0; k < n; k++) rechnungBlocks[k % 28]],
      };
      final locks = [
        for (var k = 0; k < n; k++) r.nextInt(5) == 0 ? r.nextBool() : null,
      ];
      for (final s in [built, tight, whole]) {
        final on = arrangeBlocks(allOn(n), score, s, locks: locks).on;
        for (var k = 0; k < n; k++) {
          if (locks[k] case final pin?) {
            expect(on[k], pin, reason: 'case $t block $k');
          }
        }
      }
    }
  });

  group('arrangement dice', _diceTests);
  group('drops on the chorus (G1)', _chorusTests);
}

/// The dice of take [take] at [level] (as [StructureDice.forTake] makes
/// them, for a made-up song).
StructureDice _dice(Randomize level, int take) =>
    StructureDice(level, runSeed(0x5EED ^ 0x51A7E5, take, 0));

/// Length of the first kick run.
int _firstLen(List<bool> on) {
  final f = on.indexOf(true);
  if (f < 0) return 0;
  var e = f;
  while (e < on.length && on[e]) {
    e++;
  }
  return e - f;
}

/// 4 quiet blocks, [loud] loud ones that wave by a few dB (so several
/// places are about as good for a break; [wave]: dB under the top, per
/// block), 2 quiet ones.
List<double> _plateau(
  int loud, {
  List<int> wave = const [0, 3, 1, 4, 2, 5, 0],
}) => [
  ...List.filled(4, -40.0),
  for (var k = 0; k < loud; k++) -20.0 - wave[k % wave.length],
  ...List.filled(2, -40.0),
];

// The 14-block loud plateau with one quieter block (see above).
final _plateau14 = [
  ...List.filled(4, -40.0),
  for (var k = 4; k < 18; k++) k == 9 ? -23.0 : -20.0,
  ...List.filled(2, -40.0),
];

void _diceTests() {
  const levels = [Randomize.some, Randomize.lots];
  final natural = ZaagOptions()..ending = Ending.natural;
  final shapes = {
    'built 0.3': StructureShape.of(ZaagOptions(), 0.3),
    'tight 0.3': StructureShape.of(
      ZaagOptions(structure: Structure.tight),
      0.3,
    ),
    'natural 0.3': StructureShape.of(natural, 0.3),
    'natural 128': StructureShape.of(natural, 60 / 128),
    'slow 128': StructureShape.of(preset('Slowtempo'), 60 / 128.04),
    'long 174': StructureShape.of(
      ZaagOptions()..dropLen = DropLength.long,
      60 / 174,
    ),
  };
  // Random songs (with and without steps), the plateaus and Rechnung.
  final songs = <({String name, List<double> score, List<bool?> locks})>[
    (name: 'rechnung', score: rechnungBlocks, locks: const []),
    (name: 'plateau14', score: _plateau14, locks: const []),
    (name: 'plateau40', score: _plateau(34), locks: const []),
  ];
  final r = math.Random(5);
  for (var t = 0; t < 40; t++) {
    final c = _randomCase(r, t);
    songs.add((name: 'random $t', score: c.score, locks: c.locks));
  }
  List<bool> inputOf(List<double> score) =>
      chooseKickBlocks(score, KickAmount.auto);

  test('Off and take 0 arrange as without dice', () {
    final a = steadySong(150, List.filled(4 * rechnungBlocks.length, -20));
    for (final song in songs) {
      for (final MapEntry(key: name, value: s) in shapes.entries) {
        final input = inputOf(song.score);
        final plain = arrangeBlocks(input, song.score, s, locks: song.locks);
        for (final d in [
          StructureDice.off,
          const StructureDice(Randomize.off, 1234),
          StructureDice.forTake(a, ZaagOptions(randomize: Randomize.lots), 0),
          StructureDice.forTake(a, ZaagOptions(), 7),
        ]) {
          final x = arrangeBlocks(
            input,
            song.score,
            s,
            locks: song.locks,
            dice: d,
          );
          expect(pattern(x.on), pattern(plain.on), reason: song.name + name);
          expect(x.introForced, plain.introForced);
        }
      }
    }
  });

  test('the same take arranges the same; pins never move', () {
    for (final song in songs) {
      for (final MapEntry(key: name, value: s) in shapes.entries) {
        for (final level in levels) {
          for (var take = 1; take <= 20; take++) {
            final d = _dice(level, take);
            final input = inputOf(song.score);
            final x = arrangeBlocks(
              input,
              song.score,
              s,
              locks: song.locks,
              dice: d,
            );
            final y = arrangeBlocks(
              input,
              song.score,
              s,
              locks: song.locks,
              dice: _dice(level, take),
            );
            expect(pattern(x.on), pattern(y.on));
            for (var k = 0; k < song.locks.length; k++) {
              if (song.locks[k] case final pin?) {
                expect(x.on[k], pin, reason: '${song.name} $name $k');
              }
            }
          }
        }
      }
    }
  });

  test('a long loud plateau gets several arrangements at Lots', () {
    // Two dips as deep in every wave: several quiet places for a break.
    // (On the plain wave every other place is a loud break, which the
    // dice don't choose.)
    final score = _plateau(34, wave: const [0, 3, 1, 6, 2, 6, 0]);
    final s = shapes['built 0.3']!;
    final seen = <String>{
      for (var take = 1; take <= 40; take++)
        pattern(
          arrangeBlocks(
            inputOf(score),
            score,
            s,
            dice: _dice(Randomize.lots, take),
          ).on,
        ),
    };
    expect(seen.length, greaterThanOrEqualTo(3), reason: '$seen');
    expect(seen, contains(pattern(arrangeBlocks(inputOf(score), score, s).on)));
  });

  test('the first drop is never shorter than without dice', () {
    for (final song in songs) {
      for (final MapEntry(key: name, value: s) in shapes.entries) {
        final input = inputOf(song.score);
        final off = _firstLen(
          arrangeBlocks(input, song.score, s, locks: song.locks).on,
        );
        for (final level in levels) {
          for (var take = 1; take <= 200; take++) {
            final on = arrangeBlocks(
              input,
              song.score,
              s,
              locks: song.locks,
              dice: _dice(level, take),
            ).on;
            expect(
              _firstLen(on),
              greaterThanOrEqualTo(off),
              reason: '${song.name} $name $level take $take',
            );
          }
        }
      }
    }
  });

  test('no loud break and none the drop after it would not lift from', () {
    for (final (score, s) in [
      (rechnungBlocks, StructureShape.of(preset('Slowtempo'), 60 / 128.04)),
      (_plateau14, shapes['built 0.3']!),
      (_plateau14, StructureShape.of(ZaagOptions(), 60 / 128)),
      (_plateau14, StructureShape.of(ZaagOptions(), 60 / 174)),
    ]) {
      final hi = hiScore(score);
      final input = inputOf(score);
      final off = arrangeBlocks(input, score, s).on;
      for (final level in levels) {
        for (var take = 1; take <= 200; take++) {
          final on = arrangeBlocks(
            input,
            score,
            s,
            dice: _dice(level, take),
          ).on;
          // What the renderer treats as loud: only where Off is loud too.
          expect(
            _newLoudBreaks(on, off, score),
            isEmpty,
            reason: '${pattern(on)} vs Off ${pattern(off)}',
          );
          for (final (:g0, :g1) in _breaks(on)) {
            // The song's own breaks are not chosen.
            if (!input.sublist(g0, g1).contains(true)) continue;
            final mean =
                score.sublist(g0, g1).reduce((x, y) => x + y) / (g1 - g0);
            final next = g1 + 1 < score.length
                ? (score[g1] + score[g1 + 1]) / 2
                : double.infinity;
            final why = '${pattern(on)} $level take $take';
            expect(mean, lessThan(hi - 1), reason: why);
            expect(mean, lessThan(next), reason: why);
          }
        }
      }
    }
  });

  test('the dice never make a loud break that Off does not have', () {
    // loudBreakBlocks is what the renderer treats as loud: a break the
    // dice choose may be loud only where Off's own break is loud too.
    // More random songs, with steps of up to 4 units, find the rare split
    // that passes the dice pool but sits as loud as the drops around it.
    final r = math.Random(23);
    final all = [
      ...songs,
      for (var t = 0; t < 120; t++)
        () {
          final n = 16 + r.nextInt(32);
          var v = -20.0 - r.nextDouble() * 6;
          return (
            name: 'stepped $t',
            score: [
              for (var k = 0; k < n; k++)
                v = (v + (r.nextDouble() * 2 - 1) * 4).clamp(-32.0, -18.0),
            ],
            locks: const <bool?>[],
          );
        }(),
    ];
    for (final song in all) {
      for (final MapEntry(key: name, value: s) in shapes.entries) {
        final input = inputOf(song.score);
        final off = arrangeBlocks(input, song.score, s, locks: song.locks);
        for (final level in levels) {
          for (var take = 1; take <= 60; take++) {
            final on = arrangeBlocks(
              input,
              song.score,
              s,
              locks: song.locks,
              dice: _dice(level, take),
            ).on;
            expect(
              _newLoudBreaks(on, off.on, song.score),
              isEmpty,
              reason:
                  '${song.name} $name $level take $take: ${pattern(on)} '
                  'vs Off ${pattern(off.on)}',
            );
          }
        }
      }
    }
  });

  test('the intro and outro take their other size only when they may', () {
    var introMoves = 0, outroMoves = 0;
    // Songs loud from the first block to the last (a forced intro, an
    // outro), the plateaus and Rechnung.
    final loudSongs = [
      for (var n = 12; n <= 40; n += 2)
        (
          name: 'loud $n',
          score: [
            for (var k = 0; k < n; k++)
              -20.0 - const [0, 3, 1, 4, 2, 5, 0][k % 7],
          ],
          locks: const <bool?>[],
        ),
      ...songs.take(3),
    ];
    for (final song in loudSongs) {
      for (final MapEntry(key: name, value: s) in shapes.entries) {
        final input = inputOf(song.score);
        final off = arrangeBlocks(input, song.score, s, locks: song.locks);
        final n = off.on.length;
        int tail(List<bool> on) => n - 1 - on.lastIndexOf(true);
        for (final level in levels) {
          for (var take = 1; take <= 60; take++) {
            final x = arrangeBlocks(
              input,
              song.score,
              s,
              locks: song.locks,
              dice: _dice(level, take),
            );
            final why = '${song.name} $name $level take $take';
            final introMoved = x.on.indexOf(true) != off.on.indexOf(true);
            final outroMoved = tail(x.on) != tail(off.on);
            if (introMoved) {
              introMoves++;
              // Only a forced intro, to its other size (and on to the
              // song's lift within two blocks of it).
              expect(off.introForced, isTrue, reason: why);
              expect(x.introForced, isTrue, reason: why);
              final f = x.on.indexOf(true);
              expect(
                {2, 4}.contains(f) ||
                    [2, 4].any(
                      (i) => f > i && f <= i + 2 && _rise(song.score, i, f) > 3,
                    ),
                isTrue,
                reason: why,
              );
            }
            if (outroMoved) {
              outroMoves++;
              expect(s.outro, isNot(0), reason: why);
              // Or longer: the last drop moved off the quietest block
              // (see moveOffQuietest).
              expect(
                {1, 2}.contains(tail(x.on)) || _quietOutro(x.on, song.score),
                isTrue,
                reason: why,
              );
              // The kicks before it keep a drop's length (as without dice,
              // checked before the breaks are made; a break may still leave
              // a short last drop, never a single block).
              var r0 = x.on.lastIndexOf(true);
              while (r0 > 0 && x.on[r0 - 1]) {
                r0--;
              }
              expect(
                x.on.lastIndexOf(true) + 1 - r0,
                greaterThanOrEqualTo(2),
                reason: why,
              );
            }
            if (level == Randomize.some) {
              expect(introMoved && outroMoved, isFalse, reason: why);
            }
          }
        }
      }
    }
    expect(introMoves, greaterThan(0));
    expect(outroMoves, greaterThan(0));
  });
}

/// A random song as the old-vs-new comparison draws it: every step under
/// 2 score units, some blocks without kicks, pins on every third case.
({List<double> score, List<bool> input, List<bool?> locks}) _randomCase(
  math.Random r,
  int t,
) {
  final n = 8 + r.nextInt(40);
  var v = -10.0 - r.nextDouble() * 10;
  final score = <double>[];
  for (var k = 0; k < n; k++) {
    score.add(v);
    v += (r.nextDouble() * 2 - 1) * 1.99; // every step under 2 dB
  }
  final input = [for (var k = 0; k < n; k++) r.nextInt(6) != 0];
  final locks = t % 3 == 0
      ? [for (var k = 0; k < n; k++) r.nextInt(8) == 0 ? r.nextBool() : null]
      : const <bool?>[];
  return (score: score, input: input, locks: locks);
}

/// How much the song rises into block [k]: the mean of `k, k + 1` over the
/// blocks before it (up to two, from [from] on).
double _rise(List<double> score, int from, int k) {
  double mean(int a, int b) {
    var sum = 0.0;
    for (var i = a; i < b; i++) {
      sum += score[i];
    }
    return sum / (b - a);
  }

  if (k + 2 > score.length || k <= from) return 0;
  return mean(k, k + 2) - mean(math.max(from, k - 2), k);
}

/// Whether the lift rules may apply to [score]: a rise of 3 the first drop
/// can move to, a lift of 2 then 2.5 a later drop can start on, or (with
/// "Whole song") a quieter stretch it frees.
bool _liftCase(List<double> score, StructureShape s) {
  final n = score.length;
  for (var k = 1; k + 1 < n; k++) {
    if (_rise(score, math.max(0, k - 2), k) > 3) return true;
    if (score[k + 1] - score[k] >= 2.5 && score[k] - score[k - 1] >= 2) {
      return true;
    }
  }
  if (!s.whole) return false;
  final hi = hiScore(score);
  for (var i = 0; i < n;) {
    if (score[i] >= hi - 4) {
      i++;
      continue;
    }
    var j = i;
    var sum = 0.0;
    var deep = false;
    while (j < n && score[j] < hi - 4) {
      sum += score[j];
      if (score[j] < hi - 8) deep = true;
      j++;
    }
    if (j - i >= 2 && deep && sum / (j - i) <= hi - 5) return true;
    i = j;
  }
  return false;
}

/// Kickless spans `[g0, g1)` between two kick runs.
List<({int g0, int g1})> _breaks(List<bool> on) {
  final out = <({int g0, int g1})>[];
  for (var g = 1; g < on.length; g++) {
    if (on[g] || !on[g - 1]) continue;
    var e = g;
    while (e < on.length && !on[e]) {
      e++;
    }
    if (e < on.length) out.add((g0: g, g1: e));
    g = e;
  }
  return out;
}

/// The breaks of [on] that [loudBreakBlocks] finds loud where the Off
/// arrangement [off] has no loud break: neither one overlapping it nor a
/// loud one with the same number. All of them when [on] has more loud
/// breaks than [off].
List<({int g0, int g1})> _newLoudBreaks(
  List<bool> on,
  List<bool> off,
  List<double> score,
) {
  final loud = loudBreakBlocks(on, score);
  final offLoud = loudBreakBlocks(off, score);
  if (loud.length > offLoud.length) return loud;
  final breaks = _breaks(on), offBreaks = _breaks(off);
  bool sameNumberLoud(({int g0, int g1}) b) {
    final k = breaks.indexOf(b);
    return k >= 0 && k < offBreaks.length && offLoud.contains(offBreaks[k]);
  }

  return [
    for (final b in loud)
      if (!offLoud.any((o) => o.g0 < b.g1 && b.g0 < o.g1) && !sameNumberLoud(b))
        b,
  ];
}

// The arrangement as it was before section changes counted, frozen for
// comparison.
({List<bool> on, bool introForced}) _oldArrange(
  List<bool> input,
  List<double> score,
  StructureShape? s, {
  List<bool?> locks = const [],
}) {
  final n = input.length;
  bool fixed(int k) => k < locks.length && locks[k] != null;
  final seeded = [
    for (var i = 0; i < n; i++)
      (i < locks.length ? locks[i] : null) ?? input[i],
  ];
  if (s == null || n < 8 || !seeded.contains(true)) {
    return (on: seeded, introForced: false);
  }
  final on = [...seeded];
  final hi = ([...score]..sort())[((n - 1) * 0.9).round()];
  void setOff(int from, int to) {
    for (var k = from; k < to; k++) {
      if (!fixed(k)) on[k] = false;
    }
  }

  // 1. "Whole song": the song's own breakdowns (2+ blocks well under the
  //    loud parts) become breaks again.
  if (s.whole) {
    final first = on.indexOf(true);
    final last = on.lastIndexOf(true);
    var i = first + 1;
    while (i < last) {
      if (score[i] >= hi - 8) {
        i++;
        continue;
      }
      var j = i;
      while (j < last && score[j] < hi - 8) {
        j++;
      }
      if (j - i >= 2) setOff(i, j);
      i = j;
    }
  }

  // 2. Intro: kicks from the very start get a quiet intro before them.
  // A quiet start of the song's own (at least half an intro) stays its
  // intro, also where "Whole song" put kicks on it.
  var introForced = false;
  var own = 0;
  while (own < n && score[own] < hi - 8) {
    own++;
  }
  if (own >= (s.intro / 2).ceil() &&
      on.indexOf(true) < own &&
      on.sublist(own).where((b) => b).length >= 2) {
    setOff(0, own);
  }
  final first = on.indexOf(true);
  if (first < (s.intro / 2).ceil()) {
    final intro = math.min(s.intro, 2 * (n ~/ 8));
    var later = 0;
    for (var k = intro; k < n; k++) {
      if (on[k]) later++;
    }
    if (later >= 2) {
      var firstPinned = n;
      for (var k = 0; k < n; k++) {
        if (k < locks.length && locks[k] == true) {
          firstPinned = k;
          break;
        }
      }
      setOff(0, math.min(intro, firstPinned));
      introForced = !on[0];
    }
  }

  // 3. Outro: the song finishes without kicks (if the last drop stays long
  //    enough).
  var pinnedEnd = false;
  for (var k = math.max(0, n - s.outro); k < n; k++) {
    if (k < locks.length && locks[k] == true) pinnedEnd = true;
  }
  if (s.outro > 0 && on[n - 1] && n >= 12 && !pinnedEnd) {
    var r0 = n - 1;
    while (r0 > 0 && on[r0 - 1]) {
      r0--;
    }
    if ((n - r0) - s.outro >= s.minDrop) setOff(n - s.outro, n);
  }

  // 4. Long kick runs get breaks: as evenly as possible, on the quietest
  //    blocks near the even split.
  var i = 0;
  while (i < n) {
    if (!on[i]) {
      i++;
      continue;
    }
    var j = i;
    while (j < n && on[j]) {
      j++;
    }
    var start = i;
    while (j - start > s.maxDrop + 1) {
      int? best;
      var bestLen = 0;
      // Full-size drops around a full break, then a short break; a run far
      // too long for both (over 1.5 drops) still splits, into shorter drops.
      final tries = [
        (s.minDrop, s.breakLen),
        (s.minDrop, 2),
        if (j - start > 1.5 * s.maxDrop) (2, 2),
      ];
      for (final (md, bl) in tries) {
        final len = j - start;
        var m = 1;
        while (m < len && (len - m * bl) / (m + 1) > s.maxDrop + 1) {
          m++;
        }
        final d = (2 * ((len - m * bl) / (m + 1) / 2).round()).clamp(
          md,
          s.maxDrop,
        );
        double? bestCost;
        final top = math.min(start + s.maxDrop, j - md - bl);
        for (var c = start + md; c <= top; c += 2) {
          var pinned = false;
          for (var k = c; k < c + bl; k++) {
            if (fixed(k)) pinned = true;
          }
          if (pinned) continue;
          var sum = 0.0;
          for (var k = c; k < c + bl; k++) {
            sum += score[k];
          }
          final cost =
              (sum / bl * 2).round() / 2 + 1.5 * (c - (start + d)).abs() / 2;
          if (bestCost == null || cost <= bestCost) {
            bestCost = cost;
            best = c;
            bestLen = bl;
          }
        }
        if (best != null) break;
      }
      if (best == null) break;
      setOff(best, best + bestLen);
      start = best + bestLen;
    }
    i = j;
  }

  // 5. A one-block break is too short to breathe: take one more block from
  //    the drop before it (the next drop keeps its start).
  for (var g = 1; g < n - 1; g++) {
    if (on[g] || !on[g - 1] || !on[g + 1] || fixed(g) || fixed(g - 1)) {
      continue;
    }
    var r0 = g - 1;
    while (r0 > 0 && on[r0 - 1]) {
      r0--;
    }
    if (g - r0 - 1 >= s.minDrop) on[g - 1] = false;
  }

  // 6. Single-block kick runs are too short to feel like a drop.
  final runs = <(int, int)>[];
  for (var k = 0; k < n;) {
    if (!on[k]) {
      k++;
      continue;
    }
    var e = k;
    while (e < n && on[e]) {
      e++;
    }
    runs.add((k, e));
    k = e;
  }
  if (runs.length > 1) {
    for (final (rs, re) in runs) {
      if (re - rs == 1 && !fixed(rs)) on[rs] = false;
    }
  }
  if (!on.contains(true)) return (on: seeded, introForced: false);
  assert(() {
    for (var k = 0; k < n; k++) {
      if (fixed(k) && on[k] != locks[k]) return false;
    }
    return true;
  }(), 'a pinned block moved');
  return (on: on, introForced: introForced);
}

/// Whether the 2 blocks after [on]'s last kick block hold the quietest
/// block from its first kick block on, at least [quietestMargin] under a
/// block next to it: an outro made longer by moveOffQuietest.
bool _quietOutro(List<bool> on, List<double> score) {
  final first = on.indexOf(true), last = on.lastIndexOf(true);
  if (first < 0) return false;
  var q = first;
  for (var k = first; k < math.min(score.length, last + 3); k++) {
    if (score[k] < score[q]) q = k;
  }
  return q > last &&
      q <= last + 2 &&
      ((score[q - 1] >= score[q] + quietestMargin) ||
          (q + 1 < score.length && score[q + 1] >= score[q] + quietestMargin));
}

/// A song of [blocks] 4-bar blocks at 120 BPM: per block its overall, low
/// and mid levels (dB) and how busy it is; null [mid] = an analysis from
/// before the mid band was measured.
Analysis _song(
  List<double> all,
  List<double> low, {
  List<double>? mid,
  List<double>? busy,
}) {
  final bars = 4 * all.length;
  List<double> perBar(List<double> v) => [
    for (var b = 0; b < bars; b++) v[b ~/ 4],
  ];
  return Analysis(
    bpm: 120,
    beats: [for (var i = 0; i <= 4 * bars; i++) 0.5 * i],
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: perBar(all),
    barLowDb: perBar(low),
    barMidDb: mid == null ? const [] : perBar(mid),
    barDensity: busy == null ? const [] : perBar(busy),
    duration: 2.0 * bars,
  );
}

void _chorusTests() {
  // The Claim it shape: the bass plays on at one level from the first
  // verse to the end, the chorus (blocks 7-8 and 15-16) adds the chords
  // and the voice, and the parts after the choruses (13-14, 17-18) are
  // bass and drums only. By the overall and the low band alone every
  // block from 3 to 24 looked the same.
  final all = [
    for (var k = 0; k < 26; k++)
      k < 3
          ? -24.0
          : k == 25
          ? -20.0
          : -14.5,
  ];
  final low = [
    for (var k = 0; k < 26; k++)
      k < 3
          ? -26.0
          : k == 25
          ? -23.0
          : -18.5,
  ];
  bool chorus(int k) => (k >= 7 && k < 9) || (k >= 15 && k < 17);
  bool bassOnly(int k) => (k >= 13 && k < 15) || (k >= 17 && k < 19);
  final mid = [
    for (var k = 0; k < 26; k++)
      k < 3
          ? -32.0
          : chorus(k)
          ? -18.5
          : bassOnly(k)
          ? -23.5
          : -20.5,
  ];
  final busy = [
    for (var k = 0; k < 26; k++)
      k < 3
          ? 0.4
          : chorus(k)
          ? 0.97
          : 0.9,
  ];

  test('the mid band and how busy a part is lift a chorus over the bass', () {
    final old = blockScores(_song(all, low));
    final now = blockScores(_song(all, low, mid: mid, busy: busy));
    expect(old[7], closeTo(old[13], 1e-9), reason: 'flat without the mid');
    for (final c in [7, 8, 15, 16]) {
      for (final b in [13, 14, 17, 18]) {
        expect(now[c], greaterThan(now[b] + 2), reason: '$c over $b');
      }
      expect(now[c], greaterThan(now[4]), reason: 'chorus over the verse');
    }
    // The scale stays that of overall + low band (the planner's steps).
    expect(now[4] - now[0], closeTo(old[4] - old[0], 4));
    // An analysis from before the mid band scores as it always did.
    final a = _song(all, low);
    expect(a.barMidDb, isEmpty);
    expect(old[4], closeTo(-14.5 - 18.5, 1e-9));
  });

  test('the drops take the choruses, the breaks the bass-only parts', () {
    final a = _song(all, low, mid: mid, busy: busy);
    final o = ZaagOptions()
      ..style = 'Latin zaag'
      ..structure = Structure.built;
    final on = autoArrange(
      blockScores(a),
      o,
      a.beatSec,
      novelty: blockNovelty(a),
    ).on;
    for (final c in [7, 8, 15, 16]) {
      expect(on[c], isTrue, reason: '${pattern(on)}: chorus block $c');
    }
    expect(
      [13, 14, 17, 18].where((b) => !on[b]).length,
      greaterThanOrEqualTo(2),
      reason: pattern(on),
    );
    // Without the mid band the first chorus was a break.
    final before = autoArrange(blockScores(_song(all, low)), o, a.beatSec).on;
    expect(before[7] && before[8], isFalse, reason: pattern(before));
  });

  group('no drop on the quietest block', () {
    // Latin zaag at 120 BPM: drops of 2 to 4 blocks, breaks of 2.
    final s = StructureShape.of(ZaagOptions(), 0.5);
    bool free(int _) => false;

    test('a last drop on it joins the drop before it', () {
      // Claim it: drops ..., 19-20, 23-24; block 23 is the quietest.
      final score = [
        for (var k = 0; k < 26; k++)
          k < 3
              ? -45.0
              : k == 23
              ? -36.3
              : k == 25
              ? -45.2
              : -33.5,
      ];
      final on = [
        for (var k = 0; k < 26; k++)
          (k >= 3 && k < 5) ||
              (k >= 7 && k < 9) ||
              (k >= 11 && k < 13) ||
              (k >= 15 && k < 17) ||
              (k >= 19 && k < 21) ||
              (k >= 23 && k < 25),
      ];
      expect(moveOffQuietest(on, score, s, free), isTrue);
      expect(pattern(on), '...##..##..##..##..####...');
    });

    test('a long drop gives up its quiet end, a short one moves', () {
      final score = List.filled(20, -30.0)..[13] = -34.0;
      final on = [for (var k = 0; k < 20; k++) k >= 4 && k < 14];
      expect(s.minDrop, lessThanOrEqualTo(8));
      expect(moveOffQuietest(on, score, s, free), isTrue);
      expect(pattern(on), '....########........');
      // The drop's first blocks quiet and a break after it: it moves later.
      final score2 = List.filled(20, -30.0)..[6] = -34.0;
      final on2 = [
        for (var k = 0; k < 20; k++) (k >= 6 && k < 8) || k >= 12 && k < 16,
      ];
      expect(moveOffQuietest(on2, score2, s, free), isTrue);
      expect(pattern(on2), '........##..####....');
    });

    test('a block barely quieter, a pinned one or one in the middle stays', () {
      final score = List.filled(20, -30.0)..[13] = -31.0;
      final on = [for (var k = 0; k < 20; k++) k >= 4 && k < 14];
      expect(moveOffQuietest(on, score, s, free), isFalse);
      final deep = List.filled(20, -30.0)..[13] = -34.0;
      expect(moveOffQuietest(on, deep, s, (k) => k == 12), isFalse);
      final middle = List.filled(20, -30.0)..[8] = -34.0;
      expect(moveOffQuietest(on, middle, s, free), isFalse);
      expect(pattern(on), '....##########......');
    });
  });

  test('ties between breaks go to where the song changes', () {
    // A gentle dip (no step of 2 or more): a break on 10-13 (quieter, a
    // block off the even split) costs the same as one on 12-15. The later
    // one wins a tie, unless the song changes clearly where the other one
    // starts.
    final score = [
      -20.0, -20.0, -20.0, -20.0, -21.5, -23.0, -24.5, -26.0, //
      -27.5, -29.0, -30.0, -30.0, -29.5, -29.5, -28.0, -27.0, //
      -25.5, -24.0, -22.5, -21.0, -20.0, -20.0, -20.0, -20.0,
    ];
    final s = StructureShape.of(ZaagOptions(), 0.3);
    final plain = arrangeBlocks(List.filled(24, true), score, s).on;
    expect(pattern(plain), '....########....######..');
    final seams = List.filled(24, 0.0)..[10] = 3.0;
    final moved = arrangeBlocks(
      List.filled(24, true),
      score,
      s,
      novelty: seams,
    ).on;
    expect(pattern(moved), '....######....########..');
    expect(
      arrangeBlocks(
        List.filled(24, true),
        score,
        s,
        novelty: List.filled(24, 0.0),
      ).on,
      plain,
    );
  });

  test('novelty: the mid band, how busy and the chords', () {
    final a = _song(all, low, mid: mid, busy: busy);
    final n = blockNovelty(a);
    expect(n, hasLength(26));
    expect(n[0], 0);
    expect(n[7], greaterThan(n[5]), reason: 'into the chorus');
    expect(n[13], greaterThan(n[11]), reason: 'into the bass-only part');
    expect(blockNovelty(_song(all, low)), everyElement(0.0));
  });
}
