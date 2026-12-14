// The "Latin zaag" style as a whole: on a steady 110 BPM song its plan has
// the Latin chops program (a chop bar on every 4th bar of a drop), the
// dembow snare between the kicks on 16ths 3, 6, 11 and 14, short bass-cut
// builds that run straight into their drops, and a staccato bar before the
// last kick; its randomized takes keep all of it sound and vary the
// percussion's intro.
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

import 'zaag_plan_checks.dart';

/// A steady F minor song at 110 BPM: intro, a long drop, a break, a long
/// drop, the chords moving under it.
final _bars = [
  ...List.filled(8, -30.0),
  ...List.filled(32, -10.0),
  ...List.filled(8, -28.0),
  ...List.filled(32, -10.0),
];
const _roots = [5, 5, 1, 0, 5, 0, 1, 0, 5, 1, 8, 0];
final _song = steadySong(
  110,
  _bars,
  key: const SongKey(5, true, 0.8),
  barRoots: [for (var b = 0; b < _bars.length; b++) _roots[b % 12]],
);

/// The bar of [a] that [t] falls in (a downbeat belongs to its bar).
int _barOf(Analysis a, double t) =>
    ((t - a.beats.first) / (a.beatSec * 4) + 1e-6).floor();

/// Where [t] sits in its bar, in 16ths (0-16).
double _step(Analysis a, double t) =>
    (t - a.barStart(_barOf(a, t))) / (a.beatSec * 4) * 16;

const _chops = {
  LatinBar.barRoll,
  LatinBar.halfBar,
  LatinBar.staccato,
  LatinBar.stutter,
};

