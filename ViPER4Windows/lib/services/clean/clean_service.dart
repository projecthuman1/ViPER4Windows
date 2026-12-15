// Cleanify's state for the page: the options (saved), the running job
// (progress, cancel) and the last result. The work runs in a background
// isolate (clean_render.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../file_logger.dart';
import '../zaag/zaag_service.dart'
    show
        ZaagService,
        bundledFfmpeg,
        friendlyError,
        redactPaths,
        replaceWithPart;
import 'clean_model.dart';
import 'clean_render.dart';

export 'clean_model.dart';
export 'clean_render.dart';

const _log = AppLogger('Cleanify');

class CleanifyService extends ChangeNotifier {
  CleanifyService._();
  static final CleanifyService instance = CleanifyService._();

  /// A fresh service for tests (never the shared one): its model folder
  /// is a temp one that does not exist until a test makes it (never the
  /// real local data folder).
  @visibleForTesting
  CleanifyService.forTest() {
    modelStore = StemModelStore(
      dir:
          '${Directory.systemTemp.path}\\v4w-test-models-'
          '${DateTime.now().microsecondsSinceEpoch}',
    );
  }

  CleanOptions options = const CleanOptions(studio: true);

  bool busy = false;
  String step = '';
  double progress = 0;
  String? error;
  CleanResult? result;

  /// The ffmpeg that decodes and encodes (tests point it at the installed
  /// one).
  String ffmpegPath = bundledFfmpeg;

  static String get _appDir => File(Platform.resolvedExecutable).parent.path;

  /// Studio mode's helper (next to the app) and the kick library (the
  /// app's built-in kicks); tests point them elsewhere.
  String stemsExe = '$_appDir\\v4w-stems.exe';
  String kicksDir = '$_appDir\\kicks';

  /// Where the stem model is kept (tests use a temp folder).
  StemModelStore modelStore = StemModelStore();

  /// Threads for the model (null: all physical cores).
  int? stemThreads;

  /// Studio mode can run: the model is downloaded and the helper there.
  bool get studioReady => modelStore.present && File(stemsExe).existsSync();

  // The model's download.
  bool downloading = false;
  double downloadProgress = 0;
  String? downloadError;

  /// Downloads the stem model ([url]: tests serve their own); true when
  /// it is in place.
  Future<bool> downloadModel({String? url}) async {
    if (downloading || busy) return false;
    downloading = true;
    downloadProgress = 0;
    downloadError = null;
    notifyListeners();
    var last = 0.0;
    try {
      await modelStore.download(
        url: url,
        progress: (p) {
          downloadProgress = p;
          if (p - last >= 0.005 || p >= 1) {
            last = p;
            notifyListeners();
          }
        },
      );
      _log.info('stem model downloaded and verified');
      return true;
    } on StemDownloadCancelled {
      _log.info('stem model download cancelled');
      return false;
    } catch (e) {
      downloadError = '$e';
      _log.error('stem model download failed: ${redactPaths('$e')}');
      return false;
    } finally {
      downloading = false;
      notifyListeners();
    }
  }

  void cancelDownload() => modelStore.cancel();

  /// Deletes the downloaded model (Studio mode falls back to the fast one).
  void removeModel() {
    modelStore.remove();
    _log.info('stem model removed');
    notifyListeners();
  }

  /// Where the options are kept: next to Zaagify's settings (so tests that
  /// point those at a temp folder never touch the real ones), unless set.
  String get settingsPath {
    final z = ZaagService.instance.settingsPath;
    final slash = z.lastIndexOf(RegExp(r'[\\/]'));
    return _settingsPath ??
        '${slash < 0 ? '.' : z.substring(0, slash)}\\cleanify.json';
  }

  set settingsPath(String v) => _settingsPath = v;
  String? _settingsPath;

  bool _loaded = false;

  void load({bool force = false}) {
    if (_loaded && !force) return;
    _loaded = true;
    try {
      final f = File(settingsPath);
      if (f.existsSync()) {
        options = CleanOptions.fromJson(jsonDecode(f.readAsStringSync()));
      }
    } catch (e) {
      _log.error('load cleanify.json failed: ${redactPaths('$e')}');
    }
  }

  void save() {
    try {
      final f = File(settingsPath);
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(jsonEncode(options.toJson()));
    } catch (e) {
      _log.error('save cleanify.json failed: ${redactPaths('$e')}');
    }
  }

  void setOptions(CleanOptions o) {
    options = o;
    save();
    notifyListeners();
  }

