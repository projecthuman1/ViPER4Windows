// What makes a kick sound like a real one: a solid bass under it, a hit
// that stands over its tail and the song, and loud kicks whose peaks are
// rounded off instead of pulling the whole mix down.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

const _sr = 44100;

Float32List _sound(double sec, double Function(double t) v) {
  final n = (sec * _sr).round();
  final out = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    out[2 * i] = out[2 * i + 1] = v(i / _sr);
  }
  return out;
}

double _sine(double hz, double t) => math.sin(2 * math.pi * hz * t);

/// Level (dB) of [x] at [hz] from [from] to [to] seconds.
double _at(Float32List x, double hz, double from, double to) {
  var re = 0.0, im = 0.0;
  final a = (from * _sr).round(), b = (to * _sr).round();
  for (var i = a; i < b; i++) {
    re += x[2 * i] * math.cos(2 * math.pi * hz * i / _sr);
    im += x[2 * i] * math.sin(2 * math.pi * hz * i / _sr);
  }
  return 20 *
      math.log(2 * math.sqrt(re * re + im * im) / (b - a) + 1e-9) /
      math.ln10;
}

void main() {
  test('a thin kick gets its own bass turned up, the rest stays', () {
    final thin = _sound(0.6, (t) => 0.06 * _sine(50, t) + 0.3 * _sine(400, t));
    final x = solidBass(thin, _sr, 50);
    expect(_at(x, 50, 0.1, 0.5) - _at(thin, 50, 0.1, 0.5), greaterThan(9));
    expect(
      _at(x, 50, 0.1, 0.5) - _at(thin, 50, 0.1, 0.5),
      lessThanOrEqualTo(kKickBassMaxDb + 0.1),
    );
    expect(_at(x, 400, 0.1, 0.5), closeTo(_at(thin, 400, 0.1, 0.5), 0.3));
  });

  test('a kick that has its bass comes back as it is', () {
    final full = _sound(0.6, (t) => 0.6 * _sine(50, t) + 0.1 * _sine(400, t));
    expect(solidBass(full, _sr, 50), same(full));
  });

  test('every hit stands over its tail, and the tail is left alone', () {
    const hits = [0.2, 0.6, 1.0, 1.4];
    final flat = _sound(
      1.8,
      (t) => t < 0.2 ? 0 : 0.5 * _sine(50, t) + 0.1 * _sine(2000, t),
    );
    final x = Float32List.fromList(flat);
    final lift = punchHits(x, _sr, hits);
    expect(lift, closeTo(kPunchOver, 1));
    for (final t in hits) {
      final hit = _at(x, 2000, t + 0.002, t + 0.03);
      expect(hit - _at(x, 2000, t + 0.1, t + 0.3), greaterThan(6));
      expect(
        _at(x, 2000, t + 0.1, t + 0.3),
        closeTo(_at(flat, 2000, t + 0.1, t + 0.3), 0.1),
      );
      expect(
        _at(x, 50, t + 0.1, t + 0.3),
        closeTo(_at(flat, 50, t + 0.1, t + 0.3), 0.1),
      );
    }
  });

  test('a kick with a hit of its own is left as it is, but not under a loud '
      'song', () {
    double v(double t) {
      final s = (t - 0.2) % 0.4;
      return t < 0.2 ? 0 : (s < 0.045 ? 0.3 : 0.05) * _sine(2000, t);
    }

    final own = _sound(1.8, v);
    const hits = [0.2, 0.6, 1.0, 1.4];
    expect(punchHits(Float32List.fromList(own), _sr, hits), lessThan(0.5));
    final song = _sound(1.8, (t) => 0.3 * _sine(3000, t));
    expect(
      punchHits(Float32List.fromList(own), _sr, hits, song: song),
      greaterThan(4),
    );
  });

  test('peaks are rounded off in the kick parts only', () {
    final x = _sound(1, (t) => 1.5 * _sine(50, t));
    final before = Float32List.fromList(x);
    clipPeaks(x, 1, 0.8, [(0, _sr ~/ 2)]);
    var top = 0.0;
    for (var i = 0; i < _sr; i++) {
      top = math.max(top, x[i].abs());
      if (before[i].abs() < 0.6) expect(x[i], before[i]);
    }
    expect(top, lessThan(0.8 * 1.13));
    for (var i = _sr; i < 2 * _sr; i++) {
      expect(x[i], before[i]);
    }
  });

  test('a hard kick measures harder than a dull one', () {
    double kick(double click, double t) =>
        0.6 * _sine(50, t) + (t < 0.03 ? click * _sine(2500, t) : 0);
    final hard = _sound(0.5, (t) => kick(0.5, t));
    final dull = _sound(0.5, (t) => kick(0.03, t));
    expect(
      kickHardnessDb(hard, _sr),
      greaterThan(kickHardnessDb(dull, _sr) + 10),
    );
    expect(kickBassAtHit(dull, _sr), greaterThan(-1));
    expect(
      kickBassAtHit(_sound(0.5, (t) => 0.3 * _sine(1000, t)), _sr),
      lessThan(-20),
    );
  });
}
