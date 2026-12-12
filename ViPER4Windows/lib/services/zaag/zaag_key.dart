// The key analyzer for Zaagify: which scale the song uses, which note of it
// is home, where the song changes key, and how sure each of those is.
//
// Pure Dart, run by [analyze] on the tuned chroma (see
// [Analysis.tuningCents]): the notes are counted against the song's own
// tuning, so a song tuned to A=431 Hz reads in its key, not between two.
//
// 1. Scale: the 12 diatonic scale sets (the white keys and their
//    transpositions) are fitted with a plain 7-note template and the
//    Krumhansl-Kessler and Temperley profiles (each the better of the
//    set's major and relative minor).
// 2. Home note: a scale set is one major and one minor key (C major and
//    A minor). The bars' chord roots, the stable bass notes and the first
//    and last bars choose between the two; the profiles only break a tie.
// 3. The song's set: the best fit over the whole song, unless its 8-bar
//    windows rarely name it (a song in C, then in D, sums to G major).
// 4. Changes: the windows (one per bar, weighted by how clearly they name
//    a set) are smoothed by Viterbi over the 12 sets. A change costs
//    [_switchCost] (three times that to a neighbour on the circle of
//    fifths) and goes through the song's set, which gets [_homeBonus] per
//    bar; a run on another set that never names it clearly goes back. A
//    borrowed chord, a busy bridge or a sparse outro does not move it.
// 5. Sureness: per bar and for the song, how far the best set fits better
//    than the best other one (0 = a tie, 1 = clear), less where a window
//    has few notes (a pedal, drums only).

import 'dart:math' as math;
import 'dart:typed_data';

const majorSteps = [0, 2, 4, 5, 7, 9, 11];
const minorSteps = [0, 2, 3, 5, 7, 8, 10];

/// Krumhansl-Kessler key profiles.
const kkMajor = [
  6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88, //
];
const kkMinor = [
  6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17, //
];

/// Temperley's (Kostka-Payne) key profiles.
const _tMajor = [
  5.0, 2.0, 3.5, 2.0, 4.5, 4.0, 2.0, 4.5, 2.0, 3.5, 1.5, 4.0, //
];
const _tMinor = [
  5.0, 2.0, 3.5, 4.5, 2.0, 4.0, 2.0, 4.5, 3.5, 2.0, 1.5, 4.0, //
];

/// A key as one number: root + 12 for minor (0..23).
int keyCode(int root, bool minor) => (root % 12 + 12) % 12 + (minor ? 12 : 0);
int keyCodeRoot(int code) => code % 12;
bool keyCodeMinor(int code) => code >= 12;

/// The major tonic of [code]'s scale set (A minor and C major: 0).
int scaleSetOf(int code) =>
    keyCodeMinor(code) ? (keyCodeRoot(code) + 3) % 12 : keyCodeRoot(code);

/// "A minor", "C major".
String keyCodeName(int code, List<String> names) =>
    '${names[keyCodeRoot(code)]} ${keyCodeMinor(code) ? 'minor' : 'major'}';

/// Margin between the best and the next scale set that reads as fully sure
/// (1.0); half of it reads 0.5.
const keyMarginFull = 0.12;

/// The cost of a key change in the per-bar smoothing, in bars of a clear
/// lead (see [keyMarginFull]; a window's evidence counts at most one such
/// bar, times its clarity): a new key must fit clearly better for about 5
/// bars, beyond the song's own [_homeBonus], before the path moves.
const _switchCost = 4.8;

/// Per bar, the song's own set's head start in the smoothing (in the same
/// units): where the windows can't tell two sets apart (a bridge in D
/// minor ends, the song goes back to G minor but plays no Eb), the path
/// returns to the song's key instead of staying in the bridge's.
const _homeBonus = 0.4;

