import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';

const _log = AppLogger('Zaag');
const zaagSampleRate = 44100;

String get _appDir => File(Platform.resolvedExecutable).parent.path;
String get bundledFfmpeg => '$_appDir\\ffmpeg\\ffmpeg.exe';

class ZaagKick {
  final String path;
  final String name; // file name without extension
  final int? keyPc; // from the name
  const ZaagKick(this.path, this.name, this.keyPc);

  bool get looksLikeKick {
    final n = name.toLowerCase();
    return n.contains('kick') || n.contains('zaag');
  }

  String get keyLabel => keyPc == null ? '' : noteNames[keyPc!];
}

class ZaagResult {
  final String output;
  final double songBpm;
  final double kickBpm;
  final double speed;
  final int kicksPerBeat;
  final String key;
  final String kickName;
  final double kickSemitones;
  final int sections;
  final int drops;
  final double seconds; // processing time
  final RenderStats stats;
  final List<double> kickTimes; // seconds, in the output
  final bool steadyTempo; // false: kicks follow a drifting (live) tempo
  final double alignShiftMs; // timing fix applied after time-stretching
  const ZaagResult({
    required this.output,
    required this.songBpm,
    required this.kickBpm,
    required this.speed,
    required this.kicksPerBeat,
    required this.key,
    required this.kickName,
    required this.kickSemitones,
    required this.sections,
    required this.drops,
    required this.seconds,
    required this.stats,
    this.kickTimes = const [],
    this.steadyTempo = true,
    this.alignShiftMs = 0,
  });
}

// ---------------------------------------------------------------- ffmpeg

/// Decodes [path] to f32 PCM ([channels] interleaved) at [sr].
Future<Float32List> decodeFile(
  String ffmpeg,
  String path, {
  required int sr,
  required int channels,
  String? filter,
}) async {
  final p = await Process.start(ffmpeg, [
    '-hide_banner',
    '-loglevel',
    'error',
    '-i',
    path,
    '-map',
    '0:a:0',
    if (filter != null) ...['-af', filter],
    '-f',
    'f32le',
    '-ac',
    '$channels',
    '-ar',
    '$sr',
    'pipe:1',
  ]);
  final out = BytesBuilder(copy: false);
  final err = StringBuffer();
  await Future.wait([
    p.stdout.forEach(out.add),
    p.stderr.transform(utf8.decoder).forEach(err.write),
  ]);
  final code = await p.exitCode;
  if (code != 0) {
    throw StateError('Could not read the file: ${err.toString().trim()}');
  }
  // Copy so the float view is 4-byte aligned.
  final bytes = Uint8List.fromList(out.takeBytes());
  return Float32List.view(bytes.buffer, 0, bytes.length ~/ 4);
}

Future<void> encodeFile(
  String ffmpeg,
  Float32List stereo,
  int sr,
  String output, {
  String? title,
  String? metadataFrom,
}) async {
  final ext = output.toLowerCase().split('.').last;
  final codec = switch (ext) {
    'mp3' => ['-c:a', 'libmp3lame', '-b:a', '320k'],
    'flac' => ['-c:a', 'flac'],
    'ogg' => ['-c:a', 'libvorbis', '-q:a', '8'],
    _ => ['-c:a', 'pcm_s16le'],
  };
  final p = await Process.start(ffmpeg, [
    '-hide_banner',
    '-loglevel',
    'error',
    '-y',
    '-f',
    'f32le',
    '-ar',
    '$sr',
    '-ac',
    '2',
    '-i',
    'pipe:0',
    if (metadataFrom != null) ...['-i', metadataFrom, '-map_metadata', '1'],
    '-map',
    '0:a',
    ...codec,
    if (title != null) ...['-metadata', 'title=$title'],
    output,
  ]);
  final err = StringBuffer();
  final errDone = p.stderr.transform(utf8.decoder).forEach(err.write);
  final outDone = p.stdout.drain<void>();
  final bytes = stereo.buffer.asUint8List(
    stereo.offsetInBytes,
    stereo.lengthInBytes,
  );
  const chunk = 1 << 20;
  for (var o = 0; o < bytes.length; o += chunk) {
    p.stdin.add(
      Uint8List.sublistView(bytes, o, math.min(bytes.length, o + chunk)),
    );
    await p.stdin.flush();
  }
  await p.stdin.close();
  await Future.wait([errDone, outDone]);
  final code = await p.exitCode;
  if (code != 0) {
    throw StateError('Could not save the file: ${err.toString().trim()}');
  }
}

