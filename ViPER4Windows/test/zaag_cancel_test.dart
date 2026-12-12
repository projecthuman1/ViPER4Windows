// Cancelling a job and the error messages: plain words for what went
// wrong, the result crossing from the background job intact, and a cancel
// that leaves nothing behind.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_test.dart' show synthSong;

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';

void main() {
  group('error messages', () {
    test('each kind of failure in plain words', () {
      const short = 'The song is too short (needs at least 10 seconds).';
      expect(friendlyError(StateError(short)), short);
      expect(
        friendlyError(
          const FileSystemException(
            'Cannot open',
            r'C:\x.mp3',
            OSError('', 32),
          ),
        ),
        contains('in use by another program'),
      );
      expect(
        friendlyError(
          StateError(
            'Could not replace the edit: close it in your music player and '
            'try again.',
          ),
        ),
        contains('in use by another program'),
      );
      expect(
        friendlyError(
          const FileSystemException('Write failed', r'C:\x', OSError('', 112)),
        ),
        contains('disk is full'),
      );
      expect(
        friendlyError(
          StateError('Could not save the file: No space left on device'),
        ),
        contains('disk is full'),
      );
      expect(
        friendlyError(const ProcessException('ffmpeg.exe', [], 'nope', 2)),
        'ffmpeg is missing (reinstall ViPER4Windows).',
      );
      expect(
        friendlyError(
          StateError('ffmpeg is missing (reinstall ViPER4Windows).'),
        ),
        'ffmpeg is missing (reinstall ViPER4Windows).',
      );
      expect(
        friendlyError(
          StateError('Could not read the file "Song.mp3": Invalid data found'),
        ),
        'Could not read "Song.mp3": it may be damaged, or not a sound file.',
      );
      expect(
        friendlyError(Exception('boom.')),
        'Something went wrong: Exception: boom. Details are in the log.',
      );
      // Made in the background job already: passed on as it is.
      expect(friendlyError(const ZaagJobError('As is.', 'details')), 'As is.');
    });
  });

  test('a result crosses from the background job intact', () {
    final r = ZaagResult(
      output: r'C:\m\Song (Terror Zaag Edit).mp3',
      songBpm: 128.5,
      kickBpm: 160.25,
      speed: 1.25,
      atempo: 1.18,
      songSemitones: 1,
      kicksPerBeat: 1,
      key: 'Am',
      kickName: 'Kick 01 / Kick 02',
      kickSemitones: -2.5,
      kickNotes: 3,
      sections: 4,
      drops: 3,
      pauses: 2,
      seconds: 12.5,
      stats: const RenderStats(
        1,
        2,
        3,
        4,
        0.9,
        oldKickVsSongDb: 5,
        vocalVsKickDb: 6,
        frames: 4410000,
        hits: 321,
        kickHitVsMusicK: 7,
        onHitVoiceDb: 8,
        onHitBassDb: 9,
        limOnHitDb: 10,
        punchDb: 11,
        restGapLu: 12,
        hpHz: 140,
        bassResidueDb: 13,
        bodyLossDb: -14,
        carveDb: 15,
        kickCorrDb: 16,
        masterTrimDb: 17,
        restCorrDb: 18,
        rawHitK: 19,
        rawVoiceDb: 20,
        rawResidueDb: 21,
        rawRestGapLu: 22,
        kickTrackDb: 23,
      ),
      kickTimes: const [0.5, 0.875],
      steadyTempo: false,
      alignShiftMs: 12.5,
      beatLock: 0.7,
      lockOnHalf: 1.4,
      input: r'C:\m\Song.mp3',
      analysis: const {
        'bpm': 128.5,
        'beats': [0.1, 0.5],
      },
      options: ZaagOptions(groove: Groove.broken).toJson(),
      mix: [ZaagOptions(targetBpm: 105).toJson()],
      banks: 3,
      otherBanks: const {'tekk': 2},
      bankNames: const ['Kick 01', 'Kick 02'],
      envelope: const [-30, -12.5],
      editsJson: const {'v': 1, 'input': 'x'},
      editsIgnored: true,
      take: 12345,
      perBar: 6,
      style: 'Terror (modified)',
      tag: 'Custom Terror',
      songKey: 'Gm',
      bpmHint: 64,
      // --- Sound FX (zaag_sfx) ---
      sfxHits: const [
        {
          'sound': 0,
          'name': 'air horn',
          'kind': 'onDrop',
          'start': 91.245,
          'anchor': 91.25,
          'end': 92.1,
          'drop': 2,
          'gainDb': -18.25,
        },
      ],
      // --- end Sound FX ---
    );
    final map = zaagResultToMap(r);
    final back = zaagResultFromMap(
      jsonDecode(jsonEncode(map)) as Map<String, dynamic>,
    );
    expect(jsonEncode(zaagResultToMap(back)), jsonEncode(map));
    expect(back.kickRatio, 1.5);
    expect(back.stats.frames, 4410000);
    expect(back.bpmHint, 64);
    // --- Sound FX (zaag_sfx) ---
    expect(back.sfxHits.single['kind'], 'onDrop');
    expect(back.sfxHits.single['gainDb'], -18.25);
    // --- end Sound FX ---
  });

  for (final at in ['Reading the song', 'Placing the kicks']) {
    test(
      'cancel at "$at" leaves nothing behind',
      () async {
        final dir = await Directory.systemTemp.createTemp('zaag_cancel_');
        addTearDown(() => dir.delete(recursive: true));
        const sr = 44100;
        final song = synthSong(
          bpm: 128,
          offset: 0.3,
          sr: sr,
          seconds: 40,
          chords: const [(9, true), (2, true), (4, false), (9, true)],
        );
        await encodeFile(
          _ffmpeg,
          Float32List.fromList([
            for (final v in song) ...[v, v],
          ]),
          sr,
          '${dir.path}\\song.wav',
        );
        final kick = Float32List(sr ~/ 2 * 2);
        for (var i = 0; i < sr ~/ 2; i++) {
          final v =
              math.exp(-i / sr * 6) * math.sin(2 * math.pi * 82.4 * i / sr);
          kick[2 * i] = kick[2 * i + 1] = v;
        }
        Directory('${dir.path}\\library').createSync();
        await encodeFile(
          _ffmpeg,
          kick,
          sr,
          '${dir.path}\\library\\Zaag Kick 1 E 200.wav',
        );
        final z = ZaagService.instance
          ..settingsPath = '${dir.path}\\zaag.json'
          ..ffmpegPath = _ffmpeg
          ..builtInDir = '${dir.path}\\builtin'
          ..libraryDir = '${dir.path}\\library'
          ..kickChoice = 'auto'
          ..styleMix = [];
        z.scanKicks();
        z.result = null;
        z.error = null;
        Future<void>? cancelled;
        void listener() {
          if (z.busy && z.step == at && cancelled == null) {
            expect(z.canCancel, isTrue);
            cancelled = z.cancel();
          }
        }

        z.addListener(listener);
        addTearDown(() => z.removeListener(listener));
        await z.zaagify('${dir.path}\\song.wav');
        expect(cancelled, isNotNull, reason: 'never reached "$at"');
        await cancelled;
        expect(z.busy, isFalse);
        expect(z.canCancel, isFalse);
        expect(z.error, isNull);
        expect(z.step, 'Cancelled');
        expect(z.result, isNull);
        final left = [
          for (final f in dir.listSync())
            if (f.path.toLowerCase().endsWith('.mp3')) f.path,
        ];
        expect(left, isEmpty);
      },
      skip: File(_ffmpeg).existsSync() ? false : 'needs the installed ffmpeg',
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
