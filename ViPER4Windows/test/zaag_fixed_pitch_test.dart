// Kicks whose metal has a pitch of its own (KickFlavor.ownMetal, all those of a
// style): the same in every song, on every chord and in every rhythm, in the
// finished edit, in the editor and on its keyboard. Only their low plays the note
// of the bar, and only the user moves them, by hand.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_key_bank.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_notes.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart' show kRingsAt;
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_strike.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_take_kicks.dart';

import 'zaag_flavor_test.dart' show fresh, planOf;
import 'zaag_flavor_ui_test.dart' show made;
import 'zaag_plan_checks.dart' show zaagTempDir;

const _id = 'industrial_pipe';

/// Drops with breaks in the key [root], on another chord in every bar:
/// quiet and loud [bars] in turn.
Analysis _song(
  double bpm,
  int root, {
  bool minor = true,
  List<int> bars = const [8, 24, 8, 32, 8],
}) {
  final barDb = [
    for (final (i, n) in bars.indexed)
      ...List.filled(n, i.isOdd ? -11.0 : -29.0),
  ];
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  final chords = minor ? const [0, 8, 3, 10] : const [0, 7, 9, 5];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: SongKey(root, minor, 0.8),
    barDb: barDb,
    barRoots: [
      for (var b = 0; b < barDb.length; b++) (root + chords[b % 4]) % 12,
    ],
    barRootConf: List.filled(barDb.length, 0.9),
    duration: beats.last,
    bassClarity: 0.8,
  );
}

ZaagOptions _pipe([void Function(ZaagOptions o)? change]) {
  final o = fresh(kIndustrialStyle)
    ..kickFlavor = _id
    ..followChords = true;
  change?.call(o);
  return o;
}

bool _keeps(ZaagPlan p, KickHit h) => fixedBank(p, h.bank);

/// The notes a kick plays: how far it climbs, how far the user moved it, and
/// how it bends.
String _notes(KickHit h) => '${h.rise} ${h.shift} ${h.bend.name}';

// ---- the pitch of metal, measured

const _sr = 44100;

/// The power of [hz] in both sides of [x] together, [len] seconds from [from].
double _toneAt(Float32List x, double hz, double from, double len) {
  final a = (from * _sr).round();
  final n = math.min((len * _sr).round(), x.length ~/ 2 - a);
  final c = math.cos(2 * math.pi * hz / _sr);
  final d = math.sin(2 * math.pi * hz / _sr);
  var all = 0.0;
  for (var side = 0; side < 2; side++) {
    var re = 0.0, im = 0.0, u = 1.0, v = 0.0;
    for (var i = 0; i < n; i++) {
      final y =
          x[2 * (a + i) + side] * (0.5 - 0.5 * math.cos(2 * math.pi * i / n));
      re += y * u;
      im += y * v;
      final w = u * c - v * d;
      v = u * d + v * c;
      u = w;
    }
    all += re * re + im * im;
  }
  return all;
}

/// Where [x] rings loudest within [semis] semitones of [near], Hz.
double _rings(
  Float32List x,
  double near, {
  double semis = 5,
  double from = 0.01,
  double len = 0.32,
}) {
  var best = near, top = 0.0;
  final step = math.pow(2, 3 / 1200);
  for (
    var hz = near * math.pow(2, -semis / 12);
    hz < near * math.pow(2, semis / 12);
    hz *= step
  ) {
    final p = _toneAt(x, hz, from, len);
    if (p > top) (top, best) = (p, hz);
  }
  return best;
}

double _cents(double a, double b) => 1200 * math.log(a / b) / math.ln2;

class _Notes extends ZaagNotes {
  final sounds = <int, Float32List>{};
  @override
  Future<void> load(int id, Float32List pcm) async => sounds[id] = pcm;
  @override
  Future<void> unload(int id) async => sounds.remove(id);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final own = ownKicks[kIndustrialStyle]!;
  final pipe = own.flavor(_id)!;
  final banks = SynthBank.of(own);
  final tones = [
    for (final b in banks)
      if (b.flavor == pipe) b,
  ];

