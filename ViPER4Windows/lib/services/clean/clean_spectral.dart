// Cleanify's spectral stage: one STFT pass (2048-sample Hann frames every
// 512 samples, 10.7 ms at 48 kHz) that measures the song, and one that
// cleans it with a gain per bin and frame, the same for left and right
// (or mid and side), so the stereo image and every transient's timing stay
// as they were. What it does, each only as far as the plan says:
//
// - Harshness (2-6 kHz against 200 Hz-2 kHz): cut where the song sits over
//   a reference balance (separately for vocal and other frames: AI vocals
//   measured 3-7 dB hotter than a human-mixed pop vocal), plus a dynamic
//   cut of its harshest moments.
// - De-esser: 5-10 kHz against 300 Hz-3 kHz in vocal frames, on the mid
//   only (stereo hats and cymbals keep their sizzle).
// - Gentle multiband dynamics: mids and highs that jump over their own
//   3-second level are eased back (1.5:1, at most a couple of dB).
// - De-artifact: isolated time-frequency "birdies" over 5 kHz (a cell far
//   over its neighbours in time but not in frequency: a generator's or
//   codec's chirping, not a hi-hat, which lifts a whole band at once) are
//   pulled down; a hiss floor (if the song has one) is gated gently.
// - Tone: half the song's tilt error against a reference slope, an excess
//   of sub, and a stereo sub folded to mono. Boosts back off under the
//   vocal guard; cuts never touch a vocal's harmonics.
// - Bandwidth: a top cut off by a codec (a brick wall under 17.5 kHz) is
//   extended by copying the octave under it up, quietly, ducked under the
//   vocal.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_dsp.dart';
import 'clean_vocal.dart';

const stftSize = 2048;
const stftHop = stftSize ~/ 4;

/// What the measuring pass found.
class SpectralStats {
  final int sr, frames;

  /// Per frame: band powers (sib and voc: of the mid).
  final Float32List body, pres, sib, voc, mids, highs, total;

  /// Long-term average power per bin, mid and side.
  final Float64List ltasMid, ltasSide;

  /// Per bin: the noise floor (the low tenth of 1-second minima).
  final Float64List floor;

  /// Share (%) of time-frequency cells over 5 kHz that are isolated
  /// birdies, and the same rule's share in 1-3 kHz (music's own rate).
  final double birdiesHigh, birdiesMid;

  SpectralStats({
    required this.sr,
    required this.frames,
    required this.body,
    required this.pres,
    required this.sib,
    required this.voc,
    required this.mids,
    required this.highs,
    required this.total,
    required this.ltasMid,
    required this.ltasSide,
    required this.floor,
    required this.birdiesHigh,
    required this.birdiesMid,
  });

  double get binHz => sr / stftSize;
  int bin(double f) => (f / binHz).round().clamp(1, stftSize ~/ 2);

  double ltasBand(double lo, double hi, {bool side = false, bool both = true}) {
    var s = 0.0;
    for (var b = bin(lo); b <= bin(hi); b++) {
      s += side
          ? ltasSide[b]
          : both
          ? ltasMid[b] + ltasSide[b]
          : ltasMid[b];
    }
    return s / (bin(hi) - bin(lo) + 1);
  }

  /// The loud frames: within 25 dB of the song's loud end.
  List<bool> loudFrames() {
    final s = Float32List.fromList(total)..sort();
    final top = s.isEmpty ? 0 : s[(s.length * 0.95).floor()];
    final gate = top * math.pow(10, -2.5);
    return [for (final t in total) t > gate];
  }
}

/// Where a cell counts as a birdie: [d] dB over its neighbours in time,
/// [e] the same for the bins around it.
bool _birdie(double d, double e) => d > 9 && d - e > 6;

