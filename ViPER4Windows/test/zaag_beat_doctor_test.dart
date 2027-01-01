// The second look at the beat: a slip to the off-beat is put right, a song that
// really goes over there is left alone, and so is one that was right; a beat
// that is not there stays unsure.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_doctor.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

const _sr = 22050, _beat = 60 / 126;

/// [sec] of a song: a kick at each of [kicks], and a hat as loud as [hat] says
/// at each of [hats].
Float32List _song(
  double sec,
  List<double> kicks,
  List<double> hats,
  double Function(double t) hat,
) {
  final x = Float32List((sec * _sr).round());
  final r = math.Random(5);
  void put(double t, double len, double Function(double u) f) {
    final a = (t * _sr).round();
    for (var i = 0; i < len * _sr && a + i < x.length; i++) {
      if (a + i >= 0) x[a + i] += f(i / _sr);
    }
  }

  for (final t in kicks) {
    put(t, .2, (u) {
      final low = math.sin(
        2 * math.pi * (55 * u + 2.5 * (1 - math.exp(-40 * u))),
      );
      return .6 * low * math.exp(-14 * u) +
          .1 * (r.nextDouble() - .5) * math.exp(-300 * u);
    });
  }
  for (final t in hats) {
    final g = hat(t);
    put(t, .08, (u) => g * (r.nextDouble() - .5) * math.exp(-50 * u));
  }
  return x;
}

List<double> _every(double from, double by, double to) => [
  for (var t = from; t < to; t += by) t,
];

/// How much of [beats] is on one of [at], of those between [from] and [to].
double _on(List<double> beats, List<double> at, double from, double to) {
  final w = beats.where((t) => t >= from && t < to).toList();
  return w.where((t) => at.any((k) => (k - t).abs() < .025)).length / w.length;
}

void main() {
  const sec = 120.0;
  final kicks = _every(.1, _beat, sec);
  final between = _every(.1 + _beat / 2, _beat, sec);
  final ears = earsOf(
    _song(sec, kicks, between, (t) => t > 40 && t < 80 ? 1.2 : .2),
    _sr,
  );

  test('slipped to the louder off-beat: back on the kick', () {
    // (As following by ear has it: over there for 40 seconds.)
    final slipped = [
      for (final t in kicks) t > 40 && t < 80 ? t + _beat / 2 : t,
    ];
    final a = secondLook(slipped, kicks, _beat, ears, sec);
    expect(a.fix, BeatFix.slip);
    expect(_on(a.beats, kicks, 0, sec), greaterThan(.97));
    expect(sureOf(a.beats, _beat, ears), greaterThan(.9));
  });

  test('right from the start: not touched, and sure', () {
    final a = secondLook(kicks, kicks, _beat, ears, sec);
    expect(a.fix, BeatFix.none);
    expect(identical(a.beats, kicks), isTrue);
    expect(sureOf(kicks, _beat, ears), greaterThan(.9));
  });

  test('a song that goes over to the other half stays there', () {
    final real = [
      ..._every(.1, _beat, 60),
      ..._every(60.1 + _beat / 2, _beat, sec),
    ];
    final e = earsOf(_song(sec, real, const [], (_) => 0), _sr);
    final a = secondLook(real, kicks, _beat, e, sec);
    expect(_on(a.beats, real, 0, 56), greaterThan(.97));
    expect(_on(a.beats, real, 64, sec), greaterThan(.97));
  });

  test('parts a little beside each other: each on its own hits', () {
    final real = [..._every(.1, _beat, 60), ..._every(60.1 + .09, _beat, sec)];
    final e = earsOf(_song(sec, real, const [], (_) => 0), _sr);
    final a = secondLook(kicks, kicks, _beat, e, sec);
    expect(a.fix, BeatFix.parts);
    expect(_on(a.beats, real, 0, 58), greaterThan(.97));
    expect(_on(a.beats, real, 62, sec), greaterThan(.97));
  });

  test('beats that are wrong stay unsure', () {
    for (final (by, off) in const [(1.0, .5), (1.0, .25), (.97, .0)]) {
      final w = _every(.1 + off * _beat, by * _beat, sec);
      expect(
        sureOf(w, by * _beat, ears),
        lessThan(kBeatSure),
        reason: '$by $off',
      );
    }
    final r = math.Random(3);
    final any = [for (var i = 0; i < 260; i++) r.nextDouble() * sec]..sort();
    final a = analyze(_song(sec, any, const [], (_) => 0), _sr, look: true);
    expect(a.beatLock, lessThan(kBeatSure));
    expect(a.beatFix, BeatFix.none);
  });

  test('hits at random, at any speed asked for: an answer, and unsure', () {
    final r = math.Random(2);
    final any = [for (var i = 0; i < 130; i++) r.nextDouble() * 60];
    final x = _song(60, any, const [], (_) => 0);
    for (final hint in const [75.0, 84.5, 95.0, 150.0, 190.0]) {
      final a = analyze(x, _sr, bpmHint: hint);
      expect(a.bpm, inInclusiveRange(hint * .8, hint * 1.2));
    }
    expect(analyze(x, _sr, look: true).beatLock, lessThan(kBeatSure));
  });

  test('a player who speeds up is followed, not put on a grid', () {
    final t = <double>[.1];
    while (t.last < sec) {
      t.add(t.last + _beat * (1 - .05 * t.last / sec));
    }
    final x = _song(sec, t, const [], (_) => 0);
    final a = analyze(x, _sr), b = analyze(x, _sr, look: true);
    expect(b.beats, a.beats);
    expect(_on(b.beats, t, 2, sec - 2), greaterThan(.9));
  });

  test('kept with the analysis, and off where a saved edit has none of it', () {
    final x = _song(sec, kicks, between, (t) => t > 40 && t < 80 ? 1.2 : .2);
    final a = analyze(x, _sr, look: true);
    expect(a.beatLock, greaterThanOrEqualTo(kBeatSure));
    expect(_on(a.beats, kicks, 2, sec - 2), greaterThan(.97));
    expect(Analysis.fromJson(a.toJson()).beatFix, a.beatFix);
    expect(a.scaled(1.2).beatFix, a.beatFix);
    expect(withV36(const {})['beatCare'], isTrue);
    expect(withV36(const {'closer': false})['beatCare'], isFalse);
    expect(ZaagOptions.fromJson(const {}).beatCare, isFalse);
  });
}
