// The kicks of the editor's keyboard: how a take the user played lands in
// the edit ([landKicks]), and new kicks for a part or the whole song that
// come from it ([recreateKicks]). Both only write kick edits, so the render
// plays exactly what the editor shows, and one Undo takes them back.
//
// A take's kicks are read as a phrase of 1, 2, 4 or 8 bars: where each kick
// strikes, whether it is short or held and for how long, and how many steps
// of the key it lies from the bar's own note. Played over other chords the
// steps stay, the notes follow the song.

import 'dart:math' as math;

import 'zaag_analysis.dart';
import 'zaag_flavor.dart' show ownKicks;
import 'zaag_high.dart' show HighTone;
import 'zaag_kick_edits.dart';
import 'zaag_kick_regen.dart';
import 'zaag_long_kick.dart';
import 'zaag_melody.dart' show kickFit;
import 'zaag_render.dart' show KickHit, ZaagPlan;
import 'zaag_take.dart';

int _pc(int x) => (x % 12 + 12) % 12;

/// Kick beats per song beat at [t] seconds of [plan].
double kickBeatsAt(ZaagPlan plan, double t, {double or = 1}) {
  var k = or;
  for (final p in plan.scriptParts) {
    if (p.startSec <= t + 1e-3) k = p.perBar / 4;
  }
  return k;
}

/// The 16ths of the kicks at beat [pos] (song beats): the grid a take's kicks
/// go to.
double kickGrid(ZaagPlan plan, Analysis a, double pos, {double or = 1}) =>
    1 / (4 * kickBeatsAt(plan, kickTimeOf(a, pos), or: or));

/// How little [h] is one to go by for a new kick at [t] seconds, in a style
/// that has several kicks (0: it is; 0 in every other style). The low note
/// that opens a break, the kicks into a drop and the sounds made for the bar
/// where one kick changes to the next play once, and a part next door may play
/// another kick: a new one sounds like its own part.
double strayFlavor(ZaagPlan plan, KickHit h, double t) {
  final f = plan.flavorOf(h);
  if (f == null) return 0;
  final once = ownKicks.values.any(
    (k) =>
        k.breakDrop?.id == f.id ||
        k.intoDrop?.id == f.id ||
        k.between.any((b) => b.id == f.id),
  );
  int part(double t) => plan.kickSections.indexWhere(
    (s) => t >= s.start - 0.02 && t < s.end - 0.02,
  );
  final own = part(t);
  return (once ? 2000 : 0) + (own >= 0 && part(h.t) != own ? 1000 : 0);
}

/// The kicks of [plan] by bar, for the sound of new ones.
class _Sounds {
  final Analysis a;
  final ZaagPlan plan;
  final double ratio;
  final List<PlanKick> _plain = [], _held = [];
  _Sounds(this.a, this.plan, this.ratio) {
    for (final k in planKicksOf(plan, a)) {
      final h = k.planned;
      if (h.hold != null) _held.add(k);
      // (A long one of the style's own rhythm is one of its kicks.)
      if ((h.hold == null || plan.ownHold(h)) &&
          (h.hp <= 0 || h.duck > 0) &&
          !plan.cutShort(h)) {
        _plain.add(k);
      }
    }
  }

  PlanKick? _near(List<PlanKick> of, double pos) {
    final t = kickTimeOf(a, pos);
    PlanKick? best;
    var d = double.infinity;
    for (final k in of) {
      // (One on the bar's note at the same place in the beat before one that
      // climbs, fades in or plays off the beat.)
      final inBeat = (k.pos - pos - (k.pos - pos).roundToDouble()).abs();
      final x =
          (k.pos - pos).abs() +
          6 * inBeat +
          (k.planned.rise == 0 ? 0 : 8) +
          (k.planned.lp > 0 || k.planned.hp > 0 ? 16 : 0) +
          strayFlavor(plan, k.planned, t) +
          // (Never the soft start of a roll while there is a full one.)
          (k.planned.gain < 0.9 ? 1e4 : 0);
      if (x < d) {
        d = x;
        best = k;
      }
    }
    return best;
  }

  HighTone highAt(double pos) =>
      _near(_held, pos)?.planned.hold?.high ?? HighTone.none;

  /// The bar's own note, semitones from the song's root.
  int stepOf(int bar) => plan.barNotes.isEmpty
      ? 0
      : foldStep(
          plan.barNotes[bar.clamp(0, plan.barNotes.length - 1)] - a.key.root,
        );

