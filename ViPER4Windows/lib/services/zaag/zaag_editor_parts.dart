// Moving, doubling and taking out parts of the song in the Zaagify editor.
//
// The order of the parts is the edit's cut (see [SongCut]): a move makes
// another cut of the same bars, in whole 4-bar blocks, and everything the user
// changed goes along with the block it was made on. The timeline shows the new
// order at once (from what is known of the bars, see [_View]); the sound is put
// together anew by the next Remake.

part of 'zaag_editor_controller.dart';

/// The song in one order of its parts: the bars of the edit as it was made
/// ([bars], one for each bar shown), and the planned melody notes on them.
class _View {
  final Analysis a;
  final List<int> bars;
  final List<RemixHit> notes;
  const _View(this.a, this.bars, this.notes);
}

/// A bar of an edit: which one of the song it is, and what for.
typedef _CutBar = ({int bar, PieceRole? role});

/// The most an edit can grow to by doubling parts, seconds.
const _kLongestEdit = 15 * 60.0;

extension ZaagParts on ZaagEditorController {
  // ---------------------------------------------------------- what is shown

  /// The bars of [cut]; '': the first [all] of the song.
  static List<_CutBar>? _barsOf(String cut, int all) {
    if (cut.isEmpty) {
      return [for (var b = 0; b < all; b++) (bar: b, role: null)];
    }
    final c = SongCut.of(cut);
    if (c == null) return null;
    return [
      for (final p in c.pieces)
        for (final r in p.ranges)
          for (var b = r.from; b < r.to; b++) (bar: b, role: p.role),
    ];
  }

  /// The song in the order of [e]; null where this edit does not have all of
  /// its bars.
  _View? _viewOf(ZaagEdits e) {
    if (sameBars(e.cut, _made.cut)) {
      if (e.blocks != _made.bars ~/ 4) return null;
      return _views[''] ??= _View(_made, [
        for (var b = 0; b < _made.bars; b++) b,
      ], _madeNotes);
    }
    // (The whole song, of which this edit has only some bars.)
    if (e.cut.isEmpty) return null;
    final o = e.order;
    final key = '${e.cut}|${o?.seed}|${o?.home}';
    if (_views[key] case final v?) return v;
    final want = _barsOf(e.cut, 0), has = _barsOf(_made.cut, _made.bars);
    if (want == null || has == null || want.length ~/ 4 != e.blocks) {
      return null;
    }
    // Which of its bars plays each: the one after the last where that is it.
    final first = <int, int>{};
    for (final (i, x) in has.indexed) {
      first.putIfAbsent(x.bar, () => i);
    }
    final bars = <int>[];
    for (final x in want) {
      final on = bars.isEmpty ? has.length : bars.last + 1;
      final at = on < has.length && has[on].bar == x.bar ? on : first[x.bar];
      if (at == null) return null;
      bars.add(at);
    }
    if (_views.length > 12) _views.clear();
    return _views[key] = _orderedView(
      e.cut,
      bars,
      want.first.bar < 4 && _made.cut.isEmpty,
    ).dice(o);
  }

  /// The edit as it was made with its bars in the order [order], on the beats
  /// they will have (see recutSong). [head]: what comes before its first bar in
  /// the song plays too.
  _View _orderedView(String cut, List<int> order, bool head) {
    final m = _made, beat = m.beatSec;
    double at(int i) => i < m.beats.length
        ? m.beats[i]
        : m.beats.last + (i - m.beats.length + 1) * beat;
    double line(int bar) => at(m.downbeatIndex(bar));
    final whole = head || order.first == 0;
    final beats = <double>[
      if (whole)
        for (var i = 0; i < m.downbeatIndex(order.first); i++) at(i),
    ];
    final downbeat = beats.length;
    var t = whole ? line(order.first) : kCutLead;
    final at0 = <double>[]; // where each bar starts
    for (final b in order) {
      at0.add(t);
      final i = m.downbeatIndex(b);
      for (var q = 0; q < 4; q++) {
        beats.add(t + at(i + q) - at(i));
      }
      t += line(b + 1) - line(b);
    }
    final end = order.last + 1;
    final rest = end >= m.bars
        ? math.max(0.0, m.duration - line(end))
        : 4 * beat;
    beats.add(t);
    for (var i = m.downbeatIndex(end) + 1; at(i) - line(end) < rest; i++) {
      beats.add(t + at(i) - line(end));
    }
    final runs = <(int, int)>[];
    for (final b in order) {
      if (runs.isNotEmpty && runs.last.$2 == b) {
        runs.last = (runs.last.$1, b + 1);
      } else {
        runs.add((b, b + 1));
      }
    }
    final notes = <int, List<RemixHit>>{};
    for (final n in _madeNotes) {
      (notes[n.bar] ??= []).add(n);
    }
    return _View(
      joinAnalysis(
        [for (final (from, to) in runs) JoinBars(m, from, to, m.key)],
        lead: m,
        beats: beats,
        duration: t + rest,
        downbeat: downbeat,
        cut: cut,
      ),
      order,
      [
        for (final (i, b) in order.indexed)
          for (final n in notes[b] ?? const <RemixHit>[])
            n.copyWith(t: math.max(0.0, at0[i] + n.t - line(b)), bar: i),
      ]..sort((x, y) => x.t.compareTo(y.t)),
    );
  }

