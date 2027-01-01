// How a kick of the user's is struck: its base by the engine that has always
// made it, then what is changed about it (zaag_move.dart). Everything that
// plays one comes here, so that all of them play the same.
//
// (No Flutter in here: the tools run it too.)

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';
import 'zaag_design.dart';
import 'zaag_flavor.dart';
import 'zaag_kick_krach.dart';
import 'zaag_kick_fresh.dart' show isFreshBank;
import 'zaag_kick_v3.dart';
import 'zaag_move.dart';
import 'zaag_move_fit.dart';
import 'zaag_style_voice.dart';

/// A kick of the app that a kick can start from, as the app lists it.
class BaseKick {
  /// Its first tone.
  final KickBase base;
  final String label, help;

  /// How many tones it has.
  final int tones;
  const BaseKick(this.base, this.label, this.help, this.tones);
}

/// Names that are clear beside each other in the one list of all kicks, where
/// two styles call theirs the same. (Only shown; the flavors keep theirs.)
const _clearLabels = {'hardstyle_half_beat_buzz': 'Half-beat buzz'};

/// All of them: the kicks of the styles that have several, then the one of
/// every other style. (Not the hits that only open a break or lead into a
/// drop.)
final List<BaseKick> baseKicks = List.unmodifiable([
  for (final own in ownKicks.values)
    for (final f in own.flavors)
      BaseKick(
        KickBase(own.voice, f.id),
        _clearLabels[f.id] ?? f.label,
        f.help,
        math.max(1, f.variations),
      ),
  for (final v in styleVoices)
    // (The one Frenchcore had before is still one to start from.)
    if (!ownKicks.containsKey(v.name) || v.name == kFrenchStyle)
      BaseKick(
        KickBase.style(v.name),
        v.name == kFrenchStyle ? '${v.name} classic' : v.name,
        'The kick of ${v.name}.',
        3,
      ),
]);

/// The one [base] is a tone of; null: there is none (any more).
BaseKick? baseKickOf(KickBase base) {
  for (final b in baseKicks) {
    if (b.base.style == base.style && b.base.kick == base.kick) return b;
  }
  return null;
}

/// The base that is bank [b] of the app; null for one that nothing can start
/// from (a growl, a kick that only opens a break).
KickBase? baseOfBank(SynthBank b) {
  final base = KickBase(
    b.voice.name,
    b.flavor?.id ?? kStyleKick,
    b.flavor == null && isFreshBank(b.voice.name, b.local)
        ? b.local
        : b.local % math.max(1, b.flavor?.variations ?? 3),
  );
  return baseKickOf(base) == null ? null : base;
}

/// The flavor [base] is of; null: the one kick of a style.
KickFlavor? flavorOfBase(KickBase base) =>
    ownKicks[base.style]?.flavor(base.kick);

/// The lowest note of its home octave, for the bases without a flavor, Hz.
const _lowest = 36.7;

/// The low note [base] plays where the song's is [homeHz], Hz.
double baseNoteHz(KickBase base, double homeHz) =>
    flavorOfBase(base)?.noteHz(homeHz) ?? foldHome(homeHz, lowest: _lowest);

/// The kick [base] itself: the samples its bank gives for the same strike, at
/// the level it has in the app ([KickFlavor.gainDb] is in). Its tone is that
/// of [base], whatever [BeatStrike.variation] says. A base there is not is
/// struck as the first of [baseKicks].
Float32List strikeBase(KickBase base, BeatStrike s) {
  s.check();
  if (baseKickOf(base) == null) base = baseKicks.first.base;
  if (flavorOfBase(base) case final f?) {
    final x = f.strike(
      BeatStrike(
        homeHz: s.homeHz,
        interval: s.interval,
        beat: s.beat,
        sec: s.sec,
        sr: s.sr,
        take: s.take,
        stepUp: s.stepUp,
        variation: base.tone % math.max(1, f.variations),
        cut: s.cut,
        held: s.held,
        bend: s.bend,
        calm: s.calm,
        driven: s.driven,
      ),
    );
    return _gained(x, f.gainDb);
  }
  final hz = baseNoteHz(base, s.homeHz) * math.pow(2, s.interval / 12);
  final rev = kMainKickEngine.forStyle(base.style).rev;
  if (s.held) {
    final x = holdV3(
      base.style,
      hz: hz,
      beat: s.beat,
      frames: s.frames,
      sr: s.sr,
      rev: rev,
      bank: base.tone,
    );
    if (x != null) return _long(x, s.frames);
  }
  return _long(
    strikeV3(
      base.style,
      hz: hz,
      beat: s.beat,
      sr: s.sr,
      bank: base.tone,
      rev: rev,
      finish: KickFinish.studio,
      take: s.take,
      stepUp: s.stepUp,
    ),
    s.frames,
  );
}

