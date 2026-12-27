// The industrial kicks: what every kick has to hold to, and that the metal
// that makes the style is in them.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart' show Fft;
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_kick_industrial.dart';

const _sr = 44100;

double _db(double power) => 10 * math.log(power + 1e-14) / math.ln10;

Float64List _mid(Float32List x) => Float64List.fromList([
  for (var i = 0; i < x.length; i += 2) (x[i] + x[i + 1]) / 2,
]);

Float64List _side(Float32List x) => Float64List.fromList([
  for (var i = 0; i < x.length; i += 2) (x[i] - x[i + 1]) / 2,
]);

/// Two equal second-order filters in a row.
Float64List _filter(Float64List x, double hz, {bool high = false}) {
  final w = 2 * math.pi * hz / _sr, o = Float64List.fromList(x);
  for (final q in const [0.541, 1.307]) {
    final al = math.sin(w) / (2 * q), c = math.cos(w), a0 = 1 + al;
    final b1 = (high ? -1 - c : 1 - c) / a0;
    final b0 = (high ? 1 + c : 1 - c) / 2 / a0;
    final a1 = -2 * c / a0, a2 = (1 - al) / a0;
    var z1 = 0.0, z2 = 0.0;
    for (var i = 0; i < o.length; i++) {
      final v = o[i], y = b0 * v + z1;
      z1 = b1 * v - a1 * y + z2;
      z2 = b0 * v - a2 * y;
      o[i] = y;
    }
  }
  return o;
}

double _power(Float64List x, [int from = 0, int? to]) {
  var e = 0.0;
  to ??= x.length;
  for (var i = from; i < to; i++) {
    e += x[i] * x[i];
  }
  return e / math.max(1, to - from);
}

/// The strength and the phase of [hz] in [x], [len] seconds from [from].
(double, double) _tone(Float64List x, double hz, double from, double len) {
  var re = 0.0, im = 0.0;
  final a = (from * _sr).round(), n = (len * _sr).round();
  for (var i = 0; i < n && a + i < x.length; i++) {
    final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
    final p = 2 * math.pi * hz * (a + i) / _sr;
    re += x[a + i] * w * math.cos(p);
    im -= x[a + i] * w * math.sin(p);
  }
  return ((re * re + im * im) / n / n, math.atan2(im, re));
}

/// Cents between the low tone of [x] and [hz], out of how its phase moves.
double _cents(Float64List x, double hz, double from, double to) {
  final len = math.max(3 / hz, (to - from) / 2), gap = to - from - len;
  var d = _tone(x, hz, to - len, len).$2 - _tone(x, hz, from, len).$2;
  d -= (d / (2 * math.pi)).round() * 2 * math.pi;
  return 1200 * math.log(1 + d / (2 * math.pi * gap) / hz) / math.ln2;
}

double _peak(Float64List x, [int? to]) {
  var top = 0.0;
  for (var i = 0; i < math.min(to ?? x.length, x.length); i++) {
    top = math.max(top, x[i].abs());
  }
  return top;
}

Float32List _strike(
  KickFlavor f, {
  double home = 41.2,
  int up = 0,
  double beat = 0.375,
  double? sec,
  int variation = 0,
  int take = 0,
  int step = 0,
  KickCut cut = KickCut.whole,
  bool held = false,
  KickBend bend = KickBend.none,
}) => f.strike(
  BeatStrike(
    homeHz: home,
    interval: up,
    beat: beat,
    sec: sec ?? beat,
    variation: variation,
    take: take,
    stepUp: step,
    cut: cut,
    held: held,
    bend: bend,
  ),
);

double _hz(KickFlavor f, double home, [int up = 0]) =>
    f.noteHz(home) * math.pow(2, up / 12);

