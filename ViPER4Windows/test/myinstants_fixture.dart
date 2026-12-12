// Synthetic pages that mimic myinstants.com's markup, for the client and
// browser tests. Made-up titles and paths: no real myinstants HTML or audio.

const kMyInstantsSearchFixture = r'''
<!DOCTYPE html><html><head><title>Fixture</title>
<script type="application/ld+json">{"@type":"BreadcrumbList"}</script></head>
<body>
<form id="searchbar" action="/en/search/"><input type="search" name="name"></form>
<div id="instants_container">
<div class="instants result-page">
<div class="instant">
<div class="circle small-button-background" style="background-color:#ff0000;"></div>
<button class="small-button" onclick="play('/media/sounds/test-honk.mp3', 'loader-101', 'test-honk')" title="Play Test Honk sound" type="button"></button>
<div id="loader-101" class="loader"></div>
<a href="/en/instant/test-honk/" class="instant-link link-secondary">Test Honk</a>
<div class="result-page-instant-sharebox">
<button type="button" class="instant-action-button" onclick="favorite('101')" title="Add 'Test Honk' to favorites"></button>
<button type="button" class="webshare instant-action-button" onclick="share('Test Honk', 'https://www.myinstants.com/en/instant/test-honk/', '/media/sounds/test-honk.mp3', 'test-honk')" title="Share 'Test Honk'"></button>
</div>
</div>
<div class="instant">
<div class="circle small-button-background" style="background-color:#00ff00;"></div>
<button class="small-button" onclick="play('/media/sounds/fake-boom_Ab3dE.mp3', 'loader-202', 'fake-boom-and-bang-4242')" title="Play fake boom&amp;bang it&#x27;s loud sound" type="button"></button>
<a href="/en/instant/fake-boom-and-bang-4242/" class="instant-link link-secondary">fake boom&amp;bang it&#x27;s loud</a>
<div class="result-page-instant-sharebox">
<button type="button" class="webshare instant-action-button" onclick="share('fake boom\u0026bang it\u0027s loud', 'https://www.myinstants.com/en/instant/fake-boom-and-bang-4242/', '/media/sounds/fake-boom_Ab3dE.mp3', 'fake-boom-and-bang-4242')"></button>
</div>
</div>
<div class="instant">
<button class="small-button" onclick="play('/media/sounds/sonido-prueba-ñ.mp3', 'loader-303', 'sonido-prueba-n-77')" title="Play SEÑAL de prueba sound" type="button"></button>
<a href="/en/instant/sonido-prueba-n-77/" class="instant-link link-secondary">SEÑAL de prueba</a>
</div>
<div class="instant">
<!-- malformed entry: no play button; parser must skip it -->
<a href="/en/instant/broken-entry/" class="instant-link link-secondary">Broken entry</a>
</div>
<div class="instant">
<!-- unsafe path; parser must reject anything not under /media/sounds/ -->
<button class="small-button" onclick="play('https://evil.example/x.mp3', 'loader-404', 'evil')" type="button"></button>
<a href="/en/instant/evil/" class="instant-link link-secondary">Evil</a>
</div>
</div>
</div>
<div id="loading"></div>
<script>function infiniteScroll(){ /* fetch(`?${params}`) with params.set('page', n) */ }</script>
</body></html>
''';
// Expected: 3 instants:
//  ('Test Honk', '/media/sounds/test-honk.mp3', '/en/instant/test-honk/', id 101)
//  ("fake boom&bang it's loud", '/media/sounds/fake-boom_Ab3dE.mp3', '/en/instant/fake-boom-and-bang-4242/', id 202)
//  ('SEÑAL de prueba', '/media/sounds/sonido-prueba-ñ.mp3', '/en/instant/sonido-prueba-n-77/', id 303)

const kMyInstantsNoResultsFixture = r'''
<!DOCTYPE html><html><body>
<div id="instants_container"><div class="instants result-page">
<h2>No results for "qwzx"</h2>
</div></div></body></html>
''';
// Served with HTTP 404. Treat (404 + 0 entries) as "no results / end of pages", not an error.

const kMyInstantsDetailFixture = r'''
<!DOCTYPE html><html><head>
<script>var preloadAudioUrl='/media/sounds/test-honk.mp3';</script>
<meta property="og:title" content="Test Honk - Sound Button"/>
<meta property="og:url" content="https://www.myinstants.com/en/instant/test-honk/"/>
<meta property="og:audio" content="https://www.myinstants.com/media/sounds/test-honk.mp3"/>
<meta property="og:audio:type" content="audio/mpeg"/>
</head><body>
<h1 id="instant-page-title">Test Honk</h1>
<button id="instant-page-button-element" class="large-button" data-url="/media/sounds/test-honk.mp3" onclick="play('/media/sounds/test-honk.mp3', 'loader-', 'test-honk')"></button>
<a href="/media/sounds/test-honk.mp3" download target="_blank" class="instant-page-extra-button btn btn-primary">Download</a>
<div class="instants"><div class="instant">
<button class="small-button" onclick="play('/media/sounds/related-one.mp3', 'loader-9', 'related-one')"></button>
<a href="/en/instant/related-one/" class="instant-link link-secondary">Related One</a>
</div></div>
</body></html>
''';

/// A synthetic listing page with [count] entries numbered from [start]
/// (a full page has 36).
String myInstantsListing(int count, {int start = 0}) {
  final b = StringBuffer(
    '<!DOCTYPE html><html><body>\n'
    '<div id="instants_container"><div class="instants result-page">\n',
  );
  for (var i = start; i < start + count; i++) {
    b.write(
      '<div class="instant">\n'
      '<div class="circle small-button-background" '
      'style="background-color:#3366ff;"></div>\n'
      '<button class="small-button" onclick="play(\'/media/sounds/gen-$i.mp3\', '
      '\'loader-${1000 + i}\', \'gen-$i\')" title="Play Generated $i sound" '
      'type="button"></button>\n'
      '<a href="/en/instant/gen-$i/" class="instant-link link-secondary">'
      'Generated $i</a>\n'
      '</div>\n',
    );
  }
  b.write('</div></div></body></html>\n');
  return b.toString();
}

/// The first bytes of an MP3 file with an ID3 tag, padded to [size] bytes.
List<int> fakeMp3Bytes([int size = 64]) => [
  0x49,
  0x44,
  0x33,
  0x04,
  ...List.filled(size - 4, 0),
];
