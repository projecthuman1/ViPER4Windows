// Zaagify's structure randomizer: what each take does with the edit's
// structure (how the intro and each drop start, the builds, where and how
// the kicks stop or chop, fills and switches), drawn from per-decision
// dice ([StructureDice]) so one decision never moves another, and the
// result card's notes on what the take did.
//
// The planner ([planKicks]) builds a [ScriptPart] per kick part, asks
// [scriptTake] for the take's [TakeScript] and plays it; [planNotes] reads
// the finished plan back.

import 'dart:math' as math;

import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

/// A kick stop or chop at a phrase end of a part. [blocksFill]: the bar
/// plays its groove up to the stop and gets no fill; holes leave the
/// bar's fill in place (its kicks inside the hole drop out).
enum StopKind {
  /// Kicks out for the bar's last song beat (today's stop).
  beat,

  /// Kicks out for stopBeats (1-2) song beats (today's 16-bar stop).
  twoBeats,

  /// Kicks out for beats 3-4.
  halfBar,

  /// Kicks out for the whole bar, the song alone (a vocal moment).
  bar,

  /// Kicks and music out for the end of the bar, at most 0.6 s.
  breath,

  /// Kicks out over beats 2-3 (today's chop).
  hole,

  /// Kicks out for the 2nd half of beats 2 and 4 (needs >= 8 kicks per
  /// bar).
  stutter;

  bool get blocksFill => index <= StopKind.breath.index;
}

/// The end of a drop. auto = the planner's (a kick stop; a hard cut with
/// chops). [bassCut]: one short kick on the last bar's 1, then the kicks
/// out and the song's bass cut for 2.5 beats (the Latin group's end
/// before a quiet break).
enum DropEnd { auto, stop, cut, ring, bassCut }

/// Where the alternate groove (straight <-> gallop) plays in a lively part.
enum SwitchPlan { auto, oddPhrases, secondHalf, lastPhrase, none, pushes }

/// The gap before a drop: [long] = planned + 2 kick beats (fast kicks) or
/// + 1 (slow), at most 1.6 s; [slam] = no gap, two pickup kicks into the
/// drop.
enum GapLen { long, slam }

/// Decision tags for [StructureDice] (one independent stream each).
abstract final class DiceTag {
  // Arrangement (WP-A).
  static const split = 1, dropLen = 2, introLen = 3, outroLen = 4;
  // Take-wide (WP-B).
  static const introLook = 10, fade = 11;
  // Per part (WP-B); index = firstBlock * 256 + sub.
  static const opener = 20,
      build = 21,
      gap = 22,
      pickup = 23,
      stopCount = 24,
      stopPlace = 25,
      stopKind = 26,
      dropEnd = 27,
      fills = 28,
      switches = 29,
      rotation = 30,
      breakdown = 31,
      tease = 32,
      perc =
          33, // the percussion script: 0 intro, 1 tease, 2 extras
      longPart = 35; // its long kicks (see planLongKicks)
  // Long kicks: whether the take has any (0), in which drop at least (1).
  static const longTake = 34;
  // The figures long kicks are played in (see zaag_figures.dart): per part,
  // which one sings high and its phrases; its chops; and for the take,
  // which part sings at least (0).
  static const highPart = 36, chopPart = 37, highTake = 38, chopKind = 39;
}

/// The structure dice of one take. Off (take 0 or Randomize.off) never
/// draws: every caller then keeps the planner's own choice.
class StructureDice {
  final Randomize level;
  final int seed;
  const StructureDice(this.level, this.seed);
  static const off = StructureDice(Randomize.off, 0);

  factory StructureDice.forTake(Analysis a, ZaagOptions o, int take) =>
      take == 0 || o.randomize == Randomize.off
      ? off
      : StructureDice(
          o.randomize,
          runSeed(songSeed(a) ^ 0x51A7E5, take & 0x7fffffff, 0),
        );

  bool get on => level != Randomize.off;
  bool get lots => level == Randomize.lots;

  /// 0 <= u < 1 for decision [tag] at [index] (and the editor's [reroll]).
  double unit(int tag, int index, {int reroll = 0}) =>
      runSeed(seed ^ ((tag * 0x2545F491) & 0x7fffffff), index, reroll) /
      0x80000000;

  bool chance(int tag, int index, double p, {int reroll = 0}) =>
      unit(tag, index, reroll: reroll) < p;

  /// Index into [weights] by cumulative weight of u; zero and negative
  /// weights are never picked; all zero gives 0.
  int pick(int tag, int index, List<double> weights, {int reroll = 0}) {
    var total = 0.0;
    var lastPositive = -1;
    for (var i = 0; i < weights.length; i++) {
      if (weights[i] > 0) {
        total += weights[i];
        lastPositive = i;
      }
    }
    if (lastPositive < 0) return 0;
    final x = unit(tag, index, reroll: reroll) * total;
    var acc = 0.0;
    for (var i = 0; i < weights.length; i++) {
      if (weights[i] <= 0) continue;
      acc += weights[i];
      if (x < acc) return i;
    }
    // Rounding at the top end: the last weight that can be picked.
    return lastPositive;
  }
}

/// One part's structure. Every field at its default means "the planner's
/// own".
class PartScript {
  final DropOpen open;

  /// [BlockEdit.build] still wins in planKicks.
  final BuildStyle build;
  final GapLen? gap;
  final bool? pickup;

  /// null = the planner's grid; {} = none; key = bar in the part.
  final Map<int, StopKind>? stops;
  final DropEnd end;
  final SwitchPlan switches;

  /// Wild rotation offset 0..2; null = the part index.
  final int? rotation;

  /// 4 or 8; null = planned.
  final int? phraseLen;

  /// First bar of a 4-bar half-time breakdown; null = none.
  final int? breakdownAt;

  /// Muffled kicks at the end of the break before this drop.
  final bool tease;

  /// The part's percussion for the take (drawn only where the part's
  /// style plays percussion; [PercScript.standard] = the planner's own).
  final PercScript perc;

  const PartScript({
    this.open = DropOpen.auto,
    this.build = BuildStyle.auto,
    this.gap,
    this.pickup,
    this.stops,
    this.end = DropEnd.auto,
    this.switches = SwitchPlan.auto,
    this.rotation,
    this.phraseLen,
    this.breakdownAt,
    this.tease = false,
    this.perc = PercScript.standard,
  });
  static const none = PartScript();

  bool get isNone =>
      open == DropOpen.auto &&
      build == BuildStyle.auto &&
      gap == null &&
      pickup == null &&
      stops == null &&
      end == DropEnd.auto &&
      switches == SwitchPlan.auto &&
      rotation == null &&
      phraseLen == null &&
      breakdownAt == null &&
      !tease &&
      perc.isStandard;

  /// Canonical text: the non-default fields by name, sorted, the stops by
  /// bar ('open=mutedBass stops={7:beat,23:twoBeats}'); '' when [isNone].
  /// The percussion reads as intro bars, break tease bars and extras
  /// ('perc=i8t1x1').
  String get key {
    final s = stops;
    final bars = s == null ? const <int>[] : (s.keys.toList()..sort());
    final f = <String, String>{
      if (breakdownAt != null) 'breakdownAt': '$breakdownAt',
      if (build != BuildStyle.auto) 'build': build.name,
      if (end != DropEnd.auto) 'end': end.name,
      if (gap != null) 'gap': gap!.name,
      if (open != DropOpen.auto) 'open': open.name,
      if (!perc.isStandard)
        'perc': 'i${perc.introBars}t${perc.breakTease}x${perc.extras ? 1 : 0}',
      if (phraseLen != null) 'phraseLen': '$phraseLen',
      if (pickup != null) 'pickup': '$pickup',
      if (rotation != null) 'rotation': '$rotation',
      if (s != null)
        'stops': '{${bars.map((b) => '$b:${s[b]!.name}').join(',')}}',
      if (switches != SwitchPlan.auto) 'switches': switches.name,
      if (tease) 'tease': 'true',
    };
    final names = f.keys.toList()..sort();
    return [for (final n in names) '$n=${f[n]}'].join(' ');
  }
}

/// The take's structure choices: one [PartScript] per kick part, the intro
/// look and the fade length.
class TakeScript {
  /// By section index; missing = [PartScript.none].
  final List<PartScript> parts;

  /// auto = the planner's look.
  final IntroStyle intro;

  /// null = 8.
  final int? fadeBars;
  const TakeScript({
    this.parts = const [],
    this.intro = IntroStyle.auto,
    this.fadeBars,
  });
  static const none = TakeScript();

  PartScript part(int si) =>
      si >= 0 && si < parts.length ? parts[si] : PartScript.none;

  bool get isNone =>
      intro == IntroStyle.auto &&
      fadeBars == null &&
      parts.every((p) => p.isNone);

