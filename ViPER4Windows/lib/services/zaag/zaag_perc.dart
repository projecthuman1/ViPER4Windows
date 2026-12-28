// Zaagify percussion. Two kinds of layer:
// - the latin layer: the dembow snare between the kicks (16th steps 3, 6,
//   11 and 14 of every kick bar, the reggaeton "tsk..tsk....tsk..tsk"), and
//   with [Percussion.full] a rim, a shaker and 808-conga fills;
// - the drum kits ([Percussion.hardstyle], [Percussion.uptempo],
//   [Percussion.frenchcore], [Percussion.hardcore], [Percussion.tekk]):
//   claps or snares on 2 and 4 with the kicks, off-beat hats or a ride (16th
//   hats in the tekk kit), a crash where a drop comes in and on its
//   phrases, a short fill at a phrase's end and a snare roll up each build;
//   [Percussion.industrial] instead has an anvil that answers 2 and 4 half a
//   beat later, a hiss, clinks and steam: never metal on the kicks' metal.
//   (As the kit of its style it leaves anvil and clinks out of a drop whose
//   kicks ring themselves, see [PercPart.kicksRing].)
//
// Synthesis: drum-machine voices made from seeded noise, sines and square
// oscillator banks, so every render sounds the same and nothing has to ship
// as samples; the studio and metal kits play recorded drums instead (Big
// Rusty Drums, CC0, see [liveDrum]).
// Planning: [planPerc] lays the hits on each kick part's kick grid AFTER the
// kicks are final (it reads them, never moves them), from its own dice.
// Rendering: renderZaag builds a perc track from [PercHit]s (see
// [percKit]) and mixes it under the kicks after their level match, so the
// kick level, its rules and every existing mix stay as they are.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/zaag/zaag_kick_industrial.dart'
    show kMetalHz;
import 'package:viper4windows/services/zaag/zaag_render.dart';

/// The sounds of the percussion layer: the latin layer's ([snare] .. [conga],
/// see [latin]) and the drum kits' ([clap] .. [steam]).
enum PercVoice {
  snare,
  rim,
  shaker,
  conga,
  clap,
  closedHat,
  openHat,
  ride,
  crash,
  snare909,
  hiss,
  clink,
  anvil,
  steam;

  /// One of the latin layer's voices (kept clear of the kicks, see
  /// [planPerc]).
  bool get latin => index <= conga.index;

  /// Struck metal with a pitch.
  bool get struck => this == clink || this == anvil;

  /// A kit's backbeat voices (claps, snares: their fills and rolls too).
  bool get backbeat => this == clap || this == snare909;

  /// A kit's hats and ride.
  bool get hat =>
      this == closedHat || this == openHat || this == ride || this == hiss;

  /// A kit's voices that play on the kicks: not ducked under them (see
  /// renderZaag).
  bool get withKicks => backbeat || this == crash || this == steam;

  /// The longest a hit of this voice rings, seconds (the next hit of its
  /// voice chokes it sooner, see [chokes]).
  double get maxRing => switch (this) {
    clap => 0.3,
    closedHat => 0.08,
    openHat => 0.3,
    ride => 0.8,
    crash => 2.0,
    snare909 => 0.3,
    hiss => 0.12,
    clink => 0.16,
    anvil => 0.5,
    steam => 1.4,
    _ => 0.25,
  };

  /// Whether a hit of [next] cuts this voice's ring short: its own voice,
  /// and the hats each other (one hi-hat, open or closed).
  bool chokes(PercVoice next) =>
      next == this || ({this, next}.containsAll(const [closedHat, openHat]));
}

/// One percussion hit.
class PercHit {
  final double t; // seconds

  /// Level against a plain snare hit (1 = the snare in a bar with kicks).
  final double gain;
  final PercVoice voice;

  /// Round-robin variant (0 or 1): two takes of the same sound, so a
  /// repeating cell doesn't sound like a machine gun.
  final int variant;

  /// The recorded drum this hit plays (`<drum>_<layer>`, see [liveDrum];
  /// the studio and metal kits), or null: [voice] synthesised.
  final String? recording;

  /// The tuned part's pitch: the snare's body, the conga's note.
  final double pitchHz;

  /// Whether struck metal ([PercVoice.struck]) stays at one pitch in every song
  /// and both its takes, as the metal of the kicks it plays with does (else it
  /// goes with the key).
  final bool steady;

  /// Seconds the hit may ring (choked at the next hit of its voice).
  final double maxLen;
  const PercHit(
    this.t,
    this.gain,
    this.voice, {
    this.variant = 0,
    this.recording,
    this.pitchHz = 0,
    this.steady = false,
    this.maxLen = 0.25,
  });

  PercHit copyWith({double? gain, int? variant, double? maxLen}) => PercHit(
    t,
    gain ?? this.gain,
    voice,
    variant: variant ?? this.variant,
    recording: recording,
    pitchHz: pitchHz,
    steady: steady,
    maxLen: maxLen ?? this.maxLen,
  );
}

/// The take's percussion choices for one kick part (the randomizer draws
/// them per take; take 0 and Randomize off play [standard]).
class PercScript {
  /// Bars before the first drop where the snare enters on its own (0, 4 or
  /// 8; the bar before the build stays silent, see [planPerc]).
  final int introBars;

  /// Bars of snare at the end of the break before this drop (0, 1 or 2).
  final int breakTease;

  /// With [Percussion.full]: whether the rim, shaker and conga fills play.
  /// (Off, a full part plays the dembow snare alone.)
  final bool extras;
  const PercScript({
    this.introBars = 4,
    this.breakTease = 0,
    this.extras = true,
  });

  /// What take 0 plays: a 4-bar snare intro, no teases, every extra.
  static const standard = PercScript();

  bool get isStandard =>
      introBars == standard.introBars &&
      breakTease == standard.breakTease &&
      extras == standard.extras;

  /// Canonical text: the fields that differ from [standard], by name
  /// ('' when [isStandard]).
  String get key => [
    if (breakTease != standard.breakTease) 'breakTease=$breakTease',
    if (extras != standard.extras) 'extras=$extras',
    if (introBars != standard.introBars) 'introBars=$introBars',
  ].join(' ');

  /// A take's draw: [u] gives a fresh 0 <= u < 1 per call. Intro 0/4/8 bars
  /// (20/45/35 %), a 1- or 2-bar break tease (25 % each), extras 75 %.
  factory PercScript.draw(double Function() u) {
    final i = u();
    final t = u();
    return PercScript(
      introBars: i < 0.2 ? 0 : (i < 0.65 ? 4 : 8),
      breakTease: t < 0.5 ? 0 : (t < 0.75 ? 1 : 2),
      extras: u() < 0.75,
    );
  }
}

// ------------------------------------------------------------- synthesis

/// Peak of a plain snare hit as synthesised (about -6 dBFS). The render
/// sets the layer's level against the kicks, so this only keeps every
/// variant at the same level.
const kPercPeak = 0.5;

/// Second-order filter (RBJ cookbook), mono, run sample by sample.
class _Bq {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0;

  void _set(
    double nb0,
    double nb1,
    double nb2,
    double a0,
    double na1,
    double na2,
  ) {
    b0 = nb0 / a0;
    b1 = nb1 / a0;
    b2 = nb2 / a0;
    a1 = na1 / a0;
    a2 = na2 / a0;
  }

  static double _w(double f, int sr) =>
      2 * math.pi * math.min(f, 0.45 * sr) / sr;

  _Bq.highpass(double f, double q, int sr) {
    final w = _w(f, sr), c = math.cos(w), al = math.sin(w) / (2 * q);
    _set((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + al, -2 * c, 1 - al);
  }

  _Bq.lowpass(double f, double q, int sr) {
    final w = _w(f, sr), c = math.cos(w), al = math.sin(w) / (2 * q);
    _set((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al);
  }

  /// Band-pass with 0 dB at the centre.
  _Bq.bandpass(double f, double q, int sr) {
    final w = _w(f, sr), c = math.cos(w), al = math.sin(w) / (2 * q);
    _set(al, 0, -al, 1 + al, -2 * c, 1 - al);
  }

  /// High shelf: [db] above [f] (shelf slope 1).
  _Bq.highShelf(double f, double db, int sr) {
    final amp = math.pow(10, db / 40).toDouble();
    final w = _w(f, sr), c = math.cos(w);
    final al = math.sin(w) / 2 * math.sqrt2;
    final sq = 2 * math.sqrt(amp) * al;
    _set(
      amp * ((amp + 1) + (amp - 1) * c + sq),
      -2 * amp * ((amp - 1) + (amp + 1) * c),
      amp * ((amp + 1) + (amp - 1) * c - sq),
      (amp + 1) - (amp - 1) * c + sq,
      2 * ((amp - 1) - (amp + 1) * c),
      (amp + 1) - (amp - 1) * c - sq,
    );
  }

  double run(double x) {
    final y = b0 * x + b1 * _x1 + b2 * _x2 - a1 * _y1 - a2 * _y2;
    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    _y1 = y;
    return y;
  }
}

/// Seeded white noise in [-1, 1) (the same LCG as the planner's dice), so
/// every render of a voice is the same.
class _Noise {
  int _s;
  _Noise(int seed) : _s = seed & 0x7fffffff;
  double next() {
    _s = (_s * 1103515245 + 12345) & 0x7fffffff;
    return ((_s >> 8) & 0xffff) / 32768.0 - 1;
  }
}

/// [n] samples of [seed]'s noise through [chain], after 10 ms of the same
/// noise to settle the filters (no start-up thump).
Float64List _filteredNoise(int n, int seed, List<_Bq> chain, int sr) {
  final src = _Noise(seed);
  final out = Float64List(n);
  final warm = (0.01 * sr).round();
  for (var i = -warm; i < n; i++) {
    var v = src.next();
    for (final f in chain) {
      v = f.run(v);
    }
    if (i >= 0) out[i] = v;
  }
  return out;
}

/// Raised-cosine fade 0 -> 1 over [len] samples.
double _rise(int i, int len) =>
    i >= len ? 1 : 0.5 - 0.5 * math.cos(math.pi * i / len);

/// A level in dB that falls linearly in dB (an exponential decay) by
/// [db] per [ms] milliseconds after [from] seconds.
double _decay(double t, double from, double db, double ms) => t <= from
    ? 1
    : math.pow(10, -db * (t - from) / (ms / 1000) / 20).toDouble();

/// Removes DC (a 20 Hz one-pole high-pass), fades the last [fadeMs] out
/// (no click at the end) and returns interleaved stereo (the same in both
/// channels), scaled by [scale].
Float32List _finish(Float64List x, int sr, double fadeMs, double scale) {
  final n = x.length;
  final a = math.exp(-2 * math.pi * 20 / sr);
  var px = 0.0, py = 0.0;
  for (var i = 0; i < n; i++) {
    final y = x[i] - px + a * py;
    px = x[i];
    py = y;
    x[i] = y;
  }
  final f = math.max(1, (fadeMs / 1000 * sr).round());
  for (var i = math.max(0, n - f); i < n; i++) {
    x[i] *= 0.5 + 0.5 * math.cos(math.pi * (i - (n - f)) / f);
  }
  final out = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    out[2 * i] = out[2 * i + 1] = (x[i] * scale).toDouble();
  }
  return out;
}

double _peak(Float64List x) => x.fold(0.0, (m, v) => math.max(m, v.abs()));

double _rms(Float64List x, int from, int to) {
  var s = 0.0;
  final b = math.min(to, x.length);
  for (var i = from; i < b; i++) {
    s += x[i] * x[i];
  }
  return b > from ? math.sqrt(s / (b - from)) : 0;
}

/// The dembow snare/clap ("tsk"): band-passed noise (loudest around 1.6-2
/// kHz, low-cut at 500 Hz, shelved down from 6 kHz) over a short body tone at
/// [pitchHz] (8 dB under the noise, falling to 20 dB under in 40 ms).
/// Attack 1.5 ms, 15 ms hold, then -6 dB at 45 ms and -12 dB at 80 ms,
/// gated with a fade by 130 ms. [variant] 0 and 1 are the round-robin
/// pair: another noise and a 1.5 dB brighter or darker top. Peak at
/// [kPercPeak].
Float32List dembowSnare(int variant, {double pitchHz = 195, int sr = 44100}) {
  final n = (0.13 * sr).round();
  final tilt = variant.isEven ? -0.75 : 0.75;
  // (White noise gains 1 dB per third-octave going up: a band-pass at
  // 1.4 kHz puts the hit's loudest third-octave at 1.6-2 kHz, as measured.)
  final noise = _filteredNoise(n, 0x5A3E + 7919 * variant, [
    _Bq.highpass(500, 0.707, sr),
    _Bq.bandpass(1400, 0.7, sr),
    _Bq.highShelf(6000, -7, sr),
    _Bq.highShelf(2500, tilt, sr),
  ], sr);
  final att = (0.0015 * sr).round();
  // The body sits 8 dB under the noise's level while it holds.
  final hold = _rms(noise, att, (0.0165 * sr).round());
  final bodyAmp = hold * math.sqrt2 * math.pow(10, -8 / 20);
  final x = Float64List(n);
  var ph = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    final r = _rise(i, att);
    // -6 dB from the end of the hold (16.5 ms) to 45 ms, then 6 dB per
    // 35 ms (-12 dB at 80 ms) on to the gate.
    final env =
        r *
        (t < 0.045
            ? _decay(t, 0.0165, 6, 28.5)
            : 0.5 * _decay(t, 0.045, 6, 35));
    final bodyEnv = r * _decay(t, 0.0015, 12, 40);
    x[i] = noise[i] * env + bodyAmp * bodyEnv * math.sin(ph);
    ph += 2 * math.pi * pitchHz / sr;
  }
  return _finish(x, sr, 20, kPercPeak / _peak(x));
}

