// The mixer in the render, and the singing taken out of a song for it (see
// zaag_track_mix.dart and zaag_voice_stem.dart).

part of 'zaag_service.dart';

/// The voice of a song was placed in its edit: all that was asked for.
class _VoiceDone implements Exception {
  const _VoiceDone();
}

/// Saves the voice [x] at [path] (whole or not at all).
Future<void> saveVoice(
  String ffmpeg,
  Float32List x,
  String path, {
  PidReport? onPid,
}) async {
  final quiet = Float32List(x.length);
  for (var i = 0; i < x.length; i++) {
    quiet[i] = x[i] * kStemSavedAt;
  }
  File(path).parent.createSync(recursive: true);
  final part = '$path.part.flac';
  await encodeFile(
    ffmpeg,
    quiet,
    zaagSampleRate,
    part,
    onPid: onPid,
    bits16: true,
  );
  final old = File(path);
  if (old.existsSync()) old.deleteSync();
  File(part).renameSync(path);
}

/// The voice saved at [path], at its own level.
Future<Float32List> loadVoice(
  String ffmpeg,
  String path, {
  int sr = zaagSampleRate,
  String? filter,
  PidReport? onPid,
}) async {
  final x = await decodeFile(
    ffmpeg,
    path,
    sr: sr,
    channels: 2,
    filter: filter ?? 'anull',
    onPid: onPid,
  );
  for (var i = 0; i < x.length; i++) {
    x[i] /= kStemSavedAt;
  }
  return x;
}

/// Keeps the voice as it sounds in the edit whose live file is [bed], with its
/// loudness for drawing.
Future<void> saveLiveVoice(
  String ffmpeg,
  String bed,
  Float32List voice, {
  PidReport? onPid,
}) async {
  await saveVoice(ffmpeg, voice, liveVoiceFor(bed), onPid: onPid);
  saveVoiceEnvelope(
    liveVoiceEnvelopeFor(bed),
    loudnessDb(
      voice,
      zaagSampleRate,
      voice.length ~/ 2,
      step: ZaagResult.envelopeStep,
    ),
  );
}

/// What goes into the mix with the volumes of [tracks]: the [song] (its [voice]
/// in it, where that plays at a level of its own), the [melody] on top, and
/// the [line] of the singing that the mix brings forward.
({Float32List music, SongVoice? line, MixLevels levels}) turnTracks(
  TrackLevels tracks,
  EditBeats beats,
  int sr, {
  required Float32List song,
  Float32List? voice,
  Float32List? melody,
  SongVoice? line,
  StudioEdits studio = StudioEdits.none,
  double beat = .5,
}) {
  final frames = song.length ~/ 2;
  GainCurve of(MixTrack t) =>
      GainCurve.of((b) => tracks.gainAt(t, b), beats, sr, frames);
  final songAt = of(MixTrack.song), sungAt = of(MixTrack.vocals);
  final tuneAt = of(MixTrack.melody);
  final music = Float32List(song.length);
  void fx(MixTrack t, Float32List x) =>
      playTrack(x, sr, studio, t, beats, beat);
  final own = voice == null ? songAt : sungAt;
  if (studio.touches(MixTrack.song) ||
      studio.touches(MixTrack.vocals) ||
      studio.touches(MixTrack.melody)) {
    // Every track on its own, through its effects.
    void put(MixTrack t, Float32List x, GainCurve level, [Float32List? less]) {
      final y = Float32List(x.length);
      for (var i = 0; i < y.length; i++) {
        y[i] = (less == null ? x[i] : x[i] - less[i]) * level.at(i ~/ 2);
      }
      fx(t, y);
      for (var i = 0; i < y.length; i++) {
        music[i] += y[i];
      }
    }

    put(MixTrack.song, song, songAt, voice);
    if (voice != null) put(MixTrack.vocals, voice, sungAt);
    if (melody != null) put(MixTrack.melody, melody, tuneAt);
    return (
      music: music,
      line: _lineAt(line, own),
      levels: (
        kicks: of(MixTrack.kicks),
        song: songAt,
        kickFx: studio.touches(MixTrack.kicks)
            ? (x) => fx(MixTrack.kicks, x)
            : null,
      ),
    );
  }
  for (var i = 0; i < frames; i++) {
    final g = songAt.at(i);
    final v = voice == null ? 0.0 : sungAt.at(i) - g;
    final m = melody == null ? 0.0 : tuneAt.at(i);
    for (var j = 2 * i; j < 2 * i + 2; j++) {
      var x = song[j] * g;
      if (v != 0) x += voice![j] * v;
      if (m != 0) x += melody![j] * m;
      music[j] = x;
    }
  }
  return (
    music: music,
    line: _lineAt(line, own),
    levels: (
      kicks: of(MixTrack.kicks),
      song: songAt,
      kickFx: studio.touches(MixTrack.kicks)
          ? (x) => fx(MixTrack.kicks, x)
          : null,
    ),
  );
}

