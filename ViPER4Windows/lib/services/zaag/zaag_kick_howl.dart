// Four more uptempo kicks, struck as the first ones are (see
// [strikeUptempo]): a knock and a clean low punch under a tone that howls all
// the way to the next hit, a clean low note the tone comes back over in
// bursts, a low note that rips all through the beat, and a slow plunge with
// hardly anything on top.
//
// The numbers of their tones were found as those of the first ones were.

import 'dart:math' as math;

import 'zaag_beat_kick.dart';
import 'zaag_kick_uptempo.dart';

/// The typical one.
const _howl = UptempoTone(
  beatMs: 292.68,
  cleanFrom: 62,
  cleanTo: 142,
  toneHz: 459,
  toneUp: 0.462,
  toneUpMs: 2.4,
  hitTones: [
    0, -52.6, -18.4, -30.4, -18.6, -32.9, -19.5,
    -31.7, -24.9, -37.7, -29.1, -28.3, -33.5, // first up
  ],
  tailTones: [
    0, -58, -20.1, -51.5, -25.3, -20.3, -37,
    -53.7, -30.1, -45.5, -40.5, -32.2, -27, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 59.5, // hit
    64.5, 94, 139.5, // clean
    144.5, 179.7, 225, 288.9, // tail
  ],
  low: [
    -13.4, -12.5, -18.7, -32.1, -20.3, // hit
    -36.4, -10.1, -6.3, // clean
    -12, -16.2, -20.4, -17.8, // tail
  ],
  lowEdge: [
    0.93, 1.05, 1.8, 2.31, 2.63, // hit
    9, 3.58, 3.64, // clean
    2.88, 0.05, 1.44, 1.37, // tail
  ],
  lowOctave: [
    -25.2, -14.2, -13.9, -27.6, -9, // hit
    -21.7, -32.6, -18.9, // clean
    -45.3, -36.7, -51.9, -60, // tail
  ],
  triangle: 0.178,
  lowTurn: 0.576,
  octaveTurn: -0.133,
  tone: [
    -25, -12.5, -34.7, -14.8, -15.2, // hit
    -19.8, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, // hit
    -80, -80, -39, // clean
    -20, -11.7, -13.4, -14.3, // tail
  ],
  grit: [
    [
      -10.2, -24.1, -15.8, -24.5, -21.2,
      -31.6, -47.5, -33.1, -44.9, -25.6, -50.2, -67.4, // 500 Hz
    ],
    [
      -20.5, -31, -34.4, -23.8, -32,
      -33.7, -33.1, -37.1, -24.9, -23.1, -22.8, -23.6, // 1000 Hz
    ],
    [
      -29, -40.2, -27.1, -27.9, -28.4,
      -31.4, -64.7, -49.7, -35, -25.8, -27, -28.6, // 2000 Hz
    ],
    [
      -29, -33.4, -28.9, -31.4, -27.5,
      -32.6, -44.1, -49.5, -33.1, -27.6, -30.1, -31.9, // 4000 Hz
    ],
    [
      -37.9, -30.9, -32.4, -34.5, -30.6,
      -38.5, -80, -50.6, -33.9, -28, -31, -33.3, // 8000 Hz
    ],
    [
      -29.8, -37.5, -32, -35.1, -31.8,
      -47, -50.8, -45.2, -35.5, -30.2, -35.7, -35.4, // 14000 Hz
    ],
  ],
  chop: [
    1.37, 0.58, 0.46, 0, 0.03, // hit
    0.47, 0.05, 0.24, // clean
    1.07, 0.81, 0.93, 0.85, // tail
  ],
  chopHigh: [
    0.02, 0, 0, 0, 0.21, // hit
    1.37, 1.4, 1.4, // clean
    0.16, 0.55, 0.42, 0, // tail
  ],
  open: [UptempoWindow(0.904, 0.168), UptempoWindow(0.256, 0.064)],
  openHigh: [UptempoWindow(0.679, 0.141), UptempoWindow(-0.073, 0.015)],
  shut: -6.8,
  shutHigh: -3,
  soft: 0.01,
  dents: [(18.6, 0, 3), (41.9, 25, 3.5)],
  gritWide: [0, 0.18, 0.02, 0.07, 0.16, 0.24],
  clipHard: 3.6,
);

