import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:viper4windows/pages/kick_designer_dock.dart' show KickDrag;
import 'package:viper4windows/pages/kick_designer_model.dart';
import 'package:viper4windows/pages/kick_designer_pictures.dart';
import 'package:viper4windows/pages/kick_designer_shape.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design_magic.dart'
    show KickWish;
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

// The two sides of the kick designer: on the left all the kicks to start from,
// on the right the magic. And the small things the whole window is made of.

const _sub = TextStyle(fontSize: 12, color: AppColors.subtitleText);
const _white = AppColors.enabledText;

// ---------------------------------------------------------------------------
// Small things

/// One of the window's glass cards.
class DesignerCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const DesignerCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  });

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: AppColors.cardGradient,
      border: Border.all(color: AppColors.cardBorder),
      borderRadius: BorderRadius.circular(16),
    ),
    child: Padding(padding: padding, child: child),
  );
}

/// Everything in the window that is clicked and has its own look: a ring when
/// Tab is on it, and brighter under the mouse.
class DesignerTap extends StatelessWidget {
  final VoidCallback? onPressed;
  final double radius;
  final String? tip;
  final Widget Function(BuildContext context, bool over) builder;
  const DesignerTap({
    super.key,
    required this.onPressed,
    this.radius = 11,
    this.tip,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final button = HoverButton(
      onPressed: onPressed,
      cursor: onPressed == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      builder: (context, s) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: s.isFocused ? Border.all(color: _white, width: 2) : null,
        ),
        child: builder(context, s.isHovered || s.isPressed),
      ),
    );
    return tip == null ? button : Tooltip(message: tip!, child: button);
  }
}

/// A small round button with a word on it. [bright]: the one to try first.
class DesignerChip extends StatelessWidget {
  final String text;
  final bool on, bright;
  final VoidCallback? onPressed;
  final String? tip;
  const DesignerChip(
    this.text, {
    super.key,
    this.on = false,
    this.bright = false,
    required this.onPressed,
    this.tip,
  });

  @override
  Widget build(BuildContext context) => DesignerTap(
    onPressed: onPressed,
    radius: 99,
    tip: tip,
    builder: (context, over) => Container(
      padding: const EdgeInsets.fromLTRB(9, 2.5, 9, 3.5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(99),
        color: on
            ? const Color(0xFF9A3DFF)
            : bright
            ? Color(over ? 0x70FF3D9A : 0x44FF3D9A)
            : Color(over ? 0x33FFFFFF : 0x14FFFFFF),
        border: Border.all(
          color: on
              ? const Color(0xFFC88BFF)
              : bright
              ? const Color(0xFFFF8BE0)
              : const Color(0x2EFFFFFF),
        ),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          fontSize: 12,
          color: on || bright || over ? _white : AppColors.subtitleText,
        ),
      ),
    ),
  );
}

/// One of the big colourful buttons: a picture, what it does, and in small
/// letters a little more.
class DesignerBig extends StatelessWidget {
  final String icon, label;
  final String? more;
  final List<Color> colors;
  final VoidCallback? onPressed;

  /// Whether it works right now (its picture turns), and whether it is
  /// switched on (a white ring).
  final bool busy, on;
  final double height;
  const DesignerBig({
    super.key,
    required this.icon,
    required this.label,
    this.more,
    this.colors = AppColors.actionGradient,
    required this.onPressed,
    this.busy = false,
    this.on = false,
    this.height = 52,
  });

