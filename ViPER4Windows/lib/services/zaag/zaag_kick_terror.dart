// The terror kicks: six flavors of one idea, each a full kick on every half
// beat. Every one of them has two parts. First a block: a screech or a burst
// of noise, right on the grid, while the low tone of the kick before dies
// away under it. Then the low tone comes back with a fall and holds the note
// at full level up to the next kick, and it chops the highs twice per wave.
//
// Rules they keep: only the low tone falls, the screeches and the noise stand
// on fixed pitches; the low end is mono; the low wave and the highs go through
// one clip, and it is the low wave in front of a clip that opens and closes
// the highs, never a rhythm of their own. Nothing is read from a file, and
// the same strike gives the same samples.
//
// The numbers of the tones were found by a search against levels per band and
// moment, the shape of the chop and the fall of the low tone, not set one by
// one: what a single one of them does is written at [_Tone].

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';

/// The character of one terror kick.
class _Tone {
  /// How long the block of highs at its start is, ms.
  final double blockMs;

  /// The end of the low tone of the kick before, which goes on over the hit:
  /// its level there in front of the clip (dB), how fast it dies away (dB per
  /// ms), and how many Hz it is off the note it was cut on.
  final double tailDb, tailFall, tailOver;

  /// The low tone: its points in time (ms after the hit; it starts at the
  /// first one), how many Hz it is over the note there and its level in front
  /// of the clip, dB.
  final List<double> lowMs, over, low;

  /// The phase the low tone starts in, in turns, and how far its wave leans to
  /// one side of the clip.
  final double lowTurn, lean;

  /// The knee of the clip: 2 is soft, 10 nearly a wall. How far its flat tops
  /// sink (a high-pass, Hz), and how much the highs are lifted after it, dB.
  final double clipHard, droopHz, lift;

  /// The share of the highs that goes around the clip (0 to 1): it is not
  /// chopped by the low wave.
  final double around;

  /// How much louder than heard the low wave stands in front of the clip where
  /// it meets the highs, once the block is over, dB: how narrow the gaps are
  /// through which they pass.
  final double chop;

  /// How far ahead of the low wave its gaps are, in turns.
  final double ahead;

  /// How much of the highs starts anew with every wave of the low tone once
  /// the block is over (0 to 1): it is this that makes them a growl on the
  /// note and not a hiss.
  final double lock;

  /// The points in time of the highs, ms.
  final List<double> highMs;

  /// The steady tones of the highs: their pitches, their levels against each
  /// other (dB), how far their phase wanders (radians), and the level of all
  /// of them at each of [highMs], dB.
  final List<double> voiceHz, voiceDb, voice;
  final double wander;

  /// The noise of the highs: one list per band of [_gritHz], its level at each
  /// of [highMs], dB.
  final List<List<double>> grit;

  /// How loud the noise on the sides is against that in the middle, dB: 500
  /// to 1000 Hz, up to 3 kHz, and over that. The steady tones have no sides.
  final List<double> wide;

  /// How much of its noise is new in every take, against all of it: a steady
  /// screech comes back nearly the same, a rough block never does.
  final double fresh;

  const _Tone({
    required this.blockMs,
    required this.tailDb,
    required this.tailFall,
    required this.tailOver,
    required this.lowMs,
    required this.over,
    required this.low,
    required this.lowTurn,
    required this.lean,
    required this.clipHard,
    required this.droopHz,
    required this.lift,
    required this.around,
    required this.chop,
    required this.ahead,
    required this.lock,
    required this.highMs,
    required this.voiceHz,
    required this.voiceDb,
    required this.voice,
    required this.wander,
    required this.grit,
    required this.wide,
    this.fresh = 0.3,
  });
}

extension on _Tone {
  /// How many turns its low tone on [note] Hz makes up to [ms] after the hit,
  /// and how many Hz it is over the note there.
  (double, double) endAt(double ms, double note) {
    var turns = 0.0, at = lowMs[0], o = over[0];
    for (var i = 1; i < lowMs.length && at < ms; i++) {
      final to = math.min(ms, lowMs[i]);
      final o2 = o + (over[i] - o) * (to - at) / (lowMs[i] - at);
      turns += (note + (o + o2) / 2) * (to - at) / 1000;
      at = to;
      o = o2;
    }
    if (ms > at) turns += (note + o) * (ms - at) / 1000;
    return (turns, o);
  }
}

/// The typical one: grit from end to end.
const _drive = _Tone(
  blockMs: 30,
  tailDb: -2.5,
  tailFall: 0.077,
  tailOver: 1,
  lowMs: [22, 26, 30, 34.9, 41, 51, 65.8, 91.4, 131, 191.2],
  over: [112, 112, 46, 21, 22.3, 7, 2, 0.1, 0, 0],
  low: [-8.3, -3.9, 0.5, 1.6, 5.5, 4, -1.1, -0.9, 4.6, 7.3],
  lowTurn: 0.747,
  lean: 0.064,
  clipHard: 11.5,
  droopHz: 3,
  lift: 12,
  around: 0.564,
  chop: -0.7,
  ahead: 0.133,
  lock: 0.72,
  highMs: [0, 9.3, 29, 50.5, 66.9, 88.9, 131, 135.2],
  voiceHz: [640, 1745, 1130, 2803],
  voiceDb: [0.5, -2.5, -7.2, -4.4],
  voice: [-11.3, -4.4, -23.4, -60, -16.9, -17.3, -4.8, -10.4],
  wander: 1.3,
  grit: [
    [-11.4, -8.7, -26.8, -14.7, 1.8, -46.5, -4.2, -4.3],
    [-60, -27.5, -6.1, -12.6, -15.3, -24.6, -58.6, -55.9],
    [-31.5, -29.1, -29.6, -33, -28.3, -13.3, -12.8, -17.2],
    [-59.5, -24.3, -5.5, -21.7, -11.6, -24.5, -24.3, -24.4],
    [-46.4, -24.3, -11.6, -9.1, -4.2, -9.1, -28.4, -28.5],
    [-38.4, -60, -36.2, -38.2, -33.4, -31, -28.8, -28.6],
    [-34, -42.4, -47.8, -29.3, -19.2, -19.1, -15.8, -15.8],
    [-9.2, -13.7, -21.1, -23.5, -17.7, -18.4, -20.8, -22.9],
    [-18.1, -16.2, -15.1, -15, -18, -24.5, -10.8, -10.6],
    [-6.9, -14.7, -10.1, -13, -17.3, -18.6, -19.8, -16.9],
  ],
  wide: [-11, -7, -5],
  fresh: 0.22,
);

/// A longer fall and a wider grit.
const _driveFall = _Tone(
  blockMs: 38,
  tailDb: 8,
  tailFall: 1.138,
  tailOver: -5.5,
  lowMs: [11, 14, 20.7, 30, 34.1, 46, 58, 74, 90, 101, 180.2],
  over: [386.5, 386.5, 253.5, 118, 137.5, 97.5, 47.5, 24.5, 6.5, 0.3, 0],
  low: [1.9, -8.5, -5, -6, -8.3, -2.6, 4, 6.9, 7.1, 4.1, 5.1],
  lowTurn: 0.714,
  lean: 0.088,
  clipHard: 2,
  droopHz: 14.2,
  lift: 7,
  around: 0.52,
  chop: -5.4,
  ahead: 0.15,
  lock: 0.36,
  highMs: [0, 12, 34, 37, 98.2, 102.1, 115.9, 185.6],
  voiceHz: [1769, 769, 1425],
  voiceDb: [2.8, 3.1, 0.5],
  voice: [-14.7, -12, -19, -20.4, -18.7, -15.8, -16.8, -19.6],
  wander: 3,
  grit: [
    [-35.2, -56.6, -58.2, -59.7, -20.3, -4.7, -12.8, -6.3],
    [-36.9, -52.8, -46.8, -16.8, -14.5, -19.9, -40.2, -60],
    [-56.9, -10.4, -13.5, -9.9, -23.1, -24, -32.4, -32.1],
    [-28.8, -24, -18.1, -17, -18.8, -25.6, -32.9, -54.4],
    [-17.6, -22.8, -23.2, -17.7, -8.1, -15.2, -10.8, -10.3],
    [-28.1, -25.4, -22.1, -17.6, -14.3, -19.9, -25.3, -25.5],
    [-24.8, -12, -15.7, -18.3, -19.9, -5.7, -13.3, -20.5],
    [-13.3, -13.3, -21.8, -24.8, -12.6, -16.7, -20, -19.2],
    [-14.1, -17.1, -13.8, -13.3, -18.4, -17.9, -14.5, -14.6],
    [-12, -15.8, -12.1, -18.7, -12.2, -13.9, -15, -20.3],
  ],
  wide: [-3, -3, -3],
  fresh: 0.3,
);

/// A rough low growl in the block.
const _driveGrowl = _Tone(
  blockMs: 60,
  tailDb: 6.2,
  tailFall: 0.341,
  tailOver: 1.1,
  lowMs: [22, 24, 40, 56, 66.8, 81.1, 95.2, 110.9, 119.9, 129, 180.3],
  over: [-8.6, -11.6, -1.4, 8.5, 36.5, 17.5, 15.5, 10.5, 2.5, 0, 0],
  low: [-8.4, 0.8, -9.9, -3.2, 2, 5.9, 0.4, 5.5, 8, -1.2, 3.8],
  lowTurn: 0.183,
  lean: -0.057,
  clipHard: 2,
  droopHz: 4.9,
  lift: 3.2,
  around: 0.173,
  chop: 2.2,
  ahead: 0.032,
  lock: 0.12,
  highMs: [0, 18.5, 29.8, 45.1, 94.3, 99.8, 131.9, 185.4],
  voiceHz: [414, 505, 600, 899],
  voiceDb: [-19.7, -17.3, -1.1, -2.2],
  voice: [-60, -10.4, -8.1, -31.9, -34.5, -47.8, -13.8, 3],
  wander: 1.87,
  grit: [
    [-60, -12.4, -18.1, -4.3, -13.2, 1, -20.2, -19.8],
    [-57.6, -28.1, -18.5, -45.7, -48.5, -55.3, -17.6, -17.9],
    [-59.8, 0.8, -25.4, -40.6, -34.6, -30.2, -47.2, -59.5],
    [-9.6, -30.8, -47.3, -8.2, -12.7, -22, -37.3, -60],
    [-10.3, -24.3, -37.1, -46.4, -23.9, -11.9, -31.4, -60],
    [-28.3, -33, -17.5, -19.6, -26, -27, -14.7, -44.9],
    [-20.7, -27.2, -40.7, -43.1, -49.8, -33.3, -25.7, -19.5],
    [-30.3, -33.5, -48.3, -60, -48.6, -60, -29.2, -28.2],
    [-9.9, -19.7, -17.3, -19.1, -18.2, -9.7, -14.2, -10.4],
    [-10.4, -16.7, -21, -17.9, -20.1, -22.9, -17.4, -16.3],
  ],
  wide: [-10, -5, -5],
  fresh: 0.25,
);

