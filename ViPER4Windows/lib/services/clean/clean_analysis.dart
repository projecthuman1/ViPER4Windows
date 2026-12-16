// Cleanify's decisions: what the measurements say a song needs, how much,
// and where. Every amount is tied to a measured excess over a reference
// (a human-mixed song's balance), so a song that has no such problem gets
// nothing from that stage, and a section that is fine gets nothing from
// the dynamic ones (they act on what a frame has too much of).
//
// The references, from measuring three AI songs against a human-mixed
// control (2-6 kHz over 200 Hz-2 kHz; 5-10 kHz over 300 Hz-3 kHz):
// - vocal frames: the control -14.8 dB, AI -8.1 to -12.1 (hotter, harsh);
// - other frames: the control -9.1, AI -5.6 to -9.8;
// - sibilance (99th percentile in vocal frames): the control -7.3, AI -2.3
//   to -7.5;
// - kicks: 10-90% rise 23 ms and 8.9 dB crest (control), AI 31-35 ms and
//   6.1-8.4 dB.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_dsp.dart';
import 'clean_dynamics.dart';
import 'clean_pitch.dart';
import 'clean_spectral.dart';
import 'clean_vocal.dart';

enum CleanStrength { gentle, auto, strong }

enum KickPunchMode { auto, on, off }

/// Studio mode's kick on hard dance (clean_kicksynth.dart): the song's own
/// (Auto), or swapped for a synthesized clean classic or hard raw one.
enum KickStyle { auto, classic, raw }

/// The user's choices.
class CleanOptions {
  final CleanStrength strength;
  final bool fixTuning;
  final KickPunchMode kickPunch;

  /// Studio mode: the song split into stems by an AI model and each
  /// repaired on its own (when the model is there; the app's saved
  /// choice is on unless the user turned it off).
  final bool studio;

  /// Studio mode's Repetition Rebuild (clean_rebuild.dart): how far the
  /// song's repeated sounds are rebuilt from their repetitions (0: off,
  /// 1: all the way).
  final double rebuild;

  /// Studio mode's kick on hard dance (see [KickStyle]; any other music
  /// keeps its kick whatever is chosen).
  final KickStyle kickStyle;

  const CleanOptions({
    this.strength = CleanStrength.auto,
    this.fixTuning = true,
    this.kickPunch = KickPunchMode.auto,
    this.studio = false,
    this.rebuild = 0,
    this.kickStyle = KickStyle.auto,
  });

  /// How far every stage goes (Auto = 1).
  double get amount => switch (strength) {
    CleanStrength.gentle => 0.55,
    CleanStrength.auto => 1.0,
    CleanStrength.strong => 1.5,
  };

  /// The loudness a quieter song is brought up to.
  double get targetLufs => switch (strength) {
    CleanStrength.gentle => -11.5,
    CleanStrength.auto => -10.5,
    CleanStrength.strong => -9.5,
  };

  /// Studio's loudness: lower than the fast mode's. Measured on AI
  /// masters, the limiter's own distortion (its gain riding faster than
  /// 50 ms) is about 10 dB lower at -11 LUFS than at -9.5 (-47 against
  /// -37 dB on a hard-dance song): much of the crunch a loud AI song has
  /// is that last push.
  double get studioTargetLufs => switch (strength) {
    CleanStrength.gentle => -12.5,
    CleanStrength.auto => -11.5,
    CleanStrength.strong => -11.0,
  };

  /// The most the limiter may take off the loud end's peaks.
  double get maxLimitDb => switch (strength) {
    CleanStrength.gentle => 1.0,
    CleanStrength.auto => 1.5,
    CleanStrength.strong => 2.5,
  };

