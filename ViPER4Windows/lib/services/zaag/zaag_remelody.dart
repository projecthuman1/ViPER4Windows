// "Re-create from my notes": the melody the user played on the editor's
// keyboard, written on over the rest of the song. It comes back over the
// song's own chords and the kicks' notes ([songChords]), as it was played
// or developed ([RecreateHow]), as added notes ([AddedNote]) like the ones
// a recording makes. Plain values in and out, no audio: the editor plays
// the result at once.

import 'dart:math' as math;

import 'zaag_analysis.dart';
import 'zaag_key.dart' show majorSteps, minorSteps;
import 'zaag_melody.dart' show RemixSound;
import 'zaag_remix.dart';
import 'zaag_remix_notes.dart';
import 'zaag_render.dart' show ZaagPlan;
import 'zaag_take.dart';
import 'zaag_tune.dart';

/// Notes struck together: the top one, and the ones under it.
class PhraseNote {
  /// Where in the phrase, song beats (a note played a hair early may start
  /// just before 0), and how long its key was down.
  final double at, beats;
  final int midi;
  final List<TakeNote> under; // the highest first
  const PhraseNote(this.at, this.beats, this.midi, [this.under = const []]);

  /// Its bar of the phrase, and the beat in it.
  int get bar => ((at + _early) / 4).floor();
  double get beat => at - 4 * bar;
}

/// A note this many beats early belongs to the bar it was meant for (as in
/// [Take.bars]).
const _early = 0.2;

/// The shortest note written, seconds.
const _shortest = 0.06;

/// Where a melody sits best, MIDI: over the low cut every melody gets, and
/// under where it only whistles.
const kMelodyLow = 57, kMelodyHigh = 86;

/// What the user played as one phrase: how long it really is, and its notes
/// once.
class UserPhrase {
  /// The song bar it starts in, and how many bars were played.
  final int first, played;

  /// How long it is: 1, 2, 4 or 8 bars. A loop played four times is one
  /// loop; three bars and a rest are four.
  final int bars;
  final List<PhraseNote> notes;
  const UserPhrase(this.first, this.played, this.bars, this.notes);

  int get low => notes.fold(
    127,
    (m, n) => math.min(m, n.under.isEmpty ? n.midi : n.under.last.midi),
  );
  int get high => notes.fold(0, (m, n) => math.max(m, n.midi));

