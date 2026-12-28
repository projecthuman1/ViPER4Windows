// "Your own kicks" on the Zaagify page: the way into the kick designer, and
// what was saved there as tiles to use like a style.

import 'dart:async';
import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/pages/kick_designer.dart';
import 'package:viper4windows/pages/kick_designer_shape.dart' show kickColor;
import 'package:viper4windows/pages/kick_designer_side.dart' show KickThumb;
import 'package:viper4windows/pages/zaag_tuning.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_registry.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

/// How much of an edit a kick of the user's can get.
const _shares = [
  (0.25, 'Now and then'),
  (0.5, 'Half of the time'),
  (0.75, 'Most of the time'),
];

/// Whether [a] and [b] sound the same: another version of a kick that only got
/// another name does.
bool soundAlike(DesignUse a, DesignUse b) {
  List<String?> all(DesignUse u) => switch (u.pack(u.ref)) {
    final p? => [
      p.lean,
      for (final k in p.kicks) k == null ? null : u.kick(k)?.sound,
    ],
    null => [u.kick(u.ref)?.sound],
  };
  final x = all(a), y = all(b);
  return x.length == y.length &&
      [for (var i = 0; i < x.length; i++) i].every((i) => x[i] == y[i]);
}

class MyKicksCard extends StatefulWidget {
  final ZaagService service;
  final DesignStore store;
  final SoloTaste solo;

  /// Opens the designer, with a kick in hand and its collection (tests give
  /// their own).
  final Future<void> Function([KickDesign? kick, String collection]) onDesigner;
  final math.Random? random;
  const MyKicksCard({
    super.key,
    required this.service,
    required this.store,
    required this.solo,
    this.onDesigner = KickDesigner.open,
    this.random,
  });

  @override
  State<MyKicksCard> createState() => _MyKicksCardState();
}

/// One tile: a kick or a collection of the user's.
class _Mine {
  final String id, name, says;

  /// The one of its picture.
  final KickDesign kick;

  /// Full copies of it, to be used.
  final DesignUse use;

  /// It was deleted, and only the settings still have it.
  final bool gone;
  const _Mine(
    this.id,
    this.name,
    this.says,
    this.kick,
    this.use, {
    this.gone = false,
  });
}

class _MyKicksCardState extends State<MyKicksCard> {
  ZaagService get _z => widget.service;
  DesignStore get _store => widget.store;
  late final math.Random _random = widget.random ?? math.Random();

  /// So many tiles are shown before "Show all".
  static const _few = 12;
  bool _all = false;

  /// The version of a changed kick that is not wanted now.
  String? _notNow;

  @override
  void initState() {
    super.initState();
    _z.addListener(_changed);
    _store.addListener(_changed);
    widget.solo.taster.addListener(_redraw);
    WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
  }

