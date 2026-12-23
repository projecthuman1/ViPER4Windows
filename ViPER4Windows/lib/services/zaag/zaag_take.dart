// What the user plays on the Zaagify editor's keyboard: takes of kicks
// (a tap: a short kick, held: a long one) or of melody notes. A take keeps
// the notes as they were played, in song beats from the first downbeat; how
// they land in the edit (on the beat, in the key) can be changed after.
// Plain values: they are saved with the edits ([ZaagEdits.takes]) and cross
// into the render isolate as JSON. What sounds is what they were written to:
// kick edits ([KickEdit.take]) and added notes ([AddedNote.take]).

import 'dart:math' as math;

import 'zaag_high.dart' show HighTone;
import 'zaag_melody.dart' show RemixSound;

/// What a take holds.
enum TakeKind {
  kicks('Kicks'),
  melody('Melody');

  final String label;
  const TakeKind(this.label);
}

/// How near the beat a take's notes are put.
enum TakeTidy {
  off('As I played it', 'Every note stays exactly where you played it'),
  gentle('A little', 'Every note goes half the way to the beat'),
  tight('On the beat', 'Every note goes exactly on the beat');

  final String label, help;
  const TakeTidy(this.label, this.help);
}

/// How near a re-created part stays to what the user played.
enum RecreateHow {
  exact('Just like I played it', 'Your notes, moved to the song\'s chords'),
  close(
    'Inspired by it',
    'Your notes come back, with answers and small changes in between',
  ),
  free('Surprise me', 'Your rhythm and tune as a start, more of its own');

  final String label, help;
  const RecreateHow(this.label, this.help);
}

/// [TakeNote.midi] of a kick on the song's own note, whatever it is there.
const kSongNote = -1;

/// The take number of notes and kicks "Re-create" wrote.
const kRecreated = -1;

/// The shortest long kick, song beats.
const kShortestLong = 0.75;

/// Whether a key held for [beats] (of [beatSec] seconds) plays a long kick:
/// more than half a beat, and more than a quick tap at any tempo.
bool heldLong(double beats, double beatSec) =>
    beats > 0.5 && beats * beatSec > 0.22;

/// A note as it was played: [pos] song beats from the first downbeat,
/// [beats] how long the key was down, [midi] its key ([kSongNote]: the
/// song's own note, a kick only).
class TakeNote {
  final double pos, beats;
  final int midi;

  /// Held for a long kick, however its length was put on the beat after
  /// (only what [tidyNotes] gives back knows it).
  final bool long;
  const TakeNote(this.pos, this.beats, this.midi, {this.long = false});

  double get end => pos + beats;

  List<num> toJson() => [pos, beats, midi];

  static TakeNote? fromJson(Object? j) {
    if (j is! List || j.length < 3 || j.any((v) => v is! num || !v.isFinite)) {
      return null;
    }
    final midi = (j[2] as num).toInt();
    return TakeNote(
      (j[0] as num).toDouble(),
      (j[1] as num).toDouble().clamp(0.0, 64.0),
      midi < 0 ? kSongNote : midi.clamp(24, 108),
    );
  }

  @override
  String toString() => '$midi@${pos.toStringAsFixed(2)}+$beats';
}

/// One recording.
class Take {
  final int id; // 1, 2, ...
  final TakeKind kind;
  final List<TakeNote> notes; // as played, by time
  final TakeTidy tidy;

  /// Notes off the key of their bar go to the nearest one in it.
  final bool inKey;

  /// Taken out of the edit, but kept.
  final bool muted;

  /// Only the user's own notes play in its bars: the kicks (or the added
  /// melody) Zaagify made there are out.
  final bool alone;

  /// The song bars in it the user gave back: Zaagify's own play there again.
  final Set<int> out;

  /// Melody: its sound (null: the melody's own).
  final RemixSound? sound;

  /// Kicks: the synth its long kicks sing with.
  final HighTone high;

  const Take({
    required this.id,
    required this.kind,
    required this.notes,
    this.tidy = TakeTidy.tight,
    this.inKey = true,
    this.muted = false,
    this.alone = true,
    this.out = const {},
    this.sound,
    this.high = HighTone.none,
  });

  /// The song bars it plays in: [from, to), whole bars from its first note's
  /// to its last one's end.
  (int, int) get bars {
    if (notes.isEmpty) return (0, 0);
    var a = double.infinity, b = 0.0;
    for (final n in notes) {
      a = math.min(a, n.pos);
      b = math.max(b, n.end);
    }
    // (A note a hair early belongs to the bar it was meant for; one that
    // rings a little into the next bar doesn't make that bar its own.)
    final from = ((a + 0.2) / 4).floor();
    return (from, math.max(from + 1, ((b - 0.3) / 4).ceil()));
  }

