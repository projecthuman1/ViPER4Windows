// Small widgets of the Zaagify editor: a volume slider, the picture of a
// card, the big parts of the Simple view and the volume line over time.

import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart' show kPrimaryButton, kSecondaryButton;
import 'package:viper4windows/theme/app_colors.dart';

/// The colours of the tracks, the same everywhere in the editor.
abstract final class TrackColors {
  static const parts = Color(0xFFB871FF);
  static const vocals = Color(0xFFFF8BD0);
  static const song = Color(0xFF8FA8FF);
  static const melody = Color(0xFFFFC34D);
  static const kicks = Color(0xFF00E676);
  static const extra = Color(0xFFFF7A5C);
}

String dbText(num db) {
  final v = db.toDouble();
  final s = v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);
  return '${v > 0 ? '+' : ''}$s dB';
}

/// A volume in dB: a slider, with a step down and up at its ends.
class DbSlider extends StatefulWidget {
  const DbSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.color,
    this.onLive,
    this.onDone,
    this.words = false,
    this.steps = true,
    this.number = true,
    this.quieterKey,
    this.louderKey,
    this.vertical = false,
  });

  final double value, min, max;
  final Color color;

  /// While it is dragged, and once it is let go; no [onDone]: it is off.
  final ValueChanged<double>? onLive, onDone;

  /// "Quieter" and "Louder" at the ends instead of − and +.
  final bool words;
  final bool steps, number, vertical;
  final Key? quieterKey, louderKey;

  @override
  State<DbSlider> createState() => _DbSliderState();
}

class _DbSliderState extends State<DbSlider> {
  double? _drag;

  void _step(int d) => widget.onDone?.call(
    (widget.value + d).clamp(widget.min, widget.max).toDouble(),
  );

  /// Upright, as on a mixer: drag it, or double-click for 0 dB. (The
  /// toolkit's own slider can't be painted upright this small.)
  Widget _fader(bool on, double v) => LayoutBuilder(
    builder: (context, box) {
      final range = widget.max - widget.min, h = box.maxHeight;
      double at(double y) {
        final u = 1 - (y - 8) / math.max(1, h - 16);
        final x = (widget.min + u * range).clamp(widget.min, widget.max);
        return (x * 2).round() / 2;
      }

      void move(double y) {
        setState(() => _drag = at(y));
        widget.onLive?.call(_drag!);
      }

      void done() {
        final to = _drag;
        if (to == null) return;
        setState(() => _drag = null);
        widget.onDone!(to);
      }

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: !on ? null : (d) => widget.onDone!(at(d.localPosition.dy)),
        onVerticalDragStart: !on ? null : (d) => move(d.localPosition.dy),
        onVerticalDragUpdate: !on ? null : (d) => move(d.localPosition.dy),
        onVerticalDragEnd: !on ? null : (_) => done(),
        onVerticalDragCancel: !on ? null : done,
        child: CustomPaint(
          size: Size(box.maxWidth, h),
          painter: _FaderPainter(
            (v - widget.min) / range,
            (0 - widget.min) / range,
            widget.color.withValues(alpha: on ? 1 : .35),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final on = widget.onDone != null;
    final v = (_drag ?? widget.value).clamp(widget.min, widget.max).toDouble();
    Widget end(int d, Key? key) {
      final can = on && (d < 0 ? v > widget.min : v < widget.max);
      return widget.words
          ? HyperlinkButton(
              key: key,
              style: const ButtonStyle(
                padding: WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                ),
              ),
              onPressed: can ? () => _step(d) : null,
              child: Text(
                d < 0 ? 'Quieter' : 'Louder',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.subtitleText,
                ),
              ),
            )
          : IconButton(
              key: key,
              icon: Icon(d < 0 ? FluentIcons.remove : FluentIcons.add, size: 9),
              onPressed: can ? () => _step(d) : null,
            );
    }

    if (widget.vertical) return _fader(on, v);

    final slider = SliderTheme(
      data: SliderThemeData(
        activeColor: WidgetStatePropertyAll(
          widget.color.withValues(alpha: on ? 1 : .35),
        ),
        thumbColor: WidgetStatePropertyAll(
          widget.color.withValues(alpha: on ? 1 : .35),
        ),
        margin: EdgeInsets.zero,
      ),
      child: Slider(
        value: v,
        min: widget.min,
        max: widget.max,
        label: dbText((v * 2).round() / 2),
        onChanged: !on
            ? null
            : (x) {
                setState(() => _drag = (x * 2).round() / 2);
                widget.onLive?.call(_drag!);
              },
        onChangeEnd: !on
            ? null
            : (x) {
                final to = _drag ?? x;
                setState(() => _drag = null);
                widget.onDone!(to);
              },
      ),
    );
    return Row(
      children: [
        if (widget.steps) end(-1, widget.quieterKey),
        Expanded(child: slider),
        if (widget.steps) end(1, widget.louderKey),
        if (widget.number)
          SizedBox(
            width: 44,
            child: Text(
              dbText((v * 2).round() / 2),
              textAlign: TextAlign.right,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 11,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );
  }
}

/// A small picture: notes as blocks (x, width, height from the bottom, all
/// 0..1), or a wave ([wave]: loudness 0..1 per column).
class MiniPicture extends CustomPainter {
  final List<(double, double, double)> notes;
  final List<double> wave;
  final Color color;
  final double? head;
  const MiniPicture(
    this.color, {
    this.notes = const [],
    this.wave = const [],
    this.head,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color.withValues(alpha: .92);
    for (final (x, w, y) in notes) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            x * size.width,
            (1 - y) * (size.height - 12),
            math.max(3, w * size.width - 1),
            10,
          ),
          const Radius.circular(2),
        ),
        p,
      );
    }
    if (wave.isNotEmpty) {
      final step = size.width / wave.length, mid = size.height / 2;
      p.color = color.withValues(alpha: .75);
      for (final (i, v) in wave.indexed) {
        final h = math.max(1.0, v * mid * .92);
        canvas.drawRect(
          Rect.fromLTWH(i * step, mid - h, math.max(1, step - .8), h * 2),
          p,
        );
      }
    }
    if (head case final h? when h >= 0 && h <= 1) {
      canvas.drawRect(
        Rect.fromLTWH(h * size.width - 1, 0, 2, size.height),
        Paint()..color = const Color(0xFFFFFFFF),
      );
    }
  }

  @override
  bool shouldRepaint(MiniPicture old) => true;
}

/// A volume that changes over the song, as a line with points: a click adds
/// a point, a drag moves it, a right click takes it out.
class CurveEditor extends StatefulWidget {
  const CurveEditor({
    super.key,
    required this.points,
    required this.beats,
    required this.color,
    required this.marks,
    required this.onChanged,
    this.head,
  });

