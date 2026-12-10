// Music analysis for Zaagify: tempo, beat grid, bars, key and sections.
//
// Pure Dart (runs in a background isolate). Works on mono audio; the render
// step uses the results to place and tune the kicks.

import 'dart:math' as math;
import 'dart:typed_data';

// ---------------------------------------------------------------- FFT

/// In-place radix-2 complex FFT (n a power of two).
class Fft {
  final int n;
  final Float64List _cos;
  final Float64List _sin;
  final Int32List _rev;

  Fft(this.n)
    : _cos = Float64List(n ~/ 2),
      _sin = Float64List(n ~/ 2),
      _rev = Int32List(n) {
    for (var i = 0; i < n ~/ 2; i++) {
      _cos[i] = math.cos(-2 * math.pi * i / n);
      _sin[i] = math.sin(-2 * math.pi * i / n);
    }
    final bits = (math.log(n) / math.ln2).round();
    for (var i = 0; i < n; i++) {
      var r = 0;
      for (var b = 0; b < bits; b++) {
        if (i & (1 << b) != 0) r |= 1 << (bits - 1 - b);
      }
      _rev[i] = r;
    }
  }

  void run(Float64List re, Float64List im) {
    for (var i = 0; i < n; i++) {
      final j = _rev[i];
      if (j > i) {
        final tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        final ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }
    for (var size = 2; size <= n; size <<= 1) {
      final half = size >> 1;
      final step = n ~/ size;
      for (var start = 0; start < n; start += size) {
        for (var k = 0; k < half; k++) {
          final c = _cos[k * step];
          final s = _sin[k * step];
          final a = start + k;
          final b = a + half;
          final xr = re[b] * c - im[b] * s;
          final xi = re[b] * s + im[b] * c;
          re[b] = re[a] - xr;
          im[b] = im[a] - xi;
          re[a] += xr;
          im[a] += xi;
        }
      }
    }
  }
}

// ---------------------------------------------------------------- results

const noteNames = [
  'C',
  'C#',
  'D',
  'D#',
  'E',
  'F',
  'F#',
  'G',
  'G#',
  'A',
  'A#',
  'B',
];

class SongKey {
  final int root; // pitch class 0 = C
  final bool minor;
  final double confidence; // correlation 0..1
  const SongKey(this.root, this.minor, this.confidence);
  @override
  String toString() => '${noteNames[root]}${minor ? 'm' : ''}';
}

class Analysis {
  final double bpm;

  /// Beat times in seconds, covering the whole song: an exact grid for
  /// steady songs, the tracked beats for songs with a drifting tempo.
  final List<double> beats;

  /// Index into [beats] of the first downbeat (beat 1 of a bar).
  final int downbeat;
  final SongKey key;

  /// Loudness (dB) per bar, bars start at beats[downbeat + 4 * i] (bars
  /// before the first downbeat are ignored).
  final List<double> barDb;

  /// Loudness (dB) per bar below 150 Hz (kick drum and bass).
  final List<double> barLowDb;

  /// Chord root (pitch class) per bar, for kicks that follow the bassline.
  final List<int> barRoots;
  final double duration;

  /// false when the tempo drifts (live drums), so [beats] follow the song.
  final bool steady;

  /// How far the tempo wanders over the song (BPM, smoothed); large for
  /// live recordings, near 0 for songs made on a grid.
  final double tempoDrift;

  const Analysis({
    required this.bpm,
    required this.beats,
    required this.downbeat,
    required this.key,
    required this.barDb,
    this.barLowDb = const [],
    this.barRoots = const [],
    required this.duration,
    this.steady = true,
    this.tempoDrift = 0,
  });

  double get beatSec => 60 / bpm;
  int get bars => barDb.length;
  double barStart(int bar) => beats[downbeat + bar * 4];
  int downbeatIndex(int bar) => downbeat + bar * 4;

  /// The same analysis with every beat moved by [seconds].
  Analysis shifted(double seconds) => Analysis(
    bpm: bpm,
    beats: [for (final t in beats) t + seconds],
    downbeat: downbeat,
    key: key,
    barDb: barDb,
    barLowDb: barLowDb,
    barRoots: barRoots,
    duration: duration,
    steady: steady,
    tempoDrift: tempoDrift,
  );

