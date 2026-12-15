// Cleanify: the vocal guard, the tuning fix's accuracy (also on a drifting
// tuning), the transform and stage identities (a clean input is left
// alone), the limiter's ceiling, cancelling, the file names and the card.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/cleanify_card.dart';
import 'package:viper4windows/services/clean/clean_dsp.dart';
import 'package:viper4windows/services/clean/clean_dynamics.dart';
import 'package:viper4windows/services/clean/clean_pitch.dart';
import 'package:viper4windows/services/clean/clean_service.dart';
import 'package:viper4windows/services/clean/clean_spectral.dart';
import 'package:viper4windows/services/clean/clean_vocal.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart'
    show Fft, estimateTuning;

import 'zaag_plan_checks.dart' show zaagTempDir;

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';
const _sr = 48000;

/// A sung-like note: harmonics over [f0] with 5.5 Hz vibrato (+-40 cents)
/// and jitter, formant-shaped, in the middle (mono).
Float32List _voice(double seconds, {double f0 = 220, int seed = 1}) {
  final n = (seconds * _sr).round();
  final x = Float32List(2 * n);
  final rnd = math.Random(seed);
  var phase = 0.0, jit = 0.0;
  for (var i = 0; i < n; i++) {
    jit = 0.999 * jit + 0.001 * (rnd.nextDouble() - 0.5) * 30;
    final cents = 40 * math.sin(2 * math.pi * 5.5 * i / _sr) + jit;
    phase += 2 * math.pi * f0 * math.pow(2, cents / 1200) / _sr;
    var v = 0.0;
    for (var h = 1; h <= 16; h++) {
      final f = f0 * h;
      // Formants near 700 Hz and 1.2 kHz.
      final g =
          math.exp(-math.pow((f - 700) / 400, 2)) +
          0.6 * math.exp(-math.pow((f - 1200) / 500, 2)) +
          0.05;
      v += g / h * math.sin(h * phase);
    }
    x[2 * i] = 0.2 * v;
    x[2 * i + 1] = 0.2 * v;
  }
  return x;
}

/// A steady, wide synth pad: the same notes held dead still, left and right
/// detuned and out of phase.
Float32List _pad(double seconds) {
  final n = (seconds * _sr).round();
  final x = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    var l = 0.0, r = 0.0;
    for (final f in const [220.0, 277.18, 329.63]) {
      for (var h = 1; h <= 8; h++) {
        l += 0.05 / h * math.sin(2 * math.pi * f * h * t);
        r += 0.05 / h * math.sin(2 * math.pi * f * 1.004 * h * t + 1.7 * h);
      }
    }
    x[2 * i] = l;
    x[2 * i + 1] = r;
  }
  return x;
}

/// A harmonic tone at [hz] (mono), [seconds] long.
Float32List _tone(double seconds, double Function(double t) hz) {
  final n = (seconds * _sr).round();
  final x = Float32List(2 * n);
  var ph = 0.0;
  for (var i = 0; i < n; i++) {
    ph += 2 * math.pi * hz(i / _sr) / _sr;
    var v = 0.0;
    for (var h = 1; h <= 6; h++) {
      v += 0.15 / h * math.sin(h * ph);
    }
    x[2 * i] = v;
    x[2 * i + 1] = v;
  }
  return x;
}

double _centsOf(Float32List stereo, double from, double to) {
  final m = monoOf(stereo);
  final a = (from * _sr).round(), b = (to * _sr).round();
  return estimateTuning(Float32List.sublistView(m, a, b), _sr).cents;
}

