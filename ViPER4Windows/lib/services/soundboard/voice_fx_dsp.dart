// The voice changer, in Dart, for the soundboard's sounds: a line-for-line
// port of ViPER4WindowsAPO/VoiceFx.cpp + VoiceFx.h (the microphone's voice
// changer), so a sound with an effect sounds like your voice with it.
// Keep it in step with the C++: same constants, same order:
//   pitch shift -> ring modulator -> wobble -> bit crusher -> band filter
//   -> drive -> echo -> reverb -> + dry -> gain
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/voice_service.dart';

class _Bq {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
  bool on = false;

  void set(double b0, double b1, double b2, double a1, double a2) {
    this.b0 = b0;
    this.b1 = b1;
    this.b2 = b2;
    this.a1 = a1;
    this.a2 = a2;
    z1 = z2 = 0;
    on = true;
  }

  void clear() {
    b0 = 1;
    b1 = b2 = a1 = a2 = z1 = z2 = 0;
    on = false;
  }

  double run(double x) {
    final y = b0 * x + z1;
    z1 = b1 * x - a1 * y + z2;
    z2 = b2 * x - a2 * y;
    return y;
  }
}

class _Comb {
  Float32List buf = Float32List(1);
  int pos = 0;
  double store = 0;
}

class _Allpass {
  Float32List buf = Float32List(1);
  int pos = 0;
}

/// The VoiceFx parameters, clamped like VoiceFx::SetParams.
class _Params {
  bool on = false;
  double pitch = 0, ringHz = 0, ringMix = 1, wobble = 0, crush = 0;
  int band = 0;
  double drive = 0, echoMs = 0, echoFb = 0.3, echoMix = 0.4;
  double reverb = 0, dry = 0, gainDb = 0;
}

double _f(double v) => (Float32List(1)..[0] = v)[0]; // float rounding

class VoiceFxDsp {
  int _rate = 48000;
  final _p = _Params();

  // Pitch shifter (SOLA style), see VoiceFx.h.
  Float32List _pbuf = Float32List(4);
  int _pw = 0;
  bool _pitchOn = false;
  double _ratio = 1;
  double _d = 0, _dOld = 0;
  int _xf = 0;
  int _xfLen = 384;
  int _jLo = 576, _jHi = 1344;
  double _dMin = 0, _dMax = 0;

  double _ringPhase = 0, _ringStep = 0;

  Float32List _wbuf = Float32List(4);
  int _ww = 0;
  double _wobPhase = 0, _wobStep = 0;

  double _crushHold = 0;
  int _crushCount = 0, _crushEvery = 1;
  double _crushStep = 0;

  final _band = List.generate(4, (_) => _Bq());
  double _driveK = 1, _driveOut = 1;

  Float32List _ebuf = Float32List(4);
  int _ew = 0, _edelay = 0;

  final _comb = List.generate(4, (_) => _Comb());
  final _ap = List.generate(2, (_) => _Allpass());
  double _gain = 1;

  void prepare(int rate) {
    _rate = rate > 0 ? rate : 48000;
    _xfLen = math.max(16, _rate * 8 ~/ 1000);
    _jLo = math.max(8, _rate * 12 ~/ 1000);
    _jHi = math.max(_jLo + 8, _rate * 28 ~/ 1000);
    _pbuf = Float32List(_rate ~/ 10 + 4); // 100 ms
    _wbuf = Float32List(_rate * 20 ~/ 1000 + 4); // up to 20 ms wobble delay
    _ebuf = Float32List(_rate + 4); // 1 s echo
    // Freeverb-style tunings (44.1 kHz) scaled to our rate.
    const combs = [1116, 1188, 1277, 1356];
    const aps = [556, 441];
    for (var i = 0; i < 4; i++) {
      _comb[i].buf = Float32List(math.max(1, combs[i] * _rate ~/ 44100));
    }
    for (var i = 0; i < 2; i++) {
      _ap[i].buf = Float32List(math.max(1, aps[i] * _rate ~/ 44100));
    }
    reset();
    _setParams(_p);
  }

