import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

void main() {
  // Never read or write the real settings or the user's library.
  setUpAll(() {
    final d = Directory.systemTemp.createTempSync('zaag_page_');
    ZaagService.instance
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
  });

  test('presets set every option', () {
    for (final p in zaagPresets) {
      final a = ZaagOptions(
        targetBpm: 170,
        feel: TempoFeel.keep,
        pitchWithSpeed: true,
        amount: KickAmount.drops,
        kickDb: -9,
        followChords: false,
        variety: KickVariety.one,
        fills: Fills.off,
        pattern: KickPattern.bounce,
        ending: Ending.tapeStop,
        variation: Variation.wild,
        vocalDb: 8,
        kicks: KickKind.tekk,
        structure: Structure.off,
        pauses: Pauses.off,
        sidechain: 0,
        builds: false,
        dropStops: false,
      );
      final b = ZaagOptions();
      p.apply(a);
      p.apply(b);
      expect(a.toJson(), b.toJson(), reason: p.name);
    }
  });

  test('options survive a save and load', () {
    final o = ZaagOptions(
      targetBpm: 210,
      feel: TempoFeel.half,
      pitchWithSpeed: true,
      amount: KickAmount.whole,
      kickDb: 3,
      followChords: false,
      variety: KickVariety.perPhrase,
      fills: Fills.lots,
      pattern: KickPattern.dembow,
      ending: Ending.lastKick,
      variation: Variation.subtle,
      vocalDb: 6,
      kicks: KickKind.oldschool,
      structure: Structure.tight,
      pauses: Pauses.lots,
      sidechain: 0.4,
      builds: false,
    );
    expect(ZaagOptions.fromJson(o.toJson()).toJson(), o.toJson());
  });

  // 560 = a small window with the side menu open; 1700 = full HD.
  for (final width in [560.0, 1700.0]) {
    testWidgets('Zaagify page fits at $width px', (t) async {
      t.view.physicalSize = Size(width, 2600); // the whole page, no scroll
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('Add sounds…'), findsOneWidget);
      expect(find.text('Zaagify a song…'), findsOneWidget);
      for (final p in zaagPresets) {
        // The style button and its style-mixer toggle.
        expect(find.text(p.name), findsNWidgets(2));
      }
      // No kicks yet: the main button waits for them.
      if (ZaagService.instance.kicks.isEmpty) {
        final b = t.widget<FilledButton>(
          find.ancestor(
            of: find.text('Zaagify a song…'),
            matching: find.byType(FilledButton),
          ),
        );
        expect(b.onPressed, isNull);
      }
      // Open the fine-tune options: still no overflow.
      await t.tap(find.text('Fine-tune'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Kick tempo'), findsOneWidget);
      for (final e in find.byType(Slider).evaluate()) {
        final box = e.renderObject! as RenderBox;
        expect(box.size.width, greaterThanOrEqualTo(70), reason: '$width px');
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  }
}
