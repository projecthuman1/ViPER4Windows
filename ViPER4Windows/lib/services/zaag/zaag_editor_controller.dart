// The Zaagify editor's state: the finished edit's analysis, the user's
// changes, and the plan they give (re-planned instantly, without audio).
// "Remake" renders it for real.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'zaag_analysis.dart';
import 'zaag_edits.dart';
import 'zaag_render.dart';
import 'zaag_script.dart';
import 'zaag_service.dart';

class ZaagEditorController extends ChangeNotifier {
  ZaagEditorController(this.service) {
    service.addListener(_serviceChanged);
    final r = service.result;
    if (r != null && r.analysis != null) load(r);
  }

  final ZaagService service;

  ZaagResult? result;
  late Analysis a;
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

  bool get ready => result != null;
  int get blocks => starts.length;

  // ----------------------------------------------------------------- load

  void load(ZaagResult r) {
    result = r;
    a = Analysis.fromJson(r.analysis!);
    starts = blockStarts(a);
    bars = barInfos(a);
    final n = starts.length;
    final e = service.edits;
    edits = e != null && e.fits(r.input, n) ? e : ZaagEdits.empty(r.input, n);
    _renderedEdits = _editsOf(r.editsJson) ?? ZaagEdits.empty(r.input, n);
    rendered = planKicks(
      a,
      r.kickRatio,
      r.options == null ? previewOptions() : ZaagOptions.fromJson(r.options!),
      banks: r.banks,
      mix: [for (final m in r.mix) ZaagOptions.fromJson(m)],
      otherBanks: _otherBanks(r),
      edits: _renderedEdits,
      take: r.take,
      styleLib: presetLibrary(),
    );
    final sel = selection;
    if (sel != null && sel.$2 > n) selection = null;
    _undo.clear();
    _redo.clear();
    replan();
  }

  ZaagEdits? _editsOf(Map<String, dynamic>? j) {
    if (j == null) return null;
    try {
      return ZaagEdits.fromJson(j);
    } on FormatException {
      return null;
    }
  }

  Map<KickKind, int> _otherBanks(ZaagResult r) => {
    for (final e in r.otherBanks.entries)
      if (KickKind.values.any((k) => k.name == e.key))
        KickKind.values.byName(e.key): e.value,
  };

  /// The live settings, but with the tempo the edit was rendered at (the
  /// analysis was scaled for it).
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
    return o;
  }

  String _keyOf() => jsonEncode([
    service.options.toJson(),
    for (final m in service.sectionStyles) m.toJson(),
  ]);

  /// Plans the edit again from the changes and the current settings.
  void replan() {
    final r = result;
    if (r == null) return;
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
    // The notes the plan plays (they follow its sections).
    bars = barInfos(a, plan: plan);
    _autoPlans.clear();
    parts = partsOf(plan.blockOn, endTime: plan.endTime, starts: starts);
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
      styleLib: presetLibrary(),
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
    if (!identical(r, result)) {
      load(r);
    } else if (_keyOf() != _optsKey) {
      replan();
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
      final ron = i < rendered.blockOn.length ? rendered.blockOn[i] : false;
      final on = i < plan.blockOn.length ? plan.blockOn[i] : false;
      if (ron != on ||
          _renderedEdits.shiftAt(i) != edits.shiftAt(i) ||
          _renderedEdits.stopAt(i) != edits.stopAt(i) ||
          _runKey(_renderedEdits.parts[i]) != _runKey(edits.parts[i])) {
        c++;
      }
    }
    return c;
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
    return runEdit(edits, p.from, p.to).style ?? _turnStyle(p);
  }

  /// The style mix's turn for kick part [p] (the song's style without a
  /// mix): what it plays when no style is picked for it.
  String _turnStyle(Part p) {
    final mix = service.sectionStyles;
    final idx = parts.where((q) => q.kicks && q.from < p.from).length;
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
                !presetLibrary().containsKey(name))) {
      return;
    }
    _perRun((b, _) => b.copyWith(style: name));
  }

  void setPartPattern(KickPattern? p) =>
      _perRun((b, _) => b.copyWith(pattern: p));
  void setPartFills(Fills? f) => _perRun((b, _) => b.copyWith(fills: f));
  void setPartGroove(Groove? g) => _perRun((b, _) => b.copyWith(groove: g));
  void setPartPerc(Percussion? p) => _perRun((b, _) => b.copyWith(perc: p));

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
    ),
  );

  // -------------------------------------------------------------- new idea

  final _random = math.Random();

  /// New dice for the riffs and fills of the selected drops (the rest of
  /// the song keeps its own). Each drop gets a new number, never one it
  /// had just before.
  void rerollSelection() {
    final runs = _selRuns;
    if (runs.isEmpty) return;
    _perRunOf(
      runs,
      (b, r) => b.copyWith(reroll: r.reroll + 1 + _random.nextInt(9998)),
    );
    flash = {
      for (final p in runs)
        for (var i = p.from; i < p.to; i++) i,
    };
    flashId++;
    _say(
      '${runs.map((p) => p.label).join(', ')}: new riffs and fills. '
      'Remake to hear them.',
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
    build: r.build,
    reroll: r.reroll,
    open: r.open,
    stopCount: r.stopCount,
    perc: r.perc,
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

  void _commit(ZaagEdits e) {
    _undo.add(jsonEncode(edits.toJson()));
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
    final was = parts;
    edits = e;
    service.edits = e;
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
    return p != null && p.to + 2 <= blocks && p.label != 'Cut (ending)';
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
      if (p.label == 'Cut (ending)') continue;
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
    final p = _editsOf(r.editsJson) ?? ZaagEdits.empty(cur.input, blocks);
    if (!p.fits(cur.input, blocks) ||
        jsonEncode(p.toJson()) == jsonEncode(edits.toJson())) {
      return;
    }
    _commit(p);
    _say('Back to the changes of the render before (Undo takes it back).');
    notifyListeners();
  }

  void resetAll() {
    if (edits.isEmpty) return;
    _commit(ZaagEdits.empty(edits.input, edits.blocks));
    _say('All changes reset (Undo brings them back).');
  }

  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(jsonEncode(edits.toJson()));
    edits = ZaagEdits.fromJson(jsonDecode(_undo.removeLast()) as Map);
    service.edits = edits;
    replan();
  }

  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(jsonEncode(edits.toJson()));
    edits = ZaagEdits.fromJson(jsonDecode(_redo.removeLast()) as Map);
    service.edits = edits;
    replan();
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
