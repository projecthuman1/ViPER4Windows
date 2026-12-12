import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:viper4windows/app_version.dart';

/// One sound button from myinstants.com.
class MyInstant {
  /// Numeric id from `loader-<id>` ('' if absent).
  final String id;

  /// Entity-decoded, trimmed.
  final String title;
  final String slug;

  /// `https://www.myinstants.com/media/sounds/<x>.mp3`
  final Uri soundUrl;

  /// `https://www.myinstants.com/en/instant/<slug>/`
  final Uri pageUrl;

  /// ARGB from the button's style background-color, if any.
  final int? color;

  const MyInstant({
    required this.id,
    required this.title,
    required this.slug,
    required this.soundUrl,
    required this.pageUrl,
    this.color,
  });

  @override
  String toString() => 'MyInstant($id, $slug)';
}

/// One page of search or trending results.
class MyInstantsPage {
  final List<MyInstant> items;
  final int page;
  final bool hasMore;

  const MyInstantsPage(this.items, {required this.page, required this.hasMore});
}

enum MyInstantsError {
  offline,
  blocked,
  layoutChanged,
  notFound,
  tooLarge,
  notAudio,
  badUrl,
  http,
  cancelled,
}

class MyInstantsException implements Exception {
  final MyInstantsError kind;

  /// User-facing English.
  final String message;

  const MyInstantsException(this.kind, this.message);

  @override
  String toString() => message;
}

/// What a [MyInstantsTransport] returns: the headers, and the body as a
/// stream that is only read when the caller wants it. [cancel] closes the
/// connection (also when the body was not read).
class MyHttpResponse {
  final int status;
  final String? contentType;
  final int? contentLength;

  /// Where a redirect points (the Location header), if any.
  final String? location;
  final Stream<List<int>> body;
  final Future<void> Function() cancel;

  const MyHttpResponse({
    required this.status,
    this.contentType,
    this.contentLength,
    this.location,
    required this.body,
    required this.cancel,
  });
}

/// Lets the caller give up on a request: its connection is closed and it
/// throws a [MyInstantsException] of kind [MyInstantsError.cancelled].
class MyInstantsCancel {
  final _done = Completer<void>();

  bool get isCancelled => _done.isCompleted;
  Future<void> get whenCancelled => _done.future;

  void cancel() {
    if (!_done.isCompleted) _done.complete();
  }
}

/// The HTTP layer, so tests can answer without the network.
abstract interface class MyInstantsTransport {
  Future<MyHttpResponse> get(Uri url, {bool followRedirects = true});
  void close();
}

/// [MyInstantsTransport] over dart:io: one [HttpClient] per request, closed
/// by the response's `cancel`. Plain GETs: no cookies and no extra headers.
/// (No custom Accept-Encoding: the site would answer with brotli, which
/// dart:io can't decode; the default gzip is fine.)
class IoMyInstantsTransport implements MyInstantsTransport {
  final _open = <HttpClient>{};

  @override
  Future<MyHttpResponse> get(Uri url, {bool followRedirects = true}) async {
    final client = HttpClient()
      ..userAgent = 'ViPER4Windows/$kAppVersion'
      ..connectionTimeout = const Duration(seconds: 15);
    _open.add(client);
    Future<void> cancel() async {
      _open.remove(client);
      client.close(force: true);
    }

    try {
      final req = await client.getUrl(url);
      req.followRedirects = followRedirects;
      final res = await req.close();
      return MyHttpResponse(
        status: res.statusCode,
        contentType: res.headers.contentType?.mimeType,
        contentLength: res.contentLength >= 0 ? res.contentLength : null,
        location: res.headers.value(HttpHeaders.locationHeader),
        body: res,
        cancel: cancel,
      );
    } catch (_) {
      await cancel();
      rethrow;
    }
  }

  @override
  void close() {
    for (final c in _open.toList()) {
      c.close(force: true);
    }
    _open.clear();
  }
}

/// Searches myinstants.com and downloads its sound files. Nothing here runs
/// on its own: every request comes from something the user did.
class MyInstantsClient {
  MyInstantsClient({
    MyInstantsTransport? transport,
    this.maxBytes = 5 * 1024 * 1024,
  }) : _transport = transport ?? IoMyInstantsTransport();

  final MyInstantsTransport _transport;

  /// Largest sound file accepted.
  final int maxBytes;

  static const host = 'www.myinstants.com';

  /// Largest listing page read.
  static const maxPageBytes = 2 * 1024 * 1024;

  /// Time allowed for a whole response.
  static const timeout = Duration(seconds: 30);

  /// Entries on a full listing page; fewer means it was the last one.
  static const pageSize = 36;

