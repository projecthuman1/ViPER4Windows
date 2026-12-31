// The melody notes of the remix parts (the lead, the stabs, the plucked
// notes and a build's arp; see zaag_remix.dart) as the editor shows and
// changes them: which sound they play, their pitch, length and level,
// notes taken out and notes added. Plain values, saved with the edit's
// other changes.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_melody.dart' show RemixSound;
import 'zaag_remix.dart';
import 'zaag_take.dart' show kRecreated;

/// A change to one planned note: [shift] semitones, [len] times as long,
/// its own [sound] (null: its part's), [move] seconds later (earlier under
/// 0), or [off] (taken out).
class NoteEdit {
  final int shift;
  final double len;
  final bool off;
  final RemixSound? sound;
  final double move;
  const NoteEdit({
    this.shift = 0,
    this.len = 1,
    this.off = false,
    this.sound,
    this.move = 0,
  });

  bool get isEmpty =>
      shift == 0 && len == 1 && !off && sound == null && move == 0;

  NoteEdit copyWith({
    int? shift,
    double? len,
    bool? off,
    RemixSound? sound,
    bool clearSound = false,
    double? move,
  }) => NoteEdit(
    shift: (shift ?? this.shift).clamp(-84, 84),
    len: (len ?? this.len).clamp(0.25, 8.0),
    off: off ?? this.off,
    sound: clearSound ? null : sound ?? this.sound,
    move: move ?? this.move,
  );

  Map<String, dynamic> toJson() => {
    if (shift != 0) 'st': shift,
    if (len != 1) 'len': len,
    if (off) 'off': true,
    if (sound != null) 'sound': sound!.name,
    if (move != 0) 'move': move,
  };

  static NoteEdit fromJson(Map j) => NoteEdit(
    shift: ((j['st'] as num?)?.toInt() ?? 0).clamp(-84, 84),
    len: ((j['len'] as num?)?.toDouble() ?? 1).clamp(0.25, 8.0),
    off: j['off'] == true,
    sound: j['sound'] is String ? RemixSound.named(j['sound']) : null,
    move: switch (j['move']) {
      final num m when m.isFinite => m.toDouble(),
      _ => 0,
    },
  );
}

/// A note the user added: at [t] seconds for [len], on [midi], played as
/// a part of [kind] (its level) with [sound] (null: the part's). [take]:
/// the recording it came from (0: added by hand, [kRecreated]: written by
/// "Re-create").
class AddedNote {
  final int id;
  final double t, len;
  final int midi;
  final RemixKind kind;
  final RemixSound? sound;
  final int take;
  const AddedNote(
    this.id,
    this.t,
    this.len,
    this.midi, {
    this.kind = RemixKind.lead,
    this.sound,
    this.take = 0,
  });

  String get key => 'a$id';

  AddedNote copyWith({
    double? t,
    double? len,
    int? midi,
    RemixSound? sound,
    bool clearSound = false,
    int? take,
  }) => AddedNote(
    id,
    math.max(0, t ?? this.t),
    (len ?? this.len).clamp(0.03, 8.0),
    (midi ?? this.midi).clamp(24, 108),
    kind: kind,
    sound: clearSound ? null : sound ?? this.sound,
    take: take ?? this.take,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    't': t,
    'len': len,
    'midi': midi,
    'k': kind.name,
    if (sound != null) 'sound': sound!.name,
    if (take != 0) 'take': take,
  };

  static AddedNote? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'], t = j['t'], len = j['len'], midi = j['midi'];
    if (id is! int || t is! num || len is! num || midi is! num) return null;
    if (!t.isFinite || !len.isFinite || t < 0 || len <= 0) return null;
    final kind = RemixKind.values.where((k) => k.name == j['k']).firstOrNull;
    return AddedNote(
      id,
      t.toDouble(),
      len.toDouble().clamp(0.03, 8.0),
      midi.toInt().clamp(24, 108),
      kind: kind != null && kind.voiced ? kind : RemixKind.lead,
      sound: j['sound'] is String ? RemixSound.named(j['sound']) : null,
      take: j['take'] is int ? math.max(kRecreated, j['take'] as int) : 0,
    );
  }
}

