part of 'zaag_kick_krach.dart';

// The krach kicks, each a recipe of chosen numbers: which metal, how it moves,
// and how much low and metal there is after a hit and through every beat of a
// long kick.

/// What the kicks with a loud tone keep to (see [KrachCalm]).
const _calm = KrachCalm();

/// The same for a bark: one shout, and what comes after it stays well under it.
const _calmBark = KrachCalm(fall: 0.45);

/// For the clear ones: they stay as they are, but for the hardest hits on the high
/// notes.
const _calmLast = KrachCalm(
  hit: -5,
  then: -12.5,
  sinks: 40,
  fall: 0,
  gallop: 0,
);

/// The same for those that are struck like a pot: its ring may stand out at first.
const _calmPot = KrachCalm(hit: -8, then: -18, ms: 60, fall: 0);

// ---- Wall: the roar that never leaves

/// How it moves, its first clip and its levels: the same for all walls.
const _wallMove = KrachMove(
  copies: 3,
  still: 0.88,
  swing: 0.15,
  rate: 1,
  sides: 0.27,
  start: -0.13,
);
const _wallGrind = KrachGrind(metal: 1.74, ahead: 0.1, cut: 335, ring: 0.4);
const _wallHit = [
  KrachAt(0, 1.6, 1.33, 0),
  KrachAt(7.3, 0.69, 0.84, 0.08),
  KrachAt(14, 0.48, 1.33, 0.14),
  KrachAt(21, 0.37, 1.5, 0.22),
  KrachAt(39, 0.3, 1.23, 0.29),
  KrachAt(77, 0.4, 1, 0.99),
  KrachAt(126, 0.98, 1, 1.18),
  KrachAt(196, 1.84, 1.1, 1.24),
  KrachAt(271, 1.9, 1.04, 1.6),
  KrachAt(313, 2.1, 0.98, 1.82),
  KrachAt(955, 1.88, 0.66, 2),
];

/// They are struck like a pot: a short knock that settles near 450 Hz (the first
/// tone is its upper part and gone at once), then one clear ring (two tones next
/// to each other, so that it swells once) with a few others beside it, until the
/// rough metal comes back over them. (The second wall is struck on a pot a little
/// smaller, the third on a bigger one.)
const _pot = [
  KrachMode(760, db: -8, turn: 0.1, at: 0.5, fall: 0.8),
  KrachMode(
    733,
    db: -16.5,
    right: 9.3,
    turn: 0.25,
    apart: -0.11,
    at: 12,
    fall: 0.075,
  ),
  KrachMode(
    1018,
    db: -11.2,
    right: 3.9,
    turn: 0.7,
    apart: -0.06,
    at: 15,
    fall: 0.05,
  ),
  KrachMode(
    1425,
    db: -5,
    right: 1.5,
    turn: 0.72,
    apart: -0.37,
    at: 11,
    fall: 0.25,
  ),
  KrachMode(
    1465,
    db: -3,
    right: 5.5,
    turn: 0.23,
    apart: -0.025,
    at: 17.5,
    fall: 0.24,
  ),
  KrachMode(
    1710,
    db: -9,
    right: -1,
    turn: 0.34,
    apart: 0.15,
    at: 10,
    fall: 0.015,
  ),
  KrachMode(
    2646,
    db: -11.5,
    right: 8.3,
    turn: 0.54,
    apart: -0.47,
    at: 27.5,
    fall: 0.25,
  ),
];

/// The main one, a long wall: the metal never leaves, it only wanders.
const krachWall1 = KrachKick(
  metals: [
    KrachMetal(grit: -6.5, gritFrom: 400, gritFall: 2.5, seed: 3),
    KrachMetal(
      grit: -11,
      gritFrom: 100,
      gritFall: 3,
      peaks: [(1070, 8), (1470, 18.5)],
      width: 0.18,
      apart: 1,
      seed: 3,
    ),
    KrachMetal(
      tones: [KrachTone(1030, db: 12), KrachTone(1430, db: 9.5)],
      grit: -5.5,
      gritFrom: 345,
      gritFall: 3,
      peaks: [(465, 2), (955, 13.5), (1540, 15.5), (2400, 8)],
      width: 0.16,
      apart: 1,
      seed: 3,
    ),
  ],
  move: _wallMove,
  grind: _wallGrind,
  ring: KrachRing(modes: _pot),
  hit: _wallHit,
  lowAt: 0.71,
  knock: 1.3,
  knockHz: 457,
  knockMs: 20,
  knockUp: 1.9,
  knockUpMs: 2,
  monoHz: 250,
  quick: 0.8,
  calm: _calmPot,
  crisp: true,
);

/// The same wall of another piece of metal, with a light gallop: in every beat
/// of a long one the metal gives way a little and comes back.
const krachWall2 = KrachKick(
  metals: [
    KrachMetal(grit: -6.5, gritFrom: 400, gritFall: 2.5, seed: 12),
    KrachMetal(
      grit: -11,
      gritFrom: 100,
      gritFall: 3,
      peaks: [(1070, 8), (1470, 18.5)],
      width: 0.18,
      apart: 1,
      seed: 12,
    ),
    KrachMetal(
      tones: [KrachTone(1030, db: 12), KrachTone(1430, db: 9.5)],
      grit: -5.5,
      gritFrom: 345,
      gritFall: 3,
      peaks: [(465, 2), (955, 13.5), (1540, 15.5), (2400, 8)],
      width: 0.16,
      apart: 1,
      seed: 12,
    ),
  ],
  move: _wallMove,
  grind: _wallGrind,
  ring: KrachRing(modes: _pot, tune: 1.015),
  hit: _wallHit,
  roll: [
    KrachAt(0, 1.95, 0.74, 2),
    KrachAt(26, 1.95, 0.84, 2),
    KrachAt(68, 1.9, 0.74, 2),
    KrachAt(105, 1.75, 0.4, 2),
    KrachAt(135, 1.75, 0.4, 2),
    KrachAt(200, 1.85, 0.6, 2),
    KrachAt(375, 1.95, 0.74, 2),
  ],
  hitStays: true,
  lowAt: 0.71,
  knock: 1.3,
  knockHz: 457,
  knockMs: 20,
  knockUp: 1.9,
  knockUpMs: 2,
  monoHz: 250,
  quick: 0.8,
  calm: _calmPot,
  crisp: true,
);

/// A lower one: all of its metal stands a little under that of the first. A long
/// one gallops: the metal hits, makes room for the low, and grows back.
const krachWall3 = KrachKick(
  metals: [
    KrachMetal(grit: -6.5, gritFrom: 400, gritFall: 2.5, seed: 12),
    KrachMetal(
      grit: -11,
      gritFrom: 100,
      gritFall: 3,
      peaks: [(910, 8), (1250, 18.5)],
      width: 0.18,
      apart: 1,
      seed: 12,
    ),
    KrachMetal(
      tones: [KrachTone(875, db: 12), KrachTone(1215, db: 9.5)],
      grit: -5.5,
      gritFrom: 345,
      gritFall: 3,
      peaks: [(465, 2), (810, 13.5), (1310, 15.5), (2040, 8)],
      width: 0.16,
      apart: 1,
      seed: 12,
    ),
  ],
  move: _wallMove,
  grind: _wallGrind,
  ring: KrachRing(modes: _pot, tune: 0.87),
  hit: _wallHit,
  roll: [
    KrachAt(0, 2, 0.8, 2),
    KrachAt(28, 2, 0.98, 2),
    KrachAt(66, 1.95, 0.78, 2),
    KrachAt(98, 1.7, 0.24, 2),
    KrachAt(160, 1.7, 0.24, 2),
    KrachAt(215, 1.8, 0.58, 2),
    KrachAt(375, 2, 0.8, 2),
  ],
  hitStays: true,
  lowAt: 0.71,
  knock: 1.3,
  knockHz: 457,
  knockMs: 20,
  knockUp: 1.9,
  knockUpMs: 2,
  monoHz: 250,
  quick: 0.8,
  crisp: true,
);

// ---- One tone: a squeal that bends inside every wave of the low

