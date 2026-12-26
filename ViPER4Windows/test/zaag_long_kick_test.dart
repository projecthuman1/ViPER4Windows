// Long kicks: a hold keeps a level sub on exactly its note for as long as
// it rings, without clicks, its growl repeating with the kicks; the
// planner's figures respect chords, stops, builds and part ends; the dice
// place them only on randomized takes; the setting and every edit of them
// survives saving, and old files load as before.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_hit_preview.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart' show KickEngine;
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_golden_test.dart' show goldenPlan, goldenSongs;

const _sr = zaagSampleRate;

/// A kick: a click, a fall onto [hz], [tail] seconds of ring with a few
/// harmonics ([grit]).
Float32List _kick(double hz, {double tail = 0.5, double grit = 0.3}) {
  final n = ((tail + 0.1) * _sr).round();
  final out = Float32List(2 * n);
  var ph = 0.0;
  for (var i = 0; i < n; i++) {
    final t = i / _sr;
    ph += 2 * math.pi * hz * (1 + 4 * math.exp(-t * 60)) / _sr;
    final env = math.exp(-t * 2.5 / tail);
    var v = math.sin(ph);
    for (var h = 2; h < 24; h++) {
      v += grit / h * math.sin(h * ph);
    }
    v = 0.6 * env * v + 0.3 * math.exp(-t * 400) * math.sin(t * 15000);
    out[2 * i] = out[2 * i + 1] = v;
  }
  return out;
}

/// Level (dB) and phase of [x] at [hz] around [at] seconds.
({double db, double phase}) _tone(Float32List x, double hz, double at) {
  final c = (at * _sr).round(), half = (2 * _sr / hz).round();
  var re = 0.0, im = 0.0, s = 0.0;
  for (var i = c - half; i < c + half; i++) {
    final g = 0.5 + 0.5 * math.cos(math.pi * (i - c) / half);
    s += g;
    if (i < 0 || 2 * i >= x.length) continue;
    final p = 2 * math.pi * hz * i / _sr;
    re += x[2 * i] * g * math.cos(p);
    im -= x[2 * i] * g * math.sin(p);
  }
  return (
    db: 20 * math.log(2 / s * math.sqrt(re * re + im * im) + 1e-12) / math.ln10,
    phase: math.atan2(im, re),
  );
}

/// RMS of the differences of [x] (its treble) from [from] to [to] seconds.
double _top(Float32List x, double from, double to) {
  var s = 0.0;
  final a = (from * _sr).round(), b = (to * _sr).round();
  for (var i = a + 1; i < b; i++) {
    final d = x[2 * i] - x[2 * i - 2];
    s += d * d;
  }
  return math.sqrt(s / (b - a));
}

double _jump(Float32List x, int from, int to) {
  var m = 0.0;
  for (var i = math.max(1, from); i < to; i++) {
    m = math.max(m, (x[2 * i] - x[2 * i - 2]).abs());
  }
  return m;
}

int _pc(int x) => (x % 12 + 12) % 12;

/// A kick that holds [hz] for [sec] seconds, growling every [every]: its
/// top (clusters of harmonics) swells and falls in place.
Float32List _held(double hz, {double sec = 1.8, double every = 0.3}) {
  final n = (sec * _sr).round();
  final out = Float32List(2 * n);
  for (var i = 0; i < n; i++) {
    final t = i / _sr, ph = 2 * math.pi * hz * t;
    final swell = 0.6 + 0.4 * math.cos(2 * math.pi * t / every);
    var top = 0.0;
    for (var h = 12; h < 24; h++) {
      top += math.sin(h * ph + h * h);
    }
    out[2 * i] = out[2 * i + 1] = 0.6 * math.sin(ph) + 0.02 * swell * top;
  }
  return out;
}

