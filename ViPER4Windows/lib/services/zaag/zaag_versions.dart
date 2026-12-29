// Versions of an edit the user keeps while trying things: the changes made
// in the editor at that moment, with a name. They are the changes only (no
// sound), so going back to one is instant. Kept in a file next to the
// settings, the newest [perSong] of a song and [most] in all.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'zaag_analysis.dart';
import 'zaag_edits.dart';
import 'zaag_flavor.dart';
import 'zaag_recut.dart' show sameBars;
import 'zaag_style_voice.dart' show SynthBank;

/// Nearer than this (beats) to where a long kick starts or ends, another one
/// does not play under it.
const kUnderLong = 0.05;

/// What the changes to kicks need besides themselves to be the same in another
/// render, or after an update.
class KeptKicks {
  static const none = KeptKicks({}, {});

  /// The names of the banks their kicks play, by number (a number is another
  /// kick in an edit of another style, or once a style has more of them).
  final Map<int, String> banks;

  /// How long their long kicks rang, in beats, by [KickEdit.tick].
  final Map<int, double> long;
  const KeptKicks(this.banks, this.long);

  /// Of the changes [e] in an edit with the banks [names] that plays kicks at
  /// [plays] (beats from the first downbeat).
  factory KeptKicks.of(
    ZaagEdits e,
    List<String> names,
    Iterable<double> plays,
  ) {
    final banks = <int, String>{}, long = <int, double>{};
    for (final k in e.kicks.hits.values) {
      final s = k.snap;
      if (s == null || k.deleted) continue;
      if (s.bank < names.length) banks[s.bank] = names[s.bank];
      if (s.hold case final hold?) {
        long[k.tick] = _upTo(k.pos, hold.beats, plays);
      }
    }
    return KeptKicks(banks, long);
  }

  /// The same where no editor plans the changes: the render they were made on
  /// has the banks [names], and its kicks at [times] on the beats of [a]. (It
  /// may not have the changes yet: what they take out plays no more, and what
  /// they add does.)
  factory KeptKicks.onRender(
    ZaagEdits e,
    List<String> names,
    Analysis a,
    List<double> times,
  ) {
    final k = e.kicks;
    final moved = {
      for (final x in k.hits.values)
        if (x.from case final f?) tickOf(f),
    };
    bool plays(double p) {
      final bar = (p / 4 + 1e-3).floor(), tick = tickOf(p);
      return !(k.at(tick)?.deleted ?? false) &&
          !moved.contains(tick) &&
          !k.owned.contains(bar) &&
          !k.played.contains(bar);
    }

    return KeptKicks.of(e, names, [
      for (final t in times)
        if (kickPosOf(a, t) case final p when plays(p)) p,
      for (final x in k.hits.values)
        if (x.snap != null && !x.deleted) x.pos,
    ]);
  }

  /// How long a kick of [beats] at [pos] rings: the next of [plays] cuts it.
  static double _upTo(double pos, double beats, Iterable<double> plays) =>
      plays.fold(
        beats,
        (len, p) => p > pos + kUnderLong && p - pos < len ? p - pos : len,
      );

  Map<String, dynamic> toJson() => {
    'banks': {for (final e in banks.entries) '${e.key}': e.value},
    'long': {
      for (final e in long.entries)
        '${e.key}': (e.value * 1e4).roundToDouble() / 1e4,
    },
  };

  /// null for anything else (a version from before they were kept).
  static KeptKicks? fromJson(Object? j) {
    if (j is! Map) return null;
    Map<int, T> read<T>(Object? m) => {
      if (m is Map)
        for (final MapEntry(:key, :value) in m.entries)
          if ((int.tryParse('$key'), value) case (final int k, final T v)) k: v,
    };
    return KeptKicks(read<String>(j['banks']), {
      for (final e in read<num>(j['long']).entries) e.key: e.value.toDouble(),
    });
  }
}

class EditVersion {
  final String name, input;
  final DateTime made;

  /// The changes ([ZaagEdits.toJson]).
  final Map<String, dynamic> edits;

  /// null: from before they were kept.
  final KeptKicks? kicks;

  /// Kept by the app (a new edit left the changes out), not by the user.
  final bool auto;
  const EditVersion(
    this.name,
    this.input,
    this.made,
    this.edits, {
    this.kicks,
    this.auto = false,
  });

  /// How many banks KRACH had when versions did not keep their names: the
  /// kicks of the other styles come after them in a KRACH edit. (The other
  /// pools are as they were.)
  static const _krachBanks = 17;

  /// The styles whose rhythms are others than when versions did not keep how
  /// long their long kicks rang.
  static const _otherRhythm = {kIndustrialStyle, kKrachStyle};

  /// The changes for an edit with the banks [names]: every kick on the bank it
  /// was made with, where there is one of that name. An older version does not
  /// say which it was: it is taken to be of an edit in the main style of this
  /// one.
  ZaagEdits editsOn(List<String> names) {
    final e = ZaagEdits.fromJson(edits);
    if (e.kicks.isEmpty || names.isEmpty) return e;
    final int Function(int) at;
    if (kicks case final kept?) {
      at = (b) {
        final name = kept.banks[b];
        if (name == null || b < names.length && names[b] == name) return b;
        final i = names.indexOf(name);
        return i < 0 ? b : i;
      };
    } else {
      final krach = SynthBank.of(ownKicks[kKrachStyle]!);
      if (names.first != krach.first.name) return e;
      final more = krach.length - _krachBanks;
      at = (b) => b >= _krachBanks && b + more < names.length ? b + more : b;
    }
    return e.withKicks(e.kicks.onBanks(at));
  }