/// The measuring pass over interleaved [x] at [sr].
SpectralStats measureSpectrum(Float32List x, int sr) {
  final stft = Stft(stftSize);
  final len = x.length ~/ 2;
  final frames = stft.frameCount(len);
  final bins = stft.bins;
  final f = StftFrame(bins);
  final binHz = sr / stftSize;
  int bin(double hz) => (hz / binHz).round().clamp(1, stftSize ~/ 2);
  final body = Float32List(frames), pres = Float32List(frames);
  final sib = Float32List(frames), voc = Float32List(frames);
  final mids = Float32List(frames), highs = Float32List(frames);
  final total = Float32List(frames);
  final ltasM = Float64List(bins), ltasS = Float64List(bins);
  // Birdie context: dB of the last 5 frames, over 5-16 kHz and 1-3 kHz.
  final h0 = bin(5000), h1 = bin(16000), m0 = bin(1000), m1 = bin(3000);
  final ring = List.generate(5, (_) => Float32List(bins));
  var hiCells = 0, hiBird = 0, midCells = 0, midBird = 0;
  // Noise floor: per-bin minimum in each 1 s block.
  final blockFrames = math.max(1, (sr / stftHop).round());
  final blockMin = Float64List(bins)..fillRange(0, bins, double.infinity);
  final minima = <Float64List>[];
  final loudRef = <double>[];
  for (var k = 0; k < frames; k++) {
    stft.analyse(x, k, f);
    double band(double lo, double hi) {
      var s = 0.0;
      for (var b = bin(lo); b <= bin(hi); b++) {
        s += f.power(b);
      }
      return s;
    }

    body[k] = band(200, 2000);
    pres[k] = band(2000, 6000);
    // Sibilance is read on the mid (the de-esser works on the mid: a wide
    // cymbal is not an ess).
    double midBand(double lo, double hi) {
      var s = 0.0;
      for (var b = bin(lo); b <= bin(hi); b++) {
        s += f.midPower(b);
      }
      return s;
    }

    sib[k] = midBand(5000, 10000);
    voc[k] = midBand(300, 3000);
    mids[k] = band(150, 4000);
    highs[k] = band(4000, 16000);
    total[k] = band(30, 16000);
    loudRef.add(total[k]);
    final r = ring[k % 5];
    for (var b = 0; b < bins; b++) {
      final m = f.midPower(b), s = f.sidePower(b);
      ltasM[b] += m;
      ltasS[b] += s;
      final p = m + s;
      if (p < blockMin[b]) blockMin[b] = p;
      r[b] = dbOf(p);
    }
    if ((k + 1) % blockFrames == 0) {
      minima.add(Float64List.fromList(blockMin));
      blockMin.fillRange(0, bins, double.infinity);
    }
    // The frame 2 back has its 2 neighbours on each side now.
    if (k >= 4) {
      final c = ring[(k - 2) % 5];
      final a = ring[(k - 4) % 5], b1 = ring[(k - 3) % 5];
      final d1 = ring[(k - 1) % 5], e1 = ring[k % 5];
      double dev(int b) => c[b] - (a[b] + b1[b] + d1[b] + e1[b]) / 4;
      void count(int lo, int hi, bool high) {
        for (var b = lo; b <= hi; b++) {
          if (c[b] < -100) continue;
          final d = dev(b);
          var e = 0.0;
          for (final o in const [-3, -2, -1, 1, 2, 3]) {
            e += dev((b + o).clamp(1, bins - 1));
          }
          final bird = _birdie(d, e / 6);
          if (high) {
            hiCells++;
            if (bird) hiBird++;
          } else {
            midCells++;
            if (bird) midBird++;
          }
        }
      }

      count(h0, h1, true);
      count(m0, m1, false);
    }
  }
  for (var b = 0; b < bins; b++) {
    ltasM[b] /= frames;
    ltasS[b] /= frames;
  }
  final floor = Float64List(bins);
  if (minima.length >= 3) {
    for (var b = 0; b < bins; b++) {
      final v = [for (final m in minima) m[b]]..sort();
      floor[b] = v[(v.length * 0.1).floor()];
    }
  }
  return SpectralStats(
    sr: sr,
    frames: frames,
    body: body,
    pres: pres,
    sib: sib,
    voc: voc,
    mids: mids,
    highs: highs,
    total: total,
    ltasMid: ltasM,
    ltasSide: ltasS,
    floor: floor,
    birdiesHigh: hiCells == 0 ? 0 : 100 * hiBird / hiCells,
    birdiesMid: midCells == 0 ? 0 : 100 * midBird / midCells,
  );
}

/// What the cleaning pass does (see clean_analysis.dart's plan).
class SpectralPlan {
  /// Per frame, dB to cut: harshness (2-6 kHz), de-essing (mid, 5-11
  /// kHz), multiband (mids, highs).
  final Float32List harshDb, essDb, mbMidDb, mbHighDb;

  /// Static tone: dB per bin (+ boosts are ducked under the vocal).
  final Float32List eqDb;

  /// Per bin: the side's gain (the sub folded to mono).
  final Float32List sideGain;

  /// De-artifact amounts (0..1).
  final double debirdie, denoise;

  /// Bandwidth extension: from this bin up (0: none), at this gain (dB).
  final int bweFrom;
  final double bweDb;

