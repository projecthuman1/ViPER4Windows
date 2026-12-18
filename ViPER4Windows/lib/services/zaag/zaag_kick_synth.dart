// A zaag kick made from nothing, on any note and for any length: a sine with
// a fast pitch drop, a square three octaves up whose level follows a curve
// (hit, dip, rise, hold), a cut in the low mids and a big boost near 1 kHz,
// squared off hard, then levelled per band. No samples.
import 'dart:math' as math;
import 'dart:typed_data';

/// The sound of a synthesized zaag kick. The default is the plain hard one;
/// [screech] has the high saw tone near 1.2 kHz on top. Both were set by
/// matching the band levels of recorded long kicks, hit, body and tail.
class ZaagSynth {
  static const screech = ZaagSynth(
    dropSemis: 21.48,
    dropSec: 0.0182,
    square: 0.1,
    dip: 0.451,
    riseSec: 0.281,
    lowPass: 6000.0,
    cutHz: 90.0,
    cutDb: -12.14,
    peakHz: 982.0,
    peakDb: 9.46,
    peakQ: 7.24,
    preHz: 5000.0,
    preQ: 2.08,
    drive: 378.5,
    subDb: 4.95,
    bodyDb: -30.0,
    biteDb: -14.53,
    dirtySubDb: -40.0,
    top: 18000.0,
    moveDb: 5.0,
    edgeDb: -6.19,
    detune: 22.0,
    noise: 0.01,
  );

  /// How far the sine starts above its note, semitones, and how fast it
  /// falls there (time constant, seconds): the punch.
  final double dropSemis, dropSec;

  /// The square layer: level against the sine, and its curve: where it dips
  /// to after the hit ([dip], 0..1), and how long it takes to come up
  /// ([riseSec]).
  final double square, dip, riseSec;

  /// The low-pass both go through, Hz.
  final double lowPass;

  /// The cut in the low mids and the boost that becomes the screech.
  final double cutHz, cutDb, peakHz, peakDb, peakQ;

  /// The resonant filter before the squaring, and how hard it is squared.
  final double preHz, preQ, drive;

  /// The sub is a clean sine on the note. Over it, against that sine, dB:
  /// the squared sound's own low end ([dirtySubDb]), its body (up to
  /// 450 Hz), its edge (450 Hz to 2.5 kHz, see [edgeDb]) and its bite (over
  /// 2.5 kHz). [subDb] is how hard it all goes into the soft ceiling.
  final double subDb, bodyDb, biteDb, dirtySubDb;

  /// How far the body around 520 Hz comes up and goes down with every
  /// beat of a long kick, dB either way (the "owaa").
  final double moveDb;

  /// The edge of the sound, 450 Hz to 2.5 kHz, against the sub, dB: the
  /// growl and the screech live here.
  final double edgeDb;

  /// What makes it growl: two more voices of the sine a few cents either
  /// side ([detune], cents) and a little noise ([noise], against the sine)
  /// before the squaring, so every harmonic flickers at its own rate.
  final double detune, noise;

  /// The top end, Hz.
  final double top;

  const ZaagSynth({
    this.dropSemis = 26.68,
    this.dropSec = 0.0161,
    this.square = 0.1,
    this.dip = 0.8,
    this.riseSec = 0.05,
    this.lowPass = 6000.0,
    this.cutHz = 105.5,
    this.cutDb = -8.75,
    this.peakHz = 1209.0,
    this.peakDb = 0.62,
    this.peakQ = 6.11,
    this.preHz = 5000.0,
    this.preQ = 4.07,
    this.drive = 400.0,
    this.subDb = 3.35,
    this.bodyDb = -15.29,
    this.biteDb = -20.63,
    this.dirtySubDb = -20.82,
    this.top = 18000.0,
    this.moveDb = 5.0,
    this.edgeDb = -21.26,
    this.detune = 25.0,
    this.noise = 0.006,
  });