/// The squeal over a long clean low that it grinds its way back into.
const krachTone1 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(1125, db: 7, bend: 90, bendAt: 0.45),
        KrachTone(3380, db: 1.5, bend: 90, bendAt: 0.45),
      ],
      grit: -17.5,
      gritFrom: 390,
      gritFall: 0.5,
      peaks: [(3725, 4.5)],
      width: 0.25,
      edge: 0.21,
      seed: 31,
    ),
    KrachMetal(
      tones: [
        KrachTone(
          1125,
          db: -15.5,
          bend: 90,
          bendAt: 0.45,
          gate: 0.86,
          gateAt: 0.69,
        ),
      ],
      grit: 0,
      gritFrom: 241,
      gritFall: 0,
      burst: 0.88,
      burstDown: 0.84,
      burstAt: 0.14,
      edge: 1,
      seed: 34,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.285,
    swing: 0.08,
    rate: 1,
    sides: 0.18,
    start: -0.08,
  ),
  hit: [
    KrachAt(0, 0.44, 0.94, 0.09),
    KrachAt(19, 1.04, 0.96, 0.13),
    KrachAt(82, 0.52, 0.84, 0.38),
    KrachAt(113, 1.76, 0.6, 0.93),
    KrachAt(201, 4, 0.46, 1),
    KrachAt(267, 1.44, 0.58, 0.62),
    KrachAt(376, 0.82, 0.72, 0),
  ],
  roll: [
    KrachAt(0, 0.42, 1.3, 0.17),
    KrachAt(17, 0.48, 1.66, 0.14),
    KrachAt(66, 0.71, 1.08, 0),
    KrachAt(77, 0.83, 1.34, 0),
    KrachAt(126, 1.5, 0.66, 0.93),
    KrachAt(137, 1.7, 0.28, 0.98),
    KrachAt(215, 1.28, 0.245, 0.59),
    KrachAt(268, 1.02, 0.53, 0.51),
    KrachAt(291, 0.84, 0.8, 0.4),
    KrachAt(375, 0.42, 1.3, 0.17),
  ],
  rollsFrom: 150,
  lowTop: 2.74,
  hiss: 0.34,
  hissMs: 17,
  hissHz: 2250,
  wide: 0.6,
  opensMs: 276,
  monoHz: 400,
  dips: 0.1,
  calm: _calm,
);

/// The squeal stays on, with a dense row of tones over it.
const krachTone2 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(1030, db: 4, bend: 45, bendAt: 0.4),
        KrachTone(2060, db: -1.5, bend: 45, bendAt: 0.4),
        KrachTone(3085, db: -6, bend: 45, bendAt: 0.4),
        KrachTone(4115, db: -4, bend: 45, bendAt: 0.4),
        KrachTone(5145, db: -4, bend: 45, bendAt: 0.4),
      ],
      grit: -15,
      gritFrom: 2345,
      gritFall: 1.5,
      edge: -0.8,
      seed: 49,
    ),
    KrachMetal(
      tones: [
        KrachTone(1030, db: -6, bend: 45, bendAt: 0.4, gate: 1, gateAt: 0.1),
        KrachTone(2060, db: 7, bend: 45, bendAt: 0.4, gate: 1, gateAt: 0.42),
        KrachTone(
          3085,
          db: 1.5,
          bend: 45,
          bendAt: 0.4,
          gate: 0.72,
          gateAt: 0.13,
        ),
      ],
      grit: -6.5,
      gritFrom: 810,
      gritFall: 0,
      burst: 0.84,
      burstDown: -0.57,
      burstAt: 0.27,
      edge: -0.3,
      seed: 9,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 2.3,
    swing: 0.13,
    rate: 1,
    sides: 0.21,
    start: -0.08,
  ),
  hit: [
    KrachAt(0, 0.06, 1.64, 0),
    KrachAt(45, 0.92, 1.12, 0.36),
    KrachAt(122, 2.7, 0.44, 0.88),
    KrachAt(136, 3.2, 0.42, 0.87),
    KrachAt(322, 1.7, 1.34, 0.17),
  ],
  roll: [
    KrachAt(0, 1.12, 0.97, 0.12),
    KrachAt(11, 0.85, 1.06, 0.18),
    KrachAt(77, 1.32, 0.89, 0.11),
    KrachAt(106, 1.68, 0.55, 0.66),
    KrachAt(122, 1.74, 0.42, 0.95),
    KrachAt(238, 1.24, 0.57, 0.83),
    KrachAt(316, 1.1, 0.83, 0.42),
    KrachAt(375, 1.12, 0.97, 0.12),
  ],
  fall: [(0, 20), (11, 17.5), (24, 5), (37, 2), (56, 0)],
  rollsFrom: 150,
  lowTop: 1.4,
  hiss: 0.295,
  hissMs: 3,
  wide: 0.88,
  opensMs: 28,
  monoHz: 400,
  dips: 0.5,
  levelDb: -0.6,
  calm: _calm,
);

/// The first one with its squeal lower.
const krachTone3 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(785, db: 7, bend: 120, bendAt: 0.45),
        KrachTone(2350, db: 1.5, bend: 120, bendAt: 0.45),
      ],
      grit: -17.5,
      gritFrom: 390,
      gritFall: 0.5,
      peaks: [(3725, 4.5)],
      width: 0.25,
      edge: 0.21,
      seed: 7,
    ),
    KrachMetal(
      tones: [
        KrachTone(
          785,
          db: -15.5,
          bend: 120,
          bendAt: 0.45,
          gate: 0.86,
          gateAt: 0.69,
        ),
      ],
      grit: 0,
      gritFrom: 241,
      gritFall: 0,
      burst: 0.88,
      burstDown: 0.84,
      burstAt: 0.14,
      edge: 1,
      seed: 11,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.285,
    swing: 0.08,
    rate: 1,
    sides: 0.18,
    start: -0.08,
  ),
  hit: [
    KrachAt(0, 0.44, 0.94, 0.09),
    KrachAt(19, 1.04, 0.96, 0.13),
    KrachAt(82, 0.52, 0.84, 0.38),
    KrachAt(113, 1.76, 0.6, 0.93),
    KrachAt(201, 4, 0.46, 1),
    KrachAt(267, 1.44, 0.58, 0.62),
    KrachAt(376, 0.82, 0.72, 0),
  ],
  roll: [
    KrachAt(0, 0.45, 1.32, 0.22),
    KrachAt(22, 0.5, 1.7, 0.14),
    KrachAt(64, 0.53, 1.16, 0.05),
    KrachAt(76, 0.6, 1.35, 0.04),
    KrachAt(108, 1.26, 0.8, 0.89),
    KrachAt(145, 1.6, 0.225, 1),
    KrachAt(228, 1.46, 0.197, 0.83),
    KrachAt(267, 1.12, 0.5, 0.65),
    KrachAt(303, 0.93, 0.87, 0.38),
    KrachAt(375, 0.45, 1.32, 0.22),
  ],
  rollsFrom: 150,
  lowTop: 2.74,
  hiss: 0.34,
  hissMs: 17,
  hissHz: 2250,
  wide: 0.6,
  opensMs: 276,
  monoHz: 400,
  dips: 0.1,
  calm: _calm,
);

// ---- Dark wall: one clean tone made of jumps, a really empty low, and one clear
// stroke on the way up of every wave

