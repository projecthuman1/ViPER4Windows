// Analysis checks: the tempo family check (2:3, 3:2, 3:4, 4:3 errors), the
// beat lock, the steady-or-tracked choice and the bass analyzer.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

const _sr = 22050;

/// A plain four-on-the-floor: a 55 Hz decaying kick on every beat and a
/// noise hat on every 8th note. [beatTimes] overrides the even grid.
Float32List fourOnTheFloor(
  double bpm, {
  double seconds = 60,
  double offset = 0.3,
  double hat = 0.1,
  List<double>? beatTimes,
  bool hat16 = false,
  double roll = 0,
}) {
  final n = (seconds * _sr).round();
  final x = Float32List(n);
  final rnd = math.Random(11);
  final beat = 60 / bpm;
  final times = beatTimes ?? [for (var t = offset; t < seconds; t += beat) t];
  for (var b = 0; b < times.length; b++) {
    final s0 = (times[b] * _sr).round();
    for (var i = 0; i < 0.2 * _sr && s0 + i < n; i++) {
      final t = i / _sr;
      x[s0 + i] += 0.7 * math.exp(-t * 18) * math.sin(2 * math.pi * 55 * t);
    }
    final gap = b + 1 < times.length ? times[b + 1] - times[b] : beat;
    // A rolling bass: a lower hit on each 16th after the kick.
    for (var q = 1; q < 4 && roll > 0; q++) {
      final r0 = ((times[b] + gap * q / 4) * _sr).round();
      for (var i = 0; i < 0.06 * _sr && r0 + i < n; i++) {
        final t = i / _sr;
        x[r0 + i] += roll * math.exp(-t * 40) * math.sin(2 * math.pi * 55 * t);
      }
    }
    for (final h
        in hat16 ? [0.0, gap / 4, gap / 2, gap * 3 / 4] : [0.0, gap / 2]) {
      final h0 = ((times[b] + h) * _sr).round();
      for (var i = 0; i < 0.04 * _sr && h0 + i < n; i++) {
        x[h0 + i] += hat * math.exp(-i / _sr * 90) * (rnd.nextDouble() * 2 - 1);
      }
    }
  }
  return x;
}

/// Whether [found] is [bpm] or an octave of it (within 2 %).
bool sameFamily(double found, double bpm) =>
    [bpm, bpm / 2, bpm * 2].any((b) => (found - b).abs() <= 0.02 * b);

Analysis _full() => Analysis(
  bpm: 128,
  beats: [for (var i = 0; i < 64; i++) 0.5 + i * 60 / 128],
  downbeat: 1,
  key: const SongKey(7, false, 0.6),
  barDb: List.filled(15, -12.0),
  barLowDb: List.filled(15, -20.0),
  barRoots: List.filled(15, 7),
  duration: 31,
  steady: false,
  tempoDrift: 1.5,
  beatLock: 0.92,
  lockOnHalf: 1.27,
  bassHz: 51.2,
  bassHzQ75: 52.7,
  bassClarity: 0.47,
  barBassClarity: [for (var i = 0; i < 15; i++) i / 20],
  barBassPc: [for (var i = 0; i < 15; i++) (7 + i) % 12],
  barMidDb: [for (var i = 0; i < 15; i++) -20.0 - i],
  barDensity: [for (var i = 0; i < 15; i++) i / 15],
);

