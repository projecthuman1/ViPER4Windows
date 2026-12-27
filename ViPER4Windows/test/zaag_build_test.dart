// Builds into drops: the first one fades in out of the quiet intro, a
// drop after a very quiet break gets the same soft entry, and middle
// drops vary (climbing notes, half-time) while the first and last roll.
//
// To print a fresh map of the first builds instead of checking it:
//   ZAAG_GOLDEN_UPDATE=1 flutter test test/zaag_build_test.dart
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_golden_test.dart' show goldenSongs, goldenPlan;
import 'zaag_plan_checks.dart';
import 'zaag_script_render_test.dart' show scaledFor;

/// A song with four drops (16 loud bars each) after a quiet intro, with
/// 8 bars of break between them.
Analysis fourDrops({
  double bpm = 160,
  double breakDb = -26,
  List<int> barRoots = const [],
  SongKey key = const SongKey(4, true, 0.8),
}) => steadySong(
  bpm,
  [
    ...List.filled(8, -30.0),
    for (var d = 0; d < 4; d++) ...[
      ...List.filled(16, -12.0),
      ...List.filled(8, d == 3 ? -30.0 : breakDb),
    ],
  ],
  barRoots: barRoots,
  key: key,
);

/// The build that ends where kick part [i] starts.
Section? buildInto(ZaagPlan p, int i) {
  final s = p.kickSections[i].start;
  for (final b in p.builds) {
    if ((b.end - s).abs() < 1e-6) return b;
  }
  return null;
}

List<KickHit> hitsIn(ZaagPlan p, Section s) => [
  for (final h in p.hits)
    if (h.t >= s.start - 1e-6 && h.t < s.end - 1e-6) h,
];

/// Edits that set the build into kick part [drop] of [p].
ZaagEdits buildEdit(ZaagPlan p, int drop, BuildStyle b) {
  final part = [
    for (final x in partsOf(p.blockOn))
      if (x.kicks) x,
  ][drop];
  return ZaagEdits(
    input: 'song',
    blocks: p.blockOn.length,
    parts: {for (var i = part.from; i < part.to; i++) i: BlockEdit(build: b)},
  );
}

/// The hits of the build into the first kick part (out of the intro).
String firstBuildKey(ZaagPlan p) {
  if (p.builds.isEmpty || p.kickSections.isEmpty) return '-';
  final b = p.builds.first;
  if ((b.end - p.kickSections.first.start).abs() > 1e-6) return '-';
  String r(double x, double step) => '${(x / step).round()}';
  return [
    for (final h in p.hits)
      if (h.t >= b.start - 1e-6 && h.t < b.end - 1e-6)
        '${r(h.t, 1e-4)}|${r(h.gain, 0.01)}|${r(h.maxLen, 0.001)}|'
            '${r(h.duck, 0.01)}|${h.bank}|${h.step}|${h.rise}|${r(h.hp, 1)}|'
            '${r(h.lp, 1)}|${r(h.skip, 0.001)}',
  ].join('\n');
}