/// A rough hit, a clean low, and strokes that grow into the next beat.
const krachDark1 = KrachKick(
  metals: [
    // The front.
    KrachMetal(
      tones: [KrachTone(441, turn: 0.4)],
      grit: -60,
      hard: 1,
      lean: 0.5,
      leanAt: -0.085,
      seed: 1,
    ),
    // The strokes: one clean one per wave, always at the same place of the low.
    KrachMetal(
      tones: [
        KrachTone(441, turn: 0.158),
        KrachTone(294, db: -26, turn: 0.325),
      ],
      grit: -60,
      hard: 1,
      sag: 0.37,
      stays: 0.34,
      lean: 0.93,
      leanAt: -0.034,
      shut: 0.35,
      seed: 2,
    ),
    // The accent, 40 ms after the beat.
    KrachMetal(
      tones: [KrachTone(441, turn: 0.15), KrachTone(294, db: -18, turn: 0.27)],
      grit: -60,
      hard: 1,
      sag: 0.21,
      stays: 0.14,
      lean: 0.93,
      leanAt: -0.029,
      shut: 0.26,
      seed: 3,
    ),
  ],
  move: KrachMove(copies: 1, still: 0, swing: 0.1, rate: 3, sides: 0.024),
  hit: [
    KrachAt(0, 0.05, 1, 0),
    KrachAt(6, 0.5, 0.9, 0),
    KrachAt(11.7, 0.9, 1.2, 0),
    KrachAt(17, 1.55, 2, 0),
    KrachAt(20.2, 2.3, 1.2, 1),
    KrachAt(83, 2.7, 1.05, 1),
    KrachAt(88, 3.2, 0, 1),
    KrachAt(148, 4.3, 0, 1),
    KrachAt(151, 3.61, 0.24, 1.3),
    KrachAt(172, 5.26, 0.64, 1.3),
    KrachAt(191, 2.59, 0.72, 1.7),
    KrachAt(224, 2.3, 0.8, 1),
    KrachAt(287, 2.1, 0.85, 1.1),
    KrachAt(348, 2, 0.83, 1),
    KrachAt(375, 1.95, 0.74, 1.8),
  ],
  // The gallop: one click after the hole, then more and more jumps in every
  // wave (the metal grows and the low gives way), and most of them just after
  // the next beat.
  roll: [
    KrachAt(0, 1.95, 0.74, 1.8),
    KrachAt(22, 1.35, 0.67, 2),
    KrachAt(44, 1.4, 1.05, 2),
    KrachAt(56, 1.75, 0.93, 1),
    KrachAt(82, 2.45, 0.84, 1.1),
    KrachAt(84, 3.2, 0, 1),
    KrachAt(148, 4.3, 0, 1),
    KrachAt(151, 3.61, 0.24, 1.3),
    KrachAt(172, 5.26, 0.64, 1.3),
    KrachAt(191, 2.59, 0.72, 1.7),
    KrachAt(224, 2.3, 0.8, 1),
    KrachAt(287, 2.1, 0.85, 1.1),
    KrachAt(348, 2, 0.83, 1),
    KrachAt(375, 1.95, 0.74, 1.8),
  ],
  fall: [(6.5, 6), (19.3, 0)],
  rollsFrom: 150,
  lowAt: 0.37,
  hiss: 2,
  hissMs: 0.7,
  dips: 1.2,
  halves: [5],
);

/// The same, but a single hit ends in a hollow tone in place of the low: first as
/// rough as the strokes, then rounder and nearly in the middle. Held, it is the
/// first one.
const krachDark2 = KrachKick(
  metals: [
    KrachMetal(
      tones: [KrachTone(441, turn: 0.4)],
      grit: -60,
      hard: 1,
      lean: 0.5,
      leanAt: -0.085,
      seed: 1,
    ),
    KrachMetal(
      tones: [KrachTone(441, turn: 0.37)],
      grit: -60,
      hard: 1,
      lean: 0.9,
      shut: 0.7,
      seed: 2,
    ),
    KrachMetal(
      tones: [KrachTone(441, turn: 0.37), KrachTone(294, db: -19)],
      grit: -60,
      hard: 1,
      swings: 0.1,
      apart: 0.014,
      seed: 4,
    ),
    KrachMetal(
      tones: [KrachTone(441, turn: 0.37), KrachTone(294, db: -19)],
      grit: -60,
      hard: 0.55,
      stays: 1,
      swings: 0.1,
      apart: 0.004,
      seed: 4,
    ),
  ],
  move: KrachMove(copies: 1, still: 0, swing: 0.2, rate: 3, sides: 0.012),
  hit: [
    KrachAt(0, 0.05, 1, 0),
    KrachAt(6, 0.5, 0.9, 0),
    KrachAt(11.7, 0.9, 1.2, 0),
    KrachAt(17, 1.55, 2, 0),
    KrachAt(20.2, 2.3, 1.2, 1),
    KrachAt(83, 2.7, 1.05, 1),
    KrachAt(88, 3.2, 0, 1),
    KrachAt(162, 4.6, 0, 1),
    KrachAt(168, 3.6, 0.7, 1),
    KrachAt(185, 3, 1, 1),
    KrachAt(212, 2.7, 1.15, 1),
    KrachAt(222, 2.5, 1.3, 1.5),
    KrachAt(238, 2.5, 1.25, 2),
    KrachAt(248, 0.6, 1.1, 2),
    KrachAt(256, 0.05, 1, 3),
    KrachAt(375, 0, 0.77, 3),
  ],
  fall: [(6.5, 6), (19.3, 0)],
  lowTop: 2.82,
  lowAt: 0.37,
  hiss: 2,
  hissMs: 0.7,
  held: krachDark1,
);

/// The strokes lower and stronger.
const krachDark3 = KrachKick(
  metals: [
    // The front.
    KrachMetal(
      tones: [KrachTone(294, turn: 0.43)],
      grit: -60,
      hard: 1,
      sag: 0.3,
      lean: 0.5,
      leanAt: -0.085,
      seed: 21,
    ),
    // The strokes: one clean one per wave, always at the same place of the low.
    KrachMetal(
      tones: [
        KrachTone(294, turn: 0.105),
        KrachTone(441, db: -29, turn: 0.301),
      ],
      grit: -60,
      hard: 1,
      sag: 0.34,
      stays: 0.31,
      lean: 0.83,
      leanAt: -0.026,
      shut: 0.9,
      seed: 14,
    ),
    // The accent, 40 ms after the beat.
    KrachMetal(
      tones: [KrachTone(294, turn: 0.1), KrachTone(441, db: -27, turn: 0.163)],
      grit: -60,
      hard: 1,
      sag: 0.21,
      stays: 0,
      lean: 0.93,
      leanAt: -0.029,
      shut: 0.04,
      seed: 15,
    ),
  ],
  move: KrachMove(copies: 1, still: 0, swing: 0.1, rate: 3, sides: 0.024),
  hit: [
    KrachAt(0, 0.05, 1, 0),
    KrachAt(6, 0.5, 0.9, 0),
    KrachAt(11.7, 0.9, 1.2, 0),
    KrachAt(17, 1.55, 2, 0),
    KrachAt(20.2, 2.3, 1.25, 1),
    KrachAt(83, 2.6, 1.15, 1),
    KrachAt(88, 3.2, 0, 1),
    KrachAt(146, 4.3, 0, 1),
    KrachAt(158, 3.74, 0.23, 1.7),
    KrachAt(176, 5.55, 0.72, 1.3),
    KrachAt(186, 2.81, 0.66, 1.8),
    KrachAt(213, 2.05, 0.75, 1),
    KrachAt(266, 2.04, 0.9, 1.1),
    KrachAt(346, 1.84, 0.85, 1),
    KrachAt(375, 1.48, 0.88, 1.6),
  ],
  roll: [
    KrachAt(0, 1.48, 0.88, 1.6),
    KrachAt(17, 1.35, 0.63, 2),
    KrachAt(49, 1.4, 1.03, 2),
    KrachAt(64, 1.7, 0.79, 1.2),
    KrachAt(80, 2.18, 0.93, 1),
    KrachAt(83.5, 3.2, 0, 1),
    KrachAt(146, 4.3, 0, 1),
    KrachAt(158, 3.74, 0.23, 1.7),
    KrachAt(176, 5.55, 0.72, 1.3),
    KrachAt(186, 2.81, 0.66, 1.8),
    KrachAt(213, 2.05, 0.75, 1),
    KrachAt(266, 2.04, 0.9, 1.1),
    KrachAt(346, 1.84, 0.85, 1),
    KrachAt(375, 1.48, 0.88, 1.6),
  ],
  fall: [(6.5, 6), (19.3, 0)],
  rollsFrom: 150,
  lowAt: 0.37,
  hiss: 2,
  hissMs: 0.7,
  dips: 1.08,
  halves: [5],
);

// ---- Rolling: the metal goes nearly away in the middle of every beat

