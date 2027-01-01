// The styles that have kicks of their own, several each (their flavors), and
// which of them an edit plays: by the song at first, another one on every new
// take after that, and from drop to drop.
//
// Pure functions of what they are given, so that the render, the editor and
// the previews come to the same kicks.

import 'dart:math' as math;

import 'zaag_beat_kick.dart';
import 'zaag_kick_french.dart';
import 'zaag_kick_howl.dart';
import 'zaag_kick_hardstyle.dart';
import 'zaag_kick_swell.dart';
import 'zaag_kick_industrial.dart';
import 'zaag_kick_krach.dart';
import 'zaag_kick_mixup.dart';
import 'zaag_kick_riser.dart';
import 'zaag_kick_terror.dart';
import 'zaag_kick_uptempo.dart';

/// The style whose kick changes its sound every 8 bars.
const kMixUpStyle = 'Mix up';

const kUptempoStyle = 'Uptempo';

/// The style whose kicks are struck metal.
const kIndustrialStyle = 'Industrial';

/// The style whose kick has a rough bass that swells up between the beats.
const kFrenchStyle = 'Frenchcore';
const kHardStyle = 'Hardstyle';

/// The style of long, hard kicks with a squeal that stands still in them.
const kKrachStyle = 'KRACH';

/// [ZaagOptions.kickFlavor] while the app chooses.
const kAutoFlavor = 'auto';

/// How well a flavor has to suit a song to be drawn for it.
const kFlavorFits = 0.5;

/// How many flavors an edit has to choose from: its lead, and the ones its
/// other drops may play.
const kFlavorsPerEdit = 3;

/// After how many edits of a song a flavor is as likely to lead as one that
/// was never heard, and how much less likely one of the last edit is to come
/// back in another drop.
const kFlavorRests = 5, kFlavorHeard = 0.25;

/// What two edits that open with the same sound weigh in [_planTurn], more
/// than all their other blocks together.
const kSameOpening = 100;

/// The kick bars of a block. A drop changes its sound only between two of
/// them, so always on a 1.
const kBlockBars = 8;

/// The ticks of a kick beat a flavor's rhythm is written in (the editor has
/// ticks of its own).
const kFlavorTicks = kTicksPerBeat;

/// How the drops of an edit go through the flavors of its pick, where the
/// style has a way of its own (see [FlavorPick.laid]).
enum DropLay {
  /// One flavor a drop.
  one,

  /// The style's own sound ([OwnKick.home]) carries every drop; the others are
  /// a change of eight bars in between.
  home,

  /// Another kick or another rhythm every eight bars, with an answer from
  /// another one inside them.
  blocks,
}

/// The kicks of one style.
class OwnKick {
  /// The style they belong to (its name as a voice).
  final String voice;
  final List<KickFlavor> flavors;

  /// The orders its drops may go through its flavors in; empty for a style
  /// that stays on one flavor for a drop.
  final List<KickPlan> plans;

  /// What opens a break after one of its drops (not a flavor to pick).
  final KickFlavor? breakDrop;

  /// What the kicks into its drops are (not a flavor to pick); null: those of
  /// the drop. Its tones: the muffled kicks far in front of a drop, those of a
  /// build, and those of its fast end.
  final KickFlavor? intoDrop;

  /// Whether its kicks stay on the home note of the song instead of going
  /// with every chord (see [pedalSteps]).
  final bool pedal;

  /// Whether the rhythms and tones of its first take are drawn by the song, and
  /// every drop has the next ones: with few sounds that all come in at the
  /// start of eight bars, two edits (or two drops) would begin the same way.
  final bool turns;

  /// How many bars a break belongs to the song alone after the hit that opens
  /// it, and the rhythm of the kicks from there on, up to those that lead into
  /// the next drop (beats of a bar, bar after bar; empty: none). With such a
  /// rhythm the song has a quarter of a break of more than [breakShort] bars,
  /// and the rhythm begins [breakMost] bars before the drop at the earliest.
  final int breakFree, breakShort, breakMost;
  final List<List<double>> breakBeats;

  /// Whether its drops play right up to their break where the kicks ring (see
  /// [KickFlavor.rings]): neither a stop nor a room in their last bar, which
  /// would leave the hit that opens the break alone.
  final bool playsOut;

  /// Whether a song that keeps one tempo keeps its even grid of beats (see
  /// [analyze]): a kick with a hard edge is heard a few hundredths beside it.
  final bool evenGrid;

  /// Whether an edit ends before a last bar of which only the low end is left
  /// (see [runOutAt]): these kicks leave the middle to the song, and would play
  /// there alone.
  final bool endsWithSong;

  /// How a new edit's drops are laid, and the flavor [DropLay.home] is about.
  final DropLay lay;
  final String? home;
  OwnKick(
    this.voice,
    this.flavors, {
    this.plans = const [],
    this.breakDrop,
    this.intoDrop,
    this.pedal = false,
    this.turns = false,
    this.breakFree = 4,
    this.breakShort = 12,
    this.breakMost = 16,
    this.breakBeats = const [],
    this.playsOut = false,
    this.evenGrid = false,
    this.endsWithSong = false,
    this.lay = DropLay.one,
    this.home,
  });

  /// Its banks, in the order of its pool: every tone of every flavor. All of
  /// them on every take, so that a kick the user keeps stays the same one
  /// and the editor can switch a part to any of them.
  /// (The ones that came later are at the end, see [KickFlavor.later].)
  late final List<({KickFlavor flavor, int variation})> banks = [
    for (final f in flavors)
      for (var v = 0; v < math.max(1, f.variations) - f.later; v++)
        (flavor: f, variation: v),
    if (breakDrop case final f?) (flavor: f, variation: 0),
    for (final f in flavors)
      for (var v = f.variations - f.later; v < f.variations && f.later > 0; v++)
        (flavor: f, variation: v),
    if (intoDrop case final f?)
      for (var v = 0; v < math.max(1, f.variations); v++)
        (flavor: f, variation: v),
  ];

  /// The flavors no plan gives a block to: sounds for the bar in which one
  /// block changes to the next (nothing to pick for a whole drop).
  late final List<KickFlavor> between = [
    if (plans.isNotEmpty)
      for (final f in flavors)
        if (!plans.any(
          (p) => p.drops.any((d) => d.any((b) => b.flavor == f.id)),
        ))
          f,
  ];

  /// Whether its rhythms hold their kicks over the bars (see
  /// [KickLen.longHolds]).
  bool get longHolds => flavors.any((f) => f.len.longHolds);

  KickFlavor? flavor(Object? id) {
    for (final f in flavors) {
      if (f.id == id) return f;
    }
    return null;
  }

