// The magic tools of the Zaagify editor: one press changes the picked drop (or
// bars, or else the drop at the playhead) in a way the user can name: harder,
// calmer, a little different, no gaps, the same in every drop, all the rest
// done. They only touch what the user left to the app: kept, added and deleted
// kicks and what was played on the keyboard stay. Every press is one Undo step.

part of 'zaag_editor_controller.dart';

enum MagicTool {
  finish,
  newIdea,
  smallChange,
  harder,
  calmer,
  fillGap,
  fixNotes,
  sameInAll,
}

/// The least and the most [ZaagMagic.makeCalmer] and [ZaagMagic.makeHarder]
/// turn a drop's kicks to, dB.
const _kCalmest = -5, _kHardest = 4;

extension ZaagMagic on ZaagEditorController {
  // ------------------------------------------------------- what they work on

  /// The drops the magic tools change: those picked (by blocks or by kicks),
  /// else the one at block [fallback].
  List<Part> _runsAt(int? fallback) {
    if (selection != null) return _selRuns;
    final at = {for (final k in selectedKicks) k.block};
    if (at.isEmpty && fallback != null && blocks > 0) {
      at.add(fallback.clamp(0, blocks - 1));
    }
    return [
      for (final p in parts)
        if (p.kicks && at.any((b) => b >= p.from && b < p.to)) p,
    ];
  }

  /// The bars of them that may change.
  Set<int> _freeBars(int? fallback) {
    final bars = regenBars(fallback: fallback);
    return bars.difference(edits.kicks.played).difference(_mixable(bars));
  }

  /// Why there are none.
  String? _whyNoBars(int? fallback) {
    if (!ready) return 'Make an edit first.';
    final all = regenBars(fallback: fallback);
    if (all.isEmpty) return 'Pick a drop first: there are no kicks here.';
    if (_freeBars(fallback).isNotEmpty) return null;
    return _mixable(all).isEmpty
        ? 'You played these kicks yourself, so they stay.'
        : 'DJ mode keeps the kicks plain here, to mix over.';
  }

  /// Whether kick [k] is the app's to change: not kept, and not played.
  bool _free(PlanKick k) {
    final e = editAt(k.tick);
    return e == null || !e.locked && e.take == 0;
  }

  /// The part [bar] is in, and its kick beats per beat of the song.
  double _stepIn(int bar) => 1 / _perBeatAt(kickTimeOf(a, 4.0 * bar) + 0.05);

  /// Every change [f] makes as one Undo step, what it changed lit up; whether
  /// it changed anything.
  bool _magic(void Function() f) {
    final was = jsonEncode(edits.toJson()), before = _barKeys();
    final redo = [..._redo];
    dragFrom(dragStart, f);
    if (jsonEncode(edits.toJson()) == was) {
      _redo
        ..clear()
        ..addAll(redo);
      return false;
    }
    final now = _barKeys();
    _flashBars({
      for (final b in {...before.keys, ...now.keys})
        if (before[b] != now[b]) b,
    });
    return true;
  }

  /// What the kicks of every bar play.
  Map<int, String> _barKeys() {
    final out = <int, String>{};
    for (final k in kicks) {
      final s = KickSnap.of(k.planned);
      out[k.bar] =
          '${out[k.bar] ?? ''}${k.tick}:${k.rel}:${s.toJson()}:'
          '${plan.partKickDb.isEmpty ? '' : runEdit(edits, k.block, k.block + 1).kickDb};';
    }
    return out;
  }

  void _tellThat(String s) {
    _say(s);
    _tell();
  }

  /// The bar's own note, steps from the song's root.
  int _noteAt(int bar) =>
      barStep(_byBar[bar] ?? const []) ??
      (bar < plan.barNotes.length
          ? foldStep(plan.barNotes[bar] - a.key.root)
          : 0);

  /// A short kick for [pos] like those around it, on the note of its bar.
  KickSnap? _shortAt(double pos, {int? step}) {
    final bar = (pos / 4 + 1e-6).floor();
    PlanKick? near;
    double far(PlanKick k) =>
        (k.pos - pos).abs() +
        (k.planned.hold == null ? 0 : 8) +
        (k.planned.rise == 0 ? 0 : 1);
    for (final k in kicks) {
      if (k.pos < pos - 16 || k.pos > pos + 16) continue;
      if (k.planned.hp > 0 || k.planned.lift || k.block >= blocks) {
        continue;
      }
      if (!plan.blockOn[k.block]) continue;
      if (near == null || far(k) < far(near)) near = k;
    }
    if (near == null) return null;
    final s = KickSnap.of(near.planned);
    return KickSnap(
      bank: s.bank,
      step: step ?? _noteAt(bar),
      gain: s.gain,
      duck: s.duck,
      lp: s.lp,
      gateFade: s.hold == null ? s.gateFade : kChokeFade,
      low: s.low,
      own: s.own,
    );
  }