/// It rolls in fine sharp grains.
const krachRoll1 = KrachKick(
  metals: [
    KrachMetal(
      tones: [KrachTone(910, db: 5, bend: 69, bendAt: 0.37)],
      grit: -14.5,
      gritFrom: 1315,
      gritFall: 1.5,
      peaks: [(3285, 4)],
      width: 0.2,
      burst: 0.35,
      burstDown: 0.74,
      burstAt: 0.18,
      edge: -0.35,
      apart: 0.05,
      seed: 1,
    ),
    KrachMetal(
      grit: -11.5,
      gritFrom: 470,
      gritFall: 5,
      peaks: [(940, 12)],
      width: 0.15,
      burst: 0.67,
      burstDown: -0.46,
      burstAt: 0.03,
      edge: 1,
      apart: 0.03,
      seed: 2,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.5,
    swing: 0.195,
    rate: 1,
    sides: -0.13,
    start: 0.11,
  ),
  hit: [
    KrachAt(0, 0.075, 0.32, 0.47),
    KrachAt(14, 0.07, 1.18, 0.3),
    KrachAt(26, 1.24, 1.52, 0.26),
    KrachAt(106, 2.5, 0.68, 0.27),
    KrachAt(144, 7, 0.29, 0.37),
    KrachAt(156, 2.6, 0.245, 0.53),
    KrachAt(224, 2.5, 0.48, 0.74),
    KrachAt(303, 3, 0.8, 0.75),
  ],
  roll: [
    KrachAt(0, 2.6, 0.67, 0.29),
    KrachAt(15, 2.6, 0.75, 0.19),
    KrachAt(28, 2.25, 0.82, 0.05),
    KrachAt(72, 1.9, 0.75, 0.05),
    KrachAt(90, 2, 0.57, 0.14),
    KrachAt(119, 2, 0.255, 0.31),
    KrachAt(180, 1.38, 0.18, 0.63),
    KrachAt(227, 1.54, 0.37, 0.73),
    KrachAt(247, 2.6, 0.47, 0.63),
    KrachAt(295, 2.5, 0.61, 0.45),
    KrachAt(333, 2.6, 0.67, 0.29),
  ],
  fall: [(0, 19.5), (18, 17.5), (27, 8.5), (45, 3), (54, 0)],
  beatMs: 333.33,
  rollsFrom: 150,
  lowTop: 1.38,
  wide: 0.56,
  opensMs: 222,
  monoHz: 400,
  dips: 0.9,
);

/// Rougher, and lower in its tone.
const krachRoll2 = KrachKick(
  metals: [
    KrachMetal(
      tones: [KrachTone(655, db: 8.5, bend: 18, bendAt: 0.26)],
      grit: -8,
      gritFrom: 515,
      gritFall: 4,
      peaks: [(2875, 5)],
      width: 0.13,
      burst: 0.73,
      burstDown: 0.42,
      burstAt: -0.08,
      edge: -0.83,
      apart: 0.05,
      seed: 39,
    ),
    KrachMetal(
      grit: -15.5,
      gritFrom: 630,
      gritFall: 4.5,
      peaks: [(730, 10)],
      width: 0.3,
      burst: 0.68,
      burstDown: -1,
      burstAt: -0.06,
      edge: -0.65,
      apart: 0.03,
      seed: 2,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.6,
    swing: 0.3,
    rate: 1,
    sides: 0.16,
    start: -0.1,
  ),
  hit: [
    KrachAt(0, 0.01, 0.64, 0.29),
    KrachAt(15, 0.095, 1.78, 0.22),
    KrachAt(27, 0.76, 2.2, 0.29),
    KrachAt(77, 1.22, 0.84, 1),
    KrachAt(109, 7, 0.38, 0.92),
    KrachAt(144, 1.72, 0.275, 0.74),
    KrachAt(182, 4.1, 0.32, 0.85),
    KrachAt(273, 1.48, 0.6, 0.86),
    KrachAt(406, 2.3, 1.86, 0.78),
  ],
  roll: [
    KrachAt(0, 1.36, 1.5, 0.26),
    KrachAt(24, 1.3, 2.4, 0.17),
    KrachAt(63, 1.2, 2.4, 0.16),
    KrachAt(76, 1.18, 1.9, 0.43),
    KrachAt(99, 1.85, 0.3, 1),
    KrachAt(111, 3.9, 0.136, 1),
    KrachAt(214, 2.4, 0.34, 0.86),
    KrachAt(273, 1.62, 0.68, 0.53),
    KrachAt(305, 1.5, 1.05, 0.35),
    KrachAt(333, 1.36, 1.5, 0.26),
  ],
  fall: [(0, 20), (16, 17), (28, 6.5), (36, 2), (79, 0)],
  beatMs: 333.33,
  rollsFrom: 150,
  lowTop: 4.78,
  lowAt: 0.95,
  wide: 0.56,
  opensMs: 160,
  monoHz: 400,
  dips: 0.7,
);

/// Brighter: the metal stands higher.
const krachRoll3 = KrachKick(
  metals: [
    KrachMetal(
      tones: [KrachTone(1395, db: 5, bend: 45, bendAt: 0.37)],
      grit: -14.5,
      gritFrom: 1315,
      gritFall: 1.5,
      peaks: [(3285, 4)],
      width: 0.2,
      burst: 0.35,
      burstDown: 0.74,
      burstAt: 0.18,
      edge: -0.35,
      apart: 0.05,
      seed: 12,
    ),
    KrachMetal(
      grit: -11.5,
      gritFrom: 470,
      gritFall: 5,
      peaks: [(1395, 12)],
      width: 0.15,
      burst: 0.67,
      burstDown: -0.46,
      burstAt: 0.03,
      edge: 1,
      apart: 0.03,
      seed: 9,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.5,
    swing: 0.195,
    rate: 1,
    sides: -0.13,
    start: 0.11,
  ),
  hit: [
    KrachAt(0, 0.075, 0.32, 0.47),
    KrachAt(14, 0.07, 1.18, 0.3),
    KrachAt(26, 1.24, 1.52, 0.26),
    KrachAt(106, 2.5, 0.68, 0.27),
    KrachAt(144, 7, 0.29, 0.37),
    KrachAt(156, 2.6, 0.245, 0.53),
    KrachAt(224, 2.5, 0.48, 0.74),
    KrachAt(303, 3, 0.8, 0.75),
  ],
  roll: [
    KrachAt(0, 1.7, 0.65, 0.31),
    KrachAt(27, 1.72, 0.8, 0),
    KrachAt(74, 1.34, 0.88, 0),
    KrachAt(90, 1.45, 0.66, 0.38),
    KrachAt(114, 1.8, 0.23, 0.44),
    KrachAt(182, 1.58, 0.15, 0.5),
    KrachAt(220, 1.64, 0.3, 0.25),
    KrachAt(294, 2.7, 0.45, 0.05),
    KrachAt(333, 1.7, 0.65, 0.31),
  ],
  fall: [(0, 19.5), (18, 17.5), (27, 8.5), (45, 3), (54, 0)],
  beatMs: 333.33,
  rollsFrom: 150,
  lowTop: 1.38,
  wide: 0.56,
  opensMs: 222,
  monoHz: 400,
  dips: 0.9,
);

// ---- Bark: one hoarse shout over the low

// One voice, one hit. The low is there with the shout and stays; the metal has
// the tone of the shout from the first wave to the last, and only gets darker
// and brighter, smoother and rougher (the three metals of each: the shout, its
// dark and rough end, and the bright, rough way up to the next hit). After a
// single hit it dies away for good. Held, it dips shortly in every beat and
// grows evenly into the next hit: nothing strikes between two hits, and no other
// tone answers.

/// Bark 1: a hoarse shout around 750 Hz, the lowest and the longest of the
/// three: held, it is a third of the beat.
const krachBark1 = KrachKick(
  metals: [
    KrachMetal(
      tones: [KrachTone(755, db: 2, bend: -55), KrachTone(2320, db: -7)],
      grit: -31.5,
      gritFrom: 615,
      gritFall: 2.5,
      peaks: [(4195, 5)],
      width: 0.79,
      seed: 1,
    ),
    KrachMetal(
      tones: [KrachTone(755, gate: 0.51, gateAt: 0.48)],
      grit: -14,
      gritFrom: 495,
      gritFall: 4.5,
      seed: 1,
    ),
    KrachMetal(
      tones: [KrachTone(755, db: 1, bend: -55), KrachTone(2320, db: -5)],
      grit: -17,
      gritFrom: 700,
      gritFall: 2.5,
      seed: 1,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.54,
    swing: 0.185,
    rate: 1,
    sides: 0.24,
    start: -0.05,
  ),
  hit: [
    KrachAt(0, 2.7, 2.1, 0.35),
    KrachAt(24, 3.3, 2.7, 0.15),
    KrachAt(75, 3.7, 2.3, 0.15),
    KrachAt(115, 4, 1.35, 0.5),
    KrachAt(160, 4, 0.9, 0.9),
    KrachAt(230, 3.8, 0.66, 1),
    KrachAt(375, 3.4, 0.46, 1),
  ],
  roll: [
    KrachAt(0, 2, 2.7, 0.3),
    KrachAt(24, 1.9, 3.3, 0.1),
    KrachAt(80, 2.4, 2.8, 0.1),
    KrachAt(122, 3.8, 1.2, 0.5),
    KrachAt(155, 4.2, 0.38, 1),
    KrachAt(195, 3.7, 0.4, 1.2),
    KrachAt(260, 3.5, 0.6, 1.6),
    KrachAt(325, 3.3, 0.9, 1.9),
    KrachAt(355, 2.9, 1.2, 1.6),
    KrachAt(375, 2, 2.7, 0.3),
  ],
  rollsFrom: 118,
  wide: 1.6,
  opensMs: 10,
  monoHz: 500,
  quick: 0.8,
  dips: 0.3,
  calm: _calmBark,
);

/// Bark 2: the shout is higher (1350 Hz). Held, it gallops with a shorter shout
/// and the longest dip.
const krachBark2 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(1360, db: 0.5, gate: 0.38, gateAt: 0.48),
        KrachTone(2680, db: -8.5),
      ],
      grit: -19,
      gritFrom: 1165,
      gritFall: 5.5,
      peaks: [(4830, 6)],
      width: 0.26,
      seed: 1,
    ),
    KrachMetal(
      tones: [KrachTone(1360, db: 1, gate: 0.72, gateAt: 0.04)],
      grit: -12,
      gritFrom: 550,
      gritFall: 4.5,
      seed: 2,
    ),
    KrachMetal(
      tones: [
        KrachTone(1360, db: 1, gate: 0.28, gateAt: 0.94),
        KrachTone(2680, db: -5),
      ],
      grit: -17,
      gritFrom: 900,
      gritFall: 3,
      seed: 2,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.46,
    swing: 0.185,
    rate: 1,
    sides: 0.23,
    start: -0.18,
  ),
  hit: [
    KrachAt(0, 2.1, 2, 0),
    KrachAt(26, 2.6, 2.7, 0),
    KrachAt(60, 2.9, 2.2, 0.15),
    KrachAt(95, 3.5, 1.15, 0.5),
    KrachAt(135, 3.6, 0.85, 0.9),
    KrachAt(210, 3.4, 0.62, 1),
    KrachAt(375, 3, 0.44, 1),
  ],
  roll: [
    KrachAt(0, 1.8, 2.3, 0),
    KrachAt(26, 1.7, 3.1, 0),
    KrachAt(60, 2, 2.4, 0.2),
    KrachAt(95, 2.8, 1.1, 0.6),
    KrachAt(130, 3, 0.3, 1),
    KrachAt(185, 2.7, 0.34, 1.2),
    KrachAt(260, 2.4, 0.55, 1.6),
    KrachAt(325, 2.2, 0.85, 1.9),
    KrachAt(355, 2, 1.15, 1.6),
    KrachAt(375, 1.8, 2.3, 0),
  ],
  rollsFrom: 98,
  wide: 1.48,
  opensMs: 8,
  monoHz: 500,
  dips: 0.3,
  calm: _calmBark,
);

/// Bark 3: as bark 2, its shout a third lower and rougher. Held, it gallops with
/// the shortest shout and dip: it is on its way up before half the beat.
const krachBark3 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(1090, db: 0.5, gate: 0.38, gateAt: 0.48),
        KrachTone(2145, db: -8.5),
      ],
      grit: -19,
      gritFrom: 1165,
      gritFall: 5.5,
      peaks: [(4105, 6)],
      width: 0.26,
      seed: 11,
    ),
    KrachMetal(
      tones: [KrachTone(1090, db: 1, gate: 0.72, gateAt: 0.04)],
      grit: -11.5,
      gritFrom: 550,
      gritFall: 4.5,
      seed: 12,
    ),
    KrachMetal(
      tones: [
        KrachTone(1090, db: 1, gate: 0.28, gateAt: 0.94),
        KrachTone(2145, db: -5),
      ],
      grit: -16,
      gritFrom: 800,
      gritFall: 3,
      seed: 12,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.46,
    swing: 0.185,
    rate: 1,
    sides: 0.23,
    start: -0.18,
  ),
  hit: [
    KrachAt(0, 2.1, 2.1, 0),
    KrachAt(24, 2.6, 2.7, 0),
    KrachAt(52, 2.9, 2.2, 0.15),
    KrachAt(82, 3.5, 1.15, 0.5),
    KrachAt(120, 3.6, 0.88, 0.9),
    KrachAt(200, 3.4, 0.64, 1),
    KrachAt(375, 3, 0.45, 1),
  ],
  roll: [
    KrachAt(0, 1.8, 2.4, 0),
    KrachAt(24, 1.7, 3, 0),
    KrachAt(50, 2, 2.3, 0.1),
    KrachAt(78, 2.8, 1, 0.6),
    KrachAt(108, 2.8, 0.34, 1),
    KrachAt(145, 2.5, 0.37, 1.1),
    KrachAt(230, 2.4, 0.58, 1.5),
    KrachAt(310, 2.2, 0.85, 1.8),
    KrachAt(355, 2, 1.15, 1.6),
    KrachAt(375, 1.8, 2.4, 0),
  ],
  rollsFrom: 82,
  wide: 1.48,
  opensMs: 8,
  monoHz: 500,
  dips: 0.3,
  calm: _calmBark,
);

