// The styles' synthesized kicks (zaag_style_voice.dart).

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_kick_voice.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

void main() {
  test('every built-in style has a voice of its own name', () {
    expect(
      [for (final v in styleVoices) v.name],
      // (Latin Growl is Latin zaag with another kick: see
      // zaag_latin_growl_test.dart.)
      [
        for (final p in zaagPresets)
          if (p.name != 'Latin Growl') p.name,
      ],
    );
    // An unknown style (a saved one) gets its kind's.
    expect(styleVoice('Mine', family: 'hardstyle').name, 'Hardstyle');
    expect(styleVoice('Mine', family: 'long').name, 'Long zaag');
    expect(styleVoice('', bpm: 110).name, 'Slowtempo');
    expect(styleVoice('', bpm: 200).name, 'Uptempo');
    for (final k in KickKind.values) {
      if (k == KickKind.auto) continue;
      expect(familyDefaults.containsKey(k.name), isTrue, reason: k.name);
    }
  });

  test('a strike: the whole kick, the same every time, peak 0.89', () {
    for (final v in styleVoices) {
      for (var bank = 0; bank < 3; bank++) {
        final beat = 60 / v.bpm;
        final x = synthStyleStrike(v, hz: 43.65, beat: beat, bank: bank);
        expect(
          x.length,
          2 * (beat * v.settings(bank)['ring']! * 44100).round(),
          reason: v.name,
        );
        var peak = 0.0;
        for (final s in x) {
          expect(s.isFinite, isTrue, reason: v.name);
          peak = math.max(peak, s.abs());
        }
        expect(peak, closeTo(0.89, 1e-6), reason: '${v.name} $bank');
        // The hit is at the start: the first 60 ms hold the peak region.
        var early = 0.0;
        for (var i = 0; i < 2 * (0.06 * 44100).round(); i++) {
          early = math.max(early, x[i].abs());
        }
        expect(early, greaterThan(0.45), reason: '${v.name} $bank');
        if (bank == 0) {
          expect(synthStyleStrike(v, hz: 43.65, beat: beat), x);
        }
      }
    }
  });

  test('a bank: its name tells the voice; tuned by semitones from F1', () {
    final b = SynthBank(styleVoice('Terror'), 2);
    expect(b.name, 'Style synth · Terror · 3');
    final back = SynthBank.named(b.name)!;
    expect(back.voice.name, 'Terror');
    expect(back.local, 2);
    expect(SynthBank.named('Kick 12 F'), isNull);
    expect(SynthBank.named('Style synth · Nope · 1'), isNull);
    expect(
      b.strike(0, 0.3, 44100),
      synthStyleStrike(
        styleVoice('Terror'),
        hz: 440 * math.pow(2, (29 - 69) / 12).toDouble(),
        beat: 0.3,
        bank: 2,
      ),
    );
    expect(b.strike(2, 0.3, 44100), isNot(b.strike(0, 0.3, 44100)));
  });

  test('the source is saved; an edit from before keeps its recorded kicks', () {
    final o = ZaagOptions()..kickSource = KickSource.recorded;
    expect(ZaagOptions.fromJson(o.toJson()).kickSource, KickSource.recorded);
    expect(ZaagOptions().kickSource, KickSource.synth);
    expect(
      ZaagOptions.fromJson(ZaagOptions().toJson()).kickSource,
      KickSource.synth,
    );
    final old = ZaagOptions().toJson()..remove('kickSource');
    expect(ZaagOptions.fromJson(old).kickSource, KickSource.recorded);
    // Synthesized kicks hold a synthesized long kick.
    expect(holdSound(KickSource.synth, LongSound.recorded).synthesized, isTrue);
    expect(holdSound(KickSource.synth, LongSound.bite), LongSound.bite);
    expect(
      holdSound(KickSource.recorded, LongSound.recorded),
      LongSound.recorded,
    );
  });
}
