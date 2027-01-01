// The effects, sounds and claps the app puts on an edit by itself: the same for
// the same take, others for another one, never where they don't belong; and in
// the editor they are there to be changed, without counting as a change.
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_auto_fx.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_studio.dart';
import 'package:viper4windows/services/zaag/zaag_track_mix.dart';

import 'zaag_plan_checks.dart';

const _bpm = 150.0, _beat = 60 / _bpm;
const _styles = [
  'Terror',
  'Uptempo',
  'Hardstyle',
  'Euphoric hardstyle',
  'KRACH',
  'Latin zaag',
];

void main() {
  // A quiet start and a break between three drops.
  final barDb = [
    for (final (n, db) in const [
      (8, -30.0),
      (16, -12.0),
      (8, -30.0),
      (16, -12.0),
      (12, -30.0),
      (24, -11.0),
      (8, -30.0),
    ])
      ...List.filled(n, db),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * _beat];
  final a = Analysis(
    bpm: _bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    duration: beats.last,
  );
  (ZaagOptions, ZaagPlan) made(String style, int take) {
    final o = ZaagOptions();
    presetNamed(style)!.apply(o);
    o.style = style;
    return (o, planKicks(a, 1, o, take: take));
  }

  StudioEdits put(String style, int take, [SongFacts f = const SongFacts()]) {
    final (o, p) = made(style, take);
    return autoStudio(p, a, o, seed: take, facts: f);
  }

  test('the same take gets the same, another one something else', () {
    for (final s in _styles) {
      expect(put(s, 3), put(s, 3), reason: s);
      expect({for (var t = 1; t < 9; t++) '${put(s, t).toJson()}'}.length, 8);
      expect(
        [for (var t = 1; t < 9; t++) put(s, t)].where((x) => !x.isEmpty).length,
        greaterThan(6),
        reason: s,
      );
    }
  });

  test('a muffled stretch sweeps in, and is gone at once at a drop', () {
    final (_, p) = made('Hardstyle', 1);
    final at = EditBeats(a), drop = at.at(p.kickSections[1].start);
    FxBlock of(BlockFx fx, double x, double y) =>
        settled(FxBlock(fx, x, y), p, at);
    final into = of(BlockFx.underwater, drop - 16, drop);
    expect((into.smoothIn, into.smoothOut), (true, false));
    final before = of(BlockFx.radio, drop - 16, drop - 6);
    expect((before.smoothIn, before.smoothOut), (true, true));
    // (A stop cuts.)
    expect(of(BlockFx.silence, drop - 6, drop - 4).smoothIn, isFalse);
    for (final s in _styles) {
      for (var t = 1; t < 9; t++) {
        for (final b in put(s, t).blocks) {
          expect(b.smoothIn, b.fx.canEaseIn && b.from > .3, reason: '$s $t');
        }
      }
    }
  });

  test('in the song, on all of it, a few, and none on top of another', () {
    final at = EditBeats(a);
    for (final s in _styles) {
      for (var t = 1; t < 25; t++) {
        final (o, p) = made(s, t);
        final x = autoStudio(p, a, o, seed: t);
        final why = '$s $t ${x.toJson()}';
        expect(x.blocks.length, lessThan(12), reason: why);
        var end = 0.0;
        for (final b in x.blocks) {
          expect(b.from, greaterThanOrEqualTo(end), reason: why);
          expect(b.to, lessThanOrEqualTo(4.0 * barDb.length), reason: why);
          // (On a track of its own it would take a second mix.)
          expect(b.on, isNull, reason: why);
          for (final stop in p.pauses) {
            final t0 = at.secAt(b.from) + .04, t1 = at.secAt(b.to) - .04;
            expect(stop.start < t1 && stop.end > t0, isFalse, reason: why);
          }
          end = b.to;
        }
        for (final c in x.clips) {
          expect(c.at, greaterThanOrEqualTo(0), reason: why);
          expect(c.sound, isNotNull, reason: why);
        }
        expect(x.touches(MixTrack.kicks) || x.needsVoice, isFalse);
      }
    }
  });

  test('singing is left alone, drums of the song are not doubled', () {
    for (final s in _styles) {
      for (var t = 1; t < 12; t++) {
        final x = put(
          s,
          t,
          SongFacts(sung: (_, _) => 1, claps: true, hats: true, sounds: true),
        );
        expect(x.blocks, isEmpty, reason: s);
        expect(x.clips, isEmpty, reason: s);
        for (final l in x.loops) {
          expect(l.rows.keys, isNot(contains(BeatVoice.clap)));
          expect(l.rows.keys, isNot(contains(BeatVoice.hat)));
        }
      }
    }
  });

  test('kept as the app\'s own until the user changes something', () {
    final own = StudioEdits.none.withBlocks(const [
      FxBlock(BlockFx.stutter, 30, 32),
    ]).asGiven;
    var e = ZaagEdits.empty('x', 8).withStudio(own);
    expect(e.isEmpty, isTrue);
    e = ZaagEdits.fromJson(e.toJson());
    expect((e.isEmpty, e.studio.blocks.length), (true, 1));
    // All taken out is a change too, and stays one.
    e = e.withStudio(e.studio.withBlocks(const []));
    expect(e.isEmpty, isFalse);
    e = ZaagEdits.fromJson(e.toJson());
    expect((e.isEmpty, e.studio.isEmpty), (false, true));
    // It goes along with its part.
    final moved = own.carried([4, 5, 6, 7, 0, 1, 2, 3], blocks: 8);
    expect((moved.untouched, moved.blocks.single.from), (true, 94.0));
  });

  test('edits from before it are made again without it', () {
    final old = ZaagOptions().toJson()..remove('autoFx');
    expect(ZaagOptions.fromJson(old).autoFx, isFalse);
    expect(ZaagOptions.fromJson(withV36(old)).autoFx, isTrue);
    final off = ZaagOptions().toJson()..['autoFx'] = false;
    expect(ZaagOptions.fromJson(withV36(off)).autoFx, isFalse);
  });

  test('the editor shows them, and Reset brings them back', () {
    final tmp = zaagTempDir('zaag_auto_fx_');
    final own = put('Hardstyle', 3);
    final z = ZaagService.instance;
    z
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin'
      ..options = (made('Hardstyle', 3).$1..autoFx = true)
      ..styleMix = []
      ..edits = null
      ..result = ZaagResult(
        output: '${tmp.path}/Song (Zaag Edit).mp3',
        songBpm: _bpm,
        kickBpm: _bpm,
        speed: 1,
        kicksPerBeat: 1,
        key: 'Am',
        kickName: 'Kick 01',
        kickSemitones: 0,
        sections: 1,
        drops: 1,
        seconds: 1,
        stats: const RenderStats(0, 0, 0, 0, 0),
        input: '${tmp.path}/Song.mp3',
        analysis: a.toJson(),
        options: z.options.toJson(),
        take: 3,
        autoFx: own.toJson(),
      );
    addTearDown(
      () => z
        ..result = null
        ..edits = null
        ..options = ZaagOptions(),
    );
    final c = ZaagEditorController(z);
    addTearDown(c.dispose);
    c.load(z.result!);
    expect(own.blocks, isNotEmpty);
    expect(c.studio, own);
    expect((c.edits.isEmpty, z.hasEdits.value), (true, false));
    c.removeStudio((sound: false, i: 0));
    expect(c.studio.blocks.length, own.blocks.length - 1);
    expect((c.edits.isEmpty, z.hasEdits.value), (false, true));
    c.resetAll();
    expect((c.studio, c.edits.isEmpty), (own, true));
    // Turned off on the page: gone, as the next edit is without them.
    z.options.autoFx = false;
    c.replan();
    expect(c.studio.isEmpty, isTrue);
  });
}
