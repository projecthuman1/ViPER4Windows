// The Zaagify page's Sound FX card: adding sounds (a file, the Soundboard,
// myinstants), their settings saved to zaag.json, the effect switch, the
// preview, missing files, the 4-sound cap, busy and the layout.
import 'dart:convert';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/pages/zaag_sfx_card.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/soundboard/soundboard_service.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_library.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_preview.dart';
import 'package:viper4windows/widgets/voice_fx_editor.dart';

import 'zaag_plan_checks.dart' show zaagTempDir;
import 'zaag_sfx_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const hotkeys = MethodChannel('v4w/hotkeys');
  const stream = MethodChannel('v4w/stream');
  final z = ZaagService.instance;
  final sb = SoundboardService.instance;
  late Directory dir;
  late FakeClipChannel clips;
  late ZaagSfxPreview preview;
  late SfxFakeMyInstants online;
  late List<String> picks;

  setUp(() {
    // Never the real settings, library, Soundboard or Zaagify SFX folder.
    dir = zaagTempDir('zaag_sfx_page_');
    z
      ..settingsPath = '${dir.path}\\zaag.json'
      ..libraryDir = '${dir.path}\\library'
      ..builtInDir = '${dir.path}\\builtin'
      ..sfxDir = '${dir.path}\\Zaagify SFX'
      ..load();
    z
      ..sfx = SfxSettings()
      ..busy = false
      ..result = null;
    sb
      ..settingsPath = '${dir.path}\\soundboard.json'
      ..soundsDir = '${dir.path}\\Soundboard'
      ..previewDir = '${dir.path}\\preview'
      ..autoWarm = false
      ..renderInIsolate = false
      ..decode = (p, {filter}) =>
          fakeSfxDecode(p, sr: 48000, channels: 2, filter: filter);
    HotkeyService.instance.settingsPath = '${dir.path}\\hotkeys.json';
    Directory(sb.soundsDir).createSync(recursive: true);
    Directory(sb.previewDir).createSync(recursive: true);
    messenger.setMockMethodCallHandler(hotkeys, (c) async => true);
    messenger.setMockMethodCallHandler(stream, (c) async => null);
    ZaagSfxLibrary.decodeOverride = fakeSfxDecode;
    clips = FakeClipChannel()..install();
    preview = ZaagSfxPreview()
      ..channel = clips.channel
      ..decode = fakeSfxDecode
      ..renderInIsolate = false;
    online = SfxFakeMyInstants();
    picks = [];
  });

  tearDown(() {
    ZaagSfxLibrary.decodeOverride = null;
    clips.uninstall();
    messenger.setMockMethodCallHandler(hotkeys, null);
    messenger.setMockMethodCallHandler(stream, null);
  });

  /// A sound file at [name] in the test folder (its bytes don't matter:
  /// the fake decoder makes a tone).
  String source(String name) {
    final f = File('${dir.path}\\src\\$name')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('x');
    return f.path;
  }

  /// A sound already in the Zaagify SFX folder ([file] false: missing).
  SfxSound stored(String name, {bool file = true}) {
    final s = SfxSound(id: newSfxId(), name: name, file: '$name.wav');
    if (file) {
      Directory(z.sfxDir).createSync(recursive: true);
      s.fileIn(z.sfxDir).writeAsStringSync('x');
    }
    return s;
  }

  Map<String, dynamic> savedSfx() {
    final j = jsonDecode(File(z.settingsPath).readAsStringSync()) as Map;
    return (j['sfx'] as Map).cast<String, dynamic>();
  }

  Widget card() => ZaagSfxCard(
    service: z,
    pickFiles: () async => picks,
    preview: preview,
    myInstantsClient: online,
  );

  Future<void> pumpCard(WidgetTester t, {double width = 900}) async {
    t.view.physicalSize = Size(width, 5200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      FluentApp(
        theme: FluentThemeData.dark(),
        home: ScaffoldPage.scrollable(
          padding: const EdgeInsets.all(20),
          children: [card()],
        ),
      ),
    );
    await t.pump();
  }

  /// Lets real file copies finish (an add copies the file in): until
  /// [done] holds, or no add is on its way any more.
  Future<void> settle(WidgetTester t, {bool Function()? done}) async {
    for (var i = 0; i < 60; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
      if (done != null
          ? done()
          : i >= 5 && find.byType(ProgressRing).evaluate().isEmpty) {
        break;
      }
    }
    await t.pump(const Duration(milliseconds: 400));
  }

  /// Presses the button (or list row) with [text] on the real clock.
  /// Anything that adds a sound goes through here: ZaagSfxLibrary runs its
  /// copies one after another on a chain of futures, and a link of that
  /// chain made on a widget test's fake clock never moves again once that
  /// test is over, so the next test's add would wait forever.
  Future<void> press(WidgetTester t, Finder text) async {
    final w = t.widget(
      find
          .ancestor(
            of: text,
            matching: find.byWidgetPredicate(
              (w) => w is BaseButton || w is ListTile,
            ),
          )
          .first,
    );
    final cb = w is BaseButton ? w.onPressed : (w as ListTile).onPressed;
    expect(cb, isNotNull, reason: 'enabled');
    await t.runAsync(() async {
      cb!();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await t.pump();
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  Button button(WidgetTester t, String text) => t.widget<Button>(
    find.ancestor(of: find.text(text), matching: find.byType(Button)).first,
  );

  testWidgets('off by default: the switch and one line of help', (t) async {
    await pumpCard(t);
    expect(find.text('Extra sound effects (optional)'), findsOneWidget);
    expect(find.text('Add sound effects'), findsOneWidget);
    expect(find.textContaining('Air horns, tags and risers'), findsOneWidget);
    expect(find.text('From a file…'), findsNothing);
    expect(find.text('Search myinstants'), findsNothing);
    expect(z.sfx.on, isFalse);
    await unmount(t);
  });

  testWidgets('switching on shows the add buttons and is saved', (t) async {
    await pumpCard(t);
    await t.tap(find.text('Add sound effects'));
    await t.pumpAndSettle();
    expect(z.sfx.on, isTrue);
    expect(savedSfx()['on'], isTrue);
    expect(find.text('From the Soundboard…'), findsOneWidget);
    expect(find.text('From a file…'), findsOneWidget);
    expect(find.text('Search myinstants'), findsOneWidget);
    expect(find.text('No sounds yet.'), findsOneWidget);
    expect(online.requests, isEmpty, reason: 'nothing goes online');
    await unmount(t);
  });

  testWidgets('From a file adds a copy and saves it', (t) async {
    z.sfx.on = true;
    await pumpCard(t);
    picks = [source('Air horn.mp3')];
    await press(t, find.text('From a file…'));
    await settle(t);
    expect(t.takeException(), isNull);
    expect(z.sfx.sounds, hasLength(1));
    final s = z.sfx.sounds.single;
    expect(s.name, 'Air horn');
    expect(s.origin, 'File');
    expect(s.amount, SfxAmount.few, reason: 'a few times by default');
    expect(s.missingIn(z.sfxDir), isFalse);
    expect(File(picks.single).existsSync(), isTrue, reason: 'a copy');
    final saved = savedSfx()['sounds'] as List;
    expect((saved.single as Map)['name'], 'Air horn');
    // The new sound opens with its settings.
    expect(find.text('Air horn'), findsOneWidget);
    expect(find.text('Placement'), findsOneWidget);
    expect(find.text('How often'), findsOneWidget);
    expect(find.text('A few times'), findsOneWidget);

    // A file that isn't a sound: nothing added, the reason shown.
    picks = [source('broken.mp3')];
    await press(t, find.text('From a file…'));
    await settle(t);
    expect(z.sfx.sounds, hasLength(1));
    expect(
      find.text("This file isn't a sound Zaagify can use."),
      findsOneWidget,
    );
    expect(
      Directory(z.sfxDir).listSync().whereType<File>(),
      hasLength(1),
      reason: 'nothing left behind',
    );
    await unmount(t);
  });

  testWidgets('From the Soundboard picks a board sound', (t) async {
    File('${sb.soundsDir}\\Bruh.wav').writeAsStringSync('x');
    File(sb.settingsPath).writeAsStringSync(
      jsonEncode({
        'sounds': [
          {'id': 'saaaaaaaaaa', 'name': 'Bruh', 'file': 'Bruh.wav'},
          {'id': 'sbbbbbbbbbb', 'name': 'Gone', 'file': 'gone.mp3'},
        ],
      }),
    );
    await t.runAsync(sb.reload);
    z.sfx.on = true;
    await pumpCard(t);
    await press(t, find.text('From the Soundboard…'));
    await t.pumpAndSettle();
    expect(find.text('Add a Soundboard sound'), findsOneWidget);
    expect(find.text('Bruh'), findsOneWidget);
    expect(find.text('Gone'), findsNothing, reason: 'its file is missing');
    // The filter.
    final filter = find.descendant(
      of: find.byType(ContentDialog),
      matching: find.byType(TextBox),
    );
    await t.enterText(filter, 'zzz');
    await t.pump();
    expect(find.text('No sound matches.'), findsOneWidget);
    await t.enterText(filter, 'br');
    await t.pump();
    await press(t, find.text('Bruh'));
    await t.pump(const Duration(milliseconds: 400));
    await settle(t, done: () => z.sfx.sounds.isNotEmpty);
    expect(find.text('Add a Soundboard sound'), findsNothing);
    final s = z.sfx.sounds.single;
    expect(s.name, 'Bruh');
    expect(s.origin, 'Soundboard');
    expect(s.missingIn(z.sfxDir), isFalse);
    expect(
      File('${sb.soundsDir}\\Bruh.wav').existsSync(),
      isTrue,
      reason: 'the board keeps its sound',
    );
    await unmount(t);
  });

  testWidgets('an empty Soundboard says so', (t) async {
    File(sb.settingsPath).writeAsStringSync(jsonEncode({'sounds': []}));
    await t.runAsync(sb.reload);
    z.sfx.on = true;
    await pumpCard(t);
    await press(t, find.text('From the Soundboard…'));
    await t.pumpAndSettle();
    expect(find.text('No sounds on the Soundboard yet.'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(z.sfx.sounds, isEmpty);
    await unmount(t);
  });

  testWidgets('up to 4 sounds: then adding is off', (t) async {
    z.sfx
      ..on = true
      ..sounds = [for (var i = 1; i <= 4; i++) stored('Sound $i')];
    await pumpCard(t);
    expect(find.text('Up to 4 sounds'), findsOneWidget);
    expect(button(t, 'From a file…').onPressed, isNull);
    expect(button(t, 'From the Soundboard…').onPressed, isNull);
    // Removing one makes room again.
    await t.tap(find.byIcon(FluentIcons.delete).first);
    await t.pumpAndSettle();
    expect(z.sfx.sounds, hasLength(3));
    expect(File('${z.sfxDir}\\Sound 1.wav').existsSync(), isFalse);
    expect(find.text('Up to 4 sounds'), findsNothing);
    expect(button(t, 'From a file…').onPressed, isNotNull);
    expect(savedSfx()['sounds'] as List, hasLength(3));
    await unmount(t);
  });

  testWidgets('placement, how often, level and key are saved', (t) async {
    z.sfx
      ..on = true
      ..sounds = [stored('Horn')];
    await pumpCard(t);
    expect(
      find.text('Auto (fits the sound) · A few times · No effect'),
      findsOneWidget,
    );
    await t.tap(find.text('Horn'));
    await t.pumpAndSettle();
    // The placement's one-line explanation.
    expect(find.text(SfxPlacementPreset.auto.help), findsOneWidget);

    await t.tap(find.text('Auto (fits the sound)'));
    await t.pumpAndSettle();
    await t.tap(find.text('Pre-drop (ends on the drop)').last);
    await t.pumpAndSettle();
    expect(find.text(SfxPlacementPreset.preDrop.help), findsOneWidget);

    await t.tap(find.text('A few times'));
    await t.pumpAndSettle();
    await t.tap(find.text('Once').last);
    await t.pumpAndSettle();

    await t.tap(
      find.text('Tune to the song key (for sounds with a clear note)'),
    );
    await t.pump();

    final s = savedSfx()['sounds'] as List;
    final m = s.single as Map;
    expect(m['placement'], 'preDrop');
    expect(m['amount'], 'once');
    expect(m['tuneToKey'], isTrue);
    expect(
      find.text('Pre-drop (ends on the drop) · Once · No effect'),
      findsOneWidget,
    );
    expect(find.text('0 dB'), findsOneWidget);
    expect(t.takeException(), isNull);
    await unmount(t);
  });

  testWidgets('the effect switch and Sync echo', (t) async {
    final horn = stored('Horn');
    z.sfx
      ..on = true
      ..sounds = [horn];
    await pumpCard(t);
    await t.tap(find.text('Horn'));
    await t.pumpAndSettle();
    await t.tap(find.text('Effects'));
    await t.pumpAndSettle();
    expect(find.text('Sync echo to the tempo'), findsOneWidget);
    expect(find.text('Echo delay'), findsOneWidget, reason: 'the editor');

    final toggle = find.descendant(
      of: find.byKey(ValueKey('sfx-fx-${horn.id}')),
      matching: find.byType(ToggleSwitch),
    );
    await t.tap(toggle.first);
    await t.pumpAndSettle();
    expect(z.sfx.sounds.single.fx.on, isTrue);
    var m = (savedSfx()['sounds'] as List).single as Map;
    expect((m['fx'] as Map)['on'], isTrue);
    expect(find.textContaining('· Effect'), findsOneWidget);

    await t.tap(find.text('Sync echo to the tempo'));
    await t.pump();
    m = (savedSfx()['sounds'] as List).single as Map;
    expect(m['syncEcho'], isFalse);

    // Picking a voice changer preset names it in the summary.
    await t.tap(find.text('Cave'));
    await t.pumpAndSettle();
    expect(z.sfx.sounds.single.fx.preset, 'Cave');
    expect(z.sfx.sounds.single.fx.on, isTrue);
    expect(find.textContaining('· Cave'), findsOneWidget);
    expect(t.takeException(), isNull);
    await unmount(t);
  });

  testWidgets('Preview plays it with its effect; Stop stops it', (t) async {
    final horn = stored('Horn')..fx.on = true;
    horn.fx.reverb = 0.5;
    z.sfx
      ..on = true
      ..sounds = [horn];
    await pumpCard(t);
    await t.tap(find.text('Preview'));
    await t.pump();
    await t.pump();
    expect(clips.calls, contains('playClip'));
    expect(clips.tags.first, ZaagSfxPreview.tag);
    expect(preview.playingId.value, horn.id);
    expect(find.text('Stop'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 250));
    expect(clips.calls, contains('clipRemaining'));
    expect(find.text('Stop'), findsOneWidget, reason: 'still playing');

    await t.tap(find.text('Stop'));
    await t.pump();
    expect(clips.calls.last, 'stopClips');
    expect(clips.tags.last, ZaagSfxPreview.tag);
    expect(preview.playingId.value, isNull);
    expect(find.text('Preview'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('turning sound effects off stops a preview', (t) async {
    final horn = stored('Horn');
    z.sfx
      ..on = true
      ..sounds = [horn];
    await pumpCard(t);
    await t.tap(find.text('Preview'));
    await t.pump();
    await t.pump();
    expect(preview.playingId.value, horn.id);
    await t.tap(find.text('Add sound effects'));
    await t.pump();
    expect(z.sfx.on, isFalse);
    expect(preview.playingId.value, isNull);
    expect(clips.calls.last, 'stopClips');
    await unmount(t);
  });

  testWidgets('changing an effect turns it on; the effect has no Level of '
      'its own', (t) async {
    final horn = stored('Horn');
    z.sfx
      ..on = true
      ..sounds = [horn];
    await pumpCard(t);
    await t.tap(find.text('Horn'));
    await t.pumpAndSettle();
    await t.tap(find.text('Effects'));
    await t.pumpAndSettle();
    final ed = t.widget<VoiceFxEditor>(find.byType(VoiceFxEditor));
    expect(ed.showLevel, isFalse);
    expect(z.sfx.sounds.single.fx.on, isFalse);
    // Reset (nothing to play) leaves it off.
    ed.onChanged(VoiceFxSettings());
    await t.pump();
    expect(z.sfx.sounds.single.fx.on, isFalse);
    ed.onChanged(VoiceFxSettings()..reverb = 0.8);
    await t.pump();
    expect(z.sfx.sounds.single.fx.on, isTrue);
    expect(z.sfx.sounds.single.fx.reverb, 0.8);
    expect(t.takeException(), isNull);
    await unmount(t);
  });

  testWidgets('a missing file says Missing and can be removed', (t) async {
    z.sfx
      ..on = true
      ..sounds = [stored('Gone', file: false), stored('Here')];
    await pumpCard(t);
    expect(find.text('Missing'), findsOneWidget);
    final previews = find.ancestor(
      of: find.text('Preview'),
      matching: find.byType(Button),
    );
    expect(t.widget<Button>(previews.first).onPressed, isNull);
    expect(t.widget<Button>(previews.last).onPressed, isNotNull);
    await t.tap(find.byIcon(FluentIcons.delete).first);
    await t.pumpAndSettle();
    expect(find.text('Missing'), findsNothing);
    expect([for (final s in z.sfx.sounds) s.name], ['Here']);
    await unmount(t);
  });

  testWidgets('Search myinstants adds a sound', (t) async {
    z.sfx.on = true;
    await pumpCard(t);
    await t.tap(find.text('Search myinstants'));
    await t.pumpAndSettle();
    expect(online.requests, isEmpty);
    await t.enterText(find.byType(TextBox), 'honk');
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
    expect(online.requests, ['search:honk:1']);
    // The result's row (once added, the sound's own heading says Test Honk
    // too, above the search).
    Finder row(String label) => find.descendant(
      of: find
          .ancestor(of: find.text('Test Honk').last, matching: find.byType(Row))
          .first,
      matching: find.text(label),
    );
    await press(t, row('Add'));
    await settle(t, done: () => z.sfx.sounds.isNotEmpty);
    expect(t.takeException(), isNull);
    final s = z.sfx.sounds.single;
    expect(s.name, 'Test Honk');
    expect(s.origin, 'myinstants');
    expect(s.sourceUrl, contains('test-honk'));
    expect(s.missingIn(z.sfxDir), isFalse);
    expect(find.text('Test Honk'), findsNWidgets(2));
    expect(row('Added'), findsOneWidget);
    expect(online.downloads, 1);
    await unmount(t);
  });

  testWidgets('everything waits while Zaagify works', (t) async {
    z.sfx
      ..on = true
      ..sounds = [stored('Horn')];
    await pumpCard(t);
    z.busy = true;
    z.notifyListeners();
    await t.pump();
    expect(button(t, 'From a file…').onPressed, isNull);
    expect(button(t, 'From the Soundboard…').onPressed, isNull);
    expect(button(t, 'Preview').onPressed, isNull);
    final sw = t.widget<ToggleSwitch>(find.byType(ToggleSwitch).first);
    expect(sw.onChanged, isNull);
    final del = t.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(FluentIcons.delete),
        matching: find.byType(IconButton),
      ),
    );
    expect(del.onPressed, isNull);
    z.busy = false;
    z.notifyListeners();
    await t.pump();
    expect(button(t, 'From a file…').onPressed, isNotNull);
    await unmount(t);
  });

  // 560 = a small window with the side menu open; 1700 = full HD.
  for (final width in [560.0, 1700.0]) {
    testWidgets('the page with Sound FX fits at $width px', (t) async {
      z.sfx
        ..on = true
        ..sounds = [
          stored('A very long sound effect name that has to be cut off'),
          stored('Gone', file: false),
        ];
      t.view.physicalSize = Size(width, 9000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('Extra sound effects (optional)'), findsOneWidget);
      expect(find.text('Zaagify!'), findsOneWidget);
      // Open both sounds and their effects.
      await t.tap(find.textContaining('A very long sound'));
      await t.pumpAndSettle();
      await t.tap(find.text('Gone'));
      await t.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await t.tap(find.text('Effects').at(i));
        await t.pumpAndSettle();
      }
      await t.tap(find.text('Search myinstants'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Sync echo to the tempo'), findsNWidgets(2));
      final card = find.byType(ZaagSfxCard);
      final sliders = find.descendant(of: card, matching: find.byType(Slider));
      expect(sliders, findsWidgets);
      for (final e in sliders.evaluate()) {
        final box = e.renderObject! as RenderBox;
        expect(box.size.width, greaterThanOrEqualTo(70), reason: '$width px');
      }
      await unmount(t);
    });
  }
}