/// How clearly a key change's own bars must name its home note (the vote
/// of [readKey]'s roots, bass, edges and profiles) to take another mode
/// than the song's: a parallel-minor bridge (C major to C minor) clears it
/// by far, an even run keeps the song's mode.
const _modeVoteMin = 0.25;

/// The cost of a change from scale set [a] to [b]: [_switchCost], three
/// times that to a neighbour on the circle of fifths. A neighbour differs
/// in one note only, which a borrowed chord or a melody's passing note
/// also brings; a real key change (up a tone for the last chorus) moves
/// several notes and shows clearly.
double switchCost(int a, int b) {
  final d = ((a - b) * 7 % 12 + 12) % 12;
  return math.min(d, 12 - d) == 1 ? 3 * _switchCost : _switchCost;
}

double _pearson(List<double> x, List<double> prof, int root) {
  var mx = 0.0, my = 0.0;
  for (var k = 0; k < 12; k++) {
    mx += x[k];
    my += prof[k];
  }
  mx /= 12;
  my /= 12;
  var sxy = 0.0, sxx = 0.0, syy = 0.0;
  for (var k = 0; k < 12; k++) {
    final a = x[(k + root) % 12] - mx;
    final b = prof[k] - my;
    sxy += a * b;
    sxx += a * a;
    syy += b * b;
  }
  return (sxx == 0 || syy == 0) ? 0 : sxy / math.sqrt(sxx * syy);
}

final List<double> _binMajor = [
  for (var k = 0; k < 12; k++) majorSteps.contains(k) ? 1.0 : 0.0,
];

/// How well each of the 12 scale sets fits [chroma] (12 notes), about
/// -1..1; index = the set's major tonic.
List<double> scaleSetFit(List<double> chroma) {
  var sum = 0.0;
  for (var k = 0; k < 12; k++) {
    sum += chroma[k];
  }
  if (sum <= 0) return List.filled(12, 0);
  return [
    for (var s = 0; s < 12; s++)
      (_pearson(chroma, _binMajor, s) +
              math.max(
                _pearson(chroma, kkMajor, s),
                _pearson(chroma, kkMinor, (s + 9) % 12),
              ) +
              math.max(
                _pearson(chroma, _tMajor, s),
                _pearson(chroma, _tMinor, (s + 9) % 12),
              )) /
          3,
  ];
}

/// Best set, best other set and the margin between them.
({int best, int second, double margin}) _rank(List<double> fit) {
  var best = 0;
  for (var s = 1; s < 12; s++) {
    if (fit[s] > fit[best]) best = s;
  }
  var second = best == 0 ? 1 : 0;
  for (var s = 0; s < 12; s++) {
    if (s != best && fit[s] > fit[second]) second = s;
  }
  return (best: best, second: second, margin: fit[best] - fit[second]);
}

/// The analyzer's reading of a song.
class KeyReading {
  /// The song's key (see [keyCode]) and how sure the analyzer is (0..1).
  final int key;
  final double sure;

  /// The next best key (another scale set) and how much worse it fits.
  final int runnerUp;
  final double margin;

  /// Per bar: the key in force (after the smoothing) and how sure the
  /// bar's window is of it (0..1).
  final List<int> barKey;
  final List<double> barSure;

  /// The whole song's fit per scale set (see [scaleSetFit]).
  final List<double> fit;

  /// The song's scale set (see [scaleSetOf]); -1 = the best fit.
  /// [changesKey]: it is not the best fit over the whole song (the song
  /// changes key, and the sum of its parts is a third scale).
  final int homeSet;

  /// Per scale set, the share of the bars whose window names it clearly
  /// (by the window's clarity, 0..1; all of them sum to at most 1).
  final List<double> votes;
  bool get changesKey => homeSet >= 0 && homeSet != _rank(fit).best;

  const KeyReading({
    required this.key,
    required this.sure,
    required this.runnerUp,
    required this.margin,
    required this.barKey,
    required this.barSure,
    required this.fit,
    this.homeSet = -1,
    this.votes = const [],
  });