  /// Whether nothing may be struck at [pos]: the kicks stop there, the edit is
  /// over, or the user took a kick out.
  bool _shut(double pos) {
    final t = kickTimeOf(a, pos), end = plan.endTime;
    if (end != null && t >= end - 0.01 || t >= a.duration - 0.05) return true;
    final tick = tickOf(pos);
    if (edits.kicks.played.contains((pos / 4 + 1e-3).floor())) return true;
    if (edits.kicks.hits.values.any(
      (e) => e.deleted && (e.tick - tick).abs() < 3,
    )) {
      return true;
    }
    return plan.pauses.any((p) => t >= p.start - 0.01 && t < p.end - 0.01);
  }

  /// The kick that sounds last before [pos], at it included.
  PlanKick? _before(double pos) {
    final i = firstKickAfter(kickTimeOf(a, pos) + 0.002);
    return i > 0 ? kicks[i - 1] : null;
  }

  // -------------------------------------------------------- harder and calmer

  /// The places of extra kicks in the 4-bar block [block], the first ones
  /// first: doubles into its lines, then into every bar's, then a roll.
  List<double> _extraSpots(int block) {
    final g = _stepIn(4 * block), h = g / 2, at = 16.0 * block;
    return [
      for (final x in [
        16 - h,
        8 - h,
        16 - g - h,
        8 - g - h,
        4 - h,
        12 - h,
        4 - g - h,
        12 - g - h,
        if (h / 2 * a.beatSec > 0.07) ...[16 - h / 2, 16 - h - h / 2],
      ])
        at + x,
    ];
  }

  Map<int, List<int>> _byBlock(Set<int> bars) {
    final out = <int, List<int>>{};
    for (final b in bars.toList()..sort()) {
      (out[b ~/ 4] ??= []).add(b);
    }
    return out;
  }

  /// The level of the drop block [block] is in, dB: how many steps harder it
  /// was made (under 0: calmer).
  double _stepsAt(int block) {
    final p = partAt(block);
    return p == null ? 0 : runEdit(edits, p.from, p.to).kickDb.toDouble();
  }

  /// [bars] with two more kicks in every four of them (null: no room left):
  /// where they were made calmer, those that went first.
  KickEdits? _denser(Set<int> bars) {
    var next = edits.kicks;
    final blocks = _byBlock(bars);
    final calmed = blocks.keys.any((b) => _stepsAt(b) < 0)
        ? planKicksOf(_ideas(bars, 0).first, a)
        : const <PlanKick>[];
    for (final MapEntry(key: block, value: here) in blocks.entries) {
      final g = _stepIn(4 * block);
      var n = 0;
      if (_stepsAt(block) < 0) {
        final was = [
          for (final k in calmed)
            if (here.contains(k.bar)) k,
        ];
        for (final k in _spare(block, was).reversed) {
          if (n == 2) break;
          final before = _before(k.pos);
          if (next.at(k.tick) != null || _shut(k.pos)) continue;
          if (before != null) {
            final h = before.planned.hold;
            if (k.pos - before.pos < g / 4 - 0.01) continue;
            if (h != null && before.pos + h.beats > k.pos + 0.05) continue;
          }
          final after = kicks.elementAtOrNull((before?.index ?? -1) + 1);
          if (after != null && after.pos - k.pos < g / 4 - 0.01) continue;
          next = next.put(
            KickEdit(
              k.pos,
              snap: KickSnap.of(k.planned),
              semi: k.planned.shift,
              auto: k.keeps ? 0 : k.planned.shift,
              gen: true,
              added: true,
            ),
          );
          n++;
        }
        // (None to put back: these only got softer, and get louder again.)
        if (n > 0 || _covers(partAt(block)!, bars)) continue;
      }
      for (final pos in _extraSpots(block)) {
        if (n == 2) break;
        if (!here.contains((pos / 4).floor()) || _shut(pos)) continue;
        final before = _before(pos);
        if (before == null || pos - before.pos < g / 4 - 0.01) continue;
        // (A long kick is one note: nothing is struck in the middle of it.)
        final hold = before.planned.hold;
        if (hold != null && before.pos + hold.beats > pos + 0.05) continue;
        final after = kicks.elementAtOrNull(before.index + 1);
        if (after != null && after.pos - pos < g / 4 - 0.01) continue;
        final s = _shortAt(pos);
        if (s == null) continue;
        next = next.put(KickEdit(pos, snap: s, gen: true, added: true));
        n++;
      }
      if (n > 0) continue;
      // Long kicks all the way: the one into the line stops for two short ones.
      final line = 4.0 * (here.last + 1);
      final k = _before(line - 0.01), hold = k?.planned.hold;
      if (k == null || hold == null || !_free(k) || _shut(line - g)) continue;
      final long = line - g - k.pos;
      final s = _shortAt(line - g);
      if (s == null || long < 1 || k.pos + hold.beats < line - g / 2) continue;
      final e = editAt(k.tick);
      next = next.put(
        (e ?? KickEdit(k.pos)).copyWith(
          snap: KickSnap.of(
            k.planned,
          ).withHold(hold.copyWith(beats: long, beatSec: a.beatSec)),
          semi: k.planned.shift,
          auto: _autoOf(k, e),
          gen: true,
        ),
      );
      for (final pos in [line - g, line - g / 2]) {
        next = next.put(KickEdit(pos, snap: s, gen: true, added: true));
      }
    }
    return identical(next, edits.kicks) ? null : next;
  }