/// The user's changes to the melody.
class MelodyEdits {
  /// The sound of every note (null: the one in the settings).
  final RemixSound? sound;

  /// The sound per 4-bar block (over [sound]).
  final Map<int, RemixSound> blocks;

  /// Changes to planned notes, by [RemixHit.key].
  final Map<String, NoteEdit> notes;
  final List<AddedNote> added;

  /// The melody's level, dB on top of the parts' own.
  final int db;

  /// Kinds of parts switched off altogether.
  final Set<RemixKind> kindsOff;

  /// The song bars where only the user's notes are the melody: the planned
  /// notes that play the melody sound ([RemixKind.voiced]) are silent there.
  /// (By bar and not by note: a planned note's key changes with the kicks
  /// and the settings, and it would come back over the user's.)
  final Set<int> ownBars;
  const MelodyEdits({
    this.sound,
    this.blocks = const {},
    this.notes = const {},
    this.added = const [],
    this.db = 0,
    this.kindsOff = const {},
    this.ownBars = const {},
  });

  static const none = MelodyEdits();
  static const minDb = -12, maxDb = 9;

  bool get isEmpty =>
      sound == null &&
      blocks.isEmpty &&
      notes.isEmpty &&
      added.isEmpty &&
      kindsOff.isEmpty &&
      ownBars.isEmpty &&
      db == 0;

  MelodyEdits copyWith({
    RemixSound? sound,
    bool clearSound = false,
    Map<int, RemixSound>? blocks,
    Map<String, NoteEdit>? notes,
    List<AddedNote>? added,
    int? db,
    Set<RemixKind>? kindsOff,
    Set<int>? ownBars,
  }) => MelodyEdits(
    sound: clearSound ? null : sound ?? this.sound,
    blocks: blocks ?? this.blocks,
    notes: notes ?? this.notes,
    added: added ?? this.added,
    db: (db ?? this.db).clamp(minDb, maxDb),
    kindsOff: kindsOff ?? this.kindsOff,
    ownBars: ownBars ?? this.ownBars,
  );

  /// The note [key] changed by [f] (an added note: see [withAdded]).
  MelodyEdits withNote(String key, NoteEdit Function(NoteEdit) f) {
    final next = {...notes};
    final e = f(next[key] ?? const NoteEdit());
    if (e.isEmpty) {
      next.remove(key);
    } else {
      next[key] = e;
    }
    return copyWith(notes: next);
  }

  /// The added note [key] changed by [f] (null: taken out).
  MelodyEdits withAdded(String key, AddedNote? Function(AddedNote) f) =>
      copyWith(
        added: [
          for (final n in added)
            if (n.key != key) n else ?f(n),
        ],
      );

  /// The same changes for the song at another tempo: every time goes to
  /// where [to] says, lengths are [times] as long, notes [up] semitones up.
  MelodyEdits moved(
    double Function(double t) to, {
    required double times,
    int up = 0,
  }) => copyWith(
    notes: {
      for (final e in notes.entries)
        _movedKey(e.key, to, up): e.value.copyWith(move: e.value.move * times),
    },
    added: [
      for (final n in added)
        n.copyWith(t: to(n.t), len: n.len * times, midi: n.midi + up),
    ],
  );

  static String _movedKey(String key, double Function(double t) to, int up) {
    final k = key.split('|');
    if (k.length != 3) return key;
    final ms = int.tryParse(k[1]), midi = int.tryParse(k[2]);
    if (ms == null || midi == null) return key;
    // (0: a chop, which has no note.)
    return '${k[0]}|${(to(ms / 1000) * 1000).round()}|'
        '${midi == 0 ? 0 : midi + up}';
  }

