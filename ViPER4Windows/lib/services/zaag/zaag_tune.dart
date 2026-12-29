// The melody an edit's synth parts play (Melody notes: Written tune). A
// tune is a short motif over a rhythm of its style, said again over every
// chord with as little changed as the chord asks for, answered, and closed
// on a note that rests: the form a listener can follow. Many motifs are
// written per take and the one that sits best on the song's own bars is
// kept.
//
// The chords are read from what the song plays in each bar and from the
// note the kick is on. Where a bar's third is in doubt the tune stays off
// it: a distorted low note rings its own major third (its fifth harmonic),
// and a minor third held against that rubs, whatever the key says.

import 'dart:math' as math;

import 'zaag_analysis.dart';
import 'zaag_heard.dart';
import 'zaag_key.dart';

/// How the added synth melodies get their notes.
enum MelodyWriting {
  /// A chord note by dice for every step.
  dice('As it has been', 'Chord notes picked by dice on a straight grid.'),

  /// [writeTune].
  written(
    'Written tune',
    'A real tune: a short motif that comes back over every chord, gets an '
        'answer and lands on a resting note at the end of each phrase. Its '
        'chords are read from the song itself, so it doesn\'t rub.',
  );

  final String label, help;
  const MelodyWriting(this.label, this.help);

  /// The one saved as [name] (the dice for a missing one: edits from
  /// before there was a choice play as they did).
  static MelodyWriting named(Object? name) =>
      values.firstWhere((v) => v.name == name, orElse: () => dice);
}

int _mod12(int x) => (x % 12 + 12) % 12;

/// A bar's chord: its root and third, and the notes a tune may use there.
class TuneChord {
  final int root;
  final bool minor;

  /// Root, third, fifth (pitch classes), without the ones in doubt: a
  /// third the bar itself speaks against, notes that rub on the kick.
  final List<int> tones;

  /// The key's notes a tune may pass through there.
  final Set<int> scale;

  /// The note the kick is on.
  final int kick;
  const TuneChord(this.root, this.minor, this.tones, this.scale, this.kick);

  bool has(int pc) => tones.contains(_mod12(pc));

  /// Whether a long note may rest on [pc]: a chord note, but not the minor
  /// third over the kick (its harmonics ring the major one).
  bool holds(int pc) =>
      has(pc) && (_mod12(pc - kick) != 3 || !tones.any((t) => t != _mod12(pc)));
}

/// The chord of [bar] of [a] (its first or second [half] where the song
/// changes halfway), where the kicks' note is [base] and the kick right
/// then plays [kick] (null: that note): the triad that explains the
/// bar's strongest notes best, its root and the kicks' note counted in.
TuneChord tuneChord(Analysis a, int bar, int base, {int half = 0, int? kick}) {
  final on = _mod12(kick ?? base);
  final key = a.keyAt(bar);
  final scale = {
    for (final s in key.minor ? minorSteps : majorSteps) _mod12(key.root + s),
  };
  final top = a.barTopPcs.isEmpty
      ? const <int>[]
      : a.barTopPcs[bar.clamp(0, a.barTopPcs.length - 1)];
  final b = a.barRoots.isEmpty ? -1 : bar.clamp(0, a.barRoots.length - 1);
  final sure = b < 0
      ? 0.0
      : a.barRootConf.isEmpty
      ? 1.0
      : a.barRootConf[b.clamp(0, a.barRootConf.length - 1)].clamp(0.0, 1.0);
  final h = 2 * bar + half;
  final split = h < a.halfNotes.length ? a.halfNotes[h] : -1;
  const weights = [0.4, 0.3, 0.2, 0.1];
  var best = (root: _mod12(base), minor: true);
  var score = double.negativeInfinity;
  for (var root = 0; root < 12; root++) {
    for (final minor in const [true, false]) {
      final third = _mod12(root + (minor ? 3 : 4)), fifth = _mod12(root + 7);
      var v = 0.0;
      for (var i = 0; i < math.min(top.length, weights.length); i++) {
        final d = _mod12(top[i] - root);
        v +=
            weights[i] *
            (top[i] == root
                ? 1.1
                : top[i] == third
                ? 1
                : top[i] == fifth
                ? 0.8
                // (A third of the other kind speaks against this one.)
                : d == 3 || d == 4
                ? -1
                : d == 10
                ? 0.1
                : -0.3);
      }
      if (split >= 0) {
        v += split == root ? 1.0 : 0;
      } else if (b >= 0 && a.barRoots[b] == root) {
        v += 0.25 + 0.55 * sure;
      }
      // The kick is the bass: a chord it belongs to, best its root.
      v += root == _mod12(base)
          ? 0.35
          : third == _mod12(base) || fifth == _mod12(base)
          ? 0.15
          : -0.35;
      // Chords of the key; the major fifth of a minor key is one of them.
      final own = [root, third, fifth].every(scale.contains);
      final dominant = key.minor && !minor && root == _mod12(key.root + 7);
      v += own
          ? 0.3
          : dominant
          ? 0.05
          : -0.35;
      if (v > score + 1e-9) {
        score = v;
        best = (root: root, minor: minor);
      }
    }
  }
  final third = _mod12(best.root + (best.minor ? 3 : 4));
  final other = _mod12(best.root + (best.minor ? 4 : 3));
  final fifth = _mod12(best.root + 7);
  // The third in doubt: the bar plays the other one, and not this one
  // louder; or this is not the key's.
  final ours = top.indexOf(third), theirs = top.indexOf(other);
  final doubt =
      a.keyUnsure ||
      !scale.contains(third) ||
      (theirs >= 0 && (ours < 0 || theirs < ours));
  // Semitone or tritone over the kick: rubs on its harmonics.
  bool rubs(int pc) => const {1, 6, 11}.contains(_mod12(pc - on));
  var tones = [
    for (final pc in [best.root, if (!doubt) third, fifth])
      if (!rubs(pc)) pc,
  ];
  if (tones.isEmpty) tones = [on];
  final notes = {...tones};
  for (final pc in scale) {
    // (Nothing on a third nobody knows.)
    if (rubs(pc) || (doubt && (pc == third || pc == other))) continue;
    notes.add(pc);
  }
  return TuneChord(best.root, best.minor, tones, notes, on);
}

