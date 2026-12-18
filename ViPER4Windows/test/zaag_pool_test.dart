// Kick pools whose kicks carry about the same share of sub: the sub
// balance of a kick (kickSubRatioDb) and the pool pick (balancedPool), and,
// when ffmpeg and the installed kicks are there, a whole job's pool.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_kick_tune.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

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

/// A 0.8 s G1 kick at 44.1 kHz (a 49 Hz tail) with a tonal top of [f] Hz,
/// [gDb] against the tail's start. The top dies 4 times as fast, so
/// [kickTop] measures it about 10.5 dB below [gDb] (with [topDecay] 12).
Float32List _toppedKick(double f, double gDb, {double topDecay = 12}) {
  const sr = 44100;
  final n = (0.8 * sr).round();
  final x = Float32List(n * 2);
  final g = math.pow(10, gDb / 20);
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    final v =
        math.exp(-3 * t) * math.sin(2 * math.pi * 49 * t) +
        g * math.exp(-topDecay * t) * math.sin(2 * math.pi * f * t);
    x[2 * i] = x[2 * i + 1] = 0.5 * v;
  }
  return x;
}

void main() {
  group('kickTopRubs', () {
    test('a top a semitone over the tail rubs; a fifth or a faint one not', () {
      const sr = 44100;
      // G#5 over a G tail: a minor 9th, close to the body.
      expect(kickTopRubs(_toppedKick(830.6, 6), sr, 7), isTrue);
      final semi = kickTop(_toppedKick(830.6, 6), sr, 7);
      expect(semi.interval, closeTo(1, 0.05));
      // C#5: the tritone.
      expect(kickTopRubs(_toppedKick(554.4, 6), sr, 7), isTrue);
      // D5: the fifth, which sits in every chord the root plays.
      expect(kickTopRubs(_toppedKick(587.3, 6), sr, 7), isFalse);
      // About 10 and 11 dB down still rubs (Slow Kick 07 and 08 are
      // there); about 14 dB down is faint enough.
      final ten = _toppedKick(830.6, 0.5);
      expect(kickTop(ten, sr, 7).db, closeTo(-10, 0.5));
      expect(kickTopRubs(ten, sr, 7), isTrue);
      final eleven = _toppedKick(830.6, -0.5);
      expect(kickTop(eleven, sr, 7).db, closeTo(-11, 0.5));
      expect(kickTopRubs(eleven, sr, 7), isTrue);
      final faint = _toppedKick(830.6, -3.5);
      expect(kickTop(faint, sr, 7).db, closeTo(-14, 0.5));
      expect(kickTopRubs(faint, sr, 7), isFalse);
    });

    test('no note, or no kick, never rubs', () {
      expect(kickTopRubs(_toppedKick(830.6, 6), 44100, null), isFalse);
      expect(kickTopRubs(Float32List(0), 44100, 7), isFalse);
      // Shorter than 50 ms.
      expect(kickTopRubs(Float32List(2 * 2000), 44100, 7), isFalse);
    });

    test('a pitch-swept kick with no top neither crashes nor rubs', () {
      // A sine sweeping down from f0 to fe (time constant tau), decaying
      // over 0.5 s: its skirt falls all the way through 150 Hz.
      Float32List swept(double f0, double fe, double tau) {
        const sr = 44100;
        final x = Float32List(2 * (0.8 * sr).round());
        var ph = 0.0;
        for (var i = 0; i < x.length ~/ 2; i++) {
          final t = i / sr;
          ph += 2 * math.pi * (fe + (f0 - fe) * math.exp(-t / tau)) / sr;
          final v = math.exp(-t / 0.5) * math.sin(ph);
          x[2 * i] = v;
          x[2 * i + 1] = v;
        }
        return x;
      }

      for (final (f0, fe, tau) in [
        (250.0, 41.0, 0.04),
        (400.0, 55.0, 0.06),
        (400.0, 39.0, 0.06),
        (400.0, 41.0, 0.1),
        (250.0, 46.0, 0.1),
        (250.0, 49.0, 0.1),
        (250.0, 55.0, 0.1),
      ]) {
        final k = swept(f0, fe, tau);
        for (var pc = 0; pc < 12; pc++) {
          final t = kickTop(k, 44100, pc);
          expect(t.interval.isFinite, isTrue, reason: '$f0 $fe $tau');
          expect(kickTopRubs(k, 44100, pc), isFalse, reason: '$f0 $fe $tau');
        }
      }
    });
  });

  group('kickTopFits', () {
    const sr = 44100;
    test('a 9th never fits; a third only in its own mode', () {
      // Over a G tail: A (a 9th), B (a major third), A# (a minor third).
      for (final minor in [true, false]) {
        expect(kickTopFits(_toppedKick(880, 6), sr, 7, minor: minor), isFalse);
      }
      expect(kickTopFits(_toppedKick(987.8, 6), sr, 7, minor: true), isFalse);
      expect(kickTopFits(_toppedKick(987.8, 6), sr, 7, minor: false), isTrue);
      expect(kickTopFits(_toppedKick(932.3, 6), sr, 7, minor: true), isTrue);
      expect(kickTopFits(_toppedKick(932.3, 6), sr, 7, minor: false), isFalse);
      // The fifth fits both; so does a faint 9th, or a kick with no note.
      for (final minor in [true, false]) {
        expect(kickTopFits(_toppedKick(587.3, 6), sr, 7, minor: minor), isTrue);
        expect(kickTopFits(_toppedKick(880, -12), sr, 7, minor: minor), isTrue);
        expect(
          kickTopFits(_toppedKick(880, 6), sr, null, minor: minor),
          isTrue,
        );
        expect(kickTopFits(Float32List(0), sr, 7, minor: minor), isTrue);
      }
    });

    test('a top loud only in the attack counts', () {
      // A 9th that dies within 50 ms: under -6 dB over 0.3 s, loud in the
      // first 0.1 s.
      final k = _toppedKick(880, 12, topDecay: 40);
      expect(kickTop(k, sr, 7).db, lessThan(kTopFitDb));
      expect(
        kickTop(k, sr, 7, seconds: 0.1).db,
        greaterThanOrEqualTo(kTopFitDb),
      );
      expect(kickTopFits(k, sr, 7, minor: true), isFalse);
    });

    test('read against the tail as heard, not a name a semitone off', () {
      // A G tail (49 Hz) named G#, with a B top: over the name a minor
      // third (fits a minor key), over the tail it plays a major third.
      final k = _toppedKick(987.8, 6);
      expect(kickTopFits(k, sr, 8, minor: true), isTrue);
      final pc = heardKickPc(k, sr, 60 / 150, 8);
      expect(pc, 7);
      expect(kickTopFits(k, sr, pc, minor: true), isFalse);
    });
  });

  group('fitting kicks first', () {
    Future<bool> Function(String) inSet(Set<String> s) =>
        (k) async => s.contains(k);
    test('poolCandidates sorts the fitting ones first, drops none', () async {
      final near = 'abcdef'.split('');
      expect(
        await poolCandidates(
          near,
          inSet({'b'}),
          poolSize: 3,
          fits: inSet({'c', 'e', 'f'}),
        ),
        ['c', 'e', 'f', 'a', 'd'],
      );
      // No fitting kick: the order as before.
      expect(
        await poolCandidates(near, inSet({}), poolSize: 3, fits: inSet({})),
        near,
      );
    });

    test('cleanKicksFirst tops fitting ones up from the wider kicks', () async {
      // The Latin pool on Claim it (Am): near 02 A#, 04 G, 03 F# (clean),
      // 07 G# and 08 F# (clean, top fits but rubs), 12 G# (gritty); wider
      // 10 F (clean, fits), 06 F (rubs). A rubbing kick is no fitting one
      // (poolCandidates drops it): 10 F tops 04 G up.
      Future<bool> gritty(String k) async => k == '12';
      final got = await cleanKicksFirst(
        ['02', '07', '04', '12', '08', '03'],
        gritty,
        poolSize: 3,
        wider: ['06', '10'],
        rubs: inSet({'06', '07', '08'}),
        fits: inSet({'04', '07', '08', '10', '12'}),
      );
      expect(got, ['04', '10', '02', '07', '08', '03']);
      expect(await poolCandidates(got, inSet({'07', '08'}), poolSize: 3), [
        '04',
        '10',
        '02',
        '03',
      ]);
      // Without fits: as before (the near clean ones fill the pool).
      expect(
        await cleanKicksFirst(
          ['02', '04', '12', '03'],
          gritty,
          poolSize: 3,
          wider: ['06', '10'],
          rubs: inSet({'06'}),
        ),
        ['02', '04', '03'],
      );
      // Too few clean ones, fitting or not: the wider misfits, then the
      // gritty ones.
      expect(
        await cleanKicksFirst(
          ['g1', 'c1'],
          (k) async => k.startsWith('g'),
          poolSize: 3,
          wider: ['c9'],
          fits: inSet({}),
        ),
        ['c1', 'c9'],
      );
      expect(
        await cleanKicksFirst(
          ['g1', 'c1'],
          (k) async => k.startsWith('g'),
          poolSize: 3,
          fits: inSet({'c1'}),
        ),
        ['c1', 'g1'],
      );
    });
  });

  group('poolCandidates', () {
    test('keeps the first 6 clean kicks, tops up only when short', () async {
      var asked = 0;
      Future<bool> Function(String) rubsIn(Set<String> rub) => (k) async {
        asked++;
        return rub.contains(k);
      };
      final near = 'abcdefghij'.split('');
      expect(await poolCandidates(near, rubsIn({'b', 'e'}), poolSize: 3), [
        'a',
        'c',
        'd',
        'f',
        'g',
        'h',
      ]);
      // Asked in order, only until 6 clean ones were found.
      expect(asked, 8);
      // Too few clean: topped up with the rubbing ones, in order.
      expect(
        await poolCandidates(['a', 'b', 'c'], rubsIn({'b', 'c'}), poolSize: 3),
        ['a', 'b', 'c'],
      );
      expect(
        await poolCandidates(
          ['a', 'b', 'c'],
          rubsIn({'a', 'b', 'c'}),
          poolSize: 1,
        ),
        ['a'],
      );
      // None rubbing: the first 6, as before.
      expect(await poolCandidates(near, rubsIn({}), poolSize: 3), [
        'a',
        'b',
        'c',
        'd',
        'e',
        'f',
      ]);
      expect(await poolCandidates(<String>[], rubsIn({}), poolSize: 3), []);
    });
  });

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
  final noKicks = !kickDir.existsSync() || !File(_ffmpeg).existsSync();

  test(
    'the installed slow kicks: 05 to 09 rub, the others not',
    () async {
      final slow = {
        for (final f in kickDir.listSync(recursive: true))
          if (f is File &&
              RegExp(r'^Slow Kick \d\d').hasMatch(f.uri.pathSegments.last))
            f.uri.pathSegments.last.replaceAll(
              RegExp(r'\.wav$', caseSensitive: false),
              '',
            ): f.path,
      };
      final rubbing = <String>[];
      for (final MapEntry(key: name, value: path) in slow.entries) {
        final x = await decodeFile(
          _ffmpeg,
          path,
          sr: zaagSampleRate,
          channels: 2,
        );
        if (kickTopRubs(x, zaagSampleRate, keyFromName(name))) {
          rubbing.add(name.substring(0, 'Slow Kick 00'.length));
        }
      }
      rubbing.sort();
      // 05/06/07/08: a tritone top (at 0 to -11 dB); 09: a minor 9th.
      // 04 and 10 carry a fifth, 01/03/11 a third, 02 a whole tone, 12 a
      // fifth: all at home in the chord.
      expect(rubbing, [
        'Slow Kick 05',
        'Slow Kick 06',
        'Slow Kick 07',
        'Slow Kick 08',
        'Slow Kick 09',
      ]);
    },
    skip:
        noKicks ||
        !File(
          '${kickDir.path}${Platform.pathSeparator}Slow Kick 09 G.wav',
        ).existsSync(),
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
      final decoded = <String, Float32List>{};
      Future<Float32List> raw(ZaagKick k) async => decoded[k.path] ??=
          await decodeFile(_ffmpeg, k.path, sr: zaagSampleRate, channels: 2);
      Future<bool> rubs(ZaagKick k) async {
        final x = await raw(k);
        return kickTopRubs(
          x,
          zaagSampleRate,
          k.keyPc ?? detectKickKey(x, zaagSampleRate),
        );
      }

      for (final style in ['Uptempo', 'Hardstyle', 'Slowtempo']) {
        final r = await runZaagify(
          ffmpeg: _ffmpeg,
          input: song,
          output: '${dir.path}${Platform.pathSeparator}out_$style.mp3',
          kicks: kicks,
          o: preset(style)..kickSource = KickSource.recorded,
        );
        expect(r.banks, inInclusiveRange(1, 3));
        final ratios = <double>[];
        for (final name in r.bankNames) {
          final k = kicks.firstWhere((k) => k.name == name);
          ratios.add(kickSubRatioDb(await raw(k), zaagSampleRate));
        }
        // Every kick within tol (4 dB) or, filling up, wide (8 dB) of the
        // anchor. (The slow kicks span 10 dB of sub balance.)
        final spread = ratios.reduce(math.max) - ratios.reduce(math.min);
        expect(spread, lessThanOrEqualTo(12), reason: '$style: $ratios');
        // No kick whose top rubs against its own note, as long as the
        // folder holds a pool of clean ones of that kind.
        final kind = preset(style).kickKind;
        var clean = 0;
        for (final k in kicks) {
          if (k.kind == kind && !await rubs(k)) clean++;
        }
        if (clean >= 3) {
          for (final name in r.bankNames) {
            final k = kicks.firstWhere((k) => k.name == name);
            expect(await rubs(k), isFalse, reason: '$style: $name');
          }
        }
      }
    },
    skip: noKicks,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