  /// The same song played [speed] times faster, moved by [semitones].
  /// Speed changes keep timing exact, so the beats just scale.
  Analysis scaled(double speed, {int semitones = 0}) => Analysis(
    bpm: bpm * speed,
    beats: [for (final t in beats) t / speed],
    downbeat: downbeat,
    key: SongKey((key.root + semitones) % 12, key.minor, key.confidence),
    barDb: barDb,
    barLowDb: barLowDb,
    barRoots: [for (final r in barRoots) (r + semitones % 12 + 12) % 12],
    duration: duration / speed,
    steady: steady,
    tempoDrift: tempoDrift * speed,
  );

  /// For the editor (results cross isolates as plain values).
  Map<String, dynamic> toJson() => {
    'bpm': bpm,
    'beats': beats,
    'downbeat': downbeat,
    'keyRoot': key.root,
    'keyMinor': key.minor,
    'keyConf': key.confidence,
    'barDb': barDb,
    'barLowDb': barLowDb,
    'barRoots': barRoots,
    'duration': duration,
    'steady': steady,
    'tempoDrift': tempoDrift,
  };

  factory Analysis.fromJson(Map j) {
    List<double> d(String k) => [
      for (final v in (j[k] as List? ?? const [])) (v as num).toDouble(),
    ];
    return Analysis(
      bpm: (j['bpm'] as num).toDouble(),
      beats: d('beats'),
      downbeat: j['downbeat'] as int,
      key: SongKey(
        j['keyRoot'] as int,
        j['keyMinor'] as bool,
        (j['keyConf'] as num).toDouble(),
      ),
      barDb: d('barDb'),
      barLowDb: d('barLowDb'),
      barRoots: [
        for (final v in (j['barRoots'] as List? ?? const [])) v as int,
      ],
      duration: (j['duration'] as num).toDouble(),
      steady: j['steady'] as bool? ?? true,
      tempoDrift: (j['tempoDrift'] as num?)?.toDouble() ?? 0,
    );
  }
}

// ---------------------------------------------------------------- analysis

const _win = 1024;
const _hop = 256;

/// Krumhansl-Kessler key profiles.
const _major = [
  6.35,
  2.23,
  3.48,
  2.33,
  4.38,
  4.09,
  2.52,
  5.19,
  2.39,
  3.66,
  2.29,
  2.88,
];
const _minor = [
  6.33,
  2.68,
  3.52,
  5.38,
  2.60,
  3.53,
  2.54,
  4.75,
  3.98,
  2.69,
  3.34,
  3.17,
];

class _Features {
  final Float64List onset; // spectral flux per frame
  final Float64List low; // low-band flux per frame (kick drums)
  final Float64List rms; // frame RMS
  final double frameSec;
  final double frameOffset; // seconds from frame index time to its centre
  _Features(this.onset, this.low, this.rms, this.frameSec, this.frameOffset);
}

const _cWin = 4096;
const _cHop = 1024;

/// Chroma (12 pitch classes, then 12 more for bass notes below 260 Hz)
/// every [_cHop] samples from spectral peaks only,
/// each peak's frequency refined between bins, so bass notes are not
/// smeared into their neighbours.
List<Float64List> _chroma(Float32List x, int sr) {
  final frames = math.max(0, (x.length - _cWin) ~/ _cHop + 1);
  final fft = Fft(_cWin);
  final hann = Float64List(_cWin);
  for (var i = 0; i < _cWin; i++) {
    hann[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / _cWin);
  }
  final re = Float64List(_cWin);
  final im = Float64List(_cWin);
  final mag = Float64List(_cWin ~/ 2);
  final binHz = sr / _cWin;
  final lo = (55 / binHz).floor();
  final hi = math.min(_cWin ~/ 2 - 2, (5000 / binHz).ceil());
  final out = <Float64List>[];
  for (var f = 0; f < frames; f++) {
    final o = f * _cHop;
    for (var i = 0; i < _cWin; i++) {
      re[i] = x[o + i] * hann[i];
      im[i] = 0;
    }
    fft.run(re, im);
    var maxMag = 0.0;
    for (var b = 0; b < _cWin ~/ 2; b++) {
      mag[b] = math.sqrt(re[b] * re[b] + im[b] * im[b]);
      if (mag[b] > maxMag) maxMag = mag[b];
    }
    final ch = Float64List(24); // 0-11 all notes, 12-23 bass notes only
    final floor = maxMag * 0.01;
    for (var b = math.max(1, lo); b <= hi; b++) {
      final m = mag[b];
      if (m <= floor || m <= mag[b - 1] || m < mag[b + 1]) continue;
      final a = math.log(mag[b - 1] + 1e-12);
      final c = math.log(m + 1e-12);
      final d = math.log(mag[b + 1] + 1e-12);
      final den = a - 2 * c + d;
      final delta = den < 0 ? 0.5 * (a - d) / den : 0.0;
      final freq = (b + delta) * binHz;
      final midi = 12 * math.log(freq / 440) / math.ln2 + 69;
      final near = midi.round();
      // Skip peaks far between notes (noise, drums).
      if ((midi - near).abs() > 0.35) continue;
      ch[near % 12] += math.sqrt(m);
      if (freq < 260) ch[12 + near % 12] += math.sqrt(m);
    }
    out.add(ch);
  }
  return out;
}

_Features _features(Float32List x, int sr) {
  final frames = math.max(0, (x.length - _win) ~/ _hop + 1);
  final fft = Fft(_win);
  final hann = Float64List(_win);
  for (var i = 0; i < _win; i++) {
    hann[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / _win);
  }
  final bins = _win ~/ 2;
  final prev = Float64List(bins);
  final onset = Float64List(frames);
  final low = Float64List(frames);
  final rms = Float64List(frames);
  final re = Float64List(_win);
  final im = Float64List(_win);
  final binHz = sr / _win;
  final lowMax = (160 / binHz).ceil();
  for (var f = 0; f < frames; f++) {
    final o = f * _hop;
    var ss = 0.0;
    for (var i = 0; i < _win; i++) {
      final v = x[o + i];
      ss += v * v;
      re[i] = v * hann[i];
      im[i] = 0;
    }
    rms[f] = math.sqrt(ss / _win);
    fft.run(re, im);
    var flux = 0.0;
    var lflux = 0.0;
    for (var b = 1; b < bins; b++) {
      final mag = math.sqrt(re[b] * re[b] + im[b] * im[b]);
      final lm = math.log(1 + 100 * mag);
      final d = lm - prev[b];
      if (d > 0) {
        flux += d;
        if (b <= lowMax) lflux += d;
      }
      prev[b] = lm;
    }
    onset[f] = flux;
    low[f] = lflux;
  }
  // A frame's flux peaks while the hit is still in the newer half of its
  // window: measured 220 samples (10 ms at 22 kHz) past the centre.
  return _Features(onset, low, rms, _hop / sr, (_win / 2 + 220) / sr);
}

/// Removes the slow trend and keeps rises only, normalized.
Float64List _whiten(Float64List o, int span) {
  final n = o.length;
  final out = Float64List(n);
  var sum = 0.0;
  final half = span ~/ 2;
  // Running mean over [i - half, i + half].
  final pre = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    pre[i + 1] = pre[i] + o[i];
  }
  for (var i = 0; i < n; i++) {
    final a = math.max(0, i - half);
    final b = math.min(n, i + half + 1);
    final mean = (pre[b] - pre[a]) / (b - a);
    final v = o[i] - mean;
    out[i] = v > 0 ? v : 0;
    sum += out[i] * out[i];
  }
  final sd = math.sqrt(sum / math.max(1, n));
  if (sd > 0) {
    for (var i = 0; i < n; i++) {
      out[i] /= sd;
    }
  }
  return out;
}

