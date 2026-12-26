// A long kick in the mix: with the steady mix the song's drums no longer
// push it down, nothing outside its span changes, and what the editor
// plays its live kicks over adds up to the same.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_hold_mix.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

const _sr = zaagSampleRate;

/// Drums every 0.3 s, [level] loud, 40 ms long; a quiet tone between.
Float32List _song(double sec, double level) {
  final n = (sec * _sr).round();
  final out = Float32List(2 * n);
  final rnd = math.Random(4);
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    final d = t % 0.3;
    final hit = d < 0.04 ? level * (rnd.nextDouble() * 2 - 1) : 0.0;
    out[2 * i] = out[2 * i + 1] = 0.03 * math.sin(2 * math.pi * 600 * t) + hit;
  }
  return out;
}

/// The level of [x] at [hz] around [at] seconds, dB.
double _level(Float32List x, double hz, double at) {
  final n = (2 * _sr / hz).round(), a = (at * _sr).round() - n ~/ 2;
  var re = 0.0, im = 0.0;
  for (var i = 0; i < n; i++) {
    final p = 2 * math.pi * hz * i / _sr;
    re += x[2 * (a + i)] * math.cos(p);
    im += x[2 * (a + i)] * math.sin(p);
  }
  return 20 * math.log(2 * math.sqrt(re * re + im * im) / n + 1e-9) / math.ln10;
}

