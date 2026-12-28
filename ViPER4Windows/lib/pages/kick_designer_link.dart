// What joins the kick designer to the Zaagify page: the open song goes there,
// and what the user made comes back.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:viper4windows/pages/kick_designer.dart';
import 'package:viper4windows/pages/kick_designer_model.dart';
import 'package:viper4windows/pages/kick_designer_use.dart';
import 'package:viper4windows/services/app_lifecycle.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart' show SongFacts;
import 'package:viper4windows/services/zaag/zaag_design_player.dart';
import 'package:viper4windows/services/zaag/zaag_design_registry.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_song_facts.dart';
import 'package:window_manager/window_manager.dart';

/// What is known of a song that was listened to, at its own speed.
typedef _Listened = ({SongFacts facts, double bpm});

/// Tells the kick designer about the song that is open in [service], and does
/// what "Use in my mix" asks for. One per app, from its start on ([start]).
class KickDesignerLink {
  static final instance = KickDesignerLink(ZaagService.instance);

  final ZaagService service;

  /// Brings the main window with the Zaagify page to the front (tests give
  /// their own).
  final Future<void> Function({required bool front}) toZaagify;

  KickDesignerLink(this.service, {this.toZaagify = _toZaagify});

  /// What waits for a click in the editor: a kick for one kick or for a part
  /// of the edit; null: nothing.
  static final placing = ValueNotifier<KickUse?>(null);

  /// How often something came to the settings from the designer (the big
  /// button of the page glows once for each).
  static final came = ValueNotifier<int>(0);

  bool _on = false;
  void start() {
    if (_on) return;
    _on = true;
    service.addListener(_look);
    KickDesigner.window.addListener(_look);
    KickDesigner.onUse = use;
    KickDesigner.styles = () => service.stylesOfMine;
    _look();
  }

  void stop() {
    if (!_on) return;
    _on = false;
    service.removeListener(_look);
    KickDesigner.window.removeListener(_look);
    KickDesigner.onUse = null;
    KickDesigner.styles = null;
    _run++;
    _known = null;
    KickDesigner.song.value = null;
    KickDesigner.bed.value = null;
    KickDesigner.listening.value = null;
  }

  // ------------------------------------------------------------- the song

  /// The song as it was told last: its edit or its file, its style, what its
  /// tempo goes by, and whether it has to wait to be listened to.
  ({Object? of, String style, String tempo, bool waits})? _known;

  /// What was found out about edits by listening to them, the latest last.
  final _heard = <ZaagResult, SongFacts>{};

  /// The same of songs, each as it is itself: its tempo and note in an edit
  /// come from the settings ([_planned]).
  final _songs = <String, _Listened>{};

  /// The song that is being listened to.
  String? _hearing;
  int _run = 0;

  /// (Told of everything that goes on in the service, also of each step of a
  /// long job: it looks first whether there is anything new for it.)
  void _look() {
    if (!_on) return;
    _useWaiting();
    if (!KickDesigner.window.isOpen) return;
    final r = service.result, picked = service.picked;
    final made =
        r?.analysis != null && (picked == null || picked == service.input);
    final o = service.options, style = DesignRegistry.soundsLike(o.style);
    if (made) _fromEdit(r!);
    // (While an edit of it is made it is still the same song.)
    final path = made ? null : picked ?? (service.busy ? service.input : null);
    final Object? of = made ? r : path;
    final key = path == null ? null : _keyOf(path);
    final now = (
      of: of,
      style: style,
      tempo: path == null
          ? ''
          : '$key ${o.targetBpm} ${o.minBpm} ${o.maxBpm} ${o.feel.name} '
                '${o.ratio.name} ${o.pitchWithSpeed}',
      waits: service.busy && key != null && !_songs.containsKey(key),
    );
    if (_known == now) return;
    final same = _known?.of == of && made;
    _known = now;
    if (same && KickDesigner.song.value != null) {
      final s = KickDesigner.song.value!;
      KickDesigner.song.value = DesignerSong(
        id: s.id,
        facts: s.facts,
        style: style,
        hasEdit: s.hasEdit,
      );
      return;
    }
    final run = ++_run;
    KickDesigner.listening.value = null;
    if (made) {
      _edit(r!, style, run);
    } else {
      KickDesigner.bed.value = null;
      final known = _songs[key];
      if (known != null) {
        return _tell(path!, path, _planned(known, o), hasEdit: false);
      }
      KickDesigner.song.value = null;
      if (path != null && !now.waits) unawaited(_file(path, key!));
    }
  }

