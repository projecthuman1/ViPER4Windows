// The user's changes from the Zaagify editor: which 4-bar blocks have
// kicks (pinned), kick pitch (whole song and per block), stops, and the
// sound of each kick part (style, pattern, fills, groove, level, build,
// new dice). Plain values, so they cross into the render isolate as JSON.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';
import 'zaag_design.dart';
import 'zaag_design_registry.dart';
import 'zaag_kick_edits.dart';
import 'zaag_long_kick.dart' show LongKicks;
import 'zaag_recut.dart' show sameBars;
import 'zaag_remix_notes.dart';
import 'zaag_render.dart';
import 'zaag_take.dart';
import 'zaag_studio.dart';
import 'zaag_track_mix.dart';

export 'zaag_kick_edits.dart';
export 'zaag_remix_notes.dart' show MelodyEdits, NoteEdit, AddedNote;
export 'zaag_take.dart';
export 'zaag_track_mix.dart' show MixEdits, MixTrack, TrackMix, CurvePoint;

/// What happens at the end of a block.
enum PartStop {
  auto('Auto'),
  none('No stop'),
  kicks('Kicks stop'),
  silence('Full silence');

  final String label;
  const PartStop(this.label);
}

const _keep = Object();

/// One block's changes.
class BlockEdit {
  /// null = chosen automatically; true/false = pinned by the user.
  final bool? kicks;

  /// Semitones on top of the whole-song pitch.
  final int pitch;

  /// Stop at the end of this block.
  final PartStop stop;

  // Run-level fields (a whole kick part): the editor writes them to every
  // block of the part; the planner uses, per field, the FIRST non-default
  // value among the part's blocks (see [runEdit]). null / default = as the
  // style plays it.

  /// The style this part plays (a preset name, never 'Switch-up').
  final String? style;
  final KickPattern? pattern;
  final Fills? fills;
  final Groove? groove;

  /// Kick level on top of the style's, dB (-9..6).
  final int kickDb;

  /// The build INTO this part.
  final BuildStyle build;

  /// New dice for this part's riffs and fills (0 = the take's own idea).
  final int reroll;

  /// How this part starts, as a drop (auto = the take's own).
  final DropOpen open;

  /// Stops / chops inside this part, 0..4 (null = the take's own).
  final int? stopCount;

  /// The percussion layer in this part (null = as the style plays it).
  final Percussion? perc;

  /// Long kicks in this part (null = the take's own).
  final LongKicks? longKicks;

  /// The song pumps under this part's long kicks: it ducks on every beat
  /// while one holds (see LongPump).
  final bool pump;

  /// The singing over this part's kicks, dB on top of the edit's (-9..9).
  final int vocalDb;

  /// The singing of this part goes up and down with the beat, or not (null =
  /// as the edit has it).
  final VocalPump? vocalPump;

  /// The kind of kick this part plays (its sound profile), whatever its
  /// style's own is; the rhythm stays the style's. null = the style's.
  final KickKind? sound;

  /// The kick this part plays, in a style that has several (see [ownKicks]):
  /// the id of a flavor or a plan of the part's own style; one of another
  /// style counts for nothing. null = as the edit has it.
  final String? flavor;

  const BlockEdit({
    this.kicks,
    this.pitch = 0,
    this.stop = PartStop.auto,
    this.style,
    this.pattern,
    this.fills,
    this.groove,
    this.kickDb = 0,
    this.build = BuildStyle.auto,
    this.reroll = 0,
    this.open = DropOpen.auto,
    this.stopCount,
    this.perc,
    this.longKicks,
    this.pump = false,
    this.vocalDb = 0,
    this.vocalPump,
    this.sound,
    this.flavor,
  });

  bool get isEmpty =>
      kicks == null &&
      pitch == 0 &&
      stop == PartStop.auto &&
      style == null &&
      pattern == null &&
      fills == null &&
      groove == null &&
      kickDb == 0 &&
      build == BuildStyle.auto &&
      reroll == 0 &&
      open == DropOpen.auto &&
      stopCount == null &&
      perc == null &&
      longKicks == null &&
      !pump &&
      vocalDb == 0 &&
      vocalPump == null &&
      sound == null &&
      flavor == null;

