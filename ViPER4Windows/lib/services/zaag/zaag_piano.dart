// The Zaagify editor's keyboard: its keys, what the user plays on them, and
// recording it. Two ways to record: along with the song (after a count-in),
// or one note at a time, each where the last one ended. What was played goes
// into the edit as a take when the recording stops ([ZaagTakes.addTake]).
//
// No widgets in here (see pages/zaag_piano.dart), and no sound engine: the
// sounds come through [PianoSound].

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PhysicalKeyboardKey;

import 'zaag_analysis.dart';
import 'zaag_editor_controller.dart';
import 'zaag_high.dart' show HighTone;
import 'zaag_edits.dart';
import 'zaag_kick_regen.dart' show scaleOf;
import 'zaag_melody.dart' show RemixSound;
import 'zaag_player.dart';

/// Plays the keys. A kick is one voice (a new one cuts the last), melody notes
/// ring together.
abstract class PianoSound extends ChangeNotifier {
  /// Gets the sounds of [midis] ready for playing at [at] seconds of the edit;
  /// called again with the same it does nothing.
  void prepare({
    required TakeKind kind,
    required List<int> midis,
    required double at,
    required HighTone high,
    RemixSound? sound,
  });

  /// Whether [midi] can be played right now.
  bool ready(int midi);

  /// How far the sounds are, 0 to 1 (1: all ready).
  double get progress;

  /// Key [midi] goes down / up. Returns the place in the song (seconds) that
  /// was heard at that moment, null when the song does not play or it is not
  /// known.
  Future<double?> down(int midi);
  Future<void> up(int midi);

  /// Every key up, at once.
  Future<void> silence();
}

/// What the user picked on the panel; saved with the editor's settings.
class PianoPrefs {
  bool open, fit, steps, countIn, click, alone, replace;
  TakeKind kind;
  TakeTidy tidy;
  RecreateHow how;

  /// Null: as the long kicks of the edit sing.
  HighTone? high;

  /// The melody's sound (null: the edit's own).
  RemixSound? sound;
  int octave;

  /// How much later than the sound the user's notes come in, milliseconds
  /// (headphones without a wire are late).
  int late;

  /// How long a tap lasts when notes go in one at a time, beats.
  double step;
  PianoPrefs({
    this.open = false,
    this.fit = true,
    this.steps = false,
    this.countIn = true,
    this.click = false,
    this.alone = true,
    this.replace = false,
    this.kind = TakeKind.kicks,
    this.tidy = TakeTidy.tight,
    this.how = RecreateHow.close,
    this.high,
    this.sound,
    this.octave = 0,
    this.late = 0,
    this.step = 1,
  });

  Map<String, dynamic> toJson() => {
    'open': open,
    'fit': fit,
    'steps': steps,
    'countIn': countIn,
    'click': click,
    'alone': alone,
    'replace': replace,
    'kind': kind.name,
    'tidy': tidy.name,
    'how': how.name,
    if (high != null) 'high': high!.name,
    if (sound != null) 'sound': sound!.name,
    'octave': octave,
    'late': late,
    'step': step,
  };

  factory PianoPrefs.fromJson(Object? j) {
    final p = PianoPrefs();
    if (j is! Map) return p;
    T? named<T extends Enum>(List<T> v, Object? n) {
      for (final x in v) {
        if (x.name == n) return x;
      }
      return null;
    }

    bool flag(String k, bool or) => j[k] is bool ? j[k] as bool : or;
    num of(String k, num or) =>
        j[k] is num && (j[k] as num).isFinite ? j[k] as num : or;
    return p
      ..open = flag('open', p.open)
      ..fit = flag('fit', p.fit)
      ..steps = flag('steps', p.steps)
      ..countIn = flag('countIn', p.countIn)
      ..click = flag('click', p.click)
      ..alone = flag('alone', p.alone)
      ..replace = flag('replace', p.replace)
      ..kind = named(TakeKind.values, j['kind']) ?? p.kind
      ..tidy = named(TakeTidy.values, j['tidy']) ?? p.tidy
      ..how = named(RecreateHow.values, j['how']) ?? p.how
      ..high = named(HighTone.values, j['high'])
      ..sound = named(RemixSound.values, j['sound'])
      ..octave = of('octave', 0).round().clamp(-1, 1)
      ..late = of('late', 0).round().clamp(-150, 300)
      ..step = of('step', 1).toDouble().clamp(0.25, 2);
  }
}

