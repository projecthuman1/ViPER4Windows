// Music analysis for Zaagify: tempo, beat grid, bars, key and sections.
//
// Pure Dart (runs in a background isolate). Works on mono audio; the render
// step uses the results to place and tune the kicks.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_beat_doctor.dart';

import 'zaag_key.dart';

export 'zaag_key.dart'
    show keyCode, keyCodeRoot, keyCodeMinor, keyCodeName, scaleSetOf;

// ---------------------------------------------------------------- FFT

/// In-place radix-2 complex FFT (n a power of two).
class Fft {
  final int n;
  final Float64List _cos;
  final Float64List _sin;
  final Int32List _rev;

  Fft(this.n)
    : _cos = Float64List(n ~/ 2),
      _sin = Float64List(n ~/ 2),
      _rev = Int32List(n) {
    for (var i = 0; i < n ~/ 2; i++) {
      _cos[i] = math.cos(-2 * math.pi * i / n);
      _sin[i] = math.sin(-2 * math.pi * i / n);
    }
    final bits = (math.log(n) / math.ln2).round();
    for (var i = 0; i < n; i++) {
      var r = 0;
      for (var b = 0; b < bits; b++) {
        if (i & (1 << b) != 0) r |= 1 << (bits - 1 - b);
      }
      _rev[i] = r;
    }
  }

  void run(Float64List re, Float64List im) {
    for (var i = 0; i < n; i++) {
      final j = _rev[i];
      if (j > i) {
        final tr = re[i];
        re[i] = re[j];
        re[j] = tr;
        final ti = im[i];
        im[i] = im[j];
        im[j] = ti;
      }
    }
    for (var size = 2; size <= n; size <<= 1) {
      final half = size >> 1;
      final step = n ~/ size;
      for (var start = 0; start < n; start += size) {
        for (var k = 0; k < half; k++) {
          final c = _cos[k * step];
          final s = _sin[k * step];
          final a = start + k;
          final b = a + half;
          final xr = re[b] * c - im[b] * s;
          final xi = re[b] * s + im[b] * c;
          re[b] = re[a] - xr;
          im[b] = im[a] - xi;
          re[a] += xr;
          im[a] += xi;
        }
      }
    }
  }
}

// ---------------------------------------------------------------- results

const noteNames = [
  'C',
  'C#',
  'D',
  'D#',
  'E',
  'F',
  'F#',
  'G',
  'G#',
  'A',
  'A#',
  'B',
];

class SongKey {
  final int root; // pitch class 0 = C
  final bool minor;
  final double confidence; // correlation 0..1
  const SongKey(this.root, this.minor, this.confidence);
  @override
  String toString() => '${noteNames[root]}${minor ? 'm' : ''}';
}

class Analysis {
  final double bpm;

  /// Beat times in seconds, covering the whole song: an exact grid for
  /// steady songs, the tracked beats for songs with a drifting tempo.
  final List<double> beats;

  /// Index into [beats] of the first downbeat (beat 1 of a bar).
  final int downbeat;
  final SongKey key;

  /// Loudness (dB) per bar, bars start at beats[downbeat + 4 * i] (bars
  /// before the first downbeat are ignored).
  final List<double> barDb;

  /// Loudness (dB) per bar below 150 Hz (kick drum and bass).
  final List<double> barLowDb;

  /// Loudness (dB) per bar from 200 Hz to 8 kHz: the chords, leads and
  /// voice, which a chorus adds and a bass-only break lacks. Empty when not
  /// measured (results from older versions).
  final List<double> barMidDb;

  /// How busy each bar is (0..1): the mean spectral flux of its frames
  /// over that of the song's busiest bars (the 95th percentile). Empty
  /// when not measured.
  final List<double> barDensity;

  /// Chord root (pitch class) per bar, for kicks that follow the bassline.
  final List<int> barRoots;
  final double duration;

  /// false when the tempo drifts (live drums), so [beats] follow the song.
  final bool steady;

  /// How far the tempo wanders over the song (BPM, smoothed); large for
  /// live recordings, near 0 for songs made on a grid.
  final double tempoDrift;

  /// Share of 8-second windows where the beats sit on the song's hits
  /// rather than beside them (see [beatLock]); 1 = locked everywhere.
  /// 0 when not measured (results from older versions).
  final double beatLock;

  /// What the second look at the beat did about it.
  final BeatFix beatFix;

  /// Onset strength on the beats over half a beat later (see
  /// [lockOnHalf]); 0 when not measured.
  final double lockOnHalf;

  /// The song's bass note frequency in Hz: median and upper quartile of
  /// the strongest 30-130 Hz peak in the bars with bass (0: no bass found,
  /// or not measured).
  final double bassHz;
  final double bassHzQ75;

  /// How clearly the bass plays one note: the median of [barBassClarity]
  /// over the bars with bass. About 0.35 and up is a clear bassline that a
  /// kick can match; low values mean a muddy or busy low end.
  final double bassClarity;

  /// Per bar: the strongest bass note's share of all bass notes (0..1),
  /// and that note's pitch class (the bar's chord root when there is no
  /// bass). Empty when not measured.
  final List<double> barBassClarity;
  final List<int> barBassPc;

  /// The song's tuning in cents from A440 (A=431 Hz is about -37), 0 when
  /// it is within 12 cents of A440 or unclear (see [estimateTuning]). The
  /// chroma, the bass notes and the key are read against it, and the kicks
  /// and percussion are tuned to it.
  final double tuningCents;

  /// The fraction of a semitone the edit moves the song by on top of the
  /// whole semitones its notes moved by ([scaled]: "sped up" mode moves
  /// the pitch with the speed, +0.6 semitones is 1 semitone and -40 cents
  /// here), in cents. Only the key readout ([keyDetails]) adds it to
  /// [tuningCents]; the notes are read against [tuningCents] alone.
  final double shiftCents;

  /// Per bar: the bass note in Hz (the median of the strongest 30-130 Hz
  /// peak, 0 = none) and the share of the bar's frames within 30 cents of
  /// it (1 = one steady note). Unlike [barBassClarity] this does not
  /// depend on the note grid, so a bass between two notes still reads as
  /// stable. A pitch shift moves it by whole semitones, like the key.
  /// Empty when not measured.
  final List<double> barBassHz;
  final List<double> barBassStable;

  /// Per bar: the key in force (root + 12 for minor, see [keyCode]) and
  /// how sure the key analyzer is of it there (0..1). Empty when not
  /// measured (then every bar is in [key]).
  final List<int> barKey;
  final List<double> barKeyConf;

  /// Per bar: how sure the chord root in [barRoots] is (0..1; see
  /// [chordRoot]). Empty when not measured (every root counts as sure).
  final List<double> barRootConf;

  /// Per bar: its strongest pitch classes in the key chroma, up to
  /// 4, strongest first (see [barTopPcsOf]): what the bar plays, for the
  /// safe-note ladder to check a chord root against. Empty when not
  /// measured (then roots are taken as read).
  final List<List<int>> barTopPcs;

  /// Two per bar (its first and second half): the note the bass or the
  /// chord plays there (a pitch class) in a bar that changes chord halfway,
  /// -1 twice in a bar that holds one (see [halfNotesOf]). Empty when not
  /// measured: then every bar holds one chord.
  final List<int> halfNotes;

  /// How sure the key analyzer is of [key] (0..1; 0 = not measured, then
  /// [SongKey.confidence] is all there is), the next best key (a key code,
  /// -1 = none) and how much worse that one fits.
  final double keySure;
  final int keyRunnerUp;
  final double keyMargin;

  /// Per bar: how much the music changes there (0..1; see [phraseGridOf]).
  /// Empty when not measured.
  final List<double> barNovelty;

  /// The bar (0..7) the song's 8-bar phrases start on, counted from its
  /// first bar, and how sure that is (0..1; under 0.15 the grid is taken
  /// to start on bar 0). 0 and 0 when not measured.
  final int phraseBar;
  final double phraseSure;

  /// Per bar: how much it belongs to the song's hook, its most repeated
  /// part (0..1; see [barHookOf]). Empty when not measured.
  final List<double> barHook;

  /// How the edit goes through the song this is of (see SongCut in
  /// zaag_recut.dart): the bars here are those it plays, in its order. Empty:
  /// the song as it is.
  final String cut;

  /// The dice of a song whose parts the user moved (see SongOrder in
  /// zaag_edits.dart): the seed of the song as it was ([songSeed]; null: its
  /// own), and which 4-bar block each one here was. A part that is moved keeps
  /// its riffs and fills that way. Empty: every block is where it was.
  final int? seed;
  final List<int> home;

  /// Whether an edit of it is planned with a closer ear: for what chords the bars
  /// play, where the edit starts, and how its long kicks end. (Edits from before
  /// stay as they were made.)
  final bool closer;

  const Analysis({
    required this.bpm,
    required this.beats,
    required this.downbeat,
    required this.key,
    required this.barDb,
    this.barLowDb = const [],
    this.barMidDb = const [],
    this.barDensity = const [],
    this.barRoots = const [],
    required this.duration,
    this.steady = true,
    this.tempoDrift = 0,
    this.beatLock = 0,
    this.beatFix = BeatFix.none,
    this.lockOnHalf = 0,
    this.bassHz = 0,
    this.bassHzQ75 = 0,
    this.bassClarity = 0,
    this.barBassClarity = const [],
    this.barBassPc = const [],
    this.tuningCents = 0,
    this.shiftCents = 0,
    this.barBassHz = const [],
    this.barBassStable = const [],
    this.barKey = const [],
    this.barKeyConf = const [],
    this.barRootConf = const [],
    this.barTopPcs = const [],
    this.halfNotes = const [],
    this.keySure = 0,
    this.keyRunnerUp = -1,
    this.keyMargin = 0,
    this.barNovelty = const [],
    this.phraseBar = 0,
    this.phraseSure = 0,
    this.barHook = const [],
    this.cut = '',
    this.seed,
    this.home = const [],
    this.closer = false,
  });

  /// The number the dice of block [b] are thrown with.
  int diceOf(int b) => b >= 0 && b < home.length ? home[b] : b;

  /// The same with the dice of the song [seed] is of, its blocks from [home].
  Analysis withDice(int? seed, List<int> home) => _copy(seed: seed, home: home);

  /// The same with [closer] on.
  Analysis get heardClosely => _copy(closer: true);

  /// Bar [b] starts an 8-bar phrase (a phrase line).
  bool isPhraseLine(int b) => b >= 0 && (b - phraseBar) % 8 == 0;

  /// Bar [b] starts the second half of a phrase (a half line).
  bool isHalfLine(int b) => b >= 0 && (b - phraseBar) % 8 == 4;

  double get beatSec => 60 / bpm;

  /// The key in force in [bar] (the song's [key] when not measured).
  SongKey keyAt(int bar) {
    if (barKey.isEmpty) return key;
    final c = barKey[bar.clamp(0, barKey.length - 1)];
    final root = keyCodeRoot(c), minor = keyCodeMinor(c);
    if (root == key.root && minor == key.minor) return key;
    return SongKey(root, minor, key.confidence);
  }

  /// The stable bass note of [bar] as a pitch class against the song's
  /// tuning, or null when the bar has no bass that holds one note (at
  /// least [stable] of its frames within 30 cents of the median).
  int? stableBassPc(int bar, {double stable = 0.6}) {
    if (barBassHz.isEmpty || barBassStable.isEmpty) return null;
    final b = bar.clamp(0, barBassHz.length - 1);
    final hz = barBassHz[b];
    if (hz <= 0 || barBassStable[b] < stable) return null;
    final midi = 12 * math.log(hz / 440) / math.ln2 + 69 - tuningCents / 100;
    return (midi.round() % 12 + 12) % 12;
  }

  /// How far [bar]'s bass ([barBassHz], a median) sits off the song's note
  /// grid, in cents (-50..50; 0 without one). A bass alternating two notes
  /// has its median between them, 25-50 cents off.
  double bassOffGridCents(int bar) {
    if (barBassHz.isEmpty) return 0;
    final hz = barBassHz[bar.clamp(0, barBassHz.length - 1)];
    if (hz <= 0) return 0;
    final midi = 12 * math.log(hz / 440) / math.ln2 + 69 - tuningCents / 100;
    return 100 * (midi - midi.round());
  }

  /// The same song with its bars counted from a phrase line or a half line
  /// (see [phraseBar]): the first `phraseBar % 4` bars go before bar 0
  /// (they play as the song's lead-in), so the planner's 4-bar blocks start
  /// on the song's phrases. Unchanged when they already do.
  Analysis phraseAligned() {
    final k = phraseBar % 4;
    if (k == 0 || bars <= k + 8) return this;
    List<T> cut<T>(List<T> v, [int per = 1]) =>
        v.length > per * k ? v.sublist(per * k) : (v.isEmpty ? v : <T>[]);
    return Analysis(
      closer: closer,
      bpm: bpm,
      beats: beats,
      downbeat: downbeat + 4 * k,
      key: key,
      barDb: cut(barDb),
      barLowDb: cut(barLowDb),
      barMidDb: cut(barMidDb),
      barDensity: cut(barDensity),
      barRoots: cut(barRoots),
      duration: duration,
      steady: steady,
      tempoDrift: tempoDrift,
      beatLock: beatLock,
      beatFix: beatFix,
      lockOnHalf: lockOnHalf,
      bassHz: bassHz,
      bassHzQ75: bassHzQ75,
      bassClarity: bassClarity,
      barBassClarity: cut(barBassClarity),
      barBassPc: cut(barBassPc),
      tuningCents: tuningCents,
      shiftCents: shiftCents,
      barBassHz: cut(barBassHz),
      barBassStable: cut(barBassStable),
      barKey: cut(barKey),
      barKeyConf: cut(barKeyConf),
      barRootConf: cut(barRootConf),
      barTopPcs: cut(barTopPcs),
      halfNotes: cut(halfNotes, 2),
      keySure: keySure,
      keyRunnerUp: keyRunnerUp,
      keyMargin: keyMargin,
      barNovelty: cut(barNovelty),
      phraseBar: phraseBar - k,
      phraseSure: phraseSure,
      barHook: cut(barHook),
    );
  }

  /// "A minor · A=431 Hz · 81%": the key, the song's tuning and how sure
  /// the analyzer is ([SongKey.confidence] for older results).
  String get keySummary => '$keyName · $keyDetails';

  /// "A minor".
  String get keyName =>
      '${noteNames[key.root]} ${key.minor ? 'minor' : 'major'}';

  /// "A=431 Hz · 81%" (the tuning only when measured): the tuning the
  /// key plays in, with the edit's fraction of a semitone ([shiftCents]).
  String get keyDetails {
    final sure = keySure > 0 ? keySure : key.confidence.clamp(0.0, 1.0);
    final cents = tuningCents + shiftCents;
    final a = 440 * math.pow(2, cents / 1200);
    return [
      if (keySure > 0 || cents != 0) 'A=${a.round()} Hz',
      '${(sure * 100).round()}%',
    ].join(' · ');
  }