  /// Whether the timeline can show the changes [e]: this edit has all the bars
  /// they are on.
  bool _canShow(ZaagEdits e) => e.input == result!.input && _viewOf(e) != null;

  /// The timeline goes by the order of [edits].
  void _follow() {
    final v = _viewOf(edits);
    if (v == null || identical(v, _shown)) return;
    final first = _shown == null;
    _shown = v;
    a = v.a;
    starts = blockStarts(a);
    _plannedNotes = v.notes;
    if (first) return;
    // (What was picked is somewhere else now.)
    selection = null;
    hitSel = {};
    noteSel = {};
  }

  /// The block of the edit as it was made that block [i] shows.
  int _madeBlock(int i) {
    final v = _shown;
    return v == null || 4 * i >= v.bars.length ? i : v.bars[4 * i] ~/ 4;
  }

  /// The parts are not in the order the file has them in: only a Remake lets it
  /// be heard. (Until then the live sound can't follow: [plan] and [a] are of
  /// the new order, [rendered] and [renderedAnalysis] of the file.)
  bool get orderChanged => result != null && !sameBars(edits.cut, _made.cut);

  /// The song as the file has it ([a] while the order is the same).
  Analysis get renderedAnalysis => _made;

  /// Where in the file plays what is shown at [t] seconds.
  double fileTimeOf(double t) {
    final v = _shown;
    if (v == null || !orderChanged) return t;
    final pos = kickPosOf(a, t);
    if (pos < 0) return kickTimeOf(_made, pos + 4 * v.bars.first);
    final bar = (pos / 4).floor().clamp(0, v.bars.length - 1);
    return kickTimeOf(_made, pos + 4 * (v.bars[bar] - bar));
  }

  /// Where what the file plays at [t] seconds is shown (the first place of a
  /// doubled part); null: it was taken out.
  double? shownTimeOf(double t) {
    final v = _shown;
    if (v == null || !orderChanged) return t;
    final pos = kickPosOf(_made, t);
    final bar = (pos / 4).floor().clamp(0, _made.bars - 1);
    final i = v.bars.indexOf(bar);
    return i < 0 ? null : math.max(0, kickTimeOf(a, pos + 4 * (i - bar)));
  }

  /// The loudness of what is shown, as [ZaagResult.envelope] in the order of
  /// the timeline.
  List<double> get envelope => shownLevels(result?.envelope ?? const []);

  /// The same of [env], levels of the file.
  List<double> shownLevels(List<double> env) {
    if (!orderChanged || env.isEmpty) return env;
    if (_envelopes[_shown!] case (final of, final x)? when identical(of, env)) {
      return x;
    }
    final out = [
      for (var t = 0.0; t < a.duration; t += ZaagResult.envelopeStep)
        env.elementAtOrNull(
              (fileTimeOf(t) / ZaagResult.envelopeStep).floor(),
            ) ??
            -60,
    ];
    _envelopes[_shown!] = (env, out);
    return out;
  }