/// A lower one.
const _howlLow = UptempoTone(
  beatMs: 292.68,
  cleanFrom: 66,
  cleanTo: 150,
  toneHz: 400,
  toneUp: 0.376,
  toneUpMs: 2.4,
  hitTones: [
    0, -34.4, -12.3, -32.2, -22.8, -37, -18.4,
    -37.6, -33.6, -38.5, -33.2, -55.3, -53.5, // first up
  ],
  tailTones: [
    0, -12.7, -13.6, -19.8, -21.7, -20, -23.2,
    -29.9, -22.5, -33.2, -26.3, -34.4, -43.8, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 25, 42.9, 63.5, // hit
    68.5, 99.6, 147.5, // clean
    152.5, 184.5, 226, 284.1, // tail
  ],
  low: [
    -15.2, -13.9, -25.8, -49.2, -61.3, -10.1, // hit
    -11.3, -17.5, -9.7, // clean
    -10.6, -20.1, -17.6, -17.7, // tail
  ],
  lowEdge: [
    0.36, 0.8, 0.05, 3.26, 0.05, 2.63, // hit
    2.99, 4.56, 4.98, // clean
    0.05, 1.23, 1.44, 1.35, // tail
  ],
  lowOctave: [
    -26.8, -28, -60, -34.8, -60, -31.7, // hit
    -14.2, -9, -33.2, // clean
    -53.1, -23.4, -37.3, -39, // tail
  ],
  triangle: 0,
  lowTurn: 0.655,
  octaveTurn: 0.127,
  tone: [
    -15.5, -17.2, -15.7, -14.2, -17, -44.5, // hit
    -49.7, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, -80, -80, // hit
    -80, -80, -31.7, // clean
    -17.7, -15.4, -17.3, -18.2, // tail
  ],
  grit: [
    [
      -33, -38.2, -19.1, -33.8, -25.3, -24.8,
      -42.1, -41.5, -38.1, -21.3, -42.1, -25, -23.8, // 500 Hz
    ],
    [
      -32, -27.4, -30.1, -28.4, -25.4, -35.8,
      -57.9, -80, -33.6, -29.2, -26, -28.5, -29.3, // 1000 Hz
    ],
    [
      -31.7, -28.8, -30.7, -29.3, -30.2, -36.9,
      -58.8, -80, -42.7, -35.6, -27.5, -28.7, -29.9, // 2000 Hz
    ],
    [
      -35.9, -31.3, -30.7, -37, -32.7, -35.6,
      -52.6, -80, -36.3, -30.8, -35.4, -32.1, -32.7, // 4000 Hz
    ],
    [
      -29.1, -37.5, -33.8, -35.9, -33.4, -43.3,
      -51.3, -80, -36.4, -31.6, -32.1, -33.3, -32.5, // 8000 Hz
    ],
    [
      -35.9, -36.2, -35.2, -38.5, -35.8, -45.7,
      -41.4, -80, -37.2, -32.3, -35.4, -35.9, -36.1, // 14000 Hz
    ],
  ],
  chop: [
    1.4, 1.13, 0.25, 1.06, 0.06, 0.1, // hit
    0.01, 0.38, 1.37, // clean
    0.67, 0.59, 0.55, 0.27, // tail
  ],
  chopHigh: [
    0, 0.04, 0.02, 0, 0.04, 0, // hit
    1.27, 1.4, 1.4, // clean
    0.27, 0.22, 0.1, 0.4, // tail
  ],
  open: [UptempoWindow(0.907, 0.155), UptempoWindow(0.672, 0.016)],
  openHigh: [UptempoWindow(0.007, 0.062), UptempoWindow(0.358, 0.015, -10.1)],
  shut: -7,
  shutHigh: -10,
  soft: 0.01,
  dents: [(21.1, 11, 2), (37.4, 1.5, 2.4)],
  gritWide: [0, 0, 0, 0, 0.07, 0.12],
  clipHard: 3.09,
);

