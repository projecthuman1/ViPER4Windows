// The keyboard's sounds, made ready before they are played: a kick takes up
// to half a second to make, a press must sound at once. They are made next to
// the app (isolates), the keys in the middle first, and loaded into the note
// engine ([ZaagNotes]); a key plays what lands in the edit when it is
// recorded: the same kick (ZaagHitPreview.layer, as the editor's live sound)
// or melody note (buildRemixTrack), at the level it has in the mix.
//
// A tap is a short kick and a held key a long one, but when a key goes down
// nobody knows which it will be. So it starts as the short one (most are
// taps, and a tap is little more than its attack), and after a tenth of a
// second the sound goes over into the long one ([joinHold]): the same place
// in both, the subs in step, so there is one hit and no click. Let go in
// time ([heldLong] is not reached), the engine goes back into the short
// kick, which plays to its end as in the edit.

import 'dart:async';
import 'dart:convert' show jsonEncode;
import 'dart:io' show Platform;
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'zaag_analysis.dart';
import 'zaag_design.dart' show DesignUse;
import 'zaag_design_registry.dart';
import 'zaag_edits.dart' show blockAt;
import 'zaag_editor_controller.dart';
import 'zaag_high.dart' show HighTone;
import 'zaag_hit_preview.dart';
import 'zaag_kick_edits.dart' show kickPosOf;
import 'zaag_kick_regen.dart' show PlanKick, foldStep, scaleOf;
import 'zaag_long_kick.dart';
import 'zaag_melody.dart' show RemixSound, SynthTone;
import 'zaag_notes.dart';
import 'zaag_remix.dart';
import 'zaag_render.dart';
import 'zaag_service.dart';
import 'zaag_style_voice.dart' show SynthBank, arrangeStyle, kHighStyle;
import 'zaag_take.dart';
import 'zaag_take_kicks.dart' show strayFlavor;

/// The longest sound of a held key: beats, and seconds at a slow tempo.
const kKeyHoldBeats = kMaxHoldBeats, kKeyKickSec = 6.0, kKeyNoteSec = 4.0;

/// When a held key's short kick has gone over into the long one, seconds:
/// later than most taps last, sooner than the ear misses the long one.
const kKeyJoinSec = 0.12;

/// What the kick keys play: a kick like [like] on the key's note.
class KeyKicks {
  /// The kick of the edit they sound like: its bank, level, low-pass and
  /// step-up are taken. Its step is the bar's own note ([kSongNote]).
  final KickHit like;

  /// How a held key's kick growls and sings, and its beats' length; how long
  /// it is comes from the bank.
  final KickHold hold;

  /// The sine sub under it (see ZaagPlan.subSpans).
  final bool sub;

  /// How long a tap rings, seconds.
  final double short;

  /// Its part's level in the editor, dB (see ZaagPlan.partKickDb).
  final double db;
  const KeyKicks(
    this.like, {
    required this.hold,
    this.sub = false,
    this.short = 1.2,
    this.db = 0,
  });

