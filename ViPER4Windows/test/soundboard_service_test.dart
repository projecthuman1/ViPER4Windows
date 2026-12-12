import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/soundboard/soundboard_models.dart';
import 'package:viper4windows/services/soundboard/soundboard_service.dart';

const _sr = 48000;

/// [seconds] of a 440 Hz sine at 0.5, stereo.
Float32List _sine(double seconds) {
  final n = (seconds * _sr).round();
  final out = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    out[2 * i] = out[2 * i + 1] = 0.5 * math.sin(2 * math.pi * 440 * i / _sr);
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const stream = MethodChannel('v4w/stream');
  const hotkeys = MethodChannel('v4w/hotkeys');
  final sb = SoundboardService.instance;
  final hk = HotkeyService.instance;
  final calls = <MethodCall>[];
  final hkCalls = <String>[];
  var status = <String, double>{}; // what clipStatus answers
  var mic = true;
  var decodes = 0;
  var decodeSeconds = 1.0;
  late Directory dir;
  late File src;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('v4w_soundboard_');
    calls.clear();
    hkCalls.clear();
    status = {};
    mic = true;
    decodes = 0;
    decodeSeconds = 1.0;
    sb
      ..settingsPath = '${dir.path}\\soundboard.json'
      ..soundsDir = '${dir.path}\\Soundboard'
      ..previewDir = '${dir.path}\\preview'
      ..autoWarm = false
      ..renderInIsolate = false
      ..micReady = (() => mic)
      ..decode = (path, {filter}) async {
        decodes++;
        if (!File(path).existsSync()) throw StateError('no file');
        if (File(path).readAsStringSync().startsWith('BAD')) {
          throw StateError('not audio');
        }
        return _sine(decodeSeconds);
      };
    hk.settingsPath = '${dir.path}\\hotkeys.json';
    messenger.setMockMethodCallHandler(stream, (c) async {
      calls.add(c);
      return switch (c.method) {
        'clipStatus' => status,
        'clipRemaining' => 0.0,
        _ => true,
      };
    });
    messenger.setMockMethodCallHandler(hotkeys, (c) async {
      hkCalls.add(c.method);
      return true;
    });
    src = File('${dir.path}\\in\\honk.mp3')
      ..createSync(recursive: true)
      ..writeAsStringSync('fake mp3');
    await sb.start();
    calls.clear();
  });

  tearDown(() async {
    status = {};
    await sb.stopAll();
    messenger.setMockMethodCallHandler(stream, null);
    messenger.setMockMethodCallHandler(hotkeys, null);
    dir.deleteSync(recursive: true);
  });

  List<MethodCall> sent(String method) =>
      calls.where((c) => c.method == method).toList();
  Map args(MethodCall c) => c.arguments as Map;

  group('import', () {
    test('copies with a safe, unique name and leaves the source', () async {
      final a = await sb.importFile(src, name: 'Honk: the "best"');
      final b = await sb.importFile(src, name: 'Honk: the "best"');
      expect(a.file, 'Honk the best.mp3');
      expect(b.file, 'Honk the best (2).mp3');
      expect(a.name, 'Honk: the "best"');
      expect(a.id, isNot(b.id));
      expect(File('${sb.soundsDir}\\${a.file}').readAsStringSync(), 'fake mp3');
      expect(src.readAsStringSync(), 'fake mp3'); // never moved
      expect(sb.sounds, hasLength(2));
      expect(a.analysis, isNotNull);
      expect(a.analysis!.duration, closeTo(1, 1e-6));
      // The name of the file when none is given.
      final c = await sb.importFile(src);
      expect(c.name, 'honk');
    });

    test('refuses other files, big files and non-audio', () async {
      final exe = File('${dir.path}\\in\\x.exe')..writeAsStringSync('MZ');
      await expectLater(
        sb.importFile(exe),
        throwsA(isA<SoundboardException>()),
      );
      final big = File('${dir.path}\\in\\big.wav')..createSync();
      final raf = big.openSync(mode: FileMode.write);
      raf.truncateSync(SoundboardService.maxFileBytes + 1);
      raf.closeSync();
      await expectLater(
        sb.importFile(big),
        throwsA(isA<SoundboardException>()),
      );
      final bad = File('${dir.path}\\in\\bad.mp3')..writeAsStringSync('BAD');
      await expectLater(
        sb.importFile(bad),
        throwsA(isA<SoundboardException>()),
      );
      expect(sb.sounds, isEmpty);
      // The copy of the bad one is gone again.
      final left = Directory(sb.soundsDir).existsSync()
          ? Directory(sb.soundsDir).listSync()
          : const [];
      expect(left, isEmpty);
    });

    test('longer than 2 minutes is shortened', () async {
      decodeSeconds = 125;
      final s = await sb.importFile(src);
      expect(s.shortened, isTrue);
      expect(s.trimEnd, Sound.maxSeconds);
      expect(s.trimStart, 0);
    });
  });

  group('play', () {
    test('into the mic and the speakers, tagged, layered, limited', () async {
      final s = await sb.importFile(src);
      sb.update((x) => x.masterVolume = 0.5);
      await sb.play(s.id);
      final p = sent('playClip').single;
      expect(args(p)['tag'], 'sb:${s.id}');
      expect(args(p)['sinks'], ['mic:', 'default:']);
      expect(args(p)['gains'], [0.5, 0.5 * sb.settings.hearVolume]);
      expect(args(p)['mode'], 'layer');
      expect(args(p)['limit'], true);
      expect((args(p)['pcm'] as Float32List).length, 2 * _sr);
      expect(sb.playing.keys, [s.id]);
    });

    test('safe volume keeps the gain at 100 % at most', () async {
      final s = await sb.importFile(src);
      await sb.updateSound(s.id, (x) => x.volume = 2);
      await sb.play(s.id);
      expect(args(sent('playClip').last)['gains'][0], 1.0);
      // The safe stage limits the peaks.
      final pcm = args(sent('playClip').last)['pcm'] as Float32List;
      expect(pcm.fold(0.0, (m, v) => math.max(m, v.abs())), lessThan(0.85));
      sb.update((x) => x.safeVolume = false);
      await sb.play(s.id);
      expect(args(sent('playClip').last)['gains'][0], 2.0);
      expect(sb.effectiveGain(s), 2.0);
    });

    test('mic not set up: the speakers only, or nothing', () async {
      final s = await sb.importFile(src);
      mic = false;
      await sb.play(s.id);
      expect(args(sent('playClip').single)['sinks'], ['default:']);
      calls.clear();
      sb.update((x) => x.hearIt = false);
      await sb.play(s.id);
      expect(sent('playClip'), isEmpty);
      expect(sb.lastError, 'Set up the mic first.');
      // Both off: nothing either.
      mic = true;
      sb.update((x) => x.playToMic = false);
      await sb.play(s.id);
      expect(sent('playClip'), isEmpty);
    });

    test('pressing a playing sound restarts or stops it', () async {
      final s = await sb.importFile(src);
      status = {'sb:${s.id}': 0.6};
      await sb.play(s.id);
      expect(args(sent('playClip').single)['mode'], 'replace');
      calls.clear();
      sb.update((x) => x.repress = RepressAction.stop);
      await sb.play(s.id);
      expect(sent('playClip'), isEmpty);
      expect(args(sent('stopClips').single), {'tag': 'sb:${s.id}'});
    });

    test('no overlap: the others stop first', () async {
      final s = await sb.importFile(src);
      sb.update((x) => x.overlap = false);
      await sb.play(s.id);
      final methods = calls.map((c) => c.method).toList();
      expect(
        methods.indexOf('stopClips'),
        lessThan(methods.indexOf('playClip')),
      );
      expect(args(sent('stopClips').single), {'prefix': 'sb:'});
      expect(args(sent('playClip').single)['mode'], 'replace');
    });

    test('a loop is sent again before it ends, and stops', () async {
      final s = await sb.importFile(src);
      await sb.updateSound(s.id, (x) => x.loop = true);
      await sb.play(s.id);
      status = {'sb:${s.id}': 0.3};
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final again = sent('playClip').skip(1).toList();
      expect(again, isNotEmpty);
      expect(args(again.first)['mode'], 'queue');
      expect(args(again.first)['tag'], 'sb:${s.id}');
      // Pressed again while looping: it stops.
      calls.clear();
      await sb.play(s.id);
      expect(sent('playClip'), isEmpty);
      expect(args(sent('stopClips').single), {'tag': 'sb:${s.id}'});
      status = {};
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(sent('playClip'), isEmpty);
    });

    test('stop all stops only the soundboard', () async {
      await sb.stopAll();
      expect(args(sent('stopClips').single), {'prefix': 'sb:'});
      expect(sb.playing, isEmpty);
    });

    test('a missing file does nothing', () async {
      final s = await sb.importFile(src);
      File('${sb.soundsDir}\\${s.file}').deleteSync();
      await sb.play(s.id);
      expect(sent('playClip'), isEmpty);
      expect(s.missing, isTrue);
      expect(sb.lastError, isNotNull);
    });

    test('renders once, then plays from the cache', () async {
      final s = await sb.importFile(src);
      final before = decodes;
      await sb.play(s.id);
      await sb.play(s.id);
      expect(decodes, before); // the import rendered it already
      // A new effect renders again.
      await sb.updateSound(s.id, (x) => x.fxMode = SoundFxMode.custom);
      await sb.play(s.id);
      expect(decodes, before + 1);
    });

    test('a shortcut press plays the sound', () async {
      final s = await sb.importFile(src);
      await sb.updateSound(
        s.id,
        (x) => x.hotkey = const HotkeyBinding(modCtrl, 0x61),
      );
      expect(hkCalls.last, 'register');
      hk.pressed(HotkeyService.soundIdBase);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(args(sent('playClip').single)['tag'], 'sb:${s.id}');
    });

    test('preview plays on the speakers only', () async {
      await sb.previewFile(src);
      final p = sent('playClip').single;
      expect(args(p)['sinks'], ['default:']);
      expect(args(p)['gains'], [sb.settings.hearVolume]);
      expect(args(p)['tag'], SoundboardService.previewTag);
      expect(args(p)['mode'], 'replace');
      expect(sb.previewPlaying.value, isTrue);
      await sb.stopPreview();
      expect(args(sent('stopClips').single), {'tag': 'sb:preview'});
      expect(sb.previewPlaying.value, isFalse);
    });

    test(
      'a preview that cannot play throws, so the Stop button resets',
      () async {
        final bad = File('${dir.path}\\in\\bad.mp3')..writeAsStringSync('BAD');
        await expectLater(
          sb.previewFile(bad),
          throwsA(isA<SoundboardException>()),
        );
        expect(sent('playClip'), isEmpty);
        expect(sb.previewPlaying.value, isFalse);
      },
    );
  });

  test('remove deletes the copy and the shortcut', () async {
    final s = await sb.importFile(src);
    await sb.updateSound(
      s.id,
      (x) => x.hotkey = const HotkeyBinding(modCtrl, 0x61),
    );
    final f = File('${sb.soundsDir}\\${s.file}');
    expect(f.existsSync(), isTrue);
    hkCalls.clear();
    await sb.removeSound(s.id);
    expect(f.existsSync(), isFalse);
    expect(src.existsSync(), isTrue);
    expect(sb.sounds, isEmpty);
    expect(hkCalls.first, 'unregisterAll');
    expect(hk.whoUses(modCtrl, 0x61), isNull);
  });

  test('saved JSON and diagnostics carry no paths', () async {
    final s = await sb.importFile(src, name: 'Secret name');
    await sb.updateSound(
      s.id,
      (x) => x.hotkey = const HotkeyBinding(modCtrl, 0x62),
    );
    await sb.flush();
    final json = File(sb.settingsPath).readAsStringSync();
    expect(json, contains('"file": "Secret name.mp3"'));
    expect(json, isNot(contains(dir.path.replaceAll('\\', '\\\\'))));
    expect(json, isNot(contains(':\\\\')));
    final diag = sb.diagnosticsSummary().toString();
    expect(diag, isNot(contains('Secret')));
    expect(diag, isNot(contains(dir.path)));
    expect(sb.diagnosticsSummary()['sounds'], 1);
    expect(sb.diagnosticsSummary()['withHotkey'], 1);
    // And it loads back.
    await sb.reload();
    expect(sb.sounds.single.name, 'Secret name');
    expect(sb.sounds.single.missing, isFalse);
  });
}