/// The level every other voice is matched to: a plain snare's RMS over its
/// first 40 ms (see [_matched]).
final _hitRms = () {
  final s = dembowSnare(0);
  var p = 0.0;
  final n = (0.04 * 44100).round();
  for (var i = 0; i < n; i++) {
    p += s[2 * i] * s[2 * i];
  }
  return math.sqrt(p / n);
}();

/// [x] finished (see [_finish]) at the snare's hit loudness (RMS over the
/// first 40 ms), so a voice's [PercHit.gain] reads against the snare.
Float32List _matched(Float64List x, int sr, double fadeMs) {
  final r = _rms(x, 0, (0.04 * sr).round());
  return _finish(x, sr, fadeMs, r > 0 ? _hitRms / r : 0);
}

/// An 808-style rim / clave: a short click, a 1.85 kHz tone and a 480 Hz
/// knock under it (9 dB down), gone in about 25 ms. [variant] 1 sits a
/// touch higher.
Float32List rim(int variant, {int sr = 44100}) {
  final n = (0.045 * sr).round();
  final f1 = variant.isEven ? 1850.0 : 1900.0;
  final click = _filteredNoise((0.002 * sr).round(), 0x2B1 + variant, [
    _Bq.highpass(2000, 0.707, sr),
  ], sr);
  final x = Float64List(n);
  final att = math.max(1, (0.0003 * sr).round());
  final knock = math.pow(10, -9 / 20).toDouble();
  final clickAmp = math.pow(10, -6 / 20).toDouble();
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    final r = _rise(i, att);
    var v =
        math.exp(-t / 0.006) * math.sin(2 * math.pi * f1 * t) +
        knock * math.exp(-t / 0.004) * math.sin(2 * math.pi * 480 * t);
    if (i < click.length) {
      v += clickAmp * click[i] * (1 - i / click.length);
    }
    x[i] = r * v;
  }
  return _matched(x, sr, 5);
}

/// A shaker (PhISEM-style): bead collisions fired at random, more of them
/// while the shake carries energy (a soft accent: up over 15 ms, gone by
/// 60 ms), each a tiny noise grain, high-passed at 5 kHz and softened
/// over 11 kHz. [variant] shakes another set of beads.
Float32List shaker(int variant, {int sr = 44100}) {
  final n = (0.07 * sr).round();
  final dice = _Noise(0x5A4E + 104729 * variant);
  final grainDecay = math.exp(-1 / (0.0004 * sr));
  final x = Float64List(n);
  var level = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    final energy = t < 0.015
        ? math.pow(math.sin(math.pi / 2 * t / 0.015), 2).toDouble()
        : math.pow(math.max(0.0, 1 - (t - 0.015) / 0.045), 2).toDouble();
    level *= grainDecay;
    // About 3000 collisions a second at the top of the shake.
    if ((dice.next() + 1) / 2 < 3000 / sr * energy) {
      level += 0.5 + 0.25 * (dice.next() + 1);
    }
    x[i] = level * dice.next();
  }
  final hp1 = _Bq.highpass(5000, 0.707, sr),
      hp2 = _Bq.highpass(5000, 0.707, sr);
  final lp = _Bq.lowpass(11000, 0.707, sr);
  for (var i = 0; i < n; i++) {
    x[i] = lp.run(hp2.run(hp1.run(x[i])));
  }
  // A soft start on top of the grains (no click from the filters).
  for (var i = 0; i < (0.001 * sr).round(); i++) {
    x[i] *= _rise(i, (0.001 * sr).round());
  }
  return _matched(x, sr, 8);
}

/// An 808 conga at [freq]: a sine that starts 15 % sharp and settles in
/// about 20 ms, with a small click, ringing out over about 180 ms.
Float32List conga808(double freq, {int sr = 44100}) {
  final n = (0.21 * sr).round();
  final click = _filteredNoise((0.0015 * sr).round(), 0xC06A, [
    _Bq.bandpass(3000, 0.8, sr),
  ], sr);
  final clickAmp = math.pow(10, -14 / 20).toDouble();
  final att = math.max(1, (0.0005 * sr).round());
  final x = Float64List(n);
  var ph = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    final f = freq * (1 + 0.15 * math.exp(-t / 0.007));
    var v = math.exp(-t / 0.042) * math.sin(ph);
    if (i < click.length) v += clickAmp * click[i] * (1 - i / click.length);
    x[i] = _rise(i, att) * v;
    ph += 2 * math.pi * math.min(f, 0.45 * sr) / sr;
  }
  return _matched(x, sr, 12);
}

/// A 909-style hand clap: four bursts of band-passed noise about 10 ms
/// apart (each rising in 0.3 ms and gone in about 15 ms), then a tail of
/// the same band (about -20 dB at 150 ms) and a quieter, longer room tail
/// (a touch of space, gone by 300 ms). Loudest around 1-2.5 kHz, low-cut at
/// 700 Hz. [variant] 1 claps a little looser with other noise.
Float32List clap(int variant, {int sr = 44100}) {
  final n = (0.3 * sr).round();
  final burst = _filteredNoise(n, 0xC1A9 + 7919 * variant, [
    _Bq.highpass(700, 0.707, sr),
    _Bq.bandpass(1300, 0.8, sr),
    _Bq.highShelf(3500, 2, sr),
  ], sr);
  final room = _filteredNoise(n, 0xC1AB + 104729 * variant, [
    _Bq.highpass(600, 0.707, sr),
    _Bq.bandpass(1600, 0.6, sr),
    _Bq.highShelf(6000, -6, sr),
  ], sr);
  final loose = variant.isEven ? 0.0 : 0.0012;
  final starts = [0.0, 0.0095 + loose, 0.0185 + 2 * loose, 0.0285 + loose];
  const amps = [1.0, 0.8, 0.85, 0.7];
  final att = math.max(1, (0.0003 * sr).round());
  final tailFrom = starts.last;
  final x = Float64List(n);
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    var e = 0.0;
    for (var b = 0; b < starts.length; b++) {
      final dt = t - starts[b];
      if (dt < 0) continue;
      e += amps[b] * _rise((dt * sr).round(), att) * math.exp(-dt / 0.0035);
    }
    var v = e * burst[i];
    if (t >= tailFrom) {
      final dt = t - tailFrom;
      final r = _rise((dt * sr).round(), att);
      v += r * 0.55 * math.exp(-dt / 0.05) * burst[i];
      v += r * 0.16 * math.exp(-dt / 0.11) * room[i];
    }
    x[i] = v;
  }
  return _matched(x, sr, 20);
}

/// The 808 / 909 hi-hat oscillator bank: six square waves at inharmonic
/// frequencies ([scale] moves them all), summed; band-passed above that
/// it reads as metal, not as a chord.
Float64List _metal(int n, double scale, int sr, {int seed = 0}) {
  const freqs = [205.3, 304.4, 369.6, 522.7, 540.0, 800.0];
  final ph = [
    for (var k = 0; k < freqs.length; k++) ((seed + 1) * k * 0.137) % 1,
  ];
  final x = Float64List(n);
  for (var i = 0; i < n; i++) {
    var v = 0.0;
    for (var k = 0; k < freqs.length; k++) {
      ph[k] = (ph[k] + freqs[k] * scale / sr) % 1;
      v += ph[k] < 0.5 ? 1 : -1;
    }
    x[i] = v / freqs.length;
  }
  return x;
}

/// [x] through [chain] in place (after the first 10 ms of itself to settle
/// the filters' start, as [_filteredNoise] does).
Float64List _through(Float64List x, List<_Bq> chain, int sr) {
  final warm = math.min(x.length, (0.01 * sr).round());
  for (var i = 0; i < warm; i++) {
    var v = x[i];
    for (final f in chain) {
      v = f.run(v);
    }
  }
  for (var i = 0; i < x.length; i++) {
    var v = x[i];
    for (final f in chain) {
      v = f.run(v);
    }
    x[i] = v;
  }
  return x;
}

/// The hi-hat's sound before its envelope: the metal bank and a little
/// noise, high-passed at 7 kHz (twice) and band-passed around 10 kHz.
Float64List _hatSource(int n, int variant, int sr) {
  final scale = variant.isEven ? 1.0 : 1.018;
  final metal = _metal(n, scale, sr, seed: variant);
  final noise = _Noise(0x4A7 + 7919 * variant);
  for (var i = 0; i < n; i++) {
    metal[i] = 0.75 * metal[i] + 0.35 * noise.next();
  }
  return _through(metal, [
    _Bq.highpass(7000, 0.707, sr),
    _Bq.highpass(7000, 0.707, sr),
    _Bq.bandpass(10000, 0.6, sr),
    _Bq.highShelf(4000, 6, sr),
  ], sr);
}

/// A closed hi-hat: the hat ([_hatSource]) with a 0.2 ms attack, gone in
/// about 40 ms (-24 dB at 30 ms).
Float32List closedHat(int variant, {int sr = 44100}) {
  final n = (0.07 * sr).round();
  final x = _hatSource(n, variant, sr);
  final att = math.max(1, (0.0002 * sr).round());
  for (var i = 0; i < n; i++) {
    x[i] *= _rise(i, att) * math.exp(-(i / sr) / 0.011);
  }
  return _matched(x, sr, 8);
}

/// An open hi-hat: the hat ([_hatSource]) with a quick first drop and a
/// longer ring (-20 dB at about 200 ms).
Float32List openHat(int variant, {int sr = 44100}) {
  final n = (0.32 * sr).round();
  final x = _hatSource(n, variant, sr);
  final att = math.max(1, (0.0003 * sr).round());
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    x[i] *=
        _rise(i, att) *
        (0.35 * math.exp(-t / 0.012) + 0.65 * math.exp(-t / 0.09));
  }
  return _matched(x, sr, 40);
}

