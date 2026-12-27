// Where the high long kicks and the chops play: in phrases that stay inside
// their bars and end before the next kick, on notes of the key, the struck
// and the held kick of a phrase in one octave; some of them in every style,
// none with both settings off, and the same take is the same.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_hit_preview.dart'
    show placeHit;
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_dj.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_figures.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_kick_tekk.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart' show scaleOf;
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart'
    show KickMelody, RemixFlavor;
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

import 'zaag_golden_test.dart' show goldenSongs;
import 'zaag_plan_checks.dart' show beforeFast;

/// The plan of [style] on [a], as the app makes it.
ZaagPlan _plan(
  Analysis a,
  String style,
  int take, {
  HighZaag high = HighZaag.some,
  KickChops chops = KickChops.some,
  Randomize randomize = Randomize.some,
  LongKicks? longKicks,
  ZaagEdits? edits,
  DjEdges? dj,
  KickEngine engine = kMainKickEngine,
  bool slow = false,
}) {
  final o = ZaagOptions();
  presetNamed(style)!.apply(o);
  if (slow) beforeFast(o);
  o
    ..kickEngine = engine
    ..randomize = randomize
    ..kickFinish = KickFinish.studio
    ..dropMoves = DropMoves.on
    ..stepUp = StepUp.beforeDrops
    ..landing = Landing.home
    ..shortKicks = ShortKicks.tight
    ..highZaag = high
    ..kickChops = chops
    ..djMode = dj != null;
  if (longKicks != null) o.longKicks = longKicks;
  return _planOf(a, o, take, edits: edits, dj: dj);
}

ZaagPlan _planOf(
  Analysis a,
  ZaagOptions o,
  int take, {
  ZaagEdits? edits,
  DjEdges? dj,
  List<ZaagOptions>? mix,
}) => planKicks(
  a,
  tempoPlanFor(a.bpm, o).kickRatio,
  o,
  mix: mix ?? (o.switchUp ? switchUpStyles(o, take) : const []),
  edits: edits,
  take: take,
  styleLib: presetLibrary(),
  dj: dj,
);

/// A song in minor on [root] at [bpm], its chords in [steps] over it.
Analysis _songOn(
  int root,
  List<double> barDb, {
  double bpm = 150,
  List<int> steps = const [0, 5, 3, 7],
}) {
  final beats = [for (var i = 0; i < barDb.length * 4 + 1; i++) i * 60 / bpm];
  return Analysis(
    bpm: bpm,
    beats: beats,
    downbeat: 0,
    key: SongKey(root, true, 0.8),
    barDb: barDb,
    barRoots: [
      for (var b = 0; b < barDb.length; b++)
        (root + steps[b % steps.length]) % 12,
    ],
    duration: beats.last,
  );
}

/// Quiet, loud, quiet, loud, quiet, loud.
final _threeDrops = [
  ...List.filled(8, -30.0),
  ...List.filled(16, -12.0),
  ...List.filled(8, -26.0),
  ...List.filled(16, -12.0),
  ...List.filled(8, -26.0),
  ...List.filled(24, -12.0),
];

bool _sings(KickHit h) => h.hold != null && h.hold!.high != HighTone.none;
bool _chop(KickHit h) => h.gate > 0 && h.gateFade == kChopFade && h.lift;

/// The note of [h] (C1 = 0) as the app plays it, struck or held: the
/// built-in kicks are made on F1.
double _note(Analysis a, KickHit h) {
  final note = (a.key.root + h.step + 24) % 12;
  final semis = kickSemis(
    kickPc: 5,
    notePc: note,
    pitchShift: 0,
    h: h,
    homePc: a.key.root,
  );
  if (h.hold == null) return 5 + semis;
  var n = holdHz(kickPc: 5, semis: semis, notePc: 0, cents: 0);
  while (n > (h.hold!.end == HoldEnd.stutter ? 90 : 74)) {
    n /= 2; // (as [HoldCache] does)
  }
  var s = 0.0;
  for (var hz = 32.7032; hz < n * 0.999; hz *= 1.0594630943592953) {
    s++;
  }
  return s;
}

