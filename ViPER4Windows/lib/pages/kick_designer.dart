import 'dart:async';
import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:viper4windows/app.dart' show noSemanticsBuilder;
import 'package:viper4windows/pages/kick_designer_dock.dart';
import 'package:viper4windows/pages/kick_designer_lane.dart';
import 'package:viper4windows/pages/kick_designer_model.dart';
import 'package:viper4windows/pages/kick_designer_shape.dart';
import 'package:viper4windows/pages/kick_designer_side.dart';
import 'package:viper4windows/services/second_window.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_check.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart'
    show baseKickOf;
import 'package:viper4windows/services/zaag/zaag_design_player.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';
import 'package:viper4windows/services/zaag/zaag_move.dart';
import 'package:viper4windows/services/zaag/zaag_move_fit.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

/// The kick designer: a window of its own, or, where Windows gives the app
/// none, a panel over the main window ([KickDesignerPanel]).
abstract final class KickDesigner {
  static final window = SecondWindow(
    title: 'Kick designer',
    first: const Size(1400, 900),
    least: const Size(1180, 760),
    content: (w) => _DesignerApp(onClose: w.close),
    onPlace: (p) {
      final store = DesignStore.instance;
      if (store.library.window == p) return;
      store.put(store.library.withWindow(p));
    },
  );

  /// The song that is open in Zaagify; null: none. Whoever opens the songs
  /// sets it, also while the window is open.
  static final song = ValueNotifier<DesignerSong?>(null);

  /// Makes the drop of the song's edit without its kicks, for "In my song";
  /// null: there is no edit yet.
  static final bed = ValueNotifier<Future<SongBed?> Function()?>(null);

  /// Takes what "Use in my mix" gives; null: nobody does yet.
  static ValueChanged<KickUse>? onUse;

  /// The styles of the edit as the user knows them, the main one first; null:
  /// nobody says.
  static List<String> Function()? styles;

  /// What it is waiting for while it gets to know the open song; null: it
  /// knows it, or there is none.
  static final listening = ValueNotifier<String?>(null);

  static final _wanted = ValueNotifier<({KickDesign kick, String collection})?>(
    null,
  );

  /// Opens it, or brings it to the front. [kick]: the one to take in hand
  /// (null: the one that was). The one from before stays one step back.
  /// [collection]: the one to open with it.
  static Future<void> open([KickDesign? kick, String collection = '']) async {
    final store = DesignStore.instance;
    if (!window.isOpen) await store.load();
    if (kick != null) {
      if (window.isOpen) {
        _wanted.value = (kick: kick, collection: collection);
      } else {
        final lib = store.library;
        store.put(lib.withDraft(draftWith(lib, kick, collection)));
      }
    }
    window.open(store.library.window);
  }

  /// What was in hand in the designer, with [kick] as the next step.
  @visibleForTesting
  static KickDraft draftWith(KickLibrary lib, KickDesign kick, String set) {
    final was = lib.draft;
    var steps = [
      if (was != null)
        ...was.steps.isEmpty ? [was.kick] : was.steps.take(was.at + 1),
    ];
    if (steps.lastOrNull case final k?
        when k.id != kick.id || k.sound != kick.sound || k.name != kick.name) {
      steps = [...steps.skip(math.max(0, steps.length + 1 - _mostSteps)), kick];
    } else {
      steps = [...steps.take(steps.length - 1), kick];
    }
    return KickDraft(
      kick,
      steps: steps,
      at: steps.length - 1,
      collection: lib.collection(set) == null ? was?.collection ?? '' : set,
      stays: was?.stays ?? const {},
      wild: was?.wild ?? 0.55,
      extra: was?.extra ?? const {},
    );
  }

  static const _mostSteps = KickDesignerModel.mostSteps;

  /// Saves what is open, for when the app ends (it does so at once).
  static Future<void> beforeQuit() async {
    try {
      if (window.isOpen) window.tellPlace();
      // (Also with the window closed: the last change may not be saved yet.)
      await DesignStore.instance.flush().timeout(const Duration(seconds: 2));
    } catch (_) {} // (The app ends all the same.)
  }
}