  /// Canonical text: take-wide fields, then each part that is not
  /// [PartScript.none] as 'si{key}' ('' when [isNone]); trailing none
  /// parts make no difference.
  String get key => [
    if (fadeBars != null) 'fadeBars=$fadeBars',
    if (intro != IntroStyle.auto) 'intro=${intro.name}',
    for (var si = 0; si < parts.length; si++)
      if (!parts[si].isNone) '$si{${parts[si].key}}',
  ].join(' ');
}

/// What [scriptTake] knows about each kick part (built by planKicks).
class ScriptPart {
  final int si, firstBlock, bars, phraseLen;

  /// What its dice are thrown with: [firstBlock], or the block it was before
  /// the user moved it (see [Analysis.diceOf]).
  final int dice;

  /// Kick beats per song bar.
  final int perBar;

  /// Index in the plan's drops, -1 when not a drop.
  final int dropIdx;
  final double startSec, barSec;
  final bool isDrop, isFirstDrop;

  /// The last of two or more drops (planKicks' own isLast: a single drop
  /// is the first, not the last).
  final bool isLastDrop;

  /// [fakeDropRule] for this part.
  final bool fakeEligible;

  /// si == 0 && isDrop && structured && fakeEligible (today's muted-bass
  /// start).
  final bool autoMuted;

  /// [autoBuildKind] (none when no build).
  final BuildStyle autoBuild;

  /// Bars the planner's roll and a long roll get (8/4/2 by space; 0 for a
  /// part that is no drop).
  final int autoRollBars, longRollBars;

  /// Bars from the previous kick part's end (song start for si 0) to this
  /// part.
  final int breakBars;

  /// Planned gap in kick beats (0.5 = no gap).
  final double gapBeats;

  /// The user's stop at the block before (auto = none set).
  final PartStop userGap;

  /// The span before is in [loudBreakBlocks].
  final bool loudBreak;

  /// db >= 1 && blockDb[db - 1] >= hi - 3.
  final bool loudBuild;

  /// looseBass on the bar before the drop.
  final bool looseBuild;

  /// The part's own style.
  final ZaagOptions o;

  /// The editor's run-level values for the part.
  final BlockEdit edit;

  const ScriptPart({
    required this.si,
    required this.firstBlock,
    int? dice,
    required this.bars,
    this.phraseLen = 8,
    this.perBar = 4,
    this.dropIdx = -1,
    required this.startSec,
    required this.barSec,
    this.isDrop = false,
    this.isFirstDrop = false,
    this.isLastDrop = false,
    this.fakeEligible = false,
    this.autoMuted = false,
    this.autoBuild = BuildStyle.none,
    this.autoRollBars = 0,
    this.longRollBars = 0,
    this.breakBars = 0,
    this.gapBeats = 0.5,
    this.userGap = PartStop.auto,
    this.loudBreak = false,
    this.loudBuild = false,
    this.looseBuild = false,
    required this.o,
    this.edit = const BlockEdit(),
  }) : dice = dice ?? firstBlock;
}

/// Bars an opening takes: mutedBass/filtered 4 when barSec <= 1.75 (a
/// block <= 7 s, today's fakeBars) else 2; kickSolo 1 (2 when barSec <
/// 1.4); halfTime 4; full 0; auto = mutedBass bars when [autoMuted], else
/// 0.
int openerBars(DropOpen k, double barSec, {bool autoMuted = false}) =>
    switch (k) {
      DropOpen.mutedBass || DropOpen.filtered => barSec <= 1.75 ? 4 : 2,
      DropOpen.kickSolo => barSec < 1.4 ? 2 : 1,
      DropOpen.halfTime => 4,
      DropOpen.full => 0,
      DropOpen.auto => autoMuted ? openerBars(DropOpen.mutedBass, barSec) : 0,
    };

/// Bars (0-based in the part) where a stop or chop may go: some
/// (r+1)%8==0, lots (r+1)%4==0, chops (r+1)%8==0 plus, with [extra],
/// (r+1)%4==0 in the last 8 bars; never r > bars-2; r >= openerBars; not
/// inside [breakdownAt..+3]; r >= 8 in the song's first drop (every pauses
/// mode). Pauses off: none.
List<int> stopCandidates(
  ScriptPart p,
  Pauses pauses, {
  DropOpen open = DropOpen.auto,
  int? breakdownAt,
  bool extra = false,
}) {
  if (pauses == Pauses.off) return const [];
  final from = openerBars(open, p.barSec, autoMuted: p.autoMuted);
  final out = <int>[];
  for (var r = 0; r <= p.bars - 2; r++) {
    final end = r + 1;
    final grid = switch (pauses) {
      Pauses.lots => end % 4 == 0,
      Pauses.chops =>
        end % 8 == 0 || (extra && end % 4 == 0 && r >= p.bars - 8),
      _ => end % 8 == 0,
    };
    if (!grid || r < from) continue;
    if (breakdownAt != null && r >= breakdownAt && r <= breakdownAt + 3) {
      continue;
    }
    if (p.isFirstDrop && r < 8) continue;
    out.add(r);
  }
  return out;
}

/// Where a fade-out ending starts in a song of [songSec] seconds with
/// [fadeBars] bars of fade (planKicks keeps no pause after it); infinity
/// for the other endings.
double fadeFrom(
  ZaagOptions main,
  double songSec,
  double barSec,
  int fadeBars,
) => main.ending == Ending.fade && songSec.isFinite
    ? songSec - math.min(barSec * fadeBars, songSec * 0.3)
    : double.infinity;

/// Whether a stop at the end of bar [r] of [p] starts before [fadeStart]
/// (even a one-beat stop at the bar's end, the latest one).
bool stopBeforeFade(ScriptPart p, int r, double fadeStart) =>
    p.startSec + (r + 1) * p.barSec - p.barSec / 4 < fadeStart - 1e-3;

/// Whether the song's ending keeps a stop at the end of bar [r] of [p]:
/// before a fade-out ([stopBeforeFade]), and with a tape stop not in the
/// last two bars of the song's last kick part ([last]; the planner keeps
/// no pause in the slow-down, up to 2 s before the cut, and the last
/// part ends at the cut).
bool stopBeforeEnd(
  ScriptPart p,
  int r,
  ZaagOptions main,
  double fadeStart, {
  required bool last,
}) =>
    stopBeforeFade(p, r, fadeStart) &&
    !(last && main.ending == Ending.tapeStop && r >= p.bars - 2);

// ------------------------------------------------------------ the script

/// The randomizer's style families (see [styleGroupOf]); each has its own
/// weights for the intro look, the builds and the stops.
enum StyleGroup { rolling, slow, hardstyle, hard, uptempo, latin }

/// [part]'s family under the [main] style, first match wins: the Latin
/// chops program ([Fills.phrase]); rolling kicks; slow kicks; hardstyle
/// kicks (and oldschool under 190 BPM); hard (lots of stops or chops with
/// zaag or tekk kicks); else uptempo (Uptempo, Sped up, Drops only and
/// the like).
StyleGroup styleGroupOf(ZaagOptions main, ZaagOptions part) {
  if (part.fills == Fills.phrase) return StyleGroup.latin;
  if (part.pattern == KickPattern.roll) return StyleGroup.rolling;
  final k = main.kickKind;
  if (k == KickKind.slow) return StyleGroup.slow;
  if (k == KickKind.hardstyle ||
      (k == KickKind.oldschool && main.targetBpm < 190)) {
    return StyleGroup.hardstyle;
  }
  if ((main.pauses == Pauses.lots || main.pauses == Pauses.chops) &&
      (k == KickKind.zaag || k == KickKind.tekk)) {
    return StyleGroup.hard;
  }
  return StyleGroup.uptempo;
}

/// Euphoric styles (subtle hardstyle, or the voice well up front): long
/// rolls and climbing builds.
bool euphoricStyle(ZaagOptions main, ZaagOptions part) =>
    (styleGroupOf(main, part) == StyleGroup.hardstyle &&
        part.variation == Variation.subtle) ||
    main.vocalDb >= 5;

/// Bright styles (the song sped up and higher, or the voice well up
/// front): their first drop never starts with the bass muted.
bool brightStyle(ZaagOptions main) =>
    (main.feel == TempoFeel.full && main.pitchWithSpeed) || main.vocalDb >= 5;

/// The inner stops / chops the planner's own grid places in [p] (what
/// planKicks reports as [ZaagPlan.gridStops]).
int gridStopCount(ScriptPart p, Pauses pauses) =>
    gridStopBars(p, pauses).length;