  BlockEdit copyWith({
    Object? kicks = _keep,
    int? pitch,
    PartStop? stop,
    Object? style = _keep,
    Object? pattern = _keep,
    Object? fills = _keep,
    Object? groove = _keep,
    int? kickDb,
    BuildStyle? build,
    int? reroll,
    DropOpen? open,
    Object? stopCount = _keep,
    Object? perc = _keep,
    Object? longKicks = _keep,
    bool? pump,
    int? vocalDb,
    Object? vocalPump = _keep,
    Object? sound = _keep,
    Object? flavor = _keep,
  }) => BlockEdit(
    kicks: identical(kicks, _keep) ? this.kicks : kicks as bool?,
    pitch: pitch ?? this.pitch,
    stop: stop ?? this.stop,
    style: identical(style, _keep) ? this.style : style as String?,
    pattern: identical(pattern, _keep) ? this.pattern : pattern as KickPattern?,
    fills: identical(fills, _keep) ? this.fills : fills as Fills?,
    groove: identical(groove, _keep) ? this.groove : groove as Groove?,
    kickDb: kickDb ?? this.kickDb,
    build: build ?? this.build,
    reroll: reroll ?? this.reroll,
    open: open ?? this.open,
    stopCount: identical(stopCount, _keep) ? this.stopCount : stopCount as int?,
    perc: identical(perc, _keep) ? this.perc : perc as Percussion?,
    longKicks: identical(longKicks, _keep)
        ? this.longKicks
        : longKicks as LongKicks?,
    pump: pump ?? this.pump,
    vocalDb: vocalDb ?? this.vocalDb,
    vocalPump: identical(vocalPump, _keep)
        ? this.vocalPump
        : vocalPump as VocalPump?,
    sound: identical(sound, _keep) ? this.sound : sound as KickKind?,
    flavor: identical(flavor, _keep) ? this.flavor : flavor as String?,
  );

  Map<String, dynamic> toJson() => {
    if (kicks != null) 'k': kicks,
    if (pitch != 0) 'p': pitch,
    if (stop != PartStop.auto) 's': stop.name,
    if (style != null) 'st': style,
    if (pattern != null) 'pt': pattern!.name,
    if (fills != null) 'f': fills!.name,
    if (groove != null) 'g': groove!.name,
    if (kickDb != 0) 'db': kickDb,
    if (build != BuildStyle.auto) 'b': build.name,
    if (reroll != 0) 'r': reroll,
    if (open != DropOpen.auto) 'op': open.name,
    if (stopCount != null) 'sc': stopCount,
    if (perc != null) 'pc': perc!.name,
    if (longKicks != null) 'lk': longKicks!.name,
    if (pump) 'pm': true,
    if (vocalDb != 0) 'vd': vocalDb,
    if (vocalPump != null) 'vp': vocalPump!.name,
    if (sound != null) 'sk': sound!.name,
    if (flavor != null) 'fl': flavor,
  };

  factory BlockEdit.fromJson(Map j) {
    // Names this version doesn't know (an edit from a newer one) read as
    // "as the style plays it".
    T? named<T extends Enum>(List<T> values, Object? name) {
      for (final v in values) {
        if (v.name == name) return v;
      }
      return null;
    }

    final style = j['st'];
    final sc = j['sc'];
    return BlockEdit(
      kicks: j['k'] as bool?,
      pitch: ((j['p'] as num?)?.toInt() ?? 0).clamp(-12, 12),
      stop: named(PartStop.values, j['s']) ?? PartStop.auto,
      style: style is String && style.isNotEmpty && style != 'Switch-up'
          ? style
          : null,
      pattern: named(KickPattern.values, j['pt']),
      fills: named(Fills.values, j['f']),
      groove: named(Groove.values, j['g']),
      kickDb: ((j['db'] as num?)?.toInt() ?? 0).clamp(-9, 6),
      build: named(BuildStyle.values, j['b']) ?? BuildStyle.auto,
      reroll: math.max(0, (j['r'] as num?)?.toInt() ?? 0),
      open: named(DropOpen.values, j['op']) ?? DropOpen.auto,
      stopCount: sc is int ? sc.clamp(0, 4) : null,
      perc: named(Percussion.values, j['pc']),
      longKicks: named(LongKicks.values, j['lk']),
      pump: j['pm'] == true,
      vocalDb: ((j['vd'] as num?)?.toInt() ?? 0).clamp(-9, 9),
      vocalPump: named(VocalPump.values, j['vp']),
      sound: named(
        KickKind.values.where((k) => k != KickKind.auto).toList(),
        j['sk'],
      ),
      flavor: j['fl'] is String && j['fl'] != '' ? j['fl'] as String : null,
    );
  }
}