/// One key of the keyboard.
@immutable
class PianoKey {
  /// The note it plays; [kSongNote]: the one the song is on.
  final int midi;
  final String name;
  final bool black;

  /// The song's home note.
  final bool home;

  /// In the song's key.
  final bool fits;
  final PhysicalKeyboardKey? key;
  final String letter; // '' without one
  const PianoKey(
    this.midi,
    this.name, {
    this.black = false,
    this.home = false,
    this.fits = true,
    this.key,
    this.letter = '',
  });

  bool get song => midi == kSongNote;
}

typedef _L = (PhysicalKeyboardKey, String);
const _lower = <_L>[
  (PhysicalKeyboardKey.keyA, 'A'),
  (PhysicalKeyboardKey.keyS, 'S'),
  (PhysicalKeyboardKey.keyD, 'D'),
  (PhysicalKeyboardKey.keyF, 'F'),
  (PhysicalKeyboardKey.keyG, 'G'),
  (PhysicalKeyboardKey.keyH, 'H'),
  (PhysicalKeyboardKey.keyJ, 'J'),
  (PhysicalKeyboardKey.keyK, 'K'),
  (PhysicalKeyboardKey.keyL, 'L'),
];
const _upper = <_L>[
  (PhysicalKeyboardKey.keyQ, 'Q'),
  (PhysicalKeyboardKey.keyW, 'W'),
  (PhysicalKeyboardKey.keyE, 'E'),
  (PhysicalKeyboardKey.keyR, 'R'),
  (PhysicalKeyboardKey.keyT, 'T'),
  (PhysicalKeyboardKey.keyY, 'Y'),
  (PhysicalKeyboardKey.keyU, 'U'),
  (PhysicalKeyboardKey.keyI, 'I'),
  (PhysicalKeyboardKey.keyO, 'O'),
  (PhysicalKeyboardKey.keyP, 'P'),
];

/// Every key of the computer's keyboard the editor's keyboard can use: while
/// it is open none of them does anything else.
final kPianoLetters = {
  for (final l in [..._lower, ..._upper]) l.$1,
  PhysicalKeyboardKey.keyZ,
  PhysicalKeyboardKey.keyX,
  PhysicalKeyboardKey.keyC,
  PhysicalKeyboardKey.keyV,
  PhysicalKeyboardKey.keyB,
  PhysicalKeyboardKey.keyN,
};

const _whites = {0, 2, 4, 5, 7, 9, 11};
int _pc(int x) => (x % 12 + 12) % 12;

/// The keys for [kind] in [key]: with [fit] only the notes of the key (no
/// wrong ones), else all twelve. Kicks have one octave (they all play in it)
/// and a key that always plays the song's own note; melody has two.
List<PianoKey> pianoKeys({
  required TakeKind kind,
  required bool fit,
  required SongKey key,
  int octave = 0,
}) {
  final sc = scaleOf(key.root, key.minor);
  PianoKey at(int midi, _L? l, {bool black = false}) => PianoKey(
    midi,
    noteNames[_pc(midi)],
    black: black,
    home: _pc(midi) == _pc(key.root),
    fits: sc.contains(_pc(midi)),
    key: l?.$1,
    letter: l?.$2 ?? '',
  );
  PianoKey song(_L l) =>
      PianoKey(kSongNote, 'Song', key: l.$1, letter: l.$2, home: false);
  if (kind == TakeKind.kicks) {
    final notes = [for (var m = 26; m < 38; m++) m];
    if (fit) {
      var i = 1;
      return [
        song(_lower[0]),
        for (final m in notes)
          if (sc.contains(_pc(m))) at(m, _lower[i++]),
      ];
    }
    var w = 0;
    final out = [song(_upper[0])];
    for (final m in notes) {
      if (_whites.contains(_pc(m))) {
        out.add(at(m, _lower[w++]));
      } else {
        // (The black one between two whites is the letter between theirs.)
        out.add(at(m, _upper[w], black: true));
      }
    }
    return out;
  }
  if (fit) {
    // From the home note, two octaves.
    var root = 57 + _pc(key.root - 57);
    root += 12 * octave;
    final notes = [
      for (var m = root; m <= root + 24; m++)
        if (sc.contains(_pc(m))) m,
    ];
    return [
      for (final (i, m) in notes.indexed)
        at(
          m,
          i < 7
              ? _lower[i]
              : i - 7 < _upper.length
              ? _upper[i - 7]
              : null,
        ),
    ];
  }
  final from = 60 + 12 * octave;
  var w = 0;
  return [
    for (var m = from; m <= from + 24; m++)
      if (_whites.contains(_pc(m)))
        at(m, w < _lower.length ? _lower[w++] : null)
      else
        at(
          m,
          w < _lower.length && w < _upper.length ? _upper[w] : null,
          black: true,
        ),
  ];
}