void main() {
  test('the build out of the intro is as it was, in every style', () {
    final got = <String, String>{
      for (final s in goldenSongs.entries)
        for (final p in zaagPresets)
          // (The styles with flavors as they were before those.)
          if (!const {
            kMixUpStyle,
            kIndustrialStyle,
            kKrachStyle,
          }.contains(p.name))
            for (var t = 0; t <= 3; t++)
              '${s.key}|${arrangeStyle(p.name)}|$t': fnv64(
                firstBuildKey(
                  goldenPlan(
                    s.value,
                    p,
                    t,
                    engine: ownKicks.containsKey(p.name)
                        ? KickEngine.p43
                        : null,
                    asRecorded: true,
                  ),
                ),
              ),
    };
    if (Platform.environment['ZAAG_GOLDEN_UPDATE'] == '1') {
      final b = StringBuffer('const _firstBuilds = <String, String>{\n');
      for (final e in got.entries) {
        b.writeln("  '${e.key}': '${e.value}',");
      }
      b.write('};');
      // ignore: avoid_print
      print(b);
      return;
    }
    final moved = [
      for (final e in got.entries)
        if (_firstBuilds[e.key] != e.value) e.key,
    ];
    expect(moved, isEmpty, reason: 'first builds moved: ${moved.join(', ')}');
  });

  test('the first and last drops roll; the middle ones take turns', () {
    final a = fourDrops();
    for (var take = 0; take <= 5; take++) {
      final p = planKicks(a, 1, preset('Uptempo'), take: take);
      final k = p.buildKinds;
      expect(k.length, 4, reason: 'take $take');
      expect(k.first, BuildStyle.roll);
      expect(k.last, BuildStyle.roll);
      expect({k[1], k[2]}, {BuildStyle.climb, BuildStyle.halfTime});
    }
    // Subtle and rolling styles keep their rolls (or dives).
    for (final name in ['Drops only', 'Terror']) {
      for (var take = 0; take <= 5; take++) {
        final p = planKicks(a, 1, before44(preset(name)), take: take);
        expect(
          p.buildKinds.every(
            (b) => b == BuildStyle.roll || b == BuildStyle.dive,
          ),
          isTrue,
          reason: '$name take $take: ${p.buildKinds}',
        );
      }
    }
  });

  test('every build kind stays inside its build, on the kick grid', () {
    final a = fourDrops();
    final base = planKicks(a, 1, preset('Uptempo'), take: 1);
    for (final kind in BuildStyle.values) {
      if (kind == BuildStyle.none) continue;
      for (final drop in [1, 2]) {
        final p = planKicks(
          a,
          1,
          preset('Uptempo'),
          take: 1,
          edits: buildEdit(base, drop, kind),
        );
        final want = kind == BuildStyle.auto ? base.buildKinds[drop] : kind;
        expect(p.buildKinds[drop], want);
        final b = buildInto(p, drop)!;
        final prevEnd = p.kickSections[drop - 1].end;
        for (final h in p.hits) {
          if (h.t <= prevEnd + 1e-3 || h.t >= b.end - 1e-6) continue;
          expect(
            h.t,
            greaterThanOrEqualTo(b.start - 1e-6),
            reason: '${kind.name}: hit at ${h.t} before the build',
          );
          expect(
            onKickGrid(h.t, b.end, p.kickBeat, div: 8),
            isTrue,
            reason: '${kind.name}: hit at ${h.t}',
          );
        }
        // Climbing notes and half-time stay on 8ths.
        if (kind == BuildStyle.climb || kind == BuildStyle.halfTime) {
          for (final h in hitsIn(p, b)) {
            expect(onKickGrid(h.t, b.end, p.kickBeat, div: 2), isTrue);
          }
        }
        expectInKey(p, a, kind.name);
      }
    }
  });

  test('climbing notes rise bar by bar, in key; half-time starts slow', () {
    final a = fourDrops();
    final base = planKicks(a, 1, preset('Uptempo'), take: 1);
    final climb = planKicks(
      a,
      1,
      preset('Uptempo'),
      take: 1,
      edits: buildEdit(base, 1, BuildStyle.climb),
    );
    final b = buildInto(climb, 1)!;
    final hits = hitsIn(climb, b);
    final kb = climb.kickBeat;
    final perBar = <int, Set<int>>{};
    for (final h in hits) {
      perBar
          .putIfAbsent(((h.t - b.start) / (4 * kb) + 1e-6).floor(), () => {})
          .add(h.rise);
    }
    final bars = perBar.keys.toList()..sort();
    expect(bars.length, greaterThanOrEqualTo(2));
    var last = -100;
    for (final bar in bars) {
      expect(perBar[bar]!.length, 1, reason: 'one note in kick bar $bar');
      final r = perBar[bar]!.first;
      expect(r, greaterThanOrEqualTo(last), reason: 'kick bar $bar');
      expect(r, inInclusiveRange(0, 5));
      last = r;
    }
    expect(last, greaterThan(0), reason: 'it climbs');
    expectInKey(climb, a, 'climb');

    final half = planKicks(
      a,
      1,
      preset('Uptempo'),
      take: 1,
      edits: buildEdit(base, 1, BuildStyle.halfTime),
    );
    final hb = hitsIn(half, buildInto(half, 1)!);
    expect(hb[1].t - hb[0].t, closeTo(2 * kb, 1e-6), reason: 'halves');
    expect(hb.last.t - hb[hb.length - 2].t, closeTo(kb / 2, 1e-6));
  });

  test('no build rubs against its bar, whatever the kind and take', () {
    final a = fourDrops(
      bpm: 128,
      key: const SongKey(7, false, 0.6),
      barRoots: [for (var b = 0; b < 104; b++) b % 4 == 0 ? 8 : 7],
    );
    var checked = 0;
    for (final kind in BuildStyle.values) {
      for (var take = 1; take <= 6; take++) {
        final o = preset('Uptempo');
        final base = planKicks(a, 1, o, take: take);
        final p = planKicks(
          a,
          1,
          o,
          take: take,
          edits: buildEdit(base, 2, kind),
        );
        checked += expectNoRub(p, a, '${kind.name} take $take');
        expectInKey(p, a, '${kind.name} take $take');
      }
    }
    expect(checked, greaterThan(200));
  });

  test('a drop after a very quiet break fades in like the first', () {
    final o = preset('Uptempo')..amount = KickAmount.drops;
    // Break 12 dB under the drop: a soft entry.
    final quiet = planKicks(fourDrops(breakDb: -24), 1, o);
    final q = hitsIn(quiet, buildInto(quiet, 1)!);
    expect(q.first.gain, lessThanOrEqualTo(0.2));
    expect(q.first.lp, greaterThan(0));
    expect(q.first.hp, 0);
    // Only 2 dB under: it comes in at roll level, as before.
    final loud = planKicks(fourDrops(breakDb: -14), 1, o);
    final l = hitsIn(loud, buildInto(loud, 1)!);
    expect(l.first.gain, closeTo(0.35, 1e-9));
    expect(l.first.hp, 120);
    // The intro's own fade stays the first part's only.
    expect(quiet.levels.where((g) => g.start == 0).length, 1);
  });

  test('a dive after a very quiet break fades in too', () {
    final o = preset('Terror')..amount = KickAmount.drops;
    ZaagPlan dive(double breakDb) {
      final a = fourDrops(breakDb: breakDb);
      final base = planKicks(a, 1, o);
      final p = planKicks(a, 1, o, edits: buildEdit(base, 1, BuildStyle.dive));
      expect(p.buildKinds[1], BuildStyle.dive);
      return p;
    }

    final quiet = dive(-24);
    final q = hitsIn(quiet, buildInto(quiet, 1)!);
    expect(q.first.gain, lessThanOrEqualTo(0.2));
    expect(q.first.lp, greaterThan(0));
    expect(q.first.hp, 0);
    // The steady kicks rise to the loud ramp's end, then the dive.
    final steady = q.takeWhile((h) => h.gain < 0.85).toList();
    expect(steady.length, greaterThanOrEqualTo(4));
    expect(steady.last.gain, inInclusiveRange(0.5, 0.7));
    for (var i = 1; i < steady.length; i++) {
      expect(steady[i].gain, greaterThanOrEqualTo(steady[i - 1].gain));
    }
    // Out of a playing break it jumps in as before.
    final loud = dive(-14);
    final l = hitsIn(loud, buildInto(loud, 1)!);
    expect(l.first.gain, closeTo(0.45, 1e-9));
    expect(l.first.hp, 120);
  });

  test('a build picked in the editor plays with Builds off', () {
    for (final structure in [Structure.built, Structure.off]) {
      final o = preset('Uptempo')
        ..builds = false
        ..structure = structure;
      final a = fourDrops();
      final base = planKicks(a, 1, o, take: 1);
      expect(base.buildKinds, everyElement(BuildStyle.none));
      final pick = structure == Structure.off
          ? BuildStyle.roll
          : BuildStyle.climb;
      final p = planKicks(a, 1, o, take: 1, edits: buildEdit(base, 1, pick));
      expect(p.buildKinds[1], pick, reason: structure.name);
      // Auto still follows the switch.
      expect(p.buildKinds[2], BuildStyle.none, reason: structure.name);
      if (structure == Structure.built) {
        expect(buildInto(p, 1), isNotNull);
        expect(buildInto(p, 2), isNull);
      } else {
        final d = p.kickSections[1].start;
        expect(
          p.hits.where((h) => h.t < d - 1e-6 && h.t > d - 8 * p.kickBeat),
          isNotEmpty,
          reason: 'the roll into drop 2',
        );
      }
    }
  });

  test('every build starts on a bar line and plays nothing in the gap', () {
    final songs = {
      'R': rechnungSong(),
      'G': goldenSongs['G']!,
      'E': goldenSongs['E']!,
    };
    var checked = 0;
    final off = <String>[];
    for (final song in songs.entries) {
      for (final preset in zaagPresets) {
        for (final rnd in [Randomize.off, Randomize.some]) {
          final o = ZaagOptions();
          preset.apply(o);
          o.randomize = rnd;
          if (o.structure == Structure.off) continue;
          final s = scaledFor(song.value, o);
          for (var t = 0; t <= 5; t++) {
            final p = planFor(song.value, o, take: t);
            final why = '${song.key}|${preset.name}|${rnd.name}|$t';
            for (final b in p.builds) {
              final prevEnd = p.kickSections
                  .where((x) => x.end <= b.end - 1e-6)
                  .fold(0.0, (m, x) => math.max(m, x.end));
              if (b.start <= prevEnd + 1e-3 || b.start <= 0) continue;
              // The 1-beat roll (BuildStyle.beatRoll) is under a bar: the
              // bass cut from beat 1.75, then 5 kick 16ths into the drop.
              if (b.end - b.start < 4 * s.beatSec - 1e-3) {
                final roll = p.hits.where(
                  (h) => h.t >= b.start - 1e-6 && h.t < b.end - 1e-6,
                );
                expect(roll.length, 5, reason: '$why: 1-beat roll');
                expect(
                  roll.first.t,
                  closeTo(b.end - 5 * p.kickBeat / 4, 1e-6),
                  reason: '$why: 1-beat roll',
                );
                continue;
              }
              checked++;
              var near = double.infinity;
              for (var i = 0; i < s.beats.length; i += 4) {
                near = math.min(near, (s.beats[i] - b.start).abs());
              }
              if (near > 1e-4) off.add('$why: build at ${b.start}');
              final first = p.hits
                  .where((h) => h.t >= b.start - 1e-6)
                  .fold(double.infinity, (m, h) => math.min(m, h.t));
              expect(first, closeTo(b.start, 1e-6), reason: why);
              // The gap's silence (up to the drop or its pickups). (Kicks
              // with a sound for it ring through it, see [WayIn].)
              if (ownKicks[preset.name]?.intoDrop != null) continue;
              for (final g in p.pauses) {
                if (!g.cutMusic ||
                    g.start < b.start - 1e-6 ||
                    g.end > b.end + 1e-6) {
                  continue;
                }
                final inGap = p.hits.where(
                  (h) => h.t > g.start + 1e-6 && h.t < g.end - 1e-6,
                );
                expect(inGap, isEmpty, reason: '$why: gap ${g.start}');
              }
            }
          }
        }
      }
    }
    expect(checked, greaterThan(500));
    expect(off, isEmpty, reason: '${off.length} of $checked off the bar');
  });

  test('half-time builds play their halves on beats 1 and 3, climbs change '
      'note on the bar', () {
    final a = fourDrops();
    int beatOf(double t) {
      final x = t / a.beatSec;
      expect((x - x.round()).abs(), lessThan(1e-6), reason: 'on a beat: $t');
      return x.round();
    }

    var halves = 0, climbs = 0;
    for (var take = 0; take <= 5; take++) {
      final p = planKicks(a, 1, preset('Uptempo'), take: take);
      for (final (i, kind) in p.buildKinds.indexed) {
        final b = buildInto(p, i);
        if (b == null) continue;
        final hits = hitsIn(p, b);
        if (kind == BuildStyle.halfTime) {
          halves++;
          expect(beatOf(hits[0].t) % 4, 0, reason: 'take $take drop $i');
          expect(beatOf(hits[1].t) % 4, 2, reason: 'take $take drop $i');
        } else if (kind == BuildStyle.climb) {
          for (var j = 1; j < hits.length; j++) {
            if (hits[j].rise == hits[j - 1].rise) continue;
            climbs++;
            expect(
              beatOf(hits[j].t) % 4,
              0,
              reason: 'take $take drop $i: note change at ${hits[j].t}',
            );
          }
        }
      }
    }
    expect(halves, greaterThan(0));
    expect(climbs, greaterThan(0));
  });

  test('short 3:2 builds: half-time still ends in 8ths, a dive fades in on '
      'steady kicks first', () {
    // Rechnung at 3:2: the 4-bar dip before drop 2 gives a one-bar roll.
    final a = rechnungSong();
    var halves = 0, dives = 0, short = 0;
    for (final style in ['Slowtempo', 'Uptempo', 'Rawstyle']) {
      final o = preset(style)..ratio = TempoRatio.triplet;
      final tp = tempoPlanFor(a.bpm, o);
      expect(tp.kickRatio, 1.5);
      final kBeat = a.beatSec / tp.speed / tp.kickRatio;
      final base = planFor(a, o);
      for (var drop = 1; drop < base.kickSections.length; drop++) {
        for (final kind in [BuildStyle.halfTime, BuildStyle.dive]) {
          final p = planFor(a, o, edits: buildEdit(base, drop, kind));
          final b = buildInto(p, drop);
          if (b == null || p.buildKinds[drop] != kind) continue;
          // The roll's own kicks (a chops style's pickup into the drop is
          // not part of it).
          final hits = [
            for (final h in hitsIn(p, b))
              if (h.t < b.end - 1.25 * kBeat) h,
          ];
          if ((b.end - b.start) / kBeat < 6.5) short++;
          final reason = '$style drop $drop $kind';
          final n = hits.length;
          if (kind == BuildStyle.halfTime) {
            halves++;
            expect(
              hits[n - 1].t - hits[n - 2].t,
              closeTo(kBeat / 2, 1e-6),
              reason: reason,
            );
          } else {
            dives++;
            // Steady kicks (a kick beat apart) before the falling 8ths.
            expect(hits[1].t - hits[0].t, closeTo(kBeat, 1e-6), reason: reason);
          }
        }
      }
    }
    expect(halves, greaterThan(0));
    expect(dives, greaterThan(0));
    expect(short, greaterThan(0));
  });

  test('a build whose gap is a whole song bar is as it was', () {
    // Uptempo at 160 (one kick per beat): the last drop's gap is 4 kick
    // beats, a whole song bar, so its build was on the grid already.
    final a = fourDrops(bpm: 160);
    final p = planKicks(a, 1, before44(preset('Uptempo')));
    final b = buildInto(p, 3)!;
    final gap = p.pauses.firstWhere(
      (g) => g.cutMusic && (g.end - b.end).abs() < 1e-6,
    );
    expect(gap.end - gap.start, closeTo(4 * p.kickBeat, 1e-6));
    String r(double x, double step) => '${(x / step).round()}';
    final key = [
      r(b.start, 1e-4),
      for (final h in hitsIn(p, b))
        '${r(h.t, 1e-4)}|${r(h.gain, 0.01)}|${h.bank}|${h.step}|${h.rise}|'
            '${r(h.hp, 1)}|${r(h.lp, 1)}',
    ].join('\n');
    // Recorded at c69a5ea (before builds moved onto the bar grid); the
    // roll's notes since it climbs the key, on or above D1 (see rollRise).
    expect(fnv64(key), 'ae6c8d2c97377f86');
  });

  test('every build kind names the drop it is for', () {
    final a = fourDrops();
    for (final dropStops in [true, false]) {
      final o = preset('Uptempo')..dropStops = dropStops;
      final base = planKicks(a, 1, o, take: 1);
      final p = planKicks(
        a,
        1,
        o,
        take: 1,
        edits: buildEdit(base, 1, BuildStyle.none),
      );
      expect(p.buildDrops, [for (final s in p.kickSections) s.start]);
      expect(p.buildKinds.length, p.buildDrops.length);
      expect(p.buildKinds[1], BuildStyle.none);
    }
  });
}

