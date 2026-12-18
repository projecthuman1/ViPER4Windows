import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_kick_synth.dart';

const _sr = 44100;

/// The note of [stereo]'s low end from 0.3 s on, Hz (autocorrelation).
double _note(Float32List stereo) {
  final from = (0.3 * _sr).round(), len = (0.4 * _sr).round();
  var best = 0.0, lag = 0;
  for (var l = _sr ~/ 100; l <= _sr ~/ 25; l++) {
    var c = 0.0, a = 0.0, b = 0.0;
    for (var i = from; i < from + len; i += 2) {
      final x = stereo[2 * i], y = stereo[2 * (i + l)];
      c += x * y;
      a += x * x;
      b += y * y;
    }
    final v = c / math.sqrt(a * b + 1e-12);
    if (v > best + 0.01) {
      best = v;
      lag = l;
    }
  }
  return _sr / lag;
}

double _rms(Float32List x, double from, double to) {
  var e = 0.0;
  final a = 2 * (from * _sr).round(), b = 2 * (to * _sr).round();
  for (var i = a; i < b; i++) {
    e += x[i] * x[i];
  }
  return math.sqrt(e / (b - a));
}

void main() {
  group('the zaag kick synth', () {
    for (final s in [const ZaagSynth(), ZaagSynth.screech]) {
      final name = identical(s, ZaagSynth.screech) ? 'screech' : 'plain';
      test('$name: any note, any length, full scale, the same every time', () {
        for (final hz in [36.71, 43.65, 61.74, 73.42]) {
          final k = synthZaagKick(hz: hz, sec: 1.2, s: s);
          expect(k.length, 2 * (1.2 * _sr).round());
          expect(k.every((v) => v.isFinite), isTrue);
          expect(k.fold(0.0, (m, v) => math.max(m, v.abs())), closeTo(1, 1e-6));
          expect(_note(k), closeTo(hz, 0.02 * hz), reason: '$hz');
          // It holds: as loud at the end as in the middle, then a clean end.
          expect(
            _rms(k, 0.9, 1.1) / _rms(k, 0.4, 0.6),
            closeTo(1, 0.1),
            reason: '$hz',
          );
          expect(k[k.length - 1].abs(), lessThan(0.01));
        }
        final a = synthZaagKick(hz: 49, sec: 0.4, s: s);
        expect(synthZaagKick(hz: 49, sec: 0.4, s: s), a);
      });
    }

    test('ZaagSynth.of gives back the same sound', () {
      final s = ZaagSynth.of(ZaagSynth.screech.values);
      expect(s.values, ZaagSynth.screech.values);
    });
  });
}
