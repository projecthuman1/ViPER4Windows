// The planner's structure fixes: stops that leave slow songs their fills,
// breaks that never fall on the song's loudest blocks (the Rechnung 1:39
// "fake drop in the break"), loud breaks and builds over loud music, and
// a stop before a song lift that cuts the music too.
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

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
      expect([for (final b in [7, 15, 23, 31]) g(b, 8, 8)], [
        false,
        true,
        false,
        true,
      ]);
      // Stops every 4 bars, phrases of 8.
      expect([for (final b in [3, 7, 11, 15]) g(b, 4, 8)], [
        true,
        false,
        true,
        true,
      ]);
      expect([for (final b in [3, 7]) g(b, 4, 4)], [false, true]);
      expect([for (final b in [7, 15]) g(b, 16, 8)], [false, true]);
      // Unchanged: stops every 8 with phrases of 4.
      expect([for (final b in [3, 7, 11, 15]) g(b, 8, 4)], [
        false,
        true,
        false,
        true,
      ]);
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
}
