// The bottom bar of the kick designer and the dialog "Use it in my mix".

import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/pages/kick_designer_dock.dart';
import 'package:viper4windows/pages/kick_designer_model.dart';
import 'package:viper4windows/pages/kick_designer_side.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_player.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';
import 'package:viper4windows/theme/app_colors.dart';

/// Work that is done at once.
class _Now implements DesignerWork {
  @override
  Future<T> run<T>(T Function() job, {bool soon = true}) async => job();
  @override
  void close() {}
}

/// A player without a sound that writes down what it is told.
class _Player extends DesignPlayer {
  _Player() : super(clips: const MethodChannel('test/none'));
  final told = <String>[];
  KickDesign? kick;
  List<KickDesign?> places = const [];
  bool on = false;

  @override
  void show(
    KickDesign kick, {
    List<KickDesign?> places = const [],
    bool pulling = false,
  }) {
    told.add(pulling ? 'pull' : 'show');
    this.kick = kick;
    this.places = places;
    super.show(kick, places: places, pulling: pulling);
  }

  @override
  void once([KickDesign? kick]) => told.add('once ${kick?.id ?? 'hand'}');
  @override
  bool get playing => on;
  @override
  void hear() {
    on = true;
    told.add('hear');
    notifyListeners();
  }

  @override
  void stop() {
    on = false;
    notifyListeners();
  }
}