  /// [bars] with two kicks less in every four of them (null: none to spare):
  /// first those [_denser] puts in, then others beside the beat, then the ones
  /// that lead into a line. The first of a bar and long ones stay.
  KickEdits? _sparser(Set<int> bars) {
    var next = edits.kicks;
    for (final MapEntry(key: block, value: here) in _byBlock(bars).entries) {
      // (Harder found no room for more kicks here, only for louder ones: those
      // get softer first.)
      final more = [
        for (final pos in _extraSpots(block))
          if (next.at(tickOf(pos)) case final e? when e.gen && e.added) e,
      ].length;
      if (_stepsAt(block) > (more + 1) ~/ 2) continue;
      final left = {for (final b in here) b: (_byBar[b] ?? const []).length};
      final order = _spare(block, [
        for (final b in here)
          for (final k in _byBar[b] ?? const <PlanKick>[])
            if (_free(k)) k,
      ]);
      final gone = <int>{};
      for (final k in order) {
        if (gone.length == 2) break;
        if (gone.contains(k.tick) || left[k.bar]! <= 2) continue;
        gone.add(k.tick);
        left[k.bar] = left[k.bar]! - 1;
        next = _takenOut(next, k);
      }
    }
    return identical(next, edits.kicks) ? null : next;
  }

  /// The kicks among [all] that block [block] can do without, the first to go
  /// first.
  List<PlanKick> _spare(int block, List<PlanKick> all) {
    final g = _stepIn(4 * block);
    final pool = <int, PlanKick>{
      for (final k in all)
        if (k.planned.hold == null && k.pos - 4 * k.bar > 0.1) k.tick: k,
    };
    bool off(PlanKick k) {
      final x = (k.pos - 16 * block) / g;
      return (x - x.round()).abs() > 0.05;
    }

    return {
      for (final pos in _extraSpots(block).reversed) ?pool[tickOf(pos)],
      for (final k in pool.values.toList().reversed)
        if (off(k)) k,
      for (final x in [16 - g, 8 - g, 12 - g, 4 - g])
        ?pool[tickOf(16 * block + x)],
    }.toList();
  }

  /// [next] with the app's kick [k] gone. (A bar that loses one of the
  /// planner's is written down whole, as Regenerate does: a deleted spot would
  /// be the user's.)
  KickEdits _takenOut(KickEdits next, PlanKick k) {
    final e = next.at(k.tick);
    final out = e != null && e.gen && e.added
        ? next.remove(k.tick)
        : _written(next, k.bar).remove(k.tick);
    // A long kick of the app's that stopped for it rings on.
    for (var i = k.index - 1; i >= 0 && k.pos - kicks[i].pos < 16; i--) {
      final l = kicks[i], x = out.at(l.tick);
      if (x == null) continue; // (gone too, or the planner's)
      final hold = x.snap?.hold;
      if (hold == null || !x.gen || !_free(l)) break;
      if ((l.pos + hold.beats - k.pos).abs() > 0.05) break;
      final after = kicks.elementAtOrNull(k.index + 1);
      final part = partAt(l.block)!;
      final end = math.min(after?.pos ?? 16.0 * part.to, 16.0 * part.to);
      if (end <= k.pos || _shut(k.pos)) break;
      return out.put(
        x.copyWith(
          snap: x.snap!.withHold(
            hold.copyWith(beats: end - l.pos, beatSec: a.beatSec),
          ),
        ),
      );
    }
    return out;
  }

  /// [next] with bar [bar] written down as it plays.
  KickEdits _written(KickEdits next, int bar) {
    if (next.owned.contains(bar)) return next;
    for (final k in _byBar[bar] ?? const <PlanKick>[]) {
      final e = next.at(k.tick);
      if (e?.snap != null) continue;
      next = next.put(
        KickEdit(
          k.pos,
          mark: e?.mark ?? KickMark.none,
          snap: KickSnap.of(k.planned),
          semi: k.planned.shift,
          auto: _autoOf(k, null),
          gen: true,
        ),
      );
    }
    return next.withOwned({...next.owned, bar});
  }

  void makeHarder({int? fallback}) => _press(1, fallback);
  void makeCalmer({int? fallback}) => _press(-1, fallback);

