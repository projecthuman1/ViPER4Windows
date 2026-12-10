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
      final p128 = chooseTempo(128, 200);
      expect(p128.kicksPerBeat, 1);
      expect(p128.kickBpm(128), closeTo(200, 0.01));
      final p100 = chooseTempo(100, 200);
      expect(p100.kicksPerBeat, 2);
      expect(p100.speed, closeTo(1, 0.001));
      final p90 = chooseTempo(90, 200);
      expect(p90.kicksPerBeat, 2);
      expect(p90.speed, closeTo(200 / 180, 0.001));
      final p170 = chooseTempo(170, 200);
      expect(p170.kicksPerBeat, 1);
      expect(p170.speed, closeTo(200 / 170, 0.001));
    });
    test('feel: keep, half-time and full speed', () {
      expect(chooseTempo(128, 200, feel: TempoFeel.keep).speed, 1);
      expect(chooseTempo(90, 200, feel: TempoFeel.keep).kicksPerBeat, 2);
      expect(chooseTempo(160, 200, feel: TempoFeel.keep).kicksPerBeat, 1);
      final half = chooseTempo(128, 200, feel: TempoFeel.half);
      expect(half.kicksPerBeat, 2);
      expect(half.speed, closeTo(200 / 256, 1e-9));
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
      final lively = planKicks(a, 1, ZaagOptions(fills: Fills.off));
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
        ZaagOptions(fills: Fills.off, variation: Variation.subtle),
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
        final o = ZaagOptions(vocalDb: vocalDb, fills: Fills.off);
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
      final main = ZaagOptions(fills: Fills.off, builds: false);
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
      expect(
        plan.hits.where((h) => h.t < a.barStart(28)).every((h) => h.bank < 2),
        isTrue,
      );
    });

    test('kick patterns place kicks on their 16ths', () {
      final a = fake(bars);
      for (final p in KickPattern.values) {
        final o = ZaagOptions(fills: Fills.off, builds: false, pattern: p);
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
        final o = ZaagOptions(ending: e);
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
          case Ending.tapeStop:
            final end = plan.endTime!;
            expect(plan.hits.every((h) => h.t < end), isTrue);
            expect(stats.frames, closeTo(end * sr, 2));
        }
      }
    });

    test('kicks only in the drops, with a roll and a stop before drop 2', () {
      final a = fake(bars);
      final plan = planKicks(a, 1, ZaagOptions(variation: Variation.subtle));
      expect(plan.kickSections.length, 2);
      expect(plan.kickSections[0].start, closeTo(a.barStart(8), 1e-9));
      expect(plan.kickSections[1].start, closeTo(a.barStart(32), 1e-9));
      expect(plan.dropTimes, [
        closeTo(a.barStart(8), 1e-9),
        closeTo(a.barStart(32), 1e-9),
      ]);
      // Straight kicks on every beat inside the drops.
      final inDrop = plan.hits.where(
        (h) => h.t >= a.barStart(8) && h.t < a.barStart(24),
      );
      expect(inDrop.length, 64);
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
        ZaagOptions(amount: KickAmount.whole),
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
      expect(stats.outRmsDb, closeTo(-9, 1.5));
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

  test('kick tuning stays where the tail is a note (37-69 Hz)', () {
    // F kick to C: up a fifth to C2, not down to C1 (33 Hz, rattles).
    expect(kickTuning(5, 0), 7);
    expect(kickTuning(3, 2), -1); // D# to D: one down to D1
    expect(kickTuning(10, 0), 2); // A# to C: up to C2
    expect(kickTuning(5, 11), 6); // F to B: B1, not B0
    for (var k = 0; k < 12; k++) {
      for (var n = 0; n < 12; n++) {
        final s = kickTuning(k, n, 0.4);
        expect(k + s, inInclusiveRange(1.5, 13.5));
        final r = (k + s - n - 0.4) % 12;
        expect(math.min(r, 12 - r), lessThan(1e-9));
        // Dives never go below D1; riffs above G2 drop an octave.
        expect(k + kickTuningWithRise(k, s, -12), greaterThanOrEqualTo(2));
        expect(k + kickTuningWithRise(k, s, 12), lessThanOrEqualTo(19.5));
      }
    }
  });
}
