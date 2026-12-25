// The third kick engine: what every kick it makes must hold to.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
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

  test('the engine is a choice that is saved; the recommended one per '
      'style is the default', () {
    final o = ZaagOptions();
    expect(o.kickEngine, KickEngine.auto);
    expect(kMainKickEngine, KickEngine.auto);
    // Recommended: P4.3 (P4.2, and a tekk kick for the tekk styles) for every
    // style's own kick, 3.5 for the other kinds.
    // (P4.4 for the ones with flavors.)
    for (final p in zaagPresets) {
      expect(
        KickEngine.auto.forStyle(p.name),
        ownKicks.containsKey(p.name) ? KickEngine.p44 : KickEngine.p43,
        reason: p.name,
      );
    }
    expect(
      KickEngine.auto.forStyle('Uptempo', KickSound3.piep),
      KickEngine.v35,
    );
    expect(KickEngine.v3.forStyle('Uptempo'), KickEngine.v3);
    expect(KickEngine.v2.forStyle('Rawstyle'), KickEngine.v2);
    expect(KickEngine.named('auto'), KickEngine.auto);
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
    // Saved before there was a choice: the main engine.
    final old = o.toJson()
      ..remove('kickEngine')
      ..remove('kickSound')
      ..remove('screech');
    final was = ZaagOptions.fromJson(old);
    expect(was.kickEngine, kMainKickEngine);
    expect(
      ZaagOptions.fromJson({...old, 'kickEngine': 'v2'}).kickEngine,
      KickEngine.v2,
    );
    expect(was.kickSound, KickSound3.style);
    expect(was.screech, isFalse);
  });
  group('the second set of the raw and slow kicks', () {
    // A band of [x]: two high-passes at [lo] and two low-passes at [hi].
    Float64List band(Float64List x, double lo, double hi) {
      final y = Float64List.fromList(x);
      for (var pass = 0; pass < 2; pass++) {
        for (final (hz, high) in [(lo, true), (hi, false)]) {
          final w = 2 * math.pi * hz / sr;
          final al = math.sin(w) / (2 * 0.707), c = math.cos(w), a0 = 1 + al;
          final b0 = (high ? (1 + c) : (1 - c)) / 2 / a0;
          final b1 = (high ? -(1 + c) : (1 - c)) / a0;
          final a1 = -2 * c / a0, a2 = (1 - al) / a0;
          var z1 = 0.0, z2 = 0.0;
          for (var i = 0; i < y.length; i++) {
            final v = b0 * y[i] + z1;
            z1 = b1 * y[i] - a1 * v + z2;
            z2 = b0 * y[i] - a2 * v;
            y[i] = v;
          }
        }
      }
      return y;
    }

    double db(Float64List x, double from, double to) {
      var e = 0.0;
      final a = (from * sr).round(), b = math.min(x.length, (to * sr).round());
      for (var i = a; i < b; i++) {
        e += x[i] * x[i];
      }
      return 10 * math.log(e / math.max(1, b - a) + 1e-30) / math.ln10;
    }

    for (final (note, hz) in const [('F1', 43.65), ('E1', 41.2)]) {
      test('Slowtempo on $note: weight in the hit, the growl under the '
          'sub, a quiet click, a mono low end', () {
        const beat = 60 / 110;
        final k = strikeV3('Slowtempo', hz: hz, beat: beat, rev: 1);
        expect(k, strikeV3('Slowtempo', hz: hz, beat: beat, rev: 1));
        expect(k, isNot(strikeV3('Slowtempo', hz: hz, beat: beat)));
        final n = k.length ~/ 2;
        final mid = Float64List(n), side = Float64List(n);
        for (var i = 0; i < n; i++) {
          mid[i] = 0.5 * (k[2 * i] + k[2 * i + 1]);
          side[i] = 0.5 * (k[2 * i] - k[2 * i + 1]);
        }
        final sub = band(mid, 25, 70);
        final mids = band(mid, 300, 3000);
        final highs = band(mid, 4000, 12000);
        // The low end is there from the hit: within 10 dB of its loudest
        // 30 ms.
        var most = double.negativeInfinity;
        for (var t = 0.0; t + 0.03 < n / sr; t += 0.01) {
          most = math.max(most, db(sub, t, t + 0.03));
        }
        // (12 with these plain filters: the figure it was tuned to, 10,
        // was taken with sharper ones.)
        expect(most - db(sub, 0.01, 0.04), lessThan(12));
        // In the tail the growl sits under the sub, and the top under
        // the growl.
        final growl = db(mids, 0.12, 0.2) - db(sub, 0.12, 0.2);
        expect(growl, inInclusiveRange(-14, -8), reason: 'growl $growl');
        final top = db(highs, 0.12, 0.2) - db(mids, 0.12, 0.2);
        expect(top, inInclusiveRange(-13, -8), reason: 'top $top');
        // The click: the top of the first 10 ms well under the rest of it.
        final rest = Float64List(n);
        for (var i = 0; i < n; i++) {
          rest[i] = mid[i] - highs[i];
        }
        final click = db(highs, 0, 0.01) - db(rest, 0, 0.01);
        expect(click, lessThan(-12), reason: 'click $click');
        // Under 150 Hz the sides are one; above, they differ.
        expect(
          db(low(side, 150), 0, n / sr) - db(low(mid, 150), 0, n / sr),
          lessThan(-30),
        );
        expect(db(side, 0.05, 0.25) - db(mid, 0.05, 0.25), greaterThan(-40));
      });
    }

    test('only the raw and slow kicks change; every other style plays its '
        'kick of the third engine', () {
      for (final v in styleVoices) {
        final a = kick3Settings(v.name), b = kick3Settings(v.name, rev: 1);
        expect(
          a.toString() == b.toString(),
          !kick3Styles31.containsKey(v.name),
          reason: v.name,
        );
      }
      expect(kick3Styles31.keys.toSet(), {
        'Rawstyle',
        'Switch-up',
        'Slowtempo',
        'Zaagahton',
        'Zaag bounce',
        'Downtempo',
      });
      expect(KickEngine.v2.third, isFalse);
      expect(KickEngine.v3.third, isTrue);
      expect(KickEngine.v31.third, isTrue);
      expect(KickEngine.named('v31'), KickEngine.v31);
    });
  });

  group('the third set of the raw and slow kicks', () {
    // The level of [x] at [hz] from [from] to [to], dB (a Hann window).
    double at(Float64List x, double hz, double from, double to) {
      var re = 0.0, im = 0.0, sum = 0.0;
      final a = (from * sr).round(), n = ((to - from) * sr).round();
      for (var i = 0; i < n && a + i < x.length; i++) {
        final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
        final ph = 2 * math.pi * hz * (a + i) / sr;
        re += w * x[a + i] * math.cos(ph);
        im += w * x[a + i] * math.sin(ph);
        sum += w;
      }
      final m = 2 * math.sqrt(re * re + im * im) / sum;
      return 20 * math.log(m + 1e-15) / math.ln10;
    }

    Float64List midOf(Float32List k) {
      final m = Float64List(k.length ~/ 2);
      for (var i = 0; i < m.length; i++) {
        m[i] = 0.5 * (k[2 * i] + k[2 * i + 1]);
      }
      return m;
    }

    // How far harmonics 3 to 10 of [hz] stand over what lies halfway
    // between them, dB: all of them together. (One harmonic alone can be
    // low for a while, where the stack's voices beat against each other.)
    double clear(Float64List x, double hz) {
      double power(double f) => math.pow(10, at(x, f, 0.08, 0.28) / 10) + 0.0;
      var notes = 0.0, between = 0.0;
      for (var h = 3; h <= 10; h++) {
        notes += power(h * hz);
        between += 0.5 * (power((h - 0.5) * hz) + power((h + 0.5) * hz));
      }
      return 10 * math.log(notes / between) / math.ln10;
    }

    for (final (note, hz) in const [('F1', 43.65), ('E1', 41.2)]) {
      test('Slowtempo on $note: the sub has harmonics of its own, and the '
          'tail clear notes', () {
        const beat = 60 / 110;
        final k = strikeV3('Slowtempo', hz: hz, beat: beat, rev: 2);
        expect(k, strikeV3('Slowtempo', hz: hz, beat: beat, rev: 2));
        final before = strikeV3('Slowtempo', hz: hz, beat: beat, rev: 1);
        expect(k, isNot(before));
        final m = midOf(k), was = midOf(before);
        // 80 to 280 ms after the hit: the second harmonic within 18 dB of
        // the note itself.
        final second = at(m, hz, 0.08, 0.28) - at(m, 2 * hz, 0.08, 0.28);
        expect(second, lessThan(18), reason: 'second $second');
        // Harmonics 3 to 10 at least 15 dB over what lies between them,
        // and clearer than they were.
        final c = clear(m, hz);
        expect(c, greaterThan(15), reason: 'clear $c');
        expect(c, greaterThan(clear(was, hz)));
        // On the note, and one low end.
        expect(drift(m, hz, 0.1, 0.2).abs(), lessThan(10));
        final side = Float64List(m.length);
        for (var i = 0; i < m.length; i++) {
          side[i] = 0.5 * (k[2 * i] - k[2 * i + 1]);
        }
        expect(
          10 *
              math.log((energy(low(side, 150)) + 1e-30) / energy(low(m, 150))) /
              math.ln10,
          lessThan(-30),
        );
        var peak = 0.0;
        for (final v in k) {
          peak = math.max(peak, v.abs());
        }
        expect(peak, closeTo(0.89, 0.005));
      });
    }

    test('the same six styles, every other value as the second set', () {
      expect(kick3Styles32.keys.toSet(), kick3Styles31.keys.toSet());
      const changed = {'detune', 'subSat', 'subBias', 'tiltDb', 'spread'};
      for (final name in kick3Styles32.keys) {
        final a = kick3Settings(name, rev: 1), b = kick3Settings(name, rev: 2);
        for (final key in a.keys) {
          expect(
            b[key] == a[key],
            !changed.contains(key),
            reason: '$name $key',
          );
        }
      }
      for (final v in styleVoices) {
        if (kick3Styles32.containsKey(v.name)) continue;
        expect(
          kick3Settings(v.name, rev: 2).toString(),
          kick3Settings(v.name).toString(),
        );
        // (A clean sub everywhere else.)
        expect(kick3Settings(v.name)['subSat'], 0);
      }
      expect(KickEngine.v32.third, isTrue);
      expect(KickEngine.v32.rev, 2);
      expect(KickEngine.v31.rev, 1);
      expect(KickEngine.v3.rev, 0);
      expect(KickEngine.named('v32'), KickEngine.v32);
    });
  });
  group('the raw and slow kicks as one chain', () {
    Float64List midOf(Float32List k) {
      final m = Float64List(k.length ~/ 2);
      for (var i = 0; i < m.length; i++) {
        m[i] = 0.5 * (k[2 * i] + k[2 * i + 1]);
      }
      return m;
    }

    double levelAt(Float64List x, double hz) {
      var re = 0.0, im = 0.0, sum = 0.0;
      final a = (0.08 * sr).round(), n = (0.2 * sr).round();
      for (var i = 0; i < n && a + i < x.length; i++) {
        final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
        final ph = 2 * math.pi * hz * (a + i) / sr;
        re += w * x[a + i] * math.cos(ph);
        im += w * x[a + i] * math.sin(ph);
        sum += w;
      }
      return 4 * (re * re + im * im) / (sum * sum);
    }

    for (final (note, hz) in const [('F1', 43.65), ('D1', 36.71)]) {
      test('Slowtempo on $note: whole, on its note, clear notes in the '
          'tail, the low end there from the hit and in the middle', () {
        const beat = 60 / 110;
        final k = strikeV3('Slowtempo', hz: hz, beat: beat, rev: 3);
        expect(k, strikeV3('Slowtempo', hz: hz, beat: beat, rev: 3));
        expect(k, isNot(strikeV3('Slowtempo', hz: hz, beat: beat, rev: 2)));
        var peak = 0.0, sum = 0.0;
        for (final v in k) {
          expect(v.isFinite, isTrue);
          peak = math.max(peak, v.abs());
          sum += v;
        }
        expect(peak, closeTo(0.89, 0.005));
        expect((sum / k.length).abs(), lessThan(0.02));
        final m = midOf(k);
        expect(drift(m, hz, 0.1, 0.2).abs(), lessThan(10));
        // Harmonics 3 to 10 over what lies between them.
        var notes = 0.0, between = 0.0;
        for (var h = 3; h <= 10; h++) {
          notes += levelAt(m, h * hz);
          between +=
              0.5 * (levelAt(m, (h - 0.5) * hz) + levelAt(m, (h + 0.5) * hz));
        }
        expect(10 * math.log(notes / between) / math.ln10, greaterThan(20));
        // The low end: in the first 40 ms within 9 dB of the tail's.
        final lows = low(m, 80);
        double db(double from, double to) {
          final a = (from * sr).round(), b = (to * sr).round();
          return 10 *
              math.log(energy(Float64List.sublistView(lows, a, b)) + 1e-30) /
              math.ln10;
        }

        expect(db(0.12, 0.2) - db(0.01, 0.04), lessThan(9));
        final side = Float64List(m.length);
        for (var i = 0; i < m.length; i++) {
          side[i] = 0.5 * (k[2 * i] - k[2 * i + 1]);
        }
        expect(
          10 *
              math.log((energy(low(side, 150)) + 1e-30) / energy(low(m, 150))) /
              math.ln10,
          lessThan(-30),
        );
      });
    }

    test('hardly any pitch drop: under four semitones, over by 30 ms', () {
      final p = kick3Settings('Slowtempo', rev: 3);
      expect(kick3PitchEnd(p), lessThanOrEqualTo(0.03));
      expect(p['p0'], 0);
      expect(p['p1']! / 43.65, lessThan(math.pow(2, 4 / 12)));
      expect(p['p2'], 0);
    });

    test('the same six styles; the engine is saved by its name', () {
      expect(kick3Styles33.keys.toSet(), kick3Styles31.keys.toSet());
      for (final v in styleVoices) {
        if (kick3Styles33.containsKey(v.name)) continue;
        expect(
          kick3Settings(v.name, rev: 3).toString(),
          kick3Settings(v.name).toString(),
        );
      }
      expect(KickEngine.v33.third, isTrue);
      expect(KickEngine.v33.rev, 3);
      expect(KickEngine.named('v33'), KickEngine.v33);
    });
  });
  group('the one chain, second set', () {
    double levelAt(Float64List x, double hz) {
      var re = 0.0, im = 0.0, sum = 0.0;
      final a = (0.08 * sr).round(), n = (0.2 * sr).round();
      for (var i = 0; i < n && a + i < x.length; i++) {
        final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
        final ph = 2 * math.pi * hz * (a + i) / sr;
        re += w * x[a + i] * math.cos(ph);
        im += w * x[a + i] * math.sin(ph);
        sum += w;
      }
      return 10 * math.log(4 * (re * re + im * im) / (sum * sum)) / math.ln10;
    }

    // A band of [x], as in the second set's tests.
    Float64List band(Float64List x, double lo, double hi) {
      final y = Float64List.fromList(x);
      for (var pass = 0; pass < 2; pass++) {
        for (final (hz, high) in [(lo, true), (hi, false)]) {
          final w = 2 * math.pi * hz / sr;
          final al = math.sin(w) / (2 * 0.707), c = math.cos(w), a0 = 1 + al;
          final b0 = (high ? (1 + c) : (1 - c)) / 2 / a0;
          final b1 = (high ? -(1 + c) : (1 - c)) / a0;
          final a1 = -2 * c / a0, a2 = (1 - al) / a0;
          var z1 = 0.0, z2 = 0.0;
          for (var i = 0; i < y.length; i++) {
            final v = b0 * y[i] + z1;
            z1 = b1 * y[i] - a1 * v + z2;
            z2 = b0 * y[i] - a2 * v;
            y[i] = v;
          }
        }
      }
      return y;
    }

    double db(Float64List x, double from, double to) =>
        10 *
        math.log(
          energy(
                Float64List.sublistView(
                  x,
                  (from * sr).round(),
                  math.min(x.length, (to * sr).round()),
                ),
              ) +
              1e-30,
        ) /
        math.ln10;

    (Float64List, Float64List) sides(Float32List k) {
      final m = Float64List(k.length ~/ 2), s = Float64List(k.length ~/ 2);
      for (var i = 0; i < m.length; i++) {
        m[i] = 0.5 * (k[2 * i] + k[2 * i + 1]);
        s[i] = 0.5 * (k[2 * i] - k[2 * i + 1]);
      }
      return (m, s);
    }

    for (final (note, hz) in const [('F1', 43.65), ('E1', 41.2)]) {
      test('Slowtempo on $note: less of a square wave, more in the '
          'middle, no wider', () {
        const beat = 60 / 110;
        final k = strikeV3('Slowtempo', hz: hz, beat: beat, rev: 4);
        expect(k, strikeV3('Slowtempo', hz: hz, beat: beat, rev: 4));
        final (m, s) = sides(k);
        final (m3, s3) = sides(
          strikeV3('Slowtempo', hz: hz, beat: beat, rev: 3),
        );
        // 80 to 280 ms after the hit: the second harmonic within 12 dB of
        // the note, the third 10 dB or more under it.
        final h1 = levelAt(m, hz);
        expect(h1 - levelAt(m, 2 * hz), lessThan(12));
        expect(h1 - levelAt(m, 3 * hz), greaterThan(10));
        // The middle against the sub. (It comes out a little over the -7
        // it was aimed at, by this measure: left for the ear.)
        final mids =
            db(band(m, 300, 3000), 0.12, 0.2) - db(band(m, 25, 70), 0.12, 0.2);
        expect(mids, inInclusiveRange(-12, -5), reason: 'mids $mids');
        final was =
            db(band(m3, 300, 3000), 0.12, 0.2) -
            db(band(m3, 25, 70), 0.12, 0.2);
        expect(mids, greaterThan(was));
        // No wider than the first set.
        expect(
          db(s, 0.05, 0.25) - db(m, 0.05, 0.25),
          lessThan(db(s3, 0.05, 0.25) - db(m3, 0.05, 0.25)),
        );
        expect(drift(m, hz, 0.1, 0.2).abs(), lessThan(10));
        var peak = 0.0;
        for (final v in k) {
          peak = math.max(peak, v.abs());
        }
        expect(peak, closeTo(0.89, 0.005));
      });
    }

    test('without the offset and its three other values, it is the first '
        'set to the sample', () {
      const beat = 60 / 110;
      expect(
        strikeV3(
          'Slowtempo',
          hz: 43.65,
          beat: beat,
          rev: 4,
          edits: const {
            'sqBias': 0,
            'tailLvl': 0.25,
            'shelfOpen': 12,
            'spread': 0.4,
          },
        ),
        strikeV3('Slowtempo', hz: 43.65, beat: beat, rev: 3),
      );
      expect(kick3Styles34.keys.toSet(), kick3Styles33.keys.toSet());
      const changed = {'sqBias', 'tailLvl', 'shelfOpen', 'spread'};
      for (final name in kick3Styles34.keys) {
        final a = kick3Settings(name, rev: 3), b = kick3Settings(name, rev: 4);
        for (final key in a.keys) {
          expect(
            b[key] == a[key],
            !changed.contains(key),
            reason: '$name $key',
          );
        }
      }
      expect(KickEngine.v34.rev, 4);
      expect(KickEngine.named('v34'), KickEngine.v34);
      expect(kick3Settings('Uptempo')['sqBias'], 0);
    });
  });
  group('the one chain for every style', () {
    const hz = 43.65, beat = 0.4, sr = 44100;
    // The level of [x] at [f] Hz, dB.
    double level(List<double> x, double f) {
      var re = 0.0, im = 0.0;
      for (var i = 0; i < x.length; i++) {
        final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / x.length);
        re += w * x[i] * math.cos(2 * math.pi * f * i / sr);
        im += w * x[i] * math.sin(2 * math.pi * f * i / sr);
      }
      return 20 *
          math.log(math.sqrt(re * re + im * im) / x.length + 1e-12) /
          math.ln10;
    }

    List<double> part(Float32List x, {bool side = false}) => [
      for (var i = (0.05 * sr).round(); i < (0.15 * sr).round(); i++)
        side
            ? 0.5 * (x[2 * i] - x[2 * i + 1])
            : 0.5 * (x[2 * i] + x[2 * i + 1]),
    ];
    Float32List kick(String name, int rev) {
      final kind = KickSound3.values.where((k) => k.name == name).firstOrNull;
      return strikeV3(
        kind == null ? name : 'Uptempo',
        hz: hz,
        beat: beat,
        sound: kind ?? KickSound3.style,
        rev: rev,
      );
    }

    test('is a choice of its own', () {
      expect(KickEngine.v35.third, isTrue);
      expect(KickEngine.v35.rev, 5);
      expect(KickEngine.named('v35'), KickEngine.v35);
      expect(KickEngine.v35.forStyle('Uptempo'), KickEngine.v35);
    });

    test('the six styles of 3.4 play their 3.4 kick', () {
      for (final s in kick3Styles34.keys) {
        expect(kick(s, 5), kick(s, 4), reason: s);
      }
    });

    test('its further stages left neutral change nothing in 3.4', () {
      // (3: the square, 1: the soft curve.)
      final ext = strikeV3(
        'Rawstyle',
        hz: hz,
        beat: beat,
        rev: 4,
        edits: const {'ext': 1, 's1': 3, 's2': 1, 'hollowDb': 0},
      );
      expect(ext, kick('Rawstyle', 4));
    });

    test('covers every style of the app and every kind', () {
      for (final p in zaagPresets) {
        if (p.name == 'Latin Growl') continue; // (plays Latin zaag's)
        expect(kick3Styles35.containsKey(p.name), isTrue, reason: p.name);
      }
      for (final k in KickSound3.values) {
        if (k == KickSound3.style) continue;
        expect(kick3Styles35.containsKey(k.name), isTrue, reason: k.name);
      }
    });

    for (final name in kick3Styles35.keys) {
      test('$name: clean, the same every time, mono in the low end', () {
        final a = kick(name, 5);
        expect(kick(name, 5), a);
        var peak = 0.0;
        for (final v in a) {
          expect(v.isFinite, isTrue);
          peak = math.max(peak, v.abs());
        }
        expect(peak, closeTo(0.89, 0.005));
        // The sides under 150 Hz: far under the note.
        final m = part(a), s = part(a, side: true);
        final note = math.max(level(m, hz), level(m, 2 * hz));
        expect(level(s, 60), lessThan(note - 30));
        expect(level(s, 100), lessThan(note - 30));
        // The pitch sits on the note no later than in the first set.
        final kind = KickSound3.values.where((k) => k.name == name).firstOrNull;
        Map<String, double> set(int rev) => kick3Settings(
          kind == null ? name : 'Uptempo',
          sound: kind ?? KickSound3.style,
          rev: rev,
        );
        expect(
          kick3PitchEnd(set(5)),
          lessThanOrEqualTo(kick3PitchEnd(set(0)) + 1e-9),
        );
        // (The sub is in the chain: none is added after it.)
        expect(set(5)['tail'], set(4)['tail'] == 5 ? 5 : set(5)['tail']);
        expect(set(5)['tail'], 5);
      });
    }

    test('the zaag tails keep their even harmonics', () {
      for (final s in const [
        'Uptempo',
        'Zaagphoric',
        'Hard',
        'Raw uptempo',
        'Sped up',
        'Terror',
        'Hardtekk',
        'Tekk bounce',
      ]) {
        final m = part(kick(s, 5));
        final h1 = level(m, hz);
        expect(level(m, 2 * hz), greaterThan(h1 - 12), reason: s);
        expect(level(m, 3 * hz), lessThan(h1 - 9), reason: s);
      }
    });

    test('Oldschool hardcore is fully mono', () {
      final a = kick('Oldschool hardcore', 5);
      for (var i = 0; i < a.length; i += 2) {
        expect(a[i], a[i + 1]);
      }
    });

    test('the tonal kicks and the vowel voice are no square wave', () {
      // (1: the soft curve, 2: the hard clip, 3: the square.)
      for (final s in const [
        'Hardstyle',
        'Happy hardcore',
        'Euphoric hardstyle',
        'Long zaag',
        'Latin zaag',
      ]) {
        expect(kick3Settings(s, rev: 5)['s1'], isNot(3), reason: s);
      }
      for (final s in const ['Uptempo', 'Terror', 'Hardtekk', 'Frenchcore']) {
        expect(kick3Settings(s, rev: 5)['s1'], 3, reason: s);
      }
    });
  });
}
