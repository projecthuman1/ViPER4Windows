// Zaagify sound FX audio: the voice changer effect at the edit's rate (its
// echo on the beat, its tail fitted to the room a placement leaves), what a
// sound is like (where its transient, peak and loud part are, a hit, a
// riser or a phrase), cutting it to its place, and tuning it to the key.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/soundboard/voice_fx_dsp.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_place.dart';

export 'package:viper4windows/services/zaag/zaag_sfx_mix.dart' show sfxLoudDb;

/// The beat divisions an echo snaps to.
const kSfxEchoDivisions = [0.25, 0.375, 0.5, 0.75, 1.0, 1.5, 2.0];

VoiceFxSettings _copy(VoiceFxSettings fx) =>
    VoiceFxSettings()..load(fx.toJson());

/// [fx] with its echo delay on the nearest musical division of a beat of
/// [beatSec] ([kSfxEchoDivisions], at most 1 s); [fx] itself when the echo
/// is off.
VoiceFxSettings syncEchoToTempo(VoiceFxSettings fx, double beatSec) {
  if (fx.echoMs <= 0 || !(beatSec > 0)) return fx;
  double? best;
  for (final d in kSfxEchoDivisions) {
    final ms = d * beatSec * 1000;
    if (ms > 1000) continue;
    if (best == null || (ms - fx.echoMs).abs() < (best - fx.echoMs).abs()) {
      best = ms;
    }
  }
  if (best == null) return fx;
  return _copy(fx)..echoMs = best;
}

/// Pearson correlation of the two channels of interleaved [stereo].
double _lrCorr(Float32List stereo) {
  final n = stereo.length ~/ 2;
  var sl = 0.0, sr = 0.0, sll = 0.0, srr = 0.0, slr = 0.0;
  for (var i = 0; i < n; i++) {
    final l = stereo[2 * i].toDouble(), r = stereo[2 * i + 1].toDouble();
    sl += l;
    sr += r;
    sll += l * l;
    srr += r * r;
    slr += l * r;
  }
  if (n == 0) return 1;
  final cov = slr - sl * sr / n;
  final vl = sll - sl * sl / n, vr = srr - sr * sr / n;
  if (vl <= 1e-12 || vr <= 1e-12) return vl <= 1e-12 && vr <= 1e-12 ? 1 : 0;
  return cov / math.sqrt(vl * vr);
}

/// [stereo] (interleaved, at [rate]) through [fx]: dual mono when the
/// input is near mono (L/R correlation >= 0.98), else one effect per
/// channel (the width stays). Adds up to [maxTail] s of tail (default:
/// what the effect needs, [fxTailSeconds], plus 0.1 s for the pitch
/// shifter's delay), then trims where it has died away (below -60 dB under
/// its peak), keeping 50 ms. [stereo] itself when [fx] is off.
Float32List renderSfxFx(
  Float32List stereo,
  VoiceFxSettings fx, {
  required int rate,
  double? maxTail,
}) {
  if (!fx.on) return stereo;
  final frames = stereo.length ~/ 2;
  var tailSec = fxTailSeconds(fx) + 0.1;
  if (maxTail != null) tailSec = math.min(tailSec, math.max(0.0, maxTail));
  final tail = (tailSec * rate).round();
  final total = frames + tail;
  final out = Float32List(total * 2);
  if (_lrCorr(stereo) >= 0.98) {
    final dsp = VoiceFxDsp()
      ..prepare(rate)
      ..setParams(fx);
    for (var i = 0; i < total; i++) {
      final x = i < frames ? (stereo[2 * i] + stereo[2 * i + 1]) / 2 : 0.0;
      out[2 * i] = out[2 * i + 1] = dsp.run(x);
    }
  } else {
    for (var ch = 0; ch < 2; ch++) {
      final dsp = VoiceFxDsp()
        ..prepare(rate)
        ..setParams(fx);
      for (var i = 0; i < total; i++) {
        out[2 * i + ch] = dsp.run(i < frames ? stereo[2 * i + ch] : 0.0);
      }
    }
  }
  var peak = 0.0;
  for (final v in out) {
    if (v.abs() > peak) peak = v.abs();
  }
  final thr = peak * 1e-3;
  var last = total - 1;
  while (last >= frames &&
      out[2 * last].abs() < thr &&
      out[2 * last + 1].abs() < thr) {
    last--;
  }
  final len = math.min(total, math.max(frames, last + 1 + rate ~/ 20));
  return len == total ? out : Float32List.sublistView(out, 0, len * 2);
}

