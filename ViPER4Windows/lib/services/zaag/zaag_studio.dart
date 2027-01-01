// What the user lays over an edit in the Studio: effects on a track, effects
// for a stretch of it (blocks), a beat of their own, and sounds.
//
// All of it comes after the edit: with none of it the edit is what it was. A
// place is a beat of the edit from its first downbeat on, as in the mixer (see
// zaag_track_mix.dart).

import 'dart:convert';
import 'dart:math' as math;

import 'zaag_perc.dart' show PercVoice;
import 'zaag_track_mix.dart';

double _num(Object? v, double otherwise) =>
    v is num && v.isFinite ? v.toDouble() : otherwise;

double _round(double v) => (v * 1000).round() / 1000;

// -------------------------------------------------------------- track effects

/// A knob of a track's effects (saved by name).
enum FxKnob {
  low('Bass', 'How deep it is', -12, 12),
  mid('Middle', 'Voices and the body of sounds', -12, 12),
  high('Bright', 'Sparkle and air', -12, 12),
  filter('Filter', 'Left: dull, as through a wall. Right: thin, no bass'),
  drive('Dirt', 'Rough and loud', 0, 1),
  squash('Squash', 'Quiet and loud come closer: fatter', 0, 1),
  echo('Echo', 'Repeats on the beat', 0, 1),
  space('Room', 'From dry to a big hall', 0, 1),
  width('Wide', 'Left: from the middle. Right: all around'),
  pan('Left / right', 'Where it stands');

  final String label, help;
  final double min, max;
  const FxKnob(this.label, this.help, [this.min = -1, this.max = 1]);

  bool get isDb => max > 1;

  String show(double v) => switch (this) {
    _ when v.abs() < .005 => isDb ? '0 dB' : 'Off',
    _ when isDb => '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)} dB',
    filter => '${v < 0 ? 'Dull' : 'Thin'} ${(v.abs() * 100).round()}',
    width => v <= -.995 ? 'Middle' : '${v > 0 ? '+' : ''}${(v * 100).round()}',
    pan => '${v < 0 ? 'Left' : 'Right'} ${(v.abs() * 100).round()}',
    _ => '${(v * 100).round()}%',
  };
}

/// The effects of one track: what each knob is at (0: it does nothing).
class TrackFx {
  final Map<FxKnob, double> _at;
  const TrackFx._(this._at);
  static const none = TrackFx._({});

  factory TrackFx(Map<FxKnob, double> at) => TrackFx._({
    for (final k in FxKnob.values)
      if (at[k] case final v? when v.isFinite && v != 0)
        k: _round(v.clamp(k.min, k.max).toDouble()),
  });

  double of(FxKnob k) => _at[k] ?? 0;
  bool get isPlain => _at.isEmpty;

  /// Whether it goes on sounding after what it is put on.
  bool get rings => of(FxKnob.echo) > 0 || of(FxKnob.space) > 0;

  TrackFx put(FxKnob k, double v) => TrackFx({..._at, k: v});

  Map<String, Object> toJson() => {
    for (final e in _at.entries) e.key.name: e.value,
  };
  static TrackFx fromJson(Object? j) => j is! Map
      ? none
      : TrackFx({for (final k in FxKnob.values) k: _num(j[k.name], 0)});

  @override
  bool operator ==(Object other) =>
      other is TrackFx && FxKnob.values.every((k) => of(k) == other.of(k));
  @override
  int get hashCode => Object.hashAll([for (final k in FxKnob.values) of(k)]);
}

