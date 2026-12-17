import 'dart:math' as math;

import 'package:viper4windows/services/hotkey_service.dart';
import 'package:viper4windows/services/soundboard/sound_files.dart';
import 'package:viper4windows/services/voice_service.dart';

/// Which voice effect a sound plays with.
enum SoundFxMode {
  boardDefault('default'),
  none('none'),
  custom('custom');

  const SoundFxMode(this.json);
  final String json;

  static SoundFxMode parse(Object? v) => values.firstWhere(
    (m) => m.json == v,
    orElse: () => SoundFxMode.boardDefault,
  );
}

/// What pressing a sound that is still playing does.
enum RepressAction {
  restart,
  stop;

  static RepressAction parse(Object? v) =>
      values.firstWhere((a) => a.name == v, orElse: () => restart);
}

/// Loudness of a rendered sound (see safe_volume.dart), saved so the page
/// can show it without decoding. [key] is the render it belongs to.
class SoundAnalysis {
  final String key;
  final double lufs; // integrated, LUFS (-120 = silence)
  final double maxMomentary; // loudest 400 ms
  final double maxShortTerm; // loudest 3 s
  final double peakDb; // sample peak, dBFS
  final double duration; // seconds

  const SoundAnalysis({
    this.key = '',
    required this.lufs,
    required this.maxMomentary,
    required this.maxShortTerm,
    required this.peakDb,
    required this.duration,
  });

  SoundAnalysis withKey(String k) => SoundAnalysis(
    key: k,
    lufs: lufs,
    maxMomentary: maxMomentary,
    maxShortTerm: maxShortTerm,
    peakDb: peakDb,
    duration: duration,
  );

  Map<String, dynamic> toJson() => {
    'key': key,
    'lufs': _round(lufs),
    'maxMomentary': _round(maxMomentary),
    'maxShortTerm': _round(maxShortTerm),
    'peakDb': _round(peakDb),
    'duration': _round(duration, 1000),
  };

  static double _round(double v, [int by = 100]) => (v * by).round() / by;

  static SoundAnalysis? fromJson(Object? j) {
    if (j is! Map) return null;
    double? d(String k, double lo, double hi) {
      final v = j[k];
      return v is num && v.isFinite ? v.toDouble().clamp(lo, hi) : null;
    }

    final lufs = d('lufs', -120, 20);
    final mom = d('maxMomentary', -120, 20);
    final short = d('maxShortTerm', -120, 20);
    final peak = d('peakDb', -120, 20);
    final dur = d('duration', 0, 3600);
    if ([lufs, mom, short, peak, dur].contains(null)) return null;
    return SoundAnalysis(
      key: j['key'] is String ? j['key'] as String : '',
      lufs: lufs!,
      maxMomentary: mom!,
      maxShortTerm: short!,
      peakDb: peak!,
      duration: dur!,
    );
  }
}

/// Effect settings from soundboard.json; the defaults when [j] isn't a map
/// or has a value of the wrong type.
VoiceFxSettings loadFx(Object? j) {
  if (j is! Map) return VoiceFxSettings();
  try {
    return VoiceFxSettings()..load(j);
  } on TypeError {
    return VoiceFxSettings();
  }
}

/// A new random sound id: "s" and 10 base-36 characters.
String newSoundId([math.Random? random]) {
  final r = random ?? math.Random.secure();
  const chars = '0123456789abcdefghijklmnopqrstuvwxyz';
  return 's${List.generate(10, (_) => chars[r.nextInt(36)]).join()}';
}

/// One sound of the soundboard. [file] is a file name in the soundboard
/// folder, never a path.
class Sound {
  Sound({
    required this.id,
    required this.name,
    required this.file,
    this.volume = 1.0,
    this.hotkey,
    this.fxMode = SoundFxMode.boardDefault,
    VoiceFxSettings? fxCustom,
    this.loop = false,
    this.trimStart = 0,
    this.trimEnd = 0,
    this.sourceUrl,
    this.sourcePage,
    this.analysis,
  }) : fxCustom = fxCustom ?? VoiceFxSettings();

  String id;
  String name;
  String file;
  double volume; // 0..2
  HotkeyBinding? hotkey;
  SoundFxMode fxMode;
  VoiceFxSettings fxCustom;
  bool loop;
  double trimStart; // seconds
  double trimEnd; // seconds, 0 = the end of the file
  String? sourceUrl; // where it was downloaded from (null = a local file)
  String? sourcePage;
  SoundAnalysis? analysis;

  /// The file is gone (or the entry is broken): it can't play. Not saved.
  bool missing = false;

  /// It was longer than [maxSeconds] and was cut when added. Not saved.
  bool shortened = false;

  /// Longest a sound plays, seconds.
  static const maxSeconds = 120.0;
  static const maxTrim = 3600.0;

