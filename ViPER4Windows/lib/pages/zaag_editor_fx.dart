// What the Studio lays over the edit, to see and to change: the rows with the
// beat, the sounds and the effects, what can be put in them, the effects of a
// track, the beat maker, and every track as a file of its own.
part of 'zaag_editor.dart';

/// What the tracks' own colours are for the three rows.
const _beatColor = Color(0xFF4DD0E1);
const _soundColor = Color(0xFFFFB74D);
const _fxColor = Color(0xFFE15BFF);

extension _Fx on _ZaagEditorState {
  EditBeats get _beats => EditBeats(c.a);

  /// Why nothing can be put in now; null: it can.
  String? get _noStudio => !c.ready
      ? 'Make an edit first.'
      : z.busy || _piano.busy
      ? 'Wait until this is done.'
      : null;

  // ---------------------------------------------------------------- hearing

  /// Plays from beat [from] to [to] with every change in, unless it plays
  /// already (then the change is heard where it is).
  Future<void> _hearBeats(double from, double to) async {
    if (player.playing || player.loading || _piano.busy) return;
    if (!await _ensureRender()) return;
    await _wantLive();
    _liveTimer?.cancel();
    await _syncLiveNow();
    if (!mounted || player.playing || z.busy || _piano.busy) return;
    if (!_liveReady) {
      _tell(_liveWhyNot ?? 'You hear it after Save song.');
      return;
    }
    final t = _beats.secAt(from).clamp(0.0, c.a.duration).toDouble();
    playhead.value = t;
    await player.play(from: t);
    if (!_piano.busy) {
      _partEnd = _beats.secAt(to).clamp(t + .2, c.a.duration).toDouble();
    }
  }

  /// What was put in from [at] on is heard: a bit before it, and not all of a
  /// long one.
  void _hearPlaced((double, double) at) =>
      _hearBeats(math.max(0, at.$1 - 4), math.min(at.$2, at.$1 + 28) + 4);

  void _putFx(BlockFx fx, {double? at}) {
    if (_noStudio != null) return;
    final on = c.addFx(fx, block: _playheadBlock, at: at);
    _set(() => _track = StudioTrack.effects);
    _showRow();
    _hearPlaced(on);
  }

  void _putSound(StudioSound s, {double? at}) {
    if (_noStudio != null) return;
    final on = c.addSound(s, block: _playheadBlock, at: at);
    _set(() => _track = StudioTrack.sounds);
    _showRow();
    _hearPlaced(on);
  }

  /// A sound file of the user's goes in: its copy in the app's folder plays.
  Future<void> _putFile({double? at}) async {
    if (_noStudio != null) return;
    final List<String> paths;
    if (_pickSounds case final pick?) {
      paths = await pick();
    } else {
      final files = await FilePicker.pickFiles(
        dialogTitle: 'Put a sound in the song',
        type: FileType.custom,
        allowedExtensions: [for (final e in soundExtensions) e.substring(1)],
      );
      paths = [for (final f in files) ?f.path];
    }
    if (paths.isEmpty || !mounted) return;
    _tell('Reading the sound…');
    try {
      final s = await ZaagSfxLibrary.importFile(
        File(paths.first),
        dir: z.studioSounds,
        ffmpeg: z.ffmpegPath,
      );
      final read = await loadStudioFiles(
        z.ffmpegPath,
        StudioEdits.none.withClips([SoundClip(file: s.file, at: 0, beats: 1)]),
        z.studioSounds,
        ZaagPlayer.sr,
      );
      final x = read[s.file];
      if (!mounted) return;
      if (x == null || x.isEmpty) throw const FormatException();
      _ownSounds[s.file] = x;
      final on = c.addOwnSound(
        s.file,
        s.name,
        x.length / 2 / ZaagPlayer.sr,
        block: _playheadBlock,
        at: at,
      );
      _set(() => _track = StudioTrack.sounds);
      _hearPlaced(on);
    } on SfxException catch (e) {
      _tell(e.message);
    } catch (_) {
      _tell('This file has no sound that can be read.');
    }
  }

  // ---------------------------------------------------------------- the rows

  double _snapBeat(double b) =>
      _snapTo <= 0 || HardwareKeyboard.instance.isAltPressed
      ? b
      : (b / _snapTo).roundToDouble() * _snapTo;

