// The mixer in the finished file: volumes, mutes, curves, and the singing on
// its own (taken out by a separator that knows it).

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_thinker.dart';
import 'package:viper4windows/services/zaag/zaag_live_mix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_track_mix.dart';
import 'package:viper4windows/services/zaag/zaag_voice_stem.dart';

import 'zaag_plan_checks.dart';
import 'zaag_test.dart' show synthSong;

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';
const _sr = 44100;

/// The "singing": a tone every third second, half a second long.
Float32List _voice(int frames) {
  final x = Float32List(2 * frames);
  for (var i = 0; i < frames; i++) {
    final t = i / _sr % 3;
    if (t < 1 || t > 1.5) continue;
    final w = math.sin(math.pi * (t - 1) / 0.5);
    x[2 * i] = 0.35 * w * math.sin(2 * math.pi * 1500 * i / _sr);
    x[2 * i + 1] = 0.8 * x[2 * i];
  }
  return x;
}

/// (Runs in the background, as the model does.)
Future<Float32List> _separate(
  Float32List stereo, {
  required String exe,
  required String model,
  void Function(double done)? progress,
  void Function(int pid, bool running)? onPid,
}) async {
  progress?.call(0.5);
  return _voice(stereo.length ~/ 2);
}

Future<Float32List> _slow(
  Float32List stereo, {
  required String exe,
  required String model,
  void Function(double done)? progress,
  void Function(int pid, bool running)? onPid,
}) async {
  await Future<void>.delayed(const Duration(minutes: 5));
  return stereo;
}

double _db(num x) => 10 * math.log(x + 1e-20) / math.ln10;

/// The energy of [x] over [from, to) seconds.
double _energy(Float32List x, double from, double to) {
  var s = 0.0;
  final b = math.min(x.length, 2 * (to * _sr).round());
  for (var i = 2 * (from * _sr).round(); i < b; i++) {
    s += x[i] * x[i];
  }
  return s;
}

Float32List _less(Float32List x, Float32List y) => Float32List.fromList([
  for (var i = 0; i < math.min(x.length, y.length); i++) x[i] - y[i],
]);

/// The level of [x] around [hz] over [from, to) seconds, dB.
double _tone(Float32List x, double hz, double from, double to) {
  final a = (from * _sr).round();
  final n = math.min((to * _sr).round(), x.length ~/ 2) - a;
  var best = 1e-18;
  for (var f = hz * 0.995; f < hz * 1.005; f += 0.5 / (to - from)) {
    var re = 0.0, im = 0.0;
    for (var i = 0; i < n; i++) {
      final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
      final p = 2 * math.pi * f * i / _sr;
      re += w * x[2 * (a + i)] * math.cos(p);
      im += w * x[2 * (a + i)] * math.sin(p);
    }
    best = math.max(best, (re * re + im * im) / n / n);
  }
  return _db(best);
}

