// The editor's keyboard, on the side of the edit: takes the user played go
// in, change and come out, and "Re-create" builds a part or the whole song
// from them. Each of these is one Undo step.
part of 'zaag_editor_controller.dart';

/// What "Re-create" did, for the editor to play it.
typedef Recreated = ({int from, int to});

/// The edit, and the way back from it, when a drag began.
typedef DragStart = ({ZaagEdits edits, List<String> undo});

/// Notes the user played as one tune, in the song bars [from, to) (see
/// [ZaagTakes._melodyPhrases]).
typedef _Phrase = ({
  int from,
  int to,
  List<TakeNote> notes,
  int take,
  RemixSound? sound,
});

extension ZaagTakes on ZaagEditorController {
  /// Why nothing can be recorded on this edit (null: it can).
  String? get whyNoTakes =>
      DjEdges.fromJson(result?.analysis?['djEdges'])?.blocks != null
      ? 'Recording works on edits of one song. This one has two.'
      : null;

  // ------------------------------------------------- for the whole editor

  /// Where a drag of the mouse starts (see [dragFrom]).
  DragStart get dragStart => (edits: edits, undo: [..._undo]);

  /// The edit as it was at [start], changed by [f]. However far the mouse
  /// went, and past every limit, a drag is one Undo step; back where it
  /// began it is none.
  void dragFrom(DragStart start, void Function() f) {
    final was = jsonEncode(start.edits.toJson());
    edits = start.edits;
    service.edits = edits;
    replan();
    f();
    final undo = [...start.undo, if (jsonEncode(edits.toJson()) != was) was];
    _undo
      ..clear()
      ..addAll(undo.skip(math.max(0, undo.length - 100)));
    _tell();
  }

  /// The selected melody notes [sec] seconds later (earlier under 0).
  void moveNotes(double sec) {
    final notes = selectedNotes;
    if (notes.isEmpty) return;
    var first = double.infinity, last = 0.0;
    for (final n in notes) {
      first = math.min(first, n.hit.t);
      last = math.max(last, n.hit.t);
    }
    final d = sec.clamp(-first, math.max(0.0, a.duration - 0.05 - last));
    if (d == 0) return;
    _onNotes(
      (_, e) => e.copyWith(move: e.move + d),
      (x) => x.copyWith(t: x.t + d),
    );
  }

  /// The selected melody notes [sec] seconds longer (shorter under 0).
  void stretchNotes(double sec) => _onNotes((n, e) {
    final len = n.hit.len;
    if (len <= 0) return e;
    return e.copyWith(len: e.len * math.max(0.06, len + sec) / len);
  }, (x) => x.copyWith(len: math.max(0.06, x.len + sec)));

  /// What a version of the changes as they are now keeps of its kicks.
  KeptKicks get keptKicks =>
      KeptKicks.of(edits, result!.bankNames, [for (final k in kicks) k.pos]);

  /// The changes are those of the version [v]; Undo takes it back.
  void goToVersion(EditVersion v) {
    final names = result!.bankNames;
    final e = v.editsOn(names);
    goTo(e, v.name, long: v.longOf(e, names));
  }

  /// The changes are [e] (a version kept before); Undo takes it back. [long]:
  /// how long its long kicks rang (see [KeptKicks.long]).
  void goTo(ZaagEdits e, String name, {Map<int, double> long = const {}}) {
    if (!_canShow(e)) {
      _say(
        '$name has parts of the song that are not in this edit any more. '
        'Zaagify! makes a new edit with all of them.',
      );
      _tell();
      return;
    }
    final to = _here(e), was = jsonEncode(edits.toJson());
    if (jsonEncode(to.toJson()) != was) {
      _commit(to, moved: !sameBars(to.cut, edits.cut));
      _clearUnder(long);
      // (Here already, without the kicks that were just taken out again.)
      if (jsonEncode(edits.toJson()) == was) _undo.removeLast();
    }
    _say('Back to $name (Undo takes it back).');
    _tell();
  }

