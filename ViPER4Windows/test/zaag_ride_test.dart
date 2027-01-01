// The slow ride of the volume over a finished edit (see VolumeRide).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_ride.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

const _sr = 8000, _beat = 0.3;

/// The power of an edit whose level is [db] at a time, s.
Float32List _power(double seconds, double Function(double t) db) =>
    Float32List.fromList([
      for (var i = 0; i < seconds * _sr; i++)
        math.pow(10, db(i / _sr) / 10).toDouble(),
    ]);

/// An intro of 10 s, a drop, a break, a drop, a break, a drop and an ending,
/// 20 s each. The second drop has a dip in it, and the breaks are far apart.
double _edit(double t) => switch (t) {
  < 10 => -30,
  < 30 => -12,
  < 50 => -23,
  < 70 => t > 58 && t < 62 ? -15 : -12,
  < 90 => -17,
  < 110 => -12,
  _ => -25,
};
const _drops = [(10.0, 30.0), (50.0, 70.0), (90.0, 110.0)];

VolumeRide _ride({
  double Function(double t) level = _edit,
  List<(double, double)> gaps = const [],
}) => VolumeRide.of(
  _power(130, level),
  _sr,
  drops: _drops,
  gaps: gaps,
  beat: _beat,
);

double _at(VolumeRide r, double t) => r.db[(t / VolumeRide.step).round()];

void main() {
  test('a level drop is left alone, a dip in one is filled a little', () {
    final r = _ride();
    for (final t in [12.0, 20.0, 29.0, 52.0, 95.0, 108.0]) {
      expect(_at(r, t), closeTo(0, 0.1), reason: '$t s');
    }
    expect(_at(r, 60), inInclusiveRange(1.5, 2.5));
  });

  test('breaks come closer to each other, and stay under the drops', () {
    final r = _ride();
    final quiet = -23 + _at(r, 42), loud = -17 + _at(r, 82);
    expect((loud - quiet).abs(), lessThan(3));
    expect(math.max(quiet, loud), lessThan(-15));
  });

  test('the intro and the end of the edit keep their level', () {
    final r = _ride();
    expect(_at(r, 5), 0);
    expect(_at(r, 125), 0);
  });

  test('it moves slowly, but for where a drop comes in', () {
    final r = _ride();
    for (var j = 1; j < r.db.length; j++) {
      final t = j * VolumeRide.step;
      if (_drops.any(
        (d) => (t - d.$1).abs() < 0.06 || (t - d.$2).abs() < 0.06,
      )) {
        continue;
      }
      expect((r.db[j] - r.db[j - 1]).abs(), lessThan(0.25), reason: '$t s');
    }
  });

  test('a stop on purpose is not filled', () {
    double stops(double t) => t > 100 && t < 100.6 ? -60 : _edit(t);
    final r = _ride(level: stops, gaps: const [(100, 100.6)]);
    expect(_at(r, 100.3), closeTo(0, 0.1));
    expect(_at(r, 99.5), closeTo(0, 0.1));
  });

  test('silence, a very short edit and one without kicks are left alone', () {
    for (final r in [
      VolumeRide.of(Float32List(0), _sr, drops: _drops, gaps: [], beat: _beat),
      VolumeRide.of(_power(5, _edit), _sr, drops: [], gaps: [], beat: _beat),
      _ride(level: (_) => -200),
    ]) {
      expect(r.db.every((v) => v.isFinite && v.abs() < 7), isTrue);
    }
  });

  test('what the user turned down stays down, and moves nothing else', () {
    double down(double t) => t >= 50 && t < 70 ? _edit(t) - 8 : _edit(t);
    final r = VolumeRide.of(
      _power(130, down),
      _sr,
      drops: _drops,
      gaps: const [],
      beat: _beat,
      own: const [(50, 70)],
    );
    expect(_at(r, 53), closeTo(0, 0.1));
    expect(_at(r, 20), closeTo(0, 0.1));
    expect(_at(r, 100), closeTo(0, 0.1));
  });

  test('it turns both sides the same', () {
    final x = Float32List(2 * 400)..fillRange(0, 800, 0.1);
    VolumeRide(Float64List.fromList([6, 6, 6])).on(x, _sr);
    for (final v in x) {
      expect(v, closeTo(0.1995, 0.001));
    }
  });

  test('edits from before it are made again without it', () {
    final old = ZaagOptions().toJson()..remove('smoothVolume');
    expect(ZaagOptions.fromJson(old).smoothVolume, isFalse);
    expect(ZaagOptions.fromJson(withV36(old)).smoothVolume, isTrue);
    final off = ZaagOptions().toJson()..['smoothVolume'] = false;
    expect(ZaagOptions.fromJson(withV36(off)).smoothVolume, isFalse);
  });
}
