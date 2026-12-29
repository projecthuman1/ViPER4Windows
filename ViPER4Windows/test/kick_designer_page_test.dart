// The page of the kick designer and the controller behind it: loading, magic,
// saving, the keys, and what is said when something is empty or goes wrong.
// (The magic runs at once here; the real isolate has a test of its own.)
import 'dart:io';
import 'dart:math' as math;

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/kick_designer.dart';
import 'package:viper4windows/pages/kick_designer_model.dart';
import 'package:viper4windows/pages/kick_designer_pictures.dart';
import 'package:viper4windows/pages/kick_designer_side.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design_magic.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// Does every job at once, or none of them.
class _Now implements DesignerWork {
  bool fails = false;
  int jobs = 0;
  @override
  Future<T> run<T>(T Function() job, {bool soon = true}) async {
    jobs++;
    if (fails) throw StateError('no');
    return job();
  }

  @override
  void close() {}
}

const _song = DesignerSong(
  id: 'a',
  facts: SongFacts(kickBpm: 184, homeHz: 49),
  style: 'KRACH',
);

late Directory _dir;
late DesignStore _store;
late _Now _work;

KickDesignerModel _model({DesignerSong? song}) => KickDesignerModel(
  store: _store,
  magic: _work,
  measure: _work,
  random: math.Random(5),
  song: song,
);

/// Lets a job and what comes after it happen.
Future<void> _beat([int ms = 0]) => Future.delayed(Duration(milliseconds: ms));

/// Until [done], however busy the computer is (10 s at the most).
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 1000 && !done(); i++) {
    await _beat(10);
  }
}