  /// Takes out the kicks of the rhythm that play now while a kick of [long]
  /// still rang: the next kick cuts a long one, so they were not there. (The
  /// style has another rhythm by now, or this is another take of it.)
  void _clearUnder(Map<int, double> long) {
    var next = edits.kicks;
    for (final MapEntry(key: tick, value: beats) in long.entries) {
      final k = kickAt(tick);
      if (k == null) continue;
      for (final x in kicks) {
        if (x.pos > k.pos + kUnderLong &&
            x.pos < k.pos + beats - kUnderLong &&
            next.at(x.tick) == null) {
          next = next.put(KickEdit(x.pos, deleted: true));
        }
      }
    }
    if (identical(next, edits.kicks)) return;
    edits = service.edits = edits.withKicks(next);
    replan();
  }

  /// What the live sound can't play: it is heard after a Remake.
  List<String> get needRemake {
    final r = result;
    if (r == null) return const [];
    final was = r.options ?? const {}, now = service.options.toJson();
    bool other(String k) => was.containsKey(k) && was[k] != now[k];
    return [
      if (orderChanged) 'smooth joins between the parts you moved',
      if (other('ending')) 'the ending',
      if ([
        for (var i = 0; i < blocks; i++)
          if (plan.blockOn[i] &&
              edits.parts[i]?.sound !=
                  _renderedEdits.parts[_madeBlock(i)]?.sound)
            i,
      ].isNotEmpty)
        'the sound profile',
      if (other('kickEngine') || other('longSound')) 'the kick sound',
    ];
  }

  /// Why no take of [kind] can be recorded (null: it can).
  String? _whyNoTake(TakeKind kind) =>
      whyNoTakes ??
      // (What plays is the file, in the order it was made in.)
      (orderChanged
          ? 'You moved parts. Press Save song once to hear them there, then you '
                'can record on them.'
          : null) ??
      (kind == TakeKind.melody && !canMelody
          ? 'This edit was made with an older version. Press Save song once, '
                'then you can record a melody on it.'
          : null);

  List<Take> get takes => edits.takes;
  List<Take> takesOf(TakeKind kind) => [
    for (final t in edits.takes)
      if (t.kind == kind) t,
  ];

  /// The takes "Re-create" goes by.
  bool get hasPlayed => edits.takes.any((t) => !t.muted);

  /// The key's notes nearest to what was played, in the bar it was played in.
  int fitTo(double pos, int midi) =>
      fitNote(a, plan, (pos / 4 + 1e-6).floor(), midi);

  /// The note the song is on at [t] seconds, as a kick's key (D1 to C#2).
  int songKick(double t) {
    final bar = (kickPosOf(a, t) / 4 + 1e-6).floor();
    final pc = plan.barNotes.isEmpty
        ? a.key.root
        : plan.barNotes[bar.clamp(0, plan.barNotes.length - 1)];
    final low = (pc % 12 + 12) % 12;
    return 24 + (low < 2 ? low + 12 : low);
  }

  /// The synth the long kicks around block [block] sing with.
  HighTone highAt(int block) => highNear(plan, a, 4 * block);