enum PianoState {
  /// Just playing.
  idle,

  /// Getting the sound ready.
  waiting,

  /// The beats before the recording starts.
  count,
  recording,

  /// One note at a time.
  steps,
}

/// The notes of a recording that is going on, for the timeline to draw.
@immutable
class PianoGhosts {
  final TakeKind kind;

  /// Seconds: where the recording starts, and ends (null: when it is stopped).
  final double from;
  final double? to;
  final List<({double t, double len, int midi})> notes;

  /// Where the next note goes (one at a time).
  final double? cursor;
  const PianoGhosts(this.kind, this.from, this.to, this.notes, {this.cursor});
}

class _Played {
  double at; // seconds in the edit
  double? len; // seconds; null: still down
  final int midi;
  final Stopwatch down = Stopwatch()..start();
  _Played(this.at, this.midi);
  double get seconds => len ?? down.elapsedMicroseconds / 1e6;
}

class ZaagPiano extends ChangeNotifier {
  ZaagPiano({
    required this.c,
    required this.player,
    required this.sound,
    required this.prefs,
    required this.ensureAudio,
    this.onSave,
    this.onSay,
    this.onStopped,
    this.quietKicks,
  }) {
    sound.addListener(notifyListeners);
  }

  final ZaagEditorController c;
  final ZaagPlayer player;
  final PianoSound sound;
  final PianoPrefs prefs;

  /// Decodes the edit for playing; false when it can't (or a job started).
  final Future<bool> Function() ensureAudio;
  final VoidCallback? onSave;
  final void Function(String)? onSay;

  /// A recording ended: the song is back where it began, seconds.
  final void Function(double start)? onStopped;

  /// The song without its kicks plays (true), for playing kicks to it.
  final void Function(bool on)? quietKicks;

  PianoState _state = PianoState.idle;
  PianoState get state => _state;
  bool get busy => _state != PianoState.idle;

  /// 4, 3, 2, 1 before a recording.
  final count = ValueNotifier<int>(0);
  final ghosts = ValueNotifier<PianoGhosts?>(null);

  /// The keys that are down (their notes), and those held long enough for a
  /// long kick.
  final lit = ValueNotifier<({Set<int> down, Set<int> long})>((
    down: const {},
    long: const {},
  ));

  List<PianoKey> keys = const [];
  final _held = <Object, ({PianoKey key, int sound, _Played note})>{};
  List<_Played> _take = [];
  List<_Played> _jam = [];

  /// What the notes of [_jam] were played as.
  ({TakeKind kind, RemixSound? sound, HighTone high})? _jamAs;
  double _start = 0; // seconds
  double? _end;
  Timer? _timer;
  final _wait = Stopwatch(); // a count-in before the song can play one
  double _waitFor = 0;
  double _cursor = 0; // beats, one note at a time
  double _stepLen = 0;
  bool _quiet = false;
  bool _starting = false; // after the count: the song is about to play
  int _gen = 0;
  bool _disposed = false;

  double get _late => prefs.late / 1000;
  double get _beat => c.a.beatSec;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Changes a setting of the panel.
  void set(void Function(PianoPrefs p) f) {
    f(prefs);
    onSave?.call();
    refresh();
    _notify();
  }

  void toggleOpen() {
    if (prefs.open) stop(keep: true);
    letGo();
    set((p) => p.open = !p.open);
  }

  void setKind(TakeKind k) {
    if (busy || prefs.kind == k) return;
    letGo();
    set((p) => p.kind = k);
  }

  /// The place the next recording starts at, seconds: the picked part's
  /// start, else the start of the bar at [playhead].
  double startAt(double playhead) {
    final s = c.selection;
    if (s != null) return c.blockStart(s.$1);
    final bar = (kickPosOf(c.a, playhead) / 4 + 0.02).floor();
    return kickTimeOf(c.a, 4.0 * math.max(0, bar)).clamp(0, c.a.duration);
  }