  /// Where the cleaned [input] goes: "Song (Cleanify).mp3" ("Song (Cleanify
  /// Strong).mp3" for [tag] Strong) next to the song, numbered so an
  /// earlier one is never overwritten; the Music folder when the song's
  /// folder can't be written (as Zaagify's edits).
  static String outputFor(String input, {String tag = ''}) {
    final slash = input.lastIndexOf(RegExp(r'[\\/]'));
    final name = input.substring(slash + 1);
    final dot = name.lastIndexOf('.');
    var base = dot > 0 ? name.substring(0, dot) : name;
    var dir = slash >= 0 ? input.substring(0, slash) : '.';
    if (!_writable(dir)) {
      dir = '${Platform.environment['USERPROFILE']}${r'\'}Music';
      Directory(dir).createSync(recursive: true);
    }
    const sep = r'\';
    String end(int n) =>
        ' (Cleanify${tag.isEmpty ? '' : ' $tag'}${n > 1 ? ' $n' : ''}).mp3';
    final over = '$dir$sep$base${end(1)}'.length + 4 - 240;
    if (over > 0) {
      base = base.substring(0, math.max(1, base.length - over)).trimRight();
    }
    var out = '$dir$sep$base${end(1)}';
    for (var n = 2; File(out).existsSync(); n++) {
      out = '$dir$sep$base${end(n)}';
    }
    return out;
  }

  static bool _writable(String dir) {
    try {
      final probe = File(
        '$dir${r'\'}.v4w-clean-${DateTime.now().microsecondsSinceEpoch}',
      );
      probe.writeAsStringSync('');
      probe.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  // The running job (see ZaagService: the same cancel rules).
  Isolate? _job;
  SendPort? _control;
  Timer? _stopTimer;
  bool _stopNow = false;
  final _pids = <int>{};
  bool _cancelled = false;
  bool _saved = false;
  Completer<void>? _jobDone;

  static const _stopAfter = Duration(seconds: 1);

  bool get canCancel => busy && !_cancelled && !_saved;

  static void _killPid(int pid) {
    try {
      Process.killPid(pid);
    } catch (_) {
      // already gone
    }
  }

  void _onJobPid(int pid, bool running) {
    if (!running) {
      _pids.remove(pid);
    } else if (_cancelled) {
      _killPid(pid);
    } else {
      _pids.add(pid);
    }
  }

  /// Called before a job starts (the page stops its preview, which may
  /// hold the earlier file).
  Future<void> Function()? beforeJob;

  /// Stops the running job; nothing is saved. Returns when it is over.
  Future<void> cancel() async {
    if (!busy) return;
    if (!_cancelled && !_saved) {
      _cancelled = true;
      step = 'Cancelling';
      notifyListeners();
      _control?.send('cancel');
      _stopTimer = Timer(_stopAfter, () {
        _stopNow = true;
        _job?.kill(priority: Isolate.immediate);
      });
      _pids.forEach(_killPid);
      _pids.clear();
    }
    await _jobDone?.future;
  }

  static Future<void> _removePart(String output) async {
    final part = File('$output.part.mp3');
    for (var i = 0; i < 30 && part.existsSync(); i++) {
      try {
        part.deleteSync();
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }

  /// Cleans [song] into a new file next to it (see [outputFor]).
  Future<void> cleanify(String song) async {
    if (busy) return;
    final before = result;
    _cancelled = false;
    _saved = false;
    _stopNow = false;
    _job = null;
    _control = null;
    _pids.clear();
    final jobDone = _jobDone = Completer<void>();
    busy = true;
    error = null;
    result = null;
    step = 'Starting';
    progress = 0;
    notifyListeners();
    final port = ReceivePort();
    final sub = port.listen((m) {
      if (m is List && m.length == 2 && !_cancelled) {
        step = m[0] as String;
        progress = (m[1] as num).toDouble();
        notifyListeners();
      }
    });
    // Studio only with its model there (else the fast mode).
    final opts = options.copyWith(studio: options.studio && studioReady);
    final ffmpeg = ffmpegPath;
    final studio = opts.studio
        ? StudioFiles(stemsExe, modelStore.path, kicksDir, threads: stemThreads)
        : null;
    final out = outputFor(song, tag: opts.tag);
    try {
      await beforeJob?.call();
      if (_cancelled) throw const CleanCancelled();
      if (!File(ffmpeg).existsSync()) {
        throw StateError('ffmpeg is missing (reinstall ViPER4Windows).');
      }
      final made = await runCleanifyInBackground(
        ffmpeg: ffmpeg,
        input: song,
        output: out,
        options: opts,
        progress: port.sendPort,
        onStart: (job) {
          _job = job;
          if (_stopNow) job.kill(priority: Isolate.immediate);
        },
        onControl: (c) {
          _control = c;
          if (_cancelled) c.send('cancel');
        },
        onPid: _onJobPid,
        studio: studio,
        onLog: (l) => _log.info('cleanify: $l'),
      );
      if (_cancelled) throw const CleanCancelled();
      replaceWithPart(out);
      _saved = true;
      result = made;
      _log.info(made.logLine);
    } catch (e) {
      if (_cancelled) {
        _log.info('cleanify cancelled');
        step = 'Cancelled';
        error = null;
        result = before;
      } else {
        error = e is CleanJobError ? e.message : friendlyError(e);
        _log.error(
          'cleanify failed: ${redactPaths(e is CleanJobError ? e.details : '$e')}',
        );
      }
    } finally {
      await sub.cancel();
      port.close();
      if (_cancelled) await _removePart(out);
      busy = false;
      _stopTimer?.cancel();
      _stopTimer = null;
      _job = null;
      _control = null;
      _pids.clear();
      _cancelled = false;
      _saved = false;
      notifyListeners();
      jobDone.complete();
    }
  }
}
