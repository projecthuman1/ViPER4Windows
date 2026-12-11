// A job that is cancelled, fails or is remade never leaves the files or
// the settings in a state the app does not show: the edit is only put in
// place once the job can no longer be cancelled, a cancel stops every
// ffmpeg process (also one reported late), a cancelled tempo fix is not
// kept, and renaming a saved style keeps the edit it made. Files only in
// temp; never the real settings.
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_test.dart' show synthSong;

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';
final _noFfmpeg = File(_ffmpeg).existsSync()
    ? null
    : 'needs the installed ffmpeg';

ZaagResult _result(String output, String input, {String tag = ''}) =>
    ZaagResult(
      output: output,
      songBpm: 128,
      kickBpm: 160,
      speed: 1.25,
      kicksPerBeat: 1,
      key: 'Am',
      kickName: 'Kick 01',
      kickSemitones: 0,
      sections: 2,
      drops: 2,
      seconds: 1,
      stats: const RenderStats(0, 0, 0, 0, 0),
      input: input,
      tag: tag,
      style: tag,
    );

/// The ffmpeg processes this test process started that are still running.
Future<List<int>> _ourFfmpegs() async {
  final r = await Process.run('powershell', [
    '-NoProfile',
    '-Command',
    "Get-CimInstance Win32_Process -Filter \"ParentProcessId=$pid AND "
        "Name='ffmpeg.exe'\" | ForEach-Object { \$_.ProcessId }",
  ]);
  return [
    for (final l in '${r.stdout}'.split(RegExp(r'\s+')))
      ?int.tryParse(l),
  ];
}

/// Waits a moment for stopped processes to be gone.
Future<List<int>> _ffmpegsLeft() async {
  var left = await _ourFfmpegs();
  for (var i = 0; i < 30 && left.isNotEmpty; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    left = await _ourFfmpegs();
  }
  return left;
}