/// The whole content of the second window: an app of its own, since nothing
/// of the main window's (its theme, its overlay for menus) reaches here.
class _DesignerApp extends StatelessWidget {
  final VoidCallback onClose;
  const _DesignerApp({required this.onClose});

  @override
  Widget build(BuildContext context) => FluentApp(
    title: 'Kick designer',
    debugShowCheckedModeBanner: false,
    themeMode: ThemeMode.dark,
    darkTheme: appTheme(),
    // (Without semantics as in the main window, and for the same reason.)
    builder: (context, child) => noSemanticsBuilder(
      context,
      AtLeast(size: KickDesigner.window.least, child: child!),
    ),
    home: KickDesignerPage(onClose: onClose),
  );
}

/// The designer over the main window while [KickDesigner.window] is in a
/// panel; nothing otherwise. At the top of the main window's stack.
class KickDesignerPanel extends StatelessWidget {
  /// (Another one in tests.)
  final SecondWindow? window;
  const KickDesignerPanel({super.key, this.window});

  @override
  Widget build(BuildContext context) {
    final w = window ?? KickDesigner.window;
    return ListenableBuilder(
      listenable: w,
      builder: (context, _) => !w.inPanel
          ? const SizedBox.shrink()
          : FocusScope(
              // (Tab stays in here, and nothing below can be clicked.)
              autofocus: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                child: AtLeast(
                  size: w.least,
                  child: KickDesignerPage(onClose: w.close, inPanel: true),
                ),
              ),
            ),
    );
  }
}

/// The designer itself. [inPanel]: it has to bring its own cross to close it.
class KickDesignerPage extends StatefulWidget {
  final VoidCallback onClose;
  final bool inPanel;

  /// (Others in tests.)
  final KickDesignerModel Function()? makeModel;
  final DesignPlayer Function()? makePlayer;
  const KickDesignerPage({
    super.key,
    required this.onClose,
    this.inPanel = false,
    this.makeModel,
    this.makePlayer,
  });

  @override
  State<KickDesignerPage> createState() => _KickDesignerPageState();
}

class _KickDesignerPageState extends State<KickDesignerPage> {
  late final KickDesignerModel model =
      widget.makeModel?.call() ?? KickDesignerModel();
  late final DesignPlayer player = widget.makePlayer?.call() ?? DesignPlayer();
  final _view = KickView();
  final _shape = GlobalKey<KickShapeState>();
  final _root = FocusNode(debugLabel: 'Kick designer');

  /// "Use it in my mix" is open.
  bool _using = false;

  /// Tab was pressed since the last click: space and enter are for the button
  /// it is on then.
  bool _tabbing = false;

