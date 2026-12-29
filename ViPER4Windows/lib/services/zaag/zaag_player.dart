import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../latency_service.dart';
import 'zaag_service.dart' show decodeFile;

/// Plays an edit inside the app for the editor, through the app's own
/// audio engine (the v4w/stream "playClip" the TTS page uses, to the
/// default output). The file is decoded once (48 kHz stereo); playing from
/// a position sends the rest of it as one clip.
///
/// It can loop a stretch of the edit, and keep the render before a remake
/// to compare against ("A/B": the same position in the other render).
class ZaagPlayer extends ChangeNotifier {
  /// [outputDelay]: ViPER's own delay of everything played, seconds (the
  /// app's setting unless given).
  ZaagPlayer({MethodChannel? channel, double Function()? outputDelay})
    : _ch = channel ?? const MethodChannel('v4w/stream'),
      _outputDelay =
          outputDelay ?? (() => LatencyService.instance.delayMs / 1000);

  static const sr = 48000;

  /// The player that is playing (one at a time matters: see Taster).
  static ZaagPlayer? sounding;

  /// Called when a player begins to play.
  static void Function()? onStart;

  /// Fade at each join of a loop (equal power: a sine in, a cosine out),
  /// so the jump back never clicks.
  static const loopFadeSec = 0.003;

  /// A loop is sent as one clip of whole repeats at least this long, so it
  /// is re-sent rarely.
  static const loopClipSec = 60.0;

  /// How far what is heard is behind [position] where the audio engine
  /// can't tell, seconds: a clip's way to the speaker from a closed output
  /// (which is how nearly every start finds it).
  static const heardLag = 0.085;

  final MethodChannel _ch;
  final double Function() _outputDelay;

  String? _path;
  Float32List? _pcm; // the latest render
  Int16List? _prev; // the render before it (half the memory of floats)
  Float32List? _live; // the editor's live mix, played instead of [_pcm]
  Float32List? _order; // what plays, with its parts in another order
  bool _hearingPrev = false;
  bool _loading = false;
  bool _playing = false;
  double _from = 0; // position where the current clip started
  final _clock = Stopwatch();
  Timer? _poll;
  Timer? _resend;
  Timer? _early; // the first look at what is heard, after a start
  double? _lag; // seconds from [position] back to what is heard, measured
  int _gen = 0; // bumped for every clip sent (see [_start])
  int _sending = 0; // clips being sent right now
  // Bumped by every request (play, loop, pause, stop...): a clip still
  // being sent for an older one is not started (see [_superseded]).
  int _req = 0;
  bool _disposed = false;

  (double, double)? _loop; // seconds, [from, to)
  Float32List? _loopPcm; // the loop's clip (whole repeats)
  double _loopOffset = 0; // seconds into the loop where the clip started

  final _debugPcm = <String, Float32List>{};

  double _volume = 1;
  // The app's audio engine sets the level of the playing clip itself
  // ("setClipGain"); else the level goes into each clip sent.
  bool _liveGain = false;
  // The level the audio engine was last told (it starts at 1).
  double _sentGain = 1;

  /// How loud the editor plays (0..1): this player only, never the file.
  double get volume => _volume;

  String? get path => _path;
  bool get loading => _loading;

  /// Playing, or a clip is on its way (a pause then stops it).
  bool get playing => _playing || _sending > 0;
  bool get ready => _pcm != null;

  /// The render before the last [load] with keepPrevious is kept.
  bool get hasPrevious => _prev != null && _pcm != null;

  /// Playing (or set to play) the render before instead of the latest.
  bool get hearingPrevious => _hearingPrev && hasPrevious;

  /// The stretch being looped, or null.
  (double, double)? get loop => _loop;

  int get _frames =>
      (hearingPrevious ? _prev!.length : ((_order ?? _pcm)?.length ?? 0)) ~/ 2;
  double get duration => _frames / sr;

  /// Seconds into the edit (follows the clock while playing).
  double get position => _placeAt(_playing ? _elapsed : 0);

  double get _elapsed => _clock.elapsedMicroseconds / 1e6;

