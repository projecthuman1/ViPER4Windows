// The extra gallops and the quick rows of kicks in the kicks of the app: laid
// over the finished plan of an edit, by dice of their own, so that a plan
// without them is the plan it always was.

import 'dart:math' as math;

import 'zaag_beat_kick.dart' show KickCut;
import 'zaag_design.dart';
import 'zaag_design_kick.dart' show flavorOfBase;
import 'zaag_kick_levels.dart';
import 'zaag_long_kick.dart' show KickHold, kHoldFade;
import 'zaag_move_fit.dart';
import 'zaag_render.dart' show KickHit, Section, kChokeFade;

// ---------------------------------------------------------------------------
// The tables: which styles get what. (Change them here and nowhere else.)

/// What a style gets.
class ExtraRule {
  /// The kicks of it that get the favourite gallop ([KickBase.kick]); null:
  /// all of them; empty: none. (Never one on which it would be too soft, see
  /// [KickFit.softGallop].)
  final Set<String>? gallops;

  /// The kicks of it that play a row, and with which of their tones (from 1):
  /// all of the row, or its sixths as quarters. The low of all others is too
  /// thin in fast hits ([kRowLow]), or comes after their knock: the first of
  /// these that the edit has plays it for them. null: every kick; empty: no
  /// rows.
  final Map<String, ({String all, String quarters})>? rows;

  /// Whether it gets the long row (not where the style has one of its own).
  final bool long;

  /// Whether a few of its kicks become long ones ([kMadeLong]) for the gallop,
  /// where it has none that are long enough: most of its edits have none.
  final bool makesLong;

  const ExtraRule({
    this.gallops,
    this.rows,
    this.long = true,
    this.makesLong = false,
  });
}

/// The styles that get any. The ones that are not here get nothing: they are
/// soft, or their rhythm is what they are.
const extraRules = <String, ExtraRule>{
  'Terror': ExtraRule(
    makesLong: true,
    rows: {
      'terror_drive': (all: '13', quarters: '2'),
      'terror_sub_roll': (all: '12', quarters: '3'),
      'terror_gate': (all: '13', quarters: ''),
      'terror_pulse': (all: '', quarters: '12'),
    },
  ),
  'Uptempo': ExtraRule(makesLong: true, rows: _uptempoRows),
  'Raw uptempo': ExtraRule(),
  'Hardstyle': ExtraRule(
    makesLong: true,
    rows: {
      'hardstyle_gated_tok': (all: '12', quarters: ''),
      'hardstyle_square_fall': (all: '123', quarters: ''),
      'hardstyle_falling_punch': (all: '3', quarters: ''),
    },
  ),
  'Rawstyle': ExtraRule(makesLong: true),
  'Long zaag': ExtraRule(),
  'High zaag': ExtraRule(),
  'Frenchcore': ExtraRule(
    makesLong: true,
    rows: {
      'french_bounce': (all: '123', quarters: ''),
      'french_roll': (all: '123', quarters: ''),
      'french_growl': (all: '123', quarters: ''),
    },
  ),
  'Zaagphoric': ExtraRule(),
  'Hard': ExtraRule(),
  // (Its kick is a knock and then its bass: no row holds it together.)
  'Hardtekk': ExtraRule(makesLong: true, rows: {}),
  'Mix up': ExtraRule(
    makesLong: true,
    gallops: {'mixup_swell', 'mixup_sweep', 'mixup_crackle', 'mixup_octave'},
    rows: {
      'mixup_swell': (all: '123', quarters: ''),
      'mixup_sweep': (all: '12', quarters: ''),
      'mixup_crackle': (all: '12', quarters: ''),
    },
  ),
  // (Its dark wall moves like this by itself.)
  'KRACH': ExtraRule(gallops: {'krach_wall', 'krach_roll'}, long: false),
  // (Its metal stays at its one pitch: only how much of it there is moves.)
  'Industrial': ExtraRule(
    makesLong: true,
    rows: {
      'industrial_anvil': (all: '1234', quarters: ''),
      'industrial_slam': (all: '1234', quarters: ''),
    },
  ),
  'Oldschool hardcore': ExtraRule(makesLong: true),
  'Tekk bounce': ExtraRule(makesLong: true, rows: {}),
  'Switch-up': ExtraRule(),
  'Sped up': ExtraRule(),
  'Drops only': ExtraRule(),
};
const _uptempoRows = {
  'uptempo_crunch': (all: '', quarters: '123'),
  'uptempo_step': (all: '13', quarters: '2'),
  'uptempo_buzz': (all: '', quarters: '3'),
};