/// The typical one: the bursts come early and get denser.
const _stutter = UptempoTone(
  beatMs: 315.76,
  cleanFrom: 46,
  cleanTo: 140,
  toneHz: 578,
  toneUp: 0.64,
  toneUpMs: 3.6,
  hitTones: [
    0, -7.8, -15.5, -37.9, -16.6, -30.1, -21.1,
    -27.1, -28.3, -27.9, -28.5, -28.8, -50.8, // first up
  ],
  tailTones: [
    0, -4.6, -12.3, -20.5, -20.4, -16.7, -18.9,
    -22.2, -38.3, -52, -53.1, -24, -48.7, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 43.5, // hit
    48.5, 83.6, 137.5, // clean
    142.5, 182.8, 234.3, 307.4, // tail
  ],
  low: [
    -18.1, -15.9, -18, -22.2, // hit
    -19.1, -16.7, -15.1, // clean
    -14.5, -15.6, -15.6, -13.2, // tail
  ],
  lowEdge: [
    0.05, 0.05, 0.48, 2.07, // hit
    3.28, 2.35, 2.36, // clean
    2.99, 2.53, 2.98, 1.38, // tail
  ],
  lowOctave: [
    -18.6, -13.2, -11.1, -43.2, // hit
    -9, -22, -20.2, // clean
    -43.9, -34.6, -16.5, -25.8, // tail
  ],
  triangle: 0.014,
  lowTurn: 0.617,
  octaveTurn: -0.236,
  tone: [
    -21.3, -15, -19.8, -15.8, // hit
    -24.1, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, // hit
    -80, -80, -43.6, // clean
    -45.2, -29.6, -20.3, -20.4, // tail
  ],
  grit: [
    [
      -56.2, -46.9, -44.9, -32.8,
      -35.1, -43.6, -48.5, -60.4, -56.1, -46.4, -41.7, // 500 Hz
    ],
    [
      -51.5, -26.1, -45.6, -32.3,
      -34.6, -47.1, -44.9, -54.6, -30.6, -36.2, -49.1, // 1000 Hz
    ],
    [
      -33.5, -38.3, -35.9, -37.1,
      -38.8, -55.4, -80, -50.1, -43.9, -35.9, -31.7, // 2000 Hz
    ],
    [
      -26, -31.2, -33.7, -33.4,
      -42.1, -53.2, -80, -46.3, -35, -33.7, -36, // 4000 Hz
    ],
    [
      -26.6, -32.5, -31.4, -30.5,
      -43, -51.1, -64.3, -45, -31, -32.8, -30.4, // 8000 Hz
    ],
    [
      -31.4, -30.6, -32.2, -30.6,
      -40.6, -46.4, -43.3, -44.6, -31.7, -30.1, -29.6, // 14000 Hz
    ],
  ],
  chop: [
    0.9, 0.21, 0, 0.33, // hit
    1.29, 0.26, 0.17, // clean
    0, 0.41, 0.72, 0.78, // tail
  ],
  chopHigh: [
    0.1, 0.1, 0.17, 0, // hit
    0, 0.32, 0.39, // clean
    1.4, 0.67, 1.4, 1.4, // tail
  ],
  open: [UptempoWindow(0.386, 0.116), UptempoWindow(0.778, 0.032, -5.9)],
  openHigh: [UptempoWindow(0.541, 0.233), UptempoWindow(0.262, 0.131)],
  shut: -11.7,
  shutHigh: -4.6,
  soft: 0.044,
  gritWide: [0, 0.15, 0.08, 0.1, 0.19, 0.08],
  clipHard: 3.43,
);

