// The user's kicks on disk: one file beside the app's other settings, written
// a moment after every change. It is written beside the old one first and then
// takes its place, so there is a whole one at any moment, and the one before
// it is kept too. A file that is damaged is set aside first, and one that can't
// be got at right now (something else has it open) is tried again until it can:
// until then nothing is written, and what is made meanwhile is added to it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:viper4windows/services/file_logger.dart';

import 'zaag_design.dart';

/// Keeps the [KickLibrary] of this PC. One per app ([instance]); the pages
/// listen to it.
class DesignStore extends ChangeNotifier {
  static final instance = DesignStore();

  /// The name of the file in the user's settings folder.
  static const fileName = 'zaag-kicks.json';

  /// How long after a change it is saved.
  static const wait = Duration(milliseconds: 500);

  static const _unreadable =
      'Some saved kicks could not be read. The rest is here, and I kept the '
      'file.';
  static const _unsaved = 'Could not save. Your kick is still here.';
  static const _shut =
      'Your saved kicks can not be opened right now. I keep trying.';

  static final _log = AppLogger('ZaagKicks');

  /// The file; null: the one in the user's settings folder. Tests set it to one
  /// in a folder of their own before anything else.
  String? settingsPath;

  String get _path =>
      settingsPath ??
      '${Platform.environment['APPDATA'] ?? ''}\\ViPER4Windows\\$fileName';

  /// The one before it, and the one that is being written.
  String get _old => '${_path.replaceFirst(RegExp(r'\.json$'), '')}.old.json';
  String get _new => '$_path.tmp';

  KickLibrary _library = KickLibrary.empty;
  bool _loaded = false, _dirty = false;

  /// Whether what is read next is from an earlier day than what was here.
  bool _goesBack = false;
  String? _lost, _failed, _blocked;
  Timer? _timer;

  /// How long until something that did not work is tried again; null: it did.
  Duration? _again;
  static const _soon = Duration(seconds: 2), _late = Duration(minutes: 1);
  Future<void>? _loading;

  /// Everything there is, as it is now.
  KickLibrary get library => _library;

  /// What went wrong the last time, in one sentence for the user; null:
  /// nothing.
  String? get problem => _failed ?? _blocked ?? _lost;

  /// Whether what was made last is not saved, or the file not read yet: it can
  /// be tried again at once ([flush], [load]).
  bool get canTryAgain => _failed != null || !_loaded && _blocked != null;

  /// Whether the file was read. Until then [library] is only what was made
  /// since the app started, and [problem] says so.
  bool get isLoaded => _loaded;

  /// Reads the file, once; later calls wait for the first. (Where it can't be
  /// got at it goes on trying after this is over.)
  Future<void> load() async {
    if (_loaded) return;
    await (_loading ??= _load());
    _loading = null;
  }

  Future<void> _load() async {
    for (final ms in const [0, 60, 150, 400]) {
      if (ms > 0) await Future<void>.delayed(Duration(milliseconds: ms));
      if (_loaded || _read()) break;
    }
    if (!_loaded) _tryAgain();
    notifyListeners();
  }

  /// Reads the file again (a backup was put in its place). What was not saved
  /// yet is gone.
  void reload() {
    _timer?.cancel();
    _dirty = _loaded = false;
    _failed = _lost = _blocked = null;
    _again = null;
    _library = KickLibrary.empty;
    _goesBack = true;
    if (!_read()) _tryAgain();
    notifyListeners();
  }

  /// Reads the file and adds what was made before it could be. false: it can't
  /// be read, or not be set aside, right now.
  bool _read() {
    final file = File(_path);
    KickLibrary? found;
    var goesBack = _goesBack;
    try {
      if (file.existsSync()) {
        found = _parse(file);
        if (found == null || found.lost > 0) {
          // (As it is, under a name of its own: from here on it is no longer
          // the one that is written.)
          final aside = _aside();
          found == null ? file.renameSync(aside) : file.copySync(aside);
          _lost = _unreadable;
          _log.warning('saved kicks unreadable: ${found?.lost ?? 'all'}');
        }
      }
      // (Also where there is none at all but one from before it.)
      final old = File(_old);
      if (found == null && old.existsSync()) {
        found = _parse(old);
        if (found == null || found.lost > 0) _lost = _unreadable;
        goesBack = true;
      }
    } catch (e) {
      if (_blocked == null) _log.warning('kicks not read: ${e.runtimeType}');
      _blocked = _shut;
      return false;
    }
    final made = _library;
    var all = (found ?? KickLibrary.empty).swept(DateTime.now());
    if (goesBack && found != null) {
      // (Edits may have later versions than these: the next ones are others.)
      all = all.after(
        DateTime.now().toUtc().difference(DateTime.utc(2026)).inMinutes,
      );
    }
    _loaded = true;
    _goesBack = false;
    _blocked = null;
    _again = null;
    _library = identical(made, KickLibrary.empty) ? all : _joined(all, made);
    // (A damaged one is written new, or it would be set aside at every start.)
    if (goesBack && found != null || (found?.lost ?? 0) > 0) _save();
    return true;
  }