  /// A kick at [pos] on the bar's note, as the kicks around it sound;
  /// [beats] > 0: a long one, singing with [high] (null: as the long kicks
  /// near it do).
  KickSnap at(double pos, double beats, {HighTone? high}) {
    final bar = (pos / 4 + 1e-6).floor();
    final src = _near(_plain, pos) ?? _near(_held, pos);
    final s = src == null ? const KickSnap(duck: 1) : KickSnap.of(src.planned);
    final plain = KickSnap(
      bank: s.bank,
      step: stepOf(bar),
      gain: s.gain > 0 ? s.gain : 1,
      duck: s.duck,
      lift: true,
      low: true,
      own: s.own,
    );
    if (beats <= 0) return plain;
    final like = _near(_held, pos)?.planned.hold;
    return plain.withHold(
      KickHold(
        math.min(beats, kMaxHoldBeats),
        k: kickBeatsAt(plan, kickTimeOf(a, pos), or: ratio),
        growl: like?.growl ?? HoldGrowl.beat,
        beatSec: a.beatSec,
        high: high ?? like?.high ?? HighTone.none,
        own: like?.own ?? false,
      ),
    );
  }
}

/// The synth the long kicks near bar [bar] of [plan] sing with.
HighTone highNear(ZaagPlan plan, Analysis a, int bar) =>
    _Sounds(a, plan, 1).highAt(4.0 * bar);

/// The key's note nearest to [midi] in bar [bar] (its own when it fits; the
/// bar's note always does).
int fitNote(Analysis a, ZaagPlan plan, int bar, int midi) {
  final key = a.keyAt(bar.clamp(0, math.max(0, a.bars - 1)));
  final ok = {
    ...scaleOf(key.root, key.minor),
    if (bar >= 0 && bar < plan.barNotes.length) _pc(plan.barNotes[bar]),
  };
  for (final d in const [0, -1, 1, -2, 2]) {
    if (ok.contains(_pc(midi + d))) return midi + d;
  }
  return midi;
}

/// The kicks of [take] as they land in the edit: on the beat ([Take.tidy]), in
/// the key ([Take.inKey]), short or long, one at a time. [plan]: the edit as
/// it is planned now; [shiftAt]: the parts' pitch of a block (a key plays
/// the note it shows, whatever the part's pitch); [ratio]: the song's kick
/// beats per beat.
List<KickEdit> landKicks({
  required Analysis a,
  required ZaagPlan plan,
  required Take take,
  int Function(int block)? shiftAt,
  double ratio = 1,
}) {
  final sounds = _Sounds(a, plan, ratio);
  final notes = tidyNotes(
    take.notes,
    tidy: take.tidy,
    gridAt: (pos) => kickGrid(plan, a, pos, or: ratio),
    mono: true,
    // (By how long the key was down, as the key itself showed it: put on
    // the beat, a long one can come out shorter and a tap longer.)
    long: (n) => heldLong(n.beats, a.beatSec),
  );
  final out = <KickEdit>[];
  for (final n in notes) {
    final t = kickTimeOf(a, n.pos);
    if (t < 0 || t >= a.duration) continue;
    final bar = (n.pos / 4 + 1e-6).floor();
    // (A held one a hair too short to be one is as long as the shortest;
    // one cut off by the next key at once is short.)
    final beats = n.long && n.beats > 0.45
        ? math.max(kShortestLong, math.min(n.beats, kMaxHoldBeats))
        : 0.0;
    final snap = sounds.at(n.pos, beats, high: take.high);
    var semi = 0;
    // (Every key plays a kick that keeps its pitch as it is.)
    if (n.midi != kSongNote && !fixedBank(plan, snap.bank)) {
      final m = take.inKey ? fitNote(a, plan, bar, n.midi) : n.midi;
      semi =
          _tail(m) -
          _tail(a.key.root + snap.step) -
          (shiftAt?.call(math.max(0, bar) ~/ 4) ?? 0);
    }
    out.add(
      KickEdit(
        n.pos,
        mark: KickMark.keep,
        snap: snap,
        semi: semi.clamp(-24, 24),
        auto: semi.clamp(-24, 24),
        added: true,
        take: take.id,
      ),
    );
  }
  return out;
}

/// Where a kick's note plays, semitones over C1: D1 up to C#2.
int _tail(int note) {
  final pc = _pc(note);
  return pc < 2 ? pc + 12 : pc;
}