  /// The key was hard to tell: the analyzer is less than half sure (or,
  /// for older results, the profile fits under 0.5).
  bool get keyUnsure => keySure > 0 ? keySure < 0.5 : key.confidence < 0.5;
  int get bars => barDb.length;
  double barStart(int bar) => beats[downbeat + bar * 4];
  int downbeatIndex(int bar) => downbeat + bar * 4;

  /// The same analysis with every beat moved by [seconds].
  Analysis shifted(double seconds) =>
      _copy(beats: [for (final t in beats) t + seconds]);

  Analysis _copy({
    double? beatLock,
    BeatFix? beatFix,
    double? bpm,
    List<double>? beats,
    SongKey? key,
    List<int>? barRoots,
    double? duration,
    double? tempoDrift,
    double? bassHz,
    double? bassHzQ75,
    List<int>? barBassPc,
    List<double>? barBassHz,
    List<int>? barKey,
    List<List<int>>? barTopPcs,
    List<int>? halfNotes,
    int? keyRunnerUp,
    double? shiftCents,
    int? seed,
    List<int>? home,
    bool? closer,
  }) => Analysis(
    bpm: bpm ?? this.bpm,
    beats: beats ?? this.beats,
    downbeat: downbeat,
    key: key ?? this.key,
    barDb: barDb,
    barLowDb: barLowDb,
    barMidDb: barMidDb,
    barDensity: barDensity,
    barRoots: barRoots ?? this.barRoots,
    duration: duration ?? this.duration,
    steady: steady,
    tempoDrift: tempoDrift ?? this.tempoDrift,
    beatLock: beatLock ?? this.beatLock,
    beatFix: beatFix ?? this.beatFix,
    lockOnHalf: lockOnHalf,
    bassHz: bassHz ?? this.bassHz,
    bassHzQ75: bassHzQ75 ?? this.bassHzQ75,
    bassClarity: bassClarity,
    barBassClarity: barBassClarity,
    barBassPc: barBassPc ?? this.barBassPc,
    tuningCents: tuningCents,
    shiftCents: shiftCents ?? this.shiftCents,
    barBassHz: barBassHz ?? this.barBassHz,
    barBassStable: barBassStable,
    barKey: barKey ?? this.barKey,
    barKeyConf: barKeyConf,
    barRootConf: barRootConf,
    barTopPcs: barTopPcs ?? this.barTopPcs,
    halfNotes: halfNotes ?? this.halfNotes,
    keySure: keySure,
    keyRunnerUp: keyRunnerUp ?? this.keyRunnerUp,
    keyMargin: keyMargin,
    barNovelty: barNovelty,
    phraseBar: phraseBar,
    phraseSure: phraseSure,
    barHook: barHook,
    cut: cut,
    seed: seed ?? this.seed,
    home: home ?? this.home,
    closer: closer ?? this.closer,
  );

  /// The same song played [speed] times faster, moved by [semitones].
  /// Speed changes keep timing exact, so the beats just scale (and the
  /// beat lock, a timing ratio, stays). The bass frequency follows the
  /// pitch: [pitchRatio] when given (pitch moving with the speed, which
  /// may be a fraction of a semitone), else exactly [semitones]. The notes
  /// (key, roots, bar keys, the bar bass in Hz) move by whole [semitones]
  /// and the tuning stays the song's own: a fraction of a semitone is the
  /// caller's to add (the kicks and percussion add it); [cents], that
  /// fraction, only goes to the key readout ([shiftCents]).
  Analysis scaled(
    double speed, {
    int semitones = 0,
    double? pitchRatio,
    double cents = 0,
  }) {
    final pitch = pitchRatio ?? math.pow(2, semitones / 12).toDouble();
    final whole = math.pow(2, semitones / 12).toDouble();
    int up(int pc) => (pc + semitones % 12 + 12) % 12;
    int upKey(int code) => code < 0
        ? code
        : keyCode(keyCodeRoot(code) + semitones, keyCodeMinor(code));
    return _copy(
      bpm: bpm * speed,
      beats: [for (final t in beats) t / speed],
      key: SongKey((key.root + semitones) % 12, key.minor, key.confidence),
      barRoots: [for (final r in barRoots) up(r)],
      duration: duration / speed,
      tempoDrift: tempoDrift * speed,
      bassHz: bassHz * pitch,
      bassHzQ75: bassHzQ75 * pitch,
      barBassPc: [for (final p in barBassPc) up(p)],
      barBassHz: [for (final h in barBassHz) h * whole],
      barKey: [for (final k in barKey) upKey(k)],
      barTopPcs: [
        for (final t in barTopPcs) [for (final p in t) up(p)],
      ],
      halfNotes: [for (final p in halfNotes) p < 0 ? p : up(p)],
      keyRunnerUp: upKey(keyRunnerUp),
      shiftCents: shiftCents + cents,
    );
  }

  /// For the editor (results cross isolates as plain values).
  Map<String, dynamic> toJson() => {
    'bpm': bpm,
    'beats': beats,
    'downbeat': downbeat,
    'keyRoot': key.root,
    'keyMinor': key.minor,
    'keyConf': key.confidence,
    'barDb': barDb,
    'barLowDb': barLowDb,
    'barMidDb': barMidDb,
    'barDensity': barDensity,
    'barRoots': barRoots,
    'duration': duration,
    'steady': steady,
    'tempoDrift': tempoDrift,
    'beatLock': beatLock,
    if (beatFix != BeatFix.none) 'beatFix': beatFix.name,
    'lockOnHalf': lockOnHalf,
    'bassHz': bassHz,
    'bassHzQ75': bassHzQ75,
    'bassClarity': bassClarity,
    'barBassClarity': barBassClarity,
    'barBassPc': barBassPc,
    'tuningCents': tuningCents,
    'shiftCents': shiftCents,
    'barBassHz': barBassHz,
    'barBassStable': barBassStable,
    'barKey': barKey,
    'barKeyConf': barKeyConf,
    'barRootConf': barRootConf,
    'barTopPcs': barTopPcs,
    if (halfNotes.isNotEmpty) 'halfNotes': halfNotes,
    'keySure': keySure,
    'keyRunnerUp': keyRunnerUp,
    'keyMargin': keyMargin,
    if (barNovelty.isNotEmpty) 'barNovelty': barNovelty,
    if (phraseSure > 0) 'phraseBar': phraseBar,
    if (phraseSure > 0) 'phraseSure': phraseSure,
    if (barHook.isNotEmpty) 'barHook': barHook,
    if (cut.isNotEmpty) 'cut': cut,
    'seed': ?seed,
    if (home.isNotEmpty) 'home': home,
    if (closer) 'closer': true,
  };

  /// Reads [toJson]'s map. Fields an older version did not write read as
  /// not measured, and the planner then works as it did then.
  factory Analysis.fromJson(Map j) {
    List<double> d(String k) => [
      for (final v in (j[k] as List? ?? const [])) (v as num).toDouble(),
    ];
    List<int> ints(String k) => [
      for (final v in (j[k] as List? ?? const [])) (v as num).toInt(),
    ];
    double n(String k) => (j[k] as num?)?.toDouble() ?? 0;
    return Analysis(
      tuningCents: n('tuningCents'),
      shiftCents: n('shiftCents'),
      barBassHz: d('barBassHz'),
      barBassStable: d('barBassStable'),
      barKey: ints('barKey'),
      barKeyConf: d('barKeyConf'),
      barRootConf: d('barRootConf'),
      barTopPcs: [
        for (final t in (j['barTopPcs'] as List? ?? const []))
          [for (final p in t as List) (p as num).toInt()],
      ],
      halfNotes: [
        for (final v in (j['halfNotes'] as List? ?? const []))
          (v as num).toInt(),
      ],
      keySure: n('keySure'),
      keyRunnerUp: (j['keyRunnerUp'] as num?)?.toInt() ?? -1,
      keyMargin: n('keyMargin'),
      barNovelty: d('barNovelty'),
      phraseBar: (j['phraseBar'] as num?)?.toInt() ?? 0,
      phraseSure: n('phraseSure'),
      barHook: d('barHook'),
      cut: j['cut'] as String? ?? '',
      seed: (j['seed'] as num?)?.toInt(),
      home: ints('home'),
      closer: j['closer'] == true,
      bpm: (j['bpm'] as num).toDouble(),
      beats: d('beats'),
      downbeat: j['downbeat'] as int,
      key: SongKey(
        j['keyRoot'] as int,
        j['keyMinor'] as bool,
        (j['keyConf'] as num).toDouble(),
      ),
      barDb: d('barDb'),
      barLowDb: d('barLowDb'),
      barMidDb: d('barMidDb'),
      barDensity: d('barDensity'),
      barRoots: [
        for (final v in (j['barRoots'] as List? ?? const [])) v as int,
      ],
      duration: (j['duration'] as num).toDouble(),
      steady: j['steady'] as bool? ?? true,
      tempoDrift: (j['tempoDrift'] as num?)?.toDouble() ?? 0,
      beatLock: (j['beatLock'] as num?)?.toDouble() ?? 0,
      beatFix: BeatFix.named(j['beatFix']),
      lockOnHalf: (j['lockOnHalf'] as num?)?.toDouble() ?? 0,
      bassHz: (j['bassHz'] as num?)?.toDouble() ?? 0,
      bassHzQ75: (j['bassHzQ75'] as num?)?.toDouble() ?? 0,
      bassClarity: (j['bassClarity'] as num?)?.toDouble() ?? 0,
      barBassClarity: d('barBassClarity'),
      barBassPc: [
        for (final v in (j['barBassPc'] as List? ?? const [])) v as int,
      ],
    );
  }
}

// ---------------------------------------------------------------- analysis

const _win = 1024;
const _hop = 256;

/// Krumhansl-Kessler key profiles (see zaag_key.dart).
const _major = kkMajor;
const _minor = kkMinor;

class _Features {
  final Float64List onset; // spectral flux per frame
  final Float64List low; // low-band flux per frame (kick drums)
  final Float64List rms; // frame RMS
  final double frameSec;
  final double frameOffset; // seconds from frame index time to its centre
  _Features(this.onset, this.low, this.rms, this.frameSec, this.frameOffset);
}

const _cWin = 4096;
const _cHop = 1024;

/// Least tuning offset (cents) the analysis applies: nearer A440 than this
/// the notes already sit within the chroma's 35-cent gate, and leaving the
/// tuning at 0 keeps such songs exactly as they were read before.
const tuningMinCents = 12.0;

/// Least strength (0..1, see [estimateTuning]) for the tuning to count.
const tuningMinStrength = 0.35;