void main() {
  if (!File(_ffmpeg).existsSync()) {
    test(
      'the mixer in a finished edit',
      () {},
      skip: 'needs the installed app',
    );
    return;
  }
  late Directory dir;
  late String input;
  late ZaagService z;
  setUpAll(() async {
    dir = zaagTempDir('zaag_mixer_render_');
    z = ZaagService.instance
      ..settingsPath = '${dir.path}/zaag.json'
      ..libraryDir = '${dir.path}/library'
      ..builtInDir = '${dir.path}/builtin'
      ..liveDir = '${dir.path}/live';
    z.ffmpegPath = _ffmpeg;
    Directory(z.liveDir!).createSync();
    final song = synthSong(
      bpm: 150,
      offset: 0.2,
      sr: _sr,
      seconds: 56,
      chords: const [(9, true), (2, true), (4, true), (9, true)],
      barGain: (b) => b < 8 || (b > 19 && b < 24) ? 0.3 : 1,
    );
    final voice = _voice(song.length);
    input = '${dir.path}\\song.wav';
    await encodeFile(
      _ffmpeg,
      Float32List.fromList([
        for (var i = 0; i < voice.length; i++) 0.7 * song[i ~/ 2] + voice[i],
      ]),
      _sr,
      input,
    );
  });
  tearDownAll(() {
    z
      ..result = null
      ..liveDir = null;
  });

  ZaagOptions style(String name) {
    final o = ZaagOptions();
    presetNamed(name)!.apply(o);
    return o..kickSource = KickSource.synth;
  }

  Future<ZaagResult> make(
    String name,
    ZaagOptions o, {
    ZaagEdits? edits,
    String? voice,
    String? live,
  }) => runZaagify(
    ffmpeg: _ffmpeg,
    input: input,
    output: '${dir.path}\\$name.mp3',
    bed: live,
    kicks: const [],
    o: o,
    edits: edits,
    voice: voice,
  );
  Future<Float32List> read(String path) =>
      decodeFile(_ffmpeg, path, sr: _sr, channels: 2);
  ZaagEdits editsOf(ZaagResult r) {
    final a = Analysis.fromJson(r.analysis!);
    return ZaagEdits.empty(input, a.bars ~/ 4, a.cut);
  }

  final skip = File(_ffmpeg).existsSync() ? false : 'needs ffmpeg';
  const long = Timeout(Duration(minutes: 6));

  test(
    'a mixer at 0 dB is not one sample away; kicks muted from a beat on '
    'are gone from there, and only they',
    () async {
      final o = style('Uptempo')..shape = SongShape.classic;
      final plain = await make('plain', o);
      final a = Analysis.fromJson(plain.analysis!);
      final e = editsOf(plain);
      final flat = await make(
        'flat',
        o,
        edits: e.withMix(
          MixEdits.none.put(
            MixTrack.kicks,
            TrackMix(curve: const [(0, 0), (32, 0)]),
          ),
        ),
      );
      expect(flat.editsIgnored, isFalse);
      expect(
        File(flat.output).readAsBytesSync(),
        File(plain.output).readAsBytesSync(),
      );

      final beats = EditBeats(a);
      // The middle of a drop.
      final hits = plain.kickTimes;
      final drop = hits[hits.length ~/ 2];
      final beat = beats.at(drop).round().toDouble();
      final cut = beats.secAt(beat);
      final muted = await make(
        'muted',
        o,
        edits: e.withMix(
          MixEdits.none.put(
            MixTrack.kicks,
            TrackMix(curve: [(beat, 0), (beat, -60)]),
          ),
        ),
      );
      expect(muted.kickTimes, plain.kickTimes);
      final x = await read(plain.output), y = await read(muted.output);
      expect(y.length, x.length);
      final gone = _less(x, y);
      // Before it, the same edit (as far as mp3 is the same twice).
      expect(
        _db(_energy(gone, 2, cut - 0.1) / _energy(x, 2, cut - 0.1)),
        lessThan(-35),
      );
      // After it, no low end of a kick is left.
      final to = cut + 6;
      double low(Float32List v) {
        var s = 0.0, l = 0.0;
        for (var i = (cut * _sr).round(); i < (to * _sr).round(); i++) {
          l += (v[2 * i] - l) * 0.014; // under ~100 Hz
          s += l * l;
        }
        return _db(s);
      }

      expect(low(y), lessThan(low(x) - 8));
      expect(_energy(y, cut + 0.1, to), greaterThan(0));
      // No click where they stop.
      var jump = 0.0, usual = 0.0;
      for (var i = (cut * _sr).round() - 900; i < cut * _sr + 900; i++) {
        jump = math.max(jump, (y[2 * i + 2] - y[2 * i]).abs());
        usual = math.max(usual, (x[2 * i + 2] - x[2 * i]).abs());
      }
      expect(jump, lessThan(usual * 1.2 + 0.02));
    },
    skip: skip,
    timeout: long,
  );

  for (final (name, setUpStyle) in [
    ('a cut song', () => style('Uptempo')),
    ('DJ mode, a pressed style', () => style('KRACH')..djMode = true),
  ]) {
    test(
      'the singing on its own, $name: muted it is gone, the rest '
      'stays',
      () async {
        final o = setUpStyle();
        final tag = name.replaceAll(RegExp('[^a-z]'), '');
        z
          ..options = o
          ..edits = null
          ..stemsExe = input
          ..stemsModel = input
          ..separator = _separate;
        final bed = liveBedFor('${dir.path}\\$tag.mp3', dir: z.liveDir);
        final plain = await make(tag, o, live: bed);
        expect(plain.bed, bed);
        z.result = plain;
        final stem = voiceStemFor(input, z.liveDir!)!;
        if (File(stem).existsSync()) File(stem).deleteSync();
        expect(z.canSplitVoice, isTrue);
        expect(z.voiceSplit(plain), isFalse);

        // Told to stop: nothing is left of it.
        z.separator = _slow;
        final stopped = z.splitVoice();
        expect(z.splitting, isTrue);
        await Future<void>.delayed(const Duration(seconds: 1));
        await z.cancelSplit();
        await stopped;
        expect(z.splitting, isFalse);
        expect(z.voiceSplit(plain), isFalse);
        expect(z.splitError, isNull);

        z.separator = _separate;
        var most = 0.0;
        void look() => most = math.max(most, z.splitProgress);
        z.addListener(look);
        await z.splitVoice();
        z.removeListener(look);
        expect(z.splitError, isNull);
        expect(most, greaterThan(0.8));
        expect(z.voiceSplit(plain), isTrue);
        final env = z.voiceEnvelope(plain)!;
        expect(env.length, plain.envelope.length);

        // Where it sings in the edit, by its waveform.
        final spans = <(double, double)>[];
        var from = -1;
        for (var i = 0; i < env.length; i++) {
          final on = env[i] > -40;
          if (on && from < 0) from = i;
          if (!on && from >= 0) {
            if (i - from >= 6) spans.add((from * 0.05, i * 0.05));
            from = -1;
          }
        }
        expect(spans.length, greaterThan(8));

        final e = editsOf(plain);
        // Gains of (nearly) 1 through all of it: the untouched edit.
        final one = await make(
          '$tag one',
          o,
          voice: stem,
          edits: e.withMix(
            MixEdits.none.put(MixTrack.vocals, TrackMix(db: 1e-4)),
          ),
        );
        final muted = await make(
          '$tag muted',
          o,
          voice: stem,
          edits: e.withMix(
            MixEdits.none.put(MixTrack.vocals, TrackMix(mute: true)),
          ),
        );
        expect(muted.melodyBase!['voice'], isTrue);
        expect(muted.notes.where((n) => n.startsWith('Mixer')), isEmpty);
        final x = await read(plain.output);
        final same = await read(one.output), y = await read(muted.output);
        final all = _energy(x, 0, x.length / 2 / _sr);
        final off = _db(_energy(_less(x, same), 0, 1e4) / all);
        // (The tone in the edit's own pitch.)
        final (s0, s1) = spans[spans.length ~/ 2];
        var hz = 0.0, top = -999.0;
        final sung = _less(x, y);
        for (var f = 700.0; f < 3200; f *= 1.008) {
          final l = _tone(sung, f, s0, s1);
          if (l > top) (hz, top) = (f, l);
        }
        final drops = [
          for (final (p, q) in spans) _tone(x, hz, p, q) - _tone(y, hz, p, q),
        ]..sort();
        final gone = _less(x, y);
        var apart = 0.0, there = 0.0;
        for (var i = 0; i + 1 < spans.length; i++) {
          final p = spans[i].$2 + 0.25, q = spans[i + 1].$1 - 0.15;
          if (q - p < 0.3) continue;
          apart += _energy(gone, p, q);
          there += _energy(x, p, q);
        }
        // ignore: avoid_print
        print(
          '$name: at 1 ${off.toStringAsFixed(1)} dB; voice at '
          '${hz.round()} Hz down by '
          '${[for (final d in drops) d.toStringAsFixed(0)]}; between '
          '${_db(apart / there).toStringAsFixed(1)} dB',
        );
        expect(off, lessThan(-35));
        expect(drops[drops.length ~/ 2], greaterThan(20));
        expect(_db(apart / there), lessThan(-15));

        // The live sound turns it down too, over the edit without its kicks.
        final under = await read(plain.bed!);
        final a = Analysis.fromJson(plain.analysis!);
        final live = ZaagLiveMix(Float32List(under.length), under, sr: _sr)
          ..setVoice(await loadVoice(_ffmpeg, z.liveVoiceOf(plain)!));
        final tracks = LiveTracks(
          e
              .withMix(MixEdits.none.put(MixTrack.vocals, TrackMix(mute: true)))
              .mix,
          a,
          split: live.hasVoice,
        );
        final frames = under.length ~/ 2, end = frames / _sr;
        final watch = Stopwatch()..start();
        live.patch(
          0,
          end,
          null,
          song: tracks.levels(MixTrack.song, 0, frames, _sr),
          vocals: tracks.levels(MixTrack.vocals, 0, frames, _sr),
        );
        final less = [
          for (final (p, q) in spans)
            _tone(under, hz, p, q) - _tone(live.out, hz, p, q),
        ]..sort();
        // ignore: avoid_print
        print(
          'live: down by ${[for (final d in less) d.toStringAsFixed(0)]}, '
          '${watch.elapsedMilliseconds} ms for all ${end.round()} s',
        );
        expect(less[less.length ~/ 2], greaterThan(10));

        // Without the split it stays with the song, and the edit says so.
        final kept = await make(
          '$tag kept',
          o,
          edits: e.withMix(
            MixEdits.none.put(MixTrack.vocals, TrackMix(mute: true)),
          ),
        );
        expect(
          File(kept.output).readAsBytesSync(),
          File(plain.output).readAsBytesSync(),
        );
        expect(kept.notes.where((n) => n.startsWith('Mixer')), hasLength(1));
      },
      skip: skip,
      timeout: long,
    );
  }
}
