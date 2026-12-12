// Zaagify's own copies of its sound FX: a file, a myinstants download or a
// Soundboard sound is copied into the Zaagify SFX folder and checked once,
// so a sound keeps working when the original is moved or deleted.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:viper4windows/services/soundboard/sound_files.dart';
import 'package:viper4windows/services/soundboard/soundboard_models.dart';
import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart';

class ZaagSfxLibrary {
  ZaagSfxLibrary._();

  /// Largest file that is copied in.
  static const maxFileBytes = 50 * 1024 * 1024;

  /// Seconds decoded to check a new sound.
  static const checkSeconds = 2.0;

  /// Tests inject; default decodeFile(ffmpeg,...).
  static Future<Float32List> Function(
    String path, {
    required int sr,
    required int channels,
    String? filter,
  })?
  decodeOverride;

  /// Copies run one at a time, so two imports never pick the same name.
  static Future<void> _copies = Future.value();

  /// Copies [src] into [dir] and checks that it decodes to sound. [name]
  /// (default: the file name) names the sound and its copy. Throws an
  /// [SfxException] when the file can't be used; nothing is left behind
  /// then.
  static Future<SfxSound> importFile(
    File src, {
    required String dir,
    String? name,
    String? sourceUrl,
    String origin = 'File',
    String? ffmpeg,
  }) => _import(
    src,
    dir: dir,
    name: name,
    sourceUrl: sourceUrl,
    origin: origin,
    ffmpeg: ffmpeg,
  );

  /// A copy of the Soundboard sound [s] (its file in [soundsDir]) with its
  /// trims, name and the effect it plays with on the board
  /// ([effectiveFx], copied).
  static Future<SfxSound> fromBoard(
    Sound s, {
    required String dir,
    required String soundsDir,
    required VoiceFxSettings effectiveFx,
    String? ffmpeg,
  }) async {
    if (s.missing || !isPlainSoundFileName(s.file)) {
      throw const SfxException('This Soundboard sound is missing its file.');
    }
    final snd = await _import(
      File('$soundsDir\\${s.file}'),
      dir: dir,
      name: s.name,
      sourceUrl: s.sourceUrl,
      origin: 'Soundboard',
      ffmpeg: ffmpeg,
      trimStart: s.trimStart,
      trimEnd: s.trimEnd,
    );
    return snd
      ..trimStart = s.trimStart
      ..trimEnd = s.trimEnd
      ..fx = (VoiceFxSettings()..load(effectiveFx.toJson()));
  }

  /// Deletes the copy of [removed] unless another sound of [remaining]
  /// uses the same file.
  static void deleteUnused(
    SfxSound removed,
    SfxSettings remaining,
    String dir,
  ) {
    if (!isPlainSoundFileName(removed.file)) return;
    final shared = remaining.sounds.any(
      (o) =>
          !identical(o, removed) &&
          o.id != removed.id &&
          o.file.toLowerCase() == removed.file.toLowerCase(),
    );
    if (shared) return;
    _deleteQuietly(removed.fileIn(dir));
  }

  static Future<SfxSound> _import(
    File src, {
    required String dir,
    String? name,
    String? sourceUrl,
    required String origin,
    String? ffmpeg,
    double trimStart = 0,
    double trimEnd = 0,
  }) async {
    final ext = soundExtension(src.path);
    if (!soundExtensions.contains(ext)) {
      throw const SfxException("This file type isn't a sound Zaagify takes.");
    }
    if (!src.existsSync()) {
      throw const SfxException("The sound file can't be found.");
    }
    final int size;
    try {
      size = src.lengthSync();
    } on FileSystemException {
      throw const SfxException("The sound file can't be read.");
    }
    if (size > maxFileBytes) {
      throw const SfxException('The sound file is too big (over 50 MB).');
    }
    var title = (name ?? '').trim();
    if (title.isEmpty) title = soundStem(src.path).trim();
    if (title.isEmpty) title = 'Sound';
    if (title.length > SfxSound.maxNameLength) {
      title = title.substring(0, SfxSound.maxNameLength);
    }
    final copy = await _copyIn(src, dir, sanitizeSoundFileName(title, ext));
    try {
      final decode =
          decodeOverride ??
          (
            String p, {
            required int sr,
            required int channels,
            String? filter,
          }) => decodeFile(
            ffmpeg ?? bundledFfmpeg,
            p,
            sr: sr,
            channels: channels,
            filter: filter,
          );
      final start = trimStart > 0 ? trimStart : 0.0;
      final end = trimEnd > start
          ? (trimEnd < start + checkSeconds ? trimEnd : start + checkSeconds)
          : start + checkSeconds;
      final pcm = await decode(
        copy.path,
        sr: zaagSampleRate,
        channels: 2,
        filter:
            'atrim=start=${start.toStringAsFixed(3)}:'
            'end=${end.toStringAsFixed(3)},asetpts=N/SR/TB',
      );
      var peak = 0.0;
      for (final v in pcm) {
        final a = v.abs();
        if (a > peak && a.isFinite) peak = a;
      }
      if (peak < 1e-4) throw const FormatException('silent');
    } catch (_) {
      _deleteQuietly(copy);
      throw const SfxException("This file isn't a sound Zaagify can use.");
    }
    return SfxSound(
      id: newSfxId(),
      name: title,
      file: copy.path.split(RegExp(r'[\\/]')).last,
      origin: SfxSound.origins.contains(origin) ? origin : 'File',
      sourceUrl: sourceUrl,
    );
  }

  static Future<File> _copyIn(File src, String dir, String fileName) {
    final done = _copies.then((_) async {
      File? target;
      try {
        final d = Directory(dir)..createSync(recursive: true);
        target = uniqueTarget(d, fileName);
        return await src.copy(target.path);
      } on FileSystemException {
        _deleteQuietly(target);
        throw const SfxException(
          "The file can't be copied into the Zaagify SFX folder.",
        );
      }
    });
    _copies = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  static void _deleteQuietly(File? f) {
    try {
      if (f != null && f.existsSync()) f.deleteSync();
    } on FileSystemException {
      // (In use or gone: nothing to do.)
    }
  }
}