/// Per field, the first non-default run-level value (style, pattern,
/// fills, groove, kick level, build, reroll, opening, stop count,
/// percussion, long kicks, singing, sound, flavor) in blocks [from, to). The block-level fields (kicks, pitch,
/// stop) are left at their defaults.
BlockEdit runEdit(ZaagEdits? e, int from, int to) {
  if (e == null) return const BlockEdit();
  String? style;
  KickPattern? pattern;
  Fills? fills;
  Groove? groove;
  int? stopCount;
  Percussion? perc;
  LongKicks? longKicks;
  var kickDb = 0, reroll = 0;
  var pump = false;
  var vocalDb = 0;
  VocalPump? vocalPump;
  KickKind? sound;
  String? flavor;
  var build = BuildStyle.auto;
  var open = DropOpen.auto;
  for (var i = from; i < to; i++) {
    final b = e.parts[i];
    if (b == null) continue;
    style ??= b.style;
    pattern ??= b.pattern;
    fills ??= b.fills;
    groove ??= b.groove;
    stopCount ??= b.stopCount;
    perc ??= b.perc;
    longKicks ??= b.longKicks;
    pump = pump || b.pump;
    if (vocalDb == 0) vocalDb = b.vocalDb;
    vocalPump ??= b.vocalPump;
    sound ??= b.sound;
    flavor ??= b.flavor;
    if (kickDb == 0) kickDb = b.kickDb;
    if (build == BuildStyle.auto) build = b.build;
    if (reroll == 0) reroll = b.reroll;
    if (open == DropOpen.auto) open = b.open;
  }
  return BlockEdit(
    style: style,
    pattern: pattern,
    fills: fills,
    groove: groove,
    kickDb: kickDb,
    build: build,
    reroll: reroll,
    open: open,
    stopCount: stopCount,
    perc: perc,
    longKicks: longKicks,
    pump: pump,
    vocalDb: vocalDb,
    vocalPump: vocalPump,
    sound: sound,
    flavor: flavor,
  );
}

/// Every kind of kick a part is told to play ([BlockEdit.sound]).
Set<KickKind> editSoundKinds(ZaagEdits? e) => {
  if (e != null)
    for (final b in e.parts.values) ?b.sound,
};

/// Every style name used by the edits.
Set<String> editStyleNames(ZaagEdits? e) => {
  if (e != null)
    for (final b in e.parts.values)
      if (b.style != null) b.style!,
};

/// The kicks on/off of every block as the editor shows it, frozen so a
/// change to one part doesn't move the others. [basis] says which style
/// it was made for (see [arrangementBasis]).
class Arrangement {
  final List<bool> on;
  final String basis;
  const Arrangement(this.on, this.basis);

  Map<String, dynamic> toJson() => {
    'on': on.map((b) => b ? '#' : '.').join(),
    'basis': basis,
  };

  factory Arrangement.fromJson(Map j) {
    final s = j['on'];
    if (s is! String || j['basis'] is! String) {
      throw const FormatException('bad arrangement');
    }
    return Arrangement([for (final c in s.split('')) c == '#'], j['basis']);
  }
}

/// The song's beat the edits were made at: how long it is, where the first
/// downbeat lies (seconds) and the key's root. Melody notes lie at seconds of
/// it, on the keys of that pitch ([ZaagEdits.at] moves them to another one).
class EditGrid {
  final double beat, first;
  final int root;

  /// The beats from the first downbeat on, seconds (none: saved without them).
  final List<double> beats;
  const EditGrid(this.beat, this.first, this.root, [this.beats = const []]);

  EditGrid.of(Analysis a)
    : this(
        a.beatSec,
        a.bars > 0 ? kickTimeOf(a, 0) : 0,
        a.key.root,
        a.bars > 0 ? a.beats.sublist(a.downbeat) : const [],
      );

  /// Where [t] of this beat is on [now].
  double on(EditGrid now, double t) =>
      now.first + (t - first) * now.beat / beat;

  /// Whether [now] has the beats of the song in other places, not only at
  /// another tempo (some styles have them read on even lines).
  bool movedIn(EditGrid now) {
    final n = math.min(beats.length, now.beats.length);
    for (var i = 0; i < n; i++) {
      if ((on(now, beats[i]) - now.beats[i]).abs() > 0.002) return true;
    }
    return false;
  }

  /// [on] beat by beat: as far between the same two beats as it was.
  double onBeatOf(EditGrid now, double t) {
    final n = math.min(beats.length, now.beats.length);
    if (n < 2) return on(now, t);
    var lo = 0, hi = n - 2;
    while (lo < hi) {
      final m = (lo + hi + 1) ~/ 2;
      if (beats[m] <= t) {
        lo = m;
      } else {
        hi = m - 1;
      }
    }
    final was = beats[lo + 1] - beats[lo];
    if (was <= 0) return on(now, t);
    final a = now.beats[lo], b = now.beats[lo + 1];
    return a + (b - a) * (t - beats[lo]) / was;
  }