/// The bars (0-based in [p]) of the planner's own grid stops / chops:
/// what [p] plays when the take places none (none on the Latin chops
/// program, which chops by itself).
List<int> gridStopBars(ScriptPart p, Pauses pauses) {
  if (pauses == Pauses.off || p.o.fills == Fills.phrase) return const [];
  final chops = pauses == Pauses.chops;
  final every = pauses == Pauses.lots
      ? (p.barSec >= 1.9 ? 4 : 8)
      : chops
      ? 8
      : (p.barSec >= 1.9 ? 8 : 16);
  return [
    for (var r = 0; r <= p.bars - 2; r++)
      if (chops
          ? (r + 1) % 8 == 0
          : gridStop(r, stopEvery: every, phraseLen: p.phraseLen, chops: false))
        r,
  ];
}

// Build kinds in the order of the build weight tables (the short
// bass-cut builds last: only the Latin group weighs them, so the other
// groups' picks are as before).
const _buildKinds = [
  BuildStyle.none,
  BuildStyle.short,
  BuildStyle.roll,
  BuildStyle.long,
  BuildStyle.climb,
  BuildStyle.halfTime,
  BuildStyle.dive,
  BuildStyle.beatRoll,
  BuildStyle.bassCut,
  BuildStyle.rollCut,
];

/// Added to a part's reroll for the second draw of a masked build pick: an
/// independent draw from the same tag and part (the editor's rerolls count
/// up from 0, far below it).
const _buildRedraw = 4096;

// Intro looks in the order of the intro weight tables (filtered is the
// planner's own look, stored as auto; opening early last, weighed only by
// the Latin group).
const _introLooks = [
  IntroStyle.auto,
  IntroStyle.clean,
  IntroStyle.kicks,
  IntroStyle.openEarly,
];

/// Intro look weights [filtered, clean, kick tease, open early].
List<double> _introWeights(StyleGroup g, bool lots) => switch (g) {
  StyleGroup.uptempo ||
  StyleGroup.hard => lots ? [50, 20, 30, 0] : [70, 15, 15, 0],
  StyleGroup.hardstyle => lots ? [40, 20, 40, 0] : [55, 15, 30, 0],
  StyleGroup.slow => lots ? [55, 30, 15, 0] : [70, 30, 0, 0],
  StyleGroup.rolling => lots ? [55, 15, 30, 0] : [75, 10, 15, 0],
  // The reference opens early half the time; the kick tease only at Lots
  // (as the slow styles).
  StyleGroup.latin => lots ? [20, 20, 15, 45] : [25, 25, 0, 50],
};

/// The Latin group's build weights in [_buildKinds] order: a 1-beat roll
/// 35, a bass-cut bar 30, a roll and a bass-cut bar 25, a short roll 10.
const _latinBuilds = <double>[0, 10, 0, 0, 0, 0, 0, 35, 30, 25];

/// Opener weights in [DropOpen.values] order (auto, full, mutedBass,
/// filtered, kickSolo, halfTime). A masked pick becomes full.
List<double> _openerWeights(ScriptPart p, ZaagOptions main, bool lots) {
  // The Latin group's drops open at full level.
  if (styleGroupOf(main, p.o) == StyleGroup.latin) return [0, 100, 0, 0, 0, 0];
  if (p.isFirstDrop) {
    if (brightStyle(main)) return [0, 60, 0, 20, 20, 0];
    if (p.autoMuted) {
      return lots ? [30, 30, 0, 25, 15, 0] : [40, 35, 0, 15, 10, 0];
    }
    return lots ? [0, 50, 10, 25, 15, 0] : [0, 70, 0, 20, 10, 0];
  }
  if (p.loudBreak) return [0, 85, 0, 0, 15, 0];
  return lots ? [0, 50, 10, 15, 10, 15] : [0, 70, 5, 10, 5, 10];
}

/// Build weights in [_buildKinds] order. A masked pick draws again among
/// the allowed kinds (a roll when none but the roll is left).
List<double> _buildWeights(
  ScriptPart p,
  ZaagOptions main,
  bool lots,
  bool chops,
) {
  final pos = p.isFirstDrop ? 0 : (p.isLastDrop ? 2 : 1);
  final dive = chops ? (lots ? 25.0 : 20.0) : 0.0;
  // After a loud break the planner's own build is mostly a climb or a
  // half-time one: a roll for half the picks made a take plainer than
  // take 0.
  if (p.loudBreak && !p.isFirstDrop) return [0, 0, 30, 20, 30, 20, 0];
  if (styleGroupOf(main, p.o) == StyleGroup.rolling) {
    return const <List<double>>[
      [0, 0, 80, 20, 0, 0, 0],
      [0, 20, 40, 0, 0, 0, 40],
      [0, 0, 50, 50, 0, 0, 0],
    ][pos];
  }
  if (euphoricStyle(main, p.o)) {
    return const <List<double>>[
      [0, 0, 40, 45, 15, 0, 0],
      [0, 0, 0, 30, 45, 25, 0],
      [0, 0, 30, 70, 0, 0, 0],
    ][pos];
  }
  if (lots) {
    return <List<double>>[
      [0, 0, 50, 25, 25, 0, 0],
      [10, 10, 15, 0, 25, 25, dive],
      [0, 0, 35, 40, 15, 10, 0],
    ][pos];
  }
  return <List<double>>[
    [0, 0, 70, 15, 15, 0, 0],
    [0, 10, 20, 0, 35, 35, dive],
    [0, 0, 55, 35, 10, 0, 0],
  ][pos];
}

/// The build that plays into [p] when the script asks for [script]: the
/// editor's pick wins; script builds play only with the part's Builds
/// switch on; a dive out of the song's first part is a roll.
BuildStyle _effBuild(ScriptPart p, BuildStyle script) {
  final want = p.edit.build != BuildStyle.auto ? p.edit.build : script;
  if (want == BuildStyle.none) return BuildStyle.none;
  if (p.edit.build == BuildStyle.auto && !p.o.builds) return BuildStyle.none;
  if (want == BuildStyle.auto) return p.autoBuild;
  if (want == BuildStyle.dive && p.si == 0) return BuildStyle.roll;
  return want;
}

/// Build [k] as it sounds on [p]: a long roll with no room to be longer
/// than the planner's roll plays that roll (nothing else in it differs).
BuildStyle _heardBuild(ScriptPart p, BuildStyle k) =>
    k == BuildStyle.long && p.longRollBars <= p.autoRollBars
    ? BuildStyle.roll
    : k;

/// Whether the dice may give [p] build [k] (B4's masks). [next]: the
/// planner's own build into the next drop (never the same non-roll kind
/// twice in a row). The short bass-cut builds fit any drop, the first
/// and subtle ones too.
bool _buildAllowed(ScriptPart p, BuildStyle k, BuildStyle? next, bool chops) {
  if (k == BuildStyle.long && p.longRollBars <= p.autoRollBars) return false;
  if (k == BuildStyle.climb && p.loudBuild && !p.loudBreak && !p.looseBuild) {
    return false;
  }
  if (p.isFirstDrop &&
      k != BuildStyle.roll &&
      k != BuildStyle.long &&
      k != BuildStyle.climb &&
      !k.cutsBass) {
    return false;
  }
  if (p.o.variation == Variation.subtle &&
      k != BuildStyle.roll &&
      k != BuildStyle.long &&
      k != BuildStyle.short &&
      k != BuildStyle.climb &&
      !k.cutsBass) {
    return false;
  }
  if (k == BuildStyle.none && p.gapBeats < 1) return false;
  if (k == BuildStyle.dive && (!chops || p.isFirstDrop || p.si == 0)) {
    return false;
  }
  if (k != BuildStyle.roll && k == next) return false;
  return true;
}

/// The opening the planner plays on [p] for [open] (auto: its own muted
/// start on [ScriptPart.autoMuted] drops, else straight in).
DropOpen _openKind(ScriptPart p, DropOpen open) => open != DropOpen.auto
    ? open
    : (p.autoMuted ? DropOpen.mutedBass : DropOpen.full);

/// [k] as stored: auto when it is what the planner plays anyway.
DropOpen _normOpen(ScriptPart p, DropOpen k) =>
    k == _openKind(p, DropOpen.auto) ? DropOpen.auto : k;

/// Whether a song rule takes the planner's muted start on [p] away: a
/// kick-tease intro never leads into it, and a bright style's first drop
/// never starts with the bass muted. Straight in is then the rule's, not
/// a change of the take's.
bool _mutedBanned(ScriptPart p, ZaagOptions main, IntroStyle intro) =>
    p.autoMuted && (intro == IntroStyle.kicks || brightStyle(main));

