import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:viper4windows/app_version.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/tts/tts_service.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';

/// One backup file on disk.
class BackupEntry {
  final File file;
  final DateTime created;
  final String reason;
  final int size;

  BackupEntry(this.file, this.created, this.reason, this.size);
}

/// Backs up everything you configured (settings, per-device settings,
/// presets, EQ/Dynamic System presets, DDC and convolver files, hotkeys,
/// the soundboard's settings, the user's own kicks) into one `.v4wbackup`
/// file (JSON). The
/// soundboard's sound files are not backed up: sounds whose file is gone
/// after a restore show as missing.
///
/// Automatic backups go to %APPDATA%\ViPER4Windows\Backups: one at start-up
/// and then every 30 minutes, only when something changed. The last 10 are
/// kept.
class BackupService extends ChangeNotifier {
  BackupService._();
  static final BackupService instance = BackupService._();

  static const _format = 'viper4windows-backup';
  static const keep = 10;
  static const _autoKernelLimit = 8 * 1024 * 1024; // skip big IRs in auto

  final _log = AppLogger('Backup');
  Timer? _timer;

  /// Called before the files are read, so a change still waiting to be
  /// saved (the soundboard saves shortly after a change) is in the backup.
  void Function()? beforeCollect;

  /// Another settings folder than the user's, for tests.
  @visibleForTesting
  static String? folder;

  String get _base =>
      folder ?? '${Platform.environment['APPDATA'] ?? ''}\\ViPER4Windows';
  Directory get backupDir => Directory('$_base\\Backups');

  // Folders that are replaced on restore, and folders that are only added to.
  static const _replaceDirs = ['devices', 'Preset', 'EQPreset', 'DynSysPreset'];
  static const _addDirs = ['DDC', 'Kernel'];
  static const _rootFiles = [
    'settings.json',
    'hotkeys.json',
    'updater.json',
    'autopresets.json',
    'autoeq.json',
    'voice.json',
    'soundboard.json',
    'tts.json',
    DesignStore.fileName,
  ];

  void start() {
    unawaited(_auto('start-up'));
    _timer = Timer.periodic(
      const Duration(minutes: 30),
      (_) => _auto('automatic'),
    );
  }

  void dispose_() => _timer?.cancel();

  /// Collects all files into a map of relative path -> bytes.
  Map<String, Uint8List> _collect({required bool includeBigKernels}) {
    try {
      beforeCollect?.call();
      TtsService.instance.flushPending();
      DesignStore.instance.flushNow();
    } catch (e) {
      _log.warning('save before backup: ${e.runtimeType}');
    }
    final out = <String, Uint8List>{};
    for (final name in _rootFiles) {
      final f = File('$_base\\$name');
      if (f.existsSync()) out[name] = f.readAsBytesSync();
    }
    for (final dir in [..._replaceDirs, ..._addDirs]) {
      final d = Directory('$_base\\$dir');
      if (!d.existsSync()) continue;
      for (final f in d.listSync().whereType<File>()) {
        final len = f.lengthSync();
        if (dir == 'Kernel' && !includeBigKernels && len > _autoKernelLimit) {
          continue;
        }
        final name = f.path.split(RegExp(r'[/\\]')).last;
        out['$dir/$name'] = f.readAsBytesSync();
      }
    }
    return out;
  }