  bool same(EditGrid g) =>
      (beat / g.beat - 1).abs() < 1e-7 &&
      (first - g.first).abs() < 1e-6 &&
      root == g.root;

  List<Object> toJson() => [
    beat,
    first,
    root,
    if (beats.isNotEmpty)
      [for (final t in beats) (t * 1e5).roundToDouble() / 1e5],
  ];

  static EditGrid? fromJson(Object? j) {
    bool numbers(Iterable<Object?> x) => x.every((v) => v is num && v.isFinite);
    if (j is! List || j.length < 3 || !numbers(j.take(3))) return null;
    final beat = (j[0] as num).toDouble();
    if (beat <= 0) return null;
    return EditGrid(beat, (j[1] as num).toDouble(), (j[2] as num).toInt(), [
      if (j.length > 3)
        if (j[3] case final List x when numbers(x))
          for (final t in x) (t as num).toDouble(),
    ]);
  }
}

/// The song's parts in an order of the user's own: the edit plays its
/// [ZaagEdits.cut] as it is, and no planner puts another in its place.
class SongOrder {
  /// The cut the edit had before the user moved anything ('': the song as it
  /// is).
  final String from;

  /// The dice of that edit (see [Analysis.seed] and [Analysis.home]), so that
  /// what is moved plays what it played.
  final int seed;
  final List<int> home;

  /// Where one part goes over into the next is still to be put between the
  /// sung lines: only the song itself says where they are, so the next Remake
  /// does it.
  final bool join;
  const SongOrder(this.from, this.seed, this.home, {this.join = false});

  SongOrder get joined => join ? SongOrder(from, seed, home) : this;

  Map<String, dynamic> toJson() => {
    'from': from,
    'seed': seed,
    'home': home,
    if (join) 'join': true,
  };

  static SongOrder? fromJson(Object? j) {
    if (j is! Map || j['from'] is! String || j['seed'] is! int) return null;
    return SongOrder(j['from'] as String, j['seed'] as int, [
      if (j['home'] case final List l)
        for (final b in l) b is int ? b : 0,
    ], join: j['join'] == true);
  }
}

class ZaagEdits {
  static const version = 1;
  final String input; // the song
  final int blocks; // 4-bar blocks of the analysis

  /// How the edit goes through the song (see [Analysis.cut]): the changes are
  /// to these bars. Saved only when it is not the song as it is.
  final String cut;
  final int pitch; // whole song, semitones
  final Map<int, BlockEdit> parts; // only blocks with changes
  final Arrangement? arrangement; // null = arranged around the pins

  /// The user's changes to single kicks (marks, deleted, added, moved and
  /// re-pitched kicks, and the bars Regenerate made). Saved under 'hits'
  /// only when there are any, so edits without them read and write as
  /// before.
  final KickEdits kicks;

  /// The user's changes to the melody notes of the remix parts (their
  /// sound, pitch, length, level, deleted and added notes). Saved under
  /// 'melody' only when there are any.
  final MelodyEdits melody;

  /// What the user recorded on the keyboard, as it was played (what sounds is
  /// in [kicks] and [melody]). Saved under 'takes' only when there are any.
  final List<Take> takes;

  /// The beat they were made at; null in an edit saved before (they are then
  /// taken to fit the song as it is). Saved only with notes that need it.
  final EditGrid? grid;

  /// How this edit ends (null: as the settings say). Saved under 'ending'
  /// only when it is set.
  final Ending? ending;

  /// Full copies of the user's own kicks that parts or single kicks here
  /// play; null: none do. Saved under 'designs' only when there are any.
  final DesignUse? designs;

  /// Set when the user moved, doubled or took out parts of the song: [cut] is
  /// theirs then. Saved under 'order' only then.
  final SongOrder? order;

  /// The blocks a part starts on though the one before it has kicks (or none)
  /// just as it does: two drops side by side stay two. Saved under 'seams' only
  /// when there are any.
  final Set<int> seams;

  /// The volumes of its tracks. Saved under 'mix' only when any was touched.
  final MixEdits mix;

