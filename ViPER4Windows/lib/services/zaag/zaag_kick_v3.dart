// The third kick engine: a struck kick built from layers (a noise click,
// a punch that drops onto the note, a clean sub, a tail source) with the
// punch and the tail sent through an EQ > distortion > EQ > distortion
// chain at four times the rate. Each style is a set of values for it.
//
// Rules it keeps: the pitch only moves inside the punch (the first tens of
// milliseconds of a hit); after that every tail holds its note. The EQ
// peaks stay on fixed frequencies: only their gain moves. Nothing is read
// from a file, and the same note in gives the same samples out.

import 'dart:math';
import 'dart:typed_data';

import 'zaag_flavor.dart'
    show kIndustrialStyle, kKrachStyle, kMixUpStyle, ownKicks;
import 'zaag_high.dart';
import 'zaag_kick_fresh.dart';
import 'zaag_kick_p4.dart';
import 'zaag_kick_tekk.dart';
import 'zaag_style_voice.dart';

/// Which engine makes the synthesized kicks.
enum KickEngine {
  /// The engine approved by ear ([forStyle]).
  auto(
    'Recommended',
    'Every style plays its newest kick: P4.4 in Terror, Uptempo, '
        'Hardstyle, Frenchcore, Mix up, Industrial and KRACH, which have several kicks '
        'each, and P4.3 in the others (the other kick sounds: Version 3.5).',
  ),

  /// [synthStyleStrike]: the vowel voice shaped into a struck kick.
  v2('Version 2', 'The synthesized kicks as they have been.'),

  /// [strikeV3].
  v3(
    'Version 3 (trial)',
    'New kicks: a click, a punch on the note, a clean sub and a tail driven '
        'hard through two rounds of EQ and distortion. To try by ear.',
  ),

  /// [strikeV3] with the second set of values for the raw and slow
  /// kicks ([kick3Styles31]).
  v31(
    'Version 3.1 (trial)',
    'Version 3 with the raw and slow kicks reworked: the sub from the '
        'first millisecond, a faster punch, a quieter click, a darker and '
        'less noisy tail, width from the tail itself.',
  ),

  /// [strikeV3] with the third set of values for the raw and slow kicks
  /// ([kick3Styles32]).
  v32(
    'Version 3.2 (trial)',
    'Version 3.1 with the sub and the tail closer to one sound: a sub with '
        'harmonics of its own, a tighter tail with clearer notes in it, '
        'the top left open.',
  ),

  /// [strikeV3] with the raw and slow kicks made as one sound in one
  /// chain ([kick3Styles33]).
  v33(
    'Version 3.3 (trial)',
    'The raw and slow kicks built the way they are in a synth: the sub and '
        'a saw together through EQ and distortion three times, the first '
        'one a square; the punch from the EQ, with hardly any pitch drop.',
  ),

  /// [strikeV3] with the second set of values for the one chain
  /// ([kick3Styles34]).
  v34(
    'Version 3.4',
    'Version 3.3 less like a square wave: the even harmonics are back, '
        'more saw in it, the bass held back a little in the tail, a '
        'slightly narrower top.',
  ),

  /// [strikeV3] with the one chain for every style ([kick3Styles35]).
  v35(
    'Version 3.5',
    'The 3.4 kick\'s build for every style: the sub is part of the '
        'distorted sound, the harmonics sit on the note, the low end is '
        'mono. Each style keeps its own character.',
  ),

  /// [strikeP4]: the kick made as one synth patch (the style's own kick
  /// only; the other kinds play Version 3.5's).
  p4(
    'P4',
    'A kick built the way a zaag kick is made in a synth: a sine sub and '
        'two harmonic oscillators, spread wide and squared, then shaped '
        'over the beat. The low end lands on the hit and stays mono.',
  ),

  /// [strikeP4] with each style's own [P4Shape].
  p42(
    'P4.2',
    'P4 with a real punch at the hit, a stronger growl and each style\'s '
        'own character. Long kicks open up and then stay there, steady.',
  ),

  /// [p42], with [strikeTekkBeat] for the tekk styles ([isTekkStyle]).
  p43(
    'P4.3',
    'P4.2, but Hardtekk and Tekk bounce have a kick of their own, not a '
        'zaag: a gritty knock, and on the half beat a square bass that '
        'lasts until the next kick. Every other style sounds as in P4.2.',
  ),

  /// [p43], with the flavors of [ownKicks] for the styles that have them.
  p44(
    'P4.4',
    'P4.3, but Terror, Uptempo, Hardstyle, Frenchcore, Mix up, Industrial and KRACH '
        'have several kicks of their own each: they pick one that suits the '
        'song, another one on every new take, and change it from drop to '
        'drop.',
  );

  /// Whether [strikeV3] may make its kicks (for [auto]: in some styles,
  /// see [forStyle]).
  bool get third => this != v2;

  /// The engine that makes the kick of [style] (or of the kind [sound]):
  /// this one, or for [auto] the newest: P4.4 for the kick of a style that
  /// has flavors, P4.3 for that of any other, 3.5 for the other kinds.
  KickEngine forStyle(String style, [KickSound3 sound = KickSound3.style]) =>
      this != auto
      ? this
      : sound == KickSound3.style
      ? (ownKicks.containsKey(style) ? p44 : p43)
      : v35;

  /// Whether the tekk styles have a kick of their own with it.
  bool get ownTekk => this == p43 || this == p44;

  /// Which set of values [strikeV3] takes for the raw and slow kicks
  /// (0: the first).
  int get rev => switch (this) {
    v31 => 1,
    v32 => 2,
    v33 => 3,
    v34 => 4,
    v35 => 5,
    p4 => kP4Rev,
    p42 => kP42Rev,
    p43 => kP43Rev,
    p44 => kP44Rev,
    _ => 0,
  };

  final String label, help;
  const KickEngine(this.label, this.help);

  /// The engine saved as [name] (the second for a missing or unknown one).
  static KickEngine named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => v2);
}

/// [KickEngine.rev] of [KickEngine.p4].
const kP4Rev = 6;

/// [KickEngine.rev] of [KickEngine.p42].
const kP42Rev = 7;

/// [KickEngine.rev] of [KickEngine.p43].
const kP43Rev = 8;

/// [KickEngine.rev] of [KickEngine.p44]. (A flavor strikes itself, see
/// zaag_strike.dart. Whatever has none is P4.3's.)
const kP44Rev = 9;

/// The engine unless another is picked (settings and styles saved before
/// there was a choice get it too).
const kMainKickEngine = KickEngine.auto;

/// How the third engine's kick is finished (v3.6). [studio] brings it
/// closer to kicks on finished records: a little grit between the
/// harmonics, a brighter top and click, width in the mids (the low end
/// stays mono), and no two hits quite alike. [classic] is the kick as it
/// has been.
enum KickFinish {
  classic('Classic', 'The kick as it has been.'),
  studio(
    'Studio',
    'Closer to finished records: a little grit, a brighter top, width in '
        'the mids (the low end stays mono) and no two hits quite alike.',
  );

  final String label, help;
  const KickFinish(this.label, this.help);

  static KickFinish named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => classic);
}

/// The vowel of a Studio kick (K6 of v3.6): the zaag's open "aa" or the
/// closed one it has had.
enum KickVowel {
  byStyle(
    'By the style',
    'Zaag-tail styles sing an open "aa"; long, Latin and tonal kicks keep '
        'their own vowel.',
  ),
  open(
    'Open "aa"',
    'The open vowel on long and Latin kicks too (tonal kicks keep theirs).',
  ),
  closed('As it was', 'The vowel the kicks have had.');

  final String label, help;
  const KickVowel(this.label, this.help);

  static KickVowel named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => byStyle);
}

/// How many takes of a kick [KickFinish.studio] makes ([kickTake]).
const kKickTakes = 4;

/// Which take of its kick the hit at [t] seconds plays under
/// [KickFinish.studio]: the same on every render.
int kickTake(double t) {
  var h = 0x811c9dc5 ^ (t * 1000).round();
  h = (h * 0x01000193) & 0x7fffffff;
  h ^= h >> 13;
  h = (h * 0x5bd1e995) & 0x7fffffff;
  return (h ^ (h >> 15)) % kKickTakes;
}

/// The styles whose kick is a zaag tail, a long or Latin kick, or a
/// tonal kick: the families [KickFinish.studio] treats alike.
enum _Family { zaag, long, tonal }

_Family _familyOf(String style, KickSound3 sound) => switch (sound) {
  KickSound3.kloenk ||
  KickSound3.hardTechno ||
  KickSound3.gated ||
  KickSound3.reverse => _Family.tonal,
  KickSound3.piep || KickSound3.helicopter => _Family.zaag,
  KickSound3.style => switch (style) {
    'Long zaag' ||
    'High zaag' ||
    'Latin zaag' ||
    'Latin Growl' ||
    'Latin growl' ||
    'Zaagahton' ||
    'Zaag bounce' ||
    'Slowtempo' ||
    'Downtempo' => _Family.long,
    'Hardstyle' ||
    'Euphoric hardstyle' ||
    'Happy hardcore' ||
    'Oldschool hardcore' ||
    'Frenchcore' => _Family.tonal,
    _ => _Family.zaag,
  },
};

/// What [finish] changes in the values of [style]'s kick ([sound], bank
/// [bank]) for its take [take] (see [kickTake]): nothing for
/// [KickFinish.classic]. Under [KickFinish.studio]:
/// - grit on the note's phase (zaag tails 0.02 rad, long and Latin kicks
///   0.01; measured: the space between the harmonics 3 to 7 dB fuller,
///   as in finished records; tonal kicks none, their tone is
///   their own clip and punch);
/// - +3 dB above 3 kHz after the chain, every kick;
/// - width in the mids, 0.3 (a 0.6 ms delayed copy above the low end, on
///   top of the kick's own), but for the tonal kicks;
/// - each take a little different: the stack's detune within ±30 %, the
///   first bell and the second stage within ±0.6 dB (take 0 as made);
/// - Rawstyle, Raw uptempo and Switch-up's third bank odd-heavy (no
///   offset into the square, so fewer even harmonics);
/// - the open "aa" vowel by [vowel]: the first bell up to 820 Hz and
///   wider (Q 2), and after the chain 330 Hz 6 dB down and 800 Hz 6 dB up,
///   so the loudest harmonics sit around 700-870 Hz through the whole hit.
Map<String, double> kickFinishEdits(
  KickFinish finish,
  String style, {
  KickSound3 sound = KickSound3.style,
  int bank = 0,
  int take = 0,
  Map<String, double> settings = const {},
  KickVowel vowel = KickVowel.byStyle,
}) {
  if (finish == KickFinish.classic) return const {};
  take %= kKickTakes;
  final family = _familyOf(style, sound);
  final e = <String, double>{'liftDb': 3, 'liftHz': 3000};
  if (family != _Family.tonal) {
    e['grit'] = family == _Family.zaag ? 0.02 : 0.01;
    e['midWidth'] = 0.3;
  }
  if (take != 0) {
    // (Three numbers in -1..1 from the take.)
    var r = 0x9e3779b9 ^ (take * 7919 + style.length * 131 + bank);
    double u() {
      r = (r * 1103515245 + 12345) & 0x7fffffff;
      return r / 0x40000000 - 1;
    }

    final d = settings['detune'] ?? 0;
    e['detune'] = d * (1 + 0.3 * u());
    e['b1Db'] = (settings['b1Db'] ?? 0) + 0.6 * u();
    e['s2Db'] =
        (settings['s2Db'] ?? 0) + (settings['s2Db'] != 0 ? 0.6 : 0) * u();
  }
  if (bank % 3 == 2 &&
      sound == KickSound3.style &&
      (style == 'Rawstyle' || style == 'Raw uptempo' || style == 'Switch-up')) {
    e['sqBias'] = 0;
  }
  if (family == _Family.zaag && vowel != KickVowel.closed ||
      family == _Family.long && vowel == KickVowel.open) {
    e
      ..['b1Hz'] = 820
      ..['b1Q'] = 2
      ..['aaDb'] = 6
      ..['aaLoDb'] = -6;
  }
  return e;
}

