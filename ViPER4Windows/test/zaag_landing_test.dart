// The landing of an edit ([Landing.home]), the kicks of the breaks on the
// song's chords, and the tight short kicks ([ShortKicks.tight]).

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_figures.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_kick_tekk.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_tune.dart';

import 'zaag_plan_checks.dart';

/// A song on G Eb Ab D, read as Eb major: it comes home to G. [tail]: it
/// plays on after its last loud part, [last] bars long.
Analysis _song({bool tail = false, int last = 16}) {
  final db = [
    ...List.filled(8, -26.0),
    ...List.filled(16, -10.0),
    ...List.filled(8, -20.0),
    ...List.filled(last, -10.0),
    if (tail) ...List.filled(8, -26.0),
  ];
  const roots = [7, 3, 8, 2];
  const beat = 0.5;
  return Analysis(
    bpm: 120,
    beats: [for (var i = 0; i <= 4 * db.length; i++) i * beat],
    downbeat: 0,
    key: const SongKey(3, false, 0.9),
    barDb: db,
    barLowDb: [for (final d in db) d - 2],
    barRoots: [for (var b = 0; b < db.length; b++) roots[b % 4]],
    barRootConf: List.filled(db.length, 0.9),
    barTopPcs: [
      for (var b = 0; b < db.length; b++)
        const [
          [7, 10, 2],
          [3, 7, 10],
          [8, 0, 3],
          [2, 9, 7],
        ][b % 4],
    ],
    duration: 4 * db.length * beat,
  );
}

ZaagOptions _o(String style, {bool on = true}) {
  final o = preset(style)
    ..dropMoves = DropMoves.on
    ..stepUp = StepUp.beforeDrops;
  if (on) {
    o
      ..landing = Landing.home
      ..shortKicks = ShortKicks.tight;
  }
  return o;
}

Analysis scaled(Analysis a, ZaagOptions o) {
  final tp = tempoPlanFor(a.bpm, o);
  return a.scaled(
    tp.speed,
    semitones: tp.semitones.round(),
    pitchRatio: o.pitchWithSpeed ? tp.speed : null,
  );
}

int _pc(Analysis a, KickHit h) =>
    ((a.key.root + h.step + h.rise + h.shift) % 12 + 12) % 12;