  /// (The tempo that was typed for a song is part of what is known of it.)
  String _keyOf(String path) => '${service.bpmHints[path] ?? ''}|$path';

  /// What the edit [r] says about its song, for when the next one is made.
  void _fromEdit(ZaagResult r) {
    final path = r.input;
    if (path.isEmpty || r.analysis == null) return;
    final key = _keyOf(path);
    if (_songs.containsKey(key) || r.songBpm <= 0) return;
    // (Made before another tempo was typed for it.)
    final typed = service.bpmHints[path];
    if (typed != null && (r.songBpm / typed - 1).abs() > .02) return;
    final f =
        _heard[r] ??
        _noted(
          songFacts(Analysis.fromJson(r.analysis!), r.kickRatio),
          r.songSemitones,
          r.kickCents,
        );
    _keep(_songs, key, (facts: _moved(f, -r.songSemitones), bpm: r.songBpm));
  }

  static void _keep<K, V>(Map<K, V> all, K key, V value) {
    all.remove(key);
    all[key] = value;
    if (all.length > 12) all.remove(all.keys.first);
  }

  /// [song] as an edit with the settings [o] has it.
  static SongFacts _planned(_Listened song, ZaagOptions o) {
    final p = tempoPlanFor(song.bpm, o);
    return _moved(song.facts, p.semitones, kickBpm: p.kickBpm(song.bpm));
  }

  static SongFacts _moved(SongFacts f, double semitones, {double? kickBpm}) =>
      SongFacts(
        kickBpm: kickBpm ?? f.kickBpm,
        homeHz: f.homeHz * math.pow(2, semitones / 12).toDouble(),
        energy: f.energy,
        vocals: f.vocals,
        bassClarity: f.bassClarity,
        brightness: f.brightness,
        minor: f.minor,
      );

  void _tell(Object of, String id, SongFacts f, {required bool hasEdit}) {
    KickDesigner.listening.value = null;
    KickDesigner.song.value = DesignerSong(
      id: id,
      facts: f,
      style: _known!.style,
      hasEdit: hasEdit,
    );
  }

  /// The song of the edit [r]: its tempo and note at once, what it is like a
  /// moment later.
  void _edit(ZaagResult r, String style, int run) {
    final bed = r.bed, ffmpeg = service.ffmpegPath;
    final analysis = r.analysis!, ratio = r.kickRatio;
    final shift = r.songSemitones, cents = r.kickCents;
    final there = bed != null && File(bed).existsSync();
    _tell(
      r,
      r.output,
      _heard[r] ??
          _noted(songFacts(Analysis.fromJson(analysis), ratio), shift, cents),
      hasEdit: true,
    );
    KickDesigner.bed.value = there ? () => SongBed.of(r, ffmpeg) : null;
    if (!there || _heard.containsKey(r)) return;
    unawaited(
      _listen(_editJob(ffmpeg, bed, analysis, ratio, shift, cents)).then((f) {
        if (f == null) return; // (What is known of it already has to do.)
        _keep(_heard, r, f);
        _songs.remove(_keyOf(r.input));
        _fromEdit(r);
        if (run == _run && _on) _tell(r, r.output, f, hasEdit: true);
      }),
    );
  }