/// Effects with one click.
enum FxPreset {
  clean('Clean', 'eraser', 'No effects', {}),
  deep('Deeper', 'subwoofer', 'More bass', {FxKnob.low: 5, FxKnob.squash: .2}),
  bright('Brighter', 'sun', 'More sparkle', {FxKnob.high: 5, FxKnob.mid: 1}),
  dirty('Dirty', 'flame', 'Rough and loud', {
    FxKnob.drive: .55,
    FxKnob.high: 1.5,
  }),
  fat('Fat', 'anvil', 'Thick and steady', {
    FxKnob.squash: .7,
    FxKnob.drive: .2,
    FxKnob.low: 2,
  }),
  hall('Big hall', 'hall', 'As in a huge room', {
    FxKnob.space: .55,
    FxKnob.width: .3,
  }),
  echoes('Echo', 'echo', 'Repeats on the beat', {FxKnob.echo: .5}),
  dream('Dream', 'cloud', 'Soft, wide and far', {
    FxKnob.filter: -.3,
    FxKnob.space: .5,
    FxKnob.echo: .25,
    FxKnob.width: .5,
  }),
  radio('Old radio', 'radio', 'Small and thin', {
    FxKnob.filter: .5,
    FxKnob.high: -9,
    FxKnob.mid: 5,
    FxKnob.drive: .25,
    FxKnob.width: -1,
  }),
  muffled('Next door', 'door', 'As through a wall', {FxKnob.filter: -.65});

  final String label, icon, help;
  final Map<FxKnob, double> at;
  const FxPreset(this.label, this.icon, this.help, this.at);

  TrackFx get fx => TrackFx(at);
  static FxPreset? of(TrackFx fx) =>
      values.where((p) => p.fx == fx).firstOrNull;
}

// -------------------------------------------------------------- effect blocks

/// An effect for a stretch of the song (saved by name). [beats]: how long a new
/// one is.
enum BlockFx {
  underwater('Underwater', 'fish', 'Dull and deep', 16),
  radio('Old radio', 'radio', 'Small and thin', 16),
  noBass('No bass', 'nobass', 'The low end goes', 8),
  rise('Rising filter', 'rise', 'The low end goes bit by bit', 16),
  open('Open up', 'unlock', 'From dull to clear', 16),
  close('Close down', 'lock', 'From clear to dull', 16),
  stutter('Stutter', 'stutter', 'The same bit again and again', 4),
  gate('Chop chop', 'scissors', 'On and off on the beat', 8),
  echo('Echo', 'echo', 'What plays here is repeated', 4),
  hall('Big hall', 'hall', 'Rings out after it', 4),
  crunch('Broken', 'invader', 'As from an old game', 8),
  spin('Spin around', 'tornado', 'From ear to ear', 16),
  tapeStop('Slow to a stop', 'vinyl', 'Like a record being stopped', 4),
  reverse('Backwards', 'rewind', 'This bit plays backwards', 4),
  fadeIn('Fade in', 'fadein', 'From nothing to full', 16),
  fadeOut('Fade out', 'fadeout', 'From full to nothing', 16),
  silence('Silence', 'mute', 'Nothing at all', 1);

  final String label, icon, help;
  final double beats;
  const BlockFx(this.label, this.icon, this.help, this.beats);

  /// Whether it goes on sounding after its end.
  bool get rings => this == echo || this == hall;

  /// Whether it plays what is somewhere else in its stretch.
  bool get moves => this == stutter || this == tapeStop || this == reverse;

  /// Whether it belongs at the end of a part, into the next one (else it is for
  /// the whole part).
  bool get atEnd => const {
    stutter,
    tapeStop,
    echo,
    hall,
    silence,
    reverse,
    rise,
    fadeOut,
  }.contains(this);

  /// Whether it can come in, or go, bit by bit (see [FxBlock.smoothIn]): one
  /// that is not heard at that end anyway, or is a hit of its own, can not.
  bool get canEaseIn => const {
    underwater,
    radio,
    noBass,
    open,
    gate,
    crunch,
    spin,
    fadeIn,
    silence,
  }.contains(this);
  bool get canEaseOut => const {
    underwater,
    radio,
    noBass,
    rise,
    close,
    gate,
    crunch,
    spin,
    fadeOut,
    silence,
  }.contains(this);

  /// Whether [FxBlock.amount] does anything.
  bool get hasAmount =>
      !const {tapeStop, reverse, fadeIn, fadeOut, silence}.contains(this);
}

class FxBlock {
  final BlockFx fx;
  final double from, to;

  /// From a little to all of it, 0 to 1.
  final double amount;

  /// The one track it is on; null: on everything.
  final MixTrack? on;