/// Whether the dice may give [p] opening [k] (B3's masks for the part
/// itself; the song-wide ones come after the budget).
bool _openerAllowed(
  ScriptPart p,
  DropOpen k,
  ZaagOptions main,
  IntroStyle intro,
  bool introForced,
) {
  if (k == DropOpen.auto) return !(p.isFirstDrop && intro == IntroStyle.kicks);
  if (k == DropOpen.full) return true;
  final g = styleGroupOf(main, p.o);
  if (k == DropOpen.mutedBass) {
    if (p.isFirstDrop) {
      if (g != StyleGroup.hardstyle || p.o.variation == Variation.subtle) {
        return false;
      }
      if (intro == IntroStyle.kicks) return false;
    } else if (!p.fakeEligible) {
      return false;
    }
  }
  if (p.bars < (k == DropOpen.halfTime || k == DropOpen.mutedBass ? 16 : 8)) {
    return false;
  }
  if (g == StyleGroup.rolling &&
      (k == DropOpen.mutedBass || k == DropOpen.halfTime)) {
    return false;
  }
  if (p.isLastDrop && k != DropOpen.mutedBass) return false;
  if (p.isFirstDrop && k == DropOpen.halfTime) return false;
  if (p.isFirstDrop &&
      k == DropOpen.filtered &&
      introForced &&
      intro != IntroStyle.clean) {
    return false;
  }
  return true;
}

/// Most stops per 32 bars by group (Pauses.lots: 5 for any group but the
/// Latin one, whose kick program already chops every 4th bar: none).
int _perGroup(StyleGroup g, Pauses pauses) => g == StyleGroup.latin
    ? 0
    : pauses == Pauses.lots
    ? 5
    : switch (g) {
        StyleGroup.hard => 5,
        StyleGroup.hardstyle || StyleGroup.slow => 2,
        StyleGroup.uptempo || StyleGroup.rolling => 4,
        StyleGroup.latin => 0,
      };

/// How many of the sorted bars [c] can be kept at least [spacing] bars
/// apart.
int _spacedCap(List<int> c, int spacing) {
  var n = 0;
  int? last;
  for (final x in c) {
    if (last == null || x - last >= spacing) {
      n++;
      last = x;
    }
  }
  return n;
}

/// [n] of the candidates [c], evenly spread (the i-th at candidate index
/// round((i + 1) * |c| / (n + 1)) - 1, kept distinct).
List<int> _evenStops(List<int> c, int n) {
  final out = <int>[];
  var prev = -1;
  for (var i = 0; i < n; i++) {
    var j = ((i + 1) * c.length / (n + 1)).round() - 1;
    j = math.max(j, prev + 1);
    j = math.min(j, c.length - (n - i));
    out.add(c[j]);
    prev = j;
  }
  return out;
}

/// Stop kind weights in [StopKind.values] order (beat, twoBeats, halfBar,
/// bar, breath, hole, stutter).
List<double> _stopKindWeights(StyleGroup g, bool lots, bool chops, bool end16) {
  if (chops) {
    return lots ? [0, 15, 15, 0, 0, 45, 25] : [0, 0, 15, 0, 0, 70, 15];
  }
  if (end16) {
    if (lots) {
      return g == StyleGroup.slow
          ? [20, 50, 15, 0, 15, 0, 0]
          : [20, 30, 15, 20, 15, 0, 0];
    }
    return g == StyleGroup.hardstyle || g == StyleGroup.slow
        ? [40, 60, 0, 0, 0, 0, 0]
        : [35, 50, 0, 15, 0, 0, 0];
  }
  return lots ? [55, 0, 45, 0, 0, 0, 0] : [80, 0, 20, 0, 0, 0, 0];
}

/// The planner's own stop kind at bar [r] (today's grid).
StopKind _todayKind(int r, bool chops) => chops
    ? StopKind.hole
    : ((r + 1) % 16 == 0 ? StopKind.twoBeats : StopKind.beat);

/// One part's choices while the script is worked out.
class _Work {
  DropOpen open = DropOpen.auto;
  bool openForced = false; // the editor's, the option's or a song rule's
  bool openRule = false; // straight in by a song rule (no budget)
  DropOpen openPre = DropOpen.auto; // after the budget, before song rules
  BuildStyle build = BuildStyle.auto;
  bool buildForced = false;
  GapLen? gap;
  bool? pickup;
  Map<int, StopKind>? stops;
  DropEnd end = DropEnd.auto;
  SwitchPlan switches = SwitchPlan.auto;
  int? rotation;
  int? phraseLen;
  bool ownPhrase4 = false; // this part drew the 4-bar fills itself
  int? breakdownAt;
  bool tease = false;
  PercScript perc = PercScript.standard;
}

/// Where the Latin group's chop break goes in a drop of [bars] bars: on a
/// 4-bar line about half way, with 8 bars or more on both sides; null
/// when the drop is shorter than 20 bars.
int? latinBreakdownAt(int bars) {
  final bd = 4 * (((bars - 4) ~/ 4) ~/ 2);
  return bars >= 20 && bd >= 8 && bd + 4 <= bars - 8 ? bd : null;
}

/// [p]'s percussion for the take (its style plays percussion): the snare
/// bars before the first drop (0, 4 or 8), a snare tease of 1-2 bars at
/// the end of the break before a later drop (more often at Lots), and,
/// with full percussion, whether the rim, shaker and conga fills play.
/// Each from its own sub-stream of [DiceTag.perc].
PercScript _percScript(
  StructureDice dice,
  ScriptPart p,
  int Function(ScriptPart p, int s) sub,
  bool lots,
) {
  final rr = p.edit.reroll;
  final intro = p.isFirstDrop
      ? const [0, 4, 8][dice.pick(DiceTag.perc, sub(p, 0), [
          25,
          40,
          35,
        ], reroll: rr)]
      : PercScript.standard.introBars;
  final tease = p.isDrop && !p.isFirstDrop && !p.loudBreak
      ? const [0, 1, 2][dice.pick(
          DiceTag.perc,
          sub(p, 1),
          lots ? [40, 30, 30] : [60, 25, 15],
          reroll: rr,
        )]
      : PercScript.standard.breakTease;
  // (The dembow snare alone has no extras: it keeps the standard value, so
  // its script reads as the planner's own unless the intro or tease moved.)
  final extras = p.o.percKit == Percussion.full
      ? dice.chance(DiceTag.perc, sub(p, 2), lots ? 0.75 : 0.6, reroll: rr)
      : PercScript.standard.extras;
  return PercScript(introBars: intro, breakTease: tease, extras: extras);
}