void main() {
  group('tempo family', () {
    // Each of these came out at 2/3 of the tempo before the check
    // (77.3, 84.7, 103.3, 110, 114.7).
    for (final bpm in [116.0, 127.0, 155.0, 165.0, 172.0]) {
      test('a plain 4/4 at $bpm BPM keeps its tempo family', () {
        final a = analyze(fourOnTheFloor(bpm), _sr);
        expect(sameFamily(a.bpm, bpm), isTrue, reason: 'found ${a.bpm}');
        expect(a.beatLock, greaterThanOrEqualTo(0.8));
      });
    }

    test('no tempo from 90 to 180 BPM lands on a 2:3 or 3:4 neighbour', () {
      final wrong = <String>[];
      for (final hat in [0.1, 0.25]) {
        for (var bpm = 90.0; bpm <= 180; bpm += 3) {
          final found = analyze(fourOnTheFloor(bpm, hat: hat), _sr).bpm;
          if (!sameFamily(found, bpm)) {
            wrong.add('$bpm (hat $hat) -> ${found.toStringAsFixed(1)}');
          }
        }
      }
      expect(wrong, isEmpty);
    }, timeout: const Timeout(Duration(minutes: 5)));

    // A hit on every 16th fits a beat every 3rd 16th (4:3) as well as the
    // real one; only the real beats sit on the kicks.
    for (final (bpm, hat16, roll) in [
      (128.0, true, 0.0),
      (90.0, true, 0.0),
      (140.0, true, 0.0),
      (145.0, false, 0.3),
      (128.0, true, 0.3),
    ]) {
      test(
        '16th hits at $bpm BPM (hats $hat16, roll $roll) keep the tempo',
        () {
          final found = analyze(
            fourOnTheFloor(bpm, hat: 0.25, hat16: hat16, roll: roll),
            _sr,
          ).bpm;
          expect(sameFamily(found, bpm), isTrue, reason: 'found $found');
        },
      );
    }

    test('a hint skips the check (the user knows best)', () {
      // 110 is a 2:3 error for this song, but a hint keeps it.
      final a = analyze(fourOnTheFloor(165), _sr, bpmHint: 110);
      expect(a.bpm, closeTo(110, 110 * 0.03));
    });

    test('the right tempo is left alone', () {
      final (env, fs, off) = onsetEnvelope(fourOnTheFloor(128), _sr);
      expect(checkTempoFamily(env, fs, off, 128, 60), 128);
    });
  });

  group('beat lock', () {
    test('1 on the true grid, low on a grid a quarter beat off', () {
      const bpm = 128.0, offset = 0.3;
      final (env, fs, off) = onsetEnvelope(
        fourOnTheFloor(bpm, offset: offset),
        _sr,
      );
      const beat = 60 / bpm;
      final grid = [for (var t = offset; t < 60; t += beat) t];
      expect(beatLock(grid, beat, env, fs, off), 1.0);
      final beside = [for (final t in grid) t + beat / 4];
      expect(beatLock(beside, beat, env, fs, off), lessThan(0.5));
      // The hats hit on the off-beats too, but softer than kick + hat.
      expect(lockOnHalf(grid, env, fs, off), greaterThan(1.2));
    });

    test('no windows with a clear rhythm: 0, not a division by zero', () {
      final env = Float64List(5000);
      final beats = [for (var t = 0.0; t < 50; t += 0.5) t];
      expect(beatLockCounts(beats, 0.5, env, 0.0116, 0.03), (0, 0));
      expect(beatLock(beats, 0.5, env, 0.0116, 0.03), 0);
    });

    test('analyze stores the lock of its final beats', () {
      final a = analyze(fourOnTheFloor(140), _sr);
      expect(a.beatLock, greaterThanOrEqualTo(0.9));
      expect(a.lockOnHalf, greaterThan(1));
    });
  });

  group('steady or tracked', () {
    test('a song nudged by a fifth of a beat half way follows the hits', () {
      // 124 BPM; from 30 s on everything comes 95 ms later (two parts
      // glued together). No single grid fits both halves.
      const bpm = 124.0, beat = 60 / bpm;
      final times = [
        for (var t = 0.3; t < 60; t += beat) t < 30 ? t : t + 0.095,
      ];
      final a = analyze(fourOnTheFloor(bpm, beatTimes: times), _sr);
      expect(a.steady, isFalse);
      final off = [
        for (final t in a.beats.where((v) => v > 2 && v < 58))
          times.map((s) => (t - s).abs()).reduce(math.min),
      ];
      // The beat smoothing (+-4 beats) spreads the nudge over the beats
      // around it; everywhere else the beats sit on the hits.
      expect(off.where((d) => d > 0.015).length, lessThanOrEqualTo(8));
      expect(off.reduce(math.max), lessThan(0.1));
    });

    test('a song on an exact grid keeps the grid', () {
      final a = analyze(fourOnTheFloor(124), _sr);
      expect(a.steady, isTrue);
    });
  });

  group('bass', () {
    /// A sine bass playing [notes] (MIDI) one bar each, over a kick track.
    Float32List bassline(List<int> notes, {double noise = 0}) {
      const bpm = 120.0, beat = 0.5, offset = 0.3;
      final x = fourOnTheFloor(bpm, seconds: 48, offset: offset);
      final rnd = math.Random(5);
      var lp = 0.0;
      for (var i = 0; i < x.length; i++) {
        final t = i / _sr;
        final bar = ((t - offset) / (4 * beat)).floor();
        if (bar >= 0) {
          final midi = notes[bar % notes.length];
          final hz = 440 * math.pow(2, (midi - 69) / 12);
          x[i] += 0.25 * math.sin(2 * math.pi * hz * t);
        }
        if (noise > 0) {
          lp += 0.02 * (rnd.nextDouble() * 2 - 1 - lp);
          x[i] += noise * lp;
        }
      }
      return x;
    }

    test('a clear bassline: its notes per bar, its frequency, clear', () {
      // A1 (55 Hz), D2, E2, A1.
      final a = analyze(bassline(const [33, 38, 40, 33]), _sr);
      expect(a.bassClarity, greaterThanOrEqualTo(0.35));
      expect(a.bassHz, inInclusiveRange(50, 90));
      expect(a.bassHzQ75, greaterThanOrEqualTo(a.bassHz));
      expect(a.barBassPc.length, a.bars);
      expect(a.barBassClarity.length, a.bars);
      // The bars follow A D E A (pitch classes 9 2 4 9).
      final first = a.barStart(0);
      var right = 0;
      for (var b = 0; b < a.bars; b++) {
        final bar = ((a.barStart(b) - 0.3) / 2).round();
        if (bar < 0) continue;
        const pcs = [9, 2, 4, 9];
        if (a.barBassPc[b] == pcs[bar % 4]) right++;
      }
      expect(right / a.bars, greaterThan(0.8), reason: 'first $first');
    });

    test('a low end of rumbling noise is not a clear bass', () {
      final x = fourOnTheFloor(120, seconds: 48);
      final rnd = math.Random(9);
      var l1 = 0.0, l2 = 0.0;
      for (var i = 0; i < x.length; i++) {
        l1 += 0.03 * (rnd.nextDouble() * 2 - 1 - l1);
        l2 += 0.03 * (l1 - l2);
        x[i] += 6 * l2;
      }
      final a = analyze(x, _sr);
      expect(a.bassClarity, lessThan(0.35));
    });
  });

  test('the mid band and how busy: a chorus over a bass that plays on', () {
    // Kick, hats and a 55 Hz bass all the way; chords (220-660 Hz) and a
    // busy 16th hat only in bars 8-15.
    const bpm = 120.0, offset = 0.3;
    final x = fourOnTheFloor(bpm, seconds: 48, offset: offset);
    final rnd = math.Random(3);
    for (var i = 0; i < x.length; i++) {
      final t = i / _sr;
      final bar = ((t - offset) / 2).floor();
      x[i] += 0.25 * math.sin(2 * math.pi * 55 * t);
      if (bar >= 8 && bar < 16) {
        for (final hz in const [220.0, 277.2, 329.6, 440.0, 659.3]) {
          x[i] += 0.06 * math.sin(2 * math.pi * hz * t);
        }
        final s = ((t - offset) / 0.125) % 1;
        if (s < 0.08) x[i] += 0.08 * (rnd.nextDouble() * 2 - 1);
      }
    }
    final a = analyze(x, _sr);
    expect(a.barMidDb, hasLength(a.bars));
    expect(a.barDensity, hasLength(a.bars));
    double mean(List<double> v, bool Function(int) pick) {
      var s = 0.0, n = 0;
      for (var b = 0; b < a.bars; b++) {
        final bar = ((a.barStart(b) - offset) / 2).round();
        if (!pick(bar)) continue;
        s += v[b];
        n++;
      }
      return s / n;
    }

    bool chorus(int bar) => bar >= 8 && bar < 16;
    bool verse(int bar) => bar >= 1 && bar < 7 || bar >= 17 && bar < 22;
    expect(mean(a.barMidDb, chorus), greaterThan(mean(a.barMidDb, verse) + 6));
    expect(
      (mean(a.barLowDb, chorus) - mean(a.barLowDb, verse)).abs(),
      lessThan(1.5),
      reason: 'the low end stays',
    );
    expect(mean(a.barDensity, chorus), greaterThan(mean(a.barDensity, verse)));
    expect(a.barDensity, everyElement(inInclusiveRange(0.0, 1.0)));
    // The chorus scores above the verse.
    final sc = blockScores(a);
    expect(sc[3], greaterThan(sc[1]));
  });

  group('analysis copies', () {
    test('JSON round trip keeps every new field', () {
      final a = _full();
      final b = Analysis.fromJson(jsonDecode(jsonEncode(a.toJson())) as Map);
      expect(b.beatLock, a.beatLock);
      expect(b.lockOnHalf, a.lockOnHalf);
      expect(b.bassHz, a.bassHz);
      expect(b.bassHzQ75, a.bassHzQ75);
      expect(b.bassClarity, a.bassClarity);
      expect(b.barBassClarity, a.barBassClarity);
      expect(b.barMidDb, a.barMidDb);
      expect(b.barDensity, a.barDensity);
      expect(b.barBassPc, a.barBassPc);
      expect(b.steady, a.steady);
      expect(b.toJson(), a.toJson());
    });

    test('older results without the new fields read as not measured', () {
      final j = _full().toJson()
        ..removeWhere(
          (k, _) => const [
            'beatLock',
            'lockOnHalf',
            'bassHz',
            'bassHzQ75',
            'bassClarity',
            'barBassClarity',
            'barBassPc',
            'barMidDb',
            'barDensity',
          ].contains(k),
        );
      final b = Analysis.fromJson(j);
      expect(b.beatLock, 0);
      expect(b.bassHz, 0);
      expect(b.barBassPc, isEmpty);
      expect(b.barBassClarity, isEmpty);
      expect(b.barMidDb, isEmpty);
      expect(b.barDensity, isEmpty);
    });

    test('shifted keeps the lock and the bass', () {
      final a = _full();
      final b = a.shifted(0.02);
      expect(b.beats.first, closeTo(a.beats.first + 0.02, 1e-12));
      expect(b.beatLock, a.beatLock);
      expect(b.lockOnHalf, a.lockOnHalf);
      expect(b.bassHz, a.bassHz);
      expect(b.bassClarity, a.bassClarity);
      expect(b.barBassPc, a.barBassPc);
      expect(b.barBassClarity, a.barBassClarity);
    });

    test('scaled: pitch-kept speed keeps the bass, semitones move it', () {
      final a = _full();
      // atempo keeps the pitch: only the timing changes.
      final kept = a.scaled(1.25);
      expect(kept.bassHz, a.bassHz);
      expect(kept.barBassPc, a.barBassPc);
      expect(kept.beatLock, a.beatLock);
      expect(kept.lockOnHalf, a.lockOnHalf);
      expect(kept.bassClarity, a.bassClarity);
      // Two semitones up.
      final up = a.scaled(1.25, semitones: 2);
      expect(up.bassHz, closeTo(a.bassHz * math.pow(2, 2 / 12), 1e-9));
      expect(up.bassHzQ75, closeTo(a.bassHzQ75 * math.pow(2, 2 / 12), 1e-9));
      expect(up.barBassPc, [for (final p in a.barBassPc) (p + 2) % 12]);
      expect(up.barRoots, [for (final p in a.barRoots) (p + 2) % 12]);
      // Down wraps around too.
      final down = a.scaled(0.9, semitones: -3);
      expect(down.barBassPc, [for (final p in a.barBassPc) (p + 9) % 12]);
      // Pitch moving with the speed: the exact ratio, not the rounded
      // semitones.
      final sped = a.scaled(1.3, semitones: 5, pitchRatio: 1.3);
      expect(sped.bassHz, closeTo(a.bassHz * 1.3, 1e-9));
      expect(sped.barBassPc, [for (final p in a.barBassPc) (p + 5) % 12]);
    });
  });
}
