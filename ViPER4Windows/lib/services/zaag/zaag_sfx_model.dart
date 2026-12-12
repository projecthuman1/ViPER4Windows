// Sound FX for Zaagify: the sounds the user picked (air horns, tags,
// risers), where and how often they go, their effect, what the job gets and
// the hits it placed. Saved under 'sfx' in zaag.json, apart from the style
// options, so a style never shows as "(modified)" because of them.
import 'dart:io';
import 'dart:math' as math;

import 'package:viper4windows/services/soundboard/sound_files.dart';
import 'package:viper4windows/services/voice_service.dart';

/// Longest part of a sound that is used, seconds.
const kSfxMaxBodySec = 20.0;

/// The ffmpeg filter that decodes a sound from [trimStart] to [trimEnd]
/// seconds (0 = the end), at most [kSfxMaxBodySec] and a half.
String sfxDecodeFilter(double trimStart, double trimEnd) {
  String f(double v) => v.toStringAsFixed(3);
  final start = trimStart > 0 ? trimStart : 0.0;
  final cap = start + kSfxMaxBodySec + 0.5;
  final end = trimEnd > start ? math.min(trimEnd, cap) : cap;
  return 'atrim=start=${f(start)}:end=${f(end)},asetpts=N/SR/TB';
}

/// Where a sound goes in the edit.
enum SfxPlacementPreset {
  auto(
    'Auto (fits the sound)',
    'Short hits land on the drops, risers end on the drop, voices go in the '
        'breaks and intro.',
  ),
  dropTag('Drop tag', 'On the first beat of the drop.'),
  preDrop(
    'Pre-drop (ends on the drop)',
    'Ends exactly on the drop; risers build into it.',
  ),
  buildPeak(
    'In the gap before the drop',
    'Plays in the silence just before the drop.',
  ),
  afterDrop(
    'After the drop',
    'A bar or two into the drop, or on its stops and chops.',
  ),
  breakAccent(
    'Break accent',
    'Where a drop ends and the break begins, or leading into the build.',
  ),
  introOutro('Intro and ending', 'At the start and where the kicks stop.'),
  signature(
    'Signature',
    'Like a producer tag: the intro, then the first and last drop.',
  ),
  sprinkle(
    'Sprinkle',
    'Spread over chops, stops and breaks across the whole edit.',
  );

  final String label, help;
  const SfxPlacementPreset(this.label, this.help);

  /// The label without its note in brackets, lowercase ('pre-drop').
  String get short => label.split(' (').first.toLowerCase();
}

/// How often a sound plays.
enum SfxAmount {
  once('Once'),
  few('A few times'), // the default
  some('Some'),
  often('Often'),
  lots('Lots');

  final String label;
  const SfxAmount(this.label);
}

/// The kind of place a hit landed in.
enum SfxSlotKind {
  intro('intro'),
  breakStart('break'),
  breakEnd('into build'),
  preDrop('pre-drop'),
  gap('gap'),
  onDrop('drop'),
  afterDrop('after drop'),
  chop('chop'),
  outro('ending');

  final String label;
  const SfxSlotKind(this.label);
}

T _enum<T extends Enum>(List<T> values, Object? name, T def) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return def;
}

double _num(Object? v, double def, double lo, double hi) {
  final n = v is num && v.isFinite ? v.toDouble() : def;
  return n.clamp(lo, hi);
}

String? _url(Object? v) => v is String && v.trim().isNotEmpty ? v : null;

/// Effect settings from JSON; the defaults when [j] isn't a map or has a
/// value of the wrong type.
VoiceFxSettings _fx(Object? j) {
  if (j is! Map) return VoiceFxSettings();
  try {
    return VoiceFxSettings()..load(j);
  } on TypeError {
    return VoiceFxSettings();
  }
}

/// A new random sound id: 12 hex digits.
String newSfxId([math.Random? random]) {
  final r = random ?? math.Random.secure();
  return List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join();
}

