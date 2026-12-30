import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/services.dart';
import 'package:viper4windows/pages/kick_designer_shape.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_move.dart';
import 'package:viper4windows/theme/app_colors.dart';

// The gallops of the kick, one field per beat right under that beat of the
// picture: pulled through, a field is drawn in.

/// The colour of each gallop, here and on its tile. A drawn one is white.
const kGallopColors = {
  Gallop.own: Color(0xFF8F83C9),
  Gallop.still: Color(0xFF7E8CB8),
  Gallop.favourite: Color(0xFFFFAE2E),
  Gallop.light: Color(0xFF5FD4FF),
  Gallop.classic: Color(0xFFFF7AC8),
  Gallop.wave: Color(0xFF8A7BFF),
  Gallop.climb: Color(0xFFD58BFF),
  Gallop.longShout: Color(0xFFFF6B5E),
  Gallop.shortShout: Color(0xFFFF4F94),
  Gallop.thirds: Color(0xFF3FE0A5),
  Gallop.twoSteps: Color(0xFFC6E34D),
  Gallop.quick: Color(0xFFFFD84A),
  Gallop.back: Color(0xFF4FB0FF),
  Gallop.breath: Color(0xFF6FE3D8),
  Gallop.skip: Color(0xFFFF9D6E),
  Gallop.walk: Color(0xFFB6A0FF),
  Gallop.horse: Color(0xFFFFC27A),
  Gallop.longShort: Color(0xFF9BE36B),
  Gallop.shortLong: Color(0xFFE58CF0),
};
Color moveColor(BeatMove move) =>
    kGallopColors[move.gallop] ?? const Color(0xFFFFFFFF);
String moveLabel(BeatMove move) =>
    kShortGallopNames[move.gallop] ?? move.gallop?.label ?? 'Drawn';

/// Where there is no room for the whole name of a gallop.
const kShortGallopNames = {
  Gallop.longShort: 'Long, 2 short',
  Gallop.shortLong: '2 short, long',
};

// ---------------------------------------------------------------------------
// Changing beats

/// [kick] with [move] in its beat [beat]; the other beats stay what they are.
KickDesign withBeat(KickDesign kick, int beat, BeatMove move) {
  final many = math.max(
    math.max(kick.move.length, kick.beats.ceil()),
    beat + 1,
  );
  return kick.copyWith(
    move: [
      for (var i = 0; i < many; i++) i == beat ? move : kick.moveAt(i).move,
    ],
  );
}

/// The dB the metal gives way in each step of beat [beat] of [kick].
List<int> beatSteps(KickDesign kick, int beat) {
  final (:move, :at) = kick.moveAt(beat);
  return gallopSteps(move, at: at, base: kick.base, driven: kick.driven);
}

/// From here on down a step of a drawn gallop counts as a gap, dB, and the
/// most of them there are in a beat.
const kDrawnGap = 18, kDrawnGaps = 4;

/// What was drawn as it can be played: a single step that is shut between
/// open ones (or open between shut ones) is evened out, and of more than
/// [kDrawnGaps] gaps the shortest are filled.
List<int> tameSteps(List<int> drawn) {
  final a = [for (final v in drawn) v.clamp(0, kMoveGone)];
  bool shut(int i) => a[i] >= kDrawnGap;
  for (var i = 0; i < a.length; i++) {
    final before = i == 0 ? a[1] : a[i - 1];
    final after = i == a.length - 1 ? a[i - 1] : a[i + 1];
    if (shut(i) != before >= kDrawnGap && shut(i) != after >= kDrawnGap) {
      final v = (before + after) ~/ 2;
      a[i] = shut(i) ? math.min(v, kDrawnGap - 1) : math.max(v, kDrawnGap);
    }
  }
  while (true) {
    final gaps = <(int, int)>[];
    for (var i = 0; i < a.length; i++) {
      if (!shut(i) || (i > 0 && shut(i - 1))) continue;
      var j = i;
      while (j < a.length && shut(j)) {
        j++;
      }
      gaps.add((i, j));
    }
    if (gaps.length <= kDrawnGaps) return a;
    final (from, to) = gaps.reduce((x, y) => y.$2 - y.$1 < x.$2 - x.$1 ? y : x);
    a.fillRange(from, to, 6);
  }
}

