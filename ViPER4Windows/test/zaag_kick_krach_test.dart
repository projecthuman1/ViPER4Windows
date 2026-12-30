// The krach kicks: what every kick has to hold to, and what makes the style: a
// deep note that stands still, and metal that never does. It wanders, or falls
// away in every beat and comes back into the next one, and no wave of a long
// kick is ever repeated.

import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_kick_krach.dart';
import 'package:viper4windows/services/zaag/zaag_stretch.dart' show FastFft;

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
  bool rough = false,
  // (What is tested here one by one are the kicks from before the driven ones: they
  // are in saved edits. The driven ones: zaag_long_krach_test.dart.)
  bool driven = false,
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
    calm: !rough,
    driven: driven,
  ),
);

double _hz(KickFlavor f, double home, [int up = 0]) =>
    foldHome(home, lowest: f.lowest) * math.pow(2, up / 12);

/// The highest peak of a kick. The waves of the second triplet kick and of two
/// of the high ones stand out and have no flat top, so they are as loud as the
/// others at a higher peak: by what their flavor takes away again, no more. In a
/// mix they come up to where the others do.
double _most(KickFlavor f, int v) =>
    f.id == 'krach_triplet' && v == 1 ||
        f.id == 'krach_high' && v > 0 ||
        f.id == 'krach_twin' && v == 2
    ? math.min(1, 0.892 * math.pow(10, -f.gainDb / 20)).toDouble()
    : 0.892;

