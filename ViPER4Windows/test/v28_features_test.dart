import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/voice_service.dart';

void main() {
  group('voice settings', () {
    test('round-trip through JSON', () {
      final s = VoiceSettings()
        ..enabled = true
        ..gate = true
        ..gateThreshold = -42
        ..monitorDevice = '{0.0.0.00000000}.{abc}'
        ..duckChannels = {'game'};
      final back = VoiceSettings()..load(jsonDecode(jsonEncode(s.toJson())));
      expect(back.toJson(), s.toJson());
    });

    test('out-of-range values are clamped', () {
      final s = VoiceSettings()
        ..load({'compRatio': 500, 'gateThreshold': 10, 'duckAmount': -3});
      expect(s.compRatio, 20);
      expect(s.gateThreshold, -10);
      expect(s.duckAmount, 1);
    });

    test('presets turn the effects on', () {
      for (final p in voicePresets) {
        final s = VoiceSettings();
        p.apply(s);
        expect(s.enabled, isTrue, reason: p.name);
        expect(s.ns, isTrue, reason: p.name);
      }
      expect(
        voicePresets.map((p) => p.name).toSet().length,
        voicePresets.length,
      );
    });

    test('driver params only carry effect settings', () {
      final m = VoiceSettings().driverParams();
      expect(m.containsKey('monitor'), isFalse);
      expect(m.containsKey('duck'), isFalse);
      expect(m['nsAmount'], 1.0);
    });
  });

  test('noise suppression needs a rate that is a multiple of 100 Hz', () {
    expect(const VoiceStatus(rate: 48000).nsSupported, isTrue);
    expect(const VoiceStatus(rate: 44100).nsSupported, isTrue);
    expect(const VoiceStatus(rate: 22050).nsSupported, isFalse);
  });

  group('ducking envelope', () {
    test('fast down, hold, slow up', () {
      final d = DuckEnvelope();
      d.tick(true, 12);
      expect(d.attenuationDb, 6);
      d.tick(true, 12);
      expect(d.attenuationDb, 12);
      expect(d.gain, closeTo(0.251, 0.001));
      // hold: stays down for a while after talking stops
      for (var i = 0; i < 4; i++) {
        d.tick(false, 12);
      }
      expect(d.attenuationDb, 12);
      // then releases over ~1 s
      var ticks = 0;
      while (d.attenuationDb > 0 && ticks < 50) {
        d.tick(false, 12);
        ticks++;
      }
      expect(ticks, inInclusiveRange(9, 12));
      expect(d.gain, 1.0);
    });
  });
}
