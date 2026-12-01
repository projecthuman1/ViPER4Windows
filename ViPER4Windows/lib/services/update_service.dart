import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:viper4windows/app_version.dart';
import 'package:viper4windows/services/app_lifecycle.dart';
import 'package:viper4windows/services/file_logger.dart';

/// Opens [url] in the default browser.
Future<void> openUrl(String url) async {
  if (!url.startsWith('https://')) return;
  await Process.start('rundll32', [
    'url.dll,FileProtocolHandler',
    url,
  ], mode: ProcessStartMode.detached);
}

const kVbCableUrl = 'https://vb-audio.com/Cable/';
const kReleasesUrl = '$kRepoUrl/releases';

enum UpdatePhase { idle, checking, upToDate, available, downloading, ready, error }

class ReleaseInfo {
  final String version; // e.g. 2.5.0
  final String tag; // e.g. v2.5.0-ph1
  final String name;
  final String notes;
  final String pageUrl;
  final String? setupUrl;
  final int setupSize;
  final String? sha256; // from the asset's "digest", when GitHub provides it

  const ReleaseInfo({
    required this.version,
    required this.tag,
    required this.name,
    required this.notes,
    required this.pageUrl,
    required this.setupUrl,
    required this.setupSize,
    required this.sha256,
  });
}

/// Checks the fork's GitHub releases for a newer version, downloads the
/// installer and runs it.
class UpdateService extends ChangeNotifier {
  UpdateService._();
  static final UpdateService instance = UpdateService._();

  static const _apiUrl =
      'https://api.github.com/repos/$kRepoSlug/releases/latest';
  static const _assetName = 'ViPER4Windows_Setup.exe';

  final _log = AppLogger('Updater');

  UpdatePhase phase = UpdatePhase.idle;
  ReleaseInfo? latest;
  String error = '';
  double progress = 0; // 0..1 while downloading
  String? _installerPath;
  bool autoCheck = true;
  String skippedVersion = '';
  DateTime? lastChecked;

  /// Set when an automatic check found an update the user hasn't skipped.
  bool get shouldPrompt =>
      phase == UpdatePhase.available &&
      latest != null &&
      latest!.version != skippedVersion;

  File get _settingsFile => File(
    '${Platform.environment['APPDATA']}\\ViPER4Windows\\updater.json',
  );

  Future<void> start() async {
    _load();
    if (autoCheck) {
      // Give the app time to settle before going online.
      Timer(const Duration(seconds: 8), () => check());
    }
  }

  void _load() {
    try {
      final f = _settingsFile;
      if (!f.existsSync()) return;
      final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      autoCheck = j['autoCheck'] as bool? ?? true;
      skippedVersion = j['skippedVersion'] as String? ?? '';
    } catch (e) {
      _log.warning('settings: $e');
    }
  }

  void _save() {
    try {
      final f = _settingsFile;
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(
        const JsonEncoder.withIndent(
          '  ',
        ).convert({'autoCheck': autoCheck, 'skippedVersion': skippedVersion}),
      );
    } catch (e) {
      _log.warning('save: $e');
    }
  }

  void setAutoCheck(bool v) {
    autoCheck = v;
    _save();
    notifyListeners();
  }

  void skip(String version) {
    skippedVersion = version;
    _save();
    notifyListeners();
  }

  static List<int> _parse(String v) {
    final m = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(v);
    if (m == null) return const [0, 0, 0];
    return [for (var i = 1; i <= 3; i++) int.parse(m.group(i)!)];
  }

  /// True if version string [a] is newer than [b].
  static bool isNewer(String a, String b) {
    final x = _parse(a), y = _parse(b);
    for (var i = 0; i < 3; i++) {
      if (x[i] != y[i]) return x[i] > y[i];
    }
    return false;
  }

  HttpClient _client() => HttpClient()
    ..userAgent = 'ViPER4Windows-Updater/$kAppVersion'
    ..connectionTimeout = const Duration(seconds: 15);

