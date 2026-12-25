// The planner plays the take's script (zaag_script.dart): how each drop
// starts, its build, gap and pickups, its stops and chops, its end, the
// double-kick switch, a half-time breakdown, kick teases, the intro look
// and the fade. Every script here is written by hand (no dice), so these
// tests need no randomizer.
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';

import 'zaag_golden_test.dart' show goldenSongs;
import 'zaag_plan_checks.dart';

/// Four 32-bar drops after an 8-bar quiet start, with 24-bar quiet breaks
/// between them, at [bpm].
Analysis fourLongDrops([double bpm = 160]) => steadySong(bpm, [
  ...List.filled(8, -30.0),
  for (var d = 0; d < 4; d++) ...[
    ...List.filled(32, -10.0),
    ...List.filled(d == 3 ? 8 : 24, -26.0),
  ],
]);

/// Hardstyle with long drops (one kick per beat at 160, no tempo change),
/// with the planner's own rhythm, which is what a script changes.
ZaagOptions hardstyle() =>
    before44(preset('Hardstyle'))..dropLen = DropLength.long;

/// [a] as [planFor] scales it for [o].
Analysis scaledFor(Analysis a, ZaagOptions o) {
  final tp = tempoPlanFor(a.bpm, o);
  return a.scaled(
    tp.speed,
    semitones: tp.semitones.round(),
    pitchRatio: o.pitchWithSpeed ? tp.speed : null,
  );
}

/// A script with [p] for kick part [si] (the planner's own elsewhere).
TakeScript partScript(int si, PartScript p) =>
    TakeScript(parts: [for (var i = 0; i < si; i++) PartScript.none, p]);

/// Every plan: notes in key, builds that don't rub, hits sorted and sane.
void sane(ZaagPlan p, Analysis a, String why) {
  expectInKey(p, a, why);
  expectNoRub(p, a, why);
  for (var i = 0; i < p.hits.length; i++) {
    final h = p.hits[i];
    expect(h.t.isFinite && h.gain.isFinite, isTrue, reason: why);
    expect(h.hp.isNaN || h.lp.isNaN, isFalse, reason: why);
    expect(h.maxLen, greaterThanOrEqualTo(0), reason: why);
    if (i > 0) expect(h.t, greaterThanOrEqualTo(p.hits[i - 1].t), reason: why);
  }
}

/// Start of song bar [bar] of kick part [si] (seconds).
double barAt(ZaagPlan p, Analysis a, int si, int bar) {
  final b0 = a.beats.indexWhere(
    (t) => (t - p.kickSections[si].start).abs() < 1e-6,
  );
  return a.beats[b0 + 4 * bar];
}

/// The hits of bar [bar] of part [si].
List<KickHit> hitsOfBar(ZaagPlan p, Analysis a, int si, int bar) {
  final from = barAt(p, a, si, bar), to = barAt(p, a, si, bar + 1);
  return [
    for (final h in p.hits)
      if (h.t >= from - 1e-6 && h.t < to - 1e-6) h,
  ];
}

/// Bar [bar] of part [si] as text: (offset in the bar, gain, rise).
String barText(ZaagPlan p, Analysis a, int si, int bar) {
  final from = barAt(p, a, si, bar), len = barAt(p, a, si, bar + 1) - from;
  return [
    for (final h in hitsOfBar(p, a, si, bar))
      '${((h.t - from) / len).toStringAsFixed(4)}:'
          '${h.gain.toStringAsFixed(3)}:${h.rise}',
  ].join(' ');
}

/// The bar's kick offsets (fractions of the bar).
List<double> offsets(ZaagPlan p, Analysis a, int si, int bar) {
  final from = barAt(p, a, si, bar), len = barAt(p, a, si, bar + 1) - from;
  return [
    for (final h in hitsOfBar(p, a, si, bar))
      ((h.t - from) / len * 1e4).round() / 1e4,
  ];
}