/// What every strike is, whatever it was asked for.
void _whole(Float32List x, double sec, String why) {
  expect(x.length, 2 * math.max(64, (sec * _sr).round()), reason: why);
  var top = 0.0, sum = 0.0, first = -1;
  expect(x.every((v) => v.isFinite), isTrue, reason: why);
  for (var i = 0; i < x.length; i++) {
    top = math.max(top, x[i].abs());
    sum += x[i];
    if (first < 0 && x[i].abs() > 0.089) first = i ~/ 2;
  }
  // (A tone that is louder at the same peak has a lower one.)
  expect(top, inInclusiveRange(0.8, 0.892), reason: why);
  expect(sum / x.length, closeTo(0, 0.01), reason: why);
  expect(first, lessThan(_sr / 1000), reason: '$why: late');
  expect(x.last.abs(), lessThan(1e-3), reason: why);
}

/// Whether its low hops up for a wave: at a fast beat few others are left to
/// count.
bool _hops(KickFlavor f) => f.id == 'industrial_slam';

/// Every flavor in every tone it has.
Iterable<(KickFlavor, int)> get _all sync* {
  for (final f in industrialFlavors) {
    for (var v = 0; v < f.variations; v++) {
      yield (f, v);
    }
  }
}

/// The pitch of the metal of a flavor that is a plate, against [kMetalHz]: the
/// same in all its tones. null: its voice is another one.
double? _pitch(KickFlavor f) => switch (f.id) {
  'industrial_anvil' || 'industrial_press' || 'industrial_rust' => 1,
  'industrial_chain' => 1.32,
  _ => null,
};

/// The strike [x] of [f] as loud as an edit plays it.
Float32List _played(KickFlavor f, Float32List x) {
  final g = math.pow(10, f.gainDb / 20).toDouble();
  return Float32List.fromList([for (final v in x) v * g]);
}

/// The strongest line of [x] between [from] and [to] s, over 450 Hz, both sides
/// together: its place, Hz, and how far it stands over the noise around it, dB.
/// (Not one of the overtones of [note]: those go with the low.) And its level,
/// dB.
(double, double, double) _line(
  Float32List x,
  double from,
  double to, [
  double? note,
]) {
  const n = 32768, d = _sr / n;
  final at = (from * _sr).round();
  final len = math.min(((to - from) * _sr).round(), x.length ~/ 2 - at);
  final p = Float64List(n ~/ 2);
  for (final side in const [1, -1]) {
    final re = Float64List(n), im = Float64List(n);
    for (var i = 0; i < len; i++) {
      final w = 0.5 - 0.5 * math.cos(2 * math.pi * (i + 0.5) / len);
      re[i] = (x[2 * (at + i)] + side * x[2 * (at + i) + 1]) * w;
    }
    _fft.run(re, im);
    for (var k = 0; k < p.length; k++) {
      p[k] += re[k] * re[k] + im[k] * im[k];
    }
  }
  bool low(int k) {
    if (note == null) return false;
    final q = k * d / note;
    return q < 33 &&
        (q - q.round()).abs() * note < math.max(1.3 * _sr / len, 0.006 * k * d);
  }

  var best = (450 / d).round();
  while (low(best)) {
    best++;
  }
  for (var k = best; k < 5000 / d; k++) {
    if (p[k] > p[best] && !low(k)) best = k;
  }
  // What is around it: 12 % to both sides, without the line itself.
  final own = (2.2 * _sr / len / d).ceil();
  final far = math.max(3 * own, (best * 0.12).round());
  final around = [
    for (var k = best - far; k <= best + far; k += 1 + far ~/ 60)
      if ((k - best).abs() > own && k > 0) p[k],
  ]..sort();
  final top = _db(p[best] * 16 / len / len);
  return (best * d, _db(p[best]) - _db(around[around.length ~/ 2]), top);
}

final _fft = Fft(32768);

double _semis(double a, double b) => 12 * math.log(a / b) / math.ln2;

/// How a kick can be asked for: its cut, how many beats of it are heard, and
/// whether it is held.
const _asks = <(KickCut, double, bool)>[
  (KickCut.whole, 1, false),
  (KickCut.double, 2, false),
  (KickCut.double, 4.4, false),
  (KickCut.half, 0.5, false),
  (KickCut.half, 2, false),
  (KickCut.third, 1 / 3, false),
  (KickCut.quarter, 0.25, false),
  (KickCut.double, 2, true),
  (KickCut.double, 4, true),
];