  /// The rows a list of stretches needs: each in the first one that is free
  /// ([most] of them, the rest on top of the last).
  List<int> _stacked(List<(double, double)> of, int most) {
    final ends = List.filled(most, double.negativeInfinity);
    final out = List.filled(of.length, 0);
    final order = [for (var i = 0; i < of.length; i++) i]
      ..sort((a, b) => of[a].$1.compareTo(of[b].$1));
    for (final i in order) {
      var r = ends.indexWhere((e) => e <= of[i].$1 + 1e-3);
      if (r < 0) r = most - 1;
      ends[r] = math.max(ends[r], of[i].$2);
      out[i] = r;
    }
    return out;
  }

  /// How strong an effect is over its length, for its picture.
  static List<double>? _shapeOf(BlockFx fx) => switch (fx) {
    BlockFx.rise || BlockFx.fadeOut || BlockFx.close => const [1, 0],
    BlockFx.open || BlockFx.fadeIn => const [0, 1],
    BlockFx.tapeStop => const [1, .97, .85, .6, 0],
    BlockFx.gate => [for (var i = 0; i < 64; i++) i % 4 < 2 ? .9 : .1],
    BlockFx.spin => [
      for (var i = 0; i < 65; i++) .5 + .4 * math.sin(i * math.pi / 8),
    ],
    _ => null,
  };