  /// The changes on the notes of [planned]: after [moved] a key can be a
  /// thousandth or two off its note (keys are whole milliseconds).
  MelodyEdits near(List<RemixHit> planned) {
    if (notes.isEmpty) return this;
    final keys = {for (final h in planned) h.key};
    if (notes.keys.every(keys.contains)) return this;
    final next = {
      for (final e in notes.entries)
        if (keys.contains(e.key)) e.key: e.value,
    };
    for (final e in notes.entries) {
      if (keys.contains(e.key)) continue;
      final k = e.key.split('|');
      final ms = k.length == 3 ? int.tryParse(k[1]) : null;
      final to = ms == null
          ? null
          : [
                  for (final d in const [-1, 1, -2, 2])
                    '${k[0]}|${ms + d}|${k[2]}',
                ]
                .where((x) => keys.contains(x) && !next.containsKey(x))
                .firstOrNull;
      next[to ?? e.key] = e.value;
    }
    return copyWith(notes: next);
  }

  int get nextId => added.fold(0, (m, n) => math.max(m, n.id)) + 1;

  Map<String, dynamic> toJson() => {
    if (sound != null) 'sound': sound!.name,
    if (blocks.isNotEmpty)
      'blocks': {for (final e in blocks.entries) '${e.key}': e.value.name},
    if (notes.isNotEmpty)
      'notes': {for (final e in notes.entries) e.key: e.value.toJson()},
    if (added.isNotEmpty) 'added': [for (final n in added) n.toJson()],
    if (db != 0) 'db': db,
    if (kindsOff.isNotEmpty)
      'kindsOff': [
        for (final k in RemixKind.values)
          if (kindsOff.contains(k)) k.name,
      ],
    if (ownBars.isNotEmpty) 'own': [...ownBars]..sort(),
  };

  /// Changes that can't be read are left out.
  static MelodyEdits fromJson(Object? j) {
    if (j is! Map) return none;
    try {
      final blocks = <int, RemixSound>{};
      if (j['blocks'] is Map) {
        for (final e in (j['blocks'] as Map).entries) {
          final i = int.tryParse('${e.key}');
          if (i != null && e.value is String) {
            blocks[i] = RemixSound.named(e.value);
          }
        }
      }
      final notes = <String, NoteEdit>{};
      if (j['notes'] is Map) {
        for (final e in (j['notes'] as Map).entries) {
          if (e.value is! Map) continue;
          final n = NoteEdit.fromJson(e.value as Map);
          if (!n.isEmpty) notes['${e.key}'] = n;
        }
      }
      return MelodyEdits(
        sound: j['sound'] is String ? RemixSound.named(j['sound']) : null,
        blocks: blocks,
        notes: notes,
        added: [
          for (final x in j['added'] is List ? j['added'] as List : const [])
            ?AddedNote.fromJson(x),
        ],
        db: ((j['db'] as num?)?.toInt() ?? 0).clamp(minDb, maxDb),
        kindsOff: {
          for (final x
              in j['kindsOff'] is List ? j['kindsOff'] as List : const [])
            ...RemixKind.values.where((k) => k.name == x),
        },
        ownBars: {
          for (final x in j['own'] is List ? j['own'] as List : const [])
            if (x is int && x >= 0) x,
        },
      );
    } catch (_) {
      return none;
    }
  }
}

/// One part of the remix as the editor shows it (a melody note or a chop): [hit] as it plays (its sound
/// worked out), under its [key]; [planned]: the note before the user's
/// changes (null for an added one); [off]: taken out (it does not play), by
/// hand or because its bar is the user's own ([MelodyEdits.ownBars]).
class MelodyNote {
  final String key;
  final RemixHit hit;
  final RemixHit? planned;
  final bool off;
  const MelodyNote(this.key, this.hit, {this.planned, this.off = false});

  bool get added => planned == null;

  /// What the note sounds like, for telling changes apart.
  String get sig => off
      ? ''
      : '${hit.kind.index}:${(hit.t * 1000).round()}:${hit.midi}:'
            '${(hit.len * 1000).round()}:${hit.sound.index}:'
            '${(hit.gain * 1000).round()}';
}