  void reset() {
    _pbuf.fillRange(0, _pbuf.length, 0);
    _wbuf.fillRange(0, _wbuf.length, 0);
    _ebuf.fillRange(0, _ebuf.length, 0);
    _pw = _ww = _ew = 0;
    _ringPhase = _wobPhase = 0;
    _xf = 0;
    _d = _dOld = _ratio > 1 ? _dMin + _jHi : _dMin + 1;
    _crushHold = 0;
    _crushCount = 0;
    for (final b in _band) {
      b.z1 = b.z2 = 0;
    }
    for (final c in _comb) {
      c.buf.fillRange(0, c.buf.length, 0);
      c.pos = 0;
      c.store = 0;
    }
    for (final a in _ap) {
      a.buf.fillRange(0, a.buf.length, 0);
      a.pos = 0;
    }
  }

  void setParams(VoiceFxSettings s) {
    final p = _Params()
      ..on = s.on
      ..pitch = s.pitch
      ..ringHz = s.ringHz
      ..ringMix = s.ringMix
      ..wobble = s.wobble
      ..crush = s.crush
      ..band = s.band
      ..drive = s.drive
      ..echoMs = s.echoMs
      ..echoFb = s.echoFb
      ..echoMix = s.echoMix
      ..reverb = s.reverb
      ..dry = s.dry
      ..gainDb = s.gain;
    _setParams(p);
  }

  void _setParams(_Params inP) {
    final wasOn = _p.on;
    _p
      ..on = inP.on
      ..pitch = inP.pitch.clamp(-12.0, 12.0)
      ..ringHz = inP.ringHz.clamp(0.0, 2000.0)
      ..ringMix = inP.ringMix.clamp(0.0, 1.0)
      ..wobble = inP.wobble.clamp(0.0, 1.0)
      ..crush = inP.crush.clamp(0.0, 1.0)
      ..band = inP.band.clamp(0, 4)
      ..drive = inP.drive.clamp(0.0, 1.0)
      ..echoMs = inP.echoMs.clamp(0.0, 1000.0)
      ..echoFb = inP.echoFb.clamp(0.0, 0.9)
      ..echoMix = inP.echoMix.clamp(0.0, 1.0)
      ..reverb = inP.reverb.clamp(0.0, 1.0)
      ..dry = inP.dry.clamp(0.0, 1.0)
      ..gainDb = inP.gainDb.clamp(-24.0, 24.0);
    if (_p.on && !wasOn) reset();

    final fs = _rate.toDouble();
    // Pitch: the read heads move through the window at (1 - ratio) per
    // sample; the delay shrinks when shifting up and grows when shifting
    // down.
    final pitchWasOn = _pitchOn;
    _ratio = math.pow(2.0, _p.pitch / 12.0).toDouble();
    _pitchOn = _p.pitch.abs() > 0.01;
    // Room the head needs: the crossfade reads _xfLen samples ahead and
    // moves (ratio - 1) per sample towards the write position.
    _dMin = _xfLen * math.max(_ratio - 1.0, 1.0) + 2;
    _dMax = math.min((_pbuf.length - 4).toDouble(), _dMin + _jHi * 2.0);
    if (_pitchOn && !pitchWasOn) {
      _xf = 0;
      _d = _dOld = _ratio > 1 ? _dMin + _jHi : _dMin + 1;
    }
    _d = _d.clamp(_dMin, math.max(_dMin, _dMax));

    _ringStep = _p.ringHz / fs;
    _wobStep = 5.0 / fs; // 5 Hz vibrato

    final bits = 16 - _p.crush * 12; // 16 .. 4 bits
    _crushStep = 2.0 / math.pow(2.0, bits);
    _crushEvery = 1 + (_p.crush * 7 + 0.5).toInt(); // hold 1..8

    // RBJ biquads for the band modes.
    void hp(_Bq q, double f) {
      final w = 2 * math.pi * f / fs, c = math.cos(w);
      final al = math.sin(w) / (2 * 0.7071);
      final a0 = 1 + al;
      q.set(
        (1 + c) / 2 / a0,
        -(1 + c) / a0,
        (1 + c) / 2 / a0,
        -2 * c / a0,
        (1 - al) / a0,
      );
    }

    void lp(_Bq q, double f) {
      final w = 2 * math.pi * f / fs, c = math.cos(w);
      final al = math.sin(w) / (2 * 0.7071);
      final a0 = 1 + al;
      q.set(
        (1 - c) / 2 / a0,
        (1 - c) / a0,
        (1 - c) / 2 / a0,
        -2 * c / a0,
        (1 - al) / a0,
      );
    }

    void pk(_Bq q, double f, double db, double qq) {
      final a = math.pow(10.0, db / 40).toDouble(), w = 2 * math.pi * f / fs;
      final c = math.cos(w), al = math.sin(w) / (2 * qq), a0 = 1 + al / a;
      q.set(
        (1 + al * a) / a0,
        -2 * c / a0,
        (1 - al * a) / a0,
        -2 * c / a0,
        (1 - al / a) / a0,
      );
    }

    for (final b in _band) {
      b.clear();
    }
    switch (_p.band) {
      case 1: // phone: 300 - 3400 Hz
        hp(_band[0], 300);
        hp(_band[1], 300);
        lp(_band[2], 3400);
        lp(_band[3], 3400);
      case 2: // radio / walkie-talkie
        hp(_band[0], 450);
        hp(_band[1], 450);
        lp(_band[2], 2600);
        pk(_band[3], 1500, 5, 1.0);
      case 3: // megaphone: narrow, honky
        hp(_band[0], 700);
        hp(_band[1], 700);
        lp(_band[2], 3800);
        pk(_band[3], 2000, 9, 1.4);
      case 4: // muffled (through a wall / underwater)
        lp(_band[0], 550);
        lp(_band[1], 550);
      default:
        break;
    }
    _driveK = 1 + _p.drive * 15;
    _driveOut = (1 + _p.drive * 2) / _driveK;
    _edelay = (_p.echoMs * 0.001 * fs).toInt();
    _edelay = math.min(_edelay, _ebuf.length - 2);
    _gain = math.pow(10.0, _p.gainDb / 20.0).toDouble();
  }

