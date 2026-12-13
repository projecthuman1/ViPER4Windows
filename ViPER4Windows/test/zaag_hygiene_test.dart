// Test hygiene, read from the test sources: temp folders are deleted, and
// no test touches the real Zaagify settings. (It can't see files written
// outside a temp folder; listing %TEMP% before and after a full run does.)
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

/// [src] without its comments, so a comment naming a call doesn't count.
String _code(String src) => src
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
    .replaceAll(RegExp(r'//[^\n]*'), '');

int _count(String s, Pattern p) => p.allMatches(s).length;

/// What is wrong with the test file [name] whose source is [src] (empty
/// when nothing is).
List<String> hygieneProblems(String name, String src) {
  final code = _code(src);
  final problems = <String>[];
  // Every temp folder made here is deleted here: zaagTempDir (which
  // deletes its own) instead, or one recursive delete per createTemp.
  final made = _count(code, RegExp(r'\.createTemp(Sync)?\('));
  final deleted = _count(
    code,
    RegExp(r'\.delete(Sync)?\(\s*recursive:\s*true\s*\)'),
  );
  if (made > deleted) {
    problems.add(
      '$name: $made createTemp, $deleted recursive delete '
      '(use zaagTempDir)',
    );
  }
  // The settings of the app are the user's: a test that uses the service
  // moves them to a temp folder first.
  if (code.contains('ZaagService.instance') && !code.contains('settingsPath')) {
    problems.add('$name: uses ZaagService.instance without settingsPath');
  }
  if (code.contains('SoundboardService.instance') &&
      !(code.contains('settingsPath') && code.contains('soundsDir'))) {
    problems.add(
      '$name: uses SoundboardService.instance without settingsPath and '
      'soundsDir',
    );
  }
  if (code.contains('HotkeyService.instance') &&
      !code.contains('settingsPath')) {
    problems.add('$name: uses HotkeyService.instance without settingsPath');
  }
  return problems;
}

