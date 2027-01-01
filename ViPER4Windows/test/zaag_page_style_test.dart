// The style card's newer controls: Groove and Kick ratio in Fine-tune, the
// percussion under the styles, and the user's own saved styles.

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import 'zaag_plan_checks.dart' show zaagTempDir;

void main() {
  // Never read or write the real settings or the user's library.
  setUpAll(() {
    final d = zaagTempDir('zaag_page_style_');
    ZaagService.instance
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
  });

  setUp(() {
    // Loaded first, so the page doesn't load the saved settings over these.
    final z = ZaagService.instance..load();
    z.options = ZaagOptions();
    z.styleMix = [];
    z.userStyles = [];
    z.userStyle = '';
    z.result = null;
    z.tuneAdvanced = true;
    z.tuneOpen = {'drums'};
  });

  Future<void> pumpPage(WidgetTester t, double width) async {
    t.view.physicalSize = Size(width, 5200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
    );
    await t.pump();
  }

  Future<void> pick(WidgetTester t, String current, String item) async {
    await t.ensureVisible(find.text(current));
    await t.tap(find.text(current));
    await t.pumpAndSettle();
    await t.tap(find.text(item).last);
    await t.pumpAndSettle();
  }

  Future<void> pickPerc(WidgetTester t, Percussion p) async {
    await t.ensureVisible(find.byType(ComboBox<Percussion>));
    await t.tap(find.byType(ComboBox<Percussion>));
    await t.pumpAndSettle();
    await t.tap(find.text(p.label).last);
    await t.pumpAndSettle();
  }

  for (final width in [560.0, 1280.0]) {
    testWidgets('groove and kick ratio in Fine-tune at $width px', (t) async {
      final z = ZaagService.instance;
      await pumpPage(t, width);
      await t.tap(find.text('Open all'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Groove'), findsOneWidget);
      expect(find.text('Kick ratio'), findsOneWidget);

      await pick(t, Groove.onBeat.label, Groove.broken.label);
      expect(z.options.groove, Groove.broken);
      expect(find.textContaining('broken kicks'), findsOneWidget);

      await pick(t, TempoRatio.classic.label, TempoRatio.related.label);
      expect(z.options.ratio, TempoRatio.related);
      expect(find.textContaining('kicks at 3:2 when it fits'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('The percussion of Industrial is told as it is', (t) async {
    final z = ZaagService.instance;
    z.applyPreset(presetNamed('Industrial')!);
    await pumpPage(t, 1700);
    // (Its own kicks are the metal; the kit by name has its anvil with all.)
    expect(find.textContaining('a hiss, with steam where'), findsOneWidget);
    expect(find.textContaining('machine hiss and steam'), findsOneWidget);
    expect(find.textContaining('an anvil, clinks and a hiss'), findsNothing);
    expect(find.textContaining('a snare roll up each'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  for (final width in [560.0, 1700.0]) {
    testWidgets('Percussion under Make it yours at $width px', (t) async {
      final z = ZaagService.instance;
      z.applyPreset(presetNamed('Hardstyle')!);
      await pumpPage(t, width);
      expect(t.takeException(), isNull);
      expect(find.text('Percussion'), findsOneWidget);
      expect(find.text(Percussion.style.label), findsOneWidget);
      expect(find.text('Perc level'), findsOneWidget);
      expect(
        find.textContaining('This style plays the Hardstyle kit.'),
        findsOneWidget,
      );
      // Under the style picker.
      final y = t.getTopLeft(find.text('Percussion')).dy;
      expect(y, greaterThan(t.getTopLeft(find.text('Hardstyle').first).dy));
      // Everything open: no copy there, still no overflow.
      await t.tap(find.text('Open all'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Percussion'), findsOneWidget);
      expect(
        t.getTopLeft(find.text('Percussion')).dy,
        greaterThan(t.getTopLeft(find.text('Mix styles')).dy),
      );
      expect(find.text('Perc level'), findsOneWidget);
      expect(find.byType(ComboBox<Percussion>), findsOneWidget);
      // Every kit's name fits the menu (no overflow with the longest), the
      // recorded kits' too, picked and in the open menu.
      for (final p in Percussion.menu) {
        z.update((o) => o.perc = p);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: p.name);
        expect(
          find.descendant(
            of: find.byType(ComboBox<Percussion>),
            matching: find.text(p.label),
          ),
          findsOneWidget,
          reason: p.name,
        );
      }
      await t.ensureVisible(find.byType(ComboBox<Percussion>));
      await t.tap(find.byType(ComboBox<Percussion>));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text(Percussion.studio.label), findsWidgets);
      await t.tap(find.text(Percussion.metal.label).last);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(z.options.perc, Percussion.metal);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('Off hides the level; a kit marks the style changed; picking a '
      'style sets its kit again', (t) async {
    final z = ZaagService.instance;
    z.applyPreset(presetNamed('Hardstyle')!);
    await pumpPage(t, 560);
    expect(z.styleState.modified, isFalse);

    await pickPerc(t, Percussion.off);
    expect(z.options.perc, Percussion.off);
    expect(find.text('Perc level'), findsNothing);
    expect(z.styleState.modified, isTrue);
    expect(z.changesFromStyle, contains('Percussion: Off'));
    expect(find.textContaining('No percussion.'), findsOneWidget);

    await pickPerc(t, Percussion.tekk);
    expect(z.options.perc, Percussion.tekk);
    expect(z.options.percKit, Percussion.tekk);
    expect(find.text('Perc level'), findsOneWidget);
    expect(
      z.changesFromStyle,
      contains('Percussion: ${Percussion.tekk.label}'),
    );

    // A style that goes through its kicks in an order names that.
    z.applyPreset(presetNamed('KRACH')!);
    z.options.kickFlavor = 'krach_all';
    expect(z.changesFromStyle.single, startsWith('Kick order: '));
    z.applyPreset(presetNamed('Industrial')!);
    z.options.kickFlavor = 'industrial_slam';
    expect(z.changesFromStyle.single, startsWith('Kick flavor: '));
    z.applyPreset(presetNamed('Hardstyle')!);
    await t.pump();
    await pickPerc(t, Percussion.tekk);

    // The level counts as a change too.
    await pickPerc(t, Percussion.style);
    expect(z.styleState.modified, isFalse);
    final row = find.ancestor(
      of: find.text('Perc level'),
      matching: find.byType(Row),
    );
    final slider = t.widget<Slider>(
      find.descendant(of: row.first, matching: find.byType(Slider)),
    );
    slider.onChanged!(-6);
    await t.pump();
    expect(z.options.percDb, -6);
    expect(find.text('-6 dB'), findsOneWidget);
    expect(z.styleState.modified, isTrue);

    // Another style: its own kit, at its level.
    await pickPerc(t, Percussion.dembow);
    await t.tap(find.text('Latin zaag').first);
    await t.pump();
    expect(z.options.perc, Percussion.style);
    expect(z.options.percKit, Percussion.dembow);
    expect(z.options.percDb, 0);
    expect(z.styleState.modified, isFalse);
    expect(
      find.textContaining('This style plays the dembow kit.'),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a saved style keeps its percussion', (t) async {
    final z = ZaagService.instance
      ..userStyles = []
      ..userStyle = '';
    z.applyPreset(presetNamed('Frenchcore')!);
    z.update((o) => o.perc = Percussion.hardcore);
    await pumpPage(t, 560);
    expect(z.saveUserStyle('Loud hats'), isNull);
    z.applyPreset(presetNamed('Uptempo')!);
    expect(z.options.perc, Percussion.style);
    z.applyUserStyle(z.userStyles.single);
    await t.pump();
    expect(z.options.perc, Percussion.hardcore);
    expect(z.styleState.modified, isFalse);
    expect(find.text(Percussion.hardcore.label), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('save as my style, then it is the highlighted one', (t) async {
    final z = ZaagService.instance
      ..userStyles = []
      ..userStyle = ''
      ..tuneAdvanced = false;
    z.options = ZaagOptions();
    presetNamed('Terror')!.apply(z.options);
    await pumpPage(t, 560);
    Finder filled(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(FilledButton));
    expect(filled('Terror'), findsOneWidget);

    await t.tap(find.text('Save as my style…'));
    await t.pumpAndSettle();
    // A built-in name can't be used.
    await t.enterText(find.byType(TextBox), 'Hard');
    await t.pump();
    expect(find.text('That name belongs to a built-in style.'), findsOneWidget);
    await t.enterText(find.byType(TextBox), 'Night drive');
    await t.pump();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(z.userStyles.single.name, 'Night drive');
    expect(filled('Night drive'), findsOneWidget);
    // The built-in style it came from is no longer the picked one.
    expect(filled('Terror'), findsNothing);
    expect(find.text('Style: Night drive'), findsOneWidget);

    // A change: outlined, with a Reset back to it.
    z.update((o) => o.fills = Fills.off);
    await t.pump();
    expect(filled('Night drive'), findsNothing);
    await t.tap(find.text('Reset to Night drive'));
    await t.pump();
    expect(filled('Night drive'), findsOneWidget);
    expect(z.options.fills, Fills.some);

    // A built-in style picked: the saved one is no longer picked.
    await t.tap(find.text('Hard').first);
    await t.pump();
    expect(z.userStyle, '');
    expect(filled('Hard'), findsOneWidget);
    expect(filled('Night drive'), findsNothing);

    // Delete, after a confirmation: only the saved style goes.
    await t.tap(find.byIcon(FluentIcons.more));
    await t.pumpAndSettle();
    await t.tap(find.text('Delete…'));
    await t.pumpAndSettle();
    expect(find.text('Delete "Night drive"?'), findsOneWidget);
    await t.tap(find.text('Delete'));
    await t.pumpAndSettle();
    expect(z.userStyles, isEmpty);
    expect(find.text('Night drive'), findsNothing);
    expect(z.options.style, 'Hard');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('Effects: a switch that every style keeps', (t) async {
    final z = ZaagService.instance;
    z.update((o) => o.autoFx = true);
    await pumpPage(t, 560);
    await t.tap(find.byKey(const ValueKey('zaag-auto-fx')));
    await t.pump();
    expect(z.options.autoFx, isFalse);
    z.applyPreset(presetNamed('Terror')!);
    expect(z.options.autoFx, isFalse);
    expect(z.styleState.modified, isFalse);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
