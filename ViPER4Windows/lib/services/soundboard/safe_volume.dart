// "Always play at safe volume": a loudness meter (ITU-R BS.1770-4), the
// gain that brings a sound to voice level, and a peak limiter. Pure
// functions on 48 kHz interleaved stereo float, no I/O.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/soundboard/soundboard_models.dart';

const _rate = 48000;

/// Loudness floor: what silence measures.
const kSilenceLufs = -120.0;

/// Integrated target, about the level of a voice (and of text to speech)
/// in the mic.
const kTarget = -16.0;

/// No 3 s window louder than this.
const kMaxShort = -10.0;

/// No 400 ms burst louder than this.
const kMaxMoment = -8.0;

const kMaxBoost = 6.0;
const kMinGain = -40.0;

/// Below this a sound is noise or near silence: never boosted.
const kQuietFloor = -50.0;

/// Peak ceiling of the safe stage, dBFS (about -1 dBTP).
const kSafeCeilingDb = -1.5;

/// A "Loud" badge: louder than this integrated...
const kLoudLufs = -10.0;

/// ...or a burst louder than this.
const kLoudMomentary = -5.0;

/// Whether [a] is loud enough for the "Loud" badge.
bool isLoud(SoundAnalysis a) =>
    a.lufs > kLoudLufs || a.maxMomentary > kLoudMomentary;

double _lufsOf(double meanSquare) => meanSquare <= 0
    ? kSilenceLufs
    : math.max(kSilenceLufs, -0.691 + 10 * math.log(meanSquare) / math.ln10);

/// Measures [stereo48k] (interleaved). K-weighted, both channels weight 1.
/// [SoundAnalysis.key] is left empty.
SoundAnalysis measureLoudness(Float32List stereo48k) {
  final frames = stereo48k.length ~/ 2;
  // Per frame: K-weighted left² + right²; summed so any window's mean is a
  // subtraction.
  final cum = Float64List(frames + 1);
  var peak = 0.0;
  for (var ch = 0; ch < 2; ch++) {
    // Stage 1: the head's shelf; stage 2: the RLB high-pass.
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0; // shelf state
    var u1 = 0.0, u2 = 0.0, w1 = 0.0, w2 = 0.0; // high-pass state
    for (var i = 0; i < frames; i++) {
      final x = stereo48k[2 * i + ch].toDouble();
      final ax = x.abs();
      if (ax > peak) peak = ax;
      final y =
          1.53512486 * x -
          2.69169619 * x1 +
          1.19839281 * x2 +
          1.69065929 * y1 -
          0.73248077 * y2;
      x2 = x1;
      x1 = x;
      y2 = y1;
      y1 = y;
      final w = y - 2 * u1 + u2 + 1.99004745 * w1 - 0.99007225 * w2;
      u2 = u1;
      u1 = y;
      w2 = w1;
      w1 = w;
      cum[i + 1] += w * w;
    }
  }
  for (var i = 1; i <= frames; i++) {
    cum[i] += cum[i - 1];
  }
  double mean(int from, int to) => (cum[to] - cum[from]) / (to - from);

  final peakDb = peak <= 0
      ? kSilenceLufs
      : math.max(kSilenceLufs, 20 * math.log(peak) / math.ln10);
  final duration = frames / _rate;
  const block = _rate * 4 ~/ 10; // 400 ms
  const hop = _rate ~/ 10; // 100 ms (75 % overlap)
  if (frames == 0) {
    return const SoundAnalysis(
      lufs: kSilenceLufs,
      maxMomentary: kSilenceLufs,
      maxShortTerm: kSilenceLufs,
      peakDb: kSilenceLufs,
      duration: 0,
    );
  }
  if (frames < block) {
    // Shorter than one block: one ungated block over the whole clip.
    final l = _lufsOf(mean(0, frames));
    return SoundAnalysis(
      lufs: l,
      maxMomentary: l,
      maxShortTerm: l,
      peakDb: peakDb,
      duration: duration,
    );
  }
  final ms = <double>[];
  var maxMomentary = kSilenceLufs;
  for (var s = 0; s + block <= frames; s += hop) {
    final m = mean(s, s + block);
    ms.add(m);
    maxMomentary = math.max(maxMomentary, _lufsOf(m));
  }
  // Gating: absolute at -70 LUFS, then relative at -10 LU.
  double gatedMean(double threshold) {
    var sum = 0.0;
    var n = 0;
    for (final m in ms) {
      if (m > 0 && _lufsOf(m) > threshold) {
        sum += m;
        n++;
      }
    }
    return n == 0 ? 0 : sum / n;
  }

  final abs = gatedMean(-70);
  final lufs = abs <= 0 ? kSilenceLufs : _lufsOf(gatedMean(_lufsOf(abs) - 10));
  const short = _rate * 3; // 3 s
  var maxShortTerm = lufs;
  if (frames >= short) {
    maxShortTerm = kSilenceLufs;
    for (var s = 0; s + short <= frames; s += hop) {
      maxShortTerm = math.max(maxShortTerm, _lufsOf(mean(s, s + short)));
    }
  }
  return SoundAnalysis(
    lufs: lufs,
    maxMomentary: maxMomentary,
    maxShortTerm: maxShortTerm,
    peakDb: peakDb,
    duration: duration,
  );
}

