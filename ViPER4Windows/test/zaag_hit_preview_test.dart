// The editor's volume (the player's level: live in the audio engine, or
// in each clip where the engine can't) and single kicks made to be heard
// on their own (tuned and filtered as the render plays them).
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_hit_preview.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('volume', () {
    const channel = MethodChannel('v4w/stream');
    final calls = <MethodCall>[];
    var live = true; // the engine answers setClipGain
    setUp(() {
      calls.clear();
      live = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'setClipGain') return live ? true : null;
            return call.method == 'clipRemaining' ? 10.0 : null;
          });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    Float32List song() => Float32List(ZaagPlayer.sr * 2 * 4);

    test('live: the engine sets the level, clips go out as they are', () async {
      final p = ZaagPlayer();
      p.debugSetPcm('a', song());
      await p.load('', 'a');
      await p.play(from: 0);
      expect(calls.where((c) => c.method == 'setClipGain'), isEmpty);
      calls.clear();
      await p.setVolume(0.4);
      expect(p.volume, 0.4);
      final g = calls.singleWhere((c) => c.method == 'setClipGain');
      expect(g.arguments['tag'], 'zaag');
      expect(g.arguments['gain'], 0.4);
      // Nothing sent again: the engine follows at once.
      expect(calls.where((c) => c.method == 'playClip'), isEmpty);
      await p.play(from: 1);
      final clip = calls.lastWhere((c) => c.method == 'playClip');
      expect(clip.arguments['gains'], [1.0]);
      await p.stop();
      p.dispose();
    });

    test(
      'without the engine\'s level: in the clip, sent again when let go',
      () async {
        live = false;
        final p = ZaagPlayer();
        p.debugSetPcm('a', song());
        await p.load('', 'a');
        await p.play(from: 0);
        calls.clear();
        await p.setVolume(0.5, apply: false); // dragging
        expect(calls.where((c) => c.method == 'playClip'), isEmpty);
        await p.setVolume(0.25); // let go
        final clip = calls.lastWhere((c) => c.method == 'playClip');
        expect(clip.arguments['gains'], [0.25]);
        await p.stop();
        p.dispose();
      },
    );

    test(
      'a kick on its own: its own tag, replacing the last, at the level',
      () async {
        final p = ZaagPlayer();
        await p.setVolume(0.6);
        calls.clear();
        await p.playHit(Float32List(64));
        final c = calls.single;
        expect(c.method, 'playClip');
        expect(c.arguments['tag'], ZaagPlayer.hitTag);
        expect(c.arguments['mode'], 'replace');
        expect(c.arguments['gains'], [0.6]);
        p.dispose();
      },
    );
  });

  group('kicks to hear', () {
    late Directory tmp;
    late ZaagService z;
    const sr = zaagSampleRate;
    // A 0.6 s kick: a click and an A1 (55 Hz) tail.
    Float32List kick() {
      final n = (0.6 * sr).round();
      final out = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final t = i / sr;
        final v =
            0.8 * math.exp(-t * 6) * math.sin(2 * math.pi * 55 * t) +
            (i < 200 ? 0.3 * math.sin(2 * math.pi * 2000 * t) : 0);
        out[2 * i] = v;
        out[2 * i + 1] = v;
      }
      return out;
    }

    final a = Analysis(
      bpm: 150,
      beats: [for (var i = 0; i < 65; i++) i * 0.4],
      downbeat: 0,
      key: const SongKey(9, true, 0.8),
      barDb: List.filled(16, -12.0),
      duration: 25.6,
    );
    late int decoded;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('zaag_hit');
      z = ZaagService.instance..settingsPath = '${tmp.path}/zaag.json';
      z.kicks = [ZaagKick('${tmp.path}/Kick 01 A.wav', 'Kick 01 A', 9)];
      decoded = 0;
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    ZaagResult result({List<String> banks = const ['Kick 01 A']}) => ZaagResult(
      output: '${tmp.path}/out.mp3',
      songBpm: 150,
      kickBpm: 150,
      speed: 1,
      kicksPerBeat: 1,
      key: 'Am',
      kickName: 'Kick 01 A',
      kickSemitones: 0,
      sections: 1,
      drops: 1,
      seconds: 1,
      stats: const RenderStats(0, 0, 0, 0, 0),
      bankNames: banks,
    );

    ZaagHitPreview preview() => ZaagHitPreview(
      z,
      decode: (k) async {
        decoded++;
        return kick();
      },
    );

    double rms(Float32List x, [int from = 0, int? to]) {
      var s = 0.0;
      final e = to ?? x.length;
      for (var i = from; i < e; i++) {
        s += x[i] * x[i];
      }
      return math.sqrt(s / math.max(1, e - from));
    }

    test(
      'one hit: as long as it rings, at 48 kHz, the kick decoded once',
      () async {
        final p = preview();
        final r = result();
        final pcm = await p.hit(r, a, const KickHit(1, 1, 0.3, 0.5));
        expect(pcm, isNotNull);
        final frames = pcm!.length ~/ 2;
        expect(frames / ZaagHitPreview.outRate, closeTo(0.32, 0.01));
        expect(rms(pcm), greaterThan(0.01));
        // A high-passed one is thinner; a second hit decodes nothing new.
        final thin = await p.hit(r, a, const KickHit(1, 1, 0.3, 0.5, hp: 400));
        expect(rms(thin!), lessThan(rms(pcm) * 0.7));
        expect(decoded, 1);
        // A note up plays another copy of the kick.
        final up = await p.hit(r, a, const KickHit(1, 1, 0.3, 0.5, shift: 3));
        expect(up, isNotNull);
        expect(up!.length, pcm.length);
      },
    );

    test('a kick far under the song\'s own note: up an octave, as in the '
        'edit', () async {
      double at(Float32List x, double hz) {
        const sr = ZaagHitPreview.outRate;
        var re = 0.0, im = 0.0;
        final from = (0.12 * sr).round(), n = (0.25 * sr).round();
        for (var i = 0; i < n; i++) {
          final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
          final v = w * (x[2 * (from + i)] + x[2 * (from + i) + 1]);
          re += v * math.cos(2 * math.pi * hz * i / sr);
          im += v * math.sin(2 * math.pi * hz * i / sr);
        }
        return math.sqrt(re * re + im * im);
      }

      // The song is on A: D is played on D2, not on D1 (a synthesized kick,
      // then one of the library).
      const d = KickHit(1, 1, 0.4, 0.5, step: 5);
      for (final banks in [
        [SynthBank(styleVoice('Uptempo'), 0).name],
        ['Kick 01 A'],
      ]) {
        final pcm = (await preview().hit(result(banks: banks), a, d))!;
        expect(
          at(pcm, 73.42),
          greaterThan(3 * at(pcm, 36.71)),
          reason: banks.first,
        );
      }
    });

    test('a kick no longer in the library: nothing', () async {
      final p = preview();
      final pcm = await p.hit(
        result(banks: ['Gone Kick']),
        a,
        const KickHit(1, 1, 0.3, 0.5),
      );
      expect(pcm, isNull);
    });

    test('a part\'s kicks alone: each where it plays', () async {
      final p = preview();
      final hits = [
        for (var i = 0; i < 8; i++) KickHit(2 + 0.4 * i, 1, 0.4, 0.5),
      ];
      final pcm = await p.kicks(result(), a, hits, 2, 4);
      expect(pcm, isNotNull);
      const out = ZaagHitPreview.outRate;
      // Kicks at 0, 0.4 ... 1.6 s into the clip: loud right after each.
      for (var i = 0; i < 5; i++) {
        final f = (0.4 * i * out).round();
        expect(rms(pcm!, 2 * f, 2 * (f + 400)), greaterThan(0.01));
      }
      expect(await p.kicks(result(), a, hits, 10, 12), isNull);
    });
  });
}
