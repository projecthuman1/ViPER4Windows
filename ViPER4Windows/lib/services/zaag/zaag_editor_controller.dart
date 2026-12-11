// The Zaagify editor's state: the finished edit's analysis, the user's
// changes, and the plan they give (re-planned instantly, without audio).
// "Remake" renders it for real.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'zaag_analysis.dart';
import 'zaag_edits.dart';
import 'zaag_render.dart';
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
    plan = planKicks(
      a,
      r.kickRatio,
      o,
      banks: r.banks,
      mix: service.sectionStyles,
      otherBanks: _otherBanks(r),
      edits: edits,
      take: r.take,
      styleLib: presetLibrary(),
    );
    parts = partsOf(plan.blockOn, endTime: plan.endTime, starts: starts);
    revision++;
    notifyListeners();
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
    final auto = autoArrange(
      plan.blockDb,
      previewOptions(),
      a.beatSec,
      edits.locks,
    ).on;
    var c = 0;
    for (var i = 0; i < auto.length && i < plan.blockOn.length; i++) {
      if (auto[i] != plan.blockOn[i]) c++;
    }
    return c;
  }

  /// Blocks that differ from what the file has (kicks, pitch or stop).
  int get unheard {
    if (!ready) return 0;
    var c = 0;
    for (var i = 0; i < blocks; i++) {
      final ron = i < rendered.blockOn.length ? rendered.blockOn[i] : false;
      final on = i < plan.blockOn.length ? plan.blockOn[i] : false;
      if (ron != on ||
          _renderedEdits.shiftAt(i) != edits.shiftAt(i) ||
          _renderedEdits.stopAt(i) != edits.stopAt(i)) {
        c++;
      }
    }
    return c;
  }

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
    edits = e;
    service.edits = e;
    replan();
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