void main() {
  late Directory dir;
  late String song;
  final z = ZaagService.instance;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('zaag_job_safety_');
    z
      ..settingsPath = '${dir.path}\\zaag.json'
      ..ffmpegPath = _ffmpeg
      ..builtInDir = '${dir.path}\\builtin'
      ..libraryDir = '${dir.path}\\library'
      ..kickChoice = 'auto'
      ..styleMix = [];
    z.beforeJob = null;
    song = '${dir.path}\\song.wav';
    Directory('${dir.path}\\library').createSync();
    if (_noFfmpeg != null) return;
    const sr = 44100;
    final x = synthSong(
      bpm: 128,
      offset: 0.3,
      sr: sr,
      seconds: 40,
      chords: const [(9, true), (2, true), (4, false), (9, true)],
    );
    await encodeFile(
      _ffmpeg,
      Float32List.fromList([
        for (final v in x) ...[v, v],
      ]),
      sr,
      song,
    );
    final kick = Float32List(sr ~/ 2 * 2);
    for (var i = 0; i < sr ~/ 2; i++) {
      final v = math.exp(-i / sr * 6) * math.sin(2 * math.pi * 82.4 * i / sr);
      kick[2 * i] = kick[2 * i + 1] = v;
    }
    await encodeFile(
      _ffmpeg,
      kick,
      sr,
      '${dir.path}\\library\\Zaag Kick 1 E 200.wav',
    );
  });
  tearDownAll(() async {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // a file still held; temp is cleaned up later
    }
  });

  setUp(() {
    z
      ..ffmpegPath = _ffmpeg
      ..kickChoice = 'auto'
      ..styleMix = []
      ..options = ZaagOptions()
      ..userStyles = []
      ..userStyle = ''
      ..bpmHints = {}
      ..result = null
      ..edits = null
      ..error = null
      ..remakeNote = null;
    z.scanKicks();
  });

  /// Cancels the next job when it reaches [at]; the cancel's future.
  Future<void>? Function() cancelAt(String at, [void Function()? also]) {
    Future<void>? cancelled;
    void listener() {
      if (z.busy && z.step == at && cancelled == null) {
        cancelled = z.cancel();
        also?.call();
      }
    }

    z.addListener(listener);
    addTearDown(() => z.removeListener(listener));
    return () => cancelled;
  }

  group('saving', () {
    test('a rename puts the new edit over the earlier one in one step', () {
      final out = '${dir.path}\\Song (Zaag Edit).mp3';
      File(out).writeAsStringSync('earlier');
      File('$out.part.mp3').writeAsStringSync('new edit');
      replaceWithPart(out);
      expect(File(out).readAsStringSync(), 'new edit');
      expect(File('$out.part.mp3').existsSync(), isFalse);
      File(out).deleteSync();
    });

    test(
      'the background job leaves the edit in place for the app to replace',
      () async {
        final out = '${dir.path}\\Song (Background Zaag Edit).mp3';
        File(out).writeAsStringSync('earlier');
        final progress = ReceivePort();
        addTearDown(progress.close);
        z.scanKicks();
        final r = await runZaagifyInBackground(
          ffmpeg: _ffmpeg,
          input: song,
          output: out,
          kicks: z.kicks,
          options: ZaagOptions(),
          progress: progress.sendPort,
        );
        expect(r.output, out);
        // Until the app puts it in place, a kill of the job can't touch
        // the earlier file.
        expect(File(out).readAsStringSync(), 'earlier');
        expect(File('$out.part.mp3').lengthSync(), greaterThan(10000));
        replaceWithPart(out);
        expect(File(out).lengthSync(), greaterThan(10000));
        expect(File('$out.part.mp3').existsSync(), isFalse);
        File(out).deleteSync();
      },
      skip: _noFfmpeg,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('cancel', () {
    test(
      'the job stops its own ffmpeg processes and ends by itself',
      () async {
        final out = '${dir.path}\\Song (Stopped Zaag Edit).mp3';
        final progress = ReceivePort();
        addTearDown(progress.close);
        z.scanKicks();
        final watch = Stopwatch()..start();
        await expectLater(
          runZaagifyInBackground(
            ffmpeg: _ffmpeg,
            input: song,
            output: out,
            kicks: z.kicks,
            options: ZaagOptions(),
            progress: progress.sendPort,
            // At once: the first ffmpeg is still starting.
            onControl: (c) => c.send('cancel'),
          ),
          throwsA(isA<ZaagJobError>()),
        );
        expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
        expect(await _ffmpegsLeft(), isEmpty);
      },
      skip: _noFfmpeg,
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'a process reported after the cancel is stopped too',
      () async {
        // Stands in for an ffmpeg whose start message was on its way.
        final straggler = await Process.start('ping', [
          '-n',
          '60',
          '127.0.0.1',
        ]);
        straggler.stdout.drain<void>();
        straggler.stderr.drain<void>();
        var reported = false;
        addTearDown(() => straggler.kill());
        final cancelled = cancelAt('Reading the song', () {
          z.reportJobPid(straggler.pid, true);
          reported = true;
        });
        await z.zaagify(song);
        await cancelled();
        expect(reported, isTrue);
        expect(z.step, 'Cancelled');
        await straggler.exitCode.timeout(
          const Duration(seconds: 5),
          onTimeout: () => fail('the late process was left running'),
        );
        expect(await _ffmpegsLeft(), isEmpty);
      },
      skip: _noFfmpeg,
      timeout: const Timeout(Duration(minutes: 2)),
    );

    for (final at in ['Reading the song', 'Saving']) {
      test(
        'a remake cancelled at "$at" keeps the earlier file and edit',
        () async {
          await z.zaagify(song);
          final made = z.result!;
          expect(z.error, isNull);
          final bytes = File(made.output).readAsBytesSync();
          final cancelled = cancelAt(at);
          await z.remake();
          expect(cancelled(), isNotNull, reason: 'never reached "$at"');
          await cancelled();
          expect(z.step, 'Cancelled');
          expect(z.error, isNull);
          expect(z.result, same(made));
          expect(File(made.output).readAsBytesSync(), bytes);
          expect(File('${made.output}.part.mp3').existsSync(), isFalse);
          expect(await _ffmpegsLeft(), isEmpty);
          File(made.output).deleteSync();
        },
        skip: _noFfmpeg,
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }

    test(
      'a new edit cancelled while saving leaves no file',
      () async {
        final cancelled = cancelAt('Saving');
        await z.zaagify(song);
        expect(cancelled(), isNotNull);
        await cancelled();
        expect(z.result, isNull);
        expect(z.step, 'Cancelled');
        expect([
          for (final f in dir.listSync())
            if (f.path.toLowerCase().endsWith('.mp3')) f.path,
        ], isEmpty);
      },
      skip: _noFfmpeg,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('tempo fix', () {
    test('a failed job does not keep it', () async {
      z
        ..ffmpegPath = '${dir.path}\\no-ffmpeg-here.exe'
        ..kicks = [ZaagKick('k.wav', 'Kick 01', 0)]
        ..kickChoice = 'k.wav'
        ..bpmHints = {'other.mp3': 90};
      await z.retempo(song, 64);
      expect(z.error, isNotNull);
      expect(z.bpmHints, {'other.mp3': 90});
      z.bpmHints = {};
      z.load(force: true);
      expect(z.bpmHints, {'other.mp3': 90});
    });

    test(
      'a cancelled job does not keep it; a finished one does',
      () async {
        final earlier = _result('${dir.path}\\x.mp3', song);
        z.result = earlier;
        final cancelled = cancelAt('Reading the song');
        await z.retempo(song, 64);
        expect(cancelled(), isNotNull);
        await cancelled();
        expect(z.step, 'Cancelled');
        expect(z.result, same(earlier));
        expect(z.bpmHints, isEmpty);
        z.load(force: true);
        expect(z.bpmHints, isEmpty);

        await z.retempo(song, 64);
        expect(z.error, isNull);
        expect(z.result!.bpmHint, 64);
        expect(z.bpmHints, {song: 64});
        File(z.result!.output).deleteSync();
      },
      skip: _noFfmpeg,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('renaming a saved style', () {
    test('a remake of its edit still goes over the same file', () {
      expect(z.saveUserStyle('Mine'), isNull);
      final tag = styleTag(z.styleState);
      expect(tag, 'Mine');
      final r = _result(ZaagService.outputFor(song, tag: tag), song, tag: tag);
      z.result = r;
      expect(z.renameUserStyle('Mine', 'Mine v2'), isNull);
      expect(z.result, same(r));
      expect((r.tag, r.style), ('Mine v2', 'Mine v2'));
      expect(remakeOutput(r, styleTag(z.styleState)), r.output);
    });

    test('an edit made with another style is left alone', () {
      z.saveUserStyle('Mine');
      z.saveUserStyle('Other');
      final r = _result('${dir.path}\\x.mp3', song, tag: 'Mine');
      z.result = r;
      z.renameUserStyle('Mine', 'Mine v2');
      expect(r.tag, 'Mine');
    });
  });
}