// ------------------------------------------------------------- re-create

/// One kick of a phrase: [at] beats from its first bar, [beats] long (0: a
/// short one), [deg] steps of the key from the bar's note and [off]
/// semitones more (a note outside the key). [high]: the synth a long one the
/// user played sings with.
class _Note {
  final double at, beats;
  final int deg, off;
  final HighTone? high;
  const _Note(this.at, this.beats, [this.deg = 0, this.off = 0, this.high]);
  bool get long => beats > 0;
  double get end => at + beats;
  int get bar => (at / 4 + 1e-6).floor();
  double get inBar => at - 4 * bar;
  _Note moved(double by) => _Note(at + by, beats, deg, off, high);
  _Note as({double? at, double? beats, int? deg}) =>
      _Note(at ?? this.at, beats ?? this.beats, deg ?? this.deg, off, high);

  /// The same kick as [o], each in its own bar.
  bool like(_Note o) =>
      (inBar - o.inBar).abs() < 0.13 &&
      (beats - o.beats).abs() < 0.3 &&
      deg == o.deg &&
      off == o.off;
}

/// What the user played, as a phrase of [bars] bars; played in the song bars
/// [from, to), last by take [take]. [along]: it was played over the kicks
/// that are there, and goes over them everywhere.
class KickPhrase {
  final int from, to, bars, take;
  final bool along;
  final List<_Note> _notes;
  const KickPhrase._(
    this.from,
    this.to,
    this.bars,
    this._notes, {
    this.take = 0,
    this.along = false,
  });

  int get kicks => _notes.length;
  bool get held => _notes.any((n) => n.long);

  /// The kicks of its bar [i], places in the bar.
  List<_Note> _bar(int i) => [
    for (final x in _notes)
      if (x.bar == i) x.as(at: x.inBar),
  ];

  /// The long one that still rings where its bar [i] starts: what is left of
  /// it.
  _Note? _ringsAt(int i) {
    final x = _notes.where((x) => x.bar < i).lastOrNull;
    return x == null || x.end < 4 * i + 0.5
        ? null
        : x.as(at: 0, beats: x.end - 4 * i);
  }
}

/// The key of [bar] as steps over its own note [step].
List<int> _steps(Analysis a, int bar, int step) {
  final key = a.keyAt(bar.clamp(0, math.max(0, a.bars - 1)));
  final root = _pc(a.key.root + step);
  final sc = {...scaleOf(key.root, key.minor), root};
  return [
    for (var d = 0; d < 12; d++)
      if (sc.contains(_pc(root + d))) d,
  ];
}

/// [semi] semitones over the bar's note as steps of the key, and what is left.
(int, int) _degreeOf(List<int> steps, int semi) {
  final o = (semi / 12).floor(), in12 = semi - 12 * o;
  var i = steps.lastIndexWhere((s) => s <= in12);
  if (i < 0) i = 0;
  return (o * steps.length + i, in12 - steps[i]);
}

int _semiOf(List<int> steps, int deg, int off) {
  final o = (deg / steps.length).floor();
  return 12 * o + steps[deg - o * steps.length] + off;
}

