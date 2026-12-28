import 'dart:async';
import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:viper4windows/pages/kick_designer_model.dart';
import 'package:viper4windows/pages/kick_designer_side.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_player.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

export 'package:viper4windows/pages/kick_designer_use.dart';

// The bottom bar of the kick designer: hearing the kick, the collection with
// its eight places, and what is done with it. It also joins the two halves of
// the window: whatever changes in the model is heard by the player.

/// What is dragged: a kick of Mine from the list ([place] null), or the one at
/// a place of the collection.
class KickDrag {
  final KickDesign kick;
  final int? place;
  const KickDrag(this.kick, {this.place});
}

/// The colour of each job, by its place.
const kJobColors = [
  Color(0xFFFF3D9A),
  Color(0xFFFFAE2E),
  Color(0xFF14C8E8),
  Color(0xFFFF7A3D),
  Color(0xFF12C98A),
  Color(0xFF8A7BFF),
  Color(0xFFC6E34D),
  Color(0xFFC6E34D),
];

const _sub = AppColors.subtitleText;

class KickDesignerDock extends StatefulWidget {
  static const height = 150.0;

  final KickDesignerModel model;
  final DesignPlayer player;

  /// "Use in my mix" was pressed.
  final VoidCallback onUse;
  const KickDesignerDock({
    super.key,
    required this.model,
    required this.player,
    required this.onUse,
  });

  @override
  State<KickDesignerDock> createState() => _KickDesignerDockState();
}

class _KickDesignerDockState extends State<KickDesignerDock> {
  KickDesignerModel get _m => widget.model;
  DesignPlayer get _p => widget.player;

  StreamSubscription<KickAsk>? _asks;

  /// The place whose kick is heard in the drop now, and the one that was
  /// clicked; -1: none.
  final _sounds = ValueNotifier(-1), _clicked = ValueNotifier(-1);
  Timer? _off;

  @override
  void initState() {
    super.initState();
    _join();
  }

  @override
  void didUpdateWidget(KickDesignerDock old) {
    super.didUpdateWidget(old);
    if (old.model == _m && old.player == _p) return;
    _part(old);
    _join();
  }

  void _join() {
    _heard = null;
    _asks = _m.asks.listen((a) {
      _sync();
      if (!a.pulled) _p.once(a.kick.id == _m.kick.id ? null : a.kick);
    });
    _m.addListener(_sync);
    _p.beat.addListener(_onBeat);
    _sync();
  }

  void _part(KickDesignerDock w) {
    _asks?.cancel();
    w.model.removeListener(_sync);
    w.player.beat.removeListener(_onBeat);
  }

  @override
  void dispose() {
    _part(widget);
    _off?.cancel();
    _sounds.dispose();
    _clicked.dispose();
    super.dispose();
  }

  /// All that is heard of the model, as it was the last time.
  List<Object?>? _heard;

  /// The player gets what is new in the model. (Which also tells of much that
  /// can't be heard.)
  void _sync() {
    final k = _m.shown, places = _m.places, at = _m.pitch;
    final now = [
      k.id,
      k.sound,
      _m.pulling,
      at,
      for (final p in places) ...[p?.id, p?.sound],
    ];
    if (listEquals(now, _heard)) return;
    _heard = now;
    _p
      ..setPitch(bpm: at.bpm, homeHz: at.homeHz)
      ..show(k, places: places, pulling: _m.pulling);
  }

  void _onBeat() {
    final at = _p.beat.value;
    var place = -1;
    if (at != null && _p.mode != HearMode.beat) {
      for (final h in _p.line) {
        if (at >= h.at && at < h.at + h.len) place = h.place;
      }
    }
    _sounds.value = place;
  }

  void _setMode(HearMode m) {
    _p.mode = m;
    if (_p.mode == m) _p.hear();
  }

  void _rhythm(KickRhythm r) {
    _m.rhythm(r);
    _setMode(HearMode.beat);
  }

  void _tap(int place) {
    _clicked.value = place;
    _off?.cancel();
    _off = Timer(const Duration(milliseconds: 180), () => _clicked.value = -1);
    _m.playAt(place);
  }

  void _drop(int place, KickDrag d) {
    final from = d.place;
    from == null ? _m.putAt(place, d.kick.id) : _m.swap(from, place);
  }

