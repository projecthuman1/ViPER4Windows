// Cleanify Studio: the model download (size and hash checked, partial
// files deleted, temp folders only), the stem split's overlap-add (an
// identity model gives the song back), the fast-mode fallback without a
// model, the kick replacement's alignment on a synthetic loop, cancelling,
// and the remix's stages on their own.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:viper4windows/services/clean/clean_dsp.dart';
import 'package:viper4windows/services/clean/clean_kick.dart';
import 'package:viper4windows/services/clean/clean_service.dart';
import 'package:viper4windows/services/clean/clean_stems.dart';
import 'package:viper4windows/services/clean/clean_studio.dart';

import 'zaag_plan_checks.dart' show zaagTempDir;

const _ffmpeg = r'C:\Program Files\ViPER4Windows\ffmpeg\ffmpeg.exe';
const _sr = 44100;

/// A model that hands its input back as one stem (and silence as the
/// others), or split over all of them by fixed shares; it counts its runs
/// and can wait before answering.
class _IdentityModel implements StemModel {
  @override
  final int segment;
  @override
  int get channels => 2;
  @override
  int get sources => 4;
  final List<double> shares;
  final Duration delay;
  int runs = 0;
  bool closed = false;

  _IdentityModel(
    this.segment, {
    this.shares = const [1, 0, 0, 0],
    this.delay = Duration.zero,
  });

  @override
  Future<Float32List> run(Float32List planar) async {
    runs++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final out = Float32List(sources * planar.length);
    for (var s = 0; s < sources; s++) {
      for (var i = 0; i < planar.length; i++) {
        out[s * planar.length + i] = planar[i] * shares[s];
      }
    }
    return out;
  }

  @override
  Future<void> close() async => closed = true;
}

Float32List _noise(int frames, int seed, {double dc = 0}) {
  final r = math.Random(seed);
  final x = Float32List(2 * frames);
  for (var i = 0; i < x.length; i++) {
    x[i] = (r.nextDouble() - 0.5) * 0.6 + dc;
  }
  return x;
}

/// A test server for the download: [body] at /model, or a connection that
/// stalls half way at /slow.
Future<HttpServer> _serve(Uint8List body) async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((req) async {
    final res = req.response;
    if (req.uri.path == '/slow') {
      res.contentLength = body.length;
      res.add(body.sublist(0, body.length ~/ 2));
      await res.flush();
      // never finishes (the test cancels)
      return;
    }
    if (req.uri.path == '/missing') {
      res.statusCode = 404;
      await res.close();
      return;
    }
    res.contentLength = body.length;
    res.add(body);
    await res.close();
  });
  return s;
}

