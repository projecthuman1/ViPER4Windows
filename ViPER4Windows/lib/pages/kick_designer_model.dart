import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:viper4windows/pages/kick_designer_shape.dart' show KickOutline;
import 'package:viper4windows/services/zaag/zaag_analysis.dart' show noteNames;
import 'package:viper4windows/services/zaag/zaag_beat_kick.dart' show SongFacts;
import 'package:viper4windows/services/zaag/zaag_design.dart';
import 'package:viper4windows/services/zaag/zaag_design_check.dart';
import 'package:viper4windows/services/zaag/zaag_design_kick.dart';
import 'package:viper4windows/services/zaag/zaag_design_magic.dart';
import 'package:viper4windows/services/zaag/zaag_design_names.dart';
import 'package:viper4windows/services/zaag/zaag_design_store.dart';
import 'package:viper4windows/services/zaag/zaag_move_fit.dart';

// What the kick designer works on, without anything that is drawn or heard:
// the kick in hand and its steps, the collection, and the calls to the magic,
// which all run beside the thread that draws.

/// The song that is open in Zaagify, as far as the designer needs it.
@immutable
class DesignerSong {
  /// Another one is another song (or another edit of it).
  final String id;
  final SongFacts facts;

  /// The style its edit is made in; null: any.
  final String? style;

  /// Whether there is an edit of it that a kick can be heard over.
  final bool hasEdit;

  const DesignerSong({
    required this.id,
    required this.facts,
    this.style,
    this.hasEdit = false,
  });

  KickAt get at => (
    bpm: facts.kickBpm.isFinite
        ? facts.kickBpm.clamp(80.0, 240.0).toDouble()
        : kUsualAt.bpm,
    homeHz: facts.homeHz.isFinite && facts.homeHz > 0
        ? facts.homeHz
        : kUsualAt.homeHz,
  );

  /// Its low note: "F#".
  String get note {
    final midi = 69 + 12 * math.log(at.homeHz / 440) / math.ln2;
    return noteNames[midi.round() % 12];
  }

  String get says => 'Your song: ${at.bpm.round()} beats a minute, note $note';
}

/// A short message at the bottom of the window. With [action] it stays for
/// 8 seconds and has a button.
typedef DesignerNote = ({String text, String? action, VoidCallback? onAction});

/// A kick to be heard once. [pulled]: it is still being changed.
typedef KickAsk = ({KickDesign kick, bool pulled});

/// What the window waits for.
enum DesignerBusy { wand, wish, dice, song, mix, fix }

/// A few kicks to pick from; [cards] null: they are still being made.
@immutable
class DesignerCards {
  final String title;
  final List<KickCard>? cards;

  /// The one that was clicked last.
  final int? heard;
  const DesignerCards(this.title, this.cards, [this.heard]);
}

/// Runs a job beside the thread that draws. The job may not hold on to
/// anything that can't be sent to another isolate.
abstract class DesignerWork {
  /// [soon]: before all that wait without it.
  Future<T> run<T>(T Function() job, {bool soon = true});
  void close();
}

/// One long-lived isolate, which keeps what it has struck and measured.
class IsolateWork implements DesignerWork {
  final _waiting = <_Job>[];
  _Job? _now;
  Isolate? _isolate;
  SendPort? _to;
  ReceivePort? _from;
  Future<void>? _starting;
  bool _closed = false;

  @override
  Future<T> run<T>(T Function() job, {bool soon = true}) {
    final j = _Job(job);
    if (_closed) return Future.error(StateError('closed'));
    final at = soon ? _waiting.indexWhere((w) => !w.soon) : -1;
    j.soon = soon;
    at < 0 ? _waiting.add(j) : _waiting.insert(at, j);
    unawaited(_next());
    return j.done.future.then((v) => v as T);
  }

  Future<void> _next() async {
    try {
      await (_starting ??= _start());
    } catch (e, s) {
      _starting = null;
      for (final j in [..._waiting]) {
        j.done.completeError(e, s);
      }
      _waiting.clear();
      return;
    }
    if (_closed || _now != null || _waiting.isEmpty) return;
    final j = _now = _waiting.removeAt(0);
    try {
      _to!.send(j.job);
    } catch (e, s) {
      _now = null;
      j.done.completeError(e, s);
      unawaited(_next());
    }
  }

  Future<void> _start() async {
    final from = _from = ReceivePort();
    final ready = Completer<SendPort>();
    from.listen((m) {
      if (m is SendPort) return ready.complete(m);
      final j = _now;
      _now = null;
      final (Object? value, String? error) = m as (Object?, String?);
      error == null
          ? j?.done.complete(value)
          : j?.done.completeError(StateError(error));
      unawaited(_next());
    });
    _isolate = await Isolate.spawn(_main, from.sendPort, errorsAreFatal: false);
    if (_closed) _isolate!.kill(priority: Isolate.immediate);
    _to = await ready.future;
  }

  static void _main(SendPort to) {
    final from = ReceivePort();
    to.send(from.sendPort);
    from.listen((job) {
      try {
        to.send(((job as Object? Function())(), null));
      } catch (e) {
        to.send((null, '${e.runtimeType}'));
      }
    });
  }