/// The melody of an edit: the [planned] notes (the melody ones among them)
/// with the changes of [m], and the added notes, by time. [base]: the
/// sound in the settings. [starts]: where each 4-bar block starts. [end]:
/// the song's end, which no moved note goes past.
/// A planned note is in the bar it was planned for ([RemixHit.bar]),
/// wherever the user moved it: that is what [MelodyEdits.ownBars] asks, here
/// and so in the render and the editor alike.
List<MelodyNote> melodyNotes(
  List<RemixHit> planned,
  MelodyEdits m,
  RemixSound base,
  List<double> starts, {
  double end = double.infinity,
}) {
  int blockOf(double t) {
    var b = 0;
    for (var i = 0; i < starts.length; i++) {
      if (starts[i] <= t + 1e-3) b = i;
    }
    return b;
  }

  final up = math.pow(10, m.db / 20).toDouble();
  // (The bass, the pad and the vowel keep their own sound unless a note
  // is given one: the melody sound is the synth melody's.)
  RemixSound soundAt(double t, RemixSound? own, [bool voiced = true]) =>
      own ??
      (voiced ? m.blocks[blockOf(t)] ?? m.sound ?? base : RemixSound.auto);
  final out = <MelodyNote>[];
  for (final h in planned) {
    final e = m.notes[h.key];
    final double t = e == null || e.move == 0
        ? h.t
        : (h.t + e.move).clamp(0.0, math.max(0.0, end - 0.05));
    out.add(
      MelodyNote(
        h.key,
        h.copyWith(
          t: t,
          // (A chop has no note to move and no sound to change.)
          midi: h.kind.tune
              ? (h.midi + (e?.shift ?? 0)).clamp(24, 108)
              : h.midi,
          len: h.len * (e?.len ?? 1),
          gain: h.gain * up,
          sound: h.kind.tune
              ? switch (soundAt(t, e?.sound, h.kind.voiced)) {
                  // (Nobody picked one: a big lead of the style's own stays.)
                  RemixSound.auto when h.sound.big => h.sound,
                  final s => s,
                }
              : RemixSound.auto,
        ),
        planned: h,
        off:
            (e?.off ?? false) ||
            m.kindsOff.contains(h.kind) ||
            (h.kind.voiced && m.ownBars.contains(h.bar)),
      ),
    );
  }
  for (final n in m.added) {
    out.add(
      MelodyNote(
        n.key,
        RemixHit(
          n.t,
          n.len,
          n.kind,
          midi: n.midi,
          gain: up,
          sound: soundAt(n.t, n.sound),
        ),
        off: m.kindsOff.contains(n.kind),
      ),
    );
  }
  out.sort((x, y) => x.hit.t.compareTo(y.hit.t));
  return out;
}

/// A chop as text for the edit's record (16 bits), and back (null: none).
Map<String, dynamic> sliceToJson(RemixSlice s) {
  final d = Int16List(s.pcm.length);
  for (var i = 0; i < d.length; i++) {
    d[i] = (s.pcm[i] * 32767).round().clamp(-32768, 32767);
  }
  return {'hz': s.hz, 'pcm': base64Encode(d.buffer.asUint8List())};
}

RemixSlice? sliceFromJson(Object? j) {
  if (j is! Map || j['pcm'] is! String) return null;
  try {
    final bytes = base64Decode(j['pcm'] as String);
    final d = Uint8List.fromList(
      bytes,
    ).buffer.asInt16List(0, bytes.length ~/ 2);
    return RemixSlice(
      Float32List.fromList([for (final v in d) v / 32767]),
      (j['hz'] as num?)?.toDouble() ?? 0,
    );
  } catch (_) {
    return null;
  }
}

/// The notes of [notes] that play.
List<RemixHit> melodyHits(List<MelodyNote> notes) => [
  for (final n in notes)
    if (!n.off) n.hit,
];
