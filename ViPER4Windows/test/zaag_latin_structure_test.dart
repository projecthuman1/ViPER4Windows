// The Latin group's structure in the planner: the short bass-cut builds
// (a 1-beat roll, a bass-cut bar, a roll and a bass-cut bar), the
// bass-cut drop end, the intro that opens early, the chop break and the
// staccato bar before the last kick; and in the render, a drop the music
// runs straight into and the bass cut's high-pass step.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';

import 'zaag_build_test.dart' show buildEdit, buildInto, hitsIn;
import 'zaag_plan_checks.dart';

/// A 110 BPM song that starts loud (so the intro is forced quiet), then
/// three loud stretches with breaks between ([breakDb]: -16 leaves the
/// builds out of the breaks at full level, -20 is a very quiet break).
Analysis latinSong({double breakDb = -16}) => steadySong(110, [
  ...List.filled(8, -14.0),
  for (var d = 0; d < 3; d++) ...[
    ...List.filled(d == 2 ? 24 : 32, -12.0),
    ...List.filled(8, d == 2 ? -30.0 : breakDb),
  ],
]);

/// The Latin style with long drops (a 24-bar last part on [latinSong]).
ZaagOptions _long() => latinChopsStyle()..dropLen = DropLength.long;

double _db(double db) => math.pow(10, db / 20).toDouble();

/// Song beat [pos] of [a] in seconds (beats from 0, as [steadySong] has).
double _at(Analysis a, double pos) => pos * a.beatSec;

/// The song beat at [t].
double _beat(Analysis a, double t) => t / a.beatSec;

/// The static high-pass filters ([FilterRamp] with one corner) of [p].
List<FilterRamp> _steps(ZaagPlan p, double hz) => [
  for (final f in p.filters)
    if (!f.lowPass && f.fromHz == hz && f.toHz == hz) f,
];

/// No pause of [p] (kicks or music) inside [from, to).
void _expectNoPause(ZaagPlan p, double from, double to, String why) {
  for (final q in p.pauses) {
    expect(
      q.end <= from + 1e-6 || q.start >= to - 1e-6,
      isTrue,
      reason: '$why: pause ${q.start}-${q.end}',
    );
  }
}

/// [p] with [kind] as the build into kick part [drop] of [a].
ZaagPlan _withBuild(Analysis a, ZaagOptions o, int drop, BuildStyle kind) {
  final base = planKicks(a, 1, o);
  final p = planKicks(a, 1, o, edits: buildEdit(base, drop, kind));
  expect(p.buildKinds[drop], kind);
  return p;
}