  /// Effects, sounds and a beat over it. Saved under 'studio' only when there
  /// are any (or the app put some on by itself).
  final StudioEdits studio;
  const ZaagEdits({
    required this.input,
    required this.blocks,
    this.cut = '',
    this.pitch = 0,
    this.parts = const {},
    this.arrangement,
    this.kicks = KickEdits.none,
    this.melody = MelodyEdits.none,
    this.takes = const [],
    this.grid,
    this.ending,
    this.designs,
    this.order,
    this.seams = const {},
    this.mix = MixEdits.none,
    this.studio = StudioEdits.none,
  });

  factory ZaagEdits.empty(String input, int blocks, [String cut = '']) =>
      ZaagEdits(input: input, blocks: blocks, cut: cut);

  /// Pinned kicks per block (null = automatic).
  List<bool?> get locks => [for (var i = 0; i < blocks; i++) parts[i]?.kicks];

  /// Semitones for the kicks in block [b] (whole song + the block's own).
  int shiftAt(int b) => (pitch + (parts[b]?.pitch ?? 0)).clamp(-12, 12);
  PartStop stopAt(int b) => parts[b]?.stop ?? PartStop.auto;

  bool get isEmpty =>
      pitch == 0 &&
      parts.isEmpty &&
      arrangement == null &&
      kicks.isEmpty &&
      melody.isEmpty &&
      takes.isEmpty &&
      ending == null &&
      designs == null &&
      order == null &&
      seams.isEmpty &&
      mix.isEmpty &&
      studio.untouched;

  /// Whether it is for this song with these bars. (Where exactly one part goes
  /// over into the next may differ: that moves no bar.)
  bool fits(String input, int blocks, [String cut = '']) =>
      this.input == input &&
      this.blocks == blocks &&
      (this.cut == cut || sameBars(this.cut, cut));

  /// The same on [cut], which has the same bars: its joins are done.
  ZaagEdits onCut(String cut) => this.cut == cut && !(order?.join ?? false)
      ? this
      : ZaagEdits(
          input: input,
          blocks: blocks,
          cut: cut,
          pitch: pitch,
          parts: parts,
          arrangement: arrangement,
          kicks: kicks,
          melody: melody,
          takes: takes,
          grid: grid,
          ending: ending,
          designs: designs,
          order: order?.joined,
          seams: seams,
          mix: mix,
          studio: studio,
        );

  ZaagEdits _with({
    int? pitch,
    Map<int, BlockEdit>? parts,
    Object? arrangement = _keep,
    KickEdits? kicks,
    MelodyEdits? melody,
    List<Take>? takes,
    EditGrid? grid,
    Object? ending = _keep,
    Object? designs = _keep,
    Set<int>? seams,
    MixEdits? mix,
    StudioEdits? studio,
  }) => ZaagEdits(
    input: input,
    blocks: blocks,
    cut: cut,
    pitch: pitch ?? this.pitch,
    parts: parts ?? this.parts,
    arrangement: identical(arrangement, _keep)
        ? this.arrangement
        : arrangement as Arrangement?,
    kicks: kicks ?? this.kicks,
    melody: melody ?? this.melody,
    takes: takes ?? this.takes,
    grid: grid ?? this.grid,
    ending: identical(ending, _keep) ? this.ending : ending as Ending?,
    designs: identical(designs, _keep) ? this.designs : designs as DesignUse?,
    order: order,
    seams: seams ?? this.seams,
    mix: mix ?? this.mix,
    studio: studio ?? this.studio,
  );

  /// These edits on the song as [a] has it: at another tempo or pitch than
  /// they were made at, the melody notes move along with the song (the kicks
  /// are counted in beats and in steps of the key, they need nothing).
  ZaagEdits at(Analysis a) {
    final was = grid, now = EditGrid.of(a);
    if (was == null) return _with(grid: now);
    final other = was.movedIn(now);
    if (was.same(now) && !other) {
      return was.beats.length == now.beats.length ? this : _with(grid: now);
    }
    final f = now.beat / was.beat;
    // (The song's own pitch moved only where it is the same reading of it:
    // another one may just hear another key.)
    final sameSong = (now.first / now.beat - was.first / was.beat).abs() < 1e-4;
    final up = sameSong ? (now.root - was.root + 6) % 12 - 6 : 0;
    // (Off the end of the keys: the same note an octave in.)
    int moved(int midi) => switch (midi + up) {
      final m when m < 24 => m + 12,
      final m when m > 108 => m - 12,
      final m => m,
    };
    return _with(
      melody: melody.moved(
        (t) => other ? was.onBeatOf(now, t) : now.first + (t - was.first) * f,
        times: f,
        up: up,
      ),
      takes: up == 0
          ? null
          : [
              for (final t in takes)
                t.copyWith(
                  notes: [
                    for (final n in t.notes)
                      n.midi == kSongNote
                          ? n
                          : TakeNote(n.pos, n.beats, moved(n.midi)),
                  ],
                ),
            ],
      grid: now,
    );
  }

