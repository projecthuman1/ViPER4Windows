// Cleanify Studio's stem separation: a song split into drums, bass, other
// (synths, pads, guitars) and vocals by Demucs (htdemucs, Meta, MIT), run
// as an ONNX model by the v4w-stems.exe helper (ONNX Runtime, on the CPU).
//
// As Demucs itself does it:
// - the song is normalised by its mono mix's mean and standard deviation
//   (and the stems scaled back after);
// - it is cut in segments of the model's length (7.8 s at 44.1 kHz) that
//   overlap by a quarter, each weighted by a triangle (a linear cross-fade
//   between neighbours) and the weights divided out again;
// - the last, shorter segment is fed with the song around it (centred in
//   the model's window, zeros past the ends) and its middle kept.
// A model that gives its input back as one stem (tests: an "identity"
// separator) reconstructs the song exactly.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// The model's rate (and so Cleanify Studio's).
const stemSampleRate = 44100;

/// Demucs' stems, in its order.
enum Stem { drums, bass, other, vocals }

/// Runs the model on one segment at a time.
abstract class StemModel {
  /// Samples per segment, channels (2) and stems (4).
  int get segment;
  int get channels;
  int get sources;

  /// [planar] (channels x segment, normalised) to its stems (sources x
  /// channels x segment).
  Future<Float32List> run(Float32List planar);

  Future<void> close();
}

/// The helper failed (its message, without paths).
class StemModelError implements Exception {
  final String message;
  const StemModelError(this.message);
  @override
  String toString() => message;
}

/// Reads exact byte counts from a process's stdout.
class _Reader {
  final _chunks = <Uint8List>[];
  var _have = 0;
  var _done = false;
  Completer<void>? _wake;
  late final StreamSubscription<List<int>> _sub;

  _Reader(Stream<List<int>> s) {
    _sub = s.listen(
      (d) {
        _chunks.add(d is Uint8List ? d : Uint8List.fromList(d));
        _have += d.length;
        _wake?.complete();
        _wake = null;
      },
      onDone: () {
        _done = true;
        _wake?.complete();
        _wake = null;
      },
    );
  }

  Future<void> _wait() {
    final c = _wake = Completer<void>();
    return c.future;
  }

  /// One text line (without its end), or null at the end.
  Future<String?> line() async {
    while (true) {
      var seen = 0;
      for (final c in _chunks) {
        final i = c.indexOf(10);
        if (i >= 0) {
          final bytes = await take(seen + i + 1);
          return utf8.decode(bytes!.sublist(0, bytes.length - 1)).trim();
        }
        seen += c.length;
      }
      if (_done) return null;
      await _wait();
    }
  }

  /// Exactly [n] bytes, or null when the stream ends first.
  Future<Uint8List?> take(int n) async {
    while (_have < n) {
      if (_done) return null;
      await _wait();
    }
    final out = Uint8List(n);
    var o = 0;
    while (o < n) {
      final c = _chunks.first;
      final k = math.min(c.length, n - o);
      out.setRange(o, o + k, c);
      o += k;
      if (k == c.length) {
        _chunks.removeAt(0);
      } else {
        _chunks[0] = Uint8List.sublistView(c, k);
      }
    }
    _have -= n;
    return out;
  }

  Future<void> cancel() => _sub.cancel();
}

/// The model in a v4w-stems.exe process ("serve" mode, see
/// windows/runner/v4w_stems.cpp).
class HelperStemModel implements StemModel {
  final Process _p;
  final _Reader _out;
  final StringBuffer _err;
  @override
  final int segment, channels, sources;

  /// Threads the helper runs the model on.
  final int threads;

  HelperStemModel._(
    this._p,
    this._out,
    this._err,
    this.segment,
    this.channels,
    this.sources,
    this.threads,
  );

  /// The helper's last error lines (no paths: it never prints any).
  String get errors => _err.toString().trim();

  /// The process (to kill it).
  int get pid => _p.pid;

  /// Starts [exe] on [model]; [threads] null: the helper's default (all
  /// physical cores). [onPid] hears of the process (to kill it on
  /// cancel).
  static Future<HelperStemModel> start(
    String exe,
    String model, {
    int? threads,
    void Function(int pid, bool running)? onPid,
  }) async {
    if (!File(exe).existsSync()) {
      throw const StemModelError(
        'The stem helper is missing (reinstall ViPER4Windows).',
      );
    }
    final p = await Process.start(exe, [
      'serve',
      model,
      if (threads != null) '$threads',
    ]);
    onPid?.call(p.pid, true);
    unawaited(
      p.exitCode.then((_) {
        try {
          onPid?.call(p.pid, false);
        } catch (_) {
          // a cancelled job's report
        }
      }),
    );
    final out = _Reader(p.stdout);
    final err = StringBuffer();
    p.stderr
        .transform(utf8.decoder)
        .listen((s) => err.write(s), onError: (_) {});
    final ready = await out.line();
    final f = ready?.split(' ') ?? const [];
    if (f.length < 5 || f[0] != 'ready') {
      await p.exitCode.timeout(const Duration(seconds: 2), onTimeout: () => -1);
      final why = err.toString().trim().replaceFirst('v4w-stems: ', '');
      throw StemModelError(
        why.isEmpty ? 'The stem model could not start.' : 'Stem model: $why',
      );
    }
    final m = HelperStemModel._(
      p,
      out,
      err,
      int.parse(f[1]),
      int.parse(f[2]),
      int.parse(f[3]),
      int.parse(f[4]),
    );
    return m;
  }