  @override
  void initState() {
    super.initState();
    _onSong();
    _onBed();
    KickDesigner.song.addListener(_onSong);
    KickDesigner.listening.addListener(_onSong);
    KickDesigner.bed.addListener(_onBed);
    KickDesigner._wanted.addListener(_onWanted);
    model.addListener(_onModel);
    _heard = _what;
    unawaited(player.open());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onWanted();
    });
  }

  @override
  void dispose() {
    KickDesigner.song.removeListener(_onSong);
    KickDesigner.listening.removeListener(_onSong);
    KickDesigner.bed.removeListener(_onBed);
    KickDesigner._wanted.removeListener(_onWanted);
    model.removeListener(_onModel);
    model.close();
    // (It may still be letting go of the sound when it is thrown away.)
    unawaited(player.close().whenComplete(player.dispose));
    _view.dispose();
    _root.dispose();
    super.dispose();
  }

  void _onSong() => model
    ..listening = KickDesigner.listening.value
    ..song = KickDesigner.song.value;
  void _onBed() => player.setBed(KickDesigner.bed.value);
  void _onWanted() {
    final w = KickDesigner._wanted.value;
    if (w == null) return;
    KickDesigner._wanted.value = null;
    model.show(w.kick, collection: w.collection);
  }

  // Sparks when something new comes that was not pulled by hand.
  String get _what => '${model.kick.id}${model.kick.copyWith(loud: 0).sound}';
  late String _heard;
  bool _pulled = false;
  void _onModel() {
    final now = _what;
    if (now != _heard) {
      _heard = now;
      if (!_pulled) _shape.currentState?.burst(null, 44);
    }
    _pulled = model.pulling;
  }

  // ---- the keys

  /// Takes the keys back when nothing in here has them any more, as after a
  /// name was typed. (Only from right above: another window keeps them.)
  void _onFocus(bool has) {
    if (has) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          FocusManager.instance.primaryFocus == _root.enclosingScope) {
        _root.requestFocus();
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  bool get _typing =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final key = e.logicalKey, keys = HardwareKeyboard.instance;
    if (key == LogicalKeyboardKey.tab) _tabbing = true;
    if (keys.isAltPressed || keys.isMetaPressed) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.escape) {
      _onEsc();
      return KeyEventResult.handled;
    }
    if (_typing) return KeyEventResult.ignored;
    if (_using || model.cards != null) return KeyEventResult.ignored;
    final once = e is KeyDownEvent;
    final onButton = _tabbing && FocusManager.instance.primaryFocus != _root;
    if (key == LogicalKeyboardKey.keyZ) {
      keys.isShiftPressed ? model.redo() : model.undo();
    } else if (key == LogicalKeyboardKey.keyY) {
      model.redo();
    } else if (_arrows[key] case final a? when !keys.isControlPressed) {
      _shape.currentState?.nudge(a.$1, a.$2);
    } else if (keys.isControlPressed && key != LogicalKeyboardKey.keyS) {
      return KeyEventResult.ignored;
    } else if (key == LogicalKeyboardKey.keyS) {
      if (once) model.save();
    } else if (key == LogicalKeyboardKey.keyD) {
      if (once) model.dice();
    } else if (key == LogicalKeyboardKey.keyW) {
      if (once) model.wand = !model.wand;
    } else if (key == LogicalKeyboardKey.space && !onButton) {
      if (once) player.toggle();
    } else if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        !onButton) {
      if (once) model.play();
    } else if (_digits.indexOf(key) case final i when i >= 0) {
      if (once) _place(i % kPlaces);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  static final _arrows = {
    LogicalKeyboardKey.arrowUp: (0, -1),
    LogicalKeyboardKey.arrowDown: (0, 1),
    LogicalKeyboardKey.arrowLeft: (-1, 0),
    LogicalKeyboardKey.arrowRight: (1, 0),
  };
  static const _digits = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.numpad1,
    LogicalKeyboardKey.numpad2,
    LogicalKeyboardKey.numpad3,
    LogicalKeyboardKey.numpad4,
    LogicalKeyboardKey.numpad5,
    LogicalKeyboardKey.numpad6,
    LogicalKeyboardKey.numpad7,
    LogicalKeyboardKey.numpad8,
  ];

  void _place(int i) => model.places[i] == null
      ? model.say(
          'Place ${i + 1} is still empty. Click it to save this kick there.',
        )
      : model.playAt(i);

  /// Shuts what is open, one thing at a time, and the window last.
  void _onEsc() {
    if (_typing) {
      _root.requestFocus();
    } else if (_using) {
      _use(false);
    } else if (model.cards != null) {
      model.closeCards();
      _root.requestFocus();
    } else if (model.wand) {
      model.wand = false;
    } else {
      widget.onClose();
    }
  }

  void _use(bool on) {
    setState(() => _using = on);
    if (!on) _root.requestFocus();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => _tabbing = false,
    child: Focus(
      focusNode: _root,
      autofocus: true,
      onKeyEvent: _onKey,
      onFocusChange: _onFocus,
      child: GestureDetector(
        // (A click beside everything ends typing.)
        behavior: HitTestBehavior.opaque,
        onTap: _root.requestFocus,
        child: Stack(
          children: [
            const Positioned.fill(child: Aurora(index: 11)),
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: Column(
                  children: [
                    SizedBox(
                      height: 42,
                      child: _Top(
                        model,
                        player,
                        onClose: widget.inPanel ? widget.onClose : null,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(width: 234, child: KickShelf(model: model)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _Middle(
                              model: model,
                              view: _view,
                              shape: _shape,
                              playing: player.inKick,
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(width: 270, child: KickMagic(model: model)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: KickDesignerDock.height,
                      child: KickDesignerDock(
                        model: model,
                        player: player,
                        onUse: () => _use(true),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned.fill(
              child: ListenableBuilder(
                listenable: model,
                builder: (context, _) => KickCards(model: model),
              ),
            ),
            if (_using)
              Positioned.fill(
                child: KickDesignerUse(
                  model: model,
                  onClose: () => _use(false),
                  onUse: KickDesigner.onUse,
                  mix: KickDesigner.styles?.call() ?? const [],
                ),
              ),
            // (Beside the name of the window, where nothing is to be clicked.)
            Positioned(
              left: 210,
              right: 12,
              top: 7,
              height: 36,
              child: Align(
                alignment: Alignment.centerLeft,
                child: _Toast(model),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// The top line

class _Top extends StatelessWidget {
  final KickDesignerModel model;
  final DesignPlayer player;
  final VoidCallback? onClose;
  const _Top(this.model, this.player, {this.onClose});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const SizedBox(width: 2),
      const Icon3D('drum', size: 26),
      const SizedBox(width: 10),
      const Padding(
        padding: EdgeInsets.only(top: 4),
        child: EditionName(text: 'Kick designer', size: 20),
      ),
      const SizedBox(width: 20),
      Expanded(
        child: ListenableBuilder(
          listenable: Listenable.merge([model, model.store, player]),
          builder: (context, _) {
            final saving = model.store.problem;
            final wrong = saving ?? player.problem;
            final song = model.song;
            return Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (wrong != null) ...[
                  Flexible(child: _Sign(wrong, bad: true)),
                  if (saving != null && model.store.canTryAgain) ...[
                    const SizedBox(width: 6),
                    DesignerChip(
                      'Try again',
                      bright: true,
                      onPressed: model.store.flushNow,
                    ),
                  ],
                  const SizedBox(width: 10),
                ],
                _Sign(
                  song?.says ??
                      model.listening ??
                      'No song open. The kick plays alone',
                  good: song != null,
                ),
              ],
            );
          },
        ),
      ),
      if (onClose != null) ...[
        const SizedBox(width: 10),
        Tooltip(
          message: 'Close the designer (Esc)',
          child: IconButton(
            icon: const Icon(FluentIcons.chrome_close, size: 14),
            onPressed: onClose,
          ),
        ),
      ],
    ],
  );
}

/// A word in a round frame: green where all is well, amber where it is not.
class _Sign extends StatelessWidget {
  final String text;
  final bool good, bad;
  const _Sign(this.text, {this.good = false, this.bad = false});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(13, 3, 13, 4),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(99),
      color: good
          ? const Color(0x3312C98A)
          : bad
          ? const Color(0x33FFAE2E)
          : const Color(0x14FFFFFF),
      border: Border.all(
        color: good
            ? const Color(0xFF12C98A)
            : bad
            ? const Color(0xFFFFC34D)
            : const Color(0x22FFFFFF),
      ),
    ),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        color: good || bad ? AppColors.enabledText : AppColors.subtitleText,
      ),
    ),
  );
}

class _Toast extends StatelessWidget {
  final KickDesignerModel model;
  const _Toast(this.model);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: model.note,
    builder: (context, note, _) => AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      child: note == null
          ? const SizedBox.shrink()
          : Container(
              key: ValueKey((note.text, note.action)),
              padding: EdgeInsets.fromLTRB(
                18,
                7,
                note.action == null ? 18 : 8,
                8,
              ),
              decoration: BoxDecoration(
                color: const Color(0xFF2B1D62),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: AppColors.accent),
                boxShadow: const [
                  BoxShadow(color: Color(0x66000000), blurRadius: 16),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      note.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.enabledText,
                      ),
                    ),
                  ),
                  if (note.action case final a?) ...[
                    const SizedBox(width: 12),
                    DesignerChip(
                      a,
                      bright: true,
                      onPressed: () {
                        model.hush();
                        note.onAction?.call();
                      },
                    ),
                  ],
                ],
              ),
            ),
    ),
  );
}

// ---------------------------------------------------------------------------
// The middle

class _Middle extends StatelessWidget {
  final KickDesignerModel model;
  final KickView view;
  final GlobalKey<KickShapeState> shape;
  final ValueListenable<double?> playing;
  const _Middle({
    required this.model,
    required this.view,
    required this.shape,
    required this.playing,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final m = model;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0x9E28165C), Color(0xD10E0828)],
                  ),
                  border: Border.all(color: AppColors.cardBorder),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: KickShape(
                        key: shape,
                        kick: m.shown,
                        view: view,
                        onChanging: m.pull,
                        onChanged: m.step,
                        onPlay: m.play,
                        wand: m.wand,
                        onWand: m.touch,
                        stays: m.stays,
                        outline: m.outline,
                        playing: playing,
                      ),
                    ),
                    Positioned(
                      left: 9,
                      right: 14,
                      top: 10,
                      height: 34,
                      child: _Head(m),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          KickLane(
            kick: m.shown,
            view: view,
            onChanging: m.pull,
            onChanged: m.step,
            chosen: m.chosen,
            onChosen: (b) => m.chosen = b,
            wand: m.wand,
            // (The part says nothing where there is a beat.)
            onWand: (b) => m.touch(KickPart.metal, beat: b),
          ),
          const SizedBox(height: 8),
          KickGallops(model: m),
        ],
      );
    },
  );
}

