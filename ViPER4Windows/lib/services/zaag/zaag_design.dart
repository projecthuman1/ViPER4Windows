// The user's own kicks: what one is (a kick of the app and what is changed
// about it), a collection of them, and everything that is kept of both. Plain
// values that are read from and written as JSON; nothing here makes a sound
// (see zaag_design_kick.dart) or a file (see zaag_design_store.dart).
//
// What a newer version of the app wrote and this one does not know is kept and
// written again, at every level.

import 'dart:convert';
import 'dart:math' as math;

/// The version of what is written here.
const kDesignVersion = 1;

/// Steps of a drawn gallop per beat, and the dB at which the metal is gone.
const kMoveSteps = 24, kMoveGone = 24;

/// The lengths a kick can have, in kick beats.
const kKickBeats = [0.25, 0.5, 1.0, 2.0, 3.0, 4.0, 6.0, 8.0];

/// The places of a collection.
const kPlaces = 8;

/// The most kicks and collections that are kept.
const kMostKicks = 500, kMostCollections = 100;

/// The most signs of a name, and for how many days a deleted kick can be
/// brought back.
const kNameLength = 24, kGoneDays = 30;

/// [KickBase.kick] of a style that has one kick only.
const kStyleKick = 'style';

/// How far each number of a kick can go: least, most, and where it changes
/// nothing (for a time: where it starts).
abstract final class KickRange {
  static const hitDb = (-6.0, 6.0, 0.0), hitMs = (10.0, 80.0, 30.0);
  static const lowDb = (-2.0, 4.0, 0.0);
  static const fall = (0.0, 14.0, 0.0), fallMs = (20.0, 120.0, 60.0);
  static const metalDb = (-12.0, 6.0, 0.0), bright = (-1.0, 1.0, 0.0);
  static const dirt = (0.0, 1.0, 0.0);
  static const depth = (0.0, 1.0, 1.0), ticks = (0.0, 1.0, 0.0);
  static const loud = (-24.0, 24.0, 0.0);
}

/// [v] inside of [range], to three places (so that it is the same again after
/// it was saved); no number: where it starts.
double _in((double, double, double) range, Object? v) {
  final (lo, hi, start) = range;
  if (v is! num || !v.isFinite) return start;
  final x = (v.clamp(lo, hi) * 1000).round() / 1000;
  return x == 0 ? 0 : x; // (no -0)
}

/// Whole numbers without a point.
num _num(double x) => x == x.roundToDouble() ? x.round() : x;

int _int(Object? v, int or) => v is num && v.isFinite ? v.toInt() : or;

String _text(Object? v) => v is String ? v : '';

Map<String, Object?> _map(Object? v) => {
  if (v is Map)
    for (final MapEntry(:key, :value) in v.entries)
      if (key is String) key: value,
};

/// What of [j] is none of [known].
Map<String, Object?> _rest(Map<String, Object?> j, Set<String> known) => {
  for (final MapEntry(:key, :value) in j.entries)
    if (!known.contains(key)) key: value,
};

// ---------------------------------------------------------------------------
// Names and ids

final _id = RegExp(r'^[a-z0-9_]{1,40}$');

/// Whether [id] can be the id of a kick or a collection.
bool isDesignId(Object? id) => id is String && _id.hasMatch(id);

String _newId(String kind, math.Random? random, bool Function(String)? taken) {
  final r = random ?? math.Random();
  while (true) {
    final n = r.nextInt(1 << 16) * (1 << 16) + r.nextInt(1 << 16);
    final id = '${kind}_${n.toRadixString(16).padLeft(8, '0')}';
    if (taken == null || !taken(id)) return id;
  }
}

/// A new id for a kick, for a collection. [taken]: the ones there are. The
/// same [random] gives the same one.
String newKickId({math.Random? random, bool Function(String id)? taken}) =>
    _newId('k', random, taken);
String newCollectionId({
  math.Random? random,
  bool Function(String id)? taken,
}) => _newId('c', random, taken);

/// One version of a kick or a collection: 'k_7f3a@2'. What an edit goes by
/// ([DesignUse]), and what caches of its sound may go by. (Not those of a kick
/// that is being worked on: its steps all have the same one. They go by
/// [KickDesign.sound].)
String designRef(String id, int rev) => '$id@$rev';

/// The two parts of a [designRef]; null for anything else.
({String id, int rev})? splitRef(Object? ref) {
  if (ref is! String) return null;
  final at = ref.indexOf('@');
  if (at < 0) return null;
  final id = ref.substring(0, at), rev = int.tryParse(ref.substring(at + 1));
  return isDesignId(id) && rev != null && rev > 0 ? (id: id, rev: rev) : null;
}

const _own = 'own:';

/// The name a version of a kick or a collection has as a style and in the
/// names of its banks: 'own:k_7f3a@2'. Never shown to the user.
String ownStyleName(String ref) => '$_own$ref';

/// The [designRef] in the style name [style]; null: a style of the app.
String? refOfStyle(Object? style) =>
    style is String &&
        style.startsWith(_own) &&
        splitRef(style.substring(_own.length)) != null
    ? style.substring(_own.length)
    : null;

