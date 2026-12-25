// More checks of the styles with several kicks: random plans, the editor's
// other settings on a part, undo, and the lines about a result.

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_flavor_test.dart' show fresh, song, planOf;
import 'zaag_flavor_ui_test.dart' show made;
import 'zaag_plan_checks.dart';

/// [r] with the kicks of every style in [ownKicks] picked, as a render
/// leaves it.
ZaagResult withPicks(ZaagResult r) => zaagResultFromMap({
  ...zaagResultToMap(r),
  'picks': {
    for (final own in ownKicks.values)
      own.voice: pickFlavor(own, songFacts(song(160), 1), take: 1).toJson(),
  },
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final z = ZaagService.instance;
  late Directory dir;
  setUpAll(() {
    dir = zaagTempDir('zaag_more_');
    z
      ..settingsPath = '${dir.path}/zaag.json'
      ..libraryDir = '${dir.path}/library'
      ..builtInDir = '${dir.path}/builtin'
      ..load(force: true);
  });

  test('a terror part keeps its two kicks a beat where the song doubles', () {
    for (final bpm in [96.0, 100.0, 104.0, 106.0, 110.0, 118.0]) {
      for (final style in ['Uptempo', 'Hard', 'Frenchcore']) {
        final o = fresh(style), a = song(bpm), base = planOf(o, on: a);
        final s = base.kickSections.first;
        final from = (s.start / (4 * a.beatSec) / 4).round();
        final to = (s.end / (4 * a.beatSec) / 4).round();
        final p = planOf(
          o,
          on: a,
          edits: ZaagEdits(
            input: 's',
            blocks: a.bars ~/ 4,
            parts: {
              for (var b = from; b < to; b++)
                b: const BlockEdit(style: 'Terror'),
            },
          ),
        );
        final n = p.hits.where((h) => h.t >= s.start && h.t < s.end).length;
        expect(
          n / ((s.end - s.start) / (4 * a.beatSec)),
          greaterThan(10),
          reason: 'Terror in $style at $bpm BPM',
        );
      }
    }
  });

  test(
    'hardstyle parts are not at half speed in a song sped up for terror',
    () {
      for (final bpm in [98.0, 100.0, 102.5]) {
        final o = fresh('Terror'), a = song(bpm), base = planOf(o, on: a);
        final s = base.kickSections.first;
        final p = planOf(
          o,
          on: a,
          edits: ZaagEdits(
            input: 's',
            blocks: a.bars ~/ 4,
            parts: {
              for (var b = 0; b < a.bars ~/ 4; b++)
                b: const BlockEdit(style: 'Hardstyle'),
            },
          ),
        );
        final n = p.hits.where((h) => h.t >= s.start && h.t < s.end).length;
        expect(n / ((s.end - s.start) / (4 * a.beatSec)), greaterThan(6));
      }
    },
  );

  test('random settings and edits never break a plan', () {
    final r = math.Random(7);
    T pick<T>(List<T> l) => l[r.nextInt(l.length)];
    T? maybe<T>(List<T> l) => r.nextInt(4) == 0 ? pick(l) : null;
    final styles = [...ownKicks.keys, 'Hardtekk', 'Frenchcore', 'Latin zaag'];
    final ids = [
      for (final own in ownKicks.values) ...own.flavors.map((f) => f.id),
      'gone',
    ];
    for (var i = 0; i < 300; i++) {
      final o = fresh(pick(styles));
      o
        ..fills = maybe(Fills.values) ?? o.fills
        ..pattern = maybe(KickPattern.values) ?? o.pattern
        ..groove = maybe(Groove.values) ?? o.groove
        ..pauses = maybe(Pauses.values) ?? o.pauses
        ..variety = maybe(KickVariety.values) ?? o.variety
        ..kickFlavor = maybe(ids) ?? kAutoFlavor
        ..flavorRhythm = r.nextInt(5) > 0;
      final a = song(70.0 + r.nextInt(140));
      final blocks = a.bars ~/ 4;
      final edits = ZaagEdits(
        input: 's',
        blocks: blocks,
        parts: {
          for (var b = 0; b < blocks; b++)
            if (r.nextInt(6) == 0)
              b: BlockEdit(
                style: maybe(styles),
                flavor: maybe(ids),
                pattern: maybe(KickPattern.values),
                fills: maybe(Fills.values),
                sound: maybe([
                  for (final k in KickKind.values)
                    if (k != KickKind.auto) k,
                ]),
                stopCount: maybe([0, 1, 2, 4]),
                reroll: r.nextInt(3),
              ),
        },
      );
      final why = 'round $i, ${o.style}';
      final p = planOf(o, take: 1 + r.nextInt(1 << 20), on: a, edits: edits);
      var last = double.negativeInfinity;
      for (final h in p.hits) {
        expect(h.t, greaterThanOrEqualTo(last), reason: why);
        expect(h.t.isFinite && h.gain.isFinite, isTrue, reason: why);
        expect(h.maxLen.isFinite && h.bank >= 0, isTrue, reason: why);
        last = h.t;
      }
    }
  });

  test('undo and redo bring a part\'s kick back', () {
    z
      ..applyPreset(presetNamed('Uptempo')!)
      ..startOver()
      ..edits = null
      ..result = made(dir.path, 'Uptempo');
    final c = ZaagEditorController(z);
    final before = planKey(c.plan);
    c.selectPartAt(c.parts.firstWhere((p) => p.kicks).from);
    c.setPartFlavor('uptempo_buzz');
    final after = planKey(c.plan);
    expect(after, isNot(before));
    c.undo();
    expect(planKey(c.plan), before);
    c.redo();
    expect(planKey(c.plan), after);
    c.dispose();
  });

  test('the line about the kick tells what the edit plays', () {
    for (final own in ownKicks.values) {
      final r = withPicks(made(dir.path, own.voice));
      expect(kickFlavorLine(r), isNotNull, reason: own.voice);
    }
    // Its style's name alone does not say it: the kick type (or an older
    // engine, or one kick sound for all) can put another kick in.
    for (final own in ownKicks.values) {
      for (final set in <void Function(ZaagOptions)>[
        (o) => o.kicks = KickKind.tekk,
        before44,
      ]) {
        final r = withPicks(made(dir.path, own.voice, change: set));
        final o = ZaagOptions.fromJson(r.options!);
        expect(o.ownKickOf(o), isNull);
        expect(kickFlavorLine(r), isNull, reason: own.voice);
      }
    }
  });

  test('a drop set to no stops plays through', () {
    for (final style in [kMixUpStyle, 'Hardstyle']) {
      final own = ownKicks[style]!;
      final ids = own.plans.isEmpty
          ? own.flavors.map((f) => f.id)
          : own.plans.map((p) => p.id);
      var stops = 0;
      for (final id in ids) {
        for (var take = 1; take <= 3; take++) {
          final o = fresh(style), a = song(o.targetBpm);
          final picks = {style: FlavorPick(id, groove: take)};
          final was = planOf(o, take: take, on: a, picks: picks);
          final s = was.kickSections[2];
          final from = (s.start / (16 * a.beatSec)).round();
          final to = (s.end / (16 * a.beatSec)).round();
          final none = planOf(
            o,
            take: take,
            on: a,
            picks: picks,
            edits: ZaagEdits(
              input: 's',
              blocks: a.bars ~/ 4,
              parts: {
                for (var b = from; b < to; b++)
                  b: const BlockEdit(stopCount: 0),
              },
            ),
          );
          for (final x in was.pauses) {
            if (x.start <= s.start || x.end >= s.end - a.beatSec) continue;
            stops++;
            expect(
              // (A long kick over the place is no stop either.)
              none.hits.any(
                (h) => h.t < x.end - 1e-3 && h.t + h.maxLen > x.start + 1e-3,
              ),
              isTrue,
              reason: '$style $id, take $take: still no kick at ${x.start}',
            );
          }
        }
      }
      expect(stops, greaterThan(0), reason: '$style has some of its own');
    }
  });
}