/// The take's structure: for each kick part, how its drop starts, the
/// build and gap into it, its stops and chops, its end, fills, groove
/// switches, a mid-drop breakdown and a kick tease in the break before;
/// plus the intro's look and the fade length.
///
/// Each field resolves as: the editor's value > the option > the dice
/// (when [dice] is on) > the planner's own (auto / null). With the dice
/// off, every option at auto and no editor values, this is
/// [TakeScript.none]. Every decision draws from its own dice stream
/// ([DiceTag]; per part at firstBlock * 256 + sub, with the part's
/// reroll), so one decision never moves another. Per part, at most one
/// big change at Some and two at Lots (opener, build, breakdown,
/// switches, tease, in that order; straight in by a song rule costs
/// nothing, nor does the Latin group's build (its short builds are the
/// style's own palette), and an opening the budget drops on the planner's
/// muted start comes in straight, never muted; the percussion is outside
/// the budget too); the song-wide rules after the budget
/// (one muted start, no two openings or the same build kind in a row, the
/// opening against the build and gap) only turn a choice back to auto,
/// straight in or a roll. [songSec]: the song's length, so no stop is
/// placed inside a fade-out ending (the planner would drop it); nor in
/// the last two bars of a tape-stop ending.
TakeScript scriptTake(
  StructureDice dice,
  ZaagOptions main,
  List<ScriptPart> parts, {
  required bool introForced,
  required double barSec,
  required double beatSec,
  double songSec = double.infinity,
}) {
  if (parts.isEmpty) return TakeScript.none;
  final lots = dice.lots;
  final budget = lots ? 2 : 1;
  final chops = main.pauses == Pauses.chops;
  final n = parts.length;
  int sub(ScriptPart p, int s) => p.dice * 256 + s;

  ScriptPart? firstDrop;
  for (final p in parts) {
    if (p.isFirstDrop) {
      firstDrop = p;
      break;
    }
  }

  // Take-wide: the intro look, then the fade (they share one budget).
  IntroStyle intro;
  if (main.intro != IntroStyle.auto) {
    intro = main.intro == IntroStyle.filtered ? IntroStyle.auto : main.intro;
  } else if (dice.on && (introForced || parts.first.breakBars > 0)) {
    final ref = firstDrop ?? parts.first;
    final w = _introWeights(styleGroupOf(main, ref.o), lots);
    // Clean and opening early only replace the forced look.
    if (!introForced) w[1] = w[3] = 0;
    final mutedFirst =
        firstDrop != null &&
        (firstDrop.edit.open == DropOpen.mutedBass ||
            (firstDrop.edit.open == DropOpen.auto &&
                main.opener == DropOpen.mutedBass));
    if (ref.o.variation == Variation.subtle || mutedFirst) w[2] = 0;
    intro = _introLooks[dice.pick(DiceTag.introLook, 0, w)];
  } else {
    intro = IntroStyle.auto;
  }
  int? fade;
  if (dice.on &&
      lots &&
      main.ending == Ending.fade &&
      dice.chance(DiceTag.fade, 0, 0.30) &&
      (intro != IntroStyle.auto ? 1 : 0) < budget) {
    fade = 16;
  }

  // The break tease: at most one per song, drawn for the whole take (so a
  // part's new idea never moves another part's tease).
  var teaseAt = -1;
  if (dice.on) {
    final eligible = [
      for (var si = 0; si < n; si++)
        if (parts[si].isDrop &&
            !parts[si].isFirstDrop &&
            parts[si].breakBars >= 12 &&
            !parts[si].loudBreak)
          si,
    ];
    final p1 = lots ? 0.20 : 0.10;
    if (eligible.isNotEmpty &&
        dice.chance(
          DiceTag.tease,
          0,
          1 - math.pow(1 - p1, eligible.length).toDouble(),
        )) {
      teaseAt =
          eligible[dice.pick(
            DiceTag.tease,
            1,
            List.filled(eligible.length, 1.0),
          )];
    }
  }

  final work = [for (var i = 0; i < n; i++) _Work()];
  var mutedUsed = false;
  var phrase4Used = false;
  var prevDrop = -1;
  for (var si = 0; si < n; si++) {
    final p = parts[si];
    final x = work[si];
    final rr = p.edit.reroll;
    final idx = sub(p, 0);
    final g = styleGroupOf(main, p.o);

    if (p.isDrop) {
      // The planner's own build into the next drop (never the same
      // non-roll kind twice in a row).
      BuildStyle? nextAuto;
      for (var j = si + 1; j < n; j++) {
        if (parts[j].isDrop) {
          nextAuto = _effBuild(parts[j], BuildStyle.auto);
          break;
        }
      }
      // Build.
      if (p.edit.build == BuildStyle.auto && main.builds && p.o.builds) {
        final opt = main.buildStyle;
        if (opt != BuildStyle.auto && opt != BuildStyle.none) {
          final firstKeeps =
              p.isFirstDrop &&
              (opt == BuildStyle.short || opt == BuildStyle.dive);
          if (!firstKeeps) {
            // As it sounds: a long roll with no room to be longer is the
            // planner's roll (no change, no budget, no note).
            final k = _heardBuild(p, opt);
            x.build = k == p.autoBuild ? BuildStyle.auto : k;
            x.buildForced = x.build != BuildStyle.auto;
          }
        } else if (dice.on && g == StyleGroup.latin) {
          // The Latin group's short builds (the first drop's too), never
          // the kind the drop before played, nor (rolls aside) the next
          // drop's where that one draws none of its own (picked in the
          // editor, or another group's planner build; a Latin drop left
          // on auto keeps clear of this one's itself): its whole palette
          // is the style's own, so it takes nothing from the budget.
          final prevKind = prevDrop >= 0
              ? _effBuild(parts[prevDrop], work[prevDrop].build)
              : null;
          BuildStyle? nextKind;
          for (var j = si + 1; j < n; j++) {
            if (!parts[j].isDrop) continue;
            final draws =
                parts[j].edit.build == BuildStyle.auto &&
                styleGroupOf(main, parts[j].o) == StyleGroup.latin;
            if (!draws && nextAuto != BuildStyle.roll) nextKind = nextAuto;
            break;
          }
          final w = [
            for (var i = 0; i < _buildKinds.length; i++)
              _buildKinds[i] == prevKind || _buildKinds[i] == nextKind
                  ? 0.0
                  : _latinBuilds[i],
          ];
          final k = _buildKinds[dice.pick(DiceTag.build, idx, w, reroll: rr)];
          x.build = k == p.autoBuild ? BuildStyle.auto : k;
        } else if (dice.on) {
          final w = _buildWeights(p, main, lots, chops);
          BuildStyle kindAt(int i) {
            final k = _buildKinds[i];
            return k == BuildStyle.halfTime &&
                    p.o.variation == Variation.subtle &&
                    euphoricStyle(main, p.o)
                ? BuildStyle.climb
                : k;
          }

          var k = kindAt(dice.pick(DiceTag.build, idx, w, reroll: rr));
          if (!_buildAllowed(p, k, nextAuto, chops)) {
            // A masked pick draws again among the kinds this part allows,
            // by their weights (a roll only when nothing else is left):
            // on loud-break songs most picks were masked, and a take
            // came out all rolls.
            final allowed = [
              for (var i = 0; i < w.length; i++)
                _buildAllowed(p, kindAt(i), nextAuto, chops) ? w[i] : 0.0,
            ];
            final rollAt = _buildKinds.indexOf(BuildStyle.roll);
            final others = [
              for (var i = 0; i < allowed.length; i++)
                if (i != rollAt) allowed[i],
            ];
            k = others.any((v) => v > 0)
                ? kindAt(
                    dice.pick(
                      DiceTag.build,
                      idx,
                      allowed,
                      reroll: rr + _buildRedraw,
                    ),
                  )
                : BuildStyle.roll;
          }
          x.build = k == p.autoBuild ? BuildStyle.auto : k;
          // The first drop stays strong: where the planner's own build
          // into it is no roll, long roll or climb (a dive after a part
          // from the song's start), the dice's build always stays.
          x.buildForced =
              p.isFirstDrop &&
              x.build != BuildStyle.auto &&
              !_buildAllowed(p, p.autoBuild, null, chops);
        }
      }
      // Gap and pickups (only where the user set no stop before the drop
      // and the planner leaves a gap; the Latin group's short builds run
      // straight into the drop).
      if (dice.on &&
          g != StyleGroup.latin &&
          p.userGap == PartStop.auto &&
          p.gapBeats >= 1) {
        if (p.isLastDrop) {
          if (dice.chance(DiceTag.gap, idx, 0.20, reroll: rr)) {
            x.gap = GapLen.long;
          }
        } else if (!p.isFirstDrop && lots) {
          if (dice.chance(DiceTag.gap, idx, 0.15, reroll: rr)) {
            x.gap = GapLen.slam;
          }
        }
        if (chops) {
          final keep = dice.chance(
            DiceTag.pickup,
            idx,
            lots ? 0.70 : 0.80,
            reroll: rr,
          );
          if (!keep) x.pickup = false;
        } else if (dice.chance(
          DiceTag.pickup,
          idx,
          lots ? 0.25 : 0.10,
          reroll: rr,
        )) {
          x.pickup = true;
        }
      }
      // Opener.
      if (p.edit.open != DropOpen.auto) {
        x.open = _normOpen(p, p.edit.open);
        x.openForced = true;
      } else if (p.isFirstDrop && main.opener != DropOpen.auto) {
        var k = main.opener;
        final minBars = k == DropOpen.halfTime || k == DropOpen.mutedBass
            ? 16
            : 8;
        if (k != DropOpen.full && p.bars < minBars) k = DropOpen.full;
        x.open = _normOpen(p, k);
        x.openForced = true;
      } else if (dice.on) {
        final w = _openerWeights(p, main, lots);
        var k = DropOpen.values[dice.pick(DiceTag.opener, idx, w, reroll: rr)];
        if (!_openerAllowed(p, k, main, intro, introForced)) k = DropOpen.full;
        x.open = _normOpen(p, k);
        // Straight in where a rule takes the muted start away stays, and
        // takes nothing from the budget.
        if (x.open == DropOpen.full && _mutedBanned(p, main, intro)) {
          x.openForced = x.openRule = true;
        }
      } else if (p.autoMuted && intro == IntroStyle.kicks) {
        // A kick-tease intro (the option) never leads into a muted start.
        x.open = DropOpen.full;
        x.openForced = x.openRule = true;
      }
      // Breakdown: 4 half-time bars in the middle of a long later drop;
      // in the Latin group a 4-bar chop break (staccato, a quiet roll, a
      // bass-cut bar) in a later drop of 20 bars or more, at a 4-bar line
      // with 8 bars or more on both sides (not on the rolling pattern,
      // which plays no breakdown: no dice drawn there).
      if (dice.on && g == StyleGroup.latin) {
        final bd = latinBreakdownAt(p.bars);
        if (!p.isFirstDrop &&
            p.o.pattern != KickPattern.roll &&
            bd != null &&
            dice.chance(
              DiceTag.breakdown,
              idx,
              lots ? 0.70 : 0.50,
              reroll: rr,
            )) {
          x.breakdownAt = bd;
        }
      } else if (dice.on &&
          !p.isFirstDrop &&
          p.bars >= 32 &&
          g != StyleGroup.rolling &&
          _openKind(p, x.open) != DropOpen.halfTime) {
        final bd = 8 * ((p.bars ~/ 8) ~/ 2);
        if (bd >= 8 &&
            bd + 4 <= p.bars - 8 &&
            dice.chance(
              DiceTag.breakdown,
              idx,
              lots ? 0.20 : 0.08,
              reroll: rr,
            )) {
          x.breakdownAt = bd;
        }
      }
      // Kick tease in the break before (picked take-wide above).
      if (si == teaseAt && _openKind(p, x.open) != DropOpen.kickSolo) {
        x.tease = true;
      }
    }

    // Groove switches: lively straight or gallop parts only.
    if (dice.on &&
        (p.o.pattern == KickPattern.straight ||
            p.o.pattern == KickPattern.gallop) &&
        p.o.variation == Variation.lively) {
      final w = lots
          ? <double>[35, 20, 15, 10, 20]
          : <double>[50, 25, 25, 0, 0];
      const plans = [
        SwitchPlan.auto,
        SwitchPlan.secondHalf,
        SwitchPlan.lastPhrase,
        SwitchPlan.none,
        SwitchPlan.pushes,
      ];
      var k = plans[dice.pick(DiceTag.switches, idx, w, reroll: rr)];
      // A plan that plays like the planner's own for the part's phrases is
      // its own (no budget, no note): phrase 0 always plays the main
      // groove, so one phrase never switches, and over two phrases the
      // second half and the last phrase are phrase 1, as with auto.
      final phrases = (p.bars / 8).ceil();
      if (phrases < 2 ||
          (phrases < 3 &&
              (k == SwitchPlan.secondHalf || k == SwitchPlan.lastPhrase))) {
        k = SwitchPlan.auto;
      }
      x.switches = k;
    }

    // The budget: the editor's and the options' changes always stay and
    // count first (a song rule's straight in costs nothing); then the
    // dice's, in priority order, up to the budget.
    var used = 0;
    if (x.openForced && !x.openRule && x.open != DropOpen.auto) used++;
    if (x.buildForced) used++;
    if (p.edit.build != BuildStyle.auto &&
        _heardBuild(p, p.edit.build) != p.autoBuild) {
      used++;
    }
    bool take() {
      if (used >= budget) return false;
      used++;
      return true;
    }

    if (!x.openForced && x.open != DropOpen.auto && !take()) {
      // On the planner's muted start, auto is a change of its own (the
      // muted start): a dropped opening comes in straight instead.
      x.open = p.autoMuted ? DropOpen.full : DropOpen.auto;
    }
    if (!x.buildForced &&
        x.build != BuildStyle.auto &&
        g != StyleGroup.latin &&
        !take()) {
      x.build = BuildStyle.auto;
    }
    if (x.breakdownAt != null && !take()) x.breakdownAt = null;
    if (x.switches != SwitchPlan.auto && !take()) x.switches = SwitchPlan.auto;
    if (x.tease && !take()) x.tease = false;
    x.openPre = x.open;

    if (p.isDrop) {
      final prev = prevDrop >= 0 ? parts[prevDrop] : null;
      final pw = prevDrop >= 0 ? work[prevDrop] : null;
      // Never the same non-roll build twice in a row.
      if (prev != null && !x.buildForced && x.build != BuildStyle.auto) {
        final eff = _effBuild(p, x.build);
        final pe = _effBuild(prev, pw!.build);
        if (eff != BuildStyle.roll && eff == pe) {
          final ownOk =
              p.autoBuild != pe && _buildAllowed(p, p.autoBuild, null, chops);
          x.build = ownOk || p.autoBuild == BuildStyle.roll
              ? BuildStyle.auto
              : BuildStyle.roll;
        }
      }
      final eb = _effBuild(p, x.build);
      if (x.gap == GapLen.slam && eb == BuildStyle.none) x.gap = null;
      if (x.gap == GapLen.slam) x.pickup = null; // the slam has its own
      // The opening against the song so far, the build and the gap.
      if (!x.openForced && x.open != DropOpen.auto) {
        var k = x.open;
        final pk = prev == null ? DropOpen.full : _openKind(prev, pw!.open);
        if (k == DropOpen.mutedBass && mutedUsed) k = DropOpen.full;
        if (k != DropOpen.full && prev != null && pk != DropOpen.full) {
          k = DropOpen.full;
        }
        if (k == DropOpen.halfTime && eb == BuildStyle.halfTime) {
          k = DropOpen.full;
        }
        if ((k == DropOpen.mutedBass || k == DropOpen.filtered) &&
            (eb == BuildStyle.none || x.gap == GapLen.slam)) {
          k = DropOpen.full;
        }
        if (k == DropOpen.kickSolo && x.gap == GapLen.slam) k = DropOpen.full;
        // (Muffled, the song and whoever sings in it would be lost under kicks
        // that are pressed into one with it, or that it is to lead over.)
        if (k == DropOpen.filtered &&
            (main.ownKickOf(p.o)?.flavors ?? const []).any(
              (f) => f.mix.pressK != null || f.mix.songOver != null,
            )) {
          k = DropOpen.full;
        }
        x.open = _normOpen(p, k);
      }
      if (_openKind(p, x.open) == DropOpen.mutedBass) mutedUsed = true;
      prevDrop = si;

      // The end of the drop (not before the last drop, not the last part).
      if (dice.on &&
          main.pauses != Pauses.off &&
          si < n - 1 &&
          !parts[si + 1].isLastDrop) {
        // The Latin group mostly ends a drop with the bass cut (index 3).
        final k = dice.pick(
          DiceTag.dropEnd,
          idx,
          g == StyleGroup.latin
              ? (lots ? [20, 10, 10, 60] : [25, 5, 0, 70])
              : (lots ? [55, 30, 15] : [70, 30, 0]),
          reroll: rr,
        );
        // A full cut only fits where the song itself leaves the drop: into
        // a loud break (the song plays on at drop level) it is a dropout,
        // so the draw keeps its slot (nothing reshuffles) but leaves the end
        // to the planner (auto plays the same as stop for these styles).
        // So does the bass cut: it is for a quiet break.
        // The Latin group never cuts the song mid-song: its slot is the
        // kicks-only stop (the planner's own end, or the stop where the
        // planner chops): a full cut at a part join, or a moment before
        // the song itself leaves the drop, sounds like a dropout.
        final playsOn = parts[si + 1].loudBreak;
        x.end = switch (k) {
          0 => DropEnd.auto,
          1 when g == StyleGroup.latin => chops ? DropEnd.stop : DropEnd.auto,
          1 => chops ? DropEnd.stop : (playsOn ? DropEnd.auto : DropEnd.cut),
          2 => DropEnd.ring,
          _ => playsOn ? DropEnd.auto : DropEnd.bassCut,
        };
      }
    }

    // Fill density: one later part of 16+ bars gets fills every 4 bars
    // (the Latin chops program has its own 4-bar phrases).
    if (dice.on &&
        g != StyleGroup.latin &&
        si > 0 &&
        !p.isFirstDrop &&
        p.bars >= 16 &&
        p.phraseLen == 8) {
      x.ownPhrase4 = dice.chance(
        DiceTag.fills,
        idx,
        lots ? 0.20 : 0.15,
        reroll: rr,
      );
      if (x.ownPhrase4 && !phrase4Used) {
        x.phraseLen = 4;
        phrase4Used = true;
      }
    }
    // Wild parts: where the kick riffs' rotation starts.
    if (dice.on && p.o.variation == Variation.wild) {
      x.rotation = dice.pick(DiceTag.rotation, idx, [1, 1, 1], reroll: rr);
    }
    // Percussion: only on parts that play the latin layer (the kits take
    // their choices from their own dice, see [planPerc]), outside the
    // budget.
    if (dice.on && p.o.percKit.latin) {
      x.perc = _percScript(dice, p, sub, lots);
    }
  }

  // Chops: if no drop got pickup kicks, the last drop gets them.
  if (dice.on && chops) {
    final ds = [
      for (var si = 0; si < n; si++)
        if (parts[si].isDrop) si,
    ];
    bool got(int si) =>
        work[si].gap == GapLen.slam ||
        (parts[si].gapBeats >= 1 && work[si].pickup != false);
    if (ds.isNotEmpty && !ds.any(got)) {
      final last = parts[ds.last];
      if (last.userGap == PartStop.auto && last.gapBeats >= 1) {
        work[ds.last].pickup = null;
      }
    }
  }

  // Stops and chops.
  if (main.pauses != Pauses.off) {
    // Where the fade-out starts (the planner keeps no pause after it).
    final fadeStart = fadeFrom(main, songSec, barSec, fade ?? 8);
    _scriptStops(dice, main, parts, work, sub, fadeStart);
  }

  final out = TakeScript(
    parts: [
      for (final x in work)
        PartScript(
          open: x.open,
          build: x.build,
          gap: x.gap,
          pickup: x.pickup,
          stops: x.stops,
          end: x.end,
          switches: x.switches,
          rotation: x.rotation,
          phraseLen: x.phraseLen,
          breakdownAt: x.breakdownAt,
          tease: x.tease,
          perc: x.perc,
        ),
    ],
    intro: intro,
    fadeBars: fade,
  );
  return out.isNone ? TakeScript.none : out;
}