  /// One step harder ([d] 1) or calmer (-1): more or fewer kicks, and louder or
  /// softer ones.
  void _press(int d, int? fallback) {
    final tool = d > 0 ? MagicTool.harder : MagicTool.calmer;
    if (whyNot(tool, fallback: fallback) case final why?) {
      return _tellThat(why);
    }
    final bars = _freeBars(fallback), runs = _runsAt(fallback);
    final n = kicks.length;
    _magic(() {
      final next = d > 0 ? _denser(bars) : _sparser(bars);
      var e = next == null ? edits : edits.withKicks(next);
      for (final p in runs) {
        final r = runEdit(edits, p.from, p.to);
        final db = (r.kickDb + d).clamp(_kCalmest, _kHardest);
        // (Louder than these already, by the user's own hand: it stays.)
        if ((db - r.kickDb).sign != d) continue;
        if (_covers(p, bars)) {
          e = e.updateBlocks([
            for (var i = p.from; i < p.to; i++) i,
          ], (b) => b.copyWith(kickDb: db));
        }
      }
      if (jsonEncode(e.toJson()) != jsonEncode(edits.toJson())) _commit(e);
    });
    final more = kicks.length - n;
    final what = runs.length == 1 && _covers(runs.first, bars)
        ? runs.first.label
        : barsTitle(bars);
    _tellThat(
      '$what is ${d > 0 ? 'harder' : 'calmer'} now: '
      '${more == 0 ? 'the kicks are ${d > 0 ? 'louder' : 'softer'}' : '${more.abs()} kick${more.abs() == 1 ? '' : 's'} ${more > 0 ? 'more' : 'fewer'}'}'
      '. Press again for more, Undo takes it back.',
    );
  }

  /// Whether [bars] are all of part [p] that has kicks to change.
  bool _covers(Part p, Set<int> bars) {
    final s = selection;
    return s == null || s.$1 <= p.from && s.$2 >= p.to;
  }

  // ------------------------------------------------------------ small change

  /// Some of the unkept kicks (about one in seven) play something else: another
  /// note of the chord, another tone, a double into a line.
  void smallChange({int? fallback}) {
    if (whyNot(MagicTool.smallChange, fallback: fallback) case final why?) {
      return _tellThat(why);
    }
    final bars = _freeBars(fallback);
    final pool = [
      for (final k in kicks)
        if (bars.contains(k.bar) && _free(k)) k,
    ];
    final want = math.max(1, (pool.length * 0.15).round());
    var n = 0;
    _magic(() {
      var next = edits.kicks;
      // A double into the line of one or two of its blocks.
      final lines = _byBlock(bars).keys.toList()..shuffle(_random);
      for (final block in lines.take(1 + _random.nextInt(2))) {
        final g = _stepIn(4 * block);
        final spots = [16 - g / 2, 16 - 3 * g / 2, 8 - g / 2]..shuffle(_random);
        for (final x in spots) {
          final pos = 16 * block + x, bar = (pos / 4).floor();
          if (n >= want || !bars.contains(bar) || _shut(pos)) continue;
          final k = _before(pos), hold = k?.planned.hold;
          if (k == null || pos - k.pos < g / 4) continue;
          if (hold != null && k.pos + hold.beats > pos + 0.05) continue;
          final after = kicks.elementAtOrNull(k.index + 1);
          if (after != null && after.pos - pos < g / 4) continue;
          final s = _shortAt(pos);
          if (s == null) continue;
          next = next.put(KickEdit(pos, snap: s, gen: true, added: true));
          n++;
          break;
        }
      }
      // Then other notes, rather late in a bar and in a line.
      final weight = {
        for (final k in pool)
          k.tick:
              _random.nextDouble() +
              (k.pos % 4 < 0.1 ? -2 : 0) +
              (k.pos % 16 >= 12 ? 0.4 : 0) +
              (k.planned.hold == null ? 0 : -0.5),
      };
      final order = [...pool]
        ..sort((x, y) => weight[y.tick]!.compareTo(weight[x.tick]!));
      for (final k in order) {
        if (n >= want) break;
        final x = _otherWay(k);
        if (x == null) continue;
        next = next.put(x);
        n++;
      }
      // (Kicks with one note and one tone: some of those beside the beat rest.)
      if (n == 0) {
        for (final k in order) {
          if (k.planned.hold != null || k.pos % 4 < 0.1) continue;
          if ((_byBar[k.bar] ?? const []).length < 3) continue;
          next = _takenOut(next, k);
          n++;
          break;
        }
      }
      _commitKicks(next);
    });
    _tellThat(
      n == 0
          ? 'There is nothing to change here: every kick is on its place.'
          : '${barsTitle(bars)}: $n kick${n == 1 ? '' : 's'} changed, the idea '
                'stays. Undo takes it back.',
    );
  }

