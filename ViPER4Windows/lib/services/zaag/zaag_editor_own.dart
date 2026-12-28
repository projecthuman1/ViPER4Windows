// The editor's side of the kicks the user designed: on a part, on a single
// kick, and back again. An edit keeps full copies of all it plays, so what is
// changed or deleted under Mine later changes nothing here; the copies are
// brought and taken away with every step ([ZaagEditorController._withOwn]).
part of 'zaag_editor_controller.dart';

/// A kick of the user's that a kick of the edit plays. [style]: its name as a
/// style ([ownStyleName]); [bank]: as a bank ([SynthBank.name]); [kick]: the
/// copy the edit has. [pack]: the collection it comes with, if any.
typedef OwnKickAt = ({
  String style,
  String bank,
  KickDesign kick,
  KickCollection? pack,
});

/// How a kick or a collection an edit plays stands to what is under Mine.
enum OwnState {
  /// It is there, and the same. (Or it is not known what is there.)
  kept,

  /// It was changed there since.
  changed,

  /// It is there no more, or it never was.
  onlyHere,
}

/// One entry of a list of the user's kicks: [name] is what is picked
/// ([ownStyleName]), [main] the kick to show, [pack] null for a single kick.
typedef OwnChoice = ({
  String name,
  String label,
  KickDesign main,
  KickCollection? pack,
  OwnState state,
});

const _onlyHere = '(only in this edit)';

extension ZaagOwnKicks on ZaagEditorController {
  /// Whether kicks of the user's can play here: not among recorded ones.
  bool get canOwnKicks => ready && _synth;

  // ------------------------------------------------------------- the lists

  /// The user's kicks and collections as they are under Mine, and behind them
  /// those that only this edit has (or has another version of).
  List<OwnChoice> get ownChoices {
    if (!ready) return const [];
    final lib = designs.library;
    final out = <OwnChoice>[
      for (final p in lib.collections)
        if (p.kicks.map(lib.kick).nonNulls.firstOrNull case final main?)
          (
            name: ownStyleName(p.ref),
            label: p.name,
            main: lib.kick(p[KickJob.main]) ?? main,
            pack: p,
            state: OwnState.kept,
          ),
      for (final k in lib.kicks)
        (
          name: ownStyleName(k.ref),
          label: k.name,
          main: k,
          pack: null,
          state: OwnState.kept,
        ),
    ];
    if (_editDesigns case final u?) {
      bool listed(String ref) => out.any((c) => c.name == ownStyleName(ref));
      final inside = {for (final p in u.packs) ...p.kicks.nonNulls};
      for (final p in u.packs) {
        final main =
            u.kick(p[KickJob.main] ?? '') ??
            p.kicks.nonNulls.map(u.kick).nonNulls.firstOrNull;
        if (main == null || listed(p.ref)) continue;
        out.add((
          name: ownStyleName(p.ref),
          label: p.name,
          main: main,
          pack: p,
          state: stateOf(ownStyleName(p.ref)),
        ));
      }
      for (final k in u.defs) {
        if (listed(k.ref) || inside.contains(k.ref)) continue;
        out.add((
          name: ownStyleName(k.ref),
          label: k.name,
          main: k,
          pack: null,
          state: stateOf(ownStyleName(k.ref)),
        ));
      }
    }
    return out;
  }

  /// All copies this edit has: with its changes, and in its settings.
  DesignUse? get _editDesigns {
    final u = edits.designs, o = service.options.designs;
    return u == null ? o : o?.plus(u) ?? u;
  }

  /// How the kick or collection [name] stands to what is under Mine.
  OwnState stateOf(String name) {
    final ref = splitRef(refOfStyle(name));
    if (ref == null || !designs.isLoaded) return OwnState.kept;
    final lib = designs.library, id = ref.id;
    if (DesignRegistry.pack(refOfStyle(name)!) case final p?) {
      final now = lib.collection(id);
      if (now == null) return OwnState.onlyHere;
      if (now.rev == p.rev) return OwnState.kept;
      String? sound(KickDesign? k) => k?.sound;
      for (var i = 0; i < kPlaces; i++) {
        final was = p.kicks[i] == null
            ? null
            : DesignRegistry.kick(p.kicks[i]!);
        if (sound(was) != sound(lib.kick(now.kicks[i]))) {
          return OwnState.changed;
        }
      }
      return OwnState.kept;
    }
    final now = lib.kick(id);
    return now == null
        ? OwnState.onlyHere
        : now.sound == DesignRegistry.kick(refOfStyle(name)!)?.sound
        ? OwnState.kept
        : OwnState.changed;
  }

