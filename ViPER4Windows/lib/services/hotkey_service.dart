import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:viper4windows/services/file_logger.dart';

/// Things a shortcut can do.
enum HotkeyAction {
  toggleEffects('Turn effects on/off'),
  compare('A/B compare (effects off at the same loudness)'),
  nextPreset('Next preset'),
  previousPreset('Previous preset'),
  muteMic('Mute/unmute the Microphone channel (Mixer)'),
  showWindow('Show the ViPER4Windows window'),
  voiceChanger('Turn the voice changer on/off'),
  nextVoice('Next voice changer voice'),
  ttsOpen('Text to speech: open the window to type'),
  ttsRepeat('Text to speech: say the last phrase again'),
  ttsStop('Text to speech: stop speaking');

  const HotkeyAction(this.label);
  final String label;
}

// RegisterHotKey modifier flags.
const modAlt = 0x1, modCtrl = 0x2, modShift = 0x4, modWin = 0x8;

class HotkeyBinding {
  final int mods;
  final int vk;
  final bool enabled;
  const HotkeyBinding(this.mods, this.vk, {this.enabled = true});

  HotkeyBinding copyWith({int? mods, int? vk, bool? enabled}) => HotkeyBinding(
    mods ?? this.mods,
    vk ?? this.vk,
    enabled: enabled ?? this.enabled,
  );

  Map<String, dynamic> toJson() => {'mods': mods, 'vk': vk, 'enabled': enabled};

  static HotkeyBinding? fromJson(Object? j) {
    if (j is! Map) return null;
    final mods = j['mods'], vk = j['vk'];
    if (mods is! int || vk is! int) return null;
    return HotkeyBinding(mods, vk, enabled: j['enabled'] as bool? ?? true);
  }

  String get text {
    final parts = <String>[
      if (mods & modCtrl != 0) 'Ctrl',
      if (mods & modAlt != 0) 'Alt',
      if (mods & modShift != 0) 'Shift',
      if (mods & modWin != 0) 'Win',
      vkName(vk),
    ];
    return parts.join(' + ');
  }
}

const _defaults = <HotkeyAction, HotkeyBinding>{
  HotkeyAction.toggleEffects: HotkeyBinding(modCtrl | modAlt, 0x56), // V
  HotkeyAction.compare: HotkeyBinding(modCtrl | modAlt, 0x42), // B
  HotkeyAction.nextPreset: HotkeyBinding(modCtrl | modAlt, 0x27), // Right
  HotkeyAction.previousPreset: HotkeyBinding(modCtrl | modAlt, 0x25), // Left
  HotkeyAction.muteMic: HotkeyBinding(modCtrl | modAlt, 0x4D), // M
  HotkeyAction.showWindow: HotkeyBinding(
    modCtrl | modAlt,
    0x4F, // O
    enabled: false,
  ),
  HotkeyAction.voiceChanger: HotkeyBinding(modCtrl | modAlt, 0x43), // C
  HotkeyAction.nextVoice: HotkeyBinding(modCtrl | modAlt, 0x4E), // N
  HotkeyAction.ttsOpen: HotkeyBinding(modCtrl | modAlt, 0x54), // T
  HotkeyAction.ttsRepeat: HotkeyBinding(modCtrl | modAlt, 0x52), // R
  HotkeyAction.ttsStop: HotkeyBinding(modCtrl | modAlt, 0x53), // S
};

const _named = <int, String>{
  0x20: 'Space',
  0x21: 'Page Up',
  0x22: 'Page Down',
  0x23: 'End',
  0x24: 'Home',
  0x25: 'Left',
  0x26: 'Up',
  0x27: 'Right',
  0x28: 'Down',
  0x2D: 'Insert',
  0x2E: 'Delete',
  0x13: 'Pause',
};

String vkName(int vk) {
  if ((vk >= 0x30 && vk <= 0x39) || (vk >= 0x41 && vk <= 0x5A)) {
    return String.fromCharCode(vk);
  }
  if (vk >= 0x60 && vk <= 0x69) return 'Num ${vk - 0x60}';
  if (vk >= 0x70 && vk <= 0x87) return 'F${vk - 0x6F}';
  return _named[vk] ?? '0x${vk.toRadixString(16)}';
}

