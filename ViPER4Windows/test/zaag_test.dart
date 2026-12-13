import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

/// A synthetic pop-style loop: kick on every beat, snare on 2 and 4, a bass
/// note and a chord per bar. [chords] are root pitch classes with minor flags.
Float32List synthSong({
  required double bpm,
  required double offset,
  required int sr,
  required double seconds,
  required List<(int, bool)> chords,
  double Function(int bar)? barGain,
}) {
  final n = (seconds * sr).round();
  final x = Float32List(n);
  final beat = 60 / bpm;
  final rnd = math.Random(7);
  double hz(int midi) => 440 * math.pow(2, (midi - 69) / 12).toDouble();
  for (var b = 0; ; b++) {
    final t0 = offset + b * beat;
    if (t0 >= seconds) break;
    final bar = b ~/ 4;
    final g = barGain?.call(bar) ?? 1.0;
    final s0 = (t0 * sr).round();
    // Kick: pitch-dropping sine, 150 ms.
    for (var i = 0; i < (0.15 * sr) && s0 + i < n; i++) {
      final t = i / sr;
      final f = 50 + 120 * math.exp(-t * 40);
      x[s0 + i] += (0.6 * g * math.exp(-t * 25) * math.sin(2 * math.pi * f * t))
          .toDouble();
    }
    if (b % 4 == 1 || b % 4 == 3) {
      for (var i = 0; i < (0.1 * sr) && s0 + i < n; i++) {
        x[s0 + i] +=
            (0.25 * g * math.exp(-i / sr * 35) * (rnd.nextDouble() * 2 - 1))
                .toDouble();
      }
    }
    if (b % 4 == 0) {
      final (root, minor) = chords[bar % chords.length];
      final notes = [
        36 + root, // bass
        60 + root,
        60 + root + (minor ? 3 : 4),
        60 + root + 7,
      ];
      final len = (4 * beat * sr).round();
      for (var i = 0; i < len && s0 + i < n; i++) {
        final t = i / sr;
        final env = math.min(1, t / 0.01) * math.exp(-t * 0.6);
        var v = 0.0;
        for (var k = 0; k < notes.length; k++) {
          v += (k == 0 ? 0.3 : 0.08) * math.sin(2 * math.pi * hz(notes[k]) * t);
        }
        x[s0 + i] += (g * env * v).toDouble();
      }
    }
  }
  return x;
}

