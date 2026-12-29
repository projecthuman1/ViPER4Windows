// The editor's keyboard: what its keys are, recording to the song and one
// note at a time, takes added, replaced and thrown away, "Re-create", and the
// panel with the computer's keys and the mouse.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_editor.dart';
import 'package:viper4windows/pages/zaag_melody_lane.dart';
import 'package:viper4windows/pages/zaag_piano.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart' show HighTone;
import 'package:viper4windows/services/zaag/zaag_key_bank.dart' show KeyKicks;
import 'package:viper4windows/services/zaag/zaag_melody.dart' show RemixSound;
import 'package:viper4windows/services/zaag/zaag_long_kick.dart' show KickHold;
import 'package:viper4windows/services/zaag/zaag_piano.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_remix_notes.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_versions.dart';

const _bpm = 150.0;
const _beat = 60 / _bpm;

// 16 quiet, 32 loud, 16 quiet, 32 loud, 8 quiet bars (26 blocks), A minor.
Analysis _song() {
  final barDb = [
    ...List.filled(16, -30.0),
    ...List.filled(32, -12.0),
    ...List.filled(16, -26.0),
    ...List.filled(32, -12.0),
    ...List.filled(8, -28.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * _beat];
  return Analysis(
    bpm: _bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    duration: beats.last,
  );
}

ZaagResult _result(String dir, {bool old = false}) => ZaagResult(
  output: '$dir/Song (Zaag Edit).mp3',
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
  input: '$dir/Song.mp3',
  analysis: _song().toJson(),
  options: ZaagOptions().toJson(),
  envelope: List.filled(400, -20.0),
  // (What the melody plays with; an edit from before has none.)
  melodyBase: old
      ? null
      : {'rms': 0.1, 'cents': 0.0, 'gain': 1.0, 'beat': _beat},
);

/// A player that stands where the test puts it.
class _Player extends ZaagPlayer {
  double at = 0;
  bool _on = false;
  final calls = <String>[];

  @override
  bool get ready => true;
  @override
  bool get loading => false;
  @override
  bool get playing => _on;
  @override
  double get position => at;
  @override
  double get heardPosition => at;
  @override
  double get duration => 1000;
  @override
  (double, double)? get loop => null;
  @override
  Future<void> load(
    String ffmpeg,
    String file, {
    bool keepPrevious = false,
  }) async {}
  @override
  Future<void> play({double? from}) async {
    at = from ?? at;
    _on = true;
    calls.add('play ${at.toStringAsFixed(2)}');
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    _on = false;
    calls.add('pause');
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    _on = false;
    notifyListeners();
  }

  @override
  Future<void> seek(double seconds) async => at = seconds;
  @override
  Future<void> playHit(Float32List pcm) async {}
  @override
  Future<void> stopHit() async {}
}

/// Keys that make no sound, but say where the song is.
class _Sound extends PianoSound {
  _Sound(this.player);
  final _Player player;
  final log = <String>[];
  (TakeKind, HighTone, RemixSound?)? asked;
  List<int> midis = const [];

  @override
  void prepare({
    required TakeKind kind,
    required List<int> midis,
    required double at,
    required HighTone high,
    RemixSound? sound,
  }) {
    asked = (kind, high, sound);
    this.midis = midis;
  }

  @override
  bool ready(int midi) => true;
  @override
  double get progress => 1;
  @override
  Future<double?> down(int midi) async {
    log.add('+$midi');
    return player.playing ? player.at : null;
  }

  @override
  Future<void> up(int midi) async => log.add('-$midi');
  @override
  Future<void> silence() async => log.add('off');
}

void main() {
  late Directory tmp;
  late ZaagService z;
  late _Player player;
  late _Sound sound;

  setUp(() {
    // Never the real settings.
    tmp = Directory.systemTemp.createTempSync('zaag_piano');
    z = ZaagService.instance
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin';
    z.options = ZaagOptions();
    z.styleMix = [];
    z.edits = null;
    z.editsNote = null;
    z.error = null;
    z.editorCollapsed = false;
    z.editorEasy = false;
    z.editorPiano = PianoPrefs();
    z.result = _result(tmp.path);
    player = _Player();
    sound = _Sound(player);
  });
  tearDown(() {
    z.beforeJob = null;
    z.result = null;
    z.edits = null;
    z.editorPiano = PianoPrefs();
    tmp.deleteSync(recursive: true);
  });

  group('keys', () {
    const am = SongKey(9, true, 0.8);
    test('that fit are the song\'s own notes, home marked', () {
      final kicks = pianoKeys(kind: TakeKind.kicks, fit: true, key: am);
      expect(kicks.first.song, isTrue);
      expect(kicks.first.key, PhysicalKeyboardKey.keyA);
      expect(
        kicks.skip(1).map((k) => k.name),
        everyElement(isIn(['A', 'B', 'C', 'D', 'E', 'F', 'G'])),
      );
      expect(kicks.where((k) => k.home), isNotEmpty);
      expect(kicks.any((k) => k.black), isFalse);
      final tune = pianoKeys(kind: TakeKind.melody, fit: true, key: am);
      expect(tune.length, greaterThanOrEqualTo(14));
      expect(tune.map((k) => k.midi).toSet().length, tune.length);
      expect(tune.map((k) => k.key).whereType<Object>().toSet().length, 15);
    });

    test('all notes: every letter once, black ones between', () {
      for (final kind in TakeKind.values) {
        final keys = pianoKeys(kind: kind, fit: false, key: am);
        expect(keys.any((k) => k.black), isTrue);
        final letters = [
          for (final k in keys)
            if (k.key != null) k.key,
        ];
        expect(letters.toSet().length, letters.length);
        expect(kPianoLetters.containsAll(letters), isTrue);
      }
    });

    test('are where they are drawn', () {
      final keys = pianoKeys(kind: TakeKind.melody, fit: false, key: am);
      const size = Size(700, 100);
      final r = keyRects(keys, size);
      expect(r.last.right, closeTo(700, 2));
      for (var i = 0; i < keys.length; i++) {
        final at = keys[i].black
            ? r[i].center
            : Offset(r[i].center.dx, size.height - 5);
        expect(keyAt(keys, size, at), same(keys[i]));
      }
      expect(keyAt(keys, size, const Offset(-20, 5)), isNull);
      expect(keyAt(keys, Size.zero, Offset.zero), isNull);
    });

    test('what is picked is kept', () {
      final p = PianoPrefs(
        open: true,
        kind: TakeKind.melody,
        fit: false,
        steps: true,
        replace: true,
        high: HighTone.values.last,
        sound: RemixSound.values.last,
        octave: -1,
        late: 90,
        step: 0.5,
        how: RecreateHow.free,
        tidy: TakeTidy.gentle,
      );
      final q = PianoPrefs.fromJson(jsonDecode(jsonEncode(p.toJson())));
      expect(q.toJson(), p.toJson());
      // Rubbish in the file: the defaults.
      expect(PianoPrefs.fromJson('x').toJson(), PianoPrefs().toJson());
      expect(
        PianoPrefs.fromJson({'kind': 4, 'octave': 99, 'step': 'a'}).octave,
        inInclusiveRange(-1, 1),
      );
    });
  });

  group('recording', () {
    late ZaagEditorController c;
    late ZaagPiano p;
    late List<String> said;
    late List<bool> quiet;

    ZaagPiano make() {
      z.editorPiano = PianoPrefs(open: true);
      c = ZaagEditorController(z);
      said = [];
      quiet = [];
      return p = ZaagPiano(
        c: c,
        player: player,
        sound: sound,
        prefs: z.editorPiano,
        ensureAudio: () async => true,
        onSay: said.add,
        quietKicks: quiet.add,
      )..refresh(0);
    }

    tearDown(() {
      p.dispose();
      c.dispose();
    });

    Future<void> wait([int ms = 40]) =>
        Future<void>.delayed(Duration(milliseconds: ms));

    // Plays the keys of [notes] (beats into the song, beats long).
    Future<void> play(List<(double, double)> notes, {int key = 0}) async {
      for (final (at, len) in notes) {
        player.at = at * _beat;
        final k = p.keys[key];
        p.press('x', k);
        await wait((len * _beat * 1000).round());
        p.release('x');
      }
    }

    Future<void> begin(double beat) async {
      await p.record(beat * _beat);
      expect(p.state, PianoState.count);
      player.at = beat * _beat + 0.001;
      await wait();
      expect(p.state, PianoState.recording);
    }

    test('along with the song: taps are short, a held one is long', () async {
      make();
      await begin(64);
      // One bar earlier, and without its own kicks.
      expect(player.calls.first, 'play ${(60 * _beat).toStringAsFixed(2)}');
      expect(quiet, [true]);
      await play([(64.03, 0.1), (65.02, 0.1), (66, 1.0)]);
      await p.stop();
      expect(quiet, [true, false]);
      final t = c.takes.single;
      expect(t.notes.length, 3);
      expect(t.notes[0].pos, closeTo(64.03, 0.05));
      final beatSec = c.a.beatSec;
      expect(heldLong(t.notes[0].beats, beatSec), isFalse);
      expect(heldLong(t.notes[2].beats, beatSec), isTrue);
      // On the beat in the edit, and nothing else in that bar.
      final bar = [
        for (final h in c.plan.hits)
          if (h.t >= 64 * _beat - 0.02 && h.t < 68 * _beat - 0.02) h,
      ];
      expect(bar.length, 3);
      expect(bar[0].t, closeTo(64 * _beat, 0.02));
      expect(bar[2].t, closeTo(66 * _beat, 0.02));
      expect(player.playing, isFalse);
      expect(said, isEmpty);
    });

    test('a note a hair before the first beat is the first note', () async {
      make();
      await p.record(64 * _beat);
      player.at = 63.9 * _beat;
      p.press('x', p.keys[0]);
      await wait(20);
      p.release('x');
      player.at = 63 * _beat; // (far too early: not in it)
      p.press('x', p.keys[0]);
      p.release('x');
      player.at = 64.1 * _beat;
      await wait();
      await p.stop();
      expect(c.takes.single.notes.length, 1);
      expect(c.takes.single.notes.single.pos, closeTo(63.9, 0.05));
    });

    test('many recordings, or the last one replaced; Undo', () async {
      make();
      await begin(64);
      await play([(64, 0.1)]);
      await p.stop();
      await begin(68);
      await play([(68, 0.1), (69, 0.1)]);
      await p.stop();
      expect(c.takes.map((t) => t.notes.length), [1, 2]);
      p.set((x) => x.replace = true);
      await begin(68);
      await play([(70, 0.1), (70.5, 0.1), (71, 0.1)]);
      await p.stop();
      expect(c.takes.map((t) => t.notes.length), [1, 3]);
      c.undo();
      expect(c.takes.map((t) => t.notes.length), [1, 2]);
      c.redo();
      expect(c.takes.map((t) => t.notes.length), [1, 3]);
    });

    test('recording over: only what was recorded in the same bars', () async {
      make();
      p.set((x) => x.replace = true);
      await begin(64);
      await play([(64, 0.1)]);
      await p.stop();
      await begin(200);
      await play([(200, 0.1), (201, 0.1)]);
      await p.stop();
      expect(c.takes.map((t) => t.notes.length), [1, 2]);
      expect(quiet, [true, false, true, false]);
      await begin(200);
      await play([(202, 0.1)]);
      await p.stop();
      expect(c.takes.map((t) => t.notes.first.pos.round()), [64, 202]);
      expect(c.status, contains('over take 2'));
    });

    // (The kick edit's hold at the one note of a take.)
    KickHold? landed(double pos, double beats, {TakeTidy? tidy}) {
      final t = c.addTake(TakeKind.kicks, [
        TakeNote(pos, beats, kSongNote),
      ], tidy: tidy ?? TakeTidy.tight)!;
      final hold = c.edits.kicks.hits.values
          .singleWhere((x) => x.take == t.id)
          .snap!
          .hold;
      c.undo();
      return hold;
    }

    test('what showed as long is long, what showed as a tap is short', () {
      make();
      for (final tidy in TakeTidy.values) {
        for (var i = 0; i < 25; i++) {
          final pos = 66 + 0.04 * i;
          for (final b in [0.56, 0.6, 0.7, 1.1]) {
            final h = landed(pos, b, tidy: tidy);
            expect(h, isNotNull, reason: '$pos $b $tidy');
            expect(h!.beats, greaterThanOrEqualTo(kShortestLong));
          }
          for (final b in [0.05, 0.3, 0.49]) {
            expect(landed(pos, b, tidy: tidy), isNull, reason: '$pos $b $tidy');
          }
        }
      }
    });

    test('one at a time: fast fingers, chords, and long at any step', () async {
      make();
      p.set((x) => x.steps = true);
      await p.record(64 * _beat);
      p.press('a', p.keys[1]);
      await wait(30);
      p.press('b', p.keys[2]); // before the first is up
      await wait(15);
      p.release('a');
      p.release('b');
      p.press('a', p.keys[3]);
      p.release('a');
      await p.stop();
      final step = p.prefs.step;
      expect(c.takes.single.notes.map((n) => n.pos), [
        for (var i = 0; i < 3; i++) closeTo(64 + i * step, 1e-6),
      ]);
      for (final s in [0.25, 0.5, 1.0, 2.0]) {
        p.set((x) => x.step = s);
        await p.record(80 * _beat);
        p.press('a', p.keys[1]);
        await wait((0.65 * _beat * 1000).round());
        p.release('a');
        await p.stop();
        final n = c.takes.last.notes.single;
        expect(n.beats, greaterThanOrEqualTo(kShortestLong), reason: '$s');
        expect(
          c.edits.kicks.hits.values
              .singleWhere((x) => x.take == c.takes.last.id)
              .snap!
              .hold,
          isNotNull,
        );
        c.undo();
      }
      // A melody: together a chord, one after the other a tune.
      p
        ..setKind(TakeKind.melody)
        ..set((x) => x.step = 1);
      await p.record(80 * _beat);
      p.press('a', p.keys[1]);
      p.press('b', p.keys[3]);
      await wait(20);
      p.release('a');
      p.release('b');
      p.press('a', p.keys[2]);
      await wait(90);
      p.press('b', p.keys[4]);
      p.release('a');
      p.release('b');
      await p.stop();
      expect(c.takes.last.notes.map((n) => n.pos.round()), [80, 80, 81, 82]);
    });

    test('one at a time ends where the picked part does', () async {
      make();
      c.selectPartAt(4);
      final end = kickPosOf(c.a, c.blockEnd(c.selection!.$2 - 1));
      p.set(
        (x) => x
          ..steps = true
          ..step = 2,
      );
      await p.record(0);
      var n = 0;
      while (p.state == PianoState.steps && n < 500) {
        p.press('x', p.keys[1]);
        p.release('x');
        n++;
      }
      expect(c.takes.single.notes.length, n);
      expect(c.takes.single.notes.last.pos, closeTo(end - 2, 0.01));
      expect(said.last, contains('$n kicks are in'));
    });

    test('paused in the count: the recording ends', () async {
      make();
      await p.record(64 * _beat);
      expect(p.state, PianoState.count);
      player.at = 62 * _beat;
      await player.pause();
      await wait();
      expect(p.state, PianoState.idle);
      expect(c.takes, isEmpty);
    });

    test('cut short (a job, another page): what was played is kept', () async {
      make();
      await begin(64);
      player.at = 64 * _beat;
      p.press('x', p.keys[1]);
      final keep = p.leave();
      expect(p.state, PianoState.idle);
      expect(c.takes, isEmpty);
      keep!();
      expect(c.takes.single.notes.length, 1);
      expect(quiet.last, isFalse);
      expect(p.leave(), isNull);
    });

    test('bars given back stay Zaagify\'s when another take comes', () async {
      make();
      double count(int bar) => c.plan.hits
          .where((h) => (kickPosOf(c.a, h.t) / 4 + 0.01).floor() == bar)
          .length
          .toDouble();
      final own = count(17);
      c.addTake(TakeKind.kicks, [
        for (var b = 16; b < 24; b++) TakeNote(4.0 * b, 0.1, kSongNote),
      ]);
      expect(count(17), 1);
      c.selectRange(4, 4);
      c.clearKickEdits();
      expect(count(17), own);
      expect(c.takes.single.notes.length, 4);
      c.clearSelection();
      c.addTake(TakeKind.kicks, const [TakeNote(132, 0.1, kSongNote)]);
      expect(count(17), own);
      expect(count(21), 1);
      final again = Take.fromJson(
        jsonDecode(jsonEncode(c.takes.first.toJson())),
      )!;
      expect(again.out, c.takes.first.out);
      expect(again.out, isNotEmpty);
    });

    test('a take that gets its bars for itself: re-created notes go', () async {
      make();
      c.addTake(TakeKind.melody, const [
        TakeNote(72, 1, 69),
        TakeNote(74, 1, 72),
      ], alone: false);
      final id = c.takes.single.id;
      final own = c.edits.melody.added.length;
      final hand = c.addNote(76.5 * _beat, 72);
      expect(hand, isNotNull);
      final e = c.edits;
      c.goTo(
        e.withMelody(
          e.melody.copyWith(
            added: [
              ...e.melody.added,
              AddedNote(900, 73 * _beat, 0.2, 74, take: kRecreated),
              AddedNote(901, 160 * _beat, 0.2, 74, take: kRecreated),
            ],
          ),
        ),
        'a test',
      );
      c.changeTake(id, (t) => t.copyWith(alone: true));
      final left = c.edits.melody.added;
      expect(left.where((n) => n.take == id).length, own);
      expect(left.where((n) => n.take == kRecreated).length, 1);
      expect(left.where((n) => n.take == 0).length, 1);
    });

    test('a key sounds like the kick it records', () async {
      for (final style in ['Uptempo', 'Hardtekk', 'Latin Growl', 'High zaag']) {
        z.result = null;
        z.applyPreset(zaagPresets.firstWhere((p) => p.name == style));
        z.result = _result(tmp.path);
        z.edits = null;
        make();
        for (final pos in [2.0, 58.0, 66.0, 101.0, 126.0, 200.0]) {
          final t = c.addTake(TakeKind.kicks, [
            TakeNote(pos, 0.1, kSongNote),
          ], tidy: TakeTidy.off)!;
          final snap = c.edits.kicks.hits.values
              .singleWhere((x) => x.take == t.id)
              .snap!;
          c.undo();
          final k = KeyKicks.at(c, kickTimeOf(c.a, pos));
          final why = '$style $pos';
          expect(k.like.bank, snap.bank, reason: why);
          expect(k.like.step, snap.step, reason: why);
          expect(k.like.gain, closeTo(snap.gain, 1e-9), reason: why);
          expect(k.like.duck, closeTo(snap.duck, 1e-9), reason: why);
          expect((k.like.lp, k.like.hp), (snap.lp, snap.hp), reason: why);
        }
        p.dispose();
        c.dispose();
      }
      make();
    });

    test('a reset melody leaves every kick take', () async {
      make();
      for (var i = 0; i < 2; i++) {
        c.addTake(TakeKind.kicks, const [TakeNote(64, 0.1, kSongNote)]);
      }
      c.addTake(TakeKind.melody, const [TakeNote(66, 1, 69)]);
      c.resetMelody();
      expect(c.takes.map((t) => t.kind), [TakeKind.kicks, TakeKind.kicks]);
    });

    test('a drag is one step back, however far it went', () async {
      make();
      c.addTake(TakeKind.melody, const [TakeNote(66, 2, 69)]);
      for (var i = 0; i < 120; i++) {
        c.addTake(TakeKind.kicks, [TakeNote(64 + i % 4, 0.1, kSongNote)]);
      }
      c.selectNotes([c.melody.firstWhere((n) => n.added).key]);
      AddedNote note() => c.edits.melody.added.single;
      final was = note(), before = jsonEncode(c.edits.toJson());
      final from = c.dragStart;
      for (final d in [-0.2, -5.0, -900.0, -0.4]) {
        c.dragFrom(from, () {
          c.moveNotes(d);
          c.nudgeNotes(2);
        });
      }
      expect(note().t, closeTo(was.t - 0.4, 1e-6)); // (past the start, back)
      expect(note().midi, was.midi + 2);
      c.undo();
      expect(jsonEncode(c.edits.toJson()), before);
      final from2 = c.dragStart;
      c.dragFrom(from2, () => c.stretchNotes(-9));
      c.dragFrom(from2, () {});
      expect(note().len, was.len);
      expect(c.dragStart.undo, from2.undo);
    });

    test('nothing played or thrown away: nothing changes', () async {
      make();
      final before = jsonEncode(c.edits.toJson());
      await begin(64);
      await p.stop();
      expect(said, hasLength(1));
      await begin(64);
      await play([(64, 0.1)]);
      await p.stop(keep: false);
      expect(jsonEncode(c.edits.toJson()), before);
      expect(c.canUndo, isFalse);
    });

    test('one note at a time: each after the last one', () async {
      make();
      p.set((x) => x.steps = true);
      await p.record(64 * _beat);
      expect(p.state, PianoState.steps);
      Future<void> tap([int ms = 20]) async {
        p.press('x', p.keys[0]);
        await wait(ms);
        p.release('x');
      }

      await tap();
      p.rest();
      await tap();
      await tap(); // a mistake
      p.back();
      await tap((2 * _beat * 1000).round()); // two beats
      await tap();
      await p.stop();
      final n = c.takes.single.notes;
      expect(n.map((x) => x.pos.toStringAsFixed(2)), [
        '64.00',
        '66.00',
        '67.00',
        '69.00',
      ]);
      expect(n[2].beats, closeTo(2, 0.01));
      expect(heldLong(n[3].beats, c.a.beatSec), isFalse);
      expect(player.calls.where((x) => x.startsWith('play')), isEmpty);
    });

    test('played along without recording: it can be kept', () async {
      make();
      await player.play(from: 64 * _beat);
      p.songStarts();
      await play([(64, 0.05), (65, 0.05)]);
      expect(p.jammed, 0); // (not while it plays)
      await player.pause();
      expect(p.jammed, 2);
      p.setKind(TakeKind.melody); // (kicks stay kicks)
      p.keepJam();
      expect(p.jammed, 0);
      expect(c.takes.single.notes.length, 2);
      expect(c.takes.single.kind, TakeKind.kicks);
    });

    test('a new kick ends the one before; the window goes away', () async {
      make();
      await begin(64);
      player.at = 64 * _beat;
      p.press('a', p.keys[1]);
      await wait(60);
      player.at = 65 * _beat;
      p.press('b', p.keys[2]);
      await wait(60);
      p.letGo();
      expect(p.lit.value.down, isEmpty);
      expect(sound.log.last, 'off');
      await p.stop();
      final n = c.takes.single.notes;
      expect(n.length, 2);
      expect(n[0].beats, lessThan(0.5));
      expect(n.map((x) => x.midi), [p.keys[1].midi, p.keys[2].midi]);
    });

    test('takes go off, on and away, and are saved with the edit', () async {
      make();
      final own = [for (final h in c.plan.hits) h.t];
      await begin(64);
      await play([(64.5, 0.05), (65.75, 0.05)]);
      await p.stop();
      final mine = [for (final h in c.plan.hits) h.t];
      expect(mine, isNot(own));
      final id = c.takes.single.id;
      c.changeTake(id, (t) => t.copyWith(muted: true));
      expect([for (final h in c.plan.hits) h.t], own);
      c.changeTake(id, (t) => t.copyWith(muted: false));
      expect([for (final h in c.plan.hits) h.t], mine);
      final j = jsonDecode(jsonEncode(c.edits.toJson()));
      final back = ZaagEdits.fromJson(j as Map<String, dynamic>);
      expect(jsonEncode(back.toJson()), jsonEncode(c.edits.toJson()));
      expect(back.takes.single.notes.length, 2);
      c.removeTake(id);
      expect([for (final h in c.plan.hits) h.t], own);
      expect(c.takes, isEmpty);
    });

    test('resetting the kicks or the melody takes their takes along', () async {
      make();
      await begin(64);
      await play([(64.5, 0.05), (65.75, 0.05)]);
      await p.stop();
      c.addTake(TakeKind.melody, const [TakeNote(66, 1, 69)]);
      expect(c.takes.length, 2);
      c.resetMelody();
      expect(c.takes.single.kind, TakeKind.kicks);
      c.clearKickEdits(all: true);
      expect(c.takes, isEmpty);
      expect(c.edits.kicks.played, isEmpty);
      c.undo();
      expect(c.takes.length, 1);
      // Only where they are: the picked part.
      c.selectPartAt(4);
      c.clearKickEdits();
      expect(c.takes, isEmpty);
      expect(c.edits.kicks.played, isEmpty);
    });

    for (final how in RecreateHow.values) {
      test('re-create (${how.name}): a part, or every part', () async {
        make();
        await begin(64);
        await play([(64, 0.1), (64.75, 0.1), (65.5, 0.1), (66, 1)]);
        await p.stop();
        String at(int from, int to) => [
          for (final h in c.plan.hits)
            if (h.t > 4 * from * _beat - 0.03 && h.t < 4 * to * _beat - 0.03)
              h.t.toStringAsFixed(3),
        ].join(' ');
        final bars = at(16, 17), drop2 = at(64, 96), drop1 = at(17, 48);
        final part = c.recreate(song: false, fallback: 4, how: how);
        expect(part, isNotNull);
        expect(at(16, 17), bars, reason: 'what was played stays');
        expect(at(17, 48), isNot(drop1));
        expect(at(64, 96), drop2, reason: 'the other drop is left alone');
        c.recreate(song: true, fallback: 0, how: how);
        expect(at(16, 17), bars);
        expect(at(64, 96), isNot(drop2));
        expect(at(64, 96), isNotEmpty);
        c.undo();
        expect(at(64, 96), drop2);
      });
    }

    test('a melody is recorded and re-created', () async {
      make();
      p.setKind(TakeKind.melody);
      expect(sound.asked!.$1, TakeKind.melody);
      await begin(64);
      expect(quiet, isEmpty); // (the kicks stay: it is played over them)
      await play([(64, 0.4), (65, 0.4)], key: 4);
      await play([(66, 0.9)], key: 6);
      await p.stop();
      final t = c.takes.single;
      expect(t.kind, TakeKind.melody);
      expect(c.melody.length, 3);
      expect(c.showMelody, isTrue);
      final played = [for (final n in c.melody) (n.hit.t, n.hit.midi)];
      c.recreate(song: true, fallback: 0, how: RecreateHow.close);
      expect(c.melody.length, greaterThan(20));
      final all = [for (final n in c.melody) (n.hit.t, n.hit.midi)];
      expect(all, containsAll(played));
      c.undo();
      expect(c.melody.length, 3);
    });
  });

  test('an edit from before records kicks, and says why no melody', () {
    z.result = _result(tmp.path, old: true);
    final c = ZaagEditorController(z);
    expect(c.whyNot(TakeKind.kicks), isNull);
    expect(c.whyNot(TakeKind.melody), contains('Save song'));
    expect(c.addTake(TakeKind.melody, const [TakeNote(64, 1, 69)]), isNull);
    c.dispose();
  });

  group('panel', () {
    Future<void> pump(WidgetTester t, {double width = 1500}) async {
      t.view.physicalSize = Size(width, 2600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      // (The editor before took its own with it.)
      sound = _Sound(player);
      await t.pumpWidget(
        FluentApp(
          theme: FluentThemeData.dark(),
          home: ScaffoldPage.scrollable(
            children: [
              ZaagEditor(service: z, player: player, pianoSound: sound),
            ],
          ),
        ),
      );
      await t.pump();
    }

    Future<void> done(WidgetTester t) async {
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 8));
    }

    Finder by(String k) => find.byKey(ValueKey(k));

    /// What opens the keys: a tab in the Studio, a line in the Simple view.
    Finder opener() => by(z.editorEasy ? 'piano-open' : 'zaag-dock-play');

    testWidgets('fits narrow and wide, in every state', (t) async {
      for (final w in [560.0, 900.0, 1500.0]) {
        for (final easy in [true, false]) {
          z.editorEasy = easy;
          z.edits = null;
          z.editorPiano = PianoPrefs();
          await pump(t, width: w);
          expect(opener(), findsOneWidget);
          await t.tap(opener());
          await t.pump();
          expect(by('piano'), findsOneWidget);
          for (final kind in TakeKind.values) {
            await t.tap(by('piano-kind-${kind.name}'));
            await t.pump();
            await t.tap(by('piano-fit'));
            await t.pump();
          }
          await t.tap(by('piano-how-1')); // one note at a time
          await t.pump();
          await t.tap(by('piano-record'));
          await t.pump();
          expect(by('piano-rest'), findsOneWidget);
          await t.tapAt(t.getCenter(by('piano-keys')) + const Offset(0, 40));
          await t.pump();
          await t.tap(by('piano-record'));
          await t.pump();
          expect(by('piano-take-1'), findsOneWidget, reason: '$w $easy');
          await t.tap(by('piano-close'));
          await t.pump();
          expect(opener(), findsOneWidget);
          expect(t.takeException(), isNull, reason: '$w $easy');
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(seconds: 8));
        }
      }
    });

    testWidgets('the computer\'s letters play it, and only while it is open', (
      t,
    ) async {
      await pump(t);
      await t.tapAt(t.getTopLeft(find.byType(ZaagEditor)) + const Offset(8, 8));
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.keyP);
      await t.pump();
      expect(by('piano'), findsOneWidget);
      sound.log.clear();
      await t.sendKeyDownEvent(LogicalKeyboardKey.keyS);
      await t.sendKeyRepeatEvent(LogicalKeyboardKey.keyS);
      await t.sendKeyUpEvent(LogicalKeyboardKey.keyS);
      expect(sound.log.length, 2, reason: '${sound.log}');
      expect(sound.log.first, startsWith('+'));
      // Letters that change things in the edit don't, nor do unused ones.
      final edits = jsonEncode(z.edits?.toJson());
      for (final k in [
        LogicalKeyboardKey.keyN,
        LogicalKeyboardKey.keyK,
        LogicalKeyboardKey.keyR,
        LogicalKeyboardKey.keyG,
      ]) {
        await t.sendKeyEvent(k);
      }
      await t.pump();
      expect(jsonEncode(z.edits?.toJson()), edits);
      // Closed: they play nothing.
      await t.sendKeyEvent(LogicalKeyboardKey.keyP);
      await t.pump();
      expect(by('piano'), findsNothing);
      sound.log.clear();
      await t.sendKeyEvent(LogicalKeyboardKey.keyS);
      expect(sound.log.where((x) => x.startsWith('+')), isEmpty);
      await done(t);
    });

    testWidgets('record, re-create the song and undo it by hand', (t) async {
      await pump(t);
      await t.tap(opener());
      await t.pump();
      final can = t.widget<FilledButton>(by('piano-recreate-song'));
      expect(can.onPressed, isNull); // nothing recorded yet
      await t.tap(by('piano-how-1'));
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.keyM);
      await t.pump();
      for (var i = 0; i < 3; i++) {
        await t.sendKeyDownEvent(LogicalKeyboardKey.keyA);
        await t.sendKeyUpEvent(LogicalKeyboardKey.keyA);
      }
      await t.sendKeyEvent(LogicalKeyboardKey.backspace);
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(z.edits!.takes.single.notes.length, 2);
      final one = jsonEncode(z.edits!.toJson());
      await t.tap(by('piano-recreate-song'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 200));
      expect(jsonEncode(z.edits!.toJson()), isNot(one));
      expect(player.playing, isTrue); // heard right away
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(jsonEncode(z.edits!.toJson()), one);
      await player.pause();
      await done(t);
    });

    testWidgets('another page in the middle of a recording: it is kept', (
      t,
    ) async {
      await pump(t);
      await t.tap(opener());
      await t.pump();
      await t.tap(by('piano-how-1'));
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.keyM);
      for (var i = 0; i < 3; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.keyA);
      }
      // (Neither a slip to the P nor Ctrl+Z ends it or changes the edit.)
      await t.sendKeyEvent(LogicalKeyboardKey.keyP);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pump();
      expect(by('piano-rest'), findsOneWidget);
      expect(z.edits?.takes ?? const [], isEmpty);
      await done(t);
      expect(z.edits!.takes.single.notes.length, 2);
      expect(z.jobStarts, isNull);
    });

    testWidgets('kicks with nothing picked: the first drop is recorded', (
      t,
    ) async {
      await pump(t);
      await t.tap(opener());
      await t.pump();
      await t.tap(by('piano-record'));
      await t.pump();
      final start = 64 * _beat; // bar 17, four beats of count before it
      expect(
        player.calls.first,
        'play ${(start - 4 * _beat).toStringAsFixed(2)}',
      );
      expect(find.textContaining('Recording Drop 1'), findsOneWidget);
      player.at = start + 0.01;
      await t.pump(const Duration(milliseconds: 60));
      await t.sendKeyEvent(LogicalKeyboardKey.keyS);
      player.at = start + 5;
      // Save song pressed in it: the notes are in before the job looks.
      z.jobStarts!();
      await t.pump();
      expect(z.edits!.takes.single.notes.length, 1);
      await player.pause();
      await t.pump();
      // The next one goes back to where it began, for Play.
      await t.tap(by('piano-record'));
      await t.pump();
      player.at = start + 0.01;
      await t.pump(const Duration(milliseconds: 60));
      await t.sendKeyEvent(LogicalKeyboardKey.keyS);
      player.at = start + 5;
      await t.tap(by('piano-record'));
      await t.pump();
      player.calls.clear();
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(player.calls, ['play ${start.toStringAsFixed(2)}']);
      await player.pause();
      await done(t);
    });

    testWidgets('vocals: quieter, louder and the pump, on their own track', (
      t,
    ) async {
      await pump(t);
      final kicks = t.getCenter(by('zaag-quick-louder'));
      // (Each sound has its own settings, in the same place.)
      expect(by('zaag-quick-vocals-louder'), findsNothing);
      await t.tap(by('zaag-track-vocals'));
      await t.pump();
      expect(by('zaag-quick-louder'), findsNothing);
      final vocals = t.getCenter(by('zaag-quick-vocals-louder'));
      expect(vocals.dx, kicks.dx);
      BlockEdit now() => z.edits == null
          ? const BlockEdit()
          : runEdit(z.edits, 0, z.edits!.blocks);
      for (var i = 0; i < 3; i++) {
        await t.tap(by('zaag-quick-vocals-louder'));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(now().vocalDb, 3);
      expect(now().kickDb, 0);
      expect(find.text('+3 dB'), findsOneWidget);
      await t.tap(by('zaag-quick-vocals-quieter'));
      await t.pump(const Duration(milliseconds: 100));
      expect(now().vocalDb, 2);
      await t.tap(by('zaag-quick-vocal-pump-prev'));
      await t.pump(const Duration(milliseconds: 100));
      expect(now().vocalPump, VocalPump.strong);
      // (Never in the page's settings.)
      expect(z.options.vocalPump, VocalPump.off);
      expect(z.options.vocalAhead, 3);
      await player.pause();
      await done(t);
    });

    testWidgets('versions are kept, gone back to and thrown away', (t) async {
      await pump(t);
      final now = z.edits ?? ZaagEdits.empty(z.result!.input, 26);
      final v = z.versions.add(
        now,
        DateTime(2026, 1, 1, 19, 5),
        kicks: KeptKicks.none,
      );
      expect(v.label, 'Version 1 (19:05)');
      await t.tap(by('zaag-quick-louder'));
      await t.pump(const Duration(milliseconds: 100));
      final louder = jsonEncode(z.edits!.toJson());
      await player.pause();
      await t.pump();
      await t.tap(by('zaag-versions'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.text('Go to Version 1 (19:05)'));
      await t.pump(const Duration(milliseconds: 500));
      expect(jsonEncode(z.edits!.toJson()), jsonEncode(now.toJson()));
      await t.tap(find.text('Undo'));
      await t.pump();
      expect(jsonEncode(z.edits!.toJson()), louder);
      // Read again from the file; the oldest go when there are too many.
      final again = EditVersions(z.versions.path);
      expect(again.of(now).single.name, 'Version 1');
      for (var i = 0; i < 12; i++) {
        again.add(now, DateTime(2026), kicks: KeptKicks.none);
      }
      expect(again.of(now).length, EditVersions.perSong);
      expect(again.of(now).first.name, 'Version 13');
      again.remove(again.of(now).first);
      expect(again.of(now).first.name, 'Version 12');
      expect(again.of(ZaagEdits.empty('other', 26)), isEmpty);
      await done(t);
    });

    testWidgets('melody notes are dragged and stretched, one Undo each', (
      t,
    ) async {
      final c0 = ZaagEditorController(z);
      c0.addTake(TakeKind.melody, const [TakeNote(66, 2, 69)]);
      c0.dispose();
      await pump(t);
      final a = _song();
      AddedNote note() => z.edits!.melody.added.single;
      final from = note();
      final lane = t.getRect(by('zaag-melody-lane'));
      final px = lane.width / a.duration;
      // Closer, or a note is a few pixels.
      final line = t.getRect(by('zaag-timeline'));
      await t.tapAt(
        Offset(
          line.left + from.t * px,
          line.top + (TimelineLanes.partsTop + TimelineLanes.partsBottom) / 2,
        ),
      );
      await t.pump();
      await t.tap(find.text('This part'));
      await t.pump();
      final zoomed = t.getRect(by('zaag-melody-lane'));
      expect(zoomed.width, greaterThan(1.5 * lane.width));
      final p4 = zoomed.width / a.duration;
      expect(p4, greaterThan(px));
      final range = MelodyRange.of([
        for (final n in melodyNotes(
          const [],
          z.edits!.melody,
          RemixSound.auto,
          blockStarts(a),
          end: a.duration,
        ))
          n,
      ], MelodyLane.rollHeight);
      Offset at(double sec) => Offset(
        zoomed.left + sec * p4,
        zoomed.top + range.y(note().midi) + range.row / 2,
      );
      final g = await t.startGesture(at(from.t + 0.02));
      for (var i = 0; i < 8; i++) {
        await g.moveBy(Offset(p4 * a.beatSec / 8, 0));
      }
      await g.up();
      await t.pump();
      expect(note().t, closeTo(from.t + a.beatSec, 0.01));
      expect(note().midi, from.midi);
      await t.tap(find.text('Undo'));
      await t.pump();
      expect(note().t, closeTo(from.t, 1e-6));
      await done(t);
    });

    testWidgets('the mouse plays keys, and slides over them', (t) async {
      await pump(t);
      await t.tap(opener());
      await t.pump();
      sound.log.clear();
      final r = t.getRect(by('piano-keys'));
      final g = await t.startGesture(
        Offset(r.left + r.width * 0.3, r.bottom - 8),
        kind: PointerDeviceKind.mouse,
      );
      await g.moveBy(Offset(r.width * 0.3, 0));
      await g.up();
      final down = sound.log.where((x) => x.startsWith('+')).toSet();
      expect(down.length, 2);
      expect(sound.log.where((x) => x.startsWith('-')).length, 2);
      await done(t);
    });
  });
}
