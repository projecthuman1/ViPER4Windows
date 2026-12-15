// Cleanify: repairs a song (AI-generated ones above all: off A440, harsh
// and over-bright vocals, hot sibilance, soft smeared kicks, a wide sub,
// generator chirps in the top end, too quiet) by measuring it first and
// fixing only what it measures.
//
// The steps, in order:
// 1. Read the song (48 kHz stereo float).
// 2. Tuning: read over time; if it is clearly off A440 (or drifts), shift
//    the pitch to follow it back (clean_pitch.dart).
// 3. Listen: the vocal guard (clean_vocal.dart) and the spectral
//    measurements (clean_spectral.dart); plan (clean_analysis.dart).
// 4. Clean: the spectral pass (harshness, de-esser, multiband, artifacts,
//    tone, mono sub, top-end extension).
// 5. Sharpen: kicks found, transients restored, kick punch on hard dance
//    with soft kicks (clean_dynamics.dart).
// 6. Master: up to a sensible loudness, true-peak limited to -1 dBTP.
// Studio mode (the stem model downloaded): the song is read at 44.1 kHz
// (the model's rate) and steps 3-5 are Cleanify Studio's instead
// (clean_studio.dart: stems, per-stem repair, remix).
// 7. Save as MP3 320k; a file whose true peak came out over -1 dBTP after
//    encoding is turned down by the difference and saved again.

import 'dart:async';
import 'dart:isolate';
import 'dart:io' show Directory, File, Process;
import 'dart:typed_data';

import '../zaag/zaag_kick_tune.dart' show trimKickHold;
import '../zaag/zaag_render.dart' show keyFromName;
import '../zaag/zaag_service.dart'
    show PidReport, decodeFile, encodeFile, measureTruePeak, friendlyError;
import 'clean_kick.dart' show readWavStereo;
import 'clean_stems.dart';
import 'clean_dsp.dart' show fromDb;
import 'clean_pipeline.dart';

export 'clean_pipeline.dart';
export 'clean_stems.dart' show stemSampleRate;

/// The result of a Cleanify run.
class CleanResult {
  final String input, output;
  final CleanOptions options;
  final CleanReport report;
  final double seconds; // how long it took

  const CleanResult(
    this.input,
    this.output,
    this.options,
    this.report,
    this.seconds,
  );

  Map<String, dynamic> toJson() => {
    'input': input,
    'output': output,
    'options': options.toJson(),
    'report': report.toJson(),
    'seconds': seconds,
  };

  static CleanResult fromJson(Map j) => CleanResult(
    j['input'] as String,
    j['output'] as String,
    CleanOptions.fromJson(j['options']),
    CleanReport.fromJson(j['report'] as Map),
    (j['seconds'] as num).toDouble(),
  );

  /// One line for the log (no paths).
  String get logLine {
    final r = report;
    String f(double v) => v.toStringAsFixed(1);
    return 'cleanify ${options.strength.name}: '
        'tuning ${f(r.tuningCents)}c@${r.tuningStrength.toStringAsFixed(2)}'
        '${r.tuned ? ' shift ${f(r.shiftMin)}..${f(r.shiftMax)}' : ''}, '
        'vocal ${(r.vocalShare * 100).round()}%, '
        'harsh ${f(r.harshVocalDb)}/${f(r.harshOtherDb)} dB, '
        'ess ${f(r.essPeakDb)} dB, tilt ${f(r.tiltDbOct)}->${r.tiltFix.toStringAsFixed(2)}, '
        'mono ${r.monoAmount.toStringAsFixed(2)}, cutoff ${(r.cutoffHz / 1000).toStringAsFixed(1)}k'
        '${r.extended ? ' extended' : ''}, birdie ${r.debirdie.toStringAsFixed(2)}, '
        'kicks ${f(r.kickAttackMs)}ms/${f(r.kickCrestDb)}dB ${r.bpm.round()}bpm'
        '${r.hardDance ? ' hard' : ''}, sharpen ${r.sharpenLow.toStringAsFixed(2)}/'
        '${r.sharpenHigh.toStringAsFixed(2)} punch ${r.kickPunch.toStringAsFixed(2)}, '
        'level ${f(r.lufsIn)} LUFS ${r.gainDb >= 0 ? '+' : ''}${f(r.gainDb)} dB, '
        'limit ${f(r.limitDb)} dB, ${seconds.toStringAsFixed(1)} s'
        '${r.studio ? ', studio (stems ${r.separateSec.toStringAsFixed(1)} s) ${r.studioLog.map((k, v) => MapEntry(k, v.toStringAsFixed(1)))}' : ''}';
  }
}

/// What Studio mode runs on: the stem helper (v4w-stems.exe), the model
/// and the kick library's folder.
class StudioFiles {
  final String stemsExe, model, kicksDir;