  @override
  void dispose() {
    _z.removeListener(_changed);
    _store.removeListener(_changed);
    widget.solo.taster.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _changed() {
    if (!mounted) return;
    // (The kick in use got another name, or was saved as it was: nothing to
    // ask about.)
    final now = _newer;
    if (now != null && !_z.busy && soundAlike(_z.kickUsed!, now)) {
      return _z.renewKick(now); // (That calls this again.)
    }
    setState(() {});
  }

  /// The version in the library of the kick the settings play, where it is
  /// another one.
  DesignUse? get _newer {
    final used = _z.kickUsed;
    final now = _store.library.use(_z.kickUsedId);
    return used == null || now == null || now.ref == used.ref ? null : now;
  }

  /// Everything there is to show.
  List<_Mine> _list() {
    final lib = _store.library, used = _z.kickUsedId;
    String kicks(int n) =>
        n == 1 ? 'Collection, 1 kick' : 'Collection, $n kicks';
    final all = <_Mine>[
      for (final c in lib.collections)
        if (lib.use(c.id) case final u?)
          _Mine(
            c.id,
            c.name,
            kicks(c.kicks.where((k) => lib.kick(k) != null).length),
            lib.kick(c.kicks[0]) ?? u.defs.first,
            u,
          ),
      for (final k in lib.kicks)
        _Mine(k.id, k.name, 'Your kick', k, lib.use(k.id)!),
    ];
    return [
      if (_z.kickUsed case final u? when all.every((m) => m.id != used))
        _Mine(
          used,
          styleTitle(ownStyleName(u.ref)),
          'Only in these settings',
          u.kick(u.ref) ??
              u.kick(u.pack(u.ref)?.kicks[0] ?? '') ??
              u.defs.first,
          u,
          gone: true,
        ),
      for (final m in all)
        if (m.id == used || !_z.kicksAway.contains(m.id)) m,
    ];
  }

  // ------------------------------------------------------------- doing

  void _play(_Mine m) => widget.solo.toggle(
    m.id,
    () {
      DesignRegistry.use(m.use);
      return ownKickTaste(ownStyleName(m.use.ref), _z.options);
    },
    _z.options,
    songBpm: songBpmOf(_z),
  );

  /// Puts [m] in the edit, in the way another one was, or alone.
  void _use(_Mine m, {DesignMode? mode, double? share}) {
    final was = _z.kickUsed;
    var way = mode ?? was?.mode ?? DesignMode.only;
    if (way == DesignMode.gallop && !_canLend(m)) way = DesignMode.only;
    _z.useKick(m.use.as(way, share: share ?? was?.share ?? 0.5));
  }

  bool _canLend(_Mine m) {
    DesignRegistry.use(m.use);
    return gallopOf(m.use) != null;
  }

  /// Another one of them, used in some way.
  void _pick(List<_Mine> all) {
    final others = [
      for (final m in all)
        if (m.id != _z.kickUsedId) m,
    ];
    final m = (others.isEmpty
        ? all
        : others)[_random.nextInt(others.isEmpty ? all.length : others.length)];
    final way = const [
      DesignMode.only,
      DesignMode.only,
      DesignMode.join,
      DesignMode.join,
      DesignMode.gallop,
    ][_random.nextInt(5)];
    _use(m, mode: way, share: _shares[_random.nextInt(_shares.length)].$1);
  }

  /// Opens the designer with [m] in it. What was there stays one step back.
  Future<void> _open(_Mine m) {
    widget.solo.stop();
    return widget.onDesigner(
      m.kick,
      _store.library.collection(m.id) != null ? m.id : '',
    );
  }

  /// Puts a deleted one that the settings still have back.
  void _keep(_Mine m) {
    var lib = _store.library;
    final u = m.use;
    for (final d in u.defs.reversed) {
      if (lib.kick(d.id) != null) continue;
      final back = lib.bringBack(d.id);
      lib = back.kick(d.id)?.sound == d.sound ? back : lib.putKick(d);
    }
    if (u.pack(u.ref) case final p?) {
      lib = lib.putCollection(
        p.copyWith(kicks: [for (final k in p.kicks) splitRef(k)?.id]),
      );
    }
    _store.put(lib);
  }

  // ----------------------------------------------------------- showing

  @override
  Widget build(BuildContext context) {
    final all = _list(), problem = _store.problem;
    final used = _z.kickUsed == null
        ? null
        : all.firstWhere((m) => m.id == _z.kickUsedId);
    // (The one in use is always there. None of them moves when it is picked.)
    final shown = [
      if (used != null && !_all && all.indexOf(used) >= _few) used,
      ...all.take(_all ? all.length : _few),
    ];
    final away = [
      for (final id in _z.kicksAway)
        if (_store.library.use(id) != null && id != _z.kickUsedId) id,
    ];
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
              GradientButton(
                key: const ValueKey('zaag-designer'),
                label: 'Kick designer',
                icon: 'drum',
                big: true,
                onPressed: () => unawaited(widget.onDesigner()),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: const Text(
                  'Make a kick of your own: pull it, draw on it, or let the '
                  'magic do it. You don\'t need a song for it.',
                  style: TextStyle(fontSize: 13, color: AppColors.enabledText),
                ),
              ),
            ],
          ),
          if (problem != null) ...[
            const SizedBox(height: 10),
            InfoBar(
              title: const Text('Your saved kicks'),
              content: Text(problem),
              severity: InfoBarSeverity.warning,
              isLong: true,
              action: Button(
                key: const ValueKey('zaag-mine-again'),
                onPressed: () =>
                    unawaited(_store.isLoaded ? _store.flush() : _store.load()),
                child: const Text('Try again'),
              ),
            ),
          ],
          const SizedBox(height: 12),
          if (all.isEmpty)
            Text(
              away.isEmpty
                  ? 'Your saved kicks will live here.'
                  : 'You took all of your kicks off this page.',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.subtitleText,
              ),
            )
          else ...[
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'Mine',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const Text(
                  'Click one to play it in your song.',
                  style: TextStyle(fontSize: 12, color: AppColors.subtitleText),
                ),
                if (all.length > 1)
                  Tooltip(
                    message: 'One of your kicks, in a way you may not expect',
                    child: GradientButton(
                      key: const ValueKey('zaag-mine-pick'),
                      label: 'Pick for me',
                      icon: 'dice',
                      onPressed: _z.busy ? null : () => _pick(all),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 9),
            Wrap(
              spacing: 9,
              runSpacing: 9,
              children: [
                for (final m in shown)
                  _Tile(
                    key: ValueKey('zaag-mine-${m.id}'),
                    mine: m,
                    says: m.id != _z.kickUsedId
                        ? m.says
                        : m.gone
                        ? 'Only in these settings'
                        : switch (_z.kickUsed!.mode!) {
                            DesignMode.only => 'Plays every kick',
                            DesignMode.join => 'Takes turns',
                            DesignMode.gallop => 'Lends its gallop',
                          },
                    on: m.id == _z.kickUsedId,
                    playing: widget.solo.plays(m.id),
                    onPressed: _z.busy || m.id == _z.kickUsedId
                        ? null
                        : () => _use(m),
                    onPlay: _z.busy ? null : () => _play(m),
                  ),
              ],
            ),
            if (used != null) ...[
              const SizedBox(height: 12),
              PopIn(key: ValueKey('used-${used.id}'), child: _used(used)),
            ],
          ],
          if (all.length > _few || away.isNotEmpty)
            Wrap(
              spacing: 6,
              children: [
                if (all.length > _few)
                  HyperlinkButton(
                    key: const ValueKey('zaag-mine-all'),
                    onPressed: () => setState(() => _all = !_all),
                    child: Text(_all ? 'Show less' : 'Show all ${all.length}'),
                  ),
                if (away.isNotEmpty)
                  HyperlinkButton(
                    key: const ValueKey('zaag-mine-back'),
                    onPressed: () {
                      for (final id in away) {
                        _z.setKickAway(id, false);
                      }
                    },
                    child: Text(
                      away.length == 1
                          ? 'Bring back the one you took off'
                          : 'Bring back the ${away.length} you took off',
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  /// The kick in use: how it plays, and what else can be done with it.
  Widget _used(_Mine m) {
    final u = _z.kickUsed!, busy = _z.busy, newer = _newer;
    final lends = _canLend(m);
    // (The copy in the settings, not the newer one: that is asked about.)
    void way(DesignMode mode) => _z.useKick(u.as(mode));
    final style = styleTitle(_z.options.style);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            kickColor(m.kick.base).withValues(alpha: .22),
            const Color(0x14FFFFFF),
          ],
        ),
        border: Border.all(color: const Color(0x44FFFFFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (newer != null && newer.ref != _notNow) ...[
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Icon3D('sparkles', size: 24),
                const Text(
                  'Your kick has changed. Use the new one?',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                FilledButton(
                  key: const ValueKey('zaag-mine-new'),
                  onPressed: busy ? null : () => _z.renewKick(newer),
                  child: const Text('Use the new one'),
                ),
                Button(
                  key: const ValueKey('zaag-mine-old'),
                  onPressed: () => setState(() => _notNow = newer.ref),
                  child: const Text('Not now'),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Text(
            'How should "${m.name}" play?',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 9),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, (mode, label, icon, help)) in const [
                    (
                      DesignMode.only,
                      'Only this',
                      'drum',
                      'Every kick in the song',
                    ),
                    (
                      DesignMode.join,
                      'With other styles',
                      'layers',
                      'They take turns',
                    ),
                    (
                      DesignMode.gallop,
                      'Only the gallop',
                      'spring',
                      'The other kicks keep their sound',
                    ),
                  ].indexed) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: PictureTile(
                        key: ValueKey('zaag-way-${mode.name}'),
                        label: label,
                        icon: icon,
                        help: mode == DesignMode.gallop && !lends
                            ? 'This kick has no gallop to lend.'
                            : help,
                        tint: const Color(0xFFFF3D9A),
                        on: u.mode == mode,
                        onPressed: busy || mode == DesignMode.gallop && !lends
                            ? null
                            : () => way(mode),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 9),
          Text(
            switch (u.mode!) {
              DesignMode.only => 'It plays every kick in the song.',
              DesignMode.join =>
                'It takes turns with $style. Pick another style below, and it '
                    'joins that one.',
              DesignMode.gallop =>
                'The long kicks of $style move like yours. They keep their '
                    'own sound.',
            },
            style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
          if (u.mode != DesignMode.only) ...[
            const SizedBox(height: 9),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (share, label) in _shares)
                  PillButton(
                    key: ValueKey('zaag-share-$share'),
                    label: label,
                    on: (u.share - share).abs() < 0.13,
                    onPressed: busy ? null : () => _z.setKickShare(share),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (m.gone)
                FilledButton(
                  key: const ValueKey('zaag-mine-keep'),
                  onPressed: () => _keep(m),
                  child: const Text('Keep it in Mine'),
                )
              else ...[
                Button(
                  key: const ValueKey('zaag-mine-open'),
                  onPressed: () => unawaited(_open(m)),
                  child: const Text('Open in the designer'),
                ),
                Button(
                  key: const ValueKey('zaag-mine-away'),
                  onPressed: busy
                      ? null
                      : () {
                          _z
                            ..setKickAway(m.id, true)
                            ..stopKick();
                        },
                  child: const Text('Take it off this page'),
                ),
              ],
              Button(
                key: const ValueKey('zaag-mine-stop'),
                onPressed: busy ? null : _z.stopKick,
                child: const Text('Stop using it'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final _Mine mine;
  final String says;
  final bool on, playing;
  final VoidCallback? onPressed, onPlay;
  const _Tile({
    super.key,
    required this.mine,
    required this.says,
    required this.on,
    required this.playing,
    required this.onPressed,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 158,
    child: Stack(
      children: [
        Bouncy(
          enabled: onPressed != null,
          child: HoverButton(
            onPressed: onPressed,
            builder: (context, states) => FocusBorder(
              focused: states.isFocused,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 9),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: on
                      ? const LinearGradient(colors: AppColors.actionGradient)
                      : null,
                  color: on
                      ? null
                      : Color(states.isHovered ? 0x2EFFFFFF : 0x17FFFFFF),
                  border: Border.all(
                    color: on
                        ? const Color(0xE6FFFFFF)
                        : const Color(0x26FFFFFF),
                    width: on ? 2 : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      height: 52,
                      decoration: BoxDecoration(
                        color: const Color(0x8C0C0824),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: KickPicture(mine.kick),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      mine.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.enabledText,
                      ),
                    ),
                    Text(
                      says,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: on
                            ? AppColors.enabledText
                            : AppColors.subtitleText,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: 12,
          top: 12,
          child: Tooltip(
            message: playing ? 'Stop' : 'Hear it',
            child: HoverButton(
              key: ValueKey('zaag-mine-play-${mine.id}'),
              onPressed: onPlay,
              builder: (context, states) => AnimatedScale(
                scale: states.isHovered ? 1.15 : 1,
                duration: const Duration(milliseconds: 140),
                child: Icon3D(playing ? 'stop' : 'play', size: 26),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// A small picture of a kick: its metal as bars that go with its gallops, over
/// the bar of its low. Drawn from its numbers alone, so it costs nothing.
class KickPicture extends StatelessWidget {
  final KickDesign kick;
  const KickPicture(this.kick, {super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => KickThumb(
      kick,
      width: box.maxWidth,
      height: box.maxHeight,
      dark: false,
    ),
  );
}