  @override
  void close() {
    _closed = true;
    _waiting.clear();
    _isolate?.kill(priority: Isolate.immediate);
    _from?.close();
  }
}

class _Job {
  final Object? Function() job;
  final done = Completer<Object?>();
  bool soon = true;
  _Job(this.job);
}

// The jobs, each made in a function of its own: closures of one function share
// what they hold, and one of them that holds the controller would keep all of
// them from being sent to the isolate.

KickDesign Function() _fixJob(KickDesign k, KickAt at) =>
    () => repairKick(k, at: at);

KickDesign Function() _touchJob(
  KickDesign k,
  KickPart part,
  int? beat,
  int seed,
  Set<KickStay> stays,
  KickAt at,
) =>
    () => touchGood(k, part, beat: beat, seed: seed, stays: stays, at: at);

({KickDesign kick, String says}) Function() _wishJob(
  KickDesign k,
  KickWish wish,
  Set<KickStay> stays,
  KickAt at,
) =>
    () => wishGood(k, wish, stays: stays, at: at);

KickDesign? Function() _diceJob(
  KickDesign k,
  int seed,
  double wild,
  Set<KickStay> stays,
  List<KickDesign> recent,
  List<KickDesign> saved,
  KickAt at,
) =>
    () => throwDice(
      k,
      seed: seed,
      wild: wild,
      stays: stays,
      recent: recent,
      saved: saved,
      at: at,
    );

List<KickCard> Function() _songJob(
  SongFacts song,
  String? style,
  int seed,
  List<KickDesign> saved,
  List<KickBase> seen,
) =>
    () =>
        kicksForSong(song, style: style, seed: seed, saved: saved, seen: seen);

List<KickCard> Function() _mixJob(
  KickDesign a,
  KickDesign b,
  int seed,
  KickAt at,
) =>
    () => mixKicks(a, b, seed: seed, at: at);

({KickCollection collection, List<KickDesign> made}) Function() _restJob(
  KickCollection c,
  KickDesign main,
  int seed,
  KickAt at,
  List<String> taken,
) =>
    () => makeTheRest(c, main, seed: seed, at: at, taken: taken);

/// The controller of the designer. One per window; [close] when it closes.
///
/// It tells its listeners about every change, also while something is pulled
/// ([shown] and [pulling]). A kick that is to be heard once comes by [asks]:
/// whoever plays the loop goes by the listeners.
class KickDesignerModel extends ChangeNotifier {
  /// How many steps can be taken back.
  static const mostSteps = 60;

  final DesignStore store;

  /// For magic, and for the measuring of pictures and signs (so that neither
  /// waits for the other).
  final DesignerWork _magic, _measure;
  final math.Random _random;

  KickDesignerModel({
    DesignStore? store,
    DesignerWork? magic,
    DesignerWork? measure,
    math.Random? random,
    DesignerSong? song,
  }) : store = store ?? DesignStore.instance,
       _magic = magic ?? IsolateWork(),
       _measure = measure ?? IsolateWork(),
       _random = random ?? math.Random(),
       _song = song {
    final draft = library.draft;
    final first = draft?.kick ?? firstKick();
    _steps = [...?draft?.steps];
    _at = draft?.at ?? 0;
    // (The one in hand counts, whatever the steps say.)
    if (_steps.isEmpty || _steps[_at].id != first.id) {
      _steps = [first];
      _at = 0;
    } else {
      _steps[_at] = first;
    }
    _stays = {...?draft?.stays};
    _wild = draft?.wild ?? 0.55;
    _open(draft?.collection);
    this.store.addListener(_onStore);
    _measureHand();
  }

  bool _closed = false;

  // -------------------------------------------------------------------------
  // The kick in hand

  late List<KickDesign> _steps;
  late int _at;
  KickDesign? _pulled;

  /// The kick in hand, as it was last let go.
  KickDesign get kick => _steps[_at];

  /// The kick as it is shown: [kick], or what it is while it is pulled (or
  /// while magic works on it).
  KickDesign get shown => _pulled ?? kick;
  bool _pulling = false;
  bool get pulling => _pulling;

  /// The steps, and which of them is in hand.
  List<KickDesign> get steps => List.unmodifiable(_steps);
  int get stepAt => _at;
  bool get canUndo => _at > 0;
  bool get canRedo => _at < _steps.length - 1;

  /// Whether the kick in hand is one of the user's saved ones, and whether
  /// it is exactly as it was saved.
  bool get isMine => library.kick(kick.id) != null;
  bool get isSaved => library.kick(kick.id)?.sound == kick.sound;

  final _asks = StreamController<KickAsk>.broadcast(sync: true);

  /// The kicks that are to be heard once.
  Stream<KickAsk> get asks => _asks.stream;

  /// Lets [kick] (null: the one in hand) be heard once.
  void play([KickDesign? kick]) => _ask(kick ?? this.kick);
  void _ask(KickDesign k, {bool pulled = false}) {
    if (!_closed) _asks.add((kick: k, pulled: pulled));
  }