  /// Changes the given blocks (out-of-range ones are ignored; blocks left
  /// without changes are dropped).
  ZaagEdits updateBlocks(Iterable<int> idx, BlockEdit Function(BlockEdit) f) {
    final next = {...parts};
    for (final i in idx) {
      if (i < 0 || i >= blocks) continue;
      final e = f(next[i] ?? const BlockEdit());
      if (e.isEmpty) {
        next.remove(i);
      } else {
        next[i] = e;
      }
    }
    return _with(parts: next);
  }

  ZaagEdits withPitch(int p) => _with(pitch: p.clamp(-12, 12));
  ZaagEdits withArrangement(Arrangement? a) => _with(arrangement: a);
  ZaagEdits withKicks(KickEdits k) => _with(kicks: k);
  ZaagEdits withMelody(MelodyEdits m) => _with(melody: m);
  ZaagEdits withTakes(List<Take> t) => _with(takes: t);
  ZaagEdits withEnding(Ending? e) => _with(ending: e);
  ZaagEdits withSeams(Set<int> s) => _with(seams: s);
  ZaagEdits withMix(MixEdits m) => _with(mix: m);
  ZaagEdits withStudio(StudioEdits s) => _with(studio: s);

  /// With copies of the user's kicks [u] beside the ones it has (null: with
  /// none at all). Whatever puts one on a part or a single kick puts its copy
  /// here.
  ZaagEdits withDesigns(DesignUse? u) =>
      _with(designs: u == null ? null : (designs?.plus(u) ?? u.as(null)));

  /// Without the copies nothing here plays any more.
  ZaagEdits sweptDesigns() {
    final u = designs;
    if (u == null) return this;
    final used = {
      for (final b in parts.values) ...[?b.style, ?b.flavor],
      for (final k in kicks.hits.values) ?k.snap?.own,
    };
    bool names(String ref) {
      final name = ownStyleName(ref);
      return used.any((x) => x == name || x.contains(' $name '));
    }

    final packs = [
      for (final p in u.packs)
        if (names(p.ref)) p,
    ];
    final inside = {for (final p in packs) ...p.kicks.nonNulls};
    final defs = [
      for (final d in u.defs)
        if (inside.contains(d.ref) || names(d.ref)) d,
    ];
    if (defs.length == u.defs.length && packs.length == u.packs.length) {
      return this;
    }
    return _with(
      designs: defs.isEmpty
          ? null
          : DesignUse(defs: defs, packs: packs, extra: u.extra),
    );
  }

  /// The settings [o] as this edit plays them: with its own ending, and with
  /// copies of all kicks of the user's it plays.
  ZaagOptions settingsOf(ZaagOptions o) {
    final u = designs;
    final own =
        u != null &&
        (o.designs == null ||
            u.defs.any((d) => o.designs!.kick(d.ref) == null) ||
            u.packs.any((p) => o.designs!.pack(p.ref) == null));
    if ((ending == null || ending == o.ending) && !own) return o;
    final out = ZaagOptions.fromJson(o.toJson());
    if (ending != null) out.ending = ending!;
    if (own) out.designs = o.designs?.plus(u) ?? u.as(null);
    return out;
  }

  Map<String, dynamic> toJson() => {
    'v': version,
    'input': input,
    'blocks': blocks,
    if (cut.isNotEmpty) 'cut': cut,
    'pitch': pitch,
    'parts': {for (final e in parts.entries) '${e.key}': e.value.toJson()},
    'arrangement': arrangement?.toJson(),
    if (!kicks.isEmpty) 'hits': kicks.toJson(),
    if (!melody.isEmpty) 'melody': melody.toJson(),
    if (takes.isNotEmpty) 'takes': [for (final t in takes) t.toJson()],
    if (grid != null && !(melody.isEmpty && takes.isEmpty))
      'grid': grid!.toJson(),
    if (ending != null) 'ending': ending!.name,
    'designs': ?designs?.toJson(),
    'order': ?order?.toJson(),
    if (seams.isNotEmpty) 'seams': [...seams]..sort(),
    if (!mix.isEmpty) 'mix': mix.toJson(),
    if (!studio.isEmpty || studio.given != null) 'studio': studio.toJson(),
  };

