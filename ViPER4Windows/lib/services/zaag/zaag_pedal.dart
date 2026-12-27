// The one deep note a drop stands on: kicks that are held long and pressed
// into one with the song stay on the home of the song, and leave it only where
// the chord over them would rub. (Every other kick follows the chords bar by
// bar.)

import 'zaag_analysis.dart' show Analysis;
import 'zaag_key.dart' show majorSteps, minorSteps;

/// From here to there a note is deep and still a note, as pitch classes: D
/// (36.7 Hz) to G sharp (51.9 Hz). A song in A stands on its fifth, and goes
/// with its chords where that would rub.
const kPedalFrom = 2, kPedalTo = 8;

/// How many bars a note stays at the least.
const kPedalBars = 2;

/// What the home note counts more than any other, for a bar, and what it takes
/// to go to another note.
const _home = 0.9, _change = 2.5;

/// How kicks with a sound of their own for it go through the moment of quiet
/// before a drop ([OwnKick.intoDrop]): one falls and rings up to the last two;
/// two of them do; one does up to three in triplets; or the build goes on and
/// only the last beat is left.
enum WayIn {
  fall,
  steps,
  triplet,
  short;

  /// The one before the drop [n] of an edit with the dice [seed]: never the
  /// same twice in a row.
  static WayIn of(int seed, int n) {
    final by = (seed >> 6).isEven ? 1 : 3;
    return values[((seed >> 3) + n * by) % values.length];
  }
}

/// Their level, against a kick of the drop.
const kWayInLevel = 0.6;

int _pc(int x) => (x % 12 + 12) % 12;

/// [pc] itself where that is deep enough, else its fifth, an octave down.
int pedalNote(int pc) {
  final p = _pc(pc);
  return p >= kPedalFrom && p <= kPedalTo ? p : _pc(p + 7);
}

/// How well [pc] stands under a chord on [root] with the third [third].
double _under(int pc, int root, int third) {
  final d = _pc(pc - root);
  if (d == 0) return 2;
  if (d == 7) return 1.5;
  if (d == third) return 1;
  // (A half step or a tritone from the root.)
  if (d == 1 || d == 6 || d == 11) return -4;
  return 0.3;
}

/// The notes of the bars [from] to [to] of [a], semitones over its key, with
/// [steps] as what the chords ask for (the same, bar by bar): one of them for
/// [kPedalBars] bars or more, the home of the song as long as that fits.
List<int> pedalSteps(
  Analysis a,
  int from,
  int to,
  int Function(int bar) steps,
) {
  final root = a.key.root;
  final bars = [for (var b = from; b < to; b++) _pc(root + steps(b))];
  final home = pedalNote(root);
  final notes = {home, for (final r in bars) pedalNote(r)}.toList();
  // The best way through, two bars at a time.
  final n = (bars.length + kPedalBars - 1) ~/ kPedalBars;
  var best = [for (final _ in notes) 0.0];
  final came = <List<int>>[];
  for (var u = 0; u < n; u++) {
    final next = <double>[], by = <int>[];
    for (final (i, pc) in notes.indexed) {
      var fit = 0.0;
      for (
        var b = u * kPedalBars;
        b < (u + 1) * kPedalBars && b < bars.length;
        b++
      ) {
        final key = a.keyAt(from + b);
        final minor = (key.minor ? minorSteps : majorSteps).contains(
          _pc(bars[b] + 3 - key.root),
        );
        fit += _under(pc, bars[b], minor ? 3 : 4) + (pc == home ? _home : 0);
      }
      var j = i;
      if (u > 0) {
        for (var k = 0; k < notes.length; k++) {
          if (best[k] - _change > best[j] - (j == i ? 0 : _change)) j = k;
        }
      }
      next.add(fit + best[j] - (j == i ? 0 : _change));
      by.add(j);
    }
    best = next;
    came.add(by);
  }
  final way = List.filled(n, 0);
  var at = 0;
  for (var i = 1; i < notes.length; i++) {
    if (best[i] > best[at]) at = i;
  }
  for (var u = n - 1; u >= 0; u--) {
    way[u] = at;
    at = came[u][at];
  }
  return [
    for (var b = 0; b < bars.length; b++)
      _pc(notes[way[b ~/ kPedalBars]] - root + 6) - 6,
  ];
}
