import 'dart:convert';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/soundboard_page.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/soundboard/soundboard_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const hotkeys = MethodChannel('v4w/hotkeys');
  const stream = MethodChannel('v4w/stream');
  final sb = SoundboardService.instance;
  late Directory dir;

  /// The keys registered with Windows.
  final registered = <int>[];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('v4w_soundboard_page_');
    sb
      ..settingsPath = '${dir.path}\\soundboard.json'
      ..soundsDir = '${dir.path}\\Soundboard'
      ..previewDir = '${dir.path}\\preview'
      ..autoWarm = false
      ..renderInIsolate = false;
    HotkeyService.instance.settingsPath = '${dir.path}\\hotkeys.json';
    messenger.setMockMethodCallHandler(hotkeys, (c) async {
      if (c.method == 'register') {
        registered.add((c.arguments as Map)['vk'] as int);
      }
      return true;
    });
    messenger.setMockMethodCallHandler(stream, (c) async => null);
    Directory(sb.soundsDir).createSync(recursive: true);
    for (final f in ['Metal pipe.mp3', 'Bruh.wav']) {
      File('${sb.soundsDir}\\$f').writeAsStringSync('x');
    }
    File(sb.settingsPath).writeAsStringSync(
      jsonEncode({
        'sounds': [
          {
            'id': 'saaaaaaaaaa',
            'name': 'Metal pipe',
            'file': 'Metal pipe.mp3',
            'hotkey': {'mods': modCtrl | modAlt, 'vk': 0x61, 'enabled': true},
            'fx': 'custom',
            'loop': true,
            'analysis': {
              'key': '',
              'lufs': -4.2,
              'maxMomentary': -1,
              'maxShortTerm': -3,
              'peakDb': -0.1,
              'duration': 2.31,
            },
          },
          {
            'id': 'sbbbbbbbbbb',
            'name':
                'A sound with a very long name that has to be cut off in its '
                'tile',
            'file': 'Bruh.wav',
          },
          {'id': 'scccccccccc', 'name': 'Gone', 'file': 'gone.mp3'},
        ],
      }),
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(hotkeys, null);
    messenger.setMockMethodCallHandler(stream, null);
    dir.deleteSync(recursive: true);
  });

  for (final width in [700.0, 920.0, 1100.0]) {
    testWidgets('soundboard page lays out at $width px', (t) async {
      t.view.physicalSize = Size(width, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.runAsync(sb.start);
      await t.pumpWidget(
        FluentApp(theme: FluentThemeData.dark(), home: const SoundboardPage()),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('Soundboard'), findsOneWidget);
      // Mic not set up in tests: the note offers it.
      expect(find.text('Set up mic'), findsOneWidget);

      // The safe volume box.
      expect(sb.settings.safeVolume, isTrue);
      await t.tap(find.text('Always play at safe volume'));
      await t.pump();
      expect(sb.settings.safeVolume, isFalse);

      // All shortcuts off and on again. (In real time: registering keys that
      // is left waiting on this test's clock would hang the next test.)
      Future<void> press(String label) async {
        await t.runAsync(() async {
          t
              .widget<BaseButton>(
                find.ancestor(
                  of: find.text(label),
                  matching: find.bySubtype<BaseButton>(),
                ),
              )
              .onPressed!();
          await HotkeyService.instance.refresh();
        });
        await t.pump();
      }

      registered.clear();
      await press('Disable shortcuts');
      expect(registered, isNot(contains(0x61)));
      expect(sb.settings.shortcutsOn, isFalse);
      expect(find.textContaining('Sound shortcuts are off'), findsOneWidget);
      expect(t.takeException(), isNull);
      await press('Enable shortcuts');
      expect(registered, contains(0x61));
      expect(sb.settings.shortcutsOn, isTrue);
      expect(find.text('Disable shortcuts'), findsOneWidget);

      final list = find.byType(Scrollable).first;
      await t.scrollUntilVisible(
        find.text('File missing'),
        200,
        scrollable: list,
      );
      expect(find.text('Metal pipe'), findsOneWidget);
      expect(find.text('Ctrl + Alt + Num 1'), findsOneWidget);
      expect(find.text('Loud'), findsOneWidget);
      expect(find.text('FX'), findsOneWidget);
      expect(find.text('Loop'), findsOneWidget);
      expect(t.takeException(), isNull);

      // A sound's settings.
      final more = find.byIcon(FluentIcons.more).first;
      await t.ensureVisible(more);
      await t.pump();
      await t.tap(more);
      await t.pumpAndSettle();
      expect(find.text('Sound settings'), findsOneWidget);
      expect(
        find.text('Loop (plays until you press it again)'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
      await t.tap(find.text('Done'));
      await t.pumpAndSettle();
      expect(find.text('Sound settings'), findsNothing);

      // The filter.
      await t.enterText(find.byType(TextBox).first, 'pipe');
      await t.pump();
      expect(find.text('Metal pipe'), findsOneWidget);
      expect(find.text('File missing'), findsNothing);

      await t.scrollUntilVisible(
        find.text('Find sounds online'),
        200,
        scrollable: list,
      );
      expect(t.takeException(), isNull);

      await sb.flush();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }
}
