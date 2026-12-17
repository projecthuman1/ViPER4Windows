import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:viper4windows/services/file_logger.dart';

/// Things a shortcut can do. New ones go at the end: a shortcut's id is its
/// index + 1.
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
  ttsStop('Text to speech: stop speaking'),
  soundboardStop('Soundboard: stop all sounds'),
  soundboardOpen('Soundboard: open the window');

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
    final on = j['enabled'];
    return HotkeyBinding(mods, vk, enabled: on is bool ? on : true);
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
  HotkeyAction.soundboardStop: HotkeyBinding(modCtrl | modAlt, 0x58), // X
  HotkeyAction.soundboardOpen: HotkeyBinding(
    modCtrl | modAlt,
    0x50, // P
    enabled: false,
  ),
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
  0x6A: 'Num *',
  0x6B: 'Num +',
  0x6D: 'Num -',
  0x6E: 'Num .',
  0x6F: 'Num /',
};

/// The numpad's operator keys.
final _numpadOps = <LogicalKeyboardKey, int>{
  LogicalKeyboardKey.numpadMultiply: 0x6A,
  LogicalKeyboardKey.numpadAdd: 0x6B,
  LogicalKeyboardKey.numpadSubtract: 0x6D,
  LogicalKeyboardKey.numpadDecimal: 0x6E,
  LogicalKeyboardKey.numpadDivide: 0x6F,
};

/// Keys that may be a shortcut without Ctrl, Alt or Win (soundboard only):
/// F13-F24 and the numpad's digits and operators, which nothing types with.
bool isPlainHotkeyKey(int vk) =>
    (vk >= 0x7C && vk <= 0x87) || (vk >= 0x60 && vk <= 0x6F && vk != 0x6C);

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
  final op = _numpadOps[key];
  if (op != null) return op;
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

/// A soundboard sound's shortcut, as the soundboard hands it over.
class SoundHotkey {
  final String soundId;
  final String label; // the sound's name (UI only, never logged)
  final HotkeyBinding binding;
  const SoundHotkey(this.soundId, this.label, this.binding);
}

/// System-wide shortcuts (work while a game has focus), saved in
/// %APPDATA%\ViPER4Windows\hotkeys.json. The soundboard's per-sound
/// shortcuts are registered here too (ids from [soundIdBase]); they are
/// saved with the sounds, not in hotkeys.json.
class HotkeyService extends ChangeNotifier {
  HotkeyService._();
  static final HotkeyService instance = HotkeyService._();

  static const _channel = MethodChannel('v4w/hotkeys');
  final _log = AppLogger('Hotkeys');

  /// Ids of the soundboard's shortcuts: soundIdBase, soundIdBase + 1...
  /// (the actions use 1..HotkeyAction.values.length).
  static const soundIdBase = 0x1000;
  static const maxSoundHotkeys = 512;

  String settingsPath =
      '${Platform.environment['APPDATA']}\\ViPER4Windows\\hotkeys.json';

  final Map<HotkeyAction, HotkeyBinding> bindings = Map.of(_defaults);

  /// Actions whose shortcut Windows refused (already used by another app).
  final Set<HotkeyAction> conflicts = {};

  /// Called when a shortcut is pressed.
  void Function(HotkeyAction action)? onAction;

  /// The soundboard's shortcuts (set by the soundboard when it starts).
  List<SoundHotkey> Function()? soundHotkeys;

  /// Whether those work now (the soundboard's "Disable shortcuts").
  bool Function()? soundHotkeysOn;

  /// Called with a sound's id when its shortcut is pressed.
  void Function(String soundId)? onSound;

  /// Sounds whose shortcut Windows refused.
  final Set<String> soundConflicts = {};

  final Map<int, String> _soundIds = {}; // registered id -> sound id
  Future<void> _pending = Future.value();

  File get _file => File(settingsPath);

