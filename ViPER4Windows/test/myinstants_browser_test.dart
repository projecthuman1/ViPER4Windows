import 'dart:async';
import 'dart:io';

import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/soundboard/myinstants_client.dart';
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/myinstants_browser.dart';

import 'myinstants_fixture.dart';

class _NoNetwork implements MyInstantsTransport {
  @override
  Future<MyHttpResponse> get(Uri url, {bool followRedirects = true}) =>
      throw StateError('no network in tests');

  @override
  void close() {}
}

/// Answers from the fixtures and records what was asked.
class FakeClient extends MyInstantsClient {
  FakeClient() : super(transport: _NoNetwork());

  final requests = <String>[];
  final cancels = <MyInstantsCancel?>[];
  var downloads = 0;
  Future<MyInstantsPage> Function(String query, int page)? onSearch;
  Object? downloadError;
  Completer<void>? downloadGate;

  static MyInstantsPage fixturePage({int page = 1, bool hasMore = false}) =>
      MyInstantsPage(
        parseMyInstantsListing(kMyInstantsSearchFixture),
        page: page,
        hasMore: hasMore,
      );

  @override
  Future<MyInstantsPage> search(
    String query, {
    int page = 1,
    MyInstantsCancel? cancel,
  }) {
    cancels.add(cancel);
    requests.add('search:$query:$page');
    return onSearch?.call(query, page) ?? Future.value(fixturePage(page: page));
  }

  @override
  Future<MyInstantsPage> trending({
    String country = 'us',
    int page = 1,
    MyInstantsCancel? cancel,
  }) {
    requests.add('trending:$page');
    return Future.value(
      MyInstantsPage(
        parseMyInstantsListing(myInstantsListing(36, start: (page - 1) * 36)),
        page: page,
        hasMore: page < 2,
      ),
    );
  }

  @override
  Future<File> download(
    MyInstant item,
    Directory dir, {
    void Function(int received, int? total)? onProgress,
    MyInstantsCancel? cancel,
  }) async {
    downloads++;
    if (downloadGate != null) await downloadGate!.future;
    if (downloadError != null) throw downloadError!;
    return File(
      '${dir.path}${Platform.pathSeparator}${item.slug}-${item.id}.mp3',
    )..writeAsBytesSync(fakeMp3Bytes());
  }
}