/// One bar's rhythm: (start, length) in sixteenths.
typedef TuneRhythm = List<(int, int)>;

/// How a style's tune goes.
class TuneStyle {
  /// Rhythms a motif's first bar may have, and its second (the answer).
  final List<TuneRhythm> call, reply;

  /// The bars of a phrase: 4 or 8.
  final int phrase;

  /// The most semitones between its lowest and highest note, and how much
  /// it leaps (0 steps only .. 1).
  final int range;
  final double leaps;
  const TuneStyle(
    this.call,
    this.reply, {
    this.phrase = 8,
    this.range = 12,
    this.leaps = 0.3,
  });
}

/// Screeches: few notes, long ones, room between them.
const _screech = TuneStyle(
  [
    [(0, 3), (3, 3), (6, 6)],
    [(0, 6), (6, 6), (12, 4)],
    [(0, 3), (3, 3), (6, 2), (8, 6)],
    [(0, 4), (6, 2), (8, 6)],
  ],
  [
    [(0, 6), (6, 6)],
    [(0, 3), (3, 3), (6, 4), (12, 3)],
    [(0, 8), (8, 4)],
    [(0, 4), (4, 4), (8, 4)],
  ],
  range: 10,
  leaps: 0.2,
);

/// Anthems: a singing line in eighths and dotted eighths.
const _anthem = TuneStyle(
  [
    [(0, 6), (6, 2), (8, 4), (12, 4)],
    [(0, 3), (3, 3), (6, 2), (8, 4), (12, 4)],
    [(0, 4), (4, 4), (8, 6), (14, 2)],
    [(0, 6), (6, 6), (12, 2), (14, 2)],
  ],
  [
    [(0, 6), (6, 2), (8, 8)],
    [(0, 4), (4, 4), (8, 8)],
    [(0, 3), (3, 3), (6, 2), (8, 6)],
    [(0, 2), (2, 2), (4, 4), (8, 8)],
  ],
  range: 14,
  leaps: 0.35,
);

/// Stabs between the kicks.
const _offbeat = TuneStyle(
  [
    [(2, 3), (6, 3), (10, 3), (14, 2)],
    [(2, 2), (6, 2), (8, 2), (10, 3), (14, 2)],
    [(2, 3), (6, 3), (10, 2), (12, 2), (14, 2)],
  ],
  [
    [(2, 3), (6, 3), (10, 4)],
    [(2, 2), (6, 2), (10, 2), (12, 3)],
    [(2, 3), (6, 4), (14, 2)],
  ],
  phrase: 4,
  range: 9,
  leaps: 0.25,
);

/// Plucks on the dembow's own steps.
const _dembow = TuneStyle(
  [
    [(0, 3), (3, 3), (6, 2), (8, 3), (11, 3), (14, 2)],
    [(0, 3), (3, 3), (6, 2), (11, 3), (14, 2)],
    [(0, 3), (6, 2), (8, 3), (14, 2)],
  ],
  [
    [(0, 3), (3, 3), (6, 4)],
    [(0, 3), (6, 2), (8, 6)],
    [(3, 3), (6, 2), (8, 3), (11, 3)],
  ],
  range: 12,
  leaps: 0.3,
);

/// The song's held vowel in a break: slow, like someone singing.
const kVowelTune = TuneStyle(
  [
    [(0, 4), (4, 4), (8, 8)],
    [(0, 8), (8, 4), (12, 4)],
  ],
  [
    [(0, 6), (6, 2), (8, 6)],
    [(0, 4), (4, 4), (8, 4), (12, 3)],
    [(0, 8), (8, 6)],
  ],
  range: 9,
  leaps: 0.15,
);

/// How the tune of [style]'s synths goes.
TuneStyle tuneStyle(String style) => switch (style) {
  'Zaagphoric' || 'Euphoric hardstyle' || 'Hardstyle' => _anthem,
  'Frenchcore' ||
  'Terror' ||
  'Oldschool hardcore' ||
  'Happy hardcore' ||
  'Sped up' => _offbeat,
  'Slowtempo' || 'Zaag bounce' || 'Zaagahton' || 'Latin zaag' => _dembow,
  _ => _screech,
};

