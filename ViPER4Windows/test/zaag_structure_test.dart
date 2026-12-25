// The planner's structure fixes: stops that leave slow songs their fills,
// breaks that never fall on the song's loudest blocks (the Rechnung 1:39
// "fake drop in the break"), loud breaks and builds over loud music, and
// a stop before a song lift that cuts the music too.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_golden_test.dart' show goldenSongs, goldenPlan;
import 'zaag_plan_checks.dart';

/// [a] as [planFor] scales it for [o].
Analysis scaledFor(Analysis a, ZaagOptions o) {
  final tp = tempoPlanFor(a.bpm, o);
  return a.scaled(
    tp.speed,
    semitones: tp.semitones.round(),
    pitchRatio: o.pitchWithSpeed ? tp.speed : null,
  );
}

/// The hits in song bar [bar] of [p]'s kick part [si], as (offset in
/// the bar, gain, rise).
List<String> barHits(ZaagPlan p, Analysis a, int si, int bar) {
  final s = p.kickSections[si];
  final b0 = a.beats.indexWhere((t) => (t - s.start).abs() < 1e-6);
  final from = a.beats[b0 + 4 * bar], to = a.beats[b0 + 4 * bar + 4];
  return [
    for (final h in p.hits)
      if (h.t >= from - 1e-6 && h.t < to - 1e-6)
        '${(h.t - from).toStringAsFixed(4)}:'
            '${h.gain.toStringAsFixed(3)}:${h.rise}',
  ];
}

/// Whether a kick stop ends at the end of song bar [bar] of part [si].
bool stopEndsBar(ZaagPlan p, Analysis a, int si, int bar) {
  final s = p.kickSections[si];
  final b0 = a.beats.indexWhere((t) => (t - s.start).abs() < 1e-6);
  final end = a.beats[b0 + 4 * bar + 4];
  return p.pauses.any(
    (q) => q.cutKicks && !q.cutMusic && (q.end - end).abs() < 1e-6,
  );
}