  factory ZaagEdits.fromJson(Map j) {
    if (j['v'] != version ||
        j['input'] is! String ||
        j['blocks'] is! int ||
        j['parts'] is! Map) {
      throw const FormatException('not Zaagify edits (version 1)');
    }
    final parts = <int, BlockEdit>{};
    for (final e in (j['parts'] as Map).entries) {
      final i = int.tryParse('${e.key}');
      if (i == null || e.value is! Map) throw const FormatException('bad part');
      final b = BlockEdit.fromJson(e.value as Map);
      if (!b.isEmpty) parts[i] = b;
    }
    final ar = j['arrangement'];
    return ZaagEdits(
      input: j['input'] as String,
      blocks: j['blocks'] as int,
      cut: j['cut'] is String ? j['cut'] as String : '',
      pitch: ((j['pitch'] as num?)?.toInt() ?? 0).clamp(-12, 12),
      parts: parts,
      arrangement: ar is Map ? Arrangement.fromJson(ar) : null,
      // Kick changes that can't be read are left out (the rest stays).
      kicks: KickEdits.fromJson(j['hits']),
      melody: MelodyEdits.fromJson(j['melody']),
      takes: [
        if (j['takes'] case final List l)
          for (final t in l) ?Take.fromJson(t),
      ],
      grid: EditGrid.fromJson(j['grid']),
      ending: Ending.values.asNameMap()[j['ending']],
      designs: _known(DesignUse.fromJson(j['designs'])),
      order: SongOrder.fromJson(j['order']),
      seams: {
        if (j['seams'] case final List l)
          for (final b in l)
            if (b is int && b > 0) b,
      },
      mix: MixEdits.fromJson(j['mix']),
      studio: StudioEdits.fromJson(j['studio']),
    );
  }
}

/// Which style an [Arrangement] was made for: a different structure,
/// amount, ending, block length, drop or break length or randomize level
/// re-arranges around the pins. (The take is not in it: a frozen
/// arrangement stays on Redo.)
String arrangementBasis(ZaagOptions o, Analysis a) =>
    '${o.structure.name}|${o.amount.name}|${o.ending.name}|'
    '${(16 * a.beatSec).toStringAsFixed(2)}|'
    '${o.dropLen.name}|${o.breakLen.name}|${o.randomize.name}'
    '${o.djMode ? '|dj' : ''}';

/// Distinct bars (0-based from [part]'s start) whose kicks stop inside
/// [part]: kick pauses that start after the part's start and end before
/// its end, minus the stop of a drop opening ([ZaagPlan.openers]). A
/// stutter's two holes count once.
List<int> stopBarsIn(ZaagPlan plan, Analysis a, Section part) {
  // The song bar playing at [t].
  int barAt(double t) {
    var bar = 0;
    for (var b = 0; b < a.bars && a.downbeatIndex(b) < a.beats.length; b++) {
      if (a.barStart(b) <= t + 1e-6) bar = b;
    }
    return bar;
  }

  final openerEnds = [
    for (final op in plan.openers)
      if (op.start >= part.start - 1e-3 && op.start < part.end) op.end,
  ];
  final first = barAt(part.start);
  final bars = <int>{};
  for (final p in plan.pauses) {
    if (!p.cutKicks) continue;
    if (p.start <= part.start + 1e-6 || p.end >= part.end - 1e-3) continue;
    if (openerEnds.any((e) => (p.end - e).abs() < 1e-3)) continue;
    bars.add(barAt(p.start) - first);
  }
  return bars.toList()..sort();
}

/// Start time of each 4-bar block.
List<double> blockStarts(Analysis a) => [
  for (var i = 0; i < a.bars ~/ 4; i++) a.barStart(4 * i),
];

/// The block playing at [t] (clamped to the blocks).
int blockAt(List<double> starts, double t) {
  if (starts.isEmpty) return 0;
  var lo = 0;
  for (var i = 0; i < starts.length; i++) {
    if (starts[i] <= t + 1e-3) lo = i;
  }
  return lo;
}

/// One bar of the song as the planner reads it: the note the kicks follow
/// (the chord root, or a safe note where the chord is unsure), how clearly
/// the bass plays one note there, and the key in force.
class BarInfo {
  final int bar;
  final double start, end; // seconds
  final int rootPc; // pitch class
  final double clarity; // see [Analysis.barBassClarity]; 0 = not measured

  /// No clear bass note, or an unsure chord or key: fills keep to root,
  /// fifth and octave here (the planner's [unsureBar] rule).
  final bool loose;

