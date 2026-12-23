// The keyboard's sound: notes that start the moment a key goes down and stop
// when it comes up, over whatever plays. The sounds are loaded before
// ([ZaagNotes.load], see zaag_key_bank.dart), so a press only sends a number
// to the app's note engine (the channel 'v4w/notes', note_core.h), which has
// an output of its own about 25 ms from the speaker. An app without it plays
// them as clips ('v4w/stream'), about 55 ms from the speaker; with neither
// (tests) nothing happens.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';

class ZaagNotes {
  /// [notes] and [clips]: the channels to use (tests).
  ZaagNotes({MethodChannel? notes, MethodChannel? clips})
    : _notes = notes ?? const MethodChannel('v4w/notes'),
      _clips = clips ?? const MethodChannel('v4w/stream');

  static const sr = 48000;

  /// How a kick or a chopped note ends when its key comes up, ms: the fade
  /// a long kick has in the edit (kHoldFade), long enough for a sub.
  static const fade = 12;

  /// The clips' tag starts with this ('v4w/stream' only).
  static const tagPrefix = 'zaag:key:';

  final MethodChannel _notes, _clips;

  // The engine is one for the whole app: a page that goes away after the
  // next one opened must not stop the next one's notes.
  static ZaagNotes? _owner;

  bool _open = false;
  bool _native = true;
  bool _disposed = false;
  double _volume = 1;
  double _latency = 0;

  // Without the note engine: the sounds, and the notes that play.
  final _kept = <int, Float32List>{};
  final _down = <int, _Clip>{};
  final _timers = <Timer>{};
  int _n = 0;

  /// Between [open] and [close].
  bool get isOpen => _open;

  /// The app's note engine plays the notes (until an app without it says
  /// otherwise: then they are clips).
  bool get native => _native;

  /// How far ahead of the speaker the notes are written, ms (0: unknown).
  double get latencyMs => _latency;

  /// How loud the notes play (0..1), like the player's volume.
  double get volume => _volume;

  /// Starts the engine, so that the first note is as quick as the others
  /// (starting takes about 40 ms). It runs, silent, until [close]: keep it
  /// open only while the keyboard is on the screen. False: there is nothing
  /// to play on now (a device plugged in later is found by itself).
  Future<bool> open() async {
    if (_disposed) return false;
    _open = true;
    _owner = this;
    final r = await _send<Map<Object?, Object?>>('open');
    if (!_native) {
      final ok = await _clip<double>('clipRemaining', {'prefix': tagPrefix});
      return ok != null && _open;
    }
    _latency = (r?['latencyMs'] as num?)?.toDouble() ?? 0;
    // (Always: the engine still has the level of the page before.)
    await _send('setGain', {'gain': _volume});
    return r?['ok'] == true && _open;
  }

  /// Stops every note and the engine.
  Future<void> close() async {
    if (!_open) return;
    _open = false;
    if (!_native) _dropClips();
    if (_owner != this) return;
    _owner = null;
    if (_native) {
      await _send('close');
    } else {
      await _clip('stopClips', {'prefix': tagPrefix});
    }
  }

  /// Makes the sound [pcm] (48 kHz, stereo) ready to play as [id], in place
  /// of the one it had (notes that play that one go on).
  Future<void> load(int id, Float32List pcm) async {
    if (_disposed) return;
    if (_native) await _send('load', {'id': id, 'pcm': pcm});
    // (With room at the end: the clips' output closes the moment the last
    // one is mixed, and what is still on its way is lost.)
    if (!_native && !_disposed) {
      _kept[id] = Float32List(pcm.length + 2 * (0.06 * sr).round())
        ..setAll(0, pcm);
    }
  }

  /// Forgets the sound [id].
  Future<void> unload(int id) async {
    _kept.remove(id);
    if (_native) await _send('unload', {'id': id});
  }

