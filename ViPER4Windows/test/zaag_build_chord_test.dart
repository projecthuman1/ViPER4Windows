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
  test('the last kick beat keeps a steady bass\'s note until the final 8th',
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
              reason: '$name take $t at ${h.t.toStringAsFixed(3)} (bar '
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
  });
}
