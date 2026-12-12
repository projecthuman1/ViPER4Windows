import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/soundboard/soundboard_models.dart';
import 'package:viper4windows/services/soundboard/soundboard_service.dart';

void main() {
  test('settings round-trip through JSON', () {
    final s = SoundboardSettings()
      ..masterVolume = 0.7
      ..safeVolume = false
      ..playToMic = false
      ..hearIt = true
      ..hearVolume = 0.3
      ..overlap = false
      ..repress = RepressAction.stop;
    s.defaultFx
      ..on = true
      ..pitch = -5;
    s.sounds = [
      Sound(
        id: 'sabcdefghij',
        name: 'Metal pipe',
        file: 'Metal pipe.mp3',
        volume: 1.5,
        hotkey: const HotkeyBinding(modCtrl, 0x61),
        fxMode: SoundFxMode.custom,
        loop: true,
        trimStart: 0.5,
        trimEnd: 2,
        sourceUrl: 'https://www.myinstants.com/media/sounds/x.mp3',
        sourcePage: 'https://www.myinstants.com/en/instant/x/',
        analysis: const SoundAnalysis(
          key: 'k',
          lufs: -7.9,
          maxMomentary: -4.1,
          maxShortTerm: -6,
          peakDb: -0.1,
          duration: 2.31,
        ),
      )..fxCustom.ringHz = 50,
    ];
    final j = jsonDecode(jsonEncode(s.toJson())) as Map;
    expect(j['version'], 1);
    expect(j['repress'], 'stop');
    expect((j['sounds'] as List).single['fx'], 'custom');
    final back = SoundboardSettings()..load(j);
    expect(jsonEncode(back.toJson()), jsonEncode(s.toJson()));
    final b = back.sounds.single;
    expect(b.hotkey!.text, 'Ctrl + Num 1');
    expect(b.fxCustom.ringHz, 50);
    expect(b.analysis!.lufs, -7.9);
    expect(b.missing, isFalse);
  });

  test('values are clamped and unknown choices fall back', () {
    final s = SoundboardSettings()
      ..load({
        'masterVolume': 3,
        'hearVolume': -1,
        'repress': 'explode',
        'sounds': [
          {
            'id': 'sabcdefghij',
            'file': 'a.mp3',
            'volume': 9,
            'fx': 'weird',
            'trimStart': -4,
            'trimEnd': 99999,
          },
          {
            'id': 'sbbbbbbbbbb',
            'file': 'b.mp3',
            'volume': -1,
            'trimStart': 5,
            'trimEnd': 3, // before the start: to the end
          },
          {'file': 42}, // no file: dropped
          'nonsense',
        ],
      });
    expect(s.masterVolume, 1);
    expect(s.hearVolume, 0);
    expect(s.repress, RepressAction.restart);
    expect(s.sounds, hasLength(2));
    final a = s.sounds[0];
    expect(a.volume, 2);
    expect(a.fxMode, SoundFxMode.boardDefault);
    expect(a.trimStart, 0);
    expect(a.trimEnd, 3600);
    expect(a.name, 'a'); // from the file name
    final b = s.sounds[1];
    expect(b.volume, 0);
    expect(b.trimStart, 5);
    expect(b.trimEnd, 0);
    expect(SoundFxMode.parse('none'), SoundFxMode.none);
    expect(RepressAction.parse('stop'), RepressAction.stop);
  });

  test('a path or ".." as the file is never opened', () {
    final s = SoundboardSettings()
      ..load({
        'sounds': [
          {'id': 'saaaaaaaaaa', 'name': 'A', 'file': r'C:\Windows\x.wav'},
          {'id': 'sbbbbbbbbbb', 'name': 'B', 'file': '..\\x.wav'},
          {'id': 'scccccccccc', 'name': 'C', 'file': 'a/b.wav'},
          {'id': 'sdddddddddd', 'name': 'D', 'file': 'ok.wav'},
        ],
      });
    expect(s.sounds.map((x) => x.missing), [true, true, true, false]);
    // Not written back either.
    for (final x in s.sounds.take(3)) {
      expect(x.file, isEmpty);
    }
  });

  test('duplicate or bad ids get a new one', () {
    final s = SoundboardSettings()
      ..load({
        'sounds': [
          {'id': 'saaaaaaaaaa', 'file': 'a.mp3'},
          {'id': 'saaaaaaaaaa', 'file': 'b.mp3'},
          {'id': 'C:/evil', 'file': 'c.mp3'},
        ],
      });
    final ids = s.sounds.map((x) => x.id).toList();
    expect(ids.toSet(), hasLength(3));
    expect(ids.first, 'saaaaaaaaaa');
    for (final id in ids) {
      expect(id, matches(RegExp(r'^s[0-9a-z]{10}$')));
    }
  });

  group('soundboard.json on disk', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final sb = SoundboardService.instance;
    late Directory dir;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('v4w_sb_model_');
      sb
        ..settingsPath = '${dir.path}\\soundboard.json'
        ..soundsDir = '${dir.path}\\Soundboard'
        ..previewDir = '${dir.path}\\preview'
        ..autoWarm = false
        ..renderInIsolate = false;
      HotkeyService.instance.settingsPath = '${dir.path}\\hotkeys.json';
      messenger.setMockMethodCallHandler(
        const MethodChannel('v4w/hotkeys'),
        (c) async => true,
      );
    });
    tearDown(() {
      messenger.setMockMethodCallHandler(
        const MethodChannel('v4w/hotkeys'),
        null,
      );
      dir.deleteSync(recursive: true);
    });

    test('a damaged file is kept as .bad and the defaults are used', () async {
      File(sb.settingsPath).writeAsStringSync('{"sounds": [ oops');
      await sb.start();
      expect(sb.sounds, isEmpty);
      expect(sb.settings.safeVolume, isTrue);
      expect(File('${sb.settingsPath}.bad').existsSync(), isTrue);
      expect(File(sb.settingsPath).existsSync(), isFalse);
    });

    test('a byte-order mark is fine; missing files are marked', () async {
      Directory(sb.soundsDir).createSync(recursive: true);
      File('${sb.soundsDir}\\here.mp3').writeAsStringSync('x');
      File(sb.settingsPath).writeAsStringSync(
        '\uFEFF${jsonEncode({
          'safeVolume': false,
          'sounds': [
            {'id': 'saaaaaaaaaa', 'file': 'here.mp3'},
            {'id': 'sbbbbbbbbbb', 'file': 'gone.mp3'},
          ],
        })}',
      );
      await sb.start();
      expect(sb.settings.safeVolume, isFalse);
      expect(sb.sounds.map((s) => s.missing), [false, true]);
    });
  });

  test('a shortcut the dialog could not make is dropped', () {
    HotkeyBinding? hotkey(Object? j) =>
        Sound.fromJson({'file': 'a.mp3', 'hotkey': j})!.hotkey;
    expect(hotkey({'mods': 0, 'vk': 0x41}), isNull); // plain A
    expect(hotkey({'mods': modShift, 'vk': 0x41}), isNull); // Shift + A
    expect(hotkey({'mods': 0x4000 | modCtrl, 'vk': 0x41}), isNull);
    expect(hotkey({'mods': modCtrl, 'vk': 0}), isNull);
    expect(hotkey({'mods': modCtrl, 'vk': 0x41})!.vk, 0x41);
    expect(hotkey({'mods': 0, 'vk': 0x61})!.vk, 0x61); // Num 1 alone
    expect(hotkey({'mods': 0, 'vk': 0x7C})!.vk, 0x7C); // F13 alone
  });

  test('a wrong value falls back alone, not the whole file', () {
    final s = SoundboardSettings()
      ..load({
        'safeVolume': 'yes',
        'playToMic': 1,
        'hearIt': false,
        'overlap': null,
        'defaultFx': {'on': 'x', 'pitch': 'high'},
        'sounds': [
          {
            'id': 'saaaaaaaaaa',
            'file': 'a.mp3',
            'fxCustom': {'pitch': 'x'},
            'hotkey': {'mods': 2, 'vk': 65, 'enabled': 'no'},
          },
        ],
      });
    expect(s.safeVolume, isTrue);
    expect(s.playToMic, isTrue);
    expect(s.hearIt, isFalse);
    expect(s.overlap, isTrue);
    expect(s.defaultFx.on, isFalse);
    expect(s.sounds.single.fxCustom.pitch, 0);
    expect(s.sounds.single.hotkey!.enabled, isTrue);
  });

  test('a broken entry is still there after a save and a load', () {
    final s = SoundboardSettings()
      ..load({
        'sounds': [
          {'id': 'saaaaaaaaaa', 'name': 'A', 'file': r'C:\Windows\x.wav'},
        ],
      });
    final again = SoundboardSettings()
      ..load(jsonDecode(jsonEncode(s.toJson())) as Map);
    expect(again.sounds.single.name, 'A');
    expect(again.sounds.single.missing, isTrue);
    expect(again.sounds.single.file, isEmpty);
  });
}