  Future<void> start() async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'pressed') pressed(call.arguments as int);
      return null;
    });
    await reload();
  }

  /// While a shortcut is being picked: every shortcut is unregistered (a
  /// registered one would never reach the dialog, and would fire instead).
  int _suspended = 0;
  bool get suspended => _suspended > 0;

  /// Turns every shortcut off until [resume] (calls nest).
  Future<void> suspend() {
    _suspended++;
    return _apply();
  }

  Future<void> resume() {
    if (_suspended > 0) _suspended--;
    return _apply();
  }

  /// Sound id -> what in this app already has its shortcut.
  final Map<String, String> _soundTakenBy = {};

  /// Why [soundId]'s shortcut doesn't work, or null when it does.
  String? soundConflictText(String soundId) {
    if (!soundConflicts.contains(soundId)) return null;
    final who = _soundTakenBy[soundId];
    return who != null
        ? 'Already used by "$who".'
        : 'Windows refused it: another app uses this shortcut.';
  }

  /// A shortcut with the id [id] was pressed.
  void pressed(int id) {
    if (suspended) return;
    if (id >= 1 && id <= HotkeyAction.values.length) {
      final a = HotkeyAction.values[id - 1];
      _log.info('pressed: ${a.name}');
      onAction?.call(a);
      return;
    }
    final sound = _soundIds[id];
    if (sound != null) {
      _log.info('pressed: sound ${id - soundIdBase}');
      onSound?.call(sound);
    }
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

  /// Registers every shortcut again (after the soundboard's changed).
  Future<void> refresh() => _apply();

  /// One registration pass at a time: each starts with unregisterAll, so
  /// two running together would leave a mix of both.
  Future<void> _apply() {
    _pending = _pending.then((_) => _applyNow()).catchError((Object e) {
      _log.error('apply: $e');
    });
    return _pending;
  }

  Future<void> _applyNow() async {
    if (suspended) {
      try {
        await _channel.invokeMethod('unregisterAll');
      } on PlatformException catch (e) {
        _log.error('unregister: ${e.message}');
      } on MissingPluginException {
        // Tests / platforms without the native side.
      }
      return;
    }
    conflicts.clear();
    soundConflicts.clear();
    _soundTakenBy.clear();
    _soundIds.clear();
    final sounds = soundHotkeysOn?.call() ?? true
        ? soundHotkeys?.call() ?? const <SoundHotkey>[]
        : const <SoundHotkey>[];
    try {
      await _channel.invokeMethod('unregisterAll');
      // Which shortcut is ours already, so a sound with the same one is
      // shown as taken by it (not by "another app").
      final taken = <String, String>{};
      String keyOf(HotkeyBinding b) => '${b.mods}:${b.vk}';
      for (final a in HotkeyAction.values) {
        final b = bindings[a]!;
        if (!b.enabled) continue;
        if (await _register(a.index + 1, b)) {
          taken[keyOf(b)] = a.label;
        } else {
          conflicts.add(a);
        }
      }
      var i = 0;
      for (final s in sounds) {
        if (!s.binding.enabled) continue;
        if (i >= maxSoundHotkeys) break;
        final who = taken[keyOf(s.binding)];
        if (who != null) {
          soundConflicts.add(s.soundId);
          _soundTakenBy[s.soundId] = who;
          continue;
        }
        final id = soundIdBase + i++;
        _soundIds[id] = s.soundId;
        if (await _register(id, s.binding)) {
          taken[keyOf(s.binding)] = 'Soundboard: ${s.label}';
        } else {
          soundConflicts.add(s.soundId);
        }
      }
    } on PlatformException catch (e) {
      _log.error('register: ${e.message}');
    } on MissingPluginException {
      // Tests / platforms without the native side.
    }
    if (conflicts.isNotEmpty) {
      _log.warning('in use by another app: ${conflicts.map((a) => a.name)}');
    }
    if (soundConflicts.isNotEmpty) {
      _log.warning('sound shortcuts in use: ${soundConflicts.length}');
    }
    notifyListeners();
  }

  Future<bool> _register(int id, HotkeyBinding b) async =>
      await _channel.invokeMethod<bool>('register', {
        'id': id,
        'mods': b.mods,
        'vk': b.vk,
      }) ??
      false;

  /// What already uses the enabled shortcut [mods] + [vk]: an action's
  /// label or "Soundboard: name of the sound", or null when it is free.
  String? whoUses(
    int mods,
    int vk, {
    HotkeyAction? ignoreAction,
    String? ignoreSoundId,
  }) {
    bool same(HotkeyBinding b) => b.enabled && b.mods == mods && b.vk == vk;
    for (final a in HotkeyAction.values) {
      if (a != ignoreAction && same(bindings[a]!)) return a.label;
    }
    for (final s in soundHotkeys?.call() ?? const <SoundHotkey>[]) {
      if (s.soundId != ignoreSoundId && same(s.binding)) {
        return 'Soundboard: ${s.label}';
      }
    }
    return null;
  }

  /// Turns [a]'s shortcut on or off. Turning it on while something else
  /// here uses the same keys leaves it off and returns what uses them.
  Future<String?> setEnabled(HotkeyAction a, bool on) async {
    final b = bindings[a]!;
    if (on) {
      final who = whoUses(b.mods, b.vk, ignoreAction: a);
      if (who != null) return who;
    }
    await set(a, b.copyWith(enabled: on));
    return null;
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
