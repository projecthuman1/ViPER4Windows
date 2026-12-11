// Builds into drops: the first one fades in out of the quiet intro, a
// drop after a very quiet break gets the same soft entry, and middle
// drops vary (climbing notes, half-time) while the first and last roll.
//
// To print a fresh map of the first builds instead of checking it:
//   ZAAG_GOLDEN_UPDATE=1 flutter test test/zaag_build_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_golden_test.dart' show goldenSongs, goldenPlan;
import 'zaag_plan_checks.dart';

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
  'G|Uptempo|0': 'c37a45a261b7b29d',
  'G|Uptempo|1': 'c37a45a261b7b29d',
  'G|Uptempo|2': 'c37a45a261b7b29d',
  'G|Uptempo|3': 'c37a45a261b7b29d',
  'G|Zaagphoric|0': '3d19853b8654aa39',
  'G|Zaagphoric|1': '3d19853b8654aa39',
  'G|Zaagphoric|2': '3d19853b8654aa39',
  'G|Zaagphoric|3': '3d19853b8654aa39',
  'G|Hard|0': 'afefcd98f8bf6d3c',
  'G|Hard|1': 'afefcd98f8bf6d3c',
  'G|Hard|2': 'afefcd98f8bf6d3c',
  'G|Hard|3': 'afefcd98f8bf6d3c',
  'G|Raw uptempo|0': 'dc9eb1390201594c',
  'G|Raw uptempo|1': 'dc9eb1390201594c',
  'G|Raw uptempo|2': 'dc9eb1390201594c',
  'G|Raw uptempo|3': 'dc9eb1390201594c',
  'G|Frenchcore|0': 'f23fd5214567b3dd',
  'G|Frenchcore|1': 'f23fd5214567b3dd',
  'G|Frenchcore|2': 'f23fd5214567b3dd',
  'G|Frenchcore|3': 'f23fd5214567b3dd',
  'G|Hardstyle|0': '67ac7c22015840fc',
  'G|Hardstyle|1': '67ac7c22015840fc',
  'G|Hardstyle|2': '67ac7c22015840fc',
  'G|Hardstyle|3': '67ac7c22015840fc',
  'G|Rawstyle|0': 'f7db8449cec8414e',
  'G|Rawstyle|1': 'f7db8449cec8414e',
  'G|Rawstyle|2': 'f7db8449cec8414e',
  'G|Rawstyle|3': 'f7db8449cec8414e',
  'G|Euphoric hardstyle|0': '67ac7c22015840fc',
  'G|Euphoric hardstyle|1': '67ac7c22015840fc',
  'G|Euphoric hardstyle|2': '67ac7c22015840fc',
  'G|Euphoric hardstyle|3': '67ac7c22015840fc',
  'G|Hardtekk|0': 'd61e084a161fb774',
  'G|Hardtekk|1': 'd61e084a161fb774',
  'G|Hardtekk|2': 'd61e084a161fb774',
  'G|Hardtekk|3': 'd61e084a161fb774',
  'G|Tekk bounce|0': 'd61e084a161fb774',
  'G|Tekk bounce|1': 'd61e084a161fb774',
  'G|Tekk bounce|2': 'd61e084a161fb774',
  'G|Tekk bounce|3': 'd61e084a161fb774',
  'G|Oldschool hardcore|0': 'd61e084a161fb774',
  'G|Oldschool hardcore|1': 'd61e084a161fb774',
  'G|Oldschool hardcore|2': 'd61e084a161fb774',
  'G|Oldschool hardcore|3': 'd61e084a161fb774',
  'G|Terror|0': 'f7db8449cec8414e',
  'G|Terror|1': 'f7db8449cec8414e',
  'G|Terror|2': 'f7db8449cec8414e',
  'G|Terror|3': 'f7db8449cec8414e',
  'G|Switch-up|0': 'f6023c6fcaa86a84',
  'G|Switch-up|1': 'f6023c6fcaa86a84',
  'G|Switch-up|2': 'f6023c6fcaa86a84',
  'G|Switch-up|3': 'f6023c6fcaa86a84',
  'G|Slowtempo|0': '253aaf8d2ca116f0',
  'G|Slowtempo|1': '253aaf8d2ca116f0',
  'G|Slowtempo|2': '253aaf8d2ca116f0',
  'G|Slowtempo|3': '253aaf8d2ca116f0',
  'G|Zaagahton|0': 'c3eb6480dfe01168',
  'G|Zaagahton|1': 'c3eb6480dfe01168',
  'G|Zaagahton|2': 'c3eb6480dfe01168',
  'G|Zaagahton|3': 'c3eb6480dfe01168',
  'G|Zaag bounce|0': 'c3eb6480dfe01168',
  'G|Zaag bounce|1': 'c3eb6480dfe01168',
  'G|Zaag bounce|2': 'c3eb6480dfe01168',
  'G|Zaag bounce|3': 'c3eb6480dfe01168',
  'G|Downtempo|0': 'c3eb6480dfe01168',
  'G|Downtempo|1': 'c3eb6480dfe01168',
  'G|Downtempo|2': 'c3eb6480dfe01168',
  'G|Downtempo|3': 'c3eb6480dfe01168',
  'G|Sped up|0': 'dfc7a20f58d9ffd8',
  'G|Sped up|1': 'dfc7a20f58d9ffd8',
  'G|Sped up|2': 'dfc7a20f58d9ffd8',
  'G|Sped up|3': 'dfc7a20f58d9ffd8',
  'G|Happy hardcore|0': 'dfc7a20f58d9ffd8',
  'G|Happy hardcore|1': 'dfc7a20f58d9ffd8',
  'G|Happy hardcore|2': 'dfc7a20f58d9ffd8',
  'G|Happy hardcore|3': 'dfc7a20f58d9ffd8',
  'G|Drops only|0': '46d13ae68b4b39a1',
  'G|Drops only|1': '46d13ae68b4b39a1',
  'G|Drops only|2': '46d13ae68b4b39a1',
  'G|Drops only|3': '46d13ae68b4b39a1',
  'E|Uptempo|0': 'ae51f64be6c37d58',
  'E|Uptempo|1': 'ae51f64be6c37d58',
  'E|Uptempo|2': 'ae51f64be6c37d58',
  'E|Uptempo|3': 'ae51f64be6c37d58',
  'E|Zaagphoric|0': 'ba3ecbbce78dabf4',
  'E|Zaagphoric|1': 'ba3ecbbce78dabf4',
  'E|Zaagphoric|2': 'ba3ecbbce78dabf4',
  'E|Zaagphoric|3': 'ba3ecbbce78dabf4',
  'E|Hard|0': 'f41bd66f6ac79d74',
  'E|Hard|1': 'f41bd66f6ac79d74',
  'E|Hard|2': 'f41bd66f6ac79d74',
  'E|Hard|3': 'f41bd66f6ac79d74',
  'E|Raw uptempo|0': 'ca0c2d00bc727cb8',
  'E|Raw uptempo|1': 'ca0c2d00bc727cb8',
  'E|Raw uptempo|2': 'ca0c2d00bc727cb8',
  'E|Raw uptempo|3': 'ca0c2d00bc727cb8',
  'E|Frenchcore|0': 'ca0c2d00bc727cb8',
  'E|Frenchcore|1': 'ca0c2d00bc727cb8',
  'E|Frenchcore|2': 'ca0c2d00bc727cb8',
  'E|Frenchcore|3': 'ca0c2d00bc727cb8',
  'E|Hardstyle|0': 'ba3ecbbce78dabf4',
  'E|Hardstyle|1': 'ba3ecbbce78dabf4',
  'E|Hardstyle|2': 'ba3ecbbce78dabf4',
  'E|Hardstyle|3': 'ba3ecbbce78dabf4',
  'E|Rawstyle|0': 'a13c4b51b2ed5244',
  'E|Rawstyle|1': 'a13c4b51b2ed5244',
  'E|Rawstyle|2': 'a13c4b51b2ed5244',
  'E|Rawstyle|3': 'a13c4b51b2ed5244',
  'E|Euphoric hardstyle|0': 'ba3ecbbce78dabf4',
  'E|Euphoric hardstyle|1': 'ba3ecbbce78dabf4',
  'E|Euphoric hardstyle|2': 'ba3ecbbce78dabf4',
  'E|Euphoric hardstyle|3': 'ba3ecbbce78dabf4',
  'E|Hardtekk|0': 'af6bca9d620fb9c4',
  'E|Hardtekk|1': 'af6bca9d620fb9c4',
  'E|Hardtekk|2': 'af6bca9d620fb9c4',
  'E|Hardtekk|3': 'af6bca9d620fb9c4',
  'E|Tekk bounce|0': 'af6bca9d620fb9c4',
  'E|Tekk bounce|1': 'af6bca9d620fb9c4',
  'E|Tekk bounce|2': 'af6bca9d620fb9c4',
  'E|Tekk bounce|3': 'af6bca9d620fb9c4',
  'E|Oldschool hardcore|0': 'af6bca9d620fb9c4',
  'E|Oldschool hardcore|1': 'af6bca9d620fb9c4',
  'E|Oldschool hardcore|2': 'af6bca9d620fb9c4',
  'E|Oldschool hardcore|3': 'af6bca9d620fb9c4',
  'E|Terror|0': 'a13c4b51b2ed5244',
  'E|Terror|1': 'a13c4b51b2ed5244',
  'E|Terror|2': 'a13c4b51b2ed5244',
  'E|Terror|3': 'a13c4b51b2ed5244',
  'E|Switch-up|0': '348b757dc4b520cc',
  'E|Switch-up|1': '348b757dc4b520cc',
  'E|Switch-up|2': '348b757dc4b520cc',
  'E|Switch-up|3': '348b757dc4b520cc',
  'E|Slowtempo|0': 'd408532a8d475840',
  'E|Slowtempo|1': 'd408532a8d475840',
  'E|Slowtempo|2': 'd408532a8d475840',
  'E|Slowtempo|3': 'd408532a8d475840',
  'E|Zaagahton|0': 'bd9178807e239ca8',
  'E|Zaagahton|1': 'bd9178807e239ca8',
  'E|Zaagahton|2': 'bd9178807e239ca8',
  'E|Zaagahton|3': 'bd9178807e239ca8',
  'E|Zaag bounce|0': 'bd9178807e239ca8',
  'E|Zaag bounce|1': 'bd9178807e239ca8',
  'E|Zaag bounce|2': 'bd9178807e239ca8',
  'E|Zaag bounce|3': 'bd9178807e239ca8',
  'E|Downtempo|0': 'bd9178807e239ca8',
  'E|Downtempo|1': 'bd9178807e239ca8',
  'E|Downtempo|2': 'bd9178807e239ca8',
  'E|Downtempo|3': 'bd9178807e239ca8',
  'E|Sped up|0': 'ae51f64be6c37d58',
  'E|Sped up|1': 'ae51f64be6c37d58',
  'E|Sped up|2': 'ae51f64be6c37d58',
  'E|Sped up|3': 'ae51f64be6c37d58',
  'E|Happy hardcore|0': 'ae51f64be6c37d58',
  'E|Happy hardcore|1': 'ae51f64be6c37d58',
  'E|Happy hardcore|2': 'ae51f64be6c37d58',
  'E|Happy hardcore|3': 'ae51f64be6c37d58',
  'E|Drops only|0': 'bd9178807e239ca8',
  'E|Drops only|1': 'bd9178807e239ca8',
  'E|Drops only|2': 'bd9178807e239ca8',
  'E|Drops only|3': 'bd9178807e239ca8',
  'R|Uptempo|0': 'c0594658875a66a3',
  'R|Uptempo|1': 'c0594658875a66a3',
  'R|Uptempo|2': 'c0594658875a66a3',
  'R|Uptempo|3': 'c0594658875a66a3',
  'R|Zaagphoric|0': 'a8177a5305c1a9f7',
  'R|Zaagphoric|1': 'a8177a5305c1a9f7',
  'R|Zaagphoric|2': 'a8177a5305c1a9f7',
  'R|Zaagphoric|3': 'a8177a5305c1a9f7',
  'R|Hard|0': '86ae29d96b749525',
  'R|Hard|1': '86ae29d96b749525',
  'R|Hard|2': '86ae29d96b749525',
  'R|Hard|3': '86ae29d96b749525',
  'R|Raw uptempo|0': 'efb35d174b574b49',
  'R|Raw uptempo|1': 'efb35d174b574b49',
  'R|Raw uptempo|2': 'efb35d174b574b49',
  'R|Raw uptempo|3': 'efb35d174b574b49',
  'R|Frenchcore|0': '72ee0874ecc4ec8b',
  'R|Frenchcore|1': '72ee0874ecc4ec8b',
  'R|Frenchcore|2': '72ee0874ecc4ec8b',
  'R|Frenchcore|3': '72ee0874ecc4ec8b',
  'R|Hardstyle|0': 'f1bc2157ac17079d',
  'R|Hardstyle|1': 'f1bc2157ac17079d',
  'R|Hardstyle|2': 'f1bc2157ac17079d',
  'R|Hardstyle|3': 'f1bc2157ac17079d',
  'R|Rawstyle|0': '90ecd829d59dc8e2',
  'R|Rawstyle|1': '90ecd829d59dc8e2',
  'R|Rawstyle|2': '90ecd829d59dc8e2',
  'R|Rawstyle|3': '90ecd829d59dc8e2',
  'R|Euphoric hardstyle|0': 'f1bc2157ac17079d',
  'R|Euphoric hardstyle|1': 'f1bc2157ac17079d',
  'R|Euphoric hardstyle|2': 'f1bc2157ac17079d',
  'R|Euphoric hardstyle|3': 'f1bc2157ac17079d',
  'R|Hardtekk|0': '22d0ae56066d4b89',
  'R|Hardtekk|1': '22d0ae56066d4b89',
  'R|Hardtekk|2': '22d0ae56066d4b89',
  'R|Hardtekk|3': '22d0ae56066d4b89',
  'R|Tekk bounce|0': '22d0ae56066d4b89',
  'R|Tekk bounce|1': '22d0ae56066d4b89',
  'R|Tekk bounce|2': '22d0ae56066d4b89',
  'R|Tekk bounce|3': '22d0ae56066d4b89',
  'R|Oldschool hardcore|0': '22d0ae56066d4b89',
  'R|Oldschool hardcore|1': '22d0ae56066d4b89',
  'R|Oldschool hardcore|2': '22d0ae56066d4b89',
  'R|Oldschool hardcore|3': '22d0ae56066d4b89',
  'R|Terror|0': '90ecd829d59dc8e2',
  'R|Terror|1': '90ecd829d59dc8e2',
  'R|Terror|2': '90ecd829d59dc8e2',
  'R|Terror|3': '90ecd829d59dc8e2',
  'R|Switch-up|0': 'c49e970e05a9da48',
  'R|Switch-up|1': 'c49e970e05a9da48',
  'R|Switch-up|2': 'c49e970e05a9da48',
  'R|Switch-up|3': 'c49e970e05a9da48',
  'R|Slowtempo|0': '030ca5ec91e8090d',
  'R|Slowtempo|1': '030ca5ec91e8090d',
  'R|Slowtempo|2': '030ca5ec91e8090d',
  'R|Slowtempo|3': '030ca5ec91e8090d',
  'R|Zaagahton|0': '9d797bd26edd7071',
  'R|Zaagahton|1': '9d797bd26edd7071',
  'R|Zaagahton|2': '9d797bd26edd7071',
  'R|Zaagahton|3': '9d797bd26edd7071',
  'R|Zaag bounce|0': '9d797bd26edd7071',
  'R|Zaag bounce|1': '9d797bd26edd7071',
  'R|Zaag bounce|2': '9d797bd26edd7071',
  'R|Zaag bounce|3': '9d797bd26edd7071',
  'R|Downtempo|0': '9d797bd26edd7071',
  'R|Downtempo|1': '9d797bd26edd7071',
  'R|Downtempo|2': '9d797bd26edd7071',
  'R|Downtempo|3': '9d797bd26edd7071',
  'R|Sped up|0': '864c6cbf35300765',
  'R|Sped up|1': '864c6cbf35300765',
  'R|Sped up|2': '864c6cbf35300765',
  'R|Sped up|3': '864c6cbf35300765',
  'R|Happy hardcore|0': '864c6cbf35300765',
  'R|Happy hardcore|1': '864c6cbf35300765',
  'R|Happy hardcore|2': '864c6cbf35300765',
  'R|Happy hardcore|3': '864c6cbf35300765',
  'R|Drops only|0': 'a4998dc0f173989b',
  'R|Drops only|1': 'a4998dc0f173989b',
  'R|Drops only|2': 'a4998dc0f173989b',
  'R|Drops only|3': 'a4998dc0f173989b',
};
