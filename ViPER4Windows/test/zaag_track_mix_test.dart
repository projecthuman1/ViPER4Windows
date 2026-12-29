// The editor's mixer without sound files: what is saved, the Undo steps, solo,
// the levels over time, the tape of a mix, and the live sound.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_live_mix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_stretch.dart';
import 'package:viper4windows/services/zaag/zaag_tape.dart';
import 'package:viper4windows/services/zaag/zaag_track_mix.dart';
import 'package:viper4windows/services/zaag/zaag_voice_stem.dart';

Analysis _song({int bars = 32}) {
  final beats = [for (var i = 0; i < bars * 4 + 1; i++) 0.2 + i * 0.4];
  return Analysis(
    bpm: 150,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: [for (var b = 0; b < bars; b++) b < 8 ? -30.0 : -12.0],
    duration: beats.last,
  );
}

Float32List _noise(int frames, int seed) {
  final r = math.Random(seed);
  return Float32List.fromList([
    for (var i = 0; i < 2 * frames; i++) 0.3 * (2 * r.nextDouble() - 1),
  ]);
}

double _db(num x) => 10 * math.log(x + 1e-20) / math.ln10;

void main() {
  final a = _song();

  group('saved', () {
    test('a mixer comes back as it was; without one nothing is saved', () {
      final e = ZaagEdits.empty('song.mp3', 8);
      expect(e.toJson().containsKey('mix'), isFalse);
      final mix = MixEdits.none
          .put(MixTrack.kicks, TrackMix(db: -3.5, mute: true))
          .put(
            MixTrack.vocals,
            TrackMix(curve: const [(16, -60), (0, 2.5), (16, 0)]),
          );
      final back = ZaagEdits.fromJson(
        jsonDecode(jsonEncode(e.withMix(mix).toJson())) as Map,
      );
      expect(back.mix, mix);
      expect(back.isEmpty, isFalse);
      // Sorted, and both points of a step stay in their order.
      expect(back.mix.of(MixTrack.vocals).curve, [
        (0.0, 2.5),
        (16.0, -60.0),
        (16.0, 0.0),
      ]);
      expect(back.mix.of(MixTrack.song), same(TrackMix.plain));
      // Everything back at its place: as if never touched.
      final undone = back.withMix(
        mix
            .put(MixTrack.kicks, TrackMix())
            .put(MixTrack.vocals, TrackMix.plain),
      );
      expect(jsonEncode(undone.toJson()), jsonEncode(e.toJson()));
    });

    test('old and damaged data give a mixer that changes nothing', () {
      final old = ZaagEdits.empty('song.mp3', 8).toJson();
      expect(ZaagEdits.fromJson(old).mix.isEmpty, isTrue);
      for (final bad in [
        3,
        const <String>[],
        {'kicks': 4},
        {
          'kicks': {'db': 'x', 'curve': 'y'},
          'other': {'db': 3},
        },
        {
          'song': {
            'curve': [
              [1],
              ['a', 2],
            ],
          },
        },
      ]) {
        final e = ZaagEdits.fromJson({...old, 'mix': bad});
        expect(e.mix.isEmpty, isTrue, reason: '$bad');
      }
      // Out of range: as far as it goes.
      expect(TrackMix(db: 99).db, kTrackDbMax);
      expect(TrackMix(db: -99).db, kTrackDbMin);
    });
  });

  group('levels', () {
    test('a curve is straight in dB between its points, flat around them', () {
      final t = TrackMix(db: -2, curve: const [(4, 0), (8, -12), (8, 6)]);
      double db(double beat) => 20 * math.log(t.gainAt(beat)) / math.ln10;
      expect(db(-3), closeTo(-2, 1e-9));
      expect(db(6), closeTo(-8, 1e-9));
      expect(db(7.999), closeTo(-14, 0.01));
      expect(db(8), closeTo(4, 1e-9));
      expect(db(100), closeTo(4, 1e-9));
      expect(TrackMix(curve: const [(0, -60)]).gainAt(3), 0);
      expect(TrackMix(curve: const [(0, 0), (9, 0)]).isPlain, isTrue);
      expect(TrackMix(mute: true).gainAt(3), 0);
    });

    test('beats and seconds are the same places', () {
      final b = EditBeats(a);
      expect(b.at(0.2), closeTo(0, 1e-9));
      expect(b.at(0), closeTo(-0.5, 1e-9));
      expect(b.at(a.barStart(3)), closeTo(12, 1e-6));
      for (final x in [-0.4, 0.0, 13.3, 127.9, 131.0]) {
        expect(b.at(b.secAt(x)), closeTo(x, 1e-6));
      }
    });

    test('a mute is a short fade, and a kick on the beat comes in whole', () {
      const sr = 44100;
      // Silent up to beat 8, and again from beat 16.
      final t = TrackMix(curve: const [(8, -60), (8, 0), (16, 0), (16, -60)]);
      final beats = EditBeats(a);
      final g = GainCurve.of(t.gainAt, beats, sr, 12 * sr);
      final on = (beats.secAt(8) * sr).round();
      expect(g.at(on), closeTo(1, 0.03));
      expect(g.at(on - (0.03 * sr).round()), 0);
      final off = (beats.secAt(16) * sr).round();
      expect(g.at(off), closeTo(0, 0.03));
      var steepest = 0.0;
      for (var i = 1; i < 12 * sr; i++) {
        steepest = math.max(steepest, (g.at(i) - g.at(i - 1)).abs());
      }
      // (0 to 1 in no less than 10 ms.)
      expect(steepest, lessThan(1 / (0.01 * sr)));
    });

    test('solo: only those play; without a voice of its own the singing goes '
        'with the song', () {
      final mix = MixEdits.none
          .put(MixTrack.vocals, TrackMix(mute: true))
          .put(MixTrack.song, TrackMix(db: -6));
      final half = math.pow(10, -6 / 20);
      final one = TrackLevels(mix);
      expect(one.gainAt(MixTrack.vocals, 0), closeTo(half, 1e-9));
      expect(one.voiceApart, isFalse);
      final two = TrackLevels(mix, split: true);
      expect(two.gainAt(MixTrack.vocals, 0), 0);
      expect(two.gainAt(MixTrack.song, 0), closeTo(half, 1e-9));
      expect(two.voiceApart, isTrue);
      final alone = TrackLevels(
        mix,
        split: true,
        solo: const {MixTrack.kicks, MixTrack.vocals},
      );
      expect(alone.gainAt(MixTrack.kicks, 0), 1);
      expect(alone.gainAt(MixTrack.song, 0), 0);
      expect(alone.sounds(MixTrack.vocals), isFalse, reason: 'it is muted');
      expect(
        TrackLevels(mix, solo: const {MixTrack.vocals}).hears(MixTrack.song),
        isTrue,
      );
    });
  });

  group('controller', () {
    late Directory tmp;
    late ZaagService z;
    late ZaagEditorController c;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('zaag_mixer');
      z = ZaagService.instance
        ..settingsPath = '${tmp.path}/zaag.json'
        ..libraryDir = '${tmp.path}/library'
        ..builtInDir = '${tmp.path}/builtin'
        ..liveDir = '${tmp.path}/live'
        ..options = ZaagOptions()
        ..edits = null;
      File('${tmp.path}/song.mp3').writeAsStringSync('song');
      z.result = ZaagResult(
        output: '${tmp.path}/out.mp3',
        songBpm: 150,
        kickBpm: 150,
        speed: 1,
        kicksPerBeat: 1,
        key: 'Am',
        kickName: 'Kick 01',
        kickSemitones: 0,
        sections: 2,
        drops: 2,
        seconds: 1,
        stats: const RenderStats(0, 0, 0, 0, 0),
        input: '${tmp.path}/song.mp3',
        analysis: a.toJson(),
        options: z.options.toJson(),
        envelope: List.filled(400, -20.0),
      );
      c = ZaagEditorController(z);
    });
    tearDown(() {
      c.dispose();
      z
        ..result = null
        ..edits = null
        ..liveDir = null;
      tmp.deleteSync(recursive: true);
    });

    test('a drag is one Undo step, heard all along', () {
      var told = 0;
      c.addListener(() => told++);
      final plan = c.plan;
      for (var i = 1; i <= 5; i++) {
        c.setTrackDb(MixTrack.kicks, -1.0 * i, done: false);
        expect(z.edits!.mix.of(MixTrack.kicks).db, -i);
        expect(c.canUndo, isFalse);
      }
      expect(told, 5);
      expect(c.plan, same(plan), reason: 'no kick moves');
      c.setTrackDb(MixTrack.kicks, -5);
      expect(c.unheard, 1);
      expect(c.canUndo, isTrue);
      c.undo();
      expect(c.edits.mix.isEmpty, isTrue);
      expect(c.canUndo, isFalse);
      c.redo();
      expect(c.trackOf(MixTrack.kicks).db, -5);
      // Back where it began: no step.
      c.setTrackDb(MixTrack.kicks, 2, done: false);
      c.setTrackDb(MixTrack.kicks, -5);
      c.undo();
      expect(c.edits.mix.isEmpty, isTrue);
      expect(c.unheard, 0);
    });

    test('a drag cut short by another change is a step of its own', () {
      c.setTrackDb(MixTrack.song, 3, done: false);
      c.toggleTrackMute(MixTrack.kicks);
      expect(c.trackOf(MixTrack.kicks).mute, isTrue);
      c.setTrackDb(MixTrack.song, 6, done: false);
      c.setEnding(Ending.values.firstWhere((e) => e != c.ending));
      c.undo();
      expect(c.trackOf(MixTrack.song).db, 6);
      c.undo();
      expect(c.trackOf(MixTrack.song).db, 3);
      expect(c.trackOf(MixTrack.kicks).mute, isTrue);
    });

    test('curve, mute and reset', () {
      c.setTrackCurve(MixTrack.melody, const [(8, -6), (0, 0)]);
      expect(c.trackOf(MixTrack.melody).curve, [(0.0, 0.0), (8.0, -6.0)]);
      c.toggleTrackMute(MixTrack.melody);
      expect(c.audible(MixTrack.melody), isFalse);
      c.resetMix();
      expect(c.edits.mix.isEmpty, isTrue);
      expect(c.audible(MixTrack.melody), isTrue);
      c.resetMix();
      c.undo();
      expect(c.trackOf(MixTrack.melody).mute, isTrue);
      expect(c.trackOf(MixTrack.melody).curve, hasLength(2));
    });

    test('solo is for listening: told, not saved, no Undo', () {
      var told = 0;
      c.addListener(() => told++);
      c.toggleSolo(MixTrack.kicks);
      expect(told, 1);
      expect(c.solo, {MixTrack.kicks});
      expect(c.audible(MixTrack.kicks), isTrue);
      expect(c.audible(MixTrack.song), isFalse);
      expect(c.edits.isEmpty, isTrue);
      expect(c.unheard, 0);
      expect(c.canUndo, isFalse);
      c.toggleSolo(MixTrack.kicks);
      expect(MixTrack.values.every(c.audible), isTrue);
    });

    test('the singing: split once its files are there, with its waveform', () {
      final r = z.result!;
      expect(z.voiceSplit(r), isFalse);
      expect(z.voiceEnvelope(r), isNull);
      final bed = liveBedFor(r.output, dir: z.liveDir);
      Directory(z.liveDir!).createSync();
      File(voiceStemFor(r.input, z.liveDir!)!).writeAsStringSync('x');
      File(liveVoiceFor(bed)).writeAsStringSync('x');
      saveVoiceEnvelope(liveVoiceEnvelopeFor(bed), const [-30, -12.5, -60]);
      expect(z.voiceSplit(r), isTrue);
      final e = z.voiceEnvelope(r)!;
      expect(e, hasLength(r.envelope.length));
      expect(e.take(4), [-30, -12.5, -60, -60]);
      expect(z.voiceEnvelope(r), same(e));
      expect(c.voiceApart, isTrue);
      // The file was made without: a Remake would change what is heard.
      c.toggleTrackMute(MixTrack.vocals);
      expect(c.audible(MixTrack.vocals), isFalse);
      expect(c.audible(MixTrack.song), isTrue);
      // Cleaned up like the live files.
      cleanLiveBeds(
        z.liveDir!,
        now: DateTime.now().add(const Duration(days: 8)),
      );
      expect(z.voiceSplit(r), isFalse);
    });
  });

  test('the tape gives the second pass what the first one read', () {
    final tape = MixTape();
    var asked = 0;
    int read(int x) => taped(() {
      asked++;
      // (Inner ones are part of the outer one.)
      return taped(() => x);
    });
    expect(read(1), 1);
    expect(tape.record(() => read(2) + read(3)), 5);
    expect(asked, 3);
    expect(tape.replay(() => read(20) + read(30)), 5);
    expect(asked, 3);
    expect(MixTape.now, isNull);
    expect(() => tape.replay(() => read(1)), throwsStateError);
  });

  test('a voice stretched with its song stays a part of it', () {
    const sr = 44100;
    final rest = _noise(3 * sr, 1), voice = Float32List(6 * sr);
    for (var i = sr; i < 2 * sr; i++) {
      voice[2 * i] = 0.2 * math.sin(2 * math.pi * 440 * i / sr);
      voice[2 * i + 1] = voice[2 * i] * 0.5;
    }
    final song = Float32List.fromList([
      for (var i = 0; i < rest.length; i++) rest[i] + voice[i],
    ]);
    const by = 1.17;
    final n = 2 * (song.length ~/ 2 / by).round();
    final sung = Float32List(n), other = Float32List(n);
    final out = timeStretch(song, sr, by, part: voice, partOut: sung);
    expect(out, timeStretch(song, sr, by), reason: 'the song is not touched');
    timeStretch(song, sr, by, part: rest, partOut: other);
    var off = 0.0, all = 0.0;
    for (var i = 0; i < n; i++) {
      off += math.pow(out[i] - sung[i] - other[i], 2);
      all += out[i] * out[i];
    }
    expect(_db(off / all), lessThan(-90));
  });

  test('a voice is found as it is in the mix', () {
    const sr = 44100;
    final rest = _noise(4 * sr, 3), voice = Float32List(8 * sr);
    for (var i = sr; i < 3 * sr; i++) {
      final f = 300 + 100 * math.sin(i / sr * 5);
      voice[2 * i] = voice[2 * i + 1] =
          0.3 * math.sin(2 * math.pi * f * i / sr);
    }
    final song = Float32List(8 * sr), mixed = Float32List(8 * sr);
    for (var i = 0; i < song.length; i++) {
      song[i] = rest[i] + voice[i];
      // Half as loud, with something new on top.
      mixed[i] = 0.5 * song[i];
    }
    final kick = _noise(sr ~/ 10, 9);
    for (var s = 0; s < 4; s++) {
      for (var i = 0; i < kick.length; i++) {
        mixed[2 * s * sr + i] += kick[i];
      }
    }
    final got = voiceInMix(voice, middleOf(song), mixed);
    var off = 0.0, all = 0.0;
    for (var i = 0; i < got.length; i++) {
      off += math.pow(got[i] - 0.5 * voice[i], 2);
      all += math.pow(0.5 * voice[i], 2);
    }
    expect(_db(off / all), lessThan(-15));
  });

  group('live', () {
    List<String> bars() => [for (var b = 0; b < a.bars; b++) 'b$b'];

    test('a bar\'s key changes where the mixer does, and only there', () {
      expect(LiveTracks(MixEdits.none, a).keys(bars()), bars());
      final mix = MixEdits.none.put(
        MixTrack.kicks,
        TrackMix(curve: const [(16, 0), (16, -60), (24, -60), (24, 0)]),
      );
      final now = LiveTracks(mix, a).keys(bars());
      // (The fades at its ends lie just before the beats.)
      expect(changedRuns(bars(), now), [(3, 6)]);
      // A dip inside one bar is seen too.
      final dip = MixEdits.none.put(
        MixTrack.song,
        TrackMix(curve: const [(41, 0), (42, -9), (43, 0)]),
      );
      expect(changedRuns(bars(), LiveTracks(dip, a).keys(bars())), [(10, 11)]);
      final solo = LiveTracks(
        MixEdits.none,
        a,
        solo: const {MixTrack.melody},
      ).keys(bars());
      expect(changedRuns(bars(), solo), [(0, a.bars)]);
      // The voice split off: the same faders sound another way.
      final song = MixEdits.none.put(MixTrack.song, TrackMix(db: -6));
      expect(
        LiveTracks(song, a).keys(bars()),
        isNot(LiveTracks(song, a, split: true).keys(bars())),
      );
    });

    test('a change of the whole song starts at the bar that plays', () {
      final runs = liveRuns(const [(0, 20), (25, 27)], 9);
      expect(runs.first, (9, 13));
      expect(runs.every((r) => r.$2 - r.$1 <= kLiveRun), isTrue);
      final seen = [
        for (final (x, y) in runs)
          for (var b = x; b < y; b++) b,
      ]..sort();
      expect(seen, [for (var b = 0; b < 20; b++) b, 25, 26]);
    });

    test('kicks muted: none of the render is left where pieces meet, and no '
        'jump', () {
      const sr = 48000;
      // The render: the bed and a loud steady "kick" all along.
      final bed = Float32List(4 * sr), render = Float32List(4 * sr);
      for (var i = 0; i < 2 * sr; i++) {
        final x = 0.2 * math.sin(2 * math.pi * 100 * i / sr);
        bed[2 * i] = bed[2 * i + 1] = x;
        render[2 * i] = render[2 * i + 1] =
            x + 0.5 * math.sin(2 * math.pi * 1000 * i / sr);
      }
      final live = ZaagLiveMix(render, bed);
      const over = ZaagLiveMix.fadeSec;
      live.patch(1, 1.5 + over, null, joins: (false, true));
      live.patch(1.5 - over, 2, null, joins: (true, false));
      for (var i = (1.45 * sr).round(); i < (1.55 * sr).round(); i++) {
        expect(live.out[2 * i], closeTo(bed[2 * i], 1e-3));
      }
      // Back to the render in one of the two.
      live.restore(1.5, 2, joins: (true, false));
      expect(live.out[3 * sr + 2000], render[3 * sr + 2000]);
      var jump = 0.0;
      for (var i = sr; i < 2 * sr - 1; i++) {
        jump = math.max(jump, (live.out[2 * i + 2] - live.out[2 * i]).abs());
      }
      expect(jump, lessThan(0.08));
    });

    test('song and singing at their own levels', () {
      const sr = 48000;
      final voice = Float32List(2 * sr)..fillRange(0, 2 * sr, 0.1);
      final bed = Float32List(2 * sr)..fillRange(0, 2 * sr, 0.3);
      final live = ZaagLiveMix(Float32List(2 * sr), bed)..setVoice(voice);
      double with_(MixEdits mix, {Set<MixTrack> solo = const {}}) {
        final t = LiveTracks(mix, a, split: true, solo: solo);
        live.patch(
          0,
          1,
          null,
          song: t.levels(MixTrack.song, 0, sr, sr),
          vocals: t.levels(MixTrack.vocals, 0, sr, sr),
        );
        return live.out[sr];
      }

      expect(with_(MixEdits.none), closeTo(0.3, 1e-3));
      expect(
        with_(MixEdits.none.put(MixTrack.vocals, TrackMix(mute: true))),
        closeTo(0.2, 1e-3),
      );
      expect(
        with_(MixEdits.none, solo: const {MixTrack.vocals}),
        closeTo(0.1, 1e-3),
      );
    });
  });
}
