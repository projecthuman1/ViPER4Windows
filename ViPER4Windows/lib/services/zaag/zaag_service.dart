import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:viper4windows/services/file_logger.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_auto_fx.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_registry.dart';
export 'package:viper4windows/services/zaag/zaag_design_registry.dart'
    show kMyKicks, styleTitle;
import 'package:viper4windows/services/zaag/zaag_dj.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_figures.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_hold_mix.dart';
import 'package:viper4windows/services/zaag/zaag_kick_fresh.dart';
import 'package:viper4windows/services/zaag/zaag_kick_tune.dart';
import 'package:viper4windows/services/zaag/zaag_kick_tekk.dart';
import 'package:viper4windows/services/zaag/zaag_kick_v3.dart';
import 'package:viper4windows/services/zaag/zaag_kick_voice.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_growl_bass.dart';
import 'package:viper4windows/services/zaag/zaag_latin_v2.dart';
import 'package:viper4windows/services/zaag/zaag_tune.dart';
import 'package:viper4windows/services/zaag/zaag_versions.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_own_kick.dart';
import 'package:viper4windows/services/zaag/zaag_song_facts.dart';
import 'package:viper4windows/services/zaag/zaag_song_fx.dart';
import 'package:viper4windows/services/zaag/zaag_song_map.dart';
import 'package:viper4windows/services/zaag/zaag_strike.dart';
import 'package:viper4windows/services/zaag/zaag_style_voice.dart';
import 'package:viper4windows/services/zaag/zaag_perc.dart';
import 'package:viper4windows/services/zaag/zaag_piano.dart' show PianoPrefs;
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_remix_notes.dart';
import 'package:viper4windows/services/zaag/zaag_recut.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_script.dart';
// --- Sound FX (zaag_sfx) ---
import 'package:viper4windows/services/zaag/zaag_sfx_job.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart';
// --- end Sound FX ---
import 'package:viper4windows/services/clean/clean_service.dart'
    show CleanifyService;
import 'package:viper4windows/services/zaag/zaag_stretch.dart';
import 'package:viper4windows/services/zaag/zaag_tape.dart';
import 'package:viper4windows/services/zaag/zaag_thinker.dart';
import 'package:viper4windows/services/zaag/zaag_studio.dart';
import 'package:viper4windows/services/zaag/zaag_studio_files.dart';
import 'package:viper4windows/services/zaag/zaag_studio_fx.dart';
import 'package:viper4windows/services/zaag/zaag_track_mix.dart';
import 'package:viper4windows/services/zaag/zaag_voice.dart';
import 'package:viper4windows/services/zaag/zaag_voice_stem.dart';

part 'zaag_voice_split.dart';

const _log = AppLogger('Zaag');
const zaagSampleRate = 44100;

/// [s] (an error or a log line) with no user paths, PC or account names:
/// the account and PC names ([env]'s USERNAME and COMPUTERNAME, the
/// process's by default) become `<user>` and `<pc>` (first, so a name
/// with an apostrophe, O'Brien, can't split a path), then drive paths
/// (`C:\...`, `D:/...`), network paths (`\\server\...`) and `/Users/...`
/// or `/home/...` paths become `<path>`. A quoted path goes up to its
/// closing quote (spaces, and quotes inside a name, all: one followed by
/// a letter or digit does not close it); an unquoted one up to its last
/// separator and the name after it. For the log: an error such as a
/// FileSystemException names the file it failed on.
String redactPaths(String s, {Map<String, String>? env}) {
  var out = s;
  final e = env ?? Platform.environment;
  // (The longer name first: one may hold the other, Jane in JANES-PC.)
  final names = [
    for (final (key, tag) in const [
      ('USERNAME', '<user>'),
      ('COMPUTERNAME', '<pc>'),
    ])
      if (e[key]?.trim() case final v? when v.length >= 2) (v, tag),
  ]..sort((x, y) => y.$1.length - x.$1.length);
  for (final (v, tag) in names) {
    out = out.replaceAll(RegExp(RegExp.escape(v), caseSensitive: false), tag);
  }
  const start = r'(?:[A-Za-z]:[\\/]|\\\\[^\\\s]|/Users/|/home/)';
  return out
      .replaceAllMapped(
        RegExp('([\'"])$start[^\\n]*?\\1(?![A-Za-z0-9])'),
        (m) => '${m[1]}<path>${m[1]}',
      )
      .replaceAll(
        RegExp('$start(?:[^\'"\\n\\\\/]*[\\\\/])*[^\\s\'"\\\\/]*'),
        '<path>',
      );
}

/// The shortest of the user's own long zaag kicks that holds, seconds; a
/// shorter one is a hit.
const kOwnHoldSec = 1.0;

String get _appDir => File(Platform.resolvedExecutable).parent.path;
String get bundledFfmpeg => '$_appDir\\ffmpeg\\ffmpeg.exe';

class ZaagKick {
  final String path;
  final String name; // file name without extension
  final int? keyPc; // from the name
  final bool builtIn; // comes with the app
  const ZaagKick(this.path, this.name, this.keyPc, {this.builtIn = false});

  /// The kind of kick, by a word in its name ("Slow Kick 03 F#", "Hardstyle
  /// Kick 12 F") or a folder of that name inside the kick library ("Slow",
  /// "Hardstyle", "Tekk" / "Hardtekk", "Oldschool" / "Gabber" / "Hardcore").
  /// Anything else is a zaag kick.
  KickKind get kind {
    final n = name.toLowerCase();
    final dir = File(path).parent.path.toLowerCase();
    for (final (kind, words) in _kindWords) {
      for (final w in words) {
        if (n.contains(w) || dir.contains(RegExp('[\\\\/]$w(?=[\\\\/]|\$)'))) {
          return kind;
        }
      }
    }
    return KickKind.zaag;
  }

  static const _kindWords = [
    (KickKind.long, ['long zaag', 'longzaag']),
    (KickKind.slow, ['slow']),
    (KickKind.hardstyle, ['hardstyle']),
    (KickKind.tekk, ['hardtekk', 'tekk']),
    (KickKind.oldschool, ['oldschool', 'old school', 'gabber', 'hardcore']),
  ];

  /// Made for slow styles: deeper, longer kicks for 90-130 BPM.
  bool get slow => kind == KickKind.slow;

  bool get looksLikeKick {
    final n = name.toLowerCase();
    return n.contains('kick') || n.contains('zaag');
  }

  String get keyLabel => keyPc == null ? '' : noteNames[keyPc!];
}

/// One kick of an edit's pool as it was tuned: its name and the semitones
/// that move it to the song's root note (see [kickTuning]; null: it has no
/// note and plays untuned). Each hit adds its chord's step and the song's
/// cents ([ZaagResult.kickCents]).
class KickTuneInfo {
  final String name;
  final double? semis;
  const KickTuneInfo(this.name, this.semis);

  Map<String, dynamic> toJson() => {'name': name, 'semis': semis};

  factory KickTuneInfo.fromJson(Map m) =>
      KickTuneInfo(m['name'] as String, (m['semis'] as num?)?.toDouble());
}

class ZaagResult {
  final String output;

  /// The edit without its kicks (see renderZaag's bed), for the editor's
  /// live sound; null when none was made (edits from before, tests).
  final String? bed;
  final double songBpm;
  final double kickBpm;
  final double speed;

  /// The time-stretched part of [speed] (1 = none) and the song's pitch
  /// shift in semitones (see [TempoPlan]).
  final double atempo;
  final double songSemitones;
  final int kicksPerBeat;
  final String key;
  final String kickName;
  final double kickSemitones;
  final int kickNotes; // different notes the kick plays (chords)
  final int sections;
  final int drops;
  final int pauses; // full stops
  final double seconds; // processing time
  final RenderStats stats;
  final List<double> kickTimes; // seconds, in the output
  final bool steadyTempo; // false: kicks follow a drifting (live) tempo
  /// The timing fix applied after time-stretching: 0 now (the stretch keeps
  /// each hit in place); results of earlier edits may carry one.
  final double alignShiftMs;

  /// How well the beats sit on the song's hits (see [Analysis.beatLock]
  /// and [Analysis.lockOnHalf]), for reports.
  final double beatLock;
  final double lockOnHalf;

  // For the editor: everything needed to plan the edit again without
  // rendering (see [planKicks]), and a picture of the result.
  final String input;

  /// The analysis the kicks were planned on (after speed and alignment).
  final Map<String, dynamic>? analysis;
  final Map<String, dynamic>? options;
  final List<Map<String, dynamic>> mix;
  final int banks; // kicks in the main pool
  final Map<String, int> otherBanks; // KickKind name -> kicks in that pool
  final List<String> bankNames; // kick name per bank

  /// Output loudness, dB per [envelopeStep] seconds.
  final List<double> envelope;
  static const envelopeStep = 0.05;

  /// The editor changes this was made with (null: none).
  final Map<String, dynamic>? editsJson;

  /// Changes were given but didn't fit the song (so they were not used).
  final bool editsIgnored;

  /// Which take this is: the dice for riffs, fills, kick choice and part
  /// order (0 = the song's fixed choices). Remake keeps it, Redo rolls a
  /// new one.
  final int take;

  /// The kick of each style that has several this was made with (empty:
  /// none was chosen, see [ZaagOptions.ownPools]). Remake keeps them, Redo
  /// chooses again.
  final FlavorPicks picks;

  /// Kick beats per song bar (see [TempoPlan.perBar]); 0 = 4 x
  /// [kicksPerBeat] (results made before 3:2 existed).
  final int perBar;

  /// The style as the app shows it (for example 'Terror (modified)'), and
  /// the style's tag in the file name ('' = none). Renaming the saved
  /// style it was made with renames them too (see
  /// [ZaagService.renameUserStyle]).
  String style;
  String tag;

  /// The song's own key, before any pitch shift ([key] is the one the
  /// kicks play in).
  final String songKey;

  /// The tempo the user said the song has (a fix for a wrong reading), or
  /// null.
  final double? bpmHint;

  /// What this take did with the structure, for the result card (see
  /// [planNotes]); empty when it is the planner's own.
  final List<String> notes;

  // --- Sound FX (zaag_sfx) ---
  /// The sound FX hits as they play in the edit ([SfxHit.toJson] maps).
  final List<Map<String, dynamic>> sfxHits;
  // --- end Sound FX ---

  /// The melody notes of the remix parts as planned ('notes':
  /// [RemixHit.toJson] maps), the song's level they are set against
  /// ('rms') and its tuning ('cents'), and how loud they play over the
  /// editor's live file ('gain'; without it that file has them in it).
  /// Null: no remix parts, or made before they were kept.
  final Map<String, dynamic>? remix;

  /// What notes of the user's own are played with, with remix parts or
  /// without: the same values as [remix] has ('rms', 'cents', 'gain',
  /// 'beat', 'clean', 'drops', 'synth', 'style', 'seed'), but no notes.
  /// 'two': the edit is of two songs, which take no changes. Null: made
  /// before this was kept.
  final Map<String, dynamic>? melodyBase;

  /// What the app put on the edit by itself ([StudioEdits.toJson]); null:
  /// nothing was asked for, or the changes it was made with had their own.
  final Map<String, dynamic>? autoFx;

  /// Each kick of the pool as it was tuned to the song's root (see
  /// [KickTuneInfo]); empty for results made before this was kept.
  final List<KickTuneInfo> kickTunings;

  /// The cents every kick plays off the A440 grid on top of its semitones
  /// (see songKickTuning), and where they come from: 'harmony' (the
  /// song's tuning) or 'bass' (a bass a few cents off it on every note).
  final double kickCents;
  final String kickCentsSource;

  /// Kicks whose heard-tail correction hit its one-semitone limit (see
  /// heardSemisCheck).
  final int kickTuneSaturated;

  ZaagResult({
    required this.output,
    this.bed,
    required this.songBpm,
    required this.kickBpm,
    required this.speed,
    this.atempo = 1,
    this.songSemitones = 0,
    required this.kicksPerBeat,
    required this.key,
    required this.kickName,
    required this.kickSemitones,
    this.kickNotes = 1,
    required this.sections,
    required this.drops,
    this.pauses = 0,
    required this.seconds,
    required this.stats,
    this.kickTimes = const [],
    this.steadyTempo = true,
    this.alignShiftMs = 0,
    this.beatLock = 0,
    this.lockOnHalf = 0,
    this.input = '',
    this.analysis,
    this.options,
    this.mix = const [],
    this.banks = 1,
    this.otherBanks = const {},
    this.bankNames = const [],
    this.envelope = const [],
    this.editsJson,
    this.editsIgnored = false,
    this.take = 0,
    this.picks = const {},
    this.perBar = 0,
    this.style = '',
    this.tag = '',
    this.songKey = '',
    this.bpmHint,
    this.notes = const [],
    // --- Sound FX (zaag_sfx) ---
    this.sfxHits = const [],
    // --- end Sound FX ---
    this.remix,
    this.melodyBase,
    this.autoFx,
    this.kickTunings = const [],
    this.kickCents = 0,
    this.kickCentsSource = 'harmony',
    this.kickTuneSaturated = 0,
  });

  int get _perBar => perBar == 0 ? 4 * kicksPerBeat : perBar;

  /// Kick beats per song beat (1, 2 or 1.5).
  double get kickRatio => _perBar / 4;

  /// x1, x2 or 3:2.
  String get ratioLabel => kickRatioLabel(_perBar);
}

/// How far a kick of note [kickPc] is from the song (root [songRoot],
/// shifted by [pitchShift]) for the pool: the semitones it is moved
/// ([kickTuning]), 2 more when that is [kFarDownSemis] or more down (its
/// glide slows with it, and the tail heard over a kick beat sits further
/// off the note than a nearer kick's, see heardSemisCheck), and 7 for a
/// kick with no note (unnamed and unreadable, see [detectKickKey]: it
/// plays untuned). Lower is picked first. A kick that plays the root on
/// C1 or C#1 (see [kickTuning]) counts as moved the octave up: those notes
/// are for the chords away from the root, not for the kick's main note.
int kickPoolDistance(int? kickPc, int songRoot, [double pitchShift = 0]) {
  if (kickPc == null) return 7;
  var t = kickTuning(kickPc, songRoot, pitchShift);
  if (kickPc + t < 1.5) t += 12;
  return t.abs().round() + (t <= -kFarDownSemis ? 2 : 0);
}

/// The highest tail (semitones above C1: F2) whose note runZaagify corrects
/// by where it is heard (see heardSemisCheck): only riffs go higher, and
/// moved that far up a tail has rung out before the window it is read in.
const kRiffTailSemis = 17.5;

/// The kicks a pool is picked from: those within 2 of the nearest
/// ([dist], see [kickPoolDistance]), in [order]. When those are fewer
/// than [poolSize], the ones up to 5 from the nearest top the list up,
/// nearest first (moved further, but in tune). A kick with no note
/// ([hasNote] false) plays untuned, on every chord the same, so it is
/// left out while there are kicks with one, however far those have to
/// move; it only tops the list up to [poolSize] when even those are too
/// few. With no kick that has a note, all of [kicks] count.
List<T> nearestKicks<T>(
  List<T> kicks, {
  required bool Function(T) hasNote,
  required int Function(T) dist,
  required int Function(T, T) order,
  required int poolSize,
}) {
  if (kicks.isEmpty) return [];
  final named = [
    for (final k in kicks)
      if (hasNote(k)) k,
  ];
  final from = named.isEmpty ? kicks : named;
  final best = from.map(dist).reduce(math.min);
  final near = [
    for (final k in from)
      if (dist(k) <= best + 2) k,
  ]..sort(order);
  if (named.isNotEmpty && near.length < poolSize) {
    final further = [
      for (final k in named)
        if (dist(k) > best + 2 && dist(k) <= best + 5) k,
    ]..sort((x, y) => dist(x) != dist(y) ? dist(x) - dist(y) : order(x, y));
    near.addAll(further.take(poolSize - near.length));
  }
  if (named.isNotEmpty && near.length < poolSize) {
    final unnamed = [
      for (final k in kicks)
        if (!hasNote(k)) k,
    ]..sort(order);
    near.addAll(unnamed.take(poolSize - near.length));
  }
  return near;
}

/// The kinds of kick whose pools take the kicks that hold their note first
/// (see [steadyTailsFirst]). The others only put last the kicks whose tail
/// does not read where it is heard (it plays no note): the slow ones play
/// within a few cents of the note in the renders, also the ones the spread
/// calls unsteady (Slow Kick 11 and 12; ranked by it, a Downtempo pool got
/// worse), and no tekk one holds D, where Happy hardcore plays them (ranked
/// by spread, a pool got no better on the notes, and other notes worse).
const kSteadyTailKinds = {
  KickKind.zaag,
  KickKind.hardstyle,
  KickKind.oldschool,
};

/// [near] (in pick order) with the kicks whose tail holds its note
/// ([spread] at most [maxSpread], by default [kStableTailCents], see
/// kickTailSpread) only: a
/// gliding or beating tail reads 20-80 cents apart by period and by
/// spectrum, so it sounds off the chord however it is tuned. When those
/// are fewer than [poolSize], steady ones of [wider] (a little further
/// from the song's key, nearest first) top them up, then the unsteady
/// ones of [near] follow, the steadiest first (a kind of kick with few
/// steady tails still gets a pool, of its best).
///
/// With [enough], [near] is read only until that many steady kicks that
/// [counts] (all, by default) are found: the list then ends there. Each
/// spread decodes and reads a kick (about 0.1 s); [poolCandidates] takes
/// the first [kPoolCandidates] clean ones of the list and stops, so with
/// [enough] at that and [counts] its clean check, it gets the same kicks
/// as from the whole list.
Future<List<T>> steadyTailsFirst<T>(
  List<T> near,
  Future<double> Function(T) spread, {
  required int poolSize,
  List<T> wider = const [],
  double maxSpread = kStableTailCents,
  int? enough,
  Future<bool> Function(T)? counts,
}) async {
  final want = math.max(1, poolSize);
  final stopAt = enough == null ? null : math.max(enough, want);
  final steady = <T>[], rest = <(T, double)>[];
  var counted = 0;
  for (final k in near) {
    if (stopAt != null && counted >= stopAt) return steady;
    final s = await spread(k);
    if (s <= maxSpread) {
      steady.add(k);
      if (counts == null || await counts(k)) counted++;
    } else {
      rest.add((k, s));
    }
  }
  if (steady.length >= want) return steady;
  for (final k in wider) {
    if (steady.length >= want) break;
    if (!near.contains(k) && await spread(k) <= maxSpread) {
      steady.add(k);
    }
  }
  if (steady.length >= want) return steady;
  final i = [for (var n = 0; n < rest.length; n++) n]
    ..sort(
      (x, y) =>
          rest[x].$2 != rest[y].$2 ? rest[x].$2.compareTo(rest[y].$2) : x - y,
    );
  return [...steady, for (final n in i) rest[n].$1];
}

// ------------------------------------------------------- what it heard

String _semis(double s) {
  final whole = s == s.roundToDouble();
  return '${s >= 0 ? '+' : ''}${s.toStringAsFixed(whole ? 0 : 1)}';
}

/// How the kicks were tuned, for the log: each kick with its own
/// semitones to the song's root, then the song's cents and where they
/// come from, e.g. "Slow Kick 04 G +2 / Slow Kick 02 A# -1 st, -36 c
/// (harmony)". Results made before the per-kick tuning was kept give the
/// first kick's semitones.
String kickTuningSummary(ZaagResult r) {
  if (r.kickTunings.isEmpty) {
    return '${r.kickName} ${_semis(r.kickSemitones)} st';
  }
  final kicks = [
    for (final k in r.kickTunings)
      k.semis == null ? '${k.name} untuned' : '${k.name} ${_semis(k.semis!)}',
  ].join(' / ');
  final sat = r.kickTuneSaturated;
  final st = r.kickTunings.any((k) => k.semis != null) ? ' st' : '';
  return '$kicks$st, ${r.kickCents.round()} c (${r.kickCentsSource})'
      '${sat > 0 ? ', $sat at the tail-correction limit' : ''}';
}

/// How the kicks were tuned, for the result card: "each kick tuned to the
/// chords (-36 cents)" when the pool has more than one kick or the kicks
/// follow the chords (each kick moves by its own semitones, per note);
/// one kick on one note keeps "tuned +2 semitones" ("already in key").
String kickTuneLabel(ZaagResult r) {
  final cents = r.kickCents.round();
  final off = cents == 0 ? '' : ' (${cents > 0 ? '+' : ''}$cents cents)';
  // (Of one whose metal keeps its pitch, only the low is tuned.)
  final metal = {
    for (final n in r.kickName.split(' / '))
      if (SynthBank.named(n)?.flavor case final f? when f.ownMetal) f.label,
  };
  if (metal.isNotEmpty) {
    return 'the low of ${metal.join(', ')} tuned to the chords$off, '
        'the metal always at its own pitch';
  }
  if (r.kickTunings.length > 1 ||
      r.kickNotes > 1 ||
      r.kickName.contains(' / ')) {
    return 'each kick tuned to the chords$off';
  }
  final s = r.kickTunings.isEmpty ? r.kickSemitones : r.kickTunings.first.semis;
  if (s == null) return 'played as it is (no note found)';
  if (s.abs() < 0.05) return 'already in key$off';
  return 'tuned ${_semis(s)} semitones$off';
}

/// The log line for a finished edit (no file names or paths).
String zaagLogLine(ZaagResult r) =>
    'zaagified: song ${r.songBpm.toStringAsFixed(1)} BPM, '
    'kicks ${r.kickBpm.toStringAsFixed(1)} BPM (speed '
    '${r.speed.toStringAsFixed(3)} = atempo '
    '${r.atempo.toStringAsFixed(3)} + ${r.songSemitones.toStringAsFixed(1)} st, '
    '${r.ratioLabel}), key ${r.key}, '
    'kick ${kickTuningSummary(r)}, '
    '${r.sections} kick sections, ${r.drops} drops, ${r.pauses} pauses, '
    'limiter ${r.stats.maxReductionDb.toStringAsFixed(1)} dB, '
    '${r.seconds.toStringAsFixed(1)} s';

String _bpm(double v) => (v - v.roundToDouble()).abs() < 0.05
    ? '${v.round()}'
    : v.toStringAsFixed(1);
String _times(double v) => '${v.toStringAsFixed(2)}×';

/// Why the song plays at the speed it does and the kicks at their tempo,
/// in plain words, from the result's own numbers.
List<String> explainTempo(ZaagResult r) {
  final o = r.options == null ? null : ZaagOptions.fromJson(r.options!);
  final song = r.songBpm, kick = r.kickBpm;
  final st = r.songSemitones;
  final stretched = needsAtempo(r.atempo);
  final semis =
      '${st.abs().toStringAsFixed(st == st.roundToDouble() ? 0 : 1)} '
      'semitone${st.abs() == 1 ? '' : 's'}';
  final lines = <String>[];
  if (!needsAtempo(r.speed) && st.abs() < 0.05) {
    lines.add(
      r.kickRatio == 1.5
          ? 'Three kicks on every two song beats let the song keep its own '
                'speed: ${_bpm(song)} BPM, kicks at ${_bpm(kick)} BPM.'
          : 'The song keeps its own speed: ${_bpm(song)} BPM, kicks at '
                '${_bpm(kick)} BPM (${r.ratioLabel}), no time-stretch.',
    );
  } else if (st.abs() >= 0.05 && !stretched) {
    lines.add(
      st > 0
          ? 'Sped up ${_times(r.speed)} like nightcore: the pitch rises '
                '$semis with the speed, so there is no time-stretch.'
          : 'Slowed down ${_times(r.speed)}: the pitch drops $semis with the '
                'speed, so there is no time-stretch.',
    );
  } else if (st.abs() >= 0.05) {
    lines.add(
      'The song is ${r.speed > 1 ? 'sped up' : 'slowed down'} '
      '${_times(r.speed)}: $semis ${st > 0 ? 'higher' : 'lower'} by '
      'resampling, and a ${_times(r.atempo)} time-stretch for the rest '
      '(less damage than stretching all of it). It goes from ${_bpm(song)} to '
      '${_bpm(song * r.speed)} BPM, the kicks play at ${_bpm(kick)} BPM '
      '(${r.ratioLabel}).',
    );
  } else {
    lines.add(
      'The song is time-stretched ${_times(r.speed)} '
      '(${r.speed > 1 ? 'faster' : 'slower'}), from ${_bpm(song)} to '
      '${_bpm(song * r.speed)} BPM, so the kicks play at ${_bpm(kick)} BPM '
      '(${r.ratioLabel}).',
    );
  }
  if (o != null && (kick - o.targetBpm).abs() >= 0.5) {
    final target = o.targetBpm;
    final off =
        'The kicks play at ${_bpm(kick)} BPM instead of the style\'s '
        '${_bpm(target)}';
    if (o.feel == TempoFeel.keep) {
      lines.add('$off: the song keeps its speed (Song tempo).');
    } else if (o.pitchWithSpeed) {
      lines.add(
        '$off: the pitch may rise at most ${maxPitchUp.round()} '
        'semitones.',
      );
    } else {
      // The stretch the style's own tempo would have needed (same kick
      // ratio and pitch shift), against the one used.
      final atTarget =
          target / (song * r.kickRatio) / math.pow(2, st / 12).toDouble();
      final saved =
          stretchDamageDb(atTarget) -
          (stretched ? stretchDamageDb(r.atempo) : 0);
      lines.add(
        // (Speed it up, as far as it goes: see [kFastReach].)
        o.feel == TempoFeel.faster &&
                kick < target &&
                r.speed > fastReachAt(target) - 0.02
            ? '$off: that is what suits a song of this speed, sped up as far '
                  'as it still sounds like itself.'
            : saved >= 0.1
            ? '$off: that spares the song ${saved.toStringAsFixed(1)} dB of '
                  'time-stretch damage.'
            : '$off, inside the style\'s range of ${_bpm(o.minBpm)}-'
                  '${_bpm(o.maxBpm)} BPM.',
      );
    }
  }
  return lines;
}

/// Share of the bars where the analysis is unsure of the chord or the key
/// ([Analysis.barRootConf], [Analysis.barKeyConf]; 0 when not measured).
double _unsureShare(Analysis a) {
  final n = math.min(a.barRootConf.length, a.barKeyConf.length);
  if (n == 0) return 0;
  var k = 0;
  for (var b = 0; b < n; b++) {
    if (a.barRootConf[b] < rootSureMin || a.barKeyConf[b] < keySureMin) k++;
  }
  return k / n;
}

/// What may have gone wrong in the analysis, worded with "may" (it is a
/// guess); empty when it all looked clear.
List<String> analysisWarnings(ZaagResult r) {
  final a = r.analysis == null ? null : Analysis.fromJson(r.analysis!);
  return [
    if (r.beatLock > 0 && r.beatLock < 0.6)
      'The beat was hard to find: the kicks may not line up with the song '
          'everywhere. If they sound off, try "Wrong tempo?" below.',
    if (a != null && a.keyUnsure)
      'The key was hard to tell (${a.keySummary}): the kicks may sound out '
          'of tune in places.',
    if (a != null && !a.keyUnsure && _unsureShare(a) >= 0.25)
      'The chords or the key were unclear in '
          '${(_unsureShare(a) * 100).round()}% of the bars: the kicks keep to '
          'safe notes there (the bass note, the root or the fifth).',
    if (!r.steadyTempo)
      'The tempo drifts (a live recording?): the kicks follow it, but may '
          'wander off the beat in places.',
    if (a != null && a.bassClarity > 0 && a.bassClarity < looseBassThreshold)
      'The bass is muddy or busy: the kicks may not match its notes (fills '
          'keep to the root and fifth there).',
  ];
}

// ---------------------------------------------------------------- ffmpeg

/// Called with an ffmpeg process's id when it starts ([running] true) and
/// once it has ended (false), so a cancelled job can stop it.
typedef PidReport = void Function(int pid, bool running);

