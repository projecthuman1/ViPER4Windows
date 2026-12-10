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

  /// Share of 8-second windows where the beats sit on the song's hits
  /// rather than beside them (see [beatLock]); 1 = locked everywhere.
  /// 0 when not measured (results from older versions).
  final double beatLock;

  /// Onset strength on the beats over half a beat later (see
  /// [lockOnHalf]); 0 when not measured.
  final double lockOnHalf;

  /// The song's bass note frequency in Hz: median and upper quartile of
  /// the strongest 30-130 Hz peak in the bars with bass (0: no bass found,
  /// or not measured).
  final double bassHz;
  final double bassHzQ75;

  /// How clearly the bass plays one note: the median of [barBassClarity]
  /// over the bars with bass. About 0.35 and up is a clear bassline that a
  /// kick can match; low values mean a muddy or busy low end.
  final double bassClarity;

  /// Per bar: the strongest bass note's share of all bass notes (0..1),
  /// and that note's pitch class (the bar's chord root when there is no
  /// bass). Empty when not measured.
  final List<double> barBassClarity;
  final List<int> barBassPc;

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
    this.beatLock = 0,
    this.lockOnHalf = 0,
    this.bassHz = 0,
    this.bassHzQ75 = 0,
    this.bassClarity = 0,
    this.barBassClarity = const [],
    this.barBassPc = const [],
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
    beatLock: beatLock,
    lockOnHalf: lockOnHalf,
    bassHz: bassHz,
    bassHzQ75: bassHzQ75,
    bassClarity: bassClarity,
    barBassClarity: barBassClarity,
    barBassPc: barBassPc,
  );

  /// The same song played [speed] times faster, moved by [semitones].
  /// Speed changes keep timing exact, so the beats just scale (and the
  /// beat lock, a timing ratio, stays). The bass frequency follows the
  /// pitch: [pitchRatio] when given (pitch moving with the speed, which
  /// may be a fraction of a semitone), else exactly [semitones].
  Analysis scaled(double speed, {int semitones = 0, double? pitchRatio}) {
    final pitch = pitchRatio ?? math.pow(2, semitones / 12).toDouble();
    int up(int pc) => (pc + semitones % 12 + 12) % 12;
    return Analysis(
      bpm: bpm * speed,
      beats: [for (final t in beats) t / speed],
      downbeat: downbeat,
      key: SongKey((key.root + semitones) % 12, key.minor, key.confidence),
      barDb: barDb,
      barLowDb: barLowDb,
      barRoots: [for (final r in barRoots) up(r)],
      duration: duration / speed,
      steady: steady,
      tempoDrift: tempoDrift * speed,
      beatLock: beatLock,
      lockOnHalf: lockOnHalf,
      bassHz: bassHz * pitch,
      bassHzQ75: bassHzQ75 * pitch,
      bassClarity: bassClarity,
      barBassClarity: barBassClarity,
      barBassPc: [for (final p in barBassPc) up(p)],
    );
  }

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
    'beatLock': beatLock,
    'lockOnHalf': lockOnHalf,
    'bassHz': bassHz,
    'bassHzQ75': bassHzQ75,
    'bassClarity': bassClarity,
    'barBassClarity': barBassClarity,
    'barBassPc': barBassPc,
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
      beatLock: (j['beatLock'] as num?)?.toDouble() ?? 0,
      lockOnHalf: (j['lockOnHalf'] as num?)?.toDouble() ?? 0,
      bassHz: (j['bassHz'] as num?)?.toDouble() ?? 0,
      bassHzQ75: (j['bassHzQ75'] as num?)?.toDouble() ?? 0,
      bassClarity: (j['bassClarity'] as num?)?.toDouble() ?? 0,
      barBassClarity: d('barBassClarity'),
      barBassPc: [
        for (final v in (j['barBassPc'] as List? ?? const [])) v as int,
      ],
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

// ------------------------------------------------- beat fit and beat lock

