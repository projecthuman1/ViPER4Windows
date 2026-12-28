// A kick made here, from the first throw of the dice to an edit with it: a
// collection made out of it, saved and read again, deleted, and played in every
// way there is.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design_magic.dart';
import 'package:viper4windows/services/zaag/zaag_design_pack.dart';
import 'package:viper4windows/services/zaag/zaag_design_registry.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

import '../tool/kick_measure.dart';
import 'zaag_golden_test.dart' show goldenSongs;

ZaagPlan _plan(ZaagOptions o, {String song = 'G', int take = 0}) {
  final a = goldenSongs[song]!;
  return planKicks(
    a,
    tempoPlanFor(a.bpm, o).kickRatio,
    o,
    take: take,
    styleLib: presetLibrary(),
  );
}

ZaagOptions _options(String style) {
  final o = ZaagOptions();
  presetNamed(style)!.apply(o);
  return o;
}

bool _mine(ZaagPlan p, KickHit h) => p.flavors[h.bank] is DesignFlavor;

void main() {
  final first = throwDice(
    KickDesign(
      id: 'k_first',
      name: 'First',
      base: const KickBase('Terror', 'terror_drive'),
      move: [BeatMove(Gallop.favourite)],
    ),
    seed: 4,
  )!;
  final rest = makeTheRest(
    KickCollection(id: 'c_all', name: 'All', lean: 'Terror', kicks: [first.id]),
    first,
    seed: 4,
  );
  var lib = KickLibrary.empty.putKick(first);
  for (final k in rest.made) {
    lib = lib.putKick(k);
  }
  lib = lib.putCollection(rest.collection);

  setUp(DesignRegistry.clear);
  tearDown(DesignRegistry.clear);

  test('the rest of a collection is as loud as its first', () {
    double level(KickDesign k) {
      final s = middleOf(
        strikeDesign(
          k,
          const BeatStrike(homeHz: 46.25, beat: 60 / 170, sec: 60 / 170),
        ),
      );
      return levelOf(s, 0.02, 0.3);
    }

    final all = [first, ...rest.made].map(level).toList();
    expect(all, hasLength(greaterThan(4)));
    expect(all.reduce(math.max) - all.reduce(math.min), lessThan(3));
  });

  test('alone, beside a style, in DJ mode, and only its gallop', () {
    for (final id in [first.id, rest.collection.id]) {
      final use = lib.use(id)!;
      DesignRegistry.use(use);
      final name = 'own:${use.ref}';
      for (final song in goldenSongs.keys) {
        for (final dj in [false, true]) {
          for (final extra in ExtraGallops.values) {
            final o = _options(name)
              ..djMode = dj
              ..extraGallops = extra;
            final p = _plan(o, song: song);
            final n = p.hits.where((h) => _mine(p, h)).length;
            expect(n, greaterThan(0.85 * p.hits.length), reason: '$name $dj');
            for (var i = 1; i < p.hits.length; i++) {
              expect(p.hits[i].t - p.hits[i - 1].t, greaterThan(0.04));
            }
          }
          final j = _options('Hardstyle')
            ..djMode = dj
            ..designs = lib.use(id, mode: DesignMode.join);
          final p = _plan(j, song: song);
          final n = p.hits.where((h) => _mine(p, h)).length;
          expect(n, inInclusiveRange(1, p.hits.length - 1));
        }
      }
    }
  });

  test('only its gallop: the kicks stay, the long ones move like it', () {
    for (final style in ['Terror', 'Long zaag', 'Hardstyle', 'Frenchcore']) {
      for (final song in goldenSongs.keys) {
        final off = _plan(_options(style), song: song);
        final o = _options(style)
          ..designs = lib.use(first.id, mode: DesignMode.gallop, share: 1);
        final p = _plan(o, song: song);
        final moves = [for (final h in p.hits) ?h.move?.lifted(0, 0)];
        expect(moves, isNotEmpty, reason: '$style $song');
        expect(moves.toSet(), hasLength(1));
        expect(p.hits.any((h) => _mine(p, h)), isFalse);
        final was = {for (final h in off.hits) (h.t * 1000).round()};
        for (final h in p.hits) {
          expect(was, contains((h.t * 1000).round()));
        }
      }
    }
  });

  test('saved, read again, deleted, brought back', () async {
    final dir = Directory.systemTemp.createTempSync('zaag_whole');
    addTearDown(() => dir.deleteSync(recursive: true));
    DesignStore store() =>
        DesignStore()..settingsPath = '${dir.path}\\zaag-kicks.json';
    final a = store();
    await a.load();
    a.put(lib);
    expect(await a.flush(), isTrue);
    a.dispose();
    final b = store();
    await b.load();
    addTearDown(b.dispose);
    expect(b.library.kick(first.id)!.sound, first.sound);

    // An edit made with it, and the same after it was deleted.
    final o = _options('Hardstyle')
      ..designs = b.library.use(first.id, mode: DesignMode.join);
    final json = o.toJson();
    List<String> of(ZaagPlan p) => [
      for (final h in p.hits) '${h.t} ${h.bank} ${h.gain} ${_mine(p, h)}',
    ];
    final was = of(_plan(o));
    b.put(b.library.dropKick(first.id, DateTime(2030)));
    expect(b.library.use(first.id), isNull);
    DesignRegistry.clear();
    expect(of(_plan(ZaagOptions.fromJson(json))), was);
    b.put(b.library.bringBack(first.id));
    expect(b.library.use(first.id), isNotNull);
  });
}
