// The sound FX step of a job, end to end on made-up sounds: read (a broken
// or silent one skipped with a note, a cancel passed on), tuned, through
// its effect, placed and fitted; the hits in order, a pre-drop one ending
// on the downbeat, notes for the result card.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_fx.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_job.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_mix.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_place.dart';

import 'zaag_plan_checks.dart';

const _sr = 44100;

Float32List _tone(double sec, double hz, double Function(double t) env) {
  final n = (sec * _sr).round();
  final x = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    x[2 * i] = x[2 * i + 1] = 0.5 * env(t) * math.sin(2 * math.pi * hz * t);
  }
  return x;
}

final _sounds = <String, Float32List>{
  'horn.wav': _tone(0.7, 440, (t) => math.min(1.0, t / 0.005)),
  'riser.wav': _tone(
    3,
    300,
    (t) => math.pow(10, (-30 + 30 * t / 3) / 20).toDouble(),
  ),
  'silent.wav': Float32List(_sr * 2),
};

/// The decode the job gets: the sounds above; anything else fails.
final _calls = <(String, int, int, String?)>[];
Future<Float32List> _decode(
  String path, {
  required int sr,
  required int channels,
  String? filter,
}) async {
  _calls.add((path, sr, channels, filter));
  if (path == 'cancel.wav') throw const ZaagJobError('Cancelled');
  final x = _sounds[path];
  if (x == null) throw StateError('ffmpeg failed');
  return x;
}

Analysis _scaled(Analysis a, ZaagOptions o) {
  final tp = tempoPlanFor(a.bpm, o);
  return a.scaled(
    tp.speed,
    semitones: tp.semitones.round(),
    pitchRatio: o.pitchWithSpeed ? tp.speed : null,
  );
}