const _firstBuilds = <String, String>{
  'G|Uptempo|0': '6ce332887b8b0ee4',
  'G|Uptempo|1': '6ce332887b8b0ee4',
  'G|Uptempo|2': '6ce332887b8b0ee4',
  'G|Uptempo|3': '6ce332887b8b0ee4',
  'G|Zaagphoric|0': 'ced04ec5588daf80',
  'G|Zaagphoric|1': 'ced04ec5588daf80',
  'G|Zaagphoric|2': 'ced04ec5588daf80',
  'G|Zaagphoric|3': 'ced04ec5588daf80',
  'G|Hard|0': '85b62921995706b6',
  'G|Hard|1': '85b62921995706b6',
  'G|Hard|2': '85b62921995706b6',
  'G|Hard|3': '85b62921995706b6',
  'G|Raw uptempo|0': 'f7cbb04d8fe4d7b8',
  'G|Raw uptempo|1': 'f7cbb04d8fe4d7b8',
  'G|Raw uptempo|2': 'f7cbb04d8fe4d7b8',
  'G|Raw uptempo|3': 'f7cbb04d8fe4d7b8',
  'G|Long zaag|0': '2d78aa40577fdb88',
  'G|Long zaag|1': '2d78aa40577fdb88',
  'G|Long zaag|2': '2d78aa40577fdb88',
  'G|Long zaag|3': '2d78aa40577fdb88',
  'G|Frenchcore|0': 'adc436482cb5cd44',
  'G|Frenchcore|1': 'adc436482cb5cd44',
  'G|Frenchcore|2': 'adc436482cb5cd44',
  'G|Frenchcore|3': 'adc436482cb5cd44',
  'G|Hardstyle|0': '16505b252c9d8f98',
  'G|Hardstyle|1': '16505b252c9d8f98',
  'G|Hardstyle|2': '16505b252c9d8f98',
  'G|Hardstyle|3': '16505b252c9d8f98',
  'G|Rawstyle|0': '24bdfa04ede185d4',
  'G|Rawstyle|1': '24bdfa04ede185d4',
  'G|Rawstyle|2': '24bdfa04ede185d4',
  'G|Rawstyle|3': '24bdfa04ede185d4',
  'G|Euphoric hardstyle|0': '16505b252c9d8f98',
  'G|Euphoric hardstyle|1': '16505b252c9d8f98',
  'G|Euphoric hardstyle|2': '16505b252c9d8f98',
  'G|Euphoric hardstyle|3': '16505b252c9d8f98',
  'G|Hardtekk|0': '62cf0456d2d5a1a1',
  'G|Hardtekk|1': '62cf0456d2d5a1a1',
  'G|Hardtekk|2': '62cf0456d2d5a1a1',
  'G|Hardtekk|3': '62cf0456d2d5a1a1',
  'G|Tekk bounce|0': '62cf0456d2d5a1a1',
  'G|Tekk bounce|1': '62cf0456d2d5a1a1',
  'G|Tekk bounce|2': '62cf0456d2d5a1a1',
  'G|Tekk bounce|3': '62cf0456d2d5a1a1',
  'G|Oldschool hardcore|0': 'a346998605e342ce',
  'G|Oldschool hardcore|1': 'a346998605e342ce',
  'G|Oldschool hardcore|2': 'a346998605e342ce',
  'G|Oldschool hardcore|3': 'a346998605e342ce',
  'G|Terror|0': '24bdfa04ede185d4',
  'G|Terror|1': '24bdfa04ede185d4',
  'G|Terror|2': '24bdfa04ede185d4',
  'G|Terror|3': '24bdfa04ede185d4',
  'G|Switch-up|0': '15e32c036b5cdb60',
  'G|Switch-up|1': '15e32c036b5cdb60',
  'G|Switch-up|2': '15e32c036b5cdb60',
  'G|Switch-up|3': '15e32c036b5cdb60',
  'G|Slowtempo|0': '85191acffdd5c980',
  'G|Slowtempo|1': '85191acffdd5c980',
  'G|Slowtempo|2': '85191acffdd5c980',
  'G|Slowtempo|3': '85191acffdd5c980',
  'G|Zaagahton|0': '7b6d740f8b41a0fc',
  'G|Zaagahton|1': '7b6d740f8b41a0fc',
  'G|Zaagahton|2': '7b6d740f8b41a0fc',
  'G|Zaagahton|3': '7b6d740f8b41a0fc',
  'G|Zaag bounce|0': '7b6d740f8b41a0fc',
  'G|Zaag bounce|1': '7b6d740f8b41a0fc',
  'G|Zaag bounce|2': '7b6d740f8b41a0fc',
  'G|Zaag bounce|3': '7b6d740f8b41a0fc',
  'G|Latin zaag|0': '4fa5e36dd2163b4e',
  'G|Latin zaag|1': '4fa5e36dd2163b4e',
  'G|Latin zaag|2': '4fa5e36dd2163b4e',
  'G|Latin zaag|3': '4fa5e36dd2163b4e',
  'G|Downtempo|0': '7b6d740f8b41a0fc',
  'G|Downtempo|1': '7b6d740f8b41a0fc',
  'G|Downtempo|2': '7b6d740f8b41a0fc',
  'G|Downtempo|3': '7b6d740f8b41a0fc',
  'G|Sped up|0': '107a8a7f9a5a712e',
  'G|Sped up|1': '107a8a7f9a5a712e',
  'G|Sped up|2': '107a8a7f9a5a712e',
  'G|Sped up|3': '107a8a7f9a5a712e',
  'G|Happy hardcore|0': '107a8a7f9a5a712e',
  'G|Happy hardcore|1': '107a8a7f9a5a712e',
  'G|Happy hardcore|2': '107a8a7f9a5a712e',
  'G|Happy hardcore|3': '107a8a7f9a5a712e',
  'G|Drops only|0': '9df1ac84ec8d4f28',
  'G|Drops only|1': '9df1ac84ec8d4f28',
  'G|Drops only|2': '9df1ac84ec8d4f28',
  'G|Drops only|3': '9df1ac84ec8d4f28',
  'E|Uptempo|0': 'b633d339eaa6e0cc',
  'E|Uptempo|1': 'b633d339eaa6e0cc',
  'E|Uptempo|2': 'b633d339eaa6e0cc',
  'E|Uptempo|3': 'b633d339eaa6e0cc',
  'E|Zaagphoric|0': 'ede60d1c301201a2',
  'E|Zaagphoric|1': 'ede60d1c301201a2',
  'E|Zaagphoric|2': 'ede60d1c301201a2',
  'E|Zaagphoric|3': 'ede60d1c301201a2',
  'E|Hard|0': '4cce2fdad594ac12',
  'E|Hard|1': '4cce2fdad594ac12',
  'E|Hard|2': '4cce2fdad594ac12',
  'E|Hard|3': '4cce2fdad594ac12',
  'E|Raw uptempo|0': '94c025ab8f1fca04',
  'E|Raw uptempo|1': '94c025ab8f1fca04',
  'E|Raw uptempo|2': '94c025ab8f1fca04',
  'E|Raw uptempo|3': '94c025ab8f1fca04',
  'E|Long zaag|0': '4cce2fdad594ac12',
  'E|Long zaag|1': '4cce2fdad594ac12',
  'E|Long zaag|2': '4cce2fdad594ac12',
  'E|Long zaag|3': '4cce2fdad594ac12',
  'E|Frenchcore|0': '94c025ab8f1fca04',
  'E|Frenchcore|1': '94c025ab8f1fca04',
  'E|Frenchcore|2': '94c025ab8f1fca04',
  'E|Frenchcore|3': '94c025ab8f1fca04',
  'E|Hardstyle|0': 'ede60d1c301201a2',
  'E|Hardstyle|1': 'ede60d1c301201a2',
  'E|Hardstyle|2': 'ede60d1c301201a2',
  'E|Hardstyle|3': 'ede60d1c301201a2',
  'E|Rawstyle|0': 'ebd6983fa5269ff8',
  'E|Rawstyle|1': 'ebd6983fa5269ff8',
  'E|Rawstyle|2': 'ebd6983fa5269ff8',
  'E|Rawstyle|3': 'ebd6983fa5269ff8',
  'E|Euphoric hardstyle|0': 'ede60d1c301201a2',
  'E|Euphoric hardstyle|1': 'ede60d1c301201a2',
  'E|Euphoric hardstyle|2': 'ede60d1c301201a2',
  'E|Euphoric hardstyle|3': 'ede60d1c301201a2',
  'E|Hardtekk|0': '13a938f978f12bc6',
  'E|Hardtekk|1': '13a938f978f12bc6',
  'E|Hardtekk|2': '13a938f978f12bc6',
  'E|Hardtekk|3': '13a938f978f12bc6',
  'E|Tekk bounce|0': '13a938f978f12bc6',
  'E|Tekk bounce|1': '13a938f978f12bc6',
  'E|Tekk bounce|2': '13a938f978f12bc6',
  'E|Tekk bounce|3': '13a938f978f12bc6',
  'E|Oldschool hardcore|0': '198de6990e8c8114',
  'E|Oldschool hardcore|1': '198de6990e8c8114',
  'E|Oldschool hardcore|2': '198de6990e8c8114',
  'E|Oldschool hardcore|3': '198de6990e8c8114',
  'E|Terror|0': 'ebd6983fa5269ff8',
  'E|Terror|1': 'ebd6983fa5269ff8',
  'E|Terror|2': 'ebd6983fa5269ff8',
  'E|Terror|3': 'ebd6983fa5269ff8',
  'E|Switch-up|0': '8ba8fe0c7469aada',
  'E|Switch-up|1': '8ba8fe0c7469aada',
  'E|Switch-up|2': '8ba8fe0c7469aada',
  'E|Switch-up|3': '8ba8fe0c7469aada',
  'E|Slowtempo|0': '2d4a1ff8e788cbf6',
  'E|Slowtempo|1': '2d4a1ff8e788cbf6',
  'E|Slowtempo|2': '2d4a1ff8e788cbf6',
  'E|Slowtempo|3': '2d4a1ff8e788cbf6',
  'E|Zaagahton|0': '4d3697c977d00556',
  'E|Zaagahton|1': '4d3697c977d00556',
  'E|Zaagahton|2': '4d3697c977d00556',
  'E|Zaagahton|3': '4d3697c977d00556',
  'E|Zaag bounce|0': '4d3697c977d00556',
  'E|Zaag bounce|1': '4d3697c977d00556',
  'E|Zaag bounce|2': '4d3697c977d00556',
  'E|Zaag bounce|3': '4d3697c977d00556',
  'E|Latin zaag|0': '99f376d551fdfc2a',
  'E|Latin zaag|1': '99f376d551fdfc2a',
  'E|Latin zaag|2': '99f376d551fdfc2a',
  'E|Latin zaag|3': '99f376d551fdfc2a',
  'E|Downtempo|0': '4d3697c977d00556',
  'E|Downtempo|1': '4d3697c977d00556',
  'E|Downtempo|2': '4d3697c977d00556',
  'E|Downtempo|3': '4d3697c977d00556',
  'E|Sped up|0': 'b633d339eaa6e0cc',
  'E|Sped up|1': 'b633d339eaa6e0cc',
  'E|Sped up|2': 'b633d339eaa6e0cc',
  'E|Sped up|3': 'b633d339eaa6e0cc',
  'E|Happy hardcore|0': 'b633d339eaa6e0cc',
  'E|Happy hardcore|1': 'b633d339eaa6e0cc',
  'E|Happy hardcore|2': 'b633d339eaa6e0cc',
  'E|Happy hardcore|3': 'b633d339eaa6e0cc',
  'E|Drops only|0': '4d3697c977d00556',
  'E|Drops only|1': '4d3697c977d00556',
  'E|Drops only|2': '4d3697c977d00556',
  'E|Drops only|3': '4d3697c977d00556',
  'R|Uptempo|0': '5a8d33666032a4ba',
  'R|Uptempo|1': '5a8d33666032a4ba',
  'R|Uptempo|2': '5a8d33666032a4ba',
  'R|Uptempo|3': '5a8d33666032a4ba',
  'R|Zaagphoric|0': '6db4ef09c7ae8f7e',
  'R|Zaagphoric|1': '6db4ef09c7ae8f7e',
  'R|Zaagphoric|2': '6db4ef09c7ae8f7e',
  'R|Zaagphoric|3': '6db4ef09c7ae8f7e',
  'R|Hard|0': '63ae24c09346ee71',
  'R|Hard|1': '63ae24c09346ee71',
  'R|Hard|2': '63ae24c09346ee71',
  'R|Hard|3': '63ae24c09346ee71',
  'R|Raw uptempo|0': 'f1d05ea1a254d86f',
  'R|Raw uptempo|1': 'f1d05ea1a254d86f',
  'R|Raw uptempo|2': 'f1d05ea1a254d86f',
  'R|Raw uptempo|3': 'f1d05ea1a254d86f',
  'R|Long zaag|0': '0afa37241294cca4',
  'R|Long zaag|1': '0afa37241294cca4',
  'R|Long zaag|2': '0afa37241294cca4',
  'R|Long zaag|3': '0afa37241294cca4',
  'R|Frenchcore|0': 'fe799716eca181ea',
  'R|Frenchcore|1': 'fe799716eca181ea',
  'R|Frenchcore|2': 'fe799716eca181ea',
  'R|Frenchcore|3': 'fe799716eca181ea',
  'R|Hardstyle|0': 'bbb8decd067e5434',
  'R|Hardstyle|1': 'bbb8decd067e5434',
  'R|Hardstyle|2': 'bbb8decd067e5434',
  'R|Hardstyle|3': 'bbb8decd067e5434',
  'R|Rawstyle|0': 'c7083a3491867b39',
  'R|Rawstyle|1': 'c7083a3491867b39',
  'R|Rawstyle|2': 'c7083a3491867b39',
  'R|Rawstyle|3': 'c7083a3491867b39',
  'R|Euphoric hardstyle|0': 'bbb8decd067e5434',
  'R|Euphoric hardstyle|1': 'bbb8decd067e5434',
  'R|Euphoric hardstyle|2': 'bbb8decd067e5434',
  'R|Euphoric hardstyle|3': 'bbb8decd067e5434',
  'R|Hardtekk|0': '1fa6408c675d25bd',
  'R|Hardtekk|1': '1fa6408c675d25bd',
  'R|Hardtekk|2': '1fa6408c675d25bd',
  'R|Hardtekk|3': '1fa6408c675d25bd',
  'R|Tekk bounce|0': '1fa6408c675d25bd',
  'R|Tekk bounce|1': '1fa6408c675d25bd',
  'R|Tekk bounce|2': '1fa6408c675d25bd',
  'R|Tekk bounce|3': '1fa6408c675d25bd',
  'R|Oldschool hardcore|0': 'c981532a3d8ba652',
  'R|Oldschool hardcore|1': 'c981532a3d8ba652',
  'R|Oldschool hardcore|2': 'c981532a3d8ba652',
  'R|Oldschool hardcore|3': 'c981532a3d8ba652',
  'R|Terror|0': 'c7083a3491867b39',
  'R|Terror|1': 'c7083a3491867b39',
  'R|Terror|2': 'c7083a3491867b39',
  'R|Terror|3': 'c7083a3491867b39',
  'R|Switch-up|0': '3aecdb42a649db71',
  'R|Switch-up|1': '3aecdb42a649db71',
  'R|Switch-up|2': '3aecdb42a649db71',
  'R|Switch-up|3': '3aecdb42a649db71',
  'R|Slowtempo|0': 'ead1dad637074fa8',
  'R|Slowtempo|1': 'ead1dad637074fa8',
  'R|Slowtempo|2': 'ead1dad637074fa8',
  'R|Slowtempo|3': 'ead1dad637074fa8',
  'R|Zaagahton|0': '9e97bd7b8b70a970',
  'R|Zaagahton|1': '9e97bd7b8b70a970',
  'R|Zaagahton|2': '9e97bd7b8b70a970',
  'R|Zaagahton|3': '9e97bd7b8b70a970',
  'R|Zaag bounce|0': '9e97bd7b8b70a970',
  'R|Zaag bounce|1': '9e97bd7b8b70a970',
  'R|Zaag bounce|2': '9e97bd7b8b70a970',
  'R|Zaag bounce|3': '9e97bd7b8b70a970',
  'R|Latin zaag|0': 'b65dcc6ab1233768',
  'R|Latin zaag|1': 'b65dcc6ab1233768',
  'R|Latin zaag|2': 'b65dcc6ab1233768',
  'R|Latin zaag|3': 'b65dcc6ab1233768',
  'R|Downtempo|0': '9e97bd7b8b70a970',
  'R|Downtempo|1': '9e97bd7b8b70a970',
  'R|Downtempo|2': '9e97bd7b8b70a970',
  'R|Downtempo|3': '9e97bd7b8b70a970',
  'R|Sped up|0': '4e9cd07ecf3d9f6a',
  'R|Sped up|1': '4e9cd07ecf3d9f6a',
  'R|Sped up|2': '4e9cd07ecf3d9f6a',
  'R|Sped up|3': '4e9cd07ecf3d9f6a',
  'R|Happy hardcore|0': '4e9cd07ecf3d9f6a',
  'R|Happy hardcore|1': '4e9cd07ecf3d9f6a',
  'R|Happy hardcore|2': '4e9cd07ecf3d9f6a',
  'R|Happy hardcore|3': '4e9cd07ecf3d9f6a',
  'R|Drops only|0': 'd57e3aa6b0ecf81a',
  'R|Drops only|1': 'd57e3aa6b0ecf81a',
  'R|Drops only|2': 'd57e3aa6b0ecf81a',
  'R|Drops only|3': 'd57e3aa6b0ecf81a',
};