/// The gallop the user likes best, as it is put on the kicks of the app.
final HitMove kFavouriteMove = HitMove([BeatMove(Gallop.favourite)]);

/// The rows: how many hits, how many beats apart, and how strong. They end
/// where the next bar starts.
typedef RowRun = ({int hits, double apart, double gain});
const kShortRow = <RowRun>[
  (hits: 4, apart: 1 / 4, gain: 0.85),
  (hits: 3, apart: 1 / 6, gain: 0.85),
];

/// (It has four beats; its last two sixths are left out: a breath before the
/// landing.)
const kLongRow = <RowRun>[
  (hits: 6, apart: 1 / 3, gain: 0.9),
  (hits: 10, apart: 1 / 6, gain: 0.8),
];

/// Where in the 32 kick beats of a block kicks become long ones, and up to
/// where (each rings on to the next kick, and starts again where the bar's note
/// is another one).
const kMadeLong = <({double from, double to})>[
  (from: 8, to: 15),
  (from: 24, to: 31),
];

/// How much of the blocks, and of the lines of eight bars, gets something; how
/// many of the rows are long ones; the kick beats of a block; the least length
/// of a kick that gallops, beats; and the closest two hits may be, seconds.
double _shareOf(ExtraGallops a) => switch (a) {
  ExtraGallops.off => 0,
  ExtraGallops.some => 1 / 4,
  ExtraGallops.often => 1 / 2,
};
const _longRows = 1 / 3, _block = 32, _leastHeld = 2.0, _closest = 0.050;

// ---------------------------------------------------------------------------

/// What is laid over the kicks of an edit.
class ExtraMoves {
  /// How often the gallop [Gallop.favourite] and the row t-t-t-t-ttt turn up,
  /// and which of the two do.
  final ExtraGallops amount;
  final bool favourite, row;

  /// The gallop of a kick of the user's, for [share] (0 to 1) of the long
  /// kicks, whatever [amount] says ([DesignMode.gallop]); null: none.
  final HitMove? mine;
  final double share;

  const ExtraMoves({
    this.amount = ExtraGallops.off,
    this.favourite = true,
    this.row = true,
    this.mine,
    this.share = 0.5,
  });

  /// Whether there is nothing to lay: [layExtraMoves] need not be called.
  bool get isNothing =>
      mine == null && (amount == ExtraGallops.off || !favourite && !row);
}

/// One kick part of an edit, as [layExtraMoves] is told about it.
class ExtraPart {
  /// Which part it is, from 0, and which drop it is, from 0 (null: none: an
  /// intro, an outro to mix in). Only drops get something.
  final int index;
  final int? drop;

  /// The style it is kicked in.
  final String style;

  /// Where it starts, a place among the song's beats, how many kick beats it
  /// has, and how many of these go to a beat of the song.
  final double from, beats, perBeat;

  /// Whether its long kicks are the kick itself (LongSound.kick) and not a
  /// synth in its place: only these get a gallop.
  final bool holdsKick;

  /// Whether kicks of it may become long ones: not where the user wants none.
  final bool mayHold;

  const ExtraPart({
    required this.index,
    required this.drop,
    required this.style,
    required this.from,
    required this.beats,
    required this.perBeat,
    required this.holdsKick,
    this.mayHold = true,
  });

  /// The place among the song's beats of its kick beat [beat].
  double at(double beat) => from + beat / perBeat;
}

