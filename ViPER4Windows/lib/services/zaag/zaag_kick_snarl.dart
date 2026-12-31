// The snarling kick of Mix up: a hard punch that falls fast, a short breath,
// then a nasal growl on the same low note that opens up to the half beat and
// is out of the way before the next hit. It is struck as the frenchcore ones
// are (see [strikeFrench]).

import 'dart:typed_data';

import 'zaag_beat_kick.dart';
import 'zaag_kick_french.dart';

const _snarl = [
  (0.0, 0.0), (0.16, 0.0), (0.3, 0.45), (0.48, 1.0), (0.74, 1.0), //
  (0.94, 0.25), (1.0, 0.15),
];
const _punch = [
  (0.0, 46.0),
  (7.0, 32.0),
  (30.0, 14.0),
  (90.0, 4.0),
  (170.0, 0.0),
];

/// Its two tones: the nasal one and a wider, rougher one.
const snarlTones = [
  FrenchTone(
    fall: _punch,
    swell: _snarl,
    fold: 0.7,
    hit: 0.7,
    crackle: 21,
    under: 0.95,
    tone: 1.1,
    uneven: 3,
    slope: -4.5,
    slopeHigh: -5,
    knee: 1100,
    peaks: [(110, 2, 0.7), (260, -9, 0.7), (1000, 15, 0.28), (2700, 8, 0.3)],
    drive: 28,
    lowDb: 8,
    highDb: -0.5,
    topDb: -3,
    wide: 0.15,
  ),
  FrenchTone(
    fall: _punch,
    swell: _snarl,
    fold: 0.85,
    hit: 0.7,
    crackle: 22,
    second: 0.5,
    under: 0.95,
    tone: 1.1,
    uneven: 4,
    slope: -4.5,
    slopeHigh: -4.5,
    knee: 1100,
    peaks: [(110, 2, 0.7), (240, -9, 0.7), (700, 13, 0.3), (1900, 11, 0.3)],
    drive: 29,
    lowDb: 8,
    highDb: -0.5,
    topDb: -2,
    wide: 0.3,
  ),
];

Float32List strikeSnarl(BeatStrike s) =>
    strikeFrench(s, snarlTones[s.variation.clamp(0, 1)], lowest: 34.65);
