import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_kick_french.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

// The kicks Frenchcore has of its own, and the way back to the one before.

const _sr = 44100;

Float32List _strike(
  KickFlavor f,
  int tone, {
  double hz = 43.65,
  double sec = 0.3,
  bool held = false,
  KickCut cut = KickCut.whole,
}) => f.strike(
  BeatStrike(
    homeHz: hz,
    interval: 0,
    beat: 0.3,
    sec: sec,
    sr: _sr,
    take: 0,
    stepUp: 0,
    variation: tone,
    cut: cut,
    held: held,
  ),
);

/// The level of [x] in pieces of 50 ms, dB ([low]: of what is under 120 Hz).
List<double> _levels(Float32List x, {bool low = false}) {
  final out = <double>[], k = 1 - math.exp(-2 * math.pi * 120 / _sr);
  var a = 0.0, b = 0.0, e = 0.0;
  const w = _sr ~/ 20;
  for (var i = 0; i < x.length ~/ 2; i++) {
    final y = (x[2 * i] + x[2 * i + 1]) / 2;
    a += k * (y - a);
    b += k * (a - b);
    final v = low ? b : y;
    e += v * v;
    if ((i + 1) % w == 0) {
      out.add(10 * math.log(e / w + 1e-12) / math.ln10);
      e = 0;
    }
  }
  return out;
}

void main() {
  test('every tone is a whole kick, the same each time, and not too loud', () {
    for (final f in frenchFlavors) {
      expect(frenchTones[f.id], hasLength(f.variations));
      for (var v = 0; v < f.variations; v++) {
        final x = _strike(f, v);
        expect(x, _strike(f, v), reason: '${f.id} $v');
        var peak = 0.0;
        for (final s in x) {
          expect(s.isFinite, isTrue);
          peak = math.max(peak, s.abs());
        }
        expect(peak, inInclusiveRange(0.5, 1.0), reason: '${f.id} $v');
      }
    }
  });

  test('a long one holds its note: neither it nor its low comes and goes', () {
    for (final f in frenchFlavors) {
      for (var v = 0; v < f.variations; v++) {
        for (final hz in [41.2, 49.0, 61.7]) {
          final x = _strike(f, v, hz: hz, sec: 1.2, held: true);
          for (final low in [false, true]) {
            final l = _levels(x, low: low).sublist(6, 22);
            final span = l.reduce(math.max) - l.reduce(math.min);
            expect(span, lessThan(1.5), reason: '${f.id} $v $hz low: $low');
          }
        }
      }
    }
  });

  test(
    'Frenchcore plays them, and the one before where it is switched off',
    () {
      final o = ZaagOptions.fromJson(
        withV36(preset('Frenchcore').toJson()..remove('ownFrench')),
      );
      expect(o.ownFrench, isTrue);
      expect(o.ownKickOf(o)?.flavors, frenchFlavors);
      o.ownFrench = false;
      expect(o.ownKickOf(o), isNull);
      expect(o.styleKicks.map((k) => k.voice), isNot(contains(kFrenchStyle)));
    },
  );

  test('what was saved before keeps the kick it had', () {
    final old = ZaagOptions().toJson()..remove('ownFrench');
    expect(ZaagOptions.fromJson(old).ownFrench, isFalse);
    expect(ZaagOptions.fromJson(withV36(old)).ownFrench, isTrue);
    final off = ZaagOptions().toJson()..['ownFrench'] = false;
    expect(ZaagOptions.fromJson(withV36(off)).ownFrench, isFalse);
    // The banks of an edit count through the others first.
    expect(ownKicks.keys.last, kFrenchStyle);
  });
}