  /// How long the long kicks of [e] (from [editsOn] for [names]) rang. An older
  /// version does not say: there it is a guess, and only for a kick over
  /// others that were taken out, as they are when the user makes one long.
  /// Every other one plays as the rhythm lets it.
  Map<int, double> longOf(ZaagEdits e, List<String> names) {
    if (kicks case final kept?) {
      // (Never longer than they are: the file may be damaged.)
      return {
        for (final MapEntry(key: tick, value: beats) in kept.long.entries)
          if (e.kicks.at(tick)?.snap?.hold case final hold?)
            tick: math.min(beats, hold.beats),
      };
    }
    final hits = e.kicks.hits.values;
    final long = <int, double>{};
    for (final k in hits) {
      final s = k.snap, hold = s?.hold;
      if (s == null || hold == null || k.deleted || s.bank >= names.length) {
        continue;
      }
      if (!_otherRhythm.contains(SynthBank.named(names[s.bank])?.voice.name)) {
        continue;
      }
      final beats = KeptKicks._upTo(k.pos, hold.beats, [
        for (final x in hits)
          if (x.snap != null && !x.deleted) x.pos,
      ]);
      if (hits.any(
        (x) => x.deleted && x.pos > k.pos && x.pos < k.pos + beats,
      )) {
        long[k.tick] = beats;
      }
    }
    return long;
  }

  /// How they are listed: "Version 2 (19:40)".
  String get label =>
      '$name (${made.hour.toString().padLeft(2, '0')}:'
      '${made.minute.toString().padLeft(2, '0')})';

  Map<String, dynamic> toJson() => {
    'name': name,
    'input': input,
    'made': made.toIso8601String(),
    // (With the changes: an older app keeps what it does not know in them.)
    'edits': {...edits, _kicksKey: ?kicks?.toJson()},
    if (auto) 'auto': true,
  };

  static const _kicksKey = 'kept';

  static EditVersion? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = j['name'], input = j['input'], edits = j['edits'];
    final made = DateTime.tryParse('${j['made']}');
    if (name is! String || input is! String || edits is! Map || made == null) {
      return null;
    }
    return EditVersion(
      name,
      input,
      made,
      Map<String, dynamic>.from(edits)..remove(_kicksKey),
      kicks: KeptKicks.fromJson(edits[_kicksKey]),
      auto: j['auto'] == true,
    );
  }
}

class EditVersions {
  EditVersions(this.path) {
    try {
      final f = File(path);
      if (f.existsSync()) {
        final j = jsonDecode(f.readAsStringSync());
        if (j is List) _all = [for (final x in j) ?EditVersion.fromJson(x)];
      }
    } catch (_) {
      // (A file that can't be read: no versions.)
    }
  }

  final String path;
  List<EditVersion> _all = [];

  static const perSong = 10, most = 60;

  /// Those the app kept itself come on top, the newest [autoPerSong] of a
  /// song: they never push out one the user kept.
  static const autoPerSong = 5;

  /// The versions of the edit [now] is for, the newest first.
  List<EditVersion> of(ZaagEdits now) => [
    for (final v in _all.reversed)
      if (v.input == now.input && _fits(v, now)) v,
  ];

  static bool _fits(EditVersion v, ZaagEdits now) {
    try {
      final e = ZaagEdits.fromJson(v.edits);
      if (e.fits(now.input, now.blocks, now.cut)) return true;
      // (Or in another order of the user's: of the same edit all the same.)
      return (e.order != null || now.order != null) &&
          sameBars(e.order?.from ?? e.cut, now.order?.from ?? now.cut);
    } catch (_) {
      return false;
    }
  }

  /// Keeps [now] as a version; [at]: the time it gets; [kicks]: what is to be
  /// known of its kicks. [auto]: the app keeps it, not the user.
  EditVersion add(
    ZaagEdits now,
    DateTime at, {
    required KeptKicks kicks,
    bool auto = false,
  }) {
    var n = 0;
    for (final v in _all) {
      if (v.input != now.input) continue;
      final m = RegExp(r'^Version (\d+)$').firstMatch(v.name);
      final k = m == null ? 0 : int.parse(m.group(1)!);
      if (k > n) n = k;
    }
    final v = EditVersion(
      auto ? 'Earlier changes' : 'Version ${n + 1}',
      now.input,
      at,
      Map<String, dynamic>.from(jsonDecode(jsonEncode(now.toJson())) as Map),
      kicks: kicks,
      auto: auto,
    );
    _all.add(v);
    final mine = [
      for (final x in _all)
        if (x.input == now.input && x.auto == auto) x,
    ];
    if (mine.length > (auto ? autoPerSong : perSong)) _all.remove(mine.first);
    if (_all.length > most) {
      _all.remove(_all.firstWhere((x) => x.auto, orElse: () => _all.first));
    }
    _save();
    return v;
  }

  void remove(EditVersion v) {
    _all.remove(v);
    _save();
  }

  void _save() {
    try {
      final f = File(path);
      f.parent.createSync(recursive: true);
      final tmp = File('$path.tmp')
        ..writeAsStringSync(jsonEncode([for (final v in _all) v.toJson()]));
      tmp.renameSync(path);
    } catch (_) {
      // (They stay until the app closes.)
    }
  }
}
