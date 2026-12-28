// Where the user's kicks are found by the names an edit has for them
// ([ownStyleName]). Each isolate has its own one, and it starts out empty:
// whoever starts one that strikes, plans or tastes kicks hands the
// [DesignUse] of the settings over and registers it there first.

import 'dart:convert';

import 'zaag_design.dart';
import 'zaag_design_pack.dart';
import 'zaag_flavor.dart' show OwnKick;
import 'zaag_style_voice.dart' show StyleVoice, styleVoice;

/// The kicks and collections that are known by name in this isolate, each in
/// every version somebody registered.
abstract final class DesignRegistry {
  static final _kicks = <String, KickDesign>{};
  static final _packs = <String, KickCollection>{};
  static final _own = <String, OwnKick>{};
  static final _voices = <String, StyleVoice>{};

  /// Makes [defs] and [packs] known under their versions ([KickDesign.ref]),
  /// beside everything that is known already. One that is known under the same
  /// version is replaced. (The kicks of a collection are versions, as in a
  /// [DesignUse].)
  static void register(
    Iterable<KickDesign> defs, [
    Iterable<KickCollection> packs = const [],
  ]) {
    // (An equal copy changes nothing: what was made of the first one stays.)
    bool same(Object? was, Object now) =>
        identical(was, now) ||
        was != null && jsonEncode(was) == jsonEncode(now);
    void forget(String ref) {
      _own.remove(ownStyleName(ref));
      _voices.remove(ownStyleName(ref));
    }

    for (final d in defs) {
      if (same(_kicks[d.ref], d)) continue;
      _kicks[d.ref] = d;
      forget(d.ref);
      for (final p in _packs.values) {
        if (p.kicks.contains(d.ref)) forget(p.ref);
      }
    }
    for (final p in packs) {
      if (same(_packs[p.ref], p)) continue;
      _packs[p.ref] = p;
      forget(p.ref);
    }
  }

  /// The same for all copies of an edit; nothing for null.
  static void use(DesignUse? u) {
    if (u != null) register(u.defs, u.packs);
  }

  static KickDesign? kick(String ref) => _kicks[ref];
  static KickCollection? pack(String ref) => _packs[ref];

  /// Copies of all that the [styles] among these names (or names of banks)
  /// need, for another isolate or an edit; null: nothing of the user's is
  /// among them.
  static DesignUse? copies(Iterable<String> styles) {
    final defs = <String, KickDesign>{}, packs = <String, KickCollection>{};
    for (final name in styles) {
      final ref =
          refOfStyle(name) ??
          name.split(' · ').map(refOfStyle).nonNulls.firstOrNull;
      if (ref == null) continue;
      if (_packs[ref] case final p?) {
        packs[ref] = p;
        for (final k in p.kicks.nonNulls) {
          if (_kicks[k] case final d?) defs[k] = d;
        }
      } else if (_kicks[ref] case final d?) {
        defs[ref] = d;
      }
    }
    return defs.isEmpty
        ? null
        : DesignUse(defs: [...defs.values], packs: [...packs.values]);
  }

  /// The style [name] ('own:c_12@3', 'own:k_7f3a@2') with one flavor whose
  /// tones are the places of the collection (one tone for a single kick), and
  /// its voice. null: no such name, or not registered here. The same version
  /// gives the same objects. (Never in ownKicks or styleVoices.)
  static OwnKick? own(String name) {
    if (_own[name] case final x?) return x;
    final ref = refOfStyle(name);
    if (ref == null) return null;
    final pack = _packs[ref], single = _kicks[ref];
    final places = pack != null ? placesOf(pack, kick) : [?single];
    if (places.isEmpty) return null;
    return _own[name] = designStyle(name, pack?.name ?? single!.name, places);
  }

  /// The styles of all that [u] has: its collections, then its kicks.
  static List<OwnKick> all(DesignUse? u) => [
    if (u != null) ...[
      for (final p in u.packs) ?own(ownStyleName(p.ref)),
      for (final d in u.defs) ?own(ownStyleName(d.ref)),
    ],
  ];

  static StyleVoice? voice(String name) {
    if (_voices[name] case final x?) return x;
    final like = own(name) == null ? null : soundsLike(name);
    return like == null || refOfStyle(like) != null
        ? null
        : _voices[name] = styleVoice(like).called(name);
  }

  /// The style of the app that whatever goes by a style's name (its mix, its
  /// percussion, its arrangement) takes [name] for: the one its collection
  /// leans on, or that its kick is of. Every other name is itself.
  static String soundsLike(String name) {
    final ref = refOfStyle(name);
    if (ref == null) return name;
    final lean = _packs[ref]?.lean ?? '';
    if (lean.isNotEmpty && refOfStyle(lean) == null) return lean;
    // (A single kick, or a collection without a main kick: by the one that
    // plays there.)
    return switch (own(name)?.flavors.first) {
      final DesignFlavor f => f.place(0).base.style,
      _ => name,
    };
  }

  /// Forgets everything (for tests).
  static void clear() {
    _kicks.clear();
    _packs.clear();
    _own.clear();
    _voices.clear();
  }
}

/// The style [name] as the app shows it: a kick of the user's by what the
/// user called it.
String styleTitle(String name) => refOfStyle(name) == null
    ? name
    : DesignRegistry.own(name)?.flavors.first.label ?? kMyKicks;

/// What the names of files call the user's own kicks.
const kMyKicks = 'My kicks';
