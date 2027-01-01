// What the Studio and the Simple view are built of: a knob, the drum grid, a
// clip on the timeline, the level meter, the small picture of the whole song and
// a tile with a picture.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/zaag/zaag_studio.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

/// A knob of a track's effects: drag it up or down (or turn the wheel over it),
/// double-click puts it back.
class FxKnobView extends StatefulWidget {
  const FxKnobView({
    super.key,
    required this.knob,
    required this.value,
    required this.color,
    required this.onChanged,
  });
  final FxKnob knob;
  final double value;
  final Color color;

  /// [done]: it was let go.
  final void Function(double v, bool done)? onChanged;

  @override
  State<FxKnobView> createState() => _FxKnobViewState();
}

class _FxKnobViewState extends State<FxKnobView> {
  double? _drag;

  double _near(double v) {
    final k = widget.knob;
    final x = v.clamp(k.min, k.max).toDouble();
    // (It stays at 0 for a moment: easy to find again.)
    return x.abs() < .02 * (k.max - k.min) ? 0 : x;
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.knob, set = widget.onChanged;
    final v = _drag ?? widget.value;
    final turn = MouseRegion(
      cursor: SystemMouseCursors.resizeUpDown,
      child: Listener(
        onPointerSignal: (e) {
          if (e is! PointerScrollEvent || set == null) return;
          GestureBinding.instance.pointerSignalResolver.register(e, (_) {
            final by = (k.max - k.min) / 24 * (e.scrollDelta.dy < 0 ? 1 : -1);
            set(_near(widget.value + by), true);
          });
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: set == null ? null : () => set(0, true),
          onPanStart: set == null
              ? null
              : (_) => setState(() => _drag = widget.value),
          onPanUpdate: set == null
              ? null
              : (d) {
                  final by = (d.delta.dx - d.delta.dy) / 130 * (k.max - k.min);
                  final to = (_drag! + by).clamp(k.min, k.max).toDouble();
                  setState(() => _drag = to);
                  set(_near(to), false);
                },
          onPanEnd: set == null
              ? null
              : (_) {
                  final to = _near(_drag!);
                  setState(() => _drag = null);
                  set(to, true);
                },
          child: CustomPaint(
            size: const Size(44, 44),
            painter: _KnobPainter(
              (v - k.min) / (k.max - k.min),
              (0 - k.min) / (k.max - k.min),
              widget.color.withValues(alpha: set == null ? .35 : 1),
            ),
          ),
        ),
      ),
    );
    return Tooltip(
      message: '${k.label}: ${k.help}. Drag up or down; double-click: off.',
      child: SizedBox(
        width: 74,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            turn,
            Text(
              k.label,
              maxLines: 1,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
            ),
            Text(
              k.show(_near(v)),
              maxLines: 1,
              style: const TextStyle(
                fontSize: 10,
                color: AppColors.subtitleText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KnobPainter extends CustomPainter {
  const _KnobPainter(this.at, this.zero, this.color);
  final double at, zero;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const open = .8 * math.pi,
        all = 2 * math.pi - (2 * math.pi - 2 * open) - .0;
    final m = size.center(Offset.zero), r = size.shortestSide / 2 - 3;
    double angle(double u) => -math.pi / 2 - open + all * u;
    final box = Rect.fromCircle(center: m, radius: r);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 4;
    canvas.drawArc(
      box,
      angle(0),
      all,
      false,
      line..color = const Color(0x33FFFFFF),
    );
    if ((at - zero).abs() > .005) {
      canvas.drawArc(
        box,
        angle(zero),
        all * (at - zero),
        false,
        line..color = color,
      );
    }
    canvas.drawCircle(
      m,
      r - 6,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF55468F), Color(0xFF2A1F57)],
        ).createShader(box),
    );
    final to = Offset(math.cos(angle(at)), math.sin(angle(at)));
    canvas.drawLine(
      m + to * (r - 14),
      m + to * (r - 7),
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_KnobPainter o) =>
      o.at != at || o.zero != zero || o.color != color;
}

/// The colour of each drum.
Color beatColor(BeatVoice v) => HSVColor.fromAHSV(
  1,
  (200 + 360 * v.index / BeatVoice.values.length) % 360,
  .55,
  1,
).toColor();

/// The drum grid: 16 steps of a bar for every drum. A click puts a hit in or
/// takes it out; a drag does the same to every step it crosses.
class BeatGrid extends StatefulWidget {
  const BeatGrid({
    super.key,
    required this.loop,
    required this.onStep,
    required this.onHear,
    this.step,
  });

  /// Null: no beat here yet.
  final BeatLoop? loop;
  final void Function(BeatVoice v, int step)? onStep;
  final void Function(BeatVoice v) onHear;

  /// The step that plays now (-1: none of them).
  final ValueListenable<int>? step;

  @override
  State<BeatGrid> createState() => _BeatGridState();
}

class _BeatGridState extends State<BeatGrid> {
  static const _names = 84.0;
  bool? _paint;
  (int, int)? _last;

  (int, int)? _cell(Offset p, Size s) {
    final row = p.dy ~/ (s.height / BeatVoice.values.length);
    final step = p.dx ~/ (s.width / BeatLoop.steps);
    return p.dx < 0 ||
            p.dy < 0 ||
            row >= BeatVoice.values.length ||
            step >= BeatLoop.steps
        ? null
        : (row, step);
  }

  void _touch(Offset p, Size s, {bool first = false}) {
    final at = _cell(p, s);
    if (at == null || at == _last && !first || widget.onStep == null) return;
    _last = at;
    final v = BeatVoice.values[at.$1];
    final on = widget.loop?.plays(v, at.$2) ?? false;
    if (first) {
      _paint = !on;
      if (!on) widget.onHear(v);
    }
    if (on != _paint) widget.onStep!(v, at.$2);
  }

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(
        width: _names,
        child: Column(
          children: [
            for (final v in BeatVoice.values)
              Expanded(
                child: Tooltip(
                  message: 'Hear the ${v.label.toLowerCase()}',
                  child: GestureDetector(
                    key: ValueKey('zaag-drum-${v.name}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onHear(v),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          v.label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: beatColor(v),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      Expanded(
        child: LayoutBuilder(
          builder: (context, box) {
            final s = box.biggest;
            return MouseRegion(
              cursor: SystemMouseCursors.click,
              // (The press itself counts: a pan would wait for a move.)
              child: Listener(
                key: const ValueKey('zaag-beat-grid'),
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) {
                  if (e.buttons == kPrimaryButton) {
                    _touch(e.localPosition, s, first: true);
                  }
                },
                onPointerMove: (e) {
                  if (_paint != null) _touch(e.localPosition, s);
                },
                onPointerUp: (_) => _paint = _last = null,
                onPointerCancel: (_) => _paint = _last = null,
                child: GestureDetector(
                  // (So that nothing around it scrolls.)
                  onVerticalDragStart: (_) {},
                  onHorizontalDragStart: (_) {},
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: s,
                      painter: _GridPainter(
                        widget.loop,
                        widget.step,
                        widget.onStep != null,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ],
  );
}

class _GridPainter extends CustomPainter {
  _GridPainter(this.loop, this.step, this.on) : super(repaint: step);
  final BeatLoop? loop;
  final ValueListenable<int>? step;
  final bool on;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width / BeatLoop.steps,
        h = size.height / BeatVoice.values.length;
    final now = step?.value ?? -1, p = Paint();
    for (final v in BeatVoice.values) {
      for (var s = 0; s < BeatLoop.steps; s++) {
        final hit = loop?.plays(v, s) ?? false;
        final box = RRect.fromRectAndRadius(
          Rect.fromLTWH(
            s * w + (s % 4 == 0 ? 4 : 1.5),
            v.index * h + 1.5,
            w - (s % 4 == 0 ? 5.5 : 3),
            h - 3,
          ),
          const Radius.circular(5),
        );
        p.color = hit
            ? beatColor(v)
            : s ~/ 4 % 2 == 0
            ? const Color(0x2AFFFFFF)
            : const Color(0x16FFFFFF);
        canvas.drawRRect(box, p);
        if (s == now) {
          canvas.drawRRect(
            box,
            p..color = Color(hit ? 0x99FFFFFF : 0x33FFFFFF),
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_GridPainter o) => o.loop != loop || o.on != on;
}

/// What is done to a clip by hand.
enum ClipGrab { move, start, end }

/// An effect or a sound on the timeline: a click picks it, a drag moves it, its
/// ends make it longer or shorter, a right click opens its menu.
class StudioClip extends StatefulWidget {
  const StudioClip({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
    required this.picked,
    required this.stretches,
    required this.onPick,
    required this.onDrag,
    required this.onMenu,
    this.enabled = true,
    this.tip,
    this.shape,
  });
  final String label, icon;
  final Color color;
  final bool picked, stretches, enabled;
  final String? tip;

  /// Where the button went up, in px from the clip's left end.
  final void Function(double x) onPick;

  /// It was pulled by [dx] px since it was grabbed.
  final void Function(ClipGrab what, double dx, bool done) onDrag;
  final void Function(Offset at) onMenu;

  /// How strong it is along its length, 0 to 1 (drawn behind its name).
  final List<double>? shape;

  @override
  State<StudioClip> createState() => _StudioClipState();
}

class _StudioClipState extends State<StudioClip> {
  double? _from;
  double _dx = 0;
  var _what = ClipGrab.move;
  var _edge = false;

  ClipGrab _at(double x, double w) => !widget.stretches || w < 16
      ? ClipGrab.move
      : x < 7
      ? ClipGrab.start
      : x > w - 7
      ? ClipGrab.end
      : ClipGrab.move;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth, c = widget.color;
      final body = Container(
        clipBehavior: Clip.hardEdge,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.lerp(c, const Color(0xFFFFFFFF), .12)!,
              Color.lerp(c, const Color(0xFF140D33), .35)!,
            ],
          ),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: widget.picked
                ? const Color(0xFFFFFFFF)
                : c.withValues(alpha: .9),
            width: widget.picked ? 2 : 1,
          ),
        ),
        child: CustomPaint(
          painter: widget.shape == null ? null : _ShapePainter(widget.shape!),
          child: w < 30
              ? const SizedBox.expand()
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Row(
                    children: [
                      Icon3D(
                        widget.icon,
                        size: math.min(12, box.maxHeight - 3),
                      ),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.clip,
                          style: const TextStyle(
                            fontSize: 10,
                            height: 1,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFFFFFFF),
                            shadows: [Shadow(blurRadius: 3)],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      );
      if (!widget.enabled) return body;
      return MouseRegion(
        cursor: _edge
            ? SystemMouseCursors.resizeColumn
            : SystemMouseCursors.grab,
        onHover: (e) {
          final edge = _at(e.localPosition.dx, w) != ClipGrab.move;
          if (edge != _edge) setState(() => _edge = edge);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onTapUp: (d) => widget.onPick(d.localPosition.dx),
          onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition),
          onHorizontalDragStart: (d) {
            _from = d.globalPosition.dx;
            _dx = 0;
            _what = _at(d.localPosition.dx, w);
          },
          onHorizontalDragUpdate: (d) {
            _dx = d.globalPosition.dx - _from!;
            widget.onDrag(_what, _dx, false);
          },
          onHorizontalDragEnd: (_) => widget.onDrag(_what, _dx, true),
          onHorizontalDragCancel: () {
            if (_dx != 0) widget.onDrag(_what, _dx, true);
          },
          child: widget.tip == null
              ? body
              : Tooltip(message: widget.tip!, child: body),
        ),
      );
    },
  );
}

class _ShapePainter extends CustomPainter {
  const _ShapePainter(this.shape);
  final List<double> shape;

  @override
  void paint(Canvas canvas, Size size) {
    if (shape.length < 2) return;
    final p = Path()..moveTo(0, size.height);
    for (final (i, v) in shape.indexed) {
      p.lineTo(
        size.width * i / (shape.length - 1),
        size.height * (1 - v.clamp(0, 1)),
      );
    }
    p
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(p, Paint()..color = const Color(0x4DFFFFFF));
  }

  @override
  bool shouldRepaint(_ShapePainter o) => o.shape != shape;
}

/// How loud it is now, left and right: what [heard] has at [at] seconds.
class LevelMeter extends StatelessWidget {
  const LevelMeter({
    super.key,
    required this.at,
    required this.heard,
    required this.playing,
    required this.sr,
    this.vertical = false,
  });
  final ValueListenable<double> at;
  final Float32List? Function() heard;
  final bool Function() playing;
  final int sr;
  final bool vertical;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(size: Size.infinite, painter: _MeterPainter(this)),
  );
}

class _MeterPainter extends CustomPainter {
  _MeterPainter(this.m) : super(repaint: m.at);
  final LevelMeter m;

  @override
  void paint(Canvas canvas, Size size) {
    final x = m.playing() ? m.heard() : null;
    final f0 = (m.at.value * m.sr).round(), n = m.sr ~/ 20;
    for (var c = 0; c < 2; c++) {
      var peak = 0.0, sum = 0.0;
      if (x != null) {
        for (
          var i = math.max<int>(0, f0 - n);
          i < f0 && 2 * i + 1 < x.length;
          i++
        ) {
          final v = x[2 * i + c];
          peak = math.max(peak, v.abs());
          sum += v * v;
        }
      }
      double at(double v) => v <= 1e-6
          ? 0
          : ((20 * math.log(v) / math.ln10 + 48) / 48).clamp(0.0, 1.0);
      final along = m.vertical ? size.height : size.width;
      final across = (m.vertical ? size.width : size.height) / 2;
      Rect bar(double a, double b) => m.vertical
          ? Rect.fromLTRB(
              c * across + 1,
              along * (1 - b),
              (c + 1) * across - 1,
              along * (1 - a),
            )
          : Rect.fromLTRB(
              along * a,
              c * across + 1,
              along * b,
              (c + 1) * across - 1,
            );
      canvas.drawRect(bar(0, 1), Paint()..color = const Color(0x26FFFFFF));
      final all = Offset.zero & size;
      final colors = Paint()
        ..shader = LinearGradient(
          begin: m.vertical ? Alignment.bottomCenter : Alignment.centerLeft,
          end: m.vertical ? Alignment.topCenter : Alignment.centerRight,
          colors: const [
            Color(0xFF00E676),
            Color(0xFF9CE64A),
            Color(0xFFFFC34D),
            Color(0xFFFF5252),
          ],
          stops: const [0, .6, .85, 1],
        ).createShader(all);
      canvas.drawRect(bar(0, at(math.sqrt(sum / n) * 1.414)), colors);
      final p = at(peak);
      if (p > .02) canvas.drawRect(bar(p - .015, p), colors);
    }
  }

  @override
  bool shouldRepaint(_MeterPainter old) => true;
}

/// The whole song, small: where the view is in it. A click or a drag goes there.
class SongOverview extends StatelessWidget {
  const SongOverview({
    super.key,
    required this.parts,
    required this.wave,
    required this.scroll,
    required this.playhead,
    required this.duration,
    required this.zoom,
  });

  /// Start and end, 0 to 1, and the colour of each part.
  final List<(double, double, Color)> parts;

  /// How loud it is, 0 to 1.
  final List<double> wave;
  final ScrollController scroll;
  final ValueListenable<double> playhead;
  final double duration, zoom;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      void go(double x) {
        if (!scroll.hasClients) return;
        final p = scroll.position;
        scroll.jumpTo(
          ((x / box.maxWidth - .5 / zoom) * zoom * p.viewportDimension).clamp(
            0.0,
            p.maxScrollExtent,
          ),
        );
      }

      return Tooltip(
        message: zoom > 1
            ? 'The whole song: drag to another place in it'
            : 'The whole song',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => go(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => go(d.localPosition.dx),
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size(box.maxWidth, box.maxHeight),
              painter: _OverviewPainter(this),
            ),
          ),
        ),
      );
    },
  );
}

class _OverviewPainter extends CustomPainter {
  _OverviewPainter(this.o)
    : super(repaint: Listenable.merge([o.scroll, o.playhead]));
  final SongOverview o;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint();
    for (final (a, b, c) in o.parts) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(a * size.width, 0, b * size.width - 1, size.height),
          const Radius.circular(3),
        ),
        p..color = c.withValues(alpha: .45),
      );
    }
    p.color = const Color(0x88FFFFFF);
    final step = size.width / math.max(1, o.wave.length);
    for (final (i, v) in o.wave.indexed) {
      final h = v * (size.height - 3);
      canvas.drawRect(
        Rect.fromLTWH(i * step, (size.height - h) / 2, step * .7, h),
        p,
      );
    }
    final x = o.playhead.value / o.duration * size.width;
    canvas.drawRect(
      Rect.fromLTWH(x - 1, 0, 2, size.height),
      p..color = const Color(0xFFFFFFFF),
    );
    if (o.zoom <= 1 || !o.scroll.hasClients) return;
    final s = o.scroll.position;
    if (!s.hasContentDimensions) return;
    final all = s.maxScrollExtent + s.viewportDimension;
    final view = Rect.fromLTWH(
      s.pixels / all * size.width,
      0,
      math.max(8, s.viewportDimension / all * size.width),
      size.height,
    );
    canvas
      ..drawRect(
        Rect.fromLTRB(0, 0, view.left, size.height),
        p..color = const Color(0x99120B2E),
      )
      ..drawRect(Rect.fromLTRB(view.right, 0, size.width, size.height), p)
      ..drawRRect(
        RRect.fromRectAndRadius(view.deflate(1), const Radius.circular(4)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFFFFFFFF),
      );
  }

  @override
  bool shouldRepaint(_OverviewPainter old) => true;
}

/// A picture with a word: one click does it. [drag]: it can also be dragged, as
/// this.
class PictureTile extends StatelessWidget {
  const PictureTile({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.tip,
    this.on = false,
    this.big = true,
    this.drag,
  });
  final String icon, label;
  final Color color;
  final VoidCallback? onTap;
  final String? tip;
  final bool on, big;
  final Object? drag;

  @override
  Widget build(BuildContext context) {
    final name = Text(
      label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: big ? TextAlign.center : TextAlign.left,
      style: TextStyle(
        fontSize: big ? 13 : 11,
        height: 1.1,
        fontWeight: FontWeight.w800,
      ),
    );
    final tile = Bouncy(
      enabled: onTap != null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: big ? 112 : 140,
        height: big ? 98 : 32,
        padding: EdgeInsets.symmetric(horizontal: 6, vertical: big ? 6 : 2),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: on
                ? [color, Color.lerp(color, const Color(0xFF5A1FB8), .6)!]
                : [color.withValues(alpha: .24), color.withValues(alpha: .1)],
          ),
          borderRadius: BorderRadius.circular(big ? 16 : 9),
          border: Border.all(
            color: on ? const Color(0xFFFFFFFF) : color.withValues(alpha: .5),
            width: on ? 2.5 : 1,
          ),
        ),
        child: Opacity(
          opacity: onTap == null ? .4 : 1,
          child: big
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon3D(icon, size: 44),
                    const SizedBox(height: 4),
                    Flexible(child: name),
                  ],
                )
              : Row(
                  children: [
                    Icon3D(icon, size: 18),
                    const SizedBox(width: 6),
                    Expanded(child: name),
                  ],
                ),
        ),
      ),
    );
    final tap = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: MouseRegion(
        cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
        child: tile,
      ),
    );
    final it = tip == null ? tap : Tooltip(message: tip!, child: tap);
    if (drag == null || onTap == null) return it;
    return Draggable<Object>(
      data: drag,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Opacity(
        opacity: .85,
        child: DefaultTextStyle(
          style: const TextStyle(color: Color(0xFFFFFFFF)),
          child: tile,
        ),
      ),
      child: it,
    );
  }
}
