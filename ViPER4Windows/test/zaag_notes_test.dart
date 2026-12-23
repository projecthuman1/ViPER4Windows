// The keyboard's notes: what goes to the app's note engine, and what plays
// where there is none.
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_notes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const native = MethodChannel('v4w/notes'),
      clips = MethodChannel('v4w/stream');
  final calls = <MethodCall>[];
  double? heard;

  void mock(MethodChannel ch, Future<Object?>? Function(MethodCall)? f) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ch, f);

  void withEngine({bool ok = true}) => mock(native, (c) async {
    calls.add(c);
    return switch (c.method) {
      'open' => {'ok': ok, 'latencyMs': 20.0},
      'on' || 'off' => heard,
      _ => true,
    };
  });
  void withClips() => mock(clips, (c) async {
    calls.add(c);
    return switch (c.method) {
      'clipRemaining' => 0.0,
      'clipClock' => heard,
      _ => true,
    };
  });
  List<String> methods() => [for (final c in calls) c.method];
  List<MethodCall> of(String m) => [
    for (final c in calls)
      if (c.method == m) c,
  ];

  setUp(() {
    calls.clear();
    heard = null;
  });
  tearDown(() {
    mock(native, null);
    mock(clips, null);
  });

  group('with the note engine', () {
    setUp(withEngine);

    test('open, load, play, let go: the heard time comes back', () async {
      final n = ZaagNotes();
      expect(await n.noteOn(60, 1), isNull); // closed: nothing plays
      expect(calls, isEmpty);
      expect(await n.open(), isTrue);
      expect(n.isOpen, isTrue);
      expect(n.native, isTrue);
      expect(n.latencyMs, 20);
      await n.load(1, Float32List(8));
      heard = 2.5;
      expect(await n.noteOn(60, 1, gain: 0.5), 2.5);
      heard = 2.75;
      expect(await n.noteOff(60), 2.75);
      expect(methods(), ['open', 'setGain', 'load', 'on', 'off']);
      expect(of('load').single.arguments, {'id': 1, 'pcm': Float32List(8)});
      expect(of('on').single.arguments, {'key': 60, 'id': 1, 'gain': 0.5});
      expect(of('off').single.arguments, {'key': 60, 'fadeMs': 12});
      await n.close();
      expect(n.isOpen, isFalse);
      expect(calls.last.method, 'close');
    });

    test('a kick: its tap, how long one is, and one at a time', () async {
      final n = ZaagNotes();
      await n.open();
      await n.noteOn(3, 7, tapId: 8, tapMs: 220, minMs: 40, solo: true);
      expect(of('on').single.arguments, {
        'key': 3,
        'id': 7,
        'gain': 1.0,
        'minMs': 40,
        'tapId': 8,
        'tapMs': 220,
        'solo': true,
      });
      await n.allOff();
      expect(calls.last.method, 'allOff');
      await n.dispose();
    });

    test('the volume: at once, and again when it opens', () async {
      final n = ZaagNotes();
      await n.setVolume(0.4);
      await n.open();
      await n.setVolume(double.nan);
      expect(
        [for (final c in of('setGain')) c.arguments['gain']],
        [0.4, 0.4, 1.0],
      );
      await n.dispose();
    });

    test('no output now: open says so, notes still go out', () async {
      withEngine(ok: false);
      final n = ZaagNotes();
      expect(await n.open(), isFalse);
      expect(n.isOpen, isTrue); // (it finds a device plugged in later)
      await n.noteOn(1, 1);
      expect(calls.last.method, 'on');
      await n.dispose();
    });

    test('an old page going away leaves the new one its notes', () async {
      final old = ZaagNotes(), next = ZaagNotes();
      await old.open();
      await next.open();
      calls.clear();
      await old.allOff();
      await old.dispose();
      expect(calls, isEmpty);
      await next.dispose();
      expect(methods(), ['close']);
    });
  });

  group('without it: as clips', () {
    setUp(withClips);

    Future<ZaagNotes> opened() async {
      final n = ZaagNotes();
      expect(await n.open(), isTrue);
      expect(n.native, isFalse);
      await n.load(1, Float32List(9600)..fillRange(0, 9600, 0.5)); // 0.1 s
      await n.load(2, Float32List(28800)); // 0.3 s
      calls.clear();
      return n;
    }

    test('each note is a clip of its own over the others', () async {
      final n = await opened();
      heard = 1.25;
      expect(await n.noteOn(60, 1, gain: 0.5), 1.25);
      await n.noteOn(64, 1);
      final p = of('playClip');
      expect(p, hasLength(2));
      expect(p.first.arguments['mode'], 'layer');
      expect(p.first.arguments['limit'], isTrue);
      expect(p.first.arguments['gains'], [0.5]);
      expect(p.first.arguments['tag'], startsWith(ZaagNotes.tagPrefix));
      expect(p.first.arguments['tag'], isNot(p.last.arguments['tag']));
      // (With silence after it: the output closes with its last clip.)
      expect((p.first.arguments['pcm'] as Float32List).length, 9600 + 5760);
      // Let go: down to nothing first, then stopped.
      calls.clear();
      expect(await n.noteOff(60), 1.25);
      final tag = p.first.arguments['tag'];
      expect(of('setClipGain').single.arguments, {'tag': tag, 'gain': 0.0});
      expect(of('stopClips'), isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(of('stopClips').single.arguments, {'tag': tag});
      await n.dispose();
      expect(calls.last.arguments, {'prefix': ZaagNotes.tagPrefix});
    });

    test('a kick ends the one before; a tap rings on', () async {
      final n = await opened();
      await n.noteOn(1, 1, solo: true, tapId: 2, tapMs: 200);
      await n.noteOn(2, 1, solo: true, tapId: 2, tapMs: 200);
      expect(of('setClipGain'), hasLength(1));
      await n.noteOff(2);
      expect(of('setClipGain'), hasLength(1)); // (a tap: not yet)
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(of('setClipGain'), hasLength(2));
      await n.noteOn(3, 99); // no such sound: silent
      expect(of('playClip'), hasLength(2));
      await n.dispose();
    });
  });

  test('with neither: nothing happens, quietly', () async {
    final n = ZaagNotes();
    expect(await n.open(), isFalse);
    await n.load(1, Float32List(8));
    await n.setVolume(0.5);
    expect(await n.noteOn(1, 1), isNull);
    expect(await n.noteOff(1), isNull);
    await n.allOff();
    await n.unload(1);
    await n.dispose();
    expect(await n.open(), isFalse);
  });
}
