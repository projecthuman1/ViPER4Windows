// A song's own kicks under the edit's (zaag_own_kick.dart).

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_own_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

const _sr = 44100;
const _beat = 0.4;

/// A held chord with some noise for [sec] seconds; [kicks]: a kick drum
/// on every beat from [from] to [to] seconds (a 55 Hz thump and an 80 ms
/// burst at 700 Hz, as a distorted kick has).
Float32List _song(
  double sec, {
  bool kicks = true,
  double from = 0,
  double? to,
}) {
  final n = (sec * _sr).round();
  final x = Float32List(2 * n);
  final rng = math.Random(4);
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    var v = 0.0;
    for (final f in [220.0, 330.0, 440.0, 660.0, 1320.0, 2640.0]) {
      v += 0.03 * math.sin(2 * math.pi * f * t);
    }
    v += 0.01 * (rng.nextDouble() * 2 - 1);
    if (kicks && t >= from && t < (to ?? sec)) {
      final d = (t - from) % _beat;
      v += 0.4 * math.sin(2 * math.pi * 55 * d) * math.exp(-d / 0.12);
      v += 0.2 * math.sin(2 * math.pi * 700 * d) * math.exp(-d / 0.03);
    }
    x[2 * i] = x[2 * i + 1] = v;
  }
  return x;
}

/// The level (dB) of [x] at [hz] over [len] seconds from [t].
double _at(Float32List x, double hz, double t, double len) {
  var re = 0.0, im = 0.0;
  final a = (t * _sr).round(), m = (len * _sr).round();
  for (var i = 0; i < m; i++) {
    final g = 0.5 - 0.5 * math.cos(2 * math.pi * i / m);
    re += x[2 * (a + i)] * g * math.cos(2 * math.pi * hz * i / _sr);
    im += x[2 * (a + i)] * g * math.sin(2 * math.pi * hz * i / _sr);
  }
  return 20 * math.log(math.sqrt(re * re + im * im) / m + 1e-12) / math.ln10;
}

void main() {
  test("the song's kick gives way; its chord and the rest stay", () {
    final x = _song(12);
    final y = Float32List.fromList(x);
    final r = tameOwnKicks(y, _sr, const [Section(4, 10)], _beat);
    expect(r.hits, inInclusiveRange(13, 16));
    expect(r.cutDb, greaterThan(3));
    // The burst on a hit, inside the section: well down.
    for (final hit in [12, 15, 20]) {
      final t = hit * _beat;
      expect(
        _at(x, 700, t, 0.05) - _at(y, 700, t, 0.05),
        greaterThan(4),
        reason: 'hit at $t s',
      );
      // The chord between the hits: as it was, within a dB or two.
      expect(
        (_at(x, 1320, t + 0.24, 0.12) - _at(y, 1320, t + 0.24, 0.12)).abs(),
        lessThan(2),
        reason: 'chord after $t s',
      );
    }
    // Outside the section nothing changed at all.
    for (var i = 0; i < 2 * (3.8 * _sr).round(); i++) {
      expect(y[i], x[i]);
    }
    for (var i = 2 * (10.2 * _sr).round(); i < x.length; i++) {
      expect(y[i], x[i]);
    }
    // Under 150 Hz it is left to the high-pass.
    expect((_at(x, 55, 6.0, 0.1) - _at(y, 55, 6.0, 0.1)).abs(), lessThan(1));
  });

  test('a song without kicks is not touched', () {
    final x = _song(10, kicks: false);
    final y = Float32List.fromList(x);
    final r = tameOwnKicks(y, _sr, const [Section(2, 9)], _beat);
    expect(r.hits, 0);
    expect(y, x);
  });

  test('kicks elsewhere in the song only: the section stays as it is', () {
    // Kicks from 6 s on; the edit's kicks play from 1 to 5.
    final x = _song(12, from: 6);
    final y = Float32List.fromList(x);
    final r = tameOwnKicks(y, _sr, const [Section(1, 5)], _beat);
    expect(r.hits, 0);
    expect(y, x);
  });

  test('nothing to do: no sections, a short song', () {
    final x = _song(1);
    expect(tameOwnKicks(x, _sr, const [], _beat).hits, 0);
    expect(tameOwnKicks(x, _sr, const [Section(0, 0.05)], _beat).hits, 0);
    expect(
      tameOwnKicks(Float32List(0), _sr, const [Section(0, 1)], _beat).hits,
      0,
    );
  });
}
