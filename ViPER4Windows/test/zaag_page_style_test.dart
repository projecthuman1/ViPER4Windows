// The style card's newer controls: Groove and Kick ratio in Fine-tune, and
// the user's own saved styles.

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
  });

  Future<void> pumpPage(WidgetTester t, double width) async {
    t.view.physicalSize = Size(width, 3400);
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

  for (final width in [560.0, 1280.0]) {
    testWidgets('groove and kick ratio in Fine-tune at $width px', (t) async {
      final z = ZaagService.instance;
      await pumpPage(t, width);
      await t.tap(find.text('Fine-tune'));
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

  testWidgets('Perc level shows with Percussion off too (a level set there '
      'counts: it can always be put back)', (t) async {
    final z = ZaagService.instance;
    z.options = ZaagOptions(perc: Percussion.dembow, percDb: -6);
    await pumpPage(t, 560);
    await t.tap(find.text('Fine-tune'));
    await t.pumpAndSettle();
    expect(find.text('Perc level'), findsOneWidget);
    z.update((o) => o.perc = Percussion.off);
    await t.pump();
    expect(find.text('Perc level'), findsOneWidget);
    expect(find.text('-6 dB'), findsOneWidget);
    final row = find.ancestor(
      of: find.text('Perc level'),
      matching: find.byType(Row),
    );
    final slider = t.widget<Slider>(
      find.descendant(of: row.first, matching: find.byType(Slider)),
    );
    expect(slider.onChanged, isNotNull);
    slider.onChanged!(0);
    await t.pump();
    expect(z.options.percDb, 0);
    expect(find.text('Perc level'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('save as my style, then it is the highlighted one', (t) async {
    final z = ZaagService.instance
      ..userStyles = []
      ..userStyle = '';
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
}
