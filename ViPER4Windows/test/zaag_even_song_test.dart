// The song under kicks that open for a moment and shut again: one level under
// and between them, no line of the singing far over them, breaks that are the
// song's. And a beat that lies on the attacks of the whole song.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_even_song.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';

import 'zaag_flavor_test.dart' show fresh, planOf;

const _sr = 44100;
const _beat = 0.375;

double _gain(double db) => math.pow(10, db / 20).toDouble();

/// A tone at [hz] whose level goes by the clock.
Float32List _tone(double sec, double hz, double Function(double t) amp) {
  final x = Float32List(2 * (sec * _sr).round());
  for (var i = 0; i < x.length ~/ 2; i++) {
    x[2 * i] = x[2 * i + 1] =
        amp(i / _sr) * math.sin(2 * math.pi * hz * i / _sr);
  }
  return x;
}

/// The level of [x] from [a] to [b] seconds, dB.
double _level(Float32List x, double a, double b) {
  var s = 0.0;
  final i0 = 2 * (a * _sr).round(), i1 = 2 * (b * _sr).round();
  for (var i = i0; i < i1; i++) {
    s += x[i] * x[i];
  }
  return 10 * math.log(s / (i1 - i0) + 1e-14) / math.ln10;
}

void main() {
  test('only the kicks of Industrial ask for it', () {
    for (final own in ownKicks.values) {
      for (final f in own.flavors) {
        final m = f.mix;
        if (own.voice == kIndustrialStyle) {
          expect(m.songDuck, 0, reason: f.id);
          // (The low of the slam is rough all the way: its middle is further
          // back, and the song stays where it is.)
          final back = f.id == 'industrial_slam' ? 5 : 0;
          expect(
            (m.leadDb, m.songOver, m.breakUnder),
            (11 - back, 6 + back, 4),
            reason: f.id,
          );
        } else {
          expect(m.songDuck, 1, reason: f.id);
          expect((m.songOver, m.breakUnder), (null, null), reason: f.id);
        }
      }
    }
  });

  group('singing over the kicks', () {
    const bar = 4 * _beat, end = 8 * bar;
    final kicks = _tone(end, 900, (_) => 0.2);
    double seven(double _) => 7;

    test('is turned back where it is alone, and only there', () {
      // The first bar is 13 dB over the kicks, the others 4.
      final song = _tone(end, 700, (t) => 0.2 * _gain(t < bar ? 13 : 4));
      final was = Float32List.fromList(song);
      final down = levelSinging(
        song,
        kicks,
        _sr,
        [(0, end)],
        _beat,
        kickGain: 1,
        over: seven,
      ).single;
      expect(down, hasLength(16));
      expect(down[0], closeTo(-6, 0.3));
      expect(down[1], closeTo(-6, 0.3));
      expect(down.skip(2), everyElement(0));
      final first = _level(song, 0.2 * bar, 0.7 * bar);
      expect(first - _level(kicks, 0.2 * bar, 0.7 * bar), closeTo(7, 0.6));
      for (var i = 2 * (1.4 * bar * _sr).round(); i < song.length; i++) {
        if (song[i] != was[i]) fail('sample $i moved');
      }
    });

    test('is never turned back by more than its limit', () {
      final song = _tone(end, 700, (_) => 0.2 * _gain(20));
      final down = levelSinging(
        song,
        kicks,
        _sr,
        [(0, end)],
        _beat,
        kickGain: 1,
        over: seven,
      ).single;
      expect(down, everyElement(-kSingingBackMax));
    });

    test('keeps its low end, and goes past a mix that is level', () {
      final low = _tone(end, 60, (_) => 0.5);
      final song = _tone(end, 700, (_) => 0.2 * _gain(13));
      for (var i = 0; i < song.length; i++) {
        song[i] += low[i];
      }
      levelSinging(
        song,
        kicks,
        _sr,
        [(0, end)],
        _beat,
        kickGain: 1,
        over: seven,
      );
      var re = 0.0, im = 0.0;
      const n = 4 * _sr;
      for (var i = 0; i < n; i++) {
        final p = 2 * math.pi * 60 * i / _sr;
        re += song[2 * (i + 4000)] * math.cos(p);
        im += song[2 * (i + 4000)] * math.sin(p);
      }
      // (Within a dB.)
      expect(2 * math.sqrt(re * re + im * im) / n, closeTo(0.5, 0.055));

      final level = _tone(end, 700, (_) => 0.3);
      final was = Float32List.fromList(level);
      levelSinging(
        level,
        kicks,
        _sr,
        [(0, end)],
        _beat,
        kickGain: 1,
        over: seven,
      );
      expect(level, was);
    });
  });

  group('a song that swings with the beat', () {
    const end = 32 * _beat;

    /// Its level in the quiet half of a beat, dB under the loud one.
    double swing(Float32List x, double from) {
      var up = 0.0, down = 0.0;
      for (var k = 0; k < 8; k++) {
        final t = from + k * _beat;
        up += math.pow(10, _level(x, t, t + 0.2 * _beat) / 10);
        down += math.pow(10, _level(x, t + 0.5 * _beat, t + 0.7 * _beat) / 10);
      }
      return 10 * math.log(up / down) / math.ln10;
    }

    Float32List song(double by) => _tone(end, 700, (t) {
      final x = 0.5 - 0.5 * math.cos(2 * math.pi * (t / _beat - 0.1));
      return 0.2 * _gain(-by * x);
    });

    test('comes up in its quiet part, by its limit at most', () {
      final x = song(7);
      final was = swing(x, 0);
      final up = steadyBeat(x, _sr, [(0, end)], _beat).single;
      expect(up, closeTo(7 - kBeatSwingDb, 1));
      expect(swing(x, 8 * _beat), closeTo(was - up, 0.7));
      expect(steadyBeat(song(20), _sr, [(0, end)], _beat).single, kBeatLiftMax);
    });

    test('is as it was where it hardly does, and outside of the drops', () {
      final x = song(2.5), was = Float32List.fromList(x);
      expect(steadyBeat(x, _sr, [(0, end)], _beat), [0]);
      expect(x, was);
      final y = song(9), before = Float32List.fromList(y);
      steadyBeat(y, _sr, [(8 * _beat, 24 * _beat)], _beat);
      final from = 2 * (7.9 * _beat * _sr).round();
      final to = 2 * (24.1 * _beat * _sr).round();
      expect(y.sublist(0, from), before.sublist(0, from));
      expect(y.sublist(to), before.sublist(to));
      expect(swing(y, 12 * _beat), lessThan(swing(before, 12 * _beat) - 2));
    });
  });

  group('the kicks of a break', () {
    const bar = 4 * _beat, end = 8 * bar;

    /// The song at .1 and kicks [over] dB over it: the kicks after it, and how
    /// far each bar of them went down.
    (Float32List, Float32List, List<double>) run(
      double over, {
      double sung = 0,
    }) {
      final song = _tone(end, 700, (_) => 0.1);
      final kicks = _tone(end, 900, (_) => 0.1 * _gain(over));
      final music = Float32List.fromList([
        for (var i = 0; i < song.length; i++) song[i] + kicks[i],
      ]);
      final down = kicksUnderSong(
        music,
        kicks,
        _sr,
        [(0, end)],
        bar,
        kickGain: 1,
        under: 4,
        sung: (_) => sung,
      );
      // (The song in it is what it was.)
      for (var i = 0; i < music.length; i += 997) {
        expect(music[i] - kicks[i], closeTo(song[i], 1e-5));
      }
      // (Those that play live go down the same way, from any second on.)
      for (final from in const [0.0, 2.5 * bar]) {
        final live = Float32List.sublistView(
          _tone(end, 900, (_) => 0.1 * _gain(over)),
          2 * (from * _sr).round(),
        );
        turnKicks(live, _sr, down, from: from);
        for (var i = 2 * _sr; i < live.length; i += 997) {
          expect(live[i], closeTo(kicks[2 * (from * _sr).round() + i], 1e-4));
        }
      }
      return (song, kicks, [for (final d in down) d.db]);
    }

    test('stay under the song, a little less far right before a drop', () {
      final (song, kicks, down) = run(6);
      expect(down, hasLength(8));
      double over(int b) =>
          _level(kicks, (b + 0.2) * bar, (b + 0.8) * bar) -
          _level(song, (b + 0.2) * bar, (b + 0.8) * bar);
      for (var b = 0; b < 8; b++) {
        final more = 7 - b < kRunInDb.length ? kRunInDb[7 - b] : 0;
        expect(over(b), closeTo(-4 + more, 0.5), reason: 'bar $b');
      }
      expect(over(7), lessThan(0.5));
    });

    test('further where somebody sings', () {
      final (_, _, plain) = run(6);
      final (_, _, sung) = run(6, sung: 1);
      for (var b = 0; b < 8; b++) {
        expect(sung[b], closeTo(plain[b] - kBreakSungDb, 0.05));
      }
    });

    test('and are left alone where they already do', () {
      final (_, _, down) = run(-9);
      expect(down, isEmpty);
    });
  });

  group('the kicks of a break where', () {
    const bar = 4 * _beat, end = 8 * bar;
    double db(double t, List<double> bars) => bars[(t ~/ bar).clamp(0, 7)];

    List<double> run(List<double> song, {List<KickDown> asked = const []}) {
      final kicks = _tone(end, 900, (_) => 0.2);
      for (final q in asked) {
        for (
          var i = 2 * (q.start * _sr).round();
          i < 2 * (q.end * _sr).round();
          i++
        ) {
          kicks[i] *= _gain(q.db);
        }
      }
      final music = _tone(end, 700, (t) => 0.1 * _gain(db(t, song)));
      for (var i = 0; i < music.length; i++) {
        music[i] += kicks[i];
      }
      final down = kicksUnderSong(
        music,
        kicks,
        _sr,
        [(0, end)],
        bar,
        kickGain: 1,
        under: 4,
        asked: asked,
      );
      return [for (final d in down) d.db];
    }

    const even = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];

    test('the song has a hole are not gone with it', () {
      final whole = run(even);
      final hole = run(const [0, 0, -90, -90, 0, 0, 0, 0]);
      expect(whole[3], closeTo(-10, 0.5));
      for (final b in const [2, 3]) {
        expect(hole[b], closeTo(whole[b] - kBreakFloorDb, 0.5));
      }
      expect(hole[1], closeTo(whole[1], 0.1));
      // However loud they are.
      expect(
        run(const [-20, -20, -20, -90, -90, -20, -20, -20]),
        everyElement(greaterThanOrEqualTo(-kBreakDownMax)),
      );
    });

    test('the user moved them stay moved', () {
      final whole = run(even);
      for (final by in const [-6.0, 5.0]) {
        for (final (a, b) in const [(0.0, end), (2 * bar, 2.5 * bar)]) {
          final now = run(even, asked: [(start: a, end: b, db: by)]);
          for (var i = 0; i < 8; i++) {
            expect(now[i], closeTo(whole[i], 0.1), reason: '$by, bar $i');
          }
        }
      }
    });

    test('there is a drop by now are left alone', () {
      const downs = [
        (start: 0.0, end: 4.0, db: -3.0),
        (start: 4.0, end: 8.0, db: -6.0),
      ];
      expect(downsOutside(downs, const []), downs);
      expect(downsOutside(downs, const [(8, 12)]), downs);
      expect(downsOutside(downs, const [(0, 8)]), isEmpty);
      expect(downsOutside(downs, const [(3, 5)]), const [
        (start: 0.0, end: 3.0, db: -3.0),
        (start: 5.0, end: 8.0, db: -6.0),
      ]);
      expect(downsOutside(downs, const [(1, 2), (6, 9)]), const [
        (start: 0.0, end: 1.0, db: -3.0),
        (start: 2.0, end: 4.0, db: -3.0),
        (start: 4.0, end: 6.0, db: -6.0),
      ]);
    });
  });

  group('a stop of the kicks', () {
    // The song: under kicks, 0.4 s alone, under kicks. It comes up by [by] dB.
    Float32List song(double by) =>
        _tone(4, 700, (t) => t >= 2 && t < 2.4 ? 0.1 * _gain(by) : 0.1);
    const stops = [(under: 0.5, start: 2.0, end: 2.4)];

    test('is no louder than the song has it, by more than a little', () {
      final x = song(7);
      expect(stopRises(x, _sr, stops).single, closeTo(7, 0.3));
      expect(holdStops(x, _sr, stops, const [1]).single, closeTo(-4.5, 0.3));
      expect(
        _level(x, 2.05, 2.35) - _level(x, 1, 1.9),
        closeTo(1 + kStopUpMost, 0.3),
      );
      // Nothing outside of it moved, and it is let in and out.
      final was = song(7);
      for (var i = 0; i < x.length; i++) {
        final t = i ~/ 2 / _sr;
        if ((t < 2 || t > 2.4) && x[i] != was[i]) fail('sample $i moved');
      }
    });

    test('is what it was where the song comes up by itself', () {
      final x = song(7), was = song(7);
      expect(holdStops(x, _sr, stops, const [6]), [0]);
      expect(x, was);
      expect(holdStops(x, _sr, const [], const []), isEmpty);
    });
  });

  group('the beat of a whole song', () {
    const frame = 0.01;

    /// Attacks at [at] in an onset envelope.
    Float64List onsets(Iterable<double> at, double sec) {
      final env = Float64List((sec / frame).ceil());
      for (final t in at) {
        for (var i = 0; i < env.length; i++) {
          final d = (i * frame - t) / 0.012;
          if (d.abs() < 4) env[i] += math.exp(-0.5 * d * d);
        }
      }
      return env;
    }

    test('is moved and stretched onto its attacks', () {
      final song = [for (var i = 0; i < 300; i++) 0.5 + i * 0.46875];
      final env = onsets(song, 142);
      // (Late at first, early at the end.)
      const by = 0.46875 - 0.03 / 299;
      final grid = [for (var i = 0; i < 300; i++) 0.515 + i * by];
      final (first, len) = refitGrid(grid, by, env, frame, 0);
      for (final i in const [0, 150, 299]) {
        expect(first + i * len, closeTo(song[i], 0.004), reason: 'beat $i');
      }
    });

    test('stays where it is right, and a short one as it is', () {
      final song = [for (var i = 0; i < 300; i++) 0.5 + i * 0.4];
      final env = onsets(song, 121);
      final (first, len) = refitGrid(song, 0.4, env, frame, 0);
      expect(first, closeTo(0.5, 0.003));
      expect(len, closeTo(0.4, 0.00003));
      expect(refitGrid(song.sublist(0, 20), 0.4, env, frame, 0), (0.5, 0.4));
    });
  });

  group('songs that begin in the middle of a beat, or were cut together', () {
    const sr = 22050;
    Float32List audio(double by, double cut, double late, int first) {
      final r = math.Random(5);
      final x = Float32List((220 * by * sr).round());
      for (var i = 0; i < x.length; i++) {
        x[i] = 0.004 * (r.nextDouble() - 0.5);
      }
      void hit(double beat, double loud) {
        final at = ((beat - cut) * by * sr).round();
        for (var i = 0; i < 4000; i++) {
          if (at + i < 0 || at + i >= x.length) continue;
          x[at + i] +=
              loud *
              math.exp(-i / 900) *
              (math.sin(2 * math.pi * 60 * i / sr) +
                  (i < 200 ? 0.5 * (r.nextDouble() - 0.5) : 0));
        }
      }

      for (var k = 0; k < 220; k++) {
        hit(k + (k < first || k > 90 && k < 130 ? late : 0), 0.6);
        hit(k + 0.5, 0.2);
      }
      return x;
    }

    test('are read and planned, with every beat inside of them', () {
      for (final (by, cut, late, first) in const [
        (0.48, 0.106, 0.258, 12),
        (0.36, 0.298, 0.336, 29),
        (0.42, 0.18, 0.226, 32),
        (0.40, 0.45, 0.0, 0),
      ]) {
        final a = analyze(audio(by, cut, late, first), sr, evenGrid: true);
        expect(a.beats.first, inInclusiveRange(0, 1.5 * a.beatSec));
        expect(a.beats.last, lessThan(a.duration + a.beatSec));
        for (var i = 1; i < a.beats.length; i++) {
          expect(a.beats[i] - a.beats[i - 1], greaterThan(0.5 * a.beatSec));
        }
        final p = planOf(fresh(kIndustrialStyle), on: a);
        expect(p.hits, isNotEmpty);
        expect(p.hits.every((h) => h.t >= 0), isTrue);
      }
    });
  });

  test('a note rubs beside a tone and half an octave off, in any octave', () {
    // (A tone on A.)
    for (final hz in const [440.0, 880.0]) {
      expect(
        [
          for (var m = 57; m < 69; m++)
            if (rubsWith(m, 0, hz)) m - 57,
        ],
        [1, 2, 6, 10, 11],
      );
    }
    expect(rubsWith(69, 30, 440), isTrue);
    expect(rubsWith(69, 10, 440), isFalse);
  });

  test('every kick that rings has its pitch on the list', () {
    expect(kRingsAt.keys.toSet(), {
      for (final own in ownKicks.values)
        for (final f in own.flavors)
          if (f.rings) f.id,
    });
  });
}