void main() {
  setUpAll(() {
    final d = zaagTempDir('zaag_landing_');
    ZaagService.instance
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
  });

  test('home is the note the chords lead to, not only the key', () {
    expect(homeNote(_song()), 7);
    // A song in its key stays there.
    final a = steadySong(120, List.filled(32, -10.0));
    expect(homeNote(a), a.key.root);
  });

  test('the last part lands on one long kick, at home where it can', () {
    var ranOut = 0;
    for (final style in presetLibrary().keys) {
      final o = _o(style)..ending = Ending.natural;
      final a = scaled(_song(), o);
      for (var take = 0; take < 4; take++) {
        final p = planFor(_song(), o, take: take);
        final why = '$style take $take';
        expect(p.land, isNotNull, reason: why);
        final last = p.hits.last;
        expect(last.t, closeTo(p.land!.t, 1e-6), reason: why);
        if (p.endsOnKick) {
          ranOut++;
          expect(p.land!.t, closeTo(p.endTime!, 1e-6), reason: why);
          expect(p.land!.pc, homeNote(a), reason: why);
        }
        expect(last.hold, isNotNull, reason: why);
        expect(_pc(a, last), p.land!.pc, reason: why);
        expect(last.maxLen, greaterThan(1), reason: why);
        expect(
          last.t + last.maxLen,
          lessThanOrEqualTo(a.duration + 1e-6),
          reason: why,
        );
      }
    }
    expect(ranOut, greaterThan(0));
  });

  test('it lands in the octave of the last whole kick, and a chopped bar is no '
      'long kick', () {
    var low = 0, chopped = 0;
    for (var take = 1; take <= 24; take++) {
      final p = planFor(
        _song(),
        _o('Latin zaag')
          ..ending = Ending.natural
          ..longKicks = LongKicks.always
          ..highZaag = HighZaag.lots,
        take: take,
      );
      final t = p.land!.t, land = p.hits.last;
      expect(land.t, closeTo(t, 1e-6));
      final like = p.hits.lastWhere(
        (h) => h.t < t - 0.01 && h.hold == null && h.gate <= 0 && h.hp == 0,
      );
      expect(land.low, like.low, reason: 'take $take');
      if (land.low) low++;

      // (The part ends two bars or three after a chopped one.)
      final q = planFor(
        _song(last: take.isEven ? 15 : 14),
        before44(_o('Uptempo'))
          ..ending = Ending.natural
          ..longKicks = LongKicks.off
          ..kickChops = KickChops.lots,
        take: take,
      );
      final end = q.land!.t;
      Iterable<KickHit> held(double from) =>
          q.hits.where((h) => h.hold != null && h.t > from && h.t < end - 0.01);
      if (held(end - 3 * q.barSec).isEmpty) continue;
      // The figure of the short kicks, though a kick stuttered before it.
      chopped++;
      expect(held(end - q.barSec - 0.01), isEmpty, reason: 'take $take');
    }
    expect(low, greaterThan(5));
    expect(chopped, greaterThan(1));
  });

  test('a song that plays on keeps its own end', () {
    final o = _o('Uptempo')..ending = Ending.natural;
    final p = planFor(_song(tail: true), o);
    expect(p.endsOnKick, isFalse);
    expect(p.endTime, isNull);
  });

  test('kicks in the breaks stay on the root and fifth of the bar', () {
    for (final style in presetLibrary().keys) {
      final o = _o(style);
      final a = scaled(_song(), o);
      for (var take = 0; take < 4; take++) {
        final p = planFor(_song(), o, take: take);
        for (final h in p.hits) {
          if (p.kickSections.any(
            (s) => h.t >= s.start - 0.02 && h.t < s.end + 0.02,
          )) {
            continue;
          }
          // (One that rings through the gap before a drop is on the note of
          // the drop: no song plays there.)
          if (p.pauses.any(
            (x) => x.cutMusic && h.t > x.start - 1e-3 && h.t < x.end - 1e-3,
          )) {
            continue;
          }
          // (And so are the last two of them, in the last half of a beat.)
          if (ownKicks[style]?.intoDrop != null &&
              p.kickSections.any(
                (s) =>
                    h.t < s.start &&
                    h.t > s.start - 0.51 * p.kickBeat &&
                    h.step == p.hits.firstWhere((x) => x.t >= s.start).step,
              )) {
            continue;
          }
          var bar = 0;
          while (bar < a.bars - 1 && a.barStart(bar + 1) <= h.t + 0.02) {
            bar++;
          }
          expect(
            kickFit(a, bar, _pc(a, h)),
            greaterThan(-0.15),
            reason: '$style take $take at ${h.t}: ${_pc(a, h)} in bar $bar',
          );
        }
      }
    }
  });

  test('tight: every short kick ends before the next one', () {
    for (final style in presetLibrary().keys) {
      final p = planFor(_song(), before44(_o(style)));
      // (The tekk beat has no air in it, see zaag_kick_tekk_test.)
      if (isTekkStyle(style)) continue;
      for (var i = 0; i + 1 < p.hits.length; i++) {
        final h = p.hits[i];
        if (h.hold != null || h.gate > 0) continue;
        final room = p.hits[i + 1].t - h.t;
        expect(h.maxLen, lessThanOrEqualTo(0.77 * room), reason: style);
        expect(h.maxLen, greaterThan(0), reason: style);
      }
    }
    expect(tightLen('Latin zaag', 0.545, 0.545), closeTo(0.196, 0.001));
    expect(
      tightLen('Hardstyle', 0.4, 0.4),
      greaterThan(tightLen('Latin zaag', 0.4, 0.4)),
    );
  });

  test('off: the plan as it has been', () {
    for (final style in ['Uptempo', 'Long zaag', 'Latin Growl']) {
      final p = planFor(_song(), _o(style, on: false)..ending = Ending.natural);
      expect(p.land, isNull);
      expect(p.endsOnKick, isFalse);
    }
    final old = ZaagOptions().toJson()
      ..remove('landing')
      ..remove('shortKicks');
    expect(ZaagOptions.fromJson(old).landing, Landing.off);
    expect(ZaagOptions.fromJson(old).shortKicks, ShortKicks.full);
  });

  test('the tune ends on the landing note', () {
    final a = _song();
    for (var seed = 0; seed < 12; seed++) {
      final t = writeTune(
        a: a,
        parts: const [(32, 47)],
        style: tuneStyle('Uptempo'),
        low: 65,
        seed: seed,
        chord: (b, beat) => tuneChord(a, b, a.barRoots[b]),
        land: (47, 7),
      );
      expect(t.last.bar, 47);
      expect(t.last.beat, 0);
      expect(t.last.midi % 12, 7);
    }
  });
}