// ---- Triplets: two tones that take turns in every wave

/// Triplet 1: two tones take turns in every wave (930 and 550 Hz); the low
/// is gone until 110 ms. A long one gallops in triplets: a hit, a third of the
/// beat for the low, a push into the next hit.
const krachTriplet1 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(950, db: 8.5, bend: 6, bendAt: 0.9, gate: 0.87, gateAt: 0.09),
        KrachTone(
          565,
          db: -0.5,
          bend: -52,
          bendAt: 0.92,
          gate: 0.46,
          gateAt: 0.42,
        ),
      ],
      grit: -20.5,
      gritFrom: 420,
      gritFall: 3.5,
      burst: 0.56,
      seed: 1,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.225,
    swing: 0.18,
    rate: 1,
    sides: 0.48,
    start: -0.04,
  ),
  hit: [
    KrachAt(0, 0.32, 2.4),
    KrachAt(86, 0.185, 3.3),
    KrachAt(119, 1.26, 3.4),
    KrachAt(140, 2.7, 2.8),
    KrachAt(189, 5.7, 2),
    KrachAt(372, 2.5, 0.9),
  ],
  roll: [
    KrachAt(0, 7.5, 2.8),
    KrachAt(27, 7.5, 3.3),
    KrachAt(66, 6.5, 2.5),
    KrachAt(108, 2.4, 0.4),
    KrachAt(195, 2.4, 0.36),
    KrachAt(245, 4, 1.7),
    KrachAt(375, 7.5, 2.8),
  ],
  wide: 1.6,
  monoHz: 500,
  quick: 0.85,
  waits: 0.33,
  dips: 0.2,
  levelDb: -0.4,
  calm: _calm,
);

/// Triplet 2: the same with 1340 and 800 Hz; a little of the low stays under
/// it. Its clip gives way: the low has a round top with the metal riding on it,
/// where triplet 1 is cut off flat.
const krachTriplet2 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(
          1340,
          db: 5.1,
          bend: -56,
          bendAt: 0.76,
          gate: 0.79,
          gateAt: 0.15,
        ),
        KrachTone(800, db: -2.1, bend: -6, bendAt: 0.59, gate: 1, gateAt: 0.56),
      ],
      grit: -19.1,
      gritFrom: 1030,
      gritFall: 3.4,
      burst: 0.48,
      seed: 1,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 1.2,
    swing: 0.186,
    rate: 1,
    sides: 0.186,
    start: 0.44,
  ),
  hit: [
    KrachAt(0, 1.45, 3.5),
    KrachAt(96, 0.65, 1.45),
    KrachAt(120, 1.75, 2.17),
    KrachAt(196, 2.5, 1.94),
    KrachAt(226, 4.4, 1.6),
    KrachAt(322, 3.5, 2.1),
  ],
  roll: [
    KrachAt(0, 3.2, 2.6),
    KrachAt(113, 3.3, 1.1),
    KrachAt(270, 4.6, 2.4),
    KrachAt(326, 3.4, 2.6),
  ],
  rise: 0.5,
  riseAt: 2.15,
  wide: 0.7,
  monoHz: 500,
  quick: 0.85,
  dips: 0.1,
  levelDb: 1,
  calm: _calm,
);

