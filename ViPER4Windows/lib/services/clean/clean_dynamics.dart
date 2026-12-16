// Cleanify's time-domain stages: finding the kicks (and whether the song
// is hard dance), restoring smeared transients, kick punch, and the final
// loudness and true-peak limiting.
//
// Measured on AI songs against a human-mixed control: their kicks rise
// 31-35 ms from 10% to 90% (the control: 23 ms) and stand only 6 dB over
// their surroundings (the control: 9). The shaper below adds the attack an
// envelope follower pair says a hit has (fast minus slow, in dB), on the
// lows (the kick's body) and the highs (its click, snares, hats), the
// highs held back under the vocal guard so consonants never turn spiky.
// Every boost is added as a scaled copy of its band: where nothing is
// boosted the output is the input, sample for sample.
//
// Before the master (Studio): where the song needs more gain than its
// limiter can give lightly, the drum bus (drums and bass) is held under
// the line on the hits that make the peaks ([holdDrumPeaks]): the kick
// gives up a few dB of its first milliseconds, the vocal and synths are
// not ducked on every beat by a limiter on the whole mix.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_dsp.dart';
import 'clean_vocal.dart';

/// The kicks of a song and what they are like.
class KickStats {
  /// Onsets and 10-90% rises (sample frames).
  final List<int> onsets, rises;

  /// Tempo from the kicks (0 when they keep none) and the share of
  /// kick-to-kick gaps that fit it (0..1).
  final double bpm, regularity;

  /// Median 10-90% rise of the kick band (ms) and the hits' crest (dB).
  final double attackMs, crestDb;

  const KickStats(
    this.onsets,
    this.rises,
    this.bpm,
    this.regularity,
    this.attackMs,
    this.crestDb,
  );

  /// Four-on-the-floor kicks at a hard-dance tempo (hardstyle, hardcore,
  /// hard trance, uptempo).
  bool get hardDance => bpm >= 135 && bpm <= 210 && regularity >= 0.55;

  /// The kicks stand out too little (a low crest), 0 (fine) to 1.
  double get crestWeakness => ((8.5 - crestDb) / 2.5).clamp(0.0, 1.0);

  /// The kicks rise too slowly, 0 (fine) to 1.
  double get attackWeakness => ((attackMs - 24) / 10).clamp(0.0, 1.0);

  /// The kicks are soft: a slow rise or a low crest, 0 (fine) to 1.
  double get weakness => math.max(
    ((attackMs - 24) / 10).clamp(0.0, 1.0),
    ((8.5 - crestDb) / 2.5).clamp(0.0, 1.0),
  );
}

/// The kicks of [mono] at [sr]: onsets of the 30-150 Hz band.
KickStats findKicks(Float32List mono, int sr) {
  final lo = filterMono(mono, [
    Biquad.highpass(30, sr),
    Biquad.highpass(30, sr),
    Biquad.lowpass(150, sr),
    Biquad.lowpass(150, sr),
  ]);
  final blk = (sr / 1000).round(); // 1 ms
  final nb = mono.length ~/ blk;
  if (nb < 400) return const KickStats([], [], 0, 0, 0, 0);
  final env = Float64List(nb);
  for (var b = 0; b < nb; b++) {
    var s = 0.0;
    for (var i = b * blk; i < (b + 1) * blk; i++) {
      s += lo[i] * lo[i];
    }
    env[b] = s / blk;
  }
  final sm = Float64List(nb);
  for (var b = 0; b < nb; b++) {
    var s = 0.0;
    for (var j = math.max(0, b - 4); j <= b; j++) {
      s += env[j];
    }
    sm[b] = s / 5;
  }
  final sorted = Float64List.fromList(sm)..sort();
  final thr = sorted[(nb * 0.85).floor()];
  final onsets = <int>[], rises = <int>[];
  final attacks = <double>[], crests = <double>[];
  var last = -100000;
  for (var b = 25; b < nb - 80; b++) {
    if (b - last < 200) continue;
    if (sm[b] <= thr || sm[b] <= 6 * sm[b - 20] + 1e-15) continue;
    var pk = b;
    for (var j = b; j < b + 50; j++) {
      if (sm[j] > sm[pk]) pk = j;
    }
    // The onset: where the rise passes 10% of the peak.
    var t10 = b - 20, t90 = pk;
    for (var j = b - 20; j <= pk; j++) {
      if (sm[j] >= 0.1 * sm[pk]) {
        t10 = j;
        break;
      }
    }
    for (var j = t10; j <= pk; j++) {
      if (sm[j] >= 0.9 * sm[pk]) {
        t90 = j;
        break;
      }
    }
    attacks.add((t90 - t10).toDouble());
    var peak = 0.0, e = 0.0;
    final s0 = math.max(0, (t10 - 10) * blk);
    final s1 = math.min(mono.length, (t10 + 70) * blk);
    for (var i = s0; i < s1; i++) {
      final v = mono[i].abs();
      if (v > peak) peak = v;
      e += mono[i] * mono[i];
    }
    if (e > 0) crests.add(ampDb(peak / math.sqrt(e / (s1 - s0))));
    onsets.add(t10 * blk);
    rises.add((t90 - t10) * blk);
    last = b;
  }
  // Tempo: the median gap between neighbouring kicks (0.25-0.6 s), and
  // how many gaps are one or two of it. A slower kick (a hip-hop or
  // ballad kick on every beat: too few gaps there) is read off its gaps
  // of up to 1 s (60 BPM).
  List<double> gapsUpTo(double most) => [
    for (var i = 1; i < onsets.length; i++)
      if ((onsets[i] - onsets[i - 1]) / sr >= 0.25 &&
          (onsets[i] - onsets[i - 1]) / sr <= most)
        (onsets[i] - onsets[i - 1]) / sr,
  ];
  var gaps = gapsUpTo(0.6);
  if (gaps.length < 8 || gaps.length < (onsets.length - 1) ~/ 4) {
    final slow = gapsUpTo(1.0);
    if (slow.length >= 2 * gaps.length) gaps = slow;
  }
  var bpm = 0.0, reg = 0.0;
  if (gaps.length >= 8) {
    final g = percentile(gaps, 0.5);
    bpm = 60 / g;
    var fit = 0;
    for (var i = 1; i < onsets.length; i++) {
      final d = (onsets[i] - onsets[i - 1]) / sr / g;
      if ((d - d.roundToDouble()).abs() < 0.06 && d.round() <= 2) fit++;
    }
    reg = fit / (onsets.length - 1);
  }
  return KickStats(
    onsets,
    rises,
    bpm,
    reg,
    attacks.isEmpty ? 0 : percentile(attacks, 0.5),
    crests.isEmpty ? 0 : percentile(crests, 0.5),
  );
}