  double? get _endAt {
    final s = c.selection;
    return s == null ? null : c.blockEnd(s.$2 - 1);
  }

  double _at = 0; // where the keys were made for, seconds

  /// The keys and their sounds for where the user is ([playhead]), not while
  /// one is down.
  void refresh([double? playhead]) {
    if (!c.ready || !prefs.open) return;
    if (_held.isNotEmpty || busy) return;
    if (playhead != null) _at = startAt(playhead);
    final bar = (kickPosOf(c.a, _at) / 4 + 0.02).floor();
    keys = pianoKeys(
      kind: prefs.kind,
      fit: prefs.fit,
      key: c.a.keyAt(bar.clamp(0, math.max(0, c.a.bars - 1))),
      octave: prefs.octave,
    );
    _prepare();
  }

  /// The synth a long kick sings with.
  HighTone get high =>
      prefs.high ??
      c.highAt(blockAt(c.starts, _at).clamp(0, math.max(0, c.blocks - 1)));

  void _prepare() {
    if (c.whyNoTakes != null) return;
    sound.prepare(
      kind: prefs.kind,
      midis: {
        // (The song's note can be any of the twelve.)
        if (keys.any((k) => k.song)) c.songKick(_at),
        for (final k in keys)
          if (!k.song) k.midi,
        if (keys.any((k) => k.song))
          for (var m = 26; m < 38; m++) m,
      }.toList(),
      at: _at,
      high: high,
      sound: prefs.sound,
    );
  }

  // ------------------------------------------------------------- playing

  /// The place in the song that is heard now.
  double get _now => _state == PianoState.count && _wait.isRunning
      ? _start - _waitFor + _wait.elapsedMicroseconds / 1e6
      : player.heardPosition;

  bool get _songPlays =>
      player.playing || _state == PianoState.count && _wait.isRunning;

  PianoKey? keyFor(PhysicalKeyboardKey k) {
    for (final x in keys) {
      if (x.key == k) return x;
    }
    return null;
  }

  /// Key [k] goes down; [by]: the finger on it (a key of the computer's
  /// keyboard, or the pointer).
  void press(Object by, PianoKey k) {
    if (_held.containsKey(by) || _disposed) return;
    if (_state == PianoState.steps) {
      // One after the other, as fast fingers do: the next key can go down
      // before the last one is up. (Only notes of a melody that start
      // together are one chord.)
      final open = _openSteps;
      if (open.isNotEmpty &&
          (prefs.kind == TakeKind.kicks ||
              open.any((n) => n.down.elapsedMilliseconds > _chordMs))) {
        open.forEach(_endStep);
        _stepOn();
      }
    }
    final now = _now;
    final midi = k.song ? c.songKick(_songPlays ? now : _placeNow) : k.midi;
    final note = _Played(now - _late, k.midi);
    // (One kick at a time: the one before ends here.)
    if (prefs.kind == TakeKind.kicks) {
      for (final h in _held.values) {
        h.note.len ??= h.note.seconds;
      }
    }
    _held[by] = (key: k, sound: midi, note: note);
    sound.down(midi).then((t) {
      if (t != null && _state != PianoState.steps) note.at = t - _late;
    });
    _light();
    switch (_state) {
      case PianoState.recording:
        _take.add(note);
      case PianoState.count:
        // A first note a hair early belongs to the recording.
        if (now > _start - 0.35 * _beat) _take.add(note);
      case PianoState.steps:
        note.at = kickTimeOf(c.a, _cursor);
        _take.add(note);
        _run();
        _notify();
      default:
        if (player.playing) {
          if (_jamAs?.kind != prefs.kind) _jam = [];
          if (_jam.isEmpty) {
            _jamAs = (kind: prefs.kind, sound: prefs.sound, high: high);
          }
          _jam.add(note);
        }
        _run();
    }
    _draw();
  }

  /// Keys that go down within this time are one chord (one at a time).
  static const _chordMs = 60;

  /// The keys of the step that is being played.
  List<_Played> get _openSteps => [
    for (final h in _held.values)
      if (h.note.len == null && _take.contains(h.note)) h.note,
  ];

