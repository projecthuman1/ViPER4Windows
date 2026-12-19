// The kicks' own melody: which note the kicks play in each bar when they
// don't simply follow the song ([KickMelody]). The song's bars only say
// what fits; the line itself is the kicks': one short tune per drop that
// comes back every eight bars ([KickMelody.own]), or one home note with a
// small move now and then ([KickMelody.low]).

import 'dart:math' as math;

import 'zaag_analysis.dart';
import 'zaag_key.dart';

/// What tune the kicks play.
enum KickMelody {
  /// Each bar's own chord note, with replies from the song's melody.
  song(
    'Follow the song',
    'The kicks change note with every chord and answer the melody. The '
        'busiest choice.',
  ),

  /// A tune of their own that fits the song's chords.
  own(
    'Own melody',
    'The kicks play their own catchy line: different notes from the song, '
        'picked so both sound good together. It repeats, so it sticks.',
  ),

  /// Nearly still.
  low(
    'Low motion',
    'The kicks stay on one note and only move now and then: to a '
        'neighbouring note of the song\'s scale, or over to the sister key. '
        'Heavy and hypnotic.',
  ),

  /// The song's bass line, as often as the style moves ([remixLine]).
  remix(
    'Remix',
    'The kicks play the song\'s bass line the way a remix in this style '
        'would: on its chords, in its key, moving as often as the style '
        'does. Pairs well with Remix parts.',
  );

  final String label;
  final String help;
  const KickMelody(this.label, this.help);
}

/// How much of a drop the long kicks take in [KickMelody.remix].
enum RemixFlavor {
  /// As the style and the Long kicks choice have it.
  style(
    'Style\'s own mix',
    'Long and short kicks as the style and the Long kicks choice have '
        'them.',
  ),

  /// Long kicks for six bars of every eight.
  long(
    'Long kicks main',
    'The drops are mostly long kicks holding the bass line; the short '
        'kicks drive the last two bars of every eight.',
  ),

  /// Four bars of long kicks, four of short ones.
  balanced(
    'Balanced mix',
    'Half and half: four bars of long kicks, then four bars of short '
        'kicks.',
  ),

  /// Short kicks, a long one for two bars of every eight.
  short(
    'Short kicks main',
    'Mostly short kicks, with a long kick for two bars in the middle of '
        'every eight.',
  );

  final String label;
  final String help;
  const RemixFlavor(this.label, this.help);

  /// The bars of every eight that long kicks hold (first, one past the
  /// last); null: the style's own.
  (int, int)? get longBars => switch (this) {
    style => null,
    long => (0, 6),
    balanced => (0, 4),
    short => (4, 6),
  };
}

int _mod12(int x) => (x % 12 + 12) % 12;

/// How well a kick on [pc] carries bar [bar] of [a], about -1 (rubs) to 1
/// (its root): the bar's strongest notes ([Analysis.barTopPcs]) heard over
/// the kick as their bass, its chord root and its steady bass note. 0 for
/// a bar nothing is known about.
double kickFit(Analysis a, int bar, int pc) {
  const over = [1.0, -1.0, 0.0, 0.6, 0.6, 0.15, -0.7, 0.8, 0.2, 0.2, 0.1, -0.5];
  const weights = [0.4, 0.3, 0.2, 0.1];
  var sum = 0.0, total = 0.0;
  if (a.barTopPcs.isNotEmpty) {
    final top = a.barTopPcs[bar.clamp(0, a.barTopPcs.length - 1)];
    for (var i = 0; i < math.min(top.length, weights.length); i++) {
      sum += weights[i] * over[_mod12(top[i] - pc)];
      total += weights[i];
    }
  }
  if (a.barRoots.isNotEmpty) {
    final b = bar.clamp(0, a.barRoots.length - 1);
    final sure = a.barRootConf.isEmpty
        ? 0.5
        : a.barRootConf[b.clamp(0, a.barRootConf.length - 1)].clamp(0.0, 1.0);
    final w = 0.3 * sure;
    sum += w * over[_mod12(a.barRoots[b] - pc)];
    total += w;
  }
  // (The song's bass is mostly filtered out under the kicks: it counts,
  // not more than a chord note.)
  final bass = a.stableBassPc(bar);
  if (bass != null) {
    sum += 0.25 * over[_mod12(bass - pc)];
    total += 0.25;
  }
  return total == 0 ? 0 : sum / total;
}