/// [stereo] without its silent edges (under -45 dB below its peak), 2 ms
/// kept before the sound and 10 ms after it; null when it is silent (peak
/// under 1e-4).
Float32List? trimSfxSilence(Float32List stereo, int rate) {
  var peak = 0.0;
  for (final v in stereo) {
    if (v.abs() > peak) peak = v.abs();
  }
  if (peak < 1e-4) return null;
  final thr = peak * math.pow(10, -45 / 20);
  final n = stereo.length ~/ 2;
  var a = 0, b = n - 1;
  while (a < n && stereo[2 * a].abs() < thr && stereo[2 * a + 1].abs() < thr) {
    a++;
  }
  while (b > a && stereo[2 * b].abs() < thr && stereo[2 * b + 1].abs() < thr) {
    b--;
  }
  a = math.max(0, a - (0.002 * rate).round());
  b = math.min(n - 1, b + (0.01 * rate).round());
  if (a == 0 && b == n - 1) return stereo;
  return Float32List.fromList(stereo.sublist(2 * a, 2 * (b + 1)));
}

/// Power (mean of both channels) per [hopSec] frame of [win] seconds,
/// frame k centred at (k + 0.5) * hop.
Float64List _framesPower(Float32List x, int rate, double hopSec) {
  final hop = math.max(1, (hopSec * rate).round());
  final n = x.length ~/ 2;
  final m = (n + hop - 1) ~/ hop;
  final out = Float64List(m);
  for (var k = 0; k < m; k++) {
    var s = 0.0;
    final a = k * hop, b = math.min(n, a + hop);
    for (var i = a; i < b; i++) {
      s += 0.5 * (x[2 * i] * x[2 * i] + x[2 * i + 1] * x[2 * i + 1]);
    }
    out[k] = s / math.max(1, b - a);
  }
  return out;
}

double _dbP(double p) => 10 * math.log(math.max(p, 1e-20)) / math.ln10;

/// Where the main transient of [x] is (seconds from its start): the first
/// time its 5 ms level gets within 15 dB of the peak, then the rise of
/// that event to within 12 dB of its own top (the next 80 ms).
double _onset(Float32List x, int rate) {
  final hop = math.max(1, (0.001 * rate).round());
  final half = math.max(1, (0.0025 * rate).round());
  final n = x.length ~/ 2;
  if (n == 0) return 0;
  // Prefix sums of power for the 5 ms windows.
  final pre = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    pre[i + 1] =
        pre[i] + 0.5 * (x[2 * i] * x[2 * i] + x[2 * i + 1] * x[2 * i + 1]);
  }
  final m = (n + hop - 1) ~/ hop;
  final env = Float64List(m);
  var top = 0.0;
  for (var k = 0; k < m; k++) {
    final c = k * hop;
    final a = math.max(0, c - half), b = math.min(n, c + half);
    env[k] = (pre[b] - pre[a]) / math.max(1, b - a);
    if (env[k] > top) top = env[k];
  }
  if (top <= 0) return 0;
  var f1 = 0;
  while (f1 < m && env[f1] < top * math.pow(10, -15 / 10)) {
    f1++;
  }
  if (f1 >= m) return 0;
  var local = 0.0;
  final reach = math.min(m, f1 + (0.08 * rate / hop).round());
  for (var k = f1; k < reach; k++) {
    if (env[k] > local) local = env[k];
  }
  var k = f1;
  while (k < reach && env[k] < local * math.pow(10, -12 / 10)) {
    k++;
  }
  return k * hop / rate;
}