/// The line over the picture: the name, back and forward, the sign, where it
/// is from and the last steps.
class _Head extends StatelessWidget {
  final KickDesignerModel m;
  const _Head(this.m);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final k = m.kick, check = m.check, base = baseKickOf(k.base);
      final many = box.maxWidth > 740
          ? 4
          : box.maxWidth > 660
          ? 3
          : 2;
      final from = math.max(
        0,
        math.min(m.stepAt - many + 1, m.steps.length - many),
      );
      final trail = m.steps.skip(from).take(many).toList();
      final style = k.base.style;
      return Row(
        children: [
          SizedBox(
            width: 206,
            child: Tooltip(
              message: 'Click to give it another name',
              child: KickNameBox(name: k.name, onDone: (n) => m.rename(n!)),
            ),
          ),
          const SizedBox(width: 6),
          _Back(
            icon: FluentIcons.undo,
            tip: 'Undo (Z)',
            onPressed: m.canUndo ? m.undo : null,
          ),
          const SizedBox(width: 6),
          _Back(
            icon: FluentIcons.redo,
            tip: 'Redo (Y)',
            onPressed: m.canRedo ? m.redo : null,
          ),
          const SizedBox(width: 8),
          _Solid(m, check),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              base == null
                  ? 'from $style'
                  : base.label == style
                  ? 'from $style'
                  : 'from ${base.label}, $style',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.subtitleText,
              ),
            ),
          ),
          if (m.steps.length > 1)
            for (final (i, s) in trail.indexed)
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: DesignerTap(
                  radius: 7,
                  tip: from + i == m.stepAt ? null : 'Go back to ${s.name}',
                  onPressed: () => m.goTo(from + i),
                  builder: (context, over) => Opacity(
                    opacity: over || from + i == m.stepAt ? 1 : .7,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: const Color(0x990C0824),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: from + i == m.stepAt
                              ? const Color(0xFFFF8BE0)
                              : const Color(0x20FFFFFF),
                        ),
                      ),
                      child: KickThumb(s, width: 38, height: 24, dark: false),
                    ),
                  ),
                ),
              ),
        ],
      );
    },
  );
}

