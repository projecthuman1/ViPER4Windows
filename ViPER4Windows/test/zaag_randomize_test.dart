// The structure randomizer end to end (planner + script): every style on
// the three golden songs at Some and Lots, takes 1-16, as the app plans
// them. Every take stays in key, its builds don't rub, an unclear bass
// keeps its fills on the chord, the same take gives the same plan, the
// stops sit where the script may put them and within its limits, the
// first drop keeps its first 8 bars free, the song gets at most one
// muted-bass start, and every note on the result card is a fact of the
// plan. Takes differ enough to hear.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_golden_test.dart' show goldenSongs;
import 'zaag_plan_checks.dart';

/// The analysis [planFor] hands the planner (the song at the style's
/// tempo and pitch).
Analysis _scaled(Analysis a, ZaagOptions o) {
  final tp = tempoPlanFor(a.bpm, o);
  return a.scaled(
    tp.speed,
    semitones: tp.semitones.round(),
    pitchRatio: o.pitchWithSpeed ? tp.speed : null,
  );
}

/// The planner's loose-bass rule for [bar] (fills keep to the chord).
bool _loose(Analysis a, int bar) =>
    a.bassClarity > 0 &&
    a.bassClarity < looseBassThreshold &&
    a.barBassClarity.isNotEmpty &&
    a.barBassClarity[bar.clamp(0, a.barBassClarity.length - 1)] <
        looseBassThreshold;

/// The song bar playing at [t].
int _barAt(Analysis a, double t) {
  var bar = 0;
  for (var b = 0; b < a.bars && a.downbeatIndex(b) < a.beats.length; b++) {
    if (a.barStart(b) <= t + 1e-6) bar = b;
  }
  return bar;
}

/// The loose-bass test's per-plan check: no passing note outside the
/// builds in a bar whose bass is unclear.
void _expectPlainOverLooseBass(ZaagPlan plan, Analysis a, String why) {
  for (final h in plan.hits) {
    if (plan.builds.any((b) => h.t >= b.start && h.t < b.end)) continue;
    if (!_loose(a, _barAt(a, h.t))) continue;
    expect(
      passingRises.contains((h.rise % 12 + 12) % 12),
      isFalse,
      reason: '$why at ${h.t.toStringAsFixed(3)}: rise ${h.rise}',
    );
  }
}

/// The most stops / chops the script may give [p] (plan B6).
int _maxStops(ScriptPart p, ZaagOptions main, bool lots) {
  // The Latin chops program chops by itself: the script places none.
  if (styleGroupOf(main, p.o) == StyleGroup.latin) return 0;
  if (main.pauses == Pauses.chops) return (p.bars / 8).ceil() + (lots ? 1 : 0);
  final per = main.pauses == Pauses.lots
      ? 5
      : switch (styleGroupOf(main, p.o)) {
          StyleGroup.hard => 5,
          StyleGroup.hardstyle || StyleGroup.slow => 2,
          StyleGroup.uptempo || StyleGroup.rolling => 4,
          StyleGroup.latin => 0,
        };
  return math.max(p.bars >= 16 ? 1 : 0, (p.bars * per / 32).ceil());
}

/// The opening that played at [sec]'s start (full when none).
DropOpen _openedWith(ZaagPlan plan, Section sec) {
  for (final op in plan.openers) {
    if ((op.start - sec.start).abs() < 1e-3) return op.kind;
  }
  return DropOpen.full;
}

