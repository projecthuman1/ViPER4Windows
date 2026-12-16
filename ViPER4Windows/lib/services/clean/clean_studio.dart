// Cleanify Studio: the song split into stems (clean_stems.dart), each stem
// repaired on its own, then remixed and mastered. Every stage measures its
// stem first against a reference (the stems of a human-mixed control song)
// and does only as much as the stem is off it; a stem that is fine gets
// nothing from that stage.
//
// Vocals (the AI vocal is often fine: kept pure, never brightened unless
// it is dull):
// - low cut under the voice (kick and bass bleed);
// - separation residue and drum ghosts in the pauses gated (a gentle
//   expander where no voice is heard);
// - shimmer: isolated HF cells (far over their neighbours in time, not in
//   frequency) off the voice's harmonics pulled down; metallic rings
//   (narrow sustained HF partials off the harmonics) eased;
// - harshness (2-6 kHz over 200 Hz-2 kHz) and sibilance (de-esser);
// - presence and air only when they are measured dull;
// - light leveling (a slow rider, at most a few dB).
// Drums: transients restored; cymbal wash shortened when the hats are
// smeared; on hard dance, the kick's attack replaced or reinforced by a
// clean library kick (clean_kick.dart).
// Bass: mono under 120 Hz, mud (150-400 Hz) eased, low-level smear
// tightened.
// Other: harshness, HF artifacts, hiss, a little width over 300 Hz when it
// is narrow (the mono sum stays as it was), and room for the voice: its
// mid ducked in 1-4 kHz bands only where the vocal sings and is masked.
// Before the repairs, a stem that sits off the others in tuning (a sharp
// synth part, a flat bass) is moved back to them (clean_stemtune.dart);
// after them, the AI grain between the partials of the synths is cleaned
// (clean_degrain.dart), and the stems
// are balanced against the genre's tonal target, dance music getting its
// 70-200 Hz punch from the sub's harmonics (clean_tone.dart).
// Remix: the vocal raised a little when the backing masks it; the
// separation's residual (mix minus stems) added back so nothing is lost;
// glue compression; the master stage (clean_dynamics.dart).

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_analysis.dart';
import 'clean_dsp.dart';
import 'clean_dynamics.dart';
import 'clean_spectral.dart';
import 'clean_vocal.dart';

/// References: the stems of a human-mixed control song (a pop vocal over
/// a full band, separated the same way), measured by [StemMeasure].
class StudioRef {
  /// Vocal stem: 2-6 kHz over 200 Hz-2 kHz (dB, median of sung frames).
  static const vocalHarsh = -14.5;

  /// Vocal stem: the most 2-6 kHz over 200 Hz-2 kHz a sung frame gets on
  /// an AI render (dB; a human pop vocal's 95th percentile, -1.7 after its
  /// repair; AI vocals reach +2.5 to +3.6 there).
  static const vocalHarshCeiling = -2.0;

  /// Vocal stem: 8-14 kHz over 1-4 kHz (dB, long-term).
  static const vocalAir = -10.0;

  /// Vocal stem: 2.5-5 kHz over 300 Hz-2 kHz (dB, long-term).
  static const vocalPresence = -14.9;

  /// Vocal stem: isolated HF cells (% of 5-16 kHz cells).
  static const vocalShimmer = 0.29;

  /// Other stem: 2-6 kHz over 200 Hz-2 kHz (dB, median of loud frames).
  static const otherHarsh = -10.0;

  /// Other stem: side over mid above 300 Hz (dB).
  static const otherWidth = -7.0;

  /// Other stem in hard dance: side over mid above 300 Hz (dB). A pro
  /// classic hardstyle master's synths read about -1 (wide supersaws), AI
  /// hard dance -6 to -13; the target leaves room for the genre's range.
  static const otherWidthHard = -3.5;

  /// Other stem in hard dance: 200-500 Hz over 500 Hz-5 kHz (dB,
  /// long-term). The pro hardstyle master's synths read -6 (its drops
  /// -6.6), AI hard dance -0.9 to -7.8 (a muddy drop +2).
  static const otherLowMidHard = -6.0;

  /// Other stem: isolated HF cells (%).
  static const otherShimmer = 0.45;

  /// Bass stem: 150-400 Hz over 40-150 Hz (dB, long-term).
  static const bassMud = -13.0;

  /// Drums stem: the 6-16 kHz envelope's 95th over 50th percentile (dB).
  static const hatCrest = 12.0;

  /// Remix: the vocal over the backing in 1-4 kHz where it sings (dB,
  /// median of frames; [vocalClarity]).
  static const vocalClarity = 0.0;
}

/// A smooth 0..1 weight: 0 under [a], 1 over [b] (log-frequency).
double ramp(double f, double a, double b) {
  if (f <= a) return 0;
  if (f >= b) return 1;
  final t = math.log(f / a) / math.log(b / a);
  return t * t * (3 - 2 * t);
}

/// One STFT pass (2048-sample Hann frames, hop 512) over interleaved [x]:
/// [fn] changes frame k in place, with the dB power of frames k-look ..
/// k+look (index look + d) for context. Returns the resynthesis (the input
/// itself, within float error, when nothing is changed).
Float32List stftPass(
  Float32List x,
  int look,
  void Function(int k, StftFrame f, List<Float32List> db) fn,
) {
  final stft = Stft(stftSize);
  final len = x.length ~/ 2;
  final frames = stft.frameCount(len);
  final bins = stft.bins;
  final r = 2 * look + 1;
  final ring = List.generate(r, (_) => StftFrame(bins));
  final dbs = List.generate(r, (_) => Float32List(bins));
  int slot(int k) => ((k % r) + r) % r;
  void read(int k) {
    final f = ring[slot(k)];
    if (k >= stft.first && k < frames) {
      stft.analyse(x, k, f);
    } else {
      f.lr.fillRange(0, bins, 0);
      f.li.fillRange(0, bins, 0);
      f.rr.fillRange(0, bins, 0);
      f.ri.fillRange(0, bins, 0);
      f.index = k;
    }
    final d = dbs[slot(k)];
    for (var b = 0; b < bins; b++) {
      d[b] = dbOf(f.power(b));
    }
  }

  for (var k = stft.first - look; k < stft.first + look; k++) {
    read(k);
  }
  final out = Float32List(x.length);
  final cur = StftFrame(bins);
  final ctx = List<Float32List>.filled(r, dbs[0]);
  for (var k = stft.first; k < frames; k++) {
    read(k + look);
    for (var d = -look; d <= look; d++) {
      ctx[look + d] = dbs[slot(k + d)];
    }
    cur.copyFrom(ring[slot(k)]);
    fn(k, cur, ctx);
    stft.synthesise(cur, out);
  }
  return out;
}