// ---------------------------------------------------------------- worker
/// Downmix + halve the rate (for analysis only).
Float32List _monoHalf(Float32List stereo) {
  final n = stereo.length ~/ 4;
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    final j = i * 4;
    out[i] = (stereo[j] + stereo[j + 1] + stereo[j + 2] + stereo[j + 3]) * 0.25;
  }
  return out;
}

String speedFilter(double speed, bool pitchWithSpeed) {
  if (speed == 1) return 'anull';
  if (pitchWithSpeed) {
    // Resample first: asetrate scales whatever rate comes in.
    return 'aresample=$zaagSampleRate,'
        'asetrate=${(zaagSampleRate * speed).round()},'
        'aresample=$zaagSampleRate';
  }
  return 'atempo=${speed.toStringAsFixed(5)}';
}

/// The whole job. [kicks] holds one kick, or several for "Auto" (the one
/// that needs the least re-tuning for the song is used).
Future<ZaagResult> runZaagify({
  required String ffmpeg,
  required String input,
  required String output,
  required List<ZaagKick> kicks,
  required ZaagOptions o,
  void Function(String step, double fraction)? progress,
}) async {
  final watch = Stopwatch()..start();
  void step(String s, double f) => progress?.call(s, f);
  if (kicks.isEmpty) throw StateError('Choose a kick first.');

  step('Reading the song', 0.02);
  final mono = await decodeFile(ffmpeg, input, sr: 22050, channels: 1);
  if (mono.length < 22050 * 10) {
    throw StateError('The song is too short (needs at least 10 seconds).');
  }
  step('Finding the beat, key and drops', 0.12);
  final a0 = analyze(mono, 22050);
  final tp = chooseTempo(a0.bpm, o.targetBpm, feel: o.feel);
  // Pitch moves with the speed only in "sped up" mode (may be fractional).
  final pitchShift = o.pitchWithSpeed
      ? 12 * math.log(tp.speed) / math.ln2
      : 0.0;
  // Speed changes keep timing exact: scale the beats instead of analysing
  // the changed audio again (that would add drift).
  var a = a0.scaled(tp.speed, semitones: pitchShift.round());

  step(tp.speed == 1 ? 'Preparing the song' : 'Changing the speed', 0.3);
  final music = await decodeFile(
    ffmpeg,
    input,
    sr: zaagSampleRate,
    channels: 2,
    filter: speedFilter(tp.speed, o.pitchWithSpeed),
  );

  // atempo (pitch kept) moves hits by ~20 ms; find and undo that shift.
  var shiftMs = 0.0;
  if (tp.speed != 1 && !o.pitchWithSpeed) {
    step('Lining up the beat', 0.5);
    final d = alignOffset(a.beats, _monoHalf(music), zaagSampleRate ~/ 2);
    a = a.shifted(d);
    shiftMs = d * 1000;
  }

  step('Tuning the kick', 0.6);
  // Pick the kick: fewest semitones away from the song's root.
  ZaagKick kick = kicks.first;
  if (kicks.length > 1) {
    final named = kicks.where((k) => k.keyPc != null).toList();
    if (named.isNotEmpty) {
      named.sort((x, y) {
        final dx = tuneSemitones(x.keyPc!, a.key.root).abs();
        final dy = tuneSemitones(y.keyPc!, a.key.root).abs();
        return dx != dy ? dx.compareTo(dy) : x.name.compareTo(y.name);
      });
      kick = named.first;
    }
  }
  final raw = await decodeFile(
    ffmpeg,
    kick.path,
    sr: zaagSampleRate,
    channels: 2,
  );
  final kickPc = kick.keyPc ?? detectKickKey(raw, zaagSampleRate);
  // To the song root, plus any fractional shift from "sped up" mode.
  var semis = kickPc == null
      ? 0.0
      : tuneSemitones(kickPc, a0.key.root) + pitchShift;
  semis = ((semis + 6) % 12 + 12) % 12 - 6;
  final kickPcm = prepareKick(raw, semis);

  step('Placing the kicks', 0.65);
  final plan = planKicks(a, tp.kicksPerBeat, o);
  step('Mixing and mastering', 0.7);
  final stats = renderZaag(music, zaagSampleRate, plan, kickPcm, o);

  step('Saving', 0.9);
  final base = input
      .split(RegExp(r'[\\/]'))
      .last
      .replaceAll(RegExp(r'\.[^.]+$'), '');
  await encodeFile(
    ffmpeg,
    music,
    zaagSampleRate,
    output,
    title: '$base (Zaag Edit)',
    metadataFrom: input,
  );
  step('Done', 1);
  return ZaagResult(
    output: output,
    songBpm: a0.bpm,
    kickBpm: tp.kickBpm(a0.bpm),
    speed: tp.speed,
    kicksPerBeat: tp.kicksPerBeat,
    key: a.key.toString(),
    kickName: kick.name,
    kickSemitones: semis,
    sections: plan.kickSections.length,
    drops: plan.dropTimes.length,
    seconds: watch.elapsedMilliseconds / 1000,
    stats: stats,
    kickTimes: [for (final h in plan.hits) h.t],
    steadyTempo: a.steady,
    alignShiftMs: shiftMs,
  );
}