  /// null when there is nothing to go by.
  static UserPhrase? of(List<TakeNote> played) {
    final notes = [
      for (final n in played)
        // (Before the first bar there is nothing to be a hair early for.)
        if (n.midi > 0 &&
            n.pos.isFinite &&
            n.beats.isFinite &&
            n.pos >= -_early)
          n,
    ]..sort((x, y) => x.pos.compareTo(y.pos));
    if (notes.isEmpty) return null;
    final first = math.max(0, ((notes.first.pos + _early) / 4).floor());

    // Notes struck together are one note of the tune, its top one.
    final all = <PhraseNote>[];
    for (var i = 0; i < notes.length;) {
      var j = i + 1;
      while (j < notes.length && notes[j].pos - notes[i].pos < 0.06) {
        j++;
      }
      final chord = notes.sublist(i, j)
        ..sort((x, y) => y.midi.compareTo(x.midi));
      final top = chord.first;
      all.add(
        PhraseNote(top.pos - 4 * first, top.beats, top.midi, [
          for (final n in chord.skip(1))
            if (n.midi != top.midi) n,
        ]),
      );
      i = j;
    }
    // (A last note held on makes the phrase as long as it was held.)
    final stop = all.fold(0.0, (m, n) => math.max(m, n.at + n.beats));
    final count = math.max(all.last.bar + 1, ((stop - 0.3) / 4).ceil());
    final bars = [for (var b = 0; b < count; b++) const <PhraseNote>[]];
    for (final n in all) {
      if (bars[n.bar].isEmpty) bars[n.bar] = [];
      bars[n.bar].add(n);
    }
    final long = _length(bars);

    // Its notes once. A phrase of 8 that stops early goes on with the bars
    // four before (a whole half of nothing is no phrase).
    final out = <PhraseNote>[
      for (var b = 0; b < long; b++)
        if (b < bars.length)
          ...bars[b]
        else if (long == 8)
          for (final n in bars[b - 4])
            PhraseNote(n.at + 16, n.beats, n.midi, n.under),
    ];
    // (All of it moves by octaves, never one note; where it can be heard
    // well it stays where it was played.)
    final low = out.fold(
      127,
      (m, n) => math.min(m, n.under.isEmpty ? n.midi : n.under.last.midi),
    );
    final high = out.fold(0, (m, n) => math.max(m, n.midi));
    var up = 0;
    num most = double.infinity;
    final fine = low >= kMelodyLow - 7 && high <= kMelodyHigh + 7;
    for (final o in [
      0,
      if (!fine) ...const [12, -12, 24, -24, 36, -36, 48, -48],
    ]) {
      final v =
          math.max(0, kMelodyLow - (low + o)) +
          math.max(0, high + o - kMelodyHigh);
      if (v < most) {
        most = v;
        up = o;
      }
    }
    return UserPhrase(first, bars.length, long, [
      for (final n in out)
        PhraseNote(n.at, n.beats, n.midi + up, [
          for (final u in n.under) TakeNote(u.pos, u.beats, u.midi + up),
        ]),
    ]);
  }

  /// How long the phrase in [bars] is.
  static int _length(List<List<PhraseNote>> bars) {
    var n = bars.length;
    // (One last note on the next bar's first beat ends a phrase of 2, 4 or
    // 8 bars: it is not a bar more. A slow tune of a note a bar is.)
    final before = bars.take(n - 1).fold(0, (s, b) => s + b.length);
    if ((n == 3 || n == 5 || n == 9) &&
        before >= 2 * (n - 1) &&
        bars.last.length == 1 &&
        bars.last.first.beat < 0.5) {
      n--;
    }
    // Played over and over: once.
    for (final p in const [1, 2, 4, 8]) {
      if (p >= n) break;
      var same = 0, of = 0;
      for (var b = p; b < n; b++) {
        final was = bars[b - p], now = bars[b];
        if (now.isEmpty && was.isEmpty) continue;
        // (The last bar may stop short.)
        final to = b == n - 1 && now.isNotEmpty ? now.last.beat + 0.1 : 4.0;
        final old = [
          for (final x in was)
            if (x.beat <= to) x,
        ];
        of += math.max(now.length, old.length);
        for (final x in now) {
          if (old.any(
            (o) => o.midi == x.midi && (o.beat - x.beat).abs() < 0.13,
          )) {
            same++;
          }
        }
      }
      if (of > 0 && same >= 0.8 * of) return p;
    }
    return const [1, 2, 4].firstWhere((p) => p >= n, orElse: () => 8);
  }
}

