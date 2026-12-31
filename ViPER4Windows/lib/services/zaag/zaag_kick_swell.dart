// The swelling hardstyle kick: a knock, a moment of only its low note, and then
// a rough tail on that note that swells up to the half beat and stays. It is
// struck as the frenchcore ones are (see [strikeFrench]), at hardstyle's speed.

import 'dart:math' as math;

import 'zaag_beat_kick.dart';
import 'zaag_kick_french.dart';

const _swell = [
  (0.0, 0.0), (0.12, 0.0), (0.2, 0.3), (0.34, 0.75), (0.5, 1.0), (1.0, 1.0), //
];
const _knock = [
  (0.0, 48.0), (9.0, 34.0), (52.0, 29.0), (80.0, 7.0), (135.0, 0.0), //
];

/// Its three tones: the rough one, a hollow one and a round one.
const swellTones = [
  FrenchTone(
    fall: _knock,
    swell: _swell,
    tone: 0.7,
    fold: 0.55,
    crackle: 11,
    second: 0.5,
    under: 0.8,
    slope: -3.4,
    slopeHigh: -4.5,
    peaks: [(110, 3, 0.7), (240, -9, 0.7), (620, 5, 0.6), (2200, 3, 0.6)],
    drive: 28,
    highDb: -4,
    lowDb: 7.5,
    wide: 0.35,
  ),
  FrenchTone(
    fall: _knock,
    swell: _swell,
    tone: 0.7,
    fold: 0.65,
    crackle: 12,
    second: 0.6,
    under: 0.8,
    slope: -3,
    slopeHigh: -4,
    peaks: [(110, 3, 0.7), (260, -9, 0.7), (1050, 7, 0.5)],
    drive: 28,
    highDb: -4.5,
    lowDb: 7.5,
    wide: 0.4,
  ),
  FrenchTone(
    fall: _knock,
    swell: _swell,
    tone: 0.7,
    fold: 0.4,
    crackle: 13,
    second: 0.4,
    under: 0.85,
    slope: -3.2,
    slopeHigh: -7,
    peaks: [(115, 4, 0.8), (240, -9, 0.7), (420, 4, 0.7)],
    drive: 26,
    highDb: -4,
    topDb: -4,
    lowDb: 7.5,
    wide: 0.25,
  ),
];

final swellKick = KickFlavor(
  id: 'hardstyle_swell',
  label: 'Swell',
  help: 'A hard knock, then a rough tail that swells up behind it.',
  bpm: (130, 200),
  // For full songs at the style's own speed.
  fit: (f) {
    final d = math.log(f.kickBpm / 155) / math.ln2 / 0.35;
    return (0.35 + 0.3 * f.energy + 0.25 * math.exp(-d * d)).clamp(0.0, 1.0);
  },
  strike: (s) =>
      strikeFrench(s, swellTones[s.variation.clamp(0, 2)], lowest: 36.7),
  lowest: 36.7,
  variations: 3,
  mix: const KickMixRule(
    leadDb: 7.5,
    midDb: 12,
    corrMaxDb: 9,
    duckStay: 0.45,
    masterDb: 1.5,
    overDb: 2,
  ),
  hardness: 0.75,
  gainDb: -5.4,
  grooves: [
    KickGroove(
      'swell_walk',
      [
        bar16([0, 4, 8, 12]),
        bar16([0, 4, 8, 12, 14]),
        bar16([0, 4, 8, 12]),
        bar16([0, 4, 8, 10, 12, 14]),
      ],
      smallFills: [
        bar16([0, 4, 8, 12, 13, 14, 15]),
        bar16([0, 4, 8, 14]),
      ],
      bigFills: [
        bar16([0, 2, 4, 6, 8, 10, 12, 14]),
        bar16([0, 4, 8]),
      ],
    ),
    KickGroove(
      'swell_roll',
      [
        bar16([0, 4, 8, 12]),
        bar16([0, 4, 8, 10, 11, 12]),
        bar16([0, 4, 8, 12, 14]),
        bar16([0, 3, 6, 8, 12]),
      ],
      smallFills: [
        bar16([0, 4, 8, 14]),
        bar16([0, 4, 8, 12, 13, 14, 15]),
      ],
      bigFills: [
        bar16([0, 4, 8]),
        bar16([0, 2, 4, 6, 8, 10, 12, 14]),
      ],
    ),
  ],
);
