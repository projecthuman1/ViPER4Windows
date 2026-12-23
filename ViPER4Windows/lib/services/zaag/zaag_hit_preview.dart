// Single kicks of an edit, made for the editor to play on their own: the
// kick of the hit's bank, tuned as the render tunes it (its note, the
// song's pitch shift and cents, the heard-tail correction), with the hit's
// filters, start, level and length. No full render: a click on a kick
// sounds at once, and "Hear the kicks alone" plays a part's kicks with the
// user's changes before a remake.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';
import 'zaag_kick_tune.dart';
import 'zaag_growl_bass.dart';
import 'zaag_kick_v3.dart';
import 'zaag_kick_voice.dart';
import 'zaag_latin_v2.dart';
import 'zaag_long_kick.dart';
import 'zaag_style_voice.dart';
import 'zaag_render.dart';
import 'zaag_service.dart';

/// Decodes a kick file (stereo at [zaagSampleRate]); tests give their own.
typedef KickDecoder = Future<Float32List> Function(ZaagKick k);

class ZaagHitPreview {
  ZaagHitPreview(ZaagService this.service, {KickDecoder? decode})
    : _decodeFn = decode,
      _only = const [];

  /// For an isolate, which has no service: [kicks] are the recorded kicks
  /// there are, [decode] gives their sound.
  ZaagHitPreview.apart(List<ZaagKick> kicks, KickDecoder decode)
    : service = null,
      _decodeFn = decode,
      _only = kicks;

  final ZaagService? service;
  final KickDecoder? _decodeFn;
  final List<ZaagKick> _only;

  static const sr = zaagSampleRate;

  /// The player's rate (see [ZaagPlayer.sr]).
  static const outRate = 48000;

  final _raw = <String, Float32List?>{}; // by kick name
  final _pcs = <String, int?>{};
  final _prepared = <String, Float32List>{};
  final _heard = <String, double>{};
  final _holds = HoldCache();

  Future<Float32List> _decode(ZaagKick k) =>
      _decodeFn?.call(k) ??
      decodeFile(service!.ffmpegPath, k.path, sr: sr, channels: 2);

  /// The kick of bank [bank] in [r] (null: not in the library any more).
  Future<(String, Float32List)?> _kick(ZaagResult r, int bank) async {
    final names = r.bankNames.isNotEmpty
        ? r.bankNames
        : r.kickName.split(' / ');
    if (names.isEmpty) return null;
    final name = names[bank % names.length];
    if (_raw.containsKey(name)) {
      final k = _raw[name];
      return k == null ? null : (name, k);
    }
    ZaagKick? kick;
    for (final k in service?.kicks ?? _only) {
      if (k.name == name) {
        kick = k;
        break;
      }
    }
    Float32List? raw;
    if (kick != null) {
      try {
        raw = trimKickHold(await _decode(kick), sr);
      } catch (_) {
        raw = null;
      }
    }
    _raw[name] = raw;
    if (raw != null) _pcs[name] = kick!.keyPc ?? detectKickKey(raw, sr);
    return raw == null ? null : (name, raw);
  }

  Float32List _prep(String name, Float32List raw, double semis) =>
      _prepared.putIfAbsent(
        '$name:${semis.toStringAsFixed(3)}',
        () => prepareKick(raw, semis),
      );