void main() {
  final song = steadySong(128, [
    for (var b = 0; b < 16; b++) -34.0,
    for (var d = 0; d < 3; d++) ...[
      for (var b = 0; b < 24; b++) -10.0,
      for (var b = 0; b < 12; b++) -30.0,
    ],
    for (var b = 0; b < 8; b++) -34.0,
  ]);
  final o = preset('Hardstyle');
  final a = _scaled(song, o);
  final plan = planFor(song, o);

  Future<SfxRun?> run(
    List<SfxJobSound> sounds, {
    List<String> notes = const [],
  }) => prepareSfx(
    ffmpeg: 'ffmpeg.exe',
    job: SfxJob(sounds, notes: notes),
    plan: plan,
    a: a,
    o: o,
    take: 0,
    sr: _sr,
    decode: _decode,
  );

  test('places and fits each sound; broken and silent ones are skipped '
      'with a note', () async {
    _calls.clear();
    final r = (await run([
      const SfxJobSound(path: 'horn.wav', name: 'air horn', trimStart: 0.2),
      const SfxJobSound(
        path: 'riser.wav',
        name: 'riser',
        placement: SfxPlacementPreset.preDrop,
        fx: {'on': true, 'reverb': 0.4, 'echoMs': 250, 'echoFb': 0.5},
      ),
      const SfxJobSound(path: 'broken.wav', name: 'broken'),
      const SfxJobSound(path: 'silent.wav', name: 'quiet'),
    ]))!;
    // Read at the edit's rate, in stereo, from the trims.
    expect(_calls.first, ('horn.wav', _sr, 2, sfxDecodeFilter(0.2, 0)));
    expect(_calls.length, 4);
    expect(r.notes, contains('Sound FX: "broken" could not be read (skipped)'));
    expect(r.notes, contains('Sound FX: "quiet" is silent (skipped)'));
    expect(r.notes.first, startsWith('Sound FX: air horn ×'));
    expect(r.notes.first, contains('riser ×'));
    expect(r.layer.hits.length, r.hits.length);
    expect(r.hits.length, greaterThanOrEqualTo(4));
    for (var i = 1; i < r.hits.length; i++) {
      expect(r.hits[i].start, greaterThanOrEqualTo(r.hits[i - 1].start));
    }
    final drops = sfxDrops(plan);
    for (var i = 0; i < r.hits.length; i++) {
      final h = r.hits[i];
      final l = r.layer.hits[i];
      expect(l.startFrame, (h.start * _sr).round());
      expect(l.pcm.length ~/ 2, closeTo((h.end - h.start) * _sr, 2));
      expect(l.pcm.every((v) => v.isFinite), isTrue);
      expect(l.loudDb, greaterThan(-40));
      if (h.kind == SfxSlotKind.preDrop) {
        // Ends on the downbeat, the last sample silent.
        expect(drops.any((d) => (d - h.end).abs() < 1e-3), isTrue);
        expect(l.pcm[l.pcm.length - 1], closeTo(0, 1e-6));
        expect(l.dipDb, 0); // a riser doesn't dip the song
      }
      if (h.kind == SfxSlotKind.onDrop) {
        // An 8th after the downbeat, or between two kicks of a flavor.
        expect(
          drops.any((d) => (h.anchor - d - sfxDropLate(plan, d)).abs() < 1e-3),
          isTrue,
        );
        expect(h.anchor - h.start, lessThan(0.03));
        expect(l.duckDepth, 0.5);
      }
    }
    expect(r.hits.where((h) => h.sound == 0).length, inInclusiveRange(2, 4));
    expect(r.hits.where((h) => h.sound == 1), isNotEmpty);
    expect(
      r.hits
          .where((h) => h.sound == 1)
          .every((h) => h.kind == SfxSlotKind.preDrop),
      isTrue,
    );
    // Gains come from the render's report.
    r.layer.report = SfxMixReport(-20, [
      for (var i = 0; i < r.hits.length; i++) -i.toDouble(),
    ]);
    expect(r.mixedHits.map((h) => h.gainDb), [
      for (var i = 0; i < r.hits.length; i++) -i.toDouble(),
    ]);
  });

  test('the echo is synced to the tempo and the tail cut before the next '
      'event', () async {
    final r = (await run([
      const SfxJobSound(
        path: 'horn.wav',
        name: 'horn',
        placement: SfxPlacementPreset.afterDrop,
        amount: SfxAmount.often,
        fx: {'on': true, 'echoMs': 333, 'echoFb': 0.8, 'echoMix': 0.6},
      ),
    ]))!;
    expect(r.hits, isNotEmpty);
    for (var i = 0; i < r.hits.length; i++) {
      final pcm = r.layer.hits[i].pcm;
      // Faded to silence at its end.
      expect(pcm[pcm.length - 2].abs(), lessThan(1e-3));
      // No hit runs into the next.
      if (i + 1 < r.hits.length) {
        expect(r.hits[i].end, lessThanOrEqualTo(r.hits[i + 1].start + 1e-9));
      }
    }
  });

  test(
    'tuning: a pitched sound is moved into the key, a noise is noted',
    () async {
      _sounds['noise.wav'] = () {
        final rnd = math.Random(4);
        return Float32List.fromList([
          for (var i = 0; i < _sr; i++) ...[
            for (var c = 0; c < 2; c++) 0.3 * (rnd.nextDouble() * 2 - 1),
          ],
        ]);
      }();
      final r = (await run([
        const SfxJobSound(path: 'horn.wav', name: 'horn', tuneToKey: true),
        const SfxJobSound(path: 'noise.wav', name: 'noise', tuneToKey: true),
      ]))!;
      expect(r.notes, contains('Sound FX: "noise" not tuned (no clear pitch)'));
      expect(r.notes.any((n) => n.contains('"horn" not tuned')), isFalse);
    },
  );

  test('tuning counts the effect\'s pitch shift: the hit plays on a note of '
      'the key', () async {
    final r = (await run([
      const SfxJobSound(
        path: 'horn.wav',
        name: 'horn',
        tuneToKey: true,
        fx: {'on': true, 'pitch': 2.5},
      ),
    ]))!;
    expect(r.hits, isNotEmpty);
    final p = sfxPitch(r.layer.hits.first.pcm, _sr)!;
    final scale = a.key.minor
        ? const [0, 2, 3, 5, 7, 8, 10]
        : const [0, 2, 4, 5, 7, 9, 11];
    final x = p.pc + p.cents / 100 - (a.tuningCents + a.shiftCents) / 100;
    var best = 12.0;
    for (final d in scale) {
      var e = (x - a.key.root - d) % 12;
      if (e > 6) e -= 12;
      best = math.min(best, e.abs());
    }
    // Without the shift counted it was 50 cents off every note.
    expect(best * 100, lessThan(10));
  });

  test(
    'a cancel while reading stops the job; an empty job does nothing',
    () async {
      await expectLater(
        run([
          const SfxJobSound(path: 'horn.wav', name: 'horn'),
          const SfxJobSound(path: 'cancel.wav', name: 'x'),
        ]),
        throwsA(isA<ZaagJobError>()),
      );
      expect(await run(const []), isNull);
    },
  );

  test('a song without drops: the sound is noted, nothing plays', () async {
    final flat = steadySong(128, [for (var b = 0; b < 40; b++) -10.0]);
    final r = (await prepareSfx(
      ffmpeg: 'ffmpeg.exe',
      job: const SfxJob([SfxJobSound(path: 'horn.wav', name: 'horn')]),
      plan: const ZaagPlan([], [Section(0, 60)], [], 0.25),
      a: flat,
      o: o,
      take: 0,
      sr: _sr,
      decode: _decode,
    ))!;
    expect(r.layer.isEmpty, isTrue);
    expect(r.notes, ['Sound FX: "horn" found no place that fits']);
  });
}