/// How late [wet] plays [dry] (0-80 ms): the lag of the best match of
/// their 1 ms levels over the first 1.5 s.
double _delay(Float32List dry, Float32List wet, int rate) {
  final hop = math.max(1, (0.001 * rate).round());
  Float64List env(Float32List x) {
    final m = math.min(x.length ~/ 2, (1.5 * rate).round()) ~/ hop;
    final e = Float64List(m);
    for (var k = 0; k < m; k++) {
      var s = 0.0;
      for (var i = k * hop; i < (k + 1) * hop; i++) {
        s += x[2 * i].abs() + x[2 * i + 1].abs();
      }
      e[k] = s;
    }
    return e;
  }

  final d = env(dry), w = env(wet);
  var best = -1.0;
  var lag = 0;
  for (var l = 0; l <= 80; l++) {
    var xy = 0.0, yy = 0.0;
    for (var k = 0; k + l < w.length && k < d.length; k++) {
      xy += d[k] * w[k + l];
      yy += w[k + l] * w[k + l];
    }
    final c = yy > 0 ? xy / math.sqrt(yy) : 0.0;
    if (c > best) {
      best = c;
      lag = l;
    }
  }
  return lag * hop / rate;
}

/// What [dry] (the trimmed, tuned sound, interleaved stereo at [rate]) is
/// like as it plays through its effect ([wet]; the same list without one):
/// its body, transient, peak and loud part, its effect's tail and its
/// shape. [delayed]: the effect plays the sound late (a pitch shift or
/// wobble reads behind), so the times move by that delay, as found in
/// [wet].
SfxSoundInfo measureSfx(
  Float32List dry,
  Float32List wet,
  int rate, {
  bool delayed = false,
}) {
  const hop = 0.01;
  final p = _framesPower(dry, rate, hop);
  final m = p.length;
  if (m == 0) {
    return const SfxSoundInfo(
      bodySec: 0,
      onsetSec: 0,
      peakSec: 0,
      shape: SfxShape.hit,
    );
  }
  var top = 0.0;
  for (final v in p) {
    if (v > top) top = v;
  }
  final topDb = _dbP(top);
  var endF = m - 1;
  while (endF > 0 && _dbP(p[endF]) < topDb - 45) {
    endF--;
  }
  var bodySec = math.min((endF + 1) * hop, dry.length / 2 / rate);
  var loudF = endF;
  while (loudF > 0 && _dbP(p[loudF]) < topDb - 20) {
    loudF--;
  }
  var loudEnd = math.min((loudF + 1) * hop, bodySec);
  // The loudest 50 ms.
  var best = -1.0, bestK = 0;
  for (var k = 0; k <= endF; k++) {
    var s = 0.0;
    for (var j = k; j < math.min(endF + 1, k + 5); j++) {
      s += p[j];
    }
    if (s > best) {
      best = s;
      bestK = k;
    }
  }
  var peakSec = math.min(bestK * hop + 0.025, bodySec);
  var onsetSec = math.min(_onset(dry, rate), bodySec);

  // Shape, on the body's 10 ms levels.
  final bodyF = endF + 1;
  double meanDb(int a, int b) {
    var s = 0.0;
    for (var k = a; k < b; k++) {
      s += math.max(_dbP(p[k]), topDb - 60);
    }
    return b > a ? s / (b - a) : topDb - 60;
  }

  double meanPowDb(int a, int b) {
    var s = 0.0;
    for (var k = a; k < b; k++) {
      s += p[k];
    }
    return _dbP(b > a ? s / (b - a) : 0);
  }

  final rise =
      meanDb(bodyF - bodyF ~/ 3, bodyF) - meanDb(0, math.max(1, bodyF ~/ 4));
  // Separate bursts (words, syllables): dips of 30 ms or more, 15 dB under
  // the louder parts on both sides.
  var bursts = 0;
  {
    var k = 0;
    var inGap = true;
    while (k < bodyF) {
      final loud = _dbP(p[k]) >= topDb - 20;
      if (loud && inGap) {
        bursts++;
        inGap = false;
      } else if (!loud && !inGap) {
        // A gap only when it lasts and goes deep.
        var j = k;
        var deep = false;
        while (j < bodyF && _dbP(p[j]) < topDb - 20) {
          if (_dbP(p[j]) < topDb - 35) deep = true;
          j++;
        }
        if (j - k >= 3 && deep) inGap = true;
        k = j;
        continue;
      }
      k++;
    }
  }
  final SfxShape shape;
  if (rise >= 9 && peakSec >= 0.65 * bodySec && bodySec >= 1.0) {
    shape = SfxShape.riser;
  } else if (bodySec <= 1.2 ||
      (bursts < 3 &&
          peakSec <= 0.3 * bodySec &&
          meanPowDb(bodyF - (bodyF * 2) ~/ 5, bodyF) <= topDb - 12)) {
    shape = SfxShape.hit;
  } else {
    shape = SfxShape.phrase;
  }
  // A riser's transient is where it starts.
  if (shape == SfxShape.riser) onsetSec = 0;

  var tailSec = 0.0;
  if (!identical(dry, wet)) {
    // The effect's delay: where the level of [wet] follows [dry] best (an
    // echo or reverb adds level later, which an onset would read as delay).
    final lat = delayed ? _delay(dry, wet, rate) : 0.0;
    onsetSec += lat;
    peakSec += lat;
    loudEnd += lat;
    bodySec += lat;
    final w = _framesPower(wet, rate, hop);
    var wtop = 0.0;
    for (final v in w) {
      if (v > wtop) wtop = v;
    }
    var wEnd = w.length - 1;
    while (wEnd > 0 && _dbP(w[wEnd]) < _dbP(wtop) - 60) {
      wEnd--;
    }
    tailSec = math.max(0.0, (wEnd + 1) * hop - bodySec);
  }
  return SfxSoundInfo(
    bodySec: bodySec,
    onsetSec: onsetSec,
    peakSec: peakSec,
    tailSec: tailSec,
    shape: shape,
    loudEndSec: loudEnd,
  );
}

