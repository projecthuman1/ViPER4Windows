// The krach kicks: one deep note and metal, pushed into a hard clip. They are
// struck rarely and held long, and the order of their sounds is a plan.
//
// Rules they keep: no finished wave is ever repeated; the metal stays on the
// multiples of the note and never slides, it only bends a little inside one
// wave of the low; only the low may fall, after a hit; the low of a long kick
// runs on without a break and stays as loud as it is; the low end is mono;
// nothing is read from a file, and the same strike gives the same samples.
// (How one is made: zaag_kick_krach_engine.dart. What each one is made of:
// zaag_kick_krach_kicks.dart.)

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_kick.dart';
import 'zaag_stretch.dart' show FastFft;

part 'zaag_kick_krach_chain.dart';
part 'zaag_kick_krach_chains.dart';
part 'zaag_kick_krach_engine.dart';
part 'zaag_kick_krach_kicks.dart';

/// The lowest note of all of them, Hz.
const _lowest = 36.7;

// ---- how each kick is struck

StrikeFn _of(
  List<KrachKick> kicks, {
  double follows = 1,
  List<KrachChain> driven = const [],
}) =>
    (s) => s.driven && s.calm && driven.isNotEmpty
    ? strikeChain(s, driven[s.variation % driven.length], follows: follows)
    : strikeKrach(s, kicks[s.variation % kicks.length], follows: follows);

/// The way of the break's low note: ms, and its pitch over the note. (It is on the
/// note at once: one that stands high for a while is no longer a deep one.)
const _subBy = [(0.0, 1.9), (14.0, 1.42), (34.0, 1.12), (70.0, 1.0)];
const _subLevel = [
  (0.0, 1.0),
  (120.0, 0.9),
  (500.0, 0.78),
  (1100.0, 0.58),
  (1800.0, 0.32),
  (2500.0, 0.09),
  (3000.0, 0.0),
];

/// The same as it was before: it sank from an octave over its note (see
/// [BeatStrike.calm]).
const _subWasBy = [
  (0.0, 2.12),
  (230.0, 1.73),
  (560.0, 1.3),
  (860.0, 1.08),
  (1150.0, 1.0),
];
const _subWasLevel = [
  (0.0, 1.0),
  (900.0, 1.0),
  (1500.0, 0.72),
  (2200.0, 0.36),
  (2700.0, 0.12),
  (3000.0, 0.0),
];

/// The low alone, without its squeal: a push onto its note, and it dies away.
Float32List _strikeSub(BeatStrike s) {
  s.check();
  final n = s.frames, sr = s.sr;
  final hz =
      foldHome(s.homeHz, lowest: _lowest) *
      math.exp(s.interval * math.ln2 / 12);
  final mid = Float64List(n), side = Float64List(n);
  // (It starts at the top of a wave: the push of the hit.)
  var turn = 0.25;
  for (var i = 0; i < n; i++) {
    final ms = i * 1000 / sr;
    final x = 1.5 * math.sin(2 * math.pi * turn);
    // A little rounder than a sine, so that small speakers have some of it.
    final wave = 1.2 * x / math.sqrt(1 + x * x);
    mid[i] =
        wave *
        _along(s.calm ? _subLevel : _subWasLevel, ms) *
        math.min(1, ms / 1.5);
    turn += hz * _along(s.calm ? _subBy : _subWasBy, ms) / sr;
    turn -= turn.floorToDouble();
  }
  return finishStrike(mid, side, sr, close: math.min(0.03, s.sec / 4));
}

// ---- the rhythms

/// How much of the way to the next kick one leaves free that is closer than a
/// beat: without a little air in between, a row of them is one long noise.
///
/// One with more room rings right up to the next kick, and so does a long one.
/// The hit of the next kick is all the air they need: its metal strikes, and
/// the low goes on under it or is back a moment later. A stop is written as
/// one ([_cut], or a [_long] that ends early), and there are few of them: the
/// song stands alone in each.
const _air = 0.14;