  /// Kick [k] on another note of its bar's chord (one that takes no notes: in
  /// another tone); null: it has none.
  KickEdit? _otherWay(PlanKick k) {
    final e = editAt(k.tick), s = KickSnap.of(k.planned);
    if ((k.planned.hold?.high ?? HighTone.none) != HighTone.none) return null;
    KickEdit made(KickSnap snap, int d) => KickEdit(
      k.pos,
      mark: e?.mark ?? KickMark.none,
      snap: snap,
      from: e?.from,
      semi: k.planned.shift + d,
      auto: k.keeps ? 0 : (e?.snap == null ? k.planned.shift : e!.auto) + d,
      gen: true,
      added: e?.added ?? false,
    );
    if (k.keeps) {
      if (s.own != null) return null;
      final to = otherTone(plan, s.bank);
      return to == s.bank ? null : made(s.withBank(to), 0);
    }
    final key = a.keyAt(k.bar.clamp(0, math.max(0, a.bars - 1)));
    final scale = scaleOf(key.root, key.minor);
    int pc(int x) => (x % 12 + 12) % 12;
    final root = _noteAt(k.bar);
    final chord = {
      for (final x in const [0, 3, 4, 7])
        if (scale.contains(pc(a.key.root + root + x))) pc(root + x),
    };
    final ways = [
      for (final d in const [-5, -4, -3, 3, 4, 5, 7])
        if (chord.contains(pc(k.rel + d)) && (k.rel + d).abs() <= 12) d,
    ];
    if (ways.isEmpty) return null;
    return made(s, ways[_random.nextInt(ways.length)]);
  }

  // ----------------------------------------------------------------- the gaps

  /// The empty stretches of the drops in [blocks] `[from, to)`, in beats: [mine]
  /// those that are the user's own pauses.
  List<({double from, double to, bool mine})> _gapsIn(int from, int to) {
    final out = <({double from, double to, bool mine})>[];
    for (final p in parts) {
      if (!p.kicks || p.to <= from || p.from >= to) continue;
      final lo = 16.0 * math.max(from, p.from), hi = 16.0 * math.min(to, p.to);
      final here = [
        for (final k in kicks)
          if (k.pos >= 16 * p.from - 0.01 && k.pos < 16 * p.to - 0.01) k,
      ];
      final steps = [
        for (var i = 1; i < here.length; i++) here[i].pos - here[i - 1].pos,
      ]..sort();
      final usual = steps.isEmpty ? 1.0 : steps[steps.length ~/ 2];
      final least = math.max(1.0, usual) - 0.05;
      final run = runEdit(edits, p.from, p.to);
      void gap(double s, double e) {
        s = math.max(s, lo);
        e = math.min(e, hi);
        final end = plan.endTime;
        if (end != null) e = math.min(e, kickPosOf(a, end));
        if (e - s < least) return;
        final t0 = kickTimeOf(a, s), t1 = kickTimeOf(a, e);
        if (plan.openers.any((o) => o.start < t1 - 0.01 && o.end > t0 + 0.01)) {
          return;
        }
        final b = ((e - 0.01) / 16).floor();
        final stop = edits.stopAt(b);
        final asked =
            (e - 16 * (b + 1)).abs() < 0.1 &&
            (stop == PartStop.kicks || stop == PartStop.silence);
        final pause = plan.pauses.where(
          (x) => x.start < t1 - 0.01 && x.end > t0 + 0.01,
        );
        // (Where the song stops too, it is there to stop.)
        if (!asked && pause.any((x) => x.cutMusic)) return;
        final played = [
          for (var x = (s / 4).floor(); 4 * x < e - 0.01; x++) x,
        ].every(edits.kicks.played.contains);
        out.add((
          from: s,
          to: e,
          mine:
              asked ||
              played ||
              run.stopCount != null &&
                  run.stopCount! > 0 &&
                  pause.any((x) => x.cutKicks) ||
              edits.kicks.hits.values.any(
                (x) => x.deleted && x.pos > s - 0.01 && x.pos < e - 0.01,
              ),
        ));
      }

      var on = 16.0 * p.from;
      if (_before(on - 0.01) case final k? when k.planned.hold != null) {
        on = math.max(on, k.pos + k.planned.hold!.beats);
      }
      final g = _stepIn(4 * p.from);
      for (final k in here) {
        gap(on, k.pos);
        on = math.max(on, k.pos + math.max(g, k.planned.hold?.beats ?? 0));
      }
      gap(on, 16.0 * p.to);
    }
    return out;
  }

  /// The blocks a tool for whole stretches works on.
  (int, int)? _rangeAt(int? fallback) {
    if (selection != null) return selection;
    final runs = _runsAt(fallback);
    return runs.isEmpty ? null : (runs.first.from, runs.last.to);
  }

