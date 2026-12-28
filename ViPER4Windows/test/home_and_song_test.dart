import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/home_page.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/app_lifecycle.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_simple.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

import 'zaag_plan_checks.dart';

Widget _app(Widget home) =>
    FluentApp(themeMode: ThemeMode.dark, darkTheme: appTheme(), home: home);

void main() {
  test('page numbers match the side menu', () {
    final pages = RegExp(r'const (\w+Page)\(\)')
        .allMatches(File('lib/app.dart').readAsStringSync())
        .map((m) => m[1]!)
        .toList();
    expect(pages, hasLength(17));
    expect(pages[PageIndex.home], 'HomePage');
    expect(pages[PageIndex.tone], 'TonePage');
    expect(pages[PageIndex.mixer], 'MixerPage');
    expect(pages[PageIndex.voice], 'VoicePage');
    expect(pages[PageIndex.tts], 'TtsPage');
    expect(pages[PageIndex.soundboard], 'SoundboardPage');
    expect(pages[PageIndex.remaster], 'RemasterHubPage');
    expect(pages[PageIndex.zaagify], 'ZaagPage');
    expect(pages[PageIndex.presets], 'PresetPage');
    expect(pages[PageIndex.driver], 'DriverPage');
    expect(pages[PageIndex.updates], 'UpdatesPage');
    expect(AppColors.pageLights, hasLength(pages.length));
  });

  test('every 3D icon in use is there', () {
    final used = {
      for (final t in homeTasks) t.icon,
      for (final q in simpleQuestions) q.icon,
      for (final p in zaagPresets) styleIcon(p.name),
      styleIcon('one of mine'),
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart')) ...[
          for (final m in RegExp(
            r"(?:icon: |Icon3D\(\s*|_nav\(\s*|_heading\('[^']*', |_title\('[^']*', )'(\w+)'",
          ).allMatches(f.readAsStringSync()))
            m[1]!,
        ],
    };
    expect(used.length, greaterThan(35));
    for (final i in used) {
      expect(File('assets/icons3d/$i.png').existsSync(), isTrue, reason: i);
    }
    final effects = File('lib/widgets/effect_card.dart').readAsStringSync();
    for (final m in RegExp(
      r"^  '\w+': '(\w+)',",
      multiLine: true,
    ).allMatches(effects)) {
      expect(
        File('assets/icons3d/${m[1]}.png').existsSync(),
        isTrue,
        reason: m[1],
      );
    }
  });

  for (final width in [560.0, 900.0, 1700.0]) {
    testWidgets('Home fits at $width px and its tiles open pages', (t) async {
      t.view.physicalSize = Size(width, 1800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final opened = <int>[];
      openPageHook = opened.add;
      addTearDown(() => openPageHook = null);
      var on = true;
      await t.pumpWidget(
        _app(
          SingleChildScrollView(
            child: Column(
              children: [
                HomePowerCard(
                  on: on,
                  onChanged: (v) => on = v,
                  presets: const ['Music', 'Games'],
                  preset: 'Music',
                  onPreset: (_) {},
                ),
                const HomeTiles(),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      for (final task in homeTasks) {
        await t.tap(find.text(task.title));
        await t.pumpAndSettle();
      }
      expect(opened, [for (final task in homeTasks) task.page]);
      await t.tap(find.byType(IconButton).first);
      await t.pumpAndSettle();
      expect(on, isFalse);
    });

    testWidgets('a chosen song waits for Zaagify! at $width px', (t) async {
      final d = zaagTempDir('zaag_pick_');
      final z = ZaagService.instance;
      final before = (z.settingsPath, z.libraryDir, z.builtInDir);
      z
        ..settingsPath = '${d.path}/zaag.json'
        ..libraryDir = '${d.path}/library'
        ..builtInDir = '${d.path}/builtin';
      File('${d.path}/builtin/Kick A.wav').createSync(recursive: true);
      z.load(force: true);
      z
        ..picked = null
        ..input = null
        ..result = null
        ..error = null;
      addTearDown(() {
        z
          ..picked = null
          ..settingsPath = before.$1
          ..libraryDir = before.$2
          ..builtInDir = before.$3;
      });
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(_app(const ZaagPage()));
      await t.pumpAndSettle();
      GradientButton go() => t.widget<GradientButton>(
        find.ancestor(
          of: find.text('Zaagify!'),
          matching: find.byType(GradientButton),
        ),
      );
      expect(find.text('Choose a song'), findsOneWidget);
      expect(go().onPressed, isNull);

      z.pickSong(
        r'C:\Music\A very long song name that goes on and on '
        r'and on, remix, extended version.mp3',
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      // Chosen, and nothing made of it yet.
      expect(z.busy, isFalse);
      expect(z.input, isNull);
      expect(z.result, isNull);
      // What comes from the kick designer stands beside the button.
      final next = find.byKey(const ValueKey('zaag-next'));
      expect(next, findsNothing);
      final k = readyKicks.first.copyWith(id: 'k_a');
      final style = z.options.style;
      z.useKick(
        KickLibrary.empty.putKick(k).use('k_a', mode: DesignMode.only)!,
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Next: ${k.name}, every kick'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('zaag-next-no')));
      await t.pumpAndSettle();
      expect(next, findsNothing);
      expect(z.options.style, style);
      expect(find.text('Other song'), findsOneWidget);
      expect(go().onPressed, isNotNull);
      // Side by side, and still there with the page scrolled down.
      await t.drag(
        find.byType(SingleChildScrollView).first,
        const Offset(0, -600),
      );
      await t.pumpAndSettle();
      expect(t.getRect(find.text('Zaagify!')).top, inInclusiveRange(0, 250));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  }
}