  /// [pcm] (stereo at [sr], the file) with its parts in the order shown, for
  /// hearing it at once: a short fade at every join. What the Remake does
  /// better (joins between the sung lines, builds, landings) is not in it.
  Float32List inShownOrder(Float32List pcm, int sr) {
    final v = _shown;
    if (v == null || !orderChanged) return pcm;
    final frames = pcm.length ~/ 2, fade = sr ~/ 125;
    int at(double t) => (t * sr).round();
    final out = Float32List(2 * math.max(0, at(a.duration)));
    final n = v.bars.length;
    for (var b = 0; b < n;) {
      var e = b + 1;
      while (e < n && v.bars[e] == v.bars[e - 1] + 1) {
        e++;
      }
      final from = b == 0 ? 0 : at(a.barStart(b));
      final to = e == n ? out.length ~/ 2 : at(a.barStart(e));
      final off = at(fileTimeOf(a.barStart(b))) - at(a.barStart(b));
      // (The part before rings into this one, and fades.)
      for (var i = from; i < to + (e == n ? 0 : fade); i++) {
        final j = i + off;
        if (j < 0 || j >= frames || 2 * i + 1 >= out.length) continue;
        final up = b == 0 || i >= from + fade ? 1.0 : (i - from + .5) / fade;
        final down = i < to ? 1.0 : 1 - (i - to + .5) / fade;
        out[2 * i] += pcm[2 * j] * up * down;
        out[2 * i + 1] += pcm[2 * j + 1] * up * down;
      }
      b = e;
    }
    return out;
  }

  static final _envelopes = Expando<(List<double>, List<double>)>();

  // ------------------------------------------------------------ what is done

  /// The parts that can be moved: all but what the ending cuts off.
  List<Part> get _movable => [
    for (final p in parts)
      if (p.label != 'Cut (ending)') p,
  ];

  /// Why no part can be moved, doubled or taken out (null: they can).
  String? get whyNoMove {
    final r = result;
    if (r == null) return 'Make an edit first.';
    if (r.melodyBase?['two'] == true ||
        DjEdges.fromJson(r.analysis?['djEdges'])?.blocks != null) {
      return 'This edit is made of two songs, so its parts stay where they '
          'are.';
    }
    if (r.analysis?['djEdges'] != null || service.options.djMode) {
      return 'DJ mode puts the parts in their places itself. Switch it off to '
          'move them.';
    }
    if (blocks < 3 || _made.beats.length < 2 || _viewOf(edits) == null) {
      return 'This song is too short to move parts in it.';
    }
    return null;
  }

  bool get canMoveParts => whyNoMove == null;

  int _indexOf(Part p) =>
      _movable.indexWhere((q) => q.from == p.from && q.to == p.to);

  /// Says why nothing happens; whether that is so.
  bool _noMove(Part p) {
    final why =
        whyNoMove ??
        (p.label == 'Cut (ending)'
            ? 'The ending cuts this off, so it plays nowhere.'
            : _indexOf(p) < 0
            ? 'Pick a part first.'
            : null);
    if (why == null) return false;
    _say(why);
    _tell();
    return true;
  }

  /// Part [p] goes to place [to] among [parts], the others make room.
  void movePart(Part p, int to) {
    if (_noMove(p)) return;
    final list = _movable, at = _indexOf(p);
    final end = to.clamp(0, list.length - 1);
    if (end == at) return;
    list.insert(end, list.removeAt(at));
    final next = end + 1 < list.length ? list[end + 1].label : null;
    _reorder(
      list,
      end,
      next == null
          ? '${p.label} is the last part now'
          : '${p.label} now comes before ${next.toLowerCase()}',
    );
  }

  /// Part [p] once more, right after itself, with every change in it.
  void duplicatePart(Part p) {
    if (_noMove(p)) return;
    if (a.duration + blockEnd(p.to - 1) - blockStart(p.from) > _kLongestEdit) {
      _say('The edit would get longer than 15 minutes.');
      _tell();
      return;
    }
    final list = _movable, at = _indexOf(p);
    list.insert(at + 1, list[at]);
    _reorder(list, at + 1, '${p.label} plays twice now');
  }

  /// Part [p] goes out of the edit, and what was changed in it with it.
  void removePart(Part p) {
    if (_noMove(p)) return;
    final list = _movable..removeAt(_indexOf(p));
    if (list.fold(0, (s, q) => s + q.to - q.from) < 2) {
      _say('Something has to be left of the song.');
      _tell();
      return;
    }
    _reorder(list, null, '${p.label} is out');
  }

