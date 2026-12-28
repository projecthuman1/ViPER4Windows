// Regenerate for the Zaagify editor: new kicks for some bars that follow
// the kicks the user kept. The planner's own ideas for those bars (the
// plan with new dice) are the material; per bar the one that fits the kept
// kicks best is taken (their key, or a near one: the same, its relative,
// a neighbour; their rhythm and how many kicks there are), the bad kicks'
// notes are avoided, and notes off that key move to the nearest one in it.
// "Follow exactly" copies the kept bars' figure instead, moved to each
// bar's chord. Everything comes back as kick edits ([KickEdits]), so the
// render plays exactly what the editor shows.

import 'dart:math' as math;

import 'zaag_analysis.dart';
import 'zaag_high.dart' show HighTone;
import 'zaag_kick_edits.dart';
import 'zaag_key.dart' show majorSteps, minorSteps;
import 'zaag_long_kick.dart' show kLongestHoldBeats, kRingOnFit;
import 'zaag_melody.dart' show kickFit;
import 'zaag_render.dart' show KickHit, ZaagPlan;

/// A kick of a plan as the editor reads it.
class PlanKick {
  final int index; // in [ZaagPlan.hits]
  final double pos; // beats from the first downbeat
  final KickHit hit; // as it plays
  final KickHit planned; // as planned (see [ZaagPlan.planned])
  /// One that takes no notes but that of its bar ([KickFlavor.keepsPitch]).
  final bool keeps;
  const PlanKick(
    this.index,
    this.pos,
    this.hit,
    this.planned, {
    this.keeps = false,
  });

  int get tick => tickOf(pos);
  int get bar => (pos / 4).floor();
  int get block => (pos / 16).floor();

  /// Semitones from the song's root to its note, without the parts' pitch
  /// (the kick's own semitones included).
  int get rel => planned.step + planned.rise + planned.shift;

  /// Where it is drawn, semitones from the song's root with everything on it:
  /// the note it plays.
  int get at => hit.step + hit.rise + hit.shift;
}

/// Whether the kick on bank [bank] of [p] keeps its pitch, whatever key is
/// played for it and whatever note would fit ([KickFlavor.keepsPitch]).
bool fixedBank(ZaagPlan p, int bank) => p.flavors[bank]?.keepsPitch ?? false;

/// Another tone of the kick on [bank] of [p]: what a kick that has only one
/// pitch is replaced by.
int otherTone(ZaagPlan p, int bank) {
  final f = p.flavors[bank];
  final own = [
    for (final e in p.flavors.entries)
      if (identical(e.value, f)) e.key,
  ]..sort();
  return own.isEmpty ? bank : own[(own.indexOf(bank) + 1) % own.length];
}

/// [s] in another tone of its kick. (The tones of a kick of the user's are
/// other kicks: it stays the one it is.)
KickSnap _onOther(ZaagPlan p, KickSnap s) =>
    s.own != null ? s : s.withBank(otherTone(p, s.bank));

/// The kicks of [p] with their positions (sorted by time, as the plan).
List<PlanKick> planKicksOf(ZaagPlan p, Analysis a) {
  final planned = p.planned.length == p.hits.length ? p.planned : p.hits;
  return [
    for (var i = 0; i < p.hits.length; i++)
      PlanKick(
        i,
        kickPosOf(a, p.hits[i].t),
        p.hits[i],
        planned[i],
        keeps: fixedBank(p, p.hits[i].bank),
      ),
  ];
}

/// Whether a long kick of a bar before [bar] rings into it ([byBar]: a
/// plan's kicks): a bar of its own that plays, with no kick in it.
bool ringsInto(Map<int, List<PlanKick>> byBar, int bar) {
  for (var b = bar - 1; b >= bar - kLongestHoldBeats ~/ 4; b--) {
    final ks = byBar[b];
    if (ks == null || ks.isEmpty) continue;
    final h = ks.last.planned.hold;
    return h != null && ks.last.pos + h.beats > 4 * bar + 0.01;
  }
  return false;
}

int _pc(int x) => (x % 12 + 12) % 12;