void main() {
  serviceJobTests();
  group('analysis', () {
    const sr = 22050;
    for (final (bpm, offset) in [
      (128.0, 0.37),
      (100.0, 0.81),
      (95.0, 0.12),
      (150.0, 0.5),
    ]) {
      test('finds $bpm BPM, the beat phase, the bar and the key', () {
        // A minor: Am Dm E Am.
        final x = synthSong(
          bpm: bpm,
          offset: offset,
          sr: sr,
          seconds: 40,
          chords: const [(9, true), (2, true), (4, false), (9, true)],
        );
        final a = analyze(x, sr);
        expect(a.bpm, closeTo(bpm, bpm * 0.004), reason: 'tempo');
        final beat = 60 / bpm;
        // Every detected beat lies on a true beat (within 20 ms).
        var worst = 0.0;
        for (final t in a.beats) {
          final k = ((t - offset) / beat).round();
          worst = math.max(worst, (t - (offset + k * beat)).abs());
        }
        expect(worst, lessThan(0.008), reason: 'beat phase');
        // Downbeat: chords start at offset + 4k beats.
        final d = a.beats[a.downbeat];
        final k = ((d - offset) / beat).round();
        expect(k % 4, 0, reason: 'downbeat');
        expect(a.key.toString(), 'Am', reason: 'key');
        // Chord roots per bar follow Am Dm E Am.
        const roots = [9, 2, 4, 9];
        final m = ((a.beats[a.downbeat] - offset) / beat / 4).round();
        var hits = 0;
        for (var b = 0; b < a.barRoots.length; b++) {
          if (a.barRoots[b] == roots[(m + b) % 4]) hits++;
        }
        expect(
          hits / a.barRoots.length,
          greaterThan(0.85),
          reason: 'roots ${a.barRoots}',
        );
      });
    }

    test('follows a drifting tempo (118 -> 126 BPM, like a live band)', () {
      const sr = 22050;
      // Beat times with a smooth tempo ramp.
      final times = <double>[];
      var t = 0.4;
      while (t < 45) {
        times.add(t);
        final bpm = 118 + 8 * (t / 45);
        t += 60 / bpm;
      }
      final x = Float32List((46 * sr).round());
      final rnd = math.Random(3);
      for (var b = 0; b < times.length; b++) {
        final s0 = (times[b] * sr).round();
        for (var i = 0; i < 0.15 * sr && s0 + i < x.length; i++) {
          final tt = i / sr;
          final f = 50 + 120 * math.exp(-tt * 40);
          x[s0 +
              i] += (0.6 * math.exp(-tt * 25) * math.sin(2 * math.pi * f * tt))
              .toDouble();
          if (b.isOdd) {
            x[s0 + i] += (0.2 * math.exp(-tt * 35) * (rnd.nextDouble() * 2 - 1))
                .toDouble();
          }
        }
      }
      final a = analyze(x, sr);
      expect(a.steady, isFalse, reason: 'drift ${a.tempoDrift}');
      var worst = 0.0;
      for (final bt in a.beats.where((v) => v > 2 && v < 43)) {
        var d = double.infinity;
        for (final tt in times) {
          d = math.min(d, (bt - tt).abs());
        }
        worst = math.max(worst, d);
      }
      expect(worst, lessThan(0.012));
    });
    test('key: a major song', () {
      // G major: G C D G.
      final x = synthSong(
        bpm: 120,
        offset: 0.2,
        sr: sr,
        seconds: 30,
        chords: const [(7, false), (0, false), (2, false), (7, false)],
      );
      expect(analyze(x, sr).key.toString(), 'G');
    });
  });

  group('tempo plan', () {
    test('pop songs are sped up to the target, slow ones go double time', () {
      // Kick tempos within the range (+-6 % by default) count as the target.
      final p128 = chooseTempo(128, 160, minBpm: 150, maxBpm: 200);
      expect(p128.kicksPerBeat, 1);
      expect(p128.kickBpm(128), closeTo(160, 0.01));
      final p100 = chooseTempo(100, 200);
      expect(p100.kicksPerBeat, 2);
      expect(p100.speed, 1);
      final p90 = chooseTempo(90, 200);
      expect(p90.kicksPerBeat, 2);
      expect(p90.speed, greaterThan(1));
      expect(p90.kickBpm(90), inInclusiveRange(188, 212));
      final p170 = chooseTempo(170, 200);
      expect(p170.kicksPerBeat, 1);
      expect(p170.speed, greaterThan(1));
      expect(p170.kickBpm(170), inInclusiveRange(188, 212));
    });
    test('feel: keep, half-time and full speed', () {
      expect(chooseTempo(128, 200, feel: TempoFeel.keep).speed, 1);
      expect(chooseTempo(90, 200, feel: TempoFeel.keep).kicksPerBeat, 2);
      expect(chooseTempo(160, 200, feel: TempoFeel.keep).kicksPerBeat, 1);
      final half = chooseTempo(128, 200, feel: TempoFeel.half);
      expect(half.kicksPerBeat, 2);
      expect(half.speed, lessThan(1));
      expect(half.kickBpm(128), inInclusiveRange(188, 212));
      final full = chooseTempo(124, 200, feel: TempoFeel.full);
      expect(full.kicksPerBeat, 1);
      expect(full.speed, closeTo(200 / 124, 1e-9));
    });
  });

  group('kicks', () {
    test('key from the file name', () {
      expect(keyFromName('KICK - False G 170'), 7);
      expect(keyFromName('OPS_YTFREE2_ZAAG_KICK_1_E_160'), 4);
      expect(keyFromName('Uptempo Kick 10 D# 200'), 3);
      expect(keyFromName('THE TUTORIAL KICK F 200'), 5);
      expect(keyFromName('Srm_ - Init - _260115191553_F#2'), null);
      expect(keyFromName('KICK - Bb 160'), 10);
      expect(keyFromName('kick'), null);
    });
    test('tuning takes the shortest way', () {
      expect(tuneSemitones(7, 9), 2); // G -> A
      expect(tuneSemitones(9, 7), -2);
      expect(tuneSemitones(0, 6), -6);
      expect(tuneSemitones(0, 5), 5);
      expect(tuneSemitones(4, 4), 0);
    });
    test('tail pitch is detected', () {
      const sr = 44100;
      final f = 440 * math.pow(2, (40 - 69) / 12); // E2
      final x = Float32List(sr * 2);
      for (var i = 0; i < sr; i++) {
        final v = 0.8 * math.sin(2 * math.pi * f * i / sr);
        x[2 * i] = v;
        x[2 * i + 1] = v;
      }
      expect(detectKickKey(x, sr), 4);
    });
    test('re-pitching up shortens the kick by the ratio', () {
      final x = Float32List(2000 * 2);
      for (var i = 0; i < 2000; i++) {
        x[2 * i] = x[2 * i + 1] = math.sin(i / 10);
      }
      final y = prepareKick(x, 12.0);
      expect(y.length ~/ 2, closeTo(1000, 2));
    });
  });

  group('plan', () {
    Analysis fake(List<double> barDb, {double bpm = 200}) {
      final beat = 60 / bpm;
      final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * beat];
      return Analysis(
        bpm: bpm,
        beats: beats,
        downbeat: 0,
        key: const SongKey(9, true, 0.8),
        barDb: barDb,
        duration: beats.last,
      );
    }

    // intro 8 bars quiet, drop 16 loud, break 8 quiet, drop 16 loud.
    final bars = [
      ...List.filled(8, -30.0),
      ...List.filled(16, -12.0),
      ...List.filled(8, -26.0),
      ...List.filled(16, -12.0),
    ];

    test('variation: riffs, groove switches, sweeps; subtle stays plain', () {
      final a = fake(bars);
      final lively = planKicks(
        a,
        1,
        ZaagOptions(
          fills: Fills.off,
          structure: Structure.off,
          pauses: Pauses.off,
        ),
      );
      final inDrop2 = lively.hits.where(
        (h) => h.t >= a.barStart(32) && h.t < a.barStart(48),
      );
      // Riffs: some kicks jump to the fifth / octave.
      expect(inDrop2.where((h) => h.rise != 0).length, greaterThan(4));
      // Groove switch: bars 8-15 of a part use double kicks (5 a bar).
      int count(int bar) => lively.hits
          .where((h) => h.t >= a.barStart(bar) && h.t < a.barStart(bar + 1))
          .length;
      expect(count(32 + 2), 4);
      expect(count(32 + 10), 5);
      // Filter build into drop 2, ending just before the drop.
      expect(lively.sweeps.length, 2);
      expect(lively.sweeps.last.end, lessThan(a.barStart(32)));

      final subtle = planKicks(
        a,
        1,
        ZaagOptions(
          fills: Fills.off,
          variation: Variation.subtle,
          structure: Structure.off,
          pauses: Pauses.off,
        ),
      );
      expect(subtle.sweeps, isEmpty);
      int riffs(ZaagPlan p) =>
          p.hits.where((h) => h.t >= a.barStart(8) && h.rise > 0).length;
      expect(riffs(subtle), lessThan(riffs(lively) ~/ 2));
    });

    test('vocals: the voice range rises against the kicks', () {
      final a = fake(bars);
      const sr = 8000;
      final n = (a.duration * sr).round();
      double run(double vocalDb) {
        final o = ZaagOptions(
          vocalDb: vocalDb,
          fills: Fills.off,
          structure: Structure.off,
          pauses: Pauses.off,
        );
        final plan = planKicks(a, 1, o);
        final music = Float32List(n * 2);
        final rnd = math.Random(3);
        for (var i = 0; i < n; i++) {
          // A "voice" at 1 kHz over noise.
          final v =
              0.2 * math.sin(2 * math.pi * 1000 * i / sr) +
              0.1 * (rnd.nextDouble() * 2 - 1);
          music[2 * i] = music[2 * i + 1] = v;
        }
        final kick = Float32List(sr);
        for (var i = 0; i < sr ~/ 2; i++) {
          // A distorted kick: 60 Hz plus a bright edge.
          final v =
              math.exp(-6 * i / sr) *
              (math.sin(2 * math.pi * 60 * i / sr) +
                  0.3 * math.sin(2 * math.pi * 2500 * i / sr));
          kick[2 * i] = kick[2 * i + 1] = v;
        }
        return renderZaag(music, sr, plan, (_) => kick, o).vocalVsKickDb;
      }

      final off = run(0);
      final on = run(6);
      expect(on - off, greaterThan(6), reason: 'off $off, +6 dB: $on');
    });

    test('style mix: parts take turns, each with its own kick tempo', () {
      // Song at 100 BPM: the main style doubles it (200), the mixed-in
      // slow style keeps one kick per beat and uses its own pattern.
      final a = fake(bars, bpm: 100);
      final main = ZaagOptions(
        fills: Fills.off,
        builds: false,
        structure: Structure.off,
        pauses: Pauses.off,
      );
      final slow = ZaagOptions(
        targetBpm: 105,
        fills: Fills.off,
        builds: false,
        pattern: KickPattern.halfTime,
        kickDb: -6,
      );
      final plan = planKicks(
        a,
        2,
        main,
        mix: [slow],
        banks: 2,
        otherBanks: {KickKind.slow: 1},
      );
      int count(int bar) => plan.hits
          .where((h) => h.t >= a.barStart(bar) && h.t < a.barStart(bar + 1))
          .length;
      expect(count(12), 8, reason: 'part 1: 8 kicks a bar');
      expect(count(36), 2, reason: 'part 2: half-time, 2 kicks a bar');
      final quiet = plan.hits.firstWhere((h) => h.t >= a.barStart(36));
      expect(quiet.gain, closeTo(0.5, 0.01), reason: '-6 dB');
      // The slow part plays the slow kick (bank 2, after the 2 main ones).
      expect(quiet.bank, 2);
      // ... and its pool starts there (the bank sub balance keeps to it).
      expect(plan.poolStarts, [2]);
      expect(
        plan.hits.where((h) => h.t < a.barStart(28)).every((h) => h.bank < 2),
        isTrue,
      );
    });

    test('kick patterns place kicks on their 16ths', () {
      final a = fake(bars);
      for (final p in KickPattern.values) {
        final o = ZaagOptions(
          fills: Fills.off,
          builds: false,
          pattern: p,
          structure: Structure.off,
          pauses: Pauses.off,
        );
        final plan = planKicks(a, 1, o);
        // Bar 10 sits inside the first drop.
        final t0 = a.barStart(10);
        final got = [
          for (final h in plan.hits)
            if (h.t >= t0 - 1e-6 && h.t < a.barStart(11) - 1e-6)
              ((h.t - t0) / (a.beatSec / 4)).round(),
        ];
        expect(got, p.sixteenths, reason: p.name);
      }
    });

    test('endings: last kick rings alone, tape stop trims, fade keeps all', () {
      final a = fake(bars);
      const sr = 8000;
      for (final e in Ending.values) {
        final o = ZaagOptions(
          ending: e,
          structure: Structure.off,
          pauses: Pauses.off,
        );
        final plan = planKicks(a, 1, o);
        // A 440 Hz tone for the song, a decaying 60 Hz tone for the kick.
        final n = (a.duration * sr).round();
        final music = Float32List(n * 2);
        for (var i = 0; i < n; i++) {
          music[2 * i] = music[2 * i + 1] =
              0.3 * math.sin(2 * math.pi * 440 * i / sr);
        }
        final kick = Float32List(sr * 2);
        for (var i = 0; i < sr; i++) {
          kick[2 * i] = kick[2 * i + 1] =
              math.exp(-3 * i / sr) * math.sin(2 * math.pi * 60 * i / sr);
        }
        final stats = renderZaag(music, sr, plan, (_) => kick, o);
        switch (e) {
          case Ending.natural || Ending.fade:
            expect(plan.endTime, isNull, reason: e.name);
            expect(stats.frames, music.length ~/ 2, reason: e.name);
          case Ending.lastKick:
            final end = plan.endTime!;
            // The song ends right at bar 48, so the last kick goes on 47.
            expect(end, closeTo(a.barStart(47), 1e-6));
            expect(plan.hits.last.t, closeTo(end, 1e-9));
            expect(plan.hits.last.maxLen, greaterThan(0.9));
            // 50 ms after the cut the last kick still rings.
            final i0 = ((end + 0.03) * sr).round();
            var mx = 0.0;
            for (var i = i0; i < i0 + sr ~/ 20; i++) {
              mx = math.max(mx, music[2 * i].abs());
            }
            expect(mx, greaterThan(0.05));
            expect(stats.frames, lessThanOrEqualTo(((end + 4) * sr).round()));
            // The song fades out under it over a bar (like a fader), never
            // stopping dead: its 440 Hz, 20 ms at a time.
            double tone(double t) {
              var s = 0.0, c = 0.0;
              final i0 = (t * sr).round(), n = (0.02 * sr).round();
              for (var i = i0; i < i0 + n; i++) {
                final w = 2 * math.pi * 440 * i / sr;
                s += music[2 * i] * math.sin(w);
                c += music[2 * i] * math.cos(w);
              }
              return 2 * math.sqrt(s * s + c * c) / n;
            }

            final bar = 4 * a.beatSec;
            // (Against a quarter of the way in: the kick's duck has let go.)
            final q = tone(end + 0.25 * bar - 0.01);
            expect(q, greaterThan(0.01));
            for (final (u, want) in [
              (0.5, 0.25 / 0.5625),
              (0.75, 0.0625 / 0.5625),
            ]) {
              expect(
                tone(end + u * bar - 0.01) / q,
                closeTo(want, 0.05),
                reason: '$u',
              );
            }
            expect(tone(end + bar - 0.025), lessThan(q * 0.01));
            // Kept to the end of the fade (here the end of the song).
            expect(
              stats.frames,
              greaterThanOrEqualTo(((end + bar) * sr).round() - 2),
            );
          case Ending.tapeStop:
            final end = plan.endTime!;
            expect(plan.hits.every((h) => h.t < end), isTrue);
            expect(stats.frames, closeTo(end * sr, 2));
        }
      }
    });

    test('last kick: the high-pass stays on under the fade, so the song\'s '
        'own bass does not come back under the ring', () {
      final a = fake(bars);
      const sr = 8000;
      final o = ZaagOptions(
        ending: Ending.lastKick,
        structure: Structure.off,
        pauses: Pauses.off,
      );
      final plan = planKicks(a, 1, o);
      final end = plan.endTime!;
      // The song: an 80 Hz bass and a 440 Hz top, as loud; a silent kick
      // (only the music is measured).
      final n = (a.duration * sr).round();
      final music = Float32List(n * 2);
      for (var i = 0; i < n; i++) {
        music[2 * i] = music[2 * i + 1] =
            0.3 * math.sin(2 * math.pi * 80 * i / sr) +
            0.3 * math.sin(2 * math.pi * 440 * i / sr);
      }
      renderZaag(music, sr, plan, (_) => Float32List(sr * 2), o);
      double tone(double hz, double t) {
        var s = 0.0, c = 0.0;
        final i0 = (t * sr).round(), m = (0.05 * sr).round();
        for (var i = i0; i < i0 + m; i++) {
          final w = 2 * math.pi * hz * i / sr;
          s += music[2 * i] * math.sin(w);
          c += music[2 * i] * math.cos(w);
        }
        return 2 * math.sqrt(s * s + c * c) / m;
      }

      // A quarter and half a bar into the fade (the last hit's duck has
      // let go): the bass stays as far under the top as the high-pass
      // under the kicks keeps it (150 Hz: about -11 dB at 80 Hz), where it
      // came back to the top's level before.
      final bar = 4 * a.beatSec;
      for (final u in const [0.25, 0.5]) {
        final top = tone(440, end + u * bar);
        expect(top, greaterThan(0.01), reason: '$u');
        expect(tone(80, end + u * bar) / top, lessThan(0.4), reason: '$u');
      }
    });

    test('kicks only in the drops, with a roll and a stop before drop 2', () {
      final a = fake(bars);
      final plan = planKicks(
        a,
        1,
        ZaagOptions(
          variation: Variation.subtle,
          structure: Structure.off,
          pauses: Pauses.off,
        ),
      );
      expect(plan.kickSections.length, 2);
      expect(plan.kickSections[0].start, closeTo(a.barStart(8), 1e-9));
      expect(plan.kickSections[1].start, closeTo(a.barStart(32), 1e-9));
      expect(plan.dropTimes, [
        closeTo(a.barStart(8), 1e-9),
        closeTo(a.barStart(32), 1e-9),
      ]);
      // Straight kicks on every beat inside the drops (bar 15, the end of
      // the first phrase, may play a fill).
      final inDrop = plan.hits.where(
        (h) =>
            h.t >= a.barStart(8) &&
            h.t < a.barStart(24) &&
            (h.t < a.barStart(15) || h.t >= a.barStart(16)),
      );
      expect(inDrop.length, 60);
      // No kicks in the quiet parts apart from the rolls (last 2 bars).
      final breakHits = plan.hits.where(
        (h) => h.t >= a.barStart(24) && h.t < a.barStart(32),
      );
      expect(breakHits.every((h) => h.t >= a.barStart(30)), isTrue);
      // Nothing in the half beat before a drop (the stop).
      final stop = plan.hits.where(
        (h) => h.t > a.barStart(32) - a.beatSec * 0.5 && h.t < a.barStart(32),
      );
      expect(stop, isEmpty);
    });

    test('"Whole song" fills the break too', () {
      final plan = planKicks(
        fake(bars),
        1,
        ZaagOptions(
          amount: KickAmount.whole,
          structure: Structure.off,
          pauses: Pauses.off,
        ),
      );
      expect(plan.kickSections.length, 1);
    });

    test('render: kicks on the grid, music ducked, no clipping', () {
      const sr = 44100;
      final a = fake(bars);
      final frames = (a.duration * sr).round();
      final music = Float32List(frames * 2);
      final rnd = math.Random(1);
      for (var i = 0; i < frames; i++) {
        final t = i / sr;
        final bar = (t / (4 * a.beatSec)).floor().clamp(0, bars.length - 1);
        final g = math.pow(10, bars[bar] / 20) * 1.7;
        final v = g * (rnd.nextDouble() * 2 - 1);
        music[2 * i] = v.toDouble();
        music[2 * i + 1] = v.toDouble();
      }
      final kick = Float32List((0.5 * sr).round() * 2);
      for (var i = 0; i < kick.length ~/ 2; i++) {
        final t = i / sr;
        final v = math.exp(-t * 6) * math.sin(2 * math.pi * 55 * t);
        kick[2 * i] = v;
        kick[2 * i + 1] = v;
      }
      final o = ZaagOptions();
      final plan = planKicks(a, 1, o);
      final stats = renderZaag(music, sr, plan, (_) => kick, o);
      expect(stats.outPeak, lessThanOrEqualTo(0.8411));
      // About -9 dBFS, less what the master gives up so the limiter does
      // not flatten the hits (see RenderStats.masterTrimDb).
      expect(stats.outRmsDb, closeTo(-9 + stats.masterTrimDb, 1.5));
    });

    // ------------------------------------------------------ structure
    String pattern(List<bool> on) => [for (final b in on) b ? '#' : '.'].join();
    List<bool> allOn(int n) => List.filled(n, true);

    test('structure: intro, drops of at most 8 blocks, breaks, outro', () {
      final flat = List.filled(24, 0.0);
      final built = StructureShape.of(ZaagOptions(), 0.3);
      final r = arrangeBlocks(allOn(24), flat, built);
      expect(pattern(r.on), '....########....######..');
      expect(r.introForced, isTrue);
      final tight = StructureShape.of(
        ZaagOptions(structure: Structure.tight, amount: KickAmount.whole),
        0.3,
      );
      expect(
        pattern(arrangeBlocks(allOn(24), flat, tight).on),
        '....####..####..######..',
      );
      // Too short to arrange: unchanged.
      final short = arrangeBlocks(allOn(7), List.filled(7, 0.0), built);
      expect(pattern(short.on), '#######');
      expect(short.introForced, isFalse);
      // The break lands on the quieter blocks.
      final dip = [for (var i = 0; i < 24; i++) i >= 8 && i < 12 ? -6.0 : 0.0];
      expect(
        pattern(arrangeBlocks(allOn(24), dip, built).on),
        '....####....####..####..',
      );
      // "Whole song" gives the song's own breakdowns back.
      final pop = [
        ...List.filled(2, -36.0),
        for (var k = 0; k < 3; k++) ...[
          ...List.filled(4, -30.0),
          ...List.filled(4, -24.0),
        ],
        ...List.filled(2, -30.0),
      ];
      final whole = StructureShape.of(
        ZaagOptions(amount: KickAmount.whole),
        0.3,
      );
      final wholeOn = chooseKickBlocks(pop, KickAmount.whole);
      expect(
        pattern(arrangeBlocks(wholeOn, pop, whole).on),
        '..########....####....####..',
      );
      // Never everything off.
      for (var n = 8; n <= 60; n++) {
        final o = arrangeBlocks(allOn(n), List.filled(n, 0.0), built).on;
        expect(o.contains(true), isTrue, reason: 'n=$n');
      }
    });

    final flatBars = List.filled(96, -12.0);
    test('structure: quiet intro, roll into the drop, gaps and stops', () {
      final a = fake(flatBars);
      final plan = planKicks(a, 1, ZaagOptions());
      final s = plan.kickSections;
      expect(s.length, 2);
      expect(s[0].start, closeTo(a.barStart(16), 1e-6));
      expect(s[0].end, closeTo(a.barStart(48), 1e-6));
      expect(s[1].start, closeTo(a.barStart(64), 1e-6));
      expect(s[1].end, closeTo(a.barStart(88), 1e-6));
      expect(plan.dropTimes.length, 2);
      // The intro is the song alone; the roll fills its second half (and
      // the gap after the roll reaches half a bar further back).
      expect(plan.hits.first.t, greaterThanOrEqualTo(a.barStart(7) - 1e-6));
      final roll = plan.hits.where((h) => h.t < a.barStart(16)).toList();
      int count(int bar) => plan.hits
          .where((h) => h.t >= a.barStart(bar) && h.t < a.barStart(bar + 1))
          .length;
      // Out of the quiet intro it eases in: half notes, then quarters, 8ths,
      // 16ths.
      expect(count(8), 2, reason: 'halves');
      expect(count(10), 4, reason: 'quarters');
      expect(count(12), 8, reason: '8ths');
      expect(count(14), 16, reason: '16ths');
      double openHz(KickHit h) => h.lp == 0 ? 20000 : h.lp;
      for (var k = 1; k < roll.length; k++) {
        expect(roll[k].hp, greaterThanOrEqualTo(roll[k - 1].hp - 1e-9));
        expect(roll[k].gain, greaterThanOrEqualTo(roll[k - 1].gain - 1e-9));
        expect(openHz(roll[k]), greaterThanOrEqualTo(openHz(roll[k - 1])));
      }
      // It fades in from far away: quiet, muffled, full-bodied, and is open
      // and at roll level by the end.
      expect(roll.first.gain, lessThan(0.2));
      expect(roll.first.lp, inInclusiveRange(200, 300));
      expect(roll.first.hp, 0);
      // It thins out gradually: no jump in the high-pass from hit to hit.
      final hps = [
        for (final h in roll)
          if (h.hp > 0) h.hp,
      ];
      expect(hps.first, lessThan(40));
      for (var k = 1; k < hps.length; k++) {
        expect(hps[k] / hps[k - 1], lessThan(1.5), reason: 'hp step at $k');
      }
      expect(roll.last.lp, 0);
      expect(roll.last.gain, greaterThan(0.8));
      // The build into drop 2 comes out of the playing song: no fade-in.
      // On a flat song the break is as loud as the drops (a loud break):
      // the song's sub is out, so the build kicks start louder and whole.
      final roll2 = plan.hits
          .where(
            (h) => h.t > a.barStart(48) + 1e-6 && h.t < a.barStart(64) - 1e-6,
          )
          .toList();
      expect(plan.loudBreaks, hasLength(1));
      expect(roll2.first.gain, closeTo(0.5, 1e-9));
      expect(roll2.first.hp, 0);
      expect(roll2.every((h) => h.lp == 0), isTrue);
      // The intro starts quiet and muffled.
      expect(plan.levels.first.fromDb, -9);
      expect(plan.levels.first.start, 0);
      expect(plan.filters.any((f) => f.lowPass && f.start == 0), isTrue);
      expect(plan.sweeps, isEmpty);
      // A gap before each drop (kicks ring), longer before the last one.
      final gaps = plan.pauses.where((p) => !p.cutKicks).toList();
      expect(gaps.length, 2);
      expect(gaps[0].end, closeTo(a.barStart(16), 1e-6));
      expect(gaps[0].end - gaps[0].start, closeTo(2 * a.beatSec, 1e-6));
      expect(gaps[1].end - gaps[1].start, closeTo(4 * a.beatSec, 1e-6));
      // Kick stops: the fake drop's, phrase ends, the end of each drop. The
      // song plays on through them; only the gaps before drops silence it.
      final stops = plan.pauses.where((p) => p.cutKicks).toList();
      expect(stops.length, greaterThanOrEqualTo(4));
      expect(stops.every((p) => !p.cutMusic), isTrue);
      expect(gaps.every((p) => p.cutMusic), isTrue);
      expect(
        stops.any((p) => (p.end - a.barStart(48)).abs() < 1e-6),
        isTrue,
        reason: 'stop at the end of drop 1',
      );
      // Fake drop: the first bars of drop 1 hit without their low end.
      expect(plan.hits.firstWhere((h) => h.t >= a.barStart(16) - 1e-6).hp, 180);
      expect(plan.hits.firstWhere((h) => h.t >= a.barStart(20) - 1e-6).hp, 0);
      // No kick starts inside a pause; none rings into a full stop.
      for (final h in plan.hits) {
        for (final p in plan.pauses) {
          expect(
            h.t >= p.start - 0.002 && h.t < p.end - 0.002,
            isFalse,
            reason: 'hit at ${h.t} in pause ${p.start}-${p.end}',
          );
          if (p.cutKicks && h.t < p.start) {
            expect(h.t + h.maxLen, lessThanOrEqualTo(p.start + 1e-6));
          }
        }
      }
      expect(plan.hits.last.t, lessThan(a.barStart(88)));
      // Same song, same edit.
      final again = planKicks(a, 1, ZaagOptions());
      expect(again.hits.length, plan.hits.length);
      for (var k = 0; k < plan.hits.length; k++) {
        expect(again.hits[k].t, plan.hits[k].t);
        expect(again.hits[k].rise, plan.hits[k].rise);
        expect(again.hits[k].hp, plan.hits[k].hp);
      }
      expect(again.pauses.length, plan.pauses.length);
    });

    test('structure: every roll speeds up fully, the last one too', () {
      final a = fake(flatBars);
      for (final o in [
        ZaagOptions(),
        ZaagOptions(structure: Structure.tight, amount: KickAmount.whole),
      ]) {
        final plan = planKicks(a, 1, o);
        expect(plan.buildKinds.first, BuildStyle.roll);
        expect(plan.buildKinds.last, BuildStyle.roll);
        for (final (i, d) in plan.dropTimes.indexed) {
          // (Middle drops may build with climbing notes or half-time.)
          if (plan.buildKinds[i] != BuildStyle.roll) continue;
          final gap = plan.pauses.firstWhere(
            (p) => !p.cutKicks && (p.end - d).abs() < 1e-6,
          );
          final roll = plan.hits
              .where((h) => h.t < gap.start && h.t > d - 8 * 4 * a.beatSec)
              .toList();
          // 16ths at the end, right up to the gap.
          final last = roll.last.t;
          final prev = roll[roll.length - 2].t;
          expect(last - prev, closeTo(a.beatSec / 4, 1e-6), reason: 'at $d');
          expect(gap.start - last, closeTo(a.beatSec / 4, 1e-6));
        }
      }
    });

    test('structure: tight splits long kick parts', () {
      final tight = StructureShape.of(
        ZaagOptions(structure: Structure.tight),
        0.3,
      );
      for (final run in [7, 8, 9]) {
        final on = [
          ...List.filled(4, false),
          ...List.filled(run, true),
          ...List.filled(4, false),
        ];
        final out = arrangeBlocks(on, List.filled(on.length, 0.0), tight).on;
        var longest = 0, cur = 0;
        for (final b in out) {
          cur = b ? cur + 1 : 0;
          longest = math.max(longest, cur);
        }
        expect(longest, lessThanOrEqualTo(tight.maxDrop + 1), reason: '$run');
      }
    });

    test('structure: no drop stops: the build filter ends on the drop', () {
      final a = fake(flatBars);
      final plan = planKicks(a, 1, ZaagOptions(dropStops: false));
      expect(plan.pauses.where((p) => !p.cutKicks), isEmpty);
      // (No drop stops: dropTimes is empty; every kick part is a drop.)
      final drops = [for (final s in plan.kickSections) s.start];
      expect(drops.length, 2);
      for (final d in drops) {
        expect(
          plan.filters.any((f) => !f.lowPass && (f.end - d).abs() < 1e-6),
          isTrue,
        );
      }
      // The intro's level ramp ends on the first drop (a loud break's dip
      // may follow).
      expect(
        plan.levels.where((l) => l.start < drops.first).last.end,
        closeTo(drops.first, 1e-6),
      );
    });

    test('structure: pauses off and tight + lots', () {
      final a = fake(flatBars);
      final off = planKicks(a, 1, ZaagOptions(pauses: Pauses.off));
      expect(off.pauses, isEmpty);
      expect(off.kickSections.length, 2);
      final some = planKicks(a, 1, ZaagOptions());
      final lots = planKicks(
        a,
        1,
        ZaagOptions(
          structure: Structure.tight,
          pauses: Pauses.lots,
          amount: KickAmount.whole,
        ),
      );
      expect(lots.kickSections.length, 3);
      expect(lots.pauses.length, greaterThan(some.pauses.length));
      // Old layout: kicks wherever the song is loud, as before.
      final legacy = planKicks(
        a,
        1,
        ZaagOptions(structure: Structure.off, pauses: Pauses.off),
      );
      expect(legacy.kickSections.length, 1);
      expect(legacy.levels, isEmpty);
      expect(legacy.filters, isEmpty);
    });

    test('structure: endings keep their last moments', () {
      final a = fake(flatBars);
      for (final e in Ending.values) {
        final plan = planKicks(a, 1, ZaagOptions(ending: e));
        final end = plan.endTime;
        for (final p in plan.pauses) {
          switch (e) {
            case Ending.lastKick:
              expect(p.end, lessThanOrEqualTo(end! - 0.05));
            case Ending.tapeStop:
              expect(p.end, lessThanOrEqualTo(end! - 4 * a.beatSec));
            case Ending.fade:
              expect(p.start, lessThan(a.duration - 8 * 4 * a.beatSec));
            case Ending.natural:
              break;
          }
        }
        if (e == Ending.lastKick) expect(plan.hits.last.t, end);
      }
    });

    test('structure: a short song keeps its own shape', () {
      final a = fake(List.filled(20, -12.0));
      final plan = planKicks(a, 1, ZaagOptions());
      expect(plan.kickSections.first.start, 0);
      expect(plan.levels, isEmpty);
      expect(plan.filters, isEmpty);
    });

    test('structure: render: quiet intro, silent stops, drops at level', () {
      const sr = 8000;
      final a = fake(flatBars);
      final frames = (a.duration * sr).round();
      final music = Float32List(frames * 2);
      final rnd = math.Random(2);
      for (var i = 0; i < frames; i++) {
        final v = 0.4 * (rnd.nextDouble() * 2 - 1);
        music[2 * i] = v;
        music[2 * i + 1] = v;
      }
      final kick = Float32List((0.5 * sr).round() * 2);
      for (var i = 0; i < kick.length ~/ 2; i++) {
        final t = i / sr;
        final v = math.exp(-t * 6) * math.sin(2 * math.pi * 55 * t);
        kick[2 * i] = v;
        kick[2 * i + 1] = v;
      }
      final o = ZaagOptions();
      final plan = planKicks(a, 1, o);
      final stats = renderZaag(music, sr, plan, (_) => kick, o);
      double rms(double t0, double t1) {
        var s = 0.0;
        var n = 0;
        for (var i = (t0 * sr).round(); i < (t1 * sr).round(); i++) {
          s += music[2 * i] * music[2 * i];
          n++;
        }
        return 10 * math.log(s / n + 1e-20) / math.ln10;
      }

      expect(
        rms(0, a.barStart(4)),
        lessThan(rms(a.barStart(24), a.barStart(28)) - 6),
        reason: 'intro quieter than the drop',
      );
      expect(
        rms(a.barStart(52), a.barStart(56)),
        lessThan(rms(a.barStart(40), a.barStart(44)) - 2),
        reason: 'break quieter than the drop',
      );
      // The song plays on through kick stops.
      for (final p in plan.pauses.where((p) => !p.cutMusic)) {
        expect(
          rms(p.start + 0.01, p.end - 0.01),
          greaterThan(-30),
          reason: 'kick stop at ${p.start}',
        );
      }
      expect(stats.outPeak, lessThanOrEqualTo(0.8411));
      expect(stats.outRmsDb, closeTo(-9, 1.5));

      // Without kicks: the gap before each drop is silent, kick stops not.
      final song = Float32List(frames * 2);
      for (var i = 0; i < frames; i++) {
        final v = 0.4 * (rnd.nextDouble() * 2 - 1);
        song[2 * i] = v;
        song[2 * i + 1] = v;
      }
      renderZaag(song, sr, plan, (_) => Float32List(2), o);
      double peakIn(Pause p) {
        var peak = 0.0;
        for (
          var i = ((p.start + 0.008) * sr).round();
          i < ((p.end - 0.003) * sr).round();
          i++
        ) {
          peak = math.max(peak, song[2 * i].abs());
        }
        return peak;
      }

      for (final p in plan.pauses) {
        if (p.cutMusic) {
          expect(peakIn(p), lessThan(1e-4), reason: 'gap at ${p.start}');
        } else {
          expect(peakIn(p), greaterThan(0.01), reason: 'stop at ${p.start}');
        }
      }
    });
  });
}