/// A lower one with narrow teeth.
const _stutterLow = UptempoTone(
  beatMs: 324.32,
  cleanFrom: 48,
  cleanTo: 140,
  toneHz: 358,
  toneUp: 0.4,
  toneUpMs: 2.77,
  hitTones: [
    0, -26.3, -9.1, -31.9, -20.9, -27.8, -23.9,
    -39.2, -29.2, -44.1, -33.2, -39.5, -31.5, // first up
  ],
  tailTones: [
    0, -9.6, -14.2, -15.7, -23.2, -22.3, -24.3,
    -18.7, -23.4, -27.3, -38.3, -34.2, -38.2, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 45.5, // hit
    50.5, 84.8, 137.5, // clean
    142.5, 184.8, 238.4, 315, // tail
  ],
  low: [
    -23.8, -23.6, -29.7, -16.1, // hit
    -18.2, -16.6, -17.9, // clean
    -17.4, -14.8, -19, -22.8, // tail
  ],
  lowEdge: [
    3.89, 2.47, 1.2, 0.16, // hit
    3.59, 4.88, 4.3, // clean
    3.31, 2.03, 1.58, 1.12, // tail
  ],
  lowOctave: [
    -21.5, -18.7, -23.1, -59.7, // hit
    -24.7, -14.6, -48.6, // clean
    -23.6, -33.7, -16, -20.2, // tail
  ],
  triangle: 0,
  lowTurn: 0.5,
  octaveTurn: -0.063,
  tone: [
    -14.9, -15.1, -15.4, -20.4, // hit
    -43.7, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, // hit
    -80, -80, -35.8, // clean
    -23, -20.4, -18.9, -17.6, // tail
  ],
  grit: [
    [
      -26.5, -31.3, -31.6, -27.4,
      -33.2, -33.7, -47.6, -54.5, -40.2, -37.1, -31.2, // 500 Hz
    ],
    [
      -26.1, -30.8, -31.9, -35.3,
      -52.1, -34.1, -33.1, -38, -31.8, -28.2, -37.9, // 1000 Hz
    ],
    [
      -35.2, -33.3, -39.5, -31.7,
      -42.8, -38.2, -37.9, -32.7, -33.3, -34.1, -33.8, // 2000 Hz
    ],
    [
      -36.7, -35.3, -36.8, -39.7,
      -38.6, -37.9, -37.7, -35.9, -34.4, -34.1, -37.7, // 4000 Hz
    ],
    [
      -38.3, -39.5, -38, -35.1,
      -40.7, -41.7, -36.9, -39.4, -34.3, -36.6, -39.6, // 8000 Hz
    ],
    [
      -32.8, -39.9, -35.5, -37,
      -44.3, -38.8, -32.7, -36.1, -34.9, -34.2, -34.6, // 14000 Hz
    ],
  ],
  chop: [
    0.58, 0.38, 0.32, 0.47, // hit
    0.36, 0.69, 0.97, // clean
    1.1, 0.92, 0.88, 0.33, // tail
  ],
  chopHigh: [
    0.03, 0.02, 0, 0.18, // hit
    1.35, 0.93, 1.4, // clean
    0.97, 0.88, 0.6, 0.35, // tail
  ],
  open: [UptempoWindow(0.48, 0.068), UptempoWindow(0.031, 0.114, -1.7)],
  openHigh: [UptempoWindow(0.457, 0.158), UptempoWindow(-0.014, 0.076)],
  shut: -14.9,
  shutHigh: -7.2,
  soft: 0.026,
  gritWide: [0.41, 0.97, 0.61, 1.1, 0.99, 0.93],
  clipHard: 8.51,
);

/// A long clean note first, then wide bursts.
const _stutterLate = UptempoTone(
  beatMs: 375,
  cleanFrom: 46,
  cleanTo: 218,
  toneHz: 388,
  toneUp: 0.5,
  toneUpMs: 3,
  hitTones: [
    0, -52.7, -22.8, -30.1, -45, -32.1, -31.4,
    -33.3, -26.2, -37.3, -25.6, -46.5, -53.9, // first up
  ],
  tailTones: [
    0, -15.8, -17.1, -22.7, -30.5, -23.6, -33.5,
    -28, -25.7, -30.2, -32.5, -28.7, -49.6, // first up
  ],
  toneWide: 0.12,
  at: [
    0, 6, 14, 43.5, // hit
    48.5, 114.8, 215.5, // clean
    220.5, 256.1, 301.8, 366.3, // tail
  ],
  low: [
    -6.5, -12.8, -17.5, -22.1, // hit
    -11.3, -11.9, -9.4, // clean
    -12, -15.7, -13.8, -29.4, // tail
  ],
  lowEdge: [
    0.48, 0.05, 0.05, 2.8, // hit
    2.57, 4.34, 3.48, // clean
    0.05, 0.05, 3.37, 3.29, // tail
  ],
  lowOctave: [
    -60, -59.1, -58.1, -58.9, // hit
    -13.7, -39.6, -10.5, // clean
    -10.6, -9, -9, -9, // tail
  ],
  triangle: 0,
  lowTurn: 0.61,
  octaveTurn: 0.207,
  tone: [
    -14.8, -14.4, -13.5, -19, // hit
    -47.2, -80, -80, // clean
    -80, -80, -80, -80, // tail
  ],
  tail: [
    -80, -80, -80, -80, // hit
    -80, -80, -40.8, // clean
    -16.6, -16.1, -17.2, -12.8, // tail
  ],
  grit: [
    [
      -36.1, -38.6, -27.3, -23,
      -39.7, -52.4, -49.9, -35.8, -23.8, -41.5, -24.4, // 500 Hz
    ],
    [
      -34.3, -22.3, -27.8, -26.3,
      -37.9, -80, -44.6, -25.1, -29.1, -25.9, -30.7, // 1000 Hz
    ],
    [
      -18.7, -33.8, -30.6, -31,
      -63.6, -80, -63, -34.7, -33.8, -34.3, -28.2, // 2000 Hz
    ],
    [
      -22.1, -33.1, -39.5, -35.2,
      -55, -80, -67.5, -32.9, -37.5, -38.8, -30.3, // 4000 Hz
    ],
    [
      -36.3, -33.8, -36.3, -35.9,
      -54.7, -80, -80, -40.5, -32.1, -38.8, -32.1, // 8000 Hz
    ],
    [
      -28.1, -42.8, -34.8, -38.1,
      -51.2, -80, -80, -36.3, -34.8, -39.5, -32.7, // 14000 Hz
    ],
  ],
  chop: [
    0, 0, 0.21, 0.43, // hit
    0.98, 0, 0.55, // clean
    0.47, 1.4, 1.4, 0.35, // tail
  ],
  chopHigh: [
    0.1, 0.4, 0, 0, // hit
    1.4, 1.35, 1.26, // clean
    0.13, 0.53, 0.52, 0.76, // tail
  ],
  open: [UptempoWindow(0.263, 0.402)],
  openHigh: [UptempoWindow(0.364, 0.317), UptempoWindow(0.812, 0.045, -0.9)],
  shut: -16.6,
  shutHigh: -23.3,
  soft: 0.095,
  gritWide: [0.04, 0.5, 0.79, 0.93, 1.01, 1.14],
  clipHard: 2.5,
);