  /// The place in the edit [t] seconds into the clip playing now.
  double _placeAt(double t) {
    final l = _loop;
    if (l != null && _playing) {
      final len = l.$2 - l.$1;
      return l.$1 + (_loopOffset + t) % len;
    }
    return (_from + t).clamp(0, duration).toDouble();
  }

  /// What is heard now, seconds into the edit: [position] runs ahead of it
  /// by the sound's way to the speaker, which differs from start to start.
  /// The audio engine is asked for it shortly after each start and on every
  /// poll ('clipClock'); until it answers, [heardLag] (or the last start's)
  /// is taken. ViPER's own output delay is in it. Stays at the start until
  /// the first sound is out; not playing: [position].
  double get heardPosition => !_playing
      ? position
      : _placeAt(math.max(0, _elapsed - (_lag ?? heardLag) - _outputDelay()));

  /// The place in the edit that was heard when the audio engine had played
  /// [heardClipSeconds] of the clip playing now: what 'clipClock' answers,
  /// and what a note's press and release answer (see ZaagNotes.noteOn). A
  /// loop's rounds are taken off. Null when unknown or not playing.
  ///
  /// That clock ends where Windows hands the sound to the driver. ViPER's
  /// own output delay comes after it and Windows does not know of it, so it
  /// is taken off here, once: who plays along plays to the song as heard,
  /// that much later. (The notes are delayed as much, but a press counts,
  /// not the sound it makes. So nothing is to be taken off for them, nor
  /// from the length of a note: it would be in both of its ends.)
  ///
  /// Before the start of the edit or the loop (even under 0) for a press
  /// before the first sound was heard: early by that much.
  double? songTimeAt(double? heardClipSeconds) {
    if (heardClipSeconds == null || !_playing) return null;
    final t = heardClipSeconds - _outputDelay();
    if (t >= 0) return _placeAt(t);
    final l = _loop;
    return (l == null ? _from : l.$1 + _loopOffset) + t;
  }

  /// Asks the audio engine how much of the clip has been heard, for
  /// [heardPosition].
  Future<void> _measure() async {
    final gen = _gen;
    final asked = _elapsed;
    final heard = await _send<double>('clipClock', _tag);
    if (heard == null || gen != _gen || !_playing || _sending > 0) return;
    final now = _elapsed;
    // (A late answer, the app was busy, says less than the one before.)
    if (now - asked > 0.03 && _lag != null) return;
    _lag = (asked + now) / 2 - heard;
  }

  /// [pcm] is used instead of decoding [path] (tests have no ffmpeg).
  @visibleForTesting
  void debugSetPcm(String path, Float32List pcm) => _debugPcm[path] = pcm;