  /// Note [n] ends (one at a time): a tap fills one step, a held key as many
  /// as it was held for.
  void _endStep(_Played n) {
    final beats = n.seconds / _beat, step = prefs.step;
    final kicks = prefs.kind == TakeKind.kicks;
    final long = heldLong(beats, _beat);
    var steps = long ? math.max(1, (beats / step).round()) : 1;
    if (long && kicks) {
      // (It showed as a long kick: it is one.)
      while (steps * step < kShortestLong || !heldLong(steps * step, _beat)) {
        steps++;
      }
    }
    _stepLen = math.max(_stepLen, steps * step);
    // (A tap of a kick stays a short one, a note fills its step.)
    n.len = (kicks && !long ? 0.2 : steps * step) * _beat;
  }

  void _stepOn() {
    _cursor += _stepLen;
    _stepLen = 0;
    _keepInside();
  }

  double get _placeNow =>
      _state == PianoState.steps ? kickTimeOf(c.a, _cursor) : _at;

  void release(Object by) {
    final h = _held.remove(by);
    if (h == null) return;
    // (Another finger may be on the same key, or a kick after it.)
    if (!_held.values.any((x) => x.sound == h.sound)) sound.up(h.sound);
    final open = h.note.len == null;
    if (open && _state == PianoState.steps && _take.contains(h.note)) {
      _endStep(h.note);
      if (_openSteps.isEmpty) _stepOn();
    }
    h.note.len ??= h.note.seconds;
    _light();
    _draw();
    if (_held.isEmpty && !busy) _timer?.cancel();
  }

  /// One at a time: ends where the part (or the song) does.
  void _keepInside() {
    final t = kickTimeOf(c.a, _cursor);
    if (t < math.min(c.a.duration - 0.1, (_end ?? double.infinity) - 0.01)) {
      return;
    }
    final (n, kicks) = (_take.length, prefs.kind == TakeKind.kicks);
    stop();
    if (n > 0) {
      onSay?.call(
        'That was the last spot here: your '
        '${kicks ? (n == 1 ? 'kick is' : '$n kicks are') : (n == 1 ? 'note is' : '$n notes are')} in.',
      );
    }
  }

  /// Every key up (the window lost the focus, a job starts).
  void letGo() {
    for (final by in _held.keys.toList()) {
      release(by);
    }
    sound.silence();
  }

  void _light() {
    final long = <int>{
      if (prefs.kind == TakeKind.kicks)
        for (final h in _held.values)
          if (h.note.len == null && heldLong(h.note.seconds / _beat, _beat))
            h.key.midi,
    };
    final down = {for (final h in _held.values) h.key.midi};
    if (setEquals(down, lit.value.down) && setEquals(long, lit.value.long)) {
      return;
    }
    lit.value = (down: down, long: long);
  }

