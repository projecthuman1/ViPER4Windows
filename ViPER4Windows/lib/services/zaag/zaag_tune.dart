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

/// The bars [parts] (first bar, bar after the last) as [style]'s tune, the
/// same one in each. [chord] is the chord at a bar and beat, [kick] the
/// Notes lie from [low] to at most [TuneStyle.range]
/// above it. The same [seed] writes the same tune. [land]: the bar the
/// whole edit lands in and the note it lands on (a pitch class): the tune
/// ends there, on that note from the bar's first beat.
List<TuneNote> writeTune({
  required Analysis a,
  required List<(int, int)> parts,
  required TuneStyle style,
  required int low,
  required int seed,
  required TuneChord Function(int bar, double beat) chord,
  (int, int)? land,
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
    final r1 = style.call[rnd.nextInt(style.call.length)];
    final r2 = style.reply[rnd.nextInt(style.reply.length)];
    final starts = [
      for (var i = 0; i < notes.length; i++)
        if (chord(first, 0).has(notes[i])) i,
    ];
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
            final n = math.max(1, math.min(2, r1.length - 1));
            phrase(r1.sublist(0, n), l1.sublist(0, n));
            final from = r1[n].$1;
            final c = chord(b, from / 4);
            final open = near(
              l2.last,
              (x) => c.holds(x) && x % 12 != a.keyAt(b).root,
            );
            out.add(TuneNote(b, from / 4, math.min(8, 14 - from) / 4, open));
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
    return out;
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