/// Frame [f] with gains [gM] on its mid and [gS] on its side, per bin.
void applyMidSide(StftFrame f, Float64List gM, Float64List gS) {
  for (var b = 0; b < f.lr.length; b++) {
    final mr = 0.5 * (f.lr[b] + f.rr[b]) * gM[b];
    final mi = 0.5 * (f.li[b] + f.ri[b]) * gM[b];
    final sr = 0.5 * (f.lr[b] - f.rr[b]) * gS[b];
    final si = 0.5 * (f.li[b] - f.ri[b]) * gS[b];
    f.lr[b] = mr + sr;
    f.li[b] = mi + si;
    f.rr[b] = mr - sr;
    f.ri[b] = mi - si;
  }
}

/// Per-frame dB of [a] over [b], each summed over 2 * [span] + 1 frames.
Float32List ratioDb(Float32List a, Float32List b, [int span = 2]) {
  final n = a.length;
  final out = Float32List(n);
  for (var k = 0; k < n; k++) {
    var sa = 0.0, sb = 0.0;
    for (var j = math.max(0, k - span); j <= math.min(n - 1, k + span); j++) {
      sa += a[j];
      sb += b[j];
    }
    out[k] = dbOf(sa) - dbOf(sb);
  }
  return out;
}

/// A per-frame cut (dB) held [attack] frames early and released over
/// [release] frames (offline, so a cut is in place when the sound comes).
Float32List envelopeDb(Float32List cut, int attack, double release) {
  final n = cut.length;
  final out = Float32List(n);
  final rel = math.exp(-1 / release);
  var e = 0.0;
  for (var k = 0; k < n; k++) {
    e = cut[k] > e ? cut[k] : e * rel + cut[k] * (1 - rel);
    out[k] = e;
  }
  final res = Float32List(n);
  for (var k = 0; k < n; k++) {
    var m = out[k];
    for (var j = 1; j <= attack && k + j < n; j++) {
      m = math.max(m, out[k + j] * (1 - j / (attack + 1)));
    }
    res[k] = m;
  }
  return res;
}

/// Is [hz] one of the vocal's harmonics (within 3%) where [v] says a
/// voice is heard?
bool onHarmonic(double hz, double f0, double v) {
  if (v < 0.3 || f0 <= 0) return false;
  final h = (hz / f0).roundToDouble();
  if (h < 1 || h > 64) return false;
  return (hz - h * f0).abs() < 0.03 * h * f0 + 12;
}

/// Where a cell counts as an isolated artifact ("birdie"): [d] dB over its
/// neighbours in time, [e] the same for the bins around it.
bool isBirdie(double d, double e) => d > 9 && d - e > 6;

double _median(List<double> v) => v.isEmpty ? double.nan : percentile(v, 0.5);

/// What Studio measured on the stems (for the report and the log).
class StudioReport {
  double vocalHarsh = 0, vocalAir = 0, vocalPresence = 0, vocalShimmer = 0;
  double otherHarsh = 0, otherWidth = 0, otherShimmer = 0, otherLowMid = 0;
  double bassMud = 0, hatCrest = 0, bassSide = 0;
  double vocalLowCutHz = 0, vocalGainDb = 0, residualDb = 0;
  double carveDb = 0, glueDb = 0, clarity = 0;
  double kickReplaced = 0; // share of kicks
  String kickName = '';
  double kickSemis = 0, kickLagMs = 0;
  int stemTuned = 0; // stems re-tuned
  double subHarm = 0; // sub harmonics added (dB at 70-200 Hz)
  double otherGrain = 0; // synths' valleys deepened (dB)
  double kickTok = 0, kickBoom = 0, kickRing = 0; // kick shape (dB)
  List<double> tone = const []; // tonal correction per band (dB)

  Map<String, double> toLog() => {
    'vH': vocalHarsh,
    'vAir': vocalAir,
    'vPres': vocalPresence,
    'vShim': vocalShimmer,
    'oH': otherHarsh,
    'oW': otherWidth,
    'oShim': otherShimmer,
    'oLM': otherLowMid,
    'bMud': bassMud,
    'bSide': bassSide,
    'hat': hatCrest,
    'lowCut': vocalLowCutHz,
    'vGain': vocalGainDb,
    'resid': residualDb,
    'carve': carveDb,
    'glue': glueDb,
    'clar': clarity,
    'kick': kickReplaced,
    'sTune': stemTuned.toDouble(),
    'subH': subHarm,
    'grain': otherGrain,
    'kTok': kickTok,
    'kBoom': kickBoom,
    'kRing': kickRing,
    for (var i = 0; i < tone.length; i++) 't$i': tone[i],
  };
}