/// The melody of [notes] (tidied, on MIDI keys) written over the song bars
/// [spans] ([from, to) each; a new one starts the phrase again), without
/// the bars [keep], where what the user played stays as it is. It follows
/// the chords of [a] and the kicks of [plan], and waits where a long kick
/// sings high, but for the bars the user played in. [style]: whose tunes a
/// freer one leans on. The same [seed] writes the same notes; the next one
/// writes others (not in [RecreateHow.exact], which has nothing to
/// choose). The notes play [sound] and are numbered from [firstId].
///
/// Empty when there is nothing to play or no bar to play it in.
List<AddedNote> recreateMelody({
  required Analysis a,
  required ZaagPlan plan,
  required String style,
  required List<TakeNote> notes,
  required List<(int, int)> spans,
  required Set<int> keep,
  required int seed,
  required RecreateHow how,
  RemixSound? sound,
  required int firstId,
}) {
  if (a.bars == 0 || a.beats.length < 2) return const [];
  final phrase = UserPhrase.of(notes);
  if (phrase == null) return const [];
  final where = RemixBars.of(a, plan);
  final chord = songChords(a, plan);
  final land = landingOf(a, plan);
  final end = math.min(a.duration, plan.endTime ?? double.infinity);

  // The stretches it plays in one go, and which bar of the tune each of
  // their bars is. Where the user's own take lies the tune starts with it,
  // so it runs on from there.
  final mine = {
    for (var b = 0; b < phrase.played; b++) phrase.first + b,
    ...keep,
  };
  final runs = <(int, int)>[];
  final place = <int, int>{};
  for (final (s, e) in spans) {
    final from = math.max(0, s), to = math.min(a.bars, e);
    final cut = phrase.first > from && phrase.first < to ? phrase.first : from;
    for (final (p, q) in [(from, cut), (cut, to)]) {
      for (var b = p; b < q; b++) {
        if (place.containsKey(b)) continue;
        if (!mine.contains(b) && where.kicksSing(b)) continue;
        // (Past the landing the music has stopped.)
        if (land != null && b > land.$1) continue;
        place[b] = b - p;
        if (runs.isNotEmpty && runs.last.$2 == b && b > p) {
          runs.last = (runs.last.$1, b + 1);
        } else {
          runs.add((b, b + 1));
        }
      }
    }
  }
  runs.sort((x, y) => x.$1.compareTo(y.$1));
  if (!place.keys.any((b) => !keep.contains(b))) return const [];

  final landing = land != null && place.containsKey(land.$1) ? land : null;
  bool writes(int b) => place.containsKey(b) && !keep.contains(b);
  List<TuneNote> developed(int seed, {int skip = 0}) => _developed(
    a,
    phrase,
    runs,
    skip == 0 ? place : {for (final e in place.entries) e.key: e.value + skip},
    chord,
    landing,
    style: style,
    seed: seed,
    free: how == RecreateHow.free || skip > 0,
  );
  final List<TuneNote> tune;
  if (how == RecreateHow.exact) {
    tune = _repeated(a, phrase, runs, place, chord, landing);
  } else if (place.keys.where(writes).length > 8) {
    tune = developed(seed);
  } else {
    // In a few bars many seeds come out the same: every one there is counts
    // once, so that the next seed is always another one.
    final ways = <String, List<TuneNote>>{};
    final tries = how == RecreateHow.free ? 8 : 15;
    for (var i = 0; i < tries + 12 && (i < tries || ways.length < 3); i++) {
      // (Hardly any: from a later bar of the tune on, and freer.)
      final t = i < tries ? developed(i) : developed(i, skip: 1 + i % 4);
      ways.putIfAbsent(
        [
          for (final n in t)
            if (writes(n.bar)) '${n.bar}|${n.beat}|${n.beats}|${n.midi}',
        ].join(' '),
        () => t,
      );
    }
    tune = ways.values.elementAt(seed % ways.length);
  }

  // As notes of the edit: inside the song, and out of the user's bars.
  final out = <AddedNote>[];
  for (final n in tune) {
    if (!writes(n.bar)) continue;
    // (A note a hair early belongs to its own bar, but after a bar that is
    // not written here it waits for the bar line.)
    final from = n.beat < 0 && !writes(n.bar - 1) ? 0.0 : n.beat;
    final t = remixTimeAt(a, n.bar, from);
    if (t < 0 || t >= end - 0.03) continue;
    // (A key held into a bar the user has for himself stops there.)
    var stop = from + n.beats;
    for (var b = n.bar + 1; 4.0 * (b - n.bar) < stop; b++) {
      if (keep.contains(b)) stop = 4.0 * (b - n.bar);
    }
    final to = math.min(end, remixTimeAt(a, n.bar, stop));
    out.add(
      AddedNote(
        0,
        t,
        (to - t).clamp(0.03, 8.0),
        n.midi.clamp(24, 108),
        sound: sound,
        take: kRecreated,
      ),
    );
  }
  out.sort((x, y) {
    final d = x.t.compareTo(y.t);
    return d != 0 ? d : x.midi.compareTo(y.midi);
  });
  // (The same note again ends the one before it.)
  final last = <int, int>{};
  final done = <AddedNote>[];
  for (final n in out) {
    final i = last[n.midi];
    if (i != null && done[i].t + done[i].len > n.t) {
      if (n.t - done[i].t < 0.03) continue;
      done[i] = done[i].copyWith(len: n.t - done[i].t);
    }
    last[n.midi] = done.length;
    done.add(n);
  }
  // (A key only touched is a short note, not a click; it never runs into the
  // next one for that.)
  for (var i = 0; i < done.length; i++) {
    if (done[i].len >= _shortest) continue;
    var j = i + 1;
    while (j < done.length && done[j].t < done[i].t + 0.001) {
      j++;
    }
    final room = j < done.length ? done[j].t - done[i].t : _shortest;
    done[i] = done[i].copyWith(
      len: math.max(done[i].len, math.min(_shortest, room)),
    );
  }
  return [
    for (var i = 0; i < done.length; i++)
      AddedNote(
        firstId + i,
        done[i].t,
        done[i].len,
        done[i].midi,
        sound: sound,
        take: kRecreated,
      ),
  ];
}

