// Zaagify percussion: the dembow snare between the kicks (16th steps 3, 6,
// 11 and 14 of every kick bar, the reggaeton "tsk..tsk....tsk..tsk"), and
// with [Percussion.full] a rim, a shaker and 808-conga fills.
//
// Synthesis: drum-machine voices made from seeded noise and sines, so every
// render sounds the same and nothing has to ship as samples.
// Planning: [planPerc] lays the hits on each kick part's kick grid AFTER the
// kicks are final (it reads them, never moves them), from its own dice.
// Rendering: renderZaag builds a perc track from [PercHit]s (see
// [percKit]) and mixes it under the kicks after their level match, so the
// kick level, its rules and every existing mix stay as they are.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/zaag/zaag_render.dart';

/// The sounds of the percussion layer.
enum PercVoice { snare, rim, shaker, conga }

/// One percussion hit.
class PercHit {
  final double t; // seconds

  /// Level against a plain snare hit (1 = the snare in a bar with kicks).
  final double gain;
  final PercVoice voice;

  /// Round-robin variant (0 or 1): two takes of the same sound, so a
  /// repeating cell doesn't sound like a machine gun.
  final int variant;

  /// The tuned part's pitch: the snare's body, the conga's note.
  final double pitchHz;

  /// Seconds the hit may ring (choked at the next hit of its voice).
  final double maxLen;
  const PercHit(
    this.t,
    this.gain,
    this.voice, {
    this.variant = 0,
    this.pitchHz = 0,
    this.maxLen = 0.25,
  });

  PercHit copyWith({double? gain, int? variant, double? maxLen}) => PercHit(
    t,
    gain ?? this.gain,
    voice,
    variant: variant ?? this.variant,
    pitchHz: pitchHz,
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

/// The sound of each [PercHit], made on first use and kept ([semitones]:
/// a fractional pitch shift the song got, e.g. "sped up", put on the tuned
/// voices).
Float32List Function(PercHit h) percKit({
  int sr = 44100,
  double semitones = 0,
}) {
  final cache = <String, Float32List>{};
  final ratio = math.pow(2, semitones / 12).toDouble();
  return (h) {
    final hz = h.pitchHz * ratio;
    final v = h.variant & 1;
    return cache.putIfAbsent(
      '${h.voice.index}:$v:${hz.toStringAsFixed(1)}',
      () => switch (h.voice) {
        PercVoice.snare => dembowSnare(v, pitchHz: hz > 0 ? hz : 195, sr: sr),
        PercVoice.rim => rim(v, sr: sr),
        PercVoice.shaker => shaker(v, sr: sr),
        PercVoice.conga => conga808(hz > 0 ? hz : 220, sr: sr),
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
  // (at most 0.25 s), a silent gap or the end.
  final count = <PercVoice, int>{};
  final result = <PercHit>[];
  for (var n = 0; n < kept.length; n++) {
    final h = kept[n];
    var len = 0.25;
    for (var m = n + 1; m < kept.length; m++) {
      if (kept[m].voice == h.voice) {
        len = math.min(len, kept[m].t - h.t);
        break;
      }
      if (kept[m].t - h.t >= len) break;
    }
    for (final s in silent) {
      if (s.start > h.t) len = math.min(len, s.start - h.t);
    }
    if (endTime != null) len = math.min(len, endTime - h.t);
    final v = count[h.voice] = (count[h.voice] ?? -1) + 1;
    result.add(h.copyWith(variant: v & 1, maxLen: math.max(0.0, len)));
  }
  return (hits: result, bars: bars);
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
/// the kick bars [bars] into the 16 steps of a bar: per bar, each step's
/// strongest onset within half a step of it, summed over the bars.
Float64List songStepOnsets(
  Float32List stereo,
  int sr,
  List<Section> bars, {
  double lo = 2500,
  double hi = 12000,
}) {
  if (bars.isEmpty) return Float64List(16);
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
  final steps = Float64List(16);
  for (final b in bars) {
    final len = b.end - b.start;
    if (len <= 0) continue;
    // Each step's strongest onset within half a step of it.
    final half = len / 32;
    for (var st = 0; st < 16; st++) {
      final t = b.start + len * st / 16;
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

/// The percussion track for [hits] (interleaved stereo, [frames] long):
/// each sound at its gain (the snare at [snareDb] more), choked at its
/// [PercHit.maxLen] with a 4 ms fade, then high-passed at 150 Hz so the
/// layer adds no low end under the kicks.
Float32List buildPercTrack(
  List<PercHit> hits,
  Float32List Function(PercHit h) percFor,
  int frames,
  int sr, {
  double snareDb = 0,
}) {
  final track = Float32List(2 * frames);
  final fade = (0.004 * sr).round();
  final snareGain = math.pow(10, snareDb / 20).toDouble();
  for (final h in hits) {
    final s = percFor(h);
    final s0 = (h.t * sr).round();
    final len = math.min(s.length ~/ 2, (h.maxLen * sr).round());
    final g0 = h.gain * (h.voice == PercVoice.snare ? snareGain : 1);
    for (var n = 0; n < len; n++) {
      final i = s0 + n;
      if (i >= frames) break;
      if (i < 0) continue;
      var g = g0;
      if (n > len - fade) g *= (len - n) / fade;
      track[2 * i] += s[2 * n] * g;
      track[2 * i + 1] += s[2 * n + 1] * g;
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
