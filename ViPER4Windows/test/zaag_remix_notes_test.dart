// The melody of the remix parts: its sounds, the user's changes to its
// notes, and the editor's side of them.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_melody_lane.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_live_mix.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_remix_notes.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

const _sr = 48000;

/// The level of [x] at [f] Hz over [from, to) seconds, dB.
double _level(Float32List x, double f, double from, double to) {
  final a = (from * _sr).round(), b = math.min(x.length, (to * _sr).round());
  var re = 0.0, im = 0.0;
  for (var i = a; i < b; i++) {
    final w = 0.5 - 0.5 * math.cos(2 * math.pi * (i - a) / (b - a));
    re += w * x[i] * math.cos(2 * math.pi * f * i / _sr);
    im += w * x[i] * math.sin(2 * math.pi * f * i / _sr);
  }
  return 20 *
      math.log(math.sqrt(re * re + im * im) / (b - a) + 1e-12) /
      math.ln10;
}

double _rms(Float32List x, [int from = 0, int? to]) {
  var s = 0.0;
  final b = to ?? x.length;
  for (var i = from; i < b; i++) {
    s += x[i] * x[i];
  }
  return math.sqrt(s / math.max(1, b - from));
}

// 16 quiet, 32 loud, 16 quiet, 32 loud, 8 quiet bars (26 blocks).
Analysis _song() {
  const bpm = 150.0;
  final barDb = [
    ...List.filled(16, -30.0),
    ...List.filled(32, -12.0),
    ...List.filled(16, -26.0),
    ...List.filled(32, -12.0),
    ...List.filled(8, -28.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    duration: beats.last,
  );
}

// A bar of plucked notes on every beat from 26.0 s on, and a stab chord.
List<RemixHit> _planned() => [
  for (var i = 0; i < 8; i++)
    RemixHit(26.0 + 0.4 * i, 0.16, RemixKind.dembow, midi: 60 + i, bar: 16),
  for (final m in const [57, 60, 64])
    RemixHit(32.4, 0.16, RemixKind.stab, midi: m, bar: 20),
  // (No melody note: the editor leaves it alone.)
  const RemixHit(26.2, 0.14, RemixKind.bass, midi: 45, bar: 16),
];

void main() {
  group('the melody sounds', () {
    test('a hundred of them, each in a group, each with a name of its own', () {
      expect(RemixSound.values.length - 1, greaterThanOrEqualTo(100));
      expect(
        {for (final s in RemixSound.values) s.label}.length,
        RemixSound.values.length,
      );
      expect(RemixSound.groups, hasLength(11));
      var n = 0;
      for (final g in RemixSound.groups) {
        expect(RemixSound.inGroup(g), isNotEmpty, reason: g);
        n += RemixSound.inGroup(g).length;
      }
      expect(n, RemixSound.values.length - 1);
      for (final s in RemixSound.values) {
        expect(s.help, isNotEmpty, reason: s.name);
        expect(RemixSound.named(s.name), s);
      }
      // ignore: avoid_print
      print('sounds: ${RemixSound.values.length - 1}');
    });

    test('every sound plays a clean note of its own, the same every time', () {
      final seen = <String>{};
      for (final s in RemixSound.values) {
        if (s == RemixSound.auto) continue;
        final x = remixSynth(RemixKind.lead, 440, 0.3, _sr, sound: s);
        expect(x.length, greaterThanOrEqualTo((0.3 * _sr).round()));
        var peak = 0.0;
        for (final v in x) {
          expect(v.isFinite, isTrue, reason: s.name);
          peak = math.max(peak, v.abs());
        }
        expect(peak, greaterThan(0.05), reason: s.name);
        expect(peak, lessThan(4), reason: s.name);
        expect(
          remixSynth(RemixKind.lead, 440, 0.3, _sr, sound: s),
          x,
          reason: s.name,
        );
        // (No two sounds are the same.)
        expect(
          seen.add(
            [
              for (var i = 100; i < 2000; i += 37) x[i].toStringAsFixed(3),
            ].join(),
          ),
          isTrue,
          reason: s.name,
        );
        // It starts and ends without a click.
        expect(x.first.abs(), lessThan(0.05), reason: s.name);
        expect(x.last.abs(), lessThan(0.05), reason: s.name);
      }
    });

    test(
      'no sound slides in pitch: the note is the note from start to end',
      () {
        const hz = 880.0;
        for (final s in RemixSound.values) {
          if (s == RemixSound.auto) continue;
          final x = remixSynth(RemixKind.lead, hz, 0.3, _sr, sound: s);
          for (final w in const [(0.004, 0.064), (0.07, 0.13)]) {
            final on = _level(x, hz, w.$1, w.$2);
            for (final off in [hz * 1.0595, hz / 1.0595]) {
              expect(
                on,
                greaterThan(_level(x, off, w.$1, w.$2) + 3),
                reason: '${s.name} at ${w.$1} s',
              );
            }
          }
        }
      },
    );

    test('the style\'s own sound is the part\'s sound as before', () {
      for (final k in RemixKind.values) {
        if (!k.tune) continue;
        expect(
          remixSynth(k, 330, 0.2, _sr),
          remixSynth(k, 330, 0.2, _sr, sound: RemixSound.auto),
        );
      }
      // The marimba is the plucked part's sound, the supersaw the lead's.
      expect(
        remixSynth(RemixKind.lead, 330, 0.2, _sr, sound: RemixSound.marimba),
        remixSynth(RemixKind.dembow, 330, 0.2, _sr),
      );
      expect(
        remixSynth(RemixKind.dembow, 330, 0.2, _sr, sound: RemixSound.supersaw),
        remixSynth(RemixKind.lead, 330, 0.2, _sr),
      );
      // Every part on a note can be given a sound; the chops can't.
      expect(
        remixSynth(RemixKind.bass, 110, 0.2, _sr, sound: RemixSound.bell),
        remixSynth(RemixKind.lead, 110, 0.2, _sr, sound: RemixSound.bell),
      );
      expect(RemixKind.melody.tune && RemixKind.pad.tune, isTrue);
      expect(RemixKind.bass.voiced || RemixKind.melody.voiced, isFalse);
      expect(RemixKind.chop.tune || RemixKind.swell.tune, isFalse);
    });

    test('the song\'s vowel played as a melody: kept for the editor, and '
        'given a sound it is a synth note', () {
      final vowel = RemixSlice(
        Float32List.fromList([
          for (var i = 0; i < 9600; i++)
            0.5 * math.sin(2 * math.pi * 220 * i / _sr),
        ]),
        220,
      );
      final back = sliceFromJson(jsonDecode(jsonEncode(sliceToJson(vowel))))!;
      expect(back.hz, 220);
      expect(back.pcm.length, vowel.pcm.length);
      expect(back.pcm[100], closeTo(vowel.pcm[100], 1e-4));
      expect(sliceFromJson(null), isNull);
      expect(sliceFromJson({'pcm': '!'}), isNull);
      final hit = RemixHit.fromJson(
        const RemixHit(1.0, 0.2, RemixKind.melody, slice: 0, midi: 69).toJson(),
      )!;
      expect(hit.slice, 0);
      // With its chop it plays; without, it is left out; as a sound it
      // needs none.
      final own = buildRemixTrack(
        RemixParts([hit], [back], 0.1, 0),
        2 * _sr,
        _sr,
      );
      expect(_rms(own), greaterThan(1e-4));
      // (The left channel: the vowel an octave up, on the note asked for.)
      final left = Float32List.fromList([
        for (var i = 0; i < own.length; i += 2) own[i],
      ]);
      expect(
        _level(left, 440, 1.02, 1.18),
        greaterThan(_level(left, 220, 1.02, 1.18) + 6),
      );
      final none = buildRemixTrack(
        RemixParts([hit], const [], 0.1, 0),
        2 * _sr,
        _sr,
      );
      expect(_rms(none), 0);
      final bell = buildRemixTrack(
        RemixParts([hit.copyWith(sound: RemixSound.bell)], const [], 0.1, 0),
        2 * _sr,
        _sr,
      );
      expect(_rms(bell), greaterThan(1e-4));
    });

    test('the melody and the other parts apart add up to the whole', () {
      final parts = RemixParts(_planned(), const [], 0.1, 0);
      const frames = 36 * _sr;
      final all = buildRemixTrack(parts, frames, _sr);
      final tune = buildRemixTrack(parts, frames, _sr, tune: true);
      final rest = buildRemixTrack(parts, frames, _sr, tune: false);
      expect(_rms(tune), greaterThan(0));
      for (var i = 0; i < all.length; i += 97) {
        expect(tune[i] + rest[i], closeTo(all[i], 1e-5));
      }
    });

    test('a stretch of the track is the same sound as in the whole', () {
      final parts = RemixParts(_planned(), const [], 0.1, 0);
      final all = buildRemixTrack(parts, 36 * _sr, _sr, tune: true);
      // (From the middle of a ringing note on.)
      const from = 26.45;
      final seg = buildRemixTrack(parts, 2 * _sr, _sr, tune: true, from: from);
      final off = (from * _sr).round();
      var worst = 0.0;
      // (Past the first 100 ms: the low cut settles there.)
      for (var i = (0.1 * _sr).round(); i < 2 * _sr; i++) {
        worst = math.max(worst, (seg[2 * i] - all[2 * (off + i)]).abs());
      }
      expect(worst, lessThan(2e-3));
      expect(_rms(seg), greaterThan(1e-3));
    });
  });

  group('the user\'s changes', () {
    final starts = [for (var i = 0; i < 26; i++) i * 6.4];

    test('none: the planned melody notes, in the settings\' sound', () {
      final notes = melodyNotes(
        _planned(),
        MelodyEdits.none,
        RemixSound.auto,
        starts,
      );
      expect(notes, hasLength(12));
      expect(notes.every((n) => !n.off && !n.added), isTrue);
      expect(notes.every((n) => n.hit.sound == RemixSound.auto), isTrue);
      final bell = melodyNotes(
        _planned(),
        MelodyEdits.none,
        RemixSound.bell,
        starts,
      );
      // The melody sound is the synth melody's: the bass keeps its own
      // until that note is given one.
      for (final n in bell) {
        expect(
          n.hit.sound,
          n.hit.kind == RemixKind.bass ? RemixSound.auto : RemixSound.bell,
        );
      }
      final bass = _planned().last;
      final own = melodyNotes(
        _planned(),
        MelodyEdits(notes: {bass.key: const NoteEdit(sound: RemixSound.organ)}),
        RemixSound.bell,
        starts,
      );
      expect(
        own.firstWhere((n) => n.key == bass.key).hit.sound,
        RemixSound.organ,
      );
    });

    test('a note\'s own sound beats its part\'s, that the song\'s, that the '
        'settings\'', () {
      final p = _planned();
      final m = MelodyEdits(
        sound: RemixSound.organ,
        blocks: const {5: RemixSound.steel}, // 32.0 s on
        notes: {p[0].key: const NoteEdit(sound: RemixSound.screech)},
      );
      final notes = melodyNotes(p, m, RemixSound.bell, starts);
      RemixSound of(RemixHit h) =>
          notes.firstWhere((n) => n.key == h.key).hit.sound;
      expect(of(p[0]), RemixSound.screech);
      expect(of(p[1]), RemixSound.organ);
      expect(of(p[8]), RemixSound.steel);
    });

    test('pitch, length, level, taking out and adding', () {
      final p = _planned();
      final m = MelodyEdits(
        notes: {
          p[1].key: const NoteEdit(shift: 3, len: 2),
          p[2].key: const NoteEdit(off: true),
        },
        added: const [AddedNote(1, 27.0, 0.2, 72, kind: RemixKind.dembow)],
        db: 6,
      );
      final notes = melodyNotes(p, m, RemixSound.auto, starts);
      final n1 = notes.firstWhere((n) => n.key == p[1].key);
      expect(n1.hit.midi, p[1].midi + 3);
      expect(n1.hit.len, closeTo(0.32, 1e-9));
      expect(n1.hit.gain, closeTo(1.995, 0.01));
      expect(notes.firstWhere((n) => n.key == p[2].key).off, isTrue);
      final added = notes.firstWhere((n) => n.key == 'a1');
      expect(added.added, isTrue);
      expect(added.hit.midi, 72);
      // In time order, and only what plays is played.
      for (var i = 1; i < notes.length; i++) {
        expect(notes[i].hit.t, greaterThanOrEqualTo(notes[i - 1].hit.t));
      }
      expect(melodyHits(notes), hasLength(notes.length - 1));
    });

    test('they are saved with the edit, and only when there are any', () {
      final empty = ZaagEdits.empty('song.mp3', 26);
      expect(empty.toJson().containsKey('melody'), isFalse);
      expect(empty.isEmpty, isTrue);
      final m = MelodyEdits(
        sound: RemixSound.brass,
        blocks: const {4: RemixSound.pluck},
        notes: const {'3|26000|60': NoteEdit(shift: -2, off: true)},
        added: const [AddedNote(2, 30.0, 0.25, 67, sound: RemixSound.soft)],
        db: -3,
      );
      final e = empty.withMelody(m);
      expect(e.isEmpty, isFalse);
      final back = ZaagEdits.fromJson(
        jsonDecode(jsonEncode(e.toJson())) as Map,
      );
      expect(jsonEncode(back.melody.toJson()), jsonEncode(m.toJson()));
      expect(back.melody.sound, RemixSound.brass);
      expect(back.melody.blocks[4], RemixSound.pluck);
      expect(back.melody.notes['3|26000|60']!.shift, -2);
      expect(back.melody.added.single.sound, RemixSound.soft);
      // Other changes keep them.
      expect(e.withPitch(2).melody.db, -3);
      // What can't be read is left out.
      expect(MelodyEdits.fromJson('x').isEmpty, isTrue);
      expect(
        MelodyEdits.fromJson({
          'notes': 3,
          'added': [1],
        }).isEmpty,
        isTrue,
      );
    });

    test('the user\'s own bars: the planned melody is silent there, the bass '
        'and the user\'s notes are not', () {
      final p = [
        ..._planned(),
        const RemixHit(26.1, 0.2, RemixKind.chop, slice: 0, bar: 16),
      ];
      final m = MelodyEdits(
        added: const [AddedNote(1, 26.0, 0.4, 72, take: 2)],
        ownBars: const {16},
      );
      final notes = melodyNotes(p, m, RemixSound.auto, starts);
      for (final n in notes) {
        expect(
          n.off,
          !n.added && n.hit.kind.voiced && n.hit.bar == 16,
          reason: n.key,
        );
      }
      expect(notes.where((n) => n.off), hasLength(8));
      // The same after another take of other notes: it goes by the bar.
      final other = [
        for (final h in p) h.kind.voiced ? h.copyWith(midi: h.midi + 1) : h,
      ];
      expect(
        melodyNotes(other, m, RemixSound.auto, starts).where((n) => n.off),
        hasLength(8),
      );
    });

    test('a planned note moves in time, never out of the song', () {
      final p = _planned();
      MelodyNote moved(double by, {MelodyEdits? m}) => melodyNotes(
        p,
        (m ?? MelodyEdits.none).withNote(p[1].key, (e) => e.copyWith(move: by)),
        RemixSound.bell,
        starts,
        end: 60,
      ).firstWhere((n) => n.key == p[1].key);
      expect(moved(0.3).hit.t, closeTo(p[1].t + 0.3, 1e-9));
      expect(moved(0.3).planned!.t, p[1].t);
      expect(moved(-100).hit.t, 0);
      expect(moved(100).hit.t, closeTo(59.95, 1e-9));
      // In its new part it plays that part's sound.
      expect(
        moved(8, m: MelodyEdits(blocks: const {5: RemixSound.steel})).hit.sound,
        RemixSound.steel,
      );
      // Moved back it is no change.
      final back = MelodyEdits.none
          .withNote(p[1].key, (e) => e.copyWith(move: 0.3))
          .withNote(p[1].key, (e) => e.copyWith(move: 0));
      expect(back.isEmpty, isTrue);
    });

    test(
      'takes, own bars and moves are saved, and only when there are any',
      () {
        const plain = AddedNote(1, 30.0, 0.25, 67);
        expect(plain.toJson().containsKey('take'), isFalse);
        expect(const NoteEdit(shift: 1).toJson().containsKey('move'), isFalse);
        expect(
          const MelodyEdits(added: [plain]).toJson().containsKey('own'),
          isFalse,
        );
        const m = MelodyEdits(
          notes: {'k': NoteEdit(move: -0.25)},
          added: [
            plain,
            AddedNote(2, 31.0, 0.25, 69, take: 3),
            AddedNote(3, 32.0, 0.25, 71, take: kRecreated),
          ],
          ownBars: {21, 4},
        );
        expect(const MelodyEdits(ownBars: {4}).isEmpty, isFalse);
        final back = MelodyEdits.fromJson(jsonDecode(jsonEncode(m.toJson())));
        expect(jsonEncode(back.toJson()), jsonEncode(m.toJson()));
        expect(back.ownBars, {4, 21});
        expect([for (final n in back.added) n.take], [0, 3, kRecreated]);
        expect(back.notes['k']!.move, -0.25);
        // Every way to change them keeps the rest.
        expect(back.copyWith(db: 2).ownBars, {4, 21});
        expect(
          back.withAdded('a2', (n) => n.copyWith(midi: 60)).added[1].take,
          3,
        );
        expect(plain.copyWith(t: 12.5, take: 4).take, 4);
        expect(plain.copyWith(t: 12.5).t, 12.5);
        expect(plain.copyWith(t: -3).t, 0);
        // What can't be read is left out.
        final odd = MelodyEdits.fromJson({
          'own': ['x', -2, 7],
          'notes': {
            'k': {'move': 'far', 'st': 1},
          },
          'added': [
            {...plain.toJson(), 'take': 'one'},
          ],
        });
        expect(odd.ownBars, {7});
        expect(odd.notes['k']!.move, 0);
        expect(odd.added.single.take, 0);
      },
    );

    test('the setting is saved only when it is not the style\'s own', () {
      final o = ZaagOptions();
      expect(o.remixSound, RemixSound.auto);
      expect(o.toJson().containsKey('remixSound'), isFalse);
      o.remixSound = RemixSound.steel;
      expect(ZaagOptions.fromJson(o.toJson()).remixSound, RemixSound.steel);
      expect(
        ZaagOptions.fromJson({'remixSound': 'nope'}).remixSound,
        RemixSound.auto,
      );
    });
  });

  group('in the editor', () {
    final a = _song();
    late Directory tmp;
    late ZaagService z;
    ZaagResult result({ZaagEdits? edits, bool remix = true, double? gain}) =>
        ZaagResult(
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
          envelope: List.filled(400, -20.0),
          editsJson: edits?.toJson(),
          remix: remix
              ? {
                  'notes': [
                    for (final h in _planned())
                      if (h.kind.tune) h.toJson(),
                  ],
                  'rms': 0.1,
                  'cents': 0.0,
                  'gain': ?gain,
                }
              : null,
        );
    setUp(() {
      // Never the real settings.
      tmp = Directory.systemTemp.createTempSync('zaag_melody');
      z = ZaagService.instance
        ..settingsPath = '${tmp.path}/zaag.json'
        ..libraryDir = '${tmp.path}/library'
        ..builtInDir = '${tmp.path}/builtin';
      z.options = ZaagOptions();
      z.edits = null;
      z.error = null;
      z.result = result(gain: 0.5);
    });
    tearDown(() {
      z.result = null;
      z.edits = null;
      tmp.deleteSync(recursive: true);
    });

    test('the chops show too: taken out one by one or a whole kind', () {
      const chop = RemixHit(2.0, 0.2, RemixKind.chop, slice: 0);
      const roll = RemixHit(3.0, 0.1, RemixKind.roll, slice: 0);
      final planned = [..._planned(), chop, roll];
      List<MelodyNote> of(MelodyEdits m) =>
          melodyNotes(planned, m, RemixSound.bell, const [0]);
      final all = of(MelodyEdits.none);
      expect(all, hasLength(planned.length));
      // A chop has no sound of its own and no note to move.
      final c = all.firstWhere((n) => n.key == chop.key);
      expect(c.hit.sound, RemixSound.auto);
      final moved = of(
        MelodyEdits(notes: {chop.key: const NoteEdit(shift: 5, len: 2)}),
      ).firstWhere((n) => n.key == chop.key);
      expect(moved.hit.midi, chop.midi);
      expect(moved.hit.len, closeTo(0.4, 1e-9));
      // One kind off: all of it, and nothing else.
      final m = MelodyEdits(kindsOff: {RemixKind.chop});
      expect(m.isEmpty, isFalse);
      final back = MelodyEdits.fromJson(jsonDecode(jsonEncode(m.toJson())));
      expect(back.kindsOff, {RemixKind.chop});
      final off = of(back);
      expect(off.where((n) => n.off).map((n) => n.key), [chop.key]);
      expect(melodyHits(off), hasLength(planned.length - 1));
      // Where it is drawn: the chops in the strip under the notes.
      final r = MelodyRange.of(all, MelodyLane.rollHeight);
      for (final n in all) {
        final y = melodyNoteRect(n, r, 100).center.dy;
        expect(y > MelodyLane.rollHeight, !n.hit.kind.tune);
      }
    });

    test('an edit without remix parts has no melody', () {
      z.result = result(remix: false);
      final c = ZaagEditorController(z);
      expect(c.hasMelody, isFalse);
      expect(c.melody, isEmpty);
      expect(c.melodyUnheard, isFalse);
      expect(c.addNote(10, 60), isNull);
      c.dispose();
    });

    test('the notes of the render show; a result read back keeps them', () {
      final c = ZaagEditorController(z);
      expect(c.hasMelody, isTrue);
      expect(c.melody, hasLength(12));
      expect(c.melodyGain, 0.5);
      expect(c.melodyUnheard, isFalse);
      expect(c.unheard, 0);
      final hit = RemixHit.fromJson(
        jsonDecode(jsonEncode(_planned().first.toJson())),
      )!;
      expect(hit.key, _planned().first.key);
      // A chop is kept too, with the piece of the song it plays.
      expect(
        RemixHit.fromJson({
          'k': 'chop',
          't': 1,
          'len': 1,
          'midi': 0,
          'slice': 3,
        })!.slice,
        3,
      );
      expect(
        RemixHit.fromJson({'k': 'nothing', 't': 1, 'len': 1, 'midi': 0}),
        isNull,
      );
      c.dispose();
    });

    test(
      'picked notes move, stretch, go and come back; Undo takes it back',
      () {
        final c = ZaagEditorController(z);
        final first = c.melody.first;
        c.selectNote(first.key);
        c.nudgeNotes(2);
        expect(c.noteOf(first.key)!.hit.midi, first.hit.midi + 2);
        expect(c.melodyUnheard, isTrue);
        expect(c.unheard, 1);
        expect(z.edits!.melody.notes[first.key]!.shift, 2);
        c.nudgeNotes(-2);
        expect(c.edits.melody.isEmpty, isTrue);
        expect(c.melodyUnheard, isFalse);
        c.scaleNotes(2);
        expect(c.noteOf(first.key)!.hit.len, closeTo(2 * first.hit.len, 1e-9));
        c.deleteNotes();
        expect(c.noteOf(first.key)!.off, isTrue);
        expect(c.selectedNotesOff, isTrue);
        c.restoreNotes();
        expect(c.noteOf(first.key)!.off, isFalse);
        c.undo();
        expect(c.noteOf(first.key)!.off, isTrue);
        c.redo();
        expect(c.noteOf(first.key)!.off, isFalse);
        // Ctrl+click adds one; both move together and stay in range.
        c.selectNote(c.melody[1].key, add: true);
        expect(c.noteSel, hasLength(2));
        c.nudgeNotes(200);
        expect(c.selectedNotes.every((n) => n.hit.midi == 108), isTrue);
        c.dispose();
      },
    );

    test('a sound for the notes, the picked part or the whole song', () {
      final c = ZaagEditorController(z);
      expect(c.shownMelodySound, RemixSound.auto);
      c.setMelodySound(RemixSound.bell, song: true);
      expect(
        c.melody
            .where((n) => n.hit.kind.voiced)
            .every((n) => n.hit.sound == RemixSound.bell),
        isTrue,
      );
      expect(c.shownMelodySound, RemixSound.bell);
      // The part at 32 s (block 5).
      c.selectRange(5, 5);
      c.setMelodySound(RemixSound.steel);
      expect(c.shownMelodySound, RemixSound.steel);
      final stab = c.melody.where((n) => n.hit.t > 32).toList();
      expect(stab, hasLength(3));
      expect(stab.every((n) => n.hit.sound == RemixSound.steel), isTrue);
      expect(c.melody.first.hit.sound, RemixSound.bell);
      // One note of its own.
      c.selectNote(c.melody.first.key);
      c.setNoteSound(RemixSound.screech);
      expect(c.melody.first.hit.sound, RemixSound.screech);
      expect(c.shownMelodySound, RemixSound.screech);
      c.setNoteSound(null);
      expect(c.melody.first.hit.sound, RemixSound.bell);
      // The whole song again: every note follows.
      c.setNoteSound(RemixSound.screech);
      c.setMelodySound(RemixSound.organ, song: true);
      expect(
        c.melody
            .where((n) => n.hit.kind.voiced)
            .every((n) => n.hit.sound == RemixSound.organ),
        isTrue,
      );
      // The settings' sound shows through when the song has none.
      c.setMelodySound(null, song: true);
      z.options.remixSound = RemixSound.pluck;
      c.replan();
      expect(
        c.melody
            .where((n) => n.hit.kind.voiced)
            .every((n) => n.hit.sound == RemixSound.pluck),
        isTrue,
      );
      c.dispose();
    });

    test('a new note lands on the half beat, picked; the level and Reset', () {
      final c = ZaagEditorController(z);
      final key = c.addNote(26.07, 72)!;
      final n = c.noteOf(key)!;
      expect(n.added, isTrue);
      expect(n.hit.t, closeTo(26.0, 1e-9));
      expect(n.hit.midi, 72);
      expect(n.hit.len, closeTo(0.45 * 0.4, 1e-9));
      expect(c.noteSel, {key});
      c.nudgeNotes(-12);
      expect(c.noteOf(key)!.hit.midi, 60);
      c.nudgeMelodyDb(3);
      expect(c.edits.melody.db, 3);
      expect(c.melody.first.hit.gain, closeTo(1.4125, 0.001));
      c.deleteNotes();
      expect(c.noteOf(key), isNull);
      expect(c.noteSel, isEmpty);
      c.resetMelody();
      expect(c.edits.melody.isEmpty, isTrue);
      expect(c.melodyUnheard, isFalse);
      c.dispose();
    });

    test('what the render was made with is not a change to hear', () {
      final p = _planned();
      final made = ZaagEdits.empty(
        '${tmp.path}\\song.mp3',
        26,
      ).withMelody(MelodyEdits(notes: {p[0].key: const NoteEdit(shift: 5)}));
      z.edits = made;
      z.result = result(edits: made, gain: 0.5);
      final c = ZaagEditorController(z);
      expect(c.melody.first.hit.midi, p[0].midi + 5);
      expect(c.melodyUnheard, isFalse);
      c.selectNote(c.melody.first.key);
      c.nudgeNotes(-5);
      expect(c.melodyUnheard, isTrue);
      c.dispose();
    });

    test('own bars and takes come through Undo, Redo and a new sound', () {
      final c = ZaagEditorController(z);
      final m = MelodyEdits(
        added: const [AddedNote(1, 26.0, 0.4, 72, take: 1)],
        ownBars: const {16},
      );
      z.edits = c.edits.withMelody(m);
      c.dispose();
      final d = ZaagEditorController(z);
      expect(d.melody.where((n) => n.off), hasLength(8));
      d.setMelodySound(RemixSound.organ, song: true);
      expect(d.edits.melody.ownBars, {16});
      expect(d.edits.melody.added.single.take, 1);
      d.nudgeMelodyDb(2);
      d.undo();
      d.undo();
      expect(d.edits.melody.sound, isNull);
      expect(jsonEncode(d.edits.melody.toJson()), jsonEncode(m.toJson()));
      d.redo();
      expect(d.edits.melody.sound, RemixSound.organ);
      expect(d.edits.melody.ownBars, {16});
      d.dispose();
    });

    // What a render keeps for the user's own notes.
    Map<String, dynamic> base({bool two = false}) => {
      'rms': 0.12,
      'cents': 7.0,
      'gain': 0.6,
      'beat': 0.4,
      'clean': true,
      'drops': [25.6],
      'synth': 'deep',
      'style': 'Uptempo',
      'seed': 11,
      if (two) 'two': true,
    };
    ZaagResult own(ZaagResult r, {ZaagEdits? edits, bool two = false}) =>
        zaagResultFromMap({
          ...zaagResultToMap(r),
          'melodyBase': base(two: two),
          'editsJson': edits?.toJson(),
        });

    test('without remix parts the user\'s notes are the melody', () {
      z.result = own(result(remix: false));
      final c = ZaagEditorController(z);
      expect(c.hasMelody, isFalse);
      expect(c.canMelody, isTrue);
      expect(c.showMelody, isFalse);
      expect(c.melody, isEmpty);
      expect(c.melodyUnheard, isFalse);
      // What they are played with.
      expect(c.melodyRms, 0.12);
      expect(c.melodyCents, 7);
      expect(c.melodyGain, 0.6);
      expect(c.melodyBeat, 0.4);
      expect(c.melodyClean, isTrue);
      expect(c.melodyDrops, [25.6]);
      expect(c.melodySynth, SynthTone.deep);
      expect(c.melodyStyle, 'Uptempo');
      expect(c.melodySeed, 11);
      final key = c.addNote(26.0, 72)!;
      expect(c.showMelody, isTrue);
      expect(c.melodyUnheard, isTrue);
      expect(c.unheard, 1);
      expect(c.melody.single.key, key);
      expect(c.melodyBarKeys(c.melody)[16], isNotEmpty);
      c.undo();
      expect(c.showMelody, isFalse);
      expect(c.melodyUnheard, isFalse);
      c.redo();
      final edits = c.edits;
      c.dispose();
      // Rendered with it: nothing new to hear, until it is taken out.
      z.result = own(result(remix: false), edits: edits);
      final d = ZaagEditorController(z);
      expect(d.renderedMelody, hasLength(1));
      expect(d.melodyUnheard, isFalse);
      d.selectNote(key);
      d.deleteNotes();
      expect(d.melodyUnheard, isTrue);
      d.dispose();
    });

    test('with remix parts too notes play as loud as in the file', () {
      z.result = own(result(gain: 0.5));
      final c = ZaagEditorController(z);
      // (The remix parts' own level is well under the melody's.)
      expect(c.melodyGain, 0.6);
      expect(c.ownNoteGain, 0.6);
      z.edits = c.edits.withMelody(
        const MelodyEdits(added: [AddedNote(1, 26.0, 0.4, 72, take: 1)]),
      );
      c.dispose();
      final d = ZaagEditorController(z);
      expect(d.melodyGain, 0.6);
      d.dispose();
      // An edit made before it was kept has only the one.
      z
        ..edits = null
        ..result = result(gain: 0.5);
      final e = ZaagEditorController(z);
      expect(e.ownNoteGain, 0.5);
      e.dispose();
    });

    test('an edit of two songs takes no notes', () {
      z.result = own(result(remix: false), two: true);
      final c = ZaagEditorController(z);
      expect(c.canMelody, isFalse);
      expect(c.addNote(26.0, 72), isNull);
      c.dispose();
    });

    test('only the bars of a changed note differ for the live sound', () {
      final c = ZaagEditorController(z);
      final before = c.melodyBarKeys(c.melody);
      expect(before, hasLength(a.bars));
      c.selectNote(c.melody.first.key); // at 26.0 s: bar 16
      c.nudgeNotes(1);
      final after = c.melodyBarKeys(c.melody);
      final changed = [
        for (var b = 0; b < a.bars; b++)
          if (before[b] != after[b]) b,
      ];
      expect(changed, [16]);
      c.dispose();
    });
  });

  test('the live mix plays what it is given over the bed', () {
    final render = Float32List(2 * _sr), bed = Float32List(2 * _sr);
    for (var i = 0; i < render.length; i++) {
      render[i] = 0.2;
      bed[i] = 0.1;
    }
    final extra = Float32List(_sr)..fillRange(0, _sr, 0.25);
    final live = ZaagLiveMix(render, bed, sr: _sr)
      ..patch(0.25, 0.75, null, extra: extra);
    expect(live.out[2 * (_sr ~/ 2)], closeTo(0.35, 1e-3));
    expect(live.out[10], closeTo(0.2, 1e-6));
    live.restore(0, 1);
    expect(live.out[2 * (_sr ~/ 2)], closeTo(0.2, 1e-6));
  });

  group('the row of notes', () {
    test('every note has a row; the row of a spot is its note', () {
      final notes = melodyNotes(
        _planned(),
        MelodyEdits.none,
        RemixSound.auto,
        const [0],
      );
      final r = MelodyRange.of(notes, MelodyLane.rollHeight);
      expect(r.lo, lessThan(57));
      expect(r.hi, greaterThan(67));
      for (final n in notes) {
        final y = r.y(n.hit.midi);
        expect(y, inInclusiveRange(0, MelodyLane.rollHeight));
        expect(r.midiAt(y + r.row / 2), n.hit.midi);
      }
      // Higher notes sit higher.
      expect(r.y(67), lessThan(r.y(60)));
      expect(melodyNoteName(69), 'A4');
      expect(melodyNoteName(60), 'C4');
      expect(melodySoundColor(RemixSound.bell), isA<Color>());
    });
  });
}
