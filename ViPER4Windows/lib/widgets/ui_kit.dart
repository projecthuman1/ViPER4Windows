import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/theme/app_colors.dart';

// The app's look: 3D icons, page titles, gradient buttons and the moving
// background. Everything moves only when something happens (a page opens, the
// mouse comes over a button) and then rests, so an open window costs nothing
// while a game runs.

/// One of the app's 3D icons (assets/icons3d, made by tool/icons3d.dart).
class Icon3D extends StatelessWidget {
  final String name;
  final double size;
  const Icon3D(this.name, {super.key, this.size = 28});

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/icons3d/$name.png',
    width: size,
    height: size,
    cacheWidth: math.min(
      160,
      (size * MediaQuery.devicePixelRatioOf(context)).ceil(),
    ),
    filterQuality: FilterQuality.medium,
    excludeFromSemantics: true,
  );
}

/// Text painted with the app's gradient.
class GradientText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final List<Color> colors;
  const GradientText(
    this.text, {
    super.key,
    required this.style,
    this.colors = AppColors.titleGradient,
  });

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.srcIn,
    shaderCallback: (r) => LinearGradient(colors: colors).createShader(r),
    child: Text(text, style: style.copyWith(color: const Color(0xFFFFFFFF))),
  );
}

/// A page's title: a big 3D icon that pops in, the name, and [help]: what
/// the page is for in one plain sentence.
class PageTitle extends StatelessWidget {
  final String title;
  final String icon;
  final String? help;
  const PageTitle(this.title, {super.key, required this.icon, this.help});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      PopIn(child: Icon3D(icon, size: 46)),
      const SizedBox(width: 12),
      Flexible(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GradientText(
              title,
              style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800),
            ),
            if (help != null)
              Text(
                help!,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.subtitleText,
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

/// A card's title with a small 3D icon in front.
class CardTitle extends StatelessWidget {
  final String title;
  final String icon;
  final double size;
  const CardTitle(this.title, {super.key, required this.icon, this.size = 28});

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 10,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Icon3D(icon, size: size),
      Text(
        title,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: AppColors.enabledText,
        ),
      ),
    ],
  );
}

/// Grows its child in with a little bounce, once; [index] delays it, so a
/// row of tiles comes in one after another.
class PopIn extends StatelessWidget {
  final Widget child;
  final int index;
  const PopIn({super.key, required this.child, this.index = 0});

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final wait = index * 45, total = wait + 480;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      builder: (_, v, child) {
        final t = ((v * total - wait) / 480).clamp(0.0, 1.0);
        return Opacity(
          opacity: Curves.easeOut.transform(t),
          child: Transform.scale(
            scale: .72 + .28 * Curves.easeOutBack.transform(t),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

/// Lifts its child a little under the mouse and presses it in on a click.
class Bouncy extends StatefulWidget {
  final Widget child;
  final bool enabled;
  final double lift;
  const Bouncy({
    super.key,
    required this.child,
    this.enabled = true,
    this.lift = 1.04,
  });

  @override
  State<Bouncy> createState() => _BouncyState();
}

class _BouncyState extends State<Bouncy> {
  bool _over = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _over = true),
    onExit: (_) => setState(() => _over = false),
    child: Listener(
      onPointerDown: (_) => setState(() => _down = true),
      onPointerUp: (_) => setState(() => _down = false),
      onPointerCancel: (_) => setState(() => _down = false),
      child: AnimatedScale(
        scale: !widget.enabled
            ? 1
            : _down
            ? .95
            : _over
            ? widget.lift
            : 1,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutBack,
        child: widget.child,
      ),
    ),
  );
}

/// The big colourful button for the one thing a page is for.
class GradientButton extends StatelessWidget {
  final String label;
  final String? icon;
  final VoidCallback? onPressed;
  final List<Color> colors;
  final bool big;
  const GradientButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.colors = AppColors.actionGradient,
    this.big = false,
  });

