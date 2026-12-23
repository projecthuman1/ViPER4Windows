import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

const _sr = 44100;

/// [sec] of a kick holding 50 Hz, with a top that swells every 0.375 s.
Float32List _kick(double sec) {
  final n = (sec * _sr).round();
  final out = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    final v =
        0.8 * math.sin(2 * math.pi * 50 * t) +
        (0.08 + 0.06 * math.sin(2 * math.pi * t / 0.375)) *
            math.sin(2 * math.pi * 600 * t);
    out[2 * i] = out[2 * i + 1] = v;
  }
  return out;
}

double _level(Float32List x, double hz, int from, int n) {
  var re = 0.0, im = 0.0;
  for (var i = 0; i < n; i++) {
    final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
    re += w * x[2 * (from + i)] * math.cos(2 * math.pi * hz * i / _sr);
    im += w * x[2 * (from + i)] * math.sin(2 * math.pi * hz * i / _sr);
  }
  return 4 * math.sqrt(re * re + im * im) / n;
}

void main() {
  test('how long a tail holds its note', () {
    expect(heldFrames(_kick(1.5), _sr, 50) / _sr, closeTo(1.5, 0.05));
    final short = _kick(1.5);
    for (var i = (0.5 * _sr).round() * 2; i < short.length; i++) {
      short[i] *= 0.1;
    }
    expect(heldFrames(short, _sr, 50) / _sr, closeTo(0.5, 0.06));
  });

  test('a long kick plays as it is, then goes on without a seam', () {
    final kick = _kick(1.5);
    final out = loopKick(
      kick,
      _sr,
      hz: 50,
      held: heldFrames(kick, _sr, 50),
      len: 3,
      hold: const KickHold(8, beatSec: 0.375),
    );
    expect(out.length, 2 * 3 * _sr);
    for (var i = 0; i < 2 * _sr; i++) {
      expect(out[i], closeTo(kick[i], 1e-5));
    }
    // The sub stays level and nothing clicks, past the end of the kick too.
    for (var t = 0.2; t < 2.8; t += 0.05) {
      expect(
        _level(out, 50, (t * _sr).round(), 1764),
        closeTo(0.8, 0.05),
        reason: 'at $t s',
      );
    }
    var jump = 0.0;
    for (var i = 2; i < out.length; i += 2) {
      jump = math.max(jump, (out[i] - out[i - 2]).abs());
    }
    expect(jump, lessThan(0.03));
  });

  test('Long zaag kicks are a kind of their own', () {
    KickKind kind(String name) => ZaagKick('C:\\k\\$name.wav', name, 5).kind;
    expect(kind('Long Zaag Kick 01 F'), KickKind.long);
    expect(kind('Kick 01 F'), KickKind.zaag);
    expect(kind('Slow Kick 01 B'), KickKind.slow);
    final o = ZaagOptions();
    presetNamed('Long zaag')!.apply(o);
    expect(o.kickKind, KickKind.long);
    expect(o.longKicks, LongKicks.always);
    expect(mixRefFor(o), same(mixRefs['Long zaag']));
    expect(ZaagOptions.fromJson(o.toJson()).kickKind, KickKind.long);
  });

  test('the other styles never pick them', () {
    for (final p in zaagPresets) {
      if (p.name == 'Long zaag' || p.name == kHighStyle) continue;
      final o = ZaagOptions();
      p.apply(o);
      expect(o.kickKind, isNot(KickKind.long), reason: p.name);
    }
  });
}
