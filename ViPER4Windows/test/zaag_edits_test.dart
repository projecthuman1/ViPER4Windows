import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

Analysis fake(List<double> barDb, {double bpm = 150}) {
  final beat = 60 / bpm;
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * beat];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    duration: beats.last,
  );
}

// 16 quiet, 32 loud, 16 quiet, 32 loud, 8 quiet bars (26 blocks).
final song = [
  ...List.filled(16, -30.0),
  ...List.filled(32, -12.0),
  ...List.filled(16, -26.0),
  ...List.filled(32, -12.0),
  ...List.filled(8, -28.0),
];

String pattern(List<bool> on) => [for (final b in on) b ? '#' : '.'].join();

String hitsKey(ZaagPlan p) => [
  for (final h in p.hits)
    '${h.t.toStringAsFixed(6)}/${h.bank}/${h.step}/${h.rise}/${h.hp}/'
        '${h.gain.toStringAsFixed(4)}/${h.shift}',
].join(' ');

String pausesKey(ZaagPlan p) => [
  for (final x in p.pauses)
    '${x.start.toStringAsFixed(4)}-${x.end.toStringAsFixed(4)}'
        '${x.cutKicks ? 'k' : ''}${x.cutMusic ? 'm' : ''}',
].join(' ');

void main() {
  final a = fake(song);
  final n = a.bars ~/ 4;

  group('edits model', () {
    test('JSON round trip, empties dropped, bad input refused', () {
      final e = ZaagEdits.empty('song.mp3', n)
          .withPitch(-1)
          .updateBlocks([3, 4], (b) => b.copyWith(kicks: true))
          .updateBlocks([9], (b) => b.copyWith(pitch: 2))
          .updateBlocks([12], (b) => b.copyWith(stop: PartStop.silence))
          .updateBlocks([20, 99], (b) => b.copyWith(kicks: false))
          .updateBlocks([20], (b) => b.copyWith(kicks: null))
          .withArrangement(Arrangement(List.filled(n, true), 'x'));
      expect(e.parts.keys.toSet(), {3, 4, 9, 12});
      final back = ZaagEdits.fromJson(
        jsonDecode(jsonEncode(e.toJson())) as Map,
      );
      expect(jsonEncode(back.toJson()), jsonEncode(e.toJson()));
      expect(back.shiftAt(9), 1);
      expect(back.shiftAt(0), -1);
      expect(back.stopAt(12), PartStop.silence);
      expect(back.locks[3], isTrue);
      expect(back.locks[5], isNull);
      expect(BlockEdit.fromJson({'p': 40, 's': 'weird'}).pitch, 12);
      expect(BlockEdit.fromJson({'s': 'weird'}).stop, PartStop.auto);
      expect(
        () => ZaagEdits.fromJson({...e.toJson(), 'v': 2}),
        throwsFormatException,
      );
      expect(() => ZaagEdits.fromJson({'x': 1}), throwsFormatException);
      expect(e.fits('song.mp3', n), isTrue);
      expect(e.fits('song.mp3', n + 1), isFalse);
    });

    test('parts, blocks and loudness helpers', () {
      final on = [for (final c in '..####..##..'.split('')) c == '#'];
      expect(
        [for (final p in partsOf(on)) p.label],
        ['Intro', 'Drop 1', 'Break 1', 'Drop 2', 'Outro'],
      );
      expect(
        [for (final p in partsOf(List.filled(5, true))) p.label],
        ['Whole song'],
      );
      final starts = blockStarts(a);
      expect(starts.length, n);
      expect(starts[1], a.barStart(4));
      expect(blockAt(starts, 0), 0);
      expect(blockAt(starts, starts[3] - 0.01), 2);
      expect(blockAt(starts, starts[3]), 3);
      expect(blockAt(starts, 1e6), n - 1);
      // Ending cut.
      final cut = partsOf(
        on,
        endTime: 9.5,
        starts: List.generate(12, (i) => i * 1.0),
      );
      expect(cut.last.label, 'Cut (ending)');
      expect(cut.last.from, 10);

      final silent = Float32List(2 * 4800);
      expect(
        loudnessDb(silent, 48000, 4800, step: 0.05).every((d) => d == -60),
        isTrue,
      );
      final square = Float32List.fromList([
        for (var i = 0; i < 4800 + 100; i++) ...[1.0, -1.0],
      ]);
      final l = loudnessDb(square, 48000, 4900, step: 0.05);
      expect(l.length, 3); // 2 full windows + a short one
      expect(l.first, closeTo(0, 0.05));
      expect(
        loudnessDb(square, 48000, 4900, step: 0.05, gainDb: -6).first,
        closeTo(-6, 0.05),
      );
    });
  });

  test('bars: chord roots and the loose-bass rule of the planner', () {
    // No chords read: every bar plays the key's root.
    final plain = barInfos(a);
    expect(plain.length, a.bars);
    expect(plain.every((b) => b.rootPc == a.key.root), isTrue);
    expect(plain.any((b) => b.loose), isFalse);
    expect(plain[3].start, closeTo(a.barStart(3), 1e-9));
    expect(plain[3].end, closeTo(a.barStart(4), 1e-9));
    expect(plain.last.end, closeTo(a.duration, 1e-9));

    Analysis withBass(double clarity) => Analysis(
      bpm: a.bpm,
      beats: a.beats,
      downbeat: 0,
      key: a.key,
      barDb: a.barDb,
      barRoots: [for (var b = 0; b < a.bars; b++) (b * 5) % 12],
      duration: a.duration,
      bassClarity: clarity,
      barBassClarity: [for (var b = 0; b < a.bars; b++) b % 3 == 0 ? 0.2 : 0.8],
    );
    final muddy = barInfos(withBass(0.2));
    for (final b in muddy) {
      expect(b.rootPc, (b.bar * 5) % 12);
      expect(b.loose, b.bar % 3 == 0, reason: 'bar ${b.bar}');
      expect(b.clarity, b.bar % 3 == 0 ? 0.2 : 0.8);
    }
    // A song with a clear bass keeps every note, even in unclear bars.
    expect(barInfos(withBass(0.6)).any((b) => b.loose), isFalse);
    expect(barInfos(withBass(0)).any((b) => b.loose), isFalse);
    expect(looseBassThreshold, 0.35);
  });

  group('pinned blocks', () {
    test('no locks: same as before; pins never move', () {
      final rnd = math.Random(7);
      final shapes = [
        null,
        StructureShape.of(ZaagOptions(), 0.4),
        StructureShape.of(ZaagOptions(structure: Structure.tight), 0.3),
        StructureShape.of(ZaagOptions(amount: KickAmount.whole), 0.3),
      ];
      for (var len = 8; len <= 60; len += 4) {
        final flat = List.filled(len, 0.0);
        final dip = [for (var i = 0; i < len; i++) i % 10 < 3 ? -20.0 : 0.0];
        for (final score in [flat, dip]) {
          for (final s in shapes) {
            final input = List.filled(len, true);
            expect(
              pattern(arrangeBlocks(input, score, s, locks: const []).on),
              pattern(arrangeBlocks(input, score, s).on),
            );
            for (var r = 0; r < 25; r++) {
              final locks = [
                for (var i = 0; i < len; i++)
                  switch (rnd.nextInt(6)) {
                    0 => true,
                    1 => false,
                    _ => null,
                  },
              ];
              final out = arrangeBlocks(input, score, s, locks: locks).on;
              for (var i = 0; i < len; i++) {
                if (locks[i] != null) expect(out[i], locks[i]);
              }
            }
          }
        }
      }
    });

    test(
      'examples: no forced intro over a pin, a pinned short break stays',
      () {
        final flat = List.filled(24, 0.0);
        final built = StructureShape.of(ZaagOptions(), 0.3);
        final pin0 = arrangeBlocks(
          List.filled(24, true),
          flat,
          built,
          locks: [true],
        );
        expect(pin0.on[0], isTrue);
        expect(pin0.introForced, isFalse);
        // A one-block pinned break and a one-block pinned drop survive.
        final locks = List<bool?>.filled(24, null)
          ..[10] = false
          ..[13] = true;
        final r = arrangeBlocks(
          List.filled(24, true),
          flat,
          built,
          locks: locks,
        );
        expect(r.on[10], isFalse);
        expect(r.on[9], isTrue);
        expect(r.on[13], isTrue);
        // All pinned off: all off.
        final off = arrangeBlocks(
          List.filled(24, true),
          flat,
          built,
          locks: List.filled(24, false),
        );
        expect(off.on.contains(true), isFalse);
        // introForcedFor agrees with arrangeBlocks on its own output.
        final plain = arrangeBlocks(List.filled(24, true), flat, built);
        expect(introForcedFor(plain.on, flat), plain.introForced);
      },
    );
  });

  group('plan with edits', () {
    final o = ZaagOptions();
    test('empty edits change nothing', () {
      for (final opts in [
        ZaagOptions(),
        ZaagOptions(structure: Structure.tight, pauses: Pauses.lots),
        ZaagOptions(structure: Structure.off),
        ZaagOptions(ending: Ending.lastKick),
      ]) {
        final p0 = planKicks(a, 1, opts);
        final p1 = planKicks(a, 1, opts, edits: ZaagEdits.empty('s', n));
        expect(hitsKey(p1), hitsKey(p0));
        expect(pausesKey(p1), pausesKey(p0));
        expect(p1.filters.length, p0.filters.length);
        expect(p1.levels.length, p0.levels.length);
        // Edits for another version of the song are ignored.
        final p2 = planKicks(
          a,
          1,
          opts,
          edits: ZaagEdits.empty('s', n + 3).withPitch(5),
        );
        expect(hitsKey(p2), hitsKey(p0));
      }
      // The analysis survives JSON (the editor plans from it).
      final back = Analysis.fromJson(
        jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>,
      );
      expect(hitsKey(planKicks(back, 1, o)), hitsKey(planKicks(a, 1, o)));
    });

    test('a frozen arrangement is played as it is, with a roll per drop', () {
      final base = planKicks(a, 1, o);
      final on = [...base.blockOn];
      // Cut a break into the middle of the first drop.
      final first = on.indexOf(true);
      final mid = first + 2;
      on[mid] = false;
      on[mid + 1] = false;
      final e = ZaagEdits.empty('s', n)
          .updateBlocks([mid, mid + 1], (b) => b.copyWith(kicks: false))
          .withArrangement(Arrangement(on, arrangementBasis(o, a)));
      final p = planKicks(a, 1, o, edits: e);
      expect(pattern(p.blockOn), pattern(on));
      final starts = blockStarts(a);
      // No kicks in the new break (apart from the roll into the next drop).
      final inBreak = p.hits.where(
        (h) => h.t >= starts[mid] + 0.01 && h.t < starts[mid] + 4 * a.beatSec,
      );
      expect(inBreak, isEmpty);
      // The drop after it starts with a kick, and has a build.
      expect(p.hits.any((h) => (h.t - starts[mid + 2]).abs() < 1e-6), isTrue);
      expect(
        p.builds.any((b) => (b.end - starts[mid + 2]).abs() < 1e-6),
        isTrue,
      );
      // A basis for another style: re-arranged, the pins still hold.
      final other = planKicks(
        a,
        1,
        o,
        edits: e.withArrangement(Arrangement(on, 'tight|x|y|1.00')),
      );
      expect(other.blockOn[mid], isFalse);
      expect(other.blockOn[mid + 1], isFalse);
    });

    test('pitch: whole song and per block, rolls take their drop\'s', () {
      final base = planKicks(a, 1, o);
      final starts = blockStarts(a);
      final drop2 = base.blockOn.indexOf(
        true,
        base.blockOn.indexOf(false, base.blockOn.indexOf(true)),
      );
      final e = ZaagEdits.empty('s', n).withPitch(-1).updateBlocks([
        for (var i = drop2; i < n && base.blockOn[i]; i++) i,
      ], (b) => b.copyWith(pitch: 2));
      final p = planKicks(a, 1, o, edits: e);
      for (final h in p.hits) {
        final b = blockAt(starts, h.t);
        if (b >= drop2 && base.blockOn[b]) expect(h.shift, 1);
        final inBuild = p.builds.any(
          (s) =>
              h.t >= s.start - 1e-6 &&
              h.t < s.end &&
              (s.end - starts[drop2]).abs() < 1e-6,
        );
        if (b < drop2 && !inBuild) expect(h.shift, -1);
        if (inBuild) expect(h.shift, 1);
      }
      // The roll into drop 2 plays at the drop's pitch.
      final roll = p.hits.where(
        (h) =>
            h.t < starts[drop2] - 1e-6 && h.t > starts[drop2] - 8 * a.beatSec,
      );
      expect(roll, isNotEmpty);
      expect(roll.every((h) => h.shift == 1), isTrue);
      expect(roll.first.withLen(0.1).shift, 1);
    });

    test('stops: none, kicks, silence, and the gap before a drop', () {
      final base = planKicks(a, 1, o);
      final starts = blockStarts(a);
      double end(int i) => i + 1 < n ? starts[i + 1] : a.duration;
      final first = base.blockOn.indexOf(true);
      final dropEnd = base.blockOn.indexOf(false, first) - 1; // last drop block
      // Automatic: the drop ends in a kick stop.
      bool endsAt(ZaagPlan p, int i) =>
          p.pauses.any((x) => (x.end - end(i)).abs() < 0.02);
      expect(endsAt(base, dropEnd), isTrue);
      ZaagPlan with1(int i, PartStop s, [ZaagOptions? oo]) => planKicks(
        a,
        1,
        oo ?? o,
        edits: ZaagEdits.empty(
          's',
          n,
        ).updateBlocks([i], (b) => b.copyWith(stop: s)),
      );
      expect(endsAt(with1(dropEnd, PartStop.none), dropEnd), isFalse);
      final silence = with1(dropEnd, PartStop.silence);
      final sp = silence.pauses.firstWhere(
        (x) => (x.end - end(dropEnd)).abs() < 0.02,
      );
      expect(sp.cutMusic, isTrue);
      // A kick stop in the middle of a drop, with no kick inside it.
      final ks = with1(first + 1, PartStop.kicks);
      final kp = ks.pauses.firstWhere(
        (x) => (x.end - end(first + 1)).abs() < 0.02,
      );
      expect(kp.cutMusic, isFalse);
      expect(kp.cutKicks, isTrue);
      expect(
        ks.hits.where((h) => h.t >= kp.start + 0.002 && h.t < kp.end - 0.002),
        isEmpty,
      );
      // The gap before drop 2: none removes it, silence brings it back even
      // with Pauses off.
      final drop2 = base.blockOn.indexOf(true, dropEnd + 1);
      bool gapAt(ZaagPlan p) => p.pauses.any(
        (x) => (x.end - starts[drop2]).abs() < 1e-6 && x.cutMusic,
      );
      expect(gapAt(base), isTrue);
      expect(gapAt(with1(drop2 - 1, PartStop.none)), isFalse);
      final off = ZaagOptions(pauses: Pauses.off);
      expect(gapAt(planKicks(a, 1, off)), isFalse);
      expect(gapAt(with1(drop2 - 1, PartStop.silence, off)), isTrue);
    });

    test('kickSemis: the user shift is never folded', () {
      for (var kp = 0; kp < 12; kp++) {
        for (var note = 0; note < 12; note++) {
          final h0 = KickHit(0, 1, 1, 0);
          final s0 = kickSemis(kickPc: kp, notePc: note, pitchShift: 0, h: h0);
          final s1 = kickSemis(
            kickPc: kp,
            notePc: note,
            pitchShift: 0,
            h: h0.withShift(1),
          );
          final sm = kickSemis(
            kickPc: kp,
            notePc: note,
            pitchShift: 0,
            h: h0.withShift(-1),
          );
          expect(s1 - s0, closeTo(1, 1e-9));
          expect(s0 - sm, closeTo(1, 1e-9));
        }
      }
      final h = KickHit(0, 1, 1, 0).withShift(2);
      expect(kickSemis(kickPc: null, notePc: 0, pitchShift: 0.5, h: h), 2.5);
    });
  });

  group('editor controller', () {
    late Directory tmp;
    late ZaagService z;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('zaag_editor');
      z = ZaagService.instance
        ..settingsPath = '${tmp.path}/zaag.json'
        ..libraryDir = '${tmp.path}/library'
        ..builtInDir = '${tmp.path}/builtin';
      z.options = ZaagOptions();
      z.edits = null;
      z.result = ZaagResult(
        output: '${tmp.path}\\out.mp3',
        songBpm: 150,
        kickBpm: 150,
        speed: 1,
        kicksPerBeat: 1,
        key: 'Am',
        kickName: 'Kick 01',
        kickSemitones: 0,
        sections: 2,
        drops: 2,
        seconds: 1,
        stats: const RenderStats(0, 0, 0, 0, 0),
        input: '${tmp.path}\\song.mp3',
        analysis: a.toJson(),
        options: z.options.toJson(),
        envelope: List.filled(100, -20.0),
      );
    });
    tearDown(() {
      z.result = null;
      z.edits = null;
      tmp.deleteSync(recursive: true);
    });

    test('split a drop, auto-complete, undo and redo', () {
      final c = ZaagEditorController(z);
      expect(c.ready, isTrue);
      expect(c.unheard, 0);
      final drop = c.parts.firstWhere((p) => p.kicks);
      c.selectPartAt(drop.from + 1);
      expect(c.selection, (drop.from, drop.to));
      expect(c.selectionTitle, 'Drop 1');
      final before = [...c.plan.blockOn];
      c.selectRange(drop.from + 2, drop.from + 3);
      c.setKicks(false);
      expect(c.plan.blockOn[drop.from + 2], isFalse);
      expect(c.plan.blockOn[drop.from + 3], isFalse);
      for (var i = 0; i < before.length; i++) {
        if (i != drop.from + 2 && i != drop.from + 3) {
          expect(c.plan.blockOn[i], before[i], reason: 'block $i moved');
        }
      }
      expect(c.unheard, 2);
      expect(
        [for (final p in c.parts) p.label].where((l) => l.startsWith('Drop')),
        hasLength(greaterThanOrEqualTo(3)),
      );
      // Auto-complete keeps the pins.
      c.autoComplete();
      expect(c.plan.blockOn[drop.from + 2], isFalse);
      expect(c.plan.blockOn[drop.from + 3], isFalse);
      c.autoComplete();
      expect(c.flash, isEmpty);
      expect(c.pendingAuto, 0);
      // Pitch, stops, undo/redo.
      c.clearSelection();
      c.nudgePitch(1);
      expect(c.shownPitch, 1);
      for (var i = 0; i < 20; i++) {
        c.nudgePitch(1);
      }
      expect(c.edits.pitch, 12);
      final json = jsonEncode(c.edits.toJson());
      c.undo();
      expect(c.edits.pitch, 11);
      c.redo();
      expect(jsonEncode(c.edits.toJson()), json);
      c.resetAll();
      expect(c.edits.isEmpty, isTrue);
      c.undo();
      expect(jsonEncode(c.edits.toJson()), json);
      expect(z.edits, same(c.edits));
      c.dispose();
    });

    test('longer / shorter parts; style change re-arranges', () {
      final c = ZaagEditorController(z);
      final drop = c.parts.firstWhere((p) => p.kicks);
      c.selectPartAt(drop.from);
      final len = drop.to - drop.from;
      c.resize(2);
      expect(c.selectedPart?.to, drop.to + 2);
      expect(c.plan.blockOn[drop.to], isTrue);
      c.resize(-2);
      c.resize(-2);
      expect(c.selectedPart!.to - c.selectedPart!.from, len - 2);
      // Style change: the frozen arrangement goes, the pins stay.
      final pinned = [
        for (final e in c.edits.parts.entries)
          if (e.value.kicks != null) e.key,
      ];
      z.options.structure = Structure.tight;
      z.notifyListeners();
      expect(c.edits.arrangement, isNull);
      for (final i in pinned) {
        expect(c.plan.blockOn[i], c.edits.parts[i]!.kicks);
      }
      expect(c.status, contains('Style changed'));
      // A tempo change can't be previewed.
      z.options.targetBpm = 180;
      z.notifyListeners();
      expect(c.tempoStale, isTrue);
      c.dispose();
    });

    test('the sound of a drop: on all its blocks, undo, unheard', () {
      final c = ZaagEditorController(z);
      final drops = c.parts.where((p) => p.kicks).toList();
      expect(drops.length, greaterThanOrEqualTo(2));
      final d1 = drops[0], d2 = drops[1];
      expect(c.styleOfPart(d1), 'Custom'); // the options name no style
      c.selectPartAt(d1.from);
      expect(c.selectionHasKicks, isTrue);
      final before = jsonEncode(c.edits.toJson());
      c.setPartStyle('Terror');
      for (var i = d1.from; i < d1.to; i++) {
        expect(c.edits.parts[i]?.style, 'Terror', reason: 'block $i');
        expect(c.edits.parts[i]?.kicks, isNull, reason: 'no pins');
      }
      expect(
        c.edits.parts.keys.every((i) => i >= d1.from && i < d1.to),
        isTrue,
      );
      expect(c.unheard, d1.to - d1.from);
      expect(c.styleOfPart(d1), 'Terror');
      expect(c.styleOfPart(d2), 'Custom');
      expect(c.shownRun.style, 'Terror');
      // A name that is not a style is refused.
      c.setPartStyle('Switch-up');
      expect(c.shownRun.style, 'Terror');

      c.setPartPattern(KickPattern.gallop);
      c.setPartFills(Fills.off);
      c.setPartGroove(Groove.syncopated);
      c.setPartPerc(Percussion.full);
      expect(c.shownRun.perc, Percussion.full);
      for (var i = 0; i < 20; i++) {
        c.nudgePartKickDb(1);
      }
      expect(c.shownRun.kickDb, 6);
      expect(runEdit(c.edits, d1.from, d1.to).toJson(), {
        'st': 'Terror',
        'pt': 'gallop',
        'f': 'off',
        'g': 'syncopated',
        'db': 6,
        'pc': 'full',
      });
      c.resetPartSound();
      expect(c.edits.isEmpty, isTrue);
      expect(c.unheard, 0);
      c.undo();
      expect(c.shownRun.kickDb, 6);
      expect(c.shownRun.perc, Percussion.full);
      // 6 level steps, percussion, groove, fills, pattern and the style:
      // no-ops were never recorded.
      for (var i = 0; i < 11; i++) {
        c.undo();
      }
      expect(c.canUndo, isFalse);
      expect(jsonEncode(c.edits.toJson()), before);

      // A selection across two drops changes both; each keeps its own
      // level.
      c.selectRange(d1.from, d2.from);
      c.setPartStyle('Hard');
      expect(c.styleOfPart(c.partAt(d1.from)!), 'Hard');
      expect(c.styleOfPart(c.partAt(d2.from)!), 'Hard');
      c.dispose();
    });

    test('the style mix names each drop\'s style', () {
      z.styleMix
        ..clear()
        ..add('Hard');
      addTearDown(z.styleMix.clear);
      z.options.style = 'Terror';
      final c = ZaagEditorController(z);
      final drops = c.parts.where((p) => p.kicks).toList();
      expect(c.styleOfPart(drops[0]), 'Terror');
      expect(c.styleOfPart(drops[1]), 'Hard');
      expect(c.styleOfPart(c.parts.first), '');
      c.dispose();
    });

    test('the build into a drop', () {
      final c = ZaagEditorController(z);
      final drops = c.parts.where((p) => p.kicks).toList();
      final d1 = drops[0], d2 = drops[1];
      // The intro is no drop.
      c.selectPartAt(0);
      expect(c.selectionIsDrop, isFalse);
      c.setBuild(BuildStyle.long);
      expect(c.edits.isEmpty, isTrue);
      // Drop 1: no dive (it comes out of the intro).
      c.selectPartAt(d1.from);
      expect(c.selectionIsDrop, isTrue);
      expect(c.selectionIsFirstDrop, isTrue);
      c.setBuild(BuildStyle.dive);
      expect(c.edits.isEmpty, isTrue);
      c.setBuild(BuildStyle.short);
      expect(c.shownBuild, BuildStyle.short);
      // Drop 2 can dive.
      c.selectPartAt(d2.from);
      expect(c.selectionIsFirstDrop, isFalse);
      expect(c.shownBuild, BuildStyle.auto);
      c.setBuild(BuildStyle.dive);
      for (var i = d2.from; i < d2.to; i++) {
        expect(c.edits.parts[i]!.toJson(), {'b': 'dive'});
      }
      expect(c.edits.parts[d1.from]!.toJson(), {'b': 'short'});
      c.undo();
      expect(c.shownBuild, BuildStyle.auto);
      c.redo();
      expect(c.shownBuild, BuildStyle.dive);
      // The planner names the build it picked for this drop.
      expect(c.autoBuild, isNotNull);
      expect(c.autoBuild, isNot(BuildStyle.auto));
      c.dispose();
    });

    test('the planner\'s build shows with drop stops off and a drop '
        'without a build', () {
      z.options.dropStops = false;
      final c = ZaagEditorController(z);
      final drops = c.parts.where((p) => p.kicks).toList();
      expect(drops.length, 2);
      c.selectPartAt(drops[0].from);
      c.setBuild(BuildStyle.none);
      expect(c.plan.dropTimes, isEmpty);
      expect(c.plan.builds.length, c.plan.buildKinds.length - 1);
      expect(c.autoBuild, BuildStyle.none);
      c.selectPartAt(drops[1].from);
      expect(c.autoBuild, isNotNull);
      expect(c.autoBuild, isNot(BuildStyle.none));
      c.dispose();
    });

    test('a new idea for a drop', () {
      final c = ZaagEditorController(z);
      final d1 = c.parts.firstWhere((p) => p.kicks);
      c.selectPartAt(d1.from);
      final flashes = c.flashId;
      c.rerollSelection();
      final r1 = c.shownRun.reroll;
      expect(r1, greaterThan(0));
      for (var i = d1.from; i < d1.to; i++) {
        expect(c.edits.parts[i]!.reroll, r1, reason: 'block $i');
      }
      expect(
        c.edits.parts.keys.every((i) => i >= d1.from && i < d1.to),
        isTrue,
      );
      expect(c.flashId, flashes + 1);
      expect(c.flash, {for (var i = d1.from; i < d1.to; i++) i});
      expect(c.status, 'Drop 1: new riffs and fills. Press Save song to hear them.');
      expect(c.unheard, d1.to - d1.from);
      c.rerollSelection();
      expect(c.shownRun.reroll, greaterThan(r1));
      c.undo();
      expect(c.shownRun.reroll, r1);
      c.resetReroll();
      expect(c.edits.isEmpty, isTrue);
      // Breaks have no riffs.
      c.selectPartAt(0);
      c.rerollSelection();
      expect(c.edits.isEmpty, isTrue);
      c.dispose();
    });

    test('a drop that grows or splits keeps its sound', () {
      final c = ZaagEditorController(z);
      final d1 = c.parts.firstWhere((p) => p.kicks);
      c.selectPartAt(d1.from);
      c.setPartStyle('Terror');
      c.nudgePartKickDb(2);
      // 8 bars longer: the new blocks play the same sound.
      c.resize(2);
      final grown = c.selectedPart!;
      expect(grown.to, d1.to + 2);
      for (var i = grown.from; i < grown.to; i++) {
        expect(c.edits.parts[i]?.style, 'Terror', reason: 'block $i');
        expect(c.edits.parts[i]?.kickDb, 2, reason: 'block $i');
      }
      // Shorter again: the blocks that left carry no sound.
      c.resize(-2);
      for (var i = d1.to; i < d1.to + 2; i++) {
        expect(c.edits.parts[i]?.style, isNull, reason: 'block $i');
      }
      // A break in the middle: both halves keep the sound.
      c.selectRange(d1.from + 2, d1.from + 3);
      c.setKicks(false);
      expect(c.edits.parts[d1.from + 2]?.style, isNull);
      expect(c.edits.parts[d1.from]?.style, 'Terror');
      expect(c.edits.parts[d1.to - 1]?.style, 'Terror');
      c.dispose();
    });
  });
}
