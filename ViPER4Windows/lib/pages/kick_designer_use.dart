import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:viper4windows/pages/kick_designer_dock.dart'
    show DesignerSwitch;
import 'package:viper4windows/pages/kick_designer_model.dart';
import 'package:viper4windows/pages/kick_designer_side.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_registry.dart'
    show styleTitle;
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

// "Use it in my mix": what the user made goes to the Zaagify page.

/// The ways a kick or a collection gets into an edit.
enum KickUseWay {
  only('drum', 'Only this', 'Every kick in the song'),
  join('layers', 'With other styles', 'They take turns'),
  part('steps', 'Just one part', 'You pick the part'),
  one('target', 'Just one kick', 'You pick it in the editor'),
  gallop('wave', 'Only the gallop', 'The other kicks keep their sound');

  final String icon, label, more;
  const KickUseWay(this.icon, this.label, this.more);

  /// Whether the editor does the rest.
  bool get inEditor => this == part || this == one;
}

/// What the user chose in the dialog, for the Zaagify page.
class KickUse {
  final KickUseWay way;

  /// The kick or the collection with full copies. Its mode is set for [only],
  /// [join] and [gallop]; null where the editor does the rest.
  ///
  /// [only]: KickUseWay.only
  final DesignUse use;

  /// What the user calls it, and the styles it takes turns with
  /// ([KickUseWay.join]).
  final String name;
  final List<String> styles;
  const KickUse(this.way, this.use, this.name, {this.styles = const []});
}

/// The styles it can take turns with.
const kUseStyles = [
  'KRACH',
  'Terror',
  'Uptempo',
  'Hardstyle',
  'Frenchcore',
  'Industrial',
  'Mix up',
];

/// How much of the drops (or of the long kicks) it can have.
const kUseShares = [0.25, 0.5, 0.75];

const _sub = TextStyle(fontSize: 13, color: AppColors.subtitleText);

/// The dialog, over the whole window.
class KickDesignerUse extends StatefulWidget {
  final KickDesignerModel model;
  final VoidCallback onClose;

  /// Hands it to the Zaagify page; null: nothing there takes it.
  final ValueChanged<KickUse>? onUse;

  /// The styles of the edit now, the main one first; empty: not known.
  final List<String> mix;
  const KickDesignerUse({
    super.key,
    required this.model,
    required this.onClose,
    this.onUse,
    this.mix = const [],
  });

  @override
  State<KickDesignerUse> createState() => _KickDesignerUseState();
}

class _KickDesignerUseState extends State<KickDesignerUse> {
  KickDesignerModel get _m => widget.model;

  var _way = KickUseWay.only;
  bool _all = false, _saving = false;
  double _share = 0.5;
  late final _styles = {
    if (kUseStyles.contains(_m.song?.style))
      _m.song!.style!
    else if (kUseStyles.contains(_m.kick.base.style))
      _m.kick.base.style
    else
      kUseStyles.first,
  };

  bool get _hasAll => _m.places.any((k) => k != null);

  /// The kick the gallop is of, and that the mix follows.
  KickDesign get _main =>
      _all ? _m.places.nonNulls.firstOrNull ?? _m.kick : _m.kick;

  /// Why [w] can't be used now; null: it can.
  String? _whyNot(KickUseWay w) => switch (w) {
    KickUseWay.part || KickUseWay.one when _m.song?.hasEdit != true =>
      'Make an edit first, then you can pick the place.',
    KickUseWay.one when _all => 'One kick plays there. Choose "This kick".',
    KickUseWay.gallop when !_main.canGallop =>
      'Short kicks have no gallop. Pull the length first.',
    KickUseWay.gallop when _main.asMove == null =>
      'This kick has no gallop yet. Pick one under its picture first.',
    _ => null,
  };