  /// Decodes [file] (a fresh copy every call, e.g. after a remake).
  /// [keepPrevious]: keep the render loaded now to compare with (see
  /// [toggleAB]); otherwise any kept render is dropped.
  Future<void> load(
    String ffmpeg,
    String file, {
    bool keepPrevious = false,
  }) async {
    await stop();
    if (_disposed) return;
    final now = _pcm;
    if (!keepPrevious) {
      _prev = null;
    } else if (now != null) {
      _prev = _toInt16(now);
    }
    _hearingPrev = false;
    _live = _order = null;
    _loading = true;
    _path = file;
    _pcm = null;
    _from = 0;
    _notify();
    try {
      final pcm =
          _debugPcm[file] ??
          await decodeFile(ffmpeg, file, sr: sr, channels: 2);
      // Not when another file was loaded meanwhile, or the player is gone
      // (a disposed player never becomes ready, so it can't play).
      if (_path == file && !_disposed) _pcm = pcm;
    } finally {
      _loading = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// A newer request came while a clip for request [req] was being sent.
  bool _superseded(int req) => req != _req || _disposed;

  /// Sets how loud it plays. Playing clips follow at once where the audio
  /// engine can do it; else, with [apply], what plays is sent again at the
  /// new level (a slider sends that when let go).
  Future<void> setVolume(double v, {bool apply = true}) async {
    final next = v.isFinite ? v.clamp(0.0, 1.0).toDouble() : 1.0;
    if (next == _volume) return;
    _volume = next;
    _notify();
    await _syncGain();
    if (_liveGain || !apply || !playing || _disposed) return;
    final l = _loop;
    if (l != null) {
      await _sendLoop((position - l.$1).clamp(0, l.$2 - l.$1).toDouble());
    } else {
      await _playStraight(position);
    }
  }

  Future<void> _syncGain() async {
    _sentGain = _volume;
    final ok = await _send<bool>('setClipGain', {
      'tag': _tag['tag']!,
      'gain': _volume,
    });
    _liveGain = ok == true;
  }

  /// Plays [pcm] (48 kHz stereo, one kick) on its own, over whatever plays,
  /// at the editor's level; a new one cuts the one before.
  Future<void> playHit(Float32List pcm) async {
    if (_disposed || pcm.isEmpty) return;
    await _send('playClip', {
      'pcm': pcm,
      'sinks': ['default:'],
      'gains': [_volume],
      'tag': hitTag,
      'mode': 'replace',
    });
  }

  /// The tag of [playHit]'s clips.
  static const hitTag = 'zaag:hit';

  /// Stops a kick sent with [playHit].
  Future<void> stopHit() => _send('stopClips', {'tag': hitTag});

  /// Plays from [from] seconds (or from where it stopped), straight on.
  Future<void> play({double? from}) async {
    _endLoop();
    await _playStraight(from ?? _from);
  }

  Future<void> _playStraight(double from) async {
    if (!ready) return;
    final start = from.clamp(0, duration).toDouble();
    final frame = (start * sr).round();
    final req = ++_req;
    if (frame >= _frames) {
      // Nothing left to play: stop rather than leave the last clip on.
      final was = playing;
      _from = duration;
      _halt();
      if (was) await _send('stopClips', _tag);
      return;
    }
    // Not playing yet: the position is where this clip starts.
    if (!_playing) _from = start;
    _sending++;
    try {
      await _send('stopClips', _tag);
      if (_sentGain != _volume) await _syncGain();
      // A pause (or a newer clip) came meanwhile: this one is not sent.
      if (_superseded(req)) return;
      await _send('playClip', _clip(_floats(frame, _frames)));
    } finally {
      _sending--;
      // A pause or newer clip after this one went out: its stopClips
      // follows this clip on the channel, so it is already stopped.
      if (_superseded(req)) _notify();
    }
    if (_superseded(req)) return;
    _from = start;
    _start();
  }

  /// Loops [from, to) seamlessly until [stopLoop], [pause] or [play].
  Future<void> playLoop(double from, double to) async {
    if (!ready) return;
    final f0 = (from.clamp(0, duration) * sr).round();
    final f1 = (to.clamp(0, duration) * sr).round();
    if (f1 - f0 < 0.05 * sr) return;
    _endLoop();
    _loop = (f0 / sr, f1 / sr);
    await _sendLoop(0);
  }

  /// Ends the loop but keeps playing straight on from where it is.
  Future<void> stopLoop() async {
    if (_loop == null) return;
    final p = position;
    _endLoop();
    if (playing) {
      await _playStraight(p);
    } else {
      _from = p;
      _notify();
    }
  }

  /// Switches between the latest render and the one before, at the same
  /// position (and the same loop).
  Future<void> toggleAB() async {
    if (!hasPrevious) return;
    final p = position;
    final l = _loop;
    _hearingPrev = !_hearingPrev;
    _loopPcm = null;
    final at = p.clamp(0, duration).toDouble();
    // A clip still being sent counts as playing: it is sent again for the
    // other render (else it would start the wrong one).
    if (!playing) {
      _from = at;
      _notify();
      return;
    }
    if (l != null) {
      final to = math.min(l.$2, duration);
      if (to - l.$1 >= 0.05) {
        _loop = (l.$1, to);
        await _sendLoop((at - l.$1).clamp(0, to - l.$1 - 1e-3).toDouble());
        return;
      }
      _endLoop();
    }
    await _playStraight(at);
  }

  /// Whether a live mix plays instead of the render (see [setLive]).
  bool get hasLive => _live != null;

  /// The latest render as decoded (the live mix is made from it).
  Float32List? get pcm => _pcm;

  /// Plays [pcm] instead of the latest render (the editor's live mix: the
  /// same length, changed in place as the user edits; see [refresh]), or
  /// the render again with null.
  void setLive(Float32List? pcm) {
    final p = _pcm;
    _live = pcm != null && p != null && pcm.length == p.length ? pcm : null;
    _loopPcm = null;
  }

  /// What of the latest render plays now: with the live changes in it, in the
  /// order it plays in.
  Float32List? get heard => _order ?? _live ?? _pcm;

  /// The latest render as it plays, its parts not moved.
  Float32List? get unmoved => _live ?? _pcm;

  /// Plays [pcm] ([unmoved] with its parts in another order, so maybe of
  /// another length); null: as it is again. What plays goes on from the same
  /// second.
  Future<void> setOrder(Float32List? pcm) async {
    if (identical(pcm, _order) || _pcm == null) return;
    final p = position, was = playing, l = _loop;
    _order = pcm;
    _loopPcm = null;
    if (hearingPrevious) return;
    if (l != null && l.$2 > duration) _endLoop();
    if (!was) {
      _from = p.clamp(0, duration).toDouble();
      _notify();
    } else {
      await (_loop == null ? _playStraight(p) : refresh(0, duration));
    }
  }

  /// [from, to) seconds of what plays changed: when that is still to come
  /// (or in the loop), it is sent again from where it plays now.
  Future<void> refresh(double from, double to) async {
    if (_disposed || hearingPrevious) return;
    final l = _loop;
    if (l != null) {
      if (to <= l.$1 || from >= l.$2) return;
      _loopPcm = null;
      if (!playing) return;
      final len = l.$2 - l.$1;
      await _sendLoop((position - l.$1).clamp(0, len - 1e-3).toDouble());
      return;
    }
    if (!playing) return;
    final p = position;
    if (to <= p) return;
    await _playStraight(p);
  }

  /// Sends the loop's clip from [offset] seconds into the loop.
  Future<void> _sendLoop(double offset) async {
    final l = _loop;
    if (l == null) return;
    final clip = _loopPcm ??= loopClip(
      _floats((l.$1 * sr).round(), (l.$2 * sr).round()),
    );
    final off = 2 * (offset * sr).round();
    final req = ++_req;
    final whole = off <= 0 || off >= clip.length;
    if (!_playing) _from = l.$1 + (whole ? 0 : offset);
    _sending++;
    try {
      await _send('stopClips', _tag);
      if (_sentGain != _volume) await _syncGain();
      if (_superseded(req)) return; // see [_playStraight]
      await _send(
        'playClip',
        _clip(whole ? clip : Float32List.sublistView(clip, off)),
      );
    } finally {
      _sending--;
      if (_superseded(req)) _notify();
    }
    if (_superseded(req)) return;
    _loopOffset = whole ? 0 : offset;
    _start();
  }

  /// [seg] (stereo) repeated a whole number of times, at least 2 and at
  /// least [loopClipSec], with an equal-power fade at each join.
  @visibleForTesting
  static Float32List loopClip(Float32List seg) {
    final frames = seg.length ~/ 2;
    if (frames == 0) return Float32List(0);
    final len = frames / sr;
    final repeats = math.max(2, (loopClipSec / len).ceil());
    final fade = math.min((loopFadeSec * sr).round(), frames ~/ 2);
    final one = seg.sublist(0, 2 * frames);
    for (var i = 0; i < fade; i++) {
      // Sine in from the start; the cosine out is the same curve counted
      // back from the end.
      final g = math.sin((i + 0.5) / fade * math.pi / 2);
      final j = frames - 1 - i;
      one[2 * i] *= g;
      one[2 * i + 1] *= g;
      one[2 * j] *= g;
      one[2 * j + 1] *= g;
    }
    final out = Float32List(2 * frames * repeats);
    for (var r = 0; r < repeats; r++) {
      out.setAll(2 * frames * r, one);
    }
    return out;
  }

  /// Stops and remembers the position (a loop ends).
  Future<void> pause() async {
    if (!playing) return; // also a clip still being sent
    _req++;
    _from = position;
    _endLoop();
    _halt();
    await _send('stopClips', _tag);
  }

  /// Moves the playhead; keeps playing if it was (and keeps looping when
  /// the new position is inside the loop).
  Future<void> seek(double seconds) async {
    final l = _loop;
    if (playing && l != null && seconds >= l.$1 && seconds < l.$2) {
      return _sendLoop(seconds - l.$1);
    }
    if (playing) return play(from: seconds);
    _endLoop();
    _from = seconds.clamp(0, duration).toDouble();
    _notify();
  }

  /// Stops playback and goes back to the start.
  Future<void> stop() async {
    final was = playing;
    _req++;
    _endLoop();
    _halt();
    _from = 0;
    if (was) await _send('stopClips', _tag);
  }

  void _endLoop() {
    _loop = null;
    _loopPcm = null;
    _loopOffset = 0;
  }

  void _start() {
    sounding = this;
    onStart?.call();
    _clock
      ..reset()
      ..start();
    _playing = true;
    _poll?.cancel();
    _resend?.cancel();
    _resend = null;
    final gen = ++_gen;
    _early?.cancel();
    _early = Timer(const Duration(milliseconds: 150), _measure);
    _poll = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      if (_sending > 0) return;
      unawaited(_measure());
      final left = await _send<double>('clipRemaining', _tag) ?? 0;
      // A clip sent meanwhile (or being sent) is not the one measured.
      if (gen != _gen || _sending > 0) return;
      if (!_playing || _clock.elapsedMilliseconds <= 500) return;
      if (_loop != null) {
        // The loop's clip runs out: send it again right when it ends (a
        // poll alone could leave a gap of up to its interval).
        if (left <= 0) {
          _resend?.cancel();
          _resend = null;
          await _sendLoop(0);
        } else if (left < 0.3) {
          _resend ??= Timer(Duration(milliseconds: (left * 1000).round()), () {
            _resend = null;
            if (_playing && _loop != null && _sending == 0) _sendLoop(0);
          });
        }
        return;
      }
      if (left <= 0) {
        _from = duration;
        _halt();
      }
    });
    _notify();
  }