/// The kick the third engine plays: the style's own, or one of the kinds
/// only this engine has.
enum KickSound3 {
  style('By the style', 'Every style plays its own kick.'),
  gated('Gated', 'A punch into a dense room, cut off hard.'),
  reverse('Reverse bass', 'A short kick, then its tail swelling backwards.'),
  piep('Piep', 'An uptempo zaag with a held beep in its hit.'),
  kloenk('Kloenk', 'Hollow and pitched, like a pipe being struck.'),
  helicopter('Helicopter', 'One long zaag chopping several times a beat.'),
  hardTechno('Hard techno zaag', 'A rounder, folded zaag with a short room.');

  final String label, help;
  const KickSound3(this.label, this.help);

  static KickSound3 named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => style);
}

// Tail sources and shapers, as the numbers the tables below hold.
const _stack = 0.0, _grain = 1.0, _voice = 2.0, _sine = 3.0, _rumble = 4.0;
const _one = 5.0;
const _off = 0.0, _tanh = 1.0, _hard = 2.0, _square = 3.0, _fold = 4.0;

/// Every value of a kick, with what a style that names nothing gets.
const _base = <String, double>{
  'tail': _stack,
  'tailLvl': 0.7, // the tail source against the punch sine
  'body': 0.6, // the punch sine once it sits on the note
  'detune': 12, // cents, the stripped oscillator's two outer voices
  // Click: noise, added after the chain.
  'clickMs': 5, 'clickLo': 2500, 'clickHi': 8000, 'clickDb': -16,
  // Punch: p0 > p1 > p2 > the note; p1 and p2 are for F1 and follow the
  // note. p2 0: two stages (p1 goes straight to the note in t2).
  'p0': 1800, 'p1': 240, 'p2': 115, 't1': 5, 't2': 30, 't3': 15,
  // Chain.
  'lowCut': 38,
  'b1Hz': 540, 'b1Q': 3, 'b1Db': 18, 'b1Punch': 0, 'b1PunchMs': 25,
  'hollowHz': 250, 'hollowDb': -8,
  's1': _hard, 's1Db': 24,
  'b2Hz': 0, 'b2Q': 3, 'b2Db': 0, // b2Hz 0: 1.04 x b1Hz
  'b3Hz': 0, 'b3Q': 1, 'b3Db': 0, // a second band of Bell 2
  's2': _off, 's2Db': 0, 'foldK': 1.5, 'foldMix': 1,
  'crushBits': 0, 'crushHz': 10000, 'crushMix': 0,
  'notchHz': 3200, 'notchDb': 0,
  'scoopHz': 700, 'scoopDb': 0, // after the chain
  'lp': 9000,
  'monoHz': 220, 'width': 0.1,
  'ott': 0.3,
  // Sub.
  'subDb': 3, 'subDuck': 3, 'subIn': 35, 'subLp': 130,
  // Shape.
  'hold': 0.9, 'relMs': 20, 'decayDb': 0, 'pocket': 0, 'swell': 0,
  // Extras (0 = off).
  'resMul': 0, 'resQ': 8, 'resDb': 14, // a resonance at resMul x the note
  'piepDb': 0, 'piepMs': 60, // a peak on the harmonic nearest 2 kHz
  'chops': 0, 'chopDb': 9, // the EQ punch again, this many times a beat
  'resLp': 0, 'resLpQ': 2, // a resonant low-pass on the tail source
  'owaa': 0, // dB the first bell's gain moves over each beat
  'room': 0, 'roomHz': 641, // a short room on the top band
  'reverse': 0,
  'screech': 0,
  // The sub as the punch's own sine until the punch lands (1 = on).
  'subSweep': 0,
  // The sub driven into a soft curve, off centre by subBias, so it has
  // harmonics of its own (subSat 0: a clean sine).
  'subSat': 0, 'subBias': 0,
  // After the chain: a body bell and a high shelf.
  'bodyHz': 130, 'bodyQ': 0.7, 'bodyDb': 0,
  'tiltHz': 1500, 'tiltDb': 0,
  // Width from the stack's own voices (0: the small delayed side), and
  // from where up the sides differ.
  'spread': 0, 'sideHz': 600,
  // How far the kick is driven into the last soft clip, dB.
  'clipDb': 0,
  // The one chain (tail _one): a low shelf that holds the bass back at the
  // hit and opens (by shelfOpen dB, fully at openAt of the kick, back to
  // openEnd of that by its end), the note itself held back the same way
  // before the second distortion, a last shelf before the third.
  'shelfHz': 130, 'shelfDb': 0, 'shelfOpen': 0, 'openAt': 0.3, 'openEnd': 0.5,
  'noteDb': 0, 'noteOpen': 0,
  'shelf3Db': 0, 'shelf3Open': 0, 's3Db': 0,
  // A fixed offset into the square: its two halves get unequal, which
  // brings the even harmonics in.
  'sqBias': 0,
  // The one chain for every style (ext 1): it then also reads src (what
  // goes in beside the sine on the note: 0 the saw, or _sine, _voice,
  // _rumble), s1 and s1Db (the first stage: _square, _tanh or _hard), the
  // hollow bell, the resonance, resLp, owaa, piep and chops before it,
  // Bell 2 and Bell 3 before the second stage, s2 (_tanh or _fold), the
  // bit crush after the third, and swell.
  'ext': 0, 'src': 0,
  // After the chain: a low shelf at 90 Hz.
  'subTrimDb': 0,
  // The finish ([KickFinish]): a small random wobble (radians) on the
  // note's phase before the chain, low-passed at gritLp, from 20 ms on;
  // a high shelf after the chain.
  'grit': 0, 'gritLp': 1000,
  'liftHz': 3000, 'liftDb': 0,
  // Width in the mids on top of the kick's own: a 0.6 ms delayed copy of
  // the middle into the sides, above max(sideHz, monoHz).
  'midWidth': 0,
  // The open vowel's EQ after the chain (see [KickVowel]).
  'aaHz': 800, 'aaDb': 0, 'aaLoHz': 330, 'aaLoDb': 0,
};

final _uptempo = <String, double>{
  'tail': _grain,
  'tailLvl': 0.9,
  'body': 0.5,
  'clickDb': -24,
  'p0': 1500,
  'p1': 220,
  'p2': 0,
  't1': 3,
  't2': 20,
  't3': 0,
  'b1Hz': 600,
  'b1Q': 5,
  'b1Db': 22,
  's1': _hard,
  's1Db': 30,
  'b2Hz': 1100,
  'b2Q': 3,
  'b2Db': 10,
  's2': _hard,
  's2Db': 12,
  'notchDb': -6,
  'monoHz': 220,
  'ott': 0.5,
  'subDuck': 4,
  'hold': 0.95,
  'relMs': 12,
};

final _raw = <String, double>{
  'tail': _stack,
  'clickMs': 4,
  'clickLo': 3000,
  'clickHi': 8000,
  'clickDb': -16,
  'p0': 1800,
  'p1': 250,
  'p2': 120,
  't1': 5,
  't2': 30,
  't3': 15,
  'lowCut': 40,
  'b1Hz': 540,
  'b1Q': 4,
  'b1Db': 20,
  'b1Punch': 6,
  'hollowHz': 250,
  'hollowDb': -8,
  's1': _hard,
  's1Db': 24,
  'b2Hz': 560,
  'b2Q': 6,
  'b2Db': 12,
  's2': _fold,
  's2Db': 12,
  'foldK': 1.5,
  'lp': 10000,
  'monoHz': 200,
  'ott': 0.35,
  'subDuck': 6,
  'hold': 0.9,
  'relMs': 20,
};

final _euphoric = <String, double>{
  'tail': _sine,
  'tailLvl': 0.25,
  'body': 1,
  'clickMs': 8,
  'clickLo': 2000,
  'clickHi': 6000,
  'clickDb': -14,
  'p0': 2000,
  'p1': 230,
  'p2': 110,
  't1': 6,
  't2': 40,
  't3': 150,
  'lowCut': 35,
  'b1Hz': 383,
  'b1Q': 1.2,
  'b1Db': 11.8,
  'hollowHz': 170,
  'hollowDb': -11.5,
  's1': _tanh,
  's1Db': 14,
  'b2Hz': 1860,
  'b2Q': 0.7,
  'b2Db': 10.5,
  'b3Hz': 979,
  'b3Q': 0.3,
  'b3Db': 5.8,
  's2': _tanh,
  's2Db': 8,
  'crushBits': 6,
  'crushHz': 9900,
  'crushMix': 0.66,
  'scoopHz': 861,
  'scoopDb': -8,
  'subDuck': 0,
  'monoHz': 250,
  'ott': 0.2,
  'hold': 0.75,
  'relMs': 170,
  'decayDb': -4,
};

final _hardstyle = <String, double>{
  ..._euphoric,
  'p0': 2000,
  'p1': 240,
  'p2': 115,
  't1': 5,
  't2': 35,
  't3': 90,
  'b1Hz': 500,
  'b1Q': 1.5,
  'b1Db': 14,
  's1': _hard,
  's1Db': 20,
  'b2Hz': 1100,
  'b2Q': 1.5,
  'b2Db': 8,
  'b3Db': 0,
  'crushBits': 0,
  'crushMix': 0,
  'scoopDb': 0,
  'hold': 0.85,
  'relMs': 25,
  'decayDb': 0,
};

final _tekk = <String, double>{
  ..._hardstyle,
  'tail': _stack,
  'tailLvl': 0.7,
  'body': 0.7,
  's1': _tanh,
  's1Db': 18,
  'swell': 0.3,
  'hold': 0.5,
  'relMs': 14,
};

