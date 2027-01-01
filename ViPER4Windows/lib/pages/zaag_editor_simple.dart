// The Simple view of the Zaagify editor: the song as big blocks; what to change
// about the picked one as a row of pictures; and big tiles that do it with one
// click and are heard at once.
part of 'zaag_editor.dart';

/// What the Simple view changes about a part.
enum SimpleTab {
  kicks('Kicks', 'drum', TrackColors.kicks),
  beat('Claps and hats', 'clap', _beatColor),
  melody('Melody', 'note', TrackColors.melody),
  vocals('Singing', 'mic', TrackColors.vocals),
  effects('Effects', 'wand', _fxColor),
  sounds('Sounds', 'megaphone', _soundColor),
  end('How it ends', 'flag', TrackColors.extra);

  final String label, icon;
  final Color color;
  const SimpleTab(this.label, this.icon, this.color);
}

extension _Simple on _ZaagEditorState {
  Widget _simple(bool remaking) {
    // (There is always a picked part here: the tiles are about it.)
    if (c.selection == null && !_piano.busy) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && z.editorEasy && c.ready && c.selection == null) _aim();
      });
    }
    final open = z.editorPiano.open;
    return _rest(
      remaking,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _step('1', 'Click a part of the song'),
          const SizedBox(height: 8),
          _bigParts(),
          const SizedBox(height: 8),
          _partButtons(),
          const SizedBox(height: 14),
          _step('2', 'What do you want to change?'),
          const SizedBox(height: 8),
          _tabs(),
          const SizedBox(height: 10),
          _tiles(),
          const SizedBox(height: 14),
          _step('3', 'No idea? Let the app do it'),
          const SizedBox(height: 8),
          _bigButtons(),
          _statusLine(),
          // (Playing notes in, and putting a kick of one's own somewhere, are
          // done on the tracks.)
          if (open || KickDesignerLink.placing.value != null) ...[
            _tracks(),
            const SizedBox(height: 8),
          ],
          if (open)
            PianoPanel(
              piano: _piano,
              playhead: playhead,
              onRecord: _record,
              onRecreate: _recreate,
              onHear: _hearTake,
              enabled: !z.busy,
              heardLater: _live == null && !_liveLoading ? _liveWhyNot : null,
            )
          else
            PianoOpener(piano: _piano),
        ],
      ),
    );
  }

  Widget _step(String n, String text) => Row(
    children: [
      Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(colors: AppColors.actionGradient),
        ),
        child: Text(
          n,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
        ),
      ),
      const SizedBox(width: 9),
      Expanded(
        child: Text(
          text,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
      ),
    ],
  );

  // ------------------------------------------------------- the picked part

  /// What can be done with the whole part: play it, move it, one more, two of
  /// it, away with it.
  Widget _partButtons() {
    final p = c.selectedPart, no = c.whyNoMove;
    final all = [
      for (final q in c.parts)
        if (q.label != 'Cut (ending)') q,
    ];
    final at = p == null ? -1 : all.indexWhere((q) => q.from == p.from);
    final mid = p == null ? 0 : (p.from + p.to + 1) ~/ 2;
    Widget b(
      String key,
      IconData icon,
      String label,
      String tip,
      VoidCallback? f, {
      String? why,
    }) => Tooltip(
      message: why ?? tip,
      child: Button(
        key: ValueKey('zaag-part-$key'),
        style: const ButtonStyle(
          padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
        ),
        onPressed: z.busy || _piano.busy || why != null ? null : f,
        child: _iconText(icon, label),
      ),
    );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          c.selection == null ? 'Pick a part' : c.selectionTitle,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        b(
          'play',
          FluentIcons.play,
          'Play it',
          'Hear this part',
          c.selection == null ? null : _playSelection,
        ),
        b(
          'left',
          FluentIcons.chevron_left,
          'Earlier',
          'Trade places with the part before it',
          p != null && at > 0 ? () => c.movePart(p, at - 1) : null,
          why: no,
        ),
        b(
          'right',
          FluentIcons.chevron_right,
          'Later',
          'Trade places with the part after it',
          p != null && at >= 0 && at < all.length - 1
              ? () => c.movePart(p, at + 1)
              : null,
          why: no,
        ),
        b(
          'copy',
          FluentIcons.copy,
          'Once more',
          'The same part again, right after it',
          p == null || at < 0 ? null : () => c.duplicatePart(p),
          why: no,
        ),
        b(
          'split',
          FluentIcons.cut,
          'Cut in two',
          'Two parts of it, to change each on its own',
          p != null && c.canSplitPart(p, mid)
              ? () => c.splitPart(p, mid)
              : null,
          why: no,
        ),
        b(
          'delete',
          FluentIcons.delete,
          'Away with it',
          'The song goes on without this part (Undo brings it back)',
          p == null || at < 0 ? null : () => c.removePart(p),
          why: no,
        ),
      ],
    );
  }

  Widget _bigParts() => Container(
    height: 150,
    padding: const EdgeInsets.all(8),
    decoration: _box(),
    child: LayoutBuilder(
      builder: (context, box) {
        final parts = c.parts, dur = math.max(1.0, c.a.duration);
        double x(double t) => t / dur * box.maxWidth;
        final s = c.selection;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (final (i, p) in parts.indexed)
              Positioned(
                left: x(c.blockStart(p.from)),
                width: math.max(
                  4,
                  x(c.blockEnd(p.to - 1)) - x(c.blockStart(p.from)) - 3,
                ),
                top: 0,
                bottom: 0,
                child: _bigPart(
                  i,
                  p,
                  s != null && p.from < s.$2 && p.to > s.$1,
                ),
              ),
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: _HeadPainter(playhead, dur)),
              ),
            ),
          ],
        );
      },
    ),
  );

  /// What was put in part [p], as pictures.
  List<String> _inPart(Part p) {
    final from = 16.0 * p.from, to = 16.0 * p.to, s = c.studio;
    return {
      if (s.loops.any((l) => l.from < to - 1e-3 && l.to > from + 1e-3)) 'pads',
      for (final i in c.studioIn(from, to, sound: true)) s.clips[i].icon,
      for (final i in c.studioIn(from, to, sound: false)) s.blocks[i].fx.icon,
    }.toList();
  }

  Widget _bigPart(int i, Part p, bool on) {
    final bars = 4 * (p.to - p.from);
    final from = c.blockStart(p.from), len = c.blockEnd(p.to - 1) - from;
    final first = i == 0, last = p.to >= c.blocks;
    final extras = _inPart(p);
    return Tooltip(
      message: '${p.label}, $bars bars. Click it to change it.',
      child: GestureDetector(
        key: ValueKey('zaag-block-$i'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          c.selectPartAt(p.from);
          if (!player.playing) playhead.value = c.blockStart(p.from);
        },
        // (A drop stands tall, a break is low.)
        child: Align(
          alignment: Alignment.bottomCenter,
          child: FractionallySizedBox(
            heightFactor: p.kicks ? 1 : .68,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              clipBehavior: Clip.hardEdge,
              width: double.infinity,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: p.kicks
                      ? const [Color(0xFFB15CFF), Color(0xFF6A2FC4)]
                      : const [Color(0xFF45589C), Color(0xFF28325C)],
                ),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: on ? const Color(0xFFFFFFFF) : const Color(0x55FFFFFF),
                  width: on ? 4 : 1,
                ),
              ),
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 4,
                    height: 44,
                    child: CustomPaint(
                      painter: MiniPicture(
                        const Color(0x66FFFFFF),
                        wave: _wave(c.envelope, from, len, 4 * bars),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(7, 5, 2, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // (A narrow one shows what fits.)
                        ClipRect(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            physics: const NeverScrollableScrollPhysics(),
                            child: Row(
                              children: [
                                Icon3D(
                                  p.kicks
                                      ? 'flame'
                                      : first
                                      ? 'fadein'
                                      : last
                                      ? 'fadeout'
                                      : 'cloud',
                                  size: 20,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  p.label,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (extras.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: ClipRect(
                              child: SizedBox(
                                height: 17,
                                child: Wrap(
                                  spacing: 2,
                                  children: [
                                    for (final x in extras) Icon3D(x, size: 16),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------------- what to change

  Widget _tabs() => LayoutBuilder(
    builder: (context, box) {
      final n = SimpleTab.values.length, wide = box.maxWidth >= 760;
      final w = wide
          ? (box.maxWidth - 8 * (n - 1)) / n - .01
          : (box.maxWidth - 8 * 3) / 4 - .01;
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final t in SimpleTab.values) SizedBox(width: w, child: _tab1(t)),
        ],
      );
    },
  );

  Widget _tab1(SimpleTab t) {
    final on = _tab == t;
    return Bouncy(
      child: GestureDetector(
        key: ValueKey('zaag-tab-${t.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _set(() => _tab = t),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 82,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: t.color.withValues(alpha: on ? .38 : .1),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: on ? t.color : t.color.withValues(alpha: .35),
                width: on ? 2.5 : 1,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon3D(t.icon, size: 40),
                const SizedBox(height: 4),
                FittedBox(
                  child: Text(
                    t.label,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The tiles of the tab that is open, in a box as high for every tab.
  Widget _tiles() {
    final (tiles, more) = switch (_tab) {
      SimpleTab.kicks => _kickTiles(),
      SimpleTab.beat => (
        _beatTiles(big: true),
        SizedBox(height: 168, child: _beatGrid()),
      ),
      SimpleTab.melody => _melodyTiles(),
      SimpleTab.vocals => _vocalTiles(),
      SimpleTab.effects => (_effectTiles(), null as Widget?),
      SimpleTab.sounds => (_soundTiles(), null),
      SimpleTab.end => (_endTiles(), null),
    };
    return Container(
      key: ValueKey('zaag-tiles-${_tab.name}'),
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 214),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0x55140D33),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _tab.color.withValues(alpha: .6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 290),
            child: SingleChildScrollView(
              child: Wrap(spacing: 8, runSpacing: 8, children: tiles),
            ),
          ),
          if (more != null) ...[const SizedBox(height: 10), more],
        ],
      ),
    );
  }

  /// How loud it is, big: quieter, louder.
  Widget _loud(
    String id,
    Color color,
    int now,
    int min,
    int max,
    void Function(int)? nudge,
  ) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 460),
    child: SizedBox(
      height: 34,
      child: DbSlider(
        value: now.toDouble(),
        min: min.toDouble(),
        max: max.toDouble(),
        color: color,
        words: true,
        number: false,
        quieterKey: ValueKey('zaag-card-$id-quieter'),
        louderKey: ValueKey('zaag-card-$id-louder'),
        onDone: nudge == null
            ? null
            : (v) {
                final d = v.round() - now;
                if (d != 0) nudge(d);
              },
      ),
    ),
  );

  /// Start and length of what is picked, seconds.
  (double, double) get _shownSpan {
    final s = c.selection;
    if (s == null) return (0, math.max(1, c.a.duration));
    final t = c.blockStart(s.$1);
    return (t, math.max(.1, c.blockEnd(s.$2 - 1) - t));
  }

  /// How loud [env] (dB, [ZaagResult.envelopeStep] apart) is over a span, in [n]
  /// pieces.
  List<double> _wave(List<double> env, double from, double len, [int n = 72]) {
    if (env.isEmpty) return const [];
    const step = ZaagResult.envelopeStep;
    final top = env.reduce(math.max);
    return [
      for (var i = 0; i < n; i++)
        () {
          var m = -60.0;
          final a = ((from + len * i / n) / step).floor();
          final b = math.max(a + 1, ((from + len * (i + 1) / n) / step).ceil());
          for (var j = math.max(0, a); j < b && j < env.length; j++) {
            m = math.max(m, env[j]);
          }
          final u = ((m - top + 24) / 24).clamp(0.0, 1.0);
          return u * u;
        }(),
    ];
  }

  (List<Widget>, Widget?) _kickTiles() {
    const color = TrackColors.kicks;
    final can = c.selection != null && !z.busy;
    if (!c.selectionHasKicks) {
      return (
        [
          PictureTile(
            key: const ValueKey('zaag-tile-kicks-on'),
            icon: 'drum',
            label: 'Put kicks here',
            tip: 'This part becomes a drop',
            color: color,
            onTap: can ? () => _quick(() => c.setKicks(true)) : null,
          ),
        ],
        null,
      );
    }
    final mine = c.canOwnKicks ? c.ownChoices : const <OwnChoice>[];
    // (The kicks of the style first, then every other style.)
    final ids = _flavorIds(mine);
    final now = ids.length > 1 ? _flavorNow : c.shownRun.style ?? '';
    final items = ids.length > 1
        ? [for (final id in ids) (id, _flavorName(id))]
        : [
            ('', styleTitle(c.autoPartStyle)),
            for (final s in presetLibrary().keys)
              if (s != c.autoPartStyle) (s, s),
            for (final x in mine) (x.name, _styleName(x.name)),
          ];
    return (
      [
        for (final (i, (id, label)) in items.indexed)
          PictureTile(
            key: ValueKey('zaag-tile-kicks-$i'),
            icon: refOfStyle(id) != null
                ? 'heart'
                : kickIcon(id) ?? (i == 0 ? 'wand' : styleIcon(id)),
            label: label,
            color: color,
            on: id == now,
            onTap: !can
                ? null
                : () => _quick(
                    () => ids.length > 1 ? _setFlavor(id) : _setStyle(id),
                  ),
          ),
        PictureTile(
          key: const ValueKey('zaag-tile-kicks-off'),
          icon: 'moon',
          label: 'No kicks',
          tip: 'This part becomes a break',
          color: const Color(0xFF6F86D6),
          onTap: can ? () => c.setKicks(false) : null,
        ),
      ],
      _loud(
        'kicks',
        color,
        c.shownRun.kickDb,
        -9,
        6,
        can ? (d) => _quick(() => c.nudgePartKickDb(d)) : null,
      ),
    );
  }

  (List<Widget>, Widget?) _melodyTiles() {
    const color = TrackColors.melody;
    void own() {
      _piano.setKind(TakeKind.melody);
      if (!z.editorPiano.open) _piano.toggleOpen();
    }

    final play = PictureTile(
      key: const ValueKey('zaag-tile-melody-own'),
      icon: 'keyboard',
      label: 'Play your own',
      tip: 'With the keys of your keyboard',
      color: const Color(0xFFFF8BD0),
      onTap: c.canMelody ? own : null,
    );
    if (!c.showMelody) {
      return (
        [play],
        Text(
          c.canMelody
              ? 'No melody was added to this song yet.'
              : 'Press Save song once to add a melody.',
          style: _small,
        ),
      );
    }
    final now = c.shownMelodySound ?? RemixSound.auto;
    return (
      [
        for (final s in RemixSound.values)
          PictureTile(
            key: ValueKey('zaag-tile-melody-${s.name}'),
            icon: soundIcon(s),
            label: s.label,
            tip: s.help,
            color: color,
            on: s == now,
            onTap: z.busy
                ? null
                : () {
                    c.setMelodySound(s);
                    _hearFirstNote();
                  },
          ),
        play,
      ],
      _loud(
        'melody',
        color,
        c.edits.melody.db,
        MelodyEdits.minDb,
        MelodyEdits.maxDb,
        c.nudgeMelodyDb,
      ),
    );
  }

  /// The first note of the picked part, to hear a new sound at once.
  void _hearFirstNote() {
    if (player.playing) return;
    final (from, len) = _shownSpan;
    final n = c.melody
        .where(
          (n) =>
              !n.off &&
              n.hit.kind.tune &&
              n.hit.t >= from &&
              n.hit.t < from + len,
        )
        .firstOrNull;
    if (n != null) _hearNote(n);
  }

  (List<Widget>, Widget?) _vocalTiles() {
    const color = TrackColors.vocals;
    final on = c.selectionHasKicks, apart = z.voiceSplit(c.result!);
    final now = c.shownRun.vocalPump, fx = c.studio.fxOf(MixTrack.vocals);
    const pumps = {
      VocalPump.off: ('Steady', 'longbar', 'Always as loud'),
      VocalPump.light: ('Pumps a bit', 'heart', 'Steps aside for the kicks'),
      VocalPump.strong: ('Pumps hard', 'fist', 'Jumps with every kick'),
    };
    return (
      [
        if (on) ...[
          PictureTile(
            key: const ValueKey('zaag-tile-vocals-auto'),
            icon: 'wand',
            label: 'The app decides',
            color: color,
            on: now == null,
            onTap: () => _quick(() => c.setPartVocalPump(null)),
          ),
          for (final e in pumps.entries)
            PictureTile(
              key: ValueKey('zaag-tile-vocals-${e.key.name}'),
              icon: e.value.$2,
              label: e.value.$1,
              tip: e.value.$3,
              color: color,
              on: now == e.key,
              onTap: () => _quick(() => c.setPartVocalPump(e.key)),
            ),
        ],
        if (apart)
          for (final p in FxPreset.values)
            PictureTile(
              key: ValueKey('zaag-tile-voice-${p.name}'),
              icon: p.icon,
              label: p == FxPreset.clean ? 'No effect' : p.label,
              tip: '${p.help} (the singing of the whole song)',
              color: _fxColor,
              on: p.fx == fx,
              onTap: () {
                c.setTrackFx(MixTrack.vocals, p.fx);
                final (from, to) = c.beatsOfPart(_playheadBlock);
                _hearBeats(from, math.min(to, from + 32));
              },
            )
        else if (z.canSplitVoice)
          PictureTile(
            key: const ValueKey('zaag-tile-vocals-split'),
            icon: 'mic',
            label: z.splitting
                ? '${(z.splitProgress * 100).round()}%…'
                : 'Unlock voice effects',
            tip:
                'Takes the singing out of the music, so it can have effects of '
                'its own. A minute or two, once per song.',
            color: _fxColor,
            onTap: z.splitting || z.busy ? null : z.splitVoice,
          ),
      ],
      on
          ? _loud(
              'vocals',
              color,
              c.shownRun.vocalDb,
              -9,
              9,
              (d) => _quick(() => c.nudgePartVocalDb(d)),
            )
          : const Text(
              'Without kicks the singing is as loud as in the song.',
              style: _small,
            ),
    );
  }

  /// Where the picked part has this already it goes out again: a tile is a
  /// switch.
  List<Widget> _effectTiles() {
    final (from, to) = c.beatsOfPart(_playheadBlock);
    final here = c.studioIn(from, to, sound: false);
    return [
      for (final fx in BlockFx.values)
        () {
          final i = here.where((i) => c.studio.blocks[i].fx == fx).firstOrNull;
          return PictureTile(
            key: ValueKey('zaag-tile-${fx.name}'),
            icon: fx.icon,
            label: fx.label,
            tip: i == null ? fx.help : 'Click: take it out again',
            color: _fxColor,
            on: i != null,
            onTap: _noStudio != null
                ? null
                : i == null
                ? () => _putFx(fx)
                : () => c.removeStudio((sound: false, i: i)),
          );
        }(),
      if (here.isNotEmpty)
        PictureTile(
          key: const ValueKey('zaag-tile-effects-clear'),
          icon: 'trash',
          label: 'All out again',
          color: const Color(0xFFFF7A5C),
          onTap: () => c.clearStudio(sound: false, block: _playheadBlock),
        ),
    ];
  }

  List<Widget> _soundTiles() {
    final (from, to) = c.beatsOfPart(_playheadBlock);
    final here = c.studioIn(from, to, sound: true);
    int? has(bool Function(SoundClip) f) =>
        here.where((i) => f(c.studio.clips[i])).firstOrNull;
    return [
      for (final s in StudioSound.values)
        () {
          final i = has((x) => x.sound == s);
          return PictureTile(
            key: ValueKey('zaag-tile-${s.name}'),
            icon: s.icon,
            label: s.label,
            tip: i == null ? s.help : 'Click: take it out again',
            color: _soundColor,
            on: i != null,
            onTap: _noStudio != null
                ? null
                : i == null
                ? () => _putSound(s)
                : () => c.removeStudio((sound: true, i: i)),
          );
        }(),
      for (final i in here)
        if (c.studio.clips[i].sound == null)
          PictureTile(
            icon: 'folder',
            label: c.studio.clips[i].label,
            tip: 'Click: take it out again',
            color: const Color(0xFF8FA8FF),
            on: true,
            onTap: _noStudio != null
                ? null
                : () => c.removeStudio((sound: true, i: i)),
          ),
      PictureTile(
        key: const ValueKey('zaag-tile-file'),
        icon: 'plus',
        label: 'Your own file…',
        tip: 'Any sound on this computer',
        color: const Color(0xFF8FA8FF),
        onTap: _noStudio != null ? null : _putFile,
      ),
      if (here.isNotEmpty)
        PictureTile(
          key: const ValueKey('zaag-tile-sounds-clear'),
          icon: 'trash',
          label: 'All out again',
          color: const Color(0xFFFF7A5C),
          onTap: () => c.clearStudio(sound: true, block: _playheadBlock),
        ),
    ];
  }

  List<Widget> _endTiles() {
    const color = TrackColors.extra;
    final s = c.selection;
    if (s != null && s.$2 >= c.blocks) {
      const icons = {
        Ending.natural: 'flag',
        Ending.fade: 'fadeout',
        Ending.lastKick: 'boom',
        Ending.tapeStop: 'vinyl',
      };
      return [
        for (final e in Ending.values)
          PictureTile(
            key: ValueKey('zaag-tile-end-${e.name}'),
            icon: icons[e] ?? 'door',
            label: _endingName(e),
            tip: e.label,
            color: color,
            on: c.ending == e,
            onTap: z.busy ? null : () => c.setEnding(e),
          ),
      ];
    }
    const stops = {
      PartStop.auto: ('The app decides', 'wand', 'As it fits the song'),
      PartStop.none: ('Straight on', 'right', 'No stop before the next part'),
      PartStop.kicks: ('Kicks stop', 'drum', 'The kicks rest for a beat'),
      PartStop.silence: ('Silence', 'mute', 'Everything is still for a moment'),
    };
    return [
      for (final e in stops.entries)
        PictureTile(
          key: ValueKey('zaag-tile-end-${e.key.name}'),
          icon: e.value.$2,
          label: e.value.$1,
          tip: e.value.$3,
          color: color,
          on: c.shownStop == e.key,
          onTap: s == null || z.busy ? null : () => c.setStop(e.key),
        ),
    ];
  }

  // ---------------------------------------------------------- big buttons

  Widget _bigButtons() {
    final at = _playheadBlock;
    Widget big(
      bool wide,
      String label,
      String icon,
      List<Color> colors,
      MagicTool t,
    ) {
      final no = c.whyNot(t, fallback: at);
      return Expanded(
        child: Tooltip(
          message: no ?? _Studio._spells.firstWhere((s) => s.$1 == t).$4,
          child: GradientButton(
            key: ValueKey('zaag-big-${t.name}'),
            label: label,
            icon: icon,
            big: wide,
            colors: colors,
            onPressed: no != null || z.busy ? null : () => _useMagic(t),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 720;
        return Row(
          children: [
            big(
              wide,
              'Surprise me',
              'dice',
              AppColors.actionGradient,
              MagicTool.newIdea,
            ),
            SizedBox(width: wide ? 12 : 6),
            big(wide, 'Calmer', 'moon', const [
              Color(0xFF3E3A78),
              Color(0xFF2E2A5C),
            ], MagicTool.calmer),
            SizedBox(width: wide ? 12 : 6),
            big(
              wide,
              'Harder',
              'flame',
              AppColors.goGradient,
              MagicTool.harder,
            ),
          ],
        );
      },
    );
  }
}

/// The line that shows where the song is, over the big parts.
class _HeadPainter extends CustomPainter {
  final ValueNotifier<double> at;
  final double duration;
  _HeadPainter(this.at, this.duration) : super(repaint: at);

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(
    Rect.fromLTWH(
      at.value / duration * size.width - 1.5,
      -4,
      3,
      size.height + 8,
    ),
    Paint()..color = const Color(0xFFFFFFFF),
  );

  @override
  bool shouldRepaint(_HeadPainter old) => old.duration != duration;
}
