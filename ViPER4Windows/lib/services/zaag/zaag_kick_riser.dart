// The two kicks Uptempo got after its first six: one that beeps and then growls
// its way up to the next hit, and one whose crunch opens in quick bites. Both
// are struck as the frenchcore ones are (see [strikeFrench]) and play the
// patterns of the Beep kick.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';
import 'zaag_kick_french.dart';
import 'zaag_kick_uptempo.dart';

const _knock = [(0.0, 44.0), (6.0, 26.0), (28.0, 8.0), (70.0, 0.0)];

/// The growl comes as the beep goes, and is at its fullest before the next hit.
const _rise = [(0.0, 0.0), (0.36, 0.0), (0.5, 0.35), (0.92, 1.0), (1.0, 0.9)];

/// The crunch is there from the hit on.
const _on = [(0.0, 0.0), (0.02, 0.3), (0.08, 1.0), (1.0, 1.0)];

/// The riser's two tones: a high beep, and a lower one with a wider growl.
const riserTones = [
  FrenchTone(
    beep: FrenchBeep(),
    fall: _knock,
    swell: _rise,
    fold: 0.6,
    hit: 0.7,
    crackle: 31,
    under: 0.9,
    tone: 1.1,
    uneven: 4,
    slope: -4,
    slopeHigh: -5,
    knee: 1000,
    peaks: [(110, 2, 0.7), (260, -8, 0.7), (820, 12, 0.35), (2300, 9, 0.35)],
    drive: 28,
    lowDb: 7,
    highDb: -1.5,
    topDb: -2,
    click: 0.5,
    wide: 0.2,
  ),
  FrenchTone(
    beep: FrenchBeep(hz: 520, tones: [0, -5, -10, -9, -16, -15]),
    fall: _knock,
    swell: _rise,
    fold: 0.8,
    hit: 0.7,
    crackle: 32,
    second: 0.5,
    under: 0.9,
    tone: 1.1,
    uneven: 4,
    slope: -4,
    slopeHigh: -4.5,
    knee: 1000,
    peaks: [(110, 2, 0.7), (240, -8, 0.7), (560, 10, 0.4), (1500, 11, 0.35)],
    drive: 28,
    lowDb: 7,
    highDb: -1.5,
    topDb: -2,
    click: 0.5,
    wide: 0.3,
  ),
];

/// The two tones of the bites: four in a beat, and three wider ones.
const biterTones = [
  FrenchTone(
    bites: FrenchBites(),
    fall: _knock,
    swell: _on,
    fold: 0.75,
    hit: 0.75,
    crackle: 35,
    under: 0.9,
    tone: 1.0,
    uneven: 4,
    slope: -3.5,
    slopeHigh: -4.5,
    knee: 1200,
    peaks: [(110, 2, 0.7), (260, -8, 0.7), (950, 10, 0.4), (3000, 8, 0.4)],
    drive: 28,
    lowDb: 7,
    highDb: -1.5,
    topDb: -2,
    click: 0.4,
    wide: 0.25,
  ),
  FrenchTone(
    bites: FrenchBites(count: 3, bow: 1.2),
    fall: _knock,
    swell: _on,
    fold: 0.85,
    hit: 0.75,
    crackle: 36,
    second: 0.5,
    under: 0.9,
    tone: 1.0,
    uneven: 5,
    slope: -3.5,
    slopeHigh: -4,
    knee: 1200,
    peaks: [(110, 2, 0.7), (240, -8, 0.7), (640, 9, 0.4), (2000, 10, 0.4)],
    drive: 28,
    lowDb: 7,
    highDb: -1.5,
    topDb: -1,
    click: 0.4,
    wide: 0.35,
  ),
];

/// Their home octave, as of the other Uptempo kicks: D1 up to C#2.
const _lowest = 36.7;

StrikeFn _strikes(List<FrenchTone> tones) =>
    (BeatStrike s) => strikeFrench(
      s,
      tones[s.variation.clamp(0, tones.length - 1)],
      lowest: _lowest,
    );

final Float32List Function(BeatStrike) strikeRiser = _strikes(riserTones);
final Float32List Function(BeatStrike) strikeBiter = _strikes(biterTones);

/// 0 to 1: how close [bpm] is to [best]; 0.37 is left [wide] octaves away.
double _near(double bpm, double best, double wide) {
  final d = math.log(bpm / best) / math.ln2 / wide;
  return math.exp(-d * d);
}

final riserKick = KickFlavor(
  id: 'uptempo_riser',
  label: 'Riser',
  help: 'A hard beep, then a low growl that rises up to the next kick.',
  bpm: (140, 280),
  fit: (f) =>
      (0.49 +
              0.14 * _near(f.kickBpm, 225, 0.3) +
              0.2 * (f.energy - 0.5) +
              0.12 * (0.5 - f.brightness) +
              (f.minor ? 0.04 : 0))
          .clamp(0.0, 1.0),
  strike: strikeRiser,
  lowest: _lowest,
  variations: riserTones.length,
  len: uptempoFlavors.first.len,
  mix: uptempoFlavors.first.mix,
  grooves: uptempoFlavors.first.grooves,
  gainDb: -4.7,
  hardness: 0.8,
);

final biterKick = KickFlavor(
  id: 'uptempo_biter',
  label: 'Bites',
  help: 'A rough low kick whose crunch opens in quick bites on every beat.',
  bpm: (140, 280),
  fit: (f) =>
      (0.49 +
              0.14 * _near(f.kickBpm, 195, 0.3) +
              0.16 * (f.energy - 0.5) +
              0.14 * (0.5 - f.bassClarity) +
              (f.minor ? 0.06 : 0))
          .clamp(0.0, 1.0),
  strike: strikeBiter,
  lowest: _lowest,
  variations: biterTones.length,
  len: uptempoFlavors.first.len,
  mix: uptempoFlavors.first.mix,
  grooves: uptempoFlavors.first.grooves,
  gainDb: -5.2,
  hardness: 0.8,
);

/// Both of them.
final newUptempoKicks = [riserKick, biterKick];
