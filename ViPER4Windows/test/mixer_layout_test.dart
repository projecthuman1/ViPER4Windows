import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/mixer_page.dart';
import 'package:viper4windows/services/mixer_service.dart';

void main() {
  test('send volume follows a loudness curve', () {
    expect(MixerService.sendTaper(0), 0);
    expect(MixerService.sendTaper(1), 1);
    expect(MixerService.sendTaper(0.5), closeTo(0.125, 1e-9)); // -18 dB
    expect(MixerService.sendTaper(0.1), closeTo(0.001, 1e-9)); // -60 dB
    expect(MixerService.sendTaper(2), 1);
    expect(MixerService.sendTaper(-1), 0);
  });

  // 920 = page width at the 1100 px minimum window with the side menu open;
  // 1700 = a full HD window.
  for (final width in [920.0, 1700.0]) {
    testWidgets('all mixer channels fit and stay usable at $width px', (
      t,
    ) async {
      t.view.physicalSize = Size(width, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        FluentApp(theme: FluentThemeData.dark(), home: const MixerPage()),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      // Every channel column is on screen (no sideways scrolling).
      for (final name in ['Default', 'Game', 'Chat', 'Media', 'Aux']) {
        final r = t.getRect(find.text(name).first);
        expect(r.right, lessThanOrEqualTo(width), reason: name);
      }
      expect(find.byType(Scrollbar), findsNothing);
      for (final e in find.byType(Slider).evaluate()) {
        final box = e.renderObject! as RenderBox;
        expect(
          box.localToGlobal(Offset.zero).dx + box.size.width,
          lessThanOrEqualTo(width),
        );
        // Big enough to grab.
        expect(box.size.width, greaterThanOrEqualTo(70), reason: '$width px');
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }
}
