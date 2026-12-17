import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:viper4windows/services/backup_service.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/mixer_service.dart';
import 'package:viper4windows/services/soundboard/sound_files.dart';
import 'package:viper4windows/services/soundboard/sound_render.dart';
import 'package:viper4windows/services/soundboard/soundboard_models.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart'
    show bundledFfmpeg, decodeFile;

/// A soundboard error to show as it is (English, no file names).
class SoundboardException implements Exception {
  final String message;
  const SoundboardException(this.message);

  @override
  String toString() => message;
}

/// What was sent for a playing sound, so a loop can be sent again.
class _Sent {
  final Float32List pcm;
  final List<String> sinks;
  final List<double> gains;
  const _Sent(this.pcm, this.sinks, this.gains);

  double get seconds => pcm.length / 2 / soundRate;

  Map<String, Object> args(String tag, String mode) => {
    'pcm': pcm,
    'sinks': sinks,
    'gains': gains,
    'tag': tag,
    'mode': mode,
    'limit': true,
  };
}

/// The soundboard: sounds played into the microphone (like text to speech,
/// through the v4w/stream clips) with a shortcut each, at a safe volume
/// and with the voice changer's effects.
///
/// Sounds are copied into %APPDATA%\ViPER4Windows\Soundboard; their
/// settings are in soundboard.json. Logs only carry sound ids and counts,
/// never names or paths.
class SoundboardService extends ChangeNotifier {
  SoundboardService._();
  static final SoundboardService instance = SoundboardService._();

  static const _log = AppLogger('Soundboard');

  /// Every soundboard clip's tag starts with this, then the sound id.
  static const tagPrefix = 'sb:';
  static const previewTag = 'sb:preview';
  static const maxFileBytes = 50 * 1024 * 1024;
  static const cacheCapBytes = 256 * 1024 * 1024;
  static const maxNameLength = 100;

  String settingsPath =
      '${Platform.environment['APPDATA']}\\ViPER4Windows\\soundboard.json';
  String soundsDir =
      '${Platform.environment['APPDATA']}\\ViPER4Windows\\Soundboard';

  /// Downloads to preview (myinstants); emptied at [start].
  String previewDir = '${Directory.systemTemp.path}\\ViPER4Windows-soundboard';
  String ffmpegPath = bundledFfmpeg;

  // Seams for tests.
  late Future<Float32List> Function(String path, {String? filter}) decode =
      (p, {filter}) =>
          decodeFile(ffmpegPath, p, sr: soundRate, channels: 2, filter: filter);
  bool Function() micReady = () => MixerService.instance.micInstalled;

  /// Whether "Play into the mic" can play now: the mic mix is set up, or
  /// the virtual mic picked in [SoundboardSettings.output] is there.
  bool Function(String output) outputPresent = (id) =>
      MixerService.instance.devices.any((d) => d.id == id);

  bool outputReady() => settings.output == SoundboardSettings.micOutput
      ? micReady()
      : outputPresent(settings.output);
  MethodChannel clipChannel = const MethodChannel('v4w/stream');
  bool renderInIsolate = true;

  /// Render sounds ahead of time (after start and edits).
  bool autoWarm = true;

  HotkeyService get _hk => HotkeyService.instance;

  SoundboardSettings _settings = SoundboardSettings();
  SoundboardSettings get settings => _settings;
  List<Sound> get sounds => _settings.sounds;

  /// Sound id -> seconds left, for the sounds playing.
  Map<String, double> get playing => _playing;
  Map<String, double> _playing = {};

  /// A preview is playing on the speakers.
  final previewPlaying = ValueNotifier<bool>(false);

  /// Why the last play didn't work (English, for the page).
  String? lastError;
  String? _lastErrorKind;

  Timer? _saveTimer;
  Timer? _warmTimer;
  Timer? _poll;
  bool _ticking = false;
  bool _warming = false;
  bool _warmAgain = false;

  // Rendered sounds, least recently used first.
  final _cache = <String, Float32List>{}; // insertion-ordered
  int _cacheBytes = 0;
  final _inflight = <String, Future<Float32List?>>{};
  final _loops = <String, _Sent>{}; // tag -> looping sound
  final _sentTags = <String>{}; // for runners without clipStatus