/// The phrase over and over, every bar on its song bar's chords.
List<TuneNote> _repeated(
  Analysis a,
  UserPhrase phrase,
  List<(int, int)> runs,
  Map<int, int> place,
  TuneChord Function(int bar, [double beat]) chord,
  (int, int)? land,
) {
  final low = math.min(kMelodyLow - 2, phrase.low);
  final high = math.max(kMelodyHigh + 2, phrase.high);
  // The song bar the phrase's bar [i] was played over.
  int from(int i) => math.min(a.bars - 1, phrase.first + i);
  bool inKey(int b, int midi) {
    final k = a.keyAt(b);
    return (k.minor ? minorSteps : majorSteps).contains(
      (midi - k.root + 120) % 12,
    );
  }

  final out = <TuneNote>[];
  for (final (b0, b1) in runs) {
    (int, int)? after;
    for (var b = b0; b < b1; b++) {
      final i = place[b]! % phrase.bars;
      final bar = [
        for (final n in phrase.notes)
          if (n.bar == i) n,
      ];
      if (land != null && b == land.$1) {
        // The music stops here: one last note, on the one it lands on.
        final near = after?.$1 ?? phrase.notes.first.midi;
        for (final d in const [0, -1, 1, -2, 2, -3, 3, -4, 4, -5, 5, -6]) {
          if ((near + d - land.$2) % 12 != 0) continue;
          out.add(TuneNote(b, 0, 3.5, near + d));
          break;
        }
        continue;
      }
      if (bar.isEmpty) continue;
      final top = [for (final n in bar) TuneNote(b, n.beat, n.beats, n.midi)];
      // Over the chord it was played on it is what the user heard and
      // liked: not a note of it changes.
      final src = from(i);
      final same =
          [0.0, 2.0].every((x) {
            final c = chord(src, x), d = chord(b, x);
            return c.root == d.root && c.minor == d.minor && c.kick == d.kick;
          }) &&
          bar.every(
            (n) => inKey(b, n.midi) && n.under.every((u) => inKey(b, u.midi)),
          );
      final midis = same
          ? [for (final n in bar) n.midi]
          : fitTune(
              top,
              chord: chord,
              low: low,
              high: high,
              root: chord(src).root,
              after: after,
              strict: false,
            );
      after = (midis.last, bar.last.midi);
      for (var j = 0; j < bar.length; j++) {
        final n = bar[j];
        final c = chord(b, n.beat.clamp(0.0, 3.99));
        final voices = [(midis[j], n.beats)];
        for (final u in n.under) {
          // As far under the top as it was, on a note of the chord.
          final want = midis[j] - (n.midi - u.midi);
          int? at;
          for (var d = 0; d <= 6 && at == null; d++) {
            for (final m in [want - d, want + d]) {
              if (m < low - 2) continue;
              if (same ? d == 0 : c.scale.contains(m % 12) || c.has(m)) {
                if (m < voices.last.$1) at = m;
                if (at != null) break;
              }
            }
          }
          if (at != null) voices.add((at, u.beats));
        }
        for (final (m, beats) in voices) {
          out.add(TuneNote(b, n.beat, beats, m));
        }
      }
    }
  }
  // A key held over a bar line rings on where the next bar's chord has its
  // note and the phrase doesn't start again there; else it ends with the
  // bar.
  double until(TuneNote n) {
    for (var b = n.bar + 1; 4 * (b - n.bar) < n.beat + n.beats - 1e-6; b++) {
      final i = place[b];
      if (i == null || i % phrase.bars == 0 || !chord(b).has(n.midi)) {
        return 4.0 * (b - n.bar);
      }
    }
    return n.beat + n.beats;
  }

  return [
    for (final n in out)
      TuneNote(n.bar, n.beat, math.max(0.1, until(n) - n.beat), n.midi),
  ];
}

