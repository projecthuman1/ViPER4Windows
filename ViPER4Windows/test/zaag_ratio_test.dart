// Kick ratio 3:2: three kicks on every two song beats, so a song can keep
// its own speed. Every song bar still opens on a kick, and everything the
// planner places (fills, stops, holes, builds) stays on the kick grid.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

/// Terror at the tempo it had before the song sped up for it.
ZaagOptions slowTerror() => preset('Terror')
  ..targetBpm = 160
  ..minBpm = 150
  ..maxBpm = 200
  ..feel = TempoFeel.auto;

void main() {
  group('tempo', () {
    test('every preset stays at one or two kicks per beat, or 3:2 at the '
        'song\'s own speed when those would stretch past the limits', () {
      for (final p in zaagPresets) {
        final o = ZaagOptions();
        p.apply(o);
        expect(o.ratio, TempoRatio.classic, reason: p.name);
        for (var bpm = 60.0; bpm <= 220; bpm += 0.5) {
          final plan = tempoPlanFor(bpm, o);
          final why = '${p.name} at $bpm';
          if (plan.perBar == 6) {
            expect(plan.speed, 1, reason: why);
            expect(plan.kickBpm(bpm), inInclusiveRange(o.minBpm, o.maxBpm));
            final classic = chooseTempo(
              bpm,
              o.targetBpm,
              minBpm: o.minBpm,
              maxBpm: o.maxBpm,
              feel: TempoFeel.full,
            );
            final double = chooseTempo(
              bpm,
              o.targetBpm,
              minBpm: o.minBpm,
              maxBpm: o.maxBpm,
              feel: TempoFeel.half,
            );
            for (final c in [classic, double]) {
              expect(
                c.atempo > maxAtempo + 1e-9 || c.atempo < minAtempo - 1e-9,
                isTrue,
                reason: '$why: $c',
              );
            }
            continue;
          }
          expect(plan.perBar, anyOf(4, 8), reason: why);
          expect(plan.perBar, 4 * plan.kicksPerBeat);
        }
      }
      final claim = tempoPlanFor(128, slowTerror());
      expect(claim.kickBpm(128), 160);
      expect(claim.ratioLabel, 'x1');
      expect(claim.speed, 1.25);
    });

    test('related: Claim it on Terror still stretches (3:2 costs more)', () {
      final o = slowTerror()..ratio = TempoRatio.related;
      final p = tempoPlanFor(128, o);
      expect(p.perBar, 4);
      expect(p.speed, 1.25);
      expect(p.kickBpm(128), 160);
    });

    test('related: 3:2 when the song can keep its speed for less', () {
      final p = chooseTempo(
        100,
        150,
        minBpm: 140,
        maxBpm: 200,
        ratio: TempoRatio.related,
      );
      expect(p.perBar, 6);
      expect(p.kicksPerBeat, 1);
      expect(p.speed, 1.0);
      expect(p.semitones, 0);
      expect(p.kickBpm(100), 150);
      expect(p.ratioLabel, '3:2');
      expect(p.stretches, isFalse);
      // Classic plays it at x2 (200 BPM kicks).
      final c = chooseTempo(100, 150, minBpm: 140, maxBpm: 200);
      expect(c.perBar, 8);
      // Outside the range: classic, as before.
      final far = chooseTempo(
        100,
        200,
        minBpm: 190,
        maxBpm: 220,
        ratio: TempoRatio.related,
      );
      expect(far.perBar, isNot(6));
    });

    test('triplet: always 3:2, within the stretch limits where it can', () {
      for (final name in ['Uptempo', 'Terror', 'Hardstyle', 'Slowtempo']) {
        final o = preset(name)..ratio = TempoRatio.triplet;
        for (var bpm = 60.0; bpm <= 220; bpm += 0.5) {
          final p = tempoPlanFor(bpm, o);
          final why = '$name at $bpm: $p';
          expect(p.perBar, 6, reason: why);
          expect(p.kickRatio, 1.5, reason: why);
          expect(p.speed.isFinite && p.speed > 0, isTrue, reason: why);
          // Some stretch within the limits reaches the range: it is used.
          var possible = false;
          for (final kick in [o.minBpm, o.targetBpm, o.maxBpm]) {
            final s = kick / (bpm * 1.5);
            // (Speed it up never raises the song.)
            final most = o.feel == TempoFeel.faster ? 0 : maxSplitSemitones;
            for (var n = 0; n <= most; n++) {
              final r = s / math.pow(2, n / 12);
              if (r >= minAtempo && r <= maxAtempo) possible = true;
            }
          }
          if (o.feel == TempoFeel.faster) {
            expect(p.semitones, 0, reason: why);
            expect(p.speed, lessThanOrEqualTo(kFastMax + 1e-9), reason: why);
          }
          if (possible) {
            expect(
              p.atempo,
              inInclusiveRange(minAtempo - 1e-9, maxAtempo + 1e-9),
              reason: why,
            );
          }
        }
      }
    });

    test('keep song speed: related picks 3:2 when it lands closer', () {
      final r = chooseTempo(
        100,
        150,
        feel: TempoFeel.keep,
        ratio: TempoRatio.related,
      );
      expect(r.perBar, 6);
      expect(r.speed, 1);
      final c = chooseTempo(
        100,
        195,
        feel: TempoFeel.keep,
        ratio: TempoRatio.related,
      );
      expect(c.perBar, 8);
      final t = chooseTempo(
        100,
        195,
        feel: TempoFeel.keep,
        ratio: TempoRatio.triplet,
      );
      expect(t.perBar, 6);
    });

    test('classic plays 3:2 at the song\'s own speed rather than stretch '
        'past the limits', () {
      // Rawstyle at 104 BPM: one kick per beat needs about 1.49.
      final p = tempoPlanFor(104, preset('Rawstyle'));
      expect(p.perBar, 6);
      expect(p.speed, 1);
      expect(p.kickBpm(104), 156);
      // Within the limits it stays classic.
      expect(tempoPlanFor(128, preset('Rawstyle')).perBar, 4);
      // An explicit full speed keeps one kick per beat.
      final full = preset('Rawstyle')..feel = TempoFeel.full;
      expect(tempoPlanFor(104, full).perBar, 4);
    });

    test('sped up never plays 3:2', () {
      final o = preset('Sped up')..ratio = TempoRatio.triplet;
      for (var bpm = 60.0; bpm <= 220; bpm += 5) {
        final p = tempoPlanFor(bpm, o);
        expect(p.perBar, 4 * p.kicksPerBeat);
      }
    });
  });

  group('plan at 3:2', () {
    // A 100 BPM song in E minor moving through its chords, with a quiet
    // intro and a break.
    final bars = [
      ...List.filled(8, -30.0),
      ...List.filled(32, -12.0),
      ...List.filled(8, -26.0),
      ...List.filled(32, -12.0),
      ...List.filled(16, -24.0),
    ];
    const roots = [4, 0, 7, 2];
    final a = steadySong(
      100,
      bars,
      barRoots: [for (var b = 0; b < bars.length; b++) roots[(b ~/ 2) % 4]],
    );
    const k = 1.5;
    final kb = a.beatSec / k;

    List<(String, ZaagPlan)> plans() => [
      for (final name in ['Uptempo', 'Terror', 'Hard', 'Drops only'])
        for (final pat in KickPattern.values)
          for (var take = 0; take <= 2; take++)
            (
              '$name ${pat.name} take $take',
              // (A flavor's own rhythm has a kick on the 1 of its own bars
              // of four kicks, not on each of the song's, see
              // zaag_mix_up_test.dart.)
              planKicks(
                a,
                k,
                before44(preset(name))..pattern = pat,
                take: take,
              ),
            ),
    ];

    test('every song bar and every drop opens on a kick', () {
      for (final (why, plan) in plans()) {
        expect(plan.kickBeat, closeTo(kb, 1e-12));
        for (final s in plan.kickSections) {
          expect(
            plan.hits.any((h) => (h.t - s.start).abs() < 1e-3),
            isTrue,
            reason: '$why: drop at ${s.start}',
          );
          for (var b = 0; b < a.bars; b++) {
            final t = a.barStart(b);
            if (t < s.start - 1e-6 || t >= s.end - kb * 0.5) continue;
            if (plan.endTime != null && t >= plan.endTime! - 0.01) continue;
            if (plan.pauses.any(
              (p) => t >= p.start - 0.002 && t < p.end - 0.002,
            )) {
              continue;
            }
            expect(
              plan.hits.any((h) => (h.t - t).abs() < 1e-3),
              isTrue,
              reason: '$why: bar $b',
            );
          }
        }
      }
    });

    test('kicks, stops and holes sit on the kick grid', () {
      for (final (why, plan) in plans()) {
        for (final s in plan.kickSections) {
          for (final h in plan.hits) {
            if (h.t < s.start - 1e-6 || h.t >= s.end) continue;
            expect(
              onKickGrid(h.t, s.start, kb),
              isTrue,
              reason: '$why: hit at ${h.t}',
            );
          }
          for (final p in plan.pauses) {
            if (p.start <= s.start + 1e-6 || p.start >= s.end) continue;
            expect(
              onKickGrid(p.start, s.start, kb),
              isTrue,
              reason: '$why: stop at ${p.start}',
            );
          }
        }
        // Builds and pickups count kick beats back from the drop.
        for (final b in plan.builds) {
          for (final h in plan.hits) {
            if (h.t < b.start - 1e-6 || h.t >= b.end) continue;
            expect(
              onKickGrid(h.t, b.end, kb, div: 8),
              isTrue,
              reason: '$why: build hit at ${h.t}',
            );
          }
        }
      }
    });

    test(
      'playable: finite, no negative lengths, in key, builds don\'t rub',
      () {
        for (final (why, plan) in plans()) {
          for (final h in plan.hits) {
            expect(
              h.t.isFinite && h.gain.isFinite && h.maxLen.isFinite,
              isTrue,
              reason: why,
            );
            expect(h.maxLen, greaterThanOrEqualTo(0), reason: why);
            expect(h.gain, greaterThan(0), reason: why);
          }
          for (var i = 1; i < plan.hits.length; i++) {
            expect(plan.hits[i].t, greaterThanOrEqualTo(plan.hits[i - 1].t));
          }
          expectInKey(plan, a, why);
          expectNoRub(plan, a, why);
        }
      },
    );

    test('the kick pattern runs on across song bars', () {
      // Two song bars at 3:2 are three kick bars: every 16th of the
      // pattern shows up three times, a kick bar apart; the second song
      // bar opens on a kick even where the pattern has none (bounce).
      for (final p in KickPattern.values) {
        final got = [
          for (var bar = 0; bar < 2; bar++)
            for (final x in kickPositions(p, bar, 6)) ((bar + x) * 24).round(),
        ];
        final want = {
          24,
          for (var kbar = 0; kbar < 3; kbar++)
            for (final s in p.inBar(kbar)) kbar * 16 + s,
        }.toList()..sort();
        expect(got, want, reason: p.name);
      }
    });

    test('switch-up parts keep the 3:2 kick tempo', () {
      // 150 BPM kicks on the 100 BPM song: target over song tempo is 1.5,
      // which used to snap every switch-up part to x2 (200 BPM kicks).
      final o = preset('Switch-up')
        ..targetBpm = 150
        ..ratio = TempoRatio.triplet;
      for (var take = 0; take <= 2; take++) {
        final plan = planKicks(
          a,
          k,
          o,
          mix: switchUpStyles(o, take),
          take: take,
        );
        expect(plan.kickSections.length, greaterThanOrEqualTo(2));
        for (final s in plan.kickSections) {
          // The most common step between the kicks that duck: a kick beat,
          // or an 8th or 16th of one (rolling kicks).
          final on = [
            for (final h in plan.hits)
              if (h.duck > 0 && h.t >= s.start - 1e-6 && h.t < s.end) h.t,
          ];
          final steps = <int, int>{};
          for (var i = 1; i < on.length; i++) {
            final key = ((on[i] - on[i - 1]) * 1000).round();
            steps[key] = (steps[key] ?? 0) + 1;
          }
          final common = steps.entries
              .reduce((x, y) => y.value > x.value ? y : x)
              .key;
          expect(
            common,
            isIn([
              for (final d in [1, 2, 4]) (kb * 1000 / d).round(),
            ]),
            reason: 'take $take, part at ${s.start}',
          );
        }
      }
    });

    test('render: no clipping on a 3:2 plan', () {
      const sr = 44100;
      final short = steadySong(100, bars.sublist(0, 56));
      final frames = (short.duration * sr).round();
      final music = Float32List(frames * 2);
      final rnd = math.Random(3);
      for (var i = 0; i < frames; i++) {
        final bar = (i / sr / (4 * short.beatSec)).floor().clamp(0, 55);
        final g = math.pow(10, bars[bar] / 20) * 1.7;
        final v = g * (rnd.nextDouble() * 2 - 1);
        music[2 * i] = v.toDouble();
        music[2 * i + 1] = v.toDouble();
      }
      final kick = Float32List((0.5 * sr).round() * 2);
      for (var i = 0; i < kick.length ~/ 2; i++) {
        final t = i / sr;
        final v = math.exp(-t * 6) * math.sin(2 * math.pi * 55 * t);
        kick[2 * i] = v;
        kick[2 * i + 1] = v;
      }
      final o = ZaagOptions();
      final plan = planKicks(short, k, o);
      expect(plan.hits, isNotEmpty);
      final stats = renderZaag(music, sr, plan, (_) => kick, o);
      expect(stats.outPeak, lessThanOrEqualTo(0.8411));
      expect(stats.outRmsDb.isFinite, isTrue);
    });
  });
}
