import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/soundboard/myinstants_client.dart';

import 'myinstants_fixture.dart';

/// Answers requests from [handler], records them, and notes whether a body
/// was read and whether each response was closed.
class FakeTransport implements MyInstantsTransport {
  FakeTransport(this.handler);

  FutureOr<MyHttpResponse> Function(Uri url) handler;
  final requests = <Uri>[];
  final redirectFlags = <bool>[];
  var bodiesRead = 0;
  var cancels = 0;
  var closed = false;

  @override
  Future<MyHttpResponse> get(Uri url, {bool followRedirects = true}) async {
    requests.add(url);
    redirectFlags.add(followRedirects);
    return handler(url);
  }

  @override
  void close() => closed = true;

  MyHttpResponse respond(
    int status, {
    String? html,
    List<int>? bytes,
    String? contentType,
    int? contentLength,
    int chunk = 16,
    String? location,
  }) {
    final data = bytes ?? utf8.encode(html ?? '');
    Stream<List<int>> body() async* {
      bodiesRead++;
      for (var i = 0; i < data.length; i += chunk) {
        yield data.sublist(
          i,
          i + chunk > data.length ? data.length : i + chunk,
        );
      }
    }

    return MyHttpResponse(
      status: status,
      contentType: contentType ?? (html != null ? 'text/html' : 'audio/mpeg'),
      contentLength: contentLength,
      location: location,
      body: body(),
      cancel: () async => cancels++,
    );
  }
}

MyInstant _item(String sound, {String slug = 'test-honk', String id = '101'}) =>
    MyInstant(
      id: id,
      title: 'Test Honk',
      slug: slug,
      soundUrl: Uri.parse(sound),
      pageUrl: Uri.parse('https://www.myinstants.com/en/instant/$slug/'),
    );

Matcher _fails(MyInstantsError kind) =>
    throwsA(isA<MyInstantsException>().having((e) => e.kind, 'kind', kind));