/// Clear hits in the onset envelope, in seconds: frames that are the
/// loudest within +-40 ms and at least 2.5 times the mean. Used to score
/// how well a beat grid matches the song.
List<double> onsetPeaks(Float64List env, double frameSec, double frameOffset) {
  final n = env.length;
  if (n == 0) return const [];
  var mean = 0.0;
  for (final v in env) {
    mean += v;
  }
  mean /= n;
  final thr = 2.5 * mean;
  final r = math.max(1, (0.04 / frameSec).round());
  final out = <double>[];
  for (var i = 0; i < n; i++) {
    final v = env[i];
    if (v <= 0 || v < thr) continue;
    var top = true;
    for (var j = math.max(0, i - r); j <= math.min(n - 1, i + r); j++) {
      // Equal neighbours: only the first one counts as the peak.
      if (env[j] > v || (env[j] == v && j < i)) {
        top = false;
        break;
      }
    }
    if (top) out.add(i * frameSec + frameOffset);
  }
  return out;
}

/// First index in sorted [xs] whose value is >= [v].
int _lowerBound(List<double> xs, double v) {
  var lo = 0, hi = xs.length;
  while (lo < hi) {
    final m = (lo + hi) >> 1;
    if (xs[m] < v) {
      lo = m + 1;
    } else {
      hi = m;
    }
  }
  return lo;
}

/// Distance from [v] to the nearest value in sorted [xs].
double _nearest(List<double> xs, double v) {
  final i = _lowerBound(xs, v);
  var d = double.infinity;
  if (i < xs.length) d = xs[i] - v;
  if (i > 0) d = math.min(d, v - xs[i - 1]);
  return d;
}

/// How well beat times [grid] (sorted) match the song's hits [peaks]
/// (sorted, see [onsetPeaks]): the F-measure of beats that have a hit
/// within 25 ms and hits that have a beat within 25 ms. Beats in quiet
/// parts (fewer than 4 hits within 2 s) are left out, so intros and
/// breakdowns don't count against a grid.
double gridFit(List<double> grid, List<double> peaks) {
  if (grid.isEmpty || peaks.isEmpty) return 0;
  var active = 0, onHit = 0;
  for (final t in grid) {
    final count = _lowerBound(peaks, t + 2) - _lowerBound(peaks, t - 2);
    if (count < 4) continue;
    active++;
    if (_nearest(peaks, t) <= 0.025) onHit++;
  }
  var near = 0;
  for (final p in peaks) {
    if (_nearest(grid, p) <= 0.025) near++;
  }
  final precision = active == 0 ? 0.0 : onHit / active;
  final recall = near / peaks.length;
  return precision + recall == 0
      ? 0
      : 2 * precision * recall / (precision + recall);
}

/// The strongest envelope value within +-[half] seconds of [t].
double _envMax(
  Float64List env,
  double t,
  double half,
  double frameSec,
  double frameOffset,
) {
  final a = (t - half - frameOffset) / frameSec;
  final b = (t + half - frameOffset) / frameSec;
  var m = math.max(_interp(env, a), _interp(env, b));
  for (
    var i = math.max(0, a.ceil());
    i <= math.min(env.length - 1, b.floor());
    i++
  ) {
    if (env[i] > m) m = env[i];
  }
  return m;
}