/// Gain (dB) that brings a sound measured as [a] to voice level: down to
/// [kTarget], with no 3 s window above [kMaxShort] and no burst above
/// [kMaxMoment]; quiet sounds are raised at most [kMaxBoost] (never when
/// below [kQuietFloor]).
double safeGainDb(SoundAnalysis a) {
  var g = math.min(
    kTarget - a.lufs,
    math.min(kMaxShort - a.maxShortTerm, kMaxMoment - a.maxMomentary),
  );
  g = math.min(g, a.lufs < kQuietFloor ? 0.0 : kMaxBoost);
  return g.clamp(kMinGain, kMaxBoost);
}

/// Look-ahead peak limiter: no sample of [stereo] goes above [ceilingDb];
/// everything below it passes unchanged. 5 ms look-ahead (the gain ramps
/// down before a peak), 80 ms release. Same length as the input, no delay.
Float32List limitPeaks(Float32List stereo, {double ceilingDb = -1.5}) {
  final frames = stereo.length ~/ 2;
  final ceiling = math.pow(10, ceilingDb / 20).toDouble();
  // The gain each frame needs on its own.
  final need = Float64List(frames);
  var any = false;
  for (var i = 0; i < frames; i++) {
    final p = math.max(stereo[2 * i].abs(), stereo[2 * i + 1].abs());
    if (p > ceiling) {
      need[i] = ceiling / p;
      any = true;
    } else {
      need[i] = 1;
    }
  }
  if (!any) return Float32List.fromList(stereo);

  const look = _rate * 5 ~/ 1000; // 240 frames
  // Lowest need over [i, i + look]: a sliding minimum (monotonic queue).
  final target = Float64List(frames);
  final q = Int32List(frames + look + 1);
  var head = 0, tail = 0;
  var next = 0; // next frame to enter the window
  for (var i = 0; i < frames; i++) {
    final end = math.min(frames - 1, i + look);
    for (; next <= end; next++) {
      while (tail > head && need[q[tail - 1]] >= need[next]) {
        tail--;
      }
      q[tail++] = next;
    }
    while (q[head] < i) {
      head++;
    }
    target[i] = need[q[head]];
  }
  // Instant attack, exponential release. Never above target.
  final release = 1 - math.exp(-1 / (0.08 * _rate));
  final g = Float64List(frames);
  var env = 1.0;
  for (var i = 0; i < frames; i++) {
    final t = target[i];
    env = t < env ? t : env + (t - env) * release;
    g[i] = env;
  }
  // Average over the last look + 1 frames: a ramp instead of a step. Every
  // frame in that window looked ahead past i, so the mean stays below what
  // frame i needs.
  final out = Float32List(stereo.length);
  var sum = 0.0;
  for (var i = 0; i < frames; i++) {
    sum += g[i];
    if (i > look) sum -= g[i - look - 1];
    final n = math.min(i + 1, look + 1);
    final gain = math.min(math.min(sum / n, need[i]), 1.0);
    out[2 * i] = stereo[2 * i] * gain;
    out[2 * i + 1] = stereo[2 * i + 1] * gain;
  }
  return out;
}

/// The safe stage: [stereo] at the [safeGainDb] for its loudness [a], then
/// limited to [kSafeCeilingDb].
Float32List applySafeVolume(Float32List stereo, SoundAnalysis a) {
  final gain = math.pow(10, safeGainDb(a) / 20).toDouble();
  final scaled = Float32List(stereo.length);
  for (var i = 0; i < stereo.length; i++) {
    scaled[i] = stereo[i] * gain;
  }
  return limitPeaks(scaled, ceilingDb: kSafeCeilingDb);
}