  /// What was played goes into the edit as a take of its own; with [replace]
  /// in the place of those of its kind in the same bars. [notes]: as they
  /// were played.
  /// Null: there was nothing in it.
  Take? addTake(
    TakeKind kind,
    List<TakeNote> notes, {
    TakeTidy tidy = TakeTidy.tight,
    bool inKey = true,
    bool alone = true,
    bool replace = false,
    RemixSound? sound,
    HighTone high = HighTone.none,
  }) {
    final end = kickPosOf(a, a.duration);
    final own = [
      for (final n in notes)
        if (n.pos > -0.3 && n.pos < end - 0.05)
          TakeNote(math.max(0, n.pos), n.beats, n.midi),
    ]..sort((x, y) => x.pos.compareTo(y.pos));
    if (own.isEmpty || _whyNoTake(kind) != null) return null;
    var e = edits;
    final (from, to) = Take(id: 1, kind: kind, notes: own).bars;
    final over = [
      if (replace)
        for (final t in takesOf(kind))
          if (!t.muted && t.bars.$1 < to && t.bars.$2 > from) t,
    ];
    for (final t in over) {
      e = _takeOut(e, t, forget: true);
    }
    final take = Take(
      id: e.takes.fold(0, (m, t) => math.max(m, t.id)) + 1,
      kind: kind,
      notes: own,
      tidy: tidy,
      inKey: inKey,
      alone: alone,
      sound: sound,
      high: high,
    );
    e = _takeIn(e.withTakes([...e.takes, take]), take, clear: true);
    hitSel = {};
    noteSel = {};
    _commit(e);
    final (long, all) = (
      own.where((n) => heldLong(n.beats, a.beatSec)).length,
      own.length,
    );
    final what = kind == TakeKind.kicks
        ? 'Recorded $all kick${all == 1 ? '' : 's'}'
              '${long == 0
                  ? ''
                  : long == all
                  ? ', all long'
                  : ', $long of them long'}'
        : 'Recorded $all melody note${all == 1 ? '' : 's'}';
    final it = all == 1 ? 'it' : 'them';
    _say(
      over.isEmpty
          ? '$what. Press Play to hear $it, Undo takes $it out again.'
          : '$what over take ${over.map((t) => t.id).join(' and ')}. '
                'Undo brings the old one back.',
    );
    _tell();
    return take;
  }

  /// Take [id] changed by [f]: it lands again as it was played.
  void changeTake(int id, Take Function(Take) f) {
    final was = edits.takes.where((t) => t.id == id).firstOrNull;
    if (was == null) return;
    final now = f(was);
    if (jsonEncode(now.toJson()) == jsonEncode(was.toJson())) return;
    var e = _takeOut(edits, was);
    e = e.withTakes([for (final t in e.takes) t.id == id ? now : t]);
    // (Now alone in its bars: what "Re-create" wrote there goes, what was
    // made by hand stays.)
    final alone = now.alone && (!was.alone || was.muted);
    if (!now.muted) e = _takeIn(e, now, made: alone);
    _commit(e);
    _tell();
  }

  /// Take [id] is gone, and the edit's own notes are back in its bars.
  void removeTake(int id) {
    final t = edits.takes.where((t) => t.id == id).firstOrNull;
    if (t == null) return;
    _commit(_takeOut(edits, t, forget: true));
    _say('Take $id is out (Undo brings it back).');
    _tell();
  }

  /// [e] after what was changed of [kind] was taken back, everywhere or in
  /// the bars that are [back]: what was recorded there goes with it (a take
  /// that is switched off stays).
  ZaagEdits _takenBack(
    ZaagEdits e,
    TakeKind kind, [
    bool Function(int)? back,
  ]) => e.withTakes([
    for (final t in e.takes)
      if (t.kind != kind || t.muted) t else if (back != null) ?t.without(back),
  ]);

  /// The bars the takes of [kind] have for themselves in [e].
  static Set<int> _alone(ZaagEdits e, TakeKind kind) => {
    for (final t in e.takes)
      if (t.kind == kind && t.alone && !t.muted)
        for (var b = math.max(0, t.bars.$1); b < t.bars.$2; b++)
          if (!t.out.contains(b)) b,
  };

  List<AddedNote> _landMelody(Take t, int firstId) {
    final notes = tidyNotes(t.notes, tidy: t.tidy);
    var id = firstId;
    return [
      for (final n in notes)
        if (kickTimeOf(a, n.pos) case final from
            when from >= 0 && from < a.duration)
          AddedNote(
            id++,
            from,
            (kickTimeOf(a, n.end) - from).clamp(0.06, 8.0),
            (t.inKey ? fitTo(n.pos, n.midi) : n.midi).clamp(24, 108),
            sound: t.sound,
            take: t.id,
          ),
    ];
  }

  /// [e] with take [t] in it. [clear]: what was changed by hand or re-created
  /// in its bars before goes; [made]: only what was re-created.
  ZaagEdits _takeIn(
    ZaagEdits e,
    Take t, {
    bool clear = false,
    bool made = false,
  }) {
    final (from, to) = t.bars;
    bool mine(int bar) => bar >= from && bar < to && !t.out.contains(bar);
    if (t.kind == TakeKind.kicks) {
      var k = e.kicks;
      if ((clear || made) && t.alone) {
        for (final x in k.hits.values) {
          if (x.take != 0 || !clear && !x.gen) continue;
          if (mine((x.pos / 4 + 1e-3).floor())) k = k.remove(x.tick);
        }
        k = k.withOwned({
          for (final b in k.owned)
            if (!mine(b)) b,
        });
      }
      for (final x in landKicks(
        a: a,
        plan: plan,
        take: t,
        shiftAt: e.shiftAt,
        ratio: result!.kickRatio.toDouble(),
      )) {
        k = k.put(x);
      }
      return e.withKicks(k.withPlayed(_alone(e, TakeKind.kicks)));
    }
    final m = e.melody;
    bool goes(AddedNote n) =>
        t.alone &&
        (clear && n.take <= 0 || made && n.take < 0) &&
        mine((kickPosOf(a, n.t) / 4 + 1e-3).floor());

    final kept = [
      for (final n in m.added)
        if (!goes(n)) n,
    ];
    return e.withMelody(
      m.copyWith(
        added: [...kept, ..._landMelody(t, m.nextId)],
        ownBars: {...m.ownBars, ..._alone(e, TakeKind.melody)},
        // (What is played is heard, a lead switched off or not.)
        kindsOff: {...m.kindsOff}..remove(RemixKind.lead),
      ),
    );
  }

  /// [e] without the notes of take [t] ([forget]: and without the take).
  ZaagEdits _takeOut(ZaagEdits e, Take t, {bool forget = false}) {
    final rest = forget
        ? [
            for (final x in e.takes)
              if (x.id != t.id) x,
          ]
        : [for (final x in e.takes) x.id == t.id ? x.copyWith(muted: true) : x];
    var out = e.withTakes(rest);
    if (t.kind == TakeKind.kicks) {
      var k = e.kicks;
      final gone = <int>{};
      for (final x in e.kicks.hits.values) {
        if (x.take != t.id) continue;
        gone.add(x.tick);
        k = k.remove(x.tick);
      }
      // What an earlier take had struck on the same spots plays again.
      for (final o in rest.reversed) {
        if (o.kind != TakeKind.kicks || o.muted || o.id == t.id) continue;
        for (final x in landKicks(
          a: a,
          plan: plan,
          take: o,
          shiftAt: e.shiftAt,
          ratio: result!.kickRatio.toDouble(),
        )) {
          if (gone.contains(x.tick) && k.at(x.tick) == null) k = k.put(x);
        }
      }
      return out.withKicks(k.withPlayed(_alone(out, TakeKind.kicks)));
    }
    final m = e.melody;
    final (from, to) = t.bars;
    return out = out.withMelody(
      m.copyWith(
        added: [
          for (final n in m.added)
            if (n.take != t.id) n,
        ],
        ownBars: {
          for (final b in m.ownBars)
            if (!t.alone || b < from || b >= to) b,
          ..._alone(out, TakeKind.melody),
        },
      ),
    );
  }

  /// The bars of every take of [kind] that plays: "Re-create" leaves them as
  /// they were played.
  Set<int> _takeBars(TakeKind kind) => {
    for (final t in takesOf(kind))
      if (!t.muted)
        for (var b = math.max(0, t.bars.$1); b < t.bars.$2; b++)
          if (!t.out.contains(b)) b,
  };

  /// What the user played as a melody, in phrases of the bars [from, to):
  /// takes over the same bars are one, and so are takes that follow on each
  /// other up to eight bars; a longer one is read eight bars at a time.
  List<_Phrase> _melodyPhrases(ZaagPlan plan) {
    final mine = [
      for (final t in takesOf(TakeKind.melody))
        if (!t.muted) t,
    ]..sort((x, y) => x.bars.$1.compareTo(y.bars.$1));
    final groups = <(int, int, List<Take>)>[];
    for (final t in mine) {
      final (from, to) = t.bars;
      final last = groups.lastOrNull;
      if (last != null &&
          (from < last.$2 || from == last.$2 && to - last.$1 <= 8)) {
        groups.last = (last.$1, math.max(last.$2, to), [...last.$3, t]);
      } else {
        groups.add((from, to, [t]));
      }
    }
    final out = <_Phrase>[];
    for (final (from, to, of) in groups) {
      final last = of.reduce((x, y) => y.id > x.id ? y : x);
      final notes = [
        for (final t in of)
          for (final n in tidyNotes(t.notes, tidy: t.tidy))
            TakeNote(
              n.pos,
              n.beats,
              t.inKey
                  ? fitNote(a, plan, (n.pos / 4 + 1e-6).floor(), n.midi)
                  : n.midi,
            ),
      ]..sort((x, y) => x.pos.compareTo(y.pos));
      // (A short loop played for long is there once.)
      final long = to - from >= 12 && UserPhrase.of(notes)?.bars == 8;
      for (var b = from; b == from || long && b + 2 <= to; b += 8) {
        final part = [
          for (final n in notes)
            if (!long || n.pos >= 4 * b - 0.2 && n.pos < 4 * b + 31.8) n,
        ];
        if (part.isEmpty) continue;
        out.add((
          from: b,
          to: long ? math.min(to, b + 8) : to,
          notes: part,
          take: last.id,
          sound: last.sound,
        ));
      }
    }
    return out;
  }

  /// The melody of [e] with new notes in those of [bars] that get one ([song]:
  /// the drops, and the parts the user played a melody in), those bars, and
  /// whether another press gives other ones. [plan]: the edit with the kicks
  /// it plays over. The new notes made here before are out, also where there
  /// are none now.
  (MelodyEdits, Set<int>, bool) _recreateMelody(
    ZaagEdits e,
    ZaagPlan plan,
    Set<int> bars,
    RecreateHow how,
    int seed,
    bool song,
  ) {
    final m = e.melody;
    final phrases = canMelody ? _melodyPhrases(plan) : const <_Phrase>[];
    if (phrases.isEmpty) return (m, const {}, false);
    final keep = _takeBars(TakeKind.melody);
    bool inPart(_Phrase x, Part p) => x.from < 4 * p.to && x.to > 4 * p.from;
    final newest = phrases.reduce((x, y) => y.take >= x.take ? y : x);

    // The bars each phrase goes to: a part plays what was played in it (more
    // than one: eight bars each, in turn), any other one the newest.
    final target = <int>{};
    final spans = <_Phrase, List<(int, int)>>{};
    for (final p in parts) {
      var of = phrases.where((x) => inPart(x, p)).toList();
      if (song && !p.kicks && of.isEmpty) continue;
      if (of.isEmpty) of = phrases.where((x) => x.take == newest.take).toList();
      var end = -1, was = -1;
      for (var b = 4 * p.from; b < 4 * p.to && b < a.bars; b++) {
        if (!bars.contains(b) || keep.contains(b)) continue;
        target.add(b);
        final eight = of.length == 1 ? 0 : (b - 4 * p.from) ~/ 8;
        final l = spans[of[eight % of.length]] ??= [];
        if (end == b && was == eight) {
          l.last = (l.last.$1, b + 1);
        } else {
          l.add((b, b + 1));
        }
        (end, was) = (b + 1, eight);
      }
    }

    // (Nor does one made before stay in bars the user has for himself. What
    // he played together with stays.)
    final alone = _alone(e, TakeKind.melody);
    final clear = {...target, ...bars.where(alone.contains)};
    int barOf(AddedNote n) => (kickPosOf(a, n.t) / 4 + 1e-3).floor();
    final kept = [
      for (final n in m.added)
        if (n.take != kRecreated || !clear.contains(barOf(n))) n,
    ];
    List<AddedNote> make(int seed) {
      final out = <AddedNote>[];
      for (final MapEntry(key: x, value: l) in spans.entries) {
        out.addAll(
          recreateMelody(
            a: a,
            plan: plan,
            style: arrangeStyle(service.options.style),
            notes: x.notes,
            spans: l,
            keep: keep,
            seed: seed,
            how: how,
            sound: x.sound,
            firstId: m.nextId + out.length,
          ),
        );
      }
      return out;
    }

    String sig(Iterable<AddedNote> l) => [
      for (final n in l)
        '${(n.t * 1000).round()} ${(n.len * 1000).round()} ${n.midi}',
    ].join(',');
    final (made, more) = _another(
      make,
      sig,
      now: sig(
        m.added.where((n) => n.take == kRecreated && clear.contains(barOf(n))),
      ),
      seed: seed,
      once: how == RecreateHow.exact,
    );
    return (
      m.copyWith(
        added: [...kept, ...made],
        ownBars: {
          for (final b in m.ownBars)
            if (!clear.contains(b)) b,
          ...alone,
          if (made.isNotEmpty) ...target,
        },
      ),
      made.isEmpty ? const {} : target,
      more,
    );
  }

  /// What [make] gives for [seed], or for the next one that isn't what plays
  /// [now] ([sig]: how two are told apart), and whether there is more than
  /// one. [once]: it has nothing to choose.
  static (T, bool) _another<T>(
    T Function(int seed) make,
    String Function(T x) sig, {
    required String now,
    required int seed,
    required bool once,
  }) {
    T? pick;
    final seen = <String>{};
    late T last;
    for (var i = 0; i < (once ? 1 : 12); i++) {
      last = make(seed + i);
      final s = sig(last);
      seen.add(s);
      if (pick == null && s != now) pick = last;
      if (pick != null && seen.length > 1) break;
    }
    return (pick ?? last, seen.length > 1);
  }

  /// The blocks "Re-create" works on: the picked ones, else the part at
  /// block [fallback].
  (int, int) recreateBlocks({bool song = false, required int fallback}) {
    if (song) return (0, blocks);
    final s = selection;
    if (s != null) return s;
    final p = partAt(fallback.clamp(0, math.max(0, blocks - 1)));
    return p == null ? (fallback, fallback + 1) : (p.from, p.to);
  }

  /// "Drop 1" / "bars 9-24": what "Re-create this part" works on.
  String recreateTitle({required int fallback}) {
    final (from, to) = recreateBlocks(fallback: fallback);
    for (final p in parts) {
      if (p.from == from && p.to == to) return p.label;
    }
    return 'bars ${4 * from + 1}-${4 * to}';
  }

  /// New kicks and a new melody for a part ([song]: the whole song) made from
  /// what the user played, as [how] says; what they played stays. Pressed
  /// again it makes others. Null: there was nothing to do (the status says
  /// why).
  Recreated? recreate({
    bool song = false,
    required int fallback,
    required RecreateHow how,
  }) {
    Recreated? no(String why) {
      _say(why);
      _tell();
      return null;
    }

    if (whyNoTakes case final String why) return no(why);
    if (!hasPlayed) return no('Record some notes first, then press this.');
    final (from, to) = recreateBlocks(song: song, fallback: fallback);
    final all = {for (var b = 4 * from; b < 4 * to; b++) b};
    final edge = _mixable(all);
    final seed = _regenRandom.nextInt(1 << 30);
    var e = edits;
    final wrote = <int>{};

    // The kicks.
    final played = [
      for (final x in e.kicks.hits.values)
        if (x.take > 0) x,
    ];
    var more = false;
    if (played.isNotEmpty) {
      var bare = e.kicks.withOwned(e.kicks.owned.difference(all));
      for (final x in e.kicks.hits.values) {
        if (all.contains(x.bar) && x.gen) bare = bare.remove(x.tick);
      }
      final base = _planWith(e.withKicks(bare), previewOptions());
      final phrases = kickPhrases(
        a,
        plan,
        played,
        shiftAt: e.shiftAt,
        along: {
          for (final t in takesOf(TakeKind.kicks))
            if (!t.alone) t.id,
        },
      );
      RecreatedKicks from(
        List<KickPhrase> phrases,
        KickEdits k,
        ZaagPlan base,
        int seed,
      ) => recreateKicks(
        a: a,
        base: base,
        edits: k,
        phrases: phrases,
        bars: all,
        keep: _takeBars(TakeKind.kicks),
        plain: edge,
        how: how,
        seed: seed,
        high: takesOf(TakeKind.kicks).where((t) => !t.muted).lastOrNull?.high,
        shiftAt: e.shiftAt,
        ratio: result!.kickRatio.toDouble(),
      );
      // What was played over other kicks goes over the new ones too.
      final own = phrases.where((p) => !p.along).toList();
      final over = phrases.where((p) => p.along).toList();
      final alone = _alone(e, TakeKind.kicks);
      final (r, others) = _another(
        (seed) {
          var r = from(own.isEmpty ? over : own, bare, base, seed);
          if (own.isNotEmpty && over.isNotEmpty) {
            final on = _planWith(e.withKicks(r.kicks), previewOptions());
            r = RecreatedKicks(from(over, r.kicks, on, seed).kicks, r.bars);
          }
          // (Bars that got no new ones keep what they had.)
          final left = all.difference(r.bars).difference(alone);
          var k = r.kicks;
          for (final x in e.kicks.hits.values) {
            if (x.gen && left.contains(x.bar)) k = k.put(x);
          }
          return RecreatedKicks(
            k.withOwned({...k.owned, ...e.kicks.owned.intersection(left)}),
            r.bars,
          );
        },
        (r) => jsonEncode(r.kicks.toJson()),
        now: jsonEncode(e.kicks.toJson()),
        seed: seed,
        once: how == RecreateHow.exact,
      );
      if (r.bars.isNotEmpty) {
        e = e.withKicks(r.kicks);
        wrote.addAll(r.bars);
        more = others;
      }
    }
    // The melody, over the kicks as they are now.
    final newKicks = wrote.isNotEmpty;
    final kicksNow = newKicks ? _planWith(e, previewOptions()) : plan;
    final (m, bars, others) = _recreateMelody(
      e,
      kicksNow,
      all.difference(edge),
      how,
      seed,
      song,
    );
    final gone = bars.isEmpty && m.added.length < e.melody.added.length;
    e = e.withMelody(m);
    if (bars.isNotEmpty) {
      wrote.addAll(bars);
      more = more || others;
    }
    final tunes = takesOf(TakeKind.melody).any((t) => !t.muted);
    if (wrote.isEmpty) {
      if (gone) {
        _commit(e);
        return no(
          'The long kicks sing here, so the melody made before is out. '
          'Undo brings it back.',
        );
      }
      return no(
        edge.length == all.length
            ? 'This is the plain start or end that DJs mix with, so it stays '
                  'as it is. Pick a drop instead.'
            : played.isNotEmpty &&
                  ![
                    for (var i = from; i < to; i++) plan.blockOn[i],
                  ].contains(true)
            ? 'This part has no kicks. Click a purple part (a drop) in the '
                  'top row, then press this again.'
            : tunes
            ? 'There is no room for a melody here: the long kicks sing, or it '
                  'is all played by you. Pick another part.'
            : 'There is nothing to change here: it is all played by you.',
      );
    }
    // (Not where it is all played by the user.)
    final waits =
        tunes &&
        bars.isEmpty &&
        all.difference(_takeBars(TakeKind.melody)).isNotEmpty;
    final name = song ? 'The whole song' : recreateTitle(fallback: fallback);
    _flashBars(wrote);
    _commit(e);
    _say(
      '$name now plays '
      '${!newKicks
          ? 'a melody'
          : bars.isEmpty
          ? 'kicks'
          : 'kicks and a melody'} '
      'made from your notes. '
      '${waits ? 'The melody waits '
                'here: the long kicks sing. ' : ''}'
      '${more ? 'Press again for another one. ' : ''}'
      'Undo takes it back.',
    );
    _tell();
    return (from: from, to: to);
  }
}