/// Struck on [at], sixteenths of a bar; each rings up to the next one, the last
/// one to the end of the bar or [to].
///
/// (Of one that is more than half a beat but less than a beat before the next
/// only the first half sounds: that is a stop too.)
List<KickStep> _on(
  List<num> at, {
  num to = 16,
  int rise = 0,
  double gain = 1,
}) => [
  for (final (i, s) in at.indexed)
    KickStep(
      (s * 6).round(),
      beats: _upTo((i + 1 < at.length ? at[i + 1] : to) - s),
      rise: rise,
      gain: gain,
    ),
];

/// How long one rings with [way] sixteenths up to the next, in beats.
double _upTo(num way) => way / 4 * (way < 4 ? 1 - _air : 1);

/// The same, each cut after [length] sixteenths.
List<KickStep> _cut(List<num> at, num length, {int rise = 0}) => [
  for (final s in at)
    KickStep((s * 6).round(), beats: length / 4 * (1 - _air), rise: rise),
];

/// Struck once and held for [beats] kick beats, over the end of its bar where
/// that is longer.
KickStep _long(num at, double beats, {int rise = 0}) =>
    KickStep((at * 6).round(), beats: beats, held: true, rise: rise);

/// The low runs on for the whole bar.
final _through = [_long(0, 4)];

/// A new kick on every other beat: the metal comes back on each of them, over a
/// low that runs on.
final _floor = [_long(0, 2), _long(8, 2)];

/// [beats] beats of it, and then what [at] says, sixteenths.
List<KickStep> _then(double beats, List<num> at) => [
  _long(0, beats),
  ..._on(at),
];

// ---- the first bar of a drop
//
// The low is there from the first hit on, and no drop starts as the one before
// it: the next one plays the next rhythm of its sound, and the first bars of
// the first, second and third rhythm are of another kind in every sound. (See
// the tests.)
//
// Where the low of a held kick comes only after its metal ([_wallGrooves],
// [_tripletGrooves]) a drop opens on close hits, which have theirs at once.

/// Two half beats into a held one.
List<KickStep> _halves(double beats) => [
  ..._on([0, 2], to: 4),
  _long(4, beats),
];

/// Two half beats and a whole one into a held one.
List<KickStep> _steps(double beats) => [
  ..._on([0, 2, 4], to: 8),
  _long(8, beats),
];

/// Two whole beats into a held one.
List<KickStep> _wholes(double beats) => [
  ..._on([0, 4], to: 8),
  _long(8, beats),
];

/// One whole beat into a held one.
List<KickStep> _one(double beats) => [
  ..._on([0], to: 4),
  _long(4, beats),
];

/// Two quick ones and a half beat, a roll, or three triplets, into a held one.
List<KickStep> _quick(double beats) => [
  ..._on([0, 1, 2], to: 4),
  _long(4, beats),
];
List<KickStep> _rolled(double beats) => [
  ..._on([0, 1, 2, 3], to: 4),
  _long(4, beats),
];
List<KickStep> _threes(double beats) => [
  ..._on([0, 1.33, 2.67], to: 4),
  _long(4, beats),
];

// ---- into the next sound

/// Three short ones, straight and in triplets.
const _call = [12, 14, 15];
const _callTriplet = [12, 13.33, 14.67];

// The last bar of a block that calls the next one: once a drop the song stands
// alone for a moment before it, and a held kick rings up to it after that.
final _breathers = [
  _then(1.5, _call),
  _then(2, _call),
  _then(1.5, _callTriplet),
];
final _calls = [
  _then(3, _call),
  _then(2, [8, ..._call]),
  _then(3, _callTriplet),
];

// ---- fills, one bar each

final _longCall = _then(3, _call);
final _longTriplets = _then(3, _callTriplet);
final _longRoll = [
  _long(0, 3),
  ..._on([12, 13, 14, 15], gain: 0.85),
];
final _longTwo = _then(2, [8, 12]);

