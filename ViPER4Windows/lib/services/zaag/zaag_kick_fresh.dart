// Two more kicks for Latin zaag: Burst and Bark, two tones each. They take every
// other phrase of a drop (see [latinPhrasePlan]); the style's own kick still
// opens every one. Struck as the frenchcore ones are (see [strikeFrench]), on
// the same low note as the kick they stand in for.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';
import 'zaag_kick_french.dart';
import 'zaag_style_voice.dart' show kLongStyle;

/// The first bank of the pool that is one of them, and how many kicks and
/// tones there are.
const kFreshFrom = 3, kFreshKicks = 2, kFreshTones = 2;

/// Whether bank [bank] of the voice [style] is one of them. (Latin zaag plays
/// the voice of Long zaag.)
bool isFreshBank(String style, int bank) =>
    style == kLongStyle &&
    bank >= kFreshFrom &&
    bank < kFreshFrom + kFreshKicks * kFreshTones;

/// What each is turned by to be as loud as the style's own kick, dB...
const _db = [-1.9, -2.3, -1.1, -0.9];

/// ...and how much louder they play in its drops, where each rings for longer
/// (+2.3 dB).
const kFreshGain = 1.3;

Float32List strikeFresh(
  int bank, {
  required double hz,
  required double beat,
  required double sec,
  int sr = 44100,
  int take = 0,
  int stepUp = 0,
  bool held = false,
}) {
  final i = (bank - kFreshFrom) % _tones.length;
  final x = strikeFrench(
    BeatStrike(
      homeHz: hz,
      beat: beat,
      sec: sec,
      sr: sr,
      take: take,
      stepUp: stepUp.clamp(0, 2),
      held: held,
    ),
    _tones[i],
    lowest: hz * 0.999,
  );
  final g = math.pow(10, _db[i] / 20);
  for (var j = 0; j < x.length; j++) {
    x[j] *= g;
  }
  return x;
}

/// The bank bar [bar] of drop [drop] plays in an edit of [take], where it is
/// one of them: null for the style's own. Every phrase of four bars keeps to
/// one kick.
int? freshPhrase(int bar, int drop, int take) {
  final phrase = bar ~/ 4;
  if (phrase.isEven) return null;
  final n = take + drop + phrase ~/ 2;
  return kFreshFrom + (n.isEven ? 0 : 1) * kFreshTones + n ~/ 2 % kFreshTones;
}

const _tones = [
  // Burst: rough all the way, with a loud bark right after the hit.
  FrenchTone(
    fall: [(0, 42), (7, 27), (28, 11), (80, 3), (150, 0)],
    swell: [
      (0, 0.3),
      (0.1, 0.35),
      (0.19, 1),
      (0.31, 1),
      (0.42, 0.45),
      (0.62, 0.6),
      (1, 0.7),
    ],
    fold: 0.5,
    hit: 0.8,
    under: 0.85,
    tone: 1.2,
    slope: -3.5,
    slopeHigh: -4,
    knee: 1200,
    uneven: 4,
    peaks: [(240, -6, 0.7), (640, 15, 0.28), (2300, 9, 0.4)],
    crackle: 51,
    second: 0.3,
    drive: 28,
    lowDb: 6,
    highDb: 3.5,
    topDb: -1,
    click: 0.4,
    wide: 0.3,
  ),
  FrenchTone(
    fall: [(0, 42), (7, 27), (28, 11), (80, 3), (150, 0)],
    swell: [
      (0, 0.3),
      (0.06, 1),
      (0.16, 1),
      (0.25, 0.3),
      (0.36, 1),
      (0.48, 1),
      (0.6, 0.5),
      (1, 0.65),
    ],
    fold: 0.6,
    hit: 0.8,
    under: 0.85,
    tone: 1.2,
    slope: -3.5,
    slopeHigh: -4,
    knee: 1200,
    uneven: 4,
    peaks: [(240, -6, 0.7), (540, 12, 0.3), (1500, 11, 0.35)],
    crackle: 52,
    second: 0.4,
    drive: 28,
    lowDb: 6,
    highDb: 3.5,
    topDb: -1,
    click: 0.4,
    wide: 0.35,
  ),
  // Bark: short at first, then rough to the next one.
  FrenchTone(
    fall: [(0, 16.0), (7, 10.4), (28, 4.8), (80, 1.28), (150, 0)],
    swell: [
      (0, 0.37),
      (0.05, 0.74),
      (0.12, 0.37),
      (0.2, 0.11),
      (0.3, 0.28),
      (0.4, 0.19),
      (0.55, 0.74),
      (0.75, 0.79),
      (1, 0.82),
    ],
    fold: 0.12,
    hit: 1.13,
    under: 0.65,
    tone: 1.14,
    slope: -0.98,
    slopeHigh: -6.2,
    knee: 543.1,
    uneven: 3,
    peaks: [(309.2, -7.7, 0.54), (654.8, 9.7, 0.42), (4394.9, 15.7, 0.20)],
    crackle: 57,
    drive: 32.0,
    lowDb: 4.50,
    highDb: 4.5,
    topDb: -7.5,
    click: 0.3,
    wide: 0.25,
  ),
  FrenchTone(
    fall: [(0, 28.1), (7, 18.265), (28, 8.43), (80, 2.248), (150, 0)],
    swell: [
      (0, 0.75),
      (0.05, 0.79),
      (0.12, 0.26),
      (0.2, 0.37),
      (0.3, 0.56),
      (0.4, 0.15),
      (0.55, 0.80),
      (0.75, 0.99),
      (1, 1.00),
    ],
    fold: 0.00,
    hit: 0.50,
    under: 0.86,
    tone: 1.55,
    slope: -6.7,
    slopeHigh: -3.78,
    knee: 2242.1,
    uneven: 3,
    peaks: [(115.9, -8.5, 0.92), (650.3, 12.2, 0.63), (2816.9, 7.3, 0.54)],
    crackle: 58,
    drive: 27.2,
    lowDb: 8.1,
    highDb: 5.1,
    topDb: -3.28,
    click: 0.3,
    wide: 0.25,
  ),
];