  /// Whether it comes in, and goes, with a quick sweep instead of at once. (At
  /// once is right into a drop.)
  final bool smoothIn, smoothOut;
  const FxBlock(
    this.fx,
    this.from,
    this.to, {
    this.amount = .6,
    this.on,
    this.smoothIn = false,
    this.smoothOut = false,
  });

  /// How long that sweep is, beats.
  double get ease => math.min(to - from >= 8 ? 1 : .5, (to - from) / 4);

  FxBlock copyWith({
    BlockFx? fx,
    double? from,
    double? to,
    double? amount,
    Object? on = _keep,
    bool? smoothIn,
    bool? smoothOut,
  }) => FxBlock(
    fx ?? this.fx,
    from ?? this.from,
    to ?? this.to,
    amount: amount ?? this.amount,
    on: identical(on, _keep) ? this.on : on as MixTrack?,
    smoothIn: smoothIn ?? this.smoothIn,
    smoothOut: smoothOut ?? this.smoothOut,
  );

  Map<String, Object> toJson() => {
    'fx': fx.name,
    'from': _round(from),
    'to': _round(to),
    'amount': _round(amount),
    if (on case final t?) 'on': t.name,
    if (smoothIn) 'in': true,
    if (smoothOut) 'out': true,
  };
  static FxBlock? fromJson(Object? j) {
    if (j is! Map) return null;
    final fx = BlockFx.values.asNameMap()[j['fx']];
    final from = _num(j['from'], 0), to = _num(j['to'], 0);
    // (On a track this app does not know: on none, not on all.)
    final on = MixTrack.values.asNameMap()[j['on']];
    if (fx == null || to <= from || (j['on'] != null && on == null)) {
      return null;
    }
    return FxBlock(
      fx,
      from,
      to,
      amount: _num(j['amount'], .6).clamp(0, 1).toDouble(),
      on: on,
      smoothIn: j['in'] == true,
      smoothOut: j['out'] == true,
    );
  }
}

const _keep = Object();

// --------------------------------------------------------------------- sounds

/// A sound of the app to put in the song (saved by name).
enum StudioSound {
  riser('Riser', 'rocket', 'Rises up to its end', 16),
  fall('Fall', 'comet', 'Falls away from its start', 8),
  whoosh('Whoosh', 'wind', 'Flies past', 4),
  impact('Impact', 'boom', 'A big boom', 8),
  sub('Deep drop', 'anchor', 'A low one that sinks', 4),
  crash('Crash', 'cymbal', 'A cymbal', 4),
  crashBack('Crash backwards', 'cymbalback', 'A cymbal that comes in', 4),
  roll('Snare roll', 'snare', 'Faster and faster', 8),
  claps('Clap build', 'clap', 'Claps, faster and faster', 8),
  horn('Horn', 'trumpet', 'A short blast in the key of the song', 1);

  final String label, icon, help;
  final double beats;
  const StudioSound(this.label, this.icon, this.help, this.beats);

  /// Whether it leads into what comes after it (else it starts something).
  bool get leads =>
      const {riser, whoosh, crashBack, roll, claps}.contains(this);

  /// How long one that just plays is, seconds.
  double get sec => switch (this) {
    impact => 3.2,
    sub => 1.8,
    horn => .55,
    _ => 2,
  };

  /// Whether it is made as long as its clip (else it just plays).
  bool get fills => const {riser, fall, whoosh, roll, claps}.contains(this);
}

/// A sound on the timeline: one of the app's, or a file of the user's.
class SoundClip {
  final StudioSound? sound;

  /// The name of the file in the app's folder of sounds, and what it is called.
  final String file, name;
  final double at, beats, db;
  final int semi;
  final bool back;
  const SoundClip({
    this.sound,
    this.file = '',
    this.name = '',
    required this.at,
    required this.beats,
    this.db = 0,
    this.semi = 0,
    this.back = false,
  });

  String get label => sound?.label ?? name;
  String get icon => sound?.icon ?? 'folder';

