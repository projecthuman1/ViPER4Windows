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
  const EditVersion(this.name, this.input, this.made, this.edits);

  /// How they are listed: "Version 2 (19:40)".
  String get label =>
      '$name (${made.hour.toString().padLeft(2, '0')}:'
      '${made.minute.toString().padLeft(2, '0')})';

  Map<String, dynamic> toJson() => {
    'name': name,
    'input': input,
    'made': made.toIso8601String(),
    'edits': edits,
  };

  static EditVersion? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = j['name'], input = j['input'], edits = j['edits'];
    final made = DateTime.tryParse('${j['made']}');
    if (name is! String || input is! String || edits is! Map || made == null) {
      return null;
    }
    return EditVersion(name, input, made, Map<String, dynamic>.from(edits));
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

  /// Keeps [now] as a version; [at]: the time it gets.
  EditVersion add(ZaagEdits now, DateTime at) {
    var n = 0;
    for (final v in _all) {
      if (v.input != now.input) continue;
      final m = RegExp(r'^Version (\d+)$').firstMatch(v.name);
      final k = m == null ? 0 : int.parse(m.group(1)!);
      if (k > n) n = k;
    }
    final v = EditVersion(
      'Version ${n + 1}',
      now.input,
      at,
      Map<String, dynamic>.from(jsonDecode(jsonEncode(now.toJson())) as Map),
    );
    _all.add(v);
    final mine = [
      for (final x in _all)
        if (x.input == now.input) x,
    ];
    if (mine.length > perSong) _all.remove(mine.first);
    if (_all.length > most) _all.removeAt(0);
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