/// [x] semitones folded into -6..+5 (a step from the song's root).
int foldStep(int x) => _pc(x + 6) - 6;

/// The notes of a key's scale (pitch classes).
Set<int> scaleOf(int root, bool minor) => {
  for (final s in minor ? minorSteps : majorSteps) _pc(root + s),
};

/// The key the guide notes [pcs] play in, near [near] (the song's key in
/// that bar): the key whose scale holds most of them, where the same key
/// wins a tie, then its relative major / minor, then a neighbour on the
/// circle of fifths, then the parallel key; any other key only when it
/// holds clearly more.
SongKey guideKey(Iterable<int> pcs, SongKey near) {
  final notes = [for (final p in pcs) _pc(p)];
  if (notes.isEmpty) return near;
  final rel = near.minor ? _pc(near.root + 3) : _pc(near.root + 9);
  double cost(int root, bool minor) {
    if (root == near.root && minor == near.minor) return 0;
    if (root == rel && minor != near.minor) return 0.05;
    if (minor == near.minor &&
        (root == _pc(near.root + 7) || root == _pc(near.root + 5))) {
      return 0.6;
    }
    if (root == near.root) return 0.8;
    return 2.0;
  }

  var best = near;
  var bestScore = double.negativeInfinity;
  for (final minor in [near.minor, !near.minor]) {
    for (var r = 0; r < 12; r++) {
      final root = _pc(near.root + r);
      final sc = scaleOf(root, minor);
      final fit = notes.where(sc.contains).length;
      final s = fit - cost(root, minor);
      if (s > bestScore + 1e-9) {
        bestScore = s;
        best = SongKey(root, minor, near.confidence);
      }
    }
  }
  return best;
}

/// The bar's note as the plan plays it: the most common step of its
/// kicks that play the bar's note (no climb), else of any of its kicks;
/// null for a bar without kicks.
int? barStep(List<PlanKick> kicks) {
  if (kicks.isEmpty) return null;
  int most(Iterable<PlanKick> ks) {
    final n = <int, int>{};
    for (final k in ks) {
      n[k.planned.step] = (n[k.planned.step] ?? 0) + 1;
    }
    var best = 0, c = -1;
    for (final e in n.entries) {
      if (e.value > c || (e.value == c && e.key.abs() < best.abs())) {
        best = e.key;
        c = e.value;
      }
    }
    return best;
  }

  final plain = kicks.where((k) => k.planned.rise == 0);
  return most(plain.isEmpty ? kicks : plain);
}

/// Kicks whose note clashes with the key of their bar ([Analysis.keyAt]):
/// not in its scale, and not the bar's own note or its fifth (the chords
/// the kicks follow may borrow a note).
List<PlanKick> offKeyKicks(Analysis a, List<PlanKick> kicks) {
  final byBar = <int, List<PlanKick>>{};
  for (final k in kicks) {
    (byBar[k.bar] ??= []).add(k);
  }
  final out = <PlanKick>[];
  for (final e in byBar.entries) {
    final key = a.keyAt(e.key.clamp(0, math.max(0, a.bars - 1)));
    final sc = scaleOf(key.root, key.minor);
    final root = barStep(e.value);
    for (final k in e.value) {
      if (k.keeps) continue; // (it has no note to be off)
      final pc = _pc(a.key.root + k.rel);
      if (sc.contains(pc)) continue;
      if (root != null &&
          (pc == _pc(a.key.root + root) || pc == _pc(a.key.root + root + 7))) {
        continue;
      }
      out.add(k);
    }
  }
  out.sort((x, y) => x.index.compareTo(y.index));
  return out;
}

/// One kick of a bar's figure: where it plays in the bar (beats), its
/// sound and its own semitones.
class _Fig {
  final double at;
  final KickSnap snap;
  final int semi;
  const _Fig(this.at, this.snap, this.semi);
  int get rel => snap.step + snap.rise + semi;
  int get tick => tickOf(at);
}