/// The typical one: nearly a sine, with a thin tone at 850 Hz.
const _sub = _Tone(
  blockMs: 55,
  tailDb: 8,
  tailFall: 0.541,
  tailOver: 1.2,
  lowMs: [47.4, 50.4, 57, 68.3, 76, 88, 100.1, 116.2, 185],
  over: [46.8, 47.5, 44.8, 33.8, 25.8, 11.8, 2.8, 0, 0],
  low: [-1.3, -12.3, -6.9, 3, 0.2, 3.3, 2.5, 2.1, 0.9],
  lowTurn: 0.02,
  lean: 0.106,
  clipHard: 3.16,
  droopHz: 3,
  lift: 12,
  around: 0.278,
  chop: 0.3,
  ahead: 0.134,
  lock: 0.89,
  highMs: [0, 10.8, 49.7, 62.3, 78.1, 89.1, 136.1, 189.6],
  voiceHz: [854, 674],
  voiceDb: [1, -2.9],
  voice: [-11, -17.9, -16.6, -18.1, -15.8, -18.2, -18.5, -17.3],
  wander: 0.56,
  grit: [
    [-60, -41.7, -13.7, -8.4, -60, -56.4, -8.5, -19.4],
    [-50.9, -44.5, -57.1, -56.6, -23.7, -16, -60, -56.4],
    [-56.9, -54.2, -25.7, -6.1, -22.9, -25.4, -38.6, -47],
    [-28.8, -13, -26.5, -57, -12.7, -10.1, -14.5, -12.3],
    [-15.9, -31.8, -39.6, -58.6, -26.2, -15.9, -21.7, -18.5],
    [-36.1, -59.9, -25.7, -18.7, -25, -30.8, -35.9, -37.7],
    [-26, -24.6, -24.8, -26.3, -27.8, -28.7, -24, -24.1],
    [-12.1, -22.5, -30.7, -26.2, -22.1, -16.1, -16.9, -22.6],
    [-37.2, -14.4, -17, -15.8, -22.1, -16.6, -16, -15.7],
    [-13.6, -21.4, -27.3, -19.3, -13.8, -15, -17.6, -17.8],
  ],
  wide: [-19, -7, -6],
  fresh: 0.28,
);

/// A brighter tone with clear overtones.
const _subBright = _Tone(
  blockMs: 72,
  tailDb: 2.3,
  tailFall: 0.144,
  tailOver: 1.1,
  lowMs: [62, 66, 69, 82, 105.3, 128.4, 151.3, 185.3],
  over: [40.1, 30.3, 19.7, 15.7, 7.7, 3.7, -0.1, 0],
  low: [-8.9, -7.9, -4.4, 4.6, 3.8, 3.6, 1.6, 2.1],
  lowTurn: 0.182,
  lean: -0.133,
  clipHard: 3.79,
  droopHz: 3,
  lift: 10.9,
  around: 0.215,
  chop: 7.7,
  ahead: -0.002,
  lock: 0.39,
  highMs: [0, 8.3, 47.5, 79.1, 83, 101.9, 113.1, 165.8],
  voiceHz: [636, 2023, 1305, 3189],
  voiceDb: [1.2, -6.2, -12.6, -8.4],
  voice: [-9.5, -7.6, -9, -3.6, -5.4, -7, -7.3, -6.3],
  wander: 0.62,
  grit: [
    [-42.4, -24.3, -52.3, -36.8, -28.5, -21.4, -20.9, -20.3],
    [-46.4, -40.7, -47.2, -42.2, -34.2, -33.2, -32.8, -32.7],
    [-25.2, -24.8, -26.6, -19.6, -11.7, -17.9, -17.7, -18.5],
    [-55.1, -23.6, -16.8, -17.1, -5.3, -11.7, -13.3, -13.8],
    [-54.2, -35.8, -28, -18.5, -9.1, -11, -21.9, -13.6],
    [-28, -28.9, -23, -23.6, -29, -30.9, -25.8, -21],
    [-19.2, -26.1, -29.5, -24.4, -18, -21.2, -26.5, -29.3],
    [-19.7, -17.3, -19.8, -20.8, -17.1, -20.9, -20.7, -19.6],
    [-41.6, -51.5, -31.8, -28.7, -27.4, -31.6, -34.5, -35],
    [-52, -47.7, -48.3, -60, -41, -50, -49.6, -56.1],
  ],
  wide: [-19, -18, -18],
  fresh: 0.22,
);

/// The buzz: the highs are single clicks on the low wave.
const _subBuzz = _Tone(
  blockMs: 44,
  tailDb: -3.6,
  tailFall: 0.163,
  tailOver: 2.5,
  lowMs: [27.1, 34, 40, 46, 53, 60, 78.3, 92, 178.6],
  over: [30.4, 51.4, 53.5, 30.4, 12.3, 6.4, 4.4, 0.4, 0],
  low: [-2.4, -4.9, -5.8, -1.7, -1.4, 5.8, 2.1, 3.1, 3],
  lowTurn: 0.358,
  lean: -0.202,
  clipHard: 11.65,
  droopHz: 3,
  lift: 5.2,
  around: 0.06,
  chop: 0,
  ahead: 0.15,
  lock: 0.92,
  highMs: [0, 7.2, 42.6, 46.5, 55.1, 104.5, 119, 161.2],
  voiceHz: [952, 2718, 684],
  voiceDb: [0.4, -10.8, -9.9],
  voice: [-47.9, -6.3, -4.4, -52.1, -30.7, -25, -11.9, -10.1],
  wander: 0.92,
  grit: [
    [-60, -58.9, -8, 4.4, -4.4, -4.7, -12.4, -12.9],
    [-55.9, -9.1, -22.2, -11.9, -23.6, -32.3, -35.8, -55.8],
    [-55.9, -32.5, -16.8, -2.5, -19.6, -28, -50.6, -59.5],
    [-58.3, -30.4, -23.6, -18.6, -15.4, -24.5, -22.7, -20],
    [-12.7, -18.2, -23.9, -44.3, -41.4, -29.5, -16.8, -17.2],
    [-33.9, -40.9, -32.7, -26.8, -22, -26.5, -30.6, -30.3],
    [-24.9, -29.2, -30, -34, -43.9, -43.2, -32.7, -28.7],
    [-15.5, -13.4, -23.3, -32.5, -41.6, -29.6, -18.6, -17.1],
    [-23.2, -16.9, -15.8, -16.6, -23.1, -27.5, -17.7, -16.6],
    [-8.3, -14.5, -18.8, -16.7, -9.5, -19.8, -12.9, -10.7],
  ],
  wide: [-31, -32, -42],
  fresh: 0.1,
);

/// The typical one, at 1200 Hz.
const _screech = _Tone(
  blockMs: 58,
  tailDb: -8.7,
  tailFall: 0.087,
  tailOver: -12.4,
  lowMs: [34, 40.1, 45, 51, 66.5, 78, 94.5, 120.6, 144],
  over: [57.1, 62.6, 47, 30, 25, 18, 12, 3, 0],
  low: [-2.1, -8.5, -9, -0.4, -0.1, -0.8, 6.9, 6.2, 2.3],
  lowTurn: 0.892,
  lean: -0.095,
  clipHard: 12,
  droopHz: 3,
  lift: 6.1,
  around: 0.073,
  chop: 2.5,
  ahead: 0.101,
  lock: 0.56,
  highMs: [0, 3, 39, 56.9, 75.5, 99.6, 136.8, 149.6],
  voiceHz: [1199, 2472, 3554, 6262, 8390],
  voiceDb: [0.6, -14.1, -14.7, -16.8, -20],
  voice: [-1.4, -5, -3.4, -5.1, -8.4, -1.6, -14.6, -13.6],
  wander: 0.91,
  grit: [
    [-16.4, -26.9, -30.3, -9.5, 2.5, -2.6, 4.5, -1.6],
    [-42.8, -43.2, -29.6, -18.4, -11.4, -8.8, -33.2, -60],
    [-8.6, -10.2, -31.5, -29.5, -23.9, -16.9, -42.4, -59.4],
    [1.7, -10.1, -10.2, -15.9, -8.6, -15.6, -34.4, -38.7],
    [-8.4, -19.1, -17.5, -15.7, -19.9, -15.6, -17.4, -13.9],
    [-59.9, -59, -16.4, -10.3, -16.8, -25.9, -22.7, -18.3],
    [-60, -60, -22.9, -17, -31, -32.2, -29.1, -29.3],
    [-34.9, -41.7, -11.5, -24.9, -34.5, -49.7, -51.7, -30],
    [-27.5, -20.5, -20.1, -19.5, -48.2, -58.7, -60, -52],
    [-14.3, -14.1, -11.9, -14.2, -13.6, -25.4, -59.8, -30.4],
  ],
  wide: [-26, -35, -44],
  fresh: 0.1,
);

/// A low screech.
const _screechLow = _Tone(
  blockMs: 72,
  tailDb: -3.6,
  tailFall: 0.062,
  tailOver: -6,
  lowMs: [50, 53, 61.2, 73.3, 76.3, 95.2, 117.1, 145.6, 181],
  over: [30.6, 21.5, 37.3, 24.5, 8.3, 2.3, 0.3, 0, 0],
  low: [-13, -2.9, -0.2, -1.1, -5.4, 6.6, 4.3, 1.2, 1.2],
  lowTurn: 0.603,
  lean: 0.069,
  clipHard: 12,
  droopHz: 6.1,
  lift: 5.5,
  around: 0,
  chop: -3.3,
  ahead: -0.126,
  lock: 0.16,
  highMs: [0, 6.7, 16.1, 65.7, 85.9, 102.9, 166.2, 184.4],
  voiceHz: [672, 1412, 2036, 2849],
  voiceDb: [2.4, -7.8, -16.4, -16.8],
  voice: [7.4, -9.3, -4.5, -1.2, -12.3, -18.7, -13.6, -3.9],
  wander: 0.53,
  grit: [
    [-15.7, -19.1, -3.4, -28.1, -4.6, -4.9, -2.6, -3],
    [-25, -20.3, -13.5, -6.7, -10.4, -12, -19.7, -12.2],
    [-24.3, -24.2, -24.4, -26.8, -20.2, -13.3, -24.4, -24.7],
    [-9.6, -14.5, -20.2, -24.4, -22.9, -21.9, -16.6, -12.5],
    [-0.6, -16.2, -17, -16.4, -15.9, -18, -21.2, -14.4],
    [-24.5, -24.7, -26.3, -28.6, -32.4, -41.4, -31, -30.1],
    [-25.3, -27.6, -28.3, -30.3, -32.4, -28.2, -22, -21.3],
    [-16.6, -20.5, -20.4, -17.2, -21.6, -25.2, -24.4, -24.9],
    [-13.1, -27.7, -18.1, -16.8, -25.1, -22.7, -19.2, -19.6],
    [-8.3, -22.8, -18.7, -18.9, -17.6, -16.9, -16.9, -18.8],
  ],
  wide: [-16, -10, -10],
  fresh: 0.12,
);

