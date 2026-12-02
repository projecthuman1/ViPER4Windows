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
import 'package:viper4windows/pages/mixer_page.dart';
import 'package:viper4windows/pages/remaster_page.dart';
import 'package:viper4windows/pages/output_page.dart';
import 'package:viper4windows/pages/preset_page.dart';
import 'package:viper4windows/pages/spatial_page.dart';
import 'package:viper4windows/pages/tone_page.dart';
import 'package:viper4windows/pages/updates_page.dart';
import 'package:viper4windows/services/app_lifecycle.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/update_service.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/status_indicator.dart';
import 'package:window_manager/window_manager.dart';

const _deepBg = Color(0xFF1A1A2E);
const _navBg = Color(0xFF0F3460);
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
    return FluentApp(
      title: 'ViPER4Windows',
      debugShowCheckedModeBanner: false,
      locale: _locale,
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        FluentLocalizations.delegate,
      ],
      supportedLocales: S.supportedLocales,
      themeMode: ThemeMode.dark,
      darkTheme: FluentThemeData(
        brightness: Brightness.dark,
        accentColor: Colors.purple,
        scaffoldBackgroundColor: _deepBg,
        navigationPaneTheme: NavigationPaneThemeData(
          backgroundColor: _navBg,
          highlightColor: AppColors.accent,
        ),
        fontFamily: 'Inter',
      ),
      home: _Shell(onLocaleChanged: _setLocale),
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
    _log.info('Shell initialized');
  }

  bool _quitting = false;

  /// Saves settings and exits (tray Quit, updater, `v4w-cli quit`).
  Future<void> _quit() async {
    if (_quitting) return;
    _quitting = true;
    _log.info('Quit requested');
    context.read<ViperState>().saveIfDirty();
    FileLogger.shared.flush();
    await _systemTray.destroy();
    // windowManager.destroy() crashed flutter_windows.dll (0xc0000005) when
    // the app was quit while hidden in the tray (installer / `v4w-cli quit`).
    // Settings are saved above, so end the process directly.
    exit(0);
  }

  // Index of the Updates pane: 5 items + 6th footer item.
  static const _updatesIndex = 10;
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
    UpdateService.instance.removeListener(_onUpdateChanged);
    _systemTray.destroy();
    super.dispose();
  }

  Rect? _lastBounds;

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
        }
      }
    });
  }

  Future<void> _updateTrayMenu() async {
    if (!mounted || _trayBusy) return;
    _trayBusy = true;
    try {
      final l = S.of(context);
      if (l == null) return;
      final menu = Menu();
      await menu.buildFrom([
        MenuItemLabel(
          label: l.trayShow,
          onClicked: (_) async {
            await _restoreWindow();
          },
        ),
        MenuItemLabel(
          label: 'Check for updates',
          onClicked: (_) async {
            await _restoreWindow();
            _checkForUpdates();
          },
        ),
        MenuSeparator(),
        MenuItemLabel(
          label: l.trayQuit,
          onClicked: (_) => _quit(),
        ),
      ]);
      await _systemTray.setContextMenu(menu);
    } finally {
      _trayBusy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<ViperState>();
    final l = S.of(context)!;

    return NavigationView(
      titleBar: TitleBar(
        isBackButtonVisible: false,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const StatusIndicator(),
            const SizedBox(width: 10),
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
            const Text(
              'Projecthuman1 Edition',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Color(0xFF00E676),
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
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
                    icon: UpdateService.instance.phase == UpdatePhase.checking
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: ProgressRing(strokeWidth: 2),
                          )
                        : const Icon(FluentIcons.sync, size: 14),
                    onPressed:
                        UpdateService.instance.phase == UpdatePhase.checking
                        ? null
                        : _checkForUpdates,
                  ),
                ),
              ),
            _buildLanguageMenu(context),
            const SizedBox(width: 8),
            _buildMasterToggle(state, l),
            const SizedBox(width: 8),
          ],
        ),
      ),
      pane: NavigationPane(
        selected: _selectedIndex,
        onChanged: (i) => setState(() => _selectedIndex = i),
        displayMode: PaneDisplayMode.compact,
        size: const NavigationPaneSize(compactWidth: 40, openWidth: 180),
        items: [
          PaneItem(
            icon: Icon(FluentIcons.volume2, size: 16.0),
            title: Text(l.navOutput),
            body: const OutputPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.equalizer, size: 16.0),
            title: Text(l.navEqualizer),
            body: const EqualizerPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.music_note, size: 16.0),
            title: Text(l.navTone),
            body: const TonePage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.communications, size: 16.0),
            title: Text(l.navSpatial),
            body: const SpatialPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.charticulator_linking_sequence, size: 16.0),
            title: Text(l.navDynamics),
            body: const DynamicsPage(),
          ),
        ],
        footerItems: [
          PaneItem(
            icon: Icon(FluentIcons.slider, size: 16.0),
            title: const Text('Mixer'),
            body: const MixerPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.music_in_collection_fill, size: 16.0),
            title: const Text('Remaster File'),
            body: const RemasterPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.speakers, size: 16.0),
            title: Text(l.navDevices),
            body: const DevicesPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.documentation, size: 16.0),
            title: Text(l.navPresets),
            body: const PresetPage(),
          ),
          PaneItem(
            icon: Icon(FluentIcons.info, size: 16.0),
            title: Text(l.navDriverStatus),
            body: const DriverPage(),
          ),
          // Keep last: _updatesIndex points here.
          PaneItem(
            icon: Icon(FluentIcons.cloud_download, size: 16.0),
            title: const Text('Updates'),
            body: const UpdatesPage(),
          ),
        ],
      ),
    );
  }

  Widget _buildLanguageMenu(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final isChinese = locale.languageCode == 'zh';
    final isSimplified = isChinese && locale.countryCode == 'CN';

    return Tooltip(
      message: 'Language / 语言',
      child: DropDownButton(
        leading: const Icon(FluentIcons.locale_language, size: 14),
        title: Text(
          isChinese ? '中文' : 'English',
          style: const TextStyle(fontSize: 11),
        ),
        items: [
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.locale_language, size: 14),
            text: const Text('简体中文 / Simplified'),
            selected: isSimplified,
            onPressed: () => widget.onLocaleChanged(const Locale('zh', 'CN')),
          ),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.locale_language, size: 14),
            text: const Text('繁體中文 / Traditional'),
            selected: isChinese && !isSimplified,
            onPressed: () => widget.onLocaleChanged(const Locale('zh', 'TW')),
          ),
          MenuFlyoutItem(
            leading: const Icon(FluentIcons.locale_language, size: 14),
            text: const Text('English / 英文'),
            selected: !isChinese,
            onPressed: () => widget.onLocaleChanged(const Locale('en')),
          ),
        ],
      ),
    );
  }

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