List<_Fig> _figOf(List<PlanKick> ks, int bar) => [
  for (final k in ks)
    _Fig(k.pos - 4 * bar, KickSnap.of(k.planned), k.planned.shift),
];

/// The long kick that rings on into [bar] from a bar before it ([byBar]: a
/// plan's kicks), as one struck there, and how long it rings on (to the
/// bar's first kick); null where none does.
(_Fig, double)? _rungOver(Map<int, List<PlanKick>> byBar, int bar) {
  for (var b = bar - 1; b >= bar - kLongestHoldBeats ~/ 4; b--) {
    final ks = byBar[b];
    if (ks == null || ks.isEmpty) continue;
    final k = ks.last, h = k.planned.hold;
    if (h == null) return null;
    final own = byBar[bar]?.firstOrNull?.pos ?? double.infinity;
    final left = math.min(k.pos + h.beats, own) - 4 * bar;
    return left < 0.45
        ? null
        : (_Fig(0, KickSnap.of(k.planned), k.planned.shift), left);
  }
  return null;
}

String _sig(List<_Fig> f) => [
  for (final x in f)
    '${x.tick}:${x.rel}:${x.snap.bank}'
        '${x.snap.hold == null ? '' : ':${x.snap.hold!.toJson()}'}',
].join(',');

/// What Regenerate made: the new kick edits and how many bars changed.
class RegenResult {
  final KickEdits kicks;
  final int bars; // bars it wrote
  final int changed; // of those, bars that sound different now
  final int fixed; // bad kicks replaced
  const RegenResult(this.kicks, this.bars, this.changed, this.fixed);
}

