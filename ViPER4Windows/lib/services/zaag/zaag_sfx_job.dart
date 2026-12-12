// The sound FX step of a Zaagify job: reads each sound, tunes it, runs its
// effect (the echo on the beat), measures it, places all of them in the
// finished plan and fits each hit to its place (the tail faded out before
// the next drop, a pre-drop sound ending on the downbeat). renderZaag then
// only sums the hits (see zaag_sfx_mix.dart).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:viper4windows/services/voice_service.dart';
import 'package:viper4windows/services/zaag/zaag_analysis.dart';
import 'package:viper4windows/services/zaag/zaag_render.dart';
import 'package:viper4windows/services/zaag/zaag_service.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_fx.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_mix.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_model.dart';
import 'package:viper4windows/services/zaag/zaag_sfx_place.dart';

/// Decodes [path] to interleaved PCM (tests inject one).
typedef SfxDecode =
    Future<Float32List> Function(
      String path, {
      required int sr,
      required int channels,
      String? filter,
    });

/// Below this a hit playing over the kicks loses its low end (Hz).
const kSfxKickHighPassHz = 90.0;

/// What the sound FX step made: the hits to sum ([layer]), where they went
/// ([hits], in [layer]'s order, their gains 0 until the render has
/// reported) and notes for the result card.
class SfxRun {
  final SfxLayer layer;
  final List<SfxHit> hits;
  final List<String> notes;
  const SfxRun(this.layer, this.hits, this.notes);

  /// [hits] with the gains the render gave them (as they are without a
  /// report).
  List<SfxHit> get mixedHits {
    final g = layer.report?.gainDb;
    if (g == null || g.length != hits.length) return hits;
    return [
      for (var i = 0; i < hits.length; i++)
        SfxHit(
          sound: hits[i].sound,
          name: hits[i].name,
          kind: hits[i].kind,
          start: hits[i].start,
          anchor: hits[i].anchor,
          end: hits[i].end,
          drop: hits[i].drop,
          gainDb: g[i],
        ),
    ];
  }
}

class _Sound {
  final int index;
  final SfxJobSound job;
  final Float32List dry, wet;
  final VoiceFxSettings fx;
  final SfxSoundInfo info;
  _Sound(this.index, this.job, this.dry, this.wet, this.fx, this.info);
}