  /// Whether part [p] can be split at block [at].
  bool canSplitPart(Part p, int at) {
    final least = p.kicks ? 2 : 1;
    return whyNoMove == null &&
        _indexOf(p) >= 0 &&
        at - p.from >= least &&
        p.to - at >= least;
  }

  /// Part [p] becomes two at block [at], each with a sound of its own (a drop
  /// from now on) and to be moved by itself. Nothing else changes.
  void splitPart(Part p, int at) {
    if (_noMove(p)) return;
    if (!canSplitPart(p, at)) {
      _say('Too close to the edge of the part to split it there.');
      _tell();
      return;
    }
    _commit(
      edits
          .withSeams({...edits.seams, at})
          .withArrangement(_frozen([...plan.blockOn])),
    );
    selection = (at, p.to);
    revision++;
    _say('${p.label} is two parts now.');
    _tell();
  }

  /// How the song ends with its parts in the order [list]. A break from its
  /// middle that is left over at the end leads nowhere: the song then ends with
  /// its last drop. One that the user put there ([picked]) plays.
  Ending _endingFor(List<Part> list, int? picked) {
    final last = list.lastIndexWhere((p) => p.kicks);
    if (last < 0 || last == list.length - 1) return ending;
    if (picked != null && picked > last) {
      return switch (ending) {
        Ending.lastKick || Ending.tapeStop => Ending.natural,
        final e => e,
      };
    }
    return ending == Ending.natural &&
            !list.skip(last).any((p) => p.label == 'Outro')
        ? Ending.lastKick
        : ending;
  }

  /// The parts [list] (of those shown) one after the other, [picked] of them
  /// selected; one Undo step.
  void _reorder(List<Part> list, int? picked, String what) {
    // (What the ending cuts off stays behind all of them.)
    final end = _endingFor(list, picked);
    final all = [
      ...list,
      // (Nor does it come back with a break that the user puts at the end.)
      if (end != Ending.natural || end == ending)
        ...parts.where((p) => p.label == 'Cut (ending)'),
    ];
    var (next, lost) = _carried([
      for (final p in all) [for (var b = p.from; b < p.to; b++) b],
    ]);
    final own = end == service.options.ending ? null : end;
    if (end != ending) {
      next = next.withEnding(own);
    } else if (_autoEnding && sameBars(next.cut, _made.cut)) {
      // (Back in its places: it ends as it did.)
      next = next.withEnding(_renderedEdits.ending);
    }
    final ends = (next.ending ?? service.options.ending) != ending;
    // (Two of the same changed places.)
    if (jsonEncode(next.toJson()) != jsonEncode(edits.toJson())) {
      _commit(next, moved: true);
      if (ends) _autoEnding = !sameBars(next.cut, _made.cut);
    }
    if (picked != null) {
      var from = 0;
      for (final p in all.take(picked)) {
        from += p.to - p.from;
      }
      final to = from + all[picked].to - all[picked].from;
      selection = (from, to);
      flash = {for (var b = from; b < to; b++) b};
      flashId++;
    }
    revision++;
    _say(
      '$what, with all your changes in it. '
      '${ends && ending == Ending.lastKick ? 'The song now ends with its last drop. ' : ''}'
      '${lost == 0 ? '' : '$lost change${lost == 1 ? '' : 's'} in the last bars of the song went with them. '}'
      '${orderChanged ? 'Save song makes the joins smooth.' : 'That is the order you hear.'}',
    );
    _tell();
  }

  /// [edits] without any changes, in the order the song had before the user
  /// moved its parts where that can be shown (and whether it can).
  (ZaagEdits, bool) _resetOrder() {
    final o = edits.order;
    if (o == null) {
      return (ZaagEdits.empty(edits.input, edits.blocks, edits.cut), true);
    }
    final n = _barsOf(o.from, _made.cut.isEmpty ? _made.bars : 0)?.length ?? 0;
    final was = ZaagEdits.empty(edits.input, n ~/ 4, o.from);
    if (_viewOf(was) != null) return (was, true);
    return (
      ZaagEdits(
        input: edits.input,
        blocks: edits.blocks,
        cut: edits.cut,
        order: o,
        seams: edits.seams,
        arrangement: _frozen([...plan.blockOn]),
      ),
      false,
    );
  }

  // --------------------------------------------------- the changes go along