/// New kicks for [bars] (song bars) of [plan]: the bars' kicks come from
/// [ideas] (the planner's other ideas for them: plans with new dice and
/// the user's kicks), picked and adjusted as the file's header says.
/// Locked kicks ([KickEdit.locked]) and deleted spots stay as the user
/// left them; bad marks in [bars] are used up. Nothing outside [bars]
/// changes.
///
/// [guides]: the kicks to follow (default: the locked ones in [bars], else
/// every locked one in the song). [exact]: copy the guides' bars instead
/// (repeated over each run of [bars], moved to each bar's note). [plain]:
/// the bars nothing is copied to (DJ mode's mixable intro and outro).
RegenResult regenerateKicks({
  required Analysis a,
  required ZaagPlan plan,
  required List<ZaagPlan> ideas,
  required KickEdits edits,
  required Set<int> bars,
  bool exact = false,
  int seed = 0,
  List<PlanKick>? guides,
  Set<int> plain = const {},
}) {
  final rnd = math.Random(seed);
  final now = planKicksOf(plan, a);
  final byBar = <int, List<PlanKick>>{};
  for (final k in now) {
    (byBar[k.bar] ??= []).add(k);
  }
  final ideaBars = [
    for (final p in ideas)
      () {
        final m = <int, List<PlanKick>>{};
        for (final k in planKicksOf(p, a)) {
          (m[k.bar] ??= []).add(k);
        }
        return m;
      }(),
  ];
  // Only bars that have kicks now, in blocks with kicks (not a build's).
  bool blockOn(int bar) {
    final on = plan.blockOn;
    final b = bar ~/ 4;
    return on.isEmpty || (b >= 0 && b < on.length && on[b]);
  }

  final target = bars
      .where(
        (b) =>
            ((byBar[b] ?? const []).isNotEmpty || ringsInto(byBar, b)) &&
            blockOn(b),
      )
      .toSet();

  // The guides: their notes and the bars they sit in.
  final List<({int bar, int rel})> g;
  if (guides != null) {
    g = [for (final k in guides) (bar: k.bar, rel: k.rel)];
  } else {
    final locked = edits.hits.values.where((e) => e.guide).toList();
    final inside = locked.where((e) => target.contains(e.bar)).toList();
    g = [
      for (final e in inside.isNotEmpty ? inside : locked)
        (bar: e.bar, rel: e.snap!.note + e.semi),
    ];
  }
  final guideBars = {for (final x in g) x.bar}.toList()..sort();
  final guidePcs = [for (final x in g) _pc(a.key.root + x.rel)];
  // The guides' bars as figures (rhythm and, for exact, what is copied),
  // with the bars their long kicks ring on over: nothing is struck there.
  final guideFigs = <int, List<_Fig>>{};
  for (final b in guideBars) {
    if ((byBar[b] ?? const []).isEmpty) continue;
    guideFigs[b] = _figOf(byBar[b]!, b);
    for (var c = b + 1; !byBar.containsKey(c) && ringsInto(byBar, c); c++) {
      guideFigs[c] = const [];
    }
  }
  final phrase = guideFigs.keys.take(8).toList();
  final struck = guideFigs.values.where((f) => f.isNotEmpty);
  final guideDensity = struck.isEmpty
      ? 0.0
      : struck.map((f) => f.length).reduce((x, y) => x + y) / struck.length;

  // The key to keep to in a bar.
  final keyCache = <String, Set<int>>{};
  Set<int> allowed(int bar, int? step) {
    final near = a.keyAt(bar.clamp(0, math.max(0, a.bars - 1)));
    final k = guidePcs.isEmpty ? near : guideKey(guidePcs, near);
    final sc = keyCache.putIfAbsent(
      '${k.root}${k.minor}',
      () => scaleOf(k.root, k.minor),
    );
    return {...sc, if (step != null) _pc(a.key.root + step)};
  }

  // What the user fixed in place, per tick: locked kicks and deleted spots.
  final lockedTicks = [
    for (final e in edits.hits.values)
      if (e.guide) e.tick,
  ];
  final deletedTicks = {
    for (final e in edits.hits.values)
      if (e.deleted) e.tick,
  };
  // A new kick never lands on (or within a 16th of) a kept one, nor where
  // the user deleted one.
  bool fixedNear(int t) =>
      deletedTicks.contains(t) ||
      lockedTicks.any((l) => (l - t).abs() < kTicksPerBeat ~/ 4);
  final bad = {
    for (final e in edits.hits.values)
      if (e.mark == KickMark.bad && !e.deleted) e.tick: e,
  };
  // The bad kicks' notes as they play now.
  final badRel = <int, int>{
    for (final k in now)
      if (bad.containsKey(k.tick)) k.tick: k.rel,
  };

  // Runs of consecutive target bars (a copied phrase starts at each).
  final sorted = target.toList()..sort();
  final runStart = <int, int>{};
  for (var i = 0; i < sorted.length; i++) {
    final b = sorted[i];
    runStart[b] = i > 0 && sorted[i - 1] == b - 1
        ? runStart[sorted[i - 1]]!
        : b;
  }

  // What each bar gets.
  final picks = <int, List<_Fig>>{};
  // Where the kicks rest (beats from the song's first bar).
  final rests = [
    for (final p in plan.pauses)
      if (p.cutKicks) (kickPosOf(a, p.start), kickPosOf(a, p.end)),
  ];
  // A long kick stops where the kicks rest or the song moves to another
  // note, and is struck again after that, up to the next kick there (one
  // that sings high rings on over the notes it fits, as the planner has it:
  // see [kRingOnFit]). (Places in beats from bar [b].)
  List<_Fig> fitted(_Fig x, int b) {
    final h = x.snap.hold;
    if (h == null) return [x];
    final notes = plan.barNotes, sings = h.high != HighTone.none;
    final from = 4.0 * b + x.at, to = from + h.beats;
    var stop = to, on = to;
    for (var c = b + 1; 4.0 * c < to - 0.01; c++) {
      if (c >= notes.length || notes[c] == notes[b]) continue;
      if (sings && kickFit(a, c, _pc(a.key.root + x.rel)) >= kRingOnFit) {
        continue;
      }
      stop = on = 4.0 * c;
      break;
    }
    for (final (s, e) in rests) {
      if (s > from + 0.01 && s < stop - 0.01) {
        stop = s;
        on = e;
      }
    }
    if (stop > to - 0.01) return [x];
    // (A rest cuts it short by itself: it stays as long as it is, for where
    // it is copied to next.)
    final now = on > stop
        ? x
        : _Fig(x.at, x.snap.withHold(h.copyWith(beats: stop - from)), x.semi);
    final c = ((on + 0.01) / 4).floor(), at = on - 4.0 * c;
    final left = [
      to - on,
      for (final f in picks[c] ?? const <_Fig>[])
        if (f.at > at - 0.01) f.at - at,
    ].reduce(math.min);
    if (left < 0.45 || !target.contains(c)) return [now];
    final step = math.max(b, c) < notes.length ? notes[c] - notes[b] : 0;
    final again = _Fig(
      at,
      x.snap
          .withStep(foldStep(x.snap.step + step))
          .withHold(left < 1.5 ? null : h.copyWith(beats: left, at: 0)),
      x.semi,
    );
    return [
      now,
      for (final f in fitted(again, c))
        _Fig(4.0 * (c - b) + f.at, f.snap, f.semi),
    ];
  }

  var next = edits;
  // In the target only kept kicks and deleted spots stay: bad marks are
  // used up, and earlier Regenerate kicks and unkept edits are replaced.
  for (final e in edits.hits.values) {
    if (!target.contains(e.bar)) continue;
    if (!e.locked && !e.deleted) next = next.remove(e.tick);
  }
  final owned = {...edits.owned, ...target};
  var changed = 0, fixed = 0;

  // The note of bar [b]: the one the song is on, where a kick plays it (the
  // bar may end on more kicks that lead to the next note) or a long kick
  // rings on over all of it; else its kicks'.
  int? noteOf(int b) {
    final kicks = byBar[b] ?? const <PlanKick>[];
    final song = b < plan.barNotes.length
        ? foldStep(plan.barNotes[b] - a.key.root)
        : null;
    return kicks.isEmpty ||
            kicks.any(
              (k) => k.planned.rise == 0 && foldStep(k.planned.step) == song,
            )
        ? song
        : barStep(kicks);
  }

  // The guides' figure moved to bar [b]'s note, with the long kick that
  // rings on into it (null: no guides, or [b] is one of their bars). Where a
  // stop takes kicks out of it, those of the bar it answers play: the song
  // goes on where it is copied to.
  (List<_Fig>, (_Fig, double)?)? copiedFor(int b, int? step) {
    if (phrase.isEmpty || phrase.contains(b) || plain.contains(b)) return null;
    (List<_Fig>, (_Fig, double)?) from(int gb) {
      final gs = noteOf(gb);
      final d = step == null || gs == null ? 0 : step - gs;
      _Fig moved(_Fig f) =>
          _Fig(f.at, f.snap.withStep(foldStep(f.snap.step + d)), f.semi);
      final over = _rungOver(byBar, gb);
      return (
        [for (final f in guideFigs[gb]!) moved(f)],
        over == null ? null : (moved(over.$1), over.$2),
      );
    }

    // The stops in bar [g] (beats from its start).
    List<(double, double)> stops(int g) => [
      for (final (s, e) in rests)
        if (s < 4 * g + 3.99 && e > 4 * g + 0.01) (s - 4 * g, e - 4 * g),
    ];
    final gb = phrase[(b - runStart[b]!) % phrase.length];
    final (figs, over) = from(gb);
    for (final (s, e) in stops(gb)) {
      // (Not where a long one from before it rings on.)
      final at = math.max(0.0, s) + 0.01;
      if ((over?.$2 ?? 0) > at ||
          figs.any((f) => f.at < at && f.at + (f.snap.hold?.beats ?? 0) > at)) {
        continue;
      }
      final answers = [4, 8, 2, 1]
          .map((back) => gb - back)
          .where((g) => (guideFigs[g] ?? const []).isNotEmpty)
          .where((g) => stops(g).isEmpty)
          .firstOrNull;
      if (answers == null) continue;
      figs.addAll(
        from(answers).$1.where((f) => f.at > s - 0.01 && f.at < e - 0.01),
      );
    }
    return (figs..sort((x, y) => x.at.compareTo(y.at)), over);
  }

  // How well figure [f] fits bar [b] (higher is better).
  double score(int b, List<_Fig>? f, Set<int> ok, int curLen, String curSig) {
    if (f == null) return -3;
    // (A long kick rings on over it.)
    if (f.isEmpty) return _sig(f) == curSig ? 0.5 : 1.5;
    var s = 0.0;
    final fit = f.where((x) => ok.contains(_pc(a.key.root + x.rel)));
    s += 2.0 * fit.length / f.length;
    if (guideFigs.isNotEmpty) {
      final ticks = {for (final x in f) x.tick};
      var sim = 0.0;
      for (final gf in guideFigs.values) {
        final gt = {for (final x in gf) x.tick};
        final uni = ticks.union(gt).length;
        sim = math.max(sim, uni == 0 ? 0 : ticks.intersection(gt).length / uni);
      }
      s += 1.2 * sim;
      s -= 0.8 * (f.length - guideDensity).abs() / math.max(1, guideDensity);
    } else {
      s -= 0.5 * (f.length - curLen).abs() / math.max(1, curLen);
    }
    for (final e in bad.entries) {
      if ((e.value.pos / 4).floor() != b) continue;
      final at = f.where((x) => tickOf(4 * b + x.at) == e.key);
      if (at.isEmpty) {
        s += 0.1;
      } else if (badRel[e.key] != null &&
          _pc(at.first.rel) == _pc(badRel[e.key]!)) {
        s -= 1.0;
      } else {
        s += 0.3;
      }
    }
    if (_sig(f) == curSig) s -= 1.5;
    return s;
  }

  // Per block (a riff or fill can run over its bars), the source that fits
  // its target bars best: the kicks there now, one of the planner's other
  // ideas, or (leaning) the guides' figure.
  final groups = <int, List<int>>{};
  for (final b in sorted) {
    (groups[b ~/ 4] ??= []).add(b);
  }
  final fits = <int, ({int? step, Set<int> ok})>{};
  // The long kicks the picked bars count on from before them.
  final overs = <int, (_Fig, double)?>{};
  for (final group in groups.values) {
    final info = {
      for (final b in group)
        b: () {
          final cur = byBar[b] ?? const <PlanKick>[];
          final step = noteOf(b);
          final curFig = _figOf(cur, b);
          final ok = allowed(b, step);
          fits[b] = (step: step, ok: ok);
          return (
            step: step,
            ok: ok,
            cur: curFig,
            sig: _sig(curFig),
            len: cur.length,
            copied: copiedFor(b, step),
          );
        }(),
    };
    // The guides' figure, else what the bar has now.
    (List<_Fig>, (_Fig, double)?) guided(int b) =>
        info[b]!.copied ?? (info[b]!.cur, _rungOver(byBar, b));
    final Map<int, List<_Fig>> chosen;
    if (exact) {
      chosen = {for (final b in group) b: guided(b).$1};
      for (final b in group) {
        overs[b] = guided(b).$2;
      }
    } else {
      final sources =
          <(Map<int, List<_Fig>?>, double, (_Fig, double)? Function(int b))>[
            (
              {for (final b in group) b: info[b]!.cur},
              0,
              (b) => _rungOver(byBar, b),
            ),
            for (final m in ideaBars)
              (
                {
                  for (final b in group)
                    b: m[b] != null
                        ? _figOf(m[b]!, b)
                        : ringsInto(m, b)
                        ? const <_Fig>[]
                        : null,
                },
                0,
                (b) => _rungOver(m, b),
              ),
            if (phrase.isNotEmpty)
              (
                {for (final b in group) b: guided(b).$1},
                -0.4,
                (b) => guided(b).$2,
              ),
          ];
      var best = sources.first.$1;
      var bestS = double.negativeInfinity;
      for (final (figs, prior, over) in sources) {
        var s = rnd.nextDouble() * 0.35 * group.length;
        for (final b in group) {
          final i = info[b]!;
          s += prior + score(b, figs[b], i.ok, i.len, i.sig);
        }
        if (s > bestS) {
          bestS = s;
          best = figs;
          for (final b in group) {
            overs[b] = figs[b] == null ? _rungOver(byBar, b) : over(b);
          }
        }
      }
      // Notes off the key move to the nearest one in it (a semitone or
      // two); the bar's note always fits.
      _Fig inKey(_Fig x, int b) =>
          fixedBank(plan, x.snap.bank) ||
              info[b]!.ok.contains(_pc(a.key.root + x.rel))
          ? x
          : _Fig(
              x.at,
              x.snap,
              x.semi + _nearestIn(info[b]!.ok, a.key.root, x.rel),
            );
      chosen = {
        for (final b in group)
          b: [for (final x in best[b] ?? info[b]!.cur) inKey(x, b)],
      };
      for (final b in group) {
        final over = overs[b];
        if (over != null) overs[b] = (inKey(over.$1, b), over.$2);
      }
    }
    for (final b in group) {
      final i = info[b]!;
      // A bad kick's note is never played again on its spot.
      final pick = [
        for (final x in chosen[b]!)
          () {
            final t = tickOf(4 * b + x.at);
            final was = badRel[t];
            if (was == null) return x;
            fixed++;
            if (fixedBank(plan, x.snap.bank)) {
              return _Fig(x.at, _onOther(plan, x.snap), x.semi);
            }
            if (_pc(x.rel) != _pc(was)) return x;
            return _Fig(
              x.at,
              x.snap,
              x.semi + _otherNote(i.ok, a.key.root, x.rel, i.step),
            );
          }(),
      ];
      for (final t in badRel.keys) {
        if ((t / kTicksPerBeat / 4).floor() == b &&
            !pick.any((x) => tickOf(4 * b + x.at) == t)) {
          fixed++; // gone
        }
      }
      if (_sig(pick) != i.sig) changed++;
      picks[b] = pick;
    }
  }
  void put(_Fig x, int b) {
    for (final f in fitted(x, b)) {
      final pos = 4 * b + f.at, t = tickOf(pos);
      if (fixedNear(t)) continue;
      // (Nor is a bad kick's note where a long one is struck again.)
      final was = badRel[t], fit = fits[(pos / 4 + 1e-6).floor()];
      final own = fixedBank(plan, f.snap.bank);
      final semi = !own && was != null && fit != null && _pc(f.rel) == _pc(was)
          ? f.semi + _otherNote(fit.ok, a.key.root, f.rel, fit.step)
          : f.semi;
      next = next.put(
        KickEdit(
          pos,
          snap: f.snap,
          semi: semi,
          auto: own ? 0 : semi,
          gen: true,
        ),
      );
    }
  }

  for (final b in sorted) {
    for (final x in picks[b] ?? const <_Fig>[]) {
      put(x, b);
    }
  }
  // A bar that counts on a long kick from before it, where none rings on
  // into it now: struck again on its first beat.
  for (final b in sorted) {
    final (x, left) = overs[b] ?? (null, 0.0);
    if (x == null) continue;
    // (How far the last kick before the bar rings on into it, and where its
    // own first one is.)
    var at = double.negativeInfinity, rings = 0.0, first = 4.0;
    void see(double pos, KickSnap? s, KickHit? h) {
      if (pos > 4 * b - 0.01) {
        first = math.min(first, pos - 4 * b);
      } else if (pos > at) {
        at = pos;
        rings = pos + ((s?.hold ?? h?.hold)?.beats ?? 0) - 4 * b;
      }
    }

    for (final e in next.hits.values) {
      if (target.contains(e.bar) && !e.deleted) see(e.pos, e.snap, null);
    }
    for (final e in byBar.entries) {
      if (target.contains(e.key)) continue;
      for (final k in e.value) {
        see(k.pos, null, k.planned);
      }
    }
    final long = first < 4 ? math.min(left, first) : left;
    if (long < 0.45 || rings > math.min(long, 4) - 0.45) continue;
    final h = x.snap.hold!;
    put(
      _Fig(
        0,
        x.snap.withHold(long < 1.5 ? null : h.copyWith(beats: long)),
        x.semi,
      ),
      b,
    );
  }
  return RegenResult(next.withOwned(owned), sorted.length, changed, fixed);
}

