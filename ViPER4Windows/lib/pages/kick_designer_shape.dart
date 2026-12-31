import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import 'package:viper4windows/pages/kick_designer_outline.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_move.dart';
import 'package:viper4windows/services/zaag/zaag_move_fit.dart';
import 'package:viper4windows/theme/app_colors.dart';

export 'package:viper4windows/pages/kick_designer_outline.dart';

// The big picture of the kick with its six balls. Nothing here makes a sound
// or keeps anything: the page gives it a kick and is told what is pulled.

/// The colour of the metal of each style's kicks; the ones that are not here
/// have [kOtherKickColor].
const kKickColors = {
  'KRACH': Color(0xFFFF8A1F),
  'Terror': Color(0xFFFF3D5E),
  'Uptempo': Color(0xFFFF3D9A),
  'Hardstyle': Color(0xFF2E8BFF),
  'Frenchcore': Color(0xFFFFC531),
  'Industrial': Color(0xFF14C8E8),
  'Mix up': Color(0xFF12C98A),
};
const kOtherKickColor = Color(0xFFA064FF);
Color kickColor(KickBase base) => kKickColors[base.style] ?? kOtherKickColor;

/// The length a kick goes back to when its ball is double-clicked.
const kUsualBeats = 4.0;

// ---------------------------------------------------------------------------
// Where things are

/// Where the beats are, for the picture and the gallop lane under it: both
/// get the same one. While the length is pulled the beats stay where they
/// are ([hold]), or the ball would run away from the mouse.
class KickView extends ChangeNotifier {
  static const left = 46.0, right = 26.0;

  double? _held;

  /// How many beats there is room for with [kick] in the picture.
  double of(KickDesign kick) => _held ?? roomFor(kick.beats);

  // (A kick shorter than a beat fills half of the picture.)
  static double roomFor(double beats) => beats < 1
      ? 2 * beats
      : beats <= 1
      ? 2
      : beats <= 2
      ? 3
      : beats <= 4
      ? 5
      : 9;

  /// Keeps the room at [beats] beats; null: as the kick needs it.
  void hold(double? beats) {
    if (beats == _held) return;
    _held = beats;
    notifyListeners();
  }

  /// Where [beat] is in a picture [width] wide with room for [room] beats.
  static double x(double beat, double width, double room) =>
      left + beat / room * (width - left - right);
}

double _norm((double, double, double) range, double v) =>
    (v - range.$1) / (range.$2 - range.$1);
double _back((double, double, double) range, double n) =>
    range.$1 + (range.$2 - range.$1) * n.clamp(0.0, 1.0);

/// The heights of a picture of [size]: where low and metal meet, how high the
/// metal can be, and how deep the low of [kick] hangs.
/// (In a low picture both are a little less, or the low hangs into the words
/// under it.)
double _line(Size size) => size.height * (.56 + .1 * _roomy(size));
double _metalRoom(Size size) => size.height * (.42 + .08 * _roomy(size));

/// The height [v] of a bar on the [line], more and more held back where it
/// would grow into the name of the kick above the picture.
double _under(double v, double line) {
  const names = 44.0, soft = .72;
  final most = math.max(40.0, line - names), x = v / most;
  if (x <= soft) return v;
  return most * (soft + (1 - soft) * (1 - math.exp((soft - x) / (1 - soft))));
}

double _roomy(Size size) => ((size.height - 250) / 110).clamp(0.0, 1.0);
double _lowRoom(Size size, KickDesign kick) =>
    size.height *
    (.18 + .07 * (kick.lowDb < 0 ? kick.lowDb / 2 : kick.lowDb / 4));