  /// The kick a key plays at [t] seconds of the edit in [c], chosen as a
  /// recorded one is when it lands there (see landKicks): like the nearest
  /// whole kick on the beat, growling as the nearest long one does. [high]:
  /// the synth that sings in the long ones.
  static KeyKicks at(
    ZaagEditorController c,
    double t, {
    HighTone high = HighTone.none,
  }) {
    final a = c.a, plan = c.plan;
    final here = kickPosOf(a, t);
    final pos = here.roundToDouble();
    PlanKick? plain, long;
    var best = double.infinity, bestLong = double.infinity;
    for (final k in c.kicks) {
      final h = k.planned;
      final d = (k.pos - pos).abs();
      // (One off the beat, that climbs or is filtered only when there is no
      // other near; a chopped one or a synth on its own is no kick to go by.)
      final cost =
          d +
          6 * (d - d.roundToDouble()).abs() +
          (h.rise == 0 ? 0 : 8) +
          // (Nor one a build starts soft with, as landKicks.)
          (h.gain < 0.9 ? 1e4 : 0) +
          (h.lp > 0 || h.hp > 0 ? 16 : 0) +
          strayFlavor(plan, h, t);
      if (h.hold != null) {
        if (cost < bestLong) {
          bestLong = cost;
          long = k;
        }
      }
      // (A long one of the style's own rhythm is one of its kicks.)
      if ((h.hold == null || plan.ownHold(h)) &&
          (h.hp <= 0 || h.duck > 0) &&
          !plan.cutShort(h) &&
          cost < best) {
        best = cost;
        plain = k;
      }
    }
    final src = (plain ?? long)?.planned;
    final notes = plan.barNotes;
    final bar = (here / 4 + 1e-6).floor();
    var perBeat = c.result?.kickRatio ?? 1;
    final o = c.previewOptions();
    var style = '${c.result?.options?['style'] ?? ''}';
    var tekk = o.playsTekk(o);
    for (final p in plan.scriptParts) {
      if (p.startSec > t + 1e-3) continue;
      perBeat = p.perBar / 4;
      style = p.o.style;
      tekk = o.playsTekk(p.o);
    }
    // (As long as the planner lets a kick ring that nothing follows.)
    // (A tap of the tekk kick is its first half, the kick: the bass comes in
    // where a key is still down then.)
    final tight = o.shortKicks == ShortKicks.tight;
    // (Of a flavor what its own says, on its part's kick grid.)
    final flavor = src == null ? null : plan.flavorOf(src);
    final short = flavor != null
        ? flavor.len.tap * a.beatSec / perBeat
        : tekk
        ? 0.5 * a.beatSec / perBeat
        : tight
        ? tightLen(
            style == kHighStyle ? style : arrangeStyle(style),
            kMaxRing,
            a.beatSec / perBeat,
          )
        : kMaxRing;
    var db = 0.0;
    for (final s in plan.partKickDb) {
      if (t >= s.start && t < s.end) db += s.db;
    }
    return KeyKicks(
      // (Open, as recorded kicks land, also where the edit's are muffled.)
      KickHit(
        t,
        src != null && src.gain > 0 ? src.gain : 1,
        0,
        src?.duck ?? 1,
        bank: src?.bank ?? 0,
        step: notes.isEmpty
            ? 0
            : foldStep(notes[bar.clamp(0, notes.length - 1)] - a.key.root),
        stepUp: src?.stepUp ?? 0,
        kickBeat:
            (tekk || flavor != null) &&
                (perBeat - (c.result?.kickRatio ?? perBeat)).abs() > 1e-6
            ? a.beatSec / perBeat
            : 0,
        own: src?.own,
      ),
      hold: KickHold(
        1,
        k: perBeat,
        growl: long?.planned.hold!.growl ?? HoldGrowl.beat,
        beatSec: a.beatSec,
        high: high,
        own: long?.planned.hold!.own ?? false,
      ),
      sub: plan.subSpans.any((s) => t >= s.start && t < s.end),
      short: short,
      db: db,
    );
  }

  /// Two that give the same sounds have the same one. (Its level isn't in
  /// it, nor where [like] is: a press sets the first, the keys all play a
  /// kick on the beat.)
  String get _key =>
      '${like.bank} ${like.lp} ${like.stepUp} ${like.kickBeat} '
      '${hold.copyWith(beats: 1).toJson()} ${hold.beatSec} $sub $short'
      '${like.own == null ? '' : ' ${like.own}'}';
}

/// What the melody keys play: notes as the editor adds them (a lead, which
/// holds as long as its key).
class KeyMelody {
  final RemixSound sound;

  /// The song's tuning (see [remixHz]) and how the synths are built (see
  /// [buildRemixTrack]).
  final double cents, beat;
  final bool clean;
  final SynthTone synth;
  final String style;
  final int seed;