void main() {
  group('A1 stops no longer eat every fill', () {
    test('the stop grid keeps the odd phrase ends for fills', () {
      bool g(int bar, int every, int phrase, {bool chops = false}) =>
          gridStop(bar, stopEvery: every, phraseLen: phrase, chops: chops);
      // 8/8: every phrase end would be a stop.
      expect(
        [
          for (final b in [7, 15, 23, 31]) g(b, 8, 8),
        ],
        [false, true, false, true],
      );
      // Stops every 4 bars, phrases of 8.
      expect(
        [
          for (final b in [3, 7, 11, 15]) g(b, 4, 8),
        ],
        [true, false, true, true],
      );
      expect(
        [
          for (final b in [3, 7]) g(b, 4, 4),
        ],
        [false, true],
      );
      expect(
        [
          for (final b in [7, 15]) g(b, 16, 8),
        ],
        [false, true],
      );
      // Unchanged: stops every 8 with phrases of 4.
      expect(
        [
          for (final b in [3, 7, 11, 15]) g(b, 8, 4),
        ],
        [false, true, false, true],
      );
      for (final b in [3, 7, 15, 31]) {
        expect(g(b, 8, 8, chops: true), isFalse);
      }
    });

    test('a slow song keeps a fill at bar 8 and the stop at bar 16', () {
      // 105 BPM: a bar is 2.29 s, so the stops come every 8 bars, the same
      // as the fills. A quiet intro, then drops of 20 bars.
      final song = steadySong(105, [
        ...List.filled(8, -30.0),
        ...List.filled(20, -10.0),
        ...List.filled(8, -30.0),
        ...List.filled(20, -10.0),
        ...List.filled(4, -30.0),
      ]);
      final o = preset('Zaagahton');
      final p = planFor(song, o);
      final a = scaledFor(song, o);
      expect(p.barSec, greaterThanOrEqualTo(1.9));
      expect(p.kickSections, isNotEmpty);
      // Drop 1 is long enough for an inner stop at bar 16.
      expect(
        p.kickSections.first.end - p.kickSections.first.start,
        greaterThan(17 * p.barSec),
      );
      // Bar 8 (index 7): a fill, no stop. Bar 4 (index 3) plays the same
      // riff without one.
      expect(stopEndsBar(p, a, 0, 7), isFalse, reason: 'bar 8 is a stop');
      expect(barHits(p, a, 0, 7), isNot(barHits(p, a, 0, 3)));
      // Bar 16 (index 15) still stops.
      expect(stopEndsBar(p, a, 0, 15), isTrue, reason: 'bar 16 lost its stop');
      expect(p.gridStops.first, 1);
    });
  });

  group('A3 loud breaks and builds over loud music', () {
    test('Rechnung: drop 2 on the biggest drop, a filtered-down dip', () {
      final o = preset('Slowtempo');
      final p = planFor(rechnungSong(), o);
      final a = scaledFor(rechnungSong(), o);
      double block(int i) => a.barStart(4 * i);
      expect(
        p.dropTimes.any((t) => (t - block(12)).abs() < 0.05),
        isTrue,
        reason: 'drops ${p.dropTimes}',
      );
      expect(p.dropTimes.any((t) => (t - block(14)).abs() < 0.05), isFalse);
      // The dip before it is a loud break.
      expect(p.loudBreaks, hasLength(1));
      final lb = p.loudBreaks.single;
      expect((lb.start - block(11)).abs(), lessThan(0.05));
      final build = p.builds.firstWhere(
        (b) => (b.end - block(12)).abs() < 1e-6,
      );
      // Its sub goes over its first beat (the bass stays, the music dips
      // 2 dB); only over the last 2 bars before the build does the
      // high-pass rise to 200 Hz, the level coming back with it.
      double hpAt(double t) => [
        0.0,
        for (final f in p.filters)
          if (!f.lowPass && t >= f.start - 1e-9 && t < f.end) f.hzAt(t),
      ].reduce((x, y) => x > y ? x : y);
      double levelAt(double t) {
        var g = 1.0;
        for (final l in p.levels) {
          if (t >= l.start && t < l.end) g *= l.gainAt(t);
        }
        return 20 * math.log(g) / math.ln10;
      }

      expect(
        p.filters.any(
          (f) =>
              !f.lowPass &&
              (f.start - lb.start).abs() < 1e-6 &&
              f.fromHz == 40 &&
              f.toHz == kLoudBreakKeepHz,
        ),
        isTrue,
      );
      final riseStart = math.max(
        lb.start + a.beatSec,
        build.start - 2 * p.barSec,
      );
      expect(build.start - riseStart, greaterThan(p.barSec - 1e-6));
      for (var t = lb.start + a.beatSec; t < build.start; t += 0.05) {
        final hz = hpAt(t);
        if (t < riseStart - 1e-6) {
          expect(hz, closeTo(kLoudBreakKeepHz, 1e-6), reason: '$t');
          expect(levelAt(t), closeTo(kLoudBreakDipDb, 1e-6), reason: '$t');
        } else {
          expect(hz, inInclusiveRange(kLoudBreakKeepHz, kLoudBreakHz));
        }
      }
      expect(hpAt(build.start - 0.01), greaterThan(0.95 * kLoudBreakHz));
      expect(levelAt(build.start - 0.01), greaterThan(-0.1));
      // Bass-less (a high-pass at 150 Hz and up, no kicks) for less than
      // 2 bars of the break.
      var bassless = 0.0;
      for (var t = lb.start; t < build.start; t += 0.01) {
        if (hpAt(t) >= 150) bassless += 0.01;
      }
      expect(bassless, lessThan(2 * p.barSec));
      // The build ramp starts with the sub out.
      final ramp = p.filters.firstWhere(
        (f) => !f.lowPass && (f.start - build.start).abs() < 1e-6,
      );
      expect(ramp.fromHz, kLoudBreakHz);
      expect(ramp.curve, 1.5);
      // The build kicks carry the low end in the first half of the roll
      // (before the gap).
      final gap = p.pauses.firstWhere((q) => (q.end - build.end).abs() < 1e-6);
      final mid = (build.start + gap.start) / 2;
      final firstHalf = [
        for (final h in p.hits)
          if (h.t >= build.start - 1e-6 && h.t < mid) h,
      ];
      expect(firstHalf, isNotEmpty);
      for (final h in firstHalf) {
        expect(h.hp, 0, reason: 'hit at ${h.t}');
        expect(h.gain, greaterThanOrEqualTo(0.5 - 1e-9));
      }
    });

    test('loud breaks keep their bass; bass-less at most a quarter', () {
      // Every preset on every golden song: the music without its bass (a
      // high-pass at 150 Hz and up) and without kicks (outside the kick
      // parts and the builds) takes at most kBasslessShare of the edit
      // (plus a bar per loud break: the shortest rise).
      var loud = 0;
      for (final s in goldenSongs.entries) {
        for (final pr in zaagPresets) {
          final p = goldenPlan(s.value, pr, 0);
          if (p.kickSections.isEmpty) continue;
          loud += p.loudBreaks.length;
          double hpAt(double t) => [
            0.0,
            for (final f in p.filters)
              if (!f.lowPass && t >= f.start - 1e-9 && t < f.end) f.hzAt(t),
          ].reduce((x, y) => x > y ? x : y);
          bool covered(double t) =>
              p.kickSections.any((x) => t >= x.start && t < x.end) ||
              p.builds.any((x) => t >= x.start && t < x.end);
          final t0 = p.kickSections.first.start, t1 = p.kickSections.last.end;
          var bassless = 0.0;
          for (var t = t0; t < t1; t += 0.02) {
            if (!covered(t) && hpAt(t) >= 150) bassless += 0.02;
          }
          expect(
            bassless,
            lessThanOrEqualTo(
              kBasslessShare * (t1 - t0) + p.loudBreaks.length * p.barSec + 0.1,
            ),
            reason: '${s.key} ${pr.name}',
          );
          // Each loud break is bass-less (before its build) for no longer
          // than its rise: 2 bars, 4 in a break of 16 bars and more.
          for (final lb in p.loudBreaks) {
            var out = 0.0;
            for (var t = lb.start; t < lb.end; t += 0.02) {
              if (!covered(t) && hpAt(t) >= 150) out += 0.02;
            }
            final bars = (lb.end - lb.start) / p.barSec;
            expect(
              out,
              lessThanOrEqualTo((bars >= 15.9 ? 4 : 2) * p.barSec + 0.05),
              reason: '${s.key} ${pr.name} ${lb.start}',
            );
          }
        }
      }
      expect(loud, greaterThan(0));
    });

    test('loud break detection', () {
      final on = [
        false, false, true, true, true, false, false, true, true, true, //
      ];
      // A break as loud as the drops.
      final loud = <double>[-40.0, -40, -20, -20, -20, -21, -21, -20, -20, -20];
      expect(loudBreakBlocks(on, loud), [(g0: 5, g1: 7)]);
      // A quiet breakdown.
      final quiet = <double>[
        -40.0,
        -40,
        -20,
        -20,
        -20,
        -32,
        -32,
        -20,
        -20,
        -20,
      ];
      expect(loudBreakBlocks(on, quiet), isEmpty);
      // Quieter overall, but the low band (drums and bass) is as loud as
      // the drops'.
      final mid = <double>[
        -40.0,
        -40,
        -20,
        -20,
        -20,
        -24.5,
        -24.5,
        -20,
        -20,
        -20,
      ];
      expect(loudBreakBlocks(on, mid), isEmpty);
      final low = <double>[-50.0, -50, -10, -10, -10, -11, -11, -10, -10, -10];
      expect(loudBreakBlocks(on, mid, lowDb: low), [(g0: 5, g1: 7)]);
      // A verse 5 under hi with a strong bass (3 dB under the drops' low
      // band) is no loud break; 7 under hi is none even with the drops'
      // low band.
      final verse = <double>[
        -40.0,
        -40,
        -20,
        -20,
        -20,
        -25,
        -25,
        -20,
        -20,
        -20,
      ];
      final bass = <double>[-50.0, -50, -10, -10, -10, -13, -13, -10, -10, -10];
      expect(loudBreakBlocks(on, verse, lowDb: bass), isEmpty);
      final deep = <double>[-40.0, -40, -20, -20, -20, -27, -27, -20, -20, -20];
      expect(loudBreakBlocks(on, deep, lowDb: low), isEmpty);
      // The song's intro and outro are no breaks.
      expect(
        loudBreakBlocks([false, true, true, false], [-20.0, -20, -20, -20]),
        isEmpty,
      );
    });

    test('quiet breaks keep today\'s builds (golden G and E)', () {
      for (final song in ['G', 'E']) {
        for (final name in [for (final p in zaagPresets) p.name]) {
          for (var take = 0; take <= 1; take++) {
            final p = goldenPlan(
              goldenSongs[song]!,
              zaagPresets.firstWhere((x) => x.name == name),
              take,
            );
            expect(p.loudBreaks, isEmpty, reason: '$song $name');
            for (final b in p.builds) {
              for (final f in p.filters) {
                if (f.lowPass || (f.start - b.start).abs() > 1e-6) continue;
                // (The Latin group's short builds cut the bass in a step.)
                if (f.fromHz == f.toHz && f.fromHz >= kBassCutHz) continue;
                expect(f.fromHz, 40, reason: '$song $name build at ${b.start}');
                expect(f.curve, 2);
              }
            }
          }
        }
      }
    });

    test('a drop followed by a lift ends in a cut, music too', () {
      // 150 BPM, a quiet intro, a loud part, then 4 units louder from block
      // 10; the editor keeps blocks 10-11 without kicks.
      final song = steadySong(150, [
        ...List.filled(8, -30.0),
        ...List.filled(32, -10.0),
        ...List.filled(16, -8.0),
        ...List.filled(16, -10.0),
        ...List.filled(8, -30.0),
      ]);
      final o = preset('Hardstyle');
      final edits = ZaagEdits(
        input: 'song',
        blocks: 20,
        parts: {
          10: const BlockEdit(kicks: false),
          11: const BlockEdit(kicks: false),
        },
      );
      final p = planFor(song, o, edits: edits);
      final a = scaledFor(song, o);
      expect(p.blockOn.sublist(10, 12), [false, false]);
      Pause endOf(Section s) =>
          p.pauses.firstWhere((q) => (q.end - s.end).abs() < 1e-6);
      final lift = a.barStart(40);
      final sec = p.kickSections.firstWhere((s) => (s.end - lift).abs() < 1e-3);
      expect(endOf(sec).cutMusic, isTrue);
      expect(endOf(sec).cutKicks, isTrue);
      // The drop before the quiet outro keeps its kicks-only stop.
      final last = p.kickSections.last;
      expect(last.end, lessThan(a.duration - 1));
      expect(endOf(last).cutMusic, isFalse);
    });

    test('a drop never ends in a full cut when the song plays on into a loud '
        'break', () {
      // The Rechnung 1:23 "weird pause": a drawn cut silenced the song
      // for half a second, then it came back at drop level, muffled.
      final a = rechnungSong();
      var cuts = 0, checked = 0;
      for (final style in [
        'Slowtempo',
        'Uptempo',
        'Hardstyle',
        'Hardtekk',
        'Downtempo',
      ]) {
        for (final rnd in [Randomize.some, Randomize.lots]) {
          final o = preset(style, randomize: rnd);
          for (var take = 1; take <= 40; take++) {
            final p = planFor(a, o, take: take);
            for (final lb in p.loudBreaks) {
              checked++;
              if (p.pauses.any(
                (q) =>
                    q.cutKicks && q.cutMusic && (q.end - lb.start).abs() < 0.03,
              )) {
                cuts++;
              }
            }
          }
        }
      }
      expect(checked, greaterThan(0));
      expect(cuts, 0, reason: '$cuts of $checked loud breaks cut into');
    });

    test('a drop into a quiet break stops its kicks, the song plays on', () {
      // Golden G: breaks at -20 dB against drops at -10 dB, none loud.
      final song = goldenSongs['G']!;
      var found = 0;
      for (final style in ['Uptempo', 'Hardstyle', 'Terror']) {
        for (final rnd in [Randomize.some, Randomize.lots]) {
          final o = preset(style, randomize: rnd);
          for (var take = 1; take <= 40; take++) {
            final p = planFor(song, o, take: take);
            expect(p.loudBreaks, isEmpty);
            final secs = p.kickSections;
            for (final s in secs.take(secs.length - 1)) {
              final end = p.pauses.where((q) => (q.end - s.end).abs() < 1e-6);
              if (end.any((q) => q.cutKicks)) found++;
              // (A silence there would lead nowhere.)
              expect(end.any((q) => q.cutMusic), isFalse, reason: style);
            }
          }
        }
      }
      expect(found, greaterThan(0));
    });

    test('Rechnung plans stay in key and never rub, every style', () {
      for (final pr in zaagPresets) {
        final o = preset(pr.name);
        final p = planFor(rechnungSong(), o);
        final a = scaledFor(rechnungSong(), o);
        expectInKey(p, a, pr.name);
        expectNoRub(p, a, pr.name);
      }
    });
  });

  group('arrangement dice in the editor', () {
    late Directory tmp;
    late ZaagService z;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('zaag_structure');
      z = ZaagService.instance
        ..settingsPath = '${tmp.path}/zaag.json'
        ..libraryDir = '${tmp.path}/library'
        ..builtInDir = '${tmp.path}/builtin';
    });
    tearDown(() {
      z.result = null;
      z.edits = null;
      tmp.deleteSync(recursive: true);
    });

    test('a frozen take with moved breaks has nothing pending', () {
      // 12 loud, 4 quiet, 10 loud blocks at 150 BPM: a forced intro and
      // an outro the dice may size.
      final a = steadySong(150, [
        ...List.filled(48, -12.0),
        ...List.filled(16, -26.0),
        ...List.filled(40, -12.0),
      ]);
      final o = ZaagOptions(randomize: Randomize.some);
      final off = planKicks(a, 1, o).blockOn;
      // A take whose dice move the arrangement.
      var take = 1;
      while (take < 200 &&
          planKicks(a, 1, o, take: take).blockOn.join() == off.join()) {
        take++;
      }
      expect(take, lessThan(200));
      final moved = planKicks(a, 1, o, take: take).blockOn;
      z.options = o;
      z.edits = ZaagEdits.empty(
        '${tmp.path}\\song.mp3',
        off.length,
      ).withArrangement(Arrangement(moved, arrangementBasis(o, a)));
      z.result = ZaagResult(
        output: '${tmp.path}\\out.mp3',
        songBpm: 150,
        kickBpm: 150,
        speed: 1,
        kicksPerBeat: 1,
        key: 'Am',
        kickName: 'Kick 01',
        kickSemitones: 0,
        sections: 2,
        drops: 2,
        seconds: 1,
        stats: const RenderStats(0, 0, 0, 0, 0),
        input: '${tmp.path}\\song.mp3',
        analysis: a.toJson(),
        options: o.toJson(),
        envelope: List.filled(100, -20.0),
        take: take,
      );
      final c = ZaagEditorController(z);
      expect(c.ready, isTrue);
      expect(c.edits.arrangement, isNotNull);
      expect(c.plan.blockOn, moved);
      expect(c.pendingAuto, 0);
      // Auto-complete gives the take's own arrangement, not the one
      // without dice.
      c.autoComplete();
      expect(c.plan.blockOn, moved);
      c.dispose();
    });
  });

  group('bright styles never open with the bass muted', () {
    // Their first drop comes in full (the brightStyle rule), on the
    // planner's own path too: take 0, and any take with Randomize off.
    final bright = [
      for (final p in zaagPresets)
        if (brightStyle(preset(p.name))) p.name,
    ];

    test('on every song and take, unless asked for', () {
      expect(bright, isNotEmpty);
      for (final name in bright) {
        for (final s in goldenSongs.entries) {
          for (var take = 0; take <= 3; take++) {
            final o = preset(name);
            final plan = planFor(s.value, o, take: take);
            if (plan.kickSections.isEmpty) continue;
            final first = plan.kickSections.first.start;
            for (final op in plan.openers) {
              if ((op.start - first).abs() > 1e-6) continue;
              expect(
                op.kind,
                isNot(DropOpen.mutedBass),
                reason: '$name on ${s.key}, take $take',
              );
            }
          }
        }
      }
    });

    test('other styles keep their muted start, and the option still '
        'gives one', () {
      // The rule is about bright styles only: a plain style's first drop
      // that fits still starts with the bass muted.
      var plain = 0, asked = 0;
      for (final s in goldenSongs.entries) {
        final p = planFor(s.value, before44(preset('Uptempo')));
        if (p.openers.any((op) => op.kind == DropOpen.mutedBass)) plain++;
        for (final name in bright) {
          final o = preset(name)..opener = DropOpen.mutedBass;
          final q = planFor(s.value, o);
          if (q.openers.any((op) => op.kind == DropOpen.mutedBass)) asked++;
        }
      }
      expect(plain, greaterThan(0));
      expect(asked, greaterThan(0));
    });
  });
}
