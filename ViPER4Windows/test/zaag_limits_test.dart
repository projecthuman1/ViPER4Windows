// The number settings past their normal ends (zaag_limits.dart): they are
// saved and read back, and the planner and the mix behave there.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_kick_edits.dart';
import 'package:viper4windows/services/zaag/zaag_limits.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

const sr = 22050;

ZaagOptions saved(ZaagOptions o) =>
    ZaagOptions.fromJson(jsonDecode(jsonEncode(o.toJson())) as Map);

/// Four quiet bars, eight loud ones, and the same again.
final bars = [for (var b = 0; b < 24; b++) b % 12 < 4 ? -24.0 : -10.0];

/// A song for [a]: two notes and a tick on every beat, at the bars' levels.
Float32List music(Analysis a) {
  final x = Float32List(2 * (a.duration * sr).ceil());
  final bar = 4 * a.beatSec;
  for (var i = 0; i < x.length ~/ 2; i++) {
    final t = i / sr, d = t % a.beatSec;
    final b = math.min(a.barDb.length - 1, t ~/ bar);
    final g = math.pow(10, a.barDb[b] / 20);
    x[2 * i] = x[2 * i + 1] =
        g *
        (0.5 * math.sin(2 * math.pi * 82.4 * t) +
            0.5 * math.sin(2 * math.pi * 659 * t) +
            0.5 * math.exp(-d * 60) * math.sin(2 * math.pi * 2500 * t));
  }
  return x;
}

Float32List kick(double beat) {
  final n = (math.min(0.5, 1.2 * beat) * sr).round();
  final k = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final t = i / sr, out = math.min(1.0, (n - i) / 200);
    final low = 0.7 * math.sin(2 * math.pi * 49 * t);
    final hit = 0.3 * math.exp(-t * 40) * math.sin(2 * math.pi * 1700 * t);
    k[2 * i] = k[2 * i + 1] = (low + hit) * out;
  }
  return k;
}

/// The level of [x] over [parts], dB.
double level(Float32List x, List<Section> parts) {
  var sum = 0.0, n = 0;
  for (final s in parts) {
    for (
      var i = 2 * (s.start * sr).round();
      i < math.min(x.length, 2 * (s.end * sr).round());
      i++
    ) {
      sum += x[i] * x[i];
      n++;
    }
  }
  return 10 * math.log(sum / math.max(1, n) + 1e-12) / math.ln10;
}