/// [hits] with the gallops and rows of [what] in them.
///
/// [hits] are those of the planner, in the order of their time and before the
/// user's changes to single kicks; the list is not changed, and it is given
/// back itself where nothing is laid. The new one is in the same order. Their
/// lengths and cuts are worked out later, as those of all others.
///
/// - A gallop is put on a hit as [KickHit.move], nothing else about it changes.
///   In a style that has no long kicks for it some are made
///   ([ExtraRule.makesLong]): one kick is held in place of the ones after it.
/// - A row takes the hits out that are where it is and puts short ones there,
///   on the bank, the note and the filter of the kick before it.
///
/// [baseOf]: the kick of the app that a bank of the pool is a tone of (null:
/// a recorded one, a growl, a kick of the user's: they get nothing).
/// [bankOf]: the bank of such a kick (null: not in this edit's pool), for a
/// row where the kick itself is too thin for one.
/// [beatTime]: seconds of a place among the song's beats.
/// [keepOut]: seconds where nothing is laid and no row reaches into: stops,
/// pauses, rolls, builds, bars to mix in, the last beats of the edit, and the
/// kicks the user changed or played. [noRows]: where only no row is: the figures (a long kick of one may
/// gallop, which moves no kick). [mutes]: where the song is silent and the kicks
/// go on: nothing is laid there, but a long kick may ring on into it.
/// [driven]: whether the KRACH kicks are the driven ones.
/// [noGap]: whether a long kick that is made keeps the kicks that come before a
/// stop: without them there is no beat for two bars.
/// [seed]: of the edit's take. Its dice are the pass's own; the planner's are
/// never touched.
List<KickHit> layExtraMoves(
  List<KickHit> hits, {
  required ExtraMoves what,
  required List<ExtraPart> parts,
  required KickBase? Function(int bank) baseOf,
  required int? Function(KickBase base) bankOf,
  required double Function(double place) beatTime,
  List<Section> keepOut = const [],
  List<Section> noRows = const [],
  List<Section> mutes = const [],
  int seed = 0,
  bool driven = true,
  bool noGap = false,
}) {
  if (what.isNothing || hits.isEmpty) return hits;
  final drops = [
    for (final p in parts)
      if (p.drop != null && p.beats > 0) p,
  ];
  // The rows first: a long kick that one cuts short may be too short then.
  final rows = what.row && what.amount != ExtraGallops.off
      ? _layRows(
          hits,
          share: _shareOf(what.amount),
          parts: drops,
          baseOf: baseOf,
          bankOf: bankOf,
          beatTime: beatTime,
          keepOut: [...keepOut, ...mutes, ...noRows],
          seed: seed,
          driven: driven,
        )
      : hits;
  final was = Set<KickHit>.identity()..addAll(hits);
  return _layGallops(
    rows,
    what: what,
    parts: drops,
    baseOf: baseOf,
    beatTime: beatTime,
    keepOut: [...keepOut, ...mutes],
    // (No figure and no row is made a long kick.)
    noLong: [
      ...keepOut,
      ...noRows,
      for (final h in rows)
        if (!was.contains(h)) Section(h.t, h.t + h.gate),
    ],
    seed: seed,
    driven: driven,
    noGap: noGap,
  );
}

/// Dice for one thing at one place of an edit, so that no other place changes
/// them.
math.Random _dice(int seed, int part, int block, int tag) {
  var h = 0x811c9dc5;
  for (final x in [seed, part, block, tag]) {
    for (var s = 0; s < 32; s += 8) {
      h = ((h ^ ((x >> s) & 0xff)) * 0x01000193) & 0xffffffff;
    }
  }
  h ^= h >> 15;
  h = (h * 0x2c1b3c6d) & 0xffffffff;
  return math.Random(h ^ (h >> 13));
}

/// (What the dice are for.)
const _forGallops = 1, _forRows = 2, _forMine = 3;

/// The first of [hits] at [t] seconds or later.
int _from(List<KickHit> hits, double t) {
  var lo = 0, hi = hits.length;
  while (lo < hi) {
    final m = (lo + hi) >> 1;
    hits[m].t < t ? lo = m + 1 : hi = m;
  }
  return lo;
}

// ---- the gallops

/// Eight bars of a drop with the hits in it that could gallop.
class _Block {
  final ExtraPart part;
  final int index;

  /// The hits that can have the user's own gallop, and the ones that can have
  /// the favourite.
  final List<int> any, usual;
  _Block(this.part, this.index, this.any, this.usual);
}

/// A long kick that could be: the first hit and the one after the last that it
/// takes the place of.
typedef _Made = ({int from, int to, KickHit hit});

