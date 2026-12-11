// Which style the settings are: the picked style stays highlighted, a
// change marks it "(modified)" and Reset brings it back.
import 'dart:convert';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

ZaagOptions _preset(String name) {
  final o = ZaagOptions();
  presetNamed(name)!.apply(o);
  return o;
}

void main() {
  // Never read or write the real settings or the user's library.
  setUpAll(() {
    final d = Directory.systemTemp.createTempSync('zaag_style_state_');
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
      'Kick tempo range 150-190 BPM',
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

  group('page', () {
    setUp(() {
      // Loaded first, so the page doesn't load the saved settings over
      // these.
      final z = ZaagService.instance..load();
      z.options = ZaagOptions();
      z.styleMix = [];
      z.result = null;
    });

    Finder styleButton(String name) => find.ancestor(
      of: find.text(name),
      matching: find.byType(FilledButton),
    );

    testWidgets('the picked style is highlighted; Reset brings it back', (
      t,
    ) async {
      t.view.physicalSize = const Size(1280, 2600);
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
      // Terror's own style-mixer toggle can't be picked.
      final toggle = t.widget<ToggleButton>(
        find.ancestor(
          of: find.text('Terror').last,
          matching: find.byType(ToggleButton),
        ),
      );
      expect(toggle.onChanged, isNull);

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
      // Both buttons are still there for every preset.
      for (final p in zaagPresets) {
        expect(find.text(p.name), findsNWidgets(2), reason: p.name);
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  });
}