  /// Its level in the mix: the song's level the melody is set against, times
  /// the live sound's gain and the melody's own. Null: not known, the keys
  /// play at a level of their own.
  final double? level;
  const KeyMelody({
    this.sound = RemixSound.auto,
    this.cents = 0,
    this.beat = 0.5,
    this.clean = false,
    this.synth = SynthTone.classic,
    this.style = '',
    this.seed = 0,
    this.level,
  });

  /// The notes of [c]'s edit at [t] seconds, with [sound] (null: the one the
  /// melody has there).
  static KeyMelody at(ZaagEditorController c, double t, {RemixSound? sound}) {
    final m = c.edits.melody;
    final o = c.result?.options;
    final own = c.hasMelody;
    final gain = c.ownNoteGain;
    final synth = own || o == null
        ? c.melodySynth
        : ZaagOptions.fromJson(o).synthTone;
    return KeyMelody(
      sound: sound ?? m.blocks[blockAt(c.starts, t)] ?? m.sound ?? c.melodyBase,
      cents: own ? c.melodyCents : c.a.tuningCents + c.a.shiftCents,
      beat: own ? c.melodyBeat : c.a.beatSec,
      clean: c.melodyClean,
      synth: synth,
      style: own
          ? c.melodyStyle
          : synth == SynthTone.classic
          ? ''
          : arrangeStyle('${o?['style'] ?? ''}'),
      seed: own || synth == SynthTone.classic
          ? c.melodySeed
          : takeSeed(c.a, c.result?.take ?? 0),
      level: gain == null || c.melodyRms <= 0
          ? null
          : c.melodyRms *
                gain *
                // (As far up as the song is there.)
                (c.result?.stats.songUpAt(t) ?? 1) *
                math.pow(10, m.db / 20),
    );
  }

  String get _key =>
      '${sound.name} $cents $beat $clean ${synth.name} $style $seed';
}

/// Runs [work] away from the app's own thread (Isolate.run, unless a test
/// has its own).
typedef KeyBankRunner =
    Future<KeySound?> Function(FutureOr<KeySound?> Function() work);

/// A key's sound as it was made: what a held key plays, and for a kick what
/// a tap goes over into (48 kHz stereo); their peak.
class KeySound {
  final Float32List pcm;
  final Float32List? tap;
  final double peak;
  const KeySound(this.pcm, this.tap, this.peak);
}

class _Loaded {
  final int id;
  final int? tapId;
  final double peak;
  final String key; // of the request it was made for
  const _Loaded(this.id, this.tapId, this.peak, this.key);
}

/// The sounds of one kind of keys.
class _Set {
  final sounds = <int, _Loaded>{};
  String key = ''; // of the request they are for ('': none)
  int gen = 0; // bumped by every request: older ones stop
  List<int> keys = const [];
  bool busy = false;
  bool failed = false; // some could not be made: tried when asked again
  String? problem; // why
  Future<void>? work; // the request that is being made

  bool ready(int k) => key.isNotEmpty && sounds[k]?.key == key;
}

class ZaagKeyBank extends ChangeNotifier {
  /// The bank of [notes]. [decode]: gives a recorded kick's sound (tests);
  /// [workers]: how many sounds are made at a time.
  ZaagKeyBank(
    this.notes,
    this.service, {
    KickDecoder? decode,
    KeyBankRunner? run,
    int? workers,
  }) : _decode = decode,
       _run = run ?? _isolate,
       workers = workers ?? (Platform.numberOfProcessors ~/ 2).clamp(1, 4);

  final ZaagNotes notes;
  final ZaagService service;
  final KickDecoder? _decode;
  final KeyBankRunner _run;
  final int workers;

  /// The most melody keys at a time (about 90 MB of sound).
  static const maxKeys = 49;

  /// How long a melody note takes to end when its key comes up, ms: its room
  /// goes with it, so it is not cut as short as a kick.
  static const noteFade = 100;

