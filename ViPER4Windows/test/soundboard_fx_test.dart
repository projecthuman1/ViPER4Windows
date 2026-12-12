import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/soundboard/voice_fx_dsp.dart';
import 'package:viper4windows/services/voice_service.dart';

const _sr = 48000;

Float32List _sine(double seconds, double hz, {double amp = 0.5}) {
  final n = (seconds * _sr).round();
  final out = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    out[2 * i] = out[2 * i + 1] = amp * math.sin(2 * math.pi * hz * i / _sr);
  }
  return out;
}

VoiceFxSettings _fx(Map<String, num> v) => VoiceFxSettings()
  ..load(v)
  ..on = true;

/// Left channel, frames [from]..[to].
List<double> _left(Float32List x, int from, int to) => [
  for (var i = from; i < to; i++) x[2 * i].toDouble(),
];

double _rms(List<double> x) =>
    math.sqrt(x.fold(0.0, (s, v) => s + v * v) / x.length);

/// Frequency from rising zero crossings.
double _hz(List<double> x) {
  var first = -1, last = -1, n = 0;
  for (var i = 1; i < x.length; i++) {
    if (x[i - 1] < 0 && x[i] >= 0) {
      if (first < 0) first = i;
      last = i;
      n++;
    }
  }
  return (n - 1) * _sr / (last - first);
}

void main() {
  test('off is the input itself', () {
    final x = _sine(0.5, 440);
    expect(identical(renderVoiceFx(x, VoiceFxSettings()), x), isTrue);
  });

  test('+6 dB doubles the level', () {
    final x = _sine(0.5, 440);
    final out = renderVoiceFx(x, _fx({'gain': 6.0206}));
    expect(out.length, x.length); // no tail without echo or reverb
    for (var i = 0; i < x.length; i += 97) {
      expect(out[i], closeTo(x[i] * 2, 1e-4));
    }
  });

  test('pitch +12 makes 440 Hz about 880 Hz', () {
    final out = renderVoiceFx(_sine(1, 440), _fx({'pitch': 12}));
    final hz = _hz(_left(out, _sr ~/ 4, _sr * 3 ~/ 4));
    expect(hz, closeTo(880, 880 * 0.05));
  });

  test('pitch -12 makes 440 Hz about 220 Hz', () {
    final out = renderVoiceFx(_sine(1, 440), _fx({'pitch': -12}));
    final hz = _hz(_left(out, _sr ~/ 4, _sr * 3 ~/ 4));
    expect(hz, closeTo(220, 220 * 0.05));
  });

  test('a 250 ms echo puts the impulse 12000 samples later', () {
    final x = Float32List(2 * _sr)
      ..[0] = 1
      ..[1] = 1;
    final out = renderVoiceFx(
      x,
      _fx({'echoMs': 250, 'echoFb': 0, 'echoMix': 1}),
    );
    final l = _left(out, 1, out.length ~/ 2);
    var at = 0;
    for (var i = 0; i < l.length; i++) {
      if (l[i].abs() > l[at].abs()) at = i;
    }
    expect(at + 1, closeTo(12000, 2));
    expect(l[at], closeTo(1, 0.01));
  });

  test('the phone band cuts 100 Hz by more than 12 dB', () {
    final x = _sine(1, 100);
    final out = renderVoiceFx(x, _fx({'band': 1}));
    final before = _rms(_left(x, _sr ~/ 2, _sr));
    final after = _rms(_left(out, _sr ~/ 2, _sr));
    expect(20 * math.log(after / before) / math.ln10, lessThan(-12));
  });

  test('the tail follows echo and reverb, and the output is dual-mono', () {
    expect(fxTailSeconds(_fx({})), 0);
    expect(fxTailSeconds(_fx({'echoMs': 250, 'echoFb': 0})), 0.25);
    expect(
      fxTailSeconds(_fx({'echoMs': 250, 'echoFb': 0.5})),
      closeTo(0.25 * math.log(1e-3) / math.log(0.5), 1e-9),
    );
    expect(fxTailSeconds(_fx({'echoMs': 1000, 'echoFb': 0.9})), 3);
    expect(fxTailSeconds(_fx({'reverb': 0.5})), 1.5);
    expect(
      fxTailSeconds(_fx({'echoMs': 500, 'echoFb': 0.9, 'reverb': 0.2})),
      4.5,
    );

    // A sine with left and right different comes out the same in both.
    final x = _sine(0.5, 300);
    for (var i = 0; i < x.length; i += 2) {
      x[i + 1] = 0;
    }
    final fx = _fx({'echoMs': 200, 'echoFb': 0.5, 'reverb': 0.3});
    final out = renderVoiceFx(x, fx);
    final frames = out.length ~/ 2;
    expect(frames, greaterThan(x.length ~/ 2));
    expect(
      frames,
      lessThanOrEqualTo(x.length ~/ 2 + (fxTailSeconds(fx) * _sr).round()),
    );
    for (var i = 0; i < out.length; i += 2) {
      expect(out[i], out[i + 1]);
    }
  });

  test('the robot and the other presets stay finite and bounded', () {
    final x = _sine(1, 220, amp: 0.8);
    for (final p in voiceFxPresets) {
      final fx = VoiceFxSettings();
      p.applyTo(fx);
      final out = renderVoiceFx(x, fx);
      for (var i = 0; i < out.length; i += 31) {
        expect(out[i].isFinite, isTrue, reason: p.name);
        expect(out[i].abs(), lessThan(8), reason: p.name);
      }
    }
  });
}
