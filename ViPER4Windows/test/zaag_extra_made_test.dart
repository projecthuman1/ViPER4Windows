// The long kicks that are made for the gallop, that a changed kick leaves the
// extras around it alone, and that no row is played by a kick whose low is gone
// in fast hits: on whole plans, and measured.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart' hide kTicksPerBeat;
import 'package:viper4windows/services/zaag/zaag_extra_moves.dart';
import 'package:viper4windows/services/zaag/zaag_kick_levels.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_move_fit.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import '../tool/kick_measure.dart';
import 'zaag_golden_test.dart' show goldenSongs;

ZaagPlan _plan(
  String style,
  String song,
  int take, {
  ExtraGallops extra = ExtraGallops.often,
  LongKicks? long,
  ZaagEdits? edits,
}) {
  final a = goldenSongs[song]!, o = ZaagOptions();
  presetNamed(style)!.apply(o);
  o.extraGallops = extra;
  if (long != null) o.longKicks = long;
  return planKicks(
    a,
    tempoPlanFor(a.bpm, o).kickRatio,
    o,
    take: take,
    edits: edits,
    styleLib: presetLibrary(),
  );
}

int _ms(double t) => (t * 1000).round();

void main() {
  test('styles without long kicks get some for the gallop', () {
    for (final MapEntry(key: style, value: rule) in extraRules.entries) {
      if (!rule.makesLong || presetNamed(style) == null) continue;
      var made = 0;
      for (final song in goldenSongs.keys) {
        for (var take = 0; take < 3; take++) {
          final off = _plan(style, song, take, extra: ExtraGallops.off);
          final on = _plan(style, song, take);
          final was = {for (final h in off.hits) _ms(h.t): h};
          final beat = on.kickBeat;
          for (final (i, h) in on.hits.indexed) {
            if (h.move == null || h.hold == null) continue;
            if (was[_ms(h.t)]?.hold != null) continue;
            if (was[_ms(h.t)]?.sustain ?? false) continue;
            made++;
            expect(was, contains(_ms(h.t)), reason: 'no new attack');
            expect(h.move!.lifted(0, 0), kFavouriteMove);
            expect(h.maxLen, greaterThan(1.9 * beat));
            // One voice: it is over when the next one hits.
            if (i + 1 < on.hits.length) {
              expect(h.t + h.maxLen, lessThan(on.hits[i + 1].t + 0.01));
            }
          }
        }
      }
      if (style == 'Tekk bounce') continue; // (Its beat has no whole kicks.)
      expect(made, greaterThan(0), reason: style);
    }
  });

  test('no extra leaves a silence where kicks were', () {
    for (final style in extraRules.keys) {
      if (presetNamed(style) == null) continue;
      for (final song in goldenSongs.keys) {
        for (var take = 0; take < 3; take++) {
          final off = _plan(style, song, take, extra: ExtraGallops.off).hits;
          final p = _plan(style, song, take), on = p.hits;
          for (var i = 0; i + 1 < on.length; i++) {
            final end = on[i].t + on[i].maxLen, next = on[i + 1].t;
            var gone = 0.0;
            for (var t = end; t < next; t += 0.01) {
              if (off.any((h) => h.t <= t && t < h.t + h.maxLen)) gone += 0.01;
            }
            expect(
              gone,
              lessThan(0.1 * p.kickBeat + 0.05),
              reason: '$style $song $take at $end',
            );
          }
        }
      }
    }
  });

  test('the end of an edit has every hit it had', () {
    for (final style in extraRules.keys) {
      if (presetNamed(style) == null) continue;
      for (final song in goldenSongs.keys) {
        for (final ending in [null, Ending.fade]) {
          for (var take = 0; take < 6; take++) {
            List<int> last(ExtraGallops extra) {
              final a = goldenSongs[song]!, o = ZaagOptions();
              presetNamed(style)!.apply(o);
              o.extraGallops = extra;
              if (ending != null) o.ending = ending;
              final p = planKicks(
                a,
                tempoPlanFor(a.bpm, o).kickRatio,
                o,
                take: take,
                styleLib: presetLibrary(),
              );
              final end = p.kickSections.last.end;
              final from = ending == Ending.fade
                  ? a.duration -
                        math.min(p.barSec * p.fadeBars, a.duration * 0.3)
                  : end - 4 * p.kickBeat;
              return [
                for (final h in p.hits)
                  if (h.t > from + 0.02) ...[_ms(h.t), if (h.move != null) -1],
              ];
            }

            expect(
              last(ExtraGallops.often),
              last(ExtraGallops.off),
              reason: '$style $song $take $ending',
            );
          }
        }
      }
    }
  });

  test('who wants no long kicks gets none', () {
    for (final style in ['Terror', 'Hardstyle', 'Hardtekk']) {
      for (var take = 0; take < 4; take++) {
        final p = _plan(style, 'G', take, long: LongKicks.off);
        expect(p.hits.where((h) => h.move != null && h.hold != null), isEmpty);
      }
    }
  });

  test('a changed kick leaves the row and the long kicks as they are', () {
    final a = goldenSongs['G']!;
    var rows = 0, longs = 0;
    for (final style in ['Terror', 'Uptempo', 'Hardstyle']) {
      for (var take = 0; take < 6; take++) {
        final off = _plan(style, 'G', take, extra: ExtraGallops.off);
        final on = _plan(style, 'G', take);
        final was = {for (final h in off.hits) _ms(h.t)};
        final row = on.hits.where((h) => !was.contains(_ms(h.t))).firstOrNull;
        final long = on.hits
            .where((h) => h.move != null && h.hold != null)
            .firstOrNull;
        for (final (h, isRow) in [
          if (row != null) (row, true),
          if (long != null) (long, false),
        ]) {
          for (final deleted in [true, false]) {
            final pos = kickPosOf(a, h.t);
            final e = ZaagEdits.fromJson({
              'v': 1,
              'input': 'x',
              'blocks': a.bars ~/ 4,
              'parts': <String, dynamic>{},
              'arrangement': null,
              'hits': {
                'k': [
                  KickEdit(
                    pos,
                    deleted: deleted,
                    snap: deleted ? null : KickSnap.of(h),
                  ).toJson(),
                ],
                'own': <int>[],
              },
            });
            final p = _plan(style, 'G', take, edits: e);
            expect(
              [
                for (final x in p.hits)
                  if (_ms(x.t) != _ms(h.t)) _ms(x.t),
              ],
              [
                for (final x in on.hits)
                  if (_ms(x.t) != _ms(h.t)) _ms(x.t),
              ],
              reason: '$style $take row $isRow deleted $deleted',
            );
            isRow ? rows++ : longs++;
          }
        }
      }
    }
    expect(rows, greaterThan(4));
    expect(longs, greaterThan(4));
  });

  // What is laid in the place of whole kicks, against these.
  const home = 46.25, sr = 44100;
  Float32List struck(KickBase base, BeatStrike s, [HitMove? m]) => m == null
      ? strikeBase(base, s)
      : strikeDesign(KickDesign.moved(base, m), s);
  Float64List lowOf(Float64List x) => bandOf(x, 30, 110);

  test('a row keeps its low, whoever plays it', () {
    for (final MapEntry(key: style, value: rule) in extraRules.entries) {
      for (final bpm in style == 'Hardstyle' ? [150, 170] : [170, 200]) {
        final beat = 60 / bpm, n = (beat * sr).round();
        for (final b in baseKicks.where((b) => b.base.style == style)) {
          for (var tone = 0; tone < b.tones; tone++) {
            final base = b.base.withTone(tone), fit = kickFitOf(base);
            final r = rule.rows?[base.kick], t = '${tone + 1}';
            final level = kickLevelsOf(base);
            final all = rule.rows == null
                ? !fit.weakRow && !fit.thirdsOnly && level.row >= kRowLow
                : r != null && r.all.contains(t);
            final quarters = r != null && r.quarters.contains(t);
            if (!all && !quarters) continue;
            // (Also at the tempos the table was made on.)
            expect(
              all ? level.row : level.quarters,
              greaterThanOrEqualTo(kRowLow),
              reason: '$base',
            );
            final m = level.rowLow > 0
                ? HitMove(const [BeatMove.own], lowDb: level.rowLow)
                : null;
            Float64List hit(KickCut c, [HitMove? m]) => middleOf(
              struck(
                base,
                BeatStrike(
                  homeHz: home,
                  beat: beat,
                  sec: c.beats * beat,
                  cut: c,
                ),
                m,
              ),
            );
            Float64List laid(List<(double, KickCut, double)> l) {
              final out = Float64List(4 * n);
              for (final (at, cut, gain) in l) {
                final x = hit(cut, cut == KickCut.whole ? null : m);
                final len = (cut.beats * beat * sr).round();
                final air = cut == KickCut.whole
                    ? 0
                    : (math.min(0.012, 0.16 * len / sr) * sr).round();
                final from = (at * n).round();
                for (var i = 0; i < math.min(len, x.length); i++) {
                  if (from + i >= out.length) break;
                  out[from + i] =
                      gain *
                      x[i] *
                      ((len - air - i) / (0.006 * sr)).clamp(0.0, 1.0);
                }
              }
              return out;
            }

            final sixth = all && beat / 6 >= 0.05;
            final whole = laid([
              for (var k = 0; k < 4; k++) (k / 1, KickCut.whole, 1),
            ]);
            final row = laid([
              (0, KickCut.whole, 1),
              for (var k = 0; k < 4; k++) (1 + k / 4, KickCut.quarter, 0.85),
              if (sixth)
                for (var k = 0; k < 3; k++) (2 + k / 6, KickCut.sixth, 0.85)
              else
                for (var k = 0; k < 2; k++) (2 + k / 4, KickCut.quarter, 0.85),
            ]);
            double low(Float64List x) => levelOf(lowOf(x), beat, 1.5 * beat);
            expect(
              low(row) - low(whole),
              greaterThan(kRowLow - 0.6),
              reason: '$base $bpm',
            );
            expect(peakOf(Float32List.fromList(row)), lessThan(0.95));
          }
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 8)));

  test('a long kick made for the gallop is as deep and as loud as the kicks '
      'it plays for', () {
    for (final MapEntry(key: style, value: rule) in extraRules.entries) {
      if (!rule.makesLong) continue;
      final beat = 60 / (style == 'Hardstyle' ? 150 : 170);
      for (final b in baseKicks.where((b) => b.base.style == style)) {
        if (!(rule.gallops?.contains(b.base.kick) ?? true)) continue;
        for (var tone = 0; tone < b.tones; tone++) {
          final base = b.base.withTone(tone);
          if (kickFitOf(base).softGallop) continue;
          final one = struck(
            base,
            BeatStrike(homeHz: home, beat: beat, sec: beat),
          );
          final n = (beat * sr).round(), four = Float32List(8 * n);
          for (var k = 0; k < 4; k++) {
            for (var i = 0; i < math.min(one.length, 2 * n); i++) {
              four[2 * k * n + i] = one[i];
            }
          }
          final level = kickLevelsOf(base);
          final x = struck(
            base,
            BeatStrike(
              homeHz: home,
              beat: beat,
              sec: 4 * beat,
              cut: KickCut.double,
              held: true,
            ),
            kFavouriteMove.lifted(level.heldLow, level.heldLoud),
          );
          double low(Float32List s) => levelOf(lowOf(middleOf(s)), 0, 4 * beat);
          double ear(Float32List s) => levelOf(heardOf(s), 0, 4 * beat);

          expect(ear(x) - ear(four), greaterThan(-4), reason: '$base');
          final own = struck(
            base,
            BeatStrike(
              homeHz: home,
              beat: beat,
              sec: 4 * beat,
              cut: KickCut.double,
              held: true,
            ),
          );
          expect(
            low(x) - low(four),
            // (One of them is deeper by itself while it is held.)
            inInclusiveRange(-1.5, math.max(3, low(own) - low(four) + 1.5)),
            reason: '$base',
          );
          expect(
            peakOf(x),
            lessThanOrEqualTo(math.max(peakOf(one), peakOf(own)) + 1e-6),
            reason: '$base',
          );
          // (Steady: what brings it up does not pump.)
          final hz = baseNoteHz(base, home);
          expect(
            swingOf(lowSteps(x, beat, hz, beats: 2)),
            lessThan(
              math.max(1.5, swingOf(lowSteps(own, beat, hz, beats: 2)) + 0.5),
            ),
            reason: '$base',
          );
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