  // Ids are the engine's, and it is one for the whole app.
  static int _nextId = 1;

  final _kicks = _Set(), _melody = _Set();
  final _raw = <String, Float32List>{}; // decoded kicks of [_rawOf]
  ZaagResult? _rawOf;
  double _tapSec = 0.22;
  double _kickLevel = 1; // the kick's own, and its part's
  int _song = 0; // the pitch class of [kSongNote]
  double? _level;
  bool _disposed = false;
  int _running = 0; // sounds being made, for requests of before too
  final _waiting = <Completer<void>>[];

  /// The kicks' level in the live mix (ZaagLiveMix.gain); null: not known,
  /// they play at a level of their own. Counts from the next press on.
  double? kickGain;

  /// Why some keys have no sound, or null.
  String? get problem => _kicks.problem ?? _melody.problem;

  _Set _of(TakeKind kind) => kind == TakeKind.kicks ? _kicks : _melody;

  /// The key of [_Set.sounds] for the MIDI key [midi]: kicks repeat every
  /// octave (their notes fold into one).
  int _slot(TakeKind kind, int midi) => kind == TakeKind.melody
      ? midi
      : midi == kSongNote
      ? _song
      : midi % 12;

  /// The key [midi] has the sound that was asked for last.
  bool ready(int midi, [TakeKind kind = TakeKind.kicks]) {
    final s = _of(kind);
    return s.ready(_slot(kind, midi));
  }

  /// The sound key [midi] plays now, as the engine knows it: one from before
  /// until its new one is [ready]; null: none.
  int? idFor(int midi, [TakeKind kind = TakeKind.kicks]) =>
      _of(kind).sounds[_slot(kind, midi)]?.id;

  /// How much of what was asked for is there, 0..1.
  double progress([TakeKind kind = TakeKind.kicks]) {
    final s = _of(kind);
    if (s.keys.isEmpty) return 0;
    return s.keys.where(s.ready).length / s.keys.length;
  }

  /// Sounds are being made.
  bool busy([TakeKind kind = TakeKind.kicks]) => _of(kind).busy;

  /// Makes the twelve kicks of [sound] in the edit [r] with the analysis
  /// [a] ready: the notes of the song's key first. Done when they all are,
  /// or when a newer request came. The same request again costs nothing.
  Future<void> prepareKicks(ZaagResult r, Analysis a, KeyKicks sound) {
    if (_disposed) return Future.value();
    _tapSec = math.max(0.5 * a.beatSec, 0.22); // (see [heldLong])
    _kickLevel = sound.like.gain * math.pow(10, sound.db / 20);
    _song = (a.key.root + sound.like.step) % 12;
    final names = _names(r);
    // The recorded kicks these play.
    final longs = [
      for (final (i, n) in r.bankNames.indexed)
        if (ZaagKick(n, n, null).kind == KickKind.long) i,
    ];
    final recorded = {
      if (names.isNotEmpty && sound.like.own == null)
        for (final bank in [
          sound.like.bank,
          if (longs.isNotEmpty) longs[sound.like.bank % longs.length],
        ])
          if (names[bank % names.length] case final n
              when SynthBank.named(n) == null)
            n: service.kicks.where((k) => k.name == n).firstOrNull,
    };
    // (A kick of no known note plays the bar's note as it is, the others
    // from there: only then the bar's note is in the sound.)
    final home = recorded.values.any((k) => k?.keyPc == null)
        ? sound.like.step
        : 0;
    final key =
        '${sound._key} $home ${a.key} ${r.songSemitones} ${r.kickCents} '
        '${r.kickRatio} ${names.join('/')} ${jsonEncode(r.options)}';
    final s = _kicks;
    if (s.key == key && !s.failed) return s.work ?? Future.value();
    final gen = _begin(s, key, [for (var pc = 0; pc < 12; pc++) pc]);
    return s.work = _makeKicks(gen, r, a, sound, recorded);
  }