/// One sound the user added. [file] is a plain file name in the Zaagify
/// SFX folder (Zaagify keeps its own copy), never a path.
class SfxSound {
  SfxSound({
    required this.id,
    required this.name,
    required this.file,
    this.origin = 'File',
    this.sourceUrl,
    this.trimStart = 0,
    this.trimEnd = 0,
    this.placement = SfxPlacementPreset.auto,
    this.amount = SfxAmount.few,
    this.levelDb = 0,
    VoiceFxSettings? fx,
    this.syncEcho = true,
    this.tuneToKey = false,
  }) : fx = fx ?? VoiceFxSettings();

  static const maxNameLength = 100;
  static const minLevelDb = -12.0, maxLevelDb = 6.0;
  static const origins = ['Soundboard', 'File', 'myinstants'];

  final String id; // random 12-hex; stable key
  String name; // display, <= 100 chars
  String file; // plain name in sfxDir
  String origin; // 'Soundboard' | 'File' | 'myinstants'
  String? sourceUrl; // myinstants sound URL (for isAdded)
  double trimStart, trimEnd; // seconds, 0 = none
  SfxPlacementPreset placement;
  SfxAmount amount;
  double levelDb; // -12..+6, 0 = as loud as the music
  VoiceFxSettings fx; // fx.on = the per-sound enable toggle
  bool syncEcho; // snap echo delay to the tempo
  bool tuneToKey; // pitch the sound to the song key

  /// Its file isn't in [sfxDir] (or its name isn't a plain file name).
  bool missingIn(String sfxDir) =>
      !isPlainSoundFileName(file) || !fileIn(sfxDir).existsSync();

  File fileIn(String sfxDir) => File('$sfxDir\\$file');

  SfxSound copy() => SfxSound(
    id: id,
    name: name,
    file: file,
    origin: origin,
    sourceUrl: sourceUrl,
    trimStart: trimStart,
    trimEnd: trimEnd,
    placement: placement,
    amount: amount,
    levelDb: levelDb,
    fx: VoiceFxSettings()..load(fx.toJson()),
    syncEcho: syncEcho,
    tuneToKey: tuneToKey,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'file': file,
    'origin': origin,
    'sourceUrl': sourceUrl,
    'trimStart': trimStart,
    'trimEnd': trimEnd,
    'placement': placement.name,
    'amount': amount.name,
    'levelDb': levelDb,
    'fx': fx.toJson(),
    'syncEcho': syncEcho,
    'tuneToKey': tuneToKey,
  };

  /// The sound in [j], every value clamped; null when it has no usable
  /// name or file (a path or a file that isn't a sound is never opened).
  static SfxSound? fromJson(Object? j) {
    if (j is! Map) return null;
    final file = j['file'];
    if (file is! String ||
        !isPlainSoundFileName(file) ||
        !soundExtensions.contains(soundExtension(file))) {
      return null;
    }
    final rawName = j['name'];
    if (rawName is! String || rawName.trim().isEmpty) return null;
    var name = rawName.trim();
    if (name.length > maxNameLength) name = name.substring(0, maxNameLength);
    final id = j['id'];
    final start = _num(j['trimStart'], 0, 0, 3600);
    var end = _num(j['trimEnd'], 0, 0, 3600);
    if (end != 0 && end <= start) end = 0;
    final origin = j['origin'];
    return SfxSound(
      id: id is String && RegExp(r'^[0-9a-z]{4,32}$').hasMatch(id)
          ? id
          : newSfxId(),
      name: name,
      file: file,
      origin: origins.contains(origin) ? origin as String : 'File',
      sourceUrl: _url(j['sourceUrl']),
      trimStart: start,
      trimEnd: end,
      placement: _enum(
        SfxPlacementPreset.values,
        j['placement'],
        SfxPlacementPreset.auto,
      ),
      amount: _enum(SfxAmount.values, j['amount'], SfxAmount.few),
      levelDb: _num(j['levelDb'], 0, minLevelDb, maxLevelDb),
      fx: _fx(j['fx']),
      syncEcho: j['syncEcho'] is bool ? j['syncEcho'] as bool : true,
      tuneToKey: j['tuneToKey'] == true,
    );
  }
}