  /// Kicks where a drop has none for a beat or more, on into what comes next.
  void fillGap({int? fallback}) {
    if (whyNot(MagicTool.fillGap, fallback: fallback) case final why?) {
      return _tellThat(why);
    }
    final (from, to) = _rangeAt(fallback)!;
    final gaps = _gapsIn(from, to).where((g) => !g.mine).toList();
    final done = _magic(() {
      // The stops of the take's own first: the rhythm goes on through them.
      var e = edits;
      for (final g in gaps) {
        final t0 = kickTimeOf(a, g.from), t1 = kickTimeOf(a, g.to);
        for (final p in plan.pauses) {
          if (p.start > t1 - 0.01 || p.end < t0 + 0.01) continue;
          final run = partAt(blockAt(starts, 0.5 * (p.start + p.end)));
          if (run == null) continue;
          final last = blockAt(starts, p.end - 0.05);
          final atEnd = (kickPosOf(a, p.end) - 16 * (last + 1)).abs() < 0.1;
          e = atEnd
              ? e.updateBlocks([last], (b) => b.copyWith(stop: PartStop.none))
              : e.updateBlocks([
                  for (var i = run.from; i < run.to; i++) i,
                ], (b) => b.copyWith(stopCount: 0));
        }
      }
      if (!identical(e, edits)) _commit(e);
      var next = edits.kicks;
      for (final g in _gapsIn(from, to)) {
        if (!g.mine) next = _filled(next, g.from, g.to);
      }
      _commitKicks(next);
    });
    final n = gaps.length;
    _tellThat(
      done
          ? '${n == 1 ? 'The gap is' : '$n gaps are'} filled. Undo takes it '
                'back.'
          : 'There is no room for a kick in there.',
    );
  }

  /// [next] with kicks from beat [s] to [e]: whole bars as the bars around them
  /// have it, and at the end faster, on into the note that comes next.
  KickEdits _filled(KickEdits next, double s, double e) {
    final g = _stepIn((s / 4 + 1e-6).floor());
    final has = <int>{};
    void put(double pos, KickSnap? snap, [int semi = 0, int auto = 0]) {
      final tick = tickOf(pos);
      if (snap == null || pos < s - 0.01 || pos > e - 0.05 || _shut(pos)) {
        return;
      }
      if (has.any((t) => (t - tick).abs() < 4)) return;
      has.add(tick);
      next = next.put(
        KickEdit(
          pos,
          snap: snap,
          semi: semi,
          auto: auto,
          gen: true,
          added: true,
        ),
      );
    }

    final part = partAt((s / 16 + 1e-6).floor())!;
    final empty = {
      for (var b = (s / 4 - 1e-6).ceil(); 4 * (b + 1) <= e + 0.01; b++) b,
    };
    // The run into what comes next.
    final after = _before(e + 0.01);
    final into = after != null && (after.pos - e).abs() < 0.05
        ? _noteAt(after.bar)
        : _noteAt(math.min(a.bars - 1, (e / 4 + 1e-6).floor()));
    final last = _noteAt(((e - 0.01) / 4).floor());
    put(e - g / 2, _shortAt(e - g / 2, step: into));
    if (e - s > 2 * g) put(e - 3 * g / 2, _shortAt(e - 3 * g / 2, step: last));
    for (final b in empty) {
      final like = [4, -4, 8, -8, 2, -2, 1, -1, 12, -12, 16, -16]
          .map((d) => b - d)
          .where(
            (x) =>
                x >= 4 * part.from &&
                x < 4 * part.to &&
                !empty.contains(x) &&
                (_byBar[x] ?? const []).length > 1,
          )
          .firstOrNull;
      if (like == null) continue;
      final d = _songNote(b) - _songNote(like);
      for (final k in _byBar[like]!) {
        if (4 * b + k.pos - 4 * like > e - 1.9 * g) continue;
        final snap = KickSnap.of(k.planned), hold = snap.hold;
        final pos = k.pos + 4 * (b - like);
        final room = e - g - pos;
        put(
          pos,
          (hold != null && hold.beats > room
                  ? snap.withHold(
                      room < 1
                          ? null
                          : hold.copyWith(beats: room, beatSec: a.beatSec),
                    )
                  : snap)
              .withStep(foldStep(snap.step + d)),
          k.planned.shift,
          k.keeps ? 0 : k.planned.shift,
        );
      }
    }
    // (And the kick beat wherever that left nothing.)
    final held = [
      for (final t in has)
        if (next.at(t)?.snap?.hold case final h?)
          (t / kTicksPerBeat, t / kTicksPerBeat + h.beats),
    ];
    for (var i = (s / g - 0.01).ceil(); i * g < e - 0.05; i++) {
      final pos = i * g, b = (pos / 4 + 1e-6).floor();
      if (held.any((h) => pos > h.$1 && pos < h.$2 - 0.05)) continue;
      if (empty.contains(b) &&
          has.any((t) => (t / kTicksPerBeat / 4).floor() == b) &&
          pos < e - 1.9 * g) {
        continue;
      }
      put(pos, _shortAt(pos, step: _songNote(b)));
    }
    return next;
  }