  void _halt() {
    if (sounding == this) sounding = null;
    _playing = false;
    _clock.stop();
    _poll?.cancel();
    _poll = null;
    _early?.cancel();
    _resend?.cancel();
    _resend = null;
    _notify();
  }

  /// Frames [from, to) of the render being heard, as floats.
  Float32List _floats(int from, int to) {
    if (!hearingPrevious) {
      return Float32List.sublistView(
        _order ?? _live ?? _pcm!,
        2 * from,
        2 * to,
      );
    }
    final p = _prev!;
    final out = Float32List(2 * (to - from));
    for (var i = 0; i < out.length; i++) {
      out[i] = p[2 * from + i] / 32767;
    }
    return out;
  }

  static Int16List _toInt16(Float32List f) {
    final out = Int16List(f.length);
    for (var i = 0; i < f.length; i++) {
      out[i] = (f[i].clamp(-1.0, 1.0) * 32767).round();
    }
    return out;
  }

  /// The player's clips carry this tag, so stopping them leaves text to
  /// speech and the soundboard playing.
  static const _tag = {'tag': 'zaag'};

  Map<String, Object> _clip(Float32List pcm) => {
    'pcm': pcm,
    'sinks': ['default:'],
    'gains': [_liveGain ? 1.0 : _volume],
    ..._tag,
  };

  Future<T?> _send<T>(String method, [Object? args]) async {
    try {
      return await _ch.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null; // tests
    } on PlatformException {
      return null;
    }
  }

  @override
  void dispose() {
    if (sounding == this) sounding = null;
    _poll?.cancel();
    _early?.cancel();
    _resend?.cancel();
    if (playing) _send('stopClips', _tag);
    _send('stopClips', {'tag': hitTag});
    // A decode or clip still on its way ends here: nothing can stop a
    // player nobody holds any more, so it never plays (see [load]).
    _disposed = true;
    _req++;
    _path = null;
    _pcm = null;
    _live = null;
    _prev = null;
    _loopPcm = null;
    super.dispose();
  }
}