List<KickHit> _layGallops(
  List<KickHit> hits, {
  required ExtraMoves what,
  required List<ExtraPart> parts,
  required KickBase? Function(int) baseOf,
  required double Function(double) beatTime,
  required List<Section> keepOut,
  required List<Section> noLong,
  required int seed,
  required bool driven,
  bool noGap = false,
}) {
  final mine = what.mine == null || what.mine!.isNothing ? null : what.mine;
  final share = what.favourite ? _shareOf(what.amount) : 0.0;
  if (share == 0 && mine == null) return hits;
  final blocks = <_Block>[
    for (final p in parts)
      for (var b = 0; b * _block < p.beats - 0.5; b++)
        _blockOf(hits, p, b, baseOf, beatTime, keepOut, driven),
  ];
  final laid = <int, HitMove>{}, made = <_Made>[];

  // The user's: as many of the blocks as he said, spread evenly, one at least.
  final his = <_Block>{};
  if (mine != null) {
    var can = blocks.where((b) => b.any.isNotEmpty).toList();
    var long = const <_Block, List<_Made>>{};
    if (can.isEmpty) {
      // (No long kick anywhere: some are made for it.)
      long = {
        for (final b in blocks)
          b: _madeIn(
            hits,
            b,
            (_) => true,
            baseOf,
            beatTime,
            noLong,
            mine,
            noGap,
          ),
      }..removeWhere((_, l) => l.isEmpty);
      can = [...long.keys];
    }
    var sum = _dice(seed, 0, 0, _forMine).nextDouble();
    for (final b in can) {
      sum += what.share.clamp(0.0, 1.0);
      if (sum < 1 - 1e-9) continue;
      sum -= 1;
      his.add(b);
    }
    if (his.isEmpty && can.isNotEmpty) {
      his.add(can[_dice(seed, 1, 0, _forMine).nextInt(can.length)]);
    }
    for (final b in his) {
      for (final i in b.any) {
        laid[i] = mine;
      }
      made.addAll(long[b] ?? const []);
    }
  }

  // The favourite: whole blocks, never two in a row, not at the very start,
  // one at least.
  if (share > 0) {
    final long = {
      for (final b in blocks)
        if (b.usual.isEmpty && (extraRules[b.part.style]?.makesLong ?? false))
          b: _madeIn(
            hits,
            b,
            (base) => _mayGallop(b.part.style, base, driven),
            baseOf,
            beatTime,
            noLong,
            kFavouriteMove,
            noGap,
          ),
    };
    final can = [
      for (final b in blocks)
        if ((b.usual.isNotEmpty || (long[b]?.isNotEmpty ?? false)) &&
            !his.contains(b) &&
            !(b.part.drop == 0 && b.index == 0))
          b,
    ];
    final got = <_Block>[];
    for (final b in can) {
      final last = got.lastOrNull;
      if (last != null && last.part == b.part && last.index == b.index - 1) {
        continue;
      }
      // (So often that it is this share of all with the ones left out; the
      // first of a drop as often as any.)
      final open = can.any((x) => x.part == b.part && x.index == b.index - 1);
      final p = open ? share / (1 - share) : share;
      if (_dice(seed, b.part.index, b.index, _forGallops).nextDouble() < p) {
        got.add(b);
      }
    }
    if (got.isEmpty && can.isNotEmpty) {
      got.add(can[_dice(seed, 0, 0, _forGallops).nextInt(can.length)]);
    }
    for (final b in got) {
      for (final i in b.usual) {
        laid[i] = kFavouriteMove;
      }
      made.addAll(long[b] ?? const []);
    }
  }
  if (laid.isEmpty && made.isEmpty) return hits;
  final longAt = {for (final m in made) m.from: m.hit};
  final gone = {
    for (final m in made)
      for (var i = m.from + 1; i < m.to; i++) i,
  };
  return [
    for (final (i, h) in hits.indexed)
      if (!gone.contains(i))
        longAt[i] ?? (laid[i] == null ? h : h.withMove(laid[i])),
  ];
}

