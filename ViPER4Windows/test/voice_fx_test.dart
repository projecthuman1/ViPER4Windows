import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/voice_service.dart';

void main() {
  test('voice changer settings round-trip through json', () {
    final s = VoiceSettings();
    voiceFxPresets.firstWhere((p) => p.name == 'Ghost').applyTo(s.fx);
    final copy = VoiceSettings()..load(s.toJson());
    expect(copy.fx.toJson(), s.fx.toJson());
    expect(copy.fx.on, isTrue);
    expect(copy.fx.preset, 'Ghost');
  });

  test('voice changer values are clamped when loaded', () {
    final fx = VoiceFxSettings()
      ..load({
        'pitch': 40,
        'ringHz': -5,
        'band': 9,
        'echoFb': 2,
        'echoMs': 5000,
        'gain': -100,
      });
    expect(fx.pitch, 12);
    expect(fx.ringHz, 0);
    expect(fx.band, 4);
    expect(fx.echoFb, 0.9);
    expect(fx.echoMs, 1000);
    expect(fx.gain, -24);
  });

  test('a preset clears effects of the previous one', () {
    final fx = VoiceFxSettings();
    voiceFxPresets.firstWhere((p) => p.name == 'Cave').applyTo(fx);
    voiceFxPresets.firstWhere((p) => p.name == 'Deep').applyTo(fx);
    expect(fx.pitch, -5);
    expect(fx.echoMs, 0);
    expect(fx.reverb, 0);
  });

  test('driver params carry every fx value', () {
    final s = VoiceSettings();
    final p = s.driverParams();
    for (final k in [
      'fxOn',
      'fxPitch',
      'fxRingHz',
      'fxRingMix',
      'fxWobble',
      'fxCrush',
      'fxBand',
      'fxDrive',
      'fxEchoMs',
      'fxEchoFb',
      'fxEchoMix',
      'fxReverb',
      'fxDry',
      'fxGain',
    ]) {
      expect(p.containsKey(k), isTrue, reason: k);
    }
    expect(
      voiceFxPresets.map((p) => p.name).toSet().length,
      voiceFxPresets.length,
    );
  });

  test('voice-only noise blocking is on by default and saved', () {
    final s = VoiceSettings();
    expect(s.nsIsolate, isTrue);
    expect(s.driverParams()['nsIsolate'], isTrue);
    s.nsIsolate = false;
    final copy = VoiceSettings()..load(s.toJson());
    expect(copy.nsIsolate, isFalse);
    // Settings saved by 2.9 (no key) get it on.
    expect((VoiceSettings()..load({'ns': true})).nsIsolate, isTrue);
  });
}
