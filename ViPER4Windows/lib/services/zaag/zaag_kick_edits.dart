// The user's changes to single kicks in the Zaagify editor: good / bad
// marks, deleted kicks, added and moved ones, a kick's own semitones, and
// the bars Regenerate wrote. Positions are in song beats from the first
// downbeat (never seconds), so they hold whatever tempo the edit plays at.
// Plain values: they cross into the render isolate as JSON with the rest
// of the edits (see [ZaagEdits.kicks]), and the planner applies them last
// ([applyKickEdits]), so the editor and the rendered file agree.

import 'dart:math' as math;

import 'zaag_analysis.dart';
import 'zaag_beat_kick.dart' show KickBend;
import 'zaag_design.dart' show HitMove;
import 'zaag_limits.dart' show kDuckRange;
import 'zaag_long_kick.dart' show KickHold, kHoldFade;
import 'zaag_render.dart' show KickHit, Pause, kChokeFade, restOfHold;

/// What the user said about a kick: keep it (a green check: it stays as it
/// is through Regenerate and guides it) or replace it (a red X).
enum KickMark { none, keep, bad }

/// Steps per beat of a kick's key ([tickOf]): 1/48 beat holds 16ths (12),
/// triplets (16) and 32nds (6) apart.
const kTicksPerBeat = 48;

/// The key of a kick at [pos] (beats from the first downbeat).
int tickOf(double pos) => (pos * kTicksPerBeat).round();

/// The time of beat [pos] (a fractional index into [Analysis.beats]), as
/// the planner places its kicks: on the song's own beats, past the last one
/// at its last beat's length.
double beatTimeOf(Analysis a, double pos) {
  final b = a.beats;
  if (b.length < 2) return pos * a.beatSec;
  final i = pos.floor().clamp(0, b.length - 2);
  return b[i] + (pos - i) * (b[i + 1] - b[i]);
}