/// One-pole coefficient for a time constant of [ms] at [sr].
double _coef(double ms, int sr) => math.exp(-1 / (ms * sr / 1000));

/// The attack gain (dB) of a band: fast minus slow envelope, times [k],
/// at most [maxDb].
Float32List attackDb(Float32List band, int sr, double k, double maxDb) {
  final n = band.length;
  final g = Float32List(n);
  if (k <= 0 || maxDb <= 0) return g;
  final fa = _coef(0.3, sr), fr = _coef(20, sr);
  final sa = _coef(18, sr), sr2 = _coef(20, sr);
  var fast = 0.0, slow = 0.0;
  final smooth = _coef(1.5, sr);
  var gs = 0.0;
  for (var i = 0; i < n; i++) {
    final v = band[i].abs();
    fast = v > fast ? v + (fast - v) * fa : v + (fast - v) * fr;
    slow = v > slow ? v + (slow - v) * sa : v + (slow - v) * sr2;
    var d = fast > 1e-7 && slow > 1e-7 ? ampDb(fast / slow) : 0.0;
    d = (d * k).clamp(0.0, maxDb);
    gs = d + (gs - d) * smooth;
    g[i] = gs;
  }
  return g;
}

/// How much [sharpen] does.
class SharpenPlan {
  /// The kicks' attack lift (0..1.5): the band under 150 Hz raised at each
  /// onset, the lift gone by the kick's own peak, so its rise steepens.
  final double low;

  /// Attack emphasis on the highs (clicks, snares, hats), 0..1.5.
  final double high;

  /// Kick punch (0..1.5): the first few ms of each kick (body and click)
  /// lifted, for hard dance whose kicks don't stand out.
  final double kickPunch;

  /// The kicks' onsets and 10-90% rises (sample frames).
  final List<int> kicks, rises;

  const SharpenPlan({
    this.low = 0,
    this.high = 0,
    this.kickPunch = 0,
    this.kicks = const [],
    this.rises = const [],
  });

  bool get isEmpty =>
      high <= 0 && (low <= 0 && kickPunch <= 0 || kicks.isEmpty);
}

