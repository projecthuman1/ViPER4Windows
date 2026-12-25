// Versions of an edit the user keeps while trying things: the changes made
// in the editor at that moment, with a name. They are the changes only (no
// sound), so going back to one is instant. Kept in a file next to the
// settings, the newest [perSong] of a song and [most] in all.

import 'dart:convert';
import 'dart:io';

import 'zaag_edits.dart';

class EditVersion {
  final String name, input;
  final DateTime made;

  /// The changes ([ZaagEdits.toJson]).
  final Map<String, dynamic> edits;

  /// Kept by the app (a new edit left the changes out), not by the user.
  final bool auto;
  const EditVersion(
    this.name,
    this.input,
    this.made,
    this.edits, {
    this.auto = false,
  });

  /// How they are listed: "Version 2 (19:40)".
  String get label =>
      '$name (${made.hour.toString().padLeft(2, '0')}:'
      '${made.minute.toString().padLeft(2, '0')})';

  Map<String, dynamic> toJson() => {
    'name': name,
    'input': input,
    'made': made.toIso8601String(),
    'edits': edits,
    if (auto) 'auto': true,
  };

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
      Map<String, dynamic>.from(edits),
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
      return ZaagEdits.fromJson(v.edits).fits(now.input, now.blocks);
    } catch (_) {
      return false;
    }
  }

  /// Keeps [now] as a version; [at]: the time it gets. [auto]: the app keeps
  /// it, not the user.
  EditVersion add(ZaagEdits now, DateTime at, {bool auto = false}) {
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