/// The phrases in what the user played ([landed]: every take's kicks): takes
/// over the same bars are one phrase, a loop played over and over is there
/// once, longer ones are read eight bars at a time. [shiftAt]: the parts'
/// pitch of a block (a kick of a take sounds as its key, see [landKicks]).
/// [along]: the takes that play together with the kicks that are there.
List<KickPhrase> kickPhrases(
  Analysis a,
  ZaagPlan plan,
  Iterable<KickEdit> landed, {
  int Function(int block)? shiftAt,
  Set<int> along = const {},
}) {
  final sounds = _Sounds(a, plan, 1);
  final byTake = <int, List<KickEdit>>{};
  for (final e in landed) {
    if (e.snap != null && !e.deleted) (byTake[e.take] ??= []).add(e);
  }
  double end(KickEdit e) => e.pos + math.max(0.25, e.snap!.hold?.beats ?? 0);
  final spans = <({int from, int to, List<KickEdit> of})>[
    for (final l in byTake.values)
      (
        from: (l.map((e) => e.pos).reduce(math.min) / 4 + 0.05).floor(),
        to: (l.map(end).reduce(math.max) / 4 - 0.05).ceil(),
        of: l,
      ),
  ]..sort((x, y) => x.from.compareTo(y.from));
  final merged = <({int from, int to, List<KickEdit> of})>[];
  for (final s in spans) {
    if (merged.isNotEmpty && s.from < merged.last.to) {
      final m = merged.removeLast();
      merged.add((
        from: m.from,
        to: math.max(m.to, s.to),
        of: [...m.of, ...s.of],
      ));
    } else {
      merged.add(s);
    }
  }
  final out = <KickPhrase>[];
  for (final s in merged) {
    final all = <_Note>[];
    for (final e in s.of) {
      final bar = (e.pos / 4 + 1e-6).floor();
      final step = sounds.stepOf(bar);
      final (deg, off) = fixedBank(plan, e.snap!.bank)
          ? (0, 0)
          : _degreeOf(
              _steps(a, bar, step),
              e.snap!.note +
                  e.semi +
                  (shiftAt?.call(math.max(0, bar) ~/ 4) ?? 0) -
                  step,
            );
      all.add(
        _Note(
          math.max(0.0, e.pos - 4 * s.from),
          e.snap!.hold?.beats ?? 0,
          deg,
          off,
          e.snap!.hold?.high,
        ),
      );
    }
    all.sort((x, y) => x.at.compareTo(y.at));
    // (What another take strikes at the same time is one kick.)
    for (var i = all.length - 1; i > 0; i--) {
      if (all[i].at - all[i - 1].at < 0.09) all.removeAt(i - 1);
    }
    final n = _barsOf(all);
    final loop = _loopOf(all, n);
    final take = s.of.map((e) => e.take).reduce(math.max);
    for (var from = 0; from < n; from += loop ?? 8) {
      final played = loop ?? math.min(8, n - from);
      final notes = [
        for (final x in all)
          if (x.bar >= from && x.bar < from + played)
            x.moved(-4.0 * from)
          // (A long one of the eight bars before that still rings.)
          else if (x.bar < from && x.end > 4 * from + 0.5)
            x.as(at: 0, beats: x.end - 4 * from),
      ];
      if (notes.isEmpty) continue;
      final bars = const [1, 2, 4, 8].firstWhere((b) => b >= played);
      // The bars to a whole phrase that were not played: the ones before
      // them go on.
      for (var b = played; b < bars; b++) {
        final src =
            [
              b - 4,
              b - 2,
              b % played,
              for (var i = 0; i < played; i++) i,
            ].firstWhere(
              (i) => i >= 0 && i < played && notes.any((x) => x.bar == i),
            );
        notes.addAll([
          for (final x in notes)
            if (x.bar == src) x.moved(4.0 * (b - src)),
        ]);
      }
      out.add(
        KickPhrase._(
          s.from + from,
          s.from + (loop == null ? from + played : n),
          bars,
          [
            for (final x in notes)
              x.end > 4 * bars ? x.as(beats: 4.0 * bars - x.at) : x,
          ],
          take: take,
          along: s.of.every((e) => along.contains(e.take)),
        ),
      );
      if (loop != null) break;
    }
  }
  return out;
}

/// How many bars the kicks [all] are. A last short one on the next bar's
/// first beat only ends the bars before (it is taken out), and a long one
/// that rings on a little into the next bar makes no bar more.
int _barsOf(List<_Note> all) {
  final last = all.last;
  final n = math.max(last.bar + 1, ((last.end - 1.9) / 4).ceil());
  if (n < 2 ||
      last.bar != n - 1 ||
      last.inBar >= 0.5 ||
      last.beats > 1 ||
      all.length - 1 < 2 * (n - 1) ||
      all[all.length - 2].bar == last.bar) {
    return n;
  }
  all.removeLast();
  return n - 1;
}

/// The length of the loop that [all] ([n] bars) is, played over and over
/// (null: it is none). Its last time may stop short, but for kicks left out
/// at the end of 2, 4 or 8 bars: those are how the phrase ends.
int? _loopOf(List<_Note> all, int n) {
  final whole = const [2, 4, 8].contains(n);
  List<_Note> bar(int b) => [
    for (final x in all)
      if (x.bar == b) x,
  ];
  for (final p in const [1, 2, 4, 8]) {
    if (p >= n) break;
    var same = true;
    for (var b = p; same && b < n; b++) {
      final now = bar(b);
      var was = bar(b - p);
      if (b == n - 1 && now.isNotEmpty && !whole) {
        was = was.where((x) => x.inBar <= now.last.inBar + 0.13).toList();
      }
      same = now.length == was.length;
      for (var i = 0; same && i < now.length; i++) {
        same =
            now[i].like(was[i]) ||
            b == n - 1 &&
                i == now.length - 1 &&
                now[i].as(beats: was[i].beats).like(was[i]) &&
                now[i].long == was[i].long;
      }
    }
    if (same) return p;
  }
  return null;
}