/// One note of a tune: in [bar] from [beat] on for [beats].
class TuneNote {
  final int bar;
  final double beat, beats;
  final int midi;
  const TuneNote(this.bar, this.beat, this.beats, this.midi);
}

/// What a bar of a phrase says: the motif's call, its reply, the call
/// turned towards a close, or the close itself.
enum _Say { call, reply, turn, half, close }

/// A tune of the user's own, as the start of one [writeTune] writes.
class TuneMotif {
  /// Its notes, by time and one at a time; [TuneNote.bar] counts from 0. A
  /// beat may lie off the grid: it stays where it was played.
  final List<TuneNote> notes;

  /// How long it is: 1, 2, 4 or 8 bars.
  final int bars;

  /// The root (pitch class) of the chord each of its bars was played over;
  /// empty: not known, its notes are only fitted to the chords.
  final List<int> roots;

  /// Whether it is only the start of a tune that goes its own way (else it
  /// comes back all through, with small changes in between).
  final bool free;
  const TuneMotif(
    this.notes,
    this.bars, {
    this.roots = const [],
    this.free = false,
  });
}

/// The bars [parts] (first bar, bar after the last) as [style]'s tune, the
/// same one in each. [chord] is the chord at a bar and beat. Notes lie from
/// [low] to at most [TuneStyle.range]
/// above it. The same [seed] writes the same tune. [land]: the bar the
/// whole edit lands in and the note it lands on (a pitch class): the tune
/// ends there, on that note from the bar's first beat. [theme]: written from
/// this tune instead of one of [style]'s own; [place] then says which bar
/// of the tune a song bar is (null: every part starts it again). [heard]:
/// what the song plays there; a note that would rub on it gives way to one the
/// song has, or is left out (not for a [theme], which is the user's).
List<TuneNote> writeTune({
  required Analysis a,
  required List<(int, int)> parts,
  required TuneStyle style,
  required int low,
  required int seed,
  required TuneChord Function(int bar, double beat) chord,
  (int, int)? land,
  TuneMotif? theme,
  int Function(int bar)? place,
  HeardNotes? heard,
}) {
  final bars = [
    for (final p in parts)
      if (p.$2 > p.$1 && (land == null || p.$1 < land.$1)) p,
  ];
  if (land != null && bars.isNotEmpty) {
    if (bars.last.$2 >= land.$1) {
      bars.last = (bars.last.$1, land.$1 + 1);
    } else {
      bars.add((land.$1, land.$1 + 1));
    }
  }
  if (bars.isEmpty) return const [];
  final high = low + style.range;

  // What each bar says. A part's last bar always closes.
  _Say say(int k, int len) {
    if (k == len - 1) return _Say.close;
    final x = k % style.phrase;
    if (style.phrase == 4) {
      return const [_Say.call, _Say.reply, _Say.call, _Say.close][x];
    }
    return const [
      _Say.call,
      _Say.reply,
      _Say.call,
      _Say.half,
      _Say.call,
      _Say.reply,
      _Say.turn,
      _Say.close,
    ][x];
  }

  final rnd = math.Random(seed & 0x7fffffff);
  // The motif over the first bar's chord, in [low]..[high].
  (TuneRhythm, List<int>, TuneRhythm, List<int>) motif() {
    final first = bars.first.$1;
    final notes = [
      for (var m = low; m <= high; m++)
        if (chord(first, 0).scale.contains(m % 12)) m,
    ];
    // (A short range may hold none of the chord's notes: any will do here,
    // [near] finds the chord's when it is said.)
    if (notes.isEmpty) notes.add(low);
    final r1 = style.call[rnd.nextInt(style.call.length)];
    final r2 = style.reply[rnd.nextInt(style.reply.length)];
    final starts = [
      for (var i = 0; i < notes.length; i++)
        if (chord(first, 0).has(notes[i])) i,
    ];
    if (starts.isEmpty) starts.addAll(List.generate(notes.length, (i) => i));
    var at = starts[rnd.nextInt(starts.length)];
    var leapt = 0;
    final line = <int>[];
    for (var i = 0; i < r1.length + r2.length; i++) {
      if (i > 0) {
        final d = rnd.nextDouble();
        int move;
        if (leapt != 0) {
          // After a leap it steps back.
          move = -leapt.sign;
        } else if (d < 0.18) {
          move = 0;
        } else if (d < 1 - style.leaps) {
          move = rnd.nextBool() ? 1 : -1;
        } else {
          move = (rnd.nextBool() ? 1 : -1) * (2 + rnd.nextInt(3));
        }
        if (at + move < 0 || at + move >= notes.length) move = -move;
        leapt = move.abs() >= 3 ? move : 0;
        at = (at + move).clamp(0, notes.length - 1);
      }
      line.add(notes[at]);
    }
    return (r1, line.sublist(0, r1.length), r2, line.sublist(r1.length));
  }

  // The note nearest [want] that [ok] allows (the lower of two as near).
  int near(int want, bool Function(int m) ok) {
    for (var d = 0; d <= 12; d++) {
      if (want - d >= low && ok(want - d)) return want - d;
      if (want + d <= high && ok(want + d)) return want + d;
    }
    // (None in the tune's range: the nearest just outside it.)
    for (var d = 0; d <= 12; d++) {
      if (ok(want + d)) return want + d;
      if (ok(want - d)) return want - d;
    }
    return want;
  }

  // [m] said over the song's own bars.
  List<TuneNote> spoken((TuneRhythm, List<int>, TuneRhythm, List<int>) m) {
    final out = <TuneNote>[];
    for (final (b0, b1) in bars) {
      for (var b = b0; b < b1; b++) {
        final what = say(b - b0, b1 - b0);
        void phrase(TuneRhythm r, List<int> line, {int lift = 0}) {
          for (var i = 0; i < r.length; i++) {
            final (s, len) = r[i];
            final c = chord(b, s / 4);
            // Long notes and the ones on the beat are the chord's; short
            // ones in between may pass.
            final strong = i == 0 || len >= 4 || s % 8 == 0;
            bool ok(int n) => len >= 6
                ? c.holds(n)
                : strong
                ? c.has(n)
                : c.scale.contains(n % 12);
            var midi = near(line[i] + lift, ok);
            // Where the motif moves, so does what the chord makes of it.
            if (i > 0 && midi == out.last.midi && line[i] != line[i - 1]) {
              final up = line[i] > line[i - 1];
              for (final way in [up, !up]) {
                final next = [
                  for (var d = 1; d <= 5; d++) midi + (way ? d : -d),
                ].where((n) => n >= low && n <= high && ok(n)).firstOrNull;
                if (next != null) {
                  midi = next;
                  break;
                }
              }
            }
            out.add(TuneNote(b, s / 4, len / 4, midi));
          }
        }

        final (r1, l1, r2, l2) = m;
        if (land != null && b == land.$1) {
          final from = out.isEmpty ? l1.first : out.last.midi;
          out.add(TuneNote(b, 0, 3.5, near(from, (x) => x % 12 == land.$2)));
          continue;
        }
        switch (what) {
          case _Say.call:
            phrase(r1, l1);
          case _Say.reply:
            phrase(r2, l2);
          case _Say.turn:
            // The call a third higher: the phrase's highest place.
            phrase(r1, l1, lift: 3);
          case _Say.half:
            // Open: the call's start, then a long note that is not home.
            // (A call of one note: the open note only.)
            final n = math.min(2, r1.length - 1);
            phrase(r1.sublist(0, n), l1.sublist(0, n));
            final from = r1[n].$1;
            final c = chord(b, from / 4);
            final open = near(
              l2.last,
              (x) => c.holds(x) && x % 12 != a.keyAt(b).root,
            );
            final len = math.max(1, math.min(8, 14 - from));
            out.add(TuneNote(b, from / 4, len / 4, open));
          case _Say.close:
            // Down to a resting note, held: home where the chord has it,
            // else the chord's root.
            final c = chord(b, 0);
            final home = c.holds(a.keyAt(b).root)
                ? a.keyAt(b).root
                : c.holds(c.root)
                ? c.root
                : c.tones.firstWhere(c.holds, orElse: () => c.kick);
            final before = out.isEmpty || out.last.bar < b0
                ? l1.first
                : out.last.midi;
            final from = r2.first.$1;
            final rest = near(before, (x) => x % 12 == home);
            // (A note on the way there, a step off, if there is time.)
            if ((before - rest).abs() > 2) {
              final way = near(
                rest + (before > rest ? 2 : -2),
                (x) => c.has(x) && x != rest,
              );
              out.add(TuneNote(b, from / 4, 1, way));
              out.add(TuneNote(b, from / 4 + 1, 2, rest));
            } else {
              out.add(TuneNote(b, from / 4, 2.5, rest));
            }
        }
      }
    }
    // A note between chord notes only passes: a step from the one before
    // and the one after, else it is the chord's too. (The note the edit
    // lands on is what it is: the song has stopped there.)
    for (var i = 0; i < out.length; i++) {
      if (land != null && out[i].bar == land.$1) continue;
      final n = out[i];
      final c = chord(n.bar, n.beat);
      if (c.has(n.midi)) continue;
      final before = i > 0 ? (out[i - 1].midi - n.midi).abs() : 9;
      final after = i + 1 < out.length ? (out[i + 1].midi - n.midi).abs() : 9;
      if (before <= 2 && after <= 2 && before + after > 0) continue;
      out[i] = TuneNote(n.bar, n.beat, n.beats, near(n.midi, c.has));
    }
    if (heard == null) return out;
    return _onHeard(out, heard, chord, low: low, high: high, land: land?.$1);
  }

  double score(List<TuneNote> t) {
    var v = 0.0;
    for (var i = 0; i < t.length; i++) {
      final n = t[i], pc = n.midi % 12;
      // On the song's own notes, and off the ones beside them.
      final top = a.barTopPcs.isEmpty
          ? const <int>[]
          : a.barTopPcs[n.bar.clamp(0, a.barTopPcs.length - 1)];
      final c = chord(n.bar, n.beat);
      if (top.contains(pc)) v += 0.5 * n.beats;
      if (_mod12(pc - c.kick) == 3) v -= 0.4 * n.beats;
      if (heard?.over(n.bar, n.beat, n.beats) case final on?) {
        v += (0.5 * on[pc] - HeardNotes.rubIn(on, pc)) * n.beats;
      }
      if (top.take(2).any((p) => _mod12(p - pc) == 1 || _mod12(pc - p) == 1)) {
        v -= (c.has(pc) ? 0.6 : 1.5) * n.beats;
      }
      if (i == 0 || t[i - 1].bar < n.bar - 1) continue;
      final d = n.midi - t[i - 1].midi;
      v += d == 0
          ? -0.3
          : d.abs() <= 2
          ? 0.35
          : d.abs() <= 5
          ? 0.1
          : d.abs() <= 7
          ? -0.2
          : -1;
      if (i > 1) {
        final e = t[i - 1].midi - t[i - 2].midi;
        if (d == 0 && e == 0) v -= 0.8;
        // Two leaps the same way.
        if (d.abs() > 4 && e.abs() > 4 && d.sign == e.sign) v -= 1;
      }
    }
    if (t.isEmpty) return double.negativeInfinity;
    v /= t.length;
    // A shape: some height, one place that is the highest, not one note.
    final midis = [for (final n in t) n.midi];
    final span = midis.reduce(math.max) - midis.reduce(math.min);
    if (span < 5) v -= 0.6;
    final kinds = midis.toSet().length;
    if (kinds < 4) v -= 0.5;
    if (kinds > 8) v -= 0.3;
    return v;
  }

  if (theme != null && theme.notes.isNotEmpty) {
    return _fromTheme(
      theme,
      a: a,
      parts: bars,
      style: style,
      low: low,
      high: high,
      seed: seed & 0x7fffffff,
      chord: chord,
      land: land,
      place: place,
      score: score,
    );
  }
  // (Twenty-four motifs: enough for a good one, few enough that each take
  // finds its own.)
  var best = const <TuneNote>[];
  var most = double.negativeInfinity;
  for (var i = 0; i < 24; i++) {
    final t = spoken(motif());
    final v = score(t);
    if (v > most) {
      most = v;
      best = t;
    }
  }
  return best;
}