  // Cancelling plays still loading: Stop all (and a reload) bumps the
  // board's number, Stop and Remove the sound's, a new preview or Stop the
  // preview's. A play that finds its number changed doesn't start.
  int _boardGen = 0;
  final _soundGen = <String, int>{};
  int _previewGen = 0;

  /// Sounds being loaded by a press (id -> that press).
  final _starting = <String, Object>{};

  /// Bumped by everything sent or stopped (see [_tick]).
  int _epoch = 0;

  /// Sounds playing, the one started first first.
  final _order = <String>[];

  // ---------------------------------------------------------------- setup

  Future<void> start() async {
    BackupService.instance.beforeCollect = flushPending;
    _clearPreviewDir();
    _forgetRuntime();
    _load();
    _hk.soundHotkeys = _soundHotkeys;
    _hk.soundHotkeysOn = () => settings.shortcutsOn;
    _hk.onSound = playById;
    notifyListeners();
    await _hk.refresh();
    _scheduleWarm(immediate: true);
  }

  /// Reads soundboard.json again (after a backup was restored).
  Future<void> reload() async {
    _saveTimer?.cancel(); // the restored file wins
    await stopAll();
    _forgetRuntime();
    _load();
    notifyListeners();
    await _hk.refresh();
    _scheduleWarm();
  }

  /// Forgets renders, what plays and the last error.
  void _forgetRuntime() {
    _saveTimer?.cancel();
    _cache.clear();
    _cacheBytes = 0;
    _loops.clear();
    _sentTags.clear();
    _starting.clear();
    _order.clear();
    _boardGen++;
    _playing = {};
    lastError = null;
    _lastErrorKind = null;
  }

  static void _deleteQuietly(File? f) {
    try {
      if (f != null && f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  List<SoundHotkey> _soundHotkeys() => [
    for (final s in sounds)
      if (s.hotkey != null) SoundHotkey(s.id, s.name, s.hotkey!),
  ];

  void _clearPreviewDir() {
    try {
      final d = Directory(previewDir);
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (e) {
      _log.warning('could not empty the preview folder: ${e.runtimeType}');
    }
  }

  void _load() {
    final f = File(settingsPath);
    var s = SoundboardSettings();
    if (f.existsSync()) {
      try {
        // Hand-edited files may start with a byte-order mark.
        final raw = f.readAsStringSync().replaceFirst('﻿', '');
        final j = jsonDecode(raw);
        if (j is! Map) throw const FormatException('not an object');
        s.load(j);
      } catch (e) {
        _log.error(
          'soundboard.json could not be read (${e.runtimeType}); kept as '
          'soundboard.json.bad, using the defaults',
        );
        s = SoundboardSettings();
        try {
          final bad = File('$settingsPath.bad');
          if (bad.existsSync()) bad.deleteSync();
          f.renameSync(bad.path);
        } catch (_) {}
      }
    }
    _settings = s;
    for (final x in sounds) {
      x.missing = !isPlainSoundFileName(x.file) || !_fileOf(x).existsSync();
    }
    _log.info(
      'loaded ${sounds.length} sounds, '
      '${sounds.where((x) => x.missing).length} missing',
    );
  }

  /// Saves now (tests).
  Future<void> flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    _write();
  }

  /// Saves a change still waiting to be saved (before a backup and when
  /// the app quits). Nothing is written when nothing changed.
  void flushPending() {
    if (_saveTimer == null) return;
    _saveTimer!.cancel();
    _saveTimer = null;
    _write();
  }

  void _save() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 500), () {
      _saveTimer = null;
      _write();
    });
  }