  final _cache = <String, MyInstantsPage>{};

  /// `https://www.myinstants.com/en/search/?name=q[&page=n]`
  static Uri searchUri(String query, {int page = 1}) => Uri(
    scheme: 'https',
    host: host,
    path: '/en/search/',
    queryParameters: {'name': query, if (page > 1) 'page': '$page'},
  );

  /// `https://www.myinstants.com/en/index/us/[?page=n]`
  static Uri trendingUri({String country = 'us', int page = 1}) {
    final c = RegExp(r'^[a-z]{2}$').hasMatch(country) ? country : 'us';
    return Uri(
      scheme: 'https',
      host: host,
      path: '/en/index/$c/',
      queryParameters: page > 1 ? {'page': '$page'} : null,
    );
  }

  Future<MyInstantsPage> search(
    String query, {
    int page = 1,
    MyInstantsCancel? cancel,
  }) {
    final q = query.trim();
    if (q.isEmpty) {
      return Future.value(MyInstantsPage(const [], page: page, hasMore: false));
    }
    return _listing(
      'search\n$q\n$page',
      searchUri(q, page: page),
      page,
      cancel,
    );
  }

  Future<MyInstantsPage> trending({
    String country = 'us',
    int page = 1,
    MyInstantsCancel? cancel,
  }) {
    final url = trendingUri(country: country, page: page);
    return _listing('trending\n${url.path}\n$page', url, page, cancel);
  }

  Future<MyInstantsPage> _listing(
    String key,
    Uri url,
    int page,
    MyInstantsCancel? cancel,
  ) async {
    final cached = _cache[key];
    if (cached != null) return cached;
    final (status, html) = await _fetchPage(url, cancel);
    if (status == 403 || status == 429 || status == 503 || _isChallenge(html)) {
      throw _blocked;
    }
    if (status != 200 && status != 404) throw _httpError(status);
    final (items, buttons) = _parseListing(html);
    if (status == 200 && items.isEmpty && !_noResults.hasMatch(html)) {
      throw const MyInstantsException(
        MyInstantsError.layoutChanged,
        "myinstants.com changed its pages, so the results can't be read "
        'here. Open it in your browser instead.',
      );
    }
    // A 404 is how the site says "no results" (and past the last page).
    // A full page counts the buttons on it, also those left out here
    // (repeats, odd links): there may be more after it.
    final result = MyInstantsPage(
      items,
      page: page,
      hasMore: status == 200 && buttons >= pageSize,
    );
    _cache[key] = result;
    return result;
  }

  /// Redirects a listing may follow (each one checked).
  static const maxRedirects = 3;

  /// GETs a listing page. Redirects are followed by hand, and only to
  /// https on myinstants.com: a query is never sent anywhere else.
  Future<(int, String)> _fetchPage(Uri url, MyInstantsCancel? cancel) async {
    var at = url;
    for (var hops = 0; ; hops++) {
      final (status, html, location) = await _request(
        at,
        followRedirects: false,
        cancel: cancel,
        (res) async {
          if (res.status >= 300 && res.status < 400) {
            return (res.status, '', res.location);
          }
          final bytes = BytesBuilder(copy: false);
          await for (final chunk in res.body) {
            bytes.add(chunk);
            if (bytes.length > maxPageBytes) {
              throw const MyInstantsException(
                MyInstantsError.layoutChanged,
                'The page from myinstants.com is too big to read here. Open '
                'it in your browser instead.',
              );
            }
          }
          final text = utf8.decode(bytes.takeBytes(), allowMalformed: true);
          return (res.status, text, null);
        },
      );
      if (status < 300 || status >= 400) return (status, html);
      final next = safeMyInstantsRedirect(at, location);
      if (next == null || hops >= maxRedirects) {
        throw const MyInstantsException(
          MyInstantsError.http,
          'myinstants.com sent the request somewhere else. Open it in your '
          'browser instead.',
        );
      }
      at = next;
    }
  }

