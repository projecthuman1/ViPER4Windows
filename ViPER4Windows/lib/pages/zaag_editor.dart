// The Zaagify editor, shown under a finished edit or in a window of its own.
// This file has its state, the sound, the keys and the timeline: the parts,
// the tracks and the playhead, where a click picks a part, a kick or a note.
// Around it are the Simple view (zaag_editor_simple.dart), the Studio
// (zaag_editor_studio.dart) and what each track can change
// (zaag_editor_panels.dart). "Save song" renders the edit for real; until
// then most changes are heard live.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_beat_doctor.dart';
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_edits.dart';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_editor_strikes.dart';
import 'package:viper4windows/services/zaag/zaag_even_song.dart';
import 'package:viper4windows/services/zaag/zaag_flavor.dart';
import 'package:viper4windows/services/zaag/zaag_high.dart';
import 'package:viper4windows/services/zaag/zaag_hit_preview.dart';
import 'package:viper4windows/services/zaag/zaag_kick_regen.dart';
import 'package:viper4windows/services/zaag/zaag_live_mix.dart';
import 'package:viper4windows/services/zaag/zaag_long_kick.dart';
import 'package:viper4windows/services/zaag/zaag_melody.dart';
import 'package:viper4windows/services/zaag/zaag_player.dart';
import 'package:viper4windows/services/zaag/zaag_remix.dart';
import 'package:viper4windows/services/zaag/zaag_remix_notes.dart';
import 'package:viper4windows/pages/kick_designer.dart';
import 'package:viper4windows/pages/kick_designer_link.dart';
import 'package:viper4windows/pages/kick_designer_use.dart';
import 'package:viper4windows/pages/kick_designer_shape.dart'
    show beatsText, kickColor;
import 'package:viper4windows/pages/kick_designer_side.dart' show KickThumb;
import 'package:viper4windows/pages/zaag_editor_mine.dart';
import 'package:viper4windows/pages/zaag_editor_widgets.dart';
import 'package:viper4windows/pages/zaag_melody_lane.dart';
import 'package:viper4windows/pages/zaag_note_roll.dart';
import 'package:viper4windows/pages/zaag_icons.dart';
import 'package:viper4windows/pages/zaag_page.dart' show styleIcon;
import 'package:viper4windows/pages/zaag_piano.dart';
import 'package:viper4windows/pages/zaag_studio_widgets.dart';
import 'package:viper4windows/services/soundboard/sound_files.dart'
    show soundExtensions;
import 'package:viper4windows/services/zaag/zaag_piano.dart';
import 'package:viper4windows/services/zaag/zaag_piano_sound.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_library.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart'
    show SfxException;
import 'package:viper4windows/services/zaag/zaag_song_room.dart'
    show heardKickDb;
import 'package:viper4windows/services/zaag/zaag_studio.dart';
import 'package:viper4windows/services/zaag/zaag_studio_files.dart';
import 'package:viper4windows/services/zaag/zaag_studio_fx.dart';
import 'package:viper4windows/services/zaag/zaag_track_mix.dart';
import 'package:viper4windows/services/zaag/zaag_voice.dart';
import 'package:viper4windows/services/zaag/zaag_voice_stem.dart'
    show livePlainFor;
import 'package:viper4windows/theme/app_colors.dart';
import 'package:viper4windows/widgets/ui_kit.dart';

part 'zaag_editor_fx.dart';
part 'zaag_editor_lay.dart';
part 'zaag_editor_panels.dart';
part 'zaag_editor_simple.dart';
part 'zaag_editor_studio.dart';

const _dropColor = AppColors.accent;
const _breakColor = Color(0xFF3A4A6B);
const _buildColor = Color(0xFFFFB74D);
const _stopColor = Color(0xFFFF5252);
const _kickColor = Color(0xFF00E676);
const _waveColor = Color(0xFF5C6B8A);
const _flashColor = Color(0xFFFFC107);
const _genColor = Color(0xFF64FFDA); // kicks Regenerate made
const _ringAlpha = 0.55; // a long kick after its hit
const _clear = Color(0x00000000);
const _keepColor = Color(0xFF69F0AE);
const _badColor = Color(0xFFFF5252);

String _time(double s) {
  final t = s.isFinite ? s.clamp(0, 359999).round() : 0;
  return '${t ~/ 60}:${(t % 60).toString().padLeft(2, '0')}';
}

String _st(int v) => v == 0 ? '0 st' : '${v > 0 ? '+' : ''}$v st';

/// A keyboard shortcut of the editor: the help table and the tooltips are
/// both made from these, so they always agree.
class _Key {
  final String keys, what;
  const _Key(this.keys, this.what);

  /// [text] with the shortcut, for a tooltip.
  String tip(String text) => '$text ($keys)';
}

abstract final class _Keys {
  static const play = _Key('Space', 'Play or pause');
  static const parts = _Key('← / →', 'Previous / next part');
  static const extend = _Key(
    'Shift+← / →',
    'Selection one block shorter / longer; no kick selected',
  );
  static const all = _Key('Ctrl+A', 'Select every block');
  static const whole = _Key('Esc', 'Back to the whole song');
  static const ends = _Key('Home / End', 'Playhead to the start / end');
  static const kicks = _Key('K', 'Kicks here (a drop); no kick selected');
  static const breaks = _Key('N', 'No kicks here (a break)');
  static const pitch = _Key('+ / −', 'Kick pitch a semitone up / down');
  static const stop = _Key('S', 'Stop at the end: auto, none, kicks, silence');
  static const resize = _Key('[ / ]', 'Part 8 bars shorter / longer');
  static const idea = _Key('R', 'New idea for this part');
  static const loop = _Key('L', 'Loop the part');
  static const ab = _Key('B', 'The new render or the one before');
  static const zoomPart = _Key('Z', 'Zoom to the part');
  static const fit = _Key('0', 'Fit the whole song');
  static const zoom = _Key('Ctrl+wheel', 'Zoom in / out');
  static const copy = _Key(
    'Ctrl+C / Ctrl+V',
    'Copy / paste pitch, stops, sound',
  );
  static const auto = _Key(
    'Delete',
    'Let the app decide about the part; no kick selected',
  );
  static const kickClick = _Key('Click a kick', 'Select it and hear it');
  static const kickMore = _Key(
    'Ctrl+click / Shift+click',
    'Add a kick to the selection / select a run of kicks',
  );
  static const kickBox = _Key(
    'Drag in the kicks row',
    'Select every kick in the box',
  );
  static const keep = _Key('K', 'Selected kicks: keep (green check)');
  static const bad = _Key(
    'X',
    'Selected kicks: bad, new kicks replace them (red X)',
  );
  static const clear = _Key('C', 'Selected kicks: take the mark off');
  static const del = _Key('Delete', 'Selected kicks: delete');
  static const note = _Key('↑ / ↓', 'Selected kicks: a note up / down');
  static const hear = _Key('H', 'Hear the selected kick again');
  static const add = _Key('Double-click', 'Add a kick there (kicks row)');
  static const drag = _Key(
    'Drag a kick',
    'Move it; up / down changes its note (Alt: off the 16th grid)',
  );
  static const stretch = _Key(
    'Drag a kick\'s right end',
    'Make it longer or shorter (a selected kick or a long one)',
  );
  static const longer = _Key(
    '[ / ]',
    'Selected kicks: a 16th shorter / longer (with Ctrl: a beat); also '
        'Shift+← / →, Alt+mouse wheel, Shift+drag on the kick, or drag '
        'the white handle at its end',
  );
  static const regen = _Key(
    'G / Shift+G',
    'New kicks here / in the whole song',
  );
  static const help = _Key('?', 'These shortcuts');
  static const undo = _Key('Ctrl+Z', 'Undo');
  static const redo = _Key('Ctrl+Y', 'Redo');
  static const complete = _Key('Ctrl+Enter', 'Magic: finish the rest');
  static const remake = _Key('Ctrl+S / Ctrl+R', 'Save song');
  static const piano = _Key(
    'P',
    'Open / close the keyboard. While it is open, the letters play notes',
  );
  static const record = _Key('M', 'Keyboard open: record / stop');

  static const list = [
    play,
    parts,
    extend,
    all,
    whole,
    ends,
    kicks,
    breaks,
    pitch,
    stop,
    resize,
    idea,
    loop,
    ab,
    zoomPart,
    fit,
    zoom,
    copy,
    auto,
    kickClick,
    kickMore,
    kickBox,
    keep,
    bad,
    clear,
    del,
    note,
    hear,
    add,
    drag,
    stretch,
    longer,
    regen,
    undo,
    redo,
    complete,
    remake,
    piano,
    record,
    help,
  ];
}

String _bpm(double v) =>
    v.toStringAsFixed((v - v.roundToDouble()).abs() < 0.05 ? 0 : 1);

const _stylePalette = [
  Color(0xFF4FC3F7),
  Color(0xFFBA68C8),
  Color(0xFFFF8A65),
  Color(0xFFAED581),
  Color(0xFFFFD54F),
  Color(0xFF4DB6AC),
  Color(0xFFF06292),
  Color(0xFF9FA8DA),
];

/// A colour per style name, the same on every run (not [String.hashCode],
/// which may change between runs). A kick of the user's has its own.
Color styleColor(String name) {
  if (refOfStyle(name) != null) return ownColor(name);
  var h = 0;
  for (final u in name.codeUnits) {
    h = (h * 31 + u) & 0x7fffffff;
  }
  return _stylePalette[h % _stylePalette.length];
}

/// Lanes of the timeline (y in px).
abstract final class TimelineLanes {
  static const rulerBottom = 18.0;
  static const partsTop = 20.0, partsBottom = 64.0;
  static const vocalsTop = 68.0, vocalsBottom = 110.0;
  static const waveTop = 114.0, waveBottom = 158.0;
  static const melodyTop = 162.0, melodyBottom = melodyTop + MelodyLane.height;
  static const chordsTop = melodyBottom + 4, chordsBottom = chordsTop + 14;
  static const kicksTop = chordsBottom + 2, kicksBottom = kicksTop + 90;
  static const extraTop = kicksBottom + 4, extraBottom = extraTop + 28;
  static const beatTop = extraBottom + 4, beatBottom = beatTop + 28;
  static const soundsTop = beatBottom + 4, soundsBottom = soundsTop + 38;
  static const effectsTop = soundsBottom + 4, effectsBottom = effectsTop + 38;
  static const height = effectsBottom;

  /// The top and bottom of a track.
  static (double, double) of(StudioTrack t) => switch (t) {
    StudioTrack.parts => (partsTop, partsBottom),
    StudioTrack.vocals => (vocalsTop, vocalsBottom),
    StudioTrack.song => (waveTop, waveBottom),
    StudioTrack.melody => (melodyTop, melodyBottom),
    StudioTrack.kicks => (chordsTop, kicksBottom),
    StudioTrack.extra => (extraTop, extraBottom),
    StudioTrack.beat => (beatTop, beatBottom),
    StudioTrack.sounds => (soundsTop, soundsBottom),
    StudioTrack.effects => (effectsTop, effectsBottom),
  };

  /// Pixels per semitone in the kicks row.
  static const semiPx = 3.0;

  /// Where the song's root note sits in the kicks row.
  static const kickRoot = kicksTop + 57;

  /// The y of a kick [note] semitones from the song's root (kept inside
  /// the row).
  static double kickY(int note) =>
      (kickRoot - note * semiPx).clamp(kicksTop + 6, kicksBottom - 6);
}

enum TimelineLane {
  ruler,
  parts,
  vocals,
  wave,
  melody,
  chords,
  kicks,
  extra,
  beat,
  sounds,
  effects,
  none,
}

/// Converts between time, x and blocks on the timeline.
class TimelineGeometry {
  final double pxPerSec;
  final List<double> starts;
  final double duration;
  const TimelineGeometry(this.pxPerSec, this.starts, this.duration);

  double timeToX(double t) => t * pxPerSec;
  double xToTime(double x) => (x / pxPerSec).clamp(0, duration).toDouble();
  int blockAtX(double x) => blockAt(starts, xToTime(x));
  double blockEnd(int i) => i + 1 < starts.length ? starts[i + 1] : duration;
  Rect blockRect(int i, double top, double bottom) =>
      Rect.fromLTRB(timeToX(starts[i]), top, timeToX(blockEnd(i)), bottom);

  static TimelineLane laneAt(double y) {
    if (y < TimelineLanes.rulerBottom + 1) return TimelineLane.ruler;
    if (y < TimelineLanes.partsBottom + 1) return TimelineLane.parts;
    if (y < TimelineLanes.vocalsBottom + 2) return TimelineLane.vocals;
    if (y < TimelineLanes.waveBottom + 2) return TimelineLane.wave;
    if (y < TimelineLanes.melodyBottom + 2) return TimelineLane.melody;
    if (y < TimelineLanes.chordsBottom + 1) return TimelineLane.chords;
    if (y <= TimelineLanes.kicksBottom + 1) return TimelineLane.kicks;
    if (y <= TimelineLanes.extraBottom + 2) return TimelineLane.extra;
    if (y <= TimelineLanes.beatBottom + 2) return TimelineLane.beat;
    if (y <= TimelineLanes.soundsBottom + 2) return TimelineLane.sounds;
    if (y <= TimelineLanes.height) return TimelineLane.effects;
    return TimelineLane.none;
  }
}

class ZaagEditor extends StatefulWidget {
  const ZaagEditor({
    super.key,
    required this.service,
    this.player,
    this.preview,
    this.pianoSound,
    this.window = false,
    this.onWindow,
    this.pickSounds,
  });

  /// Tests: gives the sound files to put in the song.
  final Future<List<String>> Function()? pickSounds;
  final ZaagService service;

  /// It fills a window of its own instead of being a card on the page.
  final bool window;

  /// Moves it to a window of its own, or back; null: it stays here.
  final VoidCallback? onWindow;

  /// For tests; the editor makes its own otherwise.
  final ZaagPlayer? player;

  /// Makes single kicks to hear (tests give their own).
  final ZaagHitPreview? preview;

  /// Plays the keyboard's keys (tests give their own).
  final PianoSound? pianoSound;

  @override
  State<ZaagEditor> createState() => _ZaagEditorState();
}

class _ZaagEditorState extends State<ZaagEditor> with TickerProviderStateMixin {
  late final ZaagEditorController c;
  late final ZaagPlayer player;
  final playhead = ValueNotifier<double>(0);
  final _scroll = ScrollController();
  final _focus = FocusNode(debugLabel: 'zaag editor');
  late final AnimationController _flash;

  // While a kick is held down: the mouse wheel steps through its effects
  // ([_fxHint] is the hint drawn next to it, its wheel blinking).
  late final AnimationController _blink;
  final _fxHint = ValueNotifier<FxHint?>(null);
  Timer? _tick;
  Timer? _statusTimer;
  String? _status;
  int _seenStatus = 0;
  int _seenFlash = 0;
  ZaagResult? _audioFor; // the result the player has decoded
  ZaagResult? _decoded; // the same, kept while a job runs
  ZaagResult? _beforeFor; // the render the player's "Before" is
  Future<bool>? _decoding; // the decode running, of [_decodingFor]
  ZaagResult? _decodingFor;
  int _jobs = 0; // bumped when a job starts: a decode then doesn't play
  double? _partEnd; // "Play this part" stops here
  double zoom = 1;
  double _pxPerSec = 1;
  double _viewW = 1;
  DateTime _userScrolled = DateTime(2000);
  int? _dragAnchor;
  bool _scrubbing = false;
  bool _rulerBars = true; // the ruler counts bars, else time
  bool _edgeHover = false; // the pointer is on a part edge
  final _edgeGhost = ValueNotifier<(int, int)?>(null); // edge, where to
  final _menu = FlyoutController();
  final _help = FlyoutController();
  late final ZaagHitPreview _preview;
  late final PianoSound _pianoSound;
  late final ZaagPiano _piano;
  late final AppLifecycleListener _life;
  bool _wasPlaying = false;
  bool _wasRecording = false;

  // The Studio: the track whose settings are shown, the tool in hand, what
  // notes snap to (beats, 0: nothing), what is open at the bottom, and the
  // track the volume line is of.
  StudioTrack _track = StudioTrack.kicks;
  EditTool _tool = EditTool.pick;
  double _snapTo = ZaagEditorController.sixteenth;
  StudioDock _dockTab = StudioDock.kicks;
  MixTrack _curveOf = MixTrack.kicks;

  // The user's own sounds as they play, by file; what plays the beat and the
  // sounds, and for which edit and files it was made.
  final _ownSounds = <String, Float32List>{};
  StudioBand? _band;
  Object? _bandOf;

  /// Tests: gives the sound files to put in, in place of the file picker.
  Future<List<String>> Function()? get _pickSounds => widget.pickSounds;

  // Where the clip that is dragged was; the track whose knobs show; whether the
  // tracks are being written; the step of the beat that plays.
  (double, double)? _clipFrom;
  // How high the dock was pulled; null: as it fits.
  double? _dockHigh;
  final _rowScroll = ScrollController();
  MixTrack _rackOf = MixTrack.kicks;
  bool _exporting = false;
  final _stepNow = ValueNotifier<int>(-1);
  SimpleTab _tab = SimpleTab.kicks;
  bool _hadKicks = false, _hadNotes = false;

  /// A part that is dragged to another place: its index, and the one it goes
  /// to.
  final _partGhost = ValueNotifier<(int, int)?>(null);

  void _set(VoidCallback f) => setState(f);

  // Kicks: the one the button went down on (and where), a box being drawn
  // from [_boxFrom], and whether the pointer moved enough to be a drag.
  int? _pressTick;
  Offset? _pressAt;
  Offset? _boxFrom;
  bool _boxAdd = false;
  bool _kickDragging = false;
  double? _endGrab; // px from the pressed kick's end: it is resized
  bool _endHover = false; // the pointer is on a kick's right end
  bool _startGrab = false; // the pressed kick's start is dragged
  bool _boxing = false;
  bool _suppressTap = false; // the up of a drag or box is no click
  bool _dragIgnored = false; // the timeline's own drag (scrub, select)
  // (When the mouse was pressed, not when the click was dealt with: a slow
  // moment must not break a double-click.)
  Duration _pressTime = Duration.zero, _lastEmptyTap = Duration.zero;
  Offset? _lastEmptyAt;
  final _kickUi = ValueNotifier<KickOverlay>(const KickOverlay());
  bool _kickHover = false;
  int _hearId = 0; // a newer click's kick replaces an older one's

  // Live sound: changes to the kicks are heard at once, without a render
  // (see zaag_live_mix.dart). [_liveShown] is per bar what the live mix
  // plays now, [_liveBase] what the render plays.
  ZaagLiveMix? _live;
  ZaagResult? _liveFor;
  bool _liveLoading = false;
  bool get _liveOn => z.editorLive;
  String? _liveWhyNot;
  List<String> _liveBase = const [];
  List<String> _liveShown = const [];
  LongPump? _livePump; // the pump the render was made with
  SongVoice? _liveVoice; // the singing in the bed (found when first needed)
  int _liveGen = 0;
  bool _liveBusy = false;
  bool _liveAgain = false; // something changed while a sync runs
  ZaagLiveMix? _liveSplit; // the live mix whose singing is loading, or there
  Completer<void>? _liveSync; // done when the running sync is
  Timer? _liveTimer;

  ZaagService get z => widget.service;

  @override
  void initState() {
    super.initState();
    c = ZaagEditorController(z)..addListener(_changed);
    c.designs.addListener(_mineChanged);
    KickDesignerLink.placing.addListener(_mineChanged);
    _mineNeeded();
    player = widget.player ?? ZaagPlayer();
    player.addListener(_playerChanged);
    player.setVolume(z.editorVolume, apply: false);
    _preview = widget.preview ?? EditorPreview(z);
    _blink = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
    _flash = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _pianoSound = widget.pianoSound ?? BankSound(c, player);
    _piano = ZaagPiano(
      c: c,
      player: player,
      sound: _pianoSound,
      prefs: z.editorPiano,
      ensureAudio: () async {
        if (!await _ensureRender()) return false;
        await _wantLive();
        return mounted;
      },
      onSave: z.save,
      onSay: _tell,
      // (Play lets the user hear what was just recorded.)
      onStopped: (from) => playhead.value = from,
      quietKicks: _quietKicks,
    )..addListener(_pianoChanged);
    // A key's up may never come once the keys go somewhere else.
    _focus.addListener(_focusChanged);
    _life = AppLifecycleListener(onInactive: _piano.letGo);
    if (c.ready) _piano.refresh(0);
    z.beforeJob = _release;
    z.jobStarts = _keepRecording;
    _seenStatus = c.statusId;
    _seenFlash = c.flashId;
  }