void main() {
  group('model download', () {
    final body = Uint8List.fromList([
      for (var i = 0; i < 300000; i++) (i * 7 + i ~/ 256) & 255,
    ]);
    final info = StemModelInfo(
      fileName: 'test.onnx',
      url: 'http://127.0.0.1:1/never',
      sha256: sha256.convert(body).toString(),
      size: body.length,
    );

    test(
      'a good file is checked and put in place (temp folder only)',
      () async {
        final d = zaagTempDir('cleanify_dl_');
        final server = await _serve(body);
        addTearDown(() => server.close(force: true));
        final store = StemModelStore(dir: '${d.path}\\models', info: info);
        expect(store.present, isFalse);
        final seen = <double>[];
        await store.download(
          url: 'http://127.0.0.1:${server.port}/model',
          progress: seen.add,
        );
        expect(store.present, isTrue);
        expect(File(store.path).readAsBytesSync(), body);
        expect(File('${store.path}.part').existsSync(), isFalse);
        expect(seen.last, 1.0);
        // Everything it wrote is inside the temp folder.
        expect(store.path.startsWith(d.path), isTrue);
        expect(Directory('${d.path}\\models').listSync().map((e) => e.path), [
          store.path,
        ]);
        store.remove();
        expect(store.present, isFalse);
        expect(File(store.path).existsSync(), isFalse);
      },
    );

    test('a wrong hash is rejected and nothing is left', () async {
      final d = zaagTempDir('cleanify_dl_');
      final bad = Uint8List.fromList(body)..[1000] ^= 1;
      final server = await _serve(bad);
      addTearDown(() => server.close(force: true));
      final store = StemModelStore(dir: d.path, info: info);
      await expectLater(
        store.download(url: 'http://127.0.0.1:${server.port}/model'),
        throwsA(
          isA<StemDownloadError>().having(
            (e) => e.message,
            'message',
            contains('SHA-256'),
          ),
        ),
      );
      expect(store.present, isFalse);
      expect(d.listSync(), isEmpty);
    });

    test('a wrong size or a missing file is rejected', () async {
      final d = zaagTempDir('cleanify_dl_');
      final server = await _serve(Uint8List.fromList(body.sublist(0, 1000)));
      addTearDown(() => server.close(force: true));
      final store = StemModelStore(dir: d.path, info: info);
      await expectLater(
        store.download(url: 'http://127.0.0.1:${server.port}/model'),
        throwsA(isA<StemDownloadError>()),
      );
      await expectLater(
        store.download(url: 'http://127.0.0.1:${server.port}/missing'),
        throwsA(isA<StemDownloadError>()),
      );
      expect(d.listSync(), isEmpty);
    });

    test('cancelling half way deletes the partial file', () async {
      final d = zaagTempDir('cleanify_dl_');
      final server = await _serve(body);
      addTearDown(() => server.close(force: true));
      final store = StemModelStore(dir: d.path, info: info);
      var half = false;
      final job = store.download(
        url: 'http://127.0.0.1:${server.port}/slow',
        progress: (p) => half = p >= 0.4,
      );
      while (!half) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(File('${store.path}.part').existsSync(), isTrue);
      store.cancel();
      await expectLater(job, throwsA(isA<StemDownloadCancelled>()));
      expect(d.listSync(), isEmpty);
    });

    test('the service downloads into its own (test) folder', () async {
      final d = zaagTempDir('cleanify_dl_');
      final server = await _serve(body);
      addTearDown(() => server.close(force: true));
      final c = CleanifyService.forTest()
        ..modelStore = StemModelStore(dir: d.path, info: info);
      expect(c.modelStore.dir.startsWith(Directory.systemTemp.path), isTrue);
      final ok = await c.downloadModel(
        url: 'http://127.0.0.1:${server.port}/model',
      );
      expect(ok, isTrue);
      expect(c.modelStore.present, isTrue);
      expect(c.downloading, isFalse);
      expect(c.downloadError, isNull);
      c.removeModel();
      expect(c.modelStore.present, isFalse);
      // A fresh test service never points at the real local data folder.
      final fresh = CleanifyService.forTest();
      expect(
        fresh.modelStore.dir.startsWith(Directory.systemTemp.path),
        isTrue,
      );
      expect(fresh.studioReady, isFalse);
    });
  });

  group('stem split', () {
    test('an identity model gives the song back (overlap-add)', () async {
      for (final frames in [1000, 4096, 10007, 37000]) {
        final x = _noise(frames, frames, dc: 0.05);
        final m = _IdentityModel(4096);
        final stems = await separateStems(x, m);
        expect(stems.length, 4);
        var err = 0.0;
        for (var i = 0; i < x.length; i++) {
          final sum = stems[0][i] + stems[1][i] + stems[2][i] + stems[3][i];
          err = math.max(err, (sum - x[i]).abs());
        }
        expect(err, lessThan(1e-5), reason: '$frames frames');
        // The first stem is the song itself (it got everything).
        var mean = 0.0;
        for (var i = 0; i < x.length; i++) {
          mean += x[i] / x.length;
        }
        var e0 = 0.0;
        for (var i = 0; i < x.length; i++) {
          e0 = math.max(e0, (stems[0][i] - x[i] + 0.75 * mean).abs());
        }
        expect(e0, lessThan(1e-4));
        // Segments every 3/4 of the model's length.
        expect(m.runs, (frames / 3072).ceil());
      }
    });

    test('stems that split the song sum back to it', () async {
      final x = _noise(20000, 3);
      final m = _IdentityModel(2048, shares: const [0.1, 0.2, 0.3, 0.4]);
      final stems = await separateStems(x, m);
      var mean = 0.0;
      for (var i = 0; i < x.length; i++) {
        mean += x[i] / x.length;
      }
      for (var i = 0; i < x.length; i += 97) {
        // Each stem gets its share, and an even share of the mean back.
        expect(stems[3][i], closeTo(0.4 * (x[i] - mean) + mean / 4, 1e-5));
        final sum = stems[0][i] + stems[1][i] + stems[2][i] + stems[3][i];
        expect(sum, closeTo(x[i], 1e-5));
      }
    });

    test('the segment weights cross-fade linearly to a constant', () {
      final w = segmentWeights(8);
      expect(w.toList(), [0.25, 0.5, 0.75, 1.0, 1.0, 0.75, 0.5, 0.25]);
    });

    test('a checkpoint that throws stops between segments', () async {
      final x = _noise(30000, 5);
      final m = _IdentityModel(4096, delay: const Duration(milliseconds: 5));
      var seen = 0.0;
      await expectLater(
        separateStems(
          x,
          m,
          progress: (d) => seen = d,
          checkpoint: () async {
            if (m.runs >= 2) throw const CleanCancelled();
          },
        ),
        throwsA(isA<CleanCancelled>()),
      );
      expect(m.runs, 2);
      expect(seen, lessThan(0.5));
    });

    test('a missing helper is a clear error', () async {
      await expectLater(
        HelperStemModel.start(r'C:\nowhere\v4w-stems.exe', 'model.onnx'),
        throwsA(isA<StemModelError>()),
      );
    });
  });

  group('without the model', () {
    test(
      'Studio falls back to the fast mode',
      () async {
        final d = zaagTempDir('cleanify_fallback_');
        final song = '${d.path}\\Song.wav';
        final raw = File('${d.path}\\song.raw')
          ..writeAsBytesSync(_noise(8 * 48000, 9).buffer.asUint8List());
        await Process.run(_ffmpeg, [
          '-v', 'error', '-f', 'f32le', '-ar', '48000', '-ac', '2', //
          '-i', raw.path, song,
        ]);
        final out = '${d.path}\\Song (Cleanify).mp3';
        final r = await runCleanify(
          ffmpeg: _ffmpeg,
          input: song,
          output: out,
          options: const CleanOptions(studio: true),
          studio: StudioFiles(
            '${d.path}\\v4w-stems.exe',
            '${d.path}\\no-model.onnx',
            '${d.path}\\kicks',
          ),
        );
        expect(r.report.studio, isFalse);
        expect(r.options.studio, isFalse);
        expect(r.report.notes.first, contains('Fast mode'));
        expect(File('$out.part.mp3').existsSync(), isTrue);

        // The service picks the fast mode itself (and names the file so).
        final c = CleanifyService.forTest()
          ..settingsPath = '${d.path}\\cleanify.json'
          ..ffmpegPath = _ffmpeg
          ..stemsExe = '${d.path}\\v4w-stems.exe';
        expect(c.options.studio, isTrue);
        expect(c.studioReady, isFalse);
        await c.cleanify(song);
        expect(c.error, isNull);
        expect(c.result!.options.studio, isFalse);
        expect(c.result!.output, endsWith('Song (Cleanify).mp3'));
      },
      skip: File(_ffmpeg).existsSync() ? false : 'ffmpeg not installed',
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('kick replacement', () {
    // A mushy kick: a 55 Hz body that swells over 20 ms and rings 150 ms,
    // on every beat at 180 BPM, each hit up to 3 ms early or late.
    const bpm = 180.0;
    final beat = (60 / bpm * _sr).round();
    final rnd = math.Random(4);
    final truth = <int>[];
    for (var o = beat; o < 40 * _sr - beat; o += beat) {
      truth.add(o + rnd.nextInt((0.006 * _sr).round()) - (0.003 * _sr).round());
    }
    Float32List mushy() {
      final x = Float32List(2 * 40 * _sr);
      for (final o in truth) {
        for (var i = 0; i < (0.25 * _sr).round(); i++) {
          final t = i / _sr;
          final env = math.min(1.0, t / 0.02) * math.exp(-t / 0.15);
          final v = 0.5 * env * math.sin(2 * math.pi * 55 * t);
          if (2 * (o + i) + 1 < x.length) {
            x[2 * (o + i)] += v;
            x[2 * (o + i) + 1] += v;
          }
        }
      }
      return x;
    }

    // The library kick: a hit that is at full level within a millisecond,
    // a pitch drop to 55 Hz, a short click.
    Float32List clean() {
      final n = (0.3 * _sr).round();
      final x = Float32List(2 * n);
      var ph = 0.0;
      for (var i = 0; i < n; i++) {
        final t = i / _sr;
        final f = 55 + 200 * math.exp(-t / 0.012);
        ph += 2 * math.pi * f / _sr;
        final env = math.min(1.0, t / 0.0005) * math.exp(-t / 0.18);
        final click = t < 0.004 ? 0.3 * math.sin(2 * math.pi * 3000 * t) : 0.0;
        final v = 0.9 * env * math.sin(ph) + click;
        x[2 * i] = v;
        x[2 * i + 1] = v;
      }
      return x;
    }

    test('every hit is replaced, lined up to the hit itself', () {
      final drums = mushy();
      final bass = Float32List(drums.length);
      final before = Float32List.fromList(drums);
      final r = replaceKicks(
        drums,
        bass,
        _sr,
        [for (final o in truth) o + (0.004 * _sr).round()],
        bpm,
        [LibraryKick('Kick 01 A', 9, clean())],
        depth: 0.9,
      );
      final usable = truth.where((o) => o > 0.05 * _sr).length;
      expect(r.replaced, greaterThanOrEqualTo(usable - 2));
      expect(r.kickName, 'Kick 01 A');
      // Each new kick starts where its own hit's swell begins (a quarter of
      // the way up its 8 ms envelope: 5-7 ms into the 20 ms swell), to the
      // sample on every hit though the hits wander +-3 ms.
      final offsets = <double>[];
      for (final o in r.onsets) {
        final t = truth.reduce((a, b) => (a - o).abs() < (b - o).abs() ? a : b);
        offsets.add((o - t) / _sr * 1000);
      }
      final mid = ([...offsets]..sort())[offsets.length ~/ 2];
      expect(mid, closeTo(5.5, 2));
      for (final ms in offsets) {
        expect(ms, closeTo(mid, 0.25));
      }
      // The new attack is in: the first 10 ms after each start is louder
      // than the mushy hit had it; and nothing changed between the hits.
      double e(Float32List x, int a, int b) {
        var s = 0.0;
        for (var i = a; i < b; i++) {
          s += x[2 * i] * x[2 * i];
        }
        return s;
      }

      final o = r.onsets[10];
      final ten = (0.01 * _sr).round();
      expect(e(drums, o, o + ten), greaterThan(2 * e(before, o, o + ten)));
      expect(drums[2 * (o + beat ~/ 2)], before[2 * (o + beat ~/ 2)]);
    });

    test('a loop with no kicks is left alone', () {
      final drums = _noise(10 * _sr, 1);
      final copy = Float32List.fromList(drums);
      final r = replaceKicks(
        drums,
        Float32List(drums.length),
        _sr,
        const [],
        bpm,
        [LibraryKick('Kick 01 A', 9, clean())],
      );
      expect(r.replaced, 0);
      expect(drums, copy);
    });
  });

  group('stages', () {
    test('the STFT pass resynthesizes its input untouched', () {
      final x = _noise(20000, 11);
      final y = stftPass(x, 2, (k, f, db) {});
      var err = 0.0;
      for (var i = 4096; i < x.length - 4096; i++) {
        err = math.max(err, (y[i] - x[i]).abs());
      }
      expect(err, lessThan(1e-4));
    });

    test('glue holds its gain reduction to the most it may take', () {
      final x = _noise(5 * _sr, 12);
      final peak = x.map((v) => v.abs()).reduce(math.max);
      final gr = glue(x, _sr, maxDb: 1.5);
      expect(gr, inInclusiveRange(0, 1.5));
      final after = x.map((v) => v.abs()).reduce(math.max);
      expect(ampDb(after / peak), greaterThan(-1.6));
    });

    test('a WAV kick is read as stereo floats', () {
      final pcm = ByteData(44 + 8);
      void s(int o, String t) {
        for (var i = 0; i < 4; i++) {
          pcm.setUint8(o + i, t.codeUnitAt(i));
        }
      }

      s(0, 'RIFF');
      pcm.setUint32(4, 44, Endian.little);
      s(8, 'WAVE');
      s(12, 'fmt ');
      pcm.setUint32(16, 16, Endian.little);
      pcm.setUint16(20, 1, Endian.little);
      pcm.setUint16(22, 2, Endian.little);
      pcm.setUint32(24, _sr, Endian.little);
      pcm.setUint32(28, _sr * 4, Endian.little);
      pcm.setUint16(32, 4, Endian.little);
      pcm.setUint16(34, 16, Endian.little);
      s(36, 'data');
      pcm.setUint32(40, 8, Endian.little);
      pcm.setInt16(44, 16384, Endian.little);
      pcm.setInt16(46, -32768, Endian.little);
      pcm.setInt16(48, 0, Endian.little);
      pcm.setInt16(50, 8192, Endian.little);
      final w = readWavStereo(pcm.buffer.asUint8List(), _sr)!;
      expect(w.toList(), [0.5, -1.0, 0.0, 0.25]);
      expect(readWavStereo(pcm.buffer.asUint8List(), 48000), isNull);
    });
  });
}
