import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_kick_tune.dart';

const _sr = 44100;

/// A stereo kick: a decaying 50 Hz sine for [bodySec], then [then] (per
/// frame, from the end of the body), [thenSec] long.
Float32List _kick({
  double bodySec = 0.4,
  double thenSec = 0,
  double Function(int n)? then,
}) {
  final body = (bodySec * _sr).round(), tail = (thenSec * _sr).round();
  final out = Float32List(2 * (body + tail));
  for (var n = 0; n < body; n++) {
    final v = math.exp(-n / _sr / 0.3) * math.sin(2 * math.pi * 50 * n / _sr);
    out[2 * n] = v;
    out[2 * n + 1] = v;
  }
  for (var n = 0; n < tail; n++) {
    final v = then!(n);
    out[2 * (body + n)] = v;
    out[2 * (body + n) + 1] = v;
  }
  return out;
}

void main() {
  group('trimKickHold', () {
    test('cuts a long hold at full scale where it starts, fading out', () {
      final k = _kick(thenSec: 0.3, then: (_) => 1.0);
      final t = trimKickHold(k, _sr);
      final body = (0.4 * _sr).round();
      expect(t.length, 2 * body);
      // Silent at the cut, untouched before the fade.
      expect(t[t.length - 2].abs(), lessThan(0.01));
      final f = body - (kKickHoldFadeSec * _sr).round() - 10;
      expect(t[2 * f], k[2 * f]);
      // No step anywhere in the fade (a 15 ms half cosine).
      var maxStep = 0.0;
      for (var n = 1; n < t.length ~/ 2; n++) {
        maxStep = math.max(maxStep, (t[2 * n] - t[2 * n - 2]).abs());
      }
      expect(maxStep, lessThan(0.05));
    });

    test('a hold that flips sign is cut at the first one', () {
      final k = _kick(thenSec: 0.4, then: (n) => n < 0.15 * _sr ? 1.0 : -1.0);
      expect(trimKickHold(k, _sr).length, 2 * (0.4 * _sr).round());
    });

    test('keeps the 5-8 ms clipped half-cycles of a distorted tail', () {
      // A 70 Hz square at 0.97: each half-cycle is a 7.1 ms flat.
      final k = _kick(
        bodySec: 0.1,
        thenSec: 0.4,
        then: (n) => math.sin(2 * math.pi * 70 * n / _sr) >= 0 ? 0.97 : -0.97,
      );
      expect(identical(trimKickHold(k, _sr), k), isTrue);
    });

    test('keeps a quiet offset, silence and holds in the attack', () {
      // A low DC offset is not a clipped hold.
      final low = _kick(thenSec: 0.3, then: (_) => 0.2);
      expect(identical(trimKickHold(low, _sr), low), isTrue);
      final quiet = _kick(thenSec: 0.3, then: (_) => 0.0);
      expect(identical(trimKickHold(quiet, _sr), quiet), isTrue);
      // Held full scale for 40 ms at the very start: the attack.
      final early = Float32List(2 * _sr ~/ 2);
      for (var n = 0; n < early.length ~/ 2; n++) {
        final v = n < 0.04 * _sr ? 1.0 : math.sin(n / 20) * 0.5;
        early[2 * n] = v;
        early[2 * n + 1] = v;
      }
      expect(identical(trimKickHold(early, _sr), early), isTrue);
    });

    test('a hold on one channel only is not a hold', () {
      final k = _kick(thenSec: 0.3, then: (_) => 1.0);
      final body = (0.4 * _sr).round();
      for (var n = body; n < k.length ~/ 2; n++) {
        k[2 * n + 1] = 0.6 * math.sin(2 * math.pi * 50 * n / _sr);
      }
      expect(identical(trimKickHold(k, _sr), k), isTrue);
    });
  });
}
