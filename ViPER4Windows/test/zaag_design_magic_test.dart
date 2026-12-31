// The magic of the kick designer: every kick it makes is a good one on one
// base, what is to stay stays, and the same seed gives the same kick.
//
// KICK_THROWS (in the environment): how many throws at each of the five
// levels; 2000 before a release, which takes about an hour.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_check.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design_magic.dart';
import 'package:viper4windows/services/zaag/zaag_design_names.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_move.dart';

final _throws = int.tryParse(Platform.environment['KICK_THROWS'] ?? '') ?? 12;

/// Whether anything can be laid over a kick yet (see shapeKick).
final _built = () {
  final k = readyKicks[1];
  final x = strikeBase(
    k.base,
    const BeatStrike(homeHz: 46.25, beat: 0.35, sec: 0.35),
  );
  final n = x.length ~/ 2;
  return !identical(shapeKick(x, k, beat: 0.35, hz: 46.25, frames: n), x);
}();
final _skip = _built ? null : 'needs the sound stage';

final _all = [
  for (final b in baseKicks)
    for (var t = 0; t < b.tones; t++) b.base.withTone(t),
];

/// Some kick to begin with.
KickDesign _some(int i) {
  if (i % 4 == 0) return readyKicks[1];
  final r = math.Random(i);
  return KickDesign(
    id: 'k_$i',
    base: _all[r.nextInt(_all.length)],
    beats: kKickBeats[1 + r.nextInt(kKickBeats.length - 1)],
    lowDb: r.nextDouble() * 2,
    hitDb: r.nextDouble() * 2,
    move: [BeatMove(Gallop.classic), if (r.nextBool()) BeatMove.own],
  );
}

/// What [s] keeps of [k].
String _part(KickDesign k, KickStay s) => switch (s) {
  KickStay.sound => '${k.base}',
  KickStay.hit => '${k.hitDb} ${k.hitMs}',
  KickStay.metal => '${k.metalDb} ${k.bright} ${k.dirt}',
  KickStay.low => '${k.lowDb} ${k.fall} ${k.fallMs}',
  KickStay.gallops => '${k.asMove?.key}',
  KickStay.length => '${k.beats}',
};

const _long = Timeout(Duration(hours: 3));