  SpectralPlan({
    required this.harshDb,
    required this.essDb,
    required this.mbMidDb,
    required this.mbHighDb,
    required this.eqDb,
    required this.sideGain,
    this.debirdie = 0,
    this.denoise = 0,
    this.bweFrom = 0,
    this.bweDb = -60,
  });

  /// Nothing to do: the pass can be skipped.
  bool get isEmpty {
    bool zero(Float32List v) => v.every((e) => e.abs() < 0.01);
    return zero(harshDb) &&
        zero(essDb) &&
        zero(mbMidDb) &&
        zero(mbHighDb) &&
        zero(eqDb) &&
        sideGain.every((g) => (g - 1).abs() < 1e-4) &&
        debirdie <= 0 &&
        denoise <= 0 &&
        bweFrom == 0;
  }
}

/// A smooth 0..1 weight: 0 under [a], 1 over [b] (log-frequency).
double _ramp(double f, double a, double b) {
  if (f <= a) return 0;
  if (f >= b) return 1;
  final t = math.log(f / a) / math.log(b / a);
  return t * t * (3 - 2 * t);
}

/// The cleaning pass: [x] (interleaved, at [sr]) through [plan], with the
/// vocal guard [vocal] (one value per STFT frame). Returns a new array.
Float32List cleanSpectrum(
  Float32List x,
  int sr,
  SpectralPlan plan,
  SpectralStats stats,
  VocalTrack vocal,
) {
  final len = x.length ~/ 2;
  if (plan.isEmpty) return Float32List.fromList(x);
  final stft = Stft(stftSize);
  final frames = stft.frameCount(len);
  final bins = stft.bins;
  final binHz = sr / stftSize;
  final out = Float32List(x.length);
  // Per-bin weights of the frame gains.
  final wHarsh = Float32List(bins), wEss = Float32List(bins);
  final wMid = Float32List(bins), wHigh = Float32List(bins);
  for (var b = 0; b < bins; b++) {
    final f = b * binHz;
    // A wide bell over 2-6 kHz (half way at 1.4 and 8.5 kHz).
    wHarsh[b] = _ramp(f, 1200, 2400) * (1 - _ramp(f, 6000, 10000));
    wEss[b] = _ramp(f, 3800, 6000) * (1 - _ramp(f, 11000, 15000));
    wHigh[b] = _ramp(f, 3000, 5000);
    wMid[b] = _ramp(f, 120, 220) * (1 - wHigh[b]);
  }
  final ring = List.generate(5, (_) => StftFrame(bins));
  final db = List.generate(5, (_) => Float32List(bins));
  final h0 = (5000 / binHz).round(),
      h1 = math.min(bins - 2, (16000 / binHz).round());
  final dn0 = (1000 / binHz).round();
  final gM = Float64List(bins), gS = Float64List(bins);
  final birdieG = Float64List(bins);
  final dev = Float64List(bins);
  // Frames are read 2 ahead (the birdie test looks 2 frames either way).
  void read(int k) {
    final f = ring[k % 5];
    if (k < frames) {
      stft.analyse(x, k, f);
    } else {
      f.lr.fillRange(0, bins, 0);
      f.li.fillRange(0, bins, 0);
      f.rr.fillRange(0, bins, 0);
      f.ri.fillRange(0, bins, 0);
      f.index = k;
    }
    final d = db[k % 5];
    for (var b = 0; b < bins; b++) {
      d[b] = dbOf(f.power(b));
    }
  }

  read(stft.first);
  read(stft.first + 1);
  final cur = StftFrame(bins);
  for (var k = stft.first; k < frames; k++) {
    read(k + 2);
    final f = ring[k % 5];
    // Frames before 0 (reaching the start) use frame 0's settings.
    final kp = math.max(0, k);
    final v = vocal.presence[math.min(kp, vocal.frames - 1)];
    final f0 = vocal.f0[math.min(kp, vocal.frames - 1)];
    final hd = plan.harshDb[kp], ed = plan.essDb[kp];
    final md = plan.mbMidDb[kp], hi = plan.mbHighDb[kp];
    // Birdies (needs k-2..k+2; at the edges, the frame itself).
    birdieG.fillRange(0, bins, 1);
    if (plan.debirdie > 0 && k >= 2) {
      final c = db[k % 5];
      final a = db[(k - 2) % 5], b1 = db[(k - 1) % 5];
      final d1 = db[(k + 1) % 5], e1 = db[(k + 2) % 5];
      for (var b = h0 - 3; b <= h1 + 3; b++) {
        dev[b] = c[b] - (a[b] + b1[b] + d1[b] + e1[b]) / 4;
      }
      for (var b = h0; b <= h1; b++) {
        if (c[b] < -100) continue;
        final d = dev[b];
        var e = 0.0;
        for (final o in const [-3, -2, -1, 1, 2, 3]) {
          e += dev[b + o];
        }
        e /= 6;
        if (!_birdie(d, e)) continue;
        if (_onHarmonic(b * binHz, f0, v)) continue;
        final cut = math.min(d - 6, 9.0) * plan.debirdie;
        birdieG[b] = fromDb(-cut);
      }
    }
    for (var b = 0; b < bins; b++) {
      var eq = plan.eqDb[b].toDouble();
      // Boosts back off under the vocal (only partly where the voice has
      // no energy: under 200 Hz).
      if (eq > 0) eq *= 1 - 0.8 * v * _ramp(b * binHz, 150, 400);
      final common = eq - hd * wHarsh[b] - md * wMid[b] - hi * wHigh[b];
      var g = fromDb(common) * birdieG[b];
      if (plan.denoise > 0 &&
          b >= dn0 &&
          (plan.bweFrom == 0 || b < plan.bweFrom)) {
        final p =
            (f.power(b) +
                ring[(k + 1) % 5].power(b) +
                ring[(k + 4) % 5].power(b)) /
            3;
        final nf = stats.floor[b];
        if (p > 0 && nf > 0 && !_onHarmonic(b * binHz, f0, v)) {
          final w = 1 - plan.denoise * 1.5 * nf / p;
          g *= math.max(fromDb(-9 * plan.denoise), math.min(1.0, w));
        }
      }
      gM[b] = g * fromDb(-ed * wEss[b]);
      gS[b] = g * plan.sideGain[b];
    }
    cur.copyFrom(f);
    for (var b = 0; b < bins; b++) {
      final mr = 0.5 * (cur.lr[b] + cur.rr[b]) * gM[b];
      final mi = 0.5 * (cur.li[b] + cur.ri[b]) * gM[b];
      final sr2 = 0.5 * (cur.lr[b] - cur.rr[b]) * gS[b];
      final si = 0.5 * (cur.li[b] - cur.ri[b]) * gS[b];
      cur.lr[b] = mr + sr2;
      cur.li[b] = mi + si;
      cur.rr[b] = mr - sr2;
      cur.ri[b] = mi - si;
    }
    if (plan.bweFrom > 0) _extend(cur, plan, v, binHz, k);
    stft.synthesise(cur, out);
  }
  return out;
}