final _gabber = <String, double>{
  'tail': _sine,
  'tailLvl': 0.3,
  'body': 1,
  'clickDb': -20,
  'p0': 300,
  'p1': 300,
  'p2': 0,
  't1': 1,
  't2': 90,
  't3': 0,
  'b1Db': 0,
  'hollowDb': 0,
  's1': _hard,
  's1Db': 40,
  'scoopHz': 700,
  'scoopDb': -8,
  'lp': 9000,
  'width': 0,
  'ott': 0.15,
  'subDb': -1,
  'subDuck': 0,
  'hold': 0.8,
  'relMs': 30,
};

final _terror = <String, double>{
  ..._uptempo,
  'p0': 1500,
  'p1': 220,
  'p2': 0,
  't1': 2,
  't2': 10,
  't3': 0,
  's1Db': 36,
  's2Db': 18,
  'crushBits': 8,
  'crushHz': 11000,
  'crushMix': 0.4,
  'lp': 7000,
  'hold': 0.95,
  'relMs': 10,
};

final _french = <String, double>{
  'tail': _stack,
  'tailLvl': 0.9,
  'body': 0.8,
  'p0': 2000,
  'p1': 250,
  'p2': 0,
  't1': 5,
  't2': 40,
  't3': 0,
  'resLp': 900,
  'resLpQ': 2.2,
  'b1Hz': 1200,
  'b1Q': 2,
  'b1Db': 8,
  'owaa': 6,
  'hollowDb': -4,
  's1': _square,
  's1Db': 24,
  'swell': 0.4,
  'hold': 0.7,
  'relMs': 25,
  'subDuck': 2,
};

// The vowel voice and the Latin kicks keep their sound: only roughened.
final _mild = <String, double>{
  'tail': _voice,
  'b1Hz': 520,
  'b1Q': 1.5,
  'b1Db': 10,
  'hollowDb': 0,
  's1': _tanh,
  's1Db': 12,
  's2': _off,
  'subDuck': 3,
  'subDb': -14,
  'ott': 0.15,
  'hold': 1,
  'relMs': 20,
};

final _slow = <String, double>{..._raw, 'hold': 0.7, 'relMs': 30};

/// The values of each style of the app, and of the kinds only this engine
/// has (see [KickSound3]).
// The raw and slow kicks, second set: more weight in the hit, less noise
// in the tail.
final _raw31 = <String, double>{
  ..._raw,
  'p0': 700,
  'p1': 300,
  'p2': 95,
  't1': 2,
  't2': 18,
  't3': 12,
  'subIn': 1.5,
  'subDuck': 0,
  'subDb': -3,
  'subSweep': 1,
  'clickMs': 4,
  'clickLo': 3000,
  'clickHi': 8000,
  'clickDb': -36,
  'b1Db': 12,
  'b1Punch': 6,
  'hollowDb': 0,
  'bodyDb': 10,
  'tiltDb': -6,
  'lp': 16000,
  'width': 0,
  'spread': 0.1,
  'sideHz': 300,
  'clipDb': 1,
};
final _slow31 = <String, double>{..._raw31, 'hold': 0.7, 'relMs': 30};

/// What [KickEngine.v31] plays in place of [kick3Styles] (every style not
/// named here keeps its kick).
final kick3Styles31 = <String, Map<String, double>>{
  'Rawstyle': _raw31,
  'Switch-up': {..._raw31, 's1Db': 18},
  'Slowtempo': _slow31,
  'Zaagahton': _slow31,
  'Zaag bounce': {..._slow31, 'pocket': 0.38},
  'Downtempo': _slow31,
};

// The raw and slow kicks, third set: the sub and the tail as one sound. A
// sub with harmonics of its own, the stack's voices closer together (less
// noise between the tail's harmonics once it is clipped), the top open.
final _raw32 = <String, double>{
  ..._raw31,
  'detune': 4,
  'subSat': 2.5,
  'subBias': 0.15,
  'tiltDb': 0,
  'spread': 0.07,
};
final _slow32 = <String, double>{..._raw32, 'hold': 0.7, 'relMs': 30};

// The raw and slow kicks as one sound: a sine on the note and a saw
// without its fundamental go through one chain together. An EQ (the bass
// held back, a narrow peak) into a square, an EQ into a soft curve, an EQ
// into a soft clip. The punch is the peak's gain at the hit; the pitch
// drops a few semitones in the first 30 ms and no further.
final _raw33 = <String, double>{
  ..._base,
  'tail': _one,
  'tailLvl': 0.25,
  'detune': 3,
  'p0': 0,
  'p1': 53.4,
  'p2': 0,
  't1': 0,
  't2': 30,
  't3': 0,
  'clickMs': 4,
  'clickLo': 3000,
  'clickHi': 8000,
  'clickDb': -36,
  'lowCut': 20,
  'b1Hz': 600,
  'b1Q': 4,
  'b1Db': 17,
  'b1Punch': 10,
  'b1PunchMs': 20,
  'shelfHz': 130,
  'shelfDb': -19,
  'shelfOpen': 12,
  'noteDb': -21,
  'noteOpen': 12,
  's2Db': 12,
  'shelf3Db': -6,
  'shelf3Open': 4,
  's3Db': 6,
  'scoopHz': 315,
  'scoopDb': -7.6,
  'lp': 16000,
  'ott': 0,
  'width': 0,
  'spread': 0.4,
  'sideHz': 350,
  'clipDb': 2,
  'hold': 0.9,
  'relMs': 20,
};
final _slow33 = <String, double>{..._raw33, 'hold': 0.7, 'relMs': 30};

/// What [KickEngine.v33] plays in place of [kick3Styles].
final kick3Styles33 = <String, Map<String, double>>{
  'Rawstyle': _raw33,
  'Switch-up': {..._raw33, 'b1Db': 20},
  'Slowtempo': _slow33,
  'Zaagahton': _slow33,
  'Zaag bounce': {..._slow33, 'pocket': 0.38},
  'Downtempo': _slow33,
};

// The one chain, second set: less of a square wave (an offset into the
// square, more saw), the bass opening less in the tail, narrower.
final _raw34 = <String, double>{
  ..._raw33,
  'sqBias': 0.05,
  'tailLvl': 0.4,
  'shelfOpen': 6,
  // (Less than it was: with the offset the two sides differ more for the
  // same lean.)
  'spread': 0.05,
};
final _slow34 = <String, double>{..._raw34, 'hold': 0.7, 'relMs': 30};

/// What [KickEngine.v34] plays in place of [kick3Styles].
final kick3Styles34 = <String, Map<String, double>>{
  'Rawstyle': _raw34,
  'Switch-up': {..._raw34, 'b1Db': 20},
  'Slowtempo': _slow34,
  'Zaagahton': _slow34,
  'Zaag bounce': {..._slow34, 'pocket': 0.38},
  'Downtempo': _slow34,
};

// The one chain for every style. First the 3.4 kick with the chain's
// further stages switched on and left neutral: it is the same kick.
final _raw35 = <String, double>{
  ..._raw34,
  'ext': 1,
  'src': 0,
  's1': _square,
  's2': _tanh,
  'hollowDb': 0,
  'b2Db': 0,
  'b3Db': 0,
};
// The uptempo family: a harder, shorter zaag.
final _up35 = <String, double>{
  ..._raw35,
  'hold': 0.95,
  'relMs': 12,
  'p1': 55,
  't2': 20,
  'b1Hz': 600,
  'b1Q': 5,
  'b1Db': 22,
  'b1PunchMs': 15,
  's2Db': 15,
  's3Db': 9,
  'tailLvl': 0.5,
  'shelfDb': -16,
  'clickDb': -28,
  'clipDb': 3,
};
final _tekk35 = <String, double>{
  ..._raw35,
  'hold': 0.5,
  'relMs': 14,
  'b1Hz': 500,
  'swell': 0.3,
};
// The tonal kicks: the sine on the note is the whole source, no square
// wave unless the style names it, the bass not held back.
final _ton35 = <String, double>{
  ..._raw35,
  'src': _sine,
  'tailLvl': 0,
  'shelfDb': -6,
  'shelfOpen': 0,
  'noteDb': 0,
  'noteOpen': 0,
  'shelf3Db': 0,
  'shelf3Open': 0,
  's3Db': 3,
  'b1Punch': 0,
  'sqBias': 0.03,
  'spread': 0,
  'width': 0.1,
  'scoopDb': 0,
  'clipDb': 0,
};
final _hard35 = <String, double>{
  ..._ton35,
  'p0': 2000,
  'p1': 240,
  'p2': 115,
  't1': 5,
  't2': 35,
  't3': 90,
  'clickMs': 8,
  'clickLo': 2000,
  'clickHi': 6000,
  'clickDb': -14,
  'lowCut': 35,
  'hollowHz': 170,
  'hollowDb': -8,
  'b1Hz': 500,
  'b1Q': 1.5,
  'b1Db': 14,
  's1': _hard,
  's1Db': 20,
  'b2Hz': 1100,
  'b2Q': 1.5,
  'b2Db': 8,
  's2Db': 6,
  'lp': 14000,
  'sideHz': 250,
  'hold': 0.85,
  'relMs': 25,
};
final _eu35 = <String, double>{
  ..._hard35,
  'p1': 230,
  'p2': 110,
  't1': 6,
  't2': 40,
  't3': 150,
  'hollowDb': -11.5,
  'b1Hz': 383,
  'b1Q': 1.2,
  'b1Db': 11.8,
  's1': _tanh,
  's1Db': 14,
  'b2Hz': 1860,
  'b2Q': 0.7,
  'b2Db': 10.5,
  'b3Hz': 979,
  'b3Q': 0.3,
  'b3Db': 5.8,
  's2Db': 8,
  'crushBits': 6,
  'crushHz': 9900,
  'crushMix': 0.66,
  'scoopHz': 861,
  'scoopDb': -8,
  'hold': 0.75,
  'relMs': 170,
  'decayDb': -4,
  'subTrimDb': -4,
};
// The vowel voice (and the Latin kicks) as the source: its own movement
// stays, so no square.
final _voice35 = <String, double>{
  ..._ton35,
  'src': _voice,
  'tailLvl': 0.8,
  'b1Hz': 520,
  'b1Q': 1.5,
  'b1Db': 10,
  's1': _tanh,
  's1Db': 12,
  'shelfDb': -6,
  's2Db': 3,
  's3Db': 3,
  'sqBias': 0.02,
  'sideHz': 350,
  'hold': 1,
  'relMs': 20,
};