/// Noise shaped like a well-mixed song's long-term spectrum (a human-mixed
/// pop master's 1/3-octave levels), gated in a steady beat (hits that rise
/// at once), mono, its peaks under -3 dBFS.
Float32List _goodMix(double seconds) {
  final levels = <double, double>{
    32: -9, 40: -2, 50: 2, 63: 3, 80: 3, 100: 0, 125: -2, 160: -1, //
    200: 0, 250: 0, 315: 1, 400: 1, 500: 0, 630: 2, 800: 1, 1000: 0,
    1250: 0, 1600: -2, 2000: -3, 2500: -4, 3150: -6, 4000: -5, 5000: -7,
    6300: -7, 8000: -8, 10000: -8, 12500: -11, 16000: -16, 20000: -22,
  };
  final keys = levels.keys.toList();
  double levelAt(double f) {
    if (f <= keys.first) return levels[keys.first]!;
    for (var i = 0; i + 1 < keys.length; i++) {
      if (f <= keys[i + 1]) {
        final t = math.log(f / keys[i]) / math.log(keys[i + 1] / keys[i]);
        return levels[keys[i]]! + (levels[keys[i + 1]]! - levels[keys[i]]!) * t;
      }
    }
    return levels[keys.last]!;
  }

  const n = 1 << 20;
  final re = Float64List(n), im = Float64List(n);
  final rnd = math.Random(7);
  for (var k = 1; k < n ~/ 2; k++) {
    final f = k * _sr / n;
    // Band power at the level, spread over the band's bins (1/3 octave
    // holds f * 0.23 Hz): per-bin amplitude.
    final a = math.pow(10, levelAt(math.max(f, 20)) / 20) / math.sqrt(f * 0.23);
    final ph = rnd.nextDouble() * 2 * math.pi;
    re[k] = a * math.cos(ph);
    im[k] = a * math.sin(ph);
    re[n - k] = re[k];
    im[n - k] = -im[k];
  }
  Fft(n).run(re, im);
  final len = (seconds * _sr).round();
  final x = Float32List(2 * len);
  var peak = 0.0;
  for (var i = 0; i < len; i++) {
    // Hits every 0.4 s: on at once, decaying over 0.3 s to -20 dB.
    final t = (i / _sr) % 0.4;
    final g = math.max(0.1, math.exp(-t / 0.13));
    final v = re[i % n] * g;
    x[2 * i] = v;
    x[2 * i + 1] = v;
    peak = math.max(peak, v.abs());
  }
  final s = fromDb(-3) / peak;
  for (var i = 0; i < x.length; i++) {
    x[i] *= s;
  }
  return x;
}

double _residualDb(Float32List a, Float32List b) {
  // b against a, after the best single gain.
  var ab = 0.0, bb = 0.0, aa = 0.0;
  for (var i = 0; i < a.length; i++) {
    ab += a[i] * b[i];
    bb += b[i] * b[i];
    aa += a[i] * a[i];
  }
  final g = ab / bb;
  var e = 0.0;
  for (var i = 0; i < a.length; i++) {
    final d = a[i] - g * b[i];
    e += d * d;
  }
  return 10 * math.log(e / aa) / math.ln10;
}

