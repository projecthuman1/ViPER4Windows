// The editor's keyboard on the app's sound engine: the keys' sounds are made
// by the key bank (zaag_key_bank.dart) and played by the note engine
// (zaag_notes.dart); the player says where in the song a key went down.

import 'dart:async';

import 'zaag_editor_controller.dart';
import 'zaag_high.dart' show HighTone;
import 'zaag_key_bank.dart';
import 'zaag_melody.dart' show RemixSound;
import 'zaag_notes.dart';
import 'zaag_piano.dart';
import 'zaag_player.dart';
import 'zaag_service.dart' show ZaagResult;
import 'zaag_take.dart';

class BankSound extends PianoSound {
  BankSound(this.c, this.player, {ZaagNotes? notes, ZaagKeyBank? bank})
    : notes = notes ?? ZaagNotes() {
    this.bank = bank ?? ZaagKeyBank(this.notes, c.service);
    this.bank.addListener(notifyListeners);
    player.addListener(_volume);
    _volume();
  }

  final ZaagEditorController c;
  final ZaagPlayer player;
  final ZaagNotes notes;
  late final ZaagKeyBank bank;
  TakeKind _kind = TakeKind.kicks;

  /// How loud a kick is in what plays (the live sound knows it).
  set kickGain(double? g) => bank.kickGain = g;

  /// Why some keys have no sound, or null.
  String? get problem => bank.problem;

  void _volume() => notes.setVolume(player.volume);

  @override
  void prepare({
    required TakeKind kind,
    required List<int> midis,
    required double at,
    required HighTone high,
    RemixSound? sound,
  }) {
    final r = c.result;
    if (r == null || midis.isEmpty) return;
    _kind = kind;
    if (!notes.isOpen) notes.open();
    // (The playhead is dragged: only where it ends counts.)
    _soon?.cancel();
    final now = DateTime.now();
    final wait = now.difference(_asked).inMilliseconds < 300;
    _asked = now;
    void go() => _make(r, kind, midis, at, high, sound);
    wait ? _soon = Timer(const Duration(milliseconds: 300), go) : go();
  }

  Timer? _soon;
  DateTime _asked = DateTime(2000);

  void _make(
    ZaagResult r,
    TakeKind kind,
    List<int> midis,
    double at,
    HighTone high,
    RemixSound? sound,
  ) {
    if (kind == TakeKind.kicks) {
      bank.prepareKicks(r, c.a, KeyKicks.at(c, at, high: high));
      return;
    }
    final sorted = [...midis]..sort();
    bank.prepareMelody(
      KeyMelody.at(c, at, sound: sound),
      lo: sorted.first,
      hi: sorted.last,
    );
  }

  @override
  bool ready(int midi) => bank.ready(midi, _kind);

  @override
  double get progress => bank.progress(_kind);

  @override
  Future<double?> down(int midi) async =>
      player.songTimeAt(await bank.press(midi, _kind));

  @override
  Future<void> up(int midi) => bank.release(midi, _kind);

  @override
  Future<void> silence() => notes.allOff();

  /// The keyboard is closed: the engine's output with it.
  void rest() {
    _soon?.cancel();
    notes.close();
  }

  @override
  void dispose() {
    _soon?.cancel();
    player.removeListener(_volume);
    bank
      ..removeListener(notifyListeners)
      ..dispose();
    notes.dispose();
    super.dispose();
  }
}