/// A ride cymbal: a brighter, denser metal bank (two banks a little apart)
/// with a ping and a long wash (-20 dB at about 0.55 s), and a bell at 3.1
/// and 4.7 kHz. High-passed at 3 kHz, loudest around 5-9 kHz.
Float32List ride(int variant, {int sr = 44100}) {
  final n = (0.85 * sr).round();
  final s = variant.isEven ? 1.0 : 1.012;
  final a = _metal(n, 2.6 * s, sr, seed: 3 + variant);
  final b = _metal(n, 3.5 * s, sr, seed: 5 + variant);
  final noise = _Noise(0x91DE + 7919 * variant);
  for (var i = 0; i < n; i++) {
    a[i] = 0.5 * a[i] + 0.4 * b[i] + 0.25 * noise.next();
  }
  _through(a, [
    _Bq.highpass(3000, 0.707, sr),
    _Bq.highpass(3000, 0.707, sr),
    _Bq.bandpass(7000, 0.5, sr),
    _Bq.lowpass(13000, 0.707, sr),
  ], sr);
  final att = math.max(1, (0.0005 * sr).round());
  final x = Float64List(n);
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    final bell =
        0.12 *
        math.exp(-t / 0.25) *
        (math.sin(2 * math.pi * 3100 * s * t) +
            0.6 * math.sin(2 * math.pi * 4730 * s * t));
    x[i] =
        _rise(i, att) *
        (a[i] * (0.45 * math.exp(-t / 0.025) + 0.55 * math.exp(-t / 0.24)) +
            bell);
  }
  return _matched(x, sr, 80);
}

/// A crash cymbal: noise and two metal banks, high-passed at 2.5 kHz and
/// bright to 14 kHz, swelling in over 2 ms, a splash that falls about 6 dB
/// in the first 100 ms, then a long wash (-20 dB at about 1.4 s).
Float32List crash(int variant, {int sr = 44100}) {
  final n = (2.0 * sr).round();
  final s = variant.isEven ? 1.0 : 0.985;
  final a = _metal(n, 1.4 * s, sr, seed: 7 + variant);
  final b = _metal(n, 2.1 * s, sr, seed: 11 + variant);
  final noise = _Noise(0xC7A5 + 7919 * variant);
  for (var i = 0; i < n; i++) {
    a[i] = 0.35 * a[i] + 0.3 * b[i] + 0.6 * noise.next();
  }
  _through(a, [
    _Bq.highpass(2500, 0.707, sr),
    _Bq.highpass(2500, 0.707, sr),
    _Bq.highShelf(8000, 3, sr),
    _Bq.lowpass(14000, 0.707, sr),
  ], sr);
  final att = (0.002 * sr).round();
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    a[i] *=
        _rise(i, att) *
        (0.45 * math.exp(-t / 0.06) + 0.55 * math.exp(-t / 0.6));
  }
  return _matched(a, sr, 300);
}

/// A 909-style snare: two body tones at [pitchHz] and 1.72 times it, each
/// starting a little sharp and falling into tune in about 5 ms (-24 dB by
/// about 120 ms), under a snappy noise (high-passed at 1.8 kHz, soft over 9
/// kHz, -24 dB by about 200 ms). [variant] 1: other noise, a touch darker.
Float32List snare909(int variant, {double pitchHz = 195, int sr = 44100}) {
  final n = (0.3 * sr).round();
  final noise = _filteredNoise(n, 0x5909 + 7919 * variant, [
    _Bq.highpass(1800, 0.707, sr),
    _Bq.lowpass(9000, 0.707, sr),
    _Bq.highShelf(4000, variant.isEven ? 0 : -1.5, sr),
  ], sr);
  final att = math.max(1, (0.0005 * sr).round());
  final x = Float64List(n);
  var p1 = 0.0, p2 = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    final bend = 1 + 0.3 * math.exp(-t / 0.005);
    p1 += 2 * math.pi * math.min(pitchHz * bend, 0.45 * sr) / sr;
    p2 += 2 * math.pi * math.min(1.72 * pitchHz * bend, 0.45 * sr) / sr;
    final body =
        math.exp(-t / 0.035) * (0.8 * math.sin(p1) + 0.45 * math.sin(p2));
    final snap = 0.9 * math.exp(-t / 0.06) * noise[i];
    x[i] = _rise(i, att) * (body + snap);
  }
  return _matched(x, sr, 30);
}

/// A hiss, the hat of a machine: noise over 5 kHz let out by a valve (open
/// in 1.5 ms, about -20 dB at 80 ms). Softer than a hat, with no metal in
/// it. [variant] 1: other noise, a touch darker.
Float32List hissHat(int variant, {int sr = 44100}) {
  final n = (0.13 * sr).round();
  final x = _filteredNoise(n, 0x4155 + 7919 * variant, [
    _Bq.highpass(5000, 0.707, sr),
    _Bq.highpass(5000, 0.707, sr),
    _Bq.lowpass(10500, 0.707, sr),
    _Bq.highShelf(8000, variant.isEven ? 0 : -2, sr),
  ], sr);
  final att = (0.0015 * sr).round();
  for (var i = 0; i < n; i++) {
    x[i] *= _rise(i, att) * math.exp(-(i / sr) / 0.032);
  }
  return _matched(x, sr, 15);
}

/// Struck metal: one sine per mode of [modes] (Hz, level, seconds until it
/// has fallen by 8.7 dB), each with a twin [beatHz] higher that makes it
/// waver, and [n] samples long. Every mode stays where it is.
Float64List _struck(
  int n,
  List<(double, double, double)> modes,
  double beatHz,
  int sr,
) {
  final x = Float64List(n);
  for (final (k, (hz, level, fall)) in modes.indexed) {
    if (hz > 0.45 * sr) continue;
    for (final (f, g) in [(hz, 1.0), (hz + beatHz, 0.25)]) {
      final w = 2 * math.pi * f / sr, start = 1.7 * k;
      for (var i = 0; i < n; i++) {
        x[i] +=
            g * level * math.exp(-i / (fall * sr)) * math.sin(w * i + start);
      }
    }
  }
  return x;
}

/// A clink: two small pieces of steel, inharmonic modes from 2.9 kHz up that
/// are gone in about 60 ms, and a tiny click. [variant] 1 is struck harder: the
/// same pitch with more of the upper modes (not [steady]: a smaller piece).
Float32List clink(int variant, {bool steady = true, int sr = 44100}) {
  final n = (0.17 * sr).round();
  final up = variant.isEven || !steady ? 1.0 : 1.5;
  final by = variant.isEven || steady ? 1.0 : 1.122;
  final x = _struck(
    n,
    [
      (2930 * by, 1, 0.030),
      (4270 * by, 0.7 * up, 0.022),
      (5810 * by, 0.6 * up, 0.016),
      (8060 * by, 0.4 * up, 0.010),
    ],
    31,
    sr,
  );
  final tick = _filteredNoise((0.003 * sr).round(), 0xC11 + variant, [
    _Bq.highpass(3000, 0.707, sr),
  ], sr);
  final att = math.max(1, (0.0004 * sr).round());
  for (var i = 0; i < n; i++) {
    if (i < tick.length) x[i] += 0.8 * tick[i] * (1 - i / tick.length);
    x[i] *= _rise(i, att);
  }
  return _matched(x, sr, 20);
}

/// An anvil: a dull clang at [kMetalHz], where the kicks of its style have
/// their metal, the same in every song; with other kicks on [pitchHz], a note of
/// the song's key, in the octave from 520 Hz up. Its other modes are inharmonic
/// over it and shorter, the hammer's noise in front. -20 dB at about 250 ms.
/// [variant] 1 is struck nearer to the edge: more of the upper modes.
Float32List anvil(int variant, {double pitchHz = kMetalHz, int sr = 44100}) {
  final n = (0.5 * sr).round();
  var f = pitchHz;
  while (f < 520) {
    f *= 2;
  }
  final up = variant.isEven ? 1.0 : 1.5;
  final x = _struck(
    n,
    [
      (f, 1, 0.12),
      (2.76 * f, 0.5 * up, 0.06),
      (4.07 * f, 0.4 * up, 0.045),
      (5.4 * f, 0.35 * up, 0.03),
      (7.1 * f, 0.2 * up, 0.02),
    ],
    7,
    sr,
  );
  final hammer = _filteredNoise((0.03 * sr).round(), 0xA4F1 + variant, [
    _Bq.highpass(900, 0.707, sr),
    _Bq.lowpass(6000, 0.707, sr),
  ], sr);
  final att = math.max(1, (0.0005 * sr).round());
  for (var i = 0; i < n; i++) {
    if (i < hammer.length) {
      x[i] +=
          1.4 *
          hammer[i] *
          math.exp(-i / (0.005 * sr)) *
          (1 - i / hammer.length);
    }
    x[i] *= _rise(i, att);
  }
  return _matched(x, sr, 60);
}

/// Steam: what a machine lets out where the others have a crash. Soft noise
/// from 2 to 11 kHz that opens in 10 ms (after the kick's own attack) and
/// falls slowly (-20 dB at about 0.75 s). [variant] 1: other noise.
Float32List steam(int variant, {int sr = 44100}) {
  final n = (1.4 * sr).round();
  final x = _filteredNoise(n, 0x57EA + 7919 * variant, [
    _Bq.highpass(2200, 0.707, sr),
    _Bq.highpass(2200, 0.707, sr),
    _Bq.lowpass(11000, 0.707, sr),
  ], sr);
  final att = (0.01 * sr).round();
  for (var i = 0; i < n; i++) {
    final t = i / sr;
    x[i] *=
        _rise(i, att) *
        (0.35 * math.exp(-t / 0.08) + 0.65 * math.exp(-t / 0.38));
  }
  return _matched(x, sr, 250);
}

// ------------------------------------------------------------- recordings

/// The recorded drums of [Percussion.studio] and [Percussion.metal]: Big
/// Rusty Drums by Karoryfer Samples (CC0 1.0, Audizer's Punchy mix), in
/// assets/live_drums as `<drum>_<layer>.wav` (see tool/get_live_drums.dart).
const kLiveDrums = [
  'snare',
  'rimshot',
  'closed_hat',
  'open_hat',
  'loose_hat',
  'crash',
  'china',
  'ride',
  'ride_bell',
  'tom_14',
  'tom_15',
  'tom_18',
];

/// The velocity layers the kits play, at their recorded levels (the
/// pack's soft layer plays nowhere, so it doesn't ship).
const kLiveLayers = ['medium', 'hard'];

/// The most of a recording that plays, seconds (the shipped files hold no
/// more: tool/get_live_drums.dart cuts them there). One that reaches it
/// was cut there (the cymbals) and fades out over its last
/// [kLiveFadeSec].
const kLiveMaxSec = 2.0, kLiveFadeSec = 0.6;