  /// What the user called [name], and that nobody but this edit has it.
  String ownLabel(String name) =>
      '${styleTitle(name)}'
      '${switch (stateOf(name)) {
        OwnState.onlyHere => ' $_onlyHere',
        // (The one under Mine has the same name.)
        OwnState.changed => ' (from before)',
        OwnState.kept => '',
      }}';

  /// Makes [name] known here, from Mine if it has to be; whether it is.
  bool _know(String name) {
    if (DesignRegistry.own(name) != null) return true;
    final ref = splitRef(refOfStyle(name));
    if (ref == null) return false;
    DesignRegistry.use(designs.library.use(ref.id));
    return DesignRegistry.own(name) != null;
  }

  // ------------------------------------------------------------ what plays

  /// The kick of the user's that [k] plays; null: one of the app's.
  OwnKickAt? ownKickOf(PlanKick k) => _ownOnBank(k.hit.bank);

  OwnKickAt? _ownOnBank(int bank) =>
      _ownBanks.putIfAbsent(bank, () => _ownIn(plan, bank));

  static OwnKickAt? _ownIn(ZaagPlan p, int bank) {
    final f = p.flavors[bank];
    if (f is! DesignFlavor) return null;
    var first = bank;
    while (identical(p.flavors[first - 1], f)) {
      first--;
    }
    final own = DesignRegistry.own(f.id);
    if (own == null) return null;
    final names = SynthBank.of(own);
    if (bank - first >= names.length) return null;
    final kick = f.place(bank - first);
    return (
      style: f.id,
      bank: names[bank - first].name,
      kick: DesignRegistry.kick(kick.ref) ?? kick,
      pack: DesignRegistry.pack(refOfStyle(f.id)!),
    );
  }

  /// Whether any kick of the edit is one of the user's.
  bool get hasOwnKicks => kicks.any((k) => ownKickOf(k) != null);

  /// Whether the user put kick [k] on a kick of theirs (and not on its whole
  /// part).
  bool ownByHand(PlanKick k) {
    final own = editAt(k.tick)?.snap?.own;
    if (own == null) return false;
    final p = partAt(blockAt(starts, k.planned.t + 1e-3));
    final run = p == null ? null : runEdit(edits, p.from, p.to);
    return ![
      if (p != null) styleOfPart(p),
      ?run?.flavor,
    ].any((x) => refOfStyle(x) != null && own.contains(' $x '));
  }

  /// The first selected kick that plays one of the user's, and what it is.
  OwnKickAt? get selectedOwn {
    for (final k in selectedKicks) {
      if (ownKickOf(k) case final x?) return x;
    }
    return null;
  }

  // ------------------------------------------------------------- one kick

  /// The selected kicks play [d], each on its own note. As long as they were,
  /// or with [itsLength] as long as [d] was made (and what is under it goes).
  void useMyKick(KickDesign d, {bool itsLength = false}) {
    final sel = selectedKicks;
    if (sel.isEmpty) {
      _say('Click a kick on the timeline first.');
      _tell();
      return;
    }
    if (!canOwnKicks) return;
    DesignRegistry.register([d]);
    final own = DesignRegistry.own(ownStyleName(d.ref));
    if (own == null) return;
    final name = SynthBank.of(own).first.name;
    var next = edits.kicks;
    for (final k in sel) {
      final e = next.at(k.tick);
      var snap = (e?.snap ?? KickSnap.of(k.planned))
          .withBank(0, own: name)
          .withMove(null);
      // (The kick itself held, and no other sound in its place.)
      if (snap.hold case final h?) {
        snap = snap.withHold(h.copyWith(own: true, high: HighTone.none, at: 0));
      }
      next = next.put(
        (e ?? KickEdit(k.pos)).copyWith(
          mark: KickMark.keep,
          snap: snap,
          semi: k.planned.shift,
          auto: _autoOf(k, e),
          gen: false,
        ),
      );
    }
    // (One press, one step back.)
    final steps = [..._undo], was = jsonEncode(edits.toJson());
    _commitKicks(next);
    if (itsLength) {
      final first = sel.first.tick;
      final to = d.beats / _perBeatAt(sel.first.hit.t);
      resizeKicks(0, to: to);
      // (A beat long and with a gallop: a short kick would not have it.)
      if (kickAt(first) case final k?
          when k.hit.hold == null && to > 0.5 && d.asMove != null) {
        _holdSelected(to);
      }
      if (jsonEncode(edits.toJson()) != was) {
        _undo
          ..clear()
          ..addAll([...steps, was].skip(math.max(0, steps.length - 99)));
      }
    }
    final n = sel.length;
    _say(
      n == 1
          ? 'This kick is now ${d.name}.'
          : 'These $n kicks are now ${d.name}.',
    );
    _tell();
  }

  /// The selected kicks held for [beats] beats.
  void _holdSelected(double beats) {
    var next = edits.kicks;
    for (final k in selectedKicks) {
      final e = next.at(k.tick), s = e?.snap;
      if (e == null || s == null || s.hold != null) continue;
      final h = _holdLike(k).copyWith(beats: beats, beatSec: a.beatSec);
      next = next.put(e.copyWith(snap: s.withHold(h)));
    }
    _commitKicks(next);
  }

  /// Kick beats per beat of the song at [t] seconds.
  double _perBeatAt(double t) {
    var n = result!.kickRatio.toDouble();
    for (final p in plan.scriptParts) {
      if (p.startSec <= t + 1e-3) n = p.perBar / 4;
    }
    return n;
  }

  /// Whether a selected kick was put on one of the user's.
  bool get canGiveBack => selectedKicks.any(ownByHand);

  /// The selected kicks play what they would without the user's kick; where
  /// they are, how long and on which note stays.
  void giveBackKicks() {
    final sel = selectedKicks.where(ownByHand).toList();
    if (sel.isEmpty) return;
    var bare = edits.kicks;
    for (final k in kicks) {
      if (ownByHand(k)) bare = bare.remove(k.tick);
    }
    final without = _planWith(edits.withKicks(bare), previewOptions());
    final there = planKicksOf(without, a);
    PlanKick? near(double pos, bool long) {
      PlanKick? best;
      double cost(PlanKick k) =>
          (k.pos - pos).abs() + ((k.planned.hold != null) == long ? 0 : 4);
      for (final k in there) {
        if (k.planned.hp > 0 && k.planned.duck <= 0) continue;
        if (best == null || cost(k) < cost(best)) best = k;
      }
      return best;
    }

    var next = edits.kicks;
    for (final k in sel) {
      final e = next.at(k.tick)!, s = e.snap!;
      final spot = tickOf(e.from ?? e.pos);
      final own = there.where((x) => x.tick == spot).firstOrNull;
      final like = own ?? near(e.pos, s.hold != null);
      if (like == null) continue;
      final h = like.planned.hold;
      var snap = s.withBank(
        like.planned.bank,
        own: like.planned.own ?? _ownIn(without, like.planned.bank)?.bank,
      );
      if (s.hold case final now?) {
        snap = snap.withHold(
          (h ?? _holdLike(k)).copyWith(
            beats: now.beats,
            beatSec: a.beatSec,
            end: now.end,
          ),
        );
        if (h != null) snap = snap.withMove(like.planned.move);
      }
      final asPlanned =
          own != null &&
          e.from == null &&
          !e.added &&
          e.take == 0 &&
          !edits.kicks.owned.contains(k.bar) &&
          e.semi == own.planned.shift &&
          jsonEncode(snap.toJson()) ==
              jsonEncode(KickSnap.of(own.planned).toJson());
      next = asPlanned ? next.remove(e.tick) : next.put(e.copyWith(snap: snap));
    }
    _commitKicks(next);
    _say(
      sel.length == 1
          ? 'It plays its own kick again.'
          : 'They play their own kicks again.',
    );
    _tell();
  }

  // --------------------------------------------------------------- gallops

  /// Whether the long kick [k] can have a gallop of its own.
  bool canGallop(PlanKick k) {
    final h = k.hit.hold;
    if (h == null || h.beats * _perBeatAt(k.hit.t) < 1 || !canOwnKicks) {
      return false;
    }
    final f = plan.flavors[k.hit.bank];
    if (f is DesignFlavor) return true;
    if (!holdsItself(f, k.hit, previewOptions().longSound) &&
        previewOptions().longSound != LongSound.kick) {
      return false;
    }
    if (f != null) return true;
    final names = result!.bankNames;
    final b = names.isEmpty
        ? null
        : SynthBank.named(names[k.hit.bank % names.length]);
    return b != null && b.growl == null && baseOfBank(b) != null;
  }

  /// The gallop the user (or the plan) laid over [k]; null: the kick's own.
  Gallop? gallopOf(PlanKick k) => k.planned.move?.beats.first.gallop;

  /// The selected long kicks move like [g]; null: as the kick itself does.
  void setKickGallop(Gallop? g) {
    var next = edits.kicks;
    var n = 0;
    for (final k in selectedKicks) {
      if (!canGallop(k)) continue;
      final e = next.at(k.tick);
      final snap = e?.snap ?? KickSnap.of(k.planned);
      n++;
      next = next.put(
        (e ?? KickEdit(k.pos)).copyWith(
          mark: KickMark.keep,
          snap: snap.withMove(
            g == null || g == Gallop.own ? null : HitMove([BeatMove(g)]),
          ),
          semi: k.planned.shift,
          auto: _autoOf(k, e),
          gen: false,
        ),
      );
    }
    if (n == 0) return;
    _commitKicks(next);
    _say('Gallop: ${(g ?? Gallop.own).label.toLowerCase()}.');
    _tell();
  }

  // ------------------------------------------------------------ whole part

  /// The selected drops play the kick or collection [name]: in the rhythm it
  /// was made with, or with [rhythmHere] in the one the part has.
  void useMyKickOnPart(String name, {bool rhythmHere = false}) {
    if (!canOwnKicks || !_know(name)) return;
    if (_selRuns.isEmpty) {
      _say('Pick a part with kicks first.');
      _tell();
      return;
    }
    _perRun((b, run) {
      if (!rhythmHere) {
        return b.copyWith(
          style: name,
          flavor: null,
          pattern: null,
          groove: null,
          sound: null,
        );
      }
      return b.copyWith(
        style: refOfStyle(run.style) == null ? run.style : null,
        flavor: name,
        sound: null,
      );
    });
    _say('$selectionTitle now plays ${styleTitle(name)}.');
    _tell();
  }

  /// What of the user's the first selected drop was put on; null: nothing.
  String? get partOwn {
    final r = shownRun;
    return [r.style, r.flavor].where((x) => refOfStyle(x) != null).firstOrNull;
  }

  /// The selected drops play the kicks of their style again.
  void giveBackPart() {
    _perRun(
      (b, run) => b.copyWith(
        style: refOfStyle(run.style) == null ? run.style : null,
        flavor: refOfStyle(run.flavor) == null ? run.flavor : null,
      ),
    );
    _say('$selectionTitle plays its own kicks again.');
    _tell();
  }

  // ------------------------------------------------------------ and Mine

  /// Puts the copy [name] this edit has under Mine; the edit stays as it is.
  void keepInMine(String name) {
    final ref = refOfStyle(name);
    if (ref == null) return;
    var lib = designs.library;
    final day = dayOf(DateTime.now());

    /// The id [k] has under Mine then; null: there is no more room.
    String? keep(KickDesign k) {
      final now = lib.kick(k.id);
      if (now != null && now.sound == k.sound) return k.id;
      if (lib.kicksFull) return null;
      final x = now == null
          ? k
          : k.copyWith(id: newKickId(taken: lib.taken), rev: 1);
      lib = lib.putKick(x.made.isEmpty ? x.copyWith(made: day) : x);
      return x.id;
    }

    var ok = true;
    if (DesignRegistry.pack(ref) case final p?) {
      final ids = [
        for (final r in p.kicks)
          switch (r == null ? null : DesignRegistry.kick(r)) {
            final k? => keep(k),
            null => null,
          },
      ];
      ok =
          !lib.collectionsFull &&
          [
            for (final (i, r) in p.kicks.indexed)
              r == null || DesignRegistry.kick(r) == null || ids[i] != null,
          ].every((x) => x);
      if (ok) {
        final id = lib.collection(p.id) == null
            ? p.id
            : newCollectionId(taken: lib.taken);
        lib = lib.putCollection(
          KickCollection(
            id: id,
            rev: id == p.id ? p.rev : 1,
            name: p.name,
            lean: p.lean,
            kicks: ids,
            extra: p.extra,
          ),
        );
      }
    } else if (DesignRegistry.kick(ref) case final k?) {
      ok = keep(k) != null;
    } else {
      return;
    }
    if (ok) designs.put(lib);
    _say(
      ok
          ? '${styleTitle(name)} is under Mine now.'
          : 'There is no more room under Mine. Delete a kick there first.',
    );
    _tell();
  }

  /// Everything in this edit that plays [name] plays what it is under Mine by
  /// now.
  void useNewVersion(String name) {
    final ref = splitRef(refOfStyle(name));
    final use = ref == null ? null : designs.library.use(ref.id);
    if (use == null) return;
    DesignRegistry.use(use);
    final to = ownStyleName(use.ref);
    if (to == name) return;
    String? now(String? x) => x == name ? to : x;
    var next = edits.updateBlocks(
      edits.parts.keys.toList(),
      (b) => b.copyWith(style: now(b.style), flavor: now(b.flavor)),
    );
    next = next.withKicks(
      next.kicks.onNames((x) => (0, x.replaceFirst(' $name ', ' $to '))),
    );
    if (jsonEncode(next.toJson()) == jsonEncode(edits.toJson())) return;
    _commit(next);
    _say('${styleTitle(to)}: the new one plays now. Undo takes it back.');
    _tell();
  }

  /// What the designer is to show for the copy [k]: the kick as it is under
  /// Mine, or the edit's where it is there no more.
  KickDesign kickToOpen(KickDesign k) => designs.library.kick(k.id) ?? k;

  // ---------------------------------------------------------- to hear it first

  /// The first kick of the selection that can be heard as it is.
  PlanKick? get firstKickHere {
    final s = selection;
    final here = [
      for (final k in kicks)
        if (s == null || k.block >= s.$1 && k.block < s.$2) k,
    ];
    return here.where((k) => k.hit.hp <= 0 && k.hit.lp <= 0).firstOrNull ??
        here.firstOrNull;
  }

  /// The kick to show for [name] (of a collection its main one).
  KickDesign? mainKickOf(String name) =>
      switch (DesignRegistry.own(name)?.flavors.first) {
        final DesignFlavor f => f.place(0),
        _ => null,
      };

  /// How [k] would sound with the kick [d] on it; nothing is changed.
  KickHit hitWith(PlanKick k, KickDesign d, {bool itsLength = false}) {
    DesignRegistry.register([d]);
    final own = DesignRegistry.own(ownStyleName(d.ref));
    if (own == null) return k.hit;
    var h = k.hit
        .onBank(k.hit.bank, SynthBank.of(own).first.name)
        .withMove(null);
    if (h.hold case final hold?) {
      h = h.withHold(hold.copyWith(own: true, high: HighTone.none, at: 0));
    }
    if (!itsLength) return h;
    final beats = d.beats / _perBeatAt(h.t);
    if (beats <= 0.5) {
      return h.hold == null ? h.withLen(beats * a.beatSec) : h;
    }
    final hold = (h.hold ?? _holdLike(k)).copyWith(
      beats: beats,
      beatSec: a.beatSec,
      own: true,
      high: HighTone.none,
      at: 0,
    );
    return h.withLen(hold.len, fade: kHoldFade).withHold(hold);
  }

  // ------------------------------------------------------- with every step

  /// [e] with a copy of every kick of the user's it plays, and of no other.
  /// (One that is held is held itself, whatever long kicks are made of.)

  ZaagEdits _withOwn(ZaagEdits e) {
    var kicks = e.kicks;
    for (final x in e.kicks.hits.values) {
      final s = x.snap;
      if (s == null) continue;
      if (s.own == null || s.hold == null || s.hold!.own) continue;
      kicks = kicks.put(
        x.copyWith(snap: s.withHold(s.hold!.copyWith(own: true))),
      );
    }
    var out = identical(kicks, e.kicks) ? e : e.withKicks(kicks);
    final has = {
      for (final p in out.designs?.packs ?? const <KickCollection>[])
        ownStyleName(p.ref),
      for (final d in out.designs?.defs ?? const <KickDesign>[])
        ownStyleName(d.ref),
    };
    final more = DesignRegistry.copies(
      {
        for (final b in out.parts.values) ...[?b.style, ?b.flavor],
        for (final k in kicks.hits.values)
          // ('... · own:k_1@1 · 1')
          ...?k.snap?.own?.split(' · ').where((x) => refOfStyle(x) != null),
      }.difference(has),
    );
    if (more != null) out = out.withDesigns(more);
    return out.sweptDesigns();
  }
}