/// A high screech.
const _screechHigh = _Tone(
  blockMs: 70,
  tailDb: -9.5,
  tailFall: 0.241,
  tailOver: 20,
  lowMs: [43.4, 50.2, 60.9, 71.3, 75.8, 95.6, 114.3, 146, 163.4],
  over: [30, 30, 38, 23.2, 7, 15, 10, 2, 0],
  low: [-3.3, -5.7, -11.4, 2.3, 4.8, 6.6, 4.8, 3.1, 5.6],
  lowTurn: 0.062,
  lean: 0.061,
  clipHard: 12,
  droopHz: 19.9,
  lift: 4.3,
  around: 0.237,
  chop: 4.6,
  ahead: 0.013,
  lock: 0.43,
  highMs: [0, 12.6, 29, 68.2, 89, 95.5, 117.8, 164.5],
  voiceHz: [1697, 1133, 2997, 4854, 635],
  voiceDb: [-1.1, -11.7, -12.2, -15.2, -17.5],
  voice: [-6.1, -6.6, -7.2, -3.6, -13.2, -22.5, -16.9, -16.2],
  wander: 0.87,
  grit: [
    [-30.7, -12.2, -10.4, -15.4, -2, 1.7, -10.7, -0.7],
    [-51.3, -59.3, -35.2, -33.1, -4.2, 3, -9.4, -10.7],
    [-40.4, -6.4, -19.4, -10.5, -14.9, -4.2, -16.8, -19.2],
    [-28.2, -25.1, -21.3, -12.7, -17.2, -27.5, -31.4, -31.5],
    [-57, -26, -15.4, -17.7, -22.3, -22.6, -21.4, -21.5],
    [-29.4, -19.4, -19.3, -19.4, -21.9, -22.5, -19.6, -19.8],
    [-13.6, -27.7, -27.4, -27.2, -24.6, -23.2, -22, -20.1],
    [-27.4, -23.9, -20.5, -16.2, -19.5, -23.8, -29.6, -30],
    [-21.6, -20.6, -19.4, -16.8, -24.8, -29.5, -37.1, -44.5],
    [-16.9, -15.6, -16.3, -13.5, -12.6, -16.2, -21.1, -17.7],
  ],
  wide: [-16, -19, -10],
  fresh: 0.12,
);

/// The typical one: a narrow band around 950 Hz.
const _pulse = _Tone(
  blockMs: 33,
  tailDb: -7.5,
  tailFall: 0.239,
  tailOver: -4.5,
  lowMs: [28, 31, 37, 43.2, 54, 65, 84, 97.6, 108, 182.9],
  over: [34.2, 33.3, 49.2, 49.2, 32.2, 24.2, 13.2, 5.2, 0.7, 0],
  low: [-10.2, -3.7, 2.9, 0.1, 1.8, 0, -0.1, -0.5, -1.4, 1.5],
  lowTurn: 0.407,
  lean: -0.041,
  clipHard: 2,
  droopHz: 3,
  lift: 6.6,
  around: 0.327,
  chop: 4.1,
  ahead: 0.063,
  lock: 0.44,
  highMs: [0, 8.6, 36.1, 39.1, 54.7, 88.9, 128.2, 170.2],
  voiceHz: [951, 899, 1724, 2752, 799],
  voiceDb: [-0.8, -2.5, -14.9, -13.8, -9.2],
  voice: [-13.2, -5.6, -3.8, -11.4, -9.6, -3, -5.7, -5.1],
  wander: 0.56,
  grit: [
    [-6.4, -28.4, -60, -45.3, 1.6, -4.6, -29, -7],
    [-60, -39.6, 3.4, -1.1, -4.2, -12.5, -3.9, -13.8],
    [-51, -9.6, -15.6, -39.8, -60, -17.4, -46.6, -52.4],
    [-21.1, -21.1, -22.5, -24.2, -26.7, -22.2, -33.1, -57.3],
    [-30.8, -21.4, -14.6, -13.8, -13.2, -12.6, -18.7, -17.6],
    [-58, -37.8, -22, -22.4, -25.1, -12.2, -12.6, -10.3],
    [-25, -26, -45.5, -59.7, -55.6, -34, -30.7, -31],
    [-17.4, -18.8, -19.6, -22.2, -19.6, -16.8, -16.2, -16.2],
    [-31.2, -23.7, -15.9, -12.4, -15.1, -8.7, -11.5, -9.6],
    [-10.1, -11.9, -10.3, -17.1, -11.7, -11.8, -11, -10.9],
  ],
  wide: [-10, -7, -5],
  fresh: 0.26,
);

/// The growl: a tone at 450 Hz over most of the kick, which lets go early
/// enough for the low tone to be on its note before the next one.
const _pulseGrowl = _Tone(
  blockMs: 30,
  tailDb: 1.5,
  tailFall: 0.524,
  tailOver: 20,
  lowMs: [42, 60, 85.7, 100, 106, 113, 121, 130, 140, 185],
  over: [14.5, 3.7, -1.1, -1.6, 53.5, 30.7, 22, 10, 1.5, 0],
  low: [-4.3, 2.4, -0.9, -7.6, -9, -1, 2, 6, 4, 5],
  lowTurn: 0.297,
  lean: -0.355,
  clipHard: 3.93,
  droopHz: 11.6,
  lift: 9.1,
  around: 0.211,
  chop: -20,
  ahead: -0.15,
  lock: 0.08,
  highMs: [0, 17.5, 44.6, 101, 128, 133, 141, 155],
  voiceHz: [449, 868, 957, 1735],
  voiceDb: [-1.3, -15.7, -24.3, -16],
  voice: [-12.1, -1.7, -6.7, -4.4, -1.1, 0.4, -44.7, -50.3],
  wander: 0.83,
  grit: [
    [-44.3, -58.9, -35.6, -33.7, -57.7, -37.4, -43.6, -15.3],
    [-20.9, -49.3, -24, -24.1, -20.5, -6.6, -60, -44],
    [-3.4, -23.7, -27, -59.3, -33.5, -19.8, -29.2, -29.7],
    [-58.4, -32.1, -26.4, -58.5, -46.8, -27.6, -22.5, -22],
    [-30.9, -14.9, -32.2, -57.5, -28.6, -19.9, -23.8, -25.8],
    [-26.2, -31.2, -34.8, -19.8, -25.1, -30.7, -32.5, -32.7],
    [-21.9, -22.7, -26.8, -22.6, -28.9, -28.5, -28.3, -28.6],
    [-18.3, -48.2, -54.6, -41.1, -41.4, -44.1, -56.8, -58.9],
    [-26.4, -25.4, -25.4, -21.4, -23.1, -28.9, -31.9, -33],
    [-12.8, -13.6, -15.2, -14.1, -12.7, -10.3, -36.3, -53.6],
  ],
  wide: [-18, -22, -18],
  fresh: 0.13,
);

/// The typical one: broad noise around 1300 Hz.
const _gate = _Tone(
  blockMs: 77,
  tailDb: 3.3,
  tailFall: 0.295,
  tailOver: -7.6,
  lowMs: [70, 73, 79, 86, 109.4, 133.8, 158.3],
  over: [-3.8, -1, 6, 5, 3, 0.6, 0],
  low: [-1.5, -4.5, 0.7, 6.7, 8.9, 8.7, 5.5],
  lowTurn: 0.999,
  lean: 0.043,
  clipHard: 2.57,
  droopHz: 6.5,
  lift: 10.5,
  around: 0.439,
  chop: 24,
  ahead: -0.047,
  lock: 0.46,
  highMs: [0, 12.8, 46.6, 67.7, 79.2, 94.8, 133.9, 136.9],
  voiceHz: [1271, 1878, 1015],
  voiceDb: [-0.3, -5.3, -3.2],
  voice: [-21.6, -10, -11.2, -12.3, -26.9, -42, -23.9, -14.3],
  wander: 1.63,
  grit: [
    [-42, -22.6, -14.1, -26.4, -0.4, -12.1, -15.9, -4],
    [-26.2, -16.5, -25.3, -14.9, -15.4, -20.2, -24.2, -10.7],
    [-56.9, -25.3, -20.3, -15.8, -28.1, -34.4, -32.5, -32.8],
    [-16.3, -22, -10.8, -14.1, -25, -30.4, -24.9, -9.2],
    [-15.8, -18.8, -16.6, -14.1, -15.2, -30.6, -25.7, -26.1],
    [-49, -52.1, -24.6, -39.6, -49.2, -50.7, -31.3, -29.9],
    [-32.6, -33.8, -34.9, -35.7, -60, -60, -31.1, -31.1],
    [-22.4, -20.9, -23.1, -25.5, -27.7, -30.4, -23.7, -27],
    [-23.4, -22, -21.2, -21.6, -29.6, -48.6, -25.4, -20.7],
    [-17.4, -20.1, -21.4, -19.2, -23.6, -28, -29.1, -29.2],
  ],
  wide: [-15, -15, -5],
  fresh: 0.17,
);