  Future<void> _makeKicks(
    int gen,
    ZaagResult r,
    Analysis a,
    KeyKicks sound,
    Map<String, ZaagKick?> recorded,
  ) async {
    final s = _kicks;
    if (!identical(_rawOf, r)) {
      _raw.clear();
      _rawOf = r;
    }
    // They are decoded here, once for all keys.
    final kicks = <ZaagKick>[];
    final raw = <String, Float32List>{};
    for (final MapEntry(key: name, value: kick) in recorded.entries) {
      if (kick != null && !_raw.containsKey(name)) {
        Float32List? pcm;
        try {
          pcm =
              await (_decode?.call(kick) ??
                  decodeFile(
                    service.ffmpegPath,
                    kick.path,
                    sr: ZaagHitPreview.sr,
                    channels: 2,
                  ));
        } catch (_) {
          pcm = null;
        }
        if (_stale(s, gen)) return;
        if (pcm != null) _raw[name] = pcm; // (else: tried again next time)
      }
      final pcm = _raw[name];
      if (kick == null || pcm == null) continue;
      kicks.add(kick);
      raw[name] = pcm;
    }
    final slim = _slim(r);
    final scale = scaleOf(a.key.root, a.key.minor);
    // From the song's note outwards, the notes of its key before the others.
    int far(int pc) =>
        foldStep(pc - _song).abs() + (scale.contains(pc) ? 0 : 12);
    await _make(
      s,
      gen,
      [
        for (final pc in s.keys)
          if (!s.ready(pc)) pc,
      ]..sort((x, y) => far(x).compareTo(far(y))),
      (pc) => _KickJob(slim, a, sound, pc, kicks, raw).make,
      'This kick\'s sound is not in the kick library any more.',
    );
  }

  /// Makes the melody notes of the MIDI keys [lo] to [hi] (at most
  /// [maxKeys] of them) ready, the middle ones first, as [prepareKicks].
  Future<void> prepareMelody(KeyMelody sound, {int lo = 60, int hi = 84}) {
    if (_disposed) return Future.value();
    _level = sound.level;
    final a = lo.clamp(24, 108),
        b = hi.clamp(a, math.min(108, a + maxKeys - 1).toInt());
    final s = _melody;
    final keys = [for (var m = a; m <= b; m++) m];
    // (The same sound on other keys: the ones it has stay.)
    if (s.key == sound._key && !s.failed && keys.every(s.keys.contains)) {
      return s.work ?? Future.value();
    }
    final gen = _begin(s, sound._key, keys);
    final mid = (a + b) / 2;
    return s.work = _make(
      s,
      gen,
      [
        for (final m in keys)
          if (!s.ready(m)) m,
      ]..sort((x, y) => (x - mid).abs().compareTo((y - mid).abs())),
      (m) => _NoteJob(sound, m).make,
      'This sound could not be made.',
    );
  }

  /// Key [midi] goes down. Answers as [ZaagNotes.noteOn] does; a key with no
  /// sound yet is silent, but still answers.
  Future<double?> press(int midi, [TakeKind kind = TakeKind.kicks]) {
    final x = _of(kind).sounds[_slot(kind, midi)];
    if (x == null) return notes.noteOff(_silent);
    if (kind == TakeKind.melody) {
      final level = _level;
      return notes.noteOn(
        midi + _melodyKeys,
        x.id,
        gain: level == null
            ? 0.5 / x.peak
            : math.min(level / _noteRms, 0.95 / x.peak),
      );
    }
    // (Never over full scale, as when the editor plays a kick.)
    final g = kickGain;
    return notes.noteOn(
      midi,
      x.id,
      gain: g == null
          ? math.min(_kickLevel, 0.8 / x.peak)
          : math.min(_kickLevel * g, 0.95 / x.peak),
      tapId: x.tapId,
      tapMs: (1000 * _tapSec).round(),
      solo: true,
    );
  }