  /// While something is pulled: shown and heard, but no step yet.
  void pull(KickDesign k) {
    if (_closed) return;
    _stopMagic();
    _pulled = k;
    _pulling = true;
    _ask(k, pulled: true);
    notifyListeners();
  }

  /// Before another kick than the one in hand comes: what was changed about
  /// one of the open collection is saved, as its place shows it already.
  void _keepHand() {
    final k = kick, saved = library.kick(k.id);
    if (saved == null || !_collection.kicks.contains(k.id)) return;
    // (Its level alone is no change: that goes by the song.)
    if (saved.copyWith(loud: 0).sound == k.copyWith(loud: 0).sound) return;
    final known = _check != null;
    if (!_put(k)) return;
    say('"${k.name}" is saved.');
    if (known) return;
    // (With the level it has to have, as soon as that is known.)
    final at = pitch;
    _measure
        .run(checkJob(k, at), soon: false)
        .then((c) {
          final now = library.kick(k.id);
          if (_closed || now == null || now.sound != k.sound) return;
          if ((now.loud - c.loud).abs() < 0.05) return;
          store.put(library.putKick(now.copyWith(loud: c.loud)));
        })
        .catchError((_) {});
  }

  /// Takes [k] in hand as a new step. [play]: it is heard once.
  void step(KickDesign k, {bool play = true}) {
    if (_closed) return;
    _stopMagic();
    _pulled = null;
    _pulling = false;
    k = _ownOf(k);
    if (k.id != kick.id) {
      _chosen = null;
      _keepHand();
    }
    if (k.sound != kick.sound || k.id != kick.id || k.name != kick.name) {
      _steps = [..._steps.take(_at + 1), k];
      if (_steps.length > mostSteps) {
        _steps = _steps.sublist(_steps.length - mostSteps);
      }
      _at = _steps.length - 1;
      _changed();
    }
    if (play) _ask(k);
    notifyListeners();
  }

  void undo() => goTo(_at - 1);
  void redo() => goTo(_at + 1);

  /// Goes back (or forward) to the step [i].
  void goTo(int i) {
    if (_closed || i == _at || i < 0 || i >= _steps.length) return;
    _stopMagic();
    _pulled = null;
    _pulling = false;
    if (_steps[i].id != kick.id) _keepHand();
    _at = i;
    _changed();
    _ask(kick);
    notifyListeners();
  }

  /// Another name for the kick in hand; of a saved one also under Mine.
  void rename(String name) => renameKick(kick.id, name);

  void _changed() {
    if ((_chosen ?? 0) >= kick.beats.ceil() || !kick.canGallop) _chosen = null;
    _keepDraft();
    _measureHand();
  }

  void _keepDraft() => store.put(
    library.withDraft(
      KickDraft(
        kick,
        steps: _steps,
        at: _at,
        collection: _collection.id,
        stays: _stays,
        wild: _wild,
        extra: library.draft?.extra ?? const {},
      ),
    ),
  );

  int? _chosen;

  /// The beat that a click on a gallop is for; null: all of them.
  int? get chosen => _chosen;
  set chosen(int? beat) {
    if (beat == _chosen) return;
    _chosen = beat;
    notifyListeners();
  }

  /// The gallop [g] for the chosen beat, or for all of them.
  void gallop(Gallop g) {
    if (!kick.canGallop) {
      return say("Short kicks don't gallop. Pull the length first.");
    }
    final beat = _chosen;
    final many = math.max(kick.beats.ceil(), beat == null ? 0 : beat + 1);
    step(
      kick.copyWith(
        move: beat == null
            ? [BeatMove(g)]
            : [
                for (var i = 0; i < many; i++)
                  i == beat ? BeatMove(g) : kick.moveAt(i).move,
              ],
      ),
    );
  }

  /// Another rhythm (a step, and kept with the kick).
  void rhythm(KickRhythm r) => step(kick.copyWith(rhythmId: r.id), play: false);

  /// Whether the kick in hand has a name and a place of its own: a saved one
  /// or a ready-made one. (A click on what it is made from leaves it alone.)
  bool get isKept => isMine || readyKick(kick.id) != null;

  /// Takes the kick of the app [base] in hand as it is; where it is what the
  /// kick in hand is made from, only its tone changes. (Not with a kept one in
  /// hand: there it is another kick.)
  void start(KickBase base) {
    if (_isFrom(base) && !isKept) return tone(base.tone);
    step(
      KickDesign(
        id: newKickId(random: _random, taken: _taken),
        name: baseKickOf(base)?.label ?? base.style,
        base: base,
        beats: 4,
      ),
    );
  }

  bool _isFrom(KickBase b) =>
      kick.base.style == b.style && kick.base.kick == b.kick;

  /// The tone [t] for the kick in hand.
  void tone(int t) {
    if (kick.base.tone == t) return;
    step(kick.copyWith(base: kick.base.withTone(t), loud: 0));
  }

