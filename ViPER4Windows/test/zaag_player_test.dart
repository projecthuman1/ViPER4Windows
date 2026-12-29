import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('v4w/stream');
  const sr = ZaagPlayer.sr;
  final calls = <MethodCall>[];
  var remaining = 10.0; // what 'clipRemaining' answers
  // The next call of [holdMethod] waits for [hold] (a slow send).
  String? holdMethod;
  Completer<void>? hold;

  setUp(() {
    calls.clear();
    remaining = 10.0;
    holdMethod = null;
    hold = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == holdMethod) {
            holdMethod = null;
            await hold!.future;
          }
          return call.method == 'clipRemaining' ? remaining : null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  // [seconds] of stereo at a constant [v].
  Float32List constant(double seconds, double v) =>
      Float32List((seconds * sr).round() * 2)
        ..fillRange(0, (seconds * sr).round() * 2, v);

  Float32List lastClip() =>
      calls.lastWhere((c) => c.method == 'playClip').arguments['pcm']
          as Float32List;

  test('parts in another order: it goes on at the same second', () async {
    final p = ZaagPlayer(channel: channel);
    p.debugSetPcm('a.mp3', constant(10, 0.25));
    await p.load('', 'a.mp3');
    await p.play(from: 4);
    final other = constant(12, 0.5);
    await p.setOrder(other);
    expect(p.playing, isTrue);
    expect(p.duration, 12);
    expect(p.position, closeTo(4, 0.3));
    expect(lastClip().first, 0.5);
    expect(lastClip().length / 2 / sr, closeTo(8, 0.3));
    // The live mix goes on being made under it, unheard.
    p.setLive(constant(10, 0.75));
    expect(identical(p.heard, other), isTrue);
    expect(p.unmoved!.first, 0.75);
    await p.pause();
    // Shorter than where it stands; then as it was.
    await p.setOrder(constant(2, 0.5));
    expect(p.position, lessThanOrEqualTo(2));
    await p.setOrder(null);
    expect(p.duration, 10);
    await p.play(from: 1);
    expect(lastClip().first, 0.75);
    // Another file starts in its own order.
    await p.setOrder(other);
    await p.load('', 'a.mp3');
    expect(p.duration, 10);
    p.dispose();
  });

  test('a loop clip: whole repeats, at least 60 s, faded joins', () {
    final seg = constant(1.25, 0.5);
    final clip = ZaagPlayer.loopClip(seg);
    final frames = seg.length ~/ 2;
    expect(clip.length % seg.length, 0);
    final repeats = clip.length ~/ seg.length;
    expect(repeats / sr * frames, greaterThanOrEqualTo(60 - 1e-9));
    expect(repeats, 48);
    for (var r = 1; r < repeats; r++) {
      final j = 2 * frames * r;
      // The last frame before the join and the first after it are close
      // to silent; the middle of the repeat is untouched.
      expect(clip[j - 2].abs(), lessThan(0.01));
      expect(clip[j].abs(), lessThan(0.01));
      expect(clip[j + frames], closeTo(0.5, 1e-6));
    }
    // Equal power: in and out add up to one at mirrored frames.
    final fade = (ZaagPlayer.loopFadeSec * sr).round();
    for (var i = 0; i < fade; i++) {
      final gin = clip[2 * i] / 0.5;
      final gout = clip[2 * (frames - fade + i)] / 0.5;
      expect(gin * gin + gout * gout, closeTo(1, 1e-3));
    }
    // A long stretch still repeats (twice).
    expect(ZaagPlayer.loopClip(constant(40, 0.1)).length, 2 * 40 * sr * 2);
  });

  test('play a loop; ending it plays straight on', () async {
    final p = ZaagPlayer();
    p.debugSetPcm('a.mp3', constant(10, 0.25));
    await p.load('ffmpeg', 'a.mp3');
    expect(p.ready, isTrue);
    expect(p.duration, closeTo(10, 1e-9));
    await p.playLoop(2, 4);
    expect(p.loop, (2.0, 4.0));
    expect(
      calls.map((c) => c.method),
      containsAllInOrder(['stopClips', 'playClip']),
    );
    expect(lastClip().length, 30 * 2 * sr * 2); // 60 s of a 2 s loop
    expect(p.position, inInclusiveRange(2, 4));
    await p.stopLoop();
    expect(p.loop, isNull);
    expect(p.playing, isTrue);
    // Straight on: the rest of the song from where the loop was.
    expect(lastClip().length, lessThanOrEqualTo(8 * sr * 2));
    await p.pause();
    expect(p.playing, isFalse);
    p.dispose();
  });

  test('the loop is sent again when its clip runs out', () async {
    final p = ZaagPlayer();
    p.debugSetPcm('a.mp3', constant(4, 0.25));
    await p.load('ffmpeg', 'a.mp3');
    await p.playLoop(0, 1);
    final sent = calls.where((c) => c.method == 'playClip').length;
    remaining = 0;
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(
      calls.where((c) => c.method == 'playClip').length,
      greaterThan(sent),
    );
    expect(p.playing, isTrue);
    expect(p.loop, (0.0, 1.0));
    await p.stop();
    p.dispose();
  });

  test('keep the render before, and switch between them', () async {
    final p = ZaagPlayer();
    p.debugSetPcm('a.mp3', constant(5, 0.5));
    await p.load('ffmpeg', 'a.mp3');
    expect(p.hasPrevious, isFalse);
    // The remake: the same file again, keeping the one before.
    p.debugSetPcm('a.mp3', constant(6, -0.25));
    await p.load('ffmpeg', 'a.mp3', keepPrevious: true);
    expect(p.hasPrevious, isTrue);
    expect(p.hearingPrevious, isFalse);
    expect(p.duration, closeTo(6, 1e-9));

    await p.play(from: 1);
    calls.clear();
    await p.toggleAB();
    expect(p.hearingPrevious, isTrue);
    expect(p.duration, closeTo(5, 1e-9));
    expect(calls.map((c) => c.method).toList(), ['stopClips', 'playClip']);
    final clip = lastClip();
    expect(clip.first, closeTo(0.5, 1e-4)); // the render before
    // Same position: the rest of the 5 s from about 1 s.
    expect(clip.length / 2 / sr, closeTo(4, 0.1));
    await p.toggleAB();
    expect(p.hearingPrevious, isFalse);
    expect(lastClip().first, closeTo(-0.25, 1e-6));

    // A/B while looping keeps the loop.
    await p.playLoop(1, 2);
    await p.toggleAB();
    expect(p.loop, (1.0, 2.0));
    expect(lastClip().length, closeTo(60 * sr * 2, 0.05 * sr * 2));
    expect(lastClip()[sr], closeTo(0.5, 1e-4));

    // Another song: nothing to compare with.
    p.debugSetPcm('b.mp3', constant(3, 0.1));
    await p.load('ffmpeg', 'b.mp3');
    expect(p.hasPrevious, isFalse);
    expect(p.hearingPrevious, isFalse);
    expect(p.loop, isNull);
    p.dispose();
  });

  test('playing from the end stops instead of playing on', () async {
    final p = ZaagPlayer();
    p.debugSetPcm('a.mp3', constant(3, 0.25));
    await p.load('ffmpeg', 'a.mp3');
    await p.play(from: 1);
    expect(p.playing, isTrue);
    await p.play(from: 3);
    expect(p.playing, isFalse);
    expect(calls.last.method, 'stopClips');
    expect(p.position, closeTo(3, 1e-9));
    p.dispose();
  });

  test('A/B while stopped only moves which render plays next', () async {
    final p = ZaagPlayer();
    p.debugSetPcm('a.mp3', constant(5, 0.5));
    await p.load('ffmpeg', 'a.mp3');
    p.debugSetPcm('a.mp3', constant(2, -0.25));
    await p.load('ffmpeg', 'a.mp3', keepPrevious: true);
    await p.seek(1.5);
    calls.clear();
    await p.toggleAB();
    expect(calls, isEmpty);
    expect(p.position, closeTo(1.5, 1e-9));
    await p.seek(4);
    await p.toggleAB(); // back to the 2 s render: the position is clamped
    expect(p.position, closeTo(2, 1e-9));
    p.dispose();
  });

  group('a request while a clip is still being sent', () {
    List<String> methods() => [for (final c in calls) c.method];

    test('pause: the clip is stopped and never started', () async {
      final p = ZaagPlayer();
      p.debugSetPcm('a.mp3', constant(10, 0.25));
      await p.load('ffmpeg', 'a.mp3');
      calls.clear();
      holdMethod = 'playClip';
      hold = Completer<void>();
      final f = p.play(from: 2);
      await pumpEventQueue();
      expect(methods(), ['stopClips', 'playClip']);
      // On its way counts as playing (Space pauses, not plays again).
      expect(p.playing, isTrue);
      expect(p.position, closeTo(2, 1e-9));
      await p.pause();
      hold!.complete();
      await f;
      expect(p.playing, isFalse);
      expect(methods(), ['stopClips', 'playClip', 'stopClips']);
      expect(p.position, closeTo(2, 1e-9));
      p.dispose();
    });

    test('pause before the clip went out: it is not sent', () async {
      final p = ZaagPlayer();
      p.debugSetPcm('a.mp3', constant(10, 0.25));
      await p.load('ffmpeg', 'a.mp3');
      calls.clear();
      holdMethod = 'stopClips';
      hold = Completer<void>();
      final f = p.play(from: 1);
      await pumpEventQueue();
      await p.pause();
      hold!.complete();
      await f;
      expect(p.playing, isFalse);
      expect(methods(), ['stopClips', 'stopClips']);
      p.dispose();
    });

    test('the loop sent again while pausing: it stays paused', () async {
      final p = ZaagPlayer();
      p.debugSetPcm('a.mp3', constant(10, 0.25));
      await p.load('ffmpeg', 'a.mp3');
      await p.playLoop(2, 4);
      holdMethod = 'playClip';
      hold = Completer<void>();
      final f = p.seek(3); // inside the loop: its clip is sent again
      await pumpEventQueue();
      await p.pause();
      final at = p.position;
      hold!.complete();
      await f;
      expect(p.playing, isFalse);
      expect(p.loop, isNull);
      expect(calls.last.method, 'stopClips');
      expect(p.position, closeTo(at, 1e-9));
      p.dispose();
    });

    test('A/B during the first send: the render chosen plays', () async {
      final p = ZaagPlayer();
      p.debugSetPcm('a.mp3', constant(5, 0.5));
      await p.load('ffmpeg', 'a.mp3');
      p.debugSetPcm('a.mp3', constant(6, -0.25));
      await p.load('ffmpeg', 'a.mp3', keepPrevious: true);
      holdMethod = 'playClip';
      hold = Completer<void>();
      final f = p.play(from: 1);
      await pumpEventQueue();
      await p.toggleAB();
      hold!.complete();
      await f;
      expect(p.hearingPrevious, isTrue);
      expect(p.playing, isTrue);
      expect(lastClip().first, closeTo(0.5, 1e-4)); // the render before
      expect(lastClip().length / 2 / sr, closeTo(4, 0.01)); // from 1 s
      await p.stop();
      p.dispose();
    });
  });

  group('what is heard', () {
    // Answers as the engine does: [late] seconds after the clip was sent.
    var late = 0.1;
    double? told; // what it answers instead
    var known = true;
    Completer<void>? gate; // an answer waits for it
    var asked = false; // and one does
    final since = Stopwatch();
    setUp(() {
      late = 0.1;
      told = null;
      known = true;
      gate = null;
      asked = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'playClip') {
              since
                ..reset()
                ..start();
            }
            if (call.method != 'clipClock') {
              return call.method == 'clipRemaining' ? remaining : null;
            }
            final answer = !known
                ? null
                : told ?? since.elapsedMicroseconds / 1e6 - late;
            if (gate case final g?) {
              asked = true;
              await g.future;
            }
            return answer;
          });
    });

    Future<ZaagPlayer> player({double delay = 0, double sec = 10}) async {
      final p = ZaagPlayer(outputDelay: () => delay);
      p.debugSetPcm('a.mp3', constant(sec, 0.25));
      await p.load('ffmpeg', 'a.mp3');
      return p;
    }

    Future<void> wait(int ms) =>
        Future<void>.delayed(Duration(milliseconds: ms));

    test('measured shortly after the start, then on every poll', () async {
      final p = await player();
      expect(p.heardPosition, 0);
      await p.play(from: 2);
      expect(p.heardPosition, 2); // nothing is out yet
      expect(calls.where((c) => c.method == 'clipClock'), isEmpty);
      await wait(200);
      expect(calls.where((c) => c.method == 'clipClock'), hasLength(1));
      expect(calls.last.arguments, {'tag': 'zaag'});
      expect(p.position - p.heardPosition, closeTo(0.1, 0.015));
      late = 0.16; // (the output opened again)
      await wait(150);
      expect(p.position - p.heardPosition, closeTo(0.16, 0.015));
      await p.pause();
      expect(p.heardPosition, p.position);
      calls.clear();
      await wait(300);
      expect(calls, isEmpty);
      p.dispose();
    });

    test('an engine that can\'t tell: a fixed way to the speaker', () async {
      known = false;
      final p = await player();
      await p.play(from: 1);
      await wait(200);
      expect(p.position - p.heardPosition, closeTo(ZaagPlayer.heardLag, 0.005));
      expect(p.songTimeAt(null), isNull);
      await p.stop();
      p.dispose();
    });

    test('ViPER\'s own delay: off both, once', () async {
      final p = await player(delay: 0.05);
      await p.play(from: 1);
      await wait(250);
      expect(p.position - p.heardPosition, closeTo(0.15, 0.015));
      final raw = since.elapsedMicroseconds / 1e6 - late;
      expect(p.songTimeAt(raw), closeTo(1 + raw - 0.05, 1e-9));
      expect(p.songTimeAt(raw)!, closeTo(p.heardPosition, 0.01));
      await p.stop();
      p.dispose();
    });

    test('heard clip time to the place in the song', () async {
      final p = await player();
      expect(p.songTimeAt(1), isNull); // not playing
      await p.play(from: 3);
      expect(p.songTimeAt(0), closeTo(3, 1e-9));
      expect(p.songTimeAt(1.5), closeTo(4.5, 1e-9));
      expect(p.songTimeAt(-0.03), closeTo(2.97, 1e-9)); // before any sound
      expect(p.songTimeAt(100), closeTo(10, 1e-9)); // not past the end
      // In a loop its rounds come off, wherever the clip started in it.
      await p.playLoop(2, 4);
      expect(p.songTimeAt(1.5), closeTo(3.5, 1e-9));
      expect(p.songTimeAt(2.5), closeTo(2.5, 1e-9));
      expect(p.songTimeAt(41), closeTo(3, 1e-6));
      expect(p.songTimeAt(-0.04), closeTo(1.96, 1e-9)); // early, not the end
      await p.seek(3.5);
      expect(p.songTimeAt(0), closeTo(3.5, 1e-9));
      expect(p.songTimeAt(1), closeTo(2.5, 1e-9));
      await p.stop();
      expect(p.songTimeAt(1), isNull);
      p.dispose();
    });

    test('an answer for the clip before says nothing', () async {
      final p = await player();
      await p.play(from: 1);
      await wait(200);
      final was = p.position - p.heardPosition;
      // The next answer is wrong for the clip that follows, and late.
      told = -5;
      gate = Completer<void>();
      while (!asked) {
        await wait(10);
      }
      await p.play(from: 4);
      gate!.complete();
      gate = null;
      told = null;
      await wait(50);
      expect(p.position - p.heardPosition, lessThan(was + 0.01));
      await p.stop();
      p.dispose();
    });
    test('an answer for the clip before says nothing', () async {
      final p = await player();
      await p.play(from: 1);
      await wait(200);
      holdMethod = null;
      final was = p.position - p.heardPosition;
      told = -5;
      final f = p.play(from: 4); // (sent while the poll may ask)
      await f;
      told = null;
      await wait(20);
      expect(p.position - p.heardPosition, lessThanOrEqualTo(was + 0.01));
      await p.stop();
      p.dispose();
    });
  });

  test('disposed while loading: it never gets ready or plays', () async {
    final p = ZaagPlayer();
    p.debugSetPcm('a.mp3', constant(3, 0.25));
    await p.load('ffmpeg', 'a.mp3');
    await p.play(from: 0);
    holdMethod = 'stopClips';
    hold = Completer<void>();
    final f = p.load('ffmpeg', 'a.mp3'); // stops first: that waits
    await pumpEventQueue();
    p.dispose();
    hold!.complete();
    await f; // no "used after being disposed"
    expect(p.ready, isFalse);
    calls.clear();
    await p.play(from: 0);
    await p.playLoop(0, 1);
    expect(calls, isEmpty);
  });

  test('its clips are tagged, so stopping leaves TTS and sounds on', () async {
    final p = ZaagPlayer();
    p.debugSetPcm('a.mp3', constant(3, 0.25));
    await p.load('ffmpeg', 'a.mp3');
    await p.play(from: 0);
    await p.stop();
    expect(calls, isNotEmpty);
    for (final c in calls) {
      expect((c.arguments as Map)['tag'], 'zaag', reason: c.method);
    }
    p.dispose();
  });
}