double _interp(Float64List e, double pos) {
  if (pos < 0 || pos >= e.length - 1) return 0;
  final i = pos.floor();
  final f = pos - i;
  return e[i] * (1 - f) + e[i + 1] * f;
}

/// Tempo in BPM from the onset envelope (autocorrelation with a preference
/// for 90..140 BPM, which covers most pop / dance music).
double estimateTempo(
  Float64List env,
  double frameSec, {
  double minBpm = 70,
  double maxBpm = 180,
}) {
  final minLag = (60 / maxBpm / frameSec).floor();
  final maxLag = (60 / minBpm / frameSec).ceil();
  final n = env.length;
  final ac = Float64List(maxLag * 2 + 2);
  for (var lag = minLag ~/ 2; lag <= math.min(maxLag * 2, n - 1); lag++) {
    var s = 0.0;
    for (var i = lag; i < n; i++) {
      s += env[i] * env[i - lag];
    }
    ac[lag] = s / (n - lag);
  }
  var best = minLag;
  var bestScore = double.negativeInfinity;
  for (var lag = minLag; lag <= maxLag; lag++) {
    final bpm = 60 / (lag * frameSec);
    // Log-gaussian tempo prior around 120 BPM.
    final w = math.exp(
      -0.5 * math.pow(math.log(bpm / 120) / math.ln2 / 0.9, 2),
    );
    // A real beat period also lines up at twice the lag.
    final s = w * (ac[lag] + 0.5 * ac[math.min(lag * 2, ac.length - 1)]);
    if (s > bestScore) {
      bestScore = s;
      best = lag;
    }
  }
  // Parabolic refinement of the peak.
  var lag = best.toDouble();
  if (best > 1 && best < ac.length - 1) {
    final a = ac[best - 1], b = ac[best], c = ac[best + 1];
    final d = a - 2 * b + c;
    if (d < 0) lag += 0.5 * (a - c) / d;
  }
  // Half-tempo trap: a backbeat (stronger hits on 2 and 4) makes the
  // two-beat period look strongest. If the half lag is nearly as periodic,
  // the faster tempo is the real beat.
  final half = lag / 2;
  if (60 / (half * frameSec) <= maxBpm &&
      half >= minLag / 2 &&
      _interp(ac, half) >= 0.55 * _interp(ac, lag)) {
    lag = half;
  }
  return 60 / (lag * frameSec);
}