  /// The next tone of the kick of the app that the one in hand is made from.
  void nextTone() {
    final b = kick.base, many = baseKickOf(b)?.tones ?? 1;
    if (many > 1) tone((b.tone + 1) % many);
  }

  /// Opens the saved or ready-made kick [id].
  void open(String id) {
    if (library.kick(id) ?? readyKick(id) case final k?) step(k);
  }

  /// Takes [k] in hand, and opens the collection [collection] if there is one
  /// with that id.
  void show(KickDesign k, {String collection = ''}) {
    if (_closed) return;
    if (library.collection(collection) != null &&
        collection != _collection.id) {
      _keepHand();
      _open(collection);
      _keepDraft();
      notifyListeners();
    }
    step(k, play: false);
  }

  /// Whether [k] is a ready-made kick, as it comes.
  static bool isReady(KickDesign k) =>
      readyKick(k.id)?.sound == k.sound && readyKick(k.id)?.name == k.name;

  /// [k], or if it was a ready-made kick and is not one any more, a kick of its
  /// own.
  KickDesign _ownOf(KickDesign k) {
    final r = readyKick(k.id);
    if (r == null || isReady(k)) return k;
    return k.copyWith(
      id: newKickId(random: _random, taken: _taken),
      name: k.name == r.name ? _nextName(k.name) : null,
    );
  }

  /// "Rusty Robot 2", or the first number after it that is free.
  String _nextName(String of) {
    final names = {for (final x in library.kicks) x.name.toLowerCase()};
    for (var n = 2; ; n++) {
      final end = ' $n';
      final most = kNameLength - end.length;
      final head = of.length > most ? of.substring(0, most) : of;
      final name = cleanKickName('$head$end');
      if (!names.contains(name.toLowerCase())) return name;
    }
  }

  bool _taken(String id) => library.taken(id) || _steps.any((s) => s.id == id);

  // -------------------------------------------------------------------------
  // How it looks and whether it is a good one

  KickCheck? _check;
  KickOutline? _outline;

  /// What was measured of the kick in hand; null: not there yet.
  KickCheck? get check => _check;
  KickOutline? get outline => _outline;
  int _measuring = 0;
  Completer<void>? _measured;
  Timer? _wait;

  void _measureHand() {
    final k = kick, at = pitch, n = ++_measuring;
    _measured?.complete();
    final done = _measured = Completer<void>();
    _wait?.cancel();
    _check = null;
    // (Not for every step of a quick row of them.)
    _wait = Timer(const Duration(milliseconds: 60), () async {
      try {
        if (_closed || n != _measuring) return;
        final o = await _measure.run(outlineJob(k, at));
        if (_closed || n != _measuring) return;
        _outline = o;
        notifyListeners();
        final c = await _measure.run(checkJob(k, at));
        if (_closed || n != _measuring) return;
        _check = c;
        _setLoud(k, c.loud);
        notifyListeners();
      } catch (_) {
        // (No sign then; the kick is still there.)
      } finally {
        if (identical(done, _measured)) {
          _measured = null;
          done.complete();
        }
      }
    });
  }

  /// (Not a step: it is the same kick at its right level.)
  void _setLoud(KickDesign k, double loud) {
    // (The ready-made ones have theirs.)
    if (!identical(kick, k) || isReady(k)) return;
    if ((k.loud - loud).abs() < 0.05) return;
    _steps[_at] = k.copyWith(loud: loud);
    _keepDraft();
  }

  /// Jobs for a [DesignerWork]: a picture of [k] and what is wrong with it.
  static KickOutline Function() outlineJob(KickDesign k, KickAt at) =>
      () => KickOutline.of(k, at);

  static KickCheck Function() checkJob(KickDesign k, KickAt at) {
    final x = _asPlayed(k);
    return () => checkKick(x, at: at);
  }

  /// (A kick with a thin low plays its quick hits slower than its rhythm says:
  /// they are not to be measured as quick ones.)
  static KickDesign _asPlayed(KickDesign k) {
    final fit = kickFitOf(k.base, driven: k.driven);
    return (fit.weakRow || fit.thirdsOnly) &&
            (k.rhythm == KickRhythm.ttt || k.rhythm == KickRhythm.speedUp)
        ? k.copyWith(rhythmId: KickRhythm.straight.id)
        : k;
  }

  /// A click on the sign: mends the kick, or plays a good one.
  void fix() {
    final c = _check, k = kick, at = pitch;
    if (c == null || c.good) return play();
    final x = _asPlayed(k);
    _doMagic(DesignerBusy.fix, _fixJob(x, at), (y) {
      if (y.sound == x.sound) {
        return say('I could not make it better. Try the magic wand.');
      }
      _stepMade(y.copyWith(rhythmId: k.rhythmId), k);
    });
  }

  // -------------------------------------------------------------------------
  // The song

  DesignerSong? _song;

  /// The song that is open in Zaagify; null: none.
  DesignerSong? get song => _song;
  set song(DesignerSong? s) {
    if (_closed || identical(s, _song)) return;
    final was = pitch;
    _song = s;
    if (pitch != was) _measureHand();
    notifyListeners();
  }

