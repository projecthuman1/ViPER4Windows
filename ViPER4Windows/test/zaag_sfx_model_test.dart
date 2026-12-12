// Sound FX settings, the job contract, the SFX library (copies, checks,
// Soundboard picks) and the preview, with fake decodes and temp folders.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/soundboard/safe_volume.dart';
import 'package:viper4windows/services/soundboard/soundboard_models.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_library.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_preview.dart';

import 'zaag_plan_checks.dart' show zaagTempDir;

/// [seconds] of a [hz] sine at [amp], interleaved stereo at [sr].
Float32List _tone(int sr, double seconds, {double hz = 440, double amp = 0.5}) {
  final n = (sr * seconds).round();
  final out = Float32List(n * 2);
  for (var i = 0; i < n; i++) {
    final v = amp * math.sin(2 * math.pi * hz * i / sr);
    out[2 * i] = out[2 * i + 1] = v;
  }
  return out;
}

SfxSound _sound(String id, {String? file, String name = 'Air horn'}) =>
    SfxSound(id: id, name: name, file: file ?? '$id.mp3');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('model', () {
    test('settings round trip through JSON', () {
      final s = SfxSettings()
        ..on = true
        ..sounds = [
          SfxSound(
            id: 'a1b2c3d4e5f6',
            name: 'Air horn',
            file: 'Air horn.mp3',
            origin: 'myinstants',
            sourceUrl: 'https://example.invalid/air.mp3',
            trimStart: 0.25,
            trimEnd: 1.5,
            placement: SfxPlacementPreset.preDrop,
            amount: SfxAmount.often,
            levelDb: -4,
            fx: VoiceFxSettings()
              ..on = true
              ..echoMs = 250
              ..reverb = 0.4,
            syncEcho: false,
            tuneToKey: true,
          ),
          _sound('0123456789ab', name: 'Riser'),
        ];
      final text = jsonEncode(s.toJson());
      final back = SfxSettings.fromJson(jsonDecode(text));
      expect(jsonEncode(back.toJson()), text);
      expect(back.on, isTrue);
      final a = back.sounds.first;
      expect(a.placement, SfxPlacementPreset.preDrop);
      expect(a.amount, SfxAmount.often);
      expect(a.fx.on, isTrue);
      expect(a.fx.echoMs, 250);
      expect(a.syncEcho, isFalse);
      expect(a.tuneToKey, isTrue);
      expect(a.origin, 'myinstants');
      expect(s.toJson()['v'], 1);
      // Defaults of a new sound.
      final b = back.sounds[1];
      expect(b.placement, SfxPlacementPreset.auto);
      expect(b.amount, SfxAmount.few);
      expect(b.levelDb, 0);
      expect(b.fx.on, isFalse);
      expect(b.syncEcho, isTrue);
      expect(b.tuneToKey, isFalse);
      // A copy shares nothing.
      final c = a.copy()..fx.reverb = 0.9;
      expect(c.fx.reverb, 0.9);
      expect(a.fx.reverb, 0.4);
      expect(jsonEncode(a.copy().toJson()), jsonEncode(a.toJson()));
    });

    test('missing or broken settings give the defaults', () {
      for (final j in <Object?>[
        null,
        'sfx',
        42,
        <String, Object?>{},
        {'on': 'yes', 'sounds': 'no'},
      ]) {
        final s = SfxSettings.fromJson(j);
        expect(s.on, isFalse, reason: '$j');
        expect(s.sounds, isEmpty, reason: '$j');
        expect(s.canAdd, isTrue);
        expect(s.summary(), '');
      }
    });

    test('values are clamped and bad sounds dropped', () {
      final s = SfxSettings.fromJson({
        'on': true,
        'sounds': [
          {
            'id': 'aaaaaaaaaaaa',
            'name': '  ${'x' * 150}  ',
            'file': 'x.mp3',
            'origin': 'somewhere',
            'sourceUrl': '',
            'trimStart': -5,
            'trimEnd': 1e9,
            'placement': 'nowhere',
            'amount': 'always',
            'levelDb': 99,
            'fx': {'on': true, 'echoFb': 5, 'reverb': -1, 'band': 99},
            'syncEcho': 'no',
            'tuneToKey': 1,
          },
          {'id': 'bbbbbbbbbbbb', 'name': 'b', 'file': 'b.wav', 'levelDb': -99},
          {
            'id': 'cccccccccccc',
            'name': 'c',
            'file': 'c.wav',
            'trimStart': 3,
            'trimEnd': 2,
            'fx': {'on': 'yes'},
          },
          // Not opened: a path, "..", not a sound, no name, not a map.
          {'id': 'dddddddddddd', 'name': 'd', 'file': r'C:\Windows\d.mp3'},
          {'id': 'eeeeeeeeeeee', 'name': 'e', 'file': r'..\e.mp3'},
          {'id': 'ffffffffffff', 'name': 'f', 'file': 'f.exe'},
          {'id': '111111111111', 'name': '  ', 'file': 'g.mp3'},
          {'id': '222222222222', 'file': 'h.mp3'},
          'sound',
        ],
      });
      expect(s.sounds.map((x) => x.id), [
        'aaaaaaaaaaaa',
        'bbbbbbbbbbbb',
        'cccccccccccc',
      ]);
      final a = s.sounds[0];
      expect(a.name.length, SfxSound.maxNameLength);
      expect(a.origin, 'File');
      expect(a.sourceUrl, isNull);
      expect(a.trimStart, 0);
      expect(a.trimEnd, 3600);
      expect(a.placement, SfxPlacementPreset.auto);
      expect(a.amount, SfxAmount.few);
      expect(a.levelDb, 6);
      expect(a.fx.on, isTrue);
      expect(a.fx.echoFb, 0.9);
      expect(a.fx.reverb, 0);
      expect(a.fx.band, 4);
      expect(a.syncEcho, isTrue);
      expect(a.tuneToKey, isFalse);
      expect(s.sounds[1].levelDb, -12);
      expect(s.sounds[2].trimEnd, 0, reason: 'an end before the start');
      expect(s.sounds[2].fx.on, isFalse, reason: 'a broken effect');
    });

    test('at most four sounds, no repeated ids, fresh ids for bad ones', () {
      final s = SfxSettings.fromJson({
        'on': true,
        'sounds': [
          {'id': 'aaaaaaaaaaaa', 'name': 'a', 'file': 'a.mp3'},
          {'id': 'aaaaaaaaaaaa', 'name': 'a again', 'file': 'a2.mp3'},
          {'id': 'NOT AN ID!', 'name': 'b', 'file': 'b.mp3'},
          for (var i = 0; i < 6; i++)
            {'id': 'c${'$i' * 11}', 'name': 'c$i', 'file': 'c$i.mp3'},
        ],
      });
      expect(s.sounds, hasLength(SfxSettings.maxSounds));
      expect(s.canAdd, isFalse);
      expect(s.sounds.map((x) => x.name), ['a', 'b', 'c0', 'c1']);
      expect(s.sounds[1].id, matches(RegExp(r'^[0-9a-f]{12}$')));
      expect(newSfxId(), matches(RegExp(r'^[0-9a-f]{12}$')));
    });

    test('summary names the amount and a placement other than Auto', () {
      final s = SfxSettings()
        ..on = true
        ..sounds = [
          _sound('aaaaaaaaaaaa', name: 'air horn')
            ..placement = SfxPlacementPreset.preDrop,
          _sound('bbbbbbbbbbbb', name: 'riser')..amount = SfxAmount.once,
        ];
      expect(s.summary(), 'air horn: a few times, pre-drop · riser: once');
      s.on = false;
      expect(s.summary(), '');
    });

    test('every preset and amount has a label', () {
      for (final p in SfxPlacementPreset.values) {
        expect(p.label, isNotEmpty);
        expect(p.help, isNotEmpty);
      }
      for (final a in SfxAmount.values) {
        expect(a.label, isNotEmpty);
      }
      for (final k in SfxSlotKind.values) {
        expect(k.label, isNotEmpty);
      }
    });

    test('the decode filter keeps to the trims and 20 s', () {
      expect(
        sfxDecodeFilter(0, 0),
        'atrim=start=0.000:end=20.500,asetpts=N/SR/TB',
      );
      expect(
        sfxDecodeFilter(1.5, 3),
        'atrim=start=1.500:end=3.000,asetpts=N/SR/TB',
      );
      expect(
        sfxDecodeFilter(2, 60),
        'atrim=start=2.000:end=22.500,asetpts=N/SR/TB',
      );
    });

    test('the job skips missing files with a note and crosses as JSON', () {
      final dir = zaagTempDir('zaag_sfx_job_');
      File('${dir.path}\\here.mp3').writeAsBytesSync([0]);
      final s = SfxSettings()
        ..on = true
        ..sounds = [
          _sound('aaaaaaaaaaaa', file: 'here.mp3', name: 'Here')
            ..levelDb = -3
            ..placement = SfxPlacementPreset.signature
            ..fx.on = true,
          _sound('bbbbbbbbbbbb', file: 'gone.mp3', name: 'Gone'),
        ];
      expect(s.sounds[1].missingIn(dir.path), isTrue);
      expect(s.sounds[0].missingIn(dir.path), isFalse);
      final job = resolveSfxJob(s, dir.path)!;
      expect(job.sounds, hasLength(1));
      expect(job.sounds.single.path, '${dir.path}\\here.mp3');
      expect(job.sounds.single.placement, SfxPlacementPreset.signature);
      expect(job.notes, ['Sound FX: "Gone" is missing (skipped)']);
      final back = SfxJob.fromJson(jsonDecode(jsonEncode(job.toJson())))!;
      expect(jsonEncode(back.toJson()), jsonEncode(job.toJson()));
      expect(back.sounds.single.fx['on'], isTrue);
      expect(SfxJob.fromJson(null), isNull);
      expect(SfxJob.fromJson('x'), isNull);
      // Off, or nothing added: no job.
      expect(resolveSfxJob(s..on = false, dir.path), isNull);
      expect(resolveSfxJob(SfxSettings()..on = true, dir.path), isNull);
      // Every file missing: an empty job that keeps its notes.
      final gone = resolveSfxJob(
        SfxSettings()
          ..on = true
          ..sounds = [_sound('cccccccccccc')],
        dir.path,
      )!;
      expect(gone.isEmpty, isTrue);
      expect(gone.notes, hasLength(1));
    });

    test('hits round trip and sum up per sound', () {
      final hits = [
        const SfxHit(
          sound: 0,
          name: 'air horn',
          kind: SfxSlotKind.onDrop,
          start: 92.4,
          anchor: 92.4,
          end: 93.5,
          drop: 1,
          gainDb: -6.5,
        ),
        const SfxHit(
          sound: 1,
          name: 'riser',
          kind: SfxSlotKind.preDrop,
          start: 88,
          anchor: 92.4,
          end: 92.4,
          drop: 1,
        ),
        const SfxHit(
          sound: 0,
          name: 'air horn',
          kind: SfxSlotKind.preDrop,
          start: 91.2,
          anchor: 92.4,
          end: 92.4,
          drop: 1,
        ),
        const SfxHit(
          sound: 0,
          name: 'air horn',
          kind: SfxSlotKind.breakStart,
          start: 160.9,
          anchor: 160.9,
          end: 162,
        ),
      ];
      for (final h in hits) {
        final back = SfxHit.fromJson(jsonDecode(jsonEncode(h.toJson())))!;
        expect(back.toJson(), h.toJson());
      }
      expect(
        sfxHitSummary(hits),
        'air horn ×3 (pre-drop 1:31, drop 1:32, break 2:40); '
        'riser (pre-drop 1:28)',
      );
      expect(sfxHitSummary(const []), '');
      expect(SfxHit.fromJson(null), isNull);
      expect(SfxHit.fromJson({'sound': 0, 'kind': 'onDrop'}), isNull);
      expect(
        SfxHit.fromJson({
          'sound': 0,
          'kind': 'nowhere',
          'start': 1,
          'anchor': 1,
          'end': 2,
        }),
        isNull,
      );
      expect(
        SfxHit.fromJson({
          'sound': 0,
          'kind': 'gap',
          'start': 2,
          'anchor': 1,
          'end': 1,
        }),
        isNull,
      );
    });
  });

  group('ZaagService', () {
    late Directory dir;
    final z = ZaagService.instance;

    setUp(() {
      dir = zaagTempDir('zaag_sfx_service_');
      z
        ..settingsPath = '${dir.path}\\zaag.json'
        ..libraryDir = '${dir.path}\\library'
        ..builtInDir = '${dir.path}\\builtin'
        ..sfxDir = '${dir.path}\\sfx';
    });

    test('an old zaag.json without sfx loads with Sound FX off', () {
      z.sfx = SfxSettings()
        ..on = true
        ..sounds = [_sound('aaaaaaaaaaaa')];
      File(z.settingsPath).writeAsStringSync(
        jsonEncode({
          'options': {},
          'kick': 'auto',
          'useBuiltIn': true,
          'styleMix': [],
        }),
      );
      z.load(force: true);
      expect(z.sfx.on, isFalse);
      expect(z.sfx.sounds, isEmpty);
      // A broken 'sfx' too.
      File(
        z.settingsPath,
      ).writeAsStringSync(jsonEncode({'options': {}, 'sfx': 'broken'}));
      z.load(force: true);
      expect(z.sfx.on, isFalse);
    });

    test('updateSfx saves, and load reads it back', () {
      var told = 0;
      void listener() => told++;
      z.addListener(listener);
      addTearDown(() => z.removeListener(listener));
      z.sfx = SfxSettings();
      z.updateSfx(
        (s) => s
          ..on = true
          ..sounds.add(
            _sound('aaaaaaaaaaaa', name: 'Tag')..amount = SfxAmount.lots,
          ),
      );
      expect(told, greaterThan(0));
      final saved = jsonDecode(File(z.settingsPath).readAsStringSync()) as Map;
      expect((saved['sfx'] as Map)['on'], isTrue);
      expect(saved['options'], isA<Map>());
      z.sfx = SfxSettings();
      z.load(force: true);
      expect(z.sfx.on, isTrue);
      expect(z.sfx.sounds.single.name, 'Tag');
      expect(z.sfx.sounds.single.amount, SfxAmount.lots);
      z.sfx = SfxSettings();
    });
  });

  group('library', () {
    late Directory dir;
    late Directory src;
    final calls = <(String, String?)>[];
    var audio = _tone(zaagSampleRate, 2);

    setUp(() {
      dir = zaagTempDir('zaag_sfx_lib_');
      src = Directory('${dir.path}\\src')..createSync();
      calls.clear();
      audio = _tone(zaagSampleRate, 2);
      ZaagSfxLibrary.decodeOverride =
          (p, {required sr, required channels, filter}) async {
            expect(sr, zaagSampleRate);
            expect(channels, 2);
            calls.add((p, filter));
            if (audio.isEmpty) throw StateError('no audio');
            return audio;
          };
    });
    tearDown(() => ZaagSfxLibrary.decodeOverride = null);

    String sfx() => '${dir.path}\\sfx';
    List<String> files() => Directory(sfx()).existsSync()
        ? [
            for (final f in Directory(sfx()).listSync())
              f.path.split(RegExp(r'[\\/]')).last,
          ]
        : [];

    test('a file is copied in and checked', () async {
      final f = File('${src.path}\\Air horn.mp3')..writeAsBytesSync([1, 2]);
      final s = await ZaagSfxLibrary.importFile(f, dir: sfx());
      expect(s.name, 'Air horn');
      expect(s.file, 'Air horn.mp3');
      expect(s.origin, 'File');
      expect(s.missingIn(sfx()), isFalse);
      expect(s.id, matches(RegExp(r'^[0-9a-f]{12}$')));
      expect(calls.single.$1, s.fileIn(sfx()).path);
      expect(calls.single.$2, contains('end=2.000'));
      // The same file again gets a name of its own.
      final again = await ZaagSfxLibrary.importFile(
        f,
        dir: sfx(),
        name: 'Air horn',
        sourceUrl: 'https://example.invalid/a.mp3',
        origin: 'myinstants',
      );
      expect(again.file, 'Air horn (2).mp3');
      expect(again.origin, 'myinstants');
      expect(again.sourceUrl, 'https://example.invalid/a.mp3');
      expect(again.id, isNot(s.id));
      // A name with characters Windows forbids.
      final odd = await ZaagSfxLibrary.importFile(
        f,
        dir: sfx(),
        name: 'what?! <sound>',
      );
      expect(odd.name, 'what?! <sound>');
      expect(odd.file, 'what! sound.mp3');
      expect(files(), hasLength(3));
    });

    test('silence, a failed decode or another type leaves nothing', () async {
      final f = File('${src.path}\\quiet.wav')..writeAsBytesSync([1]);
      audio = Float32List(2000);
      await expectLater(
        ZaagSfxLibrary.importFile(f, dir: sfx()),
        throwsA(isA<SfxException>()),
      );
      audio = Float32List(0);
      await expectLater(
        ZaagSfxLibrary.importFile(f, dir: sfx()),
        throwsA(
          isA<SfxException>().having(
            (e) => e.message,
            'message',
            "This file isn't a sound Zaagify can use.",
          ),
        ),
      );
      expect(files(), isEmpty);
      final txt = File('${src.path}\\notes.txt')..writeAsStringSync('x');
      await expectLater(
        ZaagSfxLibrary.importFile(txt, dir: sfx()),
        throwsA(isA<SfxException>()),
      );
      await expectLater(
        ZaagSfxLibrary.importFile(File('${src.path}\\gone.mp3'), dir: sfx()),
        throwsA(isA<SfxException>()),
      );
      expect(files(), isEmpty);
    });

    test('a Soundboard sound is copied with its trims and effect', () async {
      final board = Directory('${dir.path}\\board')..createSync();
      File('${board.path}\\horn.mp3').writeAsBytesSync([1, 2, 3]);
      final b = Sound(
        id: 'sabcdefghij',
        name: 'Big horn',
        file: 'horn.mp3',
        trimStart: 0.5,
        trimEnd: 1.75,
        sourceUrl: 'https://example.invalid/horn.mp3',
      );
      final fx = VoiceFxSettings()
        ..on = true
        ..reverb = 0.3;
      final s = await ZaagSfxLibrary.fromBoard(
        b,
        dir: sfx(),
        soundsDir: board.path,
        effectiveFx: fx,
      );
      expect(s.name, 'Big horn');
      expect(s.file, 'Big horn.mp3');
      expect(s.origin, 'Soundboard');
      expect(s.trimStart, 0.5);
      expect(s.trimEnd, 1.75);
      expect(s.sourceUrl, b.sourceUrl);
      expect(s.fx.on, isTrue);
      expect(s.fx.reverb, 0.3);
      expect(identical(s.fx, fx), isFalse);
      expect(calls.single.$2, 'atrim=start=0.500:end=1.750,asetpts=N/SR/TB');
      expect(File('${board.path}\\horn.mp3').existsSync(), isTrue);
      // Missing on the board.
      await expectLater(
        ZaagSfxLibrary.fromBoard(
          Sound(id: 'sx', name: 'x', file: 'x.mp3')..missing = true,
          dir: sfx(),
          soundsDir: board.path,
          effectiveFx: VoiceFxSettings(),
        ),
        throwsA(isA<SfxException>()),
      );
    });

    test('removing deletes the copy unless another sound uses it', () async {
      final f = File('${src.path}\\tag.ogg')..writeAsBytesSync([1]);
      final a = await ZaagSfxLibrary.importFile(f, dir: sfx());
      final twin = a.copy();
      final b = SfxSound(id: newSfxId(), name: 'twin', file: a.file);
      final settings = SfxSettings()..sounds = [a, b];
      settings.sounds.remove(a);
      ZaagSfxLibrary.deleteUnused(a, settings, sfx());
      expect(a.missingIn(sfx()), isFalse, reason: 'b still uses it');
      // Still in the list (the caller removes it after): not counted.
      settings.sounds = [twin];
      ZaagSfxLibrary.deleteUnused(twin, settings, sfx());
      expect(a.missingIn(sfx()), isTrue);
      // Already gone: no error.
      ZaagSfxLibrary.deleteUnused(twin, SfxSettings(), sfx());
    });
  });

  group('preview', () {
    const channel = MethodChannel('test/zaag_sfx_preview');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    var left = 1.0;
    late Directory dir;
    late ZaagSfxPreview p;

    setUp(() {
      dir = zaagTempDir('zaag_sfx_preview_');
      calls.clear();
      left = 1.0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'clipRemaining') return left;
        return true;
      });
      p = ZaagSfxPreview()
        ..channel = channel
        ..decode = (path, {required sr, required channels, filter}) async {
          expect(sr, 48000);
          expect(filter, sfxDecodeFilter(0.2, 0));
          return _tone(sr, 1.5, amp: 0.9);
        };
    });
    tearDown(() async {
      await p.stop();
      messenger.setMockMethodCallHandler(channel, null);
    });

    test('plays on the speakers with its own tag, then stops', () async {
      File('${dir.path}\\horn.mp3').writeAsBytesSync([1]);
      final s = _sound('aaaaaaaaaaaa', file: 'horn.mp3')
        ..trimStart = 0.2
        ..fx.on = true
        ..fx.echoMs = 333
        ..fx.reverb = 0.2;
      await p.play(s, sfxDir: dir.path, bpm: 150);
      expect(p.playingId.value, s.id);
      final play = calls.singleWhere((c) => c.method == 'playClip');
      final args = play.arguments as Map;
      expect(args['tag'], ZaagSfxPreview.tag);
      expect(ZaagSfxPreview.tag, 'zaag:sfx');
      expect(args['mode'], 'replace');
      expect(args['sinks'], ['default:']);
      final pcm = args['pcm'] as Float32List;
      // The effect's tail is there.
      expect(pcm.length, greaterThan(48000 * 1.5 * 2));
      final a = measureLoudness(pcm);
      expect(a.peakDb, lessThanOrEqualTo(-0.99));
      expect(a.lufs, inInclusiveRange(-19.0, -14.0));
      // The engine says it ended: the button goes back.
      left = 0;
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(p.playingId.value, isNull);
      await p.play(s, sfxDir: dir.path);
      expect(p.playingId.value, s.id);
      await p.stop();
      expect(p.playingId.value, isNull);
      expect(
        calls.last,
        isA<MethodCall>().having((c) => c.method, 'method', 'stopClips').having(
          (c) => c.arguments,
          'args',
          {'tag': 'zaag:sfx'},
        ),
      );
    });

    test('a missing or silent sound throws and plays nothing', () async {
      final s = _sound('bbbbbbbbbbbb', file: 'gone.mp3')..trimStart = 0.2;
      await expectLater(
        p.play(s, sfxDir: dir.path),
        throwsA(isA<SfxException>()),
      );
      File('${dir.path}\\gone.mp3').writeAsBytesSync([1]);
      p.decode = (path, {required sr, required channels, filter}) async =>
          Float32List(9600);
      await expectLater(
        p.play(s, sfxDir: dir.path),
        throwsA(isA<SfxException>()),
      );
      expect(p.playingId.value, isNull);
      expect(calls.where((c) => c.method == 'playClip'), isEmpty);
    });

    test('a stereo sound keeps its width through the effect', () {
      // Left and right apart (different notes).
      final x = Float32List(48000 * 2);
      for (var i = 0; i < 48000; i++) {
        x[2 * i] = 0.3 * math.sin(2 * math.pi * 300 * i / 48000);
        x[2 * i + 1] = 0.3 * math.sin(2 * math.pi * 470 * i / 48000);
      }
      final out = ZaagSfxPreview.previewPcm(
        x,
        VoiceFxSettings()
          ..on = true
          ..reverb = 0.3,
      );
      var diff = 0.0, all = 0.0;
      for (var i = 0; i < 48000; i++) {
        final d = out[2 * i] - out[2 * i + 1];
        diff += d * d;
        all += out[2 * i] * out[2 * i];
      }
      expect(diff, greaterThan(0.5 * all));
    });

    test('the echo follows the song beat, not the kicks', () {
      // 3 kicks to 2 beats: a 100 BPM song (sped to 104) with 156 BPM
      // kicks. The edit syncs to the song's beat after the speed change.
      final r = ZaagResult(
        output: '',
        songBpm: 100,
        kickBpm: 156,
        speed: 1.04,
        kicksPerBeat: 1,
        perBar: 6,
        key: '',
        kickName: '',
        kickSemitones: 0,
        sections: 1,
        drops: 1,
        seconds: 0,
        stats: const RenderStats(0, 0, 0, 0, 0),
      );
      expect(ZaagSfxPreview.echoBpm(r, 200), closeTo(104, 1e-9));
      expect(r.kickRatio, 1.5);
      expect(ZaagSfxPreview.echoBpm(null, 200), 200);
      expect(ZaagSfxPreview.echoBpm(null, 0), 150);
    });

    test('a stop while the sound is read waits for the read and plays '
        'nothing', () async {
      File('${dir.path}\\horn.mp3').writeAsBytesSync([1]);
      final s = _sound('cccccccccccc', file: 'horn.mp3')..trimStart = 0.2;
      final read = Completer<Float32List>();
      p.decode = (path, {required sr, required channels, filter}) =>
          read.future;
      final playing = p.play(s, sfxDir: dir.path);
      await Future<void>.delayed(Duration.zero);
      var stopped = false;
      final stop = p.stop().then((_) => stopped = true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(stopped, isFalse, reason: 'the read still has the file');
      // Ended (as a killed ffmpeg ends): no error for the card.
      read.completeError(StateError('killed'));
      await stop;
      await playing;
      expect(p.playingId.value, isNull);
      expect(calls.where((c) => c.method == 'playClip'), isEmpty);
    });

    test('a quiet dry sound is brought up to about -16 LUFS', () {
      final out = ZaagSfxPreview.previewPcm(
        _tone(48000, 2, amp: 0.05),
        VoiceFxSettings(),
      );
      expect(measureLoudness(out).lufs, closeTo(-16, 1));
      expect(out.length, 48000 * 2 * 2);
    });
  });
}
