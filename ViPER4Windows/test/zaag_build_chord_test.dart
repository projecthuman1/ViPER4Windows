import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

void main() {
  // Claim it's case: the song sits on G for bars and moves up a semitone
  // (G#) for others; the drops often start on G#. Build kicks before a drop
  // must not play G# over a G bar (they rubbed against the song's bass).
  // (The per-plan check is [expectNoRub]: the last kick beat before the
  // drop leads into its note.)
  test('build kicks never rub against the bar they sound in', () {
    const n = 96;
    const beat = 60 / 128;
    final beats = [for (var i = 0; i < n * 4 + 1; i++) i * beat];
    final a = Analysis(
      bpm: 128,
      beats: beats,
      downbeat: 0,
      key: const SongKey(7, false, 0.6),
      barDb: [for (var b = 0; b < n; b++) b % 24 < 8 ? -20.0 : -10.0],
      duration: beats.last,
      barRoots: [for (var b = 0; b < n; b++) b % 4 == 0 ? 8 : 7],
    );
    var checked = 0;
    for (final name in ['Terror', 'Switch-up', 'Hardstyle', 'Uptempo']) {
      final o = ZaagOptions();
      zaagPresets.firstWhere((p) => p.name == name).apply(o);
      // Off: the structure stays the planner's own on every take.
      o.randomize = Randomize.off;
      for (var t = 1; t <= 6; t++) {
        final mix = o.switchUp ? switchUpStyles(o, t) : <ZaagOptions>[];
        final plan = planKicks(a, 1, o, mix: mix, take: t);
        checked += expectNoRub(plan, a, '$name take $t');
      }
    }
    expect(checked, greaterThan(100));
  });

  // Four drops: the middle ones build with climbing notes or half-time.
  test('middle-drop builds don\'t rub either', () {
    const beat = 60 / 128;
    final barDb = [
      ...List.filled(8, -30.0),
      for (var d = 0; d < 4; d++) ...[
        ...List.filled(16, -10.0),
        ...List.filled(8, -20.0),
      ],
    ];
    final n = barDb.length;
    final beats = [for (var i = 0; i < n * 4 + 1; i++) i * beat];
    final a = Analysis(
      bpm: 128,
      beats: beats,
      downbeat: 0,
      key: const SongKey(7, false, 0.6),
      barDb: barDb,
      duration: beats.last,
      barRoots: [for (var b = 0; b < n; b++) b % 4 == 0 ? 8 : 7],
    );
    final o = ZaagOptions();
    zaagPresets.firstWhere((p) => p.name == 'Uptempo').apply(o);
    o.randomize = Randomize.off;
    final kinds = <BuildStyle>{};
    var checked = 0;
    for (var t = 1; t <= 6; t++) {
      final plan = planKicks(a, 1, o, take: t);
      kinds.addAll(plan.buildKinds);
      checked += expectNoRub(plan, a, 'take $t');
    }
    expect(kinds, containsAll([BuildStyle.climb, BuildStyle.halfTime]));
    expect(checked, greaterThan(100));
  });
  // The same song read with unsure chords (root sureness 0.1) over a
  // steady bass on G and G# (the analysis cut the chords' sureness where
  // they disagree with the bass): the kicks play the bass, and the last
  // kick beat before a drop keeps it until the final 8th, as over a sure
  // chord (a whole beat of the drop's G# 16ths over a steady G bass rubs).
  test(
    'the last kick beat keeps a steady bass\'s note until the final 8th',
    () {
      const n = 96;
      const beat = 60 / 128;
      final beats = [for (var i = 0; i < n * 4 + 1; i++) i * beat];
      final roots = [for (var b = 0; b < n; b++) b % 4 == 0 ? 8 : 7];
      final a = Analysis(
        bpm: 128,
        beats: beats,
        downbeat: 0,
        key: const SongKey(7, false, 0.6),
        barDb: [for (var b = 0; b < n; b++) b % 24 < 8 ? -20.0 : -10.0],
        duration: beats.last,
        barRoots: roots,
        barRootConf: List.filled(n, 0.1),
        barKeyConf: List.filled(n, 1),
        // G1 49.0 Hz, G#1 51.9 Hz.
        barBassHz: [for (final r in roots) r == 8 ? 51.91 : 49.0],
        barBassStable: List.filled(n, 0.9),
      );
      var checked = 0, lastBeat = 0;
      // (Most builds stop for a gap before the drop; with the dice on, some
      // roll on into it.)
      for (final preset in zaagPresets) {
        final o = ZaagOptions();
        preset.apply(o);
        o.randomize = Randomize.lots;
        final name = preset.name;
        for (var t = 0; t <= 8; t++) {
          final mix = o.switchUp ? switchUpStyles(o, t) : <ZaagOptions>[];
          final plan = planKicks(a, 1, o, mix: mix, take: t);
          for (final b in plan.builds) {
            for (final h in plan.hits) {
              // Up to the final 8th before the drop.
              if (h.t < b.start || h.t >= b.end - beat / 2 - 1e-6) continue;
              final bar = ((h.t - beats.first) / beat / 4 + 1e-6).floor();
              final bass = a.stableBassPc(bar)!;
              final note = (a.key.root + h.step) % 12;
              expect(
                const {1, 6, 11}.contains(((note - bass) % 12 + 12) % 12),
                isFalse,
                reason:
                    '$name take $t at ${h.t.toStringAsFixed(3)} (bar '
                    '$bar): ${h.step} over the bass $bass',
              );
              checked++;
              if (h.t >= b.end - beat - 1e-6) lastBeat++;
            }
          }
        }
      }
      expect(checked, greaterThan(100));
      expect(lastBeat, greaterThanOrEqualTo(5));
    },
  );

  // Claim it: A minor, two bars on A and two on G, a steady bass on each
  // (A1 55 Hz, G1 49 Hz), the drops on A after G bars.
  Analysis claimIt() {
    const n = 96;
    const beat = 60 / 128;
    final beats = [for (var i = 0; i < n * 4 + 1; i++) i * beat];
    final roots = [for (var b = 0; b < n; b++) b % 4 < 2 ? 9 : 7];
    return Analysis(
      bpm: 128,
      beats: beats,
      downbeat: 0,
      key: const SongKey(9, true, 0.8),
      barDb: [for (var b = 0; b < n; b++) b % 24 < 8 ? -20.0 : -10.0],
      duration: beats.last,
      barRoots: roots,
      barRootConf: List.filled(n, 1),
      barKeyConf: List.filled(n, 1),
      barKey: List.filled(n, keyCode(9, true)),
      barBassHz: [for (final r in roots) r == 9 ? 55.0 : 49.0],
      barBassStable: List.filled(n, 0.9),
    );
  }

  // The music's high-pass at [t] (the plan's filter ramps and sweeps).
  double hpAt(ZaagPlan p, double t) {
    var hz = 0.0;
    for (final f in p.filters) {
      if (f.lowPass || t < f.start || t >= f.end) continue;
      hz = math.max(hz, f.hzAt(t));
    }
    for (final s in p.sweeps) {
      if (t >= s.start && t < s.end) hz = math.max(hz, 150);
    }
    return hz;
  }

  test('rolls and builds climb in the key and off the bar\'s note and '
      'bass: a minor-key tonic drop over a G bar never plays F# or G#', () {
    final a = claimIt();
    const scale = [0, 2, 3, 5, 7, 8, 10]; // A natural minor, from A
    var checked = 0;
    for (final preset in zaagPresets) {
      for (final r in [Randomize.off, Randomize.lots]) {
        final o = ZaagOptions();
        preset.apply(o);
        o.randomize = r;
        for (var t = 0; t <= 3; t++) {
          final mix = o.switchUp ? switchUpStyles(o, t) : <ZaagOptions>[];
          final plan = planKicks(a, 1, o, mix: mix, take: t);
          for (final b in plan.builds) {
            for (final h in plan.hits) {
              if (h.t < b.start || h.t >= b.end) continue;
              final bar = ((h.t - a.beats.first) / a.beatSec / 4 + 1e-6)
                  .floor()
                  .clamp(0, a.bars - 1);
              final note = ((9 + h.step + h.rise) % 12 + 12) % 12;
              final why =
                  '${preset.name} $r take $t at ${h.t.toStringAsFixed(3)} '
                  '(bar $bar): ${noteNames[note]} (${h.step}${h.rise >= 0 ? '+' : ''}${h.rise})';
              expect(scale, contains((note - 9 + 12) % 12), reason: why);
              int d(int x, int y) => ((x - y) % 12 + 12) % 12;
              expect(
                const {1, 6, 11}.contains(d(note, safeRoot(a, bar))),
                isFalse,
                reason: why,
              );
              expect(
                const {1, 6, 11}.contains(d(note, a.stableBassPc(bar)!)),
                isFalse,
                reason: why,
              );
              if (a.stableBassPc(bar) == 7) {
                expect(note, isNot(anyOf(6, 8)), reason: why);
              }
              checked++;
            }
          }
        }
      }
    }
    expect(checked, greaterThan(1000));
  });

  test('build kicks play no whole step against a steady bass the song '
      'still plays, but in the final 8th', () {
    final a = claimIt();
    var checked = 0, cut = 0;
    for (final preset in zaagPresets) {
      for (final r in [Randomize.off, Randomize.lots]) {
        final o = ZaagOptions();
        preset.apply(o);
        o.randomize = r;
        for (var t = 0; t <= 3; t++) {
          final mix = o.switchUp ? switchUpStyles(o, t) : <ZaagOptions>[];
          final plan = planKicks(a, 1, o, mix: mix, take: t);
          for (final b in plan.builds) {
            for (final h in plan.hits) {
              if (h.t < b.start || h.t >= b.end - a.beatSec / 2 - 1e-6) {
                continue;
              }
              // (One that rings through the gap has no song under it.)
              if (plan.pauses.any(
                (p) => p.cutMusic && h.t > p.start - 1e-3 && h.t < p.end - 1e-3,
              )) {
                continue;
              }
              final bar = ((h.t - a.beats.first) / a.beatSec / 4 + 1e-6)
                  .floor()
                  .clamp(0, a.bars - 1);
              final note = ((9 + h.step + h.rise) % 12 + 12) % 12;
              final bass = a.stableBassPc(bar)!;
              final d = ((note - bass) % 12 + 12) % 12;
              if (hpAt(plan, h.t) >= kBassAudibleHz) {
                if (d == 2 || d == 10) cut++;
                continue;
              }
              expect(
                d == 2 || d == 10,
                isFalse,
                reason:
                    '${preset.name} $r take $t at ${h.t.toStringAsFixed(3)} '
                    '(bar $bar): ${noteNames[note]} over ${noteNames[bass]}',
              );
              checked++;
            }
          }
        }
      }
    }
    expect(checked, greaterThan(500));
    // (Where the build has taken the bass out, the drop's note may lead
    // in from a whole step away.)
    expect(cut, greaterThan(0));
  });

  // A song whose drop note sits low in the kicks' range (D1..C#2): E
  // major (E1) and G# minor (G#1), each with a steady bass on I and on a
  // second chord.
  Analysis lowDrop(int root, bool minor, int other, double hz, double oHz) {
    const n = 96;
    const beat = 60 / 128;
    final beats = [for (var i = 0; i < n * 4 + 1; i++) i * beat];
    final roots = [for (var b = 0; b < n; b++) b % 4 < 2 ? root : other];
    return Analysis(
      bpm: 128,
      beats: beats,
      downbeat: 0,
      key: SongKey(root, minor, 0.8),
      barDb: [for (var b = 0; b < n; b++) b % 24 < 8 ? -20.0 : -10.0],
      duration: beats.last,
      barRoots: roots,
      barRootConf: List.filled(n, 1),
      barKeyConf: List.filled(n, 1),
      barKey: List.filled(n, keyCode(root, minor)),
      barBassHz: [for (final r in roots) r == root ? hz : oHz],
      barBassStable: List.filled(n, 0.9),
    );
  }

  test('rolls into a drop on E or G# stay on or above D1 and in the key '
      '(under it they were clamped onto D)', () {
    for (final (name, a) in [
      ('E major', lowDrop(4, false, 11, 41.2, 61.7)),
      ('G# minor', lowDrop(8, true, 6, 51.9, 46.2)),
    ]) {
      final scale = a.key.minor
          ? const [0, 2, 3, 5, 7, 8, 10]
          : const [0, 2, 4, 5, 7, 9, 11];
      var checked = 0, climbing = 0;
      for (final preset in zaagPresets) {
        for (final r in [Randomize.off, Randomize.lots]) {
          final o = ZaagOptions();
          preset.apply(o);
          o.randomize = r;
          for (var t = 0; t <= 3; t++) {
            final mix = o.switchUp ? switchUpStyles(o, t) : <ZaagOptions>[];
            final plan = planKicks(a, 1, o, mix: mix, take: t);
            for (final b in plan.builds) {
              for (final h in plan.hits) {
                if (h.t < b.start || h.t >= b.end) continue;
                final pc = ((a.key.root + h.step) % 12 + 12) % 12;
                final tail = pc < 2 ? pc + 12 : pc;
                final why =
                    '$name ${preset.name} $r take $t at '
                    '${h.t.toStringAsFixed(3)}: ${h.step}'
                    '${h.rise >= 0 ? '+' : ''}${h.rise}';
                expect(tail + h.rise, greaterThanOrEqualTo(2), reason: why);
                if (h.rise != 0) {
                  expect(
                    scale,
                    contains(((h.step + h.rise) % 12 + 12) % 12),
                    reason: why,
                  );
                }
                if (h.rise < 0) climbing++;
                checked++;
              }
            }
          }
        }
      }
      expect(checked, greaterThan(500), reason: name);
      expect(climbing, greaterThan(0), reason: name);
    }
  });
}