/// The least [kickFit] a kick's note may have in a bar; under it the bar
/// takes the nearest note that fits.
const kMelodyFitMin = -0.12;

/// A fraction 0..1 from [seed] for draw [i] (the planner's own dice are
/// left alone: a melody mode never moves a fill or a rhythm).
double _unit(int seed, int i) {
  var h = (seed ^ (i * 0x9E3779B1)) & 0xffffffff;
  h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff;
  h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff;
  return ((h ^ (h >> 16)) & 0xffffff) / 0x1000000;
}

/// The kick tail's place on D1..C#2 (see kickTuning): how far a step
/// really jumps.
int _tail(int pc) => pc < 2 ? pc + 12 : pc;

/// The kicks' note (pitch class) in each of [a]'s bars by [mode]. [parts]:
/// the kick parts as (first bar, bar after the last); [seed]: the take's.
/// Bars outside them hold the next part's first note (its build leads
/// there), after the last part the home note. Not for [KickMelody.song].
List<int> kickMelodyNotes(
  Analysis a,
  KickMelody mode, {
  required List<(int, int)> parts,
  required int seed,
}) {
  final n = a.bars;
  final out = List<int>.filled(n, a.key.root);
  if (n == 0) return out;
  var from = 0;
  for (var p = 0; p < parts.length; p++) {
    final b0 = parts[p].$1.clamp(0, n), b1 = parts[p].$2.clamp(0, n);
    if (b1 <= b0) continue;
    final line = mode == KickMelody.low
        ? _lowMotion(a, b0, b1, seed + 31 * p)
        : _ownMelody(a, b0, b1, seed);
    for (var b = from; b < b0; b++) {
      out[b] = line.first;
    }
    out.setRange(b0, b1, line);
    from = b1;
  }
  return out;
}

/// How the kicks of a style move in [KickMelody.remix]: the fewest beats a
/// note is held ([beats]: 2, 4 or 8), and what is special about it.
enum RemixMove { chords, phrase, phraseTurn, home }

/// The rule of [style] ([RemixMove.chords]: every chord change that lasts
/// [beats]; [RemixMove.phrase]: the first chord of every two bars;
/// [RemixMove.phraseTurn]: that, and the eighth bar its own note;
/// [RemixMove.home]: the song's root, and its fourth or fifth where the
/// song stays there for two bars or more).
({int beats, RemixMove move}) remixRule(String style) => switch (style) {
  'Zaagphoric' ||
  'Frenchcore' ||
  'Hardstyle' ||
  'Euphoric hardstyle' ||
  'Downtempo' ||
  'Happy hardcore' ||
  'Zaagahton' => (beats: 2, move: RemixMove.chords),
  'Hard' || 'Raw uptempo' => (beats: 8, move: RemixMove.phrase),
  'Rawstyle' => (beats: 8, move: RemixMove.phraseTurn),
  'Oldschool hardcore' => (beats: 8, move: RemixMove.home),
  _ => (beats: 4, move: RemixMove.chords),
};

/// The note a kick may answer with in [KickMelody.remix], semitones over
/// its own, on the fourth beat of every [everyBars]-th bar (0: the style
/// has no answer): a fifth where the key has it, else the octave
/// ([fifth]), or only the octave.
({int everyBars, bool fifth}) remixReply(String style) => switch (style) {
  'Uptempo' || 'Sped up' || 'Drops only' => (everyBars: 2, fifth: true),
  'Hard' || 'Raw uptempo' => (everyBars: 4, fifth: false),
  _ => (everyBars: 0, fifth: false),
};