  KickPlan? plan(Object? id) {
    for (final p in plans) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Whether [id] names something of this style.
  bool has(Object? id) => flavor(id) != null || plan(id) != null;

  /// The flavor called [label] in the name of its bank.
  KickFlavor? labelled(String label) {
    for (final b in banks) {
      if (b.flavor.label == label) return b.flavor;
    }
    return null;
  }

  /// The bank of [f] in its tone [variation].
  int bankOf(KickFlavor f, int variation) {
    final tone = variation.abs() % math.max(1, f.variations);
    return math.max(
      0,
      banks.indexWhere((b) => b.flavor.id == f.id && b.variation == tone),
    );
  }

  /// What the user can pick, as the app lists it.
  List<FlavorChoice> get choices => [
    const FlavorChoice(
      kAutoFlavor,
      'Auto',
      'Picks the one that suits the song. Zaagify again and you get another.',
    ),
    if (plans.isEmpty)
      for (final f in flavors) FlavorChoice(f.id, f.label, f.help)
    else
      for (final p in plans) FlavorChoice(p.id, p.label, p.help),
  ];

  /// What a single part can be set to in the editor.
  List<FlavorChoice> get partChoices => [
    const FlavorChoice(kAutoFlavor, 'Auto', 'As the edit has it.'),
    for (final p in plans) FlavorChoice(p.id, p.label, p.help),
    for (final f in flavors)
      if (!between.contains(f)) FlavorChoice(f.id, f.label, f.help),
  ];
}

/// One entry of a list of kick flavors.
class FlavorChoice {
  /// What is saved ([ZaagOptions.kickFlavor], [BlockEdit.flavor]).
  final String id;
  final String label, help;
  const FlavorChoice(this.id, this.label, this.help);
}

/// Uptempo as it was before its two new kicks ([ZaagOptions.newUptempo]).
final uptempoBefore = OwnKick(kUptempoStyle, uptempoFlavors);

/// Uptempo as it was before its next four kicks and its turns of eight bars
/// ([ZaagOptions.moreUptempo]).
final uptempoFew = OwnKick(kUptempoStyle, [
  ...uptempoFlavors,
  ...newUptempoKicks,
]);

/// Hardstyle as it was before the swelling kick ([ZaagOptions.newHard]).
final hardstyleBefore = OwnKick(
  kHardStyle,
  hardstyleFlavors,
  lay: DropLay.home,
  home: 'hardstyle_one_note_tok',
);

final KickFlavor? _mixUpBreak = switch (mixUpBreakDrop) {
  null => null,
  final strike => KickFlavor(
    id: 'mixup_break_drop',
    label: 'Break drop',
    help: 'The long low note that opens a break.',
    bpm: (0, 1000),
    fit: (_) => 0,
    strike: strike,
    grooves: const [],
    len: const KickLen(most: 16, rest: 16, stopFade: 0.05, fade: 0.02),
  ),
};

/// Mix up as it was before the snarling kick ([ZaagOptions.newMixUp]).
final mixUpBefore = OwnKick(
  kMixUpStyle,
  mixUpFlavors,
  plans: mixUpPlans,
  breakDrop: _mixUpBreak,
);

/// The styles with kicks of their own. (In this order their pools follow each
/// other in an edit that has parts of more than one.)
final Map<String, OwnKick> ownKicks = {
  for (final own in [
    OwnKick('Terror', terrorFlavors),
    OwnKick(kUptempoStyle, [
      ...uptempoFlavors,
      ...newUptempoKicks,
      ...moreUptempoKicks,
    ], lay: DropLay.blocks),
    OwnKick(
      kHardStyle,
      [...hardstyleFlavors, swellKick],
      lay: DropLay.home,
      home: 'hardstyle_one_note_tok',
    ),
    OwnKick(
      kMixUpStyle,
      [...mixUpFlavors, snarlKick],
      plans: [...mixUpPlans, snarlPlan],
      breakDrop: _mixUpBreak,
    ),
    // (A machine that stands still for a bar or two, then works at half its
    // speed until the next drop.)
    OwnKick(
      kIndustrialStyle,
      industrialFlavors,
      breakDrop: industrialBreak,
      breakFree: 2,
      breakBeats: const [
        [0, 1],
        [0, 1, 3.5],
      ],
      playsOut: true,
      evenGrid: true,
      endsWithSong: true,
      lay: DropLay.blocks,
    ),
    OwnKick(
      kKrachStyle,
      krachFlavors,
      plans: krachPlans,
      breakDrop: krachSub,
      intoDrop: krachFalls,
      pedal: true,
      turns: true,
    ),
    // (Later than the others, so last: the banks of an edit count through
    // them.)
    OwnKick(kFrenchStyle, frenchFlavors),
  ])
    own.voice: own,
};

/// The flavors the pages can offer for [style] (empty: it has none).
List<FlavorChoice> flavorChoicesFor(String style) =>
    ownKicks[style]?.choices ?? const [];

/// What the app calls [id] of [style], or null.
String? flavorLabel(String style, Object? id) {
  final own = ownKicks[style];
  return own?.flavor(id)?.label ?? own?.plan(id)?.label;
}

/// How well [f] suits a song, 0 to 1: its own word for it, and little outside
/// of the kick tempos it is made for.
double flavorFit(KickFlavor f, SongFacts s) {
  final fit = f.fit(s);
  final x = fit.isFinite ? fit.clamp(0.0, 1.0).toDouble() : 0.0;
  final (lo, hi) = f.bpm;
  if (s.kickBpm >= lo - 0.5 && s.kickBpm <= hi + 0.5) return x;
  final off = s.kickBpm < lo ? lo / s.kickBpm : s.kickBpm / hi;
  return x * 0.45 * math.max(0.02, 2 - off);
}

/// The kick an edit was made with: a flavor or a plan, one of its rhythms and
/// of its tones, and the other flavors its drops may play.
class FlavorPick {
  final String id;
  final int groove, variation;
  final List<String> others;

