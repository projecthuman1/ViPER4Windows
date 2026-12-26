// The structure randomizer on its own (pure, no planner): what scriptTake
// gives each part of a few typical layouts, with the dice off and on, the
// options and the editor's values, and every rule of the plan's B1-B8 over
// many takes; and planNotes on hand-made and real plans.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_golden_test.dart' show goldenSongs, goldenPlan;
import 'zaag_plan_checks.dart';

/// The dice of [take] at [level] (as [StructureDice.forTake] makes them).
StructureDice _dice(Randomize level, int take) =>
    StructureDice(level, runSeed(0x51A7E5, take, 0));

/// A song bar for the style's kick tempo (one kick beat per song beat).
double _barSec(ZaagOptions o) => 240 / o.targetBpm;

/// One kick part as planKicks describes it. [dropIdx] -1: not a drop.
/// [autoReroll]: the reroll the planner's own build was drawn with (kept
/// apart from [edit] so the reroll test changes only the script's draws).
ScriptPart _part(
  ZaagOptions main, {
  required int si,
  required int firstBlock,
  required int bars,
  required int dropIdx,
  required int drops,
  required int breakBars,
  bool loudBreak = false,
  bool loudBuild = false,
  bool looseBuild = false,
  int perBar = 4,
  int autoRoll = 4,
  int longRoll = 8,
  BlockEdit edit = const BlockEdit(),
  int autoReroll = 0,
  int baseSeed = 4242,
  PartStop userGap = PartStop.auto,
}) {
  final barSec = _barSec(main);
  final isDrop = dropIdx >= 0;
  final isLast = drops >= 2 && dropIdx == drops - 1;
  final chops = main.pauses == Pauses.chops;
  final fake = fakeDropRule(main.kickKind, main, bars * barSec, barSec / 4);
  final fast = main.targetBpm >= 140;
  final gapOn = switch (userGap) {
    PartStop.auto => main.pauses != Pauses.off && main.dropStops,
    PartStop.none => false,
    _ => true,
  };
  return ScriptPart(
    si: si,
    firstBlock: firstBlock,
    bars: bars,
    phraseLen: phraseLenOf(main),
    perBar: perBar,
    dropIdx: dropIdx,
    startSec: firstBlock * 4 * barSec,
    barSec: barSec,
    isDrop: isDrop,
    isFirstDrop: dropIdx == 0,
    isLastDrop: isLast,
    fakeEligible: fake,
    autoMuted: si == 0 && isDrop && fake,
    autoBuild: isDrop
        ? autoBuildKind(
            baseSeed: baseSeed,
            firstBlock: firstBlock,
            reroll: autoReroll,
            dropIdx: dropIdx,
            first: si == 0,
            isLast: isLast,
            part: main,
            chops: chops,
          )
        : BuildStyle.none,
    autoRollBars: isDrop ? autoRoll : 0,
    longRollBars: isDrop ? longRoll : 0,
    breakBars: breakBars,
    gapBeats: !isDrop || !gapOn
        ? 0.5
        : fast
        ? (isLast ? 4 : 2)
        : (isLast ? 2 : 1),
    userGap: userGap,
    loudBreak: loudBreak,
    loudBuild: loudBuild,
    looseBuild: looseBuild,
    o: main,
    edit: edit,
  );
}

/// A layout: its parts and whether the planner forced a quiet intro.
typedef _Layout = ({String name, List<ScriptPart> parts, bool introForced});

/// Drops of [bars] after a 16-bar forced intro, 16-bar breaks between.
List<ScriptPart> _drops(
  ZaagOptions o,
  List<int> bars, {
  Set<int> loudBefore = const {},
  Map<int, BlockEdit> edits = const {},
  int perBar = 4,
  int baseSeed = 4242,
}) {
  final out = <ScriptPart>[];
  var block = 4;
  for (var i = 0; i < bars.length; i++) {
    out.add(
      _part(
        o,
        si: i,
        firstBlock: block,
        bars: bars[i],
        dropIdx: i,
        drops: bars.length,
        breakBars: 16,
        loudBreak: loudBefore.contains(i),
        loudBuild: loudBefore.contains(i),
        perBar: perBar,
        baseSeed: baseSeed,
        edit: edits[i] ?? const BlockEdit(),
      ),
    );
    block += bars[i] ~/ 4 + 4;
  }
  return out;
}

/// The four layouts of the plan's B10.
List<_Layout> _layouts(ZaagOptions o, {int perBar = 4, int baseSeed = 4242}) =>
    [
      (
        name: '32/32/48',
        parts: _drops(o, [32, 32, 48], perBar: perBar, baseSeed: baseSeed),
        introForced: true,
      ),
      (
        name: '16/16',
        parts: _drops(o, [16, 16], perBar: perBar, baseSeed: baseSeed),
        introForced: true,
      ),
      (
        name: 'block 0 + 2 drops',
        parts: [
          _part(
            o,
            si: 0,
            firstBlock: 0,
            bars: 32,
            dropIdx: -1,
            drops: 2,
            breakBars: 0,
            perBar: perBar,
            baseSeed: baseSeed,
          ),
          _part(
            o,
            si: 1,
            firstBlock: 12,
            bars: 32,
            dropIdx: 0,
            drops: 2,
            breakBars: 16,
            perBar: perBar,
            baseSeed: baseSeed,
          ),
          _part(
            o,
            si: 2,
            firstBlock: 24,
            bars: 32,
            dropIdx: 1,
            drops: 2,
            breakBars: 16,
            perBar: perBar,
            baseSeed: baseSeed,
          ),
        ],
        introForced: false,
      ),
      (
        name: 'loud break before drop 2',
        parts: _drops(
          o,
          [32, 32, 48],
          loudBefore: {1},
          perBar: perBar,
          baseSeed: baseSeed,
        ),
        introForced: true,
      ),
    ];

TakeScript _take(
  StructureDice dice,
  ZaagOptions o,
  List<ScriptPart> parts, {
  bool introForced = true,
}) => scriptTake(
  dice,
  o,
  parts,
  introForced: introForced,
  barSec: _barSec(o),
  beatSec: _barSec(o) / 4,
);

/// The opening that plays on [p].
DropOpen _openKind(ScriptPart p, PartScript ps) => ps.open != DropOpen.auto
    ? ps.open
    : (p.autoMuted ? DropOpen.mutedBass : DropOpen.full);

/// The build that plays into [p] (no editor values in the rule runs).
BuildStyle _buildKind(ScriptPart p, PartScript ps) {
  final want = p.edit.build != BuildStyle.auto ? p.edit.build : ps.build;
  if (want == BuildStyle.none) return BuildStyle.none;
  if (p.edit.build == BuildStyle.auto && !p.o.builds) return BuildStyle.none;
  if (want == BuildStyle.auto) return p.autoBuild;
  if (want == BuildStyle.dive && p.si == 0) return BuildStyle.roll;
  return want;
}

/// How many of the sorted bars [c] fit at least [d] bars apart.
int _cap(List<int> c, int d) {
  var n = 0;
  int? last;
  for (final x in c) {
    if (last == null || x - last >= d) {
      n++;
      last = x;
    }
  }
  return n;
}

/// The plan's per-group stop maximum per 32 bars (none in the Latin
/// group: its kick program chops by itself).
int _perGroup(ZaagOptions main, ZaagOptions part) {
  if (styleGroupOf(main, part) == StyleGroup.latin) return 0;
  if (main.pauses == Pauses.lots) return 5;
  return switch (styleGroupOf(main, part)) {
    StyleGroup.hard => 5,
    StyleGroup.hardstyle || StyleGroup.slow => 2,
    _ => 4,
  };
}