/// [tune] with every note that rubs on what the song plays right there (see
/// [HeardNotes.rub]) moved to the nearest one the song has, or left out where
/// there is none. [land]: the bar the edit lands in, which stays.
List<TuneNote> _onHeard(
  List<TuneNote> tune,
  HeardNotes heard,
  TuneChord Function(int bar, double beat) chord, {
  required int low,
  required int high,
  int? land,
}) {
  final out = <TuneNote>[];
  for (final (i, n) in tune.indexed) {
    final on = n.bar == land ? null : heard.over(n.bar, n.beat, n.beats);
    if (on == null || HeardNotes.rubIn(on, n.midi) < kHeardRub) {
      out.add(n);
      continue;
    }
    final c = chord(n.bar, n.beat);
    var best = -1;
    var least = double.infinity;
    for (var m = n.midi - 5; m <= n.midi + 5; m++) {
      if (m < low - 2 || m > high + 2) continue;
      final pc = _mod12(m);
      // (Nor on the kick, a semitone or a tritone off.)
      if (HeardNotes.rubIn(on, pc) >= 0.5 * kHeardRub ||
          const {1, 6, 11}.contains(_mod12(pc - c.kick)) ||
          on[pc] < kHeardOwn && !c.has(pc)) {
        continue;
      }
      var v = (m - n.midi).abs() - 2 * on[pc];
      if (!c.has(pc)) v += 0.5;
      if (n.beats >= 1.5 && _mod12(pc - c.kick) == 3) v += 2;
      // (Where the line moved it still should.)
      if (i > 0 &&
          out.isNotEmpty &&
          tune[i - 1].midi != n.midi &&
          out.last.midi == m) {
        v += 1.5;
      }
      if (v < least) {
        least = v;
        best = m;
      }
    }
    if (best >= 0) out.add(TuneNote(n.bar, n.beat, n.beats, best));
  }
  return out;
}