/// The share of 5-16 kHz cells of [st]'s loud frames that are isolated
/// (see [isBirdie]): the stem's shimmer index (%). Off the vocal's
/// harmonics when [vocal] is given.
double shimmerIndex(Float32List x, int sr, {VocalTrack? vocal}) {
  final stft = Stft(stftSize);
  final len = x.length ~/ 2;
  final frames = stft.frameCount(len);
  final bins = stft.bins;
  final binHz = sr / stftSize;
  final h0 = (5000 / binHz).round();
  final h1 = math.min(bins - 4, (16000 / binHz).round());
  final f = StftFrame(bins);
  final ring = List.generate(5, (_) => Float32List(bins));
  final tot = Float32List(frames);
  for (var k = 0; k < frames; k++) {
    stft.analyse(x, k, f);
    final d = ring[k % 5];
    var t = 0.0;
    for (var b = 0; b < bins; b++) {
      final p = f.power(b);
      d[b] = dbOf(p);
      t += p;
    }
    tot[k] = t;
  }
  // Loud frames: within 30 dB of the stem's loud end.
  final s = Float32List.fromList(tot)..sort();
  final gate = s.isEmpty ? 0.0 : s[(s.length * 0.95).floor()] * 1e-3;
  var cells = 0, bird = 0;
  // Second pass for context (frames k-2..k+2).
  final dbAll = <Float32List>[];
  for (var k = 0; k < frames; k++) {
    stft.analyse(x, k, f);
    final d = Float32List(bins);
    for (var b = 0; b < bins; b++) {
      d[b] = dbOf(f.power(b));
    }
    dbAll.add(d);
    if (k < 4) continue;
    final kc = k - 2;
    if (tot[kc] < gate) continue;
    final c = dbAll[kc];
    final a = dbAll[kc - 2], b1 = dbAll[kc - 1];
    final d1 = dbAll[kc + 1], e1 = dbAll[kc + 2];
    final v = vocal == null
        ? 0.0
        : vocal.presence[math.min(kc, vocal.frames - 1)];
    final f0 = vocal == null ? 0.0 : vocal.f0[math.min(kc, vocal.frames - 1)];
    double dev(int b) => c[b] - (a[b] + b1[b] + d1[b] + e1[b]) / 4;
    for (var b = h0; b <= h1; b++) {
      if (c[b] < -100) continue;
      cells++;
      final dd = dev(b);
      if (dd <= 9) continue;
      var e = 0.0;
      for (final o in const [-3, -2, -1, 1, 2, 3]) {
        e += dev(b + o);
      }
      if (isBirdie(dd, e / 6) && !onHarmonic(b * binHz, f0, v)) bird++;
    }
    dbAll[kc - 2] = Float32List(0); // done with it
  }
  return cells == 0 ? 0 : 100 * bird / cells;
}

/// Long-term band power (sum over bins) of [st], mid and side.
double _band(SpectralStats st, double lo, double hi, {bool side = false}) {
  var s = 0.0;
  for (var b = st.bin(lo); b <= st.bin(hi); b++) {
    s += side ? st.ltasSide[b] : st.ltasMid[b] + st.ltasSide[b];
  }
  return s;
}

// ------------------------------------------------------------------ vocals

