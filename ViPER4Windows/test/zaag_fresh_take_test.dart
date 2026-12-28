// Zaagify! and Zaagify again! make a new edit from scratch every time; the
// small button next to them keeps what was changed in the editor. Changes
// left out are kept as a version, and a job that is cancelled or fails
// gives them back. Files only in temp; never the real settings.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart' show KickHold;
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_versions.dart';

import 'zaag_flavor_ui_test.dart' show made;
import 'zaag_plan_checks.dart' show zaagTempDir;
import 'zaag_test.dart' show synthSong;

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';
final _noFfmpeg = File(_ffmpeg).existsSync()
    ? null
    : 'needs the installed ffmpeg';

ZaagEdits _changed(ZaagResult r, int pitch) => ZaagEdits.empty(
  r.input,
  blockStarts(Analysis.fromJson(r.analysis!)).length,
).withPitch(pitch);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final z = ZaagService.instance;
  late Directory dir;
  final before = (
    z.settingsPath,
    z.libraryDir,
    z.builtInDir,
    z.ffmpegPath,
    z.editorLive,
  );

  setUp(() {
    dir = zaagTempDir('zaag_fresh_');
    Directory('${dir.path}/library').createSync();
    z
      ..settingsPath = '${dir.path}/zaag.json'
      ..libraryDir = '${dir.path}/library'
      ..builtInDir = '${dir.path}/builtin'
      ..load(force: true)
      ..ffmpegPath = _ffmpeg
      ..editorLive = false
      ..kickChoice = 'auto'
      ..styleMix = []
      ..picked = null
      ..secondPicked = null
      ..input = null
      ..result = null
      ..edits = null
      ..freshNote = null
      ..error = null;
  });
  tearDown(() {
    z
      ..result = null
      ..edits = null
      ..freshNote = null
      ..picked = null
      ..input = null
      ..error = null
      ..settingsPath = before.$1
      ..libraryDir = before.$2
      ..builtInDir = before.$3
      ..ffmpegPath = before.$4
      ..editorLive = before.$5;
  });

  test(
    'every press starts from scratch; the small button keeps the changes',
    () async {
      const sr = 44100;
      final song = '${dir.path}\\song.wav';
      final x = synthSong(
        bpm: 128,
        offset: 0.3,
        sr: sr,
        seconds: 40,
        chords: const [(9, true), (2, true), (4, false), (9, true)],
      );
      await encodeFile(
        _ffmpeg,
        Float32List.fromList([
          for (final v in x) ...[v, v],
        ]),
        sr,
        song,
      );
      final kick = Float32List(sr ~/ 2 * 2);
      for (var i = 0; i < sr ~/ 2; i++) {
        final v = math.exp(-i / sr * 6) * math.sin(2 * math.pi * 82.4 * i / sr);
        kick[2 * i] = kick[2 * i + 1] = v;
      }
      await encodeFile(
        _ffmpeg,
        kick,
        sr,
        '${dir.path}\\library\\Zaag Kick 1 E 200.wav',
      );
      z
        ..scanKicks()
        ..pickSong(song);
      await z.zaagifyPicked();
      expect(z.error, isNull);
      final first = z.result!;
      expect(z.pickedIsMade, isTrue);
      expect(z.hasEdits.value, isFalse);
      expect(z.freshNote, isNull);

      // Cancelled: the edit and its changes are as they were.
      final mine = _changed(first, 2).withKicks(
        const KickEdits().put(
          const KickEdit(
            33,
            mark: KickMark.keep,
            snap: KickSnap(hold: KickHold(2)),
          ),
        ),
      );
      z.edits = mine;
      expect(z.hasEdits.value, isTrue);
      Future<void>? cancelled;
      void stop() {
        if (z.busy && z.step == 'Reading the song') cancelled ??= z.cancel();
      }

      z.addListener(stop);
      await z.zaagifyPicked();
      z.removeListener(stop);
      await cancelled;
      expect(z.step, 'Cancelled');
      expect(z.result, same(first));
      expect(z.edits, same(mine));
      expect(z.versions.of(mine), isEmpty);

      // Failed: the same.
      z.ffmpegPath = '${dir.path}\\none.exe';
      await z.zaagifyPicked();
      z.ffmpegPath = _ffmpeg;
      expect(z.error, isNotNull);
      expect(z.result, same(first));
      expect(z.edits, same(mine));
      expect(z.hasEdits.value, isTrue);

      // From scratch: a new take in a new file, nothing of the changes.
      await z.zaagifyPicked();
      expect(z.error, isNull);
      final second = z.result!;
      expect(second.take, isNot(first.take));
      expect(second.output, isNot(first.output));
      expect(File(first.output).existsSync(), isTrue);
      expect(second.editsJson, isNull);
      expect(z.edits, isNull);
      expect(z.hasEdits.value, isFalse);
      // They wait under Versions, and the editor says so.
      final kept = z.versions.of(mine).single;
      expect(kept.edits['pitch'], 2);
      // (With what is to be known of their kicks: of the edit before.)
      expect(kept.kicks!.banks, {0: first.bankNames.first});
      expect(kept.kicks!.long.keys, [tickOf(33)]);
      expect(z.freshNote, contains('Versions'));

      // The small button: a new take too, with them.
      z.edits = mine;
      await z.zaagifyWithChanges();
      expect(z.error, isNull);
      final third = z.result!;
      expect(third.take, isNot(second.take));
      expect(third.output, isNot(second.output));
      expect(third.editsJson!['pitch'], 2);
      expect(z.edits!.pitch, 2);
      expect(z.freshNote, isNull);

      // Left out again: kept once, not twice.
      await z.zaagifyPicked();
      expect(z.edits, isNull);
      expect(z.versions.of(mine), hasLength(1));

      // Changes that don't fit are left out, but not lost. An ending picked
      // in the editor is that edit's own.
      final short = ZaagEdits.empty(song, mine.blocks + 1).withPitch(3);
      z.edits = short;
      await z.zaagifyWithChanges();
      expect(z.edits, isNull);
      expect(z.editsNote, contains('Versions'));
      expect(z.versions.of(short).single.edits['pitch'], 3);
      z.edits = ZaagEdits.empty(song, mine.blocks).withEnding(Ending.tapeStop);
      final asked = z.options.toJson();
      await z.remake();
      expect(z.error, isNull);
      expect(z.editsNote, isNull);
      expect(z.result!.editsJson!['ending'], 'tapeStop');
      expect(z.result!.options, asked);
      expect(z.options.toJson(), asked);

      // Another song that fails gives this one back, changes and all.
      final last = z.result!, own = z.edits;
      z.pickSong('${dir.path}\\gone.mp3');
      await z.zaagifyPicked();
      expect(z.error, isNotNull);
      expect(z.result, same(last));
      expect(z.edits, same(own));
      expect(z.pickedIsMade, isFalse);
      // So does a second song that can't be used.
      z
        ..pickSong(song)
        ..pickSecond('${dir.path}\\gone.mp3');
      await z.zaagifyPicked();
      expect(z.error, isNotNull);
      expect(z.pickedIsMade, isFalse);
      z.clearSecond();
      expect(z.pickedIsMade, isTrue);
      expect(z.canKeepChanges, isTrue);
    },
    skip: _noFfmpeg,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test('versions kept by the app never push out the user\'s own', () {
    final v = z.versions;
    ZaagEdits e(int p) => ZaagEdits.empty('a.mp3', 8).withPitch(p);
    final mine = v.add(
      e(1),
      DateTime(2026, 1, 1, 19, 5),
      kicks: KeptKicks.none,
    );
    for (var i = 2; i <= 12; i++) {
      v.add(
        e(i),
        DateTime(2026, 1, 1, 20, i),
        kicks: KeptKicks.none,
        auto: true,
      );
    }
    final list = v.of(e(1));
    expect(list, contains(mine));
    expect(list.where((x) => x.auto).map((x) => x.edits['pitch']), [
      12,
      11,
      10,
      9,
      8,
    ]);
    expect(list.first.label, 'Earlier changes (20:12)');
    // As saved.
    z.load(force: true);
    final again = EditVersions(v.path).of(e(1));
    expect(again.map((x) => x.auto), list.map((x) => x.auto));
    final next = v.add(e(3), DateTime(2026), kicks: KeptKicks.none);
    expect(next.name, 'Version 2');
  });

  test('an ending of its own: saved, undone, in the plan only', () {
    final r = made(dir.path, 'Terror', change: (o) => o.ending = Ending.fade);
    z
      ..options = ZaagOptions.fromJson(r.options!)
      ..input = r.input
      ..picked = r.input
      ..result = r;
    final c = ZaagEditorController(z)..load(r);
    addTearDown(c.dispose);
    expect(c.ending, Ending.fade);
    expect(c.unheard, 0);
    c.setEnding(Ending.tapeStop);
    expect(c.ending, Ending.tapeStop);
    expect(c.previewOptions().ending, Ending.tapeStop);
    expect(z.options.ending, Ending.fade);
    expect(z.hasEdits.value, isTrue);
    expect(c.unheard, 1);
    final back = ZaagEdits.fromJson(z.edits!.toJson());
    expect(back.ending, Ending.tapeStop);
    expect(back.withPitch(1).ending, Ending.tapeStop);
    // The settings' own ending again: nothing changed.
    c.setEnding(Ending.fade);
    expect(z.hasEdits.value, isFalse);
    c.undo();
    expect(c.ending, Ending.tapeStop);
    c.resetAll();
    expect(c.ending, Ending.fade);
  });

  for (final width in [560.0, 1240.0]) {
    testWidgets(
      'the small button is there once something changed ($width px)',
      (t) async {
        final r = made(dir.path, 'Terror');
        z
          ..result = r
          ..input = r.input
          ..picked = r.input;
        t.view.physicalSize = Size(width, 5200);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
        );
        await t.pump();
        final small = find.byKey(const ValueKey('zaag-with-changes'));
        expect(find.text('Zaagify again!'), findsOneWidget);
        expect(small, findsNothing);
        // (As the editor does it: without a word to the page.)
        z.edits = _changed(r, 2);
        await t.pump();
        expect(small, findsOneWidget);
        expect(
          t.getSize(small).height,
          lessThan(t.getSize(find.text('Zaagify again!')).height * 2.5),
        );
        expect(t.takeException(), isNull);
        z.edits = _changed(r, 0);
        await t.pump();
        expect(small, findsNothing);
        // A two-song remix can't keep them.
        final now = z.edits = _changed(r, 2);
        z.pickSecond('${dir.path}/B.mp3');
        await t.pump();
        expect(small, findsNothing);
        z.clearSecond();
        await t.pump();
        expect(z.edits, same(now));
        expect(small, findsOneWidget);
        // Another song: its first edit has no changes to keep.
        z.edits = _changed(r, 2);
        z.pickSong('${dir.path}/Other.mp3');
        await t.pump();
        expect(find.text('Zaagify!'), findsOneWidget);
        expect(small, findsNothing);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      },
    );
  }
}
