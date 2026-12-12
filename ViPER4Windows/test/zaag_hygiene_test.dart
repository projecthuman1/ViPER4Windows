// Test hygiene, read from the test sources: temp folders are deleted, and
// no test touches the real Zaagify settings. (It can't see files written
// outside a temp folder; listing %TEMP% before and after a full run does.)
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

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
}