// How high a step stands: the metal that is left, as in the picture above.
double _heightOf(num db) =>
    db >= kMoveGone ? 0 : math.pow(10, -db / 19).toDouble();
double _dbOf(double height) =>
    height <= .07 ? kMoveGone.toDouble() : -19 * math.log(height) / math.ln10;

// ---------------------------------------------------------------------------
// The widget

/// The lane. Its [view] is the one of the [KickShape] above it, and it is as
/// wide as that.
class KickLane extends StatelessWidget {
  static const height = 74.0;

  final KickDesign kick;
  final KickView view;

  /// Told of every kick on the way while a beat is drawn, and of the one it
  /// is let go with.
  final ValueChanged<KickDesign> onChanging, onChanged;

  /// The beat that a click on a gallop is for (null: all of them), and told
  /// when another one is clicked, or the same one again (null).
  final int? chosen;
  final ValueChanged<int?> onChosen;

  /// While the [wand] is out a click goes to [onWand] with its beat.
  final bool wand;
  final ValueChanged<int>? onWand;

  const KickLane({
    super.key,
    required this.kick,
    required this.view,
    required this.onChanging,
    required this.onChanged,
    required this.chosen,
    required this.onChosen,
    this.wand = false,
    this.onWand,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: !kick.canGallop
        ? const _Short()
        : ListenableBuilder(
            listenable: view,
            builder: (context, _) => LayoutBuilder(
              builder: (context, box) {
                final room = view.of(kick);
                double x(int beat) =>
                    KickView.x(beat.toDouble(), box.maxWidth, room);
                return Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    for (var i = 0; i < kick.beats.ceil(); i++)
                      Positioned(
                        key: ValueKey(i),
                        left: x(i),
                        top: 0,
                        bottom: 0,
                        width: math.max(0, x(i + 1) - x(i) - 4),
                        child: _Beat(i, this),
                      ),
                  ],
                );
              },
            ),
          ),
  );
}

class _Short extends StatelessWidget {
  const _Short();

  @override
  Widget build(BuildContext context) => Container(
    alignment: Alignment.center,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0x30FFFFFF)),
    ),
    child: const Text(
      "Short kicks don't gallop, they need air. "
      'Pull the length to 1 beat or more.',
      style: TextStyle(fontSize: 13, color: AppColors.subtitleText),
    ),
  );
}

class _Beat extends StatefulWidget {
  final int beat;
  final KickLane lane;
  const _Beat(this.beat, this.lane);

  @override
  State<_Beat> createState() => _BeatState();
}

class _BeatState extends State<_Beat> {
  Offset? _down;
  List<int>? _drawn;
  (int, double) _pen = (0, 0);
  DateTime _clicked = DateTime(0);
  bool _over = false;

  KickLane get _lane => widget.lane;
  KickDesign get _kick => _lane.kick;

  /// Which step [p] is on, and how many dB down.
  (int, double) _at(Offset p) {
    final size = context.size!;
    final step = (p.dx / size.width * kMoveSteps).floor();
    final height = 1 - (p.dy - _top) / (size.height - _top - 2);
    // (What is seen is the gallop at its depth, so a lane that is turned
    // down is drawn in a little deeper.)
    final db = _dbOf(height.clamp(0.0, 1.0)) / math.max(.25, _kick.depth);
    return (step.clamp(0, kMoveSteps - 1), db.clamp(0.0, kMoveGone.toDouble()));
  }

  void _draw(Offset p) {
    final to = _at(p), a = _drawn!;
    final (step, db) = _pen;
    // (A quick pull skips steps: they lie on the line between.)
    final many = math.max(1, (to.$1 - step).abs());
    for (var i = 0; i <= many; i++) {
      final s = step + (to.$1 - step) * i ~/ many;
      a[s] = (db + (to.$2 - db) * i / many).round();
    }
    _pen = to;
    _lane.onChanging(withBeat(_kick, widget.beat, BeatMove.drawn(a)));
  }