/// Where the ball of [part] is in a picture of [size] with room for [room]
/// beats.
Offset ballAt(KickPart part, KickDesign kick, Size size, double room) {
  final line = _line(size), low = _lowRoom(size, kick);
  final metal = _metalRoom(size);
  final end = KickView.x(kick.beats, size.width, room);
  final mid = math.max(KickView.left + 150, (KickView.left + end) / 2);
  return switch (part) {
    KickPart.hit => Offset(
      KickView.left -
          2 +
          64 * _norm(KickRange.hitMs, kick.hitMs ?? KickRange.hitMs.$3),
      line - size.height * (.18 + .11 * kick.hitDb / 6),
    ),
    KickPart.fall => Offset(
      KickView.left + 52 + 92 * _norm(KickRange.fallMs, kick.fallMs),
      line + low * (.86 - .62 * _norm(KickRange.fall, kick.fall)),
    ),
    KickPart.low => Offset(mid + 70, line + low * .72),
    KickPart.metal => Offset(
      mid - 20 + 60 * kick.bright,
      line - metal * (.66 + .17 * kick.metalDb / 6),
    ),
    // (On a short one it keeps clear of the ball of the length.)
    KickPart.dirt => Offset(
      math.min(mid + 124, math.max(mid + 58, end - 62)),
      line - metal * (.16 + .62 * kick.dirt),
    ),
    KickPart.length => Offset(math.max(end, KickView.left + 30), line - 6),
  };
}

double _tidy(double v, double step) {
  final r = (v / step).roundToDouble() * step;
  return r.abs() < step * 1.5 ? 0 : r; // (It rests where it changes nothing.)
}

/// [kick] with the ball of [part] pulled by [by] from where it is: the ball
/// stays under the mouse. A ball with two ways keeps the one it is hardly
/// pulled in.
KickDesign pullBall(
  KickPart part,
  KickDesign kick,
  Offset by,
  Size size,
  double room,
) {
  double off(double d) => d.abs() <= 8 ? 0 : d - 8 * d.sign;
  final two =
      part == KickPart.hit || part == KickPart.fall || part == KickPart.metal;
  final d = two ? Offset(off(by.dx), off(by.dy)) : by;
  if (d == Offset.zero) return kick;
  final to = ballAt(part, kick, size, room) + d;
  final line = _line(size), low = _lowRoom(size, kick);
  final metal = _metalRoom(size);
  switch (part) {
    case KickPart.hit:
      return kick.copyWith(
        hitDb: d.dy == 0
            ? null
            : _tidy(((line - to.dy) / size.height - .18) / .11 * 6, .1),
        hitMs: d.dx == 0
            ? kick.hitMs
            : _back(
                KickRange.hitMs,
                (to.dx - KickView.left + 2) / 64,
              ).roundToDouble(),
      );
    case KickPart.fall:
      return kick.copyWith(
        fall: d.dy == 0
            ? null
            : _tidy(
                _back(KickRange.fall, (.86 - (to.dy - line) / low) / .62),
                .1,
              ),
        fallMs: d.dx == 0
            ? null
            : _back(
                KickRange.fallMs,
                (to.dx - KickView.left - 52) / 92,
              ).roundToDouble(),
      );
    case KickPart.low:
      final n = ((to.dy - line) / .72 / size.height - .18) / .07;
      return kick.copyWith(lowDb: _tidy(n < 0 ? n * 2 : n * 4, .1));
    case KickPart.metal:
      return kick.copyWith(
        metalDb: d.dy == 0
            ? null
            : _tidy(((line - to.dy) / metal - .66) / .17 * 6, .1),
        bright: d.dx == 0
            ? null
            : _tidy((kick.bright + d.dx / 60).clamp(-1, 1), .02),
      );
    case KickPart.dirt:
      return kick.copyWith(
        dirt: _tidy(((line - to.dy) / metal - .16) / .62, .02),
      );
    case KickPart.length:
      final w = size.width - KickView.left - KickView.right;
      return kick.copyWith(
        beats: KickDesign.nearestBeats((to.dx - KickView.left) / w * room),
      );
  }
}