/// Best steady grid (period, phase) for the envelope near [bpm].
(double period, double phase) fitGrid(
  Float64List env,
  double frameSec,
  double bpm,
) {
  final p0 = 60 / bpm / frameSec; // frames per beat
  var bestP = p0;
  var bestPh = 0.0;
  var bestScore = double.negativeInfinity;
  // Coarse-to-fine over period (+-3 %) and phase.
  for (var pass = 0; pass < 2; pass++) {
    final span = pass == 0 ? 0.03 : 0.002;
    final steps = pass == 0 ? 120 : 80;
    final center = bestP;
    for (var s = -steps; s <= steps; s++) {
      final p = center * (1 + span * s / steps);
      final phSteps = (p * 4).ceil();
      for (var k = 0; k < phSteps; k++) {
        final ph = k / 4;
        var score = 0.0;
        for (var t = ph; t < env.length - 1; t += p) {
          score += _interp(env, t);
        }
        // Normalise by beat count so faster grids don't win by count.
        score /= env.length / p;
        if (score > bestScore) {
          bestScore = score;
          bestP = p;
          bestPh = ph;
        }
      }
    }
  }
  return (bestP, bestPh);
}

/// Dynamic-programming beat tracker (Ellis 2007): the best chain of beats
/// that sits on strong onsets while keeping intervals near [period] frames.
/// Returns beat positions in frames, refined between frames.
List<double> trackBeats(
  Float64List env,
  double period, {
  double tightness = 100,
}) {
  final n = env.length;
  if (n < period * 4) return const [];
  // Local score: onsets smoothed with a gaussian (std period / 32).
  final sd = math.max(0.5, period / 32);
  final half = (sd * 3).ceil();
  final g = [
    for (var k = -half; k <= half; k++) math.exp(-0.5 * (k / sd) * (k / sd)),
  ];
  final local = Float64List(n);
  for (var i = 0; i < n; i++) {
    var s = 0.0;
    for (var k = -half; k <= half; k++) {
      final j = i + k;
      if (j >= 0 && j < n) s += env[j] * g[k + half];
    }
    local[i] = s;
  }
  final cum = Float64List(n);
  final back = Int32List(n)..fillRange(0, n, -1);
  final lo = math.max(1, (period / 2).round());
  final hi = (period * 2).round();
  final penalty = Float64List(hi + 1);
  for (var d = lo; d <= hi; d++) {
    final l = math.log(d / period);
    penalty[d] = -tightness * l * l;
  }
  for (var i = 0; i < n; i++) {
    var best = double.negativeInfinity;
    var bi = -1;
    for (var d = lo; d <= hi && i - d >= 0; d++) {
      final s = cum[i - d] + penalty[d];
      if (s > best) {
        best = s;
        bi = i - d;
      }
    }
    cum[i] = local[i] + (bi >= 0 && best > 0 ? best : 0);
    back[i] = bi >= 0 && best > 0 ? bi : -1;
  }
  // Last beat: best total score within the final beat period.
  var last = n - 1;
  for (var i = math.max(0, n - period.ceil()); i < n; i++) {
    if (cum[i] > cum[last]) last = i;
  }
  final out = <double>[];
  for (var i = last; i >= 0; i = back[i]) {
    // Parabolic peak refinement on the local score.
    var pos = i.toDouble();
    if (i > 0 && i < n - 1) {
      final a = local[i - 1], b = local[i], c = local[i + 1];
      final den = a - 2 * b + c;
      if (den < 0) pos += (0.5 * (a - c) / den).clamp(-0.5, 0.5);
    }
    out.add(pos);
  }
  return out.reversed.toList();
}

