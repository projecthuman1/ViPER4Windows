import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

void main() {
  group("the user's own long zaag kicks play as recorded", () {
    test('on the root or the fifth already: not re-tuned', () {
      expect(ownKickSemis(5, 5), 0);
      expect(ownKickSemis(0, 5), 0); // C is the fifth of F
    });
    test('a semitone or two away: moved onto the nearer of the two', () {
      expect(ownKickSemis(5, 11), 1); // F to F#, the fifth of B
      expect(ownKickSemis(7, 11), -1);
      expect(ownKickSemis(1, 11), -2);
    });
    test('further off, or without a note: left exactly as it is', () {
      expect(ownKickSemis(5, 2), 0);
      expect(ownKickSemis(null, 2), 0);
      for (var k = 0; k < 12; k++) {
        for (var r = 0; r < 12; r++) {
          expect(ownKickSemis(k, r).abs(), lessThanOrEqualTo(2));
        }
      }
    });
  });
}
