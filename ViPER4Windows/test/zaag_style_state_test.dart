// Which style the settings are: the picked style stays highlighted, a
// change marks it "(modified)" and Reset brings it back.
import 'dart:convert';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_figures.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_hold_mix.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_kick_voice.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_plan_checks.dart';

ZaagOptions _preset(String name) {
  final o = ZaagOptions();
  presetNamed(name)!.apply(o);
  return o;
}

void main() {
  // Never read or write the real settings or the user's library.
  setUpAll(() {
    final d = zaagTempDir('zaag_style_state_');
    ZaagService.instance
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
  });

  test('every preset matches itself, also after a save and load', () {
    for (final p in zaagPresets) {
      final o = _preset(p.name);
      expect(presetMatches(p, o), isTrue, reason: p.name);
      final back = ZaagOptions.fromJson(
        jsonDecode(jsonEncode(o.toJson())) as Map,
      );
      expect(presetMatches(p, back), isTrue, reason: p.name);
      final s = styleStateOf(back, const []);
      expect(s.base, p.name);
      expect(s.modified, isFalse);
      expect(presetDiff(back, p), isEmpty);
      // No other preset is the same.
      for (final q in zaagPresets) {
        if (q != p) expect(presetMatches(q, o), isFalse, reason: q.name);
      }
    }
  });

  test(
    'settings saved before 2.15 (no arrangement keys) match their style',
    () {
      const newKeys = [
        'randomize',
        'intro',
        'opener',
        'buildStyle',
        'dropLen',
        'breakLen',
        'stopAmount',
      ];
      final setsLengths = <String>[];
      for (final p in zaagPresets) {
        final j = _preset(p.name).toJson();
        for (final k in newKeys) {
          j.remove(k);
        }
        final old = ZaagOptions.fromJson(jsonDecode(jsonEncode(j)) as Map);
        // Two of the new styles set a drop or break length (they came after
        // these keys, so no old file has them without the keys).
        if (!presetMatches(p, old)) {
          setsLengths.add(p.name);
          continue;
        }
        final s = styleStateOf(old, const []);
        expect((s.base, s.modified), (p.name, false), reason: p.name);
      }
      expect(setsLengths, ['Euphoric hardstyle', 'Tekk bounce']);
    },
  );

  test('every saved option reads as one change from its style', () {
    final base = _preset('Uptempo');
    // A different value for each saved key (the tempo keys are one change,
    // the style's name none).
    final change = <String, void Function(ZaagOptions)>{
      'feel': (o) => o.feel = TempoFeel.half,
      'pitchWithSpeed': (o) => o.pitchWithSpeed = true,
      'amount': (o) => o.amount = KickAmount.whole,
      'kickDb': (o) => o.kickDb = 3,
      'sidechain': (o) => o.sidechain = 0.2,
      'builds': (o) => o.builds = false,
      'dropStops': (o) => o.dropStops = false,
      'followChords': (o) => o.followChords = false,
      'variety': (o) => o.variety = KickVariety.one,
      'fills': (o) => o.fills = Fills.lots,
      'pattern': (o) => o.pattern = KickPattern.gallop,
      'ending': (o) => o.ending = Ending.fade,
      'variation': (o) => o.variation = Variation.wild,
      'vocalDb': (o) => o.vocalDb = 7,
      'vocalAhead': (o) => o.vocalAhead = 6,
      'vocalPump': (o) => o.vocalPump = VocalPump.strong,
      'songPlace': (o) => o.songPlace = SongPlace.front,
      'kicks': (o) => o.kicks = KickKind.tekk,
      'structure': (o) => o.structure = Structure.tight,
      'pauses': (o) => o.pauses = Pauses.chops,
      'tone': (o) => o.tone = KickTone.dark,
      'groove': (o) => o.groove = Groove.broken,
      'ratio': (o) => o.ratio = TempoRatio.related,
      'switchUp': (o) => o.switchUp = true,
      'randomize': (o) => o.randomize = Randomize.off,
      'intro': (o) => o.intro = IntroStyle.kicks,
      'opener': (o) => o.opener = DropOpen.filtered,
      'buildStyle': (o) => o.buildStyle = BuildStyle.climb,
      'dropLen': (o) => o.dropLen = DropLength.long,
      'breakLen': (o) => o.breakLen = BreakLength.short,
      'stopAmount': (o) => o.stopAmount = StopAmount.fewer,
      'perc': (o) => o.perc = Percussion.full,
      'percDb': (o) => o.percDb = -4,
      'kickSub': (o) => o.kickSub = true,
      'pump': (o) => o.pump = Pump.hold,
      'melody': (o) => o.melody = KickMelody.low,
      'power': (o) => o.power = KickPower.max,
      'longKicks': (o) => o.longKicks = LongKicks.always,
      'longSound': (o) => o.longSound = LongSound.razor,
      'kickSource': (o) => o.kickSource = KickSource.recorded,
      'latinVoice': (o) => o.latinVoice = LatinVoice.swing,
      'growlEngine': (o) => o.growlEngine = GrowlEngine.v1,
      'growlBass': (o) => o.growlBass = GrowlBass.off,
      'kickEngine': (o) => o.kickEngine = KickEngine.v3,
      'kickSound': (o) => o.kickSound = KickSound3.gated,
      'screech': (o) => o.screech = true,
    };
    expect(
      change.keys.toSet(),
      base.toJson().keys.toSet().difference({
        'targetBpm',
        'minBpm',
        'maxBpm',
        'style',
        ...kAppWideOptions,
      }),
      reason: 'a saved option without a change here',
    );
    final p = presetNamed('Uptempo')!;
    for (final e in change.entries) {
      final o = ZaagOptions.fromJson(base.toJson());
      e.value(o);
      expect(presetDiff(o, p), hasLength(1), reason: e.key);
    }
  });

  test('a change marks the style modified; changing it back clears it', () {
    final o = _preset('Terror');
    o.fills = Fills.off;
    var s = styleStateOf(o, const []);
    expect(s.base, 'Terror');
    expect(s.modified, isTrue);
    final diff = presetDiff(o, presetNamed('Terror')!);
    expect(diff, hasLength(1));
    expect(diff.single, contains(Fills.off.label));
    expect(styleDisplay(s), 'Terror (modified)');
    o.fills = Fills.some;
    s = styleStateOf(o, const []);
    expect(s.modified, isFalse);
    expect(styleDisplay(s), 'Terror');
  });

  test('the kick tempo and its range are one change', () {
    final o = _preset('Terror')..setKickTempo(170);
    expect(presetDiff(o, presetNamed('Terror')!), ['Kick tempo 170 BPM']);
    final r = _preset('Terror')..maxBpm = 190;
    expect(presetDiff(r, presetNamed('Terror')!), [
      'Kick tempo range 140-190 BPM',
    ]);
  });

  test('settings saved without a style name find their preset', () {
    final o = _preset('Hard')..style = '';
    final s = styleStateOf(o, const []);
    expect(s.base, 'Hard');
    expect(s.modified, isFalse);
  });

  test('settings that are no preset are Custom', () {
    final o = ZaagOptions(targetBpm: 177);
    final s = styleStateOf(o, const []);
    expect(s.base, '');
    expect(s.modified, isFalse);
    expect(styleDisplay(s), 'Custom');
  });

  test('the mix shows after the style; switch-up has none', () {
    final o = _preset('Terror');
    expect(
      styleDisplay(styleStateOf(o, const ['Zaagahton'])),
      'Terror → Zaagahton',
    );
    final sw = _preset('Switch-up');
    final s = styleStateOf(sw, const ['Zaagahton']);
    expect(s.mix, isEmpty);
    expect(styleDisplay(s), 'Switch-up');
  });

  test('the style name is never cleared (the mix keeps its reference)', () {
    final z = ZaagService.instance;
    z.options = _preset('Terror');
    z.update((o) => o.fills = Fills.off);
    expect(z.options.style, 'Terror');
    expect(z.styleState.modified, isTrue);
    z.resetStyle();
    expect(z.options.style, 'Terror');
    expect(z.styleState.modified, isFalse);
    expect(z.options.fills, Fills.some);
  });

  group('my styles', () {
    late ZaagService z;
    setUp(() {
      z = ZaagService.instance..load();
      z.userStyles = [];
      z.userStyle = '';
      z.options = _preset('Terror')..fills = Fills.lots;
      z.styleMix = ['Zaagahton'];
    });

    test('save, pick, change, and a built-in pick clears it', () {
      expect(z.saveUserStyle('Night drive'), isNull);
      var s = z.styleState;
      expect(
        (s.base, s.user, s.modified, s.mix),
        ('Night drive', true, false, const <String>[]),
      );
      expect(styleDisplay(s), 'Night drive');
      expect(styleTag(s), 'Night drive');
      // Its options keep the built-in style they come from.
      expect(z.activeUserStyle!.options['style'], 'Terror');

      z.update((o) => o.kickDb = 3);
      s = z.styleState;
      expect(s.modified, isTrue);
      expect(styleTag(s), 'Custom Night drive');
      expect(z.changesFromStyle, ['Kick level +3 dB']);
      z.resetStyle();
      expect(z.styleState.modified, isFalse);
      expect(z.options.kickDb, 1);

      // Another mix changes it too.
      z.toggleMix('Hard');
      expect(z.styleState.modified, isTrue);
      expect(z.styleState.mix, ['Zaagahton', 'Hard']);

      z.applyPreset(presetNamed('Hard')!);
      expect(z.userStyle, '');
      expect(z.styleState.base, 'Hard');
      expect(z.styleState.user, isFalse);

      z.applyUserStyle(z.userStyles.single);
      expect(z.options.fills, Fills.lots);
      expect(z.styleMix, ['Zaagahton']);
      expect(z.styleState.modified, isFalse);
    });

    test('saved, loaded, renamed and deleted', () {
      z.saveUserStyle('Night drive');
      z.options = _preset('Hard');
      z.styleMix = [];
      z.saveUserStyle('Second');
      final saved = [for (final u in z.userStyles) u.toJson()];
      z.userStyles = [];
      z.userStyle = '';
      z.load(force: true);
      expect([for (final u in z.userStyles) u.toJson()], saved);
      expect(z.userStyle, 'Second');

      // Same name: replaced, not added.
      z.saveUserStyle('second');
      expect(z.userStyles.length, 2);
      expect(z.renameUserStyle('Night drive', 'Second'), isNotNull);
      expect(z.renameUserStyle('Night drive', 'Late drive'), isNull);
      expect(z.userStyles.first.name, 'Late drive');
      z.deleteUserStyle('second');
      expect(z.userStyles.map((u) => u.name), ['Late drive']);
      expect(z.userStyle, '');
      // The settings stay as they were.
      expect(z.options.style, 'Hard');
    });

    test('a saved style named like a built-in one added since is renamed '
        'on load (picked or not), so the two never share a file tag', () {
      final mine = _preset('Uptempo')..kickDb = 2;
      final saved = {
        'options': mine.toJson(),
        'userStyles': [
          {'name': 'Latin zaag', 'options': mine.toJson()},
          {'name': 'latin zaag (mine)', 'options': mine.toJson()},
          {'name': 'HARD', 'options': mine.toJson()},
          {'name': 'Night drive', 'options': mine.toJson()},
        ],
        'userStyle': 'Latin zaag',
      };
      File(z.settingsPath).writeAsStringSync(jsonEncode(saved));
      z.load(force: true);
      expect(z.userStyles.map((u) => u.name), [
        'Latin zaag (mine 2)',
        'latin zaag (mine)',
        'HARD (mine)',
        'Night drive',
      ]);
      // The picked one keeps being picked, under its new name.
      expect(z.userStyle, 'Latin zaag (mine 2)');
      expect(styleTag(z.styleState), 'Latin zaag (mine 2)');
      z.applyPreset(presetNamed('Latin zaag')!);
      expect(styleTag(z.styleState), 'Latin zaag');
      // Written back: a new load reads the new names.
      final back = jsonDecode(File(z.settingsPath).readAsStringSync()) as Map;
      expect((back['userStyles'] as List).first['name'], 'Latin zaag (mine 2)');
      for (final u in z.userStyles) {
        expect(u.name.length, lessThanOrEqualTo(40));
        expect(z.userStyleNameError(u.name, renaming: u.name), isNull);
      }
      z.userStyles = [];
      z.userStyle = '';
      z.save();
    });

    test('names: 1 to 40 characters, never a built-in style, at most 24', () {
      expect(z.userStyleNameError(''), isNotNull);
      expect(z.userStyleNameError('   '), isNotNull);
      expect(z.userStyleNameError('x' * 41), isNotNull);
      expect(z.userStyleNameError('x' * 40), isNull);
      expect(z.userStyleNameError('terror'), isNotNull);
      expect(z.userStyleNameError('Custom'), isNotNull);
      for (var i = 0; i < ZaagService.maxUserStyles; i++) {
        expect(z.saveUserStyle('Style $i'), isNull);
      }
      expect(z.saveUserStyle('One more'), isNotNull);
      // Replacing one is still fine.
      expect(z.saveUserStyle('Style 3'), isNull);
      expect(z.userStyles.length, ZaagService.maxUserStyles);
    });

    test('a style based on Terror keeps Terror\'s mix reference', () {
      z.saveUserStyle('Mine');
      z.applyPreset(presetNamed('Uptempo')!);
      z.applyUserStyle(z.userStyles.single);
      expect(
        identical(mixRefFor(z.options), mixRefFor(_preset('Terror'))),
        isTrue,
      );
    });

    test('a style saved before there were high notes and chops leaves them '
        'as they are set now', () {
      const newer = {'highZaag', 'kickChops', 'holdMix'};
      final old = _preset('Terror').toJson()
        ..removeWhere((k, _) => newer.contains(k));
      final u = UserStyle.fromJson({'name': 'Old', 'options': old})!;
      // (Also once it is written again.)
      final again = UserStyle.fromJson(u.toJson())!;
      z.userStyles = [again];
      for (final (high, chops, mix) in [
        (HighZaag.lots, KickChops.off, HoldMix.classic),
        (HighZaag.some, KickChops.lots, HoldMix.steady),
      ]) {
        z.options = _preset('Hard')
          ..highZaag = high
          ..kickChops = chops
          ..holdMix = mix;
        z.applyUserStyle(again);
        expect(z.options.style, 'Terror');
        expect(
          (z.options.highZaag, z.options.kickChops, z.options.holdMix),
          (high, chops, mix),
        );
        expect(z.styleState.modified, isFalse);
      }
      // One that says what it wants gets that.
      final mine = UserStyle.fromJson({
        'name': 'Mine',
        'options': {
          ...old,
          'highZaag': 'off',
          'kickChops': 'lots',
          'holdMix': 'classic',
        },
      })!;
      z.userStyles = [mine];
      z.applyUserStyle(mine);
      expect(
        (z.options.highZaag, z.options.kickChops, z.options.holdMix),
        (HighZaag.off, KickChops.lots, HoldMix.classic),
      );
    });

    test('a saved style has its own kick vowel, also the usual one', () {
      for (final v in KickVowel.values) {
        z.options = _preset('Terror')..kickVowel = v;
        z.userStyles = [];
        expect(z.saveUserStyle('Mine'), isNull);
        for (final now in KickVowel.values) {
          z.options = _preset('Hard')..kickVowel = now;
          z.applyUserStyle(z.userStyles.single);
          expect(z.options.kickVowel, v, reason: '${v.name} over ${now.name}');
          expect(z.styleState.modified, isFalse);
        }
      }
    });

    test('a built-in style that is gone is dropped from a saved mix', () {
      final u = UserStyle.fromJson({
        'name': 'Old',
        'options': _preset('Terror').toJson(),
        'styleMix': ['Zaagahton', 'Gone style', 'Hard'],
      })!;
      expect(u.styleMix, ['Zaagahton', 'Hard']);
      final kept = UserStyle('Kept', _preset('Terror').toJson(), [
        'Gone style',
        'Hard',
      ]);
      z.userStyles = [kept];
      z.applyUserStyle(kept);
      expect(z.styleMix, ['Hard']);
      expect(z.styleState.modified, isFalse);
      expect(UserStyle.fromJson({'name': '', 'options': {}}), isNull);
      expect(UserStyle.fromJson('nonsense'), isNull);
    });
  });

  group('page', () {
    setUp(() {
      // Loaded first, so the page doesn't load the saved settings over
      // these.
      final z = ZaagService.instance..load();
      z.options = ZaagOptions();
      z.styleMix = [];
      z.userStyles = [];
      z.userStyle = '';
      z.result = null;
    });

    Finder styleButton(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(FilledButton));

    testWidgets('the picked style is highlighted; Reset brings it back', (
      t,
    ) async {
      t.view.physicalSize = const Size(1280, 3600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final z = ZaagService.instance;
      await t.pumpWidget(
        FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
      );
      await t.pump();
      expect(styleButton('Terror'), findsNothing);
      // The style button comes before its style-mixer toggle.
      await t.tap(find.text('Terror').first);
      await t.pump();
      expect(styleButton('Terror'), findsOneWidget);
      expect(find.text('Style: Terror'), findsOneWidget);
      // With Mix styles on, the same buttons add to the mix; the main
      // style's own can't be mixed in again.
      z.setMixOn(true);
      await t.pump();
      await t.tap(find.text('1. Terror'));
      await t.pump();
      expect(z.styleMix, isEmpty);
      await t.tap(find.text('Uptempo').first);
      await t.pump();
      expect(z.styleMix, ['Uptempo']);
      expect(find.text('2. Uptempo'), findsOneWidget);
      // Off again: one style, the mix is gone.
      z.setMixOn(false);
      await t.pump();
      expect(z.styleMix, isEmpty);
      expect(z.mixOn, isFalse);

      z.update((o) => o.fills = Fills.off);
      await t.pump();
      expect(styleButton('Terror'), findsNothing);
      expect(find.textContaining('(modified)'), findsWidgets);
      expect(find.textContaining(Fills.off.label), findsWidgets);
      await t.tap(find.text('Reset to Terror'));
      await t.pump();
      expect(styleButton('Terror'), findsOneWidget);
      expect(z.options.fills, Fills.some);
      expect(t.takeException(), isNull);
      // One button for every preset.
      for (final p in zaagPresets) {
        expect(find.text(p.name), findsOneWidget, reason: p.name);
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  });

  // A zaag.json as 2.14 saved it (before Randomize and the arrangement
  // options): Uptempo with the kick 1 dB up, one saved style of the
  // user's, a style mix.
  test('a 2.14 zaag.json still shows its style, at Randomize Some', () {
    final z = ZaagService.instance;
    final before = (z.settingsPath, z.libraryDir, z.builtInDir);
    addTearDown(() {
      z
        ..settingsPath = before.$1
        ..libraryDir = before.$2
        ..builtInDir = before.$3;
    });
    final d = zaagTempDir('zaag_style_214_');
    z
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
    File(z.settingsPath).writeAsStringSync(_zaagJson214);
    z.load(force: true);

    expect(z.options.randomize, Randomize.some);
    expect(z.options.kickDb, 1);
    expect(z.styleMix, ['Hard']);
    expect(z.userStyle, '');
    final s = z.styleState;
    expect(s.base, 'Uptempo');
    expect(s.user, isFalse);
    expect(s.modified, isTrue);
    expect(s.mix, ['Hard']);
    expect(z.changesFromStyle, ['Kick level +1 dB']);
    z.update((o) => o.kickDb = 0);
    expect(z.styleState.modified, isFalse);

    final u = z.userStyles.single;
    expect(u.name, 'Night drive');
    expect(u.styleMix, ['Zaagahton']);
    expect(u.zaagOptions.randomize, Randomize.some);
    expect(presetMatches(presetNamed('Terror')!, u.zaagOptions), isTrue);
  });
}

const _zaagJson214 = '''
{
  "options": {
    "targetBpm": 200.0,
    "minBpm": 190.0,
    "maxBpm": 220.0,
    "feel": "auto",
    "pitchWithSpeed": false,
    "amount": "auto",
    "kickDb": 1.0,
    "sidechain": 0.55,
    "builds": true,
    "dropStops": true,
    "followChords": true,
    "variety": "perDrop",
    "fills": "some",
    "pattern": "straight",
    "ending": "natural",
    "variation": "lively",
    "vocalDb": 4.0,
    "kicks": "auto",
    "structure": "built",
    "pauses": "some",
    "tone": "open",
    "groove": "onBeat",
    "ratio": "classic",
    "switchUp": false,
    "style": "Uptempo"
  },
  "kick": "auto",
  "useBuiltIn": true,
  "styleMix": [
    "Hard"
  ],
  "bpmHints": {},
  "userStyles": [
    {
      "name": "Night drive",
      "options": {
        "targetBpm": 160.0,
        "minBpm": 150.0,
        "maxBpm": 200.0,
        "feel": "auto",
        "pitchWithSpeed": false,
        "amount": "auto",
        "kickDb": 1.0,
        "sidechain": 0.7,
        "builds": true,
        "dropStops": true,
        "followChords": true,
        "variety": "perPhrase",
        "fills": "some",
        "pattern": "roll",
        "ending": "natural",
        "variation": "lively",
        "vocalDb": 4.0,
        "kicks": "auto",
        "structure": "tight",
        "pauses": "chops",
        "tone": "open",
        "groove": "onBeat",
        "ratio": "classic",
        "switchUp": false,
        "style": "Terror"
      },
      "styleMix": [
        "Zaagahton"
      ]
    }
  ],
  "userStyle": ""
}
''';