/// [fx] with a tail that dies away (-60 dB) within [tailAvail] seconds: the
/// echo's feedback lowered so its repeats fade out in time (none when not
/// even one fits), the reverb turned down (to as little as 35%). [fx]
/// itself when its tail already fits, or it is off.
VoiceFxSettings fitFxToTail(VoiceFxSettings fx, double tailAvail) {
  if (!fx.on || fxTailSeconds(fx) <= tailAvail) return fx;
  final f = _copy(fx);
  if (f.echoMs > 0 && f.echoFb > 0) {
    final repeats = tailAvail / (f.echoMs / 1000);
    if (repeats < 1) {
      f.echoFb = 0;
    } else {
      // A repeat k delays in is fb^(k-1) * mix: down 60 dB by the end.
      final fb = math.pow(1e-3, 1 / repeats).toDouble();
      if (fb < f.echoFb) f.echoFb = fb;
    }
  }
  if (f.reverb > 0) f.reverb *= (tailAvail / 1.5).clamp(0.35, 1.0);
  return f;
}

/// [pcm] (interleaved stereo) cut to frames [headFrames]..[keepFrames]:
/// an equal-power fade of [fadeFrames] that ends at [keepFrames] (its last
/// sample silent), and when the head is cut a fade-in of [fadeInFrames].
/// Padded with silence when [pcm] is shorter.
Float32List fitHit(
  Float32List pcm, {
  int headFrames = 0,
  int fadeInFrames = 0,
  required int keepFrames,
  required int fadeFrames,
}) {
  final n = pcm.length ~/ 2;
  final len = math.max(0, keepFrames - headFrames);
  final out = Float32List(len * 2);
  final fade = math.min(fadeFrames, len);
  final fin = headFrames > 0 ? math.min(fadeInFrames, len) : 0;
  for (var j = 0; j < len; j++) {
    final i = headFrames + j;
    if (i >= n) break;
    var g = 1.0;
    if (j < fin) g *= math.sin(math.pi / 2 * (j + 1) / (fin + 1));
    final left = len - 1 - j; // samples until the end
    if (left < fade) g *= math.sin(math.pi / 2 * left / fade);
    out[2 * j] = pcm[2 * i] * g;
    out[2 * j + 1] = pcm[2 * i + 1] * g;
  }
  return out;
}