/// What [recreateKicks] made: the kick edits, and the bars it wrote.
class RecreatedKicks {
  final KickEdits kicks;
  final Set<int> bars;
  const RecreatedKicks(this.kicks, this.bars);
}

/// New kicks for [bars] made from what the user played ([phrases]), as [how]
/// says; [seed]: another one gives other kicks (but for
/// [RecreateHow.exact]). [edits] and [base]: the changes and the edit without
/// the kicks written here before: how its kicks sound, its fills at the end of a phrase, and the
/// bars that have kicks at all. [keep]: bars nothing is written to (what the
/// user played). [plain]: DJ mode's mixable bars, which stay as they are, as
/// the kick the edit ends on does. [shiftAt]: the parts' pitch of a block:
/// the new kicks sound on the notes that were played, whatever it is.
RecreatedKicks recreateKicks({
  required Analysis a,
  required ZaagPlan base,
  required KickEdits edits,
  required List<KickPhrase> phrases,
  required Set<int> bars,
  required RecreateHow how,
  required int seed,
  Set<int> keep = const {},
  Set<int> plain = const {},
  HighTone? high,
  int Function(int block)? shiftAt,
  double ratio = 1,
}) {
  if (phrases.isEmpty) return RecreatedKicks(edits, const {});
  final byBar = <int, List<PlanKick>>{};
  for (final k in planKicksOf(base, a)) {
    (byBar[k.bar] ??= []).add(k);
  }
  bool on(int bar) {
    final b = bar ~/ 4;
    return bar >= 0 && b < base.blockOn.length && base.blockOn[b];
  }

  // (A bar the style's long kick rang over, until what the user played cut it
  // off: it has kicks too.)
  bool cutOff(int bar) {
    var b = bar - 1;
    while (b > bar - 4 && !keep.contains(b) && !byBar.containsKey(b)) {
      b--;
    }
    return keep.contains(b);
  }

  final last = {
    for (final t in [base.endTime, base.land?.t])
      if (t != null) (kickPosOf(a, t) / 4 + 0.05).floor(),
  };
  final target = [
    for (final b in bars)
      if (on(b) &&
          !last.contains(b) &&
          !keep.contains(b) &&
          !plain.contains(b) &&
          (byBar.containsKey(b) || ringsInto(byBar, b) || cutOff(b)))
        b,
  ]..sort();
  if (target.isEmpty) return RecreatedKicks(edits, const {});
  final sounds = _Sounds(a, base, ratio);

  // Where the kick part a bar is in starts: phrases are counted from there.
  int partOf(int bar) {
    var b = bar - bar % 4;
    while (b >= 4 && on(b - 4)) {
      b -= 4;
    }
    return b;
  }

  int partEnd(int part) {
    var b = part;
    while (on(b)) {
      b += 4;
    }
    return b;
  }

  // The phrases a part plays, in turn: the ones played in it, else the
  // newest one (and what was played in the same part or take).
  bool inPart(KickPhrase p, int part) => p.from < partEnd(part) && p.to > part;
  final newest = phrases.reduce((x, y) => y.take >= x.take ? y : x);
  final home = [newest.from, newest.to - 1].where(on).map(partOf).firstOrNull;
  List<KickPhrase> phrasesOf(int part) {
    final own = phrases.where((p) => inPart(p, part)).toList();
    if (own.isNotEmpty) return own;
    return [
      for (final p in phrases)
        if (p.take == newest.take || home != null && inPart(p, home)) p,
    ];
  }

  final figures = <int, List<_Note>>{}; // by song bar, places in the bar
  final from = <int, (KickPhrase, int)>{}; // the phrase's bar it plays
  // Eight bars of a part: the last one that is written, and how many are.
  final groups = <(int, int), (int, int)>{};
  for (final bar in target) {
    final part = partOf(bar), eight = (bar - part) ~/ 8;
    groups[(part, eight)] = (
      bar - part - 8 * eight,
      (groups[(part, eight)]?.$2 ?? 0) + 1,
    );
  }
  for (final MapEntry(key: (part, eight), value: (turn, count))
      in groups.entries) {
    // One phrase for eight bars; with more than one, in turn.
    final of = phrasesOf(part);
    final ph = of[eight % of.length];
    final rnd = math.Random(seed * 7919 + part * 131 + eight * 17 + 5);
    // In the part it was played in the phrase lies as it was played; any
    // other one starts with its first bar.
    final lead = inPart(ph, part) ? (ph.from - part) % ph.bars : 0;
    final first = part + 8 * eight;
    final made = _eightBars(
      ph,
      how,
      rnd,
      (inEight) {
        // The style's own kicks of that bar, for the end of a phrase.
        final b = first + inEight;
        final own = byBar[b] ?? const <PlanKick>[];
        final step = sounds.stepOf(b), steps = _steps(a, b, step);
        return [
          for (final k in own)
            if (k.planned.hp <= 0 || k.planned.duck > 0)
              () {
                final (d, o) = k.keeps
                    ? (0, 0)
                    : _degreeOf(steps, k.rel - step);
                return _Note(k.pos - 4 * b, k.planned.hold?.beats ?? 0, d, o);
              }(),
        ];
      },
      lead: lead,
      turnAt: turn,
      few: count <= 4,
    );
    for (final n in made) {
      (figures[first + n.bar] ??= []).add(n.as(at: n.inBar));
    }
    for (var b = 0; b < 8; b++) {
      from[first + b] = (ph, (b - lead) % ph.bars);
    }
  }

  // Where the long kick that rings over a bar lies in a bar that is not
  // written here, it is struck again: a bar is only silent where the user
  // left one out between the kicks. And a part never starts with nothing.
  var rung = 0.0;
  for (final b in target) {
    final (ph, i) = from[b]!;
    if (ph.along) continue;
    if (!target.contains(b - 1)) rung = 0;
    var now = figures[b] ?? const <_Note>[];
    final free = now.isEmpty ? 4.0 : now.first.at;
    if (rung <= 4 * b + 0.1 && free >= 0.5) {
      final held = ph._ringsAt(i);
      if (held != null) {
        now = [held.as(beats: _long(math.min(held.beats, free))), ...now];
      } else if (now.isEmpty && b == partOf(b)) {
        now = ph._bar(ph._notes.first.bar);
      }
      figures[b] = now;
    }
    if (now.isNotEmpty) rung = 4 * b + now.last.end;
  }

  // Everything written here before goes, and so does what was changed by hand
  // without being kept.
  // (Where the new ones only go over the kicks that are there, those stay as
  // they are.)
  final wrote = target.toSet();
  final over = {
    for (final b in target)
      if (from[b]!.$1.along) b,
  };
  var next = edits;
  for (final e in edits.hits.values) {
    if (wrote.contains(e.bar) &&
        !e.locked &&
        e.take == 0 &&
        !over.contains(e.bar)) {
      next = next.remove(e.tick);
    }
  }
  final fixed = [
    for (final e in next.hits.values)
      if (e.locked) e.tick,
  ];
  void put(double pos, double beats, _Note n) {
    final bar = (pos / 4 + 1e-6).floor();
    // (Over a kick that is there: in its place, never next to it.)
    if (over.contains(bar)) {
      for (final k in byBar[bar] ?? const <PlanKick>[]) {
        if ((k.pos - pos).abs() < 1 / 8) pos = k.pos;
      }
    }
    final tick = tickOf(pos);
    if (fixed.any((f) => (f - tick).abs() < kTicksPerBeat ~/ 8)) return;
    final snap = sounds.at(pos, beats, high: n.high ?? high);
    final steps = _steps(a, bar, snap.step);
    var semi = _semiOf(steps, n.deg, n.off);
    // (In the octave the kicks play in.)
    final home = _tail(a.key.root + snap.step);
    while (home + semi > 13) {
      semi -= 12;
    }
    while (home + semi < 2) {
      semi += 12;
    }
    semi -= shiftAt?.call(bar ~/ 4) ?? 0;
    if (fixedBank(base, snap.bank)) semi = 0;
    next = next.put(
      KickEdit(pos, snap: snap, semi: semi, auto: semi, gen: true),
    );
  }

  // The first kick at or after [pos] in the target; its end where there is
  // none in the bars that follow on.
  final starts = [
    for (final e in figures.entries)
      if (wrote.contains(e.key))
        for (final n in e.value) 4.0 * e.key + n.at,
  ]..sort();
  for (final b in target) {
    for (final n in figures[b] ?? const <_Note>[]) {
      final pos = 4.0 * b + n.at;
      if (!n.long) {
        put(pos, 0, n);
        continue;
      }
      // A long one rings to the next kick at the most, not into bars that
      // are not written here, and is struck again where the song moves on.
      var end = pos + n.beats;
      for (final s in starts) {
        if (s > pos + 0.05) {
          end = math.min(end, s);
          break;
        }
      }
      for (var c = b + 1; 4.0 * c < end - 0.01; c++) {
        if (!wrote.contains(c)) end = 4.0 * c;
      }
      var at = pos;
      var note = _noteOf(a, sounds, b, n);
      for (var c = b + 1; 4.0 * c < end - 0.4; c++) {
        final now = _noteOf(a, sounds, c, n);
        if (now == note ||
            (n.high ?? high ?? HighTone.none) != HighTone.none &&
                kickFit(a, c, _pc(a.key.root + note)) >= kRingOnFit) {
          continue;
        }
        put(at, _long(4.0 * c - at), n);
        at = 4.0 * c;
        note = now;
      }
      put(at, _long(end - at), n);
    }
  }
  return RecreatedKicks(
    next.withOwned({...next.owned, ...wrote.difference(over)}),
    wrote,
  );
}

