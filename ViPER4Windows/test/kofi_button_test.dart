import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/app_version.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

void main() {
  testWidgets('the Ko-fi button calls its action once per click', (t) async {
    var taps = 0;
    await t.pumpWidget(
      FluentApp(
        home: Center(child: KofiButton(onPressed: () => taps++)),
      ),
    );
    await t.tap(find.byKey(const ValueKey('kofi-button')));
    await t.pump();
    expect(taps, 1);
    expect(find.byTooltip('Support the project on Ko-fi'), findsOneWidget);
  });

  test('the donation link is the project\'s Ko-fi page', () {
    expect(kKofiUrl, 'https://ko-fi.com/projectandbunny');
  });
}
