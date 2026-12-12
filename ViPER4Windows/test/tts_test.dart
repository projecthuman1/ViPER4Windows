import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/tts/tts_engines.dart';
import 'package:viper4windows/services/tts/tts_service.dart';
import 'package:viper4windows/services/voice_service.dart';

void main() {
  pitchTests();
  fxTests();
  test('long text is split at sentence ends within the limit', () {
    final text = List.filled(30, 'This is a sentence.').join(' ');
    final parts = splitText(text, 200);
    expect(parts.length, greaterThan(1));
    for (final p in parts) {
      expect(p.length, lessThanOrEqualTo(200));
      expect(p.endsWith('.'), isTrue);
    }
    expect(parts.join(' '), text);
  });

  test('text without spaces is still split', () {
    final parts = splitText('x' * 450, 200);
    expect(parts.map((p) => p.length), [200, 200, 50]);
  });

  test('short text stays one piece, whitespace collapsed', () {
    expect(splitText('  hello \n  world ', 200), ['hello world']);
  });

  test('tts settings round-trip and are clamped', () {
    final s = TtsSettings()
      ..voice = 'tiktok:en_us_002'
      ..recent = ['hi'];
    final copy = TtsSettings()..load(s.toJson());
    expect(copy.toJson(), s.toJson());
    final bad = TtsSettings()
      ..load({
        'micVolume': 9,
        'hearVolume': -1,
        'speed': 400,
        'recent': List.generate(50, (i) => '$i'),
      });
    expect(bad.micVolume, 2);
    expect(bad.hearVolume, 0);
    expect(bad.speed, 50);
    expect(bad.recent.length, TtsService.maxRecent);
  });

  test('TikTok voice ids are unique and keys carry the engine', () {
    final ids = TikTokTts.voices.map((v) => v.$1).toList();
    expect(ids.toSet().length, ids.length);
    expect(TikTokTts.voiceList.first.key, startsWith('tiktok:'));
  });

  test('text to speech hotkeys have defaults', () {
    final names = HotkeyAction.values.map((a) => a.name).toList();
    expect(names, containsAll(['ttsOpen', 'ttsRepeat', 'ttsStop']));
  });

  test('stopping speech only stops the speech clips', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('v4w/stream');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await TtsService.instance.stop();
    expect(calls.single.method, 'stopClips');
    expect(calls.single.arguments, {'tag': TtsService.clipTag});
    expect(TtsService.clipTag, 'tts');
  });
}

void pitchTests() {
  test('pitch filter: neutral is none, shifts keep speed', () {
    expect(pitchTempoFilter(0, 1), isNull);
    final up = pitchTempoFilter(12, 1)!;
    expect(up, contains('asetrate=96000'));
    expect(up, contains('atempo=0.5000'));
    final down = pitchTempoFilter(-12, 1)!;
    expect(down, contains('asetrate=24000'));
    expect(down, contains('atempo=2.0000'));
    // Speed only (TikTok): no pitch change, tempo 1.2.
    expect(pitchTempoFilter(0, 1.2), contains('asetrate=48000'));
    expect(pitchTempoFilter(0, 1.2), contains('atempo=1.2000'));
  });

  test('pitch setting is saved and clamped', () {
    final s = TtsSettings()..pitch = -4.5;
    expect((TtsSettings()..load(s.toJson())).pitch, -4.5);
    expect((TtsSettings()..load({'pitch': 40})).pitch, 12);
  });
}

void fxTests() {
  test('voice effect is saved with the tts settings, off by default', () {
    expect(TtsSettings().fx.on, isFalse);
    final s = TtsSettings()
      ..fx.on = true
      ..fx.preset = 'Robot'
      ..fx.ringHz = 80;
    final copy = TtsSettings()..load(s.toJson());
    expect(copy.fx.on, isTrue);
    expect(copy.fx.preset, 'Robot');
    expect(copy.fx.ringHz, 80);
    expect(copy.toJson(), s.toJson());
    // Old files have no effect: it stays off. A damaged one resets only
    // the effect.
    expect((TtsSettings()..load({'pitch': 2})).fx.on, isFalse);
    final bad = TtsSettings()
      ..load({
        'speed': 10,
        'fx': {'on': 'yes', 'pitch': 'x'},
      });
    expect(bad.speed, 10);
    expect(bad.fx.on, isFalse);
  });

  test('the voice changer changes speech, and off leaves it alone', () async {
    const rate = 48000;
    final pcm = Float32List(rate * 2);
    for (var i = 0; i < rate; i++) {
      pcm[2 * i] = pcm[2 * i + 1] =
          0.3 * math.sin(2 * math.pi * 220 * i / rate);
    }
    final off = VoiceFxSettings();
    expect(identical(await TtsService.applyFx(pcm, off), pcm), isTrue);
    final robot = VoiceFxSettings()
      ..on = true
      ..ringHz = 70
      ..echoMs = 120
      ..echoFb = 0.4;
    final out = await TtsService.applyFx(pcm, robot);
    expect(out.length, greaterThan(pcm.length)); // the echo rings out
    var diff = 0.0;
    for (var i = 0; i < pcm.length; i++) {
      diff += (out[i] - pcm[i]).abs();
      expect(out[i].isFinite, isTrue);
    }
    expect(diff / pcm.length, greaterThan(0.01));
    // Dual mono, like the soundboard.
    for (var i = 0; i < out.length; i += 2) {
      expect(out[i], out[i + 1]);
    }
    // The input is not changed.
    expect(
      pcm[2 * 100],
      closeTo(0.3 * math.sin(2 * math.pi * 220 * 100 / rate), 1e-6),
    );
  });
  test('a waiting save is written at once, and reload reads it back', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final dir = Directory.systemTemp.createTempSync('v4w_tts_save_');
    final tts = TtsService.instance;
    final oldPath = tts.settingsPath;
    final before = tts.settings.toJson();
    addTearDown(() {
      tts.settingsPath = oldPath;
      tts.settings.load(before);
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    tts.settingsPath = '${dir.path}\\tts.json';
    final file = File(tts.settingsPath);
    tts.flushPending(); // nothing waiting: nothing written
    expect(file.existsSync(), isFalse);
    tts.update((s) {
      s.fx.on = true;
      s.fx.preset = 'Robot';
      s.pitch = 3;
    });
    tts.flushPending();
    expect(file.existsSync(), isTrue);
    tts.update((s) {
      s.fx.on = false;
      s.pitch = 0;
    });
    // Restoring a backup: the file wins over what is in memory.
    await tts.reload();
    expect(tts.settings.fx.on, isTrue);
    expect(tts.settings.fx.preset, 'Robot');
    expect(tts.settings.pitch, 3);
  });
}