/// The typical one.
const _rip = UptempoTone(
  beatMs: 297.75,
  cleanFrom: 40,
  cleanTo: 120,
  at: [
    0, 6, 14, 37.5, // hit
    42.5, 72, 117.5, // clean
    122.5, 163.5, 215.8, 290.1, // tail
  ],
  low: [
    -36.4, -22.1, -11.8, -11.7, // hit
    -14, -14.1, -14.3, // clean
    -14.2, -12.3, -15.3, -14.2, // tail
  ],
  lowEdge: [
    0.11, 5.48, 1.44, 1.5, // hit
    8.37, 7.78, 3.65, // clean
    8.93, 5.3, 8.93, 5.05, // tail
  ],
  lowOctave: [
    -36.1, -60, -33, -28.8, // hit
    -20.7, -22.5, -59.7, // clean
    -29.2, -22.3, -48, -42, // tail
  ],
  triangle: 0,
  lowTurn: 0.917,
  octaveTurn: 0.008,
  fall: [
    (0, 374.2), (4, 284.2), (10, 166.2), (11.8, 146.2), (15.2, 130.2),
    (18.1, 122.2), (21.3, 100.2), (25.3, 96.4), (27.4, 82), (32.6, 68.2),
    (36.7, 63.2), (40.7, 56.2), (46.4, 44.2), (53.3, 38.2), (59.4, 33.2),
    (65, 27.2), (73.3, 23.2), (78.8, 18.4), (88.7, 15.3), (96.5, 11.5),
    (104.8, 11.3), (115.4, 9.2), (123, 6.1), (134.9, 4.1), (141.7, 2.1),
    (155.8, 0.3), (187.1, 0), // ms, Hz
  ],
  grit: [
    [
      -80, -67.2, -27.9, -23.4,
      -25.2, -25.6, -27.8, -30.7, -23.3, -34.3, -26.2, // 500 Hz
    ],
    [
      -31.7, -18.7, -26, -33.7,
      -31.7, -24.2, -28.9, -24.4, -25.3, -24.9, -38.5, // 1000 Hz
    ],
    [
      -28.2, -27.7, -30.1, -31.5,
      -31, -28.9, -35.6, -28.8, -29.9, -33.2, -31.7, // 2000 Hz
    ],
    [
      -19.5, -25.6, -28.5, -27.9,
      -26.6, -28.2, -30.7, -26.3, -28.4, -26.6, -44.8, // 4000 Hz
    ],
    [
      -22.4, -25, -28.6, -29.4,
      -27.5, -29.6, -30.5, -27.7, -25.8, -28.8, -38.7, // 8000 Hz
    ],
    [
      -30.5, -30.9, -36.2, -35.8,
      -34.6, -33.7, -35.8, -32.7, -29.7, -39.7, -43.4, // 14000 Hz
    ],
  ],
  chop: [
    0, 0, 0, 0, // hit
    1.4, 1.4, 1.4, // clean
    1.18, 1.4, 0.82, 1.11, // tail
  ],
  chopHigh: [
    0, 0.1, 0, 0, // hit
    1.4, 0.59, 1.1, // clean
    1.01, 0.18, 0.48, 1.4, // tail
  ],
  open: [UptempoWindow(0.407, 0.109), UptempoWindow(0.867, 0.088)],
  openHigh: [UptempoWindow(0.84, 0.153), UptempoWindow(0.392, 0.119)],
  shut: -6.6,
  shutHigh: -3.4,
  soft: 0.01,
  gritWide: [0.12, 0.4, 0.64, 0.84, 0.83, 0.77],
  clipHard: 12,
);

