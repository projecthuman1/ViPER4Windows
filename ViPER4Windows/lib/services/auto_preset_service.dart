import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/file_logger.dart';

class AutoPresetRule {
  final String exe; // lower-case file name, e.g. "cs2.exe"
  final String preset;
  const AutoPresetRule(this.exe, this.preset);

  Map<String, dynamic> toJson() => {'exe': exe, 'preset': preset};
}

final _user32 = DynamicLibrary.open('user32.dll');
final _kernel32 = DynamicLibrary.open('kernel32.dll');
final _getForegroundWindow = _user32
    .lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');
final _getWindowThreadProcessId = _user32
    .lookupFunction<
      Uint32 Function(IntPtr, Pointer<Uint32>),
      int Function(int, Pointer<Uint32>)
    >('GetWindowThreadProcessId');
final _openProcess = _kernel32
    .lookupFunction<
      IntPtr Function(Uint32, Int32, Uint32),
      int Function(int, int, int)
    >('OpenProcess');
final _queryImageName = _kernel32
    .lookupFunction<
      Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>),
      int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)
    >('QueryFullProcessImageNameW');
final _closeHandle = _kernel32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

/// File name of the app whose window is in front, lower-case ('' if none).
String foregroundExe() {
  final hwnd = _getForegroundWindow();
  if (hwnd == 0) return '';
  final pidPtr = calloc<Uint32>();
  final buf = calloc<Uint16>(1024).cast<Utf16>();
  final len = calloc<Uint32>()..value = 1024;
  try {
    _getWindowThreadProcessId(hwnd, pidPtr);
    if (pidPtr.value == 0) return '';
    const queryLimited = 0x1000;
    final h = _openProcess(queryLimited, 0, pidPtr.value);
    if (h == 0) return '';
    try {
      if (_queryImageName(h, 0, buf, len) == 0) return '';
      final path = buf.toDartString(length: len.value);
      return path.split('\\').last.toLowerCase();
    } finally {
      _closeHandle(h);
    }
  } finally {
    calloc.free(pidPtr);
    calloc.free(buf);
    calloc.free(len);
  }
}

/// Switches presets automatically by the app in front, e.g. "Gaming" while
/// a game is focused. When you leave the app, your previous settings come
/// back (or the "otherwise" preset, if you picked one).
class AutoPresetService extends ChangeNotifier {
  AutoPresetService._();
  static final AutoPresetService instance = AutoPresetService._();

  final _log = AppLogger('AutoPreset');
  ViperState? _state;
  Timer? _timer;

  void stop() => _timer?.cancel();

  bool enabled = false;
  String fallback = ''; // '' = restore what you had before
  final List<AutoPresetRule> rules = [];

  /// Apps seen in front recently (for the "add app" list).
  final List<String> recentApps = [];

  String _lastExe = '';
  AutoPresetRule? _activeRule;
  Map<String, dynamic>? _before;
  String _beforeName = '';

  static const _ignore = {
    'viper4windows.exe',
    'explorer.exe',
    'searchhost.exe',
    'startmenuexperiencehost.exe',
    'shellexperiencehost.exe',
    'lockapp.exe',
    'applicationframehost.exe',
    'textinputhost.exe',
  };

  File get _file => File(
    '${Platform.environment['APPDATA']}\\ViPER4Windows\\autopresets.json',
  );

  void start(ViperState state) {
    _state = state;
    load();
    _timer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _poll());
  }

  void load() {
    rules.clear();
    try {
      if (!_file.existsSync()) return;
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      enabled = j['enabled'] as bool? ?? false;
      fallback = j['fallback'] as String? ?? '';
      for (final r in (j['rules'] as List? ?? const [])) {
        final m = r as Map;
        final exe = (m['exe'] as String? ?? '').toLowerCase();
        final p = m['preset'] as String? ?? '';
        if (exe.isNotEmpty && p.isNotEmpty) rules.add(AutoPresetRule(exe, p));
      }
    } catch (e) {
      _log.warning('load: $e');
    }
    notifyListeners();
  }

  void _save() {
    try {
      _file.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'enabled': enabled,
          'fallback': fallback,
          'rules': rules.map((r) => r.toJson()).toList(),
        }),
      );
    } catch (e) {
      _log.warning('save: $e');
    }
    notifyListeners();
  }

  void setEnabled(bool v) {
    enabled = v;
    if (!v) _leaveRule();
    _save();
  }

  void setFallback(String v) {
    fallback = v;
    _save();
  }

  void setRule(String exe, String preset) {
    exe = exe.trim().toLowerCase();
    if (exe.isEmpty) return;
    if (!exe.endsWith('.exe')) exe = '$exe.exe';
    rules.removeWhere((r) => r.exe == exe);
    rules.add(AutoPresetRule(exe, preset));
    rules.sort((a, b) => a.exe.compareTo(b.exe));
    _lastExe = ''; // re-evaluate now
    _save();
  }

  void removeRule(String exe) {
    rules.removeWhere((r) => r.exe == exe);
    if (_activeRule?.exe == exe) _leaveRule();
    _save();
  }

  void _poll() {
    String exe;
    try {
      exe = foregroundExe();
    } catch (_) {
      return;
    }
    if (exe.isEmpty || exe == _lastExe) return;
    _lastExe = exe;
    if (!_ignore.contains(exe)) {
      recentApps.remove(exe);
      recentApps.insert(0, exe);
      if (recentApps.length > 15) recentApps.removeLast();
      notifyListeners();
    } else {
      return; // the taskbar, start menu, this app: keep the current preset
    }
    if (!enabled || _state == null) return;

    AutoPresetRule? rule;
    for (final r in rules) {
      if (r.exe == exe) rule = r;
    }
    if (rule != null) {
      if (_activeRule == null) {
        _before = _state!.active.toJson();
        _beforeName = _state!.activePresetName;
      }
      if (_activeRule?.preset != rule.preset ||
          _state!.activePresetName != rule.preset) {
        _log.info('$exe in front -> ${rule.preset}');
        _state!.applyNamedPreset(rule.preset);
      }
      _activeRule = rule;
    } else {
      _leaveRule();
    }
  }

  void _leaveRule() {
    if (_activeRule == null || _state == null) return;
    _activeRule = null;
    if (fallback.isNotEmpty) {
      _log.info('back to "$fallback"');
      _state!.applyNamedPreset(fallback);
    } else if (_before != null) {
      _log.info('back to the previous settings');
      _state!.applyPresetJson(_before!, _beforeName);
    }
    _before = null;
  }
}