/// The kicks' notes in [KickMelody.remix], two per bar of [a] (its halves)
/// as pitch classes. [parts]: the kick parts as (first bar, bar after the
/// last); [barNote]: the planner's safe note of a bar (what Follow the song
/// plays). Each bar's note is its steady bass note, else its chord root
/// where that is sure, else the safe note; kept in the bar's scale (a note
/// outside it stays only as the root of a chord that is clearly there),
/// and in a song whose key is unsure the safe note alone. Then the style's
/// rule ([remixRule]) says how often it may move.
List<int> remixLine(
  Analysis a, {
  required List<(int, int)> parts,
  required String style,
  required int Function(int bar) barNote,
}) {
  final n = a.bars;
  final out = List<int>.filled(2 * n, a.key.root);
  if (n == 0) return out;
  int keyed(int bar, int pc, {required bool root}) {
    final scale = _scale(a, bar);
    if (scale.contains(pc)) return pc;
    final conf = a.barRootConf.isEmpty
        ? 1.0
        : a.barRootConf[bar.clamp(0, a.barRootConf.length - 1)];
    if (root && conf >= 0.70) return pc;
    // The nearest note of the scale, one the bar plays first.
    final top = a.barTopPcs.isEmpty
        ? const <int>[]
        : a.barTopPcs[bar.clamp(0, a.barTopPcs.length - 1)];
    for (final d in const [-1, 1, -2, 2]) {
      final c = _mod12(pc + d);
      if (scale.contains(c) && top.contains(c)) return c;
    }
    for (final d in const [-1, 1, -2, 2]) {
      final c = _mod12(pc + d);
      if (scale.contains(c)) return c;
    }
    return barNote(bar);
  }

  int base(int bar) {
    if (a.keyUnsure || a.barRoots.isEmpty) return barNote(bar);
    final b = bar.clamp(0, a.barRoots.length - 1);
    final bass = a.stableBassPc(b, stable: 0.40);
    if (bass != null) return keyed(b, bass, root: bass == a.barRoots[b]);
    final conf = a.barRootConf.isEmpty ? 1.0 : a.barRootConf[b];
    if (conf >= 0.50) return keyed(b, a.barRoots[b], root: true);
    return barNote(bar);
  }

  final bars = [for (var b = 0; b < n; b++) base(b)];
  final rule = remixRule(style);
  final fourth = _mod12(a.key.root + 5), fifth = _mod12(a.key.root + 7);
  var from = 0;
  for (final part in parts) {
    final b0 = part.$1.clamp(0, n), b1 = part.$2.clamp(0, n);
    if (b1 <= b0) continue;
    for (var b = b0; b < b1; b++) {
      var first = bars[b], second = bars[b];
      switch (rule.move) {
        case RemixMove.chords:
          if (rule.beats <= 2 &&
              !a.keyUnsure &&
              2 * b + 1 < a.halfNotes.length &&
              a.halfNotes[2 * b] >= 0) {
            first = keyed(b, a.halfNotes[2 * b], root: false);
            second = keyed(b, a.halfNotes[2 * b + 1], root: false);
          }
        case RemixMove.phrase || RemixMove.phraseTurn:
          final k = b - b0;
          final own = rule.move == RemixMove.phraseTurn && k % 8 == 7;
          first = second = own ? bars[b] : bars[b0 + (k ~/ 2) * 2];
        case RemixMove.home:
          final p = bars[b];
          final stays =
              (p == fourth || p == fifth) &&
              ((b > b0 && bars[b - 1] == p) ||
                  (b + 1 < b1 && bars[b + 1] == p));
          first = second = stays ? p : a.key.root;
      }
      out[2 * b] = first;
      out[2 * b + 1] = second;
    }
    // (The bars before a part lead to its first note.)
    for (var b = from; b < b0; b++) {
      out[2 * b] = out[2 * b + 1] = out[2 * b0];
    }
    from = b1;
  }
  return out;
}

/// The scale in force at [bar] as pitch classes.
List<int> _scale(Analysis a, int bar) {
  final k = a.keyAt(bar);
  return [
    for (final s in k.minor ? minorSteps : majorSteps) _mod12(k.root + s),
  ];
}

/// [pc] in [bar], or where it rubs there the closest note of the scale
/// that fits clearly better.
int _fitted(Analysis a, int bar, int pc) {
  final own = kickFit(a, bar, pc);
  if (own >= kMelodyFitMin) return pc;
  var best = pc;
  var top = own + 0.25;
  for (final c in _scale(a, bar)) {
    final d = (_tail(c) - _tail(pc)).abs();
    final s = kickFit(a, bar, c) - 0.03 * d;
    if (s > top) {
      best = c;
      top = s;
    }
  }
  return best;
}