  /// The fields in the order of [ZaagSynth.of].
  List<double> get values => [
    dropSemis,
    dropSec,
    square,
    dip,
    riseSec,
    lowPass,
    cutHz,
    cutDb,
    peakHz,
    peakDb,
    peakQ,
    preHz,
    preQ,
    drive,
    subDb,
    bodyDb,
    biteDb,
    dirtySubDb,
    top,
    moveDb,
    edgeDb,
    detune,
    noise,
  ];

  factory ZaagSynth.of(List<double> v) => ZaagSynth(
    dropSemis: v[0],
    dropSec: v[1],
    square: v[2],
    dip: v[3],
    riseSec: v[4],
    lowPass: v[5],
    cutHz: v[6],
    cutDb: v[7],
    peakHz: v[8],
    peakDb: v[9],
    peakQ: v[10],
    preHz: v[11],
    preQ: v[12],
    drive: v[13],
    subDb: v[14],
    bodyDb: v[15],
    biteDb: v[16],
    dirtySubDb: v[17],
    top: v[18],
    moveDb: v.length > 19 ? v[19] : 4,
    edgeDb: v.length > 20 ? v[20] : -20,
    detune: v.length > 21 ? v[21] : 12,
    noise: v.length > 22 ? v[22] : 0.05,
  );
}

class _Bq {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
  _Bq.lowPass(double hz, double q, double sr) {
    final w = 2 * math.pi * math.min(hz, 0.45 * sr) / sr;
    final al = math.sin(w) / (2 * q), c = math.cos(w), a0 = 1 + al;
    b0 = (1 - c) / 2 / a0;
    b1 = (1 - c) / a0;
    b2 = b0;
    a1 = -2 * c / a0;
    a2 = (1 - al) / a0;
  }
  _Bq.highPass(double hz, double q, double sr) {
    final w = 2 * math.pi * math.min(hz, 0.45 * sr) / sr;
    final al = math.sin(w) / (2 * q), c = math.cos(w), a0 = 1 + al;
    b0 = (1 + c) / 2 / a0;
    b1 = -(1 + c) / a0;
    b2 = b0;
    a1 = -2 * c / a0;
    a2 = (1 - al) / a0;
  }
  _Bq.peak(double hz, double q, double db, double sr) {
    final w = 2 * math.pi * math.min(hz, 0.45 * sr) / sr;
    final a = math.pow(10, db / 40).toDouble();
    final al = math.sin(w) / (2 * q), c = math.cos(w), a0 = 1 + al / a;
    b0 = (1 + al * a) / a0;
    b1 = -2 * c / a0;
    b2 = (1 - al * a) / a0;
    a1 = -2 * c / a0;
    a2 = (1 - al / a) / a0;
  }
  double run(double x) {
    final y = b0 * x + z1;
    z1 = b1 * x - a1 * y + z2;
    z2 = b2 * x - a2 * y;
    return y;
  }
}

double _tanh(double x) {
  if (x > 20) return 1;
  if (x < -20) return -1;
  final e = math.exp(2 * x);
  return (e - 1) / (e + 1);
}

