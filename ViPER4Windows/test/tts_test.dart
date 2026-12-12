import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/tts/tts_engines.dart';
import 'package:viper4windows/services/tts/tts_service.dart';

void main() {
  pitchTests();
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