/// The one that stops for half a beat before its last hits.
final _longStop = _then(2.5, _call);
final _pairsRoll = [
  _long(0, 2),
  ..._on([8, 10], to: 12),
  ..._on([12, 13, 14, 15], gain: 0.85),
];
final _roll = [
  _long(0, 2),
  ..._on([8, 9, 10, 11], to: 12, gain: 0.85),
  ..._on([12, 13, 14, 15], gain: 0.9),
];
final _tripletRoll = [
  ..._on([0, 1.33, 2.67, 4, 5.33, 6.67], to: 8, gain: 0.9),
  ..._on([for (var i = 0; i < 12; i++) 8 + i * 2 / 3], gain: 0.8),
];

/// Down the chord onto the note, which stays. (A drop has one such run at
/// the most.)
final _runDown = [
  ..._cut([0], 2, rise: 12),
  ..._cut([2], 2, rise: 7),
  ..._cut([4], 2, rise: 3),
  ..._cut([6], 2),
  _long(8, 2),
];

/// Up the chord in steps, one whole kick each.
final _runUp = [
  _long(0, 2),
  ..._cut([8], 2),
  ..._cut([10], 2, rise: 3),
  ..._cut([12], 2, rise: 7),
  ..._cut([14], 2, rise: 12),
];

// ---- the grooves
//
// Two bars that come round, a call and its answer, or there is nothing to
// hold on to. The fourth bar is the second with a small change, and only the
// eighth is another one: a fill, or the call into the next sound.
//
// Most of the time one low runs on and the metal has the beat: every long kick
// gallops by itself. The short ones are the answers.

/// [one] and [two], and [again] in place of every second [two]. [opens]: the
/// bar a drop starts with, where that is not [one].
KickGroove _cell(
  String id,
  List<KickStep> one,
  List<KickStep> two,
  List<KickStep> again, {
  List<KickStep>? opens,
  required List<List<KickStep>> small,
  required List<List<KickStep>> big,
}) => KickGroove(
  id,
  [one, two, one, again],
  opens: opens,
  smallFills: small,
  bigFills: big,
);

final _wallGrooves = [
  _cell(
    'wall_long',
    [_long(0, 7)],
    _on(_call),
    _on([12]),
    opens: _halves(6),
    small: [_longStop, _longTwo, _longRoll],
    big: [_longTwo, _runDown, _longCall],
  ),
  _cell(
    'wall_answer',
    [_long(0, 6)],
    _on([8, 12]),
    _on([8, ..._call]),
    opens: _quick(5),
    small: [_longTwo, _longStop, _longRoll],
    big: [_longCall, _longRoll, _runDown],
  ),
  _cell(
    'wall_bars',
    _through,
    _then(3, [12, 14]),
    _then(2, [8, 12]),
    opens: _threes(3),
    small: [_longCall, _longTwo, _longRoll],
    big: [_longCall, _longTwo, _runUp],
  ),
];

final _darkGrooves = [
  _cell(
    'dark_pairs',
    [_long(0, 7)],
    _on([12]),
    _on(_call),
    opens: _steps(5),
    small: [_longStop, _longTwo],
    big: [_longCall, _longTwo, _runDown],
  ),
  _cell(
    'dark_stops',
    _through,
    _floor,
    [
      _long(0, 2),
      ..._cut([8], 2.67),
      ..._on(_call),
    ],
    small: [_longCall, _longTwo],
    big: [_longRoll, _longCall, _runDown],
  ),
  _cell(
    'dark_pieces',
    [_long(0, 2), _long(8, 5)],
    _on([12]),
    _on([12, 14]),
    opens: _wholes(5),
    small: [_longTwo, _longStop],
    big: [_longCall, _longRoll, _runUp],
  ),
];