/// [kick] with the ball of [part] moved a step by the keys: [right] and
/// [down] are -1, 0 or 1.
KickDesign nudgeBall(KickPart part, KickDesign kick, int right, int down) {
  double by((double, double, double) range, double v, int steps) =>
      _tidy(_back(range, _norm(range, v) + steps / 24), .01);
  switch (part) {
    case KickPart.hit:
      return kick.copyWith(
        hitDb: by(KickRange.hitDb, kick.hitDb, -down),
        hitMs: right == 0
            ? kick.hitMs
            : by(KickRange.hitMs, kick.hitMs ?? KickRange.hitMs.$3, right),
      );
    case KickPart.fall:
      return kick.copyWith(
        fall: by(KickRange.fall, kick.fall, -down),
        fallMs: by(KickRange.fallMs, kick.fallMs, right),
      );
    case KickPart.low:
      return kick.copyWith(lowDb: by(KickRange.lowDb, kick.lowDb, down));
    case KickPart.metal:
      return kick.copyWith(
        metalDb: by(KickRange.metalDb, kick.metalDb, -down),
        bright: by(KickRange.bright, kick.bright, right),
      );
    case KickPart.dirt:
      return kick.copyWith(dirt: by(KickRange.dirt, kick.dirt, -down));
    case KickPart.length:
      final i = kKickBeats.indexOf(kick.beats) + (right != 0 ? right : -down);
      return kick.copyWith(beats: kKickBeats[i.clamp(0, 7)]);
  }
}

/// [kick] with [part] as its base has it.
KickDesign putBack(KickPart part, KickDesign kick) => switch (part) {
  KickPart.hit => kick.copyWith(hitDb: 0, hitMs: null),
  KickPart.fall => kick.copyWith(fall: 0, fallMs: KickRange.fallMs.$3),
  KickPart.low => kick.copyWith(lowDb: 0),
  KickPart.metal => kick.copyWith(metalDb: 0, bright: 0),
  KickPart.dirt => kick.copyWith(dirt: 0),
  KickPart.length => kick.copyWith(beats: kUsualBeats),
};

// ---------------------------------------------------------------------------
// What the kick looks like

/// How much of the metal the gallops of [kick] leave at [beat], 0 to 1.
double _left(KickDesign kick, double beat) {
  // (The hit itself always stays.)
  if (!kick.canGallop || beat < .11) return 1;
  final n = beat.floor(), m = kick.moveAt(n);
  final steps = gallopSteps(
    m.move,
    at: m.at,
    base: kick.base,
    driven: kick.driven,
  );
  final i = ((beat - n) * kMoveSteps).floor().clamp(0, kMoveSteps - 1);
  return math.pow(10, -steps[i] * kick.depth / 26).toDouble();
}

/// The metal of [kick] in [n] bars, 0 to about 1.2.
List<double> kickBars(KickDesign kick, int n, {KickOutline? outline}) {
  final real =
      outline != null &&
          outline.kick.base == kick.base &&
          outline.kick.beats == kick.beats
      ? outline
      : null;
  // (The hit is far louder than what follows: seen as loud as it is, the rest
  // would lie flat on the ground.)
  final usual = real == null
      ? 1.0
      : ([...real.metal]..sort())[(real.metal.length * .85).floor()];
  // (Every base its own look, always the same one.)
  var seed = 7;
  for (final c in '${kick.base}'.codeUnits) {
    seed = (seed * 31 + c) % 9973;
  }
  final s = seed / 97;
  return [
    for (var i = 0; i < n; i++)
      () {
        final beat = i / n * kick.beats;
        final left = _left(kick, beat);
        final double level;
        if (real != null) {
          level =
              math.pow(
                KickOutline.level(real.metal, beat) / math.max(.05, usual),
                .7,
              ) *
              (left / math.max(.05, _left(real.kick, beat))).clamp(.05, 8);
        } else {
          final wave =
              .74 + .26 * math.sin(i * 2.399 + s) * math.cos(i * 1.13 + s / 4);
          final rough =
              1 - kick.dirt * .5 * math.sin(i * 12.9898 + s / 6).abs();
          final short = kick.canGallop ? 1.0 : math.pow(1 - i / n, .6);
          level = wave * rough * left * short;
        }
        return (.62 + .3 * math.max(-1.7, kick.metalDb / 6)) *
            level.clamp(0.0, 1.15);
      }(),
  ];
}

// ---------------------------------------------------------------------------
// The widget