/// A long kick's length, or 0 where there is only room for a short one.
double _long(double beats) => beats > 0.5 ? beats : 0;

int _noteOf(Analysis a, _Sounds s, int bar, _Note n) {
  final step = s.stepOf(bar);
  return _pc(step + _semiOf(_steps(a, bar, step), n.deg, n.off));
}

/// Eight bars from phrase [ph]: it comes back again and again, and [how] far
/// each return goes from what was played. [own]: the style's kicks of a bar.
/// [turnAt]: the last bar that is written, with the turn into what comes next.
/// [few]: only a few bars are, so one more of them changes (every press has to
/// give other kicks).
List<_Note> _eightBars(
  KickPhrase ph,
  RecreateHow how,
  math.Random rnd,
  List<_Note> Function(int bar) own, {
  int lead = 0,
  int turnAt = 7,
  bool few = false,
}) {
  final out = <_Note>[];
  // Bar [b] of the eight, as it was played.
  List<_Note> played(int b) => ph._bar((b - lead) % ph.bars);

  // (Also what a longer note of the bar before still holds: nothing strikes
  // there, on purpose.)
  if (how == RecreateHow.exact) {
    for (var b = 0; b < 8; b++) {
      out.addAll(played(b).map((x) => x.moved(4.0 * b)));
    }
    return out;
  }
  final held = ph.held;
  // The eight bars in pairs: as played, a small answer, as played, the turn
  // into what comes next.
  for (var b = 0; b < 8; b++) {
    var bar = played(b);
    final pair = b ~/ 2, last = b.isOdd;
    final free = how == RecreateHow.free;
    final wild = b == turnAt
        ? (free ? 2 : 1)
        : switch (pair) {
            0 => 0,
            1 => free ? 2 : (last ? 1 : 0),
            2 => free ? 1 : 0,
            _ => free ? 2 : (last ? 1 : 0),
          };
    final times = few && b == turnAt - 2 ? math.max(1, wild) : wild;
    for (var i = 0; i < times; i++) {
      bar = _vary(bar, rnd, held: held, bold: free);
    }
    // (The kicks it goes over have turns of their own.)
    if (ph.along) {
      out.addAll(bar.map((x) => x.moved(4.0 * b)));
      continue;
    }
    // The turn at the end of the eight: the last beats are the style's own
    // fill, or the phrase itself, faster.
    if (b == turnAt) bar = _turn(bar, own(b), rnd, bold: free);
    // A part (and its second half) starts with a kick.
    if ((b == 0 || b == 4) && !bar.any((x) => x.at < 0.3)) {
      final prev = out.isEmpty ? null : out.last;
      if (prev == null || prev.at + prev.beats <= 4.0 * b + 0.01) {
        final next = bar.isEmpty ? 4.0 : bar.first.at;
        bar = [_Note(0, held && next >= 1 ? math.min(next, 2.0) : 0), ...bar];
      }
    }
    out.addAll(bar.map((x) => x.moved(4.0 * b)));
  }
  return out;
}