/// A tone instead of the noise.
const _gateTone = _Tone(
  blockMs: 57,
  tailDb: -8.9,
  tailFall: 0.147,
  tailOver: -1.4,
  lowMs: [52, 58, 61.1, 69.2, 81.3, 89.6, 107.7, 143.4],
  over: [15.9, 25, 34.6, 17.7, 3.6, 3, 0.8, 0],
  low: [-13.7, -6, 0.9, 7, 5.7, 7.6, 4.2, 4.3],
  lowTurn: 0.196,
  lean: -0.033,
  clipHard: 3.58,
  droopHz: 3,
  lift: 10.2,
  around: 0.447,
  chop: 2.2,
  ahead: 0.135,
  lock: 0.15,
  highMs: [0, 6.5, 12.5, 44.8, 64.8, 88.6, 117.4, 141.7],
  voiceHz: [651, 1933, 2617, 3375],
  voiceDb: [1.9, -9.7, -15.8, -12.8],
  voice: [-40.3, -26, -15.6, -3.5, -19.8, -27.6, -28.5, -28.2],
  wander: 0.28,
  grit: [
    [-53.2, -46.7, -58.5, -35, -21.5, 0.6, -12.4, -11.6],
    [-38.3, -37.9, -43.8, -11, -14.7, -20.8, -17.8, -11.9],
    [-19.3, -19.8, -21.9, -24.2, -27.7, -29.7, -25.8, -23.7],
    [-27.1, -7.8, -15.2, -32.7, -31.3, -29.3, -28.4, -28.5],
    [-19.5, -25.4, -29.1, -23.8, -13.2, -42.7, -21.1, -20.7],
    [-36.3, -37.1, -30.4, -28.5, -22.7, -15.2, -19.9, -29],
    [-31.5, -31.8, -12.4, -35.3, -36.9, -26.7, -17.8, -18.1],
    [-15.2, -24.1, -20.1, -31.2, -43.1, -30.7, -26.1, -25.5],
    [-60, -26.8, -15.7, -17.3, -21.6, -14.4, -15, -13.9],
    [-11.5, -13.3, -14.9, -16.2, -13.5, -9.8, -12.5, -13.3],
  ],
  wide: [-12, -3, 0],
  fresh: 0.24,
);

/// A longer and darker block.
const _gateDark = _Tone(
  blockMs: 80,
  tailDb: -0.9,
  tailFall: 0.101,
  tailOver: 1.7,
  lowMs: [82, 90, 93, 101.5, 121.6, 153],
  over: [27.8, 48, 52.8, 0.4, 4.3, 0],
  low: [-3.3, -5.6, -3.9, 7.7, 1.8, 0],
  lowTurn: 0.502,
  lean: 0.089,
  clipHard: 4.54,
  droopHz: 3.6,
  lift: 7.5,
  around: 0.181,
  chop: -3.1,
  ahead: -0.149,
  lock: 0.26,
  highMs: [0, 9.3, 42.5, 55.5, 97.5, 113.3, 172.9, 176.2],
  voiceHz: [842, 949, 590],
  voiceDb: [-1.3, -3.7, -29.7],
  voice: [-12.2, -12.7, -13.6, -17.1, -20, -30.1, -46, -17.5],
  wander: 0.55,
  grit: [
    [-60, -14.2, -24.1, -13.8, -10.2, -8.6, -55.8, -48.8],
    [-60, -60, -36.3, -10.2, -42.2, -19.9, -22.1, -21.7],
    [-47.5, -48.3, -30.9, -14.1, -19.1, -30.7, -21.8, -29.4],
    [-47.4, -27.2, -15.8, -27.7, -33.5, -49.3, -29, -31.7],
    [-57.6, -35.3, -15.9, -26.5, -51.3, -49, -47.3, -18.4],
    [-32.2, -29.2, -22.9, -19.8, -41.8, -30.3, -25.9, -49.8],
    [-31.7, -24.6, -27.6, -28.5, -60, -43.9, -36, -34.3],
    [-22.2, -24.9, -27.1, -25.1, -31.9, -30.7, -28.2, -28.3],
    [-29.9, -21.6, -17.3, -21.5, -24.9, -27.7, -25.1, -21.9],
    [-17.2, -19.2, -15.9, -15.3, -20.8, -24.2, -20.4, -21.9],
  ],
  wide: [-27, -24, -34],
  fresh: 0.14,
);

/// The typical one: a click and the long fall.
const _fall = _Tone(
  blockMs: 30,
  tailDb: 8,
  tailFall: 0.831,
  tailOver: -14,
  lowMs: [
    11,
    14,
    18,
    26,
    34,
    42,
    50,
    58,
    66,
    74,
    82,
    94,
    106,
    114.5,
    121.9,
    132.3,
    153.8,
  ],
  over: [
    376.2,
    404.5,
    359.6,
    194.2,
    219.5,
    166.5,
    124.5,
    100.5,
    82.5,
    64.5,
    45.5,
    36.5,
    23.5,
    15.5,
    6,
    2.5,
    0,
  ],
  low: [
    -7.2,
    -2.2,
    -5.5,
    -0.4,
    -8.2,
    0.6,
    -1.8,
    0.4,
    6.5,
    4.7,
    6.6,
    4.4,
    2.2,
    2.2,
    7.6,
    3.8,
    4.3,
  ],
  lowTurn: 0.611,
  lean: -0.26,
  clipHard: 4.22,
  droopHz: 5.6,
  lift: 10,
  around: 0.318,
  chop: -6,
  ahead: 0.15,
  lock: 0.42,
  highMs: [0, 7.3, 20, 31.4, 64.2, 107.3, 125.8, 161.9],
  voiceHz: [940, 1138, 1610],
  voiceDb: [-4.7, -0.4, -1.6],
  voice: [-42.4, -26.5, -16.9, -26.8, -25.6, -49.8, -56.3, -56.6],
  wander: 2.63,
  grit: [
    [-27.2, -36.9, -52.3, -54.9, -26.7, -18.3, -15.7, -12.6],
    [-5.4, -32.5, -41.6, -56.1, -25.5, -14, -11.3, -59.6],
    [-53.8, -25.7, -14.8, -13.6, -12.3, -26.8, -37.6, -52.5],
    [-47.2, -25.1, -14, -20.5, -21, -27.7, -31.9, -34],
    [-30.9, -23.4, -19.6, -26.4, -27.7, -50.3, -44.4, -29],
    [-38, -27.9, -24.4, -26.7, -29.3, -32.7, -52, -20.1],
    [-36.6, -32.3, -30.6, -33.6, -41.1, -35.7, -27.3, -18.2],
    [-16, -18, -15.8, -26.9, -28.7, -17.3, -25.1, -22],
    [-25.1, -16.1, -9.5, -18.7, -19.6, -18.4, -26.9, -18.4],
    [-7.7, -10.7, -10.8, -13.3, -23.1, -11.3, -21.3, -14.9],
  ],
  wide: [-20, -14, -10],
  fresh: 0.2,
);

/// A bright block and highs that come back in the tail.
const _fallBright = _Tone(
  blockMs: 36,
  tailDb: -14,
  tailFall: 0.066,
  tailOver: 7.2,
  lowMs: [20, 22, 34, 38, 44, 56, 63.5, 72, 84, 96, 108, 120, 143.4],
  over: [77.2, 78, 163, 143, 93, 71, 56, 40, 28, 17, 9, 4, 0],
  low: [-11, -2, -11.8, -0.2, 5, 0.7, 7.3, 8, 4.2, 4.5, 3.3, 1.9, 2.7],
  lowTurn: 0.023,
  lean: 0.006,
  clipHard: 8.79,
  droopHz: 5.8,
  lift: 12,
  around: 0.308,
  chop: 0.5,
  ahead: 0.053,
  lock: 0.3,
  highMs: [0, 20.8, 32.7, 35.7, 80.1, 115.3, 118.3, 133.7],
  voiceHz: [1798, 3524, 5189],
  voiceDb: [-0.8, -5.4, -4.1],
  voice: [-10.4, -12, -14.7, -28.3, -6.8, -27.1, -7.8, -11.7],
  wander: 2.52,
  grit: [
    [-12.4, -3.9, -29.1, -48.2, -20.3, -7.4, -21.3, -25],
    [-42.5, -60, -23.8, -16.2, -13.8, -13.6, -11.1, -6.8],
    [-48.5, -55.5, -20.6, -16.5, -32.3, -28.4, -19.4, -10.3],
    [-60, -32.7, -8.2, -28.5, -38.8, -37, -40.6, -43.4],
    [-44.1, -29.5, -23.8, -54.4, -39.6, -38, -34, -33.8],
    [-35.8, -24.5, -17.8, -11.3, -12.9, -48.8, -27.9, -13.8],
    [-37.9, -23.3, -7.1, -17.2, -27.8, -34.1, -22.7, -16.5],
    [-32.2, -30.5, -34.1, -54.1, -60, -28.3, -15.5, -15.5],
    [-18.8, -14.4, -19.5, -15, -17.2, -23, -16.6, -15],
    [-9.7, -14, -12.6, -10.9, -5.1, -15.9, -12.7, -9.4],
  ],
  wide: [-30, -31, -28],
  fresh: 0.11,
);

/// A block of noise before the fall.
const _fallNoise = _Tone(
  blockMs: 60,
  tailDb: 4.7,
  tailFall: 0.581,
  tailOver: -14,
  lowMs: [
    8,
    11,
    17.9,
    36.1,
    53.8,
    60,
    66.3,
    76,
    84,
    92,
    100,
    116,
    135.3,
    157.6,
  ],
  over: [27, 27, -14.7, -21.1, -13, 101.2, 93.4, 63.8, 44, 25, 18, 5, 0, 0],
  low: [-3.2, 4.3, 2.1, -5, 1.2, -9.1, -7.9, -4.9, -3, 2.1, 5.9, 4.2, 3.1, 2.1],
  lowTurn: 0.58,
  lean: 0.08,
  clipHard: 8.42,
  droopHz: 8.9,
  lift: 6.4,
  around: 0.172,
  chop: -0.3,
  ahead: 0.067,
  lock: 0.28,
  highMs: [0, 10.1, 32.7, 57, 81.5, 95.7, 100.7, 143.7],
  voiceHz: [402, 914, 1797, 506],
  voiceDb: [-0.7, -11.9, -5.2, -0.2],
  voice: [-56.6, -60, -8.2, -21.4, -27.9, -34.5, -33.6, -33.5],
  wander: 1.36,
  grit: [
    [-60, -0.8, -60, -0.1, -18.1, -31.2, -24, -18.9],
    [-49.8, -29.2, -16.4, -20.2, -25.5, -11.4, -32.6, -50.4],
    [-23.3, -14.7, -23.2, -44.5, -36.7, -36.1, -57.8, -58.2],
    [-38.2, -8, -33.3, -49.5, -38.3, -32.3, -26.8, -20.8],
    [-11.7, -18.1, -26.4, -57.9, -14.7, -23.2, -27.9, -18.8],
    [-25.3, -31.4, -28.4, -26.3, -15, -12.8, -25.8, -27.9],
    [-43.3, -35.4, -25.2, -21.4, -28.2, -6, -54.7, -12.1],
    [-24, -23.4, -25.9, -25.9, -25.4, -13.3, -32.2, -59.8],
    [-22.5, -15.4, -15.8, -20.7, -26.2, -31.7, -27.6, -23],
    [-20.6, -14.6, -15.5, -20.3, -20, -22.3, -24, -16.3],
  ],
  wide: [-5, -4, -3],
  fresh: 0.2,
);