/// Smooths beat times with a local straight-line fit over +-[w] beats, so
/// frame-size jitter is averaged out while slow tempo changes are kept.
List<double> smoothBeats(List<double> t, {int w = 4}) {
  final n = t.length;
  final out = List<double>.filled(n, 0);
  for (var i = 0; i < n; i++) {
    final a = math.max(0, i - w);
    final b = math.min(n - 1, i + w);
    var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
    final m = b - a + 1;
    for (var k = a; k <= b; k++) {
      sx += k;
      sy += t[k];
      sxx += k * k;
      sxy += k * t[k];
    }
    final den = m * sxx - sx * sx;
    final slope = den == 0 ? 0 : (m * sxy - sx * sy) / den;
    final icept = (sy - slope * sx) / m;
    out[i] = icept + slope * i;
  }
  return out;
}

/// Straight-line fit (start, beat length) through beat times, numbering
/// them by [beatSec] so skipped or doubled beats don't bend the line.
/// Beats more than 30 ms off the line are left out. null if too few fit.
(double, double)? fitLine(List<double> t, double beatSec) {
  if (t.length < 8) return null;
  final idx = [for (final v in t) ((v - t.first) / beatSec).round().toDouble()];
  var a = t.first, b = beatSec;
  var use = List<bool>.filled(t.length, true);
  for (var pass = 0; pass < 3; pass++) {
    var n = 0;
    var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
    for (var i = 0; i < t.length; i++) {
      if (!use[i]) continue;
      n++;
      sx += idx[i];
      sy += t[i];
      sxx += idx[i] * idx[i];
      sxy += idx[i] * t[i];
    }
    final den = n * sxx - sx * sx;
    if (n < 8 || den == 0) return null;
    b = (n * sxy - sx * sy) / den;
    a = (sy - b * sx) / n;
    use = [
      for (var i = 0; i < t.length; i++) (t[i] - (a + b * idx[i])).abs() < 0.03,
    ];
  }
  if (use.where((u) => u).length < t.length * 0.6) return null;
  return (a, b);
}

/// Onset strength envelope (broadband + low band), with its frame length and
/// the time offset of frame 0, in seconds.
(Float64List, double, double) onsetEnvelope(Float32List mono, int sr) {
  final feat = _features(mono, sr);
  final env = _whiten(feat.onset, (1.0 / feat.frameSec).round());
  final lowEnv = _whiten(feat.low, (1.0 / feat.frameSec).round());
  final mix = Float64List(env.length);
  for (var i = 0; i < env.length; i++) {
    mix[i] = env[i] + lowEnv[i];
  }
  return (mix, feat.frameSec, feat.frameOffset);
}