/// A rougher one that opens up again in its tail.
const _ripOpen = UptempoTone(
  beatMs: 324.32,
  cleanFrom: 40,
  cleanTo: 120,
  at: [
    0, 6, 14, 37.5, // hit
    42.5, 72, 117.5, // clean
    122.5, 170, 230.1, 316.1, // tail
  ],
  low: [
    -22.7, -19.4, -15, -16, // hit
    -16.8, -17.6, -17.4, // clean
    -16.2, -17.4, -16.2, -16.9, // tail
  ],
  lowEdge: [
    0.05, 0.38, 9, 9, // hit
    9, 6.52, 6.56, // clean
    9, 9, 9, 5.55, // tail
  ],
  lowOctave: [
    -9, -9, -11.6, -25.3, // hit
    -12.5, -18.6, -32.7, // clean
    -29.5, -24.7, -13.9, -15.3, // tail
  ],
  triangle: 0,
  lowTurn: 0.875,
  octaveTurn: -0.359,
  fall: [
    (0, 376.3), (4, 286.3), (10, 157.3), (13, 121.4), (16.4, 120),
    (18.4, 107.3), (21.8, 93.3), (25.5, 87.3), (30.4, 71.3), (35.2, 65.3),
    (40.5, 55.3), (45, 46.3), (51.3, 38.3), (57.8, 32.3), (65.5, 26.9),
    (72.2, 22.8), (79.5, 17), (86.5, 11.5), (98.2, 8.1), (107.1, 6.3),
    (113.5, 5), (127.2, 2.8), (138.8, 2.2), (148.2, 1.4), (172.5, 0), // ms, Hz
  ],
  grit: [
    [
      -66.7, -50.9, -26.2, -26.6,
      -24.7, -26.9, -33.9, -21.4, -30.9, -27.9, -29.7, // 500 Hz
    ],
    [
      -16.4, -13.3, -25.9, -20.5,
      -21.3, -32, -31, -24.2, -21.8, -20.7, -27.7, // 1000 Hz
    ],
    [
      -34.5, -29.6, -26.2, -24.9,
      -25.4, -35.7, -39.5, -31, -31, -27.3, -39.5, // 2000 Hz
    ],
    [
      -25.2, -25.1, -26.6, -28.6,
      -22.7, -37.4, -38.7, -43, -55.7, -23.1, -40, // 4000 Hz
    ],
    [
      -21.2, -27.9, -27.3, -26.7,
      -24.2, -35.5, -49, -38.4, -46.9, -21.3, -39.4, // 8000 Hz
    ],
    [
      -29.9, -35.3, -36, -39.5,
      -29.7, -36.8, -57.6, -63.3, -63.1, -29.4, -51.8, // 14000 Hz
    ],
  ],
  chop: [
    1.4, 1.4, 1.33, 1.3, // hit
    0.02, 0.25, 1.22, // clean
    0.65, 0.59, 0.6, 0.83, // tail
  ],
  chopHigh: [
    0, 0.3, 0, 0, // hit
    0.07, 0.07, 0.67, // clean
    0, 1.4, 0.6, 0, // tail
  ],
  open: [UptempoWindow(0.629, 0.031), UptempoWindow(0.883, 0.059)],
  openHigh: [UptempoWindow(0.674, 0.241), UptempoWindow(0.231, 0.178, -2.3)],
  shut: -4.7,
  shutHigh: -8.4,
  soft: 0.01,
  gritWide: [0.35, 0.29, 0.36, 0.45, 0.5, 1.06],
  clipHard: 12,
);