/// A low, dirty screech whose grit stays under the low tone.
const _screechDirt = _Tone(
  blockMs: 78,
  tailDb: -8.8,
  tailFall: 0.114,
  tailOver: 20,
  lowMs: [58, 64.9, 71, 79.1, 86, 94.1, 101.2, 151.2, 197.8],
  over: [16.1, 26.9, 18.4, 17.4, 11.4, 4.4, 0.4, 2.5, 0],
  low: [-7.1, -2.6, -3.4, -2.9, 4.6, 5.3, 0.9, 3.3, -0.7],
  lowTurn: 0.909,
  lean: -0.051,
  clipHard: 2.29,
  droopHz: 11.8,
  lift: 5.7,
  around: 0.183,
  chop: 1.6,
  ahead: 0.15,
  lock: 0.67,
  highMs: [0, 9.1, 32.6, 68.2, 75, 103, 139.4, 174.2],
  voiceHz: [475, 609, 917, 1602, 316, 5158],
  voiceDb: [0.2, -5.4, -14.3, -14, -19.5, -16.7],
  voice: [-8.9, -8.3, -5.9, -10.2, -4.3, -14.6, -10.7, -9.3],
  wander: 0.86,
  grit: [
    [-60, -59.9, -12.4, -18.3, -13.6, -11.4, -17.9, -32.8],
    [-24.2, -24.1, -18.1, -25.2, -28.9, -26.1, -22, -22.5],
    [-29.7, -41.5, -17.2, -18.2, -20.2, -21.3, -20, -19.7],
    [-36.4, -51.8, -21.6, -25.7, -28.4, -26.7, -8.5, -12.9],
    [-35.8, -35.9, -36.5, -23.5, -24.1, -26.4, -28.1, -27.7],
    [-44.4, -40.2, -30.8, -24.1, -26.3, -28.9, -30.9, -29.8],
    [-31.2, -22.8, -26.4, -25.8, -28.5, -28.9, -27.7, -27.6],
    [-47.1, -39.3, -34.5, -31, -22.4, -23.8, -25.2, -24.3],
    [-34.6, -22.3, -20.7, -19.1, -12.6, -12.4, -12.1, -19.2],
    [-14.3, -15.3, -13.7, -12.3, -9.3, -10.6, -10.9, -12.1],
  ],
  wide: [-18, -7, -14],
  fresh: 0.24,
);

/// The rough one: a short fall in steady grit.
const _fallDirt = _Tone(
  blockMs: 20,
  tailDb: 7,
  tailFall: 0.853,
  tailOver: 2.6,
  lowMs: [19.8, 31, 36.9, 45, 54.5, 63.8, 72.8, 81.6, 112.3, 148.8],
  over: [129, 105, 91.5, 57, 45.4, 28, 23, 14, 2.3, 0],
  low: [-8.1, 2, -4.8, -3, 5.8, 6.6, 5.9, 5.7, 7.9, 1.5],
  lowTurn: 0.004,
  lean: 0.041,
  clipHard: 8.3,
  droopHz: 15.6,
  lift: 2.3,
  around: 0.183,
  chop: 4.4,
  ahead: 0.059,
  lock: 0.55,
  highMs: [0, 7.1, 10.1, 34.6, 50.4, 71.9, 88],
  voiceHz: [849, 680, 254, 597],
  voiceDb: [-4.2, 2.3, 1.3, -7.1],
  voice: [-26.2, -11.5, -21.2, -18.9, -20.4, -14.9, -14.1],
  wander: 1.1,
  grit: [
    [-16.5, -5.5, -35, -20.7, -3.1, -1.5, -8.1],
    [-33.7, -26.1, -20.6, -8.2, -14.8, -5.8, -5.9],
    [-19.6, -10.3, -11.4, -21.1, -26.2, -17, -10.5],
    [-19.8, -20.8, -23.4, -26.2, -29.6, -20.3, -15.7],
    [-39.2, -32.1, -32.1, -32.8, -31.4, -30.5, -30.5],
    [-31, -27.7, -18.8, -22.3, -19.9, -27.4, -27.4],
    [-38.4, -32.3, -28, -18.5, -18.8, -20.5, -20],
    [-26.9, -23.4, -31.4, -28.8, -24.8, -24.2, -24.6],
    [-22.6, -22.6, -23.6, -20, -18.9, -22.2, -22.2],
    [-30.3, -28.9, -28.5, -26.8, -29.6, -29.9, -29.9],
  ],
  wide: [-7, -4, -4],
  fresh: 0.3,
);

/// The middles of the noise bands, Hz.
const _gritHz = <double>[
  240,
  420,
  630,
  900,
  1300,
  1900,
  2800,
  4200,
  6500,
  11000,
];
const _gritQ = <double>[1.6, 1.8, 2.2, 2.2, 2.2, 2.2, 2.2, 1.9, 1.7, 1.1];

/// The first of them that has sides.
const _sideFrom = 2;

/// Levels change slowly: they are worked out once per this many samples.
const _step = 16;

double _lin(double db) => math.exp(db * 0.11512925464970229);

/// The value at [t] of the line through the points, flat outside of them.
double _along(List<double> at, List<double> v, double t) {
  if (t <= at[0]) return v[0];
  for (var i = 1; i < at.length; i++) {
    if (t < at[i]) {
      return v[i - 1] +
          (v[i] - v[i - 1]) * (t - at[i - 1]) / (at[i] - at[i - 1]);
    }
  }
  return v[at.length - 1];
}

/// The level line of [v] (dB) as a factor per step.
Float64List _levels(
  List<double> at,
  List<double> v,
  int n,
  double msPerStep,
  double add,
) {
  final o = Float64List(n ~/ _step + 2);
  final end = at.last;
  for (var i = 0; i < o.length; i++) {
    final t = i * msPerStep;
    if (t > end && i > 0 && (i - 1) * msPerStep > end) {
      o[i] = o[i - 1];
    } else {
      o[i] = _lin(_along(at, v, t) + add);
    }
  }
  return o;
}

/// A band-pass (peak gain 1) or a high-pass of the second order.
class _Filter {
  double _b0 = 0, _b1 = 0, _b2 = 0, _a1 = 0, _a2 = 0, _z1 = 0, _z2 = 0;
  _Filter.band(double hz, double q, int sr) {
    final w = 2 * math.pi * hz / sr, al = math.sin(w) / (2 * q), a0 = 1 + al;
    _b0 = al / a0;
    _b2 = -_b0;
    _a1 = -2 * math.cos(w) / a0;
    _a2 = (1 - al) / a0;
  }
  _Filter.low(double hz, double q, int sr) {
    final w = 2 * math.pi * hz / sr, al = math.sin(w) / (2 * q), a0 = 1 + al;
    final c = math.cos(w);
    _b0 = (1 - c) / 2 / a0;
    _b1 = 2 * _b0;
    _b2 = _b0;
    _a1 = -2 * c / a0;
    _a2 = (1 - al) / a0;
  }
  @pragma('vm:prefer-inline')
  double run(double x) {
    final y = _b0 * x + _z1;
    _z1 = _b1 * x - _a1 * y + _z2;
    _z2 = _b2 * x - _a2 * y;
    return y;
  }
}

/// The low-pass of the clip at four times the rate.
final Float64List _fir = () {
  const n = 64;
  final h = Float64List(n);
  var sum = 0.0;
  for (var i = 0; i < n; i++) {
    final x = i - (n - 1) / 2;
    final s = math.sin(math.pi * x * 0.23) / (math.pi * x);
    final w =
        0.42 -
        0.5 * math.cos(2 * math.pi * (i + 0.5) / n) +
        0.08 * math.cos(4 * math.pi * (i + 0.5) / n);
    h[i] = s * w;
    sum += h[i];
  }
  for (var i = 0; i < n; i++) {
    h[i] /= sum;
  }
  return h;
}();

/// Everything goes through this one clip together, at four times the rate so
/// that its overtones do not fold back.
void _clip(Float64List x, double hard) {
  final n = x.length, h = _fir;
  final up = Float64List((n + 32) * 4);
  for (var i = 0; i < n + 32; i++) {
    for (var p = 0; p < 4; p++) {
      var s = 0.0;
      final from = i >= n ? i - n + 1 : 0, to = math.min(16, i + 1);
      for (var k = from; k < to; k++) {
        s += x[i - k] * h[k * 4 + p];
      }
      s *= 4;
      final a = s.abs();
      up[i * 4 + p] = a < 0.05
          ? s
          : s * math.exp(-math.log(1 + math.exp(hard * math.log(a))) / hard);
    }
  }
  for (var i = 0; i < n; i++) {
    var s = 0.0;
    final c = i * 4 + 63;
    for (var k = 0; k < 64; k++) {
      s += up[c - k] * h[k];
    }
    x[i] = s;
  }
}

/// How loud every kick is to the ear over the first [sec] seconds of it, dB
/// (K-weighted, both sides together), where its peak leaves room for that.
const _loud = -10.0;

/// [x] turned down to [_loud]: with the peak alone set, the notes and tones
/// of one flavor were up to 4 dB apart.
Float32List _even(Float32List x, int sr, double sec) {
  // The ear hears the range from 1.5 kHz up 4 dB louder, and little under
  // 40 Hz.
  final g = 1 - math.exp(-2 * math.pi * 1500 / sr);
  final h = 1 - math.exp(-2 * math.pi * 38 / sr);
  final n = math.min(x.length ~/ 2, (sec * sr).round());
  var p = 0.0;
  for (var c = 0; c < 2; c++) {
    var l = 0.0, a = 0.0, b = 0.0;
    for (var i = 0; i < n; i++) {
      final v = x[2 * i + c].toDouble();
      l += g * (v - l);
      final y = l + 1.585 * (v - l);
      a += h * (y - a);
      b += h * (y - a - b);
      final z = y - a - b;
      p += z * z;
    }
  }
  final over = 4.342944819032518 * math.log(p / math.max(1, n) + 1e-12) - _loud;
  if (over <= 0) return x;
  final down = _lin(-over);
  for (var i = 0; i < x.length; i++) {
    x[i] *= down;
  }
  return x;
}

/// The kick beat these kicks are set for, seconds (160 BPM).
const _paceBeat = 0.375;