/// [name]'s recording (`<drum>_<layer>`) as interleaved stereo at [sr], at
/// its recorded level, at most [kLiveMaxSec] long. Read from the files, not
/// the asset bundle: Zaagify renders in an isolate. The installed app keeps
/// them in data/flutter_assets next to it; tests and tools run from the
/// Flutter project folder.
Float32List _liveRecording(String name, int sr) {
  final root = File(Platform.resolvedExecutable).parent.path;
  final asset = 'assets/live_drums/$name.wav';
  final installed = File('$root/data/flutter_assets/$asset');
  final file = installed.existsSync() ? installed : File(asset);
  if (!file.existsSync()) {
    throw StateError(
      'The recorded drums are missing ($asset): reinstall ViPER4Windows '
      '(in a source checkout: dart tool/get_live_drums.dart).',
    );
  }
  final bytes = file.readAsBytesSync();
  final b = ByteData.sublistView(bytes);
  int u16(int i) => b.getUint16(i, Endian.little);
  int u32(int i) => b.getUint32(i, Endian.little);
  Never invalid() =>
      throw FormatException('Expected stereo 48 kHz PCM24 in $asset');
  if (bytes.length < 44 || u32(0) != 0x46464952 || u32(8) != 0x45564157) {
    invalid();
  }
  var valid = false, start = 0, frames = 0;
  for (var p = 12; p + 8 <= bytes.length;) {
    final size = u32(p + 4), data = p + 8;
    if (data + size > bytes.length) invalid();
    if (u32(p) == 0x20746d66 && size >= 16) {
      final fmt = u16(data);
      valid =
          (fmt == 1 || (fmt == 65534 && size >= 40 && u16(data + 24) == 1)) &&
          u16(data + 2) == 2 &&
          u32(data + 4) == 48000 &&
          u16(data + 12) == 6 &&
          u16(data + 14) == 24;
    } else if (u32(p) == 0x61746164) {
      start = data;
      frames = size ~/ 6;
    }
    p = data + size + (size & 1);
  }
  if (!valid || frames < 48) invalid();
  // What plays (and the filter's taps just past it, in a longer file).
  final maxFrames = (kLiveMaxSec * 48000).round();
  final keep = math.min(frames, maxFrames);
  final used = math.min(frames, keep + 24);
  final input = Float32List(2 * used);
  for (var i = 0; i < input.length; i++) {
    final p = start + 3 * i;
    input[i] =
        (bytes[p] | bytes[p + 1] << 8 | b.getInt8(p + 2) << 16) / 8388608;
  }
  // Windowed sinc keeps cymbal transients clear when downsampling.
  final n = keep * sr ~/ 48000;
  final out = Float32List(n * 2);
  final cutoff = 0.94 * math.min(1.0, sr / 48000);
  final period = sr ~/ sr.gcd(48000);
  final kernels = <int, Float64List>{};
  for (var i = 0; i < n; i++) {
    final center = i * 48000 ~/ sr;
    final kernel = kernels.putIfAbsent(i % period, () {
      final k = Float64List(48);
      final frac = (i * 48000 % sr) / sr;
      for (var j = 0; j < 48; j++) {
        final x = j - 23 - frac;
        final a = math.pi * x;
        k[j] =
            (a == 0 ? cutoff : math.sin(a * cutoff) / a) *
            (0.5 + 0.5 * math.cos(a / 24));
      }
      return k;
    });
    var l = 0.0, r = 0.0;
    for (var j = 0; j < 48; j++) {
      final f = center + j - 23;
      if (f < 0 || f >= used) continue;
      l += input[2 * f] * kernel[j];
      r += input[2 * f + 1] * kernel[j];
    }
    out[i * 2] = l;
    out[i * 2 + 1] = r;
  }
  // A cymbal cut at [kLiveMaxSec] still rings: it fades out over the last
  // [kLiveFadeSec] (raised cosine). One that ends by itself gets 5 ms.
  final fade = math.min(
    n,
    ((frames >= maxFrames ? kLiveFadeSec : 0.005) * sr).round(),
  );
  for (var i = n - fade; i < n; i++) {
    final g = 0.5 + 0.5 * math.cos(math.pi * (i - (n - fade) + 1) / fade);
    out[2 * i] *= g;
    out[2 * i + 1] *= g;
  }
  return out;
}

/// RMS of the first 40 ms of the interleaved stereo [x] (both channels).
double _hitRmsOf(Float32List x, int sr) {
  final w = math.min(x.length ~/ 2, (0.04 * sr).round());
  var p = 0.0;
  for (var i = 0; i < 2 * w; i++) {
    p += x[i] * x[i];
  }
  return w > 0 ? math.sqrt(p / (2 * w)) : 0;
}

/// [name]'s recording (`<drum>_<layer>`, see [kLiveDrums]) at the level the
/// kits play it: every layer of a drum by the gain that puts its medium
/// layer's first 40 ms at the snare's hit loudness (like every synthesised
/// voice, see [_matched]), so the hard layer keeps its recorded level
/// over it. [read] gives a recording at its own level
/// (cached by [percKit]).
Float32List liveDrum(
  String name, {
  int sr = 44100,
  Float32List Function(String name)? read,
}) {
  final get = read ?? (String n) => _liveRecording(n, sr);
  final cut = name.lastIndexOf('_');
  final drum = cut > 0 ? name.substring(0, cut) : name;
  final ref = _hitRmsOf(get('${drum}_medium'), sr);
  if (ref <= 1e-6) {
    throw FormatException('A silent recording: ${drum}_medium');
  }
  final x = get(name);
  final g = _hitRms / ref;
  return Float32List.fromList([for (final v in x) v * g]);
}

/// The sound of each [PercHit], made on first use and kept ([semitones]:
/// a fractional pitch shift the song got, e.g. "sped up", put on the tuned
/// voices; a recorded hit ([PercHit.recording]) plays as recorded, see
/// [liveDrum]).
Float32List Function(PercHit h) percKit({
  int sr = 44100,
  double semitones = 0,
}) {
  final cache = <String, Float32List>{};
  final recordings = <String, Float32List>{};
  Float32List read(String name) =>
      recordings.putIfAbsent(name, () => _liveRecording(name, sr));
  final ratio = math.pow(2, semitones / 12).toDouble();
  return (h) {
    final sample = h.recording;
    if (sample != null) {
      return cache.putIfAbsent(
        'rec:$sample',
        () => liveDrum(sample, sr: sr, read: read),
      );
    }
    final hz = h.pitchHz * ratio;
    final v = h.variant & 1;
    return cache.putIfAbsent(
      '${h.voice.index}:$v:${hz.toStringAsFixed(1)}${h.steady ? ':=' : ''}',
      () => switch (h.voice) {
        PercVoice.snare => dembowSnare(v, pitchHz: hz > 0 ? hz : 195, sr: sr),
        PercVoice.rim => rim(v, sr: sr),
        PercVoice.shaker => shaker(v, sr: sr),
        PercVoice.conga => conga808(hz > 0 ? hz : 220, sr: sr),
        PercVoice.clap => clap(v, sr: sr),
        PercVoice.closedHat => closedHat(v, sr: sr),
        PercVoice.openHat => openHat(v, sr: sr),
        PercVoice.ride => ride(v, sr: sr),
        PercVoice.crash => crash(v, sr: sr),
        PercVoice.snare909 => snare909(v, pitchHz: hz > 0 ? hz : 195, sr: sr),
        PercVoice.hiss => hissHat(v, sr: sr),
        PercVoice.clink => clink(v, steady: h.steady, sr: sr),
        PercVoice.anvil => anvil(
          v,
          pitchHz: h.steady
              ? kMetalHz
              : hz > 0
              ? hz
              : 195,
          sr: sr,
        ),
        PercVoice.steam => steam(v, sr: sr),
      },
    );
  };
}

// --------------------------------------------------------------- tuning

/// Frequency of pitch class [pc] (0 = C) in [lo, 2 * lo), [cents] off the
/// A440 grid (the song's tuning, see [Analysis.tuningCents]).
double pcHz(int pc, double lo, [double cents = 0]) {
  var f = 440 * math.pow(2, (((pc % 12) + 12) % 12 - 9) / 12).toDouble();
  if (cents != 0) f *= math.pow(2, cents / 1200).toDouble();
  while (f >= 2 * lo) {
    f /= 2;
  }
  while (f < lo) {
    f *= 2;
  }
  return f;
}

/// The snare's body note: the song key's root or fifth, whichever lands
/// nearest the measured 195 Hz (it stays a key note on every chord), in
/// the song's tuning ([cents] off A440).
double snarePitch(int keyRoot, [double cents = 0]) {
  double near(int pc) => pcHz(pc, 195 / math.sqrt2, cents);
  final root = near(keyRoot), fifth = near(keyRoot + 7);
  double dist(double f) => (math.log(f / 195)).abs();
  return dist(root) <= dist(fifth) ? root : fifth;
}

// ------------------------------------------------------------- planning

/// The snare cell in kick-grid 16ths (the reggaeton dembow).
const dembowSteps = [3, 6, 11, 14];

/// The rim (bars 2 and 3 of each 4) and the shaker (off-beat 8ths).
const _rimSteps = [7, 15];
const _shakerSteps = [2, 6, 10, 14];

/// The conga fill of a chop bar, and its notes over the bar's chord
/// (octave, fifth, root): high-low calls falling home to the root.
const _congaSteps = [8, 10, 11, 13, 14, 15];
const _congaNotes = [12, 7, 12, 7, 0, 0];

/// Levels against the snare: rim -6 dB, shaker -12 dB, conga -3 dB; the
/// snare +5 dB where the kicks are out (no kick pushing it down there).
const _rimGain = 0.5, _shakerGain = 0.25, _congaGain = 0.71;
const kPercFreeGain = 1.78;

/// How far the snare stays from a kick inside a roll or stutter (s).
const _rollClear = 0.025;

/// The percussion layer's dice seed for the kick part starting at
/// [firstBlock] (mixed into the take's base seed like the riffs').
const kPercSeed = 0x2C1B3C6D;

/// One kick part as [planPerc] sees it.
class PercPart {
  /// The kick section, seconds.
  final double start, end;
  final Percussion mode;

  /// The part's level on top of the main style's [ZaagOptions.percDb]
  /// (a factor; a style mixed in may set its own).
  final double gain;

  /// The song beat of the part's first bar.
  final int b0;

  /// Kick beats per song bar (4, 8, or 6 at 3:2).
  final int perBar;

  /// Seconds between kicks.
  final double kickBeat;

  /// Where the lead-in into this part starts (its build, gap or pickups;
  /// [start] when it has none), and where the part before it ended.
  final double leadIn, prevEnd;

  /// The first drop: the first kick part after a break, as the take's
  /// script counts drops ([ScriptPart.isFirstDrop]); it gets the intro. (A
  /// kick part from the first block is no drop: its intro would fall
  /// before the song.)
  final bool first;

  /// The part's kick pattern, 16ths of a kick bar (to tell a chop bar).
  final List<int> pattern;

  /// The bars (from the part's first) whose groove moves the kicks off
  /// [pattern] (a groove cell, a lively part's other groove, a push), with
  /// the kicks the bar plays as fractions of the bar before any fill or
  /// chop: a chop is told against these there.
  final Map<int, List<double>> grooveBars;

  /// The part's own percussion dice (see [kPercSeed]).
  final int seed;

  /// The take's choices (null: drawn from [seed] when the take is
  /// randomized, else [PercScript.standard]).
  final PercScript? script;

  /// Where the build into this part starts (null: it has none). A kit
  /// plays a snare roll up its last bars (see [planPerc]).
  final double? buildStart;

  /// Whether its kicks ring on as a tone (see [KickFlavor.rings]): the struck
  /// metal of a kit ([PercVoice.struck]) keeps out of its drop, and its hat
  /// takes over the backbeat. Noise marks its phrases instead: a run of hats
  /// at the end of every fourth bar, and the crash on the next one, softer
  /// between two of the kit's own. (Not for a kit the user picked by name: that
  /// plays all of it.)
  final bool kicksRing;

  /// Whether the metal of its kicks has one pitch in every song: then so has the
  /// struck metal of a kit (see [PercHit.steady]).
  final bool steadyMetal;

  /// Where a kit's steam falls in the break before the part, quieter, seconds.
  /// (Nothing does with a kit that has a cymbal there.)
  final List<double> breakCrashes;
  const PercPart({
    required this.start,
    required this.end,
    required this.mode,
    this.gain = 1,
    required this.b0,
    required this.perBar,
    required this.kickBeat,
    required this.leadIn,
    required this.prevEnd,
    required this.first,
    required this.pattern,
    this.grooveBars = const {},
    required this.seed,
    this.script,
    this.buildStart,
    this.kicksRing = false,
    this.steadyMetal = false,
    this.breakCrashes = const [],
  });
}

/// The layer, and the kick bars of the drops it plays in (for the check
/// whether the song already has a dembow snare, see [songDembowRatio]).
typedef PercPlan = ({List<PercHit> hits, List<Section> bars});

