// The Zaagify editor's state: the finished edit's analysis, the user's
// changes, and the plan they give (re-planned instantly, without audio).
// "Remake" renders it for real.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'zaag_analysis.dart';
import 'zaag_design.dart';
import 'zaag_design_kick.dart' show baseOfBank;
import 'zaag_design_pack.dart' show DesignFlavor;
import 'zaag_design_registry.dart';
import 'zaag_design_store.dart';
import 'zaag_dj.dart';
import 'zaag_edits.dart';
import 'zaag_flavor.dart';
import 'zaag_high.dart';
import 'zaag_kick_regen.dart';
import 'zaag_kick_voice.dart' show LongSound;
import 'zaag_live_mix.dart' show LiveTracks;
import 'zaag_long_kick.dart';
import 'zaag_melody.dart' show RemixSound, SynthTone;
import 'zaag_recut.dart';
import 'zaag_remix.dart';
import 'zaag_remix_notes.dart';
import 'zaag_render.dart';
import 'zaag_script.dart';
import 'zaag_service.dart';
import 'zaag_style_voice.dart' show KickSource, SynthBank, arrangeStyle;
import 'zaag_remelody.dart';
import 'zaag_take_kicks.dart';
import 'zaag_thinker.dart' show PieceRole;
import 'zaag_auto_fx.dart' show settled;
import 'zaag_studio.dart';
import 'zaag_track_mix.dart';
import 'zaag_versions.dart';

part 'zaag_editor_magic.dart';
part 'zaag_editor_mix.dart';
part 'zaag_editor_own.dart';
part 'zaag_editor_parts.dart';
part 'zaag_editor_studio.dart';
part 'zaag_editor_takes.dart';

class ZaagEditorController extends ChangeNotifier {
  /// For the parts of this class in other files.
  void _tell() => notifyListeners();

  ZaagEditorController(this.service, {DesignStore? designs})
    : designs = designs ?? DesignStore.instance {
    service.addListener(_serviceChanged);
    final r = service.result;
    if (r != null && r.analysis != null) load(r);
  }

  final ZaagService service;

  /// Where the user's own kicks are kept (see zaag_editor_own.dart).
  final DesignStore designs;

  // Whether the kicks are made by the app, and which kick of the user's each
  // bank of the plan is; both until the next replan.
  bool _synth = false;
  final _ownBanks = <int, OwnKickAt?>{};

  ZaagResult? result;

  /// The song as the timeline shows it: in the order of [edits], which may be
  /// another than the file has ([_made]).
  late Analysis a;
  late Analysis _made;
  List<RemixHit> _madeNotes = const [];
  final _views = <String, _View>{};
  _View? _shown;

  /// The ending was chosen for the order of the parts, not by the user.
  bool _autoEnding = false;
  late List<double> starts;
  List<BarInfo> bars = const []; // chord root and bass per bar
  late ZaagEdits edits;
  late ZaagPlan plan;
  late ZaagPlan rendered; // what the file has now
  late ZaagEdits _renderedEdits;
  List<Part> parts = const [];

  /// Selected blocks [from, to), or null for the whole song.
  (int, int)? selection;

  /// Blocks the last auto-complete changed (the editor flashes them).
  Set<int> flash = const {};
  int flashId = 0;

  /// A short message for the status line.
  String? status;
  int statusId = 0;

  /// The tempo settings differ from the render (the timeline can't follow
  /// until a remake).
  bool tempoStale = false;

  /// Bumped on every change (repaint key).
  int revision = 0;

  final _undo = <String>[];
  final _redo = <String>[];
  String _optsKey = '';

  // The mixer: the tracks that play alone, and the edit as it was before a
  // fader was grabbed (see zaag_editor_mix.dart).
  bool _wasApart = false;
  final _solo = <MixTrack>{};
  String? _mixDrag;
  StudioPick? _studioPick;

  bool get ready => result != null;
  int get blocks => starts.length;

  // ----------------------------------------------------------------- load

  void load(ZaagResult r) {
    result = r;
    a = _made = Analysis.fromJson(r.analysis!);
    starts = blockStarts(a);
    bars = barInfos(a);
    final n = starts.length;
    final e = service.edits;
    _loadPlannedNotes();
    _views.clear();
    _shown = null;
    // (Parts moved while it was made: as long as it has them all, they stay
    // moved.)
    if (e != null &&
        e.input == r.input &&
        (e.fits(r.input, n, a.cut) || e.order != null && _canShow(e))) {
      edits = _here(e);
      // (The next Remake may be at another tempo: it has to know this one.)
      if (!identical(edits, e)) service.edits = edits;
    } else {
      edits = ZaagEdits.empty(r.input, n, a.cut);
    }
    _renderedEdits = _here(
      _editsOf(r.editsJson) ??
          ZaagEdits.empty(r.input, n, a.cut).withStudio(_givenBy(r)),
    );
    rendered = planKicks(
      a,
      r.kickRatio,
      _renderedEdits.settingsOf(
        r.options == null ? previewOptions() : ZaagOptions.fromJson(r.options!),
      ),
      banks: r.banks,
      mix: [for (final m in r.mix) ZaagOptions.fromJson(m)],
      otherBanks: _otherBanks(r),
      edits: _renderedEdits,
      take: r.take,
      picks: r.picks,
      bankNames: r.bankNames,
      styleLib: presetLibrary(),
      dj: DjEdges.fromJson(r.analysis!['djEdges']),
    );
    final sel = selection;
    if (sel != null && sel.$2 > n) selection = null;
    _undo.clear();
    _redo.clear();
    _mixDrag = null;
    _loadMelody();
    replan();
  }

  /// What the app put on [r] by itself.
  static StudioEdits _givenBy(ZaagResult r) {
    final own = r.autoFx ?? (r.editsJson?['studio'] as Map?)?['given'];
    return own == null ? StudioEdits.none : StudioEdits.fromJson(own).asGiven;
  }

  /// The app's own effects as this edit has them, as long as the user changed
  /// nothing of them: none where they are turned off.
  void _ownFx() {
    final now = edits.studio;
    if (!now.untouched || edits.order != null) return;
    final next = service.options.autoFx ? _givenBy(result!) : StudioEdits.none;
    if (next == now) return;
    final same = service.edits == null || edits.isEmpty;
    edits = edits.withStudio(next);
    if (!same) service.edits = edits;
  }

  ZaagEdits? _editsOf(Map<String, dynamic>? j) {
    if (j == null) return null;
    try {
      return ZaagEdits.fromJson(j);
    } on FormatException {
      return null;
    }
  }

  /// [e], maybe made at another tempo, on this edit's beat.
  ZaagEdits _here(ZaagEdits e) {
    final v = _viewOf(e);
    if (v == null) return e;
    final x = (sameBars(e.cut, _made.cut) ? e.onCut(_made.cut) : e).at(v.a);
    final m = x.melody.near(v.notes);
    return identical(m, x.melody) ? x : x.withMelody(m);
  }

  Map<KickKind, int> _otherBanks(ZaagResult r) => {
    for (final e in r.otherBanks.entries)
      if (KickKind.values.any((k) => k.name == e.key))
        KickKind.values.byName(e.key): e.value,
  };

  /// The live settings, but with the tempo the edit was rendered at (the
  /// analysis was scaled for it) and the ending picked for this edit.
  ZaagOptions previewOptions() {
    final o = ZaagOptions.fromJson(service.options.toJson());
    final ro = result?.options;
    if (ro != null) {
      final r = ZaagOptions.fromJson(ro);
      // The range can move the kick tempo too (see [chooseTempo]).
      tempoStale =
          r.targetBpm != o.targetBpm ||
          r.minBpm != o.minBpm ||
          r.maxBpm != o.maxBpm ||
          r.feel != o.feel ||
          r.pitchWithSpeed != o.pitchWithSpeed ||
          r.ratio != o.ratio;
      o
        ..targetBpm = r.targetBpm
        ..minBpm = r.minBpm
        ..maxBpm = r.maxBpm
        ..feel = r.feel
        ..pitchWithSpeed = r.pitchWithSpeed
        ..ratio = r.ratio;
    }
    return edits.settingsOf(o);
  }

  /// The singing's level over the kicks of [p] (the render's plan, or the
  /// one with the changes), with the settings the render was made with.
  VoiceLift? voiceLiftOf(ZaagPlan p) {
    final ro = result?.options;
    return VoiceLift.of(
      p,
      ro == null ? previewOptions() : ZaagOptions.fromJson(ro),
      more: result?.stats.voiceUpDb ?? 0,
    );
  }

  String _keyOf() => jsonEncode([
    service.options.toJson(),
    for (final m in service.sectionStyles) m.toJson(),
  ]);

  /// Plans the edit again from the changes and the current settings.
  void replan() {
    final r = result;
    if (r == null) return;
    _follow();
    _ownFx();
    _optsKey = _keyOf();
    var o = previewOptions();
    // A frozen arrangement made for another style is dropped; the pins stay
    // and the rest is filled in again.
    final ar = edits.arrangement;
    if (ar != null && ar.basis != arrangementBasis(o, a)) {
      edits = edits.withArrangement(null);
      service.edits = edits;
      _say('Style changed: parts were filled in again around your changes.');
      o = previewOptions();
    }
    plan = _planWith(edits, o);
    _synth = o.kickSourceUsed == KickSource.synth;
    _ownBanks.clear();
    // The notes the plan plays (they follow its sections).
    bars = barInfos(a, plan: plan);
    _autoPlans.clear();
    parts = partsOf(
      plan.blockOn,
      endTime: plan.endTime,
      starts: starts,
      seams: edits.seams,
    );
    _indexKicks();
    _remelody();
    revision++;
    notifyListeners();
  }

  /// The plan of the loaded result with edits [e] and settings [o].
  ZaagPlan _planWith(ZaagEdits e, ZaagOptions o) {
    final r = result!;
    return planKicks(
      a,
      r.kickRatio,
      o,
      banks: r.banks,
      mix: service.sectionStyles,
      otherBanks: _otherBanks(r),
      edits: e,
      take: r.take,
      picks: r.picks,
      bankNames: r.bankNames,
      styleLib: presetLibrary(),
      dj: DjEdges.fromJson(r.analysis?['djEdges']),
    );
  }

  /// Plans with one drop's start or stops left to the take (see
  /// [_autoPlan]), until the next replan.
  final _autoPlans = <String, ZaagPlan>{};

  /// The plan as it would be with drop [p]'s own pick undone by [clear]:
  /// [plan] holds the user's pick, so it can't say what Auto would do.
  /// [plan] itself when there is no pick to undo.
  ZaagPlan _autoPlan(Part p, String what, BlockEdit Function(BlockEdit) clear) {
    final run = runEdit(edits, p.from, p.to);
    if (jsonEncode(clear(run).toJson()) == jsonEncode(run.toJson())) {
      return plan;
    }
    return _autoPlans['$what ${p.from}'] ??= _planWith(
      edits.updateBlocks([for (var i = p.from; i < p.to; i++) i], clear),
      previewOptions(),
    );
  }

  void _serviceChanged() {
    final r = service.result;
    if (r == null || r.analysis == null) {
      if (result != null && !service.busy) {
        result = null;
        notifyListeners();
      }
      return;
    }
    final apart = service.voiceSplit(r);
    final split = apart != _wasApart;
    _wasApart = apart;
    if (!identical(r, result)) {
      load(r);
    } else if (_keyOf() != _optsKey) {
      replan();
    } else if (split) {
      // (The singing got a track of its own.)
      notifyListeners();
    }
  }

  void _say(String s) {
    status = s;
    statusId++;
  }

  // -------------------------------------------------------------- derived

  String get basis => arrangementBasis(previewOptions(), a);

  /// Blocks auto-complete would change (0 when nothing is frozen).
  int get pendingAuto {
    if (!ready || edits.arrangement == null) return 0;
    final r = result!;
    final o = previewOptions();
    // The take's own arrangement, as planKicks makes it.
    final auto = autoArrange(
      plan.blockDb,
      o,
      a.beatSec,
      locks: edits.locks,
      dice: StructureDice.forTake(a, o, r.take),
      novelty: blockNovelty(a),
      shape: plannedBlocks(a, o),
    ).on;
    var c = 0;
    for (var i = 0; i < auto.length && i < plan.blockOn.length; i++) {
      if (auto[i] != plan.blockOn[i]) c++;
    }
    return c;
  }

  /// Blocks that differ from what the file has (kicks, pitch, stop or the
  /// sound of their kick part).
  int get unheard {
    if (!ready) return 0;
    var c = 0;
    for (var i = 0; i < blocks; i++) {
      final m = _madeBlock(i);
      final ron = m < rendered.blockOn.length ? rendered.blockOn[m] : false;
      final on = i < plan.blockOn.length ? plan.blockOn[i] : false;
      if (ron != on ||
          _renderedEdits.shiftAt(m) != edits.shiftAt(i) ||
          _renderedEdits.stopAt(m) != edits.stopAt(i) ||
          _runKey(_renderedEdits.parts[m]) != _runKey(edits.parts[i]) ||
          _renderedEdits.kicks.blockKey(m, at: i) != edits.kicks.blockKey(i)) {
        c++;
      }
    }
    if (orderChanged) {
      c++;
    } else if (!setEquals(_renderedEdits.seams, edits.seams)) {
      c++;
    }
    if (_renderedEdits.ending != edits.ending) c++;
    if (_mixUnheard) c++;
    return c == 0 && melodyUnheard ? 1 : c;
  }

  // A block's changes without its kicks pin (counted on their own above).
  static String _runKey(BlockEdit? b) =>
      b == null ? '{}' : jsonEncode(b.toJson()..remove('k'));