/// Runs [runZaagify] on a background isolate. Top-level on purpose: a
/// closure made inside a ZaagService method would carry the service (and,
/// through its listeners, the whole widget tree) into the isolate message,
/// which can't be sent. Only plain values cross over; progress comes back
/// as [step, fraction] lists on [progress].
Future<ZaagResult> runZaagifyInBackground({
  required String ffmpeg,
  required String input,
  required String output,
  required List<ZaagKick> kicks,
  required ZaagOptions options,
  required SendPort progress,
}) {
  final kickData = [
    for (final k in kicks) [k.path, k.name, k.keyPc],
  ];
  final opts = options.toJson();
  return Isolate.run(
    () => runZaagify(
      ffmpeg: ffmpeg,
      input: input,
      output: output,
      kicks: [
        for (final k in kickData)
          ZaagKick(k[0] as String, k[1] as String, k[2] as int?),
      ],
      o: ZaagOptions.fromJson(opts),
      progress: (s, f) => progress.send([s, f]),
    ),
  );
}

// ---------------------------------------------------------------- service

/// Settings, the kick library and running jobs for the Zaagify page.
class ZaagService extends ChangeNotifier {
  ZaagService._();
  static final ZaagService instance = ZaagService._();

  ZaagOptions options = ZaagOptions();
  String? kicksFolder;
  String kickChoice = 'auto'; // 'auto' or a kick path
  List<ZaagKick> kicks = const [];

  bool busy = false;
  String step = '';
  double progress = 0;
  String? error;
  String? input; // the song being (or last) zaagified
  /// The ffmpeg that does the decoding and encoding (tests point it at the
  /// installed one).
  String ffmpegPath = bundledFfmpeg;
  ZaagResult? result;
  bool _loaded = false;

  File get _file =>
      File('${Platform.environment['APPDATA']}\\ViPER4Windows\\zaag.json');

