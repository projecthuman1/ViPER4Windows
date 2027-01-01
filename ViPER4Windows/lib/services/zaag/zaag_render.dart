// Zaagify: turns a song into an uptempo edit with zaag kicks.
//
// Plan: choose the tempo, decide where kicks go (loud parts, with a kick
// roll and a short stop before every drop), tune the kick to the song's key.
// Render: high-pass the song under the kicks, duck it after every kick
// (sidechain), lay the kicks on the beat grid and master it.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart'
    show baseOfBank;
import 'package:viper4windows/services/zaag/zaag_design_pack.dart';
import 'package:viper4windows/services/zaag/zaag_design_registry.dart';
import 'package:viper4windows/services/zaag/zaag_dj.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart'
    show
        KickBend,
        KickCut,
        KickFlavor,
        KickLen,
        KickMixRule,
        KickStep,
        SongFacts,
        kTicksPerBar,
        kUsualDuck;
import 'package:viper4windows/services/zaag/zaag_even_song.dart';
import 'package:viper4windows/services/zaag/zaag_extra_moves.dart';
import 'package:viper4windows/services/zaag/zaag_figures.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_hold_mix.dart';
import 'package:viper4windows/services/zaag/zaag_limits.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_pedal.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_key.dart'
    show majorSteps, minorSteps;
import 'package:viper4windows/services/zaag/zaag_kick_tekk.dart';
import 'zaag_kick_fresh.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_kick_voice.dart';
import 'package:viper4windows/services/zaag/zaag_ride.dart';
import 'package:viper4windows/services/zaag/zaag_thinker.dart';
import 'package:viper4windows/services/zaag/zaag_tune.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_recut.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_song_room.dart';
import 'package:viper4windows/services/zaag/zaag_tape.dart';
import 'package:viper4windows/services/zaag/zaag_track_mix.dart' show GainCurve;
import 'package:viper4windows/services/zaag/zaag_voice.dart';
// --- Sound FX (zaag_sfx) ---
import 'package:viper4windows/services/zaag/zaag_sfx_mix.dart';

// --- end Sound FX ---

enum KickAmount {
  drops('Drops only'),
  auto('Auto'),
  whole('Whole song');

  final String label;
  const KickAmount(this.label);
}

enum TempoFeel {
  auto('Auto'),
  full('Full speed'),
  half('Half-time'),
  keep('Keep song speed'),
  faster('Speed it up');

  final String label;
  const TempoFeel(this.label);

  String get help => switch (this) {
    TempoFeel.auto =>
      'Full speed or half-time, whichever changes the song least.',
    TempoFeel.full =>
      'The song changes speed to the kick tempo (one kick beat per song beat).',
    TempoFeel.half =>
      'The song plays at half the kick tempo (two kicks per beat), so vocals stay closer to normal speed.',
    TempoFeel.keep =>
      'The song keeps its speed; kicks go on every beat or half beat.',
    TempoFeel.faster =>
      'The song gets a lot faster, to keep up with hard kicks: up to about '
          'one and a half times. It keeps its pitch, so the kicks stay deep.',
  };
}

enum KickVariety {
  one('Same kick all song'),
  perDrop('New kick each drop'),
  perPhrase('Switch kicks every 8 bars');

  final String label;
  const KickVariety(this.label);
}

enum Fills {
  off('Off (straight kicks)'),
  some('Some (end of every 8 bars)'),
  lots('Lots (every 4 bars)'),

  /// The Latin chops program: a chop bar every 4th bar and beat-4 rolls,
  /// pickups and stutters between (see [latinBarPlan]). It replaces the
  /// fills and the stops inside the part.
  phrase('Latin chops (every 4th bar, beat-4 rolls)');

  final String label;
  const Fills(this.label);
}

/// Where the kicks fall inside one bar of kick beats, in 16ths (0-15).
enum KickPattern {
  straight('Straight (every beat)', [0, 4, 8, 12]),
  halfTime('Half-time (beats 1 and 3, slower kicks)', [0, 8]),
  dembow('Dembow (3-3-2 reggaeton bounce, zaagahton)', [0, 3, 6, 8, 11, 14]),
  bounce('Hip-hop bounce (1, and-of-2, and-of-3)', [0, 6, 10]),
  gallop('Double kick at the end of each bar (uptempo / frenchcore)', [
    0,
    4,
    8,
    12,
    14,
  ]),
  roll('Rolling 16ths (terror: every 16th, two notes per beat)', [
    0,
    1,
    2,
    3,
    4,
    5,
    6,
    7,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15,
  ]),
  tekk(
    'Hardtekk (every beat, with doubles and runs over four bars)',
    [0, 4, 8, 12],
    [
      [0, 4, 8, 10, 12],
      [0, 4, 6, 8, 9, 10, 12],
      [0, 4, 8, 10, 12],
      [0, 4, 6, 8, 10, 11, 12],
    ],
  ),
  tekkBounce(
    'Tekk bounce (every beat, with off-beat doubles over four bars)',
    [0, 4, 8, 12],
    [
      [0, 4, 6, 8, 12, 14],
      [0, 4, 6, 8, 10, 11, 12],
      [0, 4, 6, 8, 12, 14],
      [0, 3, 4, 8, 10, 11, 12],
    ],
  );

  final String label;

  /// The 16ths of a kick bar (of a groove over four bars: the beats, which
  /// every bar of it has).
  final List<int> sixteenths;

  /// The four kick bars of a groove that takes four, else null. Every beat
  /// has a kick; where there is none on the half beat, the kick before it
  /// plays its bass there (see [strikeTekkBeat]). These grooves are the
  /// drop: they play at full level on one note, with fills of their own
  /// ([tekkFill]) and none of the replies, riffs and rests of the others.
  final List<List<int>>? cells;
  const KickPattern(this.label, this.sixteenths, [this.cells]);

  bool get fourBars => cells != null;

  /// The 16ths of kick bar [kickBar], counted from the part's start.
  List<int> inBar(int kickBar) => cells?[kickBar % 4] ?? sixteenths;
}

/// The last kick bar of a phrase on a [KickPattern.fourBars] groove, in
/// 16ths: more of the same doubles and runs, into the next bar's 1. [big]:
/// the busier ones, every other phrase; [n]: which of them (any number).
List<int> tekkFill(int n, {required bool big}) => (big
    ? const [
        [0, 4, 6, 8, 10, 12, 13, 14, 15],
        [0, 4, 8, 9, 10, 12, 13, 14, 15],
        [0, 4, 6, 8, 10, 11, 12, 14, 15],
      ]
    : const [
        [0, 4, 6, 8, 10, 11, 12, 14],
        [0, 4, 8, 10, 12, 13, 14],
        [0, 4, 6, 8, 9, 10, 12, 14],
      ])[n % 3];

/// How strictly the kicks follow the beat. Every groove plays the first bar
/// of each phrase, phrase ends (fills) and a part's last bar plain.
enum Groove {
  onBeat('On the beat (1 to 1)'),
  syncopated('Syncopated (off-beat kicks, back on the 1 every bar)'),
  broken('Broken (a new rhythm each phrase, like a breakbeat)'),
  threeOverFour('3 over 4 (kicks in threes across 2 bars, then home)');

  final String label;
  const Groove(this.label);
}

/// Kick beats against song beats.
enum TempoRatio {
  classic('One or two kicks per song beat'),
  related('Also 3 kicks per 2 song beats when the song can keep its speed'),
  triplet('Always 3 kicks per 2 song beats');

  final String label;
  const TempoRatio(this.label);
}

/// The build into one drop (editor, per part). auto = the planner decides.
enum BuildStyle {
  auto('Auto'),
  none('No build'),
  short('Short roll (2 bars)'),
  roll('Roll'),
  long('Long roll'),
  climb('Climbing notes'),
  halfTime('Half-time build'),
  dive('Dive (falling kicks)'),

  /// Only the last kick beat: five rising 16ths straight into the drop
  /// (no gap), the song's bass cut from beat 1.75 of the bar before.
  beatRoll('1-beat roll'),

  /// A short kick on the 1 of the bar before the drop, then the song with
  /// its bass cut and a low swell over the last beat (no roll, no gap).
  bassCut('Bass cut, no roll'),

  /// A bar of quiet 16th kicks, then a bar with a kick on the 1 and
  /// nothing under 300 Hz, then the drop (no gap).
  rollCut('Roll, then a bass-cut bar');

  final String label;
  const BuildStyle(this.label);

  /// The short builds that lead straight into the drop with the song's
  /// bass cut (no silence gap of their own).
  bool get cutsBass =>
      this == BuildStyle.beatRoll ||
      this == BuildStyle.bassCut ||
      this == BuildStyle.rollCut;
}

/// The song's bass cut before a drop and at a drop's end: a high-pass
/// step (not a ramp), Hz.
const kBassCutHz = 200.0;

/// The deeper cut of a bass-cut bar (nothing low left), Hz.
const kCutBarHz = 300.0;

/// Bars with bar clarity under this (in a song whose bassClarity is in
/// (0, this)) play only root / fifth / octave passing notes.
const looseBassThreshold = 0.35;

/// A bar's chord root counts as sure from this [Analysis.barRootConf] on.
const rootSureMin = rootSureLevel;

/// In a song whose key the analysis trusts (A440, the key not unsure), a
/// chord root outside the bar's key plays from this sureness on (a
/// borrowed bVII keeps its root, as it always did); under it, or in other
/// songs under 0.6, it needs its bass (see [safeNote]). A drums-only bar
/// that reads a stray root just over [rootSureMin] still gets a safe note.
const rootKeepMin = 0.4;

/// A bar's key counts as sure from this [Analysis.barKeyConf] on.
const keySureMin = 0.3;

/// The bass's unclear-bar rule ([looseBassThreshold]): in a song whose bass
/// is unclear overall, a bar without a clear bass note.
bool looseBassBar(Analysis a, int bar) =>
    a.bassClarity > 0 &&
    a.bassClarity < looseBassThreshold &&
    a.barBassClarity.isNotEmpty &&
    a.barBassClarity[bar.clamp(0, a.barBassClarity.length - 1)] <
        looseBassThreshold;

/// Where the analysis is unsure of [bar]'s notes: a loose bass (see
/// [looseBassBar]), a chord root under [rootSureMin] or a key under
/// [keySureMin]. Fills there keep to root, fifth and octave. Analyses
/// without these measures (older results) only have the loose bass.
bool unsureBar(Analysis a, int bar) {
  if (looseBassBar(a, bar)) return true;
  final rc = a.barRootConf, kc = a.barKeyConf;
  if (rc.isNotEmpty && rc[bar.clamp(0, rc.length - 1)] < rootSureMin) {
    return true;
  }
  return kc.isNotEmpty && kc[bar.clamp(0, kc.length - 1)] < keySureMin;
}

/// A kick note against the song's bass: a semitone, a whole step or a
/// tritone either way rubs (two low notes a whole step apart beat as
/// hard as a semitone does high up).
bool _bassRubs(int a, int b) =>
    const {1, 2, 6, 10, 11}.contains(((a - b) % 12 + 12) % 12);

/// Share of a bar's bass frames on one note under which the bass counts
/// as not steady, and a chord root needs the bar's chroma behind it (see
/// [safeNote]).
const rootChromaBass = 0.3;

/// The note (pitch class) the kicks play in [bar], by the safe-note
/// ladder (see [safeNote]).
int safeRoot(Analysis a, int bar, {bool Function(int from, int to)? split}) =>
    safeNote(a, bar, split: split).pc;

/// How far off the note grid (cents) a bar's half-steady bass reading may
/// sit and still count as a note in [safeNote], when the bar's chroma
/// leads with its own bass note (another one): further, it is the median
/// of a line alternating two notes.
const kBassBetweenCents = 25.0;

/// The note (pitch class) the kicks play in [bar], by the safe-note
/// ladder: the chord root when it is sure (at least [rootSureMin]) and in
/// the bar's key, or on its stable bass, or very sure (0.6), or from
/// [rootKeepMin] in a song whose key the analysis trusts (an A440 song
/// whose key is not unsure, in a bar whose key is sure: a borrowed bVII
/// plays its root, as it always did); in a bar without a steady bass
/// (under [rootChromaBass]) only when the bar's chroma backs it (one of
/// its [Analysis.barTopPcs], none of the stronger ones a semitone off
/// it). Else the stable bass note; else what the song's chord loop plays there
/// (see [loopRoot]); else the bar's strongest note when its
/// bass notes ([Analysis.barBassPc]) name it too; else a half-steady bass
/// in the key (not one read between two notes, see [kBassBetweenCents]);
/// else the last sure root up to 2 bars back (not across a [split], where
/// the planner's sections change) when it fits this bar (one of its top
/// pitch classes, in its key and not rubbing against a half-steady bass);
/// else the bar key's tonic, or its fifth (else third) when the tonic
/// rubs (see [_bassRubs]: a semitone, whole step or tritone) against the
/// bar's bass. Analyses without root sureness (older results) play the
/// chord root, as they always did; without top pitch classes, roots are
/// taken as read.
///
/// [backed]: the note was measured in this bar (its sure chord root, or
/// its stable or half-steady bass), not carried over or guessed (a held
/// root, the tonic or its fifth).
({int pc, bool backed}) safeNote(
  Analysis a,
  int bar, {
  bool Function(int from, int to)? split,
}) {
  final roots = a.barRoots;
  if (roots.isEmpty) return (pc: a.key.root, backed: false);
  final b = bar.clamp(0, roots.length - 1);
  if (a.barRootConf.isEmpty) return (pc: roots[b], backed: true);
  final trusted = a.tuningCents == 0 && !a.keyUnsure;
  // Whether bar [i]'s chroma backs [pc]: one of its top pitch classes,
  // and none stronger a semitone off it (true when not measured).
  bool heard(int i, int pc) {
    final tops = a.barTopPcs;
    if (tops.isEmpty) return true;
    final t = tops[i.clamp(0, tops.length - 1)];
    if (t.isEmpty) return true;
    final at = t.indexOf(pc);
    if (at < 0) return false;
    for (var j = 0; j < at; j++) {
      if (const {1, 11}.contains(((t[j] - pc) % 12 + 12) % 12)) return false;
    }
    return true;
  }

  // Whether bar [i] plays the third and the fifth over [pc].
  bool chordOf(int i, int pc) {
    if (a.barTopPcs.isEmpty) return false;
    final t = a.barTopPcs[i.clamp(0, a.barTopPcs.length - 1)].take(4).toSet();
    return t.contains((pc + 7) % 12) &&
        (t.contains((pc + 3) % 12) || t.contains((pc + 4) % 12));
  }

  // Whether its bass, steady or not, lies on [pc].
  bool lies(int i, int pc) {
    if (i >= a.barBassHz.length || a.barBassHz[i] <= 0) return false;
    final midi =
        12 * math.log(a.barBassHz[i] / 440) / math.ln2 +
        69 -
        a.tuningCents / 100;
    return (midi - midi.round()).abs() <= 0.3 && (midi.round() - pc) % 12 == 0;
  }

  bool keyHas(int i, int pc) {
    final k = a.keyAt(i);
    return (k.minor ? minorSteps : majorSteps).contains(
      ((pc - k.root) % 12 + 12) % 12,
    );
  }

  bool sure(int i) {
    final conf = a.barRootConf[i.clamp(0, a.barRootConf.length - 1)];
    if (conf < rootSureMin) return false;
    // Without a steady bass the chroma root is a guess at the chord: the
    // bar has to play it.
    if (a.stableBassPc(i, stable: rootChromaBass) == null &&
        !heard(i, roots[i]) &&
        !(a.closer &&
            conf >= 0.9 &&
            (chordOf(i, roots[i]) || lies(i, roots[i])))) {
      return false;
    }
    // A note outside the key that the bass doesn't hold here has to be one
    // the song's bass holds somewhere: drums alone read as any chord.
    if (a.stableBassPc(i) != roots[i] &&
        !keyHas(i, roots[i]) &&
        a.barBassHz.isNotEmpty &&
        !bassNotes(a).contains(roots[i])) {
      return false;
    }
    if (conf >= 0.6 || a.stableBassPc(i) == roots[i]) return true;
    final kc = a.barKeyConf;
    if (trusted &&
        conf >= rootKeepMin &&
        (kc.isEmpty || kc[i.clamp(0, kc.length - 1)] >= keySureMin)) {
      return true;
    }
    final k = a.keyAt(i);
    final steps = k.minor ? minorSteps : majorSteps;
    return steps.contains(((roots[i] - k.root) % 12 + 12) % 12);
  }

  if (sure(b)) return (pc: roots[b], backed: true);
  final bass = a.stableBassPc(b);
  if (bass != null) return (pc: bass, backed: true);
  // The song's chord loop, where it plays the same root in this place of
  // the loop around this bar: better than any guess from the bar alone.
  final looped = loopRoot(a, b, sure);
  if (looped != null && keyHas(b, looped)) {
    final rub = a.stableBassPc(b, stable: 0.4);
    if (rub == null || !_bassRubs(looped, rub)) {
      return (pc: looped, backed: false);
    }
  }
  final k = a.keyAt(b);
  bool inKey(int pc) => (k.minor ? minorSteps : majorSteps).contains(
    ((pc - k.root) % 12 + 12) % 12,
  );
  // A bass steady for part of the bar: too loose to play on its own, but a
  // note the kick must not rub against.
  var low = a.stableBassPc(b, stable: 0.4);
  final tops = a.barTopPcs;
  // ... unless that reading is a bass between two notes (its median more
  // than [kBassBetweenCents] off the grid) where the bar's own bass note
  // is another, the one its chroma leads with: a line alternating F2 and
  // Eb2 (Extra Life) read as a half-steady Eb, which then kept the kick
  // off the F and played Eb.
  if (low != null &&
      tops.isNotEmpty &&
      a.barBassPc.isNotEmpty &&
      a.bassOffGridCents(b).abs() > kBassBetweenCents) {
    final t = tops[b.clamp(0, tops.length - 1)];
    final bp = a.barBassPc[b.clamp(0, a.barBassPc.length - 1)];
    if (bp != low && t.isNotEmpty && t.first == bp) low = null;
  }
  // The bar's strongest note when its bass notes lean on it too (a bass
  // too busy to hold one frequency, its chord too loose for a root): in
  // the key and not rubbing against a half-steady bass.
  final bc = a.barBassClarity;
  if (tops.isNotEmpty &&
      a.barBassPc.isNotEmpty &&
      bc.isNotEmpty &&
      bc[b.clamp(0, bc.length - 1)] > 0) {
    final t = tops[b.clamp(0, tops.length - 1)];
    final bp = a.barBassPc[b.clamp(0, a.barBassPc.length - 1)];
    if (t.isNotEmpty &&
        t.first == bp &&
        inKey(bp) &&
        (low == null || !_bassRubs(bp, low))) {
      return (pc: bp, backed: true);
    }
  }
  // The half-steady bass when it is in the key: the kick is the bass.
  if (low != null && inKey(low)) return (pc: low, backed: true);
  // A whole chord of the key: better than what was played before it, or the tonic.
  if (a.closer && a.barTopPcs.isNotEmpty) {
    for (final r in a.barTopPcs[b.clamp(0, a.barTopPcs.length - 1)].take(4)) {
      if (chordOf(b, r) &&
          keyHas(b, r) &&
          (low == null || !_bassRubs(r, low))) {
        return (pc: r, backed: true);
      }
    }
  }
  for (var p = b - 1; p >= math.max(0, b - 2); p--) {
    if (split?.call(p, b) ?? false) break;
    if (!sure(p)) continue;
    // The held root has to fit this bar too: played in it, in its key
    // and not rubbing against the bass (a chord change the analysis
    // missed must not leave the kick a semitone off the bass).
    final r = roots[p];
    if (inKey(r) && heard(b, r) && (low == null || !_bassRubs(r, low))) {
      return (pc: r, backed: false);
    }
    break;
  }
  // The tonic, or its fifth (else the third) when the tonic rubs.
  final third = (k.root + (k.minor ? 3 : 4)) % 12;
  for (final c in [k.root, (k.root + 7) % 12, third]) {
    if (low == null || !_bassRubs(c, low)) return (pc: c, backed: false);
  }
  return (pc: k.root, backed: false);
}

final _bassNotes = Expando<Set<int>>();

/// The notes the song's bass holds for at least one bar.
Set<int> bassNotes(Analysis a) => _bassNotes[a] ??= {
  for (var b = 0; b < a.barBassHz.length; b++) ?a.stableBassPc(b),
};

/// How far from a bar [loopRoot] looks for the loop, bars.
const kLoopReach = 16;

/// The root the song's chord loop plays in bar [b], or null without a clear
/// loop there. A loop repeats every 4, 8 or 2 bars: of the [sure] bars
/// within [kLoopReach], at least 3 in 4 of the pairs a loop length apart
/// (and 4 pairs) play the same root, on 2 roots or more; and the sure bars
/// in [b]'s own place of it (2 or more) all but agree.
int? loopRoot(Analysis a, int b, bool Function(int bar) sure) {
  final roots = a.barRoots;
  final from = math.max(0, b - kLoopReach);
  final to = math.min(roots.length - 1, b + kLoopReach);
  final known = {
    for (var i = from; i <= to; i++)
      if (i != b && sure(i)) i: roots[i],
  };
  for (final len in const [4, 8, 2]) {
    var same = 0, pairs = 0;
    for (final i in known.keys) {
      final other = known[i + len];
      if (other == null) continue;
      pairs++;
      if (other == known[i]) same++;
    }
    if (pairs < 4 || same < 0.75 * pairs) continue;
    if (known.values.toSet().length < 2) continue;
    // The loop has to be playing here: a sure bar next to this one keeps
    // to it (a part of drums alone between two choruses plays no chords).
    if (!known.entries.any(
      (e) =>
          (e.key - b).abs() <= 2 &&
          (known[e.key - len] == e.value || known[e.key + len] == e.value),
    )) {
      continue;
    }
    final votes = <int, int>{};
    var total = 0;
    for (final i in known.keys) {
      if ((i - b) % len != 0) continue;
      votes[known[i]!] = (votes[known[i]!] ?? 0) + 1;
      total++;
    }
    if (total < 2) continue;
    final best = votes.entries.reduce((x, y) => y.value > x.value ? y : x);
    if (best.value >= 2 && best.value >= 0.75 * total) return best.key;
  }
  return null;
}

/// The kick's colour: a low-pass on every kick of the kick line.
enum KickTone {
  open('Open (as the kick sounds)', 0),
  dark('Dark (heavier, less fizz)', 2500),
  muffled('Muffled (like through a wall)', 450);

  final String label;

  /// Low-pass corner in Hz (0 = none).
  final double lowPassHz;
  const KickTone(this.label, this.lowPassHz);
}

/// How the edit ends.
enum Ending {
  natural('Let the song play out'),
  fade('Fade out over the last 8 bars'),
  lastKick('Music cuts out, one last kick rings'),
  tapeStop('Tape stop (everything slows to a halt)');

  final String label;
  const Ending(this.label);
}

/// How the last kick part leads into the end.
enum Landing {
  off('As it has been', 'The kicks stop where their part or the song stops.'),
  home(
    'Land on the home note',
    'The last bar clears up, then one long kick and the melody land '
        'together on the note the song comes home to, and ring out. A song '
        'that just runs out ends there instead of fading under busy kicks. '
        'The step-up kicks in the breaks stay on the chords of the song.',
  );

  final String label, help;
  const Landing(this.label, this.help);

  static Landing named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => off);
}

/// How long the kicks that are not held last.
enum ShortKicks {
  full('Full', 'Every kick rings until the next one cuts it off.'),
  tight(
    'Tight',
    'Every short kick ends before the next one starts, so each one hits on '
        'its own, and the ones between the beats of a fast burst are a '
        'little softer. Long kicks stay long, and so do the kicks of '
        'Terror, Uptempo, Hardstyle, Frenchcore, Mix up, Industrial, KRACH, Hardtekk '
        'and Tekk bounce: their second half is the bass.',
  );

  final String label, help;
  const ShortKicks(this.label, this.help);

  static ShortKicks named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => full);
}

/// How long a tight kick of [style] lasts with [room] seconds until the
/// next one, [kickBeat] seconds per kick beat: a share of the beat (short
/// for the long-kick and Latin styles, whose held kicks are the contrast;
/// longer where the tail is the tune), never more than three quarters of the
/// room, and long enough to be heard as a kick.
double tightLen(String style, double room, double kickBeat) {
  final share = switch (_moveFamily(style)) {
    _ when style == kHighStyle => 0.5,
    _MoveFamily.long => 0.36,
    _MoveFamily.zaag => 0.74,
    _MoveFamily.tonal => 0.76,
    _MoveFamily.fast => 0.72,
  };
  return math.min(
    math.max(
      math.min((room < kBurstSec ? 0.66 : 0.76) * room, share * kickBeat),
      0.1,
    ),
    (room < kBurstSec ? 0.72 : 0.76) * room,
  );
}

/// A burst: kicks closer than this, seconds; and the level of the ones
/// between the beats in it.
const kBurstSec = 0.2, kBurstGain = 0.82;

/// How long the kick an edit lands on rings, seconds (a bar of the song, in
/// these bounds), and the share of it that fades out.
const kLandMinSec = 1.8, kLandMaxSec = 3.2, kLandFade = 0.6;

/// How much the kick line changes as the song goes on.
enum Variation {
  subtle('Subtle (a riff now and then)'),
  lively('Lively (riffs, groove switches, breaths)'),
  wild('Wild (something new every bar)');

  final String label;
  const Variation(this.label);
}

/// How the edit is arranged around the song's own loud and quiet parts.
enum Structure {
  off('Follow the song (kicks wherever it is loud)'),
  built('Built up: quiet intro, 16-32 bar drops, breaks between'),
  tight('Tight: quiet intro, short 16-bar drops, short breaks');

  final String label;
  const Structure(this.label);
}

/// Moments of full silence.
enum Pauses {
  off('Off'),
  some('Some: a gap before each drop, kick stops at phrase ends'),
  lots('Lots: also a kick stop every 8 bars'),
  chops(
    'Chops: kick holes mid-bar, dives and pickup kicks into drops, '
    'hard cuts',
  );

  final String label;
  const Pauses(this.label);
}

/// Which kicks a style plays (built-in ones are named "Hardstyle Kick 07 G#").
enum KickKind {
  auto('Auto (by tempo: slow under 140 BPM, zaag above)'),
  zaag('Zaag / uptempo'),
  slow('Slow (long ringing tails)'),
  hardstyle('Hardstyle'),
  tekk('Hardtekk (short, punchy)'),
  oldschool('Oldschool hardcore / gabber'),
  long('Long zaag (kicks that hold for beats)');

  final String label;
  const KickKind(this.label);
}

/// How much each take changes the edit's structure (see [StructureDice]).
enum Randomize {
  off('Off (the same structure every take)'),
  some('Some (each take a little different)'),
  lots('Lots (bolder openings, builds and chops)');

  final String label;
  const Randomize(this.label);
}

/// The look of the intro before the first build.
enum IntroStyle {
  auto('Auto'),
  filtered('Filtered (quiet and muffled, opening up)'),
  clean('Clean (the song plays, a little quieter)'),
  kicks('Kick tease (muffled kicks before the build)'),
  openEarly('Opens early (muffled bars, a bass-cut bar, then the song)');

  final String label;
  const IntroStyle(this.label);
}

/// How a drop starts. auto = the planner's rule (the muted-bass start on a
/// first drop that fits it, else straight in).
enum DropOpen {
  auto('Auto'),
  full('Straight in'),
  mutedBass('Bass muted first, then the full drop'),
  filtered('Song filtered first, opening up'),
  kickSolo('Kicks alone for a bar, then the song slams in'),
  halfTime('Half-time kicks for 4 bars, then full');

  final String label;
  const DropOpen(this.label);
}

/// How long the drops are (see [StructureShape]).
enum DropLength {
  auto('Auto (by Structure)'),
  short('Short (about 16 bars)'),
  long('Long (up to 32 bars)');

  final String label;
  const DropLength(this.label);
}

/// How long the breaks between drops are (see [StructureShape]).
enum BreakLength {
  auto('Auto (by Structure)'),
  short('Short'),
  long('Long');

  final String label;
  const BreakLength(this.label);
}

/// How often the kicks stop or chop inside a drop.
enum StopAmount {
  auto('Auto'),
  fewer('Fewer'),
  more('More');

  final String label;
  const StopAmount(this.label);
}

/// A percussion layer with the kicks (see zaag_perc.dart): the reggaeton
/// dembow snare on the 16ths between the beats ([dembow]; [full] adds a
/// rim, a shaker and 808-conga fills), or a drum kit that plays with the
/// kicks (claps or snares on 2 and 4, hats or a ride, a crash where a drop
/// comes in, a snare roll up a build). [style] plays the kit made for the
/// style (see [styleKit]). [studio] and [metal] play recorded drums (see
/// liveDrum in zaag_perc.dart), the other kits synthesised ones.
enum Percussion {
  off('Off'),
  dembow('Dembow snare between the kicks'),
  full('Dembow snare + rim, shaker and conga fills'),
  style('Style kit (fits the style)'),
  hardstyle('Hardstyle: claps on 2 and 4, off-beat hats, crashes'),
  uptempo('Uptempo: claps on 2 and 4, off-beat ride'),
  frenchcore('Frenchcore: snares on 2 and 4, off-beat open hats'),
  hardcore('Happy hardcore: off-beat open hats, claps, crashes'),
  tekk('Tekk: 16th hats and claps'),
  studio('Studio: recorded snare, loose hats, tom fills'),
  metal('Metal: recorded rimshots, ride, bell and china'),
  industrial('Industrial: anvil and clinks between the kicks, hiss, steam');

  final String label;
  const Percussion(this.label);

  /// The latin layer (the dembow snare, its fills), between the kicks.
  bool get latin => this == dembow || this == full;

  /// A kit of recorded drums (the others are synthesised).
  bool get recorded => this == studio || this == metal;

  /// The order the menus offer them in: off, the style's kit, then each
  /// kit by name.
  static const menu = [
    off,
    style,
    dembow,
    full,
    hardstyle,
    uptempo,
    frenchcore,
    hardcore,
    tekk,
    studio,
    metal,
    industrial,
  ];
}

/// The kit that fits the style [name] (a built-in style's name; '' or a
/// name of none: by the kicks, see below).
///
/// - Hardstyle, Rawstyle, Euphoric hardstyle: [Percussion.hardstyle];
/// - Uptempo, Hard, Raw uptempo, Long zaag, High zaag, Terror, Zaagphoric,
///   Switch-up, Mix up, KRACH, Sped up, Drops only: [Percussion.uptempo];
/// - Industrial: [Percussion.industrial];
/// - Frenchcore: [Percussion.frenchcore];
/// - Happy hardcore, Oldschool hardcore: [Percussion.hardcore];
/// - Hardtekk, Tekk bounce: [Percussion.tekk];
/// - Zaagahton: [Percussion.full] (its kicks play on the dembow snare's
///   steps: the rim and shaker fill between them);
/// - Latin zaag, Zaag bounce, Slowtempo, Downtempo: [Percussion.dembow].
///
/// Any other name: under 125 BPM the dembow, else by the kick type
/// (hardstyle, tekk, oldschool: frenchcore), else uptempo.
Percussion styleKit(
  String name, {
  double targetBpm = 200,
  KickKind kicks = KickKind.auto,
}) => switch (name) {
  'Hardstyle' || 'Rawstyle' || 'Euphoric hardstyle' => Percussion.hardstyle,
  'Uptempo' ||
  'Hard' ||
  'Raw uptempo' ||
  'Terror' ||
  'Zaagphoric' ||
  'Switch-up' ||
  kMixUpStyle ||
  kKrachStyle ||
  'Sped up' ||
  'Drops only' ||
  'Long zaag' ||
  'High zaag' => Percussion.uptempo,
  kIndustrialStyle => Percussion.industrial,
  'Frenchcore' => Percussion.frenchcore,
  'Happy hardcore' || 'Oldschool hardcore' => Percussion.hardcore,
  'Hardtekk' || 'Tekk bounce' => Percussion.tekk,
  'Zaagahton' => Percussion.full,
  'Latin zaag' ||
  'Latin Growl' ||
  'Zaag bounce' ||
  'Slowtempo' ||
  'Downtempo' => Percussion.dembow,
  _ =>
    targetBpm < 125
        ? Percussion.dembow
        : switch (kicks) {
            KickKind.hardstyle => Percussion.hardstyle,
            KickKind.tekk => Percussion.tekk,
            KickKind.oldschool => Percussion.frenchcore,
            _ => Percussion.uptempo,
          },
};

/// How the song ducks under each kick (see [ZaagOptions.sidechain] for how
/// deep).
enum Pump {
  /// Down at the hit, back up over 0.8 of a kick beat (every style but the
  /// ones made for [hold]).
  quick('Quick (back up over the beat)'),

  /// Held down for about 120 ms, then a long release over the rest of the
  /// beat: the song breathes with the kicks (the Latin zaag reference
  /// ducks about 8.6 dB at 60 ms and still 6.8 dB at 120 ms).
  hold('Breathing (held, long release)');

  final String label;
  const Pump(this.label);
}

/// The singing going up and down with the beat while the kicks play (see
/// [VoiceLift]): down with each kick, up before the next.
enum VocalPump {
  off('Off', 0, 0),
  light('Light', 5, 2),
  strong('Strong', 11, 4);

  final String label;

  /// How far down on the beat and how far up before the next, dB.
  final double down, up;
  const VocalPump(this.label, this.down, this.up);
}

/// Where the song stands while the kicks play. Kicks that sound right on
/// their own can still bury it: the kick styles made from whole mixes put it
/// 9 to 14 dB behind them, singing and all.
enum SongPlace {
  behind('Behind the kicks', null),
  clear('Clear', 2.5),
  front('Up front', 0.5);

  final String label;

  /// How far under the kicks the song may be over a drop, to the ear, dB: a
  /// song further back than that comes up. Null: it stays where the kicks
  /// leave it.
  final double? under;
  const SongPlace(this.label, this.under);

  /// How much further than [clear] the song steps back where it makes room for
  /// the kicks by itself, dB (less than 0: it steps back less).
  double get further => const [3.0, 0.0, -3.0][index];
}

/// The most the song comes up for [SongPlace], dB, and the singing over it.
const kSongUpMax = 13.0, kVoiceUpMax = 6.0;

/// How much nearer to the kicks than the song the singing stands, dB: with
/// [SongPlace.clear] just over them.
const kVoiceNearer = 4.0;

/// Only what is over this comes up, Hz: the low end stays the kicks'.
const kSongUpHz = 250.0;

/// How much further behind a long kick the song may stand, and how far apart
/// the two may bring it up, dB.
const kSongUnderHold = 1.5, kHoldUpApart = 2.0;

/// The kicks are set against the song with its singing up by this much at
/// most ([ZaagOptions.vocalDb]), dB: they would go up with all that is asked
/// for over it, and nobody would hear a difference.
const kVocalSetDb = 4.0;

/// How much of the stage the kicks take: one choice for their level, how
/// far the song steps back while a long kick holds, and how much of the
/// kick's growl gives way to the voice.
enum KickPower {
  soft('Soft', 'The song leads, the kicks sit under it.'),
  balanced('Balanced', 'Kicks and song share the stage.'),
  front('Loud', 'The kicks lead and the song steps back while they growl.'),
  max('Full power', 'The kicks take over. The song is behind them.');

  final String label;
  final String help;
  const KickPower(this.label, this.help);

  /// Kick level on top of [ZaagOptions.kickDb], dB.
  double get db => const [-2.5, 0.0, 0.5, 2.0][index];

  /// How far the song's low end and the rest of it duck for as long as a
  /// long kick holds (at 55 % ducking and over).
  double get holdLow => const [0.25, 0.4, 0.65, 0.8][index];
  double get holdHigh => const [0.12, 0.25, 0.42, 0.58][index];

  /// The most the kicks' mids (their growl) come down for the voice, dB,
  /// and the share of the cut that goes with the vocal lift.
  double get carveMax => const [10.0, 10.0, 9.0, 5.0][index];
  double get carveShare => const [1.0, 1.0, 0.4, 0.0][index];

  /// How much harder the master pushes the edit, dB.
  double get drive => const [0.0, 0.0, 1.0, 2.5][index];

  /// Where a long kick should stand over the song while it holds, to the
  /// ear, dB (hardstyle releases: 7 to 11); its growl gets up to 2 dB
  /// more over a song that leaves it under that.
  double get holdOver => const [2.0, 4.5, 6.5, 9.0][index];

  /// Lift of a long kick's growl while it holds, dB.
  double get growlDb => const [0.0, 0.0, 0.0, 1.5][index];
}

/// How far the kicks' top steps aside for a drum of the song, and how much
/// that drum is lifted, dB (see [makeDrumRoom]).
const kDrumRoomDb = 14.0, kDrumLiftDb = 2.0;

/// The same for a long kick that stays level ([HoldMix.steady]) and for the
/// kicks and cuts it is phrased with ([ZaagPlan.figures]).
const kHeldRoomDb = 4.0;

/// The song's drum hits in [music], found by their top (over 1.5 kHz): a
/// level 0..1 per 5 ms of [music], 1 where a clear hit sounds.
Float32List drumHits(Float32List top, int sr) {
  final step = sr ~/ 200, n = top.length ~/ 2 ~/ step;
  final db = Float64List(n);
  for (var k = 0; k < n; k++) {
    var e = 0.0;
    for (var i = 2 * k * step; i < 2 * (k + 1) * step; i++) {
      e += top[i] * top[i];
    }
    db[k] = 10 * math.log(e / (2 * step) + 1e-9) / math.ln10;
  }
  final out = Float32List(n);
  // The loudest of late (falls 12 dB a second): a hit is a good part of it,
  // not a tick in a quiet moment.
  var loud = -60.0;
  for (var k = 0; k < n; k++) {
    loud = math.max(db[k], loud - 0.06);
    if (k < 8 || db[k] < loud - 14 || db[k] < -55) continue;
    // What sounded 10 to 35 ms before.
    var was = 0.0;
    for (var j = k - 7; j <= k - 2; j++) {
      was += db[j] / 6;
    }
    final hit = ((db[k] - was - 4) / 6).clamp(0.0, 1.0);
    if (hit <= 0) continue;
    // In 5 ms early, held for 50 ms, gone after 130.
    for (var j = math.max(0, k - 1); j < math.min(n, k + 26); j++) {
      final g = j <= k + 10 ? hit : hit * (1 - (j - k - 10) / 16);
      if (g > out[j]) out[j] = g;
    }
  }
  return out;
}

/// Lets the song's drums through the kicks, in place: on each of them the
/// kicks' top (over 1.5 kHz) dips by up to [kDrumRoomDb] and the song's
/// comes up by up to [kDrumLiftDb], within [parts]. The kicks' body and sub
/// stay as they are. In [held] (seconds, in time order) they dip by
/// [kHeldRoomDb] at most, in [still] not at all. [most]: in place of
/// [kDrumRoomDb].
void makeDrumRoom(
  Float32List music,
  Float32List kicks,
  int sr,
  List<Section> parts, {
  List<(double, double)> held = const [],
  List<(double, double)> still = const [],
  double most = kDrumRoomDb,
}) {
  if (parts.isEmpty) return;
  Float32List topOf(Float32List x) {
    final lp = _Biquad.lowpass(1500, 0.707, sr);
    final t = Float32List(x.length);
    for (var i = 0; i < x.length; i++) {
      t[i] = x[i] - lp.run(i & 1, x[i].toDouble());
    }
    return t;
  }

  final song = topOf(music), kick = topOf(kicks);
  final hits = taped(() => drumHits(song, sr));
  if (hits.isEmpty) return;
  final step = sr ~/ 200;
  for (final s in parts) {
    final a = math.max(0, (s.start * sr).round());
    final b = math.min(music.length ~/ 2, (s.end * sr).round());
    var hold = 0, own = 0;
    for (var i = a; i < b; i++) {
      while (hold < held.length && i >= held[hold].$2 * sr) {
        hold++;
      }
      while (own < still.length && i >= still[own].$2 * sr) {
        own++;
      }
      final room = own < still.length && i >= still[own].$1 * sr
          ? 0.0
          : hold < held.length && i >= held[hold].$1 * sr
          ? kHeldRoomDb
          : most;
      final p = i / step, k = math.min(hits.length - 1, p.floor());
      final g =
          hits[k] +
          (hits[math.min(hits.length - 1, k + 1)] - hits[k]) * (p - k);
      if (g <= 0) continue;
      final down = math.pow(10, -room * g / 20) - 1;
      final up = math.pow(10, kDrumLiftDb * g / 20) - 1;
      for (var j = 2 * i; j < 2 * i + 2; j++) {
        kicks[j] += kick[j] * down;
        music[j] += song[j] * up;
      }
    }
  }
}

/// Whether the thinker may put the parts of the song in another order.
bool remixes(ZaagOptions o) =>
    o.shape == SongShape.remix ||
    o.shape == SongShape.auto && (o.melody == KickMelody.remix || o.remixParts);

class ZaagOptions {
  double targetBpm;

  /// The kick tempos the planner may use instead of [targetBpm]: it moves
  /// the kick tempo a little when that spares the song a time-stretch. Each
  /// style sets its own; a tempo picked by hand gets +-6 % (see
  /// [setKickTempo]).
  double minBpm;
  double maxBpm;

  TempoFeel feel;

  /// true = speed up like a "sped up" edit (pitch rises with the tempo);
  /// false = keep the vocals at their original pitch.
  bool pitchWithSpeed;
  KickAmount amount;

  /// Kick loudness against the song in dB (0 = balanced, + = kick louder).
  double kickDb;

  /// 0..1, how far the song ducks under each kick (over 1: silent for
  /// longer, see [kDuckRange]).
  double sidechain;
  bool builds; // kick roll before each drop
  bool dropStops; // short silence right before each drop

  /// The kick plays the bassline: re-pitched to each bar's chord root.
  bool followChords;

  /// Chops of the song's own voice or melody and synth parts in its key
  /// around the kicks (see zaag_remix.dart). Off: the edit exactly as
  /// without them.
  bool remixParts;

  /// The tidy mix (on by default): the song's low end in mono (under
  /// 120 Hz) and a cleaner reverb on the remix parts (see [monoLowEnd]).
  /// Off: the edit as it sounded before.
  bool tidyMix;

  /// DJ mode: the edit mixed the way a DJ would (parts on the song's 8-bar
  /// phrases, see [djArrange]). Off: the edit as before.
  bool djMode;

  /// With [djMode]: 16 or 32 bars of kicks at the start and end, so the
  /// edit mixes into a DJ set.
  bool djIntro;
  KickVariety variety;
  Fills fills;
  KickPattern pattern;
  Ending ending;
  Variation variation;

  /// Lift of the song's voice range under the kicks, dB (0 = off, under 0
  /// further back than in the song).
  double vocalDb;

  /// How far the singing itself goes over that under the kicks, dB (0 =
  /// off). It is found in the song (see findVoice) and goes up after the
  /// kicks are set, so they stay as they are. See [voiceAhead].
  double vocalAhead;
  VocalPump vocalPump;

  /// Where the song stands while the kicks play.
  SongPlace songPlace;

  /// [vocalAhead], where the voice comes forward at all.
  double get voiceAhead => vocalDb > 0 ? vocalAhead : 0;

  /// Which kicks play; [KickKind.auto] picks by [targetBpm].
  KickKind kicks;

  /// Quiet intro, drops and breaks (see [arrangeBlocks]).
  Structure structure;

  /// Full stops: before drops, at phrase ends, at the end of each drop.
  Pauses pauses;

  /// Colour of the kick line (a low-pass on its kicks).
  KickTone tone;

  /// How strictly the kicks follow the beat (see [Groove]).
  Groove groove;

  /// Kick beats against song beats (see [TempoRatio]).
  TempoRatio ratio;

  /// Each kick part plays a different kick style (see [switchUpStyles]),
  /// in an order that changes with each take.
  bool switchUp;

  /// The one-click style these options came from ('' = none), so the mix
  /// can be steered toward how that style should sound (see [mixRefFor]).
  String style;

  /// How much each take changes the structure (see [StructureDice]). The
  /// constructor's default is off (every test that builds options stays
  /// fixed); settings read from JSON without it get [Randomize.some], as
  /// every style sets.
  Randomize randomize;

  /// How the edit goes through its song (see zaag_thinker.dart).
  SongShape shape;

  /// The intro's look (auto: the planner's, or the take's).
  IntroStyle intro;

  /// How the first drop starts (auto: the planner's, or the take's).
  DropOpen opener;

  /// The build into every drop (auto: the planner's, or the take's; never
  /// [BuildStyle.none], which the Builds switch covers).
  BuildStyle buildStyle;
  DropLength dropLen;
  BreakLength breakLen;
  StopAmount stopAmount;

  /// The percussion layer (every built-in style plays its own kit,
  /// [Percussion.style]; off in edits and takes saved before it existed,
  /// settings and saved styles from before the kits get their style's kit,
  /// see withStylePerc in zaag_service.dart). See [percKit] for what plays.
  Percussion perc;

  /// The kit that plays: [perc], or with [Percussion.style] the kit of the
  /// style the options come from ([style], see [styleKit]). Never
  /// [Percussion.style].
  Percussion get percKit => perc != Percussion.style
      ? perc
      : styleKit(
          DesignRegistry.soundsLike(style),
          targetBpm: targetBpm,
          kicks: kicks,
        );

  /// Percussion level on top of where it sits against the kicks, dB
  /// (see [kPercDbRange]).
  double percDb;

  /// A sine sub under each kick, on the kick's note from its attack on
  /// (see [kickSubLayer]): slow kicks whose own sub swells in late still
  /// hit with their low end at once, and every 16th of a roll retriggers
  /// it. Off in every style but the ones made for it, and in settings
  /// saved before it existed.
  bool kickSub;

  /// How the song ducks under each kick (see [Pump]).
  Pump pump;

  /// Kicks held for several beats (see [planLongKicks]): auto leaves them
  /// to the dice of a randomized take. Off in edits and takes saved before
  /// they existed, so those play as they did (settings and saved styles
  /// from before get auto, see withLongKicks in zaag_service.dart).
  LongKicks longKicks;

  /// What the long kicks are made of: the recorded ones in edits and takes
  /// saved before there was a choice, so those play as they did (settings
  /// and saved styles from before get the main sound, see withLongKicks in
  /// zaag_service.dart).
  LongSound longSound;

  /// Where the kicks come from: the style synth, unless the recordings are
  /// picked. Edits and takes saved before there was a choice keep their
  /// recorded kicks (settings and saved styles from before get the synth,
  /// see withLongKicks in zaag_service.dart).
  KickSource kickSource;

  /// Whether the kicks are a growl: a Latin style with one picked.
  bool get growls =>
      arrangeStyle(style) == kLatinStyle &&
      latinVoice != LatinVoice.original &&
      !latinVoice.isLong;

  /// Whether a Latin style plays the kicks of Long zaag.
  bool get longVoiced =>
      arrangeStyle(style) == kLatinStyle && latinVoice.isLong;

  /// Where the kicks really come from: a growl is always synthesized (no
  /// recording of it exists), whatever [kickSource] says, and so is a kick of
  /// the user's.
  KickSource get kickSourceUsed =>
      growls || refOfStyle(style) != null ? KickSource.synth : kickSource;

  /// Which synthesized kick the Latin styles play (the original in
  /// anything saved before there was a choice).
  LatinVoice latinVoice;

  /// How the growls are performed (the first engine in anything saved
  /// before there was a second).
  GrowlEngine growlEngine;

  /// The bass under the growls of the second engine (off in anything
  /// saved before there was one).
  GrowlBass growlBass;

  /// Which engine makes the synthesized kicks (the second in anything
  /// saved before there was a third).
  KickEngine kickEngine;

  /// The kick the third engine plays: the style's own or another kind.
  KickSound3 kickSound;

  /// How the third engine's kicks are finished (v3.6): as they have been,
  /// or closer to finished records.
  KickFinish kickFinish;

  /// The vowel of a Studio kick (see [KickVowel]).
  KickVowel kickVowel;

  /// The drop moves of v3.6 (see [applyDropMoves]).
  DropMoves dropMoves;

  /// The step-up of v3.6 (see [StepUp]).
  StepUp stepUp;

  /// The third engine's screech layer over its kicks.
  bool screech;

  /// How much of a drop the long kicks take under [KickMelody.remix].
  RemixFlavor remixFlavor;

  /// The sound of the melody notes among the remix parts.
  RemixSound remixSound;

  /// How those notes are picked.
  MelodyWriting melodyWriting;

  /// How the edit's last part ends.
  Landing landing;

  /// How long the kicks that are not held last.
  ShortKicks shortKicks;

  /// How often long kicks sing high in the styles not made of it (never in
  /// everything saved before there was a choice).
  HighZaag highZaag;

  /// The kick of a style that has several ([ownKicks]): one of them
  /// ([FlavorChoice.id]), or [kAutoFlavor]: what suits the song, another one
  /// on every take. (One of another style counts for nothing.)
  String kickFlavor;

  /// Whether such a kick plays its own rhythms. A pattern or groove the user
  /// picked wins either way.
  bool flavorRhythm;

  /// The user's own kicks this edit uses, with full copies of them; null: it
  /// uses none.
  DesignUse? designs;

  /// How often the extra gallops and the quick rows turn up in the kicks of
  /// the app, and which of the two do (see zaag_extra_moves.dart). Off in
  /// everything saved before there was a choice.
  ExtraGallops extraGallops;
  bool extraFav, extraRow;

  /// Whether the song is heard more closely: the edit does not start in the
  /// middle of a sung line, a chord counts where its other notes are heard, and a
  /// long kick made for a gallop leaves the beat in place ([Analysis.closer]).
  /// (A saved edit that says nothing about it was made without.)
  bool closer;

  /// The beat is looked at a second time, as a whole, and put right where it
  /// slipped (see zaag_beat_doctor.dart).
  bool beatCare;

  /// Set by the planner on a part that plays the rhythms of its flavor: its
  /// [pattern] is a groove over four bars then, for everything that goes by
  /// it. Not a setting.
  bool ownGroove = false;

  /// The kicks a part in the style of [part] has of its own in an edit with
  /// these settings, or null.
  OwnKick? ownKickOf(ZaagOptions part) {
    if (kickSourceUsed != KickSource.synth) return null;
    // (A kick of the user's is what it is, whatever makes the others.)
    if (DesignRegistry.own(part.style) case final own?) return own;
    if (kickSound != KickSound3.style) return null;
    var own = ownKicks[kickVoiceOf(part, kickEngine, kickSound)];
    if (own?.voice == kFrenchStyle && !ownFrench) return null;
    if (own != null) own = _kicksOf(own);
    return own != null && kickEngine.forStyle(own.voice) == KickEngine.p44
        ? own
        : null;
  }

  /// Whether an edit with these settings has the pools of every style in
  /// [ownKicks] (after its other ones), so that a part can be switched to any
  /// of them.
  bool get ownPools =>
      kickSourceUsed == KickSource.synth &&
      kickSound == KickSound3.style &&
      kickEngine.forStyle(ownKicks.keys.first) == KickEngine.p44;

  /// Whether a part in the style of [part] plays a kick that is its own bass
  /// (a flavor, or the tekk kick), which leads its drops.
  bool leadsWithKick(ZaagOptions part) =>
      playsTekk(part) || ownKickOf(part) != null;

  /// [highZaag] for a part of these settings in the style of [part]: by the
  /// style, a lot, but where a kick with a bass of its own plays only at
  /// phrase ends (its own sound leads there; a zaag is an accent).
  HighZaag highNotesFor(ZaagOptions part) => highZaag != HighZaag.auto
      ? highZaag
      : leadsWithKick(part)
      ? HighZaag.ends
      : HighZaag.lots;

  /// Whether a part in the style of [part] plays the tekk kick
  /// ([strikeTekkBeat]) in an edit with these settings.
  bool playsTekk(ZaagOptions part) =>
      kickSourceUsed == KickSource.synth &&
      kickSound == KickSound3.style &&
      kickEngine.forStyle(kTekkStyle).ownTekk &&
      isTekkStyle(kickVoiceOf(part, kickEngine, kickSound));

  /// [highNotesFor] of these settings' own style.
  HighZaag get highNotes => highNotesFor(this);

  /// How often the kicks are chopped (as [highZaag]).
  KickChops kickChops;

  /// What the song's drums do to a long kick (Classic: as it always was, in
  /// everything saved before there was a choice).
  HoldMix holdMix;

  /// What the long kicks of KRACH sound like. Rough in everything saved before there
  /// was a choice.
  LongKrach longKrach;

  /// Whether Frenchcore plays the kicks of its own ([ownKicks]). Off in
  /// everything saved before it had any.
  bool ownFrench;

  /// Whether Hardstyle has its swelling kick and its big leads. Off in
  /// everything saved before it had them.
  bool newHard;

  /// Whether Mix up has its snarling kick. Off in everything saved before it
  /// had it.
  bool newMixUp;

  /// Whether Uptempo has its two new kicks, the riser and the bites. Off in
  /// everything saved before it had them.
  bool newUptempo;

  /// Whether Uptempo has its next four kicks, another one every eight bars, and
  /// leads of its own. Off in edits from before it.
  bool moreUptempo;

  /// Whether the long drops of an uptempo edit stop for a short break of four
  /// bars. Off in edits from before it.
  bool shortBreaks;

  /// Whether a slow ride of the volume evens the edit out (see
  /// [VolumeRide]). Off in edits from before it.
  bool smoothVolume;

  /// Whether the app puts a few effects, sounds and claps on by itself (see
  /// zaag_auto_fx.dart). Off in edits from before it.
  bool autoFx;

  /// Whether Latin zaag comes in phrases (see [latinPhrasePlan]): each with a
  /// kick of its own, on one deep note, the drops pressed into one. Off in
  /// edits from before them.
  bool latinPhrases;

  /// [own] with the kicks an edit with these settings knows of it.
  OwnKick _kicksOf(OwnKick own) => switch (own.voice) {
    kHardStyle when !newHard => hardstyleBefore,
    kMixUpStyle when !newMixUp => mixUpBefore,
    kUptempoStyle when !newUptempo => uptempoBefore,
    kUptempoStyle when !moreUptempo => uptempoFew,
    _ => own,
  };

  /// Whether a part with the settings [part] is made of such phrases.
  bool phrasesIn(ZaagOptions part) =>
      latinPhrases && part.style == kLatinStyle && part.fills == Fills.phrase;

  /// How many banks its own pool ends with that are [isFreshBank].
  int get freshBanks =>
      phrasesIn(this) &&
          latinVoice.isLong &&
          kickSourceUsed == KickSource.synth &&
          kickSound == KickSound3.style &&
          kickEngine.forStyle(style).rev >= kP42Rev
      ? kFreshKicks * kFreshTones
      : 0;

  /// The styles of [ownKicks] an edit with these settings knows.
  List<OwnKick> get styleKicks => [
    for (final own in ownKicks.values)
      if (ownFrench || own.voice != kFrenchStyle) _kicksOf(own),
  ];

  /// How the remix parts' synths are built (Classic: as they always were,
  /// in everything saved before there was a choice).
  SynthTone synthTone;

  /// The tune the kicks play (see [kickMelodyNotes]). Follows the song in
  /// everything saved before there was a choice.
  KickMelody melody;

  /// How much of the stage the kicks take (balanced in everything saved
  /// before there was a choice; see withKickPower in zaag_service.dart).
  KickPower power;

  /// [kicks] with auto resolved: slow kicks under [slowKickBpm], else zaag.
  KickKind get kickKind => kicks != KickKind.auto
      ? kicks
      : (targetBpm < slowKickBpm ? KickKind.slow : KickKind.zaag);

  ZaagOptions({
    this.targetBpm = 200,
    double? minBpm,
    double? maxBpm,
    this.feel = TempoFeel.auto,
    this.pitchWithSpeed = false,
    this.amount = KickAmount.auto,
    this.kickDb = 0,
    this.sidechain = 0.55,
    this.builds = true,
    this.dropStops = true,
    this.followChords = true,
    this.remixParts = false,
    this.tidyMix = true,
    this.djMode = false,
    this.djIntro = true,
    this.remixFlavor = RemixFlavor.style,
    this.remixSound = RemixSound.auto,
    this.melodyWriting = MelodyWriting.dice,
    this.landing = Landing.off,
    this.shortKicks = ShortKicks.full,
    this.highZaag = HighZaag.off,
    this.kickChops = KickChops.off,
    this.holdMix = HoldMix.classic,
    this.longKrach = LongKrach.rough,
    this.ownFrench = true,
    this.newHard = true,
    this.newMixUp = true,
    this.newUptempo = true,
    this.moreUptempo = true,
    this.shortBreaks = true,
    this.smoothVolume = true,
    this.autoFx = false,
    this.latinPhrases = true,
    this.synthTone = SynthTone.classic,
    this.variety = KickVariety.perDrop,
    this.fills = Fills.some,
    this.pattern = KickPattern.straight,
    this.ending = Ending.natural,
    this.variation = Variation.lively,
    this.vocalDb = 4,
    this.vocalAhead = 3,
    this.vocalPump = VocalPump.off,
    this.songPlace = SongPlace.clear,
    this.kicks = KickKind.auto,
    this.structure = Structure.built,
    this.pauses = Pauses.some,
    this.tone = KickTone.open,
    this.groove = Groove.onBeat,
    this.ratio = TempoRatio.classic,
    this.switchUp = false,
    this.style = '',
    this.randomize = Randomize.off,
    this.shape = SongShape.classic,
    this.intro = IntroStyle.auto,
    this.opener = DropOpen.auto,
    this.buildStyle = BuildStyle.auto,
    this.dropLen = DropLength.auto,
    this.breakLen = BreakLength.auto,
    this.stopAmount = StopAmount.auto,
    this.perc = Percussion.off,
    this.percDb = 0,
    this.kickSub = false,
    this.pump = Pump.quick,
    this.longKicks = LongKicks.auto,
    this.longSound = kMainLongSound,
    this.kickSource = kMainKickSource,
    this.latinVoice = LatinVoice.original,
    this.growlEngine = kMainGrowlEngine,
    this.growlBass = kMainGrowlBass,
    this.kickEngine = kMainKickEngine,
    this.kickSound = KickSound3.style,
    this.kickFinish = KickFinish.classic,
    this.kickVowel = KickVowel.byStyle,
    this.dropMoves = DropMoves.off,
    this.stepUp = StepUp.off,
    this.screech = false,
    this.melody = KickMelody.song,
    this.power = KickPower.balanced,
    this.kickFlavor = kAutoFlavor,
    this.flavorRhythm = true,
    this.designs,
    this.extraGallops = ExtraGallops.off,
    this.extraFav = true,
    this.closer = false,
    this.beatCare = false,
    this.extraRow = true,
  }) : minBpm = minBpm ?? targetBpm * 0.94,
       maxBpm = maxBpm ?? targetBpm * 1.06;

  /// A kick tempo picked by hand is meant fairly exactly: the planner may
  /// only move it by +-6 %.
  void setKickTempo(double bpm) {
    targetBpm = bpm;
    minBpm = bpm * 0.94;
    maxBpm = bpm * 1.06;
  }

  Map<String, dynamic> toJson() => {
    'targetBpm': targetBpm,
    'minBpm': minBpm,
    'maxBpm': maxBpm,
    'feel': feel.name,
    'pitchWithSpeed': pitchWithSpeed,
    'amount': amount.name,
    'kickDb': kickDb,
    'sidechain': sidechain,
    'builds': builds,
    'dropStops': dropStops,
    'followChords': followChords,
    if (remixParts) 'remixParts': true,
    if (!tidyMix) 'tidyMix': false,
    if (djMode) 'djMode': true,
    if (!djIntro) 'djIntro': false,
    if (remixFlavor != RemixFlavor.style) 'remixFlavor': remixFlavor.name,
    if (remixSound != RemixSound.auto) 'remixSound': remixSound.name,
    'melodyWriting': melodyWriting.name,
    'landing': landing.name,
    'shortKicks': shortKicks.name,
    'highZaag': highZaag.name,
    'kickChops': kickChops.name,
    'holdMix': holdMix.name,
    if (longKrach != LongKrach.rough) 'longKrach': longKrach.name,
    'ownFrench': ownFrench,
    'newHard': newHard,
    'newMixUp': newMixUp,
    'newUptempo': newUptempo,
    'moreUptempo': moreUptempo,
    'shortBreaks': shortBreaks,
    'smoothVolume': smoothVolume,
    'autoFx': autoFx,
    'latinPhrases': latinPhrases,
    'shape': shape.name,
    'closer': closer,
    'beatCare': beatCare,
    if (synthTone != SynthTone.classic) 'synthTone': synthTone.name,
    'variety': variety.name,
    'fills': fills.name,
    'pattern': pattern.name,
    'ending': ending.name,
    'variation': variation.name,
    'vocalDb': vocalDb,
    'vocalAhead': vocalAhead,
    'vocalPump': vocalPump.name,
    'songPlace': songPlace.name,
    'kicks': kicks.name,
    'structure': structure.name,
    'pauses': pauses.name,
    'tone': tone.name,
    'groove': groove.name,
    'ratio': ratio.name,
    'switchUp': switchUp,
    'style': style,
    'randomize': randomize.name,
    'intro': intro.name,
    'opener': opener.name,
    'buildStyle': buildStyle.name,
    'dropLen': dropLen.name,
    'breakLen': breakLen.name,
    'stopAmount': stopAmount.name,
    'perc': perc.name,
    'percDb': percDb,
    'kickSub': kickSub,
    'pump': pump.name,
    'longKicks': longKicks.name,
    'longSound': longSound.name,
    'kickSource': kickSource.name,
    'latinVoice': latinVoice.name,
    'growlEngine': growlEngine.name,
    'growlBass': growlBass.name,
    'kickEngine': kickEngine.name,
    'kickSound': kickSound.name,
    'kickFinish': kickFinish.name,
    if (kickVowel != KickVowel.byStyle) 'kickVowel': kickVowel.name,
    'dropMoves': dropMoves.name,
    'stepUp': stepUp.name,
    'screech': screech,
    'melody': melody.name,
    'power': power.name,
    if (kickFlavor != kAutoFlavor) 'kickFlavor': kickFlavor,
    if (!flavorRhythm) 'flavorRhythm': false,
    'designs': ?designs?.toJson(),
    if (extraGallops != ExtraGallops.off) 'extraGallops': extraGallops.name,
    if (!extraFav) 'extraFav': false,
    if (!extraRow) 'extraRow': false,
  };

  factory ZaagOptions.fromJson(Map j) => ZaagOptions(
    targetBpm: kKickBpmRange.clamp(
      (j['targetBpm'] as num?)?.toDouble() ?? 200,
      wide: true,
    ),
    feel: TempoFeel.values.firstWhere(
      (f) => f.name == j['feel'],
      orElse: () => TempoFeel.auto,
    ),
    pitchWithSpeed: j['pitchWithSpeed'] as bool? ?? false,
    amount: KickAmount.values.firstWhere(
      (a) => a.name == j['amount'],
      orElse: () => KickAmount.auto,
    ),
    kickDb: kKickDbRange.clamp(
      (j['kickDb'] as num?)?.toDouble() ?? 0,
      wide: true,
    ),
    sidechain: kDuckRange.clamp(
      (j['sidechain'] as num?)?.toDouble() ?? 0.55,
      wide: true,
    ),
    builds: j['builds'] as bool? ?? true,
    dropStops: j['dropStops'] as bool? ?? true,
    followChords: j['followChords'] as bool? ?? true,
    remixParts: j['remixParts'] as bool? ?? false,
    tidyMix: j['tidyMix'] as bool? ?? true,
    djMode: j['djMode'] as bool? ?? false,
    djIntro: j['djIntro'] as bool? ?? true,
    remixFlavor: RemixFlavor.values.firstWhere(
      (v) => v.name == j['remixFlavor'],
      orElse: () => RemixFlavor.style,
    ),
    remixSound: RemixSound.named(j['remixSound']),
    melodyWriting: MelodyWriting.named(j['melodyWriting']),
    landing: Landing.named(j['landing']),
    shortKicks: ShortKicks.named(j['shortKicks']),
    highZaag: HighZaag.named(j['highZaag']),
    kickChops: KickChops.named(j['kickChops']),
    holdMix: HoldMix.named(j['holdMix']),
    longKrach: LongKrach.named(j['longKrach']),
    ownFrench: j['ownFrench'] == true,
    newHard: j['newHard'] == true,
    newMixUp: j['newMixUp'] == true,
    newUptempo: j['newUptempo'] == true,
    moreUptempo: j['moreUptempo'] == true,
    shortBreaks: j['shortBreaks'] == true,
    smoothVolume: j['smoothVolume'] == true,
    autoFx: j['autoFx'] == true,
    latinPhrases: j['latinPhrases'] == true,
    shape: SongShape.named(j['shape']),
    closer: j['closer'] == true,
    beatCare: j['beatCare'] == true,
    synthTone: SynthTone.named(j['synthTone']),
    variety: KickVariety.values.firstWhere(
      (v) => v.name == j['variety'],
      orElse: () => KickVariety.perDrop,
    ),
    fills: Fills.values.firstWhere(
      (v) => v.name == j['fills'],
      orElse: () => Fills.some,
    ),
    pattern: KickPattern.values.firstWhere(
      (v) => v.name == j['pattern'],
      orElse: () => KickPattern.straight,
    ),
    ending: Ending.values.firstWhere(
      (v) => v.name == j['ending'],
      orElse: () => Ending.natural,
    ),
    variation: Variation.values.firstWhere(
      (v) => v.name == j['variation'],
      orElse: () => Variation.lively,
    ),
    vocalDb: kVocalDbRange.clamp(
      (j['vocalDb'] as num?)?.toDouble() ?? 4,
      wide: true,
    ),
    vocalAhead: kVocalAheadRange.clamp(
      (j['vocalAhead'] as num?)?.toDouble() ?? 3,
      wide: true,
    ),
    vocalPump: VocalPump.values.firstWhere(
      (v) => v.name == j['vocalPump'],
      orElse: () => VocalPump.off,
    ),
    songPlace: SongPlace.values.firstWhere(
      (v) => v.name == j['songPlace'],
      orElse: () => SongPlace.clear,
    ),
    kicks: KickKind.values.firstWhere(
      (v) => v.name == j['kicks'],
      orElse: () => KickKind.auto,
    ),
    structure: Structure.values.firstWhere(
      (v) => v.name == j['structure'],
      orElse: () => Structure.built,
    ),
    pauses: Pauses.values.firstWhere(
      (v) => v.name == j['pauses'],
      orElse: () => Pauses.some,
    ),
    tone: KickTone.values.firstWhere(
      (v) => v.name == j['tone'],
      orElse: () => KickTone.open,
    ),
    groove: Groove.values.firstWhere(
      (v) => v.name == j['groove'],
      orElse: () => Groove.onBeat,
    ),
    ratio: TempoRatio.values.firstWhere(
      (v) => v.name == j['ratio'],
      orElse: () => TempoRatio.classic,
    ),
    switchUp: j['switchUp'] as bool? ?? false,
    style: j['style'] as String? ?? '',
    // Settings saved before these options existed read as the styles set
    // them (Randomize some, the rest auto).
    randomize: Randomize.values.firstWhere(
      (v) => v.name == j['randomize'],
      orElse: () => Randomize.some,
    ),
    intro: IntroStyle.values.firstWhere(
      (v) => v.name == j['intro'],
      orElse: () => IntroStyle.auto,
    ),
    opener: DropOpen.values.firstWhere(
      (v) => v.name == j['opener'],
      orElse: () => DropOpen.auto,
    ),
    // "No build" is the Builds switch's, not a build kind.
    buildStyle: BuildStyle.values.firstWhere(
      (v) => v.name == j['buildStyle'] && v != BuildStyle.none,
      orElse: () => BuildStyle.auto,
    ),
    dropLen: DropLength.values.firstWhere(
      (v) => v.name == j['dropLen'],
      orElse: () => DropLength.auto,
    ),
    breakLen: BreakLength.values.firstWhere(
      (v) => v.name == j['breakLen'],
      orElse: () => BreakLength.auto,
    ),
    stopAmount: StopAmount.values.firstWhere(
      (v) => v.name == j['stopAmount'],
      orElse: () => StopAmount.auto,
    ),
    perc: Percussion.values.firstWhere(
      (v) => v.name == j['perc'],
      orElse: () => Percussion.off,
    ),
    percDb: kPercDbRange.clamp(
      (j['percDb'] as num?)?.toDouble() ?? 0,
      wide: true,
    ),
    // Settings saved before these existed play as they did.
    kickSub: j['kickSub'] as bool? ?? false,
    pump: Pump.values.firstWhere(
      (v) => v.name == j['pump'],
      orElse: () => Pump.quick,
    ),
    longKicks: LongKicks.values.firstWhere(
      (v) => v.name == j['longKicks'],
      orElse: () => LongKicks.off,
    ),
    longSound: LongSound.named(j['longSound']),
    kickSource: KickSource.named(j['kickSource']),
    latinVoice: LatinVoice.named(j['latinVoice']),
    growlEngine: GrowlEngine.named(j['growlEngine']),
    growlBass: GrowlBass.named(j['growlBass']),
    // (Saved before there was a choice: the main one, as a style of the
    // app has it.)
    kickEngine: j['kickEngine'] == null
        ? kMainKickEngine
        : KickEngine.named(j['kickEngine']),
    kickSound: KickSound3.named(j['kickSound']),
    kickFinish: KickFinish.named(j['kickFinish']),
    kickVowel: KickVowel.named(j['kickVowel']),
    dropMoves: DropMoves.named(j['dropMoves']),
    stepUp: StepUp.named(j['stepUp']),
    screech: j['screech'] == true,
    melody: KickMelody.values.firstWhere(
      (v) => v.name == j['melody'],
      orElse: () => KickMelody.song,
    ),
    power: KickPower.values.firstWhere(
      (v) => v.name == j['power'],
      orElse: () => KickPower.balanced,
    ),
    kickFlavor: j['kickFlavor'] is String
        ? j['kickFlavor'] as String
        : kAutoFlavor,
    flavorRhythm: j['flavorRhythm'] != false,
    designs: _known(DesignUse.fromJson(j['designs'])),
    extraGallops: ExtraGallops.named(j['extraGallops']),
    extraFav: j['extraFav'] != false,
    extraRow: j['extraRow'] != false,
  ).._readRange(j);

  /// Makes the user's kicks in [u] known here: they are found by name.
  static DesignUse? _known(DesignUse? u) {
    DesignRegistry.use(u);
    return u;
  }

  /// The saved kick tempo range. Settings saved before ranges existed, or a
  /// range that doesn't hold the kick tempo, get +-6 % (like a tempo picked
  /// by hand).
  void _readRange(Map j) {
    final lo = (j['minBpm'] as num?)?.toDouble();
    final hi = (j['maxBpm'] as num?)?.toDouble();
    if (lo != null &&
        hi != null &&
        lo <= targetBpm &&
        targetBpm <= hi &&
        lo >= 40 &&
        hi <= 320) {
      minBpm = lo;
      maxBpm = hi;
    }
  }
}

/// The settings of [like], a style of the app, for the kick or collection of
/// the user's called [name] ([ownStyleName]): everything that style does,
/// around the user's own kicks in their own rhythms.
ZaagOptions packOptions(String name, ZaagOptions like) {
  final o = ZaagOptions.fromJson(like.toJson())
    ..style = name
    ..kickFlavor = kAutoFlavor
    ..flavorRhythm = true
    ..latinVoice = LatinVoice.original
    ..pattern = ownPattern(name)
    ..groove = Groove.onBeat
    ..designs = null;
  if (o.fills == Fills.phrase) o.fills = Fills.some;
  return o;
}

/// The settings of the style [name] in the library [lib] ([presetLibrary]), or
/// of a kick of the user's by the style there it sounds like (in none of them:
/// by [or]). null: there is no such style.
ZaagOptions? styleFrom(
  Map<String, ZaagOptions> lib,
  String name,
  ZaagOptions or,
) =>
    lib[name] ??
    (DesignRegistry.own(name) == null
        ? null
        : packOptions(name, lib[DesignRegistry.soundsLike(name)] ?? or));

/// The style of the user's kick that plays some of the drops of an edit with
/// the settings [o] ([DesignMode.join]); null: none does.
ZaagOptions? joinedStyle(ZaagOptions o, Map<String, ZaagOptions> lib) =>
    switch (o.designs) {
      final u? when u.mode == DesignMode.join => styleFrom(
        lib,
        ownStyleName(u.ref),
        o,
      ),
      _ => null,
    };

/// Which of [n] drops such a style plays, for its [share] of them: one at
/// least, not all of them unless it is to, and spread over the edit.
Set<int> joinedDrops(int n, double share, int take) {
  if (n <= 0) return const {};
  var count = math.max(1, (share * n).round());
  if (share < 1 && n > 1) count = math.min(count, n - 1);
  // (Dice of its own: the planner's stay where they are.)
  final at = take == 0
      ? 0.5
      : (runSeed(take, n, 0x6B1C) % 1000).toDouble() / 1000;
  return {for (var i = 0; i < count; i++) ((i + at) * n / count).floor()};
}

/// All kicks of the user's an edit has: those of its settings [o], of the
/// styles mixed into it, and of its changes. null: none.
DesignUse? designsOf(
  ZaagOptions o, {
  List<ZaagOptions> mix = const [],
  ZaagEdits? edits,
}) {
  var out = o.designs;
  void add(DesignUse? u) {
    if (u != null) out = out?.plus(u) ?? u.as(null);
  }

  for (final m in mix) {
    add(m.designs);
  }
  add(edits?.designs);
  // (One that is only named: it is known here, or it is not there.)
  add(
    DesignRegistry.copies([
      o.style,
      for (final m in mix) m.style,
      if (edits != null) ...[
        ...editStyleNames(edits),
        for (final b in edits.parts.values) ?b.flavor,
        for (final k in edits.kicks.hits.values) ?k.snap?.own,
      ],
    ]),
  );
  return out;
}

// ---------------------------------------------------------------- tempo

class TempoPlan {
  final double speed; // playback speed factor for the song
  final int kicksPerBeat; // kicks per song beat (1 or 2; 1 for 3:2)

  /// Kick beats per song bar: 4 (x1), 8 (x2) or 6 (3:2, three kicks on
  /// every two song beats).
  final int perBar;

  /// How far the song's pitch moves, in semitones (0 = it keeps its pitch).
  /// Pitch-kept styles may take a big speed-up partly as whole semitones of
  /// resampling, which does less damage than time-stretching all of it;
  /// "sped up" mode resamples the whole speed change (a fractional shift).
  final double semitones;
  const TempoPlan(
    this.speed,
    this.kicksPerBeat, [
    this.semitones = 0,
    int? perBar,
  ]) : perBar = perBar ?? 4 * kicksPerBeat;

  /// Kick beats per song beat (1, 2 or 1.5).
  double get kickRatio => perBar / 4;
  double kickBpm(double songBpm) => songBpm * speed * kickRatio;
  String get ratioLabel => kickRatioLabel(perBar);

  /// The time-stretched part of [speed] (1 = no time-stretch at all).
  double get atempo => speed / math.pow(2, semitones / 12);

  /// Whether the song goes through a time-stretch (zaag_stretch.dart: it
  /// keeps each hit at its time / the ratio, so the beat grid scales with
  /// the speed as it does for a resample).
  bool get stretches => needsAtempo(atempo);

  @override
  String toString() =>
      'TempoPlan(speed ${speed.toStringAsFixed(4)}, $ratioLabel, '
      '${semitones.toStringAsFixed(2)} st, atempo ${atempo.toStringAsFixed(4)})';
}

/// How a kick ratio reads in the app: x1, x2, 3:2.
String kickRatioLabel(int perBar) => switch (perBar) {
  4 => 'x1',
  8 => 'x2',
  6 => '3:2',
  _ => '$perBar/4',
};

/// Whether a time-stretch by [ratio] is worth running. Resampling rates are
/// whole numbers, so a pure resample can be off by up to 1 / 88200 from the
/// exact ratio; a stretch that small is left out.
bool needsAtempo(double ratio) => (ratio - 1).abs() > 2e-5;

// Measured damage of an ffmpeg atempo time-stretch: the median round-trip
// log-spectral distance (dB) over 12 excerpts of 6 songs, as (ratio, dB).
// Slowing down does less damage than speeding up by the same factor.
final _stretchUp = [
  for (final (r, db) in const [
    (1.02, 2.85),
    (1.1, 4.71),
    (1.172, 5.61),
    (1.2, 5.93),
    (1.25, 6.23),
    (1.29, 6.45),
    (1.33, 6.64),
    (1.391, 6.92),
    (1.455, 7.13),
    (1.6, 7.81),
  ])
    (math.log(r), db),
];
final _stretchDown = [
  for (final (r, db) in const [(1 / 1.02, 2.85), (0.9, 3.48), (0.8, 4.0)])
    (-math.log(r), db),
];

/// Damage (dB) of time-stretching a song by [r]. Any stretch at all costs a
/// lot (2.5 dB and up; 2.85 dB at only 2 %), so leaving the song at its own
/// speed is worth moving the kick tempo a little. Between the measured
/// ratios it is linear in ln r; past the ends it keeps the last slope.
double stretchDamageDb(double r) {
  if (!(r > 0) || !r.isFinite) return double.infinity;
  final x = math.log(r);
  if (x == 0) return 0;
  final ax = x.abs();
  final pts = x > 0 ? _stretchUp : _stretchDown;
  if (ax < pts.first.$1) return 2.5 + (pts.first.$2 - 2.5) * ax / pts.first.$1;
  for (var i = 1; i < pts.length; i++) {
    if (ax <= pts[i].$1 || i == pts.length - 1) {
      final (x1, y1) = pts[i - 1];
      final (x2, y2) = pts[i];
      return y1 + (y2 - y1) * (ax - x1) / (x2 - x1);
    }
  }
  return pts.last.$2;
}

/// Cost of moving the kick tempo off the style's target, per unit of
/// |ln(kick / target)|. It is steeper than the damage table past a 10 %
/// stretch (about 8.3), so a song that needs a big stretch anyway keeps the
/// style's tempo (a 128 BPM song at 160 stays there).
const kickFlexCost = 18.0;

/// Extra cost of slowing a song down, per unit of |ln speed|: it drains the
/// song's energy, even though the stretch itself does less damage.
const slowDownCost = 13.5;

/// Cost of raising a pitch-kept song by one semitone to stretch it less
/// (only for speed-ups past [maxAtempo]).
const semitoneCost = 1.0;

/// The time-stretch that sounds fine ([TempoFeel.faster] goes further, for
/// the sake of its speed): 128 BPM to 160 is 1.25, and past that the damage
/// grows on most songs. Plans inside these limits win over any outside them.
const maxAtempo = 1.255;
const minAtempo = 0.8;

/// Pitch-kept styles raise the song by at most this many whole semitones,
/// so it still sounds like itself.
const maxSplitSemitones = 2;

/// [TempoFeel.faster]: a slow song under hard kicks loses the style, however
/// clean it stays. So a speed-up under [kFastSpeedUp] (at a kick tempo the
/// fast styles have, [kFastTempos], in step with it at others) costs [fastPushCost] per unit
/// of |ln|, more than any stretch. All of it is a stretch, past [maxAtempo]
/// too: if the song rose with the speed, its kicks would rise with it, and a
/// hard kick has to stay deep. The most it speeds up is [kFastReach] at
/// [kFastTempos], less under them and more over them, up to [kFastMax].
const kFastSpeedUp = 1.2, fastPushCost = 100.0;
const kFastTempos = (190.0, 200.0);
const kFastReach = 1.49, kFastMax = 1.6;

/// (Steeper than [kickFlexCost]: a song that reaches the tempo goes there.)
const fastFlexCost = 30.0;

/// How much more or less than there a kick tempo of [target] asks of a song:
/// 1 in [kFastTempos].
double _fastStep(double target) =>
    target >= kFastTempos.$1 && target <= kFastTempos.$2
    ? 1
    : target / kFastTempos.$1;

/// The most [TempoFeel.faster] speeds a song up for kicks at [target].
double fastReachAt(double target) =>
    (kFastReach * _fastStep(target)).clamp(1.0, kFastMax);

/// What a speed of [s] costs in [TempoFeel.faster] for being too slow at a
/// kick tempo of about [target].
double _fastPush(double s, double target) {
  final want = kFastSpeedUp * _fastStep(target);
  return s >= want ? 0 : fastPushCost * math.log(want / s);
}

/// The speeds a song may get for a kick tempo outside the normal ones (see
/// [kKickBpmRange]), and the most time-stretch in it: 1.5 is a stretch of 1.34
/// and [maxSplitSemitones].
const kFarSpeedMin = 0.75, kFarSpeedMax = 1.5;
const kFarAtempo = 1.35;

/// "Sped up" mode raises the pitch by at most this much; further up, the
/// bass leaves the kick's range.
const maxPitchUp = 5.0;

/// The tempo plan for [o]'s style (its kick tempo, range, feel and pitch
/// mode) on a song at [songBpm].
TempoPlan tempoPlanFor(double songBpm, ZaagOptions o) => chooseTempo(
  songBpm,
  o.targetBpm,
  feel: o.feel,
  minBpm: o.minBpm,
  maxBpm: o.maxBpm,
  pitchWithSpeed: o.pitchWithSpeed,
  ratio: o.ratio,
);

/// The extra cost of three kicks per two song beats over one or two: a
/// triplet feel changes the song more than a time-stretch of the same
/// cost. High enough that a 128 BPM song at 160 (x1 at 1.25, about 6.2) stays
/// classic: 3:2 at its own speed costs 18 ln(192/160) + 4 = 7.3.
const ratioCost = 4.0;

/// How a song at [songBpm] reaches a kick tempo near [target], anywhere in
/// [minBpm]..[maxBpm] (default +-6 %): one kick per song beat or two, the
/// song sped up or slowed down, and for pitch-kept styles possibly raised
/// by up to [maxSplitSemitones] whole semitones so it needs less
/// time-stretching. Auto picks the plan with the least measured damage
/// (see [stretchDamageDb]) plus costs for moving the kick tempo, slowing
/// the song down and shifting its pitch; a song whose own tempo (or double)
/// is in range plays at exactly its own speed. Full speed always plays one
/// kick per beat, half-time two, keep never changes the speed.
/// [pitchWithSpeed]: "sped up" mode, the pitch moves with the speed (at
/// most [maxPitchUp] semitones up). [ratio]: [TempoRatio.related] also
/// plays three kicks per two song beats when that lets the song keep its
/// speed for less (plus [ratioCost]); [TempoRatio.triplet] always does.
/// "Sped up" mode always plays one or two kicks per beat. Classic auto
/// plays 3:2 at the song's own speed when one or two kicks per beat would
/// need a stretch outside [minAtempo]..[maxAtempo] and 3:2 is in range.
TempoPlan chooseTempo(
  double songBpm,
  double target, {
  TempoFeel feel = TempoFeel.auto,
  double? minBpm,
  double? maxBpm,
  bool pitchWithSpeed = false,
  TempoRatio ratio = TempoRatio.classic,
}) {
  // A broken analysis must still give a playable plan.
  if (!(songBpm.isFinite && songBpm > 0 && target.isFinite && target > 0)) {
    return const TempoPlan(1, 1);
  }
  var lo = minBpm ?? target * 0.94, hi = maxBpm ?? target * 1.06;
  if (!(lo <= target && target <= hi)) {
    lo = target * 0.94;
    hi = target * 1.06;
  }
  if (pitchWithSpeed) ratio = TempoRatio.classic;
  // (Speed it up keeps the song's pitch, whatever plans it in the end.)
  final faster = feel == TempoFeel.faster && !pitchWithSpeed;
  final semis = faster ? 0 : maxSplitSemitones;
  if (feel == TempoFeel.faster) {
    // (Sped up already rises to the kick tempo; three kicks on two beats
    // has a search of its own.)
    if (pitchWithSpeed) {
      feel = TempoFeel.full;
    } else if (ratio == TempoRatio.triplet) {
      feel = TempoFeel.auto;
    } else {
      final p = _fasterTempo(songBpm, target, lo, hi);
      if (p != null) return p;
      feel = TempoFeel.auto;
    }
  }
  const triplets = TempoPlan(1, 1, 0, 6);
  if (feel == TempoFeel.keep) {
    final k = (songBpm * 2 - target).abs() < (songBpm - target).abs() ? 2 : 1;
    if (ratio == TempoRatio.triplet) return triplets;
    // Related: 3:2 when it lands closer to the target than one or two.
    if (ratio == TempoRatio.related &&
        math.log(songBpm * 1.5 / target).abs() <
            math.log(songBpm * k / target).abs()) {
      return triplets;
    }
    return TempoPlan(1, k);
  }
  final ks = switch (feel) {
    TempoFeel.full => const [1],
    TempoFeel.half => const [2],
    _ => const [1, 2],
  };
  if (pitchWithSpeed) return _pitchedTempo(songBpm, target, feel, ks, lo, hi);
  // Without the limits, auto keeps the speed change in the range it always
  // allowed; an explicit full / half-time may go as far as 0.5..2.
  final auto = feel == TempoFeel.auto;
  // (A kick tempo outside the normal ones: only what still sounds like the
  // song, whatever the feel; the kicks then fall short of the tempo.)
  final far = !kKickBpmRange.isNormal(target);
  final sMin = auto || far ? kFarSpeedMin : 0.5;
  final sMax = far
      ? kFarSpeedMax
      : auto
      ? 1.7
      : 2.0;
  if (ratio == TempoRatio.triplet) {
    for (final most in faster ? const [kFastReach, kFastMax] : [sMax]) {
      final p = _searchTempo(
        songBpm,
        target,
        const [1.5],
        lo,
        hi,
        sMin,
        most,
        semis: semis,
      );
      if (p != null) return p.$1;
    }
    return TempoPlan(
      (target / (songBpm * 1.5)).clamp(
        far ? kFarSpeedMin : 0.5,
        faster
            ? kFastMax
            : far
            ? kFarSpeedMax
            : 2.0,
      ),
      1,
      0,
      6,
    );
  }
  final found = _searchTempo(
    songBpm,
    target,
    [for (final k in ks) k.toDouble()],
    lo,
    hi,
    sMin,
    sMax,
    semis: semis,
  );
  if (ratio == TempoRatio.related) {
    // 3:2 only at the song's own speed: no stretch, no pitch change.
    final own = songBpm * 1.5;
    if (own >= lo - 1e-9 && own <= hi + 1e-9) {
      final cost = kickFlexCost * math.log(own / target).abs() + ratioCost;
      if (found == null || cost < found.$2 - 1e-9) return triplets;
    }
  }
  // Classic in auto, but no plan stays within the stretch limits (one or
  // two kicks per beat would stretch the song past [maxAtempo] or under
  // [minAtempo]): three kicks per two song beats at its own speed, when
  // that is in range, rather than a stretch that breaks the song up. (An
  // explicit full or half-time keeps its kicks per beat.)
  final p = found?.$1 ?? _plainTempo(songBpm, target, feel);
  if (ratio == TempoRatio.classic &&
      auto &&
      (p.atempo > maxAtempo + 1e-9 || p.atempo < minAtempo - 1e-9)) {
    final own = songBpm * 1.5;
    if (own >= lo - 1e-9 && own <= hi + 1e-9) return triplets;
  }
  return p;
}

// ------------------------------------------------------------ two songs

/// Two songs on one kick tempo (the two-song remix): every kick tempo in
/// the style's range ([ZaagOptions.minBpm]..[ZaagOptions.maxBpm], 0.05 BPM
/// steps) is tried; each song gets the plan [chooseTempo] makes for exactly
/// that tempo (one kick a beat or two, or 3:2 when the style's ratio allows
/// it), and the tempo where the two plans together cost least (stretch
/// damage, slowing down, semitones, 3:2, and the kick tempo's distance from
/// the style's) wins. Both plans keep their time-stretch within
/// [minAtempo]..[maxAtempo] (sped-up styles: at most [maxPitchUp]
/// semitones), and both play as many kick beats a song bar, so the bars
/// line up. Null when no tempo works for both.
({double bpm, TempoPlan a, TempoPlan b})? twoSongTempo(
  double aBpm,
  double bBpm,
  ZaagOptions o,
) {
  if (!(aBpm > 0 && bBpm > 0)) return null;
  final target = o.targetBpm;
  var lo = o.minBpm, hi = o.maxBpm;
  if (!(lo <= target && target <= hi)) {
    lo = target * 0.94;
    hi = target * 1.06;
  }
  final faster = o.feel == TempoFeel.faster;
  // (As for one song: a little over the range where that is their own speed,
  // or where nothing else joins them.)
  final top = hi;
  if (faster && !o.pitchWithSpeed) hi *= 1.06;
  final feels = o.feel == TempoFeel.auto || faster
      ? const [TempoFeel.full, TempoFeel.half]
      : [o.feel];
  final ratios = o.pitchWithSpeed
      ? const [TempoRatio.classic]
      : {o.ratio, if (o.ratio != TempoRatio.classic) TempoRatio.triplet};
  // The plans for one song at kick tempo [kick] and what each costs.
  List<(TempoPlan, double)> plans(double bpm, double kick) {
    final out = <(TempoPlan, double)>[];
    for (final f in feels) {
      for (final r in ratios) {
        // (Speed it up: only a stretch, up to where it goes on one song.)
        final stretch = faster && !o.pitchWithSpeed;
        final per = r == TempoRatio.triplet
            ? 6
            : f == TempoFeel.half
            ? 8
            : 4;
        final p = stretch
            ? TempoPlan(4 * kick / (bpm * per), per == 8 ? 2 : 1, 0, per)
            : chooseTempo(
                bpm,
                kick,
                feel: f,
                minBpm: kick,
                maxBpm: kick,
                pitchWithSpeed: o.pitchWithSpeed,
                ratio: r,
              );
        if ((p.kickBpm(bpm) - kick).abs() > 0.02) continue;
        if (o.pitchWithSpeed) {
          if (p.semitones.abs() > maxPitchUp + 1e-9) continue;
        } else if (p.atempo < minAtempo - 1e-9 ||
            p.atempo > (stretch ? kFastReach : maxAtempo) + 1e-9) {
          continue;
        }
        final s = p.speed;
        final cost =
            stretchDamageDb(p.atempo) +
            semitoneCost * p.semitones.abs() * (o.pitchWithSpeed ? 0.25 : 1) +
            (s < 1 ? slowDownCost * math.log(s).abs() : 0) +
            (faster && !o.pitchWithSpeed ? _fastPush(s, target) : 0) +
            (p.perBar == 6 ? ratioCost : 0);
        out.add((p, cost));
      }
    }
    return out;
  }

  ({double bpm, TempoPlan a, TempoPlan b})? best;
  var bestCost = double.infinity;
  var joins = false;
  final steps = ((hi - lo) / 0.05).floor();
  for (var i = 0; i <= steps; i++) {
    final kick = i == steps ? hi : lo + i * 0.05;
    final flex = kickFlexCost * math.log(kick / target).abs();
    final pa = plans(aBpm, kick), pb = plans(bBpm, kick);
    for (final (a, ca) in pa) {
      for (final (b, cb) in pb) {
        if (a.perBar != b.perBar) continue;
        if (kick > top + 1e-9 && joins && math.max(a.speed, b.speed) > 1.0005) {
          continue;
        }
        final c = ca + cb + flex;
        if (c < bestCost - 1e-9) {
          bestCost = c;
          best = (bpm: kick, a: a, b: b);
          joins = joins || kick <= top + 1e-9;
        }
      }
    }
  }
  return best;
}

/// How two keys sit together after a shift (the two-song remix).
enum KeyMatch { same, relative, neighbour, none }

/// The shift (whole semitones, -2..+2) that puts [follow] (sounding
/// [followSemis] semitones from its own key already) with [lead] (sounding
/// [leadSemis] from its own): the same or relative key first, the smallest
/// shift; then, unless [strict], a Camelot neighbour (the fourth or fifth,
/// same mode). The song's whole shift stays within [maxTotal] semitones.
/// No match: 0 and [KeyMatch.none].
(int, KeyMatch) twoSongShift(
  SongKey lead,
  SongKey follow, {
  double leadSemis = 0,
  double followSemis = 0,
  bool strict = false,
  double maxTotal = 2,
}) {
  final l = (lead.root + leadSemis.round()) % 12;
  KeyMatch? match(int s) {
    final f = ((follow.root + followSemis.round() + s) % 12 + 12) % 12;
    if (follow.minor == lead.minor) {
      if (f == l) return KeyMatch.same;
      if (!strict && ((f - l) % 12 == 7 || (f - l) % 12 == 5)) {
        return KeyMatch.neighbour;
      }
      return null;
    }
    // Relative: the minor key's root three semitones under the major's.
    final major = lead.minor ? f : l, minor = lead.minor ? l : f;
    return (major - minor) % 12 == 3 || (major - minor) % 12 == -9
        ? KeyMatch.relative
        : null;
  }

  for (final tier in [
    {KeyMatch.same, KeyMatch.relative},
    {KeyMatch.neighbour},
  ]) {
    for (final s in const [0, 1, -1, 2, -2]) {
      if ((followSemis + s).abs() > maxTotal + 1e-9) continue;
      final m = match(s);
      if (m != null && tier.contains(m)) return (s, m);
    }
  }
  return (0, KeyMatch.none);
}

/// Searches kick tempos in [lo]..[hi] (0.5 BPM steps, plus the ends, the
/// target and the song's own tempo) for each kick ratio in [ks] (kick
/// beats per song beat: 1, 2 or 1.5) and each semitone split. First only
/// plans whose time-stretch stays within [minAtempo]..[maxAtempo]; if
/// there are none, any speed in [sMin]..[sMax]. The best plan and its
/// cost, or null when nothing fits even then.
(TempoPlan, double)? _searchTempo(
  double songBpm,
  double target,
  List<double> ks,
  double lo,
  double hi,
  double sMin,
  double sMax, {
  int semis = maxSplitSemitones,
}) {
  final far = !kKickBpmRange.isNormal(target);
  TempoPlan? best;
  var bestCost = double.infinity;
  for (final limited in [true, false]) {
    void consider(double kick, double k, double s) {
      if (!limited && (s < sMin || s > sMax)) return;
      final flex = kickFlexCost * math.log(kick / target).abs();
      final slow = s < 1 ? slowDownCost * math.log(s).abs() : 0.0;
      for (var n = 0; n <= semis; n++) {
        // Semitones only take some of a big speed-up (one the stretch alone
        // can't do within [maxAtempo]) off the stretch: by the damage
        // table even a 1.15 speed-up would "gain" from +2 semitones and a
        // 2 % stretch, but the song would change key for little reason.
        if (n > 0 && s <= maxAtempo) break;
        final shift = math.pow(2, n / 12).toDouble();
        final r = s / shift;
        if (limited && (r < minAtempo || r > maxAtempo)) continue;
        if (far && r > kFarAtempo) continue;
        final cost = stretchDamageDb(r) + semitoneCost * n + flex + slow;
        if (cost < bestCost - 1e-9) {
          bestCost = cost;
          // 3:2 counts as one kick per beat, with six kick beats a bar.
          final perBar = (4 * k).round();
          best = TempoPlan(
            s,
            perBar % 4 == 0 ? perBar ~/ 4 : 1,
            n.toDouble(),
            perBar,
          );
        }
      }
    }

    for (final k in ks) {
      final own = songBpm * k;
      // The song's own tempo (or double) in range: no stretch at all.
      if (own >= lo - 1e-9 && own <= hi + 1e-9) consider(own, k, 1.0);
      final steps = ((hi - lo) * 2).floor();
      for (final kick in {
        target,
        lo,
        hi,
        for (var i = 0; i <= steps; i++) (lo * 2).ceilToDouble() / 2 + i * 0.5,
      }) {
        if (kick < lo - 1e-9 || kick > hi + 1e-9) continue;
        consider(kick, k, kick / own);
      }
    }
    final found = best;
    if (found != null) return (found, bestCost);
  }
  return null;
}

/// The plan of [TempoFeel.faster]: one or two kicks per song beat, whichever
/// lets the song speed up in [lo]..[hi] for the least (see [kFastSpeedUp]).
/// A range out of reach that way may take it to [kFastMax], and one out of
/// reach even then gets the kick tempo nearest to [target]. (A song a little
/// too fast for two kicks a beat comes down to them instead: far less than
/// such a stretch.) Null when the song would have to slow down a lot.
TempoPlan? _fasterTempo(double songBpm, double target, double lo, double hi) {
  TempoPlan? best;
  var bestCost = double.infinity;
  void consider(double s, int k) {
    if (s < 1 - 1e-9) return;
    final cost =
        stretchDamageDb(s) +
        fastFlexCost * math.log(songBpm * s * k / target).abs() +
        _fastPush(s, target);
    if (cost < bestCost - 1e-9) {
      bestCost = cost;
      best = TempoPlan(s, k);
    }
  }

  for (final top in [fastReachAt(target), kFastMax]) {
    for (final k in const [1, 2]) {
      final own = songBpm * k;
      // (A song a little over the range stays as fast as it is.)
      if (own >= lo - 1e-9 && own <= hi * 1.06 + 1e-9) consider(1, k);
      final steps = ((hi - lo) * 2).floor();
      for (final kick in {
        target,
        lo,
        hi,
        for (var i = 0; i <= steps; i++) (lo * 2).ceilToDouble() / 2 + i * 0.5,
      }) {
        if (kick < lo - 1e-9 || kick > hi + 1e-9) continue;
        if (kick / own <= top + 1e-9) consider(kick / own, k);
      }
    }
    if (best != null) return best;
    final two = hi / (songBpm * 2);
    if (two < 1 && two > 0.87) return TempoPlan(two, 2);
  }
  // Slower than the slowest kicks by itself, or faster than the fastest (then
  // only down to those).
  if (songBpm > hi) {
    final s = hi / songBpm;
    return s < minAtempo ? null : TempoPlan(s, 1);
  }
  double off(double kick) => math.log(kick / target).abs();
  final two = songBpm * 2;
  if (off(two) < off(songBpm * kFastMax)) {
    consider((target / two).clamp(1.0, kFastMax), 2);
  } else {
    consider(kFastMax, 1);
  }
  return best;
}

/// "Sped up" mode: the pitch moves with the speed, so there is no
/// time-stretch to weigh; the plan goes straight to the target, but never
/// more than [maxPitchUp] semitones up. Past that, a song too slow for the
/// range gets the rest as a time-stretch on top (at most [maxAtempo]), to
/// the kick tempo in range that costs least; if one kick per beat can't
/// reach it, two per beat are tried too (not with half feel). A song just
/// too fast for the range comes down to its top (at most a semitone). The
/// cheapest plan in range wins (stretch damage plus the kick tempo's
/// distance from the target); with none, the closest pitch-only one.
TempoPlan _pitchedTempo(
  double songBpm,
  double target,
  TempoFeel feel,
  List<int> ks,
  double lo,
  double hi,
) {
  TempoPlan pitched(double s, int k) =>
      TempoPlan(s, k, 12 * math.log(s) / math.ln2);
  final p = _plainTempo(songBpm, target, feel);
  final cap = math.pow(2, maxPitchUp / 12).toDouble();
  if (p.speed <= cap) return pitched(p.speed, p.kicksPerBeat);
  bool inRange(double kick) => kick >= lo - 1e-9 && kick <= hi + 1e-9;
  TempoPlan? best;
  var bestCost = double.infinity;
  void consider(TempoPlan tp, double kick) {
    final cost =
        stretchDamageDb(tp.atempo) +
        kickFlexCost * math.log(kick / target).abs();
    if (cost < bestCost - 1e-9) {
      bestCost = cost;
      best = tp;
    }
  }

  void tryK(int k) {
    final s = (target / (songBpm * k)).clamp(1.0, cap);
    final kick = songBpm * s * k;
    if (inRange(kick)) {
      consider(pitched(s, k), kick);
    } else if (kick < lo && s >= cap) {
      // Capped under the range: stretch the rest, to the kick tempo in
      // range that costs least.
      final steps = ((hi - lo) * 2).floor();
      for (final want in {
        target,
        lo,
        hi,
        for (var i = 0; i <= steps; i++) (lo * 2).ceilToDouble() / 2 + i * 0.5,
      }) {
        if (!inRange(want)) continue;
        final r = want / (songBpm * cap * k);
        if (r < 1 || r > maxAtempo + 1e-9) continue;
        consider(TempoPlan(cap * r, k, maxPitchUp), want);
      }
    }
  }

  for (final k in ks) {
    tryK(k);
  }
  if (best == null && !ks.contains(2) && feel != TempoFeel.half) tryK(2);
  if (best != null) return best!;
  // Still nothing: a song just too fast for the range at its own speed
  // comes down to the top of it, at most a semitone.
  for (final k in {...ks, if (feel != TempoFeel.half) 2}) {
    final s = hi / (songBpm * k);
    if (s < 1 && s >= math.pow(2, -1 / 12)) consider(pitched(s, k), hi);
  }
  if (best != null) return best!;
  // Nothing in range: the closest pitch-only plan, as before.
  var closest = pitched(cap, ks.first);
  var closestCost = double.infinity;
  for (final k in ks) {
    final s = (target / (songBpm * k)).clamp(1.0, cap);
    final kick = songBpm * s * k;
    final cost = (inRange(kick) ? 0 : 100) + math.log(kick / target).abs();
    if (cost < closestCost) {
      closestCost = cost;
      closest = pitched(s, k);
    }
  }
  return closest;
}

/// The plan straight to [target] (the planner before kick ranges): used by
/// "sped up" mode, and as the last resort when no kick tempo in range is
/// playable. Auto keeps the speed change small and leans towards speeding
/// up, since slowing a song down drains its energy.
TempoPlan _plainTempo(double songBpm, double target, TempoFeel feel) {
  final p = _straightTempo(songBpm, target, feel);
  if (kKickBpmRange.isNormal(target)) return p;
  final s = p.speed.clamp(kFarSpeedMin, kFarSpeedMax).toDouble();
  return TempoPlan(
    s,
    p.kicksPerBeat,
    s > maxAtempo ? maxSplitSemitones.toDouble() : 0,
  );
}

TempoPlan _straightTempo(double songBpm, double target, TempoFeel feel) {
  // Speed factors outside this range sound broken; a song far outside it
  // was probably detected at half or double its tempo.
  double fit(int k) => (target / (songBpm * k)).clamp(0.5, 2.0);
  switch (feel) {
    case TempoFeel.full:
      return TempoPlan(fit(1), 1);
    case TempoFeel.half:
      return TempoPlan(fit(2), 2);
    case TempoFeel.keep:
      final k = (songBpm * 2 - target).abs() < (songBpm - target).abs() ? 2 : 1;
      return TempoPlan(1, k);
    case TempoFeel.faster:
    case TempoFeel.auto:
      TempoPlan? best;
      var bestCost = double.infinity;
      for (final k in [1, 2]) {
        final s = target / (songBpm * k);
        if (s < 0.75 || s > 1.7) continue;
        final ls = math.log(s).abs();
        final cost = s < 1 ? ls * 2 : ls;
        if (cost < bestCost) {
          bestCost = cost;
          best = TempoPlan(s, k);
        }
      }
      if (best != null) return best;
      // Slow targets (slowtempo, downtempo) under a fast song: slow it down
      // as far as still sounds natural; the kicks land a bit above target.
      if (songBpm * 0.75 > target) {
        return TempoPlan(math.max(0.75, target / songBpm), 1);
      }
      return TempoPlan(
        fit(songBpm * 2 > target ? 1 : 2),
        songBpm * 2 > target ? 1 : 2,
      );
  }
}

// ---------------------------------------------------------------- kicks

/// Pitch class from a kick's file name: "KICK - False G 170", "ZAAG_KICK_1_E_160",
/// "Uptempo Kick 10 D# 200". null when the name has no note.
int? keyFromName(String name) {
  final base = name.replaceAll(RegExp(r'\.[A-Za-z0-9]+$'), '');
  final re = RegExp(r'(?:^|[ _\-])([A-G])([#b]?)(?:m|min|maj)?(?=$|[ _\-])');
  final m = re.allMatches(base).toList();
  if (m.isEmpty) return null;
  final g = m.last;
  var pc = const {
    'C': 0,
    'D': 2,
    'E': 4,
    'F': 5,
    'G': 7,
    'A': 9,
    'B': 11,
  }[g.group(1)!]!;
  if (g.group(2) == '#') pc++;
  if (g.group(2) == 'b') pc--;
  return pc % 12;
}

/// How alike a kick's low-passed tail must be to itself one period later
/// (the normalised autocorrelation, 0..1) for [detectKickKey] to name its
/// note.
const kickKeyMinCorr = 0.5;

/// The most (semitones) a kick's low end may glide between the two halves
/// of [detectKickKey]'s window for it to name a note.
const kickKeyMaxGlide = 3.0;

/// Fundamental pitch class of a kick's tail (where the "zaag" note rings),
/// for a kick whose name has no note: the period its low end (under about
/// 150 Hz: a distorted kick's strongest full-band period is often its
/// grit, not its sub) repeats at from 0.12 s on, when it clearly repeats
/// (at least [kickKeyMinCorr]); else the tail as it plays ([kickTailHz]
/// of the kick from [prepareKick]). Null when neither reads, and for a
/// tail that glides on through the window (more than [kickKeyMaxGlide]
/// between its halves): such a kick plays untuned and is picked last (a
/// wrong guess tuned it a few semitones off every chord).
int? detectKickKey(Float32List stereo, int sr) {
  int pcOf(double hz) =>
      ((12 * math.log(hz / 440) / math.ln2).round() + 69) % 12;
  int? tail() {
    final hz = kickTailHz(prepareKick(stereo, 0), sr);
    return hz == null ? null : pcOf(hz);
  }

  final a = (0.12 * sr).round();
  final b = math.min(stereo.length ~/ 2, (0.5 * sr).round());
  if (b - a < sr ~/ 10) return tail();
  final lp = [for (var i = 0; i < 4; i++) _Biquad.lowpass(150, 0.707, sr)];
  final x = Float64List(b - a);
  for (var i = 0; i < b; i++) {
    var v = (stereo[2 * i] + stereo[2 * i + 1]) * 0.5;
    for (final f in lp) {
      v = f.run(0, v);
    }
    if (i >= a) x[i - a] = v;
  }
  final lo = (sr / 160).floor(), hi = (sr / 30).ceil();
  // The period x[from..to) repeats at (Hz), when it clearly repeats.
  double? period(int from, int to) {
    if (to - from <= hi + sr ~/ 50) return null;
    final r = Float64List(hi + 1);
    for (var lag = lo; lag <= hi; lag++) {
      var s = 0.0, e0 = 0.0, e1 = 0.0;
      for (var i = from + lag; i < to; i++) {
        s += x[i] * x[i - lag];
        e0 += x[i] * x[i];
        e1 += x[i - lag] * x[i - lag];
      }
      r[lag] = e0 > 0 && e1 > 0 ? s / math.sqrt(e0 * e1) : 0;
    }
    var best = lo;
    for (var lag = lo; lag <= hi; lag++) {
      if (r[lag] > r[best]) best = lag;
    }
    if (r[best] < kickKeyMinCorr) return null;
    // The shortest period nearly as alike (a decaying tail repeats a
    // little less at twice its period: that is an octave under the note).
    for (var lag = lo + 1; lag < best; lag++) {
      if (r[lag] >= 0.9 * r[best] &&
          r[lag] >= r[lag - 1] &&
          r[lag] >= r[lag + 1]) {
        best = lag;
        break;
      }
    }
    return sr / best;
  }

  final whole = period(0, x.length);
  if (whole == null) return tail();
  // A tail that glides on through the window (130 Hz down to 50: some
  // tekk and oldschool kicks) has no note to name.
  final mid = x.length ~/ 2;
  final h1 = period(0, mid), h2 = period(mid, x.length);
  if (h1 != null &&
      h2 != null &&
      (12 * math.log(h1 / h2) / math.ln2).abs() > kickKeyMaxGlide) {
    return null;
  }
  return pcOf(whole);
}

/// A kick's sub balance: the 40-120 Hz RMS (4th-order band) minus the full
/// RMS, in dB, over 0.3 s from its loudest sample in the first 50 ms (the
/// centre channel). Kicks of one pool should sit close together here, or
/// one of them sounds thin (or boomy) next to the others.
double kickSubRatioDb(Float32List stereo, int sr) {
  final frames = stereo.length ~/ 2;
  if (frames == 0) return 0;
  var at = 0;
  var peak = -1.0;
  for (var i = 0; i < math.min(frames, (0.05 * sr).round()); i++) {
    final v = math.max(stereo[2 * i].abs(), stereo[2 * i + 1].abs());
    if (v > peak) {
      peak = v;
      at = i;
    }
  }
  final span = [(at, math.min(frames, at + (0.3 * sr).round()))];
  // The band's filters start at the kick's first sample, so they have
  // settled on what came before the peak.
  final sub = _spansDb(
    stereo,
    span,
    () => _band(40, 120, sr),
    mid: true,
    pre: at,
  );
  final full = _spansDb(stereo, span, () => <_Biquad>[], mid: true);
  return sub - full;
}

/// A kick's tonal top: the strongest partial from 150 Hz to 4 kHz over its
/// first [seconds] (the mid channel), as semitones above the tail note
/// [kickPc]
/// (mod 12) and its level against the kick's strongest bin from 25 Hz, dB.
({double interval, double db}) kickTop(
  Float32List stereo,
  int sr,
  int kickPc, {
  double seconds = 0.3,
}) {
  const n = 16384;
  final re = Float64List(n), im = Float64List(n);
  final frames = stereo.length ~/ 2;
  final len = math.min(n, (seconds * sr).round());
  for (var i = 0; i < len && i < frames; i++) {
    final v = (stereo[2 * i] + stereo[2 * i + 1]) * 0.5;
    re[i] = v * (0.5 - 0.5 * math.cos(2 * math.pi * i / len));
  }
  Fft(n).run(re, im);
  final m = Float64List(n ~/ 2);
  for (var k = 0; k < n ~/ 2; k++) {
    m[k] = math.sqrt(re[k] * re[k] + im[k] * im[k]);
  }
  final bin = sr / n;
  final hi = math.min(n ~/ 2 - 2, (4000 / bin).ceil());
  var mx = 0.0;
  for (var k = (25 / bin).floor(); k < hi; k++) {
    mx = math.max(mx, m[k]);
  }
  // Only a real peak counts: a pitch-swept kick's skirt falls all the way
  // through 150 Hz, and its edge bin is no partial (interpolating there
  // runs off to a made-up pitch, or NaN).
  final lo = (150 / bin).floor() + 1;
  var bk = -1;
  for (var k = lo; k < hi; k++) {
    if (m[k] >= m[k - 1] && m[k] >= m[k + 1] && (bk < 0 || m[k] > m[bk])) {
      bk = k;
    }
  }
  if (bk < 0 || mx <= 0 || m[bk] <= 0) return (interval: 0, db: -120);
  // Parabolic interpolation on the log magnitudes: the bins are 2.7 Hz
  // apart, a third of a semitone near 150 Hz.
  final a = math.log(m[bk - 1] + 1e-12),
      c = math.log(m[bk] + 1e-12),
      d = math.log(m[bk + 1] + 1e-12);
  final den = a - 2 * c + d;
  final delta = den < 0 ? (0.5 * (a - d) / den).clamp(-0.5, 0.5) : 0.0;
  final midi = 12 * math.log((bk + delta) * bin / 440) / math.ln2 + 69;
  return (
    interval: ((midi - kickPc) % 12 + 12) % 12,
    db: 20 * math.log(m[bk] / mx) / math.ln10,
  );
}

/// How late a kick's sub comes in and how gritty its top is (the centre
/// channel, from its first sound): [subMs], when its sub (under 90 Hz, in
/// 10 ms windows) first comes within 6 dB of its loudest (in its first
/// 0.6 s), and [topDb], its 1-4 kHz against that sub over its first 0.3 s.
/// The installed slow kicks: 03 F# / 04 G 5 ms and -9 to -10 dB, 10 F
/// 180 ms and -10.5 dB, 11 F# 155 ms and +7 dB, 01 B 105 ms and -1 dB,
/// 12 G# 110 ms and -1.6 dB.
({double subMs, double topDb}) kickGrit(Float32List stereo, int sr) {
  final frames = stereo.length ~/ 2;
  var s0 = 0;
  while (s0 < frames &&
      stereo[2 * s0].abs() < 0.003 &&
      stereo[2 * s0 + 1].abs() < 0.003) {
    s0++;
  }
  final hop = (0.005 * sr).round(), win = (0.01 * sr).round();
  final n = math.min(frames - s0, (0.6 * sr).round());
  if (n < 2 * win) return (subMs: 0, topDb: -60);
  final sub = [_Biquad.lowpass(90, 0.707, sr), _Biquad.lowpass(90, 0.707, sr)];
  final top = [
    _Biquad.highpass(1000, 0.707, sr),
    _Biquad.highpass(1000, 0.707, sr),
    _Biquad.lowpass(4000, 0.707, sr),
    _Biquad.lowpass(4000, 0.707, sr),
  ];
  final ps = Float64List(n), pt = Float64List(n);
  for (var i = 0; i < n; i++) {
    final m = (stereo[2 * (s0 + i)] + stereo[2 * (s0 + i) + 1]) * 0.5;
    var a = m, b = m;
    for (final f in sub) {
      a = f.run(0, a);
    }
    for (final f in top) {
      b = f.run(0, b);
    }
    ps[i] = a * a;
    pt[i] = b * b;
  }
  final ws = <double>[], wt = <double>[];
  for (var i = 0; i + win <= n; i += hop) {
    var a = 0.0, b = 0.0;
    for (var j = i; j < i + win; j++) {
      a += ps[j];
      b += pt[j];
    }
    ws.add(a / win + 1e-14);
    wt.add(b / win + 1e-14);
  }
  final peak = ws.reduce(math.max);
  final at = ws.indexWhere((v) => v >= peak / 3.981); // -6 dB
  final early = math.min(ws.length, (0.3 * sr / hop).round());
  var a = 0.0, b = 0.0;
  for (var i = 0; i < early; i++) {
    a += ws[i];
    b += wt[i];
  }
  return (subMs: at * hop * 1000 / sr, topDb: 10 * math.log(b / a) / math.ln10);
}

/// Whether a kick sounds gritty and late under the Latin zaag style
/// ([ZaagOptions.kickSub]): its top ([kickGrit]) plus 3 dB for every
/// 100 ms its sub comes in late above -2 dB. Of the installed slow kicks
/// 01 B (+2.4), 05 G# (+2.9), 06 F (+3.6), 11 F# (+11.7) and 12 G# (+1.7)
/// are; 02 A# (-5.2), 03 F# (-9.8), 04 G (-8.6) and 10 F (-5.1) are not.
bool kickGritty(Float32List stereo, int sr) {
  final g = kickGrit(stereo, sr);
  return g.topDb + 0.03 * g.subMs > kGritMaxDb;
}

/// See [kickGritty].
const kGritMaxDb = -2.0;

/// Whether a kick's tonal top rubs against the note it plays, on every
/// chord: within 12 dB of its body and a semitone, tritone or major 7th
/// above the tail (the intervals [planKicks] keeps build kicks off).
/// Re-tuning moves top and tail together, so no note fixes it. 12 dB, not
/// less: a tritone top about 11 dB down (Slow Kick 07 and 08) still sounds
/// as a second note against every chord.
bool kickTopRubs(Float32List stereo, int sr, int? kickPc) {
  if (kickPc == null || stereo.length < 2 * (0.05 * sr).round()) return false;
  final t = kickTop(stereo, sr, kickPc);
  if (!t.interval.isFinite || !t.db.isFinite) return false;
  final r = t.interval.round() % 12;
  return t.db >= -12 && (r == 1 || r == 6 || r == 11);
}

/// Whether a kick's tonal top fits the key's chords (for the pool, see
/// poolCandidates): no top within [kTopFitDb] of its body, over its first
/// 0.3 s or its first 0.1 s (the attack, where a top sounds loudest), a
/// whole step (a 2nd or 9th) above its tail, nor a major third in a minor
/// key ([minor]) or a minor third in a major one. Of the installed slow
/// kicks, in a minor key, 02 A# (a 9th) and 03 F# (a major third at 0 dB
/// in the attack) do not. A kick with no note fits.
bool kickTopFits(
  Float32List stereo,
  int sr,
  int? kickPc, {
  required bool minor,
}) {
  if (kickPc == null || stereo.length < 2 * (0.1 * sr).round()) return true;
  for (final s in const [0.3, 0.1]) {
    final t = kickTop(stereo, sr, kickPc, seconds: s);
    if (!t.interval.isFinite || !t.db.isFinite || t.db < kTopFitDb) continue;
    final r = t.interval.round() % 12;
    if (r == 2 || r == (minor ? 4 : 3)) return false;
  }
  return true;
}

/// See [kickTopFits].
const kTopFitDb = -6.0;

/// Semitones to move a kick in [kickPc] to the song root, in -6..+5.
int tuneSemitones(int kickPc, int songRoot) =>
    ((songRoot - kickPc + 6) % 12 + 12) % 12 - 6;

/// Semitones that take a kick of note [kickPc] to [notePc] (plus [extra],
/// the "sped up" fraction), keeping the tail between D1 and C#2 (37-69 Hz).
/// Zaag kick tails sit in octave 1 (39-58 Hz); tuned lower than D1 they
/// stop sounding like a note and only rattle ("brrr"), higher they thin out.
/// Every kick plays a note in the same octave: on C1 or C#1 (33-35 Hz) most
/// speakers leave only the third harmonic, a fifth up, and the line jumps
/// most of an octave to its next note.
double kickTuning(int kickPc, int notePc, [double extra = 0]) {
  var s = tuneSemitones(kickPc, notePc) + extra;
  while (kickPc + s < 1.5) {
    s += 12;
  }
  while (kickPc + s > 13.5) {
    s -= 12;
  }
  return s;
}

/// [base] (from [kickTuning]) plus a riff / dive [rise], kept playable: never
/// below D1 (dives flatten out there), riffs above G2 drop an octave. From
/// a base under D1 (C1 or C#1, see [kickTuning]) a fall goes from the
/// octave above, where the planner puts its tails (D1..C#2, see tailOf in
/// [planKicks]); the other hits of its figure go there too ([KickHit.lift],
/// see [liftFigure]), so the figure keeps its intervals. A climb goes from
/// the base itself: C1 to G1 is the planned fifth (from C2 it would be a
/// twelfth).
double kickTuningWithRise(int kickPc, double base, int rise) {
  if (rise < 0 && kickPc + base < 1.5) base += 12;
  var s = base + rise;
  if (kickPc + s > 19.5) s -= 12;
  return math.max(s, math.min(2.0, kickPc + base) - kickPc);
}

/// How many frames a kick on [hz] (null: unknown, taken as the lowest kick
/// note) fades over when the next kick cuts it after [len] frames: a period
/// of its note, never under [kChokeFade] nor over a third of [len].
int chokeFadeFrames(double? hz, int len, int sr) {
  final period = sr / (hz != null && hz > 20 ? hz : 37.0);
  final least = (kChokeFade * sr).round();
  return math.max(1, math.max(least, math.min(period.round(), len ~/ 3)));
}

/// Re-pitches by resampling (zaag kicks are meant to be pitched this way;
/// the tail note follows) and trims leading silence. Peak-normalised.
Float32List prepareKick(Float32List stereo, double semitones) {
  var frames = stereo.length ~/ 2;
  var start = 0;
  while (start < frames &&
      stereo[2 * start].abs() < 0.003 &&
      stereo[2 * start + 1].abs() < 0.003) {
    start++;
  }
  stereo = _removeDc(stereo, start);
  frames = stereo.length ~/ 2;
  start = 0;
  final r = math.pow(2, semitones / 12).toDouble();
  final outFrames = ((frames - start) / r).floor();
  final out = Float32List(math.max(0, outFrames) * 2);
  var peak = 0.0;
  // A windowed sinc, its cutoff at the lower of the two rates: pitching a
  // kick up no longer folds its top back as grit. At 0 semitones every
  // position is a whole frame, where it gives the frame itself.
  const half = 16; // frames each side at full band
  final cut = r > 1 ? 0.94 / r : 1.0;
  final reach = (half / cut).ceil();
  for (var n = 0; n < outFrames; n++) {
    final pos = start + n * r;
    final i = pos.floor();
    final f = pos - i;
    if (f == 0) {
      for (var c = 0; c < 2; c++) {
        final v = stereo[i.clamp(0, frames - 1) * 2 + c];
        out[2 * n + c] = v;
        peak = math.max(peak, v.abs());
      }
      continue;
    }
    var l = 0.0, rr = 0.0, sum = 0.0;
    for (var k = -reach + 1; k <= reach; k++) {
      final d = k - f; // frames from the position
      final u = d / reach;
      if (u <= -1 || u >= 1) continue;
      final x = math.pi * d * cut;
      final w =
          (x.abs() < 1e-9 ? 1.0 : math.sin(x) / x) *
          (0.42 +
              0.5 * math.cos(math.pi * u) +
              0.08 * math.cos(2 * math.pi * u));
      final j = (i + k).clamp(0, frames - 1) * 2;
      l += w * stereo[j];
      rr += w * stereo[j + 1];
      sum += w;
    }
    if (sum != 0) {
      l /= sum;
      rr /= sum;
    }
    out[2 * n] = l;
    out[2 * n + 1] = rr;
    peak = math.max(peak, math.max(l.abs(), rr.abs()));
  }
  if (peak > 0) {
    for (var i = 0; i < out.length; i++) {
      out[i] /= peak;
    }
  }
  return out;
}

/// The kick from frame [start] on, without DC: its running mean (a 60 ms
/// triangle, centred) taken off. Several kick samples end in a long flat
/// offset (up to full scale) instead of silence; choked by the next hit it
/// turns into a low thump, and it eats level the kick's real body should
/// get. A centred mean leaves the attack where it was (no phase shift)
/// and passes everything from 28 Hz up (the lowest kick note is 37 Hz)
/// within 0.2 dB; a one-pole high-pass gentle enough for the body leaves
/// a slow tail after each jump of the offset.
Float32List _removeDc(Float32List stereo, int start) {
  final frames = math.max(0, stereo.length ~/ 2 - start);
  final out = Float32List(frames * 2);
  // Kicks are decoded at 44.1 kHz (the render rate); elsewhere the window
  // is only a little longer or shorter.
  const half = 661; // 15 ms each side: two 30 ms boxcars, a 60 ms triangle
  final sum = Float64List(frames + 1);
  final box = Float64List(frames);
  double boxMean(int i) {
    final a = math.max(0, i - half), b = math.min(frames, i + half + 1);
    return (sum[b] - sum[a]) / (b - a);
  }

  for (var c = 0; c < 2; c++) {
    final x = [for (var n = 0; n < frames; n++) stereo[2 * (start + n) + c]];
    for (var n = 0; n < frames; n++) {
      sum[n + 1] = sum[n] + x[n];
    }
    for (var n = 0; n < frames; n++) {
      box[n] = boxMean(n);
    }
    for (var n = 0; n < frames; n++) {
      sum[n + 1] = sum[n] + box[n];
    }
    // Faded in over the first 30 ms: at the very start the "mean" is the
    // attack's own first half-cycle, and taking it off would put a step
    // there. The DC offsets this is for sit in the tail.
    for (var n = 0; n < frames; n++) {
      final ramp = math.min(1.0, n / (2 * half));
      out[2 * n + c] = x[n] - boxMean(n) * ramp;
    }
  }
  return out;
}

/// The frequency (Hz) of a kick's ringing tail, 30-250 Hz, between 0.12
/// and 0.45 s (less for a short one): the shortest period its low end
/// (under 300 Hz, at a quarter of the rate) repeats at (YIN, threshold
/// 0.2), so a strong second harmonic never reads as the note. Null when it
/// doesn't ring there (a clap, a too short sound).
double? kickTailHz(Float32List stereo, int sr) {
  const dec = 4;
  final frames = stereo.length ~/ 2;
  final a = math.min((0.12 * sr).round(), frames ~/ 4);
  final b = math.min((0.45 * sr).round(), frames);
  if (b - a < (0.08 * sr).round()) return null;
  final lp = [_Biquad.lowpass(300, 0.707, sr), _Biquad.lowpass(300, 0.707, sr)];
  final x = <double>[];
  for (var i = 0; i < b; i++) {
    var v = (stereo[2 * i] + stereo[2 * i + 1]) * 0.5;
    for (final f in lp) {
      v = f.run(0, v);
    }
    if (i >= a && (i - a) % dec == 0) x.add(v);
  }
  final r = sr / dec;
  final lo = (r / 250).floor(), hi = (r / 30).ceil();
  final w = x.length - hi - 1;
  if (w < (0.04 * r).round()) return null;
  final d = Float64List(hi + 2);
  for (var tau = 1; tau <= hi + 1; tau++) {
    var s = 0.0;
    for (var i = 0; i < w; i++) {
      final e = x[i] - x[i + tau];
      s += e * e;
    }
    d[tau] = s;
  }
  // Cumulative mean normalised difference; the first dip under 0.2, at
  // its bottom.
  var run = 0.0;
  final dn = Float64List(hi + 2);
  for (var tau = 1; tau <= hi + 1; tau++) {
    run += d[tau];
    dn[tau] = run > 0 ? d[tau] * tau / run : 1;
  }
  for (var tau = math.max(2, lo); tau <= hi; tau++) {
    if (dn[tau] < 0.2) {
      while (tau < hi && dn[tau + 1] < dn[tau]) {
        tau++;
      }
      // Parabolic interpolation of the dip.
      final y0 = dn[tau - 1], y1 = dn[tau], y2 = dn[tau + 1];
      final den = y0 - 2 * y1 + y2;
      final t = den > 0 ? tau + 0.5 * (y0 - y2) / den : tau.toDouble();
      return r / t;
    }
  }
  return null;
}

/// The most of the sine's level (see [kickSubLayer]) the kick's own low
/// end may have where a late sine starts.
const _subStartMax = 0.1;

/// [stereo] (a prepared kick, see [prepareKick]) with a sine sub from its
/// attack on ([ZaagOptions.kickSub]). Slow kicks often swell their sub in
/// late: the hit is a mid "click" for 100-200 ms (an 8th note) and a 16th
/// roll never reaches the sub at all. The reference's kick is a near pure
/// sine at full level within about 17 ms.
///
/// The kick's own low end (under 1.5 times its tail note, zero phase) is
/// followed to the first cycle that rings within 1.5 dB of its loudest,
/// and from there to the first that is also on its note, within 20 cents
/// of the tail ([kickTailHz]): [t_x], an upward zero crossing. (A swelling
/// sub's first full swings run long: up to two semitones under the note.)
/// Before it, that low end is replaced
/// by a sine at the level of that cycle, on the tail's note: from about
/// 1.6 times the note, falling onto it in a few ms (the reference's attack:
/// one cycle near 70 Hz, then the note) and on it from 30 ms at the
/// latest, timed so it lands in phase with the kick's own cycle at [t_x]
/// and starts on a zero crossing (no click). When no such fall lands it,
/// the sine starts up to a cycle late (the kick's own low end plays until
/// then). Over that cycle it crossfades into the kick's own low end, which
/// plays on as it is (its pitch, its fall, its gate). The kick's top (its
/// click and body) is left as it is. A kick whose low end is full from
/// the start, or that has no ringing tail, comes back as it is.
///
/// A sine that starts after the hit starts where the kick's own low end
/// is near a zero crossing too (within [_subStartMax] of the sine's
/// level), and the two crossfade over 1 ms: the low end it replaces is
/// never cut off mid-swing.
Float32List kickSubLayer(Float32List stereo, int sr) {
  final frames = stereo.length ~/ 2;
  final f0 = kickTailHz(stereo, sr);
  if (f0 == null) return stereo;
  // The low end, zero phase (forward and back through a 4th-order
  // low-pass): taking it off leaves the rest of the kick in place.
  final fc = (1.5 * f0).clamp(55.0, 260.0);
  final lp = Float64List(frames);
  for (var i = 0; i < frames; i++) {
    lp[i] = (stereo[2 * i] + stereo[2 * i + 1]) * 0.5;
  }
  for (var pass = 0; pass < 2; pass++) {
    final fs = [_Biquad.lowpass(fc, 0.707, sr), _Biquad.lowpass(fc, 0.707, sr)];
    for (var n = 0; n < frames; n++) {
      final i = pass == 0 ? n : frames - 1 - n;
      var v = lp[i];
      for (final f in fs) {
        v = f.run(0, v);
      }
      lp[i] = v;
    }
  }
  // Its cycles: upward zero crossings, and each cycle's peak.
  final period = sr / f0;
  final zs = <double>[];
  for (var i = 1; i < frames; i++) {
    if (lp[i - 1] < 0 && lp[i] >= 0) {
      zs.add(i - lp[i] / (lp[i] - lp[i - 1]));
    }
  }
  final cyc = <({double z, double p, double amp})>[];
  for (var k = 0; k + 1 < zs.length; k++) {
    final p = zs[k + 1] - zs[k];
    if (p < 0.6 * period || p > 1.6 * period) continue;
    var amp = 0.0;
    for (var i = zs[k].ceil(); i < zs[k + 1] && i < frames; i++) {
      amp = math.max(amp, lp[i].abs());
    }
    cyc.add((z: zs[k], p: p, amp: amp));
  }
  final early = [
    for (final c in cyc)
      if (c.z < 0.5 * sr) c,
  ];
  if (early.isEmpty) return stereo;
  final full = early.map((c) => c.amp).reduce(math.max);
  // The first cycle at full level (-1.5 dB): a kick whose low end is full
  // from the start (within a cycle and a bit) has nothing to fill.
  final first = early.firstWhere((c) => c.amp >= full * 0.84);
  if (first.z < 1.2 * period) return stereo;
  // The handover: from there on, the first cycle at full level on the
  // note; failing that, the first on the note at -4.5 dB, then that first
  // full one.
  bool onNote(({double z, double p, double amp}) c) =>
      c.z >= first.z && (1200 * math.log(period / c.p) / math.ln2).abs() <= 20;
  final x =
      early.where((c) => c.amp >= full * 0.84 && onNote(c)).firstOrNull ??
      early.where((c) => c.amp >= full * 0.6 && onNote(c)).firstOrNull ??
      first;
  final tx = x.z / sr;
  // The sine: f(t) = f0 (1 + b e^(-(t - ts) / tau)) from ts on. Its phase
  // over [ts, tx] must come to a whole number of half cycles, so it starts
  // on a zero crossing and meets the kick's cycle at tx rising through 0:
  // a whole number of cycles when the kick's own low end starts upward at
  // ts, a half more when it starts downward, so the sine pushes the same
  // way as the low end it replaces (the other way, the two cancel in the
  // first 20 ms). It's on the note from 30 ms (the fall within 0.8 %, 14
  // cents, there). The shape closest to b 0.6, tau 6 ms, ts 0 that does
  // it.
  final quarter = math.max(1, (0.25 * period).round());
  double lobe(int i0) {
    var s = 0.0;
    for (var i = i0; i < math.min(frames, i0 + quarter); i++) {
      s += lp[i];
    }
    return s;
  }

  // The sine's level: the kick's own low end at [tx] counts its second
  // harmonic too (an octave up, still sub), which a lone sine lacks: the
  // sine gets the power of both (up to 3 dB more than the fundamental's).
  final band = [
    _Biquad.lowpass(2.5 * f0, 0.707, sr),
    _Biquad.lowpass(2.5 * f0, 0.707, sr),
  ];
  final w0 = x.z.round(), w1 = math.min(frames, (x.z + 3 * x.p).round());
  var eBand = 0.0, eFund = 0.0;
  for (var i = 0; i < w1; i++) {
    var v = (stereo[2 * i] + stereo[2 * i + 1]) * 0.5;
    for (final f in band) {
      v = f.run(0, v);
    }
    if (i >= w0) {
      eBand += v * v;
      eFund += lp[i] * lp[i];
    }
  }
  final level = eFund > 0
      ? x.amp * math.sqrt(eBand / eFund).clamp(1.0, math.sqrt2)
      : x.amp;

  // A late start (ts > 0) only where the kick's own low end is near a zero
  // crossing (within [_subStartMax] of the sine's level): it fades out
  // over 1 ms there, and taking a swing off that fast dents the low end.
  final maxTs = math.min(period, 0.6 * x.z) / sr;
  var best = (b: 0.6, tau: 0.006, ts: 0.0, half: 0.0, cost: double.infinity);
  for (var ts = 0.0; ts <= maxTs + 1e-9; ts += 0.0001) {
    final its = (ts * sr).round();
    if (its > 0 && lp[math.min(its, frames - 1)].abs() > _subStartMax * level) {
      continue;
    }
    final half = lobe(its) < 0 ? 0.5 : 0.0;
    final d = tx - ts;
    for (var b = 0.0; b <= 1.2 + 1e-9; b += 0.05) {
      for (var tau = 0.003; tau <= 0.008 + 1e-9; tau += 0.00025) {
        if (b * math.exp(-(0.03 - ts) / tau) > 0.008) continue;
        final cycles = f0 * (d + b * tau * (1 - math.exp(-d / tau))) - half;
        final miss = (cycles - cycles.round()).abs();
        final cost =
            miss * 100 +
            (b - 0.6).abs() * 0.5 +
            (tau - 0.006).abs() * 20 +
            ts * 30;
        if (cost < best.cost) {
          best = (b: b, tau: tau, ts: ts, half: half, cost: cost);
        }
      }
    }
  }
  final b = best.b, tau = best.tau, ts = best.ts;
  double cyclesTo(double t) =>
      f0 * ((t - ts) + b * tau * (1 - math.exp(-(t - ts) / tau)));
  final total = cyclesTo(tx);
  // The sine's phase in cycles: 0 at tx (where the kick's cycle starts).
  double phaseAt(double t) => cyclesTo(t) - total;
  final i0 = (ts * sr).round();
  final fadeIn = math.max(1, (0.001 * sr).round());
  final xEnd = math.min(frames.toDouble(), x.z + x.p);
  final next = cyc.indexOf(x) + 1 < cyc.length ? cyc[cyc.indexOf(x) + 1] : x;
  final out = Float32List.fromList(stereo);
  for (var i = i0; i < xEnd.ceil() && i < frames; i++) {
    double sine;
    double keep; // how much of the kick's own low end stays
    if (i < x.z) {
      // From ts the sine fades in as the kick's own low end fades out (a
      // crossfade: the low end is lp (1 - g) + g sine).
      final u = math.min(1.0, (i - i0) / fadeIn);
      final g = 0.5 - 0.5 * math.cos(math.pi * u);
      sine = level * math.sin(2 * math.pi * phaseAt(i / sr));
      keep = 1 - g;
    } else {
      // The kick's own cycle, in phase: crossfade into it.
      final u = (i - x.z) / x.p;
      final amp = level + (next.amp - level) * u;
      sine = amp * math.sin(2 * math.pi * u);
      keep = 0.5 - 0.5 * math.cos(math.pi * u);
    }
    final d = (sine - lp[i]) * (1 - keep);
    out[2 * i] += d;
    out[2 * i + 1] += d;
  }
  return out;
}

// ---------------------------------------------------------------- plan

/// The bass (under 110 Hz) of a raw kick's first 20 to 120 ms against all
/// of it there, dB: near 0 for one that hits with its bass.
double kickBassAtHit(Float32List stereo, int sr) {
  final lp = [_Biquad.lowpass(110, 0.707, sr), _Biquad.lowpass(110, 0.707, sr)];
  final a = (0.02 * sr).round();
  final b = math.min(stereo.length ~/ 2, (0.12 * sr).round());
  var low = 0.0, all = 1e-12;
  for (var i = 0; i < b; i++) {
    final x = (stereo[2 * i] + stereo[2 * i + 1]) * 0.5;
    var v = x;
    for (final f in lp) {
      v = f.run(0, v);
    }
    if (i < a) continue;
    low += v * v;
    all += x * x;
  }
  return 10 * math.log(low / all + 1e-12) / math.ln10;
}

/// How hard a raw kick hits: its click (1 to 6 kHz, the first 40 ms)
/// against the whole of its first 300 ms, dB. -7 to -11 for a hard one,
/// under -13 for a dull one.
double kickHardnessDb(Float32List stereo, int sr) {
  final band = _band(1000, 6000, sr);
  final n = math.min(stereo.length ~/ 2, (0.3 * sr).round());
  var open = 1e-12, all = 1e-12;
  for (var i = 0; i < n; i++) {
    final x = (stereo[2 * i] + stereo[2 * i + 1]) * 0.5;
    var v = x;
    for (final f in band) {
      v = f.run(0, v);
    }
    if (i < 0.04 * sr) open += v * v / (0.04 * sr);
    all += x * x / n;
  }
  return 10 * math.log(open / all) / math.ln10;
}

/// How much further over the song a long kick that sings may stand while it
/// holds ([HoldMix.steady]), dB: 11 dB with [KickPower.front], as in the
/// drops that are about it.
const kHighOverDb = 4.5;

/// The same for a long tekk kick: it leads its drops where in the other
/// styles the high ones do, and at a plain long kick's level those bars
/// were quieter than the kicks around them.
const kTekkOverDb = 2.0;

/// The tekk beat ([strikeTekkBeat]) leads in its drops, all of it: how much
/// further than the style's older kick its hits stand over the song, and
/// its mids over the voice before they are cut for it, dB. (Its knock is in
/// the voice's range.)
const kTekkLeadDb = 9.5, kTekkMidDb = 14.0;

/// The furthest the level by ear moves a kick, dB, and the tekk beat: it
/// stands far over the song on purpose, and has no quiet part that would be
/// turned up with it.
const kKickCorrMax = 3.0, kTekkCorrMax = 10.0;

/// How much of its duck the song keeps while a tekk kick's bass plays, up to
/// the next kick (0 to 1): it stays back under the whole beat, where it would
/// come up over the bass and dip again on every hit.
const kTekkDuckStay = 0.5;

/// How much louder than -9 dBFS RMS the tekk beat's drops are mastered, dB: a
/// kick this even has hardly a peak for the limiter to catch. (To the ear no
/// louder than any style may be, see [kMasterMaxK].)
const kTekkMasterDb = 1.5;

/// The parts another style plays in an edit of the tekk beat: how far under
/// its drops they may be to the ear, dB, how much they are turned up for it
/// at most, and how far over their own style's level their kicks may stand
/// over the song (which the lead of the tekk beat would push them past).
const kTekkOthersDb = 2.0, kTekkOthersMaxDb = 8.0, kTekkOthersOverDb = 2.0;

/// As [kDrumRoomDb], for the tekk beat: its grit is part of a kick that never
/// stops, so a deep dip in it is a hole.
const kTekkRoomDb = 3.0;

/// All of that as a flavor gives its own.
const kTekkMix = KickMixRule(
  leadDb: kTekkLeadDb,
  midDb: kTekkMidDb,
  corrMaxDb: kTekkCorrMax,
  duckStay: kTekkDuckStay,
  masterDb: kTekkMasterDb,
  roomDb: kTekkRoomDb,
  overDb: kTekkOverDb,
);

/// The most the song comes up where a flavor's kicks pause, dB, and the
/// shortest pause it does so in, kick beats (see [KickMixRule.gapUnder]).
const kGapMaxDb = 12.0, kGapMinBeats = 0.4;

/// How the kicks of an edit sit in its mix, where its main style plays
/// flavors ([ZaagPlan.flavorOf]): one level is set for all of them, so it is
/// what they ask for on average, each for as many hits as it plays.
KickMixRule? flavorMix(ZaagPlan plan, Iterable<String> ids) {
  final want = ids.toSet();
  final rules = [
    for (final h in plan.hits)
      if (h.hold == null || plan.ownHold(h))
        if (plan.flavorOf(h) case final f? when want.contains(f.id)) f.mix,
  ];
  if (rules.isEmpty) return null;
  double mean(double Function(KickMixRule m) of) =>
      rules.fold(0.0, (s, m) => s + of(m)) / rules.length;
  final leads = rules.any((m) => m.leadDb != null);
  return KickMixRule(
    leadDb: leads ? mean((m) => m.leadDb ?? 0) : null,
    midDb: leads ? mean((m) => m.midDb ?? 0) : null,
    corrMaxDb: mean((m) => m.corrMaxDb),
    duckStay: mean((m) => m.duckStay),
    masterDb: mean((m) => m.masterDb),
    roomDb: mean((m) => m.roomDb),
    overDb: mean((m) => m.overDb),
    gapUnder: rules.any((m) => m.gapUnder != null)
        ? mean((m) => m.gapUnder ?? kGapMaxDb)
        : null,
    sungDb: mean((m) => m.sungDb),
    songDownDb: mean((m) => m.songDownDb),
    songHpHz: mean((m) => m.songHpHz),
    sideDb: mean((m) => m.sideDb),
    pressK: rules.every((m) => m.pressK != null)
        ? mean((m) => m.pressK!)
        : null,
    songDuck: mean((m) => m.songDuck),
    songOver: rules.every((m) => m.songOver != null)
        ? mean((m) => m.songOver!)
        : null,
    breakUnder: rules.every((m) => m.breakUnder != null)
        ? mean((m) => m.breakUnder!)
        : null,
  );
}

/// The most a long kick is turned down for standing far over the song, dB.
const kHoldDownMax = 3.0;

/// The fade at the end of a kick hit where the next one chokes it,
/// seconds (every style but the Latin chops program).
const kChokeFade = 0.004;

/// How long a tekk kick takes to stop where the next one starts, seconds:
/// at once, so there is no dip between its bass and the next knock.
const kTekkFade = 0.003;

/// The same where nothing starts there (a stop, the end of a drop), seconds:
/// about one wave of its bass, which would end in a thump otherwise...
const kTekkStopFade = 0.02;

/// ...and the last kick of an edit, which rings out: the part of it that
/// fades.
const kTekkLastFade = 0.5;

/// A tekk kick that was to end a little before the next one (an accent of a
/// bar's phrasing) plays on up to it, if it would last at least this much of
/// the way: a full bass that stops for a moment is a hole.
const kTekkFill = 0.7;

/// The tekk kick's length, as a flavor gives its own.
const kTekkLen = KickLen(
  most: kTekkMostBeats,
  rest: kTekkBeats,
  tap: 0.5,
  fill: kTekkFill,
  earlyFrom: kTekkEarlyFrom,
  fade: kTekkFade,
  stopFade: kTekkStopFade,
  lastFade: kTekkLastFade,
);

/// The Latin chops program ([Fills.phrase]) gates its kicks the way the
/// reference does: each one stops this long before the next hit, seconds
/// (its tails stop about 25-35 ms early)...
const kGateLead = 0.030;

/// ...with this fade, seconds (10-20 ms in the reference)...
const kEarlyGateFade = 0.015;

/// ...and its hard gates (staccato chops, stutters, 32nd blips) with this
/// one, seconds.
const kHardGateFade = 0.008;

/// How long the low note that opens a break may ring, seconds. (Some are over
/// long before: the one of the industrial kicks after two beats.)
const kBreakDropSec = 3.0;

/// The level of the kicks inside a break (see [OwnKick.breakBeats]).
const kBreakKickGain = 0.5;

/// The closest two kicks of the Latin chops program ever are, and those of a
/// flavor's own rhythm, seconds.
const kMinKickGap = 0.050;

/// The held duck ([Pump.hold]): the song stays all the way down for this
/// much of a kick beat (82 ms at 110 BPM)...
const kHoldDuck = 0.15;

/// ...then comes back up in a straight line until this much of it. At
/// 110 BPM and 65 % ducking that is -9.1 dB at 60 ms, -7.8 dB at 120 ms and
/// -2.4 dB at 350 ms (the reference: -8.6, -6.8 and about -3).
const kHoldRelease = 0.95;

const _sameMove = Object();

class KickHit {
  final double t; // seconds
  final double gain;
  final double maxLen; // seconds (choke at next hit)
  final double duck; // sidechain depth for this hit

  /// Which kick of the pool plays (see [ZaagPlan.banks]).
  final int bank;

  /// Semitones from the song's root to the note this hit plays (the bar's
  /// chord root), -6..+5.
  final int step;

  /// Extra semitones on top (a roll climbing up to the drop's note).
  final int rise;

  /// High-pass on this hit in Hz (0 = the full kick): rolls thin out as
  /// they speed up, a fake drop plays without its low end.
  final double hp;

  /// The user's semitones from the editor, added after the octave folding
  /// of the tuning (so +1 always sounds one semitone up).
  final int shift;

  /// Low-pass on this hit in Hz (0 = open): the first build's kicks come in
  /// muffled out of the quiet intro and open up into the drop.
  final double lp;

  /// Seconds into the kick where this hit starts (0 = the whole kick):
  /// rolling 16ths between the beats play the kick's tone without its
  /// click, like a bass line.
  final double skip;

  /// The most this hit rings, seconds: the gate of the Latin chops program
  /// ([Fills.phrase]), or the length of a chopped kick in any style (see
  /// zaag_figures.dart). 0 = no gate: the hit rings until the next one (or
  /// a stop). A gated hit also stops [kGateLead] before the next hit, a
  /// stop or a kick-free span of a chop bar (see [ZaagPlan.kickFree]).
  final double gate;

  /// The fade at the end of the hit, seconds ([kChokeFade] unless it is
  /// gated or a long one).
  final double gateFade;

  /// Plays its note where the planner puts the tails (D1..C#2, see tailOf
  /// in [planKicks]) even when the kick's tuning takes that note to C1 or
  /// C#1 (see [kickTuning], [kickSemis]): every hit of a figure that goes
  /// under its note (a roll climbing to it, a dive, a riff or pickup
  /// falling under it), so the whole figure plays in one octave, as
  /// planned, and the bank sub balance's probe hit (all banks of a pool
  /// measured in one octave).
  final bool lift;

  /// Plays its note between D1 and C#2 even where the other kicks step up an
  /// octave to it (see [kickSemis]): the kicks of a phrase around a long one
  /// (see zaag_figures.dart), so the short and the long ones of it play in
  /// one octave.
  final bool low;

  /// A long kick (see [loopKick]): held on its note with its top growling
  /// in time, for as long as it says. null: the kick rings as it is.
  final KickHold? hold;

  /// How far the kick's sound has stepped up from drop to drop (see
  /// [applyStepUp]): 0 as made, 1 louder in the mids, 2 also brighter.
  final int stepUp;

  /// Seconds between the kick beats of its part, for a kick that has a
  /// rhythm of its own ([strikeTekkBeat]) in a part on another grid than the
  /// song's other kicks; 0: theirs ([ZaagPlan.kickBeat]).
  final double kickBeat;

  /// A tekk kick on a half beat: its bass comes in early (see [kTekkEarly]),
  /// so that it too has one before the next kick.
  final bool early;

  /// How far the next kick is, for a flavor ([KickFlavor.strike]).
  final KickCut cut;

  /// A step of a flavor's groove that holds its sound for as long as the hit
  /// lasts ([KickStep.held]; not a long kick, which is a [hold]), and where
  /// its low note goes meanwhile.
  final bool sustain;
  final KickBend bend;

  /// A movement laid over the kick for as long as it is held, counted from its
  /// hit (see shapeKick); null: the kick as it is.
  final HitMove? move;

  /// The name of its bank where that is a kick of the user's
  /// ([SynthBank.name]), null for every other one: which banks an edit has of
  /// these changes with what it uses, so it goes by the name.
  final String? own;
  const KickHit(
    this.t,
    this.gain,
    this.maxLen,
    this.duck, {
    this.bank = 0,
    this.step = 0,
    this.rise = 0,
    this.hp = 0,
    this.shift = 0,
    this.lp = 0,
    this.skip = 0,
    this.gate = 0,
    this.gateFade = kChokeFade,
    this.lift = false,
    this.low = false,
    this.hold,
    this.stepUp = 0,
    this.kickBeat = 0,
    this.early = false,
    this.cut = KickCut.whole,
    this.sustain = false,
    this.bend = KickBend.none,
    this.move,
    this.own,
  });

  KickHit _copy({
    double? t,
    double? gain,
    double? maxLen,
    int? step,
    int? rise,
    int? shift,
    double? gateFade,
    bool? lift,
    KickHold? hold,
    int? stepUp,
    double? kickBeat,
    bool? early,
    KickCut? cut,
    KickBend? bend,
    double? gate,
    Object? move = _sameMove,
    int? bank,
    double? lp,
    Object? own = _sameMove,
  }) => KickHit(
    t ?? this.t,
    gain ?? this.gain,
    maxLen ?? this.maxLen,
    duck,
    bank: bank ?? this.bank,
    step: step ?? this.step,
    rise: rise ?? this.rise,
    hp: hp,
    shift: shift ?? this.shift,
    lp: lp ?? this.lp,
    skip: skip,
    gate: gate ?? this.gate,
    gateFade: gateFade ?? this.gateFade,
    lift: lift ?? this.lift,
    low: low,
    hold: hold ?? this.hold,
    stepUp: stepUp ?? this.stepUp,
    kickBeat: kickBeat ?? this.kickBeat,
    early: early ?? this.early,
    cut: cut ?? this.cut,
    sustain: sustain,
    bend: bend ?? this.bend,
    move: identical(move, _sameMove) ? this.move : move as HitMove?,
    own: identical(own, _sameMove) ? this.own : own as String?,
  );

  /// This hit on another bank; [own]: its name, if it is a kick of the user's.
  KickHit onBank(int bank, String? own) =>
      bank == this.bank && own == this.own ? this : _copy(bank: bank, own: own);

  /// This hit without the notes a rhythm, a roll or a figure gave it, for a
  /// kick that keeps its pitch ([KickFlavor.keepsPitch]). ([step] stays: it says
  /// what the bar's note is. [shift] too: from the user's own changes on it is
  /// the user's.)
  KickHit get asItIs => rise == 0 && bend == KickBend.none
      ? this
      : _copy(rise: 0, bend: KickBend.none);

  /// This hit with the movement [m] laid over it (null: none).
  KickHit withMove(HitMove? m) => m == move ? this : _copy(move: m);

  /// This hit with [early] set, or not.
  KickHit withEarly(bool early) =>
      early == this.early ? this : _copy(early: early);

  /// This hit with the next one [cut] away.
  KickHit withCut(KickCut cut) => cut == this.cut ? this : _copy(cut: cut);

  /// This hit on the kick grid of [beat] seconds (see [kickBeat]).
  KickHit onGrid(double beat) =>
      beat == kickBeat ? this : _copy(kickBeat: beat);

  /// This hit, ringing [len] seconds (and fading out over [fade] seconds,
  /// if given).
  KickHit withLen(double len, {double? fade}) =>
      _copy(maxLen: len, gateFade: fade);

  /// This hit as a short one, half a [beat] and a little air after it.
  KickHit shortOn(double beat) => KickHit(
    t,
    gain,
    0,
    duck,
    bank: bank,
    step: step,
    rise: rise,
    hp: hp,
    shift: shift,
    lp: lp,
    skip: skip,
    gate: 0.43 * beat,
    lift: lift,
    low: low,
    stepUp: stepUp,
    kickBeat: kickBeat,
    early: early,
    bend: bend,
    own: own,
  );

  /// This hit as a long kick (its length with it).
  KickHit withHold(KickHold h) => _copy(maxLen: h.len, hold: h);

  KickHit withShift(int s) => _copy(shift: s);

  /// This hit on another note ([step]) or with another [rise].
  KickHit withNote({int? step, int? rise}) => _copy(step: step, rise: rise);

  /// This hit with [lift] set.
  KickHit lifted() => _copy(lift: true);

  /// This hit at another time, [gain] times as loud (a re-strike of it).
  KickHit copyAt(double at, {double gainMul = 1}) =>
      _copy(t: at, gain: gain * gainMul);

  /// This hit with nothing over [hz] (as it is where it is darker already).
  KickHit darker(double hz) => lp > 0 && lp <= hz ? this : _copy(lp: hz);

  /// This hit stepped up to [level] (see [StepUp]).
  KickHit steppedUp(int level) => _copy(stepUp: level);
}

/// The hits of one figure (from [from] to the end of [hits]) with
/// [KickHit.lift] set when any of them goes under its note: a fall from
/// C1 or C#1 would go under it, so it plays from the octave above (see
/// [kickTuningWithRise]), and the figure's other hits go there with it.
/// A figure that only climbs plays from its own note. [keep] (a set of
/// some of those hits, by identity) follows the lifted copies.
void liftFigure(List<KickHit> hits, int from, {Set<KickHit>? keep}) {
  var falls = false;
  for (var i = from; i < hits.length && !falls; i++) {
    falls = hits[i].rise < 0;
  }
  if (!falls) return;
  for (var i = from; i < hits.length; i++) {
    final h = hits[i], l = h.lifted();
    if (keep != null && keep.remove(h)) keep.add(l);
    hits[i] = l;
  }
}

class Section {
  final double start;
  final double end;
  const Section(this.start, this.end);
}

/// A pause: [cutKicks] stops the kicks (and their tails), [cutMusic]
/// silences the song too. Phrase stops cut only the kicks (the song plays
/// on); the gap before a drop silences the song and lets the last roll kick
/// ring.
class Pause extends Section {
  final bool cutKicks;
  final bool cutMusic;
  const Pause(
    super.start,
    super.end, {
    this.cutKicks = true,
    this.cutMusic = true,
  });
}

/// A filter moving from [fromHz] to [toHz] (exponentially, shaped by
/// [curve]) on the music: a low-pass opening up in the intro, a high-pass
/// rising through a build.
class FilterRamp extends Section {
  final bool lowPass;
  final double fromHz, toHz, curve;
  const FilterRamp(
    super.start,
    super.end, {
    required this.lowPass,
    required this.fromHz,
    required this.toHz,
    this.curve = 1,
  });

  double progress(double t) => ((t - start) / (end - start)).clamp(0.0, 1.0);

  double hzAt(double t) =>
      fromHz * math.pow(toHz / fromHz, math.pow(progress(t), curve)).toDouble();
}

/// Music level moving from [fromDb] to [toDb] (the quiet intro rising).
class GainRamp extends Section {
  final double fromDb, toDb;
  const GainRamp(super.start, super.end, this.fromDb, this.toDb);

  double gainAt(double t) {
    final u = ((t - start) / (end - start)).clamp(0.0, 1.0);
    return math.pow(10, (fromDb + (toDb - fromDb) * u) / 20).toDouble();
  }
}

/// Whether [h] is a long kick of [f], whose rhythms are made of them
/// ([KickLen.longHolds]), held as the kick itself: one of its own rhythm
/// ([KickHold.own]) whatever long kicks are made of, another one where they
/// are made of the kick ([sound]).
bool holdsItself(KickFlavor? f, KickHit h, LongSound sound) =>
    h.hold != null &&
    h.hold!.high == HighTone.none &&
    (h.hold!.own || sound == LongSound.kick) &&
    (f?.len.longHolds ?? false);

/// What is left of the long kick [h] of a rhythm ([KickHold.own]) at [t]
/// seconds, struck again there; null where there is hardly anything.
KickHit? restOfHold(KickHit h, double t) {
  final hold = h.hold;
  if (hold == null || !hold.own || hold.high != HighTone.none) return null;
  final beats = hold.beats - (t - h.t) / hold.beatSec;
  if (t <= h.t + 1e-3 || beats * hold.k < 0.75 - 1e-3) return null;
  return h.copyAt(t).withHold(hold.copyWith(beats: beats));
}

class ZaagPlan {
  final List<KickHit> hits;
  final List<Section> kickSections; // song gets its bass removed here
  final List<double> dropTimes; // start of each drop (after a build)
  final double kickBeat; // seconds between kicks
  final int banks; // how many different kicks the plan uses

  /// Where the edit stops (last-kick and tape-stop endings), else null.
  final double? endTime;
  final double barSec;

  /// Music drops out here (breath fills).
  final List<Section> muteSpans;

  /// Rising high-pass on the music (the roll into a drop; [Structure.off]).
  final List<Section> sweeps;

  /// Full stops, sorted by start (see [Pauses]).
  final List<Pause> pauses;

  /// Filters on the music (intro low-pass, build high-pass).
  final List<FilterRamp> filters;

  /// Music level ramps (the quiet intro).
  final List<GainRamp> levels;

  // For the editor.
  final List<bool> blockOn; // kicks per 4-bar block
  final List<double> blockDb; // block scores (see [blockScores])
  final List<Section> builds; // roll start to drop, per build
  final bool introForced;
  final double? fakeEnd;

  /// The build into each drop, in order: the kind it got (see
  /// [BuildStyle]; [BuildStyle.none] where a drop has no build).
  final List<BuildStyle> buildKinds;

  /// The start of the drop each [buildKinds] entry is for (whether or not
  /// [dropTimes] lists it, and whether or not it has a build).
  final List<double> buildDrops;

  /// The editor's per-part kick level: dB on the kick track from [start]
  /// to [end] (seconds), put on after the mix has measured the kicks (see
  /// [applyPartKickDb]).
  final List<({double start, double end, double db})> partKickDb;

  /// How much louder or quieter than planned the user set single kicks, dB,
  /// each until the next one. (It is in their [KickHit.gain] already.)
  final List<({double start, double end, double db})> ownKickDb;

  // The take's structure (see zaag_script.dart). None of these enter the
  // golden plan key.

  /// Kickless spans as loud as the drops around them.
  final List<Section> loudBreaks;

  /// The take's structure choices.
  final TakeScript script;

  /// What [scriptTake] was told, per section.
  final List<ScriptPart> scriptParts;

  /// Drop starts that are not straight in, as they played.
  final List<({double start, double end, DropOpen kind})> openers;

  /// The planner's own build kind per [buildKinds] entry (parallel).
  final List<BuildStyle> autoBuildKinds;

  /// Roll bars actually played per [buildKinds] entry (0 for none).
  final List<int> buildBars;

  /// Per section, the inner stops / chops the Off grid places.
  final List<int> gridStops;

  /// Mid-drop half-time breakdowns.
  final List<Section> breakdowns;

  /// Kick-tease spans (intro and breaks).
  final List<Section> teases;

  /// The intro's look as it played ([IntroStyle.filtered] when the forced
  /// intro's quiet, muffled look plays; else auto).
  final IntroStyle introLook;

  /// Per section, where the alternate groove plays (auto where the part
  /// has none).
  final List<SwitchPlan> switchPlans;

  /// Bars the fade-out ending takes.
  final int fadeBars;

  /// The first bank of each kick pool after the main style's (one pool per
  /// other kick kind, see [planKicks]), ascending. The bank sub balance
  /// compares a bank only with the banks of its own pool: a part switched
  /// to another kind of kick is meant to sound different. Empty: one pool.
  final List<int> poolStarts;

  /// The Latin chops program's bars ([Fills.phrase]) that play something
  /// other than the groove, in time order: the song bar and what it played
  /// (at 3:2 and x2 on one kick bar of it, see [latinBarKicks]; [kickFree]
  /// has where its kicks are out).
  final List<({double start, double end, LatinBar kind})> latinBars;

  /// Spans of the Latin chops program where no kick sounds while the song
  /// plays on (a chop bar's hole, a cut beat 4, the gaps of a staccato
  /// bar), sorted. Gated hits stop before them ([KickHit.gate]); a layer
  /// between the kicks can fill them.
  final List<Section> kickFree;

  /// The percussion layer (see [planPerc]), sorted; empty when no part's
  /// style has percussion.
  final List<PercHit> perc;

  /// The drop bars the percussion plays in, on the kick grid (where the
  /// render checks whether the song has its own dembow snare).
  final List<Section> percBars;

  /// Drops the music runs straight into, with no short stop before them
  /// (the short bass-cut builds, [BuildStyle.cutsBass], without a gap the
  /// user set). Not in the golden plan key while empty.
  final List<double> throughDrops;

  /// Spans inside kick parts where the song keeps its own bass (no
  /// high-pass under the kicks there): the end of a bass-cut drop end,
  /// where the bass comes back before the break. Not in the golden plan key while empty.
  final List<Section> ownBass;

  /// Where the kicks get a sine sub under them ([ZaagOptions.kickSub]):
  /// the kicks of the parts whose style has it, by time (see
  /// [kickSubLayer]). Not in the golden plan key while empty.
  final List<Section> subSpans;

  /// Where the song ducks with the held shape ([Pump.hold]), by kick time,
  /// as [subSpans].
  final List<Section> holdSpans;

  /// Where the song pumps under the long kicks ([LongPump]), by kick time,
  /// as [subSpans]. Not in the golden plan key.
  final List<Section> pumpSpans;

  /// The parts whose singing the editor changed: how much louder, and
  /// whether it pumps (null: as the edit has it). See [VoiceLift].
  final List<({double start, double end, int db, VocalPump? pump})> voiceParts;

  /// Per song bar, the note (pitch class) the kicks follow there, as the
  /// plan chose it (the chord root, or the safe note of [safeNote], which
  /// never holds a root across one of this plan's sections), and whether
  /// fills keep to root, fifth and octave there (the planner's unsure
  /// bars). For the editor; not in the golden plan key. Empty for plans
  /// made by hand.
  final List<int> barNotes;
  final List<bool> barLoose;

  /// The notes of the chords themselves, bar by bar: what a melody over the
  /// kicks follows. (Not the same where the kicks stay on one note, see
  /// [pedalSteps].)
  List<int> get barChords => _barChords ?? barNotes;
  final List<int>? _barChords;

  /// [hits] as the planner made them, in the same order: before the parts'
  /// pitch (their [KickHit.shift] is the kick's own, see [KickEdit.semi])
  /// and their lengths ([KickHit.maxLen] is the cap, 0 = none). What the
  /// editor keeps of a kick ([KickSnap.of]). Empty for plans made by hand.
  final List<KickHit> planned;

  /// Where the take plays long kicks (see [planLongKicks]), in time order;
  /// the editor's own ones aside. Not in the golden plan key.
  final List<Section> longKicks;

  /// Where the kicks play in figures (see zaag_figures.dart), in time order.
  /// Not in the golden plan key.
  final List<Section> figures;

  /// Whether the music stops under one last kick at [endTime].
  final bool endsOnKick;

  /// The kicks of [ownKicks] this edit has, by bank ([KickHit.bank]); empty
  /// where no style of its has any.
  final Map<int, KickFlavor> flavors;

  /// The kick its lead comes from (see [FlavorPick]), by style: what it was
  /// made with, and what plans it the same way again.
  final FlavorPicks picks;

  /// What its long kicks are made of (see [holdSound]).
  final LongSound longSound;

  /// The flavor [h] plays, or null: a kick of another kind.
  KickFlavor? flavorOf(KickHit h) => flavors[h.bank];

  /// Whether [h] is a long kick of a flavor whose rhythms are made of them
  /// (see [holdsItself]): one of its kicks like any other, not a guest among
  /// them.
  bool ownHold(KickHit h) => holdsItself(flavorOf(h), h, longSound);

  /// The long kick [h] as it is made: a little longer than it is heard, in
  /// steps of half a beat, so that two of one length are made once. (Not one
  /// with an ending: that belongs where it stops.)
  KickHit asHeld(KickHit h) => ownHold(h) && h.hold!.end == HoldEnd.cut
      ? h.withLen((2 * h.maxLen / kickBeat + 0.05).ceil() / 2 * kickBeat)
      : h;

  /// Whether [h] stops before it is a whole kick. (In a rhythm made of long
  /// kicks every short one has a length of its own, and is one.)
  bool cutShort(KickHit h) =>
      h.gate > 0 && !(flavorOf(h)?.len.longHolds ?? false);

  /// Where the edit lands (see [Landing.home]) and on which pitch class;
  /// null: it doesn't.
  final ({double t, int pc})? land;
  const ZaagPlan(
    this.hits,
    this.kickSections,
    this.dropTimes,
    this.kickBeat, {
    this.banks = 1,
    this.endTime,
    this.barSec = 2,
    this.muteSpans = const [],
    this.sweeps = const [],
    this.pauses = const [],
    this.filters = const [],
    this.levels = const [],
    this.blockOn = const [],
    this.blockDb = const [],
    this.builds = const [],
    this.introForced = false,
    this.fakeEnd,
    this.buildKinds = const [],
    this.buildDrops = const [],
    this.partKickDb = const [],
    this.ownKickDb = const [],
    this.endsOnKick = false,
    this.land,
    this.loudBreaks = const [],
    this.script = TakeScript.none,
    this.scriptParts = const [],
    this.openers = const [],
    this.autoBuildKinds = const [],
    this.buildBars = const [],
    this.gridStops = const [],
    this.breakdowns = const [],
    this.teases = const [],
    this.introLook = IntroStyle.auto,
    this.switchPlans = const [],
    this.fadeBars = 8,
    this.poolStarts = const [],
    this.latinBars = const [],
    this.kickFree = const [],
    this.perc = const [],
    this.percBars = const [],

    this.throughDrops = const [],
    this.ownBass = const [],
    this.subSpans = const [],
    this.holdSpans = const [],
    this.pumpSpans = const [],
    this.voiceParts = const [],
    this.barNotes = const [],
    List<int>? barChords,
    this.barLoose = const [],
    this.planned = const [],
    this.longKicks = const [],
    this.figures = const [],
    this.flavors = const {},
    this.picks = const {},
    this.longSound = LongSound.kick,
  }) : _barChords = barChords;
}

/// [parts] in order, those that touch and sing the same as one (DJ mode cuts
/// its last drop where the outro starts).
List<({double start, double end, int db, VocalPump? pump})> voicePartsOf(
  List<({double start, double end, int db, VocalPump? pump})> parts,
) {
  final out = <({double start, double end, int db, VocalPump? pump})>[];
  for (final p in parts) {
    final last = out.lastOrNull;
    if (last != null &&
        (p.start - last.end).abs() < 1e-3 &&
        last.db == p.db &&
        last.pump == p.pump) {
      out.last = (start: last.start, end: p.end, db: p.db, pump: p.pump);
    } else {
      out.add(p);
    }
  }
  return out;
}

/// How loud the singing plays over the kicks: so much further forward
/// ([ZaagOptions.voiceAhead]) where someone sings, what the editor adds in a
/// part ([ZaagPlan.voiceParts]), and up and down with the beat
/// ([VocalPump]).
class VoiceLift {
  VoiceLift._(this._ahead, this._pump, this._parts, this._times, this._beat);

  final double _ahead;
  final VocalPump _pump;
  final List<({double start, double end, int db, VocalPump? pump})> _parts;

  /// The beats of the kick parts, seconds, in order.
  final List<double> _times;
  final double _beat;

  /// The level of [plan]'s singing with [o], or null when it is the song's.
  /// [more]: what the mix found it needs on top ([RenderStats.voiceUpDb]).
  static VoiceLift? of(ZaagPlan plan, ZaagOptions o, {double more = 0}) {
    final parts = plan.voiceParts;
    if (o.voiceAhead == 0 && o.vocalPump == VocalPump.off && parts.isEmpty) {
      return null;
    }
    final beat = plan.kickBeat;
    final times = <double>[];
    if (beat > 0.05 &&
        (o.vocalPump != VocalPump.off || parts.any((p) => p.pump != null))) {
      // The beats of each kick part from its first kick on, each where a kick
      // plays it: neither what is off the beat nor a long kick moves them.
      for (final s in plan.kickSections) {
        final on = [
          for (final h in plan.hits)
            if (h.duck > 0 && h.t >= s.start - 0.02 && h.t < s.end - 1e-3) h.t,
        ]..sort();
        if (on.isEmpty) continue;
        var k = 0;
        for (var t = s.start; t < s.end - 0.5 * beat; t += beat) {
          while (k + 1 < on.length &&
              (on[k + 1] - t).abs() < (on[k] - t).abs()) {
            k++;
          }
          if ((on[k] - t).abs() < 0.12 * beat) t = on[k];
          if (t < on.first - 1e-3) continue;
          times.add(t);
        }
      }
    }
    return VoiceLift._(
      // (In with the first steps of the boost and of the vocals: half a dB of
      // either is no leap.)
      o.voiceAhead == 0
          ? 0
          : o.voiceAhead +
                more *
                    math.min(1, o.voiceAhead / 3) *
                    math.min(1, o.vocalDb / 3),
      o.vocalPump,
      parts,
      times,
      beat,
    );
  }

  /// Whether it is more than the same step forward all along: a part of its
  /// own, or a pump.
  bool get moves => _parts.isNotEmpty || _times.isNotEmpty;

  ({double start, double end, int db, VocalPump? pump})? _partAt(double t) {
    for (final p in _parts) {
      // (Its pump leads in before its first beat.)
      if (t >= p.start - _pre && t < p.end) return p;
    }
    return null;
  }

  static const _pre = 0.012;

  static const _out = 0.05;

  /// What [pump] does at [t], dB: down on each beat, up before the next, and
  /// in and out of it without a jump where the beats start and end.
  double _pumpDb(double t, VocalPump pump) {
    var lo = 0, hi = _times.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_times[mid] - _pre <= t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo == 0) return 0;
    final from = _times[lo - 1];
    bool joined(int k) =>
        k > 0 && k < _times.length && _times[k] - _times[k - 1] < 1.5 * _beat;
    if (t < from) {
      // Down over the last moment before the beat.
      final x = (from - t) / _pre;
      return joined(lo - 1)
          ? -pump.down + (pump.down + pump.up) * x
          : -pump.down * (1 - x);
    }
    final next = joined(lo) ? _times[lo] : from + _beat;
    if (t >= next) return 0;
    final x = math.min(1.0, (t - from) / (0.85 * (next - from)));
    final db = -pump.down + (pump.down + pump.up) * x * x * (3 - 2 * x);
    return joined(lo) ? db : db * math.min(1.0, (next - t) / _out);
  }

  /// The singing's level at [t] seconds (1 = as it is in the song), [sung]:
  /// how sure it is that someone sings there.
  double levelAt(double t, double sung) {
    final p = _partAt(t);
    final x = ((sung - kSungFrom) / (kSungTo - kSungFrom)).clamp(0.0, 1.0);
    final sure = x * x * (3 - 2 * x);
    var db = _ahead * sure;
    if (p != null) {
      // (What is asked for by hand plays however sure it is; in and out over
      // 20 ms at the ends of the part.)
      db +=
          p.db *
          math.min((t - p.start) / 0.02, (p.end - t) / 0.02).clamp(0.0, 1.0);
    }
    final pump = p?.pump ?? _pump;
    if (pump != VocalPump.off) {
      db += _pumpDb(t, pump) * sure;
    }
    return db == 0 ? 1 : math.pow(10, db / 20).toDouble();
  }
}

/// A high-pass up to here leaves a voice in the song, Hz.
const kVoiceOpenHz = 320.0;

/// Between these a voice counts as more and more surely one
/// ([SongVoice.sungAt]).
const kSungFrom = 0.25, kSungTo = 0.6;

/// How much of a voice [findVoice] gets hold of, at its own level: what is
/// added or taken away goes by it.
const kVoiceHeld = 0.6;

/// What the voice [findVoice] made of a mix is played with on top of it for
/// the singing to be at [level] (1 = as it is in the song). [was]: the level
/// it has in that mix already; the louder, the more of it the voice holds.
double voiceGain(double level, [double was = 1]) => math.max(
  -1.0,
  (level - was) / kVoiceHeld / math.max(0.22, 1 + (was - 1) / kVoiceHeld),
);

/// Plays the singing of [music] (interleaved, [sr]) louder or softer: with
/// [gain] (see [voiceGain]) by time and by how sure the singing is. [voice]: what
/// [findVoice] made of it, its frame 0 at frame [from] of the voice;
/// [weight]: how much of it plays per frame (null: all) and [less]: how much
/// of it is there to take away, where that is not the same.
void liftVoice(
  Float32List music,
  int sr,
  SongVoice voice,
  double Function(double t, double sung) gain, {
  int from = 0,
  Float32List? weight,
  Float32List? less,
}) {
  if (voice.isEmpty) return;
  const step = 32;
  final n = music.length ~/ 2;
  double at(int i) => gain(i / sr, voice.sungAt(i));
  var g0 = at(from);
  for (var i = 0; i < n; i += step) {
    final g1 = at(from + i + step);
    if (g0 != 0 || g1 != 0) {
      final end = math.min(n, i + step);
      for (var j = i; j < end; j++) {
        final g = g0 + (g1 - g0) * ((j - i) / step);
        final by = g < 0 ? less ?? weight : weight;
        final w = by == null ? 1.0 : by[j];
        if (w == 0) continue;
        final v = voice.at(from + j) * g * w;
        music[2 * j] += v;
        music[2 * j + 1] += v;
      }
    }
    g0 = g1;
  }
}

/// How much is sung over a kick of [len] frames at [at] (0 to 1); 0 for one
/// that is not held for much longer than a [beat].
double _sungOver(SongVoice voice, int at, int len, double beat) {
  if (len < 1.5 * beat) return 0;
  const step = 1024;
  var sum = 0.0;
  var n = 0;
  for (var i = 0; i < len; i += step) {
    sum += ((voice.sungAt(at + i) - kSungFrom) / (kSungTo - kSungFrom)).clamp(
      0.0,
      1.0,
    );
    n++;
  }
  return n == 0 ? 0 : sum / n;
}

/// The pump under long kicks: while one holds, the song (its voice with
/// it) ducks on every song beat and swells back before the next, like a
/// sidechain compressor keyed by a kick on every beat. The hit itself
/// already ducks the song; the pump is the beats after it.
class LongPump {
  LongPump._(this.times, this._period);

  /// How far down a pump goes (0.6: about 8 dB at its lowest point).
  static const depth = 0.6;
  static const _pre = 0.006;

  /// When the song ducks, seconds, in order.
  final List<double> times;
  final List<double> _period;

  /// The pump of [plan]'s long kicks in its [ZaagPlan.pumpSpans], or null
  /// when there is none.
  static LongPump? of(ZaagPlan plan) {
    if (plan.pumpSpans.isEmpty) return null;
    final at = <(double, double)>[];
    for (final h in plan.hits) {
      final hold = h.hold;
      if (hold == null) continue;
      if (!plan.pumpSpans.any((s) => h.t >= s.start && h.t < s.end)) continue;
      final period = hold.beatSec > 0 ? hold.beatSec : plan.kickBeat;
      if (period <= 0.05) continue;
      // (Not one that could not swell back before the kick ends.)
      for (var k = 1; k * period < h.maxLen - 0.3 * period; k++) {
        at.add((h.t + k * period, period));
      }
    }
    if (at.isEmpty) return null;
    at.sort((x, y) => x.$1.compareTo(y.$1));
    return LongPump._([for (final x in at) x.$1], [for (final x in at) x.$2]);
  }

  /// The song's level at [t] seconds, 0..1.
  double gainAt(double t) {
    // The last pump that has started (its lead-in included).
    var lo = 0, hi = times.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (times[mid] - _pre <= t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    var g = 1.0;
    for (var k = lo - 2; k < lo; k++) {
      if (k < 0) continue;
      final d = t - times[k];
      final release = 0.85 * _period[k];
      double env;
      if (d < 0) {
        env = (d + _pre) / _pre;
      } else if (d < release) {
        final x = 1 - d / release;
        env = x * x;
      } else {
        continue;
      }
      g = math.min(g, 1 - depth * env);
    }
    return g;
  }
}

/// Puts the editor's per-part kick levels ([ZaagPlan.partKickDb]) on the
/// interleaved [track], with 5 ms ramps before each span's edges
/// (each kick's attack stays whole).
void applyPartKickDb(
  Float32List track,
  int sr,
  List<({double start, double end, double db})> spans, {
  int channels = 2,
}) {
  final frames = track.length ~/ channels;
  final ramp = math.max(1, (0.005 * sr).round());
  for (final s in spans) {
    final g = math.pow(10, s.db / 20).toDouble();
    final a = (s.start * sr).round(), b = (s.end * sr).round();
    for (var i = math.max(0, a - ramp); i < math.min(frames, b); i++) {
      final up = ((i - (a - ramp)) / ramp).clamp(0.0, 1.0);
      final down = ((b - i) / ramp).clamp(0.0, 1.0);
      final x = 1 + (g - 1) * math.min(up, down);
      for (var c = 0; c < channels; c++) {
        track[channels * i + c] *= x;
      }
    }
  }
}

/// Which 4-bar blocks get kicks, from their scores (dB, higher = more
/// energy; see planKicks).
List<bool> chooseKickBlocks(List<double> blockDb, KickAmount amount) {
  final n = blockDb.length;
  if (n == 0) return const [];
  final sorted = [...blockDb]..sort();
  final hi = sorted[((n - 1) * 0.9).round()];
  final thr = switch (amount) {
    KickAmount.drops => 2.5,
    KickAmount.auto => 4.5,
    KickAmount.whole => 24.0,
  };
  final on = [for (final d in blockDb) d >= hi - thr];
  if (amount == KickAmount.whole) {
    // From the first to the last block with music, all of it.
    final first = on.indexOf(true);
    final last = on.lastIndexOf(true);
    for (var i = 0; i < n; i++) {
      on[i] = first >= 0 && i >= first && i <= last;
    }
    return on;
  }
  // Fill a single quieter block between two kick blocks (a short dip, not a
  // breakdown), then drop kick runs too short to feel like a section.
  for (var i = 1; i < n - 1; i++) {
    if (!on[i] && on[i - 1] && on[i + 1] && blockDb[i] >= hi - thr - 2) {
      on[i] = true;
    }
  }
  var i = 0;
  while (i < n) {
    if (!on[i]) {
      i++;
      continue;
    }
    var j = i;
    while (j < n && on[j]) {
      j++;
    }
    if (j - i < 2 && n > 4) {
      for (var k = i; k < j; k++) {
        on[k] = false;
      }
    }
    i = j;
  }
  return on;
}

/// Sizes for [arrangeBlocks], in 4-bar blocks (even numbers, so parts stay
/// on 8-bar phrases), chosen in seconds so slow styles don't drag: an intro
/// of about 20 s, drops of about 38 s (tight: 20 s), breaks of about 20 s
/// (tight: 12 s).
class StructureShape {
  final int intro, maxDrop, minDrop, breakLen, outro;
  final bool whole;
  const StructureShape({
    required this.intro,
    required this.maxDrop,
    required this.minDrop,
    required this.breakLen,
    required this.outro,
    required this.whole,
  });

  factory StructureShape.of(ZaagOptions o, double beatSec) {
    final b = 16 * beatSec; // one block
    int ev(double sec, int maxPairs) =>
        2 * (sec / (2 * b)).round().clamp(1, maxPairs);
    final tight = o.structure == Structure.tight;
    // Drop and break length options: Auto follows Structure. Short keeps
    // its "about 16 bars" below about 144 BPM too, where 20 s would round
    // to 8-bar drops.
    final maxDrop = switch (o.dropLen) {
      DropLength.short => math.max(ev(20, 4), 4),
      DropLength.long => ev(54, 4),
      DropLength.auto => ev(tight ? 20 : 38, 4),
    };
    return StructureShape(
      intro: ev(20, 2),
      maxDrop: maxDrop,
      minDrop: math.min(maxDrop, 2 * (16 / (2 * b)).ceil()),
      breakLen: switch (o.breakLen) {
        BreakLength.short => ev(12, 2),
        BreakLength.long => ev(30, 3),
        BreakLength.auto => ev(tight ? 12 : 20, 2),
      },
      outro: o.ending == Ending.natural ? (10 / b).round().clamp(1, 2) : 0,
      whole: o.amount == KickAmount.whole,
    );
  }
}

/// One place a break could go in [arrangeBlocks] step 4: blocks
/// `[c, c + bl)`, from try [tryNo].
class _SplitCand {
  final int c, bl, tryNo;
  final bool dip;

  /// Today's cost: loudness, distance from the even split, the song's
  /// own changes.
  final double base;
  final double loudPen, anticlimax, tryPen;

  /// 2 for each drop next to it shorter than [StructureShape.minDrop] that
  /// is clearly (2 and up) quieter than the break itself.
  final double weakDrop;
  const _SplitCand({
    required this.c,
    required this.bl,
    required this.tryNo,
    required this.dip,
    required this.base,
    required this.loudPen,
    required this.anticlimax,
    required this.tryPen,
    this.weakDrop = 0,
  });

  double get penalty => loudPen + anticlimax + weakDrop;
  double get full => base + penalty + tryPen;
}

({double loudPen, double anticlimax}) _splitParts(
  List<double> score,
  int c,
  int bl,
  double hi,
) {
  var sum = 0.0;
  for (var k = c; k < c + bl; k++) {
    sum += score[k];
  }
  final mean = sum / bl;
  final next = c + bl + 1 < score.length
      ? (score[c + bl] + score[c + bl + 1]) / 2
      : double.negativeInfinity;
  return (
    loudPen: 2.0 * math.max(0, mean - (hi - 1.5)),
    anticlimax: mean >= hi - 4 && mean >= next ? 2.0 : 0.0,
  );
}

/// What a break on blocks `[c, c + bl)` costs beyond its loudness: 2 per
/// score unit over `hi - 1.5` ([hi]: [hiScore]), and 2 more when it is
/// loud (`hi - 4` and up) and at least as loud as the first two blocks of
/// the drop after it (an anticlimax: the drop would not hit).
double splitPenalty(List<double> score, int c, int bl, double hi) {
  final p = _splitParts(score, c, bl, hi);
  return p.loudPen + p.anticlimax;
}

/// Arranges the kick blocks from [chooseKickBlocks] into an edit: a quiet
/// intro (the song's own if it has one), drops no longer than
/// [StructureShape.maxDrop] with kickless breaks between them (on the
/// quietest blocks), and an outro. [score]: block loudness (dB). With no
/// shape, or a song under 8 blocks, the blocks stay as they are.
/// [locks]: blocks the user pinned in the editor (true = kicks, false =
/// none, null = automatic); they never change, the rest fits around them.
/// [dice]: the take's structure dice. Off arranges as always; on, the
/// drops get a little longer or shorter, a break may take another place
/// that costs about as much (never a loud one), and the intro and outro
/// may take their other size. The first drop never gets shorter than
/// without dice.
({List<bool> on, bool introForced}) arrangeBlocks(
  List<bool> input,
  List<double> score,
  StructureShape? s, {
  List<bool?> locks = const [],
  StructureDice dice = StructureDice.off,
  List<double> novelty = const [],
}) {
  final off = _arrangePass(
    input,
    score,
    s,
    locks,
    StructureDice.off,
    null,
    novelty: novelty,
  );
  if (!dice.on || s == null) return (on: off.on, introForced: off.introForced);
  int firstLen(List<bool> on) {
    final f = on.indexOf(true);
    if (f < 0) return 0;
    var e = f;
    while (e < on.length && on[e]) {
      e++;
    }
    return e - f;
  }

  // The dice never add a loud break: the step 4 pool only sees one split
  // at a time, and the drops around a break settle later (steps 5 and 6),
  // so the whole arrangement is checked with the renderer's own test
  // ([loudBreakBlocks], on the score). A break may be loud only where
  // Off's break in the same place, or the same-numbered one, is loud too.
  final offLoud = loudBreakBlocks(off.on, score);
  final offBreaks = _breakSpans(off.on);
  bool noNewLoudBreak(List<bool> on) {
    final loud = loudBreakBlocks(on, score);
    if (loud.length > offLoud.length) return false;
    final breaks = _breakSpans(on);
    for (final b in loud) {
      final k = breaks.indexOf(b);
      if (k >= 0 && k < offBreaks.length && offLoud.contains(offBreaks[k])) {
        continue;
      }
      if (!offLoud.any((o) => o.g0 < b.g1 && b.g0 < o.g1)) return false;
    }
    return true;
  }

  bool fits(List<bool> on) =>
      firstLen(on) >= firstLen(off.on) && noNewLoudBreak(on);

  // The first drop keeps at least its length, and no break gets loud:
  // without the intro dice, else without dice.
  var r = _arrangePass(input, score, s, locks, dice, off, novelty: novelty);
  if (!fits(r.on)) {
    r = _arrangePass(
      input,
      score,
      s,
      locks,
      dice,
      off,
      introDice: false,
      novelty: novelty,
    );
    if (!fits(r.on)) r = off;
  }
  return (on: r.on, introForced: r.introForced);
}

/// Kickless block spans `[g0, g1)` between two kick runs, in order.
List<({int g0, int g1})> _breakSpans(List<bool> on) {
  final out = <({int g0, int g1})>[];
  for (var g = 1; g < on.length; g++) {
    if (on[g] || !on[g - 1]) continue;
    var e = g;
    while (e < on.length && !on[e]) {
      e++;
    }
    if (e < on.length) out.add((g0: g, g1: e));
    g = e;
  }
  return out;
}

/// One [arrangeBlocks] pass with [dice]. [off]: the pass without dice
/// (null for that pass). Also gives the first kick run's length where the
/// breaks are made (step 4), and where its first break went.
({List<bool> on, bool introForced, int firstRun, int? firstSplit}) _arrangePass(
  List<bool> input,
  List<double> score,
  StructureShape? s,
  List<bool?> locks,
  StructureDice dice,
  ({List<bool> on, bool introForced, int firstRun, int? firstSplit})? off, {
  bool introDice = true,
  List<double> novelty = const [],
}) {
  final n = input.length;
  bool fixed(int k) => k < locks.length && locks[k] != null;
  final seeded = [
    for (var i = 0; i < n; i++)
      (i < locks.length ? locks[i] : null) ?? input[i],
  ];
  if (s == null || n < 8 || !seeded.contains(true)) {
    return (on: seeded, introForced: false, firstRun: 0, firstSplit: null);
  }
  final some = dice.on && !dice.lots;
  final on = [...seeded];
  final hi = hiScore(score);
  void setOff(int from, int to) {
    for (var k = from; k < to; k++) {
      if (!fixed(k)) on[k] = false;
    }
  }

  // 1. "Whole song": the song's own breakdowns (2+ blocks well under the
  //    loud parts) become breaks again.
  if (s.whole) {
    final first = on.indexOf(true);
    final last = on.lastIndexOf(true);
    var i = first + 1;
    while (i < last) {
      if (score[i] >= hi - 8) {
        i++;
        continue;
      }
      var j = i;
      while (j < last && score[j] < hi - 8) {
        j++;
      }
      if (j - i >= 2) setOff(i, j);
      i = j;
    }
    // So do quieter stretches (2+ blocks under `hi - 4`) that are 5 under
    // on average and dip under `hi - 8` somewhere (after the song's own
    // quiet start: that one is the intro's).
    var quiet = 0;
    while (quiet < n && score[quiet] < hi - 8) {
      quiet++;
    }
    i = math.max(first + 1, quiet);
    while (i < last) {
      if (score[i] >= hi - 4) {
        i++;
        continue;
      }
      var j = i;
      var sum = 0.0;
      var deep = false;
      while (j < last && score[j] < hi - 4) {
        sum += score[j];
        if (score[j] < hi - 8) deep = true;
        j++;
      }
      if (j - i >= 2 && deep && sum / (j - i) <= hi - 5) setOff(i, j);
      i = j;
    }
  }

  // 2. Intro: kicks from the very start get a quiet intro before them.
  // A quiet start of the song's own (at least half an intro) stays its
  // intro, also where "Whole song" put kicks on it.
  var introForced = false;
  var own = 0;
  while (own < n && score[own] < hi - 8) {
    own++;
  }
  if (own >= (s.intro / 2).ceil() &&
      on.indexOf(true) < own &&
      on.sublist(own).where((b) => b).length >= 2) {
    setOff(0, own);
  }
  final first = on.indexOf(true);
  var introChanged = false;
  if (first < (s.intro / 2).ceil()) {
    int laterThan(int from) {
      var c = 0;
      for (var k = from; k < n; k++) {
        if (on[k]) c++;
      }
      return c;
    }

    var intro = math.min(s.intro, 2 * (n ~/ 8));
    // The dice: the other size. A longer intro only takes from a first
    // drop that gets split anyway.
    if (introDice &&
        off != null &&
        dice.chance(DiceTag.introLen, 0, dice.lots ? 0.45 : 0.30)) {
      if (intro == 4) {
        intro = 2;
        introChanged = true;
      } else if (intro == 2 &&
          off.firstRun > s.maxDrop + 1 &&
          4 <= 2 * (n ~/ 8) &&
          laterThan(4) >= 2) {
        intro = 4;
        introChanged = true;
      }
    }
    final later = laterThan(intro);
    if (later >= 2) {
      var firstPinned = n;
      for (var k = 0; k < n; k++) {
        if (k < locks.length && locks[k] == true) {
          firstPinned = k;
          break;
        }
      }
      setOff(0, math.min(intro, firstPinned));
      introForced = !on[0];
    }
  }

  // The drops come in where the song lifts. The first: a clear rise (3
  // and up, the next two blocks over the ones before, from the first kick
  // block on) within two blocks of it moves its start there, the largest
  // one; the blocks before join the intro, if a full drop still follows.
  double meanOf(int a, int b) {
    var sum = 0.0;
    for (var k = a; k < b; k++) {
      sum += score[k];
    }
    return sum / (b - a);
  }

  int runFrom(int k) {
    var e = k;
    while (e < n && on[e]) {
      e++;
    }
    return e - k;
  }

  final f0 = on.indexOf(true);
  if (f0 >= 0) {
    var at = -1;
    var most = 3.0 - 1e-9;
    for (var k = f0 + 1; k <= f0 + 2 && k + 1 < n && on[k]; k++) {
      final rise = meanOf(k, k + 2) - meanOf(math.max(f0, k - 2), k);
      if (rise > most) {
        most = rise;
        at = k;
      }
    }
    var pinned = false;
    for (var k = f0; k < at; k++) {
      if (fixed(k)) pinned = true;
    }
    if (at > 0 && !pinned && runFrom(at) >= s.minDrop) {
      setOff(f0, at);
      introForced = true;
    }
  }
  // A later drop that starts a block before a lift (2 and up into its
  // first block, 2.5 and up into its second) starts with the lift: its
  // first block goes to the break (the build's), if a full drop still
  // follows and the break with it is at most `breakLen + 1`. Once per
  // drop: the block after it is not looked at again.
  final f1 = on.indexOf(true);
  for (var r = f1 + 1; f1 >= 0 && r + 1 < n; r++) {
    if (!on[r] || on[r - 1] || fixed(r)) continue;
    if (score[r + 1] - score[r] < 2.5 || score[r] - score[r - 1] < 2) continue;
    var gap = 0;
    while (!on[r - 1 - gap]) {
      gap++;
    }
    if (gap + 1 <= s.breakLen + 1 && runFrom(r + 1) >= s.minDrop) {
      on[r] = false;
      r++;
    }
  }

  // 3. Outro: the song finishes without kicks (if the last drop stays long
  //    enough).
  //    The dice may give it its other size (1 <-> 2 blocks); with Some,
  //    only when the intro kept its own.
  var outro = s.outro;
  var r0 = n - 1;
  while (r0 > 0 && on[r0 - 1]) {
    r0--;
  }
  if (outro > 0 &&
      off != null &&
      !(some && introChanged) &&
      (n - r0) - (3 - outro) >= s.minDrop &&
      dice.chance(DiceTag.outroLen, 0, dice.lots ? 0.50 : 0.30)) {
    outro = 3 - outro;
  }
  var pinnedEnd = false;
  for (var k = math.max(0, n - outro); k < n; k++) {
    if (k < locks.length && locks[k] == true) pinnedEnd = true;
  }
  if (outro > 0 && on[n - 1] && n >= 12 && !pinnedEnd) {
    if ((n - r0) - outro >= s.minDrop) setOff(n - outro, n);
  }

  // 4. Long kick runs get breaks: as evenly as possible, on the quietest
  //    blocks near the even split, and where the song itself changes: a
  //    break that starts where the song falls back, or ends where it
  //    lifts (the drop comes in with it), is worth a little. Only clear
  //    steps (2 score units and up) count, so flat songs arrange as
  //    before.
  double lift(int k) =>
      0 < k && k < n ? (score[k] - score[k - 1]).clamp(0.0, 6.0) : 0.0;
  double fall(int k) =>
      0 < k && k < n ? (score[k - 1] - score[k]).clamp(0.0, 6.0) : 0.0;
  double changeBonus(int c, int bl) {
    final up = lift(c + bl), down = fall(c);
    return (up >= 2 ? 0.6 * up : 0.0) + (down >= 2 ? 0.3 * down : 0.0);
  }

  // Breaks made on the song's own one-block dip before a drop (step 5
  // leaves them one block long: the build fills them).
  final dipBreaks = <int>{};
  final firstStart = on.indexOf(true);
  var firstRun = 0;
  int? firstSplit;
  var i = 0;
  while (i < n) {
    if (!on[i]) {
      i++;
      continue;
    }
    var j = i;
    while (j < n && on[j]) {
      j++;
    }
    if (i == firstStart) firstRun = j - i;
    var start = i;
    var splitNo = 0;
    while (j - start > s.maxDrop + 1) {
      final len = j - start;
      final idx = i * 256 + splitNo;
      // The dice move the drop length they aim for by a pair of blocks.
      final jitter = dice.on
          ? const [-2, 0, 2][dice.pick(
              DiceTag.dropLen,
              idx,
              dice.lots ? const [30.0, 40.0, 30.0] : const [20.0, 60.0, 20.0],
            )]
          : 0;
      // Full-size drops around a full break, then a short break; a run far
      // too long for both (over 1.5 drops) still splits, into shorter
      // drops. The song's own one-block dip before a lift is a break too,
      // but only competes when the usual split lands on loud music.
      final tries = <({int md, int bl, double pen, bool dip})>[];
      void addTry(int md, int bl, double pen, {bool dip = false}) {
        if (tries.any((t) => t.md == md && t.bl == bl)) return;
        tries.add((md: md, bl: bl, pen: pen, dip: dip));
      }

      addTry(s.minDrop, s.breakLen, 0);
      addTry(s.minDrop, 2, 0.5);
      if (len > 1.5 * s.maxDrop) addTry(2, 2, 1.0);
      addTry(math.max(2, s.minDrop - 1), 1, 0.25, dip: true);
      final cands = <_SplitCand>[];
      for (var ti = 0; ti < tries.length; ti++) {
        final (:md, :bl, :pen, :dip) = tries[ti];
        var m = 1;
        while (m < len && (len - m * bl) / (m + 1) > s.maxDrop + 1) {
          m++;
        }
        final d =
            ((2 * ((len - m * bl) / (m + 1) / 2).round()).clamp(md, s.maxDrop) +
                    jitter)
                .clamp(md, s.maxDrop);
        final top = math.min(start + s.maxDrop, j - md - bl);
        for (var c = start + md; c <= top; c += dip ? 1 : 2) {
          var pinned = false;
          for (var k = c; k < c + bl; k++) {
            if (fixed(k)) pinned = true;
          }
          if (pinned) continue;
          if (dip && !(fall(c) >= 1.5 && lift(c + 1) >= 2)) continue;
          var sum = 0.0;
          for (var k = c; k < c + bl; k++) {
            sum += score[k];
          }
          final parts = _splitParts(score, c, bl, hi);
          // A short drop next to it, clearly quieter than the break (2 and
          // up, so flat songs arrange as before): the song's lift is
          // somewhere else.
          var weak = 0.0;
          for (final (a, b) in [(start, c), (c + bl, j)]) {
            if (b - a < s.minDrop && b > a) {
              var ds = 0.0;
              for (var k = a; k < b; k++) {
                ds += score[k];
              }
              if (ds / (b - a) < sum / bl - 2) weak += 2;
            }
          }
          cands.add(
            _SplitCand(
              c: c,
              bl: bl,
              tryNo: ti,
              dip: dip,
              base:
                  (sum / bl * 2).round() / 2 +
                  1.5 * (c - (start + d)).abs() / 2 -
                  changeBonus(c, bl),
              loudPen: parts.loudPen,
              anticlimax: parts.anticlimax,
              tryPen: pen,
              weakDrop: weak,
            ),
          );
        }
      }
      // How much the song changes where a break starts and ends (see
      // [blockNovelty]): ties go to the break on the song's own seams.
      double seams(_SplitCand x) {
        double at(int k) => k < novelty.length ? novelty[k] : 0.0;
        return at(x.c) + at(x.c + x.bl);
      }

      // Today's split: the first try that fits, its cheapest candidate
      // (ties to the clearer seams, then the later block).
      _SplitCand? best;
      for (var ti = 0; ti < tries.length && best == null; ti++) {
        if (tries[ti].dip) continue;
        for (final x in cands) {
          if (x.tryNo != ti) continue;
          if (best == null ||
              x.base < best.base - 1e-9 ||
              ((x.base - best.base).abs() <= 1e-9 && seams(x) >= seams(best))) {
            best = x;
          }
        }
      }
      if (best == null) break;
      // It lands on loud music (or one louder than the drop after it):
      // every layout competes, penalties and all (ties: the earlier try,
      // then the later block).
      final firstTry = best.tryNo;
      final gate = best.penalty > 0;
      if (gate) {
        for (final x in cands) {
          final d = x.full - best!.full;
          if (d < -1e-9 ||
              (d.abs() <= 1e-9 &&
                  x.tryNo == best.tryNo &&
                  (seams(x) > seams(best) + 1e-9 ||
                      ((seams(x) - seams(best)).abs() <= 1e-9 &&
                          x.c > best.c)))) {
            best = x;
          }
        }
      }
      var pick = best!;
      if (dice.on) {
        // As loud as [loudBreakBlocks] would find it (score part): within
        // 3 of `hi`, or of the drops around it (the run before it and up
        // to a full drop after it). The pool's own limits allow a break up
        // to `hi - 1.25`, which can still sit as loud as those drops.
        bool loudAt(int c, int bl) {
          var sum = 0.0, drops = 0.0, nd = 0;
          for (var k = c; k < c + bl; k++) {
            sum += score[k];
          }
          for (final (a, b) in [
            (start, c),
            (c + bl, math.min(j, c + bl + s.maxDrop)),
          ]) {
            for (var k = a; k < b; k++) {
              drops += score[k];
              nd++;
            }
          }
          final mean = sum / bl;
          return mean >= hi - 3 || (nd > 0 && mean >= drops / nd - 3);
        }

        // The dice: one of the places that cost about as much (the
        // cheaper, the likelier), never a loud one (unless today's pick
        // is loud too) or one the drop after it would not lift from; the
        // first drop no shorter than without dice.
        final strong = i == firstStart && splitNo == 0 ? off?.firstSplit : null;
        final bestLoud = loudAt(pick.c, pick.bl);
        final pool = [
          for (final x in cands)
            if ((gate || x.tryNo == firstTry) &&
                x.anticlimax == 0 &&
                x.weakDrop == 0 &&
                x.loudPen <= 0.5 &&
                (bestLoud || !loudAt(x.c, x.bl)) &&
                (strong == null || x.c >= strong))
              x,
        ];
        if (pool.isNotEmpty) {
          var low = double.infinity;
          for (final x in pool) {
            low = math.min(low, x.full);
          }
          final near = [
            for (final x in pool)
              if (x.full <= low + (dice.lots ? 1.5 : 0.75) + 1e-9) x,
          ];
          pick =
              near[dice.pick(DiceTag.split, idx, [
                for (final x in near) math.exp(-(x.full - low) / 0.4),
              ])];
        }
      }
      if (i == firstStart && splitNo == 0) firstSplit = pick.c;
      setOff(pick.c, pick.c + pick.bl);
      if (pick.dip) dipBreaks.add(pick.c);
      start = pick.c + pick.bl;
      splitNo++;
    }
    i = j;
  }

  // 5. A one-block break is too short to breathe: take one more block from
  //    the drop before it (the next drop keeps its start). The song's own
  //    dip stays as it is.
  for (var g = 1; g < n - 1; g++) {
    if (on[g] ||
        !on[g - 1] ||
        !on[g + 1] ||
        fixed(g) ||
        fixed(g - 1) ||
        dipBreaks.contains(g)) {
      continue;
    }
    var r0 = g - 1;
    while (r0 > 0 && on[r0 - 1]) {
      r0--;
    }
    if (g - r0 - 1 >= s.minDrop) on[g - 1] = false;
  }

  // 6. Single-block kick runs are too short to feel like a drop.
  final runs = <(int, int)>[];
  for (var k = 0; k < n;) {
    if (!on[k]) {
      k++;
      continue;
    }
    var e = k;
    while (e < n && on[e]) {
      e++;
    }
    runs.add((k, e));
    k = e;
  }
  if (runs.length > 1) {
    for (final (rs, re) in runs) {
      if (re - rs == 1 && !fixed(rs)) on[rs] = false;
    }
  }

  // 7. No drop on the song's quietest block (between the first and the
  //    last kick block) while a louder one is next to it: the drop moves
  //    off it by a phrase (2 blocks, so it stays on the 8-bar lines),
  //    see [moveOffQuietest].
  moveOffQuietest(on, score, s, fixed);
  if (!on.contains(true)) {
    return (on: seeded, introForced: false, firstRun: 0, firstSplit: null);
  }
  assert(() {
    for (var k = 0; k < n; k++) {
      if (fixed(k) && on[k] != locks[k]) return false;
    }
    return true;
  }(), 'a pinned block moved');
  return (
    on: on,
    introForced: introForced,
    firstRun: firstRun,
    firstSplit: firstSplit,
  );
}

/// How much louder (score units) a block next to the quietest one must be
/// for [moveOffQuietest] to move a drop off it.
const quietestMargin = 1.5;

/// [arrangeBlocks] step 7: when the quietest block between the first and
/// the last kick block of [on] has kicks and a block next to it is louder
/// ([score], by [quietestMargin] and up), its drop moves off it by 2
/// blocks, in place: the whole drop moves away from it into the break on
/// its other side when that break keeps 2 blocks or more (or goes, joining the drop before or after it
/// into one no longer than `maxDrop + 1`), and the 2 blocks it takes are
/// louder than the 2 it leaves; else, when the drop keeps
/// [StructureShape.minDrop] blocks, the drop ends (or starts) 2 blocks
/// sooner (later). Only where the quietest block is in the first or last
/// 2 blocks of its drop, and never across a [fixed] block. Returns whether
/// it moved.
bool moveOffQuietest(
  List<bool> on,
  List<double> score,
  StructureShape s,
  bool Function(int) fixed,
) {
  final n = on.length;
  final first = on.indexOf(true), last = on.lastIndexOf(true);
  if (first < 0 || last - first < 4) return false;
  var q = first;
  for (var k = first; k <= last; k++) {
    if (score[k] < score[q]) q = k;
  }
  if (!on[q]) return false;
  final louder =
      (q > 0 && score[q - 1] >= score[q] + quietestMargin) ||
      (q + 1 < n && score[q + 1] >= score[q] + quietestMargin);
  if (!louder) return false;
  var d0 = q, d1 = q + 1;
  while (d0 > 0 && on[d0 - 1]) {
    d0--;
  }
  while (d1 < n && on[d1]) {
    d1++;
  }
  bool free(int a, int b) {
    for (var k = a; k < b; k++) {
      if (fixed(k)) return false;
    }
    return true;
  }

  double sum(int a, int b) {
    var x = 0.0;
    for (var k = a; k < b; k++) {
      x += score[k];
    }
    return x;
  }

  void set(int a, int b, bool v) {
    for (var k = a; k < b; k++) {
      on[k] = v;
    }
  }

  // The kickless span before / after the drop, and whether a drop lies
  // beyond it (else it is the intro or the outro: never moved into).
  var g0 = d0;
  while (g0 > 0 && !on[g0 - 1]) {
    g0--;
  }
  var g1 = d1;
  while (g1 < n && !on[g1]) {
    g1++;
  }
  final dropBefore = g0 > 0, dropAfter = g1 < n;
  int runBefore() {
    var r = g0;
    while (r > 0 && on[r - 1]) {
      r--;
    }
    return g0 - r;
  }

  int runAfter() {
    var r = g1;
    while (r < n && on[r]) {
      r++;
    }
    return r - g1;
  }

  // Earlier: q in the drop's last 2 blocks, the break before shrinks.
  if (q >= d1 - 2 &&
      dropBefore &&
      d0 - g0 >= 2 &&
      (d0 - g0 - 2 >= 2 ||
          (d0 - g0 == 2 && runBefore() + d1 - d0 <= s.maxDrop + 1)) &&
      free(d0 - 2, d0) &&
      free(d1 - 2, d1) &&
      sum(d0 - 2, d0) > sum(d1 - 2, d1)) {
    set(d0 - 2, d0, true);
    set(d1 - 2, d1, false);
    return true;
  }
  // Later: q in the drop's first 2 blocks, the break after shrinks.
  if (q < d0 + 2 &&
      dropAfter &&
      g1 - d1 >= 2 &&
      (g1 - d1 - 2 >= 2 ||
          (g1 - d1 == 2 && runAfter() + d1 - d0 <= s.maxDrop + 1)) &&
      free(d1, d1 + 2) &&
      free(d0, d0 + 2) &&
      sum(d1, d1 + 2) > sum(d0, d0 + 2)) {
    set(d1, d1 + 2, true);
    set(d0, d0 + 2, false);
    return true;
  }
  // Shorter: the drop gives its quiet end (or start) to the break.
  if (d1 - d0 - 2 >= s.minDrop) {
    if (q >= d1 - 2 && free(d1 - 2, d1)) {
      set(d1 - 2, d1, false);
      return true;
    }
    if (q < d0 + 2 && free(d0, d0 + 2)) {
      set(d0, d0 + 2, false);
      return true;
    }
  }
  return false;
}

/// The automatic arrangement for [o], around the user's [locks], with the
/// take's [dice].
({List<bool> on, bool introForced}) autoArrange(
  List<double> score,
  ZaagOptions o,
  double beatSec, {
  List<bool?> locks = const [],
  StructureDice dice = StructureDice.off,
  List<double> novelty = const [],
  List<bool>? shape,
}) {
  if (shape != null && shape.length == score.length) {
    final on = [
      for (var i = 0; i < shape.length; i++)
        (i < locks.length ? locks[i] : null) ?? shape[i],
    ];
    return (on: on, introForced: introForcedFor(on, score));
  }
  return arrangeBlocks(
    chooseKickBlocks(score, o.amount),
    score,
    o.structure == Structure.off ? null : StructureShape.of(o, beatSec),
    locks: locks,
    dice: dice,
    novelty: novelty,
  );
}

/// The kick parts the song was put together for (see [Analysis.cut]), by 4-bar
/// blocks; null where they are to be picked (see [arrangeBlocks]).
List<bool>? plannedBlocks(Analysis a, ZaagOptions o) =>
    a.cut.isEmpty || o.structure == Structure.off
    ? null
    : SongCut.of(a.cut)?.shape;

/// DJ mode's arrangement of [on] (kicks per 4-bar block of [a], whose
/// blocks start on phrase or half lines, see [Analysis.phraseAligned]):
/// every drop starts on a phrase line (a start on a half line moves 4 bars
/// to the phrase line where a hook starts, else to the later one), lasts
/// 16 or 32 bars ([len]; auto: 32 for a drop of 24 bars or more), and a
/// break between drops is 8 bars at least, 16 when it would be 24. A drop
/// that would run past the song's end is cut back to 16 bars, or runs to
/// the end when even that does not fit. [locks] (the editor's pinned
/// blocks) always win.
List<bool> djArrange(
  List<bool> on,
  Analysis a,
  DropLength len, {
  List<bool?> locks = const [],
}) {
  final n = on.length;
  bool phrase(int b) => a.isPhraseLine(4 * b);
  bool hookStarts(int b) {
    final h = a.barHook;
    final bar = 4 * b;
    if (bar >= h.length) return false;
    return h[bar] >= 0.85 && (bar == 0 || h[bar - 1] < 0.85);
  }

  final runs = <(int, int)>[];
  for (var i = 0; i < n;) {
    if (!on[i]) {
      i++;
      continue;
    }
    var j = i;
    while (j < n && on[j]) {
      j++;
    }
    runs.add((i, j));
    i = j;
  }
  final out = List.filled(n, false);
  var end = -1; // where the last drop ended
  for (final (s, e) in runs) {
    var start = s;
    if (!phrase(s)) {
      final early = s - 1, late = s + 1;
      start = early >= 0 && hookStarts(early) && !hookStarts(late)
          ? early
          : late;
    }
    if (end >= 0) {
      var gap = start - end;
      if (gap < 2) gap = 2;
      if (gap == 6) gap = 4;
      start = end + gap;
    }
    if (start >= n) break;
    final want = switch (len) {
      DropLength.short => 4,
      DropLength.long => 8,
      DropLength.auto => e - s >= 6 ? 8 : 4,
    };
    var stop = start + want;
    if (stop > n) stop = start + 4 <= n ? start + 4 : n;
    if (stop - start < 2) break;
    for (var b = start; b < stop; b++) {
      out[b] = true;
    }
    end = stop;
  }
  return [
    for (var b = 0; b < n; b++) b < locks.length ? locks[b] ?? out[b] : out[b],
  ];
}

/// Per 4-bar block, how much the song changes where it starts (0 for the
/// first): the mid band (dB, see [Analysis.barMidDb]), how busy it is (3
/// dB for the whole range, [Analysis.barDensity]) and the chords (2 dB when
/// none of the top notes of the 2 bars before are among those of the 2
/// after, [Analysis.barTopPcs]), from one block to the next. A tie-break
/// for where breaks go; all 0 for results without these.
List<double> blockNovelty(Analysis a) {
  final n = a.bars ~/ 4;
  double avg(List<double> v, int b) =>
      (v[b] + v[b + 1] + v[b + 2] + v[b + 3]) / 4;
  double avgDb(List<double> v, int b) {
    var p = 0.0;
    for (var k = b; k < b + 4; k++) {
      p += math.pow(10, v[k] / 10);
    }
    return 10 * math.log(p / 4) / math.ln10;
  }

  Set<int> tops(int from, int to) => {
    for (var b = math.max(0, from); b < math.min(to, a.barTopPcs.length); b++)
      ...a.barTopPcs[b].take(2),
  };
  return [
    for (var k = 0; k < n; k++)
      () {
        if (k == 0) return 0.0;
        final b = 4 * k;
        var x = 0.0;
        if (a.barMidDb.length >= b + 4) {
          x += (avgDb(a.barMidDb, b) - avgDb(a.barMidDb, b - 4)).abs();
        }
        if (a.barDensity.length >= b + 4) {
          x += 3 * (avg(a.barDensity, b) - avg(a.barDensity, b - 4)).abs();
        }
        if (a.barTopPcs.length >= b + 2) {
          final p = tops(b - 2, b), q = tops(b, b + 2);
          final all = p.union(q);
          if (all.isNotEmpty) {
            x += 2 * (1 - p.intersection(q).length / all.length);
          }
        }
        return x;
      }(),
  ];
}

/// Whether a (frozen) arrangement starts with a forced intro: kicks start
/// later than the song gets loud, so the intro gets the quiet, filtered
/// treatment.
bool introForcedFor(List<bool> on, List<double> score) {
  final n = on.length;
  final first = on.indexOf(true);
  if (n == 0 || first <= 0) return false;
  final hi = hiScore(score);
  for (var k = 0; k < first; k++) {
    if (score[k] >= hi - 8) return true;
  }
  return false;
}

/// The power mean of [count] dB values of [v] from [from], dB (as
/// [blockScores] averages a block).
double _meanDb(List<double> v, int from, int count) {
  var p = 0.0;
  for (var k = from; k < from + count; k++) {
    p += math.pow(10, v[k] / 10);
  }
  return 10 * math.log(p / count) / math.ln10;
}

/// How much the mid band (200 Hz-8 kHz, [Analysis.barMidDb]) counts in a
/// block score next to the overall and the low-band loudness.
const blockMidWeight = 1.0;

/// dB a block gains in its score for being as busy as the song's busiest
/// bars ([Analysis.barDensity] 1).
const blockDensityDb = 3.0;

/// 4-bar block scores: loudness plus kick/bass-band loudness (drops are loud
/// AND heavy in the low end; breakdowns and intros lose their kick and
/// bass), plus the mid band (the chords, leads and voice a chorus adds; a
/// part where only the bass plays on looks as loud as the chorus by its
/// low end alone) and how busy the bars are. The three levels are scaled
/// back to the range of the first two (so the planner's dB steps keep
/// their size); results without the mid band score as before.
List<double> blockScores(Analysis a) {
  double avgDb(List<double> v, int b) {
    var p = 0.0;
    for (var k = b; k < b + 4; k++) {
      p += math.pow(10, v[k] / 10);
    }
    return 10 * math.log(p / 4) / math.ln10;
  }

  double avg(List<double> v, int b) =>
      (v[b] + v[b + 1] + v[b + 2] + v[b + 3]) / 4;

  return [
    for (var b = 0; b + 4 <= a.bars; b += 4)
      () {
        final two =
            avgDb(a.barDb, b) +
            (a.barLowDb.length >= b + 4
                ? avgDb(a.barLowDb, b)
                : avgDb(a.barDb, b));
        if (a.barMidDb.length < b + 4) return two;
        final three =
            (two + blockMidWeight * avgDb(a.barMidDb, b)) *
            2 /
            (2 + blockMidWeight);
        return a.barDensity.length >= b + 4
            ? three + blockDensityDb * avg(a.barDensity, b)
            : three;
      }(),
  ];
}

/// Whether two bars' kick positions (fractions of a bar) are the same.
bool _samePositions(List<double> x, List<double> y) {
  if (x.length != y.length) return false;
  for (var i = 0; i < x.length; i++) {
    if ((x[i] - y[i]).abs() > 1e-9) return false;
  }
  return true;
}

/// Where [p]'s kicks fall in song bar [bar], as fractions of the bar, with
/// [perBar] kick beats per song bar (4: x1, 8: x2, 6: 3:2). The pattern
/// runs on in kick bars of 4 kick beats; at 3:2 a kick bar spans one and a
/// half song bars, so odd bars start half way through one. Every song bar
/// opens on a kick: where the kick bar has none there (bounce at 3:2), the
/// bar gets one on the 1.
List<double> kickPositions(KickPattern p, int bar, int perBar) {
  final pos = [
    for (var x = 0; x < perBar; x++)
      for (final s in p.inBar((bar * perBar + x) ~/ 4))
        if (s ~/ 4 == (bar * perBar + x) % 4) (x + (s % 4) / 4) / perBar,
  ];
  if (pos.isEmpty || pos.first != 0) pos.insert(0, 0.0);
  return pos;
}

// Groove cells, in 16ths of one kick bar (0-15), or of two (0-31). Each
// starts on the 1 and leaves at least an 8th between kicks.
const _syncCells = [
  [0, 4, 8, 14],
  [0, 6, 8, 12],
  [0, 4, 10, 12],
  [0, 6, 12],
  [0, 4, 8, 11, 14],
];
const _brokenCells = [
  [0, 10, 16, 26],
  [0, 6, 10, 16, 22, 28],
  [0, 10, 16, 19, 26],
  [0, 6, 16, 22, 26],
];
const _hemiola = [0, 6, 12, 18, 24, 28]; // 3+3+3+3+2+2 eighths

/// The kick 16ths (0-15) of kick bar [kickBar] for groove [g], or null:
/// play the bar's normal groove. [bar]: the song bar in the part; [m]: kick
/// bars per song bar (1 or 2); [anchor]: a bar that stays plain (a phrase's
/// first bar, a phrase end, a stop, the fake drop, the part's last bar);
/// [phrase]: the phrase in the part; [start]: the part's dice offset.
/// Half-time, dembow and bounce already syncopate: they keep their own.
List<int>? grooveCell(
  Groove g,
  KickPattern base, {
  required int bar,
  required int kickBar,
  required int m,
  required bool anchor,
  required int phrase,
  required int start,
}) {
  if (g == Groove.onBeat || anchor) return null;
  if (base != KickPattern.straight &&
      base != KickPattern.gallop &&
      base != KickPattern.roll) {
    return null;
  }
  List<int> half(List<int> cell, int h) => [
    for (final s in cell)
      if (s ~/ 16 == h) s % 16,
  ];
  switch (g) {
    case Groove.onBeat:
      return null;
    case Groove.syncopated:
      // Every other bar, so the groove comes home on the 1 in between.
      return bar.isOdd
          ? _syncCells[(start + phrase) % _syncCells.length]
          : null;
    case Groove.broken:
      // A 2-bar cell, a new one each phrase (never the same twice in a row).
      return half(
        _brokenCells[(start + phrase) % _brokenCells.length],
        (kickBar - m) % 2,
      );
    case Groove.threeOverFour:
      // Threes across bars 1-2 of each 4, resolving on bar 3.
      final r = bar % 4;
      if (r != 1 && r != 2) return null;
      return half(_hemiola, (kickBar - m * (bar - r + 1)) % 2);
  }
}

/// The fill kinds for one kick part's [count] phrase ends, drawn with
/// [roll] from [kinds] (see the fills in [planKicks]; 7 is the breath):
/// never the same kind twice in a row, at most one breath (the music
/// dropping out wears off fast), and with two fills or more the last one
/// from [heavy], so the part ends on a big one.
List<int> fillPlan(
  int count,
  List<int> kinds,
  Set<int> heavy,
  int Function(int) roll,
) {
  const breath = 7;
  final out = <int>[];
  if (kinds.isEmpty) return out;
  // What may follow [prev] (after [breathed]).
  List<int> after(int? prev, bool breathed) => [
    for (final k in kinds)
      if (k != prev && !(k == breath && breathed)) k,
  ];
  bool heavyAfter(int prev, bool breathed) =>
      after(prev, breathed).any(heavy.contains);
  for (var i = 0; i < count; i++) {
    final breathed = out.contains(breath);
    var pool = after(out.isEmpty ? null : out.last, breathed);
    if (count >= 2 && i == count - 2) {
      // Leave a big fill for the end (not the only one, not the breath
      // already used).
      final open = [
        for (final k in pool)
          if (heavyAfter(k, breathed || k == breath)) k,
      ];
      if (open.isNotEmpty) pool = open;
    }
    if (count >= 2 && i == count - 1) {
      final big = [
        for (final k in pool)
          if (heavy.contains(k)) k,
      ];
      if (big.isNotEmpty) pool = big;
    }
    if (pool.isEmpty) pool = kinds; // a single kind can only repeat
    out.add(pool[roll(pool.length)]);
  }
  return out;
}

/// What one song bar of the Latin chops program ([Fills.phrase]) plays.
/// Steps are 16ths of the bar (0-15); see [latinBarKicks] for the kick
/// grid at other kick ratios.
enum LatinBar {
  /// The bar's own groove.
  plain,

  /// Phrase start (r = 0): four gated 16ths on beat 1, then the groove.
  downbeatStutter,

  /// r = 1: beat 4 cut, a pickup kick on step 15.
  pickup,

  /// r = 1: beat 4 cut, ghost 16ths on steps 12-15 at -14 dB.
  ghosts,

  /// r = 1: 8ths on beat 4 (steps 12 and 14).
  eighths,

  /// r = 1: an octave-up 32nd pickup on step 15.5 (a fifth up, the fifth
  /// below or a fourth where the octave would fold down, see
  /// [kickTuningWithRise], or the note would leave the key): always a jump.
  octavePickup,

  /// r = 2: a full-level 16th roll on beat 4.
  roll,

  /// r = 2: 16ths on beat 3, then 8ths on beat 4.
  beat3Run,

  /// Chop (r = 3): no kicks for three beats (the song plays on), then a
  /// 16th roll on steps 12-14 and a hard gate before the downbeat.
  barRoll,

  /// Chop: kicks on beats 1 and 2, none on beats 3-4 but a pickup on 15.
  halfBar,

  /// Chop: a short, hard-gated kick on each beat.
  staccato,

  /// Chop: beats 1-3, gated 32nds on steps 10-11.5, 8ths on beat 4.
  stutter,

  /// r = 0: beat 4 cut (the beat-3 kick stops on it, the snare comes up).
  cut,

  /// r = 0: the beat-4 kick cut after about a 16th and a half, then a low
  /// swell into the 1: the kick's settled tone, dark, on 32nds from step
  /// 13.5, rising -16 to -5 dB, stopping 10 ms before the downbeat.
  swell,

  /// Answer ([latinPhrasePlan]): one kick on the 1, then the song alone.
  call,

  /// Answer: the song alone for three beats, two short kicks on beat 4.
  callBack,

  /// Each half of the bar stops after a kick and a half.
  halfStops;

  /// Whether this is a chop bar (the 4th bar of each phrase).
  bool get isChop => const {
    barRoll,
    halfBar,
    staccato,
    stutter,
    call,
    callBack,
  }.contains(this);
}

/// The dice of a Latin chops part (see [latinBarPlan]), seeded like its
/// riffs ([runSeed]) but on a stream of their own, so the program never
/// moves a riff, fill or dive.
int latinSeed(int base, int block, int reroll) =>
    runSeed(base ^ 0x4C61744E, block, reroll);

/// The Latin chops program ([Fills.phrase]) for a kick part of [bars] song
/// bars, from the part's dice [seed] (see [latinSeed]). The part runs in
/// 4-bar phrases, r = bar % 4 counted from its first bar (the reference
/// chops the 4th bar of every phrase and varies beat 4 in 83 % of the
/// others):
/// - r = 0: from the part's second phrase on, 15 % open with a downbeat
///   stutter; else 55 % a beat-4 event: 8ths (45 %), beat 4 cut (30 %) or
///   a low swell into the next bar (25 %);
/// - r = 1: 95 % a beat-4 event: a pickup (35 %), ghost 16ths (20 %),
///   8ths (30 %) or an octave pickup (15 %);
/// - r = 2: 45 % a full-level 16th roll on beat 4, 20 % 16ths on beat 3
///   into 8ths, 25 % 8ths on beat 4;
/// - r = 3: always a chop bar: a bar roll (40 %), half a bar (30 %),
///   staccato (20 %) or a 32nd stutter (10 %), never the kind of the part's
///   chop before.
///
/// Never three plain bars in a row (a bar that would be the third varies
/// all the same, as does one that would make the plain drop end the
/// third). The part's last bar is the drop's end: plain, or with [endChop]
/// (the song ends on one last kick right after it) a staccato chop; a chop
/// bar right before that one plays plain instead (two chop bars in a row
/// would chop twice). [skip]: bars that keep their own kicks (half-time
/// bars, a stop); every bar draws its dice all the same, so a skipped bar
/// never moves later ones.
List<LatinBar> latinBarPlan(
  int bars,
  int seed, {
  bool Function(int bar)? skip,
  bool endChop = false,
}) {
  var s = seed & 0x7fffffff;
  double u() {
    s = (s * 1103515245 + 12345) & 0x7fffffff;
    return (s >> 8) / (1 << 23);
  }

  // [kinds] drawn by [w] (weights), from [x] in 0..1.
  LatinBar pick(List<LatinBar> kinds, List<double> w, double x) {
    final sum = w.fold(0.0, (a, b) => a + b);
    var acc = 0.0;
    for (var i = 0; i < kinds.length; i++) {
      acc += w[i] / sum;
      if (x < acc) return kinds[i];
    }
    return kinds.last;
  }

  const chops = [
    LatinBar.barRoll,
    LatinBar.halfBar,
    LatinBar.staccato,
    LatinBar.stutter,
  ];
  const chopW = [40.0, 30.0, 20.0, 10.0];
  // The beat-4 events per r (0-2), drawn by [y].
  LatinBar event(int r, double y) => switch (r) {
    0 => pick(
      const [LatinBar.eighths, LatinBar.cut, LatinBar.swell],
      const [45, 30, 25],
      y,
    ),
    1 => pick(
      const [
        LatinBar.pickup,
        LatinBar.ghosts,
        LatinBar.eighths,
        LatinBar.octavePickup,
      ],
      const [35, 20, 30, 15],
      y,
    ),
    _ => pick(
      const [LatinBar.roll, LatinBar.beat3Run, LatinBar.eighths],
      const [45, 20, 25],
      y,
    ),
  };
  LatinBar? lastChop;
  var plainRun = 0; // plain groove bars right before this one
  final out = <LatinBar>[];
  for (var bar = 0; bar < bars; bar++) {
    // Two draws per bar, always.
    final x = u(), y = u();
    if (bar == bars - 1) {
      out.add(endChop ? LatinBar.staccato : LatinBar.plain);
      continue;
    }
    final r = bar % 4;
    LatinBar kind;
    if (r == 3) {
      // A chop bar never plays the part's chop before; right before the
      // staccato end bar it plays plain.
      if (endChop && bar == bars - 2) {
        kind = LatinBar.plain;
      } else {
        kind = lastChop = pick(
          [
            for (final k in chops)
              if (k != lastChop) k,
          ],
          [
            for (var i = 0; i < chops.length; i++)
              if (chops[i] != lastChop) chopW[i],
          ],
          y,
        );
      }
    } else {
      kind = switch (r) {
        0 when bar >= 4 && x < 0.15 => LatinBar.downbeatStutter,
        0 => x < (bar >= 4 ? 0.7 : 0.55) ? event(0, y) : LatinBar.plain,
        1 => x < 0.95 ? event(1, y) : LatinBar.plain,
        _ => x < 0.9 ? event(2, y) : LatinBar.plain,
      };
      // Never a third plain bar in a row (a plain bar coming next counts:
      // the plain drop end, or the chop bar before a staccato end).
      final plainEnd =
          (!endChop && bar == bars - 2) ||
          (endChop && bar == bars - 3 && (bar + 1) % 4 == 3);
      if (kind == LatinBar.plain &&
          (plainRun >= 2 || (plainEnd && plainRun >= 1))) {
        kind = event(r, y);
      }
    }
    plainRun = kind == LatinBar.plain ? plainRun + 1 : 0;
    // A skipped bar plays its own kicks; the run goes on as drawn, so it
    // moves no other bar.
    out.add((skip?.call(bar) ?? false) ? LatinBar.plain : kind);
  }
  return out;
}

/// Where the kicks go on the last two beats of every phrase's second bar,
/// semitones from the note they stand on: the same turn all through an edit
/// with the dice [seed].
List<int> latinHook(int seed) => const [
  [3, -2],
  [0, 3],
  [-2, -2],
  [3, 2],
  [0, -2],
][(seed >> 5) % 5];

/// The Latin chops program in phrases: three steady bars of the groove, with
/// one small turn in them at most, and a fourth that answers: a single kick
/// and the song alone, two kicks into the next phrase, half a bar or a roll,
/// never the one before. The part's last bar as in [latinBarPlan], whose
/// [seed], [skip] and [endChop] these are.
List<LatinBar> latinPhrasePlan(
  int bars,
  int seed, {
  bool Function(int bar)? skip,
  bool endChop = false,
}) {
  final r = math.Random(seed & 0x7fffffff);
  const answers = [
    LatinBar.call,
    LatinBar.callBack,
    LatinBar.halfBar,
    LatinBar.barRoll,
  ];
  const weights = [0.35, 0.35, 0.15, 0.15];
  LatinBar? last;
  final out = <LatinBar>[];
  for (var at = 0; at < bars; at += 4) {
    // (Drawn for every phrase, whatever plays.)
    final x = r.nextDouble(), y = r.nextDouble();
    var z = r.nextDouble();
    final turn = x < 0.45
        ? (2, y < 0.5 ? LatinBar.roll : LatinBar.eighths)
        : x < 0.6
        ? (1, y < 0.5 ? LatinBar.eighths : LatinBar.ghosts)
        : x < 0.75 && at > 0
        ? (0, LatinBar.halfStops)
        : null;
    z *= 1 - (last == null ? 0 : weights[answers.indexOf(last)]);
    for (var i = 0; i < answers.length; i++) {
      if (answers[i] == last) continue;
      z -= weights[i];
      if (z < 0 || i == answers.length - 1) {
        last = answers[i];
        break;
      }
    }
    for (var b = at; b < math.min(at + 4, bars); b++) {
      final kind = b == bars - 1
          ? (endChop ? LatinBar.staccato : LatinBar.plain)
          : b % 4 == 3
          ? (endChop && b == bars - 2 ? LatinBar.plain : last!)
          : b % 4 == turn?.$1
          ? turn!.$2
          : LatinBar.plain;
      out.add((skip?.call(b) ?? false) ? LatinBar.plain : kind);
    }
  }
  return out;
}

/// The gain of the Latin chops program's ghost 16ths (-14 dB).
const kGhostGain = 0.2;

/// One song bar of the Latin chops program, laid out (see
/// [latinBarKicks]). Positions are fractions of the song bar.
class LatinKicks {
  /// Every kick of the bar, ascending (the groove's it keeps and the
  /// program's own).
  final List<double> pos;

  /// The kicks the program adds, with their gain (1 = full level; rolls
  /// and stutters never fade). The groove's keep their own.
  final Map<double, double> gain;

  /// The program's kicks that jump up (the octave pickup).
  final Set<double> up;

  /// The most each gated kick rings, seconds (the others ring until the
  /// next hit, [kGateLead] short of it).
  final Map<double, double> gate;

  /// Gated kicks that stop right where their own kick-free span starts (a
  /// staccato chop's), at that point of the bar: on the song's beats it is
  /// the gate, so each chop rings the same on a drifting beat (no lead
  /// taken off where the beat is short, see [gate]).
  final Map<double, double> gateTo;

  /// The hard-gated kicks (a short fade, [kHardGateFade]).
  final Set<double> hard;

  /// Kick-free spans [from, to) of the bar, the song playing on.
  final List<(double, double)> free;

  /// The swell's kicks ([LatinBar.swell]): the kick's settled tone (from
  /// [kSwellSkip] into it), low-passed at [kSwellLp], not ducking.
  final Set<double> swell;
  const LatinKicks(
    this.pos, {
    this.gain = const {},
    this.up = const {},
    this.gate = const {},
    this.gateTo = const {},
    this.hard = const {},
    this.free = const [],
    this.swell = const {},
  });
}

/// Where a swell kick ([LatinBar.swell]) starts into the kick, seconds:
/// past its click, on its settled tone...
const kSwellSkip = 0.06;

/// ...low-passed here, Hz (the reference's swell: about 135 Hz and sub).
const kSwellLp = 160.0;

/// Bar [kind] of the Latin chops program over [base], the song bar's own
/// groove (fractions of the bar), in [kickBars] kick bars per song bar (1,
/// 1.5 at 3:2 or 2) of 16 kick 16ths, [stepSec] seconds each.
///
/// The program is laid out on one kick bar, in kick 16ths, so it plays the
/// same at every kick ratio (a roll is a roll of the kick's own 16ths, a
/// staccato chop gated to 0.8 of one): the kick bar that ends on the next
/// downbeat (its rolls and pickups lead into it), or the bar's first one
/// for a downbeat stutter. The groove plays on around it (at 3:2 the first
/// half kick bar, at x2 the other whole one). Every kick lies on the kick's
/// own 16ths (32nds for the stutters), so nothing needs snapping at 3:2.
LatinKicks latinBarKicks(
  LatinBar kind,
  List<double> base,
  double stepSec, {
  double kickBars = 1,
}) {
  // Kick 16ths per song bar (never fewer than the bar's own 16ths).
  final n = math.max(16, (16 * kickBars).round());
  // The program's kick bar starts on this kick 16th of the song bar.
  final w0 = kind == LatinBar.downbeatStutter ? 0 : n - 16;
  double at(num s) => (w0 + s) / n;
  // A groove kick in the program's kick bar, in its kick 16ths (0-16).
  double local(double p) => p * n - w0;
  bool inside(double p) => local(p) > -1e-6 && local(p) < 16 - 1e-6;
  // The groove's kicks the program keeps: all outside its kick bar, those
  // inside where [k] says so.
  List<double> keepIf(bool Function(double s) k) => [
    for (final p in base)
      if (!inside(p) || k(local(p))) p,
  ];
  List<double> before(double s) => keepIf((x) => x < s - 1e-6);
  var keep = base;
  final gain = <double, double>{};
  final gate = <double, double>{};
  final gateTo = <double, double>{};
  final hard = <double>{};
  final up = <double>{};
  final free = <(double, double)>[];
  final swell = <double>{};
  void add(num s, {double g = 1, double? gateSec, bool isHard = false}) {
    final p = at(s);
    gain[p] = g;
    if (gateSec != null) gate[p] = gateSec;
    if (isHard) hard.add(p);
  }

  void hole(num from, num to) => free.add((at(from), at(to)));

  switch (kind) {
    case LatinBar.plain:
      break;
    case LatinBar.downbeatStutter:
      // Four gated 16ths on beat 1, then the groove from beat 2.
      keep = keepIf((s) => s >= 4 - 1e-6);
      for (var s = 0; s < 4; s++) {
        add(s, gateSec: 0.75 * stepSec, isHard: true);
      }
    case LatinBar.pickup:
      // Beat 4 cut (the beat-3 kick stops on it), one 16th into the 1.
      keep = before(12);
      hole(12, 15);
      add(15, gateSec: math.max(0.6 * stepSec, stepSec - 0.020));
    case LatinBar.ghosts:
      keep = before(12);
      for (var s = 12; s < 16; s++) {
        add(s, g: kGhostGain);
      }
    case LatinBar.eighths:
      keep = before(12);
      add(12);
      add(14);
    case LatinBar.octavePickup:
      add(15.5, gateSec: 0.050, isHard: true);
      up.add(at(15.5));
    case LatinBar.roll:
      keep = before(12);
      for (var s = 12; s < 16; s++) {
        add(s);
      }
    case LatinBar.beat3Run:
      keep = before(8);
      for (var s = 8; s < 12; s++) {
        add(s);
      }
      add(12);
      add(14);
    case LatinBar.barRoll:
      // The music alone for three beats, a roll, silence before the 1.
      keep = keepIf((_) => false);
      hole(0, 12);
      add(12);
      add(13);
      // (The last one stops as if a kick came on step 15, hard.)
      add(
        14,
        gateSec: math.max(0.6 * stepSec, stepSec - kGateLead),
        isHard: true,
      );
      hole(15, 16);
    case LatinBar.halfBar:
      keep = keepIf((_) => false);
      add(0);
      add(4);
      hole(8, 15);
      add(15, gateSec: stepSec);
    case LatinBar.staccato:
      keep = keepIf((_) => false);
      for (var s = 0; s < 16; s += 4) {
        add(s, gateSec: 0.8 * stepSec, isHard: true);
        gateTo[at(s)] = at(s + 0.8);
        hole(s + 0.8, s + 4);
      }
    case LatinBar.stutter:
      keep = keepIf((_) => false);
      add(0);
      add(4);
      add(8);
      for (var s = 10.0; s < 12; s += 0.5) {
        add(s, gateSec: 0.5 * stepSec, isHard: true);
      }
      add(12);
      add(14);
    case LatinBar.cut:
      // Beat 4 empty: the beat-3 kick stops on it.
      keep = before(12);
      hole(12, 16);
    case LatinBar.call:
      keep = keepIf((_) => false);
      add(0);
      hole(4, 16);
    case LatinBar.callBack:
      keep = keepIf((_) => false);
      hole(0, 12);
      add(12, gateSec: 1.5 * stepSec, isHard: true);
      add(14, gateSec: 1.5 * stepSec, isHard: true);
    case LatinBar.halfStops:
      keep = keepIf((s) => (s % 8 - 4).abs() > 1e-6);
      add(4, gateSec: 2 * stepSec, isHard: true);
      add(12, gateSec: 2 * stepSec, isHard: true);
      hole(6, 8);
      hole(14, 16);
    case LatinBar.swell:
      // A short beat 4, then the swell on 32nds into the 1 (the last one
      // stops 10 ms before it, hard).
      keep = before(12);
      add(12, gateSec: 1.4 * stepSec);
      const db = [-16.0, -13.0, -10.0, -7.0, -5.0];
      for (var i = 0; i < db.length; i++) {
        final s = 13.5 + 0.5 * i;
        final last = i == db.length - 1;
        add(
          s,
          g: math.pow(10, db[i] / 20).toDouble(),
          gateSec: last ? math.max(0.02, 0.5 * stepSec - 0.010) : null,
          isHard: last,
        );
        swell.add(at(s));
      }
  }
  return LatinKicks(
    {...keep, ...gain.keys}.toList()..sort(),
    gain: gain,
    up: up,
    gate: gate,
    gateTo: gateTo,
    hard: hard,
    swell: swell,
    free: [
      for (final f in free)
        if (f.$2 > f.$1 + 1e-9) f,
    ],
  );
}

/// The dice of the kick part that starts at block [block]: the take's
/// [base] seed mixed with the block and the editor's [reroll] ("new idea")
/// count, so a part's riffs and fills never move when another part
/// changes, and each new idea is a fresh roll of the same rules.
int runSeed(int base, int block, int reroll) {
  var x = (base ^ (block * 0x9E3779B1) ^ (reroll * 0x85EBCA6B)) & 0x7fffffff;
  x = ((x ^ (x >> 16)) * 0x45d9f3b) & 0x7fffffff;
  x = ((x ^ (x >> 16)) * 0x45d9f3b) & 0x7fffffff;
  return (x ^ (x >> 16)) & 0x7fffffff;
}

/// The song's part of every take seed.
int songSeed(Analysis a) =>
    a.seed ??
    (a.key.root * 7919 + a.bars * 104729 + a.beats.length) & 0x7fffffff;

/// Whose turn each of the kick parts from the blocks [firsts] is (0, 1, ...):
/// in the order they had before the user moved any (see [Analysis.home]), a
/// doubled one the same turn twice.
List<int> turnsOf(Analysis a, List<int> firsts) {
  final was = [for (final b in firsts) a.diceOf(b)];
  final order = {...was}.toList()..sort();
  return [for (final b in was) order.indexOf(b)];
}

/// planKicks' base seed for [take] (its dice before the first draw).
int takeSeed(Analysis a, int take) =>
    take == 0 ? songSeed(a) : (songSeed(a) ^ (take * 40503 + 7)) & 0x7fffffff;

/// The 90th percentile of block scores (arrangeBlocks' `hi`);
/// -infinity for no blocks.
double hiScore(List<double> score) {
  final n = score.length;
  if (n == 0) return double.negativeInfinity;
  return ([...score]..sort())[((n - 1) * 0.9).round()];
}

/// Fill phrase length of a part's style: 4 with Fills.lots, the Latin
/// chops program or Variation.wild, else 8.
int phraseLenOf(ZaagOptions o) =>
    o.fills == Fills.lots ||
        o.fills == Fills.phrase ||
        o.variation == Variation.wild
    ? 4
    : 8;

/// Whether the phrase-stop grid stops the kicks at the end of [bar]
/// (0-based in the part): every [stopEvery] bars, never with [chops]
/// (holes have their own grid). Where every phrase end ([phraseLen]
/// bars) would be a stop, only the ends of even phrases stop and the odd
/// ones keep their fill (8/8: bar 7 a fill, 15 a stop, 23 a fill, 31 a
/// stop), so slow songs don't lose every fill to the stops.
bool gridStop(
  int bar, {
  required int stopEvery,
  required int phraseLen,
  required bool chops,
}) {
  if (chops || (bar + 1) % stopEvery != 0) return false;
  if (phraseLen % stopEvery == 0 && (bar + 1) % phraseLen == 0) {
    return ((bar + 1) ~/ phraseLen).isEven;
  }
  return true;
}

/// The planner's fake-drop (muted-bass start) condition for a part: zaag
/// or tekk kicks, not subtle, not rolling, at least 16 bars. (Not on a
/// groove over four bars: its bass is half of it, from the first bar on.)
bool fakeDropRule(
  KickKind mainKind,
  ZaagOptions part,
  double partSec,
  double beatSec,
) =>
    (mainKind == KickKind.zaag || mainKind == KickKind.tekk) &&
    part.variation != Variation.subtle &&
    part.pattern != KickPattern.roll &&
    !part.pattern.fourBars &&
    partSec >= 64 * beatSec - 0.01;

/// The planner's own build for a drop (the editor's pick aside): none
/// without builds; with [chops], a dive when the part's first draw says so
/// (replaying its seed's first roll(2), exactly as planKicks draws it;
/// never out of the first part); climbing notes or a half-time build by
/// (dropIdx + baseSeed) % 2 on middle drops (not rolling, not subtle);
/// else a roll. A part on the Latin chops program ([Fills.phrase]) has
/// short builds instead: a 1-beat roll into the first drop, then a
/// bass-cut bar and a roll with a bass-cut bar taking turns by the same
/// (dropIdx + baseSeed) % 2. [first]: the part is the song's first kick
/// part (si 0); [isLast]: the last of two or more drops.
BuildStyle autoBuildKind({
  required int baseSeed,
  required int firstBlock,
  required int reroll,
  required int dropIdx,
  required bool first,
  required bool isLast,
  required ZaagOptions part,
  required bool chops,
}) {
  if (!part.builds) return BuildStyle.none;
  if (part.fills == Fills.phrase) {
    if (dropIdx <= 0) return BuildStyle.beatRoll;
    return const [BuildStyle.bassCut, BuildStyle.rollCut][(dropIdx + baseSeed) %
        2];
  }
  if (chops && !first) {
    final s = runSeed(baseSeed, firstBlock, reroll);
    final next = (s * 1103515245 + 12345) & 0x7fffffff;
    if ((next >> 8) % 2 == 0) return BuildStyle.dive;
  }
  final middle = dropIdx > 0 && !isLast;
  if (middle &&
      part.pattern != KickPattern.roll &&
      part.variation != Variation.subtle) {
    return const [BuildStyle.climb, BuildStyle.halfTime][(dropIdx + baseSeed) %
        2];
  }
  return BuildStyle.roll;
}

/// Kickless block spans `[g0, g1)` between two kick runs that stay about
/// as loud as the drops around them: within 3 score units of the mean of
/// both runs' blocks, within 3 of `hi` ([hiScore]), or (with [lowDb], one
/// dB value per block for the low band) carried by the song's drums and
/// bass: a low band within 1.5 dB of the drops' and a score within 6 of
/// `hi`.
List<({int g0, int g1})> loudBreakBlocks(
  List<bool> on,
  List<double> score, {
  List<double> lowDb = const [],
}) {
  final n = math.min(on.length, score.length);
  final hi = hiScore(score);
  final useLow = lowDb.length >= n;
  double mean(List<double> v, Iterable<int> ks) {
    var s = 0.0, c = 0;
    for (final k in ks) {
      s += v[k];
      c++;
    }
    return c == 0 ? double.negativeInfinity : s / c;
  }

  final out = <({int g0, int g1})>[];
  for (var g = 1; g < n; g++) {
    if (on[g] || !on[g - 1]) continue;
    var e = g;
    while (e < n && !on[e]) {
      e++;
    }
    if (e >= n) break;
    var r0 = g - 1;
    while (r0 > 0 && on[r0 - 1]) {
      r0--;
    }
    var r1 = e;
    while (r1 < n && on[r1]) {
      r1++;
    }
    final span = [for (var k = g; k < e; k++) k];
    final drops = [
      for (var k = r0; k < g; k++) k,
      for (var k = e; k < r1; k++) k,
    ];
    final meanS = mean(score, span);
    final loud =
        meanS >= mean(score, drops) - 3 ||
        meanS >= hi - 3 ||
        (useLow &&
            lowDb.isNotEmpty &&
            mean(lowDb, span) >= mean(lowDb, drops) - 1.5 &&
            meanS >= hi - 6);
    if (loud) out.add((g0: g, g1: e));
    g = e;
  }
  return out;
}

/// The most a thin kick bank's sub is raised, dB (see [subShelf]).
const kBankSubMaxDb = 5.0;

/// [stereo] (interleaved) with its sub raised by about [db] over
/// 40-120 Hz: a low shelf at 180 Hz, its gain set so the band (measured on
/// the first [window] seconds, as long as the kick plays) comes out [db]
/// higher.
Float32List subShelf(
  Float32List stereo,
  int sr,
  double db, {
  double window = 0.15,
}) {
  final frames = stereo.length ~/ 2;
  final span = [(0, math.min(frames, (window * sr).round()))];
  double band(Float32List x) =>
      _spansDb(x, span, () => _band(40, 120, sr), mid: true);
  Float32List shelf(double g) {
    final f = _Biquad.lowShelf(180, 0.707, g, sr);
    final out = Float32List(stereo.length);
    for (var i = 0; i < frames; i++) {
      for (var c = 0; c < 2; c++) {
        out[2 * i + c] = f.run(c, stereo[2 * i + c]);
      }
    }
    return out;
  }

  final before = band(stereo);
  var g = db;
  var out = shelf(g);
  // One correction step: the shelf's slope leaves the band a bit short.
  final got = band(out) - before;
  if (got > 0.1 && (got - db).abs() > 0.3) {
    g = (g * db / got).clamp(0.0, db * 2);
    out = shelf(g);
  }
  return out;
}

/// High-pass corner on the music over a loud break just before its build
/// (it rises there from [kLoudBreakKeepHz]), Hz.
const kLoudBreakHz = 200.0;

/// High-pass corner on the music over a loud break before that rise: the
/// sub goes, the song's bass stays, Hz.
const kLoudBreakKeepHz = 70.0;

/// The music's level over a loud break up to that rise, dB.
const kLoudBreakDipDb = -2.0;

/// The most of the edit (from its first kick part to its last) the loud
/// breaks' high-pass rises may take together: music without its bass and
/// without kicks.
const kBasslessShare = 0.25;

/// How much of the song's bass comes back in the Latin chops' holes
/// longer than a beat (0.5 would make the high-pass under the kicks a
/// -6 dB low shelf there). All of it: at half, a hole still sat 12-15 dB
/// under the bars around it at 60-100 Hz, a hole in the low end; with all
/// of it 6-8 dB (the kicks' own sub is gone there).
const kKickFreeBass = 1.0;

/// The least the kicks' 60-150 Hz should sit over the music's on the hits
/// (dB, [RenderStats.onHitBassDb]): the adaptive mix takes the music's low
/// end under the kicks down until they do (see [renderZaag]).
const kOnHitBassMin = 6.0;

/// The most steps the adaptive mix takes the music's low end under the
/// kicks down for [kOnHitBassMin]: 0.5 dB of low shelf each (8 dB at
/// most), the first 6 also a 0.025 deeper duck (+0.15 at most). Six
/// left Zaag bounce and Drops only on Claim it 4.7-5.6 dB; the shelf
/// alone takes them over in 8-10. Ten left a bass-heavy song's Drops
/// only (and Downtempo) at 3.2-5.5 dB, kick and bass one blur; 12-14
/// take them over, and the dubstep bass of "Morning" to 5.0 in 16.
const kOnHitBassMaxSteps = 16;

/// The last-kick ending's music fade under the final kick's ring, bars.
const kLastKickFadeBars = 1.0;

/// High-pass corner a build over loud music starts from, Hz.
const kLoudBuildHz = 150.0;

/// A high-pass on the music from this corner on takes the song's bass out
/// (a build kick may then play a whole step from it, see buildStep), Hz.
const kBassAudibleHz = 100.0;

/// The longest a kick rings before the next hit chokes it, seconds (the
/// song's last kick excepted).
const kMaxRing = 2.0;

/// The shortest a phrase's own kicks (its doubles and chops aside) are cut
/// to, seconds. A kick falls onto its note: stopped before it gets there,
/// it sounds sharp.
const kNoteRing = 0.30;

// A pickup anticipates a kick. Doubles and chops add quieter, short hits
// instead. Work in kick beats so a tempo or ratio change keeps the feel.
enum _Touch { pickup, doubleKick, chop }

Map<double, _Touch> _phraseTouches(
  List<double> base,
  int perBar,
  int bar,
  int seed,
  ZaagOptions style,
) {
  final touches = <double, _Touch>{};
  if (style.fills == Fills.off ||
      style.fills == Fills.phrase ||
      style.pattern == KickPattern.roll ||
      style.variation == Variation.subtle ||
      perBar < 4 ||
      bar == 0) {
    return touches;
  }
  final phase = bar % 8;
  final busy = style.fills == Fills.lots || style.variation == Variation.wild;
  // Repeat the call, then change the answer on the next eight bars.
  final flip = ((seed >> 10) + bar ~/ 8).isOdd;
  final plain =
      style.pattern == KickPattern.straight &&
      style.groove == Groove.onBeat &&
      base.length == perBar &&
      base.every((p) => (p * perBar - (p * perBar).round()).abs() < 1e-6);
  if (plain && phase.isOdd) {
    final beat = flip && perBar >= 8 && phase == 5 ? 6 : 2;
    final old = base.firstWhere((p) => (p * perBar - beat).abs() < 1e-6);
    final early = (beat - .5) / perBar;
    base[base.indexOf(old)] = early;
    touches[early] = _Touch.pickup;
  }
  if (phase != 1 && phase != 3 && phase != 5 && !(busy && phase == 6)) {
    return touches;
  }
  // Keep existing syncopation and downbeats. Never squeeze another hit
  // into a gallop, next to a pickup, or across the bar line.
  final chop = phase == 3 && perBar >= 6 && plain;
  final target = chop
      ? perBar - 2
      : (phase == 1) != flip
      ? perBar ~/ 2
      : perBar - 1;
  final eligible =
      base.where((p) {
        final beat = p * perBar;
        if (beat < 1 ||
            beat > perBar - 1 + 1e-6 ||
            (beat - beat.round()).abs() > 1e-6) {
          return false;
        }
        return !base.any((q) => q != p && (q - p).abs() * perBar < 1 - 1e-6);
      }).toList()..sort(
        (a, b) => ((a * perBar - target).abs()).compareTo(
          (b * perBar - target).abs(),
        ),
      );
  if (eligible.isEmpty) return touches;
  final start = eligible.first;
  final middle = start + .5 / perBar;
  base.add(middle);
  touches[middle] = chop ? _Touch.chop : _Touch.doubleKick;
  base.sort();
  return touches;
}

/// The pattern a style with kicks of its own comes with: only over this one
/// its flavors play their own rhythms (any other is the user's).
KickPattern ownPattern(String voice) =>
    mixRefs[DesignRegistry.soundsLike(voice)]?.pattern ?? KickPattern.straight;

/// What the analysis says about a song for [pickFlavor], with [kicksPerBeat]
/// (see [planKicks]); the rest (0 to 1, half where nobody knows) is measured
/// on the song itself (see songFactsOf).
SongFacts songFacts(
  Analysis a,
  num kicksPerBeat, {
  double energy = 0.5,
  double vocals = 0.5,
  double brightness = 0.5,
}) {
  final bars = math.max(1, a.bars);
  var clear = 0;
  for (var b = 0; b < a.bars; b++) {
    if (a.stableBassPc(b, stable: 0.4) != null) clear++;
  }
  return SongFacts(
    kickBpm: 60 / a.beatSec * kicksPerBeat,
    homeHz: 32.7032 * math.pow(2, a.key.root / 12).toDouble(),
    energy: energy,
    vocals: vocals,
    bassClarity: a.barRootConf.isEmpty ? 0.5 : clear / bars,
    brightness: brightness,
    minor: a.key.minor,
  );
}

/// [kicksPerBeat]: kick beats per song beat ([TempoPlan.kickRatio]: 1, 2
/// or 1.5; kept to whole kick beats per song bar). [styleLib]: the styles
/// a part may be switched to in the editor, by name (see [presetLibrary]).
/// [edits]: the editor's changes, including each kick part's own style,
/// pattern, fills, groove, kick level, build and new dice (see [runEdit]).
/// [picks]: the flavors the edit was made with (see [pickFlavor]); null: the
/// ones that suit the song best, by what the analysis alone says about it.
/// (The pools of the styles that have flavors are always all of them, so
/// [banks] counts for nothing where the main style is one.) [bankNames]: the
/// banks a render made for the editor has ([ZaagResult.bankNames]), which
/// may be of another style than the settings are now: a flavor plays from
/// where it is in them.
ZaagPlan planKicks(
  Analysis a,
  num kicksPerBeat,
  ZaagOptions o, {
  int banks = 1,
  List<ZaagOptions> mix = const [],
  Map<KickKind, int> otherBanks = const {},
  ZaagEdits? edits,
  int take = 0,
  Map<String, ZaagOptions> styleLib = const {},
  TakeScript? script,
  DjEdges? dj,
  FlavorPicks? picks,
  List<String> bankNames = const [],
}) {
  DesignRegistry.use(o.designs);
  DesignRegistry.use(edits?.designs);
  for (final m in mix) {
    DesignRegistry.use(m.designs);
  }
  final designs = designsOf(o, mix: mix, edits: edits);
  final mainOwn = o.ownKickOf(o);
  if (mainOwn != null && bankNames.isEmpty) banks = mainOwn.banks.length;
  final kpb = math.max(1, (4 * kicksPerBeat).round()) / 4;
  final kb = a.beatSec / kpb;
  // Blocks of 4 bars from the first downbeat (see [blockScores]).
  final blockDb = blockScores(a);
  final n = blockDb.length;
  // The editor's changes (ignored if made for another version of the
  // song): a frozen arrangement if it was made for this style, else the
  // automatic one around the pinned blocks.
  final e = edits != null && edits.blocks == n ? edits : null;
  final ar = e?.arrangement;
  // The take's structure dice (off at take 0 and with Randomize off).
  final dice = StructureDice.forTake(a, o, take);
  final ({List<bool> on, bool introForced}) arr;
  if (e != null &&
      ar != null &&
      ar.on.length == n &&
      ar.basis == arrangementBasis(o, a)) {
    final locks = e.locks;
    final frozen = [for (var i = 0; i < n; i++) locks[i] ?? ar.on[i]];
    arr = (on: frozen, introForced: introForcedFor(frozen, blockDb));
  } else {
    final auto = autoArrange(
      blockDb,
      o,
      a.beatSec,
      shape: plannedBlocks(a, o),
      locks: e?.locks ?? const [],
      dice: dice,
      novelty: blockNovelty(a),
    );
    // DJ mode: the parts on the song's phrases.
    if (o.djMode && o.structure != Structure.off) {
      final dj = djArrange(auto.on, a, o.dropLen, locks: e?.locks ?? const []);
      arr = (on: dj, introForced: introForcedFor(dj, blockDb));
    } else {
      arr = auto;
    }
  }
  // DJ mode's mixable intro and outro: kicks all through them.
  // (A two-song remix: the kick parts as each song planned them alone.)
  final fixed = dj?.blocks;
  final edgeOn = dj == null
      ? arr.on
      : [
          for (var b = 0; b < n; b++)
            dj.edge(4 * b) || dj.edge(4 * b + 3)
                ? true
                : fixed != null
                ? b < fixed.length && fixed[b]
                : arr.on[b],
        ];
  final on = edgeOn;
  final starts = blockStarts(a);
  final gapBlocks = <int>{}; // blocks ending in a drop's gap
  final builds = <Section>[];
  final pickupSpans = <Section>[]; // chops: pickup kicks into a drop
  // When the kicks start that ring through the gap before a drop ([WayIn]).
  final ringIn = <double>{};
  double blockStart(int i) => a.barStart(i * 4);
  // End of block i: the next block's first beat, or the song's end.
  double blockEnd(int i) {
    final b = a.downbeat + (i + 1) * 16;
    return b < a.beats.length ? a.beats[b] : a.duration;
  }

  final sections = <Section>[];
  final drops = <double>[];
  // (DJ mode's mixable outro is a kick part of its own; the intro runs on
  // into a drop that starts the song.)
  bool edgeLine(int k) => dj != null && 4 * k == dj.outroFrom;
  // (And where the user put two of them side by side: the second starts there,
  // but nothing builds into it.)
  bool seam(int k) => e != null && e.seams.contains(k);
  double? outroDrop;
  var i = 0;
  while (i < on.length) {
    if (!on[i]) {
      i++;
      continue;
    }
    var j = i;
    while (j < on.length && on[j] && (j == i || !edgeLine(j) && !seam(j))) {
      j++;
    }
    final s = blockStart(i);
    // The last kick run carries on to the end of the music (bars that don't
    // fill a whole 4-bar block are included).
    final e = j >= on.length ? a.duration : blockEnd(j - 1);
    sections.add(Section(s, math.min(e, a.duration)));
    // (An outro the song's last drop runs on into is no drop: nothing builds
    // into it. After a break it is one, but never the song's last.)
    if (i > 0 && !((edgeLine(i) || seam(i)) && on[i - 1])) {
      drops.add(s);
      if (edgeLine(i)) outroDrop = s;
    }
    i = j;
  }

  // Last-kick and tape-stop endings stop the edit on a downbeat: where the
  // last kick part ends (or the last bar of the song), with nothing after.
  final barSec = a.beatSec * 4;
  // What each bar is, where the thinker put the song together (see [SongCut]).
  final roles = plannedBlocks(a, o) == null ? null : SongCut.of(a.cut)!.roles;
  // Where the build into the kick part at beat [b0] starts, as the thinker has
  // it: before it the break is the song's own. Without one its last 4 bars.
  int buildFrom(int b0) {
    final d = (b0 - a.downbeat) ~/ 4;
    var b = d;
    while (b > 0 && b <= roles!.length && roles[b - 1] == PieceRole.build) {
      b--;
    }
    return a.downbeatIndex(b == d ? math.max(0, d - 4) : b);
  }

  // Seconds there are for a build and the song before it.
  double beforeDrop(int b0, double sec, double prevEnd) => roles == null
      ? sec - prevEnd
      : math.min(
          sec - prevEnd,
          2 * (sec - a.beats[buildFrom(b0).clamp(0, a.beats.length - 1)]),
        );
  double? endTime;
  final lands =
      o.landing == Landing.home &&
      o.structure != Structure.off &&
      dj == null &&
      sections.isNotEmpty;
  // A song that runs out under the kicks ends on one last kick too, on the
  // downbeat after its last full bar.
  final withSong = mainOwn?.endsWithSong ?? false;
  final runOut =
      lands &&
          (o.ending == Ending.natural ||
              (withSong && o.ending == Ending.lastKick))
      ? runOutAt(a, sections.last, thin: withSong)
      : null;
  final lastKick = o.ending == Ending.lastKick || runOut != null;
  if (lastKick || o.ending == Ending.tapeStop) {
    final e = runOut ?? (sections.isEmpty ? a.duration : sections.last.end);
    for (var b = 0; b < a.bars && a.downbeatIndex(b) < a.beats.length; b++) {
      final t = a.barStart(b);
      if (t <= math.min(e, a.duration - 0.5) + 0.05 && t > 1) endTime = t;
    }
    if (endTime != null) {
      final cut = endTime;
      for (var s = sections.length - 1; s >= 0; s--) {
        if (sections[s].start >= cut - 0.05) {
          sections.removeAt(s);
        } else if (sections[s].end > cut) {
          sections[s] = Section(sections[s].start, cut);
        }
      }
      drops.removeWhere((d) => d >= cut - 0.05);
    }
  }

  // Time of a (fractional) beat index, following the song's own beats.
  double beatTime(double pos) {
    final b = a.beats;
    if (b.length < 2) return pos * a.beatSec;
    final i = pos.floor().clamp(0, b.length - 2);
    return b[i] + (pos - i) * (b[i + 1] - b[i]);
  }

  // Beat index of a time on the beat list (sections start on beats).
  int beatIndex(double t) {
    var best = 0;
    for (var k = 1; k < a.beats.length; k++) {
      if ((a.beats[k] - t).abs() < (a.beats[best] - t).abs()) best = k;
    }
    return best;
  }

  // Whether a section of the plan starts or ends between bars [from] and
  // [to] (the safe-note ladder holds a root only inside a section).
  bool splitBetween(int from, int to) {
    if (a.beats.isEmpty) return false;
    double at(int bar) =>
        a.beats[a.downbeatIndex(bar).clamp(0, a.beats.length - 1)];
    final t0 = at(from), t1 = at(to);
    return sections.any(
      (s) =>
          (s.start > t0 + 1e-3 && s.start <= t1 + 1e-3) ||
          (s.end > t0 + 1e-3 && s.end <= t1 + 1e-3),
    );
  }

  // Semitones from the song root to bar [bar]'s note, in -6..+5: the chord
  // root, or where the analysis is unsure of it, the safe note (see
  // [safeRoot]).
  final safeNotes = <int, ({int pc, bool backed})>{};
  ({int pc, bool backed}) noteOf(int bar) {
    final b = a.barRoots.isEmpty ? 0 : bar.clamp(0, a.barRoots.length - 1);
    return safeNotes[b] ??= safeNote(a, b, split: splitBetween);
  }

  // The kicks' own tune (see [kickMelodyNotes]): each bar's note, null
  // while they follow the song.
  final melody = o.melody;
  List<(int, int)> partBars() => [
    for (final s in sections)
      (
        ((beatIndex(s.start) - a.downbeat) / 4).round(),
        ((beatIndex(s.end) - a.downbeat) / 4).ceil(),
      ),
  ];
  // The remix line (see [remixLine]): two notes per bar, null in every
  // other tune.
  late final List<int>? remix = melody != KickMelody.remix || a.bars == 0
      ? null
      : remixLine(
          a,
          parts: partBars(),
          style: arrangeStyle(o.style),
          barNote: (b) => noteOf(b).pc,
        );
  late final List<int>? tune = melody == KickMelody.song || a.bars == 0
      ? null
      : remix != null
      ? [for (var b = 0; b < a.bars; b++) remix[2 * b]]
      : kickMelodyNotes(
          a,
          melody,
          parts: partBars(),
          seed: takeSeed(a, take),
          dj: o.djMode,
          landHome: o.melodyWriting == MelodyWriting.written,
        );

  // The bars of parts whose kicks stay on one note (see [pedalSteps]): what
  // they play in place of the chord's.
  final pedal = <int, int>{};
  int chordStep(int bar) {
    if (pedal[bar] case final step?) return step;
    if (tune case final t?) {
      final pc = t[bar.clamp(0, t.length - 1)];
      return ((pc - a.key.root + 6) % 12 + 12) % 12 - 6;
    }
    if (!o.followChords || a.barRoots.isEmpty) return 0;
    final b = bar.clamp(0, a.barRoots.length - 1);
    final r = a.barRootConf.isEmpty ? a.barRoots[b] : noteOf(b).pc;
    return ((r - a.key.root + 6) % 12 + 12) % 12 - 6;
  }

  int barOfBeat(double pos) => ((pos - a.downbeat) / 4).floor();

  // The song's scale from its root (major, or natural minor). The rolling
  // notes, pitched fills and dives keep to it so they never clash. Where
  // the song changes key (see [Analysis.barKey]) a fill that knows its bar
  // keeps to that bar's key; everywhere else (and for analyses without bar
  // keys) the song's.
  final scale = a.key.minor
      ? const [0, 2, 3, 5, 7, 8, 10]
      : const [0, 2, 4, 5, 7, 9, 11];
  List<int> scaleAt(int? bar) {
    if (bar == null || a.barKey.isEmpty) return scale;
    final k = a.keyAt(bar);
    if (k.root == a.key.root && k.minor == a.key.minor) return scale;
    return [
      for (final s in k.minor ? minorSteps : majorSteps)
        ((k.root + s - a.key.root) % 12 + 12) % 12,
    ];
  }

  bool inKey(int fromRoot, [int? bar]) =>
      scaleAt(bar).contains((fromRoot % 12 + 12) % 12);
  // The kick tail's note over [chord] in semitones above C1 (D1..C#2, see
  // [kickTuning]); nothing goes under D1 (it would be clamped onto D).
  int tailOf(int chord) {
    final pc = ((a.key.root + chord) % 12 + 12) % 12;
    return pc < 2 ? pc + 12 : pc;
  }

  // Under D1 the note goes an octave up instead (same note).
  int aboveD1(int chord, int rise) =>
      tailOf(chord) + rise < 2 ? rise + 12 : rise;

  // [rise] over a chord [chord] semitones from the root, kept in the key.
  // The chord's own root, octave, fourth and fifth fit any chord (also one
  // borrowed from outside the key), so only the other notes move to the
  // nearest note of the key (down first); a fifth that isn't in the key
  // (over the diminished chord) becomes the root.
  int keyRise(int chord, int rise, {int? bar}) {
    final r = (rise % 12 + 12) % 12;
    if (r == 0 ||
        inKey(chord + rise, bar) ||
        (!inKey(chord, bar) && (r == 5 || r == 7))) {
      return aboveD1(chord, rise);
    }
    if (r == 7) return aboveD1(chord, rise - 7);
    for (final d in const [-1, 1, -2, 2]) {
      if (inKey(chord + rise + d, bar)) return aboveD1(chord, rise + d);
    }
    return aboveD1(chord, rise);
  }

  // A build, dive or roll kick at song beat [pos] before a drop at beat
  // [drop] plays the drop's chord [target], unless that would rub against
  // the bar it sounds in (a semitone, tritone or major 7th from the bar's
  // own chord): then it plays the bar's chord. The last kick beat before
  // the drop ([lastKick] song beats) leads into the drop's note; with a
  // measured root sureness (see [Analysis.barRootConf]) a rub is checked
  // there too: over a bar whose note was measured there (a sure chord
  // root or the bar's bass, see [safeNote]) only the final 8th leads in
  // (16ths on the drop's G# over a sure G bar, or over a steady G bass,
  // rub); over a guessed one (a held root, the tonic) the whole beat does.
  // Where the song's bass still sounds ([bassCut] false: no bass-cut
  // build, loud-break hold or high-pass from [kBassAudibleHz] there), a
  // whole step against the bar's stable bass rubs too (two low notes a
  // whole step apart beat).
  int buildStep(
    int target,
    double pos,
    double drop,
    double lastKick, {
    bool bassCut = false,
  }) {
    final last = pos >= drop - lastKick - 1e-9;
    if (last && a.barRootConf.isEmpty) return target;
    final bar = barOfBeat(pos);
    final c = chordStep(bar);
    final d = ((target - c) % 12 + 12) % 12;
    final bass = bassCut ? null : a.stableBassPc(bar);
    final db = bass == null ? 0 : ((a.key.root + target - bass) % 12 + 12) % 12;
    // (A whole step against the chord is heard without its bass as well.)
    final whole = a.closer && !last && (d == 2 || d == 10);
    if (d != 1 && d != 6 && d != 11 && db != 2 && db != 10 && !whole) {
      return target;
    }
    if (!last) return c;
    if (pos >= drop - 0.5 - 1e-9) return target;
    final backed =
        tune != null ||
        !o.followChords ||
        a.barRoots.isEmpty ||
        noteOf(bar).backed;
    return backed ? c : target;
  }

  // A song whose bass rarely holds one clear note (a wide synth, a rumble,
  // no bassline) gives the chord reading less to stand on. In its bars
  // without a clear bass note, a fill's passing notes (2nds, 6ths, 7ths)
  // could rub against what really plays low, so they move to the nearest
  // safe note: root, fifth or octave. Chord tones (and thirds) stay. A song
  // with a clear bass keeps every note. The same goes for the bars where
  // the analysis is unsure of the chord or the key (see [unsureBar]), and
  // where the kicks play another note than the bar's chord root (the
  // safe-note ladder moved it, see [safeNote]: a 6th over that note may
  // rub against the chord that really plays).
  bool unsure(int bar) {
    if (unsureBar(a, bar) || melody == KickMelody.low) return true;
    if (tune case final t?) {
      return a.barRoots.isNotEmpty &&
          t[bar.clamp(0, t.length - 1)] !=
              a.barRoots[bar.clamp(0, a.barRoots.length - 1)];
    }
    if (!o.followChords || a.barRoots.isEmpty || a.barRootConf.isEmpty) {
      return false;
    }
    final b = bar.clamp(0, a.barRoots.length - 1);
    return noteOf(b).pc != a.barRoots[b];
  }

  int plainRise(int chord, int rise) {
    final r = (rise % 12 + 12) % 12;
    final to = switch (r) {
      1 || 2 => 0,
      6 || 8 || 9 => 7,
      10 || 11 => 12,
      _ => r,
    };
    return aboveD1(chord, rise - r + to);
  }

  // A roll's climb to [chord] at progress [u] (0..1): the notes of the key
  // from [depth] semitones under it up to its own note (always), the kick
  // [u] of the way up that ladder (not chromatic: a minor key's tonic
  // drop climbs D E F G A, never through F# or G#). Only the notes on or
  // above D1 (as [keyFall]): under it [kickTuningWithRise] would clamp
  // them onto D (an E major drop's roll played D D D E, a G# one started
  // a tritone off); a drop on D gets no climb.
  int rollRise(int chord, int depth, double u, {int? bar}) {
    final notes = [
      for (var t = -depth; t <= 0; t++)
        if (t == 0 || (inKey(chord + t, bar) && tailOf(chord) + t >= 2)) t,
    ];
    return notes[(u.clamp(0.0, 1.0) * (notes.length - 1)).round()];
  }

  // A build, dive or roll note [rise] over [chord] in [bar], made to fit
  // the bar: in its key and not rubbing against the bar's own note (a
  // semitone or tritone) or its half-steady bass ([_bassRubs]); in an
  // unsure bar (see [unsure]) only root, fourth, fifth or octave
  // ([plainRise]). Else the plain note, else the chord's own note. Never
  // under D1 (see [aboveD1]), where the note would be clamped onto D.
  int fitRise(int chord, int rise, int bar) {
    if (rise == 0) return 0;
    final c = chordStep(bar);
    // (With the landing: only the root and the fifth of the bar's note.)
    if (o.landing == Landing.home &&
        !const {0, 7}.contains(((chord + rise - c) % 12 + 12) % 12)) {
      return 0;
    }
    final low = a.stableBassPc(bar, stable: 0.4);
    bool fits(int r) {
      final n = chord + r;
      if (!inKey(n, bar)) return false;
      if (const {1, 6, 11}.contains(((n - c) % 12 + 12) % 12)) return false;
      return low == null || !_bassRubs(a.key.root + n, low);
    }

    if (!unsure(bar) && fits(rise)) return aboveD1(chord, rise);
    final plain = plainRise(chord, rise);
    if (plain % 12 == 0 || fits(plain)) return plain;
    return 0;
  }

  // The chord's third in the key: major if the key has it, else minor.
  int thirdOver(int chord, {int? bar}) => inKey(chord + 4, bar) ? 4 : 3;

  // A step of a flavor's groove [rise] over [chord] in [bar]: an octave as it
  // is, any other note where the key has it, else the one next to it, never a
  // tritone; where the song's harmony is not clear only what fits any chord.
  int flavorRise(int chord, int rise, int bar) {
    if (rise % 12 == 0) return rise;
    // (A third is the key's own: major in a major song.)
    if (rise % 12 == 3 || rise % 12 == 4) {
      final to = rise - rise % 12 + thirdOver(chord, bar: bar);
      return unsure(bar) || inKey(chord + to, bar) ? to : 0;
    }
    if (unsure(bar)) {
      final r = rise % 12;
      return rise -
          r +
          switch (r) {
            1 || 2 => 0,
            6 || 8 || 9 => 7,
            10 || 11 => 12,
            _ => r,
          };
    }
    for (final r in [rise, rise - 1, rise + 1]) {
      if (r % 12 != 6 && inKey(chord + r, bar)) return r;
    }
    return 0;
  }

  // The next note of the key above [rise] over [chord].
  int stepUp(int chord, int rise, {int? bar}) {
    for (var d = 1; d <= 3; d++) {
      if (inKey(chord + rise + d, bar)) return rise + d;
    }
    return rise + 2;
  }

  // [count] notes walking down the key from [top] over [chord] to the
  // chord's root (always, in the key or not), or one step under it with
  // [under] when that stays above D1.
  List<int> keyFall(
    int chord,
    int top,
    int count, {
    bool under = false,
    int? bar,
  }) {
    final tones = <int>[];
    for (var t = top; t >= -4; t--) {
      if (t == 0) {
        tones.add(0);
        if (!under) break;
        continue;
      }
      if (!inKey(chord + t, bar)) continue;
      if (t < 0) {
        if (tailOf(chord) + t >= 2) tones.add(t);
        break;
      }
      tones.add(t);
    }
    return [
      for (var i = 0; i < count; i++)
        tones[count < 2 ? 0 : (i * (tones.length - 1) / (count - 1)).round()],
    ];
  }

  // Small deterministic dice, different per song and per [take] (0: the
  // same on every run; each Redo makes a new take).
  var seed = takeSeed(a, take);
  int roll(int n) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return (seed >> 8) % n;
  }

  // Style mix: kick part si uses the main style, then each mixed-in style
  // in turn. A mixed-in style keeps the song's speed but sets its own kick
  // tempo (one or two kicks per song beat), pattern, fills, rolls, ducking
  // and level.
  // (A kick of the user's that is to join them takes its share of the drops of
  // the song: bars to mix in or out are none, unless there is nothing else.)
  // (A drop the user moved keeps its turn.)
  final turns = a.home.isEmpty
      ? null
      : turnsOf(a, [for (final s in sections) blockAt(starts, s.start + 1e-3)]);
  final joined = joinedStyle(o, styleLib);
  final joins = joined == null
      ? const <int>{}
      : () {
          bool toMix(Section s) {
            final first = blockAt(starts, s.start + 1e-3);
            final last = math.max(first, blockAt(starts, s.end - 0.05));
            return dj != null &&
                [
                  for (var bar = 4 * first; bar < 4 * last + 4; bar++) bar,
                ].every(dj.edge);
          }

          var own = [
            for (final (si, s) in sections.indexed)
              if (s.start != outroDrop &&
                  (si == 0 || drops.contains(s.start)) &&
                  !toMix(s))
                si,
          ];
          if (own.isEmpty) own = [for (var i = 0; i < sections.length; i++) i];
          if (turns != null) own.sort((x, y) => turns[x].compareTo(turns[y]));
          return {
            for (final i in joinedDrops(own.length, designs!.share, take))
              own[i],
          };
        }();
  ZaagOptions styleOf(int si) {
    if (joins.contains(si)) return joined!;
    final n = (turns?[si] ?? si) % (mix.length + 1);
    return n == 0 ? o : mix[n - 1];
  }

  // A style's plain kicks (DJ mode's mixable bars): straight, no fills (a
  // groove it has stays).
  ZaagOptions plainStyle(ZaagOptions so) => ZaagOptions.fromJson(so.toJson())
    ..pattern = KickPattern.straight
    ..fills = Fills.off
    ..variation = Variation.subtle;

  // Each kick part's sound: its style (the mix's turn, or the one picked
  // for it in the editor, with the editor's pattern, fills and groove on
  // top), its kick ratio and level, and the editor's run-level changes.
  // The arrangement, pauses, ending and fake drop stay the main style's.
  final runs = [
    for (var si = 0; si < sections.length; si++)
      () {
        final sec = sections[si];
        final first = blockAt(starts, sec.start + 1e-3);
        // (Well before its end: a part ends on the start of the next block,
        // and [blockAt] takes a time just short of one for it.)
        final last = math.max(first, blockAt(starts, sec.end - 0.05));
        var r = runEdit(e, first, last + 1);
        // The editor shows an outro the last drop runs on into as one part
        // with it: what the user picks for that drop's kicks stays in the
        // song.
        if (first > 0 && edgeLine(first) && on[first - 1]) {
          r = r.copyWith(
            pattern: null,
            groove: null,
            stopCount: null,
            longKicks: r.longKicks == LongKicks.always ? null : r.longKicks,
          );
        }
        var so = styleOf(si);
        // (The kick it has while nothing is picked for it.)
        final turn = o.ownKickOf(so);
        if (r.style case final name?) {
          if (name == o.style) {
            so = o;
          } else if (styleFrom(styleLib, name, o) case final lib?) {
            so = ZaagOptions.fromJson(lib.toJson());
          }
        }
        // A part on the main's kick tempo (the main style itself, or a copy
        // of it such as a switch-up part) plays the main's ratio, 3:2
        // included; another style one or two kicks per beat by its own
        // kick tempo.
        final sameTempo =
            identical(so, o) ||
            (so.targetBpm == o.targetBpm &&
                so.ratio == o.ratio &&
                so.feel == o.feel);
        if (r.pattern != null ||
            r.fills != null ||
            r.groove != null ||
            r.perc != null) {
          so = ZaagOptions.fromJson(so.toJson())
            ..pattern = r.pattern ?? so.pattern
            ..fills = r.fills ?? so.fills
            ..groove = r.groove ?? so.groove
            ..perc = r.perc ?? so.perc;
        }
        // (DJ mode is the edit's, so every part's.)
        if (o.djMode && !so.djMode) {
          so = ZaagOptions.fromJson(so.toJson())..djMode = true;
        }
        // The mixable intro and outro: the style's plain kicks, no fills,
        // no riffs, no stops. (Not a part that runs on through the song from
        // one into the other: only its own bars there are, see [edgeBar].)
        final edge =
            dj != null &&
            [
              for (var bar = 4 * first; bar < 4 * last + 4; bar++) bar,
            ].every(dj.edge);
        // (A pattern the user picked for it in the editor counts.)
        final own = so;
        // Its own kicks (not where the editor gave it another kind), and
        // whether their rhythms play: only over the pattern its style has.
        final kick = r.sound == null || r.sound == so.kickKind
            ? o.ownKickOf(so)
            : null;
        if (edge) {
          so = plainStyle(so)..pattern = r.pattern ?? KickPattern.straight;
        } else if (kick != null &&
            o.flavorRhythm &&
            r.pattern == null &&
            r.groove == null &&
            so.pattern == ownPattern(kick.voice) &&
            so.groove == Groove.onBeat &&
            so.fills != Fills.phrase) {
          so = ZaagOptions.fromJson(so.toJson())
            ..pattern = KickPattern.tekk
            ..ownGroove = true;
        }
        return (
          o: so,
          own: own,
          kick: kick,
          turn: turn,
          // (A style that speeds the song up: two unless they are further over
          // its range than one is under it. In a song sped up for the main
          // style: whichever lands nearer to the part's own tempo.)
          k: sameTempo
              ? kpb
              : (so.feel == TempoFeel.faster
                    ? 2 * a.bpm * a.bpm <= so.minBpm * so.maxBpm
                    : so.targetBpm / a.bpm >=
                          (o.feel == TempoFeel.faster ? math.sqrt2 : 1.5))
              ? 2.0
              : 1.0,
          // The style's level against the main's. The editor's per-part
          // level is not in the hits: renderZaag puts it on the part's span
          // of the kick track after measuring it (see
          // [ZaagPlan.partKickDb]), so the mix doesn't undo it or spread it
          // over the other parts.
          level: math.pow(10, (so.kickDb - o.kickDb) / 20).toDouble(),
          edit: r,
          first: first,
          edge: edge,
        );
      }(),
  ];
  // (Latin zaag in phrases stands on one note too: its tune is a turn in each
  // of them, see [latinHook].)
  bool phrased(int si) =>
      o.phrasesIn(runs[si].o) && o.melody == KickMelody.song;
  // (Not where that is a half step or a tritone from the bass of the bar.)
  bool rubsBass(int bar, int step) {
    final bass = a.stableBassPc(bar);
    return bass != null &&
        const {1, 6, 11}.contains(((a.key.root + step - bass) % 12 + 12) % 12);
  }

  if (tune == null) {
    final own = <int, int>{};
    for (final (si, (from, to)) in partBars().indexed) {
      if (!(runs[si].kick?.pedal ?? false) && !phrased(si) || to <= from) {
        continue;
      }
      final steps = pedalSteps(a, from, to, chordStep);
      for (final (i, step) in steps.indexed) {
        if (phrased(si) && rubsBass(from + i, step)) continue;
        own[from + i] = step;
      }
    }
    pedal.addAll(own);
  }
  // Stops and holes end on the beat but start on a kick beat: at 3:2 a
  // song beat is a kick beat and a half, so they start a little earlier.
  double kickBeats(double songBeats, double k) => (songBeats * k).ceil() / k;

  // Banks: the main style's kicks first, then one pool per other kick kind
  // the mix uses, in [otherBanks] order.
  final mainKind = o.kickKind;
  // (How many of them are the style's own kick, see [freshPhrase].)
  final plain = mainOwn == null && banks > o.freshBanks
      ? banks - o.freshBanks
      : banks;
  final poolStart = <KickKind, int>{};
  var nextBank = banks;
  for (final e in otherBanks.entries) {
    // (A main style with kicks of its own has none for the others of its
    // kind.)
    if (e.key == mainKind && mainOwn == null || e.value <= 0) continue;
    poolStart[e.key] = nextBank;
    nextBank += e.value;
  }
  // Then the pools of the styles with flavors, all of them.
  int? made(OwnKick own) {
    final i = bankNames.indexOf(SynthBank.of(own).first.name);
    return i < 0 ? null : i;
  }

  final ownStart = <String, int>{
    if (mainOwn != null) mainOwn.voice: 0,
    if (o.ownPools)
      for (final own in o.styleKicks)
        if (own.voice != mainOwn?.voice)
          own.voice: (nextBank += own.banks.length) - own.banks.length,
  };
  // Then the user's own kicks (behind all others, also behind those a render
  // has that does not know them yet).
  final packs = <String, OwnKick>{
    if (mainOwn != null && refOfStyle(mainOwn.voice) != null)
      mainOwn.voice: mainOwn,
    if (o.kickSourceUsed == KickSource.synth)
      for (final own in DesignRegistry.all(designs)) own.voice: own,
  };
  if (packs.isNotEmpty) {
    if (bankNames.isNotEmpty) nextBank = math.max(nextBank, bankNames.length);
    for (final own in packs.values) {
      if (own == mainOwn && (bankNames.isEmpty || made(own) != null)) continue;
      ownStart[own.voice] = (nextBank += own.banks.length) - own.banks.length;
    }
  }
  OwnKick ownOf(String voice) => packs[voice] ?? o._kicksOf(ownKicks[voice]!);
  for (final voice in ownStart.keys.toList()) {
    if (made(ownOf(voice)) case final i?) ownStart[voice] = i;
  }
  final flavors = <int, KickFlavor>{
    for (final MapEntry(key: voice, value: from) in ownStart.entries)
      for (final (i, b) in ownOf(voice).banks.indexed) from + i: b.flavor,
  };
  // The names of the user's banks, and where they are.
  final packNames = <int, String>{
    for (final own in packs.values)
      for (final (i, b) in SynthBank.of(own).indexed)
        ownStart[own.voice]! + i: b.name,
  };
  final packBanks = {for (final e in packNames.entries) e.value: e.key};
  // Which of them each part plays, bar by bar (null: another kind of kick).
  final usedPicks = <String, FlavorPick>{};
  final partFlavors = List<PartFlavors?>.filled(runs.length, null);
  for (final own in [
    ...ownKicks.values,
    hardstyleBefore,
    mixUpBefore,
    uptempoBefore,
    uptempoFew,
    ...packs.values,
  ]) {
    if (!runs.any((r) => r.kick == own)) continue;
    // (With the parts the user switched to another style: see
    // [FlavorPart.guest].)
    final placed = [
      for (final (si, r) in runs.indexed)
        if (r.kick == own || r.turn == own) si,
    ];
    // (Drops the user moved play what they played: they are gone through as
    // they were, a doubled one once.)
    final mine = [...placed];
    int barsIn(int si) =>
        beatIndex(sections[si].end) - beatIndex(sections[si].start);
    if (turns != null) {
      mine.sort((x, y) => (turns[x] - turns[y]) * 4096 + x - y);
      for (var i = mine.length - 1; i > 0; i--) {
        final x = mine[i - 1], y = mine[i];
        if (turns[x] == turns[y] && barsIn(x) == barsIn(y)) mine.removeAt(i);
      }
    }
    final chosen = own == mainOwn && own.has(o.kickFlavor)
        ? o.kickFlavor
        : kAutoFlavor;
    var pick = picks?[own.voice];
    if (pick == null || chosen != kAutoFlavor && pick.id != chosen) {
      pick = pickFlavor(
        own,
        songFacts(a, kpb),
        take: take,
        recent: [?pick],
        chosen: chosen,
      );
    }
    usedPicks[own.voice] = pick;
    final laid = layFlavors(own, pick, [
      for (final si in mine)
        () {
          final r = runs[si], x = r.kick == own ? r.own : styleOf(si);
          final beats =
              beatIndex(sections[si].end) - beatIndex(sections[si].start);
          return FlavorPart(
            math.max(1, (beats * r.k / 4).round()),
            blockBars: r.k == 1.5 ? 6 : kBlockBars,
            chosen: own.has(r.edit.flavor) ? r.edit.flavor : null,
            reroll: r.edit.reroll,
            plain: r.edge,
            guest: r.turn != own,
            rules: FlavorRules(
              one: x.variety == KickVariety.one,
              everyBlock: x.variety == KickVariety.perPhrase,
              fills: switch (x.fills) {
                Fills.off => 0,
                Fills.lots => 2,
                _ => 1,
              },
              // (Neither where the user counts the stops of the part: they
              // get theirs, see [flavorStops], or none.)
              stops: o.pauses != Pauses.off && r.edit.stopCount == null,
              moves: x.variation != Variation.subtle,
            ),
          );
        }(),
    ], take: take);
    for (final (i, si) in mine.indexed) {
      if (runs[si].kick == own) partFlavors[si] = laid[i];
    }
    if (turns != null) {
      for (final si in placed) {
        if (runs[si].kick != own) continue;
        final i = mine.indexWhere(
          (x) => turns[x] == turns[si] && barsIn(x) == barsIn(si),
        );
        partFlavors[si] = laid[i].asLast(si == placed.last);
      }
    }
  }
  final hits = <KickHit>[];
  final mutes = <Section>[]; // breath fills
  // The drops of the song itself (DJ mode's outro is not its last one).
  final songDrops = [
    for (final d in drops)
      if (d != outroDrop) d,
  ];
  final sweeps = <Section>[]; // filter builds into drops (Structure.off)
  final pauses = <Pause>[];
  final filters = <FilterRamp>[];
  final levels = <GainRamp>[];
  final mainO = o;
  final structured = o.structure != Structure.off;
  // Song beats per stop at phrase ends: about 0.6 s.
  final stopBeats = (0.6 / a.beatSec).round().clamp(1, 2);
  // Bars per phrase stop (see the stops after the loop): every 8 or 16
  // bars, 4 or 8 with "Lots" (more bars between stops at fast tempos).
  final chops = o.pauses == Pauses.chops;
  final stopEvery = o.pauses == Pauses.lots
      ? (barSec >= 1.9 ? 4 : 8)
      : chops
      ? 8 // a hole every 8 bars
      : (barSec >= 1.9 ? 8 : 16);
  // End of the first drop's fake drop (its kicks play without low end;
  // see [openerBars] for its length).
  double? fakeEnd;
  final buildKinds = <BuildStyle>[];
  final buildDrops = <double>[]; // the drop each buildKinds entry is for
  final throughDrops = <double>[]; // no short music stop before them
  final ownBass = <Section>[]; // the song keeps its bass under the kicks
  final partHits = <int>[]; // index of each part's first hit in [hits]
  final baseSeed = seed;
  final autoBuildKinds = <BuildStyle>[]; // parallel to buildKinds
  final buildBars = <int>[]; // parallel to buildKinds
  final openers = <({double start, double end, DropOpen kind})>[];
  // The parts with a way of their own into the drop (see [WayIn]).
  final through = List.filled(sections.length, false);
  var introLook = IntroStyle.auto;
  final breakdowns = <Section>[]; // mid-drop half-time breakdowns
  final teases = <Section>[]; // kick-tease spans
  // The Latin chops program's bars and kick-free spans (see [ZaagPlan]).
  final latinBars = <({double start, double end, LatinBar kind})>[];
  final kickFree = <Section>[];
  // The stops in the flavors' own rhythms, by part.
  final flavorStops = <({int part, Pause stop})>[];
  // The parts that end on a fill of their flavor.
  final endFills = <int>{};
  final switchPlans = List.filled(sections.length, SwitchPlan.auto);
  // Per part, the bars the long kicks leave alone (see [LongPart.keep]),
  // and the ends of its phrases (see [LongPart.ends]).
  final keepBars = [for (final _ in sections) <int>{}];
  final endBars = [for (final _ in sections) <int>{}];
  // Per part: the bars whose groove (a cell, a lively part's other groove,
  // a push) moves the kicks off the part's pattern, with the kicks the bar
  // plays before any fill or chop (see [PercPart.grooveBars]).
  final grooveBars = [
    for (var si = 0; si < sections.length; si++) <int, List<double>>{},
  ];

  // What the take's script knows about each kick part: the planner's own
  // choices, worked out with the same expressions as the loop below.
  final hi = hiScore(blockDb);
  final blockLowDb = a.barLowDb.length >= 4 * n
      ? [for (var b = 0; b < n; b++) _meanDb(a.barLowDb, 4 * b, 4)]
      : const <double>[];
  final loud = loudBreakBlocks(on, blockDb, lowDb: blockLowDb);
  final scriptParts = [
    for (var si = 0; si < sections.length; si++)
      () {
        final sec = sections[si];
        final run = runs[si];
        final po = run.o;
        final k = run.k;
        final kbS = a.beatSec / k;
        final b0 = beatIndex(sec.start);
        var bars = 0;
        while (beatTime(b0 + bars * 4.0) < sec.end - kbS * 0.5) {
          bars++;
        }
        final isDrop = drops.contains(sec.start);
        final dropIdx = drops.indexOf(sec.start);
        final isLast = songDrops.length >= 2 && sec.start == songDrops.last;
        final first = si == 0;
        final db = blockAt(starts, sec.start + 1e-3);
        final prevEnd = si > 0 ? sections[si - 1].end : 0.0;
        var autoRoll = 0, longRoll = 0;
        var gapBeats = 0.5;
        var autoBuild = BuildStyle.none;
        final userGap = isDrop && db >= 1
            ? e?.stopAt(db - 1) ?? PartStop.auto
            : PartStop.auto;
        if (isDrop && structured) {
          final fastKick = a.bpm * k >= 140;
          final avail = beforeDrop(b0, sec.start, prevEnd);
          final lMax = mainO.structure == Structure.tight || !fastKick ? 4 : 8;
          autoRoll = 2;
          for (final l in [lMax, 4, 2]) {
            if (l <= lMax && 4 * l * kbS <= 0.5 * avail + 1e-6) {
              autoRoll = l;
              break;
            }
          }
          longRoll = autoRoll;
          for (final l in const [8, 4]) {
            if (4 * l * kbS <= 0.5 * avail + 1e-6) {
              longRoll = l;
              break;
            }
          }
          final gapOn = switch (userGap) {
            PartStop.auto => mainO.pauses != Pauses.off && mainO.dropStops,
            PartStop.none => false,
            _ => true,
          };
          gapBeats = !gapOn
              ? 0.5
              // (A silence of more than a second is longer than any the
              // flavors were made after: their last drop comes like the
              // others.)
              : fastKick
              ? (isLast && run.kick == null ? 4.0 : 2.0)
              : (isLast && run.kick == null ? 2.0 : 1.0);
          autoBuild = autoBuildKind(
            baseSeed: baseSeed,
            firstBlock: a.diceOf(run.first),
            reroll: run.edit.reroll,
            dropIdx: dropIdx,
            first: first,
            isLast: isLast,
            part: po,
            chops: chops,
          );
        } else if (isDrop && po.builds) {
          // Follow the song: an 8-kick roll (two kick bars) into each drop.
          autoBuild = BuildStyle.roll;
          autoRoll = longRoll = 2;
        }
        // (A flavor's low note is half of it, from the first bar on: it opens
        // without only where the user asks for it.)
        final fakeEligible =
            (run.kick == null || mainO.opener == DropOpen.mutedBass) &&
            fakeDropRule(mainKind, po, sec.end - sec.start, a.beatSec);
        return ScriptPart(
          si: si,
          firstBlock: run.first,
          dice: a.diceOf(run.first),
          bars: bars,
          phraseLen: phraseLenOf(po),
          perBar: (4 * k).round(),
          dropIdx: dropIdx,
          startSec: sec.start,
          barSec: barSec,
          isDrop: isDrop,
          isFirstDrop: dropIdx == 0,
          isLastDrop: isLast,
          fakeEligible: fakeEligible,
          autoMuted: first && isDrop && structured && fakeEligible,
          autoBuild: autoBuild,
          autoRollBars: autoRoll,
          longRollBars: longRoll,
          breakBars: ((beatIndex(sec.start) - beatIndex(prevEnd)) / 4).round(),
          gapBeats: gapBeats,
          userGap: userGap,
          loudBreak: isDrop && loud.any((s) => s.g1 == db),
          loudBuild: db >= 1 && blockDb[db - 1] >= hi - 3,
          looseBuild: isDrop && unsure(barOfBeat(b0 - 1.0)),
          o: po,
          edit: run.edit,
        );
      }(),
  ];
  final loudBreaks = [
    for (var si = 1; si < sections.length; si++)
      if (scriptParts[si].loudBreak)
        Section(sections[si - 1].end, sections[si].start),
  ];
  // The take's structure: the given one (tests), else the script's.
  final takeScript =
      script ??
      (o.structure == Structure.off
          ? TakeScript.none
          : scriptTake(
              dice,
              o,
              scriptParts,
              introForced: arr.introForced,
              barSec: barSec,
              beatSec: a.beatSec,
              songSec: a.duration,
            ));
  // Bars the fade-out ending takes.
  final fadeBars = takeScript.fadeBars ?? 8;

  // A kick of part style [po] at song beat [pos] (no kick before [from]):
  // [gate] > 0 cuts it short there (seconds), as staccato and bass-cut
  // kicks are, with the hard gate's fade ([kHardGateFade]: a sub cut in
  // mid-swing clicks with the 4 ms choke); else it rings until the next
  // kick or stop.
  void addKick(
    double pos,
    double gain,
    ZaagOptions po, {
    required int bank,
    required int step,
    double from = double.negativeInfinity,
    double duck = 0,
    double gate = 0,
    double hp = 0,
    double? lp,
    double skip = 0,
  }) {
    final t = beatTime(pos);
    if (t < 0 || t < from + 1e-3 || t >= a.duration) return;
    hits.add(
      KickHit(
        t,
        gain,
        gate,
        duck,
        bank: bank,
        step: step,
        hp: hp,
        lp: lp ?? po.tone.lowPassHz,
        skip: skip,
        gateFade: gate > 0 ? kHardGateFade : kChokeFade,
      ),
    );
  }

  // The music high-passed at [hz] from song beat [from] to [to]: a step,
  // not a ramp (the song's bass out, the rest of it playing on); none
  // before [after] seconds (the part before keeps its own sound).
  void cutBass(double from, double to, double hz, {double after = 0}) {
    final t0 = math.max(after, beatTime(from)), t1 = beatTime(to);
    if (t1 - t0 > 0.05) {
      filters.add(FilterRamp(t0, t1, lowPass: false, fromHz: hz, toHz: hz));
    }
  }

  double fromDb(double db) => math.pow(10, db / 20).toDouble();

  // A short bass-cut build ([BuildStyle.cutsBass]) of [kind] into the drop
  // at song beat [drop], ending at song beat [endPos] (the drop, or a gap
  // the user set there). Its kicks are on the kick grid of [k] kick beats
  // per song beat (one kick 16th = 1 / (4 k) song beats), in the drop's
  // note unless that rubs against their bar ([buildStep]); none before
  // [from] (the end of the part before). [soft]: out of the quiet intro or
  // a very quiet break, so its kicks come in a little quieter.
  //  - beatRoll: five 16ths on the last kick beat and the 16th before it,
  //    -8 dB rising to 0 dB and thinning out like a roll, the song's bass
  //    cut from beat 1.75 of the bar before the drop.
  //  - bassCut: a short kick (200 ms) on the 1 of that bar, the song's
  //    bass cut from beat 1.25, and a low swell over its last beat: the
  //    kick's sub tone (no click, low-passed) rising -28 to -9 dB.
  //  - rollCut: a bar of 16ths at -6 dB rising to -3 dB, then a bar with
  //    a kick on the 1 cut after a 16th and nothing under 300 Hz.
  // [heldOut]: whether a loud break's high-pass has taken the song's bass
  // out at a song beat before the cut (from [kBassAudibleHz]; it rises
  // to [kLoudBreakHz] only over its last bars).
  void cutBuildInto({
    required BuildStyle kind,
    required double endPos,
    required double drop,
    required double from,
    required bool soft,
    required int bank,
    required double level,
    required ZaagOptions o,
    required num k,
    bool Function(double pos)? heldOut,
  }) {
    final target = chordStep(barOfBeat(drop));
    final s16 = 1 / (4 * k);
    // Where the build's own cut takes the song's bass out.
    final cutFrom = kind == BuildStyle.beatRoll
        ? endPos - 3.25
        : endPos - 4 + 0.25;
    int stepAt(double pos) => buildStep(
      target,
      pos,
      drop,
      1 / k,
      bassCut: pos >= cutFrom - 1e-9 || (heldOut?.call(pos) ?? false),
    );
    void kick(
      double pos,
      double db, {
      double duck = 0,
      double gate = 0,
      double hp = 0,
      double? lp,
      double skip = 0,
    }) => addKick(
      pos,
      fromDb(db) * level,
      o,
      bank: bank,
      step: stepAt(pos),
      from: from,
      duck: duck,
      gate: gate,
      hp: hp,
      lp: lp,
      skip: skip,
    );
    // A kick on the 1, cut short: its tone without its tail.
    final barOne = endPos - 4;
    switch (kind) {
      case BuildStyle.beatRoll:
        for (var n = 0; n < 5; n++) {
          kick(
            endPos - (5 - n) * s16,
            (soft ? -11.0 : -8.0) + (soft ? 2.75 : 2.0) * n,
            duck: o.sidechain * 0.5,
            hp: (soft ? 30 : 60) * math.pow(soft ? 10 : 5, n / 4).toDouble(),
          );
        }
        cutBass(endPos - 3.25, endPos, kBassCutHz, after: from);
      case BuildStyle.bassCut:
        kick(
          barOne,
          soft ? -6 : 0,
          duck: o.sidechain,
          gate: math.max(
            0.12,
            math.min(0.2, beatTime(barOne + 1) - beatTime(barOne) - 0.03),
          ),
        );
        cutBass(barOne + 0.25, endPos, kBassCutHz, after: from);
        // The swell: song 16ths over the last beat, each from 60 ms into
        // the kick (its settled tone), dark and not ducking.
        for (var n = 0; n < 4; n++) {
          kick(endPos - 1 + n * 0.25, -28 + 19 * n / 3, lp: 150, skip: 0.06);
        }
      case BuildStyle.rollCut:
        final count = (4 / s16).round();
        for (var n = 0; n < count; n++) {
          kick(
            barOne - 4 + n * s16,
            (soft ? -12.0 : -6.0) + (soft ? 9.0 : 3.0) * n / (count - 1),
            duck: n % 4 == 0 ? o.sidechain * 0.5 : 0,
          );
        }
        kick(
          barOne,
          soft ? -3 : 0,
          duck: o.sidechain,
          gate: math.max(0.08, beatTime(barOne + 0.25) - beatTime(barOne)),
        );
        cutBass(barOne + 0.25, endPos, kCutBarHz, after: from);
      default:
        break;
    }
  }

  // The loud breaks' high-pass rises share at most [kBasslessShare] of
  // the edit (from the first kick part on).
  var basslessLeft = sections.isEmpty
      ? 0.0
      : kBasslessShare * (sections.last.end - sections.first.start);
  for (var si = 0; si < sections.length; si++) {
    partHits.add(hits.length);
    final run = runs[si];
    final level = run.level;
    final k = run.k;
    final kb = a.beatSec / k;
    final o = run.o; // this part's style (shadows the main one)
    final r = run.edit;
    // Each part rolls its own dice, from its first block (an edit to an
    // earlier part never moves this one's riffs) and the editor's "new
    // idea" count.
    seed = runSeed(baseSeed, a.diceOf(run.first), r.reroll);
    final phraseSeed = seed;
    // A part whose style plays another kind of kick plays from that pool.
    // (Or from the pool the editor gave it: its sound profile. Until a
    // render has that pool, the part keeps the main kicks.)
    final poolKind = r.sound ?? o.kickKind;
    final pool = poolStart[poolKind];
    // (Or its own flavors: the banks are theirs then.)
    final sounds = partFlavors[si];
    final ownKick = run.kick;
    final ownFrom = ownKick == null ? 0 : ownStart[ownKick.voice] ?? 0;
    int mapBank(int b) => sounds != null
        ? ownFrom + b
        : pool == null
        ? b % math.max(1, banks)
        : pool + b % otherBanks[poolKind]!;
    final sec = sections[si];
    final b0 = beatIndex(sec.start);
    final dropBank = sounds != null
        ? ownKick!.bankOf(
            sounds.blocks.first.flavor,
            sounds.blocks.first.variation,
          )
        : o.variety == KickVariety.one
        ? 0
        : si % plain;
    // What the kicks into the drop are (see [OwnKick.intoDrop]).
    int intoBank(int tone) =>
        switch (sounds == null ? null : ownKick?.intoDrop) {
          null => mapBank(dropBank),
          final f => mapBank(ownKick!.bankOf(f, tone)),
        };
    // The take's script for this part (the editor's values still win).
    final ps = takeScript.part(si);
    final partBars = scriptParts[si].bars;
    // How the drop starts, as it plays: its bars, and the end of a
    // muted-bass start (its kicks play without their low end).
    var openK = DropOpen.full;
    var openBars = 0;
    double? mutedEnd;
    // Tease kicks: quiet, muffled kicks on the kick beats of song beats
    // [from, to) (an intro look, or the end of a break).
    void tease(double from, double to, double after) {
      final fast = a.bpm * k >= 180;
      final toneLp = o.tone.lowPassHz;
      final lp = toneLp > 0 ? math.min(400.0, toneLp) : 400.0;
      final qs = [
        for (
          var q = ((b0 - from) * k + 1e-9).floor();
          q > (b0 - to) * k + 1e-9;
          q--
        )
          if (!fast || q.isEven) q,
      ];
      var any = false;
      for (final q in qs) {
        final pos = b0 - q / k;
        final t = beatTime(pos);
        if (t < 0 || t < after + 1e-3) continue;
        any = true;
        hits.add(
          KickHit(
            t,
            0.25 * level,
            0,
            0.15 * o.sidechain,
            bank: intoBank(0),
            step: chordStep(barOfBeat(pos)),
            lp: lp,
          ),
        );
      }
      if (any) {
        teases.add(
          Section(math.max(math.max(0.0, after), beatTime(from)), beatTime(to)),
        );
      }
    }

    if (structured && drops.contains(sec.start)) {
      // Build into the drop: the first half of the gap before it is the
      // song alone, the second half a kick roll speeding up (quarters,
      // 8ths, 16ths, 32nds) under a rising high-pass, then a moment of
      // silence (longer before the last drop) and the drop. The roll
      // starts on a bar line of the song and the silence is cut from its
      // end, so its first kick and its speed steps land with the song.
      final fastKick = a.bpm * k >= 140;
      final prevEnd = si > 0 ? sections[si - 1].end : 0.0;
      final avail = beforeDrop(b0, sec.start, prevEnd);
      final lMax = mainO.structure == Structure.tight || !fastKick ? 4 : 8;
      var rollBars = 2;
      for (final l in [lMax, 4, 2]) {
        if (l <= lMax && 4 * l * kb <= 0.5 * avail + 1e-6) {
          rollBars = l;
          break;
        }
      }
      // The build picked in the editor: none, a short or long roll, or a
      // kind; else the take's script's; auto: the planner's own, below.
      // The style's Builds switch decides everything but the editor's
      // pick: a build picked in the editor plays anyway.
      final want = r.build != BuildStyle.auto ? r.build : ps.build;
      final doBuild =
          want != BuildStyle.none && (r.build != BuildStyle.auto || o.builds);
      if (want == BuildStyle.short) rollBars = 2;
      if (want == BuildStyle.long) {
        for (final l in const [8, 4]) {
          if (4 * l * kb <= 0.5 * avail + 1e-6) {
            rollBars = l;
            break;
          }
        }
      }
      final rollBeats = 4.0 * rollBars;
      final isLast = songDrops.length >= 2 && sec.start == songDrops.last;
      // Drops in the middle of the song take turns between climbing notes
      // and a half-time build, so not every build is the same roll; the
      // first and last drops roll. Rolling kicks keep their rolls (their
      // builds already vary through dives).
      final buildKind = !doBuild
          ? BuildStyle.none
          : switch (want) {
              BuildStyle.auto => autoBuildKind(
                baseSeed: baseSeed,
                firstBlock: a.diceOf(run.first),
                reroll: r.reroll,
                dropIdx: drops.indexOf(sec.start),
                first: si == 0,
                isLast: isLast,
                part: o,
                chops: chops,
              ),
              // Out of the quiet intro there is nothing to dive from.
              BuildStyle.dive => si == 0 ? BuildStyle.roll : BuildStyle.dive,
              _ => want,
            };
      // The short bass-cut builds run straight into the drop: no gap of
      // their own and no slam (only a stop the user set makes a gap).
      final cutBuild = buildKind.cutsBass;
      // The user's stop at the end of the block before the drop decides
      // the gap: none, kicks only, or full silence.
      final db = blockAt(starts, sec.start + 1e-3);
      final us = e?.stopAt(db - 1) ?? PartStop.auto;
      gapBlocks.add(db - 1);
      // The script's gap and pickups count only where the user set no
      // stop there. A slam has no gap: two pickup kicks throw into the
      // drop instead.
      final userGap = us != PartStop.auto;
      final slam = !userGap && ps.gap == GapLen.slam && !cutBuild;
      final gapOn =
          !slam &&
          switch (us) {
            PartStop.auto =>
              !cutBuild && mainO.pauses != Pauses.off && mainO.dropStops,
            PartStop.none => false,
            _ => true,
          };
      // (As planned above: with flavors the last drop has the gap of the
      // others, and none of theirs is longer than a second.)
      final ownGap = runs[si].kick != null;
      var gap = !gapOn
          ? 0.5
          : fastKick
          ? (isLast && !ownGap ? 4.0 : 2.0)
          : (isLast && !ownGap ? 2.0 : 1.0);
      if (gapOn && !userGap && ps.gap == GapLen.long) {
        // Longer, at most 1.6 s (never shorter than planned).
        gap = math.min(
          gap + (fastKick ? 2 : 1),
          math.max(gap, ((ownGap ? 1.0 : 1.6) / kb).floorToDouble()),
        );
      }
      // Kicks with a sound for the way into a drop do not leave that gap
      // empty: how they go through it is another way every time.
      final wayIn =
          gapOn && !userGap && !cutBuild && !run.edge && sounds != null
          ? ownKick?.intoDrop == null
                ? null
                : WayIn.of(baseSeed, drops.indexOf(sec.start) + r.reroll)
          : null;
      if (wayIn == WayIn.short) gap = math.min(gap, 1);
      through[si] = wayIn != null;
      final gapStart = beatTime(b0 - gap / k);
      // The build sits on the song's bar grid: its first kick on a bar
      // line, the gap cut from its tail (its speeds count back from the
      // gap), so the roll enters with the song's bar, not a beat or two
      // ahead of it. It spans whole song bars: the roll's own (rounded to
      // whole bars where a kick bar is not one, at 3 kicks per 2 beats)
      // plus the gap's whole bars, one bar more while the gap would leave
      // less than a quarter of the roll for speeding up. A gap of whole
      // bars leaves the whole roll to play, as before.
      final barK = 4 * k; // kick beats per song bar
      final rollLen = barK * math.max(1, (rollBeats / barK).round());
      var span = rollLen + barK * (gap / barK + 1e-9).floorToDouble();
      while (span - gap - rollLen / 2 < rollLen / 4 - 1e-9) {
        span += barK;
      }
      // (In a song the thinker put together a build starts where its build
      // does, not a bar into the break: that bar less of its slow start.)
      if (roles != null) {
        final most = barK * ((b0 - buildFrom(b0)) / 4).floorToDouble();
        while (span > most + 1e-9 &&
            span - barK - gap - rollLen / 2 >= rollLen / 4 - 1e-9) {
          span -= barK;
        }
      }
      final playBeats = span - gap; // kick beats the build plays
      final seg = rollLen / 8; // 16ths, then 32nds, each this long
      // A short bass-cut build ends at the drop (or at a gap the user
      // set) and takes the song bar before it, two with a roll bar; its
      // bass cut starts at [cutFromPos] (song beats).
      final cutEnd = gapOn ? b0 - gap / k : b0.toDouble();
      final cutStartPos = switch (buildKind) {
        BuildStyle.rollCut => cutEnd - 8,
        BuildStyle.beatRoll => cutEnd - 3.25,
        _ => cutEnd - 4,
      };
      final cutFromPos = buildKind == BuildStyle.beatRoll
          ? cutEnd - 3.25
          : cutEnd - 3.75;
      final rollStart = math.max(
        0.0,
        beatTime(cutBuild ? cutStartPos : b0 - span / k),
      );
      // Ramps end in the gap's silence, or on the drop kick without one.
      final rampEnd = gapOn ? gapStart : sec.start;
      // The first build comes out of the quiet intro: its kicks fade in
      // from far away (quiet, low-passed, full-bodied), start with half
      // notes, and open up and thin out only towards the drop. Later
      // builds come out of a playing song and start at roll level, unless
      // the break before them is very quiet too (scores add two dB
      // measures, so 12 is about 6 dB under both blocks before the drop):
      // then they fade in the same way instead of jumping in.
      final first = si == 0;
      final quietBreak =
          !first &&
          db >= 2 &&
          blockDb[db] - math.max(blockDb[db - 1], blockDb[db - 2]) >= 12.0;
      final soft = first || quietBreak;
      // A break as loud as the drops around it, or a build over loud
      // music: the song's sub goes out from the build's first beat (the
      // build kicks carry the low end), so the drop clearly hits harder.
      final loudBreak = scriptParts[si].loudBreak;
      final loudMusic = !soft && (loudBreak || scriptParts[si].loudBuild);
      final breakFilters = filters.length;
      if (loudBreak) {
        // A loud break gets a gentle filter-down: from its first beat the
        // sub under [kLoudBreakKeepHz] goes and the music dips by
        // [kLoudBreakDipDb], so the song keeps its bass; only over the
        // last bars before the build (or the drop's gap) does the
        // high-pass rise to [kLoudBreakHz] (the level coming back up with
        // it). Under a short bass-cut build it ends at the build's own
        // cut, which takes it over.
        final holdEnd = cutBuild
            ? math.max(prevEnd, beatTime(cutFromPos))
            : doBuild
            ? rollStart
            : rampEnd;
        final e1 = math.min(prevEnd + a.beatSec, holdEnd);
        if (holdEnd - e1 <= 0.05) {
          // Only a beat before the build: straight out, as the build
          // starts with the sub out.
          if (holdEnd > prevEnd + 1e-3) {
            filters.add(
              FilterRamp(
                prevEnd,
                holdEnd,
                lowPass: false,
                fromHz: 40,
                toHz: kLoudBreakHz,
              ),
            );
          }
        } else {
          // The rise: 2 bars (4 in a break of 16 bars and more), after
          // the first beat, and within what is left of the edit's
          // bass-less time ([kBasslessShare], a bar at least).
          final want = (scriptParts[si].breakBars >= 16 ? 4 : 2) * barSec;
          final rise = math.min(
            math.min(want, holdEnd - e1),
            math.max(barSec, basslessLeft),
          );
          final riseStart = holdEnd - rise;
          basslessLeft -= rise;
          const dip = kLoudBreakDipDb;
          filters.add(
            FilterRamp(
              prevEnd,
              e1,
              lowPass: false,
              fromHz: 40,
              toHz: kLoudBreakKeepHz,
            ),
          );
          levels.add(GainRamp(prevEnd, e1, 0, dip));
          if (riseStart - e1 > 1e-3) {
            filters.add(
              FilterRamp(
                e1,
                riseStart,
                lowPass: false,
                fromHz: kLoudBreakKeepHz,
                toHz: kLoudBreakKeepHz,
              ),
            );
            levels.add(GainRamp(e1, riseStart, dip, dip));
          }
          filters.add(
            FilterRamp(
              riseStart,
              holdEnd,
              lowPass: false,
              fromHz: kLoudBreakKeepHz,
              toHz: kLoudBreakHz,
            ),
          );
          levels.add(GainRamp(riseStart, holdEnd, dip, 0));
        }
      }
      // With chops, a later build may be a dive instead: steady kicks,
      // then a bar of 8ths falling by semitones from the fifth down to
      // just under the drop's note, fading and darkening into the gap.
      // (Drawn whatever the editor picked, so a build change never
      // reshuffles the part's riffs and fills; [autoBuildKind] replays it.)
      if (o.builds && chops && !first) roll(2);
      buildKinds.add(buildKind);
      autoBuildKinds.add(scriptParts[si].autoBuild);
      buildBars.add(
        !doBuild
            ? 0
            : cutBuild
            ? (buildKind == BuildStyle.rollCut ? 2 : 1)
            : rollBars,
      );
      buildDrops.add(sec.start);
      if (cutBuild && !gapOn) throughDrops.add(sec.start);
      if (cutBuild) {
        // The loud break's own high-pass (added above) at a build kick: it
        // keeps [kLoudBreakKeepHz] until its rise, so a rollCut's first
        // 16ths can still play over the song's bass.
        final held = filters.sublist(breakFilters);
        cutBuildInto(
          kind: buildKind,
          endPos: cutEnd,
          drop: b0.toDouble(),
          from: prevEnd,
          soft: soft,
          bank: mapBank(dropBank),
          level: level,
          o: o,
          k: k,
          heldOut: held.isEmpty
              ? null
              : (pos) {
                  final t = beatTime(pos);
                  return held.any(
                    (f) =>
                        t >= f.start - 1e-9 &&
                        t <= f.end + 1e-9 &&
                        f.hzAt(t) >= kBassAudibleHz,
                  );
                },
        );
      } else if (doBuild) {
        // (On the Latin chops program no two kicks come closer than
        // 50 ms: a short 3:2 roll there ends in 16ths.)
        final allow32 = kb / 8 >= (o.fills == Fills.phrase ? 0.05 : 0.045);
        final target = chordStep(barOfBeat(b0.toDouble()));
        final toneLp = o.tone.lowPassHz;
        final dive = buildKind == BuildStyle.dive;
        // The high-pass ramp on the music under the build (added below):
        // soft builds keep the gentle ramp from 40 Hz; over a loud break
        // or loud music it starts with the sub already out.
        final rampFrom = soft
            ? 40.0
            : loudBreak
            ? kLoudBreakHz
            : loudMusic
            ? kLoudBuildHz
            : 40.0;
        // (With one the song leads into it as well, and is still there.)
        final rampTo = wayIn != null
            ? 400.0
            : o.variation == Variation.subtle
            ? 700.0
            : 1500.0;
        // (And its kicks keep their low end, which is what falls.)
        final thinTo = wayIn != null ? 60.0 : 400.0;
        final rampCurve = loudMusic ? 1.5 : 2.0;
        // Whether that ramp has taken the song's bass out at song beat
        // [pos] (see [buildStep]).
        bool bassOut(double pos) {
          final span = rampEnd - rollStart;
          final p = span <= 0
              ? 0.0
              : ((beatTime(pos) - rollStart) / span).clamp(0.0, 1.0);
          final hz =
              rampFrom *
              math.pow(rampTo / rampFrom, math.pow(p, rampCurve)).toDouble();
          return hz >= kBassAudibleHz;
        }

        // The build is one figure (see [liftFigure]).
        final figureFrom = hits.length;
        if (dive) {
          // Walks down the song's key from the fourth to just under the
          // drop's note (higher would fold an octave down on some notes,
          // see [kickTuningWithRise], and break the line).
          final falls = <int, List<int>>{};
          // The dive starts on the last kick-bar line that leaves it at
          // least 2 kick beats before the gap (a whole kick bar when the
          // whole roll plays); its fall spreads over the 8ths it has.
          // A short 3:2 roll has no such line: it keeps half its beats as
          // steady kicks, so after a quiet break the dive still fades in.
          var diveFrom = math.max(
            0.0,
            4.0 * ((playBeats - 2) / 4).floorToDouble(),
          );
          if (diveFrom < 1e-9 && playBeats >= 4) {
            diveFrom = (playBeats / 2).floorToDouble();
          }
          final diveBeats = playBeats - diveFrom;
          // The falling line keeps one chord: the drop's, unless it rubs
          // against a bar the dive sounds in, then one of those bars'
          // chords that fits both. (Switching half way would break the
          // line.) Only if none fits does each kick follow its own bar.
          bool rubs(int x, int y) =>
              const {1, 6, 11}.contains(((x - y) % 12 + 12) % 12);
          final c1 = chordStep(barOfBeat(b0 + (diveFrom - span) / k));
          final c2 = chordStep(barOfBeat(b0 - gap / k - 1e-6));
          int? diveStep;
          for (final c in [target, c1, c2]) {
            if (!rubs(c, c1) && !rubs(c, c2)) {
              diveStep = c;
              break;
            }
          }
          for (var q = 0.0; q < playBeats - 1e-9;) {
            final pos = b0 + (q - span) / k;
            final t = beatTime(pos);
            final inDive = q >= diveFrom - 1e-9;
            final s = inDive && diveStep != null
                ? diveStep
                : buildStep(
                    target,
                    pos,
                    b0.toDouble(),
                    1 / k,
                    bassCut: bassOut(pos),
                  );
            final fall = falls[s] ??= keyFall(s, 5, 8, under: true);
            if (t >= 0 && t >= prevEnd + 1e-3) {
              if (inDive) {
                final n = ((q - diveFrom) * 2).round();
                final u = n / math.max(1, 2 * diveBeats - 1);
                final dark = toneLp > 0 ? math.min(toneLp, 2500.0) : 2500.0;
                final shut = math.min(700.0, dark * 0.6); // always closing
                hits.add(
                  KickHit(
                    t,
                    (0.9 - 0.55 * u) * level,
                    0,
                    o.sidechain * 0.5,
                    bank: intoBank(2),
                    step: s,
                    rise: fitRise(
                      s,
                      fall[(u * 7).round().clamp(0, 7)],
                      barOfBeat(pos),
                    ),
                    lp: u < 0.3
                        ? toneLp
                        : dark *
                              math.pow(shut / dark, (u - 0.3) / 0.7).toDouble(),
                  ),
                );
              } else {
                final u = q / math.max(1, diveFrom);
                // After a very quiet break the steady kicks fade in like a
                // soft roll's (quiet, low-passed, full-bodied), up to the
                // loud ramp's end, and the dive takes over from there.
                final double g, hp, lp;
                if (soft) {
                  g = 0.15 + 0.55 * math.pow(u, 1.4).toDouble();
                  hp = u < 0.4
                      ? 0
                      : 30 * math.pow(120 / 30, (u - 0.4) / 0.6).toDouble();
                  final open = 250 * math.pow(80, math.pow(u, 1.6)).toDouble();
                  lp = toneLp > 0
                      ? math.min(open, toneLp)
                      : (open >= 16000 ? 0 : open);
                } else if (loudMusic) {
                  // The song's sub is out: the steady kicks carry the low
                  // end for the first half.
                  g = 0.5 + 0.25 * u;
                  hp = u < 0.5 ? 0 : 120;
                  lp = toneLp;
                } else {
                  g = 0.45 + 0.25 * u;
                  hp = 120;
                  lp = toneLp;
                }
                hits.add(
                  KickHit(
                    t,
                    g * level,
                    0,
                    o.sidechain * 0.5,
                    bank: intoBank(1),
                    step: s,
                    hp: hp,
                    lp: lp,
                  ),
                );
              }
            }
            q += inDive ? 0.5 : 1;
          }
        }
        // Climbing notes: one note per kick bar, from the drop's root up
        // the key to its fourth (never higher: past it the tuning folds an
        // octave down and breaks the line).
        final climb = buildKind == BuildStyle.climb;
        final climbNotes = climb
            ? keyFall(
                target,
                5,
                rollBars,
                bar: barOfBeat(b0.toDouble()),
              ).reversed.toList()
            : const <int>[];
        for (var q = 0.0; !dive && q < playBeats - 1e-9;) {
          final f = q / rollLen;
          // Kick beats left before the gap.
          final left = playBeats - q;
          final pos = b0 + (q - span) / k;
          final t = beatTime(pos);
          if (t >= 0 && t >= prevEnd + 1e-3) {
            final u = (q / (playBeats - 0.5)).clamp(0.0, 1.0);
            final step = buildStep(
              target,
              pos,
              b0.toDouble(),
              1 / k,
              bassCut: bassOut(pos),
            );
            final bar = barOfBeat(pos);
            // The roll climbs the key up to the drop's note; each note
            // fits its bar (see [fitRise]).
            var rise = rollRise(step, rollBars >= 8 ? 7 : 5, u, bar: bar);
            if (climb) {
              rise = keyRise(
                step,
                climbNotes[(q ~/ 4).clamp(0, rollBars - 1)],
                bar: bar,
              );
            } else if (o.landing == Landing.home) {
              // (Of the climb only the root and the fifth are left there: a
              // build that opens a fifth under its note and jumps is no way
              // in.)
              rise = 0;
            }
            rise = fitRise(step, rise, bar);
            final double gain, hp, lp;
            if (soft) {
              gain = 0.15 + 0.7 * math.pow(u, 1.4).toDouble();
              // Thins out gradually from a barely audible 30 Hz (no step).
              hp = u < 0.4
                  ? 0
                  : 30 * math.pow(thinTo / 30, (u - 0.4) / 0.6).toDouble();
              final open =
                  250 * math.pow(80, math.pow(u, 1.6)).toDouble(); // to 20k
              // Opens up to the kick's own tone.
              lp = toneLp > 0
                  ? math.min(open, toneLp)
                  : (open >= 16000 ? 0 : open);
            } else if (loudMusic) {
              // Over loud music the song's sub is out from the first beat:
              // the build kicks replace it (whole low end, louder), then
              // thin out from 40 Hz in the second half.
              gain = 0.5 + 0.4 * u;
              hp = u < 0.5
                  ? 0
                  : 40 * math.pow(thinTo / 40, (u - 0.5) / 0.5).toDouble();
              lp = toneLp;
            } else {
              gain = 0.35 + 0.5 * u;
              hp = wayIn != null
                  ? 40
                  : u < 0.5
                  ? 120
                  : 120 * math.pow(400 / 120, (u - 0.5) / 0.5).toDouble();
              lp = toneLp;
            }
            hits.add(
              KickHit(
                t,
                gain * level,
                0,
                o.sidechain * 0.5,
                // (A kick made for the way in has three stages: it gets harder
                // step by step instead of one hard sound all through.)
                bank: intoBank(
                  wayIn != null && o.landing == Landing.home
                      ? (3 * u).floor().clamp(0, 2)
                      : f < 0.5
                      ? 1
                      : 2,
                ),
                step: step,
                rise: rise,
                hp: hp,
                lp: lp,
              ),
            );
          }
          // The first half of the roll counts from its start (on the bar),
          // the faster steps back from the gap, so the roll still speeds
          // up fully right up to it.
          q += switch (buildKind) {
            // Half-time: halves, then quarters, 8ths at the very end.
            // (A step only when a full last segment is still left after
            // it: a short 3:2 roll still ends in 8ths.)
            BuildStyle.halfTime =>
              f < 0.5 && left - 2 > math.max(seg, 1) + 1e-9
                  ? 2
                  : left - 1 >= math.max(seg, 1) - 1e-9
                  ? 1
                  : 0.5,
            // Climbing notes: steady kicks, 8ths in the last bars.
            BuildStyle.climb => left > 2 * seg + 1e-9 ? 1 : 0.5,
            _ =>
              soft && f < 0.25
                  ? 2
                  : f < 0.5
                  ? 1
                  : left > 2 * seg + 1e-9
                  ? 0.5
                  : left > seg + 1e-9
                  ? 0.25
                  : (allow32 ? 0.125 : 0.25),
          };
        }
        liftFigure(hits, figureFrom);
        // The high-pass ramp under the build (see [bassOut]).
        filters.add(
          FilterRamp(
            rollStart,
            rampEnd,
            lowPass: false,
            fromHz: rampFrom,
            toHz: rampTo,
            curve: rampCurve,
          ),
        );
      }
      if (doBuild) builds.add(Section(rollStart, sec.start));
      // With chops, two pickup kicks (16ths on the last 8th of the gap)
      // throw into the drop; the gap ends under them. The script may ask
      // for them in any style (or for none), and a slam always has them.
      // (Not a kick whose drop comes out of nothing, see
      // [KickFlavor.stopsClean].)
      final wantPickup =
          wayIn != null ||
          !(sounds?.blocks.first.flavor.stopsClean ?? false) &&
              (!userGap && ps.pickup != null ? ps.pickup! : chops);
      final pickup = slam || (wantPickup && gapOn && gap >= 1);
      final lastKicks = wayIn == WayIn.triplet
          ? const [1.0, 2 / 3, 1 / 3]
          : const [0.5, 0.25];
      if (gapOn) {
        pauses.add(
          Pause(
            gapStart,
            // (The song is back for the last half of a beat at the most: the
            // kicks are on the note of the drop by then.)
            pickup
                ? beatTime(b0 - lastKicks.firstWhere((x) => x <= 0.5) / k)
                : sec.start,
            cutKicks: us == PartStop.kicks,
            cutMusic: us != PartStop.kicks,
          ),
        );
      }
      if (wayIn != null) {
        // Round kicks that ring up to the ones that throw into the drop.
        final till = gapStart + (gap - lastKicks.first) * kb - 0.07;
        final froms = [gap, if (wayIn == WayIn.steps) (gap + 0.5) / 2];
        for (final (i, p) in froms.indexed) {
          final t = beatTime(b0 - p / k);
          final to = i + 1 < froms.length
              ? beatTime(b0 - froms[i + 1] / k) - 0.05
              : till;
          if (to - t < 0.06) continue;
          ringIn.add(t);
          hits.add(
            KickHit(
              t,
              kWayInLevel * level,
              0,
              o.sidechain * 0.5,
              bank: intoBank(1),
              step: chordStep(barOfBeat(b0.toDouble())),
              lp: o.tone.lowPassHz,
              gate: to - t,
              sustain: true,
            ),
          );
        }
      }
      if (pickup) {
        pickupSpans.add(
          Section(
            wayIn == null ? beatTime(b0 - lastKicks.first / k) : gapStart,
            sec.start,
          ),
        );
        final target = chordStep(barOfBeat(b0.toDouble()));
        for (final p in lastKicks) {
          // (One deep note for a whole drop may be no note of the bar before it.)
          final bar = barOfBeat(b0 - p / k);
          final fits =
              !phrased(si) ||
              kickFit(a, bar, ((a.key.root + target) % 12 + 12) % 12) > -0.15;
          if (wayIn != null) ringIn.add(beatTime(b0 - p / k));
          hits.add(
            KickHit(
              beatTime(b0 - p / k),
              0.9 * level,
              0,
              o.sidechain * 0.5,
              bank: mapBank(dropBank),
              step: fits ? target : chordStep(bar),
              lp: o.tone.lowPassHz,
            ),
          );
        }
      }
      // Where the build (or, without one, the gap) starts, in song beats.
      final risePos = cutBuild
          ? cutStartPos
          : doBuild
          ? b0 - span / k
          : (gapOn ? b0 - gap / k : b0.toDouble());
      if (si == 0) {
        // Intro: quiet and muffled, opening up and rising into the roll
        // (the script's clean look: a little quieter, not muffled).
        final rise = doBuild ? rollStart : rampEnd;
        final look = takeScript.intro;
        // Opens early: the first bars low-passed at about 2 kHz, one bar
        // opening up with the song's bass cut (back on its last 16th),
        // then the clean song up to the build. Its bar lines: [openBar]
        // opens, at most the first block's last bar, and at least one
        // muffled bar before it and the opened bar's end before the
        // build (else the intro is too short and plays the filtered look).
        var openBar = -1;
        if (arr.introForced && look == IntroStyle.openEarly) {
          var lastBar = -1; // the last bar line at or before the build
          for (
            var b = 0;
            b < a.bars && a.downbeatIndex(b) < a.beats.length;
            b++
          ) {
            if (a.barStart(b) <= rise + 1e-3) lastBar = b;
          }
          openBar = math.min(3, lastBar - 1);
        }
        if (openBar >= 1) {
          introLook = IntroStyle.openEarly;
          final o0 = a.barStart(openBar), o1 = a.barStart(openBar + 1);
          levels.add(GainRamp(0, rise, -6, doBuild ? -2 : 0));
          if (doBuild) levels.add(GainRamp(rise, rampEnd, -2, 0));
          // One low-pass over the muffled bars and the opening one, its
          // corner held near 2 kHz (within 1.3x) until the opening bar
          // and then opening fully (the render mixes the dry song back in
          // over its last fifth).
          final held = o0 / o1;
          filters.add(
            FilterRamp(
              0,
              o1,
              lowPass: true,
              fromHz: 2000,
              toHz: 20000,
              curve: (math.log(0.1) / math.log(held)).clamp(2.0, 12.0),
            ),
          );
          // The opening bar without its bass, back on its last 16th.
          filters.add(
            FilterRamp(
              o0,
              beatTime(a.downbeatIndex(openBar + 1) - 0.25),
              lowPass: false,
              fromHz: kBassCutHz,
              toHz: kBassCutHz,
            ),
          );
        } else if (arr.introForced && look == IntroStyle.clean) {
          introLook = IntroStyle.clean;
          levels.add(GainRamp(0, rise, -6, doBuild ? -2 : 0));
          if (doBuild) levels.add(GainRamp(rise, rampEnd, -2, 0));
        } else if (arr.introForced) {
          introLook = IntroStyle.filtered;
          final subtle = o.variation == Variation.subtle;
          levels.add(GainRamp(0, rise, subtle ? -6 : -9, doBuild ? -3 : 0));
          if (doBuild) levels.add(GainRamp(rise, rampEnd, -3, 0));
          filters.add(
            FilterRamp(
              0,
              rise,
              lowPass: true,
              fromHz: subtle ? 1500 : 400,
              toHz: 20000,
            ),
          );
        } else {
          levels.add(GainRamp(0, rampEnd, -3, 0));
        }
        if (look == IntroStyle.kicks &&
            (roles == null || mainO.intro == IntroStyle.kicks)) {
          // A kick tease: muffled kicks over up to 8 bars, then the song
          // alone for a bar before the build (at least 2 bars of them).
          final from = math.max(0.0, risePos - 32);
          final to = risePos - 4;
          if (to - from >= 8 - 1e-9) {
            tease(from, to, 0);
            introLook = IntroStyle.kicks;
          }
        }
      }
      // How the drop starts: the editor's or the script's pick, else the
      // planner's own (a muted-bass start on a first drop that fits it;
      // never on a bright style, see [brightStyle], unless the editor or
      // the option asks for it: the script hands that over as auto).
      final askedMuted =
          scriptParts[si].edit.open == DropOpen.mutedBass ||
          mainO.opener == DropOpen.mutedBass;
      final fits =
          (run.kick == null || askedMuted) &&
          fakeDropRule(mainO.kickKind, o, sec.end - sec.start, a.beatSec);
      // (DJ mode's mixable bars start plain, unless the user picks a start.)
      final open = run.edge && r.open == DropOpen.auto
          ? DropOpen.full
          : ps.open;
      openK = switch (open) {
        DropOpen.auto =>
          si == 0 && fits && (askedMuted || !brightStyle(mainO))
              ? DropOpen.mutedBass
              : DropOpen.full,
        DropOpen.mutedBass =>
          partBars >= 16 ? DropOpen.mutedBass : DropOpen.full,
        DropOpen.halfTime =>
          partBars >= 16 && o.pattern != KickPattern.roll
              ? DropOpen.halfTime
              : DropOpen.full,
        DropOpen.filtered ||
        DropOpen.kickSolo => partBars >= 8 ? open : DropOpen.full,
        DropOpen.full => DropOpen.full,
      };
      openBars = openerBars(openK, barSec);
      final openEnd = beatTime(b0 + 4.0 * openBars);
      if (openK != DropOpen.full) {
        openers.add((start: sec.start, end: openEnd, kind: openK));
      }
      switch (openK) {
        case DropOpen.mutedBass:
          // Fake drop: the first bars hit without their low end, the
          // kicks stop while the song opens up, then the real drop.
          mutedEnd = openEnd;
          if (si == 0) fakeEnd = openEnd;
          var holdEnd = openEnd;
          if (mainO.pauses != Pauses.off) {
            final st = beatTime(
              b0 + 4.0 * openBars - kickBeats(stopBeats.toDouble(), k),
            );
            pauses.add(Pause(st, openEnd, cutMusic: false));
            holdEnd = (st + openEnd) / 2;
          }
          filters.add(
            FilterRamp(
              sec.start,
              holdEnd,
              lowPass: false,
              fromHz: 300,
              toHz: 300,
            ),
          );
        case DropOpen.filtered:
          // The song muffled at first, opening up; the kicks full.
          filters.add(
            FilterRamp(
              sec.start,
              openEnd,
              lowPass: true,
              fromHz: 600,
              toHz: 20000,
              curve: 2,
            ),
          );
        case DropOpen.kickSolo:
          // The kicks alone, then the song slams in.
          levels
            ..add(GainRamp(sec.start, openEnd - 0.01, -15, -15))
            ..add(GainRamp(openEnd - 0.01, openEnd, -15, 0));
        case DropOpen.halfTime || DropOpen.full || DropOpen.auto:
          break;
      }
      // A kick tease at the end of a quiet break before this drop.
      // (Never in a song the thinker put together: its breaks are the song's.)
      if (ps.tease &&
          roles == null &&
          si > 0 &&
          !loudBreak &&
          beatTime(risePos) - prevEnd >= 8 * barSec - 1e-6) {
        tease(risePos - 16, risePos, prevEnd);
      }
    } else if (drops.contains(sec.start) &&
        (r.build == BuildStyle.none ||
            (!o.builds && r.build == BuildStyle.auto))) {
      buildKinds.add(BuildStyle.none);
      autoBuildKinds.add(scriptParts[si].autoBuild);
      buildBars.add(0);
      buildDrops.add(sec.start);
    } else if (drops.contains(sec.start)) {
      // Roll over the 8 kicks before the drop: 4 straight, then 8ths,
      // 16ths, and a short stop (the drop stop) right before the drop.
      // The roll climbs up to the drop's note. (Only the editor's "No
      // build" changes it.)
      buildKinds.add(BuildStyle.roll);
      autoBuildKinds.add(scriptParts[si].autoBuild);
      buildBars.add(2);
      buildDrops.add(sec.start);
      const pattern = <double>[
        0, 1, 2, 3, //
        4, 4.5, 5, 5.5, //
        6, 6.25, 6.5, 6.75, //
        7, 7.25,
      ];
      // Filter build under the roll (not in "Subtle").
      if (o.variation != Variation.subtle) {
        sweeps.add(
          Section(math.max(0, beatTime(b0 - 8 / k)), beatTime(b0 - 0.5 / k)),
        );
      }
      final target = chordStep(barOfBeat(b0.toDouble()));
      final figureFrom = hits.length;
      for (var p = 0; p < pattern.length; p++) {
        final pos = b0 + (pattern[p] - 8) / k;
        final t = beatTime(pos);
        if (t < 0) continue;
        final gain = (0.35 + 0.5 * pattern[p] / 7.25) * level;
        // The filter build (a high-pass from 150 Hz) takes the song's
        // bass out under all but the last 8th.
        final step = buildStep(
          target,
          pos,
          b0.toDouble(),
          1 / k,
          bassCut: o.variation != Variation.subtle && pos < b0 - 0.5 / k - 1e-9,
        );
        final bar = barOfBeat(pos);
        final rise = fitRise(
          step,
          rollRise(step, 5, pattern[p] / 7.25, bar: bar),
          bar,
        );
        hits.add(
          KickHit(
            t,
            gain,
            0,
            o.sidechain * 0.5,
            bank: mapBank(dropBank),
            step: step,
            rise: rise,
            lp: o.tone.lowPassHz,
          ),
        );
      }
      liftFigure(hits, figureFrom);
    }

    // Kicks bar by bar, with variation: riffs (the kick jumps to the fifth
    // or the octave on some beats, as repeating 4-bar riffs), groove
    // switches every 8 bars and fills at the end of phrases.
    final perBar = (4 * k).round(); // kick beats per song bar
    final step = 1 / perBar; // one kick beat, as a fraction of a bar
    List<double> mainGroove(int bar) => kickPositions(o.pattern, bar, perBar);
    List<double> altGroove(int bar) => switch (o.pattern) {
      KickPattern.straight => kickPositions(KickPattern.gallop, bar, perBar),
      KickPattern.gallop => kickPositions(KickPattern.straight, bar, perBar),
      _ => mainGroove(bar),
    };
    // Off-beat push: the 2nd and 4th kick beats land half a beat late
    // (onto a kick the pattern already has there, gallop's last 8th, it
    // plays once).
    List<double> pushGroove(int bar) => {
      for (final p in mainGroove(bar))
        ((bar * perBar + (p * perBar).floor()) % 2 == 1 &&
                (p * perBar) % 1 == 0)
            ? p + step / 2
            : p,
    }.toList();
    // Semitones per kick beat of a 4-beat kick bar. Fifths, fourths and
    // octaves only: they fit any chord the kick is following.
    const riffs = [
      [0, 0, 0, 7],
      [0, 0, 12, 0],
      [0, 7, 0, 12],
      [0, 0, 7, 5],
      [0, 12, 0, 7],
      [0, 0, -5, 0],
      [0, 0, 0, 12],
      [0, 5, 7, 12],
    ];
    // Rolling 16ths (terror): every 16th plays, accented on the beat, with
    // two notes per kick beat (the first half one note, the second half
    // another), changing as the bars go. Pairs in semitones over the root.
    final rolling = o.pattern == KickPattern.roll;
    // A groove over four bars (see [KickPattern.cells]): it plays as it is
    // for the whole part, and has fills of its own at the end of every
    // eight kick bars (with a lot of them every four).
    final driving = o.pattern.fourBars;
    final driveEight = perBar >= 6 ? 4 : 8;
    final drivePhrase = o.fills == Fills.lots ? driveEight ~/ 2 : driveEight;
    if (sounds != null && o.ownGroove) {
      // The rhythms of its flavors, hit by hit (see [layFlavors]). (Kicks
      // that carry one low note go on through the bridge to a second song
      // as well: a rest of theirs is silence there.)
      bool edgeBar(int bar) =>
          dj != null &&
          (dj.edge(4 * run.first + bar) ||
              ownKick!.pedal && dj.bridge(4 * run.first + bar));
      final songBars = scriptParts[si].bars;
      keepBars[si].addAll([
        for (var bar = 0; bar < songBars; bar++)
          if (bar < openBars || bar == songBars - 1) bar,
      ]);
      for (var bar = 0; bar < songBars; bar++) {
        grooveBars[si][bar] = [];
      }
      final latest = sec.end - kb * 0.5;
      final holds = GrooveHolds(
        [
          for (var n = 0; n < sounds.length; n++)
            () {
              final bar = (n / k + 1e-9).floor();
              return edgeBar(bar) ||
                      openK == DropOpen.halfTime && bar < openBars
                  ? null
                  : sounds.bar(n);
            }(),
        ],
        end: ((beatIndex(sec.end) - b0) * k * kFlavorTicks).round(),
        songBar: (4 * k * kFlavorTicks).round(),
        // (The song comes in with a whole kick.)
        opens: (4 * openBars * k * kFlavorTicks).round(),
      );
      for (var n = 0; n < sounds.length; n++) {
        final at = b0 + n * 4 / k; // song beats
        if (beatTime(at) >= latest) break;
        final bar = ((at - b0) / 4 + 1e-9).floor();
        final x = sounds.bar(n);
        final edge = edgeBar(bar);
        final half = openK == DropOpen.halfTime && bar < openBars;
        final to = math.min(b0 + (n + 1) * 4 / k, beatIndex(sec.end) + 0.0);
        if (x.special && !edge && !half) {
          if (n == sounds.length - 1 && x.steps.isNotEmpty) endFills.add(si);
          for (var q = bar; b0 + 4 * q < to - 1e-6; q++) {
            keepBars[si].add(q);
          }
        }
        final steps = edge
            ? const [KickStep(0), KickStep(24), KickStep(48), KickStep(72)]
            : half
            ? const [KickStep(0), KickStep(48)]
            : holds.stepsOf(n);
        // (A stop from the start of the bar waits until the kick before it
        // has rung out, see [KickLen.ringsOut].)
        double stopFrom(double from) {
          if (hits.length == partHits[si]) return from;
          final before = hits.last, len = flavors[before.bank]?.len;
          return len == null || !len.ringsOut || before.sustain
              ? from
              : math.max(from, before.t + len.rest * kb);
        }

        if (steps.isEmpty && !holds.heldOver(n)) {
          // A stop: the song plays on.
          flavorStops.add((
            part: si,
            stop: Pause(stopFrom(beatTime(at)), beatTime(to), cutMusic: false),
          ));
          continue;
        }
        if (x.special && !edge && !half) {
          // Where its kicks are gone for a beat or longer the song has the
          // room: a stop like any other. (Not the rests of a rhythm that
          // comes round: they are part of it.)
          for (final x in roomIn(
            steps,
            x.flavor.len,
            rung: holds.rungInto(n),
            ringing: true,
          )) {
            var from = beatTime(at + x.from / kFlavorTicks / k);
            if (x.from == 0) from = stopFrom(from);
            final till = math.min(
              beatTime(math.min(to, at + x.to / kFlavorTicks / k)),
              sec.end,
            );
            if (till - from < 0.8 * kb) continue;
            flavorStops.add((
              part: si,
              stop: Pause(from, till, cutMusic: false),
            ));
          }
        }
        var last = double.negativeInfinity;
        for (final s in [...steps]..sort((x, y) => x.tick - y.tick)) {
          final pos = at + s.tick / kFlavorTicks / k;
          final t = beatTime(pos);
          if (t >= latest || t >= a.duration) continue;
          // (Never closer than any two kicks may be.)
          if (t - last < kMinKickGap - 1e-9) continue;
          last = t;
          final songBar = barOfBeat(pos + 1e-6);
          final chord = chordStep(songBar);
          final onBeat = s.tick % kFlavorTicks == 0;
          final fake = mutedEnd != null && t < mutedEnd - 1e-6;
          final len = s.beats;
          grooveBars[si][bar]?.add((pos - b0 - 4 * bar) / 4);
          if (x.flavor.len.longHolds && s.held) {
            // One long kick, struck again on the 1 of a bar whose chord is
            // another one.
            for (final p in holds.pieces(
              n,
              s,
              (q) => chordStep(barOfBeat(b0 + 4.0 * q + 1e-6)),
            )) {
              final from = b0 + p.from / kFlavorTicks / k;
              final b = barOfBeat(from + 1e-6), note = chordStep(b);
              final t = beatTime(from);
              if (t >= math.min(latest, a.duration)) break;
              final fake = mutedEnd != null && t < mutedEnd - 1e-6;
              if (p.from > n * kTicksPerBar + s.tick) {
                grooveBars[si][p.from ~/ holds.songBar]?.add(0);
              }
              final hold = KickHold(
                (p.to - p.from) / kFlavorTicks / k,
                k: k,
                beatSec: a.beatSec,
                own: true,
              );
              hits.add(
                KickHit(
                  t,
                  s.gain * level * (fake ? 0.8 : 1),
                  hold.len,
                  o.sidechain,
                  bank: mapBank(
                    ownKick!.bankOf(x.flavor, s.variation ?? x.variation),
                  ),
                  step: note,
                  rise: flavorRise(note, s.rise, b),
                  hp: fake ? 180 : 0,
                  lp: o.tone.lowPassHz,
                  gateFade: kHoldFade,
                  hold: hold,
                ),
              );
            }
            continue;
          }
          hits.add(
            KickHit(
              t,
              s.gain * level * (fake ? 0.8 : 1),
              0,
              // (The hits between the beats leave the song alone: it breathes
              // with the beat, not with each of them.)
              onBeat ? o.sidechain : o.sidechain * x.flavor.mix.offDuck,
              bank: mapBank(
                ownKick!.bankOf(x.flavor, s.variation ?? x.variation),
              ),
              step: chord,
              rise: flavorRise(chord, s.rise, songBar),
              hp: fake ? 180 : 0,
              lp: o.tone.lowPassHz,
              gate: len == null ? 0 : len * kb,
              sustain: s.held,
              bend: s.bend,
            ),
          );
        }
      }
      // (Where the drop plays right up to its break the last one rings into it.)
      if (sounds.ringsInto && hits.length > partHits[si]) {
        final h = hits.last;
        if (h.gate > 0 && !h.sustain) hits.last = h._copy(gate: 0);
      }
      for (var bar = 3; bar < songBars; bar += 4) {
        if (!keepBars[si].contains(bar) && !edgeBar(bar)) endBars[si].add(bar);
      }
      continue;
    }
    const rollGains = [1.0, 0.55, 0.8, 0.9];
    // Between the beats: the kick's tone from 80 ms in (past the click),
    // darker, and not ducking the song (only the beat pumps it).
    const rollSkip = 0.08; // every kick has settled on its note by then
    const rollLp = 1800.0;
    // Root, fourth, fifth, octave and the key's third (each note moved
    // into the key over the bar's chord when played).
    const third = -100; // the chord's own third, worked out per bar
    const pairs = [
      [0, 5],
      [0, 7],
      [7, 12],
      [5, 0],
      [0, third],
      [third, 7],
      [7, 5],
      [0, 12],
    ];
    // A draw from 0..n-1 that is never [not]: an answer always differs
    // from its call.
    int other(int n, int not) {
      final j = roll(n - 1);
      return j >= not ? j + 1 : j;
    }

    final pa = rolling ? roll(4) : 0; // a calm one first
    final pb = rolling ? other(pairs.length, pa) : 0;
    final pc = rolling ? other(pairs.length, pb) : 0;
    final pairA = pairs[pa], pairB = pairs[pb], pairC = pairs[pc];
    List<int> pairFor(int bar) => switch (o.variation) {
      Variation.subtle => bar % 8 == 7 ? pairB : pairA,
      Variation.lively => switch (bar % 4) {
        2 => pairB,
        3 => pairC,
        _ => pairA,
      },
      Variation.wild => pairs[roll(pairs.length)],
    };
    final ra = roll(riffs.length);
    final riffA = riffs[ra];
    final riffB = riffs[other(riffs.length, ra)];
    List<int>? riffFor(int bar) => switch (o.variation) {
      Variation.subtle => bar % 8 == 3 ? riffA : null,
      // A 4-bar cell: plain, riff A, plain, riff B (the answer).
      Variation.lively => switch (bar % 4) {
        1 => riffA,
        3 => riffB,
        _ => null,
      },
      Variation.wild => roll(4) == 0 ? null : riffs[roll(riffs.length)],
    };
    // Off the 1:1 grid (see [Groove]): only at one or two kicks per beat
    // (3:2 is off the grid already) and on patterns that play the beats.
    final m = perBar ~/ 4; // kick bars per song bar
    final grooved =
        o.groove != Groove.onBeat &&
        (perBar == 4 || perBar == 8) &&
        (o.pattern == KickPattern.straight ||
            o.pattern == KickPattern.gallop ||
            rolling);
    // The part's groove dice, read without taking a draw: a groove change
    // never reshuffles the part's riffs or fills.
    final grooveStart = grooved ? ((seed >> 8) ^ (seed >> 19)) % 5 : 0;
    // Where a lively straight or gallop part plays its other groove: on
    // odd phrases (the planner's own), or as the take's script says.
    // Phrase 0 always plays the main groove.
    final switching =
        !rolling &&
        o.variation == Variation.lively &&
        (o.pattern == KickPattern.straight || o.pattern == KickPattern.gallop);
    final switches = switching ? ps.switches : SwitchPlan.auto;
    switchPlans[si] = switches;
    final phrases = (partBars / 8).ceil();
    List<double> livelyGroove(int bar) {
      final ph = bar ~/ 8;
      if (ph == 0) return mainGroove(bar);
      return switch (switches) {
        SwitchPlan.auto ||
        SwitchPlan.oddPhrases => ph.isOdd ? altGroove(bar) : mainGroove(bar),
        SwitchPlan.secondHalf =>
          bar >= 8 * ((phrases + 1) ~/ 2) ? altGroove(bar) : mainGroove(bar),
        SwitchPlan.lastPhrase =>
          phrases >= 2 && bar >= 8 * (phrases - 1)
              ? altGroove(bar)
              : mainGroove(bar),
        SwitchPlan.none => mainGroove(bar),
        SwitchPlan.pushes => ph.isOdd ? pushGroove(bar) : mainGroove(bar),
      };
    }

    final rotation = ps.rotation ?? si;
    List<double> grooveFor(int bar) => switch (o.variation) {
      _ when rolling || driving => mainGroove(bar),
      Variation.subtle => mainGroove(bar),
      Variation.lively => livelyGroove(bar),
      Variation.wild => switch ((bar ~/ 4 + rotation) % 3) {
        0 => mainGroove(bar),
        1 => altGroove(bar),
        // A groove already moves the kicks: the push would stack on it.
        _ => grooved ? mainGroove(bar) : pushGroove(bar),
      },
    };
    final phraseLen = ps.phraseLen ?? phraseLenOf(o);
    bool inPart(int bar) => beatTime(b0 + bar * 4.0) < sec.end - kb * 0.5;
    bool isLastBar(int bar) =>
        beatTime(b0 + bar * 4.0 + 4) >= sec.end - kb * 0.5;
    // The script's stops replace the grid's for this part.
    final scriptStops = ps.stops;
    // A bar of DJ mode's mixable intro or outro: no stops, fills or riffs.
    bool edgeBar(int bar) =>
        run.edge || (dj != null && dj.edge(4 * run.first + bar));
    // Where the part runs on from the intro into the song, those bars play
    // the kicks of an intro of its own.
    final plainO = run.edge || dj == null ? o : plainStyle(o);
    // A 4-bar half-time breakdown in the middle of the drop (not on the
    // rolling pattern, nor in the mixable bars).
    final bd = ps.breakdownAt ?? -1;
    final breakdown =
        !rolling &&
        bd >= 0 &&
        bd + 4 <= partBars &&
        !edgeBar(bd) &&
        !edgeBar(bd + 3);
    bool inBreakdown(int bar) => breakdown && bar >= bd && bar < bd + 4;
    // On the Latin chops program the breakdown is a chop break instead:
    // two bars of staccato kicks over the song (high-passed as under any
    // kicks, so only the song's groove plays between the short kicks and
    // they chop), a bar of quiet 16ths, a bar with a
    // kick on the 1 and nothing under 300 Hz (see [chopBar]).
    final latin = o.fills == Fills.phrase;
    final chopBreak = breakdown && latin;
    if (breakdown) {
      final s0 = beatTime(b0 + 4.0 * bd), s1 = beatTime(b0 + 4.0 * bd + 16);
      if (chopBreak) {
        // (The song stays high-passed under the staccato bars: with its own
        // bass and kick between the short kicks, they lost their chop.)
        cutBass(b0 + 4.0 * bd + 12.25, b0 + 4.0 * bd + 16, kCutBarHz);
      } else {
        // The song muffled under it.
        filters.add(
          FilterRamp(s0, s1, lowPass: true, fromHz: 1200, toHz: 1200),
        );
      }
      breakdowns.add(Section(s0, s1));
    }
    // The last bar before a last-kick ending, on the Latin chops program:
    // staccato kicks, then the last kick (the program's own staccato chop,
    // see [latinBarPlan]).
    final endChop =
        latin &&
        si == sections.length - 1 &&
        mainO.ending == Ending.lastKick &&
        endTime != null &&
        (sec.end - endTime).abs() < 0.05;
    // (A flavor that keeps to the bar's note gets no riffs and replies.)
    final steadyNote =
        sounds != null && sounds.blocks.any((b) => !b.flavor.melodic);
    final inPhrases = latin && mainO.phrasesIn(run.o);
    int? freshAt(int bar) => inPhrases ? freshPhrase(bar, si, take) : null;
    int barBank(int bar) => switch (o.variety) {
      _ when sounds != null => () {
        final x = sounds.blockAt(bar * perBar ~/ 4);
        return ownKick!.bankOf(x.flavor, x.variation);
      }(),
      _
          when pool == null &&
              plain < banks &&
              o.variety != KickVariety.one &&
              freshAt(bar) != null =>
        plain + freshAt(bar)! - kFreshFrom,
      KickVariety.one => 0,
      KickVariety.perDrop => dropBank,
      // (The tekk styles come back to their own kick every other phrase, and
      // start every part with it.)
      KickVariety.perPhrase when driving => math.min(
        const [0, 1, 0, 2][(bar ~/ 8) % 4],
        math.min<int>(plain, 3) - 1,
      ),
      KickVariety.perPhrase => (si + bar ~/ 8) % math.min<int>(plain, 3),
    };
    // The chop bars' kicks on the song bar [bar] (from song beat
    // [barBeat]), in the bar's note: [j] 0-1 the chop break's staccato
    // kicks, 2 its quiet 16ths, 3 its kick on the 1 before the cut.
    void chopBar(int bar, int barBeat, int j) {
      final chord = chordStep(barOfBeat(barBeat.toDouble()));
      final bank = mapBank(barBank(bar));
      void kick(double pos, double gain, double duck, double gate) => addKick(
        pos,
        gain * level,
        o,
        bank: bank,
        step: chord,
        duck: duck,
        gate: gate,
      );
      final s16 = 1 / (4 * k); // a kick 16th, in song beats
      switch (j) {
        case 0 || 1:
          // A kick on every kick beat, about 70 ms long.
          final gate = math.min(0.07, 0.8 * kb / 4);
          for (var q = 0; q < perBar; q++) {
            kick(barBeat + q / k, 1, o.sidechain, gate);
          }
        case 2:
          for (var n = 0; n < 4 * perBar; n++) {
            kick(
              barBeat + n * s16,
              fromDb(-6),
              n % 4 == 0 ? o.sidechain * 0.5 : 0,
              0,
            );
          }
        default:
          kick(
            barBeat.toDouble(),
            1,
            o.sidechain,
            math.max(0.08, beatTime(barBeat + 0.25) - beatTime(barBeat + 0.0)),
          );
      }
    }

    // Half-time opening bars.
    bool halfOpen(int bar) => openK == DropOpen.halfTime && bar < openBars;
    // The Latin chops program (see [latinBarPlan], [latin] above) chops
    // every 4th bar itself: it replaces the fills and the stops inside the
    // part (the gap before the drop and the drop's end stay).
    // A bar ending in a stop plays its groove up to the stop, no fill.
    // (A chop hole only covers beats 2-3: the bar still gets its fill, and
    // the fill's kicks inside the hole drop out, so it comes in after the
    // hole.)
    bool isStop(int bar) =>
        !edgeBar(bar) &&
        mainO.pauses != Pauses.off &&
        ((!latin &&
                (scriptStops != null
                    ? scriptStops[bar]?.blocksFill ?? false
                    : gridStop(
                        bar,
                        stopEvery: stopEvery,
                        phraseLen: phraseLen,
                        chops: chops,
                      ))) ||
            (mutedEnd != null && bar == openBars - 1));
    // A fill bar takes its turn in the part's fill plan; bars of a
    // half-time opening or breakdown drop their fill (so later fills keep
    // their kinds).
    bool fillBar(int bar) =>
        !latin &&
        !edgeBar(bar) &&
        o.fills != Fills.off &&
        !isLastBar(bar) &&
        !isStop(bar) &&
        (driving
            ? bar % drivePhrase == drivePhrase - 1
            : bar % phraseLen == phraseLen - 1);
    // The part's fills, planned together: never the same one twice in a
    // row, at most one breath, and the part's last fill a big one. A
    // rolling line keeps to fills that leave room or move the note;
    // subtle to the plain fills; the rest also gets the pitched ones (a
    // semitone run, a trill, minor-third pickups).
    var fillCount = 0;
    for (var bar = 0; inPart(bar); bar++) {
      if (fillBar(bar)) fillCount++;
      if (bar < openBars ||
          fillBar(bar) ||
          isStop(bar) ||
          isLastBar(bar) ||
          inBreakdown(bar) ||
          (scriptStops?.containsKey(bar) ?? false)) {
        keepBars[si].add(bar);
      }
      if (bar % 4 == 3 &&
          !latin &&
          bar >= openBars &&
          !edgeBar(bar) &&
          !isLastBar(bar) &&
          !isStop(bar) &&
          !inBreakdown(bar) &&
          !(scriptStops?.containsKey(bar) ?? false)) {
        endBars[si].add(bar);
      }
    }
    // A part with a breath stop leaves the breath fill out (one music-mute
    // per drop is enough).
    final breathStop = scriptStops?.values.contains(StopKind.breath) ?? false;
    List<int> fillKinds(List<int> kinds) => breathStop
        ? [
            for (final x in kinds)
              if (x != 7) x,
          ]
        : kinds;
    final fills = driving
        ? <int>[]
        : rolling
        ? fillPlan(fillCount, fillKinds(const [0, 1, 7, 8, 10]), const {
            7,
            8,
          }, roll)
        : o.variation == Variation.subtle
        ? fillPlan(fillCount, const [0, 1, 2, 3], const {2}, roll)
        : fillPlan(
            fillCount,
            fillKinds(const [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]),
            const {2, 6, 7, 8},
            roll,
          );
    var nextFill = 0;
    if (driving) {
      // (Never the same one twice in a row.)
      for (var i = 0, last = -1; i < fillCount; i++) {
        final n = last < 0 ? roll(3) : (last + 1 + roll(2)) % 3;
        fills.add(last = n);
      }
    }
    // The program's bars, from the part's own dice (take 0 fixed, a new
    // one each take and "new idea"). Half-time bars and a stop keep their
    // own kicks. A song that ends on one last kick after this part gets a
    // staccato chop bar right before it.
    var partLen = 0;
    while (inPart(partLen)) {
      partLen++;
    }
    final latinPlan = latin
        ? (inPhrases ? latinPhrasePlan : latinBarPlan)(
            partLen,
            latinSeed(baseSeed, a.diceOf(run.first), r.reroll),
            skip: (bar) =>
                halfOpen(bar) ||
                inBreakdown(bar) ||
                isStop(bar) ||
                edgeBar(bar),
            endChop: endChop,
          )
        : const <LatinBar>[];
    // The program's own kicks (they give way to the groove's where two
    // would come closer than [kMinKickGap]), from the part's first bar on.
    final latinExtras = Set<KickHit>.identity();
    final loopStart = hits.length;

    for (var bar = 0; inPart(bar); bar++) {
      final barBeat = b0 + bar * 4;
      final lastBar = isLastBar(bar);
      final edge = edgeBar(bar);
      final o = edge ? plainO : run.o;
      final rolls = o.pattern == KickPattern.roll;
      if (chopBreak && inBreakdown(bar)) {
        // A chop bar plays its own kicks. Its fill still takes its turn
        // and its riff is drawn, so the later ones keep theirs.
        if (fillBar(bar)) nextFill++;
        if (!rolling) riffFor(bar);
        chopBar(bar, barBeat, bar - bd);
        continue;
      }
      // The bar's riff, roll pairs and pickups: one figure (see
      // [liftFigure]).
      final figureFrom = hits.length;
      var base = edge ? kickPositions(o.pattern, bar, perBar) : grooveFor(bar);
      // Half-time bars (an opening or a breakdown): no riffs, no fills.
      final halfBar = halfOpen(bar) || inBreakdown(bar);
      if (halfBar) base = kickPositions(KickPattern.halfTime, bar, perBar);
      final stopHere = isStop(bar);
      // The groove's cell per kick bar (null: the bar's own groove). Bars
      // that hold the part together stay plain, so drops, stops, builds
      // and fills line up as without a groove.
      List<List<int>?>? cells;
      if (grooved) {
        final anchor =
            bar % phraseLen == 0 ||
            bar % phraseLen == phraseLen - 1 ||
            lastBar ||
            stopHere ||
            bar < openBars ||
            inBreakdown(bar);
        final c = [
          for (var j = 0; j < m; j++)
            grooveCell(
              o.groove,
              o.pattern,
              bar: bar,
              kickBar: bar * m + j,
              m: m,
              anchor: anchor,
              phrase: bar ~/ phraseLen,
              start: grooveStart,
            ),
        ];
        if (c.any((x) => x != null)) cells = c;
      }
      // Rolling keeps every 16th (the cell picks the whole kicks); other
      // patterns play the cell instead of the bar's kicks.
      if (cells != null && !rolls) {
        base = [
          for (var j = 0; j < m; j++)
            if (cells[j] case final cell?)
              for (final s in cell) (j + s / 16) / m
            else
              for (final p in base)
                if (p * m >= j - 1e-9 && p * m < j + 1 - 1e-9) p,
        ];
      }
      // Older analyses have no chroma to back an independent line. Leave
      // them, scripted transitions and the style's own fills alone.
      final songBar = barOfBeat(barBeat.toDouble());
      final phrase =
          songBar >= 0 &&
          songBar < a.barTopPcs.length &&
          a.barTopPcs[songBar].isNotEmpty &&
          !halfBar &&
          !stopHere &&
          !lastBar &&
          bar >= openBars &&
          !fillBar(bar) &&
          !driving &&
          !steadyNote &&
          (scriptStops == null || !scriptStops.containsKey(bar)) &&
          (!latin || !inPhrases && latinPlan[bar] == LatinBar.plain);
      final touches = <double, _Touch>{};
      if (phrase && cells == null && kb >= 2 * kMinKickGap) {
        base = [...base];
        touches.addAll(_phraseTouches(base, perBar, bar, phraseSeed, o));
      }
      // (The percussion knows a bar of a four-bar groove by what it plays.)
      if (!halfBar && (driving || !_samePositions(base, mainGroove(bar)))) {
        grooveBars[si][bar] = base;
      }
      var pos = base;
      var extraGain = <double, double>{};
      var extraRise = <double, int>{};
      // A fill bar always takes its turn (its kind dropped in half-time
      // bars); a breakdown's last bar throws a pickup into the drop.
      int? fillKind = fillBar(bar) ? fills[nextFill++] : null;
      if (driving && !edge && !halfBar && fillKind != null) {
        // The groove's own fill, over the bar's last four kick beats.
        final from = math.max(0, perBar - 4);
        pos = [
          for (final p in base)
            if (p * perBar < from - 1e-9) p,
          for (final s in tekkFill(
            fillKind,
            big: bar % (2 * driveEight) == 2 * driveEight - 1,
          ))
            if (s < 4 * perBar) (from + s / 4) / perBar,
        ];
        fillKind = null;
      }
      if (halfBar) fillKind = null;
      if (breakdown && bar == bd + 3) fillKind = 1;
      if (fillKind != null) {
        final kind = fillKind;
        final half = [
          for (final p in base)
            if (p < 0.5) p,
        ];
        final barChord = chordStep(barOfBeat(barBeat.toDouble()));
        switch (kind) {
          case 0: // cut: the last beat is empty, the song breathes
            pos = [
              for (final p in base)
                if (p < 0.75) p,
            ];
          case 1: // gap with a pickup kick into the next bar
            pos = [
              for (final p in base)
                if (p < 0.5) p,
              0.875,
            ];
            extraGain = {0.875: 0.85};
          case 2: // double-time roll over the second half
            pos = [
              for (final p in base)
                if (p < 0.5) p,
              for (var p = 0.5; p < 1 - 1e-9; p += step / 2) p,
            ];
            extraGain = {for (var p = 0.5; p < 1 - 1e-9; p += step / 2) p: 0.8};
          case 3: // push: the last beat's kicks land on the off-beat
            // (one pushed onto the next bar's 1 would double its kick)
            pos = [
              for (final p in base)
                if (p < 0.75) p else if (p + step / 2 < 1 - 1e-9) p + step / 2,
            ];
          case 4: // stutter: 16ths over the last beat, fading
            // (At 3:2, the kick's own 16ths: the song's are off its grid.)
            final sixteenth = perBar % 4 == 0 ? 0.0625 : 1 / (4 * perBar);
            final st = [for (var n = 0; n < 4; n++) 0.75 + n * sixteenth];
            pos = [
              for (final p in base)
                if (p < 0.75) p,
              ...st,
            ];
            extraGain = {for (var n = 0; n < 4; n++) st[n]: 1 - n * 0.15};
          case 5: // triplets over the second half
            final tr = [for (var n = 0; n < 6; n++) 0.5 + n / 12];
            pos = [
              for (final p in base)
                if (p < 0.5) p,
              ...tr,
            ];
            extraGain = {for (final p in tr) p: 0.85};
          case 6: // dive: the last kicks slide down an octave
            final last = [
              for (final p in base)
                if (p >= 0.5) p,
            ];
            pos = base;
            extraRise = {
              for (var n = 0; n < last.length; n++)
                last[n]: -((n + 1) * 12 / last.length).round(),
            };
          case 8: // run: 8ths walking down the key to the bar's note
            final run = [for (var p = 0.5; p < 1 - 1e-9; p += step / 2) p];
            final notes = keyFall(
              barChord,
              5,
              run.length,
              bar: barOfBeat(barBeat.toDouble()),
            );
            pos = [...half, ...run];
            extraRise = {for (var n = 0; n < run.length; n++) run[n]: notes[n]};
            extraGain = {for (final p in run) p: 0.9};
          case 9: // trill: 16ths between the third and the next note up
            final tr = [for (var p = 0.5; p < 0.875 - 1e-9; p += step / 4) p];
            final lo = thirdOver(barChord, bar: barOfBeat(barBeat.toDouble()));
            final hi = stepUp(barChord, lo, bar: barOfBeat(barBeat.toDouble()));
            pos = [...half, ...tr, 0.875];
            extraRise = {
              for (var n = 0; n < tr.length; n++) tr[n]: n.isEven ? lo : hi,
            };
            extraGain = {for (final p in tr) p: 0.85};
          case 10: // third pickups: 8ths up the chord's third, then home
            final up = [for (var p = 0.5; p < 0.875 - 1e-9; p += step / 2) p];
            final th = thirdOver(barChord, bar: barOfBeat(barBeat.toDouble()));
            pos = [...half, ...up, 0.875];
            extraRise = {for (final p in up) p: th};
            extraGain = {for (final p in up) p: 0.9};
          default: // breath: kicks AND music drop out for the last beat
            pos = [
              for (final p in base)
                if (p < 0.75) p,
            ];
            mutes.add(
              Section(beatTime(barBeat + 3.0), beatTime(barBeat + 4.0)),
            );
        }
      }
      // The Latin chops program's bar, on one kick bar in the kick's own
      // 16ths (they lie on the kick grid already, at every kick ratio).
      final barKind = latin ? latinPlan[bar] : LatinBar.plain;
      final lk = barKind == LatinBar.plain
          ? null
          : latinBarKicks(
              barKind,
              base,
              (beatTime(barBeat + 4.0) - beatTime(barBeat.toDouble())) /
                  (4 * perBar),
              kickBars: perBar / 4,
            );
      if (lk != null) {
        // The program's kicks play the bar's own note; the octave pickup
        // jumps: an octave up, else a fifth up, the fifth below or a
        // fourth up, the first that neither folds back (see
        // [kickTuningWithRise]; the tail sits on D1..C#2) nor leaves the
        // key ([keyRise] would move it, maybe onto the bar's own note).
        final barChord = chordStep(barOfBeat(barBeat.toDouble()));
        final tail = tailOf(barChord);
        final upRise = const [12, 7, -5, 5].firstWhere(
          (r) =>
              tail + r >= 2 &&
              tail + r <= 19 &&
              keyRise(barChord, r, bar: barOfBeat(barBeat.toDouble())) == r,
          orElse: () => 0,
        );
        pos = lk.pos;
        extraGain = {...lk.gain};
        extraRise = {
          for (final p in lk.gain.keys) p: lk.up.contains(p) ? upRise : 0,
        };
        latinBars.add((
          start: beatTime(barBeat.toDouble()),
          end: beatTime(barBeat + 4.0),
          kind: barKind,
        ));
        for (final (f0, f1) in lk.free) {
          final s0 = beatTime(barBeat + 4 * f0);
          final s1 = math.min(beatTime(barBeat + 4 * f1), sec.end);
          if (s1 > s0 + 1e-3) kickFree.add(Section(s0, s1));
        }
      }
      // At 3:2 the fills are laid out in song-bar fractions: each kick
      // lands on the nearest kick 16th (one kick per 16th).
      if (perBar % 4 != 0 && lk == null) {
        double snap(double p) => (p * perBar * 4).round() / (perBar * 4);
        final seen = <double>{};
        pos = [
          for (final p in pos)
            if (seen.add(snap(p))) snap(p),
        ];
        extraGain = {for (final e in extraGain.entries) snap(e.key): e.value};
        extraRise = {for (final e in extraRise.entries) snap(e.key): e.value};
      }
      final bank = barBank(bar);
      final chord = chordStep(barOfBeat(barBeat.toDouble()));
      if (bar % 4 == 1 && !halfBar && !edge && phrased(si)) {
        final turn = latinHook(baseSeed);
        extraRise = {
          ...extraRise,
          for (final p in pos)
            if (p >= 0.5 - 1e-6)
              p: () {
                final want = turn[p < 0.75 - 1e-6 ? 0 : 1];
                if (want == 0) return 0;
                // (Where that is too deep, a third up.)
                for (final w in [want, 3, 5]) {
                  final r = keyRise(chord, w, bar: songBar);
                  if (r != 0 &&
                      (r - w).abs() <= 1 &&
                      !rubsBass(songBar, chord + r)) {
                    return r;
                  }
                }
                return 0;
              }(),
        };
      }
      // (Drawn in half-time bars too, so later riffs keep their notes.)
      final drawn = rolling ? null : riffFor(bar);
      // (The Latin chops program is the part's variation: no riffs.)
      // (Neither with a tune of their own: the line is the tune.)
      // (DJ mode: riffs only in a phrase's last bar.)
      final riff =
          halfBar ||
              latin ||
              driving ||
              steadyNote ||
              tune != null ||
              (o.djMode && bar % 8 != 7) ||
              edge
          ? null
          : drawn;
      // (Low motion still draws, so the fills after it stay the same.)
      final ownPair = rolling ? pairFor(bar) : pairs[0];
      final rollPair = rolls && melody == KickMelody.low ? pairs[1] : ownPair;
      final barGain = inBreakdown(bar) ? 0.9 : 1.0;
      // Sustain a common tone over two bars when both support it. Work
      // relative to the original chord so the editor's pitch stays additive.
      final bass = a.stableBassPc(songBar, stable: .4);
      bool fits(int rise) =>
          inKey(chord + rise, songBar) &&
          !_bassRubs(rise, 0) &&
          (bass == null || !_bassRubs(a.key.root + chord + rise, bass));
      int interval(int pc) => tailOf(pc - a.key.root) - tailOf(chord);
      var anchor = 0, answer = 0;
      if (phrase && o.followChords && tune == null) {
        final top = a.barTopPcs[songBar].take(2);
        final peer = songBar + (bar.isEven ? 1 : -1);
        final shared =
            peer >= 0 &&
                peer < a.barTopPcs.length &&
                !splitBetween(math.min(peer, songBar), math.max(peer, songBar))
            ? a.barTopPcs[peer].take(2)
            : const <int>[];
        final loose = unsure(songBar);
        // A scale tone can still land a semitone from the lead or form
        // a tritone with the chord's third. Keep the supported root and
        // check substitutions against the sounding notes, not just the key.
        bool safe(int x) =>
            fits(x) &&
            (!loose || x % 12 == 0 || x % 12 == 7) &&
            (x == 0 ||
                !a.barTopPcs[songBar]
                    .take(3)
                    .any(
                      (pc) => const {
                        1,
                        6,
                        11,
                      }.contains((a.key.root + chord + x - pc) % 12),
                    ));
        // On a borrowed chord try its in-key fifth before falling back to
        // the planner's safe note. Never force a scale tone against the bass.
        // A bass that clearly holds the chord's root keeps the kicks on it
        // (the replies still move): a kick is the bass line.
        final onRoot = bass != null && bass == (a.key.root + chord) % 12;
        anchor = [
          if (onRoot) 0,
          ...top.where(shared.contains).map(interval),
          0,
          ...top.map(interval),
          interval(a.key.root + chord + 7),
          interval(a.key.root + chord + 5),
        ].firstWhere(safe, orElse: () => 0);
        answer =
            [
              ...top.map(interval),
              for (final d in [7, 5, 4, 3]) interval(a.key.root + chord + d),
            ].firstWhere(
              (x) => x != anchor && safe(x) && !_bassRubs(x, anchor),
              orElse: () => anchor,
            );
      }
      for (final p in pos) {
        final t = beatTime(barBeat + p * 4);
        if (t >= sec.end - kb * 0.5 || t >= a.duration) continue;
        // Riff notes kept in the song's key (a fourth over some chords
        // would fall outside it).
        final riffStep = riff == null
            ? 0
            : keyRise(
                chord,
                riff[(bar * perBar + (p * perBar + 1e-6).floor()) % 4],
                bar: barOfBeat(barBeat.toDouble()),
              );
        final fake = mutedEnd != null && t < mutedEnd - 1e-6;
        // Rolling: the 16th inside the kick beat sets accent and note.
        final s16 = ((p * perBar) % 1 * 4).round() % 4;
        final onGrid =
            ((p * 4 * perBar) - (p * 4 * perBar).round()).abs() < 1e-6;
        final rollNote = rolls && onGrid && !extraRise.containsKey(p);
        // The groove cell over this 16th: a kick of the cell is a whole
        // kick; one off the kick beat plays a little softer.
        final j = cells == null ? 0 : (p * m + 1e-9).floor().clamp(0, m - 1);
        final cell = cells?[j];
        final inCell =
            cell != null && cell.contains(((p * m - j) * 16).round());
        final offCell = inCell && ((p * m - j) * 16).round() % 4 != 0;
        // Inside a running roll (the 16th before plays too), between the
        // beats (or off the groove's kicks): the kick's dark tone without
        // its click, not ducking. A hit after a gap keeps its whole kick.
        final prev = p - 1 / (4 * perBar);
        final between =
            rolls &&
            onGrid &&
            (cell == null ? s16 != 0 : !inCell) &&
            pos.any((q) => (q - prev).abs() < 1e-9);
        var rise =
            (extraRise[p] == null
                ? null
                : keyRise(
                    chord,
                    extraRise[p]!,
                    bar: barOfBeat(barBeat.toDouble()),
                  )) ??
            (rollNote
                ? (rollPair[s16 < 2 ? 0 : 1] == third
                      ? thirdOver(chord, bar: barOfBeat(barBeat.toDouble()))
                      : keyRise(
                          chord,
                          rollPair[s16 < 2 ? 0 : 1],
                          bar: barOfBeat(barBeat.toDouble()),
                        ))
                : riffStep);
        if (unsure(barOfBeat(barBeat.toDouble()))) {
          rise = plainRise(chord, rise);
        }
        if (steadyNote && rise % 12 != 0) rise = 0;
        if (sounds != null && rise != 0) {
          // (A flavor plays the step it is given and folds nothing back: a
          // line that leaves the octave of the bass would leave no bass.)
          final tail = tailOf(chord);
          while (tail + rise > 19 && rise > 0) {
            rise -= 12;
          }
          while (tail + rise < 2 && rise < 0) {
            rise += 12;
          }
        }
        final touch = touches[p];
        final beat = p * perBar;
        final slot = (beat + 1e-6).floor() % 4;
        final onBeat = (beat - beat.round()).abs() < 1e-6;
        final accent = onBeat && slot == 0;
        final pickup = touch == _Touch.pickup;
        final light = o.variation == Variation.subtle;
        if (phrase && tune != null && !rolls) {
          rise = 0;
        } else if (phrase && o.followChords && !rolls && o.djMode) {
          // DJ mode: the kicks answer only at the end of a phrase's halves,
          // one kick on the fourth beat of its fourth bar, up to two on
          // that of its eighth; the rest of the phrase stays on the chord.
          final at = bar % 8;
          final reply =
              !edge &&
              (pickup || touch == null) &&
              ((at == 3 && (p - .75).abs() < 1e-6) || (at == 7 && p >= .75));
          rise = reply ? answer : anchor;
        } else if (phrase && o.followChords && !rolls) {
          final reply =
              pickup ||
              (touch == null &&
                  !accent &&
                  (light
                      ? bar % 4 == 3 && p >= .75
                      : slot ==
                            (bar + (beat ~/ 4) + (phraseSeed >> 12)) % 3 + 1));
          rise = reply ? answer : anchor;
        }
        final beforeTouch = touches.keys.any(
          (q) => ((q - p) * perBar - .5).abs() < 1e-6,
        );
        final articulation = !phrase
            ? 1.0
            : switch (touch) {
                _Touch.pickup => .65,
                _Touch.doubleKick => .86,
                _Touch.chop => .71,
                null =>
                  accent
                      ? 1.04
                      : light || rolling
                      ? .98
                      : slot.isOdd
                      ? .86
                      : .96,
              };
        final cap = touch != null || beforeTouch
            ? kb * (touch == _Touch.chop ? .30 : .39)
            : phrase &&
                  !rolls &&
                  !latin &&
                  !light &&
                  o.pattern == KickPattern.straight
            ? math.max(
                kNoteRing,
                kb *
                    (accent
                        ? .95
                        : slot.isOdd
                        ? .71
                        : .84),
              )
            : 0.0;
        // The program's ghost 16ths barely move the song.
        final ghost = lk != null && (lk.gain[p] ?? 1) < 0.5;
        // A swell's kicks: the kick's dark, settled tone, not ducking.
        final swelling = lk != null && lk.swell.contains(p);
        final gateTo = lk?.gateTo[p];
        final hit = KickHit(
          t,
          (extraGain[p] ??
                  (offCell
                      ? 0.92
                      : inCell
                      ? 1.0
                      : rolls && onGrid
                      ? rollGains[s16]
                      : barGain)) *
              level *
              (fake ? 0.8 : 1.0) *
              articulation,
          cap,
          (swelling
                  ? 0.0
                  : pickup
                  ? .5
                  : touch != null
                  ? .78
                  : ghost
                  ? 0.25
                  : 1.0) *
              (!rolls
                  ? (offCell
                        ? o.sidechain * 0.8
                        // (The doubles and runs leave the song's voice alone:
                        // it breathes with the beat, not with each of them.)
                        : driving && !onBeat
                        ? o.sidechain * 0.6
                        : o.sidechain)
                  : (between ? 0 : o.sidechain * 0.6)),
          bank: mapBank(bank),
          step: chord,
          rise: rise,
          hp: fake ? 180 : 0,
          lp: pickup
              ? (o.tone.lowPassHz > 0
                    ? math.min(o.tone.lowPassHz, 3600.0)
                    : 3600.0)
              : swelling
              ? kSwellLp
              : between
              ? (o.tone.lowPassHz > 0
                    ? math.min(o.tone.lowPassHz, rollLp)
                    : rollLp)
              : o.tone.lowPassHz,
          skip: swelling
              ? kSwellSkip
              : between
              ? rollSkip
              : 0,
          // Every kick of a Latin chops part is gated (see [KickHit.gate]):
          // its own gate, else as long as any kick may ring. A rolling
          // line's own 16ths keep their legato choke (right at the next
          // hit, 4 ms): gated early, the bass line would stutter. A
          // staccato chop stops right where its own hole starts, on the
          // song's beats (see [LatinKicks.gateTo]).
          gate: !latin
              ? 0
              : gateTo != null
              ? beatTime(barBeat + 4 * gateTo) - t
              : lk?.gate[p] ?? kMaxRing,
          gateFade: cap > 0
              ? .018
              : !latin || (rolls && !(lk?.gain.containsKey(p) ?? false))
              ? kChokeFade
              : lk != null && lk.hard.contains(p)
              ? kHardGateFade
              : kEarlyGateFade,
        );
        hits.add(hit);
        if (lk != null && lk.gain.containsKey(p)) latinExtras.add(hit);
      }
      liftFigure(hits, figureFrom, keep: latinExtras);
    }
    if (latin) {
      // Never two kicks closer than [kMinKickGap] (a 32nd at a fast kick
      // tempo, a pickup against the next downbeat): the program's own kick
      // gives way to the groove's, else the later one is left out.
      final part = hits.sublist(loopStart)..sort((x, y) => x.t.compareTo(y.t));
      final kept = <KickHit>[];
      for (final h in part) {
        var take = true;
        while (kept.isNotEmpty && h.t - kept.last.t < kMinKickGap - 1e-9) {
          if (latinExtras.contains(kept.last) && !latinExtras.contains(h)) {
            kept.removeLast();
          } else {
            take = false;
            break;
          }
        }
        if (take) kept.add(h);
      }
      hits
        ..removeRange(loopStart, hits.length)
        ..addAll(kept);
    }
  }
  // Where each part's kicks start: its first hit (the build into it, if
  // any), else its start.
  final partFrom = [
    for (var si = 0; si < sections.length; si++)
      [
        sections[si].start,
        for (
          var h = partHits[si];
          h < (si + 1 < sections.length ? partHits[si + 1] : hits.length);
          h++
        )
          hits[h].t,
      ].reduce(math.min),
  ];
  // A flavor's bar that runs right into another part: its last kick gives way
  // to the first one there, where the two would be nearly one.
  for (var si = 0; si + 1 < sections.length; si++) {
    if (!runs[si].o.ownGroove) continue;
    final next = sections[si + 1].start;
    if (!hits.any((h) => (h.t - next).abs() < 1e-3)) continue;
    hits.removeWhere(
      (h) => h.t < next - 1e-3 && h.t > next - kMinKickGap + 1e-6,
    );
  }
  // The long low note that opens the break after a drop, in the styles that
  // have one.
  final rests = <Section>[];
  for (var si = 0; si + 1 < sections.length; si++) {
    final own = runs[si].kick, drop = own?.breakDrop;
    final at = sections[si].end;
    if (own == null ||
        drop == null ||
        runs[si].edge ||
        !structured ||
        sections[si + 1].start - at < 3.5 * barSec) {
      continue;
    }
    // It opens a real break: the kicks that lead into the next drop wait for
    // four bars, or for half of a shorter break.
    final len = (sections[si + 1].start - at) / barSec;
    final wait = own.breakBeats.isEmpty || len < own.breakShort + 0.5
        ? own.breakFree
        : math.max(own.breakFree, (len / 4).round());
    final free = math.min(wait, (len / 2).round()) * barSec;
    hits.removeWhere((h) => h.t > at - 1e-3 && h.t < at + free - 0.02);
    rests.add(Section(at, at + free));
    hits.add(
      KickHit(
        at,
        runs[si].level,
        kBreakDropSec,
        runs[si].o.sidechain * 0.6,
        bank: (ownStart[own.voice] ?? 0) + own.bankOf(drop, 0),
        step: chordStep(barOfBeat(beatIndex(at).toDouble())),
      ),
    );
  }
  // Stops: the kicks drop out for a beat or two (the song plays on) at
  // phrase ends inside the drops (every 8 or 16 bars, 4 or 8 with "Lots";
  // the longer stop on 16-bar boundaries) and at the end of each drop,
  // before the break.
  bool overlaps(Section p) =>
      pauses.any((q) => p.start < q.end && q.start < p.end);
  void addPause(Pause p) {
    if (p.end - p.start > 0.02 && !overlaps(p)) pauses.add(p);
  }

  // Per section, the inner stops / chops the grid places (the planner's
  // own, whatever the script plays).
  final gridStops = List.filled(sections.length, 0);
  if (o.pauses != Pauses.off) {
    final every = stopEvery;
    for (var si = 0; si < sections.length; si++) {
      final sec = sections[si];
      final kS = runs[si].k;
      final kbS = a.beatSec / kS;
      final b0 = beatIndex(sec.start);
      final ps = takeScript.part(si);
      final ownPhrase = phraseLenOf(runs[si].o);
      final phraseLen = ps.phraseLen ?? ownPhrase;
      final scriptStops = ps.stops;
      // A Latin chops part chops its own bars: no inner stops or holes
      // (its drop end stays).
      final latin = runs[si].o.fills == Fills.phrase;
      // A hole: the kicks leave on beat 2 and come back on beat 4 while
      // the song plays on (on the kick beats nearest inside).
      Pause hole(int barBeat) => Pause(
        beatTime(barBeat + kS.ceil() / kS),
        beatTime(barBeat + (3 * kS).floor() / kS),
        cutMusic: false,
      );
      // The kicks out for the last [songBeats] of the bar (from a kick
      // beat), the song playing on.
      Pause tail(int barBeat, double songBeats, {bool music = false}) => Pause(
        beatTime(barBeat + 4.0 - kickBeats(songBeats, kS)),
        beatTime(barBeat + 4.0),
        cutMusic: music,
      );
      // DJ mode's mixable bars have none (but for the ones the user asked
      // for).
      bool edgeBar(int bar) =>
          dj != null &&
          runs[si].edit.stopCount == null &&
          dj.edge(4 * runs[si].first + bar);
      // (The rhythms of a flavor have stops of their own. More only where
      // the user asks for them.)
      final flavored = runs[si].o.ownGroove && runs[si].edit.stopCount == null;
      if (flavored) {
        for (final x in flavorStops) {
          if (x.part != si) continue;
          gridStops[si]++;
          addPause(x.stop);
        }
      }
      var bars = 0; // inner bars (all but the last)
      for (var r = 0; ; r++) {
        final barBeat = b0 + r * 4;
        if (beatTime(barBeat.toDouble()) >= sec.end - kbS * 0.5) break;
        if (beatTime(barBeat + 4.0) >= sec.end - kbS * 0.5) break; // last bar
        bars = r + 1;
        if (latin || flavored || edgeBar(r)) continue;
        if (chops) {
          if ((r + 1) % 8 != 0) continue;
          gridStops[si]++;
          if (scriptStops == null) addPause(hole(barBeat));
          continue;
        }
        if (gridStop(r, stopEvery: every, phraseLen: ownPhrase, chops: chops)) {
          gridStops[si]++;
        }
        if (scriptStops != null ||
            !gridStop(
              r,
              stopEvery: every,
              phraseLen: phraseLen,
              chops: chops,
            )) {
          continue;
        }
        final len = (r + 1) % 16 == 0 ? stopBeats : 1;
        addPause(tail(barBeat, len.toDouble()));
      }
      // The script's stops and chops, at its bars.
      if (scriptStops != null && !latin && !flavored) {
        final perBar = (4 * kS).round();
        for (final r in scriptStops.keys.toList()..sort()) {
          if (r < 0 || r >= bars || edgeBar(r)) continue;
          final barBeat = b0 + r * 4;
          switch (scriptStops[r]!) {
            case StopKind.beat:
              addPause(tail(barBeat, 1));
            case StopKind.twoBeats:
              addPause(tail(barBeat, stopBeats.toDouble()));
            case StopKind.halfBar:
              addPause(tail(barBeat, 2));
            case StopKind.bar:
              addPause(tail(barBeat, 4));
            case StopKind.breath:
              // Kicks and music out for the end of the bar, at most 0.6 s
              // (from a kick beat).
              addPause(
                tail(barBeat, math.min(1.0, 0.6 / a.beatSec), music: true),
              );
            case StopKind.hole:
              addPause(hole(barBeat));
            case StopKind.stutter:
              if (perBar < 8) {
                addPause(hole(barBeat));
                break;
              }
              // The kicks out for the second half of beats 2 and 4.
              addPause(
                Pause(
                  beatTime(barBeat + 2.0 - kickBeats(0.5, kS)),
                  beatTime(barBeat + 2.0),
                  cutMusic: false,
                ),
              );
              addPause(tail(barBeat, 0.5));
          }
        }
      }
      // A bass-cut end needs the part's whole last bar, and gives way to
      // a stop the user set there (as the other ends do).
      final endBar = beatIndex(sec.end) - 4;
      final bassCutEnd =
          ps.end == DropEnd.bassCut &&
          beatTime(endBar.toDouble()) >= sec.start - 1e-3 &&
          (e?.stopAt(blockAt(starts, sec.end - 0.05)) ?? PartStop.auto) ==
              PartStop.auto;
      if (sec.end < a.duration - 0.5 && bassCutEnd) {
        // One short kick on the last bar's 1, then the kicks out and the
        // song's bass cut for 2.5 beats, then the song with its own bass
        // from the bar's 12th 16th on (as in the break after it).
        final last = endBar;
        final stop = Pause(beatTime(last + 0.25), sec.end, cutMusic: false);
        if (!overlaps(stop)) {
          addPause(stop);
          cutBass(last + 0.25, last + 2.75, kBassCutHz);
          // (Past the end of the part's high-pass ramp, so the bass never
          // dips out again between the two; never into the next part's.)
          final next = si + 1 < sections.length
              ? sections[si + 1].start - a.beatSec
              : double.infinity;
          ownBass.add(
            Section(
              beatTime(last + 2.75),
              math.min(sec.end + 0.5 * a.beatSec + 0.02, next),
            ),
          );
        }
      } else if (sec.end < a.duration - 0.5 &&
          ps.end != DropEnd.ring &&
          // (Not where DJ mode's intro ends: no song plays there to echo.)
          !(dj != null &&
              dj.intro > 0 &&
              4 * blockAt(starts, sec.end + 1e-3) == dj.intro)) {
        // The kicks stop at the drop's end and the song plays on. Only a
        // stop right before the song lifts silences it too (the music
        // would only get louder under a kicks-only stop): a gap that leads
        // into something, with an echo of the drop ringing out in it (see
        // [gapTails]). A drop that ends into a quieter part never stops
        // the song: a silence there leads nowhere. (A Latin chops part
        // never cuts its song: that is a dropout.) The script may ask for
        // no end pause at all (ring); only the editor's Full silence cuts
        // the song anywhere.
        final j = blockAt(starts, sec.end + 1e-3);
        final lifts =
            j >= 1 &&
            j < n &&
            (blockStart(j) - sec.end).abs() < 0.05 &&
            // (Not into DJ mode's outro: the song plays on through it.)
            !((edgeLine(j) || seam(j)) && on[j]) &&
            blockDb[j] - blockDb[j - 1] >= 3;
        final stop = Pause(
          beatTime(beatIndex(sec.end) - kickBeats(stopBeats.toDouble(), kS)),
          sec.end,
          cutMusic: !latin && lifts,
        );
        // (A flavor's fill is an ending of its own: it plays to its last
        // hit, and the stop would leave the half of it.)
        final filled =
            endFills.contains(si) &&
            !stop.cutMusic &&
            (e?.stopAt(blockAt(starts, sec.end - 0.05)) ?? PartStop.auto) ==
                PartStop.auto &&
            hits.any((h) => h.t > stop.start - 1e-3 && h.t < sec.end - 1e-3);
        if (stop.cutMusic && runs[si].kick != null) {
          // (Where a flavor's kicks have stopped before that, theirs ends
          // where this one starts.)
          for (var i = pauses.length - 1; i >= 0; i--) {
            final p = pauses[i];
            if (p.cutMusic || p.end <= stop.start || p.start >= stop.end) {
              continue;
            }
            pauses.removeAt(i);
            if (p.start < stop.start - 0.02) {
              pauses.add(Pause(p.start, stop.start, cutMusic: false));
            }
          }
        }
        // (Nor where the kicks play right up to their break.)
        final out =
            (runs[si].kick?.playsOut ?? false) &&
            !stop.cutMusic &&
            (e?.stopAt(blockAt(starts, sec.end - 0.05)) ?? PartStop.auto) ==
                PartStop.auto;
        if (!filled && !out) addPause(stop);
      }
    }
  }
  // The user's stops (at the end of a block) replace the automatic ones
  // there, even with Pauses off.
  if (e != null) {
    for (final MapEntry(key: i, value: be) in e.parts.entries) {
      if (be.stop == PartStop.auto || i >= n || gapBlocks.contains(i)) {
        continue;
      }
      final s0 = blockStart(i), end = blockEnd(i);
      pauses.removeWhere(
        (p) => p.cutKicks && p.end > s0 + 0.01 && p.end <= end + 0.01,
      );
      if (be.stop == PartStop.none || end >= a.duration - 0.5) continue;
      // On the kick grid of the part the stop ends (the main one in a
      // break).
      var kS = kpb;
      for (var si = 0; si < sections.length; si++) {
        final s = sections[si];
        if (end - 1e-3 >= s.start && end - 1e-3 < s.end) kS = runs[si].k;
      }
      addPause(
        Pause(
          beatTime(beatIndex(end) - kickBeats(stopBeats.toDouble(), kS)),
          end,
          cutMusic: be.stop == PartStop.silence,
        ),
      );
    }
  }
  // A long kick of a rhythm is struck again where a stop in it ends. (Not
  // where the rhythm itself makes room for the song.)
  final ofRhythm = {for (final x in flavorStops) (x.stop.start, x.stop.end)};
  for (final p in [...pauses]..sort((x, y) => x.start.compareTo(y.start))) {
    if (!p.cutKicks || ofRhythm.contains((p.start, p.end))) continue;
    for (final h in [...hits]) {
      final rest = restOfHold(h, p.end);
      if (rest == null || h.t + h.hold!.len <= p.start + 1e-3) continue;
      if (hits.any((x) => x.t > h.t + 1e-6 && x.t < p.end + kMinKickGap)) {
        continue;
      }
      // (Right after it, so the last hit stays the last one.)
      hits.insert(hits.indexOf(h) + 1, rest);
    }
  }
  // Endings keep their own last moments.
  bool beforeEnd(Section p) => switch (lastKick ? Ending.lastKick : o.ending) {
    Ending.lastKick => endTime == null || p.end <= endTime - 0.05,
    Ending.tapeStop =>
      endTime == null || p.end <= endTime - math.min(2.0, 4 * kb) - 0.05,
    Ending.fade =>
      p.start < a.duration - math.min(barSec * fadeBars, a.duration * 0.3),
    Ending.natural => true,
  };
  pauses
    ..retainWhere(beforeEnd)
    ..sort((x, y) => x.start.compareTo(y.start));
  if (endTime != null) {
    filters.retainWhere((f) => f.start < endTime!);
    levels.retainWhere((l) => l.start < endTime!);
  }

  if (endTime != null) {
    final cut = endTime;
    hits.removeWhere((h) => h.t >= cut - 0.005);
    if (lastKick) {
      // One last kick on the song's home note, ringing out: the one the
      // edit ends on, not a hit that opened a break.
      bool opens(KickHit h) =>
          flavors[h.bank] != null &&
          ownKicks.values.any((k) => k.breakDrop == flavors[h.bank]);
      var bank = hits.where((h) => !opens(h)).lastOrNull?.bank ?? 0;
      if (flavors[bank] case final DesignFlavor f when !f.single) {
        // (A collection has a kick for it.)
        final own = packs[f.id]!;
        bank = ownStart[own.voice]! + own.bankOf(f, KickJob.last.index);
      }
      // The tone of the last whole kick (not a rolling 16th's darker one).
      final whole = hits.lastWhere(
        (h) => h.skip == 0 && !opens(h),
        orElse: () => hits.isEmpty
            ? KickHit(0, 0, 0, 0, lp: o.tone.lowPassHz)
            : hits.last,
      );
      final lp = whole.lp;
      hits.add(KickHit(cut, 1.0, 0, o.sidechain, bank: bank, lp: lp));
    }
  }
  // Long kicks, in place of some parts' own (the stops, fills and endings
  // above stay as they are).
  final flavorBars = o.melody == KickMelody.remix
      ? o.remixFlavor.longBars
      : null;
  final figures = <Section>[]; // where kicks play in figures
  final longKicks = planLongKicks(
    hits,
    [
      for (var si = 0; si < sections.length; si++)
        () {
          final run = runs[si];
          final po = run.o;
          final b0 = beatIndex(sections[si].start);
          final bars = scriptParts[si].bars;
          // DJ mode's mixable bars.
          final edge = {
            for (var bar = 0; bar < bars; bar++)
              if (run.edge || (dj != null && dj.edge(4 * run.first + bar))) bar,
          };
          // (In DJ mode's mixable bars too: they keep their own kicks, see
          // [LongPart.edge].)
          final sings = po.style == kHighStyle;
          // The bars a stop, a kick-free span or the ending is in.
          final shut = {
            for (var bar = 0; bar < bars; bar++)
              if (() {
                final t0 = beatTime(b0 + 4.0 * bar),
                    t1 = beatTime(b0 + 4.0 * bar + 4);
                return pauses.any(
                      (p) => p.start < t1 - 1e-3 && p.end > t0 + 1e-3,
                    ) ||
                    // A chop bar's kick-free spans (the Latin chops).
                    kickFree.any(
                      (p) => p.start < t1 - 1e-3 && p.end > t0 + 1e-3,
                    ) ||
                    // The last bars of a tape stop or a fade-out.
                    (endTime != null && t1 > endTime - 1e-3) ||
                    (o.ending == Ending.tapeStop &&
                        endTime != null &&
                        t1 > endTime - 2.0) ||
                    (o.ending == Ending.fade &&
                        t1 >
                            a.duration -
                                math.min(barSec * fadeBars, a.duration * 0.3));
              }())
                bar,
          };
          final mode =
              // (A part of the high zaag is made of them in any mix.)
              (sings && o.longKicks != LongKicks.off
                  ? LongKicks.always
                  : null) ??
              // ("Always" of a style made of long kicks is its own: the
              // styles mixed into it keep theirs.)
              (o.kickKind == KickKind.long && po.kickKind != KickKind.long
                  ? (po.longKicks == LongKicks.always
                        ? LongKicks.auto
                        : po.longKicks)
                  : o.longKicks);
          // (A remix flavour is made of long kicks: the Long kicks choice
          // doesn't switch it off.)
          final flavor = flavorBars != null ? LongKicks.always : null;
          // The editor's own pick (Auto of a part of the high zaag: as that
          // style has them, whatever the take draws).
          final own = sings && run.edit.longKicks == LongKicks.auto
              ? LongKicks.always
              : run.edit.longKicks;
          // (No high notes over metal that rings at one pitch of its own,
          // unless the user asks for them.)
          final plainHolds =
              mainO.highZaag == HighZaag.off ||
              mainO.highZaag == HighZaag.auto &&
                  (partFlavors[si]?.rings ?? false);
          return LongPart(
            b0: b0,
            bars: bars,
            k: run.k,
            level: run.level,
            o: (
              // (The style's own: a mixable intro plays it plain, and the
              // take draws its long kicks by its first part.)
              group: styleGroupOf(o, run.own),
              dembow:
                  run.own.pattern == KickPattern.dembow ||
                  run.own.pattern == KickPattern.bounce,
              sidechain: po.sidechain,
              lp: po.tone.lowPassHz,
              whole: po.kickKind == KickKind.long,
            ),
            // (The tekk kick is its own bass note: long ones only where the
            // user asks for them, or for high notes, which are in them.)
            mode:
                flavor == null &&
                    o.melody != KickMelody.low &&
                    mainO.leadsWithKick(po) &&
                    plainHolds &&
                    (own ?? mode) == LongKicks.auto
                ? LongKicks.off
                : flavor ?? own ?? mode,
            planned: flavor ?? mode,
            first: a.diceOf(run.first),
            reroll: run.edit.reroll,
            keep: {
              ...keepBars[si],
              ...shut,
              // (A style made of long kicks holds them there too, and so
              // does a part the user asked them for.)
              if (po.kickKind != KickKind.long &&
                  run.edit.longKicks != LongKicks.always)
                ...edge,
            },
            ends: {
              for (final bar in {
                ...endBars[si],
                // (With fills every four bars there is one in each of them: the
                // high zaag of this kick then stands in for one of them.)
                if (run.kick?.voice == kFrenchStyle)
                  for (var bar = 11; bar < bars; bar += 16)
                    if (!edge.contains(bar)) bar,
              })
                if (!shut.contains(bar) &&
                    // (A breath fill mutes the song.)
                    !mutes.any(
                      (m) =>
                          m.start < beatTime(b0 + 4.0 * bar + 4) - 1e-3 &&
                          m.end > beatTime(b0 + 4.0 * bar) + 1e-3,
                    ))
                  bar,
            },
            edge: edge,
            high: run.edge || plainHolds
                ? HighZaag.off
                : mainO.highNotesFor(po),
            // (The runs of a four-bar groove are its chops, unless there
            // should be many.)
            chops:
                run.edge ||
                    po.pattern.fourBars && mainO.kickChops != KickChops.lots
                ? KickChops.off
                : mainO.kickChops,
            answers: mainO.phrasesIn(run.o) ? const [(6, 8)] : kAnswerBars,
            sings: sings,
            accents:
                mainO.leadsWithKick(po) &&
                mainO.highZaag == HighZaag.auto &&
                flavor == null &&
                !plainHolds &&
                o.melody != KickMelody.low &&
                (run.edit.longKicks ?? o.longKicks) == LongKicks.auto,
          );
        }(),
    ],
    // (Randomize does nothing without a structure.)
    dice: structured ? dice : StructureDice.off,
    // Always, with Randomize off: the same on every take of a song.
    fallback: StructureDice(Randomize.some, runSeed(songSeed(a), 0x10C6, 0)),
    beatSec: a.beatSec,
    beatTime: beatTime,
    barOfBeat: barOfBeat,
    chordAt: chordStep,
    low: o.melody == KickMelody.low || flavorBars != null,
    lowBars: flavorBars,
    song: FigureSong(
      fit: (bar, step) => kickFit(a, bar, ((a.key.root + step) % 12 + 12) % 12),
      inKey: (bar, step) => inKey(step, bar),
      hz: (step) => 32.7032 * math.pow(2, tailOf(step) / 12),
      over: (step) => tailOf(0) - tailOf(step) > 6.5 && tailOf(step) <= 5.5,
    ),
    figures: figures,
  );
  // (At the Latin tempo they ring for longer, and hit softer than the style's
  // own: as hard as that one.)
  if (plain < banks) {
    for (final (i, h) in hits.indexed) {
      if (h.bank >= plain && h.bank < banks && h.hold == null) {
        hits[i] = h._copy(gain: h.gain * kFreshGain);
      }
    }
  }
  // The drop moves and the step-up of v3.6 (with both off, nothing).
  if (structured &&
      (mainO.dropMoves != DropMoves.off || mainO.stepUp != StepUp.off)) {
    applyDropMoves(
      moves: mainO.dropMoves,
      stepUp: mainO.stepUp,
      style: arrangeStyle(mainO.style),
      hits: hits,
      pauses: pauses,
      filters: filters,
      sections: sections,
      drops: songDrops,
      beatTime: beatTime,
      beatIndex: beatIndex,
      songEnd: endTime ?? a.duration,
      edge: dj == null ? null : (pos) => dj.edge(barOfBeat(pos)),
      seed: baseSeed,
      minor: a.key.minor,
      chordAt: (t) => chordStep(barOfBeat(beatIndex(t).toDouble())),
      builds: builds,
      fit: mainO.landing == Landing.home
          ? (step, t) => kickFit(
              a,
              barOfBeat(beatIndex(t).toDouble()),
              ((a.key.root + step) % 12 + 12) % 12,
            )
          : null,
      figures: figures,
      // (A rhythm with long kicks of its own keeps them as it has them.)
      driving: [
        for (final r in runs)
          r.o.pattern.fourBars || r.o.ownGroove && (r.kick?.longHolds ?? false),
      ],
      through: through,
      rests: [
        ...rests,
        if (roles != null)
          for (var si = 1; si < sections.length; si++)
            Section(
              sections[si - 1].end,
              beatTime(buildFrom(beatIndex(sections[si].start)).toDouble()),
            ),
      ],
      short: (h) => flavors[h.bank]?.len.longHolds ?? false ? h.shortOn(kb) : h,
    );
  }
  // The rest of a break, up to the kicks that lead out of it: the same ones,
  // at half their speed.
  final breakCrashes = <int, List<double>>{};
  for (var si = 0; si + 1 < sections.length; si++) {
    final own = runs[si].kick,
        free = rests.where((x) => x.start == sections[si].end).firstOrNull;
    if (own == null || own.breakBeats.isEmpty || free == null) continue;
    final from = roles == null
        ? beatIndex(free.end)
        : math.max(
            beatIndex(free.end),
            buildFrom(beatIndex(sections[si + 1].start)),
          );
    final till = hits
        .where((h) => h.t > free.end - 0.02)
        .fold(sections[si + 1].start, (t, h) => math.min(t, h.t));
    final like = hits.where((h) => h.t >= till - 1e-3).firstOrNull;
    final flavor = like == null ? null : flavors[like.bank];
    // (With no more than a pickup in front of the next drop, as with the
    // builds and the drop moves off, the break stays without.)
    if (like == null ||
        till > sections[si + 1].start - 1.5 * barSec ||
        flavor == null ||
        !own.flavors.contains(flavor)) {
      continue;
    }
    // (Not far in front of a drop: a long break is the song's.)
    final early = sections[si + 1].start - (own.breakMost + 0.5) * barSec;
    for (var bar = 0; beatTime(from + 4.0 * bar) < till - 0.02; bar++) {
      if (beatTime(from + 4.0 * bar) < early) continue;
      final note = chordStep(barOfBeat(from + 4.0 * bar));
      // (The kit answers them.)
      final answer = beatTime(from + 4.0 * bar + 2);
      if (answer < till - 0.5 * kb) (breakCrashes[si + 1] ??= []).add(answer);
      for (final x in own.breakBeats[bar % own.breakBeats.length]) {
        final t = beatTime(from + 4 * bar + x);
        if (t >= till - 0.5 * kb) continue;
        hits.add(
          KickHit(
            t,
            kBreakKickGain * runs[si].level,
            0,
            runs[si].o.sidechain * 0.5,
            bank: like.bank,
            step: note,
            lp: like.lp,
          ),
        );
      }
    }
    hits.sort((x, y) => x.t.compareTo(y.t));
  }
  // The landing.
  ({double t, int pc})? land;
  if (lands && o.ending != Ending.tapeStop) {
    land = applyLanding(
      a: a,
      hits: hits,
      pauses: pauses,
      section: sections.last,
      endTime: lastKick ? endTime : null,
      fadeFrom: o.ending == Ending.fade
          ? a.duration - math.min(barSec * fadeBars, a.duration * 0.3)
          : null,
      kickBeats: kpb,
      sidechain: o.sidechain,
      chops: runs.last.o.fills == Fills.phrase,
      beatTime: beatTime,
      beatIndex: beatIndex,
      chordAt: (t) => chordStep(barOfBeat(beatIndex(t).toDouble())),
      longHolds: (h) => flavors[h.bank]?.len.longHolds ?? false,
    );
  }
  // The last kick of an edit that doesn't land rings as long as a landing's
  // in a style made of long kicks.
  if (land == null && lastKick && endTime != null && hits.isNotEmpty) {
    final cut = endTime;
    final i = hits.lastIndexWhere((h) => (h.t - cut).abs() < 1e-6);
    final ring = math.min(
      a.duration - cut - 0.02,
      barSec.clamp(kLandMinSec, kLandMaxSec),
    );
    if (i >= 0 &&
        hits[i].hold == null &&
        ring > 2 * kb &&
        (flavors[hits[i].bank]?.len.longHolds ?? false)) {
      hits[i] = hits[i]._copy(
        gateFade: kLandFade * ring,
        hold: KickHold(
          ring / a.beatSec,
          k: kpb.toDouble(),
          beatSec: a.beatSec,
          own: true,
        ),
      );
    }
  }
  // The parts that keep their style and its rhythm but play a kick of the
  // user's.
  for (final (si, run) in runs.indexed) {
    final own = packs[run.edit.flavor];
    if (own == null || si >= sections.length) continue;
    final sec = sections[si], f = own.flavors.first as DesignFlavor;
    final from = si == 0 ? 0.0 : sections[si - 1].end + 1e-3;
    // (With the last part goes the kick the edit ends on.)
    final to = si == sections.length - 1 ? double.infinity : sec.end - 1e-3;
    final mine = [
      for (final (i, h) in hits.indexed)
        if (h.t >= from && h.t < to) i,
    ];
    for (final i in mine) {
      final h = hits[i];
      final next = i + 1 < hits.length ? hits[i + 1].t : sec.end;
      final beats = h.hold?.beats ?? (next - h.t) / a.beatSec;
      final job = f.single
          ? KickJob.main
          : h.t < sec.start - 1e-3
          ? KickJob.fill
          : i == mine.last
          ? KickJob.last
          : beats * run.k < 0.7
          ? KickJob.quick
          : h.hold != null && beats * run.k >= 3
          ? KickJob.long
          : KickJob.main;
      final to = h.onBank(
        ownStart[own.voice]! + own.bankOf(f, job.index),
        null,
      );
      hits[i] = h.hold == null || h.hold!.own
          ? to
          : to.withHold(h.hold!.copyWith(own: true));
    }
  }
  // A kick that keeps its pitch climbs in no roll, falls in no dive and goes to
  // no other note before a drop. What the plan moved goes back to the note of
  // its bar, where only its low is. (From here on a shift is the user's.)
  bool keeps(int bank) => flavors[bank]?.keepsPitch ?? false;
  for (var h = 0; h < hits.length; h++) {
    final x = hits[h];
    if (!keeps(x.bank)) continue;
    hits[h] = x.shift == 0
        ? x.asItIs
        : x
              .withNote(step: chordStep(barOfBeat(beatIndex(x.t).toDouble())))
              .withShift(0)
              .asItIs;
  }
  // The user's changes to single kicks (deleted, added, moved, kept and
  // regenerated ones): last, so they land exactly where the user put them.
  var ke = e?.kicks;
  // The user's own kicks among them are where this plan has them. (One that
  // nobody has any more is a kick like those around it.)
  if (ke != null && ke.hits.values.any((x) => x.snap?.own != null)) {
    final usual = hits.isEmpty ? 0 : hits.first.bank;
    ke = ke.onNames(
      (name) => switch (packBanks[name]) {
        final i? => (i, name),
        null => (usual, null),
      },
    );
  }
  // The extra gallops and quick rows, and the gallop of a kick of the user's.
  final what = ExtraMoves(
    amount: o.extraGallops,
    favourite: o.extraFav,
    row: o.extraRow,
    mine: designs?.mode == DesignMode.gallop
        ? DesignRegistry.kick(designs!.ref)?.asMove ??
              switch (DesignRegistry.own(ownStyleName(designs.ref))) {
                final own? =>
                  (own.flavors.first as DesignFlavor).place(0).asMove,
                null => null,
              }
        : null,
    share: designs?.share ?? 0.5,
  );
  if (!what.isNothing && o.kickSourceUsed == KickSource.synth) {
    // Which kick of the app each bank is a tone of.
    final own = {...ownStart}..removeWhere((v, _) => packs.containsKey(v));
    SynthBank? bankAt(int bank) {
      for (final MapEntry(key: voice, value: from) in own.entries) {
        final all = SynthBank.of(ownOf(voice));
        if (bank >= from && bank < from + all.length) return all[bank - from];
      }
      if (packNames.containsKey(bank)) return null;
      if (bankNames.isNotEmpty) {
        return bank < bankNames.length
            ? SynthBank.named(bankNames[bank])
            : null;
      }
      // (The one kick of the main style, in its tones.)
      return mainOwn == null && bank < banks
          ? synthBankFor(o.style, o.latinVoice, bank)
          : null;
    }

    final count = [
      banks,
      nextBank,
      bankNames.length,
      for (final h in hits) h.bank + 1,
    ].reduce(math.max);
    final bases = {
      for (var i = 0; i < count; i++)
        if (bankAt(i) case final b?) i: ?baseOfBank(b),
    };
    final ofBase = {
      for (final x in bases.entries.toList().reversed) x.value: x.key,
    };
    var drop = 0;
    // The last kick beats of all, and where the song fades: what lands there
    // would only take the last hits away.
    final endsAt = sections.isEmpty ? a.duration : sections.last.end;
    final tail = Section(
      math.min(
        endsAt - 4 * a.beatSec / (runs.isEmpty ? 1 : runs.last.k),
        o.ending == Ending.fade
            ? a.duration - math.min(barSec * fadeBars, a.duration * 0.3)
            : double.infinity,
      ),
      math.max(endsAt, a.duration) + 1,
    );
    final parts = [
      for (final (si, r) in runs.indexed)
        if (si < sections.length)
          () {
            final from = beatIndex(sections[si].start);
            final none =
                r.edge ||
                sections[si].start == outroDrop ||
                si > 0 && !songDrops.contains(sections[si].start);
            return ExtraPart(
              index: si,
              drop: none ? null : drop++,
              style: r.o.style,
              from: from.toDouble(),
              beats: (beatIndex(sections[si].end) - from) * r.k,
              perBeat: r.k,
              holdsKick:
                  holdSound(o.kickSourceUsed, o.longSound) == LongSound.kick ||
                  (r.kick?.longHolds ?? false),
              mayHold: (r.edit.longKicks ?? o.longKicks) != LongKicks.off,
            );
          }(),
    ];
    List<KickHit> lay(List<double> changed) => layExtraMoves(
      hits,
      driven: o.longKrach == LongKrach.driven,
      what: what,
      noGap: a.closer,
      parts: parts,
      baseOf: (bank) => bases[bank],
      bankOf: (base) => ofBase[base],
      beatTime: beatTime,
      keepOut: [
        ...pauses,
        ...builds,
        ...sweeps,
        ...pickupSpans,
        ...rests,
        ...teases,
        ...breakdowns,
        ...kickFree,
        for (final x in openers) Section(x.start, x.end),
        tail,
        if (dj != null)
          for (var bar = 0; bar < a.bars; bar++)
            if (dj.edge(bar))
              Section(
                beatTime(a.downbeat + 4.0 * bar),
                beatTime(a.downbeat + 4.0 * bar + 4),
              ),
        for (final pos in changed)
          Section(
            kickTimeOf(a, pos) - 0.01,
            kickTimeOf(a, pos) + a.beatSec / 4,
          ),
        if (ke != null)
          for (final bar in {...ke.owned, ...ke.played})
            Section(kickTimeOf(a, 4.0 * bar), kickTimeOf(a, 4.0 * bar + 4)),
      ],
      noRows: figures,
      mutes: mutes,
      seed: baseSeed,
    );
    var laid = lay(const []);
    // A change to a single kick was made on the kicks as they are here, with
    // the extras in them, and they stay where they are whatever is changed. One
    // from before there were any (its kick is gone now, or is a long one) keeps
    // them away from its place.
    if (ke != null && !identical(laid, hits)) {
      Map<int, KickHit> at(List<KickHit> l) => {
        for (final h in l) tickOf(kickPosOf(a, h.t)): h,
      };
      final before = at(hits), now = at(laid);
      final old = [
        for (final x in ke.hits.values)
          if ((x.snap != null || x.deleted) && !x.added)
            for (final pos in [x.from ?? x.pos])
              if (before[tickOf(pos)] case final h?)
                if (now[tickOf(pos)] case final n
                    when n == null ||
                        !x.deleted &&
                            h.hold == null &&
                            n.hold != null &&
                            x.snap!.hold == null)
                  pos,
      ];
      if (old.isNotEmpty) laid = lay(old);
    }
    if (!identical(laid, hits)) {
      hits
        ..clear()
        ..addAll(laid);
    }
  }
  final shaped = <double>{}; // the kicks the user's changes made or kept
  var mine = const <double>{}; // the ones played on the keyboard
  final louder = <double, double>{}; // by when they strike (see [ownKickDb])
  if (ke != null && !ke.isEmpty) {
    final before = Set<KickHit>.identity()..addAll(hits);
    final was = {for (final h in hits) tickOf(kickPosOf(a, h.t)): h.gain};
    for (final x in ke.hits.values) {
      final now = x.snap?.gain ?? 0, then = was[tickOf(x.from ?? x.pos)] ?? 0;
      if (now <= 0 || then <= 0 || (now / then - 1).abs() < 0.01) continue;
      louder[kickTimeOf(a, x.pos)] = 20 * math.log(now / then) / math.ln10;
    }
    mine = applyKickEdits(hits, ke, a, on: on, endTime: endTime, keeps: keeps);
    clearStopsIn(pauses, ke.played, a);
    for (var h = 0; h < hits.length; h++) {
      if (before.contains(hits[h])) continue;
      shaped.add(hits[h].t);
      // (They step up from drop to drop like the kicks around them.)
      final level = structured
          ? stepUpLevel(mainO.stepUp, songDrops, hits[h].t)
          : 0;
      if (level > 0) hits[h] = hits[h].steppedUp(level);
    }
  }
  // No kicks start inside a pause (the drop kick at its end stays, and what
  // the user played there, and what rings through the gap before a drop).
  hits.removeWhere(
    (h) =>
        !mine.contains(h.t) &&
        pauses.any(
          (p) =>
              h.t >= p.start - 0.002 &&
              h.t < p.end - 0.002 &&
              (p.cutKicks || !ringIn.contains(h.t)),
        ),
  );
  hits.sort((x, y) => x.t.compareTo(y.t));
  // (Nor do the ones the user's changes brought.)
  for (var h = 0; h < hits.length; h++) {
    if (keeps(hits[h].bank)) hits[h] = hits[h].asItIs;
  }
  if (packNames.isNotEmpty) {
    for (var h = 0; h < hits.length; h++) {
      hits[h] = hits[h].onBank(hits[h].bank, packNames[hits[h].bank]);
    }
  }
  // The hits as planned, before the parts' pitch and their lengths (what
  // the editor keeps of a kick, see [ZaagPlan.planned]).
  final planned = [...hits];
  // The user's kick pitch per block. Builds (rolls, sweeps) take the pitch
  // of the drop they lead into; other kicks outside a drop (a drop's last
  // ring, the ending) the drop before.
  if (e != null && n > 0) {
    final leadIns = [...(structured ? builds : sweeps), ...pickupSpans];
    for (var h = 0; h < hits.length; h++) {
      final t = hits[h].t;
      var b = blockAt(starts, t);
      if (!on[b] && !mine.contains(t)) {
        final into = leadIns.where((s) => t >= s.start - 1e-6 && t < s.end);
        if (into.isNotEmpty) {
          b = blockAt(starts, into.first.end + 1e-3);
        } else {
          final pv = on.lastIndexOf(true, b);
          b = pv >= 0 ? pv : math.max(0, on.indexOf(true, b));
        }
      }
      final s = e.shiftAt(b);
      if (s != 0) hits[h] = hits[h].withShift(hits[h].shift + s);
    }
  }
  // A long kick the user moved to another note: its synth keeps singing the
  // third or the ninth of it only where that is a note of the key.
  if (e != null) {
    for (var h = 0; h < hits.length; h++) {
      final x = hits[h], hold = x.hold;
      if (hold == null || hold.high == HighTone.none || hold.at < 1) continue;
      final over = overtoneStep(hold.at.round());
      if (over == 0 ||
          over == 7 ||
          inKey(
            x.step + x.rise + x.shift + over,
            barOfBeat(beatIndex(x.t).toDouble()),
          )) {
        continue;
      }
      hits[h] = x.withHold(hold.copyWith(at: 0)).withLen(x.maxLen);
    }
  }
  // Each kick rings until the next one (its tail fills a cut or gap), or
  // until a full stop.
  final stopStarts = [
    for (final p in pauses)
      if (p.cutKicks) p.start,
  ];
  // A Latin chops kick (see [KickHit.gate]) also stops before a chop bar's
  // kick-free span, [kGateLead] short of whatever comes next (never more
  // than half the room, so a 32nd keeps some body), and fades out over at
  // most half its length.
  if (endTime != null) {
    final cut = endTime;
    latinBars.retainWhere((b) => b.start < cut - 0.005);
    kickFree.retainWhere((s) => s.start < cut - 0.005);
  }
  kickFree.sort((x, y) => x.start.compareTo(y.start));
  var sp = 0, fp = 0;
  for (var h = 0; h < hits.length; h++) {
    var next = h + 1 < hits.length ? hits[h + 1].t : a.duration;
    while (sp < stopStarts.length && stopStarts[sp] <= hits[h].t + 1e-6) {
      sp++;
    }
    // (The tekk kick's bass comes in on the half beats of its own part.)
    final part = math.max(
      0,
      sections.lastIndexWhere((s) => s.start <= hits[h].t + 0.01),
    );
    final tekk = part < runs.length && mainO.playsTekk(runs[part].o);
    final flavor = flavors[hits[h].bank];
    final partBeat = tekk || flavor != null && part < runs.length
        ? a.beatSec / runs[part].k
        : kb;
    var hit = (partBeat - kb).abs() > 1e-6 ? hits[h].onGrid(partBeat) : hits[h];
    if (tekk && hit.hold == null) {
      // (One on a half beat that has the room gets its bass early. The beats
      // are counted from the part's start.)
      final near = beatIndex(hit.t);
      final song = near < 1 || a.beats[near] <= hit.t ? near : near - 1;
      final into = song + (hit.t - beatTime(song.toDouble())) / a.beatSec;
      final at = (into - beatIndex(sections[part].start)) * runs[part].k;
      hit = hit.withEarly(
        ((at - at.floor()) - 0.5).abs() < 0.06 &&
            next - hit.t > kTekkEarlyFrom * partBeat,
      );
    }
    final toNext = h + 1 < hits.length ? hits[h + 1].t - hit.t : null;
    if (flavor != null) {
      hit = hit.withCut(KickCut.of((toNext ?? 1e3) / partBeat));
    }
    // (A long kick the user played rings for as long as the key was down.)
    final own = hit.hold != null && mine.contains(hit.t);
    if (sp < stopStarts.length && !own) next = math.min(next, stopStarts[sp]);
    if (hit.hold != null && !own && flavor != null && flavor.len.longHolds) {
      // (Where the song goes silent before a drop it leaves the silence, as
      // the flavor's other kicks do.)
      for (final x in pauses) {
        if (!x.cutMusic || x.start < hit.t - 1e-3 || x.start > next) continue;
        next = math.min(next, math.max(x.start, hit.t + partBeat / 2));
      }
    }
    // (The Latin chops program gates its kicks its own way, whoever plays
    // them.)
    final program =
        hit.gate > 0 &&
        part < runs.length &&
        runs[part].o.fills == Fills.phrase;
    // A kick made with a length cap (the short builds' and the chop
    // break's staccato kicks) stops there at the latest.
    if (flavor != null && hit.hold == null && !program) {
      // As long as its flavor says, or a step of its rhythm, or the user.
      // Where the song goes silent (before a drop) it leaves the silence,
      // unless it is there to ring through it.
      for (final x in ringIn.contains(hit.t) ? const <Pause>[] : pauses) {
        if (!x.cutMusic || x.start < hit.t - 1e-3 || x.start > next) continue;
        next = math.min(next, math.max(x.start, hit.t + partBeat / 2));
      }
      final way = next - hit.t;
      final mineLen = hit.maxLen > 0 && shaped.contains(hit.t);
      if (hit.gate > 0 &&
              (hit.sustain || !ringsOut(flavor.len, toNext ?? way, partBeat)) ||
          mineLen) {
        final len = math.min(way, mineLen ? hit.maxLen : hit.gate);
        final cut = toNext != null && toNext - len < flavor.len.stopFade;
        hits[h] = hit.withLen(
          len,
          fade: math.min(
            cut ? flavor.len.fade : flavor.len.stopFade,
            0.3 * len,
          ),
        );
      } else {
        final l = kickLength(
          flavor.len,
          way: way,
          room: hit.maxLen > 0 ? math.min(way, hit.maxLen) : way,
          beat: partBeat,
          toNext: toNext,
          last: h == hits.length - 1 && lastKick,
        );
        hits[h] = hit.withLen(l.len, fade: l.fade);
      }
      continue;
    }
    final cap = math.min(
      h == hits.length - 1 && lastKick && hit.hold == null
          ? 4.0
          : hit.hold?.len ?? kMaxRing,
      hit.maxLen > 0 ? hit.maxLen : double.infinity,
    );
    if (hit.gate <= 0) {
      // (A long kick or a figure in the Latin chops program stops where a
      // kick-free span starts, as the program's own kicks do.)
      if (hit.hold != null && !own ||
          figures.any((f) => hit.t > f.start - 1e-3 && hit.t < f.end - 1e-3)) {
        for (final x in kickFree) {
          if (x.start > hit.t + 1e-6 && x.start < next) {
            next = x.start;
            break;
          }
        }
      }
      final room = math.min(next - hit.t, cap);
      if (hit.hold == null &&
          tekk &&
          (hit.maxLen <= 0 || !shaped.contains(hit.t))) {
        // The tekk kick is a whole beat of kick and bass, however short the
        // others are: it lasts until the next one cuts it, over a missing
        // beat too, and one beat long before anything longer. Where the song
        // goes silent (before a drop) it leaves the silence: a kick right
        // before one is only its first half, without the bass.
        for (final x in pauses) {
          if (!x.cutMusic || x.start < hit.t - 1e-3 || x.start > next) continue;
          next = math.min(next, math.max(x.start, hit.t + partBeat / 2));
        }
        final l = kickLength(
          kTekkLen,
          way: next - hit.t,
          room: room,
          beat: partBeat,
          toNext: toNext,
          last: h == hits.length - 1 && lastKick,
        );
        hits[h] = hit.withLen(l.len, fade: l.fade);
        continue;
      }
      if (o.shortKicks == ShortKicks.tight &&
          hit.hold == null &&
          // (A length the user gave a kick stays.)
          (hit.maxLen <= 0 || !shaped.contains(hit.t)) &&
          !(h == hits.length - 1 && lastKick)) {
        final si = math.max(
          0,
          sections.lastIndexWhere((s) => s.start <= hit.t + 0.01),
        );
        final style = si < runs.length ? runs[si].o.style : o.style;
        final len = math.min(
          room,
          tightLen(
            style == kHighStyle ? style : arrangeStyle(style),
            math.min(next - hit.t, kMaxRing),
            kb,
          ),
        );
        final burst =
            h > 0 &&
            hit.t - hits[h - 1].t < kBurstSec &&
            (beatTime(beatIndex(hit.t).toDouble()) - hit.t).abs() > 0.02;
        hits[h] = (burst ? hit.copyAt(hit.t, gainMul: kBurstGain) : hit)
            .withLen(len, fade: math.min(0.03, 0.3 * len));
        continue;
      }
      hits[h] = hit.withLen(room);
      continue;
    }
    while (fp < kickFree.length && kickFree[fp].start <= hit.t + 1e-6) {
      fp++;
    }
    // (A span that starts where the hit's own gate ends, a staccato
    // chop's, is that gate: no lead on top.)
    if (fp < kickFree.length && kickFree[fp].start - hit.t < hit.gate - 1e-3) {
      next = math.min(next, kickFree[fp].start);
    }
    final room = next - hit.t;
    // (A gated hit with the old choke fade, a rolling line's, stops right
    // at the next hit.)
    // (In phrases each one rings right into the next.)
    final legato =
        part < runs.length &&
        mainO.phrasesIn(runs[part].o) &&
        hit.gateFade == kEarlyGateFade &&
        hit.gate >= kMaxRing - 1e-6;
    final lead = hit.gateFade > kChokeFade
        ? math.min(legato ? 0.004 : kGateLead, room / 2)
        : 0.0;
    final len = math.max(0.0, math.min(math.min(room - lead, hit.gate), cap));
    hits[h] = hit.withLen(len, fade: math.min(hit.gateFade, len / 2));
  }
  // The percussion layer between the kicks, in the parts whose style has
  // it (the editor's or the style mix's turn included). Laid over the
  // final kicks (it never moves one) with its own dice per part: a style
  // without percussion plans exactly as before.
  final percParts = <PercPart>[
    for (var si = 0; si < sections.length; si++)
      if (runs[si].o.percKit != Percussion.off)
        () {
          final sec = sections[si];
          final run = runs[si];
          final prevEnd = si > 0 ? sections[si - 1].end : 0.0;
          // The lead-in into the part: its build, the silent gap, pickups
          // or any other kick in the break before it (not a kick tease).
          var leadIn = sec.start;
          double? buildStart;
          for (final b in [...builds, ...sweeps]) {
            if ((b.end - sec.start).abs() < 0.05 && b.start > prevEnd) {
              leadIn = math.min(leadIn, b.start);
              buildStart = math.min(buildStart ?? b.start, b.start);
            }
          }
          for (final p in pauses) {
            if (p.cutMusic && p.start > prevEnd && p.end <= sec.start + 1e-3) {
              leadIn = math.min(leadIn, p.start);
            }
          }
          for (final h in hits) {
            if (h.t > prevEnd + 1e-3 &&
                h.t < leadIn &&
                !teases.any((s) => h.t >= s.start - 1e-3 && h.t < s.end)) {
              leadIn = h.t;
            }
          }
          return PercPart(
            start: sec.start,
            end: sec.end,
            mode: run.o.percKit,
            gain: math
                .pow(
                  10,
                  (run.o.percDb -
                          o.percDb +
                          (partFlavors[si]?.blocks.first.flavor.mix.kitDb ??
                              0) +
                          (percKits[run.o.percKit]?.levelDb ?? 0)) /
                      20,
                )
                .toDouble(),
            buildStart: buildStart,
            kicksRing:
                run.o.perc == Percussion.style &&
                (partFlavors[si]?.rings ?? false),
            steadyMetal:
                DesignRegistry.soundsLike(run.o.style) == kIndustrialStyle,
            breakCrashes: breakCrashes[si] ?? const [],
            b0: beatIndex(sec.start),
            perBar: (4 * run.k).round(),
            kickBeat: a.beatSec / run.k,
            leadIn: leadIn,
            prevEnd: prevEnd,
            first: drops.indexOf(sec.start) == 0,
            pattern: run.o.pattern.sixteenths,
            grooveBars: grooveBars[si],
            seed: runSeed(
              baseSeed ^ kPercSeed,
              a.diceOf(run.first),
              run.edit.reroll,
            ),
            // The take's intro / tease / extras: the script's draw
            // ([PartScript.perc], [DiceTag.perc]) on a randomized take with
            // a structure; without a structure the part's own perc dice
            // draw them (take 0 and Randomize off: [PercScript.standard]).
            script: dice.on && o.structure != Structure.off
                ? takeScript.part(si).perc
                : null,
          );
        }(),
  ];
  final percPlan = percParts.isEmpty
      ? null
      : planPerc(
          parts: percParts,
          kicks: hits,
          pauses: pauses,
          mutes: mutes,
          endTime: endTime,
          beatTime: beatTime,
          chordAt: (pos) => chordStep(barOfBeat(pos)),
          keyRoot: a.key.root,
          randomized: dice.on,
          // The snare on the root (or fifth) of the key in force, all of it
          // in the song's own tuning.
          keyRootAt: (pos) => a.keyAt(barOfBeat(pos)).root,
          cents: a.tuningCents,
        );
  // The kicks of the parts whose style asks for them: from a part's first
  // kick (its build or tease) to the next part's first one (the last part
  // to the end, its last kick included).
  List<Section> partSpans(bool Function(ZaagOptions o) wants) => [
    for (var si = 0; si < sections.length; si++)
      if (wants(runs[si].o))
        Section(
          partFrom[si] - 1e-3,
          si + 1 < sections.length ? partFrom[si + 1] - 1e-3 : double.infinity,
        ),
  ];
  // The remix line's second halves and answers: a plain kick in the second
  // half of a bar that changes chord there plays that chord's note, and
  // the style's answer comes on the fourth beat (see [remixReply]). Only
  // kicks that play their bar's note as it is: a roll, a riff, a held or a
  // filtered kick keeps what the plan gave it.
  if (remix case final line?) {
    final reply = remixReply(arrangeStyle(o.style));
    int stepOf(int pc) => ((pc - a.key.root + 6) % 12 + 12) % 12 - 6;
    var k = 0;
    for (var i = 0; i < hits.length; i++) {
      final h = hits[i];
      while (k + 1 < a.beats.length && a.beats[k + 1] <= h.t + 1e-3) {
        k++;
      }
      final rel = k - a.downbeat;
      if (rel < 0) continue;
      final bar = rel ~/ 4, beat = rel % 4;
      if (bar >= a.bars) continue;
      final plain =
          (flavors[h.bank]?.melodic ?? true) &&
          h.rise == 0 &&
          h.hp == 0 &&
          h.skip == 0 &&
          h.gate == 0 &&
          h.hold == null &&
          !h.lift &&
          h.step == stepOf(line[2 * bar]);
      if (!plain) continue;
      var step = h.step, rise = 0;
      if (beat >= 2 && line[2 * bar + 1] != line[2 * bar]) {
        step = stepOf(line[2 * bar + 1]);
      }
      final onBeat = (h.t - a.beats[k]).abs() < 0.02;
      if (reply.everyBars > 0 &&
          beat == 3 &&
          onBeat &&
          bar % reply.everyBars == reply.everyBars - 1 &&
          sections.any((s) => h.t >= s.start && h.t < s.end)) {
        // (A fifth that stays a kick's note; else the octave, where the
        // note is low enough for one.)
        final tail = tailOf(step);
        if (reply.fifth && inKey(step + 7, bar) && tail + 7 <= 16) {
          rise = 7;
        } else if (tail + 12 <= 16) {
          rise = 12;
        }
      }
      if (step != h.step || rise != 0) {
        hits[i] = h.withNote(step: step, rise: rise);
      }
    }
  }
  final chords = [
    for (var b = 0; b < a.bars; b++)
      tune != null
          ? tune[b]
          : a.barRoots.isEmpty
          ? a.key.root
          : a.barRootConf.isEmpty
          ? a.barRoots[b.clamp(0, a.barRoots.length - 1)]
          : noteOf(b).pc,
  ];
  return ZaagPlan(
    hits,
    planned: planned,
    longKicks: longKicks,
    figures: figures,
    flavors: flavors,
    picks: usedPicks,
    longSound: holdSound(o.kickSourceUsed, o.longSound),
    sections,
    o.dropStops ? drops : const [],
    kb,
    banks: o.variety == KickVariety.one ? 1 : banks,
    endTime: endTime,
    endsOnKick: lastKick && endTime != null,
    land: land,
    muteSpans: [
      for (final m in mutes)
        if (endTime == null || m.end <= endTime) m,
    ],
    sweeps: sweeps,
    barSec: barSec,
    pauses: pauses,
    filters: filters,
    levels: levels,
    blockOn: on,
    blockDb: blockDb,
    builds: structured ? builds : sweeps,
    introForced: arr.introForced,
    fakeEnd: fakeEnd,
    buildKinds: buildKinds,
    buildDrops: buildDrops,
    loudBreaks: loudBreaks,
    script: takeScript,
    scriptParts: scriptParts,
    openers: openers,
    autoBuildKinds: autoBuildKinds,
    buildBars: buildBars,
    gridStops: gridStops,
    introLook: introLook,
    switchPlans: switchPlans,
    breakdowns: breakdowns,
    teases: teases,
    fadeBars: fadeBars,
    poolStarts: [...poolStart.values]..sort(),
    latinBars: latinBars,
    kickFree: kickFree,
    perc: percPlan?.hits ?? const [],
    percBars: percPlan?.bars ?? const [],

    throughDrops: throughDrops,
    ownBass: ownBass,
    subSpans: partSpans((x) => x.kickSub),
    holdSpans: partSpans((x) => x.pump == Pump.hold),
    pumpSpans: [
      for (var si = 0; si < sections.length; si++)
        if (runs[si].edit.pump)
          Section(
            partFrom[si] - 1e-3,
            si + 1 < sections.length
                ? partFrom[si + 1] - 1e-3
                : double.infinity,
          ),
    ],
    voiceParts: voicePartsOf([
      for (var si = 0; si < sections.length; si++)
        if (runs[si].edit.vocalDb != 0 || runs[si].edit.vocalPump != null)
          (
            start: sections[si].start,
            end: sections[si].end,
            db: runs[si].edit.vocalDb,
            pump: runs[si].edit.vocalPump,
          ),
    ]),
    barNotes: pedal.isEmpty
        ? chords
        : [
            for (final (b, pc) in chords.indexed)
              pedal[b] == null ? pc : ((a.key.root + pedal[b]!) % 12 + 12) % 12,
          ],
    barChords: pedal.isEmpty ? null : chords,
    barLoose: [for (var b = 0; b < a.bars; b++) unsure(b)],
    // Each kick rings until the next one, so a part's sound lasts from its
    // first kick to the next part's.
    partKickDb: [
      for (var si = 0; si < sections.length; si++)
        if (runs[si].edit.kickDb != 0)
          (
            start: partFrom[si],
            end: si + 1 < sections.length ? partFrom[si + 1] : a.duration,
            db: runs[si].edit.kickDb.toDouble(),
          ),
    ],
    ownKickDb: louder.isEmpty
        ? const []
        : [
            for (final (i, h) in hits.indexed)
              if (louder[h.t] case final db?)
                (
                  start: h.t,
                  end: i + 1 < hits.length ? hits[i + 1].t : a.duration,
                  db: db,
                ),
          ],
  );
}

/// Least fine tuning (cents) a kick gets: nearer than this the whole
/// semitones play, as they always did. Checked on the song's value
/// ([songKickTuning]) only, never per bar.
const fineKickMinCents = 10.0;

/// The grid (cents) the song's kick tuning ([songKickTuning]) is rounded
/// to: far under what is heard (and the 10 cent guard).
const fineKickStepCents = 2.0;

/// How far apart (cents) the song's bass notes may sit, and their mean
/// from the harmony, for the kicks to lean toward the bass (see
/// [songKickTuning]).
const kickBassAgreeCents = 12.0;

/// The most (cents) a bass that agrees with itself moves the kicks off
/// the harmony (see [songKickTuning]).
const kickBassMaxCents = 10.0;

/// The bar of [a] that time [t] (seconds) falls in (0 before the first).
int barAt(Analysis a, double t) {
  var lo = 0, hi = a.bars - 1;
  if (hi < 0) return 0;
  double at(int b) => a.beats[a.downbeatIndex(b).clamp(0, a.beats.length - 1)];
  while (lo < hi) {
    final mid = (lo + hi + 1) ~/ 2;
    if (at(mid) <= t + 1e-6) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return lo;
}

/// Where the song's kick tuning ([songKickTuning]) comes from.
enum KickCentsSource {
  /// The song's tuning ([Analysis.tuningCents]): the harmony.
  harmony,

  /// A bass that sits a few cents off the harmony on every note.
  bass,
}

/// Cents (off the A440 grid) every kick of the song is tuned by, on top of
/// its whole semitones: one value per song, so the steps between the
/// kick's notes stay whole semitones. The kicks play over the song's
/// harmony (its bass is high-passed under every kick part), so that is
/// the reference ([Analysis.tuningCents]). Only a bass that agrees with
/// itself pulls the kicks toward it: per bass note with 2 or more stable
/// bars, the median of its cents off the harmony; when those all lie
/// within [kickBassAgreeCents] of each other and their mean within
/// [kickBassAgreeCents] of the harmony, the harmony plus that mean (at
/// most [kickBassMaxCents]). A bass whose notes disagree (one 24 cents
/// under, another 41 over: a live or detuned bassline) leaves the harmony.
/// On a [fineKickStepCents] grid; 0 under [fineKickMinCents], and for
/// analyses without these measures.
({double cents, KickCentsSource source}) songKickTuning(Analysis a) {
  final tuning = a.tuningCents;
  final byNote = <int, List<double>>{};
  final n = math.min(a.barBassHz.length, a.barBassStable.length);
  for (var b = 0; b < n; b++) {
    final hz = a.barBassHz[b];
    if (hz <= 0 || a.barBassStable[b] < stableBass) continue;
    final midi = 12 * math.log(hz / 440) / math.ln2 + 69 - tuning / 100;
    final r = midi.round();
    (byNote[(r % 12 + 12) % 12] ??= []).add((midi - r) * 100);
  }
  final medians = [
    for (final v in byNote.values)
      if (v.length >= 2) _median(v),
  ];
  var cents = tuning;
  var source = KickCentsSource.harmony;
  if (medians.isNotEmpty) {
    final lo = medians.reduce(math.min), hi = medians.reduce(math.max);
    final mean = medians.reduce((x, y) => x + y) / medians.length;
    if (hi - lo <= kickBassAgreeCents && mean.abs() <= kickBassAgreeCents) {
      final off = mean.clamp(-kickBassMaxCents, kickBassMaxCents);
      cents += off;
      if (off.abs() >= 1) source = KickCentsSource.bass;
    }
  }
  cents = (cents / fineKickStepCents).round() * fineKickStepCents;
  return (cents: cents.abs() >= fineKickMinCents ? cents : 0, source: source);
}

double _median(List<double> v) {
  final s = [...v]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
}

/// Semitones to play hit [h] of a kick whose tail is [kickPc] (null:
/// unknown) when the bar's note is [notePc]: tuned into the playable range
/// (see [kickTuning]), plus the roll climb, plus the user's shift on top.
/// [homePc] is the song's root note.
double kickSemis({
  required int? kickPc,
  required int notePc,
  required double pitchShift,
  required KickHit h,
  int? homePc,
}) {
  if (kickPc == null) {
    var s = pitchShift + h.rise;
    if (s > 13) s -= 12;
    return (s + h.shift).clamp(-24.0, 24.0).toDouble();
  }
  var base = kickTuning(kickPc, notePc, pitchShift);
  // A note that would land more than a tritone under the song's own
  // ([homePc]: B1 down to D1, say) plays the octave above while that stays
  // a kick's note (up to F2): the small step up, not the long fall. (Not in
  // a phrase around a long kick, which stays where a sub is felt: see
  // [KickHit.low].)
  if (homePc != null && !h.low) {
    final home = kickTuning(kickPc, homePc, pitchShift);
    if (home - base > 6.5 && kickPc + base + 12 <= 17.5) base += 12;
  }
  // A high-passed hit (a roll thinning out, a fake drop) keeps its note on
  // D1..C#2: on C1 or C#1 (see [kickTuning]) the filter takes its
  // fundamental and its third harmonic (a fifth higher) is what is heard.
  // So does a hit of a figure that goes under its note (see [KickHit.lift]).
  if ((h.hp > 0 || h.lift) && kickPc + base < 1.5) base += 12;
  final s = kickTuningWithRise(kickPc, base, h.rise) + h.shift;
  return s.clamp(-10.0 - kickPc, 30.0 - kickPc).toDouble();
}

// ---------------------------------------------------------------- render

// Compare the actual pitched sample to the backing at this hit. A distorted
// kick can play the right bass note but sustain a conflicting upper partial.
// Ignore the transient and sub, and leave short rolls and chops untouched.
class KickTailMask {
  final int sr;
  KickTailMask(this.sr);
  final _fundamentals = Map<Float32List, double?>.identity();
  late final int size = 1 << (math.log(sr * .30) / math.ln2).ceil();
  late final fft = Fft(size);
  late final re = Float64List(size), im = Float64List(size);

  List<double> _peaks(Float32List x, int from, int count, {bool tail = false}) {
    re.fillRange(0, size, 0);
    im.fillRange(0, size, 0);
    for (var i = 0; i < count; i++) {
      final j = (from + i) * 2;
      re[i] = (x[j] + x[j + 1]) * (.5 - .5 * math.cos(2 * math.pi * i / count));
    }
    fft.run(re, im);
    final hz = sr / size;
    double power(int i) => re[i] * re[i] + im[i] * im[i];
    final bins = <int>[];
    for (var k = (155 / hz).ceil(); k * hz < math.min(1250, sr * .45); k++) {
      final p = power(k);
      if (p > count * count * 1e-6 && p > power(k - 1) && p >= power(k + 1)) {
        bins.add(k);
      }
    }
    bins.sort((a, b) => power(b).compareTo(power(a)));
    // Interpolate the peak between FFT bins. A single bin at 250 Hz
    // spans nearly 19 cents, enough to mistake beating for a unison.
    double frequency(int k) {
      double db(int bin) => math.log(math.max(power(bin), 1e-20));
      final left = db(k - 1), right = db(k + 1);
      final curvature = 2 * db(k) - left - right;
      return (k + (curvature > 0 ? .5 * (right - left) / curvature : 0)) * hz;
    }

    return [
      for (final k in bins.take(tail ? 10 : 6))
        if (power(k) > .06 * power(bins.first)) frequency(k),
    ];
  }

  List<double> clashes(
    Float32List music,
    int start,
    Float32List kick,
    int len,
  ) {
    final offset = (sr * .045).round();
    final n = math.min(
      (sr * .28).round(),
      math.min(kick.length ~/ 2, math.min(len, music.length ~/ 2 - start)) -
          offset,
    );
    if (start < 0 || n < sr * .11) return const [];
    final backing = _peaks(music, start + offset, n);
    if (backing.isEmpty) return const [];
    final cuts = <double>[];
    final sustained = n >= sr * .20 && len >= sr * .31;
    final peaks = _peaks(kick, offset, n, tail: sustained);
    final fundamental = sustained && peaks.isNotEmpty
        ? _fundamentals.putIfAbsent(kick, () => kickTailHz(kick, sr))
        : null;
    for (final f in peaks) {
      // Keep unisons. Compare in neighbouring octaves as well, so a
      // sustained major third doesn't fight the song's minor third.
      final distances = backing.map(
        (g) => ((12 * math.log(f / g) / math.ln2 + 6) % 12 - 6).abs(),
      );
      final nearest = distances.reduce(math.min);
      // A long distorted tail can imply a second chord even when no
      // partial is exactly a semitone away. Spare partials doubled by
      // the backing and the octaves and fifths that give the kick body.
      final ratio = fundamental == null || fundamental <= 0
          ? 0.0
          : f / fundamental;
      final harmonic = ratio.round();
      final rings = const {7, 11, 14, 22}.contains(harmonic);
      final exposed =
          nearest > (rings ? .25 : .48) &&
          (rings || harmonic == 5 || harmonic == 10) &&
          (ratio - harmonic).abs() < .16;
      if ((exposed || (nearest >= .65 && nearest <= 1.35)) &&
          cuts.every((g) => (f - g).abs() > f * .08)) {
        cuts.add(f);
      }
      if (cuts.length == (sustained ? 4 : 2)) break;
    }
    return cuts;
  }
}

/// How far under the strongest partial that fits ([tidyKick]) one that
/// doesn't may ring, dB, and the most it is cut.
const kTidyUnderDb = 6.0, kTidyMaxDb = 14.0;

/// Whether a kick partial [interval] semitones over the kick's note (mod
/// 12) may ring loud on [notePc] in [key]: the note and its fifth always; a
/// semitone, whole step, tritone or major 7th never; the others when the
/// key has them (the major third every distorted kick carries fits A in C#
/// minor, not C# itself).
bool partialFits(SongKey key, int notePc, int interval) {
  final i = (interval % 12 + 12) % 12;
  if (i == 0 || i == 7) return true;
  if (const {1, 2, 6, 11}.contains(i)) return false;
  return (key.minor ? minorSteps : majorSteps).contains(
    ((notePc + i - key.root) % 12 + 12) % 12,
  );
}

/// A prepared [kick] (see [prepareKick]) whose ring agrees with its note.
/// What is heard of a kick on most speakers is its partials over 150 Hz,
/// not its sub: a resonance on, say, the 10th or 11th is a second note, a
/// third or a tritone off, however well the sub is tuned. Partials that
/// don't fit ([fits], by their interval over the note) are brought down to
/// [kTidyUnderDb] under the strongest one that does; the attack stays as it
/// is. A kick without a ringing tail comes back as it is.
Float32List tidyKick(
  Float32List kick,
  int sr,
  bool Function(int interval) fits,
) {
  final f0 = kickTailHz(kick, sr);
  final frames = kick.length ~/ 2;
  final at = (0.05 * sr).round();
  final len = math.min((0.25 * sr).round(), frames - at);
  if (f0 == null || len < (0.1 * sr).round()) return kick;
  const n = 32768;
  final re = Float64List(n), im = Float64List(n);
  for (var i = 0; i < len && i < n; i++) {
    final j = 2 * (at + i);
    re[i] =
        (kick[j] + kick[j + 1]) * (0.5 - 0.5 * math.cos(2 * math.pi * i / len));
  }
  Fft(n).run(re, im);
  // Each partial's strongest bin (they wander a little with the tail).
  final ok = <double>[], bad = <({double hz, int h, double db})>[];
  for (var h = 2; h * f0 < 3000; h++) {
    if (h * f0 < 120) continue;
    final lo = ((h - 0.35) * f0 * n / sr).round();
    final hi = ((h + 0.35) * f0 * n / sr).round();
    var best = 0.0, k = lo;
    for (var b = lo; b <= hi; b++) {
      final p = re[b] * re[b] + im[b] * im[b];
      if (p > best) {
        best = p;
        k = b;
      }
    }
    final db = 10 * math.log(best + 1e-20) / math.ln10;
    final interval = (12 * math.log(h) / math.ln2).round() % 12;
    fits(interval) ? ok.add(db) : bad.add((hz: k * sr / n, h: h, db: db));
  }
  if (ok.isEmpty) return kick;
  final limit = ok.reduce(math.max) - kTidyUnderDb;
  final cuts = [
    for (final b in bad)
      if (b.db > limit + 0.5)
        _Biquad.peaking(
          b.hz,
          b.h / 0.8,
          -math.min(kTidyMaxDb, b.db - limit),
          sr,
        ),
  ];
  if (cuts.isEmpty) return kick;
  final out = Float32List(kick.length);
  final t0 = 0.015 * sr, t1 = 0.05 * sr;
  for (var i = 0; i < frames; i++) {
    final wet = ((i - t0) / (t1 - t0)).clamp(0.0, 1.0);
    for (var c = 0; c < 2; c++) {
      final x = kick[2 * i + c].toDouble();
      var v = x;
      for (final f in cuts) {
        v = f.run(c, v);
      }
      out[2 * i + c] = x + wet * (v - x);
    }
  }
  return out;
}

class _Biquad {
  double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
  final _s = Float64List(8); // x1, x2, y1, y2 per channel

  _Biquad.highpass(double f, double q, int sr) {
    final w = 2 * math.pi * math.min(f, 0.45 * sr) / sr;
    final alpha = math.sin(w) / (2 * q);
    final c = math.cos(w);
    final a0 = 1 + alpha;
    b0 = (1 + c) / 2 / a0;
    b1 = -(1 + c) / a0;
    b2 = (1 + c) / 2 / a0;
    a1 = -2 * c / a0;
    a2 = (1 - alpha) / a0;
  }

  /// What is over [f] of a sound, to add more or less of it to that sound: it
  /// moves neither what is an octave under [f] nor leaves a dip at [f] (a
  /// high-pass alone turns the phase there; the sound without its low-pass
  /// alone still has a good part of the bass).
  _Biquad.over(double f, int sr) {
    const share = 0.7;
    final h = _Biquad.highpass(f, 0.707, sr), l = _Biquad.lowpass(f, 0.707, sr);
    b0 = share * h.b0 + (1 - share) * (1 - l.b0);
    b1 = share * h.b1 + (1 - share) * (l.a1 - l.b1);
    b2 = share * h.b2 + (1 - share) * (l.a2 - l.b2);
    a1 = l.a1;
    a2 = l.a2;
  }

  _Biquad.lowpass(double f, double q, int sr) {
    final w = 2 * math.pi * math.min(f, 0.45 * sr) / sr;
    final alpha = math.sin(w) / (2 * q);
    final c = math.cos(w);
    final a0 = 1 + alpha;
    b0 = (1 - c) / 2 / a0;
    b1 = (1 - c) / a0;
    b2 = (1 - c) / 2 / a0;
    a1 = -2 * c / a0;
    a2 = (1 - alpha) / a0;
  }

  /// Band-pass (RBJ cookbook), 0 dB at [f]: the signal minus this is a
  /// notch at [f] of the same width.
  _Biquad.bandpass(double f, double q, int sr) {
    final w = 2 * math.pi * math.min(f, 0.45 * sr) / sr;
    final alpha = math.sin(w) / (2 * q);
    final c = math.cos(w);
    final a0 = 1 + alpha;
    b0 = alpha / a0;
    b1 = 0;
    b2 = -alpha / a0;
    a1 = -2 * c / a0;
    a2 = (1 - alpha) / a0;
  }

  /// Low shelf (RBJ cookbook), [db] below [f].
  _Biquad.lowShelf(double f, double q, double db, int sr) {
    final amp = math.pow(10, db / 40).toDouble();
    final w = 2 * math.pi * math.min(f, 0.45 * sr) / sr;
    final alpha = math.sin(w) / (2 * q);
    final c = math.cos(w);
    final sq = 2 * math.sqrt(amp) * alpha;
    final a0 = (amp + 1) + (amp - 1) * c + sq;
    b0 = amp * ((amp + 1) - (amp - 1) * c + sq) / a0;
    b1 = 2 * amp * ((amp - 1) - (amp + 1) * c) / a0;
    b2 = amp * ((amp + 1) - (amp - 1) * c - sq) / a0;
    a1 = -2 * ((amp - 1) + (amp + 1) * c) / a0;
    a2 = ((amp + 1) + (amp - 1) * c - sq) / a0;
  }

  /// High shelf (RBJ cookbook), [db] above [f].
  _Biquad.highShelf(double f, double q, double db, int sr) {
    final amp = math.pow(10, db / 40).toDouble();
    final w = 2 * math.pi * math.min(f, 0.45 * sr) / sr;
    final alpha = math.sin(w) / (2 * q);
    final c = math.cos(w);
    final sq = 2 * math.sqrt(amp) * alpha;
    final a0 = (amp + 1) - (amp - 1) * c + sq;
    b0 = amp * ((amp + 1) + (amp - 1) * c + sq) / a0;
    b1 = -2 * amp * ((amp - 1) + (amp + 1) * c) / a0;
    b2 = amp * ((amp + 1) + (amp - 1) * c - sq) / a0;
    a1 = 2 * ((amp - 1) - (amp + 1) * c) / a0;
    a2 = ((amp + 1) - (amp - 1) * c - sq) / a0;
  }

  /// Peaking EQ (RBJ cookbook), [db] boost (+) or cut (-).
  _Biquad.peaking(double f, double q, double db, int sr) {
    final amp = math.pow(10, db / 40).toDouble();
    final w = 2 * math.pi * math.min(f, 0.45 * sr) / sr;
    final alpha = math.sin(w) / (2 * q);
    final c = math.cos(w);
    final a0 = 1 + alpha / amp;
    b0 = (1 + alpha * amp) / a0;
    b1 = -2 * c / a0;
    b2 = (1 - alpha * amp) / a0;
    a1 = -2 * c / a0;
    a2 = (1 - alpha / amp) / a0;
  }

  double run(int ch, double x) {
    final s = _s, o = 4 * ch;
    final x1 = s[o], x2 = s[o + 1], y1 = s[o + 2], y2 = s[o + 3];
    final y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
    s[o + 1] = x1;
    s[o] = x;
    s[o + 3] = y1;
    s[o + 2] = y;
    return y;
  }
}

/// [s] without the parts of it that [cuts] cover (in order).
List<Section> _cutOut(Section s, List<Section> cuts) {
  var out = [s];
  for (final c in cuts) {
    out = [
      for (final p in out)
        if (c.end <= p.start || c.start >= p.end)
          p
        else ...[
          if (c.start > p.start) Section(p.start, c.start),
          if (c.end < p.end) Section(c.end, p.end),
        ],
    ];
  }
  return out;
}

double _rmsDb(Float32List x, Iterable<Section> where, int sr) {
  var ss = 0.0;
  var n = 0;
  for (final s in where) {
    final a = (s.start * sr).round() * 2;
    final b = math.min(x.length, (s.end * sr).round() * 2);
    for (var i = math.max(0, a); i < b; i++) {
      ss += x[i] * x[i];
    }
    n += math.max(0, b - a);
  }
  if (n == 0) return -100;
  return 10 * math.log(ss / n + 1e-12) / math.ln10;
}

/// RMS (dB) of the centre channel between 300 Hz and 5 kHz (the voice
/// range) inside [where].
double _bandDb(Float32List x, Iterable<Section> where, int sr) {
  final hp = _Biquad.highpass(300, 0.707, sr);
  final lp = _Biquad.lowpass(5000, 0.707, sr);
  var ss = 0.0;
  var n = 0;
  for (final s in where) {
    final a = math.max(0, (s.start * sr).round());
    final b = math.min(x.length ~/ 2, (s.end * sr).round());
    for (var i = a; i < b; i++) {
      final m = (x[2 * i] + x[2 * i + 1]) * 0.5;
      final v = lp.run(0, hp.run(0, m));
      ss += v * v;
      n++;
    }
  }
  if (n == 0) return -100;
  return 10 * math.log(ss / n + 1e-12) / math.ln10;
}

/// How far [SongPlace] brought the song up, dB: in [all] parts, next to the
/// [plain] kicks and under the [held] ones of each, and its singing. For
/// making the same edit's live sound (or the edit after it) just so.
class SongLift {
  final double all, voice;
  final List<double> plain, held;
  const SongLift(this.all, this.plain, this.held, this.voice);
}

class RenderStats {
  final double musicGainDb;
  final double masterGainDb;
  final double maxReductionDb;
  final double outRmsDb; // in the kick sections
  final double outPeak;

  /// Where the old fixed kick level (90% peak) would have put the kick
  /// against the song, in dB (for comparing balance settings).
  final double oldKickVsSongDb;

  /// Voice range (300 Hz-5 kHz, centre) of the song over the kicks', dB.
  final double vocalVsKickDb;

  /// Stereo frames to keep (shorter than the input when the ending trims).
  final int frames;

  // The balance as heard, measured on the ducking kicks that sit at least
  // 60 ms inside the kick parts ([hits] of them). musicGainDb above only
  // levels the input and cancels out; these are what differ between songs.

  /// Ducking kicks the measurements below are taken on.
  final int hits;

  /// Kick hits (first 50 ms) over the music in the kick parts, K-weighted
  /// (what a loudness meter hears), dB.
  final double kickHitVsMusicK;

  /// Kick minus music on the hits (first 60 ms) in the voice range
  /// (300 Hz-5 kHz, centre), dB.
  final double onHitVoiceDb;

  /// Kick minus music on the hits (first 60 ms) at 60-150 Hz, dB.
  final double onHitBassDb;

  /// How many steps the music's low end under the kicks came down to keep
  /// the kicks' bass [kOnHitBassMin] over it on the hits
  /// (0..[kOnHitBassMaxSteps]).
  final int bassSteps;

  /// Mean limiter gain reduction on the hits (first 50 ms), dB.
  final double limOnHitDb;

  /// Output on the hits (first 50 ms) over the same output between them
  /// (50-90% of the way to the next kick), K-weighted, dB.
  final double punchDb;

  /// Output loudness of the parts without kicks minus the kick parts, LU
  /// (gated like a loudness meter; 0 when there are no such parts).
  final double restGapLu;

  /// Corner of the high-pass on the song under the kicks, Hz.
  final double hpHz;

  /// The song's 30-130 Hz left under the kicks by that high-pass, dB.
  final double bassResidueDb;

  /// What that high-pass takes from the music's body (130-300 Hz) under
  /// the kicks, dB (negative).
  final double bodyLossDb;

  /// Extra cut on the kicks' mids (1.2 kHz) so the voice comes through, dB.
  final double carveDb;

  /// Kick level change from the K-weighted hit loudness, dB.
  final double kickCorrDb;

  /// Master level change so the limiter does not flatten the hits, dB.
  final double masterTrimDb;

  /// Level change of the parts without kicks, dB.
  final double restCorrDb;

  // The same measurements before the rules acted (the calibration reads
  // them; see [MixRef]).
  final double rawHitK;
  final double rawVoiceDb;
  final double rawResidueDb;
  final double rawRestGapLu;

  /// Kick track RMS before its level is set, in the kick parts, dB.
  final double kickTrackDb;

  /// Per rest span between two kick sections, its level correction, dB.
  final List<double> restSpanCorrDb;

  /// How far the kicks outside the drops were turned down to stay behind the
  /// song (see [kicksUnderSong]); kicks that play live follow it.
  final List<KickDown> kickDowns;

  /// Per kick bank, the sub-balance trim, dB.
  final List<double> bankTrimDb;

  /// Percussion hits mixed in (0: no percussion layer).
  final int percHits;

  /// How strongly the song itself hits the dembow steps in the drops (see
  /// [songDembowRatio]; 0 when not measured).
  final double dembowRatio;

  /// The song has its own dembow snare: the layer's snare plays
  /// [kSongDembowCutDb] lower (its fills stay).
  final bool songDembow;

  /// What the song plays of a kit's parts in its drops (see
  /// [songKitParts]; null when no kit plays): the kit's own go
  /// [kSongKitCutDb] down there.
  final SongKitParts? songKit;

  /// The percussion in the kick parts, K-weighted and gated like a
  /// loudness meter, against the kicks alone and against the mix under it
  /// (the song and the kicks), LU (0 without percussion).
  final double percVsKickLu, percVsMixLu;

  /// Mean limiter gain reduction on the percussion's backbeat in the kick
  /// parts (the first 50 ms of each clap or snare), dB (0 without).
  final double limOnPercDb;

  /// How far the song came up in the drops for its place behind the kicks
  /// ([SongPlace]), and the singing over that, dB.
  final double songUpDb, voiceUpDb;

  /// How far the drops were pushed into the press, dB (0: none).
  final double pressDb;

  /// The same per kick part.
  final List<({double start, double end, double db})> songUps;

  /// All of it, as measured (not saved; null: nothing was).
  final SongLift? songLift;

  /// How much louder than on average over the kick parts what plays with the
  /// song is at [t] seconds, as [songUps] have it (1: as loud).
  double songUpAt(double t) {
    if (songUps.isEmpty) return 1;
    var sum = 0.0, len = 0.0;
    var here = 1.0; // (outside them it did not come up)
    for (final s in songUps) {
      final p = math.pow(10, s.db / 10) * 1.0;
      sum += p * (s.end - s.start);
      len += s.end - s.start;
      if (t >= s.start && t < s.end) here = p;
    }
    return sum <= 0 ? 1 : math.sqrt(here * len / sum);
  }

  /// The long kicks over the song while they hold (from 0.2 s in),
  /// K-weighted, dB (0 without long kicks).
  final double holdVsMusicK;
  const RenderStats(
    this.musicGainDb,
    this.masterGainDb,
    this.maxReductionDb,
    this.outRmsDb,
    this.outPeak, {
    this.oldKickVsSongDb = 0,
    this.vocalVsKickDb = 0,
    this.frames = 0,
    this.hits = 0,
    this.kickHitVsMusicK = 0,
    this.onHitVoiceDb = 0,
    this.onHitBassDb = 0,
    this.bassSteps = 0,
    this.limOnHitDb = 0,
    this.punchDb = 0,
    this.restGapLu = 0,
    this.hpHz = 150,
    this.bassResidueDb = 0,
    this.bodyLossDb = 0,
    this.carveDb = 0,
    this.kickCorrDb = 0,
    this.masterTrimDb = 0,
    this.restCorrDb = 0,
    this.rawHitK = 0,
    this.rawVoiceDb = 0,
    this.rawResidueDb = 0,
    this.rawRestGapLu = 0,
    this.kickTrackDb = 0,
    this.restSpanCorrDb = const [],
    this.kickDowns = const [],
    this.bankTrimDb = const [],
    this.percHits = 0,
    this.dembowRatio = 0,
    this.songDembow = false,
    this.songKit,
    this.percVsKickLu = 0,
    this.percVsMixLu = 0,
    this.limOnPercDb = 0,
    this.songUpDb = 0,
    this.songUps = const [],
    this.songLift,
    this.voiceUpDb = 0,
    this.pressDb = 0,
    this.holdVsMusicK = 0,
  });
}

/// How the reference song ("Claim it", the edit that sounds right) comes
/// out in one style with the adaptive mix rules off. The rules steer every
/// other song toward these numbers, so the reference itself stays as it is
/// in every style. Measured by the calibration in test/zaag_mix_test.dart.
class MixRef {
  /// The style's kicks and rhythm: options set by hand use the reference
  /// of the closest style (see [mixRefFor]).
  final KickKind kind;
  final KickPattern pattern;

  /// The style's own "Kick level": a different one moves the kick targets
  /// ([hitK], [voiceDb]) with it, so the rules never undo the user's choice.
  final double kickDb;

  /// Kick hits over the music, K-weighted, dB.
  final double hitK;

  /// Kick minus music on the hits in the voice range, dB.
  final double voiceDb;

  /// The most of the song's 30-130 Hz the high-pass under the kicks may
  /// leave, dB: the reference's at 150 Hz, and never under -13 dB.
  final double residueDb;

  /// Parts without kicks (all but loud breaks) minus the kick parts, LU.
  /// A fixed target, not measured: the 2.14 references (taken when every
  /// break counted and got +3 dB), which put ordinary breakdowns where
  /// they sounded right. The reference song's breaks all count as loud
  /// now, so it has nothing left to measure this on; the calibration
  /// keeps these values.
  final double restGapLu;

  /// Mean limiting on the kick hits, dB.
  final double limitDb;
  const MixRef(
    this.kind,
    this.pattern, {
    required this.kickDb,
    required this.hitK,
    required this.voiceDb,
    required this.residueDb,
    required this.restGapLu,
    required this.limitDb,
  });
}

/// The reference per style (by [ZaagPreset] name).
const mixRefs = <String, MixRef>{
  'Uptempo': MixRef(
    KickKind.zaag,
    KickPattern.straight,
    kickDb: 0.0,
    hitK: 3.01,
    voiceDb: 4.46,
    residueDb: -13.00,
    restGapLu: -1.69,
    limitDb: 1.03,
  ),
  'Zaagphoric': MixRef(
    KickKind.zaag,
    KickPattern.straight,
    kickDb: 0.0,
    hitK: 2.20,
    voiceDb: 3.17,
    residueDb: -13.00,
    restGapLu: -1.69,
    limitDb: 1.08,
  ),
  'Hard': MixRef(
    KickKind.zaag,
    KickPattern.straight,
    kickDb: 2.0,
    hitK: 5.08,
    voiceDb: 6.64,
    residueDb: -13.00,
    restGapLu: -0.84,
    limitDb: 0.86,
  ),
  'Raw uptempo': MixRef(
    KickKind.zaag,
    KickPattern.gallop,
    kickDb: 1.0,
    hitK: 3.90,
    voiceDb: 5.46,
    residueDb: -13.00,
    restGapLu: -0.14,
    limitDb: 0.99,
  ),
  'Frenchcore': MixRef(
    KickKind.oldschool,
    KickPattern.gallop,
    kickDb: 1.0,
    hitK: 2.70,
    voiceDb: -0.90,
    residueDb: -13.00,
    restGapLu: -2.01,
    limitDb: 0.81,
  ),
  'Hardstyle': MixRef(
    KickKind.hardstyle,
    KickPattern.straight,
    kickDb: 1.0,
    hitK: 3.54,
    voiceDb: 5.69,
    residueDb: -13.00,
    restGapLu: -1.37,
    limitDb: 0.81,
  ),
  'Rawstyle': MixRef(
    KickKind.hardstyle,
    KickPattern.straight,
    kickDb: 2.0,
    hitK: 5.13,
    voiceDb: 7.71,
    residueDb: -13.00,
    restGapLu: -1.37,
    limitDb: 0.69,
  ),
  'Euphoric hardstyle': MixRef(
    KickKind.hardstyle,
    KickPattern.straight,
    kickDb: 1.0,
    hitK: 1.50,
    voiceDb: 2.38,
    residueDb: -13.00,
    restGapLu: -1.37,
    limitDb: 0.95,
  ),
  'Hardtekk': MixRef(
    KickKind.tekk,
    KickPattern.tekk,
    kickDb: 1.0,
    hitK: 4.64,
    voiceDb: 4.46,
    residueDb: -13.00,
    restGapLu: -1.87,
    limitDb: 0.74,
  ),
  'Tekk bounce': MixRef(
    KickKind.tekk,
    KickPattern.tekkBounce,
    kickDb: 1.0,
    hitK: 4.77,
    voiceDb: 4.65,
    residueDb: -13.00,
    restGapLu: -1.87,
    limitDb: 0.74,
  ),
  'Oldschool hardcore': MixRef(
    KickKind.oldschool,
    KickPattern.straight,
    kickDb: 1.0,
    hitK: 4.54,
    voiceDb: 0.77,
    residueDb: -12.72,
    restGapLu: -2.01,
    limitDb: 1.13,
  ),
  'Terror': MixRef(
    KickKind.zaag,
    KickPattern.roll,
    kickDb: 1.0,
    hitK: 5.58,
    voiceDb: 5.12,
    residueDb: -13.00,
    restGapLu: -1.78,
    limitDb: 1.86,
  ),
  'Switch-up': MixRef(
    KickKind.zaag,
    KickPattern.straight,
    kickDb: 1.0,
    hitK: 5.50,
    voiceDb: 5.49,
    residueDb: -13.00,
    restGapLu: -1.13,
    limitDb: 1.80,
  ),
  'Slowtempo': MixRef(
    KickKind.slow,
    KickPattern.straight,
    kickDb: 0.0,
    hitK: 4.60,
    voiceDb: 6.56,
    residueDb: -13.00,
    restGapLu: -2.17,
    limitDb: 0.77,
  ),
  'Zaagahton': MixRef(
    KickKind.slow,
    KickPattern.dembow,
    kickDb: 0.0,
    hitK: 4.28,
    voiceDb: 6.49,
    residueDb: -13.00,
    restGapLu: -2.14,
    limitDb: 0.78,
  ),
  'Zaag bounce': MixRef(
    KickKind.slow,
    KickPattern.bounce,
    kickDb: 0.0,
    hitK: 5.35,
    voiceDb: 8.20,
    residueDb: -13.00,
    restGapLu: -2.17,
    limitDb: 0.42,
  ),
  'Downtempo': MixRef(
    KickKind.slow,
    KickPattern.halfTime,
    kickDb: -1.0,
    hitK: 3.58,
    voiceDb: 5.24,
    residueDb: -13.00,
    restGapLu: -1.18,
    limitDb: 0.88,
  ),
  'Sped up': MixRef(
    KickKind.zaag,
    KickPattern.straight,
    kickDb: 0.0,
    hitK: 2.63,
    voiceDb: 2.48,
    residueDb: -11.73,
    restGapLu: -1.13,
    limitDb: 0.95,
  ),
  'Happy hardcore': MixRef(
    KickKind.tekk,
    KickPattern.straight,
    kickDb: 0.0,
    hitK: 2.33,
    voiceDb: -0.75,
    residueDb: -11.73,
    restGapLu: -1.87,
    limitDb: 1.05,
  ),
  'Drops only': MixRef(
    KickKind.zaag,
    KickPattern.straight,
    kickDb: -2.0,
    hitK: 0.93,
    voiceDb: 2.10,
    residueDb: -13.00,
    restGapLu: -1.29,
    limitDb: 1.26,
  ),
  // The song ducks under whole held kicks: the kicks carry the drop.
  'Long zaag': MixRef(
    KickKind.long,
    KickPattern.straight,
    kickDb: 0.0,
    hitK: 5.00,
    voiceDb: 5.12,
    residueDb: -13.00,
    restGapLu: -1.78,
    limitDb: 1.30,
  ),
  // (Uptempo's, whose kick it played before it had its own.)
  kMixUpStyle: MixRef(
    KickKind.zaag,
    KickPattern.straight,
    kickDb: 0.0,
    hitK: 3.01,
    voiceDb: 4.46,
    residueDb: -13.00,
    restGapLu: -1.69,
    limitDb: 1.03,
  ),
  // (Mix up's: a kick that is as loud and as hard.)
  kIndustrialStyle: MixRef(
    KickKind.zaag,
    KickPattern.straight,
    kickDb: 0.0,
    hitK: 3.01,
    voiceDb: 4.46,
    residueDb: -13.00,
    restGapLu: -1.69,
    limitDb: 1.03,
  ),
  // (Mix up's too.)
  kKrachStyle: MixRef(
    KickKind.zaag,
    KickPattern.straight,
    kickDb: 0.0,
    hitK: 3.01,
    voiceDb: 4.46,
    residueDb: -13.00,
    restGapLu: -1.69,
    limitDb: 1.03,
  ),
  // Last, so the fallback for hand-made slow straight options stays
  // Slowtempo's.
  'Latin zaag': MixRef(
    KickKind.slow,
    KickPattern.straight,
    kickDb: 0.0,
    hitK: 4.80,
    voiceDb: 8.42,
    residueDb: -13.00,
    restGapLu: -2.17,
    limitDb: 0.52,
  ),
};

/// [o]'s reference: its style's, unless its kicks or rhythm were changed
/// by hand since; then (or with no style) the style with the same kind of
/// kick, preferably the same rhythm too.
MixRef mixRefFor(ZaagOptions o) {
  final kind = o.kickKind;
  final own = mixRefs[arrangeStyle(o.style)];
  // (The tekk styles had straight kicks before their groove of four bars:
  // edits from then, and older kicks, keep the balance they had.)
  // (The rhythms of a flavor stand in for its style's own.)
  bool plays(MixRef r) =>
      o.ownGroove ||
      r.pattern == o.pattern ||
      r.pattern.fourBars && o.pattern == KickPattern.straight;
  if (own != null && own.kind == kind && plays(own)) return own;
  MixRef? best;
  var bestScore = -1;
  for (final r in mixRefs.values) {
    final score = (r.kind == kind ? 2 : 0) + (plays(r) ? 1 : 0);
    if (score > bestScore) {
      best = r;
      bestScore = score;
    }
  }
  return best!;
}

/// Percussion turned up [db] past its normal range, in place: louder in its
/// body, its peaks where they were at the end of that range. (Peaks over the
/// kicks' made the master turn the whole edit down.) What is rounded off
/// starts just under the peaks and reaches down to all of it at 3 dB, so a
/// little more is never quieter.
void _denser(Float32List x, double db) {
  var peak = 0.0;
  for (final v in x) {
    peak = math.max(peak, v.abs());
  }
  final most = peak * math.pow(10, -db / 20);
  if (most <= 0) return;
  final knee = most * math.max(0.0, 1 - db / 3), room = most - knee;
  for (var i = 0; i < x.length; i++) {
    final over = x[i].abs() - knee;
    if (over <= 0) continue;
    final e = math.exp(-2 * over / room);
    x[i] = x[i].sign * (knee + room * (1 - e) / (1 + e));
  }
}

/// The style whose voice the synthesized kicks of [o] have in an edit whose
/// kicks [engine] makes: its own, or Hardtekk's where the kick type was set
/// to tekk in a style that has another kick (from P4.3 on: before, the kick
/// type changed no synthesized kick).
String kickVoiceOf(ZaagOptions o, KickEngine engine, KickSound3 sound) =>
    refOfStyle(o.style) == null &&
        o.kickKind == KickKind.tekk &&
        mixRefs[arrangeStyle(o.style)]?.kind != KickKind.tekk &&
        !o.growls &&
        !o.longVoiced &&
        sound == KickSound3.style &&
        engine.forStyle(kTekkStyle).ownTekk
    ? kTekkStyle
    : o.style;

/// K-weighting (ITU-R BS.1770, the loudness meters' ear): +4 dB above
/// 1.7 kHz, rolled off under 38 Hz.
List<_Biquad> _kWeight(int sr) => [
  _Biquad.highShelf(1681.97, 0.7072, 4.0, sr),
  _Biquad.highpass(38.135, 0.5003, sr),
];

/// Fourth-order (two Butterworth sections each side) band [lo]-[hi] Hz.
List<_Biquad> _band(double lo, double hi, int sr) => [
  _Biquad.highpass(lo, 0.707, sr),
  _Biquad.highpass(lo, 0.707, sr),
  _Biquad.lowpass(hi, 0.707, sr),
  _Biquad.lowpass(hi, 0.707, sr),
];

/// Mean power (dB) of [x] through the filters [chain] makes, over the frame
/// ranges [spans]. [mid]: the centre (L+R)/2; else both channels added, as
/// loudness meters do. Each span gets fresh filters started [pre] frames
/// early, so they have settled.
double _spansDb(
  Float32List x,
  List<(int, int)> spans,
  List<_Biquad> Function() chain, {
  required bool mid,
  int pre = 0,
  double gain = 1,
}) {
  final frames = x.length ~/ 2;
  var ss = 0.0;
  var n = 0;
  for (final (a, b) in spans) {
    final fs = chain();
    final e = math.min(b, frames);
    for (var i = math.max(0, a - pre); i < e; i++) {
      if (mid) {
        var v = (x[2 * i] + x[2 * i + 1]) * 0.5;
        for (final f in fs) {
          v = f.run(0, v);
        }
        if (i >= a) ss += v * v;
      } else {
        for (var c = 0; c < 2; c++) {
          var v = x[2 * i + c].toDouble();
          for (final f in fs) {
            v = f.run(c, v);
          }
          if (i >= a) ss += v * v;
        }
      }
      if (i >= a) n++;
    }
  }
  if (n == 0) return -100;
  return 10 * math.log(ss * gain * gain / n + 1e-20) / math.ln10;
}

/// Per-frame K-weighted power (left + right) of [x]. [into]: where it goes, for
/// one the caller has at hand.
Float32List _kPower(Float32List x, int sr, {Float32List? into}) {
  final frames = x.length ~/ 2;
  final p = into ?? Float32List(frames);
  // (Both filters at once, one channel after the other: every edit goes
  // through this a few times.)
  final [f, g] = _kWeight(sr);
  final fb0 = f.b0, fb1 = f.b1, fb2 = f.b2, fa1 = f.a1, fa2 = f.a2;
  final gb0 = g.b0, gb1 = g.b1, gb2 = g.b2, ga1 = g.a1, ga2 = g.a2;
  final left = Float64List(math.min(frames, 4096));
  final state = Float64List(12);
  for (var from = 0; from < frames; from += left.length) {
    final n = math.min(left.length, frames - from);
    for (var c = 0; c < 2; c++) {
      final o = 6 * c;
      var x1 = state[o], x2 = state[o + 1];
      var y1 = state[o + 2], y2 = state[o + 3];
      var z1 = state[o + 4], z2 = state[o + 5];
      for (var j = 0, i = 2 * from + c; j < n; j++, i += 2) {
        final v = x[i];
        final y = fb0 * v + fb1 * x1 + fb2 * x2 - fa1 * y1 - fa2 * y2;
        final z = gb0 * y + gb1 * y1 + gb2 * y2 - ga1 * z1 - ga2 * z2;
        x2 = x1;
        x1 = v;
        y2 = y1;
        y1 = y;
        z2 = z1;
        z1 = z;
        if (c == 0) {
          left[j] = z * z;
        } else {
          p[from + j] = left[j] + z * z;
        }
      }
      state[o] = x1;
      state[o + 1] = x2;
      state[o + 2] = y1;
      state[o + 3] = y2;
      state[o + 4] = z1;
      state[o + 5] = z2;
    }
  }
  return p;
}

/// The value of [v] that [n] others come before in order. It puts [v] in some
/// other order.
double nthSmallest(Float32List v, int n) {
  var from = 0, to = v.length - 1;
  while (from < to) {
    final pivot = v[(from + to) >> 1];
    var i = from, j = to;
    while (i <= j) {
      while (v[i] < pivot) {
        i++;
      }
      while (v[j] > pivot) {
        j--;
      }
      if (i <= j) {
        final x = v[i];
        v[i++] = v[j];
        v[j--] = x;
      }
    }
    if (n <= j) {
      to = j;
    } else if (n >= i) {
      from = i;
    } else {
      break;
    }
  }
  return v[n];
}

/// Loudness (dB) of the frames of [p] (per-frame power) that [take] picks,
/// gated like a loudness meter: 400 ms blocks, quiet blocks (under -70 dB
/// or 10 dB under the mean) left out, so silences and stops don't count.
double _gatedDb(Float32List p, int sr, bool Function(int i) take) {
  final len = (0.4 * sr).round();
  final blocks = <double>[];
  var s = 0.0;
  var n = 0;
  for (var i = 0; i < p.length; i++) {
    if (!take(i)) continue;
    s += p[i];
    if (++n == len) {
      blocks.add(10 * math.log(s / n + 1e-20) / math.ln10);
      s = 0;
      n = 0;
    }
  }
  double meanDb(Iterable<double> bs) {
    var e = 0.0;
    var k = 0;
    for (final b in bs) {
      e += math.pow(10, b / 10);
      k++;
    }
    return k == 0 ? -100 : 10 * math.log(e / k) / math.ln10;
  }

  final loud = blocks.where((b) => b > -70);
  final rel = meanDb(loud) - 10;
  return meanDb(loud.where((b) => b > rel));
}

/// Mean of [p] (per-frame power) over [spans], dB.
double _powerDb(Float32List p, Iterable<(int, int)> spans) {
  var s = 0.0;
  var n = 0;
  for (final (a, b) in spans) {
    for (var i = math.max(0, a); i < math.min(b, p.length); i++) {
      s += p[i];
      n++;
    }
  }
  return n == 0 ? -100 : 10 * math.log(s / n + 1e-20) / math.ln10;
}

/// For each corner in [corners]: how much of the song's 30-130 Hz power
/// inside [where] a 12 dB/octave high-pass there lets through, dB (power
/// weighted by the filter's response, from a long-window spectrum).
/// Null when the parts are too short to measure.
List<double>? bassResidue(
  Float32List x,
  int sr,
  List<Section> where,
  List<double> corners,
) {
  // Down to about 1 kHz first (a 4th-order low-pass at 250 Hz keeps the
  // folded-down highs 40 dB under), then 1024-point windows: ~1 Hz bins.
  final spec = _lowSpectrum(
    x,
    sr,
    where,
    dec: math.max(1, sr ~/ 1000),
    lpHz: 250,
    n: 1024,
  );
  if (spec == null) return null;
  final out = <double>[];
  for (final fc in corners) {
    final db = _passedDb(spec, 30, 130, fc);
    if (db == null) return null;
    out.add(db);
  }
  return out;
}

/// The spectrum the music's body (130-300 Hz) is measured on: about
/// 2 kHz after a low-pass at 700 Hz, so the band stays flat.
(Float64List, double)? _bodySpectrum(
  Float32List x,
  int sr,
  List<Section> where,
) => _lowSpectrum(
  x,
  sr,
  where,
  dec: math.max(1, sr ~/ 2000),
  lpHz: 700,
  n: 2048,
);

/// Power spectrum (summed over 50%-overlapping Hann windows of [n] points)
/// of the centre of [x] inside [where], after a 4th-order low-pass at
/// [lpHz] and taking every [dec]th sample; with the bin width in Hz. Null
/// when the parts are too short for one window.
(Float64List, double)? _lowSpectrum(
  Float32List x,
  int sr,
  List<Section> where, {
  required int dec,
  required double lpHz,
  required int n,
}) {
  final fft = Fft(n);
  final re = Float64List(n), im = Float64List(n);
  final win = Float64List(n);
  for (var i = 0; i < n; i++) {
    win[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  }
  final pow = Float64List(n ~/ 2);
  var windows = 0;
  final frames = x.length ~/ 2;
  for (final s in where) {
    final a = math.max(0, (s.start * sr).round());
    final b = math.min(frames, (s.end * sr).round());
    if (b - a < n * dec) continue;
    final lp = [
      _Biquad.lowpass(lpHz, 0.707, sr),
      _Biquad.lowpass(lpHz, 0.707, sr),
    ];
    final d = Float64List((b - a) ~/ dec);
    for (var i = a; i < a + d.length * dec; i++) {
      var v = (x[2 * i] + x[2 * i + 1]) * 0.5;
      for (final f in lp) {
        v = f.run(0, v);
      }
      if ((i - a) % dec == 0) d[(i - a) ~/ dec] = v;
    }
    for (var o = 0; o + n <= d.length; o += n ~/ 2) {
      for (var i = 0; i < n; i++) {
        re[i] = d[o + i] * win[i];
        im[i] = 0;
      }
      fft.run(re, im);
      for (var k = 0; k < n ~/ 2; k++) {
        pow[k] += re[k] * re[k] + im[k] * im[k];
      }
      windows++;
    }
  }
  if (windows == 0) return null;
  return (pow, sr / dec / n);
}

/// Share (dB) of the [lo]-[hi] Hz power in [spec] that a 12 dB/octave
/// high-pass at [fc] lets through.
double? _passedDb((Float64List, double) spec, double lo, double hi, double fc) {
  final (pow, bin) = spec;
  var total = 0.0, left = 0.0;
  for (var k = (lo / bin).ceil(); k <= (hi / bin).floor(); k++) {
    final r4 = math.pow(k * bin / fc, 4);
    total += pow[k];
    left += pow[k] * r4 / (1 + r4);
  }
  if (total <= 0) return null;
  return 10 * math.log(left / total) / math.ln10;
}

/// Kick track RMS over the song's, in dB, at "Kick level" 0. Kicks carry
/// most of their energy in the low end, so this sounds balanced; the first
/// version sat about 12 dB over the song, which buried it.
const _kickRef = 7.0;

/// Styles slower than this use the slow kicks (long tails), faster ones
/// the regular uptempo / zaag kicks.
const slowKickBpm = 140.0;

/// [x] (interleaved stereo) with a presence boost around 1.9 kHz: plus [k]
/// times its band-pass there (1.2-3 kHz wide), 20·log10(1 + [k]) dB at
/// 1.9 kHz.
Float32List snareBright(Float32List x, double k, int sr) {
  final out = Float32List.fromList(x);
  if (k <= 0) return out;
  for (var c = 0; c < 2; c++) {
    final bp = _Biquad.bandpass(1900, 0.7, sr);
    for (var i = c; i < x.length; i += 2) {
      out[i] += k * bp.run(0, x[i]);
    }
  }
  return out;
}

/// [snareBright] on [track] (interleaved stereo, in place) from [start] to
/// [end] s and the half second after (the last hits' ring), eased in and
/// out over 10 ms.
void brightenSpan(
  Float32List track,
  int sr,
  double start,
  double end,
  double k,
) {
  final frames = track.length ~/ 2;
  final a = (start * sr).round().clamp(0, frames);
  final b = ((end + 0.5) * sr).round().clamp(0, frames);
  final ease = math.max(1, (0.01 * sr).round());
  for (var c = 0; c < 2; c++) {
    final bp = _Biquad.bandpass(1900, 0.7, sr);
    for (var i = a; i < b; i++) {
      final w = math.min(1.0, math.min(i - a, b - 1 - i) / ease);
      track[2 * i + c] += w * k * bp.run(0, track[2 * i + c]);
    }
  }
}

/// [x] (interleaved stereo, in place) dipped around 1.9 kHz (1.2-3 kHz
/// wide) under each snare at [times] (seconds from [x]'s start): minus
/// [k] times its band-pass there (20·log10(1 - [k]) dB at 1.9 kHz), 5 ms
/// in before the hit, held 70 ms, back over 60 ms. The song and kicks make
/// room for a drop's snare in its band (see [kSnareDipMaxDb]).
void snareDip(Float32List x, int sr, List<double> times, double k) {
  final frames = x.length ~/ 2;
  if (k <= 0 || times.isEmpty || frames == 0) return;
  final env = Float32List(frames);
  for (final t in times) {
    final a = ((t - 0.005) * sr).floor(), b = ((t + 0.13) * sr).ceil();
    for (var i = math.max(0, a); i < math.min(frames, b); i++) {
      final d = i / sr - t;
      final w = d < 0
          ? 1 + d / 0.005
          : d < 0.07
          ? 1.0
          : 1 - (d - 0.07) / 0.06;
      env[i] = math.max(env[i], k * w.clamp(0.0, 1.0));
    }
  }
  for (var c = 0; c < 2; c++) {
    final bp = _Biquad.bandpass(1900, 0.7, sr);
    for (var i = 0; i < frames; i++) {
      final y = bp.run(0, x[2 * i + c]);
      x[2 * i + c] -= env[i] * y;
    }
  }
}

/// The deepest [snareDip]: 10 dB at 1.9 kHz.
const kSnareDipMaxK = 0.684;

/// Whether the live sound of [plan] can be made beside the edit (see
/// [renderZaag]). Not where a percussion snare may dip the kicks ([snareDip])
/// and a later step hears them alone: the press, and the one that keeps the
/// kicks of the breaks under the song. The edit has them there as they were
/// before the dip, its live sound as they are after it.
bool bedBeside(ZaagPlan plan) =>
    !plan.perc.any((h) => h.voice == PercVoice.snare) ||
    !plan.hits.any((h) {
      final mix = plan.flavorOf(h)?.mix;
      return mix?.pressK != null || mix?.breakUnder != null;
    });

/// How loud the mixer plays what the mix adds to the song: the kicks, and with
/// the song its percussion and sound FX.
/// [kickFx]: the effects on the kicks, played on them in place.
typedef MixLevels = ({
  GainCurve kicks,
  GainCurve song,
  void Function(Float32List kicks)? kickFx,
});

/// Mixes the kicks into [music] (interleaved stereo at [sr]), in place.
///
/// [adaptiveMix] (on in the app) fits the mix to the song: the high-pass
/// under the kicks, a mid cut and the level of the kicks, the master level
/// against the limiter and the level of the parts without kicks are each
/// steered toward how the reference song comes out in this style (see
/// [MixRef]). Off, every song gets the same fixed mix.
///
/// [percFor] gives the sound of each of the plan's percussion hits (see
/// [percKit]); null leaves the layer out (and the edit exactly as without
/// one).
///
/// [bassOf] says which hits bring a bass of their own (no sine sub is
/// laid under those). [noteHz] gives the note a long kick ([KickHit.hold]) is held on, Hz (see
/// [holdHz]); null: its kick's own tail's.
///
/// [sfx] holds the sound FX hits, summed after the level corrections and
/// before the limiter (see [mixSfxLayer]); null or empty leaves the edit
/// exactly as without them. Its report is set.
RenderStats renderZaag(
  Float32List music,
  int sr,
  ZaagPlan plan,
  Float32List Function(KickHit h) kickFor,
  ZaagOptions o, {
  double? Function(KickHit h)? noteHz,
  // The kick engine's own kick held for [h] (see [HeldKick]); null: none.
  Float32List? Function(KickHit h, double hz, int frames, double pulse)?
  heldKick,
  bool Function(KickHit h)? bassOf,
  bool adaptiveMix = true,
  Float32List Function(PercHit h)? percFor,
  // --- Sound FX (zaag_sfx) ---
  SfxLayer? sfx,
  // --- end Sound FX ---
  // The same mix without the kicks themselves (everything else as with
  // them: the song ducked, filtered and levelled, the percussion, the
  // master): what the editor plays its live kicks over. The kicks are in it
  // up to the limiter, so every level is the edit's.
  bool bed = false,
  // The percussion as a drummer plays it (see [percHand]).
  bool byHand = false,
  // Gets that one as well, made beside the mix with the kicks: all but the last
  // steps are the same for both. Only where [bedBeside] says so. It fails for
  // itself: then it is not called.
  void Function(Float32List bed)? onBed,
  // The song's singing, for playing it over the kicks ([VoiceLift]); null:
  // it stays as it is.
  SongVoice? voice,
  // How far the song comes up ([SongPlace]), as another render of it found;
  // null: measured here.
  SongLift? songLift,
  // The mixer's volumes, in the second pass of a mix that has any (see
  // [MixTape]): the [music] and the [voice] come turned already.
  MixLevels? levels,
}) {
  final frames = music.length ~/ 2;
  final both = bed || onBed != null;
  // The percussion layer: does the song already play a dembow snare in the
  // drops (read before anything changes the song)? Then the layer's snare
  // goes down, so it doesn't double the song's own.
  final percOn = percFor != null && plan.perc.isNotEmpty;
  final latinPerc = plan.perc.any((h) => h.voice.latin);
  final dembowRatio = percOn && latinPerc
      ? taped(() => songDembowRatio(music, sr, plan.percBars))
      : 0.0;
  final songDembow = dembowRatio > kSongDembowRatio;
  // A kit's backbeat and hats go down in the drops of a song that plays
  // its own (see [songKitParts]).
  final songKit = percOn && plan.perc.any((h) => !h.voice.latin)
      ? taped(() => songKitParts(music, sr, plan.percBars))
      : null;
  // A lead-in snare plays only where the song is near the level of the
  // drop it leads into (see [audibleLeadIns]; read before anything changes
  // the song).
  final percHits = percOn
      ? taped(
          () => audibleLeadIns(
            plan.perc,
            plan.kickSections,
            music,
            sr,
            plan.barSec,
          ),
        )
      : plan.perc;
  // The music's mute, gate, level ramps and duck per frame, for the
  // percussion (it sits in the music: silent where the music is, quiet with
  // a quiet intro, ducked like its top end).
  final percEnv = percOn ? Float32List(frames) : null;
  // The same without the duck, for the kit voices that play with the kicks
  // (the backbeat, its fills and rolls, the crash): ducked under the kick
  // they sit on, they would only lose their attack.
  final percEnvKick = songKit != null ? Float32List(frames) : null;
  // --- Sound FX (zaag_sfx) ---
  // The music's duck per frame, for the sound FX.
  final sfxDuck = sfx == null || sfx.isEmpty ? null : Float32List(frames);
  // --- end Sound FX ---
  final sections = plan.kickSections.isEmpty
      ? [Section(0, frames / sr)]
      : plan.kickSections;
  final ref = adaptiveMix ? mixRefFor(o) : null;
  // The breaks' level under the drops (DJ mode: 3 LU under at least).
  double restGapOf(MixRef r) =>
      o.djMode ? math.min(r.restGapLu, -3.0) : r.restGapLu;

  // 1. Music level: about -15 dBFS RMS where the kicks play.
  final musicDb = taped(() => _rmsDb(music, sections, sr));
  final musicGain = math
      .pow(10, (-15 - musicDb) / 20)
      .toDouble()
      .clamp(0.1, 8.0);

  // The breaks: the parts without kicks between two kick sections (over
  // 0.5 s). The intro and the outro are not breaks.
  final secOrder = [...plan.kickSections]
    ..sort((x, y) => x.start.compareTo(y.start));
  final breaks = <Section>[
    for (var k = 0; k + 1 < secOrder.length; k++)
      if (secOrder[k + 1].start - secOrder[k].end > 0.5)
        Section(secOrder[k].end, secOrder[k + 1].start),
  ];
  // A break at least half covered by the plan's loud breaks (as loud as
  // the drops around it: the build needs the room) is never lifted, and
  // its level correction can only cut it (step 4).
  final breakLoud = [
    for (final b in breaks)
      plan.loudBreaks.fold(
            0.0,
            (s, l) =>
                s +
                math.max(
                  0.0,
                  math.min(b.end, l.end) - math.max(b.start, l.start),
                ),
          ) >=
          0.5 * (b.end - b.start),
  ];
  // The lift of each break over the music (the part of +3 dB that sits
  // over 1.0): +3 dB (today's 1.41) for a break 4 dB or more under the
  // drops, less the closer it comes to them, none within 1 dB. The kicks
  // add a lot of level to the drops; a quiet breakdown would fall away
  // after mastering, a loud one already holds up.
  const lift3 = 0.41;
  double liftFor(Section s) {
    final own = taped(() => _rmsDb(music, [s], sr));
    final db = 3 * ((musicDb - own - 1) / 3).clamp(0.0, 1.0);
    return lift3 * (math.pow(10, db / 20) - 1) / (math.pow(10, 3 / 20) - 1);
  }

  // (A short break in a drop is a breath, not another part: 4 dB more.)
  final shortBreaks = o.shortBreaks && kShortBreakStyles.contains(o.style);
  final breakLift = [
    for (var k = 0; k < breaks.length; k++)
      if (breakLoud[k])
        0.0
      else if (shortBreaks &&
          breaks[k].end - breaks[k].start < 21 * plan.kickBeat)
        (1 + liftFor(breaks[k])) * 1.6 - 1
      else
        liftFor(breaks[k]),
  ];
  // The intro and the outro by the same rule, each on its own: an intro
  // as loud as the drops lifted by 3 dB only feeds the limiter. (Under
  // half a second, or no kicks at all: the plain +3 dB.)
  double edgeLift(double a, double b) =>
      b - a < 0.5 ? lift3 : liftFor(Section(a, b));
  final introLift = secOrder.isEmpty
      ? lift3
      : edgeLift(0, secOrder.first.start);
  final outroLift = secOrder.isEmpty
      ? lift3
      : edgeLift(secOrder.last.end, frames / sr);
  // Which of the two a frame outside the breaks takes: before the middle of
  // the first kick section, the intro's.
  final introUntil = secOrder.isEmpty
      ? 0.0
      : (secOrder.first.start + secOrder.first.end) / 2;
  final outroFrom = secOrder.isEmpty
      ? double.infinity
      : math.max(introUntil, (secOrder.last.start + secOrder.last.end) / 2);
  // Drop openings, mid-drop breakdowns and kick teases play the kicks (or
  // the song) differently on purpose: they stay out of the level
  // measurements, as the kick stops do.
  final hits = plan.hits;
  // A long kick has far more level than the kicks around it: measured with
  // them, it would turn every other kick of the edit down. (Left in when
  // there are hardly any others to measure.)
  final long = [
    for (final h in hits)
      if (h.hold != null && !plan.ownHold(h)) Section(h.t, h.t + h.maxLen),
  ];
  final plain = long.isEmpty
      ? 0
      : hits
            .where(
              (h) =>
                  h.duck > 0 &&
                  (h.hold == null || plan.ownHold(h)) &&
                  !choppedKick(h) &&
                  !long.any((s) => h.t >= s.start - 1e-3 && h.t < s.end - 1e-3),
            )
            .length;
  final unusual = <Section>[
    for (final op in plan.openers) Section(op.start, op.end),
    ...plan.breakdowns,
    ...plan.teases,
    if (plain >= 8) ...long,
  ];
  bool isUnusual(double a, double b) =>
      unusual.any((s) => b > s.start && a < s.end);
  // The kick sections without them (all of them if nothing is left).
  final cut = [for (final s in sections) ..._cutOut(s, unusual)];
  final measured = unusual.isEmpty || cut.isEmpty ? sections : cut;

  // 2. High-pass under the kicks (ramped in over a kick beat), sidechain
  //    ducking after every hit, short stop before each drop.
  //    The corner follows the song's bass: songs whose bass sits higher
  //    (around 100 Hz instead of 50) leave more of it under a 150 Hz
  //    high-pass, and it rumbles against the kick. Take the lowest corner
  //    (150-260 Hz) that leaves no more than the reference does; going
  //    higher than needed thins the music's body. (Running the filter
  //    twice instead cleared more bass but took 5-6 dB off the body,
  //    against 2-4 dB for the higher corner, which already keeps the
  //    kicks' low end 13 dB over the song's on the hits.)
  final corners = [for (var f = 150; f <= 260; f += 10) f.toDouble()];
  final residue = plan.kickSections.isEmpty
      ? null
      : taped(() => bassResidue(music, sr, plan.kickSections, corners));
  // What the high-pass costs the music's body (for the stats).
  final body = plan.kickSections.isEmpty
      ? null
      : taped(() => _bodySpectrum(music, sr, plan.kickSections));
  var hpAt = 0;
  if (ref != null && residue != null) {
    while (hpAt < corners.length - 1 && residue[hpAt] > ref.residueDb) {
      hpAt++;
    }
  }
  final hpHz = corners[hpAt];
  final hp = _Biquad.highpass(hpHz, 0.707, sr);
  final ramp = plan.kickBeat;
  // Last-kick ending: the music fades out under the final kick's ring
  // from [cutT] over [cutLen] (see cutAt below).
  final cutT = o.ending == Ending.lastKick || plan.endsOnKick
      ? plan.endTime
      : null;
  final cutLen = kLastKickFadeBars * plan.barSec;
  double weight(double t) {
    // (The high-pass stays on under that fade: the song's own bass and
    // kick drum would come back under the ring, on whatever chord the
    // song plays next.)
    if (cutT != null && t >= cutT) return 1;
    for (final s in plan.kickSections) {
      if (t >= s.start - ramp && t < s.end + ramp * 0.5) {
        if (t < s.start) return (t - (s.start - ramp)) / ramp;
        if (t >= s.end) return 1 - (t - s.end) / (ramp * 0.5);
        return 1;
      }
    }
    return 0;
  }

  // How much of the song keeps its own bass under the kicks
  // ([ZaagPlan.ownBass], 10 ms edges): 0 everywhere else.
  double ownBass(double t) {
    for (final s in plan.ownBass) {
      if (t < s.start - 0.01 || t >= s.end + 0.01) continue;
      if (t < s.start) return (t - (s.start - 0.01)) / 0.01;
      if (t >= s.end) return 1 - (t - s.end) / 0.01;
      return 1;
    }
    return 0;
  }

  // The Latin chops program's holes longer than a beat
  // ([ZaagPlan.kickFree]): no kick sounds there, so the song's bass comes
  // back ([kKickFreeBass]), in over 20 ms after the hole starts (the last
  // kick's gate has faded) and out over the 20 ms before it ends (the next
  // kick finds the high-pass in place).
  // Elsewhere, where the kicks rest for most of a beat (after a long kick,
  // in a stop), the whole song does: with only its low end gone, what is
  // left of its own kick drum there is a falling "pew".
  // (The Latin chops have holes of their own, set by their reference.)
  final chopStyle = styleGroupOf(o, o) == StyleGroup.latin;
  final rests = [
    if (plan.kickFree.isEmpty && !chopStyle)
      for (final (i, h) in hits.indexed)
        if (i + 1 < hits.length)
          () {
            var from = math.min(h.t + h.maxLen, hits[i + 1].t);
            for (final p in plan.pauses) {
              if (p.cutKicks && p.start > h.t && p.start < from) from = p.start;
            }
            return Section(from, hits[i + 1].t);
          }(),
  ];
  final freeSpans = [
    for (final s in plan.kickFree)
      if (s.end - s.start > plan.barSec / 4 + 1e-3) s,
    for (final s in rests)
      if (s.end - s.start > 0.7 * plan.kickBeat) s,
  ];
  final freeShare = plan.kickFree.isEmpty ? 1.0 : kKickFreeBass;
  var freeAt = 0;
  double freeBass(double t) {
    while (freeAt < freeSpans.length && freeSpans[freeAt].end <= t) {
      freeAt++;
    }
    if (freeAt >= freeSpans.length) return 0;
    final s = freeSpans[freeAt];
    if (t < s.start) return 0;
    const edge = 0.02;
    return freeShare *
        math.min(
          ((t - s.start) / edge).clamp(0.0, 1.0),
          ((s.end - t) / edge).clamp(0.0, 1.0),
        );
  }

  // The tekk beat: whether the main style plays it, and whether a hit is one.
  // (Or its flavors: [own], in [rule] how they sit in the mix.)
  final tekk = o.playsTekk(o);
  final own = o.ownKickOf(o);
  final rule = tekk
      ? kTekkMix
      : own == null
      ? null
      : flavorMix(plan, [for (final f in own.flavors) f.id]);
  // Latin zaag in phrases: pressed into one with the song. (Not where other
  // styles play too.)
  final phrased =
      rule == null &&
      o.phrasesIn(o) &&
      plan.scriptParts.every((p) => o.phrasesIn(p.o));
  // Where the kicks of a style that keeps the song level stop inside a drop, and
  // how far the song comes up there by itself.
  final kickStops = <KickStop>[
    if (rule?.songOver != null)
      for (final s in sections)
        for (final (i, h) in hits.indexed)
          if (h.t >= s.start - 1e-3 && h.t < s.end - 1e-3 && h.maxLen > 0)
            if ((
                  h.t + h.maxLen,
                  i + 1 < hits.length ? math.min(hits[i + 1].t, s.end) : s.end,
                )
                case (final a, final b)
                when b - a >= kGapMinBeats * plan.kickBeat)
              (
                under: math.max(s.start, a - 4 * plan.kickBeat),
                start: a,
                end: b,
              ),
  ];
  final stopsWere = stopRises(music, sr, kickStops);
  final leads = rule?.leadDb != null;
  // The song makes room for the kicks its own way ([makeSongRoom]).
  final shapes = rule?.shapesSong ?? false;
  // The drops, each with the kick that rings on after it (that is one more kick
  // of the drop, and as loud), and the ones the song makes room in.
  final allDrops = [
    if (shapes || phrased)
      for (final (i, s) in sections.indexed)
        () {
          final next = i + 1 < sections.length
              ? sections[i + 1].start
              : double.infinity;
          for (final h in hits) {
            if (h.t < s.end - 1e-3 || h.t >= s.end + 0.5 * plan.kickBeat) {
              continue;
            }
            if (h.t >= next - 1e-3 || h.maxLen < plan.kickBeat) continue;
            if (plan.flavorOf(h) == null) continue;
            return DropSpan(s.start, s.end, math.min(next, h.t + h.maxLen));
          }
          return DropSpan(s.start, s.end);
        }(),
  ];
  final drops = [
    for (final d in allDrops)
      if (hits.any(
        (h) =>
            h.t >= d.start - 1e-3 &&
            h.t < d.end - 1e-3 &&
            (plan.flavorOf(h)?.mix.shapesSong ?? false),
      ))
        d,
  ];
  // How much of a drop there is at [t] (asked in time order).
  var dropAt = 0;
  double inDrop(double t) {
    while (dropAt < drops.length && t >= drops[dropAt].gone) {
      dropAt++;
    }
    return dropAt < drops.length ? drops[dropAt].at(t) : 0;
  }

  ZaagOptions styleAt(double t) {
    ScriptPart? part;
    for (final p in plan.scriptParts) {
      if (part == null || p.startSec <= t + 0.01) part = p;
    }
    return part?.o ?? o;
  }

  bool tekkHit(KickHit h) => h.hold == null && o.playsTekk(styleAt(h.t));

  final release = plan.kickBeat * 0.8;
  const pre = 0.003; // duck starts just before the kick
  var hi = 0;
  // The held shape ([Pump.hold], [ZaagPlan.holdSpans]): all the way down
  // for [kHoldDuck] of a kick beat, then back up in a straight line until
  // [kHoldRelease] of it.
  final held = [
    for (final h in hits)
      plan.holdSpans.any((s) => h.t >= s.start && h.t < s.end),
  ];
  // (See [kTekkDuckStay].)
  final stays = [
    for (final h in hits)
      h.hold != null
          ? 0.0
          : plan.flavorOf(h)?.mix.duckStay ??
                (tekkHit(h) ? kTekkDuckStay : 0.0),
  ];
  final holdEnd = plan.kickBeat * kHoldDuck;
  final holdRelease = plan.kickBeat * kHoldRelease;
  // The last hit that ducks (rolling 16ths between the beats don't): its
  // release keeps running under the hits after it.
  var lastDuck = hits.isNotEmpty && hits[0].duck > 0 ? 0 : -1;
  final longPump = LongPump.of(plan);
  double duck(double t) {
    while (hi < hits.length - 1 && hits[hi + 1].t - pre <= t) {
      hi++;
      if (hits[hi].duck > 0) lastDuck = hi;
    }
    var g = 1.0;
    final lo = math.max(0, hi - 1);
    for (
      var k = lastDuck >= 0 && lastDuck < lo ? lastDuck : lo;
      k <= math.min(hits.length - 1, hi + 1);
      k++
    ) {
      if (k < lo && k != lastDuck) continue;
      final h = hits[k];
      final d = t - h.t;
      double env;
      if (d < -pre) {
        continue;
      } else if (d < 0) {
        env = (d + pre) / pre;
      } else if (held[k]) {
        if (d < holdEnd) {
          env = 1;
        } else if (d < holdRelease) {
          env = 1 - (d - holdEnd) / (holdRelease - holdEnd);
        } else {
          continue;
        }
      } else if (d < release || stays[k] > 0 && d < h.maxLen) {
        final x = math.max(0.0, 1 - d / release);
        env = stays[k] > 0 && d < h.maxLen ? math.max(x * x, stays[k]) : x * x;
      } else {
        continue;
      }
      g = math.min(g, math.max(0.0, 1 - h.duck * env));
    }
    return longPump == null ? g : math.min(g, longPump.gainAt(t));
  }

  // How far the song is down in the drops it makes room in: the same all
  // through, and as much as the kicks would duck it on the whole. (So nothing
  // around the drops gets louder or quieter for it.)
  final evenDuck = () {
    var s = 0.0;
    var n = 0;
    for (final d in drops) {
      for (var t = d.start; t < d.end; t += 0.002) {
        final g = duck(t);
        s += g * g;
        n++;
      }
    }
    hi = 0;
    lastDuck = hits.isNotEmpty && hits[0].duck > 0 ? 0 : -1;
    return n == 0 ? 1.0 : math.sqrt(s / n);
  }();

  // Last-kick ending: the usual short stop just before the final kick,
  // then the music fades out under its ring over [kLastKickFadeBars] (like
  // a fader), so the edit never stops dead under it ([cutT], [cutLen]).
  double cutAt(double t) {
    if (cutT == null || t < cutT) return 1;
    if (t >= cutT + cutLen) return 0;
    final x = 1 - (t - cutT) / cutLen;
    return x * x;
  }

  // (Not before a drop the music runs straight into.)
  final stops = [
    for (final d in plan.dropTimes)
      if (!plan.throughDrops.any((x) => (x - d).abs() < 1e-6)) d,
    if (cutT != null && o.dropStops) cutT,
  ];

  double stop(double t) {
    for (final d in stops) {
      final a = d - plan.kickBeat * 0.5;
      if (t >= a - 0.01 && t < d) {
        // 10 ms fade down, music back at the drop.
        return t < a ? 1 - 0.9 * (t - (a - 0.01)) / 0.01 : 0.1;
      }
    }
    return 1;
  }

  // Music breaths: the whole song drops out for a beat at some phrase ends
  // (8 ms edges), so the next bar slams back in.
  double mute(double t) {
    for (final s in plan.muteSpans) {
      if (t < s.start - 0.008 || t >= s.end + 0.008) continue;
      if (t < s.start) return 1 - 0.9 * (t - (s.start - 0.008)) / 0.008;
      if (t >= s.end) return 0.1 + 0.9 * (t - s.end) / 0.008;
      return 0.1;
    }
    return 1;
  }

  // Where the music stops for a moment, by any of these.
  final quiet = [
    for (final d in stops) (d - plan.kickBeat * 0.5, d),
    for (final s in plan.muteSpans) (s.start, s.end),
    for (final p in plan.pauses)
      if (p.cutMusic) (p.start, p.end),
  ];

  // Build sweep: during the roll into a drop the music rises through a
  // high-pass (150 Hz -> 1.8 kHz), like a DJ filter build.
  double sweepHz(double t) {
    for (final s in plan.sweeps) {
      if (t >= s.start && t < s.end) {
        final u = (t - s.start) / (s.end - s.start);
        return 150 * math.pow(12, u * u).toDouble();
      }
    }
    return 0;
  }

  // Quiet intro: music level ramps.
  double levelAt(double t) {
    var g = 1.0;
    for (final l in plan.levels) {
      if (t >= l.start && t < l.end) g *= l.gainAt(t);
    }
    return g;
  }

  // Pauses: the music (or the kicks) fade out over 6 ms into each pause
  // and come back over 2 ms at its end (on the next kick).
  final pz = plan.pauses;
  var pi = 0;
  double gate(double t, bool kicks) {
    while (pi < pz.length && pz[pi].end <= t) {
      pi++;
    }
    for (var k = pi; k < pz.length && pz[k].start - 0.006 <= t; k++) {
      final p = pz[k];
      if (kicks ? !p.cutKicks : !p.cutMusic) continue;
      if (t < p.start) return (p.start - t) / 0.006;
      if (t < p.end - 0.002) return 0;
      if (t < p.end) return 1 - (p.end - t) / 0.002;
    }
    return 1;
  }

  // Filter ramps on the music: two one-pole sections (12 dB/octave),
  // starting from the signal itself when a ramp begins.
  final hpRamps = [
    for (final f in plan.filters)
      if (!f.lowPass) f,
  ];
  final lpRamps = [
    for (final f in plan.filters)
      if (f.lowPass) f,
  ];
  FilterRamp? active(List<FilterRamp> rs, double t) {
    for (final f in rs) {
      if (t >= f.start && t < f.end) return f;
    }
    return null;
  }

  // A high-pass followed (within 5 ms) by the next one hands its filter on:
  // no fade back to the unfiltered song at its end, and the next one keeps
  // the filter's state, so the bass does not come back in between.
  bool joins(FilterRamp a, FilterRamp b) => (b.start - a.end).abs() <= 0.005;
  final handsOn = {
    for (final f in hpRamps)
      if (hpRamps.any((g) => !identical(g, f) && joins(f, g))) f,
  };

  final hpX = Float64List(4), hpY = Float64List(4), lpY = Float64List(4);
  FilterRamp? lastHp, lastLp, prevHp;

  final swX = Float64List(4), swY = Float64List(4);
  double sweep(int c, double x, double fc) {
    final rc = 1 / (2 * math.pi * fc);
    final a = rc / (rc + 1 / sr);
    // Two one-pole high-passes in a row (12 dB/octave).
    var v = x;
    for (var st = 0; st < 2; st++) {
      final j = st * 2 + c;
      final y = a * (swY[j] + v - swX[j]);
      swX[j] = v;
      swY[j] = y;
      v = y;
    }
    return v;
  }

  // Vocals: the song's centre between 300 Hz and 5 kHz (where voices sit)
  // is lifted under the kicks by [ZaagOptions.vocalDb], and the ducking
  // pumps mostly the low end, so the voice doesn't dip with every kick.
  final vocalLift = math.pow(10, o.vocalDb / 20).toDouble() - 1;
  // (A voice turned down goes back only after the kicks are set: they would be
  // cut to make room for it.)
  final back = vocalLift < 0 ? Float32List(frames) : null;
  // (And one turned further up than [kVocalSetDb] gets the rest of it then.)
  final setLift = math.pow(10, kVocalSetDb / 20).toDouble() - 1;
  final vox = o.vocalDb == kVocalSetDb ? null : Float32List(frames);
  // The singing over the kicks: how much of it plays per frame (as the song
  // does there, but not ducked), added once the kicks are set.
  final ahead = voice == null || voice.isEmpty ? null : VoiceLift.of(plan, o);
  final knowsVoice = voice != null && !voice.isEmpty;
  final aheadEnv = ahead == null && !(shapes && knowsVoice)
      ? null
      : Float32List(frames);
  final aheadDuck = aheadEnv == null ? null : Float32List(frames);
  var aheadOpen = 1.0;
  final highDuck = o.vocalDb > 0 ? math.max(0.3, 1 - o.vocalDb / 9) : 1.0;
  // (How much of that the song itself has, see [KickMixRule.songDuck]: all of
  // it from a quarter over the usual ducking on.)
  final songDuck = rule == null || rule.songDuck >= 1
      ? 1.0
      : rule.songDuck +
            (1 - rule.songDuck) *
                ((o.sidechain - kUsualDuck) / 0.25).clamp(0.0, 1.0);
  // Under the held duck ([Pump.hold], [ZaagPlan.holdSpans]) the song's top
  // ducks as deep as its low end: the reference's whole song breathes with
  // the kicks (about 9 dB down at 60 ms in its mids). The percussion keeps
  // the shallower duck.
  var holdAt = 0;
  double musicHighDuck(double t) {
    final hs = plan.holdSpans;
    while (holdAt < hs.length && hs[holdAt].end <= t) {
      holdAt++;
    }
    return songDuck *
        (holdAt < hs.length && t >= hs[holdAt].start ? 1.0 : highDuck);
  }

  // While a long kick holds, the song stays back for all of it: the ducks
  // above are over after a beat, and the song then buried the growl.
  final holdSpans = [
    for (final h in hits)
      if (h.hold != null && h.maxLen > 0.25) (h.t, h.t + h.maxLen),
  ];
  // (A rhythm made of long kicks leaves the song level all through them, or
  // the song would breathe for as long as the drop lasts.)
  final evenHolds = [
    for (final h in hits)
      if (h.hold != null && h.maxLen > 0.25) plan.ownHold(h),
  ];
  final holdDepth = math.min(1.0, o.sidechain / 0.55);
  final holdLow = o.power.holdLow * holdDepth;
  final holdHigh = o.power.holdHigh * holdDepth * songDuck;
  var holdSpan = 0;
  // 0..1 at [t] (asked in time order): in with the hit, out over 60 ms
  // after the hold.
  double holding(double t) {
    const out = 0.06;
    while (holdSpan < holdSpans.length && t >= holdSpans[holdSpan].$2 + out) {
      holdSpan++;
    }
    var g = 0.0;
    for (var k = holdSpan; k < math.min(holdSpans.length, holdSpan + 2); k++) {
      final (a, b) = holdSpans[k];
      if (t < a - pre) break;
      g = math.max(
        g,
        t < a
            ? (t - a + pre) / pre
            : t < b
            ? 1.0
            : 1 - (t - b) / out,
      );
    }
    return g.clamp(0.0, 1.0);
  }

  // The song's drums stay in all the while: everything over 1.5 kHz (its
  // hats, its snare) plays at its own level, and between that and the low
  // end the song dips on each beat only, where its own kick drum would come
  // through without its body.
  final drumSplit = _Biquad.lowpass(1500, 0.707, sr);
  double beatDip(double t) {
    for (var k = holdSpan; k < math.min(holdSpans.length, holdSpan + 2); k++) {
      final (a, b) = holdSpans[k];
      if (t < a || t >= b || evenHolds[k]) continue;
      final d = (t - a) % plan.kickBeat;
      return d < 0.05 ? 0.85 : 0.85 * math.max(0.0, 1 - (d - 0.05) / 0.07);
    }
    return 0;
  }

  final split = _Biquad.lowpass(250, 0.707, sr);
  final vHp = _Biquad.highpass(300, 0.707, sr);
  final vLp = _Biquad.lowpass(5000, 0.707, sr);
  // The kicks are set against the song as it is before the vocal lift, so
  // lifting the vocals doesn't lift the kicks with them.
  var refSum = 0.0;
  var refN = 0;
  // The same without the long kicks' duck: they are set against the song
  // as it plays next to them, or its stepping back would turn them down.
  var openSum = 0.0;
  final out = Float64List(2);
  // How much each frame belongs to the parts without kicks (1 - weight),
  // left out where the plan makes the music quiet on purpose (the intro
  // ramps): the breakdown level rule (step 4) works only on these.
  final rest = plan.kickSections.isNotEmpty ? Float32List(frames) : null;
  // A loud break's own dip ([kLoudBreakDipDb]) is not a quiet part: the
  // break still counts (and gets its level) as one.
  final dips = [
    for (final l in plan.levels)
      if (math.min(l.fromDb, l.toDb) >= kLoudBreakDipDb - 1e-9 &&
          math.max(l.fromDb, l.toDb) <= 1e-9 &&
          plan.loudBreaks.any(
            (b) => l.start >= b.start - 1e-6 && l.end <= b.end + 1e-6,
          ))
        l,
  ];
  var bi = 0; // the break [t] is in or before
  for (var i = 0; i < frames; i++) {
    final t = i / sr;
    final w = weight(t);
    final dk = duck(t);
    final lv = levelAt(t);
    if (rest != null) {
      var own = lv;
      for (final l in dips) {
        if (t >= l.start && t < l.end) own /= l.gainAt(t);
      }
      // Fully in from 0 dB, out by -3 dB, so the rule never makes a step.
      rest[i] = (1 - w) * ((own - 0.7) / 0.3).clamp(0.0, 1.0);
    }
    // Parts without kicks get up to +3 dB so breakdowns don't fall away
    // after mastering (the kicks add a lot of level to the drops); a break,
    // the intro and the outro each get their own lift (see [breakLift]). A
    // frame in a section's ramp zone belongs to the part next to it.
    while (bi < breaks.length && t >= breaks[bi].end) {
      bi++;
    }
    final lift = bi < breaks.length && t >= breaks[bi].start
        ? breakLift[bi]
        : t < introUntil
        ? introLift
        : t >= outroFrom
        ? outroLift
        : lift3;
    final base =
        musicGain *
        (1 + lift * (1 - w)) *
        stop(t) *
        cutAt(t) *
        mute(t) *
        lv *
        gate(t, false);
    // (Where the song stays level through a drop the kicks do not move it.)
    final still = drops.isEmpty ? 0.0 : inDrop(t);
    final down = dk + (evenDuck - dk) * still;
    final hd = holdSpans.isEmpty ? 0.0 : holding(t) * (1 - still);
    final openHigh = 1 - (1 - down) * musicHighDuck(t);
    final heldHigh = math.min(openHigh, 1 - holdHigh * hd);
    final gLow = base * math.min(down, 1 - holdLow * hd);
    final gHigh = base * heldHigh * (hd > 0 ? 1 - beatDip(t) * hd : 1);
    final gTop = base * openHigh;
    if (percEnv != null) {
      final e = stop(t) * cutAt(t) * mute(t) * gate(t, false) * lv;
      percEnv[i] = e * (1 - (1 - dk) * highDuck);
      percEnvKick?[i] = e;
    }
    // --- Sound FX (zaag_sfx) ---
    if (sfxDuck != null) sfxDuck[i] = dk;
    // --- end Sound FX ---
    final fc = sweepHz(t);
    // The high-pass under the kicks (not where the song keeps its bass;
    // half of it in the chops' holes).
    var wb = plan.ownBass.isEmpty ? w : w * (1 - ownBass(t));
    if (freeSpans.isNotEmpty) wb *= 1 - freeBass(t);
    final hpR = hpRamps.isEmpty ? null : active(hpRamps, t);
    final lpR = lpRamps.isEmpty ? null : active(lpRamps, t);
    // (Not next to a song that plays through a filter, but one that only
    // takes its bass; in and out over 25 ms.)
    if (aheadEnv != null) {
      final open =
          lpR == null &&
          fc <= 0 &&
          (hpR == null || hpR.hzAt(t) <= kVoiceOpenHz);
      aheadOpen = open
          ? math.min(1.0, aheadOpen + 40 / sr)
          : math.max(0.0, aheadOpen - 40 / sr);
      final v = w * (1 + vocalLift) * aheadOpen;
      aheadEnv[i] = base * v;
      aheadDuck![i] = gHigh * v;
    }
    double hpA = 0, hpMix = 0, lpA = 0, lpMix = 0;
    if (hpR != null) {
      final rc = 1 / (2 * math.pi * math.min(hpR.hzAt(t), 0.45 * sr));
      hpA = rc / (rc + 1 / sr);
      // The last 30 ms fade back to the unfiltered song (no click), unless
      // the next high-pass takes over.
      hpMix = handsOn.contains(hpR)
          ? 0
          : ((t - (hpR.end - 0.03)) / 0.03).clamp(0.0, 1.0);
    }
    if (lpR != null) {
      final fcl = math.min(lpR.hzAt(t), 0.45 * sr);
      lpA = 1 - math.exp(-2 * math.pi * fcl / sr);
      lpMix = ((lpR.progress(t) - 0.8) / 0.2).clamp(0.0, 1.0);
    }
    for (var c = 0; c < 2; c++) {
      final x = music[2 * i + c].toDouble();
      final y = hp.run(c, x);
      final s = x * (1 - wb) + y * wb;
      final lo = split.run(c, s);
      var v = lo * gLow + (s - lo) * gHigh;
      if (holdSpans.isNotEmpty) {
        // (The top's part of the song, put back to its open level.)
        v += (s - drumSplit.run(c, s)) * (gTop - gHigh);
      }
      if (hpR != null) {
        if (!identical(hpR, lastHp) &&
            !(prevHp != null && joins(prevHp, hpR))) {
          for (var st = 0; st < 2; st++) {
            hpX[st * 2 + c] = v;
            hpY[st * 2 + c] = v;
          }
        }
        final dry = v;
        for (var st = 0; st < 2; st++) {
          final j = st * 2 + c;
          final y = hpA * (hpY[j] + v - hpX[j]);
          hpX[j] = v;
          hpY[j] = y;
          v = y;
        }
        v = v * (1 - hpMix) + dry * hpMix;
      }
      if (lpR != null) {
        if (!identical(lpR, lastLp)) {
          lpY[c] = v;
          lpY[2 + c] = v;
        }
        lpY[c] += lpA * (v - lpY[c]);
        lpY[2 + c] += lpA * (lpY[c] - lpY[2 + c]);
        v = lpY[2 + c] * (1 - lpMix) + v * lpMix;
      }
      if (fc > 0) v = sweep(c, v, fc);
      out[c] = v;
    }
    if (w >= 1 && (unusual.isEmpty || !isUnusual(t, t))) {
      final p = out[0] * out[0] + out[1] * out[1];
      refSum += p;
      final up = openHigh / math.max(0.05, heldHigh);
      openSum += p * up * up;
      refN += 2;
    }
    final band = vLp.run(0, vHp.run(0, (out[0] + out[1]) * 0.5));
    final voice = band * math.min(vocalLift, setLift) * w;
    vox?[i] = band * w;
    if (back != null) {
      back[i] = voice;
      music[2 * i] = out[0];
      music[2 * i + 1] = out[1];
    } else {
      music[2 * i] = out[0] + voice;
      music[2 * i + 1] = out[1] + voice;
    }
    lastHp = hpR;
    if (hpR != null) prevHp = hpR;
    lastLp = lpR;
  }
  (refSum, openSum) = taped(() => (refSum, openSum));
  // The song's silences ring out with an echo of what led into them.
  gapTails(music, sr, pz, plan.barSec / 4);

  // The kicks the balance is measured on: the ducking ones (on the beat)
  // whose first 60 ms lie inside a kick part, outside the kick stops and
  // outside the drop openings, breakdowns and teases. Too few of them (a
  // short edit) and the rules leave the mix alone. (A chopped kick is cut
  // before that: it says nothing of how loud a kick is.)
  final probeHits = [
    for (final h in hits)
      if (h.duck > 0 &&
          !choppedKick(h) &&
          sections.any((s) => h.t >= s.start && h.t + 0.06 <= s.end) &&
          !pz.any(
            (p) => p.cutKicks && h.t + 0.06 > p.start - 0.006 && h.t < p.end,
          ) &&
          !isUnusual(h.t, h.t + 0.06))
        h,
  ];
  final probes = [for (final h in probeHits) h.t];

  // Kick banks: a pool's kicks can differ in how much sub they carry (one
  // sounds thin next to the others, and its drop falls flat). Each bank's
  // 40-120 Hz over a kick's length against the bank of its own pool with
  // the most sub (a part switched to another kind of kick is meant to
  // sound different, see [ZaagPlan.poolStarts]): a bank more than 1.5 dB
  // under it gets its sub raised by the difference, at most
  // [kBankSubMaxDb], with a low shelf (only the sub, so its click and body
  // keep their level). Never cut. In both mix modes.
  final bankCount = hits.isEmpty
      ? 0
      : hits.map((h) => h.bank).reduce(math.max) + 1;
  final bankTrimDb = List<double>.filled(bankCount, 0);
  // The sine sub under the kicks of the parts that ask for it
  // ([ZaagPlan.subSpans], see [kickSubLayer]): one layered copy per
  // prepared kick (by identity), measured and played as it sounds.
  final layered = Map<Float32List, Float32List>.identity();
  bool subUnder(double t) =>
      plan.subSpans.any((s) => t >= s.start && t < s.end);
  Float32List kickOf(KickHit h, {bool? sub}) {
    final k = kickFor(h);
    // (A kick that comes with a bass of its own gets no sine under it.)
    if (bassOf?.call(h) ?? false) return k;
    if (!(sub ?? subUnder(h.t))) return k;
    return layered.putIfAbsent(k, () => kickSubLayer(k, sr));
  }

  // A bank plays with the sine sub where its measured hits do.
  final bankSub = List<bool>.filled(bankCount, false);
  if (plan.subSpans.isNotEmpty) {
    for (final h in probeHits) {
      if (h.bank >= 0 && h.bank < bankCount && subUnder(h.t)) {
        bankSub[h.bank] = true;
      }
    }
  }
  // A bank's pool: 0 = the main style's, then one per other kick kind.
  int poolOf(int b) => plan.poolStarts.where((s) => s <= b).length;
  final poolCount = plan.poolStarts.length + 1;
  final subWindows = List<double>.filled(poolCount, 0.15);
  {
    // Over as long as a kick plays (the median length before the next hit
    // chokes it, per pool): a kick whose sub swells late carries more of
    // the drop's low end than its first 0.15 s show.
    for (var p = 0; p < poolCount; p++) {
      final lens = [
        for (final h in probeHits)
          if (h.bank >= 0 && poolOf(h.bank) == p) h.maxLen,
      ]..sort();
      if (lens.isEmpty) continue;
      subWindows[p] = lens[lens.length ~/ 2].clamp(0.1, 0.6).toDouble();
    }
    // Only banks with ordinary hits among the probes are measured (the
    // whole kick, no climb, no filter), and every bank of a pool at the
    // same note: the pool's most played one. The kick's tail follows the
    // chord (D1 to C#2) and the band passes a low tail several dB weaker,
    // so measuring each bank on whatever chord its first hit lands on
    // would turn a chord's difference into a trim.
    final measured = List<bool>.filled(bankCount, false);
    final notes = [for (var p = 0; p < poolCount; p++) <int, int>{}];
    for (final h in probeHits) {
      if (h.bank < 0 || h.rise != 0 || h.hp > 0 || h.lp > 0 || h.skip > 0) {
        continue;
      }
      // (A flavor's sub is its own: they are meant to differ.)
      if (plan.flavorOf(h) != null) continue;
      measured[h.bank] = true;
      final m = notes[poolOf(h.bank)];
      m[h.step] = (m[h.step] ?? 0) + 1;
    }
    // The most played note (on a tie the lowest, so the choice is stable).
    int noteOf(int p) {
      var best = 0, most = 0;
      for (final e in notes[p].entries) {
        if (e.value > most || (e.value == most && e.key < best)) {
          best = e.key;
          most = e.value;
        }
      }
      return best;
    }

    // Every bank in one octave too: a kick moved far up plays some notes
    // on C1 or C#1 (see [kickTuning]), where the band reads its tail
    // about 10 dB weaker than another bank's on C2; measured there it
    // would get a sub shelf on every hit. The probe plays on D1..C#2
    // ([KickHit.lift]).
    double sub(int b) {
      final p = poolOf(b);
      final k = kickOf(
        KickHit(0, 1, subWindows[p], 1, bank: b, step: noteOf(p), lift: true),
        sub: bankSub[b],
      );
      return _spansDb(
        k,
        [(0, math.min(k.length ~/ 2, (subWindows[p] * sr).round()))],
        () => _band(40, 120, sr),
        mid: true,
      );
    }

    final subs = [
      for (var b = 0; b < bankCount; b++)
        measured[b] ? sub(b) : double.negativeInfinity,
    ];
    final refSub = List<double>.filled(poolCount, double.negativeInfinity);
    for (var b = 0; b < bankCount; b++) {
      final p = poolOf(b);
      refSub[p] = math.max(refSub[p], subs[b]);
    }
    for (var b = 0; b < bankCount; b++) {
      if (!subs[b].isFinite) continue;
      final d = refSub[poolOf(b)] - subs[b];
      if (d > 1.5) bankTrimDb[b] = math.min(d, kBankSubMaxDb);
    }
  }
  // The shelved copy of each kick a trimmed bank plays (by identity: the
  // same buffer is shelved once).
  final shelved = <int, Map<Float32List, Float32List>>{};
  Float32List playedKick(KickHit h) {
    final k = kickOf(h);
    if (h.bank < 0 || h.bank >= bankCount || bankTrimDb[h.bank] <= 0) {
      return k;
    }
    return shelved
        .putIfAbsent(h.bank, () => Map.identity())
        .putIfAbsent(
          k,
          () => subShelf(
            k,
            sr,
            bankTrimDb[h.bank],
            window: subWindows[poolOf(h.bank)],
          ),
        );
  }

  // 3. Kicks on their own track first (each choked at the next hit with a
  //    4 ms fade, or gated earlier with a longer one, see
  //    [KickHit.gate]), then mixed in at [ZaagOptions.kickDb]
  //    against the song: 0 dB = balanced (see [_kickRef]).
  final kickTrack = Float32List(music.length);
  // A long kick that sings goes on its own track until the kicks are set
  // against the voice: its note is what the drop is about then, and sits
  // where the cuts below would take it away.
  final steady = o.holdMix == HoldMix.steady;
  bool singing(KickHit h) => h.hold != null && h.hold!.high != HighTone.none;
  final highTrack = steady && plain >= 8 && hits.any(singing)
      ? Float32List(music.length)
      : null;
  final tailMask = KickTailMask(sr);
  final holds = HoldCache();
  final beatFrames = plan.kickBeat * sr;
  final sides = rollSides(hits);
  for (var hit = 0; hit < hits.length; hit++) {
    final h = hits[hit];
    // (The channel that is turned down where it leans to a side.)
    final quiet = sides[hit] == 0 ? -1 : (sides[hit] < 0 ? 1 : 0);
    final side = quiet < 0 ? null : QuietSide(sr);
    var fade = math.max(1, (h.gateFade * sr).round());
    final kick = h.hold == null
        ? playedKick(h)
        : holds.of(
            playedKick(h),
            sr,
            plan.asHeld(h),
            noteHz?.call(h),
            // (A rhythm made of long kicks keeps its kick in them.)
            sound: plan.ownHold(h)
                ? LongSound.kick
                : holdSound(o.kickSourceUsed, o.longSound),
            held: heldKick == null
                ? null
                : (hz, frames, pulse) => heldKick(h, hz, frames, pulse),
            heldHigh: plan.flavorOf(h) != null,
          );
    final skip = math.min((h.skip * sr).round(), kick.length ~/ 2);
    final kFrames = kick.length ~/ 2 - skip;
    final s0 = (h.t * sr).round();
    final len = math.min(kFrames, (h.maxLen * sr).round());
    // A kick cut by the next one fades over a whole period of its note (a
    // third of what is heard of it at most): cut mid-cycle in 4 ms, a low
    // tail ends in a thump.
    final choked =
        h.hold == null && h.gateFade == kChokeFade && len < kFrames - 1;
    if (choked) {
      fade = chokeFadeFrames(noteHz?.call(h), len, sr);
    }
    final cuts = [
      // (A long kick plays as it was recorded. The tekk beat has no ringing
      // tail to fit in: a knock on fixed pitches and one bass note.)
      if (skip == 0 &&
          h.hp == 0 &&
          h.hold == null &&
          plan.flavorOf(h) == null &&
          !tekkHit(h))
        for (final f in taped(() => tailMask.clashes(music, s0, kick, len)))
          _Biquad.bandpass(f, 13, sr),
    ];
    // The middle of a kick held for longer than a beat and a half stands
    // further back all through, from its hit on, where somebody sings over
    // it.
    final sung = voice != null && plan.ownHold(h)
        ? (rule?.sungDb ?? 0) * _sungOver(voice, s0, len, beatFrames)
        : 0.0;
    final under = sung > 0.2 ? _Biquad.peaking(1500, 0.45, -sung, sr) : null;
    // A hit that starts inside the kick fades in (no click).
    final fadeIn = skip > 0 ? (0.003 * sr).round() : 0;
    // Per-hit high-pass (two one-pole sections), on a copy of the kick.
    final into = highTrack != null && singing(h) ? highTrack : kickTrack;
    final hpOn = h.hp > 0;
    final rc = hpOn ? 1 / (2 * math.pi * math.min(h.hp, 0.45 * sr)) : 0.0;
    final ha = hpOn ? rc / (rc + 1 / sr) : 0.0;
    final kx = Float64List(4), ky = Float64List(4);
    // Per-hit low-pass (two one-pole sections), after the high-pass.
    final lpOn = h.lp > 0 && h.lp < 0.45 * sr;
    final la = lpOn ? 1 - math.exp(-2 * math.pi * h.lp / sr) : 0.0;
    final ly = Float64List(4);
    for (var n = 0; n < len; n++) {
      final i = s0 + n;
      if (i >= frames) break;
      var g = h.gain;
      if (n > len - fade) {
        final u = (len - n) / fade;
        g *= choked ? u * u * (3 - 2 * u) : u;
      }
      if (n < fadeIn) g *= n / fadeIn;
      for (var c = 0; c < 2; c++) {
        var v = kick[2 * (n + skip) + c].toDouble();
        if (cuts.isNotEmpty) {
          // Fade in after the punch, up to 10 dB on sustained tails.
          final wet =
              ((n / sr - .025) / .045).clamp(0.0, 1.0) *
              (len >= sr * .31 ? .68 : .5);
          for (final cut in cuts) {
            v -= wet * cut.run(c, v);
          }
        }
        if (hpOn) {
          for (var st = 0; st < 2; st++) {
            final j = st * 2 + c;
            final y = ha * (ky[j] + v - kx[j]);
            kx[j] = v;
            ky[j] = y;
            v = y;
          }
        }
        if (under != null) {
          final u = ((n / sr - 0.04) * 10).clamp(0.0, 1.0);
          v += u * u * (3 - 2 * u) * (under.run(c, v) - v);
        }
        if (lpOn) {
          ly[c] += la * (v - ly[c]);
          ly[2 + c] += la * (ly[c] - ly[2 + c]);
          v = ly[2 + c];
        }
        if (c == quiet) v = side!.run(v);
        if (i >= 0) into[2 * i + c] += v * g;
      }
    }
  }
  // Make room for the voice: dip the kick's 2.5 kHz range (distorted kicks
  // are loud there) by up to 5 dB as the vocals go up.
  if (o.vocalDb > 0 && o.power.carveShare > 0) {
    final carve = _Biquad.peaking(
      2500,
      0.9,
      // (A quarter of it for the tekk beat, whose knock is close by.)
      -math.min(5.0, o.vocalDb * 0.8) * o.power.carveShare * (leads ? 0.25 : 1),
      sr,
    );
    for (var i = 0; i < frames; i++) {
      for (var c = 0; c < 2; c++) {
        kickTrack[2 * i + c] = carve.run(c, kickTrack[2 * i + c].toDouble());
      }
    }
  }
  // Full stops silence the kicks too.
  if (pz.any((p) => p.cutKicks)) {
    pi = 0;
    for (var i = 0; i < frames; i++) {
      final g = gate(i / sr, true);
      if (g < 1) {
        kickTrack[2 * i] *= g;
        kickTrack[2 * i + 1] *= g;
        if (highTrack != null) {
          highTrack[2 * i] *= g;
          highTrack[2 * i + 1] *= g;
        }
      }
    }
  }
  // What the long kicks' duck took off the song, dB.
  final holdLoss = refSum > 0 && openSum > refSum
      ? 10 * math.log(openSum / refSum) / math.ln10
      : 0.0;
  final songDb =
      holdLoss +
      (refN == 0
          ? taped(() => _rmsDb(music, measured, sr))
          : 10 * math.log(refSum / refN + 1e-12) / math.ln10);
  final kickLevel = o.kickDb + o.power.db;
  final kickDb = _rmsDb(kickTrack, measured, sr);
  final kickGain0 = kickDb < -90
      ? 0.0
      : math.pow(10, (songDb + _kickRef + kickLevel - kickDb) / 20).toDouble();

  List<(int, int)> onHits(double len) => [
    for (final t in probes) ((t * sr).round(), ((t + len) * sr).round()),
  ];
  final secSpans = [
    for (final s in sections) ((s.start * sr).round(), (s.end * sr).round()),
  ];
  final measuredSpans = [
    for (final s in measured) ((s.start * sr).round(), (s.end * sr).round()),
  ];
  // (Kicks that are pressed into one with the song need all of that in a
  // short drop too, or it is another edit.)
  if (phrased) {
    final more = _Biquad.peaking(900, 0.4, kPhraseMidDb, sr);
    for (var i = 0; i < kickTrack.length; i++) {
      kickTrack[i] = more.run(i & 1, kickTrack[i].toDouble());
    }
  }
  final enough =
      probes.length >= (rule?.pressK == null ? 16 : 4) && kickGain0 > 0;
  final settle = (0.08 * sr).round();
  double db(double g) => 20 * math.log(g + 1e-12) / math.ln10;

  // The user's "Kick level" against the style's moves the kick targets.
  final kickOffset = kickLevel - (ref?.kickDb ?? kickLevel);

  // Mid cut: kicks loud in the voice range (distorted, clicky ones) cover
  // the singer on every hit. When the kicks' 300 Hz-5 kHz beats the music's
  // on the hits by more than the reference does, dip the kicks around
  // 1.2 kHz (wide) and measure again, at most 3 times and 10 dB.
  // Kick level by ear: the RMS match above weighs the kick's sub, which
  // the ear (and a loudness meter) hardly hears, so kicks with a different
  // balance of sub and punch come out too soft or too loud. Steer the
  // K-weighted loudness of the hits over the music to the reference's,
  // by at most 3 dB, and never so far up that the kicks pass the voice.
  // The cut counts the level change it will get, so a kick turned up
  // does not end up over the voice again.
  final voiceOn = onHits(0.06);
  final kOn = onHits(0.05);
  List<_Biquad> voiceBand() => _band(300, 5000, sr);
  List<_Biquad> kWeight() => _kWeight(sr);
  final musicVoice = enough
      ? taped(() => _spansDb(music, voiceOn, voiceBand, mid: true, pre: settle))
      : 0.0;
  final musicK = enough
      ? holdLoss +
            taped(() => _spansDb(music, measuredSpans, kWeight, mid: false))
      : 0.0;
  final musicBand = holdLoss + taped(() => _bandDb(music, measured, sr));
  double kickVoice() =>
      _spansDb(
        kickTrack,
        voiceOn,
        voiceBand,
        mid: true,
        pre: settle,
        gain: kickGain0,
      ) -
      musicVoice;
  double kickK() =>
      _spansDb(
        kickTrack,
        kOn,
        kWeight,
        mid: false,
        pre: settle,
        gain: kickGain0,
      ) -
      musicK;
  final rawVoice = enough ? kickVoice() : 0.0;
  final rawHitK = enough ? kickK() : 0.0;
  var voiceNow = rawVoice;
  var hitKNow = rawHitK;
  var kickBand = _bandDb(kickTrack, measured, sr);
  var carveDb = 0.0;
  var kickCorr = 0.0;
  final lead = rule?.leadDb ?? 0.0, mids = rule?.midDb ?? 0.0;
  if (ref != null && enough) {
    double corrNow() {
      final most = rule?.corrMaxDb ?? kKickCorrMax;
      var c = (ref.hitK + lead + kickOffset - hitKNow).clamp(-most, most);
      if (c > 0) {
        final voiceOver = musicBand - (kickBand + db(kickGain0));
        c = math.min(
          c,
          math.max(
            0.0,
            voiceOver - 1.0 + 2 * math.max(0, o.power.db) + (leads ? 20 : 0),
          ),
        );
      }
      return c;
    }

    kickCorr = corrNow();
    for (var round = 0; round < 3; round++) {
      final excess = voiceNow + kickCorr - ref.voiceDb - mids - kickOffset;
      if (excess <= 0.3 || carveDb >= o.power.carveMax) break;
      final depth = math.min(1.3 * excess, o.power.carveMax - carveDb);
      final cut = _Biquad.peaking(1200, 0.5, -depth, sr);
      for (var i = 0; i < frames; i++) {
        for (var c = 0; c < 2; c++) {
          kickTrack[2 * i + c] = cut.run(c, kickTrack[2 * i + c].toDouble());
        }
      }
      carveDb += depth;
      voiceNow = kickVoice();
      hitKNow = kickK();
      kickBand = _bandDb(kickTrack, measured, sr);
      kickCorr = corrNow();
    }
  }
  final kickGain = kickGain0 * math.pow(10, kickCorr / 20).toDouble();
  // How far the long kicks stand over the song while they hold, to the ear.
  List<(int, int)> bodies(Iterable<(double, double)> spans) => [
    for (final (a, b) in spans)
      if (b - a > 0.5) (((a + 0.2) * sr).round(), (b * sr).round()),
  ];
  double overSong(Float32List kicks, List<(int, int)> bodies) => bodies.isEmpty
      ? 0
      : _spansDb(
              kicks,
              bodies,
              kWeight,
              mid: false,
              pre: settle,
              gain: kickGain,
            ) -
            taped(
              () => _spansDb(music, bodies, kWeight, mid: false, pre: settle),
            );
  // (The ones that sing on their own: they may stand further over it.)
  if (highTrack != null) {
    final sung = [
      for (final h in hits)
        if (singing(h)) (h.t, h.t + h.maxLen),
    ];
    final over = overSong(highTrack, bodies(sung));
    final tooMuch = math.min(
      kHoldDownMax,
      over - o.power.holdOver - kHighOverDb,
    );
    final g = tooMuch > 0.3 ? math.pow(10, -tooMuch / 20).toDouble() : 1.0;
    for (var i = 0; i < highTrack.length; i++) {
      highTrack[i] *= g;
    }
  }
  // (Not the ones a flavor's rhythms are made of: they are its kicks.)
  final ownSpans = [
    for (final h in hits)
      if (plan.ownHold(h)) (h.t, h.t + h.maxLen),
  ];
  final holdBodies = bodies(
    highTrack == null && ownSpans.isEmpty
        ? holdSpans
        : [
            for (final h in hits)
              if (h.hold != null &&
                  h.maxLen > 0.25 &&
                  !(highTrack != null && singing(h)) &&
                  !plan.ownHold(h))
                (h.t, h.t + h.maxLen),
          ],
  );
  double holdOver() => overSong(kickTrack, holdBodies);
  var holdVsMusic = holdOver();
  // And no further over the song than that: a long kick sounds all the
  // time, so it buries a song that a short one leaves alone. (By a little
  // only: its bass goes down with it, and a long kick is its bass.)
  final mayOver =
      o.power.holdOver +
      (o.longSound == LongSound.kick ? rule?.overDb ?? 0 : 0);
  final tooMuch = math.min(kHoldDownMax, holdVsMusic - mayOver);
  if (holdBodies.isNotEmpty && tooMuch > 0.3) {
    final down = math.pow(10, -tooMuch / 20).toDouble() - 1;
    holdSpan = 0;
    var ownSpan = 0;
    for (var i = 0; i < frames; i++) {
      final g = holding(i / sr);
      if (g <= 0) continue;
      while (ownSpan < ownSpans.length && i >= ownSpans[ownSpan].$2 * sr) {
        ownSpan++;
      }
      if (ownSpan < ownSpans.length && i >= ownSpans[ownSpan].$1 * sr) continue;
      kickTrack[2 * i] *= 1 + down * g;
      kickTrack[2 * i + 1] *= 1 + down * g;
    }
    holdVsMusic = holdOver();
  }
  if (highTrack != null) {
    for (var i = 0; i < kickTrack.length; i++) {
      kickTrack[i] += highTrack[i];
    }
    holdVsMusic = overSong(kickTrack, bodies(holdSpans));
  }
  if (back != null) {
    for (var i = 0; i < frames; i++) {
      music[2 * i] += back[i];
      music[2 * i + 1] += back[i];
    }
  }
  // Where kick and song are pressed into one the singing goes on top of both,
  // on a track of its own until then.
  final sungTrack = (rule?.pressK != null || phrased) && knowsVoice && enough
      ? Float32List(frames)
      : null;
  // The singing over the kicks, [more] dB further than asked for.
  void singOver(double more) {
    if (ahead == null) return;
    final lift = VoiceLift.of(plan, o, more: more)!;
    if (sungTrack != null) {
      final both = Float32List(2 * frames);
      liftVoice(
        both,
        sr,
        voice!,
        (t, sung) => voiceGain(lift.levelAt(t, sung)),
        weight: aheadEnv,
        less: aheadDuck,
      );
      for (var i = 0; i < frames; i++) {
        sungTrack[i] = both[2 * i];
      }
      return;
    }
    liftVoice(
      music,
      sr,
      voice!,
      (t, sung) => voiceGain(lift.levelAt(t, sung)),
      weight: aheadEnv,
      less: aheadDuck,
    );
  }

  final under = o.songPlace.under;
  if (under == null) singOver(0);
  // Voice range of the song against the kicks' (dB), for the stats.
  var vocalVsKick =
      (back == null ? musicBand : holdLoss + _bandDb(music, measured, sr)) -
      (kickBand + db(kickGain));
  final bassOn = onHits(0.06);
  List<_Biquad> bassBand() => _band(60, 150, sr);
  final kickBass = enough
      ? _spansDb(
          kickTrack,
          bassOn,
          bassBand,
          mid: true,
          pre: settle,
          gain: kickGain,
        )
      : 0.0;
  var onHitBass = enough
      ? kickBass -
            taped(
              () => _spansDb(music, bassOn, bassBand, mid: true, pre: settle),
            )
      : 0.0;
  // Bass on the hits: with a light sidechain (0.45) or soft kicks the
  // song's bass stays level with the kicks' on every hit, and the two
  // blur. Under [kOnHitBassMin], the music's low end (under 200 Hz) under
  // the kicks comes down a step at a time, at most [kOnHitBassMaxSteps]:
  // a 0.5 dB shelf per step (the sixth about what a high-pass 40 Hz
  // higher takes at 100 Hz) and, over the first 6, a 0.025 deeper duck
  // (to +0.15), the fewest steps that reach it.
  var bassSteps = 0;
  if (ref != null && enough && o.sidechain > 0 && onHitBass < kOnHitBassMin) {
    final firstDuck = hits.isNotEmpty && hits[0].duck > 0 ? 0 : -1;
    // The music's low end, filtered forward and back (no phase shift, so
    // taking some of it away is a clean low shelf, -6 dB at 200 Hz).
    final low = Float32List.fromList(music);
    for (final back in [false, true]) {
      final lp = _Biquad.lowpass(200, 0.707, sr);
      for (var j = 0; j < frames; j++) {
        final i = back ? frames - 1 - j : j;
        for (var c = 0; c < 2; c++) {
          low[2 * i + c] = lp.run(c, low[2 * i + c].toDouble());
        }
      }
    }
    // The music with [steps] applied, over frames [a, b).
    void cutLow(Float32List into, int steps, int a, int b) {
      final shelf = math.pow(10, -0.5 * steps / 20).toDouble();
      final deeper = (o.sidechain + 0.025 * math.min(steps, 6)) / o.sidechain;
      for (var i = math.max(0, a); i < math.min(b, frames); i++) {
        final t = i / sr;
        final dk = duck(t);
        final dk2 = math.max(0.0, 1 - (1 - dk) * deeper);
        var wb = plan.ownBass.isEmpty
            ? weight(t)
            : weight(t) * (1 - ownBass(t));
        if (freeSpans.isNotEmpty) wb *= 1 - freeBass(t);
        final g = (1 - wb * (1 - shelf)) * (dk > 1e-6 ? dk2 / dk : 1.0);
        if (g >= 1) continue;
        for (var c = 0; c < 2; c++) {
          into[2 * i + c] = music[2 * i + c] - (1 - g) * low[2 * i + c];
        }
      }
    }

    void restart() {
      hi = 0;
      lastDuck = firstDuck;
      freeAt = 0;
    }

    final spans = [...bassOn]..sort((x, y) => x.$1.compareTo(y.$1));
    (bassSteps, onHitBass) = taped(() {
      final trial = Float32List.fromList(music);
      while (bassSteps < kOnHitBassMaxSteps && onHitBass < kOnHitBassMin) {
        bassSteps++;
        restart();
        for (final (a, b) in spans) {
          cutLow(trial, bassSteps, a - settle, b);
        }
        onHitBass =
            kickBass -
            _spansDb(trial, bassOn, bassBand, mid: true, pre: settle);
      }
      return (bassSteps, onHitBass);
    });
    restart();
    cutLow(music, bassSteps, 0, frames);
  }
  // The level the percussion is set against: a kick hit's first 60 ms
  // (the probes, else every full hit), as the level match left them. Read
  // before the editor's per-part kick levels, so turning one drop's kicks
  // up or down doesn't move the percussion anywhere.
  var kick60 = -20.0;
  if (percEnv != null) {
    final kickHits = probes.isNotEmpty
        ? probes
        : [
            for (final h in hits)
              if (h.gain >= 0.5) h.t,
          ];
    var p = 0.0;
    var n = 0;
    final w = (0.06 * sr).round();
    for (final t in kickHits) {
      final a = (t * sr).round();
      for (var i = math.max(0, a); i < math.min(frames, a + w); i++) {
        final l = kickTrack[2 * i] * kickGain;
        final r = kickTrack[2 * i + 1] * kickGain;
        p += l * l + r * r;
        n += 2;
      }
    }
    if (n > 0 && p > 0) kick60 = 10 * math.log(p / n) / math.ln10;
  }
  // The parts of other styles in an edit of the tekk beat (or of a flavor
  // that leads its drops as that does): everything above
  // set one level for all kicks, and the song under it, by a beat that is
  // far fuller than theirs. Their kicks go back to their own place over the
  // song, and then the part comes up to the drops around it.
  bool ofMain(Section s) => own == null
      ? o.playsTekk(styleAt(s.start))
      : hits.any(
          (h) =>
              h.t >= s.start - 1e-3 &&
              h.t < s.end &&
              own.flavor(plan.flavorOf(h)?.id) != null,
        );
  final others = [
    if (leads && enough && ref != null)
      for (final s in sections)
        if (!ofMain(s)) s,
  ];
  if (others.isNotEmpty) {
    (int, int) span(double a, double b) => ((a * sr).round(), (b * sr).round());
    double loud(List<(int, int)> spans) => taped(() {
      final both = Float32List(music.length);
      for (final (a, b) in spans) {
        for (int i = 2 * math.max(0, a); i < 2 * math.min(b, frames); i++) {
          both[i] = music[i] + kickTrack[i] * kickGain;
        }
      }
      return _spansDb(both, spans, kWeight, mid: false);
    });

    final mains = [
      for (final s in sections)
        if (ofMain(s)) span(s.start, s.end),
    ];
    final drops = mains.isEmpty ? null : loud(mains);
    for (final s in others) {
      final at = [span(s.start, s.end)];
      final on = [
        for (final t in probes)
          if (t >= s.start && t < s.end) span(t, t + 0.05),
      ];
      final style = styleAt(s.start);
      if (on.isNotEmpty) {
        final over =
            _spansDb(
              kickTrack,
              on,
              kWeight,
              mid: false,
              pre: settle,
              gain: kickGain,
            ) -
            taped(() => _spansDb(music, at, kWeight, mid: false));
        // (One that plays flavors: with the lead they ask for.)
        final most =
            mixRefFor(style).hitK +
            kickOffset +
            (hits
                    .where((h) => h.t >= s.start && h.t < s.end)
                    .map((h) => plan.flavorOf(h)?.mix.leadDb)
                    .nonNulls
                    .firstOrNull ??
                0) +
            kTekkOthersOverDb;
        if (over > most) {
          applyPartKickDb(kickTrack, sr, [
            (start: s.start, end: s.end, db: most - over),
          ]);
        }
      }
      if (drops == null) continue;
      final up = (drops - kTekkOthersDb - loud(at)).clamp(
        0.0,
        kTekkOthersMaxDb,
      );
      for (final track in [music, kickTrack]) {
        applyPartKickDb(track, sr, [(start: s.start, end: s.end, db: up)]);
      }
      // (What is still to come of its singing too.)
      for (final track in [
        vox,
        if (under != null) ...[aheadEnv, aheadDuck],
      ]) {
        if (track == null) continue;
        applyPartKickDb(track, sr, [
          (start: s.start, end: s.end, db: up),
        ], channels: 1);
      }
    }
  }
  // The song comes up to its place behind the kicks ([SongPlace]), each part
  // by what it needs, over its low end only: what makes the kicks deep stays
  // theirs. Then the singing, where it is still further back than that.
  var songUpDb = 0.0, voiceUpDb = 0.0;
  final songUps = <({double start, double end, double db})>[];
  if (under != null && ref != null && enough) {
    final to = -under - kickOffset;
    final n = secOrder.length;
    final found = songLift?.plain.length == n ? songLift : null;
    (int, int) framesOf(Section s) => (
      math.max(0, (s.start * sr).round()),
      math.min(frames, (s.end * sr).round()),
    );
    // The song (as with [kVocalSetDb]: what is asked of the singing by hand
    // comes on top) and the kicks, to the ear, per part: next to the plain
    // kicks (0) and under the long ones (1). In one pass, once a [step].
    const step = 64;
    final song = [Float64List(n), Float64List(n)];
    final kick = [Float64List(n), Float64List(n)];
    final count = [Int32List(n), Int32List(n)];
    final heldSpans = bodies(holdSpans);
    // (A long kick opening up is neither.)
    final long = [
      for (final (a, b) in holdSpans) ((a * sr).round(), (b * sr).round()),
    ];
    bool within(List<(int, int)> spans, int i) =>
        spans.any((s) => i >= s.$1 && i < s.$2);
    final asSet = vox == null || vocalLift >= setLift
        ? 0.0
        : setLift - vocalLift;
    for (var p = 0; found == null && !MixTape.replaying && p < n; p++) {
      final (a, b) = framesOf(secOrder[p]);
      final shelf = _kWeight(sr).first;
      final over = _Biquad.highpass(kSongUpHz, 0.707, sr);
      final kickK = _kWeight(sr);
      for (var at = math.max(0, a - settle); at + step <= b; at += step) {
        var s = 0.0, k = 0.0;
        for (var i = at; i < at + step; i++) {
          final more = asSet == 0 ? 0.0 : vox![i] * asSet;
          for (var c = 0; c < 2; c++) {
            final v = over.run(c, shelf.run(c, music[2 * i + c] + more));
            s += v * v;
          }
          final v = kickK[1].run(
            0,
            kickK[0].run(0, 0.5 * (kickTrack[2 * i] + kickTrack[2 * i + 1])),
          );
          k += 2 * v * v;
        }
        if (at < a) continue;
        final kind = within(heldSpans, at)
            ? 1
            : within(measuredSpans, at) && !within(long, at)
            ? 0
            : -1;
        if (kind < 0) continue;
        song[kind][p] += s;
        kick[kind][p] += k;
        count[kind][p] += step;
      }
    }
    final heard = taped(() => (song, kick, count));
    if (MixTape.replaying) {
      for (var kind = 0; kind < 2; kind++) {
        song[kind].setAll(0, heard.$1[kind]);
        kick[kind].setAll(0, heard.$2[kind]);
        count[kind].setAll(0, heard.$3[kind]);
      }
    }
    // How far it has to come up, dB (null: too little to tell by).
    double? need(double song, double kick, int count, double to) => count < sr
        ? null
        : (to -
                  10 *
                      math.log(
                        (song + 1e-9) / (kick * kickGain * kickGain + 1e-9),
                      ) /
                      math.ln10)
              .clamp(0.0, kSongUpMax);
    double sum(List<double> v) => v.fold(0.0, (x, y) => x + y);
    int total(int kind) => count[kind].fold(0, (x, y) => x + y);
    final all =
        found?.all ??
        need(sum(song[0]), sum(kick[0]), total(0), to) ??
        need(sum(song[1]), sum(kick[1]), total(1), to - kSongUnderHold) ??
        0;
    songUpDb = all;
    // (Under a long kick nearly as far as next to it: the song would pump.)
    final plainDb =
        found?.plain ??
        [
          for (var p = 0; p < n; p++)
            need(song[0][p], kick[0][p], count[0][p], to) ??
                // (Long kicks only: what they ask for.)
                need(
                  song[1][p],
                  kick[1][p],
                  count[1][p],
                  to - kSongUnderHold,
                ) ??
                all,
        ];
    if (found == null && drops.isNotEmpty) {
      // (One level all through a drop: between what the two ask for.)
      for (var p = 0; p < n; p++) {
        final long = need(
          song[1][p],
          kick[1][p],
          count[1][p],
          to - kSongUnderHold,
        );
        if (long == null) continue;
        final share = count[1][p] / (count[0][p] + count[1][p]);
        plainDb[p] += (long - plainDb[p]) * share;
      }
    }
    final heldDb =
        found?.held ??
        [
          for (var p = 0; p < n; p++)
            (need(song[1][p], kick[1][p], count[1][p], to - kSongUnderHold) ??
                    plainDb[p])
                .clamp(
                  math.max(0.0, plainDb[p] - kHoldUpApart),
                  plainDb[p] + kHoldUpApart,
                ),
        ];
    for (var p = 0; p < n; p++) {
      songUps.add((
        start: secOrder[p].start,
        end: secOrder[p].end,
        db: plainDb[p],
      ));
    }
    if (plainDb.any((v) => v > 0) || heldDb.any((v) => v > 0)) {
      // One curve over the whole edit, dB per [step]: at once where kicks
      // start and stop, a glide between long and short ones and where two
      // parts touch. Under a last kick the music fades out from where it was.
      final steps = frames ~/ step + 2;
      final curve = Float32List(steps);
      const touch = 0.02, edge = 0.012;
      final fast = 1000.0 * step / sr, slow = 20.0 * step / sr;
      holdSpan = 0;
      dropAt = 0;
      var p = 0;
      var now = 0.0;
      for (var k = 0; k < steps; k++) {
        final t = k * step / sr;
        double endOf(int p) =>
            p == n - 1 && cutT != null && secOrder[p].end >= cutT - 0.05
            ? math.max(secOrder[p].end, cutT + cutLen)
            : secOrder[p].end;
        while (p < n && t >= endOf(p)) {
          p++;
        }
        final here = p < n && t >= secOrder[p].start - 1e-6;
        // (A song that stays level stays so under the long ones too, and goes
        // back with the kick that rings on.)
        final still = drops.isEmpty ? 0.0 : inDrop(t);
        final want = !here
            ? p > 0 && still > 0
                  ? plainDb[p - 1] * still
                  : 0.0
            : drops.isEmpty && holdSpans.isNotEmpty && holding(t) > 0.5
            ? heldDb[p]
            : plainDb[p];
        final starts =
            here &&
            t < secOrder[p].start + edge &&
            (p == 0 || secOrder[p].start - secOrder[p - 1].end > touch);
        // (Not down and up again in the moment between two that touch.)
        if (!here && p > 0 && p < n) {
          if (secOrder[p].start - secOrder[p - 1].end <= touch) {
            curve[k] = now;
            continue;
          }
        }
        final most = !here || starts ? fast : slow;
        now += (want - now).clamp(-most, most);
        curve[k] = now;
      }
      final high = _Biquad.over(kSongUpHz, sr);
      final lead = settle ~/ step;
      var ahead0 = 0; // the next step that plays any of it
      for (var k = 0; k + 1 < steps; k++) {
        ahead0 = math.max(ahead0, k);
        while (ahead0 < steps && curve[ahead0] == 0) {
          ahead0++;
        }
        if (ahead0 - k > lead && (k == 0 || curve[k - 1] == 0)) continue;
        final g0 = math.pow(10, curve[k] / 20) - 1.0;
        final g1 = math.pow(10, curve[k + 1] / 20) - 1.0;
        final from = k * step, end = math.min(frames, from + step);
        for (var i = from; i < end; i++) {
          final x = g0 + (g1 - g0) * ((i - from) / step);
          for (var c = 0; c < 2; c++) {
            final v = music[2 * i + c].toDouble();
            music[2 * i + c] = v + high.run(c, v) * x;
          }
          if (x == 0) continue;
          vox?[i] *= 1 + x;
          aheadEnv?[i] *= 1 + x;
          aheadDuck?[i] *= 1 + x;
        }
      }
    }
    if (found != null) {
      voiceUpDb = found.voice;
    } else if (ahead != null && o.voiceAhead > 0) {
      // The singing against the kicks of the parts it sings in (at its own
      // rate, a quarter).
      const d = SongVoice.down;
      final k = _kWeight(sr ~/ d);
      // (The line holds [kVoiceHeld] of a voice.)
      final asSet = (1 + setLift) / (1 + vocalLift) / kVoiceHeld;
      var sung = 0.0;
      var heard = 0;
      for (final s in secOrder) {
        final (a, b) = framesOf(s);
        for (var i = (a + d - 1) ~/ d * d; i < b; i += d) {
          var v = voice!.at(i) * aheadEnv![i] * asSet;
          for (final f in k) {
            v = f.run(0, v);
          }
          if (voice.sungAt(i) < kSungTo) continue;
          sung += 2 * v * v;
          heard++;
        }
      }
      final frames = total(0) + total(1);
      if (heard > sr ~/ d && frames > 0) {
        final kicks = (sum(kick[0]) + sum(kick[1])) * kickGain * kickGain;
        voiceUpDb =
            (to +
                    kVoiceNearer -
                    10 *
                        math.log(
                          (sung / heard + 1e-12) / (kicks / frames + 1e-12),
                        ) /
                        math.ln10)
                .clamp(0.0, kVoiceUpMax);
      }
    }
    voiceUpDb = taped(() => voiceUpDb);
    songLift = SongLift(all, plainDb, heldDb, voiceUpDb);
  }
  // What is asked of the singing over [kVocalSetDb].
  if (vox != null && vocalLift > setLift) {
    vocalVsKick -= _bandDb(music, measured, sr);
    for (var i = 0; i < frames; i++) {
      final v = vox[i] * (vocalLift - setLift);
      music[2 * i] += v;
      music[2 * i + 1] += v;
    }
    vocalVsKick += _bandDb(music, measured, sr);
  }
  if (under != null) singOver(voiceUpDb);
  // No line of it jumps out over the kicks that keep it level.
  if (rule?.songOver case final usual? when enough) {
    // (What the kicks of that drop ask for.)
    final wants = [
      for (final s in sections)
        () {
          final all = [
            for (final h in hits)
              if (h.t >= s.start - 1e-3 && h.t < s.end - 1e-3)
                ?plan.flavorOf(h)?.mix.songOver,
          ];
          return all.isEmpty ? usual : all.reduce((x, y) => x + y) / all.length;
        }(),
    ];
    double over(double t) {
      final k = sections.indexWhere((s) => t >= s.start && t < s.end);
      return k < 0 ? usual : wants[k];
    }

    steadyBeat(music, sr, [
      for (final s in sections) (s.start, s.end),
    ], plan.kickBeat);
    levelSinging(
      music,
      kickTrack,
      sr,
      [for (final s in sections) (s.start, s.end)],
      plan.kickBeat,
      kickGain: kickGain,
      // (Whoever asks for more song, or for less kick, gets it.)
      over: (t) =>
          over(t) -
          kickOffset +
          (SongPlace.clear.under! - (under ?? SongPlace.clear.under!)) +
          math.max(0.0, o.vocalDb - kVocalSetDb) +
          math.max(0.0, o.voiceAhead - 3) +
          plan.voiceParts
              .where((p) => t >= p.start && t < p.end)
              .fold(0.0, (s, p) => s + math.max(0, p.db)),
    );
  }
  // The song steps back in the drops of the kicks that ask for it.
  if (shapes && enough) {
    makeSongRoom(
      music,
      sr,
      drops,
      rule!,
      // (Where they stop for more than a beat and a half.)
      stops: [
        for (final s in rests)
          if (s.end - s.start > 1.5 * plan.kickBeat) (s.start, s.end),
      ],
      quiet: quiet,
      further: o.songPlace.further,
      voice: sungTrack == null ? null : voice,
      voiceOn: aheadDuck,
      sung: sungTrack,
    );
  }
  // The editor's per-part kick levels go on only now: the level match and
  // the rules above measured the kicks without them, so a part turned up
  // or down moves by just that and the other parts stay as they were.
  // (Where kick and song are pressed into one: right before that, see there.)
  final pressK = enough
      ? rule?.pressK ?? (phrased ? kPhrasePressK : null)
      : null;
  if (pressK == null) applyPartKickDb(kickTrack, sr, plan.partKickDb);
  if (!chopStyle) {
    makeDrumRoom(
      music,
      kickTrack,
      sr,
      plan.kickSections,
      held: steady
          ? ([
              for (final s in holdSpans)
                if (!ownSpans.contains(s)) s,
              for (final s in plan.figures) (s.start, s.end),
            ]..sort((x, y) => x.$1.compareTo(y.$1)))
          : const [],
      still: ownSpans,
      most: rule?.roomDb ?? kDrumRoomDb,
    );
  }
  if (enough) holdStops(music, sr, kickStops, stopsWere);
  // Where the kicks of a flavor pause in a drop, the song comes up for as
  // long: it stands far under them, and a stop would be a hole.
  if (rule?.gapUnder case final under? when enough) {
    final gaps = <(int, int)>[
      for (final s in sections)
        for (var i = 0; i < hits.length; i++)
          if (hits[i].t >= s.start - 1e-3 &&
              hits[i].t < s.end - 1e-3 &&
              hits[i].maxLen > 0 &&
              plan.flavorOf(hits[i]) != null)
            if ((
                  hits[i].t + hits[i].maxLen,
                  i + 1 < hits.length ? math.min(hits[i + 1].t, s.end) : s.end,
                )
                case (final a, final b)
                when b - a >= kGapMinBeats * plan.kickBeat)
              ((a * sr).round(), (b * sr).round()),
    ];
    if (gaps.isNotEmpty) {
      final both = Float32List(music.length);
      for (var i = 0; i < both.length; i++) {
        both[i] = music[i] + kickTrack[i] * kickGain;
      }
      final (drops, song) = taped(
        () => (
          _spansDb(both, secSpans, kWeight, mid: false),
          _spansDb(music, gaps, kWeight, mid: false, pre: settle),
        ),
      );
      final up =
          math
              .pow(10, (drops - under - song).clamp(0.0, kGapMaxDb) / 20)
              .toDouble() -
          1;
      final rise = 0.012 * sr, fall = 0.006 * sr;
      for (final (a, b) in gaps) {
        for (var i = math.max(0, a); i < math.min(b, frames); i++) {
          final g =
              1 + up * math.min(1.0, math.min((i - a) / rise, (b - i) / fall));
          music[2 * i] *= g;
          music[2 * i + 1] *= g;
        }
      }
    }
  }
  for (var i = 0; i < music.length; i++) {
    music[i] += kickTrack[i] * kickGain;
  }
  // (With [bed] or [onBed]: the kicks as they are in the mix.)
  var inMix = kickTrack;

  // 3b. The percussion layer, after the kicks are set (nothing above heard
  //     it): a plain snare's first 60 ms sit 15 dB under a kick hit's (plus
  //     [ZaagOptions.percDb]), silent and ducked with the music.
  Float32List? percTrack;
  // The layer as heard (for the stats, see [RenderStats.percVsKickLu]).
  var percVsKickLu = 0.0, percVsMixLu = 0.0;
  final percProbes = <(int, int)>[];
  if (percFor != null && percEnv != null) {
    // A plain snare hit (the plan's own, tuned; a plan whose snares all
    // sit on kicks, like the dembow kick pattern's, still sets the level
    // by a snare, so its fills keep their place under the kicks).
    final snare = plan.perc.firstWhere(
      (h) => h.voice == PercVoice.snare,
      orElse: () => const PercHit(0, 1, PercVoice.snare),
    );
    final snareSound = percFor(snare);
    final snare60 = percHitDb(snareSound, sr);
    final pg = math.pow(10, (kick60 - 15 + o.percDb - snare60) / 20).toDouble();
    // Each drop's snare stands out of what plays around it: the song and
    // the kicks at 1.2-3 kHz on the snare's steps can mask a snare at the
    // kick rule (a bright song, a kick with a gritty top; the song is
    // often 5-9 dB over it there). Toward [kSnareOverBed] over them there,
    // in this order: a presence boost in that band (up to
    // [kSnareBrightMaxDb], see [snareBright]), a lift (up to
    // [kSnareLiftMaxDb], see [snareLiftDb]), then a dip of the song and
    // kicks in that band under each snare (up to [kSnareDipMaxDb]). The
    // boost and the lift never take the snare's first 60 ms past
    // [kSnareUnderKickDb] under a kick's, nor its peaks (its accents
    // included) past [kSnarePeakOverKickDb] over the kicks' (louder, the
    // snare is harsh and the limiter ducks the whole mix on every snare).
    // All of it is set as if [ZaagOptions.percDb] were 0: the user's level
    // goes on top. Not over a song with its own dembow snare (that one is
    // meant to lead).
    var heard = percHits;
    final bright = <Section, double>{};
    final dip = <Section, double>{};
    if (!songDembow) {
      final pg0 = pg / math.pow(10, o.percDb / 20);
      final settle = (0.02 * sr).round();
      // Over a whole 16th from each hit (the snare and its ring against
      // what else sounds in that step).
      final win = (plan.barSec / 16 * sr).round();
      List<_Biquad> snareBand() => _band(1200, 3000, sr);
      final snareBandDb =
          _spansDb(snareSound, [(0, win)], snareBand, mid: true) + db(pg0);
      var snarePeak = 0.0, kickPeak = 0.0;
      for (final v in snareSound) {
        snarePeak = math.max(snarePeak, v.abs() * pg0);
      }
      for (final v in kickTrack) {
        kickPeak = math.max(kickPeak, v.abs() * kickGain);
      }
      // The boosts the snare may get, [tryDb] of presence: its band's
      // gain, its first 60 ms' gain and its peak (at the rule's level).
      final boosts = <({double band, double body, double peak})>[
        (band: 0, body: 0, peak: snarePeak),
        for (var tryDb = 1.0; tryDb <= kSnareBrightMaxDb + 1e-9; tryDb++)
          () {
            final b = snareBright(
              snareSound,
              math.pow(10, tryDb / 20).toDouble() - 1,
              sr,
            );
            var pk = 0.0;
            for (final v in b) {
              pk = math.max(pk, v.abs() * pg0);
            }
            return (
              band:
                  _spansDb(b, [(0, win)], snareBand, mid: true) +
                  db(pg0) -
                  snareBandDb,
              body: percHitDb(b, sr) - snare60,
              peak: pk,
            );
          }(),
      ];
      final lift = <Section, double>{};
      for (final s in plan.kickSections) {
        final sn = [
          for (final h in percHits)
            if (h.voice == PercVoice.snare && h.t >= s.start && h.t < s.end) h,
        ];
        if (sn.length < 8) continue;
        final at = [
          for (final h in sn) ((h.t * sr).round(), (h.t * sr).round() + win),
        ];
        final bedDb = taped(
          () => _spansDb(music, at, snareBand, mid: true, pre: settle),
        );
        // The hits' gains as they play (accents, the duck under them).
        var g2 = 0.0, gMax = 0.0;
        for (final h in sn) {
          final i = ((h.t + 0.02) * sr).round().clamp(0, frames - 1);
          final g = h.gain * percEnv[i];
          g2 += g * g;
          // (Its peak: the loudest the duck lets it be over its first 30 ms.)
          final i0 = (h.t * sr).round();
          var e = 0.0;
          for (
            var j = math.max(0, i0);
            j < math.min(frames, i0 + (0.03 * sr).round());
            j++
          ) {
            e = math.max(e, percEnv[j]);
          }
          gMax = math.max(gMax, h.gain * e);
        }
        if (g2 <= 0) continue;
        final gDb = 10 * math.log(g2 / sn.length) / math.ln10;
        final snDb = snareBandDb + gDb;
        if (snDb >= bedDb + kSnareOverBed) continue;
        // The room left over the rule: its first 60 ms (kick - 15 dB at
        // the rule) and its loudest hit's peak.
        final bodyRoom = 15 - kSnareUnderKickDb - gDb;
        double peakRoom(double pk) => pk > 0 && kickPeak > 0
            ? db(kickPeak / (pk * gMax)) + kSnarePeakOverKickDb
            : 0.0;
        // The most presence that fits (each dB more only while short), then
        // the most lift that fits with it.
        var bi = 0;
        for (var i = 1; i < boosts.length; i++) {
          final b = boosts[i];
          if (b.body > bodyRoom || peakRoom(b.peak) < 0) break;
          if (snDb + boosts[bi].band >= bedDb + kSnareOverBed) break;
          bi = i;
        }
        final b = boosts[bi];
        final up = math.max(
          0.0,
          math.min(
            snareLiftDb(snDb + b.band, bedDb),
            math.min(bodyRoom - b.body, peakRoom(b.peak)),
          ),
        );
        final short = bedDb + kSnareOverBed - (snDb + b.band + up);
        if (bi > 0) bright[s] = math.pow(10, bi / 20).toDouble() - 1;
        if (up > 0) lift[s] = up;
        if (short > 0) {
          // The dip that takes the bed down by what is still short (at
          // most [kSnareDipMaxDb]), as measured over the snares' 16ths.
          final times = [for (final h in sn) h.t];
          const pre = 1024;
          double bedAfter(double k) => taped(() {
            var p = 0.0;
            for (final (a, _) in at) {
              final a0 = math.max(0, a - pre);
              final b0 = math.min(frames, a + win);
              if (b0 <= a) continue; // (a snare past the end)
              final seg = Float32List.sublistView(music, 2 * a0, 2 * b0);
              final x = Float32List.fromList(seg);
              snareDip(x, sr, [for (final t in times) t - a0 / sr], k);
              p +=
                  math.pow(
                    10,
                    _spansDb(
                          x,
                          [(a - a0, b0 - a0)],
                          snareBand,
                          mid: true,
                          pre: settle,
                        ) /
                        10,
                  ) *
                  (b0 - a);
            }
            return p;
          });

          final p0 = bedAfter(0);
          final want = math.min(short, kSnareDipMaxDb);
          var lo = 0.0, hi = kSnareDipMaxK;
          if (10 * math.log(p0 / bedAfter(hi)) / math.ln10 <= want) {
            lo = hi;
          } else {
            for (var it = 0; it < 7; it++) {
              final mid = (lo + hi) / 2;
              if (10 * math.log(p0 / bedAfter(mid)) / math.ln10 < want) {
                lo = mid;
              } else {
                hi = mid;
              }
            }
          }
          if (lo > 0) dip[s] = lo;
        }
      }
      if (lift.isNotEmpty) {
        heard = [
          for (final h in percHits)
            () {
              for (final e in lift.entries) {
                if (h.t >= e.key.start && h.t < e.key.end) {
                  return h.copyWith(
                    gain: h.gain * math.pow(10, e.value / 20).toDouble(),
                  );
                }
              }
              return h;
            }(),
        ];
      }
      // The dip under the drops' snares that need it (over the drop and a
      // little after: its last snares ring on).
      if (both && dip.isNotEmpty) inMix = Float32List.fromList(kickTrack);
      for (final e in dip.entries) {
        final a = math.max(0, ((e.key.start - 0.05) * sr).floor());
        final b = math.min(frames, ((e.key.end + 0.2) * sr).ceil());
        if (b <= a) continue;
        final times = [
          for (final h in percHits)
            if (h.voice == PercVoice.snare &&
                h.t >= e.key.start &&
                h.t < e.key.end)
              h.t - a / sr,
        ];
        for (final x in [music, if (both) inMix]) {
          snareDip(
            Float32List.sublistView(x, 2 * a, 2 * b),
            sr,
            times,
            e.value,
          );
        }
      }
    }
    // A kit's voices that play with the kicks (the backbeat, its fills and
    // rolls, the crash) on a track of their own, not ducked (see
    // [percEnvKick]); in the drops of a song that plays its own backbeat or
    // hats, the kit's go [kSongKitCutDb] down.
    bool withKicks(PercHit h) => percEnvKick != null && h.voice.withKicks;
    double kitCut(PercHit h) {
      final k = songKit;
      if (k == null || h.voice.latin) return 0;
      final own = (h.voice.backbeat && k.backbeat) || (h.voice.hat && k.hats);
      return own && plan.kickSections.any((s) => h.t >= s.start && h.t < s.end)
          ? kSongKitCutDb
          : 0;
    }

    final track = buildPercTrack(
      [
        for (final h in heard)
          if (!withKicks(h)) h,
      ],
      percFor,
      frames,
      sr,
      snareDb: songDembow ? kSongDembowCutDb : 0,
      hitDb: songKit == null ? null : kitCut,
      pan: o.djMode,
      byHand: byHand,
    );
    final kickPerc = percEnvKick == null
        ? null
        : buildPercTrack(
            [
              for (final h in heard)
                if (withKicks(h)) h,
            ],
            percFor,
            frames,
            sr,
            hitDb: kitCut,
            pan: o.djMode,
            byHand: byHand,
          );
    final lowPassed = [
      for (final f in lpRamps)
        if (!plan.kickSections.any((s) => f.start < s.end && f.end > s.start))
          f,
    ];
    for (final x in [track, ?kickPerc]) {
      for (final e in bright.entries) {
        brightenSpan(x, sr, e.key.start, e.key.end, e.value);
      }
      // A low-pass on the music outside the drops (the filtered intro)
      // muffles the percussion with it: a bright snare over a muffled intro
      // would give the drop away. In a drop (a filtered opening, a
      // breakdown) it stays as clear as the kicks.
      percLowPass(x, sr, lowPassed);
    }
    for (var i = 0; i < frames; i++) {
      final g = pg * percEnv[i];
      track[2 * i] *= g;
      track[2 * i + 1] *= g;
      if (kickPerc != null) {
        final gk = pg * percEnvKick![i];
        track[2 * i] += kickPerc[2 * i] * gk;
        track[2 * i + 1] += kickPerc[2 * i + 1] * gk;
      }
    }
    if (o.percDb > kPercDbRange.max) {
      _denser(track, o.percDb - kPercDbRange.max);
    }
    levels?.song.play(track);
    // The layer as heard in the drops (for the stats): its loudness against
    // the kicks' and the mix's under it (the song and the kicks), and the
    // first 50 ms of its backbeat (a kit's claps or snares, the latin
    // snare) for the limiter's reduction on them.
    final inDrop = Uint8List(frames);
    for (final s in plan.kickSections) {
      final a = math.max(0, (s.start * sr).round());
      final b = math.min(frames, (s.end * sr).round());
      for (var i = a; i < b; i++) {
        inDrop[i] = 1;
      }
    }
    bool dropFrame(int i) => inDrop[i] == 1;
    final kicksOnly = Float32List(2 * frames);
    for (var i = 0; i < 2 * frames; i++) {
      kicksOnly[i] = kickTrack[i] * kickGain;
    }
    final percLu = _gatedDb(_kPower(track, sr), sr, dropFrame);
    percVsKickLu = percLu - _gatedDb(_kPower(kicksOnly, sr), sr, dropFrame);
    percVsMixLu = percLu - _gatedDb(_kPower(music, sr), sr, dropFrame);
    for (final h in heard) {
      if ((h.voice.backbeat || h.voice == PercVoice.snare) &&
          plan.kickSections.any((s) => h.t >= s.start && h.t < s.end)) {
        final a = (h.t * sr).round();
        percProbes.add((a, a + (0.05 * sr).round()));
      }
    }
    for (var i = 0; i < 2 * frames; i++) {
      music[i] += track[i];
    }
    percTrack = track;
  }

  // 4. Master: bring the loud parts to about -9 dBFS RMS, then a lookahead
  //    limiter.
  final mixDb = taped(() => _rmsDb(music, sections, sr));
  final master0 = math
      .pow(10, (-9 + (rule?.masterDb ?? 0) + o.power.drive - mixDb) / 20)
      .toDouble()
      .clamp(0.1, 4.0);
  var master = master0;
  // -1.5 dBFS ceiling: MP3 encoding overshoots peaks by up to about a dB on
  // dense, limited material. (What is pressed is at it all the time and may
  // come closer to 0: see where the file is saved.)
  final ceiling = rule?.pressK == null ? 0.841 : 0.85;
  double onHitRed(Float32List gains) {
    var s = 0.0;
    var n = 0;
    for (final (a, b) in kOn) {
      for (var i = math.max(0, a); i < math.min(b, frames); i++) {
        s -= db(gains[i]);
        n++;
      }
    }
    return n == 0 ? 0 : s / n;
  }

  // Trial passes of the limiter on a copy. A dense song pushed to the
  // same RMS gets its kick hits flattened (up to 2 dB of limiting where
  // the reference gets about 1): turn the master down until the hits get
  // no more than 1 dB, or the reference's own amount if that is more.
  // Also no louder to the ear than [kMasterMaxK] (see there): that part of
  // the change is not the limiter's, so not in [RenderStats.masterTrimDb].
  // (One copy for all of them, and for the press after them: a long song fills
  // the memory otherwise.)
  late final spare = Float32List(2 * frames);
  late final power = Float32List(frames);
  final gains = Float32List(frames);
  var tried = false; // whether [spare] is the mix at [trialMaster]
  var trialMaster = 0.0;
  var loudCutDb = 0.0;
  if (ref != null && enough && !MixTape.replaying) {
    // (A song that came up adds to the peaks of the hits: a little more of it,
    // or the whole edit would get quieter.)
    final allowed =
        math.max(1.0, ref.limitDb) +
        o.power.drive +
        math.min(0.8, 0.1 * (songUpDb + voiceUpDb));
    final loudest = kMasterMaxK + o.power.drive;
    final inKicks = Uint8List(frames);
    for (final s in sections) {
      inKicks.fillRange(
        math.max(0, (s.start * sr).round()),
        math.min(frames, (s.end * sr).round()),
        1,
      );
    }
    for (var round = 0; round < 4; round++) {
      spare.setAll(0, music);
      if (sungTrack != null) {
        for (var i = 0; i < frames; i++) {
          spare[2 * i] += sungTrack[i];
          spare[2 * i + 1] += sungTrack[i];
        }
      }
      _limit(spare, sr, master, ceiling, gains: gains);
      tried = true;
      trialMaster = master;
      final red = onHitRed(gains);
      final loud = _gatedDb(
        _kPower(spare, sr, into: power),
        sr,
        (i) => inKicks[i] == 1,
      );
      final limitCut = red > allowed + 0.1 ? red - allowed : 0.0;
      final cut = math.max(
        limitCut,
        loud > loudest + 0.1 ? loud - loudest : 0.0,
      );
      if (cut == 0) break;
      loudCutDb += cut - limitCut;
      master *= math.pow(10, -cut / 20).toDouble();
    }
  }
  (master, loudCutDb) = taped(() => (master, loudCutDb));

  // Parts without kicks: frames fully in them (2), in the kick parts (1).
  final part = Uint8List(frames);
  for (final (a, b) in secSpans) {
    part.fillRange(math.max(0, a), math.min(b, frames), 1);
  }
  // Only what the output keeps counts: not an outro the ending cuts off
  // (tape stop, last kick) or fades out (see step 5).
  final endT0 = plan.endTime;
  final restEnd = switch (plan.endsOnKick ? Ending.lastKick : o.ending) {
    Ending.fade => math.max(
      0,
      ((frames / sr -
                  math.min(plan.barSec * plan.fadeBars, frames / sr * 0.3)) *
              sr)
          .round(),
    ),
    Ending.tapeStop || Ending.lastKick when endT0 != null => math.min(
      frames,
      (endT0 * sr).round(),
    ),
    _ => frames,
  };
  var restFrames = 0;
  for (var i = 0; i < restEnd; i++) {
    if (part[i] == 0 && rest != null && rest[i] >= 0.999) {
      part[i] = 2;
      restFrames++;
    }
  }
  // The breaks as frame ranges; a loud break's frames are 3, left out of
  // the gap the global correction measures (they would pull every other
  // part without kicks down with them).
  final breakSpans = [
    for (final b in breaks)
      (
        math.max(0, (b.start * sr).round()),
        math.min(frames, (b.end * sr).round()),
      ),
  ];
  var loudFrames = 0;
  for (var k = 0; k < breaks.length; k++) {
    if (!breakLoud[k]) continue;
    final (a, b) = breakSpans[k];
    for (var i = a; i < b; i++) {
      if (part[i] == 2) {
        part[i] = 3;
        restFrames--;
        loudFrames++;
      }
    }
  }
  double gapLu(Float32List p) =>
      _gatedDb(p, sr, (i) => part[i] == 2) -
      _gatedDb(p, sr, (i) => part[i] == 1);

  // Breakdown level: the step 2 lift leaves the parts without kicks 0.7 to
  // 3.3 LU under the drops on different songs, depending on how much the
  // kicks add (and the master trim above widens it). With at least 8 s of
  // parts without kicks, set them before the final limiter, so raised
  // peaks are caught:
  // - The ordinary ones (with at least 4 s of them) to the reference's gap,
  //   measured together: the global correction, which the intro, the outro
  //   and short breaks get.
  // - Each break with at least 4 s of such parts on its own: an ordinary
  //   one to the reference's gap, but never more than the global
  //   correction; a loud one (the build needs the room) 1.5 LU under that
  //   but 3.25 to 4.25 LU under the drops either side, left alone within
  //   0.5 LU of it (2.75 to 4.75 LU under them).
  // - No ordinary break (with 1 s of such parts) within 1.5 LU of the drop
  //   after it.
  // - Then a trial of the limiter: a part it would squash (the song's own
  //   loud parts, lifted) comes down until it would barely touch it.
  // - A second look adds what the limiter takes back to every part it did
  //   not bring down.
  var rawGap = 0.0;
  var restCorr = 0.0;
  final breakCorr = List<double>.filled(breaks.length, 0);
  final beatSec = plan.barSec / 4;
  final nb = breaks.length;
  if (ref != null && rest != null && restFrames + loudFrames >= 8 * sr) {
    // The parts as regions: the breaks, then the intro, the outro and the
    // rest (short gaps between kick sections, ramps), and what each has
    // got so far and may get at most (dB).
    final introAt = nb, outroAt = nb + 1, otherAt = nb + 2;
    final corr = List<double>.filled(nb + 3, 0);
    final most = List<double>.filled(nb + 3, 4);
    int regionAt(double t, int bk) => bk < nb && t >= breaks[bk].start
        ? bk
        : t < introUntil
        ? introAt
        : t >= outroFrom
        ? outroAt
        : otherAt;
    // Brings every region from what it has to [target] (the music only:
    // the kicks already in it, build rolls and pickups, keep their level;
    // inside a break the change ramps in and out over a beat at its edges).
    final applied = <List<double>>[];
    void apply(List<double> target) {
      applied.add(List.of(target));
      final g = [
        for (var r = 0; r < target.length; r++)
          math.pow(10, (target[r] - corr[r]) / 20).toDouble() - 1,
      ];
      if (g.every((x) => x == 0)) return;
      var bk = 0;
      for (var i = 0; i < frames; i++) {
        final r = rest[i];
        if (r == 0) continue;
        final t = i / sr;
        while (bk < nb && t >= breaks[bk].end) {
          bk++;
        }
        final at = regionAt(t, bk);
        double m;
        if (at < nb) {
          final b = breaks[at];
          final edge = math.min(
            1.0,
            math.min(t - b.start, b.end - t) / beatSec,
          );
          m = 1 + g[at] * r * edge;
        } else {
          m = 1 + g[at] * r;
        }
        if (m == 1) continue;
        final kg = kickGain * (m - 1);
        music[2 * i] = music[2 * i] * m - kickTrack[2 * i] * kg;
        music[2 * i + 1] = music[2 * i + 1] * m - kickTrack[2 * i + 1] * kg;
        // The percussion keeps its level too.
        if (percTrack != null) {
          music[2 * i] -= percTrack[2 * i] * (m - 1);
          music[2 * i + 1] -= percTrack[2 * i + 1] * (m - 1);
        }
      }
      corr.setAll(0, target);
    }

    // Builds and the cut-music pauses: left out of a loud break's own
    // level (its build is loud on purpose) and of the limiter trial.
    final skip = Uint8List(frames);
    for (final s in [...plan.builds, ...plan.pauses]) {
      skip.fillRange(
        math.max(0, (s.start * sr).round()),
        math.min(frames, (s.end * sr).round()),
        1,
      );
    }
    // Parts the limiter trial brought down: left out of the second look
    // (which would only raise everything else to make up for them).
    final capped = List<bool>.filled(nb + 3, false);
    final globalOn = restFrames >= 4 * sr;
    for (var round = 0; round < 2 && !MixTape.replaying; round++) {
      if (round > 0 || !tried || trialMaster != master) {
        spare.setAll(0, music);
        _limit(spare, sr, master, ceiling);
      }
      final kp = _kPower(spare, sr, into: power);
      var on = globalOn;
      double gap;
      if (round == 0 || !capped.contains(true)) {
        gap = globalOn
            ? gapLu(kp)
            : _gatedDb(kp, sr, (i) => part[i] >= 2) -
                  _gatedDb(kp, sr, (i) => part[i] == 1);
      } else {
        final keep = Uint8List(frames);
        var left = 0, bk = 0;
        for (var i = 0; i < frames; i++) {
          if (part[i] != 2) continue;
          final t = i / sr;
          while (bk < nb && t >= breaks[bk].end) {
            bk++;
          }
          if (!capped[regionAt(t, bk)]) {
            keep[i] = 1;
            left++;
          }
        }
        on = globalOn && left >= 4 * sr;
        gap =
            _gatedDb(kp, sr, (i) => keep[i] == 1) -
            _gatedDb(kp, sr, (i) => part[i] == 1);
      }
      if (round == 0) rawGap = gap;
      final c = on
          ? (restGapOf(ref) - gap).clamp(-3.0 - restCorr, 4.0 - restCorr)
          : 0.0;
      if (round > 0 && c.abs() < 0.2) break;
      restCorr += c;
      final target = List<double>.filled(nb + 3, 0);
      if (round == 0) {
        target[introAt] = target[outroAt] = target[otherAt] = c;
        final kicksLu = _gatedDb(kp, sr, (i) => part[i] == 1);
        final dropLen = (8 * plan.barSec * sr).round();
        for (var k = 0; k < nb; k++) {
          final (a, b) = breakSpans[k];
          var n = 0, plain = 0;
          for (var i = a; i < b; i++) {
            if (part[i] >= 2) {
              n++;
              if (skip[i] == 0) plain++;
            }
          }
          double t;
          if (breakLoud[k] && n >= 4 * sr) {
            // 1.5 LU under the reference's gap and 3.25 to 4.25 LU under the
            // drops either side of it (the part before it and the first 8
            // bars after it; all the drops when those have under 1 s),
            // without its build (with it, if that leaves under 2 s), and no
            // higher later.
            final noBuild = plain >= 2 * sr;
            final prev = secOrder.lastWhere(
              (s) => s.end <= breaks[k].start + 1e-6,
              orElse: () => breaks[k],
            );
            final from = math.min(a, math.max(0, (prev.start * sr).round()));
            final to = math.min(frames, b + dropLen);
            var nearN = 0;
            for (var i = from; i < to; i++) {
              if (part[i] == 1) nearN++;
            }
            final nearLu = nearN >= sr
                ? _gatedDb(
                    Float32List.sublistView(kp, from, to),
                    sr,
                    (i) => part[from + i] == 1,
                  )
                : kicksLu;
            final own =
                _gatedDb(
                  Float32List.sublistView(kp, a, b),
                  sr,
                  (i) => part[a + i] >= 2 && (!noBuild || skip[a + i] == 0),
                ) -
                nearLu;
            // Left alone within 0.5 LU of that: it already leaves room
            // (2.75 to 4.75 LU under the drops).
            final want = (restGapOf(ref) - 1.5).clamp(-4.25, -3.25);
            t = own > want + 0.5
                ? want + 0.5 - own
                : own < want - 0.5
                ? want - 0.5 - own
                : 0.0;
            t = t.clamp(-6.0, 4.0);
            most[k] = t;
          } else if (breakLoud[k] || n < sr) {
            t = breakLoud[k] ? math.min(0.0, c) : c;
            // A loud break too short to measure never goes up (in the
            // second look either).
            if (breakLoud[k]) most[k] = math.min(most[k], 0.0);
          } else {
            final ownAbs = _gatedDb(
              Float32List.sublistView(kp, a, b),
              sr,
              (i) => part[a + i] >= 2,
            );
            // With 4 s, to the reference's gap on its own; shorter, the
            // global correction.
            t = n >= 4 * sr
                ? (restGapOf(ref) - (ownAbs - kicksLu)).clamp(-6.0, restCorr)
                : c;
            // The drop after it stays 1.5 LU over it: its first 8 bars, and
            // all of it.
            final e = math.min(frames, b + dropLen);
            final next = secOrder.firstWhere(
              (s) => s.start >= breaks[k].end - 1e-6,
              orElse: () => secOrder.last,
            );
            final whole = math.min(frames, (next.end * sr).round());
            var d = 0;
            for (var i = b; i < e; i++) {
              if (part[i] == 1) d++;
            }
            if (d >= sr) {
              final dropAbs = math.min(
                _gatedDb(
                  Float32List.sublistView(kp, b, e),
                  sr,
                  (i) => part[b + i] == 1,
                ),
                _gatedDb(
                  Float32List.sublistView(kp, b, math.max(b, whole)),
                  sr,
                  (i) => part[b + i] == 1,
                ),
              );
              // The break as heard (without its build, which a filter or a
              // roll makes quieter or louder), if 2 s of it are left.
              final body = plain >= 2 * sr
                  ? _gatedDb(
                      Float32List.sublistView(kp, a, b),
                      sr,
                      (i) => part[a + i] >= 2 && skip[a + i] == 0,
                    )
                  : ownAbs;
              most[k] = math.max(-6.0, dropAbs - 1.5 - body);
              t = math.min(t, most[k]);
            }
          }
          target[k] = t;
        }
        apply(target);

        // The limiter trial: each part without kicks (outside its builds
        // and the cut-music pauses) may get 1.5 dB of reduction most of the
        // time (95 %) and 3 dB at its peak; a part over that comes down by
        // the difference, and stays at most there.
        spare.setAll(0, music);
        _limit(spare, sr, master, ceiling, gains: gains);
        // (The gains of each, all in one list: first how many it has.)
        final count = List<int>.filled(nb + 2, 0);
        void each(void Function(int region, double gain) of) {
          var bk = 0;
          for (var i = 0; i < math.min(frames, restEnd); i++) {
            if (part[i] == 1 || rest[i] < 0.5 || skip[i] == 1) continue;
            final t = i / sr;
            while (bk < nb && t >= breaks[bk].end) {
              bk++;
            }
            final at = regionAt(t, bk);
            if (at < nb + 2) of(at, gains[i]);
          }
        }

        each((at, _) => count[at]++);
        final red = [for (final n in count) Float32List(n < sr ? 0 : n)];
        final filled = List<int>.filled(nb + 2, 0);
        each((at, gain) {
          if (red[at].isNotEmpty) red[at][filled[at]++] = gain;
        });
        final lower = List<double>.of(corr);
        for (var r = 0; r < nb + 2; r++) {
          final v = red[r];
          if (v.isEmpty) continue;
          // (The reduction 95 % of them stay under: the gain so many places
          // before the largest.)
          final n = v.length - 1;
          final p95 = -db(nthSmallest(v, n - (n * 0.95).round()));
          final top = -db(v.reduce(math.min));
          final cut = math.max(0.0, math.max(p95 - 1.5, top - 3));
          if (cut < 0.1) continue;
          lower[r] = math.max(-9.0, corr[r] - cut);
          most[r] = math.min(most[r], lower[r]);
          capped[r] = true;
        }
        if (capped.contains(true)) apply(lower);
      } else {
        for (var r = 0; r < nb + 3; r++) {
          target[r] = math.min(
            most[r],
            (corr[r] + c).clamp(math.min(-6.0, corr[r]), 4.0),
          );
        }
        apply(target);
      }
    }
    final steps = taped(() => applied);
    if (MixTape.replaying) [...steps].forEach(apply);
    breakCorr.setAll(0, corr.sublist(0, nb));
  }
  // Kicks that leave the breaks to the song.
  var kickDowns = const <KickDown>[];
  if (rule?.breakUnder case final below? when enough) {
    kickDowns = kicksUnderSong(
      music,
      kickTrack,
      sr,
      [
        for (final (k, s) in secOrder.indexed)
          (k == 0 ? 0.0 : secOrder[k - 1].end, s.start),
      ],
      4 * plan.kickBeat,
      kickGain: kickGain,
      under: below - kickOffset,
      asked: [...plan.partKickDb, ...plan.ownKickDb],
      drums: percTrack,
      alsoIn: identical(inMix, kickTrack) ? null : inMix,
      sung: knowsVoice ? voice.sungAt : null,
    );
  }
  // Builds that sag before their drop rise into it (see [liftBuilds]), as
  // the level rules left them.
  liftBuilds(
    music,
    sr,
    plan,
    headroom: ceiling / master,
    kicks: kickTrack,
    inMix: identical(inMix, kickTrack) ? null : inMix,
    perc: percTrack,
  );
  // --- Sound FX (zaag_sfx) ---
  // After the level corrections (nothing above heard them), before the
  // limiter (it catches their peaks with the rest).
  // (What they add, for the ride of the volume: see there.)
  Float32List? sfxOnly;
  if (sfxDuck != null) {
    if (o.smoothVolume) sfxOnly = Float32List.fromList(music);
    sfx!.report = mixSfxLayer(
      music,
      sr,
      sfx,
      duck: sfxDuck,
      sections: sections,
      pauses: plan.pauses,
      kickTrack: kickTrack,
      kickGain: kickGain,
      percTrack: percTrack,
      level: levels?.song,
    );
    if (sfxOnly != null) {
      for (var i = 0; i < 2 * frames; i++) {
        sfxOnly[i] = music[i] - sfxOnly[i];
      }
    }
  }
  // --- end Sound FX ---

  // Kick and song of the drops pressed into one, as loud as they are asked to
  // be: on top of the level everything has by now, so what is around the
  // drops stays where it is.
  final press = pressK == null
      ? null
      : DropPress(
          frames,
          sr,
          allDrops,
          master: master,
          ceiling: ceiling,
          sung: sungTrack,
          kicks: [
            for (final h in hits)
              if (h.maxLen > 0.02) (h.t, h.t + h.maxLen),
          ],
          quiet: quiet,
          phrase: 32 * plan.kickBeat,
          // What is asked of the kicks and of the singing against the style's
          // own: at the ceiling only their shares of it can say so.
          kickDb: kickOffset,
          partDb: plan.partKickDb,
          voiceDb:
              (o.voiceAhead - 3).clamp(-3.0, 6.0) +
              (o.vocalDb > kVocalSetDb ? o.vocalDb - kVocalSetDb : 0),
        );
  var pressDb = 0.0;
  Float32List? pressed; // what of it is no kick
  late final other = Float32List(2 * frames);
  if (press != null) {
    // (Kicks past the limits are pressed harder, and only a little louder:
    // there is not much left over it.)
    // (Kicks turned down leave a quieter drop, not a louder song.)
    final to =
        pressK! +
        0.4 * o.power.drive +
        0.5 * kickOffset.clamp(kKickDbRange.wideMin, 0.0);
    // (Only the drops are measured, each with a moment before it.)
    final spans = <(int, int)>[];
    for (var i = 0; i < frames; i++) {
      if (part[i] != 1) continue;
      final from = math.max(0, i - (0.1 * sr).round());
      while (i < frames && part[i] == 1) {
        i++;
      }
      if (spans.isNotEmpty && from <= spans.last.$2) {
        spans.last = (spans.last.$1, i);
      } else {
        spans.add((from, i));
      }
    }
    // What of it is no kick: it is as loud between them as under them.
    final rest = pressed = spare;
    for (var i = 0; i < 2 * frames; i++) {
      rest[i] = music[i] - inMix[i] * kickGain;
    }
    double loud(double drive) {
      final x = press.of(
        music,
        drive,
        song: rest,
        voiceDb: drive,
        fine: false,
        parts: false,
        into: other,
      );
      for (final (a, b) in spans) {
        _kPower(
          Float32List.sublistView(x, 2 * a, 2 * b),
          sr,
          into: Float32List.sublistView(power, a, b),
        );
      }
      return db(master) + _gatedDb(power, sr, (i) => part[i] == 1);
    }

    // (Most edits want all of it.)
    pressDb = kPressMaxDb;
    var slope = 0.7; // dB louder per dB of drive
    double? was, had;
    for (var round = 0; round < 4 && !MixTape.replaying; round++) {
      final now = loud(pressDb);
      if ((to - now).abs() < 0.05) break;
      if (was != null && (pressDb - had!).abs() > 0.05) {
        slope = ((now - was) / (pressDb - had)).clamp(0.3, 1.0);
      }
      (was, had) = (now, pressDb);
      pressDb = (pressDb + (to - now) / slope).clamp(0.0, kPressMaxDb);
      if (pressDb == had) break;
    }
    pressDb = taped(() => pressDb);
    // The kick that rings on after a drop starts as loud as that ends.
    final lands = taped(
      () => press.landings(
        other,
        music,
        rest,
        pressDb,
        plan.kickBeat,
        voiceDb: pressDb,
      ),
    );
    for (final (k, d) in allDrops.indexed) {
      if (lands[k] == 1) continue;
      final from = 2 * (d.end * sr).round();
      for (
        var i = from;
        i < math.min(2 * frames, 2 * (d.rings * sr).round());
        i++
      ) {
        music[i] += (lands[k] - 1) * inMix[i] * kickGain;
        kickTrack[i] *= lands[k];
        if (!identical(inMix, kickTrack)) inMix[i] *= lands[k];
      }
    }
    // Now the parts the user turned up or down: the other ones are as loud as
    // they were.
    if (plan.partKickDb.isNotEmpty) {
      final was = other..setAll(0, kickTrack);
      applyPartKickDb(kickTrack, sr, plan.partKickDb);
      if (!identical(inMix, kickTrack)) {
        applyPartKickDb(inMix, sr, plan.partKickDb);
      }
      for (var i = 0; i < 2 * frames; i++) {
        music[i] += (kickTrack[i] - was[i]) * kickGain;
      }
    }
  }

  // 5. Ending, after mastering so it doesn't change the loudness. How many
  //    frames of [x] are left.
  int endOf(Float32List x) {
    var keep = frames;
    final endT = plan.endTime;
    if (o.ending == Ending.fade) {
      final len = math.min(plan.barSec * plan.fadeBars, frames / sr * 0.3);
      final a = ((frames / sr - len) * sr).round();
      for (var i = math.max(0, a); i < frames; i++) {
        final u = 1 - (i - a) / (frames - a);
        final g = u * u; // fades like a fader, not a ramp
        x[2 * i] *= g;
        x[2 * i + 1] *= g;
      }
    } else if (o.ending == Ending.tapeStop && endT != null) {
      // The last kick bar (at most 2 s) slows from full speed to a halt:
      // speed 1 -> 0, so pitch drops with it; level follows the speed.
      final tape = math.min(2.0, plan.kickBeat * 4);
      final ts = endT - tape;
      final src = Float32List.fromList(x);
      final i0 = (ts * sr).round();
      final n = (tape * sr).round();
      for (var j = 0; j < n && i0 + j < frames; j++) {
        final u = j / n;
        final pos = i0 + (j - j * u / 2); // integral of speed (1 - u)
        final p0 = pos.floor();
        final fr = pos - p0;
        final g = math.sqrt(1 - u);
        for (var c = 0; c < 2; c++) {
          final x0 = src[2 * p0 + c];
          final x1 = src[2 * math.min<int>(frames - 1, p0 + 1) + c];
          x[2 * (i0 + j) + c] = ((x0 + (x1 - x0) * fr) * g).toDouble();
        }
      }
      keep = math.min(frames, i0 + n);
    } else if ((o.ending == Ending.lastKick || plan.endsOnKick) &&
        endT != null) {
      // The music is already fading out (see cutAt); keep the last kick's
      // ring (as long as the kick sample, at most 4 s) plus a moment, and the
      // music's fade, whichever is longer, then a short fade.
      final ring = math.min(
        math.max(
          kickFor(hits.last).length ~/ 2,
          ((hits.last.hold == null ? 0 : hits.last.maxLen) * sr).round(),
        ),
        4 * sr,
      );
      keep = math.min(
        frames,
        (endT * sr).round() +
            math.max(
              ring + (0.25 * sr).round(),
              ((cutLen + 0.05) * sr).round(),
            ),
      );
      final f = (0.3 * sr).round();
      for (var i = math.max(0, keep - f); i < keep; i++) {
        final g = (keep - i) / f;
        x[2 * i] *= g;
        x[2 * i + 1] *= g;
      }
    } else if (o.ending == Ending.natural) {
      naturalEndFade(x, sr, plan.barSec, outroStart: secOrder.lastOrNull?.end);
    }
    return keep;
  }

  // (Found on the edit as it would be without it, further down.)
  VolumeRide? ride;

  // [x] as it is saved. [alone]: without the kicks.
  double mastered(Float32List x, {required bool alone}) {
    // The drums of the song under the long kicks, not over them. (Pressed into
    // one with them they cannot be.)
    if (steady && press == null) {
      steadyHolds(
        x,
        kickTrack,
        sr,
        gain: kickGain,
        room: ceiling / master,
        spans: holdSpans,
        bed: alone,
      );
    }
    final red = _limit(x, sr, master, ceiling, gains: gains);
    if (ride case final r?) {
      r.on(x, sr);
      _limit(x, sr, 1, ceiling);
    }
    return red;
  }

  // The mix without its kicks, in [x]: the editor's own play in place of them.
  void withoutKicks(Float32List x) {
    for (var i = 0; i < 2 * frames; i++) {
      x[i] = music[i] - inMix[i] * kickGain;
    }
    press?.partOf(x, music, pressDb, voiceDb: pressDb, into: x);
  }

  if (adaptiveMix && o.smoothVolume && secOrder.isNotEmpty) {
    // (The sound FX keep the level they were given: it does not hear them, and
    // what it will take off them is put on here.)
    void fx(double Function(int frame) gain) {
      if (sfxOnly case final s?) {
        for (var i = 0; i < 2 * frames; i++) {
          if (s[i] == 0) continue;
          final v = s[i] * gain(i ~/ 2);
          music[i] += v;
          if (pressed != null) pressed[i] += v;
        }
      }
    }

    fx((_) => -1);
    final r = taped(() {
      final x = Float32List.fromList(music);
      press?.of(music, pressDb, song: pressed, voiceDb: pressDb, into: x);
      mastered(x, alone: false);
      return VolumeRide.of(
        _kPower(x, sr, into: power),
        sr,
        drops: [for (final s in secOrder) (s.start, s.end)],
        gaps: [...quiet, for (final s in plan.ownKickDb) (s.start, s.end)],
        own: [
          for (final s in plan.partKickDb) (s.start, s.end),
          for (final s in plan.voiceParts)
            if (s.db != 0) (s.start, s.end),
        ],
        beat: plan.kickBeat,
      );
    });
    fx((i) => 1 / r.gainAt(i, sr));
    ride = r;
  }

  if (onBed != null) {
    try {
      MixTape.aside(() {
        withoutKicks(other);
        mastered(other, alone: true);
        endOf(other);
      });
      onBed(other);
    } catch (_) {
      // (The edit itself is there without it.)
    }
  }
  // (For the second pass: what the press leaves of the kicks.)
  final tape = MixTape.now;
  Float32List? noKicks;
  if (tape != null && press != null && levels == null) {
    withoutKicks(noKicks = Float32List(2 * frames));
  }
  if (levels != null) {
    // The mixer: the song as its tracks came in, the kicks at their volume.
    withoutKicks(music);
    final kicks = tape?.pressedKicks;
    final fx = levels.kickFx;
    final turned = fx == null ? null : Float32List(2 * frames);
    for (var i = 0; i < 2 * frames; i++) {
      final g = levels.kicks.at(i ~/ 2);
      final k = (kicks == null ? inMix[i] * kickGain : kicks[i]) * g;
      turned == null ? music[i] += k : turned[i] = k;
      kickTrack[i] *= g;
    }
    if (turned != null) {
      fx!(turned);
      for (var i = 0; i < 2 * frames; i++) {
        music[i] += turned[i];
      }
    }
  } else if (bed) {
    if (press == null) {
      withoutKicks(music);
    } else {
      withoutKicks(other);
      music.setAll(0, other);
    }
  } else {
    press?.of(music, pressDb, song: pressed, voiceDb: pressDb, into: music);
    if (noKicks != null) {
      for (var i = 0; i < 2 * frames; i++) {
        noKicks[i] = music[i] - noKicks[i];
      }
      tape!.pressedKicks = noKicks;
    }
  }
  final maxRed = mastered(music, alone: bed);

  // The balance as it came out (for the stats).
  final limOnHit = enough ? onHitRed(gains) : 0.0;
  var limOnPerc = 0.0;
  if (percProbes.isNotEmpty) {
    var s = 0.0;
    var k = 0;
    for (final (a, b) in percProbes) {
      for (var i = math.max(0, a); i < math.min(b, frames); i++) {
        s -= db(gains[i]);
        k++;
      }
    }
    if (k > 0) limOnPerc = s / k;
  }
  final outK = _kPower(music, sr, into: power);
  // The ordinary parts without kicks, or with too few of them all of them.
  final restGap = restFrames >= 8 * sr
      ? gapLu(outK)
      : restFrames + loudFrames >= 8 * sr
      ? _gatedDb(outK, sr, (i) => part[i] >= 2) -
            _gatedDb(outK, sr, (i) => part[i] == 1)
      : 0.0;
  var punch = 0.0;
  if (enough) {
    final ducks = [
      for (final h in hits)
        if (h.duck > 0) h.t,
    ];
    final on = <(int, int)>[], off = <(int, int)>[];
    var j = 0;
    for (final t in probes) {
      while (j < ducks.length && ducks[j] <= t + 1e-6) {
        j++;
      }
      if (j >= ducks.length) break;
      final gap = ducks[j] - t;
      if (gap > 0.5) continue;
      on.add(((t * sr).round(), ((t + 0.05) * sr).round()));
      off.add((((t + 0.5 * gap) * sr).round(), ((t + 0.9 * gap) * sr).round()));
    }
    if (on.isNotEmpty) punch = _powerDb(outK, on) - _powerDb(outK, off);
  }

  final keep = endOf(music);
  var peak = 0.0;
  for (final v in music) {
    peak = math.max(peak, v.abs());
  }
  return RenderStats(
    20 * math.log(musicGain) / math.ln10,
    20 * math.log(master) / math.ln10,
    maxRed,
    _rmsDb(music, sections, sr),
    peak,
    oldKickVsSongDb: kickDb - 0.92 - songDb,
    frames: keep,
    vocalVsKickDb: vocalVsKick,
    hits: enough ? probes.length : 0,
    kickHitVsMusicK: enough ? hitKNow + kickCorr : 0,
    holdVsMusicK: holdVsMusic,
    onHitVoiceDb: enough ? voiceNow + kickCorr : 0,
    onHitBassDb: onHitBass,
    bassSteps: bassSteps,
    limOnHitDb: limOnHit,
    punchDb: punch,
    restGapLu: restGap,
    hpHz: hpHz,
    bassResidueDb: residue?[hpAt] ?? 0,
    bodyLossDb: body == null ? 0 : _passedDb(body, 130, 300, hpHz) ?? 0,
    carveDb: carveDb,
    kickCorrDb: kickCorr,
    masterTrimDb: 20 * math.log(master / master0) / math.ln10 + loudCutDb,
    restCorrDb: restCorr,
    rawHitK: rawHitK,
    rawVoiceDb: rawVoice,
    rawResidueDb: residue?[0] ?? 0,
    rawRestGapLu: ref == null ? restGap : rawGap,
    kickTrackDb: kickDb,
    restSpanCorrDb: breakCorr,
    kickDowns: kickDowns,
    bankTrimDb: bankTrimDb,
    percHits: percTrack == null ? 0 : plan.perc.length,
    dembowRatio: dembowRatio,
    songDembow: songDembow,
    songKit: songKit,
    percVsKickLu: percVsKickLu,
    percVsMixLu: percVsMixLu,
    limOnPercDb: limOnPerc,
    songUpDb: songUpDb,
    songUps: songUps,
    songLift: songLift,
    voiceUpDb: voiceUpDb,
    pressDb: pressDb,
  );
}

/// The "natural" ending of [music] (interleaved stereo at [sr], mastered):
/// a source that stops dead at full level (loopable game music often does)
/// gets a short fader fade instead of a hard cut. Only when its last 100 ms
/// are louder than -40 dBFS RMS; then the last bar of [barSec], at most 2 s
/// and 30 % of the outro (from [outroStart], the end of the last kick
/// section) or of the whole edit when there is no outro, fades like
/// [Ending.fade] does. A quiet ending is left exactly as it is.
void naturalEndFade(
  Float32List music,
  int sr,
  double barSec, {
  double? outroStart,
}) {
  final frames = music.length ~/ 2;
  final n = math.min(frames, (0.1 * sr).round());
  if (n == 0) return;
  var s = 0.0;
  for (var i = 2 * (frames - n); i < 2 * frames; i++) {
    s += music[i] * music[i];
  }
  if (s / (2 * n) <= 1e-4) return; // -40 dBFS
  final dur = frames / sr;
  final outro = outroStart == null ? 0.0 : dur - outroStart;
  final room = 0.3 * (outro > 0.05 ? outro : dur);
  final len = math.min(math.min(barSec, 2.0), room);
  final a = ((dur - len) * sr).round();
  if (a >= frames) return;
  for (var i = math.max(0, a); i < frames; i++) {
    final x = 1 - (i - a) / (frames - a);
    final g = x * x; // fades like a fader, not a ramp
    music[2 * i] *= g;
    music[2 * i + 1] *= g;
  }
}

/// The loudest the kick parts may be to the ear (dB K-weighted and gated,
/// like a loudness meter, through the limiter at the master gain). The
/// master brings them to -9 dBFS RMS; a style whose kicks carry less sub
/// (Slowtempo, Zaagahton, Zaag bounce, at times Downtempo) is louder to
/// the ear at that RMS: -6.3..-7.4 against -7.7..-9.2 for the other
/// styles on four songs, and 0.8-1.8 LU louder in the output. Those come
/// down to this; the others (Latin zaag -7.85..-8.14) keep the RMS rule.
const kMasterMaxK = -7.5;

/// How loud the press makes their drops ([KickMixRule.pressK]).
const kPhrasePressK = -5.0;

/// How much more of the middle their kicks get, dB.
const kPhraseMidDb = 5.0;

/// The most the drops are pushed into the press, dB ([KickMixRule.pressK]).
const kPressMaxDb = 11.0;

/// How much a build rises over its course (LU, its last moments against
/// its first quarter) at least: see [liftBuilds].
const kBuildRiseLu = 2.0;

/// The most [liftBuilds] adds to a build, dB.
const kBuildLiftMaxDb = 4.0;

/// How far under the drop after it (its first 2 s) a lifted build stays,
/// LU.
const kBuildUnderDropLu = 2.0;

/// The most limiting a lift may cause on a build's peaks, dB.
const kBuildLimitDb = 2.0;

/// Builds that sag: a build's high-pass ramp takes the music's low end out
/// (from 200 Hz over a loud break, up to 0.7-1.5 kHz) and the roll's kicks
/// thin out with it, so over a loud song the build fell 2-5 LU just before
/// the drop instead of rising into it (81 of 329 builds after a loud
/// break on five songs, measured on the output). Each build
/// ([ZaagPlan.builds]) up to its gap whose last quarter is not
/// [kBuildRiseLu] over its first (K-weighted, as the mix stands after the
/// level rules) gets the difference as a riser: a lift growing as the
/// square of the way to the last quarter, all of it there, smoothed over
/// 1 s. Never a cut, at most [kBuildLiftMaxDb], never past
/// [kBuildUnderDropLu] under the drop's first 2 s, and never so far that
/// the limiter would take more than [kBuildLimitDb] off its peaks
/// ([headroom]: the peak the mix may have before the limiter, ceiling over
/// master gain). The gap keeps the lift the build ended with; the drop
/// gets none. The dives and the bass-cut builds ([BuildStyle.cutsBass])
/// fall on purpose: left alone. [kicks] and [perc] (the kick and
/// percussion tracks as they sit in [music]) get the same gain, and so does
/// [inMix] (the kicks once more, where a snare dipped them in [music]).
/// Returns the largest lift per build, dB.
List<double> liftBuilds(
  Float32List music,
  int sr,
  ZaagPlan plan, {
  required double headroom,
  Float32List? kicks,
  Float32List? inMix,
  Float32List? perc,
}) {
  final frames = music.length ~/ 2;
  final lifts = <double>[];
  for (final b in plan.builds) {
    var kind = BuildStyle.roll;
    for (var i = 0; i < plan.buildDrops.length; i++) {
      if ((plan.buildDrops[i] - b.end).abs() < 1e-6 &&
          i < plan.buildKinds.length) {
        kind = plan.buildKinds[i];
      }
    }
    if (kind == BuildStyle.dive || kind.cutsBass) {
      lifts.add(0);
      continue;
    }
    // Up to the gap (the music's cut before the drop), if it has one.
    var e = b.end;
    for (final p in plan.pauses) {
      if (p.cutMusic && p.start > b.start + 1e-6 && p.start < e) e = p.start;
    }
    final len = e - b.start;
    if (len < 2 || b.start < 0) {
      lifts.add(0);
      continue;
    }
    // K-weighted power from half a second before the build (the filters
    // settle) to 2 s into the drop.
    final a0 = math.max(0, ((b.start - 0.5) * sr).round());
    final a1 = math.min(frames, ((b.end + 2.05) * sr).round());
    if (a1 - a0 < sr) {
      lifts.add(0);
      continue;
    }
    final p = _kPower(Float32List.sublistView(music, 2 * a0, 2 * a1), sr);
    double powDb(double t0, double t1) => taped(() {
      final i0 = ((t0 * sr).round() - a0).clamp(0, p.length);
      final i1 = ((t1 * sr).round() - a0).clamp(0, p.length);
      if (i1 <= i0) return -100;
      var s = 0.0;
      for (var i = i0; i < i1; i++) {
        s += p[i];
      }
      return 10 * math.log(s / (i1 - i0) + 1e-20) / math.ln10;
    });

    double peakAt(double t0, double t1) => taped(() {
      final i0 = math.max(0, (t0 * sr).round());
      final i1 = math.min(frames, (t1 * sr).round());
      var m = 0.0;
      for (var i = 2 * i0; i < 2 * i1; i++) {
        m = math.max(m, music[i].abs());
      }
      return m;
    });

    final start = powDb(b.start, b.start + len / 4);
    final end = powDb(e - len / 4, e);
    final drop = b.end + 2.05 <= frames / sr
        ? powDb(b.end + 0.05, b.end + 2.05)
        : double.infinity;
    // What the build's last quarter lacks.
    final short = math.min(
      math.min(start + kBuildRiseLu - end, kBuildLiftMaxDb),
      drop - kBuildUnderDropLu - end,
    );
    if (short < 0.1) {
      lifts.add(0);
      continue;
    }
    // Per 100 ms: the riser's share of it (rising as the square of the
    // way to the last quarter, all of it there), at most what the peaks
    // leave room for; then smoothed over 1 s.
    const hop = 0.1;
    final n = (len / hop).floor() + 1;
    final need = List<double>.filled(n, 0);
    for (var k = 0; k < n; k++) {
      final t = b.start + k * hop;
      final u = math.min(1.0, (t - b.start) / (0.75 * len));
      final pk = peakAt(t - 0.2, t + 0.2);
      final room = pk <= 0
          ? kBuildLiftMaxDb
          : 20 *
                math.log(headroom * math.pow(10, kBuildLimitDb / 20) / pk) /
                math.ln10;
      need[k] = math.min(short * u * u, math.max(0.0, room));
    }
    final lift = List<double>.filled(n, 0);
    for (var k = 0; k < n; k++) {
      var s = 0.0;
      var c = 0;
      for (var j = math.max(0, k - 5); j <= math.min(n - 1, k + 5); j++) {
        s += need[j];
        c++;
      }
      lift[k] = s / c * math.min(1.0, k * hop / 1.0);
    }
    lifts.add(lift.reduce(math.max));
    if (lifts.last < 0.05) continue;
    // Per frame: the lift (dB) between the 100 ms points, held through the
    // gap, back to 0 over the 10 ms before the drop.
    final f0 = math.max(0, (b.start * sr).round());
    final f1 = math.min(frames, (b.end * sr).round());
    final fade = (0.01 * sr).round();
    for (var i = f0; i < f1; i++) {
      final t = i / sr;
      final x = ((math.min(t, e) - b.start) / hop).clamp(0.0, n - 1.0);
      final k = x.floor();
      final fr = x - k;
      var d = k + 1 < n ? lift[k] * (1 - fr) + lift[k + 1] * fr : lift[k];
      if (f1 - i < fade) d *= (f1 - i) / fade;
      if (d <= 0) continue;
      final g = math.pow(10, d / 20).toDouble();
      for (final buf in [music, ?kicks, ?inMix, ?perc]) {
        buf[2 * i] *= g;
        buf[2 * i + 1] *= g;
      }
    }
  }
  return lifts;
}

/// Lookahead peak limiter, in place. Returns the largest gain reduction (dB).
/// [gains], when given, gets the limiter's gain per frame (1 = untouched).
double _limit(
  Float32List x,
  int sr,
  double preGain,
  double ceiling, {
  Float32List? gains,
}) {
  final frames = x.length ~/ 2;
  final look = (0.003 * sr).round();
  final relCoef = math.exp(-1 / (0.06 * sr));
  final atkCoef = math.exp(-1 / (look / 4.0));
  // Needed gain per frame, with a sliding minimum over the lookahead.
  // Peak of frame i including the peaks between it and the next sample
  // (4x Catmull-Rom interpolation): true-peak limiting, so the file does not
  // clip once it is converted back to analog or encoded.
  final last = frames - 1;
  // (Between samples it is at most 1.25 times what they are: under this
  // nothing can go over the ceiling.)
  final quiet = ceiling / preGain / 1.26;
  double need(int i) {
    if (i >= frames) return 1;
    final i0 = 2 * (i > 0 ? i - 1 : 0), i1 = 2 * i;
    final i2 = 2 * (i < last ? i + 1 : last);
    final i3 = 2 * (i + 1 < last ? i + 2 : last);
    var p = 0.0;
    for (var c = 0; c < 2; c++) {
      final y0 = x[i0 + c], y1 = x[i1 + c], y2 = x[i2 + c], y3 = x[i3 + c];
      if (y0.abs() <= quiet &&
          y1.abs() <= quiet &&
          y2.abs() <= quiet &&
          y3.abs() <= quiet) {
        continue;
      }
      final a = y2 - y0, b = 2 * y0 - 5 * y1 + 4 * y2 - y3;
      final d = 3 * (y1 - y2) + y3 - y0;
      final v0 = y1.abs();
      final v1 = (y1 + 0.125 * (a + 0.25 * (b + 0.25 * d))).abs();
      final v2 = (y1 + 0.25 * (a + 0.5 * (b + 0.5 * d))).abs();
      final v3 = (y1 + 0.375 * (a + 0.75 * (b + 0.75 * d))).abs();
      if (v0 > p) p = v0;
      if (v1 > p) p = v1;
      if (v2 > p) p = v2;
      if (v3 > p) p = v3;
    }
    p *= preGain;
    return p > ceiling ? ceiling / p : 1;
  }

  // The frames ahead with increasing need values, and a ring of the upcoming
  // needs, so values are read before being changed.
  final size = look + 1;
  final needs = Float64List(size), at = Int32List(size);
  final dq = Int32List(size); // the frame of each, in a ring as well
  var head = 0, count = 0, now = 0; // now: the place of frame i in [needs]
  void enter(int k, int place) {
    final v = needs[place];
    while (count > 0) {
      var j = head + count - 1;
      if (j >= size) j -= size;
      if (needs[at[j]] < v) break;
      count--;
    }
    var j = head + count;
    if (j >= size) j -= size;
    dq[j] = k;
    at[j] = place;
    count++;
  }

  for (var k = 0; k <= look; k++) {
    needs[k] = need(k);
  }
  var g = 1.0;
  var maxRed = 1.0;
  for (var k = 0; k <= look; k++) {
    enter(k, k);
  }
  for (var i = 0; i < frames; i++) {
    while (dq[head] < i) {
      if (++head == size) head = 0;
      count--;
    }
    final target = needs[at[head]];
    if (target < g) {
      g = target + (g - target) * atkCoef;
      if (g > target && dq[head] == i) g = target; // reached the peak itself
    } else {
      g = target + (g - target) * relCoef;
    }
    if (g < maxRed) maxRed = g;
    if (gains != null) gains[i] = g;
    final gg = preGain * g;
    final l = x[2 * i] * gg;
    final r = x[2 * i + 1] * gg;
    x[2 * i] = l > ceiling
        ? ceiling
        : l < -ceiling
        ? -ceiling
        : l;
    x[2 * i + 1] = r > ceiling
        ? ceiling
        : r < -ceiling
        ? -ceiling
        : r;
    // Slide the window: frame i + look + 1 enters (still unprocessed), in
    // the place of this one.
    final nxt = i + size;
    if (dq[head] == i) {
      if (++head == size) head = 0;
      count--;
    }
    needs[now] = need(nxt);
    enter(nxt, now);
    if (++now == size) now = 0;
  }
  return 20 * math.log(maxRed) / math.ln10;
}

/// How loud the echo in a silence starts, against the music that led into
/// it (see [gapTails]).
const kGapTailDb = -6.0;

/// The silences the plan cuts into the song ([Pause.cutMusic]: the gap
/// before a drop, a breath, a stop before the song lifts) ring out instead
/// of dropping dead: the last beat of the music before each one, in
/// [music] (stereo, as it plays), echoes on through it. Dotted-eighth
/// repeats, each one quieter, darker and thinner (no low end under
/// 200 Hz, so the kick that comes back stays alone), lean left and right
/// in turn; the first plays [kGapTailDb] under the music of the 2 bars
/// before, never louder than its peak. The tail fades out before the silence ends,
/// so the drop still comes in out of a moment of quiet. [beat] is the
/// song's beat in seconds. Silences under 0.15 s stay silent.
void gapTails(Float32List music, int sr, List<Pause> pauses, double beat) {
  final frames = music.length ~/ 2;
  final delay = math.max(1, (0.75 * beat * sr).round());
  const feedback = 0.45;
  // Damping in the loop: a one-pole low-pass (about 6 kHz) and a one-pole
  // high-pass (about 200 Hz).
  final lpA = 1 - math.exp(-2 * math.pi * 6000 / sr);
  final hpA = 1 / (1 + 2 * math.pi * 200 / sr);
  final wet = math.pow(10, kGapTailDb / 20).toDouble();
  for (final p in pauses) {
    if (!p.cutMusic) continue;
    final s0 = (p.start * sr).round();
    final s1 = math.min(frames, (p.end * sr).round());
    if (s1 - s0 < (0.15 * sr).round() || s0 <= 0) continue;
    // The beat that led into the silence (up to its 6 ms fade).
    final from = math.max(0, s0 - (beat * sr).round());
    final src0 = math.max(from, s0 - (0.006 * sr).round());
    // Its level: the music over the 2 bars before (a build's last beat
    // is often only a thin, high-passed riser: the echo still has to be
    // heard), and its peak there.
    final bars = math.max(0, s0 - (8 * beat * sr).round());
    var peak = 0.0, srcE = 0.0;
    for (var i = bars; i < src0; i++) {
      final l = music[2 * i], r = music[2 * i + 1];
      peak = math.max(peak, math.max(l.abs(), r.abs()));
      srcE += 0.25 * (l + r) * (l + r);
    }
    if (peak <= 0 || src0 <= from) continue;
    final srcRms = math.sqrt(srcE / (src0 - bars));
    // One delay line (the middle of the music), its repeats damped.
    final line = Float64List(delay);
    var w = 0;
    var lp = 0.0, hx = 0.0, hy = 0.0;
    final n = s1 - s0;
    final echo = Float64List(n);
    for (var i = from; i < s1; i++) {
      final x = i < src0 ? 0.5 * (music[2 * i] + music[2 * i + 1]) : 0.0;
      final o = line[w];
      lp += lpA * (o - lp);
      final y = hpA * (hy + lp - hx);
      hx = lp;
      hy = y;
      line[w] = x + feedback * y;
      w = (w + 1) % delay;
      if (i >= s0) echo[i - s0] = y;
    }
    // The first repeat's level against the music that led in (at most
    // 18 dB up).
    final first = math.min(n, delay);
    var e = 0.0;
    for (var k = 0; k < first; k++) {
      e += echo[k] * echo[k];
    }
    final echoRms = math.sqrt(e / first);
    if (echoRms <= 1e-9) continue;
    final gain = math.min(8.0, wet * srcRms / echoRms);
    // In over 5 ms, full for the first half of the silence, then out by
    // 30 ms before its end (a raised cosine). Each repeat leans to one
    // side (equal power), the next to the other.
    final fadeIn = math.max(1, (0.005 * sr).round());
    final fadeTo = math.max(2, n - (0.03 * sr).round());
    final fadeFrom = math.min(fadeTo - 1, n ~/ 2);
    final tail = Float32List(2 * n);
    var top = 0.0;
    for (var k = 0; k < n; k++) {
      var g = gain * math.min(1.0, k / fadeIn);
      if (k >= fadeTo) {
        g = 0;
      } else if (k > fadeFrom) {
        g *=
            0.5 +
            0.5 * math.cos(math.pi * (k - fadeFrom) / (fadeTo - fadeFrom));
      }
      // (The repeat this sample belongs to: the music's last moments come
      // back one delay later, so the first fills the first delay.)
      final left = (k ~/ delay).isEven;
      final v = echo[k] * g;
      tail[2 * k] = v * (left ? 1.2 : 0.75);
      tail[2 * k + 1] = v * (left ? 0.75 : 1.2);
      top = math.max(top, math.max(tail[2 * k].abs(), tail[2 * k + 1].abs()));
    }
    final cap = top > peak ? peak / top : 1.0;
    for (var k = 0; k < 2 * n; k++) {
      music[2 * s0 + k] += tail[k] * cap;
    }
  }
}

/// The drop moves of v3.6 (see [applyDropMoves]): the arrangement as it
/// has been, or with the moves each style's own form takes.
enum DropMoves {
  off('As they have been', 'The drops as Zaagify has always made them.'),
  on(
    'Like the records',
    'Each style takes the moves that fit it: the low end cleared before a '
        'drop, a change at the 4th and 8th bar, a busier last 4 bars, and '
        'the kicks cut off clean at the end.',
  );

  final String label, help;
  const DropMoves(this.label, this.help);

  static DropMoves named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => off);
}

/// The step-up of v3.6: the kick louder in the mids and brighter from one
/// drop to the next, on the same note (synthesized kicks of the third
/// engine; see [KickHit.stepUp]).
enum StepUp {
  off('No step-up', 'The kicks keep their notes as planned.'),
  beforeDrops(
    'Before drops',
    'Between the drops the kicks step to other notes of the key and land '
        'home on the drop (rising from below before the middle ones, high '
        'before the last; the intro stays quiet); in the last drop short '
        'moves an octave up and a falling fill.',
  ),
  beforeLast(
    'Before the last drop',
    'Only the run before the last drop (up 8, then up 10, then home) and '
        'the short moves inside it.',
  );

  final String label, help;
  const StepUp(this.label, this.help);

  static StepUp named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => off);
}

/// How a style takes the drop moves: long and Latin kicks, zaag tails,
/// tonal kicks, or the fast ones.
enum _MoveFamily { long, zaag, tonal, fast }

_MoveFamily _moveFamily(String style) => switch (style) {
  'Long zaag' ||
  'Latin zaag' ||
  'Latin growl' ||
  'Latin Growl' ||
  'Zaagahton' ||
  'Zaag bounce' ||
  'Slowtempo' ||
  'Downtempo' => _MoveFamily.long,
  'Hardstyle' ||
  'Euphoric hardstyle' ||
  'Happy hardcore' ||
  'Oldschool hardcore' => _MoveFamily.tonal,
  'Terror' || 'Frenchcore' => _MoveFamily.fast,
  _ => _MoveFamily.zaag,
};

/// Whether [h] is a long kick (not a beat of a chopped bar that stutters
/// out, see [FigureKick.stutter]).
bool _holds(KickHit h) => h.hold != null && h.hold!.end != HoldEnd.stutter;

/// The drop moves of v3.6, made to the planned [hits], [pauses] and
/// [filters] (in place; the stops they add clear the kicks under them
/// later, as every stop does). [sections] are the kick parts, [drops] the
/// starts of the drops that follow a part without kicks; [beatTime] and
/// [beatIndex] the song's beat grid; [style] the arrangement's style. Every
/// move keeps to the style's own form ([_MoveFamily]):
///
/// - A1, the low end cleared before each drop: the kicks out and the song's
///   bass cut for the last 2 bars (long and Latin kicks), the last bar
///   (zaag tails) or the last beat (tonal and fast styles), ending on the
///   drop. Never into the part before.
/// - A2, the entry: long and Latin kicks come in 2 beats early (two kicks
///   before the drop); zaag tails rest on the drop's first beat and come in
///   on its second.
/// - A3, the phrase ends of a part: the 4th bar of each 8 plays its last
///   3 beats 3 dB down, the 8th rests its last 1 to 3 beats (the song plays
///   on); tonal styles play a short fill there instead (an extra kick on
///   the last off-beat), as their four on the floor never rests.
/// - A4, long kicks in zaag styles hold 7 beats of each 2 bars and rest on
///   the 8th.
/// - A5, the last 4 bars of a part of 8 or more get busier: long and Latin
///   kicks re-strike on every off-beat, zaag tails play dotted chops (every
///   3 sixteenths over the first 3 beats); held kicks stay held.
/// - A8, every part ends with the kicks cut off clean at its end (no kick
///   ringing on into the break).
///
/// [stepUp] marks the hits that step up ([KickHit.stepUp]). Nothing here
/// slides a pitch; no move adds a full silence. The kicks in [figures] are
/// phrased already (see zaag_figures.dart): the moves inside a part (A3 to
/// A6) leave them as they are. [driving]: the parts (by section) on a groove
/// over four bars ([KickPattern.fourBars]), which never rests nor leaves its
/// note: no A2 to A5 there, and no other notes inside. [through]: the parts
/// whose kicks have a way of their own into the drop: no A1 nor A2 there.
/// [edge]: whether the
/// bar at a song beat is one of DJ mode's mixable bars, which A3 to A5 leave
/// plain.
void applyDropMoves({
  required DropMoves moves,
  required StepUp stepUp,
  required String style,
  required List<KickHit> hits,
  required List<Pause> pauses,
  required List<FilterRamp> filters,
  required List<Section> sections,
  required List<double> drops,
  required double Function(double pos) beatTime,
  required int Function(double t) beatIndex,
  required double songEnd,
  required int seed,
  bool minor = true,
  int Function(double t)? chordAt,
  List<Section> builds = const [],
  double Function(int step, double t)? fit,
  List<Section> figures = const [],
  bool Function(double pos)? edge,
  List<bool> driving = const [],
  List<bool> through = const [],
  List<Section> rests = const [],
  KickHit Function(KickHit h)? short,
}) {
  bool mixable(int beat) => edge?.call(beat.toDouble()) ?? false;
  bool drives(int si) => si < driving.length && driving[si];
  bool phrased(double s, double e) =>
      figures.any((f) => f.start < e - 1e-3 && s < f.end - 1e-3);
  final family = _moveFamily(style);
  if (moves == DropMoves.on && sections.isNotEmpty) {
    // A kick stop over [s, e) where no stop is yet (around the ones there).
    void stopKicks(double s, double e) {
      final over = pauses.where((p) => p.start < e && s < p.end).toList()
        ..sort((x, y) => x.start.compareTo(y.start));
      var from = s;
      for (final p in over) {
        if (p.start - from > 0.02) {
          pauses.add(Pause(from, p.start, cutMusic: false));
        }
        from = math.max(from, p.end);
      }
      if (e - from > 0.02) pauses.add(Pause(from, e, cutMusic: false));
    }

    bool stopped(double s, double e) =>
        pauses.any((p) => p.cutKicks && p.start < e && s < p.end);
    KickHit? hitNear(double t, double within) {
      for (final h in hits) {
        if ((h.t - t).abs() <= within) return h;
      }
      return null;
    }

    final beat = beatTime(1) - beatTime(0);
    for (var si = 0; si < sections.length; si++) {
      final sec = sections[si];
      final b0 = beatIndex(sec.start);
      final prevEnd = si > 0 ? sections[si - 1].end : 0.0;
      // ---- A1 and A2: into a drop.
      if (drops.any((d) => (d - sec.start).abs() < 0.01) &&
          !(si < through.length && through[si])) {
        final clear = switch (family) {
          _MoveFamily.long => 8,
          _MoveFamily.zaag => 4,
          _ => 1,
        };
        final from = beatTime(b0 - clear.toDouble());
        if (from >= prevEnd + 0.05) {
          final first = hitNear(sec.start, 0.01);
          final early = family == _MoveFamily.long && first != null;
          var until = early ? beatTime(b0 - 2.0) : sec.start;
          // A full silence before the drop clears it already: the kicks
          // stop where it starts, and what leads out of it stays.
          for (final p in pauses) {
            if (p.cutMusic && p.start < sec.start && p.end > from) {
              until = math.min(until, math.max(from, p.start));
            }
          }
          stopKicks(from, until);
          filters.add(
            FilterRamp(
              from,
              sec.start,
              lowPass: false,
              fromHz: kBassCutHz,
              toHz: kBassCutHz,
            ),
          );
          if (early) {
            // (The gap before the drop ends where they come in.)
            for (var i = pauses.length - 1; i >= 0; i--) {
              final p = pauses[i];
              if (p.end <= until + 1e-3 || p.start >= sec.start - 1e-3) {
                continue;
              }
              pauses.removeAt(i);
              if (p.start < until - 0.02) {
                pauses.add(
                  Pause(
                    p.start,
                    until,
                    cutKicks: p.cutKicks,
                    cutMusic: p.cutMusic,
                  ),
                );
              }
            }
            // (Only the two of them in the last 2 beats.)
            hits.removeWhere(
              (h) => h.t >= until - 1e-3 && h.t < sec.start - 1e-3,
            );
            for (final p in const [2.0, 1.0]) {
              final t = beatTime(b0 - p);
              final x = first.copyAt(t, gainMul: 0.9);
              // (On the drop's note, unless that is none of this bar's.)
              final fits = fit == null || fit(x.step + x.rise, t) > -0.15;
              hits.add(
                fits ? x : x.withNote(step: chordAt?.call(t) ?? 0, rise: 0),
              );
            }
          }
          // (Not after a full silence: that leads straight into a kick.)
          final silentInto = pauses.any(
            (p) => p.cutMusic && (p.end - sec.start).abs() < 0.06,
          );
          if (family == _MoveFamily.zaag &&
              first != null &&
              !silentInto &&
              !drives(si)) {
            // (In a phrase the long kick may come in before the second beat,
            // where the kicks play in double time: up to there.)
            var rest = beatTime(b0 + 1.0);
            if (phrased(sec.start, rest)) {
              for (final h in hits) {
                if (h.t > sec.start + 0.02 && h.t < rest) rest = h.t;
              }
            }
            stopKicks(sec.start, rest);
          }
        }
      }
      final bars = ((beatIndex(sec.end) - b0) / 4).floor();
      // ---- A3: the phrase ends.
      for (var r = 0; r + 1 < bars && !drives(si); r++) {
        final bar = b0 + 4 * r;
        final end = beatTime(bar + 4.0);
        if (mixable(bar) || phrased(beatTime(bar.toDouble()), end)) continue;
        if (r % 8 == 3) {
          if (family == _MoveFamily.tonal) {
            final at = beatTime(bar + 3.5);
            final last = hitNear(beatTime(bar + 3.0), 0.02);
            if (last != null && hitNear(at, 0.2 * beat) == null) {
              hits.add(last.copyAt(at, gainMul: 0.8));
            }
          } else {
            final from = beatTime(bar + 1.0);
            for (var h = 0; h < hits.length; h++) {
              if (hits[h].t >= from - 1e-3 && hits[h].t < end - 1e-3) {
                hits[h] = hits[h].copyAt(hits[h].t, gainMul: 0.708);
              }
            }
          }
        } else if (r % 8 == 7) {
          if (family == _MoveFamily.tonal) {
            final at = beatTime(bar + 3.5);
            final last = hitNear(beatTime(bar + 3.0), 0.02);
            if (last != null && hitNear(at, 0.2 * beat) == null) {
              hits.add(last.copyAt(at, gainMul: 0.8));
            }
          } else {
            // 1 to 3 beats, the same on every render of the take.
            final rest = 1 + ((seed ^ (si * 131 + r * 7919)) & 0x7fffffff) % 3;
            final s = beatTime(bar + 4.0 - rest);
            if (!stopped(s, end)) stopKicks(s, end);
          }
        }
      }
      // ---- A4: held kicks in zaag styles rest on every 8th beat.
      if (family == _MoveFamily.zaag && !drives(si)) {
        final held = hits.any(
          (h) => _holds(h) && h.t >= sec.start - 1e-3 && h.t < sec.end,
        );
        if (held) {
          for (var g = 0; 8 * g + 8 < 4 * bars; g++) {
            final s = beatTime(b0 + 8.0 * g + 7),
                e = beatTime(b0 + 8.0 * g + 8);
            if (!mixable(b0 + 8 * g + 7) && !stopped(s, e) && !phrased(s, e)) {
              stopKicks(s, e);
            }
          }
        }
      }
      // ---- A5: a busier last 4 bars.
      if (bars >= 8 &&
          !drives(si) &&
          (family == _MoveFamily.long || family == _MoveFamily.zaag)) {
        for (var r = bars - 4; r < bars; r++) {
          final bar = b0 + 4 * r;
          if (mixable(bar)) continue;
          final adds = family == _MoveFamily.long
              ? const [0.5, 1.5, 2.5, 3.5]
              : const [0.75, 1.5, 2.25];
          for (final off in adds) {
            final at = beatTime(bar + off);
            if (at >= sec.end - 0.25 * beat) continue;
            final before = hitNear(beatTime(bar + off.floorToDouble()), 0.02);
            if (before == null || before.hold != null) continue;
            if (hitNear(at, 0.2 * beat) != null ||
                stopped(at, at + 0.01) ||
                phrased(at, at + 0.01)) {
              continue;
            }
            hits.add(before.copyAt(at, gainMul: 0.9));
          }
        }
      }
      // ---- A8: the kicks cut off clean at the part's end.
      if (sec.end < songEnd - 0.5 &&
          !stopped(sec.end - 0.01, sec.end + 0.01) &&
          hitNear(sec.end + 0.03, 0.035) == null) {
        pauses.add(Pause(sec.end, sec.end + 0.05, cutMusic: false));
      }
    }
    pauses.sort((x, y) => x.start.compareTo(y.start));
  }
  // ---- A6: the step-up.
  if (stepUp != StepUp.off && drops.isNotEmpty) {
    applyStepUp(
      stepUp: stepUp,
      hits: hits,
      sections: sections,
      drops: drops,
      beatTime: beatTime,
      beatIndex: beatIndex,
      minor: minor,
      chordAt: chordAt,
      builds: builds,
      fit: fit,
      figures: figures,
      driving: driving,
      rests: rests,
      short: short,
    );
  }
}

/// How far under the middle of its last kick part a bar of the song is part of
/// its end, dB.
const kRunOutDb = 7.0;

/// Where a song that runs out under its last kick part [last] should end:
/// the downbeat after its last full bar, or null when the song goes on
/// after the part (or the part is too short to end on its own). [thin]: also
/// not on a bar of which only the low end is left.
double? runOutAt(Analysis a, Section last, {bool thin = false}) {
  final barSec = 4 * a.beatSec;
  if (a.bars < 8 || last.end < a.duration - 2.25 * barSec) return null;
  // How loud the part is, and its last bar that still is.
  double middle(List<double> db) {
    final inside = [
      for (var b = 0; b < a.bars; b++)
        if (a.barStart(b) >= last.start - 0.05) db[b],
    ]..sort();
    return inside.length < 5
        ? double.infinity
        : inside[inside.length ~/ 2] - kRunOutDb;
  }

  final loud = middle(a.barDb);
  if (loud.isInfinite) return null;
  final mids = thin && a.barMidDb.length == a.bars ? middle(a.barMidDb) : null;
  var bar = a.bars - 1;
  while (bar > 0 &&
      (a.barDb[bar] < loud || (mids != null && a.barMidDb[bar] < mids))) {
    bar--;
  }
  var end = bar + 1;
  // Room for the last kick to ring.
  while (end > 0 &&
      (a.downbeatIndex(end) >= a.beats.length ||
          a.barStart(end) > a.duration - math.max(1.2, 0.5 * barSec))) {
    end--;
  }
  final t = a.barStart(end);
  return t < last.start + 4 * barSec - 0.05 ? null : t;
}

/// The landing ([Landing.home]) of the last kick part [section], made to
/// the planned [hits] and [pauses] in place: in the last four kick beats
/// before the end the kicks clear up to a figure of their own (three
/// kicks and a pickup, or a held one and two, then a beat of the song
/// alone), and one long kick lands on the downbeat and rings out over a
/// bar. [endTime]: the edit stops there (the music fades under the ring);
/// null: the song plays on after the part, and the landing is where the
/// part ends, if enough of the song is left (before [fadeFrom], a fade).
/// It lands on the note the song comes home to ([homeNote]), or where the
/// song plays on over a chord that rubs with it, on that chord's root.
/// Returns where and on what, null when there is nothing to land.
({double t, int pc})? applyLanding({
  required Analysis a,
  required List<KickHit> hits,
  required List<Pause> pauses,
  required Section section,
  required double? endTime,
  required double? fadeFrom,
  required num kickBeats,
  required double sidechain,
  required bool chops,
  required double Function(double pos) beatTime,
  required int Function(double t) beatIndex,
  required int Function(double t) chordAt,
  bool Function(KickHit h)? longHolds,
}) {
  final barSec = 4 * a.beatSec;
  final t = endTime ?? section.end;
  if (hits.isEmpty || t < section.start + 4 * barSec - 0.05) return null;
  if (endTime == null &&
      (t > a.duration - math.max(kLandMinSec, 1.5 * barSec) ||
          (fadeFrom != null && t > fadeFrom - 0.05))) {
    return null;
  }
  final at = beatIndex(t);
  final bar = ((at - a.downbeat) / 4).round();
  var pc = homeNote(a);
  if (endTime == null && kickFit(a, bar, pc) < 0.1) {
    pc = ((a.key.root + chordAt(t + 0.01)) % 12 + 12) % 12;
  }
  final step = ((pc - a.key.root + 6) % 12 + 12) % 12 - 6;
  // The sound of the part's last whole kick.
  bool whole(KickHit h) =>
      h.skip == 0 && h.hp == 0 && h.gate <= 0 && h.t < t - 0.01;
  // (A rhythm made of long kicks has no whole ones: all of them have a length
  // of their own.)
  final last = hits.lastWhere(
    (h) =>
        h.skip == 0 &&
        h.hp == 0 &&
        (h.hold?.own ?? true) &&
        h.t >= section.start - 0.01 &&
        h.t < t - 0.01,
    orElse: () => hits.last,
  );
  final like = longHolds?.call(last) ?? false
      ? last
      : hits.lastWhere(
          (h) => whole(h) && h.hold == null && h.t >= section.start - 0.01,
          // (Or the last long one of a rhythm made of them, whose short ones can
          // all be cut.)
          orElse: () => hits.lastWhere(
            (h) =>
                whole(h) &&
                (h.hold?.own ?? false) &&
                h.t >= section.start - 0.01,
            orElse: () => hits.last,
          ),
        );
  final own = longHolds?.call(like) ?? false;
  // Whether the part's last bars hold their kicks: then the figure takes a
  // whole bar of the song, else four kick beats.
  final held = hits.any((h) => _holds(h) && h.t >= t - 3 * barSec);
  final kick = held ? 1.0 : 1 / kickBeats;
  final from = beatTime(at - 4 * kick);
  KickHit plain(double time, int step, double gain, {KickHold? hold}) =>
      KickHit(
        time,
        gain,
        0,
        like.duck > 0 ? like.duck : sidechain,
        bank: like.bank,
        step: step,
        lp: like.lp,
        lift: true,
        low: like.low,
        hold: hold,
        gateFade: hold == null ? kChokeFade : 0.012,
        stepUp: like.stepUp,
      );
  if (!chops) {
    final note = chordAt(from + 0.01);
    hits.removeWhere((h) => h.t >= from - 0.01 && h.t < t - 0.005);
    pauses.removeWhere((p) => p.end > from + 0.01 && p.start < t + 0.1);
    for (final (x, hold)
        in held
            ? const [(0.0, 1.9), (2.0, 0.0), (2.5, 0.0)]
            : const [(0.0, 0.0), (1.0, 0.0), (2.0, 0.0), (2.5, 0.0)]) {
      hits.add(
        plain(
          beatTime(at - (4 - x) * kick),
          note,
          1,
          hold: hold == 0
              ? null
              : KickHold(
                  hold * kick,
                  k: kickBeats.toDouble(),
                  beatSec: a.beatSec,
                  own: own,
                ),
        ),
      );
    }
    // (Kicks that ring go on up to where the song stops as well: it stands far
    // behind them, and alone it would sound like nothing.)
    final stop = own ? 0.5 * kick : kick;
    pauses.add(Pause(beatTime(at - stop), t - 0.01, cutMusic: false));
  } else {
    pauses.removeWhere(
      (p) => !p.cutMusic && p.start >= t - 0.01 && p.end < t + 0.1,
    );
  }
  hits.removeWhere((h) => (h.t - t).abs() < 0.02);
  final ring = math.min(
    a.duration - t - 0.02,
    barSec.clamp(kLandMinSec, kLandMaxSec),
  );
  hits.add(
    KickHit(
      t,
      1,
      0,
      like.duck > 0 ? like.duck : sidechain,
      bank: like.bank,
      step: step,
      lp: like.lp,
      lift: true,
      low: like.low,
      hold: KickHold(
        ring / a.beatSec,
        k: kickBeats.toDouble(),
        beatSec: a.beatSec,
        own: own,
      ),
      gateFade: kLandFade * ring,
      stepUp: like.stepUp,
    ),
  );
  hits.sort((x, y) => x.t.compareTo(y.t));
  pauses.sort((x, y) => x.start.compareTo(y.start));
  return (t: t, pc: pc);
}

/// Intervals a step-up note never makes with the bar's chord: a semitone
/// either way, a whole step up, a tritone (a minor 7th is fine).
const _stepUpRubs = {1, 2, 6, 11};

/// [target] semitones over the song's root as a step-up plays it over a
/// bar on [chord] (also from the root): the nearest note of the key (up
/// first) that does not rub against the chord ([_stepUpRubs]).
int stepUpNote(int target, int chord, bool minor) {
  final scale = minor
      ? const [0, 2, 3, 5, 7, 8, 10]
      : const [0, 2, 4, 5, 7, 9, 11];
  bool fits(int n) =>
      scale.contains((n % 12 + 12) % 12) &&
      !_stepUpRubs.contains(((n - chord) % 12 + 12) % 12);
  for (var d = 0; d <= 6; d++) {
    if (fits(target + d)) return target + d;
    if (d > 0 && fits(target - d)) return target - d;
  }
  return keyStep(target, minor);
}

/// [semis] above the song's root moved onto the nearest note of its key
/// (up first): +3 in a major key is +4.
int keyStep(int semis, bool minor) {
  final scale = minor
      ? const [0, 2, 3, 5, 7, 8, 10]
      : const [0, 2, 4, 5, 7, 9, 11];
  bool inKey(int s) => scale.contains((s % 12 + 12) % 12);
  if (inKey(semis)) return semis;
  if (inKey(semis + 1)) return semis + 1;
  return semis - 1;
}

/// How loud the first kick after a stretch without any is, against a drop's,
/// and the most the run in front of a build rises to ([easeEntry]).
const kEntryGain = 0.2, kEntryTop = 0.5;

/// How dark that first kick is (Hz), and the share of the way to the drop
/// after which nothing of the kicks is held back any more.
const kEntryDark = 350.0, kEntryOpen = 0.6;

/// The kicks that come back in a break before [drop] (after [from]) come in
/// quietly and rise from there: out of a bar or more without a kick a
/// first one at half the drop's level is a jolt, and one that is louder than
/// the build after it drops back. From the first of them to a third of the
/// way to the drop they rise evenly to what is planned there. They are dark
/// at first as well and open up over [kEntryOpen] of the way: a hard kick
/// with all its top is no less of a jolt for being quiet, and leaves the build
/// nothing to rise to. [beat]: a beat's length, seconds.
void easeEntry(
  List<KickHit> hits, {
  required double from,
  required double drop,
  required double beat,
}) {
  final own = [
    for (final (i, h) in hits.indexed)
      if (h.t > from + 0.05 && h.t < drop - 1e-3) i,
  ]..sort((x, y) => hits[x].t.compareTo(hits[y].t));
  if (own.length < 4) return;
  // Where they come back for good: after the last long rest.
  var first = 0;
  var before = from;
  var rested = false;
  for (final (n, i) in own.indexed) {
    // (Not the few that throw into the drop out of its gap.)
    if (hits[i].t - before > 3.5 * beat && own.length - n >= 4) {
      first = n;
      rested = true;
    }
    before = hits[i].t;
  }
  if (!rested) return;
  final run = own.sublist(first);
  final t0 = hits[run.first].t;
  for (final i in run) {
    final x = (hits[i].t - t0) / (kEntryOpen * (drop - t0));
    if (x >= 1) break;
    hits[i] = hits[i].darker(
      kEntryDark * math.pow(16000 / kEntryDark, x).toDouble(),
    );
  }
  // How far they rise evenly, and to what: a third of the way to the drop; or
  // up to a build that starts all but unheard, and then they stay far back too
  // (louder ones would only break off there).
  final t1 = t0 + math.max(4 * beat, (drop - t0) / 3);
  var top = run.lastIndexWhere((i) => hits[i].t <= t1 + 1e-3);
  var to = math.min(kEntryTop, hits[run[top]].gain);
  for (var n = 1; n < run.length; n++) {
    if (hits[run[n]].t > t0 + 0.8 * (drop - t0)) break;
    if (hits[run[n]].gain < 0.3 && hits[run[n - 1]].gain > 0.3) {
      top = n;
      to = 0.28;
      break;
    }
  }
  if (to <= kEntryGain || hits[run[top]].t <= t0) return;
  void level(int i, double gain) =>
      hits[i] = hits[i].copyAt(hits[i].t, gainMul: gain / hits[i].gain);
  final whole = hits[run[top]].t - t0;
  for (final i in run.take(top + 1)) {
    final g = kEntryGain + (to - kEntryGain) * (hits[i].t - t0) / whole;
    if (hits[i].gain > g) level(i, g);
  }
  // (And what comes next doesn't fall back under it.)
  for (final i in run.skip(top)) {
    if (hits[i].gain > to) break;
    level(i, to);
  }
}

/// The step-up (A6 of v3.6): the kicks move to other notes of the key and
/// come back, as on the records, in clean steps on a beat (a new strike on
/// each new note, held until the next; nothing slides).
///
/// Between the drops the kick plays once per beat (a long kick once per
/// bar), 6 dB under the drop, on a run of notes that lands home on the
/// drop: none before the first drop (the intro stays quiet); before a
/// middle drop it rises from below, 1 bar on -4 and 1 on -2; before the last drop
/// 2 bars on +8, 2 on +10, then up to 12 home. Shorter breaks keep the
/// end of the run. Inside the last drop, in each 8 bars: the 2nd bar's
/// last 2 beats an octave up, the 4th bar's last 3 beats a falling fill
/// (+15, +8, +3), the 6th bar's last 2 beats +5 then +3. Every note is
/// snapped into the key ([keyStep]); the notes are [KickHit.shift]s over
/// the song's root. The sound also steps up from drop to drop
/// ([KickHit.stepUp]): the middle drops 1, the last drop 2.
///
/// [StepUp.beforeLast] makes only the last drop's run and moves.
/// [short]: how the first kick of a drop plays in the run before it.
///
/// [fit] (how well a kick that many semitones over the song's root carries
/// the song at a time, see [kickFit]): the notes are the chords' own
/// instead. The run is each bar's chord root, then its fifth (below it
/// before a middle drop, above it before the last), and the moves inside
/// the last drop are the octave, the fifth and the root of the kick's own
/// note. Counting from the key's root put them off the song wherever that
/// is not the note the song sits on (a key and its relative share all
/// their notes).
void applyStepUp({
  required StepUp stepUp,
  required List<KickHit> hits,
  required List<Section> sections,
  required List<double> drops,
  required double Function(double pos) beatTime,
  required int Function(double t) beatIndex,
  required bool minor,
  int Function(double t)? chordAt,
  List<Section> builds = const [],
  double Function(int step, double t)? fit,
  List<Section> figures = const [],
  List<bool> driving = const [],
  List<Section> rests = const [],
  KickHit Function(KickHit h)? short,
}) {
  // Whether the fifth over [step] carries the song at [t] too.
  bool fifth(int step, double t) => fit!(step + 7, t) >= 0.1;
  int chord(double t) => chordAt?.call(t) ?? 0;
  KickHit? hitAt(double t, double within) {
    for (final h in hits) {
      if ((h.t - t).abs() <= within) return h;
    }
    return null;
  }

  for (var di = 0; di < drops.length; di++) {
    final drop = drops[di];
    final last = di == drops.length - 1;
    if (stepUp == StepUp.beforeLast && !last) continue;
    final si = sections.indexWhere((s) => (s.start - drop).abs() < 0.01);
    if (si < 0) continue;
    final sec = sections[si];
    final template = hitAt(drop, 0.02);
    if (template == null) continue;
    // The run before the drop: (semitones, bars), up to the drop.
    // (None in the intro: it stays quiet until the first drop.)
    final List<(int, int)> run = di == 0
        ? const []
        : last
        ? const [(8, 2), (10, 2), (0, 12)]
        : const [(-4, 1), (-2, 1)];
    final b0 = beatIndex(drop);
    final prevEnd = si > 0 ? sections[si - 1].end : 0.0;
    // The run ends where the build into the drop starts (its rolls stay),
    // else on the drop.
    var end = b0;
    for (final b in builds) {
      if (b.start < drop - 1e-3 && b.end > drop - 0.1) {
        end = math.min(end, beatIndex(b.start + 1e-3));
      }
    }
    final room = ((end - beatIndex(prevEnd + 0.05) - 1) / 4).floor();
    if (room >= 1 && run.isNotEmpty) {
      // Keep the end of the run: the home bars give way first, then the
      // first notes.
      var parts = [for (final p in run) (p.$1, p.$2)];
      var total = parts.fold(0, (n, p) => n + p.$2);
      while (total > room) {
        // The home bars first, then the longest note, then the first.
        var j = parts.lastIndexWhere((p) => p.$1 == 0 && p.$2 > 0);
        if (j < 0) {
          var most = 1;
          for (var k = 0; k < parts.length; k++) {
            if (parts[k].$2 > most) {
              most = parts[k].$2;
              j = k;
            }
          }
        }
        if (j < 0) j = parts.indexWhere((p) => p.$2 > 0);
        parts[j] = (parts[j].$1, parts[j].$2 - 1);
        total--;
      }
      parts = parts.where((p) => p.$2 > 0).toList();
      final start = end - 4 * total;
      // (Kicks of a rhythm made of long ones come on each beat and are short:
      // a drop may open with one held for bars, or with a mere tap.)
      final base = (short?.call(template) ?? template).withNote(
        step: 0,
        rise: 0,
      );
      final held = base.hold != null;
      // Only bars without kicks of their own, and outside the builds
      // (their rolls stay as they are).
      final busy = <int>{
        for (final h in hits)
          if (h.t >= beatTime(start.toDouble()) - 1e-3 && h.t < drop - 1e-3)
            (beatIndex(h.t) - start) ~/ 4,
      };
      // (Nor where a break stays without kicks: [rests].)
      bool inBuild(double t) =>
          builds.any((b) => t >= b.start - 1e-3 && t < b.end) ||
          rests.any((b) => t >= b.start - 1e-3 && t < b.end - 1e-3);
      int runNote(int semis, double t) {
        final c = chord(t);
        if (fit == null) return stepUpNote(semis, c, minor);
        // (One bar is no run: away from the song's note it only sounds
        // wrong.)
        if (total < 2) return c;
        return switch (semis) {
          10 when fifth(c, t) => c + 7,
          -2 when fifth(c, t) => c - 5,
          _ => c,
        };
      }

      var bar = start;
      for (final (semis, bars) in parts) {
        for (var b = 0; b < 4 * bars; b += held ? 4 : 1) {
          final t = beatTime((bar + b).toDouble());
          if (busy.contains((bar + b - start) ~/ 4) || inBuild(t)) continue;
          hits.add(base.copyAt(t, gainMul: 0.5).withShift(runNote(semis, t)));
        }
        bar += 4 * bars;
      }
    }
    if (fit != null) {
      easeEntry(
        hits,
        from: prevEnd,
        drop: drop,
        beat: beatTime(b0 + 1.0) - drop,
      );
    }
    if (!last || si < driving.length && driving[si]) continue;
    // ---- Inside the last drop: short moves, each a new strike.
    void move(double from, double to, int semis) {
      final s = beatTime(from), e = beatTime(to);
      if (e > sec.end - 1e-3) return;
      // (Kicks in a figure keep their notes.)
      if (figures.any((f) => f.start < e - 1e-3 && s < f.end - 1e-3)) return;
      // (Over the hit's own chord: its step.)
      int noteOf(KickHit h) => fit == null
          ? stepUpNote(h.step + semis, h.step, minor) - h.step
          : switch (semis) {
              12 || 15 => 12,
              5 || 8 when fifth(h.step, s) => 7,
              _ => 0,
            };
      // The hit sounding at [s]: restruck there when it would hold on.
      final before = hits
          .where((h) => h.t < s - 1e-3)
          .fold<KickHit?>(null, (b, h) => b == null || h.t > b.t ? h : b);
      final atS = hitAt(s, 0.02);
      // (Never one of a figure that is over: the bar after it has its own
      // kicks, or none.)
      if (atS == null &&
          before != null &&
          before.hold != null &&
          (before.t + before.hold!.len > s + 1e-3 ||
              !figures.any(
                (f) => before.t > f.start - 1e-3 && before.t < f.end - 1e-3,
              ))) {
        hits.add(before.copyAt(s).withShift(noteOf(before)));
      }
      for (var h = 0; h < hits.length; h++) {
        if (hits[h].t >= s - 0.02 && hits[h].t < e - 0.02) {
          hits[h] = hits[h].withShift(noteOf(hits[h]));
        }
      }
      // Home again at [e] if a long kick would carry the note on.
      final ringing = hits
          .where((h) => h.t < e - 0.02)
          .fold<KickHit?>(null, (b, h) => b == null || h.t > b.t ? h : b);
      if (ringing != null &&
          ringing.hold != null &&
          hitAt(e, 0.02) == null &&
          ringing.t + ringing.hold!.len > e) {
        hits.add(ringing.copyAt(e).withShift(0));
      }
    }

    final bars = ((beatIndex(sec.end) - b0) / 4).floor();
    for (var r = 0; r + 1 < bars; r++) {
      final bar = (b0 + 4 * r).toDouble();
      switch (r % 8) {
        case 1:
          move(bar + 2, bar + 4, 12);
        case 3:
          move(bar + 1, bar + 2, 15);
          move(bar + 2, bar + 3, 8);
          move(bar + 3, bar + 4, 3);
        case 5:
          move(bar + 2, bar + 3, 5);
          move(bar + 3, bar + 4, 3);
      }
    }
  }
  hits.sort((x, y) => x.t.compareTo(y.t));
  // The sound steps up from drop to drop.
  for (var h = 0; h < hits.length; h++) {
    final level = stepUpLevel(stepUp, drops, hits[h].t);
    if (level > 0) hits[h] = hits[h].steppedUp(level);
  }
}

/// How far up the sound of a kick at [t] steps (see [KickHit.stepUp]) in a
/// song with these [drops]: 2 from the last one on, 1 from the second of
/// three or more.
int stepUpLevel(StepUp stepUp, List<double> drops, double t) =>
    stepUp == StepUp.off || drops.length < 2
    ? 0
    : t >= drops.last - 1e-3
    ? 2
    : stepUp == StepUp.beforeDrops && drops.length >= 3 && t >= drops[1] - 1e-3
    ? 1
    : 0;
