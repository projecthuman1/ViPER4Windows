// The magic of the kick designer: rules and dice that make kicks out of
// kicks. None of them makes a sound of its own; all but [touchKick] and
// [wishKick] (which have [touchGood] and [wishGood] for that) measure what
// they made (see zaag_design_check.dart) before they give it back, which takes
// up to a few seconds: not for the isolate that draws. (Every argument and
// result can be sent to another one.)
//
// All of them: what [KickStay] says stays. The same arguments give the same
// kick, and [KickDesign.seed] is the one it was made with. Each new kick has a
// new id and name (and no day: [KickDesign.made] is for whoever saves it);
// [touchKick] and [wishKick] change the one in hand and leave both.
//
// A kick is always made from one base, never of two: one voice.

import 'dart:math' as math;

import 'zaag_beat_kick.dart' show SongFacts;
import 'zaag_design.dart';
import 'zaag_design_check.dart';
import 'zaag_design_kick.dart';
import 'zaag_design_names.dart';
import 'zaag_flavor.dart' show flavorFit, kIndustrialStyle;
import 'zaag_move_fit.dart';
import 'zaag_style_voice.dart' show styleVoice;

/// One of a few kicks to pick from: what it is among them, and in a few words
/// why.
typedef KickCard = ({String title, String why, KickDesign kick});

/// The wishes, as their buttons read.
enum KickWish {
  better('Make it better'),
  heavier('Heavier'),
  rougher('Rougher'),
  darker('Darker'),
  brighter('Brighter'),
  calmer('Calmer'),
  moreGallop('More gallop');

  final String label;
  const KickWish(this.label);
}

// ---------------------------------------------------------------------------
// The tables

/// How far the magic goes with each number: not as far as the hand can.
abstract final class MagicRange {
  static const hitDb = (-4.0, 5.5), hitMs = (15.0, 70.0);
  static const lowDb = (-0.5, 4.0);
  static const fall = (0.0, 14.0), fallMs = (25.0, 110.0);
  static const metalDb = (-6.0, 5.0), bright = (-0.8, 0.8);
  static const dirt = (0.0, 1.0);
  static const depth = (0.45, 1.0), ticks = (0.0, 1.0);
}

/// The gallops magic may give a kick whose metal rings at one pitch: the
/// favourite, and calm ones. Every other kick may get any.
const kSteadyGallops = [
  Gallop.favourite,
  Gallop.light,
  Gallop.classic,
  Gallop.twoSteps,
  Gallop.still,
];

/// How hard the kicks of the styles without several are, 0 to 1. (The others
/// say it themselves.)
const _hardness = {
  'Raw uptempo': 0.9,
  'Rawstyle': 0.8,
  'Hard': 0.75,
  'Zaagphoric': 0.7,
  'Hardtekk': 0.7,
  'Frenchcore': 0.65,
  'Long zaag': 0.6,
  'High zaag': 0.6,
  'Euphoric hardstyle': 0.35,
  'Happy hardcore': 0.4,
  'Downtempo': 0.3,
  'Latin zaag': 0.4,
};

/// How often a gallop that is drawn is the favourite, how often it is thrown
/// again where a kick is no good, and among how many of the last kicks none
/// may come again.
const _favourite = 0.3, _throws = 6, _recent = 10;

/// How much more often than the others the second favourite is drawn.
const _second = 4.0;

// ---------------------------------------------------------------------------
// The dice