/// Beat lock in 8-second windows: (locked, counted). A window with at least
/// 6 beats is tried with every offset up to half a beat either way; it
/// counts when one offset clearly stands out (1.5 times the median), and
/// it is locked when the beats themselves (within 12 ms) score at least
/// 0.85 of the best offset. A wrong tempo or a grid beside the hits gives
/// few locked windows even where a global score looks fine.
(int, int) beatLockCounts(
  List<double> beats,
  double beatSec,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  if (beats.length < 6 || beatSec <= 0) return (0, 0);
  const win = 8.0, step = 0.002;
  final k = (beatSec / 2 / step).floor();
  const near = 6; // 12 ms in 2 ms steps
  final s = Float64List(2 * k + 1);
  var locked = 0, counted = 0;
  var i = 0;
  for (var w0 = 0.0; w0 <= beats.last; w0 += win) {
    while (i < beats.length && beats[i] < w0) {
      i++;
    }
    var j = i;
    while (j < beats.length && beats[j] < w0 + win) {
      j++;
    }
    if (j - i < 6) continue;
    for (var d = -k; d <= k; d++) {
      var sum = 0.0;
      for (var b = i; b < j; b++) {
        sum += _envMax(env, beats[b] + d * step, 0.004, frameSec, frameOffset);
      }
      s[d + k] = sum;
    }
    final sorted = Float64List.fromList(s)..sort();
    final median = sorted[sorted.length ~/ 2];
    final best = sorted.last;
    if (best <= 0 || best < 1.5 * median) continue;
    counted++;
    var bestNear = 0.0;
    for (var d = -math.min(near, k); d <= math.min(near, k); d++) {
      bestNear = math.max(bestNear, s[d + k]);
    }
    if (bestNear >= 0.85 * best) locked++;
  }
  return (locked, counted);
}

/// Share of the counted windows where [beats] are locked onto the song's
/// hits (see [beatLockCounts]); 0 when no window has a clear rhythm.
double beatLock(
  List<double> beats,
  double beatSec,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  final (locked, counted) = beatLockCounts(
    beats,
    beatSec,
    env,
    frameSec,
    frameOffset,
  );
  return counted == 0 ? 0 : locked / counted;
}

/// Onset strength on the beats (within 12 ms) over the strength half a beat
/// later. Above 1 the beats sit on the hits; near or below 1 the off-beats
/// are as strong (busy hats, or a grid half a beat off).
double lockOnHalf(
  List<double> beats,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  if (beats.length < 2) return 0;
  var on = 0.0, half = 0.0;
  for (var i = 0; i < beats.length; i++) {
    final gap = i + 1 < beats.length
        ? beats[i + 1] - beats[i]
        : beats[i] - beats[i - 1];
    on += _envMax(env, beats[i], 0.012, frameSec, frameOffset);
    half += _envMax(env, beats[i] + gap / 2, 0.012, frameSec, frameOffset);
  }
  return half > 0 ? on / half : 0;
}

/// The steady grid for a tempo near [bpm] over the whole song, and the
/// tracked beats for it (in seconds; see [fitGrid] and [trackBeats]).
(List<double> grid, List<double> tracked) _candidateBeats(
  Float64List env,
  double frameSec,
  double frameOffset,
  double bpm,
  double duration,
) {
  final (period, phase) = fitGrid(env, frameSec, bpm);
  final beatSec = period * frameSec;
  var t0 = phase * frameSec + frameOffset;
  while (t0 - beatSec >= 0) {
    t0 -= beatSec;
  }
  final grid = [for (var t = t0; t < duration; t += beatSec) t];
  final tracked = smoothBeats([
    for (final f in trackBeats(env, period, tightness: 1600))
      f * frameSec + frameOffset,
  ]);
  return (grid, tracked);
}

