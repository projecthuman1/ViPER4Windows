// "Make it yours": the settings of a zaag. Simple: a picture for every
// answer, moods for one press and a beat to hear it with. Advanced: every
// setting there is, in groups, and further than usual when asked to.

import 'dart:convert';
import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart'
    show kUsualDuck;
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_pack.dart'
    show DesignFlavor;
import 'package:viper4windows/services/zaag/zaag_design_registry.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_figures.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_hold_mix.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_kick_voice.dart';
import 'package:viper4windows/services/zaag/zaag_limits.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_simple.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_taster.dart';
import 'package:viper4windows/services/zaag/zaag_thinker.dart' show SongShape;
import 'package:viper4windows/services/zaag/zaag_tune.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

/// The colour of a value past the normal limits.
const _hot = Color(0xFFFFA24A);

/// A colour of its own for every question and group.
const _tints = <Color>[
  Color(0xFFFF3D9A),
  Color(0xFFFF7A2E),
  Color(0xFF14C8E8),
  Color(0xFFFFB52E),
  Color(0xFF12C98A),
  Color(0xFF8A5BFF),
  Color(0xFFFF5B6E),
  Color(0xFF4A86FF),
];

/// The beat of "Hear it", which can play one thing by itself in between: a
/// kick of the user's before it is picked, or what the extra gallops are.
class SoloTaste {
  final Taster taster;
  SoloTaste(this.taster);

  /// What plays by itself (null: the settings do), and the settings it was
  /// started with.
  String? _what;
  String _with = '';

  bool plays(String what) => taster.on && _what == what;
  bool get alone => taster.on && _what != null;

  /// Plays [what], a beat with the settings [o], or stops it.
  void toggle(
    String what,
    ZaagOptions? Function() o,
    ZaagOptions settings, {
    double? songBpm,
  }) {
    if (plays(what)) return stop();
    final own = o();
    if (own == null) return;
    taster.stop();
    _what = what;
    goesOn(settings);
    taster.start(own, own, songBpm: songBpm);
  }

  void stop() {
    _what = null;
    taster.stop();
  }

  /// Whether what plays by itself goes on with the settings [now]: they are
  /// what they were.
  bool stays(ZaagOptions now) => alone && _with == jsonEncode(now.toJson());

  /// It does with other ones: it was made anew for them.
  void goesOn(ZaagOptions now) => _with = jsonEncode(now.toJson());

  /// The settings play from here on.
  void over() => _what = null;
}

/// The tempo of the song that is picked, once it is known.
double? songBpmOf(ZaagService z) {
  final song = z.picked, r = z.result;
  if (song == null) return null;
  return r != null && r.input == song ? r.songBpm : z.bpmHints[song];
}

/// The settings to hear the kick of the user's called [name] as a style alone
/// with, at the tempo of [o]; null: it is not known.
ZaagOptions? ownKickTaste(String name, ZaagOptions o) {
  final p = presetNamed(name);
  if (p == null) return null;
  final t = ZaagOptions();
  p.apply(t);
  return t
    ..targetBpm = o.targetBpm
    ..minBpm = o.minBpm
    ..maxBpm = o.maxBpm
    ..feel = o.feel
    ..power = o.power
    // (Only its own rhythm: no long kicks of the app's in between.)
    ..longKicks = LongKicks.off;
}

/// The same for a kick that is only made to be heard.
ZaagOptions? _tryTaste(KickDesign? k, ZaagOptions o) {
  if (k == null) return null;
  DesignRegistry.register([k]);
  return ownKickTaste(ownStyleName(k.ref), o);
}

/// The gallop of the kick or collection [u] is about; null: it has none, or
/// is too short for one.
HitMove? gallopOf(DesignUse u) =>
    switch (DesignRegistry.own(ownStyleName(u.ref))?.flavors.first) {
      final DesignFlavor f when f.place(0).canGallop => f.place(0).asMove,
      _ => null,
    };

/// A row of round buttons, one or more of them on.
class PillButton extends StatelessWidget {
  final String label;
  final bool on;
  final VoidCallback? onPressed;
  const PillButton({
    super.key,
    required this.label,
    required this.on,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => _OneButton(
    selected: on,
    child: HoverButton(
      onPressed: onPressed,
      builder: (context, states) => FocusBorder(
        focused: states.isFocused,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: on
                ? const Color(0xFF8A3DFF)
                : Color(states.isHovered ? 0x2EFFFFFF : 0x17FFFFFF),
            border: Border.all(
              color: on ? const Color(0xFFB98AFF) : const Color(0x26FFFFFF),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: on ? FontWeight.w700 : FontWeight.w500,
              color: onPressed == null && !on
                  ? AppColors.disabledText
                  : AppColors.enabledText,
            ),
          ),
        ),
      ),
    ),
  );
}

class ZaagTuningCard extends StatefulWidget {
  final ZaagService service;

  /// The part styles the editor changed, for the summary.
  final Iterable<BlockEdit> edited;

  /// The beat of "Hear it"; tests give their own.
  final Taster? taster;

  /// The same, shared with what else on the page can be heard.
  final SoloTaste? solo;
  const ZaagTuningCard({
    super.key,
    required this.service,
    this.edited = const [],
    this.taster,
    this.solo,
  });

  @override
  State<ZaagTuningCard> createState() => _ZaagTuningCardState();
}

class _ZaagTuningCardState extends State<ZaagTuningCard> {
  final _random = math.Random();
  final _find = TextEditingController();
  late final SoloTaste _solo =
      widget.solo ?? SoloTaste(widget.taster ?? Taster());
  Taster get _taster => _solo.taster;

  /// Where a kick of the user's takes turns with the style: whether the beat
  /// plays the style now, and not the kick.
  bool _others = false;

  ZaagService get _z => widget.service;
  bool get _busy => _z.busy;

  @override
  void initState() {
    super.initState();
    _z.addListener(_changed);
    _taster.addListener(_redraw);
  }

  @override
  void dispose() {
    _z.removeListener(_changed);
    _taster.removeListener(_redraw);
    if (widget.taster == null && widget.solo == null) _taster.dispose();
    _find.dispose();
    super.dispose();
  }

  void _changed() {
    if (_busy) return _solo.stop();
    if (_solo.stays(_z.options)) return;
    if (_solo.plays(_extras)) {
      // (Another setting of them, or of the kick they are heard with.)
      if (_tryTaste(extrasTry(_z.options), _z.options) case final t?) {
        _solo.goesOn(_z.options);
        return _taster.update(t, t, songBpm: _songBpm);
      }
    }
    _solo.over();
    final (o, base) = _heard();
    _taster.update(o, base, songBpm: _songBpm);
  }

  static const _extras = 'extras';

  /// What "Hear it" plays: the settings, and a kick of the user's that is only
  /// for some of the edit as it plays there.
  (ZaagOptions, ZaagOptions) _heard() {
    final o = _z.options, u = o.designs;
    final t = switch (u?.mode) {
      DesignMode.join when !_others => ownKickTaste(ownStyleName(u!.ref), o),
      DesignMode.gallop => switch (gallopOf(u!)) {
        final m? => _tryTaste(extrasTry(o, mine: m), o),
        null => null,
      },
      _ => null,
    };
    return t == null ? (o, _z.styleBase) : (t, t);
  }

  bool get _joins => _z.options.designs?.mode == DesignMode.join;

  void _hear() {
    if (_solo.alone) return _solo.stop();
    _solo.over();
    final (o, base) = _heard();
    _taster.toggle(o, base, songBpm: _songBpm);
  }

