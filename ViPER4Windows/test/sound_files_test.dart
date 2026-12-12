import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/soundboard/sound_files.dart';

void main() {
  test('sound file names are safe on Windows', () {
    final cases = <(String, String, String)>[
      ('Metal pipe', '.mp3', 'Metal pipe.mp3'),
      ('a<b>:c', '.wav', 'abc.wav'),
      ('what?*|"/\\', '.ogg', 'what.ogg'),
      ('trailing dots...', '.mp3', 'trailing dots.mp3'),
      ('trailing space   ', '.mp3', 'trailing space.mp3'),
      ('  lots   of\t space\n', '.mp3', 'lots of space.mp3'),
      ('a..b', '.mp3', 'a.b.mp3'),
      ('..', '.mp3', 'sound.mp3'),
      ('', '.mp3', 'sound.mp3'),
      ('???', '.mp3', 'sound.mp3'),
      ('CON', '.mp3', '_CON.mp3'),
      ('nul', '.wav', '_nul.wav'),
      ('com1', '.mp3', '_com1.mp3'),
      ('LPT9', '.mp3', '_LPT9.mp3'),
      ('CONSOLE', '.mp3', 'CONSOLE.mp3'),
      ('bruh 😂', '.mp3', 'bruh 😂.mp3'),
      ('Señal de prueba', '.FLAC', 'Señal de prueba.flac'),
      ('tab\x01ctrl\x7F', '.mp3', 'tabctrl.mp3'),
    ];
    for (final (stem, ext, want) in cases) {
      expect(sanitizeSoundFileName(stem, ext), want, reason: stem);
    }
  });

  test('long names are cut at 80 units, never inside an emoji', () {
    final long = sanitizeSoundFileName('x' * 200, '.mp3');
    expect(long, '${'x' * 80}.mp3');
    // An emoji (2 units) across the limit is dropped whole.
    final emoji = sanitizeSoundFileName('${'y' * 79}😂😂', '.mp3');
    expect(emoji, '${'y' * 79}.mp3');
    // Cutting must not leave a trailing dot or space.
    final dots = sanitizeSoundFileName('${'z' * 78}. abc', '.wav');
    expect(dots, '${'z' * 78}.wav');
  });

  test('only sound extensions are allowed', () {
    expect(() => sanitizeSoundFileName('x', '.exe'), throwsArgumentError);
    expect(() => sanitizeSoundFileName('x', ''), throwsArgumentError);
    expect(sanitizeSoundFileName('x', '.AIFF'), 'x.aiff');
    expect(soundExtension(r'C:\a\b.Mp3'), '.mp3');
    expect(soundExtension('noext'), '');
    expect(soundStem(r'C:\a\my sound.wav'), 'my sound');
  });

  test('plain file names only', () {
    expect(isPlainSoundFileName('a.mp3'), isTrue);
    expect(isPlainSoundFileName(r'C:\a.mp3'), isFalse);
    expect(isPlainSoundFileName('../a.mp3'), isFalse);
    expect(isPlainSoundFileName('a/b.mp3'), isFalse);
    expect(isPlainSoundFileName('a..mp3'), isFalse);
    expect(isPlainSoundFileName(''), isFalse);
  });

  test('a taken name gets (2), (3)...', () {
    final dir = Directory.systemTemp.createTempSync('v4w_sound_files_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final a = uniqueTarget(dir, 'Honk.mp3');
    expect(a.uri.pathSegments.last, 'Honk.mp3');
    a.writeAsStringSync('x');
    final b = uniqueTarget(dir, 'Honk.mp3');
    expect(b.uri.pathSegments.last, 'Honk (2).mp3');
    b.writeAsStringSync('x');
    expect(uniqueTarget(dir, 'Honk.mp3').uri.pathSegments.last, 'Honk (3).mp3');
    // Windows file names are not case sensitive.
    expect(uniqueTarget(dir, 'HONK.mp3').uri.pathSegments.last, 'HONK (3).mp3');
  });
}
