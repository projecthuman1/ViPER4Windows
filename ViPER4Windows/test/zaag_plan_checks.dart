// Checks on kick plans that several tests share: notes in the song's key,
// build kicks that don't rub against their bar, hits on the kick grid.
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

/// Options of preset [name].
ZaagOptions preset(String name) {
  final o = ZaagOptions();
  zaagPresets.firstWhere((p) => p.name == name).apply(o);
  return o;
}

/// A copy of [o].
ZaagOptions copyOf(ZaagOptions o) => ZaagOptions.fromJson(o.toJson());

/// A song with a steady beat at [bpm], bars as loud as [barDb].
Analysis steadySong(
  double bpm,
  List<double> barDb, {
  SongKey key = const SongKey(4, true, 0.8),
  List<int> barRoots = const [],
}) {
  final beat = 60 / bpm;
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * beat];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: key,
    barDb: barDb,
    barRoots: barRoots,
    duration: beats.last,
  );
}

bool inBuild(ZaagPlan p, double t) =>
    p.builds.any((b) => t >= b.start - 1e-6 && t < b.end);

/// The terror test's key check: every note outside the falling build
/// rolls sits in the song's key (a borrowed chord keeps its own root,
/// fourth and fifth), never under D1.
void expectInKey(ZaagPlan plan, Analysis a, String why) {
  final root = a.key.root;
  final scale = a.key.minor
      ? const [0, 2, 3, 5, 7, 8, 10]
      : const [0, 2, 4, 5, 7, 9, 11];
  for (final h in plan.hits) {
    // The speeding-up roll builds climb in semitones on purpose.
    if (inBuild(plan, h.t) && h.rise < 0) continue;
    final at =
        '$why at ${h.t.toStringAsFixed(3)}: step ${h.step} '
        'rise ${h.rise}';
    var tail = ((root + h.step) % 12 + 12) % 12;
    if (tail < 2) tail += 12;
    expect(tail + h.rise, greaterThanOrEqualTo(2), reason: at);
    final r = (h.rise % 12 + 12) % 12;
    final pc = ((h.step + h.rise) % 12 + 12) % 12;
    if (!scale.contains((h.step % 12 + 12) % 12)) {
      expect([0, 5, 7].contains(r) || scale.contains(pc), isTrue, reason: at);
      continue;
    }
    expect(scale.contains(pc), isTrue, reason: at);
  }
}

/// The chord of bar [bar] in semitones from the song's root.
int barChord(Analysis a, int bar) {
  if (a.barRoots.isEmpty) return 0;
  final r = a.barRoots[bar.clamp(0, a.barRoots.length - 1)];
  return ((r - a.key.root + 6) % 12 + 12) % 12 - 6;
}

/// The build-chord test: a build kick never plays a semitone, tritone or
/// major 7th against the bar it sounds in (the last kick beat before the
/// drop leads into the drop's note). Returns how many kicks it checked.
int expectNoRub(ZaagPlan plan, Analysis a, String why) {
  var checked = 0;
  for (final b in plan.builds) {
    for (final h in plan.hits) {
      if (h.t < b.start || h.t >= b.end - plan.kickBeat - 1e-6) continue;
      final bar = ((h.t - a.beats.first) / a.beatSec / 4).floor();
      final d = ((h.step - barChord(a, bar)) % 12 + 12) % 12;
      expect(
        [1, 6, 11].contains(d),
        isFalse,
        reason: '$why at ${h.t.toStringAsFixed(3)}: step ${h.step}',
      );
      checked++;
    }
  }
  return checked;
}

/// Whether [t] is on the grid of [div] kick beats from [from] (beats of
/// [kb] seconds).
bool onKickGrid(double t, double from, double kb, {int div = 4}) {
  final x = (t - from) / (kb / div);
  return (x - x.round()).abs() * kb / div < 1e-6;
}