/// The positions of [steps] (16ths of a kick bar) in song bar [bar] as
/// fractions of the bar, mapped like [kickPositions] (at 3:2 a kick bar
/// spans one and a half song bars), with the step each came from.
List<(double, int)> percPositions(List<int> steps, int bar, int perBar) => [
  for (var x = 0; x < perBar; x++)
    for (final s in steps)
      if (s ~/ 4 == ((bar * perBar + x) % 4 + 4) % 4)
        ((x + (s % 4) / 4) / perBar, s),
];

/// Plans the percussion layer over the final [kicks] (sorted, with their
/// lengths set).
///
/// A part with a drum kit plays it with its kicks (see [_planKit]); the
/// rest is the latin layer's:
///
/// - In each part whose style has percussion: the snare on the dembow
///   steps of every kick bar, +5 dB where the kicks are out (a stop, a
///   chop bar, a gated kick that has stopped ringing). [Percussion.full]
///   adds the rim in bars 2-3 of each 4 and the shaker (each drawn per
///   part) and a conga fill in every 4th bar that chops (if the take's
///   extras are on).
/// - Before the first drop the snare enters [PercScript.introBars] bars
///   early, alone (at the kick-free level unless a kick tease plays
///   there); before a later drop it may tease for [PercScript.breakTease]
///   bars. The bar before the drop's lead-in stays silent (with a lead-in
///   of a bar or less, the last bar before the drop): after a long build
///   the snare enters that many bars before the build, not the drop.
/// - No hit within about a 32nd of a kick bar of a kick (inside a roll or
///   stutter: within 25 ms), in a silent gap (a pause that cuts the music,
///   a breath) or after [endTime]. Each hit rings until the next of its
///   voice, at most 0.25 s.
///
/// Every hit (a kit's too) stays out of the silent gaps and after
/// [endTime]; a kit's hits ring at most their [PercVoice.maxRing] and stop
/// at a stop.
///
/// [beatTime]: the time of a (fractional) song beat; [chordAt]: semitones
/// from the song's root to the chord at a song beat; [randomized]: the
/// take draws its structure (not take 0, not Randomize off); [keyRootAt]:
/// the root of the key in force at a song beat (the song's [keyRoot] when
/// null), the snare's note in each part; [cents]: the song's tuning.
PercPlan planPerc({
  required List<PercPart> parts,
  required List<KickHit> kicks,
  required List<Pause> pauses,
  required List<Section> mutes,
  required double? endTime,
  required double Function(double pos) beatTime,
  required int Function(double pos) chordAt,
  required int keyRoot,
  required bool randomized,
  int Function(double pos)? keyRootAt,
  double cents = 0,
}) {
  final out = <({PercHit h, PercPart part})>[];
  final bars = <Section>[];
  for (final part in parts) {
    if (part.mode == Percussion.off) continue;
    final snareHz = snarePitch(
      keyRootAt?.call(part.b0.toDouble()) ?? keyRoot,
      cents,
    );
    if (!part.mode.latin) {
      for (final h in _planKit(
        part,
        kicks: kicks,
        pauses: pauses,
        beatTime: beatTime,
        snareHz: snareHz,
        randomized: randomized,
        bars: bars,
      )) {
        out.add((h: h, part: part));
      }
      continue;
    }
    // The part's dice: who plays (rim, shaker), then the take's script.
    var s = part.seed & 0x7fffffff;
    double u() {
      s = (s * 1103515245 + 12345) & 0x7fffffff;
      return ((s >> 8) & 0xffff) / 65536;
    }

    var rimOn = u() < 0.7;
    final shakerOn = u() < 0.6;
    if (!rimOn && !shakerOn) rimOn = true; // full always adds something
    final script =
        part.script ?? (randomized ? PercScript.draw(u) : PercScript.standard);
    final extras = part.mode == Percussion.full && script.extras;
    final kb = part.kickBeat;
    final cut = part.end - kb * 0.5;

    void add(double pos, PercVoice v, double gain, bool drop, [double hz = 0]) {
      final t = beatTime(pos);
      if (drop && t >= cut) return;
      out.add((
        h: PercHit(t, gain, v, pitchHz: v == PercVoice.snare ? snareHz : hz),
        part: part,
      ));
    }

    // The drop, bar by bar (song bars, r = the bar in its 4).
    for (var bar = 0; ; bar++) {
      final barBeat = part.b0 + 4 * bar;
      final t0 = beatTime(barBeat.toDouble());
      if (t0 >= cut) break;
      final t1 = beatTime(barBeat + 4.0);
      final last = t1 >= cut;
      final r = bar % 4;
      // Whole bars only: the detection folds each into 16 equal steps, so
      // a part ending mid-bar would smear its last one over the grid.
      if (part.perBar == 4 && t1 <= part.end + 1e-3) bars.add(Section(t0, t1));
      for (final (p, _) in percPositions(dembowSteps, bar, part.perBar)) {
        add(barBeat + p * 4, PercVoice.snare, 1, true);
      }
      if (!extras) continue;
      if (rimOn && (r == 1 || r == 2)) {
        for (final (p, _) in percPositions(_rimSteps, bar, part.perBar)) {
          add(barBeat + p * 4, PercVoice.rim, _rimGain, true);
        }
      }
      if (shakerOn) {
        for (final (p, _) in percPositions(_shakerSteps, bar, part.perBar)) {
          add(barBeat + p * 4, PercVoice.shaker, _shakerGain, true);
        }
      }
      if (r == 3 && !last && _chops(part, barBeat, kicks, beatTime)) {
        final chord = chordAt(barBeat.toDouble());
        final root = pcHz(keyRoot + chord, 160, cents);
        for (final (p, st) in percPositions(_congaSteps, bar, part.perBar)) {
          final note = _congaNotes[_congaSteps.indexOf(st)];
          final hz = root * math.pow(2, note / 12).toDouble();
          add(barBeat + p * 4, PercVoice.conga, _congaGain, true, hz);
        }
      }
    }

    // Before the drop: the intro (first part) or a break tease, ending a
    // bar before the lead-in.
    final lead = part.first ? script.introBars : script.breakTease;
    if (lead > 0) {
      // The bar (counted back from the drop) the lead-in starts in.
      var j = 1;
      while (j < 64 &&
          beatTime(part.b0 - 4.0 * j) > part.leadIn + 1e-3 &&
          beatTime(part.b0 - 4.0 * j) > part.prevEnd) {
        j++;
      }
      final endBar = j == 1 ? -1 : -(j + 1);
      // The intro's snare enters [lead] bars before the drop (its last
      // bar silent); a tease plays [lead] bars.
      final count = part.first ? lead - 1 : lead;
      for (var bar = endBar - count; bar < endBar; bar++) {
        final barBeat = part.b0 + 4 * bar;
        for (final (p, _) in percPositions(dembowSteps, bar, part.perBar)) {
          final pos = barBeat + p * 4;
          final t = beatTime(pos);
          if (t < 0 || t < part.prevEnd + 1e-3) continue;
          // Plain level here: it comes up below where no kick is near (the
          // usual case; not over an intro's or a break's kick tease).
          add(pos, PercVoice.snare, 1, false);
        }
      }
    }
  }

  // Silent gaps: pauses that cut the music, breaths, the end.
  final silent = <Section>[
    for (final p in pauses)
      if (p.cutMusic) p,
    ...mutes,
  ]..sort((x, y) => x.start.compareTo(y.start));
  bool inSilence(double t) =>
      silent.any((s) => t >= s.start - 0.002 && t < s.end - 0.002);
  final kt = [for (final k in kicks) k.t];
  // The index of the last kick at or before [t] (-1: none).
  int before(double t) {
    var lo = 0, hi = kt.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (kt[mid] <= t + 1e-9) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }

  final hits = <PercHit>[];
  for (final c in out) {
    var h = c.h;
    final t = h.t;
    if (t < 0 || (endTime != null && t >= endTime - 0.005)) continue;
    if (inSilence(t)) continue;
    // A kit plays with the kicks (it was laid where they play, see
    // [_planKit]): no clearance, no lift.
    if (!h.voice.latin) {
      hits.add(h.copyWith(gain: h.gain * c.part.gain));
      continue;
    }
    final kb = c.part.kickBeat;
    final i = before(t);
    final prev = i >= 0 ? kicks[i] : null;
    final next = i + 1 < kicks.length ? kicks[i + 1] : null;
    // Clear of the kicks: about a 32nd of a kick bar, only 25 ms inside a
    // roll or stutter (kicks a 16th apart or closer), where the snare
    // keeps its steps between the rolling kicks.
    var clash = false;
    for (final j in [i, i + 1]) {
      if (j < 0 || j >= kicks.length) continue;
      final k = kicks[j];
      final rolling =
          (j > 0 && k.t - kicks[j - 1].t <= kb / 4 * 1.1) ||
          (j + 1 < kicks.length && kicks[j + 1].t - k.t <= kb / 4 * 1.1);
      final clear = rolling ? _rollClear : math.max(_rollClear, kb / 8);
      if ((k.t - t).abs() < clear) clash = true;
    }
    if (clash) continue;
    if (h.voice == PercVoice.snare) {
      // The kicks are out here: none starts from 0.8 of a kick beat
      // before to just over half one after, or the last one has stopped
      // ringing (a stop chokes it, a chop gates it). In a drop that is a
      // stop or a chop; before one, the intro or a break (unless a kick
      // tease plays there: then the snare sits under it as in a drop).
      final lonely =
          (prev == null || t - prev.t > 0.8 * kb) &&
          (next == null || next.t - t > 0.55 * kb);
      final rang = prev != null && prev.t + prev.maxLen <= t - 0.005;
      if (lonely || rang) h = h.copyWith(gain: h.gain * kPercFreeGain);
    }
    hits.add(h.copyWith(gain: h.gain * c.part.gain));
  }
  hits.sort((x, y) {
    final c = x.t.compareTo(y.t);
    return c != 0 ? c : x.voice.index.compareTo(y.voice.index);
  });
  // One hit per voice and moment (two parts' cells can meet at an edge).
  // (Sorted by time: only the last few kept can be that close.)
  final kept = <PercHit>[];
  for (final h in hits) {
    var twin = false;
    for (var j = kept.length - 1; j >= 0 && h.t - kept[j].t < 0.001; j--) {
      if (kept[j].voice == h.voice) twin = true;
    }
    if (!twin) kept.add(h);
  }
  // Round robin per voice, and each hit rings until the next of its voice
  // (the hats: of either hat; at most [PercVoice.maxRing], 0.25 s for the
  // latin voices), a silent gap or the end; a kit's also until a stop.
  final count = <PercVoice, int>{};
  final result = <PercHit>[];
  for (var n = 0; n < kept.length; n++) {
    final h = kept[n];
    var len = h.voice.maxRing;
    for (var m = n + 1; m < kept.length; m++) {
      if (h.voice.chokes(kept[m].voice)) {
        len = math.min(len, kept[m].t - h.t);
        break;
      }
      if (kept[m].t - h.t >= len) break;
    }
    for (final s in silent) {
      if (s.start > h.t) len = math.min(len, s.start - h.t);
    }
    if (!h.voice.latin) {
      for (final s in pauses) {
        if (s.start > h.t + 0.002) len = math.min(len, s.start - h.t);
      }
    }
    if (endTime != null) len = math.min(len, endTime - h.t);
    final v = count[h.voice] = (count[h.voice] ?? -1) + 1;
    result.add(h.copyWith(variant: v & 1, maxLen: math.max(0.0, len)));
  }
  return (hits: result, bars: bars);
}

// ----------------------------------------------------------------- kits

/// One drum kit: what plays in its drops (16ths of a kick bar), at levels
/// against the dembow snare (the render sets the layer by a plain snare,
/// see renderZaag; every voice sits at the snare's hit loudness, see
/// [_matched]).
class PercKitSpec {
  /// The backbeat: claps or snares on 2 and 4, with the kicks.
  final PercVoice back;