  test('the metal of Industrial has one, and no other kick', () {
    for (final k in ownKicks.values) {
      for (final f in [...k.flavors, ?k.breakDrop]) {
        final metal = k.voice == kIndustrialStyle;
        expect((f.ownMetal, f.keepsPitch), (metal, metal), reason: f.id);
      }
    }
    expect(tones, hasLength(pipe.variations));
  });

  group('what plays the kicks', () {
    final s = BankStriker(_pipe(), kickBeat: 0.375, sr: 22050);

    test('one sound on a chord, climbing or bending', () {
      for (final b in banks) {
        for (final (h, why) in const [
          (KickHit(0, 1, 0.375, 1), 'whole'),
          (KickHit(0, 1, 0.19, 1, cut: KickCut.half), 'short'),
          (KickHit(0, 1, 0.8, 1, gate: 0.8, sustain: true), 'held'),
        ]) {
          final id = s.id(b, h, 0, 9);
          for (final x in [
            h.withNote(rise: 7),
            h.withNote(rise: -12),
            if (h.sustain)
              KickHit(
                0,
                1,
                0.8,
                1,
                gate: 0.8,
                sustain: true,
                rise: 3,
                bend: KickBend.dive,
              ),
          ]) {
            expect(s.id(b, x, 0, 9), id, reason: '${b.name} $why');
          }
          // By hand it moves, and its low goes with the chord.
          expect(s.id(b, h.withShift(2), 0, 9), isNot(id));
          expect(s.id(b, h, 0, 4), isNot(id));
        }
      }
      // (A kick without a pitch of its own climbs.)
      final b = SynthBank.of(ownKicks['Terror']!).first;
      const h = KickHit(0, 1, 0.375, 1);
      expect(s.id(b, h.withNote(rise: 7), 0, 0), isNot(s.id(b, h, 0, 0)));
    });

    test('the long ones too, and the ones that sing', () {
      for (final high in [HighTone.none, HighTone.ring]) {
        final hold = KickHold(4, beatSec: 0.375, high: high, own: true);
        final h = KickHit(0, 1, 1.5, 1, hold: hold);
        expect(
          s.held(tones.first, h.withNote(rise: 5), 80, 9, 22050),
          s.held(tones.first, h, 55, 9, 22050)!,
          reason: high.name,
        );
      }
    });
  });

