// The right side of the Studio: what the picked track can change in the
// picked part, and only that. Everything about the kicks is on Kicks,
// everything about the singing on Vocals.
part of 'zaag_editor.dart';

extension _Panels on _ZaagEditorState {
  Widget _side({bool plain = false}) {
    final sel = c.selectedKicks;
    final notes = c.selectedNotes.length;
    final kick = _track == StudioTrack.kicks && c.hasKickSelection;
    final s = c.selection;
    final title = kick
        ? (sel.length == 1 ? 'This kick' : '${c.hitSel.length} kicks')
        : _track == StudioTrack.melody && notes > 0
        ? (notes == 1 ? 'This note' : '$notes notes')
        : c.selectionTitle;
    final body = Column(
      key: const ValueKey('zaag-side'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (kick || notes > 0)
              HyperlinkButton(
                key: const ValueKey('zaag-whole-part'),
                onPressed: () {
                  c.clearKickSelection();
                  c.clearNotes();
                },
                child: const Text('The whole part'),
              )
            else if (s != null)
              HyperlinkButton(
                onPressed: c.clearSelection,
                child: const Text('Whole song'),
              ),
          ],
        ),
        Text(
          s == null
              ? 'Click a part of the song to change only that part.'
              : 'bars ${4 * s.$1 + 1}-${4 * s.$2} · '
                    '${_time(c.blockStart(s.$1))} to '
                    '${_time(c.blockEnd(s.$2 - 1))}',
          style: _small,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon3D(_track.icon, size: 18),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                _nameOf(_track),
                style: _bold.copyWith(color: _track.color),
              ),
            ),
            if (s != null)
              Tooltip(
                message: 'Play this part',
                child: Button(
                  onPressed: _playSelection,
                  child: _iconText(FluentIcons.play, 'Play this part'),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        ...switch (_track) {
          StudioTrack.parts => _partsPanel(),
          StudioTrack.vocals => _vocalsPanel(),
          StudioTrack.song => _songPanel(),
          StudioTrack.melody => _melodyPanel(),
          StudioTrack.kicks => kick ? _kickPanel(sel) : _kicksPanel(),
          StudioTrack.extra => _extraPanel(),
          StudioTrack.beat => _beatPanel(),
          StudioTrack.sounds => _soundsPanel(),
          StudioTrack.effects => _effectsPanel(),
        },
        if (!kick && notes == 0)
          if (_track.mix case final t?
              when t != MixTrack.beat &&
                  t != MixTrack.sounds &&
                  (t != MixTrack.vocals || z.voiceSplit(c.result!)))
            _trackFx(t),
      ],
    );
    return plain
        ? Padding(padding: const EdgeInsets.all(12), child: body)
        : Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: _box(_track.color),
            child: body,
          );
  }

  Widget _hint(String s) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(s, style: _small),
  );

  Widget _choice(String label, bool on, VoidCallback f, String tip) => Tooltip(
    message: tip,
    child: ToggleButton(
      checked: on,
      onChanged: (_) => f(),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(label),
      ),
    ),
  );

  /// A setting with arrows that step through its values while it plays.
  Widget _swap<T>(
    String label,
    String tip,
    T value,
    List<(T, String)> items,
    void Function(T) set, {
    required String id,
    Key? rowKey,
    bool play = true,
  }) {
    void go(T v) => play ? _quick(() => set(v)) : set(v);
    void step(int d) {
      final i = math.max(0, items.indexWhere((x) => x.$1 == value));
      go(items[(i + d + items.length) % items.length].$1);
    }

    final key = 'zaag-quick-$id';
    return Padding(
      key: rowKey,
      padding: const EdgeInsets.only(bottom: 6),
      child: Tooltip(
        message: tip,
        child: Row(
          children: [
            SizedBox(
              width: 76,
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            IconButton(
              key: ValueKey('$key-prev'),
              icon: const Icon(FluentIcons.chevron_left, size: 10),
              onPressed: () => step(-1),
            ),
            Expanded(
              child: ComboBox<T>(
                key: ValueKey(key),
                isExpanded: true,
                value: value,
                items: [
                  for (final (v, s) in items)
                    ComboBoxItem<T>(
                      value: v,
                      child: Text(s, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) {
                  if (v != null) go(v);
                },
              ),
            ),
            IconButton(
              key: ValueKey('$key-next'),
              icon: const Icon(FluentIcons.chevron_right, size: 10),
              onPressed: () => step(1),
            ),
          ],
        ),
      ),
    );
  }

  Widget _level(
    String label,
    String tip,
    int now,
    int min,
    int max,
    Color color,
    void Function(int d) nudge, {
    String id = '',
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Tooltip(
      message: tip,
      child: Row(
        children: [
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: DbSlider(
              value: now.toDouble(),
              min: min.toDouble(),
              max: max.toDouble(),
              color: color,
              quieterKey: ValueKey('zaag-quick-${id}quieter'),
              louderKey: ValueKey('zaag-quick-${id}louder'),
              onDone: (v) {
                final d = v.round() - now;
                if (d != 0) _quick(() => nudge(d));
              },
            ),
          ),
        ],
      ),
    ),
  );

  // ---------------------------------------------------------------- parts

  List<Widget> _partsPanel() {
    final part = c.selectedPart;
    if (c.selection == null) {
      final drops = c.parts.where((p) => p.kicks).length;
      final breaks = c.parts.where((p) => p.label.startsWith('Break')).length;
      return [
        Text(
          '$drops drop${drops == 1 ? '' : 's'}, $breaks '
          'break${breaks == 1 ? '' : 's'}, ${c.stopCount} '
          'stop${c.stopCount == 1 ? '' : 's'}',
          style: const TextStyle(fontSize: 12),
        ),
        const SizedBox(height: 10),
        Button(
          key: const ValueKey('zaag-reset-all'),
          onPressed: c.edits.isEmpty ? null : c.resetAll,
          child: const Text('Take all my changes back'),
        ),
        _hint(
          'Click a part at the top, then a track on the left: you see '
          'only what belongs to it.',
        ),
      ];
    }
    final kicks = c.selectionKicks;
    final no = c.whyNoMove;
    final i = part == null
        ? -1
        : c.parts.indexWhere((p) => p.from == part.from);
    final can = part != null && no == null;
    Widget move(
      String label,
      IconData icon,
      String tip,
      VoidCallback? f,
      String key,
    ) => Tooltip(
      message: no ?? tip,
      child: Button(
        key: ValueKey(key),
        onPressed: f,
        child: _iconText(icon, label),
      ),
    );
    return [
      _section('WHAT HAPPENS HERE'),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          _choice(
            'Kicks (drop)',
            kicks == true,
            () => c.setKicks(true),
            _Keys.kicks.tip('Kicks play here'),
          ),
          _choice(
            'No kicks (break)',
            kicks == false,
            () => c.setKicks(false),
            _Keys.breaks.tip('The song plays on its own here'),
          ),
        ],
      ),
      const SizedBox(height: 4),
      Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            c.pinnedIn ? 'Set by you' : 'Chosen automatically',
            style: _small,
          ),
          if (c.pinnedIn) ...[
            const SizedBox(width: 6),
            HyperlinkButton(
              onPressed: c.letAutoDecide,
              child: const Text(
                'Let the app decide',
                style: TextStyle(fontSize: 11),
              ),
            ),
          ],
        ],
      ),
      if (part != null) ...[
        _section('ITS PLACE IN THE SONG'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            move(
              'Earlier',
              FluentIcons.chevron_left,
              'One place earlier (or drag it in the row at the top)',
              can && i > 0 ? () => c.movePart(part, i - 1) : null,
              'zaag-part-earlier',
            ),
            move(
              'Later',
              FluentIcons.chevron_right,
              'One place later (or drag it in the row at the top)',
              can && i + 1 < c.parts.length
                  ? () => c.movePart(part, i + 1)
                  : null,
              'zaag-part-later',
            ),
            move(
              'Twice',
              FluentIcons.copy,
              'The same part once more, right after this one',
              can ? () => c.duplicatePart(part) : null,
              'zaag-part-twice',
            ),
            move(
              'Take out',
              FluentIcons.delete,
              'The song goes on without this part',
              can && c.parts.length > 1 ? () => c.removePart(part) : null,
              'zaag-part-out',
            ),
            ValueListenableBuilder(
              valueListenable: playhead,
              builder: (_, _, _) => move(
                'Split',
                FluentIcons.cut,
                'Two parts from here: the split is where the playhead is',
                can && c.canSplitPart(part, _playheadBlock)
                    ? () => c.splitPart(part, _playheadBlock)
                    : null,
                'zaag-part-split',
              ),
            ),
          ],
        ),
        if (no != null) _hint(no),
        _section('LENGTH'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            Button(
              onPressed: c.canShorter ? () => c.resize(-2) : null,
              child: const Text('8 bars shorter'),
            ),
            Button(
              onPressed: c.canLonger ? () => c.resize(2) : null,
              child: const Text('8 bars longer'),
            ),
          ],
        ),
      ],
      _hint('Its kicks, singing and melody: click those tracks on the left.'),
    ];
  }

  // --------------------------------------------------------------- vocals

  List<Widget> _vocalsPanel() {
    final run = c.shownRun;
    if (c.selection != null && !c.selectionHasKicks) {
      return [
        _hint(
          'There are no kicks here, so the singing is as loud as in the song. '
          'Its volume for the whole song is on the track.',
        ),
        if (!z.voiceSplit(c.result!)) _splitButton(),
      ];
    }
    return [
      _level(
        'Volume',
        'How loud the singing is over the kicks of this part. Zaagify finds '
            'the singing by itself.',
        run.vocalDb,
        -9,
        9,
        TrackColors.vocals,
        c.nudgePartVocalDb,
        id: 'vocals-',
      ),
      _swap<int>(
        'Pump',
        'The singing goes up and down with the beat: down with each kick, up '
            'before the next. Off keeps it steady.',
        run.vocalPump?.index ?? -1,
        [
          (-1, 'Same as the rest'),
          for (final v in VocalPump.values) (v.index, v.label),
        ],
        (i) => c.setPartVocalPump(i < 0 ? null : VocalPump.values[i]),
        id: 'vocal-pump',
      ),
      if (!z.voiceSplit(c.result!)) ...[
        _section('ON ITS OWN TRACK'),
        _splitButton(),
        Text(
          z.splitWhyNot ??
              'Then you can mute the singing, hear it alone and draw its '
                  'volume.',
          style: _small,
        ),
      ],
    ];
  }

  // ---------------------------------------------------------------- music

  List<Widget> _songPanel() {
    final run = c.shownRun;
    return [
      if (c.selection == null || c.selectionHasKicks) ...[
        Tooltip(
          message:
              'While a long kick holds, the song and its voice duck on every '
              'beat and swell back. Only long kicks pump.',
          child: ToggleSwitch(
            key: const ValueKey('zaag-quick-pump'),
            checked: run.pump,
            onChanged: (v) => _quick(() => c.setPartPump(v)),
            content: _menuTitle('Pumps under long kicks'),
          ),
        ),
        const SizedBox(height: 8),
      ],
      Text(
        'Key: ${c.a.keySure > 0 ? c.a.keyName : c.result!.key}\n'
        'Tempo: ${_bpm(c.result!.kickBpm)} BPM',
        style: const TextStyle(fontSize: 12),
      ),
      _hint(
        'Volume, mute and solo are on the track. "Volume over time" at the '
        'bottom draws it louder and quieter over the song.',
      ),
    ];
  }

  // --------------------------------------------------------------- melody

  List<Widget> _melodyPanel() => [
    if (c.showMelody || c.canMelody) ...[
      const SizedBox(height: 4),
      MelodyBar(c: c, onHear: _hearNote, busy: z.busy),
      if (c.showMelody && c.noteSel.isEmpty)
        _hint('Click a note to move it up, down, or make it longer.'),
      if (!c.showMelody)
        _hint(
          'No melody was added here. Draw one under "Melody notes", or play '
          'it under "Play it yourself".',
        ),
    ] else
      _hint(
        'This edit was made with an older version. Press Save song once, '
        'then you can add a melody to it.',
      ),
  ];

  // --------------------------------------------------------------- extras

  List<Widget> _extraPanel() {
    final run = c.shownRun, stop = c.shownStop;
    return [
      if (c.selectionIsDrop) ...[..._buildRows(), ..._dropStartRows()],
      if (c.selectionHasKicks) ...[
        _section('PERCUSSION'),
        _partCombo<int>(
          'Extra',
          run.perc?.index ?? -1,
          _enumItems(Percussion.menu, (p) => p.label),
          (i) => c.setPartPerc(i < 0 ? null : Percussion.values[i]),
        ),
      ],
      if (c.selection != null) ...[
        _section('STOP AT THE END'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final p in PartStop.values)
              _choice(p.label, stop == p, () => c.setStop(p), switch (p) {
                PartStop.auto => 'As the Pauses setting decides',
                PartStop.none => 'No stop here',
                PartStop.kicks =>
                  'The kicks stop for a beat or two, the song plays on',
                PartStop.silence => 'Everything goes silent for a moment',
              }),
          ],
        ),
        HyperlinkButton(
          onPressed: c.removeStops,
          child: const Text(
            'Remove all stops in this part',
            style: TextStyle(fontSize: 11),
          ),
        ),
      ],
      _section('HOW THE SONG ENDS'),
      SizedBox(
        width: double.infinity,
        child: ComboBox<Ending>(
          key: const ValueKey('zaag-quick-ending'),
          isExpanded: true,
          value: c.ending,
          items: [
            for (final e in Ending.values)
              ComboBoxItem(value: e, child: Text(_endingName(e))),
          ],
          onChanged: (e) {
            if (e != null) c.setEnding(e);
          },
        ),
      ),
      _hint('A new ending is heard after Save song.'),
    ];
  }

  String _endingName(Ending e) => switch (e) {
    Ending.natural => 'Play out (no cut)',
    Ending.fade => 'Fade out',
    Ending.lastKick => 'Cut, one last kick',
    Ending.tapeStop => 'Tape stop',
  };

  // ---------------------------------------------------------------- kicks

  /// The kicks of the picked part.
  List<Widget> _kicksPanel() {
    if (c.selection != null && !c.selectionHasKicks) {
      return [
        _hint('No kicks play in this part.'),
        const SizedBox(height: 6),
        Button(
          onPressed: () => c.setKicks(true),
          child: const Text('Put kicks here'),
        ),
      ];
    }
    final run = c.shownRun;
    final mine = c.canOwnKicks ? c.ownChoices : const <OwnChoice>[];
    final own = c.pinnableSongStyle, style = run.style ?? '';
    final presets = presetLibrary().keys;
    final styles = [
      (
        '',
        z.sectionStyles.isEmpty
            ? 'Same as the song'
            : 'Style mix (${styleTitle(c.autoPartStyle)})',
      ),
      if (own != null) (own, '${styleTitle(own)} (the song\'s)'),
      // A style picked before the song's style changed.
      if (style.isNotEmpty &&
          style != own &&
          !presets.contains(style) &&
          mine.every((x) => x.name != style))
        (style, _styleName(style)),
      for (final name in presets) (name, name),
      for (final x in mine)
        if (x.name != own) (x.name, _styleName(x.name)),
    ];
    final flavors = c.partFlavorChoices, flavor = _flavorNow;
    final flavorIds = _flavorIds(mine);
    String short(String s) => s.split(' (').first;
    final ownSound = [
      run.style,
      run.flavor,
      run.pattern,
      run.fills,
      run.groove,
      run.perc,
      run.longKicks,
      run.vocalPump,
      if (run.vocalDb != 0) 1,
      if (run.kickDb != 0) 1,
    ].nonNulls.isNotEmpty;
    return [
      _level(
        'Volume',
        'How loud the kicks of this part are.'
            '${_pressed ? ' These drops are already as loud as they can be: '
                      'louder adds only a little.' : ''}',
        run.kickDb,
        -9,
        6,
        TrackColors.kicks,
        c.nudgePartKickDb,
      ),
      _section('SOUND'),
      _swap<String>(
        'Style',
        'The kick style of this part. The arrows step through the styles '
            'while it plays.',
        style,
        styles,
        _setStyle,
        id: 'sound',
      ),
      if (flavorIds.isNotEmpty) ...[
        _swap<String>(
          'Kick',
          'Which kick of the style this part plays.',
          flavor,
          [for (final id in flavorIds) (id, _flavorName(id))],
          _setFlavor,
          id: 'flavor',
          rowKey: const ValueKey('zaag-part-flavor'),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(_flavorHelp(flavors, flavor), style: _small),
        ),
      ],
      Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _minePartButton(),
          _profileMenu(),
          if (c.partOwn case final own?) ...[
            ..._ownTools(own, null),
            _linkButton(
              'Give it back its own kicks',
              FluentIcons.undo,
              'This part plays the kicks of its style again',
              () => _quick(c.giveBackPart),
              key: 'zaag-part-giveback',
            ),
          ],
        ],
      ),
      _section('RHYTHM'),
      _swap<int>(
        'Feel',
        'The rhythm the kicks play in this part.',
        run.pattern?.index ?? -1,
        [
          (-1, 'From the style'),
          for (final p in KickPattern.values) (p.index, short(p.label)),
        ],
        (i) => c.setPartPattern(i < 0 ? null : KickPattern.values[i]),
        id: 'feel',
      ),
      _swap<int>(
        'Groove',
        'On the beat, or off it in different ways.',
        run.groove?.index ?? -1,
        [
          (-1, 'From the style'),
          for (final g in Groove.values) (g.index, short(g.label)),
        ],
        (i) => c.setPartGroove(i < 0 ? null : Groove.values[i]),
        id: 'groove',
      ),
      _swap<int>(
        'Fills',
        'The extra kicks at the end of a phrase.',
        run.fills?.index ?? -1,
        [
          (-1, 'From the style'),
          for (final f in Fills.values) (f.index, short(f.label)),
        ],
        (i) => c.setPartFills(i < 0 ? null : Fills.values[i]),
        id: 'fills',
      ),
      _swap<int>(
        'Long kicks',
        'Long held kicks: as the song has them, none, or as many as fit.',
        run.longKicks?.index ?? -1,
        [
          (-1, 'From the song'),
          for (final l in LongKicks.values) (l.index, l.label),
        ],
        (i) => c.setPartLongKicks(i < 0 ? null : LongKicks.values[i]),
        id: 'long',
        rowKey: const ValueKey('zaag-part-long'),
      ),
      Wrap(spacing: 6, runSpacing: 6, children: [_chopMenu(), _noFades()]),
      _section(
        c.selection == null
            ? 'KICK PITCH FOR THE WHOLE SONG'
            : 'KICK PITCH IN THIS PART',
      ),
      _pitchRow(
        c.selection == null ? c.edits.pitch : c.shownPitch,
        part: c.selection != null,
      ),
      ..._newKicks(),
      if (c.selection == null) ..._kickSummary(),
      const SizedBox(height: 6),
      HyperlinkButton(
        onPressed: ownSound ? c.resetPartSound : null,
        child: Text(
          'Sound and rhythm as they were',
          style: _linkStyle(ownSound, size: 11),
        ),
      ),
      _hint(
        'Click one kick in its row, or open "Kick notes" at the bottom, to '
        'change that kick alone.',
      ),
    ];
  }

  Widget _profileMenu() {
    String short(KickKind k) => k.label.split(' (').first;
    final kinds = [
      for (final k in KickKind.values)
        if (k != KickKind.auto) k,
    ];
    final hasPart = c.selectionHasKicks, now = c.shownRun.sound;
    MenuFlyoutItem item(KickKind? k, {required bool song}) => MenuFlyoutItem(
      leading: Icon(
        FluentIcons.check_mark,
        size: 12,
        color: !song && hasPart && now == k ? null : _clear,
      ),
      text: Text(k == null ? 'The style\'s own' : short(k)),
      onPressed: () => c.setPartSound(k, song: song),
    );
    return Tooltip(
      message:
          'Which kind of kick plays, for the picked part or the whole song. '
          'The notes and your changes stay as they are. It is heard after '
          'Save song.',
      child: DropDownButton(
        key: const ValueKey('zaag-quick-profile'),
        title: _menuTitle(now == null ? 'Kind of kick' : 'Kind: ${short(now)}'),
        items: [
          if (hasPart) ...[
            item(null, song: false),
            for (final k in kinds) item(k, song: false),
            const MenuFlyoutSeparator(),
          ],
          MenuFlyoutSubItem(
            text: const Text('Whole song'),
            items: (context) => [
              item(null, song: true),
              for (final k in kinds) item(k, song: true),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chopMenu() {
    final picked = c.hasKickSelection;
    final n = c.chopTargets(fallback: _playheadBlock).length;
    return Tooltip(
      message: n == 0
          ? (picked
                ? 'The picked kick is too short to chop: pick a long one (a '
                      'beat or more).'
                : 'No long kicks in this part to chop.')
          : picked
          ? 'Chop the picked long kick${n == 1 ? '' : 's'} into pieces, like '
                'a DJ would. Undo brings it back.'
          : 'Chop all $n long kick${n == 1 ? '' : 's'} of this part into '
                'pieces, like a DJ would. Pick one kick first to chop only '
                'that one. Undo brings them back.',
      child: DropDownButton(
        key: const ValueKey('zaag-quick-chop'),
        disabled: n == 0,
        title: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 180),
          child: _iconText(
            FluentIcons.cut,
            picked
                ? 'Chop this kick'
                : n == 0
                ? 'Chop'
                : 'Chop long kicks ($n)',
          ),
        ),
        items: [
          for (final s in ChopStyle.values)
            MenuFlyoutItem(
              text: Text('${s.label} · ${s.help}'),
              onPressed: () => picked
                  ? c.chopKicks(s)
                  : _quick(() => c.chopKicks(s, fallback: _playheadBlock)),
            ),
        ],
      ),
    );
  }

  Widget _noFades() {
    final n = c.fadingHolds.length;
    return Tooltip(
      message: n == 0
          ? 'No long kick here fades out at its end.'
          : 'Some long kicks fade out (or dive) at their end. This makes '
                '${n == 1 ? 'it' : 'all $n'} stop dead instead, in the picked '
                'part (the whole song when no part is picked). Undo brings '
                'the fades back.',
      child: Button(
        key: const ValueKey('zaag-quick-nofade'),
        onPressed: n == 0 ? null : c.removeHoldFades,
        child: Text(n == 0 ? 'No fade outs' : 'Remove fade outs ($n)'),
      ),
    );
  }

  /// One picked kick, or a few.
  List<Widget> _kickPanel(List<PlanKick> sel) {
    final has = c.hasKickSelection;
    final ghosts = c.hitSel.length - sel.length;
    final names = [for (final k in sel.take(3)) c.kickInfo(k)];
    final long = sel.where((k) => k.hit.hold != null).firstOrNull;
    Widget btn(
      String label,
      IconData icon,
      Color? color,
      String tip,
      VoidCallback? f, {
      Key? key,
    }) => Tooltip(
      message: tip,
      child: Button(
        key: key,
        onPressed: f,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ButtonIcon(icon, color: f == null ? null : color),
            const SizedBox(width: 6),
            Text(label),
          ],
        ),
      ),
    );
    Widget row(List<Widget> of) => Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: of,
    );
    return [
      Text(
        c.hitSel.length == 1 && sel.length == 1
            ? names.first
            : '${c.hitSel.length} kick${c.hitSel.length == 1 ? '' : 's'} '
                  'selected'
                  '${ghosts > 0 ? ' ($ghosts deleted: C brings them back)' : ''}'
                  '${names.isEmpty ? '' : ': ${names.join('; ')}'
                            '${sel.length > 3 ? '…' : ''}'}',
        key: const ValueKey('zaag-kick-info'),
        style: _small,
      ),
      _section('VOLUME AND SOUND'),
      row([..._levelControls(sel), _fxControl(sel), ..._mineControls(sel)]),
      _section('LENGTH'),
      row([..._lenControls(sel), _chopMenu()]),
      _section('NOTE'),
      row([
        btn(
          'Lower',
          FluentIcons.down,
          null,
          'A note lower (↓)',
          sel.isEmpty
              ? null
              : () {
                  c.nudgeKickNote(-1);
                  _hearSelected();
                },
        ),
        btn(
          'Higher',
          FluentIcons.up,
          null,
          'A note higher (↑)',
          sel.isEmpty
              ? null
              : () {
                  c.nudgeKickNote(1);
                  _hearSelected();
                },
        ),
      ]),
      if (long != null) ..._longKick(long),
      _section('KEEP IT OR NOT'),
      row([
        btn(
          'Keep',
          FluentIcons.check_mark,
          _keepColor,
          _Keys.keep.tip('Stays exactly as it is; new kicks follow it'),
          has ? () => c.markKicks(KickMark.keep) : null,
          key: const ValueKey('zaag-kick-keep'),
        ),
        btn(
          'Bad',
          FluentIcons.cancel,
          _badColor,
          _Keys.bad.tip('"New kicks" puts another one here'),
          has ? () => c.markKicks(KickMark.bad) : null,
          key: const ValueKey('zaag-kick-bad'),
        ),
        btn(
          'Clear mark',
          FluentIcons.clear,
          null,
          _Keys.clear.tip('Takes the mark off (a deleted kick comes back)'),
          has ? () => c.markKicks(KickMark.none) : null,
          key: const ValueKey('zaag-kick-clear'),
        ),
        btn(
          'Delete',
          FluentIcons.delete,
          null,
          _Keys.del.tip('Take the picked kicks out'),
          has ? c.deleteKicks : null,
          key: const ValueKey('zaag-kick-delete'),
        ),
        _noFades(),
      ]),
      ..._newKicks(),
      _hint(
        'Drag it to move it; its white handle makes it longer or shorter. '
        'Hold it down and turn the mouse wheel for another effect.',
      ),
    ];
  }

  /// How a long kick growls, ends and sings.
  List<Widget> _longKick(PlanKick k) {
    final h = k.hit.hold!;
    Widget pick<T>(
      String label,
      T value,
      List<(T, String)> items,
      void Function(T) set,
      String key,
    ) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 76,
            child: Text(label, style: const TextStyle(fontSize: 12)),
          ),
          Expanded(
            child: ComboBox<T>(
              key: ValueKey(key),
              isExpanded: true,
              value: value,
              items: [
                for (final (v, s) in items)
                  ComboBoxItem(
                    value: v,
                    child: Text(s, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) {
                if (v == null) return;
                set(v);
                _hearSelected();
              },
            ),
          ),
        ],
      ),
    );
    return [
      _section('LONG KICK'),
      pick(
        'Sound',
        h.growl,
        [for (final g in HoldGrowl.values) (g, g.label)],
        (g) => c.setHold(growl: g),
        'zaag-kick-growl',
      ),
      pick(
        'Ends',
        h.end,
        [
          for (final e in HoldEnd.values)
            (
              e,
              switch (e) {
                HoldEnd.cut => 'Stops dead',
                HoldEnd.fade => 'Fades out',
                HoldEnd.dive => 'Dives',
                HoldEnd.stutter => 'Stutters out',
              },
            ),
        ],
        (e) => c.setHold(end: e),
        'zaag-kick-end',
      ),
      pick(
        'High note',
        h.high,
        [
          for (final t in HighTone.values)
            (t, t == HighTone.none ? 'No high note' : t.label),
        ],
        (t) => c.setHold(high: t),
        'zaag-kick-high',
      ),
    ];
  }

  /// New kicks around the ones that are kept.
  List<Widget> _newKicks() {
    final bars = c.regenBars(fallback: _playheadBlock);
    final scope = c.barsTitle(bars);
    final hasKicks = c.kicks.isNotEmpty;
    final changes = !c.edits.kicks.isEmpty;
    MenuFlyoutItem item(String text, String tip, VoidCallback? f) =>
        MenuFlyoutItem(
          text: Tooltip(message: tip, child: Text(text)),
          onPressed: f,
        );
    return [
      _section('NEW KICKS'),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Tooltip(
            message: _Keys.regen.tip(
              'New kicks for $scope: the ones you keep stay, the others are '
              'new and follow yours',
            ),
            child: FilledButton(
              key: const ValueKey('zaag-regen-section'),
              onPressed: bars.isEmpty
                  ? null
                  : () => c.regenerate(fallback: _playheadBlock),
              child: _iconText(FluentIcons.sync, 'New kicks here'),
            ),
          ),
          Tooltip(
            message: 'New kicks for every drop, following yours (Shift+G)',
            child: Button(
              key: const ValueKey('zaag-regen-song'),
              onPressed: hasKicks ? () => c.regenerate(song: true) : null,
              child: const Text('In the whole song'),
            ),
          ),
          if (c.shownRun.reroll != 0)
            Tooltip(
              message: 'The kicks this part had before any new idea',
              child: Button(
                key: const ValueKey('zaag-first-idea'),
                onPressed: c.resetReroll,
                child: const Text('Back to the first idea'),
              ),
            ),
          Tooltip(
            message:
                'On: new kicks copy the bars of the ones you keep (moved to '
                'each bar\'s chord). Off: they only lean toward them',
            child: Checkbox(
              key: const ValueKey('zaag-follow-exactly'),
              checked: c.followExactly,
              onChanged: (v) => _set(() => c.followExactly = v ?? false),
              content: _menuTitle('Follow my kicks exactly'),
            ),
          ),
          DropDownButton(
            key: const ValueKey('zaag-kick-more'),
            title: const Text('More'),
            items: [
              item(
                'Replace only the bad kicks',
                'New notes for the kicks marked bad; everything else stays',
                c.kickCounts.bad > 0 ? () => c.replaceBadKicks0() : null,
              ),
              item(
                'Keep every kick in $scope',
                'Lock the kicks here as they are',
                bars.isEmpty
                    ? null
                    : () => c.keepAllHere(fallback: _playheadBlock),
              ),
              item(
                _soloing ? 'Stop the kicks' : 'Hear the kicks alone',
                'The kicks of $scope on their own, with every change so far',
                bars.isEmpty ? null : _soloKicks,
              ),
              const MenuFlyoutSeparator(),
              item(
                'Undo the kick changes in $scope',
                'Back to the kicks as they were made here',
                changes && bars.isNotEmpty
                    ? () => c.clearKickEdits(fallback: _playheadBlock)
                    : null,
              ),
              item(
                'Undo every kick change',
                'Back to the kicks as they were made everywhere',
                changes ? () => c.clearKickEdits(all: true) : null,
              ),
            ],
          ),
        ],
      ),
    ];
  }
}