/// The sound FX of [job] for [plan] (made on [a], the analysis in output
/// time, with [o] and [take]) at [sr]: each sound decoded (its ffmpeg
/// reported to [onPid], so a cancel stops it), trimmed, tuned when asked,
/// through its effect, placed and fitted. A sound that can't be read or is
/// silent is skipped with a note; a cancel ([ZaagJobError]) is not caught.
/// Null when [job] has no sounds.
Future<SfxRun?> prepareSfx({
  required String ffmpeg,
  required SfxJob job,
  required ZaagPlan plan,
  required Analysis a,
  required ZaagOptions o,
  required int take,
  required int sr,
  PidReport? onPid,
  SfxDecode? decode,
}) async {
  if (job.isEmpty) return null;
  final dec =
      decode ??
      (String p, {required int sr, required int channels, String? filter}) =>
          decodeFile(
            ffmpeg,
            p,
            sr: sr,
            channels: channels,
            filter: filter,
            onPid: onPid,
          );
  final notes = <String>[];
  final sounds = <_Sound>[];
  for (var i = 0; i < job.sounds.length; i++) {
    final s = job.sounds[i];
    Float32List raw;
    try {
      raw = await dec(
        s.path,
        sr: sr,
        channels: 2,
        filter: sfxDecodeFilter(s.trimStart, s.trimEnd),
      );
    } on ZaagJobError {
      rethrow;
    } catch (_) {
      notes.add('Sound FX: "${s.name}" could not be read (skipped)');
      continue;
    }
    var dry = trimSfxSilence(raw, sr);
    if (dry == null) {
      notes.add('Sound FX: "${s.name}" is silent (skipped)');
      continue;
    }
    final cap = (kSfxMaxBodySec * sr).round();
    if (dry.length > 2 * cap) {
      dry = fitHit(dry, keepFrames: cap, fadeFrames: (0.05 * sr).round());
    }
    var fx = VoiceFxSettings()..load(s.fx);
    if (s.tuneToKey) {
      var p = sfxPitch(dry, sr);
      if (p == null) {
        notes.add('Sound FX: "${s.name}" not tuned (no clear pitch)');
      } else {
        // Tuned for the note it plays at: after its effect's pitch shift.
        if (fx.on && fx.pitch.abs() > 0.01) p = sfxShiftPitch(p, fx.pitch);
        final semis = sfxTuneSemitones(p, a.key, a.tuningCents + a.shiftCents);
        if (semis.abs() > 0.05) dry = resampleSemis(dry, semis);
      }
    }
    if (fx.on && s.syncEcho) fx = syncEchoToTempo(fx, a.beatSec);
    final wet = renderSfxFx(dry, fx, rate: sr);
    final info = measureSfx(
      dry,
      wet,
      sr,
      delayed: fx.on && (fx.pitch.abs() > 0.01 || fx.wobble > 0),
    );
    sounds.add(_Sound(i, s, dry, wet, fx, info));
  }

  final placements = placeSfx(plan, a, o, [
    for (final s in sounds)
      SfxPlaceSound(s.index, s.job.placement, s.job.amount, s.info),
  ], take: take);

  final cache = <String, Float32List>{};
  final layerHits = <SfxLayerHit>[];
  final hits = <SfxHit>[];
  for (final p in placements) {
    final s = sounds.firstWhere((x) => x.index == p.sound);
    var wet = s.wet;
    final tailAvail = p.end - p.bodyEnd;
    if (s.fx.on && !p.endMode && s.info.tailSec > tailAvail + 0.02) {
      final f = fitFxToTail(s.fx, tailAvail);
      if (!identical(f, s.fx)) {
        final key =
            '${s.index}:${(f.echoFb / 0.05).round()}:${(f.reverb / 0.05).round()}';
        wet = cache[key] ??= renderSfxFx(s.dry, f, rate: sr);
      }
    }
    final head = (p.headCut * sr).round();
    final endT = p.endMode ? p.end : p.end - 0.005;
    final keep = math.min(
      ((endT - p.start) * sr).round(),
      math.max(head, wet.length ~/ 2),
    );
    final double fadeSec;
    if (p.endMode) {
      fadeSec = 0.012;
    } else if (p.bodyCut) {
      fadeSec = (0.25 * (p.bodyEnd - p.start)).clamp(
        0.02,
        math.min(a.beatSec, 0.25),
      );
    } else {
      fadeSec = (0.35 * (p.end - p.bodyEnd)).clamp(
        0.02,
        math.min(a.beatSec, 0.5),
      );
    }
    final pcm = fitHit(
      wet,
      headFrames: head,
      fadeInFrames: (0.03 * sr).round(),
      keepFrames: keep,
      fadeFrames: math.max(1, (fadeSec * sr).round()),
    );
    if (pcm.isEmpty) continue;
    // Over the kicks its low end would blur theirs.
    if (p.kind == SfxSlotKind.onDrop || p.kind == SfxSlotKind.afterDrop) {
      sfxHighPass(pcm, sr, kSfxKickHighPassHz);
    }
    final bodyFrames = ((p.bodyEnd - p.start) * sr).round() - head;
    final body = Float32List.sublistView(
      pcm,
      0,
      2 * bodyFrames.clamp(1, pcm.length ~/ 2),
    );
    layerHits.add(
      SfxLayerHit(
        startFrame: (p.start * sr).round() + head,
        pcm: pcm,
        loudDb: sfxLoudDb(body, sr),
        trimDb: p.trimDb + s.job.levelDb,
        duckDepth: p.duckDepth,
        dipDb: p.dipDb,
      ),
    );
    hits.add(
      SfxHit(
        sound: p.sound,
        name: s.job.name,
        kind: p.kind,
        start: p.start + p.headCut,
        anchor: p.anchor,
        end: p.start + keep / sr,
        drop: p.drop,
      ),
    );
  }
  for (final s in sounds) {
    if (!hits.any((h) => h.sound == s.index)) {
      notes.add('Sound FX: "${s.job.name}" found no place that fits');
    }
  }
  if (hits.isNotEmpty) notes.insert(0, 'Sound FX: ${sfxHitSummary(hits)}');
  return SfxRun(SfxLayer(layerHits), hits, notes);
}