/// One terror kick: [tone] on the note of [s], in the octave from [lowest] Hz.
Float32List _strike(BeatStrike s, _Tone tone, double lowest) {
  s.check();
  final n = s.frames, sr = s.sr;
  final note =
      foldHome(s.homeHz, lowest: lowest) * math.pow(2, s.interval / 12);
  final cutMs = s.held ? 1e9 : s.cut.beats * s.beat * 1000;
  // A kick that is cut early is the plain one cut short, only quicker where the
  // tempo leaves its low tone no room. In the fastest runs the block is as long
  // as the way to the next hit or longer, and no low end comes between two of
  // them: the run is one held screech that starts anew with every hit.
  final run = s.cut == KickCut.sixth || s.cut == KickCut.eighth;
  // Where the kicks come faster than at 160 BPM all of it is quicker with them:
  // each kick is as much of a low note, and as little of a fall, as there.
  final quick = (_paceBeat / s.beat).clamp(1.0, 1.6).toDouble();
  final pace = run
      ? 1 / (cutMs / 50).clamp(1.0, 1.35)
      : math.max(quick, math.pow(80 / cutMs, 3).clamp(1.0, 1.7).toDouble());
  final msPerStep = _step * 1000 / sr * pace;
  final up = s.stepUp.clamp(0, 2).toDouble();
  final take = s.take & 3;

  // The low tone.
  final x = Float64List(n), low = Float64List(n), gate = Float64List(n);
  // Where in the highs a sample reads when they start anew with every wave.
  final again = Int32List(n);
  final block = math.min(n, (tone.blockMs / pace * sr / 1000).round());
  var wave = -1;
  final eLow = _levels(tone.lowMs, tone.low, n, msPerStep, up);
  var turn = tone.lowTurn - tone.lowTurn.floorToDouble(),
      before = 1.0,
      f0 = 0.0,
      f1 = 0.0,
      b0 = note;
  // The kick before is taken to be the same one, cut after the same way: its
  // wave goes on without a jump, wherever the note and the tempo left it.
  final (turns, off) = tone.endAt(s.beat * 500 * pace, note);
  final ended = tone.lowTurn + turns / pace;
  var old = ended - ended.floorToDouble();
  final oldStep = (note + tone.tailOver) / sr;
  // (One that was cut in its fall is on the note a moment later.)
  var oldOver = off / sr;
  final glide = math.exp(-1000 / (20.0 * sr));
  final oldFade = math.exp(-tone.tailFall * 0.11512925464970229 * 1000 / sr);
  var oldLevel = _lin(tone.tailDb);
  final from = (tone.lowMs[0] / pace * sr / 1000).round();
  final into0 = 0.003 * sr;
  for (var i = 0; i < n; i++) {
    final k = i ~/ _step, r = i % _step;
    if (r == 0) {
      f0 = _along(tone.lowMs, tone.over, k * msPerStep);
      f1 = _along(tone.lowMs, tone.over, (k + 1) * msPerStep);
      b0 = s.bend == KickBend.none
          ? note
          : note * math.pow(2, s.bend.at(i / sr / s.beat) / 12);
    }
    final u = r / _step;
    if (i >= from) turn += (b0 + f0 + (f1 - f0) * u) / sr;
    if (turn >= 1) turn -= 1;
    if (turn < 0) turn += 1;
    old += oldStep + oldOver;
    oldOver *= glide;
    if (old >= 1) old -= 1;
    oldLevel *= oldFade;
    // A wave starts at its top, where the clip lets nothing through.
    if (i > block && before < 0.25 && turn >= 0.25) wave = i;
    before = turn;
    again[i] = wave < 0 ? i : block + i - wave;
    final g = i < from
        ? 0.0
        : (eLow[k] + (eLow[k + 1] - eLow[k]) * u) *
              math.min(1, (i - from) / into0);
    low[i] =
        g * (math.sin(2 * math.pi * turn) + tone.lean) +
        oldLevel * (math.sin(2 * math.pi * old) + tone.lean);
    gate[i] =
        g * (math.sin(2 * math.pi * (turn + tone.ahead)) + tone.lean) +
        oldLevel * (math.sin(2 * math.pi * (old + tone.ahead)) + tone.lean);
  }

  // The highs: steady tones with a wandering phase, and bands of noise. White
  // noise spreads over the whole range up to sr / 2; the factor keeps its
  // level per Hz the same at every rate.
  final hi = Float64List(n), side = Float64List(n);
  final white = math.sqrt(sr / 48000) * 0.985;
  const warm = 800;
  final fresh = take == 0 ? 0.0 : tone.fresh,
      same = math.sqrt(1 - fresh * fresh);
  // A long kick becomes one steady sound: over its first beat nearly all of
  // its highs come to repeat with the low wave.
  final locked = Float64List(n ~/ _step + 1),
      loose = Float64List(locked.length);
  for (var k = 0; k < locked.length; k++) {
    final t = s.held ? (k * _step / sr / s.beat).clamp(0.0, 1.0) : 0.0;
    final share = tone.lock + math.max(0, 0.95 - tone.lock) * t;
    locked[k] = math.sqrt(share);
    loose[k] = math.sqrt(1 - share);
  }
  final a0 = Float64List(n), a1 = Float64List(n);
  void add(Float64List from, Float64List to, Float64List e, double w) {
    for (var i = 0; i < n; i++) {
      final k = i ~/ _step, j = again[i];
      final v = j == i ? from[i] : from[i] * loose[k] + from[j] * locked[k];
      to[i] += v * w * (e[k] + (e[k + 1] - e[k]) * (i % _step) / _step);
    }
  }

  for (var b = 0; b < _gritHz.length; b++) {
    final e = _levels(tone.highMs, tone.grit[b], n, msPerStep, 1.5 * up);
    final f = _Filter.band(_gritHz[b], _gritQ[b], sr);
    final noise = KickNoise(11 + b), own = KickNoise(101 + 16 * take + b);
    // The gain that gives a band the level it is asked for (its rms).
    final gain =
        white * math.sqrt(48000 * 3 * _gritQ[b] / (math.pi * _gritHz[b]));
    for (var i = -warm; i < n; i++) {
      final v = f.run(
        (noise.next() * same + (fresh > 0 ? own.next() * fresh : 0)) * gain,
      );
      if (i >= 0) a0[i] = v;
    }
    add(a0, hi, e, 1);
    if (b < _sideFrom) continue;
    final g2 = _Filter.band(_gritHz[b], _gritQ[b], sr);
    final noise2 = KickNoise(211 + b);
    for (var i = -warm; i < n; i++) {
      final v = g2.run(noise2.next() * gain);
      if (i >= 0) a1[i] = v;
    }
    add(
      a1,
      side,
      e,
      _lin(
        tone.wide[_gritHz[b] < 1000
            ? 0
            : _gritHz[b] < 3000
            ? 1
            : 2],
      ),
    );
  }
  {
    final e = _levels(tone.highMs, tone.voice, n, msPerStep, 1.5 * up);
    final noise = KickNoise(7), own = KickNoise(57 + take);
    final lp = _Filter.low(140, 0.7, sr);
    final wg = tone.wander * white * math.sqrt(48000 / 280) * 1.7;
    final v = tone.voiceHz.length;
    final ph = Float64List(v),
        g0 = [for (final d in tone.voiceDb) _lin(d) * math.sqrt2];
    for (var i = 0; i < n; i++) {
      final w =
          lp.run(noise.next() * same + (fresh > 0 ? own.next() * fresh : 0)) *
          wg;
      var y = 0.0;
      for (var j = 0; j < v; j++) {
        ph[j] += tone.voiceHz[j] / sr;
        ph[j] -= ph[j].floorToDouble();
        // A higher tone of the same source moves its phase just as much more.
        final m = tone.voiceHz[j] / tone.voiceHz[0];
        y += g0[j] * math.sin(2 * math.pi * ph[j] + w * m + j);
      }
      a0[i] = y;
    }
    add(a0, hi, e, 1);
  }

  // The highs are there at once. The low tone takes as long to come in as the
  // one of the kick before takes to go, so that the two meet without a click.
  final fade = 0.0005 * sr, lowFade = 0.002 * sr;
  final lift = _lin(tone.lift);
  final into = (1 - tone.around) / lift;
  final hard = tone.clipHard + up;
  final drive = _lin(tone.chop), ramp = 0.006 * sr;
  double open(double a) => a < 0.05
      ? 1.0
      : math.exp(-(1 + 1 / hard) * math.log(1 + math.exp(hard * math.log(a))));
  for (var i = 0; i < n; i++) {
    final g = i < fade ? i / fade : 1.0;
    if (i < lowFade) low[i] *= i / lowFade;
    // The chop comes in as the block ends. It is what a clip with a louder
    // low wave in it would leave of anything small on top of that wave: the
    // slope of the clip at this point of the wave.
    final c = ((i - block) / ramp + 1).clamp(0.0, 1.0);
    final a = low[i].abs();
    final o = c <= 0
        ? 1.0
        : 1 - c * (1 - tone.around) * (1 - open(gate[i].abs() * drive));
    hi[i] *= g * o;
    side[i] *= g * (tone.around + (1 - tone.around) * open(a)) * o;
    x[i] = low[i] + hi[i] * into;
  }
  _clip(x, hard);
  // After the clip: the flat tops sink, the highs are lifted.
  final dc = math.exp(-2 * math.pi * tone.droopHz / sr);
  final sp = 1 - math.exp(-2 * math.pi * 700 / sr);
  var mx = 0.0, my = 0.0, l1 = 0.0, l2 = 0.0;
  for (var i = 0; i < n; i++) {
    my = x[i] - mx + dc * my;
    mx = x[i];
    l1 += sp * (my - l1);
    l2 += sp * (l1 - l2);
    x[i] = my + (lift - 1) * (my - 2 * l1 + l2) + tone.around * hi[i];
  }
  return _even(
    finishStrike(x, side, sr),
    sr,
    math.min(cutMs, s.beat * 500) / 1000,
  );
}

/// One bar of four kick beats in 32 steps of an eighth of a beat: these kicks
/// come on every half beat, so 0, 4, 8 ... 28 is the plain roll. A step that
/// is left out is no hole: the kick before it rings on for up to a beat.
List<KickStep> _bar(
  List<num> at, {
  int rise = 0,
  Set<num> up = const {},
  int? tone,
  Set<num> on = const {},
}) => [
  for (final s in at)
    KickStep(
      (s * 3).round(),
      rise: up.contains(s) ? rise : 0,
      variation: on.contains(s) ? tone : null,
    ),
];

const _roll = <num>[0, 4, 8, 12, 16, 20, 24, 28];

/// Its first six and its first four kicks.
const _six = <num>[0, 4, 8, 12, 16, 20], _four = <num>[0, 4, 8, 12];

/// Hits in place of [kicks] kicks from [from] on, so close that no low end
/// comes between them: the block at the start of the kick is held. (Three to
/// a kick, the closest that are still struck one by one at these tempos.)
List<num> _hold(num from, int kicks) => [
  for (var i = 0; i < 3 * kicks; i++) from + i * 4 / 3,
];

