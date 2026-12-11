// Zaagify's structure randomizer: what each take does with the edit's
// structure (how the intro and each drop start, the builds, where and how
// the kicks stop or chop, fills and switches), drawn from per-decision
// dice ([StructureDice]) so one decision never moves another, and the
// result card's notes on what the take did.
//
// The planner ([planKicks]) builds a [ScriptPart] per kick part, asks
// [scriptTake] for the take's [TakeScript] and plays it; [planNotes] reads
// the finished plan back.

import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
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
/// chops).
enum DropEnd { auto, stop, cut, ring }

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
      tease = 32;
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
      !tease;

  /// Canonical text: the non-default fields by name, sorted, the stops by
  /// bar ('open=mutedBass stops={7:beat,23:twoBeats}'); '' when [isNone].
  String get key {
    final s = stops;
    final bars = s == null ? const <int>[] : (s.keys.toList()..sort());
    final f = <String, String>{
      if (breakdownAt != null) 'breakdownAt': '$breakdownAt',
      if (build != BuildStyle.auto) 'build': build.name,
      if (end != DropEnd.auto) 'end': end.name,
      if (gap != null) 'gap': gap!.name,
      if (open != DropOpen.auto) 'open': open.name,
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
  });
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

/// The take's structure. Step 0 stub (the planner's own everywhere); WP-B
/// implements.
TakeScript scriptTake(
  StructureDice dice,
  ZaagOptions main,
  List<ScriptPart> parts, {
  required bool introForced,
  required double barSec,
  required double beatSec,
}) => TakeScript.none;

/// The result card's notes, read from the finished plan. Step 0 stub;
/// WP-B implements.
List<String> planNotes(ZaagPlan plan, Analysis a, ZaagOptions main) => const [];