/// B6: how many stops / chops each part gets, where and which kind.
void _scriptStops(
  StructureDice dice,
  ZaagOptions main,
  List<ScriptPart> parts,
  List<_Work> work,
  int Function(ScriptPart p, int s) sub,
  double fadeStart,
) {
  final n = parts.length;
  final lots = dice.lots;
  final chops = main.pauses == Pauses.chops;
  final spacing = lots ? 4 : 8;
  final amount = switch (main.stopAmount) {
    StopAmount.fewer => -1,
    StopAmount.more => 1,
    StopAmount.auto => 0,
  };
  final cands = <List<int>>[];
  final counts = List<int?>.filled(n, null);
  final his = List<int>.filled(n, 0);
  final fromEditor = List<bool>.filled(n, false);
  // Off with More / Fewer: the planner's own grid bars the ending keeps
  // (what Auto plays) and every bar the count may use.
  final offOwn = List<List<int>?>.filled(n, null);
  final offPool = List<List<int>?>.filled(n, null);
  // Chops: each candidate's draw over its keep chance (< 1 = kept).
  final chopScore = List<Map<int, double>>.generate(n, (_) => {});
  for (var si = 0; si < n; si++) {
    final p = parts[si];
    final x = work[si];
    final offAmount = !dice.on && amount != 0 && p.edit.stopCount == null;
    // The ending drops every pause in a fade-out or a tape stop's slow-down.
    bool kept(int r) => stopBeforeEnd(p, r, main, fadeStart, last: si == n - 1);
    final c = [
      for (final r in stopCandidates(
        p,
        main.pauses,
        open: x.openPre,
        breakdownAt: x.breakdownAt,
        // More chops at Off may also take the 4-bar ends in the last 8
        // bars, as Lots does (every 8-bar end already chops).
        extra: lots || (offAmount && amount > 0),
      ))
        if (kept(r)) r,
    ];
    cands.add(c);
    final grid = gridStopCount(p, main.pauses);
    final lo = chops ? 1 : (p.bars >= 16 ? 1 : 0);
    final hi = chops
        ? (p.bars / 8).ceil() + (lots ? 1 : 0)
        : (p.bars * _perGroup(styleGroupOf(main, p.o), main.pauses) / 32)
              .ceil();
    his[si] = hi;
    int limit(int v) => v.clamp(lo, math.max(lo, hi));
    int clampN(int v) => math.min(limit(v), c.length);
    if (p.edit.stopCount != null) {
      counts[si] = math.min(p.edit.stopCount!, c.length);
      fromEditor[si] = true;
    } else if (styleGroupOf(main, p.o) == StyleGroup.latin &&
        (dice.on || offAmount)) {
      // The Latin chops program chops every 4th bar itself.
      counts[si] = 0;
    } else if (offAmount) {
      // Next to what Auto plays, so More never plays fewer and Fewer
      // never more: More keeps every stop of the planner's own grid and
      // adds one, Fewer keeps all but one, within the drop's limits.
      final own = [
        for (final r in gridStopBars(p, main.pauses))
          if (kept(r)) r,
      ];
      final pool = {...own, ...c}.toList()..sort();
      offOwn[si] = own;
      offPool[si] = pool;
      counts[si] = amount > 0
          ? math.min(math.max(own.length, limit(own.length + 1)), pool.length)
          : math.min(own.length, limit(own.length - 1));
    } else if (!dice.on) {
      // Auto at Off: the planner's own grid.
    } else if (chops) {
      var kept = 0;
      for (final r in c) {
        final pc = (r + 1) % 8 == 0 ? (lots ? 0.65 : 0.75) : 0.5;
        final u = dice.unit(
          DiceTag.stopCount,
          sub(p, r),
          reroll: p.edit.reroll,
        );
        chopScore[si][r] = u / pc;
        if (u < pc) kept++;
      }
      counts[si] = clampN(kept + amount);
    } else {
      final delta = lots
          ? const [-1, 0, 1, 2][dice.pick(DiceTag.stopCount, sub(p, 0), [
              20,
              35,
              30,
              15,
            ], reroll: p.edit.reroll)]
          : const [-1, 0, 1][dice.pick(DiceTag.stopCount, sub(p, 0), [
              25,
              50,
              25,
            ], reroll: p.edit.reroll)];
      // As many as fit apart (the count shrinks when spacing can't be met).
      counts[si] = math.min(
        clampN(grid + delta + amount),
        _spacedCap(c, spacing),
      );
    }
  }
  // The last drop is at least as busy as the first.
  final f = parts.indexWhere((p) => p.isFirstDrop);
  final l = parts.indexWhere((p) => p.isLastDrop);
  if (f >= 0 &&
      l >= 0 &&
      counts[f] != null &&
      counts[l] != null &&
      !fromEditor[l] &&
      counts[l]! < counts[f]!) {
    final own = offOwn[l], pool = offPool[l];
    final cap = math.min(
      his[l],
      own != null && pool != null
          // Off: Fewer never more than Auto plays.
          ? (amount < 0 ? own.length : pool.length)
          : dice.on && !chops
          ? _spacedCap(cands[l], spacing)
          : cands[l].length,
    );
    counts[l] = math.max(counts[l]!, math.min(counts[f]!, cap));
  }
  // Where, and which kind.
  for (var si = 0; si < n; si++) {
    final cnt = counts[si];
    if (cnt == null) continue;
    final p = parts[si];
    final x = work[si];
    final c = cands[si];
    List<int> bars;
    final own = offOwn[si], pool = offPool[si];
    if (own != null && pool != null) {
      bars = _offStops(own, pool, c, cnt);
    } else if (fromEditor[si] || !dice.on) {
      bars = _evenStops(c, cnt);
    } else if (chops) {
      final s = chopScore[si];
      bars =
          ([...c]..sort((a, b) {
                // (A Latin part that chops its own bars drew none.)
                final d = (s[a] ?? 1.0).compareTo(s[b] ?? 1.0);
                return d != 0 ? d : a.compareTo(b);
              }))
              .take(cnt)
              .toList()
            ..sort();
    } else {
      bars = _placeSpaced(dice, p, c, cnt, spacing, sub(p, 0));
    }
    final m = <int, StopKind>{};
    if (!dice.on) {
      for (final r in bars) {
        m[r] = _todayKind(r, chops);
      }
    } else {
      final g = styleGroupOf(main, p.o);
      final breathOk = p.phraseLen == 8 && !x.ownPhrase4;
      var barUsed = false, breathUsed = false;
      final hist = <StopKind>[];
      for (final r in bars) {
        final end16 = (r + 1) % 16 == 0;
        var k =
            StopKind.values[dice.pick(
              DiceTag.stopKind,
              sub(p, r),
              _stopKindWeights(g, lots, chops, end16),
              reroll: p.edit.reroll,
            )];
        if (k == StopKind.stutter && p.perBar < 8) k = StopKind.hole;
        if (k == StopKind.bar && (barUsed || p.isFirstDrop)) {
          k = StopKind.twoBeats;
        }
        if (k == StopKind.breath && (!end16 || !breathOk || breathUsed)) {
          k = StopKind.twoBeats;
        }
        if (hist.length >= 2 &&
            hist[hist.length - 1] == k &&
            hist[hist.length - 2] == k) {
          final alts = chops
              ? const [StopKind.hole, StopKind.halfBar]
              : end16
              ? const [StopKind.twoBeats, StopKind.beat]
              : const [StopKind.beat, StopKind.halfBar];
          k = alts.firstWhere((a) => a != k);
        }
        if (k == StopKind.bar) barUsed = true;
        if (k == StopKind.breath) breathUsed = true;
        hist.add(k);
        m[r] = k;
      }
    }
    x.stops = m;
  }
}