final _toneGrooves = [
  _cell(
    'tone_beat',
    _through,
    _then(2, [8, 12, 14]),
    _floor,
    opens: _halves(3),
    small: [_longStop, _pairsRoll],
    big: [_pairsRoll, _longCall, _runUp],
  ),
  _cell(
    'tone_held',
    [_long(0, 7)],
    _on([12]),
    _on([12, 14]),
    small: [_longCall, _longRoll],
    big: [_longCall, _pairsRoll, _runDown],
  ),
  _cell(
    'tone_two',
    [
      ..._on([0, 4, 6], to: 8),
      _long(8, 4),
    ],
    _on([8]),
    _on([8, 12]),
    small: [_longCall, _longTwo],
    big: [_longCall, _longRoll, _runUp],
  ),
];

final _twinGrooves = [
  _cell(
    'twin_rolls',
    _floor,
    _then(3, [12, 13, 14, 15]),
    _then(2, [8, 12, 14]),
    opens: _halves(3),
    small: [_pairsRoll, _longCall],
    big: [_roll, _pairsRoll, _longCall],
  ),
  _cell(
    'twin_hold',
    _through,
    _floor,
    _then(2, [8, 12, 14]),
    small: [_longCall, _pairsRoll],
    big: [_roll, _longRoll, _runDown],
  ),
  _cell(
    'twin_air',
    _floor,
    [
      _long(0, 2),
      ..._on([8], to: 12),
      ..._cut([12, 14], 1.33),
    ],
    _then(2, [8, ..._call]),
    opens: _wholes(2),
    small: [_pairsRoll, _longStop],
    big: [_longCall, _roll, _runDown],
  ),
];

final _rollGrooves = [
  _cell(
    'roll_beat',
    _through,
    _then(2, [8, 9, 10, 12]),
    _then(3, [12, 14]),
    opens: _rolled(3),
    small: [_longCall, _pairsRoll],
    big: [_pairsRoll, _longCall, _runDown],
  ),
  _cell(
    'roll_call',
    _through,
    _then(3, _call),
    _floor,
    small: [_longStop, _pairsRoll],
    big: [_roll, _longCall, _runDown],
  ),
  _cell(
    'roll_sixteen',
    _through,
    _then(3, [12, 13, 14, 15]),
    _then(2, [8, 10, 12]),
    opens: _wholes(2),
    small: [_longCall, _pairsRoll],
    big: [_longCall, _roll, _runUp],
  ),
];

final _barkGrooves = [
  _cell(
    'bark_swing',
    _through,
    _then(2, [8, 10.67, 12, 14.67]),
    _then(3, _callTriplet),
    opens: _threes(3),
    small: [_longTriplets, _longCall],
    big: [_tripletRoll, _longTriplets, _runDown],
  ),
  _cell(
    'bark_triplets',
    _floor,
    _then(3, _callTriplet),
    _then(2, [8, 12, 14.67]),
    small: [_longTriplets, _longStop],
    big: [_longTriplets, _tripletRoll, _longCall],
  ),
  _cell(
    'bark_hold',
    _through,
    _floor,
    _then(3, [12, 14.67]),
    opens: _wholes(2),
    small: [_longTriplets, _longCall],
    big: [_tripletRoll, _longCall, _runDown],
  ),
];

final _tripletGrooves = [
  _cell(
    'triplet_answer',
    _through,
    [
      _long(0, 2),
      ..._on([8, 9.33, 10.67, 12], to: 14.67),
      ..._on([14.67], rise: 7),
    ],
    _then(3, _callTriplet),
    opens: [
      ..._on([0, 1.33, 2.67, 4, 5.33, 6.67], to: 8),
      _long(8, 2),
    ],
    small: [_longTriplets, _longCall],
    big: [_tripletRoll, _longTriplets, _longCall],
  ),
  _cell(
    'triplet_walk',
    _through,
    _then(3, _callTriplet),
    _then(2, [8, 10.67, 12, 13.33, 14.67]),
    opens: _threes(3),
    small: [_longTriplets, _tripletRoll],
    big: [_tripletRoll, _longTriplets, _runDown],
  ),
  _cell(
    'triplet_hold',
    [_long(0, 6)],
    _on([8, 9.33, 10.67, 12, 13.33, 14.67]),
    _on([8, 12, 14.67]),
    opens: _halves(5),
    small: [_longTriplets, _longCall],
    big: [_tripletRoll, _longTriplets, _longCall],
  ),
];

