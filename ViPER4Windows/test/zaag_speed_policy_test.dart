// The speed policy: which kick tempo, kicks per beat, speed and semitone
// split each style picks for a song, and the ffmpeg filter that plays it.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_simple.dart';

import 'zaag_plan_checks.dart' show beforeFast;

ZaagOptions style(String name) {
  final o = ZaagOptions();
  zaagPresets.firstWhere((p) => p.name == name).apply(o);
  return o;
}

double log2(double x) => math.log(x) / math.ln2;

/// Terror at the tempo it had before the song sped up for it.
ZaagOptions slowTerror() => style('Terror')
  ..targetBpm = 160
  ..minBpm = 150
  ..maxBpm = 200
  ..feel = TempoFeel.auto;

/// Kick tempos the planner tries in [o]'s range (0.5 BPM steps and ends).
List<double> rangeKicks(ZaagOptions o) => [
  o.minBpm,
  o.maxBpm,
  for (var b = (o.minBpm * 2).ceilToDouble() / 2; b <= o.maxBpm; b += 0.5) b,
];

/// Whether any kick tempo in range, at one or two kicks per beat and up to
/// [maxSplitSemitones] semitones, stretches within [minAtempo]..[maxAtempo].
bool anyLimitedPlan(double bpm, ZaagOptions o) {
  for (final k in [1, 2]) {
    for (final kick in rangeKicks(o)) {
      final s = kick / (bpm * k);
      for (var n = 0; n <= maxSplitSemitones; n++) {
        final r = s / math.pow(2, n / 12);
        if (r >= minAtempo - 1e-9 && r <= maxAtempo + 1e-9) return true;
      }
    }
  }
  return false;
}