/// The song's tuning from A440: the circular mean of where its spectral
/// peaks (150-2000 Hz, at least a fifth of the frame's loudest) sit
/// between the A440 notes, weighted by their energy. Returns the offset in
/// cents (-50..50) and its strength (0..1: 1 = every peak at the same
/// offset, near 0 = spread evenly, as drums and noise are). A song tuned
/// to A=431 Hz gives about -37 cents at a strength of about 0.5; weighting
/// by the square root of the size instead lets the many small noise peaks
/// pull the strength down to about 0.13.
({double cents, double strength}) estimateTuning(Float32List x, int sr) {
  var n = 1024;
  while (n < sr * 0.35) {
    n *= 2;
  }
  if (x.length < n) return (cents: 0, strength: 0);
  // At most about 600 frames, at least half a window apart.
  final hop = math.max(n ~/ 2, (x.length - n) ~/ 600);
  final fft = Fft(n);
  final hann = Float64List(n);
  for (var i = 0; i < n; i++) {
    hann[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  }
  final re = Float64List(n), im = Float64List(n);
  final binHz = sr / n;
  final lo = math.max(2, (150 / binHz).floor());
  final hi = math.min(n ~/ 2 - 2, (2000 / binHz).ceil());
  final mag = Float64List(hi + 2);
  var s = 0.0, c = 0.0, w = 0.0;
  for (var o = 0; o + n <= x.length; o += hop) {
    for (var i = 0; i < n; i++) {
      re[i] = x[o + i] * hann[i];
      im[i] = 0;
    }
    fft.run(re, im);
    var top = 0.0;
    for (var b = lo - 1; b <= hi + 1; b++) {
      mag[b] = math.sqrt(re[b] * re[b] + im[b] * im[b]);
      if (b >= lo && b <= hi && mag[b] > top) top = mag[b];
    }
    if (top <= 1e-9) continue;
    for (var b = lo; b <= hi; b++) {
      final m = mag[b];
      if (m < 0.2 * top || m <= mag[b - 1] || m < mag[b + 1]) continue;
      final a = math.log(mag[b - 1] + 1e-12);
      final cc = math.log(m + 1e-12);
      final d = math.log(mag[b + 1] + 1e-12);
      final den = a - 2 * cc + d;
      final delta = den < 0 ? 0.5 * (a - d) / den : 0.0;
      final midi = 12 * math.log((b + delta) * binHz / 440) / math.ln2;
      final ang = 2 * math.pi * (midi - midi.roundToDouble());
      final wt = m * m;
      s += wt * math.sin(ang);
      c += wt * math.cos(ang);
      w += wt;
    }
  }
  if (w <= 0) return (cents: 0, strength: 0);
  return (
    cents: math.atan2(s, c) / (2 * math.pi) * 100,
    strength: math.sqrt(s * s + c * c) / w,
  );
}

/// The tuning [analyze] applies: [estimateTuning]'s offset when it is at
/// least [tuningMinCents] from A440 and at least [tuningMinStrength]
/// strong, else 0 (the A440 grid, as before).
double usableTuning(({double cents, double strength}) t) =>
    t.cents.abs() >= tuningMinCents && t.strength >= tuningMinStrength
    ? t.cents
    : 0;

/// Chroma (36 bins: 12 pitch classes, 12 more for bass notes below
/// 260 Hz, and 12 for the key analyzer: 130 Hz to 2 kHz by energy, see
/// [readKey])
/// every [_cHop] samples from spectral peaks only,
/// each peak's frequency refined between bins, so bass notes are not
/// smeared into their neighbours. Notes are read against [tuningCents]
/// (0: the A440 grid).
List<Float64List> _chroma(Float32List x, int sr, [double tuningCents = 0]) {
  final frames = math.max(0, (x.length - _cWin) ~/ _cHop + 1);
  final fft = Fft(_cWin);
  final hann = Float64List(_cWin);
  for (var i = 0; i < _cWin; i++) {
    hann[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / _cWin);
  }
  final re = Float64List(_cWin);
  final im = Float64List(_cWin);
  final mag = Float64List(_cWin ~/ 2);
  final binHz = sr / _cWin;
  final lo = (55 / binHz).floor();
  final hi = math.min(_cWin ~/ 2 - 2, (5000 / binHz).ceil());
  final out = <Float64List>[];
  for (var f = 0; f < frames; f++) {
    final o = f * _cHop;
    for (var i = 0; i < _cWin; i++) {
      re[i] = x[o + i] * hann[i];
      im[i] = 0;
    }
    fft.run(re, im);
    var maxMag = 0.0;
    for (var b = 0; b < _cWin ~/ 2; b++) {
      mag[b] = math.sqrt(re[b] * re[b] + im[b] * im[b]);
      if (mag[b] > maxMag) maxMag = mag[b];
    }
    // 0-11 all notes, 12-23 bass notes only, 24-35 the key chroma: the
    // notes from 130 Hz to 2 kHz by energy (see [readKey]).
    final ch = Float64List(36);
    final floor = maxMag * 0.01;
    for (var b = math.max(1, lo); b <= hi; b++) {
      final m = mag[b];
      if (m <= floor || m <= mag[b - 1] || m < mag[b + 1]) continue;
      final a = math.log(mag[b - 1] + 1e-12);
      final c = math.log(m + 1e-12);
      final d = math.log(mag[b + 1] + 1e-12);
      final den = a - 2 * c + d;
      final delta = den < 0 ? 0.5 * (a - d) / den : 0.0;
      final freq = (b + delta) * binHz;
      var midi = 12 * math.log(freq / 440) / math.ln2 + 69;
      if (tuningCents != 0) midi -= tuningCents / 100;
      final near = midi.round();
      // Skip peaks far between notes (noise, drums).
      if ((midi - near).abs() > 0.35) continue;
      ch[near % 12] += math.sqrt(m);
      if (freq < 260) ch[12 + near % 12] += math.sqrt(m);
      if (freq >= 130 && freq <= 2000) ch[24 + near % 12] += m * m;
    }
    out.add(ch);
  }
  return out;
}

_Features _features(Float32List x, int sr) {
  final frames = math.max(0, (x.length - _win) ~/ _hop + 1);
  final fft = Fft(_win);
  final hann = Float64List(_win);
  for (var i = 0; i < _win; i++) {
    hann[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / _win);
  }
  final bins = _win ~/ 2;
  final prev = Float64List(bins);
  final onset = Float64List(frames);
  final low = Float64List(frames);
  final rms = Float64List(frames);
  final re = Float64List(_win);
  final im = Float64List(_win);
  final binHz = sr / _win;
  final lowMax = (160 / binHz).ceil();
  for (var f = 0; f < frames; f++) {
    final o = f * _hop;
    var ss = 0.0;
    for (var i = 0; i < _win; i++) {
      final v = x[o + i];
      ss += v * v;
      re[i] = v * hann[i];
      im[i] = 0;
    }
    rms[f] = math.sqrt(ss / _win);
    fft.run(re, im);
    var flux = 0.0;
    var lflux = 0.0;
    for (var b = 1; b < bins; b++) {
      final mag = math.sqrt(re[b] * re[b] + im[b] * im[b]);
      final lm = math.log(1 + 100 * mag);
      final d = lm - prev[b];
      if (d > 0) {
        flux += d;
        if (b <= lowMax) lflux += d;
      }
      prev[b] = lm;
    }
    onset[f] = flux;
    low[f] = lflux;
  }
  // A frame's flux peaks while the hit is still in the newer half of its
  // window: measured 220 samples (10 ms at 22 kHz) past the centre.
  return _Features(onset, low, rms, _hop / sr, (_win / 2 + 220) / sr);
}

/// Removes the slow trend and keeps rises only, normalized.
Float64List _whiten(Float64List o, int span) {
  final n = o.length;
  final out = Float64List(n);
  var sum = 0.0;
  final half = span ~/ 2;
  // Running mean over [i - half, i + half].
  final pre = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    pre[i + 1] = pre[i] + o[i];
  }
  for (var i = 0; i < n; i++) {
    final a = math.max(0, i - half);
    final b = math.min(n, i + half + 1);
    final mean = (pre[b] - pre[a]) / (b - a);
    final v = o[i] - mean;
    out[i] = v > 0 ? v : 0;
    sum += out[i] * out[i];
  }
  final sd = math.sqrt(sum / math.max(1, n));
  if (sd > 0) {
    for (var i = 0; i < n; i++) {
      out[i] /= sd;
    }
  }
  return out;
}

double _interp(Float64List e, double pos) {
  if (pos < 0 || pos >= e.length - 1) return 0;
  final i = pos.floor();
  final f = pos - i;
  return e[i] * (1 - f) + e[i + 1] * f;
}

/// Tempo in BPM from the onset envelope (autocorrelation with a preference
/// for 90..140 BPM, which covers most pop / dance music).
double estimateTempo(
  Float64List env,
  double frameSec, {
  double minBpm = 70,
  double maxBpm = 180,
}) {
  final minLag = (60 / maxBpm / frameSec).floor();
  final maxLag = (60 / minBpm / frameSec).ceil();
  final n = env.length;
  final ac = Float64List(maxLag * 2 + 2);
  for (var lag = minLag ~/ 2; lag <= math.min(maxLag * 2, n - 1); lag++) {
    var s = 0.0;
    for (var i = lag; i < n; i++) {
      s += env[i] * env[i - lag];
    }
    ac[lag] = s / (n - lag);
  }
  var best = minLag;
  var bestScore = double.negativeInfinity;
  for (var lag = minLag; lag <= maxLag; lag++) {
    final bpm = 60 / (lag * frameSec);
    // Log-gaussian tempo prior around 120 BPM.
    final w = math.exp(
      -0.5 * math.pow(math.log(bpm / 120) / math.ln2 / 0.9, 2),
    );
    // A real beat period also lines up at twice the lag.
    final s = w * (ac[lag] + 0.5 * ac[math.min(lag * 2, ac.length - 1)]);
    if (s > bestScore) {
      bestScore = s;
      best = lag;
    }
  }
  // Parabolic refinement of the peak.
  var lag = best.toDouble();
  if (best > 1 && best < ac.length - 1) {
    final a = ac[best - 1], b = ac[best], c = ac[best + 1];
    final d = a - 2 * b + c;
    // (At an end of the range it need not be a peak: no further than one.)
    if (d < 0) lag += (0.5 * (a - c) / d).clamp(-0.5, 0.5);
  }
  // Half-tempo trap: a backbeat (stronger hits on 2 and 4) makes the
  // two-beat period look strongest. If the half lag is nearly as periodic,
  // the faster tempo is the real beat.
  final half = lag / 2;
  if (60 / (half * frameSec) <= maxBpm &&
      half >= minLag / 2 &&
      _interp(ac, half) >= 0.55 * _interp(ac, lag)) {
    lag = half;
  }
  return 60 / (lag * frameSec);
}

/// Best steady grid (period, phase) for the envelope near [bpm].
(double period, double phase) fitGrid(
  Float64List env,
  double frameSec,
  double bpm,
) {
  final p0 = 60 / bpm / frameSec; // frames per beat
  var bestP = p0;
  var bestPh = 0.0;
  var bestScore = double.negativeInfinity;
  // Coarse-to-fine over period (+-3 %) and phase.
  for (var pass = 0; pass < 2; pass++) {
    final span = pass == 0 ? 0.03 : 0.002;
    final steps = pass == 0 ? 120 : 80;
    final center = bestP;
    for (var s = -steps; s <= steps; s++) {
      final p = center * (1 + span * s / steps);
      final phSteps = (p * 4).ceil();
      for (var k = 0; k < phSteps; k++) {
        final ph = k / 4;
        var score = 0.0;
        for (var t = ph; t < env.length - 1; t += p) {
          score += _interp(env, t);
        }
        // Normalise by beat count so faster grids don't win by count.
        score /= env.length / p;
        if (score > bestScore) {
          bestScore = score;
          bestP = p;
          bestPh = ph;
        }
      }
    }
  }
  return (bestP, bestPh);
}

/// Dynamic-programming beat tracker (Ellis 2007): the best chain of beats
/// that sits on strong onsets while keeping intervals near [period] frames.
/// Returns beat positions in frames, refined between frames.
List<double> trackBeats(
  Float64List env,
  double period, {
  double tightness = 100,
}) {
  final n = env.length;
  if (n < period * 4) return const [];
  // Local score: onsets smoothed with a gaussian (std period / 32).
  final sd = math.max(0.5, period / 32);
  final half = (sd * 3).ceil();
  final g = [
    for (var k = -half; k <= half; k++) math.exp(-0.5 * (k / sd) * (k / sd)),
  ];
  final local = Float64List(n);
  for (var i = 0; i < n; i++) {
    var s = 0.0;
    for (var k = -half; k <= half; k++) {
      final j = i + k;
      if (j >= 0 && j < n) s += env[j] * g[k + half];
    }
    local[i] = s;
  }
  final cum = Float64List(n);
  final back = Int32List(n)..fillRange(0, n, -1);
  final lo = math.max(1, (period / 2).round());
  final hi = (period * 2).round();
  final penalty = Float64List(hi + 1);
  for (var d = lo; d <= hi; d++) {
    final l = math.log(d / period);
    penalty[d] = -tightness * l * l;
  }
  for (var i = 0; i < n; i++) {
    var best = double.negativeInfinity;
    var bi = -1;
    for (var d = lo; d <= hi && i - d >= 0; d++) {
      final s = cum[i - d] + penalty[d];
      if (s > best) {
        best = s;
        bi = i - d;
      }
    }
    cum[i] = local[i] + (bi >= 0 && best > 0 ? best : 0);
    back[i] = bi >= 0 && best > 0 ? bi : -1;
  }
  // Last beat: best total score within the final beat period.
  var last = n - 1;
  for (var i = math.max(0, n - period.ceil()); i < n; i++) {
    if (cum[i] > cum[last]) last = i;
  }
  final out = <double>[];
  for (var i = last; i >= 0; i = back[i]) {
    // Parabolic peak refinement on the local score.
    var pos = i.toDouble();
    if (i > 0 && i < n - 1) {
      final a = local[i - 1], b = local[i], c = local[i + 1];
      final den = a - 2 * b + c;
      if (den < 0) pos += (0.5 * (a - c) / den).clamp(-0.5, 0.5);
    }
    out.add(pos);
  }
  return out.reversed.toList();
}

/// Smooths beat times with a local straight-line fit over +-[w] beats, so
/// frame-size jitter is averaged out while slow tempo changes are kept.
List<double> smoothBeats(List<double> t, {int w = 4}) {
  final n = t.length;
  final out = List<double>.filled(n, 0);
  for (var i = 0; i < n; i++) {
    final a = math.max(0, i - w);
    final b = math.min(n - 1, i + w);
    var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
    final m = b - a + 1;
    for (var k = a; k <= b; k++) {
      sx += k;
      sy += t[k];
      sxx += k * k;
      sxy += k * t[k];
    }
    final den = m * sxx - sx * sx;
    final slope = den == 0 ? 0 : (m * sxy - sx * sy) / den;
    final icept = (sy - slope * sx) / m;
    out[i] = icept + slope * i;
  }
  return out;
}

/// How much of what is hit on the tracked beats is on one line through them
/// all for a song made on a grid: in each quarter of it, and in all; and
/// how much more has to be on the lines of its parts (see [_partLines]) for it
/// to be a song that jumps between them.
const kLineLeast = 0.35, kLineMost = 0.6, _partsOver = 1.4;

/// The tracked beats [t] on even lines wherever the song is as much on them:
/// a song made on a grid is not played, and kicks that follow every tremble of
/// its tracking wander against it. A line holds for 32 beats or more, and only
/// while the hits of the song ([env]) are on it as they are on the beats
/// themselves, in all of it and in every 16 beats of it; what somebody plays
/// by hand stays as it was tracked. (A line can begin before the song does, where
/// that starts in the middle of a beat: those beats are left out.)
List<double> evenBeats(
  List<double> t,
  Float64List env,
  double frameSec,
  double frameOffset,
) => _inSong(_evenBeats(t, env, frameSec, frameOffset));

/// The beats [t] that do not come before the song.
List<double> _inSong(Iterable<double> t) => [
  for (final x in t)
    if (x >= 0) x,
];

List<double> _evenBeats(
  List<double> t,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  const least = 32, more = 16, near = 0.012, far = 0.045;
  if (t.length < least) return t;
  final one = _oneLine(t, env, frameSec, frameOffset);
  if (_partLines(t, env, frameSec, frameOffset) case (final parts, final on)?) {
    if (one == null || on > _partsOver * one.$3) return parts;
  }
  if (one case (final from, final by, _)?) {
    return [for (var i = 0; i < t.length; i++) from + by * i];
  }
  double at(double x) => _envMax(env, x, near, frameSec, frameOffset);
  final was = [for (final x in t) at(x)];
  // (Where nothing is hit there is nothing to be beside of.)
  final quiet = 0.25 * was.fold(0.0, (s, x) => s + x) / was.length;
  // The best line over the beats [a] to [b], or null.
  (double, double)? line(int a, int b) {
    final n = b - a;
    var sy = 0.0, sxy = 0.0;
    final mid = (n - 1) / 2;
    for (var i = 0; i < n; i++) {
      sy += t[a + i];
      sxy += (i - mid) * t[a + i];
    }
    final by0 = sxy / (n * (n * n - 1) / 12);
    final from0 = sy / n - by0 * mid;
    (double, double)? best;
    var most = -1.0;
    // (A little beside the fit at either end.)
    for (var x = -3; x <= 3; x++) {
      for (var y = -3; y <= 3; y++) {
        final from = from0 + 0.004 * x;
        final by = by0 + 0.004 * (y - x) / (n - 1);
        var s = 0.0;
        for (var i = 0; i < n; i++) {
          s += _interp(env, (from + by * i - frameOffset) / frameSec);
        }
        if (s > most) {
          most = s;
          best = (from, by);
        }
      }
    }
    final (from, by) = best!;
    var on = 0.0, all = 0.0;
    for (var i = 0; i < n; i += more) {
      var x = 0.0, y = 0.0;
      final m = math.min(more, n - i);
      for (var j = i; j < i + m; j++) {
        if ((t[a + j] - from - by * j).abs() > far) return null;
        x += at(from + by * j);
        y += was[a + j];
      }
      if (x + quiet * m < 0.85 * (y + quiet * m)) return null;
      on += x;
      all += y;
    }
    return on + quiet * n < 0.95 * (all + quiet * n) ? null : best;
  }

  final out = [...t];
  for (var a = 0; a + least <= t.length;) {
    var b = a + least;
    var found = line(a, b);
    if (found == null) {
      a += more ~/ 2;
      continue;
    }
    while (b < t.length) {
      final to = math.min(t.length, b + more);
      final next = line(a, to);
      if (next == null) break;
      found = next;
      b = to;
    }
    final (from, by) = found!;
    for (var i = a; i < b; i++) {
      out[i] = from + by * (i - a);
    }
    a = b;
  }
  // (Two lines meet in time: never a beat before the one it follows.)
  for (var i = 1; i < out.length; i++) {
    if (out[i] - out[i - 1] < 0.5 * (t[i] - t[i - 1])) return t;
  }
  return out;
}