  @override
  Future<Float32List> run(Float32List planar) async {
    if (planar.length != channels * segment) {
      throw ArgumentError('a segment is ${channels * segment} samples');
    }
    _p.stdin.add(
      planar.buffer.asUint8List(planar.offsetInBytes, planar.lengthInBytes),
    );
    await _p.stdin.flush();
    final bytes = await _out.take(4 * sources * channels * segment);
    if (bytes == null) {
      throw const StemModelError('The stem model stopped (out of memory?).');
    }
    return bytes.buffer.asFloat32List();
  }

  /// Ends the helper; returns its peak memory (MB) when it says.
  @override
  Future<void> close() async {
    try {
      await _p.stdin.close();
    } catch (_) {
      // gone already
    }
    await _p.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _p.kill();
        return -1;
      },
    );
    await _out.cancel();
  }

  void kill() => _p.kill();
}

/// The weight of each sample in a segment of [n]: a triangle from 1/half
/// up to 1 and back (Demucs' linear transition).
Float32List segmentWeights(int n) {
  final w = Float32List(n);
  final half = n ~/ 2;
  for (var i = 0; i < n; i++) {
    w[i] = (i < half ? i + 1 : n - i) / half;
  }
  return w;
}

/// [stereo] (interleaved, at the model's rate) split into the model's
/// stems: one interleaved stereo array per stem, as long as the input.
/// [overlap]: the share each segment shares with the next. [progress]
/// hears the share done (0..1) after each segment; [checkpoint] is awaited
/// between segments (it throws to stop).
Future<List<Float32List>> separateStems(
  Float32List stereo,
  StemModel model, {
  double overlap = 0.25,
  void Function(double done)? progress,
  Future<void> Function()? checkpoint,
}) async {
  final len = stereo.length ~/ 2;
  final seg = model.segment, ch = model.channels, src = model.sources;
  if (ch != 2) throw const StemModelError('The stem model is not stereo.');
  // Normalise as Demucs does: by the mono mix's mean and spread.
  var sum = 0.0;
  for (var i = 0; i < len; i++) {
    sum += 0.5 * (stereo[2 * i] + stereo[2 * i + 1]);
  }
  final mean = len == 0 ? 0.0 : sum / len;
  var sq = 0.0;
  for (var i = 0; i < len; i++) {
    final d = 0.5 * (stereo[2 * i] + stereo[2 * i + 1]) - mean;
    sq += d * d;
  }
  final std = len < 2 ? 1.0 : math.sqrt(sq / (len - 1));
  final scale = std > 1e-8 ? std : 1.0;
  final acc = [for (var s = 0; s < src; s++) Float64List(2 * len)];
  final wsum = Float64List(len);
  final weight = segmentWeights(seg);
  final stride = math.max(1, ((1 - overlap) * seg).floor());
  final offsets = [for (var o = 0; o < len; o += stride) o];
  final input = Float32List(ch * seg);
  for (var k = 0; k < offsets.length; k++) {
    await checkpoint?.call();
    final off = offsets[k];
    final n = math.min(seg, len - off); // this chunk's own length
    // A short chunk sits centred in the model's window, with the song
    // around it (zeros past the ends).
    final start = off - (seg - n) ~/ 2;
    for (var i = 0; i < seg; i++) {
      final p = start + i;
      final inside = p >= 0 && p < len;
      input[i] = inside ? (stereo[2 * p] - mean) / scale : 0;
      input[seg + i] = inside ? (stereo[2 * p + 1] - mean) / scale : 0;
    }
    final out = await model.run(input);
    final from = off - start; // where the chunk starts in the window
    for (var i = 0; i < n; i++) {
      final w = weight[i];
      final t = off + i;
      wsum[t] += w;
      for (var s = 0; s < src; s++) {
        final o = s * ch * seg;
        acc[s][2 * t] += w * out[o + from + i];
        acc[s][2 * t + 1] += w * out[o + seg + from + i];
      }
    }
    progress?.call((k + 1) / offsets.length);
  }
  // Each stem gets the mean back as a share of it: Demucs adds it to
  // every source; split evenly, they still sum to the input.
  final res = <Float32List>[];
  for (var s = 0; s < src; s++) {
    final a = acc[s];
    final o = Float32List(2 * len);
    for (var t = 0; t < len; t++) {
      final w = wsum[t] > 0 ? wsum[t] : 1;
      o[2 * t] = a[2 * t] / w * scale + mean / src;
      o[2 * t + 1] = a[2 * t + 1] / w * scale + mean / src;
    }
    res.add(o);
  }
  return res;
}
