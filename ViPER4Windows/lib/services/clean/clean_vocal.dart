// The vocal guard: where (in time) and at which harmonics (in frequency)
// a lead vocal is in the mix, so Cleanify's brightening, transient and EQ
// boosts back off there and its cuts leave the voice's own partials alone.
//
// A sung voice in a full mix is, frame by frame:
// - harmonic: a comb of partials over a 90-1000 Hz fundamental stands out
//   of the spectrum around it ([_salience]);
// - in the middle: far more mid than side in 300 Hz-4 kHz (AI generators
//   and mixes alike pan the lead vocal centre; supersaws and pads are wide);
// - in the formant band: 300 Hz-3.5 kHz holds a good share of the energy;
// - alive: its pitch moves a little all the time (jitter, vibrato, scoops),
//   where a synth lead holds its note dead still. Read as the frame-to-frame
//   wobble of the refined fundamental over ~100 ms.
// Each cue gives 0..1; their product, held through short gaps, is the
// vocal presence (0..1) per frame.

import 'dart:math' as math;
import 'dart:typed_data';

import '../zaag/zaag_analysis.dart' show Fft;

/// The vocal presence per frame (frame k centred on k * hop) and the
/// fundamental heard there (Hz, 0 when none).
class VocalTrack {
  final int hop, sr;
  final Float32List presence;
  final Float32List f0;
  const VocalTrack(this.hop, this.sr, this.presence, this.f0);

  int get frames => presence.length;

  /// Presence at sample [i] (nearest frame).
  double at(int i) {
    if (presence.isEmpty) return 0;
    final k = (i / hop).round().clamp(0, presence.length - 1);
    return presence[k];
  }

  /// The share of [from, to) (frames) with presence over 0.5.
  double share(int from, int to) {
    var c = 0, t = 0;
    for (var k = math.max(0, from); k < math.min(to, frames); k++) {
      if (presence[k] > 0.5) c++;
      t++;
    }
    return t == 0 ? 0 : c / t;
  }
}