/// Every rule of B2-B8 on one script; [why] names the case.
void _expectRules(
  TakeScript s,
  StructureDice dice,
  ZaagOptions main,
  List<ScriptPart> parts,
  bool introForced,
  String why,
) {
  final lots = dice.lots;
  final budget = lots ? 2 : 1;
  final chops = main.pauses == Pauses.chops;
  void check(bool ok, String what) => expect(ok, isTrue, reason: '$why: $what');

  // B2: the intro and the fade.
  ScriptPart? first;
  for (final p in parts) {
    if (p.isFirstDrop) first ??= p;
  }
  check(s.intro != IntroStyle.filtered, 'filtered is stored as auto');
  if (s.intro == IntroStyle.clean) {
    check(introForced, 'clean needs a forced intro');
  }
  if (s.intro == IntroStyle.openEarly) {
    check(introForced, 'opening early needs a forced intro');
    check(
      styleGroupOf(main, (first ?? parts.first).o) == StyleGroup.latin,
      'only the Latin group opens early',
    );
  }
  if (s.intro != IntroStyle.auto) {
    check(
      introForced || parts.first.breakBars > 0,
      'an intro look needs an intro',
    );
  }
  if (s.intro == IntroStyle.kicks) {
    check(
      first!.o.variation != Variation.subtle,
      'no kick tease before a subtle drop',
    );
    check(
      _openKind(first, s.part(first.si)) != DropOpen.mutedBass,
      'kick tease never with a muted first drop',
    );
    check(
      lots ||
          (styleGroupOf(main, first.o) != StyleGroup.slow &&
              styleGroupOf(main, first.o) != StyleGroup.latin),
      'slow and Latin styles tease only at Lots',
    );
  }
  if (s.fadeBars != null) {
    check(lots && main.ending == Ending.fade && s.fadeBars == 16, 'fade');
  }
  check(
    (s.intro != IntroStyle.auto ? 1 : 0) + (s.fadeBars != null ? 1 : 0) <=
        budget,
    'take-wide budget',
  );

  var muted = 0, teases = 0, phrase4 = 0;
  ScriptPart? prevDrop;
  PartScript? prevPs;
  final counts = <int, int>{};
  final caps = <int, int>{};
  for (final p in parts) {
    final ps = s.part(p.si);
    final at = 'part ${p.si}';
    final g = styleGroupOf(main, p.o);
    final latin = g == StyleGroup.latin;
    final open = _openKind(p, ps);
    final build = _buildKind(p, ps);

    // B8: the budget (the Latin group's builds are its own palette).
    final big = [
      ps.open != DropOpen.auto,
      ps.build != BuildStyle.auto && !latin,
      ps.breakdownAt != null,
      ps.switches != SwitchPlan.auto,
      ps.tease,
    ].where((x) => x).length;
    // Straight in on the planner's muted start is a song rule's (a
    // kick-tease intro, a bright style) or where an opening the budget
    // dropped falls back to (never the muted start): it may come on top.
    final straight = p.autoMuted && ps.open == DropOpen.full ? 1 : 0;
    check(big - straight <= budget, '$at: $big big changes');

    if (!p.isDrop) {
      check(
        ps.open == DropOpen.auto &&
            ps.build == BuildStyle.auto &&
            ps.gap == null &&
            ps.pickup == null &&
            ps.breakdownAt == null &&
            !ps.tease &&
            ps.end == DropEnd.auto,
        '$at: no drop choices on a part that is no drop',
      );
    } else {
      // B3: openers.
      if (open == DropOpen.mutedBass) muted++;
      if (p.isFirstDrop) {
        check(open != DropOpen.halfTime, '$at: first drop never half-time');
        if (brightStyle(main)) {
          check(open != DropOpen.mutedBass, '$at: bright: no muted start');
        }
        if (ps.open == DropOpen.mutedBass) {
          check(
            lots &&
                g == StyleGroup.hardstyle &&
                p.o.variation != Variation.subtle,
            '$at: a first-drop muted start the planner does not play',
          );
        }
        if (open == DropOpen.filtered) {
          check(
            !introForced || s.intro == IntroStyle.clean,
            '$at: filtered first drop after a filtered intro',
          );
        }
      } else if (ps.open == DropOpen.mutedBass) {
        check(p.fakeEligible, '$at: muted start on a drop that cannot');
      }
      if (p.loudBreak && !p.isFirstDrop) {
        check(
          open == DropOpen.full || open == DropOpen.kickSolo,
          '$at: after a loud break $open',
        );
      }
      if (p.isLastDrop) {
        check(
          open == DropOpen.full || open == DropOpen.mutedBass,
          '$at: last drop $open',
        );
      }
      if (open == DropOpen.halfTime || ps.open == DropOpen.mutedBass) {
        check(p.bars >= 16, '$at: $open needs 16 bars');
      }
      if (open != DropOpen.full) check(p.bars >= 8, '$at: $open needs 8 bars');
      if (g == StyleGroup.rolling) {
        check(
          ps.open != DropOpen.mutedBass && open != DropOpen.halfTime,
          '$at: rolling $open',
        );
      }
      if (prevDrop != null) {
        check(
          open == DropOpen.full ||
              _openKind(prevDrop, prevPs!) == DropOpen.full,
          '$at: two openings in a row',
        );
      }
      if (open == DropOpen.halfTime) {
        check(build != BuildStyle.halfTime, '$at: half-time twice');
      }
      if (ps.open == DropOpen.mutedBass || ps.open == DropOpen.filtered) {
        check(
          build != BuildStyle.none && ps.gap != GapLen.slam,
          '$at: ${ps.open} needs a build and a gap',
        );
      }
      if (open == DropOpen.kickSolo) {
        check(ps.gap != GapLen.slam, '$at: solo slam');
      }

      // The Latin group: drops open at full level, short builds, never
      // the same build twice in a row, gaps and pickups the build's own.
      if (latin) {
        check(open == DropOpen.full, '$at: Latin opening $open');
        check(
          const [
            BuildStyle.auto,
            BuildStyle.short,
            BuildStyle.beatRoll,
            BuildStyle.bassCut,
            BuildStyle.rollCut,
          ].contains(ps.build),
          '$at: Latin build ${ps.build}',
        );
        check(
          build == BuildStyle.short || build.cutsBass,
          '$at: Latin build $build',
        );
        if (prevDrop != null &&
            styleGroupOf(main, prevDrop.o) == StyleGroup.latin) {
          check(
            build != _buildKind(prevDrop, prevPs!),
            '$at: the same Latin build $build twice',
          );
        }
        check(ps.gap == null && ps.pickup == null, '$at: Latin gap');
        check(ps.phraseLen == null, '$at: Latin fill density');
      }

      // B4: builds.
      if (p.isFirstDrop && !latin) {
        check(
          build == BuildStyle.roll ||
              build == BuildStyle.long ||
              build == BuildStyle.climb,
          '$at: first build $build',
        );
      }
      if (ps.build != BuildStyle.auto) {
        final k = ps.build;
        check(main.builds && p.o.builds, '$at: a build without Builds');
        if (k == BuildStyle.long) {
          check(p.longRollBars > p.autoRollBars, '$at: long that is no longer');
        }
        if (k == BuildStyle.climb) {
          check(
            !(p.loudBuild && !p.loudBreak && !p.looseBuild),
            '$at: climbing notes over a loud build',
          );
        }
        if (p.o.variation == Variation.subtle) {
          check(
            const [
                  BuildStyle.roll,
                  BuildStyle.long,
                  BuildStyle.short,
                  BuildStyle.climb,
                ].contains(k) ||
                k.cutsBass,
            '$at: subtle $k',
          );
        }
        if (k.cutsBass) check(latin, '$at: $k outside the Latin group');
        if (k == BuildStyle.none) {
          check(p.gapBeats >= 1 && !p.loudBreak, '$at: no build');
        }
        if (k == BuildStyle.dive) {
          check(chops && !p.isFirstDrop && p.si != 0, '$at: dive');
        }
        if (g == StyleGroup.rolling && !p.loudBreak) {
          check(
            const [
              BuildStyle.roll,
              BuildStyle.long,
              BuildStyle.short,
              BuildStyle.dive,
            ].contains(k),
            '$at: rolling $k',
          );
        }
        check(k != p.autoBuild, '$at: the planner\'s own build stored');
      }
      if (prevDrop != null &&
          build != BuildStyle.roll &&
          build == _buildKind(prevDrop, prevPs!)) {
        check(
          ps.build == BuildStyle.auto && prevPs.build == BuildStyle.auto,
          '$at: the same $build build twice',
        );
      }

      // B5: gap and pickups.
      if (ps.gap != null || ps.pickup != null) {
        check(p.userGap == PartStop.auto && p.gapBeats >= 1, '$at: gap/pickup');
      }
      if (p.isFirstDrop) check(ps.gap == null, '$at: first drop gap');
      if (ps.gap == GapLen.long) check(p.isLastDrop, '$at: long gap');
      if (ps.gap == GapLen.slam) {
        check(
          lots && !p.isLastDrop && !p.isFirstDrop && build != BuildStyle.none,
          '$at: slam',
        );
        check(ps.pickup == null, '$at: slam has its own pickups');
      }
      if (chops) {
        check(ps.pickup != true, '$at: chops pickups are the planner\'s');
      } else {
        check(ps.pickup != false, '$at: pickups');
      }

      // B7: breakdown and tease.
      if (ps.breakdownAt != null && latin) {
        // The chop break: in a later drop of 20 bars or more, on a 4-bar
        // line with 8 bars or more on both sides.
        final bd = ps.breakdownAt!;
        check(!p.isFirstDrop && p.bars >= 20, '$at: chop break');
        check(bd == latinBreakdownAt(p.bars), '$at: chop break at $bd');
        check(
          bd % 4 == 0 && bd >= 8 && bd + 4 <= p.bars - 8,
          '$at: chop break room',
        );
      } else if (ps.breakdownAt != null) {
        final bd = ps.breakdownAt!;
        check(
          !p.isFirstDrop &&
              p.bars >= 32 &&
              g != StyleGroup.rolling &&
              open != DropOpen.halfTime,
          '$at: breakdown',
        );
        check(bd == 8 * ((p.bars ~/ 8) ~/ 2), '$at: breakdown at $bd');
        check(bd >= 8 && bd + 4 <= p.bars - 8, '$at: breakdown room');
      }
      if (ps.tease) {
        teases++;
        check(
          !p.isFirstDrop &&
              p.breakBars >= 12 &&
              !p.loudBreak &&
              open != DropOpen.kickSolo,
          '$at: tease',
        );
      }
      if (ps.end != DropEnd.auto) {
        check(
          p.si < parts.length - 1 && !parts[p.si + 1].isLastDrop,
          '$at: drop end before the last drop',
        );
        check(ps.end != DropEnd.ring || lots, '$at: ring only at Lots');
        if (ps.end == DropEnd.bassCut) {
          check(
            latin && !parts[p.si + 1].loudBreak,
            '$at: a bass-cut end only in the Latin group, before a quiet '
            'break',
          );
        }
        check(
          ps.end != (chops ? DropEnd.cut : DropEnd.stop),
          '$at: the drop end the planner plays anyway',
        );
      }
      prevDrop = p;
      prevPs = ps;
    }

    // B7: fills, switches, rotation.
    if (ps.phraseLen != null) {
      phrase4++;
      check(
        ps.phraseLen == 4 &&
            p.si > 0 &&
            !p.isFirstDrop &&
            p.bars >= 16 &&
            p.phraseLen == 8,
        '$at: fill density',
      );
    }
    if (ps.switches != SwitchPlan.auto) {
      check(
        (p.o.pattern == KickPattern.straight ||
                p.o.pattern == KickPattern.gallop) &&
            p.o.variation == Variation.lively,
        '$at: switches on a part without them',
      );
      check(
        lots ||
            ps.switches == SwitchPlan.secondHalf ||
            ps.switches == SwitchPlan.lastPhrase,
        '$at: ${ps.switches} at Some',
      );
      // Only plans that sound other than the planner's own: one phrase
      // never switches; over two, the second half and the last phrase
      // are its own phrase 1.
      check(p.bars > 8, '$at: a switch in one phrase');
      if (ps.switches == SwitchPlan.secondHalf ||
          ps.switches == SwitchPlan.lastPhrase) {
        check(p.bars > 16, '$at: ${ps.switches} in two phrases');
      }
    }
    if (ps.rotation != null) {
      check(
        p.o.variation == Variation.wild &&
            ps.rotation! >= 0 &&
            ps.rotation! <= 2,
        '$at: rotation',
      );
    }

    // B6: stops.
    if (main.pauses == Pauses.off) {
      check(ps.stops == null, '$at: stops with pauses off');
      continue;
    }
    check(ps.stops != null, '$at: the dice place the stops');
    final c = [
      for (final r in stopCandidates(
        p,
        main.pauses,
        open: ps.open,
        breakdownAt: ps.breakdownAt,
        extra: lots,
      ))
        // The ending keeps them (a tape stop: not in the last two bars).
        if (stopBeforeEnd(
          p,
          r,
          main,
          double.infinity,
          last: p.si == parts.length - 1,
        ))
          r,
    ];
    final bars = ps.stops!.keys.toList()..sort();
    final n = bars.length;
    counts[p.si] = n;
    check(bars.every(c.contains), '$at: stops $bars off the candidates $c');
    if (p.isFirstDrop) check(bars.every((b) => b >= 8), '$at: first 8 bars');
    final hi = chops
        ? (p.bars / 8).ceil() + (lots ? 1 : 0)
        : (p.bars * _perGroup(main, p.o) / 32).ceil();
    final lo = latin
        ? 0
        : math.min(chops ? 1 : (p.bars >= 16 ? 1 : 0), c.length);
    if (latin) check(n == 0, '$at: $n stops in the Latin group');
    check(n >= lo && n <= math.max(hi, lo), '$at: $n stops (lo $lo, hi $hi)');
    caps[p.si] = math.min(hi, chops ? c.length : _cap(c, lots ? 4 : 8));
    if (!chops) {
      for (var i = 1; i < n; i++) {
        check(bars[i] - bars[i - 1] >= (lots ? 4 : 8), '$at: spacing $bars');
      }
    }
    var barKinds = 0, breaths = 0;
    StopKind? k1, k2;
    for (final r in bars) {
      final k = ps.stops![r]!;
      final end16 = (r + 1) % 16 == 0;
      if (k == StopKind.bar) barKinds++;
      if (k == StopKind.breath) breaths++;
      if (chops) {
        check(
          k == StopKind.hole ||
              k == StopKind.stutter ||
              k == StopKind.halfBar ||
              (lots && k == StopKind.twoBeats),
          '$at: chop kind $k',
        );
      } else if (end16) {
        check(k != StopKind.hole && k != StopKind.stutter, '$at: $k at 16');
        if (!lots) {
          check(
            k == StopKind.beat ||
                k == StopKind.twoBeats ||
                (k == StopKind.bar &&
                    g != StyleGroup.hardstyle &&
                    g != StyleGroup.slow),
            '$at: $k at a 16-bar end at Some',
          );
        }
        if (g == StyleGroup.slow) check(k != StopKind.bar, '$at: slow bar');
      } else {
        check(k == StopKind.beat || k == StopKind.halfBar, '$at: $k at r $r');
      }
      if (k == StopKind.stutter) check(p.perBar >= 8, '$at: stutter');
      if (k == StopKind.breath) {
        check(end16 && (ps.phraseLen ?? p.phraseLen) == 8, '$at: breath at $r');
      }
      check(!(k == k1 && k == k2), '$at: $k three times in a row');
      k2 = k1;
      k1 = k;
    }
    check(barKinds <= 1, '$at: $barKinds whole-bar stops');
    if (p.isFirstDrop) check(barKinds == 0, '$at: a whole-bar stop in drop 1');
    check(breaths <= 1, '$at: $breaths breaths');
  }
  check(muted <= 1, '$muted muted starts');
  check(teases <= 1, '$teases teases');
  check(phrase4 <= 1, '$phrase4 parts with 4-bar fills');
  // The last drop is at least as busy as the first (as far as it can be).
  final f = parts.where((p) => p.isFirstDrop).firstOrNull;
  final l = parts.where((p) => p.isLastDrop).firstOrNull;
  if (f != null && l != null && counts.containsKey(f.si)) {
    check(
      counts[l.si]! >= math.min(counts[f.si]!, caps[l.si]!),
      'last drop ${counts[l.si]} stops < first ${counts[f.si]}',
    );
  }
  // Chops: some drop gets its pickup kicks.
  if (chops && dice.on) {
    final ds = parts.where((p) => p.isDrop).toList();
    final got = ds.any(
      (p) =>
          s.part(p.si).gap == GapLen.slam ||
          (p.gapBeats >= 1 && s.part(p.si).pickup != false),
    );
    if (ds.isNotEmpty && ds.last.gapBeats >= 1) check(got, 'no pickup kicks');
  }
}