  Uint8List _encode(Map<String, Uint8List> files, String reason) {
    final doc = {
      'format': _format,
      'version': 1,
      'app': kAppVersion,
      'createdAt': DateTime.now().toIso8601String(),
      'reason': reason,
      'files': files.map((k, v) => MapEntry(k, base64Encode(v))),
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(doc)));
  }

  String _fingerprint(Map<String, Uint8List> files) {
    final keys = files.keys.toList()..sort();
    final b = BytesBuilder();
    for (final k in keys) {
      b.add(utf8.encode(k));
      b.add(files[k]!);
    }
    return sha256.convert(b.takeBytes()).toString();
  }

  String _stamp(DateTime t) =>
      '${t.year}${_pad(t.month)}${_pad(t.day)}-${_pad(t.hour)}${_pad(t.minute)}${_pad(t.second)}';
  static String _pad(int n) => n.toString().padLeft(2, '0');

  File get _lastFingerprintFile => File('${backupDir.path}\\.last');

  Future<void> _auto(String reason) async {
    try {
      final files = _collect(includeBigKernels: false);
      if (files.isEmpty) return;
      final fp = _fingerprint(files);
      final last = _lastFingerprintFile;
      if (last.existsSync() && last.readAsStringSync() == fp) return;
      await _write(files, reason);
      last.writeAsStringSync(fp);
    } catch (e) {
      _log.warning('auto backup: $e');
    }
  }

  /// Makes a backup now (e.g. before restoring another one).
  Future<File?> backupNow(String reason) async {
    try {
      final files = _collect(includeBigKernels: false);
      if (files.isEmpty) return null;
      final f = await _write(files, reason);
      _lastFingerprintFile.writeAsStringSync(_fingerprint(files));
      return f;
    } catch (e) {
      _log.warning('backup: $e');
      return null;
    }
  }

  Future<File> _write(Map<String, Uint8List> files, String reason) async {
    backupDir.createSync(recursive: true);
    final safe = reason.replaceAll(RegExp(r'[^a-zA-Z0-9-]'), '-');
    final f = File(
      '${backupDir.path}\\backup-${_stamp(DateTime.now())}-$safe.v4wbackup',
    );
    await f.writeAsBytes(_encode(files, reason));
    _prune();
    _log.info('backup written: ${f.path} (${files.length} files)');
    notifyListeners();
    return f;
  }

  void _prune() {
    final all = list();
    for (final e in all.skip(keep)) {
      try {
        e.file.deleteSync();
      } catch (_) {}
    }
  }

  /// Backups, newest first.
  List<BackupEntry> list() {
    final d = backupDir;
    if (!d.existsSync()) return [];
    final out = <BackupEntry>[];
    final re = RegExp(r'backup-(\d{8})-(\d{6})-(.*)\.v4wbackup$');
    for (final f in d.listSync().whereType<File>()) {
      final m = re.firstMatch(f.path);
      if (m == null) continue;
      final s = m.group(1)! + m.group(2)!;
      final t = DateTime(
        int.parse(s.substring(0, 4)),
        int.parse(s.substring(4, 6)),
        int.parse(s.substring(6, 8)),
        int.parse(s.substring(8, 10)),
        int.parse(s.substring(10, 12)),
        int.parse(s.substring(12, 14)),
      );
      out.add(
        BackupEntry(f, t, m.group(3)!.replaceAll('-', ' '), f.lengthSync()),
      );
    }
    out.sort((a, b) => b.created.compareTo(a.created));
    return out;
  }

  /// Full backup (including large convolver files) for Export.
  Uint8List exportBytes() =>
      _encode(_collect(includeBigKernels: true), 'export');

  String exportFileName() =>
      'ViPER4Windows-backup-${_stamp(DateTime.now())}.v4wbackup';

  /// Restores a backup. Your current setup is backed up first.
  /// Returns null on success, or an error message.
  Future<String?> restoreBytes(Uint8List bytes) async {
    Map<String, dynamic> doc;
    try {
      doc = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } catch (_) {
      return 'This is not a ViPER4Windows backup file.';
    }
    if (doc['format'] != _format || doc['files'] is! Map) {
      return 'This is not a ViPER4Windows backup file.';
    }
    final files = <String, Uint8List>{};
    try {
      (doc['files'] as Map).forEach((k, v) {
        final path = k as String;
        // Only known locations, no "..": a backup can't write elsewhere.
        final parts = path.split('/');
        final ok =
            (parts.length == 1 && _rootFiles.contains(parts[0])) ||
            (parts.length == 2 &&
                [..._replaceDirs, ..._addDirs].contains(parts[0]) &&
                parts[1].isNotEmpty &&
                !parts[1].contains('..') &&
                !parts[1].contains('\\') &&
                !parts[1].contains(':'));
        if (ok) files[path] = base64Decode(v as String);
      });
    } catch (_) {
      return 'The backup file is damaged.';
    }
    if (!files.containsKey('settings.json')) {
      return 'The backup has no settings in it.';
    }

    await backupNow('before restore');
    try {
      for (final dir in _replaceDirs) {
        final d = Directory('$_base\\$dir');
        if (d.existsSync()) {
          for (final f in d.listSync().whereType<File>()) {
            f.deleteSync();
          }
        }
      }
      files.forEach((path, data) {
        final f = File('$_base\\${path.replaceAll('/', '\\')}');
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(data);
      });
    } catch (e) {
      _log.error('restore: $e');
      return 'Restore failed: $e';
    }
    if (files.containsKey(DesignStore.fileName)) DesignStore.instance.reload();
    _log.info('restored ${files.length} files (from ${doc['createdAt']})');
    notifyListeners();
    return null;
  }

  Future<String?> restoreFile(File f) async =>
      restoreBytes(await f.readAsBytes());
}