void main() {
  final song = fourLongDrops();
  final o = hardstyle();
  final a = scaledFor(song, o);
  final plain = planFor(song, o);

  test('no script, an empty script and an all-default one plan the same', () {
    expect(plain.kickSections, hasLength(4));
    for (final s in plain.kickSections) {
      expect(s.end - s.start, closeTo(32 * plain.barSec, 1e-6));
    }
    final key = planKey(plain);
    expect(planKey(planFor(song, o, script: TakeScript.none)), key);
    expect(
      planKey(
        planFor(
          song,
          o,
          script: TakeScript(parts: List.filled(4, const PartScript())),
        ),
      ),
      key,
    );
    // Golden songs too, every preset's own options.
    for (final s in goldenSongs.entries) {
      for (final name in ['Uptempo', 'Terror', 'Downtempo']) {
        final po = preset(name);
        expect(
          planKey(planFor(s.value, po, script: const TakeScript())),
          planKey(planFor(s.value, po)),
          reason: '${s.key} $name',
        );
      }
    }
    sane(plain, a, 'plain');
  });

  group('how a drop starts', () {
    final sec = plain.kickSections[1];
    ZaagPlan opened(DropOpen k, [ZaagOptions? with_]) =>
        planFor(song, with_ ?? o, script: partScript(1, PartScript(open: k)));

    test('bass muted first', () {
      final p = opened(DropOpen.mutedBass);
      sane(p, a, 'mutedBass');
      final op = p.openers.single;
      expect(op.kind, DropOpen.mutedBass);
      expect(op.start, sec.start);
      expect(op.end, closeTo(sec.start + 4 * p.barSec, 1e-6));
      final inSpan = [
        for (final h in p.hits)
          if (h.t >= op.start - 1e-6 && h.t < op.end - 1e-6) h,
      ];
      expect(inSpan, isNotEmpty);
      for (final h in inSpan) {
        expect(h.hp, 180);
        expect(h.gain, lessThanOrEqualTo(0.8 + 1e-9));
      }
      // The music held at 300 Hz, a kick stop before the real drop.
      expect(
        p.filters.any(
          (f) => !f.lowPass && f.start == sec.start && f.fromHz == 300,
        ),
        isTrue,
      );
      expect(
        p.pauses.any(
          (q) => q.cutKicks && !q.cutMusic && (q.end - op.end).abs() < 1e-6,
        ),
        isTrue,
      );
      // The first drop's fake drop is not this.
      expect(p.fakeEnd, plain.fakeEnd);
    });

    test('filtered first', () {
      final p = opened(DropOpen.filtered);
      sane(p, a, 'filtered');
      final op = p.openers.single;
      expect(op.kind, DropOpen.filtered);
      expect(op.end, closeTo(sec.start + 4 * p.barSec, 1e-6));
      final f = p.filters.firstWhere((f) => f.lowPass && f.start == sec.start);
      expect((f.fromHz, f.toHz, f.end), (600, 20000, op.end));
      // The kicks play full.
      for (final h in p.hits) {
        if (h.t >= op.start && h.t < op.end) expect(h.hp, 0);
      }
    });

    test('kicks alone first', () {
      final p = opened(DropOpen.kickSolo);
      sane(p, a, 'kickSolo');
      final op = p.openers.single;
      expect(op.kind, DropOpen.kickSolo);
      // A bar at 1.5 s per bar.
      expect(op.end, closeTo(sec.start + p.barSec, 1e-6));
      final g = p.levels.firstWhere((l) => l.start == sec.start);
      expect((g.fromDb, g.toDb), (-15, -15));
      expect(g.end, closeTo(op.end - 0.01, 1e-9));
      expect(
        p.levels.any((l) => l.start == g.end && l.fromDb == -15 && l.toDb == 0),
        isTrue,
      );
    });

    test('half-time first', () {
      final p = opened(DropOpen.halfTime);
      sane(p, a, 'halfTime');
      final op = p.openers.single;
      expect(op.kind, DropOpen.halfTime);
      expect(op.end, closeTo(sec.start + 4 * p.barSec, 1e-6));
      for (var bar = 0; bar < 4; bar++) {
        expect(hitsOfBar(p, a, 1, bar), hasLength(2), reason: 'bar $bar');
      }
      expect(hitsOfBar(p, a, 1, 4).length, greaterThanOrEqualTo(4));
      // The rolling pattern has no half-time start.
      final terror = preset('Terror');
      final t = planFor(
        song,
        terror,
        script: partScript(1, const PartScript(open: DropOpen.halfTime)),
      );
      expect(t.openers.where((x) => x.kind == DropOpen.halfTime), isEmpty);
      expect(planKey(t), planKey(planFor(song, terror)));
    });

    test('straight in on a first drop that would get the fake drop', () {
      // Uptempo (zaag kicks) on the golden G song: its first drop starts
      // with the bass muted; "full" plays it straight in.
      final up = before44(preset('Uptempo'));
      final g = goldenSongs['G']!;
      expect(planFor(g, up).openers.single.kind, DropOpen.mutedBass);
      final p = planFor(
        g,
        up,
        script: partScript(0, const PartScript(open: DropOpen.full)),
      );
      expect(p.openers, isEmpty);
      expect(p.fakeEnd, isNull);
      sane(p, scaledFor(g, up), 'full');
    });
  });

  group('stops and chops', () {
    final sec = plain.kickSections[1];
    final end7 = barAt(plain, a, 1, 8);
    final beat = a.beatSec;
    ZaagPlan stopped(StopKind k, {ZaagOptions? opts}) => planFor(
      song,
      opts ?? o,
      script: partScript(1, PartScript(stops: {7: k})),
    );
    Pause pauseEnding(ZaagPlan p, double t) => p.pauses.firstWhere(
      (q) => q.end > sec.start && q.end < sec.end && (q.end - t).abs() < 1e-4,
    );
    final noFills = copyOf(o)..fills = Fills.off;

    test('each kind at bar 8 of drop 2', () {
      final spans = {
        StopKind.beat: (end7 - beat, end7),
        StopKind.twoBeats: (end7 - 2 * beat, end7),
        StopKind.halfBar: (end7 - 2 * beat, end7),
        StopKind.bar: (end7 - 4 * beat, end7),
        StopKind.breath: (end7 - beat, end7),
        StopKind.hole: (end7 - 3 * beat, end7 - beat),
        // At one kick per beat a stutter is a hole.
        StopKind.stutter: (end7 - 3 * beat, end7 - beat),
      };
      for (final MapEntry(key: k, value: (s, e)) in spans.entries) {
        final p = stopped(k);
        sane(p, a, '$k');
        final q = pauseEnding(p, e);
        expect(q.start, closeTo(s, 1e-4), reason: '$k');
        expect(q.cutKicks, isTrue);
        expect(q.cutMusic, k == StopKind.breath, reason: '$k');
        if (k == StopKind.breath) {
          expect(q.end - q.start, lessThanOrEqualTo(0.6 + p.kickBeat + 1e-9));
        }
        expect(stopBarsIn(p, a, sec), [7], reason: '$k');
        // Holes keep the bar's fill; the others play the bar without one.
        final fillsOff = planFor(
          song,
          noFills,
          script: partScript(1, PartScript(stops: {7: k})),
        );
        final sameAsNoFill = barText(p, a, 1, 7) == barText(fillsOff, a, 1, 7);
        expect(sameAsNoFill, !k.blocksFill ? isFalse : isTrue, reason: '$k');
      }
    });

    test('a stutter at two kicks per beat', () {
      // Uptempo on the golden G song (128 BPM): 8 kicks per bar, 16-bar
      // drops.
      final g = goldenSongs['G']!;
      final up = beforeFast(before44(preset('Uptempo')));

      final ga = scaledFor(g, up);
      final p0 = planFor(g, up);
      expect(p0.kickBeat, closeTo(ga.beatSec / 2, 1e-9));
      final p = planFor(
        g,
        up,
        script: partScript(1, const PartScript(stops: {7: StopKind.stutter})),
      );
      sane(p, ga, 'stutter');
      final e7 = barAt(p, ga, 1, 8), b = ga.beatSec;
      final inBar = [
        for (final q in p.pauses)
          if (q.end > e7 - 4 * b + 1e-6 && q.end <= e7 + 1e-6) q,
      ];
      expect(inBar, hasLength(2));
      expect(inBar[0].start, closeTo(e7 - 2.5 * b, 1e-4));
      expect(inBar[0].end, closeTo(e7 - 2 * b, 1e-4));
      expect(inBar[1].start, closeTo(e7 - 0.5 * b, 1e-4));
      expect(inBar.every((q) => !q.cutMusic), isTrue);
      expect(stopBarsIn(p, ga, p.kickSections[1]), [7]);
    });

    test('on the 3:2 kick grid every stop starts on a kick beat', () {
      for (final ratio in [TempoRatio.related, TempoRatio.triplet]) {
        for (final song128 in [true, false]) {
          final s = fourLongDrops(song128 ? 128 : 160);
          final po = copyOf(o)..ratio = ratio;
          final sa = scaledFor(s, po);
          for (final k in StopKind.values) {
            final p = planFor(
              s,
              po,
              script: partScript(1, PartScript(stops: {7: k, 15: k})),
            );
            sane(p, sa, '$ratio $k');
            final part = p.kickSections[1];
            for (final q in p.pauses) {
              if (q.start <= part.start || q.end >= part.end - 1e-3) continue;
              expect(
                onKickGrid(q.start, part.start, p.kickBeat, div: 1),
                isTrue,
                reason: '$ratio $k pause at ${q.start}',
              );
            }
          }
        }
      }
    });

    test('no stops, a ringing end, a cut end', () {
      final none = planFor(
        song,
        o,
        script: partScript(1, const PartScript(stops: {})),
      );
      expect(stopBarsIn(plain, a, sec), isNotEmpty);
      expect(stopBarsIn(none, a, sec), isEmpty);
      expect(none.gridStops, plain.gridStops);
      Pause? endOf(ZaagPlan p) {
        for (final q in p.pauses) {
          if ((q.end - sec.end).abs() < 1e-6) return q;
        }
        return null;
      }

      expect(endOf(plain)!.cutMusic, isFalse);
      final ring = planFor(
        song,
        o,
        script: partScript(1, const PartScript(end: DropEnd.ring)),
      );
      expect(endOf(ring), isNull);
      final cut = planFor(
        song,
        o,
        script: partScript(1, const PartScript(end: DropEnd.cut)),
      );
      // (A cut end into a part no louder: the song plays on; a silence
      // there would lead nowhere.)
      expect(endOf(cut)!.cutMusic, isFalse);
      final stop = planFor(
        song,
        o,
        script: partScript(1, const PartScript(end: DropEnd.stop)),
      );
      expect(endOf(stop)!.cutMusic, isFalse);
      for (final p in [none, ring, cut, stop]) {
        sane(p, a, 'ends');
      }
    });
  });

  group('gap, pickups and builds', () {
    final sec = plain.kickSections[1];
    Pause? gapOf(ZaagPlan p) {
      for (final q in p.pauses) {
        if ((q.end - sec.start).abs() < 1e-6 && q.cutMusic) return q;
      }
      return null;
    }

    test('a longer gap, at most 1.6 s', () {
      final p = planFor(
        song,
        o,
        script: partScript(1, const PartScript(gap: GapLen.long)),
      );
      sane(p, a, 'long gap');
      final g0 = gapOf(plain)!, g1 = gapOf(p)!;
      expect(g1.end - g1.start, greaterThan(g0.end - g0.start + 1e-6));
      expect(g1.end - g1.start, lessThanOrEqualTo(1.6 + 1e-9));
    });

    test('a slam: no gap, two pickup kicks', () {
      final p = planFor(
        song,
        o,
        script: partScript(1, const PartScript(gap: GapLen.slam)),
      );
      sane(p, a, 'slam');
      expect(gapOf(p), isNull);
      expect(
        p.pauses.where((q) => q.end > sec.start - 2 && q.end <= sec.start),
        isEmpty,
      );
      for (final back in [0.5, 0.25]) {
        final t = sec.start - back * p.kickBeat;
        final h = p.hits.where((h) => (h.t - t).abs() < 1e-6);
        expect(h, hasLength(1), reason: 'pickup $back');
        expect(h.single.gain, closeTo(0.9, 1e-9));
      }
      // The build still plays, up to the drop.
      expect(p.builds.any((b) => (b.end - sec.start).abs() < 1e-6), isTrue);
    });

    test('the user\'s stop before the drop wins over a slam', () {
      final db = blockAt(blockStarts(a), sec.start + 1e-3);
      final edits = ZaagEdits(
        input: 'song',
        blocks: plain.blockOn.length,
        parts: {db - 1: const BlockEdit(stop: PartStop.silence)},
      );
      final p = planFor(
        song,
        o,
        edits: edits,
        script: partScript(1, const PartScript(gap: GapLen.slam)),
      );
      expect(gapOf(p), isNotNull);
    });

    test('pickups asked for, and none with chops', () {
      final p = planFor(
        song,
        o,
        script: partScript(1, const PartScript(pickup: true)),
      );
      final t = sec.start - 0.25 * p.kickBeat;
      expect(p.hits.any((h) => (h.t - t).abs() < 1e-6), isTrue);
      final terror = preset('Terror');
      final tp = planFor(song, terror);
      final t1 = tp.kickSections[1].start - 0.25 * tp.kickBeat;
      expect(tp.hits.any((h) => (h.t - t1).abs() < 1e-6), isTrue);
      final none = planFor(
        song,
        terror,
        script: partScript(1, const PartScript(pickup: false)),
      );
      expect(none.hits.any((h) => (h.t - t1).abs() < 1e-6), isFalse);
    });

    test('a script build needs Builds on; the editor\'s pick wins', () {
      final off = copyOf(o)..builds = false;
      final p = planFor(
        song,
        off,
        script: partScript(1, const PartScript(build: BuildStyle.long)),
      );
      expect(p.buildKinds[1], BuildStyle.none);
      expect(p.builds.where((b) => (b.end - sec.start).abs() < 1e-6), isEmpty);
      // With Builds on, a long roll.
      final long = planFor(
        song,
        o,
        script: partScript(1, const PartScript(build: BuildStyle.long)),
      );
      expect(long.buildKinds[1], BuildStyle.long);
      expect(long.buildBars[1], 8);
      expect(long.autoBuildKinds[1], plain.autoBuildKinds[1]);
      // The editor's short roll wins over the script's long one.
      final db = blockAt(blockStarts(a), sec.start + 1e-3);
      final edits = ZaagEdits(
        input: 'song',
        blocks: plain.blockOn.length,
        parts: {
          for (var i = db; i < db + 8; i++)
            i: const BlockEdit(build: BuildStyle.short),
        },
      );
      final ed = planFor(
        song,
        o,
        edits: edits,
        script: partScript(1, const PartScript(build: BuildStyle.long)),
      );
      expect(ed.buildKinds[1], BuildStyle.short);
      expect(ed.buildBars[1], 2);
      for (final x in [p, long, ed]) {
        sane(x, a, 'builds');
      }
    });
  });

  group('switches, breakdowns, teases, intro, fade', () {
    test('the double kicks in the second half', () {
      final p = planFor(
        song,
        o,
        script: partScript(
          1,
          const PartScript(switches: SwitchPlan.secondHalf),
        ),
      );
      sane(p, a, 'secondHalf');
      expect(p.switchPlans[1], SwitchPlan.secondHalf);
      expect(plain.switchPlans[1], SwitchPlan.auto);
      final straight = kickPositions(KickPattern.straight, 0, 4);
      final gallop = kickPositions(KickPattern.gallop, 0, 4);
      // Phrase ends (fills, the stop) and the last bar aside.
      for (var bar = 1; bar < 31; bar++) {
        if (bar % 8 == 7) continue;
        expect(
          offsets(p, a, 1, bar),
          bar < 16 ? straight : gallop,
          reason: 'bar $bar',
        );
      }
      // Today: straight, gallop, straight, gallop by phrase.
      expect(offsets(plain, a, 1, 9), gallop);
      expect(offsets(plain, a, 1, 17), straight);
      // Dembow has no other groove: nothing changes.
      final dem = preset('Zaagahton')..dropLen = DropLength.long;
      final d = planFor(
        song,
        dem,
        script: partScript(
          1,
          const PartScript(switches: SwitchPlan.secondHalf),
        ),
      );
      expect(planKey(d), planKey(planFor(song, dem)));
      expect(d.switchPlans[1], SwitchPlan.auto);
    });

    test('a half-time breakdown in the middle of a drop', () {
      final p = planFor(
        song,
        o,
        script: partScript(1, const PartScript(breakdownAt: 16)),
      );
      sane(p, a, 'breakdown');
      final s0 = barAt(p, a, 1, 16), s1 = barAt(p, a, 1, 20);
      expect(p.breakdowns, hasLength(1));
      expect(p.breakdowns.single.start, s0);
      expect(p.breakdowns.single.end, s1);
      expect(
        p.filters.any(
          (f) =>
              f.lowPass &&
              f.start == s0 &&
              f.end == s1 &&
              f.fromHz == 1200 &&
              f.toHz == 1200,
        ),
        isTrue,
      );
      for (var bar = 16; bar < 19; bar++) {
        expect(offsets(p, a, 1, bar), [0, 0.5], reason: 'bar $bar');
        for (final h in hitsOfBar(p, a, 1, bar)) {
          expect(h.gain, closeTo(0.9, 1e-9));
          expect(h.rise, 0);
        }
      }
      // Bar 20 throws a pickup into the drop.
      expect(offsets(p, a, 1, 19), [0, 0.875]);
      // The rest of the drop as without it.
      for (var bar = 20; bar < 32; bar++) {
        expect(
          barText(p, a, 1, bar),
          barText(plain, a, 1, bar),
          reason: '$bar',
        );
      }
      for (var bar = 0; bar < 16; bar++) {
        expect(
          barText(p, a, 1, bar),
          barText(plain, a, 1, bar),
          reason: '$bar',
        );
      }
    });

    test('a kick tease at the end of a break', () {
      final p = planFor(
        song,
        o,
        script: partScript(2, const PartScript(tease: true)),
      );
      sane(p, a, 'tease');
      final build = p.builds.firstWhere(
        (b) => (b.end - p.kickSections[2].start).abs() < 1e-6,
      );
      expect(p.teases, hasLength(1));
      final t = p.teases.single;
      expect(t.end, closeTo(build.start, 1e-6));
      expect(t.start, closeTo(build.start - 4 * p.barSec, 1e-6));
      final teased = [
        for (final h in p.hits)
          if (h.t >= t.start - 1e-6 && h.t < t.end - 1e-6) h,
      ];
      expect(teased, hasLength(16));
      for (final h in teased) {
        expect(h.gain, lessThanOrEqualTo(0.25 + 1e-9));
        expect(h.lp, lessThanOrEqualTo(400));
      }
      expect(
        p.hits.where((h) => h.t < t.start && h.t > p.kickSections[1].end),
        isEmpty,
      );
      // Not over a short break.
      final short = planFor(
        goldenSongs['G']!,
        o,
        script: TakeScript(
          parts: [for (var i = 0; i < 4; i++) const PartScript(tease: true)],
        ),
      );
      expect(short.teases, isEmpty);
    });

    test('a kick tease intro', () {
      // Loud from the start: a forced intro.
      final loud = steadySong(160, [
        ...List.filled(64, -10.0),
        ...List.filled(16, -26.0),
        ...List.filled(32, -10.0),
        ...List.filled(8, -26.0),
      ]);
      final la = scaledFor(loud, o);
      final p0 = planFor(loud, o);
      expect(p0.introForced, isTrue);
      expect(p0.introLook, IntroStyle.filtered);
      final p = planFor(
        loud,
        o,
        script: const TakeScript(intro: IntroStyle.kicks),
      );
      sane(p, la, 'intro kicks');
      expect(p.introLook, IntroStyle.kicks);
      final build = p.builds.first;
      final intro = [
        for (final h in p.hits)
          if (h.t < build.start - 1e-6) h,
      ];
      expect(intro.length, greaterThanOrEqualTo(8));
      for (final h in intro) {
        expect(h.lp, lessThanOrEqualTo(400));
        expect(h.gain, lessThanOrEqualTo(0.25 + 1e-9));
        expect(h.t, lessThan(build.start - p.barSec + 1e-6));
      }
      for (var i = 1; i < intro.length; i++) {
        expect(intro[i].t - intro[i - 1].t, closeTo(p.kickBeat, 1e-6));
      }
      expect(p.teases, hasLength(1));
      // Today's look stays under it.
      expect(p.filters.any((f) => f.lowPass && f.start == 0), isTrue);
      // A clean intro: quieter, not muffled.
      final clean = planFor(
        loud,
        o,
        script: const TakeScript(intro: IntroStyle.clean),
      );
      sane(clean, la, 'clean');
      expect(clean.introLook, IntroStyle.clean);
      expect(clean.filters.any((f) => f.lowPass && f.start == 0), isFalse);
      expect(clean.levels.first.fromDb, -6);
      expect(clean.levels.first.toDb, -2);
      // A song's own one-block intro leaves no room (2 bars before the
      // build): no tease, today's look.
      final own = steadySong(128, [
        ...List.filled(4, -30.0),
        ...List.filled(40, -10.0),
        ...List.filled(8, -30.0),
      ]);
      final so = preset('Slowtempo');
      final op = planFor(
        own,
        so,
        script: const TakeScript(intro: IntroStyle.kicks),
      );
      expect(op.introForced, isFalse);
      expect(op.teases, isEmpty);
      expect(op.introLook, IntroStyle.auto);
      expect(planKey(op), planKey(planFor(own, so)));
    });

    test('a longer fade', () {
      final fade = copyOf(o)..ending = Ending.fade;
      final p = planFor(song, fade, script: const TakeScript(fadeBars: 16));
      sane(p, a, 'fade');
      expect(p.fadeBars, 16);
      expect(planFor(song, fade).fadeBars, 8);
      final from = a.duration - 16 * p.barSec;
      expect(p.pauses.where((q) => q.start >= from), isEmpty);
      expect(
        planFor(song, fade).pauses.where((q) => q.start >= from),
        isNotEmpty,
      );
    });
  });
}
