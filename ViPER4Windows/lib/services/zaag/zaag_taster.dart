// "Hear it" of the simple settings: a short beat made with the settings as
// they are now (see makeTaste), again and again until it is stopped. Every
// change is heard a moment later. Where the app chooses the kick, every start
// plays the next one of the style (see tasteFlavors).

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'zaag_flavor.dart';
import 'zaag_player.dart';
import 'zaag_render.dart';
import 'zaag_taste.dart';

typedef TasteMaker =
    Future<Taste> Function(
      ZaagOptions o, {
      required ZaagOptions base,
      double? songBpm,
    });

class Taster extends ChangeNotifier {
  Taster({MethodChannel? channel, TasteMaker? make})
    : _ch = channel ?? const MethodChannel('v4w/stream'),
      _make = make ?? makeTaste;

  final MethodChannel _ch;
  final TasteMaker _make;

  static const _tag = 'zaag:taste';

  /// How long it plays before it stops by itself.
  static const playSec = 40.0;

  /// A change waits this long for the next one.
  static const settle = Duration(milliseconds: 120);

  bool _on = false;
  bool _making = false;
  bool _failed = false;
  bool _gone = false;
  int _req = 0;
  String? _key;
  Taste? _taste;
  Timer? _wait;
  Timer? _end;

  /// Which of its kicks each style is at, and the one that is asked for now.
  final _turns = <String, int>{};
  String? _flavor;

  bool get on => _on;
  bool get making => _making;

  /// The last one could not be made.
  bool get failed => _failed;

  /// The beat that plays (null: none yet).
  double? get bpm => _on && !_making ? _taste?.bpm : null;

  /// The kick that plays where the app chooses it ([FlavorChoice.id]); null:
  /// the style has one kick only, or the user picked one.
  String? get flavor => _on ? _flavor : null;

  void toggle(ZaagOptions o, ZaagOptions base, {double? songBpm}) =>
      _on ? stop() : start(o, base, songBpm: songBpm);

  /// [songBpm]: the song's tempo, for kicks that keep it (null: not known).
  void start(ZaagOptions o, ZaagOptions base, {double? songBpm}) {
    // (One thing at a time: the edit's own player goes quiet.)
    ZaagPlayer.sounding?.pause();
    ZaagPlayer.onStart = stop;
    _on = true;
    _key = null;
    if (_turns[o.style] case final n?) _turns[o.style] = n + 1;
    _ask(o, base, songBpm, Duration.zero);
  }

  /// The next kick of the style, while it plays.
  void next(ZaagOptions o, ZaagOptions base, {double? songBpm}) {
    if (!_on) return;
    _turns[o.style] = (_turns[o.style] ?? 0) + 1;
    _ask(o, base, songBpm, Duration.zero);
  }

  /// The settings may have changed: plays them if it is on.
  void update(ZaagOptions o, ZaagOptions base, {double? songBpm}) {
    if (!_on) return;
    final now = _withKick(o, songBpm);
    if (tasteKey(now, base, songBpm: songBpm) != _key) {
      _ask(o, base, songBpm, settle);
    }
  }

  /// A copy of [o] (the user goes on changing the settings) that names the
  /// kick whose turn it is, where the app chooses it.
  ZaagOptions _withKick(ZaagOptions o, double? songBpm) {
    final now = ZaagOptions.fromJson(o.toJson());
    final list = tasteFlavors(o, songBpm: songBpm);
    _flavor = list.isEmpty ? null : list[(_turns[o.style] ??= 0) % list.length];
    if (_flavor case final id?) now.kickFlavor = id;
    return now;
  }

  void _ask(ZaagOptions o, ZaagOptions base, double? songBpm, Duration wait) {
    final now = _withKick(o, songBpm);
    _key = tasteKey(now, base, songBpm: songBpm);
    _making = true;
    _failed = false;
    _wait?.cancel();
    final req = ++_req;
    final from = ZaagOptions.fromJson(base.toJson());
    _wait = Timer(wait, () async {
      Taste? t;
      try {
        t = await _make(now, base: from, songBpm: songBpm);
      } catch (_) {
        t = null;
      }
      if (_gone || req != _req || !_on) return;
      _making = false;
      if (t == null || t.pcm.isEmpty) {
        _failed = true;
        return stop();
      }
      _taste = t;
      await _send('stopClips', {'tag': _tag});
      if (_gone || req != _req || !_on) return;
      final n = (playSec / t.seconds).ceil();
      final all = Float32List(n * t.pcm.length);
      for (var i = 0; i < n; i++) {
        all.setAll(i * t.pcm.length, t.pcm);
      }
      _end?.cancel();
      _end = Timer(
        Duration(milliseconds: (n * t.seconds * 1000).round()),
        stop,
      );
      notifyListeners();
      await _send('playClip', {
        'pcm': all,
        'sinks': ['default:'],
        'gains': [0.8],
        'tag': _tag,
      });
      // (Stopped while it was on its way.)
      if (_gone || !_on) await _send('stopClips', {'tag': _tag});
    });
    notifyListeners();
  }

  void stop() {
    _wait?.cancel();
    _end?.cancel();
    _req++;
    final was = _on || _making;
    _on = _making = false;
    if (!was || _gone) return;
    _send('stopClips', {'tag': _tag});
    notifyListeners();
  }

  Future<void> _send(String method, Object args) async {
    try {
      await _ch.invokeMethod<Object?>(method, args);
    } on MissingPluginException {
      return; // tests
    } on PlatformException {
      return;
    }
  }

  @override
  void dispose() {
    stop();
    _gone = true;
    super.dispose();
  }
}