  /// [edits] with the blocks shown now in the order [runs] (a list for every
  /// part), everything that was changed on its block; and how many changes were
  /// lost with the bars after the last whole block.
  (ZaagEdits, int) _carried(List<List<int>> runs) {
    final from = [for (final r in runs) ...r]; // the old block of each new one
    final n = blocks;
    final now = _barsOf(edits.cut, _made.bars)!;
    final made = _barsOf(_made.cut, _made.bars)!;
    // The cut: what is left over after the song's last whole block stays with
    // that one.
    final bars = [for (final b in from) ...now.sublist(4 * b, 4 * b + 4)];
    final over = made.sublist(4 * (made.length ~/ 4));
    final tail =
        over.isNotEmpty &&
        made.length > over.length &&
        bars.last.bar == made[made.length - over.length - 1].bar;
    if (tail) bars.addAll(over);
    final (cut, join) = _cutOf(bars, made);

    // Where each old block went (the bars left over count as one more).
    final places = <int, List<int>>{};
    for (final (i, b) in from.indexed) {
      (places[b] ??= []).add(i);
    }
    if (tail) places[n] = [from.length];
    int blockOf(double pos, [double near = 0.01]) =>
        ((pos + near) / 16).floor().clamp(0, n);
    var lost = 0;

    // Seams: two parts that meet and would run into one.
    final on = plan.blockOn;
    final seams = <int>{};
    for (var i = 1; i < from.length; i++) {
      final b = from[i], next = b == from[i - 1] + 1;
      if (next ? edits.seams.contains(b) : on[b] == on[from[i - 1]]) {
        seams.add(i);
      }
    }

    // What was played: a take whose bars are not beside each other any more is
    // one for each stretch.
    final stretch = <int>[]; // of each new block
    for (var i = 0; i < from.length; i++) {
      stretch.add(
        i == 0
            ? 0
            : from[i] == from[i - 1] + 1
            ? stretch.last
            : stretch.last + 1,
      );
    }
    if (tail) stretch.add(stretch.last);
    final ids = <(int, int), int>{}; // (stretch, take) -> its number there
    final takes = <Take>[];
    var id = edits.takes.fold(0, (m, t) => math.max(m, t.id));
    final had = <int>{};
    final old = [...edits.takes]..sort((x, y) => x.id.compareTo(y.id));
    for (var s = 0; s <= stretch.last; s++) {
      final i = stretch.indexOf(s);
      final first = i < from.length ? from[i] : n;
      final count = stretch.where((x) => x == s).length;
      final by = i - first;
      bool here(int block) => block >= first && block < first + count;
      // (Of two on one spot the later one plays: their numbers stay in order.)
      var fresh = false;
      for (final t in old) {
        final notes = [
          for (final x in t.notes)
            if (here(blockOf(x.pos, 0.2)))
              TakeNote(x.pos + 16 * by, x.beats, x.midi),
        ];
        if (notes.isEmpty) continue;
        fresh = fresh || had.contains(t.id);
        final to = fresh ? ++id : t.id;
        had.add(t.id);
        ids[(s, t.id)] = to;
        takes.add(
          t.copyWith(
            id: to,
            notes: notes,
            out: {
              for (final b in t.out)
                if (here(b ~/ 4)) b + 4 * by,
            },
          ),
        );
      }
    }
    takes.sort((x, y) => x.id.compareTo(y.id));
    int takeAt(int block, int take) =>
        take <= 0 ? take : ids[(stretch[block], take)] ?? 0;

    // Single kicks.
    final hits = <int, KickEdit>{};
    final empty = <int>{}; // places a kick was moved away from
    for (final e in edits.kicks.hits.values) {
      final b = blockOf(e.pos, e.take > 0 ? 0.2 : 0.01);
      if (b == n && !tail) lost++;
      for (final i in places[b] ?? const <int>[]) {
        double? was;
        if (e.from case final f?) {
          final of = blockOf(f);
          final near = [...?places[of]]
            ..sort((x, y) => (x - of - i + b).abs() - (y - of - i + b).abs());
          if (near.isNotEmpty) was = f + 16 * (near.first - of);
        }
        final to = e.copyWith(
          pos: e.pos + 16 * (i - b),
          from: was,
          take: takeAt(i, e.take),
        );
        hits[to.tick] = to;
        if (was != null) empty.add(tickOf(was));
      }
    }
    // (The planner's kick stays away from every place it was moved from, also
    // where the one that was moved is not beside it any more.)
    for (final e in edits.kicks.hits.values) {
      final f = e.from;
      if (f == null) continue;
      final b = blockOf(f);
      for (final i in places[b] ?? const <int>[]) {
        final x = KickEdit(f + 16 * (i - b), deleted: true);
        if (!empty.contains(x.tick)) hits.putIfAbsent(x.tick, () => x);
      }
    }
    Set<int> barsAt(Set<int> bars) => {
      for (final b in bars)
        for (final i in places[math.min(n, b ~/ 4)] ?? const <int>[])
          b + 4 * (i - math.min(n, b ~/ 4)),
    };

    final shell = ZaagEdits(
      input: edits.input,
      blocks: from.length,
      cut: cut,
      pitch: edits.pitch,
      parts: {for (final (i, b) in from.indexed) i: ?edits.parts[b]},
      arrangement: _frozen([for (final b in from) on[b]]),
      kicks: KickEdits(
        hits: hits,
        owned: barsAt(edits.kicks.owned),
        played: barsAt(edits.kicks.played),
      ),
      takes: takes,
      ending: edits.ending,
      designs: edits.designs,
      mix: _carriedMix(from, tail),
      studio: edits.studio.carried(from, blocks: blocks, tail: tail),
      // (Back where it was made: nothing is the user's own order any more.)
      order: sameBars(cut, _made.cut)
          ? _renderedEdits.order
          : SongOrder(edits.order?.from ?? edits.cut, a.seed ?? songSeed(a), [
              for (final b in from) a.diceOf(b),
            ], join: join),
      seams: seams,
    );
    final to = _viewOf(shell)!.a;
    final (melody, gone) = _carriedMelody(
      to,
      places,
      (t, near) => blockOf(kickPosOf(a, t), near),
      takeAt,
      barsAt,
    );
    return (
      ZaagEdits(
        input: shell.input,
        blocks: shell.blocks,
        cut: shell.cut,
        pitch: shell.pitch,
        parts: shell.parts,
        arrangement: shell.arrangement,
        kicks: shell.kicks,
        melody: melody,
        takes: takes,
        grid: EditGrid.of(to),
        ending: shell.ending,
        designs: shell.designs,
        mix: shell.mix,
        studio: shell.studio,
        order: shell.order,
        seams: seams,
      ),
      lost + gone,
    );
  }

