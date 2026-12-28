// The file the user's own kicks are kept in: nothing of it may ever get lost.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/backup_service.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';

KickDesign _kick(String id, {String name = 'Mine', double lowDb = 1}) =>
    KickDesign(
      id: id,
      name: name,
      base: const KickBase('Terror', 'terror_drive'),
      lowDb: lowDb,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late File file, old;
  final made = <DesignStore>[];

  DesignStore open() {
    final s = DesignStore()..settingsPath = file.path;
    made.add(s);
    return s;
  }

  List<String> asides() => [
    for (final f in tmp.listSync())
      if (f.path.contains('.broken-')) f.path,
  ];

  setUp(() {
    // Never the real settings.
    tmp = Directory.systemTemp.createTempSync('zaag_kicks');
    file = File('${tmp.path}/zaag-kicks.json');
    old = File('${tmp.path}/zaag-kicks.old.json');
  });
  tearDown(() {
    for (final s in made) {
      s.dispose();
    }
    made.clear();
    BackupService.folder = null;
    DesignStore.instance.settingsPath = null;
    tmp.deleteSync(recursive: true);
  });

  test('what is saved is there again', () async {
    final s = open();
    await s.load();
    expect(s.library.kicks, isEmpty);
    expect(s.problem, isNull);
    var told = 0;
    s.addListener(() => told++);
    s.put(
      s.library
          .putKick(_kick('k_1'))
          .putKick(_kick('k_2', name: 'Other'))
          .putCollection(
            KickCollection(id: 'c_1', name: 'All', kicks: ['k_1', null, 'k_2']),
          ),
    );
    expect(told, 1);
    expect(await s.flush(), isTrue);
    expect(File('${file.path}.tmp').existsSync(), isFalse);
    final t = open();
    await t.load();
    expect(jsonEncode(t.library), jsonEncode(s.library));
  });

  test('a change is saved by itself, soon', () async {
    final s = open();
    await s.load();
    s.put(s.library.putKick(_kick('k_1')));
    expect(file.existsSync(), isFalse);
    await Future<void>.delayed(
      DesignStore.wait + const Duration(milliseconds: 300),
    );
    expect(file.existsSync(), isTrue);
  });

  test('a change before it was read does not write over what is there', () {
    final s = open()..put(KickLibrary.empty.putKick(_kick('k_1')));
    expect(s.flushNow(), isTrue);
    final t = open()..put(KickLibrary.empty.putKick(_kick('k_2')));
    expect({for (final k in t.library.kicks) k.id}, {'k_1', 'k_2'});
  });

  test('what a newer version wrote is written again', () async {
    final j =
        jsonDecode(jsonEncode(KickLibrary.empty.putKick(_kick('k_1')).toJson()))
            as Map<String, dynamic>;
    j['later'] = {'a': 1};
    (j['kicks'] as List).first['glow'] = 0.5;
    file.writeAsStringSync(jsonEncode(j));
    final s = open();
    await s.load();
    s.put(s.library.putKick(_kick('k_2')));
    await s.flush();
    final now = jsonDecode(file.readAsStringSync()) as Map;
    expect(now['later'], {'a': 1});
    expect(
      (now['kicks'] as List).firstWhere((k) => k['id'] == 'k_1')['glow'],
      0.5,
    );
  });

  test('a damaged file is kept, and the one before it is used', () async {
    final s = open();
    await s.load();
    s.put(s.library.putKick(_kick('k_1')));
    await s.flush();
    s.put(s.library.putKick(_kick('k_2')));
    await s.flush();
    expect(old.existsSync(), isTrue);
    file.writeAsStringSync('{"v":1,"kicks":[{"id"');
    final t = open();
    await t.load();
    expect({for (final k in t.library.kicks) k.id}, {'k_1'});
    expect(t.problem, contains('could not be read'));
    expect(asides(), hasLength(1));
    expect(
      File(asides().single).readAsStringSync(),
      contains('"kicks":[{"id"'),
    );
    t.put(t.library.putKick(_kick('k_3')));
    expect(await t.flush(), isTrue);
    expect(asides(), hasLength(1));
    // (Another one on the same day has a name of its own.)
    file.writeAsStringSync('nothing');
    await open().load();
    expect(asides(), hasLength(2));
  });

  test('one bad kick does not take the others with it', () async {
    final j =
        jsonDecode(jsonEncode(KickLibrary.empty.putKick(_kick('k_1')).toJson()))
            as Map<String, dynamic>;
    (j['kicks'] as List).add('not a kick');
    file.writeAsStringSync(jsonEncode(j));
    final s = open();
    await s.load();
    expect(s.library.kicks, hasLength(1));
    expect(s.problem, isNotNull);
    expect(File(asides().single).readAsStringSync(), contains('not a kick'));
  });

  test('stopped while it was saving: the whole one before is there', () async {
    final s = open();
    await s.load();
    s.put(s.library.putKick(_kick('k_1')));
    await s.flush();
    // (Written half beside it, never put in its place.)
    File('${file.path}.tmp').writeAsStringSync('{"v":1,"ki');
    final t = open();
    await t.load();
    expect(t.library.kicks, hasLength(1));
    expect(t.problem, isNull);
    t.put(t.library.putKick(_kick('k_2')));
    expect(await t.flush(), isTrue);
    expect(jsonDecode(file.readAsStringSync())['kicks'], hasLength(2));
  });

  test('no room to save: it says so, and tries again', () async {
    final s = open();
    await s.load();
    // (A folder where the new file should go.)
    final way = Directory('${file.path}.tmp')..createSync();
    s.put(s.library.putKick(_kick('k_1')));
    expect(await s.flush(), isFalse);
    expect(s.problem, 'Could not save. Your kick is still here.');
    expect(s.library.kicks, hasLength(1));
    way.deleteSync();
    expect(await s.flush(), isTrue);
    expect(s.problem, isNull);
    expect(file.existsSync(), isTrue);
  });

  group('a file that something else has open', () {
    Future<DesignStore> three() async {
      final s = open();
      await s.load();
      for (var i = 1; i < 4; i++) {
        s.put(s.library.putKick(_kick('k_$i')));
        await s.flush();
      }
      return s;
    }

    Set<String> kicksIn(File f) => {
      for (final k in jsonDecode(f.readAsStringSync())['kicks'] as List)
        k['id'] as String,
    };

    test('is never written over, and what is made is added to it', () async {
      await three();
      for (final f in [file, old]) {
        final by = f.openSync(mode: FileMode.append)
          ..lockSync(FileLock.exclusive);
        final s = open();
        if (f == old) file.deleteSync();
        await s.load();
        expect(s.isLoaded, isFalse);
        expect(s.library.kicks, isEmpty);
        expect(s.problem, contains('I keep trying'));
        s.put(s.library.putKick(_kick('k_9', name: 'New')));
        expect(s.flushNow(), isFalse);
        expect(s.library.kicks, hasLength(1));
        expect(asides(), isEmpty);
        by
          ..unlockSync()
          ..closeSync();
        // (The window's place is enough of a change.)
        s.put(s.library.withWindow((x: 1, y: 2, w: 1400, h: 900)));
        expect(s.isLoaded, isTrue);
        expect(s.flushNow(), isTrue);
        s.put(s.library.withWindow((x: 5, y: 2, w: 1400, h: 900)));
        expect(s.flushNow(), isTrue);
        expect(s.problem, isNull);
        expect(kicksIn(file), containsAll(['k_1', 'k_2', 'k_9']));
        expect(kicksIn(old), containsAll(['k_1', 'k_2', 'k_9']));
      }
    });

    test('is read as soon as it can be, without anything to save', () async {
      await three();
      final by = file.openSync(mode: FileMode.append)
        ..lockSync(FileLock.exclusive);
      final s = open();
      final reading = s.load();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      by
        ..unlockSync()
        ..closeSync();
      await reading;
      expect(s.isLoaded, isTrue);
      expect(s.library.kicks, hasLength(3));
      expect(s.problem, isNull);
    });

    test('that can not be set aside is not written over', () async {
      file.writeAsStringSync('{"v":1,"kicks":[{"id"');
      final by = file.openSync(mode: FileMode.append);
      final s = open();
      s.put(s.library.putKick(_kick('k_1')));
      final there = file.readAsStringSync();
      // (Windows lets nobody rename a file that is open.)
      expect(s.isLoaded, isFalse);
      expect(s.flushNow(), isFalse);
      expect(there, '{"v":1,"kicks":[{"id"');
      by.closeSync();
      expect(s.flushNow(), isTrue);
      expect(asides(), hasLength(1));
      expect(s.library.kicks, hasLength(1));
    });

    test('has a kick with the id of a new one: both stay', () async {
      final a = open();
      await a.load();
      a.put(a.library.putKick(_kick('k_1', name: 'Old', lowDb: 1)));
      await a.flush();
      final b = open()..put(KickLibrary.empty.putKick(_kick('k_1', lowDb: 3)));
      expect(b.library.kicks, hasLength(2));
      expect(b.library.kick('k_1')!.lowDb, 3);
      expect({for (final k in b.library.kicks) k.name}, {'Old', 'Mine'});
    });
  });

  test('what could not be saved is saved later, by itself', () async {
    final s = open();
    await s.load();
    final way = Directory('${file.path}.tmp')..createSync();
    s.put(s.library.putKick(_kick('k_1')));
    expect(s.flushNow(), isFalse);
    way.deleteSync();
    await Future<void>.delayed(const Duration(milliseconds: 2600));
    expect(file.existsSync(), isTrue);
    expect(s.problem, isNull);
  });

  test('a file with a bad entry is set aside once, not at every start', () {
    file.writeAsStringSync('{"v":1,"kicks":["not a kick"]}');
    for (var i = 0; i < 3; i++) {
      final s = open()..reload();
      expect(s.problem, i == 0 ? isNotNull : isNull);
      s.dispose();
      made.clear();
    }
    expect(asides(), hasLength(1));
  });

  test('a version after a restore is none that was there before', () async {
    final s = open();
    await s.load();
    s.put(s.library.putKick(_kick('k_1')));
    await s.flush();
    final then = file.readAsBytesSync();
    s.put(s.library.putKick(_kick('k_1', lowDb: 2)));
    final edits = s.library.use('k_1')!;
    expect(edits.ref, 'k_1@2');
    await s.flush();
    file.writeAsBytesSync(then);
    s.reload();
    // (The one that is back is the one it was.)
    expect(s.library.kick('k_1')!.ref, 'k_1@1');
    await s.flush();
    final t = open();
    await t.load();
    t.put(t.library.putKick(_kick('k_1', lowDb: 3)));
    expect(t.library.kick('k_1')!.rev, greaterThan(1000));
    final rev = t.library.kick('k_1')!.rev;
    t.put(t.library.putKick(_kick('k_1', lowDb: 4)));
    expect(t.library.kick('k_1')!.rev, rev + 1);
  });

  test('deleted and brought back', () async {
    final s = open();
    await s.load();
    s.put(s.library.putKick(_kick('k_1')));
    final was = s.library.kicks.single;
    s.put(s.library.dropKick('k_1', DateTime.now()));
    await s.flush();
    final t = open();
    await t.load();
    expect(t.library.kicks, isEmpty);
    t.put(t.library.bringBack('k_1'));
    expect(t.library.kicks.single.sound, was.sound);
  });

  test('a backup has them, and gives them back', () async {
    BackupService.folder = tmp.path;
    final s = DesignStore.instance..settingsPath = file.path;
    s.reload();
    s.put(s.library.putKick(_kick('k_1')));
    // (Not saved yet: the backup sees to it.)
    File('${tmp.path}/settings.json').writeAsStringSync('{}');
    final bytes = BackupService.instance.exportBytes();
    s.put(s.library.dropKick('k_1', DateTime.now()).putKick(_kick('k_2')));
    s.flushNow();
    expect(await BackupService.instance.restoreBytes(bytes), isNull);
    expect(s.library.kicks.single.id, 'k_1');
    expect(jsonDecode(file.readAsStringSync())['kicks'], hasLength(1));
    s
      ..settingsPath = '${tmp.path}/none.json'
      ..reload();
  });
}
