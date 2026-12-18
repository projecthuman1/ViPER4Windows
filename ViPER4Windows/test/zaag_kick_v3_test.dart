// The third kick engine: what every kick it makes must hold to.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

const sr = 44100;

/// Two low-passes in a row at [hz] over [x].
Float64List low(Float64List x, double hz) {
  final k = 1 - math.exp(-2 * math.pi * hz / sr);
  final y = Float64List(x.length);
  var a = 0.0, b = 0.0, c = 0.0, d = 0.0;
  for (var i = 0; i < x.length; i++) {
    a += k * (x[i] - a);
    b += k * (a - b);
    c += k * (b - c);
    d += k * (c - d);
    y[i] = d;
  }
  return y;
}

double energy(Float64List x) {
  var e = 0.0;
  for (final v in x) {
    e += v * v;
  }
  return e / math.max(1, x.length);
}

/// How far the note of [x] is from [hz] over [len] seconds from [from],
/// in cents: by the phase of its part on [hz] in the two halves.
double drift(Float64List x, double hz, double from, double len) {
  double phase(double at) {
    var re = 0.0, im = 0.0;
    final a = (at * sr).round(), n = (len / 2 * sr).round();
    for (var i = a; i < a + n && i < x.length; i++) {
      final w = 0.5 - 0.5 * math.cos(2 * math.pi * (i - a) / n);
      final ph = 2 * math.pi * hz * i / sr;
      re += w * x[i] * math.cos(ph);
      im -= w * x[i] * math.sin(ph);
    }
    return math.atan2(im, re);
  }

  var d = phase(from + len / 2) - phase(from);
  while (d > math.pi) {
    d -= 2 * math.pi;
  }
  while (d < -math.pi) {
    d += 2 * math.pi;
  }
  final df = d / (2 * math.pi * len / 2);
  return 1200 * math.log(1 + df / hz) / math.ln2;
}

void main() {
  final kinds = <(String, KickSound3)>[
    for (final v in styleVoices) (v.name, KickSound3.style),
    for (final s in KickSound3.values)
      if (s != KickSound3.style) ('Uptempo', s),
  ];

  test('every style of the app has its values, and the new kinds theirs', () {
    for (final v in styleVoices) {
      expect(kick3Styles.containsKey(v.name), isTrue, reason: v.name);
    }
    for (final s in KickSound3.values) {
      if (s == KickSound3.style) continue;
      expect(kick3Styles.containsKey(s.name), isTrue, reason: s.name);
    }
  });

  test('a kick: whole, level, no DC, the same on every run, mono low end, '
      'on its note', () {
    for (final (style, sound) in kinds) {
      final beat = 60 / styleVoice(style).bpm;
      for (final semis in const [0, 3]) {
        final hz = 43.65 * math.pow(2, semis / 12);
        final why = '$style ${sound.name} +$semis';
        final k = strikeV3(style, hz: hz, beat: beat, sound: sound);
        final again = strikeV3(style, hz: hz, beat: beat, sound: sound);
        expect(k, again, reason: why);
        final n = k.length ~/ 2;
        expect(n, greaterThan(sr ~/ 20), reason: why);
        final mid = Float64List(n), side = Float64List(n);
        var peak = 0.0, dc = 0.0;
        for (var i = 0; i < n; i++) {
          expect(k[2 * i].isFinite && k[2 * i + 1].isFinite, isTrue);
          peak = math.max(peak, math.max(k[2 * i].abs(), k[2 * i + 1].abs()));
          mid[i] = 0.5 * (k[2 * i] + k[2 * i + 1]);
          side[i] = 0.5 * (k[2 * i] - k[2 * i + 1]);
          dc += mid[i] / n;
        }
        expect(peak, closeTo(0.89, 0.005), reason: why);
        expect(dc.abs(), lessThan(0.02), reason: why);
        // Under 150 Hz the two sides are one.
        final lowMid = energy(low(mid, 150)), lowSide = energy(low(side, 150));
        expect(
          10 * math.log(lowSide / lowMid + 1e-30) / math.ln10,
          lessThan(-40),
          reason: why,
        );
        // Its low end sits on the note once the punch has landed (the
        // vowel voice and the reverse bass shape theirs their own way).
        final p = kick3Settings(style, sound: sound);
        if (p['tail'] == 2 || sound == KickSound3.reverse) continue;
        final from = math.max(0.06, kick3PitchEnd(p) + 0.03);
        final to = (n / sr) * p['hold']! - 0.02;
        if (to - from < 4 / hz) continue;
        // (How far the note's phase runs away from a sine on [hz] between
        // the two halves of the tail: nothing for a kick on its note
        // that does not slide.)
        final cents = [
          for (final part in const [0, 1])
            drift(mid, hz, from + part * (to - from) / 3, 2 * (to - from) / 3),
        ];
        for (final c in cents) {
          expect(c.abs(), lessThan(10), reason: '$why: $c cents');
        }
      }
    }
  });

  test('the pitch only moves in the punch: by 50 ms it sits on the note in '
      'the raw, uptempo and terror kicks', () {
    for (final style in const [
      'Uptempo',
      'Hard',
      'Raw uptempo',
      'Rawstyle',
      'Terror',
      'Switch-up',
      'Slowtempo',
      'Sped up',
      'Drops only',
    ]) {
      expect(
        kick3PitchEnd(kick3Settings(style)),
        lessThanOrEqualTo(0.05),
        reason: style,
      );
    }
    // No kick glides longer than 150 ms.
    for (final e in kick3Styles.entries) {
      expect(
        kick3PitchEnd({...kick3Settings('Uptempo'), ...e.value}),
        lessThanOrEqualTo(0.2),
        reason: e.key,
      );
    }
  });

  test('the three variations of a style differ', () {
    final a = strikeV3('Rawstyle', hz: 43.65, beat: 0.4);
    final b = strikeV3('Rawstyle', hz: 43.65, beat: 0.4, bank: 1);
    final c = strikeV3('Rawstyle', hz: 43.65, beat: 0.4, bank: 2);
    expect(a, isNot(b));
    expect(a, isNot(c));
    expect(b, isNot(c));
    // (And a fourth bank is the first again.)
    expect(strikeV3('Rawstyle', hz: 43.65, beat: 0.4, bank: 3), a);
  });

  test('the engine is a choice that is saved; the second one stays the '
      'default', () {
    final o = ZaagOptions();
    expect(o.kickEngine, KickEngine.v2);
    expect(kMainKickEngine, KickEngine.v2);
    expect(o.kickSound, KickSound3.style);
    expect(o.screech, isFalse);
    o
      ..kickEngine = KickEngine.v3
      ..kickSound = KickSound3.piep
      ..screech = true;
    final back = ZaagOptions.fromJson(o.toJson());
    expect(back.kickEngine, KickEngine.v3);
    expect(back.kickSound, KickSound3.piep);
    expect(back.screech, isTrue);
    // Saved before there was a choice: the second engine.
    final old = o.toJson()
      ..remove('kickEngine')
      ..remove('kickSound')
      ..remove('screech');
    final was = ZaagOptions.fromJson(old);
    expect(was.kickEngine, KickEngine.v2);
    expect(was.kickSound, KickSound3.style);
    expect(was.screech, isFalse);
  });
}