void main() {
  final a = _song;

  test('the preset: Latin chops, dembow snare, slow straight kicks', () {
    final o = preset('Latin zaag', randomize: Randomize.some);
    expect(
      (o.kickKind, o.pattern, o.fills, o.percKit, o.ending),
      (
        KickKind.slow,
        KickPattern.straight,
        Fills.phrase,
        Percussion.dembow,
        Ending.lastKick,
      ),
    );
    // Its mix reference is its own.
    expect(mixRefFor(o), same(mixRefs['Latin zaag']));
  });

  for (final take in [0, 1, 2, 3]) {
    test('take $take: chop bars on every 4th bar, the snare on 3, 6, 11 and '
        '14 between the kicks, a short Latin build', () {
      final o = preset('Latin zaag', randomize: Randomize.some);
      final p = planKicks(a, 1, o, take: take);
      final why = 'take $take';
      expect(p.kickSections.length, greaterThanOrEqualTo(2), reason: why);
      expect(p.kickBeat, closeTo(a.beatSec, 1e-6), reason: why); // x1

      // The program: bar r = 3 of every phrase (not a drop's last bar, a
      // chop break or a stop) is a chop bar.
      var chopBars = 0;
      for (final s in p.kickSections) {
        final first = _barOf(a, s.start);
        final last = _barOf(a, s.end - a.beatSec * 0.5);
        for (final b in p.latinBars) {
          if (b.start < s.start - 1e-3 || b.start >= s.end) continue;
          if (_chops.contains(b.kind) && b.kind != LatinBar.staccato) {
            // Every chop bar but the ending's staccato sits on r = 3.
            expect((_barOf(a, b.start) - first) % 4, 3, reason: '$why $b');
          }
        }
        for (var bar = first + 3; bar < last; bar += 4) {
          final t = a.barStart(bar);
          final inBreakdown = p.breakdowns.any(
            (x) => t >= x.start - 1e-3 && t < x.end - 1e-3,
          );
          final kind = p.latinBars
              .where((b) => (b.start - t).abs() < 1e-3)
              .firstOrNull
              ?.kind;
          if (inBreakdown || stopBarsIn(p, a, s).contains(bar)) continue;
          expect(_chops.contains(kind), isTrue, reason: '$why bar $bar');
          chopBars++;
        }
      }
      expect(chopBars, greaterThanOrEqualTo(8), reason: why);
      // Gated: the program's hits stop before the next one.
      expect(p.hits.where((h) => h.gate > 0), isNotEmpty, reason: why);

      // The snare: inside the drops on the dembow steps, never on a kick.
      final drops = [
        for (final h in p.perc)
          if (h.voice == PercVoice.snare &&
              p.kickSections.any((s) => h.t >= s.start && h.t < s.end))
            h,
      ];
      expect(drops.length, greaterThan(150), reason: why);
      for (final h in drops) {
        final st = _step(a, h.t);
        expect(
          const [3, 6, 11, 14].any((x) => (st - x).abs() < 0.02),
          isTrue,
          reason: '$why snare at ${h.t} (16th $st)',
        );
      }
      expect(expectPercSane(p, why), greaterThan(150));
      // Step 3 of a plain bar sits between the kicks on 0 and 4.
      final lonely = drops.where((h) => h.gain > 1.5).length;
      expect(lonely, lessThan(drops.length ~/ 2), reason: why);

      // The builds are the Latin group's short ones, the music running
      // straight into the drop.
      final latin = p.buildKinds.where((b) => b.cutsBass).toList();
      expect(latin, isNotEmpty, reason: '$why: ${p.buildKinds}');
      expect(p.throughDrops, isNotEmpty, reason: why);

      // The ending: a staccato bar, then the last kick.
      expect(p.hits.last.t, closeTo(p.endTime!, 1e-6), reason: why);
      expect(p.latinBars.last.kind, LatinBar.staccato, reason: why);

      expectInKey(p, a, why);
    });
  }

  test('the takes differ, take 0 is fixed, the snare intro varies', () {
    final o = preset('Latin zaag', randomize: Randomize.some);
    final keys = {
      for (var t = 0; t <= 3; t++) planKey(planKicks(a, 1, o, take: t)),
    };
    expect(keys.length, 4);
    expect(
      planKey(planKicks(a, 1, o, take: 0)),
      planKey(
        planKicks(
          a,
          1,
          preset('Latin zaag', randomize: Randomize.some),
          take: 0,
        ),
      ),
    );
    // The snare enters before the first drop: 4 bars at take 0, the
    // script's 0, 4 or 8 on later takes.
    int introBars(ZaagPlan p) {
      final d = p.kickSections.first.start;
      final first = p.perc.where((h) => h.t < d - 1e-3).firstOrNull;
      return first == null ? 0 : ((d - first.t) / (a.beatSec * 4)).ceil();
    }

    expect(introBars(planKicks(a, 1, o, take: 0)), inInclusiveRange(2, 6));
    final intros = {
      for (var t = 1; t <= 12; t++) introBars(planKicks(a, 1, o, take: t)),
    };
    expect(intros.length, greaterThan(1), reason: '$intros');
  });

  test('kicks from the first block: the intro goes before the first drop '
      '(the first kick part after a break), as the script draws it', () {
    final o = preset('Latin zaag', randomize: Randomize.some);
    final n = blockScores(a).length;
    final e = ZaagEdits(
      input: 'song.mp3',
      blocks: n,
      parts: {0: const BlockEdit(kicks: true)},
    );
    // The snares in the break before the first drop (its first bar after
    // the kick part before it, to the drop).
    int breakSnares(ZaagPlan p) {
      final s = p.kickSections;
      return p.perc
          .where(
            (h) =>
                h.voice == PercVoice.snare &&
                h.t > s[0].end + 1e-3 &&
                h.t < s[1].start - 1e-3,
          )
          .length;
    }

    final p0 = planKicks(a, 1, o, edits: e, take: 0);
    expect(p0.kickSections.first.start, lessThan(a.beatSec * 4));
    expect(p0.kickSections.length, greaterThanOrEqualTo(2));
    // Take 0: the standard 4-bar intro (its last bar silent) before drop 1.
    expect(breakSnares(p0), greaterThan(0));
    // The takes: the script's intro draw for the first drop is heard (an
    // 'i0' take plays no snare there, an 'i8' take more than an 'i4').
    final byIntro = <int, Set<int>>{};
    for (var t = 1; t <= 16; t++) {
      final p = planKicks(a, 1, o, edits: e, take: t);
      final intro = p.script.part(1).perc.introBars;
      (byIntro[intro] ??= {}).add(breakSnares(p));
    }
    expect(byIntro.length, greaterThan(1), reason: '$byIntro');
    if (byIntro[0] != null) expect(byIntro[0], {0}, reason: '$byIntro');
    for (final i in [4, 8]) {
      for (final c in byIntro[i] ?? const <int>{}) {
        expect(c, greaterThan(0), reason: '$byIntro');
      }
    }
  });
}
