// The shared contract for grooves, kick ratios, per-part edits and naming:
// the new options, edit fields and result fields read and write as agreed,
// and old saved data still loads.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart' show ownKicks;
import 'package:viper4windows/services/zaag/zaag_limits.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
// --- Sound FX (zaag_sfx) ---
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart';
// --- end Sound FX ---

import 'zaag_golden_test.dart' show goldenSongs, goldenPlan;
import 'zaag_plan_checks.dart';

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

    test('every preset is classic and on the beat; the tekk styles have a '
        'groove of four bars', () {
      for (final p in zaagPresets) {
        final o = ZaagOptions(
          groove: Groove.threeOverFour,
          ratio: TempoRatio.related,
        );
        p.apply(o);
        expect(o.groove, Groove.onBeat, reason: p.name);
        expect(
          o.pattern.fourBars,
          const {'Hardtekk', 'Tekk bounce'}.contains(p.name),
          reason: p.name,
        );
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
      final e = ZaagEdits.empty('song.mp3', 8).updateBlocks([
        2,
        3,
      ], (b) => b.copyWith(style: 'Hard', build: BuildStyle.long, reroll: 9));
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

    test('classic plans are one or two kicks per song beat (or 3:2 at the '
        'song\'s own speed, past the stretch limits)', () {
      for (final p in zaagPresets) {
        final o = ZaagOptions();
        p.apply(o);
        for (var bpm = 60.0; bpm <= 220; bpm += 20) {
          final tp = tempoPlanFor(bpm, o);
          if (tp.perBar == 6) {
            expect(tp.speed, 1, reason: '${p.name} $bpm');
            expect(tp.kickBpm(bpm), inInclusiveRange(o.minBpm, o.maxBpm));
            continue;
          }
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

  // ------------------------------------------------ structure randomizer

  group('arrangement options', () {
    test('the seven keys survive a save and load', () {
      for (var i = 0; i < 6; i++) {
        final o = ZaagOptions(
          randomize: Randomize.values[i % Randomize.values.length],
          intro: IntroStyle.values[i % IntroStyle.values.length],
          opener: DropOpen.values[i % DropOpen.values.length],
          buildStyle: [
            for (final b in BuildStyle.values)
              if (b != BuildStyle.none) b,
          ][i],
          dropLen: DropLength.values[i % DropLength.values.length],
          breakLen: BreakLength.values[i % BreakLength.values.length],
          stopAmount: StopAmount.values[i % StopAmount.values.length],
        );
        final j = _json(o.toJson());
        expect(j['randomize'], o.randomize.name);
        expect(j['intro'], o.intro.name);
        expect(j['opener'], o.opener.name);
        expect(j['buildStyle'], o.buildStyle.name);
        expect(j['dropLen'], o.dropLen.name);
        expect(j['breakLen'], o.breakLen.name);
        expect(j['stopAmount'], o.stopAmount.name);
        final back = ZaagOptions.fromJson(j);
        expect(back.toJson(), o.toJson());
      }
    });

    test('the constructor is Off and auto; old or unknown JSON is Some', () {
      final o = ZaagOptions();
      expect(o.randomize, Randomize.off);
      expect(o.intro, IntroStyle.auto);
      expect(o.opener, DropOpen.auto);
      expect(o.buildStyle, BuildStyle.auto);
      expect(o.dropLen, DropLength.auto);
      expect(o.breakLen, BreakLength.auto);
      expect(o.stopAmount, StopAmount.auto);
      final old = ZaagOptions.fromJson({'targetBpm': 180});
      expect(old.randomize, Randomize.some);
      expect(old.intro, IntroStyle.auto);
      expect(old.opener, DropOpen.auto);
      expect(old.buildStyle, BuildStyle.auto);
      expect(old.dropLen, DropLength.auto);
      expect(old.breakLen, BreakLength.auto);
      expect(old.stopAmount, StopAmount.auto);
      final odd = ZaagOptions.fromJson({
        'randomize': 'chaos',
        'intro': 'loud',
        'opener': 'sideways',
        'buildStyle': 'none',
        'dropLen': 'forever',
        'breakLen': 7,
        'stopAmount': null,
      });
      expect(odd.randomize, Randomize.some);
      expect(odd.intro, IntroStyle.auto);
      expect(odd.opener, DropOpen.auto);
      expect(odd.buildStyle, BuildStyle.auto);
      expect(odd.dropLen, DropLength.auto);
      expect(odd.breakLen, BreakLength.auto);
      expect(odd.stopAmount, StopAmount.auto);
    });

    test('every preset is Some with the arrangement on auto (lengths: '
        'Euphoric hardstyle long, Tekk bounce short drops)', () {
      for (final p in zaagPresets) {
        final o = ZaagOptions(
          intro: IntroStyle.kicks,
          opener: DropOpen.halfTime,
          buildStyle: BuildStyle.climb,
          dropLen: DropLength.short,
          breakLen: BreakLength.long,
          stopAmount: StopAmount.fewer,
        );
        p.apply(o);
        expect(o.randomize, Randomize.some, reason: p.name);
        expect(o.intro, IntroStyle.auto, reason: p.name);
        expect(o.opener, DropOpen.auto, reason: p.name);
        expect(o.buildStyle, BuildStyle.auto, reason: p.name);
        expect(o.dropLen, switch (p.name) {
          'Euphoric hardstyle' => DropLength.long,
          'Tekk bounce' => DropLength.short,
          _ => DropLength.auto,
        }, reason: p.name);
        expect(
          o.breakLen,
          p.name == 'Euphoric hardstyle' ? BreakLength.long : BreakLength.auto,
          reason: p.name,
        );
        expect(o.stopAmount, StopAmount.auto, reason: p.name);
      }
    });

    // The seven styles of 2.15: each as its table row says (options not
    // listed are the style defaults).
    test('the new styles', () {
      ZaagOptions of(String name) {
        final o = ZaagOptions(
          kicks: KickKind.auto,
          pattern: KickPattern.roll,
          groove: Groove.broken,
          ending: Ending.natural,
        );
        presetNamed(name)!.apply(o);
        return o;
      }

      final names = [for (final p in zaagPresets) p.name];
      // Each next to its relative.
      for (final (name, after) in const [
        ('Zaagphoric', 'Uptempo'),
        ('Long zaag', 'Raw uptempo'),
        ('High zaag', 'Long zaag'),
        ('Frenchcore', 'High zaag'),
        ('Rawstyle', 'Hardstyle'),
        ('Euphoric hardstyle', 'Rawstyle'),
        ('Tekk bounce', 'Hardtekk'),
        ('Zaag bounce', 'Zaagahton'),
        ('Latin zaag', 'Zaag bounce'),
        ('Latin Growl', 'Latin zaag'),
        ('Happy hardcore', 'Sped up'),
        ('Industrial', 'Terror'),
        ('Mix up', 'Switch-up'),
        ('KRACH', 'Mix up'),
      ]) {
        expect(names.indexOf(name), names.indexOf(after) + 1, reason: name);
      }
      expect(names.first, 'Uptempo');
      expect(names.length, 27);
      expect(names.toSet().length, names.length);

      final zp = of('Zaagphoric');
      expect(
        (zp.targetBpm, zp.minBpm, zp.maxBpm, zp.kicks, zp.sidechain),
        (200.0, 190.0, 215.0, KickKind.zaag, 0.6),
      );
      expect(
        (zp.vocalDb, zp.ending, zp.pattern),
        (5.0, Ending.fade, KickPattern.straight),
      );
      final fc = of('Frenchcore');
      expect(
        (fc.targetBpm, fc.minBpm, fc.maxBpm, fc.kicks, fc.pattern),
        (200.0, 190.0, 215.0, KickKind.oldschool, KickPattern.gallop),
      );
      expect(
        (fc.kickDb, fc.sidechain, fc.fills, fc.ending, fc.groove),
        (1.0, 0.7, Fills.lots, Ending.lastKick, Groove.onBeat),
      );
      final rs = of('Rawstyle');
      expect(
        (rs.targetBpm, rs.minBpm, rs.maxBpm, rs.kicks, rs.kickDb),
        (155.0, 150.0, 160.0, KickKind.hardstyle, 2.0),
      );
      expect(
        (rs.sidechain, rs.variety, rs.fills, rs.variation, rs.pauses),
        (0.7, KickVariety.perPhrase, Fills.lots, Variation.wild, Pauses.chops),
      );
      expect((rs.ending, rs.tone), (Ending.tapeStop, KickTone.open));
      final eh = of('Euphoric hardstyle');
      expect(
        (eh.targetBpm, eh.minBpm, eh.maxBpm, eh.kicks, eh.kickDb),
        (152.0, 148.0, 158.0, KickKind.hardstyle, 1.0),
      );
      expect(
        (eh.sidechain, eh.variation, eh.vocalDb, eh.ending),
        (0.6, Variation.subtle, 6.0, Ending.fade),
      );
      expect((eh.dropLen, eh.breakLen), (DropLength.long, BreakLength.long));
      final tb = of('Tekk bounce');
      expect(
        (tb.targetBpm, tb.minBpm, tb.maxBpm, tb.kicks, tb.amount),
        (165.0, 155.0, 175.0, KickKind.tekk, KickAmount.whole),
      );
      expect(
        (tb.groove, tb.kickDb, tb.sidechain, tb.variety, tb.fills),
        (Groove.onBeat, 1.0, 0.65, KickVariety.perPhrase, Fills.some),
      );
      expect(
        (tb.structure, tb.pauses, tb.dropLen, tb.pattern),
        (
          Structure.tight,
          Pauses.some,
          DropLength.short,
          KickPattern.tekkBounce,
        ),
      );
      expect(of('Hardtekk').pattern, KickPattern.tekk);
      final zb = of('Zaag bounce');
      expect(
        (zb.targetBpm, zb.minBpm, zb.maxBpm, zb.kicks, zb.pattern),
        (100.0, 90.0, 110.0, KickKind.slow, KickPattern.bounce),
      );
      expect(zb.sidechain, 0.45);
      final lz = of('Latin zaag');
      expect(
        (lz.targetBpm, lz.minBpm, lz.maxBpm, lz.kicks, lz.pattern),
        (110.0, 100.0, 120.0, KickKind.slow, KickPattern.straight),
      );
      expect(
        (lz.fills, lz.perc, lz.percDb, lz.sidechain, lz.variety),
        (Fills.phrase, Percussion.style, 0.0, 0.65, KickVariety.perDrop),
      );
      expect(
        (lz.variation, lz.pauses, lz.ending, lz.structure, lz.tone),
        (
          Variation.subtle,
          Pauses.some,
          Ending.lastKick,
          Structure.built,
          KickTone.open,
        ),
      );
      expect(
        (lz.groove, lz.ratio, lz.vocalDb),
        (Groove.onBeat, TempoRatio.classic, 4.0),
      );
      final hh = of('Happy hardcore');
      expect(
        (hh.targetBpm, hh.minBpm, hh.maxBpm, hh.kicks, hh.feel),
        (175.0, 165.0, 185.0, KickKind.tekk, TempoFeel.full),
      );
      expect(
        (hh.pitchWithSpeed, hh.ending, hh.kickDb),
        (true, Ending.fade, 0.0),
      );
      // Every new style: help text, Some, built-in builds and stops.
      for (final name in [
        'Zaagphoric',
        'Frenchcore',
        'Rawstyle',
        'Euphoric hardstyle',
        'Tekk bounce',
        'Zaag bounce',
        'Latin zaag',
        'Happy hardcore',
      ]) {
        final o = of(name);
        expect(
          presetNamed(name)!.help,
          startsWith('${o.targetBpm.round()} BPM'),
        );
        expect(o.ratio, TempoRatio.classic);
        expect(o.switchUp, isFalse);
        expect((o.builds, o.dropStops, o.followChords), (true, true, true));
        expect(o.randomize, Randomize.some);
      }
    });

    test('new styles: tempo, range and kicks make sense', () {
      final kickDir = Directory(r'D:\dev\ViPER4Windows\kicks');
      final builtIn = kickDir.existsSync()
          ? [
              for (final f in kickDir.listSync(recursive: true))
                if (f is File && f.path.toLowerCase().endsWith('.wav'))
                  ZaagKick(f.path, f.uri.pathSegments.last, null).kind,
            ]
          : const <KickKind>[];
      for (final name in [
        'Zaagphoric',
        'Frenchcore',
        'Rawstyle',
        'Euphoric hardstyle',
        'Tekk bounce',
        'Zaag bounce',
        'Latin zaag',
        'Happy hardcore',
      ]) {
        final o = preset(name);
        expect(o.targetBpm, inInclusiveRange(o.minBpm, o.maxBpm), reason: name);
        for (final song in [128.0, 174.0]) {
          final kick = tempoPlanFor(song, o).kickBpm(song);
          // A slow style can't slow a fast song that far (auto allows 0.75x
          // at most): it plays as slow as it can, as Zaagahton does.
          if (song * 0.75 > o.maxBpm) {
            expect(kick, tempoPlanFor(song, preset('Zaagahton')).kickBpm(song));
            expect(kick, closeTo(song * 0.75, 1e-6), reason: name);
            continue;
          }
          expect(
            kick,
            inInclusiveRange(o.minBpm - 1e-6, o.maxBpm + 1e-6),
            reason: '$name on a $song BPM song',
          );
        }
        if (builtIn.isNotEmpty) {
          // Built-in kicks are named after their kind ("Hardstyle Kick 07").
          expect(
            builtIn.contains(o.kickKind),
            isTrue,
            reason: '$name: no built-in ${o.kickKind.name} kicks',
          );
        }
      }
    });

    test('each option reads as one change from its style', () {
      final base = preset('Uptempo', randomize: Randomize.some);
      final p = presetNamed('Uptempo')!;
      final changes = <String, void Function(ZaagOptions)>{
        'Randomize: ${Randomize.lots.label}': (o) =>
            o.randomize = Randomize.lots,
        'Intro: ${IntroStyle.clean.label}': (o) => o.intro = IntroStyle.clean,
        'First drop: ${DropOpen.kickSolo.label}': (o) =>
            o.opener = DropOpen.kickSolo,
        'Build kind: ${BuildStyle.long.label}': (o) =>
            o.buildStyle = BuildStyle.long,
        'Drop length: ${DropLength.short.label}': (o) =>
            o.dropLen = DropLength.short,
        'Break length: ${BreakLength.long.label}': (o) =>
            o.breakLen = BreakLength.long,
        'Stops and chops: ${StopAmount.more.label}': (o) =>
            o.stopAmount = StopAmount.more,
        'Percussion: ${Percussion.full.label}': (o) => o.perc = Percussion.full,
        'Percussion level -3 dB': (o) => o.percDb = -3,
      };
      expect(presetDiff(base, p), isEmpty);
      for (final c in changes.entries) {
        final o = ZaagOptions.fromJson(base.toJson());
        c.value(o);
        expect(presetDiff(o, p), [c.key]);
      }
    });

    test('the arrangement basis follows drop and break length and '
        'randomize', () {
      final a = rechnungSong();
      final o = preset('Uptempo', randomize: Randomize.some);
      final b = arrangementBasis(o, a);
      expect(b, endsWith('|auto|auto|some'));
      expect(arrangementBasis(o..dropLen = DropLength.long, a), isNot(b));
    });
  });

  group('block edits: opening and stop count', () {
    test('survive a save and load, defaults are not written', () {
      const b = BlockEdit(open: DropOpen.mutedBass, stopCount: 3);
      final j = _json(b.toJson());
      expect(j, {'op': 'mutedBass', 'sc': 3});
      final back = BlockEdit.fromJson(j);
      expect(back.open, DropOpen.mutedBass);
      expect(back.stopCount, 3);
      expect(const BlockEdit().toJson(), isEmpty);
      expect(const BlockEdit(stopCount: 0).toJson(), {'sc': 0});
      expect(const BlockEdit(stopCount: 0).isEmpty, isFalse);
      expect(const BlockEdit(open: DropOpen.full).isEmpty, isFalse);
    });

    test('clamped; unknown names and odd counts read as auto', () {
      expect(BlockEdit.fromJson({'sc': 9}).stopCount, 4);
      expect(BlockEdit.fromJson({'sc': -2}).stopCount, 0);
      expect(BlockEdit.fromJson({'sc': 2.5}).stopCount, isNull);
      expect(BlockEdit.fromJson({'sc': 'two'}).stopCount, isNull);
      expect(BlockEdit.fromJson({'op': 'sideways'}).open, DropOpen.auto);
      expect(BlockEdit.fromJson({'op': 'sideways', 'sc': null}).isEmpty, true);
      // Edits saved before these fields.
      final old = BlockEdit.fromJson({'k': true, 'b': 'climb', 'r': 2});
      expect(old.open, DropOpen.auto);
      expect(old.stopCount, isNull);
      expect(old.build, BuildStyle.climb);
    });

    test('copyWith keeps, sets and clears them', () {
      const b = BlockEdit(open: DropOpen.filtered, stopCount: 2);
      expect(b.copyWith(pitch: 1).open, DropOpen.filtered);
      expect(b.copyWith(pitch: 1).stopCount, 2);
      expect(b.copyWith(stopCount: null).stopCount, isNull);
      expect(b.copyWith(stopCount: 4).stopCount, 4);
      expect(b.copyWith(open: DropOpen.auto).open, DropOpen.auto);
    });

    test('runEdit takes the first non-default of each', () {
      final e = ZaagEdits(
        input: 'song.mp3',
        blocks: 8,
        parts: const {
          1: BlockEdit(pitch: 2),
          2: BlockEdit(stopCount: 0),
          3: BlockEdit(open: DropOpen.kickSolo, stopCount: 3),
          4: BlockEdit(open: DropOpen.halfTime),
        },
      );
      final r = runEdit(e, 1, 5);
      expect(r.open, DropOpen.kickSolo);
      expect(r.stopCount, 0);
      expect(runEdit(e, 3, 5).stopCount, 3);
      expect(runEdit(e, 4, 5).open, DropOpen.halfTime);
      expect(runEdit(e, 4, 5).stopCount, isNull);
      expect(runEdit(e, 5, 8).isEmpty, isTrue);
    });
  });

  group('percussion', () {
    test('the options survive a save and load; old settings read as off', () {
      final o = ZaagOptions(perc: Percussion.full, percDb: -4);
      final back = ZaagOptions.fromJson(_json(o.toJson()));
      expect(back.perc, Percussion.full);
      expect(back.percDb, -4);
      final old = ZaagOptions.fromJson(
        _json(ZaagOptions().toJson())
          ..remove('perc')
          ..remove('percDb'),
      );
      expect(old.perc, Percussion.off);
      expect(old.percDb, 0);
      expect(ZaagOptions.fromJson({'perc': 'bongos'}).perc, Percussion.off);
      expect(ZaagOptions.fromJson({'percDb': 30}).percDb, kPercDbRange.wideMax);
      expect(
        ZaagOptions.fromJson({'percDb': -30}).percDb,
        kPercDbRange.wideMin,
      );
      // Every style plays its own kit (the Latin styles the dembow), but for
      // Mix up (drums would cover what tells its sounds apart) and KRACH
      // (its long kicks are all there is).
      for (final p in zaagPresets) {
        final x = ZaagOptions();
        p.apply(x);
        expect(
          (x.perc, x.percKit.latin),
          (
            p.name == 'Mix up' || p.name == 'KRACH'
                ? Percussion.off
                : Percussion.style,
            x.targetBpm < 125,
          ),
          reason: p.name,
        );
        expect(x.percDb, 0, reason: p.name);
      }
    });

    test('the block edit survives a save and load, as the key pc', () {
      const b = BlockEdit(perc: Percussion.dembow);
      final j = _json(b.toJson());
      expect(j, {'pc': 'dembow'});
      expect(BlockEdit.fromJson(j).perc, Percussion.dembow);
      expect(b.isEmpty, isFalse);
      expect(const BlockEdit(perc: Percussion.off).isEmpty, isFalse);
      expect(BlockEdit.fromJson({'pc': 'cowbell'}).perc, isNull);
      expect(BlockEdit.fromJson({'pc': 'cowbell'}).isEmpty, isTrue);
      expect(b.copyWith(pitch: 1).perc, Percussion.dembow);
      expect(b.copyWith(perc: null).perc, isNull);
      expect(b.copyWith(perc: Percussion.full).perc, Percussion.full);
    });

    test('runEdit takes the first percussion of the run', () {
      final e = ZaagEdits(
        input: 'song.mp3',
        blocks: 6,
        parts: const {
          1: BlockEdit(pitch: 2),
          2: BlockEdit(perc: Percussion.full),
          3: BlockEdit(perc: Percussion.off),
        },
      );
      expect(runEdit(e, 1, 4).perc, Percussion.full);
      expect(runEdit(e, 3, 4).perc, Percussion.off);
      expect(runEdit(e, 4, 6).perc, isNull);
    });
  });

  group('structure dice', () {
    final a = rechnungSong();
    final some = preset('Uptempo', randomize: Randomize.some);

    test('off at take 0 and with Randomize off', () {
      expect(
        identical(StructureDice.forTake(a, some, 0), StructureDice.off),
        isTrue,
      );
      final off = preset('Uptempo');
      expect(
        identical(StructureDice.forTake(a, off, 5), StructureDice.off),
        isTrue,
      );
      expect(StructureDice.off.on, isFalse);
      final d = StructureDice.forTake(a, some, 1);
      expect(d.on, isTrue);
      expect(d.lots, isFalse);
      final lots = preset('Uptempo', randomize: Randomize.lots);
      expect(StructureDice.forTake(a, lots, 1).lots, isTrue);
    });

    test('the same take draws the same; tags and takes differ', () {
      final d1 = StructureDice.forTake(a, some, 3);
      final d2 = StructureDice.forTake(a, some, 3);
      final other = StructureDice.forTake(a, some, 4);
      var sameTag = 0, sameTake = 0;
      for (var i = 0; i < 200; i++) {
        final u = d1.unit(DiceTag.opener, i);
        expect(u, d2.unit(DiceTag.opener, i));
        expect(u, inInclusiveRange(0.0, 1.0));
        expect(u, lessThan(1.0));
        if (u == d1.unit(DiceTag.build, i)) sameTag++;
        if (u == other.unit(DiceTag.opener, i)) sameTake++;
      }
      expect(sameTag, lessThan(3));
      expect(sameTake, lessThan(3));
      expect(
        d1.unit(DiceTag.stopKind, 7, reroll: 1),
        isNot(d1.unit(DiceTag.stopKind, 7)),
      );
      expect(d1.chance(DiceTag.tease, 1, 1.0), isTrue);
      expect(d1.chance(DiceTag.tease, 1, 0.0), isFalse);
    });

    test('pick never takes a zero weight and follows the weights', () {
      final d = StructureDice.forTake(a, some, 1);
      const w = [0.0, 3.0, 0.0, 1.0, 6.0, -2.0];
      final counts = List.filled(w.length, 0);
      const draws = 10000;
      for (var i = 0; i < draws; i++) {
        counts[d.pick(DiceTag.stopKind, i, w)]++;
      }
      expect(counts[0], 0);
      expect(counts[2], 0);
      expect(counts[5], 0);
      expect(counts[1] / draws, closeTo(0.3, 0.02));
      expect(counts[3] / draws, closeTo(0.1, 0.02));
      expect(counts[4] / draws, closeTo(0.6, 0.02));
      expect(d.pick(DiceTag.stopKind, 1, const [0, 0]), 0);
      expect(d.pick(DiceTag.stopKind, 1, const []), 0);
    });
  });

  group('script helpers', () {
    test('opener bars', () {
      // 128 BPM: a 1.875 s bar; 160 BPM: 1.5 s; 200 BPM: 1.2 s.
      for (final (k, slow, mid, fast) in const [
        (DropOpen.auto, 0, 0, 0),
        (DropOpen.full, 0, 0, 0),
        (DropOpen.mutedBass, 2, 4, 4),
        (DropOpen.filtered, 2, 4, 4),
        (DropOpen.kickSolo, 1, 1, 2),
        (DropOpen.halfTime, 4, 4, 4),
      ]) {
        expect(openerBars(k, 1.875), slow, reason: '$k');
        expect(openerBars(k, 1.5), mid, reason: '$k');
        expect(openerBars(k, 1.2), fast, reason: '$k');
      }
      expect(openerBars(DropOpen.auto, 1.875, autoMuted: true), 2);
      expect(openerBars(DropOpen.auto, 1.5, autoMuted: true), 4);
      // The planner's fakeBars edge: a 7 s block.
      expect(openerBars(DropOpen.mutedBass, 1.75), 4);
    });

    test('stop candidates', () {
      final o = preset('Uptempo');
      const bar = 1.875;
      final first = ScriptPart(
        si: 0,
        firstBlock: 2,
        bars: 32,
        startSec: 15,
        barSec: bar,
        isDrop: true,
        isFirstDrop: true,
        dropIdx: 0,
        o: o,
      );
      expect(stopCandidates(first, Pauses.some), [15, 23]);
      expect(stopCandidates(first, Pauses.lots), [11, 15, 19, 23, 27]);
      expect(stopCandidates(first, Pauses.chops), [15, 23]);
      expect(stopCandidates(first, Pauses.chops, extra: true), [15, 23, 27]);
      expect(stopCandidates(first, Pauses.off), isEmpty);
      final later = ScriptPart(
        si: 2,
        firstBlock: 14,
        bars: 32,
        startSec: 105,
        barSec: bar,
        isDrop: true,
        dropIdx: 1,
        o: o,
      );
      expect(stopCandidates(later, Pauses.some, open: DropOpen.mutedBass), [
        7,
        15,
        23,
      ]);
      expect(stopCandidates(later, Pauses.some, breakdownAt: 12), [7, 23]);
      expect(stopCandidates(later, Pauses.lots, open: DropOpen.halfTime), [
        7,
        11,
        15,
        19,
        23,
        27,
      ]);
    });

    test('script keys are canonical', () {
      const a = PartScript(
        open: DropOpen.mutedBass,
        stops: {23: StopKind.twoBeats, 7: StopKind.beat},
      );
      const b = PartScript(
        stops: {7: StopKind.beat, 23: StopKind.twoBeats},
        open: DropOpen.mutedBass,
      );
      expect(a.key, b.key);
      expect(a.key, 'open=mutedBass stops={7:beat,23:twoBeats}');
      expect(PartScript.none.isNone, isTrue);
      expect(PartScript.none.key, '');
      expect(const PartScript(stops: {}).isNone, isFalse);
      expect(const PartScript(stops: {}).key, 'stops={}');
      expect(TakeScript.none.isNone, isTrue);
      expect(TakeScript.none.key, '');
      expect(const TakeScript(parts: [PartScript.none]).isNone, isTrue);
      expect(const TakeScript(parts: [PartScript.none]).key, '');
      const t = TakeScript(
        parts: [PartScript.none, a],
        intro: IntroStyle.kicks,
      );
      expect(t.isNone, isFalse);
      expect(t.part(1).key, a.key);
      expect(t.part(5).isNone, isTrue);
      expect(t.key, 'intro=kicks 1{open=mutedBass stops={7:beat,23:twoBeats}}');
      expect(StopKind.breath.blocksFill, isTrue);
      expect(StopKind.hole.blocksFill, isFalse);
      expect(StopKind.stutter.blocksFill, isFalse);
    });
  });

  group('plan facts', () {
    test('autoBuildKind is the planner\'s own build, every style', () {
      final kinds = <BuildStyle>{};
      var checked = 0;
      for (final s in goldenSongs.entries) {
        for (final p in zaagPresets) {
          for (var t = 0; t <= 3; t++) {
            final plan = goldenPlan(s.value, p, t);
            final why = '${s.key}|${p.name}|$t';
            expect(plan.autoBuildKinds, plan.buildKinds, reason: why);
            expect(plan.buildBars.length, plan.buildKinds.length, reason: why);
            final o = ZaagOptions();
            p.apply(o);
            for (var i = 0; i < plan.buildKinds.length; i++) {
              final sp = plan.scriptParts.firstWhere(
                (x) => x.startSec == plan.buildDrops[i],
              );
              expect(sp.autoBuild, plan.buildKinds[i], reason: why);
              expect(
                autoBuildKind(
                  baseSeed: takeSeed(s.value, t),
                  firstBlock: sp.firstBlock,
                  reroll: 0,
                  dropIdx: sp.dropIdx,
                  first: sp.si == 0,
                  isLast: sp.isLastDrop,
                  part: sp.o,
                  chops: o.pauses == Pauses.chops,
                ),
                plan.buildKinds[i],
                reason: '$why drop $i',
              );
              kinds.add(plan.buildKinds[i]);
              checked++;
            }
          }
        }
      }
      expect(checked, greaterThan(300));
      expect(
        kinds,
        containsAll([
          BuildStyle.roll,
          BuildStyle.climb,
          BuildStyle.halfTime,
          BuildStyle.dive,
        ]),
      );
    });

    test('Step 0 plans: no script, today\'s fake drop as the opener', () {
      for (final s in goldenSongs.entries) {
        for (final p in zaagPresets) {
          final plan = goldenPlan(s.value, p, 0);
          final why = '${s.key}|${p.name}';
          expect(plan.script.isNone, isTrue, reason: why);
          // Only Rechnung has a break as loud as its drops.
          if (s.key != 'R') expect(plan.loudBreaks, isEmpty, reason: why);
          expect(
            plan.loudBreaks.length,
            plan.scriptParts.where((x) => x.loudBreak).length,
            reason: why,
          );
          expect(plan.breakdowns, isEmpty, reason: why);
          expect(plan.teases, isEmpty, reason: why);
          expect(plan.fadeBars, 8, reason: why);
          expect(plan.scriptParts.length, plan.kickSections.length);
          expect(plan.gridStops.length, plan.kickSections.length);
          expect(plan.switchPlans.length, plan.kickSections.length);
          expect(plan.switchPlans.every((x) => x == SwitchPlan.auto), isTrue);
          if (plan.fakeEnd == null) {
            expect(plan.openers, isEmpty, reason: why);
          } else {
            expect(plan.openers.single.kind, DropOpen.mutedBass);
            expect(plan.openers.single.end, plan.fakeEnd);
            expect(plan.scriptParts.first.autoMuted, isTrue, reason: why);
          }
          expect(
            plan.introLook,
            plan.introForced ? IntroStyle.filtered : IntroStyle.auto,
            reason: why,
          );
          for (var si = 0; si < plan.kickSections.length; si++) {
            final sp = plan.scriptParts[si];
            expect(sp.si, si);
            expect(sp.startSec, plan.kickSections[si].start);
            expect(sp.phraseLen, phraseLenOf(sp.o));
            expect(
              sp.loudBreak,
              si > 0 &&
                  plan.loudBreaks.any(
                    (b) => (b.end - sp.startSec).abs() < 1e-9,
                  ),
            );
            // The grid's stops, minus any an overlap or the ending took.
            final bars = stopBarsIn(plan, s.value, plan.kickSections[si]);
            expect(
              bars.length,
              lessThanOrEqualTo(plan.gridStops[si]),
              reason: '$why part $si',
            );
            expect(
              // (A kick of its own may have a fill with a hole in the last.)
              bars.every(
                (b) =>
                    b >= 0 &&
                    b < sp.bars - (ownKicks.containsKey(p.name) ? 0 : 1),
              ),
              isTrue,
              reason: '$why part $si',
            );
          }
        }
      }
    });

    test('the Off grid: Uptempo stops at 16-bar ends, Hard every 8', () {
      var total = 0;
      for (final a in goldenSongs.values) {
        final up = goldenPlan(
          a,
          presetNamed('Uptempo')!,
          0,
          // (The flavors' rhythms have stops of their own.)
          engine: KickEngine.p43,
        );
        final hard = goldenPlan(a, presetNamed('Hard')!, 0);
        for (final (plan, every) in [(up, 16), (hard, 8)]) {
          for (var si = 0; si < plan.kickSections.length; si++) {
            final bars = stopBarsIn(plan, a, plan.kickSections[si]);
            expect(
              bars.every((b) => (b + 1) % every == 0),
              isTrue,
              reason: '$every: $bars',
            );
            expect(bars.length, plan.gridStops[si]);
            total += bars.length;
          }
        }
      }
      expect(total, greaterThan(0));
    });

    test('a given script is used; Structure off never asks for one', () {
      final a = rechnungSong();
      const s = TakeScript(intro: IntroStyle.clean);
      final plan = planFor(a, preset('Uptempo'), script: s);
      expect(identical(plan.script, s), isTrue);
      final off = preset('Uptempo')..structure = Structure.off;
      expect(planFor(a, off, take: 2).script.isNone, isTrue);
      final offLots = preset('Uptempo', randomize: Randomize.lots)
        ..structure = Structure.off;
      expect(planFor(a, offLots, take: 2).script.isNone, isTrue);
      // A built structure at Lots asks the script (WP-B: a real one).
      final lots = preset('Uptempo', randomize: Randomize.lots);
      expect(planFor(a, lots, take: 2).script.isNone, isFalse);
      expect(planFor(a, lots).script.isNone, isTrue); // take 0
    });

    test('results carry the notes and the new mix lists', () {
      final r = ZaagResult(
        output: 'out.mp3',
        songBpm: 100,
        kickBpm: 200,
        speed: 1,
        kicksPerBeat: 2,
        key: 'Am',
        kickName: 'Kick',
        kickSemitones: 0,
        sections: 1,
        drops: 1,
        seconds: 1,
        stats: const RenderStats(
          0,
          0,
          0,
          0,
          0,
          restSpanCorrDb: [-1.5, 0],
          bankTrimDb: [0, 1.25],
        ),
        notes: const ['Drop 2 (1:32): climbing build'],
      );
      final m = _json(zaagResultToMap(r));
      final back = zaagResultFromMap(m);
      expect(back.notes, r.notes);
      expect(back.stats.restSpanCorrDb, [-1.5, 0]);
      expect(back.stats.bankTrimDb, [0, 1.25]);
      // Results made before them.
      m.remove('notes');
      (m['stats'] as Map)
        ..remove('restSpanCorrDb')
        ..remove('bankTrimDb');
      final old = zaagResultFromMap(m);
      expect(old.notes, isEmpty);
      expect(old.stats.restSpanCorrDb, isEmpty);
      expect(old.stats.bankTrimDb, isEmpty);
    });

    // --- Sound FX (zaag_sfx) ---
    test('results carry the sound FX hits; older results have none', () {
      const hit = SfxHit(
        sound: 1,
        name: 'air horn',
        kind: SfxSlotKind.preDrop,
        start: 88.5,
        anchor: 91.25,
        end: 91.25,
        drop: 2,
        gainDb: -17.5,
      );
      final r = ZaagResult(
        output: 'out.mp3',
        songBpm: 100,
        kickBpm: 200,
        speed: 1,
        kicksPerBeat: 2,
        key: 'Am',
        kickName: 'Kick',
        kickSemitones: 0,
        sections: 1,
        drops: 1,
        seconds: 1,
        stats: const RenderStats(0, 0, 0, 0, 0),
        sfxHits: [hit.toJson()],
      );
      final m = _json(zaagResultToMap(r));
      final back = zaagResultFromMap(m);
      expect(back.sfxHits, [hit.toJson()]);
      final h = SfxHit.fromJson(back.sfxHits.single)!;
      expect(h.kind, SfxSlotKind.preDrop);
      expect(h.anchor, 91.25);
      expect(h.gainDb, -17.5);
      m.remove('sfxHits');
      expect(zaagResultFromMap(m).sfxHits, isEmpty);
      // Not a list of maps: none.
      m['sfxHits'] = 'x';
      expect(zaagResultFromMap(m).sfxHits, isEmpty);
    });
    // --- end Sound FX ---
  });
}
