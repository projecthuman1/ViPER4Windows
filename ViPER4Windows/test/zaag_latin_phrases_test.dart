// Latin zaag in phrases of four bars: three steady ones and one that answers,
// another kick every other phrase, all on one deep note with the same small
// turn; and the two kicks that came with it.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_kick_fresh.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_plan_checks.dart';

const _pool = kFreshFrom + kFreshKicks * kFreshTones;
const _answers = {
  LatinBar.call,
  LatinBar.callBack,
  LatinBar.halfBar,
  LatinBar.barRoll,
};
const _turns = {
  LatinBar.plain,
  LatinBar.roll,
  LatinBar.eighths,
  LatinBar.ghosts,
  LatinBar.halfStops,
};

Analysis _song() {
  final bars = [
    ...List.filled(8, -30.0),
    ...List.filled(32, -10.0),
    ...List.filled(8, -28.0),
    ...List.filled(32, -10.0),
  ];
  const roots = [5, 5, 1, 0, 5, 0, 1, 0, 5, 1, 8, 0];
  return steadySong(
    110,
    bars,
    key: const SongKey(5, true, 0.8),
    barRoots: [for (var b = 0; b < bars.length; b++) roots[b % 12]],
  );
}

void main() {
  final a = _song();
  ZaagOptions style() => preset('Latin zaag', randomize: Randomize.some);

  test('on in new edits, off in saved ones, and off stays off', () {
    expect(ZaagOptions().latinPhrases, isTrue);
    final old = ZaagOptions().toJson()..remove('latinPhrases');
    expect(ZaagOptions.fromJson(old).latinPhrases, isFalse);
    expect(ZaagOptions.fromJson(withV36(old)).latinPhrases, isTrue);
    final off = ZaagOptions().toJson()..['latinPhrases'] = false;
    expect(ZaagOptions.fromJson(withV36(off)).latinPhrases, isFalse);
  });

  test('only Latin zaag has the two kicks', () {
    expect(style().freshBanks, kFreshKicks * kFreshTones);
    expect((style()..latinPhrases = false).freshBanks, 0);
    for (final p in zaagPresets) {
      if (p.name == 'Latin zaag') continue;
      expect(preset(p.name).freshBanks, 0, reason: p.name);
    }
  });

  test('another style plays the same with the switch on and off', () {
    for (final name in ['Latin Growl', 'Zaagahton', 'Long zaag', 'Hard']) {
      for (final take in [0, 3]) {
        String key(bool on) =>
            planKey(planFor(a, preset(name)..latinPhrases = on, take: take));
        expect(key(true), key(false), reason: '$name take $take');
      }
    }
  });

  test('a phrase: one small turn in three bars, then an answer', () {
    for (var seed = 0; seed < 400; seed++) {
      final plan = latinPhrasePlan(32, seed * 7919);
      expect(plan, latinPhrasePlan(32, seed * 7919));
      LatinBar? last;
      for (var at = 0; at < 32; at += 4) {
        final steady = plan.sublist(at, at + 3);
        expect(steady.every(_turns.contains), isTrue, reason: '$seed $steady');
        expect(
          steady.where((k) => k != LatinBar.plain).length,
          lessThanOrEqualTo(1),
          reason: '$seed $steady',
        );
        if (at + 4 == 32) continue;
        expect(_answers, contains(plan[at + 3]), reason: '$seed');
        expect(plan[at + 3], isNot(last), reason: '$seed at $at');
        last = plan[at + 3];
      }
      expect(plan.last, LatinBar.plain);
      expect(
        latinPhrasePlan(32, seed * 7919, endChop: true).last,
        LatinBar.staccato,
      );
    }
  });

  test('every other phrase has the other kick, one kick in each', () {
    for (var take = 0; take < 6; take++) {
      final p = planKicks(a, 1, style(), banks: _pool, take: take);
      final used = <int>{};
      for (final (si, s) in p.kickSections.indexed) {
        final bars = ((s.end - s.start) / (a.beatSec * 4)).round();
        for (var at = 0; at + 4 <= bars; at += 4) {
          final t0 = s.start + at * 4 * a.beatSec;
          final banks = {
            for (final h in p.hits)
              if (h.hold == null &&
                  h.t >= t0 - 1e-3 &&
                  h.t < t0 + 12 * a.beatSec - 1e-3)
                h.bank,
          };
          if (banks.isEmpty) continue;
          final why = 'take $take drop $si bar $at: $banks';
          expect(banks.length, 1, reason: why);
          expect(
            isFreshBank(kLongStyle, banks.single),
            at ~/ 4 % 2 == 1,
            reason: why,
          );
          used.addAll(banks);
        }
      }
      expect(used.length, greaterThanOrEqualTo(3), reason: 'take $take');
      expectInKey(p, a, 'take $take');
    }
  });

  test('the takes differ', () {
    final keys = {
      for (var t = 0; t < 6; t++)
        planKey(planKicks(a, 1, style(), banks: _pool, take: t)),
    };
    expect(keys.length, 6);
  });

  test('the two kicks: sound, deep, as loud as the own one, and their own '
      'in the kick designer', () {
    double low(List<double> x, double hz) {
      var re = 0.0, im = 0.0;
      for (var i = 0; i < x.length; i++) {
        final w = 2 * math.pi * hz * i / 48000;
        re += x[i] * math.cos(w);
        im += x[i] * math.sin(w);
      }
      return math.sqrt(re * re + im * im);
    }

    final v = styleVoice(kLongStyle);
    for (var b = kFreshFrom; b < _pool; b++) {
      for (final held in [false, true]) {
        final x = strikeFresh(
          b,
          hz: 43.65,
          beat: 60 / 110,
          sec: 1.0,
          sr: 48000,
          held: held,
        );
        final why = 'bank $b held $held';
        expect(x.every((s) => s.isFinite), isTrue, reason: why);
        expect(x.fold(0.0, (m, s) => math.max(m, s.abs())), lessThan(2));
        // (From the end of its fall on: its note, not the one beside it.)
        final tail = [
          for (var i = 2 * 12000; i < 2 * 36000; i += 2) x[i].toDouble(),
        ];
        expect(low(tail, 43.65), greaterThan(3 * low(tail, 49)), reason: why);
      }
      expect(baseOfBank(SynthBank(v, b))!.tone, b);
      expect(baseKickOf(baseOfBank(SynthBank(v, b))!), isNotNull);
    }
  });
}
