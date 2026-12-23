// The keyboard's sounds: made before they are played, the same as what lands
// in the edit, a tap short and a held key long with one hit and no click.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_hit_preview.dart';
import 'package:viper4windows/services/zaag/zaag_key_bank.dart';
import 'package:viper4windows/services/zaag/zaag_kick_voice.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_notes.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_take.dart';

/// The note engine, on paper.
class _Notes extends ZaagNotes {
  final sounds = <int, Float32List>{};
  final loads = <int>[];
  final log = <String>[];
  Map<String, Object?> on = const {};

  @override
  Future<void> load(int id, Float32List pcm) async {
    loads.add(id);
    sounds[id] = pcm;
  }

  @override
  Future<void> unload(int id) async => sounds.remove(id);

  @override
  Future<double?> noteOn(
    int key,
    int id, {
    double gain = 1,
    int minMs = 0,
    int? tapId,
    int tapMs = 0,
    bool solo = false,
  }) async {
    log.add('on $key');
    on = {'id': id, 'gain': gain, 'tap': tapId, 'ms': tapMs, 'solo': solo};
    return 1.5;
  }

  @override
  Future<double?> noteOff(int key, {int fadeMs = ZaagNotes.fade}) async {
    log.add('off $key $fadeMs');
    return 1.75;
  }
}