  /// Said in place of the song while it is not known yet; null: nothing.
  String? get listening => _listening;
  String? _listening;
  set listening(String? s) {
    if (_closed || s == _listening) return;
    _listening = s;
    notifyListeners();
  }

  /// The tempo and the note kicks are made for and heard at.
  KickAt get pitch => _song?.at ?? kUsualAt;

  // -------------------------------------------------------------------------
  // The magic

  DesignerBusy? _busy;
  int _spell = 0;
  VoidCallback? _again;

  /// What is being worked on; null: nothing.
  DesignerBusy? get busy => _busy;

  bool _wand = false;

  /// Whether the wand is out: the next click on a part changes it.
  bool get wand => _wand;
  set wand(bool out) {
    if (out == _wand) return;
    _wand = out;
    notifyListeners();
  }

  late Set<KickStay> _stays;
  late double _wild;

  /// What magic leaves as it is, and how far the dice go, 0 to 1.
  Set<KickStay> get stays => Set.unmodifiable(_stays);
  double get wild => _wild;
  void toggleStay(KickStay s) {
    _stays.contains(s) ? _stays.remove(s) : _stays.add(s);
    _keepDraft();
    notifyListeners();
  }

  /// [done]: it was let go.
  void setWild(double w, {bool done = true}) {
    _wild = w.clamp(0.0, 1.0);
    if (done) _keepDraft();
    notifyListeners();
  }

  int _seed() => _random.nextInt(0x7fffffff) + 1;

  /// Whoever changes the kick by hand meanwhile wins.
  void _stopMagic() {
    _spell++;
    _again = null;
    _next = null;
    _busy = null;
  }

  KickWish? _next;

  /// The wish that waits for the magic that is going on; null: none.
  KickWish? get nextWish => _next;

  /// Takes [made] in hand, which magic made of [from] (with the name that one
  /// got meanwhile).
  void _stepMade(KickDesign made, KickDesign from) => step(
    made.id == from.id
        ? made.copyWith(id: kick.id, name: kick.name, rev: kick.rev)
        : made,
  );

  Future<void> _doMagic<T>(
    DesignerBusy what,
    T Function() job,
    void Function(T made) use,
  ) async {
    final n = ++_spell;
    _again = null;
    _next = null;
    _busy = what;
    notifyListeners();
    try {
      final made = await _magic.run(job);
      if (_closed || n != _spell) return;
      final again = _again;
      _busy = null;
      _pulled = null;
      use(made);
      again?.call();
    } catch (_) {
      if (_closed || n != _spell) return;
      _busy = null;
      _pulled = null;
      _again = null;
      _next = null;
      _cards = null;
      say('That one did not work out. Your last kick is still here.');
    }
    if (!_closed) notifyListeners();
  }

  /// The wand on [part], or on the gallop of [beat].
  void touch(KickPart part, {int? beat}) {
    if (_busy != null) return;
    final k = kick, seed = _seed(), stays = {..._stays}, at = pitch;
    final stay = beat != null
        ? KickStay.gallops
        : switch (part) {
            KickPart.hit => KickStay.hit,
            KickPart.fall || KickPart.low => KickStay.low,
            KickPart.metal || KickPart.dirt => KickStay.metal,
            KickPart.length => KickStay.length,
          };
    if (stays.contains(stay)) {
      return say(
        beat != null
            ? 'The gallops stay as they are. Click them on the right to let '
                  'them go.'
            : 'That part stays as it is. Click it on the right to let it go.',
      );
    }
    final quick = touchKick(k, part, beat: beat, seed: seed, stays: stays);
    _wand = false;
    if (quick.sound == k.sound) {
      say('This kick has nothing there to change. Try another part.');
      return notifyListeners();
    }
    _pulled = quick;
    _doMagic(
      DesignerBusy.wand,
      _touchJob(k, part, beat, seed, stays, at),
      (made) => _stepMade(made, k),
    );
  }

  /// One of the wishes under the wand.
  void wish(KickWish w) {
    if (_busy case DesignerBusy.wish || DesignerBusy.wand || DesignerBusy.fix) {
      // (The last click is kept.)
      _again = () => wish(w);
      _next = w;
      return notifyListeners();
    }
    if (_busy != null) return;
    final k = kick, stays = {..._stays}, at = pitch;
    final quick = wishKick(k, w, stays: stays);
    if (quick.kick.sound == k.sound) return say(quick.says);
    _pulled = quick.kick;
    _doMagic(DesignerBusy.wish, _wishJob(k, w, stays, at), (made) {
      if (made.kick.sound != k.sound) _stepMade(made.kick, k);
      say(made.says);
    });
  }

  /// "Surprise me".
  void dice() {
    if (_stays.length == KickStay.values.length) {
      return say('Everything is staying as it is. Let one thing go first.');
    }
    if (_busy == DesignerBusy.dice) {
      // (One click ahead is kept.)
      _again = dice;
      return;
    }
    if (_busy != null) return;
    final k = kick, seed = _seed(), wild = _wild, stays = {..._stays};
    final at = pitch, saved = library.kicks;
    final recent = [
      for (final s in _steps)
        if (s.seed != 0) s,
    ];
    _doMagic(
      DesignerBusy.dice,
      _diceJob(k, seed, wild, stays, recent, saved, at),
      (made) {
        if (made == null) return;
        step(made);
        say('Meet ${made.name}');
      },
    );
  }