void main() {
  final a = latinSong();
  final kb = a.beatSec; // one kick per song beat
  final s16 = kb / 4;

  group('short builds', () {
    test('a 1-beat roll: five rising 16ths into the drop, no gap, the '
        'bass cut from beat 1.75', () {
      for (final (drop, soft) in [(0, true), (2, false)]) {
        final p = _withBuild(a, latinChopsStyle(), drop, BuildStyle.beatRoll);
        final d = p.kickSections[drop].start;
        final b = buildInto(p, drop)!;
        final hits = hitsIn(p, b);
        expect(hits.length, 5, reason: 'drop $drop');
        for (var n = 0; n < 5; n++) {
          expect(hits[n].t, closeTo(d - (5 - n) * s16, 1e-6));
          expect(hits[n].step, hits.last.step);
        }
        // From -8 dB (-11 out of the quiet intro) up to full level.
        expect(hits.first.gain, closeTo(_db(soft ? -11 : -8), 1e-6));
        expect(hits.last.gain, closeTo(1, 1e-6));
        for (var n = 1; n < 5; n++) {
          expect(hits[n].gain, greaterThan(hits[n - 1].gain));
          expect(hits[n].hp, greaterThan(hits[n - 1].hp));
        }
        // No silence: the last 16th rings into the drop's first kick.
        expect(hits.last.maxLen, closeTo(s16, 1e-6));
        expect(p.hits.any((h) => (h.t - d).abs() < 1e-6), isTrue);
        _expectNoPause(p, b.start, d, 'drop $drop');
        expect(p.throughDrops, contains(d));
        // The song's bass cut by a step from beat 1.75 of the bar before.
        final cut = _steps(
          p,
          kBassCutHz,
        ).where((f) => (f.end - d).abs() < 1e-6);
        expect(cut.length, 1, reason: 'drop $drop');
        expect(_beat(a, cut.first.start), closeTo(_beat(a, d) - 3.25, 1e-6));
        expect(b.start, closeTo(cut.first.start, 1e-6));
      }
    });

    test('a bass-cut bar: a short kick on the 1, the bass cut from beat '
        '1.25, a low swell over beat 4, no roll, no gap', () {
      final p = _withBuild(a, latinChopsStyle(), 2, BuildStyle.bassCut);
      final d = p.kickSections[2].start;
      final b = buildInto(p, 2)!;
      expect(b.start, closeTo(d - 4 * kb, 1e-6));
      final hits = hitsIn(p, b);
      expect(hits.length, 5);
      // The kick on the 1: whole, ducking, cut after 200 ms.
      expect(hits.first.t, closeTo(b.start, 1e-6));
      expect(hits.first.gain, closeTo(1, 1e-6));
      expect(hits.first.maxLen, closeTo(0.2, 1e-6));
      expect(hits.first.skip, 0);
      // Nothing until the swell: the kick's tone, dark, not ducking,
      // rising from -28 to -9 dB over the last beat.
      final swell = hits.skip(1).toList();
      for (var n = 0; n < 4; n++) {
        final h = swell[n];
        expect(h.t, closeTo(d - kb + n * s16, 1e-6));
        expect(h.gain, closeTo(_db(-28 + 19 * n / 3), 1e-6));
        expect(h.skip, greaterThan(0));
        expect(h.lp, 150);
        expect(h.duck, 0);
      }
      expect(swell.last.maxLen, closeTo(s16, 1e-6), reason: 'into the drop');
      _expectNoPause(p, b.start, d, 'bass cut');
      expect(p.throughDrops, contains(d));
      final cut = _steps(p, kBassCutHz).where((f) => (f.end - d).abs() < 1e-6);
      expect(cut.length, 1);
      expect(_beat(a, cut.first.start), closeTo(_beat(a, d) - 3.75, 1e-6));
    });

    test('a roll, then a bass-cut bar: a bar of 16ths at -6 dB rising to -3, '
        'a kick on the 1 and nothing under 300 Hz', () {
      final p = _withBuild(a, latinChopsStyle(), 2, BuildStyle.rollCut);
      final d = p.kickSections[2].start;
      final b = buildInto(p, 2)!;
      expect(b.start, closeTo(d - 8 * kb, 1e-6));
      final hits = hitsIn(p, b);
      expect(hits.length, 17);
      final roll = hits.take(16).toList();
      for (var n = 0; n < 16; n++) {
        expect(roll[n].t, closeTo(b.start + n * s16, 1e-6));
        expect(roll[n].gain, closeTo(_db(-6 + 3 * n / 15), 1e-6));
        // Only the kicks on the beat pump the song.
        expect(roll[n].duck > 0, n % 4 == 0);
      }
      final one = hits.last;
      expect(one.t, closeTo(d - 4 * kb, 1e-6));
      expect(one.gain, closeTo(1, 1e-6));
      expect(one.maxLen, closeTo(s16, 1e-6));
      _expectNoPause(p, b.start, d, 'roll and cut');
      expect(p.throughDrops, contains(d));
      final cut = _steps(p, kCutBarHz).where((f) => (f.end - d).abs() < 1e-6);
      expect(cut.length, 1);
      expect(_beat(a, cut.first.start), closeTo(_beat(a, d) - 3.75, 1e-6));
    });

    test('every short build stays musical at 1, 3:2 and 2 kicks per beat', () {
      for (final kind in [
        BuildStyle.beatRoll,
        BuildStyle.bassCut,
        BuildStyle.rollCut,
      ]) {
        for (final k in [1.0, 1.5, 2.0]) {
          final o = latinChopsStyle();
          final base = planKicks(a, k, o);
          final p = planKicks(a, k, o, edits: buildEdit(base, 1, kind));
          final b = buildInto(p, 1)!;
          final hits = hitsIn(p, b);
          final why = '${kind.name} x$k';
          expect(hits, isNotEmpty, reason: why);
          for (var i = 1; i < hits.length; i++) {
            expect(
              hits[i].t - hits[i - 1].t,
              greaterThanOrEqualTo(0.05 - 1e-9),
              reason: why,
            );
          }
          for (final h in hits) {
            expect(onKickGrid(h.t, b.end, p.kickBeat, div: 8), isTrue);
          }
          _expectNoPause(p, b.start, b.end, why);
          expect(p.throughDrops, contains(b.end), reason: why);
          expectInKey(p, a, why);
        }
      }
    });

    test('a stop the user set before the drop keeps its gap: the build '
        'ends in it', () {
      final o = latinChopsStyle();
      final base = planKicks(a, 1, o);
      final edits = buildEdit(base, 2, BuildStyle.beatRoll);
      final part = edits.parts.keys.reduce(math.min);
      final p = planKicks(
        a,
        1,
        o,
        edits: edits.updateBlocks([
          part - 1,
        ], (b) => b.copyWith(stop: PartStop.silence)),
      );
      final d = p.kickSections[2].start;
      expect(p.throughDrops, isNot(contains(d)));
      final gap = p.pauses.firstWhere((q) => (q.end - d).abs() < 1e-6);
      expect(gap.cutMusic, isTrue);
      final roll = hitsIn(p, buildInto(p, 2)!);
      expect(roll.length, 5);
      expect(roll.last.t, lessThan(gap.start));
    });
  });

  test('a drop ends with one short kick, then its bass cut for 2.5 beats', () {
    final o = latinChopsStyle();
    final p = planKicks(
      a,
      1,
      o,
      script: const TakeScript(parts: [PartScript(end: DropEnd.bassCut)]),
    );
    final end = p.kickSections[0].end;
    final last = _beat(a, end) - 4;
    final stop = p.pauses.firstWhere((q) => (q.end - end).abs() < 1e-6);
    expect(stop.cutKicks, isTrue);
    expect(stop.cutMusic, isFalse);
    expect(_beat(a, stop.start), closeTo(last + 0.25, 1e-6));
    final one = p.hits.firstWhere((h) => (h.t - _at(a, last)).abs() < 1e-6);
    // (On the Latin chops program a gated kick stops [kGateLead] before
    // the stop.)
    expect(one.maxLen, closeTo(s16 - kGateLead, 1e-6));
    expect(p.hits.where((h) => h.t > one.t && h.t < end), isEmpty);
    final cut = _steps(
      p,
      kBassCutHz,
    ).where((f) => (_beat(a, f.start) - last - 0.25).abs() < 1e-6).toList();
    expect(cut.length, 1);
    expect(_beat(a, cut.first.end), closeTo(last + 2.75, 1e-6));
    // Then the song with its own bass from the bar's 12th 16th on, on
    // past the end of the part's high-pass ramp (into the break).
    expect(p.ownBass.length, 1);
    final own = p.ownBass.single;
    expect(_beat(a, own.start), closeTo(last + 2.75, 1e-6));
    expect(own.end, greaterThan(end + 0.5 * p.kickBeat));
    expect(own.end, lessThan(p.kickSections[1].start - kb));
  });

  test('a cut drop end stops only the kicks, into a loud or a quiet break '
      '(a silence there leads nowhere)', () {
    // Part 0 ends inside the first loud stretch (the planner's own break
    // in it), part 1 at the song's break.
    const script = TakeScript(
      parts: [
        PartScript(end: DropEnd.cut),
        PartScript(end: DropEnd.cut),
      ],
    );
    for (final breakDb in [-13.0, -20.0]) {
      final s = latinSong(breakDb: breakDb);
      final p = planKicks(s, 1, latinChopsStyle(), script: script);
      for (final part in [0, 1]) {
        final end = p.kickSections[part].end;
        final stop = p.pauses.firstWhere((q) => (q.end - end).abs() < 1e-6);
        final why = 'break $breakDb dB, part $part';
        expect(stop.cutKicks, isTrue, reason: why);
        expect(stop.cutMusic, isFalse, reason: why);
      }
    }
    // Two drops back to back: never a music cut between them.
    final joined = steadySong(110, [
      ...List.filled(8, -14.0),
      ...List.filled(64, -12.0),
      ...List.filled(8, -30.0),
    ]);
    final p = planKicks(
      joined,
      1,
      latinChopsStyle(),
      script: const TakeScript(
        parts: [
          PartScript(end: DropEnd.cut),
          PartScript(end: DropEnd.cut),
        ],
      ),
    );
    for (var i = 0; i + 1 < p.kickSections.length; i++) {
      if (p.kickSections[i + 1].start - p.kickSections[i].end > p.barSec) {
        continue;
      }
      for (final q in p.pauses) {
        if ((q.end - p.kickSections[i].end).abs() < 1e-6) {
          expect(q.cutMusic, isFalse);
        }
      }
    }
    // Nor do the other styles' cut ends (the kicks still stop).
    final up = planKicks(
      latinSong(breakDb: -13),
      1,
      preset('Zaagahton')..setKickTempo(110),
      script: script,
    );
    final end = up.kickSections[0].end;
    final stop = up.pauses.where((q) => (q.end - end).abs() < 1e-6);
    expect(stop, isNotEmpty);
    expect(stop.every((q) => q.cutKicks && !q.cutMusic), isTrue);
  });

  test('a stop the user set at the drop\'s end replaces the bass-cut end', () {
    final o = latinChopsStyle();
    const script = TakeScript(parts: [PartScript(end: DropEnd.bassCut)]);
    final base = planKicks(a, 1, o, script: script);
    final end = base.kickSections[0].end;
    // The last block of the first kick part.
    final block = partsOf(base.blockOn).firstWhere((x) => x.kicks).to - 1;
    for (final stop in [PartStop.none, PartStop.kicks, PartStop.silence]) {
      final p = planKicks(
        a,
        1,
        o,
        script: script,
        edits: ZaagEdits(
          input: 'song',
          blocks: base.blockOn.length,
          parts: {block: BlockEdit(stop: stop)},
        ),
      );
      final why = stop.name;
      expect(p.ownBass, isEmpty, reason: why);
      expect(
        _steps(
          p,
          kBassCutHz,
        ).where((f) => f.start < end && f.end > end - 4 * kb),
        isEmpty,
        reason: why,
      );
      final pz = p.pauses.where((q) => (q.end - end).abs() < 1e-6).toList();
      if (stop == PartStop.none) {
        expect(pz, isEmpty, reason: why);
      } else {
        expect(pz.length, 1, reason: why);
        expect(pz.single.cutMusic, stop == PartStop.silence, reason: why);
      }
    }
  });

  group('intro', () {
    test('it opens early: muffled bars, one opening with the bass cut, then '
        'the clean song', () {
      final o = latinChopsStyle();
      final p = planKicks(
        a,
        1,
        o,
        script: const TakeScript(intro: IntroStyle.openEarly),
      );
      expect(p.introForced, isTrue);
      expect(p.introLook, IntroStyle.openEarly);
      final lp = p.filters.where((f) => f.lowPass).toList();
      expect(lp.length, 1);
      final f = lp.first;
      expect(f.start, 0);
      expect(f.end, closeTo(a.barStart(4), 1e-6));
      // About 2 kHz over the first three bars, open by the fourth's end.
      expect(f.hzAt(0), closeTo(2000, 1e-6));
      expect(f.hzAt(a.barStart(3) - 1e-3), lessThan(2600));
      expect(f.hzAt(a.barStart(4) - 1e-3), greaterThan(19000));
      // The fourth bar without its bass, back on its last 16th.
      final cut = _steps(
        p,
        kBassCutHz,
      ).where((g) => (g.start - a.barStart(3)).abs() < 1e-6).toList();
      expect(cut.length, 1);
      expect(cut.first.end, closeTo(a.barStart(4) - s16, 1e-6));
      expect(planNotes(p, a, o), contains('Intro: opens early'));
    });
  });

  test('the chop break: two staccato bars, a quiet roll bar, a kick on the 1 '
      'with nothing under 300 Hz, then the drop goes on', () {
    final o = _long();
    final base = planKicks(a, 1, o);
    final si = base.kickSections.length - 1;
    final bars = base.scriptParts[si].bars;
    final bd = latinBreakdownAt(bars)!;
    final p = planKicks(
      a,
      1,
      o,
      script: TakeScript(
        parts: [
          for (var i = 0; i < si; i++) PartScript.none,
          PartScript(breakdownAt: bd),
        ],
      ),
    );
    final b0 = _beat(a, p.kickSections[si].start);
    List<KickHit> bar(int r) => [
      for (final h in p.hits)
        if (h.t >= _at(a, b0 + 4 * r) - 1e-6 &&
            h.t < _at(a, b0 + 4 * r + 4) - 1e-6)
          h,
    ];
    for (final r in [bd, bd + 1]) {
      final hs = bar(r);
      expect(hs.length, 4, reason: 'bar $r: a kick on every beat');
      for (final h in hs) {
        expect(h.maxLen, closeTo(0.07, 1e-6));
        expect(h.gain, closeTo(1, 1e-6));
      }
    }
    final roll = bar(bd + 2);
    expect(roll.length, 16);
    expect(roll.every((h) => (h.gain - _db(-6)).abs() < 1e-6), isTrue);
    final last = bar(bd + 3);
    expect(last.length, 1);
    expect(last.first.maxLen, closeTo(s16, 1e-6));
    final cut = _steps(p, kCutBarHz).where(
      (f) => (_beat(a, f.start) - (b0 + 4 * (bd + 3) + 0.25)).abs() < 1e-6,
    );
    expect(cut.length, 1);
    expect(p.filters.where((f) => f.lowPass && f.start > 30), isEmpty);
    // The staccato bars keep the high-pass under the music like the rest
    // of the drop: the song's own bass would fill the gaps between the
    // short kicks and the chop would be lost.
    final own = p.ownBass.where((s) => s.start > p.kickSections[si].start);
    expect(own, isEmpty);
    expect(bar(bd + 4).length, greaterThanOrEqualTo(4), reason: 'drop on');
    expect(p.breakdowns.length, 1);
    expect(
      planNotes(p, a, o).any((n) => n.contains('chop break in the middle')),
      isTrue,
    );
  });

  test('the last bar before the last kick is staccato', () {
    final p = planKicks(a, 1, latinChopsStyle());
    final end = p.endTime!;
    expect(p.hits.last.t, closeTo(end, 1e-6));
    final bar = [
      for (final h in p.hits)
        if (h.t >= end - 4 * kb - 1e-6 && h.t < end - 1e-6) h,
    ];
    expect(bar.length, 4);
    for (final h in bar) {
      expect(h.maxLen, closeTo(0.8 * s16, 1e-6));
    }
    // Any other ending plays the bar as the drop does.
    final natural = planKicks(a, 1, latinChopsStyle()..ending = Ending.natural);
    final tail = natural.kickSections.last.end;
    final plain = [
      for (final h in natural.hits)
        if (h.t >= tail - 4 * kb - 1e-6 && h.t < tail) h,
    ];
    expect(plain, isNotEmpty);
    expect(plain.where((h) => h.maxLen < 0.2), isEmpty);
  });

  test('the dice never give a drop the build the next drop has from the '
      'editor (rolls aside)', () {
    final o = latinChopsStyle(randomize: Randomize.some);
    final base = planKicks(a, 1, o);
    expect(base.kickSections.length, greaterThanOrEqualTo(3));
    for (final kind in [BuildStyle.bassCut, BuildStyle.rollCut]) {
      final e = buildEdit(base, 2, kind);
      var drawn = 0;
      for (var t = 1; t <= 40; t++) {
        final p = planKicks(a, 1, o, edits: e, take: t);
        final b = {
          for (var i = 0; i < p.buildDrops.length; i++)
            p.kickSections.indexWhere(
              (s) => (s.start - p.buildDrops[i]).abs() < 1e-6,
            ): p.buildKinds[i],
        };
        expect(b[2], kind, reason: 'take $t');
        expect(b[1], isNot(kind), reason: 'take $t: $b');
        if (b[1] != null) drawn++;
      }
      expect(drawn, greaterThan(10));
    }
  });

  test('no chop break drawn for a rolling part (it plays none)', () {
    final o = _long()
      ..pattern = KickPattern.roll
      ..randomize = Randomize.lots;
    var parts = 0;
    for (var t = 1; t <= 12; t++) {
      final p = planKicks(a, 1, o, take: t);
      for (var si = 1; si < p.kickSections.length; si++) {
        if (latinBreakdownAt(p.scriptParts[si].bars) == null) continue;
        parts++;
        expect(p.script.part(si).breakdownAt, isNull, reason: 'take $t $si');
      }
    }
    expect(parts, greaterThan(0));
  });

  test('every Latin take is sound: no two kicks within 50 ms, no mid-part '
      'stops, notes fit, short builds run into their drops', () {
    for (final level in [Randomize.some, Randomize.lots]) {
      for (var t = 0; t <= 12; t++) {
        final o = _long()..randomize = level;
        final p = planKicks(a, 1, o, take: t);
        final why = '$level take $t';
        for (var i = 1; i < p.hits.length; i++) {
          expect(p.hits[i].t, greaterThanOrEqualTo(p.hits[i - 1].t));
          expect(
            p.hits[i].t - p.hits[i - 1].t,
            greaterThanOrEqualTo(0.05 - 1e-9),
            reason: '$why at ${p.hits[i].t}',
          );
        }
        expect(p.gridStops, everyElement(0), reason: why);
        for (var si = 0; si < p.kickSections.length; si++) {
          expect(stopBarsIn(p, a, p.kickSections[si]), isEmpty, reason: why);
        }
        for (var i = 0; i < p.buildKinds.length; i++) {
          if (!p.buildKinds[i].cutsBass) continue;
          expect(p.throughDrops, contains(p.buildDrops[i]), reason: why);
        }
        expect(planNotes(p, a, o).every((n) => n.length <= 80), isTrue);
        expectInKey(p, a, why);
      }
    }
  });

  test('the render: a through drop keeps the music; the cut takes the '
      'bass out and gives it back', () {
    const sr = 16000;
    const secs = 6.0;
    // 60 Hz bass and a 1 kHz line, steady.
    Float32List song() {
      final x = Float32List((secs * sr).round() * 2);
      for (var i = 0; i < x.length ~/ 2; i++) {
        final t = i / sr;
        final v =
            0.3 * math.sin(2 * math.pi * 60 * t) +
            0.1 * math.sin(2 * math.pi * 1000 * t);
        x[2 * i] = x[2 * i + 1] = v;
      }
      return x;
    }

    ZaagPlan plan({required bool through, bool own = false}) => ZaagPlan(
      [for (var t = 3.0; t < 6; t += 0.5) KickHit(t, 1, 0.4, 0.5)],
      [const Section(3, 6)],
      const [3.0],
      0.5,
      filters: const [
        FilterRamp(1.5, 3, lowPass: false, fromHz: 200, toHz: 200),
      ],
      throughDrops: through ? const [3.0] : const [],
      ownBass: own ? const [Section(4, 5)] : const [],
    );
    // Level of [f] Hz over [t0, t1) in the left channel, dB.
    double tone(Float32List x, double f, double t0, double t1) {
      var re = 0.0, im = 0.0;
      final a0 = (t0 * sr).round(), a1 = (t1 * sr).round();
      for (var i = a0; i < a1; i++) {
        re += x[2 * i] * math.cos(2 * math.pi * f * i / sr);
        im += x[2 * i] * math.sin(2 * math.pi * f * i / sr);
      }
      return 20 *
          math.log(2 * math.sqrt(re * re + im * im) / (a1 - a0)) /
          math.ln10;
    }

    final silent = Float32List(2 * 64);
    final o = latinChopsStyle()..vocalDb = 0;
    final through = song();
    renderZaag(through, sr, plan(through: true), (_) => silent, o);
    final stopped = song();
    renderZaag(stopped, sr, plan(through: false), (_) => silent, o);
    // The last 0.2 s before the drop: the music plays on into a through
    // drop, and drops out before the other.
    final through1k = tone(through, 1000, 2.75, 2.95);
    expect(through1k - tone(stopped, 1000, 2.75, 2.95), greaterThan(15));
    // Earlier the two are the same.
    expect(
      tone(through, 1000, 1.7, 2.2) - tone(stopped, 1000, 1.7, 2.2),
      closeTo(0, 0.1),
    );
    // Under the cut the bass is out, against the line playing on.
    double bassOverLine(Float32List x, double t0, double t1) =>
        tone(x, 60, t0, t1) - tone(x, 1000, t0, t1);
    expect(
      bassOverLine(through, 0.5, 1.4) - bassOverLine(through, 1.7, 2.9),
      greaterThan(18),
    );
    // Where the song keeps its own bass inside the kick part, the
    // high-pass under the kicks lets it through; elsewhere nothing moves.
    final own = song();
    renderZaag(own, sr, plan(through: true, own: true), (_) => silent, o);
    expect(
      bassOverLine(own, 4.05, 4.95) - bassOverLine(through, 4.05, 4.95),
      greaterThan(10),
    );
    for (final (t0, t1) in [(3.2, 3.9), (5.1, 5.9)]) {
      expect(
        bassOverLine(own, t0, t1) - bassOverLine(through, t0, t1),
        closeTo(0, 0.5),
        reason: '$t0-$t1',
      );
    }
  });

  test('a short roll on the Latin chops program keeps its kicks 50 ms '
      'apart at 3:2 (no 32nds)', () {
    final o = latinChopsStyle();
    final base = planKicks(a, 1.5, o);
    final p = planKicks(a, 1.5, o, edits: buildEdit(base, 1, BuildStyle.short));
    final hits = hitsIn(p, buildInto(p, 1)!);
    expect(hits.length, greaterThan(8));
    for (var i = 1; i < hits.length; i++) {
      expect(hits[i].t - hits[i - 1].t, greaterThanOrEqualTo(0.05 - 1e-9));
    }
    // Other styles keep their 32nds there.
    final other = preset('Zaagahton')..setKickTempo(110);
    final ob = planKicks(a, 1.5, other);
    final op = planKicks(
      a,
      1.5,
      other,
      edits: buildEdit(ob, 1, BuildStyle.short),
    );
    final oh = hitsIn(op, buildInto(op, 1)!);
    var closest = double.infinity;
    for (var i = 1; i < oh.length; i++) {
      closest = math.min(closest, oh[i].t - oh[i - 1].t);
    }
    expect(closest, lessThan(0.05));
  });
}
