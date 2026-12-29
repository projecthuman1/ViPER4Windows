import 'dart:ffi' hide Size;
import 'dart:io' show exit;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'package:system_tray/system_tray.dart';
import 'package:viper4windows/l10n/app_localizations.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/pages/devices_page.dart';
import 'package:viper4windows/pages/driver_page.dart';
import 'package:viper4windows/pages/dynamics_page.dart';
import 'package:viper4windows/pages/equalizer_page.dart';
import 'package:viper4windows/pages/home_page.dart';
import 'package:viper4windows/pages/kick_designer.dart';
import 'package:viper4windows/pages/zaag_editor_window.dart';
import 'package:viper4windows/pages/mixer_page.dart';
import 'package:viper4windows/pages/remaster_hub_page.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/pages/output_page.dart';
import 'package:viper4windows/pages/preset_page.dart';
import 'package:viper4windows/pages/settings_page.dart';
import 'package:viper4windows/pages/soundboard_page.dart';
import 'package:viper4windows/pages/spatial_page.dart';
import 'package:viper4windows/pages/tone_page.dart';
import 'package:viper4windows/pages/updates_page.dart';
import 'package:viper4windows/pages/voice_page.dart';
import 'package:viper4windows/pages/tts_page.dart';
import 'package:viper4windows/services/tts/tts_service.dart';
import 'package:viper4windows/services/app_lifecycle.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/mixer_service.dart';
import 'package:viper4windows/services/second_window.dart';
import 'package:viper4windows/services/soundboard/soundboard_service.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:viper4windows/services/ui_prefs.dart';
import 'package:viper4windows/app_version.dart';
import 'package:viper4windows/services/update_service.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/status_indicator.dart';
import 'package:viper4windows/widgets/level_meter.dart';
import 'package:viper4windows/widgets/setup_wizard.dart';
import 'package:viper4windows/widgets/ui_kit.dart';
import 'package:viper4windows/main.dart' show isAutoStart;
import 'package:window_manager/window_manager.dart';

final _log = AppLogger('App');

class ViperApp extends StatefulWidget {
  const ViperApp({super.key});

  @override
  State<ViperApp> createState() => _ViperAppState();
}

class _ViperAppState extends State<ViperApp> {
  Locale? _locale;

  void _setLocale(Locale locale) {
    setState(() => _locale = locale);
  }