  /// The kick [h] plays, tuned (see the render's kickFor), [sub] with its
  /// sine sub, and held if it is a long one.
  Future<Float32List?> _tuned(
    ZaagResult r,
    Analysis a,
    KickHit h, {
    required bool sub,
  }) async {
    final sound = holdSound(
      r.options == null
          ? KickSource.recorded
          : ZaagOptions.fromJson(r.options!).kickSourceUsed,
      LongSound.named(r.options?['longSound']),
    );
    // A synthesized bank: made for the note, as in the render's kickFor.
    final names = r.bankNames.isNotEmpty
        ? r.bankNames
        : r.kickName.split(' / ');
    final synth = names.isEmpty
        ? null
        : SynthBank.named(names[h.bank % names.length]);
    if (synth != null) {
      final beat = h.kickBeat > 0 ? h.kickBeat : a.beatSec / r.kickRatio;
      final root = (a.key.root - r.songSemitones.round()) % 12;
      final note = (root + h.step + 12) % 12;
      final semis =
          kickSemis(
            kickPc: kSynthKickPc,
            notePc: note,
            pitchShift: r.songSemitones,
            h: h,
            homePc: root,
          ) +
          r.kickCents / 100;
      // (A growl of the second engine in its hit's shape, as the render
      // makes it: see growlShape.)
      final shape =
          synth.growl != null &&
              h.hold == null &&
              GrowlEngine.named(r.options?['growlEngine']) == GrowlEngine.v2
          ? growlShape(
              t: h.t,
              maxLen: h.maxLen,
              gate: h.gate,
              beat: beat,
              beats: a.beats,
              downbeat: a.downbeat,
              beatSec: a.beatSec,
            )
          : -1;
      // (The third engine's kick, as the render makes it: under the
      // Studio finish, the hit's own take.)
      final finish = KickFinish.named(r.options?['kickFinish']);
      final vowel = KickVowel.named(r.options?['kickVowel']);
      final take = finish == KickFinish.studio && shape < 0 ? kickTake(h.t) : 0;
      final v3 =
          synth.growl == null && _engineOf(r.options, synth.voice.name).third
          ? '${r.options?['kickEngine']}:${r.options?['kickSound']}:'
                '${r.options?['screech']}:${finish.name}:$take:${h.stepUp}:'
                '${vowel.name}${h.early ? ':e' : ''}'
          : null;
      var kick = _prepared.putIfAbsent(
        '${synth.name}:${semis.toStringAsFixed(3)}:'
        '${beat.toStringAsFixed(6)}:$shape:$v3',
        () => v3 != null
            ? strikeV3(
                synth.voice.name,
                hz: synth.hz(semis),
                beat: beat,
                sr: sr,
                bank: synth.local,
                sound: KickSound3.named(r.options?['kickSound']),
                screech: r.options?['screech'] == true,
                rev: _engineOf(r.options, synth.voice.name).rev,
                finish: finish,
                take: take,
                stepUp: shape < 0 ? h.stepUp : 0,
                vowel: vowel,
                early: h.early,
              )
            : shape < 0
            ? synth.strike(semis, beat, sr)
            : growlStrike(synth, semis, beat, sr, shape),
      );
      // (With its own bass, as long as the hit is heard, and then without
      // the sine sub: as in the render.)
      final bassed =
          shape >= 0 &&
          GrowlBass.named(r.options?['growlBass']) == GrowlBass.higher;
      if (bassed) {
        final frames = h.maxLen > 0 ? ((h.skip + h.maxLen) * sr).round() : 0;
        final dry = kick;
        kick = _prepared.putIfAbsent(
          '${synth.name}:${semis.toStringAsFixed(3)}:'
          '${beat.toStringAsFixed(6)}:$shape:bass:$frames',
          () => withGrowlBass(
            dry,
            sr,
            hz: synth.hz(semis),
            beat: beat,
            frames: frames,
          ),
        );
      } else if (sub) {
        kick = kickSubLayer(kick, sr);
      }
      if (h.hold == null) return kick;
      return (sub ? HoldCache() : _holds).of(
        kick,
        sr,
        h,
        holdHz(
          kickPc: kSynthKickPc,
          semis: semis,
          notePc: note + h.rise + h.shift + r.songSemitones,
          cents: r.kickCents,
        ),
        sound: sound,
        held: v3 == null
            ? null
            : (hz, frames, _) => holdV3(
                synth.voice.name,
                hz: hz,
                beat: beat,
                frames: frames,
                sr: sr,
                sound: KickSound3.named(r.options?['kickSound']),
                rev: _engineOf(r.options, synth.voice.name).rev,
                bank: synth.local,
              ),
      );
    }
    final longs = [
      for (final (i, n) in r.bankNames.indexed)
        if (ZaagKick(n, n, null).kind == KickKind.long) i,
    ];
    // (As in the render: a long kick is one of the recorded long ones.)
    final k = await _kick(
      r,
      h.hold != null && longs.isNotEmpty
          ? longs[h.bank % longs.length]
          : h.bank,
    );
    if (k == null) return null;
    final (name, raw) = k;
    final kickBeat = a.beatSec / r.kickRatio;
    final pcKey = 'heard:$name';
    if (!_pcs.containsKey(pcKey)) {
      _pcs[pcKey] = heardKickPc(raw, sr, kickBeat, _pcs[name]);
    }
    final pc = _pcs[pcKey];
    // The analysis is the shifted song's: its root less the song's shift
    // is the root the render tunes from.
    final root = (a.key.root - r.songSemitones.round()) % 12;
    final note = (root + h.step + 12) % 12;
    var semis =
        kickSemis(
          kickPc: pc,
          notePc: note,
          pitchShift: r.songSemitones,
          h: h,
          homePc: root,
        ) +
        r.kickCents / 100;
    final planned = semis;
    if (pc != null && pc + semis <= kRiffTailSemis) {
      final s0 = semis;
      semis = _heard.putIfAbsent(
        '$name:${s0.toStringAsFixed(3)}',
        () => heardSemisCheck(
          (s) => _prep(name, raw, s),
          sr,
          kickBeat,
          pc,
          s0,
        ).semis,
      );
    }
    var kick = _prep(name, raw, semis);
    // (As in the render: a long zaag kick keeps its ring.)
    if (pc != null && ZaagKick(name, name, null).kind != KickKind.long) {
      final plays =
          ((note + h.rise + h.shift + r.songSemitones.round()) % 12 + 12) % 12;
      kick = _prepared.putIfAbsent(
        '$name:${semis.toStringAsFixed(3)}:$plays:${a.key}',
        () => tidyKick(kick, sr, (i) => partialFits(a.key, plays, i)),
      );
    }
    if (sub) kick = kickSubLayer(kick, sr);
    if (h.hold == null) return kick;
    // (The sub layer is a new buffer every time: nothing to keep it for.)
    return (sub ? HoldCache() : _holds).of(
      kick,
      sr,
      h,
      holdHz(
        kickPc: pc,
        semis: planned,
        notePc: note + h.rise + h.shift + r.songSemitones,
        cents: r.kickCents,
      ),
      // (As in the render: the long kicks' sound the edit was made with.)
      sound: sound,
    );
  }

