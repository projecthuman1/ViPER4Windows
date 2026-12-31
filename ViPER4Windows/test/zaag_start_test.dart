// Where an edit starts (see startAt in zaag_song_map.dart), what a chord that is
// heard well is worth ([safeNote]), and that a long kick made for a gallop
// leaves the beat in place.

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_song_map.dart';

SongMap map(List<double> Function(int q) of) => SongMap(
  bars: 8,
  beatBands: const [],
  level: List.filled(8, 0),
  low: List.filled(8, 0),
  step: List.filled(8, 0),
  lift: List.filled(8, 0),
  voice: List.filled(8, 0.5),
  sung: [for (var q = 0; q < 128; q++) of(q).first],
  parts: const [SongPart(0, 8)],
  sure: 1,
);

void main() {
  test('a line that starts on the bar is a clean start', () {
    final s = startAt(map((q) => [q >= 64 ? 1 : 0]), 4);
    expect((s.early, s.soft), (0, 0));
    expect(s.sung, 0);
  });

  test('a line that starts ahead of the bar is whole', () {
    final s = startAt(map((q) => [q >= 60 ? 1 : 0]), 4);
    expect((s.early, s.soft), (4, 0));
  });

  test('in the middle of a line it comes in softly, and says so', () {
    final s = startAt(map((q) => [1]), 4);
    expect((s.early, s.soft), (0, 16));
    expect(s.sung, 1);
  });

  Analysis song({required bool closer, List<int> tops = const [1, 9, 2, 10]}) {
    final a = Analysis(
      bpm: 150,
      beats: [for (var i = 0; i < 40; i++) i * 0.4],
      downbeat: 0,
      key: const SongKey(11, true, 0.9),
      barDb: List.filled(8, -10),
      barRoots: const [11, 11, 11, 6, 11, 11, 11, 6],
      barRootConf: List.filled(8, 1),
      barTopPcs: [
        for (var b = 0; b < 8; b++) b % 4 == 3 ? tops : const [11, 6, 2],
      ],
      barBassHz: List.filled(8, 0),
      barBassStable: List.filled(8, 0),
      duration: 16,
    );
    return closer ? a.heardClosely : a;
  }

  test('a sure chord counts where its other notes are heard', () {
    expect(safeNote(song(closer: false), 3).pc, 11);
    expect(safeNote(song(closer: true), 3).pc, 6);
    // (Nothing of it is there: as before.)
    final other = song(closer: true, tops: const [11, 4, 7]);
    expect(safeNote(other, 3).pc, isNot(6));
  });

  test('it is saved, and an edit from before has it off', () {
    final a = song(closer: true);
    expect(Analysis.fromJson(a.toJson()).closer, isTrue);
    expect(Analysis.fromJson(a.toJson()..remove('closer')).closer, isFalse);
    expect(a.shifted(1).closer, isTrue);
  });

  test('a saved edit from before plays as it did, settings have it on', () {
    expect(ZaagOptions.fromJson(const {}).closer, isFalse);
    final old = ZaagOptions().toJson()..remove('closer');
    expect(ZaagOptions.fromJson(withV36(old)).closer, isTrue);
    final off = ZaagOptions().toJson()..['closer'] = false;
    expect(ZaagOptions.fromJson(withV36(off)).closer, isFalse);
  });
}