/// The notes [line] wants, moved as little as it takes onto the chords of
/// the song: every note on one the bar's chord or key has, long ones where
/// they may rest, and the line still goes up, down and stays where it did.
/// [root]: the root of the chord it was played over; the whole line may
/// move along with the chord's (null: it stays about where it is). Notes
/// keep to [low]..[high], two semitones past it at most. [after]: the note
/// before the line
/// as it plays, and as it was wanted. [strict]: a long note must rest (else
/// it rather does). [end]: what the last note has to be.
List<int> fitTune(
  List<TuneNote> line, {
  required TuneChord Function(int bar, double beat) chord,
  required int low,
  required int high,
  int? root,
  (int, int)? after,
  bool strict = true,
  bool Function(int midi)? end,
}) {
  if (line.isEmpty) return const [];
  // How a step of [d] semitones stands in for one of [want].
  double step(int d, int want) {
    if (want == 0) return d == 0 ? 0 : 5 + 0.5 * d.abs();
    if (d == 0) return 5;
    return (d.sign != want.sign ? 10 : 0) + 0.5 * (d - want).abs();
  }

  // The notes each one may be, and what being it costs.
  (double, List<int>) best(int shift) {
    var costs = <double>[];
    var midis = <int>[];
    final from = <List<int>>[], all = <List<int>>[];
    for (var i = 0; i < line.length; i++) {
      final n = line[i], c = chord(n.bar, n.beat.clamp(0.0, 3.99));
      final want = n.midi + shift;
      final long = n.beats >= 1.5 - 1e-6;
      final x = n.beat - n.beat.roundToDouble();
      final strong =
          i == 0 || n.beats >= 1 - 1e-6 || (x.abs() < 0.06 && n.beat % 2 < 1);
      final last = i == line.length - 1 ? end : null;
      final next = <int>[];
      final own = <double>[];
      // (A line that leaves the range is looked for at its edge.)
      final mid = want.clamp(low, high);
      for (var m = mid - 11; m <= mid + 11; m++) {
        if (m < low - 2 || m > high + 2) continue;
        final pc = _mod12(m);
        if (last != null ? !last(m) : !c.scale.contains(pc) && !c.has(pc)) {
          continue;
        }
        var v = 0.35 * (m - want).abs();
        if (m < low) v += 2.0 * (low - m);
        if (m > high) v += 2.0 * (m - high);
        if (long && !c.holds(m)) {
          if (strict && last == null) continue;
          v += 3;
        } else if (strong && !c.has(m)) {
          v += strict ? 2 : 1.5;
        }
        next.add(m);
        own.add(v);
      }
      if (next.isEmpty) {
        next.add(mid);
        own.add(20);
      }
      final sums = <double>[];
      final back = <int>[];
      for (var j = 0; j < next.length; j++) {
        if (i == 0) {
          // (Across a bar line only the way it goes counts, and less.)
          final s = after == null
              ? 0.0
              : 0.2 * step(next[j] - after.$1, n.midi - after.$2);
          sums.add(own[j] + s);
          back.add(-1);
          continue;
        }
        final want = n.midi - line[i - 1].midi;
        var top = double.infinity, at = 0;
        for (var k = 0; k < midis.length; k++) {
          final v = costs[k] + step(next[j] - midis[k], want);
          if (v < top - 1e-9) {
            top = v;
            at = k;
          }
        }
        sums.add(top + own[j]);
        back.add(at);
      }
      costs = sums;
      midis = next;
      from.add(back);
      all.add(next);
    }
    var at = 0;
    for (var k = 1; k < costs.length; k++) {
      if (costs[k] < costs[at] - 1e-9) at = k;
    }
    final cost = costs[at] + 0.1 * shift.abs();
    final out = List<int>.filled(line.length, 0);
    for (var i = line.length - 1; i >= 0; i--) {
      out[i] = all[i][at];
      at = from[i][at];
    }
    return (cost, out);
  }

  var (cost, out) = best(0);
  final move = root == null ? 0 : _mod12(chord(line.first.bar, 0).root - root);
  if (move != 0) {
    for (final shift in [move, move - 12]) {
      final (v, notes) = best(shift);
      if (v < cost - 1e-9) {
        cost = v;
        out = notes;
      }
    }
  }
  return out;
}