/// How the eight bars of the tune are cut into notes, in bars.
const _shapes = [
  [2, 2, 2, 2],
  [4, 2, 2],
  [2, 2, 3, 1],
  [3, 1, 2, 2],
  [3, 1, 3, 1],
];

List<int> _ownMelody(Analysis a, int b0, int b1, int seed) {
  final home = a.keyAt(b0);
  final notes = _scale(a, b0);
  final shape = _shapes[(_unit(seed, 0) * _shapes.length).floor()];
  // Each note of the tune over every bar of the drop it falls on, and how
  // often it would only double the chord's root.
  final starts = <int>[];
  var at = 0;
  for (final len in shape) {
    starts.add(at);
    at += len;
  }
  final fit = [for (final _ in shape) List<double>.filled(12, 0)];
  final same = [for (final _ in shape) List<double>.filled(12, 0)];
  for (var s = 0; s < shape.length; s++) {
    var count = 0;
    for (var bar = b0; bar < b1; bar++) {
      final x = (bar - b0) % 8;
      if (x < starts[s] || x >= starts[s] + shape[s]) continue;
      count++;
      for (final pc in notes) {
        final f = kickFit(a, bar, pc);
        // A bar it rubs in costs more than a good one brings.
        fit[s][pc] += f < 0 ? 1.6 * f : f;
        if (a.barRoots.isNotEmpty &&
            a.barRoots[bar.clamp(0, a.barRoots.length - 1)] == pc) {
          same[s][pc] += 1;
        }
      }
    }
    if (count > 0) {
      for (final pc in notes) {
        fit[s][pc] /= count;
        same[s][pc] /= count;
      }
    }
  }
  final third = _mod12(home.root + (home.minor ? 3 : 4));
  final fifth = _mod12(home.root + 7);
  var best = List<int>.filled(shape.length, home.root);
  var top = double.negativeInfinity;
  final pick = List<int>.filled(shape.length, home.root);
  void search(int s, double score) {
    if (s == shape.length) {
      final kinds = pick.toSet().length;
      var v = score;
      // A tune: three notes or more, not one note, not a scale run home.
      v += kinds >= 3
          ? 0.5
          : kinds == 2
          ? 0.15
          : -2;
      var doubled = 0.0, rising = 0, falling = 0;
      for (var i = 0; i < pick.length; i++) {
        doubled += same[i][pick[i]] * shape[i] / 8;
        if (i == 0) continue;
        final d = _tail(pick[i]) - _tail(pick[i - 1]);
        if (d > 0) rising++;
        if (d < 0) falling++;
      }
      if (rising > 0 && falling > 0) v += 0.15;
      // Its own line: half the bars on the chord's root is plenty.
      v -= 1.4 * math.max(0.0, doubled - 0.5);
      if (v > top) {
        top = v;
        best = List.of(pick);
      }
      return;
    }
    for (var k = 0; k < notes.length; k++) {
      final pc = notes[k];
      var v = 2.2 * fit[s][pc] * shape[s] / 2;
      v += 0.35 * _unit(seed, 8 + 12 * s + k);
      if (s == 0) {
        v += pc == home.root
            ? 0.5
            : pc == fifth || pc == third
            ? 0.2
            : 0;
      } else {
        final d = (_tail(pc) - _tail(pick[s - 1])).abs();
        v += d == 0
            ? -0.6
            : d <= 5
            ? 0.15
            : d <= 7
            ? 0
            : -0.3;
      }
      pick[s] = pc;
      search(s + 1, score + v);
    }
  }

  search(0, 0);
  // Every second time round it ends on another note: the answer.
  final last = shape.length - 1;
  var turn = best[last];
  var turnScore = double.negativeInfinity;
  for (final pc in notes) {
    if (pc == best[last] || pc == best[last - 1]) continue;
    final d = (_tail(pc) - _tail(best[last - 1])).abs();
    final v =
        2 * fit[last][pc] -
        (d > 7 ? 0.4 : 0) +
        0.3 * _unit(seed, 90 + notes.indexOf(pc));
    if (v > turnScore) {
      turnScore = v;
      turn = pc;
    }
  }
  // Where the song has moved to another key, the tune moves with it.
  int moved(int bar, int pc) {
    final k = a.keyAt(bar);
    if (k.root == home.root && k.minor == home.minor) return pc;
    final degree = notes.indexOf(pc);
    return degree < 0 ? pc : _scale(a, bar)[degree];
  }

  return [
    for (var bar = b0; bar < b1; bar++)
      () {
        final x = (bar - b0) % 8;
        var s = last;
        while (s > 0 && starts[s] > x) {
          s--;
        }
        final answer = ((bar - b0) ~/ 8).isOdd && s == last;
        return _fitted(a, bar, moved(bar, answer ? turn : best[s]));
      }(),
  ];
}

