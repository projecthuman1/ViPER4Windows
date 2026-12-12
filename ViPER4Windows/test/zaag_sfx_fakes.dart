// Fakes for the Zaagify Sound FX card tests: myinstants with no network,
// a decoder that makes a tone instead of running ffmpeg, and an audio
// engine channel that records what it is asked.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/soundboard/myinstants_client.dart';

import 'myinstants_fixture.dart';

/// Fails every request: nothing may go online in tests.
class SfxNoNetwork implements MyInstantsTransport {
  @override
  Future<MyHttpResponse> get(Uri url, {bool followRedirects = true}) =>
      throw StateError('no network in tests');

  @override
  void close() {}
}

/// Answers searches from the fixture and "downloads" a few fake bytes.
class SfxFakeMyInstants extends MyInstantsClient {
  SfxFakeMyInstants() : super(transport: SfxNoNetwork());

  final requests = <String>[];
  var downloads = 0;

  @override
  Future<MyInstantsPage> search(
    String query, {
    int page = 1,
    MyInstantsCancel? cancel,
  }) {
    requests.add('search:$query:$page');
    return Future.value(
      MyInstantsPage(
        parseMyInstantsListing(kMyInstantsSearchFixture),
        page: page,
        hasMore: false,
      ),
    );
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
        parseMyInstantsListing(kMyInstantsSearchFixture),
        page: page,
        hasMore: false,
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
    dir.createSync(recursive: true);
    return File(
      '${dir.path}${Platform.pathSeparator}${item.slug}-${item.id}.mp3',
    )..writeAsBytesSync(fakeMp3Bytes());
  }
}

/// A decoder for ZaagSfxLibrary.decodeOverride and ZaagSfxPreview.decode:
/// half a second of a 440 Hz tone, or an error for a file whose name has
/// "broken" in it (a file that isn't a sound).
Future<Float32List> fakeSfxDecode(
  String path, {
  required int sr,
  required int channels,
  String? filter,
}) async {
  if (path.toLowerCase().contains('broken')) {
    throw const FormatException('not audio');
  }
  final frames = sr ~/ 2;
  final out = Float32List(frames * channels);
  for (var i = 0; i < frames; i++) {
    final v = 0.3 * math.sin(2 * math.pi * 440 * i / sr);
    for (var c = 0; c < channels; c++) {
      out[i * channels + c] = v;
    }
  }
  return out;
}

/// The audio engine's channel for the Sound FX preview: records each call
/// (method and tag) and says a clip is playing until it is stopped.
class FakeClipChannel {
  FakeClipChannel([this.name = 'test/zaag_sfx_stream']);

  final String name;
  late final channel = MethodChannel(name);
  final calls = <String>[];
  final tags = <String?>[];
  var playing = false;

  TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void install() {
    _messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c.method);
      final args = c.arguments;
      tags.add(args is Map ? args['tag'] as String? : null);
      switch (c.method) {
        case 'playClip':
          playing = true;
          return null;
        case 'stopClips':
          playing = false;
          return null;
        case 'clipRemaining':
          return playing ? 1.0 : 0.0;
      }
      return null;
    });
  }

  void uninstall() => _messenger.setMockMethodCallHandler(channel, null);
}
