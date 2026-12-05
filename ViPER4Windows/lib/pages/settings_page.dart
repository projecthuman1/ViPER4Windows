import 'package:file_picker/file_picker.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/auto_preset_service.dart';
import 'package:viper4windows/services/app_lifecycle.dart';
import 'package:viper4windows/services/backup_service.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/diagnostics_dialog.dart';
import 'package:viper4windows/widgets/setup_wizard.dart';

/// Keyboard shortcuts and settings backups.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _hk = HotkeyService.instance;
  final _bk = BackupService.instance;

  @override
  void initState() {
    super.initState();
    _hk.addListener(_changed);
    _bk.addListener(_changed);
  }

  @override
  void dispose() {
    _hk.removeListener(_changed);
    _bk.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Widget _card({required Widget child}) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 16),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AppColors.cardBackground,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: AppColors.cardBorder),
    ),
    child: child,
  );

  Widget _heading(String t) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Text(
      t,
      style: const TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: AppColors.enabledText,
      ),
    ),
  );

  Widget _sub(String t) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(
      t,
      style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
    ),
  );

  void _info(String title, {bool error = false}) {
    displayInfoBar(
      context,
      builder: (ctx, close) => InfoBar(
        title: Text(title),
        severity: error ? InfoBarSeverity.error : InfoBarSeverity.success,
        action: IconButton(
          icon: const Icon(FluentIcons.clear),
          onPressed: close,
        ),
      ),
    );
  }

  // ---- Shortcuts --------------------------------------------------------

  Future<void> _capture(HotkeyAction a) async {
    final result = await showDialog<HotkeyBinding>(
      context: context,
      builder: (ctx) => _CaptureDialog(action: a),
    );
    if (result == null) return;
    for (final other in HotkeyAction.values) {
      final b = _hk.bindings[other]!;
      if (other != a &&
          b.enabled &&
          b.mods == result.mods &&
          b.vk == result.vk) {
        _info(
          '${result.text} is already used for "${other.label}".',
          error: true,
        );
        return;
      }
    }
    await _hk.set(a, result);
    if (_hk.conflicts.contains(a)) {
      _info(
        '${result.text} is already used by another app. Pick another one.',
        error: true,
      );
    }
  }

  Widget _shortcutRow(HotkeyAction a) {
    final b = _hk.bindings[a]!;
    final conflict = _hk.conflicts.contains(a);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          ToggleSwitch(
            checked: b.enabled,
            onChanged: (v) => _hk.set(a, b.copyWith(enabled: v)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              a.label,
              style: TextStyle(
                fontSize: 13,
                color: b.enabled
                    ? AppColors.enabledText
                    : AppColors.disabledText,
              ),
            ),
          ),
          if (conflict && b.enabled)
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: Tooltip(
                message: 'Another app already uses this shortcut',
                child: Icon(
                  FluentIcons.warning,
                  size: 14,
                  color: Color(0xFFFFAB40),
                ),
              ),
            ),
          Container(
            width: 170,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xFF0F1A33),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Text(
              b.text,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, fontFamily: 'Consolas'),
            ),
          ),
          const SizedBox(width: 8),
          Button(onPressed: () => _capture(a), child: const Text('Change')),
        ],
      ),
    );
  }

  // ---- Backups -----------------------------------------------------------

  Future<void> _backupNow() async {
    context.read<ViperState>().saveIfDirty();
    final f = await _bk.backupNow('manual');
    if (!mounted) return;
    _info(f == null ? 'Nothing to back up yet.' : 'Backup saved.');
  }

  Future<void> _export() async {
    context.read<ViperState>().saveIfDirty();
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Export ViPER4Windows backup',
      fileName: _bk.exportFileName(),
      bytes: _bk.exportBytes(),
      type: FileType.custom,
      allowedExtensions: ['v4wbackup'],
    );
    if (!mounted || uri == null) return;
    _info('Backup exported.');
  }

  Future<bool> _confirmRestore(String what) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => ContentDialog(
        title: const Text('Restore backup?'),
        content: Text(
          'Your settings, device settings and presets will be replaced by '
          'the ones from $what.\n\nYour current setup is backed up first, so '
          'you can go back.',
        ),
        actions: [
          Button(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx, false),
          ),
          FilledButton(
            child: const Text('Restore'),
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _restore(Future<String?> Function() op) async {
    final state = context.read<ViperState>();
    state.saveIfDirty();
    final err = await op();
    if (err == null) {
      await state.reloadFromDisk();
      await HotkeyService.instance.reload();
      AutoPresetService.instance.load();
      await VoiceService.instance.reload();
    }
    if (!mounted) return;
    _info(err ?? 'Backup restored.', error: err != null);
  }

  Future<void> _import() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Import ViPER4Windows backup',
      type: FileType.custom,
      allowedExtensions: ['v4wbackup'],
    );
    if (files.isEmpty || files.first.path == null) return;
    final path = files.first.path!;
    if (!await _confirmRestore(path.split(RegExp(r'[/\\]')).last)) return;
    await _restore(() async {
      final bytes = await files.first.readAsBytes();
      return _bk.restoreBytes(Uint8List.fromList(bytes));
    });
  }

  String _when(DateTime t) {
    String p(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${p(t.month)}-${p(t.day)} ${p(t.hour)}:${p(t.minute)}';
  }

  Widget _backupRow(BackupEntry e) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        const Icon(
          FluentIcons.history,
          size: 14,
          color: AppColors.subtitleText,
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 140,
          child: Text(_when(e.created), style: const TextStyle(fontSize: 13)),
        ),
        Expanded(
          child: Text(
            e.reason,
            style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
          ),
        ),
        Text(
          '${(e.size / 1024).ceil()} KB',
          style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
        ),
        const SizedBox(width: 12),
        Button(
          child: const Text('Restore'),
          onPressed: () async {
            if (!await _confirmRestore('the backup of ${_when(e.created)}')) {
              return;
            }
            await _restore(() => _bk.restoreFile(e.file));
          },
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final backups = _bk.list();
    return ScaffoldPage.scrollable(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Shortcuts & Backups',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: AppColors.accent,
          ),
        ),
        const SizedBox(height: 16),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _heading('Setup wizard'),
              _sub(
                'The short guide shown on first start: ViPER on your outputs, '
                'a starting sound, headphone correction and the microphone.',
              ),
              Button(
                onPressed: () async {
                  final r = await showSetupWizard(context);
                  if (r == WizardResult.openVoice) {
                    openPageHook?.call(PageIndex.voice);
                  }
                },
                child: const Text('Run setup wizard'),
              ),
            ],
          ),
        ),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _heading('Diagnostics'),
              _sub(
                'Something not working? Create a report with your versions, '
                'settings and the latest log lines, and attach it to a GitHub '
                'issue. You see the whole report before saving it; your user '
                'name and PC name are hidden.',
              ),
              Button(
                onPressed: () => showDiagnosticsDialog(context),
                child: const Text('Create diagnostics report...'),
              ),
            ],
          ),
        ),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _heading('Keyboard shortcuts'),
              _sub(
                'Work everywhere, also while a game is in front. They use '
                "Windows' standard shortcut system, so they don't read your "
                'other keystrokes.',
              ),
              for (final a in HotkeyAction.values) _shortcutRow(a),
              const SizedBox(height: 8),
              Button(
                onPressed: _hk.resetDefaults,
                child: const Text('Reset to defaults'),
              ),
            ],
          ),
        ),
        _card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _heading('Backups'),
              _sub(
                'Your settings, device settings, presets and DDC/convolver '
                'files are backed up automatically when the app starts and '
                'every 30 minutes (only when something changed). The last '
                '${BackupService.keep} are kept. Export a backup to keep it '
                'somewhere safe or move to another PC.',
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _backupNow,
                    child: const Text('Back up now'),
                  ),
                  Button(onPressed: _export, child: const Text('Export…')),
                  Button(
                    onPressed: _import,
                    child: const Text('Import / restore from file…'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (backups.isEmpty)
                const Text(
                  'No backups yet.',
                  style: TextStyle(color: AppColors.subtitleText),
                )
              else
                for (final e in backups) _backupRow(e),
            ],
          ),
        ),
      ],
    );
  }
}