  /// [h] on its own (48 kHz stereo), ringing at most [maxSec] (a long kick
  /// as long as it plays).
  Future<Float32List?> hit(
    ZaagResult r,
    Analysis a,
    KickHit h, {
    bool sub = false,
    double maxSec = 1.2,
  }) async {
    // A long kick sounds for as long as it plays.
    final most = h.hold == null ? maxSec : math.max(maxSec, h.hold!.len);
    final kick = await _tuned(r, a, h, sub: sub);
    if (kick == null) return null;
    final len = math.min(h.maxLen > 0 ? h.maxLen : most, most);
    final out = Float32List(2 * ((len + 0.02) * sr).ceil());
    placeHit(out, 0, kick, h, len, sr);
    _normalize(out, 0.8);
    return resample(out, sr, outRate);
  }

  /// The kicks [hits] from [from] to [to] seconds on their own (48 kHz
  /// stereo), each as the plan plays it; [subSpans]: where they get the
  /// sine sub (see [ZaagPlan.subSpans]).
  Future<Float32List?> kicks(
    ZaagResult r,
    Analysis a,
    List<KickHit> hits,
    double from,
    double to, {
    List<Section> subSpans = const [],
  }) async {
    final inside = [
      for (final h in hits)
        if (h.t >= from - 1e-6 && h.t < to) h,
    ];
    if (inside.isEmpty || to <= from) return null;
    final sides = rollSides(inside);
    final out = Float32List(2 * ((to - from + 0.5) * sr).ceil());
    var any = false;
    for (final (i, h) in inside.indexed) {
      final kick = await _tuned(
        r,
        a,
        h,
        sub: subSpans.any((s) => h.t >= s.start && h.t < s.end),
      );
      if (kick == null) continue;
      final len = math.min(
        h.maxLen > 0 ? h.maxLen : 1.0,
        math.max(4.0, h.hold?.len ?? 0),
      );
      placeHit(
        out,
        ((h.t - from) * sr).round(),
        kick,
        h,
        len,
        sr,
        side: sides[i],
      );
      any = true;
    }
    if (!any) return null;
    _normalize(out, 0.8);
    return resample(out, sr, outRate);
  }

  /// The kicks of [hits] that sound in [from, to) seconds (also those that
  /// started before and still ring), each at its own level, at the
  /// player's rate: the kick layer of the editor's live mix. Null when a
  /// kick's sound can't be made (its file is gone).
  Future<Float32List?> layer(
    ZaagResult r,
    Analysis a,
    List<KickHit> hits,
    double from,
    double to, {
    List<Section> subSpans = const [],
  }) async {
    if (to <= from) return Float32List(0);
    final out = Float32List(2 * ((to - from) * sr).ceil());
    final sides = rollSides(hits);
    for (final (i, h) in hits.indexed) {
      if (h.t >= to) continue;
      final len = math.min(
        h.maxLen > 0 ? h.maxLen : 1.0,
        math.max(4.0, h.hold?.len ?? 0),
      );
      if (h.t + len <= from) continue;
      final kick = await _tuned(
        r,
        a,
        h,
        sub: subSpans.any((s) => h.t >= s.start && h.t < s.end),
      );
      if (kick == null) return null;
      placeHit(
        out,
        ((h.t - from) * sr).round(),
        kick,
        h,
        len,
        sr,
        side: sides[i],
      );
    }
    return resample(out, sr, outRate);
  }

