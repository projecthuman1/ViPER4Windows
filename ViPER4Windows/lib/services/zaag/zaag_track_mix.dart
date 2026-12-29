// STAND-IN (replaced at the merge)
import 'dart:typed_data';
import 'package:viper4windows/services/zaag/zaag_editor_controller.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';

enum MixTrack { kicks, melody, vocals, song }

class TrackMix {
  final double db;
  final bool mute;
  final List<(double, double)> curve;
  const TrackMix({this.db = 0, this.mute = false, this.curve = const []});
  bool get isPlain => db == 0 && !mute && curve.isEmpty;
}

final _mix = <MixTrack, TrackMix>{};
final _solo = <MixTrack>{};

extension ZaagEditorMix on ZaagEditorController {
  TrackMix trackOf(MixTrack t) => _mix[t] ?? const TrackMix();
  void setTrackDb(MixTrack t, double db, {bool done = true}) {
    final m = trackOf(t);
    _mix[t] = TrackMix(db: db, mute: m.mute, curve: m.curve);
    clearNotes();
  }

  void toggleTrackMute(MixTrack t) {
    final m = trackOf(t);
    _mix[t] = TrackMix(db: m.db, mute: !m.mute, curve: m.curve);
  }

  void setTrackCurve(MixTrack t, List<(double, double)> p, {bool done = true}) {
    final m = trackOf(t);
    _mix[t] = TrackMix(db: m.db, mute: m.mute, curve: p);
  }

  void resetMix() => _mix.clear();
  Set<MixTrack> get solo => _solo;
  void toggleSolo(MixTrack t) => _solo.remove(t) ? null : _solo.add(t);
  bool audible(MixTrack t) =>
      !trackOf(t).mute && (_solo.isEmpty || _solo.contains(t));
}

extension ZaagSplit on ZaagService {
  bool get canSplitVoice => false;
  bool voiceSplit(ZaagResult r) => false;
  Future<void> splitVoice() async {}
  double get splitProgress => 0;
  bool get splitting => false;
  void cancelSplit() {}
  Float32List? voiceEnvelope(ZaagResult r) => null;
}