  /// Settings changed since the render.
  bool get settingsChanged {
    final r = result;
    if (r == null) return false;
    return jsonEncode(service.options.toJson()) != jsonEncode(r.options) ||
        jsonEncode([for (final m in service.sectionStyles) m.toJson()]) !=
            jsonEncode(r.mix);
  }

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  double blockStart(int i) => i < starts.length ? starts[i] : a.duration;
  double blockEnd(int i) => i + 1 < starts.length
      ? starts[i + 1]
      : math.min(
          a.duration,
          i < starts.length ? starts[i] + 16 * a.beatSec : a.duration,
        );

  Part? partAt(int block) {
    for (final p in parts) {
      if (block >= p.from && block < p.to) return p;
    }
    return null;
  }

  /// The selection is exactly one part.
  Part? get selectedPart {
    final s = selection;
    if (s == null) return null;
    final p = partAt(s.$1);
    return p != null && p.from == s.$1 && p.to == s.$2 ? p : null;
  }

  String get selectionTitle {
    final s = selection;
    if (s == null) return 'Whole song';
    return selectedPart?.label ?? 'Bars ${4 * s.$1 + 1}-${4 * s.$2}';
  }

  /// Pinned (true/false), automatic (null), or mixed (also null) kicks in
  /// the selection; [pinnedIn] says whether any block there is pinned.
  bool? get selectionKicks {
    final s = selection;
    if (s == null) return null;
    final v = plan.blockOn[s.$1];
    for (var i = s.$1; i < s.$2; i++) {
      if (plan.blockOn[i] != v) return null;
    }
    return v;
  }

  bool get pinnedIn {
    final s = selection;
    if (s == null) return false;
    for (var i = s.$1; i < s.$2; i++) {
      if (edits.parts[i]?.kicks != null) return true;
    }
    return false;
  }

  /// The selection's semitones (its first block's), or the whole song's.
  int get shownPitch {
    final s = selection;
    return s == null ? edits.pitch : edits.shiftAt(s.$1);
  }

  PartStop get shownStop {
    final s = selection;
    return s == null ? PartStop.auto : edits.stopAt(s.$2 - 1);
  }

  /// Stops in the plan (kick stops and silences).
  int get stopCount => plan.pauses.length;

  // ----------------------------------------------------------- kick parts

  /// The kick parts (drops) the selection touches.
  List<Part> get _selRuns {
    final s = selection;
    if (s == null) return const [];
    return [
      for (final p in parts)
        if (p.kicks && p.from < s.$2 && p.to > s.$1) p,
    ];
  }

  /// The selection touches a kick part, so its sound can be changed.
  bool get selectionHasKicks => _selRuns.isNotEmpty;

  /// The sound settings of the first kick part in the selection.
  BlockEdit get shownRun {
    final r = _selRuns;
    if (r.isEmpty) return const BlockEdit();
    return runEdit(edits, r.first.from, r.first.to);
  }

  /// The song's own style, as the style buttons name it.
  String get songStyle =>
      service.options.style.isEmpty ? 'Custom' : service.options.style;

  /// The style kick part [p] plays: the user's choice, else the style mix's
  /// turn for it (the first drop plays the song's style, then each mixed-in
  /// style in turn, as [planKicks] does). '' for a part without kicks.
  String styleOfPart(Part p) {
    if (!p.kicks) return '';
    return runEdit(edits, p.from, p.to).style ?? _joined(p) ?? _turnStyle(p);
  }

  /// The kick of the user's that plays part [p] beside the edit's style
  /// ([DesignMode.join]); null: it is not its turn.
  String? _joined(Part p) {
    if (service.options.designs?.mode != DesignMode.join) return null;
    for (final x in plan.scriptParts) {
      if (x.firstBlock == p.from && refOfStyle(x.o.style) != null) {
        return x.o.style;
      }
    }
    return null;
  }

  /// The style mix's turn for kick part [p] (the song's style without a
  /// mix): what it plays when no style is picked for it.
  String _turnStyle(Part p) {
    final mix = service.sectionStyles;
    final drops = [
      for (final q in parts)
        if (q.kicks) q.from,
    ];
    // (As planKicks counts them: a drop the user moved keeps its turn.)
    final at = drops.indexOf(p.from);
    final idx = a.home.isEmpty || at < 0
        ? drops.where((b) => b < p.from).length
        : turnsOf(a, drops)[at];
    final n = idx % (mix.length + 1);
    if (n == 0) return songStyle;
    final name = mix[n - 1].style;
    return name.isEmpty ? 'Custom' : name;
  }

  /// The style the first selected drop plays when none is picked for it
  /// (the style mix's turn for it, else the song's style).
  String get autoPartStyle {
    final r = _selRuns;
    return r.isEmpty ? songStyle : _turnStyle(r.first);
  }

  /// The song's own style when it is no preset (a My style), so a drop can
  /// be pinned to it: with a style mix, "automatic" may be another style.
  /// null for a preset (it is in the list) or Custom (it has no name).
  String? get pinnableSongStyle {
    final s = service.options.style;
    return s.isEmpty || presetLibrary().containsKey(s) ? null : s;
  }

  /// Changes the sound settings of every kick part the selection touches:
  /// [f] gets a block and its part's current settings (see [runEdit]).
  void _perRun(BlockEdit Function(BlockEdit b, BlockEdit run) f) =>
      _perRunOf(_selRuns, f);

  void _perRunOf(
    Iterable<Part> runs,
    BlockEdit Function(BlockEdit b, BlockEdit run) f,
  ) {
    var next = edits;
    for (final p in runs) {
      final r = runEdit(edits, p.from, p.to);
      next = next.updateBlocks([
        for (var i = p.from; i < p.to; i++) i,
      ], (b) => f(b, r));
    }
    if (jsonEncode(next.toJson()) != jsonEncode(edits.toJson())) {
      _commit(next);
    }
  }

  /// The style the selected drops play (null = the style mix decides): a
  /// preset, or the song's own style (the planner plays a name equal to
  /// it as the song's settings).
  void setPartStyle(String? name) {
    if (name != null &&
        (name.isEmpty ||
            name != service.options.style &&
                !presetLibrary().containsKey(name) &&
                !_know(name))) {
      return;
    }
    _perRun((b, _) => b.copyWith(style: name));
  }

  /// The kicks the first selected drop can play, with "as the edit has it"
  /// first; empty where its style has one kick only (see [ownKicks]). With
  /// nothing selected those of any drop, as long as they are the same.
  List<FlavorChoice> get partFlavorChoices {
    final r = _selRuns;
    if (r.isNotEmpty) return _ownKickOf(r.first)?.partChoices ?? const [];
    if (selection != null) return const [];
    final all = {
      for (final p in parts)
        if (p.kicks) _ownKickOf(p),
    };
    return all.length == 1 ? all.single?.partChoices ?? const [] : const [];
  }

  OwnKick? _ownKickOf(Part p) {
    final o = previewOptions(), style = styleOfPart(p);
    if (refOfStyle(style) != null) return null;
    return o.ownKickOf(
      style == songStyle
          ? o
          : presetLibrary()[style] ??
                service.sectionStyles
                    .where((m) => m.style == style)
                    .firstOrNull ??
                o,
    );
  }

  /// What is picked for it: one of [partFlavorChoices] by its id.
  String get partFlavor {
    final id = shownRun.flavor;
    return partFlavorChoices.any((c) => c.id == id) ? id! : kAutoFlavor;
  }

  /// The selected drops play the kick [id] of their style (null or
  /// [kAutoFlavor]: as the edit has it). Heard at once.
  void setPartFlavor(String? id) => _perRun(
    (b, _) => b.copyWith(flavor: id == kAutoFlavor || id == '' ? null : id),
  );

  /// The name of the kick the user picked for part [p], or null.
  String? pickedFlavor(Part p) => switch (runEdit(edits, p.from, p.to).flavor) {
    null => null,
    final id when refOfStyle(id) != null => styleTitle(id),
    final id =>
      _ownKickOf(p)?.partChoices
          .where((c) => c.id == id && id != kAutoFlavor)
          .firstOrNull
          ?.label,
  };

  /// [flavorsOfPart] of the first selected drop.
  List<String> get shownFlavors {
    final r = _selRuns;
    return r.isEmpty ? const [] : flavorsOfPart(r.first);
  }

  /// The names of the kicks part [p] plays now, in the order they come in
  /// (empty: kicks of a style that has one only).
  List<String> flavorsOfPart(Part p) => {
    for (final k in kicks)
      if (k.planned.t >= _startOf(p.from) - 1e-3 &&
          k.planned.t < _startOf(p.to) - 1e-3)
        ?plan.flavorOf(k.planned)?.label,
  }.toList();

  double _startOf(int block) =>
      block < starts.length ? starts[block] : double.infinity;

  void setPartPattern(KickPattern? p) =>
      _perRun((b, _) => b.copyWith(pattern: p));
  void setPartFills(Fills? f) => _perRun((b, _) => b.copyWith(fills: f));
  void setPartGroove(Groove? g) => _perRun((b, _) => b.copyWith(groove: g));
  void setPartPerc(Percussion? p) => _perRun((b, _) => b.copyWith(perc: p));
  void setPartLongKicks(LongKicks? l) =>
      _perRun((b, _) => b.copyWith(longKicks: l));

  /// The kind of kick (sound profile) the selected drops play, or every
  /// drop of the song with [song]; null: their style's own again. The
  /// rhythm stays as it is.
  void setPartSound(KickKind? kind, {bool song = false}) {
    final runs = song ? parts.where((p) => p.kicks).toList() : _selRuns;
    if (runs.isEmpty) {
      _say('Pick a part with kicks first.');
      notifyListeners();
      return;
    }
    _perRunOf(runs, (b, _) => b.copyWith(sound: kind));
    final what = kind == null
        ? 'the style\'s own'
        : kind.label.split(' (').first;
    _say(
      'Sound profile of ${song ? 'the whole song' : selectionTitle}: $what. '
      'Press Save song to hear it (a new kind of kick has to be tuned to the song).',
    );
    notifyListeners();
  }

  /// The song pumps under the long kicks of the selected drops, or not.
  void setPartPump(bool on) => _perRun((b, _) => b.copyWith(pump: on));

  /// The singing of the selected drops louder or softer by [d] dB.
  void nudgePartVocalDb(int d) =>
      _perRun((b, r) => b.copyWith(vocalDb: (r.vocalDb + d).clamp(-9, 9)));

  /// The singing of the selected drops goes up and down with the beat, or
  /// not (null: as the edit has it).
  void setPartVocalPump(VocalPump? v) =>
      _perRun((b, _) => b.copyWith(vocalPump: v));

  /// The selected drops' kicks louder or softer by [d] dB.
  void nudgePartKickDb(int d) =>
      _perRun((b, r) => b.copyWith(kickDb: (r.kickDb + d).clamp(-9, 6)));

  /// The selected drops sound as their style plays them again (their build
  /// and new idea stay: they have their own resets).
  void resetPartSound() => _perRun(
    (b, _) => b.copyWith(
      style: null,
      pattern: null,
      fills: null,
      groove: null,
      kickDb: 0,
      perc: null,
      longKicks: null,
      pump: false,
      vocalDb: 0,
      vocalPump: null,
      sound: null,
      flavor: null,
    ),
  );

  // -------------------------------------------------------------- new idea

  final _random = math.Random();

  /// New dice for the riffs and fills of the selected drops (the rest of
  /// the song keeps its own). Each drop gets a new number, never one it
  /// had just before.
  /// With nothing picked those of the drop at block [fallback].
  void rerollSelection({int? fallback}) {
    final runs = _runsAt(fallback);
    if (runs.isEmpty) {
      _say('Pick a drop first.');
      notifyListeners();
      return;
    }
    _perRunOf(
      runs,
      (b, r) => b.copyWith(reroll: r.reroll + 1 + _random.nextInt(9998)),
    );
    flash = {
      for (final p in runs)
        for (var i = p.from; i < p.to; i++) i,
    };
    flashId++;
    // (DJ mode's mixable bars play plain kicks: nothing new there.)
    final bars = [
      for (final p in runs)
        for (var b = 4 * p.from; b < 4 * p.to; b++) b,
    ];
    final names = runs.map((p) => p.label).join(', ');
    _say(
      _mixable(bars).length == bars.length
          ? '$names: DJ mode keeps the kicks plain here, to mix over.'
          : '$names: new riffs and fills. Press Save song to hear them.',
    );
    notifyListeners();
  }

  /// The selected drops play the take's own riffs and fills again.
  void resetReroll() => _perRun((b, _) => b.copyWith(reroll: 0));

  // ---------------------------------------------------------------- builds

  /// The kick part the selection starts in, when something comes before it
  /// (a drop that can have a build into it).
  Part? get _dropRun {
    final s = selection;
    if (s == null) return null;
    final p = partAt(s.$1);
    return p != null && p.kicks && p.from > 0 ? p : null;
  }

  bool get selectionIsDrop => _dropRun != null;

  /// The selected drop is the first one (it comes out of the intro).
  bool get selectionIsFirstDrop {
    final p = _dropRun;
    return p != null && !parts.any((q) => q.kicks && q.from < p.from);
  }

  BuildStyle get shownBuild {
    final p = _dropRun;
    return p == null ? BuildStyle.auto : runEdit(edits, p.from, p.to).build;
  }

  /// The build the planner chose for the selected drop (null when it
  /// doesn't say, see [ZaagPlan.buildKinds]).
  BuildStyle? get autoBuild {
    final p = _dropRun;
    final kinds = plan.buildKinds;
    final at = plan.buildDrops;
    if (p == null || kinds.isEmpty || kinds.length != at.length) return null;
    final t = blockStart(p.from);
    final tol = 8 * a.beatSec; // half a block
    for (var i = 0; i < kinds.length; i++) {
      if ((at[i] - t).abs() < tol) return kinds[i];
    }
    return null;
  }

  /// The build into the selected drop. A dive needs a drop before it, so
  /// the first drop can't have one.
  void setBuild(BuildStyle b) {
    final p = _dropRun;
    if (p == null || (b == BuildStyle.dive && selectionIsFirstDrop)) return;
    _perRunOf([p], (x, _) => x.copyWith(build: b));
  }