void main() {
  group('parsing', () {
    test('a search page gives its three good entries in order', () {
      final items = parseMyInstantsListing(kMyInstantsSearchFixture);
      expect(items.map((i) => '[${i.id}] ${i.title}'), [
        '[101] Test Honk',
        "[202] fake boom&bang it's loud",
        '[303] SEÑAL de prueba',
      ]);
      final honk = items[0];
      expect(honk.slug, 'test-honk');
      expect(
        honk.soundUrl.toString(),
        'https://www.myinstants.com/media/sounds/test-honk.mp3',
      );
      expect(
        honk.pageUrl.toString(),
        'https://www.myinstants.com/en/instant/test-honk/',
      );
      expect(honk.color, 0xFFFF0000);
      expect(items[1].slug, 'fake-boom-and-bang-4242');
      expect(items[1].color, 0xFF00FF00);
      expect(items[2].color, isNull);
      expect(items[2].soundUrl.host, 'www.myinstants.com');
      expect(
        items[2].soundUrl.path,
        startsWith('/media/sounds/sonido-prueba-'),
      );
    });

    test('skips the entry without a play button and the off-site one', () {
      final items = parseMyInstantsListing(kMyInstantsSearchFixture);
      expect(items.any((i) => i.title == 'Broken entry'), isFalse);
      expect(items.any((i) => i.title == 'Evil'), isFalse);
      expect(
        items.every((i) => i.soundUrl.host == 'www.myinstants.com'),
        isTrue,
      );
    });

    test('a sound listed twice appears once', () {
      const tag = '<div class="instant">';
      final start = kMyInstantsSearchFixture.indexOf(tag);
      final one = kMyInstantsSearchFixture.substring(
        start,
        kMyInstantsSearchFixture.indexOf(tag, start + 1),
      );
      final html = '<html><body>$one$one</body></html>';
      expect(parseMyInstantsListing(html), hasLength(1));
    });

    test('unknown wrapper markup falls back to the play buttons', () {
      const html = '''
<ul><li class="snd"><button onclick="play('/media/sounds/a-one.mp3', 'loader-7', 'a-one')"></button>
<a href="/en/instant/a-one/">A &amp; One</a></li>
<li class="snd"><button onclick="play('/media/sounds/b-two.wav', 'loader-', 'b-two')" title="Play B Two sound"></button></li></ul>''';
      final items = parseMyInstantsListing(html);
      expect(items.map((i) => i.title), ['A & One', 'B Two']);
      expect(items[0].id, '7');
      expect(items[1].id, '');
      expect(
        items[1].pageUrl.toString(),
        'https://www.myinstants.com/en/instant/b-two/',
      );
    });

    test('pages with no results or no entries parse to nothing', () {
      expect(parseMyInstantsListing(kMyInstantsNoResultsFixture), isEmpty);
      expect(parseMyInstantsListing(''), isEmpty);
    });

    test('a generated full page has 36 entries', () {
      expect(parseMyInstantsListing(myInstantsListing(36)), hasLength(36));
    });

    test('the detail page prefers og:audio, then data-url, then the script', () {
      expect(
        parseMyInstantsDetail(kMyInstantsDetailFixture).toString(),
        'https://www.myinstants.com/media/sounds/test-honk.mp3',
      );
      const dataUrl =
          '<script>var preloadAudioUrl=\'/media/sounds/c.mp3\';</script>'
          '<button data-url="/media/sounds/b.mp3"></button>';
      expect(parseMyInstantsDetail(dataUrl)!.path, '/media/sounds/b.mp3');
      const og =
          '<meta property="og:audio" content="https://www.myinstants.com/media/sounds/a.mp3"/>$dataUrl';
      expect(parseMyInstantsDetail(og)!.path, '/media/sounds/a.mp3');
      const script =
          '<script>var preloadAudioUrl = "/media/sounds/c.mp3";</script>';
      expect(parseMyInstantsDetail(script)!.path, '/media/sounds/c.mp3');
      // An unsafe og:audio is passed over.
      const evil =
          '<meta property="og:audio" content="https://evil.example/media/sounds/a.mp3"/>$dataUrl';
      expect(parseMyInstantsDetail(evil)!.path, '/media/sounds/b.mp3');
      expect(parseMyInstantsDetail('<html></html>'), isNull);
    });

    test('HTML entities are decoded, &amp; last', () {
      expect(
        decodeHtmlEntities('a&amp;b &lt;c&gt; &quot;d&quot;'),
        'a&b <c> "d"',
      );
      expect(decodeHtmlEntities('it&#x27;s &#39;x&#39; &#xF1;'), "it's 'x' ñ");
      expect(decodeHtmlEntities('&amp;lt;'), '&lt;');
      expect(decodeHtmlEntities('&#x1F600;'), '\u{1F600}');
      expect(
        decodeHtmlEntities('&#xD800; &#99999999;'),
        '&#xD800; &#99999999;',
      );
    });
  });

  group('sound link guard', () {
    test('accepts myinstants sound files', () {
      expect(
        safeMyInstantsSoundUrl('/media/sounds/a.mp3').toString(),
        'https://www.myinstants.com/media/sounds/a.mp3',
      );
      expect(
        safeMyInstantsSoundUrl('https://myinstants.com/media/sounds/a.OGG'),
        isNotNull,
      );
      expect(safeMyInstantsSoundUrl('/media/sounds/a b.wav'), isNotNull);
    });

    test('rejects anything else', () {
      for (final bad in [
        'https://evil.example/x.mp3',
        '//evil.example/media/sounds/x.mp3',
        'http://www.myinstants.com/media/sounds/x.mp3',
        'https://www.myinstants.com/media/other/x.mp3',
        '/media/sounds/../x.mp3',
        '/media/sounds/%2e%2e/x.mp3',
        '/media/sounds/x.exe',
        '/media/sounds/x.mp3?y=1',
        '/media/sounds/',
        'https://www.myinstants.com:8443/media/sounds/x.mp3',
        'https://user@www.myinstants.com/media/sounds/x.mp3',
        'https://www.myinstants.com.evil.example/media/sounds/x.mp3',
        r'\media\sounds\x.mp3',
        '',
      ]) {
        expect(safeMyInstantsSoundUrl(bad), isNull, reason: bad);
      }
    });

    test('audio magic bytes', () {
      expect(looksLikeAudio(utf8.encode('ID3')), isTrue);
      expect(looksLikeAudio([0xFF, 0xFB, 0x90, 0x00]), isTrue);
      expect(looksLikeAudio(utf8.encode('RIFF')), isTrue);
      expect(looksLikeAudio(utf8.encode('OggS')), isTrue);
      expect(looksLikeAudio(utf8.encode('<!DO')), isFalse);
      expect(looksLikeAudio([0xFF, 0x10]), isFalse);
      expect(looksLikeAudio([]), isFalse);
    });
  });

  group('listing requests', () {
    test('search and trending URLs', () {
      expect(
        MyInstantsClient.searchUri('air horn').toString(),
        'https://www.myinstants.com/en/search/?name=air+horn',
      );
      expect(
        MyInstantsClient.searchUri('a&b ñ', page: 2).toString(),
        'https://www.myinstants.com/en/search/?name=a%26b+%C3%B1&page=2',
      );
      expect(
        MyInstantsClient.trendingUri().toString(),
        'https://www.myinstants.com/en/index/us/',
      );
      expect(
        MyInstantsClient.trendingUri(country: 'gb', page: 3).toString(),
        'https://www.myinstants.com/en/index/gb/?page=3',
      );
      expect(
        MyInstantsClient.trendingUri(country: '../x').path,
        '/en/index/us/',
      );
    });

    test('a page of results, and whether more follow', () async {
      late FakeTransport t;
      t = FakeTransport((u) {
        final page = u.queryParameters['page'];
        return t.respond(
          200,
          html: page == null
              ? myInstantsListing(36)
              : myInstantsListing(5, start: 36),
        );
      });
      final c = MyInstantsClient(transport: t);
      final first = await c.search('  gen ');
      expect(first.items, hasLength(36));
      expect(first.hasMore, isTrue);
      expect(first.page, 1);
      expect(t.requests.single.queryParameters['name'], 'gen');
      final second = await c.search('gen', page: 2);
      expect(second.items, hasLength(5));
      expect(second.hasMore, isFalse);
      expect(t.cancels, 2, reason: 'every response is closed');
      final trending = await c.trending();
      expect(trending.items, hasLength(36));
      expect(t.requests.last.path, '/en/index/us/');
      c.close();
      expect(t.closed, isTrue);
    });

    test('results are kept for the session', () async {
      late FakeTransport t;
      t = FakeTransport((_) => t.respond(200, html: kMyInstantsSearchFixture));
      final c = MyInstantsClient(transport: t);
      await c.search('honk');
      await c.search('honk');
      await c.trending();
      await c.trending();
      expect(t.requests, hasLength(2));
    });

    test('an empty query sends nothing', () async {
      late FakeTransport t;
      t = FakeTransport((_) => t.respond(200, html: kMyInstantsSearchFixture));
      final r = await MyInstantsClient(transport: t).search('   ');
      expect(r.items, isEmpty);
      expect(t.requests, isEmpty);
    });

    test(
      'no results (404, or 200 with the heading) is an empty last page',
      () async {
        late FakeTransport t;
        t = FakeTransport(
          (_) => t.respond(404, html: kMyInstantsNoResultsFixture),
        );
        final r = await MyInstantsClient(transport: t).search('qwzx');
        expect(r.items, isEmpty);
        expect(r.hasMore, isFalse);
        t.handler = (_) => t.respond(200, html: kMyInstantsNoResultsFixture);
        final r2 = await MyInstantsClient(transport: t).search('qwzx');
        expect(r2.items, isEmpty);
        // Past the last page also answers 404.
        t.handler = (_) => t.respond(404, html: '<html></html>');
        final r3 = await MyInstantsClient(transport: t).trending(page: 200);
        expect(r3.hasMore, isFalse);
      },
    );

    test('403, 429, 503 and a challenge page are "blocked"', () async {
      late FakeTransport t;
      t = FakeTransport((_) => t.respond(200, html: ''));
      for (final (status, html) in [
        (403, '<html></html>'),
        (429, ''),
        (503, ''),
        (200, '<html><title>Just a moment...</title></html>'),
        (200, '<script src="/cdn-cgi/challenge-platform/h/b/cf-chl"></script>'),
      ]) {
        t.handler = (_) => t.respond(status, html: html);
        await expectLater(
          MyInstantsClient(transport: t).search('x$status'),
          _fails(MyInstantsError.blocked),
        );
      }
      expect(t.requests, hasLength(5), reason: 'no retry');
    });

    test('a sound called "Just a moment" is not a block page', () async {
      late FakeTransport t;
      t = FakeTransport(
        (_) => t.respond(
          200,
          html: kMyInstantsSearchFixture.replaceAll(
            'Test Honk',
            'Just a moment',
          ),
        ),
      );
      final r = await MyInstantsClient(transport: t).search('moment');
      expect(r.items.first.title, 'Just a moment');
    });

    test('network failures are "offline"', () async {
      for (final error in <Object>[
        const SocketException('no route'),
        const HandshakeException('bad'),
        TimeoutException('slow'),
        const HttpException('closed'),
      ]) {
        final t = FakeTransport((_) => throw error);
        await expectLater(
          MyInstantsClient(transport: t).search('honk'),
          _fails(MyInstantsError.offline),
          reason: '$error',
        );
      }
    });

    testWidgets('a response that stalls is closed after 30 s', (tester) async {
      late StreamController<List<int>> body;
      final t = FakeTransport((_) {
        body = StreamController<List<int>>();
        body.add(utf8.encode('<html>'));
        return MyHttpResponse(
          status: 200,
          contentType: 'text/html',
          body: body.stream,
          cancel: () async {
            if (!body.isClosed) {
              body.addError(const HttpException('Connection closed'));
              await body.close();
            }
          },
        );
      });
      Object? error;
      MyInstantsClient(
        transport: t,
      ).search('slow').then<void>((_) {}, onError: (Object e) => error = e);
      await tester.pump(const Duration(seconds: 29));
      expect(error, isNull);
      await tester.pump(const Duration(seconds: 2));
      expect(
        error,
        isA<MyInstantsException>().having(
          (e) => e.kind,
          'kind',
          MyInstantsError.offline,
        ),
      );
    });

    test(
      'a page without entries or a "No results" heading is a layout change',
      () async {
        late FakeTransport t;
        t = FakeTransport(
          (_) => t.respond(200, html: '<html><body><p>New</p></body></html>'),
        );
        await expectLater(
          MyInstantsClient(transport: t).search('honk'),
          _fails(MyInstantsError.layoutChanged),
        );
      },
    );

    test('other errors and oversized pages', () async {
      late FakeTransport t;
      t = FakeTransport((_) => t.respond(500, html: 'oops'));
      await expectLater(
        MyInstantsClient(transport: t).search('honk'),
        _fails(MyInstantsError.http),
      );
      t.handler = (_) => t.respond(
        200,
        html: 'x' * (MyInstantsClient.maxPageBytes + 1),
        chunk: 256 * 1024,
      );
      await expectLater(
        MyInstantsClient(transport: t).search('big'),
        _fails(MyInstantsError.layoutChanged),
      );
    });
  });

  group('download', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('myinstants_dl_'));
    tearDown(() => dir.deleteSync(recursive: true));

    List<String> names() =>
        dir.listSync().map((e) => e.uri.pathSegments.last).toList()..sort();

    const honk = 'https://www.myinstants.com/media/sounds/test-honk.mp3';

    test('writes the file and leaves no .part behind', () async {
      final bytes = fakeMp3Bytes(200);
      late FakeTransport t;
      t = FakeTransport(
        (_) => t.respond(200, bytes: bytes, contentLength: bytes.length),
      );
      final progress = <int>[];
      final f = await MyInstantsClient(transport: t).download(
        _item(honk),
        dir,
        onProgress: (got, total) {
          expect(total, 200);
          progress.add(got);
        },
      );
      expect(f.uri.pathSegments.last, 'test-honk-101.mp3');
      expect(f.readAsBytesSync(), bytes);
      expect(names(), ['test-honk-101.mp3']);
      expect(progress.last, 200);
      expect(t.requests.single.toString(), honk);
      expect(t.redirectFlags.single, isFalse, reason: 'redirects not followed');
      expect(t.cancels, 1);
    });

    test('odd slugs make plain ASCII file names', () async {
      late FakeTransport t;
      t = FakeTransport((_) => t.respond(200, bytes: fakeMp3Bytes()));
      final f = await MyInstantsClient(transport: t).download(
        _item(
          'https://www.myinstants.com/media/sounds/x.ogg',
          slug: r'..\señal/<bad>',
          id: '',
        ),
        dir,
      );
      expect(f.uri.pathSegments.last, 'se_al_bad.ogg');
      expect(f.parent.path, dir.path);
    });

    test(
      'links that are not myinstants sound files are refused unsent',
      () async {
        late FakeTransport t;
        t = FakeTransport((_) => t.respond(200, bytes: fakeMp3Bytes()));
        final c = MyInstantsClient(transport: t);
        for (final url in [
          'http://www.myinstants.com/media/sounds/test-honk.mp3',
          'https://evil.example/media/sounds/test-honk.mp3',
          'https://www.myinstants.com/en/instant/test-honk.mp3',
        ]) {
          await expectLater(
            c.download(_item(url), dir),
            _fails(MyInstantsError.badUrl),
            reason: url,
          );
        }
        expect(t.requests, isEmpty);
        expect(names(), isEmpty);
      },
    );

    test('a redirect, a missing sound or a web page is refused', () async {
      late FakeTransport t;
      t = FakeTransport((_) => t.respond(302, bytes: const []));
      final c = MyInstantsClient(transport: t);
      await expectLater(
        c.download(_item(honk), dir),
        _fails(MyInstantsError.http),
      );
      t.handler = (_) => t.respond(404, bytes: const []);
      await expectLater(
        c.download(_item(honk), dir),
        _fails(MyInstantsError.notFound),
      );
      t.handler = (_) => t.respond(200, html: '<html></html>');
      await expectLater(
        c.download(_item(honk), dir),
        _fails(MyInstantsError.notAudio),
      );
      t.handler = (_) => t.respond(403, bytes: const []);
      await expectLater(
        c.download(_item(honk), dir),
        _fails(MyInstantsError.blocked),
      );
      expect(t.bodiesRead, 0);
      expect(t.cancels, 4);
      expect(names(), isEmpty);
    });

    test('a too-large Content-Length is refused before reading', () async {
      late FakeTransport t;
      t = FakeTransport(
        (_) => t.respond(200, bytes: fakeMp3Bytes(2000), contentLength: 2000),
      );
      await expectLater(
        MyInstantsClient(
          transport: t,
          maxBytes: 1000,
        ).download(_item(honk), dir),
        _fails(MyInstantsError.tooLarge),
      );
      expect(t.bodiesRead, 0);
      expect(names(), isEmpty);
    });

    test(
      'a body past the cap without a length is cut off and deleted',
      () async {
        late FakeTransport t;
        t = FakeTransport((_) => t.respond(200, bytes: fakeMp3Bytes(5000)));
        await expectLater(
          MyInstantsClient(
            transport: t,
            maxBytes: 1000,
          ).download(_item(honk), dir),
          _fails(MyInstantsError.tooLarge),
        );
        expect(t.bodiesRead, 1);
        expect(names(), isEmpty);
      },
    );

    test('a file that does not start like audio is deleted', () async {
      late FakeTransport t;
      t = FakeTransport(
        (_) => t.respond(200, bytes: utf8.encode('<html>not audio</html>')),
      );
      await expectLater(
        MyInstantsClient(transport: t).download(_item(honk), dir),
        _fails(MyInstantsError.notAudio),
      );
      expect(names(), isEmpty);
    });

    test('a dropped connection is "offline" and leaves nothing', () async {
      final t = FakeTransport((_) {
        Stream<List<int>> body() async* {
          yield fakeMp3Bytes(10);
          throw const SocketException('reset');
        }

        return MyHttpResponse(
          status: 200,
          contentType: 'audio/mpeg',
          body: body(),
          cancel: () async {},
        );
      });
      await expectLater(
        MyInstantsClient(transport: t).download(_item(honk), dir),
        _fails(MyInstantsError.offline),
      );
      expect(names(), isEmpty);
    });
  });

  group('review fixes', () {
    test('listings follow redirects only on myinstants.com, by hand', () async {
      late FakeTransport t;
      t = FakeTransport((u) {
        if (u.path == '/en/search/') {
          return t.respond(302, html: '', location: '/en/search/x/?name=honk');
        }
        return t.respond(200, html: kMyInstantsSearchFixture);
      });
      final r = await MyInstantsClient(transport: t).search('honk');
      expect(r.items, hasLength(3));
      expect(t.requests.last.path, '/en/search/x/');
      expect(t.redirectFlags, everyElement(isFalse));
    });

    for (final to in [
      'https://evil.example/en/search/?name=honk',
      'http://www.myinstants.com/en/search/?name=honk',
      'https://user@www.myinstants.com/x/',
      'https://www.myinstants.com:8443/x/',
      null,
    ]) {
      test('a redirect to $to is refused', () async {
        late FakeTransport t;
        t = FakeTransport((u) => t.respond(302, html: '', location: to));
        await expectLater(
          MyInstantsClient(transport: t).search('honk'),
          _fails(MyInstantsError.http),
        );
        expect(t.requests, hasLength(1), reason: 'never asked elsewhere');
      });
    }

    test('endless redirects stop', () async {
      late FakeTransport t;
      t = FakeTransport(
        (u) => t.respond(302, html: '', location: '/en/search/?name=x'),
      );
      await expectLater(
        MyInstantsClient(transport: t).trending(),
        _fails(MyInstantsError.http),
      );
      expect(t.requests.length, MyInstantsClient.maxRedirects + 1);
    });

    test('a full page with a repeat or an odd link still has more', () {
      final html = myInstantsListing(36)
          .replaceFirst(
            '/media/sounds/gen-1.mp3',
            '/media/sounds/gen-0.mp3', // a repeat
          )
          .replaceFirst('/media/sounds/gen-2.mp3', '/media/sounds/gen-2.m4a');
      late FakeTransport t;
      t = FakeTransport((_) => t.respond(200, html: html));
      return MyInstantsClient(transport: t).search('gen').then((r) {
        expect(r.items, hasLength(34));
        expect(r.hasMore, isTrue);
      });
    });

    test('a cancelled request ends at once and closes its answer', () async {
      final answer = Completer<MyHttpResponse>();
      late FakeTransport t;
      t = FakeTransport((_) => answer.future);
      final cancel = MyInstantsCancel();
      final r = MyInstantsClient(transport: t).search('stuck', cancel: cancel);
      cancel.cancel();
      await expectLater(r, _fails(MyInstantsError.cancelled));
      // The answer that comes later is closed.
      answer.complete(t.respond(200, html: kMyInstantsSearchFixture));
      await Future<void>.delayed(Duration.zero);
      expect(t.cancels, 1);
    });

    test('a request cancelled while its body is read', () async {
      late FakeTransport t;
      final cancel = MyInstantsCancel();
      t = FakeTransport(
        (_) => MyHttpResponse(
          status: 200,
          contentType: 'text/html',
          body: (() async* {
            yield utf8.encode('<html>');
            cancel.cancel();
            await Future<void>.delayed(const Duration(milliseconds: 5));
            yield utf8.encode(kMyInstantsSearchFixture);
          })(),
          cancel: () async => t.cancels++,
        ),
      );
      await expectLater(
        MyInstantsClient(transport: t).search('x', cancel: cancel),
        _fails(MyInstantsError.cancelled),
      );
    });
  });
}
