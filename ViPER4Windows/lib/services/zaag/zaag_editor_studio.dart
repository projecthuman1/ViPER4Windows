// What the user lays over the edit in the Studio (see zaag_studio.dart), as
// changes of the edit: effects on a track, effect blocks, sounds and the beat.
part of 'zaag_editor_controller.dart';

/// The effect block or the sound that is picked (by its place in the list).
typedef StudioPick = ({bool sound, int i});

extension ZaagStudio on ZaagEditorController {
  StudioEdits get studio => edits.studio;

  void _studioTo(StudioEdits s, {bool done = true}) {
    _overTo(edits.withStudio(s), moved: s != edits.studio, done: done);
    if (_pickGone) _studioPick = null;
  }

  bool get _pickGone {
    final p = _studioPick;
    return p != null && p.i >= (p.sound ? studio.clips : studio.blocks).length;
  }

  // ------------------------------------------------------------ what is picked

  StudioPick? get studioPick => _pickGone ? null : _studioPick;
  void pickStudio(StudioPick? p) {
    if (p == _studioPick) return;
    _studioPick = p;
    if (p != null) {
      // (One thing at a time: Delete must be clear.)
      hitSel = {};
      noteSel = {};
    }
    _tell();
  }

  FxBlock? get pickedBlock => switch (studioPick) {
    (sound: false, :final i) => studio.blocks[i],
    _ => null,
  };
  SoundClip? get pickedClip => switch (studioPick) {
    (sound: true, :final i) => studio.clips[i],
    _ => null,
  };

  // ------------------------------------------------------------------- places

  /// The length of the edit in beats from its first downbeat.
  double get songBeats => math.max(1, EditBeats(a).at(a.duration));

  /// The beats of the picked parts, else of the part at [block].
  (double, double) beatsOfPart([int block = 0]) {
    final s = selection, p = partAt(block);
    final (from, to) = s ?? (p == null ? (0, blocks) : (p.from, p.to));
    return (16.0 * from, to >= blocks ? songBeats : 16.0 * to);
  }

  // ------------------------------------------------------------ track effects

  void setFxKnob(MixTrack t, FxKnob k, double v, {bool done = true}) =>
      _studioTo(studio.withFx(t, studio.fxOf(t).put(k, v)), done: done);
  void setTrackFx(MixTrack t, TrackFx fx) => _studioTo(studio.withFx(t, fx));

  // ------------------------------------------------------------ effect blocks

  /// Puts [fx] on the picked part (else the one at [block]), where it belongs
  /// there; or at beat [at]. Gives its place.
  (double, double) addFx(
    BlockFx fx, {
    int block = 0,
    double? at,
    MixTrack? on,
  }) {
    final (from, to) = beatsOfPart(block);
    final len = math.min(fx.beats, to - from);
    final (x, y) = at != null
        ? (at, at + fx.beats)
        : fx.atEnd
        ? (to - len, to)
        : fx == BlockFx.fadeIn
        ? (from, from + len)
        : (from, to);
    final b = _settled(FxBlock(fx, x, y, on: on));
    _studioPick = (sound: false, i: studio.blocks.length);
    _studioTo(studio.withBlocks([...studio.blocks, b]));
    _say('${fx.label} is in. Drag it, or pull its ends.');
    return (x, y);
  }

  /// (Put somewhere else, it starts and ends as fits there, unless the user
  /// chose that.)
  void setBlock(int i, FxBlock b, {bool done = true}) {
    final was = studio.blocks[i], fit = _settled(was);
    final moved = was.from != b.from || was.to != b.to;
    final own = was.smoothIn != fit.smoothIn || was.smoothOut != fit.smoothOut;
    final now = moved && !own ? _settled(b) : b;
    _studioTo(
      studio.withBlocks([
        for (final (j, x) in studio.blocks.indexed) j == i ? now : x,
      ]),
      done: done,
    );
  }

  FxBlock _settled(FxBlock b) =>
      settled(b, plan, EditBeats(a), others: studio.blocks);

  // ------------------------------------------------------------------- sounds

  /// Puts a sound in: one that leads somewhere ends where the picked part (else
  /// the one at [block]) does, any other starts with it; or at beat [at].
  /// Gives its place.
  (double, double) addSound(StudioSound s, {int block = 0, double? at}) {
    final (from, to) = beatsOfPart(block);
    final beats = s.fills ? math.min(s.beats, to - from) : s.sec / a.beatSec;
    final start = at ?? (s.leads ? math.max(0.0, to - beats) : from);
    return _addClip(SoundClip(sound: s, at: start, beats: beats));
  }