/// What [KickEngine.v35] plays: every style of the app, and the kinds only
/// this engine has, each through the one chain.
final kick3Styles35 = <String, Map<String, double>>{
  ...kick3Styles34,
  'Uptempo': _up35,
  kMixUpStyle: _up35,
  'Drops only': _up35,
  'Zaagphoric': {..._up35, 'b1Db': 16, 's2Db': 12, 'decayDb': -3},
  'Hard': {..._up35, 'b1Hz': 900, 's2Db': 18},
  'Raw uptempo': {..._up35, 'b1Hz': 750, 's2Db': 18},
  'Sped up': {..._up35, 'b1Hz': 800},
  'Terror': {
    ..._up35,
    't2': 10,
    's2Db': 21,
    's3Db': 12,
    'lp': 7000,
    'relMs': 10,
    'crushBits': 8,
    'crushHz': 11000,
    'crushMix': 0.4,
  },
  // (Two narrow bands into the clip, where its own kicks have their metal.)
  kIndustrialStyle: {
    ..._up35,
    't2': 10,
    'b1Hz': 870,
    'b1Q': 6,
    'b1Db': 24,
    'b2Hz': 1560,
    'b2Q': 6,
    'b2Db': 9,
    's2Db': 18,
    's3Db': 11,
    'lp': 11000,
    'relMs': 10,
  },
  'Hardtekk': _tekk35,
  'Tekk bounce': {..._tekk35, 'hold': 0.6, 'pocket': 0.34},
  'Hardstyle': _hard35,
  'Happy hardcore': {..._hard35, 'b1Hz': 800, 'hold': 0.6},
  'Euphoric hardstyle': _eu35,
  'Oldschool hardcore': {
    ..._ton35,
    'p0': 300,
    'p1': 300,
    'p2': 0,
    't1': 1,
    't2': 90,
    't3': 0,
    'clickDb': -20,
    'b1Db': 0,
    's1': _square,
    'shelfDb': 0,
    's2Db': 6,
    'shelf3Db': 4,
    'scoopHz': 700,
    'scoopDb': -8,
    'lp': 9000,
    'width': 0,
    'hold': 0.8,
    'relMs': 30,
  },
  'Frenchcore': {
    ..._raw35,
    'tailLvl': 0.9,
    'resLp': 900,
    'resLpQ': 2.2,
    'p0': 2000,
    'p1': 250,
    'p2': 0,
    't1': 5,
    't2': 40,
    't3': 0,
    'b1Hz': 1200,
    'b1Q': 2,
    'b1Db': 8,
    'b1Punch': 0,
    'owaa': 6,
    'hollowHz': 250,
    'hollowDb': -4,
    'swell': 0.4,
    'hold': 0.7,
    'relMs': 25,
  },
  'Long zaag': _voice35,
  'High zaag': _voice35,
  'Latin zaag': _voice35,
  // Only in this engine.
  'piep': {..._up35, 'piepDb': 18, 'piepMs': 60},
  'helicopter': {..._up35, 'chops': 3, 'chopDb': 10},
  'reverse': {..._eu35, 'reverse': 1, 'decayDb': 0, 'relMs': 12},
  'kloenk': {
    ..._ton35,
    'p0': 1500,
    'p1': 300,
    'p2': 0,
    't1': 4,
    't2': 25,
    't3': 0,
    'resMul': 4,
    'resQ': 8,
    'resDb': 16,
    'b1Db': 0,
    'hollowHz': 300,
    'hollowDb': -10,
    's1': _tanh,
    's1Db': 8,
    'shelfDb': 0,
    's2Db': 0,
    's3Db': 0,
    'hold': 0.6,
    'relMs': 30,
  },
  'hardTechno': {
    ..._ton35,
    'clickMs': 10,
    'clickLo': 2000,
    'clickHi': 8000,
    'clickDb': -12,
    'p0': 247,
    'p1': 247,
    'p2': 0,
    't1': 1,
    't2': 30,
    't3': 0,
    'b1Hz': 500,
    'b1Q': 1.5,
    'b1Db': 9,
    'b1Punch': 6,
    's1': _square,
    'sqBias': 0.05,
    's2': _fold,
    'foldK': 3,
    'foldMix': 0.3,
    's2Db': 0,
    'room': 0.25,
    'roomHz': 641,
    'hold': 0.85,
    'relMs': 18,
  },
  // (One narrow band where its own kicks have their squeal, held all through.)
  kKrachStyle: {
    ..._up35,
    'b1Hz': 1150,
    'b1Q': 4,
    'b1Db': 22,
    's2Db': 18,
    'hold': 1,
    'relMs': 12,
  },
  'gated': {
    ..._ton35,
    'src': _rumble,
    'tailLvl': 0.7,
    'p0': 2000,
    'p1': 220,
    'p2': 0,
    't1': 5,
    't2': 25,
    't3': 0,
    'b1Hz': 900,
    'b1Q': 1.2,
    'b1Db': 6,
    'hollowHz': 300,
    'hollowDb': -12,
    's1': _tanh,
    's1Db': 18,
    's2Db': 9,
    'lp': 3000,
    'sideHz': 290,
    'hold': 0.85,
    'relMs': 10,
  },
};

/// What [KickEngine.v32] plays in place of [kick3Styles], as
/// [kick3Styles31] for [KickEngine.v31].
final kick3Styles32 = <String, Map<String, double>>{
  'Rawstyle': _raw32,
  'Switch-up': {..._raw32, 's1Db': 18},
  'Slowtempo': _slow32,
  'Zaagahton': _slow32,
  'Zaag bounce': {..._slow32, 'pocket': 0.38},
  'Downtempo': _slow32,
};

final kick3Styles = <String, Map<String, double>>{
  'Uptempo': _uptempo,
  kMixUpStyle: _uptempo,
  'Zaagphoric': {..._uptempo, 'b1Db': 16, 's1Db': 24, 'decayDb': -3},
  'Hard': {..._uptempo, 's1Db': 36, 'b1Hz': 900},
  'Raw uptempo': {..._uptempo, 's1Db': 36, 'b1Hz': 750},
  'Long zaag': _mild,
  'High zaag': _mild,
  'Frenchcore': _french,
  'Hardstyle': _hardstyle,
  'Rawstyle': _raw,
  'Euphoric hardstyle': _euphoric,
  'Hardtekk': _tekk,
  'Tekk bounce': {..._tekk, 'hold': 0.6, 'pocket': 0.34},
  'Oldschool hardcore': _gabber,
  'Terror': _terror,
  kKrachStyle: {
    ..._uptempo,
    's1Db': 32,
    'b1Hz': 1150,
    'b1Q': 4,
    'b1Db': 22,
    'hold': 1,
  },
  kIndustrialStyle: {
    ..._uptempo,
    't2': 10,
    'b1Hz': 870,
    'b1Q': 6,
    'b1Db': 24,
    's1Db': 36,
    'b2Hz': 1560,
    's2Db': 16,
    'lp': 11000,
    'relMs': 10,
  },
  'Switch-up': {..._raw, 's1Db': 18},
  'Slowtempo': _slow,
  'Zaagahton': _slow,
  'Zaag bounce': {..._slow, 'pocket': 0.38},
  'Latin zaag': _mild,
  'Downtempo': _slow,
  'Sped up': {..._uptempo, 'b1Hz': 800},
  'Happy hardcore': {..._hardstyle, 'b1Hz': 800, 'hold': 0.6},
  'Drops only': _uptempo,
  // Only in this engine.
  'gated': {
    'tail': _rumble,
    'p0': 2000,
    'p1': 220,
    'p2': 0,
    't1': 5,
    't2': 25,
    't3': 0,
    'b1Hz': 900,
    'b1Q': 1.2,
    'b1Db': 6,
    'hollowHz': 300,
    'hollowDb': -12,
    's1': _tanh,
    's1Db': 18,
    's2': _tanh,
    's2Db': 9,
    'lp': 3000,
    'monoHz': 290,
    'ott': 0.6,
    'subDuck': 0,
    'hold': 0.85,
    'relMs': 10,
  },
  'reverse': {..._euphoric, 'reverse': 1, 'decayDb': 0, 'relMs': 12},
  'piep': {..._uptempo, 'piepDb': 18, 'piepMs': 60},
  'kloenk': {
    'tail': _sine,
    'tailLvl': 0.3,
    'body': 1,
    'p0': 1500,
    'p1': 300,
    'p2': 0,
    't1': 4,
    't2': 25,
    't3': 0,
    'resMul': 4,
    'resQ': 8,
    'resDb': 16,
    'b1Db': 0,
    'hollowHz': 300,
    'hollowDb': -10,
    's1': _tanh,
    's1Db': 12,
    'hold': 0.6,
    'relMs': 30,
    'subDuck': 0,
  },
  'helicopter': {..._uptempo, 'chops': 3, 'chopDb': 10},
  'hardTechno': {
    'tail': _sine,
    'tailLvl': 0.3,
    'body': 1,
    'clickMs': 10,
    'clickLo': 2000,
    'clickHi': 8000,
    'clickDb': -12,
    'p0': 247,
    'p1': 247,
    'p2': 0,
    't1': 1,
    't2': 30,
    't3': 0,
    'b1Hz': 500,
    'b1Q': 1.5,
    'b1Db': 9,
    'b1Punch': 6,
    's1': _square,
    's1Db': 30,
    's2': _fold,
    's2Db': 0,
    'foldK': 3,
    'foldMix': 0.3,
    'room': 0.25,
    'roomHz': 641,
    'subLp': 150,
    'subDuck': 0,
    'hold': 0.85,
    'relMs': 18,
  },
};

/// The values of the kick of [style] in its variation [bank] (0 main,
/// 1 dark, 2 bright), as [sound] has it.
Map<String, double> kick3Settings(
  String style, {
  int bank = 0,
  KickSound3 sound = KickSound3.style,
  bool screech = false,
  int rev = 0,
}) {
  final own = rev > 4 && kick3Styles35.containsKey(sound.name)
      ? kick3Styles35[sound.name]!
      : sound == KickSound3.style
      ? (rev > 4
                ? kick3Styles35[style]
                : rev > 3
                ? kick3Styles34[style]
                : rev > 2
                ? kick3Styles33[style]
                : rev > 1
                ? kick3Styles32[style]
                : rev > 0
                ? kick3Styles31[style]
                : null) ??
            kick3Styles[style] ??
            _uptempo
      : kick3Styles[sound.name]!;
  final p = {..._base, ...own};
  if (p['b2Hz'] == 0) p['b2Hz'] = 1.04 * p['b1Hz']!;
  switch (bank % 3) {
    case 1:
      p['b1Hz'] = 0.85 * p['b1Hz']!;
      p['lp'] = 0.6 * p['lp']!;
    case 2:
      p['b1Hz'] = 1.15 * p['b1Hz']!;
      p['b2Db'] = p['b2Db']! + 3;
  }
  if (screech) p['screech'] = 1;
  return p;
}

// ------------------------------------------------------------ the blocks

class _Bq {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
  _Bq.lowPass(double hz, double q, double sr) {
    final w = 2 * pi * min(hz, 0.45 * sr) / sr;
    final al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al;
    b0 = (1 - c) / 2 / a0;
    b1 = (1 - c) / a0;
    b2 = b0;
    a1 = -2 * c / a0;
    a2 = (1 - al) / a0;
  }
  _Bq.highPass(double hz, double q, double sr) {
    final w = 2 * pi * min(hz, 0.45 * sr) / sr;
    final al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al;
    b0 = (1 + c) / 2 / a0;
    b1 = -(1 + c) / a0;
    b2 = b0;
    a1 = -2 * c / a0;
    a2 = (1 - al) / a0;
  }