/// Every tone of [f], in every length and cut, at slow and fast beats, on the
/// notes at the edges of its octave, softer and harder.
Iterable<(Float32List, double sec, double home, String why)> _every(
  KickFlavor f,
) sync* {
  for (var v = 0; v < f.variations; v++) {
    for (final (home, beat, step, take) in const [
      (36.71, 0.293, 2, 0),
      (43.65, 0.343, 0, 1),
      (54.0, 0.375, 2, 3),
      (65.0, 0.42, 0, 0),
      (65.0, 0.293, 2, 1),
    ]) {
      for (final (cut, beats, held) in _asks) {
        final sec = beats * beat;
        yield (
          _strike(
            f,
            home: home,
            beat: beat,
            sec: sec,
            variation: v,
            take: take,
            step: step,
            cut: cut,
            held: held,
          ),
          sec,
          home,
          '${f.id} $v ${cut.name} $beats${held ? ' held' : ''}, '
              'beat $beat on $home, +$step, take $take',
        );
      }
    }
  }
}

/// Where the middle of the hit of [x] is between 400 Hz and 6 kHz, semitones.
double _bright(Float32List x) {
  const n = 32768, d = _sr / n;
  final from = _sr * 5 ~/ 1000, len = _sr * 75 ~/ 1000;
  var all = 0.0, sum = 0.0;
  for (final side in const [1, -1]) {
    final re = Float64List(n), im = Float64List(n);
    for (var i = 0; i < len; i++) {
      final w = 0.5 - 0.5 * math.cos(2 * math.pi * (i + 0.5) / len);
      re[i] = (x[2 * (from + i)] + side * x[2 * (from + i) + 1]) * w;
    }
    _fft.run(re, im);
    for (var k = (400 / d).round(); k < 6000 / d; k++) {
      final p = re[k] * re[k] + im[k] * im[k];
      all += p;
      sum += p * _semis(k * d, 1000);
    }
  }
  return sum / all;
}

/// The line that leads the metal of a kick, Hz; null: it is a crash of noise
/// with a voice for every tone.
double? _leads(KickFlavor f) => switch (f.id) {
  'industrial_slam' => 784,
  'industrial_pipe' => 1346.6,
  _ => _pitch(f) == null ? null : kMetalHz * _pitch(f)!,
};

/// How far [hz] stands over what is around it, dB, on the louder side.
double _over(Float32List x, double hz, double from, double len) {
  final l = Float64List.fromList([
    for (var i = 0; i < x.length; i += 2) x[i].toDouble(),
  ]);
  final r = Float64List.fromList([
    for (var i = 1; i < x.length; i += 2) x[i].toDouble(),
  ]);
  double of(Float64List y) {
    var around = 0.0;
    const off = [0.88, 0.91, 0.94, 1.06, 1.09, 1.12];
    for (final k in off) {
      around += _tone(y, hz * k, from, len).$1 / off.length;
    }
    return _db(_tone(y, hz, from, len).$1 / around);
  }

  return math.max(of(l), of(r));
}