/// The shift (seconds, within +-[maxSec]) that puts [beats] on the strongest
/// onsets of [mono]: corrects the small timing shift time-stretching adds.
double alignOffset(
  List<double> beats,
  Float32List mono,
  int sr, {
  double maxSec = 0.04,
}) {
  final (env, fs, off) = onsetEnvelope(mono, sr);
  var best = 0.0;
  var bestScore = double.negativeInfinity;
  for (var ms = -maxSec * 1000; ms <= maxSec * 1000; ms += 1) {
    final d = ms / 1000;
    var s = 0.0;
    for (final t in beats) {
      s += _interp(env, (t + d - off) / fs);
    }
    if (s > bestScore) {
      bestScore = s;
      best = d;
    }
  }
  return best;
}

/// Full analysis of a mono signal at [sr] Hz.
Analysis analyze(Float32List mono, int sr, {double? bpmHint}) {
  final feat = _features(mono, sr);
  final env = _whiten(feat.onset, (1.0 / feat.frameSec).round());
  final lowEnv = _whiten(feat.low, (1.0 / feat.frameSec).round());
  // Kick-heavy music: the low band marks the beat most clearly.
  final mixEnv = Float64List(env.length);
  for (var i = 0; i < env.length; i++) {
    mixEnv[i] = env[i] + lowEnv[i];
  }
  final bpm0 = bpmHint != null
      ? estimateTempo(
          mixEnv,
          feat.frameSec,
          minBpm: bpmHint * 0.85,
          maxBpm: bpmHint * 1.15,
        )
      : estimateTempo(mixEnv, feat.frameSec);
  final (period, phase) = fitGrid(mixEnv, feat.frameSec, bpm0);
  final beatSec = period * feat.frameSec;
  final duration = mono.length / sr;

  // Grid over the whole song, starting at the first beat >= 0.
  var t0 = phase * feat.frameSec + feat.frameOffset;
  while (t0 - beatSec >= 0) {
    t0 -= beatSec;
  }
  final grid = <double>[];
  for (var t = t0; t < duration; t += beatSec) {
    grid.add(t);
  }

  // Off-beat check: busy hi-hats can pull the grid half a beat over. The
  // kick band decides which of the two is the beat.
  double lowAt(double t) =>
      _interp(lowEnv, (t - feat.frameOffset) / feat.frameSec);
  var onBeat = 0.0, offBeat = 0.0;
  for (final t in grid) {
    onBeat += lowAt(t);
    offBeat += lowAt(t + beatSec / 2);
  }
  if (offBeat > onBeat * 1.25) {
    for (var i = 0; i < grid.length; i++) {
      grid[i] += beatSec / 2;
    }
    if (grid.isNotEmpty && grid.last >= duration) grid.removeLast();
    if (grid.isNotEmpty && grid.first - beatSec >= 0) {
      grid.insert(0, grid.first - beatSec);
    }
  }

  // Songs played without a click (live drums) drift away from any fixed
  // grid. Track the beats and look at the tempo curve: a real drift is a
  // smooth trend that is large next to its window-to-window jitter. Songs
  // made on a grid keep the exact grid.
  var beats = grid;
  var steady = true;
  var tempoDrift = 0.0;
  final tracked = smoothBeats([
    for (final f in trackBeats(mixEnv, period, tightness: 1600))
      f * feat.frameSec + feat.frameOffset,
  ]);
  final tempos = <double>[];
  for (var i = 0; i + 16 < tracked.length; i += 8) {
    tempos.add(60 * 16 / (tracked[i + 16] - tracked[i]));
  }
  if (tempos.length >= 6) {
    final smooth = <double>[];
    for (var i = 0; i < tempos.length; i++) {
      final a = math.max(0, i - 2), b = math.min(tempos.length - 1, i + 2);
      var s = 0.0;
      for (var k = a; k <= b; k++) {
        s += tempos[k];
      }
      smooth.add(s / (b - a + 1));
    }
    var noise = 0.0;
    for (var i = 0; i < tempos.length; i++) {
      noise += (tempos[i] - smooth[i]) * (tempos[i] - smooth[i]);
    }
    noise = math.sqrt(noise / tempos.length);
    tempoDrift = smooth.reduce(math.max) - smooth.reduce(math.min);
    final bpmNow = 60 / beatSec;
    if (tempoDrift > math.max(2.5 * noise, 0.012 * bpmNow)) {
      steady = false;
      // Extend to the whole song with the edge intervals.
      final first = tracked[1] - tracked[0];
      final lastGap = tracked[tracked.length - 1] - tracked[tracked.length - 2];
      beats = [
        for (
          var t = tracked.first - first * ((tracked.first / first).floor());
          t < tracked.first - first * 0.5;
          t += first
        )
          t,
        ...tracked,
      ];
      while (beats.last + lastGap < duration) {
        beats.add(beats.last + lastGap);
      }
    }
  }

  // Downbeat: chords change and low drums hit on beat 1.
  final chroma = _chroma(mono, sr);
  final cSec = _cHop / sr;
  final cOff = _cWin / 2 / sr;
  final beatChroma = <Float64List>[];
  final beatLow = <double>[];
  for (var i = 0; i < beats.length; i++) {
    final a = ((beats[i] - feat.frameOffset) / feat.frameSec).round();
    // Chroma frames centred inside this beat.
    final ca = ((beats[i] - cOff) / cSec).ceil();
    final cb = math.min(
      chroma.length,
      ((beats[i] + beatSec - cOff) / cSec).ceil(),
    );
    final c = Float64List(12);
    for (var f = math.max(0, ca); f < cb; f++) {
      for (var k = 0; k < 12; k++) {
        c[k] += chroma[f][k];
      }
    }
    beatChroma.add(c);
    var l = 0.0;
    for (
      var f = math.max(0, a - 2);
      f <= math.min(lowEnv.length - 1, a + 2);
      f++
    ) {
      l = math.max(l, lowEnv[f]);
    }
    beatLow.add(l);
  }
  double cosSim(Float64List a, Float64List b) {
    var ab = 0.0, aa = 0.0, bb = 0.0;
    for (var k = 0; k < 12; k++) {
      ab += a[k] * b[k];
      aa += a[k] * a[k];
      bb += b[k] * b[k];
    }
    return (aa == 0 || bb == 0) ? 1 : ab / math.sqrt(aa * bb);
  }

  final lowMean = beatLow.isEmpty
      ? 1.0
      : beatLow.reduce((a, b) => a + b) / beatLow.length;
  var downbeat = 0;
  var bestDb = double.negativeInfinity;
  for (var p = 0; p < 4; p++) {
    var s = 0.0;
    var n = 0;
    for (var i = p; i < beats.length; i += 4) {
      if (i == 0) continue;
      s += (1 - cosSim(beatChroma[i], beatChroma[i - 1])) * 4;
      s += 0.5 * beatLow[i] / (lowMean == 0 ? 1 : lowMean);
      n++;
    }
    final score = n == 0 ? 0 : s / n;
    if (score > bestDb) {
      bestDb = score.toDouble();
      downbeat = p;
    }
  }

  // Key from the whole-song chroma.
  final total = Float64List(12);
  for (final c in chroma) {
    for (var k = 0; k < 12; k++) {
      total[k] += c[k];
    }
  }
  final key = detectKey(total);

  // Loudness per bar, overall and in the kick/bass band (< 150 Hz, two
  // one-pole low-passes): breakdowns lose their kick and bass.
  final low = Float32List(mono.length);
  final lpK = 1 - math.exp(-2 * math.pi * 150 / sr);
  var l1 = 0.0, l2 = 0.0;
  for (var j = 0; j < mono.length; j++) {
    l1 += lpK * (mono[j] - l1);
    l2 += lpK * (l1 - l2);
    low[j] = l2;
  }
  final barDb = <double>[];
  final barLowDb = <double>[];
  for (var i = downbeat; i + 4 < beats.length; i += 4) {
    final a = (beats[i] * sr).round();
    final b = math.min(mono.length, (beats[i + 4] * sr).round());
    var ss = 0.0, sl = 0.0;
    for (var j = a; j < b; j++) {
      ss += mono[j] * mono[j];
      sl += low[j] * low[j];
    }
    final n = math.max(1, b - a);
    barDb.add(10 * math.log(ss / n + 1e-18) / math.ln10);
    barLowDb.add(10 * math.log(sl / n + 1e-18) / math.ln10);
  }

  // Chord root per bar, so the kick can follow the bassline.
  final barRoots = <int>[];
  for (var i = downbeat; i + 4 < beats.length; i += 4) {
    final ca = math.max(0, ((beats[i] - cOff) / cSec).ceil());
    final cb = math.min(chroma.length, ((beats[i + 4] - cOff) / cSec).ceil());
    final c = Float64List(24);
    for (var fr = ca; fr < cb; fr++) {
      for (var k = 0; k < 24; k++) {
        c[k] += chroma[fr][k];
      }
    }
    barRoots.add(chordRoot(c, key));
  }

  return Analysis(
    bpm: steady
        ? 60 / beatSec
        : 60 * (beats.length - 1) / (beats.last - beats.first),
    beats: beats,
    downbeat: downbeat,
    key: key,
    barDb: barDb,
    barLowDb: barLowDb,
    barRoots: barRoots,
    duration: duration,
    steady: steady,
    tempoDrift: tempoDrift,
  );
}

