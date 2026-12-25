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
        // (A full silence before the drop clears it itself: what leads
        // out of it into the drop stays.)
        final silence = on.pauses.where(
          (p) => p.cutMusic && p.start < d && p.end > from,
        );
        final clearTo = silence.isEmpty ? d : silence.first.start;
        final inside = on.hits.where(
          (h) => h.t >= from && h.t < clearTo - 0.01,
        );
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
        // (The tekk groove drives on as it is: no rests, nothing added. So do
        // the rhythms of a flavor.)
        if (o.pattern.fourBars || o.ownKickOf(o) != null) {
          List<int> times(ZaagPlan p) => [
            for (final h in p.hits)
              if (h.t > sec.start - 0.01 && h.t < sec.end - 0.01)
                (h.t * 1e4).round(),
          ];
          expect(times(on), times(off), reason: why);
          continue;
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
      // (With the riffs of the planner: a flavor has none.)
      final plain = planFor(a, before44(preset(style)));
      final p = planFor(
        a,
        before44(preset(style))..stepUp = StepUp.beforeDrops,
      );
      final s = scaled(a, preset(style));
      final why = style;
      expectInKey(p, s, why);
      final drops = p.dropTimes;
      expect(drops.length, 3, reason: why);
      // Every drop lands home: its first kick unshifted.
      for (final d in drops) {
        final first = p.hits.firstWhere((h) => (h.t - d).abs() < 0.02);
        expect(first.shift, 0, reason: '$why: drop at $d');
      }
      // The runs fill the bars without kicks before each drop (the build
      // rolls stay): none in the intro, from below before the middle one,
      // up 8 then 10 before the last.
      Set<int> steps(double from, double to) => {
        for (final h in p.hits)
          if (h.t >= from && h.t < to - 0.01 && h.shift != 0) h.shift,
      };
      final s1 = steps(0, drops[0]), s2 = steps(drops[0] + 1, drops[1]);
      expect(s1, isEmpty, reason: why);
      // The intro as it was: not a kick more.
      expect(
        p.hits.where((h) => h.t < drops[0] - 0.01).length,
        plain.hits.where((h) => h.t < drops[0] - 0.01).length,
        reason: why,
      );
      expect({-4, -2}.containsAll(s2), isTrue, reason: why);
      final into3 = p.hits.where(
        (h) =>
            h.t > p.kickSections[1].end &&
            h.t < drops[2] - 0.01 &&
            h.shift != 0,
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
      final onlyLast = planFor(
        a,
        before44(preset(style))..stepUp = StepUp.beforeLast,
      );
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

  test('v3.6 on, every preset: in key, no rubs, kicks apart, no dead gap', () {
    // A song whose bars change chord, so the runs meet chords that differ.
    final roots = [
      for (var b = 0; b < 80; b++) const [4, 0, 9, 7][(b ~/ 2) % 4],
    ];
    final a = steadySong(150, [
      ...List.filled(8, -26.0),
      ...List.filled(16, -10.0),
      ...List.filled(8, -20.0),
      ...List.filled(16, -10.0),
      ...List.filled(8, -20.0),
      ...List.filled(16, -9.0),
      ...List.filled(8, -26.0),
    ], barRoots: roots);
    for (final pr in zaagPresets) {
      final o = preset(pr.name)
        ..dropMoves = DropMoves.on
        ..stepUp = StepUp.beforeDrops;
      final p = planFor(a, o);
      final s = scaled(a, o);
      final why = pr.name;
      expectInKey(p, s, why);
      // Every stepped note (a shift of the step-up) clears its bar's chord.
      for (final h in p.hits.where((h) => h.shift != 0)) {
        final bar = ((h.t - s.beats.first) / s.beatSec / 4 + 1e-6).floor();
        final d = ((h.step + h.shift - barChord(s, bar)) % 12 + 12) % 12;
        expect(
          const [1, 2, 6, 11].contains(d),
          isFalse,
          reason: '$why at ${h.t.toStringAsFixed(2)}: ${h.step}+${h.shift}',
        );
      }
      // No two kicks on top of each other.
      final ts = [for (final h in p.hits) h.t]..sort();
      for (var i = 1; i < ts.length; i++) {
        expect(
          ts[i] - ts[i - 1],
          greaterThan(0.04),
          reason: '$why at ${ts[i]}',
        );
      }
      // Every full silence leads into a kick.
      for (final q in p.pauses.where((q) => q.cutMusic)) {
        expect(
          p.hits.any((h) => (h.t - q.end).abs() < 0.06),
          isTrue,
          reason: '$why: silent ${q.start}-${q.end}',
        );
      }
    }
  });

  test('the settings: off in old saves and takes, on in the app', () {
    expect(ZaagOptions().dropMoves, DropMoves.off);
    expect(ZaagOptions().stepUp, StepUp.off);
    final j = ZaagOptions().toJson();
    expect([j['dropMoves'], j['stepUp']], ['off', 'off']);
    // Settings from before v3.6 take them on; a choice saved since stays.
    final was = ZaagOptions.fromJson(withV36(const {}));
    expect(was.dropMoves, DropMoves.on);
    expect(was.stepUp, StepUp.beforeDrops);
    final kept = ZaagOptions.fromJson(
      withV36(const {'dropMoves': 'off', 'stepUp': 'off'}),
    );
    expect(kept.dropMoves, DropMoves.off);
    expect(kept.stepUp, StepUp.off);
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