  void _write() {
    try {
      final f = File(settingsPath);
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(settings.toJson()),
      );
    } catch (e) {
      _log.error('save soundboard.json failed: ${e.runtimeType}');
    }
  }

  // ------------------------------------------------------------- editing

  Sound? byId(String id) {
    for (final s in sounds) {
      if (s.id == id) return s;
    }
    return null;
  }

  File _fileOf(Sound s) => File('$soundsDir\\${s.file}');

  /// Changes board-wide settings (saved, renders refreshed).
  void update(void Function(SoundboardSettings s) fn) {
    fn(settings);
    _changed();
  }

  /// Turns every sound's shortcut off or on again (see
  /// [SoundboardSettings.shortcutsOn]). Done once Windows knows.
  Future<void> setShortcutsOn(bool on) async {
    if (settings.shortcutsOn == on) return;
    settings.shortcutsOn = on;
    _changed(saveNow: true);
    await _hk.refresh();
  }

  /// Changes one sound (saved, its render and shortcut refreshed). Done
  /// once its shortcut is registered again.
  Future<void> updateSound(String id, void Function(Sound s) fn) async {
    final s = byId(id);
    if (s == null) return;
    final hotkey = jsonEncode(s.hotkey?.toJson());
    fn(s);
    s.volume = s.volume.clamp(0.0, 2.0);
    s.trimStart = s.trimStart.clamp(0.0, Sound.maxTrim);
    s.trimEnd = s.trimEnd.clamp(0.0, Sound.maxTrim);
    if (s.trimEnd != 0 && s.trimEnd <= s.trimStart) s.trimEnd = 0;
    // A loop turned off plays to its end; one still on plays its next
    // pass with the new settings (see _nextLoop).
    if (!s.loop) _loops.remove('$tagPrefix$id');
    final newKey = jsonEncode(s.hotkey?.toJson()) != hotkey;
    _changed(saveNow: newKey);
    if (newKey) await _hk.refresh();
  }

  /// Saved at once with [saveNow] (a sound added or removed, a new
  /// shortcut), else shortly after (sliders).
  void _changed({bool saveNow = false}) {
    if (saveNow) {
      _saveTimer?.cancel();
      _saveTimer = null;
      _write();
    } else {
      _save();
    }
    _dropStale();
    notifyListeners();
    _scheduleWarm();
  }

  /// The effect [s] plays with (null = none).
  VoiceFxSettings? effectiveFx(Sound s) => switch (s.fxMode) {
    SoundFxMode.none => null,
    SoundFxMode.boardDefault =>
      settings.defaultFx.on ? settings.defaultFx : null,
    SoundFxMode.custom =>
      VoiceFxSettings()
        ..load(s.fxCustom.toJson())
        ..on = true,
  };

  /// The gain [s] is sent with: its volume times the master volume, at most
  /// 100 % with safe volume (so it can only turn the safe level down).
  double effectiveGain(Sound s) {
    final g = s.volume * settings.masterVolume;
    return settings.safeVolume ? math.min(g, 1.0) : g;
  }

  /// Copies [src] into the soundboard folder (never moves it) and adds it.
  /// Throws a [SoundboardException] with a message to show.
  Future<Sound> importFile(
    File src, {
    String? name,
    String? sourceUrl,
    String? sourcePage,
  }) async {
    final ext = soundExtension(src.path);
    if (!soundExtensions.contains(ext)) {
      throw const SoundboardException("This kind of file isn't supported.");
    }
    final int size;
    try {
      size = src.lengthSync();
    } on FileSystemException {
      throw const SoundboardException("The file can't be opened.");
    }
    if (size > maxFileBytes) {
      throw const SoundboardException('The file is too big (over 50 MB).');
    }
    var display = (name ?? soundStem(src.path))
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (display.isEmpty) display = 'Sound';
    if (display.length > maxNameLength) {
      var cut = maxNameLength;
      final last = display.codeUnitAt(cut - 1);
      if (last >= 0xD800 && last <= 0xDBFF) cut--; // keep emoji whole
      display = display.substring(0, cut).trim();
    }
    final target = await _copyIn(src, sanitizeSoundFileName(display, ext));
    final s = Sound(
      id: _newId(),
      name: display,
      file: target.path.split(RegExp(r'[\\/]')).last,
      sourceUrl: sourceUrl,
      sourcePage: sourcePage,
    );
    final ids = sounds.map((x) => x.id).toSet();
    while (ids.contains(s.id)) {
      s.id = _newId();
    }
    // Everything the render depends on, taken before the first wait: the
    // settings may change while it decodes.
    final fx = _fxOf(s);
    final safe = settings.safeVolume;
    final rk = _renderKeyOf(s);
    final SoundRender r;
    try {
      final decoded = await decode(target.path, filter: decodeFilter(0, 0));
      if (decoded.length < 2) throw const FormatException('no audio');
      r = await renderSound(
        decoded,
        fx: fx,
        safe: safe,
        inIsolate: renderInIsolate,
      );
    } catch (e) {
      _log.warning('import failed: ${e.runtimeType}');
      _deleteQuietly(target);
      throw const SoundboardException(
        "The file can't be read as audio (damaged, or not a sound).",
      );
    }
    if (r.shortened) {
      s.trimEnd = Sound.maxSeconds;
      s.shortened = true;
    } else if (rk != null &&
        _renderKeyOf(s) == rk &&
        settings.safeVolume == safe) {
      // (Only when nothing changed meanwhile, or the render would be
      // kept under the wrong settings.)
      s.analysis = r.analysis.withKey(rk);
      _put('$rk|$safe', r.pcm);
    }
    sounds.add(s);
    _log.info('added ${s.id}${sourceUrl != null ? ' (online)' : ''}');
    _changed(saveNow: true);
    return s;
  }

  /// Copies run one at a time: each picks a free name and copies before the
  /// next one looks, so two imports never get the same file name.
  Future<void> _copies = Future.value();

  Future<File> _copyIn(File src, String fileName) {
    final done = _copies.then((_) async {
      File? target;
      try {
        final dir = Directory(soundsDir)..createSync(recursive: true);
        target = uniqueTarget(dir, fileName);
        return await src.copy(target.path);
      } on FileSystemException catch (e) {
        _log.warning('import copy failed: ${e.osError?.errorCode}');
        _deleteQuietly(target);
        throw const SoundboardException(
          "The file can't be copied into the soundboard folder.",
        );
      }
    });
    _copies = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  String _newId() => newSoundId();

  /// Removes a sound and deletes its copy in the soundboard folder.
  Future<void> removeSound(String id) async {
    final s = byId(id);
    if (s == null) return;
    await stop(id);
    if (!sounds.remove(s)) return; // removed meanwhile
    final shared = sounds.any(
      (o) => o.file.toLowerCase() == s.file.toLowerCase(),
    );
    if (isPlainSoundFileName(s.file) && !shared) {
      try {
        final f = _fileOf(s);
        if (f.existsSync()) f.deleteSync();
      } catch (e) {
        _log.warning('could not delete the file of $id: ${e.runtimeType}');
      }
    }
    _log.info('removed $id');
    _changed(saveNow: true);
    await _hk.refresh();
  }

  /// A sound added from [soundUrl] is on the board.
  bool isFromSource(String soundUrl) =>
      sounds.any((s) => s.sourceUrl == soundUrl);

  // ------------------------------------------------------------ rendering

  /// A copy of the effect [s] plays with, so a render keeps the effect it
  /// started with whatever is changed meanwhile.
  VoiceFxSettings? _fxOf(Sound s) {
    final fx = effectiveFx(s);
    if (fx == null) return null;
    return VoiceFxSettings()
      ..load(fx.toJson())
      ..on = fx.on;
  }

  String? _renderKeyOf(Sound s) {
    if (!isPlainSoundFileName(s.file)) return null;
    final st = _fileOf(s).statSync();
    if (st.type == FileSystemEntityType.notFound) return null;
    return renderKey(
      fileName: s.file,
      length: st.size,
      modified: st.modified,
      trimStart: s.trimStart,
      trimEnd: s.trimEnd,
      fx: effectiveFx(s),
    );
  }

  /// [s] ready to play: from the cache, or rendered now. Null when it
  /// can't be (lastError says why).
  Future<Float32List?> _rendered(Sound s) {
    // Everything the render depends on is taken now, before any wait.
    final fx = _fxOf(s);
    final rk = _renderKeyOf(s);
    if (rk == null) {
      _markMissing(s);
      return Future.value();
    }
    final safe = settings.safeVolume;
    final key = '$rk|$safe';
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit; // most recently used
      return Future.value(hit);
    }
    final job = (
      fx: fx,
      safe: safe,
      trimStart: s.trimStart,
      trimEnd: s.trimEnd,
    );
    // (A block: returning the removed future would make it wait on itself.)
    return _inflight[key] ??= _render(s, rk, key, job).whenComplete(() {
      _inflight.remove(key);
    });
  }

  Future<Float32List?> _render(
    Sound s,
    String rk,
    String key,
    ({VoiceFxSettings? fx, bool safe, double trimStart, double trimEnd}) job,
  ) async {
    final Float32List decoded;
    final SoundRender r;
    try {
      decoded = await decode(
        _fileOf(s).path,
        filter: decodeFilter(job.trimStart, job.trimEnd),
      );
      if (decoded.length < 2) {
        _log.warning('render ${s.id}: nothing left after the trim');
        _setError(
          'empty',
          'Nothing to play: the start is past the end of the sound.',
        );
        return null;
      }
      r = await renderSound(
        decoded,
        fx: job.fx,
        safe: job.safe,
        fadeStart: job.trimStart > 0,
        fadeEnd: job.trimEnd > 0,
        inIsolate: renderInIsolate,
      );
    } catch (e) {
      _log.error('render ${s.id} failed: ${e.runtimeType}');
      _setError('decode', "A sound file couldn't be read.");
      return null;
    }
    // Kept only when the sound and the settings are still what it was
    // rendered for; otherwise it plays this once.
    if (sounds.contains(s) &&
        _renderKeyOf(s) == rk &&
        settings.safeVolume == job.safe) {
      _put(key, r.pcm);
      if (s.analysis?.key != rk) {
        s.analysis = r.analysis.withKey(rk);
        _save();
        notifyListeners();
      }
    }
    return r.pcm;
  }

  void _put(String key, Float32List pcm) {
    final old = _cache.remove(key);
    if (old != null) _cacheBytes -= old.lengthInBytes;
    _cache[key] = pcm;
    _cacheBytes += pcm.lengthInBytes;
    while (_cacheBytes > cacheCapBytes && _cache.length > 1) {
      final k = _cache.keys.first;
      _cacheBytes -= _cache.remove(k)!.lengthInBytes;
    }
  }

  /// Forgets renders no sound uses any more (an edit changed its key).
  void _dropStale() {
    final keep = {
      for (final s in sounds) ?_renderKeyOf(s),
    }.map((k) => '$k|${settings.safeVolume}').toSet();
    for (final k in _cache.keys.where((k) => !keep.contains(k)).toList()) {
      _cacheBytes -= _cache.remove(k)!.lengthInBytes;
    }
  }

  void _scheduleWarm({bool immediate = false}) {
    if (!autoWarm) return;
    _warmTimer?.cancel();
    _warmTimer = Timer(
      immediate ? Duration.zero : const Duration(milliseconds: 400),
      _warm,
    );
  }

  /// Renders sounds ahead, one at a time: those with a shortcut first.
  Future<void> _warm() async {
    if (_warming) {
      _warmAgain = true;
      return;
    }
    _warming = true;
    try {
      do {
        _warmAgain = false;
        final order = [
          ...sounds.where((s) => s.hotkey != null),
          ...sounds.where((s) => s.hotkey == null),
        ];
        for (final s in order) {
          if (_warmAgain || _cacheBytes >= cacheCapBytes) break;
          if (!sounds.contains(s) || !_fileReady(s)) continue;
          await _rendered(s);
        }
      } while (_warmAgain);
    } finally {
      _warming = false;
    }
  }

  /// Whether [s]'s file is there, and [Sound.missing] updated to match (a
  /// file put back in the folder makes the sound play again).
  bool _fileReady(Sound s) {
    final ok = isPlainSoundFileName(s.file) && _fileOf(s).existsSync();
    if (ok && s.missing) {
      s.missing = false;
      _log.info('file of ${s.id} is back');
      if (_lastErrorKind == 'missing') {
        lastError = null;
        _lastErrorKind = null;
      }
      notifyListeners();
    } else if (!ok && !s.missing) {
      s.missing = true;
      notifyListeners();
    }
    return ok;
  }

  /// Looks again for every sound's file (the page calls it when it is
  /// shown and when the app comes back to the front).
  void recheckFiles() {
    var back = false;
    for (final s in sounds) {
      final was = s.missing;
      if (_fileReady(s) && was) back = true;
    }
    if (back) _scheduleWarm();
  }

  void _markMissing(Sound s) {
    if (!s.missing) {
      s.missing = true;
      _log.warning('file of ${s.id} is missing');
    }
    _setError('missing', 'The file of this sound is missing.');
  }

  void _setError(String kind, String message) {
    _lastErrorKind = kind;
    lastError = message;
    notifyListeners();
  }

  // ------------------------------------------------------------- playing

  Future<T?> _invoke<T>(String method, [Object? args]) async {
    try {
      return await clipChannel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null; // tests
    } on PlatformException catch (e) {
      _log.error('$method: ${e.code}');
      return null;
    }
  }

  /// Tag -> seconds left of the soundboard's clips.
  Future<Map<String, double>> _status() async {
    try {
      final r = await clipChannel.invokeMethod<Map>('clipStatus', {
        'prefix': tagPrefix,
      });
      return {
        for (final e in (r ?? const {}).entries)
          if (e.key is String && e.value is num)
            e.key as String: (e.value as num).toDouble(),
      };
    } on MissingPluginException {
      return _legacyStatus();
    } on PlatformException {
      return _legacyStatus();
    }
  }

  /// An app without clipStatus: everything sent plays as long as any
  /// soundboard clip does.
  Future<Map<String, double>> _legacyStatus() async {
    final left = await _invoke<double>('clipRemaining') ?? 0;
    if (left <= 0) _sentTags.clear();
    return {for (final t in _sentTags) t: left};
  }

  /// Plays a sound (from the page).
  Future<void> play(String id) => _play(id);

  /// Plays a sound (its shortcut was pressed).
  Future<void> playById(String id) => _play(id, fromHotkey: true);

  Future<void> _play(String id, {bool fromHotkey = false}) async {
    final s = byId(id);
    if (s == null) return;
    if (_starting.containsKey(id)) {
      // An earlier press is still loading it. "Stops it" (and a loop)
      // stops that one; "Restarts it" lets it start from the top.
      if (settings.repress == RepressAction.stop || s.loop) await stop(id);
      return;
    }
    final token = Object();
    _starting[id] = token;
    try {
      await _start(s, fromHotkey);
    } finally {
      if (identical(_starting[id], token)) _starting.remove(id);
    }
  }

  Future<void> _start(Sound s, bool fromHotkey) async {
    final id = s.id;
    final tag = '$tagPrefix$id';
    // Stop, Stop all and Remove while it loads cancel it.
    final board = _boardGen;
    final gen = _soundGen[id] ?? 0;
    bool cancelled() =>
        board != _boardGen ||
        gen != (_soundGen[id] ?? 0) ||
        !sounds.contains(s);
    final status = await _status();
    if (cancelled()) return;
    final isPlaying = (status[tag] ?? 0) > 0;
    if (isPlaying && (settings.repress == RepressAction.stop || s.loop)) {
      await stop(id);
      return;
    }
    final toMic = settings.playToMic && outputReady();
    if (settings.playToMic && !toMic) {
      _log.info('mic not set up${fromHotkey ? ' (shortcut)' : ''}');
    }
    final sinks = [if (toMic) settings.output, if (settings.hearIt) 'default:'];
    if (sinks.isEmpty) {
      _setError(
        'noOutput',
        settings.playToMic
            ? (settings.output == SoundboardSettings.micOutput
                  ? 'Set up the mic first.'
                  : "The virtual mic isn't there. Set it up again.")
            : 'Turn on "Play into the mic" or "Hear it myself".',
      );
      return;
    }
    if (!_fileReady(s)) {
      _markMissing(s);
      return;
    }
    final pcm = await _rendered(s);
    if (pcm == null || cancelled()) return;
    final sent = _sentFor(s, pcm, sinks);
    if (!settings.overlap) {
      _loops.clear(); // (so a tick can't send another one again)
      _epoch++;
      await _invoke('stopClips', {'prefix': tagPrefix});
      if (cancelled()) return;
    } else if (!isPlaying) {
      await _makeRoom(id, status);
      if (cancelled()) return;
    }
    final mode = settings.overlap && !isPlaying ? 'layer' : 'replace';
    // What plays is noted before it is sent: a stop that comes while it is
    // being sent then forgets it again.
    _epoch++;
    _sentTags.add(tag);
    _order
      ..remove(id)
      ..add(id);
    if (s.loop) {
      _loops[tag] = sent;
    } else {
      _loops.remove(tag);
    }
    if (_lastErrorKind != null) {
      lastError = null;
      _lastErrorKind = null;
    }
    _playing = {if (settings.overlap) ..._playing, id: sent.seconds};
    notifyListeners();
    _startPoll();
    await _invoke('playClip', sent.args(tag, mode));
  }

  /// [pcm] of [s] on [sinks], at its volume now.
  _Sent _sentFor(Sound s, Float32List pcm, List<String> sinks) {
    final g = effectiveGain(s);
    return _Sent(pcm, sinks, [
      for (final k in sinks) k == 'default:' ? g * settings.hearVolume : g,
    ]);
  }

  /// Most sounds playing at once: fewer with safe volume, since each one
  /// adds to the loudness. (Below the 16 voices a sink can play, so the
  /// soundboard never pushes out text to speech.)
  static const maxLayers = 12;
  static const maxSafeLayers = 4;

  /// Stops the sounds that started first while too many play.
  Future<void> _makeRoom(String id, Map<String, double> status) async {
    final cap = settings.safeVolume ? maxSafeLayers : maxLayers;
    final on = [
      for (final e in status.entries)
        if (e.value > 0 &&
            e.key != previewTag &&
            e.key != '$tagPrefix$id' &&
            e.key.startsWith(tagPrefix))
          e.key.substring(tagPrefix.length),
    ];
    if (on.length < cap) return;
    on.sort((a, b) {
      final ia = _order.indexOf(a), ib = _order.indexOf(b);
      return ia.compareTo(ib); // unknown (-1) first
    });
    for (final old in on.take(on.length - cap + 1)) {
      await stop(old);
    }
  }

  Future<void> stop(String id) async {
    final tag = '$tagPrefix$id';
    _soundGen[id] = (_soundGen[id] ?? 0) + 1;
    _starting.remove(id);
    _epoch++;
    _loops.remove(tag);
    _sentTags.remove(tag);
    _order.remove(id);
    if (_playing.containsKey(id)) {
      _playing = {..._playing}..remove(id);
      notifyListeners();
    }
    await _invoke('stopClips', {'tag': tag});
  }

  /// Stops every sound and the preview (text to speech and Zaagify play
  /// on).
  Future<void> stopAll() async {
    _boardGen++;
    _previewGen++;
    _epoch++;
    _starting.clear();
    _loops.clear();
    _sentTags.clear();
    _order.clear();
    _playing = {};
    previewPlaying.value = false;
    notifyListeners();
    await _invoke('stopClips', {'prefix': tagPrefix});
  }

  /// Plays [f] on your speakers only (a sound before it's added). Throws a
  /// [SoundboardException] when [f] can't be played, so the caller can
  /// reset its Stop button. A newer preview, or Stop, cancels it.
  Future<void> previewFile(File f) async {
    final gen = ++_previewGen;
    final safe = settings.safeVolume;
    final Float32List pcm;
    try {
      final decoded = await decode(f.path, filter: decodeFilter(0, 0));
      if (decoded.length < 2) throw const FormatException('no audio');
      final r = await renderSound(
        decoded,
        safe: safe,
        inIsolate: renderInIsolate,
      );
      pcm = r.pcm;
    } catch (e) {
      // (Shown by the caller; not a board error.)
      _log.warning('preview failed: ${e.runtimeType}');
      throw const SoundboardException("The sound can't be played.");
    }
    if (gen != _previewGen) return;
    await _playPreview(pcm, settings.hearVolume);
  }

  /// Plays a sound on your speakers only, with its effect and volume.
  Future<void> previewSound(String id) async {
    final s = byId(id);
    if (s == null) return;
    final gen = ++_previewGen;
    final pcm = await _rendered(s);
    if (pcm == null || gen != _previewGen || !sounds.contains(s)) return;
    await _playPreview(pcm, effectiveGain(s) * settings.hearVolume);
  }

  Future<void> _playPreview(Float32List pcm, double gain) async {
    _epoch++;
    _sentTags.add(previewTag);
    previewPlaying.value = true;
    _startPoll();
    await _invoke('playClip', {
      'pcm': pcm,
      'sinks': ['default:'],
      'gains': [gain],
      'tag': previewTag,
      'mode': 'replace',
      'limit': true,
    });
  }

  Future<void> stopPreview() async {
    _previewGen++;
    _epoch++;
    _sentTags.remove(previewTag);
    previewPlaying.value = false;
    await _invoke('stopClips', {'tag': previewTag});
  }

  void _startPoll() {
    _poll ??= Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  /// The loop [tag] as it plays next: the sound's render now (if ready)
  /// and its volume now.
  _Sent _nextLoop(String tag, _Sent old) {
    final s = byId(tag.substring(tagPrefix.length));
    if (s == null) return old;
    final rk = _renderKeyOf(s);
    final pcm = rk == null ? null : _cache['$rk|${settings.safeVolume}'];
    return _sentFor(s, pcm ?? old.pcm, old.sinks);
  }

  Future<void> _tick() async {
    if (_ticking) return;
    _ticking = true;
    try {
      // Anything sent or stopped while the status is on its way makes it
      // out of date: then it is only used for the loops.
      final epoch = _epoch;
      final st = await _status();
      final fresh = epoch == _epoch;
      // Loops: send the sound again shortly before it ends.
      for (final e in _loops.entries.toList()) {
        // (Stopped, or played again, meanwhile.)
        if (!identical(_loops[e.key], e.value)) continue;
        final left = st[e.key];
        if (left == null) {
          if (fresh) _loops.remove(e.key);
        } else if (left < 0.5) {
          final next = _nextLoop(e.key, e.value);
          _loops[e.key] = next;
          await _invoke('playClip', next.args(e.key, 'queue'));
          st[e.key] = left + next.seconds;
        }
      }
      if (!fresh || epoch != _epoch) return;
      final now = <String, double>{
        for (final e in st.entries)
          if (e.key != previewTag && e.key.startsWith(tagPrefix))
            e.key.substring(tagPrefix.length): e.value,
      };
      previewPlaying.value = st.containsKey(previewTag);
      _order.removeWhere((id) => !now.containsKey(id));
      if (!mapEquals(now, _playing)) {
        _playing = now;
        notifyListeners();
      }
      if (st.isEmpty && _loops.isEmpty) {
        _poll?.cancel();
        _poll = null;
      }
    } finally {
      _ticking = false;
    }
  }

  // ---------------------------------------------------------- diagnostics

  /// Counts and switches only: no names, file names or paths.
  Map<String, Object> diagnosticsSummary() => {
    'sounds': sounds.length,
    'withHotkey': sounds.where((s) => s.hotkey?.enabled ?? false).length,
    'hotkeysRefused': _hk.soundConflicts.length,
    'missingFiles': sounds.where((s) => s.missing).length,
    'safeVolume': settings.safeVolume,
    'overlap': settings.overlap,
    'playToMic': settings.playToMic,
    'hearIt': settings.hearIt,
    'fxDefaultOn': settings.defaultFx.on,
    'customFx': sounds.where((s) => s.fxMode == SoundFxMode.custom).length,
    'cacheMB': (_cacheBytes / (1024 * 1024)).toStringAsFixed(1),
    'lastErrorKind': _lastErrorKind ?? '-',
  };
}