/// The typical one.
const _plunge = UptempoTone(
  beatMs: 272.73,
  cleanFrom: 60,
  cleanTo: 140,
  at: [
    0, 6, 14, 25, 57.5, // hit
    62.5, 92, 137.5, // clean
    142.5, 172.1, 210.5, 264.2, // tail
  ],
  low: [
    -14.6, -13.4, -24.8, -16.4, -11.1, // hit
    -7.9, -11, -13.6, // clean
    -12.3, -8.3, -16.1, -15.1, // tail
  ],
  lowEdge: [
    0.05, 0.05, 0.53, 1.61, 1.04, // hit
    0.31, 0.92, 1.15, // clean
    0.98, 1.9, 3.45, 2.09, // tail
  ],
  lowOctave: [
    -28.3, -21.9, -28.7, -19.7, -21.2, // hit
    -29.9, -28.4, -10.8, // clean
    -44.8, -25.4, -26.5, -28.1, // tail
  ],
  triangle: 0.196,
  lowTurn: 0.102,
  octaveTurn: -0.318,
  fall: [
    (0, 2151.8), (4, 1151.8), (8.2, 571.8), (12, 371.8), (17.1, 271.8),
    (24, 201.8), (30.9, 166.8), (38.1, 137.8), (46.2, 116.8), (51.7, 106.8),
    (59.7, 91.8), (66.5, 80.8), (75, 67.8), (84.6, 58.8), (92.1, 44),
    (106.3, 34.9), (117, 24.1), (125.4, 11.5), (113.9, 1.4), (125, 0), // ms, Hz
  ],
  grit: [
    [
      -28.5, -22.9, -67.7, -42.8, -63.4,
      -33.6, -62.2, -34.4, -23.3, -27, -36.9, -42.2, // 500 Hz
    ],
    [
      -49.1, -60.8, -48.2, -37.6, -38.9,
      -39.4, -41.2, -39.4, -25.1, -34.2, -30.3, -41.4, // 1000 Hz
    ],
    [
      -40, -25.6, -27.4, -38, -42.2,
      -44.9, -80, -41.1, -28.7, -30.7, -32, -42.1, // 2000 Hz
    ],
    [
      -17.9, -17.7, -43.7, -35.1, -30.1,
      -21.2, -40.4, -42.4, -23.7, -33.7, -30.2, -40, // 4000 Hz
    ],
    [
      -16.7, -21.7, -26.9, -26.1, -28.4,
      -20.4, -34.5, -50.7, -32.4, -21.7, -38, -66.4, // 8000 Hz
    ],
    [
      -17.7, -15.6, -29.9, -29.8, -30.9,
      -28.5, -38, -27, -22.6, -35.6, -33.9, -36.8, // 14000 Hz
    ],
  ],
  chop: [
    0, 0, 1.25, 0.36, 0.23, // hit
    0.24, 0.19, 1.4, // clean
    0, 0.63, 0.68, 0.55, // tail
  ],
  chopHigh: [
    0.06, 0.06, 0.33, 0.37, 0.4, // hit
    0.08, 1.4, 1.29, // clean
    0.52, 1.12, 0.92, 0.61, // tail
  ],
  open: [UptempoWindow(0.737, 0.116), UptempoWindow(0.232, 0.121, -0.3)],
  openHigh: [UptempoWindow(0.204, 0.031), UptempoWindow(0.063, 0.092, -3.4)],
  shut: -8.6,
  shutHigh: -3,
  soft: 0.132,
  gritWide: [0.71, 0.92, 0.2, 0.31, 0.55, 0.63],
  clipHard: 12,
);

/// The tones of each of them.
const howlTones = [_howl, _howlLow];
const stutterTones = [_stutter, _stutterLow, _stutterLate];
const ripTones = [_rip, _ripOpen];
const plungeTones = [_plunge];

StrikeFn _strikes(List<UptempoTone> tones) =>
    (s) => strikeUptempo(s, tones[s.variation.clamp(0, tones.length - 1)]);

double _near(double bpm, double best, double wide) {
  final d = math.log(bpm / best) / math.ln2 / wide;
  return math.exp(-d * d);
}

double _fit(double v) => v.clamp(0.0, 1.0).toDouble();

/// The fills at the end of eight bars and at the end of a drop.
final _small = [
  bar16([0, 4, 6, 8, 10, 12, 14]),
  bar16([0, 4]),
  bar16([0, 2, 4, 8, 10, 12, 14]),
  bar16([0, 4, 8, 12, 14, 15]),
];
final _big = [
  <KickStep>[],
  bar16([0, 4]),
  bar16([0, 2, 4, 6, 8, 10, 12, 14]),
];

KickGroove _groove(String name, List<List<num>> bars) => KickGroove(
  name,
  [for (final b in bars) bar16(b)],
  smallFills: _small,
  bigFills: _big,
);