  /// Downloads [item]'s sound file into [dir] and returns it. Checks the
  /// link, the type and the size before reading the body, and the file's
  /// first bytes after.
  Future<File> download(
    MyInstant item,
    Directory dir, {
    void Function(int received, int? total)? onProgress,
    MyInstantsCancel? cancel,
  }) async {
    final url = safeMyInstantsSoundUrl(item.soundUrl.toString());
    if (url == null) {
      throw const MyInstantsException(
        MyInstantsError.badUrl,
        "That sound's link doesn't point to a myinstants.com sound file.",
      );
    }
    final ext = _extension(url.path)!;
    final id = RegExp(r'^\d{1,12}$').hasMatch(item.id) ? '-${item.id}' : '';
    final base =
        '${dir.path}${Platform.pathSeparator}${_asciiName(item.slug)}$id';
    final part = File('$base.part');
    final target = File('$base$ext');
    try {
      await _request(url, followRedirects: false, cancel: cancel, (res) async {
        _checkSoundResponse(res);
        await dir.create(recursive: true);
        final sink = part.openWrite();
        var received = 0;
        final head = <int>[];
        try {
          await for (final chunk in res.body) {
            received += chunk.length;
            if (received > maxBytes) throw _tooLarge;
            if (head.length < 4) head.addAll(chunk.take(4 - head.length));
            sink.add(chunk);
            onProgress?.call(received, res.contentLength);
          }
        } finally {
          await sink.close();
        }
        if (!looksLikeAudio(head)) throw _notAudio;
      });
      if (await target.exists()) await target.delete();
      return await part.rename(target.path);
    } catch (_) {
      try {
        if (await part.exists()) await part.delete();
      } on FileSystemException {
        // Left for the soundboard to clear at its next start.
      }
      rethrow;
    }
  }

  void _checkSoundResponse(MyHttpResponse res) {
    final s = res.status;
    if (s >= 300 && s < 400) {
      throw const MyInstantsException(
        MyInstantsError.http,
        'myinstants.com sent an unexpected redirect instead of the sound.',
      );
    }
    if (s == 404 || s == 410) {
      throw const MyInstantsException(
        MyInstantsError.notFound,
        'That sound is no longer on myinstants.com.',
      );
    }
    if (s == 403 || s == 429 || s == 503) throw _blocked;
    if (s != 200) throw _httpError(s);
    if (!(res.contentType ?? '').toLowerCase().startsWith('audio/')) {
      throw _notAudio;
    }
    final len = res.contentLength;
    if (len != null && len > maxBytes) throw _tooLarge;
  }

  /// GETs [url] and hands the response to [read], all within [timeout]:
  /// past it the connection is closed and the request counts as offline.
  /// Network failures become [MyInstantsError.offline]; [cancel] ends it
  /// at once with [MyInstantsError.cancelled].
  Future<T> _request<T>(
    Uri url,
    Future<T> Function(MyHttpResponse res) read, {
    bool followRedirects = true,
    MyInstantsCancel? cancel,
  }) async {
    if (cancel?.isCancelled ?? false) throw _cancelled;
    final clock = Stopwatch()..start();
    MyHttpResponse? res;
    Timer? deadline;
    var timedOut = false;
    var cancelled = false;
    final got = _transport.get(url, followRedirects: followRedirects);
    try {
      res = await Future.any<MyHttpResponse>([
        got,
        if (cancel != null)
          cancel.whenCancelled.then<MyHttpResponse>((_) => throw _cancelled),
      ]).timeout(timeout);
      final open = res;
      final left = timeout - clock.elapsed;
      deadline = Timer(left.isNegative ? Duration.zero : left, () {
        timedOut = true;
        open.cancel();
      });
      if (cancel != null) {
        unawaited(
          cancel.whenCancelled.then((_) {
            cancelled = true;
            open.cancel();
          }),
        );
      }
      final value = await read(open);
      if (cancelled) throw _cancelled;
      if (timedOut) throw _offline;
      return value;
    } catch (e) {
      // (The deadline or a cancel may have closed the connection under
      // the reader.)
      if (cancelled || (cancel?.isCancelled ?? false)) throw _cancelled;
      if (e is MyInstantsException) rethrow;
      if (timedOut ||
          e is SocketException ||
          e is HandshakeException ||
          e is TimeoutException ||
          e is HttpException) {
        throw _offline;
      }
      rethrow;
    } finally {
      deadline?.cancel();
      final open = res;
      if (open != null) {
        await open.cancel();
      } else {
        // Given up before the answer came: close it when it does.
        unawaited(
          got.then<void>((r) {
            r.cancel();
          }, onError: (Object _) {}),
        );
      }
    }
  }

  static const _cancelled = MyInstantsException(
    MyInstantsError.cancelled,
    'Cancelled.',
  );

  MyInstantsException get _tooLarge => MyInstantsException(
    MyInstantsError.tooLarge,
    'That sound is too big (over ${(maxBytes / (1024 * 1024)).round()} MB).',
  );

  static const _blocked = MyInstantsException(
    MyInstantsError.blocked,
    'myinstants.com is blocking requests right now. Try again later.',
  );

  static const _notAudio = MyInstantsException(
    MyInstantsError.notAudio,
    "myinstants.com didn't send an audio file for that sound.",
  );