void main() {
  test('a range holds its ends', () {
    const r = ZaagRange(-1, 2, wideMin: -5, wideMax: 9);
    expect(r.clamp(-3), -1);
    expect(r.clamp(-3, wide: true), -3);
    expect(r.clamp(-7, wide: true), -5);
    expect(r.clamp(12), 2);
    expect(r.clamp(12, wide: true), 9);
    expect(r.clamp(double.nan).isFinite, isTrue);
    const plain = ZaagRange(0, 1);
    expect(plain.clamp(2, wide: true), 1);
    for (final x in const [
      kKickBpmRange,
      kKickDbRange,
      kVocalDbRange,
      kPercDbRange,
      kDuckRange,
    ]) {
      expect(x.wideMin, lessThanOrEqualTo(x.min));
      expect(x.wideMax, greaterThanOrEqualTo(x.max));
    }
  });

  test('wide values are saved and read back', () {
    for (final wide in const [true, false]) {
      for (final high in const [true, false]) {
        double end(ZaagRange r) =>
            wide ? (high ? r.wideMax : r.wideMin) : (high ? r.max : r.min);
        final o = ZaagOptions(
          kickDb: end(kKickDbRange),
          vocalDb: end(kVocalDbRange),
          percDb: end(kPercDbRange),
          sidechain: end(kDuckRange),
        )..setKickTempo(end(kKickBpmRange));
        final back = saved(o);
        expect(back.toJson(), o.toJson());
      }
    }
    // Past the wide ends: at them.
    final o = saved(
      ZaagOptions(kickDb: 90, vocalDb: -90, percDb: 90, sidechain: 9)
        ..setKickTempo(900),
    );
    expect(o.kickDb, kKickDbRange.wideMax);
    expect(o.vocalDb, kVocalDbRange.wideMin);
    expect(o.percDb, kPercDbRange.wideMax);
    expect(o.sidechain, kDuckRange.wideMax);
    expect(o.targetBpm, kKickBpmRange.wideMax);
    expect(o.minBpm, closeTo(o.targetBpm * 0.94, 1e-9));
    // So is the duck of a single kick the user changed.
    final duck = kDuckRange.wideMax;
    final kick = KickSnap.of(KickHit(1, 1, 0.5, duck));
    expect(
      KickSnap.fromJson(jsonDecode(jsonEncode(kick.toJson())))!.duck,
      duck,
    );
  });

  test('no kick tempo stretches a song out of shape', () {
    for (final p in zaagPresets) {
      for (final feel in TempoFeel.values) {
        for (final target in const [60.0, 75.0, 89.0, 241.0, 270.0, 300.0]) {
          for (var song = 60.0; song <= 200; song += 7) {
            final o = ZaagOptions();
            p.apply(o);
            o
              ..feel = feel
              ..setKickTempo(target);
            final t = tempoPlanFor(song, o);
            final why = '${p.name} ${feel.name} $song -> $target';
            expect(t.speed, inInclusiveRange(0.74, 1.7), reason: why);
            // (Speed it up keeps the pitch: all of it is a stretch.)
            final most = feel == TempoFeel.faster ? kFastMax : 1.35;
            expect(t.atempo, inInclusiveRange(0.74, most), reason: why);
            expect(t.semitones.abs(), lessThanOrEqualTo(5.01), reason: why);
          }
        }
      }
    }
  });

  test('every style plans at the slowest and fastest kicks', () {
    for (final song in const [70.0, 100.0, 128.0, 174.0]) {
      final a0 = steadySong(song, bars);
      for (final p in zaagPresets) {
        for (final target in const [60.0, 300.0]) {
          for (final take in const [0, 1]) {
            final o = ZaagOptions();
            p.apply(o);
            o
              ..setKickTempo(target)
              ..highZaag = HighZaag.lots
              ..sidechain = kDuckRange.wideMax;
            final t = tempoPlanFor(song, o);
            final a = steadySong(song * t.speed, bars);
            final plan = planKicks(
              a,
              t.kickRatio,
              o,
              mix: o.switchUp ? switchUpStyles(o, take) : const [],
              take: take,
            );
            final why = '${p.name} $song -> $target take $take';
            expect(a0.beats.length, a.beats.length);
            expect(plan.hits.length, greaterThan(8), reason: why);
            for (final h in plan.hits) {
              expect(
                [h.t, h.gain, h.maxLen, h.duck].every((v) => v.isFinite),
                isTrue,
                reason: why,
              );
              expect(h.maxLen, greaterThan(0), reason: why);
              expect(h.gain, inInclusiveRange(0, 2), reason: why);
            }
          }
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('the mix holds at every end', () {
    final a = steadySong(150, bars);
    final o = ZaagOptions();
    presetNamed('Hardstyle')!.apply(o);
    o
      ..longKicks = LongKicks.off
      ..randomize = Randomize.off;
    final plan = planKicks(a, 1, o);
    final song = music(a), hit = kick(plan.kickBeat);
    final tick = Float32List(sr ~/ 10);
    for (var i = 0; i < tick.length ~/ 2; i++) {
      tick[2 * i] = tick[2 * i + 1] =
          0.4 * math.exp(-i / 300) * math.sin(i * 1.1);
    }
    (RenderStats, Float32List) render(void Function(ZaagOptions o) set) {
      final x = copyOf(o);
      set(x);
      final out = Float32List.fromList(song);
      final s = renderZaag(out, sr, plan, (_) => hit, x, percFor: (_) => tick);
      return (s, out);
    }

    final (plain, _) = render((_) {});
    final ends = <String, void Function(ZaagOptions o)>{
      for (final (name, r, set)
          in <(String, ZaagRange, void Function(ZaagOptions, double))>[
            ('kick', kKickDbRange, (o, v) => o.kickDb = v),
            ('voice', kVocalDbRange, (o, v) => o.vocalDb = v),
            ('percussion', kPercDbRange, (o, v) => o.percDb = v),
            ('duck', kDuckRange, (o, v) => o.sidechain = v),
          ]) ...{
        '$name low': (o) => set(o, r.wideMin),
        '$name high': (o) => set(o, r.wideMax),
      },
      'percussion normal': (o) => o.percDb = kPercDbRange.max,
      'percussion a little over': (o) => o.percDb = kPercDbRange.max + 0.5,
    };
    final got = <String, RenderStats>{};
    for (final e in ends.entries) {
      final (s, out) = render(e.value);
      got[e.key] = s;
      expect(out.every((v) => v.isFinite), isTrue, reason: e.key);
      expect(s.outPeak, inInclusiveRange(0.3, 0.8411), reason: e.key);
      // Heard in the drops and between them.
      expect(level(out, plan.kickSections), greaterThan(-20), reason: e.key);
      expect(
        level(out, [Section(1, plan.kickSections.first.start - 1)]),
        greaterThan(-45),
        reason: e.key,
      );
    }
    double kicks(String k) => got[k]!.kickHitVsMusicK;
    // (Just past the normal end: never less than at it.)
    expect(
      got['percussion a little over']!.percVsKickLu,
      greaterThan(got['percussion normal']!.percVsKickLu),
    );
    expect(kicks('kick low'), lessThan(plain.kickHitVsMusicK - 12));
    expect(kicks('kick high'), greaterThan(plain.kickHitVsMusicK + 9));
    expect(got['voice low']!.vocalVsKickDb, lessThan(plain.vocalVsKickDb - 3));
    expect(
      got['voice high']!.vocalVsKickDb,
      greaterThan(plain.vocalVsKickDb + 3),
    );
    expect(
      got['percussion low']!.percVsKickLu,
      lessThan(plain.percVsKickLu - 15),
    );
    expect(
      got['percussion high']!.percVsKickLu,
      greaterThan(plain.percVsKickLu + 7),
    );
  });
}
