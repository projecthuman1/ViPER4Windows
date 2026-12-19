// The trial's tidy mix: the song's low end in mono and a cleaner reverb on
// the remix parts. Off, nothing changes.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

const _sr = 48000;

/// A wide stereo song: a bass at [low] Hz with the ears out of phase by
/// [phase], and a pad at 1 kHz opposite in the two ears.
Float32List _wide(double seconds, {double low = 60, double phase = 1.2}) {
  final n = (seconds * _sr).round();
  final x = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    final b = 0.3 * math.sin(2 * math.pi * low * t);
    final b2 = 0.3 * math.sin(2 * math.pi * low * t + phase);
    final p = 0.1 * math.sin(2 * math.pi * 1000 * t);
    x[2 * i] = b + p;
    x[2 * i + 1] = b2 - p;
  }
  return x;
}

/// How alike the two ears are (1: the same), from [from] seconds on.
double _corr(Float32List x, double from) {
  var lr = 0.0, ll = 0.0, rr = 0.0;
  for (var i = (from * _sr).round(); i < x.length ~/ 2; i++) {
    final l = x[2 * i], r = x[2 * i + 1];
    lr += l * r;
    ll += l * l;
    rr += r * r;
  }
  return lr / math.sqrt(ll * rr + 1e-12);
}

/// The Side (L − R) / 2 level at [f] Hz from [from] seconds on, dB.
double _sideAt(Float32List x, double f, double from) {
  var re = 0.0, im = 0.0;
  final a = (from * _sr).round(), b = x.length ~/ 2;
  for (var i = a; i < b; i++) {
    final s = 0.5 * (x[2 * i] - x[2 * i + 1]);
    re += s * math.cos(2 * math.pi * f * i / _sr);
    im += s * math.sin(2 * math.pi * f * i / _sr);
  }
  return 20 *
      math.log(2 * math.sqrt(re * re + im * im) / (b - a) + 1e-12) /
      math.ln10;
}

double _rms(Float32List x, int from, int to) {
  var s = 0.0;
  for (var i = from; i < to; i++) {
    s += x[i] * x[i];
  }
  return math.sqrt(s / math.max(1, to - from));
}

void main() {
  group('mono low end', () {
    test('the bass is the same in both ears, the Mid is untouched', () {
      final x = _wide(2);
      final before = Float32List.fromList(x);
      expect(_corr(before, 0.5), lessThan(0.5));
      monoLowEnd(x, _sr);
      // (The bass alone, 60 Hz: both ears alike.)
      final bass = _wide(2, phase: 1.2);
      for (var i = 0; i < bass.length ~/ 2; i++) {
        final t = i / _sr;
        final p = 0.1 * math.sin(2 * math.pi * 1000 * t);
        bass[2 * i] -= p;
        bass[2 * i + 1] += p;
      }
      monoLowEnd(bass, _sr);
      expect(_corr(bass, 0.5), greaterThanOrEqualTo(0.95));
      // The Mid is exactly what it was.
      for (var i = 0; i < x.length; i += 2) {
        expect(
          0.5 * (x[i] + x[i + 1]),
          closeTo(0.5 * (before[i] + before[i + 1]), 1e-6),
        );
      }
      // The width over the crossover stays: the 1 kHz Side within 0.1 dB.
      expect(_sideAt(x, 1000, 0.5), closeTo(_sideAt(before, 1000, 0.5), 0.1));
      // The 60 Hz Side is down by 20 dB or more (an octave under the crossover).
      expect(_sideAt(x, 60, 0.5), lessThan(_sideAt(before, 60, 0.5) - 20));
    });

    test('a song already mono is left as it is', () {
      final x = _wide(1, phase: 0);
      for (var i = 0; i < x.length; i += 2) {
        x[i + 1] = x[i];
      }
      final before = Float32List.fromList(x);
      monoLowEnd(x, _sr);
      for (var i = 0; i < x.length; i++) {
        expect(x[i], closeTo(before[i], 1e-6));
      }
    });
  });

  group('cleaner remix reverb', () {
    // A pad note: half of it goes to the reverb.
    final parts = RemixParts(
      const [RemixHit(0.2, 0.5, RemixKind.pad, midi: 48)],
      const [],
      0.1,
      0,
    );

    test('off: the track as before', () {
      final a = buildRemixTrack(parts, 3 * _sr, _sr);
      final b = buildRemixTrack(parts, 3 * _sr, _sr, clean: false);
      expect(b, a);
    });

    test('on: the tail stops 50 ms before a drop and returns a beat later', () {
      const drop = 2.2, beat = 0.4;
      final on = buildRemixTrack(
        parts,
        3 * _sr,
        _sr,
        clean: true,
        drops: const [drop],
        beat: beat,
      );
      final off = buildRemixTrack(parts, 3 * _sr, _sr);
      // (The pad note is long over by then: only the tail rings.)
      int f(double s) => 2 * (s * _sr).round();
      expect(_rms(off, f(drop), f(drop + beat)), greaterThan(1e-5));
      expect(_rms(on, f(drop), f(drop + beat)), lessThan(1e-6));
      expect(
        _rms(on, f(drop + beat + 0.06), f(drop + beat + 0.3)),
        greaterThan(1e-6),
      );
      // Before the fade it is the off track filtered: some, not all.
      final before = _rms(on, f(1.9), f(2.1));
      expect(before, greaterThan(0));
      expect(before, lessThanOrEqualTo(_rms(off, f(1.9), f(2.1)) * 1.05));
    });

    test('the tidy mix is on by default, saved only when off', () {
      final o = ZaagOptions();
      // On by default, for settings saved before it too; saved when off.
      expect(o.tidyMix, isTrue);
      expect(o.toJson().containsKey('tidyMix'), isFalse);
      expect(ZaagOptions.fromJson(const {}).tidyMix, isTrue);
      o.tidyMix = false;
      expect(ZaagOptions.fromJson(o.toJson()).tidyMix, isFalse);
    });
  });
}
