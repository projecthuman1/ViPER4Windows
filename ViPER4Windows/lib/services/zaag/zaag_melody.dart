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

/// The note the song in bars [from] up to [to] comes home to (a pitch
/// class): the key's root, unless its chords say otherwise. A chord it
/// keeps reaching from the fifth above (its dominant) weighs most, then the
/// key, then the chord the song starts on. (A key and its relatives share
/// their notes, so the key alone often names the wrong one of them.)
int homeNote(Analysis a, {int from = 0, int? to}) {
  final end = math.min(to ?? a.bars, a.barRoots.length);
  final key = a.key.root;
  bool sure(int b) =>
      a.barRootConf.isEmpty ||
      a.barRootConf[b.clamp(0, a.barRootConf.length - 1)] >= 0.3;
  // The chords in order, a held one once.
  final line = <int>[];
  for (var b = math.max(0, from); b < end; b++) {
    if (!sure(b)) continue;
    if (line.isEmpty || line.last != a.barRoots[b]) line.add(a.barRoots[b]);
  }
  if (line.length < 4 || a.keyUnsure) return key;
  final scale = {
    for (final s in a.key.minor ? minorSteps : majorSteps) _mod12(key + s),
  };
  final relative = _mod12(key + (a.key.minor ? 3 : -3));
  final first = [
    for (var b = 0; b < a.barRoots.length; b++)
      if (sure(b)) a.barRoots[b],
  ].firstOrNull;
  var best = key;
  var top = double.negativeInfinity;
  for (final pc in [key, ...line.toSet()]) {
    if (!scale.contains(pc)) continue;
    var here = 0, fifth = 0, fourth = 0;
    for (var i = 1; i < line.length; i++) {
      if (line[i] != pc) continue;
      here++;
      if (_mod12(line[i - 1] - pc) == 7) fifth++;
      if (_mod12(line[i - 1] - pc) == 5) fourth++;
    }
    final v =
        (pc == key ? 1.0 : 0.0) +
        (pc == relative ? 0.3 : 0.0) +
        (pc == first ? 0.4 : 0.0) +
        (here >= 2 ? (1.2 * fifth + 0.3 * fourth) / here : 0.0);
    if (v > top + 1e-9) {
      top = v;
      best = pc;
    }
  }
  return best;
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
/// there), after the last part the home note. [landHome]: the parts' own
/// tunes end on the home note where the song allows it. Not for
/// [KickMelody.song].
List<int> kickMelodyNotes(
  Analysis a,
  KickMelody mode, {
  required List<(int, int)> parts,
  required int seed,
  bool dj = false,
  bool landHome = false,
}) {
  final n = a.bars;
  final out = List<int>.filled(n, a.key.root);
  if (n == 0) return out;
  var from = 0;
  for (var p = 0; p < parts.length; p++) {
    final b0 = parts[p].$1.clamp(0, n), b1 = parts[p].$2.clamp(0, n);
    if (b1 <= b0) continue;
    final line = mode == KickMelody.low
        ? (dj
              ? _lowMotionDj(a, b0, b1, seed + 31 * p)
              : _lowMotion(a, b0, b1, seed + 31 * p))
        : _ownMelody(a, b0, b1, seed);
    // A tune ends where it rests: its last note home, if the song lets it.
    if (landHome && mode == KickMelody.own && b1 - b0 >= 4) {
      final home = a.keyAt(b1 - 1).root;
      var s = b1 - b0 - 1;
      while (s > b1 - b0 - 2 && line[s - 1] == line[s]) {
        s--;
      }
      if ([
        for (var x = s; x < b1 - b0; x++) kickFit(a, b0 + x, home),
      ].every((f) => f >= 0.1)) {
        line.fillRange(s, b1 - b0, home);
      }
    }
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
  'Hard' ||
  'Raw uptempo' ||
  'Industrial' ||
  'KRACH' => (beats: 8, move: RemixMove.phrase),
  'Rawstyle' => (beats: 8, move: RemixMove.phraseTurn),
  'Oldschool hardcore' => (beats: 8, move: RemixMove.home),
  _ => (beats: 4, move: RemixMove.chords),
};

/// The note a kick may answer with in [KickMelody.remix], semitones over
/// its own, on the fourth beat of every [everyBars]-th bar (0: the style
/// has no answer): a fifth where the key has it, else the octave
/// ([fifth]), or only the octave.
({int everyBars, bool fifth}) remixReply(String style) => switch (style) {
  'Uptempo' ||
  'Mix up' ||
  'Sped up' ||
  'Drops only' => (everyBars: 2, fifth: true),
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
  // A bar whose bass nobody hears has only a guess: one that leaves the note
  // before it, the one after it and the key's own, and doesn't carry the bar
  // clearly better than they do, is heard as a wrong note. So is a bass that
  // only passes through another note of the chord (its root says something
  // else), where one of them carries the bar better.
  for (var b = 0; b < n; b++) {
    if (a.barRoots.isEmpty || a.barRootConf.isEmpty) break;
    final i = b.clamp(0, a.barRoots.length - 1);
    if (a.barRootConf[i.clamp(0, a.barRootConf.length - 1)] >= 0.35) continue;
    final heard = a.stableBassPc(i, stable: 0.40) != null;
    final near = {
      if (b > 0) bars[b - 1],
      if (!a.keyUnsure) a.key.root,
      if (b + 1 < n) bars[b + 1],
    };
    if (near.isEmpty || near.contains(bars[b])) continue;
    var best = bars[b];
    var top = kickFit(a, b, bars[b]) + (heard ? 0.10 : -0.25);
    for (final pc in near) {
      final fit = kickFit(a, b, pc);
      if (fit > top + 1e-9) {
        top = fit;
        best = pc;
      }
    }
    bars[b] = best;
  }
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
          final held = bars[b0 + (k ~/ 2) * 2];
          // (Not held over a bar it rubs in, if that bar's own note doesn't.)
          final fit = kickFit(a, b, held);
          first = second =
              own || fit < kMelodyFitMin && kickFit(a, b, bars[b]) > fit + 0.25
              ? bars[b]
              : held;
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

/// [KickMelody.low] in DJ mode: the home note of the part (the key's own
/// note, as [_lowMotion] picks it), and at most one move per 16 bars, on a
/// phrase line, for 8 bars, to the home note's fourth, fifth or the
/// sister key's home, where that fits the song there at least as well as
/// staying home (within 0.1). The last 8 bars of the part are always home.
List<int> _lowMotionDj(Analysis a, int b0, int b1, int seed) {
  double over(int from, int to, int pc) {
    var sum = 0.0;
    for (var b = from; b < to; b++) {
      final f = kickFit(a, b, pc);
      sum += f < 0 ? 1.5 * f : f;
    }
    return to > from ? sum / (to - from) : 0;
  }

  final key = a.keyAt(b0);
  final sister = _mod12(key.root + (key.minor ? 3 : -3));
  var home = key.root;
  var top = over(b0, b1, home) + 0.35;
  for (final pc in [_mod12(key.root + 7), _mod12(key.root + 5), sister]) {
    final v = over(b0, b1, pc);
    if (v > top) {
      home = pc;
      top = v;
    }
  }
  final line = List<int>.filled(b1 - b0, home);
  for (var q = 0; b0 + 16 * q + 16 <= b1 - 8; q++) {
    // (Half the windows move: it stays hypnotic.)
    if (_unit(seed, 90 + q) < 0.5) continue;
    final from = b0 + 16 * q + 8, to = from + 8;
    final stay = over(from, to, home);
    final scale = _scale(a, from);
    var best = -1;
    var score = double.negativeInfinity;
    for (final pc in [
      _mod12(home + 5),
      _mod12(home + 7),
      sister == home ? key.root : sister,
    ]) {
      if (!scale.contains(pc)) continue;
      final v = over(from, to, pc);
      if (v >= stay - 0.1 && v > score) {
        score = v;
        best = pc;
      }
    }
    if (best >= 0) {
      for (var b = from; b < to; b++) {
        line[b - b0] = best;
      }
    }
  }
  return line;
}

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

/// How a melody sound is built (see [RemixSound.patch]; read by the synth
/// in zaag_remix.dart). Every one holds its note: nothing slides in pitch.
class RemixPatch {
  /// The wave: 0 sine, 1 triangle, 2 saw, 3 square, 4 narrow pulse, 5 a
  /// sine bent by a second one ([fmRatio] times the note, [fmIndex] deep,
  /// its bend dying away over [fmDecay] seconds; 0: it stays).
  final int osc;

  /// How many of them play, spread [detune] cents either way.
  final int voices;
  final double detune;

  /// Sines along with it: an octave below, an octave, a twelfth and two
  /// octaves above (their levels).
  final double sub, oct, h3, h4;
  final double fmRatio, fmIndex, fmDecay;

  /// Seconds in, the decay's time (0: the note holds), the level it
  /// decays to, seconds out.
  final double att, dec, sus, rel;

  /// The low-pass: from [cutA] Hz to [cutB] over [cutDecay] seconds (0:
  /// none), and how much it rings.
  final double cutA, cutB, cutDecay, q;

  /// A low cut (Hz), how hard it is driven (0: clean), its share of the
  /// reverb, and its level against the part's own (dB).
  final double hp, drive, send, db;
  const RemixPatch({
    this.osc = 0,
    this.voices = 1,
    this.detune = 0,
    this.sub = 0,
    this.oct = 0,
    this.h3 = 0,
    this.h4 = 0,
    this.fmRatio = 1,
    this.fmIndex = 0,
    this.fmDecay = 0,
    this.att = 0.002,
    this.dec = 0,
    this.sus = 0,
    this.rel = 0.05,
    this.cutA = 0,
    this.cutB = 0,
    this.cutDecay = 0.1,
    this.q = 0.7,
    this.hp = 0,
    this.drive = 0,
    this.send = 0,
    this.db = 0,
  });
}

/// The sound the melody notes of the remix parts play (the lead, the
/// stabs, the plucked notes and a build's arp; see zaag_remix.dart). Every
/// one holds its note: none slides in pitch.
enum RemixSound {
  auto('Style\'s own', '', 'Each part plays the sound its style gives it.'),
  marimba('Marimba', 'Mallets', 'A short wooden mallet note.'),
  steel('Steel drum', 'Mallets', 'A bright, ringing pan.'),
  pluck('Pluck', 'Plucks', 'A short, sharp saw pluck.'),
  bell('Bell', 'Bells', 'A glassy bell that rings out.'),
  supersaw('Supersaw', 'Leads', 'Seven saws wide: the big festival lead.'),
  square('Square lead', 'Leads', 'A hollow, game-like lead.'),
  screech('Screech', 'Hard leads', 'A sharp, biting hard dance lead.'),
  stab('Rave stab', 'Stabs', 'A short, wide saw stab.'),
  organ('Organ', 'Organs', 'A plain held organ note.'),
  brass('Brass', 'Brass', 'A fat, horn-like note.'),
  soft('Soft sine', 'Soft', 'A round, quiet tone.'),

  // --- mallets ---
  kalimba(
    'Kalimba',
    'Mallets',
    'A small thumb piano.',
    RemixPatch(oct: 0.3, h4: 0.1, dec: 0.12),
  ),
  vibraphone(
    'Vibraphone',
    'Mallets',
    'A soft metal bar that rings.',
    RemixPatch(oct: 0.25, h4: 0.08, dec: 0.5, send: 0.15),
  ),
  xylophone(
    'Xylophone',
    'Mallets',
    'A dry, bright wooden bar.',
    RemixPatch(osc: 1, h3: 0.4, dec: 0.06),
  ),
  glockenspiel(
    'Glockenspiel',
    'Mallets',
    'A tiny, shiny metal bar.',
    RemixPatch(h4: 0.5, oct: 0.2, dec: 0.3, send: 0.1),
  ),
  logDrum(
    'Log drum',
    'Mallets',
    'A round, hollow knock.',
    RemixPatch(sub: 0.5, oct: 0.1, dec: 0.09),
  ),
  balafon(
    'Balafon',
    'Mallets',
    'A buzzy wooden bar.',
    RemixPatch(osc: 1, h3: 0.3, oct: 0.2, dec: 0.1, drive: 1.5),
  ),
  musicBox(
    'Music box',
    'Mallets',
    'A thin, sweet comb note.',
    RemixPatch(h4: 0.4, h3: 0.15, dec: 0.3, hp: 400),
  ),
  tongueDrum(
    'Tongue drum',
    'Mallets',
    'A long, calm steel note.',
    RemixPatch(oct: 0.15, dec: 0.7, send: 0.2),
  ),
  celesta(
    'Celesta',
    'Mallets',
    'A soft, sparkling key.',
    RemixPatch(h3: 0.2, h4: 0.2, dec: 0.25, send: 0.1),
  ),

  // --- plucks ---
  softPluck(
    'Soft pluck',
    'Plucks',
    'A gentle, rounded pluck.',
    RemixPatch(osc: 2, dec: 0.12, cutA: 3000, cutB: 700, cutDecay: 0.06),
  ),
  brightPluck(
    'Bright pluck',
    'Plucks',
    'A crisp, open pluck.',
    RemixPatch(
      osc: 2,
      oct: 0.2,
      dec: 0.1,
      cutA: 9000,
      cutB: 2500,
      cutDecay: 0.08,
    ),
  ),
  squarePluck(
    'Square pluck',
    'Plucks',
    'A hollow pluck.',
    RemixPatch(osc: 3, dec: 0.1, cutA: 6000, cutB: 900, cutDecay: 0.05),
  ),
  pulsePluck(
    'Pulse pluck',
    'Plucks',
    'A thin, nasal pluck.',
    RemixPatch(osc: 4, dec: 0.09, cutA: 7000, cutB: 1200, cutDecay: 0.05),
  ),
  widePluck(
    'Wide pluck',
    'Plucks',
    'Three saws plucked together.',
    RemixPatch(
      osc: 2,
      voices: 3,
      detune: 10,
      dec: 0.12,
      cutA: 7000,
      cutB: 1200,
      cutDecay: 0.07,
    ),
  ),
  trancePluck(
    'Trance pluck',
    'Plucks',
    'A wide pluck with a tail of reverb.',
    RemixPatch(
      osc: 2,
      voices: 5,
      detune: 14,
      dec: 0.14,
      cutA: 8000,
      cutB: 1500,
      cutDecay: 0.09,
      send: 0.25,
    ),
  ),
  deepPluck(
    'Deep pluck',
    'Plucks',
    'A pluck with weight under it.',
    RemixPatch(
      osc: 2,
      sub: 0.5,
      dec: 0.14,
      cutA: 4000,
      cutB: 600,
      cutDecay: 0.06,
    ),
  ),
  nylon(
    'Nylon string',
    'Plucks',
    'A soft guitar-like string.',
    RemixPatch(
      osc: 1,
      oct: 0.3,
      h3: 0.15,
      dec: 0.3,
      cutA: 4000,
      cutB: 1200,
      cutDecay: 0.1,
    ),
  ),
  harp(
    'Harp',
    'Plucks',
    'A clear string that rings.',
    RemixPatch(
      osc: 1,
      oct: 0.4,
      dec: 0.4,
      cutA: 6000,
      cutB: 1500,
      cutDecay: 0.15,
      send: 0.15,
    ),
  ),
  koto(
    'Koto',
    'Plucks',
    'A sharp, twangy string.',
    RemixPatch(
      osc: 4,
      dec: 0.2,
      cutA: 7000,
      cutB: 1800,
      cutDecay: 0.05,
      q: 2.5,
    ),
  ),
  banjo(
    'Banjo',
    'Plucks',
    'A short, bright twang.',
    RemixPatch(
      osc: 4,
      oct: 0.2,
      dec: 0.08,
      cutA: 9000,
      cutB: 3000,
      cutDecay: 0.04,
    ),
  ),
  guitar(
    'Steel string',
    'Plucks',
    'A bright guitar-like string.',
    RemixPatch(osc: 2, dec: 0.3, cutA: 5000, cutB: 900, cutDecay: 0.1),
  ),
  clav(
    'Clav',
    'Plucks',
    'A funky, biting key.',
    RemixPatch(
      osc: 4,
      dec: 0.15,
      cutA: 5000,
      cutB: 1500,
      cutDecay: 0.06,
      drive: 2,
      hp: 250,
    ),
  ),
  pizzicato(
    'Pizzicato',
    'Plucks',
    'A plucked orchestra string.',
    RemixPatch(
      osc: 2,
      dec: 0.08,
      cutA: 4000,
      cutB: 700,
      cutDecay: 0.04,
      send: 0.15,
    ),
  ),
  resoPluck(
    'Resonant pluck',
    'Plucks',
    'A pluck with a ringing filter.',
    RemixPatch(osc: 2, dec: 0.13, cutA: 6000, cutB: 800, cutDecay: 0.06, q: 4),
  ),

  // --- bells ---
  fmBell(
    'FM bell',
    'Bells',
    'A clear digital bell.',
    RemixPatch(
      osc: 5,
      fmRatio: 3.5,
      fmIndex: 1.5,
      fmDecay: 0.3,
      dec: 0.5,
      send: 0.15,
    ),
  ),
  glass(
    'Glass',
    'Bells',
    'A thin, glassy ping.',
    RemixPatch(
      osc: 5,
      fmRatio: 5,
      fmIndex: 1.0,
      fmDecay: 0.15,
      dec: 0.4,
      send: 0.15,
    ),
  ),
  tubular(
    'Tubular bell',
    'Bells',
    'A hanging tube that rings long.',
    RemixPatch(
      osc: 5,
      fmRatio: 1.41,
      fmIndex: 1.4,
      fmDecay: 0.5,
      dec: 0.8,
      send: 0.2,
    ),
  ),
  chime(
    'Chime',
    'Bells',
    'A light wind chime.',
    RemixPatch(
      osc: 5,
      fmRatio: 7,
      fmIndex: 0.8,
      fmDecay: 0.2,
      dec: 0.7,
      send: 0.2,
    ),
  ),
  crystal(
    'Crystal',
    'Bells',
    'A very high sparkle over the note.',
    RemixPatch(
      osc: 5,
      fmRatio: 9,
      fmIndex: 0.7,
      fmDecay: 0.1,
      dec: 0.35,
      h4: 0.2,
      send: 0.2,
    ),
  ),
  churchBell(
    'Church bell',
    'Bells',
    'A heavy bell.',
    RemixPatch(
      osc: 5,
      fmRatio: 2.76,
      fmIndex: 1.6,
      fmDecay: 0.6,
      sub: 0.3,
      dec: 1.0,
      send: 0.2,
    ),
  ),
  gamelan(
    'Gamelan',
    'Bells',
    'A bronze, slightly sour gong bar.',
    RemixPatch(
      osc: 5,
      fmRatio: 2.4,
      fmIndex: 1.3,
      fmDecay: 0.25,
      dec: 0.45,
      send: 0.1,
    ),
  ),
  softBell(
    'Soft bell',
    'Bells',
    'A mellow bell.',
    RemixPatch(
      osc: 5,
      fmRatio: 4,
      fmIndex: 0.6,
      fmDecay: 0.2,
      dec: 0.6,
      cutA: 4000,
      cutB: 2000,
      send: 0.2,
    ),
  ),

  // --- keys ---
  electricPiano(
    'Electric piano',
    'Keys',
    'A warm tine piano.',
    RemixPatch(
      osc: 5,
      fmRatio: 1,
      fmIndex: 1.2,
      fmDecay: 0.12,
      dec: 0.5,
      sus: 0.15,
    ),
  ),
  brightPiano(
    'Bright piano',
    'Keys',
    'A clear piano-like key.',
    RemixPatch(
      osc: 2,
      oct: 0.2,
      dec: 0.6,
      sus: 0.1,
      cutA: 6000,
      cutB: 1200,
      cutDecay: 0.15,
    ),
  ),
  softPiano(
    'Soft piano',
    'Keys',
    'A felt-soft key.',
    RemixPatch(
      osc: 1,
      oct: 0.2,
      dec: 0.5,
      sus: 0.1,
      cutA: 2500,
      cutB: 900,
      cutDecay: 0.15,
    ),
  ),
  housePiano(
    'House piano',
    'Keys',
    'The bright stab piano of house music.',
    RemixPatch(
      osc: 2,
      voices: 2,
      detune: 4,
      oct: 0.3,
      dec: 0.35,
      sus: 0.1,
      cutA: 7000,
      cutB: 1800,
      cutDecay: 0.1,
    ),
  ),
  toyPiano(
    'Toy piano',
    'Keys',
    'A small, plinky key.',
    RemixPatch(osc: 5, fmRatio: 6, fmIndex: 0.9, fmDecay: 0.05, dec: 0.18),
  ),
  harpsichord(
    'Harpsichord',
    'Keys',
    'A bright plucked key.',
    RemixPatch(osc: 4, oct: 0.3, dec: 0.25, sus: 0.1, hp: 200),
  ),
  fmKeys(
    'FM keys',
    'Keys',
    'A glassy digital key.',
    RemixPatch(
      osc: 5,
      fmRatio: 2,
      fmIndex: 1.0,
      fmDecay: 0.2,
      dec: 0.4,
      sus: 0.2,
    ),
  ),
  dreamKeys(
    'Dream keys',
    'Keys',
    'A soft key in reverb.',
    RemixPatch(
      osc: 5,
      fmRatio: 1,
      fmIndex: 0.7,
      fmDecay: 0.3,
      dec: 0.6,
      sus: 0.2,
      send: 0.35,
    ),
  ),

  // --- leads ---
  sawLead(
    'Saw lead',
    'Leads',
    'One plain saw.',
    RemixPatch(osc: 2, cutA: 6000, cutB: 6000),
  ),
  duoSaw(
    'Duo saw',
    'Leads',
    'Two saws a little apart.',
    RemixPatch(osc: 2, voices: 2, detune: 8, cutA: 6000, cutB: 6000),
  ),
  trioSaw(
    'Trio saw',
    'Leads',
    'Three saws.',
    RemixPatch(osc: 2, voices: 3, detune: 12, cutA: 6500, cutB: 6500),
  ),
  wideSaw(
    'Wide saw',
    'Leads',
    'Five saws spread wide.',
    RemixPatch(
      osc: 2,
      voices: 5,
      detune: 16,
      cutA: 7000,
      cutB: 7000,
      send: 0.15,
    ),
  ),
  hyperSaw(
    'Hyper saw',
    'Leads',
    'Seven saws with an octave on top.',
    RemixPatch(
      osc: 2,
      voices: 7,
      detune: 20,
      oct: 0.25,
      cutA: 8000,
      cutB: 8000,
      send: 0.2,
    ),
  ),
  octaveLead(
    'Octave lead',
    'Leads',
    'A saw with its octave.',
    RemixPatch(osc: 2, oct: 0.6, cutA: 6000, cutB: 6000),
  ),
  pulseLead(
    'Pulse lead',
    'Leads',
    'A thin, nasal lead.',
    RemixPatch(osc: 4, cutA: 5000, cutB: 5000, db: -2),
  ),
  triangleLead(
    'Triangle lead',
    'Leads',
    'A mellow, flute-like lead.',
    RemixPatch(osc: 1, att: 0.005),
  ),
  sineLead(
    'Sine lead',
    'Leads',
    'A pure tone with a little edge.',
    RemixPatch(h3: 0.08, drive: 1.2, att: 0.004),
  ),
  tranceLead(
    'Trance lead',
    'Leads',
    'A wide, bright lead in reverb.',
    RemixPatch(
      osc: 2,
      voices: 5,
      detune: 14,
      cutA: 8000,
      cutB: 8000,
      send: 0.3,
    ),
  ),
  dreamLead(
    'Dream lead',
    'Leads',
    'A soft, slow-starting lead.',
    RemixPatch(
      osc: 2,
      voices: 3,
      detune: 9,
      att: 0.02,
      rel: 0.12,
      cutA: 4000,
      cutB: 4000,
      send: 0.3,
    ),
  ),
  softSaw(
    'Soft saw',
    'Leads',
    'A saw with the top taken off.',
    RemixPatch(osc: 2, voices: 2, detune: 6, cutA: 2200, cutB: 2200),
  ),
  acidLead(
    'Acid lead',
    'Leads',
    'A squelchy saw (its note stays put).',
    RemixPatch(
      osc: 2,
      cutA: 4500,
      cutB: 900,
      cutDecay: 0.12,
      q: 6,
      drive: 2,
      db: -2,
    ),
  ),
  resoLead(
    'Resonant lead',
    'Leads',
    'A square with a ringing filter.',
    RemixPatch(osc: 3, cutA: 3500, cutB: 1500, cutDecay: 0.2, q: 5, db: -2),
  ),
  whistle(
    'Whistle',
    'Leads',
    'A clean whistle.',
    RemixPatch(h3: 0.03, att: 0.03, rel: 0.08, send: 0.15),
  ),
  flute(
    'Flute',
    'Leads',
    'A breathy, soft pipe.',
    RemixPatch(
      osc: 1,
      oct: 0.1,
      att: 0.04,
      rel: 0.08,
      cutA: 3000,
      cutB: 3000,
      send: 0.15,
    ),
  ),
  ocarina(
    'Ocarina',
    'Leads',
    'A round clay flute.',
    RemixPatch(oct: 0.12, att: 0.02, rel: 0.06),
  ),
  fmLead(
    'FM lead',
    'Leads',
    'A bright digital lead.',
    RemixPatch(
      osc: 5,
      fmRatio: 2,
      fmIndex: 1.4,
      cutA: 7000,
      cutB: 7000,
      db: -1,
    ),
  ),
  subLead(
    'Sub lead',
    'Leads',
    'A saw with an octave under it.',
    RemixPatch(osc: 2, sub: 0.6, cutA: 5000, cutB: 5000),
  ),

  // --- hard leads ---
  hardSaw(
    'Hard saw',
    'Hard leads',
    'A saw pushed into distortion.',
    RemixPatch(osc: 2, drive: 4, hp: 250, cutA: 7000, cutB: 7000, db: -2),
  ),
  rawLead(
    'Raw lead',
    'Hard leads',
    'A square driven hard.',
    RemixPatch(osc: 3, drive: 6, hp: 300, cutA: 6000, cutB: 6000, db: -3),
  ),
  scream(
    'Scream',
    'Hard leads',
    'Three saws screaming.',
    RemixPatch(
      osc: 2,
      voices: 3,
      detune: 10,
      drive: 8,
      hp: 400,
      cutA: 7500,
      cutB: 7500,
      db: -3,
    ),
  ),
  buzz(
    'Buzz',
    'Hard leads',
    'A buzzing pulse.',
    RemixPatch(osc: 4, drive: 5, hp: 300, cutA: 6000, cutB: 6000, db: -3),
  ),
  gritLead(
    'Grit lead',
    'Hard leads',
    'A wide saw with grit.',
    RemixPatch(
      osc: 2,
      voices: 5,
      detune: 14,
      drive: 3,
      hp: 200,
      cutA: 7000,
      cutB: 7000,
      db: -2,
    ),
  ),
  hardcoreLead(
    'Hardcore lead',
    'Hard leads',
    'Seven saws driven: the big hardcore lead.',
    RemixPatch(
      osc: 2,
      voices: 7,
      detune: 18,
      drive: 3,
      hp: 250,
      cutA: 8000,
      cutB: 8000,
      send: 0.15,
      db: -2,
    ),
  ),
  nasal(
    'Nasal lead',
    'Hard leads',
    'A honking, narrow lead.',
    RemixPatch(osc: 2, drive: 3, hp: 500, cutA: 1800, cutB: 1800, q: 5, db: -2),
  ),
  festival(
    'Festival lead',
    'Hard leads',
    'A huge wall of saws, driven hard, with echo and room.',
    RemixPatch(osc: 2, voices: 7, detune: 24, drive: 3, hp: 250, send: 0.3),
  ),
  rolling(
    'Rolling lead',
    'Hard leads',
    'Two walls of saws, low and high, that pulse with the beat.',
    RemixPatch(osc: 2, voices: 7, detune: 20, drive: 3, hp: 250, send: 0.25),
  ),
  crying(
    'Crying lead',
    'Hard leads',
    'A hoarse wall of saws that screams like a voice.',
    RemixPatch(osc: 2, voices: 7, detune: 16, drive: 6, hp: 300, send: 0.15),
  ),
  siren(
    'Siren lead',
    'Hard leads',
    'Hollow and narrow, one line of pitch chopped by the beat.',
    RemixPatch(osc: 3, drive: 2, hp: 300, cutA: 3200, cutB: 3200, send: 0.12),
  ),
  chopped(
    'Chopped chords',
    'Hard leads',
    'Wide, rough stabs of a fifth and an octave, chopped short.',
    RemixPatch(osc: 2, voices: 7, detune: 24, drive: 4, hp: 250, send: 0.12),
  ),
  metal(
    'Metal lead',
    'Hard leads',
    'A harsh, metallic lead.',
    RemixPatch(osc: 5, fmRatio: 3, fmIndex: 1.8, drive: 3, hp: 300, db: -3),
  ),
  fuzzOrgan(
    'Fuzz organ',
    'Hard leads',
    'An organ through a fuzz box.',
    RemixPatch(oct: 0.6, h3: 0.4, drive: 6, hp: 200, db: -2),
  ),
  rawPulse(
    'Raw pulse',
    'Hard leads',
    'A thin pulse with bite.',
    RemixPatch(
      osc: 4,
      voices: 2,
      detune: 8,
      drive: 7,
      hp: 400,
      cutA: 5000,
      cutB: 5000,
      q: 2,
      db: -3,
    ),
  ),
  hardSquare(
    'Hard square',
    'Hard leads',
    'A wide square with an edge.',
    RemixPatch(
      osc: 3,
      voices: 3,
      detune: 10,
      drive: 3,
      hp: 250,
      cutA: 6500,
      cutB: 6500,
      db: -3,
    ),
  ),

  // --- stabs ---
  sawStab(
    'Saw stab',
    'Stabs',
    'A short hit of three saws.',
    RemixPatch(
      osc: 2,
      voices: 3,
      detune: 12,
      dec: 0.12,
      cutA: 7000,
      cutB: 2500,
      cutDecay: 0.08,
    ),
  ),
  tranceStab(
    'Trance stab',
    'Stabs',
    'A wide hit with reverb.',
    RemixPatch(
      osc: 2,
      voices: 5,
      detune: 15,
      dec: 0.18,
      cutA: 8000,
      cutB: 2500,
      cutDecay: 0.1,
      send: 0.25,
    ),
  ),
  wideStab(
    'Wide stab',
    'Stabs',
    'A very wide, short hit.',
    RemixPatch(
      osc: 2,
      voices: 7,
      detune: 20,
      dec: 0.15,
      cutA: 8000,
      cutB: 3000,
      cutDecay: 0.1,
    ),
  ),
  squareStab(
    'Square stab',
    'Stabs',
    'A hollow short hit.',
    RemixPatch(
      osc: 3,
      voices: 2,
      detune: 8,
      dec: 0.12,
      cutA: 6000,
      cutB: 2000,
      cutDecay: 0.08,
      db: -1,
    ),
  ),
  hardStab(
    'Hard stab',
    'Stabs',
    'A driven short hit.',
    RemixPatch(
      osc: 2,
      voices: 3,
      detune: 12,
      dec: 0.1,
      drive: 4,
      hp: 250,
      db: -2,
    ),
  ),
  donk(
    'Donk',
    'Stabs',
    'The bouncy donk of bounce music.',
    RemixPatch(osc: 5, fmRatio: 1, fmIndex: 1.8, fmDecay: 0.03, dec: 0.12),
  ),
  hardDonk(
    'Hard donk',
    'Stabs',
    'A donk with more bite.',
    RemixPatch(
      osc: 5,
      fmRatio: 2,
      fmIndex: 1.6,
      fmDecay: 0.04,
      dec: 0.11,
      drive: 2,
      db: -1,
    ),
  ),
  organStab(
    'Organ stab',
    'Stabs',
    'A short organ hit.',
    RemixPatch(oct: 0.6, h3: 0.35, h4: 0.2, dec: 0.12),
  ),
  brassStab(
    'Brass stab',
    'Stabs',
    'A short horn hit.',
    RemixPatch(
      osc: 2,
      voices: 2,
      detune: 6,
      dec: 0.2,
      cutA: 600,
      cutB: 3500,
      cutDecay: 0.03,
    ),
  ),
  pianoStab(
    'Piano stab',
    'Stabs',
    'A short, bright key hit.',
    RemixPatch(
      osc: 2,
      voices: 2,
      detune: 4,
      oct: 0.3,
      dec: 0.14,
      cutA: 7000,
      cutB: 2200,
      cutDecay: 0.06,
    ),
  ),

  // --- organs ---
  softOrgan(
    'Soft organ',
    'Organs',
    'A gentle organ.',
    RemixPatch(oct: 0.3, att: 0.006, rel: 0.05),
  ),
  fullOrgan(
    'Full organ',
    'Organs',
    'Every drawbar out.',
    RemixPatch(sub: 0.5, oct: 0.6, h3: 0.4, h4: 0.3, att: 0.005, db: -1),
  ),
  rockOrgan(
    'Rock organ',
    'Organs',
    'A full organ with some dirt.',
    RemixPatch(
      sub: 0.4,
      oct: 0.6,
      h3: 0.4,
      h4: 0.3,
      drive: 2,
      att: 0.004,
      db: -2,
    ),
  ),
  churchOrgan(
    'Church organ',
    'Organs',
    'A big pipe organ in a hall.',
    RemixPatch(
      sub: 0.6,
      oct: 0.5,
      h4: 0.4,
      att: 0.03,
      rel: 0.15,
      send: 0.35,
      db: -1,
    ),
  ),
  percOrgan(
    'Percussive organ',
    'Organs',
    'An organ with a knock at the start.',
    RemixPatch(oct: 0.5, h3: 0.5, dec: 0.08, sus: 0.5, att: 0.002),
  ),
  houseOrgan(
    'House organ',
    'Organs',
    'The short, hollow organ of house music.',
    RemixPatch(h3: 0.5, dec: 0.2, sus: 0.3),
  ),
  reedOrgan(
    'Reed organ',
    'Organs',
    'A wheezy little organ.',
    RemixPatch(osc: 4, att: 0.015, cutA: 2500, cutB: 2500, db: -1),
  ),

  // --- brass ---
  softBrass(
    'Soft brass',
    'Brass',
    'A mellow horn.',
    RemixPatch(
      osc: 2,
      att: 0.02,
      rel: 0.08,
      cutA: 400,
      cutB: 1800,
      cutDecay: 0.04,
    ),
  ),
  trumpet(
    'Trumpet',
    'Brass',
    'A bright, forward horn.',
    RemixPatch(
      osc: 2,
      att: 0.01,
      cutA: 900,
      cutB: 4500,
      cutDecay: 0.03,
      db: -1,
    ),
  ),
  trombone(
    'Trombone',
    'Brass',
    'A dark, round horn.',
    RemixPatch(
      osc: 2,
      sub: 0.2,
      att: 0.03,
      cutA: 400,
      cutB: 1800,
      cutDecay: 0.05,
    ),
  ),
  synthBrass(
    'Synth brass',
    'Brass',
    'Three saws opening up.',
    RemixPatch(
      osc: 2,
      voices: 3,
      detune: 10,
      att: 0.01,
      cutA: 700,
      cutB: 5000,
      cutDecay: 0.04,
      db: -1,
    ),
  ),
  fanfare(
    'Fanfare',
    'Brass',
    'A wide brass section.',
    RemixPatch(
      osc: 2,
      voices: 5,
      detune: 12,
      att: 0.012,
      cutA: 800,
      cutB: 4500,
      cutDecay: 0.05,
      send: 0.15,
      db: -1,
    ),
  ),
  horn(
    'Horn',
    'Brass',
    'A far-away, soft horn.',
    RemixPatch(
      osc: 2,
      att: 0.04,
      rel: 0.1,
      cutA: 300,
      cutB: 1200,
      cutDecay: 0.06,
      send: 0.25,
    ),
  ),

  // --- soft ---
  warmPad(
    'Warm pad',
    'Soft',
    'A warm, slow note.',
    RemixPatch(
      osc: 2,
      voices: 3,
      detune: 8,
      att: 0.06,
      rel: 0.15,
      cutA: 1800,
      cutB: 1800,
      send: 0.3,
    ),
  ),
  strings(
    'Strings',
    'Soft',
    'A string section.',
    RemixPatch(
      osc: 2,
      voices: 5,
      detune: 12,
      att: 0.05,
      rel: 0.12,
      cutA: 3500,
      cutB: 3500,
      send: 0.2,
    ),
  ),
  slowStrings(
    'Slow strings',
    'Soft',
    'Strings that swell in.',
    RemixPatch(
      osc: 2,
      voices: 5,
      detune: 12,
      att: 0.1,
      rel: 0.2,
      cutA: 3000,
      cutB: 3000,
      send: 0.3,
    ),
  ),
  vox(
    'Vox',
    'Soft',
    'A voice-like "aah".',
    RemixPatch(
      osc: 2,
      voices: 2,
      detune: 7,
      att: 0.05,
      rel: 0.12,
      cutA: 1200,
      cutB: 1200,
      q: 3,
      send: 0.25,
    ),
  ),
  hollow(
    'Hollow',
    'Soft',
    'A soft, hollow tone.',
    RemixPatch(osc: 3, att: 0.02, rel: 0.1, cutA: 1500, cutB: 1500),
  ),
  air(
    'Air',
    'Soft',
    'A pure tone floating in reverb.',
    RemixPatch(h3: 0.05, att: 0.05, rel: 0.15, send: 0.45),
  ),
  glassPad(
    'Glass pad',
    'Soft',
    'A glassy, slow note.',
    RemixPatch(
      osc: 5,
      fmRatio: 3,
      fmIndex: 0.5,
      att: 0.05,
      rel: 0.15,
      send: 0.35,
    ),
  ),
  panFlute(
    'Pan flute',
    'Soft',
    'A hollow pipe.',
    RemixPatch(
      osc: 1,
      h3: 0.1,
      att: 0.02,
      rel: 0.08,
      cutA: 2500,
      cutB: 2500,
      send: 0.2,
    ),
  ),

  // --- chip ---
  chipSquare(
    'Chip square',
    'Chip',
    'A raw game-console square.',
    RemixPatch(osc: 3, att: 0.001, rel: 0.01, db: -3),
  ),
  chipPulse(
    'Chip pulse',
    'Chip',
    'A thin game-console pulse.',
    RemixPatch(osc: 4, att: 0.001, rel: 0.01, db: -3),
  ),
  chipTriangle(
    'Chip triangle',
    'Chip',
    'A game-console triangle.',
    RemixPatch(osc: 1, att: 0.001, rel: 0.01),
  ),
  chipPluck(
    'Chip pluck',
    'Chip',
    'A short game blip.',
    RemixPatch(osc: 3, dec: 0.08, att: 0.001, db: -2),
  ),
  chipBell(
    'Chip bell',
    'Chip',
    'A game-console bell.',
    RemixPatch(osc: 4, oct: 0.3, dec: 0.2, att: 0.001, db: -2),
  ),
  chipArp(
    'Chip echo',
    'Chip',
    'A blip with a ring to it.',
    RemixPatch(osc: 3, oct: 0.4, dec: 0.15, sus: 0.2, att: 0.001, db: -3),
  );

  const RemixSound(this.label, this.group, this.help, [this.patch]);
  final String label, group, help;

  /// How the sound is built (null: one with a build of its own).
  final RemixPatch? patch;

  /// The big leads, which are always built with all of the synth's layers and
  /// effects, whatever the synth sound is ([SynthTone]).
  bool get big =>
      this == festival ||
      this == rolling ||
      this == crying ||
      this == siren ||
      this == chopped;

  static RemixSound named(Object? name) =>
      values.where((v) => v.name == name).firstOrNull ?? auto;

  /// The groups of sounds, in the order of the list.
  static List<String> get groups => <String>{
    for (final v in values)
      if (v != auto) v.group,
  }.toList();

  /// The sounds of [group].
  static List<RemixSound> inGroup(String group) => [
    for (final v in values)
      if (v != auto && v.group == group) v,
  ];
}

/// How the synth parts and melody sounds are built (see zaag_synth.dart):
/// [classic] is the sound they always had; [richer] keeps it and makes each
/// note alive (stacked voices that start on new phases and drift a little,
/// curved envelopes, cleaner drive, a stereo room); [deep] adds width with a
/// mono low end, layers, filters that move on every note and each part's
/// own chorus, delay and reverb. No setting slides a note's pitch.
enum SynthTone {
  classic('Classic', 'The sound you know.'),
  richer('Richer', 'Keeps it and makes each note alive.'),
  deep(
    'Deep',
    'Adds width, layers, moving filters and each part\'s own space.',
  );

  const SynthTone(this.label, this.help);
  final String label, help;

  static SynthTone named(Object? name) =>
      values.where((v) => v.name == name).firstOrNull ?? classic;
}
