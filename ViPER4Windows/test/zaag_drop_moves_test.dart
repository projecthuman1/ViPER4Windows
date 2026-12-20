// The drop moves and the step-up of v3.6 (see applyDropMoves): off, the
// plan as it has been; on, each style takes the moves that fit its form,
// and none of them adds a full silence or slides a pitch.

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

/// Intro, three 16-bar drops with breaks between, an outro.

Analysis _song() => steadySong(150, [
  ...List.filled(8, -26.0),
  ...List.filled(16, -10.0),
  ...List.filled(8, -20.0),
  ...List.filled(16, -10.0),
  ...List.filled(8, -20.0),
  ...List.filled(16, -9.0),
  ...List.filled(8, -26.0),
]);

const _styles = [
  'Uptempo',
  'Rawstyle',
  'Hardtekk',
  'Long zaag',
  'Zaagahton',
  'Hardstyle',
  'Euphoric hardstyle',
  'Terror',
  'Frenchcore',
];

ZaagOptions _o(String style, {DropMoves moves = DropMoves.on}) =>
    preset(style)..dropMoves = moves;

void main() {
  setUpAll(() {
    final d = zaagTempDir('zaag_drop_moves_');
    ZaagService.instance
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
  });

  test('off: the plan as it has been', () {
    final a = _song();
    for (final style in _styles) {
      final was = planFor(a, preset(style));
      final off = planFor(a, _o(style, moves: DropMoves.off));
      expect(fnv64(planKey(off)), fnv64(planKey(was)), reason: style);
    }
  });

  test('on: the moves each style takes, never a new silence', () {
    final a = _song();
    for (final style in _styles) {
      final o = _o(style);
      final off = planFor(a, _o(style, moves: DropMoves.off));
      final on = planFor(a, o);
      final s = scaled(a, o);
      final beat = s.beatSec;
      final why = style;
      // The same plan every time.
      expect(fnv64(planKey(planFor(a, o))), fnv64(planKey(on)), reason: why);
      // No new full silence.
      expect(
        on.pauses.where((p) => p.cutMusic).length,
        lessThanOrEqualTo(off.pauses.where((p) => p.cutMusic).length),
        reason: why,
      );
      // In key, as every plan.
      expectInKey(on, s, why);
      final long = const ['Long zaag', 'Zaagahton'].contains(style);
      final tonal = const [
        'Hardstyle',
        'Euphoric hardstyle',
        'Terror',
        'Frenchcore',
      ].contains(style);
      final clear = long ? 8 : (tonal ? 1 : 4);
      for (var si = 1; si < on.kickSections.length; si++) {
        final d = on.kickSections[si].start;
        // A1: the low end cleared before the drop: the song's bass cut,
        // and no kicks but the long styles' two early ones.
        final from = d - clear * beat + 0.01;
        expect(
          on.filters.any(
            (f) => !f.lowPass && f.start <= from && f.end >= d - 0.01,
          ),
          isTrue,
          reason: '$why: no bass cut before $d',
        );
        final inside = on.hits.where((h) => h.t >= from && h.t < d - 0.01);
        expect(inside.length, lessThanOrEqualTo(long ? 2 : 0), reason: why);
        for (final h in inside) {
          expect(h.t, greaterThan(d - 2.1 * beat), reason: why);
        }
      }
      for (final sec in on.kickSections) {
        // A8: no kick rings on past its part (but the song's last, an
        // ending of its own).
        for (final h in on.hits.where(
          (h) => h.t >= sec.start - 1e-3 && h.t < sec.end - 1e-3,
        )) {
          if (h.hold != null || identical(h, on.hits.last)) continue;
          expect(
            h.t + h.maxLen,
            lessThanOrEqualTo(sec.end + 0.06),
            reason: why,
          );
        }
        // A5: the last 4 bars busier (long kicks and zaag tails).
        if (!tonal && style != 'Long zaag') {
          int count(ZaagPlan p, double t0, double t1) =>
              p.hits.where((h) => h.t >= t0 && h.t < t1).length;
          final t0 = sec.end - 16 * beat;
          expect(
            count(on, t0, sec.end),
            greaterThan(count(off, t0, sec.end)),
            reason: '$why: last 4 bars of ${sec.start}',
          );
        }
      }
    }
  });

  test('the step-up: in-key steps between drops, home on each drop', () {
    final a = _song();
    for (final style in const ['Uptempo', 'Long zaag', 'Hardstyle']) {
      final plain = planFor(a, preset(style));
      final p = planFor(a, preset(style)..stepUp = StepUp.beforeDrops);
      final s = scaled(a, preset(style));
      final why = style;
      expectInKey(p, s, why);
      final drops = p.dropTimes;
      expect(drops.length, 3, reason: why);
      final beat = s.beatSec;
      // Every drop lands home: its first kick unshifted.
      for (final d in drops) {
        final first = p.hits.firstWhere((h) => (h.t - d).abs() < 0.02);
        expect(first.shift, 0, reason: '$why: drop at $d');
      }
      // Before the first drop: +3 (6 bars, or what room there is), then
      // +5 for the bar before the drop.
      final into1 = p.hits.where(
        (h) => h.t >= drops[0] - 4 * beat - 0.01 && h.t < drops[0] - 0.01,
      );
      expect(into1, isNotEmpty, reason: why);
      expect(into1.every((h) => h.shift == 5), isTrue, reason: why);
      // Before the middle drop: from below.
      final into2 = p.hits.where(
        (h) => h.t >= drops[1] - 8 * beat - 0.01 && h.t < drops[1] - 0.01,
      );
      expect(into2.map((h) => h.shift).toSet(), {-4, -2}, reason: why);
      // Before the last: +8, +10, then home, under the drop's level.
      final into3 = p.hits.where(
        (h) => h.t > drops[1] + 0.5 && h.t < drops[2] - 0.01 && h.shift != 0,
      );
      expect(into3.map((h) => h.shift).toSet(), {8, 10}, reason: why);
      final dropGain = p.hits.firstWhere((h) => (h.t - drops[2]).abs() < 0.02);
      for (final h in into3) {
        expect(h.gain, closeTo(dropGain.gain * 0.5, dropGain.gain * 0.3));
      }
      // Inside the last drop: an octave up, the fill and +5/+3 - and only
      // there.
      final inLast = p.hits.where((h) => h.t >= drops[2] - 0.01);
      expect(
        inLast.map((h) => h.shift).toSet(),
        containsAll([12, 15, 8, 5, 3]),
      );
      final inFirst = p.hits.where(
        (h) => h.t >= drops[0] - 0.01 && h.t < p.kickSections[0].end,
      );
      expect(inFirst.every((h) => h.shift == 0), isTrue, reason: why);
      // The sound steps up too.
      expect(inLast.every((h) => h.stepUp == 2), isTrue, reason: why);
      // Nothing changes before the drops it covers with "before the last".
      final onlyLast = planFor(a, preset(style)..stepUp = StepUp.beforeLast);
      for (final h in onlyLast.hits.where((h) => h.t < drops[1] + 1)) {
        expect(h.shift, 0, reason: why);
      }
      expect(plain.hits.every((h) => h.shift == 0), isTrue, reason: why);
    }
    // In a major key +3 is +4, +8 is +9, +10 is +11 (the key's notes).
    expect([3, 5, 8, 10, -4, -2, 12, 15].map((s) => keyStep(s, false)), [
      4,
      5,
      9,
      11,
      -3,
      -1,
      12,
      16,
    ]);
  });

  test('the settings: off by default and in old saves', () {
    expect(ZaagOptions().dropMoves, DropMoves.off);
    expect(ZaagOptions().stepUp, StepUp.off);
    final j = ZaagOptions().toJson();
    expect(j.containsKey('dropMoves') || j.containsKey('stepUp'), isFalse);
    final o = ZaagOptions()
      ..dropMoves = DropMoves.on
      ..stepUp = StepUp.beforeLast;
    final back = ZaagOptions.fromJson(o.toJson());
    expect(back.dropMoves, DropMoves.on);
    expect(back.stepUp, StepUp.beforeLast);
  });
}

Analysis scaled(Analysis a, ZaagOptions o) {
  final tp = tempoPlanFor(a.bpm, o);
  return a.scaled(
    tp.speed,
    semitones: tp.semitones.round(),
    pitchRatio: o.pitchWithSpeed ? tp.speed : null,
  );
}