  group('metal with a pitch of its own', () {
    final others = [for (final f in own.flavors) f, own.breakDrop!];

    Float32List strike(
      KickFlavor f, {
      required double home,
      int up = 0,
      int variation = 0,
      KickCut cut = KickCut.whole,
      double sec = 0.375,
      bool held = false,
    }) => f.strike(
      BeatStrike(
        homeHz: home,
        interval: up,
        beat: 0.375,
        sec: sec,
        variation: variation,
        cut: cut,
        held: held,
      ),
    );
    double note(int n) => 32.7032 * math.pow(2, n / 12);

    /// How alike [a] and [b] are over 700 Hz in their first 90 ms, where the
    /// low is only a thump: 1 for the same metal.
    double alike(Float32List a, Float32List b) {
      Float64List top(Float32List x) {
        final o = Float64List.fromList(x);
        const w = 2 * math.pi * 700 / _sr;
        for (final q in const [0.541, 1.307]) {
          final al = math.sin(w) / (2 * q), c = math.cos(w), a0 = 1 + al;
          final b0 = (1 + c) / 2 / a0, a1 = -2 * c / a0, a2 = (1 - al) / a0;
          for (var ch = 0; ch < 2; ch++) {
            var z1 = 0.0, z2 = 0.0;
            for (var i = ch; i < o.length; i += 2) {
              final v = o[i], y = b0 * v + z1;
              z1 = -2 * b0 * v - a1 * y + z2;
              z2 = b0 * v - a2 * y;
              o[i] = y;
            }
          }
        }
        return o;
      }

      final x = top(a), y = top(b);
      var xy = 0.0, xx = 0.0, yy = 0.0;
      for (var i = 0; i < math.min(2 * 0.09 * _sr, x.length); i++) {
        xy += x[i] * y[i];
        xx += x[i] * x[i];
        yy += y[i] * y[i];
      }
      return xy / math.sqrt(xx * yy);
    }

    test('is the same on all twelve notes, short, whole and held', () {
      for (final f in others) {
        // (The low of the pipe goes through one clip with its ring, which leaves
        // its overtones in it. Where that rings: see the next test.)
        if (f.id == _id) continue;
        for (var v = 0; v < f.variations; v++) {
          for (final (cut, sec, held) in const [
            (KickCut.whole, 0.375, false),
            (KickCut.half, 0.1875, false),
            (KickCut.quarter, 0.094, false),
            (KickCut.double, 0.9, true),
          ]) {
            Float32List on(int n) => strike(
              f,
              home: note(n),
              variation: v,
              cut: cut,
              sec: sec,
              held: held,
            );
            final one = on(4);
            for (final n in const [0, 1, 2, 3, 5, 6, 7, 8, 9, 10, 11]) {
              // (The rest is the thump of the low.)
              expect(
                alike(one, on(n)),
                greaterThan(0.81),
                reason: '${f.id} $v ${cut.name} on $n',
              );
            }
          }
        }
      }
    });

    test('rings at one place in all its tones, on every note', () {
      for (final f in others) {
        for (var v = 0; v < f.variations; v++) {
          final line = kRingsAt[f.id];
          if (line == null) continue;
          for (final n in const [0, 3, 5, 8, 10]) {
            for (final held in const [false, true]) {
              final x = strike(
                f,
                home: note(n),
                variation: v,
                cut: held ? KickCut.double : KickCut.whole,
                sec: held ? 0.9 : 0.375,
                held: held,
              );
              expect(
                _cents(_rings(x, line), line),
                closeTo(0, 15),
                reason: '${f.id} $v on $n${held ? ', held' : ''}',
              );
            }
          }
        }
      }
    });

    test('goes with the low where the user moves the kick', () {
      for (final f in others) {
        final line = kRingsAt[f.id];
        if (line == null) continue;
        for (final up in const [-4, 3, 12]) {
          final by = math.pow(2, up / 12).toDouble();
          final x = strike(f, home: 41.2, up: up);
          expect(
            _cents(_rings(x, line * by), line * by),
            closeTo(0, 15),
            reason: '${f.id} +$up',
          );
        }
      }
    });

    test('and no plan gives any of them a tune', () {
      for (final f in own.flavors) {
        for (var root = 0; root < 12; root++) {
          for (final step in StepUp.values) {
            final o = _pipe((o) {
              o
                ..kickFlavor = f.id
                ..stepUp = step;
              if (root % 3 == 1) o.longKicks = LongKicks.always;
              if (root % 3 == 2) o.highZaag = HighZaag.lots;
            });
            final a = _song(
              o.targetBpm,
              root,
              minor: root.isEven,
              bars: const [8, 24, 8, 32, 8, 32, 8],
            );
            final p = planOf(
              o,
              take: root,
              on: a,
              picks: {kIndustrialStyle: FlavorPick(f.id)},
            );
            final lows = <int, Set<int>>{};
            for (final h in [...p.hits, ...p.planned]) {
              if (!(p.flavorOf(h)?.keepsPitch ?? false)) continue;
              final why = '${f.id} ${step.name} $root at ${h.t}';
              expect(_notes(h), '0 0 none', reason: why);
              final bar = (h.t / a.beatSec / 4 + 1e-3).floor();
              (lows[bar] ??= {}).add(h.step);
            }
            // Its low goes with the chords, never inside a bar.
            expect(lows.values.every((s) => s.length == 1), isTrue);
            expect({for (final s in lows.values) ...s}, hasLength(4));
          }
        }
      }
    });
  });

