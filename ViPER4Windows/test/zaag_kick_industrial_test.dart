// The industrial kicks: what every kick has to hold to, and that the metal
// that makes the style is in them.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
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
    foldHome(home, lowest: f.lowest) * math.pow(2, up / 12);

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

/// Where the metal of a flavor sounds best in its tone [v]; null: its voice
/// is another one.
double? _aim(KickFlavor f, int v) => switch (f.id) {
  'industrial_anvil' => v == 3 ? 0.68 : 1,
  'industrial_press' || 'industrial_rust' => 1,
  'industrial_chain' => 1.32,
  _ => null,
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
      if (_aim(f, v) == null) continue;
      final x = _strike(f, variation: v), why = '${f.id} $v';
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
      // Both weigh about the same, and neither buries the other.
      expect(topIn(280, 370), greaterThan(-21), reason: why);
    }
  });

  test('the metal rings over it, tuned to the note', () {
    for (final (f, v) in _all) {
      final aim = _aim(f, v);
      if (aim == null) continue;
      for (final home in const [36.71, 41.2, 55.0]) {
        final x = _strike(f, home: home, variation: v);
        final r = metalRatio(home, aim: aim, other: v == 1);
        for (final line in const [867.2, 1560.4]) {
          expect(
            _over(x, line * r, 0.08, 0.28),
            greaterThan(10),
            reason: '${f.id} $v on $home: ${(line * r).round()} Hz',
          );
        }
        // Its top is as wide as it is loud, and it is loud.
        final m = _power(_filter(_mid(x), 2000, high: true));
        final s = _power(_filter(_side(x), 2000, high: true));
        expect(_db(s / m), closeTo(0, 4), reason: '${f.id} $v');
        expect(_db(m + s), greaterThan(-22), reason: '${f.id} $v');
      }
    }
  });

  test('the pipe rings on the note of the bar or on its fifth', () {
    final f = industrialFlavors.firstWhere((f) => f.id == 'industrial_pipe');
    for (final home in const [36.71, 41.2, 49.0, 55.0, 61.74]) {
      for (final v in const [0, 1, 3]) {
        final x = _strike(f, home: home, variation: v);
        double best(double hz) => [
          for (var k = foldHome(hz, lowest: 800); k < 2000; k *= 2)
            _over(x, k, 0.02, 0.15),
        ].reduce(math.max);
        expect(
          math.max(best(home), best(home * 1.4983)),
          greaterThan(12),
          reason: '$v on $home',
        );
      }
    }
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
    expect(_over(x, 867.2 * metalRatio(41.2), 0, 0.09), greaterThan(8));
  });

  test('the metal stands in the chord and near its own pitch', () {
    for (final aim in const [1.0, 0.68, 1.32]) {
      for (var n = 0; n < 12; n++) {
        final home = 32.7032 * math.pow(2, n / 12);
        final a = metalRatio(home, aim: aim);
        final b = metalRatio(home, aim: aim, other: true);
        for (final r in [a, b]) {
          // Its strongest line: the note itself, or the fifth over it.
          final over = 12 * math.log(867.2 * r / home) / math.ln2 % 12;
          final off = [0, 7, 12].map((k) => (over - k).abs()).reduce(math.min);
          expect(off, lessThan(0.3), reason: '$n');
        }
        expect(12 * math.log(a / aim) / math.ln2, inInclusiveRange(-3.7, 3.7));
        expect(12 * math.log(b / aim) / math.ln2, inInclusiveRange(-6.3, 6.3));
        expect((a - b).abs(), greaterThan(0.1));
      }
    }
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
        expect(_peak(_filter(_mid(x), 150)), greaterThan(0.45), reason: why);
      }
      final m = _mid(_strike(f, variation: v));
      expect(_peak(m, 47 * _sr ~/ 1000), greaterThan(0.5), reason: f.id);
    }
  });

  test('the hit of a break falls onto the note and rings for seconds', () {
    for (final home in const [36.71, 49.0]) {
      final x = _strike(industrialBreak, home: home, sec: 3);
      _whole(x, 3, 'break on $home');
      final m = _mid(x);
      expect(_cents(m, _hz(industrialBreak, home), 1.75, 2.6), closeTo(0, 10));
      final top = _filter(m, 500, high: true);
      expect(_db(_power(top, _sr, 2 * _sr)), greaterThan(-50));
      expect(
        _over(x, 867.2 * metalRatio(home, aim: 0.75), 0.3, 0.8),
        greaterThan(10),
      );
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
    }
  });
}