  /// A recording that is going on goes into the edit as it is.
  void _keepRecording() => _piano.leave()?.call();

  Future<void> _release() async {
    // A decode still running finishes, but plays nothing (there is no
    // Pause while the job runs).
    _jobs++;
    await _piano.stop();
    _piano.letGo();
    _dropLive();
    await player.stop();
    _audioFor = null;
  }

  @override
  void dispose() {
    if (z.beforeJob == _release) z.beforeJob = null;
    if (z.jobStarts == _keepRecording) z.jobStarts = null;
    _tick?.cancel();
    _statusTimer?.cancel();
    _liveTimer?.cancel();
    _life.dispose();
    _focus.removeListener(_focusChanged);
    c.removeListener(_changed);
    c.designs.removeListener(_mineChanged);
    KickDesignerLink.placing.removeListener(_mineChanged);
    if (_preview case final EditorPreview p) p.close();
    _piano.removeListener(_pianoChanged);
    // (Another page was opened in the middle of a recording: it is kept, once
    // this frame is done.)
    final recorded = _piano.leave();
    _piano.dispose();
    _pianoSound.dispose();
    if (recorded == null) {
      c.dispose();
    } else {
      scheduleMicrotask(() {
        recorded();
        c.dispose();
      });
    }
    player.removeListener(_playerChanged);
    if (widget.player == null) {
      player.dispose();
    } else {
      player.stop();
    }
    _flash.dispose();
    _partGhost.dispose();
    _blink.dispose();
    _fxHint.dispose();
    _menu.dispose();
    _help.dispose();
    _edgeGhost.dispose();
    _kickUi.dispose();
    _scroll.dispose();
    _rowScroll.dispose();
    _stepNow.dispose();
    _focus.dispose();
    playhead.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ZaagEditor old) {
    super.didUpdateWidget(old);
    // (The singing may be split from the song by now.)
    if (_liveReady) _loadSplit();
  }