  /// The steps it plays instead, and its level.
  final List<int> backSteps;
  final double backGain;

  /// The hats (or ride) and the steps they play.
  final PercVoice hat;
  final List<int> hatSteps;
  final double hatGain;

  /// The hat a randomized take may play instead (null: none).
  final PercVoice? altHat;

  /// Softer closed hats between them (the tekk kit's 16ths), or another
  /// voice ([ghost]) at its level, in the last of every [ghostBars] kick
  /// bars.
  final List<int> ghostSteps;
  final PercVoice ghost;
  final double ghostGain;
  final int ghostBars;

  /// Whether the backbeat, the ghosts and the fill stay out where a kick
  /// hits.
  final bool offKicks;

  /// What plays the fill at the end of 8 bars (null: the backbeat's voice),
  /// the crash and the roll up a build.
  final PercVoice? fill;
  final PercVoice crash, roll;

  /// The roll's level against the snare's.
  final double rollGain;

  /// How much louder the whole kit plays than its gains say, dB: small sounds
  /// need more to be heard over a song.
  final double levelDb;

  /// A crash on the first kick of each phrase of this many song bars (and
  /// always where a drop comes in, and where the kicks come back after a
  /// stop).
  final int crashEvery;
  const PercKitSpec({
    required this.back,
    this.backSteps = kBackBeat,
    this.backGain = kBackGain,
    required this.hat,
    this.hatSteps = kOffBeats,
    required this.hatGain,
    this.altHat,
    this.ghostSteps = const [],
    this.ghost = PercVoice.closedHat,
    this.ghostGain = kKitGhostGain,
    this.ghostBars = 1,
    this.offKicks = false,
    this.fill,
    this.crash = PercVoice.crash,
    this.roll = PercVoice.snare909,
    this.rollGain = 1,
    this.levelDb = 0,
    this.crashEvery = 16,
  });

  /// The bars its ghosts play in.
  bool ghostsIn(int bar) => bar % ghostBars == ghostBars - 1;
}

/// The off-beat 8ths of a kick bar (16ths).
const kOffBeats = [2, 6, 10, 14];

/// The backbeat (2 and 4 of a kick bar, 16ths).
const kBackBeat = [4, 12];

/// The kits by [Percussion].
const percKits = <Percussion, PercKitSpec>{
  Percussion.studio: PercKitSpec(
    back: PercVoice.snare909,
    hat: PercVoice.openHat,
    hatGain: 0.53,
    ghostSteps: [3, 9, 11],
    crashEvery: 8,
  ),
  Percussion.metal: PercKitSpec(
    back: PercVoice.snare909,
    hat: PercVoice.ride,
    hatGain: 0.35,
    ghostSteps: [1, 7, 13],
    crashEvery: 8,
  ),
  Percussion.hardstyle: PercKitSpec(
    back: PercVoice.clap,
    hat: PercVoice.openHat,
    hatGain: 0.63,
    altHat: PercVoice.closedHat,
  ),
  Percussion.uptempo: PercKitSpec(
    back: PercVoice.clap,
    hat: PercVoice.ride,
    hatGain: 0.25,
    altHat: PercVoice.closedHat,
  ),
  Percussion.frenchcore: PercKitSpec(
    back: PercVoice.snare909,
    hat: PercVoice.openHat,
    hatGain: 0.63,
    altHat: PercVoice.ride,
  ),
  Percussion.hardcore: PercKitSpec(
    back: PercVoice.clap,
    hat: PercVoice.openHat,
    hatGain: 0.63,
    crashEvery: 8,
  ),
  Percussion.tekk: PercKitSpec(
    back: PercVoice.clap,
    hat: PercVoice.closedHat,
    hatGain: 0.5,
    altHat: PercVoice.openHat,
    ghostSteps: [1, 3, 5, 7, 9, 11, 13, 15],
  ),
  // The kicks are the metal here. The anvil answers beats 2 and 4 half a
  // beat after them, in place of the hiss of 1 and 3, and stays under the
  // claps of the other kits. The clinks up a build are far quieter than a
  // snare roll: they are pure tones over what is sung there.
  Percussion.industrial: PercKitSpec(
    back: PercVoice.anvil,
    backSteps: [6, 14],
    backGain: 0.9,
    hat: PercVoice.hiss,
    hatSteps: [2, 10],
    hatGain: 0.4,
    ghost: PercVoice.clink,
    ghostSteps: [3, 11],
    ghostGain: 0.22,
    ghostBars: 2,
    offKicks: true,
    fill: PercVoice.clink,
    crash: PercVoice.steam,
    roll: PercVoice.clink,
    rollGain: 0.3,
    levelDb: 5,
  ),
};

/// A kit's levels against the dembow snare: the backbeat +7 dB (about 8
/// dB under a kick hit), the tekk kit's ghost 16ths -10 dB, a crash where a
/// drop comes in 0 dB (on a phrase -3 dB), the phrase-end fill from -6 to
/// -2 dB under the backbeat, the build's snare roll from -12 dB up to +4 dB.
const kBackGain = 2.24, kKitGhostGain = 0.32;
const _dropCrashGain = 1.0,
    _phraseCrashGain = 0.71,
    _breakCrashGain = 0.5,
    _fillFrom = 0.5,
    _fillTo = 0.8,
    _rollFrom = 0.25,
    _rollTo = 1.6;

/// The longest snare roll up a build, kick beats (4 kick bars): 16ths over
/// its last 4 beats, 8ths over the 4 before, quarters before that.
const kRollBeats = 16;

/// The hits of a kit's part ([PercPart.mode], see [percKits]):
///
/// - the backbeat on 2 and 4 of every kick bar and the hats on their steps
///   (off-beat 8ths; the tekk kit's softer 16ths between), on the kick grid
///   (x2 and 3:2 too) and only where the kicks play: on a kick, or between
///   two kicks no further apart than the part's pattern lets them be (1.6
///   times its longest gap; a stop, a chop or a hole leaves them out), and
///   never inside a stop ([Pause]);
/// - a crash on the drop's first kick, on the first kick of each phrase
///   ([PercKitSpec.crashEvery] song bars, where a kick plays on its 1) and
///   where the kicks come back after a stop inside the drop;
/// - a fill on the last beat of every 8th bar (its 16ths 13-15 rising, on
///   the backbeat's voice), where the kicks play;
/// - a snare roll up the build into the part (its last [kRollBeats] kick
///   beats at most, ending where the gap or stop before the drop begins),
///   quarters to 8ths to 16ths, rising from -12 dB.
///
/// A kit may have other voices for each, and its backbeat on other steps
/// (see [PercKitSpec]).
///
/// Take 0 and Randomize off play the kit as it comes; a randomized take
/// draws from the part's dice: the other hat ([PercKitSpec.altHat], 30 %),
/// a crash on every 8 bars (30 %), the fills (65 %).
List<PercHit> _planKit(
  PercPart part, {
  required List<KickHit> kicks,
  required List<Pause> pauses,
  required double Function(double pos) beatTime,
  required double snareHz,
  required bool randomized,
  required List<Section> bars,
}) {
  final kit = percKits[part.mode];
  if (kit == null) return const [];
  var s = (part.seed ^ 0x6B17) & 0x7fffffff;
  double u() {
    s = (s * 1103515245 + 12345) & 0x7fffffff;
    return ((s >> 8) & 0xffff) / 65536;
  }

  final altHat = randomized && kit.altHat != null && u() < 0.3;
  final hat = altHat ? kit.altHat! : kit.hat;
  final crashEvery = randomized && u() < 0.3 ? 8 : kit.crashEvery;
  final fills = !randomized || u() < 0.65;

  final kb = part.kickBeat;
  final cut = part.end - kb * 0.5;
  final kt = [for (final k in kicks) k.t];
  int before(double t) {
    var lo = 0, hi = kt.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (kt[mid] <= t + 1e-9) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }

  // A kick within 30 ms of [t] (the time of the nearest), else null.
  double? kickAt(double t) {
    final i = before(t + 0.03);
    return i >= 0 && (kt[i] - t).abs() <= 0.03 ? kt[i] : null;
  }

  // The longest gap of the part's pattern, kick beats (at least one).
  final pat = [...part.pattern]..sort();
  var gap = 1.0;
  for (var j = 0; j < pat.length; j++) {
    final next = j + 1 < pat.length ? pat[j + 1] : pat.first + 16;
    gap = math.max(gap, (next - pat[j]) / 4);
  }
  final allowed = 1.6 * gap * kb;
  bool inStop(double t) =>
      pauses.any((p) => t >= p.start - 0.002 && t < p.end - 0.002);
  // Whether the kicks play at [t] (see above).
  bool playing(double t) {
    if (inStop(t)) return false;
    if (kickAt(t) != null) return true;
    final i = before(t);
    return i >= 0 && i + 1 < kt.length && kt[i + 1] - kt[i] <= allowed;
  }

  final out = <PercHit>[];
  final metal = part.mode == Percussion.metal;
  final live = part.mode.recorded;
  // A recorded kit's drum and velocity layer for each hit (see
  // [liveDrum]): the backbeat and the crash hard, the rest medium; [drum]
  // and [layer] where the caller picks them (the fills, the roll, an open
  // hat or a bell on its step).
  void add(double t, PercVoice v, double gain, {String? drum, String? layer}) {
    String? recording;
    if (live) {
      final d =
          drum ??
          switch (v) {
            PercVoice.snare909 => metal ? 'rimshot' : 'snare',
            PercVoice.openHat => 'loose_hat',
            PercVoice.closedHat => 'closed_hat',
            PercVoice.ride => 'ride',
            PercVoice.crash => metal ? 'china' : 'crash',
            _ => throw StateError('No recording for $v'),
          };
      final l =
          layer ??
          (v == PercVoice.snare909 || v == PercVoice.crash ? 'hard' : 'medium');
      recording = '${d}_$l';
    }
    out.add(
      PercHit(
        t,
        gain,
        v,
        recording: recording,
        pitchHz:
            v == PercVoice.snare909 || v == PercVoice.anvil && !part.steadyMetal
            ? snareHz
            : 0,
        steady: part.steadyMetal && v.struck,
        maxLen: v.maxRing,
      ),
    );
  }

  // The drop, bar by bar.
  final phrase = part.kicksRing ? 4 : 8;
  final crashes = <double>[], soft = <double>{};
  for (var bar = 0; ; bar++) {
    final barBeat = part.b0 + 4 * bar;
    final t0 = beatTime(barBeat.toDouble());
    if (t0 >= cut) break;
    final t1 = beatTime(barBeat + 4.0);
    // Whole song bars (at x2 too: the song's own drums are on its grid).
    if (part.perBar % 4 == 0 && t1 <= part.end + 1e-3) {
      bars.add(Section(t0, t1));
    }
    void play(
      List<int> steps,
      PercVoice v,
      double gain, {
      bool offKicks = false,
    }) {
      for (final (p, step) in percPositions(steps, bar, part.perBar)) {
        final t = beatTime(barBeat + p * 4);
        if (!(t < cut && playing(t))) continue;
        if (offKicks && kickAt(t) != null) continue;
        // Recorded: an open hat on the bar's last off-beat, the ride's
        // bell on its first.
        final drum = !live
            ? null
            : v == PercVoice.openHat && step == 14
            ? 'open_hat'
            : v == PercVoice.ride && step == 2
            ? 'ride_bell'
            : null;
        add(t, v, gain, drum: drum);
      }
    }

    bool still(PercVoice v) => part.kicksRing && v.struck;
    if (still(kit.back)) {
      play(kit.backSteps, hat, kit.hatGain);
    } else {
      play(kit.backSteps, kit.back, kit.backGain, offKicks: kit.offKicks);
    }
    play(kit.hatSteps, hat, kit.hatGain);
    if (kit.ghostSteps.isNotEmpty && kit.ghostsIn(bar) && !still(kit.ghost)) {
      play(kit.ghostSteps, kit.ghost, kit.ghostGain, offKicks: kit.offKicks);
    }
    // A phrase's crash, on its first kick.
    if (bar > 0 && bar % (part.kicksRing ? phrase : crashEvery) == 0) {
      final k = kickAt(t0);
      if (k != null && !inStop(k)) {
        crashes.add(k);
        if (bar % crashEvery != 0) soft.add(k);
      }
    }
    // The fill on the last beat of every 8th bar (not the drop's last).
    // (Noise, where nothing struck may play beside the kicks.)
    final filler = still(kit.fill ?? kit.back) ? hat : kit.fill ?? kit.back;
    if (fills && bar % phrase == phrase - 1 && t1 < cut - 1e-3) {
      final steps = const [13, 14, 15];
      final ps = percPositions(steps, bar, part.perBar);
      // (At x2 and 3:2 a song bar holds more than one kick bar: the fill
      // on its last kick beat only.)
      final last = ps.length > steps.length
          ? ps.sublist(ps.length - steps.length)
          : ps;
      for (var j = 0; j < last.length; j++) {
        final t = beatTime(barBeat + last[j].$1 * 4);
        final g = _fillFrom + (_fillTo - _fillFrom) * j / (last.length - 1);
        if (t < cut && playing(t) && !(kit.offKicks && kickAt(t) != null)) {
          // Recorded: down the toms, the last one hard.
          add(
            t,
            filler,
            (filler == hat ? 1.6 * kit.hatGain : kit.backGain) * g,
            drum: live ? const ['tom_14', 'tom_15', 'tom_18'][j % 3] : null,
            layer: live ? (j == last.length - 1 ? 'hard' : 'medium') : null,
          );
        }
      }
    }
  }
  // The crash where the drop comes in: on its first kick (in its first
  // kick bar), and where the kicks come back after a stop inside it.
  final i0 = before(part.start - 0.005) + 1;
  if (i0 < kt.length && kt[i0] < part.start + 4 * kb && kt[i0] < cut) {
    crashes.add(kt[i0]);
  }
  for (final p in pauses) {
    if (!p.cutKicks || p.end <= part.start + kb || p.end >= cut) continue;
    final i = before(p.end - 0.005) + 1;
    if (i < kt.length && kt[i] < p.end + kb && kt[i] < cut) crashes.add(kt[i]);
  }
  crashes.sort();
  final first = crashes.isEmpty ? null : crashes.first;
  var lastCrash = double.negativeInfinity;
  for (final t in crashes) {
    // One a kick bar at most.
    if (t - lastCrash < 4 * kb - 1e-3) continue;
    lastCrash = t;
    final drop = t == first && (t - part.start).abs() < 4 * kb;
    add(
      t,
      kit.crash,
      drop
          ? _dropCrashGain
          : soft.contains(t)
          ? _breakCrashGain
          : _phraseCrashGain,
    );
  }

  for (final t in part.breakCrashes) {
    if (kit.crash == PercVoice.steam &&
        t > part.prevEnd &&
        t < part.start &&
        !inStop(t)) {
      add(t, kit.crash, _breakCrashGain);
    }
  }

  // The snare roll up the build: its last [kRollBeats] kick beats at most,
  // after the part before, up to the build's end (the drop, or the gap or
  // stop right before it); quarters, 8ths over the last 8 beats, 16ths
  // over the last 4, rising.
  final bs = part.buildStart;
  if (bs != null && bs < part.start - 1e-3) {
    final from = math.max(bs, part.prevEnd);
    var end = part.start;
    for (final p in pauses) {
      if ((p.end - part.start).abs() < 0.05 && p.start > from) {
        end = math.min(end, p.start);
      }
    }
    // 16ths of a kick beat, in song beats; [qe]: the first 16th at or
    // after the end, counted from the drop.
    final q16 = 1 / part.perBar;
    var qe = 0;
    while (qe > -64 * 4 && beatTime(part.b0 + (qe - 1) * q16) >= end - 1e-3) {
      qe--;
    }
    final n = math.min(kRollBeats, ((end - from) / kb + 1e-6).floor());
    if (n >= 1) {
      for (var q = qe - 4 * n; q < qe; q++) {
        final left = (qe - q) / 4; // kick beats to the end
        if (left > 8 && q % 4 != 0) continue;
        if (left > 4 && q % 2 != 0) continue;
        final t = beatTime(part.b0 + q * q16);
        if (t < from - 1e-3 || inStop(t)) continue;
        final x = 1 - (left - 0.25) / n; // 0 .. 1 up the roll
        final g = _rollFrom * math.pow(_rollTo / _rollFrom, x).toDouble();
        // Recorded: the snare (in the metal kit too), hard on the 16ths.
        add(
          t,
          kit.roll,
          kit.rollGain * g,
          drum: live ? 'snare' : null,
          layer: live ? (left > 4 ? 'medium' : 'hard') : null,
        );
      }
    }
  }
  return out;
}

