// The controls of the kicks a style can have (its flavors): the question of
// the simple view, "Hear it" going through them, the rows of the advanced
// view, the line of a finished edit, and the choice for one part in the
// editor with its keyboard.
//
// Nothing here goes by what the flavors sound like or are called.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/pages/zaag_tuning.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_key_bank.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_piano.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_simple.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_take_kicks.dart';
import 'package:viper4windows/services/zaag/zaag_taste.dart';
import 'package:viper4windows/services/zaag/zaag_taster.dart';

import 'zaag_flavor_test.dart' show fresh, song;
import 'zaag_plan_checks.dart' show zaagTempDir;

const _single = ['Terror', 'Uptempo', 'Hardstyle'];

/// An edit of four drops in [style] as the service gives it back: with the
/// pools of every style that has flavors.
ZaagResult made(
  String dir,
  String style, {
  String kick = kAutoFlavor,
  void Function(ZaagOptions o)? change,
  List<ZaagOptions> mix = const [],
}) {
  final o = fresh(style)..kickFlavor = kick;
  change?.call(o);
  final a = song(o.targetBpm);
  final own = o.ownKickOf(o);
  final pools = [
    ?own,
    if (o.ownPools)
      for (final k in ownKicks.values)
        if (k != own) k,
  ];
  final names = [
    if (own == null) 'Kick 01',
    for (final k in pools)
      for (final b in SynthBank.of(k)) b.name,
  ];
  final banks = own?.banks.length ?? 1;
  final plan = planKicks(
    a,
    1,
    o,
    take: 5,
    banks: banks,
    bankNames: names,
    mix: mix,
    styleLib: presetLibrary(),
    picks: {
      for (final k in ownKicks.values)
        k.voice: pickFlavor(
          k,
          songFacts(a, 1),
          take: 5,
          chosen: k == own ? kick : kAutoFlavor,
        ),
    },
  );
  return ZaagResult(
    output: '$dir/Song (Zaag Edit).mp3',
    songBpm: o.targetBpm,
    kickBpm: o.targetBpm,
    speed: 1,
    kicksPerBeat: 1,
    key: 'Am',
    kickName: [
      for (final b in {for (final h in plan.hits) h.bank}.toList()..sort())
        names[b],
    ].join(' / '),
    kickSemitones: 0,
    sections: plan.kickSections.length,
    drops: plan.kickSections.length,
    seconds: 1,
    stats: const RenderStats(0, 0, 0, 0, 0),
    input: '$dir/Song.mp3',
    analysis: a.toJson(),
    options: o.toJson(),
    mix: [for (final m in mix) m.toJson()],
    style: style,
    take: 5,
    banks: banks,
    bankNames: names,
    picks: plan.picks,
    envelope: List.filled(400, -20.0),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final z = ZaagService.instance;
  final kick = simpleQuestion('kick');
  late Directory dir;
  late Taster taster;
  final asked = <ZaagOptions>[];

  setUpAll(() {
    dir = zaagTempDir('zaag_flavor_ui_');
    z
      ..settingsPath = '${dir.path}/zaag.json'
      ..libraryDir = '${dir.path}/library'
      ..builtInDir = '${dir.path}/builtin'
      ..load(force: true);
  });

  void style(String name) {
    z.applyPreset(presetNamed(name)!);
    z.startOver();
  }

  setUp(() {
    z
      ..styleMix = []
      ..userStyles = []
      ..userStyle = ''
      ..picked = null
      ..result = null
      ..edits = null
      ..tuneAdvanced = false
      ..tuneMore = false
      ..tuneWide = false
      ..tuneOpen = {}
      ..editorEasy = true
      ..editorMore = false
      ..editorCollapsed = false
      ..editorPiano = PianoPrefs();
    style('Uptempo');
    asked.clear();
    const ch = MethodChannel('test/flavor-taste');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, (_) async => null);
    taster = Taster(
      channel: ch,
      make: (o, {required base, songBpm}) async {
        asked.add(o);
        return Taste(Float32List(200)..[0] = 0.5, 1, o.targetBpm);
      },
    );
  });
  tearDown(() {
    z
      ..result = null
      ..edits = null;
  });

  Future<void> show(WidgetTester t, Widget child, Size size) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(FluentApp(theme: FluentThemeData.dark(), home: child));
    await t.pump();
  }

  Future<void> card(WidgetTester t, [double width = 1200]) => show(
    t,
    SingleChildScrollView(
      child: ListenableBuilder(
        listenable: z,
        builder: (_, _) => ZaagTuningCard(service: z, taster: taster),
      ),
    ),
    Size(width, 7000),
  );

  Future<void> close(WidgetTester t) async {
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    taster.stop();
    await t.pump(const Duration(seconds: 8));
  }

  Finder tile(int i) => find.byKey(ValueKey('zaag-tile-kick-$i'));

  group('Which kick?', () {
    test('asked where the style has several and the engine plays them', () {
      for (final p in zaagPresets) {
        final o = fresh(p.name);
        expect(kick.asked(o), ownKicks.containsKey(p.name), reason: p.name);
        expect(kick.asked(o..kickEngine = KickEngine.p43), isFalse);
      }
      final o = fresh('Terror');
      expect(kick.asked(o..kickSound = KickSound3.values.last), isFalse);
      expect(kick.selected(o, o), 0);
      final other = fresh('Terror')..kickSource = KickSource.recorded;
      expect(kick.asked(other), isFalse);
    });

    test('its answers are the style\'s, Auto first, each its own picture', () {
      for (final own in ownKicks.values) {
        final o = fresh(own.voice);
        final list = kick.choicesOf(o);
        expect(list.map((c) => c.label), own.choices.map((c) => c.label));
        expect(list.first.label, 'Auto');
        expect({for (final c in list) c.icon}, hasLength(list.length));
        for (final c in list) {
          expect(
            File('assets/icons3d/${c.icon}.png').existsSync(),
            isTrue,
            reason: '${own.voice} ${c.label}: ${c.icon}',
          );
        }
        for (final (i, c) in list.indexed) {
          c.apply(o, o);
          expect(o.kickFlavor, own.choices[i].id);
          expect(kick.selected(o, o), i);
        }
        // One of another style is Auto.
        o.kickFlavor = ownKicks.values
            .firstWhere((k) => k != own)
            .flavors
            .first
            .id;
        expect(kick.selected(o, o), 0);
      }
    });

    test('new names get a picture too, never one twice', () {
      final list = [
        const FlavorChoice(kAutoFlavor, 'Auto', ''),
        for (var i = 0; i < 9; i++) FlavorChoice('new_$i', 'New $i', ''),
      ];
      final icons = kickIcons(list);
      expect(icons.toSet(), hasLength(10));
      for (final i in icons) {
        expect(File('assets/icons3d/$i.png').existsSync(), isTrue, reason: i);
      }
    });

    test('Surprise me: every kick comes up, Auto the most', () {
      for (final name in ownKicks.keys) {
        final base = fresh(name), o = fresh(name);
        final r = math.Random(4);
        final seen = <String, int>{};
        for (var i = 0; i < 300; i++) {
          surpriseMe(o, base, r, more: false);
          seen[o.kickFlavor] = (seen[o.kickFlavor] ?? 0) + 1;
        }
        expect(seen.keys.toSet(), {
          for (final c in ownKicks[name]!.choices) c.id,
        });
        for (final e in seen.entries) {
          if (e.key != kAutoFlavor) {
            expect(e.value, lessThan(seen[kAutoFlavor]!));
          }
        }
      }
      // Nothing is set where it isn't asked.
      final base = fresh('Frenchcore'), o = fresh('Frenchcore');
      final r = math.Random(4);
      for (var i = 0; i < 40; i++) {
        surpriseMe(o, base, r);
        expect(o.kickFlavor, kAutoFlavor);
      }
    });

    testWidgets('a tile picks it, another style starts on Auto', (t) async {
      style('Terror');
      await card(t);
      expect(find.text('Which kick?'), findsOneWidget);
      final own = ownKicks['Terror']!;
      expect(tile(own.choices.length - 1), findsOneWidget);
      expect(tile(own.choices.length), findsNothing);
      await t.tap(tile(2));
      await t.pumpAndSettle();
      expect(z.options.kickFlavor, own.choices[2].id);
      expect(find.text(own.choices[2].help), findsOneWidget);
      expect(z.styleState.modified, isTrue);
      await t.tap(tile(0));
      await t.pumpAndSettle();
      expect(z.styleState.modified, isFalse);
      await t.tap(tile(1));
      await t.pumpAndSettle();
      z.applyPreset(presetNamed('Hardstyle')!);
      await t.pumpAndSettle();
      expect(z.options.kickFlavor, kAutoFlavor);
      expect(
        find.text(ownKicks['Hardstyle']!.choices.last.label),
        findsOneWidget,
      );
      z.applyPreset(presetNamed('Frenchcore')!);
      await t.pumpAndSettle();
      expect(find.text('Which kick?'), findsNothing);
      expect(tile(0), findsNothing);
      z.applyPreset(presetNamed(kMixUpStyle)!);
      await t.pumpAndSettle();
      expect(find.text('Which kicks, in what order?'), findsOneWidget);
      await close(t);
    });

    test('tiles: all in one row, or rows of about the same number', () {
      for (var n = 1; n <= 12; n++) {
        for (final w in [330.0, 480.0, 700.0, 1100.0, 2200.0]) {
          final c = tileColumns(n, w);
          expect(c, inInclusiveRange(1, n));
          // Wide enough for a name, and no row left with one or two.
          expect((w - 7 * (c - 1)) / c, greaterThanOrEqualTo(89));
          final rows = (n / c).ceil();
          expect(rows * c - n, lessThan(c));
          if (n > 4 && w > 450) expect(n - (rows - 1) * c, greaterThan(1));
        }
      }
    });

    for (final width in [480.0, 760.0, 1300.0]) {
      testWidgets('fits at $width px in both views, a beat on', (t) async {
        for (final name in ownKicks.keys) {
          style(name);
          z.setTuneAdvanced(false);
          await card(t, width);
          await t.tap(find.byKey(const ValueKey('zaag-taste')));
          await t.pump(const Duration(milliseconds: 50));
          await t.pump(const Duration(milliseconds: 600));
          expect(find.textContaining('You hear: '), findsOneWidget);
          final wide = {
            for (var i = 0; i < ownKicks[name]!.choices.length; i++)
              t.getSize(tile(i)).width.round(),
          };
          expect(wide, hasLength(1), reason: '$name $width');
          expect(t.takeException(), isNull, reason: '$name $width');
          z
            ..tuneOpen = {'kick', 'rhythm'}
            ..setTuneAdvanced(true);
          await t.pump(const Duration(milliseconds: 600));
          expect(find.textContaining('You hear: '), findsOneWidget);
          await close(t);
        }
      });
    }
  });

  group('Hear it', () {
    test('on Auto: the one that suits the tempo, then each of the others', () {
      for (final own in ownKicks.values) {
        final o = fresh(own.voice);
        final ids = tasteFlavors(o);
        expect(ids.toSet(), {for (final c in own.choices.skip(1)) c.id});
        expect(ids, hasLength(own.choices.length - 1));
        expect(tasteFlavors(o..kickFlavor = ids.last), isEmpty);
        // What it starts with is what Auto itself would play.
        final auto = fresh(own.voice), named = fresh(own.voice);
        named.kickFlavor = ids.first;
        expect(tasteKey(auto, auto), tasteKey(named, named));
      }
      expect(tasteFlavors(fresh('Frenchcore')), isEmpty);
    });

    testWidgets('pressed again it plays the next one, a pick stays', (t) async {
      style('Terror');
      await card(t);
      final ids = tasteFlavors(z.options);
      final button = find.byKey(const ValueKey('zaag-taste'));
      Future<void> press(Finder f) async {
        await t.tap(f);
        await t.pump(const Duration(milliseconds: 50));
        await t.pump(const Duration(milliseconds: 200));
      }

      for (var i = 0; i <= ids.length; i++) {
        await press(button);
        final id = ids[i % ids.length];
        expect(asked.last.kickFlavor, id);
        expect(
          find.text('You hear: ${flavorLabel('Terror', id)}'),
          findsOneWidget,
        );
        await press(button);
        expect(taster.on, isFalse);
        expect(find.textContaining('You hear: '), findsNothing);
      }
      // The settings stay on Auto.
      expect(z.options.kickFlavor, kAutoFlavor);
      // While it plays: the next one, and another setting keeps the kick.
      await press(button);
      final at = ids.indexOf(asked.last.kickFlavor);
      await press(find.byKey(const ValueKey('zaag-taste-next')));
      expect(asked.last.kickFlavor, ids[(at + 1) % ids.length]);
      await press(find.byKey(const ValueKey('zaag-tile-power-3')));
      expect(asked.last.power, KickPower.max);
      expect(asked.last.kickFlavor, ids[(at + 1) % ids.length]);
      // The user's own: that one, every time.
      await press(tile(1));
      final mine = ownKicks['Terror']!.choices[1].id;
      expect(asked.last.kickFlavor, mine);
      expect(find.textContaining('You hear: '), findsNothing);
      await press(button);
      await press(button);
      expect(asked.last.kickFlavor, mine);
      await close(t);
    });

    testWidgets('picking what plays: no beat anew, nothing left to step', (
      t,
    ) async {
      style('Hardstyle');
      await card(t);
      await t.tap(find.byKey(const ValueKey('zaag-taste')));
      await t.pump(const Duration(milliseconds: 50));
      final n = asked.length;
      z.updateSimple((o) => o.kickFlavor = tasteFlavors(o).first);
      await t.pump(const Duration(milliseconds: 300));
      expect(asked, hasLength(n));
      expect(find.textContaining('You hear: '), findsNothing);
      await close(t);
    });
  });

  group('Advanced', () {
    Finder combo(String label) => find.descendant(
      of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first,
      matching: find.byType(ComboBox<String>),
    );

    testWidgets('Kick flavor and its rhythm, and back', (t) async {
      style('Uptempo');
      z
        ..tuneAdvanced = true
        ..tuneOpen = {'kick', 'rhythm'};
      await card(t);
      final own = ownKicks['Uptempo']!;
      expect(combo('Kick flavor'), findsOneWidget);
      // (Under Kick sound.)
      expect(
        t.getTopLeft(find.text('Kick flavor')).dy,
        greaterThan(t.getTopLeft(find.text('Kick sound').last).dy),
      );
      expect(find.text(own.choices.first.help), findsOneWidget);
      await t.tap(combo('Kick flavor'));
      await t.pumpAndSettle();
      for (final c in own.choices) {
        expect(find.text(c.label), findsWidgets);
      }
      await t.tap(find.text(own.choices[2].label).last);
      await t.pumpAndSettle();
      expect(z.options.kickFlavor, own.choices[2].id);
      expect(find.text(own.choices[2].help), findsOneWidget);
      expect(find.text('1 changed'), findsOneWidget);
      expect(zaagSummary(z, const []), contains(own.choices[2].label));
      expect(zaagSummary(z, const []), contains('the kick\'s own rhythm'));
      await t.tap(find.byKey(const ValueKey('zaag-back-Kick flavor')));
      await t.pumpAndSettle();
      expect(z.options.kickFlavor, kAutoFlavor);
      expect(z.styleState.modified, isFalse);
      // Its rhythm.
      await t.tap(find.text('The kick\'s own rhythm'));
      await t.pumpAndSettle();
      expect(z.options.flavorRhythm, isFalse);
      expect(zaagSummary(z, const []), isNot(contains('own rhythm')));
      await t.tap(
        find.byKey(const ValueKey('zaag-back-The kick\'s own rhythm')),
      );
      await t.pumpAndSettle();
      expect(z.options.flavorRhythm, isTrue);
      // A pattern of the user's wins: the switch is off and says so.
      z.update((o) => o.pattern = KickPattern.gallop);
      await t.pumpAndSettle();
      expect(find.textContaining('Rhythm: they play.'), findsOneWidget);
      await t.tap(find.text('The kick\'s own rhythm'));
      await t.pumpAndSettle();
      expect(z.options.flavorRhythm, isTrue);
      await close(t);
    });

    testWidgets('only where there are flavors; orders for Mix up', (t) async {
      z
        ..tuneAdvanced = true
        ..tuneOpen = {'kick'};
      style('Frenchcore');
      await card(t);
      expect(find.text('Kick engine'), findsOneWidget);
      expect(find.text('Kick flavor'), findsNothing);
      expect(find.text('The kick\'s own rhythm'), findsNothing);
      style('Terror');
      await t.pumpAndSettle();
      expect(find.text('Kick flavor'), findsOneWidget);
      z.update((o) => o.kickEngine = KickEngine.p43);
      await t.pumpAndSettle();
      expect(find.text('Kick flavor'), findsNothing);
      style(kMixUpStyle);
      await t.pumpAndSettle();
      expect(find.text('Kick order'), findsOneWidget);
      expect(find.text('Kick flavor'), findsNothing);
      // Found by the name of a kick.
      await t.enterText(
        find.byKey(const ValueKey('zaag-tune-find')),
        ownKicks[kMixUpStyle]!.plans.last.label,
      );
      await t.pumpAndSettle();
      expect(find.text('Kick order'), findsOneWidget);
      expect(find.text('Kick engine'), findsNothing);
      await close(t);
    });

    test('a kick of another style, or one that is gone, shows as Auto', () {
      style('Terror');
      z.update((o) => o.kickFlavor = 'no_such_kick');
      expect(zaagSummary(z, const []), isNot(contains('"')));
    });
  });

  group('the finished edit', () {
    test('says which kick, and who picked it', () {
      for (final name in _single) {
        final own = ownKicks[name]!;
        final r = made(dir.path, name);
        final lead = own.flavor(r.picks[name]!.id)!.label;
        final line = kickFlavorLine(r)!;
        expect(line, startsWith('Kick flavor: $lead, picked by Auto.'));
        for (final n in kickNames(r)) {
          expect(line, contains(n));
        }
        // (Names, not banks: no tone numbers.)
        expect(kickNames(r).join(), isNot(contains('·')));
        final id = own.flavors.last.id;
        expect(
          kickFlavorLine(made(dir.path, name, kick: id)),
          'Kick flavor: ${own.flavors.last.label}, picked by you.',
        );
        expect(
          kickFlavorLine(
            made(dir.path, name, change: (o) => o.kickEngine = KickEngine.p43),
          ),
          isNull,
        );
      }
      final mixed = made(dir.path, kMixUpStyle);
      final plan = ownKicks[kMixUpStyle]!.plan(mixed.picks[kMixUpStyle]!.id)!;
      expect(
        kickFlavorLine(mixed),
        'Kick order: ${plan.label}, picked by Auto.',
      );
      expect(kickFlavorLine(made(dir.path, 'Frenchcore')), isNull);
    });

    test('by turns with another style: one for each', () {
      final r = made(dir.path, 'Terror', mix: [fresh('Uptempo')]);
      expect(kickFlavorLine(r), startsWith('Kick flavors: '));
      expect(kickFlavorLine(r), contains('(Terror)'));
      expect(kickFlavorLine(r), contains('(Uptempo)'));
    });

    testWidgets('on the page, with the new style among the others', (t) async {
      style(kMixUpStyle);
      z.result = made(dir.path, kMixUpStyle);
      await show(t, const ZaagPage(), const Size(1240, 6000));
      expect(find.textContaining('Kick order: '), findsOneWidget);
      // The tempo and the names of its kicks: two lines, two labels.
      expect(find.textContaining('Kicks: '), findsOneWidget);
      expect(find.textContaining('Kick sounds: '), findsOneWidget);
      expect(find.widgetWithText(HoverButton, kMixUpStyle), findsWidgets);
      expect(styleIcon(kMixUpStyle), isNot('heart'));
      await close(t);
    });
  });

  group('the editor', () {
    ZaagEditorController at(int part) {
      final c = ZaagEditorController(z);
      c.selectPartAt(c.parts.where((p) => p.kicks).elementAt(part).from);
      return c;
    }

    Part drop(ZaagEditorController c, int n) =>
        c.parts.where((p) => p.kicks).elementAt(n);

    test('a kick for one part: heard in it, undone in one step', () {
      for (final name in ownKicks.keys) {
        style(name);
        // (A quick row is played by another kick where this one can't.)
        z.options.extraGallops = ExtraGallops.off;
        z
          ..edits = null
          ..result = made(dir.path, name);
        final c = at(1);
        final own = ownKicks[name]!;
        expect(c.partFlavorChoices.map((x) => x.id), [
          for (final x in own.partChoices) x.id,
        ]);
        expect(c.partFlavor, kAutoFlavor);
        expect(c.pickedFlavor(drop(c, 1)), isNull);
        final was = c.flavorsOfPart(drop(c, 1));
        final before = c.flavorsOfPart(drop(c, 0));
        for (final f in own.flavors) {
          if (own.between.contains(f)) continue;
          c.setPartFlavor(f.id);
          expect(c.partFlavor, f.id);
          expect(c.shownFlavors, [f.label], reason: name);
          expect(c.pickedFlavor(drop(c, 1)), f.label);
          expect(c.flavorsOfPart(drop(c, 0)), before);
          c.undo();
          expect(c.partFlavor, kAutoFlavor);
          expect(c.flavorsOfPart(drop(c, 1)), was);
        }
        c.dispose();
      }
    });

    test('the keys and what is recorded sound like the part', () {
      for (final name in ownKicks.keys) {
        style(name);
        z
          ..edits = null
          ..result = made(dir.path, name);
        final c = at(1);
        final own = ownKicks[name]!;
        for (final f in own.flavors.where((f) => !own.between.contains(f))) {
          c.setPartFlavor(f.id);
          final p = drop(c, 1);
          for (var bar = 4 * p.from; bar < 4 * p.to; bar++) {
            for (final beat in [0.0, 1.5, 3.0]) {
              final pos = 4 * bar + beat;
              final key = KeyKicks.at(c, kickTimeOf(c.a, pos));
              final why = '$name ${f.label} bar $bar beat $beat';
              expect(
                c.plan.flavorOf(key.like)?.id,
                f.id,
                reason: 'the key, $why',
              );
              expect(key.short, closeTo(f.len.tap * c.a.beatSec, 1e-6));
              for (final long in [false, true]) {
                final landed = landKicks(
                  a: c.a,
                  plan: c.plan,
                  take: Take(
                    id: 1,
                    kind: TakeKind.kicks,
                    notes: [
                      TakeNote(pos, long ? 2 : 0.2, kSongNote, long: long),
                    ],
                  ),
                );
                expect(
                  c.plan.flavors[landed.single.snap!.bank]?.id,
                  f.id,
                  reason: 'recorded, $why',
                );
              }
            }
          }
        }
        c.dispose();
      }
    });

    test('nothing picked: the choices all drops share, else none', () {
      z.result = made(dir.path, 'Terror');
      style('Terror');
      final c = ZaagEditorController(z);
      expect(c.partFlavorChoices, isNotEmpty);
      c.selectPartAt(0);
      expect(c.partFlavorChoices, isEmpty);
      c.selectPartAt(drop(c, 1).from);
      c.setPartStyle('Frenchcore');
      expect(c.partFlavorChoices, isEmpty);
      c.clearSelection();
      expect(c.partFlavorChoices, isEmpty);
      c.dispose();
    });

    for (final easy in [true, false]) {
      testWidgets(
        'the choice in the ${easy ? 'quick changes' : 'part panel'}',
        (t) async {
          style('Terror');
          z
            ..result = made(dir.path, 'Terror')
            ..editorEasy = easy;
          final c = at(1);
          final part = drop(c, 1);
          final seconds = c.starts[part.from] + 2;
          c.dispose();
          await show(
            t,
            ScaffoldPage.scrollable(
              children: [ZaagEditor(service: z, player: _Quiet())],
            ),
            const Size(1400, 2600),
          );
          final a = Analysis.fromJson(z.result!.analysis!);
          final tl = t.getRect(find.byKey(const ValueKey('zaag-timeline')));
          await t.tapAt(
            Offset(
              tl.left + seconds / a.duration * tl.width,
              tl.top + TimelineLanes.partsTop + 12,
            ),
          );
          await t.pump();
          final own = ownKicks['Terror']!;
          String? now() => z.edits == null
              ? null
              : runEdit(z.edits, part.from, part.to).flavor;
          if (easy) {
            expect(
              find.byKey(const ValueKey('zaag-part-flavor')),
              findsNothing,
            );
            await t.tap(find.byKey(const ValueKey('zaag-quick-flavor-next')));
            await t.pump(const Duration(milliseconds: 50));
            expect(now(), own.partChoices[1].id);
            await t.tap(find.byKey(const ValueKey('zaag-quick-flavor')));
          } else {
            await t.tap(
              find.descendant(
                of: find.byKey(const ValueKey('zaag-part-flavor')),
                matching: find.byType(ComboBox<String>),
              ),
            );
          }
          await t.pumpAndSettle();
          await t.tap(find.text(own.partChoices[2].label).last);
          await t.pumpAndSettle();
          expect(now(), own.partChoices[2].id);
          expect(find.textContaining('Remake (4 changes)'), findsOneWidget);
          if (!easy) {
            expect(find.text(own.partChoices[2].help), findsOneWidget);
            // "Reset sound" takes it back too.
            await t.tap(find.text('Reset sound'));
            await t.pumpAndSettle();
            expect(now(), isNull);
          }
          await t.tap(find.text('Undo'));
          await t.pumpAndSettle();
          expect(now(), own.partChoices[easy ? 1 : 2].id);
          await close(t);
        },
      );
    }
  });
}

/// A player that plays nothing.
class _Quiet extends ZaagPlayer {
  @override
  bool get ready => true;
  @override
  bool get playing => true;
  @override
  Future<void> load(
    String ffmpeg,
    String file, {
    bool keepPrevious = false,
  }) async {}
  @override
  Future<void> play({double? from}) async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> seek(double seconds) async {}
  @override
  Future<void> playHit(Float32List pcm) async {}
  @override
  Future<void> stopHit() async {}
}