/// Catches tempo errors that are not octaves: the autocorrelation can lock
/// onto 2/3, 3/2, 3/4 or 4/3 of the real tempo when the kick and hat
/// pattern lines up at those lags too (a plain four-on-the-floor at 165 BPM
/// came out at 110). Each of those tempos is scored by how well its beats
/// match the song's hits ([gridFit], the better of a steady grid and
/// tracked beats). The best one replaces [bpm0] only when it fits clearly
/// better (1.2 times) and its beats are locked onto the hits in at least as
/// many windows ([beatLock]): the fit alone can't always tell a real tempo
/// from its 4:3 neighbour, the lock can. Its beats must also land on hits
/// about as strong as [bpm0]'s do (90 %): with a hit on every 16th (16th
/// hats, a rolling bass) every 3rd 16th fits as well as every 4th, but
/// only the real beats sit on the kicks. Octave choices (half or double)
/// are left to [estimateTempo] and the tempo plan. Returns the tempo to
/// use: [bpm0] or the better candidate.
double checkTempoFamily(
  Float64List env,
  double frameSec,
  double frameOffset,
  double bpm0,
  double duration,
) {
  final peaks = onsetPeaks(env, frameSec, frameOffset);
  if (peaks.length < 8) return bpm0;
  // Mean onset strength on [beats].
  double onBeat(List<double> beats) {
    if (beats.isEmpty) return 0;
    var s = 0.0;
    for (final t in beats) {
      s += _envMax(env, t, 0.012, frameSec, frameOffset);
    }
    return s / beats.length;
  }

  (double fit, double lock, double on) score(double bpm) {
    final (grid, tracked) = _candidateBeats(
      env,
      frameSec,
      frameOffset,
      bpm,
      duration,
    );
    final beatSec = 60 / bpm;
    final fitG = gridFit(grid, peaks);
    final fitT = gridFit(tracked, peaks);
    return (
      math.max(fitG, fitT),
      math.max(
        beatLock(grid, beatSec, env, frameSec, frameOffset),
        beatLock(tracked, beatSec, env, frameSec, frameOffset),
      ),
      onBeat(fitG >= fitT ? grid : tracked),
    );
  }

  final (baseFit, baseLock, baseOn) = score(bpm0);
  var best = bpm0;
  var bestFit = double.negativeInfinity;
  var bestLock = 0.0;
  var bestOn = 0.0;
  for (final r in const [3 / 2, 2 / 3, 4 / 3, 3 / 4]) {
    final c = bpm0 * r;
    if (c < 60 || c > 200) continue;
    final (fit, lock, on) = score(c);
    if (fit > bestFit) {
      bestFit = fit;
      bestLock = lock;
      bestOn = on;
      best = c;
    }
  }
  // With no locked window at all the lock can't vouch for either tempo.
  if (best != bpm0 &&
      bestFit >= 1.2 * baseFit &&
      bestLock >= baseLock &&
      (baseLock > 0 || bestLock > 0) &&
      bestOn >= 0.9 * baseOn) {
    return best;
  }
  return bpm0;
}

/// Whether the [tracked] beats fit the song clearly better than the steady
/// [grid] (see the steady-or-tracked choice in [analyze]): at least 2 more
/// locked windows, an F-measure at least as high, every interval within
/// 0.8-1.25 of the median (still one beat each, nothing skipped or
/// inserted), and on the grid's phase rather than half a beat beside it.
bool _trackedIsBetter(
  List<double> tracked,
  List<double> grid,
  double beatSec,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  final gaps = [
    for (var i = 1; i < tracked.length; i++) tracked[i] - tracked[i - 1],
  ]..sort();
  final median = gaps[gaps.length ~/ 2];
  if (gaps.first < 0.8 * median || gaps.last > 1.25 * median) return false;
  final off = [for (final t in tracked) _nearest(grid, t)]..sort();
  if (off[off.length ~/ 2] > beatSec / 4) return false;
  final (lockT, _) = beatLockCounts(
    tracked,
    beatSec,
    env,
    frameSec,
    frameOffset,
  );
  final (lockG, _) = beatLockCounts(grid, beatSec, env, frameSec, frameOffset);
  if (lockT < lockG + 2) return false;
  final peaks = onsetPeaks(env, frameSec, frameOffset);
  return gridFit(tracked, peaks) >= gridFit(grid, peaks);
}

// ------------------------------------------------------------------- bass