  /// (beat, dB), by beat.
  final List<(double, double)> points;
  final double beats;
  final Color color;

  /// Where the parts start (beats), with their names.
  final List<(double, String)> marks;
  final void Function(List<(double, double)> points, bool done)? onChanged;
  final double? head; // 0..1

  static const lo = -24.0, hi = 9.0;

  @override
  State<CurveEditor> createState() => _CurveEditorState();
}

class _CurveEditorState extends State<CurveEditor> {
  List<(double, double)>? _now;
  int? _held;
  Size _size = Size.zero;

  List<(double, double)> get _pts => _now ?? widget.points;

  Offset _at((double, double) p) => Offset(
    p.$1 / widget.beats * _size.width,
    (CurveEditor.hi - p.$2) / (CurveEditor.hi - CurveEditor.lo) * _size.height,
  );

  (double, double) _of(Offset o) => (
    (o.dx / math.max(1, _size.width) * widget.beats).clamp(0, widget.beats),
    ((CurveEditor.hi -
                    o.dy /
                        math.max(1, _size.height) *
                        (CurveEditor.hi - CurveEditor.lo)) *
                2)
            .round() /
        2,
  );

  int? _near(Offset o) {
    int? best;
    var d = 12.0;
    for (final (i, p) in _pts.indexed) {
      final x = (_at(p) - o).distance;
      if (x < d) {
        d = x;
        best = i;
      }
    }
    return best;
  }

  void _down(PointerDownEvent e) {
    if (widget.onChanged == null) return;
    final near = _near(e.localPosition);
    if (e.buttons == kSecondaryButton) {
      if (near == null) return;
      widget.onChanged!([
        for (final (i, p) in _pts.indexed)
          if (i != near) p,
      ], true);
      return;
    }
    if (e.buttons != kPrimaryButton) return;
    final pts = [..._pts];
    if (near == null) {
      final p = _of(e.localPosition);
      final at = pts.indexWhere((x) => x.$1 > p.$1);
      _held = at < 0 ? pts.length : at;
      pts.insert(_held!, p);
    } else {
      _held = near;
    }
    setState(() => _now = pts);
  }

