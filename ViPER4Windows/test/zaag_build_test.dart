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
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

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
          for (var t = 0; t <= 3; t++)
            '${s.key}|${p.name}|$t': fnv64(
              firstBuildKey(goldenPlan(s.value, p, t)),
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
        final p = planKicks(a, 1, preset(name), take: take);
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
              // The gap's silence (up to the drop or its pickups).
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
    final p = planKicks(a, 1, preset('Uptempo'));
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
    // Recorded at c69a5ea (before builds moved onto the bar grid).
    expect(fnv64(key), 'c2b092f894f9e272');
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
  'G|Uptempo|0': 'ca3a9a38c076ce89',
  'G|Uptempo|1': 'ca3a9a38c076ce89',
  'G|Uptempo|2': 'ca3a9a38c076ce89',
  'G|Uptempo|3': 'ca3a9a38c076ce89',
  'G|Zaagphoric|0': '9a2b755402aac1f9',
  'G|Zaagphoric|1': '9a2b755402aac1f9',
  'G|Zaagphoric|2': '9a2b755402aac1f9',
  'G|Zaagphoric|3': '9a2b755402aac1f9',
  'G|Hard|0': 'bebec15be17ffab4',
  'G|Hard|1': 'bebec15be17ffab4',
  'G|Hard|2': 'bebec15be17ffab4',
  'G|Hard|3': 'bebec15be17ffab4',
  'G|Raw uptempo|0': '84507ee181d9f130',
  'G|Raw uptempo|1': '84507ee181d9f130',
  'G|Raw uptempo|2': '84507ee181d9f130',
  'G|Raw uptempo|3': '84507ee181d9f130',
  'G|Frenchcore|0': '60ea9c9a33f75f2d',
  'G|Frenchcore|1': '60ea9c9a33f75f2d',
  'G|Frenchcore|2': '60ea9c9a33f75f2d',
  'G|Frenchcore|3': '60ea9c9a33f75f2d',
  'G|Hardstyle|0': '4a64ba652bd6961d',
  'G|Hardstyle|1': '4a64ba652bd6961d',
  'G|Hardstyle|2': '4a64ba652bd6961d',
  'G|Hardstyle|3': '4a64ba652bd6961d',
  'G|Rawstyle|0': 'a0458e7a15413059',
  'G|Rawstyle|1': 'a0458e7a15413059',
  'G|Rawstyle|2': 'a0458e7a15413059',
  'G|Rawstyle|3': 'a0458e7a15413059',
  'G|Euphoric hardstyle|0': '4a64ba652bd6961d',
  'G|Euphoric hardstyle|1': '4a64ba652bd6961d',
  'G|Euphoric hardstyle|2': '4a64ba652bd6961d',
  'G|Euphoric hardstyle|3': '4a64ba652bd6961d',
  'G|Hardtekk|0': '93ff69c9b0d32a5f',
  'G|Hardtekk|1': '93ff69c9b0d32a5f',
  'G|Hardtekk|2': '93ff69c9b0d32a5f',
  'G|Hardtekk|3': '93ff69c9b0d32a5f',
  'G|Tekk bounce|0': '93ff69c9b0d32a5f',
  'G|Tekk bounce|1': '93ff69c9b0d32a5f',
  'G|Tekk bounce|2': '93ff69c9b0d32a5f',
  'G|Tekk bounce|3': '93ff69c9b0d32a5f',
  'G|Oldschool hardcore|0': '93ff69c9b0d32a5f',
  'G|Oldschool hardcore|1': '93ff69c9b0d32a5f',
  'G|Oldschool hardcore|2': '93ff69c9b0d32a5f',
  'G|Oldschool hardcore|3': '93ff69c9b0d32a5f',
  'G|Terror|0': 'a0458e7a15413059',
  'G|Terror|1': 'a0458e7a15413059',
  'G|Terror|2': 'a0458e7a15413059',
  'G|Terror|3': 'a0458e7a15413059',
  'G|Switch-up|0': '035b8761d5838571',
  'G|Switch-up|1': '035b8761d5838571',
  'G|Switch-up|2': '035b8761d5838571',
  'G|Switch-up|3': '035b8761d5838571',
  'G|Slowtempo|0': 'd3d350e1aa214a61',
  'G|Slowtempo|1': 'd3d350e1aa214a61',
  'G|Slowtempo|2': 'd3d350e1aa214a61',
  'G|Slowtempo|3': 'd3d350e1aa214a61',
  'G|Zaagahton|0': '36e45e419f148f21',
  'G|Zaagahton|1': '36e45e419f148f21',
  'G|Zaagahton|2': '36e45e419f148f21',
  'G|Zaagahton|3': '36e45e419f148f21',
  'G|Zaag bounce|0': '36e45e419f148f21',
  'G|Zaag bounce|1': '36e45e419f148f21',
  'G|Zaag bounce|2': '36e45e419f148f21',
  'G|Zaag bounce|3': '36e45e419f148f21',
  'G|Latin zaag|0': '4fa5e36dd2163b4e',
  'G|Latin zaag|1': '4fa5e36dd2163b4e',
  'G|Latin zaag|2': '4fa5e36dd2163b4e',
  'G|Latin zaag|3': '4fa5e36dd2163b4e',
  'G|Downtempo|0': '36e45e419f148f21',
  'G|Downtempo|1': '36e45e419f148f21',
  'G|Downtempo|2': '36e45e419f148f21',
  'G|Downtempo|3': '36e45e419f148f21',
  'G|Sped up|0': '7017dcfa2518cfe7',
  'G|Sped up|1': '7017dcfa2518cfe7',
  'G|Sped up|2': '7017dcfa2518cfe7',
  'G|Sped up|3': '7017dcfa2518cfe7',
  'G|Happy hardcore|0': '7017dcfa2518cfe7',
  'G|Happy hardcore|1': '7017dcfa2518cfe7',
  'G|Happy hardcore|2': '7017dcfa2518cfe7',
  'G|Happy hardcore|3': '7017dcfa2518cfe7',
  'G|Drops only|0': '8afd6c387b90a71d',
  'G|Drops only|1': '8afd6c387b90a71d',
  'G|Drops only|2': '8afd6c387b90a71d',
  'G|Drops only|3': '8afd6c387b90a71d',
  'E|Uptempo|0': '7ed5ac9f991e9f33',
  'E|Uptempo|1': '7ed5ac9f991e9f33',
  'E|Uptempo|2': '7ed5ac9f991e9f33',
  'E|Uptempo|3': '7ed5ac9f991e9f33',
  'E|Zaagphoric|0': 'ac8ecd21e49a42c7',
  'E|Zaagphoric|1': 'ac8ecd21e49a42c7',
  'E|Zaagphoric|2': 'ac8ecd21e49a42c7',
  'E|Zaagphoric|3': 'ac8ecd21e49a42c7',
  'E|Hard|0': 'ff84d74e101648d7',
  'E|Hard|1': 'ff84d74e101648d7',
  'E|Hard|2': 'ff84d74e101648d7',
  'E|Hard|3': 'ff84d74e101648d7',
  'E|Raw uptempo|0': '6beaded8242fb437',
  'E|Raw uptempo|1': '6beaded8242fb437',
  'E|Raw uptempo|2': '6beaded8242fb437',
  'E|Raw uptempo|3': '6beaded8242fb437',
  'E|Frenchcore|0': '6beaded8242fb437',
  'E|Frenchcore|1': '6beaded8242fb437',
  'E|Frenchcore|2': '6beaded8242fb437',
  'E|Frenchcore|3': '6beaded8242fb437',
  'E|Hardstyle|0': 'ac8ecd21e49a42c7',
  'E|Hardstyle|1': 'ac8ecd21e49a42c7',
  'E|Hardstyle|2': 'ac8ecd21e49a42c7',
  'E|Hardstyle|3': 'ac8ecd21e49a42c7',
  'E|Rawstyle|0': '7260db80bc86fe43',
  'E|Rawstyle|1': '7260db80bc86fe43',
  'E|Rawstyle|2': '7260db80bc86fe43',
  'E|Rawstyle|3': '7260db80bc86fe43',
  'E|Euphoric hardstyle|0': 'ac8ecd21e49a42c7',
  'E|Euphoric hardstyle|1': 'ac8ecd21e49a42c7',
  'E|Euphoric hardstyle|2': 'ac8ecd21e49a42c7',
  'E|Euphoric hardstyle|3': 'ac8ecd21e49a42c7',
  'E|Hardtekk|0': 'f3de3a3fc63ded37',
  'E|Hardtekk|1': 'f3de3a3fc63ded37',
  'E|Hardtekk|2': 'f3de3a3fc63ded37',
  'E|Hardtekk|3': 'f3de3a3fc63ded37',
  'E|Tekk bounce|0': 'f3de3a3fc63ded37',
  'E|Tekk bounce|1': 'f3de3a3fc63ded37',
  'E|Tekk bounce|2': 'f3de3a3fc63ded37',
  'E|Tekk bounce|3': 'f3de3a3fc63ded37',
  'E|Oldschool hardcore|0': 'f3de3a3fc63ded37',
  'E|Oldschool hardcore|1': 'f3de3a3fc63ded37',
  'E|Oldschool hardcore|2': 'f3de3a3fc63ded37',
  'E|Oldschool hardcore|3': 'f3de3a3fc63ded37',
  'E|Terror|0': '7260db80bc86fe43',
  'E|Terror|1': '7260db80bc86fe43',
  'E|Terror|2': '7260db80bc86fe43',
  'E|Terror|3': '7260db80bc86fe43',
  'E|Switch-up|0': 'dedf45a864b17b87',
  'E|Switch-up|1': 'dedf45a864b17b87',
  'E|Switch-up|2': 'dedf45a864b17b87',
  'E|Switch-up|3': 'dedf45a864b17b87',
  'E|Slowtempo|0': 'e42140aedd025f27',
  'E|Slowtempo|1': 'e42140aedd025f27',
  'E|Slowtempo|2': 'e42140aedd025f27',
  'E|Slowtempo|3': 'e42140aedd025f27',
  'E|Zaagahton|0': '3731830cc81dd68b',
  'E|Zaagahton|1': '3731830cc81dd68b',
  'E|Zaagahton|2': '3731830cc81dd68b',
  'E|Zaagahton|3': '3731830cc81dd68b',
  'E|Zaag bounce|0': '3731830cc81dd68b',
  'E|Zaag bounce|1': '3731830cc81dd68b',
  'E|Zaag bounce|2': '3731830cc81dd68b',
  'E|Zaag bounce|3': '3731830cc81dd68b',
  'E|Latin zaag|0': '99f376d551fdfc2a',
  'E|Latin zaag|1': '99f376d551fdfc2a',
  'E|Latin zaag|2': '99f376d551fdfc2a',
  'E|Latin zaag|3': '99f376d551fdfc2a',
  'E|Downtempo|0': '3731830cc81dd68b',
  'E|Downtempo|1': '3731830cc81dd68b',
  'E|Downtempo|2': '3731830cc81dd68b',
  'E|Downtempo|3': '3731830cc81dd68b',
  'E|Sped up|0': '7ed5ac9f991e9f33',
  'E|Sped up|1': '7ed5ac9f991e9f33',
  'E|Sped up|2': '7ed5ac9f991e9f33',
  'E|Sped up|3': '7ed5ac9f991e9f33',
  'E|Happy hardcore|0': '7ed5ac9f991e9f33',
  'E|Happy hardcore|1': '7ed5ac9f991e9f33',
  'E|Happy hardcore|2': '7ed5ac9f991e9f33',
  'E|Happy hardcore|3': '7ed5ac9f991e9f33',
  'E|Drops only|0': '3731830cc81dd68b',
  'E|Drops only|1': '3731830cc81dd68b',
  'E|Drops only|2': '3731830cc81dd68b',
  'E|Drops only|3': '3731830cc81dd68b',
  'R|Uptempo|0': '1d68cdd678902de9',
  'R|Uptempo|1': '1d68cdd678902de9',
  'R|Uptempo|2': '1d68cdd678902de9',
  'R|Uptempo|3': '1d68cdd678902de9',
  'R|Zaagphoric|0': '9e75d097e6db2ea7',
  'R|Zaagphoric|1': '9e75d097e6db2ea7',
  'R|Zaagphoric|2': '9e75d097e6db2ea7',
  'R|Zaagphoric|3': '9e75d097e6db2ea7',
  'R|Hard|0': 'c6beb73efba062f5',
  'R|Hard|1': 'c6beb73efba062f5',
  'R|Hard|2': 'c6beb73efba062f5',
  'R|Hard|3': 'c6beb73efba062f5',
  'R|Raw uptempo|0': '5b7c20b916f44505',
  'R|Raw uptempo|1': '5b7c20b916f44505',
  'R|Raw uptempo|2': '5b7c20b916f44505',
  'R|Raw uptempo|3': '5b7c20b916f44505',
  'R|Frenchcore|0': '14cb834655b41645',
  'R|Frenchcore|1': '14cb834655b41645',
  'R|Frenchcore|2': '14cb834655b41645',
  'R|Frenchcore|3': '14cb834655b41645',
  'R|Hardstyle|0': '45cbb3b4aa175f47',
  'R|Hardstyle|1': '45cbb3b4aa175f47',
  'R|Hardstyle|2': '45cbb3b4aa175f47',
  'R|Hardstyle|3': '45cbb3b4aa175f47',
  'R|Rawstyle|0': 'e8b4887df4d7f84a',
  'R|Rawstyle|1': 'e8b4887df4d7f84a',
  'R|Rawstyle|2': 'e8b4887df4d7f84a',
  'R|Rawstyle|3': 'e8b4887df4d7f84a',
  'R|Euphoric hardstyle|0': '45cbb3b4aa175f47',
  'R|Euphoric hardstyle|1': '45cbb3b4aa175f47',
  'R|Euphoric hardstyle|2': '45cbb3b4aa175f47',
  'R|Euphoric hardstyle|3': '45cbb3b4aa175f47',
  'R|Hardtekk|0': '62e7126152f4a625',
  'R|Hardtekk|1': '62e7126152f4a625',
  'R|Hardtekk|2': '62e7126152f4a625',
  'R|Hardtekk|3': '62e7126152f4a625',
  'R|Tekk bounce|0': '62e7126152f4a625',
  'R|Tekk bounce|1': '62e7126152f4a625',
  'R|Tekk bounce|2': '62e7126152f4a625',
  'R|Tekk bounce|3': '62e7126152f4a625',
  'R|Oldschool hardcore|0': '62e7126152f4a625',
  'R|Oldschool hardcore|1': '62e7126152f4a625',
  'R|Oldschool hardcore|2': '62e7126152f4a625',
  'R|Oldschool hardcore|3': '62e7126152f4a625',
  'R|Terror|0': 'e8b4887df4d7f84a',
  'R|Terror|1': 'e8b4887df4d7f84a',
  'R|Terror|2': 'e8b4887df4d7f84a',
  'R|Terror|3': 'e8b4887df4d7f84a',
  'R|Switch-up|0': 'b452e329630594be',
  'R|Switch-up|1': 'b452e329630594be',
  'R|Switch-up|2': 'b452e329630594be',
  'R|Switch-up|3': 'b452e329630594be',
  'R|Slowtempo|0': 'e177a1b69e1bfb63',
  'R|Slowtempo|1': 'e177a1b69e1bfb63',
  'R|Slowtempo|2': 'e177a1b69e1bfb63',
  'R|Slowtempo|3': 'e177a1b69e1bfb63',
  'R|Zaagahton|0': '1923b5e650589ffb',
  'R|Zaagahton|1': '1923b5e650589ffb',
  'R|Zaagahton|2': '1923b5e650589ffb',
  'R|Zaagahton|3': '1923b5e650589ffb',
  'R|Zaag bounce|0': '1923b5e650589ffb',
  'R|Zaag bounce|1': '1923b5e650589ffb',
  'R|Zaag bounce|2': '1923b5e650589ffb',
  'R|Zaag bounce|3': '1923b5e650589ffb',
  'R|Latin zaag|0': 'b65dcc6ab1233768',
  'R|Latin zaag|1': 'b65dcc6ab1233768',
  'R|Latin zaag|2': 'b65dcc6ab1233768',
  'R|Latin zaag|3': 'b65dcc6ab1233768',
  'R|Downtempo|0': '1923b5e650589ffb',
  'R|Downtempo|1': '1923b5e650589ffb',
  'R|Downtempo|2': '1923b5e650589ffb',
  'R|Downtempo|3': '1923b5e650589ffb',
  'R|Sped up|0': 'e6c9c1bfc0cb446d',
  'R|Sped up|1': 'e6c9c1bfc0cb446d',
  'R|Sped up|2': 'e6c9c1bfc0cb446d',
  'R|Sped up|3': 'e6c9c1bfc0cb446d',
  'R|Happy hardcore|0': 'e6c9c1bfc0cb446d',
  'R|Happy hardcore|1': 'e6c9c1bfc0cb446d',
  'R|Happy hardcore|2': 'e6c9c1bfc0cb446d',
  'R|Happy hardcore|3': 'e6c9c1bfc0cb446d',
  'R|Drops only|0': '1696fe9b22e24fff',
  'R|Drops only|1': '1696fe9b22e24fff',
  'R|Drops only|2': '1696fe9b22e24fff',
  'R|Drops only|3': '1696fe9b22e24fff',
};