/// [n] stops at Off next to the planner's own grid bars [own]: at least
/// all of them, the rest evenly from the other bars of [pool]; fewer, the
/// ones the script may use ([c]: not in the first drop's first 8 bars or
/// the opening) first, evenly spread.
List<int> _offStops(List<int> own, List<int> pool, List<int> c, int n) {
  if (n >= own.length) {
    final rest = [
      for (final r in pool)
        if (!own.contains(r)) r,
    ];
    return [...own, ..._evenStops(rest, n - own.length)]..sort();
  }
  final inC = [
    for (final r in own)
      if (c.contains(r)) r,
  ];
  if (n <= inC.length) return _evenStops(inC, n);
  final rest = [
    for (final r in own)
      if (!c.contains(r)) r,
  ];
  return [...inC, ..._evenStops(rest, n - inC.length)]..sort();
}

/// [count] of the candidates [c], drawn one by one (16-bar ends twice as
/// likely), at least [spacing] bars apart; each draw only from bars that
/// leave room for the rest.
List<int> _placeSpaced(
  StructureDice dice,
  ScriptPart p,
  List<int> c,
  int count,
  int spacing,
  int index,
) {
  final chosen = <int>[];
  var avail = [...c];
  List<int> apart(List<int> from, int x) => [
    for (final y in from)
      if ((y - x).abs() >= spacing) y,
  ];
  for (var j = 0; j < count; j++) {
    final need = count - j - 1;
    final ok = [
      for (final x in avail)
        if (_spacedCap(apart(avail, x), spacing) >= need) x,
    ];
    if (ok.isEmpty) break;
    final x =
        ok[dice.pick(DiceTag.stopPlace, index + j, [
          for (final y in ok) (y + 1) % 16 == 0 ? 2.0 : 1.0,
        ], reroll: p.edit.reroll)];
    chosen.add(x);
    avail = apart(avail, x);
  }
  return chosen..sort();
}