/// Whether the kicks of song bar [barBeat] chop: an on-beat kick of the
/// part's pattern (in a grooved bar: of the groove it plays, see
/// [PercPart.grooveBars]) missing (a cut, a stop, a chop bar), or at least
/// two kicks more than that (a roll, a stutter).
bool _chops(
  PercPart part,
  int barBeat,
  List<KickHit> kicks,
  double Function(double pos) beatTime,
) {
  final t0 = beatTime(barBeat.toDouble()), t1 = beatTime(barBeat + 4.0);
  final on = [
    for (final k in kicks)
      if (k.t >= t0 - 0.005 && k.t < t1 - 0.005) k.t,
  ];
  final bar = ((barBeat - part.b0) / 4).round();
  // A grooved bar against the groove it plays (its on-beat kicks: those on
  // a kick beat), any other against the pattern.
  final grooved = part.grooveBars[bar];
  final plain = grooved != null
      ? [
          for (final p in grooved)
            (
              p,
              ((p * part.perBar) - (p * part.perBar).round()).abs() < 1e-6
                  ? 0
                  : 1,
            ),
        ]
      : percPositions(part.pattern, bar, part.perBar);
  final tol = part.kickBeat / 8;
  for (final (p, s) in plain) {
    if (s % 4 != 0) continue;
    final t = beatTime(barBeat + p * 4);
    if (!on.any((x) => (x - t).abs() < tol)) return true;
  }
  return on.length >= plain.length + 2;
}

// -------------------------------------------------------------- the song

/// Above this, the song already plays a dembow snare (see
/// [songDembowRatio]): the layer's snare goes 8 dB down.
const kSongDembowRatio = 1.0;

/// How much quieter the snare plays over a song that has its own, dB.
const kSongDembowCutDb = -8.0;

/// How clearly the song itself plays the dembow in the kick bars [bars]
/// (see [songStepOnsets]): the weakest of its steps 3, 6, 11 and 14 over
/// the strongest other off-beat 16th (1, 2, 5, 7, 9, 10, 13, 15). Over 1
/// when those four are the song's four strongest off-beat 16ths; 0 with
/// fewer than 4 bars.
///
/// Every step must stand out, not just their sum: off-beat 8th hats (2, 6,
/// 10, 14) or a 16th hat line lift half the cell or all of it with the
/// rest, and read as no dembow. (Tuned on real songs: the reference edit,
/// whose drops are thick with vocals and kicks, reads 1.11; two songs
/// without a dembow 0.6 and 0.8.)
double songDembowRatio(Float32List stereo, int sr, List<Section> bars) {
  if (bars.length < 4) return 0;
  return dembowRatioOf(songStepOnsets(stereo, sr, bars));
}

/// [songDembowRatio] of a 16-step onset profile.
double dembowRatioOf(List<double> steps) {
  final cell = dembowSteps.map((s) => steps[s]).reduce(math.min);
  final other = const [
    1,
    2,
    5,
    7,
    9,
    10,
    13,
    15,
  ].map((s) => steps[s]).reduce(math.max);
  if (other <= 1e-12) return cell > 1e-12 ? 99 : 0;
  return cell / other;
}

/// The song's onsets between [lo] and [hi] Hz (by default 2.5-12 kHz, the
/// snare and hat range, above the kicks and most of the voice) folded over
/// the kick bars [bars] into the [grid] steps of a bar (16: its 16ths): per
/// bar, each step's strongest onset within half a step of it, summed over
/// the bars.
Float64List songStepOnsets(
  Float32List stereo,
  int sr,
  List<Section> bars, {
  double lo = 2500,
  double hi = 12000,
  int grid = 16,
}) {
  if (bars.isEmpty) return Float64List(grid);
  final frames = stereo.length ~/ 2;
  // Band energy per hop (about 2.9 ms), then its rise over 3 hops.
  const hop = 128;
  final hp1 = _Bq.highpass(lo, 0.707, sr), hp2 = _Bq.highpass(lo, 0.707, sr);
  final lp = _Bq.lowpass(hi, 0.707, sr);
  // Only the spans around the bars are needed: filter from a little before.
  final first = math.max(0, ((bars.first.start - 0.05) * sr).round());
  final lastF = math.min(frames, ((bars.last.end + 0.05) * sr).round());
  final nh = math.max(0, (lastF - first) ~/ hop);
  final env = Float64List(nh);
  var i = first;
  for (var h = 0; h < nh; h++) {
    var e = 0.0;
    for (var k = 0; k < hop; k++, i++) {
      final v = lp.run(
        hp2.run(hp1.run((stereo[2 * i] + stereo[2 * i + 1]) / 2)),
      );
      e += v * v;
    }
    env[h] = math.sqrt(e / hop);
  }
  final onset = Float64List(nh);
  for (var h = 3; h < nh; h++) {
    onset[h] = math.max(0.0, env[h] - env[h - 3]);
  }
  final steps = Float64List(grid);
  for (final b in bars) {
    final len = b.end - b.start;
    if (len <= 0) continue;
    // Each step's strongest onset within half a step of it.
    final half = len / (2 * grid);
    for (var st = 0; st < grid; st++) {
      final t = b.start + len * st / grid;
      final c0 = (((t - half) * sr - first) / hop).ceil();
      final c1 = (((t + half) * sr - first) / hop).floor();
      var m = 0.0;
      for (var h = math.max(0, c0); h < math.min(nh, c1); h++) {
        m = math.max(m, onset[h]);
      }
      steps[st] += m;
    }
  }
  return steps;
}

/// What the song itself already plays in its drops, for a kit (see
/// [songKitParts]): a backbeat (claps or snares on 2 and 4), hats (on the
/// off-beat 8ths or every 16th), and how clearly (over 1: it does).
typedef SongKitParts = ({
  bool backbeat,
  bool hats,
  double backbeatRatio,
  double hatRatio,
});

/// How far a step's onsets must stand over the strongest between the 16ths
/// (the 32nds off the grid, where no drum plays) to count as a drum there;
/// and a backbeat over beats 1 and 3 (where a song's kick alone plays).
const kSongDrumOverFloor = 1.6, kSongBackOverBeats = 1.25;

/// How much quieter a kit's backbeat or hats play in the drops of a song
/// that already has them, dB.
const kSongKitCutDb = -6.0;

/// What the song already plays in the kick bars [bars] (see
/// [songStepOnsets], on a grid of 64ths), for a kit. Each 16th reads its
/// first 3/8 (a clap's later bursts included); what plays in the last
/// quarter of a 16th, right before the next, is the floor (no drum starts
/// there). A backbeat where its steps 4 and 12 stand [kSongDrumOverFloor]
/// over the floor and [kSongBackOverBeats] over steps 0 and 8 (both, in
/// every bar's sum); hats where the off-beat 8ths stand over the floor and
/// over every odd 16th, or every odd 16th stands over the floor. Nothing
/// with fewer than 4 bars.
SongKitParts songKitParts(Float32List stereo, int sr, List<Section> bars) {
  if (bars.length < 4) {
    return (backbeat: false, hats: false, backbeatRatio: 0, hatRatio: 0);
  }
  return songKitPartsOf(songStepOnsets(stereo, sr, bars, grid: 64));
}