  /// Key [key] goes down: plays the sound [id] at [gain]. It rings until
  /// [noteOff], and at least [minMs].
  ///
  /// With [tapId]: a key let go within [tapMs] was a tap, and the note goes
  /// over into the sound [tapId], at the same place in it, and plays that to
  /// its end (a short kick, where the key held plays a long one).
  /// [solo]: one at a time, as kicks are: it ends the other solo notes.
  ///
  /// Answers how many seconds of the song's clip had been heard at that
  /// moment (null when unknown, or nothing plays): ZaagPlayer.songTimeAt
  /// makes it a place in the song.
  Future<double?> noteOn(
    int key,
    int id, {
    double gain = 1,
    int minMs = 0,
    int? tapId,
    int tapMs = 0,
    bool solo = false,
  }) async {
    if (!_open || _disposed) return null;
    final tap = tapId != null && tapMs > 0;
    if (_native) {
      final heard = await _send<double>('on', {
        'key': key,
        'id': id,
        'gain': gain,
        if (minMs > 0) 'minMs': minMs,
        if (tap) ...{'tapId': tapId, 'tapMs': tapMs},
        if (solo) 'solo': true,
      });
      if (_native) return heard;
    }
    final heard = _songHeard();
    final pcm = _kept[id];
    if (pcm == null || !_open) return heard;
    for (final k in [..._down.keys]) {
      if (k == key || (solo && _down[k]!.solo)) _release(k, 0);
    }
    final tag = '$tagPrefix${++_n}';
    // (A clip can't change into another sound: a tap rings as long as the
    // short one.)
    final short = tap ? (_kept[tapId]?.length ?? 0) / 2 / sr - 0.06 : 0.0;
    _down[key] = _Clip(tag, solo, minMs / 1000, tap ? tapMs / 1000 : 0, short);
    unawaited(
      _clip('playClip', {
        'pcm': pcm,
        'sinks': ['default:'],
        'gains': [gain * _volume],
        'tag': tag,
        'mode': 'layer',
        'limit': true,
      }),
    );
    return heard;
  }

  /// Key [key] comes up: its note fades out over [fadeMs]. Answers as
  /// [noteOn] does. (Nothing plays on that key: it only answers.)
  Future<double?> noteOff(int key, {int fadeMs = fade}) async {
    if (!_open || _disposed) return null;
    if (_native) {
      final heard = await _send<double>('off', {'key': key, 'fadeMs': fadeMs});
      if (_native) return heard;
    }
    final heard = _songHeard();
    final c = _down[key];
    if (c != null) {
      final t = c.clock.elapsedMicroseconds / 1e6;
      _release(key, (t < c.tapSec ? c.tapLen : c.least) - t);
    }
    return heard;
  }

  /// Ends every note: the page lost the keyboard (a key's up may never
  /// come), a job starts, the panel closes.
  Future<void> allOff({int fadeMs = fade}) async {
    if (!_open || _owner != this) return;
    if (_native) await _send('allOff', {'fadeMs': fadeMs});
    if (_native) return;
    for (final k in [..._down.keys]) {
      _release(k, 0);
    }
  }

  /// Sets how loud the notes play, the ones that sound too (with clips, only
  /// the next ones).
  Future<void> setVolume(double v) async {
    final next = v.isFinite ? v.clamp(0.0, 1.0).toDouble() : 1.0;
    if (next == _volume) return;
    _volume = next;
    if (_native) await _send('setGain', {'gain': next});
  }

  Future<void> dispose() async {
    if (_disposed) return;
    final f = close();
    _disposed = true;
    _kept.clear();
    await f;
  }

  // --------------------------------------------------------------- as clips

  Future<double?> _songHeard() => _clip<double>('clipClock', {'tag': 'zaag'});

  /// Lets the clip of [key] go in [sec] seconds. The clip's level glides
  /// down (about 10 ms each time it falls by two thirds) before it stops.
  void _release(int key, double sec) {
    final c = _down.remove(key);
    if (c == null) return;
    void go() {
      _clip('setClipGain', {'tag': c.tag, 'gain': 0.0});
      _after(0.06, () => _clip('stopClips', {'tag': c.tag}));
    }

    sec <= 0 ? go() : _after(sec, go);
  }

  void _after(double sec, void Function() f) {
    late final Timer t;
    t = Timer(Duration(microseconds: math.max(0, (sec * 1e6).round())), () {
      _timers.remove(t);
      f();
    });
    _timers.add(t);
  }

  void _dropClips() {
    _down.clear();
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
  }

  // --------------------------------------------------------------- channels

  Future<T?> _send<T>(String method, [Object? args]) async {
    if (!_native) return null;
    try {
      return await _notes.invokeMethod<T>(method, args);
    } on MissingPluginException {
      _native = false;
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<T?> _clip<T>(String method, Object args) async {
    try {
      return await _clips.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// A note that plays as a clip: its tag, whether it is a solo one, how long
/// it rings at least, and until when a release is a tap, which rings [tapLen]
/// (seconds).
class _Clip {
  final String tag;
  final bool solo;
  final double least, tapSec, tapLen;
  final clock = Stopwatch()..start();
  _Clip(this.tag, this.solo, this.least, this.tapSec, this.tapLen);
}