  /// "Strong" in the file name ("Song (Cleanify Strong).mp3"); none for
  /// Auto. Studio mode: "Studio", "Studio Strong"; with Rebuild: "Studio
  /// Rebuild", "Studio Strong Rebuild"; a kick style adds "Classic Kick"
  /// or "Raw Kick" ("Studio Strong Rebuild Classic Kick").
  String get tag {
    final s = switch (strength) {
      CleanStrength.gentle => 'Gentle',
      CleanStrength.auto => '',
      CleanStrength.strong => 'Strong',
    };
    if (!studio) return s;
    final t = s.isEmpty ? 'Studio' : 'Studio $s';
    final r = rebuild > 0 ? '$t Rebuild' : t;
    return switch (kickStyle) {
      KickStyle.auto => r,
      KickStyle.classic => '$r Classic Kick',
      KickStyle.raw => '$r Raw Kick',
    };
  }

  CleanOptions copyWith({
    CleanStrength? strength,
    bool? fixTuning,
    KickPunchMode? kickPunch,
    bool? studio,
    double? rebuild,
    KickStyle? kickStyle,
  }) => CleanOptions(
    strength: strength ?? this.strength,
    fixTuning: fixTuning ?? this.fixTuning,
    kickPunch: kickPunch ?? this.kickPunch,
    studio: studio ?? this.studio,
    rebuild: rebuild ?? this.rebuild,
    kickStyle: kickStyle ?? this.kickStyle,
  );

  Map<String, dynamic> toJson() => {
    'strength': strength.name,
    'fixTuning': fixTuning,
    'kickPunch': kickPunch.name,
    'studio': studio,
    'rebuild': rebuild,
    'kickStyle': kickStyle.name,
  };

  static CleanOptions fromJson(Object? j) {
    if (j is! Map) return const CleanOptions();
    T pick<T extends Enum>(List<T> values, Object? v, T fallback) =>
        values.firstWhere((e) => e.name == v, orElse: () => fallback);
    return CleanOptions(
      strength: pick(CleanStrength.values, j['strength'], CleanStrength.auto),
      fixTuning: j['fixTuning'] is bool ? j['fixTuning'] as bool : true,
      kickPunch: pick(KickPunchMode.values, j['kickPunch'], KickPunchMode.auto),
      studio: j['studio'] is bool ? j['studio'] as bool : true,
      rebuild: j['rebuild'] is num
          ? (j['rebuild'] as num).toDouble().clamp(0.0, 1.0)
          : 0,
      kickStyle: pick(KickStyle.values, j['kickStyle'], KickStyle.auto),
    );
  }
}