  /// Threads for the model (null: the helper's choice, the physical
  /// cores).
  final int? threads;
  const StudioFiles(this.stemsExe, this.model, this.kicksDir, {this.threads});

  bool get ready => File(stemsExe).existsSync() && File(model).existsSync();

  Map<String, Object?> toJson() => {
    'stemsExe': stemsExe,
    'model': model,
    'kicksDir': kicksDir,
    'threads': threads,
  };

  static StudioFiles? fromJson(Object? j) => j is Map
      ? StudioFiles(
          j['stemsExe'] as String,
          j['model'] as String,
          j['kicksDir'] as String,
          threads: j['threads'] as int?,
        )
      : null;
}

/// The song split by the model in its helper process (killed when the
/// job is cancelled: [onPid] hears of it).
Future<List<Float32List>> _separate(
  Float32List song,
  StudioFiles f,
  void Function(double) progress,
  Future<void> Function()? checkpoint,
  PidReport? onPid,
) async {
  final model = await HelperStemModel.start(
    f.stemsExe,
    f.model,
    threads: f.threads,
    onPid: onPid,
  );
  var ok = false;
  try {
    final stems = await separateStems(
      song,
      model,
      progress: progress,
      checkpoint: checkpoint,
    );
    ok = true;
    return stems;
  } on StemModelError {
    rethrow;
  } catch (e) {
    // The helper died under the job (or the job was cancelled).
    final why = model.errors;
    if (why.isNotEmpty && e is! CleanCancelled) {
      throw StemModelError('Stem model: ${why.split('\n').last}');
    }
    rethrow;
  } finally {
    if (ok) {
      await model.close();
    } else {
      model.kill();
    }
  }
}

/// The kicks in [dir] (the app's kick library) at [sr]: WAV files read
/// directly, others through ffmpeg; without a long DC hold at the end
/// (as Zaagify loads them).
Future<List<LibraryKick>> loadKickLibrary(
  String dir,
  String ffmpeg,
  int sr,
  PidReport? onPid,
) async {
  final out = <LibraryKick>[];
  final d = Directory(dir);
  if (!d.existsSync()) return out;
  final files = d.listSync().whereType<File>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final f in files) {
    final file = f.path.split(RegExp(r'[\\/]')).last;
    final dot = file.lastIndexOf('.');
    if (dot <= 0) continue;
    final ext = file.substring(dot + 1).toLowerCase();
    if (!['wav', 'flac', 'mp3', 'ogg', 'aif', 'aiff'].contains(ext)) continue;
    final name = file.substring(0, dot);
    try {
      final raw =
          (ext == 'wav' ? readWavStereo(f.readAsBytesSync(), sr) : null) ??
          await decodeFile(ffmpeg, f.path, sr: sr, channels: 2, onPid: onPid);
      if (raw.length < 2 * (0.05 * sr).round()) continue;
      out.add(LibraryKick(name, keyFromName(name), trimKickHold(raw, sr)));
    } on CleanCancelled {
      rethrow;
    } catch (_) {
      // an unreadable file: skipped
    }
  }
  return out;
}

/// Cleans [input] into `[output].part.mp3` (the caller puts it in place).
Future<CleanResult> runCleanify({
  required String ffmpeg,
  required String input,
  required String output,
  required CleanOptions options,
  CleanProgress? progress,
  PidReport? onPid,
  Future<void> Function()? checkpoint,
  StudioFiles? studio,
  void Function(String line)? log,
}) async {
  final clock = Stopwatch()..start();
  // Studio mode only with its files there (else the fast mode).
  final useStudio = options.studio && studio != null && studio.ready;
  final sr = useStudio ? stemSampleRate : cleanSampleRate;
  progress?.call('Reading the song', 0.02);
  final x = await decodeFile(ffmpeg, input, sr: sr, channels: 2, onPid: onPid);
  if (x.length < 2 * sr * 5) {
    throw StateError('The song is too short (needs at least 5 seconds).');
  }
  final ({Float32List audio, CleanReport report}) done;
  if (useStudio) {
    done = await studioAudio(
      x,
      sr,
      options,
      (song, prog) => _separate(song, studio, prog, checkpoint, onPid),
      kickLibrary: () => loadKickLibrary(studio.kicksDir, ffmpeg, sr, onPid),
      progress: progress,
      checkpoint: checkpoint,
      log: log,
    );
  } else {
    done = await cleanAudio(
      x,
      sr,
      options.copyWith(studio: false),
      progress: progress,
      checkpoint: checkpoint,
    );
    if (options.studio) {
      done.report.notes.insert(
        0,
        'Fast mode: Studio needs its stem model (not downloaded)',
      );
    }
  }
  progress?.call('Saving', 0.92);
  await checkpoint?.call();
  final part = '$output.part.mp3';
  final name = output.split(RegExp(r'[\\/]')).last;
  final title = name.toLowerCase().endsWith('.mp3')
      ? name.substring(0, name.length - 4)
      : name;
  Future<void> save(Float32List a) => encodeFile(
    ffmpeg,
    a,
    sr,
    part,
    title: title,
    metadataFrom: input,
    onPid: onPid,
  );
  await save(done.audio);
  // MP3 encoding can raise the true peak a little: check, and if it went
  // over, turn the whole song down by the difference and save it again.
  final tp = await measureTruePeak(ffmpeg, part, onPid: onPid);
  if (tp != null && tp > cleanCeilingDb) {
    final g = fromDb(cleanCeilingDb - 0.05 - tp);
    final a = done.audio;
    for (var i = 0; i < a.length; i++) {
      a[i] *= g;
    }
    await save(a);
  }
  progress?.call('Done', 1);
  return CleanResult(
    input,
    output,
    options.copyWith(studio: useStudio),
    done.report,
    clock.elapsedMilliseconds / 1000,
  );
}

