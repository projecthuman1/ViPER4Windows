// Kick pools whose kicks carry about the same share of sub: the sub
// balance of a kick (kickSubRatioDb) and the pool pick (balancedPool), and,
// when ffmpeg and the installed kicks are there, a whole job's pool.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';

/// A kick at [sr]: a 55 Hz body ([body] of it) and a 1.5 kHz tone with
/// noise ([edge] of it), after [lead] seconds of silence.
Float32List _kick(
  int sr, {
  double body = 1,
  double edge = 0.1,
  double lead = 0,
}) {
  final n = (0.4 * sr).round();
  final x = Float32List(n * 2);
  final rnd = math.Random(3);
  final l = (lead * sr).round();
  for (var i = l; i < n; i++) {
    final t = (i - l) / sr;
    final v =
        body * math.exp(-t * 9) * math.sin(2 * math.pi * 55 * t) +
        edge *
            math.exp(-t * 25) *
            (math.sin(2 * math.pi * 1500 * t) +
                0.4 * (rnd.nextDouble() * 2 - 1));
    x[2 * i] = x[2 * i + 1] = v;
  }
  return x;
}

void main() {
  group('kickSubRatioDb', () {
    for (final sr in [16000, 44100]) {
      test('a 55 Hz body kick against a 1.5 kHz-heavy one (sr $sr)', () {
        final deep = kickSubRatioDb(_kick(sr), sr);
        final thin = kickSubRatioDb(_kick(sr, body: 0.15, edge: 1), sr);
        expect(deep - thin, greaterThan(8));
        // Mostly sub: close to the full level.
        expect(deep, inInclusiveRange(-3, 0.01));
      });
    }

    test('measured from the loudest sample in the first 50 ms', () {
      const sr = 16000;
      final a = kickSubRatioDb(_kick(sr), sr);
      final b = kickSubRatioDb(_kick(sr, lead: 0.02), sr);
      expect(b, closeTo(a, 0.5));
    });

    test('silence and an empty kick give 0', () {
      expect(kickSubRatioDb(Float32List(0), 16000), 0);
      expect(kickSubRatioDb(Float32List(1600), 16000), 0);
    });
  });

  group('balancedPool', () {
    test('leaves out the kick far from the others', () {
      expect(balancedPool([-1.8, -13.5, -1.4], 3), [0, 2]);
      expect(balancedPool([-13, -12, -1, -14], 3), [0, 1, 3]);
    });

    test('takes at most size, in pick order', () {
      expect(balancedPool([-2, -3, -2.5, -1, -4, -3.5], 3), [0, 1, 2]);
      expect(balancedPool([-2, -3, -2.5], 1), [0]);
    });

    test('too few within tol: the nearest others within wide', () {
      // Anchor -5 (the second fullest): -5 and -9 are within 4 dB; 0 (5 dB
      // off) fills the pool, -16 (11 dB off) never does.
      expect(balancedPool([0, -5, -9, -16], 3), [0, 1, 2]);
      expect(balancedPool([0, -5, -9, -16], 3, wide: 4.5), [1, 2]);
      // The nearest first: anchor -10, two places left, -16 (6 dB off)
      // and -16.5 before -17.
      expect(balancedPool([-10, -9, -17, -16.5, -16], 4), [0, 1, 3, 4]);
    });

    test('leans to the full kicks: a thin one is left out first', () {
      // Six candidates like a slow kick pool: anchor -4.6 (second fullest);
      // -10.5 and -13.1 are out, -8.3 is in.
      expect(balancedPool([-4.6, -10.5, -5.6, -13.1, -8.3, -4.3], 3), [
        0,
        2,
        4,
      ]);
    });

    test('one candidate, or none', () {
      expect(balancedPool([-7], 3), [0]);
      expect(balancedPool([-7], 0), [0]);
      expect(balancedPool(const [], 3), isEmpty);
    });
  });

  final kickDir = Directory(
    Platform.environment['ZAAG_KICKS'] ??
        r'C:\Program Files\ViPER4Windows\kicks',
  );
  test(
    "a job's kick pool sits within the balance limits",
    () async {
      final dir = zaagTempDir('zaag_pool_');
      // A 160 BPM song: a kick-drum thump and hats on a low noise bed.
      const sr = 44100, bpm = 160.0, secs = 40;
      final x = Float32List(sr * secs * 2);
      final rnd = math.Random(7);
      for (var i = 0; i < sr * secs; i++) {
        final t = i / sr;
        final ph = t % (60 / bpm);
        final v =
            0.6 * math.exp(-ph * 30) * math.sin(2 * math.pi * 60 * ph) +
            0.05 * (rnd.nextDouble() * 2 - 1) +
            0.15 * math.sin(2 * math.pi * 98 * t);
        x[2 * i] = x[2 * i + 1] = v;
      }
      final song = '${dir.path}${Platform.pathSeparator}song.wav';
      await encodeFile(_ffmpeg, x, sr, song);
      final kicks = [
        for (final f in kickDir.listSync(recursive: true))
          if (f is File && f.path.toLowerCase().endsWith('.wav'))
            () {
              final name = f.uri.pathSegments.last.replaceAll(
                RegExp(r'\.wav$', caseSensitive: false),
                '',
              );
              return ZaagKick(f.path, name, keyFromName(name), builtIn: true);
            }(),
      ];
      for (final style in ['Uptempo', 'Hardstyle', 'Slowtempo']) {
        final r = await runZaagify(
          ffmpeg: _ffmpeg,
          input: song,
          output: '${dir.path}${Platform.pathSeparator}out_$style.mp3',
          kicks: kicks,
          o: preset(style),
        );
        expect(r.banks, inInclusiveRange(1, 3));
        final ratios = <double>[];
        for (final name in r.bankNames) {
          final k = kicks.firstWhere((k) => k.name == name);
          ratios.add(
            kickSubRatioDb(
              await decodeFile(
                _ffmpeg,
                k.path,
                sr: zaagSampleRate,
                channels: 2,
              ),
              zaagSampleRate,
            ),
          );
        }
        // Every kick within tol (4 dB) or, filling up, wide (8 dB) of the
        // anchor. (The slow kicks span 10 dB of sub balance.)
        final spread = ratios.reduce(math.max) - ratios.reduce(math.min);
        expect(spread, lessThanOrEqualTo(12), reason: '$style: $ratios');
      }
    },
    skip: !kickDir.existsSync() || !File(_ffmpeg).existsSync(),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
