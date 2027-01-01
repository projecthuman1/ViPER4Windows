// The frame of the Zaagify editor: the top bar both views share, and the
// Studio with its tools, tracks, magic and the notes, curve and mixer under
// them. What a picked track can change is in zaag_editor_panels.dart, the
// Simple view in zaag_editor_simple.dart.
part of 'zaag_editor.dart';

/// The tracks of the Studio, from top to bottom.
enum StudioTrack {
  parts('Song parts', 'layers', TrackColors.parts, null),
  vocals('Vocals', 'mic', TrackColors.vocals, MixTrack.vocals),
  song('Music', 'note', TrackColors.song, MixTrack.song),
  melody('Melody', 'keyboard', TrackColors.melody, MixTrack.melody),
  kicks('Kicks', 'drum', TrackColors.kicks, MixTrack.kicks),
  extra('Builds, stops', 'bolt', TrackColors.extra, null),
  beat('Beat', 'pads', _beatColor, MixTrack.beat),
  sounds('Sounds', 'megaphone', _soundColor, MixTrack.sounds),
  effects('Effects', 'wand', _fxColor, null);

  final String label, icon;
  final Color color;
  final MixTrack? mix;
  const StudioTrack(this.label, this.icon, this.color, this.mix);

  static StudioTrack ofMix(MixTrack t) => values.firstWhere((x) => x.mix == t);
}

/// What is open at the bottom of the Studio.
enum StudioDock {
  kicks('Kick notes', 'drum'),
  melody('Melody notes', 'note'),
  beat('Beat maker', 'pads'),
  play('Play it yourself', 'keyboard'),
  curve('Volume over time', 'wave'),
  mixer('Mixer and effects', 'faders');

  final String label, icon;
  const StudioDock(this.label, this.icon);
}

const _small = TextStyle(fontSize: 11, color: AppColors.subtitleText);
const _bold = TextStyle(fontSize: 13, fontWeight: FontWeight.w700);

BoxDecoration _box([Color line = AppColors.cardBorder]) => BoxDecoration(
  color: const Color(0x55140D33),
  borderRadius: BorderRadius.circular(12),
  border: Border.all(color: line.withValues(alpha: .8)),
);

extension _Studio on _ZaagEditorState {
  // ---------------------------------------------------------------- frame