  SoundClip copyWith({
    double? at,
    double? beats,
    double? db,
    int? semi,
    bool? back,
  }) => SoundClip(
    sound: sound,
    file: file,
    name: name,
    at: at ?? this.at,
    beats: beats ?? this.beats,
    db: db ?? this.db,
    semi: semi ?? this.semi,
    back: back ?? this.back,
  );

  Map<String, Object> toJson() => {
    if (sound case final s?)
      'sound': s.name
    else ...{
      'file': file,
      'name': name,
    },
    'at': _round(at),
    'beats': _round(beats),
    if (db != 0) 'db': _round(db),
    if (semi != 0) 'semi': semi,
    if (back) 'back': true,
  };
  static SoundClip? fromJson(Object? j) {
    if (j is! Map) return null;
    final sound = StudioSound.values.asNameMap()[j['sound']];
    final file = j['file'] is String ? j['file'] as String : '';
    final beats = _num(j['beats'], 0);
    // (A bare file name: never a way out of the app's folder.)
    if (sound == null && (file.isEmpty || file.contains(RegExp(r'[\\/:]'))) ||
        beats <= 0) {
      return null;
    }
    return SoundClip(
      sound: sound,
      file: sound == null ? file : '',
      name: j['name'] is String ? j['name'] as String : '',
      at: _num(j['at'], 0),
      beats: beats,
      db: _num(j['db'], 0).clamp(-24, 12).toDouble(),
      semi: _num(j['semi'], 0).round().clamp(-12, 12),
      back: j['back'] == true,
    );
  }
}

// ----------------------------------------------------------------------- beat

/// A row of the beat maker (saved by name).
enum BeatVoice {
  clap('Clap', PercVoice.clap, .42),
  snare('Snare', PercVoice.snare909, .4),
  hat('Hat', PercVoice.closedHat, .2),
  open('Open hat', PercVoice.openHat, .2),
  ride('Ride', PercVoice.ride, .16),
  shaker('Shaker', PercVoice.shaker, .2),
  rim('Click', PercVoice.rim, .3),
  crash('Crash', PercVoice.crash, .3);

  final String label;
  final PercVoice voice;

  /// How high its peak is at full level.
  final double level;
  const BeatVoice(this.label, this.voice, this.level);
}

/// One bar of a beat, 16 steps, over and over from [from] to [to].
class BeatLoop {
  final double from, to;

  /// The steps a voice plays on, bit by bit.
  final Map<BeatVoice, int> rows;
  const BeatLoop(this.from, this.to, this.rows);

  static const steps = 16;
  bool plays(BeatVoice v, int step) => (rows[v] ?? 0) & (1 << step) != 0;
  bool get isEmpty => rows.values.every((x) => x == 0);

  BeatLoop toggle(BeatVoice v, int step) =>
      BeatLoop(from, to, {...rows, v: (rows[v] ?? 0) ^ (1 << step)});
  BeatLoop over(double from, double to) => BeatLoop(from, to, rows);

  Map<String, Object> toJson() => {
    'from': _round(from),
    'to': _round(to),
    for (final e in rows.entries)
      if (e.value != 0) e.key.name: e.value,
  };
  static BeatLoop? fromJson(Object? j) {
    if (j is! Map) return null;
    final from = _num(j['from'], 0), to = _num(j['to'], 0);
    final rows = {
      for (final v in BeatVoice.values)
        if (_num(j[v.name], 0).round() & 0xffff case final m when m != 0) v: m,
    };
    return to <= from || rows.isEmpty ? null : BeatLoop(from, to, rows);
  }
}

int _mask(List<int> steps) => steps.fold(0, (m, s) => m | 1 << s);

/// Beats with one click.
enum BeatPreset {
  claps('Claps', 'clap'),
  march('Claps and hats', 'drumkit'),
  drive('Driving hats', 'hihat'),
  latin('Latin', 'maracas'),
  busy('Everything', 'pads');

  final String label, icon;
  const BeatPreset(this.label, this.icon);