  @override
  Widget build(BuildContext context) {
    final can = onPressed != null;
    return Bouncy(
      enabled: can,
      lift: 1.012,
      child: DesignerTap(
        onPressed: onPressed,
        radius: 14,
        builder: (context, over) => Container(
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(
              colors: [
                for (final c
                    in can
                        ? colors
                        : const [Color(0x22FFFFFF), Color(0x22FFFFFF)])
                  over && can ? Color.lerp(c, Colors.white, .12)! : c,
              ],
            ),
            boxShadow: [
              if (on) const BoxShadow(color: Color(0xFFFF8BE0), blurRadius: 26),
              if (on) const BoxShadow(color: Colors.white, spreadRadius: 3),
              if (can && !on)
                BoxShadow(
                  color: colors.first.withValues(alpha: .27),
                  blurRadius: 20,
                  offset: const Offset(0, 5),
                ),
            ],
          ),
          child: Row(
            children: [
              Opacity(
                opacity: can ? 1 : .45,
                child: Spinning(
                  on: busy,
                  child: Icon3D(icon, size: height >= 48 ? 34 : 26),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Fit(
                      label,
                      TextStyle(
                        fontSize: height >= 48 ? 15.5 : 14,
                        fontWeight: FontWeight.w700,
                        color: can ? _white : AppColors.disabledText,
                        height: 1.2,
                      ),
                    ),
                    if (more != null)
                      _Fit(
                        more!,
                        TextStyle(
                          fontSize: height >= 48 ? 11.5 : 11,
                          fontWeight: FontWeight.w500,
                          height: 1.25,
                          color: can
                              ? const Color(0xF0FFFFFF)
                              : AppColors.disabledText,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One line that gets a little smaller where it would not fit.
class _Fit extends StatelessWidget {
  final String text;
  final TextStyle style;
  const _Fit(this.text, this.style);

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Text(text, maxLines: 1, softWrap: false, style: style),
  );
}

/// A slider in the window's colours, 0 to 1.
class DesignerSlider extends StatefulWidget {
  final double value;

  /// Told while it is pulled, and when it is let go.
  final ValueChanged<double> onChanging, onChanged;
  final bool enabled;
  const DesignerSlider({
    super.key,
    required this.value,
    required this.onChanging,
    required this.onChanged,
    this.enabled = true,
  });

  @override
  State<DesignerSlider> createState() => _DesignerSliderState();
}

class _DesignerSliderState extends State<DesignerSlider> {
  bool _pulled = false, _focused = false;
  double _now = 0;

  void _to(Offset p) {
    final w = context.size!.width;
    _now = ((p.dx - 10) / math.max(1, w - 20)).clamp(0.0, 1.0);
    widget.onChanging(_now);
  }

  void _end() {
    if (!_pulled) return;
    _pulled = false;
    widget.onChanged(_now);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final by = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.arrowUp => .05,
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.arrowDown => -.05,
      _ => 0.0,
    };
    if (by == 0 || !widget.enabled) return KeyEventResult.ignored;
    if (e is! KeyUpEvent) {
      widget.onChanged((widget.value + by).clamp(0.0, 1.0));
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: widget.enabled,
    onFocusChange: (on) => setState(() => _focused = on),
    onKeyEvent: _onKey,
    child: MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) {
          if (!widget.enabled || e.buttons == kSecondaryButton) return;
          _pulled = true;
          _to(e.localPosition);
        },
        onPointerMove: (e) {
          if (_pulled) _to(e.localPosition);
        },
        onPointerUp: (_) => _end(),
        onPointerCancel: (_) => _end(),
        child: SizedBox(
          height: 24,
          child: CustomPaint(
            size: Size.infinite,
            painter: _SliderPainter(widget.value, widget.enabled, _focused),
          ),
        ),
      ),
    ),
  );
}

class _SliderPainter extends CustomPainter {
  final double value;
  final bool enabled, focused;
  _SliderPainter(this.value, this.enabled, this.focused);

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final bar = Rect.fromLTRB(0, y - 4, size.width, y + 4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(bar, const Radius.circular(4)),
      enabled
          ? (Paint()
              ..shader = const LinearGradient(
                colors: [
                  Color(0xFF14C8E8),
                  Color(0xFF8A3DFF),
                  Color(0xFFFF2E7E),
                ],
              ).createShader(bar))
          : (Paint()..color = const Color(0x30FFFFFF)),
    );
    if (!enabled) return;
    final at = Offset(10 + value * (size.width - 20), y);
    canvas.drawCircle(
      at,
      focused ? 14 : 11,
      Paint()
        ..color = Color(focused ? 0xCCFFFFFF : 0x99FF5CB8)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawCircle(at, 10, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_SliderPainter old) =>
      old.value != value || old.enabled != enabled || old.focused != focused;
}

// ---------------------------------------------------------------------------
// The little pictures

final _outlines = <KickBase, KickOutline?>{};

/// How the kick of the app [base] looks, as it was measured when the app was
/// made; null: nobody did.
KickOutline? outlineOfBase(KickBase base) => _outlines[base] ??= () {
  final tones = kKickPictures['${base.style}/${base.kick}']?.$2;
  if (tones == null || tones.isEmpty) return null;
  final all = [
    for (final c in tones[base.tone % tones.length].codeUnits) (c - 97) / 25,
  ];
  final half = all.length ~/ 2;
  return KickOutline(
    KickDesign(id: 'k_1', base: base, beats: half / kMoveSteps),
    all.sublist(half),
    all.sublist(0, half),
  );
}();

/// A little picture of [kick]: its first two beats, from its real sound.
class KickThumb extends StatelessWidget {
  final KickDesign kick;
  final double width, height;

  /// What was measured of it; null: what is known of its base is used.
  final KickOutline? outline;
  final bool dark;

  /// Its colour; null: the one of its base.
  final Color? color;
  const KickThumb(
    this.kick, {
    super.key,
    this.width = 62,
    this.height = 34,
    this.outline,
    this.dark = true,
    this.color,
  });

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Container(
      width: width,
      height: height,
      decoration: dark
          ? BoxDecoration(
              color: const Color(0x880C0824),
              borderRadius: BorderRadius.circular(8),
            )
          : null,
      child: CustomPaint(painter: _ThumbPainter(kick, outline, color)),
    ),
  );
}

class _ThumbPainter extends CustomPainter {
  final KickDesign kick;
  final KickOutline? outline;
  final Color? color;
  _ThumbPainter(this.kick, this.outline, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height, line = h * .62;
    final n = math.max(10, w ~/ 3.2), room = w - 8;
    final short = kick.beats > 2 ? kick.copyWith(beats: 2) : kick;
    final bars = kickBars(
      short,
      n,
      outline: outline ?? outlineOfBase(kick.base),
    );
    final paint = Paint()..color = color ?? kickColor(kick.base);
    for (var i = 0; i < n; i++) {
      final v = math.max(1.0, bars[i] * line * 1.02);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(4 + i * room / n, line - v, room / n * .62, v),
          const Radius.circular(1),
        ),
        paint,
      );
    }
    final low = h * (.2 + .04 * kick.lowDb / 2), b = line + 1.5;
    canvas.drawPath(
      Path()
        ..moveTo(4, b)
        ..lineTo(w - 4, b)
        ..quadraticBezierTo(w - 4, line + low, w - 9, line + low)
        ..lineTo(12, line + low)
        ..quadraticBezierTo(5, line + low, 4, b)
        ..close(),
      Paint()..color = const Color(0xD9FFD9A0),
    );
  }

  @override
  bool shouldRepaint(_ThumbPainter old) =>
      old.kick.sound != kick.sound ||
      old.outline != outline ||
      old.color != color;
}

// ---------------------------------------------------------------------------
// The left side

/// The styles that stand on a chip of their own; the kicks of all others are
/// under "More styles".
const _styles = [
  'KRACH',
  'Terror',
  'Uptempo',
  'Hardstyle',
  'Frenchcore',
  'Industrial',
  'Mix up',
];
const _chips = [
  'All',
  'Mine',
  ..._styles,
  'More styles',
  'Deep',
  'Metal',
  'Rough',
];

/// The kicks of the app as the list shows them: as the chips go.
final _bases = [
  for (final s in _styles)
    for (final b in baseKicks)
      if (b.base.style == s) b,
  for (final b in baseKicks)
    if (!_styles.contains(b.base.style)) b,
];

String _wordsOf(KickBase b) => kKickPictures['${b.style}/${b.kick}']?.$1 ?? '';

/// The kicks of the app under the chip [chip] that [search] finds.
List<BaseKick> findBases(String chip, String search) {
  final q = search.toLowerCase().trim().split(RegExp(r'\s+'));
  final feeling = chip.toLowerCase();
  return [
    for (final b in _bases)
      if (switch (chip) {
            'All' => true,
            'Mine' => false,
            'More styles' => !_styles.contains(b.base.style),
            'Deep' ||
            'Metal' ||
            'Rough' => _wordsOf(b.base).split(' ').contains(feeling),
            _ => b.base.style == chip,
          } &&
          () {
            final text = '${b.label} ${b.base.style} ${_wordsOf(b.base)}'
                .toLowerCase();
            return q.every(text.contains);
          }())
        b,
  ];
}

/// The ready-made ones under [chip] that [search] finds.
List<KickDesign> findReady(String chip, String search) {
  final q = search.toLowerCase().trim().split(RegExp(r'\s+'));
  return [
    for (final k in readyKicks)
      if ((chip == 'All' || chip == k.base.style) &&
          q.every(
            '${k.name} ${k.base.style} ready made ${_wordsOf(k.base)}'
                .toLowerCase()
                .contains,
          ))
        k,
  ];
}

/// The user's own ones under [chip] that [search] finds: by their name, by
/// what they are made from, or by the word "mine".
List<KickDesign> findMine(List<KickDesign> all, String chip, String search) {
  if (chip != 'All' && chip != 'Mine') return const [];
  final q = search.toLowerCase().trim().split(RegExp(r'\s+'));
  return [
    for (final k in all)
      if (() {
        final text = '${k.name} ${k.base.style} mine ${_wordsOf(k.base)}'
            .toLowerCase();
        return q.every(text.contains);
      }())
        k,
  ];
}

/// "Start from a kick".
class KickShelf extends StatefulWidget {
  final KickDesignerModel model;
  const KickShelf({super.key, required this.model});

  @override
  State<KickShelf> createState() => _KickShelfState();
}

class _KickShelfState extends State<KickShelf> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  String _chip = 'All';
  String? _renaming;

  KickDesignerModel get _m => widget.model;

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _show(String chip) {
    setState(() => _chip = chip);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) => DesignerCard(
    padding: const EdgeInsets.fromLTRB(12, 11, 6, 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Start from a kick',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: _white,
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: TextBox(
            controller: _search,
            placeholder: 'Search: deep, metal, Terror...',
            style: const TextStyle(fontSize: 13),
            unfocusedColor: const Color(0x00000000),
            onChanged: (_) => setState(() {
              if (_scroll.hasClients) _scroll.jumpTo(0);
            }),
            suffix: _search.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(FluentIcons.clear, size: 10),
                    onPressed: () => setState(_search.clear),
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            for (final c in _chips)
              DesignerChip(c, on: c == _chip, onPressed: () => _show(c)),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: ListenableBuilder(
            listenable: _m,
            builder: (context, _) => _list(),
          ),
        ),
      ],
    ),
  );

  Widget _list() {
    final ready = findReady(_chip, _search.text);
    final mine = findMine(_m.library.kicks, _chip, _search.text);
    final bases = findBases(_chip, _search.text);
    if (ready.isEmpty && mine.isEmpty && bases.isEmpty) return _nothing();
    final own = ready.length + mine.length;
    return Scrollbar(
      controller: _scroll,
      child: ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.only(right: 8),
        itemExtent: 47,
        itemCount: own + bases.length,
        itemBuilder: (context, i) => i < ready.length
            ? _ready(ready[i])
            : i < own
            ? _mine(mine[i - ready.length])
            : _base(bases[i - own]),
      ),
    );
  }

  Widget _nothing() {
    final none = _chip == 'Mine' && _search.text.trim().isEmpty;
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon3D(none ? 'star' : 'dice', size: 50),
            const SizedBox(height: 8),
            Text(
              none
                  ? 'Your saved kicks will live here.'
                  : 'No kick with that name.',
              textAlign: TextAlign.center,
              style: _sub,
            ),
            const SizedBox(height: 10),
            Button(
              onPressed: () {
                _search.clear();
                _show('All');
                _m.dice();
              },
              child: const Text('Surprise me'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _ready(KickDesign k) => Draggable<KickDrag>(
    data: KickDrag(k),
    dragAnchorStrategy: pointerDragAnchorStrategy,
    feedback: KickGhost(k),
    child: _Row(
      key: ValueKey(k.id),
      kick: k,
      outline: _m.pictureOf(k),
      name: k.name,
      on: k.id == _m.kick.id,
      onPressed: () => k.id == _m.kick.id ? _m.play() : _m.open(k.id),
      below: const Row(
        children: [
          Icon(
            FluentIcons.favorite_star_fill,
            size: 10,
            color: Color(0xFFFFC34D),
          ),
          SizedBox(width: 4),
          Flexible(
            child: Text(
              'Ready made',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _dim,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _mine(KickDesign k) {
    final on = k.id == _m.kick.id;
    void menu(Offset at) => showDesignerMenu(context, at, [
      ('Rename', FluentIcons.rename, () => setState(() => _renaming = k.id)),
      ('Make a copy', FluentIcons.copy, () => _m.copy(k.id)),
      ('Delete', FluentIcons.delete, () => _m.delete(k.id)),
    ]);
    final row = _Row(
      key: ValueKey(k.id),
      kick: k,
      outline: _m.pictureOf(k),
      name: k.name,
      on: on,
      onPressed: _renaming == k.id ? null : () => _m.open(k.id),
      onMenu: menu,
      below: Text(switch (_m.collection.kicks.indexOf(k.id)) {
        final i when i >= 0 && i < kPlaces => KickJob.values[i].label,
        _ => 'Mine',
      }, style: _dim),
      title: _renaming == k.id
          ? KickNameBox(
              name: k.name,
              size: 13,
              start: true,
              onDone: (n) {
                setState(() => _renaming = null);
                if (n != null) _m.renameKick(k.id, n);
              },
            )
          : null,
    );
    if (_renaming == k.id) return row;
    return Draggable<KickDrag>(
      data: KickDrag(k),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: KickGhost(k),
      child: row,
    );
  }

  static const _dim = TextStyle(fontSize: 11.5, color: AppColors.disabledText);

  Widget _base(BaseKick b) {
    final now = _m.kick.base;
    final src = now.style == b.base.style && now.kick == b.base.kick;
    final kept = _m.isKept, on = src && !kept;
    final base = src ? now : b.base;
    return _Row(
      key: ValueKey(b.base),
      kick: KickDesign(id: 'k_1', base: base, beats: 2),
      name: b.label,
      tip: b.help,
      on: on,
      framed: src,
      onPressed: () => src && kept
          ? _m.start(now)
          : src && b.tones > 1
          ? _m.nextTone()
          : src
          ? _m.play()
          : _m.start(b.base),
      below: src && b.tones > 1
          ? Row(
              children: [
                for (var t = 0; t < b.tones; t++)
                  Padding(
                    padding: const EdgeInsets.only(right: 4, top: 1),
                    child: _Tone(
                      t,
                      on: t == now.tone,
                      onPressed: () => t == now.tone ? _m.play() : _m.tone(t),
                    ),
                  ),
              ],
            )
          : Text(b.base.style, maxLines: 1, style: _dim),
    );
  }
}

class _Tone extends StatelessWidget {
  final int tone;
  final bool on;
  final VoidCallback onPressed;
  const _Tone(this.tone, {required this.on, required this.onPressed});

  @override
  Widget build(BuildContext context) => DesignerTap(
    onPressed: onPressed,
    radius: 6,
    tip: 'Tone ${tone + 1}',
    builder: (context, over) => Container(
      width: 20,
      height: 17,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        color: on ? Colors.white : Color(over ? 0x44FFFFFF : 0x1EFFFFFF),
      ),
      child: Text(
        '${tone + 1}',
        style: TextStyle(
          fontSize: 11,
          height: 1.1,
          fontWeight: on ? FontWeight.w700 : FontWeight.w400,
          color: on ? const Color(0xFF31106B) : Colors.white,
        ),
      ),
    ),
  );
}

class _Row extends StatefulWidget {
  final KickDesign kick;
  final KickOutline? outline;
  final String name;
  final String? tip;
  final Widget? title;
  final Widget below;

  /// The one in hand; the one that is made from.
  final bool on, framed;
  final VoidCallback? onPressed;
  final ValueChanged<Offset>? onMenu;
  const _Row({
    super.key,
    required this.kick,
    this.outline,
    required this.name,
    this.tip,
    this.title,
    required this.below,
    required this.on,
    this.framed = false,
    required this.onPressed,
    this.onMenu,
  });

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _over = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _over = true),
    onExit: (_) => setState(() => _over = false),
    child: GestureDetector(
      onSecondaryTapUp: widget.onMenu == null
          ? null
          : (d) => widget.onMenu!(d.globalPosition),
      child: DesignerTap(
        onPressed: widget.onPressed,
        tip: widget.tip,
        builder: (context, over) => Container(
          margin: const EdgeInsets.only(bottom: 1),
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            color: widget.on
                ? const Color(0x449A3DFF)
                : over
                ? const Color(0x18FFFFFF)
                : null,
            border: Border.all(
              color: widget.on
                  ? const Color(0xFFB871FF)
                  : widget.framed
                  ? const Color(0x30FFFFFF)
                  : const Color(0x00000000),
            ),
          ),
          child: Row(
            children: [
              KickThumb(widget.kick, outline: widget.outline),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    widget.title ??
                        Text(
                          widget.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                            color: _white,
                          ),
                        ),
                    // (A box to type in needs the room of both.)
                    if (widget.title == null) widget.below,
                  ],
                ),
              ),
              if (widget.onMenu != null && _over && widget.title == null)
                Builder(
                  builder: (context) => IconButton(
                    icon: const Icon(FluentIcons.more, size: 13),
                    onPressed: () => widget.onMenu!(
                      (context.findRenderObject()! as RenderBox).localToGlobal(
                        const Offset(0, 24),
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

/// What hangs on the mouse while the kick [kick] is dragged.
class KickGhost extends StatelessWidget {
  final KickDesign kick;
  const KickGhost(this.kick, {super.key});

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: .92,
    child: Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: const Color(0xFF2B1D62),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: AppColors.accent),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          KickThumb(kick, width: 74, height: 30),
          Text(
            kick.name,
            style: const TextStyle(
              fontSize: 11.5,
              color: _white,
              decoration: TextDecoration.none,
            ),
          ),
        ],
      ),
    ),
  );
}

/// The name of a kick, to be typed over where it stands.
class KickNameBox extends StatefulWidget {
  final String name;
  final double size;

  /// Whether it is there only to be typed in: it starts at once, and tells
  /// [onDone] null where nothing changed.
  final bool start;
  final ValueChanged<String?> onDone;
  const KickNameBox({
    super.key,
    required this.name,
    this.size = 20,
    this.start = false,
    required this.onDone,
  });

  @override
  State<KickNameBox> createState() => _KickNameBoxState();
}

class _KickNameBoxState extends State<KickNameBox> {
  late final _text = TextEditingController(text: widget.name);
  late final _focus = FocusNode(onKeyEvent: _onKey);
  bool _over = false, _done = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    if (widget.start) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _focus.requestFocus();
        _all();
      });
    }
  }

  void _all() => _text.selection = TextSelection(
    baseOffset: 0,
    extentOffset: _text.text.length,
  );

  @override
  void didUpdateWidget(KickNameBox old) {
    super.didUpdateWidget(old);
    if (old.name != widget.name) _text.text = widget.name;
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      _done = false;
    } else {
      _finish(_text.text);
    }
    if (mounted) setState(() {});
  }

  /// (Esc: as it was.)
  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    _finish(null);
    node.unfocus();
    return KeyEventResult.handled;
  }

  void _finish(String? name) {
    if (_done) return;
    _done = true;
    final n = cleanKickName(name ?? '');
    if (n.isEmpty || n == widget.name) {
      _text.text = widget.name;
      if (widget.start) widget.onDone(null);
      return;
    }
    widget.onDone(n);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _over = true),
    onExit: (_) => setState(() => _over = false),
    child: TextBox(
      controller: _text,
      focusNode: _focus,
      maxLines: 1,
      inputFormatters: [LengthLimitingTextInputFormatter(kNameLength)],
      padding: EdgeInsets.symmetric(
        horizontal: 7,
        vertical: widget.size > 15 ? 2 : 1,
      ),
      style: TextStyle(
        fontSize: widget.size,
        fontWeight: FontWeight.w700,
        color: _white,
        height: 1.25,
      ),
      decoration: WidgetStatePropertyAll(
        BoxDecoration(
          color: Color(_focus.hasFocus ? 0xAA0C0824 : 0x00000000),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: Color(
              _focus.hasFocus
                  ? 0x88FFFFFF
                  : _over
                  ? 0x33FFFFFF
                  : 0x00000000,
            ),
          ),
        ),
      ),
      highlightColor: const Color(0x00000000),
      unfocusedColor: const Color(0x00000000),
      onSubmitted: (n) {
        _finish(n);
        _focus.unfocus();
      },
    ),
  );
}