/// Semitones (-2..+2, never 0 unless it already fits) that move note
/// [rel] into [ok]; the smaller move first, down on a tie.
int _nearestIn(Set<int> ok, int keyRoot, int rel) {
  for (final d in const [-1, 1, -2, 2, -3, 3]) {
    if (ok.contains(_pc(keyRoot + rel + d))) return d;
  }
  return 0;
}

/// Semitones that move [rel] to another note in [ok] (not its own pitch
/// class): the bar's note, else its fifth, else the nearest; within a
/// fifth either way.
int _otherNote(Set<int> ok, int keyRoot, int rel, int? step) {
  final own = _pc(rel);
  int? toward(int target) {
    for (final d in const [-5, -4, -3, -2, -1, 1, 2, 3, 4, 5]) {
      if (_pc(rel + d) == _pc(target)) return d;
    }
    return null;
  }

  if (step != null && _pc(step) != own) {
    final d = toward(step);
    if (d != null) return d;
  }
  if (step != null && _pc(step + 7) != own) {
    final d = toward(step + 7);
    if (d != null) return d;
  }
  for (final d in const [-1, 1, -2, 2, -3, 3, -4, 4, -5, 5]) {
    if (ok.contains(_pc(keyRoot + rel + d))) return d;
  }
  return 2;
}