// ------------------------------------------------------------ notes

String? _openerNote(DropOpen k) => switch (k) {
  DropOpen.mutedBass => 'bass muted first',
  DropOpen.filtered => 'filtered start',
  DropOpen.kickSolo => 'kicks alone first',
  DropOpen.halfTime => 'half-time start',
  DropOpen.auto || DropOpen.full => null,
};

String _buildNote(BuildStyle k) => switch (k) {
  BuildStyle.long => 'long roll',
  BuildStyle.short => 'short roll',
  BuildStyle.roll || BuildStyle.auto => 'roll build',
  BuildStyle.climb => 'climbing build',
  BuildStyle.halfTime => 'half-time build',
  BuildStyle.dive => 'dive build',
  BuildStyle.none => 'no build',
  BuildStyle.beatRoll => '1-beat roll build',
  BuildStyle.bassCut => 'bass-cut build',
  BuildStyle.rollCut => 'roll and bass-cut build',
};

/// The most characters one note may take.
const noteMaxChars = 80;

/// [head] + [bits] joined, dropping trailing bits until it fits.
String _fitNote(String head, List<String> bits) {
  for (var k = bits.length; k > 1; k--) {
    final s = head + bits.take(k).join(', ');
    if (s.length <= noteMaxChars) return s;
  }
  final s = head + bits.first;
  return s.length <= noteMaxChars ? s : s.substring(0, noteMaxChars);
}

/// The result card's notes on what this take did, read only from the
/// finished [plan] (so every note is true, even where the planner fell
/// back): the intro's look, then per drop (at its time, m:ss) its opening,
/// a build other than the planner's own, a count of the take's stops
/// other than the grid's, a half-time breakdown, the groove switch, a
/// kick tease in the break before and the Latin chops program in a drop of
/// another style; the Latin chops style's chop bars (after the intro's
/// note); then a longer fade. The planner's own muted-bass
/// start is not news. At most 8 notes (drops first), each at most
/// [noteMaxChars] characters. [a]: the analysis the plan was made on.
List<String> planNotes(ZaagPlan plan, Analysis a, ZaagOptions main) {
  const eps = 1e-3;
  final secs = plan.kickSections;
  int sectionAt(double t) {
    for (var i = 0; i < secs.length; i++) {
      if ((secs[i].start - t).abs() < eps) return i;
    }
    return -1;
  }

  String clock(double t) {
    final s = t.isFinite && t > 0 ? t.floor() : 0;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  final chops = main.pauses == Pauses.chops;
  // Every drop (dropTimes is empty without drop stops).
  final byBuild = plan.buildDrops.isNotEmpty;
  final drops = byBuild ? plan.buildDrops : plan.dropTimes;
  final dropNotes = <String>[];
  for (var i = 0; i < drops.length; i++) {
    final t = drops[i];
    final si = sectionAt(t);
    final bits = <String>[];
    for (final op in plan.openers) {
      if ((op.start - t).abs() >= eps) continue;
      final own =
          op.kind == DropOpen.mutedBass &&
          si >= 0 &&
          si < plan.scriptParts.length &&
          plan.scriptParts[si].autoMuted;
      final s = own ? null : _openerNote(op.kind);
      if (s != null) bits.add(s);
      break;
    }
    if (byBuild &&
        i < plan.buildKinds.length &&
        i < plan.autoBuildKinds.length) {
      // As it sounds (a long roll with no room to be longer is a roll).
      final k = si >= 0 && si < plan.scriptParts.length
          ? _heardBuild(plan.scriptParts[si], plan.buildKinds[i])
          : plan.buildKinds[i];
      if (k != plan.autoBuildKinds[i]) bits.add(_buildNote(k));
    }
    if (si >= 0) {
      final sec = secs[si];
      for (final s in plan.longKicks) {
        if (s.start < sec.start - eps || s.start >= sec.end - eps) continue;
        bits.add(
          s.start < sec.start + eps
              ? 'long kicks first'
              : 'long kicks from ${clock(s.start)}',
        );
        break;
      }
      // Only where the take placed the stops (the planner's own grid can
      // lose one to an overlap or the ending; that is no news).
      // (Nor are the ones a flavor's rhythm brings.)
      if (si < plan.gridStops.length &&
          plan.script.part(si).stops != null &&
          !(si < plan.scriptParts.length && plan.scriptParts[si].o.ownGroove)) {
        final s = stopBarsIn(plan, a, sec).length;
        if (s != plan.gridStops[si]) {
          final word = chops ? 'chop' : 'stop';
          bits.add(s == 0 ? 'no stops' : '$s $word${s == 1 ? '' : 's'}');
        }
      }
      if (plan.breakdowns.any(
        (b) => b.start >= sec.start - eps && b.end <= sec.end + eps,
      )) {
        // The Latin chops program's breakdown is a chop break.
        final chopBreak =
            si < plan.scriptParts.length &&
            plan.scriptParts[si].o.fills == Fills.phrase;
        bits.add(
          chopBreak
              ? 'chop break in the middle'
              : 'half-time break in the middle',
        );
      }
      if (si < plan.switchPlans.length) {
        final pattern = si < plan.scriptParts.length
            ? plan.scriptParts[si].o.pattern
            : main.pattern;
        final alt = pattern == KickPattern.gallop
            ? 'straight kicks'
            : 'double kicks';
        final s = switch (plan.switchPlans[si]) {
          SwitchPlan.secondHalf => '$alt in the second half',
          SwitchPlan.lastPhrase => '$alt in the last phrase',
          SwitchPlan.none => 'no double-kick switch',
          SwitchPlan.pushes => 'pushed kicks every other phrase',
          SwitchPlan.auto || SwitchPlan.oddPhrases => null,
        };
        if (s != null) bits.add(s);
      }
      if (si > 0 &&
          plan.teases.any(
            (s) => s.start >= secs[si - 1].end - eps && s.end <= t + eps,
          )) {
        bits.add('kick tease in the break before');
      }
      // A drop that plays the Latin chops program in another style.
      if (main.fills != Fills.phrase &&
          si < plan.scriptParts.length &&
          plan.scriptParts[si].o.fills == Fills.phrase) {
        bits.add('latin chops');
      }
    }
    if (bits.isNotEmpty) {
      dropNotes.add(_fitNote('Drop ${i + 1} (${clock(t)}): ', bits));
    }
  }

  String? introNote;
  if (plan.introLook == IntroStyle.clean) {
    introNote = 'Intro: clean';
  } else if (plan.introLook == IntroStyle.openEarly) {
    introNote = 'Intro: opens early';
  } else if (plan.introLook == IntroStyle.kicks) {
    final firstBuild = plan.builds.isNotEmpty
        ? plan.builds.first.start
        : (secs.isNotEmpty ? secs.first.start : double.infinity);
    if (plan.teases.any((s) => s.end <= firstBuild + eps)) {
      introNote = 'Intro: kick tease';
    }
  }
  final fadeNote = main.ending == Ending.fade && plan.fadeBars != 8
      ? 'Fade over ${plan.fadeBars} bars'
      : null;

  // The Latin chops style's kicks: how many chop bars the take played.
  final chopBars = plan.latinBars.where((b) => b.kind.isChop).length;
  final latinNote = main.fills == Fills.phrase && chopBars > 0
      ? 'Kicks: latin chops, $chopBars chop bar${chopBars == 1 ? '' : 's'}'
      : null;

  final kept = dropNotes.take(8).toList();
  final room = 8 - kept.length;
  final withIntro = introNote != null && room > 0;
  final withLatin = latinNote != null && room - (withIntro ? 1 : 0) > 0;
  return [
    if (withIntro) introNote,
    if (withLatin) latinNote,
    ...kept,
    if (fadeNote != null &&
        room - (withIntro ? 1 : 0) - (withLatin ? 1 : 0) > 0)
      fadeNote,
  ];
}