  void _next() {
    if (!_joins) {
      return _taster.next(_z.options, _z.styleBase, songBpm: _songBpm);
    }
    _others = !_others;
    final (o, base) = _heard();
    _taster.next(o, base, songBpm: _songBpm);
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _set(void Function(ZaagOptions o) change) => _z.update(change);

  /// An answer of the simple view.
  void _answer(void Function(ZaagOptions o) change) => _z.updateSimple(change);

  double? get _songBpm => songBpmOf(_z);

  @override
  Widget build(BuildContext context) {
    final o = _z.options;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: AppColors.cardGradient,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const CardTitle('Make it yours', icon: 'faders'),
              _modes(),
            ],
          ),
          const SizedBox(height: 12),
          if (_z.tuneAdvanced) ..._advanced(o) else ..._simple(o),
        ],
      ),
    );
  }

  /// Simple or Advanced: two ways to the same settings.
  Widget _modes() {
    Widget one(String text, String icon, bool advanced) {
      final on = _z.tuneAdvanced == advanced;
      return _OneButton(
        selected: on,
        child: HoverButton(
          onPressed: () => _z.setTuneAdvanced(advanced),
          builder: (context, states) => FocusBorder(
            focused: states.isFocused,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: on
                    ? const LinearGradient(colors: AppColors.actionGradient)
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon3D(icon, size: 20),
                  const SizedBox(width: 7),
                  Text(
                    text,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: on || states.isHovered
                          ? AppColors.enabledText
                          : AppColors.subtitleText,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0x33000000),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          one('Simple', 'smile', false),
          one('Advanced', 'gear', true),
        ],
      ),
    );
  }

  // --------------------------------------------------------------- simple

  List<Widget> _simple(ZaagOptions o) {
    final base = _z.styleBase;
    // (The kicks of the style have a row of their own: they are as many as
    // the style has.)
    final kicks = [
      for (final q in simpleQuestions)
        if (q.byStyle != null && q.asked(o)) q,
    ];
    final first = [
      for (final q in simpleQuestions)
        if (!q.more && q.byStyle == null) q,
    ];
    final more = [
      for (final q in simpleQuestions)
        if (q.more) q,
    ];
    return [
      _party(o, base),
      const SizedBox(height: 14),
      _small('One press, all done: pick a mood'),
      const SizedBox(height: 8),
      LayoutBuilder(
        builder: (context, box) => _grid(box.maxWidth < 700 ? 3 : 6, 8, [
          for (final (i, m) in simpleMoods.indexed)
            PictureTile(
              key: ValueKey('zaag-mood-${m.label}'),
              label: m.label,
              icon: m.icon,
              help: m.help,
              tint: _tints[i % _tints.length],
              on: m.on(o, base),
              big: true,
              onPressed: _busy ? null : () => _answer((o) => m.apply(o, base)),
            ),
        ]),
      ),
      const SizedBox(height: 16),
      _small('Or build your own'),
      const SizedBox(height: 8),
      for (final q in kicks) ...[
        LayoutBuilder(
          builder: (context, box) => _question(
            q,
            _tints[7],
            o,
            base,
            columns: tileColumns(q.choicesOf(o).length, box.maxWidth - 26),
          ),
        ),
        const SizedBox(height: 10),
      ],
      _questions(first, 0, o, base),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerLeft,
        child: Button(
          key: const ValueKey('zaag-tune-more'),
          onPressed: () => _z.setTuneMore(!_z.tuneMore),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon3D('gamepad', size: 22),
              const SizedBox(width: 8),
              Text(_z.tuneMore ? 'Show less' : 'More to play with'),
              const SizedBox(width: 8),
              Icon(
                _z.tuneMore ? FluentIcons.chevron_up : FluentIcons.chevron_down,
                size: 10,
              ),
            ],
          ),
        ),
      ),
      if (_z.tuneMore) ...[
        const SizedBox(height: 10),
        _questions(more, first.length, o, base),
      ],
    ];
  }

  Widget _small(String text) => Text(
    text,
    style: const TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: AppColors.subtitleText,
    ),
  );

  /// The party meter with the three big buttons.
  Widget _party(ZaagOptions o, ZaagOptions base) {
    final level = partyLevel(o, base);
    final (word, icon) = partyWords(level);
    final meter = Row(
      children: [
        OnTheBeat(
          bpm: _taster.bpm,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            transitionBuilder: (child, a) =>
                ScaleTransition(scale: a, child: child),
            child: Icon3D(icon, key: ValueKey(icon), size: 52),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GradientText(
                word,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Semantics(
                label: 'Party meter: ${(level * 100).round()}%',
                child: _bar(level),
              ),
            ],
          ),
        ),
      ],
    );
    final buttons = Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _hearIt(big: true),
        Tooltip(
          message: 'Every answer at random. You can\'t break anything.',
          child: GradientButton(
            label: 'Surprise me',
            icon: 'dice',
            big: true,
            onPressed: _busy
                ? null
                : () => _answer(
                    (o) => surpriseMe(o, base, _random, more: _z.tuneMore),
                  ),
          ),
        ),
        Tooltip(
          message: 'Everything back to how the style comes',
          child: Button(
            onPressed: _busy || _z.asItComes ? null : _z.startOver,
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon3D('swap', size: 20),
                SizedBox(width: 7),
                Text('Start over'),
              ],
            ),
          ),
        ),
        if (_taster.failed) _hearFailed,
        if (_joins && _taster.on && !_solo.alone) _heardKick(o),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _panel(_tints[5]),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 860
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [meter, const SizedBox(height: 12), buttons],
              )
            : Row(
                children: [
                  Expanded(child: meter),
                  const SizedBox(width: 20),
                  Expanded(
                    flex: 2,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: buttons,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  /// "Hear it", in both views.
  Widget _hearIt({bool big = false}) => Tooltip(
    message:
        'A short beat with these kicks, without your song. Leave it on '
        'and hear what you change. The tune, the new melodies and the '
        'ending you hear after Zaagify!',
    child: GradientButton(
      key: const ValueKey('zaag-taste'),
      label: _taster.making
          ? 'One moment…'
          : _taster.on
          ? 'Stop'
          : 'Hear it',
      icon: _taster.on ? 'stop' : 'play',
      colors: AppColors.goGradient,
      big: big,
      onPressed: _busy ? null : _hear,
    ),
  );

  /// Which kick the beat plays where the app chooses it, and the way to the
  /// next one.
  Widget _heardKick(ZaagOptions o) => Wrap(
    spacing: 10,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon3D('headphones', size: 18),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              'You hear: ${_heardName(o)}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.enabledText,
              ),
            ),
          ),
        ],
      ),
      Button(
        key: const ValueKey('zaag-taste-next'),
        onPressed: _busy ? null : _next,
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon3D('forward', size: 18),
            SizedBox(width: 6),
            Text('Next one'),
          ],
        ),
      ),
    ],
  );

  String _heardName(ZaagOptions o) => _joins && !_others
      ? styleTitle(ownStyleName(o.designs!.ref))
      : flavorLabel(o.style, _taster.flavor) ?? styleTitle(o.style);

  /// Whether there is another kick to hear, and the way to it is to be shown.
  bool get _more =>
      !_solo.alone &&
      (_joins
          ? _taster.on
          : _taster.flavor != null &&
                _z.options.designs?.mode != DesignMode.gallop &&
                refOfStyle(_z.options.style) == null);

  static const _hearFailed = Text(
    'That beat could not be made. Your settings are fine.',
    style: TextStyle(fontSize: 11, color: AppColors.subtitleText),
  );

  /// Whether the beat that plays can't let this question be heard.
  bool _unheard(SimpleQuestion q, ZaagOptions o) =>
      _taster.on &&
      !_solo.alone &&
      // (Those have a beat of their own.)
      q.id != 'gallops' &&
      ((q.songOnly?.call(o) ?? false) ||
          q.id == 'speed' && o.feel == TempoFeel.keep && _songBpm == null);

  Widget _bar(double level) => Container(
    height: 14,
    decoration: BoxDecoration(
      color: const Color(0x55000000),
      borderRadius: BorderRadius.circular(7),
      border: Border.all(color: const Color(0x33FFFFFF)),
    ),
    clipBehavior: Clip.antiAlias,
    child: TweenAnimationBuilder<double>(
      tween: Tween(end: math.max(0.06, level)),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutBack,
      builder: (context, v, _) => FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: v.clamp(0.0, 1.0),
        // (The colours stay where they are: the bar uncovers them.)
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            gradient: LinearGradient(
              colors: const [
                Color(0xFF14C8E8),
                Color(0xFF8A3DFF),
                Color(0xFFFF3D9A),
                Color(0xFFFF7A2E),
              ],
              end: Alignment(2 / v.clamp(0.06, 1.0) - 1, 0),
            ),
          ),
        ),
      ),
    ),
  );

  BoxDecoration _panel(Color tint) => BoxDecoration(
    borderRadius: BorderRadius.circular(18),
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [tint.withValues(alpha: .16), tint.withValues(alpha: .04)],
    ),
    border: Border.all(color: tint.withValues(alpha: .28)),
  );

  /// [items] in rows of [columns], all as wide as each other.
  Widget _grid(int columns, double gap, List<Widget> items) => Column(
    children: [
      for (var i = 0; i < items.length; i += columns) ...[
        if (i > 0) SizedBox(height: gap),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var j = i; j < i + columns; j++) ...[
                if (j > i) SizedBox(width: gap),
                Expanded(child: j < items.length ? items[j] : const SizedBox()),
              ],
            ],
          ),
        ),
      ],
    ],
  );

  Widget _questions(
    List<SimpleQuestion> list,
    int tint,
    ZaagOptions o,
    ZaagOptions base,
  ) => LayoutBuilder(
    builder: (context, box) => _grid(box.maxWidth < 860 ? 1 : 2, 10, [
      for (final (i, q) in list.indexed)
        _question(q, _tints[(tint + i) % _tints.length], o, base),
    ]),
  );

  Widget _question(
    SimpleQuestion q,
    Color tint,
    ZaagOptions o,
    ZaagOptions base, {
    int? columns,
  }) {
    final now = q.selected(o, base);
    final choices = q.choicesOf(o);
    final why = {for (final c in choices) ?c.whyNot?.call(o, base)};
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: _panel(tint),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon3D(q.icon, size: 28),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  q.titleOf(o),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.enabledText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          _grid(columns ?? choices.length, 7, [
            for (final (i, c) in choices.indexed)
              PictureTile(
                key: ValueKey('zaag-tile-${q.id}-$i'),
                label: c.label,
                icon: c.icon,
                help: c.whyNot?.call(o, base) ?? c.help,
                tint: tint,
                on: i == now,
                onPressed: _busy || !c.works(o, base)
                    ? null
                    : () => _answer((o) => c.apply(o, base)),
              ),
          ]),
          const SizedBox(height: 7),
          Text(
            [choices[now].help, ...why].join(' '),
            style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
          ),
          if (q.byStyle != null && _more && !_joins) ...[
            const SizedBox(height: 7),
            _heardKick(o),
          ],
          if (_unheard(q, o)) ...[
            const SizedBox(height: 5),
            const Row(
              children: [
                Icon3D('headphones', size: 16),
                SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'You hear this one in your song',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.enabledText,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (q.id == 'gallops') ..._extrasBelow(o),
          if (q.id == 'melodies' && o.remixParts) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon3D('keyboard', size: 20),
                const SizedBox(width: 8),
                const Text('Its sound', style: TextStyle(fontSize: 12)),
                const SizedBox(width: 10),
                Expanded(child: _melodySound(o)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Under the question of the extra gallops: which of the two, and a beat
  /// that has them.
  List<Widget> _extrasBelow(ZaagOptions o) {
    if (o.extraGallops == ExtraGallops.off) return const [];
    final note = extrasNote(o, _z.styleMix);
    return [
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          PillButton(
            key: const ValueKey('zaag-extra-fav'),
            label: 'Rolling gallop',
            on: o.extraFav,
            onPressed: _busy
                ? null
                : () => _set((o) => o.extraFav = !o.extraFav),
          ),
          PillButton(
            key: const ValueKey('zaag-extra-row'),
            label: 'Fast',
            on: o.extraRow,
            onPressed: _busy
                ? null
                : () => _set((o) => o.extraRow = !o.extraRow),
          ),
          ?_hearExtras(o),
        ],
      ),
      if (note != null) ...[
        const SizedBox(height: 7),
        Text(
          note,
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ],
    ];
  }

  /// "Hear one": a beat of nothing but them.
  Widget? _hearExtras(ZaagOptions o) {
    if (extrasTry(o) == null) return null;
    final on = _solo.plays(_extras);
    return Button(
      key: const ValueKey('zaag-extra-hear'),
      onPressed: _busy
          ? null
          : () => _solo.toggle(
              _extras,
              () => _tryTaste(extrasTry(o), o),
              o,
              songBpm: _songBpm,
            ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon3D(on ? 'stop' : 'play', size: 18),
          const SizedBox(width: 6),
          Text(on ? 'Stop' : 'Hear one'),
        ],
      ),
    );
  }

  Widget _melodySound(ZaagOptions o) => ComboBox<RemixSound>(
    key: const ValueKey('zaag-remix-sound'),
    isExpanded: true,
    value: o.remixSound,
    items: [
      for (final s in RemixSound.values)
        ComboBoxItem(
          value: s,
          child: Text(
            s == RemixSound.auto ? s.label : '${s.group}: ${s.label}',
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: _busy
        ? null
        : (v) => _set((o) => o.remixSound = v ?? RemixSound.auto),
  );

  // ------------------------------------------------------------- advanced

  List<Widget> _advanced(ZaagOptions o) {
    final groups = _groups(o);
    final word = _find.text.trim().toLowerCase();
    final shown = [
      for (final (i, g) in groups.indexed)
        if (word.isEmpty || g.rows.any((r) => r.says(word, g.title))) (i, g),
    ];
    final all = groups.every((g) => _z.tuneOpen.contains(g.id));
    return [
      Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 220,
            child: TextBox(
              key: const ValueKey('zaag-tune-find'),
              controller: _find,
              placeholder: 'Find a setting',
              prefix: const Padding(
                padding: EdgeInsets.only(left: 10),
                child: Icon(FluentIcons.search, size: 12),
              ),
              suffix: word.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(FluentIcons.clear, size: 10),
                      onPressed: () => setState(_find.clear),
                    ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          Tooltip(
            message:
                'The sliders go much further than what usually sounds good, '
                'in finer steps.',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon3D('flame', size: 22),
                const SizedBox(width: 7),
                const Text('Past the limits', style: TextStyle(fontSize: 12)),
                const SizedBox(width: 8),
                ToggleSwitch(
                  key: const ValueKey('zaag-tune-wide'),
                  checked: _z.tuneWide,
                  onChanged: _busy ? null : _z.setTuneWide,
                ),
              ],
            ),
          ),
          HyperlinkButton(
            key: const ValueKey('zaag-tune-all'),
            onPressed: () =>
                _z.setTuneOpen(all ? const {} : {for (final g in groups) g.id}),
            child: Text(all ? 'Close all' : 'Open all'),
          ),
          _hearIt(),
          if (_taster.failed) _hearFailed,
          if (_more) _heardKick(o),
        ],
      ),
      if (_z.tuneWide) ...[
        const SizedBox(height: 8),
        const Text(
          'Past the limits is on: anything can happen out there. Values '
          'beyond the usual are orange.',
          style: TextStyle(fontSize: 11, color: _hot),
        ),
      ],
      const SizedBox(height: 12),
      if (shown.isEmpty)
        const Text(
          'No setting is called that.',
          style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
        ),
      LayoutBuilder(
        builder: (context, box) {
          final cards = [
            for (final (i, g) in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _group(g, _tints[i % _tints.length], word),
              ),
          ];
          if (box.maxWidth < 980 || shown.length == 1) {
            return Column(children: cards);
          }
          // (Each goes under the shorter side, by how much it shows.)
          final sides = [<Widget>[], <Widget>[]];
          final tall = [0.0, 0.0];
          for (final (i, (_, g)) in shown.indexed) {
            final side = tall[0] <= tall[1] ? 0 : 1;
            sides[side].add(cards[i]);
            tall[side] += 60;
            if (word.isNotEmpty || _z.tuneOpen.contains(g.id)) {
              for (final r in g.rows) {
                if (word.isNotEmpty && !r.says(word, g.title)) continue;
                tall[side] += 42 + (r.help.length / 85).ceil() * 16;
              }
            }
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: Column(children: sides[0])),
              const SizedBox(width: 10),
              Expanded(child: Column(children: sides[1])),
            ],
          );
        },
      ),
      const SizedBox(height: 4),
      Text(
        zaagSummary(_z, widget.edited),
        style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
      ),
    ];
  }

  Widget _group(_Group g, Color tint, String word) {
    final open = word.isNotEmpty || _z.tuneOpen.contains(g.id);
    final rows = [
      for (final r in g.rows)
        if (word.isEmpty || r.says(word, g.title)) r,
    ];
    final changed = g.rows.where(_changedFrom).length;
    return Container(
      decoration: _panel(tint),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _OneButton(
            expanded: open,
            child: HoverButton(
              key: ValueKey('zaag-group-${g.id}'),
              onPressed: word.isNotEmpty
                  ? null
                  : () => _z.setTuneOpen(
                      open
                          ? ({..._z.tuneOpen}..remove(g.id))
                          : {..._z.tuneOpen, g.id},
                    ),
              builder: (context, states) => FocusBorder(
                focused: states.isFocused,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
                  child: Row(
                    children: [
                      Icon3D(g.icon, size: 30),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              g.title,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppColors.enabledText,
                              ),
                            ),
                            Text(
                              g.help,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.subtitleText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (changed > 0)
                        Container(
                          margin: const EdgeInsets.only(right: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: tint.withValues(alpha: .35),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            '$changed changed',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      Icon(
                        open
                            ? FluentIcons.chevron_up
                            : FluentIcons.chevron_down,
                        size: 11,
                        color: AppColors.subtitleText,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final r in rows) _row(r)],
              ),
            ),
        ],
      ),
    );
  }

  /// Whether [r] is not what the style comes with.
  bool _changedFrom(_Row r) {
    if (r.keys.isEmpty) return false;
    final now = _now ??= _z.options.toJson();
    final base = _base ??= _z.styleBase.toJson();
    return r.keys.any((k) {
      final a = now[k], b = base[k];
      return a is num && b is num ? (a - b).abs() > 1e-6 : a != b;
    });
  }

  Map<String, dynamic>? _now, _base;

  void _reset(_Row r) {
    // (An option at its default isn't written: it is left out here too.)
    final base = _z.styleBase.toJson();
    _z.replaceOptions({
      for (final e in _z.options.toJson().entries)
        if (!r.keys.contains(e.key)) e.key: e.value,
      for (final k in r.keys)
        if (base.containsKey(k)) k: base[k],
    });
  }

  Widget _row(_Row r) {
    final changed = _changedFrom(r);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon3D(r.icon, size: 20),
              const SizedBox(width: 8),
              if (r.wide)
                Expanded(child: r.child)
              else ...[
                SizedBox(
                  width: 98,
                  child: Text(r.label, style: const TextStyle(fontSize: 12)),
                ),
                const SizedBox(width: 8),
                Expanded(child: r.child),
              ],
              SizedBox(
                width: 28,
                child: changed && !_busy
                    ? Tooltip(
                        message: 'Back to what the style comes with',
                        child: IconButton(
                          key: ValueKey('zaag-back-${r.label}'),
                          icon: const Icon(
                            FluentIcons.undo,
                            size: 11,
                            color: AppColors.accent,
                          ),
                          onPressed: () => _reset(r),
                        ),
                      )
                    : null,
              ),
            ],
          ),
          if (r.help.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 28, top: 3, right: 28),
              child: Text(
                r.help,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.subtitleText,
                ),
              ),
            ),
        ],
      ),
    );
  }

  _Row _combo<T>(
    String label,
    String icon,
    T value,
    List<T> values,
    String Function(T) text,
    void Function(ZaagOptions o, T v) set, {
    String help = '',
    String? keyName,
    bool on = true,
    String words = '',
  }) => _Row(
    label,
    icon,
    ComboBox<T>(
      isExpanded: true,
      value: value,
      items: [
        for (final v in values)
          ComboBoxItem(
            value: v,
            child: Text(text(v), overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: _busy || !on
          ? null
          : (v) {
              if (v != null) _set((o) => set(o, v));
            },
    ),
    help: help,
    keys: [?keyName],
    words: '${values.map(text).join(' ')} $words',
  );

  _Row _check(
    String label,
    String icon,
    bool value,
    void Function(ZaagOptions o, bool v) set, {
    String help = '',
    String? keyName,
    bool on = true,
  }) {
    final off = _busy || !on;
    return _Row(
      label,
      icon,
      Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: off ? null : () => _set((o) => set(o, !value)),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  color: off ? AppColors.disabledText : null,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          ToggleSwitch(
            checked: value,
            onChanged: off ? null : (v) => _set((o) => set(o, v)),
          ),
        ],
      ),
      wide: true,
      help: help,
      keys: [?keyName],
    );
  }

  /// The slider being dragged from past the limits: it keeps its long scale
  /// until it is let go, or the value would jump under the finger.
  String? _dragged;

  /// A slider over [range]; with "Past the limits", or for a value already
  /// out there, over all of it and in steps of [fine].
  _Row _slider(
    String label,
    String icon,
    double value,
    ZaagRange range,
    String text,
    void Function(ZaagOptions o, double v) set, {
    required double step,
    required double fine,
    String help = '',
    List<String> keys = const [],
    String words = '',
  }) {
    final out = value < range.min - 1e-6 || value > range.max + 1e-6;
    final wide = _z.tuneWide || out || _dragged == label;
    final lo = wide ? range.wideMin : range.min;
    final hi = wide ? range.wideMax : range.max;
    return _Row(
      label,
      icon,
      Row(
        children: [
          Expanded(
            child: Slider(
              min: lo,
              max: hi,
              divisions: ((hi - lo) / (wide ? fine : step)).round(),
              value: value.clamp(lo, hi),
              style: out
                  ? SliderThemeData(
                      activeColor: WidgetStatePropertyAll(_hot),
                      thumbColor: WidgetStatePropertyAll(_hot),
                    )
                  : null,
              onChangeStart: (_) => _dragged = wide ? label : null,
              onChanged: _busy ? null : (v) => _set((o) => set(o, v)),
              onChangeEnd: (_) => setState(() => _dragged = null),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 62,
            child: Text(
              text,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12,
                fontWeight: out ? FontWeight.w700 : null,
                color: out ? _hot : AppColors.subtitleText,
              ),
            ),
          ),
        ],
      ),
      help: help,
      words: words,
      keys: keys,
    );
  }

  static String _db(double v, String zero) {
    if (v.abs() < 0.05) return zero;
    final whole = (v - v.roundToDouble()).abs() < 0.05;
    return '${v > 0 ? '+' : ''}${whole ? v.round() : v.toStringAsFixed(1)} dB';
  }

  /// Every option there is, by what it is about.
  List<_Group> _groups(ZaagOptions o) {
    _now = _base = null;
    // Follow the song plans no structure for the take (no script), so
    // these rows would do nothing: they are off and say why.
    final free = o.structure == Structure.off;
    // With Randomize on, Auto is not one fixed choice: say so.
    final auto = o.randomize == Randomize.off || free
        ? 'Auto'
        : 'Auto (varies each take)';
    final synth = o.kickSource == KickSource.synth;
    final latin = arrangeStyle(o.style) == kLatinStyle;
    // The kicks of a style that has several, and whether the rhythms they
    // come with can play (a pattern or groove the user picked wins).
    final own = o.ownKickOf(o);
    final rhythm = ownRhythmFits(o);
    return [
      _Group('speed', 'Speed', 'gauge', 'How fast the kicks and the song go', [
        _slider(
          'Kick tempo',
          'bolt',
          o.targetBpm,
          kKickBpmRange,
          '${o.targetBpm.round()} BPM',
          // A tempo set by hand replaces the style's range: the kicks stay
          // within 6 % of it.
          (o, v) => o.setKickTempo(v),
          step: 5,
          fine: 1,
          help: kKickBpmRange.isNormal(o.targetBpm)
              ? ''
              : 'Out here the song decides how close it gets: it is never '
                    'stretched so far that it falls apart.',
          keys: const ['targetBpm', 'minBpm', 'maxBpm'],
        ),
        _combo<TempoFeel>(
          'Song tempo',
          'note',
          o.feel,
          TempoFeel.values,
          (f) => f.label,
          (o, v) => o.feel = v,
          help: o.feel.help,
          keyName: 'feel',
        ),
        _combo<TempoRatio>(
          'Kick ratio',
          'spring',
          o.ratio,
          TempoRatio.values,
          (r) => r.label,
          (o, v) => o.ratio = v,
          help:
              '3:2 plays three kicks on every two song beats: it can spare '
              'the song a time-stretch and gives a triplet feel. Best on '
              'songs with light drums or a swing.',
          keyName: 'ratio',
        ),
        _check(
          'Sped up: the pitch rises with the speed (nightcore style)',
          'forward',
          o.pitchWithSpeed,
          (o, v) => o.pitchWithSpeed = v,
          on: o.feel != TempoFeel.keep,
          keyName: 'pitchWithSpeed',
        ),
      ]),
      _Group('levels', 'Loudness', 'faders', 'Kicks, singing and song', [
        _combo<KickPower>(
          'Kick power',
          'bomb',
          o.power,
          KickPower.values,
          (p) => p.label,
          (o, v) => o.power = v,
          help:
              'How much of the stage the kicks take: their level, how far '
              'the song steps back while a long kick growls, and how much '
              'of the growl gives way to the voice.',
          keyName: 'power',
        ),
        _slider(
          'Kick level',
          'subwoofer',
          o.kickDb,
          kKickDbRange,
          _db(o.kickDb, 'balanced'),
          (o, v) => o.kickDb = v,
          step: 1,
          fine: 0.5,
          help:
              'Kick against the song: below 0 the song stays on top, above 0 '
              'the kick leads.',
          keys: const ['kickDb'],
        ),
        _combo<SongPlace>(
          'Music in the drops',
          'note',
          o.songPlace,
          SongPlace.values,
          (v) => v.label,
          (o, v) => o.songPlace = v,
          help:
              'How far the song and its singing stand behind the kicks. '
              'Clear: you hear all of it under them. Up front: nearly as '
              'loud as the kicks. The bass stays with the kicks.',
          keyName: 'songPlace',
          words: 'song vocals voice singing louder quiet',
        ),
        _slider(
          'Vocals',
          'mic',
          o.vocalDb,
          kVocalDbRange,
          _db(o.vocalDb, 'off'),
          (o, v) => o.vocalDb = v,
          step: 1,
          fine: 0.5,
          help:
              'Brings the voice forward under the kicks: lifts the song\'s '
              'vocal range, keeps it out of the ducking and makes room for '
              'it in the kick.${_z.tuneWide ? ' Below 0 it moves back.' : ''}',
          keys: const ['vocalDb'],
        ),
        _slider(
          'Voice boost',
          'megaphone',
          o.vocalAhead,
          kVocalAheadRange,
          o.vocalDb > 0 ? _db(o.vocalAhead, 'off') : 'off',
          (o, v) => o.vocalAhead = v,
          step: 1,
          fine: 0.5,
          help:
              'Zaagify finds where someone sings and plays that voice louder '
              'while the kicks play. The kicks stay as they are.'
              '${o.vocalDb > 0 ? '' : ' Needs Vocals above 0.'}',
          keys: const ['vocalAhead'],
          words: 'vocals singer louder',
        ),
        _combo<VocalPump>(
          'Vocal pump',
          'wave',
          o.vocalPump,
          VocalPump.values,
          (v) => v.label,
          (o, v) => o.vocalPump = v,
          help:
              'The singing goes up and down with the beat: down with each '
              'kick, up before the next.',
          keyName: 'vocalPump',
          words: 'vocals voice singer sidechain',
        ),
        _slider(
          'Ducking',
          'wave',
          o.sidechain,
          kDuckRange,
          '${(o.sidechain * 100).round()}%',
          (o, v) => o.sidechain = v,
          step: 0.05,
          fine: 0.01,
          help: (own?.flavors.any((f) => f.mix.songDuck < 1) ?? false)
              ? 'The song stays level over the kicks of ${styleTitle(o.style)}: up to '
                    '${(kUsualDuck * 100).round()}% only its low end makes room '
                    'for them, from there on the rest dips too.'
              : (own?.flavors.any((f) => f.mix.shapesSong) ?? false)
              ? 'How far the song steps back for the kicks of ${styleTitle(o.style)}. It '
                    'keeps one level all through a drop.'
              : 'How far the song dips under each kick (sidechain pumping).',
          keys: const ['sidechain'],
        ),
        _combo<Pump>(
          'Duck shape',
          'equalizer',
          o.pump,
          Pump.values,
          (p) => p.label,
          (o, v) => o.pump = v,
          keyName: 'pump',
        ),
        _check(
          'Smooth volume: evens out jumps between breaks and drops '
              '(off: as before)',
          'faders',
          o.smoothVolume,
          (o, v) => o.smoothVolume = v,
        ),
      ]),
      _Group('kick', 'Kick sound', 'drum', 'What the kicks are made of', [
        _combo<KickTone>(
          'Kick tone',
          'knob',
          o.tone,
          KickTone.values,
          (t) => t.label,
          (o, v) => o.tone = v,
          keyName: 'tone',
        ),
        _combo<KickKind>(
          'Kick type',
          'drum',
          o.kicks,
          KickKind.values,
          (k) => k.label,
          (o, v) => o.kicks = v,
          keyName: 'kicks',
        ),
        _combo<KickSource>(
          'Kicks from',
          'folder',
          o.kickSource,
          KickSource.values,
          (s) => s.label,
          (o, v) => o.kickSource = v,
          help: o.growls && !synth
              ? 'The growl picked under Latin kick is always synthesized; the '
                    'recorded kicks are left out while it is picked.'
              : o.kickSource.help,
        ),
        if (synth) ...[
          _combo<KickEngine>(
            'Kick engine',
            'chip',
            o.kickEngine,
            KickEngine.values,
            (s) => s.label,
            (o, v) => o.kickEngine = v,
            help: o.kickEngine.help,
          ),
          if (o.kickEngine.third) ...[
            _combo<KickSound3>(
              'Kick sound',
              'speaker',
              o.kickSound,
              KickSound3.values,
              (s) => s.label,
              (o, v) => o.kickSound = v,
              help: o.kickSound.help,
            ),
            // (A kick of the user's is one: there is nothing to pick.)
            if (own != null && refOfStyle(o.style) == null) ...[
              _flavorRow(o, own),
              _check(
                'The kick\'s own rhythm',
                'pads',
                o.flavorRhythm,
                (o, v) => o.flavorRhythm = v,
                on: rhythm,
                help: rhythm
                    ? 'Every kick comes with rhythms made for it. Off: the '
                          'kick pattern under Rhythm plays.'
                    : 'You picked a pattern, a groove or chops of your own '
                          'under Rhythm: they play.',
                keyName: 'flavorRhythm',
              ),
            ],
            _combo<KickFinish>(
              'Kick finish',
              'gem',
              o.kickFinish,
              KickFinish.values,
              (s) => s.label,
              (o, v) => o.kickFinish = v,
              help: o.kickFinish.help,
            ),
            if (o.kickFinish == KickFinish.studio)
              _combo<KickVowel>(
                'Kick vowel',
                'speech',
                o.kickVowel,
                KickVowel.values,
                (s) => s.label,
                (o, v) => o.kickVowel = v,
                help: o.kickVowel.help,
              ),
            _check(
              'Screech layer (the note four octaves up, over every kick)',
              'saw',
              o.screech,
              (o, v) => o.screech = v,
            ),
          ],
        ],
        if (latin) ...[
          _combo<LatinVoice>(
            'Latin kick',
            'maracas',
            o.latinVoice,
            const [
              LatinVoice.original,
              LatinVoice.long,
              LatinVoice.longHard,
              LatinVoice.motor,
              LatinVoice.swing,
              LatinVoice.snarl,
              LatinVoice.rotate,
            ],
            (s) => s.label,
            (o, v) => o.latinVoice = v,
            help: o.latinVoice.help,
            keyName: 'latinVoice',
          ),
          if (o.style == kLatinStyle)
            _check(
              'Latin phrases: three steady bars, then an answer, a new kick '
                  'every phrase, louder drops (off: as before)',
              'maracas',
              o.latinPhrases,
              (o, v) => o.latinPhrases = v,
            ),
          if (o.growls) ...[
            _combo<GrowlEngine>(
              'Growl',
              'flame',
              o.growlEngine,
              GrowlEngine.values,
              (s) => s.label,
              (o, v) => o.growlEngine = v,
              help: o.growlEngine.help,
            ),
            if (o.growlEngine == GrowlEngine.v2)
              _combo<GrowlBass>(
                'Growl bass',
                'subwoofer',
                o.growlBass,
                GrowlBass.values,
                (s) => s.label,
                (o, v) => o.growlBass = v,
                help: o.growlBass.help,
              ),
          ],
        ],
        _combo<KickVariety>(
          'Kick variety',
          'swap',
          o.variety,
          KickVariety.values,
          (v) => v.label,
          (o, v) => o.variety = v,
          help: own != null
              ? own.plans.isNotEmpty
                    ? 'The kick order decides which sounds play. This decides '
                          'how much each one changes in between.'
                    : o.variety == KickVariety.one
                    ? 'One kick from start to end.'
                    : 'Other drops may play another kick of the style, or '
                          'the same one a little different.'
              : _z.kickChoice == 'auto'
              ? 'With Auto, up to 3 kicks that suit the song\'s key '
                    'take turns.'
              : 'Choose Auto as the kick to switch between kicks.',
          keyName: 'variety',
        ),
        _check(
          'Sine sub under the kick (full low end from the hit on, for slow '
              'kicks)',
          'subwoofer',
          o.kickSub,
          (o, v) => o.kickSub = v,
          keyName: 'kickSub',
        ),
      ]),
      _Group('long', 'Long kicks', 'saw', 'Kicks that hold one long note', [
        _combo<LongKicks>(
          'Long kicks',
          'saw',
          o.longKicks,
          LongKicks.values,
          (l) => l != LongKicks.auto
              ? l.label
              : 'Auto (${AutoLong.says(o, _z.styleMix)})',
          (o, v) => o.longKicks = v,
          help:
              'Kicks that hold one long note: two bars of the style\'s kicks, '
              'then two held, through a drop (Long zaag holds nearly all of '
              'it). ${AutoLong.help(o, _z.styleMix)} In the editor any kick '
              'can be made longer.',
          keyName: 'longKicks',
        ),
        _combo<HighZaag>(
          'High notes',
          'star',
          o.highZaag,
          HighZaag.values,
          (h) => h.label,
          (o, v) => o.highZaag = v,
          help: o.style == kHighStyle
              ? '$kHighStyle always holds its long kicks high. This is for '
                    'the other styles, and for the ones you mix in.'
              : o.highZaag != HighZaag.off && o.tone == KickTone.muffled
              ? 'Muffled kicks hold no high notes.'
              : o.highZaag.help,
        ),
        _combo<LongSound>(
          'Long kick sound',
          'speaker',
          o.longSound,
          LongSound.values,
          (s) => s.label,
          (o, v) => o.longSound = v,
          help:
              '${o.longSound.help} The four synthesized sounds are made for '
              'each kick\'s own note, length and tempo: one punch at the '
              'start, then a growl that opens on every kick beat.'
              '${(o.ownKickOf(o)?.longHolds ?? false) ? ' ${styleTitle(o.style)} always '
                        'holds its own kick: this is for the long kicks that '
                        'are added to it.' : ''}'
              '${o.style == kHighStyle
                  ? ' $kHighStyle\'s long kicks that sing have a sound of '
                        'their own: this is for its others.'
                  : o.highNotes == HighZaag.lots && o.tone != KickTone.muffled
                  ? ' With High notes on A lot nearly every long kick has the '
                        'high zaag\'s sound: pick At phrase ends, Sometimes or '
                        'Off there to hear this one.'
                  : o.highZaag != HighZaag.off && o.tone != KickTone.muffled
                  ? ' Long kicks that sing high (see High notes) have a sound '
                        'of their own.'
                  : ''}',
        ),
        _combo<HoldMix>(
          'Long kick mix',
          'faders',
          o.holdMix,
          HoldMix.values,
          (m) => m.label,
          (o, v) => o.holdMix = v,
          help: o.holdMix.help,
        ),
        _combo<LongKrach>(
          'KRACH kicks',
          'bolt',
          o.longKrach,
          // (What comes with the app first.)
          const [LongKrach.driven, LongKrach.rough],
          (k) => k.label,
          (o, v) => o.longKrach = v,
          help: o.longKrach.help,
          words: 'krach static buzz driven rough',
        ),
        _check(
          'New Frenchcore kicks: a hard knock and a rough bass that bounces '
              'in between (off: the one from before)',
          'rocket',
          o.ownFrench,
          (o, v) => o.ownFrench = v,
        ),
        _check(
          'New Hardstyle sounds: the Swell kick and the big leads '
              '(off: as before)',
          'rocket',
          o.newHard,
          (o, v) => o.newHard = v,
        ),
        _check(
          'New Mix up kick: the nasal Snarl, in an order of its own '
              '(off: as before)',
          'rocket',
          o.newMixUp,
          (o, v) => o.newMixUp = v,
        ),
        _check(
          'New Uptempo kicks: Riser and Bites, beside the other six '
              '(off: as before)',
          'rocket',
          o.newUptempo,
          (o, v) => o.newUptempo = v,
        ),
        _check(
          'More for Uptempo: Howl, Stutter, Ripper and Plunge, another kick '
              'every eight bars, two leads (off: as before)',
          'rocket',
          o.moreUptempo,
          (o, v) => o.moreUptempo = v,
        ),
        _check(
          'Short breaks in long Uptempo drops (off: as before)',
          'rocket',
          o.shortBreaks,
          (o, v) => o.shortBreaks = v,
        ),
      ]),
      _Group('rhythm', 'Rhythm', 'pads', 'When the kicks hit', [
        _combo<KickPattern>(
          'Kick pattern',
          'pads',
          o.pattern,
          KickPattern.values,
          (p) => p.label,
          (o, v) => o.pattern = v,
          help: rhythm && o.flavorRhythm
              ? 'Now the kick plays its own rhythm. Pick another pattern to '
                    'change that, or switch it off under Kick sound.'
              : '',
          keyName: 'pattern',
        ),
        _combo<Groove>(
          'Groove',
          'spring',
          o.groove,
          Groove.values,
          (g) => g.label,
          (o, v) => o.groove = v,
          help:
              'How strictly the kicks follow the beat. Every groove keeps '
              'the 1 of each phrase, plays phrase ends and a drop\'s last '
              'bar plain, so drops, stops and builds still line up. '
              'Off-beat grooves work on Straight, Double kick and Rolling '
              'patterns.',
          keyName: 'groove',
        ),
        _combo<ShortKicks>(
          'Short kicks',
          'target',
          o.shortKicks,
          ShortKicks.values,
          (l) => l.label,
          (o, v) => o.shortKicks = v,
          help: o.shortKicks.help,
        ),
        _combo<Fills>(
          'Fills',
          'bolt',
          o.fills,
          Fills.values,
          (f) => f.label,
          (o, v) => o.fills = v,
          help:
              'Cuts, pickups, double-time rolls and off-beat pushes at the '
              'end of a phrase, so the kick line breathes. Latin chops: a '
              'chop bar every 4th bar, beat-4 rolls and gated stutters '
              'between.',
          keyName: 'fills',
        ),
        _combo<Pauses>(
          'Pauses',
          'stop',
          o.pauses,
          Pauses.values,
          (p) => p.label,
          (o, v) => o.pauses = v,
          help:
              'The kicks stop for a beat or two at phrase ends and at the '
              'end of each drop while the song plays on. With a Structure '
              'the song goes silent only in the gap before each drop '
              '(longer before the last).',
          keyName: 'pauses',
        ),
        _combo<KickChops>(
          'Kick chops',
          'hammer',
          o.kickChops,
          KickChops.values,
          (h) => h.label,
          (o, v) => o.kickChops = v,
          help: o.kickChops.help,
        ),
      ]),
      _Group('surprises', 'Surprises', 'dice', 'How much changes along the way', [
        _combo<Variation>(
          'Variation',
          'sparkles',
          o.variation,
          Variation.values,
          (v) => v.label,
          (o, v) => o.variation = v,
          help:
              'Riffs (the kick jumps to the fifth and octave), groove '
              'switches every 8 bars, more fill types and a filter build '
              'into every drop.',
          keyName: 'variation',
        ),
        _combo<Randomize>(
          'Randomize',
          'dice',
          o.randomize,
          Randomize.values,
          (r) => r.label,
          (o, v) => o.randomize = v,
          on: !free,
          help: free
              ? 'Needs a Structure other than Follow the song.'
              : 'How much each take changes the structure: how the intro '
                    'and each drop start, the builds, where and how often '
                    'the kicks stop or chop, fills and switches. Off keeps '
                    'the same structure every take (Redo still brings new '
                    'riffs, fills and kicks).',
          keyName: 'randomize',
        ),
        _combo<DropMoves>(
          'Drop moves',
          'gamepad',
          o.dropMoves,
          DropMoves.values,
          (m) => m.label,
          (o, v) => o.dropMoves = v,
          help: o.dropMoves.help,
        ),
        _combo<StepUp>(
          'Step-up',
          'rocket',
          o.stepUp,
          StepUp.values,
          (m) => m.label,
          (o, v) => o.stepUp = v,
          help:
              '${o.stepUp.help} From drop to drop the synthesized kick also '
              'gets louder in the mids and brighter.',
        ),
        _combo<ExtraGallops>(
          'Extra gallops',
          'spring',
          o.extraGallops,
          ExtraGallops.values,
          (g) => g.label,
          (o, v) => o.extraGallops = v,
          help:
              extrasNote(o, _z.styleMix) ??
              'The rolling gallop and the stutter roll turn up in more styles.',
          words: 'rolling stutter row fast kicks',
        ),
        _check(
          'Rolling gallop',
          'star',
          o.extraFav,
          (o, v) => o.extraFav = v,
          on: o.extraGallops != ExtraGallops.off,
        ),
        _check(
          'Stutter roll',
          'bolt',
          o.extraRow,
          (o, v) => o.extraRow = v,
          on: o.extraGallops != ExtraGallops.off,
        ),
        _check(
          'Switch up: each drop a different kick style (rolls, muffled, '
              'heavy), shuffled each take',
          'swap',
          o.switchUp,
          (o, v) => o.switchUp = v,
          keyName: 'switchUp',
        ),
      ]),
      _Group('plan', 'Arrangement', 'layers', 'The parts of the song', [
        _combo<KickAmount>(
          'Kicks in',
          'target',
          o.amount,
          KickAmount.values,
          (a) => switch (a) {
            KickAmount.drops => 'Drops only (the biggest parts)',
            KickAmount.auto => 'Auto (drops and loud parts)',
            KickAmount.whole => 'Whole song',
          },
          (o, v) => o.amount = v,
          keyName: 'amount',
        ),
        _combo<SongShape>(
          'Song parts',
          'swap',
          o.shape,
          SongShape.values,
          (s) => s.label,
          (o, v) => o.shape = v,
          on: !o.djMode,
          help: o.djMode
              ? 'DJ mode goes by the 8-bar phrases of the song.'
              : o.shape.help,
        ),
        _check(
          'Careful listening: starts between sung lines, '
              'kicks closer to the chords',
          'headphones',
          o.closer,
          (o, v) => o
            ..closer = v
            ..beatCare = v,
        ),
        _combo<Structure>(
          'Structure',
          'layers',
          o.structure,
          Structure.values,
          (s) => s.label,
          (o, v) => o.structure = v,
          help:
              'The start stays quiet and filtered and builds into the first '
              'drop; long kick parts get kickless breaks (the song\'s own '
              'quiet parts first).'
              '${free ? ' The next six need a Structure other than Follow the song.' : ''}',
          keyName: 'structure',
        ),
        _combo<IntroStyle>(
          'Intro',
          'play',
          o.intro,
          IntroStyle.values,
          (i) => i == IntroStyle.auto ? auto : i.label,
          (o, v) => o.intro = v,
          on: !free,
          keyName: 'intro',
        ),
        _combo<DropOpen>(
          'First drop',
          'bomb',
          o.opener,
          DropOpen.values,
          (d) => d == DropOpen.auto ? auto : d.label,
          (o, v) => o.opener = v,
          on: !free,
          keyName: 'opener',
        ),
        _combo<BuildStyle>(
          'Build kind',
          'rocket',
          o.buildStyle,
          // "No build" is the Kick roll switch's.
          [
            for (final b in BuildStyle.values)
              if (b != BuildStyle.none) b,
          ],
          (b) => b == BuildStyle.auto ? auto : b.label,
          (o, v) => o.buildStyle = v,
          on: !free && o.builds,
          help:
              'The build into every drop. The editor can still pick one per '
              'drop.',
          keyName: 'buildStyle',
        ),
        _combo<DropLength>(
          'Drop length',
          'gauge',
          o.dropLen,
          DropLength.values,
          (d) => d.label,
          (o, v) => o.dropLen = v,
          on: !free,
          keyName: 'dropLen',
        ),
        _combo<BreakLength>(
          'Break length',
          'moon',
          o.breakLen,
          BreakLength.values,
          (b) => b.label,
          (o, v) => o.breakLen = v,
          on: !free,
          keyName: 'breakLen',
        ),
        _combo<StopAmount>(
          'Stops and chops',
          'stop',
          o.stopAmount,
          StopAmount.values,
          (s) => s == StopAmount.auto ? auto : s.label,
          (o, v) => o.stopAmount = v,
          on:
              !free &&
              o.pauses != Pauses.off &&
              !latinChopsOnly(o, _z.styleMix, widget.edited),
          help:
              'How often the kicks stop or chop inside a drop. Auto lets each '
              'take decide. Latin chops chop every 4th bar by themselves and '
              'take no stops.',
          keyName: 'stopAmount',
        ),
        _check(
          'Kick roll before each drop',
          'drum',
          o.builds,
          (o, v) => o.builds = v,
          keyName: 'builds',
        ),
        _check(
          'Stop right before each drop',
          'warning',
          o.dropStops,
          (o, v) => o.dropStops = v,
          keyName: 'dropStops',
        ),
        _combo<Landing>(
          'Landing',
          'cloud',
          o.landing,
          Landing.values,
          (l) => l.label,
          (o, v) => o.landing = v,
          help: o.landing.help,
        ),
        _combo<Ending>(
          'Ending',
          'power',
          o.ending,
          Ending.values,
          (e) => e.label,
          (o, v) => o.ending = v,
          keyName: 'ending',
        ),
        _check(
          'DJ mode',
          'vinyl',
          o.djMode,
          (o, v) => o.djMode = v,
          help:
              'Mixes the edit the way a DJ would: every part lands on the '
              'song\'s 8-bar phrases, drops last 16 or 32 bars, and breaks '
              'sit between them. Works with every kick tune and Remix parts.',
          keyName: 'djMode',
        ),
        if (o.djMode)
          _check(
            'Mixable intro and outro',
            'headphones',
            o.djIntro,
            (o, v) => o.djIntro = v,
            help:
                'Adds 16 or 32 bars of kicks at the start and end, so the '
                'edit mixes into a DJ set.',
            keyName: 'djIntro',
          ),
      ]),
      _Group('tune', 'Tune and melodies', 'note', 'The notes that play', [
        _combo<KickMelody>(
          'Kick tune',
          'note',
          o.melody,
          KickMelody.values,
          (m) => m.label,
          (o, v) => o.melody = v,
          help: o.melody.help,
        ),
        if (o.melody == KickMelody.remix)
          _combo<RemixFlavor>(
            'Remix flavour',
            'drop',
            o.remixFlavor,
            RemixFlavor.values,
            (f) => f.label,
            (o, v) => o.remixFlavor = v,
            help: o.remixFlavor.help,
          ),
        _check(
          'Kick follows the chords (re-pitched to each bar\'s bass note)',
          'wave',
          o.followChords,
          (o, v) => o.followChords = v,
          on: o.melody == KickMelody.song,
          keyName: 'followChords',
        ),
        _check(
          'Remix parts',
          'sparkles',
          o.remixParts,
          (o, v) => o.remixParts = v,
          help:
              'Adds chops of the song\'s own voice or melody and new synth '
              'parts in its key, like a real remix.',
          keyName: 'remixParts',
        ),
        if (o.remixParts) ...[
          _Row(
            'Melody sound',
            'keyboard',
            _melodySound(o),
            help:
                '${o.remixSound.help} '
                'The synth that plays the added melody notes. In the editor '
                'you can change it per part or per note, and move, add or '
                'remove the notes.',
            keys: const ['remixSound'],
          ),
          _combo<MelodyWriting>(
            'Melody notes',
            'pencil',
            o.melodyWriting,
            MelodyWriting.values,
            (w) => w.label,
            (o, v) => o.melodyWriting = v,
            help: o.melodyWriting.help,
          ),
          _combo<SynthTone>(
            'Synth sound',
            'planet',
            o.synthTone,
            SynthTone.values,
            (t) => t.label,
            (o, v) => o.synthTone = v,
            help: o.synthTone.help,
            keyName: 'synthTone',
          ),
        ],
      ]),
      _Group('drums', 'Drums', 'maracas', 'What plays between the kicks', [
        _combo<Percussion>(
          'Percussion',
          'maracas',
          o.perc,
          Percussion.menu,
          (p) => p.label,
          (o, v) => o.perc = v,
          help: _percHelp(o),
          keyName: 'perc',
        ),
        if (o.perc != Percussion.off)
          _slider(
            'Perc level',
            'faders',
            o.percDb,
            kPercDbRange,
            _db(o.percDb, 'balanced'),
            (o, v) => o.percDb = v,
            step: 1,
            fine: 0.5,
            keys: const ['percDb'],
          ),
      ]),
    ];
  }

  /// The kick of a style that has several, or the order a drop goes through
  /// them in.
  _Row _flavorRow(ZaagOptions o, OwnKick own) {
    final list = own.choices;
    final now = list.firstWhere(
      (c) => c.id == o.kickFlavor,
      orElse: () => list.first,
    );
    return _combo<String>(
      own.plans.isEmpty ? 'Kick flavor' : 'Kick order',
      own.plans.isEmpty ? 'flame' : 'layers',
      now.id,
      [for (final c in list) c.id],
      (id) => list.firstWhere((c) => c.id == id).label,
      (o, v) => o.kickFlavor = v,
      help: now.help,
      keyName: 'kickFlavor',
    );
  }

  String _percHelp(ZaagOptions o) {
    final kit = o.percKit;
    if (kit == Percussion.off) {
      return 'No percussion. The style kit adds drums that fit the style and '
          'play with the kicks.';
    }
    final name = switch (kit) {
      Percussion.dembow => 'dembow',
      Percussion.full => 'dembow full',
      _ => kit.label.split(':').first,
    };
    return [
      if (o.perc == Percussion.style) 'This style plays the $name kit.',
      kit.latin
          ? 'A latin layer between the kicks: a reggaeton snare on the '
                '16ths around the beats, coming up where the kicks stop.'
          : kit == Percussion.industrial
          ? o.perc == Percussion.style
                ? 'Machine sounds between the kicks: a hiss, with steam where a '
                      'drop comes in and clinks up each build. An anvil and '
                      'clinks join in where the kicks are not ringing metal '
                      'themselves. Pick the Industrial kit by name to have '
                      'them with every kick.'
                : 'Machine sounds between the kicks: an anvil, clinks and a '
                      'hiss, with steam where a drop comes in and clinks up '
                      'each build.'
          : 'Drums that play with the kicks and stop with them, a '
                'crash where a drop comes in and a snare roll up each '
                'build.',
      'Quieter over a song that already has them. Perc level also '
          'sets it for a drop the editor gives percussion.',
    ].join(' ');
  }
}