/// The one line the beats [t] of a whole song are on, or null: where nearly
/// as much of the song ([env]) is hit on it as on the beats as they were
/// tracked, from one end to the other. (Over a syncopated stretch the tracking
/// goes with its hits for a while and comes back, and the song never left the
/// line. What somebody plays by hand is soon beside any line.) With how much of
/// what is hit on the tracked beats is on it.
(double, double, double)? _oneLine(
  List<double> t,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  final n = t.length;
  final first = math.max(0, ((t.first - frameOffset) / frameSec).floor());
  final last = math.min(
    env.length - 1,
    ((t.last - frameOffset) / frameSec).ceil(),
  );
  if (n < 96 || last <= first) return null;
  var all = 0.0;
  for (var i = first; i <= last; i++) {
    all += env[i];
  }
  all /= last - first + 1;
  double at(double x) => _interp(env, (x - frameOffset) / frameSec) - all;
  // The middle and the length of a beat, as tracked.
  final mid = (n - 1) / 2;
  var sxy = 0.0;
  for (var i = 0; i < n; i++) {
    sxy += (i - mid) * t[i];
  }
  final by0 = sxy / (n * (n * n - 1.0) / 12);
  final off = [for (var i = 0; i < n; i++) t[i] - by0 * (i - mid)]..sort();
  final from0 = off[n ~/ 2];
  // (In steps of 5 ms, at the ends of the song too.)
  const step = 0.005;
  final longer = (0.006 * by0 * mid / step).ceil();
  final later = (0.25 * by0 / step).floor();
  var most = 0.0, from = from0, by = by0;
  for (var y = -longer; y <= longer; y++) {
    final b = by0 + y * step / mid;
    for (var x = -later; x <= later; x++) {
      final f = from0 + x * step;
      var s = 0.0;
      for (var i = 0; i < n; i++) {
        s += at(f + b * (i - mid));
      }
      if (s > most) (most, from, by) = (s, f, b);
    }
  }
  // In every quarter of the song, and in all of it.
  var on = 0.0, was = 0.0;
  for (var q = 0; q < 4; q++) {
    var x = 0.0, y = 0.0;
    for (var i = q * n ~/ 4; i < (q + 1) * n ~/ 4; i++) {
      final line = from + by * (i - mid);
      // (Never on another beat.)
      if ((t[i] - line).abs() > 0.6 * by) return null;
      x += at(line);
      y += at(t[i]);
    }
    if (x < kLineLeast * y) return null;
    on += x;
    was += y;
  }
  return on < kLineMost * was ? null : (from - by * mid, by, on / was);
}

/// How much of what is hit on the tracked beats is on the lines of a song made
/// on a grid that jumps between its parts (all of it: the tracking is free to go
/// where the hits are, and on lines that are not the song's there are less); the
/// beats a part has at the least; how far beside the line before a jump is
/// (seconds); and how much slower or faster than the song a part can seem.
const _partMost = 1.0, _partBeats = 32, _jumpSec = 0.015, _partTempo = 0.003;

/// A line of beats: one of them, and from one to the next.
typedef _Line = ({double x, double by});

/// The beat of [l] nearest to [x].
double _nearestOn(_Line l, double x) => l.x + ((x - l.x) / l.by).round() * l.by;

/// How far [q] is beside [p] around [x], -0.5 to 0.5 beats.
double _beside(_Line p, _Line q, double x) {
  final u = _nearestOn(p, x);
  return (_nearestOn(q, u) - u) / p.by;
}

/// The beats of a song that was made on a grid but does not stay on one line:
/// its parts were cut together, and the hits of one lie a little beside where
/// the one before would have had them. A line for each part, all of one tempo,
/// and the jump between two beats, where the tracking takes many of them to get
/// from one to the other. Null where the song is not like that ([t]: its beats
/// as tracked, [env]: its hits); else with how much is hit on them, as in
/// [_oneLine].
(List<double>, double)? _partLines(
  List<double> t,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  final n = t.length;
  if (n < 3 * _partBeats || n > 2000) return null;
  // The length of a beat wherever the tracking runs evenly, or near it.
  final lengths = [for (var i = 0; i + 16 < n; i += 4) (t[i + 16] - t[i]) / 16]
    ..sort();
  final by0 = lengths[lengths.length ~/ 2];
  final fast = 0.995 * by0, slow = 1.005 * by0;
  final first = math.max(0, ((t.first - frameOffset) / frameSec).floor());
  final last = math.min(
    env.length - 1,
    ((t.last - frameOffset) / frameSec).ceil(),
  );
  if (last <= first) return null;
  var mean = 0.0;
  for (var i = first; i <= last; i++) {
    mean += env[i];
  }
  mean /= last - first + 1;
  double at(double x) => _interp(env, (x - frameOffset) / frameSec) - mean;
  double on(_Line l, double a, double b) {
    var s = 0.0;
    for (var x = l.x + ((a - l.x) / l.by).ceil() * l.by; x < b; x += l.by) {
      s += at(x);
    }
    return s;
  }

  final was = t.fold(0.0, (s, x) => s + at(x)) / n;
  if (was <= 0) return null;

  // Lines through the song, by the length of a beat and where they start, and
  // the best way from one to another: over windows of eight beats, with at
  // least four of them on the same line.
  const step = 0.004, per = 8, stay = _partBeats ~/ per;
  final wide = per * by0;
  final from = t.first - 0.5 * by0;
  final windows = ((t.last + 0.5 * by0 - from) / wide).round();
  if (windows < 2 * stay) return null;
  const longer = 2 * step / 128;
  final phases = (slow / step).ceil();
  final all = [
    for (var by = fast; by < slow + longer; by += longer)
      for (var i = 0; i < phases; i++)
        if (i * step < by) (x: from + i * step, by: by),
  ];
  final hits = [for (var w = 0; w < windows; w++) Float32List(all.length)];
  for (final (i, l) in all.indexed) {
    var x = l.x;
    for (var w = 0; w < windows; w++) {
      final end = from + (w + 1) * wide;
      var s = 0.0;
      for (; x < end; x += l.by) {
        s += at(x);
      }
      hits[w][i] = s;
    }
  }
  // (What a jump has to bring: as much as ten beats of the song.)
  final price = 10 * was;
  final sum = Float64List(all.length);
  final since = Int32List(all.length);
  final best = Float64List(windows + 1)
    ..fillRange(0, windows + 1, double.negativeInfinity);
  final bestLine = Int32List(windows + 1), bestSince = Int32List(windows + 1);
  for (var w = 1; w <= windows; w++) {
    final now = hits[w - 1], u = w - stay;
    for (var i = 0; i < all.length; i++) {
      sum[i] += now[i];
      if (u < 0) continue;
      if (u >= stay) {
        var over = best[u] - price;
        for (var k = u; k < w; k++) {
          over += hits[k][i];
        }
        if (over > sum[i]) {
          sum[i] = over;
          since[i] = u;
        }
      }
      if (sum[i] > best[w]) {
        best[w] = sum[i];
        bestLine[w] = i;
        bestSince[w] = since[i];
      }
    }
  }
  final ends = <int>[];
  for (var w = windows; w > 0; w = bestSince[w]) {
    ends.add(w);
  }

  // Each part, and the lines it can be on: that one, or one beside it on which
  // something is hit as well (the off-beats are often the louder ones).
  final parts = [
    for (final w in ends.reversed)
      () {
        final a = from + bestSince[w] * wide, b = from + w * wide;
        final l = all[bestLine[w]];
        final x0 = _nearestOn(l, a);
        final lines = [
          for (var x = 0.0; x < l.by - step / 2; x += step)
            (x: x0 + x, by: l.by),
        ];
        final s = [for (final l in lines) on(l, a, b)];
        final least = kLineLeast * s.reduce(math.max);
        final m = lines.length;
        final tops = [
          for (var i = 0; i < m; i++)
            if (s[i] >= least &&
                s[i] >= s[(i + 1) % m] &&
                s[i] > s[(i + m - 1) % m])
              i,
        ];
        return (
          a: a,
          b: b,
          by: l.by,
          on: [
            for (final i in tops) (lines[i], s[i]),
            // (And a quarter, half a beat beside those.)
            for (final i in tops)
              for (var q = 1; q < 4; q++)
                for (final k in [(i + (q * m / 4).round()) % m])
                  if (s[k] >= least) (lines[k], s[k]),
          ],
        );
      }(),
  ];
  if (parts.any((p) => p.on.isEmpty)) return null;
  // Of those, the ones that jump the least.
  var ways = [
    for (final (l, s) in parts.first.on) (s, [l]),
  ];
  for (final p in parts.skip(1)) {
    ways = [
      for (final (l, s) in p.on)
        () {
          final by = [
            for (final (x, way) in ways)
              x + s - 200 * was * _beside(way.last, l, p.a).abs(),
          ];
          var k = 0;
          for (var i = 1; i < by.length; i++) {
            if (by[i] > by[k]) k = i;
          }
          return (by[k], [...ways[k].$2, l]);
        }(),
    ];
  }
  final way = ways.reduce((a, b) => a.$1 >= b.$1 ? a : b).$2;

  // All of them at one tempo, each through the beat nearest to its middle; two
  // parts on the same line are one.
  var lines = [for (final (i, p) in parts.indexed) (a: p.a, b: p.b, l: way[i])];
  for (var again = true; again;) {
    final mid = [for (final p in lines) _nearestOn(p.l, (p.a + p.b) / 2)];
    var top = double.negativeInfinity;
    var fits = <_Line>[];
    for (var by = fast; by < slow; by += 0.00002) {
      var s = 0.0;
      final to = <_Line>[];
      for (final (i, p) in lines.indexed) {
        var l = (x: mid[i], by: by);
        var most = double.negativeInfinity;
        for (var j = -4; j <= 4; j++) {
          final q = (x: mid[i] + 0.003 * j, by: by);
          final x = on(q, p.a, p.b);
          if (x > most) (most, l) = (x, q);
        }
        s += most;
        to.add(l);
      }
      if (s > top) (top, fits) = (s, to);
    }
    again = false;
    final next = <({double a, double b, _Line l})>[];
    for (final (i, p) in lines.indexed) {
      final l = fits[i];
      if (next.lastOrNull case final o?
          when (_beside(o.l, l, p.a) * l.by).abs() < _jumpSec) {
        next.last = (a: o.a, b: p.b, l: p.b - p.a > o.b - o.a ? l : o.l);
        again = true;
      } else {
        next.add((a: p.a, b: p.b, l: l));
      }
    }
    lines = next;
  }
  // (Not one that slows down or speeds up.)
  final by1 = lines.first.l.by;
  if (by1 < fast + 0.0001 || by1 > slow - 0.0001) return null;
  for (final p in parts) {
    if (p.b - p.a > 60 * by0 && (p.by / by1 - 1).abs() > _partTempo) {
      return null;
    }
  }

  // (The first beat no earlier than half of one before the first one tracked.)
  final out = <double>[];
  final start = lines.first.l;
  var x = start.x + ((from - start.x) / start.by).ceil() * start.by;
  for (final (i, p) in lines.indexed) {
    final by = p.l.by;
    if (i + 1 == lines.length) {
      for (; x < t.last + 0.5 * by; x += by) {
        out.add(x);
      }
      break;
    }
    final next = lines[i + 1];
    final d = _beside(p.l, next.l, p.b) * by;
    // The beat where the jump leaves the most of both on their hits.
    final mine = <double>[];
    for (; x < math.min(p.b + per * by, next.b); x += by) {
      mine.add(x);
    }
    final theirs = [for (final y in mine) _nearestOn(next.l, y + d)];
    var gain = 0.0, most = 0.0, cut = mine.length;
    for (var k = mine.length - 1; k >= 0 && mine[k] > p.b - per * by; k--) {
      gain += at(theirs[k]) - at(mine[k]);
      if (gain > most) (most, cut) = (gain, k);
    }
    out.addAll(mine.take(cut));
    x = cut < mine.length ? theirs[cut] : theirs.last + next.l.by;
  }

  // As much is hit on them as on the beats as they were tracked.
  double hit(List<double> v, double a, double b) =>
      v.fold(0.0, (s, x) => x < a || x >= b ? s : s + at(x));
  for (final p in parts) {
    if (hit(out, p.a, p.b) < kLineLeast * hit(t, p.a, p.b)) return null;
  }
  final most = lines.length == 1 ? kLineMost : _partMost;
  final share = hit(out, from, t.last + by0) / (was * n);
  return share < most ? null : (out, share);
}

/// Straight-line fit (start, beat length) through beat times, numbering
/// them by [beatSec] so skipped or doubled beats don't bend the line.
/// Beats more than 30 ms off the line are left out. null if too few fit.
(double, double)? fitLine(List<double> t, double beatSec) {
  if (t.length < 8) return null;
  final idx = [for (final v in t) ((v - t.first) / beatSec).round().toDouble()];
  var a = t.first, b = beatSec;
  var use = List<bool>.filled(t.length, true);
  for (var pass = 0; pass < 3; pass++) {
    var n = 0;
    var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
    for (var i = 0; i < t.length; i++) {
      if (!use[i]) continue;
      n++;
      sx += idx[i];
      sy += t[i];
      sxx += idx[i] * idx[i];
      sxy += idx[i] * t[i];
    }
    final den = n * sxx - sx * sx;
    if (n < 8 || den == 0) return null;
    b = (n * sxy - sx * sy) / den;
    a = (sy - b * sx) / n;
    use = [
      for (var i = 0; i < t.length; i++) (t[i] - (a + b * idx[i])).abs() < 0.03,
    ];
  }
  if (use.where((u) => u).length < t.length * 0.6) return null;
  return (a, b);
}

/// Onset strength envelope (broadband + low band), with its frame length and
/// the time offset of frame 0, in seconds.
(Float64List, double, double) onsetEnvelope(Float32List mono, int sr) {
  final feat = _features(mono, sr);
  final env = _whiten(feat.onset, (1.0 / feat.frameSec).round());
  final lowEnv = _whiten(feat.low, (1.0 / feat.frameSec).round());
  final mix = Float64List(env.length);
  for (var i = 0; i < env.length; i++) {
    mix[i] = env[i] + lowEnv[i];
  }
  return (mix, feat.frameSec, feat.frameOffset);
}

