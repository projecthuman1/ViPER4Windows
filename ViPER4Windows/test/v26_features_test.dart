import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/models/starter_presets.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/backup_service.dart';
import 'package:viper4windows/services/hotkey_service.dart';

void main() {
  group('starter presets', () {
    test('names are unique and Flat turns everything off', () {
      final names = starterPresets.map((p) => p.name).toSet();
      expect(names.length, starterPresets.length);
      expect(enabledEffects(starterPresetNamed('Flat')!.settings), isEmpty);
    });

    test('every preset loads into the model and stays in range', () {
      for (final p in starterPresets) {
        final m = ModeState()..loadFromJson(p.document({'outputVolume': 80}));
        final round = m.toJson();
        // Values survive a round trip (nothing was clamped away).
        for (final entry in p.settings.entries) {
          final saved = round[entry.key] as Map<String, dynamic>;
          (entry.value as Map).forEach((k, v) {
            if (v is List) {
              expect(saved[k], v, reason: '${p.name}.${entry.key}.$k');
            } else {
              expect(saved[k], v, reason: '${p.name}.${entry.key}.$k');
            }
          });
        }
        expect(round['masterLimiter']['outputVolume'], 80, reason: p.name);
      }
    });

    test('enabledEffects lists what a preset turns on', () {
      expect(
        enabledEffects(starterPresetNamed('Music')!.settings),
        containsAll(['Equalizer', 'Bass', 'Clarity', 'Crossfeed']),
      );
    });
  });

  group('hotkeys', () {
    test('binding text', () {
      expect(
        const HotkeyBinding(modCtrl | modAlt, 0x56).text,
        'Ctrl + Alt + V',
      );
      expect(
        const HotkeyBinding(modWin | modShift, 0x71).text,
        'Shift + Win + F2',
      );
      expect(const HotkeyBinding(modCtrl, 0x27).text, 'Ctrl + Right');
    });

    test('Flutter keys map to Windows virtual-key codes', () {
      expect(vkFromLogicalKey(LogicalKeyboardKey.keyV), 0x56);
      expect(vkFromLogicalKey(LogicalKeyboardKey.digit7), 0x37);
      expect(vkFromLogicalKey(LogicalKeyboardKey.f5), 0x74);
      expect(vkFromLogicalKey(LogicalKeyboardKey.arrowLeft), 0x25);
      expect(vkFromLogicalKey(LogicalKeyboardKey.controlLeft), isNull);
    });

    test('bindings round-trip through JSON', () {
      const b = HotkeyBinding(modCtrl | modAlt, 0x42, enabled: false);
      final back = HotkeyBinding.fromJson(jsonDecode(jsonEncode(b.toJson())))!;
      expect([back.mods, back.vk, back.enabled], [b.mods, b.vk, false]);
    });
  });

  group('backup restore refuses bad files', () {
    final bk = BackupService.instance;
    Uint8List bytes(Object o) =>
        Uint8List.fromList(utf8.encode(o is String ? o : jsonEncode(o)));

    test('not a backup', () async {
      expect(await bk.restoreBytes(bytes('hello')), isNotNull);
      expect(await bk.restoreBytes(bytes({'format': 'other'})), isNotNull);
    });

    test('no settings inside / only unsafe paths', () async {
      final err = await bk.restoreBytes(
        bytes({
          'format': 'viper4windows-backup',
          'files': {
            '../evil.txt': base64Encode([1]),
            'Preset/../../x.json': base64Encode([1]),
            'C:/Windows/x.dll': base64Encode([1]),
          },
        }),
      );
      expect(err, 'The backup has no settings in it.');
    });
  });
}