  /// A band-pass whose peak passes at 1: a bell is the sound plus this
  /// times (gain - 1), so its gain can move while its frequency stays.
  _Bq.band(double hz, double q, double sr) {
    final w = 2 * pi * min(hz, 0.45 * sr) / sr;
    final al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al;
    b0 = al / a0;
    b1 = 0;
    b2 = -al / a0;
    a1 = -2 * c / a0;
    a2 = (1 - al) / a0;
  }
  _Bq.peak(double hz, double q, double db, double sr) {
    final w = 2 * pi * min(hz, 0.45 * sr) / sr;
    final a = pow(10, db / 40).toDouble();
    final al = sin(w) / (2 * q), c = cos(w), a0 = 1 + al / a;
    b0 = (1 + al * a) / a0;
    b1 = -2 * c / a0;
    b2 = (1 - al * a) / a0;
    a1 = -2 * c / a0;
    a2 = (1 - al / a) / a0;
  }
  double run(double x) {
    final y = b0 * x + z1;
    z1 = b1 * x - a1 * y + z2;
    z2 = b2 * x - a2 * y;
    return y;
  }

  void filter(Float64List x) {
    for (var i = 0; i < x.length; i++) {
      x[i] = run(x[i]);
    }
  }
}

double _db(double db) => pow(10, db / 20).toDouble();

double _tanhOf(double x) {
  if (x > 20) return 1;
  if (x < -20) return -1;
  final e = exp(2 * x);
  return (e - 1) / (e + 1);
}