/// What is written on each ball and said about it.
const _balls = {
  KickPart.hit: ('Hit', Color(0xFFFFC34D), 'Up: harder. Right: longer.'),
  KickPart.fall: (
    'Fall',
    Color(0xFFFF7A5E),
    'Up: falls from higher. Right: falls slower.',
  ),
  KickPart.low: ('Low', Color(0xFFFF2E7E), 'Down: more low.'),
  KickPart.metal: (
    'Metal',
    Color(0xFFA064FF),
    'Up: more metal. Right: brighter.',
  ),
  KickPart.dirt: ('Dirt', Color(0xFF14C8E8), 'Up: dirtier.'),
  KickPart.length: ('Length', Color(0xFF12C98A), 'Pull it longer or shorter.'),
};

/// Why a ball is grey, and what to pull in its place.
const _deadTip = 'You would not hear it on this kick. Try another ball.';
const _deadTips = {
  KickPart.hit: 'This kick has all the hit it can take. Try Metal.',
  KickPart.fall: 'You would not hear a fall on this kick. Try Low.',
  KickPart.metal: 'This kick has no metal to pull at. Try Dirt.',
  KickPart.dirt: 'This kick is as dirty as it gets. Try Metal.',
};

/// What keeps [part] as it is, among what can be told to stay.
KickStay stayOf(KickPart part) => switch (part) {
  KickPart.hit => KickStay.hit,
  KickPart.fall || KickPart.low => KickStay.low,
  KickPart.metal || KickPart.dirt => KickStay.metal,
  KickPart.length => KickStay.length,
};

/// "4 beats", "half a beat".
String beatsText(double beats) => switch (beats) {
  .25 => 'a quarter beat',
  .5 => 'half a beat',
  1 => '1 beat',
  _ => '${beats.round()} beats',
};

class KickShape extends StatefulWidget {
  final KickDesign kick;
  final KickView view;

  /// Told of every kick on the way while something is pulled (show it, let it
  /// be heard), and of the one it is let go with (keep it as a step).
  final ValueChanged<KickDesign> onChanging, onChanged;

  /// A click on the kick itself.
  final VoidCallback? onPlay;

  /// While the [wand] is out a click changes nothing here: [onWand] is told
  /// the part that was touched.
  final bool wand;
  final ValueChanged<KickPart>? onWand;

  /// What magic leaves alone: its balls carry a small lock.
  final Set<KickStay> stays;

  /// The kick's measured sound; null: not there yet.
  final KickOutline? outline;

  /// The beat that is heard right now; null: nothing plays.
  final ValueListenable<double?>? playing;

  const KickShape({
    super.key,
    required this.kick,
    required this.view,
    required this.onChanging,
    required this.onChanged,
    this.onPlay,
    this.wand = false,
    this.onWand,
    this.stays = const {},
    this.outline,
    this.playing,
  });

  @override
  State<KickShape> createState() => KickShapeState();
}