  static MyInstantsException _httpError(int status) => MyInstantsException(
    MyInstantsError.http,
    'myinstants.com answered with an error (HTTP $status). Try again later.',
  );

  static const _offline = MyInstantsException(
    MyInstantsError.offline,
    "Can't reach myinstants.com. Check your internet connection.",
  );

  /// A Cloudflare check page instead of the real one. (Only its title counts
  /// for "Just a moment": a sound could be called that.)
  static bool _isChallenge(String html) =>
      html.contains('cf-chl') || _challengeTitle.hasMatch(html);

  static final _challengeTitle = RegExp(
    r'<title>\s*Just a moment',
    caseSensitive: false,
  );

  static final _noResults = RegExp(
    r'<h2[^>]*>\s*No results',
    caseSensitive: false,
  );

  void close() => _transport.close();
}

/// True when [head] (a file's first bytes) starts like an MP3 (ID3 tag or
/// MPEG frame sync), a WAV (RIFF) or an Ogg file.
bool looksLikeAudio(List<int> head) {
  bool starts(String magic) =>
      head.length >= magic.length &&
      List.generate(
        magic.length,
        (i) => head[i] == magic.codeUnitAt(i),
      ).every((b) => b);
  if (starts('ID3') || starts('RIFF') || starts('OggS')) return true;
  return head.length >= 2 && head[0] == 0xFF && (head[1] & 0xE0) == 0xE0;
}

/// [slug] as a safe ASCII file name stem.
String _asciiName(String slug) {
  var s = slug.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
  s = s.replaceAll(RegExp(r'^_+|_+$'), '');
  if (s.length > 60) s = s.substring(0, 60);
  return s.isEmpty ? 'sound' : s;
}

const _soundExtensions = ['.mp3', '.wav', '.ogg'];

String? _extension(String path) {
  final p = path.toLowerCase();
  for (final e in _soundExtensions) {
    if (p.endsWith(e)) return e;
  }
  return null;
}

final _origin = Uri.parse('https://$_host/');
const _host = MyInstantsClient.host;

