// The sound of the kick designer, against an engine that takes what it is
// given in real time, as the app's does.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design_player.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

const sr = 48000;

/// A clip as the engine has it: all that came, and when it was played.
class Clip {
  final data = <double>[];
  double started = 0;
  int dry = 0;
  double gain = 1;
}

class Engine {
  final clock = Stopwatch()..start();
  final clips = <String, Clip>{};
  final stopped = <String>{};
  bool device = true;
  double get now => clock.elapsedMicroseconds / 1e6;

  Object? call(MethodCall c) {
    final a = c.arguments as Map;
    final tag = a['tag'] as String;
    final clip = clips[tag];
    double left() => clip == null || stopped.contains(tag) || !device
        ? 0
        : math.max(0, clip.data.length / 2 / sr - (now - clip.started));
    switch (c.method) {
      case 'playClip':
        final x = clips[tag] ??= Clip()..started = now;
        if (clip != null && left() == 0) {
          x.dry++;
          x.started = now - x.data.length / 2 / sr;
        }
        x.data.addAll(a['pcm'] as Float32List);
        return true;
      case 'clipRemaining':
        return left();
      case 'clipClock':
        return clip == null ? null : math.max(0.0, now - clip.started - 0.045);
      case 'setClipGain':
        clip?.gain = a['gain'] as double;
        return true;
      case 'stopClips':
        stopped.add(tag);
        return true;
    }
    return null;
  }
}

Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> until(bool Function() f, {int ms = 8000}) async {
  final s = Stopwatch()..start();
  while (!f()) {
    if (s.elapsedMilliseconds > ms) fail('it never came');
    await wait(4);
  }
}

/// How alike two pieces are, 1: the same but for their level.
double alike(List<double> a, List<double> b) {
  var ab = 0.0, aa = 1e-12, bb = 1e-12;
  for (var i = 0; i < math.min(a.length, b.length); i++) {
    ab += a[i] * b[i];
    aa += a[i] * a[i];
    bb += b[i] * b[i];
  }
  return ab / math.sqrt(aa * bb);
}