  void load() {
    if (_loaded) return;
    _loaded = true;
    try {
      if (_file.existsSync()) {
        final j =
            jsonDecode(_file.readAsStringSync().replaceFirst('﻿', '')) as Map;
        options = ZaagOptions.fromJson(j['options'] as Map? ?? const {});
        kicksFolder = j['kicksFolder'] as String?;
        kickChoice = j['kick'] as String? ?? 'auto';
      }
    } catch (e) {
      _log.error('load zaag.json failed: $e');
    }
    scanKicks();
  }

  void save() {
    try {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'options': options.toJson(),
          'kicksFolder': kicksFolder,
          'kick': kickChoice,
        }),
      );
    } catch (e) {
      _log.error('save zaag.json failed: $e');
    }
  }

  void update(void Function(ZaagOptions o) fn) {
    fn(options);
    save();
    notifyListeners();
  }

  static const _audioExt = {'.wav', '.flac', '.mp3', '.aif', '.aiff', '.ogg'};

  /// All audio files under [kicksFolder], kicks first.
  void scanKicks() {
    final dir = kicksFolder;
    final found = <ZaagKick>[];
    if (dir != null && Directory(dir).existsSync()) {
      try {
        for (final f in Directory(dir).listSync(recursive: true)) {
          if (f is! File) continue;
          final lower = f.path.toLowerCase();
          final dot = lower.lastIndexOf('.');
          if (dot < 0 || !_audioExt.contains(lower.substring(dot))) continue;
          final name = f.uri.pathSegments.last.replaceAll(
            RegExp(r'\.[^.]+$'),
            '',
          );
          final decoded = Uri.decodeComponent(name);
          found.add(ZaagKick(f.path, decoded, keyFromName(decoded)));
        }
      } catch (e) {
        _log.error('scan kicks: $e');
      }
    }
    found.sort((a, b) {
      if (a.looksLikeKick != b.looksLikeKick) return a.looksLikeKick ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    kicks = found;
    if (kickChoice != 'auto' && !kicks.any((k) => k.path == kickChoice)) {
      kickChoice = 'auto';
    }
    notifyListeners();
  }

  void setKicksFolder(String dir) {
    kicksFolder = dir;
    kickChoice = 'auto';
    scanKicks();
    save();
  }

  void setKick(String choice) {
    kickChoice = choice;
    save();
    notifyListeners();
  }

  List<ZaagKick> get _kicksForJob {
    if (kickChoice != 'auto') {
      return kicks.where((k) => k.path == kickChoice).toList();
    }
    final real = kicks.where((k) => k.looksLikeKick).toList();
    return real.isNotEmpty ? real : kicks;
  }

  /// "Song (Zaag Edit).mp3" next to the song, numbered so an earlier edit
  /// is never overwritten. Falls back to the Music folder when the song's
  /// folder can't be written (a read-only drive, Program Files…).
  static String outputFor(String input) {
    final slash = input.lastIndexOf(r'\');
    final name = input.substring(slash + 1);
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    var dir = slash >= 0 ? input.substring(0, slash) : '.';
    if (!_writable(dir)) {
      dir = '${Platform.environment['USERPROFILE']}${r'\'}Music';
      Directory(dir).createSync(recursive: true);
    }
    final sep = r'\';
    var out = '$dir$sep$base (Zaag Edit).mp3';
    for (var n = 2; File(out).existsSync(); n++) {
      out = '$dir$sep$base (Zaag Edit $n).mp3';
    }
    return out;
  }

  static bool _writable(String dir) {
    try {
      final sep = r'\';
      final probe = File(
        '$dir$sep.v4w-zaag-${DateTime.now().microsecondsSinceEpoch}',
      );
      probe.writeAsStringSync('');
      probe.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> zaagify(String song) async {
    final input = song;
    this.input = song;
    if (busy) return;
    final kicks = _kicksForJob;
    if (kicks.isEmpty) {
      error = 'Choose a folder with your kicks first.';
      notifyListeners();
      return;
    }
    busy = true;
    error = null;
    result = null;
    step = 'Starting';
    progress = 0;
    notifyListeners();

    final port = ReceivePort();
    final sub = port.listen((m) {
      if (m is List && m.length == 2) {
        step = m[0] as String;
        progress = (m[1] as num).toDouble();
        notifyListeners();
      }
    });
    final send = port.sendPort;
    final ffmpeg = ffmpegPath;
    final opts = ZaagOptions.fromJson(options.toJson());
    final output = outputFor(input);
    try {
      if (!File(ffmpeg).existsSync()) {
        throw StateError('ffmpeg is missing (reinstall ViPER4Windows).');
      }
      result = await runZaagifyInBackground(
        ffmpeg: ffmpeg,
        input: input,
        output: output,
        kicks: kicks,
        options: opts,
        progress: send,
      );
      final r = result!;
      _log.info(
        'zaagified "$input": song ${r.songBpm.toStringAsFixed(1)} BPM, '
        'kicks ${r.kickBpm.toStringAsFixed(1)} BPM (speed '
        '${r.speed.toStringAsFixed(3)}, x${r.kicksPerBeat}), key ${r.key}, '
        'kick ${r.kickName} ${r.kickSemitones >= 0 ? '+' : ''}${r.kickSemitones.toStringAsFixed(1)} st, '
        '${r.sections} kick sections, ${r.drops} drops, '
        'limiter ${r.stats.maxReductionDb.toStringAsFixed(1)} dB, '
        '${r.seconds.toStringAsFixed(1)} s',
      );
    } catch (e) {
      error = e is StateError ? e.message : '$e';
      _log.error('zaagify failed: $e');
    } finally {
      await sub.cancel();
      port.close();
      busy = false;
      notifyListeners();
    }
  }
}

// ---------------------------------------------------------------- presets

class ZaagPreset {
  final String name;
  final String help;
  final void Function(ZaagOptions o) apply;
  const ZaagPreset(this.name, this.help, this.apply);
}

/// One-click styles. Each sets every option, so they don't depend on what
/// was set before.
final zaagPresets = <ZaagPreset>[
  ZaagPreset(
    'Uptempo',
    '200 BPM, kicks in the drops and loud parts, rolls before every drop.',
    (o) => o
      ..targetBpm = 200
      ..feel = TempoFeel.auto
      ..pitchWithSpeed = false
      ..amount = KickAmount.auto
      ..kickVolume = 1.0
      ..sidechain = 0.7
      ..builds = true
      ..dropStops = true,
  ),
  ZaagPreset(
    'Hard',
    '210 BPM, kicks through the whole song, louder kicks, deep ducking.',
    (o) => o
      ..targetBpm = 210
      ..feel = TempoFeel.auto
      ..pitchWithSpeed = false
      ..amount = KickAmount.whole
      ..kickVolume = 1.2
      ..sidechain = 0.85
      ..builds = true
      ..dropStops = true,
  ),
  ZaagPreset(
    'Sped up',
    '200 BPM "sped up" edit: the song gets faster and higher, like nightcore.',
    (o) => o
      ..targetBpm = 200
      ..feel = TempoFeel.full
      ..pitchWithSpeed = true
      ..amount = KickAmount.auto
      ..kickVolume = 1.0
      ..sidechain = 0.7
      ..builds = true
      ..dropStops = true,
  ),
  ZaagPreset(
    'Drops only',
    '200 BPM, kicks only in the biggest parts; the rest stays as it was.',
    (o) => o
      ..targetBpm = 200
      ..feel = TempoFeel.auto
      ..pitchWithSpeed = false
      ..amount = KickAmount.drops
      ..kickVolume = 1.0
      ..sidechain = 0.6
      ..builds = true
      ..dropStops = true,
  ),
];