  /// The note the song is on in [bar], steps from its root.
  int _songNote(int bar) => bar < plan.barNotes.length
      ? foldStep(plan.barNotes[bar] - a.key.root)
      : _noteAt(bar);

  // ------------------------------------------------------- the same everywhere

  /// The sound, level and kicks of the picked drop in every other one, each bar
  /// on its own chord.
  void sameInAllDrops({int? fallback}) {
    if (whyNot(MagicTool.sameInAll, fallback: fallback) case final why?) {
      return _tellThat(why);
    }
    final src = _runsAt(fallback).first;
    final style = styleOfPart(src);
    final others = [
      for (final p in parts)
        if (p.kicks && p.from != src.from) p,
    ];
    final sel = selection, hits = hitSel, exact = followExactly;
    _magic(() {
      final run = runEdit(edits, src.from, src.to);
      var e = edits;
      for (final p in others) {
        e = e.updateBlocks(
          [for (var i = p.from; i < p.to; i++) i],
          (b) =>
              _soundOf(run, b, style: styleOfPart(p) == style ? null : style),
        );
        // (The pitch of its blocks, over and over.)
        for (var i = p.from; i < p.to; i++) {
          final from = src.from + (i - p.from) % (src.to - src.from);
          e = e.updateBlocks([
            i,
          ], (b) => b.copyWith(pitch: edits.parts[from]?.pitch ?? 0));
        }
      }
      if (jsonEncode(e.toJson()) != jsonEncode(edits.toJson())) _commit(e);
      selection = (src.from, src.to);
      hitSel = {};
      followExactly = true;
      try {
        copyKicksToOtherDrops();
      } finally {
        followExactly = exact;
      }
    });
    selection = sel;
    hitSel = {
      for (final t in hits)
        if (_kickIdx.containsKey(t) || edits.kicks.at(t)?.deleted == true) t,
    };
    final n = others.length;
    _tellThat(
      '${n == 1 ? '${others.first.label} plays' : 'All $n other drops play'} '
      'what ${src.label} plays now, on ${n == 1 ? 'its' : 'their'} own chords. '
      'Undo takes it back.',
    );
  }

  /// [b] with everything about how [run] sounds, but not how it comes in (its
  /// build, its start) nor its dice. [style]: the one it plays then, where it
  /// has none of its own.
  BlockEdit _soundOf(BlockEdit run, BlockEdit b, {String? style}) => b.copyWith(
    style: run.style ?? style,
    pattern: run.pattern,
    fills: run.fills,
    groove: run.groove,
    kickDb: run.kickDb,
    perc: run.perc,
    longKicks: run.longKicks,
    pump: run.pump,
    vocalDb: run.vocalDb,
    vocalPump: run.vocalPump,
    sound: run.sound,
    flavor: run.flavor,
    stopCount: run.stopCount,
  );

  // --------------------------------------------------------------- the rest

  /// Whether the user changed how drop [p] sounds, and its kicks.
  (bool, bool) _touched(Part p) {
    final r = runEdit(edits, p.from, p.to);
    final sound = !r.copyWith(reroll: 0, build: BuildStyle.auto).isEmpty;
    final hits = edits.kicks.hits.values.any(
      (e) => !e.gen && e.block >= p.from && e.block < p.to,
    );
    return (sound || _pitchOf(p) != 0, hits || r.reroll != 0);
  }

  int _pitchOf(Part p) => edits.parts[p.from]?.pitch ?? 0;

