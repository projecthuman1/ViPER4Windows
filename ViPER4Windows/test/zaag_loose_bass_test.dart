import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

void main() {
  // A song in A minor moving through its chords. With a clear bass (or no
  // bass reading at all) fills may use passing notes; with an unclear bass
  // they keep to the chord (root, third, fourth, fifth, octave).
  const n = 96;
  const beat = 60 / 150;
  final beats = [for (var i = 0; i < n * 4 + 1; i++) i * beat];
  const roots = [9, 5, 0, 7]; // Am F C G
  Analysis song({double clarity = 0, double barClarity = 0}) => Analysis(
    bpm: 150,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.6),
    barDb: [for (var b = 0; b < n; b++) b % 24 < 8 ? -20.0 : -10.0],
    duration: beats.last,
    barRoots: [for (var b = 0; b < n; b++) roots[(b ~/ 2) % 4]],
    bassClarity: clarity,
    barBassClarity: clarity == 0 ? const [] : List.filled(n, barClarity),
    barBassPc: clarity == 0
        ? const []
        : [for (var b = 0; b < n; b++) roots[(b ~/ 2) % 4]],
  );

  const passing = {1, 2, 6, 8, 9, 10, 11};
  // Rises of the hits outside the build-ups (dives and build rolls walk
  // through the key on purpose), over every style and a few takes.
  List<int> rises(Analysis a) {
    final out = <int>[];
    for (final name in ['Terror', 'Switch-up', 'Hardstyle', 'Uptempo']) {
      final o = ZaagOptions();
      zaagPresets.firstWhere((p) => p.name == name).apply(o);
      for (var t = 1; t <= 8; t++) {
        final mix = o.switchUp ? switchUpStyles(o, t) : <ZaagOptions>[];
        final plan = planKicks(a, 1, o, mix: mix, take: t);
        for (final h in plan.hits) {
          if (plan.builds.any((b) => h.t >= b.start && h.t < b.end)) continue;
          out.add((h.rise % 12 + 12) % 12);
        }
      }
    }
    return out;
  }

  test('passing notes stay where the bass reading is missing or clear', () {
    final plain = rises(song());
    expect(plain.where(passing.contains), isNotEmpty);
    expect(rises(song(clarity: 0.45, barClarity: 0.45)), plain);
    // A song with an unclear bass, but this bar's bass is clear.
    expect(rises(song(clarity: 0.2, barClarity: 0.5)), plain);
  });

  test('an unclear bass keeps fills on the chord', () {
    final loose = rises(song(clarity: 0.2, barClarity: 0.1));
    expect(loose, isNotEmpty);
    expect(loose.where(passing.contains), isEmpty);
  });
}