  List<Widget> _studioRows(TimelineGeometry g, double width) {
    final studio = c.studio, beats = _beats, no = _noStudio != null;
    double x(double beat) =>
        g.timeToX(beats.secAt(beat).clamp(0.0, c.a.duration).toDouble());
    double beatAt(double px) => beats.at(g.xToTime(px));

    Widget row<T extends Object>(
      StudioTrack t, {
      required String empty,
      required bool bare,
      required List<Widget> clips,
      required void Function(T what, double at) onDrop,
    }) {
      final (top, bottom) = TimelineLanes.of(t);
      return Positioned(
        left: 0,
        width: width,
        top: top,
        height: bottom - top,
        child: Builder(
          builder: (context) => DragTarget<Object>(
            onWillAcceptWithDetails: (d) => d.data is T && !no,
            onAcceptWithDetails: (d) {
              final at = (context.findRenderObject()! as RenderBox)
                  .globalToLocal(d.offset);
              onDrop(d.data as T, math.max(0, _snapBeat(beatAt(at.dx))));
            },
            builder: (context, over, _) => GestureDetector(
              key: ValueKey('zaag-row-${t.name}'),
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) {
                c
                  ..pickStudio(null)
                  ..clearKickSelection()
                  ..clearNotes()
                  ..clearSelection();
                _set(() => _track = t);
                _seek(g.xToTime(d.localPosition.dx));
              },
              child: Container(
                decoration: BoxDecoration(
                  color: t.color.withValues(
                    alpha: over.isNotEmpty
                        ? .35
                        : _track == t
                        ? .13
                        : .06,
                  ),
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (bare)
                      Positioned(
                        left: 8,
                        top: 0,
                        bottom: 0,
                        child: IgnorePointer(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(empty, style: _small),
                          ),
                        ),
                      ),
                    ...clips,
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final fxRow = _stacked([for (final b in studio.blocks) (b.from, b.to)], 2);
    final soundRow = _stacked([
      for (final s in studio.clips) (s.at, s.at + s.beats),
    ], 2);
    const rowPx = 18.0;

    Widget clip({
      required String key,
      required double from,
      required double to,
      required int line,
      required String label,
      required String icon,
      required Color color,
      required StudioPick me,
      required bool stretches,
      required String tip,
      List<double>? shape,
      required void Function(double from, double to, bool done) put,
    }) {
      final l = x(from), r = math.max(l + 6, x(to));
      return Positioned(
        left: l,
        width: r - l,
        top: 1 + line * rowPx,
        height: rowPx - 1,
        child: StudioClip(
          key: ValueKey(key),
          label: label,
          icon: icon,
          color: color,
          picked: c.studioPick == me,
          stretches: stretches,
          enabled: !no,
          tip: tip,
          shape: shape,
          onPick: (px) => _clipTap(me, beatAt(l + px)),
          onMenu: (at) => _clipMenu(me, at),
          onDrag: (what, dx, done) {
            final s = _clipFrom ??= (from, to);
            if (c.studioPick != me) c.pickStudio(me);
            _track = me.sound ? StudioTrack.sounds : StudioTrack.effects;
            final l0 = x(s.$1), r0 = x(s.$2), len = s.$2 - s.$1;
            final least = math.max(.25, _snapTo);
            switch (what) {
              case ClipGrab.move:
                final at = _snapBeat(
                  beatAt(math.max(0, l0 + dx)),
                ).clamp(0.0, math.max(0.0, c.songBeats - .25)).toDouble();
                put(at, at + len, done);
              case ClipGrab.start:
                final at = math.min(_snapBeat(beatAt(l0 + dx)), s.$2 - least);
                put(math.max(0, at), s.$2, done);
              case ClipGrab.end:
                final at = math.max(_snapBeat(beatAt(r0 + dx)), s.$1 + least);
                put(s.$1, at, done);
            }
            if (done) _clipFrom = null;
          },
        ),
      );
    }

    return [
      row<BeatPreset>(
        StudioTrack.beat,
        empty: 'Claps, hats, your own beat: click here',
        bare: studio.loops.isEmpty,
        onDrop: (p, at) {
          c.selectPartAt((at / 16).floor());
          c.setBeat(p.rows);
          _openDock(StudioDock.beat);
        },
        clips: [
          for (final (i, l) in studio.loops.indexed)
            Positioned(
              left: x(l.from),
              width: math.max(4, x(l.to) - x(l.from)),
              top: 2,
              bottom: 2,
              child: Tooltip(
                message: 'The beat here. Click it to change it.',
                child: GestureDetector(
                  key: ValueKey('zaag-loop-$i'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (_tool == EditTool.erase) {
                      c.setBeat(const {}, block: (l.from / 16).floor());
                      return;
                    }
                    c
                      ..pickStudio(null)
                      ..selectPartAt((math.max(l.from, 0) / 16 + 1e-6).floor());
                    _openDock(StudioDock.beat);
                  },
                  child: CustomPaint(painter: _LoopPainter(l, _beatColor)),
                ),
              ),
            ),
        ],
      ),
      row<StudioSound>(
        StudioTrack.sounds,
        empty: 'Booms, risers, your own files: click here',
        bare: studio.clips.isEmpty,
        onDrop: (s, at) => _putSound(s, at: at),
        clips: [
          for (final (i, s) in studio.clips.indexed)
            clip(
              key: 'zaag-sound-$i',
              from: s.at,
              to: s.at + s.beats,
              line: soundRow[i],
              label: s.label,
              icon: s.icon,
              color: _soundColor,
              me: (sound: true, i: i),
              stretches: s.sound?.fills ?? true,
              tip: '${s.label}: drag it where you want it',
              put: (from, to, done) => c.setClip(
                i,
                s.copyWith(at: from, beats: to - from),
                done: done,
              ),
            ),
        ],
      ),
      row<BlockFx>(
        StudioTrack.effects,
        empty: 'Underwater, stutter, echo…: click here',
        bare: studio.blocks.isEmpty,
        onDrop: (fx, at) => _putFx(fx, at: at),
        clips: [
          for (final (i, b) in studio.blocks.indexed)
            clip(
              key: 'zaag-effect-$i',
              from: b.from,
              to: b.to,
              line: fxRow[i],
              label: b.on == null
                  ? b.fx.label
                  : '${b.fx.label} · ${_nameOf(StudioTrack.ofMix(b.on!))}',
              icon: b.fx.icon,
              color: b.on == null ? _fxColor : StudioTrack.ofMix(b.on!).color,
              me: (sound: false, i: i),
              stretches: true,
              tip: '${b.fx.label}: ${b.fx.help}. Drag it, or pull its ends.',
              shape: _shapeOf(b.fx),
              put: (from, to, done) => c.setBlock(
                i,
                b.copyWith(from: from, to: to),
                done: done,
              ),
            ),
        ],
      ),
      // (The line of the playhead goes over them.)
      Positioned(
        left: 0,
        width: width,
        top: TimelineLanes.beatTop,
        height: TimelineLanes.height - TimelineLanes.beatTop,
        child: IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(painter: _LinePainter(playhead, g)),
          ),
        ),
      ),
    ];
  }

  void _clipTap(StudioPick p, double at) {
    switch (_tool) {
      case EditTool.erase:
        c.removeStudio(p);
        return;
      case EditTool.cut when !p.sound:
        c.cutBlock(p.i, _snapBeat(at));
        return;
      case EditTool.hear when p.sound:
        _hearClip(c.studio.clips[p.i]);
        return;
      default:
    }
    c.pickStudio(p);
    _set(() => _track = p.sound ? StudioTrack.sounds : StudioTrack.effects);
  }

  /// A sound on its own.
  Future<void> _hearClip(SoundClip s) async {
    final band = await _bandNow(c.tracksNow(split: false));
    final x = band.soundOf(s);
    if (x != null && x.isNotEmpty) await player.playHit(x);
  }

  void _hearDrum(BeatVoice v) async {
    final band = await _bandNow(c.tracksNow(split: false));
    await player.playHit(band.drum(v, 0));
  }

  void _clipMenu(StudioPick p, Offset at) {
    c.pickStudio(p);
    _set(() => _track = p.sound ? StudioTrack.sounds : StudioTrack.effects);
    _menu.showFlyout<void>(
      position: at,
      builder: (context) => MenuFlyout(
        items: [
          MenuFlyoutItem(
            leading: const ButtonIcon(FluentIcons.copy),
            text: const Text('Once more after it'),
            onPressed: () => c.doubleStudio(p),
          ),
          MenuFlyoutItem(
            leading: const ButtonIcon(FluentIcons.delete),
            text: const Text('Take it out'),
            onPressed: () => c.removeStudio(p),
          ),
        ],
      ),
    );
  }

  /// The keys for a picked clip.
  bool _clipKey(LogicalKeyboardKey k) {
    final p = c.studioPick;
    if (p == null) return false;
    if (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) {
      c.removeStudio(p);
    } else if (k == LogicalKeyboardKey.escape) {
      c.pickStudio(null);
    } else if (k == LogicalKeyboardKey.keyD) {
      c.doubleStudio(p);
    } else if (k == LogicalKeyboardKey.arrowLeft ||
        k == LogicalKeyboardKey.arrowRight) {
      final d =
          (k == LogicalKeyboardKey.arrowLeft ? -1 : 1) *
          (_snapTo > 0 ? _snapTo : .25);
      if (c.pickedClip case final s?) {
        c.setClip(p.i, s.copyWith(at: math.max(0, s.at + d)));
      } else if (c.pickedBlock case final b?) {
        if (b.from + d >= 0) {
          c.setBlock(p.i, b.copyWith(from: b.from + d, to: b.to + d));
        }
      }
    } else {
      return false;
    }
    return true;
  }

  // ------------------------------------------------------- what is picked

  Widget _palette(List<Widget> tiles) =>
      Wrap(spacing: 6, runSpacing: 6, children: tiles);

  Widget _amount(
    String label,
    double v,
    double min,
    double max,
    Color color,
    String Function(double) show,
    void Function(double v, bool done) set, {
    String? key,
  }) => Row(
    children: [
      SizedBox(
        width: 76,
        child: Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ),
      Expanded(
        child: SliderTheme(
          data: SliderThemeData(
            activeColor: WidgetStatePropertyAll(color),
            thumbColor: WidgetStatePropertyAll(color),
            margin: EdgeInsets.zero,
          ),
          child: Slider(
            key: key == null ? null : ValueKey(key),
            value: v.clamp(min, max).toDouble(),
            min: min,
            max: max,
            onChanged: (x) => set(x, false),
            onChangeEnd: (x) => set(x, true),
          ),
        ),
      ),
      SizedBox(
        width: 48,
        child: Text(
          show(v),
          textAlign: TextAlign.right,
          style: const TextStyle(fontSize: 11),
        ),
      ),
    ],
  );

  String _beatsText(double b) {
    final n = (b * 4).round() / 4;
    String s(double x) => x == x.roundToDouble() ? '${x.round()}' : '$x';
    return n >= 4 && n % 4 == 0
        ? '${s(n / 4)} bar${n == 4 ? '' : 's'}'
        : '${s(n)} beat${n == 1 ? '' : 's'}';
  }

  String _whereText(double beat) {
    final bar = (beat / 4 + 1e-6).floor();
    return 'bar ${bar + 1}, beat ${(beat - 4 * bar + 1).toStringAsFixed(0)}';
  }

  List<Widget> _clipButtons(StudioPick p) => [
    const SizedBox(height: 8),
    Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        Button(
          key: const ValueKey('zaag-clip-hear'),
          onPressed: () {
            if (c.pickedClip case final s?) {
              _hearPlaced((s.at, s.at + s.beats));
            } else if (c.pickedBlock case final b?) {
              _hearPlaced((b.from, b.to));
            }
          },
          child: _iconText(FluentIcons.play, 'Hear it'),
        ),
        Button(
          key: const ValueKey('zaag-clip-double'),
          onPressed: () => c.doubleStudio(p),
          child: _iconText(FluentIcons.copy, 'Once more'),
        ),
        Button(
          key: const ValueKey('zaag-clip-delete'),
          onPressed: () => c.removeStudio(p),
          child: _iconText(FluentIcons.delete, 'Take it out'),
        ),
      ],
    ),
    const SizedBox(height: 12),
    const Divider(),
    const SizedBox(height: 8),
  ];

  List<Widget> _effectsPanel() {
    final p = c.studioPick, b = c.pickedBlock;
    final tracks = _mixTracks;
    return [
      if (b != null) ...[
        Row(
          children: [
            Icon3D(b.fx.icon, size: 26),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(b.fx.label, style: _bold.copyWith(fontSize: 15)),
                  Text(
                    '${_whereText(b.from)} · ${_beatsText(b.to - b.from)}',
                    style: _small,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (b.fx.hasAmount)
          _amount(
            'How much',
            b.amount,
            0,
            1,
            _fxColor,
            (v) => '${(v * 100).round()}%',
            (v, done) => c.setBlock(p!.i, b.copyWith(amount: v), done: done),
            key: 'zaag-effect-amount',
          ),
        const SizedBox(height: 4),
        Row(
          children: [
            const SizedBox(
              width: 76,
              child: Text(
                'On',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
            Expanded(
              child: ComboBox<String>(
                key: const ValueKey('zaag-effect-on'),
                isExpanded: true,
                value: tracks.contains(b.on) ? b.on!.name : '',
                items: [
                  const ComboBoxItem(value: '', child: Text('Everything')),
                  for (final t in tracks)
                    ComboBoxItem(
                      value: t.name,
                      child: Text('Only ${_nameOf(StudioTrack.ofMix(t))}'),
                    ),
                ],
                onChanged: (n) => c.setBlock(
                  p!.i,
                  b.copyWith(on: tracks.where((t) => t.name == n).firstOrNull),
                ),
              ),
            ),
          ],
        ),
        if (b.fx.canEaseIn || b.fx.canEaseOut) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              if (b.fx.canEaseIn)
                Tooltip(
                  message: 'On: it comes in with a quick sweep. Off: at once.',
                  child: Checkbox(
                    key: const ValueKey('zaag-effect-in'),
                    checked: b.smoothIn,
                    onChanged: (v) =>
                        c.setBlock(p!.i, b.copyWith(smoothIn: v ?? false)),
                    content: const Text('Smooth start'),
                  ),
                ),
              if (b.fx.canEaseOut)
                Tooltip(
                  message:
                      'On: it goes with a quick sweep. Off: at once, which is '
                      'right into a drop.',
                  child: Checkbox(
                    key: const ValueKey('zaag-effect-out'),
                    checked: b.smoothOut,
                    onChanged: (v) =>
                        c.setBlock(p!.i, b.copyWith(smoothOut: v ?? false)),
                    content: const Text('Smooth end'),
                  ),
                ),
            ],
          ),
        ],
        ..._clipButtons(p!),
      ],
      const Text('PUT ONE IN', style: _capsStyle),
      const SizedBox(height: 2),
      const Text(
        'Click: it goes where it fits in the picked part. Or drag it to the '
        'row yourself.',
        style: _small,
      ),
      const SizedBox(height: 8),
      _palette([
        for (final fx in BlockFx.values)
          PictureTile(
            key: ValueKey('zaag-put-${fx.name}'),
            icon: fx.icon,
            label: fx.label,
            tip: fx.help,
            color: _fxColor,
            big: false,
            drag: fx,
            onTap: _noStudio != null ? null : () => _putFx(fx),
          ),
      ]),
    ];
  }

  List<Widget> _soundsPanel() {
    final p = c.studioPick, s = c.pickedClip;
    return [
      if (s != null) ...[
        Row(
          children: [
            Icon3D(s.icon, size: 26),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _bold.copyWith(fontSize: 15),
                  ),
                  Text(
                    '${_whereText(s.at)} · ${_beatsText(s.beats)}',
                    style: _small,
                  ),
                ],
              ),
            ),
          ],
        ),
        if (s.sound == null && (_ownSounds[s.file]?.isEmpty ?? false))
          _hint('Its file is gone, so it is silent.'),
        const SizedBox(height: 8),
        _amount(
          'Loud',
          s.db,
          -24,
          12,
          _soundColor,
          dbText,
          (v, done) =>
              c.setClip(p!.i, s.copyWith(db: (v * 2).round() / 2), done: done),
          key: 'zaag-sound-db',
        ),
        _amount(
          'Pitch',
          s.semi.toDouble(),
          -12,
          12,
          _soundColor,
          (v) => v == 0 ? '0' : '${v > 0 ? '+' : ''}${v.round()}',
          (v, done) => c.setClip(p!.i, s.copyWith(semi: v.round()), done: done),
          key: 'zaag-sound-pitch',
        ),
        const SizedBox(height: 4),
        Checkbox(
          key: const ValueKey('zaag-sound-back'),
          checked: s.back,
          onChanged: (v) => c.setClip(p!.i, s.copyWith(back: v ?? false)),
          content: const Text('Backwards'),
        ),
        ..._clipButtons(p!),
      ],
      const Text('PUT ONE IN', style: _capsStyle),
      const SizedBox(height: 2),
      const Text(
        'Click: it goes where it fits in the picked part. Or drag it to the '
        'row yourself.',
        style: _small,
      ),
      const SizedBox(height: 8),
      _palette([
        for (final s in StudioSound.values)
          PictureTile(
            key: ValueKey('zaag-put-${s.name}'),
            icon: s.icon,
            label: s.label,
            tip: s.help,
            color: _soundColor,
            big: false,
            drag: s,
            onTap: _noStudio != null ? null : () => _putSound(s),
          ),
        PictureTile(
          key: const ValueKey('zaag-put-file'),
          icon: 'folder',
          label: 'Your own file…',
          tip: 'Any sound on this computer',
          color: const Color(0xFF8FA8FF),
          big: false,
          onTap: _noStudio != null ? null : _putFile,
        ),
      ]),
      _trackFx(MixTrack.sounds),
    ];
  }

  List<Widget> _beatPanel() => [
    const Text('BEATS', style: _capsStyle),
    const SizedBox(height: 8),
    _palette(_beatTiles(big: false)),
    const SizedBox(height: 8),
    Button(
      key: const ValueKey('zaag-beat-open'),
      onPressed: () => _openDock(StudioDock.beat),
      child: const Text('Make your own'),
    ),
    _trackFx(MixTrack.beat),
  ];

  List<Widget> _beatTiles({required bool big}) {
    final now = c.beatIn(_playheadBlock);
    bool same(Map<BeatVoice, int> rows) =>
        now != null &&
        BeatVoice.values.every((v) => (now.rows[v] ?? 0) == (rows[v] ?? 0));
    void put(Map<BeatVoice, int> rows) {
      c.setBeat(rows, block: _playheadBlock);
      final (from, to) = c.beatsOfPart(_playheadBlock);
      if (rows.isNotEmpty) _hearBeats(from, math.min(to, from + 32));
    }

    return [
      PictureTile(
        key: const ValueKey('zaag-beat-none'),
        icon: 'mute',
        label: 'No beat',
        color: _beatColor,
        big: big,
        on: big && now == null,
        onTap: _noStudio != null ? null : () => put(const {}),
      ),
      for (final p in BeatPreset.values)
        PictureTile(
          key: ValueKey('zaag-beat-${p.name}'),
          icon: p.icon,
          label: p.label,
          color: _beatColor,
          big: big,
          on: same(p.rows),
          drag: big ? null : p,
          onTap: _noStudio != null ? null : () => put(p.rows),
        ),
    ];
  }

  /// The drum grid of the picked part, with the step that plays lit up.
  Widget _beatGrid() => BeatGrid(
    loop: c.beatIn(_playheadBlock),
    step: _stepNow,
    onStep: _noStudio != null
        ? null
        : (v, step) => c.toggleStep(v, step, block: _playheadBlock),
    onHear: _hearDrum,
  );

  Widget _beatMaker() {
    final has = c.beatIn(_playheadBlock) != null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _beatGrid()),
        const SizedBox(width: 12),
        SizedBox(
          width: 196,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'For ${c.selection == null ? _shownPart?.label ?? 'this part' : c.selectionTitle}',
                  style: _bold,
                ),
                const Text(
                  'One bar, again and again. Click or drag over the boxes.',
                  style: _small,
                ),
                const SizedBox(height: 8),
                Button(
                  key: const ValueKey('zaag-beat-drops'),
                  onPressed: has
                      ? () => c.beatInDrops(block: _playheadBlock)
                      : null,
                  child: const Text('The same in every drop'),
                ),
                const SizedBox(height: 6),
                Button(
                  key: const ValueKey('zaag-beat-clear'),
                  onPressed: has
                      ? () => c.setBeat(const {}, block: _playheadBlock)
                      : null,
                  child: const Text('No beat here'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------- track effects

  /// The effects of track [t] with one click, and the way to all its knobs.
  Widget _trackFx(MixTrack t) {
    final now = c.studio.fxOf(t), preset = FxPreset.of(now);
    final name = _nameOf(StudioTrack.ofMix(t));
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('EFFECTS ON ${name.toUpperCase()}', style: _capsStyle),
          const SizedBox(height: 8),
          _palette([
            for (final p in FxPreset.values)
              PictureTile(
                key: ValueKey('zaag-fx-${t.name}-${p.name}'),
                icon: p.icon,
                label: p.label,
                tip: p.help,
                color: StudioTrack.ofMix(t).color,
                big: false,
                on: preset == p,
                onTap: _noStudio != null
                    ? null
                    : () {
                        c.setTrackFx(t, p.fx);
                        final (from, to) = c.beatsOfPart(_playheadBlock);
                        _hearBeats(from, math.min(to, from + 32));
                      },
              ),
          ]),
          const SizedBox(height: 8),
          HyperlinkButton(
            key: ValueKey('zaag-fx-${t.name}-knobs'),
            onPressed: () {
              _rackOf = t;
              _openDock(StudioDock.mixer);
            },
            child: const Text('All its knobs', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  /// The knobs of the track that is picked in the mixer.
  Widget _rack() {
    final tracks = _mixTracks;
    final t = tracks.contains(_rackOf) ? _rackOf : tracks.first;
    final look = StudioTrack.ofMix(t), now = c.studio.fxOf(t);
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
      decoration: BoxDecoration(
        color: look.color.withValues(alpha: .07),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: look.color.withValues(alpha: .5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon3D(look.icon, size: 16),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Effects on ${_nameOf(look)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _bold,
                ),
              ),
              const SizedBox(width: 10),
              DropDownButton(
                key: const ValueKey('zaag-rack-preset'),
                title: Text(
                  FxPreset.of(now)?.label ?? 'Your own',
                  style: const TextStyle(fontSize: 12),
                ),
                items: [
                  for (final p in FxPreset.values)
                    MenuFlyoutItem(
                      leading: Icon3D(p.icon, size: 16),
                      text: Text('${p.label}: ${p.help.toLowerCase()}'),
                      onPressed: () => c.setTrackFx(t, p.fx),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          Expanded(
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 2,
                runSpacing: 2,
                children: [
                  for (final k in FxKnob.values)
                    FxKnobView(
                      key: ValueKey('zaag-knob-${k.name}'),
                      knob: k,
                      value: now.of(k),
                      color: look.color,
                      onChanged: z.busy
                          ? null
                          : (v, done) => c.setFxKnob(t, k, v, done: done),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _meter({required bool vertical}) => LevelMeter(
    at: playhead,
    heard: () => player.hearingPrevious ? null : player.heard,
    playing: () => player.playing,
    sr: ZaagPlayer.sr,
    vertical: vertical,
  );

  Widget _overview() {
    final dur = math.max(1.0, c.a.duration);
    return SongOverview(
      scroll: _scroll,
      playhead: playhead,
      duration: dur,
      zoom: zoom,
      wave: _wave(c.envelope, 0, dur, 240),
      parts: [
        for (final p in c.parts)
          (
            c.blockStart(p.from) / dur,
            c.blockEnd(p.to - 1) / dur,
            p.kicks ? TrackColors.parts : const Color(0xFF4A62A8),
          ),
      ],
    );
  }

  // ----------------------------------------------------- tracks as files

  /// Writes every track as a file of its own, to go on with in another program.
  Future<void> _exportTracks() async {
    final r = c.result;
    if (r == null || _exporting) return;
    if (c.orderChanged || c.tempoStale) {
      _tell('Press Save song first: the parts are in a new order.');
      return;
    }
    _set(() => _exporting = true);
    _status = 'Getting the tracks ready…';
    String said;
    try {
      if (!await _ensureRender()) throw const FormatException();
      await _wantLive();
      await _syncLiveNow();
      final live = _live;
      if (live == null || !_liveReady) {
        throw FormatException(_liveWhyNot ?? 'Press Save song once first.');
      }
      const sr = ZaagPlayer.sr;
      final plan = c.plan, hits = [...plan.hits];
      final pump = LongPump.of(plan), was = _livePump;
      final voice = (c.voiceLiftOf(plan), c.voiceLiftOf(c.rendered));
      if ((voice.$1?.moves ?? false) || (voice.$2?.moves ?? false)) {
        await _findLiveVoice(live);
      }
      // (All of them, also where one is listened to alone.)
      final tracks = LiveTracks(
        c.edits.mix,
        c.a,
        split: live.hasVoice,
        studio: c.edits.studio,
      );
      final dot = r.output.lastIndexOf('.');
      final dir = Directory(
        '${dot < 0 ? r.output : r.output.substring(0, dot)} (Tracks)',
      );
      final all = _mixTracks, frames = live.out.length ~/ 2;
      var made = 0;
      for (final (i, t) in all.indexed) {
        if (!mounted) return;
        _set(
          () => _status =
              'Writing the tracks: ${_nameOf(StudioTrack.ofMix(t))} '
              '(${i + 1} of ${all.length})…',
        );
        final out = Float32List(2 * frames);
        var any = false;
        for (var b = 0; b < c.a.bars; b += 4) {
          final from = b == 0 ? 0.0 : c.a.barStart(b);
          final to = b + 4 < c.a.bars ? c.a.barStart(b + 4) : frames / sr;
          final x = await _withStudio(
            live,
            tracks,
            from,
            to,
            hits: hits,
            bedGain: pump == null && was == null
                ? null
                : (t) => ((pump?.gainAt(t) ?? 1) / (was?.gainAt(t) ?? 1)).clamp(
                    0.0,
                    2.0,
                  ),
            voice: voice,
            only: t,
          );
          if (!mounted) return;
          if (x != null) {
            any = true;
            final f0 = 2 * (from * sr).round();
            out.setRange(
              math.min(f0, out.length),
              math.min(f0 + x.length, out.length),
              x,
            );
          }
          // (The page goes on in between.)
          await Future<void>.delayed(Duration.zero);
        }
        if (!any || !out.any((v) => v != 0)) continue;
        // (None of them over full scale, each as loud as it is in the song:
        // together they are the song again.)
        for (var j = 0; j < out.length; j++) {
          out[j] = (out[j] * .5).clamp(-1.0, 1.0);
        }
        dir.createSync(recursive: true);
        final file = '${dir.path}\\${_nameOf(StudioTrack.ofMix(t))}.wav';
        await encodeFile(z.ffmpegPath, out, sr, file);
        made++;
      }
      said =
          'Saved $made tracks in "${dir.path.split(RegExp(r'[\\/]')).last}", '
          'next to the edit. Each is 6 dB quieter than in the song, so none '
          'is too loud.';
    } on FormatException catch (e) {
      said = e.message.isEmpty ? 'Press Save song once first.' : e.message;
    } catch (_) {
      said = 'The tracks could not be saved.';
    }
    _exporting = false;
    _tell(said);
  }

  Widget _exportButton() => Tooltip(
    message:
        'Every track as a sound file (WAV) of its own, as you hear it live, '
        'for other music programs',
    child: Button(
      key: const ValueKey('zaag-export'),
      onPressed: _exporting || z.busy ? null : _exportTracks,
      child: _iconText(
        FluentIcons.export,
        _exporting ? 'Exporting…' : 'Export tracks',
      ),
    ),
  );
}

const _capsStyle = TextStyle(
  fontSize: 11,
  letterSpacing: .8,
  fontWeight: FontWeight.w800,
  color: AppColors.subtitleText,
);

/// The hits of a beat, small, bar after bar.
class _LoopPainter extends CustomPainter {
  const _LoopPainter(this.loop, this.color);
  final BeatLoop loop;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final box = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(5),
    );
    canvas
      ..drawRRect(box, Paint()..color = color.withValues(alpha: .25))
      ..drawRRect(
        box,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = color,
      );
    final beats = loop.to - loop.from, px = size.width / (4 * beats);
    final rows = [
      for (final v in BeatVoice.values)
        if ((loop.rows[v] ?? 0) != 0) v,
    ];
    if (rows.isEmpty || px < .8) return;
    final h = (size.height - 4) / rows.length, p = Paint();
    for (final (i, v) in rows.indexed) {
      p.color = beatColor(v);
      for (var k = (4 * loop.from).ceil(); k < 4 * loop.to - 1e-6; k++) {
        if (!loop.plays(v, k % BeatLoop.steps)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            (k - 4 * loop.from) * px,
            2 + i * h,
            math.max(1, px * .7),
            math.max(1, h - 1),
          ),
          p,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_LoopPainter o) => o.loop != loop;
}

/// The line of the playhead over the clips.
class _LinePainter extends CustomPainter {
  _LinePainter(this.at, this.g) : super(repaint: at);
  final ValueNotifier<double> at;
  final TimelineGeometry g;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(
    Rect.fromLTWH(g.timeToX(at.value) - 1, 0, 2, size.height),
    Paint()..color = const Color(0xFFFFFFFF),
  );

  @override
  bool shouldRepaint(_LinePainter o) => o.g.pxPerSec != g.pxPerSec;
}
