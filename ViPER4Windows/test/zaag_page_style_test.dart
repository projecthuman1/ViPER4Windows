// The style card's newer controls: Groove and Kick ratio in Fine-tune, and
// the user's own saved styles.
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

void main() {
  // Never read or write the real settings or the user's library.
  setUpAll(() {
    final d = Directory.systemTemp.createTempSync('zaag_page_style_');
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
}
