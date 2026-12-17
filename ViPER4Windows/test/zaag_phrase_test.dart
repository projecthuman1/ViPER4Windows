import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart';

void main() {
  test('a sustained seventh harmonic is softened only when unsupported', () {
    const sr = 44100;
    final mask = KickTailMask(sr);
    Float32List signal(double hz, {bool bass = false}) => Float32List.fromList([
      for (var i = 0; i < sr; i++)
        .25 * math.sin(2 * math.pi * hz * (i ~/ 2) / sr) +
            (bass ? .6 * math.sin(2 * math.pi * 50 * (i ~/ 2) / sr) : 0),
    ]);
    final kick = signal(350, bass: true);
    // A backing note 31 cents above the seventh partial beats with it.
    expect(
      mask.clashes(signal(356.3), 0, kick, sr ~/ 2).single,
      closeTo(350, 1),
    );
    expect(mask.clashes(signal(352), 0, kick, sr ~/ 2), isEmpty);
    expect(mask.clashes(signal(400), 0, kick, sr ~/ 2).single, closeTo(350, 2));
    expect(mask.clashes(signal(350), 0, kick, sr ~/ 2), isEmpty);
    expect(mask.clashes(signal(400), 0, kick, sr ~/ 5), isEmpty);
  });

  test(
    'tail masking spares the sub, matching notes, silence and quick chops',
    () {
      const sr = 44100;
      final mask = KickTailMask(sr);
      Float32List tone(double hz) => Float32List.fromList([
        for (var i = 0; i < sr; i++)
          math.sin(2 * math.pi * hz * (i ~/ 2) / sr) * .4,
      ]);
      final song = tone(440);
      final conflict = tone(466.16);
      expect(
        mask.clashes(song, 0, conflict, sr ~/ 3).single,
        closeTo(466.16, 2),
      );
      expect(mask.clashes(song, 0, tone(220), sr ~/ 3), isEmpty);
      expect(mask.clashes(song, 0, tone(58.27), sr ~/ 3), isEmpty);
      expect(mask.clashes(song, 0, conflict, sr ~/ 10), isEmpty);
      expect(mask.clashes(Float32List(sr), 0, conflict, sr ~/ 3), isEmpty);
      expect(mask.clashes(song, sr ~/ 2 - 100, conflict, sr ~/ 3), isEmpty);
    },
  );

  // E minor and C major share E. No sample, filename or tempo hint needed.
  final original = steadySong(
    150,
    List.filled(64, -10.0),
    barRoots: List.generate(64, (i) => i.isEven ? 4 : 0),
  );
  final a = Analysis.fromJson(
    original.toJson()
      ..['barTopPcs'] = List.generate(
        64,
        (i) => i.isEven ? [4, 11, 7] : [0, 4, 7],
      ),
  );
  ZaagOptions plain() => ZaagOptions(
    amount: KickAmount.whole,
    structure: Structure.off,
    builds: false,
    pauses: Pauses.off,
    dropStops: false,
  );

  test('a shared tone holds through chord changes and replies stay in key', () {
    final plan = planKicks(a, 2, plain());
    final bar = plan.hits
        .where((h) => h.t >= a.barStart(1) && h.t < a.barStart(2))
        .toList();
    expect((bar.first.step + bar.first.rise) % 12, 0);
    expect(
      bar.map((h) => (h.step + h.rise) % 12).toSet().length,
      greaterThan(1),
    );
    expectInKey(plan, a, 'shared notes');
    expect(planKey(plan), planKey(planKicks(a, 2, plain())));
    expect(planKey(planKicks(original, 2, plain())), isNot(planKey(plan)));
  });

  test('a bass that clearly holds the root keeps the kicks on it', () {
    final rooted = Analysis.fromJson(
      a.toJson()
        ..['barBassHz'] = List.generate(64, (i) => i.isEven ? 41.2 : 32.7)
        ..['barBassStable'] = List.filled(64, 1.0),
    );
    expect(rooted.stableBassPc(1, stable: .4), 0);
    final plan = planKicks(rooted, 2, plain());
    final bar = plan.hits
        .where((h) => h.t >= a.barStart(1) && h.t < a.barStart(2))
        .toList();
    expect(bar.first.rise % 12, 0);
    expect(bar.map((h) => h.rise % 12).toSet().length, greaterThan(1));
  });

  test('a phrase never cuts its own kicks before they reach their note', () {
    final plan = planKicks(a, 2, plain());
    final beat = a.beatSec / 2;
    for (var i = 1; i < plan.hits.length; i++) {
      final h = plan.hits[i - 1], gap = plan.hits[i].t - h.t;
      final whole = math.min(gap, kNoteRing);
      // Only a double, a chop or the kick before one may be shorter.
      if (h.maxLen < whole - .01) expect(gap, lessThan(beat * 1.6));
      if (gap > beat * .9 && h.maxLen < whole - .01) {
        expect(h.maxLen, lessThan(beat * .4), reason: 'a touch');
      }
    }
  });

  test('doubles are spaced, limited and respect the fill setting', () {
    final plan = planKicks(a, 2, plain());
    final off = planKicks(a, 2, plain()..fills = Fills.off);
    final beat = a.beatSec / 2;
    int hits(ZaagPlan p, int bar) => p.hits
        .where(
          (h) =>
              h.t >= a.barStart(bar) - 1e-6 && h.t < a.barStart(bar + 1) - 1e-6,
        )
        .length;
    for (var b = 0; b < 7; b++) {
      expect(hits(off, b), 8);
      expect(hits(plan, b), b.isOdd ? 9 : 8);
    }
    final start = plan.hits.where((h) => h.t < a.barStart(7)).toList();
    for (var i = 1; i < start.length; i++) {
      final gap = start[i].t - start[i - 1].t;
      expect(gap, greaterThanOrEqualTo(beat / 2 - 1e-6));
      expect(start[i - 1].maxLen, lessThanOrEqualTo(gap + 1e-6));
    }
    expect(start.any((h) => h.maxLen < beat * .32), isTrue);
  });

  test('every preset plans measured bars with valid timing and pitch', () {
    for (final p in zaagPresets) {
      // (Its kicks hold for beats in every bar: no phrases.)
      if (p.name == 'Long zaag') continue;
      final o = preset(p.name);
      final ratio = tempoPlanFor(a.bpm, o).kickRatio;
      final mix = o.switchUp ? switchUpStyles(o, 0) : const <ZaagOptions>[];
      final plan = planKicks(a, ratio, o, mix: mix);
      expect(plan.hits, isNotEmpty, reason: p.name);
      expectInKey(plan, a, p.name);
      for (var i = 1; i < plan.hits.length; i++) {
        final prev = plan.hits[i - 1];
        expect(
          prev.t + prev.maxLen,
          lessThanOrEqualTo(plan.hits[i].t + 1e-6),
          reason: p.name,
        );
      }
      expect(
        planKey(plan),
        isNot(planKey(planKicks(original, ratio, o, mix: mix))),
        reason: p.name,
      );
    }
  });
}