_Block _blockOf(
  List<KickHit> hits,
  ExtraPart p,
  int index,
  KickBase? Function(int) baseOf,
  double Function(double) beatTime,
  List<Section> keepOut,
  bool driven,
) {
  final from = index * _block.toDouble();
  final to = math.min(p.beats, from + _block);
  final start = beatTime(p.at(from)) - 0.01, end = beatTime(p.at(to)) - 0.01;
  final beat = (end - start) / (to - from);

  final any = <int>[], usual = <int>[];
  for (var i = _from(hits, start); i < hits.length && hits[i].t < end; i++) {
    final h = hits[i];
    // (One that has a movement keeps it.)
    if (h.move != null) continue;
    var len = switch (h.hold) {
      final hold? => p.holdsKick ? hold.len : 0.0,
      null => h.sustain ? h.gate : 0.0,
    };
    if (i + 1 < hits.length) len = math.min(len, hits[i + 1].t - h.t);
    for (final k in keepOut) {
      if (k.end <= h.t + 1e-6 || k.start >= h.t + len) continue;
      len = math.max(0, k.start - h.t);
    }
    if (len < _leastHeld * beat - 0.02) continue;
    final base = baseOf(h.bank);
    if (base == null) continue;
    any.add(i);
    if (_mayGallop(p.style, base, driven)) usual.add(i);
  }
  return _Block(p, index, any, usual);
}

/// Whether the favourite may be on the kick [base] in a part in [style].
bool _mayGallop(String style, KickBase base, bool driven) {
  final rule = extraRules[style];
  return rule != null &&
      (rule.gallops?.contains(base.kick) ?? true) &&
      extraRules.containsKey(base.style) &&
      !kickFitOf(base, driven: driven).softGallop;
}

/// The long kicks that could be made in the block [b], of the kicks that [may].
List<_Made> _madeIn(
  List<KickHit> hits,
  _Block b,
  bool Function(KickBase) may,
  KickBase? Function(int) baseOf,
  double Function(double) beatTime,
  List<Section> keepOut,
  HitMove move,
  bool noGap,
) {
  final p = b.part, at = b.index * _block.toDouble();
  if (!p.holdsKick || !p.mayHold) return const [];
  return [
    for (final x in kMadeLong)
      if (at + x.from + _leastHeld <= p.beats)
        ..._madeLong(
          hits,
          p,
          at + x.from,
          math.min(p.beats, at + x.to),
          may,
          baseOf,
          beatTime,
          keepOut,
          move,
          noGap,
        ),
  ];
}

/// The long kicks from kick beat [from] of [p] up to [to] (the next kick from
/// there on ends them), on the kick that is there and with [move].
List<_Made> _madeLong(
  List<KickHit> hits,
  ExtraPart p,
  double from,
  double to,
  bool Function(KickBase) may,
  KickBase? Function(int) baseOf,
  double Function(double) beatTime,
  List<Section> keepOut,
  HitMove move,
  bool noGap,
) {
  final out = <_Made>[], beat = _beatOf(p, from, beatTime);
  final last = beatTime(p.at(math.min(p.beats, to + 1))) - 0.012;
  var i = _from(hits, beatTime(p.at(from)) - 0.012);
  // (More than one where the note changes on the way.)
  while (i < hits.length) {
    final h = hits[i], place = from + (h.t - beatTime(p.at(from))) / beat;
    final bar = (place / 4).roundToDouble() * 4;
    if (place > to - _leastHeld + 0.02 || (place - bar).abs() > 0.03) break;
    final base = baseOf(h.bank);
    if (base == null ||
        !may(base) ||
        h.move != null ||
        h.hold != null ||
        h.sustain ||
        h.hp > 0 ||
        h.rise != 0) {
      break;
    }
    // Up to the first kick from [to] on, or on another note.
    var end = i + 1;
    while (end < hits.length &&
        hits[end].t < last &&
        hits[end].t < beatTime(p.at(to)) - 0.012 &&
        hits[end].step == h.step) {
      end++;
    }
    // (One whose note changes between two bars ends at that bar's kick.)
    var till = end < hits.length ? math.min(hits[end].t, last) : last;
    for (final k in keepOut) {
      if (k.end > h.t + 1e-6 && k.start < till) till = k.start;
    }
    if (noGap && till - h.t > 4.5 * beat) {
      // (Into a stop of more than a beat: only to the next bar, whose own kicks
      // lead there.)
      final next = _from(hits, till - 0.012), line = h.t + 4 * beat;
      final there = _from(hits, line - 0.03);
      if ((next >= hits.length || hits[next].t - till > 1.1 * beat) &&
          there < hits.length &&
          (hits[there].t - line).abs() <= 0.03) {
        till = hits[there].t;
        end = there;
      }
    }
    final len = till - h.t, level = kickLevelsOf(base);
    if (len < _leastHeld * beat - 0.02) break;
    while (end > i + 1 && hits[end - 1].t > till - 0.012) {
      end--;
    }
    out.add((
      from: i,
      to: end,
      hit: KickHit(
        h.t,
        h.gain,
        len,
        h.duck,
        bank: h.bank,
        step: h.step,
        shift: h.shift,
        lp: h.lp,
        gateFade: kHoldFade,
        lift: h.lift,
        low: h.low,
        stepUp: h.stepUp,
        kickBeat: h.kickBeat,
        hold: KickHold(
          len / (beat * p.perBeat),
          k: p.perBeat,
          beatSec: beat * p.perBeat,
        ),
        // (In the place of whole kicks, as loud and as deep as they are.)
        move: move.lifted(level.heldLow, level.heldLoud),
      ),
    ));
    if (end >= hits.length || hits[end].step == h.step) break;
    i = end;
  }
  return out;
}