/// Is [hz] one of the vocal's harmonics (within 3%) where the guard
/// hears a voice?
bool _onHarmonic(double hz, double f0, double v) {
  if (v < 0.4 || f0 <= 0) return false;
  final h = (hz / f0).roundToDouble();
  if (h < 1 || h > 48) return false;
  return (hz - h * f0).abs() < 0.03 * h * f0 + 12;
}

/// Copies the band under [SpectralPlan.bweFrom] up over it (a 2/3-octave
/// span, shifted by whole bins, its phase turned so it carries on from
/// frame to frame), fading in and down, ducked under the vocal.
void _extend(StftFrame f, SpectralPlan p, double v, double binHz, int k) {
  final from = p.bweFrom;
  final top = math.min(f.lr.length - 2, (20000 / binHz).round());
  if (from >= top) return;
  final shift = (from * (1 - 1 / math.pow(2, 2 / 3))).round();
  // A shift of [shift] bins advances shift * hop / n turns per frame.
  final turn = (shift * k % 4) * math.pi / 2;
  final cr = math.cos(turn), ci = math.sin(turn);
  final base = fromDb(p.bweDb) * (1 - 0.8 * v);
  for (var b = top; b > from; b--) {
    final s = b - shift;
    if (s < 1) break;
    final rel = (b - from) / (top - from);
    // Fades in over the first 8%, then down 9 dB to the top.
    final g = base * math.min(1.0, rel / 0.08) * fromDb(-9 * rel);
    final lr = f.lr[s] * cr - f.li[s] * ci, li = f.lr[s] * ci + f.li[s] * cr;
    final rr = f.rr[s] * cr - f.ri[s] * ci, ri = f.rr[s] * ci + f.ri[s] * cr;
    f.lr[b] += lr * g;
    f.li[b] += li * g;
    f.rr[b] += rr * g;
    f.ri[b] += ri * g;
  }
}