/// Straight beats with a double now and then.
final _march = _groove('march', const [
  [0, 4, 8, 12],
  [0, 4, 8, 12, 14],
  [0, 4, 8, 12],
  [0, 4, 8, 10, 12],
  [0, 4, 8, 12],
  [0, 2, 4, 8, 12],
  [0, 4, 8, 12],
  [0, 4, 8, 10, 12, 14],
]);

/// Doubles in every other bar, and a bar of nothing else.
final _doubles = _groove('doubles', const [
  [0, 4, 8, 12],
  [0, 4, 6, 8, 10, 12, 14],
  [0, 4, 8, 12],
  [0, 4, 8, 12, 14],
  [0, 2, 4, 8, 12],
  [0, 4, 6, 8, 12],
  [0, 4, 8, 12],
  [0, 2, 4, 6, 8, 12],
]);

/// Groups that lean on the next beat.
final _lean = _groove('lean', const [
  [0, 4, 8, 12],
  [0, 4, 6, 8, 12],
  [0, 2, 4, 8, 12],
  [0, 4, 8, 12, 14],
  [0, 4, 8, 12],
  [0, 4, 6, 8, 12],
  [0, 4, 8, 10, 12, 14],
  [0, 4, 8, 12],
]);

/// Threes against the beat in every fourth bar.
final _thirds = _groove('thirds', const [
  [0, 4, 8, 12],
  [0, 4, 8, 12],
  [0, 4, 8, 12, 14],
  [0, 4, 8, 10.67, 13.33],
  [0, 4, 8, 12],
  [0, 2, 4, 8, 12],
  [0, 4, 8, 12],
  [0, 4, 8, 10.67, 13.33],
]);

KickMixRule _ruleOf(String id) =>
    uptempoFlavors.firstWhere((f) => f.id == id).mix;

final moreUptempoKicks = [
  KickFlavor(
    id: 'uptempo_howl',
    label: 'Howl',
    help: 'A clean low punch, then a tone that howls up to the next hit.',
    bpm: (150, 280),
    fit: (f) => _fit(
      0.5 +
          0.14 * _near(f.kickBpm, 205, 0.3) +
          0.24 * (f.energy - 0.5) +
          0.12 * (0.5 - f.vocals),
    ),
    strike: _strikes(howlTones),
    lowest: 36.7,
    variations: howlTones.length,
    len: uptempoFlavors.first.len,
    mix: _ruleOf('uptempo_beep'),
    hardness: 0.9,
    grooves: [_lean, _march],
  ),
  KickFlavor(
    id: 'uptempo_stutter',
    label: 'Stutter',
    help: 'A clean low note the tone comes back over in bursts.',
    bpm: (140, 270),
    fit: (f) => _fit(
      0.5 +
          0.14 * _near(f.kickBpm, 185, 0.3) +
          0.2 * (f.bassClarity - 0.5) +
          0.12 * (f.energy - 0.5),
    ),
    strike: _strikes(stutterTones),
    lowest: 36.7,
    variations: stutterTones.length,
    len: uptempoFlavors.first.len,
    mix: _ruleOf('uptempo_step'),
    hardness: 0.75,
    grooves: [_march, _doubles],
  ),
  KickFlavor(
    id: 'uptempo_ripper',
    label: 'Ripper',
    help: 'A deep hit with a hard edge that rips on all through the beat.',
    bpm: (140, 280),
    fit: (f) => _fit(
      0.5 +
          0.14 * _near(f.kickBpm, 200, 0.3) +
          0.14 * (f.vocals - 0.5) +
          (f.minor ? 0.06 : 0),
    ),
    strike: _strikes(ripTones),
    lowest: 36.7,
    variations: ripTones.length,
    len: uptempoFlavors.first.len,
    mix: _ruleOf('uptempo_rumble'),
    hardness: 0.7,
    grooves: [_doubles, _thirds],
  ),
  KickFlavor(
    id: 'uptempo_plunge',
    label: 'Plunge',
    help: 'A slow deep plunge with hardly anything on top.',
    bpm: (150, 280),
    fit: (f) => _fit(
      0.44 +
          0.12 * _near(f.kickBpm, 215, 0.3) +
          0.24 * (0.5 - f.brightness) +
          0.16 * (f.vocals - 0.5),
    ),
    strike: _strikes(plungeTones),
    lowest: 36.7,
    variations: plungeTones.length,
    len: uptempoFlavors.first.len,
    mix: _ruleOf('uptempo_drop'),
    hardness: 0.4,
    grooves: [_march, _lean],
  ),
];