/// New notes for the bad kicks only (everything else stays): each takes
/// a note of the guides' key (see [regenerateKicks]) other than its own,
/// the bar's note or its fifth first. Returns null when no kick is marked
/// bad in [plan].
RegenResult? replaceBadKicks({
  required Analysis a,
  required ZaagPlan plan,
  required KickEdits edits,
  Iterable<PlanKick>? only,
}) {
  final now = planKicksOf(plan, a);
  final byBar = <int, List<PlanKick>>{};
  for (final k in now) {
    (byBar[k.bar] ??= []).add(k);
  }
  final onlyTicks = only == null ? null : {for (final k in only) k.tick};
  final bad = [
    for (final k in now)
      if (onlyTicks != null
          ? onlyTicks.contains(k.tick)
          : edits.at(k.tick)?.mark == KickMark.bad)
        k,
  ];
  if (bad.isEmpty) return null;
  final guidePcs = [
    for (final e in edits.hits.values)
      if (e.guide) _pc(a.key.root + e.snap!.note + e.semi),
  ];
  var next = edits;
  final bars = <int>{};
  for (final k in bad) {
    final near = a.keyAt(k.bar.clamp(0, math.max(0, a.bars - 1)));
    final key = guidePcs.isEmpty ? near : guideKey(guidePcs, near);
    final step = barStep(byBar[k.bar]!);
    final ok = {
      ...scaleOf(key.root, key.minor),
      if (step != null) _pc(a.key.root + step),
    };
    // A note in the key still gets another one (the user called it bad);
    // one off the key the nearest in it.
    var d = ok.contains(_pc(a.key.root + k.rel))
        ? 0
        : _nearestIn(ok, a.key.root, k.rel);
    if (d == 0) d = _otherNote(ok, a.key.root, k.rel, step);
    final e = edits.at(k.tick);
    var snap = e?.snap ?? KickSnap.of(k.planned);
    if (k.keeps) {
      d = 0;
      snap = _onOther(plan, snap);
    }
    next = next.put(
      KickEdit(
        k.pos,
        snap: snap,
        semi: k.planned.shift + d,
        // (What a plan gave it as well: a run that steps up.)
        auto: k.keeps ? 0 : (e?.snap == null ? k.planned.shift : e!.auto) + d,
        from: e?.from,
        added: (e?.take ?? 0) > 0,
        take: e?.take ?? 0,
        gen: !(e?.locked ?? false),
        mark: e != null && e.locked && e.mark == KickMark.keep
            ? KickMark.keep
            : KickMark.none,
      ),
    );
    bars.add(k.bar);
  }
  return RegenResult(next, bars.length, bars.length, bad.length);
}
