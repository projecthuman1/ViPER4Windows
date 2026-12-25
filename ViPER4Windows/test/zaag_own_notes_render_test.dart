// The user's own melody notes in the finished file: they play without remix
// parts too, about as loud as the editor plays them live.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_remix_notes.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_plan_checks.dart';
import 'zaag_test.dart' show synthSong;

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';
const _sr = 48000;

/// The level of [x] (stereo) at [f] Hz over [from, to) seconds, dB.
double _level(Float32List x, double f, double from, double to) {
  final a = (from * _sr).round(), b = (to * _sr).round();
  var re = 0.0, im = 0.0;
  for (var i = a; i < b; i++) {
    final w = 0.5 - 0.5 * math.cos(2 * math.pi * (i - a) / (b - a));
    final v = 0.5 * (x[2 * i] + x[2 * i + 1]);
    re += w * v * math.cos(2 * math.pi * f * i / _sr);
    im += w * v * math.sin(2 * math.pi * f * i / _sr);
  }
  return 10 *
      math.log((re * re + im * im) / ((b - a) * (b - a)) + 1e-18) /
      math.ln10;
}

void main() {
  test(
    'the user\'s notes are in the file without remix parts, as loud as live',
    () async {
      final dir = zaagTempDir('zaag_own_notes_');
      // Never the real settings.
      ZaagService.instance
        ..settingsPath = '${dir.path}/zaag.json'
        ..libraryDir = '${dir.path}/library'
        ..builtInDir = '${dir.path}/builtin';
      const sr = 44100;
      final song = synthSong(
        bpm: 150,
        offset: 0.2,
        sr: sr,
        seconds: 52,
        chords: const [(9, true), (2, true), (4, true), (9, true)],
        barGain: (b) => b < 8 ? 0.3 : 1,
      );
      final input = '${dir.path}\\song.wav';
      await encodeFile(
        _ffmpeg,
        Float32List.fromList([
          for (final v in song) ...[v, v],
        ]),
        sr,
        input,
      );
      final o = ZaagOptions();
      presetNamed('Uptempo')!.apply(o);
      // (The bell: one clear tone.)
      o
        ..kickSource = KickSource.synth
        ..remixSound = RemixSound.bell;
      expect(o.remixParts, isFalse);
      Future<ZaagResult> make(String name, [ZaagEdits? edits]) => runZaagify(
        ffmpeg: _ffmpeg,
        input: input,
        output: '${dir.path}\\$name.mp3',
        bed: '${dir.path}\\$name.bed.mp3',
        kicks: const [],
        o: o,
        edits: edits,
      );
      Future<Float32List> read(String path) =>
          decodeFile(_ffmpeg, path, sr: _sr, channels: 2);

      final plain = await make('plain');
      expect(plain.remix, isNull);
      final a = Analysis.fromJson(plain.analysis!);
      final base = plain.melodyBase!;
      expect(base['rms'], greaterThan(0));
      expect(base['gain'], greaterThan(0));
      expect(
        zaagResultFromMap(zaagResultToMap(plain)).melodyBase,
        plain.melodyBase,
      );

      // A long high note in the first bar of every four.
      const midi = 94;
      final edits = ZaagEdits.empty(input, a.bars ~/ 4).withMelody(
        MelodyEdits(
          added: [
            for (var b = 0; b + 1 < a.bars; b += 4)
              AddedNote(b + 1, a.barStart(b), 2 * a.beatSec, midi, take: 1),
          ],
          // (Not so loud that the master's limiter turns them down, which the
          // live sound can't know of.)
          db: -8,
          // (No planned notes here, so this changes nothing.)
          ownBars: const {0},
        ),
      );
      final made = await make('notes', edits);
      expect(made.editsIgnored, isFalse);
      expect(made.remix, isNull);
      expect(made.melodyBase!['rms'], base['rms']);

      final without = await read(plain.output);
      final file = await read(made.output);
      // The same as the editor plays it: its live file, and the notes over
      // that.
      final live = await read(made.bed!);
      double of(String k) => (made.melodyBase![k] as num).toDouble();
      final hits = melodyHits(
        melodyNotes(
          const [],
          edits.melody,
          o.remixSound,
          blockStarts(a),
          end: a.duration,
        ),
      );
      final track = buildRemixTrack(
        RemixParts(hits, const [], of('rms'), of('cents')),
        live.length ~/ 2,
        _sr,
        beat: of('beat'),
      );
      for (var i = 0; i < live.length; i++) {
        live[i] += of('gain') * made.stats.songUpAt((i ~/ 2) / _sr) * track[i];
      }
      final hz = remixHz(midi, of('cents'));
      final diffs = <double>[];
      for (final h in hits) {
        final from = h.t + 0.02, to = h.t + 1.5 * a.beatSec;
        if (to * _sr >= math.min(file.length, without.length) / 2) continue;
        final now = _level(file, hz, from, to);
        expect(now, greaterThan(_level(without, hz, from, to) + 6));
        diffs.add(now - _level(live, hz, from, to));
      }
      expect(diffs.length, greaterThan(5));
      // ignore: avoid_print
      print(
        'file over live, dB: ${[for (final d in diffs) d.toStringAsFixed(1)]}',
      );
      // (In the file the kicks duck them a little, as they do the song.)
      diffs.sort();
      expect(diffs[diffs.length ~/ 2], inInclusiveRange(-3, 3));
      expect(diffs.first, greaterThan(-8));
      expect(diffs.last, lessThan(5));
    },
    skip: File(_ffmpeg).existsSync() ? false : 'needs the installed ffmpeg',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