  // Linear interpolation, `delay` samples behind the write position.
  static double _read(Float32List buf, int write, double delay) {
    final n = buf.length;
    var pos = write - delay;
    while (pos < 0) {
      pos += n;
    }
    final i0 = pos.toInt() % n;
    final i1 = (i0 + 1) % n;
    final fr = pos - pos.floorToDouble();
    return buf[i0] + (buf[i1] - buf[i0]) * fr;
  }

  // Moves the read head by about one pitch period (12..28 ms), to the jump
  // whose waveform best matches what the head is about to play.
  void _pitchJump() {
    final n = _pbuf.length;
    final dir = _ratio > 1 ? 1.0 : -1.0;
    double at(double delay) {
      var pos = _pw - delay.floorToDouble();
      while (pos < 0) {
        pos += n;
      }
      return _pbuf[pos.toInt() % n];
    }

    var best = -1e30;
    var bestJ = (_jLo + _jHi) ~/ 2;
    for (var j = _jLo; j <= _jHi; j += 2) {
      final c = _d + dir * j;
      if (c - _xfLen < 1 || c > n - 4) continue;
      var xy = 0.0, yy = 1e-9;
      for (var k = 0; k < _xfLen; k += 2) {
        final x = at(_d - k), y = at(c - k);
        xy += x * y;
        yy += y * y;
      }
      final score = xy / math.sqrt(yy);
      if (score > best) {
        best = score;
        bestJ = j;
      }
    }
    _dOld = _d;
    _d = _d + dir * bestJ;
    _xf = _xfLen;
  }

