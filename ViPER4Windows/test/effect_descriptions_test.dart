import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/models/effect_descriptions.dart';
import 'package:viper4windows/widgets/effect_card.dart';

/// Every descriptionKey used on the effect pages.
List<String> _usedKeys() {
  final keys = <String>{};
  final re = RegExp(r"descriptionKey: '(\w+)'");
  for (final f in Directory('lib/pages').listSync().whereType<File>()) {
    for (final m in re.allMatches(f.readAsStringSync())) {
      keys.add(m.group(1)!);
    }
  }
  return keys.toList()..sort();
}

Widget _app(Locale locale, Widget child) => FluentApp(
  locale: locale,
  supportedLocales: const [Locale('en'), Locale('zh'), Locale('zh', 'CN')],
  localizationsDelegates: const [FluentLocalizations.delegate],
  home: ScaffoldPage(content: child),
);

void main() {
  final keys = _usedKeys();

  test('pages use all 23 effects', () {
    expect(keys.length, 23, reason: keys.join(', '));
  });

  for (final locale in const [Locale('en'), Locale('zh', 'CN'), Locale('zh')]) {
    testWidgets('every effect has a description in $locale', (tester) async {
      final texts = <String, String>{};
      await tester.pumpWidget(
        _app(
          locale,
          Builder(
            builder: (context) {
              for (final k in keys) {
                texts[k] = effectDescription(context, k);
              }
              return const SizedBox();
            },
          ),
        ),
      );
      for (final k in keys) {
        expect(texts[k], isNotEmpty, reason: 'missing $k for $locale');
      }
      if (locale.languageCode == 'zh') {
        // Chinese must not silently fall back to English.
        expect(texts['fieldSurround'], isNot(contains('stereo')));
      }
    });
  }

  testWidgets('cards show the description under the title', (tester) async {
    await tester.pumpWidget(
      _app(
        const Locale('en'),
        Column(
          children: [
            EffectCard(
              title: 'Field Surround',
              descriptionKey: 'fieldSurround',
              enabled: true,
              onToggle: (_) {},
              child: const SizedBox(),
            ),
            const EffectHeading(
              title: 'Tube Simulator',
              descriptionKey: 'tubeSimulator',
              active: false,
            ),
          ],
        ),
      ),
    );
    expect(find.text('Field Surround'), findsOneWidget);
    expect(find.textContaining('Widens the stereo image'), findsOneWidget);
    expect(find.textContaining('vacuum tube'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
