import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/autoeq_service.dart';

void main() {
  group('AutoEq', () {
    test('parses the index', () {
      const md = '''
# Index
- [HyperX Cloud III](./Rtings/HMS%20II.3%20over-ear/HyperX%20Cloud%20III) by Rtings on HMS II.3
- [1MORE Aero (ANC Off)](./HypetheSonics/GRAS%20RA0045%20in-ear/1MORE%20Aero%20(ANC%20Off)) by HypetheSonics on GRAS RA0045
not a line
''';
      final e = AutoEqService.parseIndex(md);
      expect(e.length, 2);
      expect(e[0].name, 'HyperX Cloud III');
      expect(e[0].source, 'Rtings on HMS II.3');
      expect(e[0].path, 'Rtings/HMS%20II.3%20over-ear/HyperX%20Cloud%20III');
      expect(e[1].name, '1MORE Aero (ANC Off)');
    });

    test('converts a GraphicEQ curve to 31 bands', () {
      final pts = AutoEqService.parseGraphicEq(
        'GraphicEQ: 20 -2.0; 100 -2.0; 1000 0.0; 4000 -6.0; 20000 -20.0',
      );
      expect(pts.length, 5);
      final b = AutoEqService.toBands31(pts);
      expect(b.length, 31);
      expect(b[0], closeTo(-2.0, 0.05)); // 20 Hz
      expect(b[7], closeTo(-2.0, 0.05)); // 100 Hz
      expect(b[17], closeTo(0.0, 0.3)); // 1 kHz
      expect(b[23], closeTo(-6.0, 0.6)); // 4 kHz
      expect(b[30], -12.0); // 20 kHz clamped to the EQ range
    });

    test('flat curve gives flat bands', () {
      final b = AutoEqService.toBands31(
        AutoEqService.parseGraphicEq('GraphicEQ: 20 0; 20000 0'),
      );
      expect(b.every((v) => v == 0), isTrue);
    });

    test(
      'downloads a real correction',
      () async {
        final r = await AutoEqService.instance.search('hyperx cloud iii');
        final e = r.firstWhere((x) => x.name == 'HyperX Cloud III');
        final b = await AutoEqService.instance.bandsFor(e);
        expect(b.length, 31);
        expect(b.any((v) => v != 0), isTrue);
      },
      skip: Platform.environment['V4W_NETWORK_TESTS'] == '1'
          ? false
          : 'network test (set V4W_NETWORK_TESTS=1)',
    );
  });
}