  Widget _editor(ZaagResult r, {required bool remaking}) {
    final collapsed = z.editorCollapsed && !widget.window;
    final body = [
      if (!collapsed) ...[
        const SizedBox(height: 10),
        ..._notices(),
        if (z.editorEasy) _simple(remaking) else ..._studio(remaking),
      ],
    ];
    final fill = widget.window;
    return Container(
      margin: widget.window ? null : const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: AppColors.cardGradient,
        borderRadius: widget.window ? null : BorderRadius.circular(18),
        border: widget.window ? null : Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
        children: [
          _topBar(r, collapsed, remaking),
          // (In its window the Simple view scrolls under Play and Save.)
          if (fill && z.editorEasy)
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: body,
                ),
              ),
            )
          else
            ...body,
        ],
      ),
    );
  }

  String _about(ZaagResult r) => [
    if (r.style.isNotEmpty) styleTitle(r.style),
    r.output.split(RegExp(r'[\\/]')).last,
    'song ${_bpm(r.songBpm)} → kicks ${_bpm(r.kickBpm)} BPM (${r.ratioLabel})',
    c.a.keySure > 0
        ? 'key ${c.a.keyName} (${c.a.keyDetails.replaceAll(' \u00b7 ', ', ')})'
        : 'key ${r.key}',
    'kicks ${_st(c.edits.pitch)}',
  ].join(' · ');

  Widget _iconText(IconData icon, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ButtonIcon(icon),
      const SizedBox(width: 6),
      Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis)),
    ],
  );

  /// A menu's name, cut short where there is no room for it.
  Widget _menuTitle(String s) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 180),
    child: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis),
  );

  /// What is to be known about the beat, in a word; [why]: when pointed at.
  Widget _beatTag(String s, String why, Color color) => Tooltip(
    message: why,
    child: Container(
      key: const ValueKey('zaag-beat-tag'),
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(s, style: TextStyle(fontSize: 11, color: color)),
    ),
  );

  Widget _topBar(ZaagResult r, bool collapsed, bool remaking) {
    final n = c.unheard;
    final title = Row(
      children: [
        const CardTitle('Zaagify editor', icon: 'pencil', size: 24),
        const SizedBox(width: 10),
        Expanded(
          child: Tooltip(
            message: _about(r),
            child: Text(
              _about(r),
              overflow: TextOverflow.ellipsis,
              style: _small.copyWith(fontSize: 12),
            ),
          ),
        ),
        if (r.beatLock > 0 && r.beatLock < kBeatSure)
          _beatTag(
            'Beat unsure',
            'The beat was hard to find, also at a second look; check the kicks '
                'line up',
            _buildColor,
          )
        else if (c.a.beatFix != BeatFix.none)
          _beatTag(
            c.a.beatFix == BeatFix.offBeat ? 'Beat checked' : 'Beat fixed',
            c.a.beatFix.help,
            _kickColor,
          ),
      ],
    );
    final view = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final easy in const [true, false])
          Tooltip(
            message: easy
                ? 'Simple: click a part, change it with big buttons'
                : 'Studio: tracks, notes, mixer and magic tools',
            child: ToggleButton(
              key: ValueKey('zaag-mode-${easy ? 'easy' : 'advanced'}'),
              checked: z.editorEasy == easy,
              onChanged: (_) {
                if (z.editorPiano.open) _piano.toggleOpen();
                _set(() => z.editorEasy = easy);
                z.save();
              },
              child: Text(easy ? 'Simple' : 'Studio'),
            ),
          ),
        const SizedBox(width: 8),
        if (widget.window)
          Tooltip(
            message: 'Close this window; the editor goes back to the page',
            child: Button(
              key: const ValueKey('zaag-window-close'),
              onPressed: widget.onWindow,
              child: _iconText(FluentIcons.back_to_window, 'Back to the page'),
            ),
          )
        else ...[
          if (widget.onWindow != null)
            Tooltip(
              message:
                  'The editor in a window of its own, as big as you like. '
                  'The song keeps playing.',
              child: Button(
                key: const ValueKey('zaag-window'),
                onPressed: widget.onWindow,
                child: _iconText(FluentIcons.open_in_new_window, 'Own window'),
              ),
            ),
          const SizedBox(width: 4),
          Tooltip(
            message: collapsed ? 'Show the editor' : 'Hide the editor',
            child: IconButton(
              icon: Icon(
                collapsed ? FluentIcons.chevron_down : FluentIcons.chevron_up,
                size: 12,
              ),
              onPressed: () =>
                  _set(() => z.editorCollapsed = !z.editorCollapsed),
            ),
          ),
        ],
      ],
    );
    if (collapsed && MediaQuery.sizeOf(context).width >= 700) {
      return Row(
        children: [
          Expanded(child: title),
          view,
        ],
      );
    }
    if (collapsed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [title, const SizedBox(height: 6), view],
      );
    }
    final save = remaking
        ? SizedBox(width: 330, child: _progress())
        : Tooltip(
            message:
                'Writes the song with your changes, in full quality '
                '(over this file; a new one if the style changed) · '
                '${_Keys.remake.keys}',
            child: GradientButton(
              key: const ValueKey('zaag-save'),
              label: n > 0
                  ? 'Save song ($n change${n == 1 ? '' : 's'})'
                  : 'Save song',
              onPressed: z.busy ? null : _remake,
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, box) => box.maxWidth < 640
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [title, const SizedBox(height: 6), view],
                )
              : Row(
                  children: [
                    Expanded(child: title),
                    view,
                  ],
                ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ..._playControls(),
            save,
            if (!remaking && (!z.editorEasy || _canCompare)) _abToggle(),
            // (What "Before" plays can be older than the last one: made
            // twice, not played.)
            if (player.hearingPrevious && _beforeFor != null)
              Tooltip(
                message:
                    'Bring back the changes that the version you hear was '
                    'made with (Undo takes it back)',
                child: HyperlinkButton(
                  onPressed: () => c.restoreEditsOf(_beforeFor!),
                  child: const Text('Use these changes'),
                ),
              ),
            if (!z.editorEasy) ...[
              _versions(),
              _liveChip(),
              _saveLiveButton(),
              _exportButton(),
              FlyoutTarget(
                controller: _help,
                child: Tooltip(
                  message: _Keys.help.tip('Keyboard shortcuts'),
                  child: Button(
                    key: const ValueKey('zaag-keys'),
                    onPressed: _showKeys,
                    child: const Text('Keys ?'),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// Play, the time, the volume, Loop, Undo and Redo.
  List<Widget> _playControls() => [
    GradientButton(
      key: const ValueKey('zaag-play'),
      label: player.loading
          ? 'Loading…'
          : player.playing
          ? 'Pause'
          : 'Play',
      icon: player.playing ? null : 'play',
      colors: AppColors.goGradient,
      onPressed: player.loading ? null : _playPause,
    ),
    ValueListenableBuilder<double>(
      valueListenable: playhead,
      builder: (_, t, _) => Text(
        '${_time(t)} / ${_time(c.a.duration)}',
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    ),
    _volume(),
    Tooltip(
      message: _Keys.loop.tip(
        'Loop the picked part, or the part at the playhead; again: play on',
      ),
      child: ToggleButton(
        checked: player.loop != null,
        onChanged: player.loading ? null : (_) => _toggleLoop(),
        child: _iconText(FluentIcons.repeat_all, 'Loop'),
      ),
    ),
    Tooltip(
      message: _Keys.undo.tip('Take the last change back'),
      child: Button(
        key: const ValueKey('zaag-undo'),
        onPressed: c.canUndo ? c.undo : null,
        child: _iconText(FluentIcons.undo, 'Undo'),
      ),
    ),
    Tooltip(
      message: _Keys.redo.tip('Redo'),
      child: Button(
        key: const ValueKey('zaag-redo'),
        onPressed: c.canRedo ? c.redo : null,
        child: _iconText(FluentIcons.redo, 'Redo'),
      ),
    ),
  ];

  List<Widget> _notices() {
    Widget bar(
      String title,
      String text, {
      VoidCallback? close,
      InfoBarSeverity severity = InfoBarSeverity.info,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InfoBar(
        title: Text(title),
        content: Text(text),
        severity: severity,
        onClose: close,
      ),
    );
    return [
      if (KickDesignerLink.placing.value case final u?) _placeBar(u),
      if (c.tempoStale)
        bar(
          'Tempo settings changed',
          'You see and hear the tempo of the last time it was saved. '
              'Save song uses the new one; your changes are kept.',
          severity: InfoBarSeverity.warning,
        ),
      if (c.orderChanged)
        bar(
          'New order of the parts',
          'You hear it already. Smooth joins, and other changes you make now, '
              'come with Save song.',
        ),
      if (z.remakeNote case final s?)
        bar(
          'Saved as a new file',
          s,
          close: () => _set(() => z.remakeNote = null),
        ),
      if (z.freshNote case final s?)
        bar('Started fresh', s, close: () => _set(() => z.freshNote = null)),
      if (z.editsNote case final s?)
        bar('Changes reset', s, close: () => _set(() => z.editsNote = null)),
      if (z.splitError case final s?)
        bar(
          'The singing could not be split from the music',
          s,
          severity: InfoBarSeverity.warning,
          close: () => _set(() => z.splitError = null),
        ),
      if (z.error case final s? when !z.busy)
        bar('The new version failed', s, severity: InfoBarSeverity.error),
    ];
  }

  Widget _statusLine() {
    final s =
        _status ??
        (c.settingsChanged && c.unheard == 0
            ? 'Settings changed: press Save song to hear them.'
            : c.needRemake.isNotEmpty
            ? 'Not in what you hear yet: ${c.needRemake.join(', ')}. '
                  'Press Save song to hear it.'
            : null);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: AnimatedOpacity(
        opacity: s == null ? 0 : 1,
        duration: const Duration(milliseconds: 200),
        child: Text(
          s ?? ' ',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
        ),
      ),
    );
  }

  /// Nothing can be changed while the song is written.
  Widget _rest(bool remaking, Widget child) => AbsorbPointer(
    absorbing: remaking,
    child: Opacity(opacity: remaking ? 0.5 : 1, child: child),
  );

  // --------------------------------------------------------------- studio

  List<Widget> _studio(bool remaking) {
    Widget main(bool fill) => fill
        ? LayoutBuilder(
            builder: (context, box) {
              // (All rows where there is room for them; else they scroll, and
              // the dock keeps its height.)
              const around = 118.0, rows = TimelineLanes.height + 34;
              final most = math.max(120.0, box.maxHeight - around - 150);
              final dock =
                  (_dockHigh ?? math.max(262.0, box.maxHeight - around - rows))
                      .clamp(120.0, most)
                      .toDouble();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      controller: _rowScroll,
                      child: _tracks(overview: false),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.only(left: 162, right: 4),
                    child: SizedBox(
                      key: const ValueKey('zaag-overview'),
                      height: 18,
                      child: _overview(),
                    ),
                  ),
                  _statusLine(),
                  _magic(),
                  Tooltip(
                    message: 'Drag: more room for the rows or for the dock',
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeRow,
                      child: GestureDetector(
                        key: const ValueKey('zaag-dock-split'),
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: (d) => _set(
                          () => _dockHigh = (dock - d.delta.dy)
                              .clamp(120.0, most)
                              .toDouble(),
                        ),
                        onDoubleTap: () => _set(() => _dockHigh = null),
                        child: SizedBox(
                          height: 12,
                          width: double.infinity,
                          child: Center(
                            child: Container(
                              width: 56,
                              height: 4,
                              decoration: BoxDecoration(
                                color: const Color(0x66FFFFFF),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: dock, child: _dock(true)),
                ],
              );
            },
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _tracks(),
              _statusLine(),
              _magic(),
              const SizedBox(height: 8),
              _dock(false),
            ],
          );
    if (widget.window) {
      return [
        _rest(remaking, _tools()),
        const SizedBox(height: 8),
        Expanded(
          child: _rest(
            remaking,
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: main(true)),
                const SizedBox(width: 10),
                SizedBox(
                  width: 320,
                  child: DecoratedBox(
                    decoration: _box(_track.color),
                    child: SingleChildScrollView(child: _side(plain: true)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ];
    }
    return [
      _rest(remaking, _tools()),
      const SizedBox(height: 8),
      LayoutBuilder(
        builder: (context, box) => _rest(
          remaking,
          box.maxWidth >= 900
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: main(false)),
                    const SizedBox(width: 10),
                    SizedBox(width: 300, child: _side()),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [main(false), const SizedBox(height: 8), _side()],
                ),
        ),
      ),
    ];
  }

  Widget _label(String s) => Text(s, style: _small.copyWith(fontSize: 12));

  Widget _tools() => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: _box(),
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final t in EditTool.values)
          Tooltip(
            message: '${t.label}: ${t.help}',
            child: ToggleButton(
              key: ValueKey('zaag-tool-${t.name}'),
              checked: _tool == t,
              onChanged: (_) => _set(() => _tool = t),
              child: _iconText(t.icon, t.label),
            ),
          ),
        const SizedBox(width: 6),
        _label('Snap to'),
        for (final (s, v) in const [
          ('Beat', 1.0),
          ('½', .5),
          ('¼', .25),
          ('Off', 0.0),
        ])
          Tooltip(
            message: v == 0
                ? 'Notes go exactly where you put them'
                : 'Notes jump to the nearest ${switch (v) {
                    1.0 => 'beat',
                    .5 => 'half beat',
                    _ => 'quarter of a beat',
                  }} (hold Alt: anywhere)',
            child: ToggleButton(
              key: ValueKey('zaag-snap-$s'),
              checked: _snapTo == v,
              onChanged: (_) => _set(() => _snapTo = v),
              child: Text(s),
            ),
          ),
        Tooltip(
          message: 'Kicks you move up or down stay on notes that fit the song',
          child: ToggleButton(
            key: const ValueKey('zaag-in-key'),
            checked: c.snapToScale,
            onChanged: (v) => _set(() => c.snapToScale = v),
            child: const Text('Stay in key'),
          ),
        ),
        const SizedBox(width: 6),
        _label('Zoom'),
        Tooltip(
          message: _Keys.zoom.tip('Zoom out'),
          child: Button(
            onPressed: zoom > 1 ? () => _zoomCenter(zoom / 2) : null,
            child: const Text('−'),
          ),
        ),
        Tooltip(
          message: _Keys.fit.tip('The whole song across the view'),
          child: Button(
            onPressed: zoom != 1 ? () => _set(() => zoom = 1) : null,
            child: const Text('Fit'),
          ),
        ),
        Tooltip(
          message: _Keys.zoom.tip('Zoom in'),
          child: Button(
            onPressed: zoom < _ZaagEditorState._maxZoom
                ? () => _zoomCenter(zoom * 2)
                : null,
            child: const Text('+'),
          ),
        ),
        Tooltip(
          message: _Keys.zoomPart.tip(
            'The picked part (or the one at the playhead) across the view',
          ),
          child: Button(
            onPressed: _zoomToSelection,
            child: const Text('This part'),
          ),
        ),
        const SizedBox(width: 6),
        _addMenu(),
      ],
    ),
  );

  Widget _addMenu() => Tooltip(
    message: 'Something new in the song',
    child: DropDownButton(
      key: const ValueKey('zaag-add'),
      title: _iconText(FluentIcons.add, 'Add'),
      items: [
        MenuFlyoutItem(
          leading: const Icon3D('note', size: 16),
          text: const Text('Melody notes: draw them'),
          onPressed: c.canMelody
              ? () {
                  _openDock(StudioDock.melody);
                  _set(() {
                    _track = StudioTrack.melody;
                    _tool = EditTool.draw;
                  });
                }
              : null,
        ),
        MenuFlyoutItem(
          leading: const Icon3D('keyboard', size: 16),
          text: const Text('Play kicks or a melody yourself'),
          onPressed: () => _openDock(StudioDock.play),
        ),
        MenuFlyoutItem(
          leading: const Icon3D('hammer', size: 16),
          text: const Text('A kick of your own'),
          onPressed: () => _openDesigner(),
        ),
        MenuFlyoutItem(
          leading: const Icon3D('pads', size: 16),
          text: const Text('A beat: claps, hats and more'),
          onPressed: () => _openDock(StudioDock.beat),
        ),
        MenuFlyoutSubItem(
          leading: const Icon3D('wand', size: 16),
          text: const Text('An effect'),
          items: (context) => [
            for (final fx in BlockFx.values)
              MenuFlyoutItem(
                leading: Icon3D(fx.icon, size: 16),
                text: Text(fx.label),
                onPressed: () => _putFx(fx),
              ),
          ],
        ),
        MenuFlyoutSubItem(
          leading: const Icon3D('megaphone', size: 16),
          text: const Text('A sound'),
          items: (context) => [
            for (final s in StudioSound.values)
              MenuFlyoutItem(
                leading: Icon3D(s.icon, size: 16),
                text: Text(s.label),
                onPressed: () => _putSound(s),
              ),
            MenuFlyoutItem(
              leading: const Icon3D('folder', size: 16),
              text: const Text('Your own file…'),
              onPressed: _putFile,
            ),
          ],
        ),
        if (z.canSplitVoice && !z.voiceSplit(c.result!))
          MenuFlyoutItem(
            leading: const Icon3D('mic', size: 16),
            text: const Text('Vocals on their own track (a minute or two)'),
            onPressed: z.splitting || z.busy ? null : z.splitVoice,
          ),
      ],
    ),
  );

  // --------------------------------------------------------------- tracks

  Widget _tracks({bool overview = true}) => LayoutBuilder(
    builder: (context, box) {
      final names = box.maxWidth < 560 ? 84.0 : 158.0;
      return Container(
        padding: const EdgeInsets.all(4),
        decoration: _box(),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: names,
              height: TimelineLanes.height,
              child: Stack(
                children: [
                  if (names > 100)
                    Positioned(
                      left: 8,
                      top: 1,
                      child: Tooltip(
                        message: 'The numbers at the top: bars or minutes',
                        child: GestureDetector(
                          key: const ValueKey('zaag-ruler'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _set(() => _rulerBars = !_rulerBars),
                          child: Text(
                            _rulerBars
                                ? 'Bars (click: time)'
                                : 'Time (click: bars)',
                            style: _small.copyWith(fontSize: 10),
                          ),
                        ),
                      ),
                    ),
                  for (final t in StudioTrack.values)
                    Positioned(
                      left: 0,
                      right: 4,
                      top: TimelineLanes.of(t).$1,
                      height: TimelineLanes.of(t).$2 - TimelineLanes.of(t).$1,
                      child: _trackHead(t, small: names < 100),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Column(
                children: [
                  _timeline(),
                  if (overview) ...[
                    const SizedBox(height: 4),
                    SizedBox(
                      key: const ValueKey('zaag-overview'),
                      height: 18,
                      child: _overview(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  /// What a click on a track's name does: its settings, for the picked part.
  void _openTrack(StudioTrack t) {
    if (t != StudioTrack.kicks) c.clearKickSelection();
    if (t != StudioTrack.melody) c.clearNotes();
    if (c.selection == null && t != StudioTrack.parts) _aim();
    _set(() => _track = t);
  }

  /// Until the singing is apart, the music's volume is the whole song's.
  String _nameOf(StudioTrack t) =>
      t == StudioTrack.song && !z.voiceSplit(c.result!) ? 'Song' : t.label;

  Widget _trackHead(StudioTrack t, {required bool small}) {
    final on = _track == t, m = t.mix;
    final apart = t != StudioTrack.vocals || z.voiceSplit(c.result!);
    final high = TimelineLanes.of(t).$2 - TimelineLanes.of(t).$1;
    final tall = high > 60;
    return Tooltip(
      message: switch (t) {
        StudioTrack.parts =>
          'The parts of the song. Click one, then drag it to another place.',
        StudioTrack.vocals => 'The singing',
        StudioTrack.song =>
          z.voiceSplit(c.result!)
              ? 'The song without its singing'
              : 'The song itself, with its singing',
        StudioTrack.melody => 'The melody that was added',
        StudioTrack.kicks =>
          'The kicks, short and long. The thin row above them: the chords '
              'they follow.',
        StudioTrack.extra => 'What leads into a drop, stops and the ending',
        StudioTrack.beat => 'Claps, hats and cymbals: a beat of your own',
        StudioTrack.sounds => 'Booms, risers and your own sound files',
        StudioTrack.effects => 'Effects for a stretch of the song',
      },
      // (Also when its volume or its M is pressed.)
      child: Listener(
        key: ValueKey('zaag-track-${t.name}'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _openTrack(t),
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 2, 4, 2),
          decoration: BoxDecoration(
            color: t.color.withValues(alpha: on ? .22 : .07),
            borderRadius: BorderRadius.circular(6),
            border: Border(left: BorderSide(color: t.color, width: 3)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (!small) ...[
                    Icon3D(t.icon, size: 15),
                    const SizedBox(width: 5),
                  ],
                  Expanded(
                    child: Text(
                      _nameOf(t),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (m != null && apart) ...[
                    _letter(
                      'M',
                      'Mute ${_nameOf(t).toLowerCase()}',
                      c.trackOf(m).mute,
                      const Color(0xFFFF5C7A),
                      () => c.toggleTrackMute(m),
                      'zaag-mute-${m.name}',
                    ),
                    if (!small)
                      _letter(
                        'S',
                        'Hear only this (nothing is changed in the song)',
                        c.solo.contains(m),
                        const Color(0xFFFFD54F),
                        () => c.toggleSolo(m),
                        'zaag-solo-${m.name}',
                      ),
                  ],
                ],
              ),
              if (t == StudioTrack.parts && !small)
                const Text(
                  'Click one, drag to move',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: AppColors.subtitleText),
                ),
              if (m != null && apart && !small && high > 40) ...[
                if (tall) const SizedBox(height: 6),
                SizedBox(
                  height: 18,
                  child: DbSlider(
                    key: ValueKey('zaag-fader-${m.name}'),
                    value: c.trackOf(m).db,
                    min: -24,
                    max: 9,
                    color: t.color,
                    steps: false,
                    number: false,
                    onLive: (v) => c.setTrackDb(m, v, done: false),
                    onDone: (v) => c.setTrackDb(m, v),
                  ),
                ),
              ],
              if (!apart && !small) _splitButton(),
            ],
          ),
        ),
      ),
    );
  }

  /// The singing on a track of its own: a button, or how far it is.
  Widget _splitButton() {
    if (z.splitting) {
      return Row(
        children: [
          Expanded(child: ProgressBar(value: z.splitProgress * 100)),
          IconButton(
            icon: const Icon(FluentIcons.cancel, size: 9),
            onPressed: z.cancelSplit,
          ),
        ],
      );
    }
    final can = z.canSplitVoice;
    return Tooltip(
      message: can
          ? 'Puts the singing on a track of its own, to mute it, hear it '
                'alone or draw its volume. Takes a minute or two, once per '
                'song.'
          : z.splitWhyNot ?? '',
      child: HyperlinkButton(
        key: const ValueKey('zaag-split'),
        style: const ButtonStyle(
          padding: WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 2)),
        ),
        onPressed: can && !z.busy ? z.splitVoice : null,
        child: Text(
          'Split from the music',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _linkStyle(can && !z.busy, size: 11),
        ),
      ),
    );
  }

  Widget _letter(
    String s,
    String tip,
    bool on,
    Color color,
    VoidCallback f,
    String key,
  ) => Tooltip(
    message: tip,
    child: GestureDetector(
      key: ValueKey(key),
      behavior: HitTestBehavior.opaque,
      onTap: () => _set(f),
      child: Container(
        width: 20,
        height: 18,
        margin: const EdgeInsets.only(left: 3),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? color : const Color(0x22FFFFFF),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          s,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: on ? const Color(0xFF140D33) : null,
          ),
        ),
      ),
    ),
  );

  // ---------------------------------------------------------------- magic

  Future<void> _useMagic(MagicTool t) {
    final at = _playheadBlock;
    void go() => switch (t) {
      MagicTool.finish => c.finishTheRest(fallback: at),
      MagicTool.newIdea => c.rerollSelection(),
      MagicTool.smallChange => c.smallChange(fallback: at),
      MagicTool.harder => c.makeHarder(fallback: at),
      MagicTool.calmer => c.makeCalmer(fallback: at),
      MagicTool.fillGap => c.fillGap(fallback: at),
      MagicTool.fixNotes => c.fixOffKeyKicks(),
      MagicTool.sameInAll => c.sameInAllDrops(fallback: at),
    };
    return _quick(go);
  }

  static const _spells = <(MagicTool, String, String, String)>[
    (
      MagicTool.finish,
      'Finish the rest',
      'wand',
      'You did a bit, this does the rest: every part you left alone follows '
          'what you made.',
    ),
    (
      MagicTool.newIdea,
      'New idea',
      'dice',
      'Other kicks for this part, in the same sound (R)',
    ),
    (
      MagicTool.smallChange,
      'Small change',
      'sparkles',
      'Keeps the idea, changes a few kicks',
    ),
    (MagicTool.harder, 'Harder', 'flame', 'One step harder; again: more'),
    (MagicTool.calmer, 'Calmer', 'moon', 'One step calmer; again: more'),
    (
      MagicTool.fillGap,
      'Fill the gap',
      'plus',
      'Kicks where this part has a hole',
    ),
    (
      MagicTool.fixNotes,
      'Fix wrong notes',
      'target',
      'Kicks that clash with the song go to the nearest note that fits',
    ),
    (
      MagicTool.sameInAll,
      'Same in all drops',
      'layers',
      'The other drops get the sound and the kicks of this one',
    ),
  ];

  Widget _magic() {
    final s = c.selection;
    final at = c.partAt(_playheadBlock);
    return Container(
      key: const ValueKey('zaag-magic'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0x44FF3D9A), Color(0x448A3DFF)],
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: TrackColors.parts.withValues(alpha: .6)),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Magic for ${s == null ? at?.label ?? 'the song' : c.selectionTitle}',
            style: _bold,
          ),
          for (final (t, label, icon, tip) in _Studio._spells)
            Builder(
              builder: (context) {
                final no = c.whyNot(t, fallback: _playheadBlock);
                return Tooltip(
                  message: no ?? tip,
                  child: Button(
                    key: ValueKey('zaag-magic-${t.name}'),
                    style: const ButtonStyle(
                      padding: WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                      ),
                    ),
                    onPressed: no != null || z.busy ? null : () => _useMagic(t),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon3D(icon, size: 15),
                        const SizedBox(width: 5),
                        Text(label),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  // ----------------------------------------------------------------- dock

  StudioDock get _dockNow => z.editorPiano.open ? StudioDock.play : _dockTab;

  void _openDock(StudioDock d) {
    if ((d == StudioDock.play) != z.editorPiano.open) _piano.toggleOpen();
    if (d == StudioDock.play) return;
    _set(() => _dockTab = d);
    if (d == StudioDock.beat) {
      _set(() => _track = StudioTrack.beat);
      _showRow();
    }
    if (d != StudioDock.kicks && d != StudioDock.melody) return;
    if (c.selection == null) _aim();
    _set(
      () => _track = d == StudioDock.kicks
          ? StudioTrack.kicks
          : StudioTrack.melody,
    );
    _showRow();
  }

  /// Scrolls the rows so far that the one of the picked track is in view.
  void _showRow() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || !_rowScroll.hasClients) return;
    final p = _rowScroll.position;
    final (top, bottom) = TimelineLanes.of(_track);
    final to = p.pixels
        .clamp(
          math.min(bottom + 8 - p.viewportDimension, top - 4),
          math.max(0.0, top - 4),
        )
        .clamp(0.0, p.maxScrollExtent)
        .toDouble();
    if (to != p.pixels) {
      p.animateTo(
        to,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
  });

  Widget _dock(bool fill) {
    final d = _dockNow;
    final body = switch (d) {
      StudioDock.play => PianoPanel(
        piano: _piano,
        playhead: playhead,
        onRecord: _record,
        onRecreate: _recreate,
        onHear: _hearTake,
        enabled: !z.busy,
        heardLater: _live == null && !_liveLoading ? _liveWhyNot : null,
      ),
      StudioDock.kicks || StudioDock.melody => _notes(d == StudioDock.melody),
      StudioDock.curve => _curves(),
      StudioDock.mixer => _mixer(),
      StudioDock.beat => _beatMaker(),
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: _box(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final t in StudioDock.values)
                ToggleButton(
                  key: ValueKey('zaag-dock-${t.name}'),
                  checked: d == t,
                  onChanged: (_) => _openDock(t),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon3D(t.icon, size: 15),
                      const SizedBox(width: 5),
                      Text(t.label),
                    ],
                  ),
                ),
              Text(switch (d) {
                StudioDock.kicks || StudioDock.melody =>
                  '${_shownPart?.label ?? ''} · ${_tool.help}',
                StudioDock.curve =>
                  'Click the line: a point. Drag it up or down. Right click: '
                      'gone.',
                StudioDock.mixer => 'For the whole song',
                StudioDock.beat => 'Claps, hats and more over the kicks',
                StudioDock.play => '',
              }, style: _small),
            ],
          ),
          const SizedBox(height: 8),
          if (fill)
            Expanded(
              child: d == StudioDock.play
                  ? SingleChildScrollView(child: body)
                  : body,
            )
          else if (d == StudioDock.play)
            body
          else
            SizedBox(height: 230, child: body),
        ],
      ),
    );
  }

  /// The picked part, else the one at the playhead.
  Part? get _shownPart {
    final s = c.selection;
    return c.partAt(s == null ? _playheadBlock : s.$1);
  }

  Widget _notes(bool melody) {
    final s = c.selection, p = _shownPart;
    final (from, to) = s ?? (p == null ? (0, c.blocks) : (p.from, p.to));
    return NoteRoll(
      c: c,
      melody: melody,
      from: from,
      to: to,
      tool: _tool,
      snap: _snapTo,
      playhead: playhead,
      onHearKick: _hear,
      onHearNote: _hearNote,
      onSeek: _seek,
      enabled: !z.busy && !_piano.busy,
    );
  }

  /// The tracks the mixer has: the singing only once it is apart.
  List<MixTrack> get _mixTracks => [
    for (final t in MixTrack.values)
      if (t != MixTrack.vocals || z.voiceSplit(c.result!)) t,
  ];

  Widget _curves() {
    final tracks = _mixTracks;
    final t = tracks.contains(_curveOf) ? _curveOf : tracks.first;
    final first = c.a.beats[c.a.downbeat], beat = c.a.beatSec;
    final beats = math.max(1.0, (c.a.duration - first) / beat);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final x in tracks)
              ToggleButton(
                key: ValueKey('zaag-curve-${x.name}'),
                checked: x == t,
                onChanged: (_) => _set(() => _curveOf = x),
                child: Text(_nameOf(StudioTrack.ofMix(x))),
              ),
            HyperlinkButton(
              onPressed: c.trackOf(t).curve.isEmpty
                  ? null
                  : () => c.setTrackCurve(t, const []),
              child: Text(
                'Straight line again',
                style: _linkStyle(c.trackOf(t).curve.isNotEmpty, size: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Expanded(
          child: ValueListenableBuilder<double>(
            valueListenable: playhead,
            builder: (_, at, _) => CurveEditor(
              key: const ValueKey('zaag-curve'),
              points: [
                for (final (b, db) in c.trackOf(t).curve)
                  (b, math.max(CurveEditor.lo, db)),
              ],
              beats: beats,
              color: StudioTrack.ofMix(t).color,
              marks: [
                for (final p in c.parts)
                  ((c.blockStart(p.from) - first) / beat, p.label),
              ],
              head: ((at - first) / beat / beats).clamp(0.0, 1.0),
              onChanged: z.busy
                  ? null
                  : (pts, done) => c.setTrackCurve(t, [
                      // (All the way down is silence.)
                      for (final (b, db) in pts)
                        (b, db <= CurveEditor.lo ? kCurveSilentDb : db),
                    ], done: done),
            ),
          ),
        ),
      ],
    );
  }

  Widget _mixer() => LayoutBuilder(
    builder: (context, box) {
      final strips = _strips();
      // (Too narrow for all of it: it scrolls.)
      return box.maxWidth >= 88 * strips.length + 420
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...strips,
                Expanded(child: _rack()),
              ],
            )
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...strips,
                  SizedBox(width: 420, child: _rack()),
                ],
              ),
            );
    },
  );

  List<Widget> _strips() => [
    for (final m in _mixTracks)
      Builder(
        builder: (context) {
          final t = StudioTrack.ofMix(m), now = c.trackOf(m);
          final on = _rackOf == m, fx = c.studio.fxOf(m).isPlain;
          return Listener(
            onPointerDown: (_) => _set(() => _rackOf = m),
            child: Container(
              key: ValueKey('zaag-strip-${m.name}'),
              width: 82,
              margin: const EdgeInsets.only(right: 6),
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: t.color.withValues(alpha: on ? .24 : .08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: on ? t.color : t.color.withValues(alpha: .3),
                ),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          _nameOf(t),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _bold.copyWith(fontSize: 12),
                        ),
                      ),
                      if (!fx) ...[
                        const SizedBox(width: 3),
                        const Icon3D('wand', size: 12),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Expanded(
                    child: Opacity(
                      opacity: c.audible(m) ? 1 : .4,
                      child: DbSlider(
                        key: ValueKey('zaag-mixer-${m.name}'),
                        value: now.db,
                        min: -24,
                        max: 9,
                        color: t.color,
                        vertical: true,
                        onLive: (v) => c.setTrackDb(m, v, done: false),
                        onDone: (v) => c.setTrackDb(m, v),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(dbText(now.db), style: const TextStyle(fontSize: 11)),
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _letter(
                        'M',
                        'Mute',
                        now.mute,
                        const Color(0xFFFF5C7A),
                        () => c.toggleTrackMute(m),
                        'zaag-mixer-mute-${m.name}',
                      ),
                      _letter(
                        'S',
                        'Hear only this',
                        c.solo.contains(m),
                        const Color(0xFFFFD54F),
                        () => c.toggleSolo(m),
                        'zaag-mixer-solo-${m.name}',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    Container(
      width: 82,
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      decoration: BoxDecoration(
        color: const Color(0x14FFFFFF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0x33FFFFFF)),
      ),
      child: Column(
        children: [
          Text('All', style: _bold.copyWith(fontSize: 12)),
          const SizedBox(height: 4),
          Expanded(child: SizedBox(width: 26, child: _meter(vertical: true))),
          Tooltip(
            message: 'Every volume as it was',
            child: HyperlinkButton(
              key: const ValueKey('zaag-mix-reset'),
              style: const ButtonStyle(
                padding: WidgetStatePropertyAll(EdgeInsets.all(4)),
              ),
              onPressed: () => _set(c.resetMix),
              child: const Text('Reset', style: TextStyle(fontSize: 11)),
            ),
          ),
        ],
      ),
    ),
  ];
}