final _highGrooves = [
  _cell(
    'high_bars',
    _through,
    _then(3, _call),
    _then(2, [8, 12, 14]),
    opens: _quick(3),
    small: [_longStop, _longTwo],
    big: [_longCall, _longRoll, _runDown],
  ),
  _cell(
    'high_two',
    [_long(0, 2), _long(8, 5)],
    _on([12]),
    _on(_call),
    small: [_longCall, _longTwo],
    big: [_longCall, _longRoll, _runDown],
  ),
  _cell(
    'high_wall',
    [_long(0, 6)],
    _on([8, 12]),
    _on([8, 12, 14]),
    opens: _one(5),
    small: [_longCall, _longTwo],
    big: [_longRoll, _roll, _longCall],
  ),
];

// ---- which song it suits

const _bpm = (145.0, 190.0);

/// 1 at the tempos the style plays, less far away from them.
double _tempo(SongFacts f) {
  final off = f.kickBpm < 150
      ? 150 - f.kickBpm
      : f.kickBpm > 185
      ? f.kickBpm - 185
      : 0.0;
  return (1 - off / 45).clamp(0.0, 1.0);
}

double _fit(SongFacts f, double v) => (v * _tempo(f)).clamp(0.0, 1.0);

const _len = KickLen(most: 2, rest: 1, tap: 1, fill: 0.7, longHolds: true);

/// They stand far over the song, and [stay] is how much of its duck it keeps
/// from the first hit of a drop to its end.
KickMixRule _mix(double stay) => KickMixRule(
  leadDb: 11,
  midDb: 17,
  corrMaxDb: 12,
  duckStay: stay,
  masterDb: -2.2,
  roomDb: 2.5,
  overDb: 1,
  offDuck: 0.6,
  // The squeal stands where the singing is.
  sungDb: 3,
  // The song under them: back, thin and wide, and at that one level through the
  // whole drop: it does not come up where a kick stops. The singing stays where
  // it was.
  songDownDb: 2,
  songHpHz: 250,
  sideDb: 4,
  // Kick and song are one wall. (What is around a drop stays as it was.)
  pressK: -3.6,
);

