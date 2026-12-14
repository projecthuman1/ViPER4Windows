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
// 7. Save as MP3 320k; a file whose true peak came out over -1 dBTP after
//    encoding is turned down by the difference and saved again.

import 'dart:async';
import 'dart:isolate';
import 'dart:io' show Process;
import 'dart:typed_data';

import '../zaag/zaag_service.dart'
    show PidReport, decodeFile, encodeFile, measureTruePeak, friendlyError;
import 'clean_dsp.dart' show fromDb;
import 'clean_pipeline.dart';

export 'clean_pipeline.dart';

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
        'limit ${f(r.limitDb)} dB, ${seconds.toStringAsFixed(1)} s';
  }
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
}) async {
  final clock = Stopwatch()..start();
  progress?.call('Reading the song', 0.02);
  final x = await decodeFile(
    ffmpeg,
    input,
    sr: cleanSampleRate,
    channels: 2,
    onPid: onPid,
  );
  if (x.length < 2 * cleanSampleRate * 5) {
    throw StateError('The song is too short (needs at least 5 seconds).');
  }
  final done = await cleanAudio(
    x,
    cleanSampleRate,
    options,
    progress: progress,
    checkpoint: checkpoint,
  );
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
    cleanSampleRate,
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
    options,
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