/// Seconds of a kick beat of [p] from its kick beat [at] on.
double _beatOf(ExtraPart p, double at, double Function(double) beatTime) =>
    (beatTime(p.at(at + 4)) - beatTime(p.at(at))) / 4;

// ---- the rows

List<KickHit> _layRows(
  List<KickHit> hits, {
  required double share,
  required List<ExtraPart> parts,
  required KickBase? Function(int) baseOf,
  required int? Function(KickBase) bankOf,
  required double Function(double) beatTime,
  required List<Section> keepOut,
  required int seed,
  required bool driven,
}) {
  final out = <int>{}, added = <KickHit>[];
  final others = <({List<int> out, List<KickHit> hits})>[];
  for (final p in parts) {
    final rule = extraRules[p.style];
    if (rule == null || (rule.rows?.isEmpty ?? false)) continue;
    // (Never into the last bar of a drop.)
    for (var b = 0; (b + 1) * _block < p.beats - 0.5; b++) {
      final r = _dice(seed, p.index, b, _forRows);
      final here = r.nextDouble() < share, long = r.nextDouble() < _longRows;
      final end = (b + 1) * _block.toDouble();
      final runs = long && rule.long && b.isOdd ? kLongRow : kShortRow;
      final row = _rowAt(
        hits,
        p,
        end,
        runs,
        rule,
        baseOf,
        bankOf,
        beatTime,
        keepOut,
        driven,
      );
      if (row == null) continue;
      if (!here) {
        others.add(row);
        continue;
      }
      out.addAll(row.out);
      added.addAll(row.hits);
    }
  }
  // (One at least, where there is a place for it.)
  if (added.isEmpty) {
    if (others.isEmpty) return hits;
    final row = others[_dice(seed, 0, 0, _forRows).nextInt(others.length)];
    out.addAll(row.out);
    added.addAll(row.hits);
  }
  final all = [
    for (final (i, h) in hits.indexed)
      if (!out.contains(i)) h,
    ...added,
  ];
  // (No two of them are at the same time: what was in a row's place is gone.)
  return all..sort((a, b) => a.t.compareTo(b.t));
}