/// Triplet 3: as triplet 1, both tones a third higher. A long one has a short
/// deep hole in every beat, and comes back in two steps, a triplet each.
const krachTriplet3 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(
          1190,
          db: 8.5,
          bend: 6,
          bendAt: 0.9,
          gate: 0.87,
          gateAt: 0.09,
        ),
        KrachTone(
          705,
          db: -0.5,
          bend: -52,
          bendAt: 0.92,
          gate: 0.46,
          gateAt: 0.42,
        ),
      ],
      grit: -20.5,
      gritFrom: 420,
      gritFall: 3.5,
      burst: 0.56,
      seed: 5,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.225,
    swing: 0.18,
    rate: 1,
    sides: 0.48,
    start: -0.04,
  ),
  hit: [
    KrachAt(0, 0.32, 2.4),
    KrachAt(86, 0.185, 3.3),
    KrachAt(119, 1.26, 3.4),
    KrachAt(140, 2.7, 2.8),
    KrachAt(189, 5.7, 2),
    KrachAt(372, 2.5, 0.9),
  ],
  roll: [
    KrachAt(0, 8, 2.8),
    KrachAt(27, 8.5, 3.4),
    KrachAt(50, 6.2, 2.4),
    KrachAt(84, 2.1, 0.38),
    KrachAt(116, 2.1, 0.35),
    KrachAt(135, 4, 1.2),
    KrachAt(232, 4, 1.15),
    KrachAt(255, 6, 2.2),
    KrachAt(375, 8, 2.8),
  ],
  wide: 1.6,
  monoHz: 500,
  quick: 0.85,
  dips: 0.15,
  levelDb: -0.6,
  calm: _calm,
);

// ---- Two tones: one on the way up of the low, one on its way down

/// Twin 1: 1680 Hz on the way up of the low, 1340 Hz on its way down. Held, it
/// gallops: both tones step back after the hit, neither goes away.
const krachTwin1 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(1650, db: 3.5),
        KrachTone(1250, db: -1.5, bend: -71, bendAt: 0.05),
        KrachTone(4930, db: -2),
      ],
      grit: -27.5,
      gritFrom: 1525,
      gritFall: 5.5,
      seed: 1,
    ),
    KrachMetal(
      tones: [
        KrachTone(
          1680,
          db: -1.5,
          bend: -27,
          bendAt: 0.89,
          gate: 1,
          gateAt: 0.1,
        ),
        KrachTone(
          1360,
          db: 0.5,
          bend: -23,
          bendAt: 0.06,
          gate: 1,
          gateAt: 0.43,
        ),
        KrachTone(5135, db: -13),
      ],
      grit: -28,
      gritFrom: 980,
      gritFall: 1,
      seed: 2,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.32,
    swing: 0.15,
    rate: 1,
    sides: 0.25,
    start: -0.03,
  ),
  hit: [
    KrachAt(0, 2.1, 2.8, 0.33),
    KrachAt(61, 2.5, 2.1, 0.58),
    KrachAt(79, 3.6, 1.96, 0.73),
    KrachAt(175, 3.3, 1.52, 1),
    KrachAt(202, 3.4, 1.42, 1),
    KrachAt(433, 2.4, 1.46, 0.83),
  ],
  roll: [
    KrachAt(0, 2.4, 2.8, 0.8),
    KrachAt(24, 2.4, 3.4, 0.8),
    KrachAt(62, 3, 2.5, 0.9),
    KrachAt(88, 3, 0.85, 1),
    KrachAt(112, 2.6, 0.44, 1),
    KrachAt(158, 2.6, 0.46, 1),
    KrachAt(215, 2.8, 1.1, 0.95),
    KrachAt(326, 2.5, 2, 0.79),
    KrachAt(375, 2.4, 2.8, 0.8),
  ],
  wide: 0.72,
  opensMs: 58,
  monoHz: 500,
  dips: 0.5,
  calm: _calmLast,
  crisp: true,
);

/// Twin 2: as twin 1 with darker tones. Held, its light gallop comes later in
/// the beat.
const krachTwin2 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(1190, db: 3.5),
        KrachTone(900, db: -1.5, bend: -71, bendAt: 0.05),
        KrachTone(3550, db: -2),
      ],
      grit: -27.5,
      gritFrom: 1525,
      gritFall: 5.5,
      seed: 7,
    ),
    KrachMetal(
      tones: [
        KrachTone(
          1210,
          db: -1.5,
          bend: -27,
          bendAt: 0.89,
          gate: 1,
          gateAt: 0.1,
        ),
        KrachTone(980, db: 0.5, bend: -23, bendAt: 0.06, gate: 1, gateAt: 0.43),
        KrachTone(3695, db: -13),
      ],
      grit: -28,
      gritFrom: 980,
      gritFall: 1,
      seed: 8,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.32,
    swing: 0.195,
    rate: 1,
    sides: 0.25,
    start: -0.03,
  ),
  hit: [
    KrachAt(0, 2.1, 2.8, 0.33),
    KrachAt(61, 2.5, 2.1, 0.58),
    KrachAt(79, 3.6, 1.96, 0.73),
    KrachAt(175, 3.3, 1.52, 1),
    KrachAt(202, 3.4, 1.42, 1),
    KrachAt(433, 2.4, 1.46, 0.83),
  ],
  roll: [
    KrachAt(0, 2.4, 2.8, 0.8),
    KrachAt(26, 2.4, 3.3, 0.8),
    KrachAt(90, 3, 2.6, 0.95),
    KrachAt(125, 3.4, 1.3, 1),
    KrachAt(160, 3.3, 0.8, 1),
    KrachAt(215, 3, 0.85, 1),
    KrachAt(270, 2.7, 1.3, 0.9),
    KrachAt(326, 2.5, 1.8, 0.79),
    KrachAt(375, 2.4, 2.8, 0.8),
  ],
  wide: 0.72,
  opensMs: 58,
  monoHz: 500,
  dips: 0.6,
  calm: _calm,
  crisp: true,
);

/// Twin 3, the one that stands: a clear metal tone in the lower half of every
/// wave of the low, up to where that is back on top, and a darker one, much
/// softer, on its way down. Held, its metal only gives way a little after each
/// beat, over a low with soft edges.
const krachTwin3 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(
          1554,
          db: 6.6,
          bend: -27,
          bendAt: 0.58,
          gate: 0.86,
          gateAt: 0.88,
        ),
        KrachTone(1351, db: -7.2, gate: 1, gateAt: 0.35),
        KrachTone(3230, db: -0.3, gate: 0.78, gateAt: 0.68),
        KrachTone(5243, db: 4.3, gate: 0.85, gateAt: 0.83),
      ],
      grit: -13.5,
      gritFrom: 300,
      gritFall: 1.23,
      burst: 0.51,
      burstDown: 1,
      burstAt: 0.26,
      edge: 0.27,
      seed: 46,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 1.5,
    swing: 0.06,
    sides: 0.22,
    start: -0.43,
    strays: 0.07,
  ),
  hit: [
    KrachAt(0, 2.54, 0.75),
    KrachAt(30, 2.81, 0.82),
    KrachAt(80, 2.39, 0.49),
    KrachAt(200, 2.39, 0.78),
    KrachAt(333, 2.39, 0.71),
  ],
  roll: [
    KrachAt(0, 2.39, 0.71),
    KrachAt(33, 1.94, 1.04),
    KrachAt(80, 1.94, 0.49),
    KrachAt(271, 2.39, 0.78),
    KrachAt(333, 2.39, 0.71),
  ],
  beatMs: 333.3,
  lowTop: 1.6,
  rise: 0.08,
  riseAt: 5.9,
  lowAt: 0.36,
  knock: 0.15,
  knockHz: 866,
  knockMs: 17,
  hiss: 0.82,
  hissMs: 10,
  hissHz: 3000,
  wide: 1.5,
  monoHz: 160,
  dips: 0.1,
  levelDb: 0.6,
  calm: _calmLast,
  crisp: true,
);

// ---- High metal