  @override
  Widget build(BuildContext context) => DesignerCard(
    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
    child: ListenableBuilder(
      listenable: Listenable.merge([_m, _p]),
      builder: (context, _) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: 150, child: _HearButton(_p)),
          const SizedBox(width: 14),
          SizedBox(width: 252, child: _ways()),
          const SizedBox(width: 14),
          Expanded(child: _collection()),
          const SizedBox(width: 14),
          SizedBox(
            width: 180,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                DesignerBig(
                  icon: 'star',
                  label: 'Save kick',
                  height: 50,
                  onPressed: _m.save,
                ),
                const SizedBox(height: 7),
                DesignerBig(
                  icon: 'rocket',
                  label: 'Use in my mix',
                  height: 50,
                  colors: AppColors.goGradient,
                  onPressed: widget.onUse,
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _ways() => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      DesignerSwitch(
        items: [
          for (final m in HearMode.values)
            (
              label: m == HearMode.song && _p.busy ? 'One moment...' : m.label,
              tip: switch (m) {
                HearMode.beat => 'This kick alone, over two bars',
                HearMode.drop => 'Eight bars, played by your collection',
                HearMode.song when _p.hasBed =>
                  'Over the drop of your song, in place of its kicks',
                _ =>
                  _m.song == null
                      ? 'Open a song in Zaagify first'
                      : 'Make an edit first, then I can play over it.',
              },
              on: m == _p.mode,
              onPressed: m != HearMode.song || _p.hasBed
                  ? () => _setMode(m)
                  : null,
            ),
        ],
      ),
      const SizedBox(height: 6),
      for (final row in const [
        [KickRhythm.straight, KickRhythm.longOne, KickRhythm.taa],
        [KickRhythm.speedUp, KickRhythm.ttt],
      ]) ...[
        if (row.length == 2) const SizedBox(height: 5),
        Row(
          children: [
            for (final (i, r) in row.indexed) ...[
              if (i > 0) const SizedBox(width: 5),
              Expanded(
                flex: r.label.length + 5,
                child: _RhythmChip(
                  r.label,
                  on: _p.mode == HearMode.beat && _m.shown.rhythm == r,
                  onPressed: () => _rhythm(r),
                ),
              ),
            ],
          ],
        ),
      ],
    ],
  );

  Widget _collection() => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth > 600;
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: 128,
                child: KickNameBox(
                  name: _m.collection.name,
                  size: 14,
                  onDone: (n) => _m.renameCollection(n ?? ''),
                ),
              ),
              const SizedBox(width: 5),
              Flexible(
                flex: 3,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: [
                      DesignerChip(
                        'Next',
                        tip: 'The next one of your collections',
                        onPressed: _m.nextCollection,
                      ),
                      const SizedBox(width: 9),
                      DesignerChip(
                        'New',
                        tip: 'Start an empty collection',
                        onPressed: _m.newCollection,
                      ),
                      const SizedBox(width: 9),
                      DesignerChip(
                        _m.resting ? 'Making them...' : 'Make the rest for me',
                        bright: true,
                        tip:
                            'Fills the empty places with kicks that go with Main',
                        onPressed: !_m.resting
                            ? () => _m.makeRest(
                                done: () => _setMode(HearMode.drop),
                              )
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
              if (wide) ...[
                const SizedBox(width: 9),
                const Flexible(
                  child: Text(
                    'Each has its job.',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: _sub),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              for (var i = 0; i < kPlaces; i++) ...[
                if (i > 0) const SizedBox(width: 7),
                Expanded(
                  child: _Place(
                    key: ValueKey('place $i'),
                    place: i,
                    model: _m,
                    kick: _m.places[i],
                    sounds: _sounds,
                    clicked: _clicked,
                    number: wide,
                    onTap: () => _tap(i),
                    onDrop: (d) => _drop(i, d),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Tooltip(
            message: 'Eight bars, played by your collection',
            child: SizedBox(
              height: 15,
              child: CustomPaint(
                key: const ValueKey('strip'),
                painter: _StripPainter(
                  _p.dropLine,
                  {
                    for (final (i, k) in _m.places.indexed)
                      if (k != null) i,
                    ...placesOfHand(_m.places, _m.kick),
                  },
                  _p.beat,
                  _p.mode != HearMode.beat,
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// A few words beside each other, one of them on.
class DesignerSwitch extends StatelessWidget {
  final List<({String label, String? tip, bool on, VoidCallback? onPressed})>
  items;
  const DesignerSwitch({super.key, required this.items});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(
      color: const Color(0xAA0C0824),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0x26FFFFFF)),
    ),
    child: Row(
      children: [
        for (final i in items)
          Expanded(
            child: DesignerTap(
              onPressed: i.onPressed,
              radius: 8,
              tip: i.tip,
              builder: (context, over) => AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                height: 25,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: i.on
                      ? const Color(0xFF9A3DFF)
                      : Color(
                          over && i.onPressed != null ? 0x22FFFFFF : 0x00FFFFFF,
                        ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  i.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    color: i.on
                        ? Colors.white
                        : i.onPressed == null
                        ? const Color(0x66C9C1E8)
                        : _sub,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _RhythmChip extends StatelessWidget {
  final String text;
  final bool on;
  final VoidCallback onPressed;
  const _RhythmChip(this.text, {required this.on, required this.onPressed});

  @override
  Widget build(BuildContext context) => DesignerTap(
    onPressed: onPressed,
    radius: 99,
    builder: (context, over) => Container(
      height: 29,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(99),
        color: on
            ? const Color(0xFF9A3DFF)
            : Color(over ? 0x33FFFFFF : 0x14FFFFFF),
        border: Border.all(
          color: on ? const Color(0xFFC88BFF) : const Color(0x2EFFFFFF),
        ),
      ),
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        style: TextStyle(fontSize: 11.5, color: on ? Colors.white : _sub),
      ),
    ),
  );
}

/// "Hear it" and "Stop". While it plays it beats along.
class _HearButton extends StatelessWidget {
  final DesignPlayer player;
  const _HearButton(this.player);

  @override
  Widget build(BuildContext context) {
    final on = player.playing;
    return Tooltip(
      message: on ? 'Stop (Space)' : 'Hear it (Space)',
      child: Bouncy(
        lift: 1.012,
        child: DesignerTap(
          onPressed: player.toggle,
          radius: 14,
          builder: (context, over) => Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: LinearGradient(
                colors: [
                  for (final c in AppColors.goGradient)
                    over ? Color.lerp(c, Colors.white, .12)! : c,
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.goGradient.last.withValues(alpha: .3),
                  blurRadius: 22,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ValueListenableBuilder(
                  valueListenable: player.beat,
                  builder: (context, at, child) => Transform.scale(
                    scale: at == null ? 1 : 1 + .16 * math.exp(-5 * (at % 1)),
                    child: child,
                  ),
                  child: Icon3D(on ? 'stop' : 'play', size: 38),
                ),
                const SizedBox(width: 11),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      on && player.busy
                          ? 'One\nmoment...'
                          : on
                          ? 'Stop'
                          : 'Hear it',
                      style: const TextStyle(
                        fontSize: 19,
                        height: 1.15,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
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
}

/// One of the eight places.
class _Place extends StatefulWidget {
  final int place;
  final KickDesignerModel model;
  final KickDesign? kick;
  final ValueListenable<int> sounds, clicked;

  /// Whether there is room for its number.
  final bool number;
  final VoidCallback onTap;
  final ValueChanged<KickDrag> onDrop;
  const _Place({
    super.key,
    required this.place,
    required this.model,
    required this.kick,
    required this.sounds,
    required this.clicked,
    required this.number,
    required this.onTap,
    required this.onDrop,
  });

  @override
  State<_Place> createState() => _PlaceState();
}

class _PlaceState extends State<_Place> {
  // (The first click plays at once, whether or not a second one comes.)
  final _since = Stopwatch();

  void _tap() {
    if (_since.isRunning && _since.elapsedMilliseconds < 350) {
      _since.stop();
      return widget.model.openAt(widget.place);
    }
    _since
      ..reset()
      ..start();
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final kick = widget.kick;
    return DragTarget<KickDrag>(
      onWillAcceptWithDetails: (d) =>
          d.data.place != widget.place &&
          (d.data.place != null ||
              readyKick(d.data.kick.id) != null ||
              widget.model.library.kick(d.data.kick.id) != null),
      onAcceptWithDetails: (d) => widget.onDrop(d.data),
      builder: (context, coming, _) {
        final face = _face(kick, coming.isNotEmpty);
        if (kick == null) return face;
        return Draggable<KickDrag>(
          data: KickDrag(kick, place: widget.place),
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: KickGhost(kick),
          childWhenDragging: Opacity(opacity: .4, child: face),
          child: face,
        );
      },
    );
  }

  /// The name of [kick] at its place: kicks that share their first word with
  /// the main one are told apart by the rest of it.
  String _short(KickDesign kick) {
    final main = widget.model.places.first;
    final cut = kick.name.indexOf(' ') + 1;
    return widget.place > 0 &&
            main != null &&
            cut > 0 &&
            '${main.name} '.startsWith(kick.name.substring(0, cut))
        ? kick.name.substring(cut)
        : kick.name;
  }

  Widget _face(KickDesign? kick, bool coming) {
    final color = kJobColors[widget.place];
    final job = KickJob.values[widget.place];
    return DesignerTap(
      onPressed: kick == null ? () => widget.model.saveAt(widget.place) : _tap,
      radius: 12,
      tip: kick == null
          ? 'Save this kick here'
          : '${kick.name}: click to play, double-click to open',
      builder: (context, over) => ListenableBuilder(
        listenable: Listenable.merge([widget.sounds, widget.clicked]),
        builder: (context, child) {
          final lit =
              widget.sounds.value == widget.place ||
              widget.clicked.value == widget.place;
          return AnimatedContainer(
            duration: Duration(milliseconds: lit ? 30 : 220),
            height: 66,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: kick == null
                    ? [
                        for (var i = 0; i < 2; i++)
                          over || lit
                              ? const Color(0x33FFFFFF)
                              : const Color(0x770C0824),
                      ]
                    : [
                        Color.lerp(
                          const Color(0xFF1B1245),
                          color,
                          lit
                              ? .85
                              : over
                              ? .6
                              : .46,
                        )!,
                        Color.lerp(
                          const Color(0xFF160C3A),
                          color,
                          lit ? .5 : 0,
                        )!,
                      ],
              ),
              border: Border.all(
                color: coming
                    ? Colors.white
                    : kick == null
                    ? const Color(0x2CFFFFFF)
                    : color,
                width: coming ? 2 : 1,
              ),
            ),
            child: child,
          );
        },
        child: Stack(
          children: [
            Positioned(
              left: 6,
              right: 4,
              top: 2,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  job.label,
                  style: TextStyle(
                    fontSize: widget.number ? 10.5 : 10,
                    color: const Color(0xCCFFFFFF),
                  ),
                ),
              ),
            ),
            if (widget.number && !(over && kick != null))
              Positioned(
                right: 6,
                top: 2,
                child: Text(
                  '${widget.place + 1}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: Color(0xAAFFFFFF),
                  ),
                ),
              ),
            if (kick == null)
              const Center(
                child: Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    '+',
                    style: TextStyle(
                      fontSize: 22,
                      height: 1,
                      color: Color(0x66FFFFFF),
                    ),
                  ),
                ),
              )
            else ...[
              Positioned(
                left: 2,
                right: 2,
                top: 16,
                child: KickThumb(
                  kick,
                  width: double.infinity,
                  height: 30,
                  outline: widget.model.pictureOf(kick),
                  dark: false,
                  color: Color.lerp(color, Colors.white, .35),
                ),
              ),
              Positioned(
                left: 6,
                right: 4,
                bottom: 3,
                child: Text(
                  _short(kick),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              if (over)
                Positioned(
                  right: 2,
                  top: 2,
                  child: DesignerTap(
                    onPressed: () => widget.model.takeOut(widget.place),
                    radius: 99,
                    tip: 'Take it out',
                    builder: (context, on) => Container(
                      key: ValueKey('out ${widget.place}'),
                      width: 18,
                      height: 18,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: on
                            ? const Color(0xFFFF2E7E)
                            : const Color(0xAA000000),
                      ),
                      child: const Icon(
                        FluentIcons.chrome_close,
                        size: 7,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The eight bars in the colours of the jobs, the empty ones pale, with a line
/// that moves over them.
class _StripPainter extends CustomPainter {
  final List<LoopHit> line;
  final Set<int> full;
  final ValueListenable<double?> beat;
  final bool moves;
  _StripPainter(this.line, this.full, this.beat, this.moves)
    : super(repaint: moves ? beat : null);

  @override
  void paint(Canvas canvas, Size size) {
    final all = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(6),
    );
    canvas
      ..clipRRect(all)
      ..drawRRect(all, Paint()..color = const Color(0xAA0C0824));
    final beatWide = size.width / kLongLoop;
    for (final h in line) {
      final c = kJobColors[h.place];
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            h.at * beatWide,
            1,
            math.max(1.5, h.len * beatWide - 1),
            size.height - 2,
          ),
          const Radius.circular(4),
        ),
        Paint()..color = full.contains(h.place) ? c : c.withValues(alpha: .35),
      );
    }
    final at = moves ? beat.value : null;
    if (at == null) return;
    final x = at * beatWide;
    canvas
      ..drawRect(
        Rect.fromLTWH(x - 2, 0, 6, size.height),
        Paint()
          ..color = const Color(0x99FFFFFF)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      )
      ..drawRect(
        Rect.fromLTWH(x, 0, 2, size.height),
        Paint()..color = Colors.white,
      );
  }

  @override
  bool shouldRepaint(_StripPainter old) =>
      old.moves != moves ||
      old.beat != beat ||
      !listEquals(old.line, line) ||
      old.full.length != full.length ||
      !old.full.containsAll(full);
}