/// How many of [n] picture tiles go in a row [width] wide: all of them, or
/// as many rows as it takes with about the same number in each.
int tileColumns(int n, double width) {
  final most = math.max(2, (width + 7) ~/ 97);
  return n <= most ? math.max(1, n) : (n / (n / most).ceil()).ceil();
}

/// Whether the rhythms of a kick can play with these settings: only where
/// the pattern and the groove are still the style's.
bool ownRhythmFits(ZaagOptions o) {
  final own = o.ownKickOf(o);
  return own != null &&
      o.pattern == ownPattern(own.voice) &&
      o.groove == Groove.onBeat &&
      o.fills != Fills.phrase;
}

class _Group {
  final String id, title, icon, help;
  final List<_Row> rows;
  const _Group(this.id, this.title, this.icon, this.help, this.rows);
}

class _Row {
  final String label, icon, help;

  /// The names of its options in the saved settings, for "back to the
  /// style's" (none: no style sets it).
  final List<String> keys;

  /// Its control has the label itself.
  final bool wide;

  /// More words it is found by.
  final String words;
  final Widget child;
  const _Row(
    this.label,
    this.icon,
    this.child, {
    this.help = '',
    this.keys = const [],
    this.wide = false,
    this.words = '',
  });

  bool says(String word, String group) =>
      '$group $label $help $words'.toLowerCase().contains(word);
}