/// [kicks] kicks from [from] on struck twice as fast.
List<num> _twice(num from, int kicks) => [
  for (var i = 0; i < 2 * kicks; i++) from + 2 * i,
];

/// 1 from [lo] to [hi], and down to 0 over [soft] BPM on both sides.
double _near(double bpm, double lo, double hi, double soft) {
  final off = bpm < lo ? lo - bpm : math.max(0.0, bpm - hi);
  return math.max(0, 1 - off / soft);
}

/// How close the note comes to the one a kick is at its best on: 1 on it, 0
/// half an octave away.
double _onNote(double homeHz, double lowest, double best) {
  final semis =
      12 * math.log(foldHome(homeHz, lowest: lowest) / best) / math.ln2;
  final off = semis.abs() % 12;
  return 1 - math.min(off, 12 - off) / 6;
}

double _score(double v) => v.clamp(0.0, 1.0);

/// These kicks are the track while they play: the song stays well under them
/// and does not swell up between two of them.
KickMixRule _mix(double leadDb) => KickMixRule(
  leadDb: leadDb,
  midDb: 14,
  corrMaxDb: 9,
  duckStay: 0.5,
  offDuck: 1,
  gapUnder: 4,
  masterDb: 0.5,
  roomDb: 3,
  overDb: 2,
);

/// Without a next kick the tone rings on for a beat; before a longer gap or a
/// stop the kick has its own half beat, as in the roll.
const _len = KickLen(most: 1, rest: 0.5, tap: 1, fill: 0.7);