void main() {
  setUpAll(() async {
    final f = File('assets/fonts/Inter.ttf').readAsBytesSync();
    await (FontLoader(
      'Inter',
    )..addFont(Future.value(ByteData.view(f.buffer)))).load();
  });

  late KickDesignerModel m;
  late _Player p;
  late DesignStore store;
  late Directory dir;
  var used = 0;

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await t.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> put(
    WidgetTester t,
    Widget Function() child, {
    Size size = const Size(1180, 760),
    DesignerSong? song,
  }) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    dir = Directory.systemTemp.createTempSync('kick_dock');
    store = DesignStore()..settingsPath = '${dir.path}/kicks.json';
    await t.runAsync(store.load);
    m = KickDesignerModel(
      store: store,
      magic: _Now(),
      measure: _Now(),
      song: song,
    );
    p = _Player();
    used = 0;
    await t.pumpWidget(
      FluentApp(
        themeMode: ThemeMode.dark,
        darkTheme: appTheme(),
        home: child(),
      ),
    );
    await settle(t);
  }

  Widget dock() => Align(
    alignment: Alignment.bottomCenter,
    child: SizedBox(
      height: KickDesignerDock.height,
      child: KickDesignerDock(model: m, player: p, onUse: () => used++),
    ),
  );

  Future<void> end(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    m.dispose();
    p.dispose();
    await t.pump(const Duration(seconds: 8));
    store.flushNow();
    dir.deleteSync(recursive: true);
  }

  Finder place(int i) => find.byKey(ValueKey('place $i'));

  for (final size in const [Size(1180, 760), Size(1400, 870)]) {
    testWidgets('everything fits at ${size.width.round()}', (t) async {
      await put(t, dock, size: size);
      // (An overflow would have failed it. And no word is cut.)
      for (final e in find.byType(Text).evaluate()) {
        final w = e.widget as Text;
        if (w.data == null || w.maxLines != 1) continue;
        if (w.overflow == TextOverflow.ellipsis) continue;
        final box = e.renderObject! as RenderBox;
        expect(
          box.getMaxIntrinsicWidth(double.infinity),
          lessThanOrEqualTo(box.size.width + 0.5),
          reason: '"${w.data}" is cut',
        );
      }
      await end(t);
    });
  }

  testWidgets('what changes in the kick is heard, and asks are played', (
    t,
  ) async {
    await put(t, dock);
    expect(p.kick!.sound, m.shown.sound);
    p.told.clear();
    m.step(m.kick.copyWith(metalDb: 4));
    expect(p.kick!.metalDb, 4);
    expect(p.told, contains('show'));
    p.told.clear();
    m.play();
    expect(p.told, ['once hand']);
    await end(t);
  });

  testWidgets('hear it and stop; a rhythm starts the beat', (t) async {
    await put(t, dock);
    await t.tap(find.text('Hear it'));
    await settle(t);
    expect(p.playing, isTrue);
    await t.tap(find.text('Stop'));
    await settle(t);
    expect(p.playing, isFalse);
    await t.tap(find.text('In a drop'));
    await settle(t);
    expect(p.mode, HearMode.drop);
    expect(p.playing, isTrue);
    await t.tap(find.text(KickRhythm.taa.label));
    await settle(t);
    expect(p.mode, HearMode.beat);
    expect(m.kick.rhythm, KickRhythm.taa);
    // Without an edit there is no song to play over.
    await t.tap(find.text('In my song'), warnIfMissed: false);
    await settle(t);
    expect(p.mode, HearMode.beat);
    p.setBed(() async => null);
    await settle(t);
    await t.tap(find.text('In my song'));
    expect(p.told.last, 'hear');
    await settle(t);
    await end(t);
  });

  testWidgets('the places: save here, drag to another, from the list, out', (
    t,
  ) async {
    await put(t, () {
      return Stack(
        children: [
          dock(),
          Builder(
            builder: (_) => Draggable<KickDrag>(
              data: KickDrag(m.kick),
              feedback: const SizedBox(width: 10, height: 10),
              child: const SizedBox(
                width: 60,
                height: 60,
                child: ColoredBox(color: Colors.white),
              ),
            ),
          ),
        ],
      );
    });
    await t.tap(place(2));
    await settle(t);
    final id = m.kick.id;
    expect(m.places[2]?.id, id);
    expect(p.places[2]?.id, id);
    await t.pump(const Duration(milliseconds: 500));

    // A click plays, a second one opens.
    p.told.clear();
    await t.tap(place(2));
    expect(p.told.where((x) => x.startsWith('once')), hasLength(1));
    await t.tap(place(2));
    await settle(t);
    expect(m.kick.id, id);

    // To another place.
    await t.timedDrag(
      place(2),
      t.getCenter(place(5)) - t.getCenter(place(2)),
      const Duration(milliseconds: 300),
    );
    await settle(t);
    expect(m.places[2], isNull);
    expect(m.places[5]?.id, id);

    // From the list.
    await t.dragFrom(
      const Offset(30, 30),
      t.getCenter(place(0)) - const Offset(30, 30),
    );
    await settle(t);
    expect(m.places[0]?.id, id);

    // Out.
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(place(0)));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('out 0')));
    await settle(t);
    expect(m.places[0], isNull);
    await mouse.removePointer();
    await end(t);
  });

  testWidgets('kicks that share their first word show the other one', (
    t,
  ) async {
    await put(t, dock);
    final wall = readyKicks.first.copyWith(id: 'k_a', name: 'Wall');
    m.step(wall);
    await t.runAsync(() => m.saveAt(0));
    m.step(wall.copyWith(id: 'k_b', name: 'Wall Bison'));
    await t.runAsync(() => m.saveAt(1));
    m.step(wall.copyWith(id: 'k_c', name: 'Wallaby Drum'));
    await t.runAsync(() => m.saveAt(2));
    await settle(t);
    for (final (i, name) in ['Wall', 'Bison', 'Wallaby Drum'].indexed) {
      expect(
        find.descendant(of: place(i), matching: find.text(name)),
        findsOneWidget,
      );
    }
    await end(t);
  });

  testWidgets('the strip has the eight bars, also on the beat', (t) async {
    await put(t, dock);
    expect(p.mode, HearMode.beat);
    expect(p.dropLine.last.at + p.dropLine.last.len, closeTo(32, 1e-6));
    await t.tap(find.text('Use in my mix'));
    expect(used, 1);
    await end(t);
  });

  group('use it in my mix', () {
    final got = <KickUse>[];
    var closed = 0;
    setUp(() {
      got.clear();
      closed = 0;
    });
    Widget dialog() => Stack(
      children: [
        Positioned.fill(
          child: KickDesignerUse(
            model: m,
            onClose: () => closed++,
            onUse: got.add,
          ),
        ),
      ],
    );
    const song = DesignerSong(
      id: 's',
      facts: SongFacts(kickBpm: 170, homeHz: 46.25),
      style: 'Terror',
      hasEdit: true,
    );
    Future<void> press(WidgetTester t, String text) async {
      await t.tap(find.text(text));
      await settle(t);
    }

    testWidgets('only this: a full copy, saved first', (t) async {
      await put(t, dialog, song: song);
      expect(m.isSaved, isFalse);
      await press(t, 'Use it');
      expect(closed, 1);
      final u = got.single;
      expect(u.way, KickUseWay.only);
      expect(u.use.mode, DesignMode.only);
      expect(u.use.ref, startsWith('${m.kick.id}@'));
      expect(u.use.kick(u.use.ref)!.sound, m.kick.sound);
      expect(m.isSaved, isTrue);
      expect(m.note.value!.text, contains('is ready'));
      await end(t);
    });

    testWidgets('with other styles: which, and how often', (t) async {
      await put(t, dialog, song: song);
      await press(t, 'With other styles');
      await press(t, 'KRACH');
      // (The last one that is on stays on.)
      await press(t, 'Terror');
      await press(t, 'KRACH');
      final bar = t.getRect(find.byType(DesignerSlider));
      await t.tapAt(bar.centerRight - const Offset(12, 0));
      await settle(t);
      await press(t, 'Use it');
      expect(got.single.use.mode, DesignMode.join);
      expect(got.single.use.share, 0.75);
      expect(got.single.styles, ['KRACH']);
      await end(t);
    });

    testWidgets('only its gallop: it needs one', (t) async {
      await put(t, dialog, song: song);
      m.step(
        KickDesign(id: m.kick.id, base: m.kick.base, beats: 4, move: const []),
      );
      await settle(t);
      await press(t, 'Only the gallop');
      if (m.kick.asMove == null) {
        await press(t, 'Use it');
        expect(got, isEmpty);
      }
      m.step(readyKicks[1]);
      await settle(t);
      expect(m.kick.asMove, isNotNull);
      await press(t, 'Use it');
      expect(got.single.use.mode, DesignMode.gallop);
      await end(t);
    });

    testWidgets('one kick in the editor needs an edit', (t) async {
      await put(t, dialog);
      await press(t, 'Just one kick');
      await press(t, 'Use it');
      expect(got, isEmpty);
      m.song = song;
      await settle(t);
      await press(t, 'Use it');
      expect(got.single.way, KickUseWay.one);
      expect(got.single.use.mode, isNull);
      await end(t);
    });

    testWidgets('the whole collection', (t) async {
      await put(t, dialog, song: song);
      await press(t, 'The whole collection');
      await press(t, 'Use it');
      expect(
        got.single.use.ref,
        startsWith('${m.kick.id}@'),
        reason: 'it is empty',
      );
      got.clear();
      await t.runAsync(() => m.saveAt(0));
      await settle(t);
      await press(t, 'The whole collection');
      await press(t, 'Use it');
      expect(got.single.use.ref, startsWith('${m.collection.id}@'));
      expect(got.single.name, m.collection.name);
      await end(t);
    });

    testWidgets('Esc and a click beside it shut it', (t) async {
      await put(t, dialog, size: const Size(1180, 760));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(closed, 1);
      await t.tapAt(const Offset(20, 20));
      expect(closed, 2);
      await end(t);
    });
  });
}
