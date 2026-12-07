import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/mixer_service.dart';

void main() {
  group('Mic pass-through', () {
    test('new setups default to pass-through', () {
      expect(MicInputChannel().passThrough, isTrue);
      final c = MicInputChannel()..load({});
      expect(c.passThrough, isTrue);
    });

    test('older settings already sending the mic keep cable mode', () {
      final c = MicInputChannel()..load({'stream': true});
      expect(c.passThrough, isFalse);
      final d = MicInputChannel()..load({'stream': false});
      expect(d.passThrough, isTrue);
    });

    test('saved mode round-trips', () {
      final c = MicInputChannel(passThrough: false, stream: false);
      final back = MicInputChannel()..load(c.toJson());
      expect(back.passThrough, isFalse);
    });
  });
}