void main() {
  test('the list is in order', () {
    expect(industrialFlavors.first.id, 'industrial_anvil');
    expect({
      for (final f in industrialFlavors) f.id,
    }, hasLength(industrialFlavors.length));
    for (final f in industrialFlavors) {
      expect(f.id, startsWith('industrial_'));
      expect(f.label, isNot(contains('·')));
      expect(f.label, isNot('Industrial'));
      expect(f.help, isNotEmpty);
      expect(f.variations, inInclusiveRange(2, 4));
      expect(f.grooves, isNotEmpty);
      for (final g in f.grooves) {
        expect([1, 2, 4, 8], contains(g.bars.length), reason: g.id);
        for (final bar in [...g.bars, ...g.smallFills, ...g.bigFills]) {
          var last = -1;
          for (final k in bar) {
            expect(k.tick, inExclusiveRange(last, kTicksPerBar), reason: g.id);
            expect(k.variation ?? 0, lessThan(f.variations), reason: g.id);
            // (They play no tune.)
            expect((k.rise, k.bend), (0, KickBend.none), reason: g.id);
            last = k.tick;
          }
        }
      }
    }
  });

  test('every kick is a whole one, on its note, with a low in the middle', () {
    for (final (f, v) in _all) {
      for (final (home, beat, up) in const [
        (36.71, 0.375, 0),
        (41.2, 0.293, 0),
        (46.25, 0.4, 7),
        (65.0, 0.343, 0),
      ]) {
        final why = '${f.id} $v on $home +$up';
        final x = _strike(f, home: home, up: up, beat: beat, variation: v);
        _whole(x, beat, why);
        final m = _mid(x);
        expect(
          _cents(m, _hz(f, home, up), beat < 0.35 ? 0.17 : 0.2, beat - 0.005),
          closeTo(0, _hops(f) && beat < 0.36 ? 20 : 10),
          reason: why,
        );
        expect(
          _db(_power(_filter(_side(x), 100))) - _db(_power(m)),
          lessThan(-40),
          reason: why,
        );
      }
    }
  });

  test('the metal hits first, then the low carries the beat', () {
    for (final (f, v) in _all) {
      if (_pitch(f) == null) continue;
      final x = _played(f, _strike(f, variation: v)), why = '${f.id} $v';
      final m = _mid(x), d = _side(x), low = _filter(m, 150);
      double lowIn(int from, int to) =>
          _db(_power(low, from * _sr ~/ 1000, to * _sr ~/ 1000));
      final a = _filter(m, 1500, high: true), b = _filter(d, 1500, high: true);
      double topIn(int from, int to) => _db(
        _power(a, from * _sr ~/ 1000, to * _sr ~/ 1000) +
            _power(b, from * _sr ~/ 1000, to * _sr ~/ 1000),
      );
      // A thump on the 1, under the crash.
      expect(_peak(low, 40 * _sr ~/ 1000), greaterThan(0.42), reason: why);
      expect(topIn(5, 80), greaterThan(-13.5), reason: why);
      expect(topIn(30, 70) - lowIn(38, 66), greaterThan(2), reason: why);
      // The crash steps back and the low is there, up to the next kick.
      expect(topIn(5, 80) - topIn(280, 370), greaterThan(2.5), reason: why);
      expect(lowIn(125, 370), inInclusiveRange(-10, -4), reason: why);
      expect(lowIn(125, 370) - lowIn(38, 66), greaterThan(5), reason: why);
      expect(lowIn(285, 370), greaterThan(-10.5), reason: why);
      // It steps back far enough for the song to be heard, but it stays.
      expect(topIn(280, 370), inInclusiveRange(-32, -18), reason: why);
    }
  });

  group('the metal has one pitch', () {
    for (final f in industrialFlavors) {
      final line = _leads(f);
      if (line == null) continue;

      test('${f.label}: one line leads every hit of it', () {
        for (final (x, sec, _, why) in _every(f)) {
          final (hz, over, _) = _line(x, 0.005, math.min(0.08, sec - 0.004));
          expect(_semis(hz, line), closeTo(0, 0.6), reason: '$why: $hz');
          expect(over, greaterThan(6), reason: why);
        }
      });

      // (The ring of the pipe is what it is known for: see there.)
      if (f.id == 'industrial_pipe') continue;
      test('${f.label}: no clear tone is left behind the hit', () {
        for (final (x, sec, home, why) in _every(f)) {
          final (_, _, hit) = _line(x, 0.005, math.min(0.08, sec - 0.004));
          for (final (from, to) in const [
            (0.1, 0.33),
            (0.33, 0.7),
            (0.7, 1.4),
          ]) {
            final end = math.min(to, sec - 0.03);
            if (end - from < 0.12) continue;
            final (hz, over, at) = _line(x, from, end, _hz(f, home));
            // (What is 40 dB under the hit nobody hears.)
            if (at < hit - 40) continue;
            expect(
              over,
              lessThanOrEqualTo(14),
              reason: '$why, from $from s: $hz',
            );
          }
        }
      });
    }

    test('and one colour: its tones are equally bright', () {
      for (final f in industrialFlavors) {
        // (The grind is a machine that turns.)
        if (_leads(f) == null) continue;
        final all = [
          for (var v = 0; v < f.variations; v++)
            _bright(_strike(f, variation: v)),
        ];
        expect(
          all.reduce(math.max) - all.reduce(math.min),
          lessThan(1.2),
          reason: '${f.id} $all',
        );
      }
    });

    test('as wide as it is loud, and loud', () {
      for (final (f, v) in _all) {
        if (_pitch(f) == null) continue;
        for (final home in const [36.71, 41.2, 55.0]) {
          final x = _strike(f, home: home, variation: v);
          final m = _power(_filter(_mid(x), 2000, high: true));
          final s = _power(_filter(_side(x), 2000, high: true));
          expect(_db(s / m), closeTo(0, 4), reason: '${f.id} $v');
          expect(_db(m + s), greaterThan(-23), reason: '${f.id} $v');
        }
      }
    });
  });

  test('the press: its second blow stands well under the beat', () {
    final f = industrialFlavors.firstWhere((f) => f.id == 'industrial_press');
    for (var v = 0; v < f.variations; v++) {
      for (final beat in const [0.293, 0.375, 0.42]) {
        for (final step in const [0, 2]) {
          final x = _strike(f, variation: v, beat: beat, step: step);
          final m = _filter(_mid(x), 2500, high: true);
          final d = _filter(_side(x), 2500, high: true);
          double at(double from, double to) {
            final a = (from * _sr).round(), b = (to * _sr).round();
            return _db(_power(m, a, b) + _power(d, a, b));
          }

          // It is still there: louder than what is left just before it.
          final second = at(beat / 2, beat / 2 + 0.05);
          expect(at(0, 0.05) - second, greaterThan(4), reason: '$v $beat');
          expect(
            second - at(beat / 2 - 0.035, beat / 2 - 0.008),
            greaterThan(2),
            reason: '$v $beat',
          );
        }
      }
    }
  });

  group('the pipe', () {
    final f = industrialFlavors.firstWhere((f) => f.id == 'industrial_pipe');

    test('keeps its ring in all keys, over a low on their note', () {
      expect(f.ownMetal, isTrue);
      for (var v = 0; v < f.variations; v++) {
        for (final home in const [36.71, 41.2, 49.0, 61.7]) {
          for (final step in const [0, 2]) {
            final x = _strike(f, home: home, variation: v, step: step);
            final why = '$v on $home';
            final (hz, _, _) = _line(x, 0.005, 0.3);
            expect(_semis(hz, 1346.6), closeTo(0, 0.12), reason: why);
            // The low is on its note a tenth of a second after the hit, and
            // stays there.
            final m = _mid(x);
            for (final (from, to) in const [(0.1, 0.24), (0.2, 0.37)]) {
              expect(_cents(m, home, from, to), closeTo(0, 35), reason: why);
            }
          }
        }
      }
    });

    test('falls at least 9 dB before the next kick', () {
      for (var v = 0; v < f.variations; v++) {
        for (final beat in const [0.343, 0.375, 0.42]) {
          final x = _strike(f, variation: v, beat: beat);
          double ring(double from) => _db(
            _tone(_mid(x), 1346.6, from, 0.06).$1 +
                _tone(_side(x), 1346.6, from, 0.06).$1,
          );
          expect(
            ring(0.01) - ring(beat - 0.07),
            greaterThan(9),
            reason: '$v $beat',
          );
        }
      }
    });

    test('moves where the user moves it, all of it', () {
      for (final up in const [-5, 3, 12]) {
        final by = math.pow(2, up / 12).toDouble();
        final (hz, _, _) = _line(_strike(f, up: up), 0.005, 0.3);
        expect(_semis(hz, 1346.6 * by), closeTo(0, 0.12));
      }
    });
  });

  test('the crashes: wide noise at full level at once, then a rough low', () {
    for (final id in const ['industrial_slam', 'industrial_grind']) {
      final f = industrialFlavors.firstWhere((f) => f.id == id);
      for (var v = 0; v < f.variations; v++) {
        final x = _strike(f, variation: v), why = '$id $v';
        final m = _mid(x), top = _filter(m, 400, high: true);
        final low = _filter(m, 150);
        double at(Float64List y, int from, int to) =>
            _db(_power(y, from * _sr ~/ 1000, to * _sr ~/ 1000));
        expect(at(top, 0, 5), greaterThan(at(top, 10, 60) - 4), reason: why);
        expect(at(top, 0, 60), greaterThan(at(top, 200, 370)), reason: why);
        expect(at(low, 200, 370), greaterThan(-12), reason: why);
        expect(
          at(_filter(_side(x), 400, high: true), 0, 60),
          greaterThan(at(top, 0, 60) - 14),
          reason: why,
        );
      }
    }
  });

  test('a short crash leaves air before the next one', () {
    for (final id in const ['industrial_slam', 'industrial_grind']) {
      final f = industrialFlavors.firstWhere((f) => f.id == id);
      for (final cut in const [KickCut.half, KickCut.quarter]) {
        final sec = cut.beats * 0.375;
        final m = _mid(_strike(f, cut: cut, sec: sec)), n = m.length;
        expect(
          _db(_power(m, n * 19 ~/ 20)),
          lessThan(_db(_power(m, 0, n ~/ 2)) - 15),
          reason: '$id ${cut.name}',
        );
      }
    }
  });

  test('a short one has the tone of the metal too', () {
    final x = _strike(
      industrialFlavors.first,
      cut: KickCut.quarter,
      sec: 0.09375,
    );
    expect(_over(x, kMetalHz, 0, 0.09), greaterThan(8));
  });

  test('the same strike is the same, another take nearly', () {
    for (final (f, v) in _all) {
      final a = _strike(f, variation: v);
      final again = _strike(f, variation: v);
      expect(
        [
          for (var i = 0; i < a.length; i++)
            if (a[i] != again[i]) i,
        ],
        isEmpty,
        reason: f.id,
      );
      for (var take = 1; take < 4; take++) {
        final b = _strike(f, variation: v, take: take);
        var ab = 0.0, aa = 0.0, bb = 0.0;
        for (var i = 0; i < a.length; i++) {
          ab += a[i] * b[i];
          aa += a[i] * a[i];
          bb += b[i] * b[i];
        }
        expect(
          ab / math.sqrt(aa * bb),
          inExclusiveRange(0.85, 0.99999),
          reason: '${f.id} $v take $take',
        );
      }
      for (final step in const [1, 2]) {
        _whole(_strike(f, variation: v, step: step), 0.375, '${f.id} $step');
      }
    }
  });

  test('a long one is one steady note', () {
    for (final (f, v) in _all) {
      const sec = 1.8;
      final x = _strike(
        f,
        variation: v,
        held: true,
        sec: sec,
        cut: KickCut.double,
      );
      final why = '${f.id} $v';
      _whole(x, sec, why);
      final m = _mid(x), hz = _hz(f, 41.2);
      expect(_cents(m, hz, 0.45, 1.7), closeTo(0, 10), reason: why);
      final wave = _sr / hz * (0.1 * hz).round();
      void steady(Float64List y, int waves, double most) {
        final at = [
          for (
            var t = 0.42 * _sr;
            t + waves * wave < 1.79 * _sr;
            t += waves * wave
          )
            _db(_power(y, t.round(), (t + waves * wave).round())),
        ];
        expect(
          at.reduce(math.max) - at.reduce(math.min),
          lessThan(most),
          reason: why,
        );
      }

      steady(m, 1, 1);
      for (final (lo, hi) in const [
        (150.0, 600.0),
        (600.0, 2500.0),
        (2500.0, 9000.0),
      ]) {
        steady(_filter(_filter(m, lo, high: true), hi), 3, 3);
      }
    }
  });

  test('a bend moves the low and arrives', () {
    for (final f in industrialFlavors) {
      for (final bend in KickBend.values) {
        final x = _strike(
          f,
          held: true,
          sec: 1.125,
          cut: KickCut.double,
          bend: bend,
        );
        expect(
          _cents(
            _mid(x),
            _hz(f, 41.2) * math.pow(2, bend.at(3) / 12),
            0.8,
            1.12,
          ),
          closeTo(0, 10),
          reason: '${f.id} ${bend.name}',
        );
      }
    }
  });

  test('cut anywhere it is still a kick', () {
    for (final (f, v) in _all) {
      for (final cut in KickCut.values) {
        final sec = cut.beats * 0.375, why = '${f.id} $v ${cut.name}';
        final x = _strike(f, variation: v, cut: cut, sec: sec);
        _whole(x, sec, why);
        final low = _filter(_mid(_played(f, x)), 150);
        expect(_peak(low), greaterThan(0.44), reason: why);
      }
      final m = _mid(_played(f, _strike(f, variation: v)));
      expect(_peak(m, 47 * _sr ~/ 1000), greaterThan(0.5), reason: f.id);
    }
  });

  test('the hit of a break: a crash, its note at once, and no tone', () {
    for (final home in const [36.71, 49.0]) {
      final x = _strike(industrialBreak, home: home, sec: 0.75);
      _whole(x, 0.75, 'break on $home');
      final m = _mid(x), top = _filter(m, 500, high: true);
      expect(_cents(m, _hz(industrialBreak, home), 0.15, 0.4), closeTo(0, 25));
      double topIn(double from, double to) =>
          _db(_power(top, (from * _sr).round(), (to * _sr).round()));
      expect(topIn(0, 0.04) - topIn(0.15, 0.3), greaterThan(20));
      expect(topIn(0.3, 0.7), lessThan(-45));
      // Nothing of it stands alone.
      for (final hz in [kMetalHz, kMetalHz * 0.75, 1560.4]) {
        expect(_over(x, hz, 0.05, 0.3), lessThan(10), reason: '$hz');
      }
    }
  });

  test('guests are few, and less hard than what an edit ends on', () {
    final guests = industrialFlavors.where((f) => f.guest).toList();
    expect(
      [for (final f in guests) f.id],
      ['industrial_slam', 'industrial_grind'],
    );
    for (final f in industrialFlavors) {
      if (f.guest) continue;
      expect(f.hardness, greaterThanOrEqualTo(guests.first.hardness));
      expect(f.hardness, greaterThanOrEqualTo(guests.last.hardness));
    }
  });

  test('the anvil leads, and there is always something else to play', () {
    final r = math.Random(7);
    var pipes = 0;
    for (var i = 0; i < 2000; i++) {
      final s = SongFacts(
        kickBpm: 150 + 25 * r.nextDouble(),
        homeHz: 32 + 34 * r.nextDouble(),
        energy: r.nextDouble(),
        vocals: r.nextDouble(),
        bassClarity: r.nextDouble(),
        brightness: r.nextDouble(),
        minor: r.nextBool(),
      );
      final fit = [for (final f in industrialFlavors) f.fit(s)];
      expect(fit.every((x) => x >= 0 && x <= 1), isTrue);
      expect(fit.first, fit.reduce(math.max));
      expect(fit.where((x) => x >= 0.5).length, greaterThanOrEqualTo(4));
      // (The pipe comes by itself in few songs.)
      expect(industrialFlavors[2].id, 'industrial_pipe');
      if (fit[2] >= 0.5) pipes++;
    }
    expect(pipes, inInclusiveRange(1, 600));
  });
}