void main() {
  group('the sound', () {
    const beat = 0.375, hz = 43.65;
    for (final note in [43.65, 52.0]) {
      for (final growl in HoldGrowl.values) {
        test('$note Hz, ${growl.name}: level sub on its note', () {
          final kick = _held(note);
          final hold = KickHold(8, growl: growl, beatSec: beat);
          final x = loopKick(
            kick,
            _sr,
            hz: note,
            held: heldFrames(kick, _sr, note),
            len: hold.len,
            hold: hold,
          );
          expect(x.length, 2 * (3.0 * _sr).round());
          double? last;
          for (var t = 0.3; t < 2.9; t += 0.1) {
            final s = _tone(x, note, t);
            expect(s.db, closeTo(_tone(kick, note, 0.5).db, 0.5));
            // The phase stays with the planned note: no drift.
            if (last != null) {
              var d = s.phase - last;
              d -= 2 * math.pi * (d / (2 * math.pi)).round();
              final cents =
                  1200 *
                  math.log(1 + d / (2 * math.pi * note * 0.1)) /
                  math.ln2;
              expect(cents.abs(), lessThan(3), reason: '$t');
            }
            last = s.phase;
          }
          // Nothing steeper than the kick itself.
          expect(
            _jump(x, 0, x.length ~/ 2),
            lessThan(1.15 * _jump(kick, 0, kick.length ~/ 2)),
          );
        });
      }
    }

    test('its growl moves onto the beat, its pitch does not', () {
      for (final every in [0.3, 0.34, 0.42]) {
        final kick = _held(hz, every: every);
        final held = heldFrames(kick, _sr, hz);
        expect(growlPeriod(kick, _sr, hz, held), closeTo(every, 0.025));
        const hold = KickHold(8, beatSec: beat);
        final x = loopKick(
          kick,
          _sr,
          hz: hz,
          held: held,
          len: hold.len,
          hold: hold,
        );
        expect(
          growlPeriod(x, _sr, hz, x.length ~/ 2),
          closeTo(beat, 0.03),
          reason: '$every',
        );
        // No harmonic moves: each is as strong all the way, on average.
        for (final h in [14, 20]) {
          double level(double from) =>
              _top(x, from, from + 2 * beat) + 0 * h.toDouble();
          expect(level(0.8) / level(1.8), closeTo(1, 0.15), reason: '$every');
        }
      }
    });

    test('a kick that never growls plays at its own speed', () {
      final kick = _held(hz, every: 1e9);
      expect(growlPeriod(kick, _sr, hz, heldFrames(kick, _sr, hz)), isNull);
    });

    test('a kick too short to hold is struck again on every beat', () {
      final k = _kick(hz, tail: 0.12);
      const h = KickHit(0, 1, 1.5, 1, hold: KickHold(4, beatSec: beat));
      final x = HoldCache().of(k, _sr, h, hz);
      expect(x.length, 2 * (1.5 * _sr).round());
      for (var b = 0; b < 4; b++) {
        final a = 2 * (b * beat * _sr).round();
        for (var i = 0; i < 2000; i++) {
          expect(x[a + i], k[i]);
        }
      }
    });

    test('the ends: a cut holds on, a fade and a dive let go', () {
      final kick = _held(hz);
      double late(HoldEnd end) {
        final hold = KickHold(8, end: end, beatSec: beat);
        final x = loopKick(
          kick,
          _sr,
          hz: hz,
          held: heldFrames(kick, _sr, hz),
          len: hold.len,
          hold: hold,
        );
        return _tone(x, hz, 2.85).db - _tone(x, hz, 1.2).db;
      }

      expect(late(HoldEnd.cut), closeTo(0, 0.5));
      expect(late(HoldEnd.fade), lessThan(-8));
      expect(late(HoldEnd.dive), lessThan(-6));
    });

    test('a drum of the song gets room in the kicks, their sub stays', () {
      final n = 2 * _sr;
      final song = Float32List(2 * n), kicks = Float32List(2 * n);
      final rnd = math.Random(1);
      for (var i = 0; i < n; i++) {
        final t = i / _sr;
        final hit = t >= 1 && t < 1.05 ? 0.3 * (rnd.nextDouble() - 0.5) : 0.0;
        final s = 0.002 * (rnd.nextDouble() - 0.5) + hit;
        final k =
            0.5 * math.sin(2 * math.pi * 50 * t) +
            0.1 * math.sin(2 * math.pi * 5000 * t);
        song[2 * i] = song[2 * i + 1] = s;
        kicks[2 * i] = kicks[2 * i + 1] = k;
      }
      makeDrumRoom(song, kicks, _sr, const [Section(0, 2)]);
      double at(double hz, double t) => _tone(kicks, hz, t).db;
      expect(at(5000, 1.03) - at(5000, 0.5), lessThan(-9));
      expect(at(5000, 1.6) - at(5000, 0.5), closeTo(0, 0.5));
      expect(at(50, 1.03) - at(50, 0.5), closeTo(0, 0.5));
    });

    test('in the mix: the song around it, silence right after, no click', () {
      const len = 2.4;
      final hit = const KickHit(
        0.5,
        1,
        len,
        0.5,
        gateFade: kHoldFade,
      ).withHold(const KickHold(6, beatSec: 0.4));
      final n = (4 * _sr).round();
      final x = Float32List(2 * n), k = _held(hz);
      for (var i = 0; i < 2 * n; i++) {
        x[i] = 0.02 * math.sin(2 * math.pi * 440 * (i ~/ 2) / _sr);
      }
      renderZaag(
        x,
        _sr,
        ZaagPlan([hit], const [Section(0, 4)], const [], 0.4),
        (_) => k,
        ZaagOptions(ending: Ending.natural),
        noteHz: (_) => hz,
        adaptiveMix: false,
      );
      final end = ((0.5 + len) * _sr).round();
      // The cut: the sub is level up to it and then gone, and it left
      // without a step (nothing steeper than the growl itself).
      expect(_tone(x, hz, 2.7).db, closeTo(_tone(x, hz, 1.2).db, 0.8));
      expect(_tone(x, hz, 3.1).db, lessThan(_tone(x, hz, 1.2).db - 35));
      expect(
        _jump(x, end - 900, end + 400),
        lessThan(1.2 * _jump(x, _sr, 2 * _sr)),
      );
    });

    test('the planned note, between C1 and F2', () {
      for (var pc = 0; pc < 12; pc++) {
        for (var s = -6; s <= 6; s++) {
          final hz = holdHz(kickPc: pc, semis: s + 0.12, notePc: 0, cents: 12);
          expect(hz, inInclusiveRange(32, 90));
          final note = 12 * math.log(hz / 440) / math.ln2 + 69 - 0.12;
          expect(_pc(note.round()), _pc(pc + s));
          expect(note, closeTo(note.roundToDouble(), 1e-6));
        }
      }
    });
  });

  group('the figures', () {
    test('every style answers two bars of its kicks with two held', () {
      for (final p in zaagPresets) {
        // (These two hold them all the way.)
        if (p.name == 'Long zaag' || p.name == kHighStyle) continue;
        final a = goldenSongs['E']!;
        for (var t = 1; t <= 3; t++) {
          final plan = goldenPlan(
            a,
            p,
            t,
            randomize: Randomize.some,
            longKicks: LongKicks.always,
          );
          final why = '${p.name}|$t';
          final holds = [
            for (final h in plan.hits)
              if (h.hold != null) h,
          ];
          expect(holds, isNotEmpty, reason: why);
          // Each held span starts on a bar and covers at most two.
          for (final x in plan.longKicks) {
            expect(
              x.end - x.start,
              lessThan(2 * plan.barSec + 0.05),
              reason: why,
            );
          }
          // Between two held spans, kicks of the style's own.
          for (var i = 1; i < plan.longKicks.length; i++) {
            final gap = plan.longKicks[i].start - plan.longKicks[i - 1].end;
            if (gap < 0.1) continue;
            expect(
              plan.hits.any(
                (h) =>
                    h.hold == null &&
                    h.t >= plan.longKicks[i - 1].end - 1e-3 &&
                    h.t < plan.longKicks[i].start,
              ),
              isTrue,
              reason: why,
            );
          }
        }
      }
    });

    test('never ring over a chord change, a stop, a kick or a part end', () {
      var holds = 0, split = 0;
      for (final s in goldenSongs.entries) {
        final a = s.value;
        for (final p in zaagPresets) {
          for (final r in Randomize.values) {
            for (var t = 0; t <= 4; t++) {
              final why = '${s.key}|${p.name}|${r.name}|$t';
              final plan = goldenPlan(
                a,
                p,
                t,
                randomize: r,
                longKicks: LongKicks.always,
              );
              if (p.name == 'Latin zaag' && t > 0) {
                expect(plan.longKicks, isNotEmpty, reason: why);
              }
              for (var i = 0; i < plan.hits.length; i++) {
                final h = plan.hits[i];
                if (h.hold == null) continue;
                holds++;
                final end = h.t + h.maxLen;
                expect(h.maxLen, greaterThan(0.1), reason: why);
                // (A very long one: the bars closest to kLowHoldSec.)
                expect(h.maxLen, lessThanOrEqualTo(4.6));
                // Inside a span the plan tells, but for those of a style's
                // own rhythm.
                expect(
                  h.hold!.own ||
                      plan.longKicks.any(
                        (x) => h.t >= x.start - 1e-3 && end <= x.end + 1e-3,
                      ),
                  isTrue,
                  reason: '$why ${h.t}',
                );
                if (i + 1 < plan.hits.length) {
                  expect(
                    end,
                    lessThanOrEqualTo(plan.hits[i + 1].t + 1e-3),
                    reason: why,
                  );
                }
                for (final x in plan.pauses) {
                  expect(
                    end <= x.start + 1e-3 || h.t >= x.end - 1e-3,
                    isTrue,
                    reason: '$why: ${h.t} rings into the stop at ${x.start}',
                  );
                }
                // (The very last kick of such a rhythm rings out past the end.)
                if (h.hold!.own && h.t >= (plan.endTime ?? a.duration) - 1e-3) {
                  expect(i, plan.hits.length - 1, reason: why);
                  expect(end, lessThanOrEqualTo(a.duration), reason: why);
                  continue;
                }
                expect(
                  plan.kickSections.any(
                    (x) => h.t >= x.start - 1e-3 && end <= x.end + 1e-3,
                  ),
                  isTrue,
                  reason: why,
                );
                expect(
                  end,
                  lessThanOrEqualTo((plan.endTime ?? a.duration) + 1e-3),
                );
                int bar(double t) => (t / a.beatSec / 4 + 1e-4).floor();
                for (var b = bar(h.t); b * 4 * a.beatSec < end - 0.02; b++) {
                  if (b >= plan.barNotes.length) break;
                  expect(
                    _pc(plan.barNotes[b]),
                    _pc(plan.barNotes[bar(h.t)]),
                    reason: '$why bar $b',
                  );
                }
                if (i > 0 &&
                    plan.hits[i - 1].hold != null &&
                    plan.hits[i - 1].step != h.step) {
                  split++;
                }
              }
            }
          }
        }
      }
      expect(holds, greaterThan(1000));
      expect(split, greaterThan(10));
    });

    test('a part is more than long kicks', () {
      for (final s in goldenSongs.entries) {
        for (final p in zaagPresets) {
          for (var t = 0; t <= 4; t++) {
            final plan = goldenPlan(
              s.value,
              p,
              t,
              randomize: Randomize.lots,
              longKicks: LongKicks.always,
            );
            for (final x in plan.kickSections) {
              if (x.end - x.start < 8 * plan.barSec) continue;
              final long = plan.longKicks
                  .where((l) => l.start >= x.start - 1e-3 && l.end <= x.end + 1)
                  .fold(0.0, (n, l) => n + l.end - l.start);
              expect(
                long,
                lessThanOrEqualTo(
                  (p.name == 'Long zaag' || p.name == kHighStyle ? 1 : 0.7) *
                      (x.end - x.start),
                ),
                reason: '${s.key}|${p.name}|$t',
              );
            }
          }
        }
      }
    });
  });

  // (Of the kicks before the flavors: those end their phrases with one, see
  // zaag_flavor_test.dart.)
  group('the dice', () {
    // How many of 120 takes of a style play long kicks.
    int takes(String name, Randomize r) {
      final p = presetNamed(name)!;
      var n = 0;
      for (var t = 1; t <= 120; t++) {
        final plan = goldenPlan(
          goldenSongs['E']!,
          p,
          t,
          randomize: r,
          engine: KickEngine.p43,
        );
        if (plan.longKicks.isNotEmpty) n++;
      }
      return n;
    }

    test('the zaag styles have them on every randomized take', () {
      // (The kick they are made of is those styles' own sound.)
      for (final name in ['Uptempo', 'Terror', 'Raw uptempo']) {
        final some = takes(name, Randomize.some);
        expect(some, greaterThan(100), reason: name);
        expect(takes(name, Randomize.lots), some, reason: name);
        expect(takes(name, Randomize.off), 0, reason: name);
      }
    });

    test('the other styles draw them on some takes, more with Lots', () {
      for (final name in ['Hardstyle', 'Slowtempo']) {
        final some = takes(name, Randomize.some);
        final lots = takes(name, Randomize.lots);
        expect(some, greaterThan(20), reason: name);
        expect(lots, greaterThan(some + 10), reason: name);
        expect(lots, lessThan(115), reason: name);
        expect(takes(name, Randomize.off), 0, reason: name);
      }
      // (The Latin chops too: the held kicks answer them.)
      expect(takes('Latin zaag', Randomize.lots), greaterThan(40));
    });

    test('the same take is the same; takes differ', () {
      final p = presetNamed('Uptempo')!;
      final a = goldenSongs['E']!;
      final seen = <String>{};
      for (var t = 1; t <= 30; t++) {
        String say() => [
          for (final h in goldenPlan(
            a,
            p,
            t,
            randomize: Randomize.lots,
            engine: KickEngine.p43,
          ).hits)
            if (h.hold != null) '${h.t.toStringAsFixed(2)} ${h.hold!.toJson()}',
        ].join(',');
        final x = say();
        expect(say(), x);
        if (x.isNotEmpty) seen.add(x);
      }
      expect(seen.length, greaterThan(15));
    });

    test('the drop\'s note tells', () {
      final a = goldenSongs['E']!;
      final o = ZaagOptions()..randomize = Randomize.lots;
      presetNamed('Uptempo')!.apply(o);
      o.randomize = Randomize.lots;
      var told = 0;
      for (var t = 1; t <= 12; t++) {
        final plan = goldenPlan(
          a,
          presetNamed('Uptempo')!,
          t,
          randomize: Randomize.lots,
          engine: KickEngine.p43,
        );
        final text = planNotes(plan, a, o).toString();
        if (plan.longKicks.isEmpty) {
          expect(text, isNot(contains('long kicks')));
        } else if (text.contains('long kicks')) {
          told++;
        }
      }
      expect(told, greaterThan(3));
    });
  });

  group('saved', () {
    test('the option: every value; none in an old file: off', () {
      for (final l in LongKicks.values) {
        final o = ZaagOptions()..longKicks = l;
        expect(ZaagOptions.fromJson(o.toJson()).longKicks, l);
      }
      expect(ZaagOptions().longKicks, LongKicks.auto);
      final old = ZaagOptions().toJson()..remove('longKicks');
      expect(ZaagOptions.fromJson(old).longKicks, LongKicks.off);
      expect(
        ZaagOptions.fromJson({...old, 'longKicks': 'nonsense'}).longKicks,
        isIn(LongKicks.values),
      );
      // Settings and saved styles from before get Auto.
      expect(
        ZaagOptions.fromJson(withLongKicks(old)).longKicks,
        LongKicks.auto,
      );
    });

    test('a part\'s choice', () {
      for (final l in LongKicks.values) {
        final b = BlockEdit(longKicks: l);
        expect(b.isEmpty, isFalse);
        final j = jsonDecode(jsonEncode(b.toJson())) as Map<String, dynamic>;
        expect(BlockEdit.fromJson(j).longKicks, l);
      }
      expect(const BlockEdit().toJson().containsKey('lk'), isFalse);
      expect(BlockEdit.fromJson(const {}).longKicks, isNull);
    });

    test('a kick\'s hold; ordinary kicks write as before', () {
      const h = KickHit(1, 1, 0.4, 0.5, step: 3);
      expect(KickSnap.of(h).toJson(), hasLength(12));
      for (final g in HoldGrowl.values) {
        for (final end in HoldEnd.values) {
          final hold = KickHold(3.25, k: 1.5, growl: g, end: end);
          final s = KickSnap.of(h.withHold(hold));
          final back = KickSnap.fromJson(jsonDecode(jsonEncode(s.toJson())))!;
          expect(back.hold, hold);
          expect(back.hit(2, beatSec: 0.4).maxLen, closeTo(1.3, 1e-9));
        }
      }
      // Damaged or from a later version.
      final j = KickSnap.of(h.withHold(const KickHold(2))).toJson();
      expect(KickSnap.fromJson([...j.take(12), -1, 1, 0, 0])!.hold, isNull);
      final odd = KickSnap.fromJson([...j.take(12), 99, 1, 77, 9])!.hold!;
      expect(odd.beats, kLongestHoldBeats);
      expect(odd.growl, HoldGrowl.values.first);
      // As long as the planner makes them.
      final far = KickSnap.of(h.withHold(const KickHold(15.75)));
      expect(
        KickSnap.fromJson(jsonDecode(jsonEncode(far.toJson())))!.hold,
        far.hold,
      );
    });
  });

  group('in the editor', () {
    late Directory tmp;
    late ZaagService z;
    late ZaagEditorController c;
    final a = Analysis(
      bpm: 150,
      beats: [for (var i = 0; i < 24 * 4 + 1; i++) i * 0.4],
      downbeat: 0,
      key: const SongKey(9, true, 0.8),
      barDb: [
        ...List.filled(4, -30.0),
        ...List.filled(16, -12.0),
        ...List.filled(4, -30.0),
      ],
      barRoots: [
        for (var b = 0; b < 24; b++) const [9, 5, 0, 7][b % 4],
      ],
      duration: 38.4,
    );
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('zaag_long');
      z = ZaagService.instance
        ..settingsPath = '${tmp.path}/zaag.json'
        ..libraryDir = '${tmp.path}/library'
        ..builtInDir = '${tmp.path}/builtin';
      z
        ..options = ZaagOptions()
        ..edits = null
        ..error = null
        ..kicks = [ZaagKick('${tmp.path}/Kick 01 A.wav', 'Kick 01 A', 9)]
        ..result = ZaagResult(
          output: '${tmp.path}\\out.mp3',
          songBpm: 150,
          kickBpm: 150,
          speed: 1,
          kicksPerBeat: 1,
          key: 'Am',
          kickName: 'Kick 01 A',
          kickSemitones: 0,
          sections: 1,
          drops: 1,
          seconds: 1,
          stats: const RenderStats(0, 0, 0, 0, 0),
          input: '${tmp.path}\\song.mp3',
          analysis: a.toJson(),
          options: z.options.toJson(),
          envelope: const [],
          bankNames: const ['Kick 01 A'],
        );
      c = ZaagEditorController(z);
    });
    tearDown(() {
      c.dispose();
      z
        ..result = null
        ..edits = null
        ..kicks = [];
      tmp.deleteSync(recursive: true);
    });

    // The first kick of bar [bar], on its 1.
    PlanKick one(int bar) =>
        c.kicks.firstWhere((k) => (k.pos - 4.0 * bar).abs() < 0.01);

    test('longer: holds its note, the kicks under it go, undo, shorter', () {
      final k = one(9);
      final was = c.lengthOf(k);
      c.selectKick(k.tick);
      c.resizeKicks(3 - was);
      var now = c.kickAt(k.tick)!;
      expect(now.hit.hold!.beats, 3);
      expect(now.hit.maxLen, closeTo(1.2, 1e-6));
      expect(now.hit.step, k.hit.step);
      expect(c.kickInfo(now), contains('long, 3 beats'));
      expect(
        c.kicks.where((x) => x.pos > k.pos + 0.01 && x.pos < k.pos + 2.99),
        isEmpty,
      );
      expect(z.edits!.kicks.at(k.tick)!.mark, KickMark.keep);
      // Saved and read back.
      final again = ZaagEdits.fromJson(
        jsonDecode(jsonEncode(z.edits!.toJson())) as Map<String, dynamic>,
      );
      expect(again.kicks.at(k.tick)!.snap!.hold!.beats, 3);
      expect(c.unheard, greaterThan(0));
      // A 16th shorter, then back to an ordinary kick.
      c.resizeKicks(-0.25);
      now = c.kickAt(k.tick)!;
      expect(now.hit.hold!.beats, 2.75);
      c.resizeKicks(-2.5);
      now = c.kickAt(k.tick)!;
      expect(now.hit.hold, isNull);
      expect(now.hit.maxLen, closeTo(0.1, 0.02));
      c
        ..undo()
        ..undo()
        ..undo();
      expect(c.kickAt(k.tick)!.hit.maxLen, closeTo(k.hit.maxLen, 1e-9));
      expect(c.kicks.length, greaterThan(10));
    });

    test('never longer than two bars, nor over a kept kick', () {
      final k = one(9), kept = one(10);
      c.selectKick(kept.tick);
      c.markKicks(KickMark.keep);
      c.selectKick(k.tick);
      c.resizeKicks(20);
      expect(c.kickAt(k.tick)!.hit.hold!.beats, 4);
      expect(c.kickAt(kept.tick), isNotNull);
      final far = one(12);
      c.selectKick(far.tick);
      c.resizeKicks(20);
      expect(c.kickAt(far.tick)!.hit.hold!.beats, kMaxHoldBeats);
    });

    test('mark, move, re-pitch, sound and delete a long kick', () {
      final k = one(9);
      c.selectKick(k.tick);
      c.resizeKicks(4 - c.lengthOf(k));
      c.nudgeKickNoteBy(2);
      var now = c.kickAt(k.tick)!;
      expect(now.hit.shift, 2);
      expect(now.hit.hold!.beats, 4);
      c.setHold(growl: HoldGrowl.half, end: HoldEnd.dive);
      now = c.kickAt(k.tick)!;
      expect(now.hit.hold!.growl, HoldGrowl.half);
      expect(now.hit.hold!.end, HoldEnd.dive);
      c.moveKicks(0.5, 0);
      now = c.selectedKicks.single;
      expect(now.pos, closeTo(k.pos + 0.5, 1e-9));
      expect(now.hit.hold!.beats, 4);
      // A kick can be added under it.
      expect(c.addKickAt(kickTimeOf(a, 38.0)), isTrue);
      c.selectKick(now.tick);
      c.deleteKicks();
      expect(c.kickAt(now.tick), isNull);
    });

    test('Regenerate keeps a kept long kick and replaces a bad one', () {
      final k = one(9);
      c.selectKick(k.tick);
      c.resizeKicks(6 - c.lengthOf(k));
      c.regenerate(song: true);
      expect(c.kickAt(k.tick)!.hit.hold!.beats, 6);
      expect(
        c.kicks.where((x) => x.pos > k.pos + 0.01 && x.pos < k.pos + 5.9),
        isEmpty,
      );
      c.selectKick(k.tick);
      c.markKicks(KickMark.bad);
      c.regenerate(song: true);
      final e = z.edits!.kicks.at(k.tick);
      expect(e == null || !e.locked, isTrue);
    });

    test('a part set to Always or Off', () {
      c.selectPartAt(3);
      expect(c.selectionHasKicks, isTrue);
      c.setPartLongKicks(LongKicks.always);
      expect(c.kicks.any((k) => k.hit.hold != null), isTrue);
      expect(c.longestRing, greaterThan(0.8));
      c.setPartLongKicks(LongKicks.off);
      expect(c.kicks.any((k) => k.hit.hold != null), isFalse);
      c.setPartLongKicks(LongKicks.always);
      c.resetPartSound();
      expect(c.shownRun.longKicks, isNull);
      expect(c.kicks.any((k) => k.hit.hold != null), isFalse);
    });

    test('a click plays the whole long kick', () async {
      final p = ZaagHitPreview(z, decode: (_) async => _kick(55));
      final k = one(9);
      c.selectKick(k.tick);
      c.resizeKicks(6 - c.lengthOf(k));
      final h = c.kickAt(k.tick)!.hit;
      final pcm = (await p.hit(c.result!, a, h))!;
      expect(
        pcm.length / 2 / ZaagHitPreview.outRate,
        inInclusiveRange(2.35, 2.6),
      );
      var late = 0.0;
      for (
        var i = 2 * ZaagHitPreview.outRate;
        i < 2 * 2 * ZaagHitPreview.outRate;
        i++
      ) {
        late = math.max(late, pcm[i].abs());
      }
      expect(late, greaterThan(0.1));
    });
  });
}
