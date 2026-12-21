// The long kick's synthesized voice (zaag_kick_voice.dart) and its place
// in the long kicks (voicedKick, HoldCache).

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_kick_voice.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart'
    show KickSource, holdSound;

const _sr = 44100;
const _f1 = 43.6535;
const _beat = 60 / 155;

/// The level (dB) of [x]'s left channel at [hz] over [n] frames from [from].
double _tone(Float32List x, double hz, int from, int n) {
  var re = 0.0, im = 0.0;
  final w = 2 * math.pi * hz / _sr;
  for (var i = 0; i < n; i++) {
    final g = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
    re += x[2 * (from + i)] * g * math.cos(w * i);
    im += x[2 * (from + i)] * g * math.sin(w * i);
  }
  return 20 * math.log(math.sqrt(re * re + im * im) / n + 1e-12) / math.ln10;
}

double _rms(Float32List x, int from, int n) {
  var s = 0.0;
  for (var i = 2 * from; i < 2 * (from + n); i++) {
    s += x[i] * x[i];
  }
  return math.sqrt(s / (2 * n));
}

void main() {
  Float32List voice(LongSound s, {double hz = _f1, double beats = 10}) =>
      synthZaagVoice(hz: hz, sec: beats * _beat, p: s.controls, beat: _beat);

  test('the same note every time, full scale, as long as asked', () {
    for (final s in LongSound.values.where((s) => s.synthesized)) {
      final a = voice(s), b = voice(s);
      expect(a.length, 2 * (10 * _beat * _sr).round(), reason: s.name);
      expect(a, b, reason: s.name);
      var peak = 0.0;
      for (final v in a) {
        expect(v.isFinite, isTrue);
        peak = math.max(peak, v.abs());
      }
      expect(peak, closeTo(1, 1e-6), reason: s.name);
    }
  });

  test('the four sounds are four sounds; a control left out is 1', () {
    final all = [
      for (final s in LongSound.values.where((s) => s.synthesized)) voice(s),
    ];
    for (var i = 0; i < all.length; i++) {
      for (var j = i + 1; j < all.length; j++) {
        var d = 0.0;
        for (var k = 0; k < all[i].length; k++) {
          d += (all[i][k] - all[j][k]).abs();
        }
        expect(d / all[i].length, greaterThan(0.01), reason: '$i $j');
      }
    }
    expect(
      synthZaagVoice(hz: _f1, sec: 1, beat: _beat),
      synthZaagVoice(hz: _f1, sec: 1, beat: _beat, p: LongSound.plain.controls),
    );
    expect(LongSound.recorded.synthesized, isFalse);
    expect(LongSound.named('razor'), LongSound.razor);
    expect(LongSound.named(null), LongSound.recorded);
    expect(LongSound.named('nonsense'), LongSound.recorded);
  });

  test('one punch at the start; the bass holds through every beat', () {
    for (final hz in [36.7081, _f1, 55.0, 65.4064]) {
      for (final s in [LongSound.plain, LongSound.screech]) {
        final x = voice(s, hz: hz);
        final win = (4 * _sr / hz).round();
        final levels = [
          for (
            var at = (0.1 * _sr).round();
            at + win < x.length ~/ 2 - 900;
            at += win ~/ 2
          )
            _tone(x, hz, at, win),
        ];
        final lo = levels.reduce(math.min), hi = levels.reduce(math.max);
        expect(hi - lo, lessThan(1.0), reason: '${s.name} $hz: the sub moves');
        // No gap and no second punch: every 20 ms is within a few dB of
        // the rest, after the hit.
        final step = _sr ~/ 50;
        final body = [
          for (
            var at = (0.1 * _sr).round();
            at + step < x.length ~/ 2 - 900;
            at += step
          )
            20 * math.log(_rms(x, at, step)) / math.ln10,
        ];
        expect(
          body.reduce(math.max) - body.reduce(math.min),
          lessThan(4.0),
          reason: '${s.name} $hz: a gap or a hit after the start',
        );
      }
    }
  });

  test('the vowel opens on every kick beat and starts over', () {
    final x = voice(LongSound.plain);
    // Harmonic 12 (about 520 Hz): low at the start of a beat, up in its
    // second half, the same on every beat.
    final win = (0.09 * _sr).round();
    for (var b = 2; b < 9; b++) {
      final closed = _tone(x, 12 * _f1, ((b + 0.0) * _beat * _sr).round(), win);
      final open = _tone(x, 12 * _f1, ((b + 0.5) * _beat * _sr).round(), win);
      expect(open - closed, greaterThan(6), reason: 'beat $b');
    }
  });

  test('in a long kick: as loud as the recorded one, with its ending', () {
    // A stand-in recorded kick: a 49 Hz tone at -8 dB with a fade.
    final frames = _sr;
    final kick = Float32List(2 * frames);
    for (var i = 0; i < frames; i++) {
      final v =
          0.4 * math.sin(2 * math.pi * 49 * i / _sr) * (1 - i / frames * 0.2);
      kick[2 * i] = kick[2 * i + 1] = v;
    }
    const hold = KickHold(4, beatSec: 0.5);
    final n = (2.0 * _sr).round();
    final v = voicedKick(kick, _sr, 49, n, hold, LongSound.bite);
    expect(v.length, 2 * n);
    var peak = 0.0;
    for (final s in v) {
      peak = math.max(peak, s.abs());
    }
    expect(peak, lessThanOrEqualTo(0.4 + 1e-6));
    expect(peak, greaterThan(0.2));
    // A fade ending fades.
    final f = voicedKick(
      kick,
      _sr,
      49,
      n,
      hold.copyWith(end: HoldEnd.fade),
      LongSound.bite,
    );
    expect(
      _rms(f, n - _sr ~/ 10, _sr ~/ 12),
      lessThan(0.5 * _rms(v, n - _sr ~/ 10, _sr ~/ 12)),
    );
  });

  test('saved with the settings; older edits play the recorded kicks', () {
    final o = ZaagOptions()..longSound = LongSound.bite;
    expect(ZaagOptions.fromJson(o.toJson()).longSound, LongSound.bite);
    final old = ZaagOptions().toJson()..remove('longSound');
    expect(ZaagOptions.fromJson(old).longSound, LongSound.recorded);
    expect(ZaagOptions().longSound, kMainLongSound);
    expect(kMainLongSound, LongSound.kick);
  });

  test('Same as the kicks: the engine\'s own kick held, else the kick', () {
    expect(LongSound.kick.synthesized, isFalse);
    expect(LongSound.named('kick'), LongSound.kick);
    expect(holdSound(KickSource.synth, LongSound.kick), LongSound.kick);
    final frames = _sr ~/ 2;
    final kick = Float32List(2 * frames);
    for (var i = 0; i < frames; i++) {
      kick[2 * i] = kick[2 * i + 1] =
          0.4 * math.sin(2 * math.pi * 49 * i / _sr) * (1 - i / frames);
    }
    const h = KickHit(0, 1, 2, 0, hold: KickHold(4, beatSec: 0.5));
    var asked = 0.0;
    final held = HoldCache().of(
      kick,
      _sr,
      h,
      49,
      sound: LongSound.kick,
      held: (hz, n, pulse) {
        asked = pulse;
        final x = Float32List(2 * n);
        for (var i = 0; i < 2 * n; i++) {
          x[i] = 0.9 * math.sin(2 * math.pi * hz * (i ~/ 2) / _sr);
        }
        return x;
      },
    );
    expect(asked, closeTo(0.5, 1e-9));
    expect(held.length, 2 * 2 * _sr);
    var peak = 0.0;
    for (final s in held) {
      peak = math.max(peak, s.abs());
    }
    // As loud as the kick, never louder.
    expect(peak, lessThanOrEqualTo(0.4 + 1e-6));
    // An engine that holds none: the kick itself held.
    final plain = HoldCache().of(
      kick,
      _sr,
      h,
      49,
      sound: LongSound.kick,
      held: (_, _, _) => null,
    );
    expect(plain, HoldCache().of(kick, _sr, h, 49));
  });

  test('settings that played Screech by default move to the kick once', () {
    final dir = Directory.systemTemp.createTempSync('zaag_long_sound_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/zaag.json');
    final z = ZaagService.instance..settingsPath = file.path;
    Map settings(Object? version) => {
      'options': (ZaagOptions()..longSound = LongSound.screech).toJson(),
      'longSoundV': ?version,
    };
    file.writeAsStringSync(jsonEncode(settings(null)));
    z.load(force: true);
    expect(z.options.longSound, LongSound.kick);
    // Picked again after the move: kept.
    file.writeAsStringSync(jsonEncode(settings(kLongSoundVersion)));
    z.load(force: true);
    expect(z.options.longSound, LongSound.screech);
  });
}