/// High 1, for the finale: a hard knock at 2100 Hz with noise; the low
/// dips, then comes back with metal on both its flanks. In every beat of a
/// long one the metal hits bright, is gone for a moment, and is back early.
const krachHigh1 = KrachKick(
  // (One clear tone: with its rough metal in step it would only be a screech.)
  hums: false,
  metals: [
    KrachMetal(
      tones: [KrachTone(2100, db: -2), KrachTone(4160, db: 7.5)],
      grit: -21.5,
      gritFrom: 80,
      gritFall: 2,
      seed: 1,
    ),
    KrachMetal(
      tones: [
        KrachTone(2095, db: 4, gate: 1, gateAt: 0.05),
        KrachTone(2145, db: -0.5, gate: 1, gateAt: 0.55),
        KrachTone(4175, db: 2.5),
        KrachTone(4105, db: 4.5, bend: 79, bendAt: 0.95, gate: 1, gateAt: 0.42),
      ],
      grit: -20.5,
      gritFrom: 1970,
      gritFall: 2,
      seed: 2,
    ),
  ],
  move: KrachMove(
    copies: 2,
    still: 0.6,
    swing: 0.12,
    rate: 1,
    sides: 0.24,
    start: -0.06,
  ),
  hit: [
    KrachAt(0, 2.6, 4.5, 0),
    KrachAt(18, 1.34, 4.7, 0),
    KrachAt(47, 1.28, 2.8, 0.38),
    KrachAt(83, 0.44, 1.3, 0.47),
    KrachAt(151, 0.4, 1.24, 0.58),
    KrachAt(175, 1.74, 1.3, 0.87),
    KrachAt(217, 2.1, 1.2, 0.92),
  ],
  roll: [
    KrachAt(0, 3.6, 1.4, 0.95),
    KrachAt(26, 3.6, 1.7, 0.85),
    KrachAt(62, 3.3, 1.4, 0.95),
    KrachAt(86, 2.4, 0.33, 1),
    KrachAt(126, 2.4, 0.3, 1),
    KrachAt(165, 3.4, 0.95, 1),
    KrachAt(260, 3.8, 1.2, 1),
    KrachAt(375, 3.6, 1.4, 0.95),
  ],
  hiss: 2.1,
  hissMs: 90,
  hissHz: 565,
  wide: 0.96,
  opensMs: 140,
  monoHz: 700,
  quick: 1,
  dips: 0.6,
  levelDb: -0.4,
  calm: KrachCalm(hit: -6, then: -13, sinks: 3, fall: 0, gallop: 0),
);

/// High 2: a falling low and metal around 1600 Hz, on the ninth, the fifth or the
/// note itself, that chews on the lower half of every wave. The low is rounded off
/// before the metal comes to it, and both of them again before the clip: its waves
/// are full, but not cut off flat. The two tones over the first bend and come with
/// it, so that all three are the spikes of one sound and no lines of their own.
/// A long one gallops: the metal stays for a third of a beat, falls away, and
/// takes the rest of the beat to grow back. Where it is gone another colour
/// answers: the note and its ninth sound around the beat, the fifth in the hole,
/// in one beat with one more high over the metal, in the next one with two under
/// it. It jumps in, dies away, and is still there when the first ones come back.
/// Under all of it the octave of the low and the one above lie still: its body,
/// which a low that is only rounded off does not have.
const krachHigh2 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(
          1571,
          db: 4.5,
          bend: 68,
          bendAt: 0.8,
          gate: 1,
          gateAt: 0.67,
          on: [1, 3, 9],
        ),
        KrachTone(
          3142,
          db: -1,
          bend: 68,
          bendAt: 0.8,
          gate: 1,
          gateAt: 0.67,
          on: [1, 3, 9],
        ),
        KrachTone(
          4713,
          db: -2.5,
          bend: 68,
          bendAt: 0.8,
          gate: 1,
          gateAt: 0.67,
          on: [3, 9, 27],
        ),
        KrachTone(2240, db: -17),
      ],
      grit: -19.5,
      gritFrom: 1280,
      gritFall: 2.2,
      peaks: [(4950, 5.5), (1050, 6)],
      width: 0.72,
      burst: 0.8,
      burstAt: 0.53,
      seed: 1,
    ),
  ],
  move: _highMove,
  // (Low ones are written where the same multiple is the next one on every note.)
  figure: KrachFigure(
    metals: [
      KrachMetal(
        tones: [
          KrachTone(87, db: 4.5, on: [1]),
          KrachTone(156, db: -5, on: [3]),
          KrachTone(200, db: -5, on: [1]),
          KrachTone(415, on: [1]),
          KrachTone(467, db: -1, on: [9]),
        ],
        grit: -60,
      ),
      KrachMetal(
        tones: [
          KrachTone(87, db: -5, on: [1]),
          KrachTone(200, db: -10.5, on: [1]),
          KrachTone(311, on: [3]),
          KrachTone(2095, db: -10, gate: 0.9, gateAt: 0.67, on: [3]),
        ],
        grit: -60,
      ),
      KrachMetal(
        tones: [
          KrachTone(87, db: -2.5, on: [1]),
          KrachTone(200, db: -8.5, on: [1]),
          KrachTone(311, on: [3]),
          KrachTone(623, db: -1.5, on: [3]),
          KrachTone(1047, db: -1.5, gate: 0.9, gateAt: 0.67, on: [3]),
        ],
        grit: -60,
      ),
      KrachMetal(
        tones: [
          KrachTone(87, db: 4.5, on: [1]),
          KrachTone(200, db: -4.5, on: [1]),
          KrachTone(311, on: [3]),
          KrachTone(415, db: 1, on: [1]),
          KrachTone(467, db: -1, on: [9]),
        ],
        grit: -60,
      ),
      KrachMetal(
        tones: [
          KrachTone(87, db: 6, on: [1]),
          KrachTone(200, db: -3, on: [1]),
          KrachTone(311, on: [3]),
          KrachTone(415, db: 2.5, on: [1]),
          KrachTone(467, db: 0.5, on: [9]),
          KrachTone(623, db: -3, on: [3]),
        ],
        grit: -60,
      ),
    ],
    beats: 2,
    steps: [
      KrachStep(0, 0, 0.23),
      KrachStep(0.24, 1, 0.23),
      KrachStep(0.34, 1, 0.19),
      KrachStep(0.44, 1, 0.145),
      KrachStep(0.54, 3, 0.205),
      KrachStep(0.74, 0, 0.23),
      KrachStep(1, 0, 0.23),
      KrachStep(1.24, 2, 0.25),
      KrachStep(1.34, 2, 0.21),
      KrachStep(1.44, 2, 0.16),
      KrachStep(1.54, 4, 0.205),
      KrachStep(1.74, 0, 0.23),
    ],
  ),
  hit: _highHit,
  roll: [
    KrachAt(0, 1.45, 0.54),
    KrachAt(24, 1.45, 0.61),
    KrachAt(70, 1.53, 0.475),
    KrachAt(104, 1.75, 0.18),
    KrachAt(160, 1.75, 0.18),
    KrachAt(215, 1.68, 0.32),
    KrachAt(290, 1.5, 0.455),
    KrachAt(333, 1.45, 0.54),
  ],
  fall: _highFall,
  beatMs: 333.33,
  lowTop: 0.87,
  top: 1.17,
  wide: 1.6,
  opensMs: 140,
  monoHz: 500,
  dips: 1.1,
  shapely: true,
  levelDb: 0.9,
  calm: _calmLast,
);

