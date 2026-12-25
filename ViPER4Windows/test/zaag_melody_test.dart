// The kicks' own melody (KickMelody), the kick power and Simple tuning.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/zaag_page.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_simple.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_taste.dart';

import 'zaag_plan_checks.dart';

/// 160 BPM, B minor, a new chord every bar: Bm G D A. [late]: what the
/// last two bars of every eight play instead (its first note the root).
Analysis _song({bool chords = true, List<int>? late}) {
  const beat = 60 / 160;
  final bars = [
    ...List.filled(8, -30.0),
    ...List.filled(32, -12.0),
    ...List.filled(8, -26.0),
    ...List.filled(32, -12.0),
  ];
  const roots = [11, 7, 2, 9];
  const triads = [
    [11, 2, 6],
    [7, 11, 2],
    [2, 6, 9],
    [9, 1, 4],
  ];
  final beats = [for (var i = 0; i < bars.length * 4 + 1; i++) i * beat];
  return Analysis(
    bpm: 160,
    beats: beats,
    downbeat: 0,
    key: const SongKey(11, true, 0.9),
    barDb: bars,
    duration: beats.last,
    barRoots: chords
        ? [
            for (var b = 0; b < bars.length; b++)
              late != null && b % 8 >= 6 ? late.first : roots[b % 4],
          ]
        : const [],
    barRootConf: chords ? List.filled(bars.length, 0.9) : const [],
    barTopPcs: chords
        ? [
            for (var b = 0; b < bars.length; b++)
              late != null && b % 8 >= 6 ? late : triads[b % 4],
          ]
        : const [],
    bassClarity: 0.8,
    barBassClarity: List.filled(bars.length, 0.8),
  );
}

ZaagOptions _opts(String style, KickMelody m) {
  final o = ZaagOptions();
  presetNamed(style)!.apply(o);
  return o..melody = m;
}

ZaagPlan _plan(Analysis a, ZaagOptions o, int take) =>
    planKicks(a, tempoPlanFor(a.bpm, o).kickRatio, o, take: take);

/// Bars of the kick parts whose note differs from the bar before.
int _moves(Analysis a, ZaagPlan p) {
  var n = 0;
  for (var b = 1; b < a.bars; b++) {
    final t = a.beats[b * 4];
    if (!p.kickSections.any((s) => t > s.start + 0.1 && t < s.end - 0.1)) {
      continue;
    }
    if (p.barNotes[b] != p.barNotes[b - 1]) n++;
  }
  return n;
}