  /// Key [midi] comes up.
  Future<double?> release(int midi, [TakeKind kind = TakeKind.kicks]) =>
      kind == TakeKind.melody
      ? notes.noteOff(midi + _melodyKeys, fadeMs: noteFade)
      : notes.noteOff(midi);

  // The engine's keys: both kinds may be down at once.
  static const _melodyKeys = 1000, _silent = -1000;

  int _begin(_Set s, String key, List<int> keys) {
    s
      ..key = key
      ..keys = keys
      ..busy = true
      ..failed = false
      ..problem = null;
    // (Keys that are not asked for any more.)
    for (final k in [...s.sounds.keys]) {
      if (!keys.contains(k)) _drop(s.sounds.remove(k)!);
    }
    final gen = ++s.gen;
    notifyListeners();
    return gen;
  }

  bool _stale(_Set s, int gen) => _disposed || gen != s.gen;

  void _drop(_Loaded x) {
    notes.unload(x.id);
    if (x.tapId case final t?) notes.unload(t);
  }

  Future<void> _make(
    _Set s,
    int gen,
    List<int> order,
    FutureOr<KeySound?> Function() Function(int key) job,
    String missing,
  ) async {
    var next = 0;
    Future<void> work() async {
      while (next < order.length && !_stale(s, gen)) {
        // (What an older request still makes can't be stopped: it is waited
        // for, or many requests in a row would all work at once.)
        while (_running >= workers) {
          final free = Completer<void>();
          _waiting.add(free);
          await free.future;
        }
        if (_stale(s, gen) || next >= order.length) {
          _next();
          return;
        }
        final k = order[next++];
        KeySound? made;
        _running++;
        try {
          made = await _run(job(k));
        } catch (_) {
          made = null;
        }
        _running--;
        _next();
        if (_stale(s, gen)) return;
        if (made == null) {
          s
            ..problem = missing
            ..failed = true;
          notifyListeners();
          continue;
        }
        final x = _Loaded(
          _nextId++,
          made.tap == null ? null : _nextId++,
          made.peak,
          s.key,
        );
        await notes.load(x.id, made.pcm);
        if (made.tap case final t?) await notes.load(x.tapId!, t);
        if (_stale(s, gen)) {
          _drop(x);
          return;
        }
        final was = s.sounds[k];
        s.sounds[k] = x;
        if (was != null) _drop(was);
        notifyListeners();
      }
    }

    await Future.wait([for (var i = 0; i < workers; i++) work()]);
    if (_stale(s, gen)) return;
    s.busy = false;
    notifyListeners();
  }

  // One that waits goes on; it calls the next when it has nothing to do.
  void _next() {
    if (_running < workers && _waiting.isNotEmpty) {
      _waiting.removeAt(0).complete();
    }
  }

  /// Forgets everything (another song): nothing is ready.
  void clear() {
    for (final s in [_kicks, _melody]) {
      s
        ..gen += 1
        ..key = ''
        ..keys = const []
        ..busy = false
        ..problem = null
        ..work = null;
      s.sounds.values.forEach(_drop);
      s.sounds.clear();
    }
    _raw.clear();
    _rawOf = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    clear();
    super.dispose();
  }

  static List<String> _names(ZaagResult r) =>
      r.bankNames.isNotEmpty ? r.bankNames : r.kickName.split(' / ');

  static Future<KeySound?> _isolate(FutureOr<KeySound?> Function() work) =>
      Isolate.run(work, debugName: 'zaag key');
}

