// Kick P4: the patch-built kick. In tune, mono low end on the hit, and
// the band levels the patch's own render measured (F1, 160 BPM, one-beat
// kicks).

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_kick_p4.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

const _sr = 44100;
const _f1 = 43.65;
const _beat = 0.375;

class _F {
  double _b0 = 1, _b1 = 0, _b2 = 0, _a1 = 0, _a2 = 0, _z1 = 0, _z2 = 0;
  _F.lp(double f) {
    final w = 2 * pi * f / _sr, c = cos(w), al = sin(w) / (2 * sqrt1_2);
    _set((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al);
  }
  _F.hp(double f) {
    final w = 2 * pi * f / _sr, c = cos(w), al = sin(w) / (2 * sqrt1_2);
    _set((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + al, -2 * c, 1 - al);
  }
  void _set(double b0, double b1, double b2, double a0, double a1, double a2) {
    _b0 = b0 / a0;
    _b1 = b1 / a0;
    _b2 = b2 / a0;
    _a1 = a1 / a0;
    _a2 = a2 / a0;
  }

  double run(double x) {
    final y = _b0 * x + _z1;
    _z1 = _b1 * x - _a1 * y + _z2;
    _z2 = _b2 * x - _a2 * y;
    return y;
  }
}

List<double> _band(List<double> x, double lo, double hi) {
  final f = [
    if (lo > 0) ...[_F.hp(lo), _F.hp(lo)],
    if (hi > 0) ...[_F.lp(hi), _F.lp(hi)],
  ];
  return [
    for (var v in x)
      () {
        for (final b in f) {
          v = b.run(v);
        }
        return v;
      }(),
  ];
}

double _rms(List<double> x) {
  var s = 0.0;
  for (final v in x) {
    s += v * v;
  }
  return sqrt(s / max(1, x.length));
}

double _db(double v) => 20 * log(max(v, 1e-12)) / ln10;

(List<double>, List<double>) _ms(Float32List k) {
  final n = k.length ~/ 2;
  return (
    [for (var i = 0; i < n; i++) 0.5 * (k[2 * i] + k[2 * i + 1])],
    [for (var i = 0; i < n; i++) 0.5 * (k[2 * i] - k[2 * i + 1])],
  );
}

void main() {
  final kick = strikeP4(hz: _f1, beat: _beat, sec: _beat, sr: _sr);
  final (mid, side) = _ms(kick);

  test('the same note gives the same kick; nothing over 0.89', () {
    final again = strikeP4(hz: _f1, beat: _beat, sec: _beat, sr: _sr);
    expect(again, kick);
    expect(kick.every((v) => v.isFinite && v.abs() <= 0.8901), isTrue);
    expect(kick.length, 2 * (_beat * _sr).round());
  });

  test('band levels as the patch\'s render measured', () {
    final all = _rms(mid);
    final sub = _db(_rms(_band(mid, 0, 120)) / all);
    final lowMid = _db(_rms(_band(mid, 120, 300)) / all);
    final mids = _db(_rms(_band(mid, 300, 800)) / all);
    final top = _db(_rms(_band(mid, 800, 2500)) / all);
    // (Measured: -1 / -14 / -15 / -18 dB.)
    expect(sub, inInclusiveRange(-2.5, 0));
    expect(lowMid, inInclusiveRange(-18, -12));
    expect(mids, inInclusiveRange(-18, -13));
    expect(top, inInclusiveRange(-20, -16));
    // Side 5.6 dB under the middle there.
    final width = _db(
      _rms(_band(side, 800, 2500)) / _rms(_band(mid, 800, 2500)),
    );
    expect(width, inInclusiveRange(-7, -4));
  });

  test('the low end is mono and lands on the hit', () {
    final all = _rms(mid);
    expect(_db(_rms(_band(side, 0, 200)) / all), lessThan(-35));
    // The sub is there in the first 15 ms, not swelling in later.
    final low = _band(mid, 0, 120);
    final first = _rms(low.sublist(0, (0.015 * _sr).round()));
    expect(_db(first / _rms(low)), greaterThan(-10));
  });

  test('it holds its note (no pitch moves)', () {
    final low = _band(_band(mid, 0, 90), 25, 0);
    // Upward zero crossings in each quarter after the first 40 ms.
    final from = (0.04 * _sr).round(), to = low.length - 1;
    final q = (to - from) ~/ 3;
    for (var s = 0; s < 3; s++) {
      final ups = <int>[];
      for (var i = from + s * q; i < from + (s + 1) * q; i++) {
        if (low[i] <= 0 && low[i + 1] > 0) ups.add(i);
      }
      final hz = (ups.length - 1) * _sr / (ups.last - ups.first);
      expect(hz, closeTo(_f1, _f1 * 0.03), reason: 'part $s');
    }
  });

  test('a choice of engine: the style\'s own kick only', () {
    expect(KickEngine.p4.third, isTrue);
    expect(KickEngine.p4.rev, kP4Rev);
    expect(KickEngine.named('p4'), KickEngine.p4);
    expect(KickEngine.p4.forStyle('Uptempo'), KickEngine.p4);
    // Through the third engine: P4 for the style's own kick ...
    final own = strikeV3('Uptempo', hz: _f1, beat: _beat, rev: kP4Rev);
    final want = strikeP4(
      hz: _f1,
      beat: _beat,
      sec: own.length / 2 / _sr,
      sr: _sr,
    );
    expect(own.length, want.length);
    expect(own, want);
    // ... the other kinds as Version 3.5 makes them.
    expect(
      strikeV3(
        'Uptempo',
        hz: _f1,
        beat: _beat,
        rev: kP4Rev,
        sound: KickSound3.gated,
      ),
      strikeV3(
        'Uptempo',
        hz: _f1,
        beat: _beat,
        rev: 5,
        sound: KickSound3.gated,
      ),
    );
  });

  test('the step-up drives it harder; takes differ only a little', () {
    final up = strikeP4(hz: _f1, beat: _beat, sec: _beat, stepUp: 2);
    final (um, _) = _ms(up);
    final top = _rms(_band(um, 800, 2500)) / _rms(um);
    final was = _rms(_band(mid, 800, 2500)) / _rms(mid);
    expect(_db(top / was), greaterThan(1));
    final other = strikeP4(hz: _f1, beat: _beat, sec: _beat, take: 2);
    final (om, _) = _ms(other);
    expect(other, isNot(kick));
    expect(_db(_rms(om) / _rms(mid)).abs(), lessThan(1));
  });

  test('held, it pumps on every pulse and never dies or clicks', () {
    const beats = 6;
    final held = strikeP4(
      hz: _f1,
      beat: _beat,
      sec: beats * _beat,
      pulse: _beat,
    );
    expect(held.length, 2 * (beats * _beat * _sr).round());
    var peak = 0.0;
    for (final v in held) {
      peak = max(peak, v.abs());
    }
    expect(peak, lessThanOrEqualTo(0.8901));
    final (hm, _) = _ms(held);
    final n = (_beat * _sr).round();
    double beatRms(int b) => _rms(hm.sublist(b * n, (b + 1) * n));
    // Every beat after the first about as loud as the second.
    for (var b = 2; b < beats - 1; b++) {
      expect(_db(beatRms(b) / beatRms(1)).abs(), lessThan(1.5));
    }
    // The top moves within each pulse (the pump), and starts over.
    final top = _band(hm, 800, 2500);
    double part(int b, double a, double z) =>
        _rms(top.sublist(b * n + (a * n).round(), b * n + (z * n).round()));
    expect(_db(part(3, 0.05, 0.3) / part(3, 0.7, 0.95)).abs(), greaterThan(1));
    expect(_db(part(3, 0.05, 0.3) / part(4, 0.05, 0.3)).abs(), lessThan(0.5));
    // No click where a pulse starts over: no jump much bigger than the
    // biggest inside a pulse.
    double jump(int from, int to) {
      var j = 0.0;
      for (var i = max(1, from); i < to; i++) {
        j = max(j, (hm[i] - hm[i - 1]).abs());
      }
      return j;
    }

    final inside = jump(2 * n + 200, 3 * n - 200);
    final seam = jump(3 * n - 200, 3 * n + 200);
    expect(seam, lessThan(1.5 * inside));
    // Held only on the engine's own kick.
    expect(
      holdV3('Uptempo', hz: _f1, beat: _beat, frames: 100, rev: kP4Rev),
      isNotNull,
    );
    expect(
      holdV3('Uptempo', hz: _f1, beat: _beat, frames: 100, rev: 5),
      isNull,
    );
    expect(
      holdV3(
        'Uptempo',
        hz: _f1,
        beat: _beat,
        frames: 100,
        rev: kP4Rev,
        sound: KickSound3.gated,
      ),
      isNull,
    );
  });

  test('a long kick is one note that rings on, never a pump', () {
    const beats = 8;
    final held = holdV3(
      'Uptempo',
      hz: _f1,
      beat: _beat,
      frames: (beats * _beat * _sr).round(),
      rev: kP4Rev,
    )!;
    final (hm, _) = _ms(held);
    final top = _band(hm, 300, 2500);
    final q = (_beat * _sr / 4).round();
    // From the second beat on, every quarter of a beat about as loud as
    // the next: no "wowowo" (the copies' slow shimmer only, over seconds).
    final levels = [
      for (var i = 4; i < 4 * (beats - 1); i++)
        _db(_rms(top.sublist(i * q, (i + 1) * q))),
    ];
    for (var i = 1; i < levels.length; i++) {
      expect((levels[i] - levels[i - 1]).abs(), lessThan(2), reason: '$levels');
    }
    final lo = levels.reduce(min), hi = levels.reduce(max);
    expect(hi - lo, lessThan(7), reason: '$levels');
  });

  group('P4.2', () {
    Float32List strike(String style, {double hz = _f1, int bank = 0}) =>
        strikeV3(style, hz: hz, beat: _beat, rev: kP42Rev, bank: bank);
    // A band's level from [a] to [b] seconds against the whole kick, dB.
    double part(List<double> m, double lo, double hi, double a, double b) =>
        _db(
          _rms(_band(m, lo, hi).sublist((a * _sr).round(), (b * _sr).round())) /
              _rms(m),
        );

    test('the recommended kick (as P4.3 plays it); P4 stays a choice', () {
      expect(KickEngine.p42.rev, kP42Rev);
      expect(KickEngine.named('p42'), KickEngine.p42);
      expect(KickEngine.p42.forStyle('Uptempo'), KickEngine.p42);
      expect(KickEngine.auto.forStyle('Raw uptempo'), KickEngine.p43);
      // (Uptempo has flavors since P4.4. Where it plays its older kick, that
      // is P4.3's.)
      expect(KickEngine.auto.forStyle('Uptempo'), KickEngine.p44);
      expect(
        strikeV3('Uptempo', hz: _f1, beat: _beat, rev: kP44Rev),
        strikeV3('Uptempo', hz: _f1, beat: _beat, rev: kP43Rev),
      );
      expect(
        strikeV3('Uptempo', hz: _f1, beat: _beat, rev: kP43Rev),
        strike('Uptempo'),
      );
      expect(strike('Uptempo'), strike('Uptempo'));
      // The other kinds of kick are Version 3.5's.
      expect(
        strikeV3(
          'Uptempo',
          hz: _f1,
          beat: _beat,
          rev: kP42Rev,
          sound: KickSound3.gated,
        ),
        strikeV3(
          'Uptempo',
          hz: _f1,
          beat: _beat,
          rev: 5,
          sound: KickSound3.gated,
        ),
      );
    });

    test('every style on low and high notes: a hit, a growl, a mono low', () {
      for (final v in styleVoices) {
        for (final hz in [32.7, _f1, 87.3]) {
          final why = '${v.name} $hz';
          final k = strike(v.name, hz: hz);
          expect(
            k.every((x) => x.isFinite && x.abs() <= 0.8901),
            isTrue,
            reason: why,
          );
          final (m, s) = _ms(k);
          // The punch: the growl's band louder at the hit than in P4, and
          // than in its own ring (even with it in the softest styles).
          final hit = part(m, 800, 2500, 0.01, 0.04);
          final was = _ms(
            strikeV3(v.name, hz: hz, beat: _beat, rev: kP4Rev),
          ).$1;
          // (The high zaag is another kick, not P4 with more of a hit: see
          // zaag_high_test.dart.)
          if (v.name != kHighStyle) {
            expect(
              hit,
              greaterThan(part(was, 800, 2500, 0.01, 0.04) + 6),
              reason: why,
            );
          }
          expect(
            hit,
            greaterThan(part(m, 800, 2500, 0.15, 0.24) - 1),
            reason: why,
          );
          // The sub still leads the kick; the low end stays in the middle.
          expect(
            _db(_rms(_band(m, 0, 120)) / _rms(m)),
            greaterThan(-6),
            reason: why,
          );
          expect(
            _db(_rms(_band(s, 0, 150)) / _rms(m)),
            lessThan(-30),
            reason: why,
          );
        }
      }
    });

    test('the styles and the banks of one differ', () {
      double top(Float32List k) {
        final (m, _) = _ms(k);
        return _db(_rms(_band(m, 2500, 0)) / _rms(m));
      }

      expect(
        top(strike('Raw uptempo')) - top(strike('Downtempo')),
        greaterThan(4),
      );
      final all = {for (final v in styleVoices) strike(v.name).join(',')};
      // (Mix up has flavors only: its older kick is Uptempo's.)
      expect(all.length, styleVoices.length - 1);
      expect(strike('Uptempo', bank: 1), isNot(strike('Uptempo')));
    });

    test('a long kick opens up and stays: steadier than P4\'s', () {
      // How far the growl wanders (its spread, dB) after the first beats,
      // and its level late against early.
      (double, double) hold(int rev, String style, double hz) {
        final k = holdV3(
          style,
          hz: hz,
          beat: _beat,
          frames: 3 * _sr,
          rev: rev,
        )!;
        expect(k.length, 6 * _sr);
        final b = _band(_ms(k).$1, 800, 2500);
        const q = _sr ~/ 50;
        final e = [
          for (var i = _sr; i + q < b.length - 900; i += q)
            _db(_rms(b.sublist(i, i + q))),
        ];
        final mean = e.reduce((x, y) => x + y) / e.length;
        final sd = sqrt(
          e.map((x) => (x - mean) * (x - mean)).reduce((x, y) => x + y) /
              e.length,
        );
        final early = _rms(b.sublist(_sr ~/ 5, _sr * 2 ~/ 5));
        return (sd, _db(_rms(b.sublist(2 * _sr)) / early));
      }

      for (final style in ['Long zaag', 'Rawstyle', 'Latin zaag']) {
        for (final hz in [36.7, _f1, 65.4]) {
          final (now, drop) = hold(kP42Rev, style, hz);
          final (was, _) = hold(kP4Rev, style, hz);
          expect(now, lessThan(was), reason: '$style $hz');
          expect(now, lessThan(2.5), reason: '$style $hz');
          expect(drop, greaterThan(-4), reason: '$style $hz');
        }
      }
    });

    test('its note stands still, held as well', () {
      final k = holdV3(
        'Long zaag',
        hz: _f1,
        beat: _beat,
        frames: 2 * _sr,
        rev: kP42Rev,
      )!;
      final low = _band(_band(_ms(k).$1, 0, 70), 25, 0);
      for (final from in [0.1, 0.7, 1.3]) {
        final ups = [
          for (var i = (from * _sr).round(); i < (from + 0.6) * _sr; i++)
            if (low[i] <= 0 && low[i + 1] > 0) i,
        ];
        final hz = (ups.length - 1) * _sr / (ups.last - ups.first);
        expect(hz, closeTo(_f1, _f1 * 0.02), reason: 'from $from');
      }
    });
  });
}