void main() {
  group('Speed it up (Terror)', () {
    final terror = style('Terror');

    test('a song at a normal tempo goes a lot faster, and never slower', () {
      final p = tempoPlanFor(128, terror);
      expect(p.kickBpm(128), 190);
      expect(p.kicksPerBeat, 1);
      // (The kicks follow the song's key: they stay as deep as they were.)
      expect(p.semitones, 0);
      for (var bpm = 60.0; bpm <= 200; bpm += 0.5) {
        final p = tempoPlanFor(bpm, terror);
        final why = '$bpm: $p';
        expect(p.speed, greaterThanOrEqualTo(1), reason: why);
        if (bpm >= 95 && bpm <= 150) {
          expect(p.speed, greaterThan(1.25), reason: why);
        }
        if (bpm <= 170) expect(p.speed, greaterThan(1.09), reason: why);
        expect(p.semitones, 0, reason: why);
        expect(p.speed, lessThanOrEqualTo(kFastReach + 1e-9), reason: why);
        expect(p.kickBpm(bpm), inInclusiveRange(140, 205.01), reason: why);
      }
    });

    test('a tempo set by hand is kept where the song can reach it', () {
      final o = style('Terror')..setKickTempo(160);
      for (var bpm = 100.0; bpm <= 165; bpm += 1) {
        final p = tempoPlanFor(bpm, o);
        expect(p.speed, greaterThanOrEqualTo(1), reason: '$bpm: $p');
        expect(p.kickBpm(bpm), inInclusiveRange(150, 170.01), reason: '$p');
      }
      // Out of reach: as near as it gets, and still not slower.
      final far = tempoPlanFor(128, style('Terror')..setKickTempo(240));
      expect(far.speed, inInclusiveRange(1, kFastMax));
      // A song far over the kicks still comes down to them.
      final slow = tempoPlanFor(150, style('Terror')..setKickTempo(120));
      expect(slow.speed, lessThan(1));
    });

    test('Slower and Faster move the song, not only the number', () {
      final speed = simpleQuestions.firstWhere((q) => q.id == 'speed');
      for (var bpm = 70.0; bpm <= 170; bpm += 1) {
        for (final name in ['Terror', 'Uptempo', 'Raw uptempo']) {
          final at = [
            for (final i in [0, 1, 2])
              () {
                final o = style(name);
                speed.choices[i].apply(o, style(name));
                return tempoPlanFor(bpm, o);
              }(),
          ];
          final why = '$name at $bpm: $at';
          // (A song with two kicks a beat may get one: slower kicks then.)
          if (at[1].kicksPerBeat == at[0].kicksPerBeat) {
            expect(at[0].speed, lessThan(at[1].speed), reason: why);
          }
          expect(at[0].kickBpm(bpm), lessThan(at[1].kickBpm(bpm)), reason: why);
          expect(at[2].speed, greaterThanOrEqualTo(at[1].speed), reason: why);
        }
      }
    });

    test('works in any style, with 3:2 and with the pitch', () {
      for (final p in zaagPresets) {
        for (var bpm = 60.0; bpm <= 200; bpm += 5) {
          for (final ratio in TempoRatio.values) {
            final o = ZaagOptions();
            p.apply(o);
            o
              ..feel = TempoFeel.faster
              ..ratio = ratio;
            final t = tempoPlanFor(bpm, o);
            final why = '${p.name} ${ratio.name} $bpm: $t';
            // (What an explicit choice may do to a song.)
            expect(t.speed, inInclusiveRange(0.5, 2), reason: why);
            if (!o.pitchWithSpeed) expect(t.semitones, 0, reason: why);
            if (ratio == TempoRatio.triplet && !o.pitchWithSpeed) {
              expect(t.perBar, 6, reason: why);
            }
          }
        }
      }
    });

    test('uptempo speeds songs up too, and never slows one down', () {
      for (final (name, before) in [
        ('Uptempo', (200.0, 190.0, 220.0)),
        ('Raw uptempo', (205.0, 195.0, 225.0)),
      ]) {
        final o = style(name), top = o.maxBpm * 1.06;
        for (var bpm = 60.0; bpm <= 220; bpm += 0.5) {
          final p = tempoPlanFor(bpm, o), why = '$name at $bpm: $p';
          expect(p.semitones, 0, reason: why);
          expect(
            p.speed,
            inInclusiveRange(1, bpm < 65 ? kFastMax : kFastReach + 1e-9),
            reason: why,
          );
          expect(
            p.kickBpm(bpm),
            inInclusiveRange(o.minBpm - 0.01, top + 0.01),
            reason: why,
          );
          // (The rest already has its double kicks at that tempo.)
          if (bpm >= 115 && bpm <= 150) {
            expect(p.speed, greaterThan(1.3), reason: why);
          }
        }
        expect(tempoPlanFor(128, o).kickBpm(128), closeTo(190, 1.5));

        // Settings that never touched the tempo move over.
        final was = style(name)
          ..targetBpm = before.$1
          ..minBpm = before.$2
          ..maxBpm = before.$3
          ..feel = TempoFeel.auto;
        expect(tempoPlanFor(128, was).speed, lessThan(0.9));
        final now = ZaagOptions.fromJson(withFastTempo(was.toJson()));
        expect(presetMatches(presetNamed(name)!, now), isTrue);
        // (Songs only a doubled tempo makes so fast.)
        for (final bpm in [224.0, 240.0, 255.0]) {
          final p = tempoPlanFor(bpm, o);
          expect(p.kickBpm(bpm), closeTo(o.maxBpm, 0.01), reason: '$p');
        }
        final triple = {...was.toJson(), 'ratio': TempoRatio.related.name};
        expect(withFastTempo(triple), same(triple));
        final mine = (was..setKickTempo(200)).toJson();
        expect(withFastTempo(mine), same(mine));
      }
    });

    test('settings from before get the new tempo, a changed one stays', () {
      final was = slowTerror().toJson();
      final now = ZaagOptions.fromJson(withFastTempo(was));
      expect(presetMatches(presetNamed('Terror')!, now), isTrue);
      final mine = (slowTerror()..setKickTempo(160)).toJson();
      expect(withFastTempo(mine), same(mine));
      final hard = style('Hard').toJson();
      expect(withFastTempo(hard), same(hard));
    });

    test('settings of no style speed songs up too', () {
      final plain = ZaagOptions();
      expect(tempoPlanFor(128, plain).speed, lessThan(0.9));
      final now = ZaagOptions.fromJson(withFastTempo(plain.toJson()));
      expect(tempoPlanFor(128, now).speed, greaterThan(1.4));
      expect(now.style, '');
    });

    test('two songs uptempo could join before still join', () {
      final now = style('Uptempo');
      final was = beforeFast(style('Uptempo'));
      for (var a = 76.0; a <= 136; a += 3) {
        for (var b = a; b <= 180; b += 3) {
          if (twoSongTempo(a, b, was) == null) continue;
          expect(twoSongTempo(a, b, now), isNotNull, reason: '$a + $b');
        }
      }
    });

    test('two songs still meet on one tempo', () {
      for (var a = 95.0; a <= 170; a += 5) {
        for (var b = a; b <= 170; b += 5) {
          final j = twoSongTempo(a, b, terror);
          if (j == null) continue;
          for (final p in [j.a, j.b]) {
            expect(p.semitones, 0, reason: '$a + $b: $p');
            expect(p.speed, inInclusiveRange(minAtempo, kFastReach + 1e-9));
          }
          expect(j.a.kickBpm(a), closeTo(j.bpm, 0.02));
          expect(j.b.kickBpm(b), closeTo(j.bpm, 0.02));
        }
      }
      final j = twoSongTempo(128, 132, terror)!;
      expect(j.bpm, inInclusiveRange(140, 205));
      expect(j.a.speed, greaterThan(1.2));
      expect(j.b.speed, greaterThan(1.2));
    });
  });

  group('reference and fixes on Terror at 160 BPM', () {
    final terror = slowTerror();

    test('Claim it (128 BPM) is unchanged: kick 160, x1, 1.25, 0 st', () {
      final p = tempoPlanFor(128, terror);
      expect(p.kicksPerBeat, 1);
      expect(p.speed, 1.25);
      expect(p.semitones, 0);
      expect(p.atempo, 1.25);
      expect(p.kickBpm(128), 160);
      expect(speedStages(p.speed, p.semitones), (
        filter: 'anull',
        stretch: 1.25,
      ));
    });

    test('a song inside the range plays at exactly its own speed', () {
      final p = tempoPlanFor(165, terror);
      expect(p.speed, 1.0);
      expect(p.kicksPerBeat, 1);
      expect(p.kickBpm(165), 165);
      expect(p.stretches, isFalse);
      expect(speedStages(p.speed, p.semitones), (
        filter: 'anull',
        stretch: null,
      ));
    });

    test('x2 at the song\'s own speed beats slowing it down', () {
      final p = tempoPlanFor(100, terror);
      expect(p.speed, 1.0);
      expect(p.kicksPerBeat, 2);
      expect(p.kickBpm(100), 200);
      for (final name in ['Hard', 'Raw uptempo', 'Uptempo']) {
        final q = tempoPlanFor(100, style(name));
        expect(q.speed, 1.0, reason: name);
        expect(q.kicksPerBeat, 2, reason: name);
      }
    });

    test('a big speed-up is split into semitones and a smaller stretch', () {
      // Extra Life (115 BPM): +1 semitone at kick 152.5, stretch 1.252.
      final p = tempoPlanFor(115, terror);
      expect(p.semitones, inInclusiveRange(1, 2));
      expect(p.atempo, lessThanOrEqualTo(maxAtempo));
      expect(p.stretches, isTrue);
      expect(p.kickBpm(115), inInclusiveRange(150, 200));
      // Morning (124 BPM): the kick moves down a little instead.
      final m = tempoPlanFor(124.01, terror);
      expect(m.semitones, 0);
      expect(m.kickBpm(124.01), closeTo(155.5, 0.01));
      expect(m.atempo, lessThanOrEqualTo(maxAtempo));
      // A speed-up the stretch can do alone keeps the key.
      expect(tempoPlanFor(128, style('Hardstyle')).semitones, 0);
    });
  });

  group('every style, 60..220 BPM', () {
    test('finite plans within the limits', () {
      for (final preset in zaagPresets) {
        final o = ZaagOptions();
        preset.apply(o);
        // (Has a group of its own.)
        if (o.feel == TempoFeel.faster) continue;
        for (var bpm = 60.0; bpm <= 220; bpm += 0.5) {
          final p = tempoPlanFor(bpm, o);
          final why = '${preset.name} at $bpm: $p';
          expect(p.speed.isFinite && p.speed > 0, isTrue, reason: why);
          expect(p.semitones.isFinite, isTrue, reason: why);
          expect(p.atempo.isFinite, isTrue, reason: why);
          expect(p.kicksPerBeat, anyOf(1, 2), reason: why);
          // Styles are classic: no 3:2 unless one or two kicks per beat
          // can't stay within the stretch limits; then 3:2 at the song's
          // own speed, in range.
          if (p.perBar == 6) {
            expect(anyLimitedPlan(bpm, o), isFalse, reason: why);
            expect(o.pitchWithSpeed, isFalse, reason: why);
            expect(p.speed, 1, reason: why);
            expect(p.semitones, 0, reason: why);
            expect(
              p.kickBpm(bpm),
              inInclusiveRange(o.minBpm - 1e-6, o.maxBpm + 1e-6),
              reason: why,
            );
            continue;
          }
          expect(p.perBar, 4 * p.kicksPerBeat, reason: why);
          if (o.pitchWithSpeed) {
            // At most 5 semitones up; a stretch only on top of the full 5,
            // within the limit.
            expect(p.semitones, lessThanOrEqualTo(maxPitchUp + 1e-9));
            expect(p.atempo, inInclusiveRange(1 - 1e-9, maxAtempo + 1e-9));
            if (p.stretches) expect(p.semitones, maxPitchUp, reason: why);
            continue;
          }
          // Pitch-kept: whole semitones, at most two, only up.
          expect(p.semitones, inInclusiveRange(0, maxSplitSemitones));
          expect(p.semitones, p.semitones.roundToDouble(), reason: why);
          if (p.semitones > 0) expect(p.speed, greaterThan(maxAtempo));
          // Within the stretch limits and the range whenever possible.
          if (anyLimitedPlan(bpm, o)) {
            expect(p.atempo, lessThanOrEqualTo(maxAtempo + 1e-9), reason: why);
            expect(
              p.atempo,
              greaterThanOrEqualTo(minAtempo - 1e-9),
              reason: why,
            );
            expect(
              p.kickBpm(bpm),
              inInclusiveRange(o.minBpm - 1e-6, o.maxBpm + 1e-6),
              reason: why,
            );
          }
          // The song's own tempo (or double) in range: never a small
          // stretch, and never slowed down.
          final own = [
            1,
            2,
          ].any((k) => bpm * k >= o.minBpm && bpm * k <= o.maxBpm);
          if (own) {
            expect(p.speed, greaterThanOrEqualTo(1), reason: why);
            final small =
                (p.speed > 0.95 && p.speed < 1) ||
                (p.speed > 1 && p.speed < 1.05);
            expect(small, isFalse, reason: why);
          }
        }
      }
    });

    test('Sped up raises the pitch by 5 semitones at most', () {
      final o = style('Sped up');
      for (var bpm = 60.0; bpm <= 220; bpm += 0.5) {
        final p = tempoPlanFor(bpm, o);
        final why = '$bpm: $p';
        expect(p.semitones, lessThanOrEqualTo(5.0 + 1e-9), reason: why);
        expect(p.semitones, closeTo(12 * log2(p.speed / p.atempo), 1e-9));
        // Past 5 semitones, the rest is a stretch within the limit, and
        // the kicks stay in range.
        expect(p.atempo, inInclusiveRange(1, maxAtempo + 1e-9), reason: why);
        if (p.stretches) expect(p.semitones, closeTo(5, 1e-9), reason: why);
        expect(
          p.kickBpm(bpm),
          inInclusiveRange(o.minBpm - 1e-6, o.maxBpm + 1e-6),
          reason: why,
        );
        // It is a sped-up edit: a song slower than the target is never
        // slowed down, and it plays one kick per beat unless that can't
        // reach the range.
        if (bpm <= o.targetBpm) expect(p.speed, greaterThanOrEqualTo(1));
        final cap = math.pow(2, maxPitchUp / 12);
        if (bpm * cap * maxAtempo >= o.minBpm) {
          expect(p.kicksPerBeat, 1, reason: why);
        }
      }
      // Within the cap the speed still goes straight to the target.
      final p = tempoPlanFor(165, o);
      expect(p.kickBpm(165), closeTo(200, 1e-9));
    });

    test('Happy hardcore stays in its range from 80 to 180 BPM', () {
      final o = style('Happy hardcore');
      for (var bpm = 80.0; bpm <= 180; bpm += 0.5) {
        final p = tempoPlanFor(bpm, o);
        final why = '$bpm: $p';
        expect(
          p.kickBpm(bpm),
          inInclusiveRange(o.minBpm - 1e-6, o.maxBpm + 1e-6),
          reason: why,
        );
        expect(p.semitones, lessThanOrEqualTo(maxPitchUp + 1e-9));
        expect(p.atempo, lessThanOrEqualTo(maxAtempo + 1e-9), reason: why);
      }
    });

    test('feel: full is one kick per beat, half-time two, keep no change', () {
      for (var bpm = 60.0; bpm <= 220; bpm += 0.5) {
        for (final pitch in [false, true]) {
          TempoPlan plan(TempoFeel f) =>
              chooseTempo(bpm, 160, feel: f, pitchWithSpeed: pitch);
          // Sped up: two per beat only when one can't reach the range.
          final full = plan(TempoFeel.full);
          final one =
              !pitch ||
              bpm * math.pow(2, maxPitchUp / 12) * maxAtempo >= 160 * 0.94;
          expect(full.kicksPerBeat, one ? 1 : anyOf(1, 2));
          expect(plan(TempoFeel.half).kicksPerBeat, 2);
          expect(full.perBar, 4 * full.kicksPerBeat);
          expect(plan(TempoFeel.half).perBar, 8);
          final keep = plan(TempoFeel.keep);
          expect(keep.perBar, anyOf(4, 8));
          expect(keep.speed, 1);
          expect(keep.semitones, 0);
        }
      }
      // A clearly broken tempo still gives a plan.
      expect(chooseTempo(double.nan, 160).speed, 1);
      expect(chooseTempo(0, 160).speed, 1);
    });
  });

  group('damage table', () {
    test('no stretch is free, any stretch costs at least 2.5 dB', () {
      expect(stretchDamageDb(1), 0);
      expect(stretchDamageDb(1.25), closeTo(6.23, 1e-9));
      expect(stretchDamageDb(0.8), closeTo(4.0, 1e-9));
      expect(stretchDamageDb(1.001), greaterThanOrEqualTo(2.5));
      expect(stretchDamageDb(0.999), greaterThanOrEqualTo(2.5));
      var last = 0.0;
      for (var r = 1.001; r < 2; r += 0.01) {
        final d = stretchDamageDb(r);
        expect(d, greaterThan(last));
        last = d;
      }
      last = 0;
      for (var r = 0.999; r > 0.5; r -= 0.01) {
        final d = stretchDamageDb(r);
        expect(d, greaterThan(last));
        last = d;
      }
      // Slowing down does less damage than speeding up by as much.
      expect(stretchDamageDb(0.9), lessThan(stretchDamageDb(1 / 0.9)));
    });
  });

  group('speed stages', () {
    test('resample for the semitones, then stretch the rest', () {
      final f = speedStages(1.391, 2);
      expect(f.filter, contains('asetrate=49501'));
      expect(f.stretch, closeTo(1.239, 1e-3));
      expect(speedStages(1.25, 0), (filter: 'anull', stretch: 1.25));
      expect(speedStages(1.25), (filter: 'anull', stretch: 1.25));
      expect(speedStages(1), (filter: 'anull', stretch: null));
      for (var n = 1; n <= 2; n++) {
        final x = math.pow(2, n / 12).toDouble();
        expect(speedStages(x, n.toDouble()).stretch, isNull);
        expect(TempoPlan(x, 1, n.toDouble()).stretches, isFalse);
      }
      // "Sped up" mode: the same pure resample as before.
      expect(speedStages(1.5, 12 * log2(1.5)), (
        filter: 'aresample=44100,asetrate=66150,aresample=44100',
        stretch: null,
      ));
      expect(TempoPlan(1.5, 1, 12 * log2(1.5)).stretches, isFalse);
    });

    test('a pure resample never gets a stray stretch (slow speeds too)', () {
      for (var s = 0.5; s <= 2.0; s += 0.00037) {
        final st = 12 * log2(s);
        expect(speedStages(s, st).stretch, isNull, reason: '$s');
        expect(TempoPlan(s, 1, st).stretches, isFalse);
      }
    });
  });

  group('kick tempo range', () {
    test('styles set their range; a hand-set tempo gets +-6 %', () {
      final t = style('Terror');
      expect((t.minBpm, t.maxBpm), (140, 205));
      final old = style('Oldschool hardcore');
      expect((old.minBpm, old.maxBpm), (165, 200));
      expect(style('Uptempo').maxBpm, 210);
      t.setKickTempo(170);
      expect(t.targetBpm, 170);
      expect(t.minBpm, closeTo(159.8, 1e-9));
      expect(t.maxBpm, closeTo(180.2, 1e-9));
    });

    test('the range survives JSON; old or broken settings get +-6 %', () {
      final t = ZaagOptions.fromJson(style('Terror').toJson());
      expect((t.minBpm, t.maxBpm), (140, 205));
      expect(t.feel, TempoFeel.faster);
      final old = ZaagOptions.fromJson({'targetBpm': 160});
      expect(old.minBpm, closeTo(150.4, 1e-9));
      expect(old.maxBpm, closeTo(169.6, 1e-9));
      final bad = ZaagOptions.fromJson({
        'targetBpm': 160,
        'minBpm': 170,
        'maxBpm': 200,
      });
      expect(bad.minBpm, closeTo(150.4, 1e-9));
      // A range that doesn't hold the target is ignored by the planner too.
      final p = chooseTempo(128, 160, minBpm: 170, maxBpm: 200);
      expect(p.kickBpm(128), inInclusiveRange(150.4, 169.6));
    });

    test('the editor sees a range change as a tempo change', () {
      final tmp = Directory.systemTemp.createTempSync('zaag_speed');
      final z = ZaagService.instance
        ..settingsPath = '${tmp.path}/zaag.json'
        ..libraryDir = '${tmp.path}/library'
        ..builtInDir = '${tmp.path}/builtin';
      z.options = slowTerror();
      z.edits = null;
      final beats = [for (var i = 0; i < 4 * 64 + 1; i++) i * 0.375];
      final a = Analysis(
        bpm: 160,
        beats: beats,
        downbeat: 0,
        key: const SongKey(9, true, 0.8),
        barDb: [for (var b = 0; b < 64; b++) b % 32 < 16 ? -30.0 : -12.0],
        duration: beats.last,
      );
      z.result = ZaagResult(
        output: '${tmp.path}\\out.mp3',
        songBpm: 128,
        kickBpm: 160,
        speed: 1.25,
        atempo: 1.25,
        kicksPerBeat: 1,
        key: 'Am',
        kickName: 'Kick 01',
        kickSemitones: 0,
        sections: 2,
        drops: 2,
        seconds: 1,
        stats: const RenderStats(0, 0, 0, 0, 0),
        input: '${tmp.path}\\song.mp3',
        analysis: a.toJson(),
        options: z.options.toJson(),
        envelope: List.filled(100, -20.0),
      );
      final c = ZaagEditorController(z);
      try {
        expect(c.tempoStale, isFalse);
        z.options.maxBpm = 180;
        z.notifyListeners();
        expect(c.tempoStale, isTrue);
        // The preview keeps the range the edit was made with.
        expect(c.previewOptions().maxBpm, 200);
      } finally {
        c.dispose();
        z.result = null;
        tmp.deleteSync(recursive: true);
      }
    });
  });
}