void main() {
  test('the rules catch a leftover folder and the real settings', () {
    expect(
      hygieneProblems('a', '''
  setUpAll(() {
    final d = Directory.systemTemp.createTempSync('zaag_page_');
    ZaagService.instance..settingsPath = '\${d.path}/zaag.json';
  });'''),
      hasLength(1),
    );
    expect(
      hygieneProblems('b', '''
  setUpAll(() {
    final d = zaagTempDir('zaag_page_');
    ZaagService.instance..settingsPath = '\${d.path}/zaag.json';
  });'''),
      isEmpty,
    );
    expect(
      hygieneProblems('c', '''
  setUp(() => dir = Directory.systemTemp.createTempSync('zaag_naming_'));
  tearDown(() => dir.deleteSync(recursive: true));'''),
      isEmpty,
    );
    // A second folder needs its own delete.
    expect(
      hygieneProblems('d', '''
  final a = Directory.systemTemp.createTempSync('x');
  final b = await Directory.systemTemp.createTemp('y');
  a.deleteSync(recursive: true);'''),
      hasLength(1),
    );
    expect(
      hygieneProblems('e', '''
  final z = ZaagService.instance;
  z.options = ZaagOptions();'''),
      hasLength(1),
    );
    // The soundboard and the shortcuts keep off the real settings too.
    expect(
      hygieneProblems('g', '''
  SoundboardService.instance.settingsPath = '\${d.path}/s.json';'''),
      hasLength(1),
    );
    expect(
      hygieneProblems('h', '''
  SoundboardService.instance
    ..settingsPath = '\${d.path}/s.json'
    ..soundsDir = '\${d.path}/S';'''),
      isEmpty,
    );
    expect(
      hygieneProblems('i', '''
  await HotkeyService.instance.reload();'''),
      hasLength(1),
    );
    expect(
      hygieneProblems('j', '''
  HotkeyService.instance.settingsPath = '\${d.path}/h.json';'''),
      isEmpty,
    );
    // Comments don't count.
    expect(
      hygieneProblems('f', '''
  // Never Directory.systemTemp.createTempSync('x') here.
  /* ZaagService.instance */'''),
      isEmpty,
    );
  });

  test('every test deletes its temp folders and keeps off the settings', () {
    final dir = Directory('test');
    expect(dir.existsSync(), isTrue, reason: 'run from the app folder');
    // This file names the calls in its own examples.
    final files = [
      for (final f in dir.listSync())
        if (f is File &&
            f.path.endsWith('.dart') &&
            f.uri.pathSegments.last != 'zaag_hygiene_test.dart')
          f,
    ]..sort((a, b) => a.path.compareTo(b.path));
    expect(files.length, greaterThan(20));
    final problems = [
      for (final f in files)
        ...hygieneProblems(f.uri.pathSegments.last, f.readAsStringSync()),
    ];
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('the Zaagify log names no user paths, PC or account names', () {
    const env = {'USERNAME': 'Jane.Doe', 'COMPUTERNAME': 'JANES-PC'};
    bool clean(String s) =>
        !s.contains(r':\') &&
        !s.contains(r'\\') &&
        !s.contains('/Users/') &&
        !s.contains('/home/') &&
        !s.toLowerCase().contains('jane.doe') &&
        !s.toLowerCase().contains('janes-pc');
    final e = FileSystemException(
      'Cannot open file',
      r'C:\Users\Jane.Doe\Music\My Songs\Claim it (Edit 3).mp3',
      const OSError('The system cannot find the file specified.', 2),
    );
    final lines = [
      redactPaths('$e', env: env),
      redactPaths(
        r'PathNotFoundException: Directory listing failed, path = '
        r"'D:/Kicks/Jane.Doe/' (OS Error: denied)",
        env: env,
      ),
      redactPaths(r'open \\JANES-PC\share\kicks\Kick 01.wav failed', env: env),
      redactPaths('copy /Users/jane/Music/a b.wav and /home/jane/x', env: env),
      redactPaths('Jane.Doe on JANES-PC: no access', env: env),
    ];
    for (final l in lines) {
      expect(clean(l), isTrue, reason: l);
    }
    // The rest of the message stays readable.
    expect(lines.first, contains('Cannot open file'));
    expect(lines.first, contains("'<path>'"));
    expect(lines.first, contains('cannot find the file'));
    expect(lines.last, '<user> on <pc>: no access');
    expect(
      redactPaths('limiter -3.0 dB, 41.2 s', env: env),
      'limiter -3.0 dB, 41.2 s',
    );
    // An account name with an apostrophe does not split a quoted path
    // (nor an unquoted one), and a quote inside a folder name neither.
    const obrien = {'USERNAME': "O'Brien", 'COMPUTERNAME': 'OB-DESKTOP'};
    expect(
      redactPaths(
        r"FileSystemException: Cannot open file, path = "
        r"'C:\Users\O'Brien\Music\x.mp3' (OS Error: denied)",
        env: obrien,
      ),
      "FileSystemException: Cannot open file, path = '<path>' "
      '(OS Error: denied)',
    );
    expect(
      redactPaths(r"open C:\Users\O'Brien\Music\x.mp3 failed", env: obrien),
      'open <path> failed',
    );
    expect(
      redactPaths(
        r"path = 'D:\Music\Rock'n'Roll\Best Of\x.mp3' and 'E:\y.wav'",
        env: obrien,
      ),
      "path = '<path>' and '<path>'",
    );
    // The longer name first: no part of a PC name that holds the account's.
    expect(
      redactPaths(
        'Jane on JANES-PC',
        env: const {'USERNAME': 'Jane', 'COMPUTERNAME': 'JANES-PC'},
      ),
      '<user> on <pc>',
    );
    // The zaagify info line (as it is logged).
    final r = ZaagResult(
      output: r'C:\Users\Jane.Doe\Music\Song (Zaag Edit).mp3',
      input: r'C:\Users\Jane.Doe\Music\Song.mp3',
      songBpm: 128,
      kickBpm: 120,
      speed: 0.9375,
      kicksPerBeat: 1,
      key: 'Am',
      kickName: 'Slow Kick 04 G',
      kickSemitones: 2,
      sections: 5,
      drops: 5,
      seconds: 40,
      stats: const RenderStats(0, 0, -3, 0, 0),
    );
    expect(clean(zaagLogLine(r)), isTrue);
    final info = redactPaths(zaagLogLine(r), env: env);
    expect(clean(info), isTrue, reason: info);
    expect(info, startsWith('zaagified: song 128.0 BPM'));
    // Every Zaagify log call: no song or folder, and every error through
    // redactPaths.
    final src = _code(
      File('lib/services/zaag/zaag_service.dart').readAsStringSync(),
    );
    final calls = RegExp(r'_log\.\w+\(([^;]*)\);').allMatches(src).toList();
    expect(calls, isNotEmpty);
    for (final c in calls) {
      final arg = c[1]!;
      expect(arg, isNot(contains(r'$input')), reason: arg);
      expect(arg, isNot(contains(r'$dir')), reason: arg);
      expect(arg, isNot(contains(r'$path')), reason: arg);
      expect(
        arg.replaceAll(r"redactPaths('$e')", ''),
        isNot(contains(r'$e')),
        reason: arg,
      );
      expect(
        arg.contains('redactPaths') || !arg.contains(r'$'),
        isTrue,
        reason: arg,
      );
    }
  });
}