String _clock(double t) {
  final s = t.isFinite && t > 0 ? t.floor() : 0;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Every note on the result card is a fact of [plan].
void _expectNotesTrue(
  ZaagPlan plan,
  Analysis a,
  ZaagOptions main,
  List<String> notes,
  String why,
) {
  expect(notes.length, lessThanOrEqualTo(8), reason: why);
  const eps = 1e-3;
  final drops = plan.buildDrops.isNotEmpty ? plan.buildDrops : plan.dropTimes;
  final secs = plan.kickSections;
  const opens = {
    'bass muted first': DropOpen.mutedBass,
    'filtered start': DropOpen.filtered,
    'kicks alone first': DropOpen.kickSolo,
    'half-time start': DropOpen.halfTime,
  };
  const builds = {
    'long roll': [BuildStyle.long],
    'short roll': [BuildStyle.short],
    'roll build': [BuildStyle.roll, BuildStyle.auto],
    'climbing build': [BuildStyle.climb],
    'half-time build': [BuildStyle.halfTime],
    'dive build': [BuildStyle.dive],
    'no build': [BuildStyle.none],
    '1-beat roll build': [BuildStyle.beatRoll],
    'bass-cut build': [BuildStyle.bassCut],
    'roll and bass-cut build': [BuildStyle.rollCut],
  };
  final dropRe = RegExp(r'^Drop (\d+) \((\d+:\d\d)\): (.+)$');
  final stopRe = RegExp(r'^(\d+) (stop|chop)s?$');
  for (final n in notes) {
    final at = '$why: "$n"';
    expect(n.length, lessThanOrEqualTo(noteMaxChars), reason: at);
    if (n == 'Intro: clean') {
      expect(plan.introLook, IntroStyle.clean, reason: at);
      continue;
    }
    if (n == 'Intro: opens early') {
      expect(plan.introLook, IntroStyle.openEarly, reason: at);
      continue;
    }
    if (n == 'Intro: kick tease') {
      expect(plan.introLook, IntroStyle.kicks, reason: at);
      expect(plan.teases, isNotEmpty, reason: at);
      continue;
    }
    final latin = RegExp(
      r'^Kicks: latin chops, (\d+) chop bars?$',
    ).firstMatch(n);
    if (latin != null) {
      expect(main.fills, Fills.phrase, reason: at);
      expect(
        plan.latinBars.where((b) => b.kind.isChop).length,
        int.parse(latin.group(1)!),
        reason: at,
      );
      continue;
    }
    final fade = RegExp(r'^Fade over (\d+) bars$').firstMatch(n);
    if (fade != null) {
      expect(plan.fadeBars, int.parse(fade.group(1)!), reason: at);
      expect(plan.fadeBars, isNot(8), reason: at);
      continue;
    }
    final m = dropRe.firstMatch(n);
    expect(m, isNotNull, reason: '$at is no known note');
    final i = int.parse(m!.group(1)!) - 1;
    expect(i, inInclusiveRange(0, drops.length - 1), reason: at);
    final t = drops[i];
    expect(m.group(2), _clock(t), reason: at);
    final si = secs.indexWhere((s) => (s.start - t).abs() < eps);
    for (final bit in m.group(3)!.split(', ')) {
      final b = '$at, "$bit"';
      if (opens.containsKey(bit)) {
        expect(
          plan.openers.any(
            (o) => (o.start - t).abs() < eps && o.kind == opens[bit],
          ),
          isTrue,
          reason: b,
        );
      } else if (builds.containsKey(bit)) {
        expect(builds[bit], contains(plan.buildKinds[i]), reason: b);
        expect(plan.buildKinds[i], isNot(plan.autoBuildKinds[i]), reason: b);
      } else if (bit == 'no stops' || stopRe.hasMatch(bit)) {
        expect(si, isNonNegative, reason: b);
        final want = bit == 'no stops'
            ? 0
            : int.parse(stopRe.firstMatch(bit)!.group(1)!);
        expect(stopBarsIn(plan, a, secs[si]).length, want, reason: b);
        expect(want, isNot(plan.gridStops[si]), reason: b);
        if (bit.contains('chop')) {
          expect(main.pauses, Pauses.chops, reason: b);
        }
      } else if (bit == 'half-time break in the middle' ||
          bit == 'chop break in the middle') {
        // (The Latin chops program's breakdown is the chop break.)
        expect(
          plan.scriptParts[si].o.fills == Fills.phrase,
          bit == 'chop break in the middle',
          reason: b,
        );
        expect(
          plan.breakdowns.any(
            (d) =>
                d.start >= secs[si].start - eps && d.end <= secs[si].end + eps,
          ),
          isTrue,
          reason: b,
        );
      } else if (bit.startsWith('long kicks')) {
        final first = plan.longKicks.firstWhere(
          (l) => l.start > secs[si].start - eps && l.start < secs[si].end,
        );
        expect(
          plan.hits.any(
            (h) =>
                h.hold != null && h.t >= first.start - eps && h.t < first.end,
          ),
          isTrue,
          reason: b,
        );
        expect(
          bit,
          (first.start - t).abs() < eps
              ? 'long kicks first'
              : 'long kicks from ${_clock(first.start)}',
          reason: b,
        );
      } else if (bit.endsWith('in the second half')) {
        expect(plan.switchPlans[si], SwitchPlan.secondHalf, reason: b);
      } else if (bit.endsWith('in the last phrase')) {
        expect(plan.switchPlans[si], SwitchPlan.lastPhrase, reason: b);
      } else if (bit == 'no double-kick switch') {
        expect(plan.switchPlans[si], SwitchPlan.none, reason: b);
      } else if (bit == 'pushed kicks every other phrase') {
        expect(plan.switchPlans[si], SwitchPlan.pushes, reason: b);
      } else if (bit == 'latin chops') {
        expect(main.fills, isNot(Fills.phrase), reason: b);
        expect(plan.scriptParts[si].o.fills, Fills.phrase, reason: b);
      } else if (bit == 'kick tease in the break before') {
        expect(si, greaterThan(0), reason: b);
        expect(
          plan.teases.any(
            (s) => s.start >= secs[si - 1].end - eps && s.end <= t + eps,
          ),
          isTrue,
          reason: b,
        );
      } else {
        fail('$b is no known note');
      }
    }
  }
}

/// The checks every randomized plan passes. [a]: the analysis [plan] was
/// made on.
void _expectSane(ZaagPlan plan, Analysis a, ZaagOptions o, String why) {
  final lots = o.randomize == Randomize.lots;
  // Hits in order, finite, with real lengths.
  for (var i = 0; i < plan.hits.length; i++) {
    final h = plan.hits[i];
    expect(h.t.isFinite && h.gain.isFinite && h.hp.isFinite, isTrue);
    expect(h.maxLen, isNonNegative, reason: '$why hit $i');
    if (i > 0) {
      expect(h.t, greaterThanOrEqualTo(plan.hits[i - 1].t), reason: why);
    }
  }
  expectInKey(plan, a, why);
  expectNoRub(plan, a, why);
  _expectPlainOverLooseBass(plan, a, why);

  // At most one muted-bass start in the song.
  expect(
    plan.openers.where((op) => op.kind == DropOpen.mutedBass).length,
    lessThanOrEqualTo(1),
    reason: why,
  );

  // Stops: only where the script may put them, within its limits.
  final secs = plan.kickSections;
  expect(plan.scriptParts.length, secs.length, reason: why);
  for (var si = 0; si < secs.length; si++) {
    final sp = plan.scriptParts[si];
    final ps = plan.script.part(si);
    final bars = stopBarsIn(plan, a, secs[si]);
    final at =
        '$why part $si (${sp.bars} bars): stops $bars, '
        'script ${ps.key}';
    if (o.pauses == Pauses.off) {
      expect(bars, isEmpty, reason: at);
      continue;
    }
    // (The rhythms of a flavor bring their own, and none of the take's.)
    if (sp.o.ownGroove) continue;
    expect(ps.stops, isNotNull, reason: '$at: the take placed no stops');
    expect(bars.length, lessThanOrEqualTo(_maxStops(sp, o, lots)), reason: at);
    // Every stop the take placed plays (none lost to the fade-out).
    expect(bars, ps.stops!.keys.toList()..sort(), reason: at);
    final c = stopCandidates(
      sp,
      o.pauses,
      open: _openedWith(plan, secs[si]),
      breakdownAt: ps.breakdownAt,
      extra: lots,
    );
    expect(c.toSet().containsAll(ps.stops!.keys), isTrue, reason: '$at, $c');
  }

  // The first drop: no pause in its first 8 bars but its opening's.
  final fd = plan.scriptParts.indexWhere((p) => p.isFirstDrop);
  // (Nor the stops of a flavor's own rhythm.)
  if (fd >= 0 && !plan.scriptParts[fd].o.ownGroove) {
    final sec = secs[fd];
    final openEnds = [
      for (final op in plan.openers)
        if ((op.start - sec.start).abs() < 1e-3) op.end,
    ];
    final until = math.min(sec.end, sec.start + 8 * plan.barSec) - 1e-6;
    for (final p in plan.pauses) {
      if (p.start <= sec.start + 1e-6 || p.start >= until) continue;
      // The drop's own end (a short first drop) is no inner stop.
      if (p.end >= sec.end - 1e-3) continue;
      expect(
        openEnds.any((e) => (p.end - e).abs() < 1e-3),
        isTrue,
        reason:
            '$why: a pause at ${p.start.toStringAsFixed(2)} in the first '
            '8 bars of drop 1 (${sec.start.toStringAsFixed(2)})',
      );
    }
  }

  _expectNotesTrue(plan, a, o, planNotes(plan, a, o), why);
}

void main() {
  test('every style, every song, takes 1-16 at Some and Lots', () {
    var plans = 0;
    for (final s in goldenSongs.entries) {
      for (final p in zaagPresets) {
        for (final level in [Randomize.some, Randomize.lots]) {
          final o = preset(p.name, randomize: level);
          final a = _scaled(s.value, o);
          for (var t = 1; t <= 16; t++) {
            final why = '${s.key} ${p.name} ${level.name} take $t';
            final plan = planFor(s.value, o, take: t);
            expect(plan.script.isNone, isFalse, reason: why);
            final key = planKey(plan);
            expect(planKey(planFor(s.value, o, take: t)), key, reason: why);
            _expectSane(plan, a, o, why);
            plans++;
          }
        }
      }
    }
    expect(plans, 3 * zaagPresets.length * 2 * 16);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('Structure off never randomizes', () {
    for (final s in goldenSongs.entries) {
      for (final name in ['Uptempo', 'Hardstyle', 'Terror']) {
        final o = preset(name, randomize: Randomize.lots)
          ..structure = Structure.off;
        for (var t = 1; t <= 3; t++) {
          expect(planFor(s.value, o, take: t).script.isNone, isTrue);
        }
      }
    }
  });

  // The build-chord and loose-bass tests' songs, randomized.
  test('randomized builds don\'t rub, loose bass stays plain', () {
    const beat = 60 / 128;
    final barDb = [
      ...List.filled(8, -30.0),
      for (var d = 0; d < 4; d++) ...[
        ...List.filled(16, -10.0),
        ...List.filled(8, -20.0),
      ],
    ];
    final n = barDb.length;
    final beats = [for (var i = 0; i < n * 4 + 1; i++) i * beat];
    final fourDrops = Analysis(
      bpm: 128,
      beats: beats,
      downbeat: 0,
      key: const SongKey(7, false, 0.6),
      barDb: barDb,
      duration: beats.last,
      barRoots: [for (var b = 0; b < n; b++) b % 4 == 0 ? 8 : 7],
    );
    const ln = 96;
    const lbeat = 60 / 150;
    final lbeats = [for (var i = 0; i < ln * 4 + 1; i++) i * lbeat];
    const roots = [9, 5, 0, 7]; // Am F C G
    final loose = Analysis(
      bpm: 150,
      beats: lbeats,
      downbeat: 0,
      key: const SongKey(9, true, 0.6),
      barDb: [for (var b = 0; b < ln; b++) b % 24 < 8 ? -20.0 : -10.0],
      duration: lbeats.last,
      barRoots: [for (var b = 0; b < ln; b++) roots[(b ~/ 2) % 4]],
      bassClarity: 0.2,
      barBassClarity: List.filled(ln, 0.1),
      barBassPc: [for (var b = 0; b < ln; b++) roots[(b ~/ 2) % 4]],
    );
    var rubChecked = 0;
    var looseHits = 0;
    for (final name in ['Terror', 'Switch-up', 'Hardstyle', 'Uptempo']) {
      for (final level in [Randomize.some, Randomize.lots]) {
        final o = preset(name, randomize: level);
        for (var t = 1; t <= 8; t++) {
          final why = '$name ${level.name} take $t';
          final mix = o.switchUp ? switchUpStyles(o, t) : <ZaagOptions>[];
          final p4 = planKicks(fourDrops, 1, o, mix: mix, take: t);
          rubChecked += expectNoRub(p4, fourDrops, '4 drops $why');
          final pl = planKicks(loose, 1, o, mix: mix, take: t);
          final r = risesOutsideBuilds(pl);
          looseHits += r.length;
          expect(r.where(passingRises.contains), isEmpty, reason: why);
        }
      }
    }
    expect(rubChecked, greaterThan(100));
    expect(looseHits, greaterThan(1000));
  });

  test('takes sound different', () {
    int distinct(String song, String style) {
      final a = goldenSongs[song]!;
      final o = preset(style, randomize: Randomize.some);
      final sa = _scaled(a, o);
      return {
        for (var t = 1; t <= 16; t++)
          structurePrint(planFor(a, o, take: t), sa),
      }.length;
    }

    for (final song in ['G', 'E']) {
      for (final style in ['Uptempo', 'Hardstyle', 'Slowtempo']) {
        expect(
          distinct(song, style),
          greaterThanOrEqualTo(4),
          reason: '$song $style',
        );
      }
    }
    expect(distinct('R', 'Uptempo'), greaterThanOrEqualTo(4));
  });

  test('the editor\'s start and stop count win over the take', () {
    final g = goldenSongs['G']!;
    final o = preset('Uptempo', randomize: Randomize.lots);
    final a = _scaled(g, o);
    var withRoom = 0;
    for (var t = 1; t <= 8; t++) {
      final base = planFor(g, o, take: t);
      final si = base.scriptParts.lastIndexWhere((p) => p.isDrop);
      final sp = base.scriptParts[si];
      final edits = ZaagEdits(
        input: 'song',
        blocks: base.blockOn.length,
        parts: {
          for (var b = sp.firstBlock; b < sp.firstBlock + sp.bars ~/ 4; b++)
            b: const BlockEdit(open: DropOpen.full, stopCount: 1),
        },
      );
      final plan = planFor(g, o, take: t, edits: edits);
      final sec = plan.kickSections[si];
      expect(
        plan.openers.where((op) => (op.start - sec.start).abs() < 1e-3),
        isEmpty,
        reason: 'take $t',
      );
      // One stop where the drop has room for one (a short last drop has
      // no phrase end to stop at).
      final room = stopCandidates(
        plan.scriptParts[si],
        o.pauses,
        open: DropOpen.full,
        extra: true,
      ).length;
      if (room > 0) withRoom++;
      expect(
        stopBarsIn(plan, a, sec).length,
        math.min(1, room),
        reason: 'take $t',
      );
    }
    expect(withRoom, greaterThanOrEqualTo(4));
  });
}