/// How many ways an answer to the user's bar can go (see [_answer]).
const _kAnswers = 5;

/// [bar] of a tune answered, in [way]: the same start or the same rhythm,
/// and another end. Its notes are only wanted: [fitTune] puts them on the
/// chords.
List<TuneNote> _answer(List<TuneNote> bar, int way) {
  TuneNote up(TuneNote n, int d) =>
      TuneNote(n.bar, n.beat, n.beats, n.midi + d);
  // The bar's second half first.
  List<TuneNote> turned() {
    final out = [
      for (final n in bar) TuneNote(n.bar, (n.beat + 2) % 4, n.beats, n.midi),
    ]..sort((x, y) => x.beat.compareTo(y.beat));
    return _oneByOne(out);
  }

  if (bar.length == 1) {
    final n = bar.first;
    return switch (way) {
      0 => [up(n, 3)],
      1 => [up(n, -3)],
      2 when n.beats >= 0.5 => [
        TuneNote(n.bar, n.beat, n.beats / 2, n.midi),
        TuneNote(n.bar, n.beat + n.beats / 2, n.beats / 2, n.midi + 2),
      ],
      3 => [up(n, 5)],
      _ => turned(),
    };
  }
  final half = (bar.length / 2).ceil();
  final pivot = bar[half - 1].midi;
  return switch (way) {
    // It goes the other way.
    0 => [
      ...bar.take(half),
      for (final n in bar.skip(half))
        TuneNote(
          n.bar,
          n.beat,
          n.beats,
          n.midi == pivot ? pivot - 2 : 2 * pivot - n.midi,
        ),
    ],
    // The same, its end higher.
    1 => [...bar.take(half), for (final n in bar.skip(half)) up(n, 4)],
    // It stops halfway, on a longer note.
    2 => [
      ...bar.take(half),
      TuneNote(
        bar[half].bar,
        bar[half].beat,
        math.max(bar[half].beats, math.min(1.5, 3.75 - bar[half].beat)),
        pivot + (bar.last.midi >= pivot ? -2 : 3),
      ),
    ],
    // All of it a third lower.
    3 => [for (final n in bar) up(n, -3)],
    _ => turned(),
  };
}