/// The [line] of the singing at the level [own].
SongVoice? _lineAt(SongVoice? line, GainCurve own) =>
    line == null || line.isEmpty
    ? line
    : SongVoice(
        Float32List.fromList([
          for (var i = 0; i < line.line.length; i++)
            line.line[i] * own.at(SongVoice.down * i),
        ]),
        line.sung,
      );

/// Takes the voice out of the song at [input] and keeps it at [stem], in the
/// background (see [runZaagifyInBackground], whose [onStart], [onControl] and
/// [onPid] these are).
Future<void> _separateInBackground({
  required String ffmpeg,
  required String input,
  required String stem,
  required String exe,
  required String model,
  required VoiceSeparator separator,
  required void Function(double done) progress,
  void Function(Isolate job)? onStart,
  void Function(SendPort control)? onControl,
  PidReport? onPid,
}) async {
  final port = ReceivePort();
  final done = Completer<void>();
  port.listen((m) {
    if (done.isCompleted) return;
    if (m is List && m.isNotEmpty) {
      switch (m[0]) {
        case 'step':
          progress(m[1] as double);
          return;
        case 'pid':
          onPid?.call(m[1] as int, m[2] as bool);
          return;
        case 'control':
          onControl?.call(m[1] as SendPort);
          return;
        case 'done':
          done.complete();
          return;
      }
      done.completeError(ZaagJobError(friendlyError('${m.last}')));
    } else {
      done.completeError(
        const ZaagJobError('The job stopped before it was done.'),
      );
    }
  });
  try {
    final job = await Isolate.spawn(
      _separateJob,
      (port.sendPort, ffmpeg, input, stem, exe, model, separator),
      onExit: port.sendPort,
      onError: port.sendPort,
    );
    onStart?.call(job);
    await done.future;
  } finally {
    port.close();
  }
}

Future<void> _separateJob(
  (SendPort, String, String, String, String, String, VoiceSeparator) job,
) async {
  final (send, ffmpeg, input, stem, exe, model, separator) = job;
  // (A cancel as in [_zaagJob].)
  var stop = false;
  final live = <int>{};
  final control = ReceivePort();
  control.listen((_) {
    stop = true;
    live.forEach(Process.killPid);
  });
  send.send(['control', control.sendPort]);
  void onPid(int pid, bool running) {
    running ? live.add(pid) : live.remove(pid);
    if (stop) {
      if (running) Process.killPid(pid);
      throw const ZaagJobError('Cancelled');
    }
    send.send(['pid', pid, running]);
  }

  try {
    final song = await decodeFile(
      ffmpeg,
      input,
      sr: zaagSampleRate,
      channels: 2,
      onPid: onPid,
    );
    send.send(['step', 0.03]);
    final voice = await separator(
      song,
      exe: exe,
      model: model,
      progress: (x) => send.send(['step', 0.03 + 0.95 * x]),
      onPid: onPid,
    );
    if (stop) throw const ZaagJobError('Cancelled');
    await saveVoice(ffmpeg, voice, stem, onPid: onPid);
  } catch (e) {
    control.close();
    Isolate.exit(send, ['error', '$e']);
  }
  control.close();
  Isolate.exit(send, ['done']);
}
