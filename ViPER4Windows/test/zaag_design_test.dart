// The user's own kicks as values: what is saved of them, how they get their
// ids and versions, and that a kick without changes is the kick it starts
// from.
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_check.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design_magic.dart';
import 'package:viper4windows/services/zaag/zaag_design_registry.dart';
import 'package:viper4windows/services/zaag/zaag_extra_moves.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_hold_mix.dart';
import 'package:viper4windows/services/zaag/zaag_kick_edits.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_move.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_strike.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';

/// [j] as it comes back from a file.
Object? file(Object? j) => jsonDecode(jsonEncode(j));

KickDesign again(KickDesign k) => KickDesign.fromJson(file(k.toJson()))!;

const _base = KickBase('KRACH', 'krach_dark');
KickDesign kick(String id, {int rev = 1, double lowDb = 0}) =>
    KickDesign(id: id, rev: rev, name: id, base: _base, lowDb: lowDb);

void main() {
  group('a kick', () {
    const written = '''
{"v":1,"id":"k_7f3a","rev":2,"name":"Midnight Hammer","seed":123,"made":"2026-12-28",
 "base":{"style":"KRACH","kick":"krach_dark","tone":0},
 "beats":4,
 "hit":{"db":2.1,"ms":38},
 "low":{"db":1,"fall":6,"fallMs":60},
 "metal":{"db":1.5,"bright":0.2},
 "dirt":0.3,
 "move":[{"g":"fav"},{"g":"fav"},{"g":"fav"},{"p":[0,0,1,3,7,12,14,12,8,5,3,3,2,2,3,4,4,6,6,6,5,4,2,1]}],
 "depth":1,"ticks":0.8,"rhythm":"straight",
 "loud":-0.6,"from":["k_11aa","k_90c2"]}''';

    test('is written as it is read', () {
      final k = KickDesign.fromJson(jsonDecode(written))!;
      expect(k.toJson(), jsonDecode(written));
      expect(jsonEncode(k.toJson()), jsonEncode(jsonDecode(written)));
      expect(again(k).sound, k.sound);
      expect(k.move[1].gallop, Gallop.favourite);
      expect(k.move[3].isDrawn, isTrue);
      expect(k.ref, 'k_7f3a@2');
      expect(k.isNeutral, isFalse);
    });

    test('keeps what it does not know, at every level', () {
      final j = jsonDecode(written) as Map<String, dynamic>;
      j['v'] = 7;
      j['room'] = {'size': 3};
      j['rhythm'] = 'polka';
      (j['base'] as Map)['octave'] = 1;
      (j['hit'] as Map)['shape'] = 'x';
      (j['low'] as Map)['wide'] = 0.5;
      (j['metal'] as Map)['pitch'] = [1, 2];
      (j['move'] as List)[0] = {'g': 'swirl', 'turn': 2};
      ((j['move'] as List)[3] as Map)['soft'] = true;
      final k = again(KickDesign.fromJson(j)!.copyWith(name: 'New'));
      expect(k.toJson(), {...j, 'name': 'New'});
      expect(k.move[0].gallop, Gallop.still);
      expect(k.move[0].isOwn, isFalse);
      expect(k.rhythm, KickRhythm.straight);
    });

    test('takes any number and stays inside of its ranges', () {
      final k = KickDesign.fromJson({
        'id': 'k_1',
        'rev': -4,
        'name': ' a · b / c\n${'x' * 40}',
        'base': {'style': 'Terror', 'kick': 'terror_drive', 'tone': -2},
        'beats': 5.2,
        'hit': {'db': 99, 'ms': 1},
        'low': 'much',
        'metal': {'db': 'loud', 'bright': -3},
        'dirt': 1e300,
        'move': 'all',
        'ticks': 'no',
        'from': [1, 'k_2', null],
      })!;
      expect(k.rev, 1);
      expect(k.name, startsWith('a b c xx'));
      expect(k.name.length, kNameLength);
      expect(k.base.tone, 0);
      expect(k.beats, anyOf(4, 6));
      expect(
        [k.hitDb, k.hitMs, k.lowDb, k.metalDb, k.bright],
        [6, 10, 0, 0, -1],
      );
      expect([k.dirt, k.depth, k.ticks, k.move.length], [1, 1, null, 1]);
      expect(k.from, ['k_2']);
      expect(again(k).toJson(), k.toJson());
      final odd = k.copyWith(lowDb: double.nan, metalDb: 1 / 3, bright: -1e-9);
      expect(odd.lowDb, 0);
      expect(again(odd).sound, odd.sound);
      expect(odd.sound, isNot(contains('-0')));
    });

    test('is none without an id or a base', () {
      for (final j in [
        null,
        3,
        'k',
        <Object?>[],
        {'id': 'k_1'},
        {'base': _base.toJson()},
        {'id': 'k@1', 'base': _base.toJson()},
        {'id': '../x', 'base': _base.toJson()},
      ]) {
        expect(KickDesign.fromJson(j), isNull, reason: '$j');
      }
    });

    test('knows what is heard of it', () {
      final k = kick('k_1');
      expect(k.isNeutral, isTrue);
      expect(k.asMove, isNull);
      // (Its length and rhythm change no sample of its start.)
      expect(k.copyWith(beats: 8, rhythmId: 'ttt').isNeutral, isTrue);
      expect(k.copyWith(name: 'x', id: 'k_2', rev: 9, seed: 4).sound, k.sound);
      for (final x in [
        k.copyWith(hitDb: 1),
        k.copyWith(lowDb: 1),
        k.copyWith(fall: 1),
        k.copyWith(metalDb: 1),
        k.copyWith(bright: 0.1),
        k.copyWith(dirt: 0.1),
        k.copyWith(loud: 0.1),
        k.copyWith(ticks: 0.0),
        k.copyWith(move: [BeatMove(Gallop.still)]),
        k.copyWith(
          move: [
            BeatMove.drawn(const [24]),
          ],
        ),
      ]) {
        expect(x.isNeutral, isFalse);
        expect(x.sound, isNot(k.sound));
      }
      expect(k.copyWith(ticks: 0.5).copyWith(ticks: null).ticks, isNull);
      expect(k.copyWith(hitMs: 20.0).copyWith(name: 'y').hitMs, 20);
    });

    test('goes round its gallops, long ones counted from the hit', () {
      final k = kick('k_1').copyWith(
        beats: 8,
        move: [BeatMove(Gallop.breath), BeatMove(Gallop.breath)],
      );
      expect([for (var b = 0; b < 5; b++) k.moveAt(b).at], [0, 1, 0, 1, 0]);
      final m = readyKicks[1];
      expect(
        [for (var b = 0; b < 5; b++) m.moveAt(b).move.id],
        ['fav', 'fav', 'fav', 'two', 'fav'],
      );
      expect(kick('k_1').withMove(m.asMove!).asMove, m.asMove);
    });

    test('has gallops with ids that stay', () {
      expect(
        Gallop.values.map((g) => g.id).join(' '),
        'own still fav light classic wave climb long short thirds two quick '
        'back breath skip walk horse lss ssl',
      );
      expect(
        KickRhythm.values.map((r) => r.id).join(' '),
        'straight long_one taa speed_up ttt',
      );
      expect(KickJob.values.length, kPlaces);
    });
  });

  test('ids and names', () {
    final a = newKickId(random: math.Random(1));
    expect(a, matches(r'^k_[0-9a-f]{8}$'));
    expect(newKickId(random: math.Random(1)), a);
    expect(newKickId(random: math.Random(1), taken: (id) => id == a), isNot(a));
    expect(newCollectionId(), startsWith('c_'));
    expect(splitRef('k_7f3a@2'), (id: 'k_7f3a', rev: 2));
    for (final x in ['k_7f3a', 'k_7f3a@0', 'k_7f3a@x', '@2', null, 3]) {
      expect(splitRef(x), isNull);
    }
    expect(refOfStyle(ownStyleName('c_12@3')), 'c_12@3');
    expect(refOfStyle('Terror'), isNull);
    expect(refOfStyle('own:'), isNull);
    // (Signs are counted, not halves of them.)
    final odd = cleanKickName('\u{1F941}' * 30);
    expect(odd.runes.length, kNameLength);
    expect(cleanKickName(' / · '), '');
    expect(kick('k_1').copyWith(name: ' / ').name, 'My kick');
  });

  group('a movement of one kick of an edit', () {
    final m = HitMove([BeatMove(Gallop.favourite)], ticks: 0.9);

    test('is short where it is one gallop, and whole where it is more', () {
      expect(m.toJson(), {'g': 'fav', 'ticks': 0.9});
      final many = readyKicks[1].asMove!;
      for (final x in [
        m,
        many,
        HitMove([
          BeatMove.drawn(const [0, 24]),
        ], depth: 0.4),
      ]) {
        expect(HitMove.fromJson(file(x.toJson())), x);
      }
      expect(HitMove.fromJson(const {'g': 'own'}), isNull);
      expect(HitMove.fromJson(null), isNull);
      expect(HitMove.fromJson(const {'g': 'swirl'})!.toJson(), {'g': 'swirl'});
    });

    test('goes with the hit through every change but a short one', () {
      const hold = KickHold(4, k: 1, beatSec: 0.35);
      final h = const KickHit(1, 1, 0, 1).withHold(hold).withMove(m);
      expect(h.withLen(2).withShift(1).withCut(KickCut.half).move, m);
      expect(h.copyAt(3).steppedUp(1).onGrid(0.3).asItIs.move, m);
      expect(h.shortOn(0.35).move, isNull);
      expect(h.withMove(null).move, isNull);
      expect(h.withMove(null).hold, hold);
      final s = KickSnap.of(h);
      expect(s.withBank(3).withGain(0.5).withStep(2).hit(4).move, m);
      expect(s.withFx(kKickFx[1]).withHold(hold).move, m);
      expect(s.withHold(null).move, isNull);
    });

    test('is saved beside the kick, and only where there is one', () {
      final plain = KickEdit(4, snap: KickSnap.of(const KickHit(1, 1, 0, 1)));
      expect(plain.toJson().keys, ['p', 's']);
      final e = plain.copyWith(snap: plain.snap!.withMove(m));
      expect(e.toJson(), {...plain.toJson(), 'v': m.toJson()});
      expect(KickEdit.fromJson(file(e.toJson()))!.snap!.move, m);
      expect(KickEdit.fromJson(file(plain.toJson()))!.snap!.move, isNull);
      final edits = KickEdits.none.put(plain);
      expect(edits.put(e).blockKey(0), isNot(edits.blockKey(0)));
    });
  });

  group('the library', () {
    final day = DateTime(2026, 12, 28);
    final set = KickCollection(id: 'c_1', name: 'Friday').put(0, 'k_1');
    KickLibrary two() => KickLibrary.empty
        .putKick(kick('k_1'))
        .putKick(kick('k_2'))
        .putCollection(set.put(2, 'k_2'));

    test('gives a kick a new version, and the collections it is in', () {
      final l = two();
      expect(l.kicks.map((k) => k.ref), ['k_2@1', 'k_1@1']);
      expect(l.collection('c_1')!.lean, 'KRACH');
      expect(l.putKick(kick('k_1')), same(l));
      expect(l.putCollection(l.collections.single), same(l));
      final next = l.putKick(kick('k_1', lowDb: 1));
      expect(next.kick('k_1')!.ref, 'k_1@2');
      expect(next.kick('k_2')!.ref, 'k_2@1');
      expect(next.collection('c_1')!.ref, 'c_1@2');
      expect(l.kick('k_1')!.lowDb, 0);
    });

    test('deletes, brings back and forgets', () {
      final l = two().dropKick('k_1', day);
      expect(l.kick('k_1'), isNull);
      expect(l.collection('c_1')!.kicks.take(3), [null, null, 'k_2']);
      expect(l.collection('c_1')!.rev, 2);
      expect(l.gone.single.at, '2026-12-28');
      expect(l.taken('k_1'), isTrue);
      expect(l.bringBack('k_1').kick('k_1')!.rev, 1);
      expect(l.bringBack('k_1').gone, isEmpty);
      // Saved again: never a version some edit has another sound under.
      final saved = l.putKick(kick('k_1', lowDb: 2));
      expect(saved.kick('k_1')!.rev, 2);
      expect(saved.gone, isEmpty);
      expect(l.swept(DateTime(2027, 1, 27)), same(l));
      expect(l.swept(DateTime(2027, 1, 28)).gone, isEmpty);
    });

    test('gives an edit copies that no later change reaches', () {
      final l = two();
      final u = l.use('c_1', mode: DesignMode.join, share: 0.75)!;
      final j = u.toJson();
      expect([j['use'], j['id'], j['share']], ['with', 'c_1@1', 0.75]);
      final back = DesignUse.fromJson(file(j))!;
      expect(back.toJson(), j);
      expect(back.packs.single.kicks.take(3), ['k_1@1', null, 'k_2@1']);
      final both = back.plus(l.putKick(kick('k_1', lowDb: 1)).use('k_1')!);
      expect(both.kick('k_1@1')!.lowDb, 0);
      expect(both.kick('k_1@2')!.lowDb, 1);
      expect(l.use('k_9'), isNull);
      expect(DesignUse.fromJson(null), isNull);
      expect(l.use('k_1')!.toJson().keys, ['defs']);
    });

    test('is written as it is read, with what it does not know', () {
      final l = two()
          .dropKick('k_2', day)
          .withDraft(
            KickDraft(
              readyKicks[1],
              steps: [kick('k_1'), readyKicks[1]],
              at: 1,
              collection: 'c_1',
              stays: {KickStay.low, KickStay.gallops},
            ),
          )
          .withWindow((x: 0, y: -8, w: 1400, h: 900));
      final j = file(l.toJson()) as Map<String, dynamic>;
      j['v'] = 3;
      j['colour'] = 'red';
      (j['collections'] as List)[0]['icon'] = 'star';
      (j['draft'] as Map)['zoom'] = 2;
      final back = KickLibrary.fromJson(j)!;
      expect(file(back.toJson()), j);
      expect(back.lost, 0);
      expect(back.draft!.stays, {KickStay.low, KickStay.gallops});
      expect(back.window!.y, -8);
      // (Also after a change.)
      expect(back.putKick(kick('k_5')).toJson()['colour'], 'red');
    });

    test('counts what it can not read and keeps the rest', () {
      final l = KickLibrary.fromJson({
        'kicks': [
          kick('k_1').toJson(),
          7,
          {'id': 'k_2'},
          kick('k_1').toJson(),
        ],
        'collections': 'none',
        'draft': {'kick': 1},
        'window': {'x': 1},
      })!;
      expect(l.kicks.single.id, 'k_1');
      expect(l.lost, 5);
      expect(l.window, isNull);
      expect(KickLibrary.fromJson('x'), isNull);
      expect(KickLibrary.fromJson(<String, Object?>{})!.lost, 0);
    });

    test('has room for so many', () {
      var l = KickLibrary(
        kicks: [for (var i = 0; i < kMostKicks; i++) kick('k_$i')],
      );
      expect(l.kicksFull, isTrue);
      l = l.putKick(kick('k_new'));
      expect(l.kicks.length, kMostKicks);
      expect(l.putKick(kick('k_3', lowDb: 1)).kick('k_3')!.rev, 2);
    });
  });

  test('a collection has its places', () {
    final c = KickCollection(id: 'c_1').put(0, 'k_1').put(3, 'k_2');
    expect(c.kicks.length, kPlaces);
    expect(c.free, 1);
    expect(c.swap(0, 3)[KickJob.main], 'k_2');
    expect(c.swap(0, 3)[KickJob.quick], 'k_1');
    // (More places than this version has stay.)
    final more = KickCollection.fromJson({
      'id': 'c_1',
      'kicks': [for (var i = 0; i < 12; i++) 'k_$i'],
    })!;
    expect(more.kicks.length, 12);
    expect(more.free, isNull);
  });

  group('the kicks to start from', () {
    test('are all of the app but those that only open or lead in', () {
      final own = baseKicks.where((b) => !b.base.ofStyle);
      expect(own.length, 42);
      expect(baseKicks.length, 62);
      final styles = {for (final b in baseKicks) b.base.style};
      expect(styles, {
        for (final p in zaagPresets)
          if (p.name != latinGrowl.name) p.name,
      });
      expect(
        baseKicks.map((b) => b.label).toSet().length,
        baseKicks.length,
        reason: 'two with the same name',
      );
      for (final o in ownKicks.values) {
        for (final b in SynthBank.of(o)) {
          final base = baseOfBank(b);
          final only = b.flavor == o.breakDrop || b.flavor == o.intoDrop;
          expect(base == null, only, reason: b.name);
          if (base != null) expect(flavorOfBase(base), b.flavor);
        }
      }
      expect(baseOfBank(SynthBank(latinGrowl, 0)), isNull);
      expect(baseKickOf(readyKicks[1].base), isNotNull);
    });

    test('sound as their banks do, also in a design without changes', () {
      const beat = 60 / 170;
      final o = ZaagOptions(longKrach: LongKrach.electric)
        ..kickFinish = KickFinish.studio;
      final striker = BankStriker(o, kickBeat: beat, sr: 44100, takes: false);
      for (final b in baseKicks) {
        for (var tone = 0; tone < b.tones; tone++) {
          final base = b.base.withTone(tone);
          final bank = SynthBank(
            styleVoice(base.style),
            tone,
            flavorOfBase(base),
          );
          expect(baseOfBank(bank), base);
          final home = bank.hz(0); // (F)
          final design = KickDesign(id: 'k_1', base: base);
          // The bank's kick, then its long form.
          const hit = KickHit(0, 1, beat, 1);
          final want = striker.strike(bank, hit, 0, 5);
          final long = striker.held(bank, hit, home, 5, 33075)!;
          final got = strikeDesign(
            design,
            BeatStrike(homeHz: home, beat: beat, sec: beat * 2),
          );
          final held = strikeDesign(
            design,
            BeatStrike(
              homeHz: home,
              beat: beat,
              sec: 0.75,
              cut: KickCut.double,
              held: true,
            ),
          );
          void same(List<double> a, List<double> b, int n) {
            for (var i = 0; i < n; i++) {
              if (a[i] != b[i]) fail('$base differs at $i: ${a[i]} ${b[i]}');
            }
          }

          // (A kick that is over before the beat is: silence from there on.)
          final n = math.min(want.length, 2 * (0.9 * beat * 44100).round());
          same(got, want, n);
          expect(got.length, 2 * (2 * beat * 44100).round());
          expect(held.length, long.length);
          same(held, long, long.length);
        }
      }
    }, timeout: const Timeout(Duration(minutes: 5)));
  });

  // What is still to be built keeps to its word in the meantime.
  group('the seams', () {
    test('a movement laid over nothing gives the strike itself', () {
      final x = strikeBase(
        _base,
        const BeatStrike(homeHz: 46.25, beat: 0.35, sec: 0.35),
      );
      final n = x.length ~/ 2;
      expect(
        shapeKick(x, kick('k_1'), beat: 0.35, hz: 46.25, frames: n),
        same(x),
      );
      final short = shapeKick(
        x,
        kick('k_1'),
        beat: 0.35,
        hz: 46.25,
        frames: n - 100,
      );
      expect(short, x.sublist(0, 2 * (n - 100)));
      expect(
        gallopSteps(BeatMove.drawn(List.filled(24, 30))),
        List.filled(24, kMoveGone),
      );
    });

    test('extra moves that are off give the hits themselves', () {
      final hits = [const KickHit(0, 1, 0, 1)];
      expect(const ExtraMoves().isNothing, isTrue);
      expect(
        layExtraMoves(
          hits,
          what: const ExtraMoves(),
          parts: const [],
          baseOf: (_) => null,
          bankOf: (_) => null,
          beatTime: (b) => b,
        ),
        same(hits),
      );
      expect(ExtraGallops.named(null), ExtraGallops.off);
      expect(ExtraGallops.named('often'), ExtraGallops.often);
    });

    test('designs are found by version, in each isolate on its own', () async {
      addTearDown(DesignRegistry.clear);
      final u = KickLibrary.empty
          .putKick(kick('k_1'))
          .putCollection(KickCollection(id: 'c_1').put(0, 'k_1'))
          .use('c_1')!;
      DesignRegistry.use(u);
      DesignRegistry.register([kick('k_1', rev: 2, lowDb: 1)]);
      expect(DesignRegistry.kick('k_1@1')!.lowDb, 0);
      expect(DesignRegistry.kick('k_1@2')!.lowDb, 1);
      expect(DesignRegistry.soundsLike('own:c_1@1'), 'KRACH');
      expect(DesignRegistry.soundsLike('own:k_1@2'), 'KRACH');
      expect(DesignRegistry.soundsLike('Terror'), 'Terror');
      expect(await _known(null), isFalse);
      expect(await _known(u), isTrue);
    });

    test('magic works on another isolate and leaves the base there is', () {
      final a = kick('k_1'), b = readyKicks[1];
      expect(throwDice(a, seed: 1, stays: KickStay.values.toSet()), isNull);
      expect(mixKicks(a, a, seed: 1), isEmpty);
      for (final c in mixKicks(a, b, seed: 1)) {
        expect([a.base, b.base], contains(c.kick.base));
        expect(c.kick.from, [a.id, b.id]);
      }
      expect(checkKick(a).good, isTrue);
      expect(checkKick(a).sign, 'Solid kick');
    });
  });
}

/// Whether a new isolate knows the kick after it was handed [u].
Future<bool> _known(DesignUse? u) => Isolate.run(() {
  DesignRegistry.use(u);
  return DesignRegistry.kick('k_1@1') != null;
});