  group('the plan', () {
    test('nor does a drop that steps up, and only the user moves one', () {
      final picks = {kIndustrialStyle: const FlavorPick(_id)};
      var pipes = 0;
      var others = false;
      for (final bars in const [
        [8, 16, 16, 16, 16, 24, 4],
        [4, 8, 8, 16, 4, 16, 8, 16],
      ]) {
        for (final (rhythm, melody) in const [
          (true, null),
          (false, null),
          (true, KickMelody.own),
        ]) {
          for (final mix in [
            <ZaagOptions>[],
            [fresh('Terror'), fresh('Hardstyle')],
          ]) {
            for (var take = 1; take <= 3; take++) {
              final o = _pipe((o) {
                o.flavorRhythm = rhythm;
                if (melody != null) o.melody = melody;
              });
              final p = planOf(
                o,
                take: take,
                on: _song(o.targetBpm, 2, bars: bars),
                picks: picks,
                mix: mix,
              );
              for (final h in p.hits) {
                if (!_keeps(p, h)) {
                  others |= h.shift != 0;
                  continue;
                }
                pipes++;
                expect(h.shift, 0, reason: '$bars $rhythm $take ${h.t}');
              }
            }
          }
        }
      }
      expect(pipes, greaterThan(2000));
      // (Other kicks do step up in these songs.)
      expect(others, isTrue);
    });

    test('what the user moves by hand moves, and nothing else does', () {
      final o = _pipe(), a = _song(o.targetBpm, 2);
      final picks = {kIndustrialStyle: const FlavorPick(_id)};
      final plain = planOf(o, on: a, picks: picks);
      final part = plain.kickSections.first;
      final block = blockAt(blockStarts(a), part.start + 0.01);
      final up = planOf(
        o,
        on: a,
        picks: picks,
        edits: const ZaagEdits(
          input: '',
          blocks: 20,
        ).updateBlocks([block], (e) => e.copyWith(pitch: 3)),
      );
      final moved = {
        for (final h in up.hits)
          if (_keeps(up, h)) h.shift,
      };
      expect(moved, {0, 3});
      // A kick a key was played for, or Regenerate wrote, in an edit with
      // another kick: here it is the pipe as it is. The rest is the user's.
      final h = plain.hits.firstWhere(
        (h) => h.t > part.start + 1 && _keeps(plain, h),
      );
      for (final (semi, auto, plays) in const [
        (5, 5, 0),
        (7, 5, 2),
        (-3, 0, -3),
      ]) {
        final e = KickEdit(
          kickPosOf(a, h.t),
          snap: KickSnap.of(h.withNote(rise: 7)),
          semi: semi,
          auto: auto,
        );
        final back = KickEdit.fromJson(e.toJson())!;
        expect((back.semi, back.auto), (semi, auto));
        final p = planOf(
          o,
          on: a,
          picks: picks,
          edits: const ZaagEdits(
            input: '',
            blocks: 20,
          ).withKicks(const KickEdits().put(back)),
        );
        final x = p.hits.firstWhere((x) => (x.t - h.t).abs() < 1e-3);
        expect(_notes(x), '0 $plays none');
      }
    });

    test('Regenerate and the bad ones: another tone, never a note', () {
      final o = _pipe(), a = _song(o.targetBpm, 7);
      final picks = {kIndustrialStyle: const FlavorPick(_id)};
      final p = planOf(o, on: a, picks: picks);
      final ks = planKicksOf(p, a);
      expect(offKeyKicks(a, ks).where((k) => k.keeps), isEmpty);
      final from = ks.firstWhere((k) => k.hit.t > p.kickSections.first.start);
      final bars = {for (var b = 0; b < 8; b++) from.bar + b};
      final bad = ks.firstWhere((k) => k.bar == from.bar + 2 && k.keeps);
      var edits = const KickEdits().put(KickEdit(bad.pos, mark: KickMark.bad));
      final other = replaceBadKicks(a: a, plan: p, edits: edits)!.kicks;
      final e = other.at(bad.tick)!;
      expect(e.semi, 0);
      expect(e.snap!.bank, isNot(bad.hit.bank));
      expect(p.flavors[e.snap!.bank], pipe);
      final ideas = [
        for (var i = 1; i < 6; i++) planOf(o, on: a, picks: picks, take: i),
      ];
      for (var seed = 0; seed < 6; seed++) {
        edits = regenerateKicks(
          a: a,
          plan: p,
          ideas: ideas,
          edits: edits,
          bars: bars,
          seed: seed,
        ).kicks;
        for (final x in edits.hits.values) {
          if (x.snap == null || !fixedBank(p, x.snap!.bank)) continue;
          expect(x.semi, 0);
        }
      }
      // Copies of a kept one keep what the user did to it.
      final kept = const KickEdits().put(
        KickEdit(
          from.pos,
          mark: KickMark.keep,
          snap: KickSnap.of(from.planned),
          semi: 2,
        ),
      );
      final q = planOf(
        o,
        on: a,
        picks: picks,
        edits: const ZaagEdits(input: '', blocks: 20).withKicks(kept),
      );
      final copied = regenerateKicks(
        a: a,
        plan: q,
        ideas: ideas,
        edits: kept,
        bars: bars,
        exact: true,
      ).kicks;
      expect(
        {
          for (final x in copied.hits.values)
            if (x.gen && fixedBank(q, x.snap!.bank)) x.semi,
        },
        {0, 2},
      );
    });

    test('played on the keyboard and re-created', () {
      final o = _pipe(), a = _song(o.targetBpm, 4);
      final p = planOf(
        o,
        on: a,
        picks: {kIndustrialStyle: const FlavorPick(_id)},
      );
      final bar = planKicksOf(p, a)
          .firstWhere(
            (k) => k.hit.t > p.kickSections.first.start + 0.1 && k.keeps,
          )
          .bar;
      final take = Take(
        id: 1,
        kind: TakeKind.kicks,
        notes: [
          for (var i = 0; i < 12; i++) TakeNote(4.0 * bar + i, 0.2, 24 + i),
        ],
      );
      final landed = landKicks(a: a, plan: p, take: take);
      expect(landed, isNotEmpty);
      for (final e in landed) {
        if (fixedBank(p, e.snap!.bank)) expect((e.semi, e.auto), (0, 0));
      }
      // Nor does the metal of the anvil go with the keys.
      final anvil = landKicks(
        a: a,
        plan: planOf(
          _pipe((o) => o.kickFlavor = 'industrial_anvil'),
          on: a,
          picks: {kIndustrialStyle: const FlavorPick('industrial_anvil')},
        ),
        take: take,
      );
      expect({for (final e in anvil) (e.semi, e.auto)}, {(0, 0)});
      // The same keys for a kick that plays notes are notes.
      final terror = ownKicks['Terror']!.flavors.first.id;
      final q = planOf(
        fresh('Terror')..kickFlavor = terror,
        on: a,
        picks: {'Terror': FlavorPick(terror)},
      );
      final notes = landKicks(a: a, plan: q, take: take);
      expect({for (final e in notes) e.semi}.length, greaterThan(3));
      expect(notes.every((e) => e.auto == e.semi), isTrue);
    });
  });