/// The styles the rule runs cover: every preset, plus a euphoric
/// hardstyle (subtle) and a style with the voice well up front.
Map<String, ZaagOptions> _styles() => {
  for (final p in zaagPresets) p.name: preset(p.name),
  'Euphoric': preset('Hardstyle')..variation = Variation.subtle,
  'Voice up': preset('Uptempo')..vocalDb = 5,
  'Latin chops': latinChopsStyle(),
};

void main() {
  test('style groups', () {
    final got = {
      for (final e in _styles().entries)
        e.key: styleGroupOf(e.value, e.value).name,
    };
    expect(got, {
      'Uptempo': 'uptempo',
      'Zaagphoric': 'uptempo',
      'Hard': 'hard',
      'Raw uptempo': 'hard',
      'Long zaag': 'uptempo',
      'High zaag': 'uptempo',
      'Frenchcore': 'uptempo',
      'Hardstyle': 'hardstyle',
      'Rawstyle': 'hardstyle',
      'Euphoric hardstyle': 'hardstyle',
      'Hardtekk': 'uptempo',
      'Tekk bounce': 'uptempo',
      'Oldschool hardcore': 'hardstyle',
      'Terror': 'rolling',
      'Industrial': 'hard',
      'Switch-up': 'hard',
      'Mix up': 'uptempo',
      'KRACH': 'hard',
      'Slowtempo': 'slow',
      'Zaagahton': 'slow',
      'Zaag bounce': 'slow',
      'Latin zaag': 'latin',
      'Latin Growl': 'latin',
      'Downtempo': 'slow',
      'Sped up': 'uptempo',
      'Happy hardcore': 'uptempo',
      'Drops only': 'uptempo',
      'Euphoric': 'hardstyle',
      'Voice up': 'uptempo',
      'Latin chops': 'latin',
    });
    final s = _styles();
    expect(euphoricStyle(s['Euphoric']!, s['Euphoric']!), isTrue);
    expect(euphoricStyle(s['Voice up']!, s['Voice up']!), isTrue);
    expect(euphoricStyle(s['Hardstyle']!, s['Hardstyle']!), isFalse);
    expect(brightStyle(s['Sped up']!), isTrue);
    expect(brightStyle(s['Voice up']!), isTrue);
    expect(brightStyle(s['Uptempo']!), isFalse);
    // The new styles' flavour comes from these modifiers (plan B1).
    for (final n in ['Euphoric hardstyle', 'Zaagphoric']) {
      expect(euphoricStyle(s[n]!, s[n]!), isTrue, reason: n);
    }
    for (final n in ['Happy hardcore', 'Euphoric hardstyle', 'Zaagphoric']) {
      expect(brightStyle(s[n]!), isTrue, reason: n);
    }
    for (final n in ['Frenchcore', 'Rawstyle', 'Tekk bounce', 'Zaag bounce']) {
      expect(euphoricStyle(s[n]!, s[n]!), isFalse, reason: n);
      expect(brightStyle(s[n]!), isFalse, reason: n);
    }
  });

  test('the grid count is the planner\'s, every style on G, E and R', () {
    for (final s in goldenSongs.entries) {
      for (final p in zaagPresets) {
        for (final take in [0, 2]) {
          final plan = goldenPlan(s.value, p, take);
          final o = preset(p.name);
          for (var si = 0; si < plan.scriptParts.length; si++) {
            // (The rhythms of a flavor bring their own.)
            if (plan.scriptParts[si].o.ownGroove) continue;
            expect(
              gridStopCount(plan.scriptParts[si], o.pauses),
              plan.gridStops[si],
              reason: '${s.key}|${p.name}|$take part $si',
            );
          }
        }
      }
    }
  });

  group('dice off', () {
    test('no options, no edits: the planner\'s own everywhere', () {
      for (final e in _styles().entries) {
        for (final l in _layouts(e.value)) {
          for (final dice in [
            StructureDice.off,
            StructureDice(Randomize.off, 99),
          ]) {
            final s = _take(dice, e.value, l.parts, introForced: l.introForced);
            expect(s.isNone, isTrue, reason: '${e.key} ${l.name}: ${s.key}');
          }
        }
      }
    });

    test('a style\'s Some does nothing at take 0', () {
      final o = preset('Uptempo', randomize: Randomize.some);
      final a = rechnungSong();
      final dice = StructureDice.forTake(a, o, 0);
      expect(dice.on, isFalse);
      expect(_take(dice, o, _layouts(o).first.parts).isNone, isTrue);
    });

    test('First drop: the option sets drop 1 only', () {
      final hs = preset('Hardstyle')..opener = DropOpen.mutedBass;
      final s = _take(StructureDice.off, hs, _drops(hs, [32, 32, 48]));
      expect(s.part(0).open, DropOpen.mutedBass);
      expect(s.part(1).open, DropOpen.auto);
      expect(s.part(2).open, DropOpen.auto);
      // On Uptempo the muted start is the planner's own (stored as auto);
      // straight in takes it away.
      final up = preset('Uptempo')..opener = DropOpen.mutedBass;
      final parts = _drops(up, [32, 32, 48]);
      expect(parts.first.autoMuted, isTrue);
      expect(_take(StructureDice.off, up, parts).isNone, isTrue);
      up.opener = DropOpen.full;
      expect(_take(StructureDice.off, up, parts).part(0).open, DropOpen.full);
      // Bar minimums still hold: a 12-bar first drop cannot start muted.
      hs.opener = DropOpen.halfTime;
      final short = _take(StructureDice.off, hs, _drops(hs, [12, 16]));
      expect(short.part(0).open, DropOpen.auto);
      // The option wins at any level over the dice.
      for (var t = 1; t <= 50; t++) {
        final o = preset('Hardstyle')..opener = DropOpen.kickSolo;
        expect(
          _take(
            _dice(Randomize.lots, t),
            o,
            _drops(o, [32, 32, 48]),
          ).part(0).open,
          DropOpen.kickSolo,
        );
      }
    });

    test(
      'Build kind: long on every drop, short on every drop but the first',
      () {
        final o = preset('Uptempo')..buildStyle = BuildStyle.long;
        var s = _take(StructureDice.off, o, _drops(o, [32, 32, 48]));
        expect(
          [for (final p in s.parts) p.build],
          [BuildStyle.long, BuildStyle.long, BuildStyle.long],
        );
        o.buildStyle = BuildStyle.short;
        s = _take(StructureDice.off, o, _drops(o, [32, 32, 48]));
        expect(
          [for (final p in s.parts) p.build],
          [BuildStyle.auto, BuildStyle.short, BuildStyle.short],
        );
        // With Builds off there is no build to change.
        o.builds = false;
        expect(_take(StructureDice.off, o, _drops(o, [32, 32])).isNone, isTrue);
      },
    );

    test('Intro: the option is the look; filtered is the planner\'s own', () {
      final o = preset('Uptempo')..intro = IntroStyle.kicks;
      final kicks = _take(StructureDice.off, o, _drops(o, [32, 32]));
      expect(kicks.intro, IntroStyle.kicks);
      // Never into the planner's muted start: drop 1 comes in straight.
      expect(kicks.part(0).open, DropOpen.full);
      for (var t = 1; t <= 200; t++) {
        final parts = _drops(o, [32, 32]);
        final s = _take(_dice(Randomize.some, t), o, parts);
        expect(s.intro, IntroStyle.kicks);
        expect(_openKind(parts[0], s.part(0)), isNot(DropOpen.mutedBass));
      }
      o.intro = IntroStyle.filtered;
      expect(_take(StructureDice.off, o, _drops(o, [32, 32])).isNone, isTrue);
      for (var t = 1; t <= 50; t++) {
        expect(
          _take(_dice(Randomize.lots, t), o, _drops(o, [32, 32])).intro,
          IntroStyle.auto,
        );
      }
    });

    test('Stops and chops: More keeps Auto\'s and adds, Fewer leaves out', () {
      for (final name in [
        'Uptempo',
        'Hard',
        'Terror',
        'Rawstyle',
        'Slowtempo',
        'Hardstyle',
      ]) {
        final o = preset(name);
        final chops = o.pauses == Pauses.chops;
        final parts = _drops(o, [32, 32, 48]);
        var changed = 0;
        for (final amount in [StopAmount.more, StopAmount.fewer]) {
          o.stopAmount = amount;
          final s = _take(StructureDice.off, o, parts);
          for (final p in parts) {
            // What Auto plays: the planner's own grid.
            final own = gridStopBars(p, o.pauses);
            final bars = s.part(p.si).stops!.keys.toList()..sort();
            final why = '$name $amount part ${p.si}: $bars, Auto $own';
            final hi = chops
                ? (p.bars / 8).ceil()
                : (p.bars * _perGroup(o, o) / 32).ceil();
            if (amount == StopAmount.more) {
              expect(bars.toSet().containsAll(own), isTrue, reason: why);
              expect(bars.length, lessThanOrEqualTo(math.max(hi, own.length)));
            } else {
              expect(own.toSet().containsAll(bars), isTrue, reason: why);
              // One fewer, never below the drop's minimum (one in 16+
              // bars); the last drop may keep more (as busy as the first).
              final want = math.min(
                own.length,
                (own.length - 1).clamp(1, math.max(1, hi)),
              );
              if (!p.isLastDrop) expect(bars.length, want, reason: why);
            }
            if (bars.length != own.length) changed++;
            for (final r in bars) {
              expect(
                s.part(p.si).stops![r],
                chops
                    ? StopKind.hole
                    : (r + 1) % 16 == 0
                    ? StopKind.twoBeats
                    : StopKind.beat,
                reason: '$why bar $r',
              );
            }
          }
        }
        // Where there is room, the option changes something.
        expect(changed, greaterThan(0), reason: name);
      }
      // Uptempo's later 32-bar drop: the grid stops once (bar 15), one
      // more adds the first of the other phrase ends.
      final o = preset('Uptempo')..stopAmount = StopAmount.more;
      var s = _take(StructureDice.off, o, _drops(o, [32, 32, 48]));
      expect(s.part(1).stops, {7: StopKind.beat, 15: StopKind.twoBeats});
      // Chops on a 32-bar first drop: Auto chops after bars 7, 15 and 23.
      // More keeps them and adds a 4-bar end in the last 8 bars (27); Fewer
      // first leaves out bar 7 (the take never chops the first drop's
      // first 8 bars). Before, both gave [15, 23]: More one fewer than Auto.
      final raw = preset('Rawstyle')..stopAmount = StopAmount.more;
      final parts = _drops(raw, [32, 32, 48]);
      expect(gridStopBars(parts[0], raw.pauses), [7, 15, 23]);
      s = _take(StructureDice.off, raw, parts);
      expect(s.part(0).stops!.keys.toList()..sort(), [7, 15, 23, 27]);
      raw.stopAmount = StopAmount.fewer;
      s = _take(StructureDice.off, raw, parts);
      expect(s.part(0).stops!.keys.toList()..sort(), [15, 23]);
    });

    // As played (stopBarsIn): per drop, More never has fewer stops than
    // Auto and Fewer never more, and each moves the total.
    test('Stops and chops as played: More >= Auto >= Fewer in every drop', () {
      var up = 0, down = 0;
      for (final s in goldenSongs.entries) {
        for (final p in zaagPresets) {
          List<int> played(StopAmount amount) {
            final o = preset(p.name)..stopAmount = amount;
            final plan = planKicks(
              s.value,
              tempoPlanFor(s.value.bpm, o).kickRatio,
              o,
              mix: o.switchUp ? switchUpStyles(o, 0) : const [],
            );
            return [
              for (final sec in plan.kickSections)
                stopBarsIn(plan, s.value, sec).length,
            ];
          }

          final auto = played(StopAmount.auto);
          final more = played(StopAmount.more);
          final fewer = played(StopAmount.fewer);
          final why =
              '${s.key}|${p.name}: more $more, auto $auto, '
              'fewer $fewer';
          expect(more.length, auto.length, reason: why);
          expect(fewer.length, auto.length, reason: why);
          for (var i = 0; i < auto.length; i++) {
            expect(more[i], greaterThanOrEqualTo(auto[i]), reason: why);
            expect(fewer[i], lessThanOrEqualTo(auto[i]), reason: why);
            up += more[i] - auto[i];
            down += auto[i] - fewer[i];
          }
        }
      }
      expect(up, greaterThan(0));
      expect(down, greaterThan(0));
    });
  });

  // planKicks drops every pause inside a fade-out ending, so the take
  // never places one there (a 16-bar fade at Lots reached into last drops).
  test('no stop inside a fade-out', () {
    final o = preset('Uptempo')..ending = Ending.fade;
    final barSec = _barSec(o);
    final parts = _drops(
      o,
      [32, 32, 48],
      edits: {2: const BlockEdit(stopCount: 4)},
    );
    final last = parts.last;
    // The song ends 36 bars into the last drop: the 8-bar fade starts at
    // its bar 28, so the stop after bar 31 would fall inside it.
    final songSec = last.startSec + 36 * barSec;
    final fade = fadeFrom(o, songSec, barSec, 8);
    expect(fade, closeTo(last.startSec + 28 * barSec, 1e-9));
    expect(stopBeforeFade(last, 23, fade), isTrue);
    expect(stopBeforeFade(last, 31, fade), isFalse);
    TakeScript take(double songSec) => scriptTake(
      StructureDice.off,
      o,
      parts,
      introForced: true,
      barSec: barSec,
      beatSec: barSec / 4,
      songSec: songSec,
    );
    expect(take(double.infinity).part(2).stops!.keys, [7, 15, 23, 31]);
    expect(take(songSec).part(2).stops!.keys, [7, 15, 23]);
    // Other endings keep every candidate.
    expect(
      fadeFrom(o..ending = Ending.natural, songSec, barSec, 8),
      double.infinity,
    );
  });

  // planKicks keeps no pause in a tape stop's slow-down (up to 2 s before
  // the cut, where the last kick part ends): a last part of 8m+1 bars had
  // a candidate in its second-to-last bar that the ending then dropped.
  test('no stop in the last two bars before a tape stop', () {
    final o = preset('Uptempo')..ending = Ending.tapeStop;
    final parts = _drops(
      o,
      [32, 33],
      edits: {1: const BlockEdit(stopCount: 4)},
    );
    final last = parts.last;
    expect(stopCandidates(last, o.pauses), contains(31));
    expect(stopBeforeEnd(last, 23, o, double.infinity, last: true), isTrue);
    expect(stopBeforeEnd(last, 31, o, double.infinity, last: true), isFalse);
    // Only the song's last part, only with a tape stop.
    expect(stopBeforeEnd(last, 31, o, double.infinity, last: false), isTrue);
    final natural = copyOf(o)..ending = Ending.natural;
    expect(
      stopBeforeEnd(last, 31, natural, double.infinity, last: true),
      isTrue,
    );
    expect(_take(StructureDice.off, o, parts).part(1).stops!.keys, [7, 15, 23]);
    expect(_take(StructureDice.off, natural, parts).part(1).stops!.keys, [
      7,
      15,
      23,
      31,
    ]);
    // The dice and More never place one there either.
    final more = copyOf(o)..stopAmount = StopAmount.more;
    final open = _drops(more, [32, 33]);
    for (var t = 0; t <= 300; t++) {
      for (final level in [Randomize.some, Randomize.lots]) {
        final dice = t == 0 ? StructureDice.off : _dice(level, t);
        final st = _take(dice, more, open).part(1).stops!;
        expect(st.keys.every((r) => r < 31), isTrue, reason: '$level $t $st');
      }
    }
  });

  // As played: a tape-stop song whose last drop runs to the end with 8m+1
  // bars keeps every stop the take placed in it.
  test('a tape-stop ending keeps every stop the take placed', () {
    // 16 quiet, 32 loud, 16 quiet, 34 loud bars to the song's end: the
    // cut falls on the last downbeat, 33 bars into the last drop.
    final a = steadySong(150, [
      ...List.filled(16, -30.0),
      ...List.filled(32, -12.0),
      ...List.filled(16, -26.0),
      ...List.filled(34, -12.0),
    ]);
    var checked = 0;
    for (final name in ['Uptempo', 'Rawstyle', 'Hardstyle']) {
      for (final level in [Randomize.some, Randomize.lots]) {
        for (var t = 1; t <= 12; t++) {
          final o = before44(preset(name, randomize: level))
            ..ending = Ending.tapeStop;
          final plan = planKicks(
            a,
            tempoPlanFor(a.bpm, o).kickRatio,
            o,
            take: t,
          );
          final si = plan.kickSections.length - 1;
          final st = plan.script.part(si).stops;
          if (st == null) continue;
          final sec = plan.kickSections[si];
          expect(
            stopBarsIn(plan, a, sec).length,
            st.length,
            reason: '$name $level $t: ${plan.scriptParts[si].bars} bars, $st',
          );
          checked++;
        }
      }
    }
    expect(checked, greaterThan(0));
  });

  group('the editor wins', () {
    test('how a drop starts', () {
      final o = preset('Uptempo', randomize: Randomize.lots);
      final parts = _drops(
        o,
        [32, 32, 48],
        edits: {1: const BlockEdit(open: DropOpen.halfTime)},
      );
      for (var t = 0; t <= 200; t++) {
        final dice = t == 0 ? StructureDice.off : _dice(Randomize.lots, t);
        expect(_take(dice, o, parts).part(1).open, DropOpen.halfTime);
      }
    });

    test('stops / chops in a drop: exactly that many, at candidate bars', () {
      for (final name in ['Uptempo', 'Hard', 'Terror']) {
        final o = preset(name);
        final chops = o.pauses == Pauses.chops;
        for (final count in [0, 1, 2, 3, 4]) {
          final parts = _drops(
            o,
            [32, 32, 48],
            edits: {1: BlockEdit(stopCount: count)},
          );
          final c = stopCandidates(parts[1], o.pauses);
          for (var t = 0; t <= 60; t++) {
            final dice = t == 0 ? StructureDice.off : _dice(Randomize.some, t);
            final st = _take(dice, o, parts).part(1).stops!;
            final why = '$name $count take $t';
            expect(st.length, math.min(count, c.length), reason: why);
            expect(st.keys.every(c.contains), isTrue, reason: why);
            if (!dice.on) {
              for (final e in st.entries) {
                expect(
                  e.value,
                  chops
                      ? StopKind.hole
                      : (e.key + 1) % 16 == 0
                      ? StopKind.twoBeats
                      : StopKind.beat,
                  reason: why,
                );
              }
            }
          }
        }
      }
    });

    test('a build picked in the editor leaves the script\'s build auto', () {
      final o = preset('Uptempo', randomize: Randomize.lots)
        ..buildStyle = BuildStyle.long;
      final parts = _drops(
        o,
        [32, 32, 48],
        edits: {
          0: const BlockEdit(build: BuildStyle.short),
          2: const BlockEdit(build: BuildStyle.none),
        },
      );
      for (var t = 0; t <= 100; t++) {
        final dice = t == 0 ? StructureDice.off : _dice(Randomize.lots, t);
        final s = _take(dice, o, parts);
        expect(s.part(0).build, BuildStyle.auto);
        expect(s.part(1).build, BuildStyle.long);
        expect(s.part(2).build, BuildStyle.auto);
      }
    });

    test('a stop the user set before a drop keeps the gap and pickups', () {
      final o = preset('Terror', randomize: Randomize.lots);
      final parts = [
        for (final p in _drops(o, [32, 32, 48]))
          _part(
            o,
            si: p.si,
            firstBlock: p.firstBlock,
            bars: p.bars,
            dropIdx: p.dropIdx,
            drops: 3,
            breakBars: 16,
            userGap: PartStop.silence,
          ),
      ];
      for (var t = 1; t <= 200; t++) {
        final s = _take(_dice(Randomize.lots, t), o, parts);
        for (final p in s.parts) {
          expect(p.gap, isNull);
          expect(p.pickup, isNull);
        }
      }
    });
  });

  group('dice on', () {
    test('the same take gives the same script', () {
      for (final e in _styles().entries) {
        for (final l in _layouts(e.value)) {
          for (final level in [Randomize.some, Randomize.lots]) {
            for (var t = 1; t <= 20; t++) {
              final a = _take(
                _dice(level, t),
                e.value,
                l.parts,
                introForced: l.introForced,
              );
              final b = _take(
                _dice(level, t),
                e.value,
                l.parts,
                introForced: l.introForced,
              );
              expect(a.key, b.key, reason: '${e.key} ${l.name} $level $t');
            }
          }
        }
      }
    });

    test('every rule, every style, every layout, takes 1-2000', () {
      final styles = _styles();
      var checked = 0;
      final seen = <String, Set<String>>{};
      for (final e in styles.entries) {
        // Rolling kicks play 8 kick beats per bar (stutters allowed).
        final perBar = e.value.pattern == KickPattern.roll ? 8 : 4;
        for (var li = 0; li < 4; li++) {
          for (final level in [Randomize.some, Randomize.lots]) {
            for (var t = 1; t <= 2000; t++) {
              // The planner's own builds change with the take too.
              final l = _layouts(e.value, perBar: perBar, baseSeed: t)[li];
              final dice = _dice(level, t);
              final s = _take(
                dice,
                e.value,
                l.parts,
                introForced: l.introForced,
              );
              _expectRules(
                s,
                dice,
                e.value,
                l.parts,
                l.introForced,
                '${e.key} ${l.name} $level take $t: ${s.key}',
              );
              checked++;
              // What the runs reached (each kind of choice turns up).
              final what = seen.putIfAbsent(level.name, () => {});
              for (final p in s.parts) {
                what.add('open ${p.open.name}');
                what.add('build ${p.build.name}');
                if (p.gap != null) what.add('gap ${p.gap!.name}');
                if (p.breakdownAt != null) what.add('breakdown');
                if (p.tease) what.add('tease');
                if (p.phraseLen != null) what.add('fills 4');
                what.add('end ${p.end.name}');
                what.add('switch ${p.switches.name}');
                for (final k in p.stops?.values ?? const <StopKind>[]) {
                  what.add('stop ${k.name}');
                }
              }
              what.add('intro ${s.intro.name}');
              if (s.fadeBars != null) what.add('fade');
            }
          }
        }
      }
      expect(checked, _styles().length * 4 * 2 * 2000);
      final lots = seen['lots']!;
      for (final k in [
        for (final o in DropOpen.values) 'open ${o.name}',
        for (final b in BuildStyle.values) 'build ${b.name}',
        'gap long',
        'gap slam',
        'breakdown',
        'tease',
        'fills 4',
        for (final e in DropEnd.values) 'end ${e.name}',
        'switch secondHalf',
        'switch lastPhrase',
        'switch none',
        'switch pushes',
        for (final k in StopKind.values) 'stop ${k.name}',
        'intro clean',
        'intro kicks',
        'intro openEarly',
        'fade',
      ]) {
        expect(lots, contains(k));
      }
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('every rule on the planner\'s own parts (G, E, R, takes 1-16)', () {
      var checked = 0;
      for (final s in goldenSongs.entries) {
        for (final p in zaagPresets) {
          for (var t = 1; t <= 16; t++) {
            final plan = goldenPlan(s.value, p, t);
            final o = preset(p.name);
            for (final level in [Randomize.some, Randomize.lots]) {
              final dice = _dice(level, t);
              final script = scriptTake(
                dice,
                o,
                plan.scriptParts,
                introForced: plan.introForced,
                barSec: plan.barSec,
                beatSec: plan.barSec / 4,
              );
              _expectRules(
                script,
                dice,
                o,
                plan.scriptParts,
                plan.introForced,
                '${s.key}|${p.name}|$t $level: ${script.key}',
              );
              checked++;
            }
          }
        }
      }
      expect(checked, greaterThan(0));
    });

    test('the muted-bass start: 40 % at Some, 30 % at Lots, never bright', () {
      double share(
        ZaagOptions o,
        Randomize level, {
        Map<int, BlockEdit> edits = const {},
      }) {
        final parts = _drops(o, [32, 32, 48], edits: edits);
        var muted = 0;
        for (var t = 1; t <= 2000; t++) {
          final s = _take(_dice(level, t), o, parts);
          if (_openKind(parts[0], s.part(0)) == DropOpen.mutedBass) muted++;
        }
        return muted / 2000;
      }

      final up = preset('Uptempo')..intro = IntroStyle.filtered;
      expect(_drops(up, [32]).first.autoMuted, isTrue);
      expect(share(up, Randomize.some), closeTo(0.40, 0.06));
      expect(share(up, Randomize.lots), closeTo(0.30, 0.06));
      expect(share(preset('Sped up'), Randomize.some), 0);
      expect(share(preset('Sped up'), Randomize.lots), 0);
      // Hardstyle kicks never play the planner's muted start.
      expect(share(preset('Hardstyle'), Randomize.some), 0);
      // A build that fills drop 1's budget (the Build kind option, or the
      // editor's) never brings the muted start back: an opening the
      // budget drops comes in straight (before: muted on every take).
      for (final b in [BuildStyle.long, BuildStyle.climb]) {
        final o = copyOf(up)..buildStyle = b;
        expect(share(o, Randomize.some), closeTo(0.40, 0.06), reason: b.name);
        expect(share(o, Randomize.lots), closeTo(0.30, 0.06), reason: b.name);
      }
      expect(
        share(
          up,
          Randomize.some,
          edits: {0: const BlockEdit(build: BuildStyle.climb)},
        ),
        closeTo(0.40, 0.06),
      );
      // A kick-tease intro and a bright style: never, whatever the build.
      for (final b in [BuildStyle.auto, BuildStyle.long, BuildStyle.climb]) {
        final kicks = copyOf(up)
          ..intro = IntroStyle.kicks
          ..buildStyle = b;
        final bright = preset('Sped up')..buildStyle = b;
        for (final level in [Randomize.some, Randomize.lots]) {
          expect(share(kicks, level), 0, reason: '${b.name} $level');
          expect(share(bright, level), 0, reason: '${b.name} $level');
          expect(
            share(
              kicks,
              level,
              edits: {0: const BlockEdit(build: BuildStyle.climb)},
            ),
            0,
            reason: '${b.name} $level',
          );
        }
      }
    });

    test('straight in by a song rule takes nothing from the budget', () {
      for (final e in {
        'kick tease': preset('Uptempo')..intro = IntroStyle.kicks,
        'bright': preset('Sped up'),
      }.entries) {
        final parts = _drops(e.value, [32, 32, 48]);
        expect(parts.first.autoMuted, isTrue, reason: e.key);
        var built = 0;
        for (var t = 1; t <= 400; t++) {
          final s = _take(_dice(Randomize.some, t), e.value, parts);
          final ps = s.part(0);
          expect(_openKind(parts[0], ps), isNot(DropOpen.mutedBass));
          // Drop 1's build still has the budget (before: never).
          if (ps.open == DropOpen.full && ps.build != BuildStyle.auto) built++;
        }
        expect(built, greaterThan(0), reason: e.key);
      }
    });

    test('a long roll with no room to be longer is the planner\'s roll', () {
      // Drop 1's long roll could only be as long as the planner's roll.
      ScriptPart drop1(ZaagOptions o, {BlockEdit edit = const BlockEdit()}) =>
          _part(
            o,
            si: 0,
            firstBlock: 4,
            bars: 32,
            dropIdx: 0,
            drops: 2,
            breakBars: 16,
            autoRoll: 4,
            longRoll: 4,
            edit: edit,
          );
      final o = preset('Hardstyle')..buildStyle = BuildStyle.long;
      final room = _part(
        o,
        si: 1,
        firstBlock: 16,
        bars: 32,
        dropIdx: 1,
        drops: 2,
        breakBars: 16,
      );
      // At Off: no change on drop 1, a long roll into drop 2.
      final off = _take(StructureDice.off, o, [drop1(o), room]);
      expect(off.part(0).build, BuildStyle.auto);
      expect(off.part(1).build, BuildStyle.long);
      // At Some it uses no budget (the option's and the editor's): the
      // dice's opening on drop 1 still plays.
      for (final parts in [
        [drop1(o), room],
        [
          drop1(
            preset('Hardstyle'),
            edit: const BlockEdit(build: BuildStyle.long),
          ),
          room,
        ],
      ]) {
        var opened = 0;
        for (var t = 1; t <= 400; t++) {
          final s = _take(_dice(Randomize.some, t), o, parts);
          expect(s.part(0).build, BuildStyle.auto);
          if (s.part(0).open != DropOpen.auto) opened++;
        }
        expect(opened, greaterThan(0));
      }
    });

    test('a switch that sounds like the planner\'s own is its own', () {
      // Lively straight kicks: one phrase never switches; over two, the
      // second half and the last phrase are the planner's phrase 1.
      final o = preset('Uptempo', randomize: Randomize.lots);
      expect(o.variation, Variation.lively);
      for (final bars in [8, 16, 24]) {
        final seen = <SwitchPlan>{};
        for (var t = 1; t <= 300; t++) {
          final parts = _drops(o, [bars, 32]);
          seen.add(_take(_dice(Randomize.lots, t), o, parts).part(0).switches);
        }
        final want = switch (bars) {
          8 => {SwitchPlan.auto},
          16 => {SwitchPlan.auto, SwitchPlan.none, SwitchPlan.pushes},
          _ => SwitchPlan.values.toSet()..remove(SwitchPlan.oddPhrases),
        };
        expect(seen, want, reason: '$bars bars');
      }
    });

    test('variety: Uptempo\'s 3 drops get many different scripts', () {
      final o = preset('Uptempo');
      final parts = _drops(o, [32, 32, 48]);
      final keys = {
        for (var t = 1; t <= 32; t++)
          _take(_dice(Randomize.some, t), o, parts).key,
      };
      expect(keys.length, greaterThanOrEqualTo(6));
      // Some changes: not every take changes the opener or the build.
      var big = 0;
      for (var t = 1; t <= 200; t++) {
        final s = _take(_dice(Randomize.some, t), o, parts);
        if (s.parts.any(
          (p) => p.open != DropOpen.auto || p.build != BuildStyle.auto,
        )) {
          big++;
        }
      }
      expect(big, inInclusiveRange(40, 199));
    });

    // A middle drop after a loud build (climb masked) with no room for a
    // longer roll (long masked), between two plain drops.
    List<ScriptPart> maskedMiddle(ZaagOptions o) => [
      for (var i = 0; i < 3; i++)
        _part(
          o,
          si: i,
          firstBlock: 4 + 12 * i,
          bars: 32,
          dropIdx: i,
          drops: 3,
          breakBars: 16,
          loudBuild: i == 1,
          autoRoll: 4,
          longRoll: i == 1 ? 4 : 8,
        ),
    ];

    test('a masked build draws again among the allowed kinds', () {
      // Zaagphoric's middle drop weighs long, climb and half-time only:
      // with long and climb masked every change is a half-time build
      // (before: a roll for three in four picks).
      final o = preset('Zaagphoric');
      final parts = maskedMiddle(o);
      expect(parts[2].autoBuild, isNot(BuildStyle.halfTime));
      final seen = <BuildStyle>{};
      for (var t = 1; t <= 400; t++) {
        seen.add(_take(_dice(Randomize.some, t), o, parts).part(1).build);
      }
      final changed = seen.difference({BuildStyle.auto});
      expect(
        changed,
        parts[1].autoBuild == BuildStyle.halfTime
            ? isEmpty
            : {BuildStyle.halfTime},
      );
    });

    test('a roll only when every other kind is masked', () {
      // Subtle euphoric: half-time is a climb, masked on the loud build.
      final o = preset('Zaagphoric')..variation = Variation.subtle;
      final parts = maskedMiddle(o);
      final seen = <BuildStyle>{};
      for (var t = 1; t <= 400; t++) {
        seen.add(_take(_dice(Randomize.some, t), o, parts).part(1).build);
      }
      expect(
        seen.difference({BuildStyle.auto}),
        parts[1].autoBuild == BuildStyle.roll ? isEmpty : {BuildStyle.roll},
      );
    });

    test('loud-break drops mostly build with more than a roll', () {
      final o = preset('Uptempo');
      final parts = _drops(o, [32, 32, 32, 32], loudBefore: {1, 2});
      var rolls = 0, builds = 0;
      for (var t = 1; t <= 400; t++) {
        final s = _take(_dice(Randomize.some, t), o, parts);
        for (final si in [1, 2]) {
          final b = s.part(si).build == BuildStyle.auto
              ? parts[si].autoBuild
              : s.part(si).build;
          builds++;
          if (b == BuildStyle.roll) rolls++;
        }
      }
      expect(rolls / builds, lessThan(0.45));
    });

    test('a new idea for part 2 re-rolls part 2 only', () {
      for (final name in ['Uptempo', 'Hard', 'Hardstyle', 'Terror']) {
        final o = preset(name);
        final perBar = o.pattern == KickPattern.roll ? 8 : 4;
        final base = _drops(o, [32, 32, 32, 32, 48], perBar: perBar);
        final rerolled = _drops(
          o,
          [32, 32, 32, 32, 48],
          perBar: perBar,
          edits: {2: const BlockEdit(reroll: 3)},
        );
        var moved = 0;
        for (final level in [Randomize.some, Randomize.lots]) {
          for (var t = 1; t <= 500; t++) {
            final a = _take(_dice(level, t), o, base);
            final b = _take(_dice(level, t), o, rerolled);
            final why = '$name $level $t: ${a.key} / ${b.key}';
            expect(a.intro, b.intro, reason: why);
            expect(a.fadeBars, b.fadeBars, reason: why);
            expect(a.part(0).key, b.part(0).key, reason: why);
            expect(a.part(1).key, b.part(1).key, reason: why);
            if (a.part(2).key != b.part(2).key) moved++;
            for (var si = 3; si < 5; si++) {
              final x = a.part(si), y = b.part(si);
              expect(x.stops?.toString(), y.stops?.toString(), reason: why);
              expect(x.end, y.end, reason: why);
              expect(x.switches, y.switches, reason: why);
              expect(x.rotation, y.rotation, reason: why);
              expect(x.breakdownAt, y.breakdownAt, reason: why);
              expect(x.tease, y.tease, reason: why);
              if (x.open != y.open) {
                expect(
                  [
                    x.open,
                    y.open,
                  ].any((k) => k == DropOpen.auto || k == DropOpen.full),
                  isTrue,
                  reason: why,
                );
              }
              if (x.build != y.build) {
                expect(
                  [
                    x.build,
                    y.build,
                  ].any((k) => k == BuildStyle.auto || k == BuildStyle.roll),
                  isTrue,
                  reason: why,
                );
              }
              if (x.pickup != y.pickup) {
                expect(
                  x.pickup == null || y.pickup == null,
                  isTrue,
                  reason: why,
                );
              }
              if (x.gap != y.gap) {
                expect(x.gap == null || y.gap == null, isTrue, reason: why);
              }
              if (x.phraseLen != y.phraseLen) {
                expect(
                  x.phraseLen == null || y.phraseLen == null,
                  isTrue,
                  reason: why,
                );
              }
            }
          }
        }
        expect(moved, greaterThan(500), reason: name);
      }
    });

    test('Stops and chops: more and fewer move the count', () {
      final o = preset('Hard');
      final parts = _drops(o, [32, 32, 48]);
      int total(StopAmount amount) {
        o.stopAmount = amount;
        var n = 0;
        for (var t = 1; t <= 300; t++) {
          final s = _take(_dice(Randomize.some, t), o, parts);
          for (final p in s.parts) {
            n += p.stops!.length;
          }
        }
        return n;
      }

      final fewer = total(StopAmount.fewer);
      final auto = total(StopAmount.auto);
      final more = total(StopAmount.more);
      expect(fewer, lessThan(auto));
      expect(auto, lessThan(more));
    });

    test('Structure dice from the song and the take', () {
      final o = preset('Uptempo', randomize: Randomize.some);
      final a = rechnungSong();
      final parts = _drops(o, [32, 32, 48]);
      final d1 = StructureDice.forTake(a, o, 1);
      final d2 = StructureDice.forTake(a, o, 2);
      expect(_take(d1, o, parts).key, _take(d1, o, parts).key);
      final keys = {
        for (var t = 1; t <= 8; t++)
          _take(StructureDice.forTake(a, o, t), o, parts).key,
      };
      expect(keys.length, greaterThan(1));
      expect(d1.seed, isNot(d2.seed));
    });
  });

  group('notes', () {
    test('plans at Off say nothing (G, E, R, every style, takes 0-3)', () {
      for (final s in goldenSongs.entries) {
        for (final p in zaagPresets) {
          for (var t = 0; t <= 3; t++) {
            final plan = goldenPlan(s.value, p, t);
            // (The Latin chops kicks vary every take, even at Off: their
            // count is the one note such a style always gets.)
            expect(
              planNotes(plan, s.value, preset(p.name)).where(
                (n) =>
                    !n.startsWith('Kicks: latin chops, ') &&
                    // (Nor are the high zaag's long kicks drawn.)
                    !(p.name == kHighStyle && n.contains('long kicks')),
              ),
              isEmpty,
              reason: '${s.key}|${p.name}|$t',
            );
          }
        }
      }
    });

    test('notes come from the plan', () {
      // 120 BPM: a 2 s bar; drops at 10 s, 70 s and 130 s.
      final a = steadySong(120, List.filled(96, -12.0));
      final main = preset('Uptempo')..ending = Ending.fade;
      final plan = ZaagPlan(
        const [],
        const [Section(10, 50), Section(70, 110), Section(130, 170)],
        const [10, 70, 130],
        0.3,
        buildDrops: const [10, 70, 130],
        buildKinds: const [BuildStyle.roll, BuildStyle.climb, BuildStyle.long],
        autoBuildKinds: const [
          BuildStyle.roll,
          BuildStyle.halfTime,
          BuildStyle.roll,
        ],
        openers: const [(start: 70, end: 72, kind: DropOpen.kickSolo)],
        // Two stops inside drop 2 where the grid has one.
        pauses: const [
          Pause(79.5, 80, cutMusic: false),
          Pause(95.5, 96, cutMusic: false),
        ],
        gridStops: const [0, 1, 0],
        // The take placed drop 2's and drop 3's stops (drop 3 has as many
        // as the grid: no news).
        script: const TakeScript(
          parts: [
            PartScript.none,
            PartScript(stops: {4: StopKind.beat, 12: StopKind.beat}),
            PartScript(stops: {}),
          ],
        ),
        breakdowns: const [Section(146, 154)],
        teases: const [Section(120, 128)],
        switchPlans: const [
          SwitchPlan.auto,
          SwitchPlan.secondHalf,
          SwitchPlan.none,
        ],
        introLook: IntroStyle.clean,
        fadeBars: 16,
      );
      expect(planNotes(plan, a, main), [
        'Intro: clean',
        // The switch does not fit in 80 characters.
        'Drop 2 (1:10): kicks alone first, climbing build, 2 stops',
        'Drop 3 (2:10): long roll, half-time break in the middle, '
            'no double-kick switch',
        'Fade over 16 bars',
      ]);
      // Without the fade ending, no fade note.
      expect(planNotes(plan, a, preset('Uptempo')).last, startsWith('Drop 3'));
    });

    test('a long roll no longer than the planner\'s roll is no news', () {
      final a = steadySong(120, List.filled(96, -12.0));
      final o = preset('Uptempo');
      ScriptPart sp(int si, double start, int longRoll) => ScriptPart(
        si: si,
        firstBlock: si * 8,
        bars: 16,
        startSec: start,
        barSec: 2,
        isDrop: true,
        autoBuild: BuildStyle.roll,
        autoRollBars: 4,
        longRollBars: longRoll,
        o: o,
      );
      final plan = ZaagPlan(
        const [],
        const [Section(10, 42), Section(70, 102)],
        const [10, 70],
        0.3,
        buildDrops: const [10, 70],
        buildKinds: const [BuildStyle.long, BuildStyle.long],
        autoBuildKinds: const [BuildStyle.roll, BuildStyle.roll],
        buildBars: const [4, 8],
        scriptParts: [sp(0, 10, 4), sp(1, 70, 8)],
      );
      expect(planNotes(plan, a, o), ['Drop 2 (1:10): long roll']);
    });

    test('openers, teases, chops and the clock', () {
      final a = steadySong(120, List.filled(96, -12.0));
      final o = preset('Terror');
      ScriptPart sp(int si, double start, {bool autoMuted = false}) =>
          ScriptPart(
            si: si,
            firstBlock: si * 8,
            bars: 16,
            startSec: start,
            barSec: 2,
            isDrop: true,
            autoMuted: autoMuted,
            o: o,
          );
      final plan = ZaagPlan(
        const [],
        const [Section(61.8, 90), Section(100, 130)],
        const [],
        0.3,
        buildDrops: const [61.8, 100],
        buildKinds: const [BuildStyle.roll, BuildStyle.roll],
        autoBuildKinds: const [BuildStyle.roll, BuildStyle.roll],
        openers: const [
          (start: 61.8, end: 65.8, kind: DropOpen.mutedBass),
          (start: 100, end: 104, kind: DropOpen.mutedBass),
        ],
        scriptParts: [sp(0, 61.8, autoMuted: true), sp(1, 100)],
        gridStops: const [0, 1],
        script: const TakeScript(
          parts: [
            PartScript.none,
            PartScript(stops: {}),
          ],
        ),
        teases: const [Section(20, 40), Section(92, 98)],
        introLook: IntroStyle.kicks,
        builds: const [Section(50, 61.8), Section(98, 100)],
        switchPlans: const [SwitchPlan.auto, SwitchPlan.lastPhrase],
      );
      // Drop 1's muted start is the planner's own: no news. Drop 2's tease
      // does not fit in 80 characters.
      expect(planNotes(plan, a, o), [
        'Intro: kick tease',
        'Drop 2 (1:40): bass muted first, no stops, '
            'double kicks in the last phrase',
      ]);
      // With room, the tease in the break before is told.
      final teased = ZaagPlan(
        const [],
        plan.kickSections,
        const [],
        0.3,
        buildDrops: plan.buildDrops,
        buildKinds: plan.buildKinds,
        autoBuildKinds: plan.autoBuildKinds,
        teases: plan.teases,
        gridStops: const [0, 0],
      );
      expect(planNotes(teased, a, o), [
        'Drop 2 (1:40): kick tease in the break before',
      ]);
      // Chops count in chops.
      final chops = ZaagPlan(
        const [],
        const [Section(61.8, 90)],
        const [],
        0.3,
        buildDrops: const [61.8],
        buildKinds: const [BuildStyle.roll],
        autoBuildKinds: const [BuildStyle.roll],
        pauses: const [
          Pause(70, 70.5, cutMusic: false),
          Pause(80, 80.5, cutMusic: false),
          Pause(84, 84.5, cutMusic: false),
        ],
        gridStops: const [2],
        script: const TakeScript(
          parts: [
            PartScript(
              stops: {4: StopKind.hole, 9: StopKind.hole, 11: StopKind.hole},
            ),
          ],
        ),
      );
      expect(planNotes(chops, a, o), ['Drop 1 (1:01): 3 chops']);
      expect(planNotes(chops, a, preset('Uptempo')), [
        'Drop 1 (1:01): 3 stops',
      ]);
      // The planner's own grid (no stops from the take) is no news, even
      // where its count differs from what played.
      final own = ZaagPlan(
        const [],
        chops.kickSections,
        const [],
        0.3,
        buildDrops: chops.buildDrops,
        buildKinds: chops.buildKinds,
        autoBuildKinds: chops.autoBuildKinds,
        pauses: chops.pauses,
        gridStops: const [2],
      );
      expect(planNotes(own, a, o), isEmpty);
      // A kick-tease look without a tease span says nothing.
      final noTease = ZaagPlan(
        const [],
        const [Section(61.8, 90)],
        const [],
        0.3,
        introLook: IntroStyle.kicks,
      );
      expect(planNotes(noTease, a, o), isEmpty);
    });

    test('at most 8 notes, drops first, each at most 80 characters', () {
      final a = steadySong(120, List.filled(400, -12.0));
      final secs = [
        for (var i = 0; i < 10; i++) Section(60.0 * i + 30, 60.0 * i + 70),
      ];
      final plan = ZaagPlan(
        const [],
        secs,
        const [],
        0.3,
        buildDrops: [for (final s in secs) s.start],
        buildKinds: List.filled(10, BuildStyle.halfTime),
        autoBuildKinds: List.filled(10, BuildStyle.roll),
        breakdowns: [for (final s in secs) Section(s.start + 8, s.start + 16)],
        switchPlans: List.filled(10, SwitchPlan.pushes),
        teases: [for (final s in secs) Section(s.start - 8, s.start - 1)],
        introLook: IntroStyle.clean,
      );
      final notes = planNotes(plan, a, preset('Uptempo'));
      expect(notes.length, 8);
      expect(notes.first, startsWith('Drop 1 (0:30): half-time build'));
      expect(notes.last, startsWith('Drop 8 (7:30)'));
      expect(notes.every((n) => n.length <= 80), isTrue, reason: '$notes');
    });
  });

  group('the Latin group', () {
    test('its weights play only its own kinds, and all of them', () {
      final o = latinChopsStyle();
      final seen = <String>{};
      for (final level in [Randomize.some, Randomize.lots]) {
        for (var t = 1; t <= 400; t++) {
          for (final l in _layouts(o, baseSeed: t)) {
            final s = _take(
              _dice(level, t),
              o,
              l.parts,
              introForced: l.introForced,
            );
            expect(
              const [
                IntroStyle.auto,
                IntroStyle.clean,
                IntroStyle.openEarly,
              ].contains(s.intro),
              isTrue,
              // A subtle style never teases its first drop.
              reason: '${l.name} $level $t: intro ${s.intro}',
            );
            seen.add('intro ${s.intro.name}');
            for (final p in l.parts) {
              final ps = s.part(p.si);
              if (!p.isDrop) continue;
              final b = _buildKind(p, ps);
              expect(
                b == BuildStyle.short || b.cutsBass,
                isTrue,
                reason: '${l.name} $level $t part ${p.si}: $b',
              );
              seen.add('build ${b.name}');
              expect(ps.stops, isEmpty);
              expect(
                const [
                  DropEnd.auto,
                  DropEnd.bassCut,
                  // (Never a full cut: the song never drops out mid-song.)
                  DropEnd.ring,
                ].contains(ps.end),
                isTrue,
              );
              seen.add('end ${ps.end.name}');
              if (ps.breakdownAt != null) seen.add('chop break');
            }
          }
        }
      }
      expect(seen, {
        'intro auto',
        'intro clean',
        'intro openEarly',
        'build short',
        'build beatRoll',
        'build bassCut',
        'build rollCut',
        'end auto',
        'end bassCut',
        'end ring',
        'chop break',
      });
    });

    test('as the last drop of a song whose stops chop: it chops its own '
        'bars, and the stops it takes over have places', () {
      final o = ZaagOptions();
      presetNamed('Uptempo')!.apply(o);
      o.pauses = Pauses.chops;
      final latin = latinChopsStyle();
      var stops = 0;
      for (final level in [Randomize.some, Randomize.lots]) {
        for (var t = 1; t <= 60; t++) {
          final own = _drops(o, [32, 32], baseSeed: t);
          final last = _drops(latin, [32, 32], baseSeed: t).last;
          final s = _take(_dice(level, t), o, [own.first, last]);
          final bars = [...?s.part(1).stops?.keys];
          stops += bars.length;
          expect(bars.toSet().length, bars.length);
          expect(bars.every((b) => b >= 0 && b < 32), isTrue);
        }
      }
      expect(stops, greaterThan(0));
    });

    test('the first drop takes any short build; the planner\'s own is the '
        '1-beat roll, then a bass-cut bar and a roll with one by turns', () {
      final o = latinChopsStyle();
      final parts = _drops(o, [32, 32, 32, 32]);
      expect(parts.first.autoBuild, BuildStyle.beatRoll);
      for (var i = 1; i < parts.length; i++) {
        expect(parts[i].autoBuild.cutsBass, isTrue);
        expect(parts[i].autoBuild, isNot(BuildStyle.beatRoll));
        expect(parts[i].autoBuild, isNot(parts[i - 1].autoBuild));
      }
      final first = <BuildStyle>{};
      for (var t = 1; t <= 300; t++) {
        final s = _take(_dice(Randomize.some, t), o, parts);
        first.add(_buildKind(parts.first, s.part(0)));
      }
      expect(first, {
        BuildStyle.short,
        BuildStyle.beatRoll,
        BuildStyle.bassCut,
        BuildStyle.rollCut,
      });
    });

    test('the chop break takes the budget only after the build: at Some '
        'about half of the long later drops get one', () {
      final o = latinChopsStyle();
      final parts = _drops(o, [16, 24, 16]);
      var got = 0;
      for (var t = 1; t <= 400; t++) {
        final s = _take(_dice(Randomize.some, t), o, parts);
        expect(s.part(0).breakdownAt, isNull, reason: 'the first drop');
        expect(s.part(2).breakdownAt, isNull, reason: 'under 20 bars');
        if (s.part(1).breakdownAt case final bd?) {
          expect(bd, 8);
          got++;
        }
      }
      expect(got, inInclusiveRange(150, 250));
      expect(latinBreakdownAt(16), isNull);
      expect(latinBreakdownAt(20), 8);
      expect(latinBreakdownAt(32), 12);
    });

    test('the percussion script: drawn only where the part plays the '
        'latin layer, take 0 the planner\'s own, takes 1-3 vary', () {
      for (final perc in Percussion.values) {
        final o = latinChopsStyle()..perc = perc;
        final parts = _drops(o, [32, 32, 32]);
        expect(_take(StructureDice.off, o, parts).isNone, isTrue);
        final keys = <String>{};
        var extrasKept = true;
        for (var t = 1; t <= 3; t++) {
          final s = _take(_dice(Randomize.some, t), o, parts);
          keys.add([for (final p in parts) s.part(p.si).perc.key].join(' '));
          for (final p in parts) {
            final ps = s.part(p.si).perc;
            if (!o.percKit.latin) {
              expect(ps.isStandard, isTrue);
              expect(s.key, isNot(contains('perc=')));
              continue;
            }
            expect(const [0, 4, 8].contains(ps.introBars), isTrue);
            expect(const [0, 1, 2].contains(ps.breakTease), isTrue);
            if (!p.isFirstDrop) expect(ps.introBars, 4);
            if (p.isFirstDrop) expect(ps.breakTease, 0);
            extrasKept &= ps.extras == PercScript.standard.extras;
          }
        }
        if (!o.percKit.latin) continue;
        expect(keys.length, greaterThan(1), reason: '${perc.name}: $keys');
        // The dembow snare alone keeps the standard extras (they are only
        // full percussion's).
        if (perc == Percussion.dembow) expect(extrasKept, isTrue);
      }
      // Full percussion: the extras come and go.
      final o = latinChopsStyle()..perc = Percussion.full;
      final parts = _drops(o, [32, 32, 32]);
      final extras = {
        for (var t = 1; t <= 40; t++)
          _take(_dice(Randomize.some, t), o, parts).part(1).perc.extras,
      };
      expect(extras, {true, false});
    });

    test('the percussion script is outside the budget and its own dice', () {
      // The same style without percussion takes the same choices.
      final on = latinChopsStyle();
      final off = latinChopsStyle()..perc = Percussion.off;
      for (var t = 1; t <= 200; t++) {
        final a = _take(_dice(Randomize.lots, t), on, _drops(on, [32, 32, 32]));
        final b = _take(
          _dice(Randomize.lots, t),
          off,
          _drops(off, [32, 32, 32]),
        );
        String strip(String k) => k.replaceAll(RegExp(r'perc=\S+ '), '');
        expect(strip(a.key), b.key, reason: 'take $t');
      }
    });
  });
}