/// [x] (interleaved stereo at [sr]) with its transients restored per
/// [p]; the high band's boosts back off under [vocal]. A new array.
Float32List sharpen(Float32List x, int sr, SharpenPlan p, VocalTrack vocal) {
  if (p.isEmpty) return Float32List.fromList(x);
  final n = x.length ~/ 2;
  final low = filterStereo(x, [
    Biquad.lowpass(150, sr),
    Biquad.lowpass(150, sr),
  ]);
  final high = filterStereo(x, [
    Biquad.highpass(2500, sr),
    Biquad.highpass(2500, sr),
  ]);
  final hm = Float32List(n);
  for (var i = 0; i < n; i++) {
    hm[i] = 0.5 * (high[2 * i] + high[2 * i + 1]);
  }
  final gl = Float32List(n);
  final gh = attackDb(hm, sr, 0.5 * p.high, 3 * p.high);
  final ms = sr / 1000;
  final lift = 3 * p.low, front = 2 * p.kickPunch, click = 3 * p.kickPunch;
  for (var q = 0; q < p.kicks.length; q++) {
    final o = p.kicks[q];
    final rise = (q < p.rises.length ? p.rises[q] / ms : 20.0).clamp(8.0, 40.0);
    final span = ((math.max(rise, 10) + 42) * ms).round();
    for (var j = 0; j < span; j++) {
      final i = (o - 2 * ms).round() + j;
      if (i < 0 || i >= n) continue;
      final t = j / ms - 2; // ms from the onset
      final inRamp = t < 0 ? (t + 2) / 2 : 1.0;
      var g = 0.0;
      if (lift > 0 && t < rise) g += lift * inRamp * (t < 0 ? 1 : 1 - t / rise);
      if (front > 0 && t < 8) g += front * inRamp * (t < 0 ? 1 : 1 - t / 8);
      if (g > gl[i]) gl[i] = g;
      // After its peak, the kick's next 40 ms are eased by half the lift
      // (most in the middle): the energy the lift added before the peak
      // is taken back after it, so the kick gets shorter and stands out
      // more (its crest is kept) instead of only fatter.
      if (lift > 0 && t >= rise && t < rise + 40) {
        final tight = -0.5 * lift * (1 - ((t - rise - 20) / 20).abs());
        if (tight < gl[i] && gl[i] <= 0) gl[i] = tight;
      }
      if (click > 0 && t < 10) {
        // A kick's click is no consonant: it is ducked only where the
        // voice is strong (over half).
        final c = click * inRamp * (t < 0 ? 1 : 1 - t / 10);
        gh[i] += c / (1 - 0.85 * math.min(0.5, vocal.at(i)));
      }
    }
  }
  final out = Float32List(x.length);
  for (var i = 0; i < n; i++) {
    final v = vocal.at(i);
    final a = fromDb(gl[i]) - 1;
    final h = fromDb(gh[i] * (1 - 0.85 * v)) - 1;
    for (var c = 0; c < 2; c++) {
      final j = 2 * i + c;
      out[j] = x[j] + a * low[j] + h * high[j];
    }
  }
  return out;
}

/// What the master stage did.
class MasterResult {
  final double lufsIn, gainDb, limitDb;

  /// The limiter's mean gain reduction over the song (dB, <= 0).
  final double meanLimitDb;
  const MasterResult(
    this.lufsIn,
    this.gainDb,
    this.limitDb, [
    this.meanLimitDb = 0,
  ]);
}

/// The final level, in place: up to [targetLufs] (a song already louder
/// keeps its level), then true-peak limited under [ceilingDb]. The limiter
/// may take at most [maxLimitDb] off the loud end's peaks (the 99th
/// percentile of 10 ms peaks; for a song brought up, times
/// [raiseLimitScale]); a song that would need more is turned down instead,
/// so it is never squashed.
MasterResult master(
  Float32List x,
  int sr, {
  required double targetLufs,
  double ceilingDb = -1.3,
  double maxLimitDb = 2.5,
  double raiseLimitScale = 1,
  double lookMs = 2,
  double releaseMs = 120,
}) {
  final lufs = integratedLufs(x, sr);
  var gainDb = lufs < targetLufs ? targetLufs - lufs : 0.0;
  // A song being brought up may keep part of the room ([raiseLimitScale]:
  // its kicks keep their crest); one already loud (a finished master) gets
  // at most 1 dB: it is turned down rather than limited further.
  if (gainDb > 0) {
    maxLimitDb *= raiseLimitScale;
  } else {
    maxLimitDb = math.min(maxLimitDb, 1.0);
  }
  final tp = truePeaks(x);
  final blk = (0.01 * sr).round();
  final peaks = <double>[];
  for (var o = 0; o + blk <= tp.length; o += blk) {
    var m = 0.0;
    for (var i = o; i < o + blk; i++) {
      if (tp[i] > m) m = tp[i];
    }
    if (m > 0) peaks.add(m);
  }
  if (peaks.isNotEmpty) {
    final p99 = ampDb(percentile(peaks, 0.99));
    final over = p99 + gainDb - ceilingDb;
    if (over > maxLimitDb) gainDb -= over - maxLimitDb;
  }
  final mean = <double>[];
  final red = limitTruePeak(
    x,
    sr,
    gain: fromDb(gainDb),
    ceilingDb: ceilingDb,
    peaks: tp,
    lookMs: lookMs,
    releaseMs: releaseMs,
    meanDb: mean,
  );
  return MasterResult(lufs, gainDb, red, mean.first);
}