void main() {
  late Directory dir;
  late FakeClient client;
  late ValueNotifier<bool> playing;
  late List<String> calls;
  late List<File> previewed;
  late List<File> addedFiles;
  late List<Uri> opened;
  late Set<String> alreadyAdded;
  String? addError;
  String? saveError;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('myinstants_browser_');
    client = FakeClient();
    playing = ValueNotifier(false);
    calls = [];
    previewed = [];
    addedFiles = [];
    opened = [];
    alreadyAdded = {};
    addError = null;
    saveError = null;
  });
  tearDown(() {
    playing.dispose();
    dir.deleteSync(recursive: true);
  });

  Widget app() => FluentApp(
    theme: FluentThemeData.dark(),
    home: ScaffoldPage.scrollable(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.cardBackground,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.cardBorder),
          ),
          child: MyInstantsBrowser(
            downloadDir: dir,
            client: client,
            previewPlaying: playing,
            onPreview: (f, it) async {
              calls.add('preview:${it.id}');
              previewed.add(f);
            },
            onStopPreview: () async => calls.add('stop'),
            onAdd: (f, it) async {
              calls.add('add:${it.id}');
              addedFiles.add(f);
              // (Like the board: what was added is on it.)
              if (addError == null) alreadyAdded.add(it.id);
              return addError;
            },
            onSave: (f, it) async {
              calls.add('save:${it.id}');
              return saveError;
            },
            isAdded: (it) => alreadyAdded.contains(it.id),
            onOpenInBrowser: opened.add,
          ),
        ),
      ],
    ),
  );

  Future<void> search(WidgetTester t, String text) async {
    await t.enterText(find.byType(TextBox), text);
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
  }

  Finder rowButton(String title, String label) => find.descendant(
    of: find.ancestor(of: find.text(title), matching: find.byType(Row)).first,
    matching: find.text(label),
  );

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets('nothing goes online until the user types or asks', (t) async {
    await t.pumpWidget(app());
    await t.pump(const Duration(seconds: 2));
    expect(client.requests, isEmpty);
    expect(find.textContaining('Type at least 2 letters'), findsOneWidget);
    expect(find.text('Sounds from myinstants.com'), findsOneWidget);
    // One letter is not a search.
    await search(t, 'h');
    expect(client.requests, isEmpty);
    await unmount(t);
  });

  testWidgets('typing is debounced into one search', (t) async {
    await t.pumpWidget(app());
    for (final text in ['ho', 'hon', 'honk']) {
      await t.enterText(find.byType(TextBox), text);
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(client.requests, isEmpty);
    await t.pump(const Duration(milliseconds: 450));
    await t.pump();
    expect(client.requests, ['search:honk:1']);
    expect(find.text('Test Honk'), findsOneWidget);
    expect(find.text("fake boom&bang it's loud"), findsOneWidget);
    expect(find.text('SEÑAL de prueba'), findsOneWidget);
    expect(find.text('Add'), findsNWidgets(3));
    expect(find.text('Preview'), findsNWidgets(3));
    expect(find.text('Load more'), findsNothing);
    // Clearing the box clears the results without a request.
    await t.enterText(find.byType(TextBox), '');
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Test Honk'), findsNothing);
    expect(client.requests, hasLength(1));
    await unmount(t);
  });

  testWidgets('Trending loads, and Load more adds the next page', (t) async {
    await t.pumpWidget(app());
    await t.tap(find.text('Trending'));
    await t.pump();
    expect(client.requests, ['trending:1']);
    expect(find.text('Generated 0'), findsOneWidget);
    final list = find.byType(Scrollable).last;
    await t.scrollUntilVisible(find.text('Load more'), 200, scrollable: list);
    await t.tap(find.text('Load more'));
    await t.pump();
    expect(client.requests, ['trending:1', 'trending:2']);
    await t.scrollUntilVisible(
      find.text('Generated 71'),
      200,
      scrollable: list,
    );
    expect(find.text('Generated 71'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
    await unmount(t);
  });

  testWidgets('an old answer never replaces a newer search', (t) async {
    final pending = <String, Completer<MyInstantsPage>>{};
    client.onSearch = (q, page) => (pending[q] = Completer()).future;
    await t.pumpWidget(app());
    await search(t, 'first');
    await search(t, 'second');
    // "second" doesn't wait for "first" (which may be stuck): it goes at
    // once, and "first" is cancelled.
    expect(client.requests, ['search:first:1', 'search:second:1']);
    expect(client.cancels[0]!.isCancelled, isTrue);
    expect(client.cancels[1]!.isCancelled, isFalse);
    pending['first']!.complete(
      MyInstantsPage(
        parseMyInstantsListing(myInstantsListing(2)),
        page: 1,
        hasMore: false,
      ),
    );
    await t.pump();
    expect(find.text('Generated 0'), findsNothing);
    expect(find.text('Searching...'), findsOneWidget);
    pending['second']!.complete(FakeClient.fixturePage());
    await t.pump();
    expect(find.text('Test Honk'), findsOneWidget);
    expect(find.text('Generated 0'), findsNothing);
    await unmount(t);
  });

  testWidgets('Preview plays the file; Add then reuses it', (t) async {
    await t.pumpWidget(app());
    await search(t, 'honk');
    await t.tap(rowButton('Test Honk', 'Preview'));
    await t.pump();
    expect(calls, ['preview:101']);
    expect(client.downloads, 1);
    expect(previewed.single.existsSync(), isTrue);
    expect(previewed.single.parent.path, dir.path);
    expect(rowButton('Test Honk', 'Stop'), findsOneWidget);
    // The preview ends on its own: the button turns back.
    playing.value = true;
    await t.pump();
    playing.value = false;
    await t.pump();
    expect(rowButton('Test Honk', 'Preview'), findsOneWidget);

    await t.tap(rowButton('Test Honk', 'Add'));
    await t.pump();
    expect(calls, ['preview:101', 'add:101']);
    expect(client.downloads, 1, reason: 'the previewed file is reused');
    expect(addedFiles.single.path, previewed.single.path);
    expect(rowButton('Test Honk', 'Added'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('Stop stops the preview', (t) async {
    await t.pumpWidget(app());
    await search(t, 'honk');
    await t.tap(rowButton('Test Honk', 'Preview'));
    await t.pump();
    await t.tap(rowButton('Test Honk', 'Stop'));
    await t.pump();
    expect(calls, ['preview:101', 'stop']);
    expect(rowButton('Test Honk', 'Preview'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('sounds already on the board say Added', (t) async {
    alreadyAdded.add('202');
    await t.pumpWidget(app());
    await search(t, 'honk');
    expect(rowButton("fake boom&bang it's loud", 'Added'), findsOneWidget);
    expect(find.text('Add'), findsNWidgets(2));
    await unmount(t);
  });

  testWidgets('errors are shown in red', (t) async {
    client.onSearch = (q, page) async => throw const MyInstantsException(
      MyInstantsError.layoutChanged,
      'myinstants.com changed its pages.',
    );
    await t.pumpWidget(app());
    await search(t, 'honk');
    expect(find.text('myinstants.com changed its pages.'), findsOneWidget);
    await t.tap(find.text('Open in browser'));
    expect(opened.single, MyInstantsClient.searchUri('honk'));

    // A failed download or add shows its message too.
    client.onSearch = null;
    await search(t, 'honk again');
    client.downloadError = const MyInstantsException(
      MyInstantsError.tooLarge,
      'That sound is too big (over 5 MB).',
    );
    await t.tap(rowButton('Test Honk', 'Add'));
    await t.pump();
    expect(find.text('That sound is too big (over 5 MB).'), findsOneWidget);
    expect(calls, isEmpty);
    client.downloadError = null;
    addError = 'Could not add the sound: disk full';
    await t.tap(rowButton('Test Honk', 'Add'));
    await t.pump();
    expect(find.text('Could not add the sound: disk full'), findsOneWidget);
    expect(rowButton('Test Honk', 'Add'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('the files it downloaded are deleted when it goes', (t) async {
    final other = File('${dir.path}${Platform.pathSeparator}keep.mp3')
      ..writeAsBytesSync(fakeMp3Bytes());
    await t.pumpWidget(app());
    await search(t, 'honk');
    await t.tap(rowButton('Test Honk', 'Preview'));
    await t.pump();
    await t.tap(rowButton('SEÑAL de prueba', 'Add'));
    await t.pump();
    expect(dir.listSync(), hasLength(3));
    await unmount(t);
    expect(dir.listSync().map((e) => e.path), [other.path]);
  });

  testWidgets('removed from the board, it can be added again', (t) async {
    await t.pumpWidget(app());
    await search(t, 'honk');
    await t.tap(rowButton('Test Honk', 'Add'));
    await t.pump();
    expect(rowButton('Test Honk', 'Added'), findsOneWidget);
    alreadyAdded.remove('101'); // removed from its tile
    await t.pumpWidget(app());
    expect(rowButton('Test Honk', 'Add'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('Stop stays while a new preview loads and the old one ends', (
    t,
  ) async {
    await t.pumpWidget(app());
    await search(t, 'honk');
    await t.tap(rowButton('Test Honk', 'Preview'));
    await t.pump();
    playing.value = true;
    await t.pump();
    client.downloadGate = Completer();
    await t.tap(rowButton('SEÑAL de prueba', 'Preview'));
    await t.pump();
    expect(rowButton('SEÑAL de prueba', 'Stop'), findsOneWidget);
    // The first preview ends while the second one loads.
    playing.value = false;
    await t.pump();
    expect(rowButton('SEÑAL de prueba', 'Stop'), findsOneWidget);
    client.downloadGate!.complete();
    client.downloadGate = null;
    await t.pump();
    expect(calls, ['preview:101', 'preview:303']);
    playing.value = true;
    await t.pump();
    expect(rowButton('SEÑAL de prueba', 'Stop'), findsOneWidget);
    // Stop works on it.
    await t.tap(rowButton('SEÑAL de prueba', 'Stop'));
    await t.pump();
    expect(calls.last, 'stop');
    expect(rowButton('SEÑAL de prueba', 'Preview'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('Stop while it still loads: it never starts', (t) async {
    await t.pumpWidget(app());
    await search(t, 'honk');
    client.downloadGate = Completer();
    await t.tap(rowButton('Test Honk', 'Preview'));
    await t.pump();
    await t.tap(rowButton('Test Honk', 'Stop'));
    await t.pump();
    client.downloadGate!.complete();
    client.downloadGate = null;
    await t.pump();
    expect(calls, ['stop']);
    expect(rowButton('Test Honk', 'Preview'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('Save downloads the file and hands it over', (t) async {
    await t.pumpWidget(app());
    await search(t, 'honk');
    await t.tap(find.byIcon(FluentIcons.download).first);
    await t.pump();
    expect(calls, ['save:101']);
    expect(client.downloads, 1);
    saveError = "Couldn't save the sound.";
    await t.tap(find.byIcon(FluentIcons.download).first);
    await t.pump();
    expect(find.text("Couldn't save the sound."), findsOneWidget);
    expect(client.downloads, 1, reason: 'the file is reused');
    await unmount(t);
  });

  for (final width in [700.0, 1100.0]) {
    testWidgets('lays out at $width px', (t) async {
      t.view.physicalSize = Size(width, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(app());
      await t.pump();
      expect(t.takeException(), isNull);
      client.onSearch = (q, page) async => MyInstantsPage(
        [
          ...FakeClient.fixturePage().items,
          MyInstant(
            id: '9',
            title: 'A very long sound name that goes on and on ' * 4,
            slug: 'long',
            soundUrl: Uri.parse(
              'https://www.myinstants.com/media/sounds/long.mp3',
            ),
            pageUrl: Uri.parse('https://www.myinstants.com/en/instant/long/'),
          ),
        ],
        page: 1,
        hasMore: true,
      );
      await search(t, 'honk');
      expect(t.takeException(), isNull);
      await t.tap(rowButton('Test Honk', 'Preview'));
      await t.pump();
      await t.tap(rowButton('Test Honk', 'Add'));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('Load more'), findsOneWidget);
      await unmount(t);
    });
  }
}