double _smooth(double t) {
  t = t.clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

double _shape(double kind, double x, double k, double mix) {
  if (kind == _tanh) return _tanhOf(x);
  if (kind == _hard) return x.clamp(-1.0, 1.0);
  if (kind == _square) return x.sign * (1 - exp(-4 * x.abs()));
  if (kind == _fold) {
    final wet = sin(k * pi / 2 * x.clamp(-4.0, 4.0));
    return mix * wet + (1 - mix) * _tanhOf(x);
  }
  return x;
}

// The half-band low-pass both ways between a rate and twice it: a
// windowed sinc at a quarter of the high rate.
final Float64List _half = () {
  const n = 95;
  final h = Float64List(n);
  var sum = 0.0;
  for (var i = 0; i < n; i++) {
    final m = i - (n - 1) / 2;
    final sinc = m == 0 ? 0.5 : sin(pi * m / 2) / (pi * m);
    final w =
        0.42 -
        0.5 * cos(2 * pi * i / (n - 1)) +
        0.08 * cos(4 * pi * i / (n - 1));
    h[i] = sinc * w;
    sum += h[i];
  }
  for (var i = 0; i < n; i++) {
    h[i] /= sum;
  }
  return h;
}();

/// [x] at half its rate.
Float64List _down2(Float64List x) {
  final h = _half, c = (h.length - 1) ~/ 2;
  final y = Float64List(x.length ~/ 2);
  for (var i = 0; i < y.length; i++) {
    var s = 0.0;
    final at = 2 * i;
    for (var k = 0; k < h.length; k++) {
      final j = at + k - c;
      if (j >= 0 && j < x.length) s += h[k] * x[j];
    }
    y[i] = s;
  }
  return y;
}

/// [x] at twice its rate.
Float64List _up2(Float64List x) {
  final h = _half, c = (h.length - 1) ~/ 2;
  final y = Float64List(2 * x.length);
  for (var i = 0; i < y.length; i++) {
    var s = 0.0;
    for (var k = (i + c) & 1; k < h.length; k += 2) {
      final j = (i + c - k) ~/ 2;
      if (j >= 0 && j < x.length) s += h[k] * x[j];
    }
    y[i] = 2 * s;
  }
  return y;
}

/// Noise that is the same on every run (a small generator of its own:
/// nothing here depends on the platform's).
class _Noise {
  int _s;
  _Noise(int seed) : _s = (seed * 2654435761 + 12345) & 0x7fffffff;
  double next() {
    _s = (_s * 1103515245 + 12345) & 0x7fffffff;
    return _s / 0x40000000 - 1;
  }
}

/// A dense room without movement: four combs into two all-passes, fully
/// wet, ringing about [sec] seconds.
Float64List _room(Float64List x, double sr, double sec) {
  final out = Float64List(x.length);
  const combs = [0.0297, 0.0371, 0.0411, 0.0437];
  for (final d in combs) {
    final n = max(1, (d * sr).round());
    final g = pow(10, -3 * d / sec).toDouble();
    final buf = Float64List(n);
    var at = 0, lp = 0.0;
    for (var i = 0; i < x.length; i++) {
      final y = buf[at];
      lp += 0.35 * (y - lp);
      buf[at] = x[i] + g * lp;
      at = (at + 1) % n;
      out[i] += 0.25 * y;
    }
  }
  for (final d in const [0.005, 0.0017]) {
    final n = max(1, (d * sr).round());
    final buf = Float64List(n);
    var at = 0;
    for (var i = 0; i < out.length; i++) {
      final b = buf[at];
      final y = b - 0.6 * out[i];
      buf[at] = out[i] + 0.6 * y;
      at = (at + 1) % n;
      out[i] = y;
    }
  }
  return out;
}

/// Upward compression in three bands (split at 150 Hz and 2.5 kHz): what
/// is quiet in a band comes up, at most 12 dB, mixed in by [mix].
void _ott(Float64List x, double sr, double mix) {
  if (mix <= 0) return;
  final lo1 = _Bq.lowPass(150, 0.707, sr), lo2 = _Bq.lowPass(150, 0.707, sr);
  final hi1 = _Bq.highPass(2500, 0.707, sr),
      hi2 = _Bq.highPass(2500, 0.707, sr);
  final env = [0.0, 0.0, 0.0];
  final att = 1 - exp(-1 / (0.005 * sr)), rel = 1 - exp(-1 / (0.08 * sr));
  final thr = _db(-30);
  for (var i = 0; i < x.length; i++) {
    final lo = lo2.run(lo1.run(x[i]));
    final hi = hi2.run(hi1.run(x[i]));
    final bands = [lo, x[i] - lo - hi, hi];
    var y = 0.0;
    for (var b = 0; b < 3; b++) {
      final a = bands[b].abs();
      env[b] += (a > env[b] ? att : rel) * (a - env[b]);
      final e = env[b];
      final g = e < thr && e > 1e-5 ? min(4.0, sqrt(thr / e)) : 1.0;
      y += bands[b] * g;
    }
    x[i] += mix * (y - x[i]);
  }
}

/// The note's frequency [t] seconds into a hit: the punch's drop onto it.
double _pitch(Map<String, double> p, double hz, double t) {
  final k = hz / 43.65;
  final p0 = max(hz, p['p0']!);
  final p1 = max(hz, p['p1']! * k);
  final two = p['p2'] == 0;
  final p2 = two ? hz : max(hz, p['p2']! * k);
  final t1 = p['t1']! / 1000, t2 = p['t2']! / 1000, t3 = p['t3']! / 1000;
  if (t < t1) return p0 * pow(p1 / p0, t / t1).toDouble();
  if (t < t1 + t2) return p1 * pow(p2 / p1, (t - t1) / t2).toDouble();
  if (two || t3 <= 0 || t >= t1 + t2 + t3) return hz;
  return p2 * pow(hz / p2, (t - t1 - t2) / t3).toDouble();
}

/// When the pitch of a kick with [p] sits on its note, seconds.
double kick3PitchEnd(Map<String, double> p) =>
    (p['t1']! + p['t2']! + (p['p2'] == 0 ? 0 : p['t3']!)) / 1000;

/// The one chain, at the high rate [os]: the sub and the saw of the note
/// whose phase is [phase], through three rounds of EQ and distortion.
/// [spread] leans the saw's two voices to one side.
Float64List _oneChain(
  Map<String, double> p,
  Float64List phase,
  double hz,
  double os,
  double holdSec,
  double spread, {
  double beat = 1,
  double sec = 1,
  Float64List? extra,
}) {
  final m = phase.length;
  final x = Float64List(m);
  final cents = p['detune']!, lvl = p['tailLvl']!;
  final det = [pow(2, cents / 1200), pow(2, -cents / 1200)];
  final lowCut = _Bq.highPass(p['lowCut']!, 0.707, os);
  final b1 = _Bq.band(p['b1Hz']!, p['b1Q']!, os);
  final b1Db = p['b1Db']!, b1Punch = p['b1Punch']!;
  final punchSec = p['b1PunchMs']! / 1000;
  final shelfK = 1 - exp(-2 * pi * p['shelfHz']! / os);
  final shelfDb = p['shelfDb']!, shelfOpen = p['shelfOpen']!;
  final openAt = p['openAt']!, openEnd = p['openEnd']!;
  final open = Float64List(m);
  final sqBias = p['sqBias']!;
  // (The further stages of [KickEngine.v35]; off, the chain is 3.4's.)
  final ext = p['ext']! > 0;
  final src = ext ? p['src']! : 0.0;
  final swell = ext ? p['swell']! : 0.0;
  final rlp = ext && p['resLp']! > 0
      ? _Bq.lowPass(p['resLp']!, p['resLpQ']!, os)
      : null;
  final hollow = ext && p['hollowDb'] != 0
      ? _Bq.peak(p['hollowHz']!, 1.4, p['hollowDb']!, os)
      : null;
  final res = ext && p['resMul']! > 0
      ? _Bq.band(p['resMul']! * hz, p['resQ']!, os)
      : null;
  final resG = _db(p['resDb']!) - 1;
  final piep = ext && p['piepDb']! > 0
      ? _Bq.band(max(1, (2000 / hz).round()) * hz, 12, os)
      : null;
  final piepG = _db(p['piepDb']!) - 1, piepSec = p['piepMs']! / 1000;
  final chops = ext ? p['chops']!.round() : 0, chopDb = p['chopDb']!;
  final owaa = ext ? p['owaa']! : 0.0;
  var lo = 0.0;
  // ---- The source, and the first EQ: the bass held back at the hit, a
  // narrow peak that is at its highest there.
  for (var i = 0; i < m; i++) {
    final t = i / os, f = phase[i], u = t / holdSec;
    open[i] =
        _smooth(u / openAt) *
        (1 - (1 - openEnd) * _smooth((u - openAt) / max(1e-6, 1 - openAt)));
    var saw = 0.0;
    if (src == 0) {
      for (var v = 0; v < 2; v++) {
        final r = det[v], w = v == 0 ? 1 + spread : 1 - spread;
        final c = f * r / (2 * pi), s = 2 * (c - (c + 0.5).floor());
        saw += w * (s - 0.6366 * sin(f * r)) / 2;
      }
    }
    final fade = _smooth(t / 0.0003);
    // What goes in beside the sine on the note (the vowel voice brings
    // its own).
    var beside = lvl * saw;
    if (ext) {
      if (src == _voice || src == _rumble) {
        beside = lvl * (extra != null && i < extra.length ? extra[i] : 0);
      }
      if (rlp != null) beside = rlp.run(beside);
      if (swell > 0) beside *= 0.15 + 0.85 * _smooth(t / (swell * holdSec));
    }
    var v = lowCut.run((src == _voice ? 0.0 : sin(f)) + beside) * fade;
    lo += shelfK * (v - lo);
    v += (_db(shelfDb + shelfOpen * open[i]) - 1) * lo;
    var db = b1Db + b1Punch * exp(-t / punchSec);
    if (chops > 0) {
      final c = t / (beat / chops);
      db += chopDb * exp(-(c - c.floor()) * (beat / chops) / 0.03) - chopDb / 3;
    }
    if (owaa != 0) db += owaa * (open[i] - 0.5);
    v += (_db(db) - 1) * b1.run(v);
    if (hollow != null) v = hollow.run(v);
    if (res != null) v += resG * res.run(v);
    if (piep != null) {
      final on = piepSec >= sec ? 1.0 : 1 - _smooth((t - piepSec) / 0.012);
      v += piepG * on * piep.run(v);
    }
    x[i] = sqBias == 0 ? v : v + sqBias * fade;
  }
  // ---- The square: only where the sound crosses zero is left of it. (Each
  // crossing is put where it falls between two samples, so the edges fold
  // nothing back.)
  final sq = Float64List(m);
  var was = 0.0;
  final s1 = ext ? p['s1']! : _square;
  if (s1 != _square) {
    // (A style's own first stage: a soft curve or a hard clip.)
    final g1 = _db(p['s1Db']!), dc1 = exp(-2 * pi * 7 / os);
    var px = 0.0, py = 0.0;
    for (var i = 0; i < m; i++) {
      final y = _shape(s1, g1 * x[i], 1.5, 1);
      py = y - px + dc1 * py;
      px = y;
      sq[i] = py;
    }
  }
  for (var i = 0; s1 == _square && i < m; i++) {
    final now = x[i] > 0 ? 1.0 : (x[i] < 0 ? -1.0 : was);
    sq[i] += now;
    if (i > 0 && now != was && was != 0) {
      final d = now - was;
      final frac = (x[i - 1] / (x[i - 1] - x[i])).clamp(0.0, 1.0);
      final u = 1 - frac; // from the crossing to this sample
      sq[i] += d * (u - u * u / 2 - 0.5);
      sq[i - 1] += d * (u * u / 2);
    }
    was = now;
  }
  // ---- The note held back the same way, into a soft curve; a last shelf,
  // into a soft clip.
  final note = _Bq.band(hz, 1.4, os);
  final noteDb = p['noteDb']!, noteOpen = p['noteOpen']!;
  final g2 = _db(p['s2Db']!), g3 = _db(p['s3Db']!);
  final shelf3Db = p['shelf3Db']!, shelf3Open = p['shelf3Open']!;
  final lp = _Bq.lowPass(p['lp']!, 0.707, os);
  final dc = exp(-2 * pi * 7 / os);
  var d1x = 0.0, d1y = 0.0, d2x = 0.0, d2y = 0.0, lo3 = 0.0;
  final b2 = ext && p['b2Db'] != 0
      ? _Bq.peak(p['b2Hz']!, p['b2Q']!, p['b2Db']!, os)
      : null;
  final b3 = ext && p['b3Db'] != 0
      ? _Bq.peak(p['b3Hz']!, p['b3Q']!, p['b3Db']!, os)
      : null;
  final fold = ext && p['s2'] == _fold;
  final foldK = p['foldK']!, foldMix = p['foldMix']!;
  final bits = ext ? p['crushBits']!.round() : 0;
  final crushStep = bits > 0 ? max(1, (os / p['crushHz']!).round()) : 1;
  final crushQ = bits > 0 ? pow(2, bits - 1).toDouble() : 1.0;
  final crushMix = p['crushMix']!;
  var held = 0.0;
  for (var i = 0; i < m; i++) {
    var v = sq[i];
    v += (_db(noteDb + noteOpen * open[i]) - 1) * note.run(v);
    if (b2 != null) v = b2.run(v);
    if (b3 != null) v = b3.run(v);
    final y = fold ? _shape(_fold, g2 * v, foldK, foldMix) : _tanhOf(g2 * v);
    d1y = y - d1x + dc * d1y;
    d1x = y;
    v = d1y;
    lo3 += shelfK * (v - lo3);
    v += (_db(shelf3Db + shelf3Open * open[i]) - 1) * lo3;
    final z = _tanhOf(g3 * v);
    d2y = z - d2x + dc * d2y;
    d2x = z;
    if (bits > 0) {
      if (i % crushStep == 0) held = (d2y * crushQ).roundToDouble() / crushQ;
      x[i] = lp.run(d2y + crushMix * (held - d2y));
    } else {
      x[i] = lp.run(d2y);
    }
  }
  return x;
}

/// The third engine's kick for [style] held on [hz] for [frames] frames:
/// P4's own kick, struck once and ringing on as one note (as a zaag kick
/// holds: no pump, no restart); null for an engine (or another kind of
/// kick) that holds none.
Float32List? holdV3(
  String style, {
  required double hz,
  required double beat,
  required int frames,
  int sr = 44100,
  KickSound3 sound = KickSound3.style,
  int rev = 0,
  int bank = 0,
}) => isFreshBank(style, bank) && rev >= kP42Rev && sound == KickSound3.style
    ? strikeFresh(
        bank,
        hz: hz,
        beat: beat,
        sec: frames / sr,
        sr: sr,
        held: true,
      )
    : rev == kP43Rev || rev == kP44Rev
    ? sound == KickSound3.style && isTekkStyle(style)
          ? strikeTekkBeat(
              hz: hz,
              beat: beat,
              sec: frames / sr,
              sr: sr,
              tone: tekkTone(style, bank),
              held: true,
            )
          // (P4.2's, for every other style.)
          : holdV3(
              style,
              hz: hz,
              beat: beat,
              frames: frames,
              sr: sr,
              sound: sound,
              rev: kP42Rev,
              bank: bank,
            )
    : rev == kP42Rev && sound == KickSound3.style && style == kHighStyle
    ? strikeHigh(
        HighTone.none,
        hz: hz,
        beat: beat,
        sec: frames / sr,
        sr: sr,
        synthDb: _highDb(bank),
      )
    : (rev == kP4Rev || rev == kP42Rev) && sound == KickSound3.style
    ? strikeP4(
        hz: hz,
        beat: beat,
        sec: frames / sr,
        sr: sr,
        shape: rev == kP42Rev ? _p4Shape(style, beat, bank) : null,
        held: true,
      )
    : null;

/// How much edge High zaag's kick of [bank] has against the middle one, dB:
/// as made, darker, brighter; a step-up adds some, and each take of a kick
/// is a little different.
double _highDb(int bank, {int take = 0, int stepUp = 0}) =>
    const [0.0, -3.0, 2.5][bank % 3] +
    const [0.0, 0.5, -0.5, 0.25][take % 4] +
    1.5 * stepUp;

P4Shape _p4Shape(String style, double beat, int bank) =>
    P4Shape.of(styleVoice(style, bpm: 60 / beat).settings(bank % 3));

/// A kick of the third engine on [hz], on a kick grid of [beat] seconds:
/// stereo interleaved, peak 0.89, as [synthStyleStrike] gives its own.
/// [style] names the style ([kick3Styles]); [sound] another kind of kick.
Float32List strikeV3(
  String style, {
  required double hz,
  required double beat,
  int sr = 44100,
  int bank = 0,
  KickSound3 sound = KickSound3.style,
  bool screech = false,
  int rev = 0,
  Map<String, double> edits = const {},
  KickFinish finish = KickFinish.classic,
  int take = 0,
  int stepUp = 0,
  KickVowel vowel = KickVowel.byStyle,
  bool early = false,
}) {
  if (isFreshBank(style, bank) && rev >= kP42Rev && sound == KickSound3.style) {
    return strikeFresh(
      bank,
      hz: hz,
      beat: beat,
      sec: beat * styleVoice(style, bpm: 60 / beat).ring,
      sr: sr,
      take: finish == KickFinish.classic ? 0 : take % kKickTakes,
      stepUp: stepUp,
    );
  }
  // P4.3: the tekk styles have a kick of their own, the others P4.2's.
  if (rev == kP43Rev || rev == kP44Rev) {
    if (sound == KickSound3.style && isTekkStyle(style)) {
      // (Made longer than the beat: the next hit cuts it, wherever it is.)
      return strikeTekkBeat(
        hz: hz,
        beat: beat,
        sec: beat * kTekkMostBeats,
        sr: sr,
        take: finish == KickFinish.classic ? 0 : take % kKickTakes,
        stepUp: stepUp,
        tone: tekkTone(style, bank),
        bassAt: early ? kTekkEarly * beat : null,
      );
    }
    rev = kP42Rev;
  }
  // P4 makes the style's own kick; the other kinds are Version 3.5's.
  if (rev == kP4Rev || rev == kP42Rev) {
    if (rev == kP42Rev && sound == KickSound3.style && style == kHighStyle) {
      return strikeHigh(
        HighTone.none,
        hz: hz,
        beat: beat,
        sec: beat * styleVoice(style, bpm: 60 / beat).ring,
        sr: sr,
        synthDb: _highDb(
          bank,
          take: finish == KickFinish.classic ? 0 : take % kKickTakes,
          stepUp: stepUp,
        ),
      );
    }
    if (sound == KickSound3.style) {
      return strikeP4(
        hz: hz,
        beat: beat,
        sec: beat * styleVoice(style, bpm: 60 / beat).ring,
        sr: sr,
        take: finish == KickFinish.classic ? 0 : take % kKickTakes,
        stepUp: stepUp,
        shape: rev == kP42Rev ? _p4Shape(style, beat, bank) : null,
      );
    }
    rev = 5;
  }
  final p = kick3Settings(
    style,
    bank: bank,
    sound: sound,
    screech: screech,
    rev: rev,
  );
  p
    ..addAll(
      kickFinishEdits(
        finish,
        style,
        sound: sound,
        bank: bank,
        take: take,
        settings: p,
        vowel: vowel,
      ),
    )
    ..addAll(edits);
  // The step-up (same note): the first bell 4 dB up and the second stage
  // (or the first, where there is no second) driven 5 dB harder; at 2 the
  // top 6 dB up as well.
  if (stepUp > 0) {
    p['b1Db'] = p['b1Db']! + 4;
    final stage = p['s2Db']! > 0 ? 's2Db' : 's1Db';
    p[stage] = p[stage]! + 5;
    if (stepUp > 1) p['liftDb'] = p['liftDb']! + 6;
  }
  if (!hz.isFinite || hz <= 0 || !beat.isFinite || beat <= 0 || sr < 22050) {
    throw ArgumentError('Invalid kick settings');
  }
  final voice = styleVoice(style, bpm: 60 / beat);
  final tail = p['tail']!;
  // As long as the style's kick rings in the second engine, so the planner
  // finds the same room after it.
  final ring = sound == KickSound3.reverse ? 1.0 : voice.ring;
  final sec = beat * ring, n = (sec * sr).round();
  final os = 4.0 * sr, m = 4 * n;
  final seed =
      style.codeUnits.fold(7, (a, c) => a * 31 + c) +
      97 * (bank % 3) +
      // (A take of its own only under a finish that has takes.)
      (finish == KickFinish.classic ? 0 : 1009 * (take % kKickTakes));

  // ---- The sources, at four times the rate.
  final phase = Float64List(m); // of the note
  var ph = 0.0;
  final end = kick3PitchEnd(p);
  for (var i = 0; i < m; i++) {
    phase[i] = ph;
    final t = i / os;
    ph += 2 * pi * (t < end ? _pitch(p, hz, t) : hz) / os;
  }
  // Grit: a slow random wobble on the phase (the same in both sides),
  // fading in after the punch, so the space between the harmonics fills a
  // little, as in a kick through real gear. (Unit RMS before [grit].)
  final grit = p['grit']!;
  if (grit > 0) {
    final wobble = _Noise(seed + 7);
    final k = 1 - exp(-2 * pi * p['gritLp']! / os);
    final unit = sqrt(3 * (2 - k) / k);
    var lo = 0.0;
    for (var i = 0; i < m; i++) {
      lo += k * (wobble.next() - lo);
      phase[i] += grit * unit * lo * _smooth((i / os - 0.02) / 0.03);
    }
  }
  // (The sources and the chain, once per side when the stack's voices
  // are spread: [spread] leans the two outer voices to one side.)
  final holdSec = sec * p['hold']!;
  // What the one chain of [KickEngine.v35] takes in beside its sine: the
  // style's vowel voice, or a comb on the note in a dense room.
  Float64List? extra;
  if (tail == _one && p['ext']! > 0 && p['src'] == _voice) {
    final v = synthStyleStrike(voice, hz: hz, beat: beat, sr: sr, bank: bank);
    final mono = Float64List(n);
    for (var i = 0; i < n && 2 * i + 1 < v.length; i++) {
      mono[i] = 0.5 * (v[2 * i] + v[2 * i + 1]) / 0.89;
    }
    extra = _up2(_up2(mono));
  } else if (tail == _one && p['ext']! > 0 && p['src'] == _rumble) {
    final dry = Float64List(m);
    for (var i = 0; i < m; i++) {
      final t = i / os;
      dry[i] = sin(phase[i]) * exp(-t / 0.012) * _smooth(t / 0.0003);
    }
    final d = max(1, (os / (4 * hz)).round());
    final comb = Float64List(m);
    for (var i = 0; i < m; i++) {
      comb[i] = dry[i] + (i >= d ? 0.5 * comb[i - d] : 0);
    }
    extra = _room(comb, os, 0.9);
    var top = 1e-9;
    for (final v in extra) {
      top = max(top, v.abs());
    }
    for (var i = 0; i < m; i++) {
      extra[i] = 0.8 * extra[i] / top;
    }
  }
  Float64List build(double spread) {
    final x = Float64List(m);
    final body = p['body']!, lvl = p['tailLvl']!, swell = p['swell']!;
    double tailIn(double t) => swell > 0
        ? 0.15 + 0.85 * _smooth(t / (swell * holdSec))
        : _smooth(t / 0.015);
    if (tail == _one) {
      return _down2(
        _down2(
          _oneChain(
            p,
            phase,
            hz,
            os,
            holdSec,
            spread,
            beat: beat,
            sec: sec,
            extra: extra,
          ),
        ),
      );
    }
    if (tail == _voice) {
      // The vowel voice's own strike, its two sides as one.
      final v = synthStyleStrike(voice, hz: hz, beat: beat, sr: sr, bank: bank);
      final mono = Float64List(n);
      for (var i = 0; i < n && 2 * i + 1 < v.length; i++) {
        mono[i] = 0.5 * (v[2 * i] + v[2 * i + 1]) / 0.89;
      }
      final up = _up2(_up2(mono));
      for (var i = 0; i < m && i < up.length; i++) {
        x[i] = up[i];
      }
    } else if (tail == _rumble) {
      // A short punch into a comb on the note and a dense room.
      final dry = Float64List(m);
      for (var i = 0; i < m; i++) {
        final t = i / os;
        dry[i] = sin(phase[i]) * exp(-t / 0.012) * _smooth(t / 0.0003);
      }
      final d = max(1, (os / (4 * hz)).round());
      final comb = Float64List(m);
      for (var i = 0; i < m; i++) {
        comb[i] = dry[i] + (i >= d ? 0.5 * comb[i - d] : 0);
      }
      final wet = _room(comb, os, 0.9);
      var peak = 1e-9;
      for (final v in wet) {
        peak = max(peak, v.abs());
      }
      for (var i = 0; i < m; i++) {
        x[i] = dry[i] + 0.8 * wet[i] / peak;
      }
    } else {
      // A slice of noise looped at the note: its length is the pitch, what
      // is in it the timbre.
      const table = 2048;
      final grain = Float64List(table + 1);
      if (tail == _grain) {
        final noise = _Noise(seed);
        var lp = 0.0, mean = 0.0;
        for (var i = 0; i < table; i++) {
          lp += 0.2 * (noise.next() - lp);
          grain[i] = lp;
          mean += lp / table;
        }
        // (The seam: the last 2 % fades into the start.)
        const seam = 40;
        for (var i = 0; i < seam; i++) {
          final w = i / seam;
          grain[table - seam + i] =
              (1 - w) * grain[table - seam + i] + w * grain[i];
        }
        var peak = 1e-9;
        for (var i = 0; i < table; i++) {
          grain[i] -= mean;
          peak = max(peak, grain[i].abs());
        }
        for (var i = 0; i < table; i++) {
          grain[i] /= peak;
        }
        grain[table] = grain[0];
      }
      final cents = p['detune']!;
      final det = [1.0, pow(2, cents / 1200), pow(2, -cents / 1200)];
      final rlp = p['resLp']! > 0
          ? _Bq.lowPass(p['resLp']!, p['resLpQ']!, os)
          : null;
      for (var i = 0; i < m; i++) {
        final t = i / os, f = phase[i];
        final after = _smooth(t / max(0.001, end));
        final punch = sin(f) * (1 - (1 - body) * after);
        double src;
        if (tail == _sine) {
          // A sine with some triangle in it.
          src = asin(sin(f).clamp(-1.0, 1.0)) * 2 / pi;
        } else if (tail == _grain) {
          final c = f / (2 * pi), at = (c - c.floor()) * table;
          final a = at.floor();
          src = grain[a] + (at - a) * (grain[a + 1] - grain[a]);
        } else {
          // A saw an octave above the note without its fundamental (three
          // voices, the outer two a few cents off), and a saw on the note
          // an octave under it.
          var a = 0.0;
          for (var v = 0; v < 3; v++) {
            final r = det[v];
            final w = v == 0 ? 1.0 : (v == 1 ? 1 + spread : 1 - spread);
            final c = 2 * f * r / (2 * pi), s = 2 * (c - (c + 0.5).floor());
            a += w * (s - 0.6366 * sin(2 * f * r)) / 3;
          }
          final c = f / (2 * pi), b = 2 * (c - (c + 0.5).floor());
          src = 0.6 * a + 0.4 * (b - 0.6366 * sin(f));
        }
        if (rlp != null) src = rlp.run(src);
        x[i] = punch + lvl * tailIn(t) * src;
      }
    }

    // ---- The chain.
    final lowCut = _Bq.highPass(p['lowCut']!, 0.707, os);
    final b1 = _Bq.band(p['b1Hz']!, p['b1Q']!, os);
    final hollow = _Bq.peak(p['hollowHz']!, 1.4, p['hollowDb']!, os);
    final b2 = _Bq.peak(p['b2Hz']!, p['b2Q']!, p['b2Db']!, os);
    final b3 = p['b3Db'] != 0
        ? _Bq.peak(p['b3Hz']!, p['b3Q']!, p['b3Db']!, os)
        : null;
    final res = p['resMul']! > 0
        ? _Bq.band(p['resMul']! * hz, p['resQ']!, os)
        : null;
    // (The harmonic of the note nearest 2 kHz: a beep that holds, in key.)
    final piep = p['piepDb']! > 0
        ? _Bq.band(max(1, (2000 / hz).round()) * hz, 12, os)
        : null;
    final notch = p['notchDb'] != 0
        ? _Bq.peak(p['notchHz']!, 3, p['notchDb']!, os)
        : null;
    final lp = _Bq.lowPass(p['lp']!, 0.707, os);
    final dc = exp(-2 * pi * 7 / os);
    final s1 = p['s1']!, s2 = p['s2']!;
    final g1 = _db(p['s1Db']!), g2 = _db(p['s2Db']!);
    final foldK = p['foldK']!, foldMix = p['foldMix']!;
    final b1Db = p['b1Db']!, b1Punch = p['b1Punch']!;
    final punchSec = p['b1PunchMs']! / 1000;
    final chops = p['chops']!.round(), chopDb = p['chopDb']!, owaa = p['owaa']!;
    final resG = _db(p['resDb']!) - 1, piepG = _db(p['piepDb']!) - 1;
    final piepSec = p['piepMs']! / 1000;
    final bits = p['crushBits']!.round();
    final crushStep = bits > 0 ? max(1, (os / p['crushHz']!).round()) : 1;
    final crushQ = bits > 0 ? pow(2, bits - 1).toDouble() : 1.0;
    final crushMix = p['crushMix']!;
    var d1x = 0.0, d1y = 0.0, d2x = 0.0, d2y = 0.0, held = 0.0;
    for (var i = 0; i < m; i++) {
      final t = i / os;
      var v = lowCut.run(x[i]);
      // The first bell: its gain moves (harder at the hit, again on every
      // chop, and over the beat), its frequency never does.
      var db = b1Db + b1Punch * exp(-t / punchSec);
      if (chops > 0) {
        final u = t / (beat / chops);
        db +=
            chopDb * exp(-(u - u.floor()) * (beat / chops) / 0.03) - chopDb / 3;
      }
      if (owaa != 0) db += owaa * 0.5 * (1 - cos(2 * pi * t / beat)) - owaa / 2;
      final band = b1.run(v);
      v += (_db(db) - 1) * band;
      v = hollow.run(v);
      if (res != null) v += resG * res.run(v);
      if (piep != null) {
        final on = piepSec >= sec ? 1.0 : 1 - _smooth((t - piepSec) / 0.012);
        v += piepG * on * piep.run(v);
      }
      if (s1 != _off) {
        final y = _shape(s1, g1 * v, foldK, foldMix);
        d1y = y - d1x + dc * d1y;
        d1x = y;
        v = d1y;
      }
      v = b2.run(v);
      if (b3 != null) v = b3.run(v);
      if (s2 != _off) {
        final y = _shape(s2, g2 * v, foldK, foldMix);
        d2y = y - d2x + dc * d2y;
        d2x = y;
        v = d2y;
      }
      if (bits > 0) {
        if (i % crushStep == 0) held = (v * crushQ).roundToDouble() / crushQ;
        v += crushMix * (held - v);
      }
      if (notch != null) v = notch.run(v);
      x[i] = lp.run(v);
    }

    // ---- Down to the rate, and what joins after the chain.
    return _down2(_down2(x));
  }

  final spread = tail == _stack || tail == _one ? p['spread']! : 0.0;
  final wide = spread > 0;
  final left = build(spread);
  final right = wide ? build(-spread) : left;
  final y = Float64List(n), side = Float64List(n);
  for (var i = 0; i < n; i++) {
    y[i] = 0.5 * (left[i] + right[i]);
    side[i] = 0.5 * (left[i] - right[i]);
  }
  // (A bell for the body and a shelf for the top, the same on the sides.)
  void tone(Float64List v) {
    if (p['bodyDb'] != 0) {
      _Bq.peak(
        p['bodyHz']!,
        p['bodyQ']!,
        p['bodyDb']!,
        sr.toDouble(),
      ).filter(v);
    }
    for (final (hzKey, dbKey) in const [
      ('tiltHz', 'tiltDb'),
      ('liftHz', 'liftDb'),
    ]) {
      if (p[dbKey] == 0) continue;
      final k = 1 - exp(-2 * pi * p[hzKey]! / sr), g = _db(p[dbKey]!) - 1;
      var lo = 0.0;
      for (var i = 0; i < v.length; i++) {
        lo += k * (v[i] - lo);
        v[i] += g * (v[i] - lo);
      }
    }
  }

  // The chain leaves the note itself to the sub (the vowel voice keeps
  // its own low end).
  if (tail != _voice && tail != _one) {
    _Bq.highPass(1.5 * hz, 0.707, sr.toDouble()).filter(y);
  }
  if (p['scoopDb'] != 0) {
    _Bq.peak(p['scoopHz']!, 1.2, p['scoopDb']!, sr.toDouble()).filter(y);
  }
  if (p['subTrimDb'] != 0) {
    final k = 1 - exp(-2 * pi * 90 / sr), g = _db(p['subTrimDb']!) - 1;
    var lo = 0.0;
    for (var i = 0; i < n; i++) {
      lo += k * (y[i] - lo);
      y[i] += g * lo;
    }
  }
  tone(y);
  if (p['room']! > 0) {
    // A short room on the top band only.
    final top = Float64List.fromList(y);
    _Bq.highPass(p['roomHz']!, 0.707, sr.toDouble()).filter(top);
    final wet = _room(top, sr.toDouble(), 0.25);
    for (var i = 0; i < n; i++) {
      y[i] += p['room']! * wet[i];
    }
  }
  var peak = 1e-9;
  for (var i = 0; i < n; i++) {
    peak = max(peak, y[i].abs());
  }
  for (var i = 0; i < n; i++) {
    y[i] /= peak;
  }
  if (wide) {
    // The sides: what the two differ in, above the low end only.
    final cut = p['sideHz']!;
    _Bq.highPass(cut, 0.707, sr.toDouble()).filter(side);
    _Bq.highPass(cut, 0.707, sr.toDouble()).filter(side);
    tone(side);
    for (var i = 0; i < n; i++) {
      side[i] /= peak;
    }
  }
  if (p['screech']! > 0) {
    // The note four octaves up, in a band and clipped, under the kick.
    final a = _Bq.band(min(3200.0, 16 * hz), 1.2, sr.toDouble());
    final b = _Bq.lowPass(4000, 0.707, sr.toDouble());
    final c = _Bq.highPass(1000, 0.707, sr.toDouble());
    for (var i = 0; i < n; i++) {
      final f = 16 * phase[4 * i];
      final saw = sin(f) + sin(2 * f) / 2 + sin(3 * f) / 3;
      final s = (6 * a.run(saw)).clamp(-1.0, 1.0);
      y[i] += _db(-10) * c.run(b.run(s)) * _smooth(i / sr / 0.03);
    }
  }
  _ott(y, sr.toDouble(), p['ott']!);

  // The sub: a clean sine on the note, in step with the punch, coming in
  // as the punch lands.
  final sub = Float64List(n);
  final sweep = p['subSweep']! > 0;
  final subIn = sweep ? p['subIn']! / 1000 : max(end, p['subIn']! / 1000);
  for (var i = 0; i < n; i++) {
    sub[i] = sin(phase[4 * i]) * _smooth((i / sr) / subIn);
  }
  // (From the first millisecond: the punch's own sine as it is until it
  // lands, then over 10 ms the low-passed one.)
  final plain = sweep ? Float64List.fromList(sub) : null;
  _Bq.lowPass(p['subLp']!, 0.707, sr.toDouble()).filter(sub);
  _Bq.lowPass(p['subLp']!, 0.707, sr.toDouble()).filter(sub);
  if (plain != null) {
    for (var i = 0; i < n; i++) {
      final w = _smooth((i / sr - end) / 0.010);
      sub[i] = (1 - w) * plain[i] + w * sub[i];
    }
  }
  if (p['subSat']! > 0) {
    // Into a soft curve, off centre: even and odd harmonics on the sub's
    // own note. What the curve adds at 0 Hz goes out again.
    final k = p['subSat']!, bias = p['subBias']!;
    final zero = _tanhOf(k * bias), full = _tanhOf(k);
    final a = exp(-2 * pi * 20 / sr);
    var was = 0.0, out = 0.0;
    for (var i = 0; i < n; i++) {
      final v = (_tanhOf(k * (sub[i] + bias)) - zero) / full;
      out = a * (out + v - was);
      was = v;
      sub[i] = out;
    }
  }
  // (In the one chain the sub is in the sound already.)
  final subG = tail == _one ? 0.0 : _db(p['subDb']! - p['subDuck']!);

  // The click: a burst of noise in its band, kept clean.
  final click = Float64List(n);
  final noise = _Noise(seed + 1);
  final clickSec = p['clickMs']! / 1000;
  final clickN = min(n, (6 * clickSec * sr).round());
  for (var i = 0; i < clickN; i++) {
    click[i] = noise.next() * exp(-(i / sr) / clickSec);
  }
  _Bq.highPass(p['clickLo']!, 0.707, sr.toDouble()).filter(click);
  _Bq.lowPass(p['clickHi']!, 0.707, sr.toDouble()).filter(click);
  final clickG = _db(p['clickDb']!) * 2;

  // ---- The shape over the kick, and out.
  final rel = max(p['relMs']! / 1000, 1 / hz); // a period of the note or more
  final pocket = p['pocket']!, decay = p['decayDb']!;
  final stop = min(sec, holdSec + rel);
  final mid = Float64List(n);
  for (var i = 0; i < n; i++) {
    final t = i / sr, u = t / beat;
    final dip = _smooth((u - 0.075) / 0.13) * (1 - _smooth((u - 0.32) / 0.19));
    final env =
        _smooth(t / 0.0003) *
        (1 - pocket * dip) *
        _db(decay * min(1.0, t / holdSec)) *
        (1 - _smooth((t - (stop - rel)) / rel));
    mid[i] = (y[i] + subG * sub[i]) * env + clickG * click[i];
    side[i] *= env;
  }
  if (p['reverse']! > 0) _reverseBass(mid, beat, sr, hz);
  _Bq.highPass(12, 0.707, sr.toDouble()).filter(mid);
  // The sides: only above the low end, and only a little.
  final width = p['width']!;
  if (width > 0 && !wide) {
    final d = max(1, (0.0006 * sr).round());
    for (var i = d; i < n; i++) {
      side[i] = width * (mid[i] - mid[i - d]);
    }
    final cut = max(p['sideHz']!, p['monoHz']!);
    _Bq.highPass(cut, 0.707, sr.toDouble()).filter(side);
    _Bq.highPass(cut, 0.707, sr.toDouble()).filter(side);
  }
  final midWidth = p['midWidth']!;
  if (midWidth > 0) {
    final d = max(1, (0.0006 * sr).round());
    final more = Float64List(n);
    for (var i = d; i < n; i++) {
      more[i] = midWidth * (mid[i] - mid[i - d]);
    }
    final cut = max(p['sideHz']!, p['monoHz']!);
    _Bq.highPass(cut, 0.707, sr.toDouble()).filter(more);
    _Bq.highPass(cut, 0.707, sr.toDouble()).filter(more);
    for (var i = 0; i < n; i++) {
      side[i] += more[i];
    }
  }
  if (p['clipDb']! > 0) {
    // At full level, then that much into the clip.
    var most = 1e-9;
    for (var i = 0; i < n; i++) {
      most = max(most, mid[i].abs());
    }
    final drive = _db(p['clipDb']!) / most;
    for (var i = 0; i < n; i++) {
      mid[i] *= drive;
      side[i] *= drive;
    }
  }
  final out = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    // A soft clip against full scale, without drive.
    final a = mid[i].abs();
    final c = a <= 0.8 ? a : 0.8 + 0.2 * _tanhOf((a - 0.8) / 0.2);
    mid[i] = mid[i].sign * c;
  }
  // The open vowel's EQ (see [KickVowel]), after every clip so it stays.
  for (final (hzKey, q, dbKey) in const [
    ('aaLoHz', 1.0, 'aaLoDb'),
    ('aaHz', 1.4, 'aaDb'),
  ]) {
    if (p[dbKey] != 0) {
      _Bq.peak(p[hzKey]!, q, p[dbKey]!, sr.toDouble()).filter(mid);
    }
  }
  var top = 1e-9;
  for (var i = 0; i < n; i++) {
    top = max(top, max((mid[i] + side[i]).abs(), (mid[i] - side[i]).abs()));
  }
  final g = 0.89 / top;
  for (var i = 0; i < n; i++) {
    out[2 * i] = (mid[i] + side[i]) * g;
    out[2 * i + 1] = (mid[i] - side[i]) * g;
  }
  if (n > 0) out[2 * n - 2] = out[2 * n - 1] = 0;
  return out;
}

/// The reverse bass: the kick stops at the half beat, and its own tail,
/// turned around, swells up to just before the next kick.
void _reverseBass(Float64List x, double beat, int sr, double hz) {
  final half = (0.5 * beat * sr).round();
  if (x.length < 2 * half || half < 64) return;
  final fade = max(1, (sr / hz).round());
  final from = (0.12 * beat * sr).round();
  final len = half - (0.012 * sr).round();
  final rev = Float64List(len);
  for (var i = 0; i < len; i++) {
    final src = from + (len - 1 - i);
    rev[i] = src < half ? x[src] : 0;
  }
  _Bq.highPass(100, 0.707, sr.toDouble()).filter(rev);
  for (var i = 0; i < x.length; i++) {
    if (i >= half - fade) {
      x[i] *= 1 - _smooth((i - (half - fade)) / fade);
    }
  }
  for (var i = 0; i < len && half + i < x.length; i++) {
    final u = i / len;
    final env = u * u * (1 - _smooth((i - (len - 64)) / 64));
    x[half + i] += _tanhOf(4 * rev[i]) * 0.8 * env;
  }
}