  Map<BeatVoice, int> get rows => switch (this) {
    claps => {
      BeatVoice.clap: _mask(const [4, 12]),
    },
    march => {
      BeatVoice.clap: _mask(const [4, 12]),
      BeatVoice.hat: _mask(const [2, 6, 10, 14]),
    },
    drive => {
      BeatVoice.open: _mask(const [2, 6, 10, 14]),
      BeatVoice.hat: _mask(const [0, 1, 3, 4, 5, 7, 8, 9, 11, 12, 13, 15]),
    },
    latin => {
      BeatVoice.snare: _mask(const [3, 6, 11, 14]),
      BeatVoice.shaker: _mask(const [2, 6, 10, 14]),
      BeatVoice.rim: _mask(const [7, 15]),
    },
    busy => {
      BeatVoice.clap: _mask(const [4, 12]),
      BeatVoice.snare: _mask(const [14, 15]),
      BeatVoice.hat: _mask(const [1, 3, 5, 7, 9, 11, 13, 15]),
      BeatVoice.open: _mask(const [2, 6, 10, 14]),
      BeatVoice.ride: _mask(const [0, 4, 8, 12]),
    },
  };
}

// ------------------------------------------------------------------ all of it

/// Everything the Studio lays over an edit. Never changed in place.
class StudioEdits {
  final Map<MixTrack, TrackFx> _fx;
  final List<FxBlock> blocks;
  final List<SoundClip> clips;
  final List<BeatLoop> loops;

  /// What the app put on by itself when the edit was made; null: that was not
  /// asked (it may still do it).
  final StudioEdits? given;
  const StudioEdits._(
    this._fx,
    this.blocks,
    this.clips,
    this.loops, [
    this.given,
  ]);
  static const none = StudioEdits._({}, [], [], []);

  /// The same as what the app itself put on (see zaag_auto_fx.dart): all that
  /// is changed from here on is the user's.
  StudioEdits get asGiven {
    final bare = StudioEdits._(_fx, blocks, clips, loops);
    return StudioEdits._(_fx, blocks, clips, loops, bare);
  }

  /// Whether the user changed nothing of it.
  bool get untouched =>
      given == null ? isEmpty : jsonEncode(_own()) == jsonEncode(given!._own());

  TrackFx fxOf(MixTrack t) => _fx[t] ?? TrackFx.none;

  StudioEdits withFx(MixTrack t, TrackFx fx) => StudioEdits._(
    {
      for (final e in _fx.entries)
        if (e.key != t) e.key: e.value,
      if (!fx.isPlain) t: fx,
    },
    blocks,
    clips,
    loops,
    given,
  );
  StudioEdits withBlocks(List<FxBlock> x) =>
      StudioEdits._(_fx, List.unmodifiable(x), clips, loops, given);
  StudioEdits withClips(List<SoundClip> x) =>
      StudioEdits._(_fx, blocks, List.unmodifiable(x), loops, given);
  StudioEdits withLoops(List<BeatLoop> x) =>
      StudioEdits._(_fx, blocks, clips, List.unmodifiable(x), given);

  bool get isEmpty =>
      _fx.isEmpty && blocks.isEmpty && clips.isEmpty && loops.isEmpty;

  /// Whether track [t] has to go through something of its own.
  bool touches(MixTrack t) => !fxOf(t).isPlain || blocks.any((b) => b.on == t);

  /// Whether the singing goes through something else than the song does.
  bool get needsVoice =>
      fxOf(MixTrack.vocals) != fxOf(MixTrack.song) ||
      blocks.any((b) => b.on == MixTrack.vocals || b.on == MixTrack.song);

  /// The bar of a beat that plays at [beat]; null: none.
  BeatLoop? loopAt(double beat) =>
      loops.where((l) => l.from <= beat && beat < l.to).firstOrNull;

  /// With [loop] in its stretch, in place of what played there.
  StudioEdits putLoop(BeatLoop loop) => withLoops(
    [
      for (final l in loops) ...[
        if (l.from < loop.from) l.over(l.from, math.min(l.to, loop.from)),
        if (l.to > loop.to) l.over(math.max(l.from, loop.to), l.to),
      ],
      if (!loop.isEmpty) loop,
    ]..sort((a, b) => a.from.compareTo(b.from)),
  );