void main() {
  test('High zaag sings in every long kick, on a note of the key', () {
    var sung = 0, coloured = 0;
    final tones = <HighTone>{};
    final songs = {
      ...goldenSongs,
      'minor': _songOn(11, _threeDrops),
      'other': _songOn(2, _threeDrops, steps: const [0, 8, 3, 10]),
    };
    for (final s in songs.entries) {
      final a = s.value;
      for (var t = 1; t <= 8; t++) {
        final p = _plan(a, kHighStyle, t);
        final why = '${s.key}|$t';
        expect(p.longKicks, isNotEmpty, reason: why);
        for (final h in p.hits) {
          if (h.hold == null) continue;
          if (h.hold!.end == HoldEnd.stutter) {
            expect(h.hold!.high, HighTone.none, reason: why);
            continue;
          }
          // (Outside the phrases: the landing, and the kicks the drop moves
          // hold.)
          if (!p.figures.any(
            (f) => h.t > f.start - 1e-3 && h.t < f.end - 1e-3,
          )) {
            continue;
          }
          expect(_sings(h), isTrue, reason: '$why at ${h.t}');
          sung++;
          // The kick's root or fifth, or a note of the bar's key.
          final over = overtoneStep(h.hold!.at.round());
          if (over != 0 && over != 7) {
            coloured++;
            final k = a.keyAt((h.t / (4 * a.beatSec) + 1e-3).floor());
            expect(
              scaleOf(k.root, k.minor),
              contains((a.key.root + h.step + over) % 12),
              reason: '$why at ${h.t}',
            );
          }
          tones.add(h.hold!.high);
          final hz = 32.7032 * _pow2(_note(a, h) / 12);
          expect(
            h.hold!.at * hz,
            inInclusiveRange(0.97 * kHighLow, 1.06 * kHighTop),
            reason: '$why at ${h.t}',
          );
        }
      }
    }
    expect(sung, greaterThan(400));
    expect(coloured, greaterThan(40));
    expect(tones, {HighTone.ring, HighTone.cry, HighTone.open});
  });

  test('a phrase: nothing runs into the next kick, a stop or the end', () {
    var chops = 0;
    for (final s in goldenSongs.entries) {
      final a = s.value;
      for (final style in [
        kHighStyle,
        'Long zaag',
        'Uptempo',
        'Raw uptempo',
        'Hardstyle',
        'Frenchcore',
        'Latin Growl',
        'Switch-up',
      ]) {
        for (var t = 1; t <= 5; t++) {
          final p = _plan(
            a,
            style,
            t,
            high: HighZaag.lots,
            chops: KickChops.lots,
            longKicks: LongKicks.always,
          );
          final why = '${s.key}|$style|$t';
          for (var i = 0; i < p.hits.length; i++) {
            final h = p.hits[i];
            if (!_sings(h) && !_chop(h)) continue;
            final len = h.gate > 0 ? h.gate : h.maxLen;
            expect(len, greaterThan(0.03), reason: why);
            if (i + 1 < p.hits.length) {
              expect(
                h.t + len,
                lessThanOrEqualTo(p.hits[i + 1].t + 2e-3),
                reason: '$why at ${h.t}',
              );
            }
            for (final x in p.pauses) {
              if (!x.cutKicks) continue;
              expect(
                h.t + len <= x.start + 2e-3 || h.t >= x.end - 2e-3,
                isTrue,
                reason: '$why: ${h.t} rings into the stop at ${x.start}',
              );
            }
            expect(
              h.t + len,
              lessThanOrEqualTo((p.endTime ?? a.duration) + 2e-3),
              reason: why,
            );
            if (!_chop(h)) continue;
            chops++;
            expect(h.hold, isNull, reason: why);
            // On the kick grid's 16ths.
            final at = h.t / p.kickBeat * 4;
            expect(at, closeTo(at.roundToDouble(), 0.05), reason: why);
          }
        }
      }
    }
    expect(chops, greaterThan(500));
  });

  test('the plan says where the phrases are', () {
    for (final s in goldenSongs.entries) {
      for (final style in [kHighStyle, 'Uptempo', 'Latin Growl']) {
        for (var t = 1; t <= 4; t++) {
          final p = _plan(
            s.value,
            style,
            t,
            high: HighZaag.lots,
            longKicks: LongKicks.always,
          );
          final why = '${s.key}|$style|$t';
          bool within(double at) =>
              p.figures.any((f) => at > f.start - 1e-3 && at < f.end - 1e-3);
          for (var i = 0; i < p.figures.length; i++) {
            final f = p.figures[i];
            expect(f.end, greaterThan(f.start), reason: why);
            if (i > 0) {
              expect(
                f.start,
                greaterThan(p.figures[i - 1].end - 1e-3),
                reason: why,
              );
            }
          }
          for (final h in p.hits) {
            if (_chop(h)) expect(within(h.t), isTrue, reason: '$why ${h.t}');
          }
          if (style == kHighStyle) expect(p.figures, isNotEmpty, reason: why);
          final off = _plan(
            s.value,
            style,
            t,
            high: HighZaag.off,
            chops: KickChops.off,
          );
          if (style != kHighStyle) expect(off.figures, isEmpty, reason: why);
        }
      }
    }
  });

  test('the struck and the held kick of a phrase play one octave', () {
    var compared = 0;
    for (final s in goldenSongs.entries) {
      for (var root = 0; root < 12; root++) {
        final a0 = s.value;
        final a = Analysis(
          bpm: a0.bpm,
          beats: a0.beats,
          downbeat: a0.downbeat,
          key: SongKey(root, a0.key.minor, 0.8),
          barDb: a0.barDb,
          barRoots: [
            for (var b = 0; b < a0.barDb.length; b++)
              (root + const [0, 0, 5, 7][b % 4]) % 12,
          ],
          duration: a0.duration,
        );
        final p = _plan(a, kHighStyle, 1 + root % 3);
        KickHit? held;
        for (final h in p.hits) {
          if (_sings(h)) held = h;
          // (A plain kick right after a long one on the same note.)
          if (held == null ||
              h.hold != null ||
              !h.low ||
              h.rise != 0 ||
              h.step != held.step ||
              h.stepUp != held.stepUp ||
              h.t > held.t + 4) {
            continue;
          }
          compared++;
          // (D1 to C#2, where a long kick has its sub.)
          expect(_note(a, h), inInclusiveRange(1.99, 13.01));
          expect(
            _note(a, h),
            closeTo(_note(a, held), 0.01),
            reason: '${s.key} root $root at ${h.t}',
          );
          // (And as they are planned, a kick with no note of its own moves
          // as little as any other.)
          double free(KickHit h) =>
              kickSemis(kickPc: null, notePc: 0, pitchShift: 0, h: h);
          expect(free(h), 0);
        }
      }
    }
    expect(compared, greaterThan(100));
  });

  test('the cuts that end a phrase play in the octave of its other kicks', () {
    var cuts = 0, ups = 0;
    for (final s in goldenSongs.values) {
      for (var root = 0; root < 12; root++) {
        final a = _songOn(root, s.barDb, bpm: s.bpm);
        final p = _plan(
          a,
          'Uptempo',
          1 + root % 3,
          high: HighZaag.off,
          chops: KickChops.lots,
          longKicks: LongKicks.off,
          // (A flavor's own rhythms have hardly any, and one kick a beat
          // leaves little room for them.)
          engine: KickEngine.p43,
          slow: true,
        );
        double? before;
        var on = 0;
        for (final h in p.hits) {
          final phrased = p.figures.any(
            (f) => h.t > f.start - 1e-3 && h.t < f.end - 1e-3,
          );
          if (!phrased) {
            if (h.rise == 0 && h.shift == 0 && h.hp == 0) {
              before = _note(a, h);
              on = h.step;
            }
            continue;
          }
          expect(h.low, isFalse);
          if (before == null || h.step != on) continue;
          final up = _note(a, h) - before;
          if (h.rise == 0) {
            cuts++;
            expect(up, closeTo(0, 0.01), reason: 'root $root at ${h.t}');
          } else {
            // The octave: where it goes up, and only there quieter.
            ups++;
            expect(up, closeTo(12, 0.01), reason: 'root $root at ${h.t}');
            expect(h.gain, closeTo(figureGain(FigureKick.octave), 0.2));
          }
        }
      }
    }
    expect(cuts, greaterThan(200));
    expect(ups, greaterThan(5));
  });

  test('one synth for eight bars, and its line moves by little steps', () {
    for (final s in goldenSongs.entries) {
      final a = s.value;
      for (var t = 1; t <= 6; t++) {
        final p = _plan(a, kHighStyle, t);
        for (final part in p.kickSections) {
          double? last;
          HighTone? tone;
          var changes = 0;
          for (final h in p.hits) {
            if (!_sings(h) || h.t < part.start - 1e-3 || h.t >= part.end) {
              continue;
            }
            final hz = h.hold!.at * 32.7032 * _pow2(_note(a, h) / 12);
            if (tone == h.hold!.high) {
              // Less than an octave at a time.
              expect(hz / last!, inInclusiveRange(0.51, 1.96));
            } else {
              changes++;
            }
            tone = h.hold!.high;
            last = hz;
          }
          final bars = (part.end - part.start) / (4 * p.kickBeat);
          expect(changes, lessThanOrEqualTo(bars / 8 + 2));
        }
      }
    }
  });

  test('sometimes: a drop of every take that has long kicks, not all', () {
    for (final style in ['Uptempo', 'Terror', 'Raw uptempo', 'Long zaag']) {
      var some = 0, lots = 0;
      for (final s in goldenSongs.entries) {
        for (var t = 1; t <= 12; t++) {
          final p = _plan(s.value, style, t);
          if (p.longKicks.isEmpty) continue;
          final sung = p.hits.where(_sings).length;
          expect(sung, greaterThan(0), reason: '$style ${s.key} $t');
          some += sung;
          lots += _plan(
            s.value,
            style,
            t,
            high: HighZaag.lots,
          ).hits.where(_sings).length;
        }
      }
      expect(some, lessThan(0.9 * lots), reason: style);
    }
  });

  test('a lot: long kicks in every take, in every style that may', () {
    for (final style in ['Hardstyle', 'Latin zaag', 'Slowtempo', 'Uptempo']) {
      var without = 0;
      for (var t = 1; t <= 12; t++) {
        final a = goldenSongs['E']!;
        if (_plan(a, style, t).longKicks.isEmpty) without++;
        final p = _plan(a, style, t, high: HighZaag.lots);
        expect(p.hits.where(_sings), isNotEmpty, reason: '$style $t');
        expect(
          _plan(
            a,
            style,
            t,
            high: HighZaag.lots,
            longKicks: LongKicks.off,
          ).hits.where(_sings),
          isEmpty,
        );
      }
      // (Else only in some of theirs.)
      expect(without, style == 'Uptempo' ? 0 : greaterThan(0), reason: style);
    }
    for (var t = 1; t <= 6; t++) {
      bool has(HighZaag v) => switchUpStyles(
        ZaagOptions(highZaag: v),
        t,
      ).any((o) => o.style == kHighStyle);
      expect(has(HighZaag.off), isFalse);
      expect(has(HighZaag.some), t.isOdd);
      expect(has(HighZaag.lots), isTrue);
    }
  });

  test('as the app comes, every drop of every style sings high', () {
    final set = ZaagOptions.fromJson(withV36(const {}).cast<String, dynamic>());
    expect(set.highZaag, HighZaag.auto);
    for (final root in [1, 9]) {
      final a = _songOn(root, _threeDrops);
      for (final style in zaagPresets.map((p) => p.name)) {
        for (final randomize in [Randomize.some, Randomize.off]) {
          for (var t = 1; t <= 4; t++) {
            final p = _plan(
              a,
              style,
              t,
              high: set.highZaag,
              chops: set.kickChops,
              randomize: randomize,
            );
            final o = ZaagOptions();
            presetNamed(style)!.apply(o);
            o.highZaag = set.highZaag;
            final mix = o.switchUp ? switchUpStyles(o, t) : const [];
            for (final (i, s) in p.kickSections.indexed) {
              // (A switch-up's muffled part holds no high note.)
              final its = [o, ...mix][i % (mix.length + 1)];
              if (its.tone == KickTone.muffled) continue;
              // (The tekk kick, or a flavor, leads its own drops: a high one
              // only at the
              // end of every 16 kick bars, see zaag_kick_tekk_test.)
              final tekk = its.highNotes == HighZaag.ends;
              expect(
                tekk,
                isTekkStyle(style) || ownKicks.containsKey(style),
                reason: style,
              );
              if (s.end - s.start < 32 * a.beatSec ||
                  tekk && s.end - s.start < 63.9 * p.kickBeat) {
                continue;
              }
              // (Metal that rings at one pitch of its own sings no other.)
              final here = p.hits.where(
                (h) => h.t > s.start - 0.01 && h.t < s.end,
              );
              if (here.any((h) => p.flavorOf(h)?.rings ?? false)) {
                expect(here.any(_sings), isFalse, reason: style);
                continue;
              }
              expect(
                p.hits.any(
                  (h) => _sings(h) && h.t > s.start - 0.01 && h.t < s.end,
                ),
                isTrue,
                reason: '$style, take $t, ${randomize.name}, part $i',
              );
            }
          }
        }
      }
    }
  });

  test('Long zaag and the low motion keep their long notes, and sing', () {
    final a = _songOn(9, _threeDrops);
    for (final (style, melody) in const [
      ('Long zaag', null),
      ('Uptempo', KickMelody.low),
      ('Hardstyle', KickMelody.low),
    ]) {
      for (var t = 1; t <= 6; t++) {
        ZaagPlan plan(HighZaag high) {
          final o = ZaagOptions();
          presetNamed(style)!.apply(o);
          if (melody != null) o.melody = melody;
          return _planOf(a, o..highZaag = high, t);
        }

        final off = plan(HighZaag.off), lots = plan(HighZaag.lots);
        final why = '$style, take $t';
        // The same holds in the same places, each with a note of its own.
        List<(double, double)> holds(ZaagPlan p) => [
          for (final h in p.hits)
            if (h.hold != null) (h.t, h.hold!.beats),
        ];
        expect(holds(lots), holds(off), reason: why);
        expect(holds(lots), isNotEmpty, reason: why);
        for (final h in lots.hits.where((h) => h.hold != null)) {
          expect(_sings(h), isTrue, reason: '$why at ${h.t}');
          expect(h.hold!.at, greaterThan(0), reason: '$why at ${h.t}');
        }
      }
    }
  });

  test('a lot of them: DJ mode\'s outro stays plain, and Auto of a muffled '
      'drop has its own draw', () {
    final a = _songOn(9, [
      ...List.filled(48, -12.0),
      ...List.filled(8, -28.0),
      ...List.filled(32, -12.0),
      ...List.filled(8, -28.0),
      ...List.filled(16, -12.0),
    ]);
    const dj = DjEdges(16, 96, 112, 96);
    var sung = 0;
    for (final style in ['Hardstyle', 'Latin zaag', 'Downtempo', 'Uptempo']) {
      for (var t = 1; t <= 6; t++) {
        final p = _plan(a, style, t, high: HighZaag.lots, dj: dj);
        for (final h in p.hits.where((h) => h.hold != null)) {
          final bar = (h.t / a.beatSec / 4 + 1e-6).floor();
          expect(dj.edge(bar), isFalse, reason: '$style, take $t, bar $bar');
          sung++;
        }
      }
    }
    expect(sung, greaterThan(50));
    // The muffled drop of a switch-up, its long kicks off but for that one.
    final b = _songOn(9, _threeDrops);
    var has = 0;
    for (var t = 1; t <= 12; t++) {
      final o = ZaagOptions();
      presetNamed('Uptempo')!.apply(o);
      o
        ..switchUp = true
        ..highZaag = HighZaag.lots
        ..longKicks = LongKicks.off;
      final parts = _planOf(b, o, t).kickSections;
      final styles = [o, ...switchUpStyles(o, t)];
      for (final (i, s) in parts.indexed) {
        if (styles[i % styles.length].tone != KickTone.muffled) continue;
        final first = (s.start / (16 * b.beatSec)).round();
        final last = (s.end / (16 * b.beatSec)).round();
        final q = _planOf(
          b,
          o,
          t,
          edits: ZaagEdits(
            input: 'song',
            blocks: b.bars ~/ 4,
            parts: {
              for (var k = first; k < last; k++)
                k: const BlockEdit(longKicks: LongKicks.auto),
            },
          ),
        );
        if (q.longKicks.isNotEmpty) has++;
      }
    }
    expect(has, greaterThan(0));
  });

  test('what the page says of Auto is what the takes do', () {
    final a = _songOn(9, _threeDrops);
    final seen = <AutoLong>{};
    void check(
      String style,
      HighZaag high,
      Randomize randomize, {
      List<String> mix = const [],
      LongKicks longKicks = LongKicks.auto,
      void Function(ZaagOptions o)? set,
    }) {
      final o = ZaagOptions();
      presetNamed(style)!.apply(o);
      o
        ..highZaag = high
        ..randomize = randomize
        ..longKicks = longKicks;
      set?.call(o);
      final says = AutoLong.of(o, mix), help = AutoLong.help(o, mix);
      seen.add(says);
      final why =
          '${[style, ...mix].join(' + ')}, ${high.name}, ${randomize.name}, '
          '${longKicks.name}: ${says.name}, "$help"';
      const takes = 16;
      var has = 0, all = 0, parts = 0, held = 0, own = 0;
      for (var t = 1; t <= takes; t++) {
        final styles = o.switchUp
            ? switchUpStyles(o, t)
            : [
                for (final m in mix)
                  () {
                    final s = ZaagOptions();
                    presetNamed(m)!.apply(s);
                    return s;
                  }(),
              ];
        final p = _planOf(a, o, t, mix: styles);
        final holds = [
          for (final s in p.kickSections)
            p.hits.any(
              (h) =>
                  h.hold != null &&
                  h.hold!.beats >= 1 &&
                  // (Not those of a style's own rhythm.)
                  !h.hold!.own &&
                  h.t > s.start - 0.01 &&
                  h.t < s.end,
            ),
        ];
        if (holds.contains(true)) has++;
        if (!holds.contains(false)) all++;
        // The high zaag's parts.
        for (final (i, h) in holds.indexed) {
          if ([o, ...styles][i % (styles.length + 1)].style != kHighStyle) {
            continue;
          }
          parts++;
          if (h) own++;
        }
        held += holds.where((h) => h).length;
      }
      if (longKicks == LongKicks.off) {
        // (Only a remix made of them keeps them.)
        final kept = help.contains('whatever');
        expect(all, kept ? takes : 0, reason: why);
        expect(has, kept ? takes : 0, reason: why);
        expect(kept || help.contains('unless this is Off'), isTrue);
        return;
      }
      switch (says) {
        case AutoLong.drops:
          expect(all, takes, reason: why);
        case AutoLong.takes:
          expect(has, takes, reason: why);
        case AutoLong.none || AutoLong.beat:
          expect(has, 0, reason: why);
        case AutoLong.accents:
          expect(has, takes, reason: why);
        case AutoLong.some:
          expect(has, inExclusiveRange(0, takes), reason: why);
        case AutoLong.high:
          expect(own, parts, reason: why);
          expect(parts, greaterThan(0), reason: why);
          if (style != kHighStyle && randomize == Randomize.off) {
            expect(held, own, reason: '$why: the others have none');
          }
      }
    }

    for (final style in zaagPresets.map((p) => p.name)) {
      check(style, HighZaag.off, Randomize.some);
      check(style, HighZaag.some, Randomize.lots);
      check(style, HighZaag.lots, Randomize.some);
      check(style, HighZaag.some, Randomize.off);
      check(style, HighZaag.lots, Randomize.off);
      check(
        style,
        HighZaag.off,
        Randomize.off,
        set: (o) => o.melody = KickMelody.low,
      );
    }
    // Styles by turns.
    for (final (style, mix) in const [
      ('Uptempo', [kHighStyle]),
      ('Hardstyle', [kHighStyle]),
      ('Uptempo', ['Terror']),
      (kHighStyle, ['Uptempo']),
      (kHighStyle, ['Hardstyle', 'Latin zaag']),
    ]) {
      check(style, HighZaag.some, Randomize.off, mix: mix);
      check(style, HighZaag.some, Randomize.some, mix: mix);
      check(style, HighZaag.lots, Randomize.some, mix: mix);
    }
    for (final style in ['Uptempo', 'Hardstyle', kHighStyle]) {
      for (final high in HighZaag.values) {
        for (final r in [Randomize.off, Randomize.some]) {
          check(style, high, r, set: (o) => o.switchUp = true);
        }
      }
    }
    // Muffled kicks, but not the parts by turns.
    for (final r in [Randomize.off, Randomize.some]) {
      void muffled(ZaagOptions o) => o.tone = KickTone.muffled;
      check('Hardstyle', HighZaag.lots, r, mix: ['Uptempo'], set: muffled);
      check(
        'Hardstyle',
        HighZaag.lots,
        r,
        set: (o) => muffled(o..switchUp = true),
      );
    }
    // Switched off, where they are what the kicks are made of.
    void off(String style, void Function(ZaagOptions o) set) => check(
      style,
      HighZaag.some,
      Randomize.some,
      longKicks: LongKicks.off,
      set: set,
    );
    off(kHighStyle, (o) {});
    off('KRACH', (o) => o.melody = KickMelody.low);
    for (final style in ['Uptempo', kHighStyle]) {
      off(style, (o) => o.melody = KickMelody.low);
      off(
        style,
        (o) => o
          ..melody = KickMelody.remix
          ..remixFlavor = RemixFlavor.values.firstWhere(
            (f) => f.longBars != null,
          ),
      );
    }
    // The tekk styles, whose kick has a bass of its own.
    for (final style in [kTekkStyle, kTekkBounceStyle]) {
      check(style, HighZaag.auto, Randomize.some);
      check(style, HighZaag.auto, Randomize.off);
    }
    expect(seen, AutoLong.values.toSet());
  });

  test('a change to one part leaves the kicks of the others as they are', () {
    var changed = 0, compared = 0, older = 0;
    final a = _songOn(9, _threeDrops);
    // (The dice of a take are the same in every style, so it is the number
    // of takes that finds the rare draws.)
    for (final (style, high, takes) in [
      ('Uptempo', HighZaag.some, 30),
      ('Terror', HighZaag.some, 4),
      ('Long zaag', HighZaag.some, 4),
      (kHighStyle, HighZaag.some, 4),
      ('Hardstyle', HighZaag.lots, 12),
    ]) {
      for (var t = 1; t <= takes; t++) {
        // [without]: high notes and chops both off.
        ZaagPlan plan(ZaagEdits? e, {bool without = false}) => _plan(
          a,
          style,
          t,
          high: without ? HighZaag.off : high,
          chops: without ? KickChops.off : KickChops.some,
          edits: e,
          // (The same for the flavors is in zaag_flavor_test.dart.)
          engine: KickEngine.p43,
        );
        final p = plan(null), was = plan(null, without: true);
        final parts = p.kickSections;
        for (final (i, own) in parts.indexed) {
          final first = (own.start / (16 * a.beatSec)).round();
          final last = (own.end / (16 * a.beatSec)).round();
          for (final e in const [
            BlockEdit(reroll: 1),
            BlockEdit(reroll: 4),
            BlockEdit(longKicks: LongKicks.off),
            BlockEdit(longKicks: LongKicks.always),
          ]) {
            final edits = ZaagEdits(
              input: 'song',
              blocks: a.bars ~/ 4,
              parts: {for (var b = first; b < last; b++) b: e},
            );
            final q = plan(edits), then = plan(edits, without: true);
            for (final (k, other) in parts.indexed) {
              if (k == i) continue;
              String kicks(ZaagPlan p) => [
                for (final h in p.hits)
                  if (h.t >= other.start - 1e-3 && h.t < other.end - 1e-3)
                    '${h.t.toStringAsFixed(3)} ${h.step} ${h.rise} '
                        '${h.shift} ${h.hold?.toJson()}',
              ].join('\n');
              // (A few edits move the opening or the long kicks of the take
              // to another part, high notes or not.)
              if (kicks(then) != kicks(was)) {
                older++;
                continue;
              }
              compared++;
              expect(
                kicks(q),
                kicks(p),
                reason: '$style $t: ${e.toJson()} on part $i, then part $k',
              );
            }
            if (q.hits.length != p.hits.length) changed++;
          }
        }
      }
    }
    expect(changed, greaterThan(20));
    expect(compared, greaterThan(4 * older));
  });

  test('a part set to Auto keeps its long kicks, the others theirs', () {
    final a = _songOn(9, _threeDrops);
    var auto = 0;
    for (final (style, high, long) in [
      // (High zaag: in every drop, whatever Auto draws in other styles.)
      (kHighStyle, HighZaag.some, null),
      (kHighStyle, HighZaag.off, null),
      (kHighStyle, HighZaag.lots, null),
      // (A lot of high notes: long kicks in every take.)
      ('Uptempo', HighZaag.lots, LongKicks.always),
      ('Uptempo', HighZaag.lots, LongKicks.off),
      ('Hardstyle', HighZaag.lots, LongKicks.always),
      ('Long zaag', HighZaag.lots, null),
    ]) {
      for (var t = 1; t <= 8; t++) {
        final p = _plan(a, style, t, high: high, longKicks: long);
        for (final (i, own) in p.kickSections.indexed) {
          final first = (own.start / (16 * a.beatSec)).round();
          final last = (own.end / (16 * a.beatSec)).round();
          final q = _plan(
            a,
            style,
            t,
            high: high,
            longKicks: long,
            edits: ZaagEdits(
              input: 'song',
              blocks: a.bars ~/ 4,
              parts: {
                for (var b = first; b < last; b++)
                  b: const BlockEdit(longKicks: LongKicks.auto),
              },
            ),
          );
          List<String> kicks(ZaagPlan p, Section s) => [
            for (final h in p.hits)
              if (h.t >= s.start - 1e-3 && h.t < s.end - 1e-3)
                '${h.t.toStringAsFixed(3)} ${h.step} ${h.hold?.toJson()}',
          ];
          final why = '$style ${high.name} ${long?.name} $t, part $i';
          for (final (k, s) in p.kickSections.indexed) {
            if (k != i || long != LongKicks.off) {
              expect(kicks(q, s), kicks(p, s), reason: '$why: part $k');
            }
          }
          expect(
            q.hits.where(
              (h) => h.hold != null && h.t > own.start - 0.01 && h.t < own.end,
            ),
            isNotEmpty,
            reason: why,
          );
          auto++;
        }
      }
    }
    expect(auto, greaterThan(150));

    // One part of the high zaag among others whose long kicks Auto draws.
    for (var t = 1; t <= 16; t++) {
      ZaagPlan mixed([LongKicks? long]) => _plan(
        a,
        'Uptempo',
        t,
        edits: ZaagEdits(
          input: 'song',
          blocks: a.bars ~/ 4,
          parts: {
            for (var b = 8; b < 12; b++)
              b: BlockEdit(style: kHighStyle, longKicks: long),
          },
        ),
      );
      List<String> kicks(ZaagPlan p) => [
        for (final h in p.hits)
          '${h.t.toStringAsFixed(3)} ${h.step} ${h.hold?.toJson()}',
      ];
      expect(kicks(mixed(LongKicks.auto)), kicks(mixed()), reason: 'take $t');
    }
  });

  test('sometimes: rather in a later drop than in the first', () {
    final a = _songOn(9, _threeDrops);
    final sung = List.filled(3, 0);
    for (var t = 1; t <= 80; t++) {
      final p = _plan(a, 'Uptempo', t);
      expect(p.kickSections.length, 3);
      for (final (i, part) in p.kickSections.indexed) {
        if (p.hits.any(
          (h) => _sings(h) && h.t > part.start - 0.01 && h.t < part.end,
        )) {
          sung[i]++;
        }
      }
    }
    expect(sung[2], greaterThan(sung[0] + 8), reason: '$sung');
  });

  test('a lot: a new idea for a part keeps its high long kicks', () {
    final a = _songOn(9, _threeDrops);
    var has = 0;
    for (var reroll = 1; reroll <= 20; reroll++) {
      final p = _plan(
        a,
        'Hardstyle',
        1,
        high: HighZaag.lots,
        edits: ZaagEdits(
          input: 'song',
          blocks: a.bars ~/ 4,
          parts: {
            for (var b = 0; b < a.bars ~/ 4; b++) b: BlockEdit(reroll: reroll),
          },
        ),
      );
      if (p.hits.any(_sings)) has++;
    }
    expect(has, 20);
  });

  test('a long kick that rings on into another key sings a note of both', () {
    // A under every bar, in major and in minor by turns.
    final song = _songOn(9, _threeDrops, steps: const [0]);
    final a = Analysis(
      bpm: song.bpm,
      beats: song.beats,
      downbeat: 0,
      key: song.key,
      barDb: song.barDb,
      barRoots: song.barRoots,
      barKey: [for (var b = 0; b < song.bars; b++) keyCode(9, b.isOdd)],
      duration: song.duration,
    );
    var over = 0, coloured = 0;
    for (var t = 1; t <= 24; t++) {
      for (final h in _plan(a, kHighStyle, t).hits.where(_sings)) {
        final bar = 4 * a.beatSec;
        final from = (h.t / bar + 1e-3).floor();
        final to = ((h.t + h.maxLen) / bar - 0.02).floor();
        final note = overtoneStep(h.hold!.at.round());
        if (note != 0 && note != 7) coloured++;
        if (to == from) continue;
        over++;
        if (note == 0 || note == 7) continue;
        for (var b = from; b <= to; b++) {
          final k = a.keyAt(b);
          expect(
            scaleOf(k.root, k.minor),
            contains((a.key.root + h.step + note) % 12),
            reason: 'take $t, bars $from to $to',
          );
        }
      }
    }
    expect(over, greaterThan(20));
    expect(coloured, greaterThan(20));
  });

  test('the moves of the last drop never strike a phrase\'s long kick', () {
    var phrases = 0;
    for (final style in ['Latin zaag', 'Latin Growl', 'Uptempo']) {
      for (final s in goldenSongs.entries) {
        for (var t = 1; t <= 40; t++) {
          final p = _plan(
            s.value,
            style,
            t,
            high: HighZaag.lots,
            chops: KickChops.lots,
          );
          for (final h in p.hits.where(_sings)) {
            phrases++;
            expect(
              p.figures.any((f) => h.t > f.start - 1e-3 && h.t < f.end - 1e-3),
              isTrue,
              reason: '${s.key}|$style|$t at ${h.t}',
            );
          }
        }
      }
    }
    expect(phrases, greaterThan(500));
  });

  test('DJ mode: the bars to mix over keep the style\'s plain kicks', () {
    // Loud from its first bar: the intro and the first drop are one part.
    final a = _songOn(4, [
      ...List.filled(64, -12.0),
      ...List.filled(8, -28.0),
      ...List.filled(40, -12.0),
    ], bpm: 128);
    const dj = DjEdges(16, 96, 112, 96);
    var after = 0;
    for (final style in [kHighStyle, 'Uptempo', 'Frenchcore', 'Rawstyle']) {
      for (var t = 1; t <= 6; t++) {
        final p = _plan(
          a,
          style,
          t,
          high: HighZaag.lots,
          chops: KickChops.lots,
          dj: dj,
        );
        for (final h in p.hits) {
          // (A long kick of the high zaag is always one of a phrase.)
          final long = style == kHighStyle && h.hold != null;
          if (!_sings(h) && !_chop(h) && !long) continue;
          final bar = (h.t / (4 * a.beatSec) + 1e-3).floor();
          expect(dj.edge(bar), isFalse, reason: '$style $t bar $bar');
          after++;
        }
      }
    }
    expect(after, greaterThan(200));
  });

  test('DJ mode, sometimes: still a drop of every take with long kicks', () {
    // Silence to mix in over, three drops, and kicks on after the last one.
    final a = _songOn(4, [
      ...List.filled(16, -60.0),
      ...List.filled(16, -30.0),
      ...List.filled(16, -12.0),
      ...List.filled(8, -26.0),
      ...List.filled(24, -12.0),
      ...List.filled(8, -26.0),
      ...List.filled(24, -12.0),
      ...List.filled(8, -60.0),
    ], bpm: 128);
    var takes = 0;
    for (var t = 1; t <= 60; t++) {
      final p = _plan(a, 'Uptempo', t, dj: const DjEdges(16, 104, 120, 112));
      if (p.longKicks.isEmpty) continue;
      takes++;
      expect(p.hits.where(_sings), isNotEmpty, reason: 'take $t');
    }
    expect(takes, greaterThan(20));
  });

  test('a chopped bar does not stop the kicks of the rest of its drop', () {
    // (The stops of the drop moves for long kicks: every eighth beat.)
    var stutters = 0;
    for (final s in goldenSongs.entries) {
      for (final style in ['Rawstyle', 'Uptempo', 'Sped up']) {
        for (var t = 1; t <= 12; t++) {
          ZaagPlan plan(KickChops c) => _plan(
            s.value,
            style,
            t,
            high: HighZaag.off,
            chops: c,
            longKicks: LongKicks.off,
          );
          final p = plan(KickChops.lots), was = plan(KickChops.off);
          stutters += p.hits.where((h) => h.hold != null).length;
          String stops(ZaagPlan p, List<Section> but) => [
            for (final x in p.pauses)
              if (x.cutKicks &&
                  !but.any((f) => x.start < f.end && x.end > f.start))
                '${x.start.toStringAsFixed(3)}-${x.end.toStringAsFixed(3)}',
          ].join(' ');
          expect(
            stops(p, p.figures),
            stops(was, p.figures),
            reason: '${s.key}|$style|$t',
          );
        }
      }
    }
    expect(stutters, greaterThan(10));
  });

  test('in double time a drop still starts on its long kick', () {
    var drops = 0;
    for (final bpm in [87.0, 100.0, 128.0, 150.0]) {
      final a = _songOn(4, _threeDrops, bpm: bpm);
      for (final t in [1, 3, 5]) {
        final p = _plan(a, 'Switch-up', t);
        for (final at in p.dropTimes) {
          if (!p.figures.any((f) => at > f.start - 0.01 && at < f.end)) {
            continue;
          }
          drops++;
          final long = p.hits.firstWhere((h) => h.t > at - 0.01 && _sings(h));
          expect(
            long.t - at,
            lessThanOrEqualTo(a.beatSec + 1e-3),
            reason: '$bpm $t',
          );
        }
      }
    }
    expect(drops, greaterThan(5));
  });

  test('a lot: every drop with long kicks; off: none, and no chops', () {
    for (final s in goldenSongs.entries) {
      for (final style in ['Uptempo', 'Euphoric hardstyle', 'Zaagahton']) {
        for (var t = 1; t <= 6; t++) {
          final why = '${s.key}|$style|$t';
          final lots = _plan(
            s.value,
            style,
            t,
            high: HighZaag.lots,
            longKicks: LongKicks.always,
          );
          for (final part in lots.kickSections) {
            final own = [
              for (final h in lots.hits)
                if (h.t > part.start - 1e-3 && h.t < part.end - 1e-3) h,
            ];
            if (!own.any((h) => h.hold != null && h.maxLen > 0.5)) continue;
            expect(own.where(_sings), isNotEmpty, reason: '$why ${part.start}');
          }
          expect(lots.hits.where(_sings), isNotEmpty, reason: why);
          final off = _plan(
            s.value,
            style,
            t,
            high: HighZaag.off,
            chops: KickChops.off,
            longKicks: LongKicks.always,
          );
          expect(off.hits.where(_sings), isEmpty, reason: why);
          expect(
            off.hits.where((h) => h.gateFade == kChopFade),
            isEmpty,
            reason: why,
          );
          expect(off.longKicks, isNotEmpty, reason: why);
        }
      }
    }
  });

  test('chops end some phrases of every style, more of them with a lot', () {
    for (final style in [
      'Uptempo',
      'Hardstyle',
      'Euphoric hardstyle',
      'Frenchcore',
      'Terror',
      'Happy hardcore',
    ]) {
      int count(KickChops c) {
        var n = 0;
        for (final s in goldenSongs.values) {
          for (var t = 1; t <= 10; t++) {
            n += _plan(
              s,
              style,
              t,
              high: HighZaag.off,
              chops: c,
              engine: KickEngine.p43,
            ).hits.where(_chop).length;
          }
        }
        return n;
      }

      final some = count(KickChops.some), lots = count(KickChops.lots);
      expect(some, greaterThan(10), reason: style);
      expect(lots, greaterThan(some), reason: style);
    }
  });

  test('four cuts lead into a kick on the next beat', () {
    var rolls = 0;
    for (final s in goldenSongs.entries) {
      for (final style in [kHighStyle, 'Uptempo', 'Hardstyle']) {
        for (var t = 1; t <= 8; t++) {
          final p = _plan(s.value, style, t, chops: KickChops.lots);
          final h = p.hits;
          for (var i = 0; i + 4 < h.length; i++) {
            if (![
              for (var k = 0; k < 4; k++) _chop(h[i + k]),
            ].every((x) => x)) {
              continue;
            }
            if ((h[i + 3].t - h[i].t - 0.75 * p.kickBeat).abs() > 0.01) {
              continue;
            }
            // (Unless the part ends there, or the kicks stop.)
            final next = h[i].t + p.kickBeat;
            final stops =
                p.pauses.any(
                  (x) => next >= x.start - 0.02 && next < x.end - 0.02,
                ) ||
                !p.kickSections.any(
                  (x) => next >= x.start - 0.02 && next < x.end - 0.02,
                );
            if (stops) continue;
            rolls++;
            expect(
              h[i + 4].t,
              closeTo(next, 0.02),
              reason: '${s.key}|$style|$t at ${h[i].t}',
            );
          }
        }
      }
    }
    expect(rolls, greaterThan(20));
  });

  test('four cuts in a row go from side to side, and nothing else does', () {
    KickHit cut(double t) =>
        KickHit(t, 1, 0.05, 0.7, gate: 0.05, gateFade: kChopFade);
    const plain = KickHit(3, 1, 0.3, 0.7);
    List<int> of(List<double> at) => rollSides([for (final t in at) cut(t)]);
    expect(of([1, 1.1, 1.2, 1.3]), [-1, 1, -1, 1]);
    expect(of([1, 1.1, 1.2]), [0, 0, 0]);
    // A kick and two cuts, then four in a row.
    expect(of([1, 1.2, 1.3, 1.8, 1.9, 2, 2.1]), [0, 0, 0, -1, 1, -1, 1]);
    expect(rollSides([cut(2.7), cut(2.8), cut(2.9), plain]), [0, 0, 0, 0]);
    expect(rollSides(const []), isEmpty);

    // In the plans: the four that lead into the next phrase.
    var rolls = 0;
    for (final s in goldenSongs.entries) {
      for (final style in [kHighStyle, 'Rawstyle']) {
        for (var t = 1; t <= 4; t++) {
          final p = _plan(s.value, style, t, chops: KickChops.lots);
          final sides = rollSides(p.hits);
          for (var i = 0; i < sides.length; i++) {
            if (sides[i] == 0) continue;
            expect(_chop(p.hits[i]), isTrue, reason: '${s.key}|$style|$t');
            if (sides[i] < 0) rolls++;
          }
          expect(sides.where((x) => x < 0).length % 2, 0);
          expect(
            sides.where((x) => x < 0).length,
            sides.where((x) => x > 0).length,
          );
        }
      }
    }
    expect(rolls, greaterThan(20));
  });

  test('a cut that leans to a side: 5.5 dB there, the low end in both', () {
    const sr = 44100;
    const n = 4410;
    double level(double hz, int side, int channel) {
      final kick = Float32List(2 * n);
      for (var i = 0; i < n; i++) {
        kick[2 * i] = kick[2 * i + 1] =
            0.5 * math.sin(2 * math.pi * hz * i / sr);
      }
      final out = Float32List(2 * n);
      const h = KickHit(0, 1, 0.1, 0.7, gate: 0.1, gateFade: kChopFade);
      placeHit(out, 0, kick, h, 0.1, sr, side: side);
      var s = 0.0, all = 0.0;
      for (var i = n ~/ 4; i < 3 * n ~/ 4; i++) {
        s += out[2 * i + channel] * out[2 * i + channel];
        all += kick[2 * i] * kick[2 * i];
      }
      return 10 * math.log(s / all) / math.ln10;
    }

    for (final side in [-1, 1]) {
      final loud = side < 0 ? 0 : 1, quiet = 1 - loud;
      expect(level(1000, side, loud), closeTo(0, 0.01));
      expect(level(1000, side, quiet), closeTo(-5.5, 0.3));
      expect(level(45, side, loud), closeTo(0, 0.01));
      expect(level(45, side, quiet), closeTo(0, 0.5));
    }
    expect(level(1000, 0, 0), closeTo(0, 0.01));
    expect(level(1000, 0, 1), closeTo(0, 0.01));
  });

  test('a part with muffled kicks is not the one that sings', () {
    final a = goldenSongs['E']!;
    for (final tone in KickTone.values) {
      var sung = 0;
      for (var t = 1; t <= 8; t++) {
        final o = ZaagOptions();
        presetNamed('Long zaag')!.apply(o);
        o
          ..randomize = Randomize.some
          ..highZaag = HighZaag.lots
          ..tone = tone;
        final p = planKicks(a, tempoPlanFor(a.bpm, o).kickRatio, o, take: t);
        sung += p.hits.where(_sings).length;
      }
      expect(
        sung,
        tone == KickTone.muffled ? 0 : greaterThan(20),
        reason: tone.name,
      );
    }
  });

  test('the same take is the same; other takes phrase it differently', () {
    final a = goldenSongs['E']!;
    final seen = <String>{};
    for (var t = 1; t <= 12; t++) {
      String say() => [
        for (final h in _plan(a, kHighStyle, t).hits)
          '${h.t.toStringAsFixed(3)} ${h.gate.toStringAsFixed(3)} '
              '${h.step} ${h.hold?.toJson()}',
      ].join('\n');
      final x = say();
      expect(say(), x);
      seen.add(x);
    }
    expect(seen.length, greaterThan(9));
  });

  test('saved: both settings, and none in an old file', () {
    for (final v in HighZaag.values) {
      final o = ZaagOptions(highZaag: v);
      expect(ZaagOptions.fromJson(o.toJson()).highZaag, v);
    }
    for (final v in KickChops.values) {
      final o = ZaagOptions(kickChops: v);
      expect(ZaagOptions.fromJson(o.toJson()).kickChops, v);
    }
    final old = ZaagOptions(
      highZaag: HighZaag.lots,
      kickChops: KickChops.lots,
    ).toJson()..removeWhere((k, _) => k == 'highZaag' || k == 'kickChops');
    expect(ZaagOptions.fromJson(old).highZaag, HighZaag.off);
    expect(ZaagOptions.fromJson(old).kickChops, KickChops.off);
    // Settings and saved styles from before get them.
    final now = ZaagOptions.fromJson(withV36(old).cast<String, dynamic>());
    expect(now.highZaag, HighZaag.auto);
    expect(now.kickChops, KickChops.some);
  });
}

double _pow2(double x) {
  var v = 1.0;
  for (var i = 0; i < (x * 1200).round(); i++) {
    v *= 1.0005777895065548;
  }
  return v;
}