/// Where an eight-bar phrase of [KickMelody.low] leaves its home note: the
/// first bar of the move, its bars, and whether it goes to the sister key
/// or to a neighbouring note.
const _moves = [
  (at: 7, len: 1, sister: false),
  (at: 4, len: 4, sister: true),
  (at: 6, len: 1, sister: false),
  (at: 6, len: 2, sister: true),
];

List<int> _lowMotion(Analysis a, int b0, int b1, int seed) {
  final start = (_unit(seed, 0) * _moves.length).floor();
  double over(int from, int to, int pc) {
    var sum = 0.0;
    for (var b = from; b < to; b++) {
      final f = kickFit(a, b, pc);
      sum += f < 0 ? 1.5 * f : f;
    }
    return to > from ? sum / (to - from) : 0;
  }

  final key = a.keyAt(b0);
  // Home: the key's own note, unless the drop clearly sits on its fifth,
  // its fourth or the sister key's home.
  var home = key.root;
  final sister = _mod12(key.root + (key.minor ? 3 : -3));
  var top = over(b0, b1, home) + 0.35;
  for (final pc in [_mod12(key.root + 7), _mod12(key.root + 5), sister]) {
    final v = over(b0, b1, pc);
    if (v > top) {
      home = pc;
      top = v;
    }
  }
  final line = List<int>.filled(b1 - b0, home);
  for (var p = 0; b0 + 8 * p < b1; p++) {
    final move = _moves[(start + p) % _moves.length];
    final from = b0 + 8 * p + move.at;
    final to = math.min(b1, from + move.len);
    if (from >= b1) continue;
    final scale = _scale(a, from);
    // Never a note outside the song's scale: it sounds off key, however
    // well it sits on the one or two notes heard in a thin bar (and what
    // is heard in a bar is not sure enough to take a note from).
    bool sings(int pc) => scale.contains(pc);
    // Each goal with what it is preferred by.
    final List<(int, double)> goals;
    if (move.sister) {
      // The sister key's home, or its neighbours in the scale a third away.
      goals = [
        (home == sister ? key.root : sister, 0.3),
        for (final d in const [3, 4, -3, -4])
          if (scale.contains(_mod12(home + d))) (_mod12(home + d), 0.0),
      ];
    } else {
      // A half step up or down (the tension that pulls back home) where
      // the song has that note, else the scale's own neighbour.
      goals = [
        if (sings(_mod12(home + 1))) (_mod12(home + 1), 0.3),
        if (sings(_mod12(home - 1))) (_mod12(home - 1), 0.2),
        for (final d in const [-2, 2])
          if (scale.contains(_mod12(home + d))) (_mod12(home + d), 0.0),
      ];
    }
    var best = home;
    var score = double.negativeInfinity;
    for (var i = 0; i < goals.length; i++) {
      final v =
          over(from, to, goals[i].$1) +
          goals[i].$2 +
          0.25 * _unit(seed, 40 + 8 * p + i);
      if (v > score) {
        score = v;
        best = goals[i].$1;
      }
    }
    // A move over bars it would fight stays home, and so does one to a
    // note that carries those bars clearly worse than home does: where
    // the song sits still on a note home fits (its fifth, say), a move
    // away from it is heard as a wrong note, not as motion.
    if (goals.isEmpty) continue;
    final fit = over(from, to, best);
    if (fit < kMelodyFitMin || fit < over(from, to, home) - 0.1) continue;
    for (var b = from; b < to; b++) {
      line[b - b0] = best;
    }
  }
  return line;
}