  /// What of it is where the blocks [from] (the old one of each new one) go; a
  /// stretch is cut where its blocks are. [tail]: what is after the last one
  /// comes along.
  StudioEdits carried(List<int> from, {required int blocks, bool tail = true}) {
    const size = 16.0;
    // Runs of blocks that stay together, as (old start, old end, moved by).
    final runs = <(double, double, double)>[];
    for (var i = 0; i < from.length;) {
      var e = i + 1;
      while (e < from.length && from[e] == from[e - 1] + 1) {
        e++;
      }
      final open = e == from.length && (tail || from[e - 1] == blocks - 1);
      runs.add((
        i == 0 && from[i] == 0 ? double.negativeInfinity : size * from[i],
        open ? double.infinity : size * (from[e - 1] + 1),
        size * (i - from[i]),
      ));
      i = e;
    }
    Iterable<(double, double)> spans(double a, double b) sync* {
      for (final (lo, hi, by) in runs) {
        final x = math.max(a, lo), y = math.min(b, hi);
        if (y - x > 1e-6) yield (x + by, y + by);
      }
    }

    return StudioEdits._(
      _fx,
      [
        for (final b in this.blocks)
          for (final (x, y) in spans(b.from, b.to)) b.copyWith(from: x, to: y),
      ],
      // (A sound goes where its start goes.)
      [
        for (final c in clips)
          for (final (lo, hi, by) in runs)
            if (c.at >= lo && c.at < hi) c.copyWith(at: c.at + by),
      ],
      [
        for (final l in loops)
          for (final (x, y) in spans(l.from, l.to)) l.over(x, y),
      ]..sort((a, b) => a.from.compareTo(b.from)),
      given?.carried(from, blocks: blocks, tail: tail),
    );
  }

  /// What of it is heard between the beats [from] and [to], as a text that is
  /// another one when it changes. [lag]: for how many beats an echo is heard.
  String keyAt(double from, double to, {double lag = 8}) {
    final out = StringBuffer();
    for (final e in _fx.entries) {
      out.write('${e.key.index}${jsonEncode(e.value.toJson())}');
    }
    for (final b in blocks) {
      if (b.from < to && b.to + (b.fx.rings ? lag : 0) > from) {
        out.write(jsonEncode(b.toJson()));
      }
    }
    for (final c in clips) {
      if (c.at < to && c.at + math.max(c.beats, lag) > from) {
        out.write(jsonEncode(c.toJson()));
      }
    }
    for (final l in loops) {
      if (l.from < to && l.to + 2 > from) out.write(jsonEncode(l.toJson()));
    }
    return out.toString();
  }

  /// The files it plays.
  Set<String> get files => {
    for (final c in clips)
      if (c.sound == null) c.file,
  };

  Map<String, Object> toJson() => {
    ..._own(),
    if (given case final g?) 'given': g._own(),
  };

  Map<String, Object> _own() => {
    if (_fx.isNotEmpty)
      'fx': {for (final e in _fx.entries) e.key.name: e.value.toJson()},
    if (blocks.isNotEmpty) 'blocks': [for (final b in blocks) b.toJson()],
    if (clips.isNotEmpty) 'sounds': [for (final c in clips) c.toJson()],
    if (loops.isNotEmpty) 'beat': [for (final l in loops) l.toJson()],
  };
  static StudioEdits fromJson(Object? j) {
    if (j is! Map) return none;
    List<T> all<T>(Object? x, T? Function(Object?) f) => [
      if (x is List)
        for (final v in x) ?f(v),
    ];
    final fx = j['fx'];
    return StudioEdits._(
      {
        if (fx is Map)
          for (final t in MixTrack.values)
            if (TrackFx.fromJson(fx[t.name]) case final f when !f.isPlain) t: f,
      },
      all(j['blocks'], FxBlock.fromJson),
      all(j['sounds'], SoundClip.fromJson),
      all(j['beat'], BeatLoop.fromJson),
      j['given'] is Map
          ? fromJson({...j['given'] as Map}..remove('given'))
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StudioEdits &&
      jsonEncode(toJson()) == jsonEncode(other.toJson());
  @override
  int get hashCode => jsonEncode(toJson()).hashCode;
}
