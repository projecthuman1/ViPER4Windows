// The kicks stay deep: on songs that are a little flat, on every note, and
// where the song speeds up for them.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';

double note(double fromC1) => 32.7032 * math.pow(2, fromC1 / 12);

/// How far over [hz] the low tone of [s] stands on average, semitones: the
/// waves of what is under 140 Hz, each by its power.
double over(Float32List s, double hz, int sr) {
  final k = 1 - math.exp(-2 * math.pi * 140 / sr);
  var a = 0.0, b = 0.0, last = -1, was = 0.0;
  var power = 0.0, sum = 0.0, all = 0.0;
  for (var i = 0; i < s.length ~/ 2; i++) {
    a += k * ((s[2 * i] + s[2 * i + 1]) / 2 - a);
    b += k * (a - b);
    power += b * b;
    if (was < 0 && b >= 0) {
      final f = last < 0 ? 0.0 : sr / (i - last);
      if (f > 25 && f < 400) {
        sum += power * 12 * math.log(f / hz) / math.ln2;
        all += power;
      }
      last = i;
      power = 0;
    }
    was = b;
  }
  return sum / all;
}

void main() {
  test('a note that is a little flat keeps its octave', () {
    for (final own in ownKicks.values) {
      for (final f in own.flavors) {
        for (var n = 0; n < 12; n++) {
          final at = [
            for (final cents in [-30, -10, -1, 0, 1, 10, 30])
              foldHome(note(n + cents / 100), lowest: f.lowest),
          ];
          for (final hz in at) {
            expect(
              12 * math.log(hz / at[3]) / math.ln2,
              inInclusiveRange(-0.31, 0.31),
              reason: '${f.id} on $n semitones over C1: $at',
            );
          }
        }
      }
    }
  });

  test('no terror kick stands over D2', () {
    for (final f in ownKicks['Terror']!.flavors) {
      for (var n = 0; n < 12; n++) {
        final hz = foldHome(note(n * 1.0), lowest: f.lowest);
        expect(hz, inInclusiveRange(36.5, 73.5), reason: '${f.id} on $n');
      }
    }
  });

  test('a terror kick is as deep at 190 BPM as at 160', () {
    for (final f in ownKicks['Terror']!.flavors) {
      for (var v = 0; v < f.variations; v++) {
        // (Over a few notes and lengths: a tone made of noise is never twice
        // the same.)
        double at(double bpm) {
          var sum = 0.0;
          for (var i = 0; i < 12; i++) {
            final hz = note(8 + i / 3), beat = 60 / (bpm + i % 4);
            sum += over(
              f.strike(
                BeatStrike(homeHz: hz, beat: beat, sec: beat / 2, variation: v),
              ),
              hz,
              44100,
            );
          }
          return sum / 12;
        }

        // (Past 205 only a tempo set by hand goes; nearly as deep there.)
        for (final (fast, more) in [(190.0, 0.6), (205.0, 0.6), (230.0, 1.8)]) {
          expect(
            at(fast),
            lessThan(at(160) + more),
            reason: '${f.id} tone $v at $fast BPM',
          );
        }
      }
    }
  });

  test('the rough swell keeps its octave on every tuning of a note', () {
    final f = ownKicks.values
        .expand((o) => o.flavors)
        .firstWhere((f) => f.id == 'mixup_swell');
    for (var n = 0; n < 12; n++) {
      double at(int cents) {
        final hz = note(n + cents / 100);
        return over(
          f.strike(BeatStrike(homeHz: hz, beat: 0.375, sec: 0.375)),
          hz,
          44100,
        );
      }

      expect(at(-30), closeTo(at(30), 2.5), reason: '$n over C1');
    }
  });

  test('the speed alone never changes which terror kick suits a song', () {
    final own = ownKicks['Terror']!;
    final r = math.Random(5);
    final seen = <String>{};
    for (var i = 0; i < 300; i++) {
      final hz = note(r.nextInt(12).toDouble());
      final (e, v, b) = (r.nextDouble(), r.nextDouble(), r.nextDouble());
      final (br, minor) = (r.nextDouble(), r.nextBool());
      List<String> order(double bpm) {
        final s = SongFacts(
          kickBpm: bpm,
          homeHz: hz,
          energy: e,
          vocals: v,
          bassClarity: b,
          brightness: br,
          minor: minor,
        );
        final l = [...own.flavors]
          ..sort((x, y) => flavorFit(y, s).compareTo(flavorFit(x, s)));
        return [for (final f in l) f.id];
      }

      expect(order(190), order(160));
      seen.add(order(190).first);
    }
    // And every one of them leads some song.
    expect(seen, {for (final f in own.flavors) f.id});
  });
}