  /// Without its notes in the bars that are given [back] (null: none is
  /// left).
  Take? without(bool Function(int bar) back) {
    final left = [
      for (final n in notes)
        if (!back(((n.pos + 0.125) / 4).floor())) n,
    ];
    if (left.isEmpty) return null;
    final (from, to) = bars;
    return copyWith(
      notes: left,
      out: {
        ...out,
        for (var b = from; b < to; b++)
          if (back(b)) b,
      },
    );
  }

  Take copyWith({
    int? id,
    List<TakeNote>? notes,
    TakeTidy? tidy,
    bool? inKey,
    bool? muted,
    bool? alone,
    Set<int>? out,
    RemixSound? Function()? sound,
    HighTone? high,
  }) => Take(
    id: id ?? this.id,
    kind: kind,
    notes: notes ?? this.notes,
    tidy: tidy ?? this.tidy,
    inKey: inKey ?? this.inKey,
    muted: muted ?? this.muted,
    alone: alone ?? this.alone,
    out: out ?? this.out,
    sound: sound == null ? this.sound : sound(),
    high: high ?? this.high,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'n': [for (final n in notes) n.toJson()],
    'tidy': tidy.name,
    if (!inKey) 'free': 1,
    if (muted) 'mute': 1,
    if (!alone) 'with': 1,
    if (out.isNotEmpty) 'out': [...out]..sort(),
    if (sound != null) 'sound': sound!.name,
    if (high != HighTone.none) 'high': high.name,
  };

  /// null for anything that can't be read.
  static Take? fromJson(Object? j) {
    if (j is! Map || j['id'] is! int || j['n'] is! List) return null;
    final id = j['id'] as int;
    if (id <= 0) return null;
    final notes = [for (final n in j['n'] as List) ?TakeNote.fromJson(n)]
      ..sort((x, y) => x.pos.compareTo(y.pos));
    if (notes.isEmpty) return null;
    T named<T extends Enum>(List<T> v, Object? n, T or) {
      for (final x in v) {
        if (x.name == n) return x;
      }
      return or;
    }

    RemixSound? sound;
    for (final s in RemixSound.values) {
      if (s.name == j['sound']) sound = s;
    }
    return Take(
      id: id,
      kind: named(TakeKind.values, j['kind'], TakeKind.kicks),
      notes: notes,
      tidy: named(TakeTidy.values, j['tidy'], TakeTidy.tight),
      inKey: j['free'] != 1,
      muted: j['mute'] == 1,
      alone: j['with'] != 1,
      out: j['out'] is List
          ? {
              for (final b in j['out'] as List)
                if (b is int) b,
            }
          : const {},
      sound: sound,
      high: named(HighTone.values, j['high'], HighTone.none),
    );
  }
}

/// [notes] put [tidy] near the grid of [grid] beats (or the one [gridAt]
/// gives for a place in the song), by time. [mono]: one note at a time, each
/// ends where the next begins (kicks); else only notes of the same key do.
/// Two notes on one spot of the same key (one voice: of any key) become the
/// later one. No note is shorter than half the grid. [long]: whether a note
/// was held for a long kick (see [TakeNote.long]).
List<TakeNote> tidyNotes(
  List<TakeNote> notes, {
  required TakeTidy tidy,
  double grid = 0.25,
  double Function(double pos)? gridAt,
  bool mono = false,
  bool Function(TakeNote n)? long,
}) {
  double to(double x, double g) => switch (tidy) {
    TakeTidy.off => x,
    TakeTidy.gentle => x + 0.5 * ((x / g).round() * g - x),
    TakeTidy.tight => (x / g).round() * g,
  };

  final out = <TakeNote>[];
  for (final n in [...notes]..sort((x, y) => x.pos.compareTo(y.pos))) {
    final g = gridAt?.call(n.pos) ?? grid;
    final pos = to(n.pos, g);
    if (pos < 0) continue;
    // (The length as it was held: only its end goes to the grid.)
    final beats = math.max(g / 2, to(n.pos + n.beats, g) - pos);
    out.removeWhere(
      (o) => (o.pos - pos).abs() < g / 4 && (mono || o.midi == n.midi),
    );
    out.add(TakeNote(pos, beats, n.midi, long: long?.call(n) ?? false));
  }
  out.sort((x, y) => x.pos.compareTo(y.pos));
  for (var i = 0; i < out.length; i++) {
    for (var j = i + 1; j < out.length; j++) {
      if (!mono && out[j].midi != out[i].midi) continue;
      if (out[i].end > out[j].pos) {
        out[i] = TakeNote(
          out[i].pos,
          out[j].pos - out[i].pos,
          out[i].midi,
          long: out[i].long,
        );
      }
      break;
    }
  }
  return out;
}
