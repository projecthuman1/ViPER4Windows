// The editor's mixer: the volume, mute and curve of each track (see
// zaag_track_mix.dart) as changes of the edit, and which tracks are listened
// to alone.
part of 'zaag_editor_controller.dart';

extension ZaagMixer on ZaagEditorController {
  TrackMix trackOf(MixTrack t) => edits.mix.of(t);

  /// The volume of [t], dB. While a fader is dragged ([done] false) it is heard
  /// and shown; the whole drag is one Undo step, made with the last call.
  void setTrackDb(MixTrack t, double db, {bool done = true}) =>
      _mixTo(edits.mix.put(t, trackOf(t).copyWith(db: db)), done: done);

  void toggleTrackMute(MixTrack t) =>
      _mixTo(edits.mix.put(t, trackOf(t).copyWith(mute: !trackOf(t).mute)));

  /// The curve of [t]'s volume: beats of the edit from its first downbeat, and
  /// dB on top of the track's volume (none: no curve). [done] as in
  /// [setTrackDb].
  void setTrackCurve(MixTrack t, List<CurvePoint> points, {bool done = true}) =>
      _mixTo(edits.mix.put(t, trackOf(t).copyWith(curve: points)), done: done);

  void resetMix() => _mixTo(MixEdits.none);

  void _mixTo(MixEdits mix, {bool done = true}) {
    _overTo(edits.withMix(mix), moved: mix != edits.mix, done: done);
  }

  /// [next] comes after the kicks and the notes: the plan stays. While
  /// something is dragged ([done] false) it is heard and shown; the whole drag
  /// is one Undo step, made with the last call.
  void _overTo(ZaagEdits next, {required bool moved, bool done = true}) {
    if (moved) {
      _mixDrag ??= jsonEncode(edits.toJson());
      edits = service.edits = next;
    }
    if (done) _endMixDrag();
    if (!moved) return;
    revision++;
    _tell();
  }

  /// A drag of the mixer becomes the Undo step it is.
  void _endMixDrag() {
    final was = _mixDrag;
    _mixDrag = null;
    if (was == null || was == jsonEncode(edits.toJson())) return;
    _undo.add(was);
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
  }

  /// The tracks listened to alone (none: all are). For listening only: not
  /// saved, not in the file, no Undo.
  Set<MixTrack> get solo => Set.unmodifiable(_solo);
  void toggleSolo(MixTrack t) {
    if (!_solo.remove(t)) _solo.add(t);
    _tell();
  }

  /// Whether the singing has a track of its own in this edit (else it plays
  /// with the song, and the song's volume is its volume).
  bool get voiceApart {
    final r = result;
    return r != null && service.voiceSplit(r);
  }

  /// Whether [t] is heard now: not muted, and no other track plays alone.
  bool audible(MixTrack t) {
    final split = (t == MixTrack.song || t == MixTrack.vocals) && voiceApart;
    return TrackLevels(edits.mix, solo: _solo, split: split).sounds(t);
  }

  /// The mixer for the live sound: as it is now ([split]: the live sound has
  /// the singing on its own), and as the file was made with.
  LiveTracks tracksNow({required bool split}) =>
      LiveTracks(edits.mix, a, solo: _solo, split: split, studio: edits.studio);
  LiveTracks get tracksRendered => LiveTracks(
    _renderedEdits.mix,
    a,
    split: result?.melodyBase?['voice'] == true,
    studio: _renderedEdits.studio,
  );

  /// Whether the file plays with other volumes than the mixer has now.
  bool get _mixUnheard {
    if (_renderedEdits.mix != edits.mix ||
        _renderedEdits.studio != edits.studio) {
      return true;
    }
    // (Split since: the file has the singing at the volume of the song.)
    return (edits.mix.needsVoice || edits.studio.needsVoice) &&
        result?.melodyBase?['voice'] != true &&
        voiceApart;
  }
}