/// Dice of their own for each thing that is made: [seed], what it is for, and
/// what it is made from.
math.Random _dice(int seed, String what) {
  var h = 0x811c9dc5 ^ (seed & 0xffffffff);
  for (final c in what.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  h ^= h >> 15;
  h = (h * 0x2c1b3c6d) & 0xffffffff;
  return math.Random(h ^ (h >> 13));
}

bool _steady(KickBase base) => base.style == kIndustrialStyle;

/// The gallops that may be drawn for a kick of [beats] beats on [base].
List<Gallop> _gallops(KickBase base, double beats) => [
  for (final g in _steady(base) ? kSteadyGallops : Gallop.values)
    if (g != Gallop.own &&
        (g != Gallop.still || _steady(base)) &&
        g.beats <= math.max(1, beats))
      g,
];

/// What the user has saved is drawn twice as often, and three times at most.
double _liked(Iterable<bool> saved) =>
    1.0 + math.min(2, saved.where((x) => x).length);

/// One of [of], each as often as [weight] says.
T _draw<T>(math.Random r, List<T> of, double Function(T) weight) {
  final w = [for (final x in of) math.max(1e-6, weight(x))];
  var x = r.nextDouble() * w.fold(0, (a, b) => a + b);
  for (var i = 0; i < of.length; i++) {
    x -= w[i];
    if (x < 0) return of[i];
  }
  return of.last;
}

Gallop _drawGallop(
  math.Random r,
  KickBase base,
  double beats, {
  List<KickDesign> saved = const [],
  bool one = false,
  Gallop? not,
}) {
  final all = [
    for (final g in _gallops(base, one ? 1 : beats))
      if (g != not) g,
  ];
  if (all.contains(Gallop.favourite) && r.nextDouble() < _favourite) {
    return Gallop.favourite;
  }
  final others = [
    for (final g in all)
      if (g != Gallop.favourite) g,
  ];
  return _draw(
    r,
    others,
    (g) =>
        (g == Gallop.longShort ? _second : 1) *
        _liked([for (final s in saved) s.move.any((m) => m.gallop == g)]),
  );
}

/// [x], or where it starts, moved by up to [much] of [range].
double _shift(math.Random r, double x, (double, double) range, double much) {
  final (lo, hi) = range;
  return (x + (2 * r.nextDouble() - 1) * much * (hi - lo)).clamp(lo, hi);
}

/// Every number that may change, by up to [much] of its range.
KickDesign _shiftAll(
  math.Random r,
  KickDesign k,
  double much,
  Set<KickStay> stays,
) {
  final hit = !stays.contains(KickStay.hit);
  final low = !stays.contains(KickStay.low);
  final metal = !stays.contains(KickStay.metal);
  final gallops = !stays.contains(KickStay.gallops);
  // (Each of them takes its throws, also one that stays: what stays does not
  // change what becomes of the rest.)
  double at(double x, (double, double) range) => _shift(r, x, range, much);
  final hitDb = at(k.hitDb, MagicRange.hitDb);
  final hitMs = at(k.hitMs ?? KickRange.hitMs.$3, MagicRange.hitMs);
  final lowDb = at(k.lowDb, MagicRange.lowDb);
  final fall = at(k.fall, MagicRange.fall);
  final fallMs = at(k.fallMs, MagicRange.fallMs);
  final metalDb = at(k.metalDb, MagicRange.metalDb);
  final bright = at(k.bright, MagicRange.bright);
  final dirt = at(k.dirt, MagicRange.dirt);
  final depth = at(k.depth, MagicRange.depth);
  final ticks = at(k.ticks ?? 0.7, MagicRange.ticks);
  return k.copyWith(
    hitDb: hit ? hitDb : null,
    hitMs: hit ? hitMs : k.hitMs,
    lowDb: low ? lowDb : null,
    fall: low ? fall : null,
    fallMs: low ? fallMs : null,
    metalDb: metal ? metalDb : null,
    bright: metal ? bright : null,
    dirt: metal ? dirt : null,
    depth: gallops ? depth : null,
    ticks: gallops ? ticks : k.ticks,
  );
}

/// [k] as a kick of its own.
KickDesign _new(
  KickDesign k,
  int seed,
  String what, {
  Iterable<String> taken = const [],
  String? first,
  List<String> from = const [],
}) {
  final r = _dice(seed, 'name $what ${k.sound}');
  return k.copyWith(
    id: newKickId(random: r),
    rev: 1,
    name: newKickName(r, taken: taken, first: first),
    seed: seed,
    made: '',
    from: from,
  );
}

/// [k] at the level of its base, and mended where it is no good one.
KickDesign _solid(KickDesign k, KickAt at, [Set<KickStay> stays = const {}]) {
  final c = checkKick(k, at: at);
  return c.good
      ? k.copyWith(loud: c.loud)
      : repairKick(k, at: at, stays: stays);
}

/// [k] as it can be heard: at the level of its base, and mended where it is no
/// good one, but for the parts that stay.
KickDesign solidKick(
  KickDesign k, {
  KickAt at = kUsualAt,
  Set<KickStay> stays = const {},
}) => _solid(k, at, stays);

/// What makes two kicks the same one to the dice.
String _kind(KickDesign k) => '${k.base}|${k.move.map((m) => m.key).join('+')}';

// ---------------------------------------------------------------------------
// The wand

/// The wand on one part of [k], or with [beat] on the gallop of that beat
/// (from 0): only that changes. [k] itself where it is to stay, or where the
/// kick has nothing there that could change.
KickDesign touchKick(
  KickDesign k,
  KickPart part, {
  int? beat,
  required int seed,
  Set<KickStay> stays = const {},
}) {
  final r = _dice(seed, 'wand ${beat ?? part.name} ${k.sound}');
  if (beat != null) {
    if (stays.contains(KickStay.gallops) || !k.canGallop || beat < 0) return k;
    final beats = math.max(k.beats.ceil(), k.move.length);
    if (beat >= beats) return k;
    final move = [for (var i = 0; i < beats; i++) k.move[i % k.move.length]];
    // (One of a single beat: a longer one would begin in its middle.)
    final all = [
      for (final g in _gallops(k.base, 1))
        if (move[beat].gallop != g) g,
    ];
    move[beat] = BeatMove(all[r.nextInt(all.length)]);
    return k.copyWith(move: move, seed: seed);
  }
  final stay = switch (part) {
    KickPart.hit => KickStay.hit,
    KickPart.fall || KickPart.low => KickStay.low,
    KickPart.metal || KickPart.dirt => KickStay.metal,
    KickPart.length => KickStay.length,
  };
  if (stays.contains(stay) ||
      kickFitOf(k.base, driven: k.driven).dead.contains(part))
    return k;
  // 10 to 45 % of the range, to the side where there is room for it.
  double step(double x, (double, double) range) {
    final (lo, hi) = range;
    final by = (0.1 + 0.35 * r.nextDouble()) * (hi - lo);
    final up = r.nextBool() ? x + by <= hi : x - by < lo;
    return (up ? x + by : x - by).clamp(lo, hi);
  }

  return switch (part) {
    KickPart.hit => k.copyWith(
      hitDb: step(k.hitDb, MagicRange.hitDb),
      hitMs: step(k.hitMs ?? KickRange.hitMs.$3, MagicRange.hitMs),
      seed: seed,
    ),
    KickPart.fall => k.copyWith(
      fall: step(k.fall, MagicRange.fall),
      fallMs: step(k.fallMs, MagicRange.fallMs),
      seed: seed,
    ),
    KickPart.low => k.copyWith(
      lowDb: step(k.lowDb, MagicRange.lowDb),
      seed: seed,
    ),
    KickPart.metal => k.copyWith(
      metalDb: step(k.metalDb, MagicRange.metalDb),
      bright: step(k.bright, MagicRange.bright),
      seed: seed,
    ),
    KickPart.dirt => k.copyWith(
      dirt: step(k.dirt, MagicRange.dirt),
      seed: seed,
    ),
    KickPart.length => () {
      final now = kKickBeats.indexOf(k.beats);
      final near = [
        for (var i = 0; i < kKickBeats.length; i++)
          if (i != now && (i - now).abs() <= 2) kKickBeats[i],
      ];
      return k.copyWith(beats: near[r.nextInt(near.length)], seed: seed);
    }(),
  };
}

/// [touchKick], and what came out made a good one: what else has to give way
/// for that does (more low under more metal), as little as it takes. It
/// measures: not for the isolate that draws.
KickDesign touchGood(
  KickDesign k,
  KickPart part, {
  int? beat,
  required int seed,
  Set<KickStay> stays = const {},
  KickAt at = kUsualAt,
}) {
  final x = touchKick(k, part, beat: beat, seed: seed, stays: stays);
  return x.sound == k.sound ? k : _solid(x, at, stays);
}

// ---------------------------------------------------------------------------
// The wishes

/// The three beats and the one after them that a kick without a gallop gets.
final _usualMove = [
  for (var i = 0; i < 3; i++) BeatMove(Gallop.favourite),
  BeatMove(Gallop.twoSteps),
];

/// How far its metal comes back in single strokes, also where each gallop has
/// it its own way.
double _ticksOf(KickDesign k) =>
    k.ticks ?? (k.move.any((m) => m.gallop == Gallop.favourite) ? 0.9 : 0);

/// A wish, and what was done about it in one sentence for the user. [k] itself
/// where there is nothing to do.
({KickDesign kick, String says}) wishKick(
  KickDesign k,
  KickWish wish, {
  Set<KickStay> stays = const {},
}) {
  final dead = kickFitOf(k.base, driven: k.driven).dead;
  bool may(KickStay s, KickPart? p) => !stays.contains(s) && !dead.contains(p);
  final hit = may(KickStay.hit, KickPart.hit);
  final low = may(KickStay.low, KickPart.low);
  final fall = may(KickStay.low, KickPart.fall);
  final metal = may(KickStay.metal, KickPart.metal);
  final dirt = may(KickStay.metal, KickPart.dirt);
  final gallops = may(KickStay.gallops, null) && k.canGallop;
  final still = k.move.every((m) => m.isOwn);

  /// [x], or [k] itself with why not. [free]: whether any of it may change.
  ({KickDesign kick, String says}) made(
    KickDesign x,
    String says,
    String most, {
    required bool free,
  }) => x.sound != k.sound
      ? (kick: x, says: says)
      : (kick: k, says: free ? most : 'That part is staying as it is.');

  switch (wish) {
    case KickWish.better:
      var x = k;
      final did = <String>[];
      void fix(bool needed, KickDesign Function() how, String what) {
        if (!needed || did.length == 2) return;
        x = how();
        did.add(what);
      }

      fix(low && k.lowDb < 0.5, () => x.copyWith(lowDb: 1.2), 'more low');
      fix(fall && k.fall < 4, () => x.copyWith(fall: 6), 'a longer fall');
      fix(
        hit && k.hitDb < 1,
        () => x.copyWith(hitDb: 2, hitMs: k.hitMs ?? 38),
        'a harder hit',
      );
      fix(
        gallops && k.beats >= 2 && still,
        () => x.copyWith(move: _usualMove),
        'a gallop',
      );
      fix(
        gallops && !still && _ticksOf(k) < 0.4,
        () => x.copyWith(ticks: 0.7),
        'ticks in the metal',
      );
      fix(dirt && k.dirt < 0.4, () => x.copyWith(dirt: 0.5), 'more dirt');
      return did.isEmpty
          ? (kick: k, says: 'Nothing left to polish. Try the dice.')
          : (kick: x, says: 'Magic: ${did.join(' and ')}.');
    case KickWish.heavier:
      return made(
        k.copyWith(
          lowDb: low ? k.lowDb + 1.8 : null,
          fall: fall ? k.fall + 2 : null,
        ),
        'Magic: more low and a longer fall.',
        'That is as heavy as it gets.',
        free: low || fall,
      );
    case KickWish.rougher:
      return made(
        k.copyWith(
          dirt: dirt ? k.dirt + 0.25 : null,
          metalDb: metal ? k.metalDb + 1.5 : null,
        ),
        'Magic: more dirt and more metal.',
        'That is as rough as it gets.',
        free: dirt || metal,
      );
    case KickWish.darker:
      return made(
        k.copyWith(bright: metal ? k.bright - 0.45 : null),
        'Magic: darker metal.',
        'That is as dark as it gets.',
        free: metal,
      );
    case KickWish.brighter:
      return made(
        k.copyWith(bright: metal ? k.bright + 0.45 : null),
        'Magic: brighter metal.',
        'That is as bright as it gets.',
        free: metal,
      );
    case KickWish.calmer:
      return made(
        k.copyWith(
          metalDb: metal ? k.metalDb - 2 : null,
          dirt: dirt ? k.dirt - 0.2 : null,
          depth: gallops && !still ? k.depth * 0.75 : null,
        ),
        gallops && !still
            ? 'Magic: less metal and a softer gallop.'
            : 'Magic: less metal.',
        'That is as calm as it gets.',
        free: metal || dirt || gallops,
      );
    case KickWish.moreGallop:
      if (!k.canGallop) {
        return (
          kick: k,
          says:
              "Short kicks don't gallop, they need air. "
              'Pull the length to 1 beat or more.',
        );
      }
      return made(
        k.copyWith(
          move: gallops
              ? [
                  for (final m in k.move)
                    m.isOwn ? BeatMove(Gallop.favourite) : m,
                ]
              : null,
          depth: gallops ? k.depth + 0.3 : null,
        ),
        still ? 'Magic: now it gallops.' : 'Magic: a deeper gallop.',
        'It gallops as much as it can.',
        free: gallops,
      );
  }
}

/// What is said where nothing more comes of a wish.
String _mostOf(KickWish wish) => switch (wish) {
  KickWish.better => 'Nothing left to polish. Try the dice.',
  KickWish.heavier => 'That is as heavy as it gets.',
  KickWish.rougher => 'That is as rough as it gets.',
  KickWish.darker => 'That is as dark as it gets.',
  KickWish.brighter => 'That is as bright as it gets.',
  KickWish.calmer => 'That is as calm as it gets.',
  KickWish.moreGallop => 'It gallops as much as it can.',
};

/// What of [wish] became true from [k] to [x], in the words of the wishes.
List<String> _became(KickDesign k, KickDesign x, KickWish wish) {
  final low = x.lowDb - k.lowDb >= 0.5, fall = x.fall - k.fall >= 1;
  final hit = x.hitDb - k.hitDb >= 0.7;
  final dirt = x.dirt - k.dirt, metal = x.metalDb - k.metalDb;
  final bright = x.bright - k.bright, depth = x.depth - k.depth;
  final moves = !_sameMoves(k.move, x.move);
  return switch (wish) {
    KickWish.better => [
      if (low) 'more low',
      if (fall) 'a longer fall',
      if (hit) 'a harder hit',
      if (moves) 'a gallop',
      if (!moves && _ticksOf(x) - _ticksOf(k) >= 0.2) 'ticks in the metal',
      if (dirt >= 0.08) 'more dirt',
    ],
    KickWish.heavier => [
      if (low) 'more low',
      if (fall) 'a longer fall',
      if (!low && !fall && hit) 'a harder hit',
      if (!low && !fall && metal <= -0.8) 'less metal over the low',
    ],
    KickWish.rougher => [
      if (dirt >= 0.08) 'more dirt',
      if (metal >= 0.5) 'more metal',
    ],
    KickWish.darker => [if (bright <= -0.1) 'darker metal'],
    KickWish.brighter => [if (bright >= 0.1) 'brighter metal'],
    KickWish.calmer => [
      if (metal <= -0.5) 'less metal',
      if (dirt <= -0.08) 'less dirt',
      if (depth <= -0.08) 'a softer gallop',
    ],
    KickWish.moreGallop => [
      if (moves) 'now it gallops' else if (depth >= 0.08) 'a deeper gallop',
    ],
  };
}

bool _sameMoves(List<BeatMove> a, List<BeatMove> b) =>
    a.map((m) => m.key).join('+') == b.map((m) => m.key).join('+');

/// [wishKick], and what came out made a good one, as [touchGood] does. It says
/// what really became of it; where nobody would hear that, [k] stays as it is.
({KickDesign kick, String says}) wishGood(
  KickDesign k,
  KickWish wish, {
  Set<KickStay> stays = const {},
  KickAt at = kUsualAt,
}) {
  final x = wishKick(k, wish, stays: stays);
  late final was = k.copyWith(loud: checkKick(k, at: at).loud);
  ({KickDesign kick, String says})? good(KickDesign from) {
    if (from.sound == k.sound) return null;
    final y = _solid(from, at, stays), did = _became(k, y, wish);
    if (did.isEmpty || heardApart(was, y, at: at) < kHeard) return null;
    return (kick: y, says: 'Magic: ${did.take(2).join(' and ')}.');
  }

  final first = good(x.kick);
  if (first != null) return first;
  // (With all the low there is, less of the rest makes it heavier.)
  if (wish == KickWish.heavier && !stays.contains(KickStay.low)) {
    final dead = kickFitOf(k.base, driven: k.driven).dead;
    bool may(KickStay s, KickPart p) => !stays.contains(s) && !dead.contains(p);
    final next = good(
      k.copyWith(
        metalDb: may(KickStay.metal, KickPart.metal) ? k.metalDb - 2 : null,
        hitDb: may(KickStay.hit, KickPart.hit) ? k.hitDb + 1.5 : null,
      ),
    );
    if (next != null) return next;
  }
  return x.kick.sound == k.sound ? x : (kick: k, says: _mostOf(wish));
}

// ---------------------------------------------------------------------------
// The dice

/// One throw from [k].
KickDesign _throw(
  math.Random r,
  KickDesign k,
  double w,
  Set<KickStay> stays,
  List<KickDesign> saved,
) {
  bool free(KickStay s) => !stays.contains(s);
  final only = stays.length == KickStay.values.length - 1;
  // Its base: only where all of its sound may change. (Of another style now
  // and then in the middle, and always at the crazy end.)
  var base = k.base;
  final all = [KickStay.sound, KickStay.hit, KickStay.metal, KickStay.low];
  if (free(KickStay.sound) &&
      (only || all.every(free) && r.nextDouble() < 1.15 * w)) {
    final away = r.nextDouble() < (w - 0.35) * 3.2;
    final bases = [
      for (final b in baseKicks)
        if ((away || b.base.style == k.base.style) &&
            // (A gallop that stays has to be one that may be on it.)
            (free(KickStay.gallops) ||
                b.base.style == k.base.style ||
                !_steady(b.base) ||
                k.move.every((m) => kSteadyGallops.contains(m.gallop))))
          b,
    ];
    if (bases.isNotEmpty) {
      final b = _draw(
        r,
        bases,
        (b) => _liked([
          for (final s in saved)
            s.base.style == b.base.style && s.base.kick == b.base.kick,
        ]),
      );
      base = b.base.withTone(r.nextInt(b.tones));
    }
  }
  // Its length.
  var beats = k.beats;
  if (free(KickStay.length) && (only || r.nextDouble() < 0.7 * w)) {
    final all = [
      for (final b in kKickBeats)
        if (b != k.beats && (w < 0.5 ? b >= 2 && b <= 4 : b >= 0.5)) b,
    ];
    beats = all[r.nextInt(all.length)];
  }
  // Its gallops: one for all beats, another one in every fourth, or two in
  // turn.
  var move = k.move;
  final wrong =
      _steady(base) &&
      base.style != k.base.style &&
      !k.move.every((m) => kSteadyGallops.contains(m.gallop));
  if (free(KickStay.gallops) && (only || wrong || r.nextDouble() < 0.35 + w)) {
    Gallop g({bool one = false, Gallop? not}) =>
        _drawGallop(r, base, beats, saved: saved, one: one, not: not);
    final way = r.nextDouble();
    if (w > 0.75 && beats >= 2 && way < 0.4) {
      final a = g(one: true);
      move = [BeatMove(a), BeatMove(g(one: true, not: a))];
    } else if (w > 0.3 && beats >= 4 && way < 0.7) {
      final a = g(one: true);
      final last = BeatMove(g(one: true, not: a));
      move = [BeatMove(a), BeatMove(a), BeatMove(a), last];
    } else {
      move = [BeatMove(g())];
    }
  }
  return _shiftAll(
    r,
    k.copyWith(base: base, beats: beats, move: move),
    0.1 + 0.45 * w,
    stays,
  );
}

/// A new kick near [k] ([wild] 0) or far from it (1).
///
/// [recent]: the last ones thrown, none of which comes again; [saved]: the
/// user's own ones, whose kicks and gallops come more often.
/// null: everything is to stay.
KickDesign? throwDice(
  KickDesign k, {
  required int seed,
  double wild = 0.55,
  Set<KickStay> stays = const {},
  List<KickDesign> recent = const [],
  List<KickDesign> saved = const [],
  KickAt at = kUsualAt,
}) {
  if (stays.length == KickStay.values.length) return null;
  final w = wild.isFinite ? wild.clamp(0.0, 1.0) : 0.55;
  final r = _dice(seed, 'dice ${k.sound}');
  final seen = {
    _kind(k),
    for (final x in recent.skip(math.max(0, recent.length - _recent))) _kind(x),
  };
  final taken = [
    k.name,
    for (final x in recent) x.name,
    for (final x in saved) x.name,
  ];
  // (Where neither its base nor its gallops may change, only its numbers do.)
  final other =
      !stays.contains(KickStay.gallops) ||
      stays.intersection({
        KickStay.sound,
        KickStay.hit,
        KickStay.metal,
        KickStay.low,
      }).isEmpty;
  KickDesign? near;
  var least = double.infinity;
  for (var i = 0; i < _throws; i++) {
    var x = _throw(r, k, w, stays, saved);
    for (var n = 0; n < 24 && other && seen.contains(_kind(x)); n++) {
      x = _throw(r, k, w, stays, saved);
    }
    final c = checkKick(x, at: at);
    if (c.good) {
      return _new(x.copyWith(loud: c.loud), seed, 'dice', taken: taken);
    }
    if (c.miss < least) {
      least = c.miss;
      near = x;
    }
  }
  // None was a good one: the nearest, mended, or else the plain kick with the
  // favourite. (What is to stay may be what is wrong. Then it is.)
  var x = repairKick(near!, at: at, stays: stays);
  if (!checkKick(x, at: at).good) {
    bool free(KickStay s) => !stays.contains(s);
    final plain = _solid(
      x.copyWith(
        hitDb: free(KickStay.hit) ? 0 : null,
        lowDb: free(KickStay.low) ? 0 : null,
        fall: free(KickStay.low) ? 0 : null,
        metalDb: free(KickStay.metal) ? 0 : null,
        bright: free(KickStay.metal) ? 0 : null,
        dirt: free(KickStay.metal) ? 0 : null,
        depth: free(KickStay.gallops) ? 1 : null,
        ticks: free(KickStay.gallops) ? null : x.ticks,
        move: free(KickStay.gallops) ? [_usualMove.first] : null,
      ),
      at,
      stays,
    );
    if (checkKick(plain, at: at).miss < checkKick(x, at: at).miss) x = plain;
  }
  return _new(x, seed, 'dice', taken: taken);
}

// ---------------------------------------------------------------------------
// For a song

/// How well [b] suits [song], 0 to 1.
double _fit(KickBase b, SongFacts song) {
  if (flavorOfBase(b) case final f?) return flavorFit(f, song);
  final off = (styleVoice(b.style).bpm - song.kickBpm).abs();
  return 0.65 * math.max(0.15, 1 - off / 60);
}

double _hard(KickBase b) =>
    flavorOfBase(b)?.hardness ?? _hardness[b.style] ?? 0.5;

/// Four kicks that suit the song [song], for an edit in [style] (null: any).
/// They differ in their base or their gallops. [seen]: the bases of the four
/// before these, which come again only where there are no others.
List<KickCard> kicksForSong(
  SongFacts song, {
  String? style,
  required int seed,
  List<KickDesign> saved = const [],
  List<KickBase> seen = const [],
}) {
  final at = (
    bpm: song.kickBpm.isFinite ? song.kickBpm.clamp(80.0, 240.0) : kUsualAt.bpm,
    homeHz: song.homeHz.isFinite && song.homeHz > 0
        ? song.homeHz
        : kUsualAt.homeHz,
  );
  final r = _dice(seed, 'song ${style ?? ''}');
  double weight(BaseKick b) =>
      _fit(b.base, song) *
      _liked([
        for (final s in saved)
          s.base.style == b.base.style && s.base.kick == b.base.kick,
      ]);
  List<BaseKick> best(Iterable<BaseKick> l) =>
      l.toList()..sort((a, b) => weight(b).compareTo(weight(a)));
  final mine = [
    for (final b in baseKicks)
      if (b.base.style == style) b,
  ];
  final suits = best(mine.isEmpty ? baseKicks : mine);
  // (A style with one kick has no hardest ones.)
  final byHard = [...(suits.length > 2 ? suits : baseKicks)]
    ..sort((a, b) => _hard(b.base).compareTo(_hard(a.base)));
  final hard = best(byHard.take((byHard.length / 3).ceil()));
  final home = mine.isEmpty ? suits.first.base.style : style;
  final others = best(baseKicks.where((b) => b.base.style != home));

  final sung = song.vocals > 0.6;
  final bpm = song.kickBpm.round();
  final cards = <KickCard>[], kinds = <String>{}, names = <String>[];

  /// One of the first few of [from], better ones more often.
  KickBase one(List<BaseKick> from, int most) {
    final fresh = [
      for (final b in from)
        if (!seen.any((s) => s.style == b.base.style && s.kick == b.base.kick))
          b,
    ];
    final few = (fresh.isEmpty ? from : fresh).take(most).toList();
    final b = _draw(r, few, (b) => math.pow(weight(b), 3).toDouble());
    return b.base.withTone(r.nextInt(b.tones));
  }

  void card(
    String title,
    String Function(KickDesign) why,
    KickDesign Function() make,
  ) {
    KickDesign? got;
    for (var i = 0; i < 8; i++) {
      final x = make();
      if (kinds.contains(_kind(x)) && i < 7) continue;
      final c = checkKick(x, at: at);
      if (c.good) {
        got = x.copyWith(loud: c.loud);
        break;
      }
      // (Three tries, then the last one is mended.)
      if (i >= 2) {
        got = repairKick(x, at: at);
        break;
      }
    }
    final k = _new(
      got!,
      seed,
      title,
      taken: [...names, for (final s in saved) s.name],
    );
    kinds.add(_kind(k));
    names.add(k.name);
    cards.add((title: title, why: why(k), kick: k));
  }

  KickDesign from(KickBase base) => KickDesign(
    id: 'song',
    base: base,
    beats: 4,
    hitDb: 1.5,
    hitMs: 38,
    lowDb: song.bassClarity > 0.6 ? 0.6 : 1.2,
    fall: 4,
    // (As bright as the song, a little.)
    bright: (0.5 - song.brightness.clamp(0, 1)) * -0.4,
    dirt: 0.15 + 0.25 * song.energy.clamp(0, 1),
    move: _usualMove,
    ticks: 0.7,
  );

  card(
    'Fits best',
    (_) => sung
        ? 'There is a lot of singing, so its metal stays back.'
        : 'Made for about $bpm beats a minute, like your song.',
    () {
      final k = from(one(suits, 3));
      if (!sung) return k;
      final g = r.nextBool() ? Gallop.light : Gallop.classic;
      return k.copyWith(metalDb: -2, move: [BeatMove(g)]);
    },
  );
  card('Heavier', (_) => 'One of the hardest, with more low.', () {
    final k = from(one(hard, 3));
    // (It moves in a heavy way of its own.)
    final moves = _steady(k.base)
        ? const [
            [Gallop.classic],
            [Gallop.twoSteps, Gallop.classic],
          ]
        : const [
            [Gallop.longShort],
            [Gallop.wave],
            [Gallop.longShout],
            [Gallop.wave, Gallop.longShort],
          ];
    return _shiftAll(r, k, 0.06, const {}).copyWith(
      lowDb: 2.6,
      fall: 7,
      move: [for (final g in moves[r.nextInt(moves.length)]) BeatMove(g)],
    );
  });
  card(
    'More gallop',
    (k) => k.move.every((m) => m.gallop == Gallop.favourite)
        ? 'The rolling gallop on every beat.'
        : 'The rolling gallop, in turn with '
              '${k.move.last.gallop?.label ?? 'another one'}.',
    () {
      final base = one(suits, 4);
      const a = Gallop.favourite;
      final b = _drawGallop(r, base, 4, one: true, not: a);
      return from(base).copyWith(
        move: r.nextBool() ? [BeatMove(a)] : [BeatMove(a), BeatMove(b)],
        ticks: 0.9,
        depth: 1,
      );
    },
  );
  card(
    'The wild one',
    (k) => 'Something else: a kick from ${k.base.style}.',
    () {
      final k = from(one(others, 12));
      return _throw(r, k, 0.8, const {KickStay.sound, KickStay.length}, saved);
    },
  );
  return cards;
}

// ---------------------------------------------------------------------------
// Two to one

/// Four kicks between [a] and [b], each on the base of one of them. Empty
/// where the two are the same kick with the same gallops.
List<KickCard> mixKicks(
  KickDesign a,
  KickDesign b, {
  required int seed,
  KickAt at = kUsualAt,
}) {
  if (a.base == b.base && a.asMove == b.asMove) return const [];
  final r = _dice(seed, 'mix ${a.sound} ${b.sound}');
  final names = [a.name, b.name];

  /// [t]: how much of [b] is in it.
  KickDesign mix(double t, KickDesign parent) {
    final other = identical(parent, a) ? b : a;
    // (Between the two, with a little luck.)
    double at(double x, double y) =>
        x +
        (y - x) * (t + 0.4 * (r.nextDouble() - 0.5)).clamp(0.0, 1.0).toDouble();
    final few = math.min(t, 1 - t) < 0.3;
    final beats = parent.beats;
    // Their gallops, beat by beat: in turn, or one beat in four of the other.
    final n = math.max(
      1,
      few ? 4 : math.max(2, math.max(a.move.length, b.move.length)),
    );
    final move = [
      for (var i = 0; i < n; i++)
        () {
          final from = few ? i % 4 == 3 : i.isOdd;
          final m = (from ? other : parent).move;
          final x = m[i % m.length];
          // (What may not be on a kick does not get there by mixing.)
          return _steady(parent.base) &&
                  !_steady(other.base) &&
                  from &&
                  !kSteadyGallops.contains(x.gallop)
              ? BeatMove(Gallop.classic)
              : x;
        }(),
    ];
    const start = 0.7;
    return parent.copyWith(
      beats: beats,
      hitDb: at(a.hitDb, b.hitDb),
      hitMs: a.hitMs == null && b.hitMs == null
          ? null
          : at(a.hitMs ?? KickRange.hitMs.$3, b.hitMs ?? KickRange.hitMs.$3),
      lowDb: at(a.lowDb, b.lowDb),
      fall: at(a.fall, b.fall),
      fallMs: at(a.fallMs, b.fallMs),
      metalDb: at(a.metalDb, b.metalDb),
      bright: at(a.bright, b.bright),
      dirt: at(a.dirt, b.dirt),
      depth: at(a.depth, b.depth),
      ticks: a.ticks == null && b.ticks == null
          ? null
          : at(a.ticks ?? start, b.ticks ?? start),
      move: move,
    );
  }

  KickDesign done(KickDesign k, String what) {
    // (Its base stays: it is of one of the two.)
    final x = _new(
      _solid(k, at, const {KickStay.sound}),
      seed,
      what,
      taken: names,
      from: [a.id, b.id],
    );
    names.add(x.name);
    return x;
  }

  final either = r.nextBool() ? a : b;
  final odd = identical(either, a) ? b : a;
  final bit = done(mix(0.5, either), 'both');
  KickDesign oddOne() {
    final from = mix(0.5, odd);
    for (var i = 0; ; i++) {
      final x = _throw(r, from, 0.8, const {KickStay.sound}, const []);
      if (i == 4 || checkKick(x, at: at).good) return x;
    }
  }

  return [
    (
      title: 'More like ${a.name}',
      why: 'With a pinch of ${b.name}.',
      kick: done(mix(0.15, a), 'a'),
    ),
    (
      title: 'More like ${b.name}',
      why: 'With a pinch of ${a.name}.',
      kick: done(mix(0.85, b), 'b'),
    ),
    (title: 'A bit of both', why: 'Right in the middle.', kick: bit),
    (
      title: 'The odd one out',
      why: 'Like both, and then not.',
      kick: done(oddOne(), 'odd'),
    ),
  ];
}

// ---------------------------------------------------------------------------
// A collection from one

/// What each place gets beside its main kick: the length and the gallops, on a
/// kick whose metal is to stand other ones, and the rhythm.
const _jobs =
    <KickJob, ({double beats, List<Gallop> move, List<Gallop> steady})>{
      KickJob.answer: (
        beats: 2,
        move: [Gallop.twoSteps, Gallop.classic],
        steady: [Gallop.twoSteps, Gallop.classic],
      ),
      KickJob.long: (
        beats: 8,
        move: [
          Gallop.favourite,
          Gallop.favourite,
          Gallop.favourite,
          Gallop.skip,
        ],
        steady: [
          Gallop.favourite,
          Gallop.favourite,
          Gallop.favourite,
          Gallop.twoSteps,
        ],
      ),
      KickJob.quick: (beats: 0.5, move: [Gallop.own], steady: [Gallop.own]),
      KickJob.fill: (beats: 0.25, move: [Gallop.own], steady: [Gallop.own]),
      KickJob.last: (
        beats: 4,
        move: [Gallop.longShout, Gallop.climb],
        steady: [Gallop.light, Gallop.classic],
      ),
    };

/// A kick for each empty place of [c] but the first and the two extra ones,
/// made from [main], and [c] with them in it. (Nothing is saved: put the kicks
/// into the library, then the collection.)
///
/// All of them are the base of [main], so they are one voice on one note, each
/// at the level of it. A fill whose base is too thin for quarters of a beat
/// is half a beat long ([KickDesign.beats]): it is for rows of thirds.
({KickCollection collection, List<KickDesign> made}) makeTheRest(
  KickCollection c,
  KickDesign main, {
  required int seed,
  KickAt at = kUsualAt,
  Iterable<String> taken = const [],
}) {
  final made = <KickDesign>[], names = [main.name, ...taken];
  final fit = kickFitOf(main.base, driven: main.driven);
  for (final MapEntry(key: job, value: what) in _jobs.entries) {
    if (c[job] != null) continue;
    final r = _dice(seed, 'rest ${job.name} ${main.sound}');
    final thin = job == KickJob.fill && (fit.weakRow || fit.thirdsOnly);
    KickDesign of(double much) =>
        _shiftAll(r, main, much, const {KickStay.gallops}).copyWith(
          beats: thin ? 0.5 : what.beats,
          rhythmId: job == KickJob.fill && !thin
              ? KickRhythm.ttt.id
              : KickRhythm.straight.id,
          move: [
            for (final g in _steady(main.base) ? what.steady : what.move)
              BeatMove(g),
          ],
          depth: math.max(main.depth, 0.7),
        );
    final k = _new(
      _solid(of(0.2), at, const {KickStay.sound}),
      seed,
      job.name,
      taken: names,
      first: main.name,
    );
    names.add(k.name);
    made.add(k);
    c = c.put(job.index, k.id);
  }
  return (collection: c, made: made);
}