  @override
  Widget build(BuildContext context) {
    return SecondWindowHost(
      window: KickDesigner.window,
      child: SecondWindowHost(
        window: ZaagEditorWindow.window,
        child: FluentApp(
          title: 'ViPER4Windows',
          debugShowCheckedModeBanner: false,
          // English only for now (2.9); the zh translations stay in l10n.
          locale: _locale ?? const Locale('en'),
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            FluentLocalizations.delegate,
          ],
          supportedLocales: S.supportedLocales,
          themeMode: ThemeMode.dark,
          darkTheme: appTheme(),
          // No accessibility tree. Flutter 3.47's Windows accessibility bridge
          // crashes (null read in AccessibilityBridge::
          // CreateRemoveReparentedNodesUpdate) whenever a widget moves in the
          // tree while another app reads the UI, e.g. on resize or when the
          // side pane changes. With the whole app excluded, the tree is just
          // the root, so nothing can move. Screen readers see no controls.
          builder: noSemanticsBuilder,
          home: _Shell(onLocaleChanged: _setLocale),
        ),
      ),
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell({required this.onLocaleChanged});

  final ValueChanged<Locale> onLocaleChanged;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> with WindowListener {
  int _selectedIndex = 0;
  final SystemTray _systemTray = SystemTray();
  bool _trayReady = false;
  Locale? _trayLocale;
  bool _trayBusy = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.setPreventClose(true);
    UpdateService.instance.addListener(_onUpdateChanged);
    quitAppHook = _quit;
    openPageHook = (i) {
      if (mounted) setState(() => _selectedIndex = i);
    };
    HotkeyService.instance.onAction = _onHotkey;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<ViperState>().addListener(_onStateChanged);
      if (!isAutoStart && !FirstRun.done) _runWizard();
    });
    _log.info('Shell initialized');
  }

  Future<void> _runWizard() async {
    final r = await showSetupWizard(context);
    if (r == WizardResult.openVoice) openPageHook?.call(PageIndex.voice);
  }

  bool _quitting = false;

  /// Saves settings and exits (tray Quit, updater, `v4w-cli quit`).
  Future<void> _quit() async {
    if (_quitting) return;
    _quitting = true;
    _log.info('Quit requested');
    context.read<ViperState>().saveIfDirty();
    SoundboardService.instance.flushPending();
    TtsService.instance.flushPending();
    ZaagEditorWindow.beforeQuit();
    await KickDesigner.beforeQuit();
    FileLogger.shared.flush();
    await _systemTray.destroy();
    // windowManager.destroy() crashed flutter_windows.dll (0xc0000005) when
    // the app was quit while hidden in the tray (installer / `v4w-cli quit`).
    // Settings are saved above, so end the process directly.
    exit(0);
  }

  static const _updatesIndex = PageIndex.updates;
  bool _updatePrompted = false;

  /// Opens the Updates page and checks GitHub now (manual check).
  void _checkForUpdates() {
    if (!mounted) return;
    setState(() => _selectedIndex = _updatesIndex);
    UpdateService.instance.check();
  }

  void _onUpdateChanged() {
    if (!mounted) return;
    setState(() {});
    final up = UpdateService.instance;
    if (_updatePrompted || !up.shouldPrompt) return;
    _updatePrompted = true;
    final rel = up.latest!;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => ContentDialog(
          title: Text('Update available: ${rel.version}'),
          content: Text(
            'ViPER4Windows ${rel.version} – Projecthuman1 Edition is out. '
            'Download it now? You can see what\'s new on the Updates page.',
          ),
          actions: [
            Button(
              child: const Text('Skip this version'),
              onPressed: () => Navigator.pop(ctx, 'skip'),
            ),
            Button(
              child: const Text('Later'),
              onPressed: () => Navigator.pop(ctx, 'later'),
            ),
            FilledButton(
              child: const Text('Download'),
              onPressed: () => Navigator.pop(ctx, 'download'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == 'skip') {
        up.skip(rel.version);
      } else if (choice == 'download') {
        setState(() => _selectedIndex = _updatesIndex);
        up.download();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = Localizations.localeOf(context);
    if (!_trayReady) {
      _trayReady = true;
      _trayLocale = locale;
      _initTray();
    } else if (locale != _trayLocale) {
      _trayLocale = locale;
      _updateTrayMenu();
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    try {
      context.read<ViperState>().removeListener(_onStateChanged);
    } catch (_) {}
    UpdateService.instance.removeListener(_onUpdateChanged);
    _systemTray.destroy();
    super.dispose();
  }

  Rect? _lastBounds;

  // (Losing the front and being minimized are also told here when it was the
  // kick designer's window. That only saves a little earlier.)
  @override
  void onWindowBlur() {
    context.read<ViperState>().saveIfDirty();
  }

  @override
  void onWindowMinimize() {
    context.read<ViperState>().saveIfDirty();
  }

  @override
  void onWindowClose() async {
    final viperState = context.read<ViperState>();
    final isPreventClose = await windowManager.isPreventClose();
    if (isPreventClose) {
      _log.info('Window close -> minimize to tray');
      _lastBounds = await windowManager.getBounds();
      viperState.saveIfDirty();
      await windowManager.hide();
    }
  }

  // ---- 2.7: compact mode --------------------------------------------------

  bool _compact = false;
  Rect? _fullBounds;

  double _dpiScale() {
    final user32 = DynamicLibrary.open('user32.dll');
    final fn = user32.lookupFunction<Uint32 Function(), int Function()>(
      'GetDpiForSystem',
    );
    return fn() / 96.0;
  }

  /// Small always-on-top window with the essentials.
  Future<void> _setCompact(bool on) async {
    if (on == _compact) return;
    final s = _dpiScale();
    if (on) {
      _fullBounds = await windowManager.getBounds();
      setState(() => _compact = true);
      await windowManager.setMinimumSize(Size(300 * s, 150 * s));
      await windowManager.setSize(Size(360 * s, 190 * s));
      await windowManager.setAlwaysOnTop(true);
    } else {
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setMinimumSize(Size(1100 * s, 720 * s));
      if (_fullBounds != null) {
        await windowManager.setBounds(_fullBounds);
      } else {
        await windowManager.setSize(Size(1100 * s, 720 * s));
        await windowManager.center();
      }
      setState(() => _compact = false);
    }
    await _restoreWindow();
    _onStateChanged();
  }

  Widget _buildCompact(ViperState state) {
    final presets = state.presetCycle;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(colors: AppColors.background),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const StatusIndicator(),
              const SizedBox(width: 8),
              Text(
                'ViPER4Windows',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.accent,
                ),
              ),
              const Spacer(),
              Tooltip(
                message: 'Back to the full window',
                child: IconButton(
                  icon: const Icon(FluentIcons.full_screen, size: 14),
                  onPressed: () => _setCompact(false),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              ToggleSwitch(
                checked: state.masterEnabled,
                onChanged: (v) => state.masterEnabled = v,
                content: const Text('Effects', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ComboBox<String>(
                  isExpanded: true,
                  value: presets.contains(state.activePresetName)
                      ? state.activePresetName
                      : null,
                  placeholder: const Text('Preset'),
                  items: [
                    for (final p in presets)
                      ComboBoxItem(value: p, child: Text(p)),
                  ],
                  onChanged: (v) {
                    if (v != null) state.applyNamedPreset(v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Icon(FluentIcons.volume2, size: 14),
              const SizedBox(width: 6),
              Expanded(
                child: Slider(
                  value: state.active.out.volume.toDouble().clamp(1, 200),
                  min: 1,
                  max: 200,
                  label: '${state.active.out.volume}%',
                  onChanged: state.masterEnabled
                      ? (v) => state.update((s) => s.out.volume = v.round())
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              _buildCompareButton(state),
              const SizedBox(width: 12),
              const LevelMeters(),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _restoreWindow() async {
    if (await windowManager.isVisible()) {
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
      await windowManager.focus();
      return;
    }
    if (_lastBounds != null) {
      await windowManager.setBounds(_lastBounds);
    } else {
      final user32 = DynamicLibrary.open('user32.dll');
      final fn = user32.lookupFunction<Uint32 Function(), int Function()>(
        'GetDpiForSystem',
      );
      final s = fn() / 96.0;
      await windowManager.setSize(Size(1100 * s, 720 * s));
      await windowManager.center();
    }
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _initTray() async {
    await _systemTray.initSystemTray(
      iconPath: 'assets/app_icon.ico',
      toolTip: 'ViPER4Windows',
    );

    await _updateTrayMenu();

    _systemTray.registerSystemTrayEventHandler((eventName) async {
      if (eventName == kSystemTrayEventClick ||
          eventName == kSystemTrayEventDoubleClick) {
        _restoreWindow();
      } else if (eventName == kSystemTrayEventRightClick) {
        if (_trayBusy) return;
        _trayBusy = true;
        try {
          await _systemTray.popUpContextMenu();
        } finally {
          _trayBusy = false;
          if (_trayDirty) _updateTrayMenu();
        }
      }
    });
  }

  // ---- 2.6: hotkeys, tray presets, undo/redo, A/B ------------------------

  String _traySignature = '';
  bool _trayDirty = false;

  /// Rebuilds the tray menu when presets, the active preset or the effects
  /// switch changed.
  void _onStateChanged() {
    if (!mounted) return;
    final s = context.read<ViperState>();
    final sig =
        '${s.presetCycle.join('|')}#${s.activePresetName}#${s.masterEnabled}#$_compact';
    if (sig == _traySignature) return;
    _traySignature = sig;
    _systemTray.setToolTip(
      s.activePresetName.isEmpty
          ? 'ViPER4Windows'
          : 'ViPER4Windows – ${s.activePresetName}',
    );
    _updateTrayMenu();
  }

  void _onHotkey(HotkeyAction a) {
    if (!mounted) return;
    final s = context.read<ViperState>();
    switch (a) {
      case HotkeyAction.toggleEffects:
        s.masterEnabled = !s.masterEnabled;
      case HotkeyAction.compare:
        s.setComparing(!s.comparing);
      case HotkeyAction.nextPreset:
        s.cyclePreset(1);
      case HotkeyAction.previousPreset:
        s.cyclePreset(-1);
      case HotkeyAction.muteMic:
        final mixer = MixerService.instance;
        mixer.setMicInputMuted(!mixer.micInput.muted);
      case HotkeyAction.showWindow:
        _restoreWindow();
      case HotkeyAction.voiceChanger:
        VoiceService.instance.toggleFx();
      case HotkeyAction.nextVoice:
        VoiceService.instance.nextFxPreset();
      case HotkeyAction.ttsOpen:
        _restoreWindow();
        openPageHook?.call(PageIndex.tts);
      case HotkeyAction.ttsRepeat:
        TtsService.instance.repeatLast();
      case HotkeyAction.ttsStop:
        TtsService.instance.stop();
      case HotkeyAction.soundboardStop:
        SoundboardService.instance.stopAll();
      case HotkeyAction.soundboardOpen:
        _restoreWindow();
        openPageHook?.call(PageIndex.soundboard);
    }
  }

  Widget _buildUndoRedo(ViperState state) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Tooltip(
        message: 'Undo (Ctrl+Z)',
        child: IconButton(
          icon: const Icon(FluentIcons.undo, size: 14),
          onPressed: state.canUndo ? state.undo : null,
        ),
      ),
      Tooltip(
        message: 'Redo (Ctrl+Y)',
        child: IconButton(
          icon: const Icon(FluentIcons.redo, size: 14),
          onPressed: state.canRedo ? state.redo : null,
        ),
      ),
    ],
  );

  /// Hold to hear the sound without effects at the same loudness.
  Widget _buildCompareButton(ViperState state) => Tooltip(
    message:
        'A/B: hold to hear your sound without effects, at the same loudness, '
        'so you can judge if the effects really sound better (not just '
        'louder). The shortcut switches it on and off.',
    child: Listener(
      onPointerDown: (_) => state.setComparing(true),
      onPointerUp: (_) => state.setComparing(false),
      onPointerCancel: (_) => state.setComparing(false),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: state.comparing
              ? const Color(0xFFFFAB40)
              : const Color(0xFF2A2A4A),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          state.comparing ? 'B: original' : 'A/B',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: state.comparing ? const Color(0xFF1A1A2E) : AppColors.accent,
          ),
        ),
      ),
    ),
  );

  Future<void> _updateTrayMenu() async {
    if (!mounted) return;
    if (_trayBusy) {
      _trayDirty = true;
      return;
    }
    _trayBusy = true;
    _trayDirty = false;
    try {
      final l = S.of(context);
      if (l == null) return;
      final state = context.read<ViperState>();
      final menu = Menu();
      await menu.buildFrom([
        MenuItemLabel(
          label: l.trayShow,
          onClicked: (_) async {
            await _restoreWindow();
          },
        ),
        MenuItemCheckbox(
          label: 'Compact mode',
          checked: _compact,
          onClicked: (_) => _setCompact(!_compact),
        ),
        MenuItemCheckbox(
          label: 'Effects on',
          checked: state.masterEnabled,
          onClicked: (_) => state.masterEnabled = !state.masterEnabled,
        ),
        SubMenu(
          label: 'Presets',
          children: [
            for (final name in state.presetCycle)
              MenuItemCheckbox(
                label: name,
                checked: name == state.activePresetName,
                onClicked: (_) => state.applyNamedPreset(name),
              ),
          ],
        ),
        MenuSeparator(),
        MenuItemLabel(
          label: 'Check for updates',
          onClicked: (_) async {
            await _restoreWindow();
            _checkForUpdates();
          },
        ),
        MenuSeparator(),
        MenuItemLabel(label: l.trayQuit, onClicked: (_) => _quit()),
      ]);
      await _systemTray.setContextMenu(menu);
    } finally {
      _trayBusy = false;
      if (_trayDirty) Future.microtask(_updateTrayMenu);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ViperState>();
    final l = S.of(context)!;
    if (_compact) return _buildCompact(state);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true):
            state.undo,
        const SingleActivator(LogicalKeyboardKey.keyY, control: true):
            state.redo,
        const SingleActivator(
          LogicalKeyboardKey.keyZ,
          control: true,
          shift: true,
        ): state.redo,
      },
      child: Focus(
        autofocus: true,
        child: Stack(
          children: [
            Positioned.fill(child: Aurora(index: _selectedIndex)),
            NavigationView(
              titleBar: TitleBar(
                isBackButtonVisible: false,
                // (The title bar hides the whole title when it doesn't
                // fit, so it is kept to what the window has room for.)
                title: _titleRow(l, MediaQuery.sizeOf(context).width),
                endHeader: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (state.currentDeviceName.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0xFF00E676),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(
                                      0xFF00E676,
                                    ).withValues(alpha: 0.5),
                                    blurRadius: 4,
                                    spreadRadius: 1,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              state.currentDeviceName,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF888888),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (const {
                      UpdatePhase.available,
                      UpdatePhase.downloading,
                      UpdatePhase.ready,
                    }.contains(UpdateService.instance.phase))
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: FilledButton(
                          onPressed: () =>
                              setState(() => _selectedIndex = _updatesIndex),
                          child: Text(
                            'Update ${UpdateService.instance.latest?.version ?? ''}',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Tooltip(
                          message: 'Check for updates',
                          child: IconButton(
                            icon:
                                UpdateService.instance.phase ==
                                    UpdatePhase.checking
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: ProgressRing(strokeWidth: 2),
                                  )
                                : const Icon(FluentIcons.sync, size: 14),
                            onPressed:
                                UpdateService.instance.phase ==
                                    UpdatePhase.checking
                                ? null
                                : _checkForUpdates,
                          ),
                        ),
                      ),
                    const LevelMeters(),
                    const SizedBox(width: 10),
                    _buildUndoRedo(state),
                    _buildCompareButton(state),
                    Tooltip(
                      message: "Compact mode: a small window that stays on top",
                      child: IconButton(
                        icon: const Icon(FluentIcons.mini_contract, size: 14),
                        onPressed: () => _setCompact(true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _buildMasterToggle(state, l),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
              pane: NavigationPane(
                selected: _selectedIndex,
                onChanged: (i) => setState(() => _selectedIndex = i),
                // Always "expanded" mode; the menu button below only changes the
                // pane's width. Switching fluent_ui's display mode (its own menu
                // button) moves the pane and pages in the widget tree, and
                // Flutter's Windows accessibility bridge crashes on that update
                // (AccessibilityBridge::CreateRemoveReparentedNodesUpdate, Flutter
                // 3.47) whenever another app reads the UI tree. A width change
                // moves nothing, so it is safe.
                displayMode: PaneDisplayMode.expanded,
                size: NavigationPaneSize(
                  compactWidth: _collapsedPaneWidth,
                  openWidth: _paneCollapsed ? _collapsedPaneWidth : 212,
                ),
                items: [
                  _nav('home', 'Home', const HomePage()),
                  _nav('speaker', l.navOutput, const OutputPage()),
                  _nav('equalizer', l.navEqualizer, const EqualizerPage()),
                  _nav('note', l.navTone, const TonePage()),
                  _nav('planet', l.navSpatial, const SpatialPage()),
                  _nav('gauge', l.navDynamics, const DynamicsPage()),
                ],
                footerItems: [
                  _nav('faders', 'Mixer', const MixerPage()),
                  _nav('mic', 'Voice', const VoicePage()),
                  _nav('speech', 'Text to speech', const TtsPage()),
                  _nav('pads', 'Soundboard', const SoundboardPage()),
                  _nav('gem', 'Remaster & Cleanify', const RemasterHubPage()),
                  _nav('saw', 'Zaagify', const ZaagPage()),
                  _nav('headphones', l.navDevices, const DevicesPage()),
                  _nav('layers', l.navPresets, const PresetPage()),
                  _nav('shield', l.navDriverStatus, const DriverPage()),
                  _nav('keyboard', 'Shortcuts & Backups', const SettingsPage()),
                  // Keep last: _updatesIndex points here.
                  _nav('cloud', 'Updates', const UpdatesPage()),
                ],
              ),
            ),
            const Positioned.fill(child: ZaagEditorPanel()),
            const Positioned.fill(child: KickDesignerPanel()),
          ],
        ),
      ),
    );
  }

  // ---- 2.9: collapsible side pane (width only, see the note in build) ----

  /// 6 + 12 + 24 + 12 + 6: item margin, icon padding, icon.
  static const _collapsedPaneWidth = 60.0;
  bool _paneCollapsed = UiPrefs.getBool('paneCollapsed');

  void _togglePane() {
    setState(() => _paneCollapsed = !_paneCollapsed);
    UiPrefs.setBool('paneCollapsed', _paneCollapsed);
  }

  /// A pane item. The icon always carries a tooltip (useful when the pane is
  /// narrow), so collapsing changes nothing in the tree but the width.
  PaneItem _nav(String icon, String name, Widget body) => PaneItem(
    icon: Tooltip(
      message: name,
      child: Bouncy(lift: 1.2, child: Icon3D(icon, size: 24)),
    ),
    title: Text(name),
    body: body,
  );

  /// The title: the menu button, the status light, the app's name, the
  /// edition's and the support link. The title bar gives it about half the
  /// window and hides all of it when it is wider, so on a narrow window the
  /// app's name steps aside for the support link (the window's own title
  /// shows the name), and narrower still the link is its heart alone.
  Widget _titleRow(S l, double width) {
    // (With the real fonts the full title is about 470 px wide, without the
    // app's name about 350; each step keeps about 50 px to spare.)
    final room = width / 2;
    final full = room >= 520;
    final text = room >= 400;
    final heart = room >= 335;
    final name = full || !heart;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _paneButton(),
        const SizedBox(width: 6),
        const StatusIndicator(),
        const SizedBox(width: 10),
        if (name) ...[
          Text(
            l.appTitle,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppColors.accent,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(width: 8),
        ],
        const Padding(padding: EdgeInsets.only(top: 4), child: EditionName()),
        if (heart) ...[
          const SizedBox(width: 12),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: KofiButton(
              onPressed: () => openUrl(kKofiUrl),
              showText: text,
            ),
          ),
        ],
      ],
    );
  }

  Widget _paneButton() => Tooltip(
    message: _paneCollapsed ? 'Show menu names' : 'Hide menu names',
    child: IconButton(
      icon: const Icon(FluentIcons.global_nav_button, size: 14),
      onPressed: _togglePane,
    ),
  );

  Widget _buildMasterToggle(ViperState state, S l) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l.master,
          style: TextStyle(
            fontSize: 12,
            color: state.masterEnabled
                ? AppColors.accent
                : AppColors.disabledText,
          ),
        ),
        const SizedBox(width: 8),
        ToggleSwitch(
          checked: state.masterEnabled,
          onChanged: (v) => state.masterEnabled = v,
        ),
      ],
    );
  }
}

/// Wraps the whole app (pages, dialogs, overlays) in [ExcludeSemantics]; see
/// the note at FluentApp.builder.
Widget noSemanticsBuilder(BuildContext context, Widget? child) =>
    ExcludeSemantics(child: child ?? const SizedBox.shrink());