/// [name] as it can be kept: at most [kNameLength] signs on one line, without
/// the two signs the names of banks are split at. Empty where nothing is left.
String cleanKickName(String name) {
  final s = name
      .replaceAll(RegExp(r'[·/\x00-\x1f\x7f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return String.fromCharCodes(s.runes.take(kNameLength)).trim();
}

String _nameOr(Object? name, String or) {
  final s = cleanKickName(_text(name));
  return s.isEmpty ? or : s;
}

/// The day [t] as it is saved: 2026-12-28.
String dayOf(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-'
    '${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

// ---------------------------------------------------------------------------
// The parts of a kick

/// The six things about a kick that can be pulled.
enum KickPart { hit, fall, low, metal, dirt, length }

/// What can be told to stay as it is when a kick is changed by magic.
enum KickStay {
  sound('Sound'),
  hit('Hit'),
  metal('Metal'),
  low('Low'),
  gallops('Gallops'),
  length('Length');

  final String label;
  const KickStay(this.label);
}

/// The kick of the app a kick starts from.
class KickBase {
  /// The style it is of (its name as a voice), which of its kicks (a flavor's
  /// id, or [kStyleKick]), and which tone of that, from 0.
  final String style, kick;
  final int tone;
  const KickBase(this.style, this.kick, [this.tone = 0]);
  const KickBase.style(this.style, [this.tone = 0]) : kick = kStyleKick;

  /// Whether it is the one kick of a style without several.
  bool get ofStyle => kick == kStyleKick;

  KickBase withTone(int tone) => KickBase(style, kick, tone);

  Map<String, Object?> toJson() => {'style': style, 'kick': kick, 'tone': tone};

  static KickBase? fromJson(Object? j) {
    final m = _map(j);
    final style = _text(m['style']), kick = _text(m['kick']);
    if (style.isEmpty || kick.isEmpty) return null;
    return KickBase(style, kick, _int(m['tone'], 0).clamp(0, 99));
  }

  @override
  bool operator ==(Object other) =>
      other is KickBase &&
      other.style == style &&
      other.kick == kick &&
      other.tone == tone;
  @override
  int get hashCode => Object.hash(style, kick, tone);

  @override
  String toString() => '$style/$kick/$tone';
}

/// The gallops there are to pick, in the order of their tiles. The ids are
/// saved and never change. (How each one moves: see gallopSteps.)
enum Gallop {
  own('own', 'Its own'),
  still('still', 'Still'),
  favourite('fav', 'Rolling'),
  light('light', 'Light'),
  classic('classic', 'Classic'),
  wave('wave', 'Deep wave'),
  climb('climb', 'Slow climb'),
  longShout('long', 'Long shout'),
  shortShout('short', 'Short shout'),
  thirds('thirds', 'Thirds'),
  twoSteps('two', 'Two steps'),
  quick('quick', 'Quick ticks'),
  back('back', 'Backwards'),
  breath('breath', 'One breath', beats: 2),
  skip('skip', 'Late and skip', beats: 2),
  walk('walk', 'Walking gap', beats: 4),
  horse('horse', 'Horse'),
  longShort('lss', 'Long, short, short'),
  shortLong('ssl', 'Short, short, long');

  final String id, label;

  /// Over how many beats it goes until it starts again.
  final int beats;
  const Gallop(this.id, this.label, {this.beats = 1});

  /// The one saved as [id]; null: one this version does not know.
  static Gallop? named(Object? id) {
    for (final g in values) {
      if (g.id == id) return g;
    }
    return null;
  }
}

/// How the metal of a kick moves in one of its beats: one of the gallops, or
/// one that is drawn.
class BeatMove {
  /// The saved id of the gallop. One this version does not know stays what it
  /// is and plays as [Gallop.still] (see [gallop]).
  final String id;

  /// A drawn one: by how many dB the metal gives way in each of the
  /// [kMoveSteps] steps, 0 to [kMoveGone]; null: the gallop [id].
  final List<int>? steps;
  final Map<String, Object?> extra;

  const BeatMove._(this.id, this.steps, this.extra);

  BeatMove(Gallop gallop) : this._(gallop.id, null, const {});

  /// The kick's own movement, untouched.
  static const own = BeatMove._('own', null, {});

  /// A drawn one. (More or fewer steps are read as a whole beat too.)
  factory BeatMove.drawn(List<num> steps) => BeatMove._('', _steps(steps), {});

  static List<int> _steps(List<num> s) => List.unmodifiable([
    for (var i = 0; i < kMoveSteps; i++)
      switch (s.isEmpty ? 0 : s[i * s.length ~/ kMoveSteps]) {
        final v when v.isFinite => v.round().clamp(0, kMoveGone),
        _ => 0,
      },
  ]);

  bool get isDrawn => steps != null;

  /// The gallop that plays; null: a drawn one.
  Gallop? get gallop => isDrawn ? null : Gallop.named(id) ?? Gallop.still;

  /// Whether nothing is laid over the kick.
  bool get isOwn => gallop == Gallop.own;

  /// Over how many beats it goes until it starts again.
  int get beats => gallop?.beats ?? 1;

  /// What it sounds like, for the names of caches.
  String get key => isDrawn ? 'p${steps!.join(',')}' : gallop!.id;

  Map<String, Object?> toJson() => {
    if (isDrawn) 'p': steps else 'g': id,
    ...extra,
  };

  /// [own] for anything unreadable.
  factory BeatMove.fromJson(Object? j) {
    final m = _map(j);
    final g = _text(m['g']), p = m['p'];
    final drawn = p is List && p.isNotEmpty && p.every((v) => v is num);
    return BeatMove._(
      drawn
          ? ''
          : g.isEmpty
          ? own.id
          : g,
      drawn ? _steps(p.cast<num>()) : null,
      _rest(m, {if (drawn) 'p' else 'g'}),
    );
  }

  /// (The same movement: what else is kept with it does not count.)
  @override
  bool operator ==(Object other) =>
      other is BeatMove && other.id == id && other.key == key;
  @override
  int get hashCode => Object.hash(id, key);
}

/// A movement laid over a single kick of an edit, whatever kick it is.
class HitMove {
  /// One entry per beat, from the hit on; it goes round when the kick is
  /// longer. Never empty.
  final List<BeatMove> beats;

  /// How much of it (0 to 1), and how far the metal comes back in single
  /// strokes (0 to 1; null: as the gallop has it).
  final double depth;
  final double? ticks;

  /// What brings a kick of the app that plays in the place of others (a long
  /// one made for the gallop, a hit of a row) to the low and the level of
  /// those: dB on its low, and on all of it (see [KickDesign.lowDb] and
  /// [KickDesign.loud]). Never on a kick of the user's.
  final double lowDb, loud;

  HitMove(
    List<BeatMove> beats, {
    double depth = 1,
    double? ticks,
    double lowDb = 0,
    double loud = 0,
  }) : beats = List.unmodifiable(beats.isEmpty ? const [BeatMove.own] : beats),
       depth = _in(KickRange.depth, depth),
       ticks = ticks == null ? null : _in(KickRange.ticks, ticks),
       lowDb = _in(KickRange.lowDb, lowDb),
       loud = _in(KickRange.loud, loud);

  /// Whether it has a gallop, and not only [lifts].
  bool get gallops => ticks != null || beats.any((b) => !b.isOwn);

  /// Whether it is more than a movement: heard on a short kick too.
  bool get lifts => lowDb != 0 || loud != 0;

  /// Whether it changes nothing. (Such a one is never put on a kick: null is.)
  bool get isNothing => !lifts && !gallops;

  /// The same movement at another level.
  HitMove lifted(double lowDb, double loud) =>
      HitMove(beats, depth: depth, ticks: ticks, lowDb: lowDb, loud: loud);

  /// What it sounds like, for the names of caches.
  String get key =>
      '${beats.map((b) => b.key).join('+')}~$depth~${ticks ?? ''}'
      '${lifts ? '~$lowDb,$loud' : ''}';

  /// {"g":"fav","depth":1,"ticks":0.8}, or with "move" for several beats.
  Map<String, Object?> toJson() => {
    if (beats.length == 1)
      ...beats.first.toJson()
    else
      'move': [for (final b in beats) b.toJson()],
    if (depth != 1) 'depth': _num(depth),
    if (ticks case final t?) 'ticks': _num(t),
    if (lowDb != 0) 'low': _num(lowDb),
    if (loud != 0) 'loud': _num(loud),
  };

  /// null for anything unreadable, and for one that changes nothing.
  static HitMove? fromJson(Object? j) {
    if (j is! Map) return null;
    final m = _map(j), l = m['move'];
    final one = {...m}
      ..remove('depth')
      ..remove('ticks')
      ..remove('low')
      ..remove('loud');
    final x = HitMove(
      l is List
          ? [for (final b in l) BeatMove.fromJson(b)]
          : [BeatMove.fromJson(one)],
      depth: _in(KickRange.depth, m['depth']),
      ticks: m['ticks'] is num ? _in(KickRange.ticks, m['ticks']) : null,
      lowDb: _in(KickRange.lowDb, m['low']),
      loud: _in(KickRange.loud, m['loud']),
    );
    return x.isNothing ? null : x;
  }

  @override
  bool operator ==(Object other) => other is HitMove && other.key == key;
  @override
  int get hashCode => key.hashCode;
}

/// The rhythm a single kick has when it is used alone.
enum KickRhythm {
  straight('straight', 'Straight'),
  longOne('long_one', 'Long, then one'),
  taa('taa', 'Taa ta-ta'),
  speedUp('speed_up', 'Speeding up'),
  ttt('ttt', 'Stutter roll');

  final String id, label;
  const KickRhythm(this.id, this.label);

  static KickRhythm? named(Object? id) {
    for (final r in values) {
      if (r.id == id) return r;
    }
    return null;
  }
}

/// The jobs of the places of a collection, in their order.
enum KickJob {
  main('Main'),
  answer('Answer'),
  long('Long one'),
  quick('Quick one'),
  fill('Fill'),
  last('Last hit'),
  extra('Extra'),
  extra2('Extra');

  final String label;
  const KickJob(this.label);
}

const _keep = Object();

/// A kick the user made. Every number is inside of its [KickRange] and every
/// length one of [kKickBeats], whatever it was made from.
class KickDesign {
  final String id;

  /// Goes up by one each time it is saved with another sound or name.
  final int rev;
  final String name;

  /// What the dice were thrown with (0: made by hand), and the day.
  final int seed;
  final String made;
  final KickBase base;

  /// Its length in kick beats, one of [kKickBeats].
  final double beats;

  /// The hit: dB on the body and the metal for its first moment, and how long
  /// (null: as the kick has it, nothing is laid over it).
  final double hitDb;
  final double? hitMs;

  /// The low: dB, and by how many semitones more it falls in how many ms.
  final double lowDb, fall, fallMs;

  /// The metal: dB, and -1 (darker) to 1 (brighter).
  final double metalDb, bright;
  final double dirt;

  /// The gallops, one per beat; they go round when the kick is longer. Never
  /// empty.
  final List<BeatMove> move;

  /// How much of them, and how far the metal comes back in single strokes
  /// (null: as each gallop has it).
  final double depth;
  final double? ticks;

  /// The id of a [KickRhythm]; an unknown one is kept (see [rhythm]).
  final String rhythmId;

  /// dB that bring it to the level of its base. Measured (see checkKick),
  /// never set by hand.
  final double loud;

  /// The kicks it was mixed from.
  final List<String> from;

  /// Whether its base is struck as KRACH is now ([BeatStrike.calm]), as in the edits.
  /// A kick that was made before there was such a thing stays as it was heard.
  final bool calm;

  /// Whether it is struck through the chain of clips ([BeatStrike.driven]). In the same way.
  final bool driven;

  /// What a newer version saved with it: at its place in [toJson].
  final Map<String, Object?> extra;

  KickDesign({
    required this.id,
    int rev = 1,
    String name = '',
    this.seed = 0,
    this.made = '',
    required this.base,
    double beats = 1,
    double hitDb = 0,
    double? hitMs,
    double lowDb = 0,
    double fall = 0,
    double fallMs = 60,
    double metalDb = 0,
    double bright = 0,
    double dirt = 0,
    List<BeatMove> move = const [],
    double depth = 1,
    double? ticks,
    this.rhythmId = 'straight',
    double loud = 0,
    List<String> from = const [],
    this.calm = true,
    bool driven = true,
    this.extra = const {},
  }) : driven = calm && driven,
       rev = math.max(1, rev),
       name = _nameOr(name, 'My kick'),
       beats = nearestBeats(beats),
       hitDb = _in(KickRange.hitDb, hitDb),
       hitMs = hitMs == null ? null : _in(KickRange.hitMs, hitMs),
       lowDb = _in(KickRange.lowDb, lowDb),
       fall = _in(KickRange.fall, fall),
       fallMs = _in(KickRange.fallMs, fallMs),
       metalDb = _in(KickRange.metalDb, metalDb),
       bright = _in(KickRange.bright, bright),
       dirt = _in(KickRange.dirt, dirt),
       move = List.unmodifiable(move.isEmpty ? const [BeatMove.own] : move),
       depth = _in(KickRange.depth, depth),
       ticks = ticks == null ? null : _in(KickRange.ticks, ticks),
       loud = _in(KickRange.loud, loud),
       from = List.unmodifiable(from);

  /// A kick of the app as it is with the movement [m] of a single hit: what
  /// [HitMove] sounds like on [base]. (Not to be kept.)
  factory KickDesign.moved(KickBase base, HitMove m, {double beats = 8}) =>
      KickDesign(
        id: 'moved',
        base: base,
        beats: beats,
        move: m.beats,
        depth: m.depth,
        ticks: m.ticks,
        lowDb: m.lowDb,
        loud: m.loud,
      );

  /// The one of [kKickBeats] next to [beats].
  static double nearestBeats(double beats) => !beats.isFinite
      ? 1
      : kKickBeats.reduce(
          (a, b) => (b - beats).abs() < (a - beats).abs() ? b : a,
        );

  String get ref => designRef(id, rev);

  KickRhythm get rhythm => KickRhythm.named(rhythmId) ?? KickRhythm.straight;

  /// Whether it is long enough for a gallop: a short kick needs its air.
  bool get canGallop => beats >= 1;

  /// How its beat [beat] (from 0) moves, and which beat of that gallop it is.
  ({BeatMove move, int at}) moveAt(int beat) {
    final m = move[beat % move.length];
    return (move: m, at: beat % m.beats);
  }

  /// Its gallops as they can be put on another kick; null: it has none.
  HitMove? get asMove {
    final m = HitMove(move, depth: depth, ticks: ticks);
    return m.isNothing ? null : m;
  }

  /// This kick with the movement [m] in place of its own gallops.
  KickDesign withMove(HitMove m) =>
      copyWith(move: m.beats, depth: m.depth, ticks: m.ticks);

  /// Whether it is its base, sample for sample.
  bool get isNeutral =>
      hitDb == 0 &&
      lowDb == 0 &&
      fall == 0 &&
      metalDb == 0 &&
      bright == 0 &&
      dirt == 0 &&
      loud == 0 &&
      ticks == null &&
      move.every((m) => m.isOwn);

  /// Everything that is heard of it and nothing else: two kicks with the same
  /// one sound the same (on the same note and beat). For the names of caches.
  String get sound =>
      '$base|$beats|$hitDb,${hitMs ?? ''}|$lowDb,$fall,$fallMs|'
      '$metalDb,$bright|$dirt|${move.map((m) => m.key).join('+')}|'
      '$depth,${ticks ?? ''}|${rhythm.id}|$loud$_asMade';

  String get _asMade => !calm
      ? '|as it was'
      : driven || base.style != 'KRACH'
      ? ''
      : '|electric';

  KickDesign copyWith({
    String? id,
    int? rev,
    String? name,
    int? seed,
    String? made,
    KickBase? base,
    double? beats,
    double? hitDb,
    Object? hitMs = _keep,
    double? lowDb,
    double? fall,
    double? fallMs,
    double? metalDb,
    double? bright,
    double? dirt,
    List<BeatMove>? move,
    double? depth,
    Object? ticks = _keep,
    String? rhythmId,
    double? loud,
    List<String>? from,
  }) => KickDesign(
    id: id ?? this.id,
    rev: rev ?? this.rev,
    name: name ?? this.name,
    seed: seed ?? this.seed,
    made: made ?? this.made,
    base: base ?? this.base,
    beats: beats ?? this.beats,
    hitDb: hitDb ?? this.hitDb,
    hitMs: identical(hitMs, _keep) ? this.hitMs : (hitMs as num?)?.toDouble(),
    lowDb: lowDb ?? this.lowDb,
    fall: fall ?? this.fall,
    fallMs: fallMs ?? this.fallMs,
    metalDb: metalDb ?? this.metalDb,
    bright: bright ?? this.bright,
    dirt: dirt ?? this.dirt,
    move: move ?? this.move,
    depth: depth ?? this.depth,
    ticks: identical(ticks, _keep) ? this.ticks : (ticks as num?)?.toDouble(),
    rhythmId: rhythmId ?? this.rhythmId,
    loud: loud ?? this.loud,
    from: from ?? this.from,
    // (Another base is a new kick.)
    calm: calm || base != null && base != this.base,
    driven: driven || base != null && base != this.base,
    extra: extra,
  );

  static const _known = {
    'v', 'id', 'rev', 'name', 'seed', 'made', 'base', 'beats', 'hit', 'low', //
    'metal', 'dirt', 'move', 'depth', 'ticks', 'rhythm', 'loud', 'from',
    'calm', 'driven',
  };
  static const _inside = {
    'base': {'style', 'kick', 'tone'},
    'hit': {'db', 'ms'},
    'low': {'db', 'fall', 'fallMs'},
    'metal': {'db', 'bright'},
  };

  Map<String, Object?> toJson() {
    Map<String, Object?> part(String name, Map<String, Object?> own) => {
      ...own,
      ..._map(extra[name]),
    };
    return {
      'v': math.max(kDesignVersion, _int(extra['v'], 0)),
      'id': id,
      'rev': rev,
      'name': name,
      'seed': seed,
      'made': made,
      'base': part('base', base.toJson()),
      'beats': _num(beats),
      'hit': part('hit', {
        'db': _num(hitDb),
        'ms': hitMs == null ? null : _num(hitMs!),
      }),
      'low': part('low', {
        'db': _num(lowDb),
        'fall': _num(fall),
        'fallMs': _num(fallMs),
      }),
      'metal': part('metal', {'db': _num(metalDb), 'bright': _num(bright)}),
      'dirt': _num(dirt),
      'move': [for (final m in move) m.toJson()],
      'depth': _num(depth),
      'ticks': ticks == null ? null : _num(ticks!),
      'rhythm': rhythmId,
      'loud': _num(loud),
      'from': from,
      if (calm && base.style == 'KRACH') 'calm': true,
      if (driven && base.style == 'KRACH') 'driven': true,
      ..._rest(extra, _known),
    };
  }

  /// null for anything that is no kick: one without an id or a base. Every
  /// other thing that can't be read is as a new kick has it.
  static KickDesign? fromJson(Object? j) {
    final m = _map(j);
    final base = KickBase.fromJson(m['base']), id = m['id'];
    if (base == null || !isDesignId(id)) return null;
    final hit = _map(m['hit']), low = _map(m['low']);
    final metal = _map(m['metal']), move = m['move'], from = m['from'];
    final v = _int(m['v'], 1), rhythm = _text(m['rhythm']), beats = m['beats'];
    return KickDesign(
      id: id as String,
      rev: _int(m['rev'], 1),
      name: _text(m['name']),
      seed: _int(m['seed'], 0),
      made: _text(m['made']),
      base: base,
      beats: beats is num ? beats.toDouble() : 1,
      hitDb: _in(KickRange.hitDb, hit['db']),
      hitMs: hit['ms'] is num ? _in(KickRange.hitMs, hit['ms']) : null,
      lowDb: _in(KickRange.lowDb, low['db']),
      fall: _in(KickRange.fall, low['fall']),
      fallMs: _in(KickRange.fallMs, low['fallMs']),
      metalDb: _in(KickRange.metalDb, metal['db']),
      bright: _in(KickRange.bright, metal['bright']),
      dirt: _in(KickRange.dirt, m['dirt']),
      move: [
        if (move is List)
          for (final b in move) BeatMove.fromJson(b),
      ],
      depth: _in(KickRange.depth, m['depth']),
      ticks: m['ticks'] is num ? _in(KickRange.ticks, m['ticks']) : null,
      rhythmId: rhythm.isEmpty ? KickRhythm.straight.id : rhythm,
      loud: _in(KickRange.loud, m['loud']),
      from: [
        if (from is List)
          for (final x in from)
            if (x is String) x,
      ],
      calm: base.style != 'KRACH' || m['calm'] == true,
      driven: base.style != 'KRACH' || m['driven'] == true,
      extra: {
        if (v > kDesignVersion) 'v': v,
        ..._rest(m, _known),
        for (final MapEntry(key: name, value: known) in _inside.entries)
          if (_rest(_map(m[name]), known) case final x when x.isNotEmpty)
            name: x,
      },
    );
  }
}

/// Kicks that go together, each with a job: its place (see [KickJob]).
class KickCollection {
  final String id;

  /// Goes up by one each time it or one of its kicks is saved another way.
  final int rev;
  final String name;

  /// The style it is mixed and arranged as: that of its first main kick; empty
  /// until it has one (then that of the kick that stands in for it).
  final String lean;

  /// The ids of its kicks, at least [kPlaces] places; null: an empty one. In a
  /// [DesignUse] these are versions ([designRef]).
  final List<String?> kicks;
  final Map<String, Object?> extra;

  KickCollection({
    required this.id,
    int rev = 1,
    String name = '',
    this.lean = '',
    List<String?> kicks = const [],
    this.extra = const {},
  }) : rev = math.max(1, rev),
       name = _nameOr(name, 'My collection'),
       kicks = List.unmodifiable([
         ...kicks,
         for (var i = kicks.length; i < kPlaces; i++) null,
       ]);

  String get ref => designRef(id, rev);

  String? operator [](KickJob job) => kicks[job.index];

  bool get isEmpty => kicks.every((k) => k == null);

  /// The first empty place; null: it is full.
  int? get free {
    final i = kicks.take(kPlaces).toList().indexOf(null);
    return i < 0 ? null : i;
  }

  /// This collection with [kick] at [place] (null: empty).
  KickCollection put(int place, String? kick) => copyWith(
    kicks: [
      for (var i = 0; i < kicks.length; i++) i == place ? kick : kicks[i],
    ],
  );

  /// This collection with the kicks of two places changed over.
  KickCollection swap(int a, int b) => put(a, kicks[b]).put(b, kicks[a]);

  KickCollection copyWith({
    int? rev,
    String? name,
    String? lean,
    List<String?>? kicks,
  }) => KickCollection(
    id: id,
    rev: rev ?? this.rev,
    name: name ?? this.name,
    lean: lean ?? this.lean,
    kicks: kicks ?? this.kicks,
    extra: extra,
  );

  static const _known = {'id', 'rev', 'name', 'lean', 'kicks'};

  Map<String, Object?> toJson() => {
    'id': id,
    'rev': rev,
    'name': name,
    'lean': lean,
    'kicks': kicks,
    ...extra,
  };

  /// null for anything without an id.
  static KickCollection? fromJson(Object? j) {
    final m = _map(j), id = m['id'], kicks = m['kicks'];
    if (!isDesignId(id)) return null;
    return KickCollection(
      id: id as String,
      rev: _int(m['rev'], 1),
      name: _text(m['name']),
      lean: _text(m['lean']),
      kicks: [
        if (kicks is List)
          for (final k in kicks)
            isDesignId(k) || splitRef(k) != null ? k as String : null,
      ],
      extra: _rest(m, _known),
    );
  }
}

// ---------------------------------------------------------------------------
// In an edit

/// How a mix uses a kick or a collection of the user's.
enum DesignMode {
  /// Every drop plays it.
  only,

  /// Some drops do ([DesignUse.share]).
  join('with'),

  /// The other kicks stay, some of the long ones move like it.
  gallop;

  final String? _id;
  const DesignMode([this._id]);
  String get id => _id ?? name;

  static DesignMode named(Object? id) =>
      values.firstWhere((m) => m.id == id, orElse: () => only);
}

/// The user's kicks in the settings of an edit, with full copies of all that
/// it uses anywhere (also in one part or for one kick): what is changed or
/// deleted in the library later changes no edit.
class DesignUse {
  /// null: only parts or single kicks have some.
  final DesignMode? mode;

  /// The version of the kick or the collection that [mode] is about.
  final String ref;

  /// How much of the drops (of the long kicks) it gets, 0 to 1.
  final double share;
  final List<KickDesign> defs;

  /// The collections, with a version of a kick in each place that has one.
  final List<KickCollection> packs;
  final Map<String, Object?> extra;

  DesignUse({
    this.mode,
    this.ref = '',
    double share = 0.5,
    List<KickDesign> defs = const [],
    List<KickCollection> packs = const [],
    this.extra = const {},
  }) : share = _in((0, 1, 0.5), share),
       defs = List.unmodifiable(defs),
       packs = List.unmodifiable(packs);

  KickDesign? kick(String ref) => _firstOf(defs, (d) => d.ref == ref);
  KickCollection? pack(String ref) => _firstOf(packs, (p) => p.ref == ref);

  /// This and all copies of [other] that are not in it.
  DesignUse plus(DesignUse other) => DesignUse(
    mode: mode,
    ref: ref,
    share: share,
    defs: [
      ...defs,
      for (final d in other.defs)
        if (kick(d.ref) == null) d,
    ],
    packs: [
      ...packs,
      for (final p in other.packs)
        if (pack(p.ref) == null) p,
    ],
    extra: extra,
  );

  /// The same copies, used another way.
  DesignUse as(DesignMode? mode, {String? ref, double? share}) => DesignUse(
    mode: mode,
    ref: ref ?? this.ref,
    share: share ?? this.share,
    defs: defs,
    packs: packs,
    extra: extra,
  );

  static const _known = {'use', 'id', 'share', 'defs', 'packs'};

  Map<String, Object?> toJson() => {
    if (mode case final m?) ...{'use': m.id, 'id': ref, 'share': _num(share)},
    'defs': [for (final d in defs) d.toJson()],
    if (packs.isNotEmpty) 'packs': [for (final p in packs) p.toJson()],
    ...extra,
  };

  /// null where there is none.
  static DesignUse? fromJson(Object? j) {
    if (j is! Map) return null;
    final m = _map(j), ref = _text(m['id']);
    final x = DesignUse(
      mode: m['use'] is String && splitRef(ref) != null
          ? DesignMode.named(m['use'])
          : null,
      ref: ref,
      share: _in((0, 1, 0.5), m['share']),
      defs: _read(m['defs'], KickDesign.fromJson).$1,
      packs: _read(m['packs'], KickCollection.fromJson).$1,
      extra: _rest(m, _known),
    );
    return x.defs.isEmpty ? null : x;
  }
}

/// How often the extra gallops and rows turn up in the kicks of the app.
enum ExtraGallops {
  off('Off'),
  some('Now and then'),
  often('Often');

  final String label;
  const ExtraGallops(this.label);

  /// [off] for a missing or unknown one: what anything made before there was
  /// a choice was made with.
  static ExtraGallops named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => off);
}

T? _firstOf<T>(Iterable<T> l, bool Function(T) f) {
  for (final x in l) {
    if (f(x)) return x;
  }
  return null;
}

/// The entries of [l] that can be read, and how many can't.
(List<T>, int) _read<T>(Object? l, T? Function(Object?) read) {
  final out = <T>[];
  var lost = l == null || l is List ? 0 : 1;
  if (l is List) {
    for (final x in l) {
      final v = read(x);
      v == null ? lost++ : out.add(v);
    }
  }
  return (out, lost);
}

// ---------------------------------------------------------------------------
// All that is kept

/// What the user was working on when the window was closed.
class KickDraft {
  final KickDesign kick;

  /// The steps back and forward, and the one [kick] is.
  final List<KickDesign> steps;
  final int at;

  /// The id of the open collection ('': none), what is to stay, and how wild
  /// the dice are, 0 to 1.
  final String collection;
  final Set<KickStay> stays;
  final double wild;
  final Map<String, Object?> extra;

  KickDraft(
    this.kick, {
    List<KickDesign> steps = const [],
    int at = 0,
    this.collection = '',
    this.stays = const {},
    double wild = 0.55,
    this.extra = const {},
  }) : steps = List.unmodifiable(steps),
       at = at.clamp(0, math.max(0, steps.length - 1)),
       wild = _in((0, 1, 0.55), wild);

  static const _known = {'kick', 'steps', 'at', 'collection', 'stays', 'wild'};

  Map<String, Object?> toJson() => {
    'kick': kick.toJson(),
    'steps': [for (final s in steps) s.toJson()],
    'at': at,
    'collection': collection,
    'stays': [for (final s in stays) s.name],
    'wild': _num(wild),
    ...extra,
  };

  static KickDraft? fromJson(Object? j) {
    final m = _map(j), kick = KickDesign.fromJson(m['kick']);
    if (kick == null) return null;
    final stays = m['stays'];
    return KickDraft(
      kick,
      steps: _read(m['steps'], KickDesign.fromJson).$1,
      at: _int(m['at'], 0),
      collection: _text(m['collection']),
      stays: {
        for (final s in KickStay.values)
          if (stays is List && stays.contains(s.name)) s,
      },
      wild: _in((0, 1, 0.55), m['wild']),
      extra: _rest(m, _known),
    );
  }
}

/// A deleted kick, and the day it was ([dayOf]).
typedef GoneKick = ({String at, KickDesign kick});

/// Where the window was.
typedef DesignerPlace = ({double x, double y, double w, double h});

/// Everything the user made, as it is in the file. Every change gives a new
/// one; the ones that are saved a second time get their new [KickDesign.rev]
/// here and nowhere else.
class KickLibrary {
  static final empty = KickLibrary();
  final List<KickDesign> kicks;
  final List<KickCollection> collections;
  final KickDraft? draft;
  final List<GoneKick> gone;
  final DesignerPlace? window;
  final Map<String, Object?> extra;

  /// The least [KickDesign.rev] the next version of anything here gets; 0:
  /// the one after its last. (Set where this may be older than what edits have:
  /// two versions with one number would be taken for each other.)
  final int floor;

  /// How many entries of the file could not be read (and are not in it any
  /// more once it is saved: whoever reads it keeps the old file then).
  final int lost;

  KickLibrary({
    List<KickDesign> kicks = const [],
    List<KickCollection> collections = const [],
    this.draft,
    List<GoneKick> gone = const [],
    this.window,
    this.extra = const {},
    this.floor = 0,
    this.lost = 0,
  }) : kicks = List.unmodifiable(kicks),
       collections = List.unmodifiable(collections),
       gone = List.unmodifiable(gone);

  KickDesign? kick(String? id) => _firstOf(kicks, (k) => k.id == id);
  KickCollection? collection(String? id) =>
      _firstOf(collections, (c) => c.id == id);

  bool get kicksFull => kicks.length >= kMostKicks;
  bool get collectionsFull => collections.length >= kMostCollections;

  /// Whether [id] is of anything here, deleted or not (for [newKickId]).
  bool taken(String id) =>
      kick(id) != null ||
      collection(id) != null ||
      gone.any((g) => g.kick.id == id);

  KickLibrary _with({
    List<KickDesign>? kicks,
    List<KickCollection>? collections,
    Object? draft = _keep,
    List<GoneKick>? gone,
    Object? window = _keep,
    int? floor,
  }) => KickLibrary(
    kicks: kicks ?? this.kicks,
    collections: collections ?? this.collections,
    draft: identical(draft, _keep) ? this.draft : draft as KickDraft?,
    gone: gone ?? this.gone,
    window: identical(window, _keep) ? this.window : window as DesignerPlace?,
    extra: extra,
    floor: floor ?? this.floor,
    lost: lost,
  );

  /// The number of the version after [rev].
  int _next(int rev) => math.max(rev + 1, floor);

  /// This library with no new version under [floor].
  KickLibrary after(int floor) =>
      floor <= this.floor ? this : _with(floor: floor);

  KickLibrary withDraft(KickDraft? draft) => _with(draft: draft);
  KickLibrary withWindow(DesignerPlace? window) => _with(window: window);

  /// Saves [k]: a new one comes first, one that is here stays where it is and
  /// gets the next [KickDesign.rev] if anything about it is new, and so do the
  /// collections it is in. (Read it back from here for its rev. With
  /// [kicksFull] a new one is left out.)
  KickLibrary putKick(KickDesign k) {
    final was = kick(k.id);
    if (was == null) {
      if (kicksFull) return this;
      // (One that was deleted: edits may still have the version it was.)
      final old = _firstOf(gone, (g) => g.kick.id == k.id)?.kick;
      if (old != null) k = k.copyWith(rev: _next(math.max(k.rev, old.rev)));
      if (k.rev < floor) k = k.copyWith(rev: floor);
      return _with(
        kicks: [k, ...kicks],
        gone: [
          for (final g in gone)
            if (g.kick.id != k.id) g,
        ],
      );
    }
    final next = k.copyWith(rev: was.rev);
    if (jsonEncode(next.toJson()) == jsonEncode(was.toJson())) return this;
    final now = k.copyWith(rev: _next(math.max(k.rev, was.rev)));
    return _with(
      kicks: [for (final x in kicks) x.id == k.id ? now : x],
      collections: [
        for (final c in collections)
          c.kicks.contains(k.id) ? c.copyWith(rev: _next(c.rev)) : c,
      ],
    );
  }

  /// Deletes the kick [id]: out of every collection too, and kept in [gone]
  /// from the [day] on.
  KickLibrary dropKick(String id, DateTime day) {
    final was = kick(id);
    if (was == null) return this;
    return _with(
      kicks: [
        for (final k in kicks)
          if (k.id != id) k,
      ],
      collections: [
        for (final c in collections)
          c.kicks.contains(id)
              ? c.copyWith(
                  rev: _next(c.rev),
                  kicks: [for (final k in c.kicks) k == id ? null : k],
                )
              : c,
      ],
      gone: [
        (at: dayOf(day), kick: was),
        for (final g in gone)
          if (g.kick.id != id) g,
      ],
    );
  }

  /// Brings the deleted kick [id] back under the user's kicks (not into the
  /// collections it was in: to undo a delete at once, take the library from
  /// before it).
  KickLibrary bringBack(String id) {
    final g = _firstOf(gone, (g) => g.kick.id == id);
    if (g == null || kicksFull) return this;
    return _with(
      kicks: [g.kick, ...kicks],
      gone: [
        for (final x in gone)
          if (x.kick.id != id) x,
      ],
    );
  }

  /// Without the kicks that were deleted more than [kGoneDays] days before
  /// [today]. (One with a day that can't be read stays.)
  KickLibrary swept(DateTime today) {
    final day = DateTime.utc(today.year, today.month, today.day);
    final left = [
      for (final g in gone)
        if (DateTime.tryParse('${g.at}T00:00:00Z') case final d
            when d == null || day.difference(d).inDays <= kGoneDays)
          g,
    ];
    if (left.length == gone.length) return this;
    // (An edit may still have one of them, and a new kick its id.)
    final last = gone.fold(0, (n, g) => math.max(n, g.kick.rev));
    return _with(gone: left, floor: math.max(floor, last + 1));
  }

  /// Saves [c], as [putKick] does a kick. Its [KickCollection.lean] is set by
  /// its first main kick, and kept from then on.
  KickLibrary putCollection(KickCollection c) {
    final main = kick(c[KickJob.main]);
    if (c.lean.isEmpty && main != null) c = c.copyWith(lean: main.base.style);
    final was = collection(c.id);
    if (was == null) {
      if (c.rev < floor) c = c.copyWith(rev: floor);
      return collectionsFull ? this : _with(collections: [...collections, c]);
    }
    final next = c.copyWith(rev: was.rev);
    if (jsonEncode(next.toJson()) == jsonEncode(was.toJson())) return this;
    final now = c.copyWith(rev: _next(math.max(c.rev, was.rev)));
    return _with(
      collections: [for (final x in collections) x.id == c.id ? now : x],
    );
  }

  /// Deletes the collection [id]; its kicks stay.
  KickLibrary dropCollection(String id) => _with(
    collections: [
      for (final c in collections)
        if (c.id != id) c,
    ],
  );

  /// Full copies of the kick or the collection [id], as an edit keeps them;
  /// null where there is none, or nothing in it.
  DesignUse? use(String id, {DesignMode? mode, double share = 0.5}) {
    if (kick(id) case final k?) {
      return DesignUse(mode: mode, ref: k.ref, share: share, defs: [k]);
    }
    final c = collection(id);
    if (c == null) return null;
    final found = [for (final k in c.kicks) kick(k)];
    final defs = {for (final k in found.nonNulls) k.id: k};
    if (defs.isEmpty) return null;
    return DesignUse(
      mode: mode,
      ref: c.ref,
      share: share,
      defs: [...defs.values],
      packs: [
        c.copyWith(kicks: [for (final k in found) k?.ref]),
      ],
    );
  }

  static const _known = {
    'v', 'kicks', 'collections', 'draft', 'gone', 'window', 'floor', //
  };

  Map<String, Object?> toJson() => {
    'v': math.max(kDesignVersion, _int(extra['v'], 0)),
    'kicks': [for (final k in kicks) k.toJson()],
    'collections': [for (final c in collections) c.toJson()],
    'draft': ?draft?.toJson(),
    if (gone.isNotEmpty)
      'gone': [
        for (final g in gone) {'at': g.at, 'kick': g.kick.toJson()},
      ],
    if (window case final w?)
      'window': {
        'x': _num(w.x),
        'y': _num(w.y),
        'w': _num(w.w),
        'h': _num(w.h),
      },
    if (floor > 0) 'floor': floor,
    ..._rest(extra, _known),
  };

  /// null for anything that is no library at all. What of it can't be read is
  /// left out and counted ([lost]).
  static KickLibrary? fromJson(Object? j) {
    if (j is! Map) return null;
    final m = _map(j), w = _map(m['window']), v = _int(m['v'], 1);
    final (kicks, noKicks) = _read(m['kicks'], KickDesign.fromJson);
    final (sets, noSets) = _read(m['collections'], KickCollection.fromJson);
    final (gone, noGone) = _read<GoneKick>(m['gone'], (x) {
      final g = _map(x), k = KickDesign.fromJson(g['kick']);
      return k == null ? null : (at: _text(g['at']), kick: k);
    });
    // (Of two with the same id the first.)
    final ids = <String>{};
    final once = [
      for (final k in kicks)
        if (ids.add(k.id)) k,
    ];
    final onceSets = [
      for (final c in sets)
        if (ids.add(c.id)) c,
    ];
    final place = [w['x'], w['y'], w['w'], w['h']];
    final draft = KickDraft.fromJson(m['draft']);
    return KickLibrary(
      kicks: once,
      collections: onceSets,
      draft: draft,
      gone: gone,
      window: place.every((n) => n is num && n.isFinite)
          ? (
              x: (place[0] as num).toDouble(),
              y: (place[1] as num).toDouble(),
              w: (place[2] as num).toDouble(),
              h: (place[3] as num).toDouble(),
            )
          : null,
      extra: {if (v > kDesignVersion) 'v': v, ..._rest(m, _known)},
      floor: math.max(0, _int(m['floor'], 0)),
      lost:
          noKicks +
          noSets +
          noGone +
          (m['draft'] != null && draft == null ? 1 : 0) +
          (kicks.length - once.length) +
          (sets.length - onceSets.length),
    );
  }
}

/// The ready-made kicks the designer comes with, the favourite first. None of
/// them is in the user's file before it is saved there, and one that is changed
/// is a kick of its own (see KickDesignerModel).
final List<KickDesign> readyKicks = List.unmodifiable([
  KickDesign(
    id: 'k_grumpy',
    name: 'Grumpy Hammer',
    seed: 151,
    base: const KickBase('KRACH', 'krach_wall'),
    beats: 4,
    hitDb: -2.66,
    hitMs: 44.246,
    lowDb: 4,
    fallMs: 56.41,
    metalDb: 4.869,
    bright: -0.571,
    dirt: 0.174,
    move: [BeatMove(Gallop.longShort)],
    depth: 0.892,
    ticks: 0.789,
    loud: -1.325,
    // (Picked by ear as it is.)
    calm: false,
  ),
  KickDesign(
    id: 'k_midnight',
    name: 'Midnight Hammer',
    base: const KickBase('KRACH', 'krach_dark'),
    beats: 4,
    hitDb: 2,
    hitMs: 38,
    lowDb: 1,
    fall: 6,
    metalDb: 1.5,
    bright: 0.2,
    dirt: 0.3,
    move: [
      BeatMove(Gallop.favourite),
      BeatMove(Gallop.favourite),
      BeatMove(Gallop.favourite),
      BeatMove(Gallop.twoSteps),
    ],
    ticks: 0.8,
    // (As checkKick measures it.)
    loud: -0.241,
    // (Picked by ear as it is.)
    driven: false,
  ),
]);

/// The kick the window opens with the first time.
KickDesign firstKick() => readyKicks.first;

/// The ready-made kick with the id [id]; null: it is none of them.
KickDesign? readyKick(String? id) => _firstOf(readyKicks, (k) => k.id == id);