/// The beat (a fractional index into [Analysis.beats]) playing at [t]: the
/// inverse of [beatTimeOf].
double beatPosOf(Analysis a, double t) {
  final b = a.beats;
  if (b.length < 2) return t / a.beatSec;
  var lo = 0, hi = b.length - 2;
  while (lo < hi) {
    final mid = (lo + hi + 1) ~/ 2;
    if (b[mid] <= t) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  final d = b[lo + 1] - b[lo];
  return d <= 0 ? lo.toDouble() : lo + (t - b[lo]) / d;
}

/// Beats from the first downbeat to [t] (a kick's position).
double kickPosOf(Analysis a, double t) => beatPosOf(a, t) - a.downbeat;

/// The time of a kick at [pos] beats from the first downbeat.
double kickTimeOf(Analysis a, double pos) => beatTimeOf(a, a.downbeat + pos);

/// A kick as the planner made it (before its length and the parts' pitch):
/// which kick of the pool, its note, filters, level and length cap. A kept
/// kick plays exactly this, whatever the planner does around it.
/// A way a kick can be made to sound (the editor's effect of a kick): a
/// filter on it, or its click left out.
class KickFx {
  final String label;
  final String help;
  final double hp, lp, skip;
  const KickFx(
    this.label,
    this.help, {
    this.hp = 0,
    this.lp = 0,
    this.skip = 0,
  });

  /// A long kick can have it (its hold has no high-pass and always starts
  /// at its hit).
  bool get onHolds => hp == 0 && skip == 0;
}

/// The effects, in the order the mouse wheel steps through them.
const kKickFx = [
  KickFx('Normal', 'The kick as it is'),
  KickFx('Dark', 'The sharp top taken off', lp: 1400),
  KickFx('Muffled', 'As if heard through a wall', lp: 600),
  KickFx('Deep', 'Only the low rumble', lp: 220),
  KickFx('Thin', 'The low end taken out', hp: 260),
  KickFx('Radio', 'Small and nasal, like a radio', hp: 450, lp: 3200),
  KickFx('Soft start', 'Without the click at its start', skip: 0.035),
];

class KickSnap {
  final int bank, step, rise;
  final double gain, duck, cap, hp, lp, skip, gate, gateFade;
  final bool lift, low; // (see [KickHit.lift], [KickHit.low])

  /// A long kick's hold (its length in beats; [cap] is the planner's
  /// seconds), null for any other kick.
  final KickHold? hold;

  /// A held step of a flavor's groove, and its bend (see
  /// [KickHit.sustain]).
  final bool sustain;
  final KickBend bend;

  /// See [KickHit.move]. (Saved beside the snapshot, see [KickEdit.toJson].)
  final HitMove? move;

  /// See [KickHit.own]: a kick of the user's goes by this name, whatever
  /// [bank] says. (Saved beside the snapshot too.)
  final String? own;
  const KickSnap({
    this.bank = 0,
    this.step = 0,
    this.rise = 0,
    this.gain = 1,
    this.duck = 0,
    this.cap = 0,
    this.hp = 0,
    this.lp = 0,
    this.skip = 0,
    this.gate = 0,
    this.gateFade = kChokeFade,
    this.lift = false,
    this.low = false,
    this.hold,
    this.sustain = false,
    this.bend = KickBend.none,
    this.move,
    this.own,
  });

  /// [h] as planned ([ZaagPlan.planned]: its [KickHit.maxLen] is the cap).
  factory KickSnap.of(KickHit h) => KickSnap(
    bank: h.bank,
    step: h.step,
    rise: h.rise,
    gain: h.gain,
    duck: h.duck,
    cap: h.maxLen,
    hp: h.hp,
    lp: h.lp,
    skip: h.skip,
    gate: h.gate,
    gateFade: h.gateFade,
    lift: h.lift,
    low: h.low,
    hold: h.hold,
    sustain: h.sustain,
    bend: h.bend,
    move: h.move,
    own: h.own,
  );

  /// The hit at [t] with [shift] semitones of its own; [beatSec]: the
  /// song's beat, seconds (a long kick's length is in beats).
  KickHit hit(double t, {int shift = 0, double? beatSec}) => KickHit(
    t,
    gain,
    _holdAt(beatSec)?.len ?? cap,
    duck,
    bank: bank,
    step: step,
    rise: rise,
    hp: hp,
    shift: shift,
    lp: lp,
    skip: skip,
    gate: gate,
    gateFade: gateFade,
    lift: lift,
    low: low,
    hold: _holdAt(beatSec),
    sustain: sustain,
    bend: bend,
    move: move,
    own: own,
  );

  KickHold? _holdAt(double? beatSec) => hold?.copyWith(beatSec: beatSec);

  /// This kick as a long one ([h]), or (null) as an ordinary one that
  /// rings until the next. (A long one that plays without its low end, a
  /// synth on its own, stays one.)
  KickSnap withHold(KickHold? h) => KickSnap(
    bank: bank,
    step: step,
    rise: rise,
    gain: gain,
    duck: duck,
    cap: h?.len ?? 0,
    hp: h == null || hold != null ? hp : 0,
    lp: lp,
    skip: h == null ? skip : 0,
    gateFade: h == null ? kChokeFade : kHoldFade,
    lift: lift,
    low: low,
    hold: h,
    move: h == null ? null : move,
    own: own,
  );

  /// This kick with the effect [fx].
  KickSnap withFx(KickFx fx) => KickSnap(
    bank: bank,
    step: step,
    rise: rise,
    gain: gain,
    duck: duck,
    cap: cap,
    hp: fx.hp,
    lp: fx.lp,
    skip: fx.skip,
    gate: gate,
    gateFade: gateFade,
    lift: lift,
    low: low,
    hold: hold,
    sustain: sustain,
    bend: bend,
    move: move,
    own: own,
  );

  /// This kick at level [g] (1: as the style plays it).
  KickSnap withGain(double g) => KickSnap(
    bank: bank,
    step: step,
    rise: rise,
    gain: g,
    duck: duck,
    cap: cap,
    hp: hp,
    lp: lp,
    skip: skip,
    gate: gate,
    gateFade: gateFade,
    lift: lift,
    low: low,
    hold: hold,
    sustain: sustain,
    bend: bend,
    move: move,
    own: own,
  );

  /// This kick on another bank of the pool. [own]: its name, where that is a
  /// kick of the user's ([SynthBank.name]; its number counts for nothing then).
  KickSnap withBank(int b, {String? own}) => KickSnap(
    bank: b,
    step: step,
    rise: rise,
    gain: gain,
    duck: duck,
    cap: cap,
    hp: hp,
    lp: lp,
    skip: skip,
    gate: gate,
    gateFade: gateFade,
    lift: lift,
    low: low,
    hold: hold,
    sustain: sustain,
    bend: bend,
    move: move,
    own: own,
  );

  /// This kick with the movement [m] laid over it (null: none).
  KickSnap withMove(HitMove? m) => KickSnap(
    bank: bank,
    step: step,
    rise: rise,
    gain: gain,
    duck: duck,
    cap: cap,
    hp: hp,
    lp: lp,
    skip: skip,
    gate: gate,
    gateFade: gateFade,
    lift: lift,
    low: low,
    hold: hold,
    sustain: sustain,
    bend: bend,
    move: m,
    own: own,
  );

  KickSnap withStep(int s) => KickSnap(
    bank: bank,
    step: s,
    rise: rise,
    gain: gain,
    duck: duck,
    cap: cap,
    hp: hp,
    lp: lp,
    skip: skip,
    gate: gate,
    gateFade: gateFade,
    lift: lift,
    low: low,
    hold: hold,
    sustain: sustain,
    bend: bend,
    move: move,
    own: own,
  );

  /// This kick ringing at most [seconds].
  KickSnap withCap(double seconds) => KickSnap(
    bank: bank,
    step: step,
    rise: rise,
    gain: gain,
    duck: duck,
    cap: seconds,
    hp: hp,
    lp: lp,
    skip: skip,
    gate: gate,
    gateFade: 0.008,
    lift: lift,
    low: low,
    sustain: sustain,
    bend: bend,
    move: move,
    own: own,
  );

  /// Semitones from the song's root to the note it plays (without the
  /// user's semitones and the parts' pitch).
  int get note => step + rise;

  List<num> toJson() => [
    bank,
    step,
    rise,
    gain,
    duck,
    cap,
    hp,
    lp,
    skip,
    gate,
    gateFade,
    (lift ? 1 : 0) + (low ? 2 : 0),
    // (Only on a long kick: the others read and write as before.)
    ...?hold?.toJson(),
    // (Only on a held step, which is never a long kick: a number of their
    // own length.)
    if (hold == null && (sustain || bend != KickBend.none))
      (sustain ? 1 : 0) + 2 * bend.index,
  ];

  /// null for anything that isn't a snapshot.
  static KickSnap? fromJson(Object? j) {
    if (j is! List || j.length < 12 || j.any((v) => v is! num)) return null;
    double d(int i) {
      final v = (j[i] as num).toDouble();
      return v.isFinite ? v : 0;
    }

    int n(int i) => (j[i] as num).toInt();
    return KickSnap(
      bank: math.max(0, n(0)),
      step: n(1).clamp(-12, 12),
      rise: n(2).clamp(-24, 24),
      gain: d(3).clamp(0.0, 4.0),
      duck: d(4).clamp(0.0, kDuckRange.wideMax),
      cap: math.max(0, d(5)),
      hp: math.max(0, d(6)),
      lp: math.max(0, d(7)),
      skip: math.max(0, d(8)),
      gate: math.max(0, d(9)),
      gateFade: math.max(0, d(10)),
      lift: n(11).isOdd,
      low: n(11) & 2 != 0,
      hold: j.length >= 16 ? KickHold.fromJson(j.sublist(12)) : null,
      sustain: j.length == 13 && n(12).isOdd,
      bend: j.length == 13
          ? KickBend.values[(n(12) ~/ 2).clamp(0, KickBend.values.length - 1)]
          : KickBend.none,
    );
  }
}

const _keep = Object();

/// One kick the user changed, at [pos] beats from the first downbeat.
class KickEdit {
  final double pos;
  final KickMark mark;

  /// Its sound when it is locked (kept, added, moved, re-pitched) or was
  /// made by Regenerate ([gen]): it plays exactly this. null: the planner's
  /// own hit at [pos] (only a mark, or [deleted]).
  final KickSnap? snap;

  /// Moved: where the planner's own hit was (that one is gone).
  final double? from;

  /// The planner's hit at [pos] is taken out.
  final bool deleted;

  /// Written by Regenerate: no mark of the user's, no guide for the next
  /// Regenerate, and the next one may replace it.
  final bool gen;

  /// The kick's own semitones, on top of the parts' pitch.
  final int semi;

  /// The part of [semi] the key on the keyboard gave it, or Regenerate, to
  /// play a note of the song: not for a kick that keeps its pitch (one it is
  /// played with after a change of the kick sound). What the user moved it by
  /// hand is the rest.
  final int auto;

  /// Added by the user where the planner has none.
  final bool added;

  /// Played on the keyboard: the take it belongs to (see zaag_take.dart), 0
  /// for any other kick. It plays wherever the user played it: in a break and
  /// over a stop too.
  final int take;

  const KickEdit(
    this.pos, {
    this.mark = KickMark.none,
    this.snap,
    this.from,
    this.deleted = false,
    this.gen = false,
    this.semi = 0,
    this.auto = 0,
    this.added = false,
    this.take = 0,
  });

  int get tick => tickOf(pos);
  int get bar => (pos / 4).floor();
  int get block => (pos / 16).floor();

  /// Kept (a green check): it stays exactly as it is through Regenerate.
  /// An edited kick without the check plays as edited until a Regenerate
  /// replaces it.
  bool get locked => snap != null && !gen && !deleted && mark == KickMark.keep;

  /// Regenerate follows it (every kept kick).
  bool get guide => locked;

  bool get isEmpty =>
      mark == KickMark.none && snap == null && !deleted && semi == 0;

  KickEdit copyWith({
    double? pos,
    KickMark? mark,
    Object? snap = _keep,
    Object? from = _keep,
    bool? deleted,
    bool? gen,
    int? semi,
    int? auto,
    bool? added,
    int? take,
  }) => KickEdit(
    pos ?? this.pos,
    mark: mark ?? this.mark,
    snap: identical(snap, _keep) ? this.snap : snap as KickSnap?,
    from: identical(from, _keep) ? this.from : from as double?,
    deleted: deleted ?? this.deleted,
    gen: gen ?? this.gen,
    semi: semi ?? this.semi,
    auto: auto ?? this.auto,
    added: added ?? this.added,
    take: take ?? this.take,
  );

  Map<String, dynamic> toJson() => {
    'p': pos,
    if (mark != KickMark.none) 'm': mark.name,
    if (snap != null) 's': snap!.toJson(),
    // (Beside it: a version of the app that does not know it plays the kick
    // without.)
    if (snap?.move case final m?) 'v': m.toJson(),
    'w': ?snap?.own,
    if (from != null) 'f': from,
    if (deleted) 'd': 1,
    if (gen) 'g': 1,
    if (semi != 0) 'n': semi,
    // (Always next to a note, or it would read as an old one.)
    if (auto != 0 || semi != 0) 'k': auto,
    if (added) 'a': 1,
    if (take > 0) 't': take,
  };

  /// How far the user moved it, for a kick that keeps its pitch ([keeps]),
  /// or how far it is from the note of its bar.
  int movedBy({required bool keeps}) => keeps ? semi - auto : semi;

  /// null for an entry that can't be read.
  static KickEdit? fromJson(Object? j) {
    if (j is! Map) return null;
    final p = j['p'];
    if (p is! num || !p.isFinite) return null;
    final f = j['f'];
    final s = j['s'];
    var snap = KickSnap.fromJson(s)?.withMove(HitMove.fromJson(j['v']));
    if (s != null && snap == null) return null;
    if (j['w'] case final String own when own.isNotEmpty) {
      snap = snap?.withBank(snap.bank, own: own);
    }
    var mark = KickMark.none;
    for (final m in KickMark.values) {
      if (m.name == j['m']) mark = m;
    }
    final semi = ((j['n'] as num?)?.toInt() ?? 0).clamp(-24, 24);
    final gen = j['g'] == 1 || j['g'] == true;
    final take = snap == null ? 0 : math.max(0, (j['t'] as num?)?.toInt() ?? 0);
    // (Edits from before [auto] was saved: what Regenerate wrote and what was
    // played on the keyboard are notes.)
    final auto = switch (j['k']) {
      final num k => k.toInt().clamp(-48, 48),
      _ => gen || take > 0 ? semi : 0,
    };
    final e = KickEdit(
      p.toDouble(),
      mark: mark,
      snap: snap,
      from: f is num && f.isFinite ? f.toDouble() : null,
      deleted: j['d'] == 1 || j['d'] == true,
      gen: gen,
      semi: snap == null ? 0 : semi,
      auto: snap == null ? 0 : auto,
      added: snap != null && (j['a'] == 1 || j['a'] == true),
      take: take,
    );
    return e.isEmpty ? null : e;
  }
}

/// Every kick the user changed (by [tickOf] their position), and the bars
/// whose kicks Regenerate wrote ([owned]: the planner's own kicks there are
/// replaced by the edits').
class KickEdits {
  static const none = KickEdits();
  final Map<int, KickEdit> hits;
  final Set<int> owned;

  /// Bars that belong to what the user played (see [Take.alone]): none of the
  /// planner's kicks play there, nor does a long one ring on into them.
  final Set<int> played;
  const KickEdits({
    this.hits = const {},
    this.owned = const {},
    this.played = const {},
  });

  bool get isEmpty => hits.isEmpty && owned.isEmpty && played.isEmpty;

  KickEdit? at(int tick) => hits[tick];

  /// [e] in place of whatever was at its position (dropped when empty).
  KickEdits put(KickEdit e) {
    final next = {...hits}..remove(e.tick);
    if (!e.isEmpty) next[e.tick] = e;
    return KickEdits(hits: next, owned: owned, played: played);
  }

  KickEdits remove(int tick) {
    if (!hits.containsKey(tick)) return this;
    return KickEdits(
      hits: {...hits}..remove(tick),
      owned: owned,
      played: played,
    );
  }

  KickEdits withOwned(Set<int> bars) =>
      KickEdits(hits: hits, owned: bars, played: played);

  KickEdits withPlayed(Set<int> bars) =>
      KickEdits(hits: hits, owned: owned, played: bars);

  /// The same kicks where their banks have other numbers: [at] of each.
  KickEdits onBanks(int Function(int bank) at) => KickEdits(
    hits: {
      for (final MapEntry(key: tick, value: e) in hits.entries)
        tick: switch (e.snap) {
          final s? when at(s.bank) != s.bank => e.copyWith(
            snap: s.withBank(at(s.bank), own: s.own),
          ),
          _ => e,
        },
    },
    owned: owned,
    played: played,
  );

  /// The same kicks with those of the user's ([KickSnap.own]) on the bank, and
  /// under the name, that [at] says for theirs.
  KickEdits onNames((int, String?) Function(String name) at) => KickEdits(
    hits: {
      for (final MapEntry(key: tick, value: e) in hits.entries)
        tick: switch (e.snap) {
          final s? when s.own != null => () {
            final (bank, own) = at(s.own!);
            return e.copyWith(snap: s.withBank(bank, own: own));
          }(),
          _ => e,
        },
    },
    owned: owned,
    played: played,
  );

  /// The changes in blocks [from, to) only (a block's key for counting
  /// what changed since the render).
  /// [at]: as if it were that block (a part that was moved, see SongOrder in
  /// zaag_edits.dart).
  String blockKey(int block, {int? at}) {
    if (at != null && at != block) {
      final by = at - block;
      return KickEdits(
        hits: {
          for (final e in hits.values)
            if (e.block == block)
              e.tick: e.copyWith(
                pos: e.pos + 16 * by,
                from: e.from == null ? null : e.from! + 16 * by,
              ),
        },
        owned: {for (final b in owned) b + 4 * by},
        played: {for (final b in played) b + 4 * by},
      ).blockKey(at);
    }
    final b = StringBuffer();
    for (final e
        in hits.values.where((e) => e.block == block).toList()
          ..sort((x, y) => x.tick.compareTo(y.tick))) {
      // A mark alone changes nothing that is heard.
      final heard = e.toJson()
        ..remove('m')
        ..remove('t');
      if (heard.length > 1) b.write('$heard;');
    }
    for (var bar = 4 * block; bar < 4 * block + 4; bar++) {
      if (owned.contains(bar)) b.write('o$bar;');
      if (played.contains(bar)) b.write('p$bar;');
    }
    return '$b';
  }

  Map<String, dynamic> toJson() => {
    'k': [
      for (final e
          in hits.values.toList()..sort((x, y) => x.tick.compareTo(y.tick)))
        e.toJson(),
    ],
    if (owned.isNotEmpty) 'own': owned.toList()..sort(),
    if (played.isNotEmpty) 'play': played.toList()..sort(),
  };

  /// [none] for anything unreadable (an old file has none); entries that
  /// can't be read are left out.
  factory KickEdits.fromJson(Object? j) {
    if (j is! Map) return none;
    final hits = <int, KickEdit>{};
    final list = j['k'];
    if (list is List) {
      for (final x in list) {
        final e = KickEdit.fromJson(x);
        if (e != null) hits[e.tick] = e;
      }
    }
    Set<int> bars(Object? l) => {
      if (l is List)
        for (final b in l)
          if (b is int && b >= 0) b,
    };
    final k = KickEdits(
      hits: hits,
      owned: bars(j['own']),
      played: bars(j['play']),
    );
    return k.isEmpty ? none : k;
  }
}

/// Puts the user's kick changes [k] on the planner's [hits] (in place):
/// deleted and moved-away kicks go, the bars Regenerate wrote lose the
/// planner's own, and every kick with a sound of its own plays it where
/// the user put it. Only where kicks play: in a block with kicks ([on]) or
/// a bar the planner put kicks in (a build); never at or after [endTime]
/// (but for the kick the edit ends on) or outside the song. What the user
/// played on the keyboard ([KickEdit.take]) plays anywhere in it. Returns the
/// times of those kicks.
Set<double> applyKickEdits(
  List<KickHit> hits,
  KickEdits k,
  Analysis a, {
  required List<bool> on,
  double? endTime,
  bool Function(int bank)? keeps,
}) {
  final mine = <double>{};
  if (k.isEmpty) return mine;
  bool blockOn(int b) => b >= 0 && b < on.length && on[b];
  final posOf = [for (final h in hits) kickPosOf(a, h.t)];
  final barHas = {for (final p in posOf) (p / 4).floor()};
  final planned = {for (final p in posOf) tickOf(p)};
  final drop = <int>{};
  for (final e in k.hits.values) {
    if (e.deleted || e.snap != null) drop.add(e.tick);
    final f = e.from;
    if (f != null && e.snap != null) drop.add(tickOf(f));
  }
  // A long kick of a rhythm that rang on past the bars the user played is
  // struck again after them, unless something else of the user's rings there.
  KickHit? after(int i, int bar) {
    if (hits[i].hold == null) return null;
    var to = bar;
    while (k.played.contains(to)) {
      to++;
    }
    final at = 4.0 * to, tick = tickOf(at);
    if (drop.contains(tick) || planned.contains(tick)) return null;
    if (k.owned.contains(to) && blockOn(to ~/ 4)) return null;
    for (final e in k.hits.values) {
      final s = e.snap;
      if (s == null || e.deleted) continue;
      final till = e.pos + (s.hold?.beats ?? s.cap / a.beatSec);
      if ((e.pos - at).abs() < 0.2 || e.pos < at && till > at + 0.05) {
        return null;
      }
    }
    return restOfHold(hits[i], kickTimeOf(a, at));
  }

  final kept = <KickHit>[];
  for (var i = 0; i < hits.length; i++) {
    final p = posOf[i];
    final bar = (p / 4).floor();
    final in4 = (p / 4 + 1e-3).floor(); // (a hair early: the next bar's)
    if (k.played.contains(in4)) {
      if (after(i, in4) case final x?) kept.add(x);
      continue;
    }
    if (k.owned.contains(bar) && blockOn((p / 16).floor())) continue;
    if (drop.contains(tickOf(p))) continue;
    // (A long one stops where the user's own bars start.)
    final h = hits[i].hold;
    var cut = double.infinity;
    if (h != null && k.played.isNotEmpty) {
      for (var b = in4 + 1; 4.0 * b < p + h.beats - 0.01; b++) {
        if (!k.played.contains(b)) continue;
        cut = 4.0 * b - p;
        if (after(i, b) case final x?) kept.add(x);
        break;
      }
    }
    kept.add(
      cut.isInfinite ? hits[i] : hits[i].withHold(h!.copyWith(beats: cut)),
    );
  }
  for (final e in k.hits.values) {
    final s = e.snap;
    if (s == null || e.deleted) continue;
    if (e.take > 0) {
      // (Where two takes strike at once, the later one plays.)
      if (k.hits.values.any(
        (x) => x.take > e.take && (x.tick - e.tick).abs() <= _kFlam,
      )) {
        continue;
      }
    } else if (!blockOn(e.block) && !barHas.contains(e.bar)) {
      continue;
    }
    final t = kickTimeOf(a, e.pos);
    if (t < 0 || t >= a.duration) continue;
    if (endTime != null && t >= endTime - 0.005 && !planned.contains(e.tick)) {
      continue;
    }
    final own = keeps?.call(s.bank) ?? false;
    final hit = s.hit(
      t,
      shift: e.movedBy(keeps: own),
      beatSec: a.beatSec,
    );
    if (e.take > 0) mine.add(hit.t);
    kept.add(hit);
  }
  hits
    ..clear()
    ..addAll(kept);
  return mine;
}

/// Two takes' kicks nearer than this (ticks) are one kick.
const _kFlam = 4;

/// The stops of the kicks in the bars the user played ([bars]) go: the kicks
/// there are the user's, rests and all. (A gap in the music stays one, with
/// what the user played in it.)
void clearStopsIn(List<Pause> pauses, Set<int> bars, Analysis a) {
  if (bars.isEmpty) return;
  pauses.removeWhere(
    (p) =>
        p.cutKicks &&
        !p.cutMusic &&
        bars.any((b) {
          final from = kickTimeOf(a, 4.0 * b), to = kickTimeOf(a, 4.0 * b + 4);
          return p.start < to - 0.01 && p.end > from + 0.01;
        }),
  );
}