/// The absolute URL of a myinstants sound file at [path] (absolute, or
/// relative to the site), or null unless it is an https link on
/// myinstants.com under /media/sounds/ to an .mp3, .wav or .ogg file.
Uri? safeMyInstantsSoundUrl(String path) {
  final raw = path.trim();
  if (raw.isEmpty || raw.contains('\\')) return null;
  final Uri url;
  try {
    url = _origin.resolve(raw);
    // Dot segments are removed by resolve: check the original.
    final segments = Uri.decodeFull(Uri.parse(raw).path).split('/');
    if (segments.any((s) => s == '..' || s == '.')) return null;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
  if (url.scheme != 'https') return null;
  if (url.host != _host && url.host != 'myinstants.com') return null;
  if (url.userInfo.isNotEmpty || (url.hasPort && url.port != 443)) return null;
  if (url.hasQuery || url.hasFragment) return null;
  if (!url.path.startsWith('/media/sounds/')) return null;
  if (url.path.length <= '/media/sounds/'.length) return null;
  if (_extension(url.path) == null) return null;
  return url;
}

/// Where a redirect from [from] to [location] goes, or null unless it is
/// https on myinstants.com (port 443, no user info).
Uri? safeMyInstantsRedirect(Uri from, String? location) {
  final raw = location?.trim() ?? '';
  if (raw.isEmpty || raw.contains('\\')) return null;
  final Uri url;
  try {
    url = from.resolve(raw);
  } on FormatException {
    return null;
  }
  if (url.scheme != 'https') return null;
  if (url.host != _host && url.host != 'myinstants.com') return null;
  if (url.userInfo.isNotEmpty || (url.hasPort && url.port != 443)) return null;
  return url.removeFragment();
}

/// Decodes the HTML entities myinstants uses in titles: numeric ones and
/// `&quot; &lt; &gt; &apos; &amp;`.
String decodeHtmlEntities(String s) {
  String code(Match m, int radix) {
    final n = int.tryParse(m[1]!, radix: radix);
    if (n == null || n <= 0 || n > 0x10FFFF || (n >= 0xD800 && n <= 0xDFFF)) {
      return m[0]!;
    }
    return String.fromCharCode(n);
  }

  return s
      .replaceAllMapped(
        RegExp(r'&#[xX]([0-9a-fA-F]{1,6});'),
        (m) => code(m, 16),
      )
      .replaceAllMapped(RegExp(r'&#(\d{1,7});'), (m) => code(m, 10))
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
}

final _block = RegExp(r'<div\s+class="instant"\s*>', caseSensitive: false);
final _play = RegExp(
  r'''onclick="play\(\s*'(/media/sounds/[^'"<>]+?)'\s*,\s*'loader-(\d*)'\s*,\s*'([^']*)'\s*\)"''',
);
final _link = RegExp(
  r'''<a\s+href="(/[a-z]{2}/instant/[^"/]+/)"[^>]*>([^<]*)</a>''',
);
final _titleAttr = RegExp(r'''title="Play (.*?) sound"''');
final _color = RegExp(
  r'background-color:\s*#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})\b',
);

/// The sound buttons on a myinstants listing page (search, trending,
/// category), in page order, without duplicates or unsafe links.
List<MyInstant> parseMyInstantsListing(String html) => _parseListing(html).$1;

/// [parseMyInstantsListing], and how many play buttons the page has (also
/// those left out: repeats, odd links), to tell whether it was full.
(List<MyInstant>, int) _parseListing(String html) {
  final starts = _block.allMatches(html).map((m) => m.start).toList();
  final chunks = <String>[
    for (var i = 0; i < starts.length; i++)
      html.substring(
        starts[i],
        i + 1 < starts.length ? starts[i + 1] : html.length,
      ),
  ];
  var buttons = 0;
  final out = <MyInstant>[];
  final seen = <String>{};
  if (chunks.isNotEmpty) {
    for (final chunk in chunks) {
      if (chunk.contains(_onPlay)) buttons++;
      final p = _play.firstMatch(chunk);
      if (p == null) continue;
      final item = _instant(chunk, p);
      if (item != null && seen.add(item.soundUrl.path)) out.add(item);
    }
  } else {
    // Unknown wrapper markup: take every play button in the page.
    buttons = _onPlay.allMatches(html).length;
    for (final p in _play.allMatches(html)) {
      final end = html.indexOf('onclick="play(', p.end);
      final chunk = html.substring(p.start, end < 0 ? html.length : end);
      final item = _instant(chunk, p);
      if (item != null && seen.add(item.soundUrl.path)) out.add(item);
    }
  }
  return (out, buttons);
}

const _onPlay = 'onclick="play(';

MyInstant? _instant(String chunk, Match p) {
  final sound = safeMyInstantsSoundUrl(p[1]!);
  if (sound == null) return null;
  final link = _link.firstMatch(chunk);
  final linkSlug = link == null
      ? ''
      : link[1]!.split('/').where((s) => s.isNotEmpty).last;
  final slug = p[3]!.trim().isNotEmpty ? p[3]!.trim() : linkSlug;
  String clean(String s) =>
      decodeHtmlEntities(s).replaceAll(RegExp(r'\s+'), ' ').trim();
  var title = link == null ? '' : clean(link[2]!);
  if (title.isEmpty) title = clean(_titleAttr.firstMatch(chunk)?[1] ?? '');
  if (title.isEmpty) title = slug;
  if (title.isEmpty) return null;
  final pagePath = link?[1] ?? (slug.isEmpty ? null : '/en/instant/$slug/');
  final page = pagePath == null ? _origin : _origin.resolve(pagePath);
  return MyInstant(
    id: p[2]!,
    title: title,
    slug: slug.isEmpty ? 'sound' : slug,
    soundUrl: sound,
    pageUrl: page,
    color: _parseColor(chunk),
  );
}

int? _parseColor(String chunk) {
  final m = _color.firstMatch(chunk);
  if (m == null) return null;
  var hex = m[1]!;
  if (hex.length == 3) hex = hex.split('').map((c) => '$c$c').join();
  return 0xFF000000 | int.parse(hex, radix: 16);
}

final _ogAudio = [
  RegExp(
    r'''<meta\s+property="og:audio"\s+content="([^"]+)"''',
    caseSensitive: false,
  ),
  RegExp(
    r'''<meta\s+content="([^"]+)"\s+property="og:audio"''',
    caseSensitive: false,
  ),
];
final _dataUrl = RegExp(r'''data-url="([^"]+)"''');
final _preload = RegExp(r'''preloadAudioUrl\s*=\s*['"]([^'"]+)['"]''');

/// The sound file of a myinstants instant page: og:audio, else the button's
/// data-url, else the preloadAudioUrl script variable. Only safe links
/// count.
Uri? parseMyInstantsDetail(String html) {
  for (final pattern in [..._ogAudio, _dataUrl, _preload]) {
    for (final m in pattern.allMatches(html)) {
      final url = safeMyInstantsSoundUrl(decodeHtmlEntities(m[1]!));
      if (url != null) return url;
    }
  }
  return null;
}