void main() {
  setUpAll(() {
    final d = zaagTempDir('zaag_melody_');
    ZaagService.instance
      ..settingsPath = '${d.path}/zaag.json'
      ..libraryDir = '${d.path}/library'
      ..builtInDir = '${d.path}/builtin';
  });

  group('kick melody', () {
    test('own moves less than the song, low motion least', () {
      final a = _song();
      for (final take in [0, 1, 2, 7]) {
        final n = {
          for (final m in KickMelody.values)
            m: _moves(a, _plan(a, _opts('Long zaag', m), take)),
        };
        final song = n[KickMelody.song]!;
        expect(n[KickMelody.own]!, lessThan(0.7 * song), reason: '$take $n');
        expect(n[KickMelody.own]!, greaterThan(0), reason: '$take $n');
        expect(n[KickMelody.low]!, lessThan(0.45 * song), reason: '$take $n');
        // Never stuck: something happens in every drop.
        expect(n[KickMelody.low]!, greaterThanOrEqualTo(2), reason: '$n');
      }
    });

    test('own is a line of its own that fits the chords and repeats', () {
      final a = _song();
      for (var seed = 1; seed < 30; seed++) {
        final line = kickMelodyNotes(
          a,
          KickMelody.own,
          parts: const [(8, 40)],
          seed: seed,
        ).sublist(8, 40);
        expect(line.toSet().length, greaterThanOrEqualTo(3), reason: '$line');
        final doubled = [
          for (var b = 0; b < 32; b++)
            if (line[b] == a.barRoots[b + 8]) b,
        ].length;
        expect(doubled, lessThan(22), reason: '$line');
        for (var b = 0; b < 32; b++) {
          expect(
            kickFit(a, b + 8, line[b]),
            greaterThanOrEqualTo(kMelodyFitMin),
            reason: 'seed $seed bar $b $line',
          );
          expect(const [11, 1, 2, 4, 6, 7, 9], contains(line[b]));
        }
        // The tune comes back after its answer.
        expect(line.sublist(0, 16), line.sublist(16, 32));
      }
    });

    test('low motion sits on its home note', () {
      final a = _song();
      for (var seed = 1; seed < 30; seed++) {
        final line = kickMelodyNotes(
          a,
          KickMelody.low,
          parts: const [(8, 40)],
          seed: seed,
        ).sublist(8, 40);
        final home = line.where((x) => x == line.first).length;
        expect(home, greaterThanOrEqualTo(20), reason: '$line');
        expect(line.toSet().length, greaterThan(1), reason: '$line');
      }
    });

    test('low motion keeps to the notes of the song', () {
      // B minor: no A sharp, no C. A bar with one note heard (F sharp, as
      // a thin bar of a real song) must not pull the kick a half step out
      // of the scale because that note alone sits well on it.
      final a = _song();
      final thin = _song(late: const [6]);
      const scale = {11, 1, 2, 4, 6, 7, 9};
      for (final song in [a, thin]) {
        for (var seed = 1; seed < 200; seed++) {
          final line = kickMelodyNotes(
            song,
            KickMelody.low,
            parts: const [(8, 40), (48, 80)],
            seed: seed,
          );
          expect(scale.containsAll(line), isTrue, reason: 'seed $seed: $line');
        }
      }
      // Also where a bar seems to play a note from outside it (the major
      // chord on the fifth: F sharp, A sharp, C sharp).
      final major = _song(late: const [6, 10, 1]);
      for (var seed = 1; seed < 200; seed++) {
        final line = kickMelodyNotes(
          major,
          KickMelody.low,
          parts: const [(8, 40), (48, 80)],
          seed: seed,
        );
        expect(scale.containsAll(line), isTrue, reason: 'seed $seed: $line');
      }
      // Where the song sits on one note that home carries well (its
      // fifth), the kicks stay home: a move there is a wrong note.
      for (var seed = 1; seed < 200; seed++) {
        final line = kickMelodyNotes(
          thin,
          KickMelody.low,
          parts: const [(8, 40)],
          seed: seed,
        );
        if (line[8] != 11) continue;
        for (final b in [14, 15, 22, 23, 30, 31, 38, 39]) {
          expect(line[b], 11, reason: 'seed $seed bar $b: $line');
        }
      }
    });

    test('Long zaag holds long kicks whatever the melody', () {
      final a = _song();
      for (final m in KickMelody.values) {
        for (var take = 0; take < 4; take++) {
          final o = _opts('Long zaag', m);
          final p = _plan(a, o, take);
          final why = '${m.name} take $take';
          final holds = [
            for (final h in p.hits)
              if (h.hold != null) h,
          ];
          expect(holds, isNotEmpty, reason: why);
          // Most of the time the kicks play, one of them is held, and
          // most hold a whole bar (here every bar has a new chord, and a
          // hold moves to it).
          final held = holds.fold(0.0, (s, h) => s + h.maxLen);
          final plays = p.kickSections.fold(0.0, (s, x) => s + x.end - x.start);
          expect(held, greaterThan(0.6 * plays), reason: why);
          final long = holds.where((h) => h.maxLen > 1.2).length;
          expect(long, greaterThanOrEqualTo(holds.length * 0.5), reason: why);
        }
      }
    });

    test('low motion is mostly long kicks of three to four seconds', () {
      final a = _song();
      for (final style in ['Terror', 'Uptempo', 'Hardstyle', 'Slowtempo']) {
        for (var take = 0; take < 6; take++) {
          final o = _opts(style, KickMelody.low);
          final p = _plan(a, o, take);
          final holds = [
            for (final h in p.hits)
              if (h.hold != null) h,
          ];
          final why = '$style take $take';
          expect(holds, isNotEmpty, reason: why);
          final kb = a.beatSec / tempoPlanFor(a.bpm, o).kickRatio;
          final bar = 4 * kb;
          // As many bars as come closest to 3.5 s, less a short rest.
          final want = (3.5 / bar).round().clamp(1, 4) * bar;
          expect(want, inInclusiveRange(2.6, 4.6), reason: why);
          // (Some end a beat early or give their last bar to short kicks.)
          final full = holds.where((h) => h.maxLen > 0.6 * want).length;
          expect(full, greaterThanOrEqualTo(holds.length * 0.5), reason: why);
          for (final h in holds) {
            expect(h.maxLen, lessThanOrEqualTo(want + 1e-6), reason: why);
          }
          // Most of the time the kicks play, one of them is held.
          final held = holds.fold(0.0, (s, h) => s + h.maxLen);
          final plays = p.kickSections.fold(0.0, (s, x) => s + x.end - x.start);
          expect(held, greaterThan(0.5 * plays), reason: why);
          // The style's own kicks still drive between them.
          expect(p.hits.length - holds.length, greaterThan(8), reason: why);
        }
      }
      // Long kicks set to Off stay off; the Latin chops hold them too.
      final off = _opts('Terror', KickMelody.low)..longKicks = LongKicks.off;
      expect(_plan(a, off, 2).hits.any((h) => h.hold != null), isFalse);
      final latin = _plan(a, _opts('Latin zaag', KickMelody.low), 2);
      expect(latin.hits.any((h) => h.hold != null), isTrue);
      // The other melodies are not touched: take 0 has none.
      final song = _plan(a, _opts('Terror', KickMelody.song), 0);
      expect(song.hits.any((h) => h.hold != null), isFalse);
    });

    test('the rhythm, fills and drops stay the same', () {
      final a = _song();
      for (final style in ['Uptempo', 'Terror', 'Latin zaag', 'Hardstyle']) {
        for (final take in [0, 3]) {
          List<double> times(KickMelody m) => [
            for (final h in _plan(
              a,
              _opts(style, m)..longKicks = LongKicks.off,
              take,
            ).hits)
              h.t,
          ];
          final song = times(KickMelody.song);
          expect(times(KickMelody.own), song, reason: '$style $take');
          expect(times(KickMelody.low), song, reason: '$style $take');
        }
      }
    });

    test('songs without chords or of a few bars plan without trouble', () {
      for (final m in KickMelody.values) {
        final p = _plan(_song(chords: false), _opts('Long zaag', m), 1);
        expect(p.hits, isNotEmpty);
      }
      expect(
        kickMelodyNotes(
          _song(),
          KickMelody.low,
          parts: const [(0, 3), (78, 90)],
          seed: 3,
        ),
        hasLength(80),
      );
    });
  });

  group('kick power', () {
    test('a long kick stands further over the song with each step', () {
      const sr = 22050, hz = 49.0;
      final rnd = math.Random(4);
      final kick = Float32List(2 * sr);
      for (var i = 0; i < sr; i++) {
        final t = i / sr;
        final x =
            0.7 * math.sin(2 * math.pi * hz * t) +
            0.12 * math.sin(2 * math.pi * hz * 12 * t);
        kick[2 * i] = kick[2 * i + 1] = x;
      }
      final hits = [
        for (var b = 0; b < 12; b++)
          KickHit(
            0.5 + b * 2.0,
            1,
            1.8,
            0.6,
            gateFade: kHoldFade,
          ).withHold(const KickHold(4.5, beatSec: 0.4)),
      ];
      double over(KickPower p) {
        final x = Float32List(2 * 25 * sr);
        for (var i = 0; i < x.length; i++) {
          x[i] = 0.2 * (rnd.nextDouble() - 0.5);
        }
        return renderZaag(
          x,
          sr,
          ZaagPlan(hits, const [Section(0, 25)], const [], 0.4),
          (_) => kick,
          ZaagOptions(power: p, sidechain: 0.6),
          noteHz: (_) => hz,
        ).holdVsMusicK;
      }

      final v = [for (final p in KickPower.values) over(p)];
      for (var i = 1; i < v.length; i++) {
        expect(v[i], greaterThan(v[i - 1] + 1.5), reason: '$v');
      }
    });

    test('Long zaag leads by default, also in settings from before', () {
      expect(_opts('Long zaag', KickMelody.song).power, KickPower.front);
      expect(_opts('Uptempo', KickMelody.song).power, KickPower.balanced);
      for (final p in zaagPresets) {
        final old = _opts(p.name, KickMelody.song).toJson()
          ..remove('power')
          ..remove('melody');
        final o = ZaagOptions.fromJson(withLongKicks(old));
        expect(presetMatches(p, o), isTrue, reason: p.name);
        // A saved edit stays as it was mixed.
        expect(ZaagOptions.fromJson(old).power, KickPower.balanced);
      }
    });
  });

  group('simple tuning', () {
    test('every answer shows as picked, on every style', () {
      for (final p in zaagPresets) {
        final base = _opts(p.name, KickMelody.song);
        for (final q in simpleQuestions) {
          final choices = q.choicesOf(base);
          expect(q.diceOf(base), hasLength(choices.length));
          // (Only the kick is not asked in every style.)
          expect(q.asked(base) || q.id == 'kick', isTrue);
          if (!q.asked(base)) continue;
          expect(choices[q.selected(base, base)].label, isNotEmpty);
          for (var i = 0; i < choices.length; i++) {
            if (!choices[i].works(base, base)) continue;
            final o = _opts(p.name, KickMelody.song);
            choices[i].apply(o, base);
            expect(q.selected(o, base), i, reason: '${p.name} ${q.title} $i');
            expect(o.minBpm, lessThanOrEqualTo(o.targetBpm));
            expect(o.maxBpm, greaterThanOrEqualTo(o.targetBpm));
          }
        }
        // "Just right" is the style's own speed.
        final o = _opts(p.name, KickMelody.song);
        simpleQuestion('speed').choices[2].apply(o, base);
        simpleQuestion('speed').choices[1].apply(o, base);
        expect(o.targetBpm, base.targetBpm);
      }
    });

    test('long kicks: the answer is what the drops get', () {
      final q = simpleQuestions.firstWhere((q) => q.title.contains('Long'));
      final base = _opts('Rawstyle', KickMelody.song);
      final o = _opts('Rawstyle', KickMelody.song)
        ..longKicks = LongKicks.auto
        ..highZaag = HighZaag.lots;
      // As the app comes: in every drop.
      expect(q.choices[q.selected(o, base)].label, 'Every drop');
      q.choices[1].apply(o, base);
      expect(o.highZaag, HighZaag.some);
      expect(q.selected(o, base), 1);
      // (Back to how the app comes: by the style, a lot in this one.)
      q.choices[2].apply(o, base);
      expect(o.highZaag, HighZaag.auto);
      expect(o.highNotes, HighZaag.lots);
      expect(q.selected(o, base), 2);
      // Off stays off.
      o.highZaag = HighZaag.off;
      q.choices[1].apply(o, base);
      q.choices[2].apply(o, base);
      expect(o.highZaag, HighZaag.off);
    });

    test('long kicks: what the tune or style is made of can\'t be less', () {
      final q = simpleQuestion('long');
      ZaagOptions made(String style, KickMelody m) =>
          _opts(style, m)..highZaag = HighZaag.lots;
      final base = _opts('Hardstyle', KickMelody.song);
      // Low motion: long kicks in every drop also when left to the take.
      final low = made('Hardstyle', KickMelody.low)
        ..longKicks = LongKicks.auto
        ..highZaag = HighZaag.some;
      expect(q.selected(low, base), 2);
      expect(q.choices[1].works(low, base), isFalse);
      expect(q.choices[1].whyNot!(low, base), contains('This tune'));
      expect(q.choices[0].works(low, base), isTrue);
      low.longKicks = LongKicks.off;
      expect(q.selected(low, base), 0);
      // The style of high long kicks, with any tune.
      final high = made(kHighStyle, KickMelody.song);
      expect(q.selected(high, high), 2);
      expect(q.choices[1].whyNot!(high, high), contains('This style'));
      // A remix made of long kicks plays them with "No" too.
      final remix = made('Hardstyle', KickMelody.remix)
        ..remixFlavor = RemixFlavor.long
        ..longKicks = LongKicks.off;
      expect(q.selected(remix, base), 2);
      expect(q.choices[0].works(remix, base), isFalse);
      expect(q.choices[1].works(remix, base), isFalse);
      expect(q.choices[2].works(remix, base), isTrue);
      // A mood takes what there is, and shows as picked.
      final sweet = simpleMoods.firstWhere((m) => m.label == 'Sweet');
      for (final o in [low, remix]) {
        sweet.apply(o, base);
        expect(sweet.on(o, base), isTrue);
        expect(q.selected(o, base), 2);
      }
    });

    test('the answer a style comes with is the style', () {
      for (final p in zaagPresets) {
        final base = _opts(p.name, KickMelody.song);
        final kept = '${base.toJson()}';
        for (final id in ['crazy', 'voice', 'drums', 'speed']) {
          final q = simpleQuestion(id);
          final lit = q.selected(base, base);
          final o = _opts(p.name, KickMelody.song);
          q.choices[lit].apply(o, base);
          expect('${o.toJson()}', kept, reason: '${p.name} $id');
          // Also after trying the others.
          for (final c in q.choices) {
            if (c.works(o, base)) c.apply(o, base);
          }
          q.choices[lit].apply(o, base);
          expect('${o.toJson()}', kept, reason: '${p.name} $id, back');
        }
      }
      // Another answer is the same on every style.
      final terror = _opts('Terror', KickMelody.song);
      final o = _opts('Terror', KickMelody.song);
      simpleQuestion('crazy').choices[2].apply(o, terror);
      expect((o.fills, o.pauses), (Fills.lots, Pauses.lots));
      // A saved style's own drums come back.
      final mine = _opts('Terror', KickMelody.song)..perc = Percussion.studio;
      final drums = simpleQuestion('drums');
      drums.choices[0].apply(o, mine);
      expect(o.perc, Percussion.off);
      drums.choices[1].apply(o, mine);
      expect(o.perc, Percussion.studio);
      drums.choices[1].apply(
        o,
        _opts('Hard', KickMelody.song)..perc = Percussion.off,
      );
      expect(o.perc, Percussion.style);
    });

    test('Hear it: the questions it can\'t play are marked', () {
      for (final p in zaagPresets) {
        ZaagOptions made() =>
            _opts(p.name, KickMelody.song)..highZaag = HighZaag.lots;
        final base = made();
        for (final q in simpleQuestions.where((q) => q.asked(base))) {
          final heard = <String>{};
          for (final c in q.choicesOf(base)) {
            final o = made();
            if (!c.works(o, base)) continue;
            c.apply(o, base);
            // (A tune can bring long kicks along; those are heard, the tune
            // is not.)
            if (q.id == 'tune') o.longKicks = LongKicks.always;
            heard.add(tasteKey(o, base, songBpm: 131));
          }
          // (One kick besides Auto: both are that one.)
          if (q.byStyle != null && q.choicesOf(base).length < 3) continue;
          expect(
            q.songOnly?.call(base) ?? false,
            heard.length == 1,
            reason: '${p.name} ${q.id}',
          );
        }
      }
    });

    test('a mood shows as picked, on every style, and never for another', () {
      for (final p in zaagPresets) {
        final base = _opts(p.name, KickMelody.song);
        for (final m in simpleMoods) {
          final o = _opts(p.name, KickMelody.song);
          m.apply(o, base);
          expect(m.on(o, base), isTrue, reason: '${p.name} ${m.label}');
          expect(o.style, p.name);
          expect(partyLevel(o, base), inInclusiveRange(0, 1));
        }
      }
      // From sleepy to monster.
      final base = _opts('Uptempo', KickMelody.song);
      double level(String mood) {
        final o = _opts('Uptempo', KickMelody.song);
        simpleMoods.firstWhere((m) => m.label == mood).apply(o, base);
        return partyLevel(o, base);
      }

      expect(level('Next door'), lessThan(level('Party')));
      expect(level('Party'), lessThan(level('Rave')));
      expect(level('Rave'), lessThan(level('Monster')));
      expect(
        {
          for (final v in [0.0, 0.3, 0.5, 0.7, 1.0]) partyWords(v),
        }.length,
        5,
      );
    });

    test('surprise me always changes something', () {
      final o = _opts('Long zaag', KickMelody.song);
      final base = _opts('Long zaag', KickMelody.song);
      final r = math.Random(2);
      for (var i = 0; i < 100; i++) {
        final before = '${o.toJson()}';
        surpriseMe(o, base, r);
        expect('${o.toJson()}', isNot(before));
        expect(o.style, 'Long zaag');
      }
    });

    test('surprise me leaves the hidden questions alone', () {
      final o = _opts('Terror', KickMelody.song);
      final base = _opts('Terror', KickMelody.song);
      final hidden = [
        for (final q in simpleQuestions)
          if (q.more) q,
      ];
      List<int> now() => [for (final q in hidden) q.selected(o, base)];
      final before = now();
      final r = math.Random(3);
      for (var i = 0; i < 60; i++) {
        surpriseMe(o, base, r, more: false);
        expect(now(), before);
      }
      var changed = false;
      for (var i = 0; i < 20; i++) {
        surpriseMe(o, base, r);
        changed |= '${now()}' != '$before';
      }
      expect(changed, isTrue);
    });

    for (final width in [560.0, 1400.0]) {
      testWidgets('the page at $width px', (t) async {
        final z = ZaagService.instance..load();
        z
          ..options = ZaagOptions()
          ..styleMix = []
          ..userStyles = []
          ..userStyle = ''
          ..tuneAdvanced = false
          ..tuneMore = false
          ..tuneOpen = {}
          ..result = null;
        z.applyPreset(presetNamed('Long zaag')!);
        t.view.physicalSize = Size(width, 4200);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          FluentApp(theme: FluentThemeData.dark(), home: const ZaagPage()),
        );
        await t.pump();
        expect(t.takeException(), isNull);
        // Simple first, no sliders of the advanced view.
        // (This style has one kick: it does not ask which.)
        bool there(SimpleQuestion q) => q.asked(z.options);
        expect(simpleQuestions.where((q) => !there(q)).single.id, 'kick');
        for (final q in simpleQuestions) {
          expect(
            find.text(q.title),
            q.more || !there(q) ? findsNothing : findsOneWidget,
          );
        }
        await t.tap(find.text('More to play with'));
        await t.pumpAndSettle();
        for (final q in simpleQuestions.where(there)) {
          expect(find.text(q.title), findsOneWidget);
          for (var i = 0; i < q.choices.length; i++) {
            expect(
              find.byKey(ValueKey('zaag-tile-${q.id}-$i')),
              findsOneWidget,
            );
          }
        }
        expect(t.takeException(), isNull);
        expect(find.text('Kick tempo'), findsNothing);

        await t.tap(find.text('Full power'));
        await t.tap(find.text('Low motion'));
        await t.pumpAndSettle();
        expect(z.options.power, KickPower.max);
        expect(z.options.melody, KickMelody.low);
        expect(find.text(KickMelody.low.help), findsOneWidget);

        // Another style keeps the melody, a reset puts it back.
        z.applyPreset(presetNamed('Uptempo')!);
        expect(z.options.melody, KickMelody.low);
        expect(z.options.power, KickPower.balanced);
        z.resetStyle();
        expect(z.options.melody, KickMelody.song);
        expect(z.styleState.modified, isFalse);
        await t.pumpAndSettle();

        await t.tap(find.text('Surprise me'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);

        await t.tap(find.text('Advanced'));
        await t.pumpAndSettle();
        await t.tap(find.text('Open all'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('Kick tempo'), findsOneWidget);
        expect(find.text('Kick power'), findsOneWidget);
        expect(find.text('Surprise me'), findsNothing);
        expect(find.byType(ComboBox<KickMelody>), findsOneWidget);
        await t.tap(find.text('Simple'));
        await t.pumpAndSettle();
        expect(find.text('Surprise me'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      });
    }
  });
}