  DesignerCards? _cards;
  VoidCallback? _more;

  /// The kicks to pick from; null: none are shown.
  DesignerCards? get cards => _cards;

  void _makeCards(
    DesignerBusy what,
    String title,
    List<KickCard> Function() job,
    VoidCallback more,
    String none,
  ) {
    if (_busy != null) return;
    _wand = false;
    _more = more;
    _cards = DesignerCards(title, null);
    _doMagic(what, job, (List<KickCard> made) {
      if (made.isEmpty) {
        _cards = null;
        return say(none);
      }
      _cards = DesignerCards(title, made);
    });
  }

  /// The song the four kicks were made for last.
  String? _forSong;

  /// "Make it for my song".
  void forSong() {
    final song = _song;
    if (song == null) return say('Open a song in Zaagify first.');
    final facts = song.facts, style = song.style, seed = _seed();
    final saved = library.kicks;
    final seen = _forSong == song.id
        ? [...?_cards?.cards?.map((c) => c.kick.base)]
        : const <KickBase>[];
    _forSong = song.id;
    _makeCards(
      DesignerBusy.song,
      'Made for your song',
      _songJob(facts, style, seed, saved, seen),
      forSong,
      'That one did not work out. Your last kick is still here.',
    );
  }

  final _parents = <KickDesign?>[null, null];

  /// The two kicks to mix.
  List<KickDesign?> get parents => List.unmodifiable(_parents);
  void setParent(int i, KickDesign? k) {
    _parents[i] = k;
    notifyListeners();
  }

  /// "Make four" of the two [parents].
  void mix() {
    final a = _parents[0], b = _parents[1];
    if (a == null || b == null) return;
    final seed = _seed(), at = pitch;
    _makeCards(
      DesignerBusy.mix,
      'Four new kicks',
      _mixJob(a, b, seed, at),
      mix,
      'Those two are twins. Pick another one.',
    );
  }

  void playCard(int i) {
    final c = _cards, k = c?.cards?.elementAtOrNull(i)?.kick;
    if (c == null || k == null) return;
    _cards = DesignerCards(c.title, c.cards, i);
    _ask(k);
    notifyListeners();
  }

  void takeCard(int i) {
    final k = _cards?.cards?.elementAtOrNull(i)?.kick;
    if (k == null) return;
    _cards = null;
    step(k);
  }

  /// "Four more".
  void moreCards() {
    if (_busy == null) _more?.call();
  }