/// [notes] (by time) with each one ended where the next begins.
List<TuneNote> _oneByOne(List<TuneNote> notes) => [
  for (var i = 0; i < notes.length; i++)
    if (i + 1 == notes.length || notes[i + 1].beat - notes[i].beat > 0.05)
      TuneNote(
        notes[i].bar,
        notes[i].beat,
        math.min(
          notes[i].beats,
          (i + 1 < notes.length ? notes[i + 1].beat : 4) - notes[i].beat,
        ),
        notes[i].midi,
      ),
];

/// A bar of [bar]'s notes made into something of its own, for a free tune.
List<TuneNote> _vary(List<TuneNote> bar, TuneStyle style, math.Random rnd) {
  final up = (rnd.nextBool() ? 1 : -1) * (2 + rnd.nextInt(4));
  switch (rnd.nextInt(6)) {
    case 0:
      // Upside down.
      return [
        for (final n in bar)
          TuneNote(n.bar, n.beat, n.beats, 2 * bar.first.midi - n.midi),
      ];
    case 1:
      // Its first half twice, the second time on another step.
      final half = [
        for (final n in bar)
          if (n.beat < 2) n,
      ];
      if (half.isEmpty) return _answer(bar, 4);
      return _oneByOne([
        ...half,
        for (final n in half) TuneNote(n.bar, n.beat + 2, n.beats, n.midi + up),
      ]);
    case 2:
      // Its long notes in two, the second a step on.
      final out = <TuneNote>[];
      for (final n in bar) {
        if (n.beats < 0.75 || out.length > 8) {
          out.add(n);
          continue;
        }
        final cut = n.beats >= 1.5 ? 0.5 * (n.beats / 0.5).floor() - 0.5 : 0.5;
        out
          ..add(TuneNote(n.bar, n.beat, cut, n.midi))
          ..add(
            TuneNote(n.bar, n.beat + cut, n.beats - cut, n.midi + up.sign * 2),
          );
      }
      return out;
    case 3:
      // Its notes, over a rhythm of the style's own.
      final r = style.reply[rnd.nextInt(style.reply.length)];
      return [
        for (var i = 0; i < r.length; i++)
          TuneNote(
            bar.first.bar,
            r[i].$1 / 4,
            r[i].$2 / 4,
            bar[i % bar.length].midi + (i < bar.length ? 0 : up),
          ),
      ];
    case 4:
      return [
        for (final n in bar) TuneNote(n.bar, n.beat, n.beats, n.midi + up),
      ];
    default:
      return _answer(bar, rnd.nextInt(_kAnswers));
  }
}