  double run(double input) {
    if (!_p.on) return input;
    final inp = _f(input);
    var v = inp;

    if (_pitchOn) {
      final n = _pbuf.length;
      _pbuf[_pw] = v;
      if (_xf == 0 && (_ratio > 1 ? _d < _dMin : _d > _dMax)) _pitchJump();
      final cur = _read(_pbuf, _pw, _d);
      if (_xf > 0) {
        // Equal-gain crossfade: the two heads were aligned to match.
        final t = 1.0 - _xf / _xfLen;
        v = _read(_pbuf, _pw, _dOld) * (1 - t) + cur * t;
        _dOld += 1.0 - _ratio;
        --_xf;
      } else {
        v = cur;
      }
      _d += 1.0 - _ratio;
      _pw = (_pw + 1) % n;
    }

    if (_p.ringHz > 0) {
      _ringPhase += _ringStep;
      _ringPhase -= _ringPhase.floorToDouble();
      final m = math.sin(2 * math.pi * _ringPhase);
      v = v * (1 - _p.ringMix) + v * m * _p.ringMix;
    }

    if (_p.wobble > 0) {
      final n = _wbuf.length;
      _wbuf[_ww] = v;
      _wobPhase += _wobStep;
      _wobPhase -= _wobPhase.floorToDouble();
      final ms = 6 + 4 * _p.wobble * math.sin(2 * math.pi * _wobPhase);
      v = _read(_wbuf, _ww, ms * 0.001 * _rate);
      _ww = (_ww + 1) % n;
    }

    if (_p.crush > 0) {
      if (_crushCount++ % _crushEvery == 0) {
        _crushHold = _f((v / _crushStep).roundToDouble() * _crushStep);
      }
      v = _crushHold;
    }

    for (final b in _band) {
      if (b.on) v = b.run(v);
    }

    if (_p.drive > 0) v = _tanh(_driveK * v) * _driveOut;

    if (_edelay > 0) {
      final n = _ebuf.length;
      final d = _read(_ebuf, _ew, _edelay.toDouble());
      _ebuf[_ew] = v + d * _p.echoFb;
      _ew = (_ew + 1) % n;
      v += d * _p.echoMix;
    }

    if (_p.reverb > 0) {
      var acc = 0.0;
      for (final c in _comb) {
        final out = c.buf[c.pos];
        c.store = _f(out * 0.8 + c.store * 0.2); // damping
        c.buf[c.pos] = v * 0.25 + c.store * 0.84;
        c.pos = (c.pos + 1) % c.buf.length;
        acc += out;
      }
      for (final a in _ap) {
        final b = a.buf[a.pos];
        final out = -acc + b;
        a.buf[a.pos] = acc + b * 0.5;
        a.pos = (a.pos + 1) % a.buf.length;
        acc = out;
      }
      v = v * (1 - 0.5 * _p.reverb) + acc * _p.reverb;
    }

    v = v + inp * _p.dry;
    v *= _gain;
    if (!v.isFinite) {
      reset();
      v = 0;
    }
    return _f(v);
  }

  static double _tanh(double x) {
    if (x > 20) return 1;
    if (x < -20) return -1;
    final e = math.exp(2 * x);
    return (e - 1) / (e + 1);
  }
}

/// Seconds of silence added after a sound so its echo and reverb can ring
/// out.
double fxTailSeconds(VoiceFxSettings fx) {
  final echo = fx.echoMs > 0 && fx.echoFb > 0
      ? fx.echoMs / 1000 * math.log(1e-3) / math.log(math.max(fx.echoFb, 0.05))
      : fx.echoMs / 1000;
  return math.min(3.0, echo) + (fx.reverb > 0 ? 1.5 : 0);
}

/// [stereo48k] (interleaved) through the voice changer [fx]: mono in, the
/// effect with room for its tail, quiet end trimmed (50 ms kept), dual-mono
/// out. Unchanged when [fx] is off.
Float32List renderVoiceFx(Float32List stereo48k, VoiceFxSettings fx) {
  if (!fx.on) return stereo48k;
  const rate = 48000;
  final frames = stereo48k.length ~/ 2;
  final tail = (fxTailSeconds(fx) * rate).round();
  final dsp = VoiceFxDsp()
    ..prepare(rate)
    ..setParams(fx);
  final mono = Float32List(frames + tail);
  for (var i = 0; i < frames; i++) {
    mono[i] = dsp.run((stereo48k[2 * i] + stereo48k[2 * i + 1]) / 2);
  }
  for (var i = frames; i < mono.length; i++) {
    mono[i] = dsp.run(0);
  }
  // Trim the tail where it has died away (below -60 dBFS), keeping 50 ms.
  var last = mono.length - 1;
  while (last >= frames && mono[last].abs() < 1e-3) {
    last--;
  }
  final len = math.min(mono.length, math.max(frames, last + 1 + rate ~/ 20));
  final out = Float32List(len * 2);
  for (var i = 0; i < len; i++) {
    out[2 * i] = out[2 * i + 1] = mono[i];
  }
  return out;
}