/// The pitch of [stereo] (YIN, 70-1000 Hz, on its loudest 200 ms) as a
/// pitch class (0 = C) and cents off the A440 grid; null when it has no
/// clear pitch (clarity under 0.75: noise, a drum).
({int pc, double cents})? sfxPitch(Float32List stereo, int rate) {
  final n = stereo.length ~/ 2;
  final win = (0.2 * rate).round();
  final tauMin = (rate / 1000).floor(), tauMax = (rate / 70).ceil();
  if (n < win || win <= tauMax + 16) return null;
  // The loudest 200 ms.
  final pre = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    final v = (stereo[2 * i] + stereo[2 * i + 1]) / 2;
    pre[i + 1] = pre[i] + v * v;
  }
  var a0 = 0;
  var best = -1.0;
  final step = math.max(1, (0.01 * rate).round());
  for (var a = 0; a + win <= n; a += step) {
    final e = pre[a + win] - pre[a];
    if (e > best) {
      best = e;
      a0 = a;
    }
  }
  final x = Float64List(win);
  for (var i = 0; i < win; i++) {
    x[i] = (stereo[2 * (a0 + i)] + stereo[2 * (a0 + i) + 1]) / 2;
  }
  final w = win - tauMax - 1;
  final d = Float64List(tauMax + 2);
  for (var tau = 1; tau <= tauMax + 1; tau++) {
    var s = 0.0;
    for (var i = 0; i < w; i++) {
      final v = x[i] - x[i + tau];
      s += v * v;
    }
    d[tau] = s;
  }
  // Cumulative mean normalised difference.
  final c = Float64List(tauMax + 2)..[0] = 1;
  var run = 0.0;
  for (var tau = 1; tau <= tauMax + 1; tau++) {
    run += d[tau];
    c[tau] = run > 0 ? d[tau] * tau / run : 1;
  }
  var tau = -1;
  for (var t = tauMin; t <= tauMax; t++) {
    if (c[t] < 0.15) {
      while (t + 1 <= tauMax && c[t + 1] < c[t]) {
        t++;
      }
      tau = t;
      break;
    }
  }
  if (tau < 0) {
    var lo = tauMin;
    for (var t = tauMin; t <= tauMax; t++) {
      if (c[t] < c[lo]) lo = t;
    }
    tau = lo;
  }
  if (1 - c[tau] < 0.75) return null;
  // Parabolic interpolation.
  var t = tau.toDouble();
  if (tau > 1 && tau <= tauMax) {
    final y0 = c[tau - 1], y1 = c[tau], y2 = c[tau + 1];
    final den = y0 - 2 * y1 + y2;
    if (den.abs() > 1e-12) t += 0.5 * (y0 - y2) / den;
  }
  final hz = rate / t;
  if (hz < 70 || hz > 1000) return null;
  final midi = 69 + 12 * math.log(hz / 440) / math.ln2;
  final r = midi.round();
  return (pc: (r % 12 + 12) % 12, cents: (midi - r) * 100);
}