  /// How sure the analyzer is of key [code]'s scale for the whole song:
  /// its lead over the best other set (0 when another set fits better; for
  /// the song's own set, [sure]: that, or its share of the windows that
  /// name a set clearly).
  double sureOf(int code) {
    final s = scaleSetOf(code);
    if (s == homeSet) return sure;
    var other = double.negativeInfinity;
    for (var k = 0; k < 12; k++) {
      if (k != s) other = math.max(other, fit[k]);
    }
    return ((fit[s] - other) / keyMarginFull).clamp(0.0, 1.0).toDouble();
  }
}

/// Reads the key of a song from its per-bar chroma ([barChroma]: 12 notes,
/// tuned), the bars' raw chord roots in a scale set ([rootsFor]: -1 =
/// none; the root that scores best without any pull to the home note,
/// in-key chords with a small bonus) and their stable bass notes
/// ([barBass], -1 = no stable bass).
///
/// [home]: a key to keep (when the caller already trusts one): bars on its
/// scale set (or the song's best one) keep it, and only a clear change to
/// another set reads as a new key. [homeSure]: how sure the caller is of
/// [home] (a trusted profile fit); the song's set is at least that sure.
KeyReading readKey({
  required List<List<double>> barChroma,
  required List<int> Function(int set) rootsFor,
  required List<int> barBass,
  int? home,
  double homeSure = 0,
}) {
  final bars = barChroma.length;
  final total = List<double>.filled(12, 0);
  final barTone = Float64List(bars);
  for (var b = 0; b < bars; b++) {
    for (var k = 0; k < 12; k++) {
      total[k] += barChroma[b][k];
      barTone[b] += barChroma[b][k];
    }
  }
  final fit = scaleSetFit(total);
  final rank = _rank(fit);
  // Per bar: the 8-bar window around it (4 before, 4 from it on), read in
  // units of a clear lead ([keyMarginFull]): 0 for the window's best set,
  // negative for the others. Its clarity is the best set's lead over the
  // third best: a window with few notes (a pedal, a sus chord, drums
  // only) fits many sets about equally and tells little, while one that
  // only lacks one note (an Am-G loop: F or F#?) still names two sets
  // clearly, and the song's own key settles which.
  final emit = <List<double>>[];
  final clarity = Float64List(bars);
  final win = List<double>.filled(12, 0);
  for (var b = 0; b < bars; b++) {
    for (var k = 0; k < 12; k++) {
      win[k] = 0;
    }
    for (var j = math.max(0, b - 4); j < math.min(bars, b + 4); j++) {
      for (var k = 0; k < 12; k++) {
        win[k] += barChroma[j][k];
      }
    }
    final f = scaleSetFit(win);
    final top = f.reduce(math.max);
    final e = [for (final v in f) (v - top) / keyMarginFull];
    emit.add(e);
    final sorted = [...e]..sort();
    clarity[b] = (-sorted[9]).clamp(0.0, 1.0).toDouble();
  }

  // The song's set: the best fit over the whole song, unless the windows
  // rarely name it (a song that changes key halfway: C major then D
  // major sums to G major, which no part plays). Each window whose best
  // set leads the next by half a clear lead votes for it (by its
  // clarity); when the whole song's set gets under 40% of the
  // votes and another set more, the set with the most is the song's.
  final votes = List<double>.filled(12, 0);
  for (var b = 0; b < bars; b++) {
    final e = emit[b];
    var best = 0;
    for (var k = 1; k < 12; k++) {
      if (e[k] > e[best]) best = k;
    }
    var second = double.negativeInfinity;
    for (var k = 0; k < 12; k++) {
      if (k != best) second = math.max(second, e[k]);
    }
    if (-second >= 0.5) votes[best] += clarity[b];
  }
  final allVotes = votes.fold(0.0, (x, y) => x + y);
  var set = rank.best;
  var sure = (rank.margin / keyMarginFull).clamp(0.0, 1.0).toDouble();
  if (allVotes > 0 && votes[set] < 0.4 * allVotes) {
    for (var k = 0; k < 12; k++) {
      if (votes[k] > votes[set]) set = k;
    }
    sure = (votes[set] / allVotes).clamp(0.0, 1.0).toDouble();
  } else if (allVotes >= 0.5 * bars) {
    // Most windows name a set clearly: the song's set is as sure as its
    // share of them.
    sure = math.max(sure, votes[set] / allVotes);
  }
  if (home != null && scaleSetOf(home) == set) {
    sure = math.max(sure, homeSure.clamp(0.0, 1.0).toDouble());
  }

  // The home note of a set over bars [from, to): its major tonic or its
  // relative minor's. Above 0 the minor's, under 0 the major's.
  final rootCache = <int, List<int>>{};
  List<int> roots(int s) => rootCache[s] ??= rootsFor(s);
  double minorVote(int s, {int from = 0, int? to}) {
    final maj = s, min = (s + 9) % 12;
    final end = to ?? bars;
    final r = roots(s);
    var vote = 0.0;
    var nRoot = 0, nBass = 0;
    var rMaj = 0, rMin = 0, bMaj = 0, bMin = 0;
    for (var b = from; b < end; b++) {
      if (r[b] == maj) rMaj++;
      if (r[b] == min) rMin++;
      if (barBass[b] == maj) bMaj++;
      if (barBass[b] == min) bMin++;
    }
    nRoot = rMaj + rMin;
    nBass = bMaj + bMin;
    if (nRoot > 0) vote += (rMin - rMaj) / nRoot;
    if (nBass > 0) vote += (bMin - bMaj) / nBass;
    // The first and last bars with notes.
    int? edge(Iterable<int> order) {
      for (final b in order) {
        if (barTone[b] > 0 && (r[b] == maj || r[b] == min)) return r[b];
      }
      return null;
    }

    final first = edge([for (var b = from; b < end; b++) b]);
    final last = edge([for (var b = end - 1; b >= from; b--) b]);
    for (final e in [first, last]) {
      if (e == min) vote += 0.25;
      if (e == maj) vote -= 0.25;
    }
    // The profiles only break a near tie.
    final chroma = List<double>.filled(12, 0);
    for (var b = from; b < end; b++) {
      for (var k = 0; k < 12; k++) {
        chroma[k] += barChroma[b][k];
      }
    }
    vote +=
        0.5 * (_pearson(chroma, kkMinor, min) - _pearson(chroma, kkMajor, maj));
    return vote;
  }

  final songMinor = home != null
      ? home >= 12
      : (bars == 0 ? false : minorVote(set) > 0);
  // A set's key: the kept key on its own set (and the song's best one),
  // else the set's key in the mode of the song's home key.
  int keyOfSet(int s) {
    if (home != null && (s == scaleSetOf(home) || s == set)) return home;
    return keyCode(songMinor ? (s + 9) % 12 : s, songMinor);
  }

  final key = keyOfSet(set);
  final runnerUp = keyCode(
    songMinor
        ? ((set == rank.best ? rank.second : rank.best) + 9) % 12
        : (set == rank.best ? rank.second : rank.best),
    songMinor,
  );

  // Viterbi over the 12 sets, each window's evidence weighted by its
  // clarity, the song's own set with [_homeBonus]. The song may start on
  // any set (a song that changes key later is home in its second key).
  final path = List<int>.filled(bars, set);
  if (bars > 0) {
    double ev(int b, int s) =>
        math.max(-1.0, emit[b][s]) * clarity[b] + (s == set ? _homeBonus : 0);
    final score = List<double>.generate(12, (s) => ev(0, s));
    final back = <Int8List>[];
    for (var b = 1; b < bars; b++) {
      final from = Int8List(12);
      final next = List<double>.filled(12, 0);
      for (var s = 0; s < 12; s++) {
        var best = score[s];
        var arg = s;
        for (var p = 0; p < 12; p++) {
          if (p == s) continue;
          if (p != set && s != set) continue; // (only via the home key)
          final v = score[p] - switchCost(p, s);
          if (v > best) {
            best = v;
            arg = p;
          }
        }
        next[s] = best + ev(b, s);
        from[s] = arg;
      }
      back.add(from);
      for (var s = 0; s < 12; s++) {
        score[s] = next[s];
      }
    }
    var s = 0;
    for (var k = 1; k < 12; k++) {
      if (score[k] > score[s]) s = k;
    }
    for (var b = bars - 1; b >= 0; b--) {
      path[b] = s;
      if (b > 0) s = back[b - 1][s];
    }
  }

  // A run on another set must name it clearly somewhere: its windows'
  // lead over the best other set averages at least a quarter of a clear
  // lead. A run where two sets stay tied (an outro of drones and noise)
  // goes back to the song's set.
  double lead(int b, int s) {
    var other = double.negativeInfinity;
    for (var k = 0; k < 12; k++) {
      if (k != s) other = math.max(other, emit[b][k]);
    }
    return emit[b][s] - other;
  }

  for (var b = 0; b < bars;) {
    var e = b;
    while (e < bars && path[e] == path[b]) {
      e++;
    }
    if (path[b] != set) {
      var sum = 0.0;
      for (var k = b; k < e; k++) {
        sum += lead(k, path[b]).clamp(0.0, 1.0) * clarity[k];
      }
      if (sum / (e - b) < 0.25) {
        for (var k = b; k < e; k++) {
          path[k] = set;
        }
      }
    }
    b = e;
  }

  // A run on another set (a key change) has its own home note: a C major
  // song's C minor bridge is on Eb major's set, but its roots, bass and
  // edges are on C, so it reads C minor, not Eb major. Where the run's
  // votes are close (under [_modeVoteMin]), it takes the song's mode.
  final runKey = List<int?>.filled(bars, null);
  for (var b = 0; b < bars;) {
    var e = b;
    while (e < bars && path[e] == path[b]) {
      e++;
    }
    final s = path[b];
    final kept = s == set || (home != null && s == scaleSetOf(home));
    if (!kept) {
      final v = minorVote(s, from: b, to: e);
      final minor = v >= _modeVoteMin
          ? true
          : v <= -_modeVoteMin
          ? false
          : songMinor;
      final code = keyCode(minor ? (s + 9) % 12 : s, minor);
      for (var k = b; k < e; k++) {
        runKey[k] = code;
      }
    }
    b = e;
  }

  // How sure each bar is of its key: on the song's set, the song's
  // sureness; on another set (a key change), that set's lead in the
  // window. Either way less where the window prefers another set, and
  // scaled by the window's clarity.
  final barKey = <int>[];
  final barSure = <double>[];
  for (var b = 0; b < bars; b++) {
    final s = path[b];
    barKey.add(runKey[b] ?? keyOfSet(s));
    final lead0 = lead(b, s).clamp(0.0, 1.0).toDouble();
    final base = s == set ? math.max(sure, lead0) : lead0;
    // (A key the caller trusts, [homeSure], is not doubted where a window
    // leans to a neighbour set: only where the window is unclear.)
    var fits = (1 + emit[b][s]).clamp(0.0, 1.0).toDouble();
    if (s == set) fits = math.max(fits, homeSure.clamp(0.0, 1.0).toDouble());
    barSure.add(base * fits * clarity[b]);
  }
  return KeyReading(
    key: key,
    sure: sure,
    runnerUp: runnerUp,
    margin: rank.margin,
    barKey: barKey,
    barSure: barSure,
    fit: fit,
    homeSet: set,
    votes: [for (final v in votes) bars == 0 ? 0.0 : v / bars],
  );
}