/// The repaired vocal stem; [track] is the guard heard on the stem.
Float32List repairVocals(
  Float32List v,
  int sr,
  CleanOptions o,
  VocalTrack track,
  StudioReport sr2,
  CleanReport r, {
  double ai = 0,
}) {
  final m = o.amount;
  final st = measureSpectrum(v, sr);
  final n = st.frames;
  double pres(int k) => track.presence[math.min(k, track.frames - 1)];
  final loud = st.loudFrames();
  // ---- measure
  final rel = ratioDb(st.pres, st.body);
  final relV = <double>[];
  for (var k = 0; k < n; k++) {
    if (loud[k] && pres(k) > 0.5) relV.add(rel[k]);
  }
  final sung = relV.length > 40;
  final harshMed = sung ? _median(relV) : StudioRef.vocalHarsh;
  final air = dbOf(_band(st, 8000, 14000)) - dbOf(_band(st, 1000, 4000));
  final presence = dbOf(_band(st, 2500, 5000)) - dbOf(_band(st, 300, 2000));
  final shimmer = shimmerIndex(v, sr, vocal: track);
  sr2
    ..vocalHarsh = harshMed
    ..vocalAir = air
    ..vocalPresence = presence
    ..vocalShimmer = shimmer;
  // ---- plan
  // Harshness: the static excess over the reference, plus the harshest
  // moments (over the stem's own 90th percentile).
  final staticH = ((harshMed - StudioRef.vocalHarsh) * 0.6).clamp(0.0, 4.0);
  final p90 = relV.isEmpty ? 0.0 : percentile(relV, 0.9);
  final harsh = Float32List(n);
  // On an AI render ([ai]), a ceiling too: a sung frame whose 2-6 kHz
  // goes past [StudioRef.vocalHarshCeiling] (where a human vocal's
  // loudest twentieth sits) is brought nearly all the way back to it, at
  // most 9 dB: the voice clearer, never piercing.
  var ceilFrames = 0;
  for (var k = 0; k < n; k++) {
    final dyn = math.max(0.0, rel[k] - (p90 + 1)) * 0.5;
    harsh[k] = math.min((staticH + dyn) * m * pres(k), 3 * m + 1);
    final over = rel[k] - StudioRef.vocalHarshCeiling;
    if (ai > 0 && over > 0 && loud[k] && pres(k) > 0.3) {
      final c = math.min(over * 0.9, 9.0) * ai * math.min(1.0, m) * pres(k);
      if (c > harsh[k]) {
        harsh[k] = c;
        ceilFrames++;
      }
    }
  }
  if (ceilFrames > 0 && relV.isNotEmpty) {
    r.notes.add(
      'Vocals: their harshest moments held under a human vocal\'s ceiling '
      '(2-6 kHz on ${(100 * ceilFrames / relV.length).toStringAsFixed(0)}% '
      'of the sung frames)',
    );
  }
  final harshDb = envelopeDb(harsh, 2, 15);
  // De-esser: 5-10 kHz over 300 Hz-3 kHz (both of the vocal itself). A
  // sung "s" is naturally 10-16 dB over the voice's body: only what
  // goes past that is eased (a lower threshold lisped the human control).
  final sib = ratioDb(st.sib, st.voc, 1);
  final thr = switch (o.strength) {
    CleanStrength.gentle => 11.0,
    CleanStrength.auto => 9.0,
    CleanStrength.strong => 7.0,
  };
  final ess = Float32List(n);
  for (var k = 0; k < n; k++) {
    ess[k] = ((sib[k] - thr) * 0.6 * math.sqrt(pres(k))).clamp(
      0.0,
      6 * math.min(1.0, m),
    );
  }
  final essDb = envelopeDb(ess, 1, 5);
  // Gate: where no voice is heard and the stem is far under its sung
  // level, it is residue (drums, the band) and goes down.
  final lvl = Float32List(n);
  for (var k = 0; k < n; k++) {
    lvl[k] = dbOf(st.total[k]);
  }
  final sungLvl = <double>[
    for (var k = 0; k < n; k++)
      if (pres(k) > 0.5 && loud[k]) lvl[k].toDouble(),
  ];
  final ref = sungLvl.isEmpty ? -30.0 : percentile(sungLvl, 0.5);
  final gate = Float32List(n);
  for (var k = 0; k < n; k++) {
    final under = ref - 18 - lvl[k];
    if (under <= 0) continue;
    final open = (1 - pres(k) / 0.35).clamp(0.0, 1.0);
    gate[k] = ((under * 0.6 + 3) * open).clamp(0.0, 14 * math.min(1.0, m));
  }
  // Opens 3 frames before the voice, holds 6 after it.
  final gateDb = Float32List(n);
  for (var k = 0; k < n; k++) {
    var g = gate[k];
    for (var j = math.max(0, k - 6); j <= math.min(n - 1, k + 3); j++) {
      g = math.min(g, gate[j]);
    }
    gateDb[k] = g;
  }
  final gateS = Float32List(n);
  var e = 0.0;
  for (var k = 0; k < n; k++) {
    e = gateDb[k] < e ? gateDb[k] : e + (gateDb[k] - e) * 0.25;
    gateS[k] = e;
  }
  // Leveling: sung frames' level (~250 ms) against their median, a third
  // of the difference, at most +2 / -3 dB.
  final level = Float32List(n);
  if (sung) {
    final cum = Float64List(n + 1);
    for (var k = 0; k < n; k++) {
      cum[k + 1] = cum[k] + st.total[k];
    }
    for (var k = 0; k < n; k++) {
      final a = math.max(0, k - 11), b = math.min(n, k + 12);
      final now = dbOf((cum[b] - cum[a]) / (b - a));
      if (now < ref - 15) continue;
      level[k] =
          ((ref - now) * 0.33 * math.min(1.0, m)).clamp(-3.0, 2.0) * pres(k);
    }
  }
  final levelS = Float32List(n);
  for (var k = 0, a = 0.0; k < n; k++) {
    a += (level[k] - a) * 0.08;
    levelS[k] = a;
  }
  // Static tone: a low cut under the voice; presence and air only when dull.
  final bins = stftSize ~/ 2 + 1;
  final binHz = sr / stftSize;
  final f0s = <double>[
    for (var k = 0; k < n; k++)
      if (pres(k) > 0.6 && track.f0[math.min(k, track.frames - 1)] > 0)
        track.f0[math.min(k, track.frames - 1)].toDouble(),
  ];
  final lowCut = f0s.length > 40
      ? (0.5 * percentile(f0s, 0.05)).clamp(50.0, 100.0)
      : 60.0;
  sr2.vocalLowCutHz = lowCut;
  final eq = Float64List(bins);
  final airLift = staticH > 0.3
      ? 0.0
      : ((StudioRef.vocalAir - 3 - air) * 0.4).clamp(0.0, 2.5) *
            math.min(1.0, m);
  final presLift = staticH > 0.3
      ? 0.0
      : ((StudioRef.vocalPresence - 3 - presence) * 0.4).clamp(0.0, 2.0) *
            math.min(1.0, m);
  for (var b = 1; b < bins; b++) {
    final f = b * binHz;
    // 4th-order Butterworth magnitude, zero phase.
    final hp = 1 / math.sqrt(1 + math.pow(lowCut / f, 8));
    eq[b] =
        ampDb(hp) +
        airLift * ramp(f, 7000, 11000) +
        presLift * ramp(f, 2000, 3000) * (1 - ramp(f, 5000, 7000));
  }
  eq[0] = -120;
  if (staticH * m >= 0.5) {
    r.notes.add(
      'Vocals: harshness eased ${(staticH * m).toStringAsFixed(1)} dB '
      '(2-6 kHz)',
    );
  }
  if (airLift >= 0.3 || presLift >= 0.3) {
    r.notes.add('Vocals: a little presence and air (they were dull)');
  }
  final shimmerAmt =
      ((shimmer - 1.2 * StudioRef.vocalShimmer) /
              (1.5 * StudioRef.vocalShimmer))
          .clamp(0.0, 1.0) *
      math.min(1.0, m);
  if (shimmerAmt > 0.05) {
    r.notes.add(
      'Vocals: AI shimmer pulled down '
      '(${shimmer.toStringAsFixed(1)}% of the top end)',
    );
  }
  // ---- apply
  final wHarsh = Float64List(bins), wEss = Float64List(bins);
  for (var b = 0; b < bins; b++) {
    final f = b * binHz;
    wHarsh[b] = ramp(f, 1200, 2400) * (1 - ramp(f, 6000, 10000));
    wEss[b] = ramp(f, 3800, 6000) * (1 - ramp(f, 11000, 15000));
  }
  final h0 = (4500 / binHz).round();
  final h1 = math.min(bins - 8, (16000 / binHz).round());
  final g = Float64List(bins);
  final dev = Float64List(bins);
  return stftPass(v, 2, (k, f, db) {
    final kp = math.max(0, math.min(k, n - 1));
    final p = pres(kp);
    final f0 = track.f0[math.min(kp, track.frames - 1)];
    final broad = levelS[kp] - gateS[kp];
    for (var b = 0; b < bins; b++) {
      g[b] = eq[b] + broad - harshDb[kp] * wHarsh[b] - essDb[kp] * wEss[b];
    }
    if (shimmerAmt > 0) {
      final c = db[2];
      for (var b = h0 - 3; b <= h1 + 3; b++) {
        dev[b] = c[b] - (db[0][b] + db[1][b] + db[3][b] + db[4][b]) / 4;
      }
      for (var b = h0; b <= h1; b++) {
        if (c[b] < -100) continue;
        final hz = b * binHz;
        if (onHarmonic(hz, f0, p)) continue;
        final d = dev[b];
        if (d > 9) {
          var ee = 0.0;
          for (final o2 in const [-3, -2, -1, 1, 2, 3]) {
            ee += dev[b + o2];
          }
          if (isBirdie(d, ee / 6)) {
            g[b] -= math.min(d - 6, 9.0) * shimmerAmt;
            continue;
          }
        }
        // A metallic ring: a narrow partial far over the bins around it,
        // in this frame and its neighbours.
        if (p > 0.3) {
          var s = 0.0;
          for (var j = b - 6; j <= b + 6; j++) {
            if (j != b) s += c[j];
          }
          final ex = c[b] - s / 12;
          if (ex > 15 && db[1][b] - c[b] > -6 && db[3][b] - c[b] > -6) {
            g[b] -= math.min((ex - 12) * 0.5, 6.0) * shimmerAmt;
          }
        }
      }
    }
    for (var b = 0; b < bins; b++) {
      g[b] = fromDb(g[b]);
    }
    applyMidSide(f, g, g);
  });
}