/// [x], [db] louder.
Float32List _gained(Float32List x, double db) {
  if (db == 0) return x;
  final g = math.pow(10, db / 20).toDouble();
  for (var i = 0; i < x.length; i++) {
    x[i] *= g;
  }
  return x;
}

/// [x] with just [frames] frames: cut with a short fade, or silent after its
/// end.
Float32List _long(Float32List x, int frames) {
  if (x.length == 2 * frames) return x;
  final n = math.min(x.length ~/ 2, frames);
  final out = Float32List(2 * frames)..setRange(0, 2 * n, x);
  final fade = x.length > 2 * frames ? math.min(n, 88) : 0;
  for (var i = 0; i < fade; i++) {
    out[2 * (n - 1 - i)] *= i / fade;
    out[2 * (n - 1 - i) + 1] *= i / fade;
  }
  return out;
}

/// The kicks whose own way one of the gallops is, by the flavor and its tones:
/// they play it as they always do.
const _ownGallops = <Gallop, (String, Set<int>)>{
  Gallop.favourite: ('krach_dark', {0, 1, 2}),
  Gallop.light: ('krach_wall', {1}),
  Gallop.classic: ('krach_wall', {2}),
  Gallop.wave: ('krach_tone', {0}),
  Gallop.climb: ('krach_roll', {1}),
  Gallop.longShout: ('krach_bark', {0}),
  Gallop.shortShout: ('krach_bark', {1}),
  Gallop.thirds: ('krach_triplet', {0}),
  Gallop.twoSteps: ('krach_triplet', {2}),
};

/// The gallops of [design] as the recipe of its base takes them, for the first
/// [beats] beats; null: it only has its own.
KrachGallop? _gallopOf(
  KickDesign design,
  int beats,
  KickFit fit, {
  required bool driven,
}) {
  final base = design.base, depth = design.depth;
  final ways = <String, List<(double, double)>>{};
  final evening = [for (final v in fit.evening) v * fit.evens];
  // What its metal does by itself under a gallop is taken out.
  double even(double x) {
    if (fit.evens == 0) return 0;
    final p = (x * kMoveSteps - 0.5) % kMoveSteps, j = p.floor(), w = p - j;
    return evening[j] * (1 - w) + evening[(j + 1) % kMoveSteps] * w;
  }

  List<(double, double)> way(BeatMove move, int at) {
    final still = move.gallop == Gallop.still;
    final from = still
        ? [for (var i = 0; i <= kMoveSteps; i++) (i / kMoveSteps, -fit.stands)]
        : beatWay(move, at);
    return [
      for (final (x, db) in from)
        (x * 375, (still ? db : givenAt(db, depth, fit.floor)) + even(x)),
    ];
  }

  KrachGiving? of(int k) {
    final (:move, :at) = design.moveAt(k);
    if (move.isOwn) return null;
    final half = halfOf(design, k);
    if (_ownGallops[move.gallop] case (
      final kick,
      final tones,
    ) when !driven && kick == base.kick && tones.contains(base.tone)) {
      return KrachGiving.own(depth: depth, half: half);
    }
    return KrachGiving(ways['${move.key}:$at'] ??= way(move, at), half: half);
  }

  final all = [for (var k = 0; k < beats; k++) of(k)];
  return all.every((b) => b == null) ? null : KrachGallop(all);
}