/// One small change to a bar: what it is made of stays recognisable, and a
/// single kick has some too.
List<_Note> _vary(
  List<_Note> bar,
  math.Random rnd, {
  required bool held,
  required bool bold,
}) {
  if (bar.isEmpty) return bar;
  final out = [...bar];
  // The room from note [i] to the next one.
  double room(int i) => (i + 1 < out.length ? out[i + 1].at : 4.0) - out[i].at;
  final ways = <bool Function()>[
    // A long one struck again half way.
    () {
      final i = _pick(rnd, out, (i) => out[i].beats >= 1.5);
      if (i == null) return false;
      // (Mostly half way.)
      final x = out[i], at = const [0.5, 0.5, 0.25, 0.75][rnd.nextInt(4)];
      final half = math.max(1.0, (x.beats * at * 2).round() / 2);
      if (half > x.beats - 0.5) return false;
      out[i] = x.as(beats: _long(half));
      out.insert(i + 1, x.as(at: x.at + half, beats: _long(x.beats - half)));
      return true;
    },
    // A short one with nothing after it held on.
    () {
      if (!held) return false;
      final i = _pick(rnd, out, (i) => !out[i].long && room(i) >= 1);
      if (i == null) return false;
      out[i] = out[i].as(beats: math.min(room(i) - 0.25, 2));
      return true;
    },
    // Another note of the chord: the fifth, or the third.
    () {
      final i = _pick(rnd, out, (i) => out[i].at > 0.3);
      if (i == null) return false;
      const to = [4, 2, -3, 0];
      final d = to[rnd.nextInt(bold ? to.length : 2)];
      out[i] = out[i].as(deg: out[i].deg == d ? 0 : d);
      return true;
    },
    // A kick more, before one of the others.
    () {
      final i = _pick(rnd, out, (i) => !out[i].long && room(i) >= 1);
      if (i == null) return false;
      final most = math.min(3, (room(i) * 2).round() - 1);
      final back = 0.5 * (1 + rnd.nextInt(math.max(1, most)));
      out.insert(i + 1, _Note(out[i].at + room(i) - back, 0, out[i].deg));
      return true;
    },
    // The halves of the bar change places.
    if (bold)
      () {
        if (out.any((x) => x.at < 2 && x.at + x.beats > 2.01)) return false;
        final a = [
          for (final x in out)
            if (x.at < 2) x.moved(2),
        ];
        final b = [
          for (final x in out)
            if (x.at >= 2) x.moved(-2),
        ];
        if (a.isEmpty || b.isEmpty) return false;
        out
          ..clear()
          ..addAll([...b, ...a]);
        return true;
      },
    // One kick less, off the beat.
    if (bold)
      () {
        if (out.length < 4) return false;
        final i = _pick(
          rnd,
          out,
          (i) => i > 0 && (out[i].at - out[i].at.round()).abs() > 0.1,
        );
        if (i == null) return false;
        out.removeAt(i);
        return true;
      },
  ];
  // The first of them that this bar has room for.
  ways.shuffle(rnd);
  for (final w in ways) {
    if (w()) break;
  }
  return out;
}

