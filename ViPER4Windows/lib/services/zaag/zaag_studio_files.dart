// The user's own sound files on the timeline of the Studio: read, and brought to
// a level that fits over a song.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/soundboard/sound_files.dart'
    show isPlainSoundFileName;

import 'zaag_service.dart' show decodeFile;
import 'zaag_studio.dart';

/// The longest a sound may be, seconds.
const kStudioFileMax = 60;

/// The files [e] plays from [dir], stereo at [sr]. One that is gone or can't be
/// read is left out: the rest still plays.
Future<Map<String, Float32List>> loadStudioFiles(
  String ffmpeg,
  StudioEdits e,
  String? dir,
  int sr,
) async {
  final out = <String, Float32List>{};
  if (dir == null) return out;
  for (final name in e.files) {
    if (!isPlainSoundFileName(name)) continue;
    final f = File('$dir\\$name');
    if (!f.existsSync()) continue;
    try {
      final x = await decodeFile(ffmpeg, f.path, sr: sr, channels: 2);
      out[name] = evenSound(x, sr);
    } catch (_) {}
  }
  return out;
}

/// [x] without the silence before it, as loud as the sounds of the app.
Float32List evenSound(Float32List x, int sr) {
  var peak = 0.0;
  for (final v in x) {
    peak = math.max(peak, v.abs());
  }
  if (peak < 1e-4) return Float32List(0);
  var first = 0;
  while (x[first].abs() < .02 * peak) {
    first++;
  }
  first = math.max(0, first ~/ 2 - (.003 * sr).round());
  final n = math.min(x.length ~/ 2 - first, kStudioFileMax * sr);
  final g = .55 / peak;
  final y = Float32List(2 * n);
  for (var i = 0; i < y.length; i++) {
    y[i] = x[2 * first + i] * g;
  }
  return y;
}
