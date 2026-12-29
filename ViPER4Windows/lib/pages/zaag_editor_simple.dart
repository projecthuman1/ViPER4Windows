// The Simple view of the Zaagify editor: the song as big blocks, four cards
// for the picked one, and three big buttons.
part of 'zaag_editor.dart';

extension _Simple on _ZaagEditorState {
  Widget _simple(bool remaking) {
    // (There is always a picked part here: the cards are about it.)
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
          const Center(
            child: Text(
              'Click a part of the song. Change it below. You hear it right '
              'away.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15),
            ),
          ),
          const SizedBox(height: 10),
          _bigParts(),
          const SizedBox(height: 12),
          Text(
            c.selection == null
                ? 'Pick a part'
                : 'You picked: ${c.selectionTitle}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, box) {
              final across = box.maxWidth >= 860
                  ? 4
                  : box.maxWidth >= 430
                  ? 2
                  : 1;
              final w = (box.maxWidth - 12 * (across - 1)) / across - .01;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final card in [
                    _kicksCard(),
                    _vocalsCard(),
                    _melodyCard(),
                    _endCard(),
                  ])
                    SizedBox(width: w, child: card),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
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

  Widget _bigParts() => Container(
    height: 118,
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

  Widget _bigPart(int i, Part p, bool on) {
    final bars = 4 * (p.to - p.from);
    return Tooltip(
      message: '${p.label}, $bars bars. Click it to change it.',
      child: GestureDetector(
        key: ValueKey('zaag-block-$i'),
        onTap: () {
          c.selectPartAt(p.from);
          if (!player.playing) playhead.value = c.blockStart(p.from);
        },
        child: Container(
          clipBehavior: Clip.hardEdge,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: p.kicks
                  ? const [Color(0xFF9B5CE8), Color(0xFF6A35B8)]
                  : const [Color(0xFF3C4A80), Color(0xFF28325C)],
            ),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: on ? const Color(0xFFFFFFFF) : const Color(0x55FFFFFF),
              width: on ? 3 : 1,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                p.label,
                maxLines: 2,
                overflow: TextOverflow.clip,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                '$bars bars',
                maxLines: 1,
                overflow: TextOverflow.clip,
                softWrap: false,
                style: const TextStyle(fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- cards

  Widget _card(
    StudioTrack t,
    String title,
    MiniPicture picture, {
    required List<Widget> below,
    String? icon,
  }) => Container(
    key: ValueKey('zaag-card-${t.name}'),
    height: 262,
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
    decoration: BoxDecoration(
      color: const Color(0x66231548),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: t.color.withValues(alpha: .55)),
    ),
    child: Column(
      children: [
        Row(
          children: [
            Icon3D(icon ?? t.icon, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0x660C0824),
              borderRadius: BorderRadius.circular(8),
            ),
            child: CustomPaint(painter: picture),
          ),
        ),
        const SizedBox(height: 6),
        ...below,
      ],
    ),
  );

  /// The value between two arrows.
  Widget _stepper<T>(
    String id,
    T value,
    List<(T, String)> items,
    void Function(T)? set, {
    String none = '',
  }) {
    final i = items.indexWhere((x) => x.$1 == value);
    void step(int d) =>
        set!(items[(math.max(0, i) + d + items.length) % items.length].$1);
    final can = set != null && items.length > 1;
    Widget arrow(int d) => Button(
      key: ValueKey('zaag-card-$id-${d < 0 ? 'prev' : 'next'}'),
      onPressed: can ? () => step(d) : null,
      child: Icon(
        d < 0 ? FluentIcons.chevron_left : FluentIcons.chevron_right,
        size: 12,
      ),
    );
    return SizedBox(
      height: 34,
      child: Row(
        children: [
          arrow(-1),
          Expanded(
            child: Text(
              i < 0 ? none : items[i].$2,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
          arrow(1),
        ],
      ),
    );
  }

  Widget _cardLevel(
    StudioTrack t,
    int now,
    int min,
    int max,
    void Function(int)? nudge,
  ) => SizedBox(
    height: 34,
    child: DbSlider(
      value: now.toDouble(),
      min: min.toDouble(),
      max: max.toDouble(),
      color: t.color,
      words: true,
      number: false,
      quieterKey: ValueKey('zaag-card-${t.name}-quieter'),
      louderKey: ValueKey('zaag-card-${t.name}-louder'),
      onDone: nudge == null
          ? null
          : (v) {
              final d = v.round() - now;
              if (d != 0) nudge(d);
            },
    ),
  );

  Widget _off(String s, {String? button, VoidCallback? f}) => SizedBox(
    height: 74,
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(
          child: Text(
            s,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            maxLines: button == null ? 4 : 2,
            style: _small,
          ),
        ),
        if (button != null) ...[
          const SizedBox(height: 4),
          Button(onPressed: f, child: Text(button)),
        ],
      ],
    ),
  );

  /// Start and length of what is picked, seconds.
  (double, double) get _shownSpan {
    final s = c.selection;
    if (s == null) return (0, math.max(1, c.a.duration));
    final t = c.blockStart(s.$1);
    return (t, math.max(.1, c.blockEnd(s.$2 - 1) - t));
  }

  List<(double, double, double)> _boxes(
    Iterable<(double, double, double)> of, // time, length, note
  ) {
    final (t0, len) = _shownSpan;
    final in_ = [
      for (final n in of)
        if (n.$1 < t0 + len && n.$1 + n.$2 > t0) n,
    ];
    if (in_.isEmpty) return const [];
    var lo = in_.map((n) => n.$3).reduce(math.min);
    var hi = in_.map((n) => n.$3).reduce(math.max);
    if (hi - lo < 6) {
      lo = (hi + lo) / 2 - 3; // (all on one note: in the middle)
      hi = lo + 6;
    }
    return [
      for (final n in in_)
        ((n.$1 - t0) / len, n.$2 / len, (n.$3 - lo) / (hi - lo)),
    ];
  }

  /// How loud [env] (dB, [ZaagResult.envelopeStep] apart) is over a span.
  List<double> _wave(List<double> env, double from, double len) {
    if (env.isEmpty) return const [];
    const step = ZaagResult.envelopeStep, n = 72;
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

  Widget _kicksCard() {
    const t = StudioTrack.kicks;
    final on = c.selectionHasKicks;
    final mine = c.canOwnKicks ? c.ownChoices : const <OwnChoice>[];
    // (The kicks of the style first, then every other style.)
    final ids = _flavorIds(mine);
    final byFlavor = ids.length > 1;
    return _card(
      t,
      'Kicks',
      MiniPicture(
        t.color,
        notes: _boxes([
          for (final k in c.kicks)
            (k.hit.t, c.lengthOf(k) * c.a.beatSec, k.at.toDouble()),
        ]),
      ),
      below: !on
          ? [
              _off(
                'No kicks in this part',
                button: 'Put kicks here',
                f: c.selection == null ? null : () => c.setKicks(true),
              ),
            ]
          : [
              if (byFlavor)
                _stepper<String>('kicks', _flavorNow, [
                  for (final id in ids) (id, _flavorName(id)),
                ], (v) => _quick(() => _setFlavor(v)))
              else
                _stepper<String>('kicks', c.shownRun.style ?? '', [
                  ('', styleTitle(c.autoPartStyle)),
                  for (final s in presetLibrary().keys)
                    if (s != c.autoPartStyle) (s, s),
                  for (final x in mine) (x.name, _styleName(x.name)),
                ], (v) => _quick(() => _setStyle(v))),
              _cardLevel(
                t,
                c.shownRun.kickDb,
                -9,
                6,
                (d) => _quick(() => c.nudgePartKickDb(d)),
              ),
            ],
    );
  }

  Widget _vocalsCard() {
    const t = StudioTrack.vocals;
    final on = c.selectionHasKicks;
    final (from, len) = _shownSpan;
    final voice = z.voiceEnvelope(c.result!);
    return _card(
      t,
      'Vocals',
      MiniPicture(t.color, wave: _wave(voice ?? c.result!.envelope, from, len)),
      below: !on
          ? [_off('Without kicks the singing is as in the song')]
          : [
              _stepper<int>(
                'vocals',
                c.shownRun.vocalPump?.index ?? -1,
                [
                  (-1, 'As the rest of the song'),
                  for (final v in VocalPump.values)
                    (
                      v.index,
                      v == VocalPump.off
                          ? 'Steady'
                          : 'Pumps: ${v.label.toLowerCase()}',
                    ),
                ],
                (i) => _quick(
                  () => c.setPartVocalPump(i < 0 ? null : VocalPump.values[i]),
                ),
              ),
              _cardLevel(
                t,
                c.shownRun.vocalDb,
                -9,
                9,
                (d) => _quick(() => c.nudgePartVocalDb(d)),
              ),
            ],
    );
  }

  Widget _melodyCard() {
    const t = StudioTrack.melody;
    final has = c.showMelody;
    final now = c.shownMelodySound;
    return _card(
      t,
      'Melody',
      MiniPicture(
        t.color,
        notes: _boxes([
          for (final n in c.melody)
            if (!n.off && n.hit.kind.tune)
              (n.hit.t, n.hit.len, n.hit.midi.toDouble()),
        ]),
      ),
      below: !has
          ? [
              _off(
                c.canMelody
                    ? 'No melody was added to this song'
                    : 'Press Save song once to add a melody',
                button: c.canMelody ? 'Play your own' : null,
                f: () {
                  _piano.setKind(TakeKind.melody);
                  if (!z.editorPiano.open) _piano.toggleOpen();
                },
              ),
            ]
          : [
              _stepper<RemixSound>(
                'melody',
                now ?? RemixSound.auto,
                [for (final s in RemixSound.values) (s, s.label)],
                (s) {
                  c.setMelodySound(s);
                  _hearFirstNote();
                },
              ),
              _cardLevel(
                t,
                c.edits.melody.db,
                MelodyEdits.minDb,
                MelodyEdits.maxDb,
                c.nudgeMelodyDb,
              ),
            ],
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

  Widget _endCard() {
    const t = StudioTrack.extra;
    final s = c.selection;
    final last = s != null && s.$2 >= c.blocks;
    final (from, len) = _shownSpan;
    final tail = math.min(len, 16 * c.a.beatSec);
    return _card(
      t,
      'How it ends',
      MiniPicture(
        t.color,
        wave: _wave(c.result!.envelope, from + len - tail, tail),
      ),
      below: [
        if (last)
          _stepper<Ending>('end', c.ending, [
            for (final e in Ending.values) (e, _endingName(e)),
          ], c.setEnding)
        else
          _stepper<PartStop>('end', c.shownStop, const [
            (PartStop.auto, 'The app decides'),
            (PartStop.none, 'Plays straight on'),
            (PartStop.kicks, 'Kicks stop for a beat'),
            (PartStop.silence, 'Silent for a moment'),
          ], s == null ? null : c.setStop),
        SizedBox(
          height: 34,
          child: Center(
            child: Text(
              last
                  ? 'The end of the song'
                  : 'What happens right before the next part',
              textAlign: TextAlign.center,
              style: _small,
            ),
          ),
        ),
      ],
    );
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
      final no = c.whyNotMagic(t, fallback: at);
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