/// A small menu at [at] (on the screen of the window): name, picture and what
/// it does. A click anywhere else or Esc shuts it.
void showDesignerMenu(
  BuildContext context,
  Offset at,
  List<(String, IconData, VoidCallback)> items,
) {
  final overlay = Overlay.of(context);
  final box = overlay.context.findRenderObject()! as RenderBox;
  final p = box.globalToLocal(at);
  const width = 156.0;
  final height = 32.0 * items.length + 10;
  final before = FocusManager.instance.primaryFocus;
  final keys = FocusScopeNode();
  late final OverlayEntry entry;
  var open = true;
  void close() {
    if (!open) return;
    open = false;
    entry.remove();
    before?.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) => keys.dispose());
  }

  entry = OverlayEntry(
    builder: (context) => Stack(
      children: [
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (_) => close(),
          ),
        ),
        Positioned(
          left: p.dx.clamp(4.0, math.max(4.0, box.size.width - width - 4)),
          top: p.dy.clamp(4.0, math.max(4.0, box.size.height - height - 4)),
          width: width,
          child: FocusScope(
            node: keys,
            onKeyEvent: (_, e) {
              if (e is KeyDownEvent &&
                  e.logicalKey == LogicalKeyboardKey.escape) {
                close();
              }
              // (No key of the page behind it.)
              return e.logicalKey == LogicalKeyboardKey.escape
                  ? KeyEventResult.handled
                  : KeyEventResult.ignored;
            },
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: const Color(0xFF2B1D62),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: AppColors.accent),
                boxShadow: const [
                  BoxShadow(color: Color(0x88000000), blurRadius: 18),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (name, icon, act) in items)
                    DesignerTap(
                      radius: 8,
                      onPressed: () {
                        close();
                        act();
                      },
                      builder: (context, over) => Container(
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: Color(over ? 0x33FFFFFF : 0x00FFFFFF),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Icon(icon, size: 13, color: _white),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                name,
                                maxLines: 1,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: _white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    ),
  );
  overlay.insert(entry);
  // (Asked for: the page has the keys already, and does not give them up.)
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (open && entry.mounted) keys.requestFocus();
  });
}