/// What [drumPeaks] did.
class DrumPeakResult {
  /// The most taken off the drums (dB, >= 0) and the share of the song's
  /// time they were taken down at all.
  final double mostDb, share;
  const DrumPeakResult(this.mostDb, this.share);
  static const none = DrumPeakResult(0, 0);
}

/// The drum bus held under [threshold] (linear, in [mix]'s scale) where
/// it carries the mix's peak, in place: [mix] (interleaved stereo at
/// [sr]) holds [drums] (the drums and bass: the kick), and only that part
/// goes down where the mix peaks past [threshold], with the same sign
/// (the kick is the peak), at most [maxDb], over [lookMs] ahead and back
/// over [releaseMs]. The vocal and synths keep their level at every kick
/// (a limiter on the whole mix would duck them, a pump on every beat).
DrumPeakResult drumPeaks(
  Float32List mix,
  Float32List drums,
  int sr,
  double threshold, {
  double maxDb = 3,
  double lookMs = 1.5,
  double releaseMs = 40,
}) {
  final n = mix.length ~/ 2;
  if (n == 0 || threshold <= 0) return DrumPeakResult.none;
  final floor = fromDb(-maxDb);
  final need = Float64List(n);
  var any = false;
  for (var i = 0; i < n; i++) {
    var g = 1.0;
    for (var c = 0; c < 2; c++) {
      final m = mix[2 * i + c], d = drums[2 * i + c];
      final over = m.abs() - threshold;
      if (over <= 0 || d == 0 || (m > 0) != (d > 0)) continue;
      g = math.min(g, 1 - over / d.abs());
    }
    need[i] = g.clamp(floor, 1.0);
    if (need[i] < 1) any = true;
  }
  if (!any) return DrumPeakResult.none;
  final look = math.max(1, (lookMs * sr / 1000).round());
  // Sliding minimum over [i, i + look], then a moving average over the
  // look (the gain is down by the peak, smoothly).
  final mn = Float64List(n);
  final dq = Int32List(n + 1);
  var h = 0, t = 0;
  for (var j = n - 1; j >= 0; j--) {
    while (t > h && need[dq[t - 1]] >= need[j]) {
      t--;
    }
    dq[t++] = j;
    while (dq[h] > j + look) {
      h++;
    }
    mn[j] = need[dq[h]];
  }
  final rel = math.exp(-1 / (releaseMs * sr / 1000));
  var acc = 0.0, cur = 1.0, most = 1.0;
  var down = 0;
  for (var i = 0; i < n; i++) {
    acc += mn[i];
    if (i >= look) acc -= mn[i - look];
    final target = acc / math.min(i + 1, look);
    cur = target < cur ? target : target + (cur - target) * rel;
    if (cur < most) most = cur;
    if (cur < 0.989) down++; // 0.1 dB
    final k = 1 - cur;
    if (k == 0) continue;
    for (var c = 0; c < 2; c++) {
      mix[2 * i + c] -= k * drums[2 * i + c];
    }
  }
  return DrumPeakResult(-ampDb(most), down / n);
}

/// Before [master] (same [targetLufs] and [ceilingDb]; [limitRoomDb]: the
/// room its limiter has): where the song's peaks would leave the limiter
/// more than half its room at the gain the song needs, the drum bus
/// ([drums], a part of [mix]) is held under that line ([drumPeaks], at
/// most [maxDb]), so the song reaches its level with the limiter working
/// lightly. A song already loud enough, or peaking elsewhere, is left.
DrumPeakResult holdDrumPeaks(
  Float32List mix,
  Float32List drums,
  int sr, {
  required double targetLufs,
  required double ceilingDb,
  required double limitRoomDb,
  required double maxDb,
}) {
  if (maxDb < 0.3) return DrumPeakResult.none;
  final want = targetLufs - integratedLufs(mix, sr);
  if (want <= 0) return DrumPeakResult.none;
  final tp = truePeaks(mix);
  final blk = (0.01 * sr).round();
  final peaks = <double>[];
  for (var o = 0; o + blk <= tp.length; o += blk) {
    var m = 0.0;
    for (var i = o; i < o + blk; i++) {
      if (tp[i] > m) m = tp[i];
    }
    if (m > 0) peaks.add(m);
  }
  if (peaks.isEmpty) return DrumPeakResult.none;
  final line = ceilingDb + 0.5 * limitRoomDb - want;
  if (ampDb(percentile(peaks, 0.99)) <= line) return DrumPeakResult.none;
  return drumPeaks(mix, drums, sr, fromDb(line), maxDb: maxDb);
}