/// The krach kicks, the most typical first.
final List<KickFlavor> krachFlavors = [
  KickFlavor(
    id: 'krach_wall',
    label: 'Wall',
    help: 'A roar of metal over a deep note, both for as long as it is held.',
    bpm: _bpm,
    // The sound of the style.
    fit: (f) => _fit(f, 0.64 + 0.2 * f.energy + (f.minor ? 0.05 : 0)),
    strike: _of(const [krachWall1, krachWall2, krachWall3], driven: chainWalls),
    lowest: _lowest,
    variations: 3,
    singsItself: true,
    slow: true,
    len: _len,
    mix: _mix(0.7),
    grooves: _wallGrooves,
    // (Its roar never stops: at one level it is louder than the others.)
    gainDb: -0.8,
    hardness: 0.8,
  ),
  KickFlavor(
    id: 'krach_dark',
    label: 'Dark wall',
    help: 'A deep note that breathes: a dark growl that comes and goes.',
    bpm: _bpm,
    // It leaves the most room for a voice, and for a bright song.
    fit: (f) => _fit(f, 0.52 + 0.32 * f.vocals + 0.1 * f.brightness),
    strike: _of(const [krachDark1, krachDark2, krachDark3], driven: chainDarks),
    lowest: _lowest,
    variations: 3,
    singsItself: true,
    slow: true,
    len: _len,
    mix: _mix(0.7),
    grooves: _darkGrooves,
    hardness: 0.5,
  ),
  KickFlavor(
    id: 'krach_tone',
    label: 'One tone',
    help: 'One metal squeal that bends and wobbles over the deep note.',
    bpm: _bpm,
    // A clear tone over a clear bass line.
    fit: (f) =>
        _fit(f, 0.52 + 0.28 * f.bassClarity + 0.08 * (1 - f.brightness)),
    strike: _of(const [krachTone1, krachTone2, krachTone3], driven: chainTones),
    lowest: _lowest,
    variations: 3,
    later: 1,
    singsItself: true,
    slow: true,
    len: _len,
    mix: _mix(0.7),
    grooves: _toneGrooves,
    hardness: 0.65,
  ),
  KickFlavor(
    id: 'krach_twin',
    label: 'Two tones',
    help: 'Two metal tones that take turns, on every beat and in fast rolls.',
    bpm: _bpm,
    fit: (f) => _fit(f, 0.55 + 0.3 * f.energy + 0.05 * f.brightness),
    strike: _of(const [krachTwin1, krachTwin2, krachTwin3], driven: chainTwins),
    lowest: _lowest,
    variations: 3,
    later: 1,
    singsItself: true,
    slow: true,
    len: _len,
    mix: _mix(0.8),
    grooves: _twinGrooves,
    gainDb: -1.1,
    hardness: 0.75,
  ),
  KickFlavor(
    id: 'krach_bark',
    label: 'Bark',
    help: 'A hoarse shout over a deep, rough note. Held, it gallops.',
    bpm: _bpm,
    // It is where a voice would be.
    fit: (f) => _fit(f, 0.52 + 0.28 * (1 - f.vocals) + (f.minor ? 0.05 : 0)),
    strike: _of(const [krachBark1, krachBark2, krachBark3], driven: chainBarks),
    lowest: _lowest,
    variations: 3,
    later: 1,
    singsItself: true,
    slow: true,
    len: _len,
    mix: _mix(0.8),
    grooves: _barkGrooves,
    gainDb: -0.8,
    hardness: 0.85,
  ),
  KickFlavor(
    id: 'krach_triplet',
    label: 'Triplets',
    help: 'A broad growl that swings, three kicks where others have two.',
    bpm: _bpm,
    // Best where no bass line of the song argues with its swing.
    fit: (f) => _fit(f, 0.58 + 0.2 * (1 - f.bassClarity) + 0.12 * f.energy),
    strike: _of(const [
      krachTriplet1,
      krachTriplet2,
      krachTriplet3,
    ], driven: chainTriplets),
    lowest: _lowest,
    variations: 3,
    later: 1,
    singsItself: true,
    slow: true,
    len: _len,
    mix: _mix(0.8),
    grooves: _tripletGrooves,
    gainDb: -1.1,
    hardness: 0.9,
  ),
  KickFlavor(
    id: 'krach_high',
    label: 'High metal',
    help: 'The deep note with bright, hard metal high over it.',
    bpm: _bpm,
    // Over the singing and not in it; a dark song has room for it.
    fit: (f) => _fit(f, 0.52 + 0.24 * (1 - f.brightness) + 0.1 * f.vocals),
    // (An octave up it would only be sharp.)
    strike: _of(
      const [krachHigh1, krachHigh2, krachHigh3],
      follows: 0.5,
      driven: chainHighs,
    ),
    lowest: _lowest,
    variations: 3,
    later: 1,
    singsItself: true,
    slow: true,
    len: _len,
    mix: _mix(0.75),
    grooves: _highGrooves,
    gainDb: -0.9,
    hardness: 1,
  ),
  KickFlavor(
    id: 'krach_roll',
    label: 'Rolling metal',
    help:
        'The metal rolls away and back on every beat, over a steady deep '
        'note.',
    bpm: _bpm,
    // For full, fast songs; its holes leave a voice some room.
    fit: (f) => _fit(f, 0.54 + 0.3 * f.energy + 0.08 * (1 - f.vocals)),
    strike: _of(const [krachRoll1, krachRoll2, krachRoll3], driven: chainRolls),
    lowest: _lowest,
    variations: 3,
    later: 3,
    gainDb: 0.5,
    singsItself: true,
    slow: true,
    len: _len,
    mix: _mix(0.8),
    grooves: _rollGrooves,
    hardness: 0.7,
  ),
];

