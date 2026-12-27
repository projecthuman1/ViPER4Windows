// The room the styles with several kicks leave: short stops in a drop, a
// break without kicks after the long low note, a short silence before the last
// drop, and the bass that stays where the song has it.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_strike.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_flavor_test.dart' show fresh, song, planOf, hitsOf;

/// The power of the note [hz] in [x] (stereo, 44.1 kHz) from 0.3 s on, dB.
double _at(Float32List x, double hz) {
  const from = 13230;
  final n = x.length ~/ 2 - from;
  var re = 0.0, im = 0.0;
  for (var i = 0; i < n; i++) {
    final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
    final p = 2 * math.pi * hz * i / 44100;
    final v = w * (x[2 * (from + i)] + x[2 * (from + i) + 1]);
    re += v * math.cos(p);
    im += v * math.sin(p);
  }
  return 10 * math.log((re * re + im * im) / n / n + 1e-14) / math.ln10;
}

void main() {
  test('the kicks of a drop leave room now and then, never for long', () {
    for (final own in ownKicks.values) {
      final o = fresh(own.voice), a = song(o.targetBpm);
      var beats = 0.0, empty = 0.0, stops = 0;
      for (var take = 1; take <= 12; take++) {
        final f = own.flavors.length;
        final plan = planOf(
          o,
          take: take,
          on: a,
          picks: {
            own.voice: own.plans.isEmpty
                ? FlavorPick(own.flavors[take % f].id, groove: take ~/ f)
                : FlavorPick(own.plans[take % own.plans.length].id),
          },
        );
        final kb = plan.kickBeat;
        for (final s in plan.kickSections) {
          beats += (s.end - s.start) / kb;
          var until = s.start;
          for (final t in [for (final h in hitsOf(plan, s)) h.t, s.end]) {
            final gone = (t - until) / kb;
            if (gone > 0.9) {
              empty += gone;
              stops++;
              expect(gone, lessThan(4.1), reason: '${own.voice} $take: $until');
            }
            for (final h in hitsOf(plan, s).where((h) => h.t == t)) {
              until = math.max(until, h.t + h.maxLen);
            }
          }
        }
      }
      // (Kicks that are held most of the time have fewer: the song between them
      // would stand out.)
      final least = own.longHolds ? 0.01 : 0.03;
      expect(empty / beats, inInclusiveRange(least, 0.12), reason: own.voice);
      final few = own.longHolds ? 0.5 : 0.7;
      expect(stops / beats * 64, inInclusiveRange(few, 3.5), reason: own.voice);
    }
  });

  test('without stops no beat of a rhythm is left out', () {
    for (final own in ownKicks.values) {
      for (final f in own.flavors) {
        for (final g in f.grooves) {
          for (final bar in [...g.bars, ...g.smallFills, ...g.bigFills]) {
            expect(
              roomIn(playedThrough(bar, f.len), f.len),
              isEmpty,
              reason: f.id,
            );
          }
        }
      }
    }
  });

  test('a break that opens on the long low note has no kicks at first', () {
    for (final own in ownKicks.values.where((k) => k.breakDrop != null)) {
      final o = fresh(own.voice), a = song(o.targetBpm);
      var found = 0;
      for (var take = 0; take < 6; take++) {
        final plan = planOf(o, take: take, on: a);
        for (final h in plan.hits) {
          if (plan.flavorOf(h)?.id != own.breakDrop!.id) continue;
          expect(h.hold, isNull, reason: '${own.voice}: a break has one');
          found++;
          // (One that is gone sooner leaves its break to the song.)
          final sec = own.voice == kIndustrialStyle
              ? own.breakDrop!.len.rest * plan.kickBeat
              : kBreakDropSec;
          expect(h.maxLen, closeTo(sec, 0.01), reason: own.voice);
          expect(
            plan.hits.where(
              (x) => x.t > h.t + 1e-3 && x.t < h.t + kBreakDropSec - 0.02,
            ),
            isEmpty,
          );
        }
      }
      expect(found, greaterThan(0));
    }
  });

  test('a silence before a drop is a second at most', () {
    for (final own in ownKicks.values) {
      final o = fresh(own.voice);
      for (var take = 0; take < 6; take++) {
        for (final p in planOf(o, take: take).pauses.where((p) => p.cutMusic)) {
          expect(p.end - p.start, lessThan(1.01), reason: '${own.voice} $take');
        }
      }
    }
  });

  test('only the user opens such a drop without its bass', () {
    for (final own in ownKicks.values) {
      final o = fresh(own.voice);
      for (var take = 0; take < 6; take++) {
        final plan = planOf(o, take: take);
        expect(
          plan.openers.any((p) => p.kind == DropOpen.mutedBass),
          isFalse,
          reason: '${own.voice} $take',
        );
      }
    }
  });

  test('a long kick that sings keeps its bass on the note of the bar', () {
    for (final own in ownKicks.values) {
      final s = BankStriker(fresh(own.voice), kickBeat: 0.4, sr: 44100);
      for (final (i, b) in SynthBank.of(own).indexed) {
        final f = b.flavor;
        if (f == null) continue;
        Float32List held(HighTone high) => s.held(
          b,
          KickHit(
            8,
            1,
            1.2,
            0.5,
            bank: i,
            hold: KickHold(3, beatSec: 0.4, high: high, at: 24),
          ),
          55,
          45,
          (1.2 * 44100).round(),
        )!;
        final home = foldHome(55, lowest: f.lowest);
        final plain = held(HighTone.none), sings = held(HighTone.open);
        expect(sings, isNot(plain), reason: b.name);
        expect(
          _at(sings, home),
          greaterThan(_at(plain, home) - 4),
          reason: b.name,
        );
      }
    }
  });
}