  /// The key in force and how sure the analysis is of it and of the
  /// chord (0..1; 1 when not measured).
  final SongKey key;
  final double keyConf;
  final double rootConf;
  const BarInfo(
    this.bar,
    this.start,
    this.end,
    this.rootPc,
    this.clarity,
    this.loose, {
    this.key = const SongKey(0, false, 0),
    this.keyConf = 1,
    this.rootConf = 1,
  });
}

/// The bars of [a] as [plan] plays them: its notes ([ZaagPlan.barNotes])
/// and unsure bars, which follow the plan's sections. Without a plan (or
/// one made for other bars) the analysis' own reading, as a plan without
/// sections would play it.
List<BarInfo> barInfos(Analysis a, {ZaagPlan? plan}) {
  final n = a.bars;
  final fromPlan =
      plan != null && plan.barNotes.length == n && plan.barLoose.length == n;
  final cl = a.barBassClarity;
  double conf(List<double> v, int b) =>
      v.isEmpty ? 1.0 : v[b.clamp(0, v.length - 1)];
  double at(int bar) {
    final i = a.downbeat + 4 * bar;
    if (i < a.beats.length) return a.beats[i];
    return math.min(
      a.duration,
      a.beats.last + (i - a.beats.length + 1) * a.beatSec,
    );
  }

  return [
    for (var b = 0; b < n; b++)
      () {
        final c = cl.isEmpty ? 0.0 : cl[b.clamp(0, cl.length - 1)];
        return BarInfo(
          b,
          at(b),
          math.min(a.duration, at(b + 1)),
          fromPlan ? plan.barNotes[b] : safeRoot(a, b),
          c,
          fromPlan ? plan.barLoose[b] : unsureBar(a, b),
          key: a.keyAt(b),
          keyConf: conf(a.barKeyConf, b),
          rootConf: conf(a.barRootConf, b),
        );
      }(),
  ];
}

/// A named run of blocks for the editor ("Intro", "Drop 2", "Break 1").
class Part {
  final int from, to; // blocks [from, to)
  final bool kicks;
  final String label;
  const Part(this.from, this.to, this.kicks, this.label);
}

/// [seams]: where one starts though nothing changes there (see
/// [ZaagEdits.seams]).
List<Part> partsOf(
  List<bool> on, {
  double? endTime,
  List<double>? starts,
  Set<int> seams = const {},
}) {
  final n = on.length;
  if (n == 0) return const [];
  if (!on.contains(false) && seams.isEmpty) {
    return [Part(0, n, true, 'Whole song')];
  }
  // Blocks starting at or after the ending's cut.
  var cut = n;
  if (endTime != null && starts != null) {
    for (var i = 0; i < n && i < starts.length; i++) {
      if (starts[i] >= endTime - 1e-3) {
        cut = i;
        break;
      }
    }
  }
  final parts = <Part>[];
  var drops = 0, breaks = 0;
  for (var i = 0; i < cut;) {
    var j = i;
    while (j < cut && on[j] == on[i] && (j == i || !seams.contains(j))) {
      j++;
    }
    final String label;
    if (on[i]) {
      label = 'Drop ${++drops}';
    } else if (i == 0) {
      label = 'Intro';
    } else if (j >= n) {
      label = 'Outro';
    } else {
      label = 'Break ${++breaks}';
    }
    parts.add(Part(i, j, on[i], label));
    i = j;
  }
  if (cut < n) parts.add(Part(cut, n, false, 'Cut (ending)'));
  return parts;
}

/// Loudness in dB per [step] seconds (the last window may be shorter),
/// shifted by [gainDb], kept in -60..0 and rounded to 0.1 dB.
List<double> loudnessDb(
  Float32List stereo,
  int sr,
  int frames, {
  double step = 0.05,
  double gainDb = 0,
}) {
  final n = math.max(1, (step * sr).round());
  final out = <double>[];
  for (var i = 0; i < frames; i += n) {
    final e = math.min(frames, i + n);
    var s = 0.0;
    for (var j = i; j < e; j++) {
      s +=
          stereo[2 * j] * stereo[2 * j] + stereo[2 * j + 1] * stereo[2 * j + 1];
    }
    final db = 10 * math.log(s / (2 * (e - i)) + 1e-12) / math.ln10 + gainDb;
    out.add((db.clamp(-60.0, 0.0) * 10).round() / 10);
  }
  return out;
}

/// [u], known in this isolate from here on.
DesignUse? _known(DesignUse? u) {
  DesignRegistry.use(u);
  return u;
}