void main() {
  group('the check', () {
    test('lets every kick of the app pass, and the first one', () {
      for (final (i, b) in _all.indexed) {
        // (A third of them here; one without changes is its base.)
        if (i % 3 != 0) continue;
        final c = checkKick(KickDesign(id: 'k_1', base: b, beats: 2));
        expect(c.faults, isEmpty, reason: '$b');
        expect(c.loud, 0, reason: '$b');
      }
      expect(checkKick(readyKicks[1]).sign, 'Solid kick');
    }, timeout: _long);

    test(
      'hears what is wrong, and one click mends it',
      () {
        final k = KickDesign(
          id: 'k_1',
          base: const KickBase('Terror', 'terror_drive'),
          beats: 2,
        );
        final thin = k.copyWith(lowDb: -2, metalDb: 6);
        expect(checkKick(thin).worst, KickFault.thin);
        final sharp = k.copyWith(bright: 1, metalDb: 6);
        expect(checkKick(sharp).faults.keys, contains(KickFault.sharp));
        for (final x in [
          thin,
          sharp,
          k.copyWith(dirt: 1, bright: 1, metalDb: 6, hitDb: 6, lowDb: -2),
          k.copyWith(
            move: [
              BeatMove.drawn([for (var i = 0; i < 24; i++) i.isEven ? 0 : 24]),
            ],
          ),
        ]) {
          final m = repairKick(x);
          expect(checkKick(m).faults, isEmpty, reason: x.sound);
          expect(m.loud, checkKick(m).loud);
          expect((m.id, m.name, m.base), (x.id, x.name, x.base));
        }
        // What stays is left alone, also where that leaves a fault.
        final kept = repairKick(thin, stays: {KickStay.low, KickStay.metal});
        expect((kept.lowDb, kept.metalDb), (-2, 6));
      },
      skip: _skip,
      timeout: _long,
    );

    test('hears a low that is thin in fast hits', () {
      final k = KickDesign(
        id: 'k_1',
        base: const KickBase('Uptempo', 'uptempo_drop'),
        rhythmId: KickRhythm.ttt.id,
      );
      expect(checkKick(k).worst, KickFault.thin);
      expect(checkKick(k.copyWith(rhythmId: 'straight')).good, isTrue);
      expect(checkKick(repairKick(k)).good, isTrue);
    }, timeout: _long);
  });

  group('the wand', () {
    test('changes the part it touches and nothing else', () {
      for (var i = 0; i < 300; i++) {
        final k = _some(i);
        final part = KickPart.values[i % 6];
        final x = touchKick(k, part, seed: i);
        expect((x.id, x.rev, x.name, x.base), (k.id, k.rev, k.name, k.base));
        expect(x.sound, touchKick(k, part, seed: i).sound);
        List<Object?> of(KickDesign k, KickPart p) => switch (p) {
          KickPart.hit => [k.hitDb, k.hitMs],
          KickPart.fall => [k.fall, k.fallMs],
          KickPart.low => [k.lowDb],
          KickPart.metal => [k.metalDb, k.bright],
          KickPart.dirt => [k.dirt],
          KickPart.length => [k.beats],
        };
        for (final p in KickPart.values) {
          if (p != part) expect(of(x, p), of(k, p), reason: '$p by $part');
        }
        expect(x.move, k.move);
      }
      final k = readyKicks[1];
      for (final part in KickPart.values) {
        final changed = [
          for (var s = 0; s < 20; s++) touchKick(k, part, seed: s).sound,
        ];
        expect(changed, isNot(contains(k.sound)), reason: '$part');
        expect(changed.toSet().length, greaterThan(2), reason: '$part');
      }
      expect(
        touchKick(k, KickPart.fall, seed: 1, stays: {KickStay.low}),
        same(k),
      );
    });

    test('gives one beat another gallop', () {
      final k = KickDesign(
        id: 'k_1',
        base: const KickBase('KRACH', 'krach_dark'),
        beats: 4,
        move: [BeatMove(Gallop.favourite)],
      );
      for (var s = 0; s < 40; s++) {
        final x = touchKick(k, KickPart.metal, beat: 2, seed: s);
        expect(x.move, hasLength(4));
        for (var b = 0; b < 4; b++) {
          expect(x.move[b] == k.move[0], b != 2);
        }
        expect(x.metalDb, k.metalDb);
      }
      final short = k.copyWith(beats: 0.5);
      expect(touchKick(short, KickPart.metal, beat: 0, seed: 1), same(short));
      expect(touchKick(k, KickPart.metal, beat: 9, seed: 1), same(k));
    });
  });

  test(
    'a kick a wish or the wand made can be heard',
    () {
      var said = 0;
      for (var i = 0; i < 24; i++) {
        final k = throwDice(_some(i), seed: 31 * i + 5, wild: 0.8)!;
        final wish = KickWish.values[i % 7], part = KickPart.values[i % 6];
        final x = wishGood(k, wish), y = touchGood(k, part, seed: i);
        expect(checkKick(x.kick).faults, isEmpty, reason: '$i $wish');
        expect(checkKick(y).faults, isEmpty, reason: '$i $part');
        expect((x.kick.id, x.kick.base, y.id), (k.id, k.base, k.id));
        // (It says Magic where something became of it, and only there.)
        final did = x.kick.sound != k.sound;
        if (did) said++;
        expect(x.says.startsWith('Magic: '), did, reason: '$i $wish');
        if (did) {
          expect(
            heardApart(solidKick(k), x.kick),
            greaterThan(kHeard * .9),
            reason: '$i $wish',
          );
        }
        expect(solidKick(k).loud, closeTo(k.loud, 0.002));
      }
      expect(said, greaterThan(12));
      final k = readyKicks[1];
      expect(
        wishGood(k, KickWish.heavier, stays: {KickStay.low}).kick,
        same(k),
      );
    },
    skip: _skip,
    timeout: _long,
  );

  test('a wish does what its button says, in one plain sentence', () {
    var k = KickDesign(
      id: 'k_1',
      base: const KickBase('Terror', 'terror_drive'),
      beats: 4,
    );
    var r = wishKick(k, KickWish.better);
    expect(r.says, 'Magic: more low and a longer fall.');
    for (var i = 0; i < 6; i++) {
      r = wishKick(r.kick, KickWish.better);
    }
    expect(r.says, 'Nothing left to polish. Try the dice.');
    expect(r.kick.move.last.gallop, Gallop.twoSteps);
    expect((r.kick.id, r.kick.rev), ('k_1', 1));
    k = r.kick;
    expect(wishKick(k, KickWish.heavier).kick.lowDb, greaterThan(k.lowDb));
    expect(wishKick(k, KickWish.darker).kick.bright, lessThan(k.bright));
    expect(wishKick(k, KickWish.calmer).kick.depth, lessThan(k.depth));
    for (final w in KickWish.values) {
      var x = k;
      for (var i = 0; i < 20; i++) {
        x = wishKick(x, w).kick;
      }
      final end = wishKick(x, w);
      if (w == KickWish.calmer) continue; // (its gallop gets ever softer)
      expect(end.kick, same(x), reason: '$w');
      expect(end.says, isNot(startsWith('Magic')), reason: '$w');
      final kept = wishKick(k, w, stays: KickStay.values.toSet());
      expect(kept.kick, same(k), reason: '$w');
    }
    final short = wishKick(k.copyWith(beats: 0.5), KickWish.moreGallop);
    expect(short.says, startsWith("Short kicks don't gallop"));
  });

  group('the dice', () {
    for (final wild in const [0.0, 0.25, 0.5, 0.75, 1.0]) {
      test('throw good kicks at $wild', () {
        var others = 0;
        for (var i = 0; i < _throws; i++) {
          final k = _some(i), x = throwDice(k, seed: i, wild: wild)!;
          final c = checkKick(x);
          expect(c.faults, isEmpty, reason: '$i: ${x.sound}');
          expect(x.loud, closeTo(c.loud, 0.002));
          expect(x.id, isNot(k.id));
          expect((x.seed, x.rev, x.from.length), (i, 1, 0));
          expect(
            '${x.base} ${x.asMove?.key}',
            isNot('${k.base} ${k.asMove?.key}'),
          );
          if (wild < 0.35) expect(x.base.style, k.base.style);
          if (x.base.style != k.base.style) others++;
          if (x.base.style == kIndustrialStyle && x.move != k.move) {
            // (What it had before may stay.)
            final had = {for (final m in k.move) m.gallop};
            for (final m in x.move) {
              if (x.base.style == k.base.style && had.contains(m.gallop)) {
                continue;
              }
              expect(kSteadyGallops, contains(m.gallop), reason: '$i');
            }
          }
        }
        // (Now and then in the middle, mostly at the crazy end.)
        if (wild == 0.5) expect(others, inInclusiveRange(1, _throws ~/ 2));
        if (wild == 1) expect(others, greaterThan(_throws ~/ 2));
      }, timeout: _long);
    }

    test('a wish that nobody would hear says so', () {
      var most = 0;
      for (var i = 0; i < 12; i++) {
        var k = _some(i);
        for (var n = 0; n < 30; n++) {
          final x = wishGood(k, KickWish.heavier);
          if (x.kick.sound == k.sound) {
            expect(x.says, isNot(startsWith('Magic')));
            expect(x.kick, same(k));
            most++;
            break;
          }
          k = x.kick;
        }
      }
      expect(most, 12);
    }, timeout: _long);

    test('leave what is to stay, and give the same kick again', () {
      for (var i = 0; i < 24; i++) {
        final r = math.Random(i), k = _some(i);
        final stays = {
          for (final s in KickStay.values)
            if (r.nextBool()) s,
        };
        final x = throwDice(k, seed: i, wild: 0.9, stays: stays);
        if (stays.length == 6) {
          expect(x, isNull);
          continue;
        }
        for (final s in stays) {
          expect(_part(x!, s), _part(k, s), reason: '$i $s');
        }
        final y = throwDice(k, seed: i, wild: 0.9, stays: stays)!;
        expect((y.sound, y.id, y.name), (x!.sound, x.id, x.name));
      }
      expect(
        throwDice(readyKicks[1], seed: 1, stays: KickStay.values.toSet()),
        isNull,
      );
    }, timeout: _long);

    test('never throw one of the last ten again, and like the saved ones', () {
      String kind(KickDesign k) =>
          '${k.base} ${k.move.map((m) => m.key).join('+')}';
      final recent = <KickDesign>[];
      for (var i = 0; i < 14; i++) {
        final x = throwDice(readyKicks[1], seed: i, wild: 0.2, recent: recent)!;
        final last = recent.skip(math.max(0, recent.length - 10));
        expect(last.map(kind), isNot(contains(kind(x))));
        recent.add(x);
      }
    }, timeout: _long);
  });

  test('four kicks for a song differ and suit it', () {
    for (final style in [null, 'Terror', 'Long zaag', 'Industrial']) {
      final song = SongFacts(
        kickBpm: 185,
        homeHz: 49,
        vocals: style == null ? 0.9 : 0.2,
      );
      final cards = kicksForSong(song, style: style, seed: 3);
      expect(cards.map((c) => c.title), [
        'Fits best',
        'Heavier',
        'More gallop',
        'The wild one',
      ]);
      expect({
        for (final c in cards) '${c.kick.base} ${c.kick.asMove?.key}',
      }, hasLength(4));
      expect({for (final c in cards) c.kick.id}, hasLength(4));
      expect({for (final c in cards) c.kick.name}, hasLength(4));
      for (final c in cards) {
        final good = checkKick(c.kick, at: (bpm: 185, homeHz: 49));
        expect(good.faults, isEmpty, reason: '$style ${c.title}');
        expect(c.why, isNotEmpty);
      }
      if (style != null) {
        expect(cards.first.kick.base.style, style);
        expect(cards.last.kick.base.style, isNot(style));
      } else {
        expect(cards.first.kick.metalDb, lessThan(0));
      }
      // Its own way for each: the heavy one does not move as the first does,
      // and the next four have other kicks where there are any.
      expect(cards[1].kick.asMove?.key, isNot(cards[0].kick.asMove?.key));
      final favourite = cards[2].kick.move.every(
        (m) => m.gallop == Gallop.favourite,
      );
      expect(cards[2].why.endsWith('on every beat.'), favourite);
      final next = kicksForSong(
        song,
        style: style,
        seed: 4,
        seen: [for (final c in cards) c.kick.base],
      );
      if (style == 'Terror' || style == null) {
        expect(next.first.kick.base.kick, isNot(cards.first.kick.base.kick));
      }
      final again = kicksForSong(song, style: style, seed: 3);
      expect(again.map((c) => c.kick.sound), cards.map((c) => c.kick.sound));
    }
  }, timeout: _long);

  test('a mix is on the base of one of the two', () {
    expect(
      mixKicks(readyKicks[1], readyKicks[1].copyWith(lowDb: 3), seed: 1),
      [],
    );
    for (var i = 1; i < 7; i++) {
      final a = _some(2 * i), b = _some(2 * i + 1);
      if (a.base == b.base) continue;
      final cards = mixKicks(a, b, seed: i);
      expect(cards, hasLength(4));
      expect(cards[0].kick.base, a.base);
      expect(cards[1].kick.base, b.base);
      expect({cards[2].kick.base, cards[3].kick.base}, {a.base, b.base});
      for (final c in cards) {
        expect(c.kick.from, [a.id, b.id]);
        expect(checkKick(c.kick).faults, isEmpty, reason: '$i ${c.title}');
      }
      expect({for (final c in cards) c.kick.name}, hasLength(4));
    }
  }, timeout: _long);

  test('the rest of a collection fills its empty places only', () {
    for (final base in const [
      KickBase('KRACH', 'krach_dark'),
      KickBase('Uptempo', 'uptempo_drop'),
      KickBase('Industrial', 'industrial_anvil'),
    ]) {
      final main = readyKicks[1].copyWith(base: base);
      final c = KickCollection(
        id: 'c_1',
      ).put(0, main.id).put(KickJob.last.index, 'k_mine');
      final (:collection, :made) = makeTheRest(c, main, seed: 5);
      expect(made, hasLength(4));
      expect(collection.kicks.take(8), [
        main.id,
        for (final k in made) k.id,
        'k_mine',
        null,
        null,
      ]);
      expect(collection.rev, c.rev);
      expect(made.map((k) => k.beats).take(3), [2, 8, 0.5]);
      expect(made.last.beats, lessThanOrEqualTo(0.5));
      for (final k in made) {
        expect(k.base, base);
        expect(checkKick(k).faults, isEmpty, reason: '$base ${k.sound}');
        expect(k.name.split(' ').first, 'Midnight');
      }
      final full = makeTheRest(collection, main, seed: 6);
      expect(full.made, isEmpty);
      expect(full.collection.kicks, collection.kicks);
    }
  }, timeout: _long);

  test('names are plain, short and new', () {
    final r = math.Random(1);
    final taken = {
      for (final k in readyKicks) k.name,
      for (final b in baseKicks) b.label,
    };
    final app = taken.length;
    for (var i = 0; i < 1700; i++) {
      final n = newKickName(r, taken: taken.skip(app));
      expect(cleanKickName(n), n);
      expect(taken.add(n), isTrue);
    }
    final shown = {
      for (final b in baseKicks) ...[b.label, b.base.style],
      for (final g in Gallop.values) g.label,
    };
    for (final w in [...kickWordsFirst, ...kickWordsSecond]) {
      expect(shown, isNot(contains(w)));
      expect(w, matches(RegExp(r'^[A-Z][a-z]+$')));
    }
    for (final a in kickWordsFirst) {
      expect(newKickName(r, first: '$a Hammer').length, lessThan(25));
    }
    expect(newKickName(r, first: 'Donaudampfschiff 2').length, lessThan(25));
  });
}
