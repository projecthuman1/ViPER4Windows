import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/backup_service.dart';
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
  Completer<void>? gate; // holds every decode until completed
  var filters = <String?>[];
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
    gate = null;
    filters = [];
    sb
      ..settingsPath = '${dir.path}\\soundboard.json'
      ..soundsDir = '${dir.path}\\Soundboard'
      ..previewDir = '${dir.path}\\preview'
      ..autoWarm = false
      ..renderInIsolate = false
      ..micReady = (() => mic)
      ..decode = (path, {filter}) async {
        decodes++;
        filters.add(filter);
        if (gate != null) await gate!.future;
        if (filter != null && filter.contains('start=30.000')) {
          return Float32List(0); // ffmpeg: nothing past the end
        }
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

    test('a virtual mic gets the sounds instead of the mic mix', () async {
      final s = await sb.importFile(src);
      var present = true;
      sb
        ..outputPresent = ((id) => present && id == 'cable-in')
        ..update((x) => x.output = 'cable-in');
      mic = false; // the mic mix is not needed for a virtual mic
      await sb.play(s.id);
      expect(args(sent('playClip').single)['sinks'], ['cable-in', 'default:']);
      // Saved and read back.
      await sb.flush();
      expect(
        (SoundboardSettings()..load(
              jsonDecode(File(sb.settingsPath).readAsStringSync()) as Map,
            ))
            .output,
        'cable-in',
      );
      // The cable is gone: the speakers only, and a clear message.
      calls.clear();
      present = false;
      sb.update((x) => x.hearIt = false);
      await sb.play(s.id);
      expect(sent('playClip'), isEmpty);
      expect(sb.lastError, contains('virtual mic'));
      sb.update((x) => x.output = SoundboardSettings.micOutput);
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
      // (A busy computer may take a while.)
      for (var i = 0; i < 40 && sent('playClip').length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final again = sent('playClip').skip(1).toList();
      expect(again, isNotEmpty);
      expect(args(again.first)['mode'], 'queue');
      expect(args(again.first)['tag'], 'sb:${s.id}');
      // Pressed again while looping: it stops.
      calls.clear();
      await sb.play(s.id);
      expect(args(sent('stopClips').single), {'tag': 'sb:${s.id}'});
      // (It may have been sent once more just before: the stop ends that too.)
      final methods = calls.map((c) => c.method).toList();
      expect(
        methods.lastIndexOf('playClip'),
        lessThan(methods.indexOf('stopClips')),
      );
      calls.clear();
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

    test('disabled shortcuts free their keys and come back', () async {
      final s = await sb.importFile(src);
      await sb.updateSound(
        s.id,
        (x) => x.hotkey = const HotkeyBinding(modCtrl, 0x61),
      );
      final all = hkCalls.length;
      await sb.setShortcutsOn(false);
      final off = hkCalls.sublist(all);
      expect(off.first, 'unregisterAll');
      hk.pressed(HotkeyService.soundIdBase);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(sent('playClip'), isEmpty);
      expect(s.hotkey, isNotNull);
      // Kept over a restart.
      await sb.reload();
      expect(sb.settings.shortcutsOn, isFalse);
      final before = hkCalls.length;
      await sb.setShortcutsOn(true);
      expect(hkCalls.length - before, off.length + 1);
      hk.pressed(HotkeyService.soundIdBase);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(sent('playClip'), hasLength(1));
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

  group('review fixes', () {
    /// Lets the waiting decodes go on, then lets everything settle.
    Future<void> release() async {
      gate!.complete();
      gate = null;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    test('a render keeps the effect it started with', () async {
      final s = await sb.importFile(src);
      sb.update(
        (x) => x
          ..defaultFx.on = true
          ..defaultFx.pitch = -5,
      );
      gate = Completer();
      final playing = sb.play(s.id);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      // The effect goes off while it decodes.
      sb.update((x) => x.defaultFx.on = false);
      await release();
      await playing;
      // Back on: the render made for "off" must not be taken for "on".
      sb.update((x) => x.defaultFx.on = true);
      final before = decodes;
      await sb.play(s.id);
      expect(decodes, before + 1, reason: 'rendered again, not a cache hit');
      expect(s.analysis!.key, isNot(isEmpty));
    });

    test('safe volume ticked while a file is added is not skipped', () async {
      sb.update((x) => x.safeVolume = false);
      gate = Completer();
      final adding = sb.importFile(src);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      sb.update((x) => x.safeVolume = true);
      await release();
      final s = await adding;
      final before = decodes;
      await sb.play(s.id);
      expect(decodes, before + 1, reason: 'the full-scale render is not used');
    });

    test('safe volume ticked during the render is not skipped', () async {
      sb
        ..update((x) => x.safeVolume = false)
        ..renderInIsolate = true;
      decodeSeconds = 10;
      gate = Completer();
      final adding = sb.importFile(src);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      gate!.complete(); // the render starts on its isolate now
      gate = null;
      await Future<void>.delayed(const Duration(milliseconds: 1));
      sb.update((x) => x.safeVolume = true);
      final s = await adding;
      sb.renderInIsolate = false;
      final before = decodes;
      await sb.play(s.id);
      expect(decodes, before + 1, reason: 'the full-scale render is not used');
    });

    test('two files added at once never share a name', () async {
      final both = await Future.wait([
        sb.importFile(src, name: 'Bruh'),
        sb.importFile(src, name: 'bruh'),
        sb.importFile(src, name: 'Bruh'),
      ]);
      final names = both.map((s) => s.file.toLowerCase()).toSet();
      expect(names, hasLength(3));
      for (final s in both) {
        expect(
          File('${sb.soundsDir}\\${s.file}').readAsStringSync(),
          'fake mp3',
        );
      }
    });

    test('stop and stop all cancel a sound still loading', () async {
      final s = await sb.importFile(src);
      await sb.updateSound(s.id, (x) => x.trimStart = 0.1); // not cached
      gate = Completer();
      final a = sb.play(s.id);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await sb.stopAll();
      await release();
      await a;
      expect(sent('playClip'), isEmpty);
      expect(sb.playing, isEmpty);

      await sb.updateSound(s.id, (x) => x.trimStart = 0.2);
      gate = Completer();
      final b = sb.play(s.id);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await sb.stop(s.id);
      await release();
      await b;
      expect(sent('playClip'), isEmpty);
    });

    test('a sound removed while loading never plays', () async {
      final s = await sb.importFile(src);
      await sb.updateSound(s.id, (x) => x.trimStart = 0.1);
      // (A decode that doesn't need the file, which Remove deletes.)
      sb.decode = (path, {filter}) async {
        decodes++;
        if (gate != null) await gate!.future;
        return _sine(1);
      };
      gate = Completer();
      final a = sb.play(s.id);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final removing = sb.removeSound(s.id);
      await release();
      await Future.wait([a, removing]);
      expect(sent('playClip'), isEmpty);
      expect(sb.playing, isEmpty);
    });

    test('Stop cancels a preview still loading', () async {
      gate = Completer();
      final p = sb.previewFile(src);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await sb.stopPreview();
      await release();
      await p;
      expect(sent('playClip'), isEmpty);
      expect(sb.previewPlaying.value, isFalse);
    });

    test('a failed preview is not a board error', () async {
      final bad = File('${dir.path}\\in\\bad.mp3')..writeAsStringSync('BAD');
      await expectLater(
        sb.previewFile(bad),
        throwsA(isA<SoundboardException>()),
      );
      expect(sb.lastError, isNull);
    });

    test('a second press while it loads does not layer a copy', () async {
      final s = await sb.importFile(src);
      await sb.updateSound(s.id, (x) => x.trimStart = 0.1);
      // "Restarts it": one copy plays.
      gate = Completer();
      final a = sb.play(s.id);
      final b = sb.play(s.id);
      await release();
      await Future.wait([a, b]);
      expect(sent('playClip'), hasLength(1));
      await sb.stopAll();
      calls.clear();

      // "Stops it": the second press stops the first.
      sb.update((x) => x.repress = RepressAction.stop);
      await sb.updateSound(s.id, (x) => x.trimStart = 0.2);
      gate = Completer();
      final c = sb.play(s.id);
      final d = sb.play(s.id);
      await release();
      await Future.wait([c, d]);
      expect(sent('playClip'), isEmpty);
      // And a press after that plays again.
      await sb.play(s.id);
      expect(sent('playClip'), hasLength(1));
    });

    test('a loop turned off is not sent again', () async {
      final s = await sb.importFile(src);
      await sb.updateSound(s.id, (x) => x.loop = true);
      await sb.play(s.id);
      await sb.updateSound(s.id, (x) => x.loop = false);
      status = {'sb:${s.id}': 0.3};
      calls.clear();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(sent('playClip'), isEmpty);
    });

    test('a loop plays its next pass at the new volume', () async {
      final s = await sb.importFile(src);
      await sb.updateSound(s.id, (x) => x.loop = true);
      await sb.play(s.id);
      await sb.updateSound(s.id, (x) => x.volume = 0.5);
      status = {'sb:${s.id}': 0.3};
      calls.clear();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(args(sent('playClip').first)['gains'][0], 0.5);
      await sb.stop(s.id);
    });

    test('no overlap: another sound\'s loop is not sent again', () async {
      final a = await sb.importFile(src, name: 'a');
      final b = await sb.importFile(src, name: 'b');
      await sb.updateSound(a.id, (x) => x.loop = true);
      await sb.play(a.id);
      sb.update((x) => x.overlap = false);
      await sb.play(b.id);
      // A status from before the stop still shows the loop.
      status = {'sb:${a.id}': 0.3, 'sb:${b.id}': 1};
      calls.clear();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(
        sent('playClip').where((c) => args(c)['tag'] == 'sb:${a.id}'),
        isEmpty,
      );
    });

    test('changes are saved at once on quit or before a backup', () async {
      final s = await sb.importFile(src);
      await sb.flush();
      sb.update((x) => x.masterVolume = 0.3); // saved 500 ms later
      sb.flushPending();
      expect(File(sb.settingsPath).readAsStringSync(), contains('0.3'));
      // Nothing waiting: nothing written.
      File(sb.settingsPath).deleteSync();
      sb.flushPending();
      expect(File(sb.settingsPath).existsSync(), isFalse);
      // Adding and removing are saved at once.
      await sb.removeSound(s.id);
      expect(File(sb.settingsPath).readAsStringSync(), isNot(contains(s.id)));
    });

    test('a start past the end says so and caches nothing', () async {
      final s = await sb.importFile(src);
      await sb.updateSound(s.id, (x) => x.trimStart = 30);
      await sb.play(s.id);
      expect(sent('playClip'), isEmpty);
      expect(sb.lastError, contains('past the end'));
      final before = decodes;
      await sb.play(s.id);
      expect(decodes, before + 1);
    });

    test('a file put back plays again', () async {
      final s = await sb.importFile(src);
      final f = File('${sb.soundsDir}\\${s.file}');
      final bytes = f.readAsBytesSync();
      f.deleteSync();
      await sb.play(s.id);
      expect(s.missing, isTrue);
      f.writeAsBytesSync(bytes);
      sb.recheckFiles();
      expect(s.missing, isFalse);
      expect(sb.lastError, isNull);
      await sb.play(s.id);
      expect(sent('playClip'), hasLength(1));
    });

    test('safe volume: at most 4 sounds at once, the oldest stops', () async {
      final ids = <String>[];
      for (var i = 0; i < 5; i++) {
        ids.add((await sb.importFile(src, name: 'n$i')).id);
      }
      for (final id in ids.take(4)) {
        await sb.play(id);
        status = {...status, 'sb:$id': 1.0};
      }
      calls.clear();
      await sb.play(ids[4]);
      expect(args(sent('stopClips').single), {'tag': 'sb:${ids[0]}'});
      expect(sent('playClip'), hasLength(1));
      // Without safe volume more may play.
      sb.update((x) => x.safeVolume = false);
      status = {for (final id in ids.take(4)) 'sb:$id': 1.0};
      calls.clear();
      await sb.play(ids[4]);
      expect(sent('stopClips'), isEmpty);
    });

    test('start hands the backup a way to save first', () {
      expect(BackupService.instance.beforeCollect, isNotNull);
    });
  });
}