/// A button of our own as one thing to a screen reader: its name, and
/// whether it is on or open.
class _OneButton extends StatelessWidget {
  final bool? selected, expanded;
  final Widget child;
  const _OneButton({this.selected, this.expanded, required this.child});

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      button: true,
      selected: selected,
      expanded: expanded,
      child: child,
    ),
  );
}

/// A big button with a picture: one answer of a question.
class PictureTile extends StatelessWidget {
  final String label;
  final String icon;
  final String help;
  final Color tint;
  final bool on;
  final bool big;
  final VoidCallback? onPressed;
  const PictureTile({
    super.key,
    required this.label,
    required this.icon,
    required this.help,
    required this.tint,
    required this.on,
    required this.onPressed,
    this.big = false,
  });

  @override
  Widget build(BuildContext context) {
    final works = onPressed != null;
    final size = big ? 42.0 : 34.0;
    return Tooltip(
      message: help,
      child: _OneButton(
        selected: on,
        child: Bouncy(
          enabled: works,
          child: HoverButton(
            onPressed: onPressed,
            builder: (context, states) => FocusBorder(
              focused: states.isFocused,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 150),
                opacity: works || on ? 1 : .4,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  padding: const EdgeInsets.fromLTRB(4, 9, 4, 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: on
                          ? [
                              tint.withValues(alpha: .85),
                              tint.withValues(alpha: .5),
                            ]
                          : [
                              Color(states.isHovered ? 0x2EFFFFFF : 0x17FFFFFF),
                              Color(states.isHovered ? 0x1FFFFFFF : 0x0DFFFFFF),
                            ],
                    ),
                    border: Border.all(
                      color: on
                          ? const Color(0xE6FFFFFF)
                          : const Color(0x1FFFFFFF),
                      width: on ? 2 : 1,
                    ),
                    boxShadow: [
                      if (on)
                        BoxShadow(
                          color: tint.withValues(alpha: .4),
                          blurRadius: 14,
                          offset: const Offset(0, 3),
                        ),
                    ],
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AnimatedScale(
                        scale: on ? 1.12 : 1,
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutBack,
                        child: Icon3D(icon, size: size),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        label,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: big ? 13 : 12,
                          height: 1.15,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                          color: AppColors.enabledText,
                        ),
                      ),
                    ],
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

/// Bounces its child on every beat of [bpm] (null: still).
class OnTheBeat extends StatefulWidget {
  final double? bpm;
  final Widget child;
  const OnTheBeat({super.key, required this.bpm, required this.child});

  @override
  State<OnTheBeat> createState() => _OnTheBeatState();
}

class _OnTheBeatState extends State<OnTheBeat>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this);

  void _sync() {
    final bpm = widget.bpm;
    if (bpm == null || MediaQuery.disableAnimationsOf(context)) {
      if (_c.isAnimating) _c.stop();
      _c.value = 1;
      return;
    }
    final beat = Duration(microseconds: (60e6 / bpm).round());
    if (_c.isAnimating && _c.duration == beat) return;
    _c
      ..duration = beat
      ..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(OnTheBeat old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _c,
    builder: (_, child) => Transform.scale(
      scale: 1 + .22 * math.pow(1 - _c.value, 2).toDouble(),
      child: child,
    ),
    child: widget.child,
  );
}

/// The style summary's words for the arrangement options ('a new structure
/// each take', 'kick tease intro', 'long roll builds', 'short drops', …);
/// nothing for the defaults of Randomize off and auto. Nothing at all with
/// Structure off (the take then has no script: the options do nothing),
/// no build kind without builds and no stops without pauses or where every
/// part plays the Latin chops ([latinChopsOnly], with the styles [mix]
/// mixes in and the editor's [edited] parts). Drop and break lengths are
/// said as they come out (Tight's Auto is short), once.
List<String> arrangementSummary(
  ZaagOptions o, [
  List<String> mix = const [],
  Iterable<BlockEdit> edited = const [],
]) {
  if (o.structure == Structure.off) return const [];
  final tight = o.structure == Structure.tight;
  String? size(bool short, bool long) => short
      ? 'short'
      : long
      ? 'long'
      : null;
  final drops = size(
    o.dropLen == DropLength.short || tight && o.dropLen == DropLength.auto,
    o.dropLen == DropLength.long,
  );
  final breaks = size(
    o.breakLen == BreakLength.short || tight && o.breakLen == BreakLength.auto,
    o.breakLen == BreakLength.long,
  );
  final stops = o.pauses != Pauses.off && !latinChopsOnly(o, mix, edited);
  return [
    if (o.randomize == Randomize.some) 'a new structure each take',
    if (o.randomize == Randomize.lots) 'bold new structures each take',
    if (o.intro == IntroStyle.clean) 'clean intro',
    if (o.intro == IntroStyle.kicks) 'kick tease intro',
    if (o.intro == IntroStyle.openEarly) 'early-opening intro',
    if (o.opener != DropOpen.auto)
      'first drop: ${switch (o.opener) {
        DropOpen.mutedBass => 'bass muted first',
        DropOpen.filtered => 'filtered start',
        DropOpen.kickSolo => 'kicks alone first',
        DropOpen.halfTime => 'half-time start',
        _ => 'straight in',
      }}',
    // The labels say "build" or "(2 bars)" themselves: short words here.
    if (o.builds && o.buildStyle != BuildStyle.auto)
      '${switch (o.buildStyle) {
        BuildStyle.short => 'short roll',
        BuildStyle.long => 'long roll',
        BuildStyle.climb => 'climbing',
        BuildStyle.halfTime => 'half-time',
        BuildStyle.dive => 'dive',
        BuildStyle.beatRoll => '1-beat roll',
        BuildStyle.bassCut => 'bass-cut',
        BuildStyle.rollCut => 'roll and bass-cut',
        _ => 'roll',
      }} builds',
    if (drops != null && drops == breaks)
      '$drops drops and breaks'
    else ...[
      if (drops != null) '$drops drops',
      if (breaks != null) '$breaks breaks',
    ],
    if (stops && o.stopAmount == StopAmount.fewer) 'fewer stops',
    if (stops && o.stopAmount == StopAmount.more) 'more stops',
    if (o.longKicks == LongKicks.off && o.randomize != Randomize.off)
      (o.ownKickOf(o)?.longHolds ?? false)
          ? 'no added long kicks'
          : 'no long kicks',
  ];
}

