import 'dart:convert';
import 'dart:io';

import 'package:viper4windows/app_version.dart';
import 'package:viper4windows/models/viper_state.dart';
import 'package:viper4windows/services/apo_registration_service.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/soundboard/soundboard_service.dart';

final _log = AppLogger('Diagnostics');

/// Builds a plain-text diagnostics report to attach to a bug report.
///
/// Personal details are removed before anything is shown or saved: the
/// Windows user folder (C:\Users\<name>), the account name, the PC name and
/// domain, account SIDs and e-mail addresses.
class DiagnosticsService {
  DiagnosticsService({Map<String, String>? env})
    : _env = env ?? Platform.environment;

  final Map<String, String> _env;

  static const _logTailBytes = 160 * 1024;

  /// Removes personal details from [text].
  String redact(String text) {
    var t = text;
    // C:\Users\name, C:\\Users\\name (JSON), C:/Users/name.
    t = t.replaceAllMapped(
      RegExp(
        r'([A-Za-z]:(?:\\\\|\\|/)Users(?:\\\\|\\|/))([^\\/"\x27:;,\r\n]+)',
        caseSensitive: false,
      ),
      (m) => '${m[1]}<user>',
    );
    // Account / PC / domain names wherever else they show up.
    final names = <String, String>{
      for (final k in ['USERNAME']) ?_env[k]: '<user>',
      for (final k in ['COMPUTERNAME', 'USERDOMAIN', 'LOGONSERVER'])
        ?_env[k]?.replaceAll('\\', ''): '<pc>',
    };
    // Longest first so a name containing another is fully replaced.
    final keys = names.keys.where((k) => k.trim().length >= 3).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final k in keys) {
      t = t.replaceAll(
        RegExp(RegExp.escape(k), caseSensitive: false),
        names[k]!,
      );
    }
    t = t.replaceAll(RegExp(r'S-1-5-21(-\d+)+'), '<sid>');
    t = t.replaceAll(RegExp(r'[\w.+-]+@[\w-]+\.[\w.-]+'), '<email>');
    return t;
  }

  String _tail(String path) {
    try {
      final f = File(path);
      if (!f.existsSync()) return '(not found)';
      final raf = f.openSync();
      try {
        final len = raf.lengthSync();
        final start = len > _logTailBytes ? len - _logTailBytes : 0;
        raf.setPositionSync(start);
        var s = utf8.decode(raf.readSync(len - start), allowMalformed: true);
        if (start > 0) {
          final nl = s.indexOf('\n');
          s = '[... older lines left out ...]\n${s.substring(nl + 1)}';
        }
        return s;
      } finally {
        raf.closeSync();
      }
    } catch (e) {
      return '(could not read: $e)';
    }
  }

  String _file(String path) {
    try {
      final f = File(path);
      return f.existsSync() ? f.readAsStringSync() : '(not found)';
    } catch (e) {
      return '(could not read: $e)';
    }
  }

  /// The report, already redacted.
  Future<String> build(ViperState state) async {
    final appData = '${_env['APPDATA'] ?? ''}\\ViPER4Windows';
    final programData =
        '${_env['ProgramData'] ?? r'C:\ProgramData'}\\ViPER4Windows';
    final sb = StringBuffer();
    void section(String title) => sb
      ..writeln()
      ..writeln('===== $title =====');

    sb.writeln('ViPER4Windows diagnostics');
    sb.writeln('Created: ${DateTime.now().toIso8601String()}');
    sb.writeln('App: $kAppVersion');
    sb.writeln('Driver: ${state.apoVersion.isEmpty ? '-' : state.apoVersion}');
    sb.writeln('Windows: ${Platform.operatingSystemVersion}');
    sb.writeln(
      'Output: ${state.currentDeviceName} '
      '(${state.isCurrentDeviceHeadphone ? 'headphones' : 'speakers'})',
    );
    sb.writeln('Master: ${state.masterEnabled ? 'on' : 'off'}');

    section('Outputs');
    try {
      final eps = await ApoRegistrationService().listRenderEndpoints();
      for (final e in eps) {
        sb.writeln(
          '${e.registered ? '[installed]    ' : '[not installed]'} '
          '${e.enhancementsOff ? '[enhancements off] ' : ''}${e.name}',
        );
      }
      if (eps.isEmpty) sb.writeln('(none)');
    } catch (e) {
      sb.writeln('(could not list: $e)');
    }

    for (final name in [
      'settings.json',
      'voice.json',
      'autopresets.json',
      'hotkeys.json',
      'updater.json',
    ]) {
      section(name);
      sb.writeln(_file('$appData\\$name'));
    }

    // Counts and switches only: the sounds' names and files stay private.
    section('Soundboard');
    for (final e in SoundboardService.instance.diagnosticsSummary().entries) {
      sb.writeln('${e.key}: ${e.value}');
    }

    section('App log (viper.log, latest part)');
    sb.writeln(_tail('$appData\\viper.log'));
    section('Driver log (viper_apo.log, latest part)');
    sb.writeln(_tail('$programData\\viper_apo.log'));

    _log.info('Diagnostics report built (${sb.length} chars)');
    return redact(sb.toString());
  }
}
