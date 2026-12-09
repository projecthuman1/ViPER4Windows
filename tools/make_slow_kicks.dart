// Makes the "Slow Kick NN <note>.wav" files in kicks/ from the regular
// kicks: same kick, same pitch, but the tail is made longer (1.4 s) for the
// long gaps of slowtempo / zaagahton / downtempo (90-130 BPM).
//
//   dart run tools/make_slow_kicks.dart [kicks folder]
//
// The tail is extended by repeating a stretch of whole cycles of its
// sustained part, crossfaded on cycle boundaries, so the pitch and the
// distortion character stay exactly as produced. (Slowing kicks down
// instead drops their ~44 Hz tails to 20-30 Hz, where they only rattle.)

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const sr = 44100;
const targetSec = 1.4;

// Regular kicks with steady, clearly pitched tails, across notes.
const sources = [
  'Kick 45 F',
  'Kick 59 G',
  'Kick 29 G#',
  'Kick 25 D#',
  'Kick 63 A#',
  'Kick 60 F#',
  'Kick 61 E',
  'Kick 34 F',
  'Kick 20 G#',
  'Kick 14 G',
  'Kick 42 F#',
  'Kick 58 D#',
  'Kick 62 G#',
  'Kick 31 F',
];

(Float64List, Float64List) readWav(String path) {
  final b = File(path).readAsBytesSync();
  final d = ByteData.sublistView(b);
  var o = 12, data = 0, len = 0, ch = 2;
  while (o < b.length - 8) {
    final id = String.fromCharCodes(b.sublist(o, o + 4));
    final sz = d.getUint32(o + 4, Endian.little);
    if (id == 'fmt ') ch = d.getUint16(o + 10, Endian.little);
    if (id == 'data') {
      data = o + 8;
      len = sz;
      break;
    }
    o += 8 + sz + (sz & 1);
  }
  final n = len ~/ (2 * ch);
  final l = Float64List(n), r = Float64List(n);
  for (var i = 0; i < n; i++) {
    l[i] = d.getInt16(data + i * 2 * ch, Endian.little) / 32768;
    r[i] = ch == 2
        ? d.getInt16(data + i * 2 * ch + 2, Endian.little) / 32768
        : l[i];
  }
  return (l, r);
}

void writeWav(String path, Float64List l, Float64List r) {
  final n = l.length;
  final d = ByteData(44 + n * 4);
  void str(int o, String s) {
    for (var i = 0; i < s.length; i++) {
      d.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  str(0, 'RIFF');
  d.setUint32(4, 36 + n * 4, Endian.little);
  str(8, 'WAVE');
  str(12, 'fmt ');
  d.setUint32(16, 16, Endian.little);
  d.setUint16(20, 1, Endian.little);
  d.setUint16(22, 2, Endian.little);
  d.setUint32(24, sr, Endian.little);
  d.setUint32(28, sr * 4, Endian.little);
  d.setUint16(32, 4, Endian.little);
  d.setUint16(34, 16, Endian.little);
  str(36, 'data');
  d.setUint32(40, n * 4, Endian.little);
  for (var i = 0; i < n; i++) {
    d.setInt16(44 + i * 4, (l[i].clamp(-1.0, 1.0) * 32767).round(),
        Endian.little);
    d.setInt16(44 + i * 4 + 2, (r[i].clamp(-1.0, 1.0) * 32767).round(),
        Endian.little);
  }
  File(path).writeAsBytesSync(d.buffer.asUint8List());
}

/// Tail period in samples (autocorrelation, 30-120 Hz).
int period(Float64List l, Float64List r, int from, int to) {
  var best = -1.0, bl = 0;
  final c = <int, double>{};
  for (var lag = sr ~/ 120; lag <= sr ~/ 30; lag++) {
    var s = 0.0, e1 = 0.0, e2 = 0.0;
    for (var i = from; i < to - lag; i++) {
      final a = l[i] + r[i], b = l[i + lag] + r[i + lag];
      s += a * b;
      e1 += a * a;
      e2 += b * b;
    }
    c[lag] = s / math.sqrt(e1 * e2 + 1e-12);
    if (c[lag]! > best) {
      best = c[lag]!;
      bl = lag;
    }
  }
  return bl;
}

void main(List<String> args) {
  final dir = args.isNotEmpty ? args.first : 'kicks';
  final out = args.length > 1 ? args[1] : dir;
  for (var k = 0; k < sources.length; k++) {
    final src = sources[k];
    final (l, r) = readWav('$dir/$src.wav');
    final n = l.length;
    // The sustained stretch: the last 0.25 s before the original fade-out.
    final segEnd = n - (0.22 * sr).round();
    final p = period(l, r, (0.3 * sr).round(), segEnd);
    final m = math.max(2, ((0.25 * sr) / p).round());
    final segLen = m * p;
    final segStart = segEnd - segLen;
    final total = (targetSec * sr).round();
    final yl = Float64List(total), yr = Float64List(total);
    // Original up to segEnd, fading out over its last cycle.
    for (var i = 0; i < segEnd && i < total; i++) {
      final g = i < segEnd - p ? 1.0 : (segEnd - i) / p;
      yl[i] = l[i] * g;
      yr[i] = r[i] * g;
    }
    // Copies of the stretch, each overlapping the previous by one cycle.
    for (var pos = segEnd - p; pos < total; pos += segLen - p) {
      for (var j = 0; j < segLen && pos + j < total; j++) {
        final g = j < p
            ? j / p
            : j >= segLen - p
                ? (segLen - j) / p
                : 1.0;
        yl[pos + j] += l[segStart + j] * g;
        yr[pos + j] += r[segStart + j] * g;
      }
    }
    // Gentle decay over the added part (-4 dB), then a 0.3 s fade-out.
    for (var i = segEnd; i < total; i++) {
      final u = (i - segEnd) / (total - segEnd);
      var g = math.pow(10, -4 * u / 20).toDouble();
      final left = (total - i) / sr;
      if (left < 0.3) g *= math.pow(left / 0.3, 2).toDouble();
      yl[i] *= g;
      yr[i] *= g;
    }
    final note = src.split(' ').last;
    final name = 'Slow Kick ${(k + 1).toString().padLeft(2, '0')} $note';
    writeWav('$out/$name.wav', yl, yr);
    stdout.writeln('$name <- $src (tail ${(sr / p).toStringAsFixed(1)} Hz, '
        'loop $m cycles)');
  }
}