  void _onDown(PointerDownEvent e) {
    if (e.buttons != kPrimaryButton) return;
    if (_lane.wand) {
      _lane.onWand?.call(widget.beat);
      return;
    }
    _down = e.localPosition;
    _drawn = null;
  }

  void _onMove(PointerMoveEvent e) {
    final down = _down;
    if (down == null) return;
    if (_drawn == null) {
      if ((e.localPosition - down).distance < 4) return;
      _drawn = [...beatSteps(_kick, widget.beat)];
      _pen = _at(down);
    }
    _draw(e.localPosition);
  }

  void _onUp(PointerEvent e) {
    if (_down == null) return;
    _down = null;
    if (_drawn case final a?) {
      _drawn = null;
      _set(BeatMove.drawn(tameSteps(a)));
      return;
    }
    final now = DateTime.now();
    if (now.difference(_clicked) < const Duration(milliseconds: 400)) {
      _clicked = DateTime(0);
      _lane.onChosen(null);
      _set(BeatMove.own);
    } else {
      _clicked = now;
      _choose();
    }
  }

  void _set(BeatMove move) =>
      _lane.onChanged(withBeat(_kick, widget.beat, move));

  void _choose() =>
      _lane.onChosen(_lane.chosen == widget.beat ? null : widget.beat);

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        _choose();
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace:
        _set(BeatMove.own);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  static const _top = 8.0;

  @override
  Widget build(BuildContext context) {
    final i = widget.beat, move = _kick.moveAt(i).move;
    final color = moveColor(move), chosen = _lane.chosen == i;
    return DragTarget<Gallop>(
      onWillAcceptWithDetails: (_) {
        setState(() => _over = true);
        return true;
      },
      onLeave: (_) => setState(() => _over = false),
      onAcceptWithDetails: (d) {
        setState(() => _over = false);
        _set(BeatMove(d.data));
      },
      builder: (context, _, _) => Focus(
        onKeyEvent: _onKey,
        child: Builder(
          builder: (context) => MouseRegion(
            cursor: SystemMouseCursors.precise,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                Focus.of(context).requestFocus();
                _onDown(e);
              },
              onPointerMove: _onMove,
              onPointerUp: _onUp,
              onPointerCancel: _onUp,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: chosen || _over
                        ? const Color(0xFFFFFFFF)
                        : Focus.of(context).hasFocus
                        ? const Color(0xB0FFFFFF)
                        : color,
                    width: chosen || _over ? 2.5 : 1.5,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: LayoutBuilder(
                    builder: (context, box) => CustomPaint(
                      painter: _BeatPainter(
                        beatSteps(_kick, i),
                        _kick.depth,
                        _over ? Color.lerp(color, Colors.white, .5)! : color,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 3, 4, 0),
                        child: Text(
                          // (Eight beats leave no room for names.)
                          box.maxWidth > 74 ? moveLabel(move) : '${i + 1}',
                          maxLines: 1,
                          overflow: TextOverflow.clip,
                          softWrap: false,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.enabledText,
                            shadows: [Shadow(blurRadius: 4)],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BeatPainter extends CustomPainter {
  final List<int> steps;
  final double depth;
  final Color color;
  _BeatPainter(this.steps, this.depth, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Color.lerp(const Color(0xFF160C3A), color, .24)!;
    canvas.drawRect(Offset.zero & size, paint);
    final w = size.width / steps.length;
    final room = size.height - _BeatState._top - 2;
    final curve = Path()..moveTo(0, size.height);
    for (var i = 0; i < steps.length; i++) {
      final y = size.height - 2 - room * _heightOf(steps[i] * depth);
      curve
        ..lineTo(i * w, y)
        ..lineTo((i + 1) * w, y);
    }
    curve
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(curve, paint..color = color.withValues(alpha: .75));
    paint.color = const Color(0x17FFFFFF);
    for (var i = 1; i < 4; i++) {
      canvas.drawRect(
        Rect.fromLTWH(size.width * i / 4, 0, 1, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BeatPainter old) =>
      old.steps != steps || old.depth != depth || old.color != color;
}