/// The Sound FX settings: on/off and up to [maxSounds] sounds.
class SfxSettings {
  static const maxSounds = 4;
  bool on = false;
  List<SfxSound> sounds = [];

  bool get canAdd => sounds.length < maxSounds;

  Map<String, dynamic> toJson() => {
    'v': 1,
    'on': on,
    'sounds': [for (final s in sounds) s.toJson()],
  };

  /// Tolerant: anything missing or broken gives the defaults (off, no
  /// sounds); bad sounds and repeated ids are dropped, at most [maxSounds]
  /// are read.
  static SfxSettings fromJson(Object? j) {
    final s = SfxSettings();
    if (j is! Map) return s;
    s.on = j['on'] == true;
    final list = j['sounds'];
    if (list is List) {
      final ids = <String>{};
      for (final e in list) {
        if (s.sounds.length >= maxSounds) break;
        final snd = SfxSound.fromJson(e);
        if (snd != null && ids.add(snd.id)) s.sounds.add(snd);
      }
    }
    return s;
  }

  /// 'air horn: a few times, pre-drop · riser: once' ('' when off or
  /// empty). The placement is left out when it is Auto.
  String summary() {
    if (!on || sounds.isEmpty) return '';
    return [
      for (final s in sounds)
        '${s.name}: ${s.amount.label.toLowerCase()}'
            '${s.placement == SfxPlacementPreset.auto ? '' : ', ${s.placement.short}'}',
    ].join(' · ');
  }
}

/// One sound as the job gets it (plain data, crosses the isolate).
class SfxJobSound {
  final String path, name;
  final double trimStart, trimEnd, levelDb;
  final SfxPlacementPreset placement;
  final SfxAmount amount;
  final Map<String, dynamic> fx; // VoiceFxSettings.toJson()
  final bool syncEcho, tuneToKey;

  const SfxJobSound({
    required this.path,
    required this.name,
    this.trimStart = 0,
    this.trimEnd = 0,
    this.levelDb = 0,
    this.placement = SfxPlacementPreset.auto,
    this.amount = SfxAmount.few,
    this.fx = const {},
    this.syncEcho = true,
    this.tuneToKey = false,
  });

  Map<String, dynamic> toJson() => {
    'path': path,
    'name': name,
    'trimStart': trimStart,
    'trimEnd': trimEnd,
    'levelDb': levelDb,
    'placement': placement.name,
    'amount': amount.name,
    'fx': fx,
    'syncEcho': syncEcho,
    'tuneToKey': tuneToKey,
  };

  static SfxJobSound fromJson(Map j) => SfxJobSound(
    path: j['path'] is String ? j['path'] as String : '',
    name: j['name'] is String ? j['name'] as String : '',
    trimStart: _num(j['trimStart'], 0, 0, 3600),
    trimEnd: _num(j['trimEnd'], 0, 0, 3600),
    levelDb: _num(j['levelDb'], 0, SfxSound.minLevelDb, SfxSound.maxLevelDb),
    placement: _enum(
      SfxPlacementPreset.values,
      j['placement'],
      SfxPlacementPreset.auto,
    ),
    amount: _enum(SfxAmount.values, j['amount'], SfxAmount.few),
    fx: _fx(j['fx']).toJson(),
    syncEcho: j['syncEcho'] is bool ? j['syncEcho'] as bool : true,
    tuneToKey: j['tuneToKey'] == true,
  );
}

/// What a Zaagify job gets for its sound FX.
class SfxJob {
  final List<SfxJobSound> sounds;
  final List<String> notes; // e.g. missing-file notes from resolving
  const SfxJob(this.sounds, {this.notes = const []});

  bool get isEmpty => sounds.isEmpty;

  Map<String, dynamic> toJson() => {
    'sounds': [for (final s in sounds) s.toJson()],
    'notes': notes,
  };

  static SfxJob? fromJson(Object? j) {
    if (j is! Map) return null;
    final list = j['sounds'];
    final notes = j['notes'];
    return SfxJob(
      [
        if (list is List)
          for (final e in list)
            if (e is Map && e['path'] is String) SfxJobSound.fromJson(e),
      ],
      notes: [
        if (notes is List)
          for (final n in notes)
            if (n is String) n,
      ],
    );
  }
}