  bool get trimmed => trimStart > 0 || trimEnd > 0;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'file': file,
    'volume': volume,
    'hotkey': hotkey?.toJson(),
    'fx': fxMode.json,
    'fxCustom': fxCustom.toJson(),
    'loop': loop,
    'trimStart': trimStart,
    'trimEnd': trimEnd,
    'sourceUrl': sourceUrl,
    'sourcePage': sourcePage,
    'analysis': analysis?.toJson(),
  };

  static double _d(Object? v, double def, double lo, double hi) {
    final n = v is num && v.isFinite ? v.toDouble() : def;
    return n.clamp(lo, hi);
  }

  /// A shortcut from soundboard.json, or null unless the capture dialog
  /// could have made it: Ctrl, Alt or Win with the key, or alone only for
  /// F13-F24 and the numpad (a plain letter would be taken from every
  /// app).
  static HotkeyBinding? hotkeyFromJson(Object? j) {
    final b = HotkeyBinding.fromJson(j);
    if (b == null) return null;
    const all = modAlt | modCtrl | modShift | modWin;
    if (b.mods & ~all != 0 || b.vk <= 0 || b.vk > 0xFE) return null;
    if (b.mods & (modAlt | modCtrl | modWin) != 0) return b;
    return b.mods == 0 && isPlainHotkeyKey(b.vk) ? b : null;
  }

  /// The sound in [j], every value clamped; null when it has no file
  /// entry at all. A file that isn't a plain name is never opened (nor
  /// saved again): the entry stays, as missing, also after the next save
  /// and load (its file is then '').
  static Sound? fromJson(Map j) {
    final file = j['file'];
    if (file is! String) return null;
    final id = j['id'];
    final name = j['name'];
    final fx = loadFx(j['fxCustom']);
    final start = _d(j['trimStart'], 0, 0, maxTrim);
    var end = _d(j['trimEnd'], 0, 0, maxTrim);
    if (end != 0 && end <= start) end = 0;
    String? url(Object? v) => v is String && v.isNotEmpty ? v : null;
    final ok = isPlainSoundFileName(file);
    return Sound(
      id: id is String && RegExp(r'^s[0-9a-z]{4,20}$').hasMatch(id)
          ? id
          : newSoundId(),
      name: name is String && name.trim().isNotEmpty
          ? name.trim()
          : soundStem(ok ? file : 'Sound'),
      // A path or ".." is never opened: the entry stays, as missing.
      file: ok ? file : '',
      volume: _d(j['volume'], 1, 0, 2),
      hotkey: hotkeyFromJson(j['hotkey']),
      fxMode: SoundFxMode.parse(j['fx']),
      fxCustom: fx,
      loop: j['loop'] == true,
      trimStart: start,
      trimEnd: end,
      sourceUrl: url(j['sourceUrl']),
      sourcePage: url(j['sourcePage']),
      analysis: SoundAnalysis.fromJson(j['analysis']),
    )..missing = !ok;
  }
}

/// Everything in soundboard.json.
class SoundboardSettings {
  static const version = 1;

  double masterVolume = 1.0; // 0..1
  bool safeVolume = true;
  bool playToMic = true;

  /// Where "Play into the mic" sends sounds: [micOutput] (the mic mix on
  /// the Voice page) or a virtual mic's playback device id.
  String output = micOutput;
  static const micOutput = 'mic:';
  bool hearIt = true;
  double hearVolume = 0.6; // 0..1
  bool overlap = true;

  /// Off: the sounds' own shortcuts do nothing (and other apps get those
  /// keys back); each sound keeps its shortcut for when they are on again.
  bool shortcutsOn = true;
  RepressAction repress = RepressAction.restart;
  VoiceFxSettings defaultFx = VoiceFxSettings();
  List<Sound> sounds = [];

  Map<String, dynamic> toJson() => {
    'version': version,
    'masterVolume': masterVolume,
    'safeVolume': safeVolume,
    'playToMic': playToMic,
    'output': output,
    'hearIt': hearIt,
    'hearVolume': hearVolume,
    'overlap': overlap,
    'shortcutsOn': shortcutsOn,
    'repress': repress.name,
    'defaultFx': defaultFx.toJson(),
    'sounds': [for (final s in sounds) s.toJson()],
  };

  static double _d(Object? v, double def, double lo, double hi) {
    final n = v is num && v.isFinite ? v.toDouble() : def;
    return n.clamp(lo, hi);
  }

  static bool _b(Object? v, bool def) => v is bool ? v : def;

  /// Each value is checked on its own: a wrong one falls back to its
  /// default instead of losing the whole file.
  void load(Map j) {
    masterVolume = _d(j['masterVolume'], masterVolume, 0, 1);
    safeVolume = _b(j['safeVolume'], safeVolume);
    playToMic = _b(j['playToMic'], playToMic);
    final out = j['output'];
    output = out is String && out.isNotEmpty && out.length <= 512
        ? out
        : micOutput;
    hearIt = _b(j['hearIt'], hearIt);
    hearVolume = _d(j['hearVolume'], hearVolume, 0, 1);
    overlap = _b(j['overlap'], overlap);
    shortcutsOn = _b(j['shortcutsOn'], shortcutsOn);
    if (j.containsKey('repress')) repress = RepressAction.parse(j['repress']);
    if (j['defaultFx'] is Map) defaultFx = loadFx(j['defaultFx']);
    final list = j['sounds'];
    if (list is List) {
      final ids = <String>{};
      sounds = [
        for (final e in list)
          if (e is Map) ?Sound.fromJson(e),
      ];
      for (final s in sounds) {
        while (!ids.add(s.id)) {
          s.id = newSoundId();
        }
      }
    }
  }
}