/// Windows virtual-key code for a Flutter key, or null if not supported.
int? vkFromLogicalKey(LogicalKeyboardKey key) {
  final label = key.keyLabel;
  if (label.length == 1) {
    final c = label.toUpperCase().codeUnitAt(0);
    if ((c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A)) return c;
  }
  final f = RegExp(r'^F(\d{1,2})$').firstMatch(label);
  if (f != null) {
    final n = int.parse(f.group(1)!);
    if (n >= 1 && n <= 24) return 0x6F + n;
  }
  final num = RegExp(r'^Numpad (\d)$').firstMatch(label);
  if (num != null) return 0x60 + int.parse(num.group(1)!);
  const map = {
    'Space': 0x20,
    ' ': 0x20,
    'Page Up': 0x21,
    'Page Down': 0x22,
    'End': 0x23,
    'Home': 0x24,
    'Arrow Left': 0x25,
    'Arrow Up': 0x26,
    'Arrow Right': 0x27,
    'Arrow Down': 0x28,
    'Insert': 0x2D,
    'Delete': 0x2E,
    'Pause': 0x13,
  };
  return map[label];
}

/// System-wide shortcuts (work while a game has focus), saved in
/// %APPDATA%\ViPER4Windows\hotkeys.json.
class HotkeyService extends ChangeNotifier {
  HotkeyService._();
  static final HotkeyService instance = HotkeyService._();

  static const _channel = MethodChannel('v4w/hotkeys');
  final _log = AppLogger('Hotkeys');

  final Map<HotkeyAction, HotkeyBinding> bindings = Map.of(_defaults);

  /// Actions whose shortcut Windows refused (already used by another app).
  final Set<HotkeyAction> conflicts = {};

  /// Called when a shortcut is pressed.
  void Function(HotkeyAction action)? onAction;

  File get _file =>
      File('${Platform.environment['APPDATA']}\\ViPER4Windows\\hotkeys.json');

  Future<void> start() async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pressed') {
        final id = call.arguments as int;
        if (id >= 1 && id <= HotkeyAction.values.length) {
          final a = HotkeyAction.values[id - 1];
          _log.info('pressed: ${a.name}');
          onAction?.call(a);
        }
      }
      return null;
    });
    await reload();
  }

  Future<void> reload() async {
    bindings
      ..clear()
      ..addAll(_defaults);
    try {
      if (_file.existsSync()) {
        final j = jsonDecode(_file.readAsStringSync());
        final b = (j as Map)['bindings'];
        if (b is Map) {
          for (final a in HotkeyAction.values) {
            final v = HotkeyBinding.fromJson(b[a.name]);
            if (v != null) bindings[a] = v;
          }
        }
      }
    } catch (e) {
      _log.warning('load: $e');
    }
    await _apply();
  }

  void _save() {
    try {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'bindings': bindings.map((k, v) => MapEntry(k.name, v.toJson())),
        }),
      );
    } catch (e) {
      _log.warning('save: $e');
    }
  }

  Future<void> _apply() async {
    conflicts.clear();
    try {
      await _channel.invokeMethod('unregisterAll');
      for (final a in HotkeyAction.values) {
        final b = bindings[a]!;
        if (!b.enabled) continue;
        final ok =
            await _channel.invokeMethod<bool>('register', {
              'id': a.index + 1,
              'mods': b.mods,
              'vk': b.vk,
            }) ??
            false;
        if (!ok) conflicts.add(a);
      }
    } on PlatformException catch (e) {
      _log.error('register: ${e.message}');
    } on MissingPluginException {
      // Tests / platforms without the native side.
    }
    if (conflicts.isNotEmpty) {
      _log.warning('in use by another app: ${conflicts.map((a) => a.name)}');
    }
    notifyListeners();
  }

  Future<void> set(HotkeyAction a, HotkeyBinding b) async {
    bindings[a] = b;
    _save();
    await _apply();
  }

  Future<void> resetDefaults() async {
    bindings
      ..clear()
      ..addAll(_defaults);
    _save();
    await _apply();
  }
}