void main() {
  group('vocal guard', () {
    test('a sung note is a vocal; a wide still pad and noise are not', () {
      final voice = vocalTrack(_voice(6), _sr, stftHop);
      final pad = vocalTrack(_pad(6), _sr, stftHop);
      final rnd = math.Random(3);
      final noise = Float32List(2 * 6 * _sr);
      for (var i = 0; i < noise.length; i++) {
        noise[i] = (rnd.nextDouble() - 0.5) * 0.3;
      }
      final nz = vocalTrack(noise, _sr, stftHop);
      final skip = 20; // the edges
      expect(voice.share(skip, voice.frames - skip), greaterThan(0.8));
      expect(pad.share(skip, pad.frames - skip), lessThan(0.1));
      expect(nz.share(skip, nz.frames - skip), lessThan(0.05));
      // Its fundamental is the note's (within the vibrato).
      final f0 = voice.f0[voice.frames ~/ 2];
      expect(f0, inInclusiveRange(205, 235));
    });

    test('the high-band boost backs off under the vocal', () {
      // Clicks under a voice and the same clicks alone: the clicks' high
      // band is boosted less where the guard hears the voice.
      final clicks = Float32List(2 * 4 * _sr);
      for (var c = 0; c < 8; c++) {
        final o = (0.25 + c * 0.45) * _sr;
        for (var j = 0; j < 200; j++) {
          final v = math.exp(-j / 30) * (j.isEven ? 0.4 : -0.4);
          clicks[2 * (o.round() + j)] = v;
          clicks[2 * (o.round() + j) + 1] = v;
        }
      }
      const plan = SharpenPlan(high: 1);
      final none = VocalTrack(
        stftHop,
        _sr,
        Float32List(1000),
        Float32List(1000),
      );
      final full = VocalTrack(
        stftHop,
        _sr,
        Float32List(1000)..fillRange(0, 1000, 1),
        Float32List(1000),
      );
      double gainDb(VocalTrack v) {
        final y = sharpen(clicks, _sr, plan, v);
        var a = 0.0, b = 0.0;
        for (var i = 0; i < clicks.length; i++) {
          a += clicks[i] * clicks[i];
          b += y[i] * y[i];
        }
        return 10 * math.log(b / a) / math.ln10;
      }

      final free = gainDb(none), ducked = gainDb(full);
      expect(free, greaterThan(0.5));
      expect(ducked, lessThan(free * 0.3));
    });
  });

  group('tuning', () {
    test('a song 30 cents flat ends on A440, length and timing kept', () {
      final x = _tone(10, (_) => 440 * math.pow(2, -30 / 1200).toDouble());
      // A click at 5 s marks the timeline.
      final at = 5 * _sr;
      for (var j = 0; j < 48; j++) {
        x[2 * (at + j)] += 0.8 * math.exp(-j / 8);
        x[2 * (at + j) + 1] += 0.8 * math.exp(-j / 8);
      }
      final curve = readTuning(monoOf(x), _sr);
      expect(curve.globalCents, closeTo(-30, 1.5));
      final fix = tuningCorrection(curve);
      expect(fix, isNotNull);
      final y = shiftPitch(x, _sr, fix!);
      expect(y.length, x.length);
      expect(_centsOf(y, 1, 9).abs(), lessThan(2));
      // The click is still at 5 s (within 1 ms).
      var best = 0, bestV = 0.0;
      for (var i = at - _sr ~/ 10; i < at + _sr ~/ 10; i++) {
        final d = (y[2 * i] - y[2 * i - 2]).abs();
        if (d > bestV) {
          bestV = d;
          best = i;
        }
      }
      expect((best - at).abs(), lessThan(_sr ~/ 1000));
    });

    test('a drifting tuning is followed', () {
      // -20 cents drifting to -45 over 48 s.
      double cents(double t) => -20 - 25 * t / 48;
      final x = _tone(48, (t) => 440 * math.pow(2, cents(t) / 1200).toDouble());
      final curve = readTuning(monoOf(x), _sr);
      expect(curve.drift, greaterThan(10));
      final y = shiftPitch(x, _sr, tuningCorrection(curve)!);
      for (final s in const [8.0, 20.0, 32.0]) {
        expect(
          _centsOf(y, s, s + 8).abs(),
          lessThan(4),
          reason: 'at $s s (was ${cents(s + 4).toStringAsFixed(0)})',
        );
      }
    });

    test('a song at A440, or with no steady notes, is left alone', () {
      final x = _tone(10, (_) => 440);
      expect(tuningCorrection(readTuning(monoOf(x), _sr)), isNull);
      final rnd = math.Random(5);
      final noise = Float32List(2 * 10 * _sr);
      for (var i = 0; i < noise.length; i++) {
        noise[i] = (rnd.nextDouble() - 0.5) * 0.3;
      }
      expect(tuningCorrection(readTuning(monoOf(noise), _sr)), isNull);
    });
  });

  group('a clean input is left alone', () {
    test('the STFT gives back its input', () {
      final x = _goodMix(3);
      final stft = Stft(stftSize);
      final out = Float32List(x.length);
      final f = StftFrame(stft.bins);
      for (var k = stft.first; k < stft.frameCount(x.length ~/ 2); k++) {
        stft.analyse(x, k, f);
        stft.synthesise(f, out);
      }
      expect(_residualDb(x, out), lessThan(-100));
    });

    test('a well-mixed song is only levelled', () async {
      final x = _goodMix(24);
      // Everything but the level (the master is tested below).
      final r = await cleanAudio(
        x,
        _sr,
        const CleanOptions(strength: CleanStrength.gentle),
        levelIt: false,
      );
      final rep = r.report;
      expect(rep.tuned, isFalse);
      expect(rep.harshVocalDb + rep.harshOtherDb, lessThan(0.5));
      expect(rep.tiltFix, 0);
      expect(rep.subCutDb, 0);
      expect(rep.monoAmount, 0);
      expect(rep.extended, isFalse);
      expect(rep.denoise, 0);
      expect(rep.sharpenLow, 0);
      expect(rep.kickPunch, 0);
      expect(_residualDb(x, r.audio), lessThan(-30));
    });
  });

  group('master', () {
    test('peaks end under the ceiling (true peak), loud input too', () {
      final rnd = math.Random(9);
      final x = Float32List(2 * 5 * _sr);
      for (var i = 0; i < x.length ~/ 2; i++) {
        // Loud noise with hard hits, over 0 dBFS.
        final hit = (i % 24000) < 400 ? 4.0 : 1.0;
        final v = (rnd.nextDouble() - 0.5) * 1.2 * hit;
        x[2 * i] = v;
        x[2 * i + 1] = -v * 0.8;
      }
      final m = master(x, _sr, targetLufs: -10, ceilingDb: -1.5);
      final tp = truePeaks(x).reduce(math.max);
      expect(ampDb(tp), lessThanOrEqualTo(-1.45));
      expect(m.limitDb, lessThan(0));
    });

    test('a quiet song comes up to the target', () {
      final x = _tone(10, (_) => 440);
      for (var i = 0; i < x.length; i++) {
        x[i] *= 0.2;
      }
      final before = integratedLufs(x, _sr);
      master(x, _sr, targetLufs: -12, ceilingDb: -1.5, maxLimitDb: 6);
      expect(before, lessThan(-15));
      expect(integratedLufs(x, _sr), closeTo(-12, 0.6));
    });
  });

  group('cancel', () {
    test('a checkpoint that throws stops the pipeline', () async {
      var steps = 0;
      await expectLater(
        cleanAudio(
          _goodMix(6),
          _sr,
          const CleanOptions(),
          progress: (_, _) => steps++,
          checkpoint: () async {
            if (steps >= 2) throw const CleanCancelled();
          },
        ),
        throwsA(isA<CleanCancelled>()),
      );
      expect(steps, 2);
    });

    test(
      'cancelling a running job leaves no file',
      () async {
        final d = zaagTempDir('cleanify_cancel_');
        final song = '${d.path}\\Song.wav';
        // A 40 s song, written as WAV by ffmpeg from raw floats.
        final raw = File('${d.path}\\song.raw')
          ..writeAsBytesSync(_goodMix(40).buffer.asUint8List());
        await Process.run(_ffmpeg, [
          '-v', 'error', '-f', 'f32le', '-ar', '$_sr', '-ac', '2', //
          '-i', raw.path, song,
        ]);
        final c = CleanifyService.forTest()
          ..settingsPath = '${d.path}\\cleanify.json'
          ..ffmpegPath = _ffmpeg;
        var started = false;
        c.addListener(() {
          if (c.busy && c.step.startsWith('Reading the tuning')) {
            started = true;
          }
        });
        final job = c.cleanify(song);
        while (!started) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await c.cancel();
        await job;
        expect(c.busy, isFalse);
        expect(c.step, 'Cancelled');
        expect(c.result, isNull);
        expect(c.error, isNull);
        final left = d
            .listSync()
            .map((e) => e.path.split(r'\').last)
            .where((n) => n.contains('Cleanify'));
        expect(left, isEmpty);
      },
      skip: File(_ffmpeg).existsSync() ? false : 'ffmpeg not installed',
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('files and options', () {
    test('names: "(Cleanify)", the strength, numbered', () {
      final d = zaagTempDir('cleanify_names_');
      final song = '${d.path}\\My Song.mp3';
      expect(
        CleanifyService.outputFor(song),
        '${d.path}\\My Song (Cleanify).mp3',
      );
      expect(
        CleanifyService.outputFor(song, tag: 'Strong'),
        '${d.path}\\My Song (Cleanify Strong).mp3',
      );
      File('${d.path}\\My Song (Cleanify).mp3').writeAsStringSync('');
      expect(
        CleanifyService.outputFor(song),
        '${d.path}\\My Song (Cleanify 2).mp3',
      );
    });

    test('options survive JSON; junk gives the defaults', () {
      const o = CleanOptions(
        strength: CleanStrength.strong,
        fixTuning: false,
        kickPunch: KickPunchMode.off,
      );
      final back = CleanOptions.fromJson(o.toJson());
      expect(back.strength, CleanStrength.strong);
      expect(back.fixTuning, isFalse);
      expect(back.kickPunch, KickPunchMode.off);
      final junk = CleanOptions.fromJson({'strength': 'loud', 'fixTuning': 3});
      expect(junk.strength, CleanStrength.auto);
      expect(junk.fixTuning, isTrue);
      expect(o.tag, 'Strong');
      expect(const CleanOptions().tag, '');
    });

    test('the report crosses the isolate intact', () {
      final r = CleanReport()
        ..notes.add('Tuning: moved +36 cents to A440')
        ..tuned = true
        ..shiftMin = 36
        ..debug = {'harshV': 1.5};
      final back = CleanReport.fromJson(r.toJson());
      expect(back.notes, r.notes);
      expect(back.tuned, isTrue);
      expect(back.shiftMin, 36);
    });
  });

  group('card', () {
    for (final width in [560.0, 1700.0]) {
      testWidgets('fits at $width px, with a result', (t) async {
        final d = zaagTempDir('cleanify_card_');
        final c = CleanifyService.forTest()
          ..settingsPath = '${d.path}\\cleanify.json';
        c.result = CleanResult(
          '${d.path}\\A very long song name that goes on and on.mp3',
          '${d.path}\\A very long song name that goes on and on (Cleanify).mp3',
          const CleanOptions(),
          CleanReport()
            ..notes.addAll([
              'Tuning: moved +23 to +41 cents to A440 (it drifted 17 cents)',
              'Harshness: 2-6 kHz eased 1.3 dB under vocals, 0.0 dB elsewhere',
            ]),
          12,
        );
        t.view.physicalSize = Size(width, 1400);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          FluentApp(
            theme: FluentThemeData.dark(),
            home: ScaffoldPage.scrollable(
              children: [
                CleanifyCard(service: c, currentSong: '${d.path}\\Song.mp3'),
              ],
            ),
          ),
        );
        await t.pump();
        expect(t.takeException(), isNull);
        expect(find.text('Cleanify a song…'), findsOneWidget);
        expect(find.text("Cleanify Zaagify's song"), findsOneWidget);
        expect(find.textContaining('Saved A very long'), findsOneWidget);
        expect(find.text('Preview'), findsOneWidget);
        // Strength: picked and saved (to the temp file only).
        await t.tap(find.text('Auto').first);
        await t.pumpAndSettle();
        await t.tap(find.text('Strong').last);
        await t.pumpAndSettle();
        expect(c.options.strength, CleanStrength.strong);
        expect(File(c.settingsPath).existsSync(), isTrue);
        expect(t.takeException(), isNull);
      });
    }
  });

  // The stream channel the preview player would use (unused here).
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('v4w/stream'),
          (_) async => null,
        );
  });
}