SongKey detectKey(Float64List chroma) {
  double corr(List<double> prof, int root) {
    var mx = 0.0, my = 0.0;
    for (var k = 0; k < 12; k++) {
      mx += chroma[k];
      my += prof[k];
    }
    mx /= 12;
    my /= 12;
    var sxy = 0.0, sxx = 0.0, syy = 0.0;
    for (var k = 0; k < 12; k++) {
      final x = chroma[(k + root) % 12] - mx;
      final y = prof[k] - my;
      sxy += x * y;
      sxx += x * x;
      syy += y * y;
    }
    return (sxx == 0 || syy == 0) ? 0 : sxy / math.sqrt(sxx * syy);
  }

  var best = const SongKey(0, false, -1);
  for (var r = 0; r < 12; r++) {
    final maj = corr(_major, r);
    final min = corr(_minor, r);
    if (maj > best.confidence) best = SongKey(r, false, maj);
    if (min > best.confidence) best = SongKey(r, true, min);
  }
  return best;
}

const _majorScale = [0, 2, 4, 5, 7, 9, 11];
const _minorScale = [0, 2, 3, 5, 7, 8, 10];

/// The chord root (pitch class) of one bar from its chroma (0-11 all notes,
/// 12-23 bass notes). Scores each root by the bass note plus how well a
/// major or minor triad on it fits, with a small bonus for chords in [key].
/// Ambiguous bars return the song's root, so a wrong guess can't put the
/// kick out of tune.
int chordRoot(Float64List c, SongKey key) {
  var fullSum = 0.0, bassSum = 0.0;
  for (var k = 0; k < 12; k++) {
    fullSum += c[k];
    bassSum += c[12 + k];
  }
  if (fullSum <= 0) return key.root;
  final scale = key.minor ? _minorScale : _majorScale;
  double score(int r) {
    final full = c.sublist(0, 12);
    final third = math.max(full[(r + 3) % 12], full[(r + 4) % 12]);
    final triad = (full[r] + full[(r + 7) % 12] + 0.7 * third) / fullSum;
    final bass = bassSum > 0 ? c[12 + r] / bassSum : 0.0;
    final inKey = scale.contains((r - key.root + 12) % 12) ? 0.08 : 0.0;
    return triad + 1.2 * bass + inKey;
  }

  var best = key.root;
  var bestScore = score(key.root);
  final home = bestScore;
  for (var r = 0; r < 12; r++) {
    final s = score(r);
    if (s > bestScore) {
      bestScore = s;
      best = r;
    }
  }
  // Leave the tonic only when another root clearly wins.
  return bestScore > home * 1.15 ? best : key.root;
}
