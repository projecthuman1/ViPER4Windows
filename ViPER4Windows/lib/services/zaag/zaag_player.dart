import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'zaag_service.dart' show decodeFile;

/// Plays an edit inside the app for the editor, through the app's own
/// audio engine (the v4w/stream "playClip" the TTS page uses, to the
/// default output). The file is decoded once (48 kHz stereo); playing from
/// a position sends the rest of it as one clip.
class ZaagPlayer extends ChangeNotifier {
  ZaagPlayer({MethodChannel? channel})
    : _ch = channel ?? const MethodChannel('v4w/stream');

  static const sr = 48000;
  final MethodChannel _ch;

  String? _path;
  Float32List? _pcm;
  bool _loading = false;
  bool _playing = false;
  double _from = 0; // position where the current clip started
  final _clock = Stopwatch();
  Timer? _poll;

  String? get path => _path;
  bool get loading => _loading;
  bool get playing => _playing;
  bool get ready => _pcm != null;
  double get duration => (_pcm?.length ?? 0) / 2 / sr;

  /// Seconds into the edit (follows the clock while playing).
  double get position {
    final p = _from + (_playing ? _clock.elapsedMicroseconds / 1e6 : 0);
    return p.clamp(0, duration).toDouble();
  }

  /// Decodes [file] (a fresh copy every call, e.g. after a remake).
  Future<void> load(String ffmpeg, String file) async {
    await stop();
    _loading = true;
    _path = file;
    _pcm = null;
    _from = 0;
    notifyListeners();
    try {
      final pcm = await decodeFile(ffmpeg, file, sr: sr, channels: 2);
      if (_path == file) _pcm = pcm;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Plays from [from] seconds (or from where it stopped).
  Future<void> play({double? from}) async {
    final pcm = _pcm;
    if (pcm == null) return;
    final start = (from ?? _from).clamp(0, duration).toDouble();
    final frame = (start * sr).round();
    if (frame * 2 >= pcm.length) return;
    await _send('stopClips');
    await _send('playClip', {
      'pcm': Float32List.sublistView(pcm, frame * 2),
      'sinks': ['default:'],
      'gains': [1.0],
    });
    _from = start;
    _clock
      ..reset()
      ..start();
    _playing = true;
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      final left = await _send<double>('clipRemaining') ?? 0;
      if (_playing && left <= 0 && _clock.elapsedMilliseconds > 500) {
        _from = duration;
        _halt();
      }
    });
    notifyListeners();
  }

  /// Stops and remembers the position.
  Future<void> pause() async {
    if (!_playing) return;
    _from = position;
    _halt();
    await _send('stopClips');
  }

  /// Moves the playhead; keeps playing if it was.
  Future<void> seek(double seconds) async {
    if (_playing) return play(from: seconds);
    _from = seconds.clamp(0, duration).toDouble();
    notifyListeners();
  }

  /// Stops playback and goes back to the start.
  Future<void> stop() async {
    final was = _playing;
    _halt();
    _from = 0;
    if (was) await _send('stopClips');
  }

  void _halt() {
    _playing = false;
    _clock.stop();
    _poll?.cancel();
    _poll = null;
    notifyListeners();
  }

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
    _poll?.cancel();
    if (_playing) _send('stopClips');
    super.dispose();
  }
}