  /// "Keep the one I had".
  void closeCards() {
    if (_cards == null) return;
    _cards = null;
    _stopMagic();
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // What is saved

  KickLibrary get library => store.library;

  void _onStore() {
    if (_closed) return;
    // (A backup came back, or it was deleted elsewhere.)
    if (library.collection(_collection.id) case final c?) {
      _collection = c;
    } else if (_kept) {
      _open(null);
    }
    notifyListeners();
  }

  Future<void> _ready() async =>
      _measured?.future.timeout(const Duration(seconds: 3), onTimeout: () {});

  /// "Save kick": one of Mine is saved again; a new one goes to the first free
  /// place of the collection too.
  Future<void> save() async {
    // (With the level it has to have.)
    await _ready();
    if (_closed) return;
    if (isMine) {
      if (!_put(kick)) return;
      return say('"${kick.name}" is saved.');
    }
    final free = _collection.free;
    if (!_put(kick)) return;
    if (free == null) {
      return say(
        '"${kick.name}" is saved under Mine. '
        'This collection is full. Start a new one.',
      );
    }
    _putCollection(_collection.put(free, kick.id));
    say('"${kick.name}" is saved as ${KickJob.values[free].label}.');
  }

  /// Puts [k] under Mine; false: there is no room.
  bool _put(KickDesign k) {
    final from = k.id;
    if (isReady(k)) {
      // (As one of the user's own: the ready-made one stays what it is.)
      final there = library.kicks
          .where((x) => x.sound == k.sound && x.name == k.name)
          .firstOrNull;
      k =
          there ??
          k.copyWith(
            id: newKickId(random: _random, taken: _taken),
          );
    }
    if (library.kicksFull && library.kick(k.id) == null) {
      say('You have $kMostKicks kicks. Delete one first.');
      return false;
    }
    if (k.made.isEmpty) k = k.copyWith(made: dayOf(DateTime.now()));
    store.put(library.putKick(k));
    final now = library.kick(k.id);
    // (With its new version, in all of its steps that are the same.)
    if (now != null) {
      for (var i = 0; i < _steps.length; i++) {
        if ((_steps[i].id == k.id || _steps[i].id == from) &&
            _steps[i].sound == k.sound &&
            (from == k.id || isReady(_steps[i]))) {
          _steps[i] = now;
        }
      }
      _keepDraft();
    }
    return true;
  }

  /// "Rename" of the kick [id], saved or in hand.
  void renameKick(String id, String name) {
    final n = cleanKickName(name);
    if (_closed || n.isEmpty) return notifyListeners();
    if (library.kick(id) case final k? when k.name != n) {
      store.put(library.putKick(k.copyWith(name: n)));
    }
    final rev = library.kick(id)?.rev;
    // (A ready-made one with another name is one of the user's own.)
    final own = readyKick(id) != null && readyKick(id)!.name != n
        ? newKickId(random: _random, taken: _taken)
        : null;
    for (var i = 0; i < _steps.length; i++) {
      if (_steps[i].id == id) {
        _steps[i] = _steps[i].copyWith(id: own, name: n, rev: rev);
      }
    }
    _keepDraft();
    notifyListeners();
  }

  /// "Make a copy" of the saved kick [id], right under Mine.
  void copy(String id) {
    final k = library.kick(id);
    if (k == null) return;
    final name = _nextName(k.name);
    final made = k.copyWith(
      id: newKickId(random: _random, taken: _taken),
      rev: 1,
      name: name,
      made: dayOf(DateTime.now()),
    );
    if (_put(made)) say('"$name" is a copy of "${k.name}".');
  }

  /// "Delete" of the saved kick [id], with "Undo".
  void delete(String id) {
    final was = library, k = was.kick(id);
    if (k == null) return;
    store.put(was.dropKick(id, DateTime.now()));
    say(
      'Deleted "${k.name}".',
      action: 'Undo',
      onAction: () => _undelete(was, id),
    );
  }

  void _undelete(KickLibrary was, String id) {
    var lib = library.bringBack(id);
    // (Back to the places it had, where nothing else is there now.)
    for (final c in was.collections) {
      final now = lib.collection(c.id);
      if (now == null) continue;
      var x = now;
      for (var i = 0; i < c.kicks.length && i < x.kicks.length; i++) {
        if (c.kicks[i] == id && x.kicks[i] == null) x = x.put(i, id);
      }
      if (!identical(x, now)) lib = lib.putCollection(x);
    }
    store.put(lib);
  }

  // -------------------------------------------------------------------------
  // The collection

  late KickCollection _collection;

  /// Whether [_collection] is in the library (an empty new one is not).
  bool get _kept => library.collection(_collection.id) != null || _wasKept;
  bool _wasKept = false;

  /// The open collection. (A new one is saved with its first kick.)
  KickCollection get collection => _collection;

  /// Its kicks by place, null: empty; the one in hand as it is now.
  List<KickDesign?> get places => [
    for (final id in _collection.kicks.take(kPlaces))
      id == kick.id ? kick : library.kick(id),
  ];

  void _open(String? id) {
    final all = library.collections;
    final c = library.collection(id) ?? all.firstOrNull;
    _wasKept = c != null;
    _collection =
        c ??
        KickCollection(
          id: newCollectionId(random: _random, taken: _taken),
        );
  }

  void _putCollection(KickCollection c) {
    if (library.collectionsFull && library.collection(c.id) == null) {
      say('You have $kMostCollections collections. That is the most.');
      return;
    }
    _collection = c;
    store.put(library.putCollection(c));
    _collection = library.collection(c.id) ?? c;
    _wasKept = true;
    _keepDraft();
    notifyListeners();
  }

  /// "Next": the collection after this one.
  void nextCollection() {
    final all = library.collections;
    final i = all.indexWhere((c) => c.id == _collection.id);
    if (all.isEmpty || all.length == 1 && i == 0) {
      return say('This is your only collection. Click New for another.');
    }
    _keepHand();
    _open(all[(i + 1) % all.length].id);
    _keepDraft();
    notifyListeners();
  }

  /// "New": an empty one.
  void newCollection() {
    if (library.collectionsFull) {
      return say('You have $kMostCollections collections. That is the most.');
    }
    _keepHand();
    _wasKept = false;
    _collection = KickCollection(
      id: newCollectionId(random: _random, taken: _taken),
      name: 'Collection ${library.collections.length + 1}',
    );
    _keepDraft();
    notifyListeners();
  }

  void renameCollection(String name) {
    final n = cleanKickName(name);
    if (n.isEmpty || n == _collection.name) return notifyListeners();
    final c = _collection.copyWith(name: n);
    if (_wasKept) return _putCollection(c);
    _collection = c;
    notifyListeners();
  }

  /// Saves the kick in hand at [place]. Of a kick that is saved already as
  /// another place's, a second place gets the same one.
  Future<void> saveAt(int place) async {
    await _ready();
    if (_closed || !_put(kick)) return;
    _putCollection(_collection.put(place, kick.id));
    say('"${kick.name}" is saved as ${KickJob.values[place].label}.');
  }

  /// Puts the saved kick [id] at [place]; a ready-made one is saved first.
  void putAt(int place, String id) {
    var at = library.kick(id)?.id;
    if (readyKick(id) case final r? when at == null) {
      if (!_put(r)) return;
      at = library.kicks
          .where((k) => k.sound == r.sound && k.name == r.name)
          .firstOrNull
          ?.id;
    }
    if (at != null) _putCollection(_collection.put(place, at));
  }

  /// Changes two places over.
  void swap(int a, int b) {
    if (a != b) _putCollection(_collection.swap(a, b));
  }

  /// Takes the kick at [place] out of the collection.
  void takeOut(int place) {
    final k = library.kick(_collection.kicks[place]);
    _putCollection(_collection.put(place, null));
    if (k == null) return;
    say('"${k.name}" is out of the collection. It is still under Mine.');
  }

  /// Plays the kick at [place], opens it.
  void playAt(int place) {
    if (places[place] case final k?) _ask(k);
  }

  void openAt(int place) {
    if (places[place] case final k? when k.id != kick.id) step(k);
  }

  bool _resting = false;

  /// Whether the rest of a collection is being made.
  bool get resting => _resting;

  /// "Make the rest for me": a kick for each empty place, from the main one
  /// (none yet: the one in hand). Everything else can go on meanwhile.
  /// [done]: they are there.
  Future<void> makeRest({VoidCallback? done}) async {
    if (_resting) return;
    if (_collection.kicks.take(KickJob.extra.index).every((k) => k != null)) {
      return say('Every place is taken. Take one out and I fill it again.');
    }
    if (places[0] == null) {
      await _ready();
      if (_closed || _resting || !_put(kick)) return;
      _putCollection(_collection.put(0, kick.id));
    }
    final c = _collection, main = places[0]!, seed = _seed(), at = pitch;
    if (library.kicks.length + kPlaces > kMostKicks) {
      return say('You have $kMostKicks kicks. Delete one first.');
    }
    _resting = true;
    notifyListeners();
    try {
      final names = [for (final k in library.kicks) k.name];
      final r = await _magic.run(_restJob(c, main, seed, at, names));
      if (_closed) return;
      _resting = false;
      var lib = library;
      final was = lib.collection(c.id);
      // (It was deleted meanwhile.)
      if (was == null) return notifyListeners();
      var now = was;
      final day = dayOf(DateTime.now());
      for (var i = 1; i < kPlaces; i++) {
        final k = r.made
            .where((m) => m.id == r.collection.kicks[i])
            .firstOrNull;
        if (k == null || now.kicks[i] != null) continue;
        lib = lib.putKick(k.copyWith(made: day));
        now = now.put(i, k.id);
      }
      if (_collection.id == c.id) {
        store.put(lib);
        _putCollection(now);
        say('Now they are a whole drop.');
        done?.call();
      } else {
        store.put(lib.putCollection(now));
        say('"${now.name}" is a whole drop now.');
      }
    } catch (_) {
      if (_closed) return;
      _resting = false;
      say('That one did not work out. Your kicks are still here.');
      notifyListeners();
    }
  }

  // -------------------------------------------------------------------------
  // Pictures of other kicks

  final _pictures = <String, KickOutline?>{};

  /// The measured picture of [k]; null: it is not there yet and the listeners
  /// are told when it is.
  KickOutline? pictureOf(KickDesign k) {
    // (Its first beats: that is all that a small one shows.)
    final short = k.beats > 2 ? k.copyWith(beats: 2) : k;
    final key = short.sound;
    if (_pictures.containsKey(key)) return _pictures[key];
    if (_pictures.length > 400) _pictures.remove(_pictures.keys.first);
    _pictures[key] = null;
    _measure.run(outlineJob(short, kUsualAt), soon: false).then((o) {
      if (_closed) return;
      _pictures[key] = o;
      _tellPictures();
    }, onError: (_) {});
    return null;
  }

  Timer? _telling;
  void _tellPictures() =>
      _telling ??= Timer(const Duration(milliseconds: 150), () {
        _telling = null;
        if (!_closed) notifyListeners();
      });

  // -------------------------------------------------------------------------
  // What is said

  final _note = ValueNotifier<DesignerNote?>(null);

  /// The message to be shown now.
  ValueListenable<DesignerNote?> get note => _note;
  Timer? _noteEnds;
  void say(String text, {String? action, VoidCallback? onAction}) {
    if (_closed) return;
    _noteEnds?.cancel();
    _note.value = (text: text, action: action, onAction: onAction);
    _noteEnds = Timer(
      Duration(milliseconds: action != null ? 8000 : 2200 + 25 * text.length),
      hush,
    );
  }

  /// Takes the message away.
  void hush() {
    _noteEnds?.cancel();
    if (!_closed) _note.value = null;
  }

  /// A new name for a kick.
  String luckyName() =>
      newKickName(_random, taken: [for (final k in library.kicks) k.name]);

  /// Lets go of everything. (What was made is in the library already.)
  void close() {
    if (_closed) return;
    _closed = true;
    store.removeListener(_onStore);
    _wait?.cancel();
    _telling?.cancel();
    _noteEnds?.cancel();
    _magic.close();
    _measure.close();
    unawaited(_asks.close());
    dispose();
  }
}