/// The round kicks that lead into a drop: quiet far in front of it, harder in
/// a build, short in its fast end.
final KickFlavor krachFalls = KickFlavor(
  id: 'krach_drop',
  label: 'Falling',
  help: 'A round kick whose low falls from high up, on the way into a drop.',
  bpm: (0, 1000),
  fit: (_) => 0,
  strike: _of(const [krachDrop1, krachDrop2, krachDrop3]),
  lowest: _lowest,
  variations: 3,
  slow: true,
  len: const KickLen(most: 2, rest: 1, tap: 1),
  mix: _mix(0.7),
  grooves: const [],
  // (What is around a drop is not pressed as the drop is.)
  gainDb: 2.5,
);

/// The long low note that opens a break.
final KickFlavor krachSub = KickFlavor(
  id: 'krach_sub',
  label: 'Long sub',
  help: 'The long low note that opens a break.',
  bpm: (0, 1000),
  fit: (_) => 0,
  strike: _strikeSub,
  lowest: _lowest,
  grooves: const [],
  len: const KickLen(most: 16, rest: 16, stopFade: 0.05, fade: 0.02),
);

// ---- the order of the sounds

const _w = 'krach_wall', _d = 'krach_dark', _o = 'krach_tone';
const _t = 'krach_twin', _b = 'krach_bark', _s = 'krach_triplet';
const _h = 'krach_high', _r = 'krach_roll';

/// 8 bars on [flavor] with a fill at their end, and 8 that end with a call
/// into the next sound.
KickBlock _block(String flavor) => KickBlock(flavor, end: BlockEnd.none);
KickBlock _calling(String flavor) => KickBlock(flavor, end: BlockEnd.stabs);

KickPlan _plan(
  String id,
  String label,
  String help,
  List<List<KickBlock>> drops,
) => KickPlan(id, label, help, drops, stabs: _calls, breathers: _breathers);

/// Never the same sound twice in a row, not where a drop goes round again
/// either. One of the first two sounds of a drop always has a metal that
/// comes back on every beat ([_r], [_t] or [_b]): a wall alone is no rhythm to
/// dance to.
final List<KickPlan> krachPlans = [
  _plan(
    'krach_wall_first',
    'Wall first',
    'Opens with the long kick, then a rolling one on every beat.',
    [
      [_calling(_w), _block(_r)],
      [_calling(_w), _block(_t), _block(_h)],
      [_calling(_d), _block(_r), _calling(_w), _block(_t)],
    ],
  ),
  _plan(
    'krach_dark_up',
    'Dark to bright',
    'Starts dark and gets brighter with every sound.',
    [
      [_calling(_d), _block(_t)],
      [_calling(_d), _block(_r), _block(_o)],
      [_calling(_w), _block(_t), _block(_h)],
    ],
  ),
  _plan(
    'krach_rolling',
    'Rolling',
    'Kicks on every beat with rolls, and long ones between them.',
    [
      [_calling(_r), _block(_w)],
      [_calling(_t), _block(_o)],
      [_calling(_r), _block(_w), _block(_b)],
    ],
  ),
  _plan(
    'krach_shuffle',
    'Into triplets',
    'Straight at first, then the kicks swing in triplets.',
    [
      [_calling(_w), _block(_b)],
      [_calling(_t), _block(_s), _block(_b)],
      [_calling(_r), _block(_s), _block(_h)],
    ],
  ),
  _plan('krach_long', 'Mostly long ones', 'Long kicks most of the time.', [
    [_calling(_h), _block(_r)],
    [_calling(_d), _block(_t), _block(_w)],
    [_calling(_w), _block(_r), _block(_h)],
  ]),
  _plan(
    'krach_all',
    'All of them',
    'Every sound is in it. A short song only gets to the first ones.',
    [
      [_calling(_b), _block(_w), _block(_s)],
      [_calling(_d), _block(_t), _block(_h)],
      [_calling(_o), _block(_r), _block(_w)],
    ],
  ),
];