/// The page listens to ZaagService; the background job must not drag the
/// listeners (widget tree, completers…) into the isolate (2.10.3 bug:
/// "object is unsendable").
void serviceJobTests() {
  const ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';
  test(
    'zaagify through the service while the page is listening',
    () async {
      final dir = await Directory.systemTemp.createTemp('zaag_job_');
      addTearDown(() => dir.delete(recursive: true));
      const sr = 44100;
      // 20 s, 128 BPM song and a 0.5 s kick tuned to E.
      final song = synthSong(
        bpm: 128,
        offset: 0.3,
        sr: sr,
        seconds: 20,
        chords: const [(9, true), (2, true), (4, false), (9, true)],
      );
      await encodeFile(
        ffmpeg,
        Float32List.fromList([
          for (final v in song) ...[v, v],
        ]),
        sr,
        '${dir.path}/song.wav',
      );
      final kick = Float32List(sr ~/ 2 * 2);
      for (var i = 0; i < sr ~/ 2; i++) {
        final v = math.exp(-i / sr * 6) * math.sin(2 * math.pi * 82.4 * i / sr);
        kick[2 * i] = kick[2 * i + 1] = v;
      }
      Directory('${dir.path}/kicks').createSync();
      await encodeFile(
        ffmpeg,
        kick,
        sr,
        '${dir.path}/kicks/Zaag Kick 1 E 200.wav',
      );

      final z = ZaagService.instance
        ..settingsPath = '${dir.path}\\zaag.json'
        ..ffmpegPath = ffmpeg
        ..builtInDir = '${dir.path}\\builtin'
        ..libraryDir = '${dir.path}\\library'
        ..kickChoice = 'auto'
        ..styleMix = ['Zaagahton'];
      // "Add sounds…" copies into the library; a second add gets " (2)".
      final src = '${dir.path}\\kicks\\Zaag Kick 1 E 200.wav';
      expect(z.addSounds([src, '${dir.path}\\song.wav']), 2);
      expect(z.myKicks.length, 2);
      z.removeKick('${dir.path}\\library\\song.wav');
      expect(z.myKicks.single.name, 'Zaag Kick 1 E 200');
      // Never deletes outside the library.
      z.removeKick(src);
      expect(File(src).existsSync(), isTrue);
      // Something unsendable held by a listener, like the widget tree.
      final unsendable = Completer<void>();
      void listener() => unsendable.isCompleted;
      z.addListener(listener);
      addTearDown(() => z.removeListener(listener));

      await z.zaagify('${dir.path}/song.wav');
      expect(z.error, isNull);
      expect(z.result, isNotNull);
      expect(File(z.result!.output).existsSync(), isTrue);
      expect(z.result!.kickName, 'Zaag Kick 1 E 200');
    },
    skip: File(ffmpeg).existsSync() ? false : 'needs the installed ffmpeg',
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('slow kicks: by name or in a Slow folder', () {
    expect(
      const ZaagKick(r'C:\k\Slow Kick 01 F.wav', 'Slow Kick 01 F', 5).slow,
      isTrue,
    );
    expect(const ZaagKick(r'C:\lib\Slow\Big F.wav', 'Big F', 5).slow, isTrue);
    expect(
      const ZaagKick(r'C:\lib\Slower\Big F.wav', 'Big F', 5).slow,
      isFalse,
    );
    expect(const ZaagKick(r'C:\k\Kick 01 F.wav', 'Kick 01 F', 5).slow, isFalse);
  });

  test('kick kinds: by name or library folder; styles pick theirs', () {
    KickKind kind(String path) {
      final name = path.split('\\').last.replaceAll('.wav', '');
      return ZaagKick(path, name, 5).kind;
    }

    expect(kind(r'C:\k\Hardstyle Kick 07 G#.wav'), KickKind.hardstyle);
    expect(kind(r'C:\k\Tekk Kick 02 G.wav'), KickKind.tekk);
    expect(kind(r'C:\k\Oldschool Kick 11 A.wav'), KickKind.oldschool);
    expect(kind(r'C:\k\Slow Kick 03 F#.wav'), KickKind.slow);
    expect(kind(r'C:\k\Kick 45 F.wav'), KickKind.zaag);
    expect(kind(r'C:\lib\Gabber\Thump A.wav'), KickKind.oldschool);
    expect(kind(r'C:\lib\HardTekk\sub\Punch.wav'), KickKind.tekk);
    expect(kind(r'C:\lib\Hardstyles\Punch.wav'), KickKind.zaag);

    expect(ZaagOptions(targetBpm: 115).kickKind, KickKind.slow);
    expect(ZaagOptions(targetBpm: 200).kickKind, KickKind.zaag);
    expect(
      ZaagOptions(targetBpm: 115, kicks: KickKind.hardstyle).kickKind,
      KickKind.hardstyle,
    );
    KickKind preset(String name) {
      final o = ZaagOptions();
      zaagPresets.firstWhere((p) => p.name == name).apply(o);
      return o.kickKind;
    }

    expect(preset('Hardstyle'), KickKind.hardstyle);
    expect(preset('Hardtekk'), KickKind.tekk);
    expect(preset('Oldschool hardcore'), KickKind.oldschool);
    expect(preset('Slowtempo'), KickKind.slow);
    expect(preset('Uptempo'), KickKind.zaag);
  });

  test('kick tuning stays where the tail is a note (33-69 Hz)', () {
    expect(kickTuning(3, 2), -1); // D# to D: one down to D1
    expect(kickTuning(10, 0), 2); // A# to C: up to C2
    expect(kickTuning(5, 11), 6); // F to B: B1, not B0
    expect(kickTuning(7, 0), 5); // G to C: up a fourth to C2
    // F kick to C: down a fourth to C1, not up a fifth to C2 (moved that
    // far up, its closing dip is heard and it reads 40-60 cents flat).
    expect(kickTuning(5, 0), -5);
    expect(kickTuning(3, 0), -3); // D# to C: C1, not 9 up
    expect(kickTuning(6, 1), -5); // F# to C#: C#1
    // Nothing goes under C1: C to A, 9 up to A1 (A0 is no note).
    expect(kickTuning(0, 9), 9);
    for (var k = 0; k < 12; k++) {
      for (var n = 0; n < 12; n++) {
        final s = kickTuning(k, n, 0.4);
        expect(k + s, inInclusiveRange(-0.5, 13.5));
        // Under D1 only from more than 5.5 up.
        if (k + s < 1.5) expect(s + 12, greaterThan(kFarUpSemis));
        final r = (k + s - n - 0.4) % 12;
        expect(math.min(r, 12 - r), lessThan(1e-9));
        // Dives never go below D1; riffs above G2 drop an octave.
        expect(k + kickTuningWithRise(k, s, -12), greaterThanOrEqualTo(2));
        expect(k + kickTuningWithRise(k, s, 12), lessThanOrEqualTo(19.5));
        // Every rise keeps its note.
        for (final rise in const [-7, -5, -2, -1, 2, 5, 7, 12]) {
          final w = (k + kickTuningWithRise(k, s, rise) - n - 0.4 - rise) % 12;
          final b = k + s < 1.5 && rise < 0 ? s + 12 : s;
          if (k + b + rise >= 2) {
            expect(
              math.min(w, 12 - w),
              lessThan(1e-9),
              reason: 'kick $k note $n rise $rise',
            );
          }
        }
      }
    }
  });

  test('a kick tuned down to C1 falls from C2 and climbs from C1', () {
    // An F kick on C plays C1 (-5); a fall goes from C2, where the planner
    // puts its tails (D1..C#2): its notes are what it planned.
    expect(kickTuning(5, 0), -5);
    expect(kickTuningWithRise(5, -5, 0), -5);
    expect(kickTuningWithRise(5, -5, -2), 5); // A#1
    expect(kickTuningWithRise(5, -5, -5), 2); // G1
    expect(kickTuningWithRise(5, -5, -12), -3); // a dive stops on D1
    // A climb goes from C1: the fifth is G1 (from C2 it was a twelfth over
    // the riff's C1), the octave C2.
    expect(kickTuningWithRise(5, -5, 7), 2);
    expect(kickTuningWithRise(5, -5, 12), 7);
    expect(kickTuningWithRise(5, -5, 4), -1); // E1
    // "Sped up": the song moves 5 up (A minor to D minor); its C note on
    // an F kick is C1, a whole step under the D (D1), not 10 under.
    final c = kickTuning(5, 0), d = kickTuning(5, 2);
    expect(c, -5);
    expect(d, -3);
    expect(d - c, 2);
    // The pool still counts a root on C1 or C#1 the octave up: a D# kick
    // in C# minor is 10 away (C#2), not 2 (C#1, where it would play every
    // root), so the pool keeps its nearer kicks.
    expect(kickTuning(3, 1), -2);
    expect(kickPoolDistance(3, 1), 10);
    expect(kickPoolDistance(8, 1), 5);
    // A high-passed hit stays on C2: the filter would take C1's
    // fundamental and leave its third harmonic (a G) as the loudest.
    KickHit hit({double hp = 0, int rise = 0}) =>
        KickHit(0, 1, 1, 0, hp: hp, rise: rise);
    expect(kickSemis(kickPc: 5, notePc: 0, pitchShift: 0, h: hit()), -5);
    expect(kickSemis(kickPc: 5, notePc: 0, pitchShift: 0, h: hit(hp: 180)), 7);
    expect(kickSemis(kickPc: 5, notePc: 0, pitchShift: 0, h: hit(rise: -2)), 5);
    // So does a lifted hit (a figure that falls under its note, the bank
    // sub balance's probe); elsewhere lifting changes nothing.
    expect(
      kickSemis(
        kickPc: 5,
        notePc: 0,
        pitchShift: 0,
        h: const KickHit(0, 1, 1, 0, lift: true),
      ),
      7,
    );
    expect(
      kickSemis(
        kickPc: 7,
        notePc: 0,
        pitchShift: 0,
        h: const KickHit(0, 1, 1, 0, lift: true),
      ),
      5,
    );
  });

  test('a figure keeps its intervals wherever its note plays', () {
    // The riffs, roll pairs, pickups, roll ladders and dives the planner
    // makes, as rises over the bar's note.
    const figures = [
      [0, 0, 7, 5],
      [0, 0, -5, 0],
      [0, 0, 12, 7],
      [0, 4, 0, 4], // a Terror pair: up a third
      [0, 0, 0, 7], // a Latin pickup
      [0, 0, 0, -5],
      [-7, -5, -3, -2, 0], // a roll climbing to the drop's note
      [5, 4, 2, 0, -1], // a dive
    ];
    var c1 = 0;
    for (var k = 0; k < 12; k++) {
      for (var n = 0; n < 12; n++) {
        for (final f in figures) {
          final hits = [for (final r in f) KickHit(0, 1, 1, 0, rise: r)];
          liftFigure(hits, 0);
          expect(hits.every((h) => h.lift), f.any((r) => r < 0));
          final played = [
            for (final h in hits)
              kickSemis(kickPc: k, notePc: n, pitchShift: 0, h: h),
          ];
          final root = kickTuning(k, n);
          if (k + root < 1.5) c1++;
          // The figure's own note: C1 or C#1 only for one that never
          // falls under it.
          final from = k + root < 1.5 && hits.first.lift ? root + 12 : root;
          for (var i = 0; i < f.length; i++) {
            final want = from + f[i];
            // (Kept playable: nothing under D1 from D1 up, the G2 fold.)
            if (k + want < math.min(2, k + from) || k + want > 19.5) continue;
            expect(played[i], want, reason: 'kick $k note $n figure $f hit $i');
          }
        }
      }
    }
    expect(c1, greaterThan(0));
    // An F kick on C (C1): the riff C1 C1 G1 F1, a fourth down from C2
    // (C2 C2 G1 C2), the Terror pair C1 E1, the roll's top A#1 to C2.
    List<double> play(List<int> f) {
      final hits = [for (final r in f) KickHit(0, 1, 1, 0, rise: r)];
      liftFigure(hits, 0);
      return [
        for (final h in hits)
          kickSemis(kickPc: 5, notePc: 0, pitchShift: 0, h: h) + 5,
      ];
    }

    expect(play(const [0, 0, 7, 5]), [0, 0, 7, 5]);
    expect(play(const [0, 0, -5, 0]), [12, 12, 7, 12]);
    expect(play(const [0, 4]), [0, 4]);
    expect(play(const [-2, 0]), [10, 12]);
  });

  test('liftFigure lifts only from where it starts, and follows a set', () {
    final hits = [
      const KickHit(0, 1, 1, 0, rise: -2), // an earlier figure
      const KickHit(1, 1, 1, 0),
      const KickHit(2, 1, 1, 0, rise: -5),
    ];
    final extra = Set<KickHit>.identity()..add(hits[1]);
    liftFigure(hits, 1, keep: extra);
    expect([for (final h in hits) h.lift], [false, true, true]);
    expect(extra.single, same(hits[1]));
    // A figure that only climbs keeps its own note.
    final up = [const KickHit(0, 1, 1, 0), const KickHit(1, 1, 1, 0, rise: 7)];
    liftFigure(up, 0);
    expect(up.any((h) => h.lift), isFalse);
  });
}