  Future<void> _use() async {
    final hand = widget.onUse;
    if (hand == null || _saving || _whyNot(_way) != null) return;
    setState(() => _saving = true);
    try {
      final k = _m.kick, all = _all;
      // (What is used is a copy of what is saved.)
      if (!all || _m.collection.kicks.contains(k.id)) {
        if (!_m.isSaved) await _m.save();
      }
      if (!mounted) return;
      final use = _m.library.use(
        all ? _m.collection.id : _m.kick.id,
        mode: switch (_way) {
          KickUseWay.only => DesignMode.only,
          KickUseWay.join => DesignMode.join,
          KickUseWay.gallop => DesignMode.gallop,
          _ => null,
        },
        share: _share,
      );
      // (Not saved: the model has said why.)
      if (use == null) return widget.onClose();
      final name = all ? _m.collection.name : _m.kick.name;
      widget.onClose();
      hand(
        KickUse(
          _way,
          use,
          name,
          styles: _way == KickUseWay.join ? [..._styles] : const [],
        ),
      );
      _m.say(switch (_way) {
        KickUseWay.one => 'Now click a kick in the editor.',
        KickUseWay.part => 'Now click a part in the editor.',
        _ =>
          '"$name" is ready. Now press "Zaagify'
              '${_m.song?.hasEdit ?? false ? ' again' : ''}!".',
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
    },
    child: FocusScope(
      autofocus: true,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('beside'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onClose,
              child: const ColoredBox(color: Color(0xD80A0520)),
            ),
          ),
          Center(
            child: PopIn(
              child: Container(
                width: 760,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 22,
                ),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF3A2676), Color(0xFF1A1044)],
                  ),
                  border: Border.all(color: AppColors.cardBorder),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: ListenableBuilder(
                  listenable: _m,
                  builder: (context, _) => _body(),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _body() {
    if (_all && !_hasAll) _all = false;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Use it in my mix',
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w700,
            color: AppColors.enabledText,
          ),
        ),
        const SizedBox(height: 9),
        Row(
          children: [
            const Text('What:', style: _sub),
            const SizedBox(width: 9),
            SizedBox(
              width: 330,
              child: DesignerSwitch(
                items: [
                  (
                    label: 'This kick',
                    tip: _m.kick.name,
                    on: !_all,
                    onPressed: () => setState(() => _all = false),
                  ),
                  (
                    label: 'The whole collection',
                    tip: _hasAll
                        ? _m.collection.name
                        : 'Your collection is still empty.',
                    on: _all,
                    onPressed: _hasAll
                        ? () => setState(() => _all = true)
                        : null,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 15),
        SizedBox(
          height: 124,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final w in KickUseWay.values) ...[
                if (w.index > 0) const SizedBox(width: 9),
                Expanded(child: _tile(w)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 15),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Align(alignment: Alignment.centerLeft, child: _options()),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Button(onPressed: widget.onClose, child: const Text('Not now')),
            const SizedBox(width: 9),
            GradientButton(
              label: 'Use it',
              colors: AppColors.goGradient,
              onPressed:
                  widget.onUse == null || _saving || _whyNot(_way) != null
                  ? null
                  : _use,
            ),
          ],
        ),
      ],
    );
  }

  Widget _tile(KickUseWay w) {
    final on = w == _way, can = _whyNot(w) == null;
    return Bouncy(
      lift: 1.025,
      child: DesignerTap(
        // (Also one that can't be used now: below it says why.)
        onPressed: () => setState(() => _way = w),
        radius: 14,
        builder: (context, over) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          decoration: BoxDecoration(
            color: on
                ? const Color(0x38FF3D9A)
                : Color(over ? 0x24FFFFFF : 0x10FFFFFF),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              width: 1.5,
              color: on ? const Color(0xFFFF8BE0) : const Color(0x2CFFFFFF),
            ),
          ),
          child: Opacity(
            opacity: can ? 1 : .5,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon3D(w.icon, size: 44),
                const SizedBox(height: 5),
                Text(
                  w.label,
                  maxLines: 1,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.enabledText,
                  ),
                ),
                Text(
                  w.more,
                  textAlign: TextAlign.center,
                  style: _sub.copyWith(fontSize: 11.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "Terror and Hardstyle", or where nobody knows, "your style".
  String _mixNames() {
    final all = {...widget.mix.where((s) => s.isNotEmpty).map(styleTitle)};
    if (all.isEmpty) return 'your style';
    if (all.length == 1) return all.first;
    final some = all.length > 3 ? [...all.take(2), 'the others'] : [...all];
    return '${some.take(some.length - 1).join(', ')} and ${some.last}';
  }

  Widget _options() {
    if (_whyNot(_way) case final why?) return Text(why, style: _sub);
    return switch (_way) {
      KickUseWay.only => Text(
        'The rest of the mix follows ${_main.base.style}, where '
        '${_all ? 'its first kick' : 'this kick'} comes from.',
        style: _sub,
      ),
      KickUseWay.join => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            children: [
              for (final s in kUseStyles)
                DesignerChip(
                  s,
                  on: _styles.contains(s),
                  // (One of them at least.)
                  onPressed: () => setState(() {
                    if (!_styles.remove(s)) {
                      _styles.add(s);
                    } else if (_styles.isEmpty) {
                      _styles.add(s);
                    }
                  }),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _slider(),
        ],
      ),
      KickUseWay.part => const Text(
        'The editor comes to the front. Click a part there, and it plays '
        'this one.',
        style: _sub,
      ),
      KickUseWay.one => const Text(
        'The editor comes to the front. Click a kick there, and it turns '
        'into this one.',
        style: _sub,
      ),
      KickUseWay.gallop => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Long kicks in ${_mixNames()} move like this one. Short ones '
            'stay as they are.',
            style: _sub,
          ),
          const SizedBox(height: 8),
          _slider(),
        ],
      ),
    };
  }

  /// (It stands in one of three places: [kUseShares].)
  Widget _slider() => Row(
    children: [
      const Text('Now and then', style: _sub),
      const SizedBox(width: 6),
      SizedBox(
        width: 240,
        child: DesignerSlider(
          value: (_share - kUseShares.first) / 0.5,
          onChanging: _setShare,
          onChanged: _setShare,
        ),
      ),
      const SizedBox(width: 6),
      const Text('Most of the time', style: _sub),
    ],
  );

  void _setShare(double v) {
    final i = (v * 2).round(), old = kUseShares.indexOf(_share);
    // (An arrow key moves it a little: here that is one place.)
    final step = (v * 2 - old).abs();
    final to = i == old && step > 0.05 && step < 0.15
        ? (old + (v * 2 > old ? 1 : -1)).clamp(0, 2)
        : i;
    setState(() => _share = kUseShares[to]);
  }
}