/// The job for [s] with its files in [sfxDir]. Null when it is off or has
/// no sounds. Missing files are skipped with a note; when every sound is
/// missing the job is empty ([SfxJob.isEmpty]) but keeps its notes.
SfxJob? resolveSfxJob(SfxSettings s, String sfxDir) {
  if (!s.on || s.sounds.isEmpty) return null;
  final sounds = <SfxJobSound>[];
  final notes = <String>[];
  for (final snd in s.sounds) {
    if (snd.missingIn(sfxDir)) {
      notes.add('Sound FX: "${snd.name}" is missing (skipped)');
      continue;
    }
    sounds.add(
      SfxJobSound(
        path: snd.fileIn(sfxDir).path,
        name: snd.name,
        trimStart: snd.trimStart,
        trimEnd: snd.trimEnd,
        levelDb: snd.levelDb,
        placement: snd.placement,
        amount: snd.amount,
        fx: snd.fx.toJson(),
        syncEcho: snd.syncEcho,
        tuneToKey: snd.tuneToKey,
      ),
    );
  }
  return SfxJob(sounds, notes: notes);
}

/// One placed hit as rendered (output seconds).
class SfxHit {
  final int sound; // index in SfxJob.sounds
  final String name;
  final SfxSlotKind kind;
  final double start, anchor, end; // audio start, grid anchor, audio end
  final int drop; // 1-based drop number, 0 = none
  final double gainDb;

  const SfxHit({
    required this.sound,
    required this.name,
    required this.kind,
    required this.start,
    required this.anchor,
    required this.end,
    this.drop = 0,
    this.gainDb = 0,
  });

  Map<String, dynamic> toJson() => {
    'sound': sound,
    'name': name,
    'kind': kind.name,
    'start': start,
    'anchor': anchor,
    'end': end,
    'drop': drop,
    'gainDb': gainDb,
  };

  /// Null when [j] isn't a hit (no kind, times that aren't numbers, an end
  /// before the start).
  static SfxHit? fromJson(Object? j) {
    if (j is! Map) return null;
    double? d(String k) {
      final v = j[k];
      return v is num && v.isFinite ? v.toDouble() : null;
    }

    final sound = j['sound'];
    final kind = SfxSlotKind.values.where((k) => k.name == j['kind']);
    final start = d('start'), anchor = d('anchor'), end = d('end');
    if (sound is! int ||
        sound < 0 ||
        kind.isEmpty ||
        start == null ||
        anchor == null ||
        end == null ||
        end < start) {
      return null;
    }
    final drop = j['drop'];
    return SfxHit(
      sound: sound,
      name: j['name'] is String ? j['name'] as String : '',
      kind: kind.first,
      start: start,
      anchor: anchor,
      end: end,
      drop: drop is int && drop > 0 ? drop : 0,
      gainDb: d('gainDb') ?? 0,
    );
  }
}

String _clock(double s) {
  final t = math.max(0, s).floor();
  return '${t ~/ 60}:${(t % 60).toString().padLeft(2, '0')}';
}

/// 'air horn ×3 (pre-drop 1:31, drop 1:32, break 2:40)' per sound, in the
/// order of the sounds, joined by '; ' ('' without hits).
String sfxHitSummary(List<SfxHit> hits) {
  final bySound = <int, List<SfxHit>>{};
  for (final h in hits) {
    (bySound[h.sound] ??= []).add(h);
  }
  final keys = bySound.keys.toList()..sort();
  return [
    for (final k in keys)
      () {
        final hs = bySound[k]!..sort((a, b) => a.start.compareTo(b.start));
        final count = hs.length > 1 ? ' ×${hs.length}' : '';
        final where = hs.map((h) => '${h.kind.label} ${_clock(h.start)}');
        return '${hs.first.name}$count (${where.join(', ')})';
      }(),
  ].join('; ');
}

/// A sound FX problem to show the user (English).
class SfxException implements Exception {
  final String message;
  const SfxException(this.message);

  @override
  String toString() => message;
}
