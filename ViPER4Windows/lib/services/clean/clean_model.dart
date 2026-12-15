// Cleanify Studio's stem model: where it is kept, and its download.
//
// The model (Demucs htdemucs, exported to ONNX with fp16 weights by a third
// party) is not shipped with the app: it is downloaded once, when the user
// agrees, from Hugging Face, checked against its known size and SHA-256,
// and from then on used offline. It lives in the app's local data folder
// (%LOCALAPPDATA%\ViPER4Windows\models), never next to the app.

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// The model file this version of Cleanify Studio uses.
class StemModelInfo {
  final String fileName, url, sha256;
  final int size;
  const StemModelInfo({
    required this.fileName,
    required this.url,
    required this.sha256,
    required this.size,
  });
}

/// htdemucs (4 stems: drums, bass, other, vocals), opset 17, fp16 weights.
const htdemucsModel = StemModelInfo(
  fileName: 'htdemucs_fp16weights.onnx',
  url:
      'https://huggingface.co/StemSplitio/htdemucs-onnx/resolve/main/'
      'htdemucs_fp16weights.onnx',
  sha256: 'd05c269d0178d2a72ad484b10b11dd370193fc923201c3b27a99f848745db70a',
  size: 165612636,
);

/// The download did not finish (the reason is for the user; nothing is
/// left behind).
class StemDownloadError implements Exception {
  final String message;
  const StemDownloadError(this.message);
  @override
  String toString() => message;
}

/// The download was cancelled (nothing is left behind).
class StemDownloadCancelled implements Exception {
  const StemDownloadCancelled();
  @override
  String toString() => 'Cancelled';
}

/// Where the model is kept, and getting it there.
class StemModelStore {
  /// The folder (tests use a temp folder).
  final String dir;
  final StemModelInfo info;

  StemModelStore({String? dir, this.info = htdemucsModel})
    : dir = dir ?? defaultDir;

  /// %LOCALAPPDATA%\ViPER4Windows\models.
  static String get defaultDir =>
      '${Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path}'
      r'\ViPER4Windows\models';

  String get path => '$dir${Platform.pathSeparator}${info.fileName}';
  String get _part => '$path.part';

  /// The model is there, whole (its size is checked here, its hash when
  /// it was downloaded).
  bool get present {
    try {
      final f = File(path);
      return f.existsSync() && f.lengthSync() == info.size;
    } catch (_) {
      return false;
    }
  }

  /// Megabytes, for the dialog.
  int get sizeMb => (info.size / 1e6).round();

  /// Deletes the model (and any unfinished download).
  void remove() {
    for (final p in [path, _part]) {
      try {
        final f = File(p);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {
        // in use or gone
      }
    }
  }

  bool _stop = false;
  HttpClient? _client;

  /// Stops a running [download] (it throws [StemDownloadCancelled]).
  void cancel() {
    _stop = true;
    _client?.close(force: true);
  }

  /// Downloads the model from [url] (default: its home), reporting the
  /// share done (0..1). Checks its size and SHA-256 before it is put in
  /// place; anything else (a cancel, a broken connection, a wrong file)
  /// deletes what was written.
  Future<void> download({
    String? url,
    void Function(double done)? progress,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    _stop = false;
    final client = _client = HttpClient()
      ..connectionTimeout = timeout
      ..userAgent = 'ViPER4Windows';
    final part = File(_part);
    IOSink? sink;
    try {
      Directory(dir).createSync(recursive: true);
      final req = await client.getUrl(Uri.parse(url ?? info.url));
      final res = await req.close().timeout(timeout);
      if (res.statusCode != HttpStatus.ok) {
        await res.drain<void>().catchError((_) {});
        throw StemDownloadError(
          'The download failed (the server answered ${res.statusCode}).',
        );
      }
      final len = res.contentLength;
      if (len >= 0 && len != info.size) {
        await res.drain<void>().catchError((_) {});
        throw const StemDownloadError(
          'The download is not the expected file (wrong size).',
        );
      }
      sink = part.openWrite();
      final hashOut = _DigestSink();
      final hasher = sha256.startChunkedConversion(hashOut);
      var got = 0;
      await for (final chunk in res.timeout(timeout)) {
        if (_stop) throw const StemDownloadCancelled();
        got += chunk.length;
        if (got > info.size) {
          throw const StemDownloadError(
            'The download is not the expected file (too big).',
          );
        }
        hasher.add(chunk);
        sink.add(chunk);
        progress?.call(got / info.size);
      }
      if (_stop) throw const StemDownloadCancelled();
      hasher.close();
      await sink.flush();
      await sink.close();
      sink = null;
      if (got != info.size) {
        throw const StemDownloadError(
          'The download broke off before the end. Please try again.',
        );
      }
      if (hashOut.value.toString() != info.sha256) {
        throw const StemDownloadError(
          'The downloaded file failed its check (SHA-256) and was deleted.',
        );
      }
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
      part.renameSync(path);
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {
        // closing a broken file
      }
      _deletePart();
      if (_stop) throw const StemDownloadCancelled();
      if (e is StemDownloadError || e is StemDownloadCancelled) rethrow;
      if (e is TimeoutException) {
        throw const StemDownloadError(
          'The download stalled (no data for 30 s). Please try again.',
        );
      }
      if (e is SocketException ||
          e is HttpException ||
          e is HandshakeException) {
        throw const StemDownloadError(
          'The download failed: no connection to Hugging Face.',
        );
      }
      throw StemDownloadError('The download failed (${e.runtimeType}).');
    } finally {
      client.close(force: true);
      _client = null;
    }
  }

  void _deletePart() {
    for (var i = 0; i < 20; i++) {
      try {
        final f = File(_part);
        if (f.existsSync()) f.deleteSync();
        return;
      } catch (_) {
        sleep(const Duration(milliseconds: 50));
      }
    }
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