double _smooth(double x, double lo, double hi) {
  final t = ((x - lo) / (hi - lo)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// The vocal guard of interleaved [stereo] at [sr], one value every [hop]
/// samples.
VocalTrack vocalTrack(Float32List stereo, int sr, int hop) {
  const n = 4096;
  final len = stereo.length ~/ 2;
  final frames = (len + n ~/ 2) ~/ hop + 1;
  final fft = Fft(n);
  final win = Float64List(n);
  for (var i = 0; i < n; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  }
  final re = Float64List(n), im = Float64List(n);
  final half = n ~/ 2;
  final mid = Float64List(half + 1), side = Float64List(half + 1);
  final comp = Float64List(half + 1), white = Float64List(half + 1);
  final cum = Float64List(half + 2);
  final binHz = sr / n;
  int bin(double f) => (f / binHz).round().clamp(1, half - 1);
  final sal = Float32List(frames), md = Float32List(frames);
  final fs = Float32List(frames), cents = Float32List(frames);
  final f0s = Float32List(frames);
  final level = Float32List(frames);
  final lo = bin(100), hi = bin(5000);
  // f0 candidates: 90-1000 Hz in sixth-semitone steps.
  final cands = <double>[];
  for (var f = 90.0; f <= 1000; f *= math.pow(2, 1 / 72)) {
    cands.add(f);
  }
  for (var k = 0; k < frames; k++) {
    final s0 = k * hop - half;
    for (var i = 0; i < n; i++) {
      final p = s0 + i;
      if (p >= 0 && p < len) {
        re[i] = win[i] * stereo[2 * p];
        im[i] = win[i] * stereo[2 * p + 1];
      } else {
        re[i] = 0;
        im[i] = 0;
      }
    }
    fft.run(re, im);
    var tot = 0.0, msum = 0.0, ssum = 0.0, form = 0.0;
    for (var b = 0; b <= half; b++) {
      final nb = b == 0 ? 0 : n - b;
      final lr = 0.5 * (re[b] + re[nb]), li = 0.5 * (im[b] - im[nb]);
      final rr = 0.5 * (im[b] + im[nb]), ri = 0.5 * (re[nb] - re[b]);
      final mr = 0.5 * (lr + rr), mi = 0.5 * (li + ri);
      final sr2 = 0.5 * (lr - rr), si = 0.5 * (li - ri);
      mid[b] = mr * mr + mi * mi;
      side[b] = sr2 * sr2 + si * si;
      comp[b] = math.pow(mid[b], 0.25).toDouble(); // sqrt of magnitude
    }
    for (var b = bin(30); b <= bin(16000); b++) {
      tot += mid[b] + side[b];
    }
    for (var b = bin(300); b <= bin(4000); b++) {
      msum += mid[b];
      ssum += side[b];
    }
    for (var b = bin(300); b <= bin(3500); b++) {
      form += mid[b];
    }
    level[k] = tot;
    md[k] = 10 * math.log((msum + 1e-20) / (ssum + 1e-20)) / math.ln10;
    fs[k] = 10 * math.log((form + 1e-20) / (tot + 1e-20)) / math.ln10;
    // Harmonic salience against the local spectral envelope (+-12 bins,
    // about +-140 Hz): a partial is a peak over its surroundings, so a
    // steep but smooth spectrum (noise, a dark mix) is no comb.
    cum[0] = 0;
    for (var b = 0; b <= half; b++) {
      cum[b + 1] = cum[b] + comp[b];
    }
    for (var b = 0; b <= half; b++) {
      final a = math.max(0, b - 12), c = math.min(half, b + 12);
      final env = (cum[c + 1] - cum[a]) / (c - a + 1);
      white[b] = env > 0 ? comp[b] / env : 0;
    }
    var mean = 0.0;
    for (var b = lo; b <= hi; b++) {
      mean += white[b];
    }
    mean /= hi - lo + 1;
    if (mean <= 0) continue;
    var best = 0.0, bestF = 0.0;
    for (final f in cands) {
      var s = 0.0, w = 0.0;
      for (var h = 1; h <= 10; h++) {
        final fb = f * h / binHz;
        if (fb >= hi) break;
        final i0 = fb.floor();
        final fr = fb - i0;
        final v = white[i0] + (white[i0 + 1] - white[i0]) * fr;
        final wh = 1 / (1 + 0.2 * h);
        s += wh * v;
        w += wh;
      }
      if (w == 0) continue;
      s /= w * mean;
      if (s > best) {
        best = s;
        bestF = f;
      }
    }
    sal[k] = best;
    f0s[k] = bestF;
    // Refine: the strongest harmonic of bestF under 2 kHz, interpolated.
    if (bestF > 0) {
      var hb = 0, hv = 0.0, hh = 1;
      for (var h = 1; h * bestF < 2000; h++) {
        final c = (h * bestF / binHz).round();
        if (c < 2 || c >= half - 1) break;
        var pk = c;
        for (final d in const [-1, 1]) {
          if (mid[c + d] > mid[pk]) pk = c + d;
        }
        if (mid[pk] > hv) {
          hv = mid[pk];
          hb = pk;
          hh = h;
        }
      }
      if (hb > 1) {
        final a = math.log(mid[hb - 1] + 1e-20), b = math.log(hv + 1e-20);
        final c = math.log(mid[hb + 1] + 1e-20);
        final den = a - 2 * b + c;
        final d = den < 0 ? 0.5 * (a - c) / den : 0.0;
        final f = (hb + d) * binHz / hh;
        cents[k] = (1200 * math.log(f / 440) / math.ln2);
        f0s[k] = f;
      }
    }
  }
  // Loud enough to matter: within 30 dB of the song's loud frames.
  final sorted = Float32List.fromList(level)..sort();
  final loud = sorted.isEmpty ? 0.0 : sorted[(sorted.length * 0.95).floor()];
  final gate = loud * 1e-3;
  final raw = Float32List(frames);
  for (var k = 0; k < frames; k++) {
    if (level[k] < gate || f0s[k] == 0) continue;
    // Pitch life: mean |frame-to-frame change| (cents) over +-5 frames,
    // only where the track holds (a jump over 70 cents is another note).
    var moves = 0.0, cnt = 0;
    for (var j = math.max(1, k - 5); j <= math.min(frames - 1, k + 5); j++) {
      final d = (cents[j] - cents[j - 1]).abs();
      if (f0s[j] == 0 || f0s[j - 1] == 0 || d > 70) continue;
      moves += d;
      cnt++;
    }
    final life = cnt >= 4 ? moves / cnt : 0.0;
    final s1 = _smooth(sal[k], 1.1, 1.45);
    final s2 = _smooth(md[k], 4, 12);
    final s3 = _smooth(fs[k], -15, -7);
    final s4 = _smooth(life, 2, 9);
    raw[k] = s1 * s2 * s3 * (0.35 + 0.65 * s4);
  }
  // Median of 9 frames, then held: rises in ~20 ms, falls over ~250 ms,
  // both ways in time (the guard is on a little before the voice comes).
  final med = Float32List(frames);
  final buf = List<double>.filled(9, 0);
  for (var k = 0; k < frames; k++) {
    for (var d = -4; d <= 4; d++) {
      buf[d + 4] = raw[(k + d).clamp(0, frames - 1)];
    }
    buf.sort();
    med[k] = buf[4];
  }
  final secPerFrame = hop / sr;
  final fall = math.exp(-secPerFrame / 0.25);
  final fwd = Float32List(frames), out = Float32List(frames);
  var e = 0.0;
  for (var k = 0; k < frames; k++) {
    e = med[k] > e ? med[k] : e * fall + med[k] * (1 - fall);
    fwd[k] = e;
  }
  e = 0;
  final back = math.exp(-secPerFrame / 0.08);
  for (var k = frames - 1; k >= 0; k--) {
    e = med[k] > e ? med[k] : e * back + med[k] * (1 - back);
    out[k] = math.min(1.0, math.max(fwd[k], e));
  }
  for (var k = 0; k < frames; k++) {
    if (out[k] < 0.3) f0s[k] = 0;
  }
  return VocalTrack(hop, sr, out, f0s);
}