/// The row that lands on kick beat [end] of [p], and the hits it takes the
/// place of; null where there is none.
({List<int> out, List<KickHit> hits})? _rowAt(
  List<KickHit> hits,
  ExtraPart p,
  double end,
  List<RowRun> runs,
  ExtraRule rule,
  KickBase? Function(int) baseOf,
  int? Function(KickBase) bankOf,
  double Function(double) beatTime,
  List<Section> keepOut,
  bool driven,
) {
  final beats = runs.fold(0.0, (s, x) => s + x.hits * x.apart);
  final from = end - (identical(runs, kLongRow) ? 4 : beats);
  final start = beatTime(p.at(from)), land = beatTime(p.at(end));
  final beat = (land - start) / (end - from);
  if (keepOut.any((k) => k.start < land - 1e-3 && k.end > start + 1e-3)) {
    return null;
  }
  // It lands on a kick, and there is one in the bar before it.
  final last = _from(hits, land - 0.012), first = _from(hits, start - 0.012);
  if (last >= hits.length || hits[last].t > land + 0.012) return null;
  final bar = _from(hits, beatTime(p.at(end - 4)) - 0.012);
  final before = hits[first].t < start + 0.012 ? first : first - 1;
  if (before < 0) return null;
  final like = hits[before];
  if (like.t < start - 4 * beat - 0.012) return null;
  // (Not after a quick one that only rings on because nothing follows it: with
  // the row there it would leave a hole.)
  if (first > 0) {
    final h = hits[first - 1];
    if (h.gate > 0 && start - h.t - h.gate > 0.3 * beat) return null;
  }
  if (like.t < beatTime(p.at(0)) - 0.012 || like.hp > 0) return null;

  // Who plays it: the kick that is there, else another tone of it, else
  // another kick of its style. Where all of them are too thin for anything
  // that fast, there is no row.
  final base = baseOf(like.bank);
  if (base == null) return null;
  // (Whether a kick can, and all of it.)
  bool? can(KickBase b) {
    final rows = rule.rows, tone = '${b.tone + 1}';
    if (rows == null) {
      final fit = kickFitOf(b, driven: driven);
      final low = kickLevelsOf(b, driven: driven).row;
      return fit.weakRow || fit.thirdsOnly || low < kRowLow ? null : true;
    }
    final x = rows[b.kick];
    if (x == null) return null;
    if (x.all.contains(tone)) return true;
    return x.quarters.contains(tone) ? false : null;
  }

  var bank = like.bank, played = base;
  var good = can(base);
  if (good == null) {
    search:
    for (final kick in {base.kick, ...?rule.rows?.keys}) {
      for (var i = 0; i < 4; i++) {
        final b = KickBase(base.style, kick, (base.tone + i) % 4);
        final ok = can(b), at = ok == null ? null : bankOf(b);
        if (at == null) continue;
        bank = at;
        played = b;
        good = ok;
        break search;
      }
    }
  }
  if (good == null) return null;
  final quarters = !good, more = kickLevelsOf(played, driven: driven).rowLow;

  // As loud as the kicks around it.
  var gain = like.gain, duck = like.duck;
  for (var i = math.max(0, bar - 4); i < last; i++) {
    if (hits[i].t < beatTime(p.at(math.max(0, end - 8))) - 0.012) continue;
    gain = math.max(gain, hits[i].gain);
    duck = math.max(duck, hits[i].duck);
  }
  final off = flavorOfBase(played)?.mix.offDuck ?? 0.6;
  final row = <KickHit>[];
  final move = more > 0 ? HitMove(const [BeatMove.own], lowDb: more) : null;
  var at = from;
  for (final run in runs) {
    var apart = run.apart, n = run.hits;
    // (A quarter is as short as it gets where a sixth would be too close.)
    if (apart < 1 / 4 && (quarters || apart * beat < _closest)) {
      n = (n * apart * 4).round();
      apart = 1 / 4;
    }
    for (var i = 0; i < n; i++) {
      final place = at + i * apart, len = apart * beat;
      final onBeat = (place - place.roundToDouble()).abs() < 0.01;
      row.add(
        KickHit(
          beatTime(p.at(place)),
          gain * run.gain,
          0,
          onBeat ? duck : duck * off,
          bank: bank,
          step: like.step,
          shift: like.shift,
          lp: like.lp,
          // (Its air: the next one hits into silence.)
          gate: len - math.min(0.012, 0.16 * len),
          gateFade: kChokeFade,
          lift: like.lift,
          low: like.low,
          stepUp: like.stepUp,
          kickBeat: like.kickBeat,
          cut: KickCut.of(apart),
          move: move,
        ),
      );
    }
    at += run.hits * run.apart;
  }
  return (out: [for (var i = first; i < last; i++) i], hits: row);
}