/// High 3: as high 2 with brighter metal. The hole in every beat of a long one is
/// deeper, but short: the metal jumps back, and the answer has two notes. The
/// fifth sounds around the beat; in the hole the ninth comes and falls to the
/// note, in the next beat it leaps to the one an octave up.
const krachHigh3 = KrachKick(
  metals: [
    KrachMetal(
      tones: [
        KrachTone(
          1955,
          db: 4.5,
          bend: 68,
          bendAt: 0.8,
          gate: 1,
          gateAt: 0.67,
          on: [1, 3, 9],
        ),
        KrachTone(
          3910,
          db: -1,
          bend: 68,
          bendAt: 0.8,
          gate: 1,
          gateAt: 0.67,
          on: [1, 3, 9],
        ),
        KrachTone(
          5865,
          db: -2.5,
          bend: 68,
          bendAt: 0.8,
          gate: 1,
          gateAt: 0.67,
          on: [3, 9, 27],
        ),
        KrachTone(2800, db: -17),
      ],
      grit: -19.5,
      gritFrom: 1280,
      gritFall: 2.2,
      peaks: [(6180, 5.5), (1300, 6)],
      width: 0.72,
      burst: 0.8,
      burstAt: 0.53,
      seed: 7,
    ),
  ],
  move: _highMove,
  figure: KrachFigure(
    metals: [
      KrachMetal(
        tones: [
          KrachTone(87, db: 4, on: [1]),
          KrachTone(156, db: -5, on: [3]),
          KrachTone(200, db: -6, on: [1]),
          KrachTone(311, on: [3]),
          KrachTone(623, db: -3, on: [3]),
        ],
        grit: -60,
      ),
      KrachMetal(
        tones: [
          KrachTone(87, db: -5.5, on: [1]),
          KrachTone(200, db: -11, on: [1]),
          KrachTone(467, on: [9]),
          KrachTone(1571, db: -6, gate: 0.9, gateAt: 0.67, on: [9]),
        ],
        grit: -60,
      ),
      KrachMetal(
        tones: [
          KrachTone(87, db: -5, on: [1]),
          KrachTone(200, db: -11, on: [1]),
          KrachTone(415, on: [1]),
          KrachTone(1397, db: -6, gate: 0.9, gateAt: 0.67, on: [1]),
        ],
        grit: -60,
      ),
      KrachMetal(
        tones: [
          KrachTone(87, db: -4.5, on: [1]),
          KrachTone(200, db: -10, on: [1]),
          KrachTone(415, db: -3, on: [1]),
          KrachTone(830, on: [1]),
          KrachTone(1397, db: -6, gate: 0.9, gateAt: 0.67, on: [1]),
        ],
        grit: -60,
      ),
      KrachMetal(
        tones: [
          KrachTone(87, db: 5, on: [1]),
          KrachTone(156, db: -5, on: [3]),
          KrachTone(200, db: -4, on: [1]),
          KrachTone(311, on: [3]),
          KrachTone(415, db: 0.5, on: [1]),
          KrachTone(623, db: -3, on: [3]),
        ],
        grit: -60,
      ),
    ],
    beats: 2,
    steps: [
      KrachStep(0, 0, 0.23),
      KrachStep(0.2, 1, 0.245),
      KrachStep(0.29, 1, 0.195),
      KrachStep(0.38, 2, 0.235),
      KrachStep(0.47, 2, 0.185),
      KrachStep(0.55, 2, 0.135),
      KrachStep(0.63, 4, 0.195),
      KrachStep(0.8, 0, 0.23),
      KrachStep(1, 0, 0.23),
      KrachStep(1.2, 1, 0.245),
      KrachStep(1.29, 1, 0.195),
      KrachStep(1.38, 3, 0.25),
      KrachStep(1.47, 3, 0.2),
      KrachStep(1.55, 3, 0.145),
      KrachStep(1.63, 4, 0.195),
      KrachStep(1.8, 0, 0.23),
    ],
  ),
  hit: _highHit,
  roll: [
    KrachAt(0, 1.45, 0.54),
    KrachAt(22, 1.45, 0.63),
    KrachAt(48, 1.5, 0.49),
    KrachAt(74, 1.75, 0.15),
    KrachAt(118, 1.75, 0.15),
    KrachAt(146, 1.7, 0.28),
    KrachAt(240, 1.55, 0.42),
    KrachAt(333, 1.45, 0.54),
  ],
  fall: _highFall,
  beatMs: 333.33,
  lowTop: 0.875,
  top: 1.17,
  wide: 1.6,
  opensMs: 140,
  monoHz: 500,
  dips: 1,
  shapely: true,
  levelDb: 0.9,
  calm: _calmLast,
);

/// What high 2 and high 3 have in common: how their metal moves, the hit, and how
/// the low falls in it. (Copies that swing far take the highs out of each other,
/// four times a beat: these hardly swing, they only stray.)
const _highMove = KrachMove(
  copies: 2,
  still: 0.8,
  swing: 0.01,
  rate: 0.5,
  sides: 0.095,
  start: 0.07,
  strays: 0.065,
);
const _highHit = [
  KrachAt(0, 0.08, 1.55),
  KrachAt(6, 0.21, 1.4),
  KrachAt(20.5, 0.7, 0.7),
  KrachAt(62, 1.8, 0.47),
  KrachAt(118, 1.9, 0.31),
  KrachAt(261, 1.7, 0.45),
  KrachAt(465, 1.6, 0.62),
];
const _highFall = [
  (0.0, 23.7),
  (10.4, 26.0),
  (27.3, 5.6),
  (36.0, 8.1),
  (60.6, -2.5),
];

// ---- Falling: a round kick for builds

// Nothing in the round kicks that lead into a drop slides but the low itself:
// it falls clean, far under the clip, so that it makes no overtones that would
// slide along. What is over it is noise, and metal that stands on the note and
// only comes when the fall is over.

/// Drop 1, far in front of a drop: a click, a bare low that falls, and a
/// little dark noise that rubs on it.
const krachDrop1 = KrachKick(
  metals: [KrachMetal(grit: 0, gritFrom: 160, gritFall: 9, seed: 1)],
  hit: [
    KrachAt(0, 0.12, 0),
    KrachAt(12, 0.55, 0),
    KrachAt(30, 0.88, 0),
    KrachAt(110, 0.92, 0),
    KrachAt(230, 0.8, 0),
    KrachAt(376, 0.5, 0),
  ],
  fall: [
    (0, 22),
    (23, 20.5),
    (42, 15.5),
    (60, 12),
    (99, 9),
    (147, 4.5),
    (178, 2),
    (280, 0),
  ],
  hiss: 3.6,
  hissMs: 6,
  hissHz: 350,
  hissTop: 2600,
  rub: 8,
  rubHz: 900,
  rubMs: 170,
  monoHz: 400,
  hums: false,
);

/// Drop 2, for builds: pushed into the clip once it has fallen, and dark metal
/// grows over it.
const krachDrop2 = KrachKick(
  metals: [KrachMetal(grit: 0, gritFrom: 220, gritFall: 7, apart: 1, seed: 1)],
  move: KrachMove(copies: 2, still: 0.3, swing: 0.2, sides: 0.3),
  hit: [
    KrachAt(0, 0.15, 0),
    KrachAt(10, 0.6, 0),
    KrachAt(24, 0.9, 0),
    KrachAt(70, 0.94, 0.02),
    KrachAt(100, 1.5, 0.2),
    KrachAt(190, 1.9, 0.55),
    KrachAt(290, 1.8, 0.85),
    KrachAt(370, 1.6, 1.05),
  ],
  roll: [
    KrachAt(0, 1.8, 0.6),
    KrachAt(130, 1.9, 0.22),
    KrachAt(240, 1.8, 0.45),
    KrachAt(370, 1.8, 0.6),
  ],
  fall: [(0, 21), (10, 16.5), (24, 10.5), (42, 5.5), (66, 1.8), (90, 0)],
  hiss: 4.5,
  hissMs: 6,
  hissHz: 450,
  hissTop: 3200,
  rub: 12,
  rubHz: 1100,
  rubMs: 170,
  monoHz: 400,
  dips: 0.3,
  hums: false,
);

/// Drop 3, for rolls: a quicker fall, and hardly any metal.
const krachDrop3 = KrachKick(
  metals: [KrachMetal(grit: 0, gritFrom: 220, gritFall: 7, apart: 1, seed: 5)],
  move: KrachMove(copies: 2, still: 0.3, swing: 0.2, sides: 0.3),
  hit: [
    KrachAt(0, 0.2, 0),
    KrachAt(7, 0.7, 0),
    KrachAt(18, 0.94, 0),
    KrachAt(48, 0.94, 0.02),
    KrachAt(70, 1.5, 0.15),
    KrachAt(200, 1.8, 0.6),
    KrachAt(370, 1.6, 0.85),
  ],
  roll: [
    KrachAt(0, 1.8, 0.42),
    KrachAt(130, 1.9, 0.18),
    KrachAt(240, 1.8, 0.32),
    KrachAt(370, 1.8, 0.42),
  ],
  fall: [(0, 19), (7, 15), (18, 8.5), (32, 4), (48, 1.2), (62, 0)],
  hiss: 4.5,
  hissMs: 5,
  hissHz: 500,
  hissTop: 3600,
  rub: 12,
  rubHz: 1200,
  rubMs: 150,
  monoHz: 400,
  dips: 0.3,
  hums: false,
);