  /// Whether its drops go the way of the style ([OwnKick.lay]). Edits from
  /// before there was one play as they did.
  final bool laid;
  const FlavorPick(
    this.id, {
    this.groove = 0,
    this.variation = 0,
    this.others = const [],
    this.laid = false,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'groove': groove,
    'variation': variation,
    'others': others,
    if (laid) 'laid': true,
  };

  static FlavorPick? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    int n(String k) => j[k] is num ? math.max(0, (j[k] as num).toInt()) : 0;
    return FlavorPick(
      j['id'] as String,
      groove: n('groove'),
      variation: n('variation'),
      others: [
        for (final x in j['others'] is List ? j['others'] as List : const [])
          '$x',
      ],
      laid: j['laid'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FlavorPick &&
      other.id == id &&
      other.groove == groove &&
      other.variation == variation &&
      other.laid == laid &&
      other.others.join('|') == others.join('|');

  @override
  int get hashCode => Object.hash(id, groove, variation, others.join('|'));

  @override
  String toString() => '$id/$groove/$variation(${others.join(',')})';
}

/// The picks of an edit, by the style they are for ([OwnKick.voice]).
typedef FlavorPicks = Map<String, FlavorPick>;

Map<String, dynamic> picksToJson(FlavorPicks p) => {
  for (final e in p.entries) e.key: e.value.toJson(),
};

FlavorPicks picksFromJson(Object? j) => {
  if (j is Map)
    for (final e in j.entries) '${e.key}': ?FlavorPick.fromJson(e.value),
};

/// 0 to 2^30, the same for the same numbers.
int _mix(int a, [int b = 0, int c = 0]) {
  var h = 0x2f0b4c47;
  for (final x in [a, b, c]) {
    h = (h ^ (x & 0x3fffffff)) & 0x3fffffff;
    h = (h * 0x2c1b3c6d) & 0x3fffffff;
    h ^= h >> 13;
    h = (h * 0x297a2d39) & 0x3fffffff;
    h ^= h >> 15;
  }
  return h & 0x3fffffff;
}

/// Which kick of [own] an edit plays.
///
/// The first one of a song ([recent] is empty) is the one that suits it best,
/// with its own rhythm and its first tone. Every one after it ([recent]: the
/// picks before, the newest last) is drawn by [take] among those that suit
/// the song, the better the likelier, but never the last one again (nor the
/// one before, where there are four or more to choose from; one that was not
/// heard for a while comes sooner), and with another rhythm and tone. Its
/// other drops keep off what the last edit played, where they can.
/// [chosen]: the user's own, which always wins.
FlavorPick pickFlavor(
  OwnKick own,
  SongFacts facts, {
  required int take,
  bool laid = false,
  List<FlavorPick> recent = const [],
  String chosen = kAutoFlavor,
}) {
  final fits = [for (final f in own.flavors) flavorFit(f, facts)];
  double fitOf(String id) {
    final i = own.flavors.indexWhere((f) => f.id == id);
    return i < 0 ? 0 : fits[i];
  }

  // What is chosen between: the flavors, or the plans by what is in them.
  final all = own.plans.isEmpty
      ? [for (final (i, f) in own.flavors.indexed) (id: f.id, fit: fits[i])]
      : [
          for (final p in own.plans)
            () {
              final used = [
                for (final d in p.drops)
                  for (final b in d) fitOf(b.flavor),
              ];
              return (
                id: p.id,
                fit: used.isEmpty
                    ? 0.0
                    : used.reduce((x, y) => x + y) / used.length,
              );
            }(),
        ];
  if (all.isEmpty) return const FlavorPick('');
  // (The first of equals, so the order in the file decides.)
  var best = all.first;
  for (final x in all) {
    if (x.fit > best.fit + 1e-9) best = x;
  }
  final last = recent.isEmpty ? null : recent.last;
  String lead;
  if (own.has(chosen)) {
    lead = chosen;
  } else if (last == null) {
    lead = best.id;
  } else {
    // (Every plan is for every song: they share their sounds. And where a
    // song leaves less than two flavors, the next best is one as well, or
    // every Zaagify would play the same.)
    final order = [...all.indexed]
      ..sort(
        (x, y) =>
            y.$2.fit != x.$2.fit ? y.$2.fit.compareTo(x.$2.fit) : x.$1 - y.$1,
      );
    final next = order.take(2).map((x) => x.$2.id).toSet();
    final good = [
      for (final x in all)
        if (own.plans.isNotEmpty || x.fit >= kFlavorFits || next.contains(x.id))
          x,
    ];
    final not = {
      last.id,
      if (own.flavor(last.id) != null) _homeOf(own, last).id,
      if (good.length >= 4 && recent.length > 1) recent[recent.length - 2].id,
    };
    final open = [
      for (final x in good)
        if (!not.contains(x.id)) x,
    ];
    if (open.isEmpty) {
      lead = best.id;
    } else {
      double weight(({String id, double fit}) x) {
        final i = recent.lastIndexWhere((p) => p.id == x.id);
        final ago = i < 0 ? kFlavorRests : recent.length - i;
        return math.max(1e-3, x.fit * x.fit) * math.min(1, ago / kFlavorRests);
      }

      final sum = open.fold(0.0, (s, x) => s + weight(x));
      var at = _mix(take, 11) / 0x40000000 * sum;
      lead = open.last.id;
      for (final x in open) {
        at -= weight(x);
        if (at < 0) {
          lead = x.id;
          break;
        }
      }
    }
  }
  // The rhythm and the tone: never both as the last time it played.
  final before = recent.where((p) => p.id == lead).lastOrNull;
  final leadFlavor = own.flavor(lead) ?? own.flavors.first;
  int draw(int n, int salt, int? not) {
    if (n <= 1) return 0;
    if (not == null) return _mix(take, salt) % n;
    final x = _mix(take, salt) % (n - 1);
    return x >= not % n ? x + 1 : x;
  }

  final grooves = own.plan(lead) != null
      ? own.plan(lead)!.drops.length
      : leadFlavor.grooves.length;
  // (An order the user picked by name plays as its name and its text say,
  // every time; its fills and tones still change.)
  final groove = last == null || own.plan(chosen) != null
      ? 0
      : own.plan(lead) != null
      ? _planTurn(own, own.plan(lead)!, last, before?.groove, take)
      : draw(grooves, 23, before?.groove);
  final variation = last == null
      ? own.turns
            ? _songDice(facts) % 6
            : 0
      : draw(leadFlavor.turning, 37, before?.variation);
  // What its other drops may play: the ones that suit the song next best at
  // first, and drawn like the lead later.
  final heard = {?last?.id, ...?last?.others};
  // (With a guest in front one of them may have to lead, see [layFlavors]: not
  // what led just now.)
  final byGuest = own.flavor(lead)?.guest ?? false;
  final rest = [
    if (own.plans.isEmpty && !own.has(chosen))
      for (final (i, f) in own.flavors.indexed)
        if (f.id != lead && fits[i] >= kFlavorFits)
          (
            id: f.id,
            at: last == null
                ? -fits[i]
                : -fits[i] *
                      (0.4 + _mix(take, 53, i) / 0x40000000) *
                      (!heard.contains(f.id)
                          ? 1
                          : byGuest
                          ? 0
                          : kFlavorHeard),
          ),
  ]..sort((x, y) => x.at.compareTo(y.at));
  // (The sound of the style is always one of them, see [KickFlavor.main].)
  final known = rest.indexWhere((x) => own.flavor(x.id)!.main);
  if (known > 0) rest.insert(0, rest.removeAt(known));
  final others = <String>[];
  var guests = byGuest ? 1 : 0;
  for (final x in rest) {
    if (others.length == kFlavorsPerEdit - 1) break;
    if (own.flavor(x.id)!.guest && guests++ > 0) continue;
    others.add(x.id);
  }
  // (Never the same one again in the same drop, if the two can change
  // places.)
  if (others.length == 2 &&
      last != null &&
      last.others.length == 2 &&
      (others[0] == last.others[0] || others[1] == last.others[1])) {
    others.add(others.removeAt(0));
  }
  return FlavorPick(
    lead,
    groove: groove,
    variation: variation,
    others: others,
    // (A kick picked by name plays all through.)
    laid: laid && own.lay != DropLay.one && !own.has(chosen),
  );
}

/// A number of the song's own.
int _songDice(SongFacts f) => _mix(
  (100 * f.kickBpm + 1000 * f.energy).round(),
  (1000 * f.homeHz + 1000 * f.vocals).round(),
  (1000 * f.bassClarity + 1000 * f.brightness).round(),
);

/// Which of the drops of [plan] an edit starts with when the last one of the
/// song was [last]: the turn that has the fewest sounds in the same place as
/// it, the first of all, or every other press would open like the one before.
/// [not]: the turn this plan had the last time.
int _planTurn(OwnKick own, KickPlan plan, FlavorPick last, int? not, int take) {
  final n = plan.drops.length;
  if (n <= 1) return 0;
  final was = own.plan(last.id);
  int same(int turn) {
    if (was == null || was.drops.isEmpty) return 0;
    var out = 0;
    for (var d = 0; d < 3; d++) {
      final x = plan.drops[(d + turn) % n];
      final y = was.drops[(d + last.groove) % was.drops.length];
      for (var b = 0; b < math.min(x.length, y.length); b++) {
        // (What it opens with counts most, then the rest of its first drop:
        // a short song has no other.)
        if (x[b].flavor == y[b].flavor) {
          out += d + b == 0
              ? kSameOpening
              : d == 0
              ? 10
              : 1;
        }
      }
    }
    return out;
  }

  var turns = [
    for (var i = 0; i < n; i++)
      if (not == null || i != not % n) i,
  ];
  // (Rather its last turn again than the opening just heard.)
  if (turns.every((i) => same(i) >= kSameOpening)) {
    turns = [for (var i = 0; i < n; i++) i];
  }
  final least = turns.map(same).reduce(math.min);
  final best = [
    for (final i in turns)
      if (same(i) == least) i,
  ];
  return best[_mix(take, 23) % best.length];
}

/// A stretch of a drop on one sound: [bars] kick bars from its kick bar
/// [from] on.
class FlavorBlock {
  final int from, bars;
  final KickFlavor flavor;
  final int variation;
  final KickGroove? groove;

  /// What its last bar plays in place of the groove and its fills, if it
  /// does, and the sound that plays it.
  final BlockEnd end;
  final List<KickStep>? last;
  final KickFlavor? lastFlavor;

  /// Whether the song is alone at the start of that bar: what is held in the
  /// bar before it stops there.
  final bool breather;
  const FlavorBlock(
    this.from,
    this.bars,
    this.flavor,
    this.variation,
    this.groove, {
    this.end = BlockEnd.none,
    this.last,
    this.lastFlavor,
    this.breather = false,
  });
}

/// A kick bar of a drop: its hits ([steps]), the sound that plays them, and
/// whether they stand in for the groove (a fill, a stop, stabs, a dive).
typedef FlavorBar = ({
  List<KickStep> steps,
  KickFlavor flavor,
  int variation,
  bool special,
});

/// What one kick part plays: its blocks, in order.
class PartFlavors {
  final List<FlavorBlock> blocks;

  /// Its fills (see [FlavorRules.fills]), and whether bars may be silent.
  final int fills;
  final bool stops, lastPart;

  /// Whether the kicks leave room now and then (see [_breath]), and whether
  /// the drop may end on a whole silent bar (its break opens with a sound of
  /// its own).
  final bool breathes, stopsAtEnd;

  /// Whether the last bar plays to its end (see [OwnKick.playsOut]).
  final bool playsOut;
  final int seed;

  /// The flavor that answers in the sixth bar of every eight (null: none).
  final KickFlavor? answer;
  PartFlavors(
    this.blocks, {
    this.fills = 1,
    this.stops = true,
    this.lastPart = false,
    this.breathes = false,
    this.stopsAtEnd = false,
    this.playsOut = false,
    this.seed = 0,
    this.answer,
  });

  /// The same in another place of the edit.
  PartFlavors asLast(bool last) => last == lastPart
      ? this
      : PartFlavors(
          blocks,
          fills: fills,
          stops: stops,
          lastPart: last,
          breathes: breathes,
          stopsAtEnd: stopsAtEnd,
          playsOut: playsOut,
          seed: seed,
        );

  FlavorBlock blockAt(int kickBar) {
    var x = blocks.first;
    for (final b in blocks) {
      if (b.from <= kickBar) x = b;
    }
    return x;
  }

  late final List<FlavorBar> _bars = () {
    final out = <FlavorBar>[];
    var lastFill = -1;
    var rung = 0; // how far a held kick rings on into the next bar, ticks
    var ran = false; // whether a run over the chord was a fill of this drop
    for (final (n, b) in blocks.indexed) {
      final g = b.groove;
      final cycle = g == null || g.bars.isEmpty
          ? [
              bar16([0, 4, 8, 12]),
            ]
          : g.bars;
      for (var i = 0; i < b.bars; i++) {
        final steps = n == 0 && i == 0 && g?.opens != null
            ? g!.opens!
            : cycle[i % cycle.length];
        final plain = (
          steps: b.breather && i == b.bars - 2 ? withinBar(steps) : steps,
          flavor: b.flavor,
          variation: b.variation,
          special: false,
        );
        FlavorBar? own;
        final ends = i == b.bars - 1;
        final partEnds = ends && n == blocks.length - 1;
        if (answer case final f? when b.bars == kBlockBars && i == 5) {
          // (By the other sound of the drop where this one is it already.)
          final by = f.id != b.flavor.id
              ? f
              : blocks
                        .where((x) => x.flavor.id != b.flavor.id)
                        .firstOrNull
                        ?.flavor ??
                    f;
          final said = [
            for (final g in by.grooves)
              for (final x in g.bars.indexed)
                if (x.$1.isOdd) x.$2,
          ];
          if (said.isNotEmpty) {
            own = (
              steps: said[_mix(seed, 89, n) % said.length],
              flavor: by,
              variation: b.variation % by.turning,
              special: true,
            );
          }
        }
        // A whole silent bar is no way to end a drop that runs into another.
        final open = !partEnds || stopsAtEnd && !lastPart && !playsOut;
        if (ends && b.last != null) {
          own = (
            steps: b.last!,
            flavor: b.lastFlavor ?? b.flavor,
            variation: b.variation,
            special: true,
          );
        } else if (ends && b.end == BlockEnd.stop && stops && open) {
          own = (
            steps: const [],
            flavor: b.flavor,
            variation: b.variation,
            special: true,
          );
        } else if (g != null &&
            fills > 0 &&
            !(partEnds && lastPart) &&
            (ends && b.bars >= 4 ||
                fills > 1 && b.bars == kBlockBars && i == b.bars ~/ 2 - 1)) {
          final big = ends && (n.isOdd || partEnds);
          List<List<KickStep>> some(List<List<KickStep>> from) => [
            for (final x in from)
              if (x.isNotEmpty || stops && open) x,
          ];
          var from = big ? some(g.bigFills) : some(g.smallFills);
          if (from.isEmpty) from = some(g.smallFills);
          // (Where the kicks are held, one run in a drop is enough.)
          if (ran && b.flavor.len.longHolds) {
            from = [
              for (final x in from)
                if (!_runs(x)) x,
            ];
          }
          if (from.isNotEmpty) {
            var at = _mix(seed, 71, n * 2 + (ends ? 1 : 0)) % from.length;
            // (Never the same one twice in a row.)
            if (from.length > 1 && at == lastFill) at = (at + 1) % from.length;
            lastFill = at;
            ran |= _runs(from[at]);
            own = (
              steps: from[at],
              flavor: b.flavor,
              variation: b.variation,
              special: true,
            );
          }
        }
        // The kicks leave room: at the end of a block as a rule, halfway
        // through it now and then.
        // (Only in every other block: the middle of the ones between is left
        // to the high kick that ends sixteen bars.)
        final half = b.bars == kBlockBars && n.isEven && i == b.bars ~/ 2 - 1;
        if (breathes && stops && !(partEnds && (lastPart || playsOut))) {
          final x = own ?? plain;
          final room = ends && b.bars >= 4 || half
              ? _breath(_mix(seed, 83, n * 2 + (ends ? 1 : 0)), half: !ends)
              : null;
          final cut = room == null ? null : math.max(room, x.flavor.roomFrom);
          if (cut != null && !_leavesRoom(x.steps, b.flavor.len)) {
            own = (
              // (What is left ends on a beat too, see [endedOnBeat].)
              steps: endedOnBeat([
                for (final s in x.steps)
                  if (s.tick < cut) s,
              ]),
              flavor: x.flavor,
              variation: x.variation,
              special: true,
            );
          }
        }
        // The drop's last kick is on a beat, or part of a run into the bar
        // line: a lone one beside the beat, with nothing after it, is heard
        // as a stumble.
        if (partEnds && (own ?? plain).steps.isNotEmpty) {
          final x = own ?? plain;
          final steps = endedOnBeat(x.steps);
          if (!identical(steps, x.steps)) {
            own = (
              steps: steps,
              flavor: x.flavor,
              variation: x.variation,
              special: true,
            );
          }
        }
        if (partEnds && ringsInto) {
          if (own case final x?) {
            own = (
              steps: playedThrough(x.steps, x.flavor.len),
              flavor: x.flavor,
              variation: x.variation,
              special: true,
            );
          }
        }
        final bar = own ?? plain;
        out.add(
          stops
              ? bar
              : (
                  steps: playedThrough(bar.steps, bar.flavor.len, rung: rung),
                  flavor: bar.flavor,
                  variation: bar.variation,
                  special: bar.special,
                ),
        );
        rung = ringsOver(bar.steps, rung);
      }
    }
    return out;
  }();

  /// The tick of a bar its kicks stop at, or null: they play on. In the music
  /// these kicks come from the kick is gone for two or three beats at the end
  /// of most eights, and sometimes for a beat or two in the middle of one.
  static int? _breath(int dice, {required bool half}) {
    final d = dice % 16;
    if (half) return d < 4 ? 72 : (d < 11 ? 48 : null);
    return d < 5
        ? 48
        : d < 10
        ? 24
        : d < 12
        ? 72
        : null;
  }

  /// Whether [steps] go up or down over the notes of the chord.
  static bool _runs(List<KickStep> steps) =>
      {for (final s in steps) s.rise}.length > 2;

  static bool _leavesRoom(List<KickStep> steps, KickLen len) =>
      roomIn(steps, len).any((x) => x.to - x.from >= 1.5 * kFlavorTicks);

  /// How many kick bars it has.
  int get length => _bars.length;

  /// Whether its last kick rings on into the break (see [playsOut]).
  bool get ringsInto => playsOut && !lastPart;

  /// Whether any of its kicks rings on as a tone (see [KickFlavor.rings]).
  bool get rings => blocks.any((b) => b.flavor.rings);

  FlavorBar bar(int kickBar) => _bars[kickBar.clamp(0, _bars.length - 1)];
}

/// [steps] of a bar nothing comes after, the last of a drop or one that is
/// cut short: where the last kick is a lone one beside the beat it is on that
/// beat instead ([steps] themselves: it is not).
List<KickStep> endedOnBeat(List<KickStep> steps) {
  final at = [...steps]..sort((x, y) => x.tick - y.tick);
  if (at.length < 2) return steps;
  final last = at.last, before = at[at.length - 2];
  final beat = last.tick - last.tick % kFlavorTicks;
  if (last.held ||
      last.tick == beat ||
      last.tick - before.tick <= kFlavorTicks ~/ 2 ||
      before.tick >= beat) {
    return steps;
  }
  return [
    ...at.take(at.length - 1),
    KickStep(beat, gain: last.gain, rise: last.rise, variation: last.variation),
  ];
}

/// [steps] with nothing held over the end of their bar.
List<KickStep> withinBar(List<KickStep> steps) => [
  for (final s in steps)
    if (s.held && s.tick + (s.beats ?? 0) * kFlavorTicks > kTicksPerBar)
      KickStep(
        s.tick,
        rise: s.rise,
        gain: s.gain,
        beats: (kTicksPerBar - s.tick) / kFlavorTicks,
        held: true,
        bend: s.bend,
        variation: s.variation,
      )
    else
      s,
];

/// How far the last kick of a bar of [steps] is held on into the next one,
/// ticks; [rung]: how far one from before it rings into it.
int ringsOver(List<KickStep> steps, int rung) {
  if (steps.isEmpty) return math.max(0, rung - kTicksPerBar);
  final s = steps.reduce((x, y) => y.tick > x.tick ? y : x);
  if (!s.held || s.beats == null) return 0;
  return math.max(0, s.tick + (s.beats! * kFlavorTicks).round() - kTicksPerBar);
}

/// Where the kicks of a bar are gone for a beat or longer, in ticks of it:
/// from where the kick before has rung out (see [kickLength]) to the next one
/// or the end of the bar. [rung]: how far a held kick from the bar before it
/// rings on into it. [ringing]: a short hit that rings on there all the same
/// ([KickLen.ringsOut]) is over when it has rung out, not where it is written
/// to end.
List<({int from, int to})> roomIn(
  List<KickStep> steps,
  KickLen len, {
  int rung = 0,
  bool ringing = false,
}) {
  if (steps.isEmpty) {
    return [if (rung < kTicksPerBar) (from: rung, to: kTicksPerBar)];
  }
  final at = [...steps]..sort((x, y) => x.tick - y.tick);
  final out = <({int from, int to})>[];
  if (at.first.tick - rung >= kFlavorTicks) {
    out.add((from: rung, to: at.first.tick));
  }
  for (final (i, s) in at.indexed) {
    final next = i + 1 < at.length ? at[i + 1].tick : kTicksPerBar;
    final way = (next - s.tick) / kFlavorTicks;
    final written = ringing && !s.held && ringsOut(len, way, 1)
        ? null
        : s.beats;
    final rings = written ?? (way > len.most + 0.01 ? len.rest : way);
    final from = s.tick + (rings * kFlavorTicks).ceil();
    if (next - from >= kFlavorTicks) out.add((from: from, to: next));
  }
  return out;
}

/// The bars of a part as its rhythms play them, with the kicks they hold over
/// the bar line (see [KickLen.longHolds]). All in ticks from the part's start.
class GrooveHolds {
  final List<FlavorBar?> _bars;

  /// Where the part ends, and the length of a bar of the song.
  final int end, songBar;

  /// Where the opening of the part is over, 0 without one: a kick is struck
  /// there, whatever rings over it.
  final int opens;

  /// The bars as laid; null: one that plays kicks of its own (a mixable intro,
  /// a half-time opening).
  GrooveHolds(
    this._bars, {
    required this.end,
    required this.songBar,
    this.opens = 0,
  });

  /// How far a kick from before bar [n] rings into it.
  late final List<int> _rung = () {
    final out = <int>[];
    var rung = 0;
    for (final (n, b) in _bars.indexed) {
      out.add(rung);
      rung = b == null || !b.flavor.len.longHolds
          ? 0
          : ringsOver(_with(n, rung), rung);
    }
    return out;
  }();

  List<KickStep> _with(int n, int rung) {
    final b = _bars[n]!;
    if (!b.flavor.len.longHolds) return b.steps;
    final steps = b.special ? b.steps : _filled(b, rung);
    final at = opens - n * kTicksPerBar;
    if (opens <= 0 || at < 0 || at >= kTicksPerBar) return steps;
    if (steps.any((s) => s.tick == at)) return steps;
    // (What rings there goes on, struck again.)
    KickStep? from;
    for (final s in steps) {
      if (s.tick < at && s.tick >= (from?.tick ?? 0)) from = s;
    }
    final till = from == null
        ? rung
        : from.held
        ? from.tick + ((from.beats ?? 1) * kFlavorTicks).round()
        : 0;
    final left = (till - at) / kFlavorTicks;
    return [
      ...steps,
      left < 0.75
          ? KickStep(at)
          : KickStep(
              at,
              rise: from?.rise ?? 0,
              beats: left,
              held: true,
              variation: from?.variation,
            ),
    ];
  }

  List<KickStep> _filled(FlavorBar b, int rung) {
    // (Where the kick that was to ring into it is not there, the beats up to
    // its first one have theirs.)
    final first = b.steps.fold(kTicksPerBar, (x, s) => math.min(x, s.tick));
    if (first - rung < kFlavorTicks) return b.steps;
    return [
      for (var t = 0; t <= first - kFlavorTicks; t += kFlavorTicks)
        if (t >= rung) KickStep(t),
      ...b.steps,
    ];
  }

  /// How far a kick from before bar [n] rings into it, ticks.
  int rungInto(int n) => _rung[n];

  /// What bar [n] plays.
  List<KickStep> stepsOf(int n) => _with(n, _rung[n]);

  /// Whether bar [n] has no kick of its own but is held through.
  bool heldOver(int n) {
    final b = _bars[n];
    return b != null &&
        !b.special &&
        b.flavor.len.longHolds &&
        stepsOf(n).isEmpty;
  }

  /// The long kicks step [s] of bar [n] is: one, or more where a bar of the
  /// song under it has another note ([noteOf] its bars). It ends at the next
  /// kick or the end of the part.
  List<({int from, int to})> pieces(
    int n,
    KickStep s,
    int Function(int bar) noteOf,
  ) {
    final from = n * kTicksPerBar + s.tick;
    var to = math.min(end, from + ((s.beats ?? 1) * kFlavorTicks).round());
    for (var m = n; m < _bars.length && m * kTicksPerBar < to; m++) {
      final at = _bars[m] == null ? const [KickStep(0)] : stepsOf(m);
      for (final x in at) {
        final t = m * kTicksPerBar + x.tick;
        if (t > from) to = math.min(to, t);
      }
    }
    const least = 3 * kFlavorTicks ~/ 4;
    final out = <({int from, int to})>[];
    var at = from;
    for (var q = from ~/ songBar + 1; q * songBar < to; q++) {
      if (noteOf(q) == noteOf(q - 1)) continue;
      out.add((from: at, to: q * songBar));
      at = q * songBar;
      if (to - at < least) return out;
    }
    return out..add((from: at, to: to));
  }
}

/// [steps] with a kick on every beat they leave out for a beat or longer: the
/// same bar for someone who wants no stops ([rung]: see [roomIn]).
List<KickStep> playedThrough(
  List<KickStep> steps,
  KickLen len, {
  int rung = 0,
}) {
  final room = roomIn(steps, len, rung: rung);
  if (room.isEmpty) return steps;
  return [
    ...steps,
    for (final x in room)
      for (
        var t = (x.from / kFlavorTicks).ceil() * kFlavorTicks;
        t < x.to;
        t += kFlavorTicks
      )
        KickStep(t),
  ]..sort((x, y) => x.tick - y.tick);
}

/// What is known about a kick part when its sounds are laid out.
class FlavorPart {
  /// How many kick bars it has, and how many of them a block takes (8, or 6
  /// where three kicks go on two beats: a block ends on a line of the song).
  final int bars, blockBars;

  /// The user's own pick for it (null: none), and how often they asked for a
  /// new idea.
  final String? chosen;
  final int reroll;

  /// It only leads in or out (the mixable bars of DJ mode).
  final bool plain;

  /// The user switched it to this style, or away from it: the others stay as
  /// they are without it, or as they were with it.
  final bool guest;
  final FlavorRules rules;
  const FlavorPart(
    this.bars, {
    this.blockBars = kBlockBars,
    this.chosen,
    this.reroll = 0,
    this.plain = false,
    this.guest = false,
    this.rules = const FlavorRules(),
  });
}

/// How the kicks may vary (from [ZaagOptions.variety], [ZaagOptions.fills],
/// [ZaagOptions.variation]).
class FlavorRules {
  /// Always the lead, in one tone; or another tone every block.
  final bool one, everyBlock;

  /// 0: none, 1: at the end of each block, 2: halfway through it too.
  final int fills;

  /// Stops of a groove or a plan may play; the rhythm may change in a drop.
  final bool stops, moves;
  const FlavorRules({
    this.one = false,
    this.everyBlock = false,
    this.fills = 1,
    this.stops = true,
    this.moves = true,
  });
}

/// What leads an edit of [pick] where a guest would be all there is: another
/// change from the style's own sound, if there is one. (A guest the user
/// picked has no others: it stays.)
KickFlavor _homeOf(OwnKick own, FlavorPick pick) {
  final first = own.flavor(pick.id) ?? own.flavors.first;
  if (!first.guest) return first;
  final others = [
    for (final id in pick.others)
      if (own.flavor(id) case final f? when !f.guest) f,
  ];
  return others.where((f) => !f.main).firstOrNull ??
      others.firstOrNull ??
      first;
}

/// The sounds of every kick part of an edit whose pick is [pick].
///
/// The first drop plays the lead, the ones between take turns with the other
/// flavors of the pick, and the last one takes the lead again or a harder
/// one, or the sound of the style if no drop had it ([KickFlavor.main]). A
/// guest ([KickFlavor.guest]) leads only where another drop follows. A drop
/// of 32 kick bars or more may change once, at a line of 16. A style with
/// plans goes through its plan's blocks instead. What the user picks for one
/// part changes no other part.
List<PartFlavors> layFlavors(
  OwnKick own,
  FlavorPick pick,
  List<FlavorPart> parts, {
  required int take,
}) {
  final out = <PartFlavors>[];
  final drops = [
    for (final (i, p) in parts.indexed)
      if (!p.plain && !p.guest) i,
  ];
  final first = own.flavor(pick.id) ?? own.flavors.first;
  final some = [
    first,
    for (final id in pick.others)
      if (own.flavor(id) case final f? when f.id != first.id) f,
  ];
  final home = _homeOf(own, pick);
  final played = <String, int>{}; // drops a flavor led
  KickFlavor? before; // what the drop before ended on
  for (final (i, part) in parts.indexed) {
    final seed = _mix(take, i + 1, part.reroll);
    final rules = part.rules;
    final lead = part.plain || rules.one || drops.length < 2 ? home : first;
    final pool = rules.one
        ? [lead]
        : [
            lead,
            for (final f in some)
              if (f.id != lead.id) f,
          ];
    final way = pick.laid && !rules.one && !part.plain && own.plans.isEmpty
        ? own.lay
        : DropLay.one;
    PartFlavors done(
      List<FlavorBlock> blocks, {
      KickFlavor? answer,
    }) => PartFlavors(
      blocks,
      answer: answer,
      // (Halfway through eight bars too, where every eight is to be another.)
      fills: part.plain
          ? 0
          : way == DropLay.blocks && rules.fills == 1
          ? 2
          : rules.fills,
      stops: rules.stops,
      lastPart: i == parts.length - 1,
      breathes: !part.plain && own.plans.isEmpty,
      stopsAtEnd: own.breakDrop != null,
      playsOut: own.playsOut && blocks.isNotEmpty && blocks.last.flavor.rings,
      seed: seed,
    );
    // (One that was switched to this style comes in at its place.)
    final n = drops.where((d) => d < i).length;
    final last = !part.guest && drops.length > 1 && n == drops.length - 1;
    final bars = math.max(1, part.bars);
    final size = math.max(1, part.blockBars);
    final count = (bars / size).ceil();
    int len(int b) => math.min(size, bars - b * size);

    if (part.plain) {
      final plan = own.plan(pick.id);
      if (plan == null) {
        final tone = rules.one ? 0 : pick.variation;
        out.add(done([FlavorBlock(0, bars, lead, tone, null)]));
        continue;
      }
      // (Of an order: the sounds of its first drop, a line of 16 each. Half
      // a minute of one of them would be no mix.)
      final sounds = plan.drops.first, line = 2 * size;
      final lines = math.max(1, (bars / line).round());
      out.add(
        done([
          for (var b = 0; b < lines; b++)
            FlavorBlock(
              b * line,
              b == lines - 1 ? bars - b * line : line,
              own.flavor(sounds[b % sounds.length].flavor) ?? lead,
              0,
              null,
            ),
        ]),
      );
      continue;
    }

    // ---- a plan: a new sound every block
    final plan =
        own.plan(part.chosen) ??
        (own.flavor(part.chosen) == null ? own.plan(pick.id) : null);
    if (plan != null && plan.drops.isNotEmpty) {
      final blocks =
          plan.drops[(n + pick.groove + part.reroll) % plan.drops.length];
      final turn = own.turns ? math.max(0, n) + part.reroll : 0;
      final list = <FlavorBlock>[];
      // (What is left over of a drop is a block of its own from half of one
      // on; less than that is too short for a sound to arrive in, and stays
      // with the block before it.)
      final over = bars % size;
      final count = over > 0 && 2 * over < size && bars > size
          ? bars ~/ size
          : (bars / size).ceil();
      int len(int b) => b == count - 1 ? bars - b * size : size;
      for (var b = 0; b < count; b++) {
        final x = blocks[b % blocks.length];
        final f = own.flavor(x.flavor) ?? lead;
        final next = own.flavor(blocks[(b + 1) % blocks.length].flavor) ?? lead;
        final whole = len(b) >= size;
        // (Without fills a block goes on as it is, but for its stop.)
        final end = !whole
            ? BlockEnd.none
            : switch (x.end) {
                BlockEnd.stabs ||
                BlockEnd.dive when rules.fills == 0 => BlockEnd.none,
                BlockEnd.stabs when plan.stabs.isEmpty => BlockEnd.none,
                BlockEnd.dive when plan.dives.isEmpty => BlockEnd.none,
                BlockEnd.stabs
                    when plan.breathers.isNotEmpty && b == count - 1 =>
                  BlockEnd.none,
                _ => x.end,
              };
        // (The first call of a drop that is long enough.)
        final breather =
            end == BlockEnd.stabs &&
            plan.breathers.isNotEmpty &&
            bars >= 2 * size &&
            !list.any((x) => x.breather);
        final pickFrom = switch (end) {
          BlockEnd.stabs when breather => plan.breathers,
          BlockEnd.stabs => plan.stabs,
          BlockEnd.dive => plan.dives,
          _ => const <List<KickStep>>[],
        };
        list.add(
          FlavorBlock(
            b * size,
            len(b),
            f,
            rules.one
                ? 0
                : (pick.variation + turn + b ~/ blocks.length) % _tones(f),
            _groove(
              f,
              pick.groove +
                  (rules.moves ? b ~/ blocks.length : 0) +
                  (own.turns ? pick.variation + turn : 0),
            ),
            end: end,
            breather: breather,
            last: pickFrom.isEmpty
                ? null
                : pickFrom[_mix(seed, 41, b) % pickFrom.length],
            // (The stabs come from a sound made for them; without one from the
            // sound before the line or already from the one after it.)
            lastFlavor: end == BlockEnd.stabs && b + 1 < count
                ? () {
                    final from = own.between.isEmpty
                        ? [null, next]
                        : own.between;
                    return from[_mix(seed, 43, b) % from.length];
                  }()
                : null,
          ),
        );
      }
      out.add(done(list));
      continue;
    }

    // ---- one flavor for the drop
    List<FlavorBlock> lay(KickFlavor? named, int reroll) {
      final dice = _mix(take, i + 1, reroll);
      KickFlavor main;
      if (named != null) {
        main = named;
      } else if (n <= 0 || pool.length == 1) {
        main = lead;
      } else if (last) {
        // (Not on a guest, see [KickFlavor.guest].)
        final ends = pool.where((f) => !f.guest);
        main = !lead.guest || ends.isEmpty
            ? lead
            : ends.firstWhere(
                (f) => f.id != before?.id,
                orElse: () => ends.first,
              );
        final known = ends.where((f) => f.main).firstOrNull;
        final missing = known != null && !played.containsKey(known.id);
        if (missing) main = known;
        for (final f in ends) {
          if (missing) break;
          // (Too short to change on its way, it does not repeat the drop
          // before it.)
          if (f.id == before?.id && bars < 4 * size) continue;
          if (f.hardness > main.hardness + 0.05) main = f;
        }
      } else {
        main = pool[1 + (n - 1) % (pool.length - 1)];
        if (main.id == before?.id) {
          main = pool[(pool.indexOf(main) + 1) % pool.length];
        }
      }
      if (named == null && reroll > 0) {
        main = pool[(pool.indexOf(main) + reroll) % pool.length];
      }
      // The change at a line of 16: always where the last drop would only
      // repeat the one before it, else now and then.
      var other = main;
      var change = 0; // the block it comes at
      final line = 2 * size;
      if (named == null &&
          !rules.one &&
          pool.length > 1 &&
          bars >= 4 * size &&
          (main.id == before?.id || _mix(dice, 61).isOdd)) {
        final rest = [
          for (final f in pool)
            if (f.id != main.id) f,
        ];
        other = rest[_mix(dice, 67) % rest.length];
        change = line * ((bars ~/ line) ~/ 2) ~/ size;
        // (It ends on the one it is there for.)
        if (last || main.id == before?.id) (main, other) = (other, main);
      }
      final list = <FlavorBlock>[];
      if (named == null && way != DropLay.one) {
        final sounds = way == DropLay.home
            ? _homeFirst(own.flavor(own.home) ?? main, pool, count, n)
            : _byTurns(main, pool, count, n, last, dice);
        final most = <String, int>{};
        for (var b = 0; b < count; b++) {
          final f = sounds[b];
          final heard = most[f.id] = (most[f.id] ?? -1) + 1;
          final seen = (played[f.id] ?? 0) + reroll + heard;
          final from = (f.id == lead.id ? pick.groove : _mix(take, 73)) + seen;
          final all = [...f.grooves, ...f.more];
          list.add(
            FlavorBlock(
              b * size,
              len(b),
              f,
              // (The style's own sound keeps the tone it is known by.)
              f.id == own.home
                  ? 0
                  : ((f.id == lead.id ? pick.variation : 0) + seen) % _tones(f),
              all.isEmpty
                  ? null
                  : all[(rules.moves ? from : from - heard) % all.length],
            ),
          );
        }
        return list;
      }
      for (var b = 0; b < count; b++) {
        final f = change > 0 && b >= change ? other : main;
        final seen = played[f.id] ?? 0;
        final tone = rules.one
            ? 0
            : (f.id == lead.id ? pick.variation : 0) +
                  seen +
                  reroll +
                  (rules.everyBlock ? const [0, 1, 0, 2][b % 4] : 0);
        final rhythm =
            (f.id == lead.id ? pick.groove : _mix(take, 73)) +
            seen +
            reroll +
            (rules.moves ? b ~/ 2 : 0);
        list.add(
          FlavorBlock(
            b * size,
            len(b),
            f,
            tone % _tones(f),
            _groove(f, rhythm),
          ),
        );
      }
      return list;
    }

    // (The drops after it go by what it would play without the user's pick.)
    final auto = lay(null, 0), named = own.flavor(part.chosen);
    KickFlavor? answer;
    if (way == DropLay.blocks && named == null && rules.fills > 0) {
      final others = [
        for (final f in pool)
          if (!f.guest && f.id != auto.first.flavor.id) f,
      ];
      if (others.isNotEmpty) {
        answer = others[_mix(seed, 97) % others.length];
      }
    }
    out.add(
      done(
        named == null && part.reroll == 0 ? auto : lay(named, part.reroll),
        answer: answer,
      ),
    );
    if (part.guest) continue;
    for (final id in {for (final b in auto) b.flavor.id}) {
      played[id] = (played[id] ?? 0) + 1;
    }
    before = auto.last.flavor;
  }
  return out;
}

/// The sounds of the [count] blocks of drop [n] in a style whose [home] sound
/// carries all of them: the first drop opens on it and every drop ends on it.
/// The others of [pool] have eight bars of a drop, never more.
List<KickFlavor> _homeFirst(
  KickFlavor home,
  List<KickFlavor> pool,
  int count,
  int n,
) {
  final others = [
    for (final f in pool)
      if (f.id != home.id && !f.guest) f,
  ];
  final out = List.filled(count, home);
  if (others.isEmpty) return out;
  final other = others[math.max(0, n) % others.length];
  if (count >= 3) {
    out[count - 2] = other;
  } else if (count == 2 && n > 0) {
    out[0] = other;
  }
  return out;
}

/// The sounds of the [count] blocks of a drop that starts on [main] and has
/// another one of [pool] for eight bars or sixteen: the same kick all through
/// is what makes a long drop stand still.
List<KickFlavor> _byTurns(
  KickFlavor main,
  List<KickFlavor> pool,
  int count,
  int n,
  bool last,
  int dice,
) {
  final out = List.filled(count, main);
  if (main.guest) return out;
  final others = [
    for (final f in pool)
      if (f.id != main.id && !f.guest) f,
  ];
  if (others.isEmpty) return out;
  final other = others[(math.max(0, n) + dice) % others.length];
  for (var b = 0; b < count; b++) {
    if (count == 2
        ? b == 1 && !last
        : b % 4 == 2 || b % 4 == 1 && b == count - 2) {
      out[b] = other;
    }
  }
  return out;
}

int _tones(KickFlavor f) => f.turning;

KickGroove? _groove(KickFlavor f, int i) =>
    f.grooves.isEmpty ? null : f.grooves[i % f.grooves.length];

/// Whether a hit its rhythm cuts short rings on, with [way] seconds up to the
/// next one, on a kick beat of [beat] seconds (see [KickLen.ringsOut]).
bool ringsOut(KickLen k, double way, double beat) =>
    k.ringsOut && way > k.most * beat + 0.01;

/// How long a kick of [k] rings with [way] seconds up to the next one (or a
/// silence), on a kick beat of [beat] seconds, and the fade at its end. It
/// lasts until the next one cuts it, over a missing beat too, and
/// [KickLen.rest] before anything longer. [room]: the most it may last (a cap
/// of its own); [toNext]: seconds to the next kick (null: there is none).
/// [last]: an edit's last kick.
({double len, double fade}) kickLength(
  KickLen k, {
  required double way,
  required double room,
  required double beat,
  double? toNext,
  bool last = false,
}) {
  if (last) {
    final len = math.min(room, k.most * beat);
    return (len: len, fade: k.lastFade * len);
  }
  final len = way > k.most * beat + 0.01
      ? math.min(room, k.rest * beat)
      : room >= k.fill * way
      ? way
      : room;
  final cut = toNext != null && toNext - len < k.stopFade;
  return (len: len, fade: math.min(cut ? k.fade : k.stopFade, 0.3 * len));
}