/// Waits for a key combination with at least one modifier.
class _CaptureDialog extends StatefulWidget {
  const _CaptureDialog({required this.action});
  final HotkeyAction action;

  @override
  State<_CaptureDialog> createState() => _CaptureDialogState();
}

class _CaptureDialogState extends State<_CaptureDialog> {
  final _focus = FocusNode();
  String _hint = 'Press the keys now, e.g. Ctrl + Alt + V';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.handled;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.pop(context);
      return KeyEventResult.handled;
    }
    final kb = HardwareKeyboard.instance;
    var mods = 0;
    if (kb.isControlPressed) mods |= modCtrl;
    if (kb.isAltPressed) mods |= modAlt;
    if (kb.isShiftPressed) mods |= modShift;
    if (kb.isMetaPressed) mods |= modWin;
    final vk = vkFromLogicalKey(e.logicalKey);
    if (vk == null) return KeyEventResult.handled; // a modifier alone
    if (mods == 0 || mods == modShift) {
      setState(
        () => _hint =
            'Use Ctrl, Alt or Win with the key, so it '
            "doesn't get in the way of typing.",
      );
      return KeyEventResult.handled;
    }
    Navigator.pop(context, HotkeyBinding(mods, vk));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: ContentDialog(
        title: Text(widget.action.label),
        content: Text(_hint),
        actions: [
          Button(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }
}