// ---------------------------------------------------------------------------
// The right side

/// The wand and the wishes, the dice, the kick for the song, two to four.
class KickMagic extends StatelessWidget {
  final KickDesignerModel model;
  const KickMagic({super.key, required this.model});

  static const _songGradient = [Color(0xFF0F9FC4), Color(0xFF6A3DFF)];

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => ListenableBuilder(
      listenable: model,
      builder: (context, _) => _all(box.maxHeight),
    ),
  );

  Widget _all(double room) {
    // (In a low window everything moves a little closer together.)
    final tight = room < 640;
    final gap = tight ? 6.0 : 8.0, high = tight ? 42.0 : 52.0;
    final pad = EdgeInsets.symmetric(horizontal: 12, vertical: tight ? 7 : 10);
    final m = model, busy = m.busy;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DesignerCard(
            padding: pad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DesignerBig(
                  icon: 'wand',
                  label: 'Magic wand',
                  more: m.wand
                      ? 'Now touch a part of the kick'
                      : 'Then touch one part to change it',
                  on: m.wand,
                  busy: busy == DesignerBusy.wand,
                  height: high,
                  onPressed: () => m.wand = !m.wand,
                ),
                SizedBox(height: tight ? 6 : 9),
                Wrap(
                  spacing: 5,
                  runSpacing: tight ? 4 : 5,
                  children: [
                    for (final w in KickWish.values)
                      DesignerChip(
                        w.label,
                        bright: w == KickWish.better,
                        on: w == m.nextWish,
                        onPressed: () => m.wish(w),
                      ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(height: gap),
          DesignerCard(
            padding: pad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DesignerBig(
                  icon: 'dice',
                  label: 'Surprise me',
                  more: 'A new kick with every click',
                  colors: AppColors.goGradient,
                  busy: busy == DesignerBusy.dice,
                  height: high,
                  onPressed: m.dice,
                ),
                SizedBox(height: tight ? 3 : 6),
                Row(
                  children: [
                    const Text('Gentle', style: _sub),
                    const SizedBox(width: 9),
                    Expanded(
                      child: DesignerSlider(
                        value: m.wild,
                        onChanging: (w) => m.setWild(w, done: false),
                        onChanged: m.setWild,
                      ),
                    ),
                    const SizedBox(width: 9),
                    const Text('Crazy', style: _sub),
                  ],
                ),
                SizedBox(height: tight ? 1 : 4),
                const Text('Click what should stay as it is', style: _sub),
                const SizedBox(height: 5),
                for (final three in [
                  KickStay.values.take(3),
                  KickStay.values.skip(3),
                ]) ...[
                  if (three.first != KickStay.values.first)
                    const SizedBox(height: 5),
                  Row(
                    children: [
                      for (final s in three) ...[
                        if (s != three.first) const SizedBox(width: 5),
                        Expanded(
                          child: _Stay(
                            s,
                            on: m.stays.contains(s),
                            onPressed: () => m.toggleStay(s),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
          SizedBox(height: gap),
          DesignerCard(
            padding: pad,
            child: DesignerBig(
              icon: 'note',
              label: 'Make it for my song',
              more: m.song == null
                  ? m.listening ?? 'Open a song in Zaagify first'
                  : 'Four kicks that fit, pick one',
              colors: _songGradient,
              busy: busy == DesignerBusy.song,
              height: high,
              onPressed: m.song == null ? null : m.forSong,
            ),
          ),
          SizedBox(height: gap),
          DesignerCard(
            padding: pad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Mix two kicks',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _white,
                  ),
                ),
                if (!tight)
                  const Text('Four new ones with a bit of both.', style: _sub),
                SizedBox(height: tight ? 5 : 8),
                Row(
                  children: [
                    Expanded(child: _Parent(m, 0, tight ? 44 : 52)),
                    const SizedBox(
                      width: 24,
                      child: Text(
                        '+',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: _white,
                        ),
                      ),
                    ),
                    Expanded(child: _Parent(m, 1, tight ? 44 : 52)),
                  ],
                ),
                SizedBox(height: tight ? 5 : 8),
                DesignerBig(
                  icon: 'heart',
                  label: 'Make four',
                  height: 36,
                  busy: busy == DesignerBusy.mix,
                  onPressed: m.parents.contains(null) ? null : m.mix,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Stay extends StatelessWidget {
  final KickStay stay;
  final bool on;
  final VoidCallback onPressed;
  const _Stay(this.stay, {required this.on, required this.onPressed});

  @override
  Widget build(BuildContext context) => DesignerTap(
    onPressed: onPressed,
    radius: 9,
    builder: (context, over) => Container(
      height: 25,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        color: on
            ? const Color(0xFFFFC34D)
            : Color(over ? 0x33FFFFFF : 0x12FFFFFF),
        border: Border.all(color: Color(on ? 0xFFFFE19C : 0x28FFFFFF)),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          !on
              ? stay.label
              : stay == KickStay.gallops
              ? '${stay.label} stay'
              : '${stay.label} stays',
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: on ? FontWeight.w700 : FontWeight.w400,
            color: on ? const Color(0xFF2A1500) : AppColors.subtitleText,
          ),
        ),
      ),
    ),
  );
}

/// One of the two kicks to mix.
class _Parent extends StatelessWidget {
  final KickDesignerModel model;
  final int place;
  final double height;
  const _Parent(this.model, this.place, this.height);

  @override
  Widget build(BuildContext context) {
    final k = model.parents[place];
    return DragTarget<KickDrag>(
      onAcceptWithDetails: (d) => model.setParent(place, d.data.kick),
      builder: (context, over, _) => DesignerTap(
        onPressed: () => model.setParent(place, k == null ? model.kick : null),
        radius: 12,
        tip: k == null ? null : 'Click to take it out',
        builder: (context, hot) => Container(
          height: height,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: over.isNotEmpty
                ? const Color(0x44FF3D9A)
                : Color(hot ? 0x1CFFFFFF : 0x00FFFFFF),
            border: Border.all(
              width: 1.5,
              color: over.isNotEmpty
                  ? Colors.white
                  : Color(k == null ? 0x44FFFFFF : 0xFFFF8BE0),
            ),
          ),
          child: k == null
              ? const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Drop a kick,\nor click for this one',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.25,
                      color: AppColors.subtitleText,
                    ),
                  ),
                )
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    KickThumb(
                      k,
                      width: 74,
                      height: height - 23,
                      outline: model.pictureOf(k),
                      dark: false,
                    ),
                    Text(
                      k.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, height: 1.2),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// A few to pick from

/// The new kicks to pick from, over the whole window.
class KickCards extends StatelessWidget {
  final KickDesignerModel model;
  const KickCards({super.key, required this.model});

  @override
  Widget build(BuildContext context) {
    final c = model.cards;
    if (c == null) return const SizedBox.shrink();
    final all = c.cards;
    return FocusScope(
      autofocus: true,
      child: Container(
        color: const Color(0xEE0D0628),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 940),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GradientText(
                c.title,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                all == null
                    ? 'One moment...'
                    : 'Click one to hear it. Take the one you like.',
                style: _sub.copyWith(fontSize: 13),
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 252,
                child: all == null
                    ? const Center(
                        child: Spinning(
                          on: true,
                          child: Icon3D('dice', size: 80),
                        ),
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < all.length; i++) ...[
                            if (i > 0) const SizedBox(width: 11),
                            Flexible(
                              child: PopIn(
                                key: ValueKey(all[i].kick.id),
                                index: i * 2,
                                child: _Egg(model, i, c),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Button(
                    onPressed: all == null ? null : model.moreCards,
                    child: const Text('Four more'),
                  ),
                  const SizedBox(width: 9),
                  Button(
                    onPressed: model.closeCards,
                    child: const Text('Keep the one I had'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Egg extends StatelessWidget {
  final KickDesignerModel model;
  final int i;
  final DesignerCards cards;
  const _Egg(this.model, this.i, this.cards);

  @override
  Widget build(BuildContext context) {
    final card = cards.cards![i], k = card.kick, on = cards.heard == i;
    final color = kickColor(k.base);
    return Bouncy(
      lift: 1.02,
      child: DesignerTap(
        onPressed: () => model.playCard(i),
        radius: 18,
        builder: (context, over) => Container(
          width: 220,
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: on ? Colors.white : color, width: 1.5),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.lerp(const Color(0xFF1B1245), color, .38)!,
                const Color(0xFF140A36),
              ],
            ),
            boxShadow: [
              if (over || on) BoxShadow(color: color, blurRadius: 24),
            ],
          ),
          child: Column(
            children: [
              Text(
                card.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _white,
                ),
              ),
              const SizedBox(height: 4),
              LayoutBuilder(
                builder: (context, box) => KickThumb(
                  k,
                  width: box.maxWidth,
                  height: 82,
                  outline: model.pictureOf(k),
                  dark: false,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                k.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: _white,
                ),
              ),
              const SizedBox(height: 2),
              Expanded(
                child: Text(
                  card.why,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    height: 1.3,
                    color: AppColors.subtitleText,
                  ),
                ),
              ),
              FilledButton(
                onPressed: () => model.takeCard(i),
                child: const Text('Take it'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