/// What of [r] a kick's sound depends on (see ZaagHitPreview): a result
/// holds a whole song's analysis and chops, too much to send for every key.
ZaagResult _slim(ZaagResult r) => ZaagResult(
  output: '',
  songBpm: r.songBpm,
  kickBpm: r.kickBpm,
  speed: r.speed,
  songSemitones: r.songSemitones,
  kicksPerBeat: r.kicksPerBeat,
  key: r.key,
  kickName: r.kickName,
  kickSemitones: r.kickSemitones,
  sections: 0,
  drops: 0,
  seconds: 0,
  stats: const RenderStats(0, 0, 0, 0, 0),
  options: r.options,
  bankNames: r.bankNames,
  perBar: r.perBar,
  kickCents: r.kickCents,
);

/// The RMS of the song the notes are made against; a press sets the level.
const _noteRms = 0.1;

// The jobs hold only plain values: they are sent to an isolate, with
// everything they refer to.

class _KickJob {
  final ZaagResult r;
  final Analysis a;
  final KeyKicks sound;
  final int pc;
  final List<ZaagKick> kicks;
  final Map<String, Float32List> raw;

  /// The kicks of the user's it may play: the isolate knows none of them yet.
  final DesignUse? own;
  _KickJob(this.r, this.a, this.sound, this.pc, this.kicks, this.raw)
    : own = DesignRegistry.copies([...r.bankNames, ?sound.like.own]);

  bool get _keeps {
    final names = ZaagKeyBank._names(r);
    if (names.isEmpty && sound.like.own == null) return false;
    final b = SynthBank.named(
      sound.like.own ?? names[sound.like.bank % names.length],
    );
    return b?.flavor?.keepsPitch ?? false;
  }

  Future<KeySound?> make() async {
    DesignRegistry.use(own);
    final like = sound.like;
    // (On the first beat: what the kick's place gives its sound is the same
    // for all keys.)
    final t = a.beats.isEmpty
        ? 0.0
        : a.beats[a.downbeat.clamp(0, a.beats.length - 1)];
    final p = ZaagHitPreview.apart(kicks, (k) async => raw[k.name]!);
    final short = KickHit(
      t,
      1,
      sound.short,
      like.duck,
      bank: like.bank,
      // (As a recorded kick lands: on the bar's note, moved from there.)
      step: like.step,
      // (A kick that keeps its pitch is the same on every key.)
      shift: _keeps ? 0 : _tail(pc) - _tail(a.key.root + like.step),
      lp: like.lp,
      low: true,
      gateFade: math.min(0.03, 0.3 * sound.short),
      stepUp: like.stepUp,
      kickBeat: like.kickBeat,
      own: like.own,
    );
    final beats = math.min(kKeyHoldBeats, kKeyKickSec / a.beatSec);
    final hold = sound.hold.copyWith(beats: beats, beatSec: a.beatSec);
    Future<Float32List?> play(KickHit h) => p.layer(
      r,
      a,
      [h],
      h.t,
      h.t + h.maxLen + 0.01,
      subSpans: [if (sound.sub) Section(h.t - 1, h.t + 1)],
    );
    final tap = await play(short);
    final long = await play(
      short.withLen(hold.len, fade: kHoldFade).withHold(hold),
    );
    if (tap == null || long == null) return null;
    final strike = _trimmed(tap);
    final pcm = _trimmed(joinHold(strike, long, ZaagNotes.sr));
    return KeySound(pcm, strike, math.max(_peak(pcm), _peak(strike)));
  }
}

/// Where a kick's note plays, semitones over C1: D1 up to C#2.
int _tail(int note) => (note - 2) % 12 + 2;

class _NoteJob {
  final KeyMelody m;
  final int midi;
  _NoteJob(this.m, this.midi);

  KeySound? make() {
    final len = math.min(kKeyHoldBeats * m.beat, kKeyNoteSec);
    final pcm = buildRemixTrack(
      RemixParts(
        [RemixHit(0, len, RemixKind.lead, midi: midi, sound: m.sound)],
        const [],
        _noteRms,
        m.cents,
      ),
      ((len + 1.0) * ZaagNotes.sr).round(),
      ZaagNotes.sr,
      clean: m.clean,
      beat: m.beat,
      synth: m.synth,
      style: m.style,
      seed: m.seed,
    );
    final peak = _peak(pcm);
    return peak < 1e-6 ? null : KeySound(_trimmed(pcm), null, peak);
  }
}