class _Back extends StatelessWidget {
  final IconData icon;
  final String tip;
  final VoidCallback? onPressed;
  const _Back({required this.icon, required this.tip, required this.onPressed});

  @override
  Widget build(BuildContext context) => DesignerTap(
    radius: 10,
    tip: tip,
    onPressed: onPressed,
    builder: (context, over) => Opacity(
      opacity: onPressed == null ? .35 : 1,
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: Color(over ? 0x38FFFFFF : 0x1CFFFFFF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0x2CFFFFFF)),
        ),
        child: Icon(icon, size: 13, color: AppColors.enabledText),
      ),
    ),
  );
}

/// "Solid kick", or what is wrong with it: a click mends it.
class _Solid extends StatelessWidget {
  final KickDesignerModel m;
  final KickCheck? check;
  const _Solid(this.m, this.check);

  @override
  Widget build(BuildContext context) {
    final bad = check != null && !check!.good;
    final busy = m.busy == DesignerBusy.fix;
    return DesignerTap(
      radius: 99,
      onPressed: check == null || busy ? null : m.fix,
      tip: check == null
          ? null
          : bad
          ? 'One click and I mend it'
          : 'Everything about this kick is fine',
      builder: (context, over) => Container(
        padding: const EdgeInsets.fromLTRB(11, 2.5, 11, 3.5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(99),
          color: check == null
              ? const Color(0x14FFFFFF)
              : bad
              ? Color(over ? 0x66FFAE2E : 0x33FFAE2E)
              : Color(over ? 0x5512C98A : 0x3012C98A),
          border: Border.all(
            color: check == null
                ? const Color(0x33FFFFFF)
                : Color(bad ? 0xFFFFC34D : 0xFF12C98A),
          ),
        ),
        child: Text(
          busy
              ? 'One moment...'
              : check == null
              ? 'Listening...'
              : check!.sign,
          maxLines: 1,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: check == null
                ? AppColors.subtitleText
                : AppColors.enabledText,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// The gallops

/// The gallops as their tiles stand: the favourite and the second one near
/// the front.
const kGallopTiles = [
  Gallop.own,
  Gallop.still,
  Gallop.favourite,
  Gallop.longShort,
  Gallop.light,
  Gallop.classic,
  Gallop.wave,
  Gallop.climb,
  Gallop.longShout,
  Gallop.shortShout,
  Gallop.thirds,
  Gallop.twoSteps,
  Gallop.quick,
  Gallop.back,
  Gallop.breath,
  Gallop.skip,
  Gallop.walk,
  Gallop.horse,
  Gallop.shortLong,
];

/// Why [Gallop.still] is grey on a kick.
const _noStill = 'This kick can not stand still. It keeps its own movement.';

/// The tiles, and how deep the gallops are and how much they tick.
class KickGallops extends StatelessWidget {
  final KickDesignerModel model;
  const KickGallops({super.key, required this.model});

  static String ticksText(double t) => t < .08
      ? 'Off'
      : t < .45
      ? 'A few'
      : 'Fast';

  /// How much it ticks, also where each gallop has it its own way.
  static double ticksOf(KickDesign k) =>
      k.ticks ?? (k.move.any((m) => m.gallop == Gallop.favourite) ? .9 : 0);

  @override
  Widget build(BuildContext context) {
    final m = model,
        k = m.shown,
        beat = m.chosen,
        fit = kickFitOf(k.base, driven: k.driven);
    final can = k.canGallop;
    final help = !can
        ? 'Short kicks have none.'
        : beat != null
        ? 'For beat ${beat + 1}. Click one, or draw above.'
        : fit.softGallop
        ? 'This kick is nearly all low. The gallop is soft here.'
        : 'Click one, or draw your own above.';
    // What the chosen beat has, or all of them.
    final now = beat != null
        ? k.moveAt(beat).move.gallop
        : k.move.every((x) => x == k.move.first)
        ? k.move.first.gallop
        : null;
    const label = TextStyle(fontSize: 12, color: AppColors.enabledText);
    return DesignerCard(
      padding: const EdgeInsets.fromLTRB(11, 6, 11, 9),
      child: Column(
        children: [
          SizedBox(
            height: 26,
            child: Row(
              children: [
                const Text(
                  'Gallops',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.enabledText,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Tooltip(
                    message: help,
                    child: Text(
                      help,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.subtitleText,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Text('Depth', style: label),
                const SizedBox(width: 7),
                SizedBox(
                  width: 84,
                  child: DesignerSlider(
                    value: k.depth,
                    enabled: can,
                    onChanging: (v) => m.pull(m.kick.copyWith(depth: v)),
                    onChanged: (v) => m.step(m.kick.copyWith(depth: v)),
                  ),
                ),
                const SizedBox(width: 10),
                const Text('Ticks', style: label),
                const SizedBox(width: 7),
                SizedBox(
                  width: 84,
                  child: DesignerSlider(
                    value: ticksOf(k),
                    enabled: can,
                    onChanging: (v) => m.pull(m.kick.copyWith(ticks: v)),
                    onChanged: (v) => m.step(m.kick.copyWith(ticks: v)),
                  ),
                ),
                const SizedBox(width: 7),
                SizedBox(
                  width: 62,
                  child: Text(
                    can ? ticksText(ticksOf(k)) : '',
                    maxLines: 1,
                    softWrap: false,
                    style: label.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 5),
          LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth > 740, across = wide ? 10 : 7;
              const all = kGallopTiles;
              return Column(
                children: [
                  for (var r = 0; r * across < all.length; r++)
                    Padding(
                      padding: EdgeInsets.only(top: r == 0 ? 0 : 5),
                      child: Row(
                        children: [
                          for (
                            var i = r * across;
                            i < (r + 1) * across;
                            i++
                          ) ...[
                            if (i > r * across) const SizedBox(width: 5),
                            Expanded(
                              child: i < all.length
                                  ? _Tile(
                                      all[i],
                                      kick: k,
                                      on: can && all[i] == now,
                                      height: wide ? 46 : 38,
                                      off:
                                          !can ||
                                          all[i] == Gallop.still && !fit.still,
                                      onPressed: () =>
                                          can &&
                                              all[i] == Gallop.still &&
                                              !fit.still
                                          ? m.say(_noStill)
                                          : m.gallop(all[i]),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final Gallop gallop;
  final KickDesign kick;
  final double height;
  final bool on, off;
  final VoidCallback onPressed;
  const _Tile(
    this.gallop, {
    required this.kick,
    required this.height,
    required this.on,
    required this.off,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final fav = gallop == Gallop.favourite, color = kGallopColors[gallop]!;
    Widget tile(bool over) => Opacity(
      opacity: off ? .4 : 1,
      child: Container(
        height: height,
        padding: const EdgeInsets.fromLTRB(3, 2, 3, 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          color: Color(over && !off ? 0x1CFFFFFF : 0x770C0824),
          border: Border.all(
            width: on ? 1.5 : 1,
            color: on
                ? Colors.white
                : fav
                ? const Color(0x73FFC34D)
                : over && !off
                ? color
                : const Color(0x26FFFFFF),
          ),
          boxShadow: [
            // (Bright only where it is the one that plays.)
            if (fav && on)
              const BoxShadow(color: Color(0x55FFAE2E), blurRadius: 14),
          ],
        ),
        child: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _TilePainter(gallop, kick.base, color),
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    kShortGallopNames[gallop] ?? gallop.label,
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(
                      fontSize: 11,
                      height: 1.3,
                      color: AppColors.enabledText,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ],
            ),
            if (fav)
              const Positioned(
                right: 2,
                top: 1,
                child: Icon(
                  FluentIcons.favorite_star_fill,
                  size: 11,
                  color: Color(0xFFFFD05E),
                ),
              ),
          ],
        ),
      ),
    );
    final button = DesignerTap(
      onPressed: onPressed,
      tip: off && gallop == Gallop.still
          ? _noStill
          : fav
          ? 'Rolling gallop'
          : gallop.beats > 1
          ? '${gallop.label}, over ${gallop.beats} beats'
          : gallop.label,
      builder: (context, over) => tile(over),
    );
    if (off) return button;
    return Draggable<Gallop>(
      data: gallop,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Transform.translate(
        offset: const Offset(-40, -20),
        child: SizedBox(width: 80, child: tile(true)),
      ),
      child: button,
    );
  }
}

class _TilePainter extends CustomPainter {
  final Gallop gallop;
  final KickBase base;
  final Color color;
  _TilePainter(this.gallop, this.base, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final steps = [
      for (var b = 0; b < gallop.beats; b++)
        ...gallopSteps(BeatMove(gallop), at: b, base: base),
    ];
    final w = size.width / steps.length, h = size.height;
    final path = Path()..moveTo(0, h);
    for (var i = 0; i < steps.length; i++) {
      final v = steps[i] >= kMoveGone
          ? 0.0
          : math.pow(10, -steps[i] / 19) * (h - 1);
      path
        ..lineTo(i * w, h - v)
        ..lineTo((i + 1) * w, h - v);
    }
    path
      ..lineTo(size.width, h)
      ..close();
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: .75));
  }

  @override
  bool shouldRepaint(_TilePainter old) =>
      old.gallop != gallop || (gallop == Gallop.own && old.base != base);
}