/// [s] with the metal as [design] was made with it ([KickDesign.calm]).
BeatStrike _asMade(KickDesign design, BeatStrike s) => !design.calm && s.calm
    ? s.asItWas
    : !design.driven && s.driven
    ? s.electric
    : s;

/// The base of [design] with only that changed about it which has to be in the
/// strike itself: its gallop where [movesInRecipe], for a held strike. What
/// [shapeKick] is given. [fit]: what the base needs (null: [kickFitOf]).
Float32List strikeRaw(KickDesign design, BeatStrike s, {KickFit? fit}) {
  s = _asMade(design, s);
  final base = design.base;
  if (s.held && movesInRecipe(base)) {
    final chain = s.calm && s.driven ? krachChain(base.kick, base.tone) : null;
    final recipe = krachRecipe(base.kick, base.tone);
    final gallop = _gallopOf(
      design,
      (s.sec / s.beat).ceil() + 1,
      fit ?? kickFitOf(base, driven: chain != null),
      driven: chain != null,
    );
    if (chain != null && gallop != null) {
      return _gained(
        strikeChain(s, chain.kick, follows: chain.follows, gallop: gallop),
        flavorOfBase(base)?.gainDb ?? 0,
      );
    }
    if (recipe != null && gallop != null) {
      return _gained(
        strikeKrach(s, recipe.kick, follows: recipe.follows, gallop: gallop),
        flavorOfBase(base)?.gainDb ?? 0,
      );
    }
  }
  return strikeBase(base, s);
}

/// The last few strikes: while a kick is pulled at, most of what changes is
/// only laid over the same one.
final _raws = <String, Float32List>{};
const _keepsRaws = 6;

Float32List _rawOf(KickDesign design, BeatStrike s) {
  final moved = s.held && movesInRecipe(design.base)
      ? '${design.move.map((m) => m.key).join('+')}~${design.depth}'
      : '';
  final key =
      '${design.calm && s.calm}|${design.driven && s.driven}|${design.base}|$moved|${s.homeHz}|${s.interval}|${s.beat}|${s.frames}|'
      '${s.sr}|${s.take}|${s.stepUp}|${s.cut.name}|${s.held}|${s.bend.name}';
  final x = _raws.remove(key) ?? strikeRaw(design, s);
  if (_raws.length >= _keepsRaws) _raws.remove(_raws.keys.first);
  return _raws[key] = x;
}

/// Strikes [design]. It keeps to what [StrikeFn] promises, but for its peak,
/// which is that of its base at the level it has in the app.
///
/// [BeatStrike.held] gives its long form with its gallops, for as long as
/// [BeatStrike.sec] says; how long a kick of it is ([KickDesign.beats]) is up
/// to whoever plays it. Any other strike gives its short form without them.
/// [BeatStrike.variation] says nothing here: the tone is that of its base.
///
/// It is [shapeKick] of [strikeRaw]. Whoever has to do something in between
/// (join two strikes to one that sings) calls the two of them.
Float32List strikeDesign(KickDesign design, BeatStrike s) {
  if (design.isNeutral) return strikeBase(design.base, _asMade(design, s));
  // (Checked before the time ahead makes them good ones.)
  s.check();
  final raw = _rawOf(
    design,
    BeatStrike(
      homeHz: s.homeHz,
      interval: s.interval,
      beat: s.beat,
      sec: s.sec + kShapeAhead,
      sr: s.sr,
      take: s.take,
      stepUp: s.stepUp,
      cut: s.cut,
      held: s.held,
      bend: s.bend,
      calm: s.calm,
      driven: s.driven,
    ),
  );
  final out = shapeKick(
    raw,
    design,
    beat: s.beat,
    hz: baseNoteHz(design.base, s.homeHz) * math.pow(2, s.interval / 12),
    frames: s.frames,
    sr: s.sr,
    held: s.held,
  );
  return identical(out, raw) ? Float32List.fromList(raw) : out;
}