int? _pick(math.Random rnd, List<_Note> of, bool Function(int i) ok) {
  final i = [
    for (var i = 0; i < of.length; i++)
      if (ok(i)) i,
  ];
  return i.isEmpty ? null : i[rnd.nextInt(i.length)];
}

/// The end of eight bars: [bar] up to its third beat, then the style's own
/// kicks there ([own]) or the phrase's last kicks once more, twice as near.
List<_Note> _turn(
  List<_Note> bar,
  List<_Note> own,
  math.Random rnd, {
  required bool bold,
}) {
  final from = bold && rnd.nextBool() ? 2.0 : 3.0;
  final head = [
    for (final x in bar)
      if (x.at < from - 0.05)
        x.long && x.at + x.beats > from ? x.as(beats: _long(from - x.at)) : x,
  ];
  final fill = [
    for (final x in own)
      if (x.at >= from - 0.05) x,
  ];
  if (fill.length >= 2 && rnd.nextDouble() < 0.6) return [...head, ...fill];
  final deg = bar.isEmpty ? 0 : bar.last.deg;
  final step = rnd.nextBool() ? 0.5 : 0.25;
  return [
    ...head,
    for (var t = from; t < 3.99; t += t < 3.5 ? 0.5 : step)
      _Note(t, 0, t >= 3.5 ? deg : 0),
  ];
}