/// A zaag kick on [hz] (its sub's note) for [sec] seconds, stereo
/// interleaved at [sr], peak 1. [moveSec] > 0 (a beat of the song) makes
/// it say "owaa" that often ([ZaagSynth.moveDb]).
Float32List synthZaagKick({
  required double hz,
  required double sec,
  int sr = 44100,
  ZaagSynth s = const ZaagSynth(),
  double moveSec = 0,
}) {
  // (Four times the rate: squaring makes harmonics far over the top, and
  // those that fold back are heard as a wobble in a long note.)
  const over = 4;
  final osr = (sr * over).toDouble();
  final n = (sec * sr).round(), on = n * over;
  final lp = _Bq.lowPass(s.lowPass, 0.707, osr);
  // The low end is shaped by the note (tuned for F1), so every note has the
  // same weight; the screech stays where it is.
  final k = hz / 43.65;
  final cut = _Bq.peak(s.cutHz * k, 0.61, s.cutDb, osr);
  final peak = _Bq.peak(s.peakHz, s.peakQ, s.peakDb, osr);
  final pre = _Bq.lowPass(s.preHz, s.preQ, osr);
  final lo1 = _Bq.lowPass(110 * k, 0.707, osr),
      lo2 = _Bq.lowPass(110 * k, 0.707, osr);
  // (Each band through its own pair of filters: taking the low end away by
  // subtraction leaves the note itself in the body, out of step with the
  // clean sub, and the two then cancel differently on every note.)
  final up1 = _Bq.highPass(110 * k, 0.707, osr),
      up2 = _Bq.highPass(110 * k, 0.707, osr);
  final hi1 = _Bq.highPass(2500, 0.707, osr),
      hi2 = _Bq.highPass(2500, 0.707, osr);
  final md1 = _Bq.lowPass(2500, 0.707, osr),
      md2 = _Bq.lowPass(2500, 0.707, osr);
  // The body, under and over 450 Hz, each to its own level.
  final st1 = _Bq.lowPass(450, 0.707, osr), st2 = _Bq.lowPass(450, 0.707, osr);
  final mv1 = _Bq.highPass(450, 0.707, osr),
      mv2 = _Bq.highPass(450, 0.707, osr);
  // The square, three octaves over the sine, from its odd harmonics up to
  // 9 kHz (a drawn square folds back too).
  final sq = 8 * hz;
  final odd = [for (var h = 1; h * sq < 9000; h += 2) h];
  final low = Float64List(on), mid = Float64List(on), high = Float64List(on);
  final still = Float64List(on);
  // (The outer voices start out of step: it growls from the first cycle.)
  var phase = 0.0, phase2 = 0.37, phase3 = 0.71;
  // (Not quite mirrored, so the three never line up the same way twice in
  // a kick; the outer two quieter, so they never cancel the middle one.)
  final up = math.pow(2, s.detune / 1200),
      down = math.pow(2, -0.62 * s.detune / 1200);
  var seed = 0x2545f491 ^ (hz * 1000).round();
  var hiss = 0.0;
  final hissK = 1 - math.exp(-2 * math.pi * 1500 / osr);
  // The mouth of a beat, 0..1. It starts over on every beat: shut ("o")
  // for the first fifth, open ("a") by two thirds, held, then shut again
  // faster and faster so that it is closed right on the next beat.
  // (Up and down alike is one unbroken wobble, not a kick on every beat.)
  double mouth(double p) {
    if (p < 0.2) return 0;
    if (p < 0.65) {
      final u = (p - 0.2) / 0.45;
      return u * u * (3 - 2 * u);
    }
    if (p < 0.8) return 1;
    final u = (p - 0.8) / 0.2;
    return 1 - u * u;
  }

  for (var i = 0; i < on; i++) {
    final t = i / osr;
    final f = hz * math.pow(2, s.dropSemis * math.exp(-t / s.dropSec) / 12);
    phase += f / osr;
    phase2 += f * up / osr;
    phase3 += f * down / osr;
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    hiss += hissK * ((seed / 0x40000000 - 1) - hiss);
    final a =
        math.sin(2 * math.pi * phase) +
        (s.detune > 0
            ? 0.35 *
                  (math.sin(2 * math.pi * phase2) +
                      math.sin(2 * math.pi * phase3))
            : 0) +
        s.noise * 3 * hiss;
    var b = 0.0;
    final w = 2 * math.pi * sq * t;
    for (final h in odd) {
      b += math.sin(h * w) / h;
    }
    b *= 4 / math.pi;
    final level = t < 0.02
        ? 1 - (1 - s.dip) * t / 0.02
        : math.min(1.0, s.dip + (1 - s.dip) * (t - 0.02) / s.riseSec);
    var x = a + s.square * level * b;
    x = peak.run(cut.run(lp.run(x)));
    x = _tanh(s.drive * 0.05 * pre.run(x));
    final rest = up2.run(up1.run(x));
    final m = md2.run(md1.run(rest));
    low[i] = lo2.run(lo1.run(x));
    high[i] = hi2.run(hi1.run(rest));
    mid[i] = mv2.run(mv1.run(m));
    still[i] = st2.run(st1.run(m));
  }
  // Levelled per band, as a multiband compressor does to a sound this
  // steady: each band of the body comes to its own level whatever the note,
  // then a soft ceiling.
  final from = (math.min(0.1, sec / 3) * osr).round();
  double rms(Float64List x) {
    var e = 0.0;
    for (var i = from; i < on; i++) {
      e += x[i] * x[i];
    }
    return math.sqrt(e / math.max(1, on - from)) + 1e-9;
  }

  double g(double db) => math.pow(10, db / 20).toDouble();
  // (Against a full-scale sine: 0.707.)
  final gs = 0.707 * g(s.dirtySubDb) / rms(low);
  final gb = 0.707 * g(s.bodyDb) / rms(still);
  final ge = 0.707 * g(s.edgeDb) / rms(mid);
  final gt = 0.707 * g(s.biteDb) / rms(high);
  final push = g(s.subDb);
  final top1 = _Bq.lowPass(s.top, 0.707, osr),
      top2 = _Bq.lowPass(s.top, 0.707, osr);
  // The "owaa" is two places in the body that trade loudness: the "a"
  // around 520 Hz comes up as the "o" around 220 Hz goes down. Both stay
  // where they are (a resonance that glides is heard to bend like a
  // spring), and the top does not move (that is heard as a zap).
  final ga = math.tan(math.pi * 520 / osr), go = math.tan(math.pi * 220 / osr);
  const ka = 1 / 1.1, ko = 1 / 1.4;
  final a1 = 1 / (1 + ga * (ga + ka)), o1 = 1 / (1 + go * (go + ko));
  var ax = 0.0, ay = 0.0, ox = 0.0, oy = 0.0, open = 0.0;
  final y = Float64List(n);
  for (var i = 0; i < on; i++) {
    final t = i / osr;
    // The clean sub comes in with the body, not on the hit.
    final subIn = math.min(1.0, t / 0.05);
    var body = gb * still[i] + ge * mid[i];
    if (moveSec > 0) {
      if (i % 16 == 0) open = 2 * mouth((t % moveSec) / moveSec) - 1;
      var d = body - ay;
      final av = a1 * ax + ga * a1 * d;
      final aw = ay + ga * a1 * ax + ga * ga * a1 * d;
      ax = 2 * av - ax;
      ay = 2 * aw - ay;
      d = body - oy;
      final ov = o1 * ox + go * o1 * d;
      final ow = oy + go * o1 * ox + go * go * o1 * d;
      ox = 2 * ov - ox;
      oy = 2 * ow - oy;
      body +=
          (g(s.moveDb * open) - 1) * ka * av +
          (g(-0.4 * s.moveDb * open) - 1) * ko * ov;
    }
    var v =
        subIn * math.sin(2 * math.pi * hz * t) +
        gs * low[i] +
        body +
        gt * high[i];
    v = top2.run(top1.run(_tanh(push * v)));
    if (i % over == 0) y[i ~/ over] = v;
  }
  // (Width: the bite a few ms apart left and right; the sub stays centred.)
  final sideHp = _Bq.highPass(600, 0.707, sr.toDouble());
  final wide = Float64List(n);
  for (var i = 0; i < n; i++) {
    wide[i] = sideHp.run(y[i]);
  }
  final out = Float32List(2 * n);
  final d = (0.011 * sr).round(), fade = (0.012 * sr).round();
  var peakAbs = 1e-9;
  for (var i = 0; i < n; i++) {
    final side = i >= d ? 0.22 * wide[i - d] : 0.0;
    final e = i > n - fade ? (n - i) / fade : 1.0;
    final l = e * (y[i] + side), r = e * (y[i] - side);
    out[2 * i] = l;
    out[2 * i + 1] = r;
    peakAbs = math.max(peakAbs, math.max(l.abs(), r.abs()));
  }
  for (var i = 0; i < out.length; i++) {
    out[i] /= peakAbs;
  }
  return out;
}
