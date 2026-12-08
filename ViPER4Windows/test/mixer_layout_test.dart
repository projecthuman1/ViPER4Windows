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

  // 900 = content width at the 1100 px minimum window (side menu open);
  // 1700 = a full HD window.
  for (final width in [900.0, 1700.0]) {
    testWidgets('mixer columns stay usable at $width px', (t) async {
      t.view.physicalSize = Size(width, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        FluentApp(theme: FluentThemeData.dark(), home: const MixerPage()),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      for (final s in t.widgetList<Slider>(find.byType(Slider))) {
        final box = t.getSize(find.byWidget(s));
        if (box.width > 0) {
          // Sliders in channel columns must stay wide enough to grab.
          expect(box.width, greaterThanOrEqualTo(80), reason: '$width px');
        }
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }
}