void main() {
  test('nothing goes over the kick while it holds; the rest is untouched', () {
    final n = 3 * _sr;
    final kicks = Float32List(2 * n);
    for (var i = _sr ~/ 2; i < 2 * _sr; i++) {
      kicks[2 * i] = kicks[2 * i + 1] =
          0.8 * math.sin(2 * math.pi * 50 * i / _sr);
    }
    for (final gain in [1.0, 0.7]) {
      final song = _song(3, 0.6);
      final mix = Float32List(2 * n);
      for (var i = 0; i < 2 * n; i++) {
        mix[i] = song[i] + gain * kicks[i];
      }
      final before = Float32List.fromList(mix);
      final bed = Float32List.fromList(song);
      const room = 0.6;
      steadyHolds(mix, kicks, _sr, gain: gain, room: room, spans: [(0.5, 2)]);
      steadyHolds(
        bed,
        kicks,
        _sr,
        gain: gain,
        room: room,
        spans: [(0.5, 2)],
        bed: true,
      );
      final most = math.max(room, 0.8 * gain);
      var turned = 0;
      for (var i = 0; i < 2 * n; i++) {
        final t = i ~/ 2 / _sr;
        if (t < 0.5 || t >= 2) {
          expect(mix[i], before[i], reason: 'at $t');
          continue;
        }
        if (t > 0.506 && t < 1.994) {
          expect(mix[i].abs(), lessThan(most + 1e-5), reason: 'at $t');
        }
        if ((mix[i] - before[i]).abs() > 1e-3) turned++;
        // The bed and the kicks over it are the mix, but for what is cut off
        // over the kick (the bed may play without it).
        final live = bed[i] + gain * kicks[i];
        if (live.abs() < most) expect(live, closeTo(mix[i], 1e-5));
        expect(bed[i].abs(), lessThanOrEqualTo(song[i].abs() + 1e-6));
        if (t > 0.506 && t < 1.994) {
          expect(live.sign * mix[i], greaterThan(-1e-6), reason: 'at $t');
        }
      }
      expect(turned, greaterThan(1000));
    }
  });

  test('a quiet song plays on as it is, and so does no kick at all', () {
    final song = _song(2, 0.05);
    final kicks = Float32List(song.length);
    for (var i = 0; i < kicks.length ~/ 2; i++) {
      kicks[2 * i] = kicks[2 * i + 1] =
          0.5 * math.sin(2 * math.pi * 50 * i / _sr);
    }
    final mix = Float32List.fromList([
      for (var i = 0; i < song.length; i++) song[i] + kicks[i],
    ]);
    final before = Float32List.fromList(mix);
    steadyHolds(mix, kicks, _sr, gain: 1, room: 0.8, spans: [(0, 2)]);
    expect(mix, before);
    steadyHolds(mix, kicks, _sr, gain: 0, room: 0.1, spans: [(0, 2)]);
    expect(mix, before);
    steadyHolds(mix, kicks, _sr, gain: 1, room: 0.1, spans: []);
    expect(mix, before);
    // Spans past the ends of the song, on top of each other or empty.
    steadyHolds(
      mix,
      kicks,
      _sr,
      gain: 1,
      room: 0.1,
      spans: [(-1, 0.5), (0.4, 0.6), (0.7, 0.7), (1.9, 9), (12, 13)],
    );
    for (final v in mix) {
      expect(v.isFinite, isTrue);
    }
  });

  test('without a drum, the song under a long kick is not turned down', () {
    // A kick that is flat on top, at the ceiling, over a quiet steady note.
    const n = 2 * _sr;
    final song = Float32List(2 * n), kicks = Float32List(2 * n);
    for (var i = 0; i < n; i++) {
      final t = i / _sr;
      final k = (3 * math.sin(2 * math.pi * 50 * t)).clamp(-1.0, 1.0);
      kicks[2 * i] = kicks[2 * i + 1] = 0.7 * k;
      song[2 * i] = song[2 * i + 1] = 0.03 * math.sin(2 * math.pi * 625 * t);
    }
    final mix = Float32List.fromList([
      for (var i = 0; i < 2 * n; i++) song[i] + kicks[i],
    ]);
    final bed = Float32List.fromList(song);
    const spans = [(0.0, 2.0)];
    steadyHolds(mix, kicks, _sr, gain: 1, room: 0.65, spans: spans);
    steadyHolds(bed, kicks, _sr, gain: 1, room: 0.65, spans: spans, bed: true);
    // (The bed is the song as it is, also where the kick is moved away.)
    expect(bed, song);
    // The kick's own steps between its flat tops leave the note alone.
    for (var i = 0; i < 2 * n; i++) {
      if (kicks[i].abs() < 0.6) {
        expect(mix[i], closeTo(song[i] + kicks[i], 1e-6));
      }
    }
  });

  test('in an edit: the drums push a long kick down, but not a steady one', () {
    double dip(HoldMix mix, HighTone high) {
      const len = 2.4;
      final hits = [
        for (var k = 0; k < 10; k++) KickHit(0.4 * k, 1, 0.25, 0.5),
        const KickHit(
          4,
          1,
          len,
          0.5,
          gateFade: kHoldFade,
        ).withHold(KickHold(6, beatSec: 0.4, high: high)),
      ];
      // (Long enough for its ending not to matter.)
      final x = _song(14, 0.75);
      final kick = strikeHigh(HighTone.none, hz: 50, beat: 0.4, sec: 2.6);
      renderZaag(
        x,
        _sr,
        ZaagPlan(hits, const [Section(0, 14)], const [], 0.4),
        (_) => kick,
        ZaagOptions(ending: Ending.natural)..holdMix = mix,
        noteHz: (_) => 50,
        adaptiveMix: false,
      );
      final level = [for (var t = 4.5; t < 6.3; t += 0.01) _level(x, 50, t)]
        ..sort();
      return level[level.length ~/ 2] - level.first;
    }

    for (final high in [HighTone.none, HighTone.ring]) {
      final was = dip(HoldMix.classic, high);
      final now = dip(HoldMix.steady, high);
      expect(was, greaterThan(1.5), reason: high.name);
      expect(now, lessThan(0.6 * was), reason: high.name);
      expect(now, lessThan(1.2), reason: high.name);
    }
  });

  test('a drum still gets some room in a long kick, but less', () {
    const n = 2 * _sr;
    final song = Float32List(2 * n), kicks = Float32List(2 * n);
    final rnd = math.Random(1);
    for (var i = 0; i < n; i++) {
      final t = i / _sr;
      final hit = (t % 1) < 0.05 && t > 0.2
          ? 0.3 * (rnd.nextDouble() - 0.5)
          : 0.0;
      song[2 * i] = song[2 * i + 1] = 0.002 * (rnd.nextDouble() - 0.5) + hit;
      kicks[2 * i] = kicks[2 * i + 1] = 0.1 * math.sin(2 * math.pi * 5000 * t);
    }
    makeDrumRoom(song, kicks, _sr, const [Section(0, 2)], held: [(1, 2)]);
    double down(double t) => _level(kicks, 5000, t) - _level(kicks, 5000, 0.5);
    expect(down(1.03), inInclusiveRange(-kHeldRoomDb - 0.5, -1.5));
    // One of a rhythm that is made of them stays as it is.
    final was = Float32List.fromList(kicks);
    makeDrumRoom(song, kicks, _sr, const [Section(0, 2)], still: [(1, 2)]);
    expect(kicks.sublist(2 * _sr), was.sublist(2 * _sr));
  });

  test('saved: every value, an old file sounds as it did', () {
    for (final m in HoldMix.values) {
      final o = ZaagOptions()..holdMix = m;
      expect(ZaagOptions.fromJson(o.toJson()).holdMix, m);
    }
    final old = ZaagOptions(holdMix: HoldMix.steady).toJson()
      ..remove('holdMix');
    expect(ZaagOptions.fromJson(old).holdMix, HoldMix.classic);
  });
}
