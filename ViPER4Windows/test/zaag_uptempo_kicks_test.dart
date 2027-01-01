// The two kicks Uptempo got after its first six: the riser (a beep, then a
// growl that rises) and the bites (a crunch that opens a few times in a beat).
// (What they share with every kick that has a flavor is in
// zaag_flavor_test.dart.)
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_kick_howl.dart';
import 'package:viper4windows/services/zaag/zaag_kick_riser.dart';
import 'package:viper4windows/services/zaag/zaag_kick_uptempo.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_flavor_test.dart' show fresh, planOf;
import 'zaag_plan_checks.dart';

const _beat = 0.3, _hz = 46.25;

OwnKick get _own => ownKicks[kUptempoStyle]!;

Float32List _hit(KickFlavor f, int v, {double beats = 1, bool held = false}) =>
    f.strike(
      BeatStrike(
        homeHz: _hz,
        beat: _beat,
        sec: beats * _beat,
        held: held,
        variation: v,
      ),
    );

/// How loud [x] is between two times, dB; [highs]: only over about 500 Hz.
double _level(Float32List x, double from, double to, {bool highs = false}) {
  var sum = 0.0, l1 = 0.0, l2 = 0.0;
  final a = (from * 44100).round(), b = (to * 44100).round();
  final c = 1 - math.exp(-2 * math.pi * 500 / 44100);
  for (var i = 0; i < b; i++) {
    final v = (x[2 * i] + x[2 * i + 1]) / 2;
    l1 += c * (v - l1);
    l2 += c * (v - l1 - l2);
    final y = highs ? v - l1 - l2 : v;
    if (i >= a) sum += y * y;
  }
  return 10 * math.log(sum / (b - a) + 1e-12) / math.ln10;
}

void main() {
  test('both are beside the first six, and gone where they are off', () {
    final o = ZaagOptions.fromJson(
      withV36(fresh(kUptempoStyle).toJson()..remove('newUptempo')),
    );
    expect(o.newUptempo, isTrue);
    expect(o.ownKickOf(o), same(_own));
    expect(_own.flavors, [
      ...uptempoFlavors,
      ...newUptempoKicks,
      ...moreUptempoKicks,
    ]);
    o.newUptempo = false;
    expect(o.ownKickOf(o), same(uptempoBefore));
    expect(uptempoBefore.flavors, uptempoFlavors);
    expect(o.styleKicks, contains(uptempoBefore));
    expect(o.styleKicks.map((k) => k.voice), ownKicks.keys);
    final a = steadySong(o.targetBpm, [
      ...List.filled(8, -30.0),
      ...List.filled(32, -11.0),
      ...List.filled(8, -28.0),
      ...List.filled(32, -11.0),
    ]);
    final old = {for (final f in uptempoFlavors) f.id};
    for (var take = 0; take < 12; take++) {
      final p = planOf(o, take: take, on: a);
      expect(
        old,
        containsAll(p.hits.map((h) => p.flavorOf(h)?.id).nonNulls.toSet()),
      );
    }
  });

  test('what was saved before them stays without them', () {
    final old = ZaagOptions().toJson()..remove('newUptempo');
    expect(ZaagOptions.fromJson(old).newUptempo, isFalse);
    expect(ZaagOptions.fromJson(withV36(old)).newUptempo, isTrue);
    final off = ZaagOptions().toJson()..['newUptempo'] = false;
    expect(ZaagOptions.fromJson(withV36(off)).newUptempo, isFalse);
  });

  test('each is in some takes, and so are the first six', () {
    final recent = <FlavorPick>[];
    final facts = songFacts(
      steadySong(200, [
        ...List.filled(8, -30.0),
        ...List.filled(32, -11.0),
        ...List.filled(8, -28.0),
        ...List.filled(32, -11.0),
      ]),
      1,
    );
    for (var take = 0; take < 120; take++) {
      recent.add(
        pickFlavor(
          _own,
          facts,
          take: take,
          recent: recent.length > 8
              ? recent.sublist(recent.length - 8)
              : recent.toList(),
        ),
      );
    }
    for (final f in _own.flavors) {
      final n = recent.where((p) => p.id == f.id).length;
      printOnFailure('${f.id} $n of ${recent.length}');
      expect(n, inInclusiveRange(3, 30), reason: f.id);
    }
  });

  test('a long one is even, and a beat of it as loud as the others', () {
    final usual = [
      for (final f in uptempoFlavors)
        f.gainDb + _level(_hit(f, 0), 0, 0.98 * _beat),
    ];
    for (final f in [...newUptempoKicks, ...moreUptempoKicks]) {
      for (var v = 0; v < f.variations; v++) {
        final x = _hit(f, v, beats: 10, held: true);
        final at = [
          for (var t = 1.5 * _beat; t < 9 * _beat; t += 0.2)
            _level(x, t, t + 0.2),
        ];
        expect(at.reduce(math.max) - at.reduce(math.min), lessThan(0.5));
        expect(
          f.gainDb + _level(_hit(f, v), 0, 0.98 * _beat),
          inInclusiveRange(
            usual.reduce(math.min) - 1.3,
            usual.reduce(math.max) + 1,
          ),
          reason: '${f.id} $v',
        );
      }
    }
  });

  test(
    'the beep stands on a whole multiple of the note, and then it is gone',
    () {
      for (final t in riserTones) {
        final at = uptempoLock(t.beep!.hz, _hz);
        expect(at, at.roundToDouble());
        expect(t.beep!.at(0), 1);
        expect(t.beep!.at(0.5), 0);
      }
    },
  );

  test('the crunch opens in bites', () {
    for (var v = 0; v < biterTones.length; v++) {
      final n = biterTones[v].bites!.count;
      final x = _hit(biterKick, v);
      // (From the second bite on: the first is under the hit.)
      for (var i = 1; i < n; i++) {
        final t = i * _beat / n, len = _beat / n;
        final open = _level(x, t + 0.1 * len, t + 0.35 * len, highs: true);
        final shut = _level(x, t + 0.75 * len, t + len, highs: true);
        expect(open - shut, greaterThan(1.5), reason: 'tone $v, bite $i');
      }
    }
  });
}