  // ------------------------------------------------- drop start and stops

  /// Half a block: a plan time this close to a drop's first block belongs
  /// to it (the plan snaps parts to the kick grid).
  double get _nearDrop => 8 * a.beatSec;

  /// How the selected drop starts: the user's pick (auto = the take's).
  DropOpen get shownOpen {
    final p = _dropRun;
    return p == null ? DropOpen.auto : runEdit(edits, p.from, p.to).open;
  }

  /// How the selected drop starts when left to the take: its opening (see
  /// [ZaagPlan.openers]) in the plan without the user's start, else
  /// straight in.
  DropOpen get autoOpen {
    final p = _dropRun;
    if (p == null) return DropOpen.full;
    final t = blockStart(p.from);
    final auto = _autoPlan(p, 'open', (b) => b.copyWith(open: DropOpen.auto));
    for (final op in auto.openers) {
      if ((op.start - t).abs() < _nearDrop) return op.kind;
    }
    return DropOpen.full;
  }

  /// How the selected drop starts (auto: as the take decides).
  void setOpen(DropOpen o) {
    final p = _dropRun;
    if (p == null) return;
    _perRunOf([p], (x, _) => x.copyWith(open: o));
  }

  /// The selected drop's kick part in [pl] (default [plan]), or null.
  Section? _dropSection([ZaagPlan? pl]) {
    final p = _dropRun;
    if (p == null) return null;
    final t = blockStart(p.from);
    for (final s in (pl ?? plan).kickSections) {
      if ((s.start - t).abs() < _nearDrop) return s;
    }
    return null;
  }

  /// The stops / chops the user set for the selected drop (null: the
  /// take's own).
  int? get shownStopCount {
    final p = _dropRun;
    return p == null ? null : runEdit(edits, p.from, p.to).stopCount;
  }

  /// The stops / chops inside the selected drop when left to the take: in
  /// the plan without the user's count.
  int get autoStopCount {
    final p = _dropRun;
    if (p == null) return 0;
    final auto = _autoPlan(p, 'stops', (b) => b.copyWith(stopCount: null));
    final s = _dropSection(auto);
    return s == null ? 0 : stopBarsIn(auto, a, s).length;
  }

  /// The take's script part of the selected drop (-1: none).
  int get _dropScriptIndex {
    final p = _dropRun;
    if (p == null) return -1;
    final t = blockStart(p.from);
    for (var i = 0; i < plan.scriptParts.length; i++) {
      final sp = plan.scriptParts[i];
      if (sp.firstBlock == p.from || (sp.startSec - t).abs() < _nearDrop) {
        return i;
      }
    }
    return -1;
  }

  /// Whether the selected drop plays the Latin chops program
  /// ([Fills.phrase]): it chops every 4th bar itself and takes no stops.
  bool get dropChopsItself {
    final si = _dropScriptIndex;
    return si >= 0 && plan.scriptParts[si].o.fills == Fills.phrase;
  }

  /// The most stops / chops the selected drop has room for (at most 4):
  /// the phrase ends after its opening (see [stopCandidates]), outside
  /// the take's breakdown and before a fade-out or a tape stop's
  /// slow-down (as the take places them, see [stopBeforeEnd]). None in a
  /// drop that chops itself ([dropChopsItself]).
  int get maxStopCount {
    final si = _dropScriptIndex;
    if (si < 0 || dropChopsItself) return 0;
    final part = plan.scriptParts[si];
    final o = previewOptions();
    final open = shownOpen != DropOpen.auto ? shownOpen : autoOpen;
    final fadeStart = fadeFrom(o, a.duration, plan.barSec, plan.fadeBars);
    return stopCandidates(
          part,
          o.pauses,
          open: open,
          breakdownAt: plan.script.part(si).breakdownAt,
          extra: o.randomize == Randomize.lots,
        )
        .where(
          (r) => stopBeforeEnd(
            part,
            r,
            o,
            fadeStart,
            last: si == plan.scriptParts.length - 1,
          ),
        )
        .length
        .clamp(0, 4);
  }

  /// The stops / chops inside the selected drop: 0..4, or null for the
  /// take's own.
  void setStopCount(int? n) {
    final p = _dropRun;
    if (p == null) return;
    final v = n?.clamp(0, 4);
    _perRunOf([p], (x, _) => x.copyWith(stopCount: v));
  }

  /// Every kick part carries its sound on all of its blocks and no other
  /// block carries one: a part that grows, shrinks, splits or merges keeps
  /// one sound, and a block that leaves a part never brings its old sound
  /// into the next part it joins.
  ///
  /// A part made of parts there were before ([was], e.g. two drops merged
  /// through the break between them) gets the first one's whole sound,
  /// defaults included: a setting left automatic there is no gap for the
  /// second one's to fill (as [runEdit] over the whole part would).
  ZaagEdits _syncRuns(ZaagEdits e, List<Part> was) {
    final inRun = List.filled(blocks, false);
    var next = e;
    for (final p in parts) {
      if (!p.kicks) continue;
      final first = was
          .where((o) => o.kicks && o.from < p.to && o.to > p.from)
          .firstOrNull;
      final r = first == null
          ? runEdit(e, p.from, p.to)
          : runEdit(e, math.max(first.from, p.from), math.min(first.to, p.to));
      final idx = [for (var i = p.from; i < p.to && i < blocks; i++) i];
      for (final i in idx) {
        inRun[i] = true;
      }
      next = next.updateBlocks(idx, (b) => _withRun(b, r));
    }
    final outside = [
      for (final i in e.parts.keys)
        if (i < blocks && !inRun[i]) i,
    ];
    return next.updateBlocks(outside, (b) => _withRun(b, const BlockEdit()));
  }

  static BlockEdit _withRun(BlockEdit b, BlockEdit r) => b.copyWith(
    style: r.style,
    pattern: r.pattern,
    fills: r.fills,
    groove: r.groove,
    kickDb: r.kickDb,
    vocalDb: r.vocalDb,
    vocalPump: r.vocalPump,
    build: r.build,
    reroll: r.reroll,
    open: r.open,
    stopCount: r.stopCount,
    perc: r.perc,
    longKicks: r.longKicks,
    flavor: r.flavor,
  );

  // ------------------------------------------------------------ selection

  void selectPartAt(int block) {
    final p = partAt(block.clamp(0, blocks - 1));
    selection = p == null ? null : (p.from, p.to);
    revision++;
    notifyListeners();
  }

  void selectRange(int x, int y) {
    final lo = x < y ? x : y, hi = x < y ? y : x;
    selection = (lo.clamp(0, blocks - 1), (hi + 1).clamp(1, blocks));
    revision++;
    notifyListeners();
  }

  void clearSelection() {
    if (selection == null) return;
    selection = null;
    revision++;
    notifyListeners();
  }

  /// The next (dir 1) or previous (-1) part.
  void selectNextPart(int dir) {
    if (parts.isEmpty) return;
    final s = selection;
    var i = s == null
        ? (dir > 0 ? 0 : parts.length - 1)
        : parts.indexWhere((p) => s.$1 >= p.from && s.$1 < p.to) + dir;
    i = i.clamp(0, parts.length - 1);
    selection = (parts[i].from, parts[i].to);
    revision++;
    notifyListeners();
  }

  // Shift+arrows move one end of the selection (the caret) and keep the
  // other (the anchor); [_caretSel] is the selection they made last, so any
  // other way of selecting starts them afresh.
  int _anchor = 0, _caret = 0;
  (int, int)? _caretSel;

  /// Moves the selection's end by [dir] blocks (Shift+arrows): it grows or
  /// shrinks around where it started. With nothing selected it starts at
  /// block [from].
  void extendSelection(int dir, {int from = 0}) {
    if (blocks == 0) return;
    final s = selection;
    if (s == null) {
      _anchor = _caret = from.clamp(0, blocks - 1);
    } else {
      if (_caretSel != s) {
        _anchor = s.$1;
        _caret = s.$2 - 1;
      }
      _caret = (_caret + dir).clamp(0, blocks - 1);
    }
    selection = (math.min(_anchor, _caret), math.max(_anchor, _caret) + 1);
    _caretSel = selection;
    revision++;
    notifyListeners();
  }

  /// Every block.
  void selectAll() {
    if (blocks == 0) return;
    selection = (0, blocks);
    revision++;
    notifyListeners();
  }

  Iterable<int> get _sel {
    final s = selection;
    if (s == null) return const [];
    return [for (var i = s.$1; i < s.$2; i++) i];
  }

  // ------------------------------------------------------------- commands

  /// [moved]: the parts of [e] are in other places than those shown now.
  void _commit(ZaagEdits e, {bool moved = false}) {
    _endMixDrag();
    _undo.add(jsonEncode(edits.toJson()));
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
    final was = moved ? const <Part>[] : parts;
    edits = service.edits = _here(_withOwn(e));
    replan();
    // The parts may have moved: their sounds follow (see [_syncRuns]).
    final synced = _syncRuns(edits, was);
    if (jsonEncode(synced.toJson()) != jsonEncode(edits.toJson())) {
      edits = synced;
      service.edits = synced;
      replan();
    }
  }

  Arrangement _frozen(List<bool> on) => Arrangement(on, basis);

  /// Kicks on (a drop) or off (a break) in the selection; nothing else
  /// moves.
  void setKicks(bool v) {
    final s = selection;
    if (s == null) return;
    final on = [...plan.blockOn];
    for (var i = s.$1; i < s.$2; i++) {
      on[i] = v;
    }
    _commit(
      edits
          .updateBlocks(_sel, (b) => b.copyWith(kicks: v))
          .withArrangement(_frozen(on)),
    );
  }

  /// Lets auto-complete decide the selection again (nothing moves now).
  void letAutoDecide() {
    if (!pinnedIn) return;
    _commit(
      edits
          .updateBlocks(_sel, (b) => b.copyWith(kicks: null))
          .withArrangement(_frozen([...plan.blockOn])),
    );
  }

  bool get canLonger {
    final p = selectedPart;
    return p != null &&
        p.to + 2 <= blocks &&
        p.label != 'Cut (ending)' &&
        !edits.seams.contains(p.to);
  }

  bool get canShorter {
    final p = selectedPart;
    return p != null && p.to - p.from > 2 && p.label != 'Cut (ending)';
  }

  /// The selected part 8 bars longer (+2 blocks) or shorter (-2).
  void resize(int delta) {
    final p = selectedPart;
    if (p == null) return;
    final on = [...plan.blockOn];
    final List<int> idx;
    final bool v;
    if (delta > 0) {
      if (!canLonger) return;
      idx = [for (var i = p.to; i < p.to + 2; i++) i];
      v = p.kicks;
    } else {
      if (!canShorter) return;
      idx = [for (var i = p.to - 2; i < p.to; i++) i];
      v = !p.kicks;
    }
    for (final i in idx) {
      on[i] = v;
    }
    selection = (p.from, delta > 0 ? p.to + 2 : p.to - 2);
    _commit(
      edits
          .updateBlocks(idx, (b) => b.copyWith(kicks: v))
          .withArrangement(_frozen(on)),
    );
  }

  // ------------------------------------------------------------ part edges

  /// The start of a part (its first block) within [tolSec] of [t], or
  /// null. The ending's cut is no edge to move: the ending sets it.
  int? boundaryNear(double t, double tolSec) {
    int? best;
    var bestD = tolSec;
    for (var i = 1; i < parts.length; i++) {
      final p = parts[i];
      if (p.label == 'Cut (ending)' || p.kicks == parts[i - 1].kicks) continue;
      final d = (blockStart(p.from) - t).abs();
      if (d <= bestD) {
        best = p.from;
        bestD = d;
      }
    }
    return best;
  }

  /// The parts on both sides of [boundary], or null when it is no edge.
  (Part, Part)? _sides(int boundary) {
    final i = parts.indexWhere((p) => p.from == boundary);
    if (i <= 0 || parts[i].label == 'Cut (ending)') return null;
    // (Two side by side of the user's: each is as long as it is.)
    if (parts[i - 1].kicks == parts[i].kicks) return null;
    return (parts[i - 1], parts[i]);
  }

  /// The edge at [boundary] can move to block [to]: both parts keep at
  /// least 2 blocks (the intro 1), and it stays before the ending's cut.
  bool canMoveEdge(int boundary, int to) {
    final s = _sides(boundary);
    if (s == null || to == boundary) return false;
    final (l, r) = s;
    final minLeft = l.from == 0 && !l.kicks ? 1 : 2;
    return to - l.from >= minLeft && r.to - to >= 2;
  }

  /// Moves the edge between two parts to block [to]: the blocks it passes
  /// change sides (and are pinned there); nothing else moves.
  void moveEdge(int boundary, int to) {
    if (!canMoveEdge(boundary, to)) return;
    final (l, r) = _sides(boundary)!;
    final idx = to > boundary
        ? [for (var i = boundary; i < to; i++) i]
        : [for (var i = to; i < boundary; i++) i];
    final v = to > boundary ? l.kicks : r.kicks;
    final on = [...plan.blockOn];
    for (final i in idx) {
      on[i] = v;
    }
    // A selected part follows its edge.
    final s = selection;
    if (s == (l.from, l.to)) selection = (l.from, to);
    if (s == (r.from, r.to)) selection = (to, r.to);
    _commit(
      edits
          .updateBlocks(idx, (b) => b.copyWith(kicks: v))
          .withArrangement(_frozen(on)),
    );
  }

  /// The blocks a break of [len] blocks at [atBlock] would take: in a
  /// drop, an even number of blocks from its start, leaving at least 2
  /// blocks of the drop on each side. null when it doesn't fit.
  (int, int)? _splitAt(int atBlock, int len) {
    final p = partAt(atBlock.clamp(0, blocks - 1));
    if (p == null || !p.kicks) return null;
    final off = ((atBlock - p.from) / 2).round() * 2;
    final from = p.from + off, to = from + len;
    if (off < 2 || p.to - to < 2) return null;
    return (from, to);
  }