/// The shift (seconds, within +-[maxSec]) that puts [beats] on the strongest
/// onsets of [mono]: corrects the small timing shift time-stretching adds.
double alignOffset(
  List<double> beats,
  Float32List mono,
  int sr, {
  double maxSec = 0.04,
}) {
  final (env, fs, off) = onsetEnvelope(mono, sr);
  var best = 0.0;
  var bestScore = double.negativeInfinity;
  for (var ms = -maxSec * 1000; ms <= maxSec * 1000; ms += 1) {
    final d = ms / 1000;
    var s = 0.0;
    for (final t in beats) {
      s += _interp(env, (t + d - off) / fs);
    }
    if (s > bestScore) {
      bestScore = s;
      best = d;
    }
  }
  return best;
}

// ------------------------------------------------- beat fit and beat lock

/// Clear hits in the onset envelope, in seconds: frames that are the
/// loudest within +-40 ms and at least 2.5 times the mean. Used to score
/// how well a beat grid matches the song.
List<double> onsetPeaks(Float64List env, double frameSec, double frameOffset) {
  final n = env.length;
  if (n == 0) return const [];
  var mean = 0.0;
  for (final v in env) {
    mean += v;
  }
  mean /= n;
  final thr = 2.5 * mean;
  final r = math.max(1, (0.04 / frameSec).round());
  final out = <double>[];
  for (var i = 0; i < n; i++) {
    final v = env[i];
    if (v <= 0 || v < thr) continue;
    var top = true;
    for (var j = math.max(0, i - r); j <= math.min(n - 1, i + r); j++) {
      // Equal neighbours: only the first one counts as the peak.
      if (env[j] > v || (env[j] == v && j < i)) {
        top = false;
        break;
      }
    }
    if (top) out.add(i * frameSec + frameOffset);
  }
  return out;
}

/// First index in sorted [xs] whose value is >= [v].
int _lowerBound(List<double> xs, double v) {
  var lo = 0, hi = xs.length;
  while (lo < hi) {
    final m = (lo + hi) >> 1;
    if (xs[m] < v) {
      lo = m + 1;
    } else {
      hi = m;
    }
  }
  return lo;
}

/// Distance from [v] to the nearest value in sorted [xs].
double _nearest(List<double> xs, double v) {
  final i = _lowerBound(xs, v);
  var d = double.infinity;
  if (i < xs.length) d = xs[i] - v;
  if (i > 0) d = math.min(d, v - xs[i - 1]);
  return d;
}

/// How well beat times [grid] (sorted) match the song's hits [peaks]
/// (sorted, see [onsetPeaks]): the F-measure of beats that have a hit
/// within 25 ms and hits that have a beat within 25 ms. Beats in quiet
/// parts (fewer than 4 hits within 2 s) are left out, so intros and
/// breakdowns don't count against a grid.
double gridFit(List<double> grid, List<double> peaks) {
  if (grid.isEmpty || peaks.isEmpty) return 0;
  var active = 0, onHit = 0;
  for (final t in grid) {
    final count = _lowerBound(peaks, t + 2) - _lowerBound(peaks, t - 2);
    if (count < 4) continue;
    active++;
    if (_nearest(peaks, t) <= 0.025) onHit++;
  }
  var near = 0;
  for (final p in peaks) {
    if (_nearest(grid, p) <= 0.025) near++;
  }
  final precision = active == 0 ? 0.0 : onHit / active;
  final recall = near / peaks.length;
  return precision + recall == 0
      ? 0
      : 2 * precision * recall / (precision + recall);
}

/// The strongest envelope value within +-[half] seconds of [t].
double _envMax(
  Float64List env,
  double t,
  double half,
  double frameSec,
  double frameOffset,
) {
  final a = (t - half - frameOffset) / frameSec;
  final b = (t + half - frameOffset) / frameSec;
  var m = math.max(_interp(env, a), _interp(env, b));
  for (
    var i = math.max(0, a.ceil());
    i <= math.min(env.length - 1, b.floor());
    i++
  ) {
    if (env[i] > m) m = env[i];
  }
  return m;
}

/// Beat lock in 8-second windows: (locked, counted). A window with at least
/// 6 beats is tried with every offset up to half a beat either way; it
/// counts when one offset clearly stands out (1.5 times the median), and
/// it is locked when the beats themselves (within 12 ms) score at least
/// 0.85 of the best offset. A wrong tempo or a grid beside the hits gives
/// few locked windows even where a global score looks fine.
(int, int) beatLockCounts(
  List<double> beats,
  double beatSec,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  if (beats.length < 6 || beatSec <= 0) return (0, 0);
  const win = 8.0, step = 0.002;
  final k = (beatSec / 2 / step).floor();
  const near = 6; // 12 ms in 2 ms steps
  final s = Float64List(2 * k + 1);
  var locked = 0, counted = 0;
  var i = 0;
  for (var w0 = 0.0; w0 <= beats.last; w0 += win) {
    while (i < beats.length && beats[i] < w0) {
      i++;
    }
    var j = i;
    while (j < beats.length && beats[j] < w0 + win) {
      j++;
    }
    if (j - i < 6) continue;
    for (var d = -k; d <= k; d++) {
      var sum = 0.0;
      for (var b = i; b < j; b++) {
        sum += _envMax(env, beats[b] + d * step, 0.004, frameSec, frameOffset);
      }
      s[d + k] = sum;
    }
    final sorted = Float64List.fromList(s)..sort();
    final median = sorted[sorted.length ~/ 2];
    final best = sorted.last;
    if (best <= 0 || best < 1.5 * median) continue;
    counted++;
    var bestNear = 0.0;
    for (var d = -math.min(near, k); d <= math.min(near, k); d++) {
      bestNear = math.max(bestNear, s[d + k]);
    }
    if (bestNear >= 0.85 * best) locked++;
  }
  return (locked, counted);
}

/// Share of the counted windows where [beats] are locked onto the song's
/// hits (see [beatLockCounts]); 0 when no window has a clear rhythm.
double beatLock(
  List<double> beats,
  double beatSec,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  final (locked, counted) = beatLockCounts(
    beats,
    beatSec,
    env,
    frameSec,
    frameOffset,
  );
  return counted == 0 ? 0 : locked / counted;
}

/// Onset strength on the beats (within 12 ms) over the strength half a beat
/// later. Above 1 the beats sit on the hits; near or below 1 the off-beats
/// are as strong (busy hats, or a grid half a beat off).
double lockOnHalf(
  List<double> beats,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  if (beats.length < 2) return 0;
  var on = 0.0, half = 0.0;
  for (var i = 0; i < beats.length; i++) {
    final gap = i + 1 < beats.length
        ? beats[i + 1] - beats[i]
        : beats[i] - beats[i - 1];
    on += _envMax(env, beats[i], 0.012, frameSec, frameOffset);
    half += _envMax(env, beats[i] + gap / 2, 0.012, frameSec, frameOffset);
  }
  return half > 0 ? on / half : 0;
}

/// The steady grid for a tempo near [bpm] over the whole song, and the
/// tracked beats for it (in seconds; see [fitGrid] and [trackBeats]).
(List<double> grid, List<double> tracked) _candidateBeats(
  Float64List env,
  double frameSec,
  double frameOffset,
  double bpm,
  double duration,
) {
  final (period, phase) = fitGrid(env, frameSec, bpm);
  final beatSec = period * frameSec;
  var t0 = phase * frameSec + frameOffset;
  while (t0 - beatSec >= 0) {
    t0 -= beatSec;
  }
  final grid = [for (var t = t0; t < duration; t += beatSec) t];
  final tracked = smoothBeats([
    for (final f in trackBeats(env, period, tightness: 1600))
      f * frameSec + frameOffset,
  ]);
  return (grid, tracked);
}

/// Catches tempo errors that are not octaves: the autocorrelation can lock
/// onto 2/3, 3/2, 3/4 or 4/3 of the real tempo when the kick and hat
/// pattern lines up at those lags too (a plain four-on-the-floor at 165 BPM
/// came out at 110). Each of those tempos is scored by how well its beats
/// match the song's hits ([gridFit], the better of a steady grid and
/// tracked beats). The best one replaces [bpm0] only when it fits clearly
/// better (1.2 times) and its beats are locked onto the hits in at least as
/// many windows ([beatLock]): the fit alone can't always tell a real tempo
/// from its 4:3 neighbour, the lock can. Its beats must also land on hits
/// about as strong as [bpm0]'s do (90 %): with a hit on every 16th (16th
/// hats, a rolling bass) every 3rd 16th fits as well as every 4th, but
/// only the real beats sit on the kicks. Octave choices (half or double)
/// are left to [estimateTempo] and the tempo plan. Returns the tempo to
/// use: [bpm0] or the better candidate.
double checkTempoFamily(
  Float64List env,
  double frameSec,
  double frameOffset,
  double bpm0,
  double duration,
) {
  final peaks = onsetPeaks(env, frameSec, frameOffset);
  if (peaks.length < 8) return bpm0;
  // Mean onset strength on [beats].
  double onBeat(List<double> beats) {
    if (beats.isEmpty) return 0;
    var s = 0.0;
    for (final t in beats) {
      s += _envMax(env, t, 0.012, frameSec, frameOffset);
    }
    return s / beats.length;
  }

  (double fit, double lock, double on) score(double bpm) {
    final (grid, tracked) = _candidateBeats(
      env,
      frameSec,
      frameOffset,
      bpm,
      duration,
    );
    final beatSec = 60 / bpm;
    final fitG = gridFit(grid, peaks);
    final fitT = gridFit(tracked, peaks);
    return (
      math.max(fitG, fitT),
      math.max(
        beatLock(grid, beatSec, env, frameSec, frameOffset),
        beatLock(tracked, beatSec, env, frameSec, frameOffset),
      ),
      onBeat(fitG >= fitT ? grid : tracked),
    );
  }

  final (baseFit, baseLock, baseOn) = score(bpm0);
  var best = bpm0;
  var bestFit = double.negativeInfinity;
  var bestLock = 0.0;
  var bestOn = 0.0;
  for (final r in const [3 / 2, 2 / 3, 4 / 3, 3 / 4]) {
    final c = bpm0 * r;
    if (c < 60 || c > 200) continue;
    final (fit, lock, on) = score(c);
    if (fit > bestFit) {
      bestFit = fit;
      bestLock = lock;
      bestOn = on;
      best = c;
    }
  }
  // With no locked window at all the lock can't vouch for either tempo.
  if (best != bpm0 &&
      bestFit >= 1.2 * baseFit &&
      bestLock >= baseLock &&
      (baseLock > 0 || bestLock > 0) &&
      bestOn >= 0.9 * baseOn) {
    return best;
  }
  return bpm0;
}

/// Whether the [tracked] beats fit the song clearly better than the steady
/// [grid] (see the steady-or-tracked choice in [analyze]): at least 2 more
/// locked windows, an F-measure at least as high, every interval within
/// 0.8-1.25 of the median (still one beat each, nothing skipped or
/// inserted), and on the grid's phase rather than half a beat beside it.
bool _trackedIsBetter(
  List<double> tracked,
  List<double> grid,
  double beatSec,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  final gaps = [
    for (var i = 1; i < tracked.length; i++) tracked[i] - tracked[i - 1],
  ]..sort();
  final median = gaps[gaps.length ~/ 2];
  if (gaps.first < 0.8 * median || gaps.last > 1.25 * median) return false;
  final off = [for (final t in tracked) _nearest(grid, t)]..sort();
  if (off[off.length ~/ 2] > beatSec / 4) return false;
  final (lockT, _) = beatLockCounts(
    tracked,
    beatSec,
    env,
    frameSec,
    frameOffset,
  );
  final (lockG, _) = beatLockCounts(grid, beatSec, env, frameSec, frameOffset);
  if (lockT < lockG + 2) return false;
  final peaks = onsetPeaks(env, frameSec, frameOffset);
  return gridFit(tracked, peaks) >= gridFit(grid, peaks);
}

/// Whether the attacks of the song ([env], without its low band) lie on the
/// steady [grid] as well as on the [tracked] beats, in nearly all of it: a song
/// that really drifts leaves any grid after a while.
bool _gridHolds(
  List<double> tracked,
  List<double> grid,
  double beatSec,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  final (locked, of) = beatLockCounts(
    grid,
    beatSec,
    env,
    frameSec,
    frameOffset,
  );
  if (of < 4 || locked < 0.8 * of) return false;
  final peaks = onsetPeaks(env, frameSec, frameOffset);
  return gridFit(grid, peaks) >= gridFit(tracked, peaks) - 0.005;
}

/// How far the ends of an even grid may move for the attacks of the song, and
/// all of it, seconds.
const _fitEnds = 0.04, _fitAll = 0.02;

/// How much more of a song that holds one grid has to be hit on the lines of its
/// parts (see [_partLines]) for them to be the better ones.
const _partsOverGrid = 1.1;

/// The even [grid] once more, on the attacks ([env]) of the whole song: a beat a
/// hair too long is a few hundredths late at its end. The first beat and the
/// length of one (the grid's own where nothing fits better).
(double, double) refitGrid(
  List<double> grid,
  double beatSec,
  Float64List env,
  double frameSec,
  double frameOffset,
) {
  final n = grid.length;
  if (n < 32) return (grid.firstOrNull ?? 0, beatSec);
  final mid = (n - 1) / 2;
  final from0 = grid.first + beatSec * mid;
  double on(double from, double by) {
    var s = 0.0;
    for (var i = 0; i < n; i++) {
      s += _interp(env, (from + by * (i - mid) - frameOffset) / frameSec);
    }
    return s;
  }

  var from = from0, by = beatSec, most = on(from0, beatSec);
  // (Coarse, then fine around the best.)
  for (final (step, ends, all) in const [
    (0.004, _fitEnds, _fitAll),
    (0.001, 0.004, 0.004),
  ]) {
    final x0 = from, by0 = by;
    final a = (all / step).round(), b = (ends / step).round();
    for (var y = -b; y <= b; y++) {
      final to = by0 + y * step / mid;
      if ((to - beatSec).abs() * mid > _fitEnds + 1e-9) continue;
      for (var x = -a; x <= a; x++) {
        final f = x0 + x * step;
        if ((f - from0).abs() > _fitAll + 1e-9) continue;
        final s = on(f, to);
        if (s > most) (most, from, by) = (s, f, to);
      }
    }
  }
  return (from - by * mid, by);
}

// ------------------------------------------------------------------- bass

