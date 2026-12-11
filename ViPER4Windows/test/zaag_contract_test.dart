// The shared contract for grooves, kick ratios, per-part edits and naming:
// the new options, edit fields and result fields read and write as agreed,
// and old saved data still loads.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

/// Through JSON text, as it is saved.
Map<String, dynamic> _json(Map<String, dynamic> j) =>
    jsonDecode(jsonEncode(j)) as Map<String, dynamic>;

void main() {
  group('options', () {
    test('groove and ratio survive a save and load', () {
      for (final g in Groove.values) {
        for (final r in TempoRatio.values) {
          final o = ZaagOptions(groove: g, ratio: r);
          final back = ZaagOptions.fromJson(_json(o.toJson()));
          expect(back.groove, g);
          expect(back.ratio, r);
          expect(back.toJson(), o.toJson());
        }
      }
    });

    test('unknown or missing values give on the beat, classic', () {
      final o = ZaagOptions.fromJson({'groove': 'swing', 'ratio': '5:4'});
      expect(o.groove, Groove.onBeat);
      expect(o.ratio, TempoRatio.classic);
      final old = ZaagOptions.fromJson({'targetBpm': 180});
      expect(old.groove, Groove.onBeat);
      expect(old.ratio, TempoRatio.classic);
    });

    test('every preset is on the beat and classic', () {
      for (final p in zaagPresets) {
        final o = ZaagOptions(
          groove: Groove.threeOverFour,
          ratio: TempoRatio.related,
        );
        p.apply(o);
        expect(o.groove, Groove.onBeat, reason: p.name);
        expect(o.ratio, TempoRatio.classic, reason: p.name);
      }
    });

    test('the style library is every preset but Switch-up', () {
      final lib = presetLibrary();
      expect(lib.keys, [
        for (final p in zaagPresets)
          if (p.name != 'Switch-up') p.name,
      ]);
      for (final e in lib.entries) {
        expect(e.value.style, e.key);
        expect(e.value.switchUp, isFalse);
      }
      expect(lib['Terror']!.pattern, KickPattern.roll);
    });
  });

  group('block edits', () {
    const full = BlockEdit(
      kicks: true,
      pitch: -2,
      stop: PartStop.silence,
      style: 'Terror',
      pattern: KickPattern.gallop,
      fills: Fills.lots,
      groove: Groove.broken,
      kickDb: -4,
      build: BuildStyle.climb,
      reroll: 1234,
    );

    test('every field survives a save and load', () {
      final j = _json(full.toJson());
      expect(j, {
        'k': true,
        'p': -2,
        's': 'silence',
        'st': 'Terror',
        'pt': 'gallop',
        'f': 'lots',
        'g': 'broken',
        'db': -4,
        'b': 'climb',
        'r': 1234,
      });
      expect(BlockEdit.fromJson(j).toJson(), full.toJson());
    });

    test('defaults are not written', () {
      expect(const BlockEdit().toJson(), isEmpty);
      expect(const BlockEdit(kickDb: 3).toJson(), {'db': 3});
      expect(const BlockEdit(build: BuildStyle.none).toJson(), {'b': 'none'});
    });

    test('unknown names read as "as the style plays it"', () {
      final b = BlockEdit.fromJson({
        'st': 42,
        'pt': 'stomp',
        'f': 'tons',
        'g': 'swing',
        'b': 'sweep',
      });
      expect(b.style, isNull);
      expect(b.pattern, isNull);
      expect(b.fills, isNull);
      expect(b.groove, isNull);
      expect(b.build, BuildStyle.auto);
      expect(b.isEmpty, isTrue);
      expect(BlockEdit.fromJson({'st': ''}).style, isNull);
      expect(BlockEdit.fromJson({'st': 'Switch-up'}).style, isNull);
    });

    test('level and reroll are clamped', () {
      expect(BlockEdit.fromJson({'db': 20}).kickDb, 6);
      expect(BlockEdit.fromJson({'db': -20}).kickDb, -9);
      expect(BlockEdit.fromJson({'r': -5}).reroll, 0);
      expect(BlockEdit.fromJson({'r': 7}).reroll, 7);
    });

    test('edits saved before the run fields still load', () {
      final b = BlockEdit.fromJson({'k': false, 'p': 3, 's': 'kicks'});
      expect(b.kicks, isFalse);
      expect(b.pitch, 3);
      expect(b.stop, PartStop.kicks);
      expect(b.style, isNull);
      expect(b.kickDb, 0);
      expect(b.build, BuildStyle.auto);
      expect(b.reroll, 0);
      final e = ZaagEdits.fromJson({
        'v': 1,
        'input': 'song.mp3',
        'blocks': 4,
        'pitch': 0,
        'parts': {
          '1': {'k': true},
        },
      });
      expect(e.parts[1]!.kicks, isTrue);
      expect(runEdit(e, 0, 4).isEmpty, isTrue);
    });

    test('isEmpty: any one run field makes a block non-empty', () {
      expect(const BlockEdit().isEmpty, isTrue);
      for (final b in const [
        BlockEdit(style: 'Hard'),
        BlockEdit(pattern: KickPattern.straight),
        BlockEdit(fills: Fills.off),
        BlockEdit(groove: Groove.onBeat),
        BlockEdit(kickDb: 1),
        BlockEdit(build: BuildStyle.none),
        BlockEdit(reroll: 1),
      ]) {
        expect(b.isEmpty, isFalse, reason: '${b.toJson()}');
      }
    });

    test('copyWith keeps, sets and clears the run fields', () {
      final b = full.copyWith(pitch: 1);
      expect(b.toJson(), {...full.toJson(), 'p': 1});
      final cleared = full.copyWith(
        style: null,
        pattern: null,
        fills: null,
        groove: null,
        kickDb: 0,
        build: BuildStyle.auto,
        reroll: 0,
      );
      expect(cleared.toJson(), {'k': true, 'p': -2, 's': 'silence'});
      expect(
        const BlockEdit().copyWith(groove: Groove.syncopated).groove,
        Groove.syncopated,
      );
    });

    test('a whole song of edits survives a save and load', () {
      final e = ZaagEdits.empty('song.mp3', 8).updateBlocks(
        [2, 3],
        (b) => b.copyWith(style: 'Hard', build: BuildStyle.long, reroll: 9),
      );
      final back = ZaagEdits.fromJson(_json(e.toJson()));
      expect(back.toJson(), e.toJson());
      expect(back.parts[3]!.build, BuildStyle.long);
    });
  });

  group('runEdit', () {
    ZaagEdits edits(Map<int, BlockEdit> parts) =>
        ZaagEdits(input: 'song.mp3', blocks: 8, parts: parts);

    test('no edits: all defaults', () {
      expect(runEdit(null, 0, 8).isEmpty, isTrue);
      expect(runEdit(edits({}), 0, 8).isEmpty, isTrue);
    });

    test('per field, the first non-default value in the run', () {
      final e = edits({
        1: const BlockEdit(kicks: true, pitch: 2, fills: Fills.off),
        2: const BlockEdit(style: 'Terror', kickDb: -3, fills: Fills.lots),
        3: const BlockEdit(
          style: 'Hard',
          groove: Groove.broken,
          build: BuildStyle.dive,
          reroll: 5,
        ),
        4: const BlockEdit(
          pattern: KickPattern.gallop,
          kickDb: 6,
          build: BuildStyle.short,
          reroll: 8,
        ),
        6: const BlockEdit(style: 'Uptempo'),
      });
      final r = runEdit(e, 1, 5);
      expect(r.style, 'Terror');
      expect(r.pattern, KickPattern.gallop);
      expect(r.fills, Fills.off);
      expect(r.groove, Groove.broken);
      expect(r.kickDb, -3);
      expect(r.build, BuildStyle.dive);
      expect(r.reroll, 5);
      // Only run-level fields: the block's own kicks / pitch / stop stay
      // per block.
      expect(r.kicks, isNull);
      expect(r.pitch, 0);
      expect(r.stop, PartStop.auto);
      // [from, to): block 5 is outside, 6 inside.
      expect(runEdit(e, 5, 6).isEmpty, isTrue);
      expect(runEdit(e, 5, 7).style, 'Uptempo');
      expect(runEdit(e, 4, 5).build, BuildStyle.short);
    });

    test('the style names the edits use', () {
      expect(editStyleNames(null), isEmpty);
      final e = edits({
        0: const BlockEdit(style: 'Hard'),
        1: const BlockEdit(style: 'Hard'),
        5: const BlockEdit(style: 'Terror', pitch: 1),
        6: const BlockEdit(pitch: 1),
      });
      expect(editStyleNames(e), {'Hard', 'Terror'});
    });
  });

  group('kick ratio', () {
    test('tempo plans', () {
      expect(const TempoPlan(1, 1).perBar, 4);
      expect(const TempoPlan(1, 2).perBar, 8);
      expect(const TempoPlan(1, 2).kickRatio, 2);
      expect(const TempoPlan(1, 1, 0, 6).kickBpm(100), 150);
      expect(const TempoPlan(1, 1, 0, 6).kickRatio, 1.5);
      expect(const TempoPlan(1.25, 2).kickBpm(100), 250);
      expect(const TempoPlan(1, 1).ratioLabel, 'x1');
      expect(const TempoPlan(1, 2).ratioLabel, 'x2');
      expect(const TempoPlan(1, 1, 0, 6).ratioLabel, '3:2');
      expect(const TempoPlan(1, 1, 0, 3).ratioLabel, '3/4');
      expect(const TempoPlan(1, 2).toString(), contains(', x2, '));
    });

    test('classic plans are one or two kicks per song beat', () {
      for (final p in zaagPresets) {
        final o = ZaagOptions();
        p.apply(o);
        for (var bpm = 60.0; bpm <= 220; bpm += 20) {
          final tp = tempoPlanFor(bpm, o);
          expect(tp.perBar, 4 * tp.kicksPerBeat, reason: '${p.name} $bpm');
          expect(tp.kickRatio, tp.kicksPerBeat, reason: '${p.name} $bpm');
        }
      }
    });

    ZaagResult result({int perBar = 0, int kicksPerBeat = 2}) => ZaagResult(
      output: 'out.mp3',
      songBpm: 100,
      kickBpm: 200,
      speed: 1,
      kicksPerBeat: kicksPerBeat,
      key: 'Am',
      kickName: 'Kick',
      kickSemitones: 0,
      sections: 1,
      drops: 1,
      seconds: 1,
      stats: const RenderStats(0, 0, 0, 0, 0),
      perBar: perBar,
    );

    test('results', () {
      final r = result();
      expect(r.kickRatio, r.kicksPerBeat);
      expect(r.ratioLabel, 'x2');
      expect(result(kicksPerBeat: 1).kickRatio, 1);
      expect(result(kicksPerBeat: 1, perBar: 6).kickRatio, 1.5);
      expect(result(kicksPerBeat: 1, perBar: 6).ratioLabel, '3:2');
      expect(r.style, '');
      expect(r.tag, '');
      expect(r.songKey, '');
      expect(r.bpmHint, isNull);
    });
  });
}