// ------------------------------------------------------------------ other

/// Per frame and band, the vocal stem's power in the carve bands.
class CarveBands {
  static const edges = [1000.0, 1260, 1590, 2000, 2520, 3170, 4000];
  final List<Float32List> power; // [band][frame]
  final double loud; // the vocal's loud level (power)
  const CarveBands(this.power, this.loud);

  static CarveBands of(Float32List vocal, int sr) {
    final stft = Stft(stftSize);
    final len = vocal.length ~/ 2;
    final frames = stft.frameCount(len);
    final f = StftFrame(stft.bins);
    final binHz = sr / stftSize;
    final nb = edges.length - 1;
    final p = List.generate(nb, (_) => Float32List(frames));
    final all = <double>[];
    for (var k = 0; k < frames; k++) {
      stft.analyse(vocal, k, f);
      var t = 0.0;
      for (var i = 0; i < nb; i++) {
        var s = 0.0;
        for (
          var b = (edges[i] / binHz).round();
          b < (edges[i + 1] / binHz).round();
          b++
        ) {
          s += f.midPower(b);
        }
        p[i][k] = s;
        t += s;
      }
      all.add(t);
    }
    final loud = all.isEmpty ? 0.0 : percentile(all, 0.95);
    return CarveBands(p, loud);
  }
}

/// The repaired "other" stem (synths, pads, guitars). [hardDance]: the
/// song is hard dance (its synths are held to a pro hardstyle master's
/// low mids and width).
Float32List repairOther(
  Float32List x,
  int sr,
  CleanOptions o,
  VocalTrack vocal,
  CarveBands carve,
  StudioReport sr2,
  CleanReport r, {
  bool hardDance = false,
}) {
  final m = o.amount;
  final st = measureSpectrum(x, sr);
  final n = st.frames;
  final loud = st.loudFrames();
  final rel = ratioDb(st.pres, st.body);
  final relL = <double>[
    for (var k = 0; k < n; k++)
      if (loud[k]) rel[k].toDouble(),
  ];
  final harshMed = relL.length > 40 ? _median(relL) : StudioRef.otherHarsh;
  final width =
      dbOf(_band(st, 300, 8000, side: true)) -
      dbOf(_band(st, 300, 8000) - _band(st, 300, 8000, side: true));
  final shimmer = st.birdiesHigh;
  sr2
    ..otherHarsh = harshMed
    ..otherWidth = width
    ..otherShimmer = shimmer;
  final staticH = ((harshMed - StudioRef.otherHarsh) * 0.6).clamp(0.0, 4.0);
  final p90 = relL.isEmpty ? 0.0 : percentile(relL, 0.9);
  final harsh = Float32List(n);
  for (var k = 0; k < n; k++) {
    final dyn = math.max(0.0, rel[k] - (p90 + 1)) * 0.5;
    harsh[k] = math.min((staticH + dyn) * m, 4 * m);
  }
  final harshDb = envelopeDb(harsh, 2, 15);
  if (staticH * m >= 0.5) {
    r.notes.add(
      'Synths: harshness eased ${(staticH * m).toStringAsFixed(1)} dB',
    );
  }
  final shimmerAmt =
      ((shimmer - 1.2 * StudioRef.otherShimmer) /
              (1.5 * StudioRef.otherShimmer))
          .clamp(0.0, 1.0) *
      math.min(1.0, m);
  // Hiss: a floor within 32 dB of the top's typical level.
  var floorHi = 0.0;
  for (var b = st.bin(4000); b <= st.bin(16000); b++) {
    floorHi += st.floor[b];
  }
  final hiLoud = <double>[
    for (var k = 0; k < n; k++)
      if (loud[k]) st.highs[k].toDouble(),
  ];
  final nRel = hiLoud.isEmpty
      ? -100.0
      : dbOf(floorHi) - dbOf(percentile(hiLoud, 0.5));
  var denoise = ((nRel + 32) / 12).clamp(0.0, 1.0) * 0.6 * m;
  if (denoise < 0.05) denoise = 0;
  if (shimmerAmt > 0.05 || denoise > 0) {
    r.notes.add('Synths: artifacts and hiss cleaned');
  }
  // Width: side up over 300 Hz when narrow (the mono sum is untouched);
  // the sub folded to mono. Hard dance is held to its own (wider) width,
  // further.
  final widen = hardDance
      ? ((StudioRef.otherWidthHard - width) * 0.35).clamp(0.0, 2.0) *
            math.min(1.0, m)
      : ((StudioRef.otherWidth - width) * 0.2).clamp(0.0, 1.0) *
            math.min(1.0, m);
  // Hard dance: low mids (200-500 Hz) over the pro master's by more than
  // 2 dB are eased, most of the excess (a muddy synth stem under the
  // kick's tail is the "to to to" mud).
  final lowMid = dbOf(_band(st, 200, 500)) - dbOf(_band(st, 500, 5000));
  sr2.otherLowMid = lowMid;
  final lmCut = hardDance
      ? ((lowMid - StudioRef.otherLowMidHard - 2) * 0.7).clamp(0.0, 5.0) *
            math.min(1.0, m)
      : 0.0;
  if (lmCut >= 0.5) {
    r.notes.add(
      'Synths: low-mid mud eased ${lmCut.toStringAsFixed(1)} dB (200-500 Hz)',
    );
  }
  if (widen >= 0.3) {
    r.notes.add('Synths: ${widen.toStringAsFixed(1)} dB wider over 300 Hz');
  }
  final bins = stftSize ~/ 2 + 1;
  final binHz = sr / stftSize;
  final side = Float64List(bins), wHarsh = Float64List(bins);
  final wMud = Float64List(bins);
  for (var b = 0; b < bins; b++) {
    final f = b * binHz;
    wMud[b] = lmCut * ramp(f, 140, 200) * (1 - ramp(f, 500, 700));
    side[b] =
        (1 - 0.8 * (1 - ramp(f, 100, 160))) * fromDb(widen * ramp(f, 200, 400));
    wHarsh[b] = ramp(f, 1200, 2400) * (1 - ramp(f, 6000, 10000));
  }
  // Carve: the mid ducked per band where the vocal sings and this stem
  // masks it (other over vocal - 3 dB in the band), half the excess, at
  // most [maxCarve].
  final maxCarve = switch (o.strength) {
    CleanStrength.gentle => 1.2,
    CleanStrength.auto => 2.0,
    CleanStrength.strong => 3.0,
  };
  const edges = CarveBands.edges;
  final nb = edges.length - 1;
  final bandOf = Int32List(bins)..fillRange(0, bins, -1);
  for (var i = 0; i < nb; i++) {
    for (
      var b = (edges[i] / binHz).round();
      b < (edges[i + 1] / binHz).round();
      b++
    ) {
      bandOf[b] = i;
    }
  }
  final carveState = Float64List(nb);
  final carveNow = Float64List(nb);
  var carveSum = 0.0, carveN = 0;
  final h0 = (5000 / binHz).round();
  final h1 = math.min(bins - 8, (16000 / binHz).round());
  final dn0 = (1000 / binHz).round();
  final gM = Float64List(bins), gS = Float64List(bins);
  final dev = Float64List(bins);
  final out = stftPass(x, 2, (k, f, db) {
    final kp = math.max(0, math.min(k, n - 1));
    final v = vocal.presence[math.min(kp, vocal.frames - 1)];
    // Carve amounts for this frame.
    for (var i = 0; i < nb; i++) {
      var want = 0.0;
      final vp = kp < carve.power[i].length ? carve.power[i][kp] : 0.0;
      if (v > 0.3 && vp > carve.loud * 1e-3 / nb) {
        var op = 0.0;
        for (
          var b = (edges[i] / binHz).round();
          b < (edges[i + 1] / binHz).round();
          b++
        ) {
          op += f.midPower(b);
        }
        want = ((dbOf(op) - dbOf(vp) + 3) * 0.5).clamp(0.0, maxCarve) * v;
      }
      // Fast in (a frame), out over ~90 ms.
      carveState[i] = want > carveState[i]
          ? want
          : carveState[i] + (want - carveState[i]) * 0.12;
      carveNow[i] = carveState[i];
      if (v > 0.5) {
        carveSum += carveState[i];
        carveN++;
      }
    }
    for (var b = 0; b < bins; b++) {
      var common = -harshDb[kp] * wHarsh[b] - wMud[b];
      if (denoise > 0 && b >= dn0) {
        final p = f.power(b);
        final nf = st.floor[b];
        if (p > 0 && nf > 0) {
          final w = 1 - denoise * 1.5 * nf / p;
          common += ampDb(math.max(fromDb(-9 * denoise), math.min(1.0, w)));
        }
      }
      final cv = bandOf[b] >= 0 ? carveNow[bandOf[b]] : 0.0;
      gM[b] = common - cv;
      gS[b] = common;
    }
    if (shimmerAmt > 0) {
      final c = db[2];
      for (var b = h0 - 3; b <= h1 + 3; b++) {
        dev[b] = c[b] - (db[0][b] + db[1][b] + db[3][b] + db[4][b]) / 4;
      }
      for (var b = h0; b <= h1; b++) {
        if (c[b] < -100 || dev[b] <= 9) continue;
        var ee = 0.0;
        for (final o2 in const [-3, -2, -1, 1, 2, 3]) {
          ee += dev[b + o2];
        }
        if (!isBirdie(dev[b], ee / 6)) continue;
        final cut = math.min(dev[b] - 6, 9.0) * shimmerAmt;
        gM[b] -= cut;
        gS[b] -= cut;
      }
    }
    for (var b = 0; b < bins; b++) {
      gM[b] = fromDb(gM[b]);
      gS[b] = fromDb(gS[b]) * side[b];
    }
    applyMidSide(f, gM, gS);
  });
  sr2.carveDb = carveN == 0 ? 0 : carveSum / carveN;
  if (sr2.carveDb >= 0.3) {
    r.notes.add(
      'Room for the vocal: synths ducked ${sr2.carveDb.toStringAsFixed(1)} dB '
      'in 1-4 kHz where it sings',
    );
  }
  return out;
}