/// The bass line per bar (see [Analysis.bassHz], [Analysis.bassClarity]).
({
  double hz,
  double hzQ75,
  double clarity,
  List<double> barClarity,
  List<int> barPc,
  List<double> barHz,
  List<double> barStable,
  List<double> halfHz,
  List<double> halfStable,
})
_bassAnalysis(
  Float32List mono,
  int sr,
  List<double> beats,
  int downbeat,
  int bars, {
  double tuningCents = 0,
}) {
  // Down to 4 kHz: first a plain average over f samples (its nulls fall
  // exactly where higher frequencies would fold back onto the bass band),
  // then a straight-line resample, which is exact enough this far below
  // the new Nyquist. At 4 kHz the 2048-point window lasts 0.5 s and
  // resolves bass notes a semitone apart; the clarity threshold of 0.35
  // was measured with exactly this resolution.
  const dsr = 4000.0;
  final f = math.max(1, (sr / dsr).floor());
  final avg = Float64List(mono.length ~/ f);
  for (var i = 0; i < avg.length; i++) {
    var s = 0.0;
    for (var k = 0; k < f; k++) {
      s += mono[i * f + k];
    }
    avg[i] = s / f;
  }
  final ratio = sr / f / dsr; // input samples per output sample
  final x = Float64List(math.max(0, ((avg.length - 1) / ratio).floor()));
  for (var i = 0; i < x.length; i++) {
    final p = i * ratio;
    final j = p.floor();
    final fr = p - j;
    x[i] = avg[j] * (1 - fr) + avg[math.min(j + 1, avg.length - 1)] * fr;
  }
  const n = 2048, hop = 200;
  final fft = Fft(n);
  final hann = Float64List(n);
  for (var i = 0; i < n; i++) {
    hann[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  }
  final re = Float64List(n), im = Float64List(n);
  final binHz = dsr / n;
  final lo = (30 / binHz).ceil();
  final hi = (130 / binHz).floor();
  final mag = Float64List(hi + 2);
  final chroma = [for (var b = 0; b < bars; b++) Float64List(12)];
  final barEnergy = Float64List(bars);
  final barFrames = Int32List(bars);
  final frameBar = <int>[];
  final frameHz = <double>[];
  // (Which half of its bar a frame's middle falls in.)
  final frameHalf = <int>[];
  var bar = 0;
  for (var o = 0; o + n <= x.length; o += hop) {
    final t = (o + n / 2) / dsr;
    while (bar < bars && beats[downbeat + 4 * bar + 4] <= t) {
      bar++;
    }
    if (bar >= bars) break;
    if (t < beats[downbeat + 4 * bar]) continue;
    for (var i = 0; i < n; i++) {
      re[i] = x[o + i] * hann[i];
      im[i] = 0;
    }
    fft.run(re, im);
    var top = 0.0, energy = 0.0;
    for (var b = lo - 1; b <= hi + 1; b++) {
      mag[b] = math.sqrt(re[b] * re[b] + im[b] * im[b]);
      if (b >= lo && b <= hi) {
        energy += mag[b] * mag[b];
        if (mag[b] > top) top = mag[b];
      }
    }
    barEnergy[bar] += energy;
    barFrames[bar]++;
    if (top <= 1e-9) continue;
    var peakHz = 0.0, peakMag = 0.0;
    for (var b = lo; b <= hi; b++) {
      final m = mag[b];
      if (m < 0.1 * top || m <= mag[b - 1] || m < mag[b + 1]) continue;
      final a = math.log(mag[b - 1] + 1e-12);
      final c = math.log(m + 1e-12);
      final d = math.log(mag[b + 1] + 1e-12);
      final den = a - 2 * c + d;
      final delta = den < 0 ? 0.5 * (a - d) / den : 0.0;
      final hz = (b + delta) * binHz;
      if (m > peakMag) {
        peakMag = m;
        peakHz = hz;
      }
      var midi = 12 * math.log(hz / 440) / math.ln2 + 69;
      if (tuningCents != 0) midi -= tuningCents / 100;
      final near = midi.round();
      // Only peaks on a note: drums and noise fall between notes.
      if ((midi - near).abs() > 0.35) continue;
      // Square root, as in [_chroma], so a few loud frames don't decide the
      // bar on their own (the 0.35 clarity threshold was set this way).
      chroma[bar][near % 12] += math.sqrt(m);
    }
    if (peakMag > 0) {
      frameBar.add(bar);
      frameHz.add(peakHz);
      frameHalf.add(t >= beats[downbeat + 4 * bar + 2] ? 1 : 0);
    }
  }
  // The bass note in Hz per bar (grid-free): the median of the frames'
  // strongest peak, and the share of frames within 30 cents of it.
  final perBar = [for (var b = 0; b < bars; b++) <double>[]];
  for (var i = 0; i < frameHz.length; i++) {
    perBar[frameBar[i]].add(frameHz[i]);
  }
  final barHz = <double>[];
  final barStable = <double>[];
  void held(List<double> v, List<double> hz, List<double> stable) {
    if (v.isEmpty) {
      hz.add(0);
      stable.add(0);
      return;
    }
    final s = [...v]..sort();
    final med = s[(s.length - 1) ~/ 2];
    var near = 0;
    for (final h in v) {
      if ((1200 * math.log(h / med) / math.ln2).abs() <= 30) near++;
    }
    hz.add(med);
    stable.add(near / v.length);
  }

  for (final v in perBar) {
    held(v, barHz, barStable);
  }
  // The same per half bar.
  final perHalf = [for (var b = 0; b < 2 * bars; b++) <double>[]];
  for (var i = 0; i < frameHz.length; i++) {
    perHalf[2 * frameBar[i] + frameHalf[i]].add(frameHz[i]);
  }
  final halfHz = <double>[];
  final halfStable = <double>[];
  for (final v in perHalf) {
    held(v, halfHz, halfStable);
  }

  final barClarity = <double>[];
  final barPc = <int>[];
  for (var b = 0; b < bars; b++) {
    // (-1: no bass note at all; the caller puts the chord root there.)
    var sum = 0.0, best = 0.0, pc = -1;
    for (var k = 0; k < 12; k++) {
      sum += chroma[b][k];
      if (chroma[b][k] > best) {
        best = chroma[b][k];
        pc = k;
      }
    }
    barClarity.add(sum > 0 ? best / sum : 0);
    barPc.add(pc);
  }
  // Bars with bass: within 20 dB of the loudest bar's bass band.
  var loudest = 0.0;
  final mean = Float64List(bars);
  for (var b = 0; b < bars; b++) {
    mean[b] = barFrames[b] == 0 ? 0 : barEnergy[b] / barFrames[b];
    loudest = math.max(loudest, mean[b]);
  }
  final audible = [
    for (var b = 0; b < bars; b++) loudest > 0 && mean[b] >= loudest / 100,
  ];
  double quantile(List<double> v, double q) {
    if (v.isEmpty) return 0;
    final s = [...v]..sort();
    return s[((s.length - 1) * q).round()];
  }

  final hz = [
    for (var i = 0; i < frameHz.length; i++)
      if (audible[frameBar[i]]) frameHz[i],
  ];
  return (
    hz: quantile(hz, 0.5),
    hzQ75: quantile(hz, 0.75),
    clarity: quantile([
      for (var b = 0; b < bars; b++)
        if (audible[b]) barClarity[b],
    ], 0.5),
    barClarity: barClarity,
    barPc: barPc,
    barHz: barHz,
    // (A bar without audible bass holds no bass note.)
    barStable: [for (var b = 0; b < bars; b++) audible[b] ? barStable[b] : 0.0],
    halfHz: halfHz,
    halfStable: [
      for (var h = 0; h < 2 * bars; h++) audible[h ~/ 2] ? halfStable[h] : 0.0,
    ],
  );
}

/// Full analysis of a mono signal at [sr] Hz. [even]: beats that had to be
/// tracked go on even lines where the song does (see [evenBeats]).
///
/// [look]: the beat is looked at a second time (see [secondLook]).
///
/// [evenGrid]: as [even], and a song whose attacks lie on one even grid from its
/// start to its end keeps that grid, also where its low end comes late now and
/// then and pulls the beats that are followed by ear off it.
Analysis analyze(
  Float32List mono,
  int sr, {
  double? bpmHint,
  bool even = false,
  bool evenGrid = false,
  bool look = false,
}) => _analyze(
  mono,
  sr,
  _features(mono, sr),
  bpmHint: bpmHint,
  even: even,
  evenGrid: evenGrid,
  look: look,
);

/// The same with what is heard in it, [feat]. [beatOnly]: no more than the beat.
Analysis _analyze(
  Float32List mono,
  int sr,
  _Features feat, {
  double? bpmHint,
  bool even = false,
  bool evenGrid = false,
  bool look = false,
  bool beatOnly = false,
}) {
  final env = _whiten(feat.onset, (1.0 / feat.frameSec).round());
  final lowEnv = _whiten(feat.low, (1.0 / feat.frameSec).round());
  // Kick-heavy music: the low band marks the beat most clearly.
  final mixEnv = Float64List(env.length);
  for (var i = 0; i < env.length; i++) {
    mixEnv[i] = env[i] + lowEnv[i];
  }
  final duration = mono.length / sr;
  var bpm0 = bpmHint != null
      ? estimateTempo(
          mixEnv,
          feat.frameSec,
          minBpm: bpmHint * 0.85,
          maxBpm: bpmHint * 1.15,
        )
      : estimateTempo(mixEnv, feat.frameSec);
  if (bpmHint == null) {
    // The autocorrelation sometimes picks 2/3 or 3/4 of the real tempo (or
    // the reverse); check those neighbours against the song's hits and
    // re-estimate around the better one, like a hint would.
    final alt = checkTempoFamily(
      mixEnv,
      feat.frameSec,
      feat.frameOffset,
      bpm0,
      duration,
    );
    if (alt != bpm0) {
      bpm0 = estimateTempo(
        mixEnv,
        feat.frameSec,
        minBpm: alt * 0.85,
        maxBpm: alt * 1.15,
      );
    }
  }
  final (period, phase) = fitGrid(mixEnv, feat.frameSec, bpm0);
  var beatSec = period * feat.frameSec;

  // Grid over the whole song, starting at the first beat >= 0.
  var t0 = phase * feat.frameSec + feat.frameOffset;
  while (t0 - beatSec >= 0) {
    t0 -= beatSec;
  }
  final grid = <double>[];
  for (var t = t0; t < duration; t += beatSec) {
    grid.add(t);
  }

  // Off-beat check: busy hi-hats can pull the grid half a beat over. The
  // kick band decides which of the two is the beat.
  double lowAt(double t) =>
      _interp(lowEnv, (t - feat.frameOffset) / feat.frameSec);
  var onBeat = 0.0, offBeat = 0.0;
  for (final t in grid) {
    onBeat += lowAt(t);
    offBeat += lowAt(t + beatSec / 2);
  }
  if (offBeat > onBeat * 1.25) {
    for (var i = 0; i < grid.length; i++) {
      grid[i] += beatSec / 2;
    }
    if (grid.isNotEmpty && grid.last >= duration) grid.removeLast();
    if (grid.isNotEmpty && grid.first - beatSec >= 0) {
      grid.insert(0, grid.first - beatSec);
    }
  }

  // Songs played without a click (live drums) drift away from any fixed
  // grid. Track the beats and look at the tempo curve: a real drift is a
  // smooth trend that is large next to its window-to-window jitter. Songs
  // made on a grid keep the exact grid.
  var beats = grid;
  var steady = true;
  var tempoDrift = 0.0;
  var tracked = smoothBeats([
    for (final f in trackBeats(mixEnv, period, tightness: 1600))
      f * feat.frameSec + feat.frameOffset,
  ]);
  // Follow the tracked beats over the whole song, extended to both ends
  // with the edge intervals.
  void useTracked() {
    steady = false;
    if (even || evenGrid) {
      tracked = evenBeats(tracked, mixEnv, feat.frameSec, feat.frameOffset);
    }
    final first = tracked[1] - tracked[0];
    final lastGap = tracked[tracked.length - 1] - tracked[tracked.length - 2];
    beats = [
      for (
        var t = tracked.first - first * ((tracked.first / first).floor());
        t < tracked.first - first * 0.5;
        t += first
      )
        t,
      ...tracked,
    ];
    while (beats.last + lastGap < duration) {
      beats.add(beats.last + lastGap);
    }
  }

  final holds =
      evenGrid &&
      tracked.length >= 16 &&
      _gridHolds(tracked, grid, beatSec, env, feat.frameSec, feat.frameOffset);
  if (holds) {
    double hit(List<double> v) => v.fold(
      0.0,
      (s, x) => s + _interp(env, (x - feat.frameOffset) / feat.frameSec),
    );
    var (t, by) = refitGrid(
      grid,
      beatSec,
      env,
      feat.frameSec,
      feat.frameOffset,
    );
    beatSec = by;
    t -= by * (t / by).floor();
    beats = [for (var i = 0; t + i * by < duration; i++) t + i * by];
    // (Or on a line for each of its parts, where it was cut together a little
    // beside itself.)
    final parts = _partLines(tracked, env, feat.frameSec, feat.frameOffset)?.$1;
    if (parts != null && hit(parts) > _partsOverGrid * hit(beats)) {
      steady = false;
      beats = [
        for (var x = parts.first - by; x >= 0; x -= by) x,
      ].reversed.followedBy(_inSong(parts)).toList();
      while (beats.last + by < duration) {
        beats.add(beats.last + by);
      }
    }
  }
  final tempos = <double>[];
  for (var i = 0; !holds && i + 16 < tracked.length; i += 8) {
    tempos.add(60 * 16 / (tracked[i + 16] - tracked[i]));
  }
  if (tempos.length >= 6) {
    final smooth = <double>[];
    for (var i = 0; i < tempos.length; i++) {
      final a = math.max(0, i - 2), b = math.min(tempos.length - 1, i + 2);
      var s = 0.0;
      for (var k = a; k <= b; k++) {
        s += tempos[k];
      }
      smooth.add(s / (b - a + 1));
    }
    var noise = 0.0;
    for (var i = 0; i < tempos.length; i++) {
      noise += (tempos[i] - smooth[i]) * (tempos[i] - smooth[i]);
    }
    noise = math.sqrt(noise / tempos.length);
    tempoDrift = smooth.reduce(math.max) - smooth.reduce(math.min);
    final bpmNow = 60 / beatSec;
    if (tempoDrift > math.max(2.5 * noise, 0.012 * bpmNow)) useTracked();
  }
  // No clear drift, but the exact grid can still slip off the hits in
  // places (a song whose tempo was nudged between parts). Follow the
  // tracked beats when they are locked onto the hits in clearly more
  // windows and match the hits at least as well, as long as they keep a
  // plain beat (no skipped or doubled beats) on the grid's phase.
  if (steady &&
      !holds &&
      tracked.length >= 16 &&
      _trackedIsBetter(
        tracked,
        grid,
        beatSec,
        mixEnv,
        feat.frameSec,
        feat.frameOffset,
      )) {
    useTracked();
  }

  if (beatOnly) {
    final bpm = steady
        ? 60 / beatSec
        : 60 * (beats.length - 1) / (beats.last - beats.first);
    return Analysis(
      bpm: bpm,
      beats: beats,
      downbeat: 0,
      key: const SongKey(0, true, 0),
      barDb: const [],
      duration: duration,
      beatLock: beatLock(
        beats,
        60 / bpm,
        mixEnv,
        feat.frameSec,
        feat.frameOffset,
      ),
    );
  }

  // Once more, as a whole (see zaag_beat_doctor.dart).
  final ears = BeatEars(mixEnv, lowEnv, feat.frameSec, feat.frameOffset);
  var fix = BeatFix.none;
  if (look) {
    final again = secondLook(beats, grid, beatSec, ears, duration);
    fix = again.fix;
    if (fix != BeatFix.none) {
      beats = again.beats;
      steady = true;
    }
  }

  // Downbeat: chords change and low drums hit on beat 1. The notes are
  // read against the song's own tuning (0 near A440: read as before).
  final tuning = usableTuning(estimateTuning(mono, sr));
  final chroma = _chroma(mono, sr, tuning);
  final cSec = _cHop / sr;
  final cOff = _cWin / 2 / sr;
  final beatChroma = <Float64List>[];
  final beatLow = <double>[];
  for (var i = 0; i < beats.length; i++) {
    final a = ((beats[i] - feat.frameOffset) / feat.frameSec).round();
    // Chroma frames centred inside this beat.
    final ca = ((beats[i] - cOff) / cSec).ceil();
    final cb = math.min(
      chroma.length,
      ((beats[i] + beatSec - cOff) / cSec).ceil(),
    );
    final c = Float64List(12);
    for (var f = math.max(0, ca); f < cb; f++) {
      for (var k = 0; k < 12; k++) {
        c[k] += chroma[f][k];
      }
    }
    beatChroma.add(c);
    var l = 0.0;
    for (
      var f = math.max(0, a - 2);
      f <= math.min(lowEnv.length - 1, a + 2);
      f++
    ) {
      l = math.max(l, lowEnv[f]);
    }
    beatLow.add(l);
  }
  double cosSim(Float64List a, Float64List b) {
    var ab = 0.0, aa = 0.0, bb = 0.0;
    for (var k = 0; k < 12; k++) {
      ab += a[k] * b[k];
      aa += a[k] * a[k];
      bb += b[k] * b[k];
    }
    return (aa == 0 || bb == 0) ? 1 : ab / math.sqrt(aa * bb);
  }

  final lowMean = beatLow.isEmpty
      ? 1.0
      : beatLow.reduce((a, b) => a + b) / beatLow.length;
  var downbeat = 0;
  var bestDb = double.negativeInfinity;
  for (var p = 0; p < 4; p++) {
    var s = 0.0;
    var n = 0;
    for (var i = p; i < beats.length; i += 4) {
      if (i == 0) continue;
      s += (1 - cosSim(beatChroma[i], beatChroma[i - 1])) * 4;
      s += 0.5 * beatLow[i] / (lowMean == 0 ? 1 : lowMean);
      n++;
    }
    final score = n == 0 ? 0 : s / n;
    if (score > bestDb) {
      bestDb = score.toDouble();
      downbeat = p;
    }
  }

  // Key from the whole-song chroma.
  final total = Float64List(12);
  for (final c in chroma) {
    for (var k = 0; k < 12; k++) {
      total[k] += c[k];
    }
  }
  // The profile key: kept when the song is at A440 and it fits well (the
  // key analyzer below then only adds key changes); else the analyzer's.
  final profileKey = detectKey(total);

  // Loudness per bar, overall and in the kick/bass band (< 150 Hz, two
  // one-pole low-passes): breakdowns lose their kick and bass.
  final low = Float32List(mono.length);
  final lpK = 1 - math.exp(-2 * math.pi * 150 / sr);
  var l1 = 0.0, l2 = 0.0;
  for (var j = 0; j < mono.length; j++) {
    l1 += lpK * (mono[j] - l1);
    l2 += lpK * (l1 - l2);
    low[j] = l2;
  }
  // The chords, leads and voice (200 Hz to 8 kHz: two one-pole high-passes
  // and two low-passes), which a chorus adds over a bass-only part.
  final mid = Float32List(mono.length);
  final hpK = math.exp(-2 * math.pi * 200 / sr);
  final lpM = 1 - math.exp(-2 * math.pi * math.min(8000, 0.45 * sr) / sr);
  var h1 = 0.0, h2 = 0.0, x1 = 0.0, y1 = 0.0, m1 = 0.0, m2 = 0.0;
  for (var j = 0; j < mono.length; j++) {
    final x = mono[j].toDouble();
    h1 = hpK * (h1 + x - x1);
    x1 = x;
    h2 = hpK * (h2 + h1 - y1);
    y1 = h1;
    m1 += lpM * (h2 - m1);
    m2 += lpM * (m1 - m2);
    mid[j] = m2;
  }
  final barDb = <double>[];
  final barLowDb = <double>[];
  final barMidDb = <double>[];
  final barDensity = <double>[];
  for (var i = downbeat; i + 4 < beats.length; i += 4) {
    final a = (beats[i] * sr).round();
    final b = math.min(mono.length, (beats[i + 4] * sr).round());
    var ss = 0.0, sl = 0.0, sm = 0.0;
    for (var j = a; j < b; j++) {
      ss += mono[j] * mono[j];
      sl += low[j] * low[j];
      sm += mid[j] * mid[j];
    }
    final n = math.max(1, b - a);
    barDb.add(10 * math.log(ss / n + 1e-18) / math.ln10);
    barLowDb.add(10 * math.log(sl / n + 1e-18) / math.ln10);
    barMidDb.add(10 * math.log(sm / n + 1e-18) / math.ln10);
    // How busy: the mean spectral flux of the bar's frames.
    final fa = math.max(
      0,
      ((beats[i] - feat.frameOffset) / feat.frameSec).ceil(),
    );
    final fb = math.min(
      feat.onset.length,
      ((beats[i + 4] - feat.frameOffset) / feat.frameSec).ceil(),
    );
    var fl = 0.0;
    for (var fr = fa; fr < fb; fr++) {
      fl += feat.onset[fr];
    }
    barDensity.add(fb > fa ? fl / (fb - fa) : 0);
  }
  // Over the song's busiest bars (the 95th percentile), 0..1.
  if (barDensity.isNotEmpty) {
    final sorted = [...barDensity]..sort();
    final top = sorted[((sorted.length - 1) * 0.95).round()];
    for (var k = 0; k < barDensity.length; k++) {
      barDensity[k] = top > 0 ? (barDensity[k] / top).clamp(0.0, 1.0) : 0;
    }
  }

  // Chroma per bar (all notes, then the bass notes).
  final barChroma = <Float64List>[];
  for (var i = downbeat; i + 4 < beats.length; i += 4) {
    final ca = math.max(0, ((beats[i] - cOff) / cSec).ceil());
    final cb = math.min(chroma.length, ((beats[i + 4] - cOff) / cSec).ceil());
    final c = Float64List(36);
    for (var fr = ca; fr < cb; fr++) {
      for (var k = 0; k < 36; k++) {
        c[k] += chroma[fr][k];
      }
    }
    barChroma.add(c);
  }
  final nBars = barChroma.length;
  final bass = _bassAnalysis(
    mono,
    sr,
    beats,
    downbeat,
    nBars,
    tuningCents: tuning,
  );
  int? bassPcAt(int b, double stable) {
    final hz = bass.barHz[b];
    if (hz <= 0 || bass.barStable[b] < stable) return null;
    final midi = 12 * math.log(hz / 440) / math.ln2 + 69 - tuning / 100;
    return (midi.round() % 12 + 12) % 12;
  }

  final barBass = [
    for (var b = 0; b < nBars; b++) bassPcAt(b, stableBass) ?? -1,
  ];

  // The key analyzer's reading (see [readKey]) on the key chroma.
  final keyChroma = [for (final c in barChroma) c.sublist(24, 36)];
  final keyTotal = Float64List(12);
  for (final c in keyChroma) {
    for (var k = 0; k < 12; k++) {
      keyTotal[k] += c[k];
    }
  }
  List<int> rootsFor(int set) => [
    for (final c in barChroma) rawChordRoot(c, SongKey(set, false, 0)),
  ];
  final song = readKey(
    barChroma: keyChroma,
    rootsFor: rootsFor,
    barBass: barBass,
  );
  // The song's key: the profile key when it is trusted (an A440 song
  // whose profile fits well: kept as before), with one correction: when
  // the analyzer is sure the scale is the other mode on the same root (a
  // G minor song the profile calls G major), the mode follows it (the
  // root, and with it every kick note, stays); and a song that changes
  // key, whose sum the profile reads as a third key, gets the analyzer's
  // (its first key's). Else the analyzer's key.
  final keepKey = tuning == 0 && profileKey.confidence >= trustedKeyFit;
  SongKey analyzed(int code) {
    final root = keyCodeRoot(code), minor = keyCodeMinor(code);
    return SongKey(root, minor, keyFit(keyTotal, root, minor));
  }

  final SongKey key;
  if (!keepKey) {
    key = analyzed(song.key);
  } else {
    final set = scaleSetOf(song.key);
    final flipped = keyCode(profileKey.root, !profileKey.minor);
    final profileSet = scaleSetOf(keyCode(profileKey.root, profileKey.minor));
    // The profile's scale where the song's parts clearly name others, and
    // never it (a song in C, then in D: the sum reads G major).
    final clearParts = song.votes.fold(0.0, (x, y) => x + y);
    final unplayed =
        clearParts >= 0.5 && song.votes[profileSet] < 0.1 * clearParts;
    key = song.sure >= 0.5 && profileSet != set && scaleSetOf(flipped) == set
        ? analyzed(flipped)
        : profileSet != set && (song.changesKey || unplayed)
        ? analyzed(song.key)
        : profileKey;
  }
  // How sure the song's key is: the analyzer's sureness, and a kept
  // profile key at least as sure as its profile fit.
  final keySure = math.max(
    song.sureOf(keyCode(key.root, key.minor)),
    identical(key, profileKey) ? profileKey.confidence : 1e-3,
  );
  // Per bar, the key in force, with the song's key on its own scale (and
  // its bars as sure as the song's key).
  final reading = readKey(
    barChroma: keyChroma,
    rootsFor: rootsFor,
    barBass: barBass,
    home: keyCode(key.root, key.minor),
    homeSure: keySure,
  );
  SongKey keyOf(int code) {
    final root = keyCodeRoot(code), minor = keyCodeMinor(code);
    return root == key.root && minor == key.minor
        ? key
        : SongKey(root, minor, key.confidence);
  }

  // Chord root per bar (in the bar's key), so the kick can follow the
  // bassline, and how sure it is: the score's lead over the next root,
  // raised to the bass's steadiness where a stable bass plays that root,
  // and cut where a stable bass plays another note (the kick is the
  // bass: over C/G it plays G), the steadier the bass the more.
  // A root the steady bass (at least [rootBassSteady]) disagrees with,
  // cut under [rootSureLevel] by it, gives way to that bass note: the
  // chroma guessed a chord over a bass that plays one note.
  final barRoots = <int>[];
  final barRootConf = <double>[];
  for (var b = 0; b < nBars; b++) {
    final r = chordRoot(barChroma[b], keyOf(reading.barKey[b]));
    var conf = r.conf;
    var root = r.root;
    final p = barBass[b];
    if (p >= 0) {
      conf = p == r.root
          ? math.max(conf, bass.barStable[b])
          : conf * (1 - bass.barStable[b]);
    }
    final steady = bassPcAt(b, rootBassSteady);
    if (steady != null && steady != root && conf < rootSureLevel) {
      root = steady;
    }
    barRoots.add(root);
    barRootConf.add(conf);
  }
  final barTopPcs = [
    for (final c in barChroma) barTopPcsOf(Float64List.sublistView(c, 24, 36)),
  ];
  // The phrase grid and the hook (see [phraseGridOf], [barHookOf]).
  final harm = [for (final c in barChroma) Float64List.sublistView(c, 24, 36)];
  final phrases = phraseGridOf(
    harm,
    barLowDb.take(nBars).toList(),
    barMidDb.take(nBars).toList(),
    barDensity.take(nBars).toList(),
  );
  // The bars that change chord halfway.
  final halfNotes = <int>[];
  for (var b = 0; b < nBars; b++) {
    final i = downbeat + 4 * b;
    final halves = <Float64List>[];
    for (var h = 0; h < 2; h++) {
      final ca = math.max(0, ((beats[i + 2 * h] - cOff) / cSec).ceil());
      final cb = math.min(
        chroma.length,
        ((beats[i + 2 * h + 2] - cOff) / cSec).ceil(),
      );
      final c = Float64List(36);
      for (var fr = ca; fr < cb; fr++) {
        for (var k = 0; k < 36; k++) {
          c[k] += chroma[fr][k];
        }
      }
      halves.add(c);
    }
    int? bassOf(int h) {
      final hz = bass.halfHz[2 * b + h];
      if (hz <= 0 || bass.halfStable[2 * b + h] < halfBassStable) return null;
      final midi = 12 * math.log(hz / 440) / math.ln2 + 69 - tuning / 100;
      return (midi.round() % 12 + 12) % 12;
    }

    halfNotes.addAll(
      halfNotesOf(
        halves[0],
        halves[1],
        keyOf(reading.barKey[b]),
        bass0: bassOf(0),
        bass1: bassOf(1),
      ),
    );
  }
  final bpm = steady
      ? 60 / beatSec
      : 60 * (beats.length - 1) / (beats.last - beats.first);
  var lock = beatLock(beats, 60 / bpm, mixEnv, feat.frameSec, feat.frameOffset);
  final most = look ? sureAtMost(beats, ears) : 1.0;
  lock = math.min(lock, most);
  if (look && lock < kBeatSure) {
    final sure = math.min(most, sureOf(beats, 60 / bpm, ears));
    // (Still not: how else could it go?)
    if (sure < kBeatSure && lock > 0) {
      Analysis? best;
      (double?, bool)? way;
      var least = math.max(kBeatSure, math.max(sure, lock) + .15);
      void hear({double? hint, bool even = true}) {
        final o = _analyze(
          mono,
          sr,
          feat,
          bpmHint: hint,
          even: even,
          beatOnly: true,
        );
        final s = math.min(
          sureAtMost(o.beats, ears),
          math.max(o.beatLock, sureOf(o.beats, o.beatSec, ears)),
        );
        if (s >= least) (best, least, way) = (o, s, (hint, even));
      }

      hear();
      hear(even: false);
      if (best == null && bpmHint == null) {
        // (Three hits of a wrong beat in four can be on something, too.)
        least = math.max(.85, least + .15);
        for (final r in const [4 / 3, 3 / 4, 3 / 2, 2 / 3]) {
          final t = bpm * r;
          if (t >= 70 && t <= 200) hear(hint: t);
        }
      }
      if (best case final o?) {
        return _analyze(mono, sr, feat, bpmHint: way!.$1, even: way!.$2)._copy(
          beatLock: least,
          beatFix: (o.bpm / bpm - 1).abs() > .1 ? BeatFix.speed : BeatFix.parts,
        );
      }
    }
    if (sure > lock) {
      lock = sure;
      if (fix == BeatFix.none && sure >= kBeatSure) fix = BeatFix.offBeat;
    }
  }
  return Analysis(
    bpm: bpm,
    beats: beats,
    beatFix: fix,
    downbeat: downbeat,
    key: key,
    barDb: barDb,
    barLowDb: barLowDb,
    barMidDb: barMidDb,
    barDensity: barDensity,
    barRoots: barRoots,
    duration: duration,
    steady: steady,
    tempoDrift: tempoDrift,
    beatLock: lock,
    lockOnHalf: lockOnHalf(beats, mixEnv, feat.frameSec, feat.frameOffset),
    bassHz: bass.hz,
    bassHzQ75: bass.hzQ75,
    bassClarity: bass.clarity,
    barBassClarity: bass.barClarity,
    barBassPc: [
      for (var b = 0; b < nBars; b++)
        bass.barPc[b] < 0 ? barRoots[b] : bass.barPc[b],
    ],
    tuningCents: tuning,
    barBassHz: bass.barHz,
    barBassStable: bass.barStable,
    barKey: reading.barKey,
    barKeyConf: reading.barSure,
    barRootConf: barRootConf,
    barTopPcs: barTopPcs,
    halfNotes: halfNotes,
    keySure: keySure,
    keyRunnerUp: reading.runnerUp,
    keyMargin: reading.margin,
    barNovelty: phrases.novelty,
    phraseBar: phrases.phraseBar,
    phraseSure: phrases.sure,
    barHook: barHookOf(harm),
  );
}

/// The phrase grid: per bar how much the music changes there, and the bar
/// the 8-bar phrases start on.
class PhraseGrid {
  final List<double> novelty;
  final int phraseBar;
  final double sure;
  const PhraseGrid(this.novelty, this.phraseBar, this.sure);
}

double _cosine(List<double> a, List<double> b) {
  var ab = 0.0, aa = 0.0, bb = 0.0;
  for (var i = 0; i < a.length; i++) {
    ab += a[i] * b[i];
    aa += a[i] * a[i];
    bb += b[i] * b[i];
  }
  return aa <= 0 || bb <= 0 ? 1 : ab / math.sqrt(aa * bb);
}

/// The phrase grid of a song from its bars: [chroma] (12 values per bar,
/// the harmonic part), [lowDb], [midDb] and [density].
///
/// Each bar gets a vector of 15 values: its chroma (the strongest note 1)
/// and its low level, mid level and density, each scaled 0..1 over the
/// song (over 6 dB at least for the levels, 0.2 for the density). A bar's novelty is 1 − the cosine similarity of the mean of the
/// four bars before it and the mean of it and the three after (0 where
/// either side is short of bars). The phrase start is the offset o in
/// 0..7 with the most novelty on bars o + 8k plus half as much on bars
/// o + 4 + 8k, counting only the bars where the novelty peaks; how sure is (best − second best) / best, and under 0.15
/// the grid starts on bar 0.
PhraseGrid phraseGridOf(
  List<Float64List> chroma,
  List<double> lowDb,
  List<double> midDb,
  List<double> density,
) {
  final n = chroma.length;
  if (n < 16) return PhraseGrid(List.filled(n, 0.0), 0, 0);
  // (Scaled over at least [floor]: a song that hardly changes in level
  // is not made to look like it changes a lot.)
  List<double> scaled(List<double> v, double floor) {
    if (v.length < n) return List.filled(n, 0.0);
    var lo = double.infinity, hi = -double.infinity;
    for (var i = 0; i < n; i++) {
      lo = math.min(lo, v[i]);
      hi = math.max(hi, v[i]);
    }
    final span = math.max(floor, hi - lo);
    return [for (var i = 0; i < n; i++) (v[i] - lo) / span];
  }

  final low = scaled(lowDb, 6), mid = scaled(midDb, 6);
  final dens = scaled(density, 0.2);
  final vec = <List<double>>[];
  for (var b = 0; b < n; b++) {
    var top = 0.0;
    for (final v in chroma[b]) {
      top = math.max(top, v);
    }
    vec.add([
      for (final v in chroma[b]) top > 0 ? v / top : 0.0,
      low[b],
      mid[b],
      dens[b],
    ]);
  }
  List<double> mean(int from, int to) {
    final m = List.filled(15, 0.0);
    for (var b = from; b < to; b++) {
      for (var k = 0; k < 15; k++) {
        m[k] += vec[b][k] / (to - from);
      }
    }
    return m;
  }

  final nov = List.filled(n, 0.0);
  for (var b = 4; b + 4 <= n; b++) {
    nov[b] = (1 - _cosine(mean(b - 4, b), mean(b, b + 4))).clamp(0.0, 1.0);
  }
  // (Only the peaks count: a change shows over the bars around it too, and
  // those must not pull the grid a bar early or late.)
  final peak = [
    for (var b = 0; b < n; b++)
      (b == 0 || nov[b] >= nov[b - 1]) && (b == n - 1 || nov[b] >= nov[b + 1])
          ? nov[b]
          : 0.0,
  ];
  final score = List.filled(8, 0.0);
  for (var o = 0; o < 8; o++) {
    for (var b = o; b < n; b += 8) {
      score[o] += peak[b];
    }
    for (var b = o + 4; b < n; b += 8) {
      score[o] += 0.5 * peak[b];
    }
  }
  var best = 0;
  for (var o = 1; o < 8; o++) {
    if (score[o] > score[best]) best = o;
  }
  var second = 0.0;
  for (var o = 0; o < 8; o++) {
    if (o != best) second = math.max(second, score[o]);
  }
  final sure = score[best] > 0 ? (score[best] - second) / score[best] : 0.0;
  return PhraseGrid(nov, sure < 0.15 ? 0 : best, sure);
}

/// Per bar, how much it belongs to the song's hook: each 4-bar block of
/// [chroma] (the harmonic part, 12 values per bar) is scored by how alike
/// it is (cosine) to the most alike block that starts 8 or more bars away
/// (a loop played twice in one phrase is not a hook by itself);
/// 0.85 or more is the hook (1), going down to 0 at 0.70. A bar takes the
/// highest score of the blocks it is in.
List<double> barHookOf(List<Float64List> chroma) {
  final n = chroma.length;
  if (n < 8) return List.filled(n, 0.0);
  final blocks = [
    for (var b = 0; b + 4 <= n; b++)
      [for (var i = b; i < b + 4; i++) ...chroma[i]],
  ];
  final out = List.filled(n, 0.0);
  for (var b = 0; b < blocks.length; b++) {
    var best = 0.0;
    for (var c = 0; c < blocks.length; c++) {
      if ((c - b).abs() < 8) continue;
      best = math.max(best, _cosine(blocks[b], blocks[c]));
    }
    final h = ((best - 0.70) / 0.15).clamp(0.0, 1.0);
    for (var i = b; i < b + 4; i++) {
      out[i] = math.max(out[i], h);
    }
  }
  return out;
}

/// The share of a half bar's bass frames on one note from which that note
/// is the half's bass ([halfNotesOf]).
const halfBassStable = 0.4;

/// Under this the two halves of a bar sound alike (the correlation of
/// their chroma), and how sure each half's chord root has to be, for the
/// bar to count as two chords ([halfNotesOf]).
const halfAlike = 0.60, halfRootSure = 0.50;

/// The notes of the two halves of a bar from their chroma ([first],
/// [second]: 36 values each, as a bar's) in [key], and each half's steady
/// bass note ([bass0], [bass1]: null where it holds none): the bass note,
/// else the chord root, of each half when the bar changes chord halfway,
/// else -1 twice. A bar changes chord when its halves sound different,
/// each half has a chord root that is sure, and the bass moves too (or
/// isn't clear in one of them).
List<int> halfNotesOf(
  Float64List first,
  Float64List second,
  SongKey key, {
  int? bass0,
  int? bass1,
}) {
  const same = [-1, -1];
  var ma = 0.0, mb = 0.0;
  for (var k = 0; k < 12; k++) {
    ma += first[k] / 12;
    mb += second[k] / 12;
  }
  var ab = 0.0, aa = 0.0, bb = 0.0;
  for (var k = 0; k < 12; k++) {
    final x = first[k] - ma, y = second[k] - mb;
    ab += x * y;
    aa += x * x;
    bb += y * y;
  }
  if (aa <= 0 || bb <= 0) return same;
  if (ab / math.sqrt(aa * bb) >= halfAlike) return same;
  final r0 = chordRoot(first, key), r1 = chordRoot(second, key);
  if (r0.conf < halfRootSure || r1.conf < halfRootSure) return same;
  if (bass0 != null && bass1 != null && bass0 == bass1) return same;
  final n0 = bass0 ?? r0.root, n1 = bass1 ?? r1.root;
  return n0 == n1 ? same : [n0, n1];
}

/// Share of a bar's bass frames on one note (see [Analysis.barBassStable])
/// from which the bar's bass counts as a stable note.
const stableBass = 0.6;

/// A chord root under this sureness counts as a guess (the planner's
/// rootSureMin).
const rootSureLevel = 0.3;

/// Share of a bar's bass frames on one note from which that note replaces
/// a chord root it cut to a guess (see [rootSureLevel]).
const rootBassSteady = 0.5;

/// How many of a bar's strongest pitch classes [Analysis.barTopPcs] keeps.
const barTopCount = 4;

/// The strongest pitch classes of one bar's key chroma ([_chroma]'s
/// bins 24-35: the notes from 130 Hz to 2 kHz by energy, the chord above
/// the bass), up to [barTopCount], strongest first; only those with at
/// least a tenth of the strongest one's weight. Empty for a bar without
/// notes.
List<int> barTopPcsOf(Float64List c) {
  final order = [for (var k = 0; k < 12; k++) k]
    ..sort((x, y) => c[y] != c[x] ? c[y].compareTo(c[x]) : x - y);
  final top = c[order.first];
  if (top <= 0) return const [];
  return [
    for (final k in order.take(barTopCount))
      if (c[k] >= 0.1 * top) k,
  ];
}

/// The profile fit (see [detectKey]) from which an A440 song keeps its
/// profile key (the app has called keys under 0.5 unsure all along).
const trustedKeyFit = 0.5;

/// How well key [root] / [minor] fits [chroma] (the Krumhansl-Kessler
/// correlation, as [detectKey] scores it).
double keyFit(Float64List chroma, int root, bool minor) =>
    _corr(chroma, minor ? _minor : _major, root);

double _corr(Float64List chroma, List<double> prof, int root) {
  var mx = 0.0, my = 0.0;
  for (var k = 0; k < 12; k++) {
    mx += chroma[k];
    my += prof[k];
  }
  mx /= 12;
  my /= 12;
  var sxy = 0.0, sxx = 0.0, syy = 0.0;
  for (var k = 0; k < 12; k++) {
    final x = chroma[(k + root) % 12] - mx;
    final y = prof[k] - my;
    sxy += x * y;
    sxx += x * x;
    syy += y * y;
  }
  return (sxx == 0 || syy == 0) ? 0 : sxy / math.sqrt(sxx * syy);
}

SongKey detectKey(Float64List chroma) {
  var best = const SongKey(0, false, -1);
  for (var r = 0; r < 12; r++) {
    final maj = _corr(chroma, _major, r);
    final min = _corr(chroma, _minor, r);
    if (maj > best.confidence) best = SongKey(r, false, maj);
    if (min > best.confidence) best = SongKey(r, true, min);
  }
  return best;
}

const _majorScale = majorSteps;
const _minorScale = minorSteps;

/// Each root's score in one bar ([chordRoot]): the bass note plus how
/// well a major or minor triad on it fits, with a small bonus for chords
/// in [key]. Null for a bar without notes.
List<double>? _rootScores(Float64List c, SongKey key) {
  var fullSum = 0.0, bassSum = 0.0;
  for (var k = 0; k < 12; k++) {
    fullSum += c[k];
    bassSum += c[12 + k];
  }
  if (fullSum <= 0) return null;
  final scale = key.minor ? _minorScale : _majorScale;
  final full = c.sublist(0, 12);
  double score(int r) {
    final third = math.max(full[(r + 3) % 12], full[(r + 4) % 12]);
    final triad = (full[r] + full[(r + 7) % 12] + 0.7 * third) / fullSum;
    final bass = bassSum > 0 ? c[12 + r] / bassSum : 0.0;
    final inKey = scale.contains((r - key.root + 12) % 12) ? 0.08 : 0.0;
    return triad + 1.2 * bass + inKey;
  }

  return [for (var r = 0; r < 12; r++) score(r)];
}

/// The root that scores best in one bar (see [chordRoot]), without the
/// pull to the home note; -1 for a bar without notes.
int rawChordRoot(Float64List c, SongKey key) {
  final s = _rootScores(c, key);
  if (s == null) return -1;
  var best = 0;
  for (var r = 1; r < 12; r++) {
    if (s[r] > s[best]) best = r;
  }
  return best;
}

/// Relative score lead (see [chordRoot]) that reads as fully sure.
const rootLeadFull = 0.25;

/// The chord root (pitch class) of one bar from its chroma (0-11 all notes,
/// 12-23 bass notes), and how sure it is (0..1). Scores each root by the
/// bass note plus how well a major or minor triad on it fits, with a small
/// bonus for chords in [key] (the bar's key). Ambiguous bars return the
/// key's root, so a wrong guess can't put the kick out of tune. The
/// sureness is the root's score lead over the best other root, relative
/// to its score ([rootLeadFull] = 1); 0 when the key's root was kept over
/// a root that scored better, and for a bar without notes.
({int root, double conf}) chordRoot(Float64List c, SongKey key) {
  final s = _rootScores(c, key);
  if (s == null) return (root: key.root, conf: 0.0);
  var best = key.root;
  var bestScore = s[key.root];
  final home = bestScore;
  for (var r = 0; r < 12; r++) {
    if (s[r] > bestScore) {
      bestScore = s[r];
      best = r;
    }
  }
  // Leave the tonic only when another root clearly wins.
  final root = bestScore > home * 1.15 ? best : key.root;
  var other = 0.0;
  for (var r = 0; r < 12; r++) {
    if (r != root) other = math.max(other, s[r]);
  }
  final lead = s[root] > 0 ? (s[root] - other) / s[root] : 0.0;
  return (root: root, conf: (lead / rootLeadFull).clamp(0.0, 1.0).toDouble());
}

/// The hits of [mono] for the second look at its beat (see [secondLook]).
BeatEars earsOf(Float32List mono, int sr) {
  final feat = _features(mono, sr);
  final span = (1.0 / feat.frameSec).round();
  final env = _whiten(feat.onset, span), low = _whiten(feat.low, span);
  return BeatEars(
    Float64List.fromList([
      for (var i = 0; i < env.length; i++) env[i] + low[i],
    ]),
    low,
    feat.frameSec,
    feat.frameOffset,
  );
}