/// [songKitParts] of a 64-step onset profile (16th s at 4 * s).
SongKitParts songKitPartsOf(List<double> g) {
  double step(int s) => math.max(g[4 * s], g[4 * s + 1]);
  double at(Iterable<int> steps, double Function(double, double) f) =>
      steps.map(step).reduce(f);
  double ratio(double a, double b) => b <= 1e-12 ? (a > 1e-12 ? 99 : 0) : a / b;
  final floor = [for (var s = 0; s < 16; s++) g[4 * s + 3]].reduce(math.max);
  final back = at(kBackBeat, math.min);
  final backbeatRatio = math.min(
    ratio(back, at(const [0, 8], math.max)) / kSongBackOverBeats,
    ratio(back, floor) / kSongDrumOverFloor,
  );
  const odd = [1, 3, 5, 7, 9, 11, 13, 15];
  final off = at(kOffBeats, math.min);
  final offRatio = math.min(
    ratio(off, floor) / kSongDrumOverFloor,
    ratio(off, at(odd, math.max)),
  );
  final sixteenths = ratio(at(odd, math.min), floor) / kSongDrumOverFloor;
  final hatRatio = math.max(offRatio, sixteenths);
  return (
    backbeat: backbeatRatio > 1,
    hats: hatRatio > 1,
    backbeatRatio: backbeatRatio,
    hatRatio: hatRatio,
  );
}

/// The ears' gains of a synthesised [voice] in DJ mode's kit (constant
/// power, 1 and 1 in the middle): the closed hats 15 % right, the open hat
/// and the ride 15 % left, the shaker 25 % right, the conga and the clinks
/// 25 % left; the rest in the middle.
(double, double) percPan(PercVoice voice) {
  final p = switch (voice) {
    PercVoice.closedHat || PercVoice.hiss => 0.15,
    PercVoice.openHat || PercVoice.ride => -0.15,
    PercVoice.shaker => 0.25,
    PercVoice.conga || PercVoice.clink => -0.25,
    _ => 0.0,
  };
  final th = (p + 1) * math.pi / 4;
  return (math.cos(th) * math.sqrt2, math.sin(th) * math.sqrt2);
}

/// How a drummer would play [h]: how late (seconds; a few thousandths, never
/// early) and how much louder (dB). The snares and claps, which everybody
/// counts on, hardly move. The same hit always comes out the same.
(double, double) percHand(PercHit h) {
  final rnd = math.Random((h.t * 1000).round() * 31 + h.voice.index);
  final wide = h.voice == PercVoice.snare || h.voice == PercVoice.clap
      ? 0.3
      : 1.0;
  final late = 0.007 * wide * rnd.nextDouble() * rnd.nextDouble();
  final db = 1.8 * wide * (rnd.nextDouble() + rnd.nextDouble() - 1);
  return (late, db);
}

/// The percussion track for [hits] (interleaved stereo, [frames] long):
/// each sound at its gain (the snare at [snareDb] more, and [hitDb] more
/// where given), choked at its [PercHit.maxLen] with a 4 ms fade (a
/// recording, still ringing there: 15 ms), then high-passed at 150 Hz so
/// the layer adds no low end under the kicks. [byHand] plays it as [percHand].
Float32List buildPercTrack(
  List<PercHit> hits,
  Float32List Function(PercHit h) percFor,
  int frames,
  int sr, {
  double snareDb = 0,
  double Function(PercHit h)? hitDb,
  bool pan = false,
  bool byHand = false,
}) {
  final track = Float32List(2 * frames);
  final fade = (0.004 * sr).round();
  final liveFade = (0.015 * sr).round();
  final snareGain = math.pow(10, snareDb / 20).toDouble();
  for (final h in hits) {
    final s = percFor(h);
    final (late, handDb) = byHand ? percHand(h) : (0.0, 0.0);
    final s0 = ((h.t + late) * sr).round();
    final len = math.min(s.length ~/ 2, (h.maxLen * sr).round());
    final f = h.recording == null ? fade : math.max(1, math.min(liveFade, len));
    final extra = (hitDb?.call(h) ?? 0.0) + handDb;
    final g0 =
        h.gain *
        (h.voice == PercVoice.snare ? snareGain : 1) *
        (extra == 0 ? 1 : math.pow(10, extra / 20).toDouble());
    final (gl, gr) = pan && h.recording == null ? percPan(h.voice) : (1.0, 1.0);
    for (var n = 0; n < len; n++) {
      final i = s0 + n;
      if (i >= frames) break;
      if (i < 0) continue;
      var g = g0;
      if (n > len - f) g *= (len - n) / f;
      track[2 * i] += s[2 * n] * g * gl;
      track[2 * i + 1] += s[2 * n + 1] * g * gr;
    }
  }
  final hl = _Bq.highpass(150, 0.707, sr), hr = _Bq.highpass(150, 0.707, sr);
  for (var i = 0; i < frames; i++) {
    track[2 * i] = hl.run(track[2 * i]);
    track[2 * i + 1] = hr.run(track[2 * i + 1]);
  }
  return track;
}

/// Runs the music's low-pass [ramps] over the percussion [track] in place,
/// the way renderZaag runs them over the song: two one-pole sections at
/// the ramp's cutoff, starting from the signal itself, fading back to the
/// open sound over the ramp's last fifth. Outside the ramps it is left
/// as it is.
void percLowPass(Float32List track, int sr, List<FilterRamp> ramps) {
  if (ramps.isEmpty) return;
  final frames = track.length ~/ 2;
  for (final r in ramps) {
    final a = math.max(0, (r.start * sr).ceil());
    final b = math.min(frames, (r.end * sr).ceil());
    if (b <= a) continue;
    final y = [for (var c = 0; c < 4; c++) track[2 * a + c % 2].toDouble()];
    for (var i = a; i < b; i++) {
      final t = i / sr;
      final fc = math.min(r.hzAt(t), 0.45 * sr);
      final k = 1 - math.exp(-2 * math.pi * fc / sr);
      final open = ((r.progress(t) - 0.8) / 0.2).clamp(0.0, 1.0);
      for (var c = 0; c < 2; c++) {
        final v = track[2 * i + c].toDouble();
        y[c] += k * (v - y[c]);
        y[2 + c] += k * (y[c] - y[2 + c]);
        track[2 * i + c] = y[2 + c] * (1 - open) + v * open;
      }
    }
  }
}

/// Mean power (dB) of the first [len] seconds of [stereo] (an RMS level).
double percHitDb(Float32List stereo, int sr, {double len = 0.06}) {
  final n = math.min(stereo.length ~/ 2, (len * sr).round());
  var p = 0.0;
  for (var i = 0; i < n; i++) {
    p += stereo[2 * i] * stereo[2 * i] + stereo[2 * i + 1] * stereo[2 * i + 1];
  }
  return n == 0 ? -120 : 10 * math.log(p / (2 * n) + 1e-12) / math.ln10;
}

/// Where a lead-in snare (the intro's, a break tease's: [hits] outside the
/// kick [sections]) may play over [music] (interleaved stereo): only where
/// the song's 1-4 kHz, over the bar around the hit ([barSec]), is within
/// [kLeadInRangeDb] of the drop it leads into (its first 8 bars). Over a
/// quiet fade-in a lone snare sounds like a metronome: a lead-in starts at
/// the first of its hits from which the song stays that loud (the earlier
/// ones are left out). The hits in the kick parts stay as they are.
List<PercHit> audibleLeadIns(
  List<PercHit> hits,
  List<Section> sections,
  Float32List music,
  int sr,
  double barSec,
) {
  if (hits.isEmpty || sections.isEmpty) return hits;
  final secs = [...sections]..sort((a, b) => a.start.compareTo(b.start));
  bool inKicks(double t) =>
      secs.any((s) => t >= s.start - 0.01 && t < s.end + 0.01);
  if (hits.every((h) => inKicks(h.t))) return hits;
  // The song's 1-4 kHz (centre), as running power sums.
  final frames = music.length ~/ 2;
  final fs = [
    _Bq.highpass(1000, 0.707, sr),
    _Bq.highpass(1000, 0.707, sr),
    _Bq.lowpass(4000, 0.707, sr),
    _Bq.lowpass(4000, 0.707, sr),
  ];
  final cum = Float64List(frames + 1);
  for (var i = 0; i < frames; i++) {
    var v = (music[2 * i] + music[2 * i + 1]) * 0.5;
    for (final f in fs) {
      v = f.run(v);
    }
    cum[i + 1] = cum[i] + v * v;
  }
  double db(double t0, double t1) {
    final a = (t0 * sr).round().clamp(0, frames);
    final b = (t1 * sr).round().clamp(0, frames);
    if (b <= a) return -120;
    return 10 * math.log((cum[b] - cum[a]) / (b - a) + 1e-12) / math.ln10;
  }

  // Per kick part: its drop's level, and the first lead-in time kept.
  final from = <int, double>{};
  for (var k = 0; k < secs.length; k++) {
    final s = secs[k];
    final prevEnd = k > 0 ? secs[k - 1].end : double.negativeInfinity;
    final lead = [
      for (final h in hits)
        if (h.t < s.start - 0.01 && h.t >= prevEnd + 0.01) h.t,
    ]..sort();
    if (lead.isEmpty) continue;
    final drop = db(s.start, math.min(s.end, s.start + 8 * barSec));
    var keep = double.infinity;
    for (final t in lead.reversed) {
      if (db(t - barSec / 2, t + barSec / 2) < drop - kLeadInRangeDb) break;
      keep = t;
    }
    from[k] = keep;
  }
  return [
    for (final h in hits)
      if (inKicks(h.t) ||
          () {
            final k = secs.indexWhere((s) => h.t < s.start - 0.01);
            return k < 0 || h.t >= (from[k] ?? double.negativeInfinity) - 1e-6;
          }())
        h,
  ];
}

/// See [audibleLeadIns].
const kLeadInRangeDb = 15.0;

/// The dB a drop's snare goes up so it stands out of what plays around it
/// ([snareDb]: its 1.2-3 kHz over a 16th from the hit, at the level the kick
/// rule sets; [bedDb]: the song and kicks in that band at the snare's
/// steps, before the snare): to [kSnareOverBed] over the bed, at most
/// [kSnareLiftMaxDb] (the snare stays near the kick rule), never down.
double snareLiftDb(double snareDb, double bedDb) =>
    (kSnareOverBed - (snareDb - bedDb)).clamp(0.0, kSnareLiftMaxDb);

/// A snare 4.5 dB over the bed in its band reads as a step about 5.7 dB
/// over the bar's other 16ths (the reference: 6.3 to 7 dB)...
const kSnareOverBed = 4.5;

/// ...presence boosted (1.2-3 kHz, see [snareBright]) at most this much
/// (more sounds harsh)...
const kSnareBrightMaxDb = 6.0;

/// ...lifted at most this much over the kick rule (15 dB under a kick)...
const kSnareLiftMaxDb = 6.0;

/// ...and what those leave short, the song and kicks dip in that band
/// under each snare (see [snareDip]), by at most this much over the
/// snares' 16ths.
const kSnareDipMaxDb = 6.0;

/// The boost and the lift keep a snare's first 60 ms at least this far
/// under a kick hit's (the reference's snare sits 14-18 dB under; at 3-7
/// dB under it is harsh and leads the beat)...
const kSnareUnderKickDb = 8.0;

/// ...and its peaks, its accents included, this far over the kicks' (under
/// them: past the kicks' peaks the limiter ducks the whole mix by a dB or
/// two on every snare).
const kSnarePeakOverKickDb = 0.0;