/// Pitch [p] moved by [semis] semitones (what an effect's pitch shift
/// makes of it), as a pitch class and cents off the A440 grid.
({int pc, double cents}) sfxShiftPitch(
  ({int pc, double cents}) p,
  double semis,
) {
  final x = p.pc + p.cents / 100 + semis;
  final r = x.round();
  return (pc: (r % 12 + 12) % 12, cents: (x - r) * 100);
}

/// Semitones (-6..+6) that move a sound of pitch [p] onto the nearest note
/// of [key]'s scale in the song's tuning ([tuningCents] off A440): its root
/// or fifth when one is within 2 semitones, else the nearest scale note.
double sfxTuneSemitones(
  ({int pc, double cents}) p,
  SongKey key,
  double tuningCents,
) {
  final scale = key.minor
      ? const [0, 2, 3, 5, 7, 8, 10]
      : const [0, 2, 4, 5, 7, 9, 11];
  final x = p.pc + p.cents / 100;
  double delta(int step) {
    final target = key.root + step + tuningCents / 100;
    var d = (target - x) % 12;
    if (d >= 6) d -= 12;
    return d;
  }

  double? strong;
  for (final s in const [0, 7]) {
    final d = delta(s);
    if (d.abs() <= 2 && (strong == null || d.abs() < strong.abs())) {
      strong = d;
    }
  }
  if (strong != null) return strong;
  var best = delta(scale.first);
  for (final s in scale) {
    final d = delta(s);
    if (d.abs() < best.abs()) best = d;
  }
  return best.clamp(-6.0, 6.0);
}

/// [stereo] played 2^([semis]/12) times as fast (Catmull-Rom; up a
/// semitone is shorter and higher), not normalised or trimmed.
Float32List resampleSemis(Float32List stereo, double semis) {
  if (semis == 0) return stereo;
  final r = math.pow(2, semis / 12).toDouble();
  final n = stereo.length ~/ 2;
  if (n < 2) return stereo;
  final m = ((n - 1) / r).floor() + 1;
  final out = Float32List(m * 2);
  double at(int i, int ch) => stereo[2 * i.clamp(0, n - 1) + ch];
  for (var j = 0; j < m; j++) {
    final pos = j * r;
    final i = pos.floor();
    final f = pos - i;
    for (var ch = 0; ch < 2; ch++) {
      final y0 = at(i - 1, ch), y1 = at(i, ch);
      final y2 = at(i + 1, ch), y3 = at(i + 2, ch);
      out[2 * j + ch] =
          y1 +
          0.5 *
              f *
              (y2 -
                  y0 +
                  f *
                      (2 * y0 -
                          5 * y1 +
                          4 * y2 -
                          y3 +
                          f * (3 * (y1 - y2) + y3 - y0)));
    }
  }
  return out;
}

/// A 2nd-order Butterworth high-pass at [hz] on interleaved stereo [x], in
/// place (keeps a sound's low end off the kicks').
void sfxHighPass(Float32List x, int rate, double hz) {
  final w = 2 * math.pi * hz / rate, c = math.cos(w);
  final al = math.sin(w) / math.sqrt2;
  final a0 = 1 + al;
  final b0 = (1 + c) / 2 / a0, b1 = -(1 + c) / a0, b2 = b0;
  final a1 = -2 * c / a0, a2 = (1 - al) / a0;
  final n = x.length ~/ 2;
  for (var ch = 0; ch < 2; ch++) {
    var z1 = 0.0, z2 = 0.0;
    for (var i = 0; i < n; i++) {
      final v = x[2 * i + ch].toDouble();
      final y = b0 * v + z1;
      z1 = b1 * v - a1 * y + z2;
      z2 = b2 * v - a2 * y;
      x[2 * i + ch] = y;
    }
  }
}
