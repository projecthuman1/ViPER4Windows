// The style in the file name: tags, numbering, long paths and remakes
// that keep the earlier file when the style changed. Files only in temp.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

StyleState _s(
  String base, {
  bool modified = false,
  List<String> mix = const [],
  bool user = false,
}) => (base: base, modified: modified, mix: mix, user: user);

ZaagResult _result(String output, String input, String tag) => ZaagResult(
  output: output,
  songBpm: 128,
  kickBpm: 160,
  speed: 1.25,
  kicksPerBeat: 1,
  key: 'Am',
  kickName: 'Kick 01',
  kickSemitones: 0,
  sections: 2,
  drops: 2,
  seconds: 1,
  stats: const RenderStats(0, 0, 0, 0, 0),
  input: input,
  tag: tag,
);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('zaag_naming_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('style tags', () {
    expect(styleTag(_s('Terror')), 'Terror');
    expect(styleTag(_s('Terror', modified: true)), 'Custom Terror');
    expect(styleTag(_s('')), 'Custom');
    expect(styleTag(_s('Terror', mix: ['Zaagahton'])), 'Terror x Zaagahton');
    expect(
      styleTag(_s('Terror', mix: ['Hard', 'Zaagahton'])),
      'Terror x Hard +1',
    );
    expect(styleTag(_s('', mix: ['Hard'])), 'Custom x Hard');
    expect(styleTag(_s('Night drive', user: true)), 'Night drive');
    expect(
      styleTag(_s('Night drive', modified: true, user: true)),
      'Custom Night drive',
    );
  });

  test('tags are safe in a file name', () {
    expect(
      styleTag(_s('A<b>:c"d/e\\f|g?h*i   j\nk\x7f', user: true)),
      'Abcdefghi jk',
    );
    expect(styleTag(_s('  spaced   out  ', user: true)), 'spaced out');
    final long = styleTag(_s('x' * 60, user: true));
    expect(long.length, 48);
    // The styles' own tags are kept as they are.
    for (final p in zaagPresets) {
      expect(styleTag(_s(p.name)), p.name);
    }
  });

  test('numbered names; no tag gives the old names', () {
    final song = '${dir.path}\\Song.mp3';
    final first = ZaagService.outputFor(song, tag: 'Terror');
    expect(first, '${dir.path}\\Song (Terror Zaag Edit).mp3');
    File(first).writeAsStringSync('');
    expect(
      ZaagService.outputFor(song, tag: 'Terror'),
      '${dir.path}\\Song (Terror Zaag Edit 2).mp3',
    );
    expect(ZaagService.outputFor(song), '${dir.path}\\Song (Zaag Edit).mp3');
    File('${dir.path}\\Song (Zaag Edit).mp3').writeAsStringSync('');
    expect(ZaagService.outputFor(song), '${dir.path}\\Song (Zaag Edit 2).mp3');
    // Forward slashes work too.
    expect(
      ZaagService.outputFor('${dir.path}/Other.flac', tag: 'Hard'),
      '${dir.path}\\Other (Hard Zaag Edit).mp3',
    );
  });

  test('long paths: the tag goes first, then the name gets shorter', () {
    String song(int n) => '${dir.path}\\${'a' * n}.mp3';
    const tag = 'Terror x Zaagahton';
    // Just fits without the tag: the name stays whole.
    final room = 240 - 4 - '${dir.path}\\'.length - ' (Zaag Edit).mp3'.length;
    final noTag = ZaagService.outputFor(song(room), tag: tag);
    expect(noTag, '${dir.path}\\${'a' * room} (Zaag Edit).mp3');
    expect(noTag.length, lessThanOrEqualTo(240));
    // Longer: the name is cut.
    final cut = ZaagService.outputFor(song(room + 30), tag: tag);
    expect(cut.length, lessThanOrEqualTo(240));
    expect(cut, endsWith('a (Zaag Edit).mp3'));
    // Short enough: everything stays.
    expect(
      ZaagService.outputFor(song(20), tag: tag),
      '${dir.path}\\${'a' * 20} (Terror x Zaagahton Zaag Edit).mp3',
    );
  });

  test('a remake overwrites the same style, else saves a new file', () {
    final song = '${dir.path}\\Song.mp3';
    final out = '${dir.path}\\Song (Terror Zaag Edit).mp3';
    File(out).writeAsStringSync('');
    final r = _result(out, song, 'Terror');
    expect(remakeOutput(r, 'Terror'), out);
    final other = remakeOutput(r, 'Custom Terror');
    expect(other, '${dir.path}\\Song (Custom Terror Zaag Edit).mp3');
    // A file of that name already there is never overwritten.
    File(other).writeAsStringSync('');
    expect(
      remakeOutput(r, 'Custom Terror'),
      '${dir.path}\\Song (Custom Terror Zaag Edit 2).mp3',
    );
    expect(File(out).existsSync(), isTrue);
  });
}