Future<KickDesignerModel> _open(
  WidgetTester t, {
  Size size = const Size(1180, 760),
  VoidCallback? onClose,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late KickDesignerModel m;
  await t.pumpWidget(
    FluentApp(
      themeMode: ThemeMode.dark,
      darkTheme: appTheme(),
      home: KickDesignerPage(
        onClose: onClose ?? () {},
        makeModel: () => m = _model(),
      ),
    ),
  );
  await t.pump(const Duration(milliseconds: 100));
  await t.pump(const Duration(seconds: 1));
  return m;
}

Future<void> _shut(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  _store.flushNow();
  await t.pump(const Duration(seconds: 1));
}

void main() {
  // (With the letters the app has: how wide they are is what is tried here.)
  setUpAll(() async {
    final inter = File('assets/fonts/Inter.ttf').readAsBytesSync();
    await (FontLoader(
      'Inter',
    )..addFont(Future.value(ByteData.sublistView(inter)))).load();
  });
  setUp(() async {
    _dir = Directory.systemTemp.createTempSync('kick_page');
    _store = DesignStore()..settingsPath = '${_dir.path}/kicks.json';
    await _store.load();
    _work = _Now();
  });
  tearDown(() {
    KickDesigner.song.value = null;
    _store.dispose();
    _dir.deleteSync(recursive: true);
  });

  group('the controller', () {
    test(
      'it opens with the first kick, and later with what was there',
      () async {
        final a = _model();
        expect(a.kick.name, 'Grumpy Hammer');
        expect((a.canUndo, a.canRedo, a.isMine), (false, false, false));
        a
          ..step(a.kick.copyWith(dirt: .8))
          ..toggleStay(KickStay.low)
          ..setWild(.9);
        a.close();
        final b = _model();
        expect((b.kick.dirt, b.steps.length, b.stepAt), (.8, 2, 1));
        expect(b.stays, {KickStay.low});
        expect(b.wild, .9);
        b.undo();
        expect(b.kick.dirt, .174);
        b.redo();
        expect(b.kick.dirt, .8);
        b.close();
      },
    );

    test(
      'a ready-made kick stays what it is: a change is another kick',
      () async {
        final m = _model();
        final ready = readyKicks.first;
        expect(m.kick.sound, ready.sound);
        m
          ..chosen = 1
          ..gallop(Gallop.light);
        expect(m.kick.name, 'Grumpy Hammer 2');
        expect(readyKick(m.kick.id), isNull);
        expect(m.library.kicks, isEmpty);
        m.undo();
        expect((m.kick.id, m.kick.sound), (ready.id, ready.sound));
        // Saved it is one of the user's, and only once.
        await m.save();
        expect(m.isMine, isTrue);
        final id = m.kick.id;
        expect(readyKick(id), isNull);
        m.open(ready.id);
        await m.save();
        expect((m.kick.id, m.library.kicks.length), (id, 1));
        m
          ..open(ready.id)
          ..rename('Dad Hammer');
        expect(readyKick(m.kick.id), isNull);
        m.putAt(3, ready.id);
        expect(m.places[3]!.id, id);
        // Its level is as it was heard, also at the song's tempo.
        m
          ..open(ready.id)
          ..song = _song;
        await _beat(120);
        expect(m.check!.good, isTrue);
        expect(m.kick.loud, ready.loud);
        m.close();
      },
    );

    test(
      'a kick that is asked for comes as a step, with its collection',
      () async {
        final m = _model();
        await m.save();
        final set = m.collection.id, first = m.kick;
        m
          ..newCollection()
          ..dice();
        await _beat();
        final before = m.kick;
        m.show(first, collection: set);
        expect((m.kick.id, m.collection.id), (first.id, set));
        m.undo();
        expect(m.kick.id, before.id);
        m.close();
        // The same with the window shut.
        final d = KickDesigner.draftWith(_store.library, first, set);
        expect(d.kick.id, first.id);
        expect(d.steps.last.id, first.id);
        expect(d.steps[d.at - 1].id, before.id);
        expect(d.collection, set);
        final again = KickDesigner.draftWith(
          _store.library.withDraft(d),
          first,
          '',
        );
        expect(again.steps.length, d.steps.length);
      },
    );

    test('every gallop has its tile, the two favourites near the front', () {
      expect(kGallopTiles.toSet(), Gallop.values.toSet());
      expect(kGallopTiles, hasLength(Gallop.values.length));
      expect(kGallopTiles.indexOf(Gallop.favourite), lessThan(4));
      expect(
        kGallopTiles.indexOf(Gallop.longShort),
        kGallopTiles.indexOf(Gallop.favourite) + 1,
      );
    });

    test('60 steps are kept, and one that changes nothing is none', () {
      final m = _model();
      final heard = <bool>[];
      m.asks.listen((a) => heard.add(a.pulled));
      m.step(m.kick);
      expect(m.steps, hasLength(1));
      expect(heard, [false]);
      for (var i = 0; i < 80; i++) {
        m.step(m.kick.copyWith(dirt: (i % 50) / 50));
      }
      expect((m.steps.length, m.stepAt), (60, 59));
      m.goTo(3);
      m.step(m.kick.copyWith(beats: 8));
      expect((m.steps.length, m.canRedo), (5, false));
      m.pull(m.kick.copyWith(beats: 2));
      expect((m.kick.beats, m.shown.beats, heard.last), (8.0, 2.0, true));
      m.close();
    });

    test('a click starts from a kick, the next one takes its next tone', () {
      final m = _model();
      const wall = KickBase('KRACH', 'krach_wall');
      m.start(wall);
      expect((m.kick.name, m.kick.isNeutral, m.kick.beats), ('Wall', true, 4));
      m.step(m.kick.copyWith(dirt: .5));
      for (final tone in [1, 2, 0]) {
        m.nextTone();
        expect((m.kick.base.tone, m.kick.dirt), (tone, .5));
      }
      m.close();
    });

    test('a changed kick of the collection is saved when another one comes, '
        'and a click on what it is made from leaves it alone', () async {
      final m = _model();
      const dark = KickBase('KRACH', 'krach_dark');
      m.start(dark);
      await m.save();
      final id = m.kick.id;
      m.step(m.kick.copyWith(dirt: .63));
      expect((m.isMine, m.isSaved), (true, false));
      // Its tone buttons change it, its row in the list starts anew.
      m.start(m.kick.base);
      expect(m.kick.id, isNot(id));
      expect((m.kick.isNeutral, m.isMine), (true, false));
      expect(m.library.kick(id)!.dirt, .63);
      expect(m.note.value!.text, contains('is saved.'));
      expect(m.places.first!.dirt, .63);
      // Steps back go through the change, and what is in hand counts.
      m.undo();
      expect((m.kick.id, m.kick.dirt), (id, .63));
      m.undo();
      expect((m.kick.id, m.kick.dirt), (id, 0));
      m.open(readyKicks.first.id);
      expect(m.library.kick(id)!.dirt, 0);
      // One that is in no collection is never saved by itself.
      m.step(readyKicks[1].copyWith(dirt: .9));
      final many = m.library.kicks.length;
      m.start(dark);
      expect(m.library.kicks, hasLength(many));
      m.close();
    });

    test(
      'a name that comes while magic works stays, and the last wish waits',
      () async {
        final m = _model(song: _song);
        m.start(const KickBase('KRACH', 'krach_dark'));
        await m.save();
        m.wish(KickWish.darker);
        expect(m.busy, DesignerBusy.wish);
        m
          ..rename('Mine alone')
          ..wish(KickWish.rougher)
          ..wish(KickWish.calmer);
        expect(m.nextWish, KickWish.calmer);
        await _beat();
        expect(m.nextWish, isNull);
        await _beat();
        expect((m.kick.name, m.busy), ('Mine alone', null));
        expect((m.kick.bright < 0, m.kick.metalDb < 0), (true, true));
        expect(m.isMine, isTrue);
        m.close();
      },
    );

    test(
      'the rest of a collection is made while something else goes on',
      () async {
        final m = _model(song: _song);
        m.start(const KickBase('KRACH', 'krach_dark'));
        await m.save();
        var done = 0;
        final rest = m.makeRest(done: () => done++);
        expect((m.resting, m.busy), (true, null));
        m.step(m.kick.copyWith(dirt: .4));
        m.rhythm(KickRhythm.ttt);
        await rest;
        expect((m.resting, done), (false, 1));
        expect(m.library.kicks, hasLength(6));
        expect(m.kick.dirt, .4);
        m.close();
      },
    );

    test('the dice, the wand and the wishes make a step each', () async {
      final m = _model(song: _song);
      m.dice();
      expect(m.busy, DesignerBusy.dice);
      await _beat();
      expect((m.busy, m.steps.length), (null, 2));
      expect(m.note.value!.text, 'Meet ${m.kick.name}');
      final id = m.kick.id;
      // (Another one than the dice gave: of the same one only the tone would change.)
      final other = m.kick.base.kick == 'krach_dark'
          ? 'krach_wall'
          : 'krach_dark';
      m
        ..start(KickBase('KRACH', other))
        ..wand = true
        ..touch(KickPart.low);
      expect(m.wand, isFalse);
      expect(m.shown.lowDb, isNot(m.kick.lowDb), reason: 'seen at once');
      await _beat();
      expect(m.kick.lowDb, isNot(0));
      expect(m.kick.id, isNot(id));
      m.wish(KickWish.darker);
      await _beat();
      expect(m.kick.bright, lessThan(0));
      expect(m.note.value!.text, startsWith('Magic: '));
      m.close();
    });

    test('what stays, stays, and it says so', () async {
      final m = _model();
      m.toggleStay(KickStay.low);
      m.touch(KickPart.fall);
      expect(m.note.value!.text, startsWith('That part stays as it is.'));
      expect((m.busy, m.steps.length), (null, 1));
      for (final s in KickStay.values.where((s) => !m.stays.contains(s))) {
        m.toggleStay(s);
      }
      m.dice();
      expect(m.note.value!.text, startsWith('Everything is staying'));
      m.close();
    });

    test('whoever pulls meanwhile keeps what he pulled', () async {
      final m = _model();
      m.dice();
      final mine = m.kick.copyWith(dirt: .9);
      m.step(mine);
      await _beat();
      expect((m.kick.dirt, m.steps.length, m.busy), (.9, 2, null));
      m.close();
    });

    test('magic that fails leaves the last kick', () async {
      final m = _model(song: _song);
      _work.fails = true;
      final was = m.kick;
      for (final go in [m.dice, m.forSong]) {
        go();
        await _beat();
        expect(m.kick, same(was));
        expect((m.busy, m.cards), (null, null));
        expect(
          m.note.value!.text,
          'That one did not work out. Your last kick is still here.',
        );
      }
      m.close();
    });

    test('cards: made, heard, taken or left', () async {
      final m = _model();
      m.forSong();
      expect(m.note.value!.text, 'Open a song in Zaagify first.');
      expect(m.cards, isNull);
      m.song = _song;
      m.forSong();
      expect(m.cards!.cards, isNull);
      await _beat();
      expect(m.cards!.cards, hasLength(4));
      final heard = <KickDesign>[];
      m.asks.listen((a) => heard.add(a.kick));
      m.playCard(2);
      expect(heard.single, same(m.cards!.cards![2].kick));
      final names = {for (final c in m.cards!.cards!) c.kick.id};
      m.moreCards();
      await _beat();
      expect(names, isNot(contains(m.cards!.cards!.first.kick.id)));
      m.closeCards();
      expect((m.cards, m.steps.length), (null, 1));

      m
        ..setParent(0, m.kick)
        ..setParent(1, m.kick)
        ..mix();
      await _beat();
      expect(m.note.value!.text, startsWith('Those two are twins.'));
      m
        ..setParent(
          1,
          KickDesign(id: 'k_2', base: const KickBase('Terror', 'terror_drive')),
        )
        ..mix();
      await _beat();
      final third = m.cards!.cards![2].kick;
      m.takeCard(2);
      expect((m.kick.id, m.cards), (third.id, null));
      m.close();
    });

    test('the sign: measured, mended, and at the right level', () async {
      final m = _model();
      expect(m.check, isNull);
      await _until(() => m.check != null);
      expect(m.check!.sign, 'Solid kick');
      expect(m.outline!.kick.id, m.kick.id);
      m.step(m.kick.copyWith(lowDb: -2, metalDb: 6));
      await _until(() => m.check?.good == false);
      expect(m.check!.good, isFalse);
      expect(m.steps, hasLength(2));
      m.fix();
      await _until(() => m.check?.good == true);
      expect(m.check!.good, isTrue);
      expect(m.steps, hasLength(3));
      expect(m.kick.loud, closeTo(m.check!.loud, .05));
      m.close();
    });

    test('a kick with a thin low is not told off for fast hits it plays '
        'slower', () async {
      final m = _model();
      m.step(
        KickDesign(
          id: 'k_9',
          base: const KickBase('Uptempo', 'uptempo_beep', 2),
          beats: 4,
          rhythmId: 'ttt',
        ),
      );
      await _beat(100);
      expect(m.check!.good, isTrue);
      m.close();
    });

    test('saving: first free place, then the same kick again', () async {
      final m = _model();
      await m.save();
      expect(m.note.value!.text, '"Grumpy Hammer" is saved as Main.');
      expect((m.isMine, m.isSaved), (true, true));
      expect(m.library.kicks.single.made, isNotEmpty);
      expect(m.library.collections.single.kicks.first, m.kick.id);
      m.step(m.kick.copyWith(dirt: .9));
      expect(m.isSaved, isFalse);
      expect(m.places.first!.dirt, .9, reason: 'heard as it is now');
      await m.save();
      expect(m.library.kicks.single.dirt, .9);
      expect(m.library.kicks.single.rev, greaterThan(1));
      expect(m.library.collections.single.kicks[1], isNull);
      m.close();
    });

    test('a full collection, and another one', () async {
      final m = _model();
      for (var i = 0; i < 8; i++) {
        m.dice();
        await _beat();
        await m.save();
      }
      expect(m.collection.free, isNull);
      m.dice();
      await _beat();
      await m.save();
      expect(m.note.value!.text, contains('This collection is full.'));
      expect(m.library.kicks, hasLength(9));
      m.nextCollection();
      expect(m.note.value!.text, startsWith('This is your only collection.'));
      final first = m.collection.id;
      m.newCollection();
      expect((m.collection.isEmpty, m.library.collections.length), (true, 1));
      await m.saveAt(3);
      expect(m.library.collections, hasLength(2));
      m.nextCollection();
      expect(m.collection.id, first);
      final a = m.collection.kicks[0], b = m.collection.kicks[1];
      m.swap(0, 1);
      expect(m.collection.kicks.take(2), [b, a]);
      m.takeOut(0);
      expect(m.collection.kicks[0], isNull);
      expect(m.library.kick(b), isNotNull);
      m.close();
    });

    test('the rest of a collection is made from its main kick', () async {
      final m = _model();
      var done = 0;
      await m.makeRest(done: () => done++);
      expect(done, 1);
      expect([for (final p in m.places) p != null].take(6), everyElement(true));
      expect(m.library.kicks, hasLength(6));
      await m.makeRest();
      expect(m.note.value!.text, startsWith('Every place is taken.'));
      m.close();
    });

    test('delete can be taken back, also out of the collection', () async {
      final m = _model();
      await m.save();
      final id = m.kick.id;
      m.copy(id);
      expect(m.library.kicks.first.name, 'Grumpy Hammer 2');
      m.delete(id);
      expect(m.library.kick(id), isNull);
      expect(m.places.first, isNull);
      expect((m.kick.id, m.isMine), (id, false), reason: 'still in hand');
      expect(m.note.value!.action, 'Undo');
      m.note.value!.onAction!();
      expect(m.library.kick(id), isNotNull);
      expect(m.collection.kicks.first, id);
      expect(m.library.gone, isEmpty);
      m.close();
    });

    test('the real isolate gives the same, and an error no silence', () async {
      final w = IsolateWork();
      final k = readyKicks[1];
      final got = await Future.wait([
        w.run(() => throwDice(k, seed: 7)!.sound, soon: false),
        w.run(() => 5),
      ]);
      expect(got, [throwDice(k, seed: 7)!.sound, 5]);
      await expectLater(
        w.run<int>(() => throw const FormatException('x')),
        throwsStateError,
      );
      expect(await w.run(() => 6), 6);
      w.close();
    });
  });

  test('every kind of magic goes through the real isolate', () async {
    final m = KickDesignerModel(
      store: _store,
      random: math.Random(3),
      song: _song,
    );
    Future<void> ready() async {
      for (var i = 0; i < 1000 && m.busy != null; i++) {
        await _beat(10);
      }
      expect(m.busy, isNull);
      expect(m.note.value?.text ?? '', isNot(contains('did not work out')));
    }

    for (final go in <VoidCallback>[
      m.dice,
      () => m.touch(KickPart.metal),
      () => m.touch(KickPart.metal, beat: 0),
      () => m.wish(KickWish.brighter),
    ]) {
      m.step(readyKicks[1]);
      final was = m.kick.sound;
      go();
      expect(m.busy, isNotNull);
      await ready();
      expect(m.kick.sound, isNot(was));
    }
    m.forSong();
    await ready();
    expect(m.cards!.cards, hasLength(4));
    m
      ..closeCards()
      ..setParent(0, m.kick)
      ..setParent(1, readyKicks[1])
      ..mix();
    await ready();
    expect(m.cards!.cards, hasLength(4));
    m.closeCards();
    m.step(readyKicks[1].copyWith(lowDb: -2, metalDb: 6));
    for (var i = 0; i < 500 && m.check == null; i++) {
      await _beat(10);
    }
    expect(m.check!.good, isFalse);
    m.fix();
    await ready();
    expect(m.kick.lowDb, isNot(-2));
    await m.makeRest();
    expect(m.library.kicks, hasLength(6));
    m.close();
  });

  group('the list', () {
    test('every kick has its picture, and every word finds some', () {
      for (final b in baseKicks) {
        final p = kKickPictures['${b.base.style}/${b.base.kick}'];
        expect(p?.$2, hasLength(b.tones), reason: b.label);
        for (var t = 0; t < b.tones; t++) {
          final o = outlineOfBase(b.base.withTone(t))!;
          expect((o.low.length, o.metal.length), (48, 48));
        }
      }
      expect(findBases('All', ''), hasLength(baseKicks.length));
      for (final c in ['KRACH', 'More styles', 'Deep', 'Metal', 'Rough']) {
        expect(findBases(c, ''), isNotEmpty, reason: c);
      }
      expect(findBases('All', 'deep terror'), isNotEmpty);
      expect(findBases('All', 'zzz'), isEmpty);
      expect(findBases('Mine', ''), isEmpty);
      expect(findMine([readyKicks[1]], 'All', 'hammer'), hasLength(1));
      expect(findMine([readyKicks[1]], 'Terror', ''), isEmpty);
    });

    testWidgets('nothing found and nothing saved say so', (t) async {
      final m = await _open(t);
      await t.tap(find.text('Mine'));
      await t.pump();
      expect(find.text('Your saved kicks will live here.'), findsOneWidget);
      await t.tap(find.text('All'));
      await t.enterText(find.byType(TextBox).first, 'zzz');
      await t.pump();
      expect(find.text('No kick with that name.'), findsOneWidget);
      await t.tap(find.widgetWithText(Button, 'Surprise me'));
      await t.pump();
      expect(m.steps, hasLength(2));
      expect(find.text('No kick with that name.'), findsNothing);
      await _shut(t);
    });

    testWidgets('right click: rename, copy, delete, undo', (t) async {
      final m = await _open(t);
      await m.save();
      await t.pump();
      final row = find.descendant(
        of: find.byType(KickShelf),
        matching: find.text('Grumpy Hammer'),
      );
      Future<void> pick(String what) async {
        // (Under the ready-made one of that name.)
        await t.tap(row.last, buttons: kSecondaryButton);
        await t.pump();
        await t.tap(find.text(what));
        await t.pump();
      }

      await pick('Rename');
      await t.pump();
      await t.enterText(
        find.descendant(
          of: find.byType(ListView),
          matching: find.byType(TextBox),
        ),
        'Dad Door',
      );
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(
        (m.kick.name, m.library.kicks.single.name),
        ('Dad Door', 'Dad Door'),
      );
      m.rename('Grumpy Hammer');
      await t.pump();
      await pick('Make a copy');
      expect(m.library.kicks, hasLength(2));
      await pick('Delete');
      expect(m.library.kicks, hasLength(1));
      await t.pump(const Duration(seconds: 5));
      await t.tap(find.text('Undo'));
      await t.pump();
      expect(m.library.kicks, hasLength(2));
      // Esc shuts the menu and not the window.
      await t.tap(row.first, buttons: kSecondaryButton);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(find.text('Make a copy'), findsNothing);
      expect(find.byType(KickDesignerPage), findsOneWidget);
      await _shut(t);
    });
  });

  group('the window', () {
    testWidgets('everything fits, whatever is in hand', (t) async {
      for (final size in const [Size(1180, 760), Size(1400, 870)]) {
        final m = await _open(t, size: size);
        for (final k in [
          m.kick.copyWith(name: 'WWWWWWWWWWWWWWWWWWWWWWWW', beats: 8),
          m.kick.copyWith(beats: .25, lowDb: -2, metalDb: 6),
          m.kick.copyWith(
            base: const KickBase('Industrial', 'industrial_anvil'),
          ),
        ]) {
          m.step(k);
          await t.pump(const Duration(milliseconds: 100));
          await t.pump(const Duration(seconds: 1));
        }
        for (final s in KickStay.values) {
          m.toggleStay(s);
        }
        m
          ..song = _song
          ..setParent(0, m.kick)
          ..forSong();
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.text('Made for your song'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        expect(find.text('Made for your song'), findsNothing);
        await _shut(t);
      }
    });

    testWidgets('the keys', (t) async {
      var shut = 0;
      final m = await _open(t, onClose: () => shut++);
      Future<void> key(LogicalKeyboardKey k) async {
        await t.sendKeyEvent(k);
        // (Saving waits until the kick is measured.)
        await t.pump(const Duration(milliseconds: 100));
        await t.pump();
      }

      await key(LogicalKeyboardKey.keyD);
      expect(m.steps, hasLength(2));
      await key(LogicalKeyboardKey.keyZ);
      expect(m.stepAt, 0);
      await key(LogicalKeyboardKey.keyY);
      expect(m.stepAt, 1);
      await key(LogicalKeyboardKey.keyZ);
      final metal = m.kick.metalDb;
      await key(LogicalKeyboardKey.arrowUp);
      expect(m.kick.metalDb, greaterThan(metal));
      await key(LogicalKeyboardKey.keyS);
      expect(m.library.kicks, hasLength(1));
      final heard = <KickDesign>[];
      m.asks.listen((a) => heard.add(a.kick));
      await key(LogicalKeyboardKey.digit1);
      expect(heard.single.id, m.kick.id);
      await key(LogicalKeyboardKey.digit5);
      expect(m.note.value!.text, startsWith('Place 5 is still empty.'));
      await key(LogicalKeyboardKey.enter);
      expect(heard, hasLength(2));
      // Esc: the wand first, then the window.
      await key(LogicalKeyboardKey.keyW);
      expect(m.wand, isTrue);
      await key(LogicalKeyboardKey.escape);
      expect((m.wand, shut), (false, 0));
      await key(LogicalKeyboardKey.escape);
      expect(shut, 1);
      await _shut(t);
    });

    testWidgets('a letter in a name is no key', (t) async {
      final m = await _open(t);
      final name = find.byType(KickNameBox).first;
      await t.tap(name);
      await t.pump();
      for (final k in [
        LogicalKeyboardKey.keyD,
        LogicalKeyboardKey.keyS,
        LogicalKeyboardKey.keyW,
        LogicalKeyboardKey.space,
      ]) {
        await t.sendKeyEvent(k);
      }
      expect((m.steps.length, m.library.kicks.length, m.wand), (1, 0, false));
      await t.enterText(name, 'Granny Door');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(m.kick.name, 'Granny Door');
      await t.sendKeyEvent(LogicalKeyboardKey.keyD);
      await t.pump();
      expect(m.steps.length, 2, reason: 'the keys are back');
      await _shut(t);
    });

    testWidgets('a gallop for all beats or for one, and a grey one', (t) async {
      final m = await _open(t);
      await t.tap(find.text('Horse'));
      await t.pump();
      expect(m.kick.move.every((b) => b.gallop == Gallop.horse), isTrue);
      m.chosen = 2;
      await t.pump();
      expect(find.textContaining('For beat 3.'), findsOneWidget);
      await t.tap(find.text('2 short, long'));
      await t.pump();
      expect(
        [for (final b in m.kick.move) b.gallop],
        [Gallop.horse, Gallop.horse, Gallop.shortLong, Gallop.horse],
      );
      m.start(const KickBase('Terror', 'terror_drive'));
      await t.pump();
      final was = m.kick;
      await t.tap(find.text('Still'));
      await t.pump();
      expect(m.kick.sound, was.sound);
      expect(m.note.value!.text, contains('can not stand still'));
      await _shut(t);
    });

    testWidgets('the wand changes the part that is touched', (t) async {
      final m = await _open(t);
      await t.tap(find.text('Magic wand'));
      await t.pump();
      expect(find.text('Now touch a part of the kick'), findsOneWidget);
      final was = m.kick;
      await t.tap(find.text('Dirt'));
      await t.pump();
      await t.pump();
      expect(m.kick.dirt, isNot(was.dirt));
      expect(m.wand, isFalse);
      expect(
        [for (final b in m.kick.move) b.key],
        [for (final b in was.move) b.key],
      );
      await _shut(t);
    });

    testWidgets('the song shows, and is let go of', (t) async {
      final m = await _open(t);
      expect(find.text('No song open. The kick plays alone'), findsOneWidget);
      KickDesigner.song.value = _song;
      await t.pump();
      expect(
        find.text('Your song: 184 beats a minute, note G'),
        findsOneWidget,
      );
      expect(m.pitch.bpm, 184);
      KickDesigner.song.value = null;
      await t.pump();
      expect(find.text('Open a song in Zaagify first'), findsOneWidget);
      await _shut(t);
    });
  });
}
