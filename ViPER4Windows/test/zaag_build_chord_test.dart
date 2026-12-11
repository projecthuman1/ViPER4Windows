import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

void main() {
  // Claim it's case: the song sits on G for bars and moves up a semitone
  // (G#) for others; the drops often start on G#. Build kicks before a drop
  // must not play G# over a G bar (they rubbed against the song's bass).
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
      for (var t = 1; t <= 6; t++) {
        final mix = o.switchUp ? switchUpStyles(o, t) : <ZaagOptions>[];
        final plan = planKicks(a, 1, o, mix: mix, take: t);
        for (final b in plan.builds) {
          for (final h in plan.hits) {
            // The last kick beat before the drop leads into its note.
            if (h.t < b.start || h.t >= b.end - plan.kickBeat - 1e-6) {
              continue;
            }
            final bar = ((h.t / beat) / 4).floor();
            final barChord = a.barRoots[bar] - 7;
            final d = ((h.step - barChord) % 12 + 12) % 12;
            expect(
              [1, 6, 11].contains(d),
              isFalse,
              reason:
                  '$name take $t at ${h.t.toStringAsFixed(2)}: '
                  'step ${h.step} over bar chord $barChord',
            );
            checked++;
          }
        }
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
    final kinds = <BuildStyle>{};
    var checked = 0;
    for (var t = 1; t <= 6; t++) {
      final plan = planKicks(a, 1, o, take: t);
      kinds.addAll(plan.buildKinds);
      for (final b in plan.builds) {
        for (final h in plan.hits) {
          if (h.t < b.start || h.t >= b.end - plan.kickBeat - 1e-6) continue;
          final bar = ((h.t / beat) / 4).floor();
          final d = ((h.step - (a.barRoots[bar] - 7)) % 12 + 12) % 12;
          expect([1, 6, 11].contains(d), isFalse, reason: 'take $t at ${h.t}');
          checked++;
        }
      }
    }
    expect(kinds, containsAll([BuildStyle.climb, BuildStyle.halfTime]));
    expect(checked, greaterThan(100));
  });
}
