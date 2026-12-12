import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

  // ---------------------------------------------------------------- setup

  Future<void> start() async {
    _clearPreviewDir();
    _forgetRuntime();
    _load();
    _hk.soundHotkeys = _soundHotkeys;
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
    _playing = {};
    lastError = null;
    _lastErrorKind = null;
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

  /// Saves now (tests, and before a backup).
  Future<void> flush() async {
    _saveTimer?.cancel();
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
    _changed();
    if (jsonEncode(s.hotkey?.toJson()) != hotkey) await _hk.refresh();
  }

  void _changed() {
    _save();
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
    final File target;
    try {
      final dir = Directory(soundsDir)..createSync(recursive: true);
      target = uniqueTarget(dir, sanitizeSoundFileName(display, ext));
      await src.copy(target.path);
    } on FileSystemException catch (e) {
      _log.warning('import copy failed: ${e.osError?.errorCode}');
      throw const SoundboardException(
        "The file can't be copied into the soundboard folder.",
      );
    }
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
    final SoundRender r;
    try {
      final decoded = await decode(target.path, filter: decodeFilter(0, 0));
      if (decoded.length < 2) throw const FormatException('no audio');
      r = await renderSound(
        decoded,
        fx: effectiveFx(s),
        safe: settings.safeVolume,
        inIsolate: renderInIsolate,
      );
    } catch (e) {
      _log.warning('import failed: ${e.runtimeType}');
      try {
        target.deleteSync();
      } catch (_) {}
      throw const SoundboardException(
        "The file can't be read as audio (damaged, or not a sound).",
      );
    }
    if (r.shortened) {
      s.trimEnd = Sound.maxSeconds;
      s.shortened = true;
    } else {
      final key = _renderKeyOf(s);
      if (key != null) {
        s.analysis = r.analysis.withKey(key);
        _put('$key|${settings.safeVolume}', r.pcm);
      }
    }
    sounds.add(s);
    _log.info('added ${s.id}${sourceUrl != null ? ' (online)' : ''}');
    _changed();
    return s;
  }

  String _newId() => newSoundId();

  /// Removes a sound and deletes its copy in the soundboard folder.
  Future<void> removeSound(String id) async {
    final s = byId(id);
    if (s == null) return;
    await stop(id);
    sounds.remove(s);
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
    _changed();
    await _hk.refresh();
  }

  /// A sound added from [soundUrl] is on the board.
  bool isFromSource(String soundUrl) =>
      sounds.any((s) => s.sourceUrl == soundUrl);

  // ------------------------------------------------------------ rendering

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
    final rk = _renderKeyOf(s);
    if (rk == null) {
      _markMissing(s);
      return Future.value();
    }
    final key = '$rk|${settings.safeVolume}';
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit; // most recently used
      return Future.value(hit);
    }
    // (A block: returning the removed future would make it wait on itself.)
    return _inflight[key] ??= _render(s, rk, key).whenComplete(() {
      _inflight.remove(key);
    });
  }

  Future<Float32List?> _render(Sound s, String rk, String key) async {
    try {
      final decoded = await decode(
        _fileOf(s).path,
        filter: decodeFilter(s.trimStart, s.trimEnd),
      );
      final r = await renderSound(
        decoded,
        fx: effectiveFx(s),
        safe: key.endsWith('|true'),
        fadeStart: s.trimStart > 0,
        fadeEnd: s.trimEnd > 0,
        inIsolate: renderInIsolate,
      );
      _put(key, r.pcm);
      if (s.analysis?.key != rk) {
        s.analysis = r.analysis.withKey(rk);
        _save();
        notifyListeners();
      }
      return r.pcm;
    } catch (e) {
      _log.error('render ${s.id} failed: ${e.runtimeType}');
      _setError('decode', "A sound file couldn't be read.");
      return null;
    }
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
          if (!sounds.contains(s) || s.missing) continue;
          await _rendered(s);
        }
      } while (_warmAgain);
    } finally {
      _warming = false;
    }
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
    final tag = '$tagPrefix$id';
    final status = await _status();
    final isPlaying = (status[tag] ?? 0) > 0;
    if (isPlaying && (settings.repress == RepressAction.stop || s.loop)) {
      await stop(id);
      return;
    }
    final toMic = settings.playToMic && micReady();
    if (settings.playToMic && !toMic) {
      _log.info('mic not set up${fromHotkey ? ' (shortcut)' : ''}');
    }
    final sinks = [if (toMic) 'mic:', if (settings.hearIt) 'default:'];
    if (sinks.isEmpty) {
      _setError(
        'noOutput',
        settings.playToMic
            ? 'Set up the mic first.'
            : 'Turn on "Play into the mic" or "Hear it myself".',
      );
      return;
    }
    if (s.missing || !_fileOf(s).existsSync()) {
      _markMissing(s);
      return;
    }
    final pcm = await _rendered(s);
    if (pcm == null) return;
    final g = effectiveGain(s);
    final sent = _Sent(pcm, sinks, [
      if (toMic) g,
      if (settings.hearIt) g * settings.hearVolume,
    ]);
    if (!settings.overlap) {
      await _invoke('stopClips', {'prefix': tagPrefix});
    }
    final mode = settings.overlap && !isPlaying ? 'layer' : 'replace';
    await _invoke('playClip', sent.args(tag, mode));
    _sentTags.add(tag);
    if (s.loop) {
      _loops[tag] = sent;
    } else {
      _loops.remove(tag);
    }
    lastError = null;
    _lastErrorKind = null;
    _playing = {if (settings.overlap) ..._playing, id: sent.seconds};
    notifyListeners();
    _startPoll();
  }

  Future<void> stop(String id) async {
    final tag = '$tagPrefix$id';
    _loops.remove(tag);
    _sentTags.remove(tag);
    await _invoke('stopClips', {'tag': tag});
    if (_playing.containsKey(id)) {
      _playing = {..._playing}..remove(id);
      notifyListeners();
    }
  }

  /// Stops every sound and the preview (text to speech and Zaagify play
  /// on).
  Future<void> stopAll() async {
    _loops.clear();
    _sentTags.clear();
    await _invoke('stopClips', {'prefix': tagPrefix});
    _playing = {};
    previewPlaying.value = false;
    notifyListeners();
  }

  /// Plays [f] on your speakers only (a sound before it's added). Throws a
  /// [SoundboardException] when [f] can't be played, so the caller can
  /// reset its Stop button.
  Future<void> previewFile(File f) async {
    final Float32List pcm;
    try {
      final decoded = await decode(f.path, filter: decodeFilter(0, 0));
      if (decoded.length < 2) throw const FormatException('no audio');
      final r = await renderSound(
        decoded,
        safe: settings.safeVolume,
        inIsolate: renderInIsolate,
      );
      pcm = r.pcm;
    } catch (e) {
      _log.warning('preview failed: ${e.runtimeType}');
      _setError('preview', "The sound can't be played.");
      throw const SoundboardException("The sound can't be played.");
    }
    await _playPreview(pcm, settings.hearVolume);
  }

  /// Plays a sound on your speakers only, with its effect and volume.
  Future<void> previewSound(String id) async {
    final s = byId(id);
    if (s == null) return;
    final pcm = await _rendered(s);
    if (pcm == null) return;
    await _playPreview(pcm, effectiveGain(s) * settings.hearVolume);
  }

  Future<void> _playPreview(Float32List pcm, double gain) async {
    await _invoke('playClip', {
      'pcm': pcm,
      'sinks': ['default:'],
      'gains': [gain],
      'tag': previewTag,
      'mode': 'replace',
      'limit': true,
    });
    _sentTags.add(previewTag);
    previewPlaying.value = true;
    _startPoll();
  }

  Future<void> stopPreview() async {
    _sentTags.remove(previewTag);
    await _invoke('stopClips', {'tag': previewTag});
    previewPlaying.value = false;
  }

  void _startPoll() {
    _poll ??= Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
  }

  Future<void> _tick() async {
    if (_ticking) return;
    _ticking = true;
    try {
      final st = await _status();
      // Loops: send the sound again shortly before it ends.
      for (final e in _loops.entries.toList()) {
        final left = st[e.key];
        if (left == null) {
          _loops.remove(e.key);
        } else if (left < 0.5) {
          await _invoke('playClip', e.value.args(e.key, 'queue'));
          st[e.key] = left + e.value.seconds;
        }
      }
      final now = <String, double>{
        for (final e in st.entries)
          if (e.key != previewTag && e.key.startsWith(tagPrefix))
            e.key.substring(tagPrefix.length): e.value,
      };
      previewPlaying.value = st.containsKey(previewTag);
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