/// The loudest jump from one frame to the next but one.
double edge(List<double> x, int from, int to) {
  var m = 0.0;
  for (var i = math.max(2, from); i < to; i++) {
    m = math.max(m, (x[2 * i] - 2 * x[2 * i - 2] + x[2 * i - 4]).abs());
  }
  return m;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/design');
  late Engine engine;
  late DesignPlayer p;

  setUp(() {
    engine = Engine();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (c) async => engine.call(c));
    p = DesignPlayer(clips: channel, outputDelay: () => 0);
    ZaagPlayer.onStart = null;
  });
  tearDown(() async {
    p.dispose();
    await wait(80);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  final first = readyKicks[1];
  KickDesign other(int i, {double beats = 4, String? id}) =>
      KickDesign(id: id ?? 'k_$i', base: baseKicks[i].base, beats: beats);
  Clip loop() => engine.clips.values.first;

  test('the loop goes on while the kick changes: at once, at the same place, '
      'without a gap or a click', () async {
    await p.open();
    p.show(first);
    p.hear();
    await until(() => engine.clips.isNotEmpty);
    final frames = (8 * 60 / 170 * sr).round();
    // (Once around: by then all of it is struck, however busy the computer.)
    await until(() => loop().data.length > 2.3 * frames * 2);
    final x = loop();
    expect(
      alike(await _loopOf(first), x.data.sublist(2 * frames, 4 * frames)),
      greaterThan(0.999),
      reason: 'it goes round',
    );
    // From one kick to a very different one, in the middle of a held beat.
    final worst = <int>[];
    var old = await _loopOf(first);
    for (final k in [
      other(20),
      other(20).copyWith(metalDb: 5, dirt: 0.6),
      other(9),
      first,
    ]) {
      final at = x.data.length ~/ 2, clock = Stopwatch()..start();
      p.show(k);
      final want = await _loopOf(k);
      // Where the new one is first heard.
      int? from;
      await until(() {
        for (var f = at; f + 960 < x.data.length ~/ 2; f += 240) {
          final g = f % frames;
          if (g + 960 > frames) continue;
          if (alike(
                x.data.sublist(2 * f, 2 * f + 1920),
                want.sublist(2 * g, 2 * g + 1920),
              ) >
              0.9995) {
            from = f;
            return true;
          }
        }
        return false;
      });
      clock.stop();
      worst.add(((from! - at) / 48).round());
      // From then on it is the new one, wherever it is looked at.
      await until(() => x.data.length ~/ 2 > from! + frames);
      for (final by in [0.4, 0.6, 0.8]) {
        final f = from! + (frames * by).round(), g = f % frames;
        if (g + 4800 > frames) continue;
        expect(
          alike(
            x.data.sublist(2 * f, 2 * f + 9600),
            want.sublist(2 * g, 2 * g + 9600),
          ),
          greaterThan(0.995),
          reason: 'the new one, $by of a round later',
        );
      }
      // Its edges are not sharper than the kicks' own.
      expect(
        edge(x.data, from! - 960, from! + 480),
        lessThan(1.05 * math.max(edge(old, 0, frames), edge(want, 0, frames))),
      );
      old = want;
    }
    // (In frames of the sound: what was already on its way is before `at`.)
    // ignore: avoid_print
    print('a new kick after $worst ms, ${x.dry} times dry');
    expect(worst.reduce(math.max), lessThan(2500));
    expect(p.beat.value, isNotNull);
    p.stop();
    expect(p.beat.value, isNull);
    await wait(90);
    expect(engine.stopped, isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test(
    'pulling: at most one strike every 120 ms, and the last one stays',
    () async {
      await p.open();
      p.show(first);
      p.hear();
      await until(() => p.beat.value != null);
      late KickDesign k;
      for (var i = 0; i < 40; i++) {
        k = first.copyWith(metalDb: -6 + i * 0.25);
        p.show(k, pulling: true);
        await wait(8);
      }
      p.show(k);
      final x = loop(), want = await _loopOf(k), frames = want.length ~/ 2;
      await wait(300);
      final f = x.data.length ~/ 2;
      await until(() => x.data.length ~/ 2 > f + 9600);
      final g = f % frames;
      if (g + 4800 < frames) {
        expect(
          alike(
            x.data.sublist(2 * f, 2 * f + 9600),
            want.sublist(2 * g, 2 * g + 9600),
          ),
          greaterThan(0.998),
        );
      }
    },
  );

  test('a kick once: as long as it is, then it is over', () async {
    await p.open();
    p.show(first);
    final k = other(3, beats: 2);
    p.once(k);
    await until(() => engine.clips.isNotEmpty);
    final len = (2 * 60 / 170 * sr).round();
    await wait(1100);
    expect(loop().data.length ~/ 2, len);
    expect(p.playing, isFalse);
    // The kick in hand moves the picture.
    p.once();
    await until(() => (p.inKick.value ?? 0) > 0.5);
    // Another one cuts it.
    p.once(k);
    await until(() => engine.clips.length == 3);
    expect(engine.clips.values.elementAt(1).gain, 0);
    expect(p.inKick.value, isNull);
  });

  test('a kick once over the loop: the loop is quiet and goes on', () async {
    await p.open();
    p.show(first);
    p.hear();
    await until(() => p.beat.value != null);
    p.once(first);
    await wait(100);
    expect(engine.clips, hasLength(1), reason: 'it is heard already');
    p.once(other(12, beats: 1));
    await until(() => engine.clips.length == 2);
    expect(loop().gain, 0);
    await until(() => loop().gain == 1);
    expect(p.playing, isTrue);
  });

  group('in a drop', () {
    List<KickDesign?> eight() => [
      for (var i = 0; i < kPlaces; i++)
        other(i * 5, beats: const [4.0, 2.0, 8.0, .5, .25, 4.0, 4.0, 2.0][i]),
    ];

    test('every place has its turn, and nothing is empty', () {
      for (final n in [0, 1, 3, 8]) {
        final all = eight();
        final places = [for (var i = 0; i < 8; i++) i < n ? all[i] : null];
        p
          ..mode = HearMode.drop
          ..show(n == 0 ? first : all.first!, places: places);
        expect({for (final h in p.line) h.place}, {0, 1, 2, 3, 4, 5, 6, 7});
        expect(p.beats, 32);
        var end = 0.0;
        for (final h in p.line) {
          expect(h.at, greaterThan(end - 1e-6));
          expect(h.at - end, lessThan(0.6), reason: 'a hole at ${h.at}');
          end = h.at + h.len;
        }
        expect(end, closeTo(32, 1e-3));
      }
    });

    test('one kick changes and only it is struck again', () async {
      final places = eight();
      await p.open();
      p
        ..mode = HearMode.drop
        ..show(places[0]!, places: places)
        ..hear();
      await until(() => p.beat.value != null);
      await wait(2500);
      expect(loop().dry, lessThan(4));
      final k = places[0]!.copyWith(hitDb: 4);
      p.show(k, places: places);
      await wait(500);
      expect(p.playing, isTrue);
      expect(engine.clips, hasLength(1), reason: 'the same loop');
    });

    test('a kick that is not in the collection yet is heard too', () {
      final places = [...eight()]..[6] = null;
      final hand = other(30, id: 'k_new');
      p
        ..mode = HearMode.drop
        ..show(hand, places: places);
      expect(p.line.any((h) => h.place == 6), isTrue);
    });
  });

  test(
    'in the song: its drop is made once, and the kicks go by its beat',
    () async {
      await p.open();
      expect(p.hasBed, isFalse);
      p.mode = HearMode.song;
      expect(p.mode, HearMode.beat, reason: 'there is no edit');
      expect(p.problem, isNotNull);
      const beat = 60 / 150;
      final pcm = Float32List(2 * (32 * beat * sr).round());
      for (var i = 0; i < pcm.length; i++) {
        pcm[i] = 0.1 * math.sin(2 * math.pi * 1000 * (i ~/ 2) / sr);
      }
      var asked = 0;
      final made = Completer<SongBed?>();
      p.setBed(() {
        asked++;
        return made.future;
      });
      p
        ..show(first)
        ..mode = HearMode.song
        ..hear();
      expect(p.busy, isTrue);
      await wait(100);
      expect(engine.clips, isEmpty);
      made.complete(
        SongBed(pcm, beatSec: beat, homeHz: 50, steps: List.filled(32, 3)),
      );
      await until(() => p.beat.value != null);
      expect(p.busy, isFalse);
      p.stop();
      p.hear();
      await wait(50);
      expect(asked, 1);
      p.setBed(null);
      expect(p.mode, HearMode.beat);
    },
  );

  test(
    'something else that plays makes it quiet, and the other way round',
    () async {
      var other = 0;
      ZaagPlayer.onStart = () => other++;
      await p.open();
      p.show(first);
      p.hear();
      expect(other, 1);
      await until(() => p.beat.value != null);
      ZaagPlayer.onStart!();
      expect(p.playing, isFalse);
    },
  );

  test('no device: it says so', () async {
    engine.device = false;
    await p.open();
    p.show(first);
    p.hear();
    await until(() => p.problem != null);
    expect(p.problem, 'No sound device found.');
    expect(p.playing, isFalse);
  });

  test('longer, shorter and longer again: the longest is kept', () async {
    await p.open();
    p.show(first);
    p.hear();
    await until(() => engine.clips.isNotEmpty);
    KickDesign k(double beats) => first.copyWith(beats: beats, dirt: .31);
    for (final gap in [5, 60, 200]) {
      p.show(k(4));
      await wait(gap);
      p.show(k(3));
      await wait(gap * 2);
      p.show(k(4));
      await p.debugLoop().timeout(const Duration(seconds: 8));
    }
    expect((p.playing, p.problem), (true, null));
  });

  test('an edit without a long drop: it says so and goes on', () async {
    await p.open();
    p.setBed(() async => null);
    p.show(first);
    p.hear();
    p.mode = HearMode.song;
    await until(() => p.problem != null);
    expect(p.problem, contains('no drop that is long enough'));
    expect((p.mode, p.playing), (HearMode.beat, true));
  });

  test('the stretch of the song: eight bars of drop, on its own beat', () {
    // (Played by hand: from the middle on a little slower.)
    final beats = [0.0];
    while (beats.length < 129) {
      beats.add(beats.last + (beats.length > 64 ? 0.505 : 0.5));
    }
    double low(int bar) => bar < 8 || bar >= 16 && bar < 20 ? -30 : -14;
    final a = Analysis(
      bpm: 120,
      beats: beats,
      downbeat: 0,
      key: const SongKey(9, true, 0.8),
      barDb: [for (var b = 0; b < 32; b++) low(b) + 4],
      barLowDb: [for (var b = 0; b < 32; b++) low(b)],
      duration: beats.last,
    );
    final o = ZaagOptions();
    presetNamed('KRACH')!.apply(o);
    final plan = planKicks(a, 1, o, banks: 4, styleLib: presetLibrary());
    final got = bestDrop(a, plan, a.beatSec);
    expect(got, isNotNull);
    final i = beats.indexWhere((t) => (t - got!.from).abs() < 1e-6);
    expect(i % 4, 0, reason: 'from a bar line on');
    expect(got!.from + 32 * got.beat, closeTo(beats[i + 32], 1e-6));
    expect(got.steps, hasLength(32));
    final n = plan.hits.where(
      (h) => h.t >= got.from - 0.01 && h.t < beats[i + 32] - 0.01,
    );
    expect(n.length, greaterThan(8));
  });

  test('how loud the kicks of an edit are over its song', () {
    const beat = 4800;
    final bed = Float32List(2 * 8 * beat), all = Float32List(2 * 8 * beat);
    for (var i = 0; i < bed.length; i++) {
      bed[i] = 0.1 * math.sin(i / 90);
      all[i] = bed[i] + 0.46 * math.sqrt2 * math.sin(i ~/ 2 / 40);
    }
    expect(kickGainOf(all, bed, beat), closeTo(1, 0.03));
    expect(kickGainOf(bed, bed, beat), 0.4);
  });
}

/// The loop of [k], made by a player of its own.
Future<Float32List> _loopOf(KickDesign k) async {
  final p = DesignPlayer(outputDelay: () => 0);
  await p.open();
  p.show(k);
  final x = await p.debugLoop();
  p.dispose();
  return x;
}