/// The bass line per bar (see [Analysis.bassHz], [Analysis.bassClarity]).
({
  double hz,
  double hzQ75,
  double clarity,
  List<double> barClarity,
  List<int> barPc,
})
_bassAnalysis(
  Float32List mono,
  int sr,
  List<double> beats,
  int downbeat,
  List<int> barRoots,
) {
  final bars = barRoots.length;
  // Down to 4 kHz: first a plain average over f samples (its nulls fall
  // exactly where higher frequencies would fold back onto the bass band),
  // then a straight-line resample, which is exact enough this far below
  // the new Nyquist. At 4 kHz the 2048-point window lasts 0.5 s and
  // resolves bass notes a semitone apart; the clarity threshold of 0.35
  // was measured with exactly this resolution.
  const dsr = 4000.0;
  final f = math.max(1, (sr / dsr).floor());
  final avg = Float64List(mono.length ~/ f);
  for (var i = 0; i < avg.length; i++) {
    var s = 0.0;
    for (var k = 0; k < f; k++) {
      s += mono[i * f + k];
    }
    avg[i] = s / f;
  }
  final ratio = sr / f / dsr; // input samples per output sample
  final x = Float64List(math.max(0, ((avg.length - 1) / ratio).floor()));
  for (var i = 0; i < x.length; i++) {
    final p = i * ratio;
    final j = p.floor();
    final fr = p - j;
    x[i] = avg[j] * (1 - fr) + avg[math.min(j + 1, avg.length - 1)] * fr;
  }
  const n = 2048, hop = 200;
  final fft = Fft(n);
  final hann = Float64List(n);
  for (var i = 0; i < n; i++) {
    hann[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  }
  final re = Float64List(n), im = Float64List(n);
  final binHz = dsr / n;
  final lo = (30 / binHz).ceil();
  final hi = (130 / binHz).floor();
  final mag = Float64List(hi + 2);
  final chroma = [for (var b = 0; b < bars; b++) Float64List(12)];
  final barEnergy = Float64List(bars);
  final barFrames = Int32List(bars);
  final frameBar = <int>[];
  final frameHz = <double>[];
  var bar = 0;
  for (var o = 0; o + n <= x.length; o += hop) {
    final t = (o + n / 2) / dsr;
    while (bar < bars && beats[downbeat + 4 * bar + 4] <= t) {
      bar++;
    }
    if (bar >= bars) break;
    if (t < beats[downbeat + 4 * bar]) continue;
    for (var i = 0; i < n; i++) {
      re[i] = x[o + i] * hann[i];
      im[i] = 0;
    }
    fft.run(re, im);
    var top = 0.0, energy = 0.0;
    for (var b = lo - 1; b <= hi + 1; b++) {
      mag[b] = math.sqrt(re[b] * re[b] + im[b] * im[b]);
      if (b >= lo && b <= hi) {
        energy += mag[b] * mag[b];
        if (mag[b] > top) top = mag[b];
      }
    }
    barEnergy[bar] += energy;
    barFrames[bar]++;
    if (top <= 1e-9) continue;
    var peakHz = 0.0, peakMag = 0.0;
    for (var b = lo; b <= hi; b++) {
      final m = mag[b];
      if (m < 0.1 * top || m <= mag[b - 1] || m < mag[b + 1]) continue;
      final a = math.log(mag[b - 1] + 1e-12);
      final c = math.log(m + 1e-12);
      final d = math.log(mag[b + 1] + 1e-12);
      final den = a - 2 * c + d;
      final delta = den < 0 ? 0.5 * (a - d) / den : 0.0;
      final hz = (b + delta) * binHz;
      if (m > peakMag) {
        peakMag = m;
        peakHz = hz;
      }
      final midi = 12 * math.log(hz / 440) / math.ln2 + 69;
      final near = midi.round();
      // Only peaks on a note: drums and noise fall between notes.
      if ((midi - near).abs() > 0.35) continue;
      // Square root, as in [_chroma], so a few loud frames don't decide the
      // bar on their own (the 0.35 clarity threshold was set this way).
      chroma[bar][near % 12] += math.sqrt(m);
    }
    if (peakMag > 0) {
      frameBar.add(bar);
      frameHz.add(peakHz);
    }
  }
  final barClarity = <double>[];
  final barPc = <int>[];
  for (var b = 0; b < bars; b++) {
    var sum = 0.0, best = 0.0, pc = barRoots[b];
    for (var k = 0; k < 12; k++) {
      sum += chroma[b][k];
      if (chroma[b][k] > best) {
        best = chroma[b][k];
        pc = k;
      }
    }
    barClarity.add(sum > 0 ? best / sum : 0);
    barPc.add(pc);
  }
  // Bars with bass: within 20 dB of the loudest bar's bass band.
  var loudest = 0.0;
  final mean = Float64List(bars);
  for (var b = 0; b < bars; b++) {
    mean[b] = barFrames[b] == 0 ? 0 : barEnergy[b] / barFrames[b];
    loudest = math.max(loudest, mean[b]);
  }
  final audible = [
    for (var b = 0; b < bars; b++) loudest > 0 && mean[b] >= loudest / 100,
  ];
  double quantile(List<double> v, double q) {
    if (v.isEmpty) return 0;
    final s = [...v]..sort();
    return s[((s.length - 1) * q).round()];
  }

  final hz = [
    for (var i = 0; i < frameHz.length; i++)
      if (audible[frameBar[i]]) frameHz[i],
  ];
  return (
    hz: quantile(hz, 0.5),
    hzQ75: quantile(hz, 0.75),
    clarity: quantile([
      for (var b = 0; b < bars; b++)
        if (audible[b]) barClarity[b],
    ], 0.5),
    barClarity: barClarity,
    barPc: barPc,
  );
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
  final duration = mono.length / sr;
  var bpm0 = bpmHint != null
      ? estimateTempo(
          mixEnv,
          feat.frameSec,
          minBpm: bpmHint * 0.85,
          maxBpm: bpmHint * 1.15,
        )
      : estimateTempo(mixEnv, feat.frameSec);
  if (bpmHint == null) {
    // The autocorrelation sometimes picks 2/3 or 3/4 of the real tempo (or
    // the reverse); check those neighbours against the song's hits and
    // re-estimate around the better one, like a hint would.
    final alt = checkTempoFamily(
      mixEnv,
      feat.frameSec,
      feat.frameOffset,
      bpm0,
      duration,
    );
    if (alt != bpm0) {
      bpm0 = estimateTempo(
        mixEnv,
        feat.frameSec,
        minBpm: alt * 0.85,
        maxBpm: alt * 1.15,
      );
    }
  }
  final (period, phase) = fitGrid(mixEnv, feat.frameSec, bpm0);
  final beatSec = period * feat.frameSec;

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
  // Follow the tracked beats over the whole song, extended to both ends
  // with the edge intervals.
  void useTracked() {
    steady = false;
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
    if (tempoDrift > math.max(2.5 * noise, 0.012 * bpmNow)) useTracked();
  }
  // No clear drift, but the exact grid can still slip off the hits in
  // places (a song whose tempo was nudged between parts). Follow the
  // tracked beats when they are locked onto the hits in clearly more
  // windows and match the hits at least as well, as long as they keep a
  // plain beat (no skipped or doubled beats) on the grid's phase.
  if (steady &&
      tracked.length >= 16 &&
      _trackedIsBetter(
        tracked,
        grid,
        beatSec,
        mixEnv,
        feat.frameSec,
        feat.frameOffset,
      )) {
    useTracked();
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

  final bass = _bassAnalysis(mono, sr, beats, downbeat, barRoots);
  final bpm = steady
      ? 60 / beatSec
      : 60 * (beats.length - 1) / (beats.last - beats.first);
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: downbeat,
    key: key,
    barDb: barDb,
    barLowDb: barLowDb,
    barRoots: barRoots,
    duration: duration,
    steady: steady,
    tempoDrift: tempoDrift,
    beatLock: beatLock(
      beats,
      60 / bpm,
      mixEnv,
      feat.frameSec,
      feat.frameOffset,
    ),
    lockOnHalf: lockOnHalf(beats, mixEnv, feat.frameSec, feat.frameOffset),
    bassHz: bass.hz,
    bassHzQ75: bass.hzQ75,
    bassClarity: bass.clarity,
    barBassClarity: bass.barClarity,
    barBassPc: bass.barPc,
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