  bool canSplitAt(int atBlock, {int len = 2}) => _splitAt(atBlock, len) != null;

  /// Splits the drop at [atBlock] in two with a break of [len] blocks.
  void splitWithBreak(int atBlock, {int len = 2}) {
    final r = _splitAt(atBlock, len);
    if (r == null) {
      _say('Too close to the edge of a drop to split it there.');
      notifyListeners();
      return;
    }
    final idx = [for (var i = r.$1; i < r.$2; i++) i];
    final on = [...plan.blockOn];
    for (final i in idx) {
      on[i] = false;
    }
    selection = r;
    _commit(
      edits
          .updateBlocks(idx, (b) => b.copyWith(kicks: false))
          .withArrangement(_frozen(on)),
    );
  }

  /// The first drop in the selection and the next drop after it.
  (Part, Part)? get _mergePair {
    final runs = _selRuns;
    if (runs.isEmpty) return null;
    final p = runs.first;
    for (final q in parts) {
      if (q.kicks && q.from >= p.to) return (p, q);
    }
    return null;
  }

  bool get canMergeWithNext => _mergePair != null;

  /// Kicks through the break between the selected drop and the next one,
  /// so they play as one drop (its sound is the first drop's, see
  /// [runEdit]).
  void mergeWithNext() {
    final m = _mergePair;
    if (m == null) return;
    final (p, q) = m;
    final idx = [for (var i = p.to; i < q.from; i++) i];
    final on = [...plan.blockOn];
    for (final i in idx) {
      on[i] = true;
    }
    selection = (p.from, q.to);
    _commit(
      edits
          .updateBlocks(idx, (b) => b.copyWith(kicks: true))
          .withSeams({
            for (final b in edits.seams)
              if (b <= p.from || b > q.from) b,
          })
          .withArrangement(_frozen(on)),
    );
  }

  // ---------------------------------------------------------- copy, paste

  _Clip? _clip;

  /// Remembers the selection's pitch and stops per block, and the sound of
  /// its first drop (never its kicks: pasting doesn't move parts).
  void copySelection() {
    final s = selection;
    if (s == null) return;
    final runs = _selRuns;
    _clip = _Clip([
      for (var i = s.$1; i < s.$2; i++)
        BlockEdit(pitch: edits.parts[i]?.pitch ?? 0, stop: edits.stopAt(i)),
    ], runs.isEmpty ? null : runEdit(edits, runs.first.from, runs.first.to));
    _say(
      'Copied ${selectionTitle.toLowerCase()}: kick pitch, stops and sound.',
    );
    notifyListeners();
  }

  bool get canPaste => _clip != null && selection != null;

  /// The copied pitch and stops, repeated over the selection, and the
  /// copied sound on every drop the selection touches.
  void pasteToSelection() {
    final clip = _clip, s = selection;
    if (clip == null || s == null) return;
    var next = edits;
    for (var i = s.$1; i < s.$2; i++) {
      final c = clip.blocks[(i - s.$1) % clip.blocks.length];
      next = next.updateBlocks([
        i,
      ], (b) => b.copyWith(pitch: c.pitch, stop: c.stop));
    }
    final run = clip.run;
    if (run != null) {
      for (final p in _selRuns) {
        next = next.updateBlocks([
          for (var i = p.from; i < p.to; i++) i,
        ], (b) => _withRun(b, run));
      }
    }
    if (jsonEncode(next.toJson()) != jsonEncode(edits.toJson())) {
      _commit(next);
    }
  }

  /// Kick pitch up/down a semitone: the selection's, or the whole song's.
  void nudgePitch(int d) {
    if (selection == null) {
      final p = (edits.pitch + d).clamp(-12, 12);
      if (p != edits.pitch) _commit(edits.withPitch(p));
      return;
    }
    final next = edits.updateBlocks(_sel, (b) {
      final total = (edits.pitch + b.pitch + d).clamp(-12, 12);
      return b.copyWith(pitch: total - edits.pitch);
    });
    if (jsonEncode(next.toJson()) != jsonEncode(edits.toJson())) {
      _commit(next);
    }
  }

  void resetPitch() {
    if (selection == null) {
      if (edits.pitch != 0) _commit(edits.withPitch(0));
      return;
    }
    if (!_sel.any((i) => (edits.parts[i]?.pitch ?? 0) != 0)) return;
    _commit(edits.updateBlocks(_sel, (b) => b.copyWith(pitch: 0)));
  }

  /// The stop at the end of the selection.
  void setStop(PartStop s) {
    final sel = selection;
    if (sel == null || edits.stopAt(sel.$2 - 1) == s) return;
    _commit(edits.updateBlocks([sel.$2 - 1], (b) => b.copyWith(stop: s)));
  }

  /// The next stop at the end of the selection: auto, none, kicks, silence.
  void cycleStop() {
    if (selection == null) return;
    setStop(PartStop.values[(shownStop.index + 1) % PartStop.values.length]);
  }

  /// No stops anywhere in the selection.
  void removeStops() {
    if (selection == null) return;
    _commit(edits.updateBlocks(_sel, (b) => b.copyWith(stop: PartStop.none)));
  }

  /// Fills in the blocks you didn't set yourself, around the ones you did.
  void autoComplete() {
    final old = [...plan.blockOn];
    final pins = edits.parts.values.where((b) => b.kicks != null).length;
    _commit(edits.withArrangement(null));
    final changed = <int>{
      for (var i = 0; i < old.length && i < plan.blockOn.length; i++)
        if (old[i] != plan.blockOn[i]) i,
    };
    flash = changed;
    flashId++;
    _say(
      changed.isEmpty
          ? 'Nothing to fill in: everything already fits.'
          : 'Filled in around your $pins pinned blocks: '
                '${changed.length} blocks changed.',
    );
    notifyListeners();
  }

  /// The changes are what render [r] was made with again (Undo takes it
  /// back): an earlier render of this song and take, the one the player
  /// compares with (not always the result just before this one).
  void restoreEditsOf(ZaagResult r) {
    final cur = result;
    if (cur == null || r.input != cur.input || r.take != cur.take) return;
    var p =
        _editsOf(r.editsJson) ??
        ZaagEdits.empty(cur.input, _made.bars ~/ 4, _made.cut);
    if (!_canShow(p)) return;
    // (Where they don't say on which beat they are: it is that render's.)
    if (p.grid == null && !p.melody.isEmpty && r.analysis != null) {
      p = p.at(Analysis.fromJson(r.analysis!));
    }
    p = _here(p);
    if (jsonEncode(p.toJson()) == jsonEncode(edits.toJson())) {
      return;
    }
    _commit(p, moved: !sameBars(p.cut, edits.cut));
    _say('Back to the changes of the render before (Undo takes it back).');
    notifyListeners();
  }

  /// How this edit ends, and a change of it (the settings stay as they are:
  /// the next new edit ends as they say).
  Ending get ending => edits.ending ?? service.options.ending;
  void setEnding(Ending e) {
    if (e == ending) return;
    _autoEnding = false;
    _commit(edits.withEnding(e == service.options.ending ? null : e));
  }

  void resetAll() {
    if (edits.isEmpty) return;
    final (e, all) = _resetOrder();
    if (jsonEncode(e.toJson()) != jsonEncode(edits.toJson())) {
      _commit(e, moved: true);
    }
    _say(
      all
          ? 'All changes reset (Undo brings them back).'
          : 'All changes reset, but the parts stay in your order: this edit '
                'was made with it. Zaagify! makes a new one.',
    );
    notifyListeners();
  }

  void undo() {
    _endMixDrag();
    if (_undo.isEmpty) return;
    _redo.add(jsonEncode(edits.toJson()));
    edits = _here(ZaagEdits.fromJson(jsonDecode(_undo.removeLast()) as Map));
    service.edits = edits;
    replan();
  }

  void redo() {
    _endMixDrag();
    if (_redo.isEmpty) return;
    _undo.add(jsonEncode(edits.toJson()));
    edits = _here(ZaagEdits.fromJson(jsonDecode(_redo.removeLast()) as Map));
    service.edits = edits;
    replan();
  }

  // ---------------------------------------------------------- single kicks

  /// The plan's kicks with their positions (see [planKicksOf]).
  List<PlanKick> kicks = const [];
  Map<int, int> _kickIdx = const {};
  Map<int, List<PlanKick>> _byBar = const {};

  /// The longest any kick rings, seconds (how far back one may reach under
  /// the pointer).
  double longestRing = 0;

  /// Selected kicks, by their position ([tickOf]); deleted spots too (they
  /// show as ghosts, so they can be brought back).
  Set<int> hitSel = {};
  int? _hitAnchor;

  /// Regenerate copies the kept kicks' bars instead of following them.
  bool followExactly = false;

  /// Moving a kick up or down keeps it on the notes of its bar's key.
  bool get snapToScale => service.editorSnapToScale;
  set snapToScale(bool v) {
    service.editorSnapToScale = v;
    service.save();
    notifyListeners();
  }

  final _regenRandom = math.Random();

  void _indexKicks() {
    kicks = planKicksOf(plan, a);
    _kickIdx = {for (var i = 0; i < kicks.length; i++) kicks[i].tick: i};
    _byBar = {};
    longestRing = 0;
    for (final k in kicks) {
      (_byBar[k.bar] ??= []).add(k);
      if (k.hit.hold != null) longestRing = math.max(longestRing, k.hit.maxLen);
    }
    hitSel = {
      for (final t in hitSel)
        if (_kickIdx.containsKey(t) || edits.kicks.at(t)?.deleted == true) t,
    };
  }