  static void _normalize(Float32List x, double peak) {
    var m = 0.0;
    for (final v in x) {
      if (v.abs() > m) m = v.abs();
    }
    if (m <= peak || m == 0) return;
    final g = peak / m;
    for (var i = 0; i < x.length; i++) {
      x[i] *= g;
    }
  }
}

/// Adds hit [h] of [kick] (stereo) into [out] (stereo) at frame [s0],
/// ringing [len] seconds: its start into the kick, level, high- and
/// low-pass and fades, as the render plays a hit (without its fit to the
/// song's notes, which needs the song). [side]: the one it leans to (see
/// [rollSides]).
void placeHit(
  Float32List out,
  int s0,
  Float32List kick,
  KickHit h,
  double len,
  int sr, {
  int side = 0,
}) {
  final frames = out.length ~/ 2;
  final quiet = side == 0 ? -1 : (side < 0 ? 1 : 0);
  final lean = quiet < 0 ? null : QuietSide(sr);
  final fade = math.max(1, (h.gateFade * sr).round());
  final skip = math.min((h.skip * sr).round(), kick.length ~/ 2);
  final kFrames = kick.length ~/ 2 - skip;
  final n = math.min(kFrames, (len * sr).round());
  final fadeIn = skip > 0 ? (0.003 * sr).round() : 0;
  final hpOn = h.hp > 0;
  final rc = hpOn ? 1 / (2 * math.pi * math.min(h.hp, 0.45 * sr)) : 0.0;
  final ha = hpOn ? rc / (rc + 1 / sr) : 0.0;
  final kx = [0.0, 0.0, 0.0, 0.0], ky = [0.0, 0.0, 0.0, 0.0];
  final lpOn = h.lp > 0 && h.lp < 0.45 * sr;
  final la = lpOn ? 1 - math.exp(-2 * math.pi * h.lp / sr) : 0.0;
  final ly = [0.0, 0.0, 0.0, 0.0];
  for (var i = 0; i < n; i++) {
    final at = s0 + i;
    if (at >= frames) break;
    var g = h.gain;
    if (i > n - fade) g *= (n - i) / fade;
    if (i < fadeIn) g *= i / fadeIn;
    for (var c = 0; c < 2; c++) {
      var v = kick[2 * (i + skip) + c].toDouble();
      if (hpOn) {
        for (var st = 0; st < 2; st++) {
          final j = st * 2 + c;
          final y = ha * (ky[j] + v - kx[j]);
          kx[j] = v;
          ky[j] = y;
          v = y;
        }
      }
      if (lpOn) {
        ly[c] += la * (v - ly[c]);
        ly[2 + c] += la * (ly[c] - ly[2 + c]);
        v = ly[2 + c];
      }
      if (c == quiet) v = lean!.run(v);
      if (at >= 0) out[2 * at + c] += v * g;
    }
  }
}

/// [x] (stereo at [from] Hz) at [to] Hz, by straight lines between the
/// samples (for listening only).
Float32List resample(Float32List x, int from, int to) {
  if (from == to) return x;
  final frames = x.length ~/ 2;
  final n = (frames * to / from).floor();
  final out = Float32List(2 * n);
  final step = from / to;
  for (var i = 0; i < n; i++) {
    final p = i * step;
    final j = p.floor();
    final f = p - j;
    final j1 = math.min(j + 1, frames - 1);
    for (var c = 0; c < 2; c++) {
      out[2 * i + c] = x[2 * j + c] * (1 - f) + x[2 * j1 + c] * f;
    }
  }
  return out;
}

/// The engine that makes the kick of [style] in an edit saved with
/// [options] (one saved before there was a choice: the main one).
KickEngine _engineOf(Map? options, String style) =>
    (options?['kickEngine'] == null
            ? kMainKickEngine
            : KickEngine.named(options?['kickEngine']))
        .forStyle(style, KickSound3.named(options?['kickSound']));