  @override
  Widget build(BuildContext context) {
    final on = onPressed != null;
    final radius = BorderRadius.circular(big ? 18 : 12);
    return Bouncy(
      enabled: on,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            colors: on ? colors : const [Color(0xFF3A2F66), Color(0xFF332A59)],
          ),
          boxShadow: [
            BoxShadow(
              color: colors.last.withValues(alpha: on ? .45 : 0),
              blurRadius: 18,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: FilledButton(
          onPressed: onPressed,
          style: ButtonStyle(
            backgroundColor: const WidgetStatePropertyAll(Color(0x00000000)),
            foregroundColor: WidgetStatePropertyAll(
              on ? const Color(0xFFFFFFFF) : const Color(0xFF9A90C4),
            ),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: radius),
            ),
            padding: WidgetStatePropertyAll(
              big
                  ? const EdgeInsets.symmetric(horizontal: 22, vertical: 10)
                  : const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon3D(icon!, size: big ? 34 : 22),
                SizedBox(width: big ? 10 : 7),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: big ? 19 : 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Turns its child round and round while [on] (work is going on).
class Spinning extends StatefulWidget {
  final bool on;
  final Widget child;
  const Spinning({super.key, required this.on, required this.child});

  @override
  State<Spinning> createState() => _SpinningState();
}

class _SpinningState extends State<Spinning>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  void _sync() {
    if (widget.on && !_c.isAnimating) _c.repeat();
    if (!widget.on && _c.isAnimating) _c.animateTo(1);
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(Spinning old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RotationTransition(turns: _c, child: widget.child);
}

/// The app's background: soft lights on deep violet. Each page ([index])
/// has its own colours; the lights glide over when the page changes.
class Aurora extends StatefulWidget {
  final int index;
  const Aurora({super.key, required this.index});

  @override
  State<Aurora> createState() => _AuroraState();
}

class _AuroraState extends State<Aurora> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
    value: 1,
  );
  late int _from = widget.index;

  @override
  void didUpdateWidget(Aurora old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    _from = old.index;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _AuroraPainter(_c, _from, widget.index),
      size: Size.infinite,
    ),
  );
}

class _AuroraPainter extends CustomPainter {
  final Animation<double> t;
  final int from, to;
  _AuroraPainter(this.t, this.from, this.to) : super(repaint: t);

  static List<Color> _colors(int i) =>
      AppColors.pageLights[i % AppColors.pageLights.length];

  static Offset _place(int page, int light) {
    final a = page * 1.9 + light * 2.2;
    return Offset(
      [.05, .95, .55][light] + .16 * math.cos(a),
      [.02, .3, 1.02][light] + .14 * math.sin(a * 1.3),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawRect(
      all,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: AppColors.background,
        ).createShader(all),
    );
    final k = Curves.easeInOutCubic.transform(t.value);
    final a = _colors(from), b = _colors(to);
    for (var i = 0; i < 3; i++) {
      final p = Offset.lerp(_place(from, i), _place(to, i), k)!;
      final c = Color.lerp(a[i % a.length], b[i % b.length], k)!;
      final r = size.longestSide * const [.5, .46, .5][i];
      final box = Rect.fromCircle(
        center: Offset(p.dx * size.width, p.dy * size.height),
        radius: r,
      );
      canvas.drawRect(
        all,
        Paint()
          ..shader = RadialGradient(
            colors: [
              c.withValues(alpha: .46),
              c.withValues(alpha: .16),
              c.withValues(alpha: 0),
            ],
            stops: const [0, .5, 1],
          ).createShader(box),
      );
    }
  }

  @override
  bool shouldRepaint(_AuroraPainter old) => old.from != from || old.to != to;
}

/// "Projecthuman1 Edition" (or [text]), written by hand: Windows' own pen
/// script in the app's colours, with a soft glow ([glow]: brighter).
/// [size]: the letters' size.
class EditionName extends StatelessWidget {
  final double size;
  final String text;
  final bool glow;
  const EditionName({
    super.key,
    this.size = 16,
    this.text = 'Projecthuman1 Edition',
    this.glow = false,
  });

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Text(
        text,
        style: _style.copyWith(
          fontSize: size,
          color: const Color(0x00000000),
          shadows: [
            Shadow(
              color: Color(glow ? 0xFFFF4FC3 : 0xCCFF4FC3),
              blurRadius: glow ? 16 : 10,
            ),
          ],
        ),
      ),
      ExcludeSemantics(
        child: GradientText(
          text,
          style: _style.copyWith(fontSize: size),
          colors: const [
            Color(0xFFFFB3EC),
            Color(0xFFFF7AD0),
            Color(0xFFC9A6FF),
            Color(0xFF8FD8FF),
          ],
        ),
      ),
    ],
  );

  static const _style = TextStyle(
    fontFamily: 'Segoe Script',
    fontFamilyFallback: ['Ink Free', 'Gabriola', 'Inter'],
    fontWeight: FontWeight.w700,
    height: 1.5,
  );
}

/// The support link: "Support", handwritten like the
/// edition name beside it; it glows and lifts a little under the mouse.
/// [onPressed] opens the donation page.
class KofiButton extends StatefulWidget {
  final VoidCallback onPressed;
  final double size;

  /// The words (false: the heart alone, where there is little room).
  final bool showText;
  const KofiButton({
    super.key,
    required this.onPressed,
    this.size = 14,
    this.showText = true,
  });

  @override
  State<KofiButton> createState() => _KofiButtonState();
}

class _KofiButtonState extends State<KofiButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Support the project on Ko-fi',
    child: Semantics(
      button: true,
      label: 'Support the project on Ko-fi',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          key: const ValueKey('kofi-button'),
          onTap: widget.onPressed,
          child: AnimatedScale(
            scale: _hover ? 1.08 : 1,
            duration: const Duration(milliseconds: 140),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '\u2665',
                  style: TextStyle(
                    fontSize: widget.size,
                    color: const Color(0xFFFF7AD0),
                    shadows: [
                      Shadow(
                        color: const Color(0xCCFF4FC3),
                        blurRadius: _hover ? 12 : 6,
                      ),
                    ],
                  ),
                ),
                if (widget.showText) ...[
                  const SizedBox(width: 5),
                  EditionName(size: widget.size, text: 'Support', glow: _hover),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