/// What every strike is, whatever it was asked for.
void _whole(Float32List x, double sec, String why, [double most = 0.892]) {
  expect(x.length, 2 * math.max(64, (sec * _sr).round()), reason: why);
  var top = 0.0, first = -1;
  expect(x.every((v) => v.isFinite), isTrue, reason: why);
  for (var i = 0; i < x.length; i++) {
    top = math.max(top, x[i].abs());
    if (first < 0 && x[i].abs() > 0.089) first = i ~/ 2;
  }
  // (A tone that is louder at the same peak has a lower one.)
  expect(top, inInclusiveRange(0.8, most), reason: why);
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

/// The levels of [x], dB, in windows of [ms], from [from] to [to] seconds.
List<double> _levels(Float64List x, double ms, double from, double to) {
  final w = (ms * _sr / 1000).round();
  return [
    for (var i = (from * _sr).round(); i + w <= to * _sr; i += w)
      _db(_power(x, i, i + w)),
  ];
}

double _span(Iterable<double> x) => x.reduce(math.max) - x.reduce(math.min);

/// How loud the low note [hz] of [x] is in every wave of it from [from]
/// seconds on, dB.
List<double> _lowOf(Float64List x, double hz, double from, double to) => [
  for (var t = from; t + 1 / hz < to; t += 1 / hz)
    () {
      var re = 0.0, im = 0.0;
      final a = (t * _sr).round(), n = (_sr / hz).round();
      for (var i = a; i < a + n; i++) {
        re += x[i] * math.cos(2 * math.pi * hz * i / _sr);
        im += x[i] * math.sin(2 * math.pi * hz * i / _sr);
      }
      return _db(4 * (re * re + im * im) / n / n);
    }(),
];

/// How much [n] samples of [x] from [a] on are like those from [b] on, -1 to
/// 1, at the best of a few places around [b].
double _alike(Float64List x, int a, int b, int n) {
  var best = -1.0;
  for (var d = -3; d <= 3; d++) {
    var ab = 0.0, aa = 1e-12, bb = 1e-12;
    for (var i = 0; i < n; i++) {
      final p = x[a + i], q = x[b + i + d];
      ab += p * q;
      aa += p * p;
      bb += q * q;
    }
    best = math.max(best, ab / math.sqrt(aa * bb));
  }
  return best;
}

/// The metal of a kick: what is over 400 Hz on both sides of it, dB, in
/// windows of a wave of [hz].
List<double> _metal(Float32List x, double hz, double from, double to) {
  final w = 1000 / hz;
  final l = [
    for (final s in [_mid(x), _side(x)])
      _levels(_filter(s, 400, high: true), w, from, to),
  ];
  return [
    for (var i = 0; i < l[0].length; i++)
      _db(math.pow(10, l[0][i] / 10) + math.pow(10, l[1][i] / 10) + 0.0),
  ];
}

/// How strong what is around [hz] is at every sample of [x].
Float64List _around(Float64List x, double hz) {
  final parts = [
    for (final turn in const [0.0, 0.25])
      _filter(
        Float64List.fromList([
          for (var i = 0; i < x.length; i++)
            x[i] * math.cos(2 * math.pi * (hz * i / _sr + turn)),
        ]),
        250,
      ),
  ];
  return Float64List.fromList([
    for (var i = 0; i < x.length; i++)
      parts[0][i] * parts[0][i] + parts[1][i] * parts[1][i],
  ]);
}

/// How two of them go together: 1 as one, -1 one after the other.
double _together(Float64List a, Float64List b) {
  final ma = a.reduce((x, y) => x + y) / a.length;
  final mb = b.reduce((x, y) => x + y) / b.length;
  var ab = 0.0, aa = 1e-20, bb = 1e-20;
  for (var i = 0; i < a.length; i++) {
    ab += (a[i] - ma) * (b[i] - mb);
    aa += (a[i] - ma) * (a[i] - ma);
    bb += (b[i] - mb) * (b[i] - mb);
  }
  return ab / math.sqrt(aa * bb);
}

/// To the ear: the two filters every loudness meter has, dB.
double _loud(Float32List x, [double from = 0, double? to]) {
  var sum = 0.0, n = 0;
  final a = (from * _sr).round();
  final b = to == null ? x.length ~/ 2 : (to * _sr).round();
  for (final s in [_mid(x), _side(x)]) {
    // (A shelf of 4 dB over 1.5 kHz, and little under 40 Hz.)
    final top = _filter(s, 1500, high: true), low = _filter(s, 40, high: true);
    for (var i = a; i < b; i++) {
      final v = low[i] + 0.58 * top[i];
      sum += 2 * v * v;
    }
    n = b - a;
  }
  return _db(sum / n);
}

/// The clearest tone of [x] between [lo] and [hi] Hz, 20 ms from [from] seconds
/// on, and how much of all that is over the low it is, on both sides.
(double, double) _ring(Float32List x, double from, double lo, double hi) {
  var best = 0.0, at = 0.0, all = 0.0;
  final sides = [
    for (final s in [0, 1])
      _filter(
        Float64List.fromList([for (var i = s; i < x.length; i += 2) x[i]]),
        300,
        high: true,
      ),
  ];
  for (final s in sides) {
    all += _power(s, (from * _sr).round(), ((from + 0.02) * _sr).round());
  }
  for (var hz = lo; hz <= hi; hz += 10) {
    // (Eight times: what a sine has less in this window.)
    final p =
        8 *
        (_tone(sides[0], hz, from, 0.02).$1 +
            _tone(sides[1], hz, from, 0.02).$1);
    if (p > best) (best, at) = (p, hz);
  }
  return (at, best / all);
}

/// How far the metal of every flavor falls inside a beat, dB, at least and at
/// most: in a single kick, and in a long one; and how much of it comes back
/// before the single kick is over, at least. (Kicks with a gallop of their own in
/// a long one: [_gallops].)
const _falls = {
  'krach_wall': ((4.0, 10.5), (0.0, 3.0), 0.0),
  'krach_dark': ((15.0, 25.0), (12.0, 20.0), 10.0),
  'krach_tone': ((14.0, 22.0), (3.5, 18.0), 10.0),
  'krach_twin': ((3.0, 7.0), (1.0, 8.0), 0.0),
  'krach_bark': ((9.0, 17.0), (6.5, 16.0), 0.0),
  'krach_triplet': ((5.0, 13.0), (3.5, 9.0), 0.0),
  'krach_high': ((4.0, 10.0), (5.0, 9.0), 1.5),
  'krach_roll': ((13.0, 23.0), (7.0, 20.0), 10.0),
};

/// The same in a long one, for the kicks that gallop otherwise than their flavor
/// does: from a light one to a clear one, and no two alike.
const _gallops = {
  ('krach_wall', 1): (3.0, 7.0),
  ('krach_wall', 2): (7.0, 12.0),
  ('krach_twin', 0): (6.0, 12.0),
  ('krach_triplet', 0): (7.5, 12.0),
  ('krach_triplet', 2): (7.0, 12.0),
  ('krach_high', 0): (8.0, 12.5),
  ('krach_high', 1): (5.0, 12.0),
  ('krach_high', 2): (5.0, 13.0),
};

void main() {
  test('every tone is on the note, deep, and in the middle', () {
    for (final (f, v) in _all) {
      for (final home in const [36.71, 41.2, 46.25, 55.0, 65.0]) {
        for (final up in home == 41.2 ? const [0, 3, 7, 12] : const [0]) {
          final why = '${f.id} $v at $home +$up';
          final x = _strike(f, home: home, up: up, variation: v);
          _whole(x, 0.375, why, _most(f, v));
          final m = _mid(x), hz = _hz(f, home, up);
          expect(hz / math.pow(2, up / 12), inInclusiveRange(36.7, 73.4));
          // (The low reaches the ceiling: a flat top has more of its note than
          // a sine of the same height.)
          expect(
            _lowOf(m, hz, 0.03, 0.37).reduce(math.max),
            greaterThan(_db(0.89 * 0.89) - 1.2),
            reason: '$why: not deep',
          );
          expect(
            _db(_power(_filter(_side(x), 100))) - _db(_power(m)),
            lessThan(-35),
            reason: '$why: low in the sides',
          );
        }
      }
    }
  });

  test('a long kick is one deep note that stands still', () {
    for (final (f, v) in _all) {
      for (final (home, bpm) in const [
        (38.89, 150),
        (46.25, 170),
        (65.4, 185),
      ]) {
        final why = '${f.id} $v at $home, $bpm BPM';
        final beat = 60 / bpm, sec = 7 * beat;
        final x = _strike(
          f,
          home: home,
          beat: beat,
          sec: sec,
          variation: v,
          held: true,
          cut: KickCut.double,
        );
        _whole(x, sec, why, _most(f, v));
        final m = _mid(x), hz = _hz(f, home);
        expect(_cents(m, hz, beat, sec - 0.05).abs(), lessThan(2), reason: why);
        // From where the hit is over to the end: no breath in it, and no step
        // where one beat goes over into the next.
        final low = _lowOf(m, hz, beat, sec - 0.02);
        expect(_span(low), lessThan(2.1), reason: why);
        for (var i = 1; i < low.length; i++) {
          expect((low[i] - low[i - 1]).abs(), lessThan(1.2), reason: why);
        }
      }
    }
  });

  test('struck harder it is still one deep note', () {
    // (One way for all of them: the low is kept level for the metal it is
    // really struck with, see [KrachKick.dips].)
    for (final (f, v) in _all) {
      for (final (step, most) in const [(1, 2.4), (2, 2.6)]) {
        for (final (home, bpm) in const [(43.65, 150), (61.7, 175)]) {
          final beat = 60 / bpm;
          final x = _strike(
            f,
            home: home,
            beat: beat,
            sec: 6 * beat,
            variation: v,
            step: step,
            held: true,
            cut: KickCut.double,
          );
          expect(
            _span(_lowOf(_mid(x), _hz(f, home), beat, 6 * beat - 0.02)),
            lessThan(most),
            reason: '${f.id} $v, $step harder, at $home',
          );
        }
      }
    }
  });

  test('the long kicks of every rhythm start on a beat', () {
    // (Their metal goes by the beats from their hit on: so it goes by those of
    // the song.)
    var many = 0;
    for (final f in krachFlavors) {
      for (final g in f.grooves) {
        for (final bar in [...g.bars, ...g.smallFills, ...g.bigFills]) {
          for (final s in bar.where((s) => s.held)) {
            many++;
            expect(s.tick % kTicksPerBeat, 0, reason: g.id);
          }
        }
      }
    }
    expect(many, greaterThan(50));
  });

  test('a drop has its low from its first hit on', () {
    const beat = 60 / 170;
    for (final (f, v) in _all) {
      // The low of a held one, dB.
      final low = _db(
        _power(
          _filter(_mid(_strike(f, beat: beat, sec: 1, variation: v)), 110),
          _sr ~/ 5,
          _sr ~/ 3,
        ),
      );
      for (final g in f.grooves) {
        final steps = g.opens ?? g.bars.first;
        final bar = Float64List((2.5 * beat * _sr).round());
        for (final (i, s) in steps.indexed) {
          final at = (s.tick / kTicksPerBeat * beat * _sr).round();
          if (at >= bar.length) break;
          final next = i + 1 < steps.length
              ? steps[i + 1].tick
              : 2 * kTicksPerBar;
          final way = (next - s.tick) / kTicksPerBeat;
          final x = _mid(
            f.strike(
              BeatStrike(
                homeHz: 49,
                beat: beat,
                sec: s.beats! * beat,
                variation: v,
                cut: s.held ? KickCut.double : KickCut.of(way),
                held: s.held,
              ),
            ),
          );
          for (var k = 0; k < x.length && at + k < bar.length; k++) {
            bar[at + k] = x[k];
          }
        }
        // Steps of 10 ms, each over a wave of the low.
        final y = _filter(bar, 110);
        final there = [
          for (var i = 0; i + _sr ~/ 50 < y.length; i += _sr ~/ 100)
            _db(_power(y, i, i + _sr ~/ 50)) > low - 10,
        ];
        final why = '${g.id} ${v + 1}';
        expect(there.indexOf(true), lessThanOrEqualTo(6), reason: why);
        var gone = 0, longest = 0;
        for (final on in there) {
          gone = on ? 0 : gone + 1;
          longest = math.max(longest, gone);
        }
        // (Half a beat is 18 of them.)
        expect(longest, lessThanOrEqualTo(15), reason: why);
      }
    }
  });

  test('no wave of it comes twice', () {
    for (final (f, v) in _all) {
      final why = '${f.id} $v';
      const beat = 0.36, home = 46.25;
      final x = _strike(
        f,
        home: home,
        beat: beat,
        sec: 7 * beat,
        variation: v,
        held: true,
        cut: KickCut.double,
      );
      final top = _filter(_mid(x), 400, high: true);
      final wave = _sr / home, per = beat * _sr;
      final waves = [
        for (var a = per; a + 2.2 * wave < 6 * per; a += wave)
          _alike(top, a.round(), (a + wave).round(), wave.round()),
      ];
      // (A beat later, on the same place of a wave.)
      final next = (per / wave).round() * wave;
      final beats = [
        for (var b = 1; b < 5; b++)
          _alike(top, (b * per).round(), (b * per + next).round(), per.round()),
      ];
      final mean = waves.reduce((a, b) => a + b) / waves.length;
      // (A hum is much the same from wave to wave, but never quite.)
      expect(mean, lessThan(0.992), reason: why);
      expect(waves.reduce(math.max), lessThan(0.995), reason: why);
      expect(beats.reduce(math.max), lessThan(0.994), reason: why);
    }
  });

  test('the metal falls away in every beat and comes back into the next', () {
    for (final (f, v) in _all) {
      final why = '${f.id} $v', hz = 46.25;
      final (single, all, comes) = _falls[f.id]!;
      final long = _gallops[(f.id, v)] ?? all;
      for (final beat in const [0.4, 0.333]) {
        final one = _metal(
          _strike(f, home: hz, beat: beat, variation: v),
          hz,
          0,
          beat - 0.01,
        );
        final head = one.take((0.05 * hz).ceil()).reduce(math.max);
        final hole = one.reduce(math.min), at = one.indexOf(hole);
        final back = one.skip(at).reduce(math.max) - hole;
        expect(
          head - hole,
          inInclusiveRange(single.$1, single.$2),
          reason: why,
        );
        expect(back, greaterThanOrEqualTo(comes), reason: why);
        final x = _strike(
          f,
          home: hz,
          beat: beat,
          sec: 7 * beat,
          variation: v,
          held: true,
          cut: KickCut.double,
        );
        for (var b = 1; b < 6; b++) {
          final l = _metal(x, hz, b * beat, (b + 1) * beat);
          expect(
            _span(l),
            inInclusiveRange(long.$1, long.$2),
            reason: '$why, beat $b',
          );
        }
      }
    }
  });

  test('a bark is one hit: nothing strikes or answers after its shout', () {
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_bark');
    // The tone of the shout of each one, Hz.
    const shouts = [755.0, 1360.0, 1090.0];
    const homes = [38.89, 46.25, 65.41], beats = [0.414, 0.353, 0.316];
    for (var v = 0; v < f.variations; v++) {
      for (final (i, hz) in homes.indexed) {
        for (final beat in [beats[i], beats[(i + v + 1) % 3]]) {
          for (final cut in [
            KickCut.quarter,
            KickCut.third,
            KickCut.whole,
            KickCut.double,
          ]) {
            final why = '${v + 1} at $hz, beat $beat, ${cut.name}';
            final held = cut == KickCut.double;
            final long = cut == KickCut.whole ? beat : cut.beats * beat * 0.86;
            final x = _strike(
              f,
              home: hz,
              beat: beat,
              sec: held ? 4 * beat : long,
              variation: v,
              held: held,
              cut: cut,
            );
            // The metal over a wave of the low, dB (out of its running sum).
            final sum = Float64List(x.length ~/ 2 + 1);
            for (final s in [_mid(x), _side(x)]) {
              final y = _filter(_filter(s, 500, high: true), 5000);
              var e = 0.0;
              for (var i = 0; i < y.length; i++) {
                sum[i + 1] += e += y[i] * y[i];
              }
            }
            double metal(double at) {
              final a = math.max(0, ((at - 0.5 / hz) * _sr).round());
              final b = math.min(
                sum.length - 1,
                ((at + 0.5 / hz) * _sr).round(),
              );
              return _db((sum[b] - sum[a]) / (b - a));
            }

            for (var b = 0; b < (held ? 3 : 1); b++) {
              final from = b * beat;
              // (Half a wave before the next hit its own metal comes in.)
              final to =
                  from +
                  (held
                      ? beat - 0.5 / hz
                      : long - (cut.beats < 1 ? 0.03 : 0.01));
              final l = [
                for (var t = from + 0.03; t < to; t += 0.0025) metal(t),
              ];
              for (var i = 0; i + 8 < l.length; i++) {
                expect(l[i + 8] - l[i], lessThan(5.5), reason: '$why, beat $b');
              }
              if (cut.beats < 1) continue;
              final head = [
                for (var t = 0.02; t < 0.05; t += 0.0025) metal(from + t),
              ].reduce(math.max);
              double around(double a, double b) {
                final part = [
                  for (var t = a; t < b; t += 0.0025 / beat)
                    metal(from + t * beat),
                ];
                return part.reduce((a, b) => a + b) / part.length;
              }

              final dip = head - around(0.42, 0.52);
              final end = head - around(0.8, 0.92);
              if (!held) {
                // Its metal is gone for good, and the low there from the start.
                expect(end, greaterThan(8), reason: why);
                expect(end, greaterThan(dip - 1), reason: why);
                final low = _lowOf(_mid(x), hz, 0.01, beat - 0.02);
                expect(low.first, greaterThan(low.last - 7), reason: why);
                continue;
              }
              // Held it dips and grows back, and the hit is still the loudest.
              expect(dip, greaterThan(6), reason: why);
              expect(end, inInclusiveRange(1.5, dip - 1.5), reason: why);
              // (What it comes back with is a hum, no tone: see below.)
              final mid = _mid(x);
              double strongest(double a, double b) {
                var best = 0.0, at = 0.0;
                for (var tone = 500.0; tone < 2000; tone += 10) {
                  final p = _tone(mid, tone, from + a, b - a).$1;
                  if (p > best) (best, at) = (p, tone);
                }
                return at;
              }

              final shout = strongest(0.005, 0.075);
              expect(
                (shout / shouts[v] - 1).abs(),
                lessThan(0.08),
                reason: why,
              );
            }
          }
        }
      }
    }
  });

  test('the dark ones leave the low really alone, then strike clearly', () {
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_dark');
    for (var v = 0; v < f.variations; v++) {
      for (final (hz, beat) in const [
        (38.89, 0.4),
        (46.25, 0.353),
        (55.0, 0.375),
        (65.4, 0.333),
      ]) {
        final why = '$v at $hz, beat $beat';
        final x = _strike(
          f,
          home: hz,
          beat: beat,
          sec: 5 * beat,
          variation: v,
          held: true,
          cut: KickCut.double,
        );
        final top = [
          for (final s in [_mid(x), _side(x)]) _filter(s, 1500, high: true),
        ];
        // Over the low, dB, in a part of a beat; and the steepest step there.
        double over(double from, double to) => _db(
          [
            for (final s in top)
              _power(s, (from * _sr).round(), (to * _sr).round()),
          ].reduce((a, b) => a + b),
        );
        double step(double from, double to) {
          var most = 0.0;
          for (var i = (from * _sr).round(); i < to * _sr; i++) {
            most = math.max(most, (x[2 * i + 2] - x[2 * i]).abs());
          }
          return most;
        }

        for (var b = 0; b < 4; b++) {
          final at = b * beat;
          final from = at + 0.27 * beat, to = at + 0.39 * beat;
          final strokes = over(at + 0.55 * beat, at + 0.95 * beat);
          expect(over(from, to) - strokes, lessThan(-20), reason: why);
          // (The low by itself has slanted sides. Metal jumps.)
          expect(step(from, to), lessThan(0.07), reason: why);
          for (var t = at + 0.55 * beat; t + 1 / hz < at + beat; t += 1 / hz) {
            expect(step(t, t + 1 / hz), greaterThan(0.2), reason: why);
          }
        }
      }
    }
  });

  test('the dark ones gallop: a strong start, a hole, and a way back up', () {
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_dark');
    for (var v = 0; v < f.variations; v++) {
      for (final (hz, beat, step) in const [
        (41.2, 0.4, 0),
        (46.25, 0.36, 0),
        (48.95, 0.375, 0),
        (55.0, 0.343, 0),
        (65.4, 0.324, 0),
        (41.2, 0.4, 2),
        (55.0, 0.343, 2),
      ]) {
        final why = '$v at $hz, beat $beat, $step harder';
        final x = _strike(
          f,
          home: hz,
          beat: beat,
          sec: 9 * beat,
          variation: v,
          step: step,
          held: true,
          cut: KickCut.double,
        );
        // How far the metal jumps in the wave around a place of the beat (the
        // low by itself never goes this fast), on average.
        double jumps(
          double from,
          double to, {
          List<int> beats = const [1, 2, 3, 4, 6, 7],
        }) {
          var sum = 0.0, n = 0;
          for (final b in beats) {
            for (var t = from; t <= to; t += 0.005) {
              final a = ((b * beat + t - 0.5 / hz) * _sr).round();
              for (var i = a; i < a + _sr / hz; i++) {
                final d = (x[2 * i + 2] - x[2 * i]).abs();
                if (d > 0.07) sum += d;
              }
              n++;
            }
          }
          return sum / n;
        }

        final strokes = jumps(0.8 * beat, 0.95 * beat);
        // It is strongest a little after the beat, not on it.
        final accent = jumps(0.035, 0.05);
        expect(accent, greaterThan(1.45 * strokes), reason: why);
        expect(jumps(0.3 * beat, 0.36 * beat), lessThan(0.1), reason: why);
        // Then it grows into the next beat.
        final back = [
          for (final at in const [0.45, 0.57, 0.75, 0.93])
            jumps((at - 0.02) * beat, (at + 0.02) * beat),
        ];
        expect(back.last, greaterThan(1.1 * back[1]), reason: why);
        if (step == 0) {
          // Every wave has more of it than the one before. (Struck harder there
          // is so much metal everywhere that this is less clear.)
          expect(accent, greaterThan(1.15 * jumps(0, 0.01)), reason: why);
          for (var i = 1; i < back.length; i++) {
            expect(back[i], greaterThan(1.05 * back[i - 1]), reason: why);
          }
          expect(back.last, greaterThan(1.35 * back[1]), reason: why);
        }
        // The sixth beat is struck again on its half: a strong start and a
        // hole where the others have their strokes.
        final again = jumps(0.5 * beat + 0.035, 0.5 * beat + 0.05, beats: [5]);
        expect(again, greaterThan(1.3 * strokes), reason: why);
        final gap = jumps(0.8 * beat, 0.86 * beat, beats: [5]);
        expect(gap, lessThan(0.1), reason: why);
      }
    }
  });

  test('the second dark one is held as the first one is', () {
    // (At any strength: what a harder strike does goes by the recipe that is
    // played.)
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_dark');
    for (final step in const [0, 1, 2]) {
      final x = [
        for (final v in const [0, 1])
          _strike(
            f,
            beat: 0.353,
            sec: 7 * 0.353,
            variation: v,
            step: step,
            held: true,
            cut: KickCut.double,
          ),
      ];
      expect(x[1], x[0], reason: '$step harder');
    }
  });

  test('the dark ones roar on until the low is there', () {
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_dark');
    for (var v = 0; v < f.variations; v++) {
      for (final hz in const [41.2, 46.25, 48.95, 55.0]) {
        final x = _strike(f, home: hz, beat: 0.375, sec: 0.375, variation: v);
        final top = _filter(_mid(x), 600, high: true);
        double at(double from, double to) =>
            _db(_power(top, (from * _sr).round(), (to * _sr).round()));
        final all = at(0, 0.019);
        for (var t = 0.001; t < 0.0165; t += 0.0005) {
          expect(at(t, t + 0.002) - all, greaterThan(-14), reason: '$v at $hz');
        }
      }
    }
  });

  test('the main kick is struck like a pot: a knock, then a ring that dies', () {
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_wall');
    for (var v = 0; v < f.variations; v++) {
      for (final (home, up) in const [
        (41.2, 0),
        (41.2, 5),
        (38.89, 0),
        (46.25, -2),
        (58.27, 0),
      ]) {
        final why = '$v at $home +$up';
        final x = _strike(f, home: home, up: up, beat: 0.4, variation: v);
        final by = math.pow(2, up / 12);
        final (hz, clear) = _ring(x, 0.022, 900.0 * by, 2100.0 * by);
        // One clear tone, that of the pot on every note of the bass, and it goes
        // along with the tune.
        final pot = [1460, 1480, 1270][v] * by;
        expect(
          12 * math.log(hz / pot) / math.ln2,
          closeTo(0, 0.7),
          reason: why,
        );
        expect(clear, greaterThan(0.3), reason: why);
        // It dies away into the rough metal.
        final later = [
          for (final t in [0.09, 0.115, 0.14]) _ring(x, t, hz - 40, hz + 40).$2,
        ];
        expect(
          later.reduce((a, b) => a + b) / 3,
          lessThan(0.75 * clear),
          reason: why,
        );
        // The knock is over before it.
        final low = _filter(_filter(_mid(x), 330, high: true), 640);
        double knock(int a, int b) =>
            _db(_power(low, a * _sr ~/ 1000, b * _sr ~/ 1000));
        expect(knock(1, 11) - knock(20, 40), greaterThan(6), reason: why);
      }
      // Before a close hit it is over sooner, or a row of them would be a tune.
      // (The tone of the pot itself: the metal has others close by.)
      final x = _strike(
        f,
        beat: 0.375,
        sec: 0.375 / 4,
        variation: v,
        cut: KickCut.quarter,
      );
      final whole = _strike(f, beat: 0.375, variation: v);
      final pot = [1460.0, 1480.0, 1270.0][v];
      double fades(Float32List x) {
        final sides = [
          for (final s in [0, 1])
            Float64List.fromList([for (var i = s; i < x.length; i += 2) x[i]]),
        ];
        double at(double t) => _db(
          _tone(sides[0], pot, t, 0.02).$1 + _tone(sides[1], pot, t, 0.02).$1,
        );
        return at(0.012) - at(0.036);
      }

      expect(fades(x), greaterThan(fades(whole) + 2), reason: '$v');
    }
  });

  test('the pot is there before a close hit too, and then the low', () {
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_wall');
    for (var v = 0; v < f.variations; v++) {
      for (final cut in const [KickCut.third, KickCut.quarter]) {
        var ring = 0.0;
        const homes = [36.71, 41.2, 46.25, 51.9, 58.27];
        for (final home in homes) {
          final x = _strike(
            f,
            home: home,
            beat: 0.353,
            sec: 0.353 * cut.beats,
            variation: v,
            cut: cut,
          );
          final pot = [1465.0, 1487.0, 1275.0][v];
          ring += _ring(x, 0.012, pot - 60, pot + 60).$2 / homes.length;
          final low = _filter(_mid(x), 150), top = _peak(low);
          final at = low.indexWhere((s) => s.abs() > 0.6 * top) * 1000 / _sr;
          expect(at, lessThan(40), reason: '$v ${cut.name} at $home');
        }
        expect(
          ring,
          greaterThan(cut == KickCut.third ? 0.25 : 0.22),
          reason: '$v ${cut.name}',
        );
      }
    }
  });

  test('it moves with the beat of the edit', () {
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_roll');
    double hole(double beat) {
      const hz = 46.25;
      final x = _strike(
        f,
        home: hz,
        beat: beat,
        sec: 6 * beat,
        held: true,
        cut: KickCut.double,
      );
      final at = [
        for (var b = 1; b < 5; b++)
          () {
            final l = _metal(x, hz, b * beat, (b + 1) * beat);
            return l.indexOf(l.reduce(math.min)) / hz / beat;
          }(),
      ];
      expect(_span(at), lessThan(0.15), reason: '$beat: another place');
      return at.reduce((a, b) => a + b) / at.length;
    }

    expect(hole(0.32), closeTo(hole(0.41), 0.1));
  });

  /// Every long one, struck as it is and as it was before.
  Iterable<(String, KickFlavor, double, Float32List, Float32List)> pairs(
    List<int> steps,
  ) sync* {
    for (final (f, v) in _all) {
      for (final (home, step) in [
        for (final s in steps) ...[(41.2, s), (53.8, s)],
      ]) {
        Float32List of(bool rough) => _strike(
          f,
          home: home,
          beat: 0.353,
          sec: 4 * 0.353,
          variation: v,
          step: step,
          held: true,
          cut: KickCut.double,
          rough: rough,
        );
        yield (
          '${f.id} $v at $home, $step harder',
          f,
          _hz(f, home),
          of(false),
          of(true),
        );
      }
    }
  }

  test('a long one hits as before, then hums on its low note', () {
    const hums = ['krach_wall', 'krach_bark', 'krach_roll'];
    for (final (why, f, hz, x, was) in pairs(const [0])) {
      // (The dark ones have hard metal: there is no roughness to take out. The
      // first high one is one clear tone.)
      if (f.id == 'krach_dark' || why.startsWith('krach_high 0')) {
        expect(x, was, reason: why);
        continue;
      }
      final hit = 2 * (0.05 * _sr).round();
      if (f.id != 'krach_wall' && f.id != 'krach_twin') {
        // (Its level goes by the hit alone now: not 0.2 dB of difference.)
        var a = 0.0, b = 0.0;
        for (var i = 0; i < hit; i++) {
          a += x[i] * was[i];
          b += was[i] * was[i];
        }
        final g = a / b;
        expect(_db(g * g).abs(), lessThan(0.2), reason: why);
        var off = 0.0;
        for (var i = 0; i < hit; i++) {
          off = math.max(off, (x[i] - g * was[i]).abs());
        }
        expect(off, lessThan(1e-4), reason: why);
      }
      expect(x.sublist(2 * hit), isNot(was.sublist(2 * hit)), reason: why);
      // All of its multiples come at one place of the wave: what is over 500 Hz
      // is louder there, and more so than it was. (In the others a few tones are
      // over all the rest.)
      if (!hums.contains(f.id)) continue;
      double pushes(Float32List x) {
        final top = _filter(_mid(x), 500, high: true);
        var sum = 0.0, count = 0;
        for (var t = 0.1; t + 1 / hz < 1.4; t += 1 / hz) {
          final l = _levels(top, 1000 / hz / 12, t, t + 1 / hz + 1e-3);
          final p = [for (final v in l) math.pow(10, v / 10)];
          sum += _db(
            p.reduce(math.max) / (p.reduce((a, b) => a + b) / p.length) + 0.0,
          );
          count++;
        }
        return sum / count;
      }

      expect(pushes(x), greaterThan(pushes(was) + 0.7), reason: why);
    }
  });

  test('no tone of a long one stands out much more than it did', () {
    // The loudest tone over 500 Hz against all of it, dB.
    double alone(Float64List m, double from) {
      const n = 4096;
      final a = (from * _sr).round();
      final re = Float64List(n), im = Float64List(n);
      for (var i = 0; i < n; i++) {
        re[i] = m[a + i] * (0.5 - 0.5 * math.cos(2 * math.pi * i / n));
      }
      FastFft(n).run(re, im);
      double at(int j) => re[j] * re[j] + im[j] * im[j];
      var all = 0.0, most = 0.0;
      for (var j = 1; j < n ~/ 2 - 1; j++) {
        all += at(j);
        if (j * _sr / n > 500) {
          most = math.max(most, at(j - 1) + at(j) + at(j + 1));
        }
      }
      return _db(most / all);
    }

    for (final (why, _, _, x, was) in pairs(const [0, 2])) {
      double worst(Float32List x) {
        final m = _mid(x);
        return [
          for (var t = 0.08; t < 1.3; t += 0.03) alone(m, t),
        ].reduce(math.max);
      }

      // (Where none did at all there is room.)
      final now = worst(x), more = now - worst(was);
      if (now > -10.5) expect(more, lessThan(3.5), reason: why);
      if (!why.startsWith('krach_high 0')) {
        expect(now, lessThan(-4), reason: why);
      }
    }
  });

  test('a long one that sings is one kick: its low stays on the note', () {
    double mean(List<double> l) => l.reduce((a, b) => a + b) / l.length;
    for (final (f, v) in _all) {
      if (!f.singsItself) continue;
      Float64List of(int sings) => _mid(
        f.strike(
          BeatStrike(
            homeHz: 43.65,
            beat: 0.353,
            sec: 4 * 0.353,
            sr: _sr,
            sings: sings,
            variation: v,
            held: true,
            cut: KickCut.double,
          ),
        ),
      );
      final plain = of(0), sung = of(7), hz = _hz(f, 43.65);
      final why = '${f.id} $v';
      final a = _lowOf(plain, hz, 0.1, 1.3), b = _lowOf(sung, hz, 0.1, 1.3);
      expect(_span(b), lessThan(math.max(2.5, _span(a) + 1)), reason: why);
      expect(mean(a) - mean(b), closeTo(0, 1.5), reason: why);
      expect(sung, isNot(plain), reason: why);
    }
  });

  test('the low note of a break is on its note at once, and dies away', () {
    const hz = 43.65;
    final m = _mid(
      krachSub.strike(
        const BeatStrike(
          homeHz: hz,
          beat: 0.353,
          sec: 8 * 0.353,
          sr: _sr,
          held: true,
          cut: KickCut.double,
        ),
      ),
    );
    final note = _hz(krachSub, hz);
    // (Against the same an octave higher, where it once began.)
    expect(
      _db(_tone(m, note, 0.08, 0.2).$1) -
          _db(_tone(m, 1.6 * note, 0.08, 0.2).$1),
      greaterThan(12),
    );
    final l = _lowOf(m, note, 0.1, 2.5);
    expect(l.first - l.last, greaterThan(12));
    expect(l.first - l[l.length ~/ 5], lessThan(4));
  });

  test('all of them are equally loud, at one peak', () {
    final one = <double>[], long = <double>[];
    for (final (f, v) in _all) {
      const beat = 0.353;
      final x = _strike(f, home: 46.25, beat: beat, variation: v);
      final y = _strike(
        f,
        home: 46.25,
        beat: beat,
        sec: 7 * beat,
        variation: v,
        held: true,
        cut: KickCut.double,
      );
      for (final z in [x, y]) {
        final top = z.fold(0.0, (m, v) => math.max(m, v.abs()));
        expect(top, inInclusiveRange(0.8, _most(f, v)), reason: '${f.id} $v');
      }
      one.add(_loud(x) + f.gainDb);
      long.add(_loud(y, beat) + f.gainDb);
    }
    // (The rolling ones are half a dB louder for the mix. The low of the second
    // triplet kick is late, and two of the high ones are not cut off flat.)
    expect(_span(one), lessThan(2.6));
    expect(_span(long), lessThan(2.7));
  });

  test('the bright high metal is loud, but not cut off flat', () {
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_high');
    for (final v in const [1, 2]) {
      for (final home in const [41.2, 46.25, 58.27]) {
        // (A harder one, as in a later drop, keeps to all of it as well.)
        for (final (held, step) in const [
          (false, 0),
          (true, 0),
          (true, 1),
          (true, 2),
        ]) {
          const beat = 0.353;
          final why = '$v at $home, held: $held, $step harder';
          final x = _strike(
            f,
            home: home,
            beat: beat,
            sec: held ? 5 * beat : beat,
            variation: v,
            step: step,
            held: held,
            cut: held ? KickCut.double : KickCut.whole,
          );
          final m = _mid(x), wave = (_sr / _hz(f, home)).round();
          // From where the low is there to the end, wave by wave.
          for (var a = 2 * wave; a + 2 * wave < m.length; a += wave) {
            final one = Float64List.sublistView(m, a, a + wave);
            final top = _peak(one);
            // How far its peak stands out: more than of a square wave, and
            // still as dense as a kick of this style is.
            final out = _db(top * top) - _db(_power(one));
            expect(out, inInclusiveRange(held ? 2.2 : 1.8, 4.5), reason: why);
            // It never stands still at one height.
            var low = one[0], high = one[0], run = 0, longest = 0;
            for (final y in one) {
              low = math.min(low, y);
              high = math.max(high, y);
              if (high - low > 0.01 * top) {
                low = high = y;
                run = 0;
              }
              longest = math.max(longest, ++run);
            }
            expect(longest * 1000 / _sr, lessThan(1), reason: why);
          }
          if (!held) continue;
          // Its low is one steady note, also where the hit goes over into the
          // second beat.
          final hz = _hz(f, home);
          final low = [
            for (var t = 0.15; t + 2 / hz < 4.9 * beat; t += 0.01)
              _db(_tone(m, hz, t, 2 / hz).$1),
          ];
          expect(_span(low), lessThan(1.6), reason: why);
        }
      }
    }
  });

  test('the second triplet kick is driven, not cut off flat', () {
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_triplet');
    const beat = 0.353;
    for (final home in const [36.71, 41.2, 46.25, 58.27, 69.3]) {
      final hz = _hz(f, home), wave = _sr / hz;
      Float32List long(int v) => _strike(
        f,
        home: home,
        beat: beat,
        sec: 4 * beat,
        variation: v,
        held: true,
        cut: KickCut.double,
      );
      final x = long(1), m = _mid(x);
      // How far the peak of a wave stands over its level, dB, and how much of
      // the time it is at that peak.
      (double, double) shape(double from, double to) {
        var over = 0.0, flat = 0, n = 0, waves = 0;
        for (var a = from * _sr; a + wave < to * _sr; a += wave) {
          final i = a.round(), j = (a + wave).round();
          final w = Float64List.sublistView(m, i, j), top = _peak(w);
          over += _db(top * top) - _db(_power(w));
          flat += w.where((v) => v.abs() > 0.944 * top).length;
          n += w.length;
          waves++;
        }
        return (over / waves, flat / n);
      }

      final why = 'at $home';
      // The punch, the low coming in, and the hold.
      for (final (from, to, least, most) in const [
        (0.0, 0.12, 2.5, 4.2),
        (0.12, 0.35, 2.0, 3.6),
        (0.4, 1.4, 1.6, 3.4),
      ]) {
        final (over, flat) = shape(from, to);
        expect(over, inInclusiveRange(least, most), reason: '$why, $from s');
        expect(flat, lessThan(0.25), reason: '$why, $from s: flat');
      }
      // A round low: little of its third multiple, less of its fifth.
      final low = _tone(m, hz, beat, 2 * beat).$1;
      double over(int k) => _db(_tone(m, k * hz, beat, 2 * beat).$1) - _db(low);
      expect(over(3), lessThan(-15), reason: why);
      expect(over(5), lessThan(-26), reason: why);
      // And none of its loudness is gone.
      expect((_loud(x) - _loud(long(0))).abs(), lessThan(1), reason: why);
    }
  });

  test('the two tones of the second triplet kick take turns', () {
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_triplet');
    for (final home in const [41.2, 46.25, 51.9]) {
      final m = _mid(_strike(f, home: home, variation: 1));
      final hit = Float64List.sublistView(m, 0, (0.12 * _sr).round());
      expect(
        _together(_around(hit, 790), _around(hit, 1360)),
        lessThan(-0.5),
        reason: 'at $home',
      );
    }
  });

  test('the figure of a long high one goes in steps, in tune', () {
    // Per kick, from (beats) to, which multiple of the note is the loudest one of
    // the figure there: 6 and 12 are the fifth, 9 the ninth, 8 and 16 the note.
    const plays = [
      [
        [(-0.1, 0.15, 8), (0.32, 0.46, 6), (0.84, 0.88, 8)],
        [(-0.1, 0.15, 8), (0.32, 0.46, 12), (0.84, 0.88, 8)],
      ],
      [
        [(-0.05, 0.1, 6), (0.29, 0.31, 9), (0.48, 0.54, 8), (0.88, 0.9, 6)],
        [(-0.05, 0.1, 6), (0.29, 0.31, 9), (0.48, 0.54, 16), (0.88, 0.9, 6)],
      ],
    ];
    final f = krachFlavors.firstWhere((f) => f.id == 'krach_high');
    for (final v in const [1, 2]) {
      for (final (home, beat) in const [
        (38.9, 0.414),
        (43.65, 0.333),
        (51.9, 0.353),
        (69.3, 0.316),
      ]) {
        final x = _strike(
          f,
          home: home,
          beat: beat,
          sec: 8 * beat,
          variation: v,
          held: true,
          cut: KickCut.double,
        );
        final m = _mid(x), hz = _hz(f, home), len = 2 / hz;
        for (var b = 1; b < 7; b++) {
          for (final (from, to, k) in plays[v - 1][b % 2]) {
            for (final at in [from, to]) {
              final why = '$v at $home, beat ${b + at}';
              double of(num k) =>
                  _db(_tone(m, k * hz, (b + at) * beat - len / 2, len).$1);
              // It stands over the others.
              for (final other in const [6, 8, 9, 12, 16]) {
                if (const [0.5, 1.0, 2.0].contains(other / k)) continue;
                if (v == 1 && k == 8 && other == 9) continue;
                // (There the metal of the kick is.)
                if (other * hz > 700) continue;
                expect(
                  of(k),
                  greaterThan(of(other) + 3),
                  reason: '$why: $other',
                );
              }
              // Its body lies still under that.
              expect(of(2) - of(1), greaterThan(-26), reason: why);
              // Its lower middle is never gone.
              expect(of(k) - of(1), greaterThan(-26), reason: why);
            }
          }
        }
        // And nothing sounds on the way from one of them to the next.
        double all(double k) => _db(_tone(m, k * hz, beat, 6 * beat).$1);
        for (final k in const [6.0, 8.0, 9.0]) {
          for (final off in const [-0.5, 0.5]) {
            expect(
              all(k),
              greaterThan(all(k + off) + 8),
              reason: '$v at $home',
            );
          }
        }
      }
    }
  });

  test('the kicks into a drop fall onto the note, and only their low does', () {
    final f = krachFalls;
    for (var v = 0; v < f.variations; v++) {
      for (final (cut, hz) in const [
        (KickCut.whole, 43.65),
        (KickCut.whole, 61.7),
        (KickCut.quarter, 49.0),
      ]) {
        final why = '$v ${cut.name} at $hz';
        final sec = 0.36 * cut.beats;
        final x = _strike(
          f,
          home: hz,
          beat: 0.36,
          sec: sec,
          variation: v,
          cut: cut,
        );
        _whole(x, sec, why, _most(f, v));
        final low = _filter(_mid(x), 250);
        // Turns of the low in the first part of it, and at its end.
        double turns(double from, double to) {
          var n = 0;
          for (var i = (from * _sr).round(); i < to * _sr; i++) {
            if (low[i] >= 0 && low[i - 1] < 0) n++;
          }
          return n / (to - from);
        }

        if (cut != KickCut.whole) continue;
        expect(turns(0.005, 0.045), greaterThan(1.6 * hz), reason: why);
        if (v == 0) {
          // The one far in front of a drop takes its time.
          final up = [
            for (var i = (0.08 * _sr).round(); i < 0.2 * _sr; i++)
              if (low[i] >= 0 && low[i - 1] < 0) i,
          ];
          expect(
            _sr / (up[1] - up[0]),
            inInclusiveRange(1.5 * hz, 2.1 * hz),
            reason: why,
          );
        }
        // What is over it while it falls is noise: nothing in there comes back
        // after a while, as a tone or the overtones of one would.
        final top = _filter(_mid(x), 500, high: true);
        final a = (0.008 * _sr).round(), b = (0.07 * _sr).round();
        final all = _power(top, a, b);
        for (var lag = _sr ~/ 420; lag <= _sr ~/ 60; lag++) {
          var same = 0.0;
          for (var i = a; i < b; i++) {
            same += top[i] * top[i + lag];
          }
          expect(same / (b - a) / all, lessThan(0.6), reason: '$why, $lag');
        }
        if (v > 0) {
          expect(_cents(_mid(x), hz, 0.2, 0.35).abs(), lessThan(30));
        }
      }
    }
  });

  test('made in good time, however long', () {
    final f = krachFlavors.first;
    _strike(f);
    final t = Stopwatch()..start();
    for (final (f, v) in _all) {
      _strike(f, home: 47.1, variation: v);
    }
    expect(t.elapsedMilliseconds / _all.length, lessThan(500));
    t.reset();
    final x = _strike(f, home: 47.1, sec: 14 * 0.36, beat: 0.36, held: true);
    expect(t.elapsedMilliseconds, lessThan(5000));
    expect(x.length, 2 * (14 * 0.36 * _sr).round());
  });

  test('the same kick at another rate of the file', () {
    for (final (f, v) in _all) {
      List<double> low(int sr) {
        final x = f.strike(
          BeatStrike(
            homeHz: 46.25,
            beat: 0.36,
            sec: 1.08,
            sr: sr,
            variation: v,
            held: true,
            cut: KickCut.double,
          ),
        );
        expect(x.length, 2 * (1.08 * sr).round());
        return [
          for (var t = 0.01; t < 1.07; t += 0.0031)
            x.skip(2 * (t * sr).round() - 24).take(48).reduce((a, b) => a + b) /
                48,
        ];
      }

      final a = low(44100), b = low(48000);
      var ab = 0.0, aa = 0.0, bb = 0.0;
      for (var i = 0; i < a.length; i++) {
        ab += a[i] * b[i];
        aa += a[i] * a[i];
        bb += b[i] * b[i];
      }
      expect(ab / math.sqrt(aa * bb), greaterThan(0.98), reason: '${f.id} $v');
    }
  });

  test('the metal stays on the multiples of the note', () {
    for (final (f, v) in _all) {
      final home = v.isEven ? 43.65 : 52.0, why = '${f.id} $v at $home';
      final x = _strike(
        f,
        home: home,
        sec: 2.6,
        variation: v,
        held: true,
        cut: KickCut.double,
      );
      final hz = _hz(f, home);
      final l = Float64List.fromList([
        for (var i = 1; i < x.length; i += 2) x[i],
      ]);
      var on = 0.0, between = 0.0;
      for (var k = 9; k * hz < 5000; k++) {
        on += _tone(l, k * hz, 0.5, 0.75).$1;
        between += _tone(l, (k + 0.5) * hz, 0.5, 0.75).$1;
      }
      expect(_db(on) - _db(between), greaterThan(12), reason: why);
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
        _whole(x, 1.125, why, _most(f, v));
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
        _whole(x, sec, why, _most(f, v));
        final m = _mid(x);
        expect(_peak(_filter(m, 150)), greaterThan(0.6), reason: why);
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

  test(
    'the first triplet kick may roar a little longer before a close hit',
    () {
      final f = krachFlavors.firstWhere((f) => f.id == 'krach_triplet');
      // Until 70 % of the low is there, ms, in a third of a beat.
      double comes(int v) {
        const homes = [38.89, 43.65, 49.0, 55.0], beat = 60 / 170;
        var sum = 0.0;
        for (final home in homes) {
          final low = _filter(
            _mid(
              _strike(
                f,
                home: home,
                beat: beat,
                sec: beat / 3,
                variation: v,
                cut: KickCut.third,
              ),
            ),
            150,
          );
          final top = _peak(low);
          sum += low.indexWhere((x) => x.abs() > 0.7 * top) * 1000 / _sr;
        }
        return sum / homes.length;
      }

      expect(comes(0), inInclusiveRange(37, 45));
      expect(comes(2), lessThan(comes(0) - 3));
    },
  );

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
      _whole(
        _strike(f, variation: v, step: 2),
        0.375,
        '${f.id} $v harder',
        _most(f, v),
      );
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
        // Two bars that come round, the second with a change every other time.
        expect(g.bars, hasLength(4), reason: g.id);
        expect(g.bars[2], same(g.bars[0]), reason: g.id);
        expect(g.smallFills.length, greaterThanOrEqualTo(2));
        expect(g.bigFills.length, greaterThanOrEqualTo(3));
        for (final b in [...g.bars, ?g.opens, ...g.smallFills, ...g.bigFills]) {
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

  test('"All of them" has all of them in three drops', () {
    final all = krachPlans.firstWhere((p) => p.id == 'krach_all');
    expect({
      for (final d in all.drops)
        for (final b in d.take(3)) b.flavor,
    }, hasLength(krachFlavors.length));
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