  void _changed() {
    if (!mounted) return;
    if (c.statusId != _seenStatus) {
      _seenStatus = c.statusId;
      _status = c.status;
      _statusTimer?.cancel();
      _statusTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _status = null);
      });
    }
    if (c.flashId != _seenFlash) {
      _seenFlash = c.flashId;
      if (c.flash.isNotEmpty) _flash.forward(from: 0);
    }
    if (c.ready && playhead.value > c.a.duration) playhead.value = 0;
    _followOrder();
    _queueLive();
    _piano.refresh(playhead.value);
    _mineNeeded();
    _showPicked();
    setState(() {});
  }

  /// What the player's order is of (see [_followOrder]).
  Object? _orderOf;

  /// Parts that were moved are heard in their new places at once.
  void _followOrder() {
    final from = player.unmoved;
    if (!c.ready || from == null) return;
    if (!identical(_decoded, c.result)) return;
    if (!c.orderChanged) {
      if (_orderOf == null) return;
      _orderOf = null;
      player.setOrder(null);
      _wantLive();
      return;
    }
    final of = (from, c.edits.cut);
    if (_orderOf == of) return;
    // (It would be made for the order there was.)
    if (_liveLoading) _dropLive();
    _orderOf = of;
    player.setOrder(c.inShownOrder(from, ZaagPlayer.sr));
  }

  /// Picking a kick or a note shows what can be done with it.
  void _showPicked() {
    final kicks = c.hasKickSelection, notes = c.noteSel.isNotEmpty;
    if (kicks || notes) c.pickStudio(null);
    if (kicks && !_hadKicks) {
      _track = StudioTrack.kicks;
      if (_dockTab == StudioDock.melody) _dockTab = StudioDock.kicks;
    } else if (notes && !_hadNotes) {
      _track = StudioTrack.melody;
      if (_dockTab == StudioDock.kicks) _dockTab = StudioDock.melody;
    }
    _hadKicks = kicks;
    _hadNotes = notes;
  }

  /// The user's saved kicks are read once a kick of theirs plays here (what
  /// became of it under Mine is shown), or they want to pick one.
  void _mineNeeded() {
    if (c.ready && c.hasOwnKicks && !c.designs.isLoaded) c.designs.load();
  }

  void _mineChanged() {
    _placeMiss = null;
    if (mounted) setState(() {});
  }

  /// The row that a kick from the designer waits to be put in; null: none.
  TimelineLane? get _waitingRow => switch (KickDesignerLink.placing.value) {
    final u? when c.canOwnKicks && !z.busy =>
      u.way == KickUseWay.one ? TimelineLane.kicks : TimelineLane.parts,
    _ => null,
  };

  /// Says [s] in the status line for a while.
  void _tell(String s) {
    if (!mounted) return;
    setState(() => _status = s);
    _statusTimer?.cancel();
    _statusTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _status = null);
    });
  }

  // ---------------------------------------------------------- the keyboard

  void _pianoChanged() {
    if (!mounted) return;
    final s = _pianoSound;
    if (s is BankSound && !_piano.prefs.open) s.rest();
    if (_piano.busy && !_wasRecording) {
      _partEnd = null; // (of a part that was played before)
      // The part that is recorded fills the view.
      if (c.selection != null) _zoomToSelection();
    }
    _wasRecording = _piano.busy;
    setState(() {});
  }

  /// Starts a recording, or ends the one that is on. Kicks with no part picked,
  /// where none play (the quiet start of the song): the next drop is recorded.
  void _record() {
    String? said;
    if (!_piano.busy &&
        _piano.prefs.kind == TakeKind.kicks &&
        c.whyNoTakes == null &&
        c.selection == null) {
      final at = c.partAt(_playheadBlock);
      final drops = c.parts.where((p) => p.kicks);
      final to = at == null || at.kicks
          ? null
          : drops.where((p) => p.from >= at.from).firstOrNull ??
                drops.firstOrNull;
      if (to != null) {
        c.selectPartAt(to.from);
        said =
            'Recording ${c.selectionTitle}. For another part, click it in the '
            'top row first.';
      }
    }
    _piano.record(playhead.value);
    if (said != null) _tell(said);
  }

  void _focusChanged() {
    if (!_focus.hasFocus) _piano.letGo();
  }

  /// Plays the edit without its kicks, or as it is again (between two
  /// plays, not while it does).
  void _quietKicks(bool on) {
    final live = _live;
    if (live == null || !_liveReady) return;
    player.setLive(on ? live.withoutKicks() : live.out);
  }

  /// The part or the song made anew from what the user played, and heard.
  Future<void> _recreate(bool song) async {
    final did = c.recreate(
      song: song,
      fallback: _playheadBlock,
      how: _piano.prefs.how,
    );
    if (did == null) return;
    // (The whole song: from its first kicks.)
    final first = song
        ? c.parts.where((p) => p.kicks).firstOrNull?.from ?? did.from
        : did.from;
    await _hearBlocks(first, song ? null : did.to);
  }

  void _hearTake(Take t) {
    final (from, to) = t.bars;
    _hearBlocks(from ~/ 4, (to + 3) ~/ 4);
  }

  /// Plays blocks [from] to [to] (null: on to the end) with every change in.
  Future<void> _hearBlocks(int from, int? to) async {
    if (player.playing) await player.pause();
    if (!await _ensureRender()) return;
    await _wantLive();
    _liveTimer?.cancel();
    await _syncLiveNow();
    if (!mounted || player.playing || z.busy || _piano.busy) return;
    final t = c.blockStart(from.clamp(0, c.blocks - 1));
    playhead.value = t;
    await player.play(from: t);
    if (_piano.busy) return;
    _partEnd = to == null ? null : c.blockEnd(to.clamp(1, c.blocks) - 1);
  }

  /// The keyboard's keys; null: not one of them.
  KeyEventResult? _pianoKey(KeyEvent e) {
    if (!_piano.prefs.open || c.whyNoTakes != null) return null;
    final by = e.physicalKey;
    if (e is KeyUpEvent) {
      if (!kPianoLetters.contains(by)) return null;
      _piano.release(by);
      return KeyEventResult.handled;
    }
    final kb = HardwareKeyboard.instance;
    final first = e is KeyDownEvent;
    if (kb.isControlPressed || kb.isAltPressed || kb.isMetaPressed) {
      if (!_piano.busy) return null;
      // (Undo in a recording: its last note, one at a time. An earlier change
      // is not what was meant.)
      if (e.logicalKey == LogicalKeyboardKey.keyZ) _piano.back();
      return KeyEventResult.handled;
    }
    if (kPianoLetters.contains(by)) {
      if (first &&
          by == PhysicalKeyboardKey.keyP &&
          _piano.keyFor(by) == null) {
        // (Next to the O, which plays: a slip doesn't end a recording.)
        if (!_piano.busy) _piano.toggleOpen();
      } else if (first) {
        final k = _piano.keyFor(by);
        if (k != null) {
          _piano.press(by, k);
        } else if (_piano.prefs.kind == TakeKind.melody &&
            !_piano.busy &&
            (by == PhysicalKeyboardKey.keyZ ||
                by == PhysicalKeyboardKey.keyX)) {
          final d = by == PhysicalKeyboardKey.keyZ ? -1 : 1;
          if ((_piano.prefs.octave + d).abs() <= 1) {
            _piano.set((p) => p.octave += d);
          }
        }
      }
      // (A letter without a note does nothing: no change by mistake.)
      return KeyEventResult.handled;
    }
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.keyM) {
      if (first) _record();
      return KeyEventResult.handled;
    }
    if (!_piano.busy) return null;
    if (k == LogicalKeyboardKey.escape) {
      if (first) _piano.stop(keep: false);
    } else if (k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.enter) {
      if (first) _piano.stop();
    } else if (_piano.state == PianoState.steps &&
        k == LogicalKeyboardKey.arrowRight) {
      _piano.rest();
    } else if (_piano.state == PianoState.steps &&
        (k == LogicalKeyboardKey.arrowLeft ||
            k == LogicalKeyboardKey.backspace)) {
      _piano.back();
    }
    // (Nothing else happens in a recording.)
    return KeyEventResult.handled;
  }

  void _playerChanged() {
    if (!mounted) return;
    if (player.playing && !_wasPlaying) _piano.songStarts();
    _wasPlaying = player.playing;
    if (player.playing) {
      _tick ??= Timer.periodic(const Duration(milliseconds: 33), (_) {
        final p = player.position;
        playhead.value = p;
        _stepNow.value = c.ready
            ? (4 * _beats.at(player.heardPosition)).floor() % BeatLoop.steps
            : -1;
        final end = _partEnd;
        if (end != null && p >= end) {
          _partEnd = null;
          player.pause();
        }
        _follow(p);
      });
    } else if (_tick != null) {
      // Just stopped: the playhead stays where the sound stopped.
      _tick?.cancel();
      _tick = null;
      _stepNow.value = -1;
      if (player.ready) playhead.value = player.position;
    }
    setState(() {});
  }

  void _follow(double t) {
    if (!_scroll.hasClients) return;
    if (DateTime.now().difference(_userScrolled).inSeconds < 3) return;
    final x = t * _pxPerSec;
    final off = _scroll.offset;
    if (x < off || x > off + _viewW - 8) {
      _scroll.jumpTo(
        (x - 0.1 * _viewW).clamp(0, _scroll.position.maxScrollExtent),
      );
    }
  }

  // --------------------------------------------------------------- playing

  /// The latest result remakes the one the player has decoded (same song
  /// and take, even when it was saved under a new name): the player keeps
  /// the one before to compare with.
  bool get _remadeSinceDecode {
    final d = _decoded, r = c.result;
    return d != null &&
        r != null &&
        !identical(d, r) &&
        d.input == r.input &&
        d.take == r.take &&
        player.ready;
  }

  /// The player has the latest result, decoding it when needed. false:
  /// nothing to play, or a job started (or the editor closed) meanwhile.
  Future<bool> _ensureAudio() async {
    final ok = await _ensureRender();
    if (ok) {
      _followOrder();
      _wantLive();
    }
    return ok;
  }

  // ------------------------------------------------------------ live sound

  /// Whether what plays follows the changes as they are made.
  bool get _liveReady =>
      _live != null && identical(_liveFor, c.result) && player.hasLive;

  void _dropLive() {
    _liveGen++;
    _liveTimer?.cancel();
    _live = null;
    _liveFor = null;
    _liveLoading = false;
    player.setLive(null);
  }

  /// How far the file turned the kicks of its breaks down, where [plan] still
  /// has no drop.
  List<KickDown> _downsIn(ZaagPlan plan) => downsOutside(
    c.result?.stats.kickDowns ?? const [],
    [for (final s in plan.kickSections) (s.start, s.end)],
  );

  /// What the kicks of [plan] are per bar, their levels included.
  List<String> _barKeys(ZaagPlan plan) {
    final a = c.a;
    final keys = barKeys(plan.hits, a.bars, a.barStart, a.duration);
    final downs = _downsIn(plan);
    if (plan.partKickDb.isEmpty && downs.isEmpty) return keys;
    return [
      for (var b = 0; b < keys.length; b++)
        () {
          final t0 = a.barStart(b);
          final t1 = b + 1 < a.bars ? a.barStart(b + 1) : a.duration;
          final db = [
            for (final s in plan.partKickDb)
              if (s.start < t1 && s.end > t0) s.db,
            // (Where from and to as well: a drop can start inside a bar.)
            for (final s in downs)
              if (s.start < t1 && s.end > t0) (s.start, s.end, s.db),
          ];
          return db.isEmpty ? keys[b] : '${keys[b]}|$db';
        }(),
    ];
  }

  /// [keys] with the pumps of [pump] in each bar.
  List<String> _withPump(List<String> keys, LongPump? pump) {
    if (pump == null) return keys;
    final a = c.a;
    final out = [...keys];
    var b = 0;
    for (final t in pump.times) {
      while (b + 1 < a.bars && a.barStart(b + 1) <= t) {
        b++;
      }
      if (b < out.length) out[b] = '${out[b]}|p${t.toStringAsFixed(3)}';
      // (Its swell back can reach into the next bar.)
      if (b + 1 < out.length) {
        out[b + 1] = '${out[b + 1]}|q${t.toStringAsFixed(3)}';
      }
    }
    return out;
  }

  /// [keys] with what [plan]'s parts do to the singing in each bar.
  List<String> _withVoice(List<String> keys, ZaagPlan plan) {
    if (plan.voiceParts.isEmpty) return keys;
    final a = c.a;
    return [
      for (var b = 0; b < keys.length; b++)
        () {
          final t0 = a.barStart(b);
          final t1 = b + 1 < a.bars ? a.barStart(b + 1) : a.duration;
          final v = [
            for (final s in plan.voiceParts)
              if (s.start < t1 - 1e-3 && s.end > t0 + 1e-3)
                '${s.db}${s.pump?.name ?? ''}',
          ];
          return v.isEmpty ? keys[b] : '${keys[b]}|s$v';
        }(),
    ];
  }

  /// Finds the singing in [live]'s bed, once.
  Future<void> _findLiveVoice(ZaagLiveMix live) async {
    if (_liveVoice != null) return;
    final gen = _liveGen;
    final bed = live.bedSamples();
    SongVoice voice;
    try {
      voice = await _voiceIn(bed);
    } catch (_) {
      voice = SongVoice.none;
    }
    if (gen == _liveGen) _liveVoice = voice;
  }

  // (On its own, so the isolate takes nothing of the page along.)
  static Future<SongVoice> _voiceIn(Float32List bed) =>
      Isolate.run(() => findVoice(bed));

  /// [extra] with what the singing gains or loses over [from, to) seconds,
  /// at [now]'s levels instead of the render's ([was]). [level]: the mixer's
  /// for the singing.
  Float32List? _voiceOver(
    double from,
    double to,
    VoiceLift? now,
    VoiceLift? was,
    Float32List? extra,
    GainCurve? level,
  ) {
    final voice = _liveVoice;
    if (voice == null || voice.isEmpty) return extra;
    const sr = ZaagPlayer.sr;
    final f0 = (from * sr).round();
    final out = Float32List(2 * ((to * sr).round() - f0));
    liftVoice(
      out,
      sr,
      voice,
      (t, sung) =>
          voiceGain(now?.levelAt(t, sung) ?? 1, was?.levelAt(t, sung) ?? 1),
      from: f0,
    );
    level?.play(out);
    if (extra != null) {
      for (var i = 0; i < math.min(out.length, extra.length); i++) {
        out[i] += extra[i];
      }
    }
    return out;
  }

  /// [keys] with the melody [notes] in each bar (only when the live file
  /// leaves the melody out: else it can't follow a change).
  List<String> _withMelody(List<String> keys, List<MelodyNote> notes) {
    if (c.melodyGain == null || notes.isEmpty) return keys;
    final m = c.melodyBarKeys(notes);
    return [
      for (var b = 0; b < keys.length; b++)
        b < m.length && m[b].isNotEmpty ? '${keys[b]}|m${m[b]}' : keys[b],
    ];
  }

  /// The melody as it is now over [from, to) seconds, at the level it has
  /// over the live sound (null: none there, or the live file has it); [of]: of
  /// these notes.
  Float32List? _melodyOver(double from, double to, [List<MelodyNote>? of]) {
    final g = c.melodyGain;
    if (g == null || c.melodyRms <= 0) return null;
    final hits = [
      for (final h in melodyHits(of ?? c.melody))
        if (h.t < to && h.t + h.len + 1.2 > from) h,
    ];
    if (hits.isEmpty) return null;
    final track = buildRemixTrack(
      RemixParts(hits, c.melodySlices, c.melodyRms, c.melodyCents),
      ((to - from) * ZaagPlayer.sr).round(),
      ZaagPlayer.sr,
      from: from,
      clean: c.melodyClean,
      drops: c.melodyDrops,
      beat: c.melodyBeat,
      synth: c.melodySynth,
      style: c.melodyStyle,
      seed: c.melodySeed,
    );
    // (Each part's as far up as the song is there.)
    final stats = c.result?.stats;
    double at(int i) =>
        g * (stats?.songUpAt(from + (i ~/ 2) / ZaagPlayer.sr) ?? 1);
    const step = 960;
    for (var i = 0; i < track.length; i += step) {
      final here = at(i), next = at(i + step);
      for (var j = i; j < math.min(track.length, i + step); j++) {
        track[j] *= here + (next - here) * ((j - i) ~/ 2) / (step ~/ 2);
      }
    }
    return track;
  }

  /// Plays one melody note on its own.
  Future<void> _hearNote(MelodyNote n) async {
    // (At most two seconds of it, with room to ring out.)
    final len = math.min(2.0, n.hit.len);
    final pcm = buildRemixTrack(
      RemixParts(
        [n.hit.copyWith(t: 0, len: len, gain: 1)],
        c.melodySlices,
        0.1,
        c.melodyCents,
      ),
      ((len + 1.0) * ZaagPlayer.sr).round(),
      ZaagPlayer.sr,
      beat: c.melodyBeat,
      synth: c.melodySynth,
      style: c.melodyStyle,
      seed: c.melodySeed,
    );
    var peak = 1e-6;
    for (final v in pcm) {
      peak = math.max(peak, v.abs());
    }
    for (var i = 0; i < pcm.length; i++) {
      pcm[i] *= 0.5 / peak;
    }
    await player.playHit(pcm);
  }

  /// Whether kick and song of these drops are pressed into one: they are as
  /// loud as they can be, in the finished edit as in the live sound.
  bool get _pressed => (c.result?.stats.pressDb ?? 0) > 0;

  /// [layer] (the kicks from [from] seconds on, at the player's rate) at
  /// the levels of [plan]'s parts, and in its breaks as far down as the file
  /// has them.
  Float32List? _leveled(Float32List? layer, ZaagPlan plan, double from) {
    if (layer == null) return layer;
    turnKicks(layer, ZaagPlayer.sr, _downsIn(plan), from: from);
    if (plan.partKickDb.isEmpty) return layer;
    applyPartKickDb(layer, ZaagPlayer.sr, [
      for (final s in plan.partKickDb)
        (
          start: s.start - from,
          end: s.end - from,
          db: heardKickDb(s.db, pressed: _pressed),
        ),
    ]);
    return layer;
  }

  /// The kicks [hits] of the edit as it is now over [from, to) seconds, as loud
  /// as they are over the live sound; null: one of them can't be made. Those the
  /// file has are its own, so that one turned up or down keeps its sound.
  Future<Float32List?> _kicksOver(
    ZaagLiveMix live,
    List<KickHit> hits,
    double from,
    double to,
  ) async {
    final r = c.result!, a = c.a, plan = c.plan, was = c.rendered;
    bool Function(double t) sub(List<Section> spans) =>
        (t) => spans.any((s) => t >= s.start && t < s.end);
    final made = live.madeKicks(
      from,
      to,
      melody: _melodyOver(from, to, c.renderedMelody),
    );
    final same = made == null
        ? [(from: from, to: to, level: null)]
        : sameKicks(
            was.hits,
            hits,
            from,
            to,
            subWas: sub(was.subSpans),
            subNow: sub(plan.subSpans),
          );
    Float32List? fresh;
    if (same.any((s) => s.level == null)) {
      fresh = _leveled(
        await _preview.layer(r, a, hits, from, to, subSpans: plan.subSpans),
        plan,
        from,
      );
      if (fresh == null) return null;
      live.toned(fresh);
    }
    if (made == null) return fresh;
    // (The levels of the parts as the file has them are in it.)
    Float32List ones() =>
        Float32List(made.length)..fillRange(0, made.length, 1);
    final up = _leveled(ones(), plan, from)!;
    final had = _leveled(ones(), was, from)!;
    for (var i = 0; i < made.length; i++) {
      made[i] *= up[i] / math.max(had[i], 0.05);
    }
    return live.joinKicks(same, made, fresh, from);
  }

  /// Brings the kicks made for the live sound to the tone of the edit's own, by
  /// some bars of its drops. [layer]: all of them as they would be made.
  void _tuneLive(ZaagLiveMix live, ZaagPlan plan, Float32List layer) {
    const sr = ZaagPlayer.sr, most = 10;
    final a = c.a;
    final bars = [
      for (var b = 0; b + 1 < a.bars; b++)
        if (plan.kickSections.any(
          (s) => s.start <= a.barStart(b) + .05 && s.end >= a.barStart(b + 1),
        ))
          b,
    ];
    final step = math.max(1, bars.length / most);
    live.tune([
      for (var k = 0.0; k < bars.length; k += step)
        () {
          final t0 = a.barStart(bars[k.floor()]);
          final t1 = math.min(a.barStart(bars[k.floor()] + 1), t0 + 2);
          final f0 = (t0 * sr).round();
          final made = live.madeKicks(
            t0,
            t1,
            melody: _melodyOver(t0, t1, c.renderedMelody),
          )!;
          return (
            made,
            Float32List.sublistView(
              layer,
              math.min(layer.length, 2 * f0),
              math.min(layer.length, 2 * f0 + made.length),
            ),
          );
        }(),
    ]);
  }

  /// Gets the live sound ready; asked again while it loads: waits for that.
  Future<void> _wantLive() {
    if (_liveLoading) return _liveLoad ?? Future.value();
    return _liveLoad = _loadLive();
  }

  Future<void>? _liveLoad;

  Future<void> _loadLive() async {
    final r = c.result;
    if (r == null || !_liveOn || _liveLoading || c.orderChanged) return;
    if (identical(_liveFor, r) && _live != null) return;
    final pcm = player.pcm;
    final bedPath = r.bed;
    if (pcm == null) return;
    if (bedPath == null || !File(bedPath).existsSync()) {
      _liveWhyNot =
          'Live sound needs Save song once for this edit (it was made '
          'before live sound, or its live file was cleaned up).';
      return;
    }
    _liveWhyNot = null;
    _liveLoading = true;
    final gen = ++_liveGen;
    if (mounted) setState(() {});
    ZaagLiveMix? live;
    try {
      final raw = await decodeFile(
        z.ffmpegPath,
        bedPath,
        sr: ZaagPlayer.sr,
        channels: 2,
      );
      if (!mounted || gen != _liveGen) return;
      // (The bed may be a few frames off the render's length.)
      final bed = Float32List(pcm.length)
        ..setRange(0, math.min(raw.length, pcm.length), raw);
      // (An edit made with the mixer: how loud its kicks are at 0 dB.)
      final tracks = c.tracksRendered;
      Float32List? plain;
      if (!tracks.plain && File(livePlainFor(bedPath)).existsSync()) {
        plain = await decodeFile(
          z.ffmpegPath,
          livePlainFor(bedPath),
          sr: ZaagPlayer.sr,
          channels: 2,
        );
        if (!mounted || gen != _liveGen) return;
      }
      final plan = c.rendered;
      final layer = await _preview.layer(
        r,
        c.a,
        plan.hits,
        0,
        pcm.length / 2 / ZaagPlayer.sr,
        subSpans: plan.subSpans,
      );
      if (!mounted || gen != _liveGen) return;
      if (layer == null) {
        _liveWhyNot =
            'Live sound is off: a kick of this edit is not in the kick '
            'library any more.';
      } else {
        live = ZaagLiveMix(pcm, bed)
          ..calibrate(_leveled(layer, plan, 0)!, against: plain);
        _tuneLive(live, plan, layer);
        _livePump = LongPump.of(plan);
        _liveVoice = null;
        _liveBase = tracks.keys(
          _withMelody(
            _withVoice(_withPump(_barKeys(plan), _livePump), plan),
            c.renderedMelody,
          ),
        );
        _liveShown = [..._liveBase];
      }
    } catch (_) {
      if (gen == _liveGen) _liveWhyNot = 'Live sound could not be opened.';
    } finally {
      if (gen == _liveGen) _liveLoading = false;
    }
    if (!mounted || gen != _liveGen) return;
    if (live != null && identical(c.result, r) && identical(player.pcm, pcm)) {
      _live = live;
      _liveFor = r;
      player.setLive(live.out);
      final s = _pianoSound;
      if (s is BankSound) s.kickGain = live.gain;
      _loadSplit();
      _queueLive();
    }
    setState(() {});
  }

  /// How loud the singing is, in the order shown; null: not split.
  List<double>? get _voiceLevels {
    final x = z.voiceEnvelope(c.result!);
    return x == null ? null : c.shownLevels(x);
  }

  /// Gets the singing of a split song for the live sound, once it is there.
  Future<void> _loadSplit() async {
    final live = _live, r = c.result;
    if (live == null || r == null || identical(_liveSplit, live)) return;
    final path = z.liveVoiceOf(r);
    if (path == null) return;
    _liveSplit = live;
    try {
      final voice = await loadVoice(z.ffmpegPath, path, sr: ZaagPlayer.sr);
      if (!mounted || !identical(_live, live)) return;
      live.setVoice(voice);
      _queueLive();
    } catch (_) {
      // (The singing plays with the song.)
    }
  }

  /// The changes since the live mix was last brought up to date go in
  /// shortly (one pass for a burst of changes, like a drag).
  void _queueLive() {
    if (!_liveReady) return;
    _liveTimer?.cancel();
    _liveTimer = Timer(const Duration(milliseconds: 60), _syncLive);
  }

  /// The live mix with every change so far: after a sync that still runs.
  Future<void> _syncLiveNow() async {
    do {
      while (_liveBusy && mounted) {
        await _liveSync?.future;
      }
      _liveTimer?.cancel();
      _liveAgain = false;
      await _syncLive();
      // (Cut short by a change that came meanwhile.)
    } while (_liveAgain && mounted);
  }

  Future<void> _syncLive() async {
    final live = _live, r = c.result;
    if (live == null || r == null || !_liveReady || !mounted) return;
    // (With other tempo settings the kicks are not where the file has
    // them: only a render can play that.)
    if (c.tempoStale || c.orderChanged) return;
    if (_liveBusy) {
      _liveAgain = true;
      return;
    }
    _loadSplit();
    _liveBusy = true;
    _liveAgain = false;
    final sync = _liveSync = Completer<void>();
    final gen = _liveGen;
    try {
      final a = c.a;
      final hits = [...c.plan.hits];
      final plan = c.plan;
      final pump = LongPump.of(plan);
      final was = _livePump;
      const sr = ZaagPlayer.sr;
      final tracks = c.tracksNow(split: live.hasVoice);
      final now = tracks.keys(
        _withMelody(
          _withVoice(_withPump(_barKeys(plan), pump), plan),
          c.melody,
        ),
      );
      bool isLive(int b) => b >= 0 && b < now.length && now[b] != _liveBase[b];
      final voiceNow = c.voiceLiftOf(plan);
      final voiceWas = c.voiceLiftOf(c.rendered);
      final runs = changedRuns(_liveShown, now);
      if (runs.isNotEmpty &&
          ((voiceNow?.moves ?? false) || (voiceWas?.moves ?? false))) {
        await _findLiveVoice(live);
        if (!mounted || gen != _liveGen) return;
      }
      // The song under the kicks, where the pump is not as rendered.
      final bedGain = pump == null && was == null
          ? null
          : (double t) => ((pump?.gainAt(t) ?? 1) / (was?.gainAt(t) ?? 1))
                .clamp(0.0, 2.0);
      // (What plays now first, and the player gets it at once; the rest of a
      // long change in one go, or before it plays.)
      final p = player.position;
      var playing = 0;
      while (playing + 1 < a.bars && a.barStart(playing + 1) <= p) {
        playing++;
      }
      double? sentTo;
      (double, double)? unsent;
      Future<void> send() async {
        final s = unsent;
        unsent = null;
        if (s != null) await player.refresh(s.$1, s.$2);
      }

      for (final (i, run) in liveRuns(runs, playing).indexed) {
        // (The page goes on in between, and may bring a newer change.)
        if (i > 0) await Future<void>.delayed(Duration.zero);
        if (!mounted || gen != _liveGen) return;
        if (_liveAgain) break;
        final t0 = a.barStart(run.$1);
        final t1 = run.$2 < a.bars ? a.barStart(run.$2) : a.duration;
        final joins = (isLive(run.$1 - 1), isLive(run.$2));
        var asRendered = true;
        for (var b = run.$1; b < run.$2; b++) {
          if (now[b] != _liveBase[b]) asRendered = false;
        }
        if (asRendered) {
          live.restore(t0, t1, joins: joins);
        } else {
          // (Into the live sound around it they go on for the fade.)
          const over = ZaagLiveMix.fadeSec;
          final from = joins.$1 ? math.max(0.0, t0 - over) : t0;
          final to = joins.$2 ? math.min(a.duration, t1 + over) : t1;
          if (!tracks.studio.isEmpty) {
            live.lay(
              from,
              to,
              (await _withStudio(
                live,
                tracks,
                from,
                to,
                hits: hits,
                bedGain: bedGain,
                voice: (voiceNow, voiceWas),
              ))!,
              from,
              joins: joins,
            );
            if (!mounted || gen != _liveGen) return;
          } else {
            final frames = ((to - from) * sr).round() + 1;
            final layer = await _kicksOver(live, hits, from, to);
            if (!mounted || gen != _liveGen) return;
            GainCurve? at(MixTrack t) => tracks.levels(t, from, frames, sr);
            final sung = at(MixTrack.vocals);
            live.patch(
              from,
              to,
              tracks.play(MixTrack.kicks, layer, from, sr),
              kickGain: 1,
              bedGain: bedGain,
              extra: _voiceOver(
                from,
                to,
                voiceNow,
                voiceWas,
                tracks.play(MixTrack.melody, _melodyOver(from, to), from, sr),
                sung,
              ),
              song: at(MixTrack.song),
              vocals: sung,
              joins: joins,
            );
          }
        }
        for (var b = run.$1; b < run.$2; b++) {
          _liveShown[b] = now[b];
        }
        final u = unsent;
        unsent = u == null
            ? (t0, t1)
            : (math.min(u.$1, t0), math.max(u.$2, t1));
        if (run.$2 > playing &&
            (sentTo == null ||
                player.playing && player.position + 2 > sentTo)) {
          sentTo = t1;
          await send();
          if (!mounted || gen != _liveGen) return;
        }
      }
      await send();
    } catch (_) {
      // The next change tries again.
    } finally {
      _liveBusy = false;
      sync.complete();
      if (_liveAgain) _queueLive();
    }
  }

  void _toggleLive() {
    setState(() => z.editorLive = !z.editorLive);
    z.save();
    if (_liveOn) {
      if (player.ready) _wantLive();
    } else {
      final was = player.hasLive;
      _dropLive();
      if (was) player.refresh(0, player.duration);
    }
  }

  bool _savingLive = false;

  /// Saves what plays live (the last render with every change heard so
  /// far) as a file next to the edit, at once.
  Future<void> _saveLive() async {
    final live = _live, r = c.result;
    if (live == null || r == null || !_liveReady || _savingLive) return;
    setState(() {
      _savingLive = true;
      _status = 'Saving the live version…';
    });
    String? saved;
    try {
      await _syncLiveNow();
      final out = liveExportFor(r.output);
      final ext = out.substring(out.lastIndexOf('.'));
      final part = '$out.part$ext';
      await encodeFile(
        z.ffmpegPath,
        Float32List.fromList(player.heard ?? live.out),
        ZaagPlayer.sr,
        part,
        metadataFrom: File(r.output).existsSync() ? r.output : null,
      );
      final old = File(out);
      if (old.existsSync()) old.deleteSync();
      File(part).renameSync(out);
      saved = out.split(RegExp(r'[\\/]')).last;
    } catch (_) {
      saved = null;
    }
    if (!mounted) return;
    setState(() {
      _savingLive = false;
      _status = saved == null
          ? 'Could not save the live version.'
          : 'Saved what you hear as "$saved", next to the edit. (Save song '
                'makes the full-quality version.)';
    });
    _statusTimer?.cancel();
    _statusTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _status = null);
    });
  }

  Widget _saveLiveButton() => Tooltip(
    message: _liveReady
        ? 'Save what you hear now as a new file next to the edit ("… '
              '(Live)"), without waiting. It is the live '
              'preview: Save song still makes the full-quality version.'
        : 'Needs the live sound: press Play first (or Save song once).',
    child: Button(
      key: const ValueKey('zaag-save-live'),
      onPressed: _liveReady && !_savingLive ? _saveLive : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ButtonIcon(FluentIcons.save),
          const SizedBox(width: 6),
          Text(_savingLive ? 'Saving…' : 'Quick save'),
        ],
      ),
    ),
  );

  Widget _liveChip() {
    final on = _liveReady && !c.orderChanged;
    final label = _liveLoading
        ? 'Live: getting ready…'
        : on
        ? 'Live'
        : 'Live: off';
    return Tooltip(
      message: on
          ? 'Live sound is on: changes to the kicks (moved, longer, '
                'shorter, new notes, new ideas, another style) are heard '
                'at once while it plays. It is a preview: the song around '
                'the kicks is as last saved. Save song writes it to the file.'
          : _liveLoading
          ? 'Getting the live sound ready…'
          : _liveWhyNot ??
                (c.orderChanged
                    ? 'You hear your new order of the parts. Other changes '
                          'come with Save song.'
                    : _liveOn
                    ? 'Press Play: the live sound gets ready with it.'
                    : 'Live sound is switched off: you hear the file as '
                          'it was last rendered, and Zaagify is a few '
                          'seconds faster. Switch it on and press Save song once '
                          'to get it back.'),
      child: ToggleButton(
        checked: _liveOn,
        onChanged: (_) => _toggleLive(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on
                    ? const Color(0xFF00E676)
                    : _liveLoading
                    ? const Color(0xFFFFC107)
                    : const Color(0xFF8A8A8A),
              ),
            ),
            const SizedBox(width: 6),
            Text(label),
          ],
        ),
      ),
    );
  }

  Future<bool> _ensureRender() async {
    final r = c.result;
    if (r == null) return false;
    final jobs = _jobs;
    if (identical(_audioFor, r) && player.ready) return true;
    // Still the render the player has (a remake failed or was cancelled):
    // nothing new to decode.
    if (identical(_decoded, r) && player.ready) {
      _audioFor = r;
      return true;
    }
    // A second press while it decodes waits for that decode (another one
    // would drop the render before, kept by the first).
    final running = _decoding;
    final ok = running != null && identical(_decodingFor, r)
        ? await running
        : await _decode(r);
    return ok && mounted && jobs == _jobs;
  }

  Future<bool> _decode(ZaagResult r) {
    final keep = _remadeSinceDecode;
    final was = _decoded;
    _audioFor = r;
    _decodingFor = r;
    late final Future<bool> f;
    f = () async {
      try {
        await player.load(z.ffmpegPath, r.output, keepPrevious: keep);
        // What the player holds now (unless a newer decode followed).
        if (identical(_decoding, f)) {
          _decoded = r;
          _beforeFor = keep ? was : null;
        }
        return player.ready;
      } catch (_) {
        if (identical(_audioFor, r)) _audioFor = null;
        if (mounted) {
          setState(() => _status = 'Could not open the edit for playing.');
        }
        return false;
      } finally {
        if (identical(_decoding, f)) {
          _decoding = null;
          _decodingFor = null;
        }
      }
    }();
    _decoding = f;
    return f;
  }

  Future<void> _playPause() async {
    if (_soloing) {
      _soloing = false;
      await player.stopHit();
      if (mounted) setState(() {});
    }
    if (player.playing) {
      _partEnd = null;
      await player.pause();
      return;
    }
    if (!await _ensureAudio()) return;
    var from = playhead.value;
    if (from >= player.duration - 0.05) from = 0;
    await player.play(from: from);
  }

  Future<void> _seek(double t) async {
    if (_piano.busy) return;
    playhead.value = t;
    _piano.refresh(t);
    _partEnd = null;
    if (player.loop != null) {
      await player.seek(t); // keeps looping when t is inside the loop
    } else if (player.playing) {
      await player.play(from: t);
    } else if (player.ready) {
      await player.seek(t);
    }
  }

  Future<void> _playSelection() async {
    final s = c.selection;
    if (s == null) return;
    final from = c.blockStart(s.$1);
    final end = c.blockEnd(s.$2 - 1);
    if (!await _ensureAudio()) return;
    playhead.value = from;
    await player.play(from: from);
    if (!_piano.busy) _partEnd = end;
  }

  /// Loops the selection, or the part under the playhead; again: ends the
  /// loop and plays on.
  Future<void> _toggleLoop() async {
    if (player.loop != null) {
      await player.stopLoop();
      return;
    }
    var range = c.selection;
    if (range == null) {
      final p = c.partAt(blockAt(c.starts, playhead.value));
      if (p == null) return;
      range = (p.from, p.to);
    }
    if (!await _ensureAudio()) return;
    final from = c.blockStart(range.$1), to = c.blockEnd(range.$2 - 1);
    _partEnd = null;
    playhead.value = from;
    await player.playLoop(from, to);
  }

  // The player's render before belongs to this result, or will once the
  // remake is decoded.
  bool get _canCompare =>
      (identical(_decoded, c.result) && player.hasPrevious) ||
      _remadeSinceDecode;

  /// Hears the render before the last remake at the same spot, or back.
  Future<void> _toggleAB() async {
    if (!_canCompare) return;
    if (!await _ensureAudio()) return;
    await player.toggleAB();
  }

  Future<void> _remake() async {
    if (z.busy) return;
    final keep = playhead.value;
    await z.remake();
    if (mounted) playhead.value = keep;
  }

  // ----------------------------------------------------------------- kicks

  /// The block under the playhead (what Regenerate takes with nothing
  /// selected).
  int get _playheadBlock => blockAt(c.starts, playhead.value);

  /// The kicks of a part playing on their own ("Hear the kicks alone").
  bool _soloing = false;

  /// Plays kick [k] on its own, as the plan has it now.
  Future<void> _hear(PlanKick k) => _hearHit(k.hit);

  Future<void> _hearHit(KickHit hit) async {
    final r = c.result;
    if (r == null) return;
    final id = ++_hearId;
    final sub = c.plan.subSpans.any((s) => hit.t >= s.start && hit.t < s.end);
    Float32List? pcm;
    try {
      pcm = await _preview.hit(r, c.a, hit, sub: sub);
    } catch (_) {
      pcm = null;
    }
    if (!mounted || id != _hearId) return;
    if (pcm == null) {
      setState(
        () => _status =
            'Can\'t play this kick on its own: its sound is not in the kick '
            'library any more.',
      );
      return;
    }
    // As loud as it is in the mix (the live sound knows the kicks'
    // level), not at full scale.
    final live = _live;
    if (live != null && _liveReady) {
      try {
        final len = math.min(heardLen(hit), 4.0);
        final own = await _preview.layer(
          r,
          c.a,
          [hit],
          hit.t,
          hit.t + len,
          subSpans: c.plan.subSpans,
        );
        if (!mounted || id != _hearId) return;
        if (own != null && own.isNotEmpty) {
          _leveled(own, c.plan, hit.t);
          var peak = 0.0;
          for (final v in own) {
            peak = math.max(peak, v.abs() * live.gain);
          }
          final g = peak > 0.95 ? live.gain * 0.95 / peak : live.gain;
          for (var i = 0; i < own.length; i++) {
            own[i] *= g;
          }
          pcm = own;
        }
      } catch (_) {
        // the normalised hit plays
      }
    }
    if (_soloing) _soloing = false;
    await player.playHit(pcm!);
  }

  /// Plays the first selected kick again.
  /// The selected kicks [beats] longer (or shorter), and how that sounds.
  void _stretch(double beats) {
    c.resizeKicks(beats);
    _hearSelected();
  }

  void _hearSelected() {
    final sel = c.selectedKicks;
    if (sel.isNotEmpty) _hear(sel.first);
  }

  /// Plays the kicks of the section (as Regenerate would take it) on
  /// their own, with every change made so far; again: stops.
  Future<void> _soloKicks() async {
    if (_soloing) {
      _soloing = false;
      await player.stopHit();
      setState(() {});
      return;
    }
    final r = c.result;
    if (r == null) return;
    final bars = c.regenBars(fallback: _playheadBlock);
    if (bars.isEmpty) return;
    final from = c.a.barStart(
      bars.reduce(math.min).clamp(0, math.max(0, c.a.bars - 1)),
    );
    final last = bars.reduce(math.max) + 1;
    final to = last < c.a.bars ? c.a.barStart(last) : c.a.duration;
    if (player.playing) await player.pause();
    setState(() => _status = 'Getting the kicks ready…');
    final id = ++_hearId;
    Float32List? pcm;
    try {
      pcm = await _preview.kicks(
        r,
        c.a,
        c.plan.hits,
        from,
        to,
        subSpans: c.plan.subSpans,
      );
    } catch (_) {
      pcm = null;
    }
    if (!mounted || id != _hearId) return;
    if (pcm == null) {
      setState(() => _status = 'No kicks to play there.');
      return;
    }
    _soloing = true;
    setState(
      () => _status =
          'Playing the kicks of ${c.barsTitle(bars)} alone, with your '
          'changes (Space or Esc stops).',
    );
    playhead.value = from;
    await player.playHit(pcm);
  }

  // -------------------------------------------------------------- keyboard

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    if (c.ready && !z.busy) {
      if (_pianoKey(e) case final r?) return r;
    }
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!c.ready || z.busy) return KeyEventResult.ignored;
    final kb = HardwareKeyboard.instance;
    final ctrl = kb.isControlPressed;
    final k = e.logicalKey;
    void run(void Function() f) => f();
    final shorter =
        k == LogicalKeyboardKey.bracketLeft ||
        (kb.isShiftPressed && k == LogicalKeyboardKey.arrowLeft);
    final longer =
        k == LogicalKeyboardKey.bracketRight ||
        (kb.isShiftPressed && k == LogicalKeyboardKey.arrowRight);
    // Picked melody notes: Delete takes them out (or puts them back), the
    // arrows move them a semitone (with Shift: an octave).
    if (c.noteSel.isNotEmpty && !ctrl && !z.busy) {
      if (k == LogicalKeyboardKey.delete || k == LogicalKeyboardKey.backspace) {
        c.selectedNotesOff ? c.restoreNotes() : c.deleteNotes();
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.arrowUp ||
          k == LogicalKeyboardKey.arrowDown) {
        c.nudgeNotes(
          (k == LogicalKeyboardKey.arrowUp ? 1 : -1) *
              (kb.isShiftPressed ? 12 : 1),
        );
        final n = c.selectedNotes.where((n) => !n.off).firstOrNull;
        if (n != null) _hearNote(n);
        return KeyEventResult.handled;
      }
    }
    if (c.hasKickSelection && (shorter || longer)) {
      _stretch(
        (shorter ? -1 : 1) * (ctrl ? 1 : ZaagEditorController.sixteenth),
      );
      return KeyEventResult.handled;
    }
    if (ctrl) {
      if (k == LogicalKeyboardKey.keyZ) {
        kb.isShiftPressed ? c.redo() : c.undo();
      } else if (k == LogicalKeyboardKey.keyY) {
        c.redo();
      } else if (k == LogicalKeyboardKey.enter) {
        if (c.whyNot(MagicTool.finish, fallback: _playheadBlock) == null) {
          _useMagic(MagicTool.finish);
        }
      } else if (k == LogicalKeyboardKey.keyR || k == LogicalKeyboardKey.keyS) {
        _remake();
      } else if (k == LogicalKeyboardKey.keyC) {
        c.copySelection();
      } else if (k == LogicalKeyboardKey.keyV) {
        c.pasteToSelection();
      } else if (k == LogicalKeyboardKey.keyA) {
        c.selectAll();
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (e is KeyRepeatEvent && k == LogicalKeyboardKey.space) {
      return KeyEventResult.handled;
    }
    if (!ctrl && _clipKey(k)) return KeyEventResult.handled;
    // With kicks selected, the kick keys act on them.
    if (c.hasKickSelection) {
      if (k == LogicalKeyboardKey.keyK) {
        c.markKicks(KickMark.keep);
        return KeyEventResult.handled;
      } else if (k == LogicalKeyboardKey.keyX) {
        c.markKicks(KickMark.bad);
        return KeyEventResult.handled;
      } else if (k == LogicalKeyboardKey.keyC) {
        c.markKicks(KickMark.none);
        return KeyEventResult.handled;
      } else if (k == LogicalKeyboardKey.delete ||
          k == LogicalKeyboardKey.backspace) {
        c.deleteKicks();
        return KeyEventResult.handled;
      } else if (k == LogicalKeyboardKey.arrowUp ||
          k == LogicalKeyboardKey.arrowDown) {
        c.nudgeKickNote(k == LogicalKeyboardKey.arrowUp ? 1 : -1);
        _hearSelected();
        return KeyEventResult.handled;
      } else if (k == LogicalKeyboardKey.keyH) {
        _hearSelected();
        return KeyEventResult.handled;
      } else if (k == LogicalKeyboardKey.escape) {
        c.clearKickSelection();
        return KeyEventResult.handled;
      }
    }
    if (k == LogicalKeyboardKey.keyG) {
      c.regenerate(song: kb.isShiftPressed, fallback: _playheadBlock);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.slash ||
        k == LogicalKeyboardKey.question ||
        k == LogicalKeyboardKey.f1) {
      _showKeys();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyP) {
      _piano.toggleOpen();
    } else if (k == LogicalKeyboardKey.space) {
      _playPause();
    } else if (k == LogicalKeyboardKey.escape) {
      if (_soloing) {
        _soloing = false;
        player.stopHit();
        setState(() {});
      }
      c.clearSelection();
    } else if ((k == LogicalKeyboardKey.arrowLeft ||
            k == LogicalKeyboardKey.arrowRight) &&
        kb.isShiftPressed) {
      c.extendSelection(
        k == LogicalKeyboardKey.arrowLeft ? -1 : 1,
        from: blockAt(c.starts, playhead.value),
      );
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      c.selectNextPart(-1);
    } else if (k == LogicalKeyboardKey.arrowRight) {
      c.selectNextPart(1);
    } else if (k == LogicalKeyboardKey.home) {
      _seekShown(0);
    } else if (k == LogicalKeyboardKey.end) {
      _seekShown(c.a.duration);
    } else if (k == LogicalKeyboardKey.keyS) {
      c.cycleStop();
    } else if (k == LogicalKeyboardKey.keyZ) {
      _zoomToSelection();
    } else if (k == LogicalKeyboardKey.digit0 ||
        k == LogicalKeyboardKey.numpad0) {
      setState(() => zoom = 1);
    } else if (k == LogicalKeyboardKey.keyK) {
      run(() => c.setKicks(true));
    } else if (k == LogicalKeyboardKey.keyN) {
      run(() => c.setKicks(false));
    } else if (k == LogicalKeyboardKey.keyR) {
      c.rerollSelection();
    } else if (k == LogicalKeyboardKey.keyL) {
      _toggleLoop();
    } else if (k == LogicalKeyboardKey.keyB) {
      _toggleAB();
    } else if (k == LogicalKeyboardKey.delete) {
      c.letAutoDecide();
    } else if (k == LogicalKeyboardKey.bracketLeft) {
      c.resize(-2);
    } else if (k == LogicalKeyboardKey.bracketRight) {
      c.resize(2);
    } else if (k == LogicalKeyboardKey.equal ||
        k == LogicalKeyboardKey.add ||
        k == LogicalKeyboardKey.numpadAdd) {
      c.nudgePitch(1);
    } else if (k == LogicalKeyboardKey.minus ||
        k == LogicalKeyboardKey.numpadSubtract) {
      c.nudgePitch(-1);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    if (!c.ready) return const SizedBox.shrink();
    return Focus(
      focusNode: _focus,
      onKeyEvent: _key,
      // (A button takes no keys when it is clicked: without this the letters
      // and Ctrl+Z would go to whatever had them before.)
      child: Listener(
        onPointerDown: (_) => _focus.requestFocus(),
        child: _editor(c.result!, remaking: z.busy && z.remaking),
      ),
    );
  }

  Widget _progress() => Row(
    children: [
      Expanded(child: ProgressBar(value: z.progress * 100)),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          'Saving: ${z.step}…',
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
        ),
      ),
      const SizedBox(width: 10),
      Tooltip(
        message: 'Stop saving; the file stays as it was',
        child: Button(
          onPressed: z.canCancel ? () => z.cancel() : null,
          child: const Text('Cancel'),
        ),
      ),
    ],
  );

  // -------------------------------------------------------------- timeline

  bool get _showLane => c.showMelody || c.canMelody;

  // --------------------------------------------------------- quick changes

  /// The part the quick changes go to: the selection, else the part at
  /// the playhead (else the first one with kicks), which gets picked.
  bool _aim() {
    if (c.selection == null) {
      final at = c.partAt(_playheadBlock);
      final p = at != null && at.kicks
          ? at
          : c.parts.where((p) => p.kicks).firstOrNull;
      if (p == null) return false;
      c.selectPartAt(p.from);
    }
    return c.selectionHasKicks;
  }

  /// Makes [change] to the part (see [_aim]) and lets it be heard: live
  /// when it plays, else the part plays with the change.
  Future<void> _quick(void Function() change) async {
    if (!_aim()) {
      setState(() => _status = 'Pick a part with kicks first.');
      return;
    }
    change();
    if (player.playing || player.loading) return;
    if (!await _ensureRender()) return;
    await _wantLive();
    _liveTimer?.cancel();
    await _syncLiveNow();
    if (!mounted || player.playing) return;
    await _playSelection();
  }

  /// A kick of the picked part's style by its id; with Auto, what plays now
  /// where that is short enough to say.
  String _flavorName(String id) {
    if (refOfStyle(id) != null) return _styleName(id);
    if (id != kAutoFlavor) {
      return c.partFlavorChoices.firstWhere((f) => f.id == id).label;
    }
    final now = c.partFlavor == kAutoFlavor ? c.shownFlavors : const <String>[];
    return now.isEmpty || now.length > 2 ? 'Auto' : 'Auto (${now.join(', ')})';
  }

  // --------------------------------------------------------- the user's kicks

  /// A style, or a kick of the user's, in a list.
  String _styleName(String name) =>
      refOfStyle(name) == null ? name : 'Mine: ${c.ownLabel(name)}';

  void _setStyle(String v) => refOfStyle(v) == null
      ? c.setPartStyle(v.isEmpty ? null : v)
      : c.useMyKickOnPart(v);

  /// The kick of the part: one of its style's, or one of the user's in the
  /// rhythm of the part.
  String get _flavorNow => switch (c.shownRun.flavor) {
    final id? when refOfStyle(id) != null => id,
    _ => c.partFlavor,
  };

  List<String> _flavorIds(List<OwnChoice> mine) {
    final now = _flavorNow;
    final has = c.partFlavorChoices;
    // (A part that plays a kick of the user's in that kick's own rhythm has
    // no other ones.)
    final add = refOfStyle(c.shownRun.style) != null
        ? const <String>[]
        : [for (final x in mine) x.name];
    if (has.isEmpty && add.isEmpty && now == kAutoFlavor) return const [];
    return [
      if (has.isEmpty) kAutoFlavor else for (final f in has) f.id,
      ...add,
      if (now != kAutoFlavor &&
          !add.contains(now) &&
          has.every((f) => f.id != now))
        now,
    ];
  }

  String _flavorHelp(List<FlavorChoice> flavors, String id) =>
      refOfStyle(id) != null
      ? 'Your own kick, in the rhythm of this part.'
      : flavors.where((f) => f.id == id).firstOrNull?.help ??
            'Auto: the kick of its style.';

  void _setFlavor(String v) => refOfStyle(v) == null
      ? c.setPartFlavor(v)
      : c.useMyKickOnPart(v, rhythmHere: true);

  static const _whyNoMine =
      'Your own kicks play where the app makes the kicks. This edit plays '
      'recorded ones: pick another kick sound for it first.';

  Widget _linkButton(
    String label,
    IconData? icon,
    String tip,
    VoidCallback? f, {
    required String key,
  }) => Tooltip(
    message: tip,
    child: Button(
      key: ValueKey(key),
      onPressed: f,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[ButtonIcon(icon), const SizedBox(width: 6)],
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
        ],
      ),
    ),
  );

  Widget _mineButton(String label, String tip, String key, VoidCallback f) =>
      Tooltip(
        message: c.canOwnKicks ? tip : _whyNoMine,
        child: Button(
          key: ValueKey(key),
          onPressed: c.canOwnKicks && !z.busy ? f : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon3D('drum', size: 18),
              const SizedBox(width: 6),
              Text(label),
            ],
          ),
        ),
      );

  Widget _minePartButton() => _mineButton(
    'My kicks',
    'This part plays a kick you made',
    'zaag-part-mine',
    _useMineOnPart,
  );

  Future<void> _useMineOnPart() async {
    if (!_aim()) {
      _tell('Pick a part with kicks first.');
      return;
    }
    final first = c.firstKickHere;
    final pick = await pickMyKick(
      context,
      c,
      part: true,
      onHear: (d, _) {
        if (first != null) _hearHit(c.hitWith(first, d, itsLength: true));
      },
      onDesigner: () => _openDesigner(),
    );
    if (pick == null || !mounted) return;
    await _quick(() => c.useMyKickOnPart(pick.name, rhythmHere: !pick.asMade));
  }

  Future<void> _useMine() async {
    final k = c.selectedKicks.firstOrNull;
    if (k == null) return;
    final pick = await pickMyKick(
      context,
      c,
      part: false,
      onHear: (d, whole) => _hearHit(c.hitWith(k, d, itsLength: whole)),
      onDesigner: () => _openDesigner(),
    );
    if (pick == null || !mounted) return;
    c.useMyKick(pick.kick, itsLength: pick.asMade);
    _hearSelected();
  }

  /// Shows [kick] in the kick designer (null: what is open there).
  Future<void> _openDesigner([KickDesign? kick]) => KickDesigner.open(kick);

  /// Which kick of the user's it is, and what can be done with it.
  /// [name]: the kick or collection; [kick]: the one of it that plays (null:
  /// all of it).
  List<Widget> _ownTools(String name, OwnKickAt? kick) {
    final state = c.stateOf(name);
    final shown = kick?.kick ?? c.mainKickOf(name);
    if (shown == null) return const [];
    final id = kick == null ? 'part' : 'kick';
    return [
      Tooltip(
        message: 'Your own kick. Click to open it in the Kick designer.',
        child: Button(
          key: ValueKey('zaag-$id-open'),
          onPressed: () => _openDesigner(c.kickToOpen(shown)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KickThumb(shown, width: 44, height: 18),
              const SizedBox(width: 8),
              Flexible(
                child: Text(c.ownLabel(name), overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
      ),
      if (state == OwnState.onlyHere)
        _linkButton(
          'Keep it in Mine',
          FluentIcons.heart,
          'Only this edit has it. Keep it with your saved kicks, so you can '
              'use it in other songs too.',
          () => c.keepInMine(name),
          key: 'zaag-$id-keep-mine',
        ),
      if (state == OwnState.changed)
        _linkButton(
          'Use the new one',
          FluentIcons.refresh,
          'You changed this kick since. The edit still plays the one from '
              'before; click to let it play the new one everywhere.',
          () {
            c.useNewVersion(name);
            if (kick != null) _hearSelected();
          },
          key: 'zaag-$id-renew',
        ),
    ];
  }

  /// What the selected kicks can do with the user's own ones, and the gallop
  /// of a long one.
  List<Widget> _mineControls(List<PlanKick> sel) {
    final own = c.selectedOwn;
    final long = sel.where(c.canGallop).firstOrNull;
    final gallop = long == null ? null : c.gallopOf(long) ?? Gallop.own;
    return [
      if (sel.isNotEmpty)
        _mineButton(
          'Use my kick',
          'The picked ${sel.length == 1 ? 'kick plays' : 'kicks play'} one '
              'you made',
          'zaag-kick-mine',
          _useMine,
        ),
      if (own != null) ..._ownTools(own.style, own),
      if (c.canGiveBack)
        _linkButton(
          sel.length == 1
              ? 'Give it back its own kick'
              : 'Give them back their own kicks',
          FluentIcons.undo,
          'It plays the kick it had before yours again',
          () {
            c.giveBackKicks();
            _hearSelected();
          },
          key: 'zaag-kick-giveback',
        ),
      if (gallop != null)
        Tooltip(
          message: 'How the picked long kick gallops',
          child: SizedBox(
            width: 172,
            child: ComboBox<Gallop>(
              key: const ValueKey('zaag-kick-gallop'),
              isExpanded: true,
              value: gallop,
              items: [
                for (final g in Gallop.values)
                  ComboBoxItem(
                    value: g,
                    child: Text(
                      'Gallop: ${g.label.toLowerCase()}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (g) {
                if (g == null) return;
                c.setKickGallop(g);
                _hearSelected();
              },
            ),
          ),
        ),
    ];
  }

  Widget _timeline() => LayoutBuilder(
    builder: (context, box) {
      final dur = math.max(1.0, c.a.duration);
      final vw = box.maxWidth;
      final pps = vw / dur * zoom;
      _pxPerSec = pps;
      _viewW = vw;
      final g = TimelineGeometry(pps, c.starts, dur);
      final contentW = math.max(vw, dur * pps);
      return Listener(
        onPointerDown: (_) => _focus.requestFocus(),
        onPointerSignal: (e) {
          if (e is! PointerScrollEvent) return;
          // (The wheel changes kicks only when one is selected; else it
          // scrolls.)
          if (_fxHint.value != null &&
              c.hitSel.contains(_fxHint.value!.tick) &&
              !_kickDragging &&
              c.ready &&
              !z.busy &&
              e.scrollDelta.dy != 0) {
            // A kick is held down: the wheel changes its effect.
            GestureBinding.instance.pointerSignalResolver.register(
              e,
              (_) => _fxScroll(e.scrollDelta.dy < 0 ? 1 : -1),
            );
            return;
          }
          if (HardwareKeyboard.instance.isAltPressed &&
              c.hasKickSelection &&
              c.ready &&
              !z.busy &&
              e.scrollDelta.dy != 0) {
            // Alt+wheel: the selected kicks a 16th longer or shorter.
            GestureBinding.instance.pointerSignalResolver.register(e, (_) {
              if (!c.hasKickSelection) return;
              _stretch(
                (e.scrollDelta.dy < 0 ? 1 : -1) *
                    ZaagEditorController.sixteenth,
              );
            });
          } else if (HardwareKeyboard.instance.isControlPressed) {
            GestureBinding.instance.pointerSignalResolver.register(e, (_) {
              final t = (_scroll.offset + e.localPosition.dx) / pps;
              _zoomTo(e.scrollDelta.dy < 0 ? zoom * 2 : zoom / 2, t, vw);
            });
          } else {
            _userScrolled = DateTime.now();
          }
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n is UserScrollNotification ||
                (n is ScrollUpdateNotification && n.dragDetails != null)) {
              _userScrolled = DateTime.now();
            }
            return false;
          },
          child: ScrollConfiguration(
            // (The small picture of the song under it is its scroll bar.)
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              physics: const ClampingScrollPhysics(),
              child: SizedBox(
                width: contentW,
                height: TimelineLanes.height,
                child: Stack(
                  children: [
                    Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: contentW,
                        height: TimelineLanes.height,
                        child: FlyoutTarget(
                          controller: _menu,
                          child: MouseRegion(
                            cursor:
                                _edgeHover ||
                                    _endHover ||
                                    _endGrab != null ||
                                    _startGrab
                                ? SystemMouseCursors.resizeColumn
                                : _kickDragging
                                ? SystemMouseCursors.grabbing
                                : _kickHover
                                ? SystemMouseCursors.click
                                : MouseCursor.defer,
                            onHover: (e) => _hover(g, e.localPosition),
                            onExit: (_) {
                              if (_edgeHover) {
                                setState(() => _edgeHover = false);
                              }
                              if (_kickHover) {
                                setState(() => _kickHover = false);
                              }
                              if (_endHover) setState(() => _endHover = false);
                              _kickUi.value = _kickUi.value.copyWith(hover: -1);
                            },
                            child: Listener(
                              onPointerDown: (e) {
                                _pressTime = e.timeStamp;
                                _kickDown(g, e);
                              },
                              onPointerMove: (e) => _kickMove(g, e),
                              onPointerUp: (e) => _kickUp(g, e),
                              onPointerCancel: (_) => _kickReset(),
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                // The drag starts where the button went down (an
                                // edge is grabbed exactly there).
                                dragStartBehavior: DragStartBehavior.down,
                                onTapUp: (d) => _tap(g, d.localPosition),
                                onSecondaryTapUp: (d) => _contextMenu(g, d),
                                onHorizontalDragStart: (d) =>
                                    _dragStart(g, d.localPosition),
                                onHorizontalDragUpdate: (d) =>
                                    _dragUpdate(g, d.localPosition),
                                onHorizontalDragEnd: (_) => _dragEnd(),
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    key: const ValueKey('zaag-timeline'),
                                    painter: TimelinePainter(
                                      c,
                                      g,
                                      voice: _voiceLevels,
                                      track: _track,
                                      hearingPrevious: player.hearingPrevious,
                                      rulerBars: _rulerBars,
                                    ),
                                    foregroundPainter: _OverlayPainter(
                                      c,
                                      g,
                                      playhead,
                                      _flash,
                                      loop: player.loop,
                                      edge: _edgeGhost,
                                      part: _partGhost,
                                      kickUi: _kickUi,
                                      fx: _fxHint,
                                      blink: _blink,
                                      piano: _piano,
                                      waiting: _waitingRow,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_showLane)
                      Positioned(
                        left: 0,
                        top: TimelineLanes.melodyTop,
                        width: contentW,
                        height: MelodyLane.height,
                        // (A click in it gives the editor the keys.)
                        child: Listener(
                          onPointerDown: (_) {
                            _focus.requestFocus();
                            if (_track != StudioTrack.melody) {
                              _set(() => _track = StudioTrack.melody);
                            }
                          },
                          child: CustomPaint(
                            foregroundPainter: MelodyGhosts(
                              _piano,
                              c,
                              _pxPerSec,
                            ),
                            child: MelodyLane(
                              c: c,
                              pxPerSec: _pxPerSec,
                              playhead: playhead,
                              onHear: _hearNote,
                              enabled: !z.busy,
                            ),
                          ),
                        ),
                      ),
                    ..._studioRows(g, contentW),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  static const _maxZoom = 64.0;

  /// Zooms so the selection (or the part at the playhead) fills about 90%
  /// of the view, with a little room before it.
  void _zoomToSelection() {
    var s = c.selection;
    if (s == null) {
      final p = c.partAt(blockAt(c.starts, playhead.value));
      if (p == null) return;
      s = (p.from, p.to);
    }
    final t0 = c.blockStart(s.$1), t1 = c.blockEnd(s.$2 - 1);
    final dur = math.max(1.0, c.a.duration);
    if (t1 <= t0) return;
    final next = (0.9 * dur / (t1 - t0)).clamp(1.0, _maxZoom);
    setState(() => zoom = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final x = t0 * _pxPerSec - 0.05 * _viewW;
      _userScrolled = DateTime.now(); // don't let the playhead pull away
      _scroll.jumpTo(x.clamp(0, _scroll.position.maxScrollExtent));
    });
  }

  /// Moves the playhead to [t] and scrolls it into view.
  void _seekShown(double t) {
    _seek(t);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final x = t * _pxPerSec - 0.5 * _viewW;
      _scroll.jumpTo(x.clamp(0, _scroll.position.maxScrollExtent));
    });
    setState(() {});
  }

  void _zoomTo(double next, double keepT, double vw) {
    final zNew = next.clamp(1.0, _maxZoom);
    if (zNew == zoom) return;
    final screenX =
        keepT * _pxPerSec - (_scroll.hasClients ? _scroll.offset : 0);
    setState(() => zoom = zNew);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final x = keepT * _pxPerSec - screenX;
      _scroll.jumpTo(x.clamp(0, _scroll.position.maxScrollExtent));
    });
  }

  void _zoomCenter(double next) {
    final off = _scroll.hasClients ? _scroll.offset : 0;
    final t = (off + _viewW / 2) / _pxPerSec;
    _zoomTo(next, t, _viewW);
  }

  void _tap(TimelineGeometry g, Offset p) {
    if (_piano.busy) return;
    if (_suppressTap) {
      _suppressTap = false;
      return;
    }
    final lane = TimelineGeometry.laneAt(p.dy);
    if (KickDesignerLink.placing.value case final u? when _place(u, g, p)) {
      return;
    }
    if (lane == TimelineLane.parts) {
      final b = g.blockAtX(p.dx);
      final s = c.selection;
      if (HardwareKeyboard.instance.isShiftPressed && s != null) {
        c.selectRange(b < s.$1 ? s.$2 - 1 : s.$1, b);
      } else {
        c.selectPartAt(b);
        final part = c.selectedPart;
        if (part != null && _tool == EditTool.cut && !z.busy) {
          // (At the nearest place where 4 bars begin.)
          final t = g.xToTime(p.dx);
          final late = t - c.blockStart(b) > c.blockEnd(b) - t;
          c.splitPart(part, late ? b + 1 : b);
        } else if (_tool == EditTool.hear) {
          _playSelection();
        }
      }
    } else if (lane == TimelineLane.kicks) {
      _track = StudioTrack.kicks;
      _tapKicks(g, p);
    } else if (lane == TimelineLane.vocals || lane == TimelineLane.extra) {
      _track = lane == TimelineLane.vocals
          ? StudioTrack.vocals
          : StudioTrack.extra;
      c.clearKickSelection();
      c.selectPartAt(g.blockAtX(p.dx));
      _seek(g.xToTime(p.dx));
    } else if (lane != TimelineLane.none) {
      // An empty spot: nothing selected any more.
      if (lane == TimelineLane.wave) _track = StudioTrack.song;
      c.clearAllSelection();
      _seek(g.xToTime(p.dx));
    }
  }

  /// Whether a kick that comes from the designer for one kick is as long as it
  /// was made there, or as long as the kick in the edit.
  bool _placeWhole = false;

  /// Said over the timeline after a click that was beside the place.
  String? _placeMiss;

  void _placeAgain(String s) => setState(() => _placeMiss = s);

  /// What waits to be put into the edit, over the timeline.
  Widget _placeBar(KickUse u) {
    final one = u.way == KickUseWay.one, can = c.canOwnKicks;
    final kick = u.use.defs.first;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        key: const ValueKey('zaag-placing'),
        padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
        decoration: BoxDecoration(
          color: const Color(0x38FF3D9A),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFFF8BE0), width: 1.5),
        ),
        child: Row(
          children: [
            KickThumb(kick, width: 62, height: 30),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                !can
                    ? _whyNoMine
                    : _placeMiss != null
                    ? _placeMiss!
                    : one
                    ? 'Click a kick in the Kicks row: it turns into '
                          '${u.name}.'
                    : 'Click a part under Song parts: it plays ${u.name}.',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.enabledText,
                ),
              ),
            ),
            if (one && can)
              for (final whole in const [false, true])
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: ToggleButton(
                    key: ValueKey('zaag-placing-${whole ? 'whole' : 'here'}'),
                    checked: _placeWhole == whole,
                    onChanged: (_) => setState(() => _placeWhole = whole),
                    child: Text(
                      whole
                          ? 'The whole kick (${beatsText(kick.beats)})'
                          : 'As long as it is here',
                    ),
                  ),
                ),
            const SizedBox(width: 10),
            Button(
              key: const ValueKey('zaag-placing-no'),
              onPressed: () => KickDesignerLink.placing.value = null,
              child: const Text('Not now'),
            ),
          ],
        ),
      ),
    );
  }

  /// A click while [u] waits for its place: puts it there. false: that was no
  /// place for it, and the click is one like any other.
  bool _place(KickUse u, TimelineGeometry g, Offset p) {
    if (!c.canOwnKicks || z.busy) return false;
    final lane = TimelineGeometry.laneAt(p.dy);
    if (u.way == KickUseWay.one) {
      if (lane != TimelineLane.kicks) {
        _placeAgain('A little lower: click a kick in the row at the bottom.');
        return false;
      }
      final i = kickIndexAt(c, g, p);
      if (i == null) {
        _placeAgain('Right on one of the kicks, please.');
        return true;
      }
      c.selectKick(c.kicks[i].tick);
      c.useMyKick(u.use.defs.first, itsLength: _placeWhole);
      _hearSelected();
    } else {
      if (lane != TimelineLane.parts) {
        _placeAgain('A little higher: click a part in the row at the top.');
        return false;
      }
      c.selectPartAt(g.blockAtX(p.dx));
      if (c.firstKickHere == null) {
        _placeAgain('This part has no kicks. Click one with kicks.');
        return true;
      }
      unawaited(_quick(() => c.useMyKickOnPart(ownStyleName(u.use.ref))));
    }
    KickDesignerLink.placing.value = null;
    return true;
  }

  /// A click in the kicks row: on a kick, select it (Ctrl: add or take
  /// out, Shift: the run from the last one) and hear it; on a deleted
  /// kick's ghost, select it; elsewhere, move the playhead there (a
  /// double-click adds a kick).
  void _tapKicks(TimelineGeometry g, Offset p) {
    final kb = HardwareKeyboard.instance;
    final i = kickIndexAt(c, g, p);
    if (i != null && _useTool(c.kicks[i], g.xToTime(p.dx))) return;
    if (i == null && _tool == EditTool.draw) {
      _addKick(g, p);
      return;
    }
    if (i != null) {
      final k = c.kicks[i];
      c.selectKick(
        k.tick,
        toggle: kb.isControlPressed,
        range: kb.isShiftPressed,
      );
      if (c.hitSel.contains(k.tick)) _hear(k);
      return;
    }
    final ghost = ghostAt(c, g, p);
    if (ghost != null) {
      c.selectKick(ghost.tick, toggle: kb.isControlPressed);
      return;
    }
    final last = _lastEmptyAt;
    if (last != null &&
        (_pressTime - _lastEmptyTap).inMilliseconds < 450 &&
        (last - p).distance < 10) {
      _lastEmptyAt = null;
      _addKick(g, p);
      return;
    }
    _lastEmptyTap = _pressTime;
    _lastEmptyAt = p;
    c.clearAllSelection();
    _seek(g.xToTime(p.dx));
  }

  /// A kick where the row was clicked, on the note it was clicked at.
  void _addKick(TimelineGeometry g, Offset p) {
    final note = ((TimelineLanes.kickRoot - p.dy) / TimelineLanes.semiPx)
        .round();
    if (c.addKickAt(
      g.xToTime(p.dx),
      free: HardwareKeyboard.instance.isAltPressed,
    )) {
      // Up or down from the bar's note where it was clicked.
      final k = c.selectedKicks.firstOrNull;
      if (k != null) {
        // (One that keeps its pitch does so wherever it was clicked.)
        final d = k.keeps ? 0 : note - k.at;
        if (d != 0) c.nudgeKickNoteBy(c.snapSemi(k, d));
        final again = c.selectedKicks.firstOrNull;
        if (again != null) _hear(again);
      }
    }
  }

  /// What the tool in hand does to kick [k], clicked at [t] seconds; false:
  /// it picks it as usual.
  bool _useTool(PlanKick k, double t) {
    switch (_tool) {
      case EditTool.erase:
        c.selectKick(k.tick);
        c.deleteKicks();
      case EditTool.hear:
        _hear(k);
      case EditTool.cut:
        c.splitKickAt(k.tick, kickPosOf(c.a, t), snap: _snapTo);
      case EditTool.pick || EditTool.draw || EditTool.stretch:
        return false;
    }
    return true;
  }

  /// The part edge under [p] (within 6 px, in the parts row), or null.
  int? _edgeAt(TimelineGeometry g, Offset p) {
    if (TimelineGeometry.laneAt(p.dy) != TimelineLane.parts) return null;
    return c.boundaryNear(g.xToTime(p.dx), 6 / g.pxPerSec);
  }

  void _hover(TimelineGeometry g, Offset p) {
    // The pointer moves with no button down: no kick is held any more (a
    // release that was missed must not leave the wheel changing it).
    if (_pressTick != null || _fxHint.value != null) _kickReset();
    final on = _edgeAt(g, p) != null;
    if (on != _edgeHover) setState(() => _edgeHover = on);
    final i = TimelineGeometry.laneAt(p.dy) == TimelineLane.kicks
        ? kickIndexAt(c, g, p)
        : null;
    final over = i != null;
    if (over != _kickHover) setState(() => _kickHover = over);
    final end = kickEndAt(c, g, p) != null || kickStartAt(c, g, p) != null;
    if (end != _endHover) setState(() => _endHover = end);
    final ui = _kickUi.value;
    if ((i ?? -1) != ui.hover) {
      _kickUi.value = ui.copyWith(
        hover: i ?? -1,
        tip: i == null ? null : c.kickInfo(c.kicks[i]),
      );
    }
  }

  // ------------------------------------------------- kick drags and boxes

  double get _pxPerBeat => _pxPerSec * c.a.beatSec;

  void _kickDown(TimelineGeometry g, PointerDownEvent e) {
    // (A drag whose release was no tap must not eat the next click.)
    _suppressTap = false;
    _kickReset();
    if (e.buttons != kPrimaryButton || _piano.busy) return;
    final p = e.localPosition;
    if (TimelineGeometry.laneAt(p.dy) != TimelineLane.kicks) return;
    if (_tool == EditTool.erase ||
        _tool == EditTool.hear ||
        _tool == EditTool.cut) {
      return; // (A click does it: see [_useTool].)
    }
    final start = kickStartAt(c, g, p);
    final end = start == null ? kickEndAt(c, g, p) : null;
    final i = start ?? end ?? kickIndexAt(c, g, p);
    _startGrab = start != null;
    if (start != null) {
      // (Its start is dragged: see [_kickMove].)
    } else if (end != null) {
      final h = c.kicks[end].hit;
      _endGrab = p.dx - g.timeToX(h.hold == null ? h.t : h.t + h.maxLen);
    } else if (i != null &&
        (HardwareKeyboard.instance.isShiftPressed ||
            _tool == EditTool.stretch)) {
      // Shift, or the tool for it: a drag anywhere on the kick makes it longer or shorter.
      final k = c.kicks[i];
      _endGrab = p.dx - g.timeToX(k.hit.t) - c.lengthOf(k) * _pxPerBeat;
    }
    if (i != null) {
      _pressTick = c.kicks[i].tick;
      _pressAt = p;
      if (start == null &&
          end == null &&
          _endGrab == null &&
          c.hitSel.contains(_pressTick)) {
        _fxHint.value = FxHint(_pressTick!);
        _blink.repeat(reverse: true);
      }
    } else if (ghostAt(c, g, p) == null) {
      _boxFrom = p;
      final kb = HardwareKeyboard.instance;
      _boxAdd = kb.isControlPressed || kb.isShiftPressed;
    }
  }

  /// Beats a kick drag of [dx] px moves (on the 16th grid unless Alt).
  double _dragBeats(double dx) {
    final raw = dx / math.max(1e-6, _pxPerBeat);
    if (HardwareKeyboard.instance.isAltPressed) {
      return (raw * kTicksPerBeat).round() / kTicksPerBeat;
    }
    if (_snapTo <= 0) return (raw * kTicksPerBeat).round() / kTicksPerBeat;
    return (raw / _snapTo).round() * _snapTo;
  }

  /// Beats kick [k] gets longer with its right end dragged to [p].
  double _endBeats(TimelineGeometry g, PlanKick k, Offset p) =>
      (p.dx - _endGrab! - g.timeToX(k.hit.t)) / math.max(1e-6, _pxPerBeat) -
      c.lengthOf(k);

  void _kickMove(TimelineGeometry g, PointerMoveEvent e) {
    final at = _pressAt, box = _boxFrom;
    final p = e.localPosition;
    if (at != null) {
      if (!_kickDragging && (p - at).distance < 4) return;
      if (!_kickDragging) {
        _kickDragging = true;
        _fxOff();
        final t = _pressTick!;
        // Dragging a kick outside the selection takes it alone.
        if (!c.hitSel.contains(t)) c.selectKick(t);
        setState(() {});
      }
      final k = c.kickAt(_pressTick!);
      if (k == null) return;
      if (_startGrab) {
        final d = c.trimmedStart(
          k,
          (p.dx - at.dx) / math.max(1e-6, _pxPerBeat),
        );
        _kickUi.value = _kickUi.value.copyWith(
          hover: -1,
          trim: d,
          dragLabel: ZaagEditorController.beatsLabel(c.lengthOf(k) - d),
        );
        return;
      }
      if (_endGrab != null) {
        final len = c.resizedLength(k, _endBeats(g, k, p));
        _kickUi.value = _kickUi.value.copyWith(
          hover: -1,
          stretch: len - c.lengthOf(k),
          dragLabel: ZaagEditorController.beatsLabel(len),
        );
        return;
      }
      final beats = _dragBeats(p.dx - at.dx);
      final semi = c.snapSemi(
        k,
        ((at.dy - p.dy) / TimelineLanes.semiPx).round(),
      );
      final note = c.noteName(k, by: semi);
      _kickUi.value = _kickUi.value.copyWith(
        hover: -1,
        drag: Offset(beats * _pxPerBeat, -semi * TimelineLanes.semiPx),
        dragLabel:
            '$note'
            '${semi == 0 ? '' : ' (${semi > 0 ? '+' : ''}$semi st)'}'
            '${beats == 0 ? '' : ' · ${beats > 0 ? '+' : '−'}${_beatsLabel(beats.abs())}'}',
      );
    } else if (box != null) {
      if (!_boxing && (p - box).distance < 4) return;
      _boxing = true;
      _kickUi.value = _kickUi.value.copyWith(
        hover: -1,
        box: Rect.fromPoints(box, p),
      );
    }
  }

  static String _beatsLabel(double b) {
    final six = (b * 4).round();
    if ((b * 4 - six).abs() > 1e-6) return '${b.toStringAsFixed(2)} beats';
    if (six % 16 == 0) return '${six ~/ 16} bar${six == 16 ? '' : 's'}';
    if (six % 4 == 0) return '${six ~/ 4} beat${six == 4 ? '' : 's'}';
    return '$six/16';
  }

  void _kickUp(TimelineGeometry g, PointerUpEvent e) {
    if (_kickDragging && _startGrab) {
      _suppressTap = true;
      final at = _pressAt!;
      c.trimKickStart(
        (e.localPosition.dx - at.dx) / math.max(1e-6, _pxPerBeat),
      );
      _hearSelected();
    } else if (_kickDragging && _endGrab != null) {
      _suppressTap = true;
      final k = c.kickAt(_pressTick!);
      if (k != null) {
        _stretch(
          c.resizedLength(k, _endBeats(g, k, e.localPosition)) - c.lengthOf(k),
        );
      }
    } else if (_kickDragging) {
      _suppressTap = true;
      final d = _kickUi.value.drag ?? Offset.zero;
      final at = _pressAt!;
      final k = c.kickAt(_pressTick!);
      final beats = _dragBeats(e.localPosition.dx - at.dx);
      final raw = ((at.dy - e.localPosition.dy) / TimelineLanes.semiPx).round();
      if (k != null && (beats != 0 || d.dy != 0)) {
        // The pressed kick's snapped move, the same number of semitones for
        // every selected kick.
        c.moveKicks(beats, raw);
        final moved = c.selectedKicks.firstOrNull;
        if (moved != null) _hear(moved);
      }
    } else if (_boxing) {
      _suppressTap = true;
      final r = _kickUi.value.box;
      if (r != null) {
        c.selectKicks([
          for (final k in c.kicks)
            if (r.contains(
              Offset(g.timeToX(k.hit.t), kickRect(c, g, k).center.dy),
            ))
              k.tick,
        ], add: _boxAdd);
      }
    }
    _kickReset();
  }

  void _fxOff() {
    if (_fxHint.value != null) _fxHint.value = null;
    if (_blink.isAnimating) _blink.stop();
  }

  /// The wheel turned while a kick is held down: its effect steps on.
  void _fxScroll(int dir) {
    final tick = _pressTick;
    if (tick == null) return;
    if (!c.hitSel.contains(tick)) c.selectKick(tick);
    final label = c.nudgeKickFx(dir);
    if (label == null) return;
    _suppressTap = true;
    _fxHint.value = FxHint(tick, label: label, dir: dir);
    _hearSelected();
  }

  void _kickReset() {
    _fxOff();
    final was = _kickDragging;
    _pressTick = null;
    _pressAt = null;
    _boxFrom = null;
    _kickDragging = false;
    _endGrab = null;
    _startGrab = false;
    _boxing = false;
    final ui = _kickUi.value;
    if (ui.drag != null ||
        ui.box != null ||
        ui.stretch != null ||
        ui.trim != null) {
      _kickUi.value = ui.copyWith(
        trim: null,
        drag: null,
        box: null,
        dragLabel: null,
        stretch: null,
      );
    }
    if (was && mounted) setState(() {});
  }

  void _dragStart(TimelineGeometry g, Offset p) {
    // A kick drag or box in the kicks row is the Listener's.
    _dragIgnored =
        _piano.busy || // (nothing else happens in a recording)
        _pressTick != null ||
        _boxFrom != null ||
        TimelineGeometry.laneAt(p.dy) == TimelineLane.kicks;
    if (_dragIgnored) return;
    final edge = _edgeAt(g, p);
    if (edge != null) {
      _edgeGhost.value = (edge, edge);
    } else if (_partAtDrag(g, p) case final i?) {
      _partGhost.value = (i, i);
    } else if (TimelineGeometry.laneAt(p.dy) == TimelineLane.parts) {
      _dragAnchor = g.blockAtX(p.dx);
      c.selectRange(_dragAnchor!, _dragAnchor!);
    } else {
      _scrubbing = true;
      playhead.value = g.xToTime(p.dx);
    }
  }

  /// The part a drag from [p] moves: the picked one, with the Pick tool.
  int? _partAtDrag(TimelineGeometry g, Offset p) {
    if (TimelineGeometry.laneAt(p.dy) != TimelineLane.parts ||
        _tool != EditTool.pick ||
        z.busy ||
        !c.canMoveParts) {
      return null;
    }
    final part = c.selectedPart, b = g.blockAtX(p.dx);
    if (part == null || b < part.from || b >= part.to) return null;
    final i = c.parts.indexWhere((x) => x.from == part.from);
    return i < 0 ? null : i;
  }

  /// The place in the song a part dragged to [x] gets.
  int _partSlot(TimelineGeometry g, int from, double x) {
    var to = 0;
    for (final (i, q) in c.parts.indexed) {
      if (i == from) continue;
      final mid =
          (g.timeToX(c.blockStart(q.from)) + g.timeToX(c.blockEnd(q.to - 1))) /
          2;
      if (x > mid) to++;
    }
    return to;
  }

  /// Where a dragged edge lands: the block start nearest [x], in steps of
  /// 8 bars (4 with Alt), held back where a part would get too short.
  int _edgeTarget(TimelineGeometry g, int edge, double x) {
    final t = g.xToTime(x);
    var near = 0;
    for (var i = 0; i <= c.blocks; i++) {
      final s = i < c.blocks ? c.starts[i] : g.duration;
      if ((s - t).abs() < (c.blockStart(near) - t).abs()) near = i;
    }
    final step = HardwareKeyboard.instance.isAltPressed ? 1 : 2;
    var to = edge + ((near - edge) / step).round() * step;
    while (to != edge && !c.canMoveEdge(edge, to)) {
      to -= step * (to - edge).sign;
    }
    return to;
  }

  void _dragUpdate(TimelineGeometry g, Offset p) {
    if (_dragIgnored) return;
    if (_partGhost.value case (final from, _)?) {
      _partGhost.value = (from, _partSlot(g, from, p.dx));
      return;
    }
    final edge = _edgeGhost.value;
    final a = _dragAnchor;
    if (edge != null) {
      final to = _edgeTarget(g, edge.$1, p.dx);
      if (to != edge.$2) _edgeGhost.value = (edge.$1, to);
    } else if (a != null) {
      final b = g.blockAtX(p.dx);
      final s = c.selection;
      if (s == null || s != (math.min(a, b), math.max(a, b) + 1)) {
        c.selectRange(a, b);
      }
    } else if (_scrubbing) {
      playhead.value = g.xToTime(p.dx);
    }
  }

  void _dragEnd() {
    if (_dragIgnored) {
      _dragIgnored = false;
      return;
    }
    if (_partGhost.value case (final from, final to)?) {
      _partGhost.value = null;
      if (from != to) c.movePart(c.parts[from], to);
      return;
    }
    final edge = _edgeGhost.value;
    _edgeGhost.value = null;
    if (edge != null && edge.$1 != edge.$2) c.moveEdge(edge.$1, edge.$2);
    if (_scrubbing) _seek(playhead.value);
    _scrubbing = false;
    _dragAnchor = null;
  }

  /// Right-click on the parts row: what can be done with the part there.
  void _contextMenu(TimelineGeometry g, TapUpDetails d) {
    if (TimelineGeometry.laneAt(d.localPosition.dy) != TimelineLane.parts) {
      return;
    }
    final b = g.blockAtX(d.localPosition.dx);
    final s = c.selection;
    if (s == null || b < s.$1 || b >= s.$2) c.selectPartAt(b);
    final at = blockAt(c.starts, playhead.value);
    MenuFlyoutItem item(String text, String key, VoidCallback? f) =>
        MenuFlyoutItem(
          text: Text(text),
          trailing: key.isEmpty
              ? null
              : Text(
                  key,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.subtitleText,
                  ),
                ),
          onPressed: f,
        );
    _menu.showFlyout(
      position: d.globalPosition,
      barrierColor: const Color(0x00000000),
      builder: (_) => MenuFlyout(
        items: [
          item('Kicks', 'K', () => c.setKicks(true)),
          item('Break', 'N', () => c.setKicks(false)),
          const MenuFlyoutSeparator(),
          item(
            'Split with a break at the playhead',
            '',
            c.canSplitAt(at) ? () => c.splitWithBreak(at) : null,
          ),
          item(
            'Merge with next drop',
            '',
            c.canMergeWithNext ? c.mergeWithNext : null,
          ),
          const MenuFlyoutSeparator(),
          item('Copy', 'Ctrl+C', c.copySelection),
          item('Paste', 'Ctrl+V', c.canPaste ? c.pasteToSelection : null),
          const MenuFlyoutSeparator(),
          item('New idea', 'R', c.selectionHasKicks ? c.rerollSelection : null),
          item(
            'Let the app decide',
            'Delete',
            c.pinnedIn ? c.letAutoDecide : null,
          ),
          item('Loop', 'L', _toggleLoop),
        ],
      ),
    );
  }

  // ----------------------------------------------------------------- panel

  Widget _section(String s) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 6),
    child: Text(
      s,
      style: const TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
        color: AppColors.subtitleText,
      ),
    ),
  );

  /// A link's text: grey when it has nothing to do (the theme's own is
  /// almost the colour of the panel).
  TextStyle _linkStyle(bool on, {double? size}) =>
      TextStyle(fontSize: size, color: on ? null : const Color(0x66FFFFFF));

  Widget _pitchRow(int value, {required bool part}) {
    final root = c.a.key.root;
    final note = noteNames[((root + value) % 12 + 12) % 12];
    final total = part ? value : c.edits.pitch;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Tooltip(
              message: 'A semitone lower (−)',
              child: Button(
                onPressed: total > -12 ? () => c.nudgePitch(-1) : null,
                child: const SizedBox(
                  width: 22,
                  child: Center(child: Text('−')),
                ),
              ),
            ),
            SizedBox(
              width: 74,
              child: Center(
                child: Text(
                  _st(value),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            Tooltip(
              message: 'A semitone higher (+)',
              child: Button(
                onPressed: total < 12 ? () => c.nudgePitch(1) : null,
                child: const SizedBox(
                  width: 22,
                  child: Center(child: Text('+')),
                ),
              ),
            ),
            const SizedBox(width: 8),
            HyperlinkButton(
              onPressed: value != 0 ? c.resetPitch : null,
              child: Text('Reset', style: _linkStyle(value != 0)),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Kick note: $note (song: ${noteNames[root]})'
          '${z.options.melody != KickMelody.song
              ? ' · ${z.options.melody.label.toLowerCase()}'
              : z.options.followChords
              ? ' · follows the chords'
              : ''}'
          '${c.ownMetal ? ' · the metal keeps its own pitch' : ''}',
          style: const TextStyle(fontSize: 11, color: AppColors.subtitleText),
        ),
      ],
    );
  }

  /// What the user did with single kicks, in a line, and a way back.
  List<Widget> _kickSummary() {
    final k = c.kickCounts;
    final bits = [
      if (k.kept > 0) '${k.kept} kept',
      if (k.bad > 0) '${k.bad} marked bad',
      if (k.added > 0) '${k.added} added',
      if (k.deleted > 0) '${k.deleted} deleted',
      if (k.regen > 0) '${k.regen} bar${k.regen == 1 ? '' : 's'} regenerated',
    ];
    return [
      _section('SINGLE KICKS'),
      Text(
        bits.isEmpty
            ? 'No kick changed by hand yet. Click a kick in the Kicks row '
                  'of the timeline to hear it.'
            : bits.join(', '),
        style: const TextStyle(fontSize: 12, color: AppColors.subtitleText),
      ),
      if (bits.isNotEmpty)
        HyperlinkButton(
          onPressed: () => c.clearKickEdits(all: true),
          child: const Text(
            'Undo every kick change',
            style: TextStyle(fontSize: 11),
          ),
        ),
    ];
  }

  /// A labelled ComboBox for one setting of a kick part ([off]: values
  /// that can't be picked here).
  Widget _partCombo<T>(
    String label,
    T value,
    List<(T, String)> items,
    void Function(T) onChanged, {
    Set<T> off = const {},
    String offTip = '',
    Key? key,
  }) => Padding(
    key: key,
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        SizedBox(
          width: 64,
          child: Text(label, style: const TextStyle(fontSize: 12)),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: ComboBox<T>(
            isExpanded: true,
            value: value,
            items: [
              for (final (v, s) in items)
                ComboBoxItem<T>(
                  value: v,
                  enabled: !off.contains(v),
                  child: off.contains(v)
                      ? Tooltip(
                          message: offTip,
                          child: Text(s, overflow: TextOverflow.ellipsis),
                        )
                      : Text(s, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ),
      ],
    ),
  );

  /// "From the style" (-1) and every value of an enum, by index.
  List<(int, String)> _enumItems<T extends Enum>(
    List<T> values,
    String Function(T) label,
  ) => [(-1, 'From the style'), for (final v in values) (v.index, label(v))];

  List<Widget> _buildRows() {
    final now = c.autoBuild;
    return [
      _section('BUILD INTO THIS DROP'),
      _partCombo<BuildStyle>(
        'Build',
        c.shownBuild,
        [
          for (final b in BuildStyle.values)
            (
              b,
              b == BuildStyle.auto && now != null && now != BuildStyle.auto
                  ? 'Auto (now: ${now.label})'
                  : b.label,
            ),
        ],
        c.setBuild,
        off: c.selectionIsFirstDrop ? const {BuildStyle.dive} : const {},
        offTip: 'The first drop comes out of the quiet intro',
      ),
    ];
  }

  /// How the selected drop starts and how often its kicks stop or chop
  /// (Auto says what this take does). Follow the song has no structure
  /// for the take to place them in: the rows would do nothing, so a line
  /// says why instead.
  List<Widget> _dropStartRows() {
    const small = TextStyle(fontSize: 11, color: AppColors.subtitleText);
    final o = c.previewOptions();
    if (o.structure == Structure.off) {
      return [
        _section('HOW THIS DROP STARTS'),
        const Text(
          'Start and stops need a Structure other than Follow the song '
          '(Make it yours, Advanced).',
          style: small,
        ),
      ];
    }
    final max = c.maxStopCount;
    return [
      _section('HOW THIS DROP STARTS'),
      _partCombo<DropOpen>('Start', c.shownOpen, [
        (DropOpen.auto, 'Auto (now: ${c.autoOpen.label})'),
        for (final o in DropOpen.values)
          if (o != DropOpen.auto) (o, o.label),
      ], c.setOpen),
      _section('STOPS / CHOPS IN THIS DROP'),
      _partCombo<int>(
        'Stops',
        c.shownStopCount ?? -1,
        [
          (-1, 'Auto (now: ${c.autoStopCount})'),
          (0, 'None'),
          for (var n = 1; n <= 4; n++) (n, '$n'),
        ],
        (n) => c.setStopCount(n < 0 ? null : n),
        off: {for (var n = max + 1; n <= 4; n++) n},
        // Pauses off leaves no room at all, whatever the drop's length;
        // the Latin chops program chops the drop itself.
        offTip: o.pauses == Pauses.off
            ? 'Stops are off (Pauses is Off under Make it yours)'
            : c.dropChopsItself
            ? 'Latin chops chop this drop every 4th bar by themselves'
            : 'This drop is too short for more',
        key: const ValueKey('zaag-drop-stops'),
      ),
      // Randomize off places them the same every take: a new idea keeps
      // them.
      if (o.randomize != Randomize.off)
        const Text(
          'A new idea for this part also rolls a new start and new stops.',
          style: small,
        ),
    ];
  }

  // ------------------------------------------------------------- kick bar

  /// The kick actions under the timeline: keep, bad, clear, delete,
  /// Regenerate (section, song, follow exactly) and More; under them, what
  /// is selected or how to start.
  /// The effect menu for the selected kicks [sel].
  Widget _fxControl(List<PlanKick> sel) => Tooltip(
    message:
        'How the picked kick sounds: darker, muffled, thin and so on. '
        'Also: hold the kick down with the left mouse button and turn the '
        'wheel.',
    child: DropDownButton(
      key: const ValueKey('zaag-kick-fx'),
      disabled: sel.isEmpty,
      title: _menuTitle(
        sel.isEmpty ? 'Effect' : 'Effect: ${c.fxLabel(sel.first)}',
      ),
      items: [
        for (final fx in sel.isEmpty ? kKickFx : c.fxFor(sel.first))
          MenuFlyoutItem(
            text: Text('${fx.label} · ${fx.help}'),
            onPressed: () {
              c.setKickFx(fx);
              _hearSelected();
            },
          ),
      ],
    ),
  );

  /// Quieter and Louder for the selected kicks [sel].
  List<Widget> _levelControls(List<PlanKick> sel) => [
    for (final d in const [-1, 1])
      Tooltip(
        message: d < 0
            ? 'Selected kicks quieter (2 dB a press)'
            : 'Selected kicks louder (2 dB a press)',
        child: Button(
          key: ValueKey('zaag-kick-${d < 0 ? 'quieter' : 'louder'}'),
          onPressed: sel.isEmpty ? null : () => c.nudgeKickLevel(d),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(d < 0 ? FluentIcons.volume1 : FluentIcons.volume3, size: 12),
              const SizedBox(width: 6),
              Text(d < 0 ? 'Quieter' : 'Louder'),
            ],
          ),
        ),
      ),
  ];

  /// Shorter, Longer and the length menu for the selected kicks [sel].
  List<Widget> _lenControls(List<PlanKick> sel) => [
    for (final d in const [-1, 1])
      Tooltip(
        message: _Keys.longer.tip(
          d < 0
              ? 'Selected kicks a 16th shorter'
              : 'Selected kicks a 16th longer: past half a beat a '
                    'kick holds its note (a long kick)',
        ),
        child: Button(
          key: ValueKey('zaag-kick-${d < 0 ? 'shorter' : 'longer'}'),
          onPressed: sel.isEmpty
              ? null
              : () => _stretch(d * ZaagEditorController.sixteenth),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(d < 0 ? FluentIcons.remove : FluentIcons.add, size: 12),
              const SizedBox(width: 6),
              Text(d < 0 ? 'Shorter' : 'Longer'),
            ],
          ),
        ),
      ),
    Tooltip(
      message:
          'Give the selected kicks a length in one click. Past half '
          'a beat a kick holds its note (a long kick); kicks under '
          'it are taken out.',
      child: DropDownButton(
        key: const ValueKey('zaag-kick-length'),
        disabled: sel.isEmpty,
        title: _menuTitle(
          sel.isEmpty
              ? 'Length'
              : 'Length: ${ZaagEditorController.beatsLabel(c.lengthOf(sel.first))}',
        ),
        items: [
          for (final (label, beats) in const [
            ('Quarter beat (short)', 0.25),
            ('Half a beat', 0.5),
            ('1 beat', 1.0),
            ('2 beats', 2.0),
            ('1 bar', 4.0),
            ('2 bars', 8.0),
          ])
            MenuFlyoutItem(
              text: Text(label),
              onPressed: () {
                c.resizeKicks(0, to: beats);
                _hearSelected();
              },
            ),
          const MenuFlyoutSeparator(),
          MenuFlyoutItem(
            text: const Text('Up to the next kick'),
            onPressed: () {
              c.resizeKicks(0, fill: true);
              _hearSelected();
            },
          ),
        ],
      ),
    ),
  ];

  /// The editor's own volume (not the file's): live while dragged, saved
  /// when let go.
  Widget _volume() {
    final v = player.volume;
    final icon = v <= 0
        ? FluentIcons.volume0
        : v < 0.34
        ? FluentIcons.volume1
        : v < 0.67
        ? FluentIcons.volume2
        : FluentIcons.volume3;
    return Tooltip(
      message:
          'Editor volume: how loud it plays here (the saved file does not '
          'change)',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14),
          SizedBox(
            width: 110,
            child: Slider(
              key: const ValueKey('zaag-volume'),
              value: (v * 100).roundToDouble(),
              min: 0,
              max: 100,
              onChanged: (x) {
                player.setVolume(x / 100, apply: false);
                setState(() {});
              },
              onChangeEnd: (x) {
                player.setVolume(x / 100);
                z.editorVolume = x / 100;
                z.save();
              },
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 34,
            child: Text(
              '${(v * 100).round()}%',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ bottom bar

  /// "New | Before": the latest render or the one before the last remake.
  Widget _abToggle() {
    final can = _canCompare && !player.loading;
    final before = player.hearingPrevious;
    Widget side(String label, bool prev) => ToggleButton(
      checked: can && before == prev,
      onChanged: can
          ? (_) {
              if (before != prev) _toggleAB();
            }
          : null,
      child: Text(label),
    );
    return Tooltip(
      message: _Keys.ab.tip(
        can
            ? 'Compare with the version you played before saving, at '
                  'the same spot'
            : 'After Save song: compare it with the version before',
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [side('New', false), side('Before', true)],
      ),
    );
  }

  /// Versions of the edit: keep this one, go back to another.
  Widget _versions() {
    final list = z.versions.of(c.edits);
    return Tooltip(
      message:
          'Keep the edit as it is now under a name, try something else, '
          'and go back to it whenever you like.',
      child: DropDownButton(
        key: const ValueKey('zaag-versions'),
        title: Text(list.isEmpty ? 'Versions' : 'Versions (${list.length})'),
        items: [
          MenuFlyoutItem(
            leading: const ButtonIcon(FluentIcons.save),
            text: const Text('Keep this version'),
            onPressed: () {
              final v = z.versions.add(
                c.edits,
                DateTime.now(),
                kicks: c.keptKicks,
              );
              _tell('Kept as ${v.name}. Find it under Versions.');
            },
          ),
          if (list.isNotEmpty) const MenuFlyoutSeparator(),
          for (final v in list)
            MenuFlyoutItem(
              leading: const ButtonIcon(FluentIcons.history),
              text: Text('Go to ${v.label}'),
              onPressed: () => c.goToVersion(v),
            ),
          if (list.isNotEmpty) ...[
            const MenuFlyoutSeparator(),
            MenuFlyoutSubItem(
              text: const Text('Throw one away'),
              items: (context) => [
                for (final v in list)
                  MenuFlyoutItem(
                    text: Text(v.label),
                    onPressed: () => setState(() => z.versions.remove(v)),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  void _showKeys() => _help.showFlyout(
    builder: (_) => FlyoutContent(
      constraints: const BoxConstraints(maxWidth: 460, maxHeight: 460),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                'Keyboard shortcuts',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            Table(
              columnWidths: const {0: IntrinsicColumnWidth()},
              children: [
                for (final k in _Keys.list)
                  TableRow(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 14, bottom: 3),
                        child: Text(
                          k.keys,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(
                          k.what,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------- painting

class TimelinePainter extends CustomPainter {
  TimelinePainter(
    this.c,
    this.g, {
    this.voice,
    this.track = StudioTrack.kicks,
    this.hearingPrevious = false,
    this.rulerBars = true,
  }) : revision = c.revision,
       selection = c.selection;
  final ZaagEditorController c;
  final TimelineGeometry g;
  final int revision;
  final (int, int)? selection;

  /// How loud the singing is (dB, [ZaagResult.envelopeStep] apart), once it
  /// is on a track of its own.
  final List<double>? voice;

  /// The track whose settings are shown.
  final StudioTrack track;

  /// The ruler counts bars (else minutes and seconds).
  final bool rulerBars;

  /// The player plays the render before the last remake (what is drawn is
  /// the latest one).
  final bool hearingPrevious;

  @override
  void paint(Canvas canvas, Size size) {
    final plan = c.plan;
    final n = c.starts.length;
    final w = size.width;
    final env = c.envelope;
    final dirty = c.unheard > 0;

    // Grid on block starts (stronger every 4 blocks).
    final grid = Paint()..strokeWidth = 1;
    for (var i = 0; i < n; i++) {
      final x = g.timeToX(c.starts[i]);
      grid.color = Color(i % 4 == 0 ? 0x33FFFFFF : 0x18FFFFFF);
      canvas.drawLine(
        Offset(x, TimelineLanes.partsTop),
        Offset(x, TimelineLanes.height),
        grid,
      );
    }

    // Ruler: bar numbers (1, 9, 17… or closer when zoomed in), or time.
    final tick = Paint()..color = const Color(0x66FFFFFF);
    void mark(double t, String label) {
      final x = g.timeToX(t);
      canvas.drawLine(
        Offset(x, TimelineLanes.rulerBottom - 5),
        Offset(x, TimelineLanes.rulerBottom),
        tick,
      );
      _text(canvas, label, Offset(x + 3, 2), 10, AppColors.subtitleText);
    }

    final bars = c.bars;
    if (rulerBars && bars.isNotEmpty) {
      final barPx = g.timeToX(4 * c.a.beatSec);
      var every = 1;
      while (every < 64 && every * barPx < 36) {
        every *= 2;
      }
      for (var b = 0; b < bars.length; b += every) {
        mark(bars[b].start, '${b + 1}');
      }
    } else {
      final step = g.pxPerSec < 4 ? 30 : (g.pxPerSec > 40 ? 5 : 10);
      for (var t = 0; t <= g.duration; t += step) {
        mark(t.toDouble(), _time(t.toDouble()));
      }
    }

    // Chords: the note the kicks follow in each bar; grey hatching where
    // the bass, chord or key is unsure (fills keep to root and fifth
    // there); where the key changes, its name.
    final cell = Paint();
    final hatch = Paint()
      ..color = const Color(0x88B0B0B0)
      ..strokeWidth = 1;
    for (final b in bars) {
      final r = Rect.fromLTRB(
        g.timeToX(b.start),
        TimelineLanes.chordsTop,
        g.timeToX(b.end),
        TimelineLanes.chordsBottom,
      );
      cell.color = HSLColor.fromAHSL(1, b.rootPc * 30.0, 0.45, 0.32).toColor();
      canvas.drawRect(r.deflate(0.5), cell);
      if (b.loose) {
        canvas.save();
        canvas.clipRect(r);
        for (var x = r.left - r.height; x < r.right; x += 5) {
          canvas.drawLine(
            Offset(x, r.bottom),
            Offset(x + r.height, r.top),
            hatch,
          );
        }
        canvas.restore();
      }
      if (r.width >= 18) {
        _text(
          canvas,
          b.bar > 0 &&
                  b.bar - 1 < bars.length &&
                  bars[b.bar - 1].key.toString() != b.key.toString() &&
                  r.width >= 40
              ? '${noteNames[b.rootPc % 12]} (key ${b.key})'
              : noteNames[b.rootPc % 12],
          Offset(r.left + 3, r.top + 2),
          10,
          const Color(0xDDFFFFFF),
          maxWidth: r.width - 4,
        );
      }
    }

    // Parts.
    final cut = plan.endTime;
    for (final p in c.parts) {
      for (var i = p.from; i < p.to; i++) {
        final pinned = c.edits.parts[i]?.kicks != null;
        final faded = p.label == 'Cut (ending)';
        final base = p.kicks ? _dropColor : _breakColor;
        final r = g.blockRect(
          i,
          TimelineLanes.partsTop,
          TimelineLanes.partsBottom,
        );
        canvas.drawRect(
          r.deflate(0.5),
          Paint()
            ..color = base.withValues(
              alpha: faded ? 0.25 : (pinned ? 1.0 : 0.7),
            ),
        );
        if (pinned) {
          canvas.drawRect(
            Rect.fromLTWH(r.left, r.top, r.width, 2),
            Paint()..color = const Color(0xFFFFFFFF),
          );
          if (r.width > 10) {
            canvas.drawCircle(
              Offset(r.right - 5, r.top + 6),
              2.5,
              Paint()..color = const Color(0xFFFFFFFF),
            );
          }
        }
      }
      final r = Rect.fromLTRB(
        g.timeToX(c.starts[p.from]),
        TimelineLanes.partsTop,
        g.timeToX(g.blockEnd(p.to - 1)),
        TimelineLanes.partsBottom,
      );
      // Part outline and label.
      canvas.drawRRect(
        RRect.fromRectAndRadius(r.deflate(0.5), const Radius.circular(4)),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0x40FFFFFF),
      );
      // A strip in the colour of the part's style.
      final style = c.styleOfPart(p);
      if (p.kicks) {
        canvas.drawRect(
          Rect.fromLTRB(
            r.left + 1,
            TimelineLanes.partsBottom - 3.5,
            r.right - 1,
            TimelineLanes.partsBottom - 0.5,
          ),
          Paint()..color = styleColor(style),
        );
      }
      if (r.width >= 36) {
        final sh = c.edits.shiftAt(p.from);
        final other = p.kicks
            ? '${style != c.songStyle ? ' · ${styleTitle(style)}' : ''}'
                  '${switch (c.pickedFlavor(p)) {
                    final f? => ' · $f',
                    null => '',
                  }}'
            : '';
        _text(
          canvas,
          '${p.label}$other${sh != 0 && p.kicks ? '  ${_st(sh)}' : ''}',
          Offset(r.left + 6, TimelineLanes.partsTop + 6),
          12,
          const Color(0xFFFFFFFF),
          maxWidth: r.width - 10,
          bold: true,
        );
      }
    }
    if (cut != null && cut < g.duration) {
      canvas.drawRect(
        Rect.fromLTRB(
          g.timeToX(cut),
          TimelineLanes.partsTop,
          w,
          TimelineLanes.height,
        ),
        Paint()..color = const Color(0x66000000),
      );
    }

    _lanes(canvas, w);

    // Kick sections tinted behind the waveform.
    for (final s in plan.kickSections) {
      canvas.drawRect(
        Rect.fromLTRB(
          g.timeToX(s.start),
          TimelineLanes.waveTop,
          g.timeToX(s.end),
          TimelineLanes.waveBottom,
        ),
        Paint()..color = _dropColor.withValues(alpha: 0.10),
      );
    }

    // Waveform (output loudness of the last render).
    if (env.isNotEmpty) {
      final mid = (TimelineLanes.waveTop + TimelineLanes.waveBottom) / 2;
      final half = (TimelineLanes.waveBottom - TimelineLanes.waveTop) / 2 - 2;
      final path = Path();
      const stepS = ZaagResult.envelopeStep;
      final cols = math.min(w, g.timeToX(env.length * stepS)).floor();
      // Scaled to this song's own range (its quiet 10% to its loudest), so
      // drops, breaks and stops stand apart even in a loud master.
      final sorted = [...env]..sort();
      final top = sorted.last;
      final floor = math.min(sorted[(sorted.length * 0.1).floor()], top - 12);
      for (var x = 0; x < cols; x++) {
        final i0 = (x / g.pxPerSec / stepS).floor();
        final i1 = math.max(i0 + 1, ((x + 1) / g.pxPerSec / stepS).ceil());
        var m = -60.0;
        for (var i = i0; i < i1 && i < env.length; i++) {
          if (env[i] > m) m = env[i];
        }
        final u = ((m - floor) / (top - floor)).clamp(0.0, 1.0);
        final h = (0.06 + 0.94 * u * u) * half * (m <= -59 ? 0 : 1);
        if (h < 0.5) continue;
        path
          ..moveTo(x + 0.5, mid - h)
          ..lineTo(x + 0.5, mid + h);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = _waveColor.withValues(alpha: dirty ? 0.45 : 1),
      );
      if (dirty && !hearingPrevious) {
        _text(
          canvas,
          'as it was last saved',
          Offset(4, TimelineLanes.waveTop + 2),
          10,
          AppColors.subtitleText,
        );
      }
    }
    if (hearingPrevious) {
      _text(
        canvas,
        'you hear the version before',
        Offset(4, TimelineLanes.waveTop + 2),
        10,
        _buildColor,
      );
    }

    // Kicks: one bar per hit, higher notes higher up; a green check on the
    // kept ones, a red X on the bad ones, the user's own semitones next to
    // a kick, a hollow ghost where one was deleted. Faded while the render
    // before plays: these are the new kicks.
    final midK = TimelineLanes.kickRoot;
    canvas.drawLine(
      Offset(0, midK),
      Offset(w, midK),
      Paint()
        ..color = const Color(0x22FFFFFF)
        ..strokeWidth = 1,
    );
    final kp = Paint();
    final kickAlpha = hearingPrevious ? 0.4 : 1.0;
    final sel = c.hitSel;
    final sixteenthPx = g.timeToX(c.a.beatSec / 4);
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xFFFFFFFF);
    for (final k in c.kicks) {
      final h = k.hit;
      final r = kickRect(c, g, k);
      final e = c.editAt(k.tick);
      final picked = sel.contains(k.tick);
      final base = e?.mark == KickMark.bad
          ? _badColor
          : c.ownKickOf(k) != null
          ? kickColor(c.ownKickOf(k)!.kick.base)
          : (e?.gen ?? false)
          ? _genColor
          : _kickColor;

      kp.color = base.withValues(
        alpha: picked
            ? 1.0
            : kickAlpha *
                  (h.gain.clamp(0.15, 1.0)) *
                  (h.hp > 0 ? 0.5 : 1) *
                  (h.lp > 0 && h.lp < 4000 ? 0.6 : 1),
      );
      final x = g.timeToX(h.t);
      if (h.hold != null) {
        // A long kick: its hit, then as long as it rings.
        final hit = kickWidth(c, g);
        canvas.drawRect(
          Rect.fromLTRB(r.left, r.top, x + hit / 2, r.bottom),
          kp,
        );
        kp.color = kp.color.withValues(alpha: kp.color.a * _ringAlpha);
        canvas.drawRect(
          Rect.fromLTRB(x + hit / 2, r.top + 1, r.right, r.bottom - 1),
          kp,
        );
      } else {
        canvas.drawRect(r, kp);
      }
      if (picked) {
        canvas.drawRect(r.inflate(1.5), outline);
        // The grip that makes it longer (see [kickEndAt]).
        if (hasKickEnd(c, g, k)) {
          final gx = h.hold != null ? r.right - 3 : r.right + 4.5;
          canvas.drawLine(
            Offset(gx, r.top + 1),
            Offset(gx, r.bottom - 1),
            outline,
          );
        }
      }
      if (e == null) continue;
      final top = r.top - 3;
      if (e.mark == KickMark.keep) {
        _check(canvas, Offset(x, top - 4), _keepColor);
      } else if (e.mark == KickMark.bad) {
        _cross(canvas, Offset(x, top - 4), _badColor);
      }
      final by = e.movedBy(keeps: k.keeps);
      if (by != 0 && sixteenthPx >= 12) {
        _text(
          canvas,
          '${by > 0 ? '+' : ''}$by',
          h.hold != null
              ? Offset(x + 6, r.top - 13)
              : Offset(r.right + (picked ? 8 : 2), r.top - 3),
          9,
          const Color(0xDDFFFFFF),
        );
      }
    }
    final ghost = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = _badColor.withValues(alpha: 0.7);
    for (final e in c.deletedKicks) {
      final r = ghostRect(c, g, e);
      canvas.drawRect(r, ghost);
      if (sel.contains(e.tick)) canvas.drawRect(r.inflate(1.5), outline);
    }

    // Stops over the waveform and kicks.
    for (final p in plan.pauses) {
      final x0 = g.timeToX(p.start);
      final x1 = math.max(g.timeToX(p.end), x0 + 3);
      final r = Rect.fromLTRB(
        x0,
        p.cutMusic ? TimelineLanes.vocalsTop : TimelineLanes.kicksTop,
        x1,
        TimelineLanes.extraBottom,
      );
      if (p.cutMusic) {
        canvas.drawRect(r, Paint()..color = _stopColor.withValues(alpha: 0.4));
        canvas.save();
        canvas.clipRect(r);
        final st = Paint()
          ..color = _stopColor.withValues(alpha: 0.6)
          ..strokeWidth = 1;
        for (var y = r.top - r.width; y < r.bottom; y += 5) {
          canvas.drawLine(Offset(r.left, y + r.width), Offset(r.right, y), st);
        }
        canvas.restore();
      } else {
        canvas.drawRect(r, Paint()..color = _stopColor.withValues(alpha: 0.18));
        canvas.drawRect(
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = _stopColor.withValues(alpha: 0.7),
        );
      }
    }

    // Selection.
    final s = selection;
    if (s != null && s.$1 < n) {
      final r = Rect.fromLTRB(
        g.timeToX(c.starts[s.$1]),
        TimelineLanes.partsTop - 1,
        g.timeToX(g.blockEnd(math.min(n - 1, s.$2 - 1))),
        TimelineLanes.height,
      );
      canvas.drawRect(r, Paint()..color = const Color(0x1AFFFFFF));
      canvas.drawRRect(
        RRect.fromRectAndRadius(r.deflate(1), const Radius.circular(4)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFFFFFFFF),
      );
    }
  }

  /// The singing, and what leads into the drops; a line between the tracks.
  void _lanes(Canvas canvas, double w) {
    for (final t in StudioTrack.values) {
      final (top, bottom) = TimelineLanes.of(t);
      if (t == StudioTrack.parts) continue;
      canvas.drawRect(
        Rect.fromLTRB(0, top - 1, w, bottom + 1),
        Paint()..color = t.color.withValues(alpha: t == track ? .09 : .025),
      );
    }
    final env = voice;
    const top = TimelineLanes.vocalsTop, bottom = TimelineLanes.vocalsBottom;
    if (env == null) {
      _text(
        canvas,
        'Split the singing from the music to see it here',
        const Offset(8, (top + bottom) / 2 - 7),
        11,
        AppColors.disabledText,
      );
    } else if (env.isNotEmpty) {
      const step = ZaagResult.envelopeStep, mid = (top + bottom) / 2;
      final loud = env.reduce(math.max);
      final path = Path();
      for (var x = 0.0; x < w; x += 2) {
        var m = -60.0;
        final a = (x / g.pxPerSec / step).floor();
        final b = math.max(a + 1, ((x + 2) / g.pxPerSec / step).ceil());
        for (var i = a; i < b && i < env.length; i++) {
          m = math.max(m, env[i]);
        }
        final u = ((m - loud + 30) / 30).clamp(0.0, 1.0);
        final h = u * u * ((bottom - top) / 2 - 3);
        if (h < .5) continue;
        path
          ..moveTo(x + .5, mid - h)
          ..lineTo(x + .5, mid + h);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = TrackColors.vocals,
      );
    }
    if (!c.showMelody && !c.canMelody) {
      _text(
        canvas,
        'No melody in this edit',
        const Offset(8, TimelineLanes.melodyTop + 40),
        11,
        AppColors.disabledText,
      );
    }
    for (final b in c.plan.builds) {
      final r = Rect.fromLTRB(
        g.timeToX(b.start),
        TimelineLanes.extraTop + 3,
        math.max(g.timeToX(b.end), g.timeToX(b.start) + 3),
        TimelineLanes.extraBottom - 3,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(3)),
        Paint()
          ..shader = const LinearGradient(
            colors: [Color(0x22FF7A5C), TrackColors.extra],
          ).createShader(r),
      );
      if (r.width > 34) {
        _text(
          canvas,
          'Build',
          Offset(r.left + 5, r.top + 8),
          11,
          const Color(0xFFFFFFFF),
          maxWidth: r.width - 6,
        );
      }
    }
  }

  @override
  bool shouldRepaint(TimelinePainter old) =>
      old.track != track ||
      !identical(old.voice, voice) ||
      old.revision != revision ||
      old.g.pxPerSec != g.pxPerSec ||
      old.selection != selection ||
      old.hearingPrevious != hearingPrevious ||
      old.rulerBars != rulerBars ||
      !identical(old.c, c);
}

void _text(
  Canvas canvas,
  String s,
  Offset at,
  double size,
  Color color, {
  double? maxWidth,
  bool bold = false,
}) {
  final tp = TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(
        fontFamily: 'Inter', // (as the rest of the app)
        fontSize: size,
        color: color,
        fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: maxWidth ?? double.infinity);
  tp.paint(canvas, at);
}

/// The width an ordinary kick is drawn at: about half a 16th (2.5..9 px).
double kickWidth(ZaagEditorController c, TimelineGeometry g) =>
    (g.timeToX(c.a.beatSec / 4) * 0.55).clamp(2.5, 9.0);

/// Where kick [k] is drawn (and clicked): a bar around its time, 8 px high,
/// at its note; a long kick's goes on for as long as it rings.
Rect kickRect(ZaagEditorController c, TimelineGeometry g, PlanKick k) {
  final h = k.hit;
  final note = k.at.clamp(-12, 24);
  final w = kickWidth(c, g);
  final r = Rect.fromCenter(
    center: Offset(g.timeToX(h.t), TimelineLanes.kickY(note)),
    width: w,
    height: 8,
  );
  if (h.hold == null) return r;
  return Rect.fromLTRB(
    r.left,
    r.top,
    // (A hair of air before the next one.)
    math.max(r.right, g.timeToX(h.t + h.maxLen) - 1),
    r.bottom,
  );
}

/// Whether kick [k]'s right end can be dragged: a long kick's, or a
/// selected one's, when it is drawn wide enough to tell its end from its
/// hit.
bool hasKickEnd(ZaagEditorController c, TimelineGeometry g, PlanKick k) =>
    k.hit.hold != null
    ? kickRect(c, g, k).width >= 8
    : c.hitSel.contains(k.tick) && g.timeToX(c.a.beatSec / 4) >= 2;

/// The handle drawn at the right end of kick [k] (see [hasKickEnd]): big
/// enough to grab without aiming.
Rect kickHandle(ZaagEditorController c, TimelineGeometry g, PlanKick k) {
  final r = kickRect(c, g, k);
  return Rect.fromLTWH(r.right + 1, r.center.dy - 9, 9, 18);
}

/// The handle drawn at the start of kick [k] (see [hasKickEnd]).
Rect kickStartHandle(ZaagEditorController c, TimelineGeometry g, PlanKick k) {
  final r = kickRect(c, g, k);
  return Rect.fromLTWH(r.left - 10, r.center.dy - 9, 9, 18);
}

/// The selected kick whose start handle is under [p] (an index into
/// [ZaagEditorController.kicks]), or null.
int? kickStartAt(ZaagEditorController c, TimelineGeometry g, Offset p) {
  if (TimelineGeometry.laneAt(p.dy) != TimelineLane.kicks) return null;
  for (final k in c.selectedKicks) {
    if (!hasKickEnd(c, g, k)) continue;
    final r = kickRect(c, g, k);
    if ((r.center.dy - p.dy).abs() > 11) continue;
    final d = p.dx - r.left;
    // The handle before the kick, and the first pixels of a long one.
    if (d >= -13 && d <= (k.hit.hold != null ? math.min(4, r.width / 4) : -1)) {
      return k.index;
    }
  }
  return null;
}

/// The kick whose right end is under [p] (an index into
/// [ZaagEditorController.kicks]), or null.
int? kickEndAt(ZaagEditorController c, TimelineGeometry g, Offset p) {
  if (TimelineGeometry.laneAt(p.dy) != TimelineLane.kicks) return null;
  final t = g.xToTime(p.dx);
  int? best;
  var bestD = double.infinity;
  for (
    var i = c.firstKickAfter(t - c.longestRing - 10 / g.pxPerSec);
    i < c.kicks.length;
    i++
  ) {
    final k = c.kicks[i];
    if (g.timeToX(k.hit.t) > p.dx + 6) break;
    if (!hasKickEnd(c, g, k)) continue;
    final r = kickRect(c, g, k);
    if ((r.center.dy - p.dy).abs() > 11) continue;
    final d = p.dx - r.right;
    // Inside a long kick's bar or just past it; only past an ordinary
    // kick's (the bar itself moves it).
    // The last third of a long kick's bar (up to 48 px) and the handle
    // past it; the handle alone for an ordinary kick.
    if (d > 12) continue;
    if (k.hit.hold != null
        ? d < -math.min(48.0, math.max(r.width / 3, math.min(8, r.width / 2)))
        : d < 1 || p.dx - g.timeToX(k.hit.t) < 3) {
      continue;
    }
    if (d.abs() < bestD) {
      bestD = d.abs();
      best = i;
    }
  }
  // The next kick's own bar wins over the air after this one.
  if (best != null && bestD > 2) {
    final on = kickIndexAt(c, g, p);
    if (on != null && on != best) return null;
  }
  return best;
}

/// Where a deleted kick's ghost is drawn: at its spot, on the song's root.
Rect ghostRect(ZaagEditorController c, TimelineGeometry g, KickEdit e) {
  final w = kickWidth(c, g);
  return Rect.fromCenter(
    center: Offset(g.timeToX(kickTimeOf(c.a, e.pos)), TimelineLanes.kickRoot),
    width: w,
    height: 8,
  );
}

/// The kick under [p] (an index into [ZaagEditorController.kicks]): the
/// nearest within a comfortable reach (at least 5 px either side, 9 px up
/// or down), or null.
int? kickIndexAt(ZaagEditorController c, TimelineGeometry g, Offset p) {
  final ks = c.kicks;
  if (ks.isEmpty) return null;
  final t = g.xToTime(p.dx);
  final lo = c.firstKickAfter(t);
  int? best;
  var bestD = double.infinity;
  for (var dir = -1; dir <= 1; dir += 2) {
    for (var i = dir < 0 ? lo - 1 : lo; i >= 0 && i < ks.length; i += dir) {
      final r = kickRect(c, g, ks[i]);
      final reachX = math.max(5.0, kickWidth(c, g) / 2 + 3);
      final dx = (g.timeToX(ks[i].hit.t) - p.dx).abs();
      if (dx > reachX) break;
      final dy = (r.center.dy - p.dy).abs();
      if (dy > 9) continue;
      final d = dx * dx + 0.5 * dy * dy;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
  }
  if (best != null || c.longestRing == 0) return best;
  // Along a long kick's bar.
  for (var i = lo - 1; i >= 0; i--) {
    final k = ks[i];
    if (k.hit.t < t - c.longestRing - 5 / g.pxPerSec) break;
    if (k.hit.hold == null) continue;
    final r = kickRect(c, g, k);
    if (p.dx <= r.right + 3 && (r.center.dy - p.dy).abs() <= 9) return i;
  }
  return null;
}

/// The deleted kick whose ghost is under [p], or null.
KickEdit? ghostAt(ZaagEditorController c, TimelineGeometry g, Offset p) {
  for (final e in c.deletedKicks) {
    final r = ghostRect(c, g, e);
    if ((r.center.dx - p.dx).abs() <= math.max(5.0, r.width / 2 + 3) &&
        (r.center.dy - p.dy).abs() <= 9) {
      return e;
    }
  }
  return null;
}

/// A small check mark centred on [at].
void _check(Canvas canvas, Offset at, Color color) {
  final p = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..strokeCap = StrokeCap.round
    ..color = color;
  canvas.drawPath(
    Path()
      ..moveTo(at.dx - 3.5, at.dy)
      ..lineTo(at.dx - 1, at.dy + 2.5)
      ..lineTo(at.dx + 3.5, at.dy - 3),
    p,
  );
}

/// A small X centred on [at].
void _cross(Canvas canvas, Offset at, Color color) {
  final p = Paint()
    ..strokeWidth = 2
    ..strokeCap = StrokeCap.round
    ..color = color;
  canvas.drawLine(at + const Offset(-3, -3), at + const Offset(3, 3), p);
  canvas.drawLine(at + const Offset(-3, 3), at + const Offset(3, -3), p);
}

/// What the kicks row shows over the timeline: the kick under the pointer
/// and its tooltip, a kick drag's ghost, a selection box.
/// The hint next to a kick that is held down: scroll to change its effect.
class FxHint {
  final int tick;

  /// The effect just chosen (null: nothing scrolled yet).
  final String? label;

  /// The way the wheel went: 1 up, -1 down, 0 not yet.
  final int dir;
  const FxHint(this.tick, {this.label, this.dir = 0});
}

class KickOverlay {
  final int hover; // index into the kicks, -1: none
  final String? tip;
  final Offset? drag; // px the dragged kicks move
  final double? stretch; // beats the selected kicks get longer
  final double? trim; // beats the selected kicks' start moves
  final String? dragLabel;
  final Rect? box;
  const KickOverlay({
    this.hover = -1,
    this.tip,
    this.drag,
    this.stretch,
    this.trim,
    this.dragLabel,
    this.box,
  });

  static const _keep = Object();

  KickOverlay copyWith({
    int? hover,
    Object? tip = _keep,
    Object? drag = _keep,
    Object? stretch = _keep,
    Object? trim = _keep,
    Object? dragLabel = _keep,
    Object? box = _keep,
  }) => KickOverlay(
    hover: hover ?? this.hover,
    tip: identical(tip, _keep) ? this.tip : tip as String?,
    drag: identical(drag, _keep) ? this.drag : drag as Offset?,
    stretch: identical(stretch, _keep) ? this.stretch : stretch as double?,
    trim: identical(trim, _keep) ? this.trim : trim as double?,
    dragLabel: identical(dragLabel, _keep)
        ? this.dragLabel
        : dragLabel as String?,
    box: identical(box, _keep) ? this.box : box as Rect?,
  );
}

/// A label in a dark rounded box with its bottom-left corner near [at]
/// (kept right of x = 0).
void _tipBox(Canvas canvas, String s, Offset at) {
  final tp = TextPainter(
    text: TextSpan(
      text: s,
      style: const TextStyle(
        fontFamily: 'Inter',
        fontSize: 11,
        color: Color(0xFFFFFFFF),
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final x = math.max(2.0, at.dx - tp.width / 2);
  final r = Rect.fromLTWH(
    x - 5,
    at.dy - tp.height - 6,
    tp.width + 10,
    tp.height + 4,
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(r, const Radius.circular(4)),
    Paint()..color = const Color(0xEE1E1E1E),
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(r, const Radius.circular(4)),
    Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0x55FFFFFF),
  );
  tp.paint(canvas, Offset(x, r.top + 2));
}

/// A kept kick's check or a bad one's X, for the legend.

class _OverlayPainter extends CustomPainter {
  _OverlayPainter(
    this.c,
    this.g,
    this.playhead,
    this.flash, {
    this.loop,
    required this.edge,
    required this.part,
    required this.kickUi,
    required this.fx,
    required this.blink,
    required this.piano,
    this.waiting,
  }) : rev = c.revision,
       selKey = Object.hashAll(c.hitSel),
       super(
         repaint: Listenable.merge([
           playhead,
           flash,
           edge,
           part,
           kickUi,
           fx,
           blink,
           piano.ghosts,
         ]),
       );
  final ZaagPiano piano;

  /// The row that a click is waited for in; null: none.
  final TimelineLane? waiting;
  final ValueNotifier<FxHint?> fx;
  final Animation<double> blink;
  final int rev, selKey;
  final ZaagEditorController c;
  final TimelineGeometry g;
  final ValueNotifier<double> playhead;
  final Animation<double> flash;
  final (double, double)? loop;
  final ValueNotifier<(int, int)?> edge; // a part edge being dragged
  final ValueNotifier<(int, int)?> part; // a part being dragged, and where
  final ValueNotifier<KickOverlay> kickUi;

  /// The part that is dragged, and a line where it goes.
  void _movingPart(Canvas canvas, int from, int to) {
    final p = c.parts[from];
    final r = Rect.fromLTRB(
      g.timeToX(c.blockStart(p.from)),
      TimelineLanes.partsTop,
      g.timeToX(c.blockEnd(p.to - 1)),
      TimelineLanes.partsBottom,
    );
    canvas.drawRect(r, Paint()..color = const Color(0x55FFFFFF));
    if (from == to) return;
    final q = c.parts[to];
    final x = g.timeToX(
      to < from ? c.blockStart(q.from) : c.blockEnd(q.to - 1),
    );
    canvas.drawRect(
      Rect.fromLTRB(x - 2, 0, x + 2, TimelineLanes.height),
      Paint()..color = TrackColors.parts,
    );
    _text(
      canvas,
      '${p.label} goes here',
      Offset(x + 6, 2),
      12,
      const Color(0xFFFFFFFF),
      bold: true,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (waiting case final w?) {
      final row = w == TimelineLane.kicks
          ? Rect.fromLTRB(
              0,
              TimelineLanes.kicksTop,
              size.width,
              TimelineLanes.kicksBottom,
            )
          : Rect.fromLTRB(
              0,
              TimelineLanes.partsTop,
              size.width,
              TimelineLanes.partsBottom,
            );
      canvas.drawRect(row, Paint()..color = const Color(0x30FF3D9A));
      canvas.drawRect(
        row.deflate(1),
        Paint()
          ..color = const Color(0xFFFF8BE0)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    _kicks(canvas);
    _recording(canvas, size);
    if (part.value case (final from, final to)?) _movingPart(canvas, from, to);
    // The dragged edge: where it goes and how the drop changes.
    final e = edge.value;
    if (e != null && e.$1 != e.$2) {
      final (from, to) = e;
      final x0 = g.timeToX(c.blockStart(math.min(from, to)));
      final x1 = g.timeToX(c.blockStart(math.max(from, to)));
      final r = Rect.fromLTRB(
        x0,
        TimelineLanes.partsTop,
        x1,
        TimelineLanes.partsBottom,
      );
      canvas.drawRect(r, Paint()..color = const Color(0x55FFFFFF));
      final xe = g.timeToX(c.blockStart(to));
      canvas.drawLine(
        Offset(xe, TimelineLanes.partsTop - 2),
        Offset(xe, TimelineLanes.partsBottom + 2),
        Paint()
          ..color = const Color(0xFFFFFFFF)
          ..strokeWidth = 2,
      );
      // Bars the drop on this edge gains (+) or loses (-).
      final leftKicks = c.partAt(from - 1)?.kicks ?? false;
      final bars = 4 * (to - from) * (leftKicks ? 1 : -1);
      _text(
        canvas,
        '${bars > 0 ? '+' : '−'}${bars.abs()} bars',
        Offset(x1 + 4, TimelineLanes.partsTop + 4),
        12,
        const Color(0xFFFFFFFF),
        bold: true,
      );
    }
    final l = loop;
    if (l != null) {
      final r = Rect.fromLTRB(
        g.timeToX(l.$1),
        0,
        g.timeToX(l.$2),
        TimelineLanes.rulerBottom,
      );
      canvas.drawRect(r, Paint()..color = _kickColor.withValues(alpha: 0.25));
      final edge = Paint()
        ..color = _kickColor
        ..strokeWidth = 1.5;
      for (final x in [r.left, r.right]) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), edge);
      }
    }
    final t = flash.value;
    if (flash.isAnimating && c.flash.isNotEmpty) {
      final p = Paint()..color = _flashColor.withValues(alpha: (1 - t) * 0.45);
      for (final i in c.flash) {
        if (i < c.starts.length) {
          canvas.drawRect(
            g.blockRect(i, TimelineLanes.partsTop, TimelineLanes.partsBottom),
            p,
          );
        }
      }
    }
    final x = g.timeToX(playhead.value);
    final white = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..strokeWidth = 1.5;
    canvas.drawLine(Offset(x, 0), Offset(x, size.height), white);
    canvas.drawPath(
      Path()
        ..moveTo(x - 5, 0)
        ..lineTo(x + 5, 0)
        ..lineTo(x, 7)
        ..close(),
      white,
    );
  }

  /// The recording that is going on: where it is, and the kicks so far.
  void _recording(Canvas canvas, Size size) {
    final r = piano.ghosts.value;
    if (r == null) return;
    const red = Color(0xFFFF5252);
    final x0 = g.timeToX(r.from);
    final x1 = g.timeToX(r.to ?? math.max(playhead.value, r.from));
    canvas.drawRect(
      Rect.fromLTRB(x0, 0, x1, size.height),
      Paint()..color = red.withValues(alpha: 0.10),
    );
    canvas.drawLine(
      Offset(x0, 0),
      Offset(x0, size.height),
      Paint()
        ..color = red
        ..strokeWidth = 1.5,
    );
    if (r.cursor case final double at) {
      final x = g.timeToX(at);
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = red
          ..strokeWidth = 3,
      );
    }
    if (r.kind != TakeKind.kicks) return;
    final root = c.a.key.root % 12;
    for (final n in r.notes) {
      final x = g.timeToX(n.t);
      final y = TimelineLanes.kickY(
        n.midi - 24 - (root < 2 ? root + 12 : root),
      );
      final box = Rect.fromLTRB(
        x,
        y,
        math.max(x + 4, g.timeToX(n.t + n.len)),
        TimelineLanes.kicksBottom,
      );
      canvas.drawRect(box, Paint()..color = const Color(0xCCFFFFFF));
    }
  }

  /// The kick under the pointer (and its tooltip), a kick drag's ghosts and
  /// a selection box.
  /// A mouse next to the held kick, its wheel blinking red: scrolling
  /// changes the kick's effect. Up and to the right of the kick, clear of
  /// it and its handles.
  void _fxMouse(Canvas canvas) {
    final hint = fx.value;
    if (hint == null) return;
    final k = c.kickAt(hint.tick);
    if (k == null) return;
    final r = kickRect(c, g, k);
    var o = Offset(r.right + 28, r.top - 56);
    if (o.dy < 12) o = Offset(o.dx, r.bottom + 22);
    const w = 22.0, h = 34.0;
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(o.dx, o.dy, w, h),
      const Radius.circular(11),
    );
    canvas.drawRRect(body, Paint()..color = const Color(0xF0101018));
    final white = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = const Color(0xFFFFFFFF);
    canvas.drawRRect(body, white);
    canvas.drawLine(
      Offset(o.dx + 2, o.dy + 15),
      Offset(o.dx + w - 2, o.dy + 15),
      white..strokeWidth = 1,
    );
    // The wheel: red, blinking, nudged the way it was scrolled.
    final b = blink.value;
    final wheel = RRect.fromRectAndRadius(
      Rect.fromLTWH(o.dx + w / 2 - 2.5, o.dy + 4 - 2 * hint.dir * b, 5, 9),
      const Radius.circular(2.5),
    );
    canvas.drawRRect(
      wheel,
      Paint()..color = Color.fromRGBO(255, 45, 45, 0.3 + 0.7 * b),
    );
    // Arrows above and below: the way that was scrolled lights up.
    for (final d in const [1, -1]) {
      final on = hint.dir == d;
      final y = d > 0 ? o.dy - 5 : o.dy + h + 5;
      final tip = d > 0 ? -5.0 : 5.0;
      final path = Path()
        ..moveTo(o.dx + w / 2, y + tip)
        ..lineTo(o.dx + w / 2 - 5, y)
        ..lineTo(o.dx + w / 2 + 5, y)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..color = on
              ? Color.fromRGBO(255, 45, 45, 0.5 + 0.5 * b)
              : const Color(0x80FFFFFF),
      );
    }
    _tipBox(
      canvas,
      hint.label == null
          ? 'Scroll: change the effect'
          : 'Effect: ${hint.label}',
      Offset(o.dx + w + 8, o.dy + h / 2 + 8),
    );
  }

  void _kicks(Canvas canvas) {
    final ui = kickUi.value;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = const Color(0xCCFFFFFF);
    if (ui.hover >= 0 &&
        ui.hover < c.kicks.length &&
        ui.drag == null &&
        ui.stretch == null) {
      final r = kickRect(c, g, c.kicks[ui.hover]);
      canvas.drawRRect(
        RRect.fromRectAndRadius(r.inflate(3), const Radius.circular(2)),
        ring,
      );
      final tip = ui.tip;
      if (tip != null) {
        // (Over the hit: a long kick's middle may be out of view.)
        _tipBox(canvas, tip, Offset(r.left + kickWidth(c, g) / 2, r.top - 10));
      }
    }
    // The handles of the selected kicks: drag one for a longer or shorter
    // kick.
    if (ui.drag == null &&
        ui.stretch == null &&
        ui.trim == null &&
        c.hitSel.length <= 64) {
      final fill = Paint()..color = const Color(0xFFFFFFFF);
      final line = Paint()
        ..color = const Color(0xFF202020)
        ..strokeWidth = 1;
      for (final k in c.selectedKicks) {
        if (!hasKickEnd(c, g, k)) continue;
        for (final h in [kickStartHandle(c, g, k), kickHandle(c, g, k)]) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(h, const Radius.circular(3)),
            fill,
          );
          for (final x in [h.center.dx - 1.5, h.center.dx + 1.5]) {
            canvas.drawLine(
              Offset(x, h.top + 5),
              Offset(x, h.bottom - 5),
              line,
            );
          }
        }
      }
    }
    final d = ui.drag;
    if (d != null) {
      final ghost = Paint()..color = const Color(0x99FFFFFF);
      Rect? first;
      for (final k in c.selectedKicks) {
        final r = kickRect(c, g, k).shift(d);
        first ??= r;
        canvas.drawRect(r, ghost);
        canvas.drawRect(r, ring);
      }
      final label = ui.dragLabel;
      if (first != null && label != null) {
        _tipBox(canvas, label, Offset(first.center.dx, first.top - 8));
      }
    }
    final more = ui.stretch;
    if (more != null) {
      Rect? first;
      for (final k in c.selectedKicks) {
        final r = kickRect(c, g, k);
        final len = c.resizedLength(k, more) * c.a.beatSec;
        final to = Rect.fromLTRB(
          r.left,
          r.top,
          math.max(r.left + 2, g.timeToX(k.hit.t + len) - 1),
          r.bottom,
        );
        first ??= to;
        canvas.drawRect(to, Paint()..color = const Color(0x99FFFFFF));
        canvas.drawRect(to, ring);
      }
      final label = ui.dragLabel;
      if (first != null && label != null) {
        _tipBox(canvas, label, Offset(first.right, first.top - 8));
      }
    }
    _fxMouse(canvas);
    final trim = ui.trim;
    if (trim != null) {
      Rect? first;
      for (final k in c.selectedKicks) {
        final r = kickRect(c, g, k);
        final d = c.trimmedStart(k, trim) * c.a.beatSec;
        final to = Rect.fromLTRB(
          math.min(r.right - 2, g.timeToX(k.hit.t + d)),
          r.top,
          r.right,
          r.bottom,
        );
        first ??= to;
        canvas.drawRect(to, Paint()..color = const Color(0x99FFFFFF));
        canvas.drawRect(to, ring);
      }
      final label = ui.dragLabel;
      if (first != null && label != null) {
        _tipBox(canvas, label, Offset(first.left, first.top - 8));
      }
    }
    final box = ui.box;
    if (box != null) {
      canvas.drawRect(box, Paint()..color = const Color(0x2200E676));
      canvas.drawRect(
        box,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = _kickColor,
      );
    }
  }

  @override
  bool shouldRepaint(_OverlayPainter old) =>
      old.g.pxPerSec != g.pxPerSec ||
      old.loop != loop ||
      old.rev != rev ||
      old.selKey != selKey ||
      old.waiting != waiting ||
      !identical(old.c, c);
}