  /// Everything the user did not touch goes by what they did: where the kicks
  /// play (see [autoComplete]), and how the other drops sound.
  void finishTheRest({int? fallback}) {
    if (whyNot(MagicTool.finish, fallback: fallback) case final why?) {
      return _tellThat(why);
    }
    final pinned = edits.parts.values.any((b) => b.kicks != null);
    var said = '';
    final sel = selection, hits = hitSel;
    final done = _magic(() {
      // (Parts the user put in an order of their own stay what they are.)
      if (pinned && edits.arrangement != null && edits.order == null) {
        final was = [...plan.blockOn];
        _commit(edits.withArrangement(null));
        final n = [
          for (final (i, x) in was.indexed)
            if (x != plan.blockOn[i]) i,
        ].length;
        if (n > 0) said = 'The kicks around your parts are filled in';
      }
      final drops = [
        for (final p in parts)
          if (p.kicks) p,
      ];
      final made = [
        for (final p in drops)
          if (_touched(p) case (final s, final h) when s || h) p,
      ];
      final rest = [
        for (final p in drops)
          if (!made.contains(p)) p,
      ];
      if (made.isEmpty) {
        if (said.isNotEmpty || pinned) return;
        // Nothing to go by yet: a start.
        for (final p in drops.skip(drops.length > 1 ? 1 : 0)) {
          selection = (p.from, p.to);
          hitSel = {};
          smallChange();
        }
        said =
            'You changed nothing yet, so the drops only got some new kicks. '
            'Change one the way you like it and press this again';
        return;
      }
      if (rest.isEmpty) return;
      // Each goes by the nearest one the user made.
      Part near(Part p) => made.reduce(
        (x, y) => (x.from - p.from).abs() <= (y.from - p.from).abs() ? x : y,
      );
      var e = edits;
      for (final p in rest) {
        final by = near(p);
        if (!_touched(by).$1) continue;
        e = e.updateBlocks(
          [for (var i = p.from; i < p.to; i++) i],
          (b) => _soundOf(
            runEdit(edits, by.from, by.to),
            b,
          ).copyWith(pitch: _pitchOf(by)),
        );
      }
      if (jsonEncode(e.toJson()) != jsonEncode(edits.toJson())) _commit(e);
      final guides = [
        for (final p in made)
          if (_touched(p).$2)
            for (final k in kicks)
              if (k.block >= p.from && k.block < p.to) k,
      ];
      if (guides.isNotEmpty) {
        final kept = [
          for (final k in guides)
            if (editAt(k.tick)?.guide ?? false) k,
        ];
        final all = {
          for (final b in _byBar.keys)
            if (rest.any((p) => b ~/ 4 >= p.from && b ~/ 4 < p.to)) b,
          for (final p in rest)
            for (var b = 4 * p.from; b < 4 * p.to; b++)
              if (ringsInto(_byBar, b)) b,
        };
        final bars = all
            .difference(edits.kicks.played)
            .difference(_mixable(all));
        if (bars.isNotEmpty) {
          final r = regenerateKicks(
            a: a,
            plan: plan,
            ideas: _ideas(bars, 4),
            edits: edits.kicks,
            bars: bars,
            seed: _regenRandom.nextInt(1 << 30),
            guides: kept.isEmpty ? guides : kept,
          );
          _commitKicks(r.kicks);
        }
      }
      final names = rest.map((p) => p.label).join(', ');
      final by = {for (final p in rest) near(p).label}.join(', ');
      said =
          '${said.isEmpty ? '' : '$said. '}$names now '
          'go${rest.length == 1 ? 'es' : ''} by $by';
    });
    if (selection != sel) selection = sel;
    hitSel = {
      for (final t in hits)
        if (_kickIdx.containsKey(t) || edits.kicks.at(t)?.deleted == true) t,
    };
    _tellThat(
      done && said.isNotEmpty
          ? '$said. Undo takes it back.'
          : 'Nothing is left to do: you made every drop yourself.',
    );
  }

  // ------------------------------------------------------------------ why not

  String? _whyNoMagic(MagicTool t, {int? fallback}) {
    if (!ready) return 'Make an edit first.';
    if (kicks.isEmpty) return 'There are no kicks in this edit.';
    if (t == MagicTool.finish) return null;
    if (t == MagicTool.fixNotes) {
      if (selection == null && hitSel.isEmpty && fallback == null) {
        return offKeyKicks(a, [
              for (final k in kicks)
                if (!(editAt(k.tick)?.guide ?? false)) k,
            ]).isEmpty
            ? 'Every kick is in key already.'
            : null;
      }
      final bars = regenBars(fallback: fallback);
      if (bars.isEmpty) return 'Pick a drop first: there are no kicks here.';
      return offKeyKicks(a, [
            for (final k in kicks)
              if (bars.contains(k.bar) && !(editAt(k.tick)?.guide ?? false)) k,
          ]).isEmpty
          ? 'Every kick here is in key already.'
          : null;
    }
    if (t == MagicTool.fillGap) {
      final r = _rangeAt(fallback);
      if (r == null || _runsAt(fallback).isEmpty) {
        return 'Pick a drop first: gaps are filled inside a drop.';
      }
      final gaps = _gapsIn(r.$1, r.$2);
      return gaps.isEmpty
          ? 'There is no gap here.'
          : gaps.every((g) => g.mine)
          ? 'The pauses here are your own, so they stay.'
          : null;
    }
    if (_whyNoBars(fallback) case final why?) return why;
    final bars = _freeBars(fallback), runs = _runsAt(fallback);
    switch (t) {
      case MagicTool.sameInAll:
        if (runs.length > 1) return 'Pick one drop: the others follow it.';
        return parts.where((p) => p.kicks).length < 2
            ? 'There is no other drop.'
            : null;
      case MagicTool.harder || MagicTool.calmer:
        final up = t == MagicTool.harder;
        final level = runs.any((p) {
          final db = runEdit(edits, p.from, p.to).kickDb;
          return _covers(p, bars) && (up ? db < _kHardest : db > _kCalmest);
        });
        if (level || (up ? _denser(bars) : _sparser(bars)) != null) return null;
        return up
            ? 'This is as hard as it gets here.'
            : 'This is as calm as it gets here.';
      case MagicTool.smallChange:
        return kicks.any((k) => bars.contains(k.bar) && _free(k))
            ? null
            : 'You kept every kick here, so they stay.';
      default:
        return null;
    }
  }
}