  /// Puts a file of the user's in, [sec] long.
  (double, double) addOwnSound(
    String file,
    String name,
    double sec, {
    int block = 0,
    double? at,
  }) => _addClip(
    SoundClip(
      file: file,
      name: name,
      at: at ?? beatsOfPart(block).$1,
      beats: math.max(.25, sec / a.beatSec),
    ),
  );

  (double, double) _addClip(SoundClip c) {
    _studioPick = (sound: true, i: studio.clips.length);
    _studioTo(studio.withClips([...studio.clips, c]));
    _say('${c.label} is in. Drag it where you want it.');
    return (c.at, c.at + c.beats);
  }

  void setClip(int i, SoundClip c, {bool done = true}) => _studioTo(
    studio.withClips([
      for (final (j, x) in studio.clips.indexed) j == i ? c : x,
    ]),
    done: done,
  );

  // --------------------------------------------------------- blocks and sounds

  void removeStudio(StudioPick p) {
    _studioPick = null;
    _studioTo(
      p.sound
          ? studio.withClips([...studio.clips]..removeAt(p.i))
          : studio.withBlocks([...studio.blocks]..removeAt(p.i)),
    );
  }

  /// The same once more, right after it.
  void doubleStudio(StudioPick p) {
    if (p.sound) {
      final x = studio.clips[p.i];
      _addClip(x.copyWith(at: x.at + x.beats));
    } else {
      final x = studio.blocks[p.i];
      _studioPick = (sound: false, i: studio.blocks.length);
      _studioTo(
        studio.withBlocks([
          ...studio.blocks,
          x.copyWith(from: x.to, to: 2 * x.to - x.from),
        ]),
      );
    }
  }

  /// An effect block in two at beat [at].
  void cutBlock(int i, double at) {
    final b = studio.blocks[i];
    if (at <= b.from + .1 || at >= b.to - .1) return;
    _studioTo(
      studio.withBlocks([
        for (final (j, x) in studio.blocks.indexed)
          if (j == i) b.copyWith(to: at, smoothOut: false) else x,
        b.copyWith(from: at, smoothIn: false),
      ]),
    );
  }

  /// What [pickFrom] to [pickTo] has of effects ([sound]: of sounds).
  List<int> studioIn(double from, double to, {required bool sound}) => [
    if (sound)
      for (final (i, x) in studio.clips.indexed)
        if (x.at < to && x.at + x.beats > from + 1e-3) i,
    if (!sound)
      for (final (i, b) in studio.blocks.indexed)
        if (b.from < to && b.to > from + 1e-3) i,
  ];

  /// Takes the effects (or the sounds) of the picked part out again.
  void clearStudio({required bool sound, int block = 0}) {
    final (from, to) = beatsOfPart(block);
    final out = {...studioIn(from, to, sound: sound)};
    if (out.isEmpty) return;
    _studioPick = null;
    _studioTo(
      sound
          ? studio.withClips([
              for (final (i, x) in studio.clips.indexed)
                if (!out.contains(i)) x,
            ])
          : studio.withBlocks([
              for (final (i, x) in studio.blocks.indexed)
                if (!out.contains(i)) x,
            ]),
    );
  }

  // --------------------------------------------------------------------- beat

  /// The bar of the beat in the picked part (else the one at [block]); null:
  /// none there.
  BeatLoop? beatIn([int block = 0]) {
    final (from, to) = beatsOfPart(block);
    return studio.loops
        .where((l) => l.from < to - 1e-3 && l.to > from + 1e-3)
        .firstOrNull;
  }

  /// One step of the beat in the picked part on or off.
  void toggleStep(BeatVoice v, int step, {int block = 0}) {
    final (from, to) = beatsOfPart(block);
    final now = beatIn(block) ?? BeatLoop(from, to, const {});
    _studioTo(studio.putLoop(now.over(from, to).toggle(v, step)));
  }

  /// The beat [rows] in the picked part (none of them: no beat).
  void setBeat(Map<BeatVoice, int> rows, {int block = 0}) {
    final (from, to) = beatsOfPart(block);
    _studioTo(studio.putLoop(BeatLoop(from, to, rows)));
  }

  /// The beat of the picked part in every drop.
  void beatInDrops({int block = 0}) {
    final now = beatIn(block);
    if (now == null) return;
    var s = studio;
    for (final p in parts) {
      if (p.kicks) {
        s = s.putLoop(
          now.over(16.0 * p.from, p.to >= blocks ? songBeats : 16.0 * p.to),
        );
      }
    }
    _studioTo(s);
    _say('The same beat in every drop.');
    _tell();
  }
}