Analysis _song() {
  final barDb = [
    ...List.filled(16, -30.0),
    ...List.filled(32, -12.0),
    ...List.filled(16, -26.0),
    ...List.filled(32, -12.0),
    ...List.filled(8, -28.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 0.4];
  return Analysis(
    bpm: 150,
    beats: beats,
    downbeat: 0,
    key: const SongKey(9, true, 0.8),
    barDb: barDb,
    duration: beats.last,
  );
}

/// How alike two sounds are over seconds [from, to) (-1..1), and how much
/// louder [y] is.
(double, double) _alike(
  Float32List x,
  Float32List y,
  double from,
  double to, {
  int lag = 0,
}) {
  var xy = 0.0, xx = 1e-20, yy = 1e-20;
  for (var i = (from * 48000).round(); i < to * 48000; i++) {
    final j = 2 * (i + lag), k = 2 * i;
    if (k + 1 >= x.length || j < 0 || j + 1 >= y.length) continue;
    for (var c = 0; c < 2; c++) {
      xy += x[k + c] * y[j + c];
      xx += x[k + c] * x[k + c];
      yy += y[j + c] * y[j + c];
    }
  }
  return (xy / math.sqrt(xx * yy), math.sqrt(yy / xx));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final a = _song();
  late Directory tmp;
  late ZaagService z;
  late _Notes notes;

  ZaagResult result(List<String> banks, ZaagOptions o) => ZaagResult(
    output: '${tmp.path}/out.mp3',
    songBpm: 150,
    kickBpm: 150,
    speed: 1,
    kicksPerBeat: 1,
    key: 'Am',
    kickName: banks.join(' / '),
    kickSemitones: 0,
    sections: 2,
    drops: 2,
    seconds: 1,
    stats: const RenderStats(0, 0, 0, 0, 0),
    input: '${tmp.path}/song.mp3',
    analysis: a.toJson(),
    options: o.toJson(),
    bankNames: banks,
    envelope: List.filled(400, -20.0),
  );
  ZaagOptions made(String style) => ZaagOptions(
    style: style,
    kickSource: KickSource.synth,
    longSound: LongSound.kick,
    shortKicks: ShortKicks.tight,
  );

  setUp(() {
    // Never the real settings.
    tmp = Directory.systemTemp.createTempSync('zaag_bank');
    z = ZaagService.instance
      ..settingsPath = '${tmp.path}/zaag.json'
      ..libraryDir = '${tmp.path}/library'
      ..builtInDir = '${tmp.path}/builtin';
    z.options = ZaagOptions();
    z.edits = null;
    z.kicks = [];
    notes = _Notes();
  });
  tearDown(() {
    z.result = null;
    z.edits = null;
    tmp.deleteSync(recursive: true);
  });

  group('the short kick goes over into the long one', () {
    const sr = 48000;
    // A held A1 with a phase and a level of its own.
    Float32List tone(double sec, double level, double phase) {
      final n = (sec * sr).round();
      final out = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        out[2 * i] = out[2 * i + 1] =
            level * math.sin(2 * math.pi * 55 * i / sr + phase);
      }
      return out;
    }

    test('in step: no click, no dip, whatever the phases', () {
      final strike = tone(0.3, 0.5, 0);
      for (var p = -3.0; p <= 3; p += 0.5) {
        final hold = tone(1, 0.5, p);
        final x = joinHold(strike, hold, sr);
        expect(x.sublist(0, 9600), strike.sublist(0, 9600), reason: '$p');
        // One turn after another as loud, all the way.
        const turn = 48000 ~/ 55;
        for (var at = 0; at + turn < 24000; at += turn ~/ 2) {
          var e = 0.0;
          for (var i = at; i < at + turn; i++) {
            e += x[2 * i] * x[2 * i];
          }
          expect(
            math.sqrt(2 * e / turn),
            closeTo(0.5, 0.03),
            reason: '$p at $at',
          );
        }
        for (var i = 2; i < x.length; i += 2) {
          expect((x[i] - x[i - 2]).abs(), lessThan(0.006), reason: '$p $i');
        }
      }
    });

    test('the end of the long one is all there, moved or not', () {
      final strike = tone(0.3, 0.5, 0);
      for (final p in [-2.0, 2.0]) {
        final hold = tone(1, 0.5, p);
        final x = joinHold(strike, hold, sr);
        expect(x.length, isNot(hold.length)); // (moved)
        expect(x.sublist(x.length - 200), hold.sublist(hold.length - 200));
      }
    });

    test('a strike that is soon over, and no room for one', () {
      final hold = tone(1, 0.5, 0);
      final x = joinHold(tone(0.1, 0.5, 0), hold, sr);
      expect(_alike(hold, x, 0, 0.9).$1, greaterThan(0.999));
      expect(joinHold(tone(0.01, 0.5, 0), hold, sr), hold);
    });
  });

  group('kicks', () {
    test('a key is the kick the editor adds there, tap and held', () async {
      const style = 'Rawstyle';
      final o = made(style);
      z.options = ZaagOptions.fromJson(o.toJson());
      final r = result([SynthBank(styleVoice(style), 0).name], o);
      z.result = r;
      final c = ZaagEditorController(z);
      final drop = c.parts.firstWhere((p) => p.kicks);
      final bar = 4 * drop.from + 5;
      // Off the kicks: between two of them.
      final at = c.a.barStart(bar) + 0.625 * c.a.beatSec;
      final sound = KeyKicks.at(c, at);
      expect(sound.like.rise, 0);
      expect(sound.short, inInclusiveRange(0.1, 0.4)); // (tight kicks)

      final bank = ZaagKeyBank(notes, z)..kickGain = 0.7;
      expect(bank.ready(33), isFalse);
      var told = 0;
      bank.addListener(() => told++);
      final f = bank.prepareKicks(r, c.a, sound);
      expect(bank.busy(), isTrue);
      await f;
      expect(told, greaterThanOrEqualTo(13));
      expect(bank.progress(), 1);
      expect(bank.busy(), isFalse);
      expect(bank.problem, isNull);
      expect([for (var m = 24; m < 60; m++) bank.ready(m)], everyElement(true));
      expect(bank.idFor(33), bank.idFor(45)); // every octave
      expect(notes.sounds, hasLength(24));
      // The same again: nothing to do.
      notes.loads.clear();
      await bank.prepareKicks(r, c.a, sound);
      expect(notes.loads, isEmpty);

      final preview = ZaagHitPreview(z);
      for (final semi in [0, 3, -2]) {
        expect(c.addKickAt(at, free: true, semi: semi), isTrue);
        final k = c.selectedKicks.single;
        final midi = 24 + (c.a.key.root + k.rel) % 12;
        expect(await bank.press(midi), 1.5);
        expect(notes.on['solo'], isTrue);
        expect(notes.on['ms'], 220);
        final tap = notes.sounds[notes.on['tap']]!;
        final gain = notes.on['gain'] as double;
        final h = k.hit.low
            ? k.hit
            : KickHit(
                k.hit.t,
                k.hit.gain,
                k.hit.maxLen,
                k.hit.duck,
                bank: k.hit.bank,
                step: k.hit.step,
                shift: k.hit.shift,
                lp: k.hit.lp,
                gateFade: k.hit.gateFade,
                stepUp: k.hit.stepUp,
                low: true,
              );
        final edit = (await preview.layer(r, c.a, [h], h.t, h.t + h.maxLen))!;
        final (same, louder) = _alike(edit, tap, 0, h.maxLen - 0.05);
        expect(same, greaterThan(0.999), reason: '$semi');
        expect(louder * gain, closeTo(0.7, 0.01), reason: '$semi');

        // Held for two beats.
        c.resizeKicks(0, to: 2);
        final long = c.selectedKicks.single.hit;
        expect(long.hold, isNotNull);
        final held = notes.sounds[notes.on['id']]!;
        expect(held.length / 2 / 48000, closeTo(8 * 0.4, 0.05));
        expect(held.sublist(0, 9600), tap.sublist(0, 9600)); // starts as it
        final l = (await preview.layer(
          r,
          c.a,
          [
            KickHit(
              long.t,
              long.gain,
              long.maxLen,
              long.duck,
              bank: long.bank,
              step: long.step,
              shift: long.shift,
              lp: long.lp,
              gateFade: long.gateFade,
              stepUp: long.stepUp,
              low: true,
              hold: long.hold,
            ),
          ],
          long.t,
          long.t + long.maxLen,
        ))!;
        var best = (0.0, 0.0);
        for (var lag = -600; lag <= 600; lag++) {
          // (A few hundredths are enough to find where it sits.)
          final m = _alike(l, held, 0.3, 0.32, lag: lag);
          if (m.$1 > best.$1) best = (m.$1, lag.toDouble());
        }
        final m = _alike(l, held, 0.2, 0.7, lag: best.$2.round());
        expect(m.$1, greaterThan(0.99), reason: 'held $semi');
        expect(m.$2 * gain, closeTo(0.7, 0.05), reason: 'held $semi');
        c.undo();
        c.undo();
      }
      expect(await bank.release(33), 1.75);
      expect(notes.log.last, 'off 33 12');
      // The song's own note.
      await bank.press(kSongNote);
      expect(
        notes.on['id'],
        bank.idFor(24 + (c.a.key.root + sound.like.step) % 12),
      );
      bank.dispose();
      expect(notes.sounds, isEmpty);
      c.dispose();
    });

    test('long ones sing when asked to', () async {
      final o = made(kHighStyle);
      final r = result([SynthBank(styleVoice(kHighStyle), 0).name], o);
      final bank = ZaagKeyBank(notes, z);
      const like = KickHit(0, 1, 0.3, 1);
      const plain = KeyKicks(
        like,
        hold: KickHold(1, beatSec: 0.4),
        short: 0.25,
      );
      await bank.prepareKicks(r, a, plain);
      final was = notes.sounds[bank.idFor(33)]!;
      await bank.prepareKicks(
        r,
        a,
        const KeyKicks(
          like,
          hold: KickHold(1, beatSec: 0.4, high: HighTone.ring),
          short: 0.25,
        ),
      );
      final now = notes.sounds[bank.idFor(33)]!;
      expect(now.sublist(0, 9600), was.sublist(0, 9600));
      expect(_alike(was, now, 0.3, 1).$1, lessThan(0.99));
      expect(notes.sounds, hasLength(24)); // (the old ones are gone)
      // Without the live sound: as loud as the editor plays one kick.
      await bank.press(33);
      expect(notes.on['gain'], lessThanOrEqualTo(1));
      bank.dispose();
    });

    // A 0.6 s kick: a click and an A1 (55 Hz) tail.
    Float32List recorded() {
      const sr = zaagSampleRate;
      final n = (0.6 * sr).round();
      final out = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        final t = i / sr;
        out[2 * i] = out[2 * i + 1] =
            0.8 * math.exp(-t * 6) * math.sin(2 * math.pi * 55 * t) +
            (i < 200 ? 0.3 * math.sin(2 * math.pi * 2000 * t) : 0);
      }
      return out;
    }

    test('a recorded kick: decoded once, on every note', () async {
      z.kicks = [ZaagKick('${tmp.path}/Kick 01 A.wav', 'Kick 01 A', 9)];
      final r = result(['Kick 01 A'], ZaagOptions());
      var decoded = 0;
      final bank = ZaagKeyBank(
        notes,
        z,
        decode: (k) async {
          decoded++;
          return recorded();
        },
      );
      const sound = KeyKicks(
        KickHit(0, 0.9, 0.3, 1),
        hold: KickHold(1, beatSec: 0.4),
      );
      await bank.prepareKicks(r, a, sound);
      expect(decoded, 1);
      expect(bank.progress(), 1);
      // As the editor plays it.
      final p = ZaagHitPreview(z, decode: (k) async => recorded());
      final hit = KickHit(0, 1, 1.2, 1, step: 3, low: true);
      final want = (await p.layer(r, a, [hit], 0, 1.2))!;
      final got = notes.sounds[(await _tapOf(bank, notes, 24))]!;
      expect(_alike(want, got, 0, 0.5).$1, greaterThan(0.999));
      bank.dispose();
    });

    // Noise has no note: as in the edit it plays the bar's note as it is,
    // the other keys from there.
    test('a recorded kick of no known note: every key its own', () async {
      final noise = Float32List(2 * zaagSampleRate ~/ 2);
      final rnd = math.Random(4);
      for (var i = 0; i < noise.length; i += 2) {
        noise[i] = noise[i + 1] =
            math.exp(-i / 9000) * (rnd.nextDouble() - 0.5);
      }
      z.kicks = [ZaagKick('${tmp.path}/Kick 02.wav', 'Kick 02', null)];
      final r = result(['Kick 02'], ZaagOptions());
      final bank = ZaagKeyBank(notes, z, decode: (k) async => noise);
      // (A song in A, a bar on C.)
      KeyKicks on(int step) => KeyKicks(
        KickHit(0, 1, 0.3, 1, step: step),
        hold: const KickHold(1, beatSec: 0.4),
        short: 0.3,
      );
      await bank.prepareKicks(r, a, on(3));
      final p = ZaagHitPreview(z, decode: (k) async => noise);
      for (final (midi, shift) in [(24, 0), (33, -3), (31, -5), (25, 1)]) {
        final hit = KickHit(0, 1, 0.3, 1, step: 3, shift: shift, low: true);
        final want = (await p.layer(r, a, [hit], 0, 0.3))!;
        final got = notes.sounds[await _tapOf(bank, notes, midi)]!;
        expect(
          _alike(want, got, 0, 0.2).$1,
          greaterThan(0.999),
          reason: '$midi',
        );
      }
      // Another bar's note: other sounds. (With a known note there is nothing
      // to do for that.)
      notes.loads.clear();
      await bank.prepareKicks(r, a, on(0));
      expect(notes.loads, hasLength(24));
      z.kicks = [ZaagKick('${tmp.path}/Kick 02.wav', 'Kick 02', 9)];
      await bank.prepareKicks(r, a, on(3));
      notes.loads.clear();
      await bank.prepareKicks(r, a, on(0));
      expect(notes.loads, isEmpty);
      expect(bank.idFor(kSongNote), bank.idFor(33));
      bank.dispose();
    });

    test('a kick that is gone: it says so, and tries again', () async {
      final r = result(['Kick 01 A'], ZaagOptions());
      final bank = ZaagKeyBank(
        notes,
        z,
        decode: (k) async => recorded(),
        run: (work) async => work(),
      );
      const sound = KeyKicks(
        KickHit(0, 1, 0.3, 1),
        hold: KickHold(1, beatSec: 0.4),
        short: 0.3,
      );
      await bank.prepareKicks(r, a, sound);
      expect(bank.problem, isNotNull);
      expect(bank.progress(), 0);
      expect(await bank.press(33), 1.75); // silent, but it still answers
      // (Making the melody's sounds doesn't hide it.)
      await bank.prepareMelody(const KeyMelody(), lo: 60, hi: 60);
      expect(bank.problem, isNotNull);
      expect(notes.log.where((x) => x.startsWith('on')), isEmpty);
      z.kicks = [ZaagKick('${tmp.path}/Kick 01 A.wav', 'Kick 01 A', 9)];
      await bank.prepareKicks(r, a, sound);
      expect(bank.problem, isNull);
      expect(bank.progress(), 1);
      bank.dispose();
    });
  });

  group('melody', () {
    test('the notes the edit plays, at its level', () async {
      final bank = ZaagKeyBank(notes, z);
      const m = KeyMelody(
        sound: RemixSound.auto,
        cents: 12,
        beat: 0.4,
        level: 0.05,
      );
      await bank.prepareMelody(m, lo: 67, hi: 71);
      expect(bank.progress(TakeKind.melody), 1);
      expect(bank.ready(69, TakeKind.melody), isTrue);
      expect(bank.ready(72, TakeKind.melody), isFalse);
      await bank.press(69, TakeKind.melody);
      final pcm = notes.sounds[notes.on['id']]!;
      expect(pcm.length / 2 / 48000, inInclusiveRange(3.2, 4.2));
      // One beat of it in the edit: the same as long as it is held.
      final edit = buildRemixTrack(
        const RemixParts(
          [RemixHit(0, 0.8, RemixKind.lead, midi: 69)],
          [],
          0.05,
          12,
        ),
        48000,
        48000,
        beat: 0.4,
      );
      final (same, louder) = _alike(edit, pcm, 0, 0.7);
      expect(same, greaterThan(0.999));
      expect(louder * (notes.on['gain'] as double), closeTo(1, 0.01));
      expect(notes.on['solo'], isFalse);
      await bank.release(69, TakeKind.melody);
      expect(notes.log.last, 'off 1069 ${ZaagKeyBank.noteFade}');
      // Other keys of the same sound: the ones there stay.
      final id = bank.idFor(69, TakeKind.melody);
      notes.loads.clear();
      await bank.prepareMelody(m, lo: 69, hi: 72);
      expect(notes.loads, hasLength(1));
      expect(bank.idFor(69, TakeKind.melody), id);
      expect(notes.sounds, hasLength(4));
      bank.dispose();
    });

    // A runner whose jobs end when the test says so.
    test('the middle first; a newer request ends the one before', () async {
      final jobs = <Completer<void>>[];
      final bank = ZaagKeyBank(
        notes,
        z,
        workers: 2,
        run: (work) async {
          final c = Completer<void>();
          jobs.add(c);
          await c.future;
          return KeySound(Float32List(8)..[0] = 0.5, null, 0.5);
        },
      );
      const one = KeyMelody(), two = KeyMelody(cents: 5);
      final f = bank.prepareMelody(one, lo: 60, hi: 68);
      var done = false;
      bank.prepareMelody(one, lo: 60, hi: 68).then((_) => done = true);
      await pumpEventQueue();
      expect(done, isFalse); // (asked again: done when the first is)
      expect(jobs, hasLength(2)); // two at a time
      jobs[0].complete();
      await pumpEventQueue();
      expect(bank.ready(64, TakeKind.melody), isTrue);
      expect(bank.progress(TakeKind.melody), closeTo(1 / 9, 1e-9));
      final old = bank.idFor(64, TakeKind.melody);
      final g = bank.prepareMelody(two, lo: 60, hi: 68);
      await pumpEventQueue();
      // (Not ready, but it still plays until its new sound is there.)
      expect(bank.ready(64, TakeKind.melody), isFalse);
      expect(bank.idFor(64, TakeKind.melody), old);
      // What the old one still makes is thrown away.
      for (final j in jobs.sublist(1, 3)) {
        j.complete();
      }
      await f;
      expect(notes.loads, hasLength(1));
      await pumpEventQueue();
      for (var i = 3; i < jobs.length; i++) {
        jobs[i].complete();
        await pumpEventQueue();
      }
      await g;
      expect(bank.progress(TakeKind.melody), 1);
      expect(notes.sounds, hasLength(9));
      expect(notes.sounds.keys, isNot(contains(old)));
      bank.dispose();
      expect(notes.sounds, isEmpty);
    });

    test('many requests in a row: never more at once', () async {
      var now = 0, most = 0, all = 0;
      final bank = ZaagKeyBank(
        notes,
        z,
        workers: 3,
        run: (work) async {
          all++;
          most = math.max(most, ++now);
          await Future<void>.delayed(const Duration(milliseconds: 5));
          now--;
          return KeySound(Float32List(8), null, 1);
        },
      );
      final asked = <Future<void>>[];
      for (var i = 0; i < 20; i++) {
        asked.add(bank.prepareMelody(KeyMelody(cents: 1.0 * i)));
        await pumpEventQueue();
      }
      await Future.wait(asked);
      expect(most, 3);
      expect(all, lessThan(25 + 60));
      expect(bank.progress(TakeKind.melody), 1);
      expect(notes.sounds, hasLength(25));
      bank.dispose();
    });

    test('never more keys than there is room for', () async {
      final bank = ZaagKeyBank(
        notes,
        z,
        run: (work) async => KeySound(Float32List(8), null, 1),
      );
      await bank.prepareMelody(const KeyMelody(), lo: 0, hi: 127);
      expect(notes.sounds, hasLength(ZaagKeyBank.maxKeys));
      bank.clear();
      expect(notes.sounds, isEmpty);
      expect(bank.progress(TakeKind.melody), 0);
      bank.dispose();
    });
  });

  test('what the melody keys take from an edit', () {
    final o = ZaagOptions();
    z.result = result(['Kick'], o);
    final c = ZaagEditorController(z);
    final m = KeyMelody.at(c, 10, sound: RemixSound.values[3]);
    expect(m.sound, RemixSound.values[3]);
    expect(m.level, isNull); // (no melody in it: no level to go by)
    expect(m.beat, closeTo(0.4, 1e-9));
    expect(KeyMelody.at(c, 10).sound, c.melodyBase);
    c.dispose();
  });
}

Future<int> _tapOf(ZaagKeyBank bank, _Notes notes, int midi) async {
  await bank.press(midi);
  return notes.on['tap']! as int;
}