  /// The mixer with every curve cut into the blocks [from]: each block sounds
  /// as loud as it did where it was. [tail]: the bars left over come along.
  MixEdits _carriedMix(List<int> from, bool tail) {
    var out = edits.mix;
    for (final t in MixTrack.values) {
      final was = out.of(t);
      if (was.curve.length < 2) continue; // (as loud everywhere)
      final points = <CurvePoint>[];
      for (var i = 0; i < from.length;) {
        var e = i + 1;
        while (e < from.length && from[e] == from[e - 1] + 1) {
          e++;
        }
        final by = 16.0 * (i - from[i]);
        final b0 = i == 0 && from[i] == 0 ? -16.0 : 16.0 * from[i];
        final last = e == from.length && (tail || from[e - 1] == blocks - 1);
        final b1 = last ? double.infinity : 16.0 * (from[e - 1] + 1);
        final inside = [
          for (final p in was.curve)
            if (p.$1 >= b0 && p.$1 < b1) p,
        ];
        // (The corner at an edge where there is none: a step at the join.)
        points.addAll([
          if ((i > 0 || from[i] > 0) && inside.firstOrNull?.$1 != b0)
            (b0 + by, was.curveAt(b0)),
          for (final p in inside) (p.$1 + by, p.$2),
          if (b1.isFinite) (b1 + by, was.curveAt(b1 - 1e-6)),
        ]);
        i = e;
      }
      out = out.put(t, was.copyWith(curve: points));
    }
    return out;
  }

