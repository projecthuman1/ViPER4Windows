import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_kick_tune.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart'
    show detectKickKey, kickTailHz, kickTuning, prepareKick;
import 'package:viper4windows/services/zaag/zaag_service.dart'
    show
        kPoolCandidates,
        kickPoolDistance,
        nearestKicks,
        poolCandidates,
        steadyTailsFirst;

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
  group('detectKickKey', () {
    // [f(t)] (seconds) per frame, 0.5 s, stereo.
    Float32List tone(double Function(double t) f) {
      final n = (0.5 * _sr).round();
      final out = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        out[2 * i] = out[2 * i + 1] = f(i / _sr);
      }
      return out;
    }

    test('a distorted kick: its sub, not its strongest full-band period', () {
      // An A1 sub (55 Hz) under a louder 400 Hz grit tone: the full band
      // read an A# (and the tail reading, YIN under 300 Hz, 57 Hz).
      final k = tone(
        (t) =>
            0.3 * math.sin(2 * math.pi * 55 * t) +
            0.9 * math.sin(2 * math.pi * 400 * t),
      );
      expect(detectKickKey(k, _sr), 9);
      // Grit and noise loud enough that the tail reading gives up: the
      // low-passed period still names the sub.
      final rnd = math.Random(3);
      final noisy = tone(
        (t) =>
            0.3 * math.sin(2 * math.pi * 55 * t) +
            2 * (rnd.nextDouble() * 2 - 1) +
            0.9 * math.sin(2 * math.pi * 1500 * t),
      );
      expect(kickTailHz(prepareKick(noisy, 0), _sr), isNull);
      expect(detectKickKey(noisy, _sr), 9);
      // A clean tail reads as before.
      final e = tone((t) => 0.8 * math.sin(2 * math.pi * 82.41 * t));
      expect(detectKickKey(e, _sr), 4);
    });

    test('a tail that glides through the window, or noise, has no note', () {
      // 130 Hz falling to 45 Hz over the kick (Tekk Kick 03's shape).
      var ph = 0.0;
      final glide = tone((t) {
        final hz = 130 * math.pow(45 / 130, t / 0.5).toDouble();
        ph += 2 * math.pi * hz / _sr;
        return 0.8 * math.sin(ph);
      });
      expect(detectKickKey(glide, _sr), isNull);
      final rnd = math.Random(7);
      final noise = tone((_) => rnd.nextDouble() * 2 - 1);
      expect(detectKickKey(noise, _sr), isNull);
    });
  });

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

  group('heard tail tuning', () {
    // A1 (55 Hz) 40 cents sharp.
    final tail = 55 * math.pow(2, 40 / 1200).toDouble();
    const beat = 0.35; // a kick beat at 171 BPM

    test('reads a gliding kick at the pitch it rings at', () {
      final k = _glide(tail);
      final hz = heardTailHz(prepareKick(k, 0), _sr, beat)!;
      expect(_cents(hz, tail).abs(), lessThan(3));
      // Too fast for the tail to ring: no reading.
      expect(heardTailHz(prepareKick(k, 0), _sr, 0.15), isNull);
    });

    test('a kick 40 cents off its note comes back within 5 cents', () {
      final k = _glide(tail);
      // Named A: within 50 cents, the name stays.
      expect(heardKickPc(k, _sr, beat, 9), 9);
      // Played as C (A + 3).
      final s = heardSemis((s) => prepareKick(k, s), _sr, beat, 9, 3);
      expect(s, closeTo(2.6, 0.06));
      final hz = heardTailHz(prepareKick(k, s), _sr, beat)!;
      final c2 = 440 * math.pow(2, (36 - 69) / 12).toDouble();
      expect(_cents(hz, c2).abs(), lessThan(5));
      // In tune already: unchanged.
      final inTune = _glide(55);
      expect(heardSemis((s) => prepareKick(inTune, s), _sr, beat, 9, 3), 3);
    });

    test('a kick named a semitone off its tail plays its tail\'s note', () {
      // Named G#, rings at A + 40 cents.
      expect(heardKickPc(_glide(tail), _sr, beat, 8), 9);
      // A kick with no note stays untuned.
      expect(heardKickPc(_glide(tail), _sr, beat, null), isNull);
    });

    test('no ringing tail: as before', () {
      final click = _kick(bodySec: 0.05);
      expect(heardKickPc(click, _sr, beat, 4), 4);
      expect(heardSemis((s) => prepareKick(click, s), _sr, beat, 4, 2.5), 2.5);
    });

    test('a kick that moves less than it is pitched gets a third pass', () {
      // Its tail rings 50 cents sharp at +3 and follows only half of each
      // move (a glide that slows as it drops): 2 passes stopped 12 cents
      // off, the 3rd brings it to 6.
      Float32List at(double s) {
        final midi = 45 + 3.5 + 0.5 * (s - 3);
        return prepareKick(
          _glide(440 * math.pow(2, (midi - 69) / 12).toDouble()),
          0,
        );
      }

      final r = heardSemisCheck(at, _sr, beat, 9, 3);
      expect(r.semis, closeTo(2.12, 0.03));
      expect(r.saturated, isFalse);
      final c3 = 440 * math.pow(2, (48 - 69) / 12).toDouble();
      final hz = heardTailHz(at(r.semis), _sr, beat)!;
      expect(_cents(hz, c3).abs(), lessThan(8));
    });

    test('a correction past a semitone is capped and flagged', () {
      // Rings 150 cents sharp of its A: moved a semitone down at most.
      final k = _glide(55 * math.pow(2, 150 / 1200).toDouble());
      final r = heardSemisCheck((s) => prepareKick(k, s), _sr, beat, 9, 3);
      expect(r.semis, 2);
      expect(r.saturated, isTrue);
      expect(heardSemis((s) => prepareKick(k, s), _sr, beat, 9, 3), 2);
      // Within reach, or no tail: not flagged.
      final near = _glide(tail);
      expect(
        heardSemisCheck((s) => prepareKick(near, s), _sr, beat, 9, 3).saturated,
        isFalse,
      );
      final click = _kick(bodySec: 0.05);
      expect(heardSemisCheck((s) => prepareKick(click, s), _sr, beat, 4, 2.5), (
        semis: 2.5,
        saturated: false,
      ));
    });
  });

  test('a kick with no note is picked only when too few others are near', () {
    // Name -> (has a note, distance); the order is by name.
    const kicks = {
      'a': (true, 5),
      'b': (true, 7),
      'c': (true, 8),
      'x': (false, 7),
      'y': (false, 7),
    };
    List<String> near(Iterable<String> names, int poolSize) => nearestKicks(
      names.toList(),
      hasNote: (k) => kicks[k]!.$1,
      dist: (k) => kicks[k]!.$2,
      order: (p, q) => p.compareTo(q),
      poolSize: poolSize,
    );
    // Both 7s are within 2 of the best (5), but only the named one is in.
    expect(near(kicks.keys, 2), ['a', 'b']);
    // Too few named ones near: the named ones up to 5 from the best top
    // it up first (8 is 3 from 5: moved further, but in tune).
    expect(near(kicks.keys, 3), ['a', 'b', 'c']);
    expect(near(kicks.keys, 4), ['a', 'b', 'c', 'x']);
    // None of those: the unnamed ones, in order.
    expect(near(['a', 'x', 'y'], 3), ['a', 'x', 'y']);
    // None has a note: all count, by distance.
    expect(near(['y', 'x'], 3), ['x', 'y']);
    expect(near(<String>[], 3), isEmpty);
    // A song in A: kicks on A (0) and G (2) near, F# and C (3) a little
    // further, and a kick with no note. The nearest further one (by
    // order) tops the pool up, not the untuned kick.
    const inA = {
      'A': (true, 0),
      'G': (true, 2),
      'F#': (true, 3),
      'C': (true, 3),
      'mine': (false, 7),
    };
    expect(
      nearestKicks(
        inA.keys.toList(),
        hasNote: (k) => inA[k]!.$1,
        dist: (k) => inA[k]!.$2,
        order: (p, q) => p.compareTo(q),
        poolSize: 3,
      ),
      ['A', 'G', 'C'],
    );
  });

  test('the pool picks kicks moved 6 down after the rest', () {
    // Song in A: an A kick plays as it is, a G kick 2 up, a C kick 3 down
    // (an octave up: under D1 it only rattles).
    expect(kickPoolDistance(9, 9), 0);
    expect(kickPoolDistance(7, 9), 2);
    expect(kickTuning(0, 9), 9);
    expect(kickPoolDistance(0, 9), 9);
    // Song in D#: an A kick moves 6 down (8), after a G# kick 5 down (5).
    expect(kickTuning(9, 3), -6);
    expect(kickPoolDistance(9, 3), 8);
    expect(kickTuning(8, 3), -5);
    expect(kickPoolDistance(8, 3), 5);
    // A pitch shift that takes it under 6 down: no extra.
    expect(kickTuning(9, 3, 0.5), -5.5);
    expect(kickPoolDistance(9, 3, 0.5), 6);
    // No note: 7.
    expect(kickPoolDistance(null, 9), 7);
  });

  group('tail spread', () {
    // 0.6 s: a tail at [hz] that glides by [glideCents] over 0.1-0.5 s
    // (down when negative), with a second partial [beatHz] (0: none) at
    // [beatGain] of the level.
    Float32List tail(
      double hz, {
      double glideCents = 0,
      double beatHz = 0,
      double beatGain = 0,
    }) {
      final n = (0.6 * _sr).round();
      final out = Float32List(2 * n);
      var ph = 0.0, ph2 = 0.0;
      for (var i = 0; i < n; i++) {
        final t = i / _sr;
        final g = glideCents * ((t - 0.1) / 0.4).clamp(0.0, 1.0);
        final f = hz * math.pow(2, g / 1200) * (1 + 3 * math.exp(-t / 0.012));
        ph += 2 * math.pi * f / _sr;
        ph2 += 2 * math.pi * beatHz / _sr;
        final v =
            0.9 *
            math.exp(-t / 0.5) *
            (math.sin(ph) + beatGain * math.sin(ph2)) /
            (1 + beatGain);
        out[2 * i] = v;
        out[2 * i + 1] = v;
      }
      return out;
    }

    test('a tail that holds its note reads within a few cents', () {
      for (final hz in const [41.2, 49.0, 55.0, 65.4]) {
        final s = kickTailSpread(tail(hz), _sr, 0.293);
        expect(s, lessThan(5), reason: '$hz Hz');
        expect(s, lessThanOrEqualTo(kStableTailCents));
      }
      // At a slow kick beat too (the heard window reaches 0.45 s).
      expect(kickTailSpread(tail(49), _sr, 0.5), lessThan(5));
    });

    test('a gliding or inharmonic tail does not count as holding its note', () {
      // Down 250 cents over the window and the gap after it (an oldschool
      // tail moved far down).
      expect(
        kickTailSpread(tail(49, glideCents: -250), _sr, 0.293),
        greaterThan(kStableTailCents),
      );
      // A second partial 1.83 times its note, not 2 (Kick 02 G: 91.7 Hz over
      // 50.2): the period and the strongest partial read apart.
      expect(
        kickTailSpread(tail(50, beatHz: 91.5, beatGain: 0.5), _sr, 0.293),
        greaterThan(kStableTailCents),
      );
    });

    test('no tail where it is heard: no note, picked last', () {
      final click = Float32List(2 * (0.1 * _sr).round());
      expect(kickTailSpread(click, _sr, 0.293), double.infinity);
      expect(kickTailSpread(_kick(bodySec: 0.05), _sr, 0.293), double.infinity);
    });

    test(
      'the pool takes steady tails first, then the steadiest others',
      () async {
        final spread = {'a': 40.0, 'b': 3.0, 'c': 90.0, 'd': 8.0, 'e': 2.0};
        Future<double> of(String k) async => spread[k]!;
        // Enough steady ones near: only those, in pick order.
        expect(
          await steadyTailsFirst(['a', 'b', 'c', 'd', 'e'], of, poolSize: 3),
          ['b', 'd', 'e'],
        );
        // Too few: steady ones a little further top them up first...
        spread['f'] = 4.0;
        expect(
          await steadyTailsFirst(
            ['a', 'b', 'c', 'd'],
            of,
            poolSize: 3,
            wider: ['f'],
          ),
          ['b', 'd', 'f'],
        );
        // ...then the unsteady ones, the steadiest first.
        expect(await steadyTailsFirst(['c', 'a', 'b'], of, poolSize: 3), [
          'b',
          'a',
          'c',
        ]);
        // A one-kick pool.
        expect(await steadyTailsFirst(['a', 'e'], of, poolSize: 1), ['e']);
        // With no limit (slow and tekk kicks), only a tail that plays no
        // note goes last; the others keep their pick order.
        spread['g'] = double.infinity;
        expect(
          await steadyTailsFirst(
            ['g', 'c', 'a', 'b'],
            of,
            poolSize: 3,
            maxSpread: double.maxFinite,
          ),
          ['c', 'a', 'b'],
        );
        expect(
          await steadyTailsFirst(
            ['g', 'c'],
            of,
            poolSize: 3,
            maxSpread: double.maxFinite,
          ),
          ['c', 'g'],
        );
      },
    );

    test('the steady-tail ranking reads the kicks only as far as the pool '
        'takes them', () async {
      final spread = {
        'a': 40.0,
        'b': 3.0,
        'c': 90.0,
        'd': 8.0,
        'e': 2.0,
        'f': 1.0,
        'g': 5.0,
        'h': 4.0,
      };
      final near = spread.keys.toList();
      final read = <String>[];
      Future<double> of(String k) async {
        read.add(k);
        return spread[k]!;
      }

      Future<bool> rubs(String k) async => k == 'd';
      final got = await steadyTailsFirst(
        near,
        of,
        poolSize: 3,
        enough: 3,
        counts: (k) async => !await rubs(k),
      );
      // Three steady ones whose top does not rub ('d' rubs): no further.
      expect(got, ['b', 'd', 'e', 'f']);
      expect(read, ['a', 'b', 'c', 'd', 'e', 'f']);
      // The pool's candidates are the ones the whole ranking gives.
      final all = await steadyTailsFirst(
        near,
        (k) async => spread[k]!,
        poolSize: 3,
      );
      expect(all, ['b', 'd', 'e', 'f', 'g', 'h']);
      expect(
        await poolCandidates(got, rubs, poolSize: 3, max: 3),
        await poolCandidates(all, rubs, poolSize: 3, max: 3),
      );
      expect(kPoolCandidates, 6);
      // Too few steady ones: as without a limit.
      expect(
        await steadyTailsFirst(['c', 'a', 'b'], of, poolSize: 3, enough: 6),
        ['b', 'a', 'c'],
      );
      spread['i'] = 4.0;
      expect(
        await steadyTailsFirst(
          ['a', 'b', 'c', 'd'],
          of,
          poolSize: 3,
          wider: ['i'],
          enough: 6,
        ),
        ['b', 'd', 'i'],
      );
    });
  });
}

/// Cents from [ref] to [hz].
double _cents(double hz, double ref) => 1200 * math.log(hz / ref) / math.ln2;

/// A stereo zaag kick ringing at [tailHz]: a sine gliding down from four
/// times that (12 ms time constant), decaying over 0.5 s, 0.6 s long.
Float32List _glide(double tailHz) {
  final n = (0.6 * _sr).round();
  final out = Float32List(2 * n);
  var ph = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    ph += 2 * math.pi * tailHz * (1 + 3 * math.exp(-t / 0.012)) / _sr;
    final v = 0.9 * math.exp(-t / 0.5) * math.sin(ph);
    out[2 * i] = v;
    out[2 * i + 1] = v;
  }
  return out;
}
