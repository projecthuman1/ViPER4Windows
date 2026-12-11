// Breaks and drops on the song's own section changes: a break that starts
// where the song falls back, or ends where it lifts, wins over an equally
// good one elsewhere. Songs without clear steps arrange as before.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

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

  test('a break on a dip starts where the song falls back', () {
    // A 6 dB dip at 10-11, loud again at 12. The break grid only allows
    // breaks starting on even blocks after the intro (4 blocks long on
    // Built): it starts with the dip.
    final score = [for (var i = 0; i < 24; i++) i >= 10 && i < 12 ? -6.0 : 0.0];
    final on = arrangeBlocks(allOn(24), score, built).on;
    expect(on[9], isTrue);
    expect(on[10], isFalse);
    expect(on[11], isFalse);
  });

  test('without clear steps, it arranges exactly as before', () {
    final r = math.Random(7);
    for (var t = 0; t < 500; t++) {
      final n = 8 + r.nextInt(40);
      var v = -10.0 - r.nextDouble() * 10;
      final score = <double>[];
      for (var k = 0; k < n; k++) {
        score.add(v);
        v += (r.nextDouble() * 2 - 1) * 1.99; // every step under 2 dB
      }
      final input = [for (var k = 0; k < n; k++) r.nextInt(6) != 0];
      final locks = t % 3 == 0
          ? [
              for (var k = 0; k < n; k++)
                r.nextInt(8) == 0 ? r.nextBool() : null,
            ]
          : const <bool?>[];
      final s = [built, tight, whole][t % 3];
      final now = arrangeBlocks(input, score, s, locks: locks);
      final old = _oldArrange(input, score, s, locks: locks);
      expect(pattern(now.on), pattern(old.on), reason: 'case $t: $score');
      expect(now.introForced, old.introForced, reason: 'case $t');
    }
  });

  test('pins never move, steps or not', () {
    final r = math.Random(11);
    for (var t = 0; t < 500; t++) {
      final n = 8 + r.nextInt(40);
      final score = [for (var k = 0; k < n; k++) -20.0 + r.nextInt(5) * 3.0];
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