/// [theme] said over the song's own bars: it comes back all through, its
/// second half is answered, the middle of a phrase stays open and its end
/// rests. A free one is only a phrase's first bar, and [_vary] goes on from
/// there. See [writeTune].
List<TuneNote> _fromTheme(
  TuneMotif theme, {
  required Analysis a,
  required List<(int, int)> parts,
  required TuneStyle style,
  required int low,
  required int high,
  required int seed,
  required TuneChord Function(int bar, double beat) chord,
  required (int, int)? land,
  required int Function(int bar)? place,
  required double Function(List<TuneNote> t) score,
}) {
  for (final n in theme.notes) {
    low = math.min(low, n.midi);
    high = math.max(high, n.midi);
  }
  final long = theme.bars;
  final own = [
    for (var i = 0; i < long; i++)
      _oneByOne([
        for (final n in theme.notes)
          if (n.bar == i && n.beat < 3.95)
            TuneNote(0, math.max(0.0, n.beat), math.max(0.1, n.beats), n.midi),
      ]),
  ];
  final first = own.indexWhere((b) => b.isNotEmpty);
  if (first < 0) return const [];
  // (One or two notes are no tune yet: the answers take a rhythm of the
  // style's.)
  final few = theme.notes.length <= 2;
  List<TuneNote> answer(List<TuneNote> bar, int way) {
    if (!few) return _answer(bar, way);
    const turns = [
      [0, 2, 3, 2],
      [0, -2, -3, -2],
      [0, 3, 2, 5],
      [0, 5, 3, 2],
      [0, -3, 2, 0],
    ];
    final r = style.reply[way % style.reply.length];
    return [
      for (var i = 0; i < r.length; i++)
        TuneNote(
          0,
          r[i].$1 / 4,
          r[i].$2 / 4,
          bar.first.midi + turns[way % turns.length][i % 4],
        ),
    ];
  }

  // A bar that ends on a long note: the user's own when [mine] and it has
  // one, else its notes up to the beat [until], then the note.
  List<TuneNote> ended(
    List<TuneNote> bar, {
    required bool mine,
    required double until,
    required int turn,
  }) {
    if (mine && bar.last.beats >= 1) return bar;
    final from =
        [
          for (final n in bar)
            if (n.beat >= until - 1e-6 && n.beat <= until + 0.5) n.beat,
        ].firstOrNull ??
        until;
    final start = _oneByOne([
      for (final n in bar)
        if (n.beat < from - 0.05)
          TuneNote(0, n.beat, math.min(n.beats, from - n.beat), n.midi),
    ]);
    final before = start.isEmpty ? bar.first.midi : start.last.midi;
    return [
      ...start,
      TuneNote(0, from, math.min(2.25, 4 - from), before + turn),
    ];
  }

  final span = long == 8 ? 16 : 8;
  _Say say(int k, bool last) {
    final x = k % span;
    if (last || x == span - 1) return _Say.close;
    if (long == 8) {
      return x == 7
          ? _Say.half
          : x == 13
          ? _Say.reply
          : x == 14
          ? _Say.turn
          : _Say.call;
    }
    return switch (x) {
      3 => style.phrase == 4 ? _Say.close : _Say.half,
      1 when long == 1 => _Say.reply,
      5 => _Say.reply,
      6 => _Say.turn,
      _ => _Say.call,
    };
  }

  final rnd = math.Random(seed);
  List<TuneNote> varied(List<TuneNote> bar) =>
      _vary(few ? answer(bar, rnd.nextInt(_kAnswers)) : bar, style, rnd);
  List<TuneNote> written(bool free) {
    // Which way everything goes. (Counted off the seed, so that the next
    // one always differs.)
    final way = free ? rnd.nextInt(_kAnswers) : seed % _kAnswers;
    final shut = free ? rnd.nextInt(3) : seed % 3;
    final open = free ? rnd.nextInt(3) : (seed ~/ 3) % 3;
    final lift = const [3, 4, -3][free ? rnd.nextInt(3) : (seed ~/ 2) % 3];
    // A free tune's own bars, by their place in two phrases.
    final made = <int, List<TuneNote>>{};
    final out = <TuneNote>[];
    for (final (b0, b1) in parts) {
      (int, int)? after;
      for (var b = b0; b < b1; b++) {
        if (land != null && b == land.$1) {
          final from = after?.$1 ?? own[first].first.midi;
          var to = from;
          for (var d = 0; d <= 6; d++) {
            if (_mod12(from - d) == land.$2) to = from - d;
            if (_mod12(from + d) == land.$2) to = from + d;
          }
          out.add(TuneNote(b, 0, 3.5, to));
          continue;
        }
        final k = place?.call(b) ?? b - b0;
        final src = k % long;
        final mine = own[src].isEmpty ? own[first] : own[src];
        final from = own[src].isEmpty ? first : src;
        final what = say(k, b == b1 - 1);
        List<TuneNote> line;
        bool Function(int m)? end;
        switch (what) {
          case _Say.call:
            line = own[src].isEmpty ? answer(mine, way + 1) : mine;
            // (Free: only where a half phrase starts is it the user's.)
            if (free && k % 4 != 0) {
              line = made[k % (2 * span)] ??= varied(mine);
            }
          case _Say.reply:
            line = free
                ? made[k % (2 * span)] ??= varied(mine)
                : answer(mine, (way + k ~/ span + (k % 4 == 1 ? 0 : 2)) % 5);
          case _Say.turn:
            final by = mine.map((n) => n.midi).reduce(math.max) + lift > high
                ? -3
                : lift;
            line = [
              for (final n in mine) TuneNote(0, n.beat, n.beats, n.midi + by),
            ];
          case _Say.half:
            // Open: on a note that is not home.
            line = ended(
              mine,
              mine: open != 2,
              until: 2,
              turn: const [2, -2, 4][open],
            );
            final at = line.last.beat;
            final c = chord(b, at);
            final home = a.keyAt(b).root;
            final can = c.tones.any((t) => t != home && c.holds(t));
            end = (m) => c.holds(m) && (!can || _mod12(m) != home);
          case _Say.close:
            // A resting note: home where the chord has it, else its root.
            line = ended(
              mine,
              mine: shut != 2,
              until: shut == 0 ? 1 : 2,
              turn: const [-2, 2, 0][shut],
            );
            final c = chord(b, line.last.beat);
            final home = c.holds(a.keyAt(b).root)
                ? a.keyAt(b).root
                : c.holds(c.root)
                ? c.root
                : c.tones.firstWhere(c.holds, orElse: () => c.kick);
            end = (m) => _mod12(m) == home;
        }
        final here = [
          for (final n in line) TuneNote(b, n.beat, n.beats, n.midi),
        ];
        final midis = fitTune(
          here,
          chord: chord,
          low: low,
          high: high,
          root: from < theme.roots.length ? theme.roots[from] : null,
          after: after,
          end: end,
        );
        for (var i = 0; i < here.length; i++) {
          out.add(TuneNote(b, here[i].beat, here[i].beats, midis[i]));
        }
        after = (midis.last, here.last.midi);
      }
    }
    return out;
  }

  if (!theme.free) return written(false);
  // (A few of them, and the one that sits best on the song.)
  var best = const <TuneNote>[];
  var most = double.negativeInfinity;
  for (var i = 0; i < 4; i++) {
    final t = written(true);
    final v = score(t);
    if (v > most) {
      most = v;
      best = t;
    }
  }
  return best;
}