  /// The melody's changes where [places] says its blocks are, on the beats of
  /// [to]; and how many were in the bars left over.
  ///
  /// The melody is written for the order of the parts: another one gets other
  /// notes, and a change to one of them would have nothing to be on. So a bar
  /// with changed notes keeps its melody as it is: its notes are the user's own
  /// from here on.
  (MelodyEdits, int) _carriedMelody(
    Analysis to,
    Map<int, List<int>> places,
    int Function(double t, double near) blockOf,
    int Function(int block, int take) takeAt,
    Set<int> Function(Set<int>) barsAt,
  ) {
    final m = edits.melody;
    if (m.isEmpty) return (m, 0);
    var lost = 0, id = m.nextId;
    double moved(double t, int by) =>
        math.max(0.0, kickTimeOf(to, kickPosOf(a, t) + 16 * by));
    final added = <AddedNote>[];
    for (final x in m.added) {
      final b = blockOf(x.t, x.take > 0 ? 0.2 : 0.05);
      final at = places[b] ?? const <int>[];
      if (at.isEmpty && b == blocks) lost++;
      for (final (k, i) in at.indexed) {
        added.add(
          AddedNote(
            k == 0 ? x.id : id++,
            moved(x.t, i - b),
            x.len,
            x.midi,
            kind: x.kind,
            sound: x.sound,
            take: takeAt(i, x.take),
          ),
        );
      }
    }
    final own = {
      for (final h in _plannedNotes)
        if (h.kind.voiced &&
            m.notes.containsKey(h.key) &&
            !m.ownBars.contains(h.bar))
          h.bar,
    };
    for (final x in melody) {
      final h = x.planned;
      if (h == null || !h.kind.voiced || !own.contains(h.bar)) continue;
      final e = m.notes[x.key];
      if (e?.off ?? false) continue;
      final b = math.min(blocks, h.bar ~/ 4);
      for (final i in places[b] ?? const <int>[]) {
        added.add(
          AddedNote(
            id++,
            moved(x.hit.t, i - b),
            x.hit.len.clamp(0.03, 8.0),
            x.hit.midi.clamp(24, 108),
            kind: h.kind,
            sound: e?.sound,
          ),
        );
      }
    }
    final notes = <String, NoteEdit>{};
    for (final h in _plannedNotes) {
      final e = m.notes[h.key];
      if (e == null || own.contains(h.bar)) continue;
      final b = math.min(blocks, h.bar ~/ 4);
      for (final i in places[b] ?? const <int>[]) {
        notes[h.copyWith(t: moved(h.t, i - b)).key] = e;
      }
    }
    return (
      MelodyEdits(
        sound: m.sound,
        blocks: {
          for (final e in m.blocks.entries)
            for (final i in places[e.key] ?? const <int>[]) i: e.value,
        },
        notes: notes,
        added: added,
        db: m.db,
        kindsOff: m.kindsOff,
        ownBars: barsAt({...m.ownBars, ...own}),
      ),
      lost,
    );
  }

  /// The cut that plays [bars], and whether its joins are still to be put in
  /// their places: those the edit was [made] with are known.
  (String, bool) _cutOf(List<_CutBar> bars, List<_CutBar> made) {
    if (bars.length == made.length &&
        [
          for (var i = 0; i < bars.length; i++) i,
        ].every((i) => bars[i] == made[i])) {
      return (_made.cut, false);
    }
    final known = <(int, int, PieceRole?), CutRange>{};
    var last = -1;
    for (final p in SongCut.of(_made.cut)?.pieces ?? const <CutPiece>[]) {
      for (final r in p.ranges) {
        if (last >= 0 && r.from != last) known[(last, r.from, p.role)] = r;
        last = r.to;
      }
    }
    final pieces = <CutPiece>[];
    var join = false;
    last = -1;
    for (final x in bars) {
      if (pieces.isEmpty || pieces.last.role != x.role) {
        pieces.add((role: x.role, ranges: []));
      }
      final ranges = pieces.last.ranges;
      if (ranges.isNotEmpty && x.bar == last) {
        final r = ranges.removeLast();
        ranges.add((from: r.from, to: x.bar + 1, early: r.early, soft: r.soft));
      } else {
        final k = known[(last, x.bar, x.role)];
        if (last >= 0 && x.bar != last && k == null) join = true;
        ranges.add((
          from: x.bar,
          to: x.bar + 1,
          early: k?.early ?? 0,
          soft: k?.soft ?? 0,
        ));
      }
      last = x.bar + 1;
    }
    return (SongCut(pieces).code, join);
  }
}

extension on _View {
  /// With the dice of [o].
  _View dice(SongOrder? o) =>
      o == null ? this : _View(a.withDice(o.seed, o.home), bars, notes);
}