  /// null: what is in it can't be read. (That it can't be got at is thrown.)
  static KickLibrary? _parse(File f) {
    final bytes = f.readAsBytesSync();
    try {
      return KickLibrary.fromJson(
        jsonDecode(utf8.decode(bytes).replaceFirst('\uFEFF', '')),
      );
    } catch (_) {
      return null;
    }
  }

  /// [all] and what was [made] without knowing what is there.
  static KickLibrary _joined(KickLibrary all, KickLibrary made) {
    for (final k in made.kicks.reversed) {
      // (Another one that happens to have its id stays, as a kick of its own.)
      if (all.kick(k.id) case final was? when was.sound != k.sound) {
        all = all.putKick(was.copyWith(id: newKickId(taken: all.taken)));
      }
      all = all.putKick(k);
    }
    for (final c in made.collections) {
      all = all.putCollection(c);
    }
    if (made.draft != null) all = all.withDraft(made.draft);
    if (made.window != null) all = all.withWindow(made.window);
    return all;
  }

  /// A name for a file that can't be read, with the day; none that is there.
  String _aside() {
    final stem = _path.replaceFirst(RegExp(r'\.json$'), '');
    final day = dayOf(DateTime.now());
    for (var i = 1; ; i++) {
      final name = '$stem.broken-$day${i == 1 ? '' : '-$i'}.json';
      if (!File(name).existsSync()) return name;
    }
  }

  /// Makes [next] the library, tells everybody, and saves it within half a
  /// second. (A quick row of changes is one save.)
  void put(KickLibrary next) {
    if (identical(next, _library)) return;
    _library = next;
    // (Too early: made without knowing what is there. It is added to it.)
    if (!_loaded) _read();
    _save();
    notifyListeners();
  }

  void _save() {
    _dirty = true;
    // (Not started again by every change: a long row of them is saved on its
    // way.)
    if (_again != null || !(_timer?.isActive ?? false)) {
      _timer?.cancel();
      _timer = Timer(wait, flushNow);
    }
  }

  /// Reads or saves again after a while, which gets longer each time.
  void _tryAgain() {
    _timer?.cancel();
    final now = _again == null ? _soon : _again! * 2;
    _again = now > _late ? _late : now;
    _timer = Timer(_again!, () {
      if (!_loaded && !_dirty) {
        _read() ? notifyListeners() : _tryAgain();
      } else {
        flushNow();
      }
    });
  }

  /// Saves what is not saved yet, now; what does not work is tried a few times
  /// within a second. Whether all is saved.
  Future<bool> flush() async {
    for (final ms in const [100, 300, 600]) {
      if (flushNow()) return true;
      await Future<void>.delayed(Duration(milliseconds: ms));
    }
    return flushNow();
  }

  /// The same for whoever can't wait (a backup is made).
  bool flushNow() {
    if (!_dirty) return _failed == null;
    _timer?.cancel();
    if (!_loaded) {
      // (Never over a file nobody has read.)
      if (!_read()) {
        _tryAgain();
        return false;
      }
      _timer?.cancel();
      notifyListeners();
    }
    final was = _failed;
    try {
      final file = File(_path), made = File(_new);
      file.parent.createSync(recursive: true);
      made.writeAsStringSync(jsonEncode(_library.toJson()), flush: true);
      if (file.existsSync()) file.copySync(_old);
      made.renameSync(_path);
      _dirty = false;
      _failed = null;
      _again = null;
    } catch (e) {
      if (was == null) _log.error('save kicks failed: ${e.runtimeType}');
      _failed = _unsaved;
      _tryAgain();
    }
    if (_failed != was) notifyListeners();
    return _failed == null;
  }

  @override
  void dispose() {
    flushNow();
    _timer?.cancel();
    super.dispose();
  }
}
