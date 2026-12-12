import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/tts_page.dart';
import 'package:viper4windows/services/tts/tts_service.dart';

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('v4w_tts_page_');
    TtsService.instance.settingsPath = '${dir.path}\\tts.json';
  });
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  for (final width in [700.0, 1100.0]) {
    testWidgets('text to speech page lays out at $width px', (t) async {
      t.view.physicalSize = Size(width, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      TtsService.instance.settings.recent = [
        'Hello everyone',
        'A much longer phrase that should be cut off with an ellipsis in the '
            'recent list instead of overflowing',
      ];
      await t.pumpWidget(
        FluentApp(theme: FluentThemeData.dark(), home: const TtsPage()),
      );
      await t.pump();
      expect(find.text('Text to speech'), findsOneWidget);
      expect(find.text('Speak'), findsOneWidget);
      // Mic not set up in tests: the note offers setting it up right here.
      expect(find.text('Set up mic'), findsOneWidget);
      expect(find.text('Open Voice'), findsOneWidget);
      expect(t.takeException(), isNull);
      // Voice effects: the pitch slider and the voice changer.
      expect(find.text('Voice effects'), findsOneWidget);
      expect(find.text('Voice changer'), findsOneWidget);
      await t.scrollUntilVisible(
        find.text('Clear'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Clear'), findsOneWidget);
      await t.ensureVisible(find.text('Clear'));
      await t.pump();
      await t.tap(find.text('Clear'));
      await t.pump();
      expect(TtsService.instance.settings.recent, isEmpty);
      expect(find.text('Clear'), findsNothing);
      // Switch to each engine tab.
      for (final label in ['TikTok', 'Piper (HQ, offline)', 'Windows']) {
        await t.tap(find.text(label));
        await t.pump();
        expect(t.takeException(), isNull, reason: label);
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }
}