/// A failed job: [message] for the user, [details] for the log.
class CleanJobError implements Exception {
  final String message, details;
  const CleanJobError(this.message, [this.details = '']);
  @override
  String toString() => details.isEmpty ? message : details;
}

/// [runCleanify] in a background isolate (the page stays responsive).
/// Progress comes back on [progress] as [step, fraction]; [onControl] gets
/// a port to send 'cancel' to (the job stops its ffmpeg processes and ends
/// at its next step); [onStart] the isolate (to kill it if it does not
/// stop); [onPid] the ffmpeg processes it runs.
Future<CleanResult> runCleanifyInBackground({
  required String ffmpeg,
  required String input,
  required String output,
  required CleanOptions options,
  required SendPort progress,
  void Function(Isolate job)? onStart,
  void Function(SendPort control)? onControl,
  PidReport? onPid,
  StudioFiles? studio,
  void Function(String line)? onLog,
}) async {
  final port = ReceivePort();
  final done = Completer<CleanResult>();
  port.listen((m) {
    if (done.isCompleted) return;
    if (m == null) {
      done.completeError(
        const CleanJobError('The job stopped before it was done.', 'exited'),
      );
    } else if (m is List && m.isNotEmpty) {
      switch (m[0]) {
        case 'step':
          progress.send([m[1], m[2]]);
        case 'pid':
          onPid?.call(m[1] as int, m[2] as bool);
        case 'log':
          onLog?.call(m[1] as String);
        case 'control':
          onControl?.call(m[1] as SendPort);
        case 'done':
          done.complete(CleanResult.fromJson(m[1] as Map));
        case 'error':
          done.completeError(CleanJobError(m[1] as String, m[2] as String));
        default:
          done.completeError(
            CleanJobError(friendlyError('${m[0]}'), '${m[0]}'),
          );
      }
    }
  });
  try {
    final job = await Isolate.spawn(
      _cleanJob,
      [
        port.sendPort,
        {
          'ffmpeg': ffmpeg,
          'input': input,
          'output': output,
          'options': options.toJson(),
          'studio': studio?.toJson(),
        },
      ],
      onExit: port.sendPort,
      onError: port.sendPort,
    );
    onStart?.call(job);
    return await done.future;
  } finally {
    port.close();
  }
}

Future<void> _cleanJob(List<Object?> message) async {
  final send = message[0] as SendPort;
  final a = message[1] as Map;
  var stop = false;
  final live = <int>{};
  void kill(int pid) {
    try {
      Process.killPid(pid);
    } catch (_) {
      // already gone
    }
  }

  final control = ReceivePort();
  control.listen((_) {
    stop = true;
    live.forEach(kill);
  });
  send.send(['control', control.sendPort]);
  final CleanResult r;
  try {
    r = await runCleanify(
      ffmpeg: a['ffmpeg'] as String,
      input: a['input'] as String,
      output: a['output'] as String,
      options: CleanOptions.fromJson(a['options']),
      studio: StudioFiles.fromJson(a['studio']),
      log: (l) => send.send(['log', l]),
      progress: (s, f) => send.send(['step', s, f]),
      checkpoint: () async {
        // Lets a cancel that is waiting in the port come in.
        await Future<void>.delayed(Duration.zero);
        if (stop) throw const CleanCancelled();
      },
      onPid: (pid, running) {
        if (running) {
          live.add(pid);
        } else {
          live.remove(pid);
        }
        if (stop) {
          if (running) kill(pid);
          live.remove(pid);
          throw const CleanCancelled();
        }
        send.send(['pid', pid, running]);
      },
    );
  } catch (e) {
    control.close();
    Isolate.exit(send, [
      'error',
      e is CleanCancelled ? 'Cancelled' : friendlyError(e),
      '$e',
    ]);
  }
  control.close();
  Isolate.exit(send, ['done', r.toJson()]);
}