// ------------------------------------------------------------------ bass

/// The repaired bass stem: mono under 120 Hz, mud eased, smear tightened.
Float32List repairBass(
  Float32List x,
  int sr,
  CleanOptions o,
  StudioReport sr2,
  CleanReport r,
) {
  final m = o.amount;
  final st = measureSpectrum(x, sr);
  final n = st.frames;
  final mud = dbOf(_band(st, 150, 400)) - dbOf(_band(st, 40, 150));
  final lowSide =
      dbOf(_band(st, 30, 120, side: true)) - dbOf(_band(st, 30, 120));
  sr2
    ..bassMud = mud
    ..bassSide = lowSide;
  final mudCut = ((mud - StudioRef.bassMud) * 0.5).clamp(0.0, 3.0) * m;
  if (mudCut >= 0.5) {
    r.notes.add('Bass: ${mudCut.toStringAsFixed(1)} dB less mud (150-400 Hz)');
  }
  if (lowSide > -20) {
    r.notes.add(
      'Bass: mono under 120 Hz (its side was ${lowSide.toStringAsFixed(0)} dB)',
    );
  }
  // Tighten: frames far under the stem's loud level (the smear between
  // notes) down a little.
  final lv = <double>[for (var k = 0; k < n; k++) dbOf(st.total[k])];
  final loudRef = percentile(lv, 0.9);
  final tight = Float32List(n);
  for (var k = 0; k < n; k++) {
    final under = loudRef - 24 - lv[k];
    if (under > 0) {
      tight[k] = (under * 0.5).clamp(0.0, 6 * math.min(1.0, m));
    }
  }
  final tightS = Float32List(n);
  for (var k = 0, e = 0.0; k < n; k++) {
    e = tight[k] < e ? tight[k] : e + (tight[k] - e) * 0.2;
    tightS[k] = e;
  }
  final bins = stftSize ~/ 2 + 1;
  final binHz = sr / stftSize;
  final eq = Float64List(bins), side = Float64List(bins);
  for (var b = 0; b < bins; b++) {
    final f = b * binHz;
    eq[b] = -mudCut * ramp(f, 120, 180) * (1 - ramp(f, 400, 600));
    side[b] = lowSide > -20 ? ramp(f, 100, 160) : 1.0;
  }
  final gM = Float64List(bins), gS = Float64List(bins);
  return stftPass(x, 0, (k, f, db) {
    final kp = math.max(0, math.min(k, n - 1));
    for (var b = 0; b < bins; b++) {
      final g = fromDb(eq[b] - tightS[kp]);
      gM[b] = g;
      gS[b] = g * side[b];
    }
    applyMidSide(f, gM, gS);
  });
}