/// A tune of the user's phrase: see [writeTune]'s theme.
List<TuneNote> _developed(
  Analysis a,
  UserPhrase phrase,
  List<(int, int)> runs,
  Map<int, int> place,
  TuneChord Function(int bar, [double beat]) chord,
  (int, int)? land, {
  required String style,
  required int seed,
  required bool free,
}) {
  final own = tuneStyle(style);
  final tops = [for (final n in phrase.notes) n.midi];
  // (Room to follow the chords, a few notes under it and over it.)
  final low = math.max(
    math.min(kMelodyLow - 2, tops.reduce(math.min)),
    tops.reduce(math.min) - 7,
  );
  final high = math.min(
    math.max(kMelodyHigh + 2, tops.reduce(math.max)),
    math.max(low + own.range, tops.reduce(math.max) + 7),
  );
  final tune = writeTune(
    a: a,
    parts: runs,
    style: TuneStyle(
      own.call,
      own.reply,
      phrase: own.phrase,
      range: high - low,
      leaps: own.leaps,
    ),
    low: low,
    seed: seed,
    chord: chord,
    land: land,
    place: (b) => place[b] ?? 0,
    theme: TuneMotif(
      [for (final n in phrase.notes) TuneNote(n.bar, n.beat, n.beats, n.midi)],
      phrase.bars,
      roots: [
        for (var i = 0; i < phrase.bars; i++)
          chord(math.min(a.bars - 1, phrase.first + i)).root,
      ],
      free: free,
    ),
  );
  // Played in chords: it goes on in chords, the next notes of the song's
  // under every note.
  final voices =
      phrase.notes.fold(0, (s, n) => s + n.under.length) / phrase.notes.length;
  final under = voices < 0.5 ? 0 : math.min(2, voices.round());
  final out = <TuneNote>[];
  for (final n in tune) {
    final c = chord(n.bar, n.beat.clamp(0.0, 3.99));
    // (A short breath before the next one.)
    final beats = 0.9 * n.beats;
    out.add(TuneNote(n.bar, n.beat, beats, n.midi));
    var left = under;
    for (var m = n.midi - 3; left > 0 && m > n.midi - 13 && m >= low - 2; m--) {
      if (!c.has(m) || (m - n.midi) % 12 == 0) continue;
      out.add(TuneNote(n.bar, n.beat, beats, m));
      left--;
    }
  }
  return out;
}