class KickShapeState extends State<KickShape>
    with SingleTickerProviderStateMixin {
  /// The ball that was touched last: the keys move it.
  KickPart part = KickPart.metal;
  KickPart? _over;

  // What is being pulled: from which kick, what it is by now (told, but
  // perhaps not shown yet), and where the mouse went down.
  KickPart? _pull;
  late KickDesign _start, _now;
  late Offset _down;
  bool _moved = false;
  DateTime _clicked = DateTime(0);
  KickPart? _clickedPart;

  // Sparks and the glow after a hit. (It moves only then, and rests.)
  late final Ticker _ticker = createTicker(_tick);
  final _time = ValueNotifier(0.0);
  final _sparks = <_Spark>[];
  double _glow = 0;
  Duration _last = Duration.zero;
  final _luck = math.Random();
  Size _size = Size.zero;

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  void _tick(Duration now) {
    final dt = math.min(.05, (now - _last).inMicroseconds / 1e6);
    _last = now;
    _glow *= math.exp(-6.3 * dt);
    for (final s in _sparks) {
      s.life -= 1.32 * dt;
      s.at += s.way * (60 * dt);
      s.way += Offset(0, 5.4 * dt);
    }
    _sparks.removeWhere((s) => s.life <= 0);
    if (_sparks.isEmpty && _glow < .01) {
      _glow = 0;
      _ticker.stop();
    }
    _time.value += dt;
  }

  /// Sparks at [at] (null: in the middle), for when something new arrives.
  void burst([Offset? at, int many = 34]) {
    if (!mounted || MediaQuery.disableAnimationsOf(context)) return;
    final from = at ?? _size.center(Offset.zero);
    for (var i = 0; i < many; i++) {
      final a = _luck.nextDouble() * 2 * math.pi;
      final v = 1 + _luck.nextDouble() * 5;
      _sparks.add(
        _Spark(
          from,
          Offset(math.cos(a) * v, math.sin(a) * v - 1.5),
          2 + _luck.nextDouble() * 5,
          _sparkColors[_luck.nextInt(_sparkColors.length)],
        ),
      );
    }
    _glow = 1;
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  static const _sparkColors = [
    Color(0xFFFFD95E),
    Color(0xFFFF8BE0),
    Color(0xFF7FD8FF),
    Color(0xFFFFFFFF),
    Color(0xFFFF8A1F),
  ];

  bool _dead(KickPart p) =>
      kickFitOf(widget.kick.base, driven: widget.kick.driven).dead.contains(p);

  /// Moves the ball that was touched last a step, as the arrow keys do.
  void nudge(int right, int down) {
    if (_dead(part)) return;
    final k = nudgeBall(part, widget.kick, right, down);
    if (k.sound != widget.kick.sound) widget.onChanged(k);
  }

  // ---- the mouse on a ball

  void _onDown(KickPart p, PointerDownEvent e) {
    if (e.buttons != kPrimaryButton || _pull != null) return;
    if (widget.wand) {
      widget.onWand?.call(p);
      return;
    }
    setState(() {
      part = p;
      _pull = p;
      _start = _now = widget.kick;
      _down = e.position;
      _moved = false;
    });
  }

  void _onMove(PointerMoveEvent e) {
    final p = _pull;
    if (p == null) return;
    // (Seen from here, not from the screen: the page may be drawn smaller.)
    final box = context.findRenderObject()! as RenderBox;
    final by = box.globalToLocal(e.position) - box.globalToLocal(_down);
    if (!_moved && by.distance <= 3) return;
    _moved = true;
    if (_dead(p)) return;
    var room = widget.view.of(_start);
    if (p == KickPart.length) {
      // Near the right edge there is room for more beats.
      if (_start.beats < 1) room = KickView.roomFor(1);
      final x = ballAt(p, _start, _size, room).dx;
      if (x + by.dx > _size.width - KickView.right - 12) {
        room = KickView.roomFor(kKickBeats.last);
      }
      widget.view.hold(room);
    }
    // (With another room the ball is somewhere else than it was: the length
    // goes by where the mouse is, or for a very short kick, which was drawn
    // larger, by how far it was pulled.)
    final to = _start.beats < 1
        ? KickView.x(_start.beats, _size.width, KickView.roomFor(1)) + by.dx
        : box.globalToLocal(e.position).dx;
    final k = p == KickPart.length
        ? _start.copyWith(
            beats: KickDesign.nearestBeats(
              (to - KickView.left) /
                  (_size.width - KickView.left - KickView.right) *
                  room,
            ),
          )
        : pullBall(p, _start, by, _size, room);
    if (k.sound == _now.sound) return;
    _now = k;
    widget.onChanging(k);
  }

  void _onUp(PointerEvent e) {
    final p = _pull;
    if (p == null) return;
    setState(() => _pull = null);
    widget.view.hold(null);
    if (_moved) {
      if (_now.sound != _start.sound) widget.onChanged(_now);
      return;
    }
    final now = DateTime.now();
    final twice =
        _clickedPart == p &&
        now.difference(_clicked) < const Duration(milliseconds: 400);
    _clicked = twice ? DateTime(0) : now;
    _clickedPart = p;
    if (!twice || _dead(p)) return;
    final k = putBack(p, widget.kick);
    if (k.sound != widget.kick.sound) widget.onChanged(k);
  }

  // ---- the keys on a ball

  static final _arrows = {
    LogicalKeyboardKey.arrowUp: (0, -1),
    LogicalKeyboardKey.arrowDown: (0, 1),
    LogicalKeyboardKey.arrowLeft: (-1, 0),
    LogicalKeyboardKey.arrowRight: (1, 0),
  };

  KeyEventResult _onKey(KickPart p, KeyEvent e) {
    final a = _arrows[e.logicalKey];
    if (a == null) return KeyEventResult.ignored;
    if (e is! KeyUpEvent) {
      if (part != p) setState(() => part = p);
      nudge(a.$1, a.$2);
    }
    return KeyEventResult.handled;
  }

  // ---- the picture

  String get _tip {
    if (widget.wand) return 'Touch any part, or a beat below.';
    final p = _over ?? part;
    final (name, _, help) = _balls[p]!;
    if (_dead(p)) return '$name. ${_deadTips[p] ?? _deadTip}';
    return p == KickPart.length
        ? '$name. $help Now ${beatsText(widget.kick.beats)}.'
        : '$name. $help Double-click to put it back.';
  }

  void _onPicture(TapDownDetails d) {
    if (widget.wand) {
      final low = d.localPosition.dy > _line(_size);
      widget.onWand?.call(low ? KickPart.low : KickPart.metal);
      return;
    }
    burst(d.localPosition, 16);
    widget.onPlay?.call();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _size = box.biggest;
      return ListenableBuilder(
        listenable: widget.view,
        builder: (context, _) {
          final room = widget.view.of(widget.kick);
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned.fill(
                child: MouseRegion(
                  cursor: widget.wand
                      ? SystemMouseCursors.precise
                      : SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: _onPicture,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _KickPainter(
                          widget.kick,
                          room,
                          widget.outline,
                          widget.playing,
                          this,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                bottom: 9,
                child: IgnorePointer(
                  child: Text(
                    _tip,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.subtitleText,
                    ),
                  ),
                ),
              ),
              for (final p in KickPart.values) _ball(p, room),
            ],
          );
        },
      );
    },
  );

  Widget _ball(KickPart p, double room) {
    final at = ballAt(p, widget.kick, _size, room), dead = _dead(p);
    final (name, color, _) = _balls[p]!;
    return Positioned(
      key: ValueKey(p),
      left: at.dx - 34,
      top: at.dy - 24,
      width: 68,
      child: Focus(
        onFocusChange: (on) {
          if (on) setState(() => part = p);
        },
        onKeyEvent: (_, e) => _onKey(p, e),
        child: Builder(
          builder: (context) => MouseRegion(
            cursor: widget.wand
                ? SystemMouseCursors.precise
                : dead
                ? SystemMouseCursors.basic
                : _pull == p
                ? SystemMouseCursors.grabbing
                : SystemMouseCursors.grab,
            onEnter: (_) => setState(() => _over = p),
            onExit: (_) => setState(() {
              if (_over == p) _over = null;
            }),
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                Focus.of(context).requestFocus();
                _onDown(p, e);
              },
              onPointerMove: _onMove,
              onPointerUp: _onUp,
              onPointerCancel: _onUp,
              child: _Wiggle(
                on: widget.wand && !dead,
                late: p.index,
                child: _Ball(
                  name: name,
                  // (Not into the words at the bottom.)
                  nameAbove: at.dy + 44 > _size.height - 24,
                  color: dead ? const Color(0xFF6D6296) : color,
                  big: _pull == p || (_over == p && !dead),
                  chosen: Focus.of(context).hasFocus,
                  glows: !dead,
                  stays: widget.stays.contains(stayOf(p)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lets its child wiggle while the wand is out: it can be touched.
class _Wiggle extends StatefulWidget {
  final bool on;

  /// (They do not all go the same way at once.)
  final int late;
  final Widget child;
  const _Wiggle({required this.on, required this.late, required this.child});

  @override
  State<_Wiggle> createState() => _WiggleState();
}

class _WiggleState extends State<_Wiggle> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Wiggle old) {
    super.didUpdateWidget(old);
    if (old.on != widget.on) _sync();
  }

  void _sync() {
    if (widget.on && !MediaQuery.disableAnimationsOf(context)) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.reset();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    child: widget.child,
    builder: (context, child) {
      if (!_c.isAnimating) return child!;
      final a = math.sin((_c.value + widget.late / 6) * 2 * math.pi);
      return Transform.rotate(
        angle: .1 * a,
        child: Transform.scale(scale: 1.1 + .08 * a, child: child),
      );
    },
  );
}

class _Ball extends StatelessWidget {
  final String name;
  final Color color;
  final bool nameAbove, big, chosen, glows, stays;
  const _Ball({
    required this.name,
    required this.color,
    required this.nameAbove,
    required this.big,
    required this.chosen,
    required this.glows,
    required this.stays,
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SizedBox(
        height: 48,
        child: Center(
          child: AnimatedScale(
            scale: big ? 1.17 : 1,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 150),
            child: Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color,
                border: Border.all(color: const Color(0xFFFFFFFF), width: 3),
                boxShadow: [
                  if (glows) ...[
                    BoxShadow(color: color, blurRadius: 24),
                    BoxShadow(
                      color: color.withValues(alpha: .3),
                      spreadRadius: 6,
                    ),
                  ],
                  if (chosen)
                    const BoxShadow(color: Color(0x99FFFFFF), spreadRadius: 4),
                ],
              ),
              child: stays
                  ? const Icon(
                      FluentIcons.lock_solid,
                      size: 13,
                      color: Color(0xFFFFFFFF),
                    )
                  : null,
            ),
          ),
        ),
      ),
      Transform.translate(
        offset: Offset(0, nameAbove ? -62 : 0),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          decoration: BoxDecoration(
            color: const Color(0xCC0C0824),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(
            name,
            maxLines: 1,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.enabledText,
            ),
          ),
        ),
      ),
    ],
  );
}

class _Spark {
  Offset at, way;
  final double size;
  final Color color;
  double life = 1;
  _Spark(this.at, this.way, this.size, this.color);
}

class _KickPainter extends CustomPainter {
  final KickDesign kick;
  final double room;
  final KickOutline? outline;
  final ValueListenable<double?>? playing;
  final KickShapeState at;
  _KickPainter(this.kick, this.room, this.outline, this.playing, this.at)
    : super(repaint: Listenable.merge([at._time, playing]));

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 120 || size.height < 120) return;
    final h = size.height, x0 = KickView.left, t = at._time.value;
    final color = kickColor(kick.base), glow = at._glow;
    final line = _line(size), low = _lowRoom(size, kick);
    final long = KickView.x(kick.beats, size.width, room) - x0;
    final now = playing?.value;
    final paint = Paint();

    // The beats.
    for (var b = 0; b <= room; b++) {
      if (b > 0 && kick.beats < 1 && room <= 1) break;
      final x = KickView.x(b.toDouble(), size.width, room);
      paint.color = const Color(0x16FFFFFF);
      canvas.drawRect(Rect.fromLTWH(x, 58, 1, h - 86), paint);
      if (b == room) break;
      final text = TextPainter(
        text: TextSpan(
          text: '${b + 1}',
          style: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 11,
            color: AppColors.disabledText,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, Offset(x + 5, h - 42));
      text.dispose();
    }

    // The low: a warm band that hangs from the line.
    final real =
        outline != null &&
            outline!.kick.base == kick.base &&
            outline!.kick.beats == kick.beats
        ? outline
        : null;
    final band = Path()..moveTo(x0, line + 5);
    for (var x = 0.0; ; x = math.min(long, x + 3)) {
      final beat = x / long * kick.beats;
      final fall = math.min(
        1.0,
        .45 + x / (20 + 70 * _norm(KickRange.fallMs, kick.fallMs)),
      );
      final end = math.min(1.0, (long - x) / 12);
      final level = real == null
          ? 1.0
          : .3 + .7 * KickOutline.level(real.low, beat);
      final wave = math.sin(beat * 32.6 + t * 2.5) * 2.6;
      band.lineTo(
        x0 + x,
        line + 5 + math.max(2, low * fall * level + wave) * end,
      );
      if (x >= long) break;
    }
    band
      ..lineTo(x0 + long, line + 5)
      ..close();
    canvas.drawPath(
      band,
      Paint()
        ..color = const Color(0xFFFF5A3D).withValues(alpha: .55 + .4 * glow)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 13 + 18 * glow),
    );
    canvas.drawPath(
      band,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFD27A), Color(0xFFFF6A3D), Color(0xFFFF2E7E)],
          stops: [0, .45, 1],
        ).createShader(Rect.fromLTWH(x0, line, long, low)),
    );

    // How it falls to its note.
    final fw = 26 + 92 * _norm(KickRange.fallMs, kick.fallMs);
    final from = low * .62 * _norm(KickRange.fall, kick.fall);
    for (var i = 0; i <= 20; i++) {
      final u = i / 20;
      canvas.drawCircle(
        Offset(x0 + u * fw, line + low * .86 - from * math.exp(-u * 4)),
        1.25,
        paint..color = const Color(0xFFFFFFFF),
      );
    }

    // The metal: bars that stand on the line.
    final n = (long / 5.4).round().clamp(8, 160), bw = long / n;
    final heights = kickBars(kick, n, outline: outline);
    final bars = Path();
    final ticks = kick.ticks ?? 0;
    for (var i = 0; i < n; i++) {
      final beat = i / n * kick.beats, x = beat % 1;
      final w = bw * (1 - ticks * (x > .76 || x < .2 ? .22 : .55));
      final near = now != null && (beat - now).abs() < .09 ? 1.14 : 1.0;
      final shimmer = 1 + math.sin(t * 2 + i * .5) * .018;
      final sharp = 1 + kick.bright * .12 * (i.isOdd ? 1 : -1);
      final v = math.max(
        1.5,
        _under(heights[i] * _metalRoom(size) * near * shimmer * sharp, line),
      );
      bars.addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x0 + i * bw + (bw - w) / 2, line - v, w, v),
          Radius.circular(math.min(3, w / 2)),
        ),
      );
    }
    canvas.drawPath(
      bars,
      Paint()
        ..color = color.withValues(alpha: .5 + .4 * glow)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 + 12 * glow),
    );
    canvas.drawPath(
      bars,
      Paint()
        ..shader =
            LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.lerp(
                  const Color(0xFFB9A2FF),
                  const Color(0xFFE9FBFF),
                  (kick.bright + 1) / 2,
                )!,
                color,
                const Color(0xFF8A3DFF),
              ],
              stops: const [0, .35, 1],
            ).createShader(
              Rect.fromLTWH(
                x0,
                line - _metalRoom(size),
                long,
                _metalRoom(size),
              ),
            ),
    );

    // The hit: a star, as big as it is hard and as wide as it is long.
    final ms = _norm(KickRange.hitMs, kick.hitMs ?? KickRange.hitMs.$3);
    final r = 17 + 9 * kick.hitDb / 6 + 9 * glow + 8 * ms;
    final star = Path();
    for (var i = 0; i < 20; i++) {
      final a = i * math.pi / 10 + t * .25, q = i.isOdd ? r * .5 : r * 1.45;
      final p = Offset(x0 + math.cos(a) * q, line - 6 + math.sin(a) * q);
      i == 0 ? star.moveTo(p.dx, p.dy) : star.lineTo(p.dx, p.dy);
    }
    star.close();
    canvas.drawPath(
      star,
      Paint()
        ..color = const Color(0xFFFFD34D)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 15),
    );
    canvas.drawPath(star, paint..color = const Color(0xFFFFF3C4));

    if (now != null) {
      final x = KickView.x(
        now.clamp(0.0, kick.beats).toDouble(),
        size.width,
        room,
      );
      canvas.drawRect(
        Rect.fromLTWH(x, 66, 2, h - 104),
        paint..color = const Color(0xD0FFFFFF),
      );
    }
    for (final s in at._sparks) {
      final life = s.life.clamp(0.0, 1.0);
      canvas.drawCircle(
        s.at,
        s.size * life,
        paint..color = s.color.withValues(alpha: life),
      );
    }
  }

  @override
  bool shouldRepaint(_KickPainter old) =>
      old.kick != kick ||
      old.room != room ||
      old.outline != outline ||
      old.playing != playing;
}
