// The krach kicks: what every kick has to hold to, and what makes the style:
// a squeal that stands still on the multiples of the note, over a low that is
// deep, in the middle and there at once.

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_kick_krach.dart';

const _sr = 44100;

Float32List _first(int sr) => krachFlavors.first.strike(
  BeatStrike(homeHz: 51.9, beat: 0.35, sec: 1.4, sr: sr, held: true),
);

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
  var top = 0.0, first = -1;
  expect(x.every((v) => v.isFinite), isTrue, reason: why);
  for (var i = 0; i < x.length; i++) {
    top = math.max(top, x[i].abs());
    if (first < 0 && x[i].abs() > 0.089) first = i ~/ 2;
  }
  // (A tone that is louder at the same peak has a lower one.)
  expect(top, inInclusiveRange(0.8, 0.892), reason: why);
  expect(first, lessThan(_sr / 1000), reason: '$why: late');
  expect(x.last.abs(), lessThan(1e-3), reason: why);
}

/// Every flavor in every tone it has.
Iterable<(KickFlavor, int)> get _all sync* {
  for (final f in krachFlavors) {
    for (var v = 0; v < f.variations; v++) {
      yield (f, v);
    }
  }
}

void main() {
  test('every tone is on the note, deep, and in the middle', () {
    for (final (f, v) in _all) {
      for (final home in const [34.65, 41.2, 46.25, 55.0, 65.0]) {
        for (final up in home == 41.2 ? const [0, 3, 7, 12] : const [0]) {
          final why = '${f.id} $v at $home +$up';
          final x = _strike(f, home: home, up: up, variation: v);
          _whole(x, 0.375, why);
          final m = _mid(x), hz = _hz(f, home, up);
          expect(hz / math.pow(2, up / 12), inInclusiveRange(36.7, 73.4));
          expect(_cents(m, hz, 0.2, 0.37).abs(), lessThan(10), reason: why);
          expect(
            _db(_power(_filter(_side(x), 100))) - _db(_power(m)),
            lessThan(-40),
            reason: '$why: low in the sides',
          );
        }
      }
    }
  });

  test('the low is there at once', () {
    for (final (f, v) in _all) {
      final why = '${f.id} $v';
      final low = _filter(_mid(_strike(f, home: 46.25, variation: v)), 150);
      expect(_peak(low, _sr * 30 ~/ 1000), greaterThan(0.4), reason: why);
      // As loud as it gets, but for 3 dB, after 110 ms.
      final wave = (_sr / 46.25).round(), at = _sr * 110 ~/ 1000;
      expect(
        _db(_power(low, at, at + wave)) -
            _db(_power(low, low.length - 2 * wave, low.length - wave)),
        greaterThan(-3),
        reason: why,
      );
    }
  });

  test('a long kick is one note that stays as it is', () {
    for (final (f, v) in _all) {
      final why = '${f.id} $v';
      final x = _strike(
        f,
        home: 46.25,
        sec: 2.4,
        variation: v,
        held: true,
        cut: KickCut.double,
      );
      _whole(x, 2.4, why);
      final m = _mid(x), hz = _hz(f, 46.25);
      expect(_cents(m, hz, 0.45, 2.3).abs(), lessThan(2), reason: why);
      final part = 5 * _sr / hz;
      for (final y in [
        m,
        _filter(m, 150),
        _filter(m, 600, high: true),
        _filter(m, 2500, high: true),
      ]) {
        final levels = [
          for (var t = 0.45 * _sr; t + part < 2.38 * _sr; t += part)
            _db(_power(y, t.round(), (t + part).round())),
        ];
        expect(
          levels.reduce(math.max) - levels.reduce(math.min),
          lessThan(0.5),
          reason: why,
        );
      }
    }
  });

  test('the squeal stands still on the multiples of the note', () {
    for (final (f, v) in _all) {
      for (final home in [v.isEven ? 43.65 : 52.0]) {
        final why = '${f.id} $v at $home';
        final x = _strike(
          f,
          home: home,
          sec: 2.4,
          variation: v,
          held: true,
          cut: KickCut.double,
        );
        final hz = _hz(f, home);
        // (A tone may stand on one side only.)
        final l = Float64List.fromList([
          for (var i = 1; i < x.length; i += 2) x[i],
        ]);
        double level(double k, double from) =>
            _db(_tone(l, k * hz, from, 0.6).$1);
        final on = {
          for (var k = 5; k * hz < 4500; k++) k: level(k.toDouble(), 0.5),
        };
        final best = on.entries.reduce((a, b) => a.value > b.value ? a : b);
        expect(best.value, greaterThan(level(1, 0.5) - 32), reason: why);
        for (var k = 5; k * hz < 4500; k++) {
          expect(
            level(k + 0.5, 0.5),
            lessThan(best.value - 30),
            reason: '$why: a tone between ${k * hz} and the next',
          );
        }
        expect(level(best.key + 0.0, 1.7), closeTo(best.value, 0.2));
      }
    }
  });

  test('a bend ends on its note', () {
    for (final (f, v) in _all) {
      for (final bend in KickBend.values) {
        final why = '${f.id} $v ${bend.name}';
        final x = _strike(
          f,
          sec: 1.125,
          variation: v,
          held: true,
          bend: bend,
          cut: KickCut.double,
        );
        _whole(x, 1.125, why);
        final hz = _hz(f, 41.2) * math.pow(2, bend.at(3) / 12);
        expect(_cents(_mid(x), hz, 0.8, 1.12).abs(), lessThan(10), reason: why);
      }
    }
  });

  test('a short one is a whole kick, with air behind it', () {
    for (final (f, v) in _all) {
      for (final cut in KickCut.values) {
        final sec = cut.beats * 0.343, why = '${f.id} $v ${cut.name}';
        final x = _strike(f, beat: 0.343, sec: sec, variation: v, cut: cut);
        _whole(x, sec, why);
        final m = _mid(x);
        expect(_peak(_filter(m, 150)), greaterThan(0.45), reason: why);
        if (cut.beats < 1) {
          final air = (0.1 * sec).clamp(0.0, 0.02);
          expect(
            _db(_power(m, m.length - (air * _sr).round())),
            lessThan(-30),
            reason: why,
          );
        }
      }
    }
  });

  test('takes differ a little, the same one never does', () {
    for (final (f, v) in _all) {
      final a = _strike(f, variation: v);
      expect(_strike(f, variation: v), a, reason: f.id);
      final b = _strike(f, variation: v, take: 1);
      var ab = 0.0, aa = 0.0, bb = 0.0;
      for (var i = 0; i < a.length; i++) {
        ab += a[i] * b[i];
        aa += a[i] * a[i];
        bb += b[i] * b[i];
      }
      expect(
        ab / math.sqrt(aa * bb),
        inInclusiveRange(0.85, 0.99999),
        reason: '${f.id} $v',
      );
      _whole(_strike(f, variation: v, step: 2), 0.375, '${f.id} $v harder');
    }
  });

  test('the note that opens a break sinks onto the note', () {
    for (final home in const [34.65, 46.25, 65.0]) {
      final x = _strike(krachSub, home: home, sec: 3);
      _whole(x, 3, 'sub $home');
      expect(
        _cents(_mid(x), _hz(krachSub, home), 1.75, 2.6).abs(),
        lessThan(10),
      );
    }
  });

  test('every rhythm can be played', () {
    void bar(List<KickStep> steps, String why) {
      expect(steps, isNotEmpty, reason: why);
      var last = -100, free = 0.0;
      for (final s in steps) {
        // (Two hits closer than 50 ms are one.)
        expect((s.tick - last) * 60 / 190 / kTicksPerBeat, greaterThan(0.05));
        expect(s.tick, inInclusiveRange(0, kTicksPerBar - 1), reason: why);
        expect(s.tick, greaterThanOrEqualTo(free), reason: '$why: too long');
        last = s.tick;
        free = s.tick + s.beats! * kTicksPerBeat;
      }
    }

    final ids = <String>{};
    for (final f in krachFlavors) {
      expect(f.len.longHolds, isTrue);
      expect(f.grooves, hasLength(3));
      for (final g in f.grooves) {
        expect(ids.add(g.id), isTrue, reason: g.id);
        expect(g.bars.first.first.tick, 0, reason: g.id);
        expect(g.smallFills.length, greaterThanOrEqualTo(3));
        expect(g.bigFills.length, greaterThanOrEqualTo(3));
        for (final b in [...g.bars, ...g.smallFills, ...g.bigFills]) {
          bar(b, g.id);
        }
        // No kick is held into the next one, over the bar line neither.
        final all = [
          for (final (i, b) in [...g.bars, g.bars.first].indexed)
            for (final s in b) (at: i * 4 + s.tick / kTicksPerBeat, step: s),
        ];
        for (var i = 0; i + 1 < all.length; i++) {
          final end = all[i].at + all[i].step.beats!;
          expect(end, lessThanOrEqualTo(all[i + 1].at + 1e-6), reason: g.id);
          expect(all[i + 1].at - end, lessThan(1.5), reason: g.id);
        }
      }
    }
  });

  test('a strike is the same whatever was struck before it', () async {
    final alone = await Isolate.run(() => _first(44100));
    _first(96000);
    _first(48000);
    expect(_first(44100), alone);
  });

  test('"All of them" has all of them in three drops or two long ones', () {
    final all = krachPlans.firstWhere((p) => p.id == 'krach_all');
    for (final drops in [
      [for (final d in all.drops) d.take(3)],
      [for (final d in all.drops.take(2)) d],
    ]) {
      expect({
        for (final d in drops)
          for (final b in d) b.flavor,
      }, hasLength(krachFlavors.length));
    }
  });

  test('the plans go through all of the sounds', () {
    final ids = {for (final f in krachFlavors) f.id}, used = <String>{};
    for (final p in krachPlans) {
      expect(p.stabs, isNotEmpty);
      for (final d in p.drops) {
        for (final (i, b) in d.indexed) {
          expect(ids, contains(b.flavor), reason: p.id);
          used.add(b.flavor);
          expect(d[(i + 1) % d.length].flavor, isNot(b.flavor), reason: p.id);
        }
      }
    }
    expect(used, ids);
  });

  test('a song has a choice', () {
    final r = math.Random(7), first = <String>{};
    for (var i = 0; i < 1000; i++) {
      final song = SongFacts(
        kickBpm: 150 + 35 * r.nextDouble(),
        homeHz: 32 + 34 * r.nextDouble(),
        energy: r.nextDouble(),
        vocals: r.nextDouble(),
        bassClarity: r.nextDouble(),
        brightness: r.nextDouble(),
        minor: r.nextBool(),
      );
      final fits = {for (final f in krachFlavors) f.id: f.fit(song)};
      expect(fits.values, everyElement(inInclusiveRange(0, 1)));
      expect(fits.values.where((x) => x >= 0.5).length, greaterThan(2));
      first.add(fits.entries.reduce((a, b) => a.value >= b.value ? a : b).key);
    }
    expect(first, hasLength(krachFlavors.length));
  });
}
