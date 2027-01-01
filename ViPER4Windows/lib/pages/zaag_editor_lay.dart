// The live sound of what the Studio lays over the edit: every track on its own
// through its effects, the beat and the sounds on top (see zaag_studio_fx.dart).
part of 'zaag_editor.dart';

extension _Lay on _ZaagEditorState {
  /// The user's own sounds of this edit are read, once each.
  Future<StudioBand> _bandNow(LiveTracks tracks) async {
    final missing = tracks.studio.files.difference({..._ownSounds.keys});
    if (missing.isNotEmpty) {
      final read = await loadStudioFiles(
        z.ffmpegPath,
        StudioEdits.none.withClips([
          for (final f in missing) SoundClip(file: f, at: 0, beats: 1),
        ]),
        z.studioSounds,
        ZaagPlayer.sr,
      );
      // (One that is gone is silent.)
      for (final f in missing) {
        _ownSounds[f] = read[f] ?? Float32List(0);
      }
    }
    final of = (c.a, _ownSounds.length);
    if (_band == null || _bandOf != of) {
      _bandOf = of;
      _band = StudioBand(
        beats: tracks.beats,
        beat: c.a.beatSec,
        root: c.a.key.root,
        cents: c.melodyCents,
        sr: ZaagPlayer.sr,
        files: _ownSounds,
      );
    }
    return _band!;
  }

  /// [from, to) seconds of the edit with everything in; [only]: one track of it
  /// alone, as it goes into the song (null: it has none there).
  Future<Float32List?> _withStudio(
    ZaagLiveMix live,
    LiveTracks tracks,
    double from,
    double to, {
    required List<KickHit> hits,
    required double Function(double t)? bedGain,
    required (VoiceLift?, VoiceLift?) voice,
    MixTrack? only,
  }) async {
    const sr = ZaagPlayer.sr;
    final studio = tracks.studio, beats = tracks.beats, plan = c.plan;
    final band = await _bandNow(tracks);
    final (x, y) = studioReach(studio, beats, from, to);
    final a = math.max(0.0, x - .15), b = math.min(c.a.duration, y + .02);
    final frames = ((b - a) * sr).round() + 1;
    final out = Float32List(2 * frames);
    GainCurve? at(MixTrack t) => tracks.levels(t, a, frames, sr);
    var any = only == null;
    void add(MixTrack t, Float32List? x) {
      if (x == null || only != null && only != t) return;
      any = true;
      playTrack(x, sr, studio, t, beats, c.a.beatSec, from: a);
      for (var i = 0; i < math.min(out.length, x.length); i++) {
        out[i] += x[i];
      }
    }

    final apart = studio.needsVoice || only != null;
    final (song, sung) = live.under(
      a,
      b,
      bedGain: bedGain,
      song: at(MixTrack.song),
      vocals: at(MixTrack.vocals),
      apart: apart,
    );
    // (What the singing gains goes with the singing.)
    final more = _voiceOver(
      a,
      b,
      voice.$1,
      voice.$2,
      null,
      at(MixTrack.vocals),
    );
    final of = sung ?? song;
    for (var i = 0; more != null && i < math.min(of.length, more.length); i++) {
      of[i] += more[i];
    }
    add(MixTrack.song, song);
    add(MixTrack.vocals, sung);
    if (only == null || only == MixTrack.melody) {
      add(
        MixTrack.melody,
        tracks.play(MixTrack.melody, _melodyOver(a, b), a, sr),
      );
    }
    if (only == null || only == MixTrack.kicks) {
      final layer = _leveled(
        await _preview.layer(
          c.result!,
          c.a,
          hits,
          a,
          b,
          subSpans: plan.subSpans,
        ),
        plan,
        a,
      );
      if (layer != null) {
        for (var i = 0; i < layer.length; i++) {
          layer[i] *= live.gain;
        }
      }
      add(MixTrack.kicks, tracks.play(MixTrack.kicks, layer, a, sr));
    }
    if (only == null) {
      final top = StudioTop.of(studio);
      // (It is not saved as an MP3: as loud as it can be, like the edit.)
      const ceiling = .98;
      top == null
          ? limitTo(out, sr, ceiling: ceiling)
          : top.play(out, band, tracks.volumes, from: a, ceiling: ceiling);
    } else if (only == MixTrack.beat || only == MixTrack.sounds) {
      final t = Float32List(out.length);
      only == MixTrack.beat
          ? band.loops(studio, t, a)
          : band.clips(studio, t, a);
      add(only, tracks.play(only, t, a, sr));
      any = only == MixTrack.beat
          ? studio.loops.isNotEmpty
          : studio.clips.isNotEmpty;
    }
    if (!any) return null;
    final f0 = ((from - a) * sr).round(), n = ((to - from) * sr).round() + 1;
    return Float32List.sublistView(
      out,
      2 * f0,
      math.min(out.length, 2 * (f0 + n)),
    );
  }
}