// ------------------------------------------------------------------ drums

/// The 6-16 kHz envelope's crest (95th over 50th percentile of 10 ms RMS,
/// dB): low when hats and cymbals wash on between hits.
double hatCrest(Float32List x, int sr) {
  final hi = filterStereo(x, [
    Biquad.highpass(6000, sr),
    Biquad.highpass(6000, sr),
  ]);
  final blk = (0.01 * sr).round();
  final e = <double>[];
  for (var o = 0; o + blk <= hi.length ~/ 2; o += blk) {
    var s = 0.0;
    for (var i = o; i < o + blk; i++) {
      s += hi[2 * i] * hi[2 * i] + hi[2 * i + 1] * hi[2 * i + 1];
    }
    e.add(s / blk);
  }
  final loud = e.isEmpty ? 0.0 : percentile(e, 0.95);
  final on = [
    for (final v in e)
      if (v > loud * 1e-4) v,
  ];
  if (on.length < 100) return StudioRef.hatCrest;
  return dbOf(percentile(on, 0.95)) - dbOf(percentile(on, 0.5));
}

/// The drums stem with its transients restored per [k] (the kicks found
/// on the drums and bass) and the cymbal wash shortened.
Float32List repairDrums(
  Float32List x,
  int sr,
  CleanOptions o,
  KickStats k,
  StudioReport sr2,
  CleanReport r,
) {
  final m = o.amount;
  final n = x.length ~/ 2;
  final crest = hatCrest(x, sr);
  sr2.hatCrest = crest;
  final wash = ((StudioRef.hatCrest - crest) / 4).clamp(0.0, 1.0) * m;
  final low = (k.attackWeakness * m).clamp(0.0, 1.5);
  final high = (k.weakness * 0.7 * m + 0.2 * m).clamp(0.0, 1.5);
  final lowBand = filterStereo(x, [
    Biquad.lowpass(150, sr),
    Biquad.lowpass(150, sr),
  ]);
  final highBand = filterStereo(x, [
    Biquad.highpass(2500, sr),
    Biquad.highpass(2500, sr),
  ]);
  final hm = monoOf(highBand);
  final gh = attackDb(hm, sr, 0.5 * high, 3 * high);
  final lm = monoOf(lowBand);
  final gl = attackDb(lm, sr, 0.4 * low, 3 * low);
  // Wash: the 6 kHz-up band's decays (its fast envelope under its slow
  // one) eased, at most 4 dB.
  final washG = Float32List(n);
  if (wash > 0.05) {
    final top = filterStereo(x, [
      Biquad.highpass(6000, sr),
      Biquad.highpass(6000, sr),
    ]);
    final tm = monoOf(top);
    double c(double ms) => math.exp(-1 / (ms * sr / 1000));
    final fa = c(1), fr = c(15), sa = c(10), srl = c(120);
    var fast = 0.0, slow = 0.0, gs = 0.0;
    final sm = c(3);
    for (var i = 0; i < n; i++) {
      final v = tm[i].abs();
      fast = v > fast ? v + (fast - v) * fa : v + (fast - v) * fr;
      slow = v > slow ? v + (slow - v) * sa : v + (slow - v) * srl;
      var d = fast > 1e-7 && slow > 1e-7 ? ampDb(fast / slow) : 0.0;
      d = (d * 0.6 * wash).clamp(-4 * wash, 0.0);
      gs = d + (gs - d) * sm;
      washG[i] = gs;
    }
    r.notes.add('Drums: cymbal wash shortened (the hats were smeared)');
    // The band is split off exactly: x = (x - top) + top.
    final out = Float32List(x.length);
    for (var i = 0; i < n; i++) {
      final a = fromDb(gl[i]) - 1, h = fromDb(gh[i]) - 1;
      final w = fromDb(washG[i]) - 1;
      for (var ch = 0; ch < 2; ch++) {
        final j = 2 * i + ch;
        out[j] = x[j] + a * lowBand[j] + h * highBand[j] + w * top[j];
      }
    }
    return out;
  }
  final out = Float32List(x.length);
  for (var i = 0; i < n; i++) {
    final a = fromDb(gl[i]) - 1, h = fromDb(gh[i]) - 1;
    for (var ch = 0; ch < 2; ch++) {
      final j = 2 * i + ch;
      out[j] = x[j] + a * lowBand[j] + h * highBand[j];
    }
  }
  if (low > 0.05 || high > 0.05) {
    r.notes.add('Drums: attacks restored');
  }
  return out;
}

// ------------------------------------------------------------------ remix

/// Vocal-to-backing level in 1-4 kHz where the vocal sings (dB, median of
/// frames): how clearly the vocal stands out.
double vocalClarity(
  Float32List vocal,
  Float32List backing,
  VocalTrack track,
  int sr,
) {
  final stft = Stft(stftSize);
  final len = vocal.length ~/ 2;
  final frames = stft.frameCount(len);
  final fv = StftFrame(stft.bins), fb = StftFrame(stft.bins);
  final binHz = sr / stftSize;
  final b0 = (1000 / binHz).round(), b1 = (4000 / binHz).round();
  final out = <double>[];
  for (var k = 0; k < frames; k += 2) {
    if (track.presence[math.min(k, track.frames - 1)] < 0.6) continue;
    stft.analyse(vocal, k, fv);
    stft.analyse(backing, k, fb);
    var pv = 0.0, pb = 0.0;
    for (var b = b0; b <= b1; b++) {
      pv += fv.power(b);
      pb += fb.power(b);
    }
    out.add(dbOf(pv) - dbOf(pb));
  }
  return out.length < 20 ? double.nan : _median(out);
}