  Future<void> check() async {
    if (phase == UpdatePhase.checking || phase == UpdatePhase.downloading) {
      return;
    }
    phase = UpdatePhase.checking;
    error = '';
    notifyListeners();
    final client = _client();
    try {
      final req = await client.getUrl(Uri.parse(_apiUrl));
      req.headers.set('Accept', 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 20));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        throw HttpException('GitHub answered ${res.statusCode}');
      }
      final j = jsonDecode(body) as Map<String, dynamic>;
      final tag = j['tag_name'] as String? ?? '';
      String? url;
      var size = 0;
      String? sha;
      for (final a in (j['assets'] as List? ?? const [])) {
        final m = a as Map<String, dynamic>;
        if (m['name'] == _assetName) {
          url = m['browser_download_url'] as String?;
          size = (m['size'] as num?)?.toInt() ?? 0;
          final d = m['digest'] as String?;
          if (d != null && d.startsWith('sha256:')) sha = d.substring(7);
        }
      }
      latest = ReleaseInfo(
        version: _parse(tag).join('.'),
        tag: tag,
        name: j['name'] as String? ?? tag,
        notes: j['body'] as String? ?? '',
        pageUrl: j['html_url'] as String? ?? kReleasesUrl,
        setupUrl: url,
        setupSize: size,
        sha256: sha,
      );
      lastChecked = DateTime.now();
      phase = isNewer(latest!.version, kAppVersion)
          ? UpdatePhase.available
          : UpdatePhase.upToDate;
      _log.info('latest=$tag current=$kAppVersion -> $phase');
    } catch (e) {
      phase = UpdatePhase.error;
      error = 'Could not check for updates: $e';
      _log.warning(error);
    } finally {
      client.close(force: true);
      notifyListeners();
    }
  }

  /// Downloads the installer of [latest] to %TEMP% and verifies it.
  Future<void> download() async {
    final rel = latest;
    if (rel == null || rel.setupUrl == null) {
      phase = UpdatePhase.error;
      error = 'This release has no installer attached.';
      notifyListeners();
      return;
    }
    phase = UpdatePhase.downloading;
    progress = 0;
    error = '';
    notifyListeners();
    final dir = Directory('${Directory.systemTemp.path}\\ViPER4Windows-update');
    final file = File('${dir.path}\\ViPER4Windows_Setup-${rel.version}.exe');
    final client = _client();
    try {
      dir.createSync(recursive: true);
      final req = await client.getUrl(Uri.parse(rel.setupUrl!));
      final res = await req.close();
      if (res.statusCode != 200) {
        throw HttpException('download answered ${res.statusCode}');
      }
      final total = rel.setupSize > 0 ? rel.setupSize : res.contentLength;
      final sink = file.openWrite();
      var got = 0;
      var lastNotify = DateTime.now();
      await for (final chunk in res) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0 &&
            DateTime.now().difference(lastNotify).inMilliseconds > 100) {
          progress = got / total;
          lastNotify = DateTime.now();
          notifyListeners();
        }
      }
      await sink.close();
      if (rel.setupSize > 0 && got != rel.setupSize) {
        throw Exception('download incomplete ($got of ${rel.setupSize} bytes)');
      }
      if (rel.sha256 != null) {
        final hash = await _sha256(file);
        if (hash != rel.sha256!.toLowerCase()) {
          throw Exception('checksum mismatch, the download was discarded');
        }
      }
      _installerPath = file.path;
      progress = 1;
      phase = UpdatePhase.ready;
      _log.info('downloaded ${file.path} ($got bytes)');
    } catch (e) {
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
      phase = UpdatePhase.error;
      error = 'Download failed: $e';
      _log.warning(error);
    } finally {
      client.close(force: true);
      notifyListeners();
    }
  }

  static Future<String> _sha256(File f) async {
    final r = await Process.run('certutil', ['-hashfile', f.path, 'SHA256']);
    final line = (r.stdout as String)
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim().replaceAll(' ', ''))
        .firstWhere(
          (l) => RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(l),
          orElse: () => '',
        );
    return line.toLowerCase();
  }

  /// Installs the downloaded update: saves settings and closes the app, then
  /// a small helper starts Setup (UAC prompt) once the app has exited. Setup
  /// restarts Windows Audio instead of rebooting and reopens the app when
  /// done. If the UAC prompt is declined, the helper reopens the app.
  Future<bool> install() async {
    final path = _installerPath;
    if (path == null || !File(path).existsSync()) return false;
    try {
      String q(String s) => s.replaceAll("'", "''");
      final setup = q(path);
      final appExe = q(Platform.resolvedExecutable);
      // Start-Process goes through ShellExecute, which shows the UAC prompt
      // (a plain CreateProcess fails with "elevation required").
      // /SILENT: progress window only. /NORESTART: never reboot.
      final script =
          "Wait-Process -Id $pid -Timeout 20 -ErrorAction SilentlyContinue; "
          "try { Start-Process -FilePath '$setup' "
          "-ArgumentList '/SILENT','/NORESTART','/SUPPRESSMSGBOXES' -ErrorAction Stop } "
          "catch { Start-Process -FilePath '$appExe' }";
      await Process.start('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-Command',
        script,
      ], mode: ProcessStartMode.detached);
      _log.info('update helper started for $path, quitting');
      await quitApp();
      return true;
    } catch (e) {
      phase = UpdatePhase.error;
      error = 'Could not start the installer: $e';
      notifyListeners();
      return false;
    }
  }
}
