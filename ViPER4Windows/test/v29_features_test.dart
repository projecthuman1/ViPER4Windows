import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/diagnostics_service.dart';
import 'package:viper4windows/services/peq_import.dart';

const _autoEq = '''
Preamp: -6.4 dB
Filter 1: ON LSC Fc 105 Hz Gain 5.6 dB Q 0.70
Filter 2: ON PK Fc 3200 Hz Gain -3.1 dB Q 2.10
Filter 3: OFF PK Fc 5000 Hz Gain 9 dB Q 1
Filter 4: ON HSC Fc 10000 Hz Gain -2.0 dB Q 0.70
Filter 5: ON HP Fc 25 Hz
Filter 6: ON PK Fc 1000 Hz Gain 2 dB BW Oct 1.0
Filter 7: ON XYZ Fc 1000 Hz
''';

void main() {
  group('Equalizer APO import', () {
    test('reads preamp and filters, skips OFF and unknown', () {
      final r = parseEqualizerApo(_autoEq);
      expect(r.preamp, closeTo(-6.4, 1e-9));
      expect(r.bands.length, 5);
      expect(r.bands[0].type, PeqType.lowShelf);
      expect(r.bands[0].freq, 105);
      expect(r.bands[0].gain, closeTo(5.6, 1e-9));
      expect(r.bands[1].type, PeqType.peak);
      expect(r.bands[1].q, closeTo(2.1, 1e-9));
      expect(r.bands[2].type, PeqType.highShelf);
      expect(r.bands[3].type, PeqType.highPass);
      // 1 octave bandwidth is Q ~1.414.
      expect(r.bands[4].q, closeTo(1.414, 0.01));
      expect(r.notes.any((n) => n.contains('XYZ')), isTrue);
    });

    test('GraphicEQ line and channel warning', () {
      final r = parseEqualizerApo(
        'Channel: L\nGraphicEQ: 20 -1; 1000 0; 20000 2\n',
      );
      expect(r.graphicEq, startsWith('GraphicEQ:'));
      expect(r.bands, isEmpty);
      expect(r.notes.length, 1);
    });

    test('caps at 20 filters', () {
      final text = List.generate(
        25,
        (i) => 'Filter: ON PK Fc ${100 + i * 10} Hz Gain 1 dB Q 1',
      ).join('\n');
      final r = parseEqualizerApo(text);
      expect(r.bands.length, ParametricEqState.capacity);
    });

    test('export then import gives the same EQ', () {
      final r = parseEqualizerApo(_autoEq);
      final back = parseEqualizerApo(toEqualizerApo(r.preamp, r.bands));
      expect(back.preamp, closeTo(r.preamp, 0.05));
      expect(back.bands.length, r.bands.length);
      for (var i = 0; i < r.bands.length; i++) {
        expect(back.bands[i].type, r.bands[i].type);
        expect(back.bands[i].freq, closeTo(r.bands[i].freq, 0.5));
        expect(back.bands[i].q, closeTo(r.bands[i].q, 0.01));
      }
    });
  });

  group('response curve', () {
    test('peak filter gives its gain at the centre', () {
      final b = [PeqBand(type: PeqType.peak, freq: 1000, q: 1, gain: 6)];
      expect(peqResponseDb(b, 0, 1000), closeTo(6, 0.01));
      expect(peqResponseDb(b, -3, 1000), closeTo(3, 0.01));
      expect(peqResponseDb(b, 0, 20), closeTo(0, 0.1));
    });

    test('shelves reach full gain away from the corner', () {
      final ls = [PeqBand(type: PeqType.lowShelf, freq: 100, q: 0.7, gain: 6)];
      expect(peqResponseDb(ls, 0, 20), closeTo(6, 0.3));
      expect(peqResponseDb(ls, 0, 100), closeTo(3, 0.1));
      final hp = [PeqBand(type: PeqType.highPass, freq: 100, q: 0.707)];
      expect(peqResponseDb(hp, 0, 100), closeTo(-3, 0.1));
    });
  });

  group('model', () {
    test('parametric EQ round-trips through JSON', () {
      final p = ParametricEqState()
        ..enable = true
        ..preamp = -4.5
        ..source = 'AutoEq: test'
        ..bands = [PeqBand(type: 2, freq: 8000, q: 0.7, gain: -2)];
      final back = ParametricEqState()
        ..loadFromJson(jsonDecode(jsonEncode(p.toJson())));
      expect(back.toJson(), p.toJson());
    });

    test('bad band values are clamped', () {
      final b = PeqBand.fromJson({'type': 9, 'freq': 5, 'q': 0, 'gain': 99});
      expect(b.type, 5);
      expect(b.freq, 10);
      expect(b.q, 0.05);
      expect(b.gain, 30);
    });
  });

  group('diagnostics redaction', () {
    final d = DiagnosticsService(
      env: {
        'USERNAME': 'Alice',
        'COMPUTERNAME': 'DESKTOP-AB12CD',
        'USERDOMAIN': 'DESKTOP-AB12CD',
      },
    );

    test('user folders in every spelling', () {
      expect(d.redact(r'C:\Users\alice\AppData'), r'C:\Users\<user>\AppData');
      expect(d.redact(r'"C:\Users\Alice\x"'), r'"C:\Users\<user>\x"');
      expect(d.redact('d:/users/Bob Smith/x'), 'd:/users/<user>/x');
    });

    test('account, PC name, SID and e-mail', () {
      final out = d.redact(
        'user alice on DESKTOP-AB12CD sid S-1-5-21-1-2-3-1001 a.b@x.com',
      );
      expect(out, 'user <user> on <pc> sid <sid> <email>');
    });

    test('very short names are left alone', () {
      final s = DiagnosticsService(env: {'USERNAME': 'al'});
      expect(s.redact('also'), 'also');
    });
  });
}