/// A gentle bus compressor (glue), in place: 1.5:1 over the song's loud
/// level less 3 dB, RMS over ~30 ms, at most [maxDb]. Returns the mean
/// gain reduction over the loud part (dB, >= 0). [also] (a part of [x])
/// gets the same gain.
double glue(Float32List x, int sr, {double maxDb = 1.5, Float32List? also}) {
  final n = x.length ~/ 2;
  final blk = (0.01 * sr).round();
  final e = <double>[];
  for (var o = 0; o + blk <= n; o += blk) {
    var s = 0.0;
    for (var i = o; i < o + blk; i++) {
      s += x[2 * i] * x[2 * i] + x[2 * i + 1] * x[2 * i + 1];
    }
    e.add(s / (2 * blk));
  }
  if (e.length < 100) return 0;
  final thr = dbOf(percentile(e, 0.9)) - 3;
  final att = math.exp(-1 / (0.03 * sr)), rel = math.exp(-1 / (0.25 * sr));
  var env = 0.0, gr = 0.0, sum = 0.0;
  var cnt = 0;
  final g = Float32List(n);
  for (var i = 0; i < n; i++) {
    final p = 0.5 * (x[2 * i] * x[2 * i] + x[2 * i + 1] * x[2 * i + 1]);
    env = p > env ? p + (env - p) * att : p + (env - p) * rel;
    final over = dbOf(env) - thr;
    final want = over > 0 ? math.min(maxDb, over * (1 - 1 / 1.5)) : 0.0;
    gr = want > gr ? want + (gr - want) * att : want + (gr - want) * rel;
    g[i] = gr;
    if (over > -6) {
      sum += gr;
      cnt++;
    }
  }
  for (var i = 0; i < n; i++) {
    final a = fromDb(-g[i]);
    x[2 * i] *= a;
    x[2 * i + 1] *= a;
    if (also != null) {
      also[2 * i] *= a;
      also[2 * i + 1] *= a;
    }
  }
  return cnt == 0 ? 0 : sum / cnt;
}

/// Side over mid (dB) of [x] (interleaved stereo at [sr]) between [lo]
/// and [hi] Hz, over the whole stem.
double sideOverMid(Float32List x, int sr, double lo, double hi) {
  final n = x.length ~/ 2;
  final m = Float32List(n), s = Float32List(n);
  for (var i = 0; i < n; i++) {
    m[i] = 0.5 * (x[2 * i] + x[2 * i + 1]);
    s[i] = 0.5 * (x[2 * i] - x[2 * i + 1]);
  }
  List<Biquad> f() => [
    Biquad.highpass(lo, sr),
    Biquad.highpass(lo, sr),
    if (hi < sr / 2 * 0.9) ...[Biquad.lowpass(hi, sr), Biquad.lowpass(hi, sr)],
  ];
  final mf = filterMono(m, f()), sf = filterMono(s, f());
  var em = 0.0, es = 0.0;
  for (var i = 0; i < n; i++) {
    em += mf[i] * mf[i];
    es += sf[i] * sf[i];
  }
  return dbOf(es) - dbOf(em);
}

/// The stereo smear of an AI render's top end: above 2 kHz its side
/// louder than its mid (out of phase: it cancels in mono, and sounds
/// phasey), rising with frequency past the stem's own width in its mids
/// (a wide part is wide all over; the smear is a codec's, at the top).
/// Per band, the side taken down to [ceilDb] over the mid where it sits
/// higher and at least 4 dB over the stem's 600 Hz-2.5 kHz width, at most
/// [maxDb]. Returns the stem (itself when nothing is off) and the most
/// taken off.
({Float32List audio, double db}) focusSmear(
  Float32List x,
  int sr, {
  double ceilDb = -1,
  double maxDb = 6,
}) {
  if (maxDb <= 0 || x.length < sr) return (audio: x, db: 0.0);
  const edges = <double>[2000, 3000, 4500, 7000, 10000, 14000, 20000];
  final base = sideOverMid(x, sr, 600, 2500);
  final cut = <double>[];
  for (var b = 0; b + 1 < edges.length; b++) {
    final sm = sideOverMid(x, sr, edges[b], edges[b + 1]);
    final c = sm > ceilDb && sm - base >= 4 ? sm - ceilDb : 0.0;
    cut.add(math.min(c, maxDb));
  }
  final most = cut.reduce(math.max);
  if (most < 0.5) return (audio: x, db: 0.0);
  final bins = stftSize ~/ 2 + 1;
  final binHz = sr / stftSize;
  final gM = Float64List(bins)..fillRange(0, bins, 1);
  final gS = Float64List(bins);
  // Per bin: the band's cut, log-interpolated between band centres,
  // eased in from 1.5 kHz.
  final centres = [
    for (var b = 0; b + 1 < edges.length; b++)
      math.sqrt(edges[b] * edges[b + 1]),
  ];
  for (var k = 0; k < bins; k++) {
    final f = math.max(1.0, k * binHz);
    double c;
    if (f <= centres.first) {
      c = cut.first * ramp(f, 1500, centres.first);
    } else if (f >= centres.last) {
      c = cut.last;
    } else {
      var i = 0;
      while (centres[i + 1] < f) {
        i++;
      }
      final t =
          math.log(f / centres[i]) / math.log(centres[i + 1] / centres[i]);
      c = cut[i] + (cut[i + 1] - cut[i]) * t;
    }
    gS[k] = fromDb(-c);
  }
  final out = stftPass(x, 0, (k, f, db) => applyMidSide(f, gM, gS));
  return (audio: out, db: most);
}

/// The vocal's harshest moments: the 95th percentile, over its loud sung
/// frames, of 2-6 kHz over 200 Hz-2 kHz (dB; [StudioRef.vocalHarshCeiling]
/// is where a human vocal's sits).
double harshPeak(Float32List v, int sr, VocalTrack t) {
  final st = measureSpectrum(v, sr);
  final loud = st.loudFrames();
  final rel = <double>[];
  for (var k = 0; k < st.frames; k++) {
    if (!loud[k] || t.presence[math.min(k, t.frames - 1)] < 0.5) continue;
    rel.add(dbOf(st.pres[k]) - dbOf(st.body[k]));
  }
  return rel.length < 40 ? double.nan : percentile(rel, 0.95);
}