/// Whether every kick part plays the Latin chops program: the main style,
/// each style [mix] mixes in (Switch-up off: its own parts play fills) and
/// each part the editor gives other fills or another style ([edited]: the
/// editor's blocks; a style it can't tell counts as one with stops).
/// Those parts chop every 4th bar themselves and take no stops, so Stops
/// and chops has nothing to change.
bool latinChopsOnly(
  ZaagOptions o, [
  List<String> mix = const [],
  Iterable<BlockEdit> edited = const [],
]) {
  bool phrase(String name, {required bool unknown}) {
    if (name == o.style) return o.fills == Fills.phrase;
    final p = presetNamed(name);
    if (p == null) return unknown;
    final x = ZaagOptions();
    p.apply(x);
    return x.fills == Fills.phrase;
  }

  return o.fills == Fills.phrase &&
      !o.switchUp &&
      mix.every((n) => phrase(n, unknown: true)) &&
      edited.every(
        (b) => b.fills != null
            ? b.fills == Fills.phrase
            : b.style == null || phrase(b.style!, unknown: false),
      );
}

/// The settings in one sentence, under Advanced.
String zaagSummary(ZaagService z, Iterable<BlockEdit> edited) {
  final o = z.options;
  final own = o.ownKickOf(o);
  final amount = switch (o.amount) {
    KickAmount.drops => 'kicks in the drops',
    KickAmount.auto => 'kicks in the drops and loud parts',
    KickAmount.whole when o.structure != Structure.off =>
      'kicks through most of the song',
    KickAmount.whole => 'kicks through the whole song',
  };
  final speed = switch (o.feel) {
    TempoFeel.keep => 'song keeps its speed',
    _ when o.pitchWithSpeed => 'song sped up (pitch rises)',
    TempoFeel.half => 'song at half-time',
    TempoFeel.full => 'song sped up to kick tempo',
    TempoFeel.auto => 'song at full or half speed',
    TempoFeel.faster => 'song sped up',
  };
  final extras = [
    // Tight's short drops and breaks are in the arrangement's words.
    if (o.structure != Structure.off)
      o.structure == Structure.tight ? 'quiet intro' : 'quiet intro and breaks',
    ...arrangementSummary(o, z.styleMix, edited),
    if (o.longKicks == LongKicks.always ||
        o.longKicks == LongKicks.auto &&
            AutoLong.of(o, z.styleMix) == AutoLong.drops)
      'long kicks in every drop',
    if (o.switchUp) 'a new kick style each drop',
    ?switch (o.designs) {
      final u? when u.mode == DesignMode.gallop =>
        'the gallop of "${styleTitle(ownStyleName(u.ref))}"',
      _ => null,
    },
    if (o.extraGallops != ExtraGallops.off && extrasNote(o, z.styleMix) == null)
      'extra gallops ${o.extraGallops.label.toLowerCase()}',
    if (o.pauses != Pauses.off)
      switch (o.pauses) {
        Pauses.lots => 'lots of stops',
        Pauses.chops => 'chops, dives and pickups',
        _ => 'stops',
      },
    if (own != null && own.has(o.kickFlavor))
      '${own.plans.isEmpty ? 'the' : 'the kick order'} '
          '"${flavorLabel(o.style, o.kickFlavor)}"'
          '${own.plans.isEmpty ? ' kick' : ''}',
    if (o.tone != KickTone.open)
      o.tone == KickTone.dark ? 'dark kicks' : 'muffled kicks',
    if (o.flavorRhythm && ownRhythmFits(o))
      'the kick\'s own rhythm'
    else if (o.pattern != KickPattern.straight)
      switch (o.pattern) {
        KickPattern.halfTime => 'half-time kicks',
        KickPattern.dembow => 'dembow kicks',
        KickPattern.gallop => 'double kicks',
        KickPattern.roll => 'rolling 16th kicks',
        KickPattern.tekk => 'a hardtekk beat over four bars',
        KickPattern.tekkBounce => 'a bouncing tekk beat over four bars',
        _ => 'bouncing kicks',
      },
    if (o.groove != Groove.onBeat)
      switch (o.groove) {
        Groove.syncopated => 'syncopated kicks',
        Groove.broken => 'broken kicks',
        _ => '3-over-4 kicks',
      },
    if (o.percKit != Percussion.off)
      switch (o.percKit) {
        Percussion.full => 'latin percussion between the kicks',
        Percussion.dembow => 'dembow snare between the kicks',
        Percussion.frenchcore => 'snares and hats',
        Percussion.uptempo => 'claps and ride',
        Percussion.studio => 'recorded snare, hats and toms',
        Percussion.metal => 'recorded rimshots and ride',
        Percussion.industrial =>
          o.perc == Percussion.style
              ? 'machine hiss and steam'
              : 'anvil, clinks and hiss',
        _ => 'claps and hats',
      },
    if (o.ratio != TempoRatio.classic)
      o.ratio == TempoRatio.related
          ? 'kicks at 3:2 when it fits'
          : 'kicks at 3:2',
    ?switch (o.melody) {
      KickMelody.song => o.followChords ? 'kick follows the chords' : null,
      KickMelody.own => 'kicks play their own melody',
      KickMelody.low => 'kicks stay on one note and move now and then',
      KickMelody.remix => 'kicks play the song\'s bass line, remixed',
    },
    ?switch (o.power) {
      KickPower.soft => 'soft kicks',
      KickPower.balanced => null,
      KickPower.front => 'loud kicks',
      KickPower.max => 'kicks at full power',
    },
    if (o.variety != KickVariety.one) 'kick switching',
    if (o.fills != Fills.off)
      o.fills == Fills.phrase ? 'latin chops every 4th bar' : 'fills',
    if (o.builds) 'rolls',
    if (o.dropStops) 'drop stops',
    if (o.ending != Ending.natural)
      switch (o.ending) {
        Ending.fade => 'fade-out ending',
        Ending.lastKick => 'ends on one last kick',
        _ => 'tape-stop ending',
      },
  ];
  return '${styleDisplay(z.styleState)}: '
      '${o.targetBpm.round()} BPM, $speed, $amount'
      '${extras.isEmpty ? '' : ', ${extras.join(', ')}'}.';
}