/// The terror kicks, the most typical first.
final List<KickFlavor> terrorFlavors = [
  KickFlavor(
    id: 'terror_drive',
    label: 'Drive',
    help: 'A dirty, driving kick whose grit never stops.',
    bpm: (130, 215),
    fit: (f) => _score(
      0.58 +
          0.28 * (f.energy - 0.5) +
          0.1 * (f.brightness - 0.5) +
          0.08 * _near(f.kickBpm, 140, 205, 25) +
          0.08 * _onNote(f.homeHz, 38.9, 54),
    ),
    strike: (s) =>
        _strike(s, _pick(s, const [_drive, _driveFall, _driveGrowl]), 38.9),
    lowest: 38.9,
    variations: 3,
    len: _len,
    mix: _mix(9),
    gainDb: 0,
    hardness: 0.7,
    grooves: [
      KickGroove(
        'roll',
        [
          _bar([..._roll, 30]),
          _bar([..._six, 24, ..._hold(28, 1)]),
          _bar([..._roll]),
          _bar([0, 2, 4, 8, 10, ..._hold(12, 1), 16, 20, 24, 28, 30]),
        ],
        smallFills: [
          _bar([..._six, ..._twice(24, 2)]),
          _bar([0, 4, 8, ..._hold(12, 1), 16, 20, ..._hold(24, 2)]),
          _bar([..._four, 16, 20, 22, 24, ..._hold(28, 1)]),
          _bar([..._four, 16, 24, ..._hold(28, 1)]),
        ],
        bigFills: [
          _bar([0, 2, 4, 8, 10, ..._hold(12, 1)]),
          _bar([..._four, ..._twice(16, 2), ..._hold(24, 2)]),
          _bar([..._four, 16, 24, 26, 28, 30]),
          _bar([0, 2, 4, 8, 10, ..._hold(12, 1), 16, 20, ..._hold(24, 2)]),
        ],
      ),
      KickGroove(
        'double',
        [
          _bar([..._twice(0, 8)]),
          _bar([..._twice(0, 8)]),
          _bar([..._roll]),
          _bar([..._six, ..._twice(24, 2)]),
        ],
        smallFills: [
          _bar([..._twice(0, 6), ..._hold(24, 2)]),
          _bar([..._four, ..._hold(16, 2), 24, 28]),
          _bar([..._four, ..._twice(16, 2), 24, 28]),
        ],
        bigFills: [
          _bar([..._twice(0, 4)]),
          _bar([..._twice(0, 4), ..._hold(16, 2), 24, ..._hold(28, 1)]),
          _bar([..._twice(0, 4), 16, 24, ..._hold(28, 1)]),
        ],
      ),
      KickGroove(
        'broken',
        [
          _bar([..._roll, 30]),
          _bar([..._four, 16, 24, 26, 28]),
          _bar([..._six, 22, 24, 28]),
          _bar([..._four, 16, 20, ..._hold(24, 2)]),
        ],
        smallFills: [
          _bar([0, 4, 8, 10, 12, 16, ..._twice(20, 3)]),
          _bar([..._four, 16, ..._hold(20, 1), 24, ..._hold(28, 1)]),
          _bar([0, 4, 8, 16, 20, 24, 26, 28, 30]),
        ],
        bigFills: [
          _bar([..._four, 14]),
          _bar([0, 2, 4, 8, 10, 12, 16, ..._twice(20, 1), ..._hold(24, 2)]),
          _bar([..._four, 16, 24, ..._hold(28, 1)]),
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'terror_sub_roll',
    label: 'Sub roll',
    help: 'A deep, clean low roll with a thin screech between the waves.',
    bpm: (130, 215),
    fit: (f) => _score(
      0.58 +
          0.3 * (0.5 - f.energy) +
          0.2 * (f.bassClarity - 0.5) +
          0.08 * _near(f.kickBpm, 135, 205, 25) +
          0.08 * _onNote(f.homeHz, 36.7, 48.2),
    ),
    strike: (s) =>
        _strike(s, _pick(s, const [_sub, _subBright, _subBuzz]), 36.7),
    lowest: 36.7,
    variations: 3,
    len: _len,
    mix: _mix(10),
    gainDb: -0.9,
    hardness: 0.4,
    grooves: [
      KickGroove(
        'roll',
        [
          _bar([0, 2, 4, 6, 8, 12, 16, 20, 24, 28]),
          _bar([..._six, 24, 27, 30]),
          _bar([..._four, ..._hold(16, 2), 24, 28]),
          _bar([..._four, 16, 24, 28]),
        ],
        smallFills: [
          _bar([..._four, 16, 20, 24, 27, 30]),
          _bar([0, 4, 8, 16, 20, ..._twice(24, 2)]),
          _bar([0, 2, 4, 6, 8, 12, 16, 20, ..._hold(24, 2)]),
          _bar([..._four, 16, 20, 24]),
        ],
        bigFills: [
          _bar([0, ..._twice(8, 2)]),
          _bar([0, 4, 8, 11, 14, 16, 20, ..._hold(24, 2)]),
          _bar([0, 8, 12, 16, 24, 27, 30]),
          _bar([0, 4, 8, 12, 16, ..._twice(24, 2)]),
        ],
      ),
      KickGroove(
        'long',
        [
          _bar([0, 8, 12, 16, 20, 24, 28]),
          _bar([..._six, 24]),
          _bar([..._roll, 30]),
          _bar([0, 8, 12, 16, 20, 24, 27, 30]),
        ],
        smallFills: [
          _bar([..._four, 16, 24]),
          _bar([..._six, 24, 28, 30]),
          _bar([0, 4, 8, 16, 20, 24, 28]),
        ],
        bigFills: [
          _bar([0, 8, 12, 16, 24]),
          _bar([..._four, 14]),
          _bar([0, 8, 16, 20, ..._hold(24, 2)]),
        ],
      ),
      KickGroove(
        'broken',
        [
          _bar([..._roll]),
          _bar([..._four, 16, 19, 22, 24, 28]),
          _bar([..._roll]),
          _bar([0, 2, 4, 6, 8, 12, 16, 24, ..._hold(28, 1)]),
        ],
        smallFills: [
          _bar([..._four, 16, 19, 22, 24, 27, 30]),
          _bar([0, 4, 8, ..._hold(12, 1), 16, 20, 24]),
          _bar([..._six, ..._hold(24, 1), 28]),
        ],
        bigFills: [
          _bar([0, 4, 8, 11, 14]),
          _bar([0, 2, 4, 6, 8, 12, 16, ..._twice(20, 1), ..._hold(24, 2)]),
          _bar([0, 8, 16, 19, 22, 24, 28]),
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'terror_screech',
    label: 'Screech',
    help: 'Every kick opens with a loud screech, then it snaps shut.',
    bpm: (130, 215),
    fit: (f) => _score(
      0.57 +
          0.3 * (f.brightness - 0.5) +
          0.22 * (0.5 - f.vocals) +
          0.08 * _near(f.kickBpm, 130, 205, 25) +
          0.08 * _onNote(f.homeHz, 38.9, 48),
    ),
    strike: (s) => _strike(
      s,
      _pick(s, const [_screech, _screechLow, _screechHigh, _screechDirt]),
      38.9,
    ),
    lowest: 38.9,
    variations: 4,
    len: _len,
    mix: _mix(11),
    gainDb: -0.7,
    hardness: 0.85,
    grooves: [
      KickGroove(
        'roll',
        [
          _bar([..._roll, 30]),
          _bar([..._six, ..._hold(24, 2)]),
          _bar([0, 2, 4, 8, 12, 16, 20, 24, ..._hold(28, 1)]),
          _bar([..._four, ..._hold(16, 1), 20, 24, 28, 30]),
        ],
        smallFills: [
          _bar([..._six, ..._hold(24, 2)]),
          _bar([0, 2, 4, 8, 12, 14, 16, 24, 28]),
          _bar([..._four, ..._hold(16, 1), 20, ..._hold(24, 1), 28, 30]),
          _bar([0, 4, 8, 16, 20, 24, 26, 28, 30]),
        ],
        bigFills: [
          _bar([0, 2, 4, 8, 12, 14]),
          _bar([0, 4, 8, ..._hold(12, 2), 20, 24, ..._hold(28, 1)]),
          _bar([..._four, 16, ..._hold(24, 2)]),
          _bar([0, 2, 4, 8, ..._hold(12, 1), 16, 18, 20, ..._hold(24, 2)]),
        ],
      ),
      KickGroove(
        'plain',
        [
          _bar([..._roll]),
          _bar([..._four, 16, ..._hold(20, 1), 24, 28]),
          _bar([..._roll]),
          _bar([..._four, 16, 24, ..._hold(28, 1)]),
        ],
        smallFills: [
          _bar([..._six, 22, ..._hold(24, 2)]),
          _bar([..._six, 24, ..._hold(28, 1)]),
          _bar([..._four, ..._hold(16, 2), 24, 28]),
        ],
        bigFills: [
          _bar([0, 4, 8, 10]),
          _bar([..._four, 16, ..._hold(20, 3)]),
          _bar([0, 4, 8, 16, 20, ..._hold(24, 2)]),
        ],
      ),
      KickGroove(
        'broken',
        [
          _bar([0, 4, 8, ..._hold(12, 1), 16, 20, 24, 28]),
          _bar([..._four, 16, 18, 20, 24, 28, 30]),
          _bar([..._six, ..._hold(24, 1), 28]),
          _bar([0, 2, 4, 8, 12, 16, ..._hold(20, 1), 24, 28]),
        ],
        smallFills: [
          _bar([0, 4, 8, ..._hold(12, 1), 16, 20, ..._hold(24, 2)]),
          _bar([..._four, 16, 24, 26, 28, 30]),
          _bar([..._four, ..._hold(16, 3), 28]),
        ],
        bigFills: [
          _bar([..._four, ..._hold(16, 4)]),
          _bar([0, 2, 4, 8, 12, 14]),
          _bar([0, 8, 12, 16, 20, 22, ..._hold(24, 2)]),
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'terror_pulse',
    label: 'Pulse',
    help: 'A narrow, throaty tone that keeps pumping on the low note.',
    bpm: (130, 215),
    fit: (f) => _score(
      0.57 +
          0.3 * (f.bassClarity - 0.5) +
          0.2 * (0.5 - f.brightness) +
          (f.minor ? 0.03 : 0) +
          0.08 * _near(f.kickBpm, 140, 205, 25) +
          0.08 * _onNote(f.homeHz, 38.9, 60.6),
    ),
    strike: (s) => _strike(s, _pick(s, const [_pulse, _pulseGrowl]), 38.9),
    lowest: 38.9,
    variations: 2,
    len: _len,
    mix: _mix(9),
    gainDb: -0.35,
    hardness: 0.6,
    grooves: [
      KickGroove(
        'roll',
        [
          _bar(_roll, rise: 7, up: {24}),
          _bar([..._roll, 30], rise: 7, up: {16, 20, 24}),
          _bar(_roll, rise: 7, up: {24}),
          _bar([0, 2, 4, 6, 8, 12, 16, 20, 24, 28]),
        ],
        smallFills: [
          _bar([..._twice(0, 4), ..._hold(16, 4)]),
          _bar(_roll, rise: 12, up: {16, 20, 24, 28}),
          _bar([..._four, ..._twice(16, 2), ..._hold(24, 2)]),
          _bar([..._six, 24, 28, 30]),
        ],
        bigFills: [
          _bar([0, 2, 4, 6, ..._hold(8, 2)]),
          _bar([..._twice(0, 4), ..._hold(16, 4)]),
          _bar([0, 4, 8, 12, 16, 24], rise: 7, up: {16}),
          _bar([..._four, ..._twice(16, 4)]),
        ],
      ),
      KickGroove(
        'steady',
        [
          _bar([..._roll]),
          _bar([..._roll, 30]),
          _bar([..._roll]),
          _bar([0, 2, 4, 8, 12, 16, 20, 24, 28, 30]),
        ],
        smallFills: [
          _bar([0, 2, 4, 6, 8, 12, 16, 20, ..._hold(24, 2)]),
          _bar([..._four, 16, 20, ..._twice(24, 2)]),
          _bar([..._four, 16, 24, 28, 30]),
        ],
        bigFills: [
          _bar([0, 2, 4, 8, 12]),
          _bar([..._four, ..._twice(16, 2), ..._hold(24, 2)]),
          _bar([0, 4, 8, 16, 20, ..._twice(24, 2)]),
        ],
      ),
      KickGroove(
        'double',
        [
          _bar([..._twice(0, 8)]),
          _bar([..._twice(0, 8)]),
          _bar([..._roll]),
          _bar([..._six, 24, 28, 30]),
        ],
        smallFills: [
          _bar([..._twice(0, 4), 16, 20, ..._hold(24, 2)]),
          _bar([..._four, ..._hold(16, 2), ..._twice(24, 2)]),
          _bar(
            [..._twice(0, 8)],
            rise: 7,
            up: {16, 18, 20, 22, 24, 26, 28, 30},
          ),
        ],
        bigFills: [
          _bar([..._twice(0, 4)]),
          _bar([..._twice(0, 4), ..._hold(16, 4)]),
          _bar([..._twice(0, 4), 16, 24, 28]),
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'terror_gate',
    label: 'Gate',
    help: 'A wall of noise, cut off hard by a clean, heavy low tone.',
    bpm: (140, 220),
    fit: (f) => _score(
      0.49 +
          0.28 * (f.energy - 0.5) +
          0.12 * _near(f.kickBpm, 160, 205, 25) +
          0.12 * (0.5 - f.bassClarity) +
          0.08 * _onNote(f.homeHz, 38.9, 60),
    ),
    strike: (s) =>
        _strike(s, _pick(s, const [_gate, _gateTone, _gateDark]), 38.9),
    lowest: 38.9,
    variations: 3,
    len: _len,
    mix: _mix(12),
    gainDb: -0.6,
    hardness: 1,
    grooves: [
      KickGroove(
        'roll',
        [
          _bar([..._roll]),
          _bar([..._six, 24, 26, 28]),
          _bar([..._roll]),
          _bar([..._four, 16, 20, 22, 24, 26, 28]),
        ],
        smallFills: [
          _bar([..._four, 16, 20, 22, 24, 26, 28]),
          _bar([..._four, 16, 20, ..._twice(24, 2)]),
          _bar([..._four, 16, 20, 24]),
          _bar([..._six, ..._hold(24, 2)]),
        ],
        bigFills: [
          _bar([0, 4, 8, 10]),
          _bar([..._four, 16, 18, 20, 24, 26, 28]),
          _bar([..._four, 16, 24, 26, 28]),
          _bar([..._four, 16, 20, ..._hold(24, 2)]),
        ],
      ),
      KickGroove(
        'broken',
        [
          _bar([..._six, 24, ..._hold(28, 1)]),
          _bar([..._six, 24, 26, 28]),
          _bar([..._roll, 30]),
          _bar([..._four, 16, 18, 20, 24, 28]),
        ],
        smallFills: [
          _bar([..._four, 14, 16, 20, 24, 26, 28]),
          _bar([..._six, ..._hold(24, 2)]),
          _bar([..._four, 16, 18, 20, 24]),
        ],
        bigFills: [
          _bar([..._four, 14]),
          _bar([..._four, ..._hold(16, 1), 20, ..._hold(24, 2)]),
          _bar([0, 2, 4, 8, 10, 12, 16, 20, 22, 24, 26, 28]),
        ],
      ),
      KickGroove(
        'long',
        [
          _bar([..._roll]),
          _bar([..._four, 16, 20, 24]),
          _bar([..._roll]),
          _bar([..._four, 16, 24, 26, 28]),
        ],
        smallFills: [
          _bar([0, 4, 8, 16, 20, 22, 24, 26, 28]),
          _bar([..._four, 16, 24]),
          _bar([..._six, 24, ..._hold(28, 1)]),
        ],
        bigFills: [
          _bar([0, 8, 10, 12]),
          _bar([..._four, 16, 20, 22, 24, ..._hold(28, 1)]),
          _bar([0, 4, 8, 16, 20, ..._hold(24, 2)]),
        ],
      ),
    ],
  ),
  KickFlavor(
    id: 'terror_fall',
    label: 'Fall',
    help: 'A bright click into one long drop onto the note.',
    bpm: (140, 220),
    fit: (f) => _score(
      0.44 +
          0.11 * _near(f.kickBpm, 160, 205, 25) +
          0.2 * (0.5 - f.vocals) +
          0.15 * (0.5 - f.bassClarity) +
          0.06 * _onNote(f.homeHz, 38.9, 63),
    ),
    strike: (s) => _strike(
      s,
      _pick(s, const [_fall, _fallBright, _fallNoise, _fallDirt]),
      38.9,
    ),
    lowest: 38.9,
    variations: 4,
    len: _len,
    mix: _mix(9),
    gainDb: -0.9,
    hardness: 0.75,
    grooves: [
      KickGroove(
        'roll',
        [
          _bar([..._roll]),
          _bar([..._six, ..._hold(24, 2)]),
          _bar([..._roll]),
          _bar([..._six, 24, 28, 30]),
        ],
        smallFills: [
          _bar([..._four, ..._hold(16, 4)]),
          _bar([..._six, 24, ..._hold(28, 1)], tone: 1, on: {16, 20}),
          _bar([..._six, 24, 26, 28, 30]),
        ],
        bigFills: [
          _bar([..._four, ..._hold(16, 4)]),
          _bar([0, 4, 8, 12], tone: 1, on: {8, 12}),
          _bar([..._twice(0, 8)]),
          _bar([..._four, 16, 20, ..._hold(24, 2)]),
        ],
      ),
      KickGroove(
        'double',
        [
          _bar(_twice(0, 8), tone: 3, on: {..._twice(0, 8)}),
          _bar(_twice(0, 8), tone: 3, on: {..._twice(0, 8)}),
          _bar([..._roll]),
          _bar([..._six, ..._twice(24, 2)]),
        ],
        smallFills: [
          _bar(
            [..._twice(0, 4), 16, 20, ..._hold(24, 2)],
            tone: 3,
            on: {..._twice(0, 4)},
          ),
          _bar([..._four, ..._twice(16, 2), ..._hold(24, 2)]),
        ],
        bigFills: [
          _bar(_twice(0, 4), tone: 3, on: {..._twice(0, 4)}),
          _bar(
            [..._twice(0, 4), ..._hold(16, 4)],
            tone: 3,
            on: {..._twice(0, 4)},
          ),
        ],
      ),
      KickGroove(
        'broken',
        [
          _bar([..._roll, 30]),
          _bar([..._four, 16, 20, 22, 24, 28]),
          _bar([..._four, ..._hold(16, 1), 20, 24, 28]),
          _bar([0, 4, 8, 10, 12, 16, 20, ..._hold(24, 2)]),
        ],
        smallFills: [
          _bar([..._four, 16, 18, 20, 22, ..._hold(24, 2)]),
          _bar([..._six, 22, 24, ..._hold(28, 1)]),
          _bar([..._roll, 30], tone: 1, on: {24, 28, 30}),
        ],
        bigFills: [
          _bar([0, 4, 8, 10]),
          _bar([..._four, ..._hold(16, 4)]),
          _bar([0, 2, 4, 8, 12, 14, 16, 20, ..._twice(24, 2)]),
        ],
      ),
    ],
  ),
];

_Tone _pick(BeatStrike s, List<_Tone> tones) =>
    tones[s.variation.clamp(0, tones.length - 1)];