/// Decodes [path] to f32 PCM ([channels] interleaved) at [sr].
Future<Float32List> decodeFile(
  String ffmpeg,
  String path, {
  required int sr,
  required int channels,
  String? filter,
  PidReport? onPid,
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
  onPid?.call(p.pid, true);
  final out = BytesBuilder(copy: false);
  final err = StringBuffer();
  await Future.wait([
    p.stdout.forEach(out.add),
    p.stderr.transform(utf8.decoder).forEach(err.write),
  ]);
  final code = await p.exitCode;
  onPid?.call(p.pid, false);
  if (code != 0) {
    final name = path.split(RegExp(r'[\\/]')).last;
    throw StateError(
      'Could not read the file "$name": ${err.toString().trim()}',
    );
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
  PidReport? onPid,
  bool bits16 = false,
}) async {
  final ext = output.toLowerCase().split('.').last;
  final codec = switch (ext) {
    'mp3' => ['-c:a', 'libmp3lame', '-b:a', '320k'],
    'flac' => [
      '-c:a',
      'flac',
      if (bits16) ...['-sample_fmt', 's16'],
    ],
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
  onPid?.call(p.pid, true);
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
  onPid?.call(p.pid, false);
  if (code != 0) {
    throw StateError('Could not save the file: ${err.toString().trim()}');
  }
}

/// True peak of an audio file in dBFS (ffmpeg's EBU R128 meter), or null.
Future<double?> measureTruePeak(
  String ffmpeg,
  String path, {
  PidReport? onPid,
}) async {
  final p = await Process.start(ffmpeg, [
    '-hide_banner',
    '-nostats',
    '-i',
    path,
    '-af',
    'ebur128=peak=true',
    '-f',
    'null',
    '-',
  ]);
  onPid?.call(p.pid, true);
  final err = StringBuffer();
  await Future.wait([
    p.stdout.drain<void>(),
    p.stderr.transform(utf8.decoder).forEach(err.write),
  ]);
  await p.exitCode;
  onPid?.call(p.pid, false);
  final m = RegExp(
    r'Peak:\s+(-?[\d.]+|-inf) dBFS',
  ).allMatches('$err').lastOrNull;
  return m == null ? null : double.tryParse(m.group(1)!);
}

// ---------------------------------------------------------------- worker
/// How a song plays at [speed] with its pitch moved by [semitones] (see
/// [TempoPlan]): [filter], the ffmpeg filter that resamples it for the
/// pitch part ('anull' for none), then [stretch], the ratio [timeStretch]
/// plays whatever speed is left by at the same pitch (null for none). A
/// pure resample has no stretch, and an unchanged song gets neither.
({String filter, double? stretch}) speedStages(
  double speed, [
  double semitones = 0,
]) {
  var pitch = 'anull';
  var rest = speed;
  // The plan decides on the exact ratio; the stages follow it, so a tiny
  // rate-rounding error never adds a stretch the plan doesn't expect.
  final stretch = needsAtempo(speed / math.pow(2, semitones / 12));
  if (semitones != 0) {
    final rate = (zaagSampleRate * math.pow(2, semitones / 12)).round();
    // Resample first: asetrate scales whatever rate comes in.
    pitch =
        'aresample=$zaagSampleRate,asetrate=$rate,aresample=$zaagSampleRate';
    // The rounded rate is the real speed-up of this stage.
    rest = speed * zaagSampleRate / rate;
  }
  return (filter: pitch, stretch: stretch ? rest : null);
}

/// The song at [speed] with its pitch moved by [semitones] (see
/// [speedStages]), interleaved stereo at [zaagSampleRate]: resampled by
/// ffmpeg, then time-stretched here ([timeStretch]: its notes, sub bass
/// and stereo image kept, each hit at exactly its time / the ratio).
Future<Float32List> decodeSong(
  String ffmpeg,
  String path, {
  required double speed,
  double semitones = 0,
  PidReport? onPid,
}) async => (await _decodeSong(
  ffmpeg,
  path,
  speed: speed,
  semitones: semitones,
  onPid: onPid,
)).$1;

/// [decodeSong], and the [voice] taken out of that song (see
/// zaag_voice_stem.dart) with it, in step to the sample.
Future<(Float32List, Float32List?)> _decodeSong(
  String ffmpeg,
  String path, {
  required double speed,
  double semitones = 0,
  String? voice,
  PidReport? onPid,
}) async {
  final stages = speedStages(speed, semitones);
  final song = await decodeFile(
    ffmpeg,
    path,
    sr: zaagSampleRate,
    channels: 2,
    filter: stages.filter,
    onPid: onPid,
  );
  Float32List? sung;
  if (voice != null) {
    final x = await loadVoice(
      ffmpeg,
      voice,
      filter: stages.filter,
      onPid: onPid,
    );
    // (As long as the song, to the sample.)
    sung = Float32List(song.length)
      ..setRange(0, math.min(x.length, song.length), x);
  }
  final r = stages.stretch;
  if (r == null) return (song, sung);
  final sungOut = sung == null
      ? null
      : Float32List(2 * (song.length ~/ 2 / r).round());
  return (
    timeStretch(song, zaagSampleRate, r, part: sung, partOut: sungOut),
    sungOut,
  );
}

/// Puts the finished `[output].part.mp3` in [output]'s place in one step: a
/// rename replaces an existing file, so there is never a moment with
/// neither the earlier edit nor the new one. A file that a music player
/// holds can't be replaced: the part is deleted and the earlier file stays.
void replaceWithPart(String output) {
  final tmp = File('$output.part.mp3');
  try {
    tmp.renameSync(output);
  } on FileSystemException {
    try {
      tmp.deleteSync();
    } on FileSystemException {
      // left behind; harmless
    }
    throw StateError(
      'Could not replace the edit: close it in your music player and try '
      'again.',
    );
  }
}

/// A kick pool of at most [size] whose kicks carry about the same share of
/// sub ([ratios]: each candidate's [kickSubRatioDb], in pick order). The
/// anchor leans to the full kicks: the second fullest of four or more, else
/// the fullest (a thin kick falls flat in its drop; one odd sub-heavy kick
/// does not set the bar). First, in order, the ones within [tol] dB of it;
/// if that is too few, the nearest others up to [wide] dB. Indices into
/// [ratios], in pick order; at least one when there is a candidate.
List<int> balancedPool(
  List<double> ratios,
  int size, {
  double tol = 4,
  double wide = 8,
}) {
  if (ratios.isEmpty) return const [];
  final want = math.max(1, size);
  final full = [...ratios]..sort((x, y) => y.compareTo(x));
  final anchor = full[full.length >= 4 ? 1 : 0];
  double diff(int i) => (ratios[i] - anchor).abs();
  final out = [
    for (var i = 0; i < ratios.length; i++)
      if (diff(i) <= tol) i,
  ].take(want).toList();
  if (out.length < want) {
    final more = [
      for (var i = 0; i < ratios.length; i++)
        if (!out.contains(i) && diff(i) <= wide) i,
    ]..sort((x, y) => diff(x) != diff(y) ? diff(x).compareTo(diff(y)) : x - y);
    out.addAll(more.take(want - out.length));
  }
  if (out.isEmpty) out.add(0);
  return out..sort();
}

/// How many clean kicks [poolCandidates] balances a pool from.
const kPoolCandidates = 6;

/// The kicks a pool is balanced from: the first [max] of [near] (already
/// in pick order) whose tonal top does not rub ([kickTopRubs]); when fewer
/// than [poolSize] are clean, topped up with the rubbing ones in order (a
/// single chosen kick, or a folder of only such kicks, still works).
/// [rubs] is asked in order, only until [max] clean ones are found, so no
/// more kicks are decoded than that takes. With [fits] (see [kickTopFits];
/// when the kicks follow the chords), the ones whose top fits the key come
/// first, each group in order; none is left out.
Future<List<T>> poolCandidates<T>(
  List<T> near,
  Future<bool> Function(T) rubs, {
  required int poolSize,
  int max = kPoolCandidates,
  Future<bool> Function(T)? fits,
}) async {
  final clean = <T>[], rubbing = <T>[];
  for (final k in near) {
    if (clean.length >= max) break;
    (await rubs(k) ? rubbing : clean).add(k);
  }
  if (clean.length < poolSize) {
    clean.addAll(rubbing.take(poolSize - clean.length));
  }
  if (fits == null) return clean;
  final (yes, no) = await _splitFitting(clean, fits);
  return [...yes, ...no];
}

/// [kicks] split into the ones [fits] and the others, each in order.
Future<(List<T>, List<T>)> _splitFitting<T>(
  List<T> kicks,
  Future<bool> Function(T) fits,
) async {
  final yes = <T>[], no = <T>[];
  for (final k in kicks) {
    (await fits(k) ? yes : no).add(k);
  }
  return (yes, no);
}

/// The kicks a pool is picked from when its kicks should not be gritty
/// ([gritty], see [kickGritty]): the clean ones of [near] (in pick order),
/// topped up to [poolSize] with clean ones of [wider] (kicks a little
/// further from the song's key, nearest first, whose top does not rub,
/// [rubs]). Two clean kicks (one for a one-kick pool) are enough; with
/// fewer, the gritty ones of [near] follow in order (a song whose key only
/// suits gritty kicks still gets a pool). With [fits] (see [kickTopFits]),
/// the clean ones whose top fits the key come first and are topped up from
/// [wider] with fitting ones; the clean ones that do not fit follow (none
/// is left out, see [poolCandidates]).
Future<List<T>> cleanKicksFirst<T>(
  List<T> near,
  Future<bool> Function(T) gritty, {
  required int poolSize,
  List<T> wider = const [],
  Future<bool> Function(T)? rubs,
  Future<bool> Function(T)? fits,
}) async {
  final want = math.max(1, poolSize);
  final clean = <T>[], rest = <T>[];
  for (final k in near) {
    (await gritty(k) ? rest : clean).add(k);
  }
  Future<bool> ok(T k) async =>
      !await gritty(k) && !(await rubs?.call(k) ?? false);
  if (fits == null) {
    for (final k in wider) {
      if (clean.length >= want) break;
      if (await ok(k)) clean.add(k);
    }
    return clean.length >= math.min(2, want) ? clean : [...clean, ...rest];
  }
  // (A kick whose top rubs is no fitting one: [poolCandidates] drops it.)
  final (yes, no) = await _splitFitting(
    clean,
    (k) async => !(await rubs?.call(k) ?? false) && await fits(k),
  );
  for (final k in wider) {
    if (yes.length >= want) break;
    if (await ok(k) && await fits(k)) yes.add(k);
  }
  // Too few, fitting or not: the wider clean ones that do not fit too.
  for (final k in wider) {
    if (yes.length + no.length >= want) break;
    if (!yes.contains(k) && !no.contains(k) && await ok(k)) no.add(k);
  }
  final out = [...yes, ...no];
  return out.length >= math.min(2, want) ? out : [...out, ...rest];
}

/// The song [mono] as the style of [o] wants its beats read: kicks that are held
/// over many beats, under a song that is pressed into one with them, show every
/// beat that is a little early or late, and so do kicks with a hard edge.
Analysis analyzeFor(
  ZaagOptions o,
  Float32List mono,
  int sr, {
  double? bpmHint,
}) {
  final a = analyze(
    mono,
    sr,
    bpmHint: bpmHint,
    even: o.ownKickOf(o)?.pedal ?? false,
    evenGrid:
        (ownKicks[o.style] ?? DesignRegistry.own(o.style))?.evenGrid ?? false,
    look: o.beatCare,
  );
  return o.closer ? a.heardClosely : a;
}

/// How the edit of a song goes through it by the thinker (see thinkPlans), for
/// settings [o]: [mono] at [sr] and its analysis [a0], and the song as the edit
/// has it ([song], interleaved stereo, [speed] times as fast). Null: the song as
/// it is ([SongShape.classic], or too short a song).
SongCut? cutFor(
  ZaagOptions o,
  Float32List mono,
  int sr,
  Analysis a0,
  Float32List song,
  double speed, {
  int take = 0,
}) {
  if (o.shape == SongShape.classic || a0.bars < 24) return null;
  try {
    final map = _mapOf(mono, sr, a0, song, speed);
    final cut = cutOf(o, map, a0, speed, take: take);
    return cut == null || cut.fits(a0.bars) ? cut : null;
  } catch (_) {
    // (Whatever a strange song does to it, there is an edit: the old way.)
    return null;
  }
}

/// The map of a song, with where it is sung (see [cutFor]).
SongMap _mapOf(
  Float32List mono,
  int sr,
  Analysis a0,
  Float32List song,
  double speed,
) {
  SongVoice? voice;
  try {
    voice = findVoice(song);
  } catch (_) {}
  return SongMap.of(
    mono,
    sr,
    a0,
    sungAt: voice == null
        ? null
        : (t) => voice!.sungAt((t / speed * zaagSampleRate).round()),
  );
}

/// The user's own order of the parts ([ZaagEdits.order]): the parts go over
/// into each other between the sung lines, as they do in the thinker's.
SongCut joinedCut(
  ZaagEdits edits,
  SongCut cut,
  Float32List mono,
  int sr,
  Analysis a0,
  Float32List song,
  double speed,
) {
  try {
    final on = edits.arrangement?.on ?? const <bool>[], roles = cut.roles;
    return joinCut(cut, _mapOf(mono, sr, a0, song, speed), (bar) {
      final b = bar ~/ 4;
      return b < on.length ? on[b] : roles[bar] == PieceRole.drop;
    });
  } catch (_) {
    // (As with the thinker's: a strange song still gives an edit.)
    return cut;
  }
}

/// The same from the [map] of the song.
SongCut? cutOf(
  ZaagOptions o,
  SongMap map,
  Analysis a0,
  double speed, {
  int take = 0,
}) {
  if (o.shape == SongShape.classic || a0.bars < 24) return null;
  final straight = StraightSong.of(map);
  final beat = a0.beatSec / speed;
  if (o.structure != Structure.off) {
    final s = StructureShape.of(o, beat);
    // Kicks nearly everywhere: longer drops, breaks only as long as they have
    // to be. Only the biggest moments: shorter ones, further apart.
    final (drop, rest) = switch (o.amount) {
      KickAmount.whole => (s.maxDrop + s.maxDrop ~/ 4 * 2, 2),
      KickAmount.auto => (s.maxDrop, s.breakLen),
      KickAmount.drops => (
        math.max(s.minDrop, s.maxDrop ~/ 4 * 2),
        s.breakLen + 2,
      ),
    };
    final remix = remixes(o);
    final plans = thinkPlans(
      straight.map,
      size: (intro: s.intro, drop: drop, minDrop: s.minDrop, breakLen: rest),
      barSec: 4 * beat,
      remix: remix,
      seed: takeSeed(a0, take),
      closer: a0.closer,
      lead: straight.lead,
      breathers:
          o.shortBreaks &&
          o.amount != KickAmount.whole &&
          kShortBreakStyles.contains(o.style),
      loose: switch (o.randomize) {
        Randomize.off => 0,
        Randomize.some => remix ? 0.35 : 0.15,
        Randomize.lots => remix ? 0.6 : 0.3,
      },
    );
    if (plans.isNotEmpty) {
      return SongCut.from(plans.first, straight, map, closer: a0.closer);
    }
  }
  // By the song itself: only its odd parts made even.
  final even = straight.bars.length < 24
      ? null
      : SongCut.from(
          SongPlan([Piece(PieceRole.intro, 0, straight.bars.length)]),
          straight,
          map,
        );
  if (even == null || (even.stretches.length == 1 && straight.lead == 0)) {
    return null;
  }
  return SongCut([for (final p in even.pieces) (role: null, ranges: p.ranges)]);
}

/// The whole job. [kicks] holds one kick, or several for "Auto" (the one
/// that needs the least re-tuning for the song is used). The edit is saved
/// to `[output].part.mp3` first; [replaceOutput] false leaves it there for
/// the caller to put in place with [replaceWithPart] (so a cancel can't land
/// after the file changed).
Future<ZaagResult> runZaagify({
  required String ffmpeg,
  required String input,
  required String output,
  required List<ZaagKick> kicks,
  required ZaagOptions o,
  List<ZaagOptions> mix = const [],
  void Function(String step, double fraction)? progress,
  ZaagEdits? edits,
  int take = 0,
  bool adaptiveMix = true,
  double? bpmHint,
  String styleLabel = '',
  String tag = '',
  PidReport? onPid,
  bool replaceOutput = true,
  // Where the edit without its kicks goes (the editor's live sound), or
  // null for none.
  String? bed,
  // --- Sound FX (zaag_sfx) ---
  SfxJob? sfx,
  // --- end Sound FX ---
  // A two-song remix: song B ([input] is song A).
  SecondSong? second,
  // The kicks of the edit this one makes again (see [FlavorPick]), and those
  // of the last ones of this song, by style, the latest last.
  FlavorPicks picks = const {},
  Map<String, List<FlavorPick>> recentPicks = const {},
  // The voice taken out of the song ([voiceStemFor]), where there is one.
  String? voice,
  // Only makes that voice as it sounds in this edit, which is there already
  // with the cut [voiceOf] (see [splitVoiceInBackground]); ends in a
  // [_VoiceDone].
  String? voiceOf,
  // Where the user's own sounds of the Studio are.
  String? soundDir,
}) async {
  final watch = Stopwatch()..start();
  void step(String s, double f) => progress?.call(s, f);
  // Synthesized kicks (see zaag_style_voice.dart) need no kick library:
  // nothing below is decoded, measured or picked for them.
  DesignRegistry.use(o.designs);
  final synth = o.kickSourceUsed == KickSource.synth;
  if (kicks.isEmpty && !synth) throw StateError('Choose a kick first.');

  step('Reading the song', 0.02);
  final mono = await decodeFile(
    ffmpeg,
    input,
    sr: 22050,
    channels: 1,
    onPid: onPid,
  );
  if (mono.length < 22050 * 10) {
    throw StateError('The song is too short (needs at least 10 seconds).');
  }
  step('Finding the beat, key and drops', 0.12);
  final a0 = analyzeFor(o, mono, 22050, bpmHint: bpmHint);
  // A two-song remix: song B analysed too, and both on one kick tempo.
  Analysis? b0;
  if (second != null) {
    if (!File(second.path).existsSync()) {
      throw StateError('The second song can\'t be found.');
    }
    step('Reading the second song', 0.14);
    final monoB = await decodeFile(
      ffmpeg,
      second.path,
      sr: 22050,
      channels: 1,
      onPid: onPid,
    );
    if (monoB.length < 22050 * 10) {
      throw StateError('The second song is too short.');
    }
    b0 = analyzeFor(o, monoB, 22050);
  }
  final joint = b0 == null ? null : twoSongTempo(a0.bpm, b0.bpm, o);
  if (b0 != null && joint == null) {
    throw StateError(twoSongTempoRefusal(a0.bpm, b0.bpm, styleLabel));
  }
  final tp = joint?.a ?? tempoPlanFor(a0.bpm, o);
  // The song's pitch shift: whole semitones when a pitch-kept style takes
  // part of a speed-up as resampling, fractional in "sped up" mode. The
  // kicks are tuned to the shifted key. (A Mashup: song A also shifts, at
  // most 2 semitones in all, into song B's key, and to B's tuning.)
  final mash = second?.join == TwoSongJoin.mashup && b0 != null;
  var shiftA = 0, tuneA = 0.0;
  final twoNotes = <String>[];
  final maxShift = o.pitchWithSpeed ? maxPitchUp : maxSplitSemitones.toDouble();
  if (mash) {
    final (s, m) = twoSongShift(
      b0.key,
      a0.key,
      leadSemis: joint!.b.semitones,
      followSemis: tp.semitones,
      strict: true,
      maxTotal: maxShift,
    );
    if (m == KeyMatch.none) {
      throw StateError(
        'The keys are too far apart for a mashup (song A would need more '
        'than ${maxShift.round()} semitones). Try Back to back.',
      );
    }
    shiftA = s;
    tuneA = ((b0.tuningCents - a0.tuningCents) / 100).clamp(-0.5, 0.5);
  }
  final pitchShift = tp.semitones + shiftA;
  // Speed changes keep timing exact: scale the beats instead of analysing
  // the changed audio again (that would add drift). The bass frequency
  // moves by the exact speed when the pitch follows it.
  final a1 = a0.scaled(
    tp.speed,
    semitones: pitchShift.round(),
    pitchRatio: o.pitchWithSpeed ? tp.speed : null,
    // (The key readout's tuning; the kicks and percussion add it below.)
    cents: 100 * (pitchShift - pitchShift.round()),
  );
  // DJ mode: the bars counted from the song's phrases.
  // (A two-song remix cuts each song on its phrase lines.)
  final aSong = o.djMode || b0 != null ? a1.phraseAligned() : a1;

  step(tp.speed == 1 ? 'Preparing the song' : 'Changing the speed', 0.3);
  // The singing on its own, for the mixer: through all that is done to the
  // song from here to the mix, so it stays a part of it.
  final splits =
      voice != null &&
      second == null &&
      (bed != null ||
          (edits?.mix.needsVoice ?? false) ||
          (edits?.studio.needsVoice ?? false)) &&
      File(voice).existsSync();
  final (song, songSung) = await _decodeSong(
    ffmpeg,
    input,
    speed: tp.speed,
    semitones: pitchShift + tuneA,
    voice: splits ? voice : null,
    onPid: onPid,
  );
  var sung = songSung;
  // (The tidy mix: the song's low end in mono, before anything else.)
  if (o.tidyMix) {
    monoLowEnd(song, zaagSampleRate);
    if (sung != null) monoLowEnd(sung, zaagSampleRate);
  }
  // DJ mode's mixable intro and outro: bars of kicks before and after the
  // song (see [djExtend]).
  final djP = o.djMode && o.djIntro
      ? djEdgeBars(60 * tp.kickRatio / aSong.beatSec)
      : 0;
  final DjFrame? djFrame;
  if (b0 != null) {
    // Song B: to the joint tempo, and shifted (at most 2 semitones in all)
    // into song A's key, or a key next to it; tuned to A's tuning.
    step('Preparing the second song', 0.33);
    final tpB = joint!.b;
    final join = second!.join;
    final (shift, match) = mash
        ? (0, KeyMatch.same)
        : twoSongShift(
            a0.key,
            b0.key,
            leadSemis: pitchShift,
            followSemis: tpB.semitones,
            strict: join == TwoSongJoin.doubleDrop,
            maxTotal: maxShift,
          );
    final tune = mash
        ? 0.0
        : ((a0.tuningCents - b0.tuningCents) / 100).clamp(-0.5, 0.5);
    final bShift = tpB.semitones + shift;
    final bSong = b0
        .scaled(
          tpB.speed,
          semitones: bShift.round(),
          pitchRatio: o.pitchWithSpeed ? tpB.speed : null,
          cents: 100 * (bShift - bShift.round()),
        )
        .phraseAligned();
    final songB = await decodeSong(
      ffmpeg,
      second.path,
      speed: tpB.speed,
      semitones: bShift + tune,
      onPid: onPid,
    );
    if (o.tidyMix) monoLowEnd(songB, zaagSampleRate);
    // Each song's kick parts, planned alone; the cuts follow them.
    final planA = planKicks(aSong, tp.kickRatio, o, take: take);
    final planB = planKicks(bSong, tpB.kickRatio, o, take: take);
    final drops = second.full ? 2 : 1;
    final aCut = twoSongCut(aSong, planA.blockOn, lead: true, drops: drops);
    final bCut = twoSongCut(bSong, planB.blockOn, lead: false, drops: drops);
    // The Double drop finale: both hooks at once, when the keys match
    // strictly and the hooks hold the same notes.
    ({int from, int to})? finale;
    if (join == TwoSongJoin.doubleDrop) {
      final ha = hookDrop(aSong, planA.blockOn);
      final hb = hookDrop(bSong, planB.blockOn);
      final strict = match == KeyMatch.same || match == KeyMatch.relative;
      if (ha != null &&
          hb != null &&
          strict &&
          hooksFit(
            aSong,
            ha.from,
            bSong,
            hb.from,
            math.min(ha.to - ha.from, hb.to - hb.from),
          )) {
        finale = ha;
      } else {
        twoNotes.add(
          strict
              ? 'Double drop: the two hooks hold different notes, so the '
                    'songs played back to back'
              : 'Double drop: the keys don\'t match closely enough, so the '
                    'songs played back to back',
        );
      }
    }
    djFrame = mash
        ? mashup(
            aMusic: song,
            a: aSong,
            aVoice: barVoiceShare(song, zaagSampleRate, aSong),
            bMusic: songB,
            b: bSong,
            bVoice: barVoiceShare(songB, zaagSampleRate, bSong),
            bBlocks: planB.blockOn,
            sr: zaagSampleRate,
            p: djP,
          )
        : backToBack(
            aMusic: song,
            a: aSong,
            aCut: aCut,
            aBlocks: planA.blockOn,
            bMusic: songB,
            b: bSong,
            bCut: bCut,
            bBlocks: planB.blockOn,
            sr: zaagSampleRate,
            p: djP,
            finale: finale,
          );
    if (!mash && match == KeyMatch.none) {
      twoNotes.add(
        'Back to back: the keys are far apart, so the songs never play '
        'together',
      );
    }
  } else {
    djFrame = djP > 0 && aSong.bars >= 24
        ? djExtend(song, zaagSampleRate, aSong, p: djP)
        : null;
    if (djFrame != null && sung != null) {
      sung = djExtend(sung, zaagSampleRate, aSong, p: djP).music;
    }
  }
  var a = djFrame?.a ?? aSong;
  var music = djFrame?.music ?? song;
  // The song's parts as the thinker puts them (see [cutFor]): an edit that was
  // changed by hand keeps those it was changed on.
  if (djFrame == null && second == null && !o.djMode) {
    final kept = edits != null && edits.input == input && !edits.isEmpty
        ? edits.cut
        : null;
    if (kept == null && o.shape != SongShape.classic) {
      step('Finding the best parts', 0.45);
    }
    var cut = kept != null
        ? SongCut.of(kept)
        : cutFor(o, mono, 22050, a0, song, tp.speed, take: take);
    if (cut != null && cut.fits(a.bars)) {
      final order = kept == null ? null : edits!.order;
      if (order != null && order.join) {
        step('Putting your parts together', 0.45);
        cut = joinedCut(edits!, cut, mono, 22050, a0, song, tp.speed);
      }
      final r = recutSong(song, zaagSampleRate, a, cut);
      if (sung != null) sung = recutSong(sung, zaagSampleRate, a, cut).music;
      (a, music) = (r.a, r.music);
      if (order != null) a = a.withDice(order.seed, order.home);
    }
  }

  // The beats need no lining up afterwards: the stretch keeps the timeline
  // exact (a hit at t plays at t / the ratio, within a fraction of a
  // millisecond), as resampling does. (ffmpeg's atempo moved each hit by
  // about 20 ms, give or take 5-10 ms: the grid was found again on the
  // stretched song.)

  // The editor's changes, if they were made for this song as analysed.
  // Read before the kick pools: a part switched to another style needs a
  // pool of that style's kicks.
  // (Made at another tempo: their melody notes move to this one's beat.)
  final ed =
      second == null && edits != null && edits.fits(input, a.bars ~/ 4, a.cut)
      ? edits.onCut(a.cut).at(a)
      : null;
  // (Its own ending; the result keeps the settings as they were asked for.)
  final settings = o;
  if (ed != null) o = ed.settingsOf(o);
  DesignRegistry.use(o.designs);
  final styleLib = presetLibrary();
  // The user's own kicks it plays anywhere.
  final designs = designsOf(o, mix: mix, edits: ed);

  step('Tuning the kicks', 0.6);
  // Kick pools: the kicks needing the least re-tuning for this song (within
  // 2 semitones of the best), in a song-dependent order so different songs
  // get different kicks. Each style plays its kind of kick (see
  // [ZaagOptions.kickKind]); a style mix gets a pool per kind it uses.
  // Only the kicks that get picked are decoded (named kicks know their note;
  // unnamed ones are decoded to find it).
  final poolSize = o.variety == KickVariety.one ? 1 : 3;
  final keyed = <(ZaagKick, int?)>[];
  final decoded = <String, Float32List>{};
  // Without a long DC hold at the end (see [trimKickHold]): everything
  // below (key, rub and sub checks, the prepared hits, a last kick left
  // ringing) sees the kick as it plays.
  Future<Float32List> raw(ZaagKick k) async => decoded[k.path] ??= trimKickHold(
    await decodeFile(
      ffmpeg,
      k.path,
      sr: zaagSampleRate,
      channels: 2,
      onPid: onPid,
    ),
    zaagSampleRate,
  );
  for (final k in synth ? const <ZaagKick>[] : kicks.take(400)) {
    keyed.add((k, k.keyPc ?? detectKickKey(await raw(k), zaagSampleRate)));
  }
  int dist((ZaagKick, int?) k) =>
      kickPoolDistance(k.$2, a0.key.root, pitchShift);

  int order(String s) {
    var h =
        (a0.bpm * 100).round() ^ (a0.key.root * 977) ^ a0.bars ^ (take * 7919);
    for (final c in s.codeUnits) {
      h = (h * 31 + c) & 0x3fffffff;
    }
    return h;
  }

  // Of the first 6 in that order whose top does not rub (see
  // [poolCandidates]), a pool whose kicks carry about the same share of sub
  // (see [balancedPool]): a kick with much less sub than the others sounds
  // thin in its drop. Those are decoded to measure it.
  // A kind of kick that plays under the sine sub ([ZaagOptions.kickSub],
  // the Latin zaag style's) picks its kicks for a clean top and an early
  // sub: the sine fills in a late sub, but a gritty 1-4 kHz top would mask
  // the snare and sound thin next to the reference's pure sine.
  final subKinds = {
    for (final s in [
      o,
      ...mix,
      for (final name in editStyleNames(ed)) ?styleLib[name],
    ])
      if (s.kickSub) s.kickKind,
  };
  // A kind of kick that follows the chords puts the kicks whose tonal top
  // fits the key first (see [kickTopFits]).
  final chordKinds = {
    for (final s in [
      o,
      ...mix,
      for (final name in editStyleNames(ed)) ?styleLib[name],
    ])
      if (s.followChords) s.kickKind,
  };
  // The kick beat the tails are heard over (the next hit chokes them).
  final kickBeat = a.beatSec / tp.kickRatio;
  // The note each kick is tuned by: its tail as heard, where that is more
  // than 50 cents off its name's (see [heardKickPc]). Its top is checked
  // against that note too ([kickTopFits], [kickTopRubs]): measured from a
  // name a semitone off, every interval read a semitone wrong.
  final heardPcs = <ZaagKick, int?>{};
  Future<int?> heardPc((ZaagKick, int?) k) async {
    if (heardPcs.containsKey(k.$1)) return heardPcs[k.$1];
    return heardPcs[k.$1] = heardKickPc(
      await raw(k.$1),
      zaagSampleRate,
      kickBeat,
      k.$2,
    );
  }

  final fitCache = <ZaagKick, bool>{};
  Future<bool> fits((ZaagKick, int?) k) async => fitCache[k.$1] ??= kickTopFits(
    await raw(k.$1),
    zaagSampleRate,
    await heardPc(k),
    minor: a0.key.minor,
  );
  final rubCache = <ZaagKick, bool>{};
  Future<bool> rubs((ZaagKick, int?) k) async => rubCache[k.$1] ??= kickTopRubs(
    await raw(k.$1),
    zaagSampleRate,
    await heardPc(k),
  );
  // Fine tuning (see [songKickTuning]): one value for the whole song, the
  // harmony's tuning (or a bass that sits a few cents off it on every
  // note), so the steps between notes stay whole semitones; whole
  // semitones as before when that is under 10 cents.
  final kickCents = songKickTuning(a0);
  final cents = kickCents.cents;
  // The notes the kicks play most: the song's root and its most frequent
  // other bar root.
  final songNotes = {a0.key.root};
  if (a0.barRoots.isNotEmpty) {
    final count = List<int>.filled(12, 0);
    for (final r in a0.barRoots) {
      if (r != a0.key.root) count[(r % 12 + 12) % 12]++;
    }
    var top = 0;
    for (var p = 1; p < 12; p++) {
      if (count[p] > count[top]) top = p;
    }
    if (count[top] > 0) songNotes.add(top);
  }
  // How far each kick's tail strays from one pitch where it is heard (see
  // [kickTailSpread]), tuned as it plays the song's main notes: the most
  // of those.
  final spreads = <ZaagKick, double>{};
  Future<double> tailSpread((ZaagKick, int?) k) async {
    if (spreads[k.$1] case final v?) return v;
    final pc = await heardPc(k);
    if (pc == null) return spreads[k.$1] = 0;
    final r = await raw(k.$1);
    var worst = 0.0;
    for (final note in songNotes) {
      final c = <String, Float32List>{};
      Float32List prep(double s) =>
          c.putIfAbsent(s.toStringAsFixed(3), () => prepareKick(r, s));
      final s = heardSemisCheck(
        prep,
        zaagSampleRate,
        kickBeat,
        pc,
        kickTuning(pc, note, pitchShift) + cents / 100,
      ).semis;
      worst = math.max(
        worst,
        kickTailSpread(prep(s), zaagSampleRate, kickBeat),
      );
    }
    return spreads[k.$1] = worst;
  }

  Future<List<(ZaagKick, int?)>> pick(KickKind kind, {bool? hardOnly}) async {
    final hardOnes = hardOnly ?? o.kickKind == KickKind.long;
    // No kicks of that kind: the nearest kind that has some, else any.
    var from = <(ZaagKick, int?)>[];
    for (final k in [kind, ..._kickFallback[kind]!]) {
      from = [
        for (final e in keyed)
          if (e.$1.kind == k) e,
      ];
      if (from.isNotEmpty) break;
    }
    if (from.isEmpty) from = keyed;
    // Between long kicks only hard ones will do (a dull one sounds like a
    // thud, a thin one like a click): the hardest 4 near the song's key
    // that come with their bass.
    if (hardOnes && kind != KickKind.long) {
      final hard = <((ZaagKick, int?), double)>[
        for (final k in from)
          if (k.$2 != null &&
              dist(k) <= 3 &&
              kickBassAtHit(await raw(k.$1), zaagSampleRate) > -6)
            (k, kickHardnessDb(await raw(k.$1), zaagSampleRate)),
      ]..sort((x, y) => y.$2.compareTo(x.$2));
      if (hard.length >= 2) from = [for (final k in hard.take(4)) k.$1];
    }
    // (The long zaag kicks' names differ by a digit, which [order] keeps in
    // line: stirred, so each take gets voices of its own.)
    int stir(int h) {
      if (kind != KickKind.long) return h;
      h = ((h ^ (h >> 13)) * 0x5bd1e995) & 0x3fffffff;
      return ((h ^ (h >> 15)) * 0x2545f491) & 0x3fffffff;
    }

    int byOrder((ZaagKick, int?) x, (ZaagKick, int?) y) =>
        stir(order(x.$1.name)).compareTo(stir(order(y.$1.name)));
    // A kick with no note plays untuned (see [nearestKicks]).
    var near = nearestKicks(
      from,
      hasNote: (k) => k.$2 != null,
      dist: dist,
      order: byOrder,
      poolSize: poolSize,
    );
    if (from.any((k) => k.$2 != null)) {
      from = [
        for (final k in from)
          if (k.$2 != null) k,
      ];
    }
    final best = from.map(dist).reduce(math.min);
    // Kicks whose tail holds its note first (see [steadyTailsFirst]), for
    // the kinds whose tails glide or beat ([kSteadyTailKinds]); for the
    // others, all but those whose tail plays no note. Not under the sine
    // sub, which gives the note.
    if (!subKinds.contains(kind)) {
      final wider =
          [
            for (final k in from)
              if (dist(k) > best + 2 && dist(k) <= best + 5) k,
          ]..sort(
            (x, y) => dist(x) != dist(y)
                ? dist(x) - dist(y)
                : order(x.$1.name).compareTo(order(y.$1.name)),
          );
      near = await steadyTailsFirst(
        near,
        tailSpread,
        poolSize: poolSize,
        wider: wider,
        maxSpread: kSteadyTailKinds.contains(kind)
            ? kStableTailCents
            : double.maxFinite,
        // Only as far as [poolCandidates] below reads.
        enough: kPoolCandidates,
        counts: (k) async => !await rubs(k),
      );
    }
    if (subKinds.contains(kind)) {
      // (Up to 5 semitones of re-tuning when the near ones are gritty: a
      // slow kick's sine tail takes it well.)
      final wider =
          [
            for (final k in from)
              if (dist(k) > best + 2 &&
                  dist(k) <= best + 5 &&
                  !near.contains(k))
                k,
          ]..sort(
            (x, y) => dist(x) != dist(y)
                ? dist(x) - dist(y)
                : order(x.$1.name).compareTo(order(y.$1.name)),
          );
      near = await cleanKicksFirst(
        near,
        (k) async => kickGritty(await raw(k.$1), zaagSampleRate),
        poolSize: poolSize,
        wider: wider,
        rubs: rubs,
        fits: chordKinds.contains(kind) ? fits : null,
      );
    }
    // A kick whose tonal top rubs against its own note clashes with every
    // chord it plays (see [kickTopRubs]): the first 6 others in that order.
    final candidates = await poolCandidates(
      near,
      rubs,
      fits: chordKinds.contains(kind) ? fits : null,
      poolSize: poolSize,
    );
    final ratios = [
      for (final k in candidates)
        kickSubRatioDb(await raw(k.$1), zaagSampleRate),
    ];
    return [for (final i in balancedPool(ratios, poolSize)) candidates[i]];
  }

  // (A long zaag style strikes the zaag kicks, which have their hit and
  // their bass from the start; its holds come from [holdPool].)
  KickKind struck(KickKind k) => k == KickKind.long ? KickKind.zaag : k;
  // The user's own long zaag kicks (in their kick folder, "long zaag" in
  // the name or the folder's) come first: the long ones ([kOwnHoldSec])
  // hold, the short ones are the hits between them. They are tuned to the
  // song's notes like every kick, and otherwise play as recorded.
  final ownHolds = <(ZaagKick, int?)>[], ownHits = <(ZaagKick, int?)>[];
  for (final k in keyed) {
    if (k.$1.builtIn || k.$1.kind != KickKind.long) continue;
    final sec = (await raw(k.$1)).length / 2 / zaagSampleRate;
    (sec >= kOwnHoldSec ? ownHolds : ownHits).add(k);
  }
  List<(ZaagKick, int?)> nearest(List<(ZaagKick, int?)> own, int most) {
    // (In the order of their names: every one is tuned to the song.)
    final by = [...own]..sort((x, y) => x.$1.name.compareTo(y.$1.name));
    return by.take(most).toList();
  }

  // A synthesized pool: the style's voice in its variations (main, dark,
  // bright), each "recorded" on F.
  List<(ZaagKick, int?)> voiced(ZaagOptions s, {int fresh = 0}) => [
    for (final i in [
      for (var i = 0; i < poolSize; i++) i,
      for (var i = 0; i < fresh; i++) kFreshFrom + i,
    ])
      (
        ZaagKick(
          '',
          synthBankFor(
            kickVoiceOf(s, o.kickEngine, o.kickSound),
            s.latinVoice,
            i,
            family: s.kickKind.name,
            bpm: 60 / kickBeat,
          ).name,
          kSynthKickPc,
          builtIn: true,
        ),
        kSynthKickPc,
      ),
  ];
  // The kicks of Long zaag, for the style itself and for a Latin style
  // that plays them: the user's own hits, else the hardest zaag kicks.
  // (The hardest of the own ones where those are picked, else the first.)
  Future<List<(ZaagKick, int?)>> longPool(ZaagOptions s) async {
    if (ownHits.isEmpty) return pick(KickKind.zaag, hardOnly: true);
    if (s.latinVoice != LatinVoice.longHard || !s.longVoiced) {
      return nearest(ownHits, 4);
    }
    final by = [
      for (final k in ownHits)
        (k, kickHardnessDb(await raw(k.$1), zaagSampleRate)),
    ]..sort((x, y) => y.$2.compareTo(x.$2));
    return [for (final k in by.take(4)) k.$1];
  }

  Future<List<(ZaagKick, int?)>> pool(ZaagOptions s) async => synth
      ? voiced(s)
      : s.longVoiced
      ? await longPool(s)
      : await pick(struck(s.kickKind));

  // A synthesized bank's kick: a growl of the second engine in [shape]
  // (see growlShape; -1: the kick as the first engine and every other
  // voice make it).
  final shaped = o.growlEngine == GrowlEngine.v2;
  final bassed = shaped && o.growlBass == GrowlBass.higher;
  final striker = BankStriker(o, kickBeat: kickBeat, sr: zaagSampleRate);
  // A pool of flavors (see [ownKicks]): all of the style's, always.
  List<(ZaagKick, int?)> flavored(OwnKick own) => [
    for (final b in SynthBank.of(own))
      (ZaagKick('', b.name, kSynthKickPc, builtIn: true), kSynthKickPc),
  ];
  final mainOwn = o.ownKickOf(o);
  // Whether a part in the style of [s] needs a pool of its own kind of kick.
  bool apart(ZaagOptions s) =>
      o.ownKickOf(s) == null && (mainOwn != null || s.kickKind != o.kickKind);

  final mainPool = mainOwn != null
      ? flavored(mainOwn)
      : synth
      ? voiced(o, fresh: o.freshBanks)
      : o.longVoiced || (o.kickKind == KickKind.long && ownHits.isNotEmpty)
      ? await longPool(o)
      : await pick(struck(o.kickKind));
  final otherPools = <KickKind, List<(ZaagKick, int?)>>{
    for (final m in mix)
      if (apart(m)) m.kickKind: await pool(m),
    // Sorted, so the pools come in the same order on every run.
    for (final name in editStyleNames(ed).toList()..sort())
      if (styleLib[name] case final s? when apart(s)) s.kickKind: await pool(s),
  };
  // The kinds the editor gave a part as its sound profile: a synthesized
  // one in the voice of the first style of that kind, a recorded one from
  // that kind's kicks.
  for (final kind in editSoundKinds(
    ed,
  ).toList()..sort((x, y) => x.index.compareTo(y.index))) {
    // (A main style with kicks of its own has none of its kind for others.)
    if (kind == o.kickKind && mainOwn == null || otherPools.containsKey(kind)) {
      continue;
    }
    final like = styleLib.values.where((s) => s.kickKind == kind).firstOrNull;
    otherPools[kind] = synth
        ? voiced(like ?? o)
        : kind == KickKind.long && ownHits.isNotEmpty
        ? nearest(ownHits, 4)
        : await pick(struck(kind));
  }
  // What every long kick plays, in any style: the recorded kicks that hold
  // ("Long Zaag Kick"). Without any (only the user's own kicks), a long one
  // is made of the part's own (see [HoldCache]).
  final holdPool = synth
      ? const <(ZaagKick, int?)>[]
      : ownHolds.isNotEmpty
      ? nearest(ownHolds, 12)
      : keyed.any((k) => k.$1.kind == KickKind.long)
      ? await pick(KickKind.long)
      : const <(ZaagKick, int?)>[];
  // The flavors of the other styles, so the editor can switch a part to any
  // of them (see planKicks: their pools come in this order).
  final ownPools = [
    if (o.ownPools)
      for (final own in o.styleKicks)
        if (own != mainOwn) ...flavored(own),
    // (The user's own ones behind them.)
    if (synth)
      for (final own in DesignRegistry.all(designs))
        if (own != mainOwn) ...flavored(own),
  ];
  // Each chosen kick tuned by the note its tail is heard at (see
  // [heardPc]); the pools' distances were measured by the names (reading
  // every kick's tail would decode them all).
  final chosen = <(ZaagKick, Float32List, int?)>[
    for (final k in [
      ...mainPool,
      ...otherPools.values.expand((p) => p),
      ...ownPools,
      ...holdPool,
    ])
      // (A synthesized one is made for each note it plays.)
      synth
          ? (k.$1, Float32List(0), k.$2)
          : (k.$1, await raw(k.$1), await heardPc(k)),
  ];

  // One prepared copy per kick and pitch, made on first use. Each hit plays
  // its bar's chord root (song root + step), kept in the range where the
  // tail sounds as a note (see [kickTuning]), plus any riff / roll climb;
  // "sped up" mode adds its fractional shift. Then corrected by where its
  // tail is heard (see [heardSemis]).
  final played = chosen.length - holdPool.length;
  // (Of the user's own long kicks, one that lasts as long as the hold:
  // they are not looped.)
  final holdSec = [
    for (var i = played; i < chosen.length; i++)
      chosen[i].$2.length / 2 / zaagSampleRate,
  ];
  int bankOf(KickHit h) {
    if (h.hold == null || holdPool.isEmpty) return h.bank % played;
    if (ownHolds.isEmpty) return played + h.bank % holdPool.length;
    // (Tuned up, a kick plays shorter.)
    final note = (a0.key.root + h.step + 12) % 12;
    double lasts(int i) =>
        holdSec[i] /
        math.pow(
          2,
          kickSemis(
                kickPc: chosen[played + i].$3,
                notePc: note,
                pitchShift: pitchShift,
                h: h,
                homePc: a0.key.root,
              ) /
              12,
        );
    final fit = [
      for (var i = 0; i < holdSec.length; i++)
        if (lasts(i) >= h.maxLen) i,
    ];
    if (fit.isNotEmpty) return played + fit[h.bank % fit.length];
    var longest = 0;
    for (var i = 1; i < holdSec.length; i++) {
      if (lasts(i) > lasts(longest)) longest = i;
    }
    return played + longest;
  }

  // Whether [h] plays a growl that brings its own bass (see kickFor).
  bool ownBass(KickHit h) =>
      synth &&
      bassed &&
      h.hold == null &&
      SynthBank.named(chosen[bankOf(h)].$1.name)?.growl != null;
  final cache = <String, Float32List>{}, tidy = <String, Float32List>{};
  final heard = <String, ({double semis, bool saturated})>{};
  // Banks whose heard-tail correction hit its limit (see heardSemisCheck)
  // on a hit that plays the bar's note (not a riff or roll note).
  final saturated = <int>{};
  Float32List kickFor(KickHit h) {
    final bank = bankOf(h);
    final k = chosen[bank];
    final note = (a0.key.root + h.step + 12) % 12;
    final semis =
        kickSemis(
          kickPc: k.$3,
          notePc: note,
          pitchShift: pitchShift,
          h: h,
          homePc: a0.key.root,
        ) +
        cents / 100;
    // Synthesized on its note: nothing is re-pitched, tidied or corrected.
    if (synth) {
      final b = SynthBank.named(k.$1.name)!;
      // A growl of the second engine is shaped by where the hit falls and
      // how long it rings; a held one keeps the kick its hold is made of.
      final shape = shaped && b.growl != null && h.hold == null
          ? growlShape(
              t: h.t,
              maxLen: h.maxLen,
              gate: h.gate,
              beat: kickBeat,
              beats: a.beats,
              downbeat: a.downbeat,
              beatSec: a.beatSec,
            )
          : -1;
      // (By its name: a pool can hold one bank more than once. The grid
      // and the rate are the render's own.)
      // (Under the Studio finish each hit plays one of a few takes.)
      final sounds = note + pitchShift + cents / 100;
      final id = striker.id(b, h, semis, sounds, shape: shape);
      final dry = cache.putIfAbsent(
        id,
        () => striker.strike(b, h, semis, sounds, shape: shape),
      );
      if (shape < 0 || !bassed) return dry;
      // Its bass lasts as long as the hit is heard.
      final frames = h.maxLen > 0
          ? ((h.skip + h.maxLen) * zaagSampleRate).round()
          : 0;
      return cache.putIfAbsent(
        '$id:bass:$frames',
        () => withGrowlBass(
          dry,
          zaagSampleRate,
          hz: b.hz(semis),
          beat: kickBeat,
          frames: frames,
        ),
      );
    }
    Float32List prepared(double s) => cache.putIfAbsent(
      '$bank:${s.toStringAsFixed(3)}',
      () => prepareKick(k.$2, s),
    );
    final pc = k.$3;
    // Its ring tidied to fit the note it plays (see [tidyKick]).
    final plays =
        ((note + h.rise + h.shift + pitchShift.round()) % 12 + 12) % 12;
    // (A long zaag kick's ring is its sound: left as it is.)
    Float32List tidied(double s) => pc == null || k.$1.kind == KickKind.long
        ? prepared(s)
        : tidy.putIfAbsent(
            '$bank:${s.toStringAsFixed(3)}:$plays',
            () => tidyKick(
              prepared(s),
              zaagSampleRate,
              (i) => partialFits(a.key, plays, i),
            ),
          );
    // A riff note above F2 (only riffs go there, 12 or more up) is played
    // as tuned: its tail has rung out before the window [heardTailHz]
    // reads, which hears its last glide and pushed an octave riff a
    // semitone sharp.
    if (pc == null || pc + semis > kRiffTailSemis) return tidied(semis);
    final r = heard.putIfAbsent(
      '$bank:${semis.toStringAsFixed(3)}',
      () => heardSemisCheck(prepared, zaagSampleRate, kickBeat, pc, semis),
    );
    if (r.saturated && h.rise == 0) saturated.add(bank);
    return tidied(r.semis);
  }

  // The kicks that take long to make are struck beside each other before the
  // mix asks for them one by one: the hits go into the cache, the long ones
  // are kept here.
  var ahead = const <String, Float32List>{};
  Future<void> strikeAhead(ZaagPlan plan) async {
    final jobs = <String, StrikeAhead>{};
    for (final h in plan.hits) {
      final f = plan.flavorOf(h);
      if (f == null || !f.slow) continue;
      final k = chosen[bankOf(h)], b = SynthBank.named(k.$1.name);
      if (b?.flavor?.id != f.id) continue;
      final note = (a0.key.root + h.step + 12) % 12;
      final sounds = note + pitchShift + cents / 100;
      final semis =
          kickSemis(
            kickPc: k.$3,
            notePc: note,
            pitchShift: pitchShift,
            h: h,
            homePc: a0.key.root,
          ) +
          cents / 100;
      jobs[striker.id(b!, h, semis, sounds)] = (
        bank: k.$1.name,
        hit: h,
        semis: semis,
        note: sounds,
        frames: null,
      );
      if (h.hold == null || !plan.ownHold(h)) continue;
      final frames = (plan.asHeld(h).maxLen * zaagSampleRate).round();
      jobs[striker.heldId(b, h, sounds, frames)] = (
        bank: k.$1.name,
        hit: h,
        semis: semis,
        note: sounds,
        frames: frames,
      );
    }
    if (jobs.length < 4) return;
    ahead = await strikeBeside(striker, jobs);
    for (final e in ahead.entries) {
      if (jobs[e.key]!.frames == null) cache[e.key] = e.value;
    }
    ahead.removeWhere((id, _) => jobs[id]!.frames == null);
  }

  // The style's kick held (Long kick sound: Same as the kicks): P4's own,
  // one note that rings on; null for another engine (its played kick is held).
  Float32List? heldKick(KickHit h, double hz, int frames, double pulse) {
    if (!synth) return null;
    final note = (a0.key.root + h.step + 12) % 12;
    final b = SynthBank.named(chosen[bankOf(h)].$1.name)!;
    final sounds = note + pitchShift + cents / 100;
    if (ahead.isNotEmpty && b.flavor != null) {
      final made = ahead[striker.heldId(b, h, sounds, frames)];
      // (A copy: it is set to the level of its kick.)
      if (made != null) return Float32List.fromList(made);
    }
    return striker.held(b, h, hz, sounds, frames);
  }

  // The note a long kick holds: the one [kickFor] tunes the hit to.
  double holdNote(KickHit h) {
    final pc = chosen[bankOf(h)].$3;
    final note = (a0.key.root + h.step + 12) % 12;
    return holdHz(
      kickPc: pc,
      semis:
          kickSemis(
            kickPc: pc,
            notePc: note,
            pitchShift: pitchShift,
            h: h,
            homePc: a0.key.root,
          ) +
          cents / 100,
      notePc: note + h.rise + h.shift + pitchShift,
      cents: cents,
    );
  }

  step('Placing the kicks', 0.65);
  // The kick each style with several of them plays: what the song is like
  // decides, and what the last edits of it had. (For all of those styles, so
  // the editor plans a part that is switched to one as the next render will.
  // The song itself is only listened to where one plays.)
  var flavorPicks = <String, FlavorPick>{};
  final mine = synth ? DesignRegistry.all(designs) : const <OwnKick>[];
  if (o.ownPools || mine.isNotEmpty) {
    final played = {
      for (final s in [
        o,
        ...mix,
        ?joinedStyle(o, styleLib),
        for (final name in editStyleNames(ed)) ?styleFrom(styleLib, name, o),
      ])
        ?o.ownKickOf(s),
    };
    final facts = played.isEmpty
        ? songFacts(a, tp.kickRatio)
        : songFactsOf(music, zaagSampleRate, a, tp.kickRatio);
    for (final own in [if (o.ownPools) ...o.styleKicks, ...mine]) {
      final chosen = own == mainOwn && own.has(o.kickFlavor)
          ? o.kickFlavor
          : kAutoFlavor;
      final was = picks[own.voice];
      // (Another one picked since: planKicks puts it in, as in the editor.)
      flavorPicks[own.voice] =
          was ??
          pickFlavor(
            own,
            facts,
            take: take,
            laid: true,
            recent: recentPicks[own.voice] ?? const [],
            chosen: chosen,
          );
    }
  }
  final plan = planKicks(
    a,
    tp.kickRatio,
    o,
    banks: mainPool.length,
    otherBanks: {for (final e in otherPools.entries) e.key: e.value.length},
    mix: mix,
    edits: ed,
    take: take,
    styleLib: styleLib,
    dj: djFrame?.edges,
    picks: flavorPicks,
  );
  flavorPicks = {...flavorPicks, ...plan.picks};
  // --- Sound FX (zaag_sfx) ---
  SfxRun? sfxRun;
  if (sfx != null && !sfx.isEmpty) {
    step('Adding the sound FX', 0.67);
    sfxRun = await prepareSfx(
      ffmpeg: ffmpeg,
      job: sfx,
      plan: plan,
      a: a,
      o: o,
      take: take,
      sr: zaagSampleRate,
      onPid: onPid,
    );
  }
  // --- end Sound FX ---
  // A song with kicks of its own: levelled under the edit's (see
  // zaag_own_kick.dart), so two kicks don't sound on every beat.
  tameOwnKicks(music, zaagSampleRate, plan.kickSections, a.beatSec, part: sung);
  // The remix parts go into the song itself, so the mix treats them as
  // part of it (ducked, filtered and silenced with it).
  // They go in after the copy for the editor's live sound is taken: the
  // editor shows them and plays them over that itself, as they are
  // changed. The notes the user added play with them, and without them.
  RemixParts? remixPlan;
  Float32List? melodyTrack;
  final melodyRms = remixSongRms(music, zaagSampleRate, plan);
  final melodyCents = a.tuningCents + a.shiftCents;
  if (o.remixParts) {
    step('Adding the remix parts', 0.68);
    remixPlan = planRemixParts(
      music,
      zaagSampleRate,
      a,
      plan,
      arrangeStyle(o.style),
      seed: takeSeed(a, take),
      cents: melodyCents,
      writing: o.melodyWriting,
      asked: o.remixSound != RemixSound.auto,
      bigLeads: o.newHard,
      sirens: o.moreUptempo,
    );
  }
  if (remixPlan != null || (ed?.melody.added.isNotEmpty ?? false)) {
    if (remixPlan == null) step('Adding your melody', 0.68);
    final play = melodyHits(
      melodyNotes(
        remixPlan?.hits ?? const [],
        (ed?.melody ?? MelodyEdits.none).near(remixPlan?.hits ?? const []),
        o.remixSound,
        blockStarts(a),
        end: a.duration,
      ),
    );
    if (play.isNotEmpty) {
      melodyTrack = buildRemixTrack(
        RemixParts(play, remixPlan?.slices ?? const [], melodyRms, melodyCents),
        music.length ~/ 2,
        zaagSampleRate,
        clean: o.tidyMix,
        drops: [for (final s in plan.kickSections) s.start],
        beat: a.beatSec,
        synth: o.synthTone,
        style: arrangeStyle(o.style),
        seed: takeSeed(a, take),
      );
    }
  }
  // DJ mode's transitions on the song: echo-outs into breaks, filter-ins,
  // width rides and loop rolls into drops (see [djTransitions]).
  for (final x in [
    if (o.djMode) ...[music, ?sung],
  ]) {
    djTransitions(
      x,
      zaagSampleRate,
      parts: plan.kickSections,
      beat: a.beatSec,
      rolls: [
        for (var i = 0; i < plan.buildKinds.length; i++)
          if (const {
            BuildStyle.short,
            BuildStyle.roll,
            BuildStyle.long,
          }.contains(plan.buildKinds[i]))
            plan.buildDrops[i],
      ],
      outroFrom: djFrame == null ? null : a.barStart(djFrame.edges.outroFrom),
    );
  }
  // The same, and the drop swelling up before it, where the thinker put the song
  // together. (The loop rolls only in a remix.)
  final cutHere = o.djMode || plannedBlocks(a, o) == null
      ? null
      : SongCut.of(a.cut);
  if (cutHere != null) {
    final remixed = remixes(o);
    for (final x in [music, ?sung]) {
      djTransitions(
        x,
        zaagSampleRate,
        parts: plan.kickSections,
        beat: a.beatSec,
        rolls: [
          if (remixed)
            for (final (i, k) in plan.buildKinds.indexed)
              if (const {
                BuildStyle.short,
                BuildStyle.roll,
                BuildStyle.long,
              }.contains(k))
                plan.buildDrops[i],
        ],
      );
    }
    // (The swells are the song's: a cloud of its notes, nobody sings it.)
    final roles = cutHere.roles;
    addSwells(
      music,
      zaagSampleRate,
      [
        for (final d in plan.dropTimes)
          if (d > 16 * a.beatSec)
            (
              drop: d,
              sec:
                  4 *
                  a.beatSec *
                  (() {
                    var b = 0;
                    while (b < a.bars && a.barStart(b) < d - 0.05) {
                      b++;
                    }
                    var n = 0;
                    while (n < 8 &&
                        n < b &&
                        roles[b - 1 - n] == PieceRole.build) {
                      n++;
                    }
                    return n == 0 ? 2 : n;
                  })(),
            ),
      ],
      beat: a.beatSec,
      seed: takeSeed(a, take),
    );
  }
  // The song the voice is part of (to find it again in the finished mix).
  final songMiddle = sung == null || bed == null ? null : middleOf(music);
  if (voiceOf != null) {
    if (sung == null || songMiddle == null || a.cut != voiceOf) {
      throw StateError('The voice does not fit this edit.');
    }
    step('Placing the voice in the edit', 0.7);
    await saveLiveVoice(
      ffmpeg,
      bed!,
      File(bed).existsSync()
          ? voiceInMix(
              sung,
              songMiddle,
              await decodeFile(
                ffmpeg,
                bed,
                sr: zaagSampleRate,
                channels: 2,
                onPid: onPid,
              ),
            )
          : sung,
      onPid: onPid,
    );
    throw const _VoiceDone();
  }
  // (Without a melody it is the edit itself but for the last steps: it is made
  // beside it then, see [renderZaag].)
  final beside = melodyTrack == null && bedBeside(plan);
  final bedMusic = bed == null
      ? null
      : beside
      ? music
      : Float32List.fromList(music);
  // The singing, to play it over the kicks (a quarter of a second's work,
  // and the mix never fails for it), without the melodies that come next.
  SongVoice? line;
  // (Also where the song steps back under the kicks: the singing must not.)
  if (plan.hits.isNotEmpty &&
      (VoiceLift.of(plan, o) != null ||
          plan.hits.any((h) => plan.flavorOf(h)?.mix.shapesSong ?? false))) {
    try {
      line = findVoice(music);
    } catch (_) {}
  }
  // The app's own effects (see zaag_auto_fx.dart): where the user has not had
  // them in the editor yet. Not on a set for DJs, whose bars stay plain, nor on
  // two songs, where they could not be taken out.
  StudioEdits? given;
  if (o.autoFx &&
      !o.djMode &&
      second == null &&
      (ed == null || (ed.studio.given == null && ed.studio.isEmpty))) {
    try {
      final who = line ?? findVoice(music);
      final kit = songKitParts(music, zaagSampleRate, [
        for (var b = 0; b < a.bars; b++)
          if (plan.kickSections.any(
            (s) =>
                s.start < a.barStart(b) + .05 &&
                s.end > a.barStart(b + 1) - .05,
          ))
            Section(a.barStart(b), a.barStart(b + 1)),
      ]);
      given = autoStudio(
        plan,
        a,
        o,
        seed: takeSeed(a, take),
        facts: SongFacts(
          claps: kit.backbeat,
          hats: kit.hats,
          sounds: sfxRun != null,
          sung: (t0, t1) {
            var sum = 0.0, n = 0;
            for (var t = t0; t < t1; t += .05) {
              sum += who.sungAt((t * zaagSampleRate).round());
              n++;
            }
            return n == 0 ? 0 : sum / n;
          },
        ),
      );
    } catch (_) {
      // (An edit without them is better than none.)
    }
  }
  // The mixer: what goes into the mix the second time (see [MixTape]).
  final tracks = TrackLevels(ed?.mix ?? MixEdits.none, split: sung != null);
  final studio = given ?? ed?.studio ?? StudioEdits.none;
  final voiceApart = tracks.voiceApart || (sung != null && studio.needsVoice);
  ({Float32List music, SongVoice? line, MixLevels levels})? turned;
  bool changes(MixTrack t) => !tracks.isPlain(t) || studio.touches(t);
  if (changes(MixTrack.kicks) ||
      changes(MixTrack.song) ||
      changes(MixTrack.vocals) ||
      (melodyTrack != null && changes(MixTrack.melody))) {
    turned = turnTracks(
      tracks,
      EditBeats(a),
      zaagSampleRate,
      song: music,
      voice: voiceApart ? sung : null,
      melody: melodyTrack,
      line: line,
      studio: studio,
      beat: a.beatSec,
    );
  }
  if (melodyTrack != null) {
    for (var i = 0; i < music.length; i++) {
      music[i] += melodyTrack[i];
    }
  }
  // How loud the song is in the kick parts before the mix (for the level
  // the editor plays the melody at over its live sound).
  double kickPartsRms(Float32List x) {
    var sum = 0.0, n = 0;
    for (final s in plan.kickSections) {
      final f0 = (s.start * zaagSampleRate).round().clamp(0, x.length ~/ 2);
      final f1 = (s.end * zaagSampleRate).round().clamp(0, x.length ~/ 2);
      for (var i = f0; i < f1; i += 5) {
        final m = 0.5 * (x[2 * i] + x[2 * i + 1]);
        sum += m * m;
        n++;
      }
    }
    return n == 0 ? 0 : math.sqrt(sum / n);
  }

  final bedInRms = bedMusic == null || remixPlan == null
      ? 0.0
      : kickPartsRms(bedMusic);
  final bedInTop = bedMusic == null
      ? 0.0
      : remixTopRms(bedMusic, zaagSampleRate, plan);
  double? melodyGain, ownGain;
  final percOf = plan.perc.isEmpty
      ? null
      : percKit(sr: zaagSampleRate, semitones: pitchShift - pitchShift.round());
  step('Mixing and mastering', 0.7);
  if (synth) await strikeAhead(plan);
  // The same without the kicks, for the editor's live sound, where it is not
  // made beside the edit: mixed once more (the song's level, duck and master as
  // in the edit). First, as it tells how far the song has to come up for its kicks:
  // without the melodies, so that notes in one drop don't push the song back
  // there. A failure only leaves the editor without it.
  SongLift? songLift;
  Float32List? bedMixed;
  if (bedMusic != null && !beside) {
    try {
      songLift = renderZaag(
        bedMusic,
        zaagSampleRate,
        plan,
        kickFor,
        o,
        noteHz: holdNote,
        heldKick: heldKick,
        bassOf: ownBass,
        adaptiveMix: adaptiveMix,
        byHand: cutHere != null,
        percFor: percOf,
        // --- Sound FX (zaag_sfx) ---
        sfx: sfxRun?.layer,
        // --- end Sound FX ---
        bed: true,
        voice: line,
      ).songLift;
      bedMixed = bedMusic;
    } on ZaagJobError {
      rethrow;
    } catch (_) {}
  }
  RenderStats mixed(
    Float32List x, {
    SongVoice? voice,
    MixLevels? levels,
    void Function(Float32List bed)? onBed,
  }) => renderZaag(
    x,
    zaagSampleRate,
    plan,
    kickFor,
    o,
    noteHz: holdNote,
    heldKick: heldKick,
    bassOf: ownBass,
    adaptiveMix: adaptiveMix,
    // The percussion is synthesised (tuned in the planner to the key the
    // song plays in; "sped up" adds its fractional shift), the studio and
    // metal kits' recorded (played as they are).
    byHand: cutHere != null,
    percFor: percOf,
    // --- Sound FX (zaag_sfx) ---
    sfx: sfxRun?.layer,
    // --- end Sound FX ---
    voice: voice,
    songLift: songLift,
    onBed: onBed,
    levels: levels,
  );
  RenderStats plain() => mixed(
    music,
    voice: line,
    onBed: bed == null || !beside ? null : (x) => bedMixed = x,
  );
  final RenderStats stats;
  if (turned == null) {
    stats = plain();
  } else {
    final tape = MixTape(), t = turned;
    stats = tape.record(plain);
    step('Mixing your volumes', 0.8);
    tape.replay(() => mixed(t.music, voice: t.line, levels: t.levels));
  }
  final bedDone = bedMixed;
  // The finished mix heard once more: breaks that fell away come up again.
  if (cutHere != null) {
    liftBreaks(
      music,
      zaagSampleRate,
      stats.frames,
      plan.kickSections,
      also: [?bedDone, ?turned?.music],
    );
  }
  // (From here on the edit is the one with its volumes.)
  final over = StudioTop.of(studio);
  final untouched = (turned == null && over == null) || bedDone == null
      ? null
      : turned == null
      ? Float32List.fromList(music)
      : music;
  if (turned != null) music = turned.music;
  // What the Studio lays over it all.
  if (over != null) {
    step('Adding your sounds and effects', 0.85);
    over.play(
      music,
      StudioBand(
        beats: EditBeats(a),
        beat: a.beatSec,
        root: a.key.root,
        cents: melodyCents,
        sr: zaagSampleRate,
        files: await loadStudioFiles(ffmpeg, studio, soundDir, zaagSampleRate),
      ),
      tracks,
    );
  }
  // (stats.frames: the ending may trim the edit.)
  final usedBanks = {for (final h in plan.hits) bankOf(h)};
  final notes = {for (final h in plan.hits) h.step}.length;
  final first = chosen.first.$3;
  final semis = first == null
      ? pitchShift
      : kickTuning(first, a0.key.root, pitchShift);

  step('Saving', 0.9);
  var levelFix = 1.0;
  final base = input
      .split(RegExp(r'[\\/]'))
      .last
      .replaceAll(RegExp(r'\.[^.]+$'), '');
  // Saved next to the output first, then put in its place: a remake
  // overwrites the edit only once the new one is complete.
  final tmp = '$output.part.mp3';
  Future<void> save() => encodeFile(
    ffmpeg,
    Float32List.sublistView(music, 0, stats.frames * 2),
    zaagSampleRate,
    tmp,
    title: tag.isEmpty ? '$base (Zaag Edit)' : '$base ($tag Zaag Edit)',
    metadataFrom: input,
    onPid: onPid,
  );
  await save();
  // MP3 encoding can push loud, dense mixes over 0 dBFS between samples.
  // Measure the saved file and, if needed, turn it down and save again.
  final peak = await measureTruePeak(ffmpeg, tmp, onPid: onPid);
  // (Kick and song pressed into one stand at the ceiling all the time: a
  // single peak must not cost all of the drop a decibel. They stay under 0,
  // that is all, with some room for what the second save changes.)
  // (The same for a clap or a boom that was put in: it must not turn the
  // whole song down.)
  final pressed = stats.pressDb > 0 || over != null;
  if (peak != null && peak > (pressed ? -0.2 : -0.5)) {
    step('Saving (level fix)', 0.95);
    final g = math.pow(10, ((pressed ? -0.6 : -0.8) - peak) / 20).toDouble();
    levelFix = g;
    for (var i = 0; i < music.length; i++) {
      music[i] *= g;
    }
    await save();
  }
  if (replaceOutput) replaceWithPart(output);
  // The live sound, at the edit's level.
  String? bedMade;
  if (bed != null && bedDone != null) {
    step('Getting the editor\'s live sound ready', 0.96);
    dropLiveExtras(bed);
    try {
      if (levelFix != 1) {
        for (final x in [bedDone, ?untouched]) {
          for (var i = 0; i < x.length; i++) {
            x[i] *= levelFix;
          }
        }
      }
      if (bedInRms > 0) {
        melodyGain = (kickPartsRms(bedDone) / bedInRms).clamp(0.05, 8.0);
      }
      if (bedInTop > 0) {
        ownGain = (remixTopRms(bedDone, zaagSampleRate, plan) / bedInTop).clamp(
          0.05,
          8.0,
        );
      }
      File(bed).parent.createSync(recursive: true);
      final part = '$bed.part.mp3';
      await encodeFile(
        ffmpeg,
        Float32List.sublistView(
          bedDone,
          0,
          math.min(bedDone.length, stats.frames * 2),
        ),
        zaagSampleRate,
        part,
        onPid: onPid,
      );
      final old = File(bed);
      if (old.existsSync()) old.deleteSync();
      File(part).renameSync(bed);
      bedMade = bed;
      // What the live sound needs for the mixer.
      if (untouched != null) {
        await encodeFile(
          ffmpeg,
          Float32List.sublistView(untouched, 0, stats.frames * 2),
          zaagSampleRate,
          livePlainFor(bed),
          onPid: onPid,
        );
      }
      if (sung != null && songMiddle != null) {
        try {
          await saveLiveVoice(
            ffmpeg,
            bed,
            Float32List.sublistView(
              voiceInMix(sung, songMiddle, bedDone),
              0,
              math.min(sung.length, stats.frames * 2),
            ),
            onPid: onPid,
          );
        } on ZaagJobError {
          rethrow;
        } catch (_) {
          // (It can still be placed when it is asked for.)
        }
      }
    } on ZaagJobError {
      rethrow;
    } catch (_) {
      bedMade = null;
    }
  }
  // Output loudness for the editor's waveform.
  final envelope = loudnessDb(
    music,
    zaagSampleRate,
    stats.frames,
    step: ZaagResult.envelopeStep,
  );
  // What the editor plays melody notes with, as they are rendered here.
  final melodyBase = {
    'rms': melodyRms,
    'cents': melodyCents,
    // (Only with a live file, which leaves the melody out.)
    if (bedMade != null && ownGain != null) 'gain': ownGain,
    'beat': a.beatSec,
    // (The mixer played the singing at its own volume.)
    if (turned != null && voiceApart) 'voice': true,
    // (The tidy mix's cleaner reverb.)
    if (o.tidyMix) ...{
      'clean': true,
      'drops': [for (final s in plan.kickSections) s.start],
    },
    // (How the synths are built.)
    if (o.synthTone != SynthTone.classic) ...{
      'synth': o.synthTone.name,
      'style': arrangeStyle(o.style),
      'seed': takeSeed(a, take),
    },
  };
  step('Done', 1);
  return ZaagResult(
    output: output,
    bed: bedMade,
    songBpm: a0.bpm,
    kickBpm: tp.kickBpm(a0.bpm),
    speed: tp.speed,
    atempo: tp.stretches ? tp.atempo : 1,
    songSemitones: tp.semitones,
    kicksPerBeat: tp.kicksPerBeat,
    key: a.key.toString(),
    kickName: [
      for (final b in usedBanks.toList()..sort()) chosen[b].$1.name,
    ].join(" / "),
    kickNotes: math.max(1, notes),
    kickSemitones: semis,
    kickTunings: [
      for (final b in usedBanks.toList()..sort())
        KickTuneInfo(
          chosen[b].$1.name,
          chosen[b].$3 == null
              ? null
              : kickTuning(chosen[b].$3!, a0.key.root, pitchShift),
        ),
    ],
    kickCents: cents,
    kickCentsSource: kickCents.source.name,
    kickTuneSaturated: saturated.intersection(usedBanks).length,
    sections: plan.kickSections.length,
    drops: plan.dropTimes.length,
    pauses: plan.pauses.length,
    seconds: watch.elapsedMilliseconds / 1000,
    stats: stats,
    kickTimes: [for (final h in plan.hits) h.t],
    steadyTempo: a.steady,
    beatLock: a.beatLock,
    lockOnHalf: a.lockOnHalf,
    input: input,
    analysis: {
      ...a.toJson(),
      // (Where the mixable intro and outro are, for the editor's plan.)
      if (djFrame != null) 'djEdges': djFrame.edges.toJson(),
    },
    options: settings.toJson(),
    mix: [for (final m in mix) m.toJson()],
    banks: mainPool.length,
    otherBanks: {
      for (final e in otherPools.entries) e.key.name: e.value.length,
    },
    bankNames: [for (final c in chosen) c.$1.name],
    envelope: envelope,
    editsJson: (given == null ? ed : ed?.withStudio(given))?.toJson(),
    autoFx: given?.toJson(),
    editsIgnored: edits != null && ed == null,
    take: take,
    picks: flavorPicks,
    perBar: tp.perBar,
    style: styleLabel,
    tag: tag,
    songKey: a0.key.toString(),
    bpmHint: bpmHint,
    notes: [
      if (cutHere != null) cutHere.note,
      ...planNotes(plan, a, o),
      if (sung == null &&
          ((ed?.mix.needsVoice ?? false) || (ed?.studio.needsVoice ?? false)))
        'Mixer: the singing is not split from this song, so it plays at the '
            'volume and with the effects of the song',
      ...twoNotes,
      if (stats.songDembow)
        'Percussion: the song has its own dembow snare, so the added snare '
            'plays ${(-kSongDembowCutDb).round()} dB lower',
      if (stats.songKit case final k?)
        // (A kit without claps or hats has none to turn down.)
        if ([
              if (k.backbeat && plan.perc.any((h) => h.voice.backbeat))
                'claps or snares',
              if (k.hats && plan.perc.any((h) => h.voice.hat)) 'hats',
            ]
            case final both when both.isNotEmpty)
          'Percussion: the song has its own ${both.join(' and ')} '
              'in the drops, so the kit plays its own '
              '${(-kSongKitCutDb).round()} dB lower there',
      // --- Sound FX (zaag_sfx) ---
      ...?sfx?.notes,
      ...?sfxRun?.notes,
      // --- end Sound FX ---
    ],
    // --- Sound FX (zaag_sfx) ---
    sfxHits: [for (final h in sfxRun?.mixedHits ?? const []) h.toJson()],
    // --- end Sound FX ---
    remix: remixPlan == null
        ? null
        : {
            'notes': [for (final h in remixPlan.hits) h.toJson()],
            // (The chops they play, for the editor.)
            'slices': [for (final x in remixPlan.slices) sliceToJson(x)],
            ...melodyBase,
            // (As it always was: over the whole song's level.)
            if (bedMade != null && melodyGain != null) 'gain': melodyGain,
          },
    melodyBase: {...melodyBase, if (second != null) 'two': true},
  );
}

/// Where the edit saved as [output] keeps its sound without the kicks (the
/// editor's live sound): a file per edit in the temp folder, replaced by
/// every remake.
String liveBedFor(String output, {String? dir}) {
  var h = 0x811c9dc5;
  for (final c in output.toLowerCase().codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  final sep = Platform.pathSeparator;
  return '${dir ?? liveBedDir()}$sep'
      '${h.toRadixString(16).padLeft(8, '0')}.mp3';
}

/// Where the editor saves what it plays live for the edit at [output]:
/// next to it, as "name (Live).ext".
String liveExportFor(String output) {
  final dot = output.lastIndexOf('.');
  final slash = output.lastIndexOf(RegExp(r'[\\/]'));
  return dot > slash + 1
      ? '${output.substring(0, dot)} (Live)${output.substring(dot)}'
      : '$output (Live).mp3';
}

/// Where the editor's live sound files are kept.
String liveBedDir() {
  final sep = Platform.pathSeparator;
  return '${Directory.systemTemp.path}${sep}ViPER4Windows${sep}live';
}

/// Deletes the live sound files in [dir] not written for [days] days
/// (edits nobody opened since).
void cleanLiveBeds(String dir, {int days = 7, DateTime? now}) {
  try {
    final d = Directory(dir);
    if (!d.existsSync()) return;
    final before = (now ?? DateTime.now()).subtract(Duration(days: days));
    for (final f in d.listSync()) {
      if (f is! File) continue;
      final path = f.path.toLowerCase();
      if (!const ['.mp3', '.flac', '.env'].any(path.endsWith)) continue;
      try {
        if (f.lastModifiedSync().isBefore(before)) f.deleteSync();
      } catch (_) {
        // in use: next time
      }
    }
  } catch (_) {
    // nothing to clean
  }
}

/// Runs [runZaagify] on a background isolate. Top-level on purpose: a
/// closure made inside a ZaagService method would carry the service (and,
/// through its listeners, the whole widget tree) into the isolate message,
/// which can't be sent. Only plain values cross over, both ways: progress
/// comes back as [step, fraction] lists on [progress], the result as a
/// plain map (see [zaagResultToMap]). [onStart] gets the isolate (to kill
/// it if it does not stop), [onControl] a port to send 'cancel' to (the job
/// then stops its ffmpeg processes, also one still starting, and ends),
/// [onPid] the ffmpeg processes it runs. The edit is left at
/// `[output].part.mp3`: the caller puts it in place ([replaceWithPart]). A
/// failure comes back as a [ZaagJobError].
Future<ZaagResult> runZaagifyInBackground({
  required String ffmpeg,
  required String input,
  required String output,
  required List<ZaagKick> kicks,
  required ZaagOptions options,
  List<ZaagOptions> mix = const [],
  required SendPort progress,
  Map<String, dynamic>? edits,
  int take = 0,
  double? bpmHint,
  String styleLabel = '',
  String tag = '',
  String? bed,
  SecondSong? second,
  void Function(Isolate job)? onStart,
  void Function(SendPort control)? onControl,
  PidReport? onPid,
  // --- Sound FX (zaag_sfx) ---
  SfxJob? sfx,
  // --- end Sound FX ---
  FlavorPicks picks = const {},
  Map<String, List<FlavorPick>> recentPicks = const {},
  // The voice taken out of the song; [voiceOf] as in [runZaagify].
  String? voice,
  String? voiceOf,
  String? soundDir,
}) async {
  // (With copies of all kicks of the user's: the job knows none of them.)
  DesignRegistry.use(options.designs);
  final designs = designsOf(
    options,
    mix: mix,
    edits: edits == null ? null : ZaagEdits.fromJson(edits),
  );
  final args = <String, Object?>{
    'ffmpeg': ffmpeg,
    'input': input,
    'output': output,
    'bed': bed,
    'kicks': [
      for (final k in kicks) [k.path, k.name, k.keyPc, k.builtIn],
    ],
    'options': {...options.toJson(), 'designs': ?designs?.toJson()},
    'mix': [for (final m in mix) m.toJson()],
    'edits': edits,
    'take': take,
    'bpmHint': bpmHint,
    'styleLabel': styleLabel,
    'tag': tag,
    // --- Sound FX (zaag_sfx) ---
    'sfx': sfx?.toJson(),
    // --- end Sound FX ---
    'second': second?.toJson(),
    'voice': voice,
    'voiceOf': voiceOf,
    'soundDir': soundDir,
    'picks': picksToJson(picks),
    'recentPicks': {
      for (final e in recentPicks.entries)
        e.key: [for (final p in e.value) p.toJson()],
    },
  };
  final port = ReceivePort();
  final done = Completer<ZaagResult>();
  // One port for everything, so the isolate's exit (null, always its last
  // message) comes after anything it sent before.
  port.listen((m) {
    if (done.isCompleted) return;
    if (m == null) {
      done.completeError(
        const ZaagJobError(
          'The job stopped before it was done.',
          'the isolate exited',
        ),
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
          done.complete(zaagResultFromMap(m[1] as Map));
        case 'voice':
          done.completeError(const _VoiceDone());
        case 'error':
          done.completeError(ZaagJobError(m[1] as String, m[2] as String));
        default:
          // An uncaught error: [error, stack trace] (onError).
          done.completeError(
            ZaagJobError(
              friendlyError('${m[0]}'),
              '${m[0]}\n${m.length > 1 ? m[1] : ''}',
            ),
          );
      }
    }
  });
  try {
    final job = await Isolate.spawn(
      _zaagJob,
      [port.sendPort, args],
      onExit: port.sendPort,
      onError: port.sendPort,
    );
    onStart?.call(job);
    return await done.future;
  } finally {
    port.close();
  }
}

/// The background job (see [runZaagifyInBackground]).
Future<void> _zaagJob(List<Object?> message) async {
  final send = message[0] as SendPort;
  final a = message[1] as Map;
  // A cancel stops the ffmpeg processes running now, and one that is still
  // starting as soon as it has started; the job then fails and ends. (A
  // process is only known once Process.start is back, so killing the
  // isolate outright could miss one.)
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
  final ZaagResult r;
  try {
    r = await runZaagify(
      ffmpeg: a['ffmpeg'] as String,
      input: a['input'] as String,
      output: a['output'] as String,
      bed: a['bed'] as String?,
      soundDir: a['soundDir'] as String?,
      kicks: [
        for (final k in a['kicks'] as List)
          ZaagKick(
            k[0] as String,
            k[1] as String,
            k[2] as int?,
            builtIn: k[3] as bool,
          ),
      ],
      o: ZaagOptions.fromJson(a['options'] as Map),
      mix: [for (final m in a['mix'] as List) ZaagOptions.fromJson(m as Map)],
      progress: (s, f) => send.send(['step', s, f]),
      edits: _editsFrom((a['edits'] as Map?)?.cast<String, dynamic>()),
      take: a['take'] as int,
      bpmHint: a['bpmHint'] as double?,
      styleLabel: a['styleLabel'] as String,
      tag: a['tag'] as String,
      second: SecondSong.fromJson(a['second']),
      voice: a['voice'] as String?,
      voiceOf: a['voiceOf'] as String?,
      picks: picksFromJson(a['picks']),
      recentPicks: {
        for (final e in (a['recentPicks'] as Map).entries)
          e.key as String: [
            for (final p in e.value as List) ?FlavorPick.fromJson(p),
          ],
      },
      onPid: (pid, running) {
        if (running) {
          live.add(pid);
        } else {
          live.remove(pid);
        }
        if (stop) {
          // Started after the cancel came, or stopped by it.
          if (running) kill(pid);
          live.remove(pid);
          throw const ZaagJobError('Cancelled');
        }
        send.send(['pid', pid, running]);
      },
      replaceOutput: false,
      // --- Sound FX (zaag_sfx) ---
      sfx: SfxJob.fromJson(a['sfx']),
      // --- end Sound FX ---
    );
  } on _VoiceDone {
    control.close();
    Isolate.exit(send, ['voice']);
  } catch (e) {
    control.close();
    // Ends at once: a stopped process's pipes can't keep it running.
    Isolate.exit(send, ['error', friendlyError(e), '$e']);
  }
  control.close();
  Isolate.exit(send, ['done', zaagResultToMap(r)]);
}

/// A failed job: [message] for the user, [details] for the log.
class ZaagJobError implements Exception {
  final String message;
  final String details;
  const ZaagJobError(this.message, [this.details = '']);

  @override
  String toString() => details.isEmpty ? message : details;
}

/// What went wrong, in words the user can act on.
String friendlyError(Object e) {
  if (e is ZaagJobError) return e.message;
  final msg = switch (e) {
    StateError(:final message) => message,
    FileSystemException(:final message, :final osError) =>
      osError == null ? message : '$message: ${osError.message}',
    ProcessException(:final message) => message,
    _ => '$e',
  }.trim();
  final code = switch (e) {
    FileSystemException(:final osError) => osError?.errorCode,
    ProcessException(:final errorCode) => errorCode,
    OSError(:final errorCode) => errorCode,
    _ => null,
  };
  final low = msg.toLowerCase();
  // Already in plain words.
  if (low.contains('too short') || low.startsWith('add kicks first')) {
    return msg;
  }
  // Windows error 2: the file isn't there (here: ffmpeg itself).
  if (low.contains('ffmpeg is missing') ||
      (e is ProcessException && (code == 2 || code == 3))) {
    return 'ffmpeg is missing (reinstall ViPER4Windows).';
  }
  // Windows error 112: the disk is full.
  if (code == 112 ||
      low.contains('no space left') ||
      low.contains('not enough space') ||
      low.contains('disk is full')) {
    return 'The disk is full. Free some space and try again.';
  }
  // Windows error 32: another program has the file open.
  if (code == 32 ||
      low.contains('used by another process') ||
      low.contains('could not replace the edit')) {
    return 'The file is in use by another program (a music player?). Close '
        'it there and try again.';
  }
  final read = RegExp(r'^Could not read the file "(.*?)"').firstMatch(msg);
  if (read != null) {
    return 'Could not read "${read[1]}": it may be damaged, or not a sound '
        'file.';
  }
  if (low.startsWith('could not read the file') ||
      (e is FileSystemException && code == 2)) {
    return 'Could not read the file: it may be missing, damaged, or not a '
        'sound file.';
  }
  final short = msg.endsWith('.') ? msg.substring(0, msg.length - 1) : msg;
  return 'Something went wrong: $short. Details are in the log.';
}

/// [r] as plain values, to cross from the background job (and maybe, one
/// day, to be saved).
Map<String, dynamic> zaagResultToMap(ZaagResult r) {
  final s = r.stats;
  return {
    'output': r.output,
    'bed': r.bed,
    'songBpm': r.songBpm,
    'kickBpm': r.kickBpm,
    'speed': r.speed,
    'atempo': r.atempo,
    'songSemitones': r.songSemitones,
    'kicksPerBeat': r.kicksPerBeat,
    'key': r.key,
    'kickName': r.kickName,
    'kickSemitones': r.kickSemitones,
    'kickNotes': r.kickNotes,
    'sections': r.sections,
    'drops': r.drops,
    'pauses': r.pauses,
    'seconds': r.seconds,
    'stats': {
      'musicGainDb': s.musicGainDb,
      'songUpDb': s.songUpDb,
      'songUps': [
        for (final x in s.songUps) [x.start, x.end, x.db],
      ],
      'voiceUpDb': s.voiceUpDb,
      'pressDb': s.pressDb,
      'masterGainDb': s.masterGainDb,
      'maxReductionDb': s.maxReductionDb,
      'outRmsDb': s.outRmsDb,
      'outPeak': s.outPeak,
      'oldKickVsSongDb': s.oldKickVsSongDb,
      'vocalVsKickDb': s.vocalVsKickDb,
      'frames': s.frames,
      'hits': s.hits,
      'kickHitVsMusicK': s.kickHitVsMusicK,
      'onHitVoiceDb': s.onHitVoiceDb,
      'onHitBassDb': s.onHitBassDb,
      'bassSteps': s.bassSteps,
      'limOnHitDb': s.limOnHitDb,
      'punchDb': s.punchDb,
      'restGapLu': s.restGapLu,
      'hpHz': s.hpHz,
      'bassResidueDb': s.bassResidueDb,
      'bodyLossDb': s.bodyLossDb,
      'carveDb': s.carveDb,
      'kickCorrDb': s.kickCorrDb,
      'masterTrimDb': s.masterTrimDb,
      'restCorrDb': s.restCorrDb,
      'rawHitK': s.rawHitK,
      'rawVoiceDb': s.rawVoiceDb,
      'rawResidueDb': s.rawResidueDb,
      'rawRestGapLu': s.rawRestGapLu,
      'kickTrackDb': s.kickTrackDb,
      'restSpanCorrDb': s.restSpanCorrDb,
      'kickDowns': [
        for (final x in s.kickDowns) [x.start, x.end, x.db],
      ],
      'bankTrimDb': s.bankTrimDb,
    },
    'notes': r.notes,
    'kickTimes': r.kickTimes,
    'steadyTempo': r.steadyTempo,
    'alignShiftMs': r.alignShiftMs,
    'beatLock': r.beatLock,
    'lockOnHalf': r.lockOnHalf,
    'input': r.input,
    'analysis': r.analysis,
    'options': r.options,
    'mix': r.mix,
    'banks': r.banks,
    'otherBanks': r.otherBanks,
    'bankNames': r.bankNames,
    'envelope': r.envelope,
    'editsJson': r.editsJson,
    'editsIgnored': r.editsIgnored,
    'take': r.take,
    'picks': picksToJson(r.picks),
    'perBar': r.perBar,
    'style': r.style,
    'tag': r.tag,
    'songKey': r.songKey,
    'bpmHint': r.bpmHint,
    // --- Sound FX (zaag_sfx) ---
    'sfxHits': r.sfxHits,
    // --- end Sound FX ---
    if (r.remix != null) 'remix': r.remix,
    if (r.melodyBase != null) 'melodyBase': r.melodyBase,
    if (r.autoFx != null) 'autoFx': r.autoFx,
    'kickTunings': [for (final k in r.kickTunings) k.toJson()],
    'kickCents': r.kickCents,
    'kickCentsSource': r.kickCentsSource,
    'kickTuneSaturated': r.kickTuneSaturated,
  };
}

/// The result [zaagResultToMap] made [m] from.
ZaagResult zaagResultFromMap(Map m) {
  double d(Map j, String k) => (j[k] as num).toDouble();
  List<double> ds(Object? v) => [
    for (final x in v as List? ?? const []) (x as num).toDouble(),
  ];
  Map<String, dynamic>? map(Object? v) =>
      v == null ? null : Map<String, dynamic>.from(v as Map);
  final s = m['stats'] as Map;
  return ZaagResult(
    output: m['output'] as String,
    bed: m['bed'] as String?,
    songBpm: d(m, 'songBpm'),
    kickBpm: d(m, 'kickBpm'),
    speed: d(m, 'speed'),
    atempo: d(m, 'atempo'),
    songSemitones: d(m, 'songSemitones'),
    kicksPerBeat: m['kicksPerBeat'] as int,
    key: m['key'] as String,
    kickName: m['kickName'] as String,
    kickSemitones: d(m, 'kickSemitones'),
    kickNotes: m['kickNotes'] as int,
    sections: m['sections'] as int,
    drops: m['drops'] as int,
    pauses: m['pauses'] as int,
    seconds: d(m, 'seconds'),
    stats: RenderStats(
      d(s, 'musicGainDb'),
      d(s, 'masterGainDb'),
      d(s, 'maxReductionDb'),
      d(s, 'outRmsDb'),
      d(s, 'outPeak'),
      oldKickVsSongDb: d(s, 'oldKickVsSongDb'),
      vocalVsKickDb: d(s, 'vocalVsKickDb'),
      frames: s['frames'] as int,
      hits: s['hits'] as int,
      kickHitVsMusicK: d(s, 'kickHitVsMusicK'),
      onHitVoiceDb: d(s, 'onHitVoiceDb'),
      onHitBassDb: d(s, 'onHitBassDb'),
      bassSteps: s['bassSteps'] as int? ?? 0,
      limOnHitDb: d(s, 'limOnHitDb'),
      punchDb: d(s, 'punchDb'),
      restGapLu: d(s, 'restGapLu'),
      hpHz: d(s, 'hpHz'),
      bassResidueDb: d(s, 'bassResidueDb'),
      bodyLossDb: d(s, 'bodyLossDb'),
      carveDb: d(s, 'carveDb'),
      kickCorrDb: d(s, 'kickCorrDb'),
      masterTrimDb: d(s, 'masterTrimDb'),
      restCorrDb: d(s, 'restCorrDb'),
      rawHitK: d(s, 'rawHitK'),
      rawVoiceDb: d(s, 'rawVoiceDb'),
      rawResidueDb: d(s, 'rawResidueDb'),
      rawRestGapLu: d(s, 'rawRestGapLu'),
      kickTrackDb: d(s, 'kickTrackDb'),
      restSpanCorrDb: ds(s['restSpanCorrDb']),
      kickDowns: [
        for (final x in s['kickDowns'] as List? ?? const [])
          if (ds(x) case [final a, final b, final db])
            (start: a, end: b, db: db),
      ],
      bankTrimDb: ds(s['bankTrimDb']),
      songUpDb: (s['songUpDb'] as num?)?.toDouble() ?? 0,
      voiceUpDb: (s['voiceUpDb'] as num?)?.toDouble() ?? 0,
      pressDb: (s['pressDb'] as num?)?.toDouble() ?? 0,
      songUps: [
        for (final x in s['songUps'] as List? ?? const [])
          if (ds(x) case [final a, final b, final db])
            (start: a, end: b, db: db),
      ],
    ),
    notes: [for (final x in m['notes'] as List? ?? const []) '$x'],
    kickTimes: ds(m['kickTimes']),
    steadyTempo: m['steadyTempo'] as bool,
    alignShiftMs: d(m, 'alignShiftMs'),
    beatLock: d(m, 'beatLock'),
    lockOnHalf: d(m, 'lockOnHalf'),
    input: m['input'] as String,
    analysis: map(m['analysis']),
    options: map(m['options']),
    mix: [for (final x in m['mix'] as List? ?? const []) map(x)!],
    banks: m['banks'] as int,
    otherBanks: {
      for (final e in (m['otherBanks'] as Map? ?? const {}).entries)
        e.key as String: e.value as int,
    },
    bankNames: [for (final x in m['bankNames'] as List? ?? const []) '$x'],
    envelope: ds(m['envelope']),
    editsJson: map(m['editsJson']),
    editsIgnored: m['editsIgnored'] as bool,
    take: m['take'] as int,
    picks: picksFromJson(m['picks']),
    perBar: m['perBar'] as int,
    style: m['style'] as String,
    tag: m['tag'] as String,
    songKey: m['songKey'] as String,
    bpmHint: (m['bpmHint'] as num?)?.toDouble(),
    // --- Sound FX (zaag_sfx) ---
    sfxHits: [
      for (final x in m['sfxHits'] is List ? m['sfxHits'] as List : const [])
        if (x is Map) Map<String, dynamic>.from(x),
    ],
    // --- end Sound FX ---
    remix: m['remix'] is Map
        ? Map<String, dynamic>.from(m['remix'] as Map)
        : null,
    melodyBase: m['melodyBase'] is Map
        ? Map<String, dynamic>.from(m['melodyBase'] as Map)
        : null,
    autoFx: m['autoFx'] is Map
        ? Map<String, dynamic>.from(m['autoFx'] as Map)
        : null,
    kickTunings: [
      for (final x
          in m['kickTunings'] is List ? m['kickTunings'] as List : const [])
        if (x is Map) KickTuneInfo.fromJson(x),
    ],
    kickCents: (m['kickCents'] as num?)?.toDouble() ?? 0,
    kickCentsSource: m['kickCentsSource'] as String? ?? 'harmony',
    kickTuneSaturated: (m['kickTuneSaturated'] as num?)?.toInt() ?? 0,
  );
}

ZaagEdits? _editsFrom(Map<String, dynamic>? j) {
  if (j == null) return null;
  try {
    return ZaagEdits.fromJson(j);
  } on FormatException {
    return null;
  }
}

// ---------------------------------------------------------------- service

/// What a kick of the user's that plays alone took the place of.
typedef _BeforeKick = ({
  Map<String, dynamic> options,
  List<String> mix,
  bool mixOn,
  String userStyle,
});

/// Settings, the kick library and running jobs for the Zaagify page.
class ZaagService extends ChangeNotifier {
  ZaagService._();
  static final ZaagService instance = ZaagService._();

  ZaagOptions options = ZaagOptions(randomize: Randomize.some)
    ..kickFinish = KickFinish.studio
    ..dropMoves = DropMoves.on
    ..stepUp = StepUp.beforeDrops
    ..melodyWriting = MelodyWriting.written
    ..landing = Landing.home
    ..shortKicks = ShortKicks.tight
    ..highZaag = HighZaag.auto
    ..kickChops = KickChops.some
    ..holdMix = HoldMix.steady
    ..longKrach = kMainLongKrach
    ..shape = SongShape.auto
    ..closer = true
    ..beatCare = true
    ..ownFrench = true
    ..newHard = true
    ..newMixUp = true
    ..newUptempo = true
    ..moreUptempo = true
    ..shortBreaks = true
    ..smoothVolume = true
    ..autoFx = true
    ..latinPhrases = true
    ..extraGallops = kMainExtraGallops;
  String kickChoice = 'auto'; // 'auto' or a kick path
  List<ZaagKick> kicks = const [];

  /// Kicks that come with the app ("Kick 01 G#.wav": the note at the end).
  String builtInDir = '$_appDir\\kicks';

  /// The user's own sounds: a plain folder they can open and fill
  /// themselves; "Add sounds…" copies files into it.
  String libraryDir =
      '${Platform.environment['USERPROFILE']}\\Music\\Zaagify Kicks';

  /// Auto picks from the built-in kicks too (else only the user's).
  bool useBuiltIn = true;

  /// Other styles that take turns with the current one, part by part
  /// (preset names; empty = one style for the whole song).
  List<String> styleMix = [];

  /// The "Mix styles" switch: on, the style buttons add styles to the mix;
  /// off, one style at a time.
  bool _mixOn = false;
  bool get mixOn => _mixOn || styleMix.isNotEmpty;
  void setMixOn(bool on) {
    _mixOn = on;
    if (!on) styleMix.clear();
    save();
    notifyListeners();
  }

  /// Tempos the user gave for songs whose beat was read wrong (song path
  /// -> BPM), the oldest first; at most [maxBpmHints].
  Map<String, double> bpmHints = {};
  static const maxBpmHints = 200;

  /// The kicks the edits of a song had while the app has run, by song and
  /// style, the latest last: the next Zaagify of it takes another one (see
  /// [pickFlavor]).
  final Map<String, Map<String, List<FlavorPick>>> pickHistory = {};
  static const maxPickHistory = 12;

  void _rememberPicks(ZaagResult r) {
    final all = pickHistory.putIfAbsent(r.input, () => {});
    final styles = {
      for (final m in [?r.options, ...r.mix]) m['style'],
    };
    for (final MapEntry(key: voice, value: pick) in r.picks.entries) {
      if (!styles.contains(voice)) continue;
      final list = all.putIfAbsent(voice, () => []);
      // (A Remake of the last edit is the same one again; in another style
      // it is one more kick the user has heard.)
      if (remaking && list.isNotEmpty && list.last.id == pick.id) continue;
      list.add(pick);
      if (list.length > maxPickHistory) list.removeAt(0);
    }
  }

  bool busy = false;
  String step = '';
  double progress = 0;
  String? error;
  String? input; // the song being (or last) zaagified

  /// The song chosen on the page: nothing is made of it until Zaagify!.
  String? picked;

  void pickSong(String path) {
    if (busy) return;
    picked = path;
    if (secondPicked == path) secondPicked = null;
    error = null;
    if (step == 'Cancelled') step = '';
    notifyListeners();
  }

  /// A two-song remix: song B, chosen on the page (song A is [picked]),
  /// and how many drops each plays.
  String? secondPicked;
  bool twoFull = false;
  TwoSongJoin twoJoin = TwoSongJoin.backToBack;

  void setTwoJoin(TwoSongJoin v) {
    if (busy) return;
    twoJoin = v;
    notifyListeners();
  }

  String? _madeSecond;

  void pickSecond(String path) {
    if (busy || path == picked) return;
    secondPicked = path;
    error = null;
    notifyListeners();
  }

  void clearSecond() {
    if (busy) return;
    secondPicked = null;
    notifyListeners();
  }

  /// Song B leads instead (its key and first drop come first).
  void swapSongs() {
    final b = secondPicked;
    if (busy || b == null || picked == null) return;
    secondPicked = picked;
    picked = b;
    notifyListeners();
  }

  void setTwoFull(bool v) {
    if (busy) return;
    twoFull = v;
    notifyListeners();
  }

  /// Whether the last edit was made from the chosen song (the next one is
  /// then a new take of it).
  bool get pickedIsMade =>
      picked != null &&
      picked == input &&
      secondPicked == _madeSecond &&
      result != null;

  /// Makes the edit of the chosen song from scratch: a new take every time,
  /// without the editor's changes (they are kept under its Versions).
  Future<void> zaagifyPicked() async {
    final song = picked;
    if (song != null) await zaagify(song);
  }

  /// Whether there are changes a new take of the chosen song can keep (a
  /// two-song remix takes none).
  bool get canKeepChanges =>
      pickedIsMade && secondPicked == null && hasEdits.value;

  /// A new take of the chosen song that keeps the editor's changes.
  Future<void> zaagifyWithChanges() async {
    final song = picked;
    if (song != null) await zaagify(song, keepEdits: canKeepChanges);
  }

  /// The ffmpeg that does the decoding and encoding (tests point it at the
  /// installed one).
  String ffmpegPath = bundledFfmpeg;
  ZaagResult? result;
  bool _loaded = false;

  /// Where the settings are kept (tests point it at a temp file so they
  /// never touch the real one).
  String settingsPath =
      '${Platform.environment['APPDATA']}\\ViPER4Windows\\zaag.json';
  File get _file => File(settingsPath);

  // --- Sound FX (zaag_sfx) ---
  /// The sound FX the user added (saved under 'sfx', apart from the style
  /// options).
  SfxSettings sfx = SfxSettings();

  /// Zaagify's own copies of the sound FX files (tests point it at a temp
  /// folder).
  /// The sounds of their own that the user put in songs in the Studio.
  String get studioSounds => '$sfxDir\\Studio';

  String sfxDir =
      '${Platform.environment['APPDATA']}\\ViPER4Windows\\Zaagify SFX';

  /// Changes the sound FX with [fn], then saves and tells the page.
  void updateSfx(void Function(SfxSettings s) fn) {
    fn(sfx);
    save();
    notifyListeners();
  }
  // --- end Sound FX ---

  /// Reads the settings once ([force]: again, for tests).
  void load({bool force = false}) {
    if (_loaded && !force) return;
    _loaded = true;
    try {
      // (Someone new begins with the easy view, and with a style: the first.)
      if (!_file.existsSync()) {
        editorEasy = true;
        if (options.style.isEmpty) options = ZaagOptions.fromJson(_asItComes);
      }
      if (_file.existsSync()) {
        final j =
            jsonDecode(_file.readAsStringSync().replaceFirst('﻿', '')) as Map;
        // --- Sound FX (zaag_sfx) ---
        sfx = SfxSettings.fromJson(j['sfx']);
        // --- end Sound FX ---
        options = ZaagOptions.fromJson(
          withLongKrach(
            withExtraGallops(
              withV36(
                withLongKicks(
                  withStylePerc(
                    withTekkGroove(
                      withHighNotes(
                        withFastTempo(j['options'] as Map? ?? const {}),
                        current: _highCurrent(j),
                      ),
                      current: _tekkCurrent(j),
                    ),
                    current: _percCurrent(j),
                  ),
                ),
              ),
            ),
          ),
        );
        // (Screech was the default before the long kicks could be the
        // kick itself: settings from then move to it once.)
        if (j['longSoundV'] != kLongSoundVersion &&
            options.longSound == LongSound.screech) {
          options.longSound = kMainLongSound;
        }
        kickChoice = j['kick'] as String? ?? 'auto';
        useBuiltIn = j['useBuiltIn'] as bool? ?? true;
        final vol = j['editorVolume'];
        editorVolume = vol is num && vol.isFinite
            ? vol.toDouble().clamp(0.0, 1.0)
            : 1.0;
        editorSnapToScale = j['editorSnapToScale'] as bool? ?? true;
        editorEasy = j['editorEasy'] as bool? ?? true;
        editorLive = j['editorLive'] as bool? ?? true;
        editorPiano = PianoPrefs.fromJson(j['editorPiano']);
        editorWindow = switch (j['editorWindow']) {
          [final num x, final num y, final num w, final num h] => (
            x: x.toDouble(),
            y: y.toDouble(),
            w: w.toDouble(),
            h: h.toDouble(),
          ),
          _ => null,
        };
        tuneAdvanced = j['tuneAdvanced'] as bool? ?? false;
        tuneMore = j['tuneMore'] as bool? ?? false;
        _highLent = j['highLent'] == true && options.highZaag == HighZaag.some;
        tuneWide = j['tuneWide'] as bool? ?? false;
        if (j['kicksAway'] case final List l) {
          kicksAway = l.whereType<String>().toSet();
        }
        if (j['tuneOpen'] case final List l) {
          tuneOpen = l.whereType<String>().toSet();
        }
        styleMix = [
          for (final s in (j['styleMix'] as List? ?? const []))
            if (s is String && presetNamed(s) != null) s,
        ];
        _mixOn = j['mixOn'] as bool? ?? false;
        bpmHints = {
          for (final e in (j['bpmHints'] as Map? ?? const {}).entries)
            if (e.key is String && e.value is num && (e.value as num) > 0)
              e.key as String: (e.value as num).toDouble(),
        };
        _trimHints();
        userStyles = [
          for (final u in (j['userStyles'] as List? ?? const []))
            ?UserStyle.fromJson(u),
        ].take(maxUserStyles).toList();
        var picked = j['userStyle'];
        // A saved style with a built-in style's name (one added since, as
        // 'Latin zaag') gets a name of its own: the two would share a file
        // tag, and it could never be saved again under its old name.
        var renamed = false;
        for (final u in userStyles) {
          if (!_builtInName(u.name)) continue;
          final base = u.name.trim();
          String name(int i) {
            final tail = i == 1 ? ' (mine)' : ' (mine $i)';
            final room = 40 - tail.length;
            return '${base.length > room ? base.substring(0, room).trimRight() : base}$tail';
          }

          var i = 1;
          while (_builtInName(name(i)) ||
              userStyles.any(
                (o) =>
                    !identical(o, u) &&
                    o.name.toLowerCase() == name(i).toLowerCase(),
              )) {
            i++;
          }
          if (picked == u.name) picked = name(i);
          u.name = name(i);
          renamed = true;
        }
        userStyle = userStyles.any((u) => u.name == picked)
            ? picked as String
            : '';
        _before = _taken = null;
        if (j['beforeKick'] case {
          'options': final Map o,
          'mix': final List mix,
          'mixOn': final bool on,
          'userStyle': final String user,
          'taken': final Map taken,
        }) {
          _before = (
            options: o.cast<String, dynamic>(),
            mix: [
              for (final s in mix)
                if (s is String && presetNamed(s) != null) s,
            ],
            mixOn: on,
            userStyle: user,
          );
          _taken = taken.cast<String, dynamic>();
        }
        if (renamed) save();
      }
    } catch (e) {
      _log.error('load zaag.json failed: ${redactPaths('$e')}');
    }
    scanKicks();
  }

  void save() {
    try {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          'percV': kPercVersion,
          'highV': kHighVersion,
          'tekkV': kTekkVersion,
          'options': withExtras(options.toJson()),
          'longSoundV': kLongSoundVersion,
          'kick': kickChoice,
          'useBuiltIn': useBuiltIn,
          'editorVolume': editorVolume,
          'editorSnapToScale': editorSnapToScale,
          'editorEasy': editorEasy,
          'editorLive': editorLive,
          'editorPiano': editorPiano.toJson(),
          if (editorWindow case final p?) 'editorWindow': [p.x, p.y, p.w, p.h],
          'tuneAdvanced': tuneAdvanced,
          'tuneMore': tuneMore,
          if (_highLent) 'highLent': true,
          'tuneWide': tuneWide,
          'tuneOpen': [...tuneOpen],
          if (kicksAway.isNotEmpty) 'kicksAway': [...kicksAway],
          'styleMix': styleMix,
          'mixOn': _mixOn,
          'bpmHints': bpmHints,
          'userStyles': [for (final u in userStyles) u.toJson()],
          'userStyle': userStyle,
          if (_before case final b?
              when _taken != null && kickUsed?.mode == DesignMode.only)
            'beforeKick': {
              'options': b.options,
              'mix': b.mix,
              'mixOn': b.mixOn,
              'userStyle': b.userStyle,
              'taken': _taken!..remove('designs'),
            },
          // --- Sound FX (zaag_sfx) ---
          'sfx': sfx.toJson(),
          // --- end Sound FX ---
        }),
      );
    } catch (e) {
      _log.error('save zaag.json failed: ${redactPaths('$e')}');
    }
  }

  /// Keeps the newest [maxBpmHints] tempo fixes.
  void _trimHints() {
    while (bpmHints.length > maxBpmHints) {
      bpmHints.remove(bpmHints.keys.first);
    }
  }

  /// Remembers that [song] is at [bpm] (null: forget it); the beat is read
  /// near that tempo from the next zaagify on.
  void setBpmHint(String song, double? bpm) {
    bpmHints.remove(song);
    if (bpm != null && bpm > 0) bpmHints[song] = bpm;
    _trimHints();
    save();
    notifyListeners();
  }

  /// Fixes [song]'s tempo (null: back to the beat finder's own) and makes
  /// the edit again. The editor's changes are reset: they were made on the
  /// old beat grid. The fix is kept only when that edit is made: a
  /// cancelled or failed job leaves the tempo fixes as they were.
  Future<void> retempo(String song, double? bpm) async {
    if (busy) return;
    final hints = Map.of(bpmHints);
    final before = result;
    setBpmHint(song, bpm);
    await zaagify(song);
    final r = result;
    if (r == null || identical(r, before) || error != null) {
      bpmHints = hints;
      save();
      notifyListeners();
    }
  }

  void update(void Function(ZaagOptions o) fn) => _change(() => fn(options));

  /// The same for an answer of Simple tuning: High notes it turns down are
  /// only for the style that is picked now.
  void updateSimple(void Function(ZaagOptions o) fn) =>
      _change(() => fn(options), lends: true);

  /// The options as [json] says.
  void replaceOptions(Map<String, dynamic> json) =>
      _change(() => options = ZaagOptions.fromJson(json));

  /// High notes (which go with every style) were turned down to Sometimes by
  /// an answer or a saved style, not by the user's own pick: the next style
  /// brings them back.
  bool _highLent = false;

  void _change(void Function() change, {bool lends = false}) {
    final high = options.highZaag;
    change();
    if (options.highZaag != high) {
      _highLent = lends && _full(high) && options.highZaag == HighZaag.some;
    }
    save();
    notifyListeners();
  }

  static bool _full(HighZaag h) => h == HighZaag.auto || h == HighZaag.lots;

  void _highBack() {
    if (_highLent && options.highZaag == HighZaag.some) {
      options.highZaag = HighZaag.auto;
    }
    _highLent = false;
  }

  static const _audioExt = {'.wav', '.flac', '.mp3', '.aif', '.aiff', '.ogg'};

  static bool _isAudio(String path) {
    final lower = path.toLowerCase();
    final dot = lower.lastIndexOf('.');
    return dot >= 0 && _audioExt.contains(lower.substring(dot));
  }

  static List<ZaagKick> _scan(String dir, {required bool builtIn}) {
    final found = <ZaagKick>[];
    if (!Directory(dir).existsSync()) return found;
    try {
      for (final f in Directory(dir).listSync(recursive: true)) {
        if (f is! File || !_isAudio(f.path)) continue;
        final name = Uri.decodeComponent(
          f.uri.pathSegments.last,
        ).replaceAll(RegExp(r'\.[^.]+$'), '');
        found.add(ZaagKick(f.path, name, keyFromName(name), builtIn: builtIn));
      }
    } catch (e) {
      _log.error('scan kicks failed: ${redactPaths('$e')}');
    }
    found.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return found;
  }

  /// The user's sounds first, then the built-in kicks.
  void scanKicks() {
    kicks = [
      ..._scan(libraryDir, builtIn: false),
      ..._scan(builtInDir, builtIn: true),
    ];
    if (kickChoice != 'auto' && !kicks.any((k) => k.path == kickChoice)) {
      kickChoice = 'auto';
    }
    notifyListeners();
  }

  List<ZaagKick> get builtInKicks => [
    for (final k in kicks)
      if (k.builtIn) k,
  ];
  List<ZaagKick> get myKicks => [
    for (final k in kicks)
      if (!k.builtIn) k,
  ];

  /// Copies [paths] (audio files) into the library; a name that is
  /// already there gets " (2)", " (3)"… Returns how many were added.
  int addSounds(Iterable<String> paths) {
    var added = 0;
    try {
      Directory(libraryDir).createSync(recursive: true);
      for (final p in paths) {
        if (!_isAudio(p) || !File(p).existsSync()) continue;
        final file = p.split(RegExp(r'[\\/]')).last;
        final dot = file.lastIndexOf('.');
        final base = file.substring(0, dot);
        final ext = file.substring(dot);
        var dest = '$libraryDir\\$file';
        for (var n = 2; File(dest).existsSync(); n++) {
          dest = '$libraryDir\\$base ($n)$ext';
        }
        File(p).copySync(dest);
        added++;
      }
    } catch (e) {
      _log.error('add sounds: ${redactPaths('$e')}');
      error = 'Could not add the sounds: $e';
    }
    scanKicks();
    return added;
  }

  /// Copies every audio file under [dir] (subfolders too) into the library.
  int addFolder(String dir) {
    final files = <String>[];
    try {
      for (final f in Directory(dir).listSync(recursive: true)) {
        if (f is File && _isAudio(f.path)) files.add(f.path);
      }
    } catch (e) {
      _log.error('add folder: ${redactPaths('$e')}');
    }
    return addSounds(files);
  }

  /// Deletes one of the user's sounds (only ever inside the library).
  void removeKick(String path) {
    final lib = libraryDir.toLowerCase();
    if (!path.toLowerCase().startsWith('$lib\\')) return;
    try {
      File(path).deleteSync();
    } catch (e) {
      _log.error('remove kick: ${redactPaths('$e')}');
    }
    if (kickChoice == path) kickChoice = 'auto';
    scanKicks();
    save();
  }

  void openLibrary() {
    try {
      Directory(libraryDir).createSync(recursive: true);
      Process.start('explorer.exe', [libraryDir]);
    } catch (e) {
      _log.error('open library: ${redactPaths('$e')}');
    }
  }

  void setUseBuiltIn(bool v) {
    useBuiltIn = v;
    save();
    notifyListeners();
  }

  void setKick(String choice) {
    kickChoice = choice;
    save();
    notifyListeners();
  }

  /// What Auto picks from: the user's kicks (those named like kicks, or all
  /// of them if none are) plus the built-in ones when allowed.
  List<ZaagKick> get _kicksForJob {
    if (kickChoice != 'auto') {
      return kicks.where((k) => k.path == kickChoice).toList();
    }
    final mine = myKicks;
    final named = mine.where((k) => k.looksLikeKick).toList();
    return [
      ...(named.isNotEmpty ? named : mine),
      if (useBuiltIn || mine.isEmpty) ...builtInKicks,
    ];
  }

  // ---------------------------------------------------------- style mix

  /// Adds or removes a style from the mix (kept in click order).
  void toggleMix(String preset) {
    if (styleMix.contains(preset)) {
      styleMix.remove(preset);
    } else {
      styleMix.add(preset);
    }
    save();
    notifyListeners();
  }

  // ---------------------------------------------------- the user's kicks

  /// The kick or collection of the user's that the settings play, and how;
  /// null: none.
  DesignUse? get kickUsed =>
      options.designs?.mode == null ? null : options.designs;

  /// The id of it ('': none).
  String get kickUsedId => splitRef(kickUsed?.ref)?.id ?? '';

  /// Plays the kick or collection [u] (full copies of it, with its way: what
  /// KickLibrary.use gives) in what is made from now on.
  void useKick(DesignUse u) {
    final mode = u.mode;
    if (mode == null) return;
    DesignRegistry.use(u);
    final p = presetNamed(ownStyleName(u.ref));
    if (p == null) return;
    if (mode == DesignMode.only) {
      if (kickUsed?.mode != DesignMode.only) {
        _before = (
          options: options.toJson()..remove('designs'),
          mix: [...styleMix],
          mixOn: _mixOn,
          userStyle: userStyle,
        );
      }
      // (Every kick of the song: nothing takes turns with it.)
      styleMix = [];
      _mixOn = false;
      applyPreset(p);
      _taken = options.toJson();
      return save();
    }
    _backToStyle();
    update((o) {
      o.designs = u;
      // (Recorded kicks have none of the user's among them.)
      if (o.kickSourceUsed != KickSource.synth) o.kickSource = KickSource.synth;
    });
  }

  /// The style and its settings from before a kick of the user's took every
  /// kick of the song, and the settings as that left them; null: not known.
  _BeforeKick? _before;
  Map<String, dynamic>? _taken;

  /// A kick of the user's that plays alone makes room for the style there was
  /// before it, as it was set (what was changed since stays changed). Where
  /// nobody knows that one, for the style it is like.
  void _backToStyle() {
    if (kickUsed?.mode != DesignMode.only) return;
    final was = _before, taken = _taken;
    _before = _taken = null;
    if (was == null || taken == null) {
      final like = DesignRegistry.soundsLike(options.style);
      return applyPreset(presetNamed(like) ?? zaagPresets.first);
    }
    final now = options.toJson();
    bool same(String k) => jsonEncode(now[k]) == jsonEncode(taken[k]);
    final back = {
      for (final k in {...was.options.keys, ...now.keys})
        if (k != 'designs')
          k: k == 'style' || same(k) ? was.options[k] : now[k],
    }..removeWhere((k, v) => v == null);
    styleMix = [...was.mix];
    _mixOn = was.mixOn;
    userStyle = userStyles.any((u) => u.name == was.userStyle)
        ? was.userStyle
        : '';
    replaceOptions(back);
  }

  /// The styles the edit plays, or would play without a kick of the user's
  /// that has taken all of it, as the user knows them: the main one first.
  List<String> get stylesOfMine {
    final was = kickUsed?.mode == DesignMode.only ? _before : null;
    if (was != null) {
      final style = was.options['style'] as String? ?? '';
      return [was.userStyle.isEmpty ? style : was.userStyle, ...was.mix];
    }
    final base = userStyle.isEmpty
        ? DesignRegistry.soundsLike(options.style)
        : userStyle;
    return [base, ...styleMix];
  }

  /// Back to the kicks of the style.
  void stopKick() {
    if (kickUsed == null) return;
    _backToStyle();
    update((o) => o.designs = null);
  }

  /// How much of the edit the user's kick gets, 0 to 1.
  void setKickShare(double share) {
    if (kickUsed == null) return;
    update((o) => o.designs = o.designs!.as(o.designs!.mode, share: share));
  }

  /// Plays [now], another version of the kick the settings play, in its place
  /// and in the same way. Everything else stays as it is set.
  void renewKick(DesignUse now) {
    final was = kickUsed;
    if (was == null) return;
    DesignRegistry.use(now);
    final name = ownStyleName(now.ref), old = options.style;
    if (DesignRegistry.own(name) == null) return;
    final next = now.as(was.mode, share: was.share);
    if (was.mode != DesignMode.only) {
      return update((o) => o.designs = next);
    }
    // (On a kick of another style now: that one's settings go with it.)
    if (DesignRegistry.soundsLike(name) != DesignRegistry.soundsLike(old)) {
      applyPreset(presetNamed(name)!);
      _taken = options.toJson();
      return save();
    }
    update(
      (o) => o
        ..style = name
        ..designs = next,
    );
  }

  /// The user's kicks and collections that are not to be shown on the page.
  Set<String> kicksAway = {};

  void setKickAway(String id, bool away) => _setView(
    () => kicksAway = away
        ? {...kicksAway, id}
        : {
            for (final x in kicksAway)
              if (x != id) x,
          },
  );

  // ------------------------------------------------------------ styles

  /// The user's own saved styles ("My styles"), at most [maxUserStyles].
  List<UserStyle> userStyles = [];
  static const maxUserStyles = 24;

  /// The saved style picked last ('' = a built-in one or none); it stays
  /// picked, shown as modified, when an option is changed afterwards.
  String userStyle = '';

  UserStyle? get activeUserStyle {
    for (final u in userStyles) {
      if (u.name == userStyle) return u;
    }
    return null;
  }

  /// Which style the current settings are (see [styleStateOf]).
  StyleState get styleState =>
      styleStateOf(options, styleMix, user: activeUserStyle);

  /// What the settings changed from that style, readable.
  List<String> get changesFromStyle =>
      styleChanges(options, styleState, user: activeUserStyle);

  /// Sets every option to [p]'s (and leaves the saved style picked before).
  void applyPreset(ZaagPreset p) {
    userStyle = '';
    _highBack();
    // The kicks' melody is picked next to the styles, not part of them;
    // nor is what the long kicks are made of.
    update((o) {
      final melody = o.melody, sound = o.longSound, source = o.kickSource;
      // (Nor is the engine that makes the synthesized kicks.)
      final engine = o.kickEngine, kick = o.kickSound, screech = o.screech;
      final finish = o.kickFinish, moves = o.dropMoves, up = o.stepUp;
      final writing = o.melodyWriting, landing = o.landing;
      final shortKicks = o.shortKicks;
      final high = o.highZaag, chops = o.kickChops, mix = o.holdMix;
      final shape = o.shape;
      final vowel = o.kickVowel;
      // (A kick of the user's that joins the styles joins this one too.)
      if (o.designs?.mode == DesignMode.only) o.designs = null;
      p.apply(o);
      o.melody = melody;
      o.longSound = sound;
      o.kickSource = source;
      o.kickEngine = engine;
      o.kickSound = kick;
      o.kickFinish = finish;
      o.kickVowel = vowel;
      o.dropMoves = moves;
      o.stepUp = up;
      o.melodyWriting = writing;
      o.landing = landing;
      o.shortKicks = shortKicks;
      o.highZaag = high;
      o.kickChops = chops;
      o.holdMix = mix;
      o.shape = shape;
      o.screech = screech;
    });
  }

  /// The options of the style the settings come from, as it was saved or
  /// comes (Uptempo's for settings of no style): what Simple tuning's
  /// "slower" and "faster" are measured from.
  ZaagOptions get styleBase =>
      activeUserStyle?.zaagOptions ??
      _presetOptions(presetNamed(styleState.base) ?? zaagPresets.first);

  /// Back to the style the settings come from, as it was saved or comes
  /// (a built-in style's mix stays).
  void resetStyle() {
    final u = activeUserStyle;
    if (u != null) return applyUserStyle(u);
    final p = presetNamed(styleState.base);
    if (p == null) return;
    _highBack();
    // (Also what a style leaves alone when it is picked, as Remix parts:
    // the settings are the style's again, not "modified".)
    final now = options.toJson();
    replaceOptions({
      if (options.designs?.mode != DesignMode.only) 'designs': now['designs'],
      ..._presetOptions(p).toJson(),
      for (final k in kAppWideOptions) k: now[k],
    });
  }

  /// Everything as it comes: the style's own settings (a saved style's mix
  /// too), and the app's for what goes with every style.
  void startOver() {
    final u = activeUserStyle;
    if (u != null) styleMix = _presetsOnly(u.styleMix);
    options = ZaagOptions.fromJson(_asItComes);
    // (Only a saved style's own: see [applyUserStyle].)
    _highLent = options.highZaag == HighZaag.some;
    save();
    notifyListeners();
  }

  /// Whether [startOver] would change nothing.
  bool get asItComes {
    final now = options.toJson();
    // (Written the same way: what the app leaves out is not another choice.)
    final want = ZaagOptions.fromJson(_asItComes).toJson();
    final u = activeUserStyle;
    return _sameOptions(now, want) &&
        jsonEncode(now['designs']) == jsonEncode(want['designs']) &&
        kAppWideOptions.every((k) => now[k] == want[k]) &&
        (u == null || listEquals(styleMix, _presetsOnly(u.styleMix)));
  }

  Map<String, dynamic> get _asItComes {
    // (What goes with every style is only a saved style's where it names it:
    // one from before says nothing about it.)
    final own = activeUserStyle?.options.keys ?? const <String>[];
    return withLongKrach(
      withExtraGallops(
        withV36({
          for (final e in withExtras(styleBase.toJson()).entries)
            if (!kAppWideOptions.contains(e.key) || own.contains(e.key))
              e.key: e.value,
        }),
      ),
    ).cast<String, dynamic>();
  }

  UserStyle? _userNamed(String name) {
    final n = name.trim().toLowerCase();
    for (final u in userStyles) {
      if (u.name.toLowerCase() == n) return u;
    }
    return null;
  }

  /// Whether [name] (any case) is a built-in style's, or 'Custom': what the
  /// file name says for settings of no style.
  static bool _builtInName(String name) {
    final n = name.trim().toLowerCase();
    return n == 'custom' || zaagPresets.any((p) => p.name.toLowerCase() == n);
  }

  /// Why [name] can't be a saved style's name, or null when it can.
  /// [renaming]: the style being renamed (its own name is fine).
  String? userStyleNameError(String name, {String? renaming}) {
    final n = name.trim();
    if (n.isEmpty) return 'Type a name.';
    if (n.length > 40) return 'At most 40 characters.';
    if (_builtInName(n)) return 'That name belongs to a built-in style.';
    final same = _userNamed(n);
    if (renaming != null) {
      if (same != null && same.name != renaming) {
        return 'You already have a style of that name.';
      }
    } else if (same == null && userStyles.length >= maxUserStyles) {
      return 'You have $maxUserStyles styles: delete one first.';
    }
    return null;
  }

  /// Saves the current settings and mix as the user's style [name] (one of
  /// that name is replaced) and picks it. The options keep the built-in
  /// style they come from, so the mix aims for its sound. Returns why it
  /// could not be saved, or null.
  String? saveUserStyle(String name) {
    final error = userStyleNameError(name);
    if (error != null) return error;
    final n = name.trim();
    final opts = withExtras(options.toJson());
    // Settings from before the style's name was kept: the style they match.
    if (presetNamed(options.style) == null) {
      opts['style'] = styleStateOf(options, const []).base;
    }
    final mix = _presetsOnly(styleMix);
    final old = _userNamed(n);
    if (old != null) {
      old
        ..name = n
        ..options = opts
        ..styleMix = mix;
    } else {
      userStyles.add(UserStyle(n, opts, mix));
    }
    userStyle = n;
    save();
    notifyListeners();
    return null;
  }

  /// Sets every option and the mix to [u]'s and picks it (an option that
  /// goes with every style and is newer than [u] stays as it is, see
  /// [kAppWideOptions]). Mixed-in styles
  /// that are no longer built in are left out.
  void applyUserStyle(UserStyle u) {
    u.styleMix = _presetsOnly(u.styleMix);
    _highBack();
    final high = options.highZaag;
    final now = options.toJson();
    options = ZaagOptions.fromJson({
      for (final k in kAppWideOptions)
        // (A style that doesn't name a kick vowel was saved with the usual
        // one: only another one is written.)
        if (k != 'kickVowel') k: now[k],
      ...u.options,
    });
    // (Its own "sometimes" doesn't go on to the next style.)
    _highLent = _full(high) && options.highZaag == HighZaag.some;
    styleMix = [...u.styleMix];
    userStyle = u.name;
    save();
    notifyListeners();
  }

  /// Renames a saved style; returns why it could not, or null.
  String? renameUserStyle(String from, String to) {
    final u = _userNamed(from);
    if (u == null) return 'That style is gone.';
    final error = userStyleNameError(to, renaming: u.name);
    if (error != null) return error;
    final oldTag = styleTag(styleState);
    if (userStyle == u.name) userStyle = to.trim();
    u.name = to.trim();
    // The edit made with this style keeps it under its new name, so a
    // remake still goes over the same file (only a changed style makes a
    // new one). Changed in place: the editor keeps its state.
    final r = result;
    if (r != null && u.name == userStyle && r.tag == oldTag) {
      final s = styleState;
      r
        ..tag = styleTag(s)
        ..style = styleDisplay(s);
    }
    save();
    notifyListeners();
    return null;
  }

  /// Removes a saved style (only from the list: the settings stay).
  void deleteUserStyle(String name) {
    userStyles.removeWhere((u) => u.name == name);
    if (userStyle == name) userStyle = '';
    save();
    notifyListeners();
  }

  /// Options for each kick part after the first (the current style): a
  /// switch-up style's own parts in the order of [take], else the mixed-in
  /// styles in turn.
  List<ZaagOptions> _stylesFor(int take) => options.switchUp
      ? switchUpStyles(options, take)
      : [
          for (final name in styleMix)
            if (presetNamed(name) case final p?) _presetOptions(p),
        ];

  /// "Song (Terror Zaag Edit).mp3" next to the song ([tag]: the style, see
  /// [styleTag]; empty gives "Song (Zaag Edit).mp3"), numbered so an
  /// earlier edit is never overwritten. Falls back to the Music folder
  /// when the song's folder can't be written (a read-only drive, Program
  /// Files…). The "Zaag Edit" stays in every name, so a search finds them.
  static String outputFor(String input, {String tag = ''}) {
    final slash = input.lastIndexOf(RegExp(r'[\\/]'));
    final name = input.substring(slash + 1);
    final dot = name.lastIndexOf('.');
    var base = dot > 0 ? name.substring(0, dot) : name;
    var dir = slash >= 0 ? input.substring(0, slash) : '.';
    if (!_writable(dir)) {
      dir = '${Platform.environment['USERPROFILE']}${r'\'}Music';
      Directory(dir).createSync(recursive: true);
    }
    const sep = r'\';
    String end(int n) =>
        ' (${tag.isEmpty ? '' : '$tag '}Zaag Edit${n > 1 ? ' $n' : ''}).mp3';
    // Long paths break in many programs: past [_maxPath] (with room for a
    // number), the tag goes first, then the song's name gets shorter.
    int over() => '$dir$sep$base${end(1)}'.length + 4 - _maxPath;
    if (over() > 0) tag = '';
    if (over() > 0) {
      base = base.substring(0, math.max(1, base.length - over())).trimRight();
    }
    var out = '$dir$sep$base${end(1)}';
    for (var n = 2; File(out).existsSync(); n++) {
      out = '$dir$sep$base${end(n)}';
    }
    return out;
  }

  /// The longest output path [outputFor] makes.
  static const _maxPath = 240;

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

  // ------------------------------------------------------------ editor

  /// The editor's changes for the current result (kept in memory only).
  ZaagEdits? get edits => _edits;
  ZaagEdits? _edits;
  set edits(ZaagEdits? e) {
    _edits = e;
    hasEdits.value = e != null && !e.isEmpty;
  }

  /// Whether the editor changed something ([edits] is not empty).
  final hasEdits = ValueNotifier<bool>(false);

  /// The editor is folded away.
  bool editorCollapsed = false;

  /// How loud the editor plays (0..1): its own playback only, never the
  /// file. Saved with the settings.
  double editorVolume = 1;

  /// Moving a kick up or down in the editor keeps it on its bar's key.
  bool editorSnapToScale = true;

  /// The editor shows its Simple view (the quick changes and the timeline)
  /// instead of the Studio. Saved with the settings; easy for settings
  /// from before it.
  bool editorEasy = false;

  /// Changes in the editor are heard at once (its live sound). Every edit
  /// is then also mixed without its kicks, which takes some seconds more;
  /// off, only Remake lets a change be heard. Saved with the settings.
  bool editorLive = true;

  /// The editor's keyboard: what was picked on it.
  PianoPrefs editorPiano = PianoPrefs();

  /// Where the editor's own window was (null: it was not open yet).
  ({double x, double y, double w, double h})? editorWindow;

  /// "Make it yours" shows every setting instead of the simple questions.
  bool tuneAdvanced = false;

  /// Its simple view shows the "More to play with" questions too.
  bool tuneMore = false;

  /// Its sliders go past the normal limits (see ZaagRange).
  bool tuneWide = false;

  /// Its groups that are open.
  Set<String> tuneOpen = {'speed', 'levels'};

  void setTuneAdvanced(bool v) => _setView(() => tuneAdvanced = v);
  void setTuneMore(bool v) => _setView(() => tuneMore = v);
  void setTuneWide(bool v) => _setView(() => tuneWide = v);
  void setTuneOpen(Set<String> v) => _setView(() => tuneOpen = v);

  void _setView(void Function() change) {
    change();
    save();
    notifyListeners();
  }

  /// The versions of edits the user kept.
  EditVersions get versions {
    final path = '${_file.parent.path}/zaag-versions.json';
    final v = _versions;
    return v != null && v.path == path ? v : _versions = EditVersions(path);
  }

  EditVersions? _versions;

  /// Where the live sound files go (null: the temp folder).
  String? liveDir;

  /// The running job re-renders the edit in place (the editor stays).
  bool remaking = false;

  /// A one-off note for the editor (e.g. changes were reset).
  String? editsNote;

  /// A one-off note after a new take that left the editor's changes out.
  String? freshNote;

  /// Keeps the changes [e] a new edit left out as a version, so they can be
  /// brought back; [on]: the render they were made on. Whether the edit shown
  /// now lists it.
  bool _keepLeftOut(ZaagEdits? e, ZaagResult? on) {
    if (e == null || e.isEmpty) return false;
    final now = jsonEncode(e.toJson());
    if (!versions.of(e).any((v) => jsonEncode(v.edits) == now)) {
      versions.add(
        e,
        DateTime.now(),
        kicks: on == null || on.input != e.input || on.analysis == null
            ? KeptKicks.none
            : KeptKicks.onRender(
                e,
                on.bankNames,
                Analysis.fromJson(on.analysis!),
                on.kickTimes,
              ),
        auto: true,
      );
    }
    final a = result?.analysis;
    return a != null &&
        e.fits(
          result!.input,
          blockStarts(Analysis.fromJson(a)).length,
          a['cut'] as String? ?? '',
        );
  }

  /// A one-off note after a remake (e.g. it was saved as a new file).
  String? remakeNote;

  // The running job, so it can be cancelled: its isolate, the port that
  // asks it to stop, the ffmpeg processes it has running, and when it is
  // over. [_saved]: the edit is in place, too late to cancel.
  Isolate? _job;
  SendPort? _control;
  Timer? _stopTimer;
  bool _stopNow = false;
  final _pids = <int>{};
  bool _cancelled = false;
  bool _saved = false;
  Completer<void>? _jobDone;

  /// How long a cancelled job may take to stop by itself (it sees the
  /// cancel when it next waits for ffmpeg) before it is stopped outright.
  static const _stopAfter = Duration(seconds: 1);

  static void _killPid(int pid) {
    try {
      Process.killPid(pid);
    } catch (_) {
      // already gone
    }
  }

  /// Stops the running job: the background work and its ffmpeg processes
  /// end, the half-saved file is deleted, and nothing else changes (a
  /// remake leaves the earlier file as it was: it is only replaced once
  /// the new one is complete, and then the job can't be cancelled any
  /// more). Returns when the job is over.
  Future<void> cancel() async {
    if (!busy) return;
    if (!_cancelled && !_saved) {
      _cancelled = true;
      step = 'Cancelling';
      notifyListeners();
      // The job stops its own processes (also one still starting) and
      // ends; one busy working out the mix is stopped outright after a
      // moment.
      _control?.send('cancel');
      _stopTimer = Timer(_stopAfter, () {
        _stopNow = true;
        _job?.kill(priority: Isolate.immediate);
      });
      // Only processes this job started and that are still running (an
      // ended one's id may already belong to another program).
      _pids.forEach(_killPid);
      _pids.clear();
    }
    await _jobDone?.future;
  }

  bool get canCancel => busy && !_cancelled && !_saved;

  /// An ffmpeg process of the job started ([running]) or ended. One whose
  /// start is reported after a cancel (the message was on its way) is
  /// stopped too.
  void _onJobPid(int pid, bool running) {
    if (!running) {
      _pids.remove(pid);
    } else if (_cancelled) {
      _killPid(pid);
    } else {
      _pids.add(pid);
    }
  }

  /// [_onJobPid], for tests: a process report from the running job.
  @visibleForTesting
  void reportJobPid(int pid, bool running) => _onJobPid(pid, running);

  /// Deletes what a cancelled job left of [output] (ffmpeg may hold it a
  /// moment longer after it was stopped).
  static Future<void> _removePart(String output) async {
    final part = File('$output.part.mp3');
    for (var i = 0; i < 30 && part.existsSync(); i++) {
      try {
        part.deleteSync();
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }

  /// Called before a job starts (the editor stops playback and lets go of
  /// the file it may overwrite).
  Future<void> Function()? beforeJob;

  /// Called as a job is asked for, before it looks at the edits: what is
  /// being recorded in the editor goes in first.
  void Function()? jobStarts;

  /// The parts' styles of the current result's take.
  List<ZaagOptions> get sectionStyles => _stylesFor(result?.take ?? 0);

  void setEdits(ZaagEdits? e) {
    edits = e;
    notifyListeners();
  }

  // ------------------------------------------------- the singing on its own

  /// The helper and the model that take a voice out of a song (null: those of
  /// Cleanify's Studio mode), and what runs them (tests: another one).
  String? stemsExe, stemsModel;
  VoiceSeparator separator = separateVoice;

  String get _stemsExe => stemsExe ?? CleanifyService.instance.stemsExe;
  String get _stemsModel =>
      stemsModel ?? CleanifyService.instance.modelStore.path;
  String get _liveDir => liveDir ?? liveBedDir();
  String _bedOf(ZaagResult r) => r.bed ?? liveBedFor(r.output, dir: _liveDir);

  static bool _twoSongs(ZaagResult r) => r.melodyBase?['two'] == true;

  /// Whether the singing of the current edit's song can be split from it: the
  /// stem helper and its model are there. (Not for a remix of two songs.)
  bool get canSplitVoice {
    final r = result;
    return (r == null || !_twoSongs(r)) &&
        File(_stemsExe).existsSync() &&
        (stemsModel == null
            ? CleanifyService.instance.modelStore.present
            : File(_stemsModel).existsSync());
  }

  /// Why [canSplitVoice] is false, in words for the page; null when it is not.
  String? get splitWhyNot {
    final r = result;
    if (canSplitVoice) return null;
    return r != null && _twoSongs(r)
        ? 'Not for a remix of two songs: their singing plays with them.'
        : 'Needs the Studio cleaning model: get it on the Remaster & '
              'Cleanify page (Cleanify, Studio mode).';
  }

  /// The voice of the song at [input], if it was split before.
  String? _stemToUse(String input) {
    final p = voiceStemFor(input, _liveDir);
    if (p == null) return null;
    final f = File(p);
    if (!f.existsSync()) return null;
    try {
      // (Used: it stays for another while, see [cleanLiveBeds].)
      f.setLastModifiedSync(DateTime.now());
    } catch (_) {}
    return p;
  }

  /// Whether the singing of [r]'s song is split and placed in [r], so that the
  /// mixer has it on its own.
  bool voiceSplit(ZaagResult r) {
    if (_twoSongs(r)) return false;
    final stem = voiceStemFor(r.input, _liveDir);
    if (stem == null || !File(stem).existsSync()) return false;
    final bed = _bedOf(r);
    return madeAfter(liveVoiceFor(bed), bed, r.output);
  }

  /// The file with the singing as it sounds in [r], for the live sound (null:
  /// not split, or no live file it would fit).
  String? liveVoiceOf(ZaagResult r) =>
      r.bed != null && voiceSplit(r) ? liveVoiceFor(r.bed!) : null;

  /// How loud the singing in [r] is, dB, as [ZaagResult.envelope]; null when it
  /// is not split.
  Float32List? voiceEnvelope(ZaagResult r) {
    if (!voiceSplit(r)) return null;
    final path = liveVoiceEnvelopeFor(_bedOf(r));
    final DateTime at;
    try {
      at = File(path).lastModifiedSync();
    } catch (_) {
      return null;
    }
    if (_envelope case (
      final was,
      final made,
      final known,
    ) when identical(was, r) && made == at) {
      return known;
    }
    final x = readVoiceEnvelope(path);
    if (x == null) return null;
    // (As long as the edit's own.)
    final out = Float32List(r.envelope.length)
      ..fillRange(0, r.envelope.length, -60);
    out.setRange(0, math.min(x.length, out.length), x);
    _envelope = (r, at, out);
    return out;
  }

  (ZaagResult, DateTime, Float32List)? _envelope;

  bool _splitting = false;
  double _splitProgress = 0;
  bool _splitStop = false;
  Isolate? _splitJob;
  SendPort? _splitControl;
  Timer? _splitTimer;
  final _splitPids = <int>{};
  Completer<void>? _splitDone;

  /// The singing is being split right now, and how far that is (0..1).
  bool get splitting => _splitting;
  double get splitProgress => _splitProgress;

  /// Why the last [splitVoice] did not work; null when it did.
  String? splitError;

  /// Splits the singing from the current edit's song, in the background: about
  /// half as long as the song plays the first time, seconds for another edit of
  /// that song. Only when asked for, and never next to a render (which one that
  /// starts ends).
  Future<void> splitVoice() async {
    final r = result;
    if (r == null || r.options == null || busy || _splitting) return;
    if (voiceSplit(r)) return;
    final stem = voiceStemFor(r.input, _liveDir);
    final known = stem != null && File(stem).existsSync();
    if (stem == null || _twoSongs(r) || (!known && !canSplitVoice)) {
      splitError = stem == null
          ? 'The song is not where it was.'
          : _twoSongs(r)
          ? 'A remix of two songs plays their singing with them.'
          : 'The AI stem model is not there yet (Cleanify\'s Studio mode '
                'downloads it).';
      notifyListeners();
      return;
    }
    _splitting = true;
    _splitProgress = 0;
    _splitStop = false;
    splitError = null;
    final done = _splitDone = Completer<void>();
    notifyListeners();
    void at(double x) {
      if (_splitStop || x - _splitProgress < 0.004) return;
      _splitProgress = x.clamp(0.0, 1.0);
      notifyListeners();
    }

    void started(Isolate job) {
      _splitJob = job;
      if (_splitStop) job.kill(priority: Isolate.immediate);
    }

    void controlled(SendPort control) {
      _splitControl = control;
      if (_splitStop) control.send('cancel');
    }

    void onPid(int pid, bool running) {
      if (!running) {
        _splitPids.remove(pid);
      } else if (_splitStop) {
        _killPid(pid);
      } else {
        _splitPids.add(pid);
      }
    }

    final port = ReceivePort();
    // (The last bit: the voice goes through what the edit does to the song.)
    const place = 0.85;
    port.listen((m) {
      if (m is List && m.length == 2) {
        final x = ((m[1] as num) / 0.7).clamp(0.0, 1.0).toDouble();
        at(known ? x : place + (1 - place) * x);
      }
    });
    final bed = _bedOf(r);
    try {
      if (!known) {
        await _separateInBackground(
          ffmpeg: ffmpegPath,
          input: r.input,
          stem: stem,
          exe: _stemsExe,
          model: _stemsModel,
          separator: separator,
          progress: (x) => at(place * x),
          onStart: started,
          onControl: controlled,
          onPid: onPid,
        );
      }
      if (_splitStop) throw const ZaagJobError('Cancelled');
      _splitControl = null;
      try {
        await runZaagifyInBackground(
          ffmpeg: ffmpegPath,
          input: r.input,
          output: r.output,
          bed: bed,
          kicks: _kicksForJob,
          options: ZaagOptions.fromJson(r.options!),
          mix: [for (final m in r.mix) ZaagOptions.fromJson(m)],
          progress: port.sendPort,
          edits: r.editsJson,
          take: r.take,
          bpmHint: r.bpmHint,
          picks: r.picks,
          recentPicks: const {},
          voice: stem,
          voiceOf: r.analysis?['cut'] as String? ?? '',
          onStart: started,
          onControl: controlled,
          onPid: onPid,
        );
      } on _VoiceDone {
        // (That is how it ends.)
      }
    } catch (e) {
      if (!_splitStop) {
        splitError = friendlyError(e);
        _log.error('voice split failed: ${redactPaths('$e')}');
      }
    } finally {
      port.close();
      _splitTimer?.cancel();
      _splitJob = null;
      _splitControl = null;
      _splitPids.clear();
      if (_splitStop || splitError != null) {
        for (final p in [stem, liveVoiceFor(bed)]) {
          await _removeSplitPart('$p.part.flac');
        }
      }
      _splitting = false;
      _splitProgress = 0;
      notifyListeners();
      done.complete();
    }
  }

  static Future<void> _removeSplitPart(String path) async {
    for (var i = 0; i < 20 && File(path).existsSync(); i++) {
      try {
        File(path).deleteSync();
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }

  /// Stops [splitVoice]; returns when it is over.
  Future<void> cancelSplit() async {
    if (!_splitting) return;
    if (!_splitStop) {
      _splitStop = true;
      _splitControl?.send('cancel');
      _splitTimer = Timer(
        _stopAfter,
        () => _splitJob?.kill(priority: Isolate.immediate),
      );
      _splitPids.forEach(_killPid);
      _splitPids.clear();
      notifyListeners();
    }
    await _splitDone?.future;
  }

  /// Renders the current edit again with the editor's changes and the
  /// current settings: over the same file, or into a new one when the
  /// style changed (its name is in the file name; the earlier file stays).
  Future<void> remake() async {
    final r = result;
    if (r == null || busy) return;
    final out = remakeOutput(r, styleTag(styleState));
    await zaagify(r.input, output: out, keepEdits: true);
    if (out != r.output && error == null && result?.output == out) {
      remakeNote =
          'Style changed: saved as ${out.split(RegExp(r'[\\/]')).last}. '
          'The earlier file is kept.';
      notifyListeners();
    }
  }

  /// Makes a zaag edit of [song]. [output]: a file to (over)write instead of
  /// a new one next to the song. [keepEdits]: use the editor's changes
  /// (when it is the same song).
  Future<void> zaagify(
    String song, {
    String? output,
    bool keepEdits = false,
  }) async {
    final input = song;
    if (busy) return;
    // (One big job at a time: the edit is what was asked for now.)
    if (splitting) await cancelSplit();
    if (busy) return;
    jobStarts?.call();
    // What a cancelled job puts back, as if it never started.
    final before = (
      result: result,
      edits: edits,
      input: this.input,
      second: _madeSecond,
    );
    this.input = song;
    picked = song;
    // (Song B, when one is chosen: a two-song remix.)
    final second = secondPicked == song ? null : secondPicked;
    _madeSecond = second;
    final kicks = _kicksForJob;
    if (kicks.isEmpty && options.kickSourceUsed != KickSource.synth) {
      error = 'Add kicks first (Add sounds…) or turn on the built-in kicks.';
      notifyListeners();
      return;
    }
    if (!keepEdits || edits?.input != song) edits = null;
    final leftOut = edits == null ? before.edits : null;
    _cancelled = false;
    _saved = false;
    _stopNow = false;
    _job = null;
    _control = null;
    _pids.clear();
    final jobDone = _jobDone = Completer<void>();
    busy = true;
    error = null;
    remakeNote = null;
    freshNote = null;
    editsNote = null;
    remaking = output != null && result != null;
    if (!remaking) {
      result = null;
      editorCollapsed = false;
    }
    step = 'Starting';
    progress = 0;
    notifyListeners();

    final port = ReceivePort();
    final sub = port.listen((m) {
      // Steps still on their way after a cancel are old news.
      if (m is List && m.length == 2 && !_cancelled) {
        step = m[0] as String;
        progress = (m[1] as num).toDouble();
        notifyListeners();
      }
    });
    final send = port.sendPort;
    final ffmpeg = ffmpegPath;
    final opts = ZaagOptions.fromJson(options.toJson());
    // A new take each time (riffs, fills, kicks, part order); a remake
    // keeps the take it is remaking so only the changes are heard.
    final take = remaking && result != null
        ? result!.take
        : math.Random().nextInt(0x3ffffffe) + 1;
    // The style as it is now names the file and the title, even if the
    // settings change while the job runs.
    final style = styleState;
    final tag = styleTag(style);
    final out = output ?? outputFor(input, tag: tag);
    // (A new take gets new effects, where the user left the last ones alone.)
    final editsJson =
        (remaking || !(edits?.studio.untouched ?? false)
                ? edits
                : edits?.withStudio(StudioEdits.none))
            ?.toJson();
    try {
      await beforeJob?.call();
      if (_cancelled) throw const ZaagJobError('Cancelled');
      if (!File(ffmpeg).existsSync()) {
        throw StateError('ffmpeg is missing (reinstall ViPER4Windows).');
      }
      if (editorLive) cleanLiveBeds(liveDir ?? liveBedDir());
      final made = await runZaagifyInBackground(
        ffmpeg: ffmpeg,
        input: input,
        output: out,
        bed: editorLive ? liveBedFor(out, dir: liveDir) : null,
        kicks: kicks,
        options: opts,
        mix: _stylesFor(take),
        progress: send,
        edits: editsJson,
        take: take,
        styleLabel: styleDisplay(style),
        tag: tag,
        bpmHint: bpmHints[input],
        picks: remaking && result != null ? result!.picks : const {},
        recentPicks: pickHistory[input] ?? const {},
        second: second == null
            ? null
            : SecondSong(second, join: twoJoin, full: twoFull),
        voice: second == null ? _stemToUse(input) : null,
        soundDir: studioSounds,
        // --- Sound FX (zaag_sfx) ---
        sfx: sfx.on ? resolveSfxJob(sfx, sfxDir) : null,
        // --- end Sound FX ---
        onStart: (job) {
          _job = job;
          // Cancelled while it was starting, and it did not stop in time.
          if (_stopNow) job.kill(priority: Isolate.immediate);
        },
        onControl: (control) {
          _control = control;
          // Cancelled while it was starting.
          if (_cancelled) control.send('cancel');
        },
        onPid: _onJobPid,
      );
      // The last moment a cancel counts: nothing awaits from here until
      // the edit is in place (a cancel that came first leaves the file as
      // it was; one that comes after is too late).
      if (_cancelled) throw const ZaagJobError('Cancelled');
      replaceWithPart(out);
      _saved = true;
      final r = result = made;
      _rememberPicks(r);
      if (_keepLeftOut(leftOut, before.result)) {
        freshNote =
            'This one is new, without your changes. They are kept under '
            'Versions.';
      }
      if (r.editsIgnored) {
        final listed = _keepLeftOut(edits, before.result);
        edits = null;
        editsNote =
            'Your changes did not fit this version of the song and were left '
            'out. They are kept under Versions${listed ? '' : ' and show up '
                      'there when the song is made as before'}.';
      }
      _log.info(redactPaths(zaagLogLine(r)));
    } catch (e) {
      if (_cancelled) {
        _log.info('zaagify cancelled');
        step = 'Cancelled';
        error = null;
        if (!remaking) {
          result = before.result;
          edits = before.edits;
          this.input = before.input;
          _madeSecond = before.second;
        }
      } else {
        error = friendlyError(e);
        // The earlier edit and its changes are still there.
        if (!remaking && before.result != null) {
          result = before.result;
          edits = before.edits;
          this.input = before.input;
          _madeSecond = before.second;
        }
        _log.error('zaagify failed: ${redactPaths('$e')}');
      }
    } finally {
      await sub.cancel();
      port.close();
      if (_cancelled) await _removePart(out);
      busy = false;
      remaking = false;
      _stopTimer?.cancel();
      _stopTimer = null;
      _job = null;
      _control = null;
      _pids.clear();
      _cancelled = false;
      _saved = false;
      notifyListeners();
      jobDone.complete();
    }
  }
}

/// Kinds to fall back on, nearest first, when there are no kicks of a kind.
const _kickFallback = <KickKind, List<KickKind>>{
  KickKind.auto: [KickKind.zaag],
  KickKind.zaag: [KickKind.hardstyle],
  KickKind.slow: [KickKind.zaag],
  KickKind.long: [KickKind.zaag],
  KickKind.hardstyle: [KickKind.zaag],
  KickKind.tekk: [KickKind.oldschool, KickKind.hardstyle, KickKind.zaag],
  KickKind.oldschool: [KickKind.tekk, KickKind.hardstyle, KickKind.zaag],
};

// ---------------------------------------------------------------- presets

class ZaagPreset {
  final String name;
  final String help;
  final void Function(ZaagOptions o) _set;
  const ZaagPreset(this.name, this.help, this._set);

  /// Sets every option to this style's, and remembers the style (the mix
  /// uses its reference balance, see [mixRefFor]).
  void apply(ZaagOptions o) {
    _set(o);
    o.style = name;
  }
}

/// One-click styles. Each sets every option, so they don't depend on what
/// was set before.
/// Sets every option, so a style never depends on what was set before.
/// The parts a switch-up style rotates through after [main]'s own (deep,
/// four on the floor): terror rolls, a muffled part, and a heavy dark part
/// with pitched fills. [take] 0 keeps this order; other takes shuffle it.
List<ZaagOptions> switchUpStyles(ZaagOptions main, int take) {
  ZaagOptions part(void Function(ZaagOptions o) set) {
    final o = ZaagOptions.fromJson(main.toJson())..switchUp = false;
    set(o);
    return o;
  }

  final parts = [
    part(
      (o) => o
        ..pattern = KickPattern.roll
        ..tone = KickTone.open
        ..sidechain = 0.7
        ..fills = Fills.some
        ..variation = Variation.lively,
    ),
    part(
      (o) => o
        ..pattern = KickPattern.straight
        ..tone = KickTone.muffled
        ..kickDb = main.kickDb - 1
        ..sidechain = 0.4
        ..fills = Fills.off
        ..variation = Variation.subtle,
    ),
    part(
      (o) => o
        ..pattern = KickPattern.straight
        ..tone = KickTone.dark
        ..kickDb = main.kickDb + 2
        ..sidechain = 0.75
        ..fills = Fills.lots
        ..variation = Variation.wild,
    ),
  ];
  if (take == 0) return parts;
  // One of the 6 orders, by take.
  final r = take % 6;
  final first = parts.removeAt(r ~/ 2);
  return [
    // The high zaag right after the main's own, on every other take (a lot
    // of it: on every one).
    if (main.highNotes.everyDrop ||
        main.highNotes == HighZaag.some && take.isOdd)
      part(
        (o) => o
          ..style = kHighStyle
          ..kicks = KickKind.long
          ..pattern = KickPattern.straight
          ..tone = KickTone.open
          ..sidechain = 0.75
          ..fills = Fills.off
          ..longKicks = LongKicks.always,
      ),
    first,
    ...(r.isOdd ? parts.reversed : parts),
  ];
}

/// [range]: the kick tempos the style still sounds right at (see
/// [ZaagOptions.minBpm]); null = [bpm] +-6 %.
void Function(ZaagOptions) _style({
  required double bpm,
  (double, double)? range,
  TempoFeel feel = TempoFeel.auto,
  bool pitch = false,
  KickAmount amount = KickAmount.auto,
  KickPattern pattern = KickPattern.straight,
  double kickDb = 0,
  double sidechain = 0.55,
  KickVariety variety = KickVariety.perDrop,
  Fills fills = Fills.some,
  Ending ending = Ending.natural,
  Variation variation = Variation.lively,
  double vocalDb = 4,
  KickKind kicks = KickKind.auto,
  Structure structure = Structure.built,
  Pauses pauses = Pauses.some,
  KickTone tone = KickTone.open,
  bool switchUp = false,
  Groove groove = Groove.onBeat,
  TempoRatio ratio = TempoRatio.classic,
  Randomize randomize = Randomize.some,
  IntroStyle intro = IntroStyle.auto,
  DropOpen opener = DropOpen.auto,
  BuildStyle buildStyle = BuildStyle.auto,
  DropLength dropLen = DropLength.auto,
  BreakLength breakLen = BreakLength.auto,
  StopAmount stopAmount = StopAmount.auto,
  Percussion perc = Percussion.style,
  double percDb = 0,
  bool kickSub = false,
  Pump pump = Pump.quick,
  LongKicks longKicks = LongKicks.auto,
  KickPower power = KickPower.balanced,
  LatinVoice latinVoice = LatinVoice.original,
}) =>
    (o) => o
      ..setKickTempo(bpm)
      ..minBpm = range?.$1 ?? bpm * 0.94
      ..maxBpm = range?.$2 ?? bpm * 1.06
      ..feel = feel
      ..pitchWithSpeed = pitch
      ..amount = amount
      ..pattern = pattern
      ..kickDb = kickDb
      ..sidechain = sidechain
      ..builds = true
      ..dropStops = true
      ..followChords = true
      ..variety = variety
      ..fills = fills
      ..ending = ending
      ..variation = variation
      ..vocalDb = vocalDb
      ..vocalAhead = 3
      ..vocalPump = VocalPump.off
      ..songPlace = SongPlace.clear
      ..kicks = kicks
      ..structure = structure
      ..pauses = pauses
      ..tone = tone
      ..switchUp = switchUp
      ..groove = groove
      ..ratio = ratio
      ..randomize = randomize
      ..intro = intro
      ..opener = opener
      ..buildStyle = buildStyle
      ..dropLen = dropLen
      ..breakLen = breakLen
      ..stopAmount = stopAmount
      ..perc = perc
      ..percDb = percDb
      ..kickSub = kickSub
      ..pump = pump
      ..longKicks = longKicks
      ..melody = KickMelody.song
      ..power = power
      ..latinVoice = latinVoice
      ..kickFlavor = kAutoFlavor
      ..flavorRhythm = true
      ..growlEngine = kMainGrowlEngine
      ..growlBass = kMainGrowlBass;

/// The styles one kick part can be switched to in the editor, by name:
/// every preset but Switch-up (a mix of styles, not one part's sound).
Map<String, ZaagOptions> presetLibrary() {
  final lib = <String, ZaagOptions>{};
  for (final p in zaagPresets) {
    if (p.name == 'Switch-up') continue;
    final o = ZaagOptions();
    p.apply(o);
    lib[p.name] = o;
  }
  return lib;
}

/// Latin zaag's settings, with [voice] as the synthesized kick.
void Function(ZaagOptions) _latinStyle(LatinVoice voice) => _style(
  bpm: 110,
  range: (100, 120),
  kicks: KickKind.slow,
  fills: Fills.phrase,
  sidechain: 0.65,
  variation: Variation.subtle,
  ending: Ending.lastKick,
  // The kick of Long zaag (no sine sub under it, up front), unless
  // another one is picked.
  power: KickPower.front,
  latinVoice: voice,
);

final zaagPresets = <ZaagPreset>[
  ZaagPreset(
    'Uptempo',
    '200 BPM: the song sped up to match, a quiet filtered intro that builds '
        'up, then drops with a heavy uptempo kick that suits the song and its '
        'own fills every 8 bars. Other drops may get another kick, and every '
        'new take picks another one.',
    _style(bpm: 200, range: (165, 210), feel: TempoFeel.faster),
  ),
  ZaagPreset(
    'Zaagphoric',
    '200 BPM melodic zaag: kicks that follow the chords, climbing and long '
        'builds, the voice up front, drops that come in full; fades out.',
    _style(
      bpm: 200,
      range: (190, 215),
      sidechain: 0.6,
      ending: Ending.fade,
      vocalDb: 5,
      kicks: KickKind.zaag,
    ),
  ),
  ZaagPreset(
    'Hard',
    '210 BPM: short 16-bar drops with breaks between, a stop every 8 bars, '
        'kicks switching every 8 bars, lots of fills, louder kicks, deeper '
        'ducking.',
    _style(
      bpm: 210,
      range: (200, 230),
      amount: KickAmount.whole,
      kickDb: 2,
      sidechain: 0.75,
      variety: KickVariety.perPhrase,
      fills: Fills.lots,
      variation: Variation.wild,
      structure: Structure.tight,
      pauses: Pauses.lots,
    ),
  ),
  ZaagPreset(
    'Raw uptempo',
    '200 BPM uptempo, the song sped up to match: double kicks at the end of '
        'every bar, quick 16-bar drops and short breaks, lots of stops, kicks '
        'switching every 8 bars; the music cuts out on one last kick at the '
        'end.',
    _style(
      bpm: 200,
      range: (165, 210),
      feel: TempoFeel.faster,
      amount: KickAmount.whole,
      pattern: KickPattern.gallop,
      kickDb: 1,
      sidechain: 0.7,
      variety: KickVariety.perPhrase,
      ending: Ending.lastKick,
      variation: Variation.wild,
      structure: Structure.tight,
      pauses: Pauses.lots,
    ),
  ),
  ZaagPreset(
    'Long zaag',
    '160 BPM: hard zaag kicks on the beat, and every bar or two a long one '
        'that holds its note; the drums of the song stay in.',
    _style(
      bpm: 160,
      range: (145, 175),
      sidechain: 0.75,
      kicks: KickKind.long,
      longKicks: LongKicks.always,
      power: KickPower.front,
    ),
  ),
  ZaagPreset(
    kHighStyle,
    '160 BPM: a plain kick, then a long one with a bright synth fused into '
    'it that sings high over the drop, and chopped kicks into the next '
    'phrase.',
    _style(
      bpm: 160,
      range: (145, 175),
      sidechain: 0.75,
      fills: Fills.off,
      kicks: KickKind.long,
      longKicks: LongKicks.always,
      power: KickPower.front,
    ),
  ),
  ZaagPreset(
    'Frenchcore',
    '200 BPM frenchcore, the song sped up to match: a hard knock on every '
        'beat with a rough bass that bounces in between, double kicks and '
        'rolls at bar ends, melodic breaks; ends on one last kick.',
    _style(
      bpm: 200,
      range: (165, 215),
      feel: TempoFeel.faster,
      pattern: KickPattern.gallop,
      kickDb: 1,
      sidechain: 0.7,
      fills: Fills.lots,
      ending: Ending.lastKick,
      kicks: KickKind.oldschool,
    ),
  ),
  ZaagPreset(
    'Hardstyle',
    '150 BPM hardstyle with the song close to its own speed: a kick with a '
        'tail that suits the song, from clean to raw. Other drops may get '
        'another one, and every new take picks another one.',
    _style(
      bpm: 150,
      range: (145, 160),
      kickDb: 1,
      sidechain: 0.6,
      kicks: KickKind.hardstyle,
    ),
  ),
  ZaagPreset(
    'Rawstyle',
    '155 BPM rawstyle: screeching hardstyle kicks that change every 8 bars, '
        'chops and dives, wild kick riffs; ends in a tape stop.',
    _style(
      bpm: 155,
      range: (150, 160),
      kickDb: 2,
      sidechain: 0.7,
      variety: KickVariety.perPhrase,
      fills: Fills.lots,
      ending: Ending.tapeStop,
      variation: Variation.wild,
      kicks: KickKind.hardstyle,
      pauses: Pauses.chops,
    ),
  ),
  ZaagPreset(
    'Euphoric hardstyle',
    '152 BPM euphoric hardstyle: long drops and long breaks, tonal kicks that '
        'follow the chords, long rolls and climbing builds, the voice up '
        'front; fades out.',
    _style(
      bpm: 152,
      range: (148, 158),
      kickDb: 1,
      sidechain: 0.6,
      ending: Ending.fade,
      variation: Variation.subtle,
      vocalDb: 6,
      kicks: KickKind.hardstyle,
      dropLen: DropLength.long,
      breakLen: BreakLength.long,
    ),
  ),
  ZaagPreset(
    'Hardtekk',
    '160 BPM hardtekk: a gritty knock on every beat with the bass on the '
        'half beats between, doubled kicks and short runs in a groove of '
        'four bars, full drops with few stops.',
    _style(
      bpm: 160,
      range: (150, 180),
      amount: KickAmount.whole,
      pattern: KickPattern.tekk,
      kickDb: 1,
      sidechain: 0.65,
      variety: KickVariety.perPhrase,
      kicks: KickKind.tekk,
      structure: Structure.tight,
    ),
  ),
  ZaagPreset(
    'Tekk bounce',
    '165 BPM tekk with a bounce: the hardtekk beat with a rounder kick and '
        'more doubles off the beat, short drops with few stops.',
    _style(
      bpm: 165,
      range: (155, 175),
      amount: KickAmount.whole,
      pattern: KickPattern.tekkBounce,
      kickDb: 1,
      sidechain: 0.65,
      variety: KickVariety.perPhrase,
      kicks: KickKind.tekk,
      structure: Structure.tight,
      dropLen: DropLength.short,
    ),
  ),
  ZaagPreset(
    'Oldschool hardcore',
    '180 BPM gabber: distorted 909-style kicks on every beat, in 16-bar '
        'drops after a quiet intro.',
    _style(
      bpm: 180,
      range: (165, 200),
      amount: KickAmount.whole,
      kickDb: 1,
      sidechain: 0.65,
      variety: KickVariety.perPhrase,
      kicks: KickKind.oldschool,
      structure: Structure.tight,
    ),
  ),
  ZaagPreset(
    'Terror',
    '190 BPM: the song sped up to match, with a hard terror kick that suits '
        'it, in its own rhythm with fast rolls and short stops, dives and '
        'pickup kicks into the drops, hard cuts. Other drops may get another '
        'kick, and every new take picks another one.',
    _style(
      bpm: 190,
      range: (140, 205),
      feel: TempoFeel.faster,
      pattern: KickPattern.roll,
      kickDb: 1,
      sidechain: 0.7,
      variety: KickVariety.perPhrase,
      structure: Structure.tight,
      pauses: Pauses.chops,
    ),
  ),
  ZaagPreset(
    kIndustrialStyle,
    'Industrial at about 160 BPM, the song at its own pitch: the kick is '
    'a heavy metal hit over a deep low, straight on the beat, with chops '
    'and stops at the phrase ends and machine sounds between the kicks. '
    'Other drops may get another hit, and every new take picks another '
    'one.',
    // (Its tempo is reached by a stretch alone: the song never gets higher.)
    _style(
      bpm: 160,
      range: (145, 175),
      feel: TempoFeel.faster,
      sidechain: 0.75,
      variety: KickVariety.perPhrase,
      ending: Ending.lastKick,
      kicks: KickKind.zaag,
      pauses: Pauses.chops,
    ),
  ),
  ZaagPreset(
    'Switch-up',
    '160 BPM, every drop a different kick style: deep four on the floor, '
        'terror rolls, a muffled part, heavy dark kicks with pitched fills. '
        'Holes, semitone dives, pickup kicks and hard cuts. Each Redo '
        'shuffles the order.',
    _style(
      bpm: 160,
      range: (150, 180),
      kickDb: 1,
      sidechain: 0.6,
      fills: Fills.lots,
      pauses: Pauses.chops,
      switchUp: true,
    ),
  ),
  ZaagPreset(
    kMixUpStyle,
    '160 BPM: the kick changes its sound every 8 bars, always on the 1, with '
    'stops, stabs and dives in between, from rough to bare and hard. '
    'Every new take goes another way through the sounds.',
    // (No drums: what tells its sounds apart is where in the beat their grit
    // is, and a ride on every off-beat covers just that.)
    _style(bpm: 160, range: (150, 175), sidechain: 0.65, perc: Percussion.off),
  ),
  ZaagPreset(
    kKrachStyle,
    '170 BPM krach: one huge, dark kick with a metal squeal in it, held for '
    'a bar and longer, then a few short ones that call the next. The sound '
    'changes every 8 bars and the kicks step back for the song in between. '
    'Every new take goes another way through the sounds.',
    // (Its tempo is reached by a stretch alone: the song never gets higher.
    // No drums: the long kicks are all there is.)
    _style(
      bpm: 170,
      range: (150, 185),
      feel: TempoFeel.faster,
      sidechain: 0.65,
      variety: KickVariety.perPhrase,
      ending: Ending.lastKick,
      kicks: KickKind.zaag,
      pauses: Pauses.chops,
      perc: Percussion.off,
    ),
  ),
  ZaagPreset(
    'Slowtempo',
    '115 BPM slowtempo edit: zaag kicks at hip-hop / reggaeton tempo, the '
        'song near its own speed.',
    _style(bpm: 115, range: (100, 130), sidechain: 0.5),
  ),
  ZaagPreset(
    'Zaagahton',
    '105 BPM, the kick bounces on the reggaeton dembow rhythm (3-3-2).',
    _style(
      bpm: 105,
      range: (95, 115),
      pattern: KickPattern.dembow,
      sidechain: 0.45,
    ),
  ),
  ZaagPreset(
    'Zaag bounce',
    '100 BPM: long zaag kicks on a bounce (1, and-of-2, and-of-3).',
    _style(
      bpm: 100,
      range: (90, 110),
      pattern: KickPattern.bounce,
      sidechain: 0.45,
      kicks: KickKind.slow,
    ),
  ),
  // The Latin chops program supplies the variation (riffs stay rare), and
  // its own chop bars replace the mid-drop stops; the script draws the
  // short bass-cut builds, the chop break and the percussion intro.
  ZaagPreset(
    'Latin zaag',
    '110 BPM slow latin zaag: long slow kicks four on the floor that chop '
        'every 4th bar, beat-4 rolls and gated stutters, a dembow snare '
        'between the kicks, short builds and bass cuts.',
    _latinStyle(LatinVoice.long),
  ),
  // Latin zaag in everything but its kick: the growling synth voices
  // (see zaag_latin_growl.dart).
  ZaagPreset(
    'Latin Growl',
    'Latin zaag with growling kicks that open late: the same chops, '
        'rolls, dembow snare and builds. Pick Motor, Swing or Snarl, or let '
        'them take turns (Latin kick, under Kicks from).',
    _latinStyle(LatinVoice.longHard),
  ),
  ZaagPreset(
    'Downtempo',
    '90 BPM slowed edit: the song slows down and gets deeper, kicks on '
        'beats 1 and 3 only, fades out at the end.',
    _style(
      bpm: 90,
      pitch: true,
      pattern: KickPattern.halfTime,
      kickDb: -1,
      sidechain: 0.45,
      ending: Ending.fade,
      variation: Variation.subtle,
    ),
  ),
  ZaagPreset(
    'Sped up',
    '200 BPM "sped up" edit: the song gets faster and higher, like nightcore.',
    _style(bpm: 200, range: (170, 220), feel: TempoFeel.full, pitch: true),
  ),
  ZaagPreset(
    'Happy hardcore',
    '175 BPM happy hardcore: the song sped up and higher, short punchy kicks '
        'on every beat; fades out.',
    _style(
      bpm: 175,
      range: (165, 185),
      feel: TempoFeel.full,
      pitch: true,
      ending: Ending.fade,
      kicks: KickKind.tekk,
    ),
  ),
  ZaagPreset(
    'Drops only',
    '200 BPM, kicks only in the biggest parts, a bit quieter, with a build '
        'and a stop before each; the rest of the song plays on its own.',
    _style(
      bpm: 200,
      range: (190, 220),
      amount: KickAmount.drops,
      kickDb: -2,
      sidechain: 0.45,
      variation: Variation.subtle,
    ),
  ),
];

// ------------------------------------------------------------ style state

/// One of the user's own styles: every option and the styles mixed in,
/// saved under a name ("My styles"). The options keep the built-in style
/// they started from in [ZaagOptions.style], so the mix still aims for
/// that style's sound (see [mixRefFor]).
class UserStyle {
  String name;
  Map<String, dynamic> options;
  List<String> styleMix;
  UserStyle(this.name, this.options, [this.styleMix = const []]);

  /// The options as the app reads them (missing or old values filled in).
  ZaagOptions get zaagOptions => ZaagOptions.fromJson(options);

  /// Whether [o] still has exactly this style's options.
  bool matches(ZaagOptions o) {
    // (Which kick of the user's plays, and how much of the edit; not whether
    // the copies of it are the same ones.)
    (DesignMode?, String, double)? use(DesignUse? u) =>
        u?.mode == null ? null : (u!.mode, u.ref, u.share);
    final mine = zaagOptions;
    return use(mine.designs) == use(o.designs) &&
        _sameOptions(mine.toJson(), o.toJson());
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'percV': kPercVersion,
    'highV': kHighVersion,
    'tekkV': kTekkVersion,
    'options': options,
    'styleMix': styleMix,
  };

  /// null when [j] is not a saved style. Mixed-in styles that are no
  /// longer built in are dropped.
  static UserStyle? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = j['name'];
    final options = j['options'];
    if (name is! String || name.trim().isEmpty || options is! Map) {
      return null;
    }
    return UserStyle(
      name,
      withExtras(
          ZaagOptions.fromJson(
            withLongKicks(
              withStylePerc(
                withTekkGroove(
                  withHighNotes(
                    withFastTempo(options),
                    current: _highCurrent(j),
                  ),
                  current: _tekkCurrent(j),
                ),
                current: _percCurrent(j),
              ),
            ),
          ).toJson(),
        )
        // (What it never said about the options every style shares.)
        ..removeWhere(
          (k, _) => kAppWideOptions.contains(k) && !options.containsKey(k),
        ),
      _presetsOnly(j['styleMix']),
    );
  }
}

/// The percussion version the settings and each saved style are written
/// with (as 'percV'): 2 since every style plays a kit of its own. Before
/// (2.17.0, where Off was the percussion of every style but Latin zaag,
/// and before that no percussion at all) an Off is not a choice.
const kPercVersion = 2;

/// Whether the settings or saved style [j] were written since the
/// percussion kits ([kPercVersion]).
bool _percCurrent(Map j) {
  final v = j['percV'];
  return v is num && v >= kPercVersion;
}

/// The version of the High notes choice the settings and each saved style are
/// written with (as 'highV'): 1 since it can go by the style. Before, A lot
/// was what the app came with, not a choice.
const kHighVersion = 1;

bool _highCurrent(Map j) {
  final v = j['highV'];
  return v is num && v >= kHighVersion;
}

/// [options] (settings or a saved style) with an A lot from before
/// [kHighVersion] left to the style: the same everywhere but where the tekk
/// kick plays. (Saved edits and takes keep theirs.)
Map withHighNotes(Map options, {required bool current}) =>
    !current && options['highZaag'] == HighZaag.lots.name
    ? {...options, 'highZaag': HighZaag.auto.name}
    : options;

/// The version of the tekk styles the settings and each saved style are
/// written with (as 'tekkV'): 1 since they play a groove of four bars.
const kTekkVersion = 1;

bool _tekkCurrent(Map j) {
  final v = j['tekkV'];
  return v is num && v >= kTekkVersion;
}

/// [options] (settings or a saved style) of a tekk style from before
/// [kTekkVersion] with the groove the style has now, where they still have
/// the straight kicks, the many stops and fills and the off-beat groove it
/// came with.
/// (Saved edits and takes keep theirs.)
Map withTekkGroove(Map options, {required bool current}) {
  final style = options['style'];
  if (current || style is! String || !isTekkStyle(style)) return options;
  final now = _presetOptions(presetNamed(style)!);
  final was = options['pattern'] ?? KickPattern.straight.name;
  if (was != KickPattern.straight.name) return options;
  return {
    ...options,
    'pattern': now.pattern.name,
    if (options['pauses'] == Pauses.lots.name) 'pauses': now.pauses.name,
    if (options['fills'] == Fills.lots.name) 'fills': now.fills.name,
    if (options['groove'] == Groove.syncopated.name) 'groove': now.groove.name,
  };
}

/// [options] (settings or a saved style) as read since the percussion
/// kits. Written since ([current]): as saved, an Off too. Written before:
/// an Off or no percussion at all (Off was the default then) plays the
/// kit of the style the options come from ([ZaagOptions.style], when its
/// preset plays one: the preset's own choice, so the style reads as not
/// modified); no percussion and no built-in style, the kit by tempo and
/// kick type ([Percussion.style]). A dembow or full saved then stays.
/// Saved edits and takes don't come through here: they keep
/// [ZaagOptions.fromJson]'s Off, so they play as they did.
Map withStylePerc(Map options, {required bool current}) {
  if (current) return options;
  final perc = options['perc'];
  final style = options['style'];
  final preset = style is String ? presetNamed(style) : null;
  if (preset != null && (perc == null || perc == Percussion.off.name)) {
    final p = _presetOptions(preset);
    if (p.percKit != Percussion.off) {
      return {...options, 'perc': p.perc.name};
    }
  }
  if (perc == null) return {...options, 'perc': Percussion.style.name};
  return options;
}

/// The kick tempo and its range of the styles that speed the song up, from
/// before they did.
const _tempoBefore = {
  'Terror': (160, 150, 200),
  'Uptempo': (200, 190, 220),
  'Raw uptempo': (205, 195, 225),
  'Frenchcore': (200, 190, 215),
  '': (200, 188, 212),
};

/// [options] (settings or a saved style) of a style that speeds the song up,
/// with the tempo it came with before ([_tempoBefore]), untouched: the one it
/// has now. (A tempo set by hand has another range. Saved edits and takes keep
/// theirs.)
Map withFastTempo(Map options) {
  // (No style: how the app came before one was picked, a plain 200 BPM.)
  final style = options['style'] ?? '', was = _tempoBefore[style];
  bool at(String key, int bpm) =>
      options[key] is num && ((options[key] as num) - bpm).abs() < 1e-6;
  if (was == null ||
      !at('targetBpm', was.$1) ||
      !at('minBpm', was.$2) ||
      !at('maxBpm', was.$3) ||
      options['feel'] != TempoFeel.auto.name ||
      options['pitchWithSpeed'] == true ||
      (options['ratio'] ?? TempoRatio.classic.name) !=
          TempoRatio.classic.name) {
    return options;
  }
  final now = _presetOptions(
    style == '' ? zaagPresets.first : presetNamed(style as String)!,
  );
  return {
    ...options,
    'targetBpm': now.targetBpm,
    'minBpm': now.minBpm,
    'maxBpm': now.maxBpm,
    'feel': now.feel.name,
  };
}

/// How often the extra gallops and quick rows turn up in settings that say
/// nothing about it: those of someone new, or from before there was a choice.
/// (Not in what was made before: a saved edit that says nothing has none, see
/// [ExtraGallops.named]. A saved style that says nothing leaves the choice
/// where it is, as with everything in [kAppWideOptions].)
const kMainExtraGallops = ExtraGallops.some;

/// The long KRACH kicks of settings that say nothing about them, in the same way.
const kMainLongKrach = LongKrach.driven;

/// The options [json], written by the app, with all it leaves out about the
/// extra gallops and the long KRACH kicks: in settings and saved styles Off (or
/// Rough) is a choice too, and nothing at all is none.
Map<String, dynamic> withExtras(Map<String, dynamic> json) => {
  ...json,
  'extraGallops': json['extraGallops'] ?? ExtraGallops.off.name,
  'extraFav': json['extraFav'] ?? true,
  'extraRow': json['extraRow'] ?? true,
  'longKrach': json['longKrach'] ?? LongKrach.rough.name,
};

/// The app's settings [options] from before there was a choice of long KRACH kicks,
/// with them as they come. (So do the electric ones: they were only how it came for a
/// while, and are no choice any more.)
Map withLongKrach(Map options) => {
  ...options,
  'longKrach': switch (options['longKrach']) {
    null || 'electric' => kMainLongKrach.name,
    final v => v,
  },
};

/// The app's settings [options] from before there were extra gallops, with
/// them as they come.
Map withExtraGallops(Map options) => {
  'extraGallops': kMainExtraGallops.name,
  ...options,
};

/// Settings [options] from before v3.6 with its sound, the default since:
/// the Studio kick finish, the drop moves and the step-up; and the written
/// tune, the landing, the tight short kicks, the high long kicks, the kick
/// chops and the steady long kicks. (Saved edits and takes keep
/// [ZaagOptions.fromJson]'s Classic and Off, so they play as they did; a
/// choice saved since stays.)
Map withV36(Map options) => {
  ...options,
  if (!options.containsKey('kickFinish')) 'kickFinish': KickFinish.studio.name,
  if (!options.containsKey('dropMoves')) 'dropMoves': DropMoves.on.name,
  if (!options.containsKey('stepUp')) 'stepUp': StepUp.beforeDrops.name,
  if (!options.containsKey('melodyWriting'))
    'melodyWriting': MelodyWriting.written.name,
  if (!options.containsKey('landing')) 'landing': Landing.home.name,
  if (!options.containsKey('shortKicks')) 'shortKicks': ShortKicks.tight.name,
  if (!options.containsKey('highZaag')) 'highZaag': HighZaag.auto.name,
  if (!options.containsKey('kickChops')) 'kickChops': KickChops.some.name,
  if (!options.containsKey('holdMix')) 'holdMix': HoldMix.steady.name,
  if (!options.containsKey('shape')) 'shape': SongShape.auto.name,
  if (!options.containsKey('closer')) 'closer': true,
  if (!options.containsKey('beatCare')) 'beatCare': options['closer'] != false,
  if (!options.containsKey('ownFrench')) 'ownFrench': true,
  if (!options.containsKey('newHard')) 'newHard': true,
  if (!options.containsKey('newMixUp')) 'newMixUp': true,
  if (!options.containsKey('newUptempo')) 'newUptempo': true,
  if (!options.containsKey('moreUptempo')) 'moreUptempo': true,
  if (!options.containsKey('shortBreaks')) 'shortBreaks': true,
  if (!options.containsKey('smoothVolume')) 'smoothVolume': true,
  if (!options.containsKey('autoFx')) 'autoFx': true,
  if (!options.containsKey('latinPhrases')) 'latinPhrases': true,
};

/// [options] (settings or a saved style) from before the long kicks, with
/// them left to the take's dice, as every style has them. (Saved edits and
/// takes keep [ZaagOptions.fromJson]'s off, as with [withStylePerc].)
Map withLongKicks(Map options) => _withKickPower({
  if (!options.containsKey('longKicks')) 'longKicks': LongKicks.auto.name,
  // (From before the long kicks had a sound of their own to pick.)
  if (!options.containsKey('longSound')) 'longSound': kMainLongSound.name,
  if (!options.containsKey('kickSource')) 'kickSource': kMainKickSource.name,
  // (From before the growls: nothing saved then plays one.)
  if (!options.containsKey('growlEngine')) 'growlEngine': kMainGrowlEngine.name,
  if (!options.containsKey('growlBass')) 'growlBass': kMainGrowlBass.name,
  ...options,
});

/// [options] of settings or a saved style from before there was a kick
/// power: what their style has now (Long zaag's kicks lead).
Map _withKickPower(Map options) => options.containsKey('power')
    ? options
    : {
        ...options,
        'power': switch (presetNamed('${options['style'] ?? ''}')) {
          final p? => _presetOptions(p).power.name,
          null => KickPower.balanced.name,
        },
      };

/// The names in [mix] that are built-in styles, or kicks of the user's.
List<String> _presetsOnly(Object? mix) => [
  for (final s in (mix is List ? mix : const []))
    if (s is String && presetNamed(s) != null) s,
];

/// Which style the options are and how they got there: [base] is the
/// built-in (or, with [user], saved) style they come from ('' = none),
/// [modified] whether an option was changed since, [mix] the styles that
/// take turns with it.
typedef StyleState = ({
  String base,
  bool modified,
  List<String> mix,
  bool user,
});

/// The built-in style called [name], or a kick of the user's by the name it
/// has as a style ([ownStyleName]); null: neither.
ZaagPreset? presetNamed(String name) {
  for (final p in zaagPresets) {
    if (p.name == name) return p;
  }
  if (DesignRegistry.own(name) == null) return null;
  return ZaagPreset(name, 'Your own kicks.', (o) {
    final like = DesignRegistry.soundsLike(name);
    zaagPresets
        .firstWhere((p) => p.name == like, orElse: () => zaagPresets.first)
        .apply(o);
    final own = packOptions(name, o);
    o
      ..style = name
      ..latinVoice = own.latinVoice
      ..pattern = own.pattern
      ..groove = own.groove
      ..fills = own.fills
      ..designs = DesignRegistry.copies([
        name,
      ])?.as(DesignMode.only, ref: refOfStyle(name)!);
  });
}

ZaagOptions _presetOptions(ZaagPreset p) {
  final o = ZaagOptions();
  p.apply(o);
  return o;
}

/// Saved options against each other, leaving out the style's name; numbers
/// may differ by rounding (a save and load).
/// The options of v3.6 that go with every style (picking a style keeps
/// them; see [ZaagService.applyPreset]): no style is changed by them.
const kAppWideOptions = {
  'kickFinish',
  'kickVowel',
  'dropMoves',
  'stepUp',
  'melodyWriting',
  'landing',
  'shortKicks',
  'highZaag',
  'kickChops',
  'holdMix',
  'longKrach',
  'shape',
  'closer',
  'beatCare',
  'ownFrench',
  'newHard',
  'newMixUp',
  'newUptempo',
  'moreUptempo',
  'shortBreaks',
  'smoothVolume',
  'autoFx',
  'latinPhrases',
  'extraGallops',
  'extraFav',
  'extraRow',
};

bool _sameOptions(Map<String, dynamic> a, Map<String, dynamic> b) {
  for (final k in {...a.keys, ...b.keys}) {
    if (k == 'style' || kAppWideOptions.contains(k)) continue;
    // (Which kicks of the user's play is not a change of the style.)
    if (k == 'designs') continue;
    if (k == 'perc' && _samePerc(a, b)) continue;
    final x = a[k], y = b[k];
    if (x is num && y is num) {
      if ((x - y).abs() > 1e-6) return false;
    } else if (x != y) {
      return false;
    }
  }
  return true;
}

/// Whether saved options [a] and [b] play the same percussion: the same
/// choice, or a style's kit and that kit by name (Latin zaag with the
/// dembow, as 2.17.0 saved it, is Latin zaag as it comes).
bool _samePerc(Map<String, dynamic> a, Map<String, dynamic> b) =>
    a['perc'] == b['perc'] ||
    ZaagOptions.fromJson(a).percKit == ZaagOptions.fromJson(b).percKit;

/// Whether [o] has every option of [p] (its name aside).
bool presetMatches(ZaagPreset p, ZaagOptions o) =>
    _sameOptions(_presetOptions(p).toJson(), o.toJson());

String _onOff(bool v) => v ? 'on' : 'off';
String _signedDb(double v) {
  final n = v == v.roundToDouble()
      ? v.round().toString()
      : v.toStringAsFixed(1);
  return '${v > 0 ? '+' : ''}$n dB';
}

/// How each option reads in a list of changes, in the order of Advanced
/// fine tuning.
/// The kick tempo and its range are one entry (see [presetDiff]).
final _optionText = <String, String Function(ZaagOptions o)>{
  'feel': (o) => 'Song tempo: ${o.feel.label}',
  'pitchWithSpeed': (o) => 'Sped up (pitch rises): ${_onOff(o.pitchWithSpeed)}',
  'ratio': (o) => 'Kick ratio: ${o.ratio.label}',
  'amount': (o) => 'Kicks in: ${o.amount.label}',
  'structure': (o) => 'Structure: ${o.structure.label}',
  'randomize': (o) => 'Randomize: ${o.randomize.label}',
  'intro': (o) => 'Intro: ${o.intro.label}',
  'opener': (o) => 'First drop: ${o.opener.label}',
  'buildStyle': (o) => 'Build kind: ${o.buildStyle.label}',
  'dropLen': (o) => 'Drop length: ${o.dropLen.label}',
  'breakLen': (o) => 'Break length: ${o.breakLen.label}',
  'stopAmount': (o) => 'Stops and chops: ${o.stopAmount.label}',
  'kicks': (o) => 'Kick type: ${o.kicks.label}',
  'pattern': (o) => 'Kick pattern: ${o.pattern.label}',
  'longKicks': (o) => 'Long kicks: ${o.longKicks.label}',
  'longSound': (o) => 'Long kick sound: ${o.longSound.label}',
  'kickSource': (o) => 'Kicks: ${o.kickSource.label}',
  'latinVoice': (o) => 'Latin kick: ${o.latinVoice.label}',
  'growlEngine': (o) => 'Growl: ${o.growlEngine.label}',
  'growlBass': (o) => 'Growl bass: ${o.growlBass.label}',
  'kickEngine': (o) => 'Kick engine: ${o.kickEngine.label}',
  'kickSound': (o) => 'Kick sound: ${o.kickSound.label}',
  'kickFlavor': (o) =>
      '${o.ownKickOf(o)?.plans.isEmpty ?? true ? 'Kick flavor' : 'Kick order'}: '
      '${flavorLabel(o.style, o.kickFlavor) ?? 'Auto'}',
  'flavorRhythm': (o) => 'Own rhythm of the kick: ${_onOff(o.flavorRhythm)}',
  'screech': (o) => 'Screech layer: ${_onOff(o.screech)}',
  'groove': (o) => 'Groove: ${o.groove.label}',
  'perc': (o) => 'Percussion: ${o.perc.label}',
  'percDb': (o) => 'Percussion level ${_signedDb(o.percDb)}',
  'tone': (o) => 'Kick tone: ${o.tone.label}',
  'kickSub': (o) => 'Sine sub under the kick: ${_onOff(o.kickSub)}',
  'ending': (o) => 'Ending: ${o.ending.label}',
  'variety': (o) => 'Kick variety: ${o.variety.label}',
  'variation': (o) => 'Variation: ${o.variation.label}',
  'fills': (o) => 'Fills: ${o.fills.label}',
  'pauses': (o) => 'Pauses: ${o.pauses.label}',
  'melody': (o) => 'Kick melody: ${o.melody.label}',
  'power': (o) => 'Kick power: ${o.power.label}',
  'followChords': (o) => 'Kick follows the chords: ${_onOff(o.followChords)}',
  'remixParts': (o) => 'Remix parts: ${_onOff(o.remixParts)}',
  'djMode': (o) => 'DJ mode: ${_onOff(o.djMode)}',
  'djIntro': (o) => 'Mixable intro and outro: ${_onOff(o.djIntro)}',
  'remixFlavor': (o) => 'Remix flavour: ${o.remixFlavor.label}',
  'remixSound': (o) => 'Melody sound: ${o.remixSound.label}',
  'landing': (o) => 'Landing: ${o.landing.label}',
  'shortKicks': (o) => 'Short kicks: ${o.shortKicks.label}',
  'highZaag': (o) => 'High notes: ${o.highZaag.label}',
  'kickChops': (o) => 'Kick chops: ${o.kickChops.label}',
  'holdMix': (o) => 'Long kick mix: ${o.holdMix.label}',
  'longKrach': (o) => 'KRACH kicks: ${o.longKrach.label}',
  'shape': (o) => 'Song parts: ${o.shape.label}',
  'ownFrench': (o) => 'Frenchcore kicks: ${o.ownFrench ? 'new' : 'before'}',
  'newHard': (o) => 'Hardstyle sounds: ${o.newHard ? 'new' : 'before'}',
  'newMixUp': (o) => 'Mix up kicks: ${o.newMixUp ? 'with Snarl' : 'before'}',
  'newUptempo': (o) =>
      'Uptempo kicks: ${o.newUptempo ? 'with Riser and Bites' : 'before'}',
  'moreUptempo': (o) => 'More for Uptempo: ${o.moreUptempo ? 'on' : 'before'}',
  'shortBreaks': (o) => 'Short breaks: ${o.shortBreaks ? 'on' : 'off'}',
  'latinPhrases': (o) => 'Latin phrases: ${o.latinPhrases ? 'on' : 'off'}',
  'autoFx': (o) => 'Effects: ${o.autoFx ? 'on' : 'off'}',
  'smoothVolume': (o) => 'Smooth volume: ${o.smoothVolume ? 'on' : 'off'}',
  'beatCare': (o) => 'Beat check: ${_onOff(o.beatCare)}',
  'closer': (o) => 'Careful listening: ${_onOff(o.closer)}',
  'melodyWriting': (o) => 'Melody notes: ${o.melodyWriting.label}',
  'extraGallops': (o) => 'Extra gallops: ${o.extraGallops.label}',
  'synthTone': (o) => 'Synth sound: ${o.synthTone.label}',
  'vocalDb': (o) =>
      o.vocalDb == 0 ? 'Vocals: off' : 'Vocals ${_signedDb(o.vocalDb)}',
  'vocalAhead': (o) => o.vocalAhead == 0
      ? 'Voice boost: off'
      : 'Voice boost ${_signedDb(o.vocalAhead)}',
  'vocalPump': (o) => 'Vocal pump: ${o.vocalPump.label}',
  'songPlace': (o) => 'Music in the drops: ${o.songPlace.label}',
  'kickDb': (o) => 'Kick level ${_signedDb(o.kickDb)}',
  'sidechain': (o) => 'Ducking ${(o.sidechain * 100).round()}%',
  'pump': (o) => 'Ducking shape: ${o.pump.label}',
  'builds': (o) => 'Kick roll before each drop: ${_onOff(o.builds)}',
  'dropStops': (o) => 'Stop before each drop: ${_onOff(o.dropStops)}',
  'switchUp': (o) => 'Switch up: ${_onOff(o.switchUp)}',
};

/// What [o] changed from [p], readable ('Fills: Off (straight kicks)',
/// 'Kick tempo 170 BPM'); empty when it is [p] as it comes.
List<String> presetDiff(ZaagOptions o, ZaagPreset p) =>
    _diff(o, _presetOptions(p));

List<String> _diff(ZaagOptions o, ZaagOptions from) {
  final a = o.toJson(), b = from.toJson();
  bool differs(String k) =>
      k == 'perc' ? !_samePerc(a, b) : !_sameOptions({k: a[k]}, {k: b[k]});
  return [
    if (differs('targetBpm'))
      'Kick tempo ${o.targetBpm.round()} BPM'
    else if (differs('minBpm') || differs('maxBpm'))
      'Kick tempo range ${o.minBpm.round()}-${o.maxBpm.round()} BPM',
    for (final e in _optionText.entries)
      if (differs(e.key)) e.value(o),
  ];
}

/// Which style [o] (with [mix] taking turns) is. A saved style of the
/// user's ([user], the one picked last) comes first; else the style named
/// in the options, else the first built-in style they match exactly
/// (settings saved before the name was kept). The mix is empty while
/// switch-up is on (its own parts take turns then).
StyleState styleStateOf(ZaagOptions o, List<String> mix, {UserStyle? user}) {
  final m = o.switchUp ? const <String>[] : List<String>.unmodifiable(mix);
  // (A kick of the user's that joins them is one of the mix to look at.)
  final joins = switch (o.designs) {
    final u? when u.mode == DesignMode.join => [ownStyleName(u.ref)],
    _ => const <String>[],
  };
  if (user != null) {
    // The saved mix is part of the saved style; another mix changes it.
    final sameMix = o.switchUp || listEquals(m, _presetsOnly(user.styleMix));
    return (
      base: user.name,
      modified: !user.matches(o) || !sameMix,
      mix: sameMix
          ? joins
          : joins.isEmpty
          ? m
          : [...m, ...joins],
      user: true,
    );
  }
  var p = presetNamed(o.style);
  if (p == null) {
    for (final q in zaagPresets) {
      if (presetMatches(q, o)) {
        p = q;
        break;
      }
    }
  }
  final all = joins.isEmpty ? m : [...m, ...joins];
  if (p == null) return (base: '', modified: false, mix: all, user: false);
  return (base: p.name, modified: !presetMatches(p, o), mix: all, user: false);
}

/// The style as the app shows it: 'Terror', 'Terror (modified)', 'Custom',
/// 'Terror → Zaagahton'.
String styleDisplay(StyleState s) {
  final name = s.base.isEmpty
      ? 'Custom'
      : s.modified
      ? '${styleTitle(s.base)} (modified)'
      : styleTitle(s.base);
  return [name, ...s.mix.map(styleTitle)].join(' → ');
}

/// The style's tag in the file name and the title: 'Terror', 'Custom
/// Terror' (changed), 'Custom' (no style), 'Terror x Zaagahton', 'Terror x
/// Hard +1' (two mixed in), or a saved style's name. Safe in a file name,
/// at most 48 characters.
String styleTag(StyleState s) {
  String tag(String style) => refOfStyle(style) == null ? style : kMyKicks;
  final name = s.base.isEmpty
      ? 'Custom'
      : s.modified
      ? 'Custom ${tag(s.base)}'
      : tag(s.base);
  final mix = s.mix.isEmpty
      ? ''
      : ' x ${tag(s.mix.first)}'
            '${s.mix.length > 1 ? ' +${s.mix.length - 1}' : ''}';
  return _fileSafe('$name$mix');
}

/// [s] without the characters Windows doesn't allow in a file name or
/// control characters, single-spaced, at most 48 characters.
String _fileSafe(String s) {
  var t = s
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (t.length > 48) t = t.substring(0, 48).trimRight();
  return t;
}

/// Where a remake of [r] with the style tag [tag] goes: over [r] when the
/// style is the same, else a new file (the earlier one is kept).
String remakeOutput(ZaagResult r, String tag) =>
    tag == r.tag ? r.output : ZaagService.outputFor(r.input, tag: tag);

/// What [o] changed from the style [s] stands for (empty when nothing did,
/// or there is no style). [user]: the saved style when [s] is one.
List<String> styleChanges(ZaagOptions o, StyleState s, {UserStyle? user}) {
  if (!s.modified) return const [];
  if (s.user && user != null) return _diff(o, user.zaagOptions);
  final p = presetNamed(s.base);
  return p == null ? const [] : presetDiff(o, p);
}

/// Why two songs at [aBpm] and [bBpm] can't share a kick tempo in style
/// [style], and the built-in styles where they can.
String twoSongTempoRefusal(double aBpm, double bBpm, String style) {
  final fit = <String>[];
  for (final p in zaagPresets) {
    final o = ZaagOptions();
    p.apply(o);
    if (twoSongTempo(aBpm, bBpm, o) != null) fit.add(p.name);
  }
  final name = style.isEmpty ? 'this style' : styleTitle(style);
  final list = fit.length <= 1
      ? fit.join()
      : '${fit.take(fit.length - 1).join(', ')} and ${fit.last}';
  return fit.isEmpty
      ? 'These two songs are too far apart in tempo to share one kick tempo.'
      : 'These two songs are too far apart in tempo for $name; '
            '$list ${fit.length == 1 ? 'fits' : 'fit'} both.';
}