  /// The song in the file [path], which there is no edit of yet.
  Future<void> _file(String path, String key) async {
    KickDesigner.listening.value = 'Listening to your song...';
    // (Another style meanwhile: what is heard is the same.)
    if (_hearing == key) return;
    _hearing = key;
    final heard = await _listen(
      _songJob(
        service.ffmpegPath,
        path,
        service.options.toJson(),
        service.bpmHints[path],
      ),
    );
    if (_hearing == key) _hearing = null;
    if (heard != null) _keep(_songs, key, heard);
    if (!_on || _known?.of != path || _keyOf(path) != key) return;
    KickDesigner.listening.value = null;
    if (heard == null) return;
    _known = null;
    _look();
  }

  Future<T?> _listen<T extends Object>(Future<T> Function() job) async {
    try {
      return await Isolate.run(job, debugName: 'kick designer listens');
    } catch (_) {
      return null;
    }
  }

  /// [f] of a song that was moved by [shift] semitones, with kicks [cents] off
  /// its note. (The analysis has the whole semitones already.)
  static SongFacts _noted(SongFacts f, double shift, double cents) => SongFacts(
    kickBpm: f.kickBpm,
    homeHz:
        f.homeHz *
        math.pow(2, (shift - shift.round() + cents / 100) / 12).toDouble(),
    energy: f.energy,
    vocals: f.vocals,
    bassClarity: f.bassClarity,
    brightness: f.brightness,
    minor: f.minor,
  );

  // (Each made in a function of its own, so that it holds nothing that can't
  // be sent to the other isolate.)

  static Future<SongFacts> Function() _editJob(
    String ffmpeg,
    String bed,
    Map<String, dynamic> analysis,
    double ratio,
    double shift,
    double cents,
  ) => () async {
    final x = await decodeFile(ffmpeg, bed, sr: zaagSampleRate, channels: 2);
    final a = Analysis.fromJson(analysis);
    return _noted(songFactsOf(x, zaagSampleRate, a, ratio), shift, cents);
  };

  static Future<_Listened> Function() _songJob(
    String ffmpeg,
    String path,
    Map<String, dynamic> options,
    double? bpmHint,
  ) => () async {
    final o = ZaagOptions.fromJson(options);
    final mono = await decodeFile(ffmpeg, path, sr: 22050, channels: 1);
    final a = analyzeFor(o, mono, 22050, bpmHint: bpmHint);
    final x = await decodeFile(ffmpeg, path, sr: zaagSampleRate, channels: 2);
    final f = songFactsOf(x, zaagSampleRate, a, 1);
    return (facts: _moved(f, a.tuningCents / 100), bpm: a.bpm);
  };

  // --------------------------------------------------------- use in my mix

  KickUse? _waits;

  /// Puts what the user made into the settings, or lets them pick its place in
  /// the editor.
  void use(KickUse u) {
    DesignRegistry.use(u.use);
    if (u.way.inEditor) {
      service.editorCollapsed = false;
      placing.value = u;
      unawaited(toZaagify(front: true));
      return;
    }
    placing.value = null;
    // (While an edit is made its settings stay as they are.)
    _waits = u;
    _useWaiting();
    unawaited(toZaagify(front: false));
  }

  void _useWaiting() {
    final u = _waits;
    if (u == null || service.busy) return;
    _waits = null;
    if (u.way == KickUseWay.join && u.styles.isNotEmpty) {
      // The styles it takes turns with: the first one leads.
      final first = presetNamed(u.styles.first);
      if (service.kickUsed != null) service.stopKick();
      if (first != null && service.options.style != first.name) {
        service.applyPreset(first);
      }
      service.setMixOn(false);
      for (final s in u.styles.skip(1)) {
        service.toggleMix(s);
      }
    }
    service.useKick(u.use);
    came.value++;
  }

  static Future<void> _toZaagify({required bool front}) async {
    openPageHook?.call(PageIndex.zaagify);
    if (!front || KickDesigner.window.inPanel) {
      if (front) KickDesigner.window.close();
      return;
    }
    try {
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.focus();
    } catch (_) {} // (It is there all the same, only not in front.)
  }
}