  /// The first of [kicks] at or after [t] seconds (their count if none).
  int firstKickAfter(double t) {
    var lo = 0, hi = kicks.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (kicks[mid].hit.t < t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Whether [bar] plays: it has kicks, or a long one rings on over it.
  bool _plays(int bar) => _byBar.containsKey(bar) || ringsInto(_byBar, bar);

  PlanKick? kickAt(int tick) {
    final i = _kickIdx[tick];
    return i == null ? null : kicks[i];
  }

  /// The user's change at a kick's spot, if any.
  KickEdit? editAt(int tick) => edits.kicks.at(tick);

  /// Deleted kicks (drawn as ghosts where they were).
  List<KickEdit> get deletedKicks => [
    for (final e in edits.kicks.hits.values)
      if (e.deleted) e,
  ];

  List<PlanKick> get selectedKicks => [
    for (final t in hitSel)
      if (kickAt(t) != null) kickAt(t)!,
  ]..sort((x, y) => x.index.compareTo(y.index));

  bool get hasKickSelection => hitSel.isNotEmpty;

  /// Selects the kick at [tick]: alone, added to / taken from the
  /// selection ([toggle]), or every kick from the last one picked to it
  /// ([range]).
  void selectKick(int tick, {bool toggle = false, bool range = false}) {
    noteSel = {};
    final anchor = _hitAnchor;
    if (range && anchor != null) {
      final lo = math.min(anchor, tick), hi = math.max(anchor, tick);
      hitSel = {
        ...hitSel,
        for (final k in kicks)
          if (k.tick >= lo && k.tick <= hi) k.tick,
      };
    } else if (toggle) {
      hitSel = {...hitSel};
      if (!hitSel.remove(tick)) hitSel.add(tick);
      _hitAnchor = tick;
    } else {
      hitSel = {tick};
      _hitAnchor = tick;
    }
    revision++;
    notifyListeners();
  }

  /// Selects [ticks] (a box drawn over them), or adds them ([add]).
  void selectKicks(Iterable<int> ticks, {bool add = false}) {
    noteSel = {};
    hitSel = {if (add) ...hitSel, ...ticks};
    if (ticks.isNotEmpty) _hitAnchor = ticks.first;
    revision++;
    notifyListeners();
  }

  /// Nothing selected: no part, kick or note (a click on an empty spot).
  void clearAllSelection() {
    if (selection == null && hitSel.isEmpty && noteSel.isEmpty) return;
    selection = null;
    hitSel = {};
    noteSel = {};
    revision++;
    notifyListeners();
  }

  void clearKickSelection() {
    if (hitSel.isEmpty) return;
    hitSel = {};
    revision++;
    notifyListeners();
  }

  /// The note a kick plays, by name (the parts' pitch included), or would play
  /// [by] semitones from where it is.
  String noteName(PlanKick k, {int by = 0}) =>
      noteNames[((a.key.root + k.rel + _partShift(k) + by) % 12 + 12) % 12];

  /// Whether a kick there has metal with a pitch of its own over a low that
  /// plays the note.
  bool get ownMetal {
    final s = selection;
    return kicks.any(
      (k) => k.keeps && (s == null || k.bar ~/ 4 >= s.$1 && k.bar ~/ 4 < s.$2),
    );
  }

  int _partShift(PlanKick k) => k.hit.shift - k.planned.shift;

  /// How much of what is saved as the semitones of [k] (what it plays now, and
  /// more the user adds to it) came with its notes and not from the user, where
  /// [e] is what was saved so far: with nothing saved, all of it (a run that
  /// steps up). A kick that keeps its pitch plays only the user's
  /// ([PlanKick.keeps]).
  int _autoOf(PlanKick k, KickEdit? e) => k.keeps
      ? 0
      : e?.snap == null
      ? k.planned.shift
      : e!.auto;

  /// "bar 9, beat 3" (and the 16th when it is between beats).
  String whereOf(double pos) {
    final bar = (pos / 4).floor();
    final inBar = pos - 4 * bar;
    final beat = inBar.floor();
    final six = ((inBar - beat) * 4).round();
    return 'bar ${bar + 1}, beat ${beat + 1}${six > 0 && six < 4 ? ' +$six/16' : ''}';
  }

  /// What the kick's tooltip says: its note, where it is and what the user
  /// did with it.
  String kickInfo(PlanKick k) {
    final e = editAt(k.tick);
    final own = ownKickOf(k);
    final state = <String>[
      if (own != null)
        '${own.kick.name}'
            '${stateOf(own.style) == OwnState.onlyHere ? ' $_onlyHere' : ''}',
      if (e?.snap?.move?.beats.first.gallop case final g?)
        'gallop: ${g.label.toLowerCase()}',
      if (e?.mark == KickMark.keep) 'kept',
      if (e?.mark == KickMark.bad) 'marked bad',
      if (e?.added == true && !e!.gen) 'added by you',
      if (e?.from != null) 'moved',
      if (e?.gen == true) 'new',
      if (k.hit.hold case final hold?)
        '${hold.high != HighTone.none ? 'high' : 'long'}, '
            '${beatsLabel(lengthOf(k))}',
      if (e?.movedBy(keeps: k.keeps) case final by? when by != 0)
        '${by > 0 ? '+' : ''}$by st',
    ];
    return '${noteName(k)} · ${whereOf(k.pos)}'
        '${state.isEmpty ? '' : ' · ${state.join(', ')}'}';
  }

  /// Commits [next] kick edits as one step (nothing when they are the
  /// same).
  void _commitKicks(KickEdits next) {
    if (jsonEncode(next.toJson()) == jsonEncode(edits.kicks.toJson())) return;
    _commit(edits.withKicks(next));
  }

  /// The selected kicks get [m]: keep (locked as they play now), bad (to
  /// be replaced) or none (the mark goes; a plain kept kick is the
  /// planner's again, a deleted one comes back).
  void markKicks(KickMark m) {
    if (hitSel.isEmpty) return;
    var next = edits.kicks;
    for (final t in hitSel) {
      final e = next.at(t);
      final k = kickAt(t);
      if (e != null && e.deleted) {
        // A deleted kick: any mark brings it back.
        next = next.remove(t);
        continue;
      }
      if (k == null) continue;
      switch (m) {
        case KickMark.keep:
          next = next.put(
            (e ?? KickEdit(k.pos)).copyWith(
              mark: KickMark.keep,
              snap: e?.snap ?? KickSnap.of(k.planned),
              semi: k.planned.shift,
              auto: _autoOf(k, e),
              gen: false,
            ),
          );
        case KickMark.bad:
          next = next.put((e ?? KickEdit(k.pos)).copyWith(mark: KickMark.bad));
        case KickMark.none:
          if (e == null) break;
          final plain = e.from == null && e.semi == 0 && !e.added && !e.gen;
          next = plain
              ? next.remove(t)
              : next.put(e.copyWith(mark: KickMark.none));
      }
    }
    _commitKicks(next);
    final n = hitSel.length;
    _say(switch (m) {
      KickMark.keep =>
        'Kept $n kick${n == 1 ? '' : 's'}: they stay as they are and new '
            'ones follow them.',
      KickMark.bad =>
        'Marked $n kick${n == 1 ? '' : 's'} bad: new kicks replace '
            '${n == 1 ? 'it' : 'them'}.',
      KickMark.none => 'Marks cleared.',
    });
    notifyListeners();
  }

  /// Takes the selected kicks out (Undo brings them back).
  void deleteKicks() {
    if (hitSel.isEmpty) return;
    var next = edits.kicks;
    var n = 0;
    for (final t in hitSel) {
      final k = kickAt(t);
      if (k == null) continue;
      n++;
      next = _without(next, k);
    }
    if (n == 0) return;
    hitSel = {};
    _commitKicks(next);
    _say('Deleted $n kick${n == 1 ? '' : 's'} (Undo brings them back).');
    notifyListeners();
  }

  /// [next] with kick [k] taken out.
  KickEdits _without(KickEdits next, PlanKick k) {
    final e = next.at(k.tick);
    if (e != null && e.added) return next.remove(k.tick);
    if (e != null && e.from != null) {
      return next.remove(k.tick).put(KickEdit(e.from!, deleted: true));
    }
    if (e != null && e.gen && edits.kicks.owned.contains(k.bar)) {
      return next.remove(k.tick);
    }
    return next.put(KickEdit(k.pos, deleted: true));
  }

  /// A 16th of a beat, in beats.
  static const sixteenth = 0.25;

  /// Adds a kick at [t] (snapped to the 16th grid unless [free]): it plays
  /// like the nearest kick of its bar, on the bar's note (plus [semi]),
  /// and is kept. In a long kick of the style's rhythm it is the rest of
  /// that one. Only in bars that have kicks.
  bool addKickAt(double t, {bool free = false, int semi = 0}) {
    var pos = kickPosOf(a, t);
    if (!free) pos = (pos / sixteenth).round() * sixteenth;
    final bar = (pos / 4).floor();
    // (Not a synth on its own over a resting beat: no kick to go by.)
    List<PlanKick> whole(int bar) => [
      for (final k in _byBar[bar] ?? const <PlanKick>[])
        if (k.planned.hp <= 0 || k.planned.duck > 0) k,
    ];
    var inBar = whole(bar);
    // (Under a long kick: like the kicks of the bar it started in.)
    for (var b = bar - 1; inBar.isEmpty && b >= 0 && ringsInto(_byBar, bar);) {
      inBar = whole(b--);
    }
    if (inBar.isEmpty) inBar = _byBar[bar] ?? const [];
    if (inBar.isEmpty) {
      _say('No kicks in this bar: make it a drop first (K on the part).');
      notifyListeners();
      return false;
    }
    final tick = tickOf(pos);
    if (kickAt(tick) != null) {
      selectKick(tick);
      return false;
    }
    // The nearest kick that plays the bar's note gives the sound.
    final step = bar < plan.barNotes.length && !_byBar.containsKey(bar)
        ? foldStep(plan.barNotes[bar] - a.key.root)
        : barStep(inBar);
    final under = kicks.where((k) => k.pos < pos - 0.01).lastOrNull;
    final rest = under?.planned.hold != null && under!.planned.hold!.own
        ? restOfHold(
            under.planned.withHold(
              under.planned.hold!.copyWith(
                beats: under.hit.maxLen / a.beatSec,
                beatSec: a.beatSec,
              ),
            ),
            under.hit.t + (pos - under.pos) * a.beatSec,
          )
        : null;
    final plain = inBar.where((k) => k.planned.rise == 0);
    final src = rest != null
        ? under!
        : (plain.isEmpty ? inBar : plain).reduce(
            (x, y) => (x.pos - pos).abs() <= (y.pos - pos).abs() ? x : y,
          );
    final snap = KickSnap.of(src.planned).withStep(step ?? src.planned.step);
    final short = KickSnap(
      bank: snap.bank,
      step: snap.step,
      gain: snap.gain,
      duck: snap.duck,
      lp: snap.lp,
      gateFade: src.planned.hold == null ? snap.gateFade : kChokeFade,
      low: snap.low,
      own: snap.own,
    );
    final base = rest == null ? short : short.withHold(rest.hold);
    final next = edits.kicks.put(
      KickEdit(pos, mark: KickMark.keep, snap: base, semi: semi, added: true),
    );
    hitSel = {tick};
    _hitAnchor = tick;
    _commitKicks(next);
    _say(
      'Added a kick at ${whereOf(pos)} (kept)'
      '${rest == null ? '' : ': the long kick goes on from there'}.',
    );
    notifyListeners();
    return true;
  }

  /// [d] semitones from kick [k]'s note, kept on its bar's key when
  /// [snapToScale] is on (the nearest note of the key in that direction).
  int snapSemi(PlanKick k, int d) {
    if (!snapToScale || d == 0) return d;
    final key = a.keyAt(k.bar.clamp(0, math.max(0, a.bars - 1)));
    final sc = scaleOf(key.root, key.minor);
    final root = a.key.root + k.rel + _partShift(k);
    bool fits(int x) => sc.contains(((root + x) % 12 + 12) % 12);
    if (fits(d)) return d;
    // The nearest note of the key, toward the way it was moved.
    for (var i = 1; i <= 2; i++) {
      final x = d + (d > 0 ? i : -i);
      if (fits(x)) return x;
      final y = d - (d > 0 ? i : -i);
      if (y != 0 && y.sign == d.sign && fits(y)) return y;
    }
    return d;
  }

  /// Moves the selected kicks by [dBeats] (beats) and [dSemi] semitones;
  /// they are kept where they land.
  void moveKicks(double dBeats, int dSemi) {
    final sel = selectedKicks;
    if (sel.isEmpty || (dBeats.abs() < 1e-6 && dSemi == 0)) return;
    var next = edits.kicks;
    final moved = <KickEdit>[];
    for (final k in sel) {
      final e = next.at(k.tick);
      next = next.remove(k.tick);
      final pos = k.pos + dBeats;
      final bar = (pos / 4).floor();
      if (pos < 0 || (e?.take ?? 0) == 0 && !_plays(bar)) continue;
      final isNew = e?.added ?? false;
      final inOwned = (e?.gen ?? false) && edits.kicks.owned.contains(k.bar);
      final from = e?.from ?? (isNew || inOwned ? null : k.pos);
      moved.add(
        KickEdit(
          pos,
          mark: KickMark.keep,
          snap: e?.snap ?? KickSnap.of(k.planned),
          from: from != null && tickOf(from) == tickOf(pos) ? null : from,
          semi: (k.planned.shift + (snapToScale ? snapSemi(k, dSemi) : dSemi))
              .clamp(-24, 24),
          auto: _autoOf(k, e),
          added: isNew,
          take: e?.take ?? 0,
        ),
      );
    }
    for (final m in moved) {
      next = next.put(m);
    }
    hitSel = {for (final m in moved) m.tick};
    _commitKicks(next);
    final n = moved.length;
    _say(
      n == 0
          ? 'Kicks can only go where a bar has kicks.'
          : 'Moved $n kick${n == 1 ? '' : 's'} (kept).',
    );
    notifyListeners();
  }

  /// How far the start of kick [k] moves when it is dragged [dBeats]
  /// (later when positive) with its end staying put: on the 16th grid,
  /// leaving a 16th of the kick at least and [kMaxHoldBeats] at most, not
  /// before the song's start nor onto a kept kick before it.
  double trimmedStart(PlanKick k, double dBeats) {
    final was = lengthOf(k);
    var d = (dBeats / sixteenth).round() * sixteenth;
    d = d.clamp(was - kMaxHoldBeats, was - sixteenth).toDouble();
    d = math.max(d, -(k.pos / sixteenth).floor() * sixteenth);
    for (var i = k.index - 1; i >= 0 && d < 0; i--) {
      final x = kicks[i];
      if (x.pos <= k.pos + d - 0.01) break;
      if (edits.kicks.at(x.tick)?.locked ?? false) {
        d = math.max(d, x.pos + sixteenth - k.pos);
        break;
      }
    }
    return d;
  }

  /// The start of the selected kicks [dBeats] later (earlier when
  /// negative) while their end stays where it is: they get shorter or
  /// longer from the front. Kicks under the new front are taken out; kept
  /// like any kick the user shaped.
  void trimKickStart(double dBeats) {
    final sel = selectedKicks;
    if (sel.isEmpty) return;
    var next = edits.kicks;
    final out = <int>{};
    final moved = <KickEdit>[];
    var now = 0.0;
    for (final k in sel) {
      if (out.contains(k.tick)) continue;
      final was = lengthOf(k);
      final d = trimmedStart(k, dBeats);
      if (d.abs() < 0.01) continue;
      final pos = k.pos + d;
      if ((editAt(k.tick)?.take ?? 0) == 0 && !_plays((pos / 4).floor())) {
        continue;
      }
      final len = was - d;
      now = len;
      final e = next.at(k.tick);
      final snap = e?.snap ?? KickSnap.of(k.planned);
      final held = len > 0.5 && (snap.hold != null || len > was);
      for (var i = k.index - 1; i >= 0; i--) {
        final x = kicks[i];
        if (x.pos <= pos - 0.01) break;
        out.add(x.tick);
        next = _without(next, x);
      }
      next = next.remove(k.tick);
      final isNew = e?.added ?? false;
      final inOwned = (e?.gen ?? false) && edits.kicks.owned.contains(k.bar);
      final from = e?.from ?? (isNew || inOwned ? null : k.pos);
      // Moved here before, onto a kick of the planner's: that one stays
      // out while this kick still rings over it.
      if (d < 0 && (e?.from != null || isNew)) {
        next = next.put(KickEdit(k.pos, deleted: true));
      }
      moved.add(
        KickEdit(
          pos,
          mark: KickMark.keep,
          snap: held
              ? snap.withHold(
                  (snap.hold ?? _holdLike(k)).copyWith(
                    beats: len,
                    beatSec: a.beatSec,
                  ),
                )
              : snap.withHold(null).withCap(len * a.beatSec),
          from: from != null && tickOf(from) == tickOf(pos) ? null : from,
          semi: k.planned.shift,
          auto: _autoOf(k, e),
          added: isNew,
          take: e?.take ?? 0,
        ),
      );
    }
    if (moved.isEmpty) return;
    for (final m in moved) {
      next = next.put(m);
    }
    hitSel = {for (final m in moved) m.tick};
    _commitKicks(next);
    final n = moved.length;
    _say(
      '${n == 1 ? 'The kick is now' : '$n kicks are now up to'} '
      '${beatsLabel(now)} long (from its start)'
      '${out.isEmpty ? '' : ', ${out.length} kick${out.length == 1 ? '' : 's'} under it taken out'}.',
    );
    notifyListeners();
  }

  /// How long kick [k] rings, in beats (to the nearest 16th).
  double lengthOf(PlanKick k) => math.max(
    sixteenth,
    (k.hit.maxLen / a.beatSec / sixteenth).round() * sixteenth,
  );

  /// "2 beats", "3/16", "1 1/4 beats".
  static String beatsLabel(double b) {
    final six = (b * 4).round();
    if (six < 4) return six == 2 ? '1/2 beat' : '$six/4 beat';
    final rest = switch (six % 4) {
      1 => ' 1/4',
      2 => ' 1/2',
      3 => ' 3/4',
      _ => '',
    };
    return '${six ~/ 4}$rest beat${six == 4 ? '' : 's'}';
  }

  /// The length kick [k] gets when its end moves by [dBeats]: on the 16th
  /// grid, from a 16th to [kMaxHoldBeats], up to the next kept kick.
  double resizedLength(PlanKick k, double dBeats) {
    var len = ((lengthOf(k) + dBeats) / sixteenth).round() * sixteenth;
    for (var i = k.index + 1; i < kicks.length; i++) {
      final n = kicks[i];
      if (n.pos >= k.pos + len - 0.01) break;
      if (edits.kicks.at(n.tick)?.locked ?? false) {
        len = n.pos - k.pos;
        break;
      }
    }
    return len.clamp(sixteenth, kMaxHoldBeats);
  }

  /// The selected kicks [dBeats] longer (shorter when negative), kept like
  /// any kick the user shaped. Made longer, a kick is held on its note (a
  /// long kick) and the kicks under its new length are taken out, up to
  /// the next kept one.
  /// With [to], every selected kick gets that length in beats instead;
  /// with [fill], each one rings up to the next kick.
  void resizeKicks(double dBeats, {double? to, bool fill = false}) {
    final sel = selectedKicks;
    if (sel.isEmpty) return;
    var next = edits.kicks;
    final out = <int>{};
    var n = 0;
    var now = 0.0;
    for (final k in sel) {
      if (out.contains(k.tick)) continue;
      final was = lengthOf(k);
      var d = to == null ? dBeats : to - was;
      if (fill) {
        if (k.index + 1 >= kicks.length) continue;
        d = kicks[k.index + 1].pos - k.pos - was;
      }
      final len = resizedLength(k, d);
      if ((len - was).abs() < 0.01) continue;
      n++;
      now = len;
      final e = next.at(k.tick);
      final snap = e?.snap ?? KickSnap.of(k.planned);
      // Half a beat and less is a short kick, not a held one.
      final held = len > 0.5 && (snap.hold != null || len > was);
      next = next.put(
        (e ?? KickEdit(k.pos)).copyWith(
          mark: KickMark.keep,
          snap: held
              ? snap.withHold(
                  (snap.hold ?? _holdLike(k)).copyWith(
                    beats: len,
                    beatSec: a.beatSec,
                  ),
                )
              : snap.withHold(null).withCap(len * a.beatSec),
          semi: k.planned.shift,
          auto: _autoOf(k, e),
          gen: false,
        ),
      );
      for (var i = k.index + 1; i < kicks.length; i++) {
        final x = kicks[i];
        if (x.pos >= k.pos + len - 0.01) break;
        out.add(x.tick);
        next = _without(next, x);
      }
    }
    if (n == 0) return;
    hitSel = hitSel.difference(out);
    _commitKicks(next);
    _say(
      '${n == 1 ? 'The kick is now' : '$n kicks are now up to'} '
      '${beatsLabel(now)} long'
      '${out.isEmpty ? '' : ' (${out.length} kick${out.length == 1 ? '' : 's'} under it taken out)'}.',
    );
    notifyListeners();
  }

  /// The hold a kick of [k]'s part gets: the growl of its nearest long
  /// kick, on the part's kick beats.
  KickHold _holdLike(PlanKick k) {
    PlanKick? near;
    for (final x in kicks) {
      if (x.planned.hold == null) continue;
      // (One of the user's is no measure for the others.)
      if (x.planned.own != null && k.planned.own == null) continue;
      if (near == null || (x.pos - k.pos).abs() < (near.pos - k.pos).abs()) {
        near = x;
      }
    }
    var perBeat = result!.kickRatio.toDouble();
    for (final p in plan.scriptParts) {
      if (p.startSec <= k.hit.t + 1e-3) perBeat = p.perBar / 4;
    }
    if (near != null && (near.pos - k.pos).abs() > 64) near = null;
    return KickHold(
      1,
      k: perBeat,
      growl: near?.planned.hold!.growl ?? HoldGrowl.beat,
      beatSec: a.beatSec,
      own: near?.planned.hold!.own ?? false,
    );
  }

  /// The kick at [tick] in two from [beat] on (beats from the first downbeat),
  /// each on its own hit. False: it is too short there.
  bool splitKickAt(int tick, double beat, {double snap = sixteenth}) {
    final k = kickAt(tick);
    if (k == null) return false;
    final len = lengthOf(k);
    final by = snap <= 0 ? sixteenth : math.min(snap, sixteenth * 2);
    final at = ((beat - k.pos) / by).round() * by;
    if (at < sixteenth - 0.01 || at > len - sixteenth + 0.01) {
      _say('Too short to cut there: pick a spot inside a long kick.');
      notifyListeners();
      return false;
    }
    final e = edits.kicks.at(tick);
    final snapped = e?.snap ?? KickSnap.of(k.planned);
    final like = snapped.hold ?? k.hit.hold ?? _holdLike(k);
    KickSnap piece(double beats) => beats > 0.5
        ? snapped.withHold(like.copyWith(beats: beats, beatSec: a.beatSec))
        : snapped.withHold(null).withCap(beats * a.beatSec);
    final pos = k.pos + at;
    var next = edits.kicks;
    final there = kickAt(tickOf(pos));
    if (there != null) next = _without(next, there);
    next = next
        .put(
          (e ?? KickEdit(k.pos)).copyWith(
            mark: KickMark.keep,
            snap: piece(at),
            semi: k.planned.shift,
            auto: _autoOf(k, e),
            gen: false,
          ),
        )
        .put(
          KickEdit(
            pos,
            mark: KickMark.keep,
            snap: piece(len - at),
            semi: k.planned.shift,
            auto: _autoOf(k, e),
            added: true,
            take: e?.take ?? 0,
          ),
        );
    hitSel = {tickOf(pos)};
    _commitKicks(next);
    _say('Cut in two at ${whereOf(pos)}.');
    notifyListeners();
    return true;
  }

  /// The selected melody notes [beats] later and [semi] semitones up.
  void shiftNotes(double beats, int semi) {
    final d = beats * a.beatSec;
    if (d == 0 && semi == 0) return;
    _onNotes((n, e) {
      final up = n.planned!.kind.tune
          ? (n.planned!.midi + e.shift + semi).clamp(24, 108) - n.planned!.midi
          : e.shift;
      final move = math.max(e.move + d, -n.planned!.t);
      return e.copyWith(shift: up, move: move);
    }, (x) => x.copyWith(t: x.t + d, midi: x.midi + semi));
  }

  /// The kicks a chop goes to: the selected ones of a beat or longer; with
  /// none selected, the long kicks of the selected blocks (of the part at
  /// block [fallback] without a selection).
  List<PlanKick> chopTargets({int? fallback}) {
    final picked = [
      for (final k in selectedKicks)
        if (lengthOf(k) >= 1) k,
    ];
    if (hitSel.isNotEmpty) return picked;
    var s = selection;
    if (s == null && fallback != null && blocks > 0) {
      final p = partAt(fallback.clamp(0, blocks - 1));
      if (p != null) s = (p.from, p.to);
    }
    if (s == null) return const [];
    final (from, to) = s;
    return [
      for (final k in kicks)
        if (k.hit.hold != null &&
            lengthOf(k) >= 1 &&
            k.block >= from &&
            k.block < to)
          k,
    ];
  }

  /// Chops the kicks of [chopTargets] into pieces ([chopPieces]) on their
  /// own note, each piece kept like any kick the user shaped (one Undo
  /// step).
  void chopKicks(ChopStyle style, {int? fallback}) {
    final targets = chopTargets(fallback: fallback);
    if (targets.isEmpty) {
      _say('No long kick here to chop: pick one, or a part that has them.');
      notifyListeners();
      return;
    }
    final wasPicked = hitSel.isNotEmpty;
    var next = edits.kicks;
    final made = <int>{};
    var n = 0;
    for (final k in targets) {
      final pieces = chopPieces(style, lengthOf(k));
      if (pieces.length < 2) continue;
      final e = next.at(k.tick);
      final snap = e?.snap ?? KickSnap.of(k.planned);
      final like = snap.hold ?? k.hit.hold ?? _holdLike(k);
      KickSnap piece(double len) => len > 0.5
          ? snap.withHold(
              like.copyWith(beats: len, beatSec: a.beatSec, end: HoldEnd.cut),
            )
          : snap.withHold(null).withCap(len * a.beatSec);
      n++;
      for (final p in pieces) {
        final pos = k.pos + p.at;
        final tick = tickOf(pos);
        if (p.at == 0) {
          next = next.put(
            (e ?? KickEdit(k.pos)).copyWith(
              mark: KickMark.keep,
              snap: piece(p.len),
              semi: k.planned.shift,
              auto: _autoOf(k, e),
              gen: false,
            ),
          );
        } else {
          // (A kick already there is replaced by the piece.)
          final there = kickAt(tick);
          if (there != null) next = _without(next, there);
          next = next.put(
            KickEdit(
              pos,
              mark: KickMark.keep,
              snap: piece(p.len),
              semi: k.planned.shift,
              auto: _autoOf(k, e),
              added: true,
              take: e?.take ?? 0,
            ),
          );
        }
        made.add(tick);
      }
    }
    if (n == 0) {
      _say('Too short to chop.');
      notifyListeners();
      return;
    }
    if (wasPicked) hitSel = made;
    _commitKicks(next);
    _say(
      '${n == 1 ? 'The long kick is' : '$n long kicks are'} chopped: '
      '${style.label.toLowerCase()} (Undo brings '
      '${n == 1 ? 'it' : 'them'} back).',
    );
    notifyListeners();
  }

  /// The long kicks that do not stop dead (they fade out or dive at their
  /// end; not the ones that stutter out): in the selected blocks, or in the
  /// whole song without a selection.
  List<PlanKick> get fadingHolds {
    final s = selection;
    return [
      for (final k in kicks)
        if ((k.hit.hold?.end == HoldEnd.fade ||
                k.hit.hold?.end == HoldEnd.dive) &&
            (s == null || (k.block >= s.$1 && k.block < s.$2)))
          k,
    ];
  }

  /// Every long kick of [fadingHolds] stops dead instead (one Undo step);
  /// kept like any kick the user shaped.
  void removeHoldFades() {
    final fading = fadingHolds;
    if (fading.isEmpty) return;
    var next = edits.kicks;
    for (final k in fading) {
      final e = next.at(k.tick);
      final snap = e?.snap ?? KickSnap.of(k.planned);
      final h = snap.hold ?? k.hit.hold!;
      next = next.put(
        (e ?? KickEdit(k.pos)).copyWith(
          mark: KickMark.keep,
          snap: snap.withHold(h.copyWith(end: HoldEnd.cut)),
          semi: k.planned.shift,
          auto: _autoOf(k, e),
          gen: false,
        ),
      );
    }
    _commitKicks(next);
    final n = fading.length;
    _say(
      '${n == 1 ? 'The long kick now stops' : '$n long kicks now stop'} '
      'without a fade out.',
    );
    notifyListeners();
  }

  /// The selected long kicks with another [growl], [end] or synth in them
  /// ([high], on the note nearest to its home).
  void setHold({HoldGrowl? growl, HoldEnd? end, HighTone? high}) {
    var next = edits.kicks;
    for (final k in selectedKicks) {
      final e = next.at(k.tick);
      final snap = e?.snap ?? KickSnap.of(k.planned);
      final h = snap.hold;
      if (h == null) continue;
      next = next.put(
        (e ?? KickEdit(k.pos)).copyWith(
          mark: KickMark.keep,
          snap: snap.withHold(
            h.copyWith(
              growl: growl,
              end: end,
              high: high,
              at: high == null || high == h.high ? null : 0,
            ),
          ),
          semi: k.planned.shift,
          auto: _autoOf(k, e),
          gen: false,
        ),
      );
    }
    _commitKicks(next);
  }

  /// The selected kicks a note up ([d] 1) or down (-1): on the bar's key
  /// with [snapToScale].
  void nudgeKickNote(int d) => _repitch((k) => snapSemi(k, d));

  /// The selected kicks exactly [d] semitones up (down when negative).
  void nudgeKickNoteBy(int d) => _repitch((_) => d);

  /// The effects kick [k] can have.
  List<KickFx> fxFor(PlanKick k) => [
    for (final fx in kKickFx)
      if (k.hit.hold == null || fx.onHolds) fx,
  ];

  /// Which of [fxFor] kick [k] plays with, or -1 for a sound of its own
  /// (the planner's filter on a build, say).
  int fxIndex(PlanKick k) {
    final h = k.hit;
    final list = fxFor(k);
    for (var i = 0; i < list.length; i++) {
      final fx = list[i];
      if ((h.hp - fx.hp).abs() < 1 &&
          (h.lp - fx.lp).abs() < 1 &&
          (h.skip - fx.skip).abs() < 1e-3) {
        return i;
      }
    }
    return -1;
  }

  String fxLabel(PlanKick k) {
    final i = fxIndex(k);
    return i < 0 ? 'Its own' : fxFor(k)[i].label;
  }

  /// The selected kicks with the effect [fx] (the long ones only when they
  /// can have it); kept like any kick the user shaped.
  void setKickFx(KickFx fx) {
    var next = edits.kicks;
    var n = 0;
    for (final k in selectedKicks) {
      final e = next.at(k.tick);
      final snap = e?.snap ?? KickSnap.of(k.planned);
      if (snap.hold != null && !fx.onHolds) continue;
      n++;
      next = next.put(
        (e ?? KickEdit(k.pos)).copyWith(
          mark: KickMark.keep,
          snap: snap.withFx(fx),
          semi: k.planned.shift,
          auto: _autoOf(k, e),
          gen: false,
        ),
      );
    }
    if (n == 0) return;
    _commitKicks(next);
    _say('Effect: ${fx.label} (${fx.help.toLowerCase()}).');
    notifyListeners();
  }

  /// The selected kicks one effect further ([d] 1) or back (-1), counted
  /// from the first one's; the new effect's name, or null without kicks.
  String? nudgeKickFx(int d) {
    final sel = selectedKicks;
    if (sel.isEmpty) return null;
    final list = fxFor(sel.first);
    final i = fxIndex(sel.first);
    final to = i < 0
        ? (d > 0 ? 0 : list.length - 1)
        : (i + d + list.length) % list.length;
    setKickFx(list[to]);
    return list[to].label;
  }

  /// How much louder or quieter one press makes the selected kicks, dB.
  static const kickLevelStep = 2.0;

  /// The selected kicks [steps] presses louder (quieter when negative),
  /// each from a quarter to twice the level its style plays it at; kept
  /// like any kick the user shaped.
  void nudgeKickLevel(int steps) {
    final sel = selectedKicks;
    if (sel.isEmpty) return;
    var next = edits.kicks;
    var n = 0;
    var db = 0.0;
    for (final k in sel) {
      final e = next.at(k.tick);
      final snap = e?.snap ?? KickSnap.of(k.planned);
      final was = snap.gain <= 0 ? 1.0 : snap.gain;
      final g = (was * math.pow(10, steps * kickLevelStep / 20)).clamp(
        0.25,
        2.0,
      );
      if ((g - was).abs() < 1e-6) continue;
      n++;
      db = 20 * math.log(g) / math.ln10;
      next = next.put(
        (e ?? KickEdit(k.pos)).copyWith(
          mark: KickMark.keep,
          snap: snap.withGain(g.toDouble()),
          semi: k.planned.shift,
          auto: _autoOf(k, e),
          gen: false,
        ),
      );
    }
    if (n == 0) {
      _say('That is as ${steps > 0 ? 'loud' : 'quiet'} as a kick goes.');
      notifyListeners();
      return;
    }
    _commitKicks(next);
    _say(
      '${n == 1 ? 'The kick is' : '$n kicks are'} now '
      '${steps > 0 ? 'louder' : 'quieter'} '
      '(${db >= 0 ? '+' : ''}${db.toStringAsFixed(0)} dB on its own level).',
    );
    notifyListeners();
  }

  void _repitch(int Function(PlanKick k) by) {
    final sel = selectedKicks;
    if (sel.isEmpty) return;
    var next = edits.kicks;
    for (final k in sel) {
      final e = next.at(k.tick);
      final s = by(k);
      next = next.put(
        (e ?? KickEdit(k.pos)).copyWith(
          mark: KickMark.keep,
          snap: e?.snap ?? KickSnap.of(k.planned),
          semi: (k.planned.shift + s).clamp(-24, 24),
          auto: _autoOf(k, e),
          gen: false,
        ),
      );
    }
    _commitKicks(next);
  }

  /// The bars Regenerate works on: [song] every bar with kicks; else the
  /// selected blocks, else the parts the selected kicks are in, else the
  /// part at block [fallback].
  Set<int> regenBars({bool song = false, int? fallback}) {
    final withKicks = {
      for (final k in kicks) ...{
        k.bar,
        // The bars a long kick rings on over are its part's too.
        if (k.planned.hold != null)
          for (var b = k.bar + 1; b <= k.bar + kLongestHoldBeats ~/ 4; b++)
            if (_plays(b)) b,
      },
    };
    bool on(int bar) {
      final b = bar ~/ 4;
      return b < plan.blockOn.length && plan.blockOn[b];
    }

    Set<int> barsOf(int from, int to) => {
      for (var bar = 4 * from; bar < 4 * to; bar++)
        if (withKicks.contains(bar) && on(bar)) bar,
    };
    if (song) return withKicks.where(on).toSet();
    // The selected blocks, unless kicks outside them are selected.
    final s = selection;
    final picked = selectedKicks;
    if (s != null && picked.every((k) => k.block >= s.$1 && k.block < s.$2)) {
      return barsOf(s.$1, s.$2);
    }
    final blocks = {for (final k in picked) k.block};
    if (blocks.isEmpty && fallback != null) blocks.add(fallback);
    final out = <int>{};
    for (final b in blocks) {
      final p = partAt(b.clamp(0, math.max(0, this.blocks - 1)));
      if (p != null && p.kicks) out.addAll(barsOf(p.from, p.to));
    }
    return out;
  }

  /// "Drop 2" / "bars 9-24": what [bars] are.
  String barsTitle(Set<int> bars) {
    if (bars.isEmpty) return 'nothing';
    final lo = bars.reduce(math.min), hi = bars.reduce(math.max);
    final names = [
      for (final p in parts)
        if (p.kicks && 4 * p.from <= hi && 4 * p.to > lo) p,
    ];
    if (names.length == 1 &&
        4 * names.first.from >= lo - 3 &&
        4 * names.first.to <= hi + 4) {
      return names.first.label;
    }
    return 'bars ${lo + 1}-${hi + 1}';
  }

  /// The planner's ideas for [bars]: the plan without Regenerate's kicks
  /// there, and [n] more with new dice for the parts they are in.
  List<ZaagPlan> _ideas(Set<int> bars, int n) {
    final ke = edits.kicks;
    var base = ke.withOwned(ke.owned.difference(bars));
    for (final e in ke.hits.values) {
      if (bars.contains(e.bar) && e.gen) base = base.remove(e.tick);
    }
    final e0 = edits.withKicks(base);
    final o = previewOptions();
    final blocksIn = {for (final b in bars) b ~/ 4};
    final runs = [
      for (final p in parts)
        if (p.kicks && blocksIn.any((b) => b >= p.from && b < p.to)) p,
    ];
    final out = [_planWith(e0, o)];
    for (var i = 0; i < n; i++) {
      var v = e0;
      for (final p in runs) {
        final r = runEdit(edits, p.from, p.to).reroll;
        final dice = r + 1 + _regenRandom.nextInt(99998);
        v = v.updateBlocks([
          for (var b = p.from; b < p.to; b++) b,
        ], (x) => x.copyWith(reroll: dice));
      }
      out.add(_planWith(v, o));
    }
    return out;
  }

  /// Those of [bars] that are in DJ mode's mixable intro or outro.
  Set<int> _mixable(Iterable<int> bars) {
    final dj = DjEdges.fromJson(result?.analysis?['djEdges']);
    return {
      for (final b in bars)
        if (dj != null && dj.edge(b)) b,
    };
  }

  /// New kicks for a section ([song]: the whole song; else see
  /// [regenBars]) that keep the kept kicks and follow them; one Undo step.
  void regenerate({bool song = false, int? fallback}) {
    final all = regenBars(song: song, fallback: fallback);
    // (What the user played stays as it was played.)
    final bars = all.difference(edits.kicks.played);
    if (bars.isEmpty) {
      _say(
        all.isEmpty
            ? 'Pick kicks or a drop first: there are no kicks to regenerate.'
            : 'You played these kicks yourself, so they stay.',
      );
      notifyListeners();
      return;
    }
    final keep = [
      for (final e in edits.kicks.hits.values)
        if (e.guide) e.bar,
    ];
    final guides = keep.length;
    // DJ mode's intro and outro stay plain: nothing is copied there but, asked
    // for them alone, bars without a high note or a chop.
    var edge = _mixable(bars);
    final plain = !kicks.any(
      (k) =>
          keep.contains(k.bar) &&
          (choppedKick(k.hit) ||
              (k.hit.hold?.high ?? HighTone.none) != HighTone.none),
    );
    if (plain && edge.length == bars.length) edge = const {};
    final exact = followExactly && guides > 0 && edge.length < bars.length;
    final r = regenerateKicks(
      a: a,
      plan: plan,
      ideas: _ideas(bars, 6),
      edits: edits.kicks,
      bars: bars,
      exact: exact,
      seed: _regenRandom.nextInt(1 << 30),
      plain: edge,
    );
    final title = barsTitle(bars);
    _flashBars(bars);
    _commitKicks(r.kicks);
    _say(
      '$title: new kicks'
      '${guides == 0
          ? ''
          : exact
          ? ', copied from your $guides kept'
          : ', following your $guides kept'}'
      '${guides == 0 ? '' : ' kick${guides == 1 ? '' : 's'}'}'
      '${r.fixed > 0 ? '; bad kicks replaced' : ''}'
      '${followExactly && guides == 0 ? ' (keep some kicks first to copy them)' : ''}'
      '. Undo takes it back.',
    );
    notifyListeners();
  }

  void _flashBars(Iterable<int> bars) {
    flash = {for (final b in bars) b ~/ 4};
    flashId++;
  }

  /// Gives the bad kicks (or [only] these) new notes, everything else
  /// stays.
  void replaceBadKicks0({Iterable<PlanKick>? only, String? say}) {
    final r = replaceBadKicks(a: a, plan: plan, edits: edits.kicks, only: only);
    if (r == null) {
      _say('No kicks marked bad: mark some with X first.');
      notifyListeners();
      return;
    }
    _commitKicks(r.kicks);
    _say(
      say ?? 'Gave ${r.fixed} bad kick${r.fixed == 1 ? '' : 's'} new notes.',
    );
    notifyListeners();
  }

  /// Kicks whose note clashes with their bar's key get the nearest note
  /// of it (in the selection, or the whole song).
  /// (With nothing picked: of the drop at block [fallback], where there is one
  /// given.)
  void fixOffKeyKicks({int? fallback}) {
    final bars = selection == null && hitSel.isEmpty && fallback == null
        ? null
        : regenBars(fallback: fallback);
    final pool = [
      for (final k in kicks)
        if (bars == null || bars.contains(k.bar))
          if (!(editAt(k.tick)?.guide ?? false)) k,
    ];
    final off = offKeyKicks(a, pool);
    if (off.isEmpty) {
      _say('Every kick${bars == null ? '' : ' here'} is in key already.');
      notifyListeners();
      return;
    }
    hitSel = {for (final k in off) k.tick};
    replaceBadKicks0(
      only: off,
      say:
          'Fixed ${off.length} off-key kick${off.length == 1 ? '' : 's'} '
          '(they are selected; Undo takes it back).',
    );
  }

  /// Keeps every kick of the selected blocks or of the parts the selected
  /// kicks are in.
  void keepAllHere({int? fallback}) {
    final bars = regenBars(fallback: fallback);
    if (bars.isEmpty) return;
    var next = edits.kicks;
    for (final k in kicks) {
      if (!bars.contains(k.bar)) continue;
      final e = next.at(k.tick);
      next = next.put(
        (e ?? KickEdit(k.pos)).copyWith(
          mark: KickMark.keep,
          snap: e?.snap ?? KickSnap.of(k.planned),
          semi: k.planned.shift,
          auto: _autoOf(k, e),
          gen: false,
        ),
      );
    }
    _commitKicks(next);
    _say('${barsTitle(bars)}: every kick kept.');
    notifyListeners();
  }

  /// The kicks of the part the selection is in guide new kicks in every
  /// other drop (copied exactly with [followExactly]).
  void copyKicksToOtherDrops({int? fallback}) {
    final src = regenBars(fallback: fallback);
    if (src.isEmpty) {
      _say('Pick a drop or some of its kicks first.');
      notifyListeners();
      return;
    }
    final srcBlocks = {for (final b in src) b ~/ 4};
    final srcParts = [
      for (final p in parts)
        if (p.kicks && srcBlocks.any((b) => b >= p.from && b < p.to)) p,
    ];
    final targets = <int>{};
    for (final p in parts) {
      if (!p.kicks || srcParts.contains(p)) continue;
      for (var bar = 4 * p.from; bar < 4 * p.to; bar++) {
        // (And the bars a long kick rings on over.)
        if (kicks.any((k) => k.bar == bar) || ringsInto(_byBar, bar)) {
          targets.add(bar);
        }
      }
    }
    targets
      ..removeAll(_mixable(targets))
      ..removeAll(edits.kicks.played);
    if (targets.isEmpty) {
      _say('There is no other drop to copy to.');
      notifyListeners();
      return;
    }
    // (A drop's part starts or ends with them in DJ mode: they are not its
    // own kicks, unless they are all there is.)
    final edge = _mixable(src);
    final guides = [
      for (final k in kicks)
        if (src.contains(k.bar) &&
            (edge.length == src.length || !edge.contains(k.bar)))
          k,
    ];
    final r = regenerateKicks(
      a: a,
      plan: plan,
      ideas: _ideas(targets, 4),
      edits: edits.kicks,
      bars: targets,
      exact: followExactly,
      seed: _regenRandom.nextInt(1 << 30),
      guides: guides,
    );
    _flashBars(targets);
    _commitKicks(r.kicks);
    _say(
      '${barsTitle(src)}: its kicks ${followExactly ? 'copied to' : 'guide'} '
      'the other drops (Undo takes it back).',
    );
    notifyListeners();
  }

  /// Takes back every kick change in the selection ([all]: the song).
  void clearKickEdits({bool all = false, int? fallback}) {
    if (edits.kicks.isEmpty) return;
    if (all) {
      _commit(_takenBack(edits.withKicks(KickEdits.none), TakeKind.kicks));
      _say('Every kick change taken back (Undo brings them back).');
      notifyListeners();
      return;
    }
    final bars = regenBars(fallback: fallback);
    final blocks = selection;
    bool inside(int bar) =>
        bars.contains(bar) ||
        (blocks != null && bar ~/ 4 >= blocks.$1 && bar ~/ 4 < blocks.$2) ||
        hitSel.isNotEmpty &&
            {for (final k in selectedKicks) k.bar}.contains(bar);
    var next = edits.kicks;
    for (final e in edits.kicks.hits.values) {
      if (inside(e.bar)) next = next.remove(e.tick);
    }
    next = next
        .withOwned(next.owned.where((b) => !inside(b)).toSet())
        .withPlayed(next.played.where((b) => !inside(b)).toSet());
    _commit(_takenBack(edits.withKicks(next), TakeKind.kicks, inside));
    _say('Kick changes here taken back.');
    notifyListeners();
  }

  /// Kicks the user changed by hand (kept, added, moved, deleted) and bars
  /// Regenerate wrote.
  ({int kept, int bad, int deleted, int added, int regen}) get kickCounts {
    var kept = 0, bad = 0, deleted = 0, added = 0;
    for (final e in edits.kicks.hits.values) {
      if (e.mark == KickMark.keep) kept++;
      if (e.mark == KickMark.bad) bad++;
      if (e.deleted) deleted++;
      if (e.added && !e.gen) added++;
    }
    return (
      kept: kept,
      bad: bad,
      deleted: deleted,
      added: added,
      regen: edits.kicks.owned.length,
    );
  }

  // ---------------------------------------------------------------- melody
  /// The melody notes of the remix parts as the render planned them.
  List<RemixHit> _plannedNotes = const [];

  /// Whether the edit has remix parts (their melody shows in the editor).
  bool get hasMelody => result?.remix != null;

  /// Whether notes of the user's own can be added: they play with remix
  /// parts and without them, live and after a Remake. Not in an edit of two
  /// songs (a Remake of one takes no changes), or in one made before the
  /// values they play with were kept.
  bool get canMelody =>
      ready &&
      a.bars > 0 &&
      a.beats.length >= 2 &&
      _melodyMap != null &&
      result!.melodyBase?['two'] != true;

  /// Why [what] can't be done now (null: it can): one of the [MagicTool]s, for
  /// what is picked (else the part at block [fallback]), or recording a take of
  /// a [TakeKind].
  String? whyNot(Object what, {int? fallback}) => switch (what) {
    MagicTool t => _whyNoMagic(t, fallback: fallback),
    TakeKind k => _whyNoTake(k),
    _ => null,
  };

  /// Whether the melody has a row in the editor: there are remix parts, or
  /// notes the user added.
  bool get showMelody => hasMelody || melody.isNotEmpty;

  /// What the melody is played with (see [ZaagResult.melodyBase]).
  Map<String, dynamic>? get _melodyMap => result?.remix ?? result?.melodyBase;

  /// The song's level the melody is set against and its tuning.
  double get melodyRms => (_melodyMap?['rms'] as num?)?.toDouble() ?? 0;
  double get melodyCents => (_melodyMap?['cents'] as num?)?.toDouble() ?? 0;

  /// How loud the notes play over the live sound; null: the live file has
  /// the melody in it (or there is none), so only a Remake plays a change.
  double? get melodyGain => _melodyMap?['gain'] == null ? null : ownNoteGain;

  /// The level the file has the melody at, whether or not there is one yet
  /// (the keyboard's keys sound at it). With remix parts it is not theirs,
  /// which is well under it.
  double? get ownNoteGain =>
      ((result?.melodyBase?['gain'] ?? _melodyMap?['gain']) as num?)
          ?.toDouble();

  /// The tidy mix's cleaner remix reverb: on, the drops' times and the
  /// beat.
  bool get melodyClean => _melodyMap?['clean'] == true;
  List<double> get melodyDrops => [
    for (final x in (_melodyMap?['drops'] as List?) ?? const [])
      (x as num).toDouble(),
  ];
  double get melodyBeat => (_melodyMap?['beat'] as num?)?.toDouble() ?? 0.5;

  /// How the edit's synths are built, the style that picks their sounds and
  /// the seed of their start phases (Classic in an edit made before).
  SynthTone get melodySynth => SynthTone.named(_melodyMap?['synth']);
  String get melodyStyle => _melodyMap?['style'] as String? ?? '';
  int get melodySeed => (_melodyMap?['seed'] as num?)?.toInt() ?? 0;

  /// The song's held vowel (what its vowel melody plays), when it has one.
  List<RemixSlice> melodySlices = const [];

  /// The melody sound in the settings now.
  RemixSound get melodyBase => service.options.remixSound;

  /// The notes now and as the file has them.
  List<MelodyNote> melody = const [];
  List<MelodyNote> renderedMelody = const [];
  String _melodySig = '', _renderedSig = '';

  /// The selected notes ([MelodyNote.key]).
  Set<String> noteSel = {};

  /// The melody differs from what the file has.
  bool get melodyUnheard =>
      (hasMelody || canMelody) && _melodySig != _renderedSig;

  static String _sigOf(List<MelodyNote> notes) =>
      [for (final n in notes) n.sig].join(',');

  void _loadPlannedNotes() {
    final list = result?.remix?['notes'];
    _plannedNotes = _madeNotes = [
      for (final x in list is List ? list : const []) ?RemixHit.fromJson(x),
    ];
  }

  void _loadMelody() {
    final r = result;
    renderedMelody = !hasMelody && !canMelody
        ? const []
        : melodyNotes(
            _plannedNotes,
            _renderedEdits.melody,
            RemixSound.named(r?.options?['remixSound']),
            starts,
            end: a.duration,
          );
    _renderedSig = _sigOf(renderedMelody);
    final slices = r?.remix?['slices'];
    melodySlices = [
      for (final x in slices is List ? slices : const [])
        sliceFromJson(x) ?? RemixSlice(Float32List(0)),
    ];
    noteSel = {};
  }

  void _remelody() {
    melody = hasMelody || canMelody
        ? melodyNotes(
            _plannedNotes,
            edits.melody,
            melodyBase,
            starts,
            end: a.duration,
          )
        : const [];
    _melodySig = _sigOf(melody);
    if (noteSel.isNotEmpty) {
      final keys = {for (final n in melody) n.key};
      noteSel = noteSel.where(keys.contains).toSet();
    }
  }

  /// Per bar, what [notes] sound like there (a note that rings on counts
  /// in the next bar too), for telling which bars changed.
  List<String> melodyBarKeys(List<MelodyNote> notes) {
    final out = List<String>.filled(a.bars, '');
    var b = 0;
    for (final n in notes) {
      if (n.off) continue;
      while (b + 1 < a.bars && a.barStart(b + 1) <= n.hit.t) {
        b++;
      }
      if (b >= out.length) break;
      out[b] = '${out[b]};${n.sig}';
      for (var x = b + 1; x < a.bars; x++) {
        if (a.barStart(x) >= n.hit.t + n.hit.len + 1.0) break;
        out[x] = '${out[x]};${n.sig}';
      }
    }
    return out;
  }

  MelodyNote? noteOf(String key) {
    for (final n in melody) {
      if (n.key == key) return n;
    }
    return null;
  }

  List<MelodyNote> get selectedNotes => [
    for (final n in melody)
      if (noteSel.contains(n.key)) n,
  ];

  /// Selects the note [key] (with [add]: adds it, or takes it out).
  void selectNote(String key, {bool add = false}) {
    if (add) {
      noteSel = {...noteSel};
      if (!noteSel.remove(key)) noteSel.add(key);
    } else {
      noteSel = {key};
    }
    // (Notes or kicks: the keys go to what was picked last.)
    hitSel = {};
    revision++;
    notifyListeners();
  }

  /// Selects the notes [keys] (with [add]: on top of the selected ones).
  void selectNotes(Iterable<String> keys, {bool add = false}) {
    noteSel = {if (add) ...noteSel, ...keys};
    if (noteSel.isNotEmpty) hitSel = {};
    revision++;
    notifyListeners();
  }

  void clearNotes() {
    if (noteSel.isEmpty) return;
    noteSel = {};
    revision++;
    notifyListeners();
  }

  void _commitMelody(MelodyEdits next) {
    if (jsonEncode(next.toJson()) == jsonEncode(edits.melody.toJson())) return;
    _commit(edits.withMelody(next));
  }

  /// The selected notes changed: planned ones by [f], added ones by [g].
  void _onNotes(
    NoteEdit Function(MelodyNote, NoteEdit) f,
    AddedNote? Function(AddedNote) g,
  ) {
    var m = edits.melody;
    for (final n in selectedNotes) {
      m = n.added ? m.withAdded(n.key, g) : m.withNote(n.key, (e) => f(n, e));
    }
    _commitMelody(m);
  }

  /// The selected notes [d] semitones up (down under 0).
  void nudgeNotes(int d) => _onNotes((n, e) {
    if (!n.planned!.kind.tune) return e; // (a chop has no note)
    final to = (n.planned!.midi + e.shift + d).clamp(24, 108);
    return e.copyWith(shift: to - n.planned!.midi);
  }, (x) => x.copyWith(midi: x.midi + d));

  /// The selected notes [f] times as long.
  void scaleNotes(double f) => _onNotes(
    (n, e) => e.copyWith(len: e.len * f),
    (x) => x.copyWith(len: x.len * f),
  );

  /// Every selected note is taken out already.
  bool get selectedNotesOff {
    final s = selectedNotes;
    return s.isNotEmpty && s.every((n) => n.off);
  }

  /// Takes the selected notes out (a planned one can come back).
  void deleteNotes() {
    final n = noteSel.length;
    if (n == 0) return;
    _onNotes((_, e) => e.copyWith(off: true), (_) => null);
    _say('$n melody ${n == 1 ? 'note' : 'notes'} taken out.');
  }

  void restoreNotes() => _onNotes((_, e) => e.copyWith(off: false), (x) => x);

  /// The selected notes play [s] (null: their part's sound again).
  void setNoteSound(RemixSound? s) => _onNotes(
    (n, e) =>
        n.planned!.kind.tune ? e.copyWith(sound: s, clearSound: s == null) : e,
    (x) => x.copyWith(sound: s, clearSound: s == null),
  );

  /// The melody of the picked part (or with [song], or without one, of
  /// the whole song) plays [s]; null: as the song's (the settings' for
  /// the whole song). A sound for the whole song takes the parts' and the
  /// notes' own away.
  void setMelodySound(RemixSound? s, {bool song = false}) {
    final m = edits.melody, sel = selection;
    if (song || sel == null) {
      _commitMelody(
        MelodyEdits(
          sound: s,
          notes: {
            for (final e in m.notes.entries)
              if (!e.value.copyWith(clearSound: true).isEmpty)
                e.key: e.value.copyWith(clearSound: true),
          },
          added: [for (final x in m.added) x.copyWith(clearSound: true)],
          db: m.db,
          kindsOff: m.kindsOff,
          ownBars: m.ownBars,
        ),
      );
      return;
    }
    final next = {...m.blocks};
    for (var i = sel.$1; i < sel.$2; i++) {
      if (s == null) {
        next.remove(i);
      } else {
        next[i] = s;
      }
    }
    _commitMelody(m.copyWith(blocks: next));
  }

  /// The sound to show as picked: of the selected notes, else of the
  /// picked part, else of the song (null: they differ).
  RemixSound? get shownMelodySound {
    final notes = selectedNotes;
    if (notes.isNotEmpty) {
      final s = notes.first.hit.sound;
      return notes.every((n) => n.hit.sound == s) ? s : null;
    }
    final m = edits.melody, sel = selection;
    final song = m.sound ?? melodyBase;
    if (sel == null) return song;
    final s = m.blocks[sel.$1] ?? song;
    for (var i = sel.$1; i < sel.$2; i++) {
      if ((m.blocks[i] ?? song) != s) return null;
    }
    return s;
  }

  /// How many parts of each kind the edit has (the kinds it has, in
  /// their order).
  Map<RemixKind, int> get melodyKinds {
    final out = <RemixKind, int>{};
    for (final k in RemixKind.values) {
      final n = melody.where((x) => x.hit.kind == k).length;
      if (n > 0) out[k] = n;
    }
    return out;
  }

  /// Switches every part of [kind] off, or on again.
  void toggleKind(RemixKind kind) {
    final off = {...edits.melody.kindsOff};
    if (!off.remove(kind)) off.add(kind);
    _commitMelody(edits.melody.copyWith(kindsOff: off));
  }

  /// The whole melody [d] dB louder (quieter under 0).
  void nudgeMelodyDb(int d) =>
      _commitMelody(edits.melody.copyWith(db: edits.melody.db + d));

  /// A new note near [t] seconds on [midi], on the nearest half beat and
  /// half a beat long; it is selected. Null: no room for one there.
  String? addNote(double t, int midi) {
    if (!hasMelody && !canMelody || a.beats.length < 2) return null;
    // The nearest half beat.
    var best = a.beats.first;
    for (var i = 0; i + 1 < a.beats.length; i++) {
      for (final x in [a.beats[i], 0.5 * (a.beats[i] + a.beats[i + 1])]) {
        if ((x - t).abs() < (best - t).abs()) best = x;
      }
    }
    if (best < 0 || best >= a.duration) return null;
    // It plays as a part like the nearest planned note's.
    RemixKind kind = RemixKind.lead;
    var near = double.infinity;
    for (final h in _plannedNotes) {
      if (h.kind.voiced && (h.t - best).abs() < near) {
        near = (h.t - best).abs();
        kind = h.kind;
      }
    }
    final m = edits.melody;
    final note = AddedNote(
      m.nextId,
      best,
      0.45 * a.beatSec,
      midi.clamp(24, 108),
      kind: kind == RemixKind.stab ? RemixKind.lead : kind,
    );
    _commitMelody(m.copyWith(added: [...m.added, note]));
    noteSel = {note.key};
    return note.key;
  }

  /// The melody as it was planned again.
  void resetMelody() {
    if (edits.melody.isEmpty) return;
    _commit(_takenBack(edits.withMelody(MelodyEdits.none), TakeKind.melody));
    _say('Melody reset (Undo brings the changes back).');
  }

  @override
  void dispose() {
    service.removeListener(_serviceChanged);
    super.dispose();
  }
}

/// What Copy took: pitch and stop per block, and the first drop's sound
/// (null when no drop was selected).
class _Clip {
  final List<BlockEdit> blocks;
  final BlockEdit? run;
  const _Clip(this.blocks, this.run);
}