  void _run() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 16), (_) => _tick());
  }

  void _tick() {
    _light();
    switch (_state) {
      case PianoState.count:
        final left = _start - _now;
        final n = (left / _beat - 0.02).ceil();
        if (count.value != n.clamp(0, 4)) count.value = n.clamp(0, 4);
        if (_wait.isRunning && left <= 0.02) {
          _wait
            ..stop()
            ..reset();
          _starting = true;
          player.play(from: _start).whenComplete(() => _starting = false);
        }
        if (left <= 0) {
          _state = PianoState.recording;
          _notify();
        } else if (!_wait.isRunning && !_starting && !player.playing) {
          stop(); // (paused before it began)
        }
      case PianoState.recording:
        final end = _end;
        // (The song stopped by itself or was stopped: so does this.)
        if (end != null && _now >= end + 0.05 ||
            !_starting && !player.playing) {
          stop();
        }
      case PianoState.idle:
        if (_held.isEmpty) _timer?.cancel();
      case PianoState.waiting || PianoState.steps:
        break;
    }
    _draw();
  }

  void _draw() {
    if (_state == PianoState.idle || _state == PianoState.waiting) {
      if (ghosts.value != null) ghosts.value = null;
      return;
    }
    ghosts.value = PianoGhosts(prefs.kind, _start, _end, [
      for (final n in _take)
        (
          t: math.max(_start, n.at),
          len: n.seconds,
          midi: n.midi == kSongNote ? c.songKick(math.max(0, n.at)) : n.midi,
        ),
    ], cursor: _state == PianoState.steps ? kickTimeOf(c.a, _cursor) : null);
  }

  // ----------------------------------------------------------- recording

  /// How many notes the recording has so far.
  int get recorded => _take.length;

  /// Starts a recording from the picked part's start, or from the bar at
  /// [playhead]; while one is on: stops it.
  Future<void> record(double playhead) async {
    if (_state != PianoState.idle) return stop();
    if (c.whyNot(prefs.kind) case final String why) {
      onSay?.call(why);
      return;
    }
    letGo();
    _jam = [];
    _take = [];
    refresh(playhead);
    _start = startAt(playhead);
    _end = _endAt;
    if (_start >= c.a.duration - 0.5) _start = 0;
    if (prefs.steps) {
      if (player.playing) await player.pause();
      _cursor = kickPosOf(c.a, _start);
      _cursor = (_cursor * 4).round() / 4;
      _stepLen = 0;
      _state = PianoState.steps;
      _run();
      _draw();
      _notify();
      return;
    }
    final gen = ++_gen;
    _state = PianoState.waiting;
    _notify();
    final ok = await ensureAudio();
    if (gen != _gen || _disposed) return;
    if (!ok) {
      _state = PianoState.idle;
      _notify();
      return;
    }
    // Kicks are played to the song without its own, unless the user adds
    // to the ones there are.
    final (b0, b1) = (
      (kickPosOf(c.a, _start) / 4).floor(),
      _end == null ? 1 << 20 : (kickPosOf(c.a, _end!) / 4).ceil(),
    );
    final before = c
        .takesOf(prefs.kind)
        .where((t) => !t.muted && t.bars.$1 < b1 && t.bars.$2 > b0);
    _quiet =
        prefs.kind == TakeKind.kicks &&
        prefs.alone &&
        (before.isEmpty || prefs.replace);
    if (_quiet) quietKicks?.call(true);
    final lead = prefs.countIn ? 4 * _beat : 0.0;
    final from = _start - lead;
    _state = PianoState.count;
    count.value = prefs.countIn ? 4 : 0;
    if (from >= 0) {
      await player.play(from: from);
    } else {
      // Nothing of the song to count along with: only the clicks.
      if (player.playing) await player.pause();
      _waitFor = lead;
      _wait
        ..reset()
        ..start();
    }
    if (gen != _gen || _disposed) return;
    if (prefs.countIn || prefs.click) await _clicks(from);
    if (gen != _gen || _disposed) return;
    _run();
    _draw();
    _notify();
  }

  /// The count-in's clicks, and with [PianoPrefs.click] one on every beat of
  /// the recording, as one sound that starts with the song.
  Future<void> _clicks(double from) async {
    final now = _wait.isRunning
        ? from + _wait.elapsedMicroseconds / 1e6
        : player.position;
    final to = !prefs.click
        ? _start + 0.1
        : math.min(_end ?? _start + 40, _start + 40);
    final b0 = kickPosOf(c.a, _start).round();
    final beats = <(double, bool)>[
      for (var i = prefs.countIn ? 4 : 0; i > 0; i--)
        (_start - i * _beat, i == 4),
      if (prefs.click)
        for (var i = b0; kickTimeOf(c.a, i.toDouble()) < to; i++)
          (kickTimeOf(c.a, i.toDouble()), i % 4 == 0),
    ];
    await player.playHit(
      clickTrack([
        for (final (t, hard) in beats)
          if (t - now > -0.005) (math.max(0, t - now), hard),
      ]),
    );
  }

  /// A rest: the next note goes one step on.
  void rest() {
    if (_state != PianoState.steps) return;
    _cursor += prefs.step;
    _keepInside();
    _draw();
    _notify();
  }

  /// One note at a time: the last note (or rest) again.
  void back() {
    if (_state != PianoState.steps || _held.isNotEmpty) return;
    final from = kickPosOf(c.a, _start);
    if (_take.isEmpty) {
      _cursor = math.max((from * 4).round() / 4, _cursor - prefs.step);
    } else {
      final last = _take.last;
      final at = kickPosOf(c.a, last.at);
      final end =
          at +
          math.max(
            prefs.step,
            ((last.seconds / _beat) / prefs.step).round() * prefs.step,
          );
      if (_cursor > end + 0.01) {
        _cursor -= prefs.step; // (a rest)
      } else {
        // (With the other notes of its chord.)
        _take.removeWhere((n) => (n.at - last.at).abs() < 1e-6);
        _cursor = at;
      }
    }
    _draw();
    _notify();
  }

  /// Ends the recording; what was played goes into the edit ([keep]: false
  /// throws it away).
  Future<void> stop({bool keep = true}) async {
    if (_state == PianoState.idle) return;
    final was = _state;
    _gen++;
    _state = PianoState.idle;
    for (final by in _held.keys.toList()) {
      release(by);
    }
    sound.silence();
    _timer?.cancel();
    _wait
      ..stop()
      ..reset();
    count.value = 0;
    ghosts.value = null;
    final take = _take;
    _take = [];
    if (was != PianoState.steps && was != PianoState.waiting) {
      await player.stopHit();
      if (player.playing) await player.pause();
      await player.seek(_start);
    }
    if (_quiet) {
      _quiet = false;
      quietKicks?.call(false);
    }
    if (_disposed) return;
    onStopped?.call(_start);
    if (keep) {
      _commit(take);
      if (take.isEmpty && was != PianoState.waiting) {
        onSay?.call('Nothing was played, so nothing changed.');
      }
    }
    _notify();
  }

  /// Ends a recording at once, without waiting for the player (a job starts,
  /// the editor goes away). What was played goes in with a call of what this
  /// gives back; null: there is nothing to keep.
  VoidCallback? leave() {
    if (_state == PianoState.idle) return null;
    for (final by in _held.keys.toList()) {
      release(by);
    }
    if (_state == PianoState.idle) return null; // (its last step ended it)
    _gen++;
    _state = PianoState.idle;
    _timer?.cancel();
    _wait
      ..stop()
      ..reset();
    count.value = 0;
    ghosts.value = null;
    final take = _take;
    _take = [];
    if (_quiet) {
      _quiet = false;
      quietKicks?.call(false);
    }
    return take.isEmpty ? null : () => _commit(take);
  }

  void _commit(
    List<_Played> notes, {
    bool replace = true,
    ({TakeKind kind, RemixSound? sound, HighTone high})? played,
  }) {
    if (notes.isEmpty || !c.ready) return;
    c.addTake(
      played?.kind ?? prefs.kind,
      [
        for (final n in notes)
          TakeNote(
            kickPosOf(c.a, math.max(n.at, 0)),
            n.seconds / _beat,
            n.midi,
          ),
      ],
      tidy: prefs.tidy,
      inKey: prefs.fit,
      alone: prefs.alone,
      replace: replace && prefs.replace,
      sound: played == null ? prefs.sound : played.sound,
      high: played?.high ?? high,
    );
  }

  // --------------------------------------------------- what was just played

  /// The user played along without recording: it can still be kept.
  int get jammed => busy || player.playing ? 0 : _jam.length;

  void keepJam() {
    final j = _jam;
    _jam = [];
    _commit(j, replace: false, played: _jamAs);
    _notify();
  }

  /// The song starts again: what was played before is forgotten.
  void songStarts() {
    if (_jam.isNotEmpty && !busy) _jam = [];
  }

  @override
  void dispose() {
    _disposed = true;
    _gen++;
    _timer?.cancel();
    if (_quiet) quietKicks?.call(false);
    sound
      ..removeListener(notifyListeners)
      ..silence();
    count.dispose();
    ghosts.dispose();
    lit.dispose();
    super.dispose();
  }
}

/// Ticks at [beats] (seconds; true: a higher one), 48 kHz stereo.
Float32List clickTrack(List<(double, bool)> beats) {
  const sr = ZaagPlayer.sr;
  if (beats.isEmpty) return Float32List(0);
  final n = ((beats.last.$1 + 0.08) * sr).round();
  final out = Float32List(2 * n);
  for (final (t, hard) in beats) {
    final at = (t * sr).round();
    final w = 2 * math.pi * (hard ? 1760 : 1175) / sr;
    for (var i = 0; i < 0.05 * sr && at + i < n; i++) {
      // (In over a millisecond, so it ticks and does not crack.)
      final env = math.min(1.0, i / 48) * math.exp(-i / (0.009 * sr));
      final v = 0.4 * env * math.sin(w * i);
      out[2 * (at + i)] += v;
      out[2 * (at + i) + 1] += v;
    }
  }
  return out;
}
