import 'dart:io';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

void main() {
  // The recordings the kits play, each there, cut to what plays, and no
  // others.
  final want = {
    for (final d in kLiveDrums)
      for (final l in kLiveLayers) '${d}_$l',
  };
  final dir = Directory('assets/live_drums');
  final have = {
    if (dir.existsSync())
      for (final f in dir.listSync().whereType<File>())
        if (f.path.toLowerCase().endsWith('.wav'))
          f.uri.pathSegments.last.replaceAll('.wav', ''),
  };
  if (have.length != want.length || !have.containsAll(want)) {
    throw StateError(
      'Expected the ${want.length} recordings, found ${have.length}. '
      'Run dart tool/get_live_drums.dart.',
    );
  }
  for (final name in want) {
    final x = liveDrum(name);
    if (x.isEmpty ||
        x.length > 2 * kLiveMaxSec * 44100 ||
        x.any((s) => !s.isFinite)) {
      throw StateError('Bad recording $name');
    }
  }
  stdout.writeln('${want.length} recordings, each at most $kLiveMaxSec s');
  for (final mode in [Percussion.studio, Percussion.metal, Percussion.tekk]) {
    for (final perBar in [4, 6, 8]) {
      const beat = 0.3;
      final bar = beat * perBar;
      final p = planPerc(
        parts: [
          PercPart(
            start: bar,
            end: bar * 11,
            mode: mode,
            b0: 4,
            perBar: perBar,
            kickBeat: beat,
            leadIn: 0,
            prevEnd: 0,
            first: true,
            pattern: const [0, 4, 8, 12],
            seed: 1,
            buildStart: 0,
          ),
        ],
        kicks: [
          for (var i = perBar; i < 11 * perBar; i++)
            KickHit(i * beat, 1, beat, 1),
        ],
        pauses: [],
        mutes: [],
        endTime: bar * 11,
        beatTime: (x) => x * bar / 4,
        chordAt: (_) => 0,
        keyRoot: 0,
        randomized: false,
      );
      final hits = p.hits;
      if (hits.isEmpty ||
          hits.any((h) => (h.recording == null) != (mode == Percussion.tekk)) ||
          hits.any((h) => h.recording != null && !want.contains(h.recording))) {
        throw StateError('Mapping failed $mode');
      }
      if (mode != Percussion.tekk &&
          perBar == 4 &&
          hits.where((h) => h.recording!.startsWith('tom_')).length != 3) {
        throw StateError('Missing fill');
      }
      final render = percKit();
      final track = buildPercTrack(
        hits,
        render,
        (bar * 11 * 44100).round(),
        44100,
      );
      if (track.any((s) => !s.isFinite) || track.every((s) => s == 0)) {
        throw StateError('Invalid render');
      }
      stdout.writeln('$mode $perBar beats per bar: ${hits.length} hits');
    }
  }
}