double _peak(Float32List x) {
  var m = 1e-9;
  for (final v in x) {
    if (v.abs() > m) m = v.abs();
  }
  return m;
}

/// [x] (stereo) without the silence at its end (a copy of its own: a view
/// would send all of it).
Float32List _trimmed(Float32List x) {
  final floor = 3e-4 * _peak(x);
  var n = x.length;
  while (n > 2 && x[n - 1].abs() < floor && x[n - 2].abs() < floor) {
    n -= 2;
  }
  return x.sublist(0, n);
}

/// The sound of a key that is held: [strike]'s start going over into [hold]
/// (both stereo, from the same moment on), faded over 15 ms around
/// [kKeyJoinSec], or sooner for a strike that is soon over. [hold] is moved by
/// up to half a turn of its sub to where the two are in step: they are made
/// apart, and out of step the sub would drop out for a moment.
Float32List joinHold(Float32List strike, Float32List hold, int sr) {
  final sn = strike.length ~/ 2, hn = hold.length ~/ 2;
  final fade = (0.015 * sr).round();
  final at = math.min((kKeyJoinSec * sr).round(), sn ~/ 2);
  if (at < fade || hn < at + 3 * fade) return Float32List.fromList(hold);
  // The subs of both around the join (two poles at 120 Hz, in mono; the same
  // delay in both).
  final most = (0.0125 * sr).round();
  Float64List sub(Float32List x, int n) {
    final out = Float64List(math.min(n, at + 2 * fade + 2 * most));
    final k = 1 - math.exp(-2 * math.pi * 120 / sr);
    var y = 0.0, z = 0.0;
    for (var i = 0; i < out.length; i++) {
      y += k * (0.5 * (x[2 * i] + x[2 * i + 1]) - y);
      z += k * (y - z);
      out[i] = z;
    }
    return out;
  }

  final s = sub(strike, sn), h = sub(hold, hn);
  // (Over a whole turn of the lowest kick: from 10 ms before the fade on.)
  final from = math.max(0, at - fade ~/ 2 - (0.010 * sr).round());
  final to = math.min(s.length, at + fade ~/ 2 + (0.010 * sr).round());
  double match(int lag) {
    var xy = 0.0, xx = 1e-12, yy = 1e-12;
    for (var i = from; i < to; i += 4) {
      final j = i + lag;
      if (j < 0 || j >= h.length) continue;
      xy += s[i] * h[j];
      xx += s[i] * s[i];
      yy += h[j] * h[j];
    }
    return xy / math.sqrt(xx * yy);
  }

  var lag = 0;
  var best = match(0) + 0.02; // (in step already: left where it is)
  for (var d = -most; d <= most; d += 4) {
    final r = match(d);
    if (r > best) {
      best = r;
      lag = d;
    }
  }
  final r = best.clamp(0.0, 1.0);
  final n = hn - lag;
  final out = Float32List(2 * n);
  final f0 = at - fade ~/ 2;
  for (var i = 0; i < n; i++) {
    final x = ((i - f0) / fade).clamp(0.0, 1.0);
    final w = x * x * (3 - 2 * x);
    // (Neither a dip nor a bump, as far as they are alike.)
    final g = w <= 0 || w >= 1
        ? 1.0
        : 1 / math.sqrt(w * w + (1 - w) * (1 - w) + 2 * r * w * (1 - w));
    for (var c = 0; c < 2; c++) {
      final a = w < 1 && i < sn ? strike[2 * i + c] : 0.0;
      final j = i + lag;
      final b = w > 0 && j >= 0 && j < hn ? hold[2 * j + c] : 0.0;
      out[2 * i + c] = g * (a * (1 - w) + b * w);
    }
  }
  return out;
}