  void _move(PointerMoveEvent e) {
    final i = _held, pts = _now;
    if (i == null || pts == null) return;
    var (x, y) = _of(e.localPosition);
    if (i > 0) x = math.max(x, pts[i - 1].$1 + .05);
    if (i + 1 < pts.length) x = math.min(x, pts[i + 1].$1 - .05);
    pts[i] = (x, y.clamp(CurveEditor.lo, CurveEditor.hi));
    setState(() {});
    widget.onChanged?.call([...pts], false);
  }

  void _up(PointerEvent _) {
    final pts = _now;
    _held = null;
    if (pts == null) return;
    setState(() => _now = null);
    widget.onChanged?.call(pts, true);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _size = box.biggest;
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: GestureDetector(
          onVerticalDragStart: (_) {},
          onHorizontalDragStart: (_) {},
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: CustomPaint(
              size: Size.infinite,
              painter: _CurvePainter(
                [for (final p in _pts) _at(p)],
                widget.color,
                [
                  for (final (b, s) in widget.marks)
                    (b / widget.beats * _size.width, s),
                ],
                _at((0, 0)).dy,
                widget.head,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _CurvePainter extends CustomPainter {
  final List<Offset> pts;
  final Color color;
  final List<(double, String)> marks;
  final double zero;
  final double? head;
  _CurvePainter(this.pts, this.color, this.marks, this.zero, this.head);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0x880C0824),
    );
    final line = Paint()..color = const Color(0x33FFFFFF);
    void text(String s, Offset at) => (TextPainter(
      text: TextSpan(
        text: s,
        style: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 10,
          color: AppColors.subtitleText,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout()).paint(canvas, at);
    var last = -99.0;
    for (final (x, s) in marks) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
      if (x - last > 46) {
        text(s, Offset(x + 4, 3));
        last = x;
      }
    }
    canvas.drawLine(Offset(0, zero), Offset(size.width, zero), line);
    text('0 dB: as it is', Offset(4, zero + 2));
    text('Silent', Offset(4, size.height - 14));
    final path = Path();
    if (pts.isEmpty) {
      path
        ..moveTo(0, zero)
        ..lineTo(size.width, zero);
    } else {
      path
        ..moveTo(0, pts.first.dy)
        ..lineTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      path.lineTo(size.width, pts.last.dy);
    }
    canvas.drawPath(
      Path.from(path)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close(),
      Paint()..color = color.withValues(alpha: .14),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    for (final p in pts) {
      canvas.drawCircle(p, 6, Paint()..color = const Color(0xFFFFFFFF));
      canvas.drawCircle(p, 4, Paint()..color = color);
    }
    if (head case final h?) {
      final x = h * size.width;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()..color = const Color(0xFFFFFFFF),
      );
    }
  }

  @override
  bool shouldRepaint(_CurvePainter old) => true;
}

/// The rail, the 0 dB line and the handle of an upright volume.
class _FaderPainter extends CustomPainter {
  final double at, zero;
  final Color color;
  const _FaderPainter(this.at, this.zero, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2, h = size.height - 16;
    if (h <= 0) return;
    double y(double u) => 8 + (1 - u) * h;
    RRect bar(double top, double bottom) => RRect.fromRectAndRadius(
      Rect.fromLTRB(x - 3, top, x + 3, bottom),
      const Radius.circular(3),
    );
    canvas.drawRRect(bar(y(1), y(0)), Paint()..color = const Color(0x44FFFFFF));
    canvas.drawRRect(bar(y(at), y(0)), Paint()..color = color);
    canvas.drawRect(
      Rect.fromLTRB(x - 14, y(zero) - .5, x + 14, y(zero) + .5),
      Paint()..color = const Color(0x88FFFFFF),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x, y(at)), width: 26, height: 12),
        const Radius.circular(4),
      ),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.drawRect(
      Rect.fromCenter(center: Offset(x, y(at)), width: 18, height: 2),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_FaderPainter old) =>
      old.at != at || old.zero != zero || old.color != color;
}
