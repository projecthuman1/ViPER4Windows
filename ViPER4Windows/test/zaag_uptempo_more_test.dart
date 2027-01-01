// What Uptempo got after its first eight kicks: four more, another kick every
// eight bars, two leads of its own, and short breaks in its long drops.
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_kick_howl.dart';
import 'package:viper4windows/services/zaag/zaag_kick_riser.dart';
import 'package:viper4windows/services/zaag/zaag_kick_uptempo.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_flavor_test.dart' show fresh, planOf;
import 'zaag_plan_checks.dart';

void main() {
  test('off, it is the Uptempo of before', () {
    final o = fresh(kUptempoStyle);
    expect(o.moreUptempo, isTrue);
    expect(o.shortBreaks, isTrue);
    expect(o.ownKickOf(o)!.lay, DropLay.blocks);
    o.moreUptempo = false;
    expect(o.ownKickOf(o), same(uptempoFew));
    expect(uptempoFew.flavors, [...uptempoFlavors, ...newUptempoKicks]);
    expect(uptempoFew.lay, DropLay.one);
    expect(o.styleKicks, contains(uptempoFew));
  });

  test('what was saved before it stays without it', () {
    final old = ZaagOptions().toJson()
      ..remove('moreUptempo')
      ..remove('shortBreaks');
    final saved = ZaagOptions.fromJson(old);
    expect(saved.moreUptempo || saved.shortBreaks, isFalse);
    final next = ZaagOptions.fromJson(withV36(old));
    expect(next.moreUptempo && next.shortBreaks, isTrue);
    final off = ZaagOptions().toJson()
      ..['moreUptempo'] = false
      ..['shortBreaks'] = false;
    final kept = ZaagOptions.fromJson(withV36(off));
    expect(kept.moreUptempo || kept.shortBreaks, isFalse);
  });

  test('a long drop has more than one kick', () {
    final o = fresh(kUptempoStyle);
    final a = steadySong(o.targetBpm, [
      ...List.filled(8, -30.0),
      ...List.filled(32, -11.0),
      ...List.filled(8, -28.0),
      ...List.filled(32, -11.0),
    ]);
    for (var take = 0; take < 12; take++) {
      final pick = pickFlavor(
        ownKicks[kUptempoStyle]!,
        songFacts(a, 1),
        take: take,
        laid: true,
      );
      final p = planOf(o, take: take, on: a, picks: {kUptempoStyle: pick});
      final ids = p.hits.map((h) => p.flavorOf(h)?.id).nonNulls.toSet();
      expect(ids.length, greaterThan(1), reason: 'take $take');
    }
  });

  test('its leads are big ones, and only they are its own', () {
    expect(kUptempoLeads.every((s) => s.big), isTrue);
    expect(kUptempoLeads.toSet().intersection(kBigLeads.toSet()), isEmpty);
  });

  test('the same strike gives the same samples, and none is over the top', () {
    for (final f in moreUptempoKicks) {
      for (var v = 0; v < f.variations; v++) {
        for (final beats in [0.25, 0.5, 1.0, 2.0]) {
          final s = BeatStrike(
            homeHz: 46.25,
            beat: 0.3,
            sec: beats * 0.3,
            variation: v,
          );
          final x = f.strike(s);
          expect(x, f.strike(s), reason: '${f.id} $v');
          expect(x.every((y) => y.isFinite && y.abs() <= 1), isTrue);
        }
      }
    }
  });
}