double _smoothstep(double x, double a, double b) {
  final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

/// Reference balance (dB) for vocal and other frames (see the top).
const harshRefVocal = -13.0;
const harshRefOther = -6.5;

/// Reference spectral tilt (dB per octave over 100 Hz-10 kHz, as [_tilt]
/// reads it: the human-mixed control reads -1.46 here).
const tiltRef = -1.4;

/// Per-frame dB in [a] over [b], each averaged over 2 * [span] + 1 frames.
Float32List _ratioDb(Float32List a, Float32List b, [int span = 2]) {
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

/// A cut curve (dB per frame) smoothed offline: it reaches a peak
/// [attack] frames early (so a cut is in place when the sound comes) and
/// falls back over [release] frames.
Float32List _envelope(Float32List cut, int attack, double release) {
  final n = cut.length;
  final out = Float32List(n);
  final rel = math.exp(-1 / release);
  var e = 0.0;
  for (var k = 0; k < n; k++) {
    e = cut[k] > e ? cut[k] : e * rel + cut[k] * (1 - rel);
    out[k] = e;
  }
  // Attack: the most of the next [attack] frames, ramped in.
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

/// What Cleanify found and decided (for the result card and the log).
class CleanReport {
  final notes = <String>[];
  double tuningCents = 0, tuningStrength = 0, tuningDrift = 0;
  double shiftMin = 0, shiftMax = 0;
  bool tuned = false;
  double vocalShare = 0;
  double harshVocalDb = 0, harshOtherDb = 0, essPeakDb = 0, essHot = 0;
  double tiltDbOct = 0, tiltFix = 0, subCutDb = 0, monoAmount = 0;
  double cutoffHz = 0;
  bool extended = false;
  double debirdie = 0, denoise = 0;
  double kickAttackMs = 0, kickCrestDb = 0, bpm = 0;
  bool hardDance = false;
  double sharpenLow = 0, sharpenHigh = 0, kickPunch = 0;
  double lufsIn = 0, gainDb = 0, limitDb = 0;

  /// Studio mode ran (the stems), how long the separation took (s), and
  /// what it measured and did (for the log).
  bool studio = false;
  double separateSec = 0;
  Map<String, double> studioLog = {};

  /// Mean amounts of the dynamic stages (dB), for the log.
  Map<String, double> debug = {};

  Map<String, dynamic> toJson() => {
    'notes': notes,
    'tuningCents': tuningCents,
    'tuningStrength': tuningStrength,
    'tuningDrift': tuningDrift,
    'tuned': tuned,
    'shiftMin': shiftMin,
    'shiftMax': shiftMax,
    'vocalShare': vocalShare,
    'harshVocalDb': harshVocalDb,
    'harshOtherDb': harshOtherDb,
    'essPeakDb': essPeakDb,
    'essHot': essHot,
    'tiltDbOct': tiltDbOct,
    'tiltFix': tiltFix,
    'subCutDb': subCutDb,
    'monoAmount': monoAmount,
    'cutoffHz': cutoffHz,
    'extended': extended,
    'debirdie': debirdie,
    'denoise': denoise,
    'kickAttackMs': kickAttackMs,
    'kickCrestDb': kickCrestDb,
    'bpm': bpm,
    'hardDance': hardDance,
    'sharpenLow': sharpenLow,
    'sharpenHigh': sharpenHigh,
    'kickPunch': kickPunch,
    'lufsIn': lufsIn,
    'gainDb': gainDb,
    'limitDb': limitDb,
    'debug': debug,
    'studio': studio,
    'separateSec': separateSec,
    'studioLog': studioLog,
  };

  static CleanReport fromJson(Map j) {
    double d(String k) => (j[k] as num?)?.toDouble() ?? 0;
    return CleanReport()
      ..notes.addAll([for (final n in j['notes'] as List? ?? const []) '$n'])
      ..tuningCents = d('tuningCents')
      ..tuningStrength = d('tuningStrength')
      ..tuningDrift = d('tuningDrift')
      ..tuned = j['tuned'] == true
      ..shiftMin = d('shiftMin')
      ..shiftMax = d('shiftMax')
      ..vocalShare = d('vocalShare')
      ..harshVocalDb = d('harshVocalDb')
      ..harshOtherDb = d('harshOtherDb')
      ..essPeakDb = d('essPeakDb')
      ..essHot = d('essHot')
      ..tiltDbOct = d('tiltDbOct')
      ..tiltFix = d('tiltFix')
      ..subCutDb = d('subCutDb')
      ..monoAmount = d('monoAmount')
      ..cutoffHz = d('cutoffHz')
      ..extended = j['extended'] == true
      ..debirdie = d('debirdie')
      ..denoise = d('denoise')
      ..kickAttackMs = d('kickAttackMs')
      ..kickCrestDb = d('kickCrestDb')
      ..bpm = d('bpm')
      ..hardDance = j['hardDance'] == true
      ..sharpenLow = d('sharpenLow')
      ..sharpenHigh = d('sharpenHigh')
      ..kickPunch = d('kickPunch')
      ..lufsIn = d('lufsIn')
      ..gainDb = d('gainDb')
      ..limitDb = d('limitDb')
      ..studio = j['studio'] == true
      ..separateSec = d('separateSec')
      ..studioLog = {
        for (final e in (j['studioLog'] as Map? ?? const {}).entries)
          '${e.key}': (e.value as num).toDouble(),
      };
  }
}

/// The tuning decision: the correction to apply (or null), noted in [r].
double Function(double sec)? planTuning(
  TuningCurve curve,
  CleanOptions o,
  CleanReport r,
  double seconds,
) {
  r.tuningCents = curve.globalCents;
  r.tuningStrength = curve.strength;
  r.tuningDrift = curve.drift;
  if (!o.fixTuning) return null;
  final c = tuningCorrection(curve);
  if (c == null) {
    if (curve.strength < tuningMinStrengthClean) {
      r.notes.add('Tuning: unclear (no steady notes to read), left as is');
    } else {
      r.notes.add(
        'Tuning: already at A440 '
        '(${curve.globalCents >= 0 ? '+' : ''}${curve.globalCents.toStringAsFixed(0)} cents)',
      );
    }
    return null;
  }
  var lo = double.infinity, hi = -double.infinity;
  for (var s = 0.0; s <= seconds; s += 1) {
    final v = c(s);
    lo = math.min(lo, v);
    hi = math.max(hi, v);
  }
  r.tuned = true;
  r.shiftMin = lo;
  r.shiftMax = hi;
  String cents(double v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(0)}';
  r.notes.add(
    (hi - lo) < 1
        ? 'Tuning: moved ${cents(lo)} cents to A440'
        : 'Tuning: moved ${cents(lo)} to ${cents(hi)} cents to A440 '
              '(it drifted ${curve.drift.toStringAsFixed(0)} cents)',
  );
  return c;
}

/// The 1/3-octave long-term spectrum's slope over 100 Hz-10 kHz (dB/oct).
double _tilt(SpectralStats st) {
  var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
  var k = 0;
  for (var f = 100.0; f <= 10000; f *= math.pow(2, 1 / 3)) {
    // The band's power (a sum over its bins, not their mean).
    final lo = f / math.pow(2, 1 / 6), hi = f * math.pow(2, 1 / 6);
    final y = dbOf(st.ltasBand(lo, hi) * (st.bin(hi) - st.bin(lo) + 1));
    final x = math.log(f) / math.ln2;
    sx += x;
    sy += y;
    sxx += x * x;
    sxy += x * y;
    k++;
  }
  return (k * sxy - sx * sy) / (k * sxx - sx * sx);
}

/// Where the top of the spectrum ends, and whether it ends at a wall (a
/// codec's low-pass) rather than rolling off.
({double hz, bool wall}) _cutoff(SpectralStats st) {
  final ref = dbOf(st.ltasBand(2000, 5000));
  final top = st.bin(21000);
  var cut = 0;
  for (var b = st.bin(1000); b < top; b++) {
    var s = 0.0;
    for (var j = b - 2; j <= b + 2; j++) {
      s += st.ltasMid[j] + st.ltasSide[j];
    }
    if (dbOf(s / 5) >= ref - 35) cut = b;
  }
  final hz = cut * st.binHz;
  if (hz > 20000) return (hz: hz, wall: false);
  final below = dbOf(st.ltasBand(hz - 1500, hz - 500));
  final above = dbOf(st.ltasBand(hz + 500, math.min(hz + 1500, 23500)));
  return (hz: hz, wall: above < below - 15);
}

/// The spectral stage's plan (see clean_spectral.dart).
SpectralPlan planSpectrum(
  SpectralStats st,
  VocalTrack vocal,
  CleanOptions o,
  CleanReport r, {
  List<int> kicks = const [],
  bool hardDance = false,
}) {
  final m = o.amount;
  final n = st.frames;
  final loud = st.loudFrames();
  double v(int k) => vocal.presence[math.min(k, vocal.frames - 1)];
  r.vocalShare = vocal.share(0, vocal.frames);

  // ---- harshness
  final rel = _ratioDb(st.pres, st.body);
  final relV = <double>[], relO = <double>[], relL = <double>[];
  for (var k = 0; k < n; k++) {
    if (!loud[k]) continue;
    relL.add(rel[k]);
    if (v(k) > 0.5) relV.add(rel[k]);
    if (v(k) < 0.2) relO.add(rel[k]);
  }
  // The vocal balance counts once the guard hears a voice in at least
  // 10% of the loud frames (a few stray frames are no vocal part).
  final medV = relV.length > math.max(50, 0.1 * relL.length)
      ? percentile(relV, 0.5)
      : harshRefVocal;
  final medO = relO.length > 50 ? percentile(relO, 0.5) : harshRefOther;
  final staticV = ((medV - harshRefVocal) * 0.6).clamp(0.0, 3.5);
  final staticO = ((medO - harshRefOther) * 0.5).clamp(0.0, 2.5);
  final p90 = relL.isEmpty ? 0.0 : percentile(relL, 0.9);
  final maxCut = 3 * m + 1;
  final harsh = Float32List(n);
  for (var k = 0; k < n; k++) {
    final dyn = math.max(0.0, rel[k] - (p90 + 1)) * 0.5;
    final c = m * (v(k) * staticV + (1 - v(k)) * staticO + dyn);
    harsh[k] = math.min(c, maxCut);
  }
  final harshDb = _envelope(harsh, 2, 15);
  // Each kick's first ~20 ms keeps most of its 2-6 kHz (its click): the
  // cut dips there, so the cleaning never dulls the attack.
  for (final o0 in kicks) {
    final k0 = (o0 / stftHop).round();
    for (var k = k0; k <= k0 + 1 && k < n; k++) {
      if (k >= 0) harshDb[k] *= 0.3;
    }
  }
  r.harshVocalDb = staticV * m;
  r.harshOtherDb = staticO * m;
  if (staticV * m >= 0.5 || staticO * m >= 0.5) {
    r.notes.add(
      'Harshness: 2-6 kHz eased ${(staticV * m).toStringAsFixed(1)} dB '
      'under vocals, ${(staticO * m).toStringAsFixed(1)} dB elsewhere',
    );
  }

  // ---- de-esser (vocal frames, mid only)
  // 5-10 kHz over the body (+-1 frame: an ess is short).
  final sibRel = _ratioDb(st.sib, st.voc, 1);
  final thr = switch (o.strength) {
    CleanStrength.gentle => -5.0,
    CleanStrength.auto => -6.0,
    CleanStrength.strong => -7.5,
  };
  // How deep: with the vocal's own brightness. A vocal measured over
  // the reference balance (the AI vocals: 2-6 kHz 3-7 dB hot) gets the full
  // de-esser; a well-balanced one (a human mix) only a third of it, on
  // its biggest bursts.
  final hot = (0.3 + 0.7 * staticV / 2).clamp(0.3, 1.0);
  r.essHot = hot;
  final ess = Float32List(n);
  for (var k = 0; k < n; k++) {
    final e = (sibRel[k] - thr) * 0.7 * hot * math.sqrt(v(k));
    ess[k] = e.clamp(0.0, 8 * math.min(1.0, m));
  }
  final essDb = _envelope(ess, 1, 5);
  // A kick's click is no ess either.
  for (final o0 in kicks) {
    final k0 = (o0 / stftHop).round();
    for (var k = k0; k <= k0 + 1 && k < n; k++) {
      if (k >= 0) essDb[k] *= 0.3;
    }
  }
  final essSorted = [
    for (var k = 0; k < n; k++)
      if (essDb[k] > 0.05) essDb[k].toDouble(),
  ];
  r.essPeakDb = essSorted.isEmpty ? 0 : percentile(essSorted, 0.95);
  if (r.essPeakDb >= 1) {
    r.notes.add(
      'De-esser: sibilance eased up to ${r.essPeakDb.toStringAsFixed(1)} dB',
    );
  }

  // ---- multiband: mids and highs over their own 3 s level
  Float32List mb(Float32List p, double maxDb) {
    final cum = Float64List(n + 1);
    for (var k = 0; k < n; k++) {
      cum[k + 1] = cum[k] + p[k];
    }
    final span = (1.5 * st.sr / stftHop).round();
    final out = Float32List(n);
    for (var k = 0; k < n; k++) {
      final a = math.max(0, k - span), b = math.min(n, k + span + 1);
      final ref = (cum[b] - cum[a]) / (b - a);
      // The band over ~100 ms (single hits don't count) against its 3 s
      // level.
      final a2 = math.max(0, k - 4), b2 = math.min(n, k + 5);
      final now = (cum[b2] - cum[a2]) / (b2 - a2);
      final ex = dbOf(now) - dbOf(ref) - 5;
      out[k] = (ex * (1 - 1 / 1.5) * m).clamp(0.0, maxDb);
    }
    return _envelope(out, 1, 20);
  }

  final mbMid = mb(st.mids, 2 * math.min(1.0, m));
  final mbHigh = mb(st.highs, 2 * m);
  double meanOf(Float32List c, bool Function(int k) take) {
    var s = 0.0, k2 = 0;
    for (var k = 0; k < n; k++) {
      if (!loud[k] || !take(k)) continue;
      s += c[k];
      k2++;
    }
    return k2 == 0 ? 0 : s / k2;
  }

  r.debug = {
    'harshV': meanOf(harshDb, (k) => v(k) > 0.5),
    'harshO': meanOf(harshDb, (k) => v(k) < 0.2),
    'mbHigh': meanOf(mbHigh, (_) => true),
    'mbMid': meanOf(mbMid, (_) => true),
    'ess': meanOf(essDb, (k) => v(k) > 0.5),
    'birdHi': st.birdiesHigh,
    'birdMid': st.birdiesMid,
  };

  // ---- tone
  final bins = stftSize ~/ 2 + 1;
  final eq = Float32List(bins);
  final tilt = _tilt(st);
  r.tiltDbOct = tilt;
  final err = tilt - tiltRef;
  if (err.abs() > 0.4) {
    final corr = -(err - 0.4 * err.sign) * 0.5 * m;
    r.tiltFix = corr;
    final cap = 2.5 * math.min(1.0, m);
    for (var b = 1; b < bins; b++) {
      final f = (b * st.binHz).clamp(80.0, 14000.0);
      eq[b] = (corr * math.log(f / 1000) / math.ln2).clamp(-cap, cap);
    }
    r.notes.add(
      'Tone: ${corr < 0 ? 'darkened' : 'brightened'} by '
      '${corr.abs().toStringAsFixed(2)} dB/octave '
      '(it was ${tilt.toStringAsFixed(1)} dB/octave)',
    );
  }
  final sub = dbOf(st.ltasBand(35, 70)) - dbOf(st.ltasBand(800, 1250));
  // Hard dance and trap live on their sub: only a sub far over the mids
  // is eased, and never on hard dance (the kick is the sub there).
  if (sub > 13 && !hardDance) {
    final cut = math.min((sub - 13) * 0.5, 1.5) * m;
    r.subCutDb = cut;
    for (var b = 1; b < bins; b++) {
      final f = b * st.binHz;
      eq[b] -= cut * (1 - _ramp(f, 60, 120));
    }
    r.notes.add('Sub: ${cut.toStringAsFixed(1)} dB less boom');
  }
  final lowSide =
      dbOf(st.ltasBand(30, 120, side: true)) -
      dbOf(st.ltasBand(30, 120, both: false));
  final mono = _smoothstep(lowSide, -15, -8) * math.min(1.0, m);
  r.monoAmount = mono;
  final side = Float32List(bins)..fillRange(0, bins, 1);
  if (mono > 0.02) {
    for (var b = 0; b < bins; b++) {
      side[b] = 1 - mono * 0.9 * (1 - _ramp(b * st.binHz, 100, 200));
    }
    r.notes.add(
      'Low end: the sub folded to mono (it was wide: side '
      '${lowSide.toStringAsFixed(0)} dB)',
    );
  }

  // ---- bandwidth
  final top = _cutoff(st);
  r.cutoffHz = top.hz;
  var bweFrom = 0;
  var bweDb = -60.0;
  if (top.wall && top.hz < 17500 && top.hz > 9000 && m >= 0.9) {
    bweFrom = st.bin(top.hz);
    bweDb = m > 1.2 ? -13 : -16;
    r.extended = true;
    r.notes.add(
      'Top end: the spectrum stopped at ${(top.hz / 1000).toStringAsFixed(1)} '
      'kHz (lossy file); extended quietly',
    );
  }

  // ---- de-artifact
  final birdEx = st.birdiesHigh - st.birdiesMid;
  final debirdie = ((birdEx - 0.6) / 1.2).clamp(0.0, 1.0) * math.min(1.0, m);
  r.debirdie = debirdie;
  if (debirdie > 0.05) {
    r.notes.add(
      'Artifacts: high-end chirps pulled down '
      '(${st.birdiesHigh.toStringAsFixed(1)}% of the top, music has '
      '${st.birdiesMid.toStringAsFixed(1)}%)',
    );
  }
  var floorHi = 0.0;
  for (var b = st.bin(4000); b <= st.bin(16000); b++) {
    floorHi += st.floor[b];
  }
  final hiLoud = [
    for (var k = 0; k < n; k++)
      if (loud[k]) st.highs[k].toDouble(),
  ];
  // Window power to per-frame band power: both are sums over the same
  // bins, so they compare directly.
  final nRel = hiLoud.isEmpty
      ? -100.0
      : dbOf(floorHi) - dbOf(percentile(hiLoud, 0.5));
  // A floor within 32 dB of the top's typical level is a hiss to gate.
  var denoise = ((nRel + 32) / 12).clamp(0.0, 1.0) * 0.6 * m;
  if (denoise < 0.05) denoise = 0;
  r.denoise = denoise;
  if (denoise > 0.05) {
    r.notes.add('Noise: a hiss floor gated gently');
  }
  return SpectralPlan(
    harshDb: harshDb,
    essDb: essDb,
    mbMidDb: mbMid,
    mbHighDb: mbHigh,
    eqDb: eq,
    sideGain: side,
    debirdie: debirdie,
    denoise: denoise,
    bweFrom: bweFrom,
    bweDb: bweDb,
  );
}

double _ramp(double f, double a, double b) {
  if (f <= a) return 0;
  if (f >= b) return 1;
  final t = math.log(f / a) / math.log(b / a);
  return t * t * (3 - 2 * t);
}

/// The transient stage's plan.
SharpenPlan planSharpen(KickStats k, CleanOptions o, CleanReport r) {
  final m = o.amount;
  final w = k.weakness;
  r.kickAttackMs = k.attackMs;
  r.kickCrestDb = k.crestDb;
  r.bpm = k.bpm;
  r.hardDance = k.hardDance;
  final low = (k.attackWeakness * m).clamp(0.0, 1.5);
  final high = (w * 0.7 * m).clamp(0.0, 1.5);
  final punch = switch (o.kickPunch) {
    KickPunchMode.off => 0.0,
    KickPunchMode.on => m,
    KickPunchMode.auto =>
      k.hardDance && k.crestWeakness > 0.3 ? k.crestWeakness * m : 0.0,
  };
  r.sharpenLow = low;
  r.sharpenHigh = high;
  r.kickPunch = punch;
  if (low > 0.05 || high > 0.05) {
    r.notes.add(
      'Transients: attacks restored (kicks rose in '
      '${k.attackMs.toStringAsFixed(0)} ms at '
      '${k.crestDb.toStringAsFixed(1)} dB crest)',
    );
  }
  if (punch > 0.05) {
    r.notes.add(
      'Kick punch: ${k.onsets.length} kicks reinforced'
      '${k.hardDance ? ' (hard dance at ${k.bpm.round()} BPM)' : ''}',
    );
  }
  return SharpenPlan(
    low: low,
    high: high,
    kickPunch: punch,
    kicks: k.onsets,
    rises: k.rises,
  );
}