  group('the editor', () {
    final z = ZaagService.instance;
    late Directory dir;
    setUpAll(() {
      dir = zaagTempDir('zaag_fixed_pitch_');
      z
        ..settingsPath = '${dir.path}/zaag.json'
        ..libraryDir = '${dir.path}/library'
        ..builtInDir = '${dir.path}/builtin'
        ..load(force: true);
    });

    ZaagEditorController open([String kick = _id]) {
      z
        ..applyPreset(presetNamed(kIndustrialStyle)!)
        ..startOver()
        ..edits = null
        ..result = made(dir.path, kIndustrialStyle, kick: kick);
      final c = ZaagEditorController(z);
      addTearDown(c.dispose);
      return c;
    }

    for (final kick in const [_id, 'industrial_anvil']) {
      test('a note from another kick is dropped when it is changed: $kick', () {
        final c = open(kick);
        final k = c.kicks.firstWhere((k) => k.keeps && k.planned.hold == null);
        ZaagEdits edit(int semi, int auto) =>
            ZaagEdits(
              input: z.result!.input,
              blocks: c.starts.length,
            ).withKicks(
              const KickEdits().put(
                KickEdit(
                  k.pos,
                  snap: KickSnap.of(k.planned),
                  semi: semi,
                  auto: auto,
                  gen: true,
                ),
              ),
            );
        for (final (semi, auto, by, plays) in const [
          (5, 5, 2, 2),
          (5, 5, 5, 5),
          (1, 1, 1, 1),
          (-1, -1, -1, -1),
          (7, 5, 1, 3),
        ]) {
          z.edits = edit(semi, auto);
          final d = ZaagEditorController(z);
          addTearDown(d.dispose);
          d.snapToScale = false;
          // (It is there.)
          final was = d.edits.kicks.at(k.tick)!;
          expect((was.semi, was.auto), (semi, auto));
          expect(d.kickAt(k.tick)!.hit.shift, semi - auto);
          d.selectKick(k.tick);
          d.nudgeKickNoteBy(by);
          expect(d.kickAt(k.tick)!.hit.shift, plays, reason: '$semi $auto');
          final e = d.edits.kicks.at(k.tick)!;
          expect((e.semi, e.auto), (plays, 0));
        }
      });
    }

    test('notes written before a kick could have its own pitch are no moves of '
        'the user', () {
      const at = KickSnap(bank: 1);
      Map<String, dynamic> old(KickEdit e) => Map.of(e.toJson())..remove('k');
      final written = KickEdit(8, snap: at, semi: 5, auto: 5, gen: true);
      final played = KickEdit(8, snap: at, semi: 4, added: true, take: 1);
      for (final (e, semi) in [(written, 5), (played, 4)]) {
        final back = KickEdit.fromJson(old(e))!;
        expect((back.semi, back.auto), (semi, semi));
        expect(back.movedBy(keeps: true), 0);
        expect(back.movedBy(keeps: false), semi);
      }
      // One the user moved is still moved.
      final mine = KickEdit.fromJson(
        old(const KickEdit(8, snap: at, semi: 3)),
      )!;
      expect(mine.movedBy(keeps: true), 3);
    });

    test('metal with one of its own: the low has a note, both move', () {
      final c = open('industrial_anvil');
      expect(c.ownMetal, isTrue);
      final k = c.kicks.firstWhere((k) => k.keeps && k.planned.hold == null);
      expect(c.noteName(k), noteNames[(c.a.key.root + k.hit.step) % 12]);
      expect(k.at, k.hit.step);
      c.snapToScale = false;
      c.selectKick(k.tick);
      c.nudgeKickNote(1);
      final up = c.kickAt(k.tick)!;
      expect((up.hit.rise, up.hit.shift), (0, 1));
      expect(up.at, k.at + 1);
    });

    test('every key of the keyboard is the same kick', () async {
      final c = open(), r = z.result!;
      final notes = _Notes();
      final bank = ZaagKeyBank(notes, z, run: (work) async => work());
      final t = c.kicks.firstWhere((k) => k.keeps).hit.t;
      final sound = KeyKicks.at(c, t);
      expect(c.plan.flavorOf(sound.like), pipe);
      await bank.prepareKicks(r, c.a, sound);
      final a = notes.sounds[bank.idFor(24)]!;
      for (var midi = 25; midi < 36; midi++) {
        expect(notes.sounds[bank.idFor(midi)], a, reason: '$midi');
      }
      bank.dispose();
    });
  });

  test('the finished edit says that only the low is tuned', () {
    ZaagResult r(String kicks) => ZaagResult(
      output: '',
      songBpm: 150,
      kickBpm: 150,
      speed: 1,
      kicksPerBeat: 1,
      key: 'Am',
      kickName: kicks,
      kickSemitones: 0,
      kickNotes: 4,
      sections: 1,
      drops: 1,
      seconds: 1,
      stats: const RenderStats(0, 0, 0, 0, 0),
    );
    final p = tones.map((b) => b.name).join(' / ');
    final but = 'tuned to the chords, the metal always at its own pitch';
    expect(kickTuneLabel(r(p)), 'the low of ${pipe.label} $but');
    final first = banks.first;
    expect(
      kickTuneLabel(r('${first.name} / $p')),
      'the low of ${first.flavor!.label}, ${pipe.label} $but',
    );
    final other = SynthBank.of(ownKicks['Terror']!).first.name;
    expect(
      kickTuneLabel(r('$other / $other')),
      'each kick tuned to the chords',
    );
  });
}
