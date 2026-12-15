// Cleanify Studio's kick replacement for hard dance: the AI kick's attack
// (often soft and smeared) replaced or reinforced by a clean kick from the
// app's kick library, tuned to the song with Zaagify's kick tuning and put
// on every hit to the sample.
//
// 1. The hits: the kicks found on the drums and bass stems, each refined to
//    the sample by cross-correlating its low end (under 300 Hz) with the
//    average hit (twice, the average rebuilt from the refined hits).
// 2. The original kick: that average (all hits stacked: what is not the
//    kick averages away). Its tail's note ([heardTailHz]) is what the new
//    kick is tuned to ([kickTuning], [heardSemisCheck], [prepareKick]).
// 3. The new kick: of the library's kicks (the family of the tempo first),
//    the one whose attack (its first 40 ms, in 8 octave bands, over its
//    low end) and body (0-250 ms envelope) are nearest the original's, its
//    punch raised by what the song lacks (an attack short of the wanted
//    one counts fully, past it a third), tuned; never louder over the
//    attack than the hit plus the boost, its tail no louder than the share
//    of the original's it stands in for.
// 4. Each hit: the new kick lined up by cross-correlation with the hit
//    itself (and its polarity), at the hit's own level; over the attack
//    window the drums and bass are ducked by the replacement's depth and
//    the new kick takes over, then a raised-cosine cross-fade gives the
//    original's tail back (its pitch follows the song's chords, its feel
//    stays). A weak original tail is blended with the new kick's.
// 5. Checked: hits that don't look like the kick (fills, breaks) are left
//    alone; the replacement's own lag against the hit is measured.

import 'dart:math' as math;
import 'dart:typed_data';

import '../zaag/zaag_kick_tune.dart'
    show heardSemisCheck, heardTailHz, kickTailSpread;
import '../zaag/zaag_render.dart' show kickTuning, prepareKick, detectKickKey;
import 'clean_dsp.dart';

/// A kick from the library: its name (for the log), note (pitch class,
/// null: unknown) and audio (interleaved stereo at the song's rate).
class LibraryKick {
  final String name;
  final int? keyPc;
  final Float32List audio;
  const LibraryKick(this.name, this.keyPc, this.audio);
}

/// What [replaceKicks] did.
class KickReplaceResult {
  /// Hits replaced, of [hits].
  final int replaced, hits;
  final String kickName;
  final double semis;

  /// The depth used (less than asked for a kick that fits poorly).
  final double depth;

  /// The aligned onsets (sample frames) of the replaced hits.
  final List<int> onsets;
  const KickReplaceResult(
    this.replaced,
    this.hits,
    this.kickName,
    this.semis,
    this.onsets, [
    this.depth = 0,
  ]);
  static const none = KickReplaceResult(0, 0, '', 0, []);
}

Float32List _lowMono(Float32List stereo, int sr, double hz) => filterMono(
  monoOf(stereo),
  [Biquad.lowpass(hz, sr), Biquad.lowpass(hz, sr)],
);

/// The lag (in -[maxLag]..[maxLag]) at which [sig] from [at] best matches
/// [tmpl] (normalised cross-correlation), and that correlation.
({int lag, double corr}) bestLag(
  Float32List sig,
  int at,
  Float32List tmpl,
  int maxLag,
) {
  var best = 0, bestC = -2.0;
  var tt = 0.0;
  for (final v in tmpl) {
    tt += v * v;
  }
  for (var lag = -maxLag; lag <= maxLag; lag++) {
    var xy = 0.0, xx = 0.0;
    for (var i = 0; i < tmpl.length; i++) {
      final j = at + lag + i;
      if (j < 0 || j >= sig.length) continue;
      xy += sig[j] * tmpl[i];
      xx += sig[j] * sig[j];
    }
    final c = xx > 0 && tt > 0 ? xy / math.sqrt(xx * tt) : -1.0;
    if (c > bestC) {
      bestC = c;
      best = lag;
    }
  }
  return (lag: best, corr: bestC);
}

/// The average of [x] (interleaved stereo) over [len] frames from each of
/// [onsets] less [pre].
Float32List _stack(Float32List x, List<int> onsets, int pre, int len) {
  final n = x.length ~/ 2;
  final out = Float32List(2 * len);
  var cnt = 0;
  for (final o in onsets) {
    final s = o - pre;
    if (s < 0 || s + len > n) continue;
    for (var i = 0; i < 2 * len; i++) {
      out[i] += x[2 * s + i];
    }
    cnt++;
  }
  if (cnt > 0) {
    for (var i = 0; i < out.length; i++) {
      out[i] /= cnt;
    }
  }
  return out;
}

/// Octave-band shape (dB, relative to their sum) of [st]'s first [len]
/// frames: 40 Hz to 10 kHz.
List<double> _bands(Float32List st, int sr, int len) {
  final mono = monoOf(
    Float32List.sublistView(st, 0, math.min(st.length, 2 * len)),
  );
  final out = <double>[];
  var tot = 0.0;
  final es = <double>[];
  for (var f = 40.0; f < 10000; f *= 2) {
    final y = filterMono(mono, [
      Biquad.highpass(f, sr),
      Biquad.lowpass(f * 2, sr),
    ]);
    var e = 0.0;
    for (final v in y) {
      e += v * v;
    }
    es.add(e);
    tot += e;
  }
  for (final e in es) {
    out.add(dbOf(e / (tot + 1e-20)));
  }
  return out;
}

/// The low end's (under 300 Hz) 10 ms RMS over 0-250 ms, dB from its
/// most.
List<double> _body(Float32List st, int sr) {
  final lp = _lowMono(st, sr, 300);
  final blk = (0.01 * sr).round();
  final out = <double>[];
  for (
    var o = 0;
    o + blk <= math.min(lp.length, (0.25 * sr).round());
    o += blk
  ) {
    var s = 0.0;
    for (var i = o; i < o + blk; i++) {
      s += lp[i] * lp[i];
    }
    out.add(dbOf(s / blk));
  }
  if (out.isEmpty) return out;
  final mx = out.reduce(math.max);
  return [for (final v in out) math.max(v - mx, -40)];
}

double _dist(List<double> a, List<double> b) {
  final n = math.min(a.length, b.length);
  if (n == 0) return 100;
  var s = 0.0;
  for (var i = 0; i < n; i++) {
    s += (a[i] - b[i]) * (a[i] - b[i]);
  }
  return math.sqrt(s / n);
}

/// The library family that suits [bpm] (scored first): uptempo and zaag
/// kicks over 180 BPM, hardcore 160-180, hardstyle under.
bool kickFamily(String name, double bpm) {
  final n = name.toLowerCase();
  if (bpm >= 180) return n.startsWith('kick ') || n.startsWith('tekk');
  if (bpm >= 160) return n.startsWith('oldschool') || n.startsWith('kick ');
  return n.startsWith('hardstyle') || n.startsWith('slow');
}

/// The midi note of [hz].
double _midi(double hz) => 69 + 12 * math.log(hz / 440) / math.ln2;

/// Replaces the kick's attack in [drums] and [bass] (interleaved stereo at
/// [sr], changed in place) at [onsets] (from findKicks on the two) with
/// the best-fitting kick of [library]. [depth] (0..1): how much of the
/// original's attack goes ([0.5]: half of it, the new kick on top: a
/// reinforcement; 0.9: a replacement). [boostDb]: the new attack's level
/// over the original's. [bpm]: the song's tempo. [raiseTokDb]: how much
/// more punch (450 Hz-1.8 kHz) the new attack should have than the
/// original's.
KickReplaceResult replaceKicks(
  Float32List drums,
  Float32List bass,
  int sr,
  List<int> onsets,
  double bpm,
  List<LibraryKick> library, {
  double depth = 0.8,
  double boostDb = 1.5,
  double raiseTokDb = 0,
  int? Function()? songRoot,
  void Function(String)? log,
}) {
  final n = drums.length ~/ 2;
  if (onsets.length < 8 || library.isEmpty || bpm <= 0) {
    return KickReplaceResult.none;
  }
  final both = Float32List(drums.length);
  for (var i = 0; i < both.length; i++) {
    both[i] = drums[i] + bass[i];
  }
  final lp = _lowMono(both, sr, 300);
  final ms = sr / 1000;
  final good = allKickHits(lp, sr, onsets, bpm);
  if (good.length < 8) return KickReplaceResult.none;
  // 2. The original kick: the average hit, from [lead] before the onsets.
  final beat = 60 / bpm;
  final kLen = (math.min(0.45, 0.95 * beat) * sr).round();
  final lead = (30 * ms).round();
  final origPre = _stack(both, good, lead, kLen + lead);
  final orig = Float32List.sublistView(origPre, 2 * lead);
  // Its tail's note: read on each hit (a hard-dance kick's tail follows
  // the chords); the most common one, else the song's key.
  final pcCount = List<int>.filled(12, 0);
  var read = 0;
  for (final o in good) {
    if (o + kLen > n) continue;
    final hz = heardTailHz(
      Float32List.sublistView(both, 2 * o, 2 * (o + kLen)),
      sr,
      beat,
    );
    if (hz == null) continue;
    pcCount[(_midi(hz).round() % 12 + 12) % 12]++;
    read++;
  }
  int? songPc;
  if (read >= math.max(4, 0.3 * good.length)) {
    var bi = 0;
    for (var i = 1; i < 12; i++) {
      if (pcCount[i] > pcCount[bi]) bi = i;
    }
    songPc = bi;
  } else {
    songPc = songRoot?.call();
  }
  // The tail is kept when it rings as a note on most hits.
  final tailClear = read >= 0.5 * good.length;
  final attack = (math.min(40.0, 0.15 * beat * 1000) * ms).round();
  final origBands = _bands(orig, sr, attack);
  final origBody = _body(orig, sr);
  // 3. The new kick.
  LibraryKick? best;
  var bestScore = double.infinity;
  Float32List? bestPrep;
  var bestSemis = 0.0;
  final fam = [
    for (final k in library)
      if (kickFamily(k.name, bpm)) k,
  ];
  final pool = fam.isEmpty ? library : fam;
  // The attack it should have: the original's, its punch octaves (640 Hz
  // and 1.3 kHz, over its 40-80 Hz low end) raised by [raiseTokDb] (what
  // the song's kick lacks against mixes of its kind, see
  // clean_kickshape.dart): a dull AI kick is not matched with the dullest
  // kick of the library, but with one that has what it lacks.
  final origRel = _overLows(origBands);
  final want = [...origRel];
  want[4] += raiseTokDb;
  want[5] += raiseTokDb;
  final origTok = kickTok(origBands);
  final raised = raiseTokDb;
  for (final k in pool) {
    final pc = k.keyPc ?? detectKickKey(k.audio, sr);
    var semis = 0.0;
    if (songPc != null && pc != null) {
      semis = kickTuning(pc, songPc);
      semis = heardSemisCheck(
        (s) => prepareKick(k.audio, s),
        sr,
        beat,
        pc,
        semis,
      ).semis;
    }
    final prep = prepareKick(k.audio, semis);
    if (prep.length < 2 * attack) continue;
    // Its attack (over its low end) against the wanted one, octave by
    // octave from 160 Hz (short of it counts fully, past it a third), and
    // its body against the original's.
    final kb = _bands(prep, sr, attack);
    final rel = _overLows(kb);
    var d2 = 0.0;
    for (var i = 2; i < rel.length; i++) {
      final d = rel[i] - want[i];
      d2 += d < 0 ? d * d : d * d / 9;
    }
    var score =
        math.sqrt(d2 / (rel.length - 2)) +
        0.5 * _dist(_body(prep, sr), origBody);
    if (kickTailSpread(prep, sr, beat) > 40) score += 1.5;
    if (score < bestScore) {
      bestScore = score;
      best = k;
      bestPrep = prep;
      bestSemis = semis;
    }
  }
  if (best == null || bestPrep == null) return KickReplaceResult.none;
  final kick = bestPrep;
  final kLow = _lowMono(kick, sr, 300);
  final tailBlend = tailClear ? 0.0 : 0.35;
  // 4. Where the new kick starts against the onsets: both where their
  // low end (under 150 Hz, 0.5 ms envelopes) first rises a quarter of the
  // way from what rings before it (the last hit's tail) to its peak (an AI
  // kick can swell over 15-20 ms: its start is where it begins); then
  // the phase matched by cross-correlating the low ends (within 1 ms).
  // The low end's (under 150 Hz) RMS over 8 ms, every 0.5 ms, of [m]
  // from [from] for [count] steps.
  final step = math.max(1, (0.5 * ms).round());
  final half = (4 * ms).round();
  List<double> envOf(Float32List m, int from, int count) => [
    for (var s = 0; s < count; s++)
      () {
        final c = from + s * step;
        var e = 0.0;
        for (var i = c - half; i < c + half; i++) {
          if (i >= 0 && i < m.length) e += m[i] * m[i];
        }
        return math.sqrt(e / (2 * half));
      }(),
  ];
  // Where an envelope first rises a quarter of the way from its least
  // before its peak (the last hit's tail at its lowest) to the peak.
  int start(List<double> env) {
    if (env.isEmpty) return 0;
    final pk = env.reduce(math.max);
    final pi = env.indexOf(pk);
    var floor = pk, fi = 0;
    for (var i = 0; i < pi; i++) {
      if (env[i] < floor) {
        floor = env[i];
        fi = i;
      }
    }
    for (var i = fi; i <= pi; i++) {
      if (env[i] >= floor + 0.25 * (pk - floor)) return i * step;
    }
    return 0;
  }

  final low150 = filterMono(monoOf(both), [
    Biquad.lowpass(150, sr),
    Biquad.lowpass(150, sr),
  ]);
  final steps = ((lead + 25 * ms) / step).floor();
  final avgEnv = List<double>.filled(steps, 0);
  for (final o in good) {
    final e = envOf(low150, o - lead, steps);
    for (var s = 0; s < steps; s++) {
      avgEnv[s] += e[s];
    }
  }
  final origStart = start(avgEnv) - lead;
  // The new kick takes over until 25 ms past the original's peak (a
  // swelling AI kick peaks 20-40 ms in: its whole swell is replaced).
  var pkI = 0;
  for (var s = 1; s < avgEnv.length; s++) {
    if (avgEnv[s] > avgEnv[pkI]) pkI = s;
  }
  final origPeak = pkI * step - lead;
  final window = (origPeak - origStart + 25 * ms).round().clamp(
    (30 * ms).round(),
    (0.4 * beat * sr).round(),
  );
  // The library kick is clean (its leading silence trimmed): it starts
  // where it first reaches a tenth of its peak.
  var kickStart = 0;
  {
    var pk = 0.0;
    for (var i = 0; i < math.min(kick.length, 2 * (30 * ms).round()); i++) {
      pk = math.max(pk, kick[i].abs());
    }
    while (2 * kickStart + 1 < kick.length &&
        math.max(kick[2 * kickStart].abs(), kick[2 * kickStart + 1].abs()) <
            0.1 * pk) {
      kickStart++;
    }
  }
  final shift = origStart - kickStart;
  // Polarity: the new kick's low end against the average hit's.
  final cLen = math.min(kLow.length, (60 * ms).round());
  final kT = Float32List.sublistView(kLow, 0, cLen);
  final origLow = _lowMono(origPre, sr, 300);
  var pol = 1.0, polC = 0.0;
  {
    final p = bestLag(origLow, lead + shift, kT, (1 * ms).round());
    final m = bestLag(
      origLow,
      lead + shift,
      Float32List.fromList([for (final v in kT) -v]),
      (1 * ms).round(),
    );
    pol = m.corr > p.corr ? -1.0 : 1.0;
    polC = math.max(p.corr, m.corr);
  }
  log?.call(
    'kick ${best.name} ${bestSemis.toStringAsFixed(2)} st to pc '
    '${songPc ?? '-'} (tails read on $read of ${good.length}), '
    'score ${bestScore.toStringAsFixed(2)} (attack punch '
    '${origTok.toStringAsFixed(1)} dB, wanted +${raised.toStringAsFixed(1)}), '
    'starts '
    '${(shift / ms).toStringAsFixed(2)} ms from the onsets, polarity '
    '${pol > 0 ? '+' : '-'} (corr ${polC.toStringAsFixed(2)}), window '
    '${(window / ms).toStringAsFixed(0)} ms',
  );
  // A library kick whose low end does not line up with the original's
  // either way round (correlation under 0.2) would flam against what
  // stays of it: the original is kept (the kick shape fixes its attack).
  if (polC < 0.2) {
    log?.call('kick left: the library kick does not line up with it');
    return KickReplaceResult.none;
  }
  double lowEnergy(Float32List m, int from, int len) {
    var s = 0.0;
    for (var i = from; i < from + len && i < m.length; i++) {
      if (i >= 0) s += m[i] * m[i];
    }
    return s;
  }

  final kE = lowEnergy(kLow, 0, window);
  // Hard dance takes no brighter click than the original's plus 6 dB: the
  // new kick's highs are capped there.
  Float32List clickHi(Float32List s) => filterMono(
    monoOf(Float32List.sublistView(s, 0, math.min(s.length, 2 * window))),
    [Biquad.highpass(2500, sr), Biquad.highpass(2500, sr)],
  );
  double e(Float32List v) => v.fold(0.0, (a, b) => a + b * b);
  final hiOver =
      dbOf(e(clickHi(kick)) / (kE + 1e-20)) -
      dbOf(
        e(clickHi(orig)) /
            (lowEnergy(origLow, lead + origStart, window) + 1e-20),
      );
  final hiCut = math.max(0.0, hiOver - 6);
  var k2 = kick;
  if (hiCut > 0.5) {
    final hi = filterStereo(kick, [
      Biquad.highpass(2500, sr),
      Biquad.highpass(2500, sr),
    ]);
    final a = fromDb(-hiCut) - 1;
    k2 = Float32List(kick.length);
    for (var i = 0; i < kick.length; i++) {
      k2[i] = kick[i] + a * hi[i];
    }
  }
  final bothMono = monoOf(both);
  final kAll = lowEnergy(monoOf(k2), 0, window);
  final fade = (20 * ms).round();
  final kFrames = k2.length ~/ 2;
  final done = <int>[];
  final boost = fromDb(boostDb);
  final pt = Float32List.fromList([for (final v in kT) pol * v]);
  // A library kick that fits the original poorly (its attack and body
  // far off, or its low end out of step with it) only reinforces it.
  final use = bestScore > 12 || polC < 0.35 ? math.min(depth, 0.5) : depth;
  final keep0 = 1 - use;
  for (var q = 0; q < good.length; q++) {
    // Lined up with this hit itself (the phase, within 1 ms).
    final base = good[q] + shift;
    final al = bestLag(lp, base, pt, (1 * ms).round());
    final o = base + (al.corr > 0.5 ? al.lag : 0);
    final hitE = lowEnergy(lp, o, window);
    if (hitE <= 0 || kE <= 0) continue;
    // The sum (what is left of the hit plus the new kick) at the hit's
    // level plus the boost.
    // Matched on the low end; but over its attack window, all bands
    // together, never more than the hit's own level plus the boost (a
    // punchy kick put on a dull one, matched by its low end, would
    // outgrow the mix by its mids).
    var gl =
        math.max(0.2, boost - keep0 * math.max(0.0, al.corr)) *
        math.sqrt(hitE / kE);
    final hitAll = lowEnergy(bothMono, o, window);
    if (hitAll > 0 && kAll > 0) {
      gl = math.min(gl, boost * math.sqrt(hitAll / kAll));
    }
    final g = pol * gl;
    final next = q + 1 < good.length ? good[q + 1] + shift : n;
    final end = math.min(next - (2 * ms).round(), o + kFrames);
    final ramp = math.max(1, (1.5 * ms).round());
    // Past the window the new kick's tail stands in for the share of the
    // original's it takes out, no louder (a library kick's tail can be
    // far stronger than its head: matched on the head, it would boom).
    var gt = g;
    if (end - o > window) {
      final oT = lowEnergy(lp, o + window, end - o - window);
      final kT2 = lowEnergy(kLow, window, end - o - window);
      if (kT2 > 0) gt = pol * math.min(gl, use * math.sqrt(oT / kT2));
    }
    for (var i = math.max(0, o - ramp); i < end && i < n; i++) {
      final t = i - o;
      if (t < 0) {
        // The duck ramps in over 1.5 ms before the new kick (the last
        // hit's tail is still ringing: no step).
        final keep = 1 - use * (t + ramp) / ramp;
        for (var ch = 0; ch < 2; ch++) {
          drums[2 * i + ch] *= keep;
          bass[2 * i + ch] *= keep;
        }
        continue;
      }
      // w: 1 over the window, then a raised-cosine fade to the tail blend.
      double w;
      if (t < window) {
        w = 1;
      } else if (t < window + fade) {
        final u = (t - window) / fade;
        w = tailBlend + (1 - tailBlend) * 0.5 * (1 + math.cos(math.pi * u));
      } else {
        w = tailBlend;
      }
      // The last 2 ms before the next hit fade the new kick out.
      final left = end - i;
      final out = left < 2 * ms ? left / (2 * ms) : 1.0;
      final keep = 1 - use * w * out;
      for (var ch = 0; ch < 2; ch++) {
        final j = 2 * i + ch;
        final gg = t < window
            ? g
            : t < window + fade
            ? gt +
                  (g - gt) * 0.5 * (1 + math.cos(math.pi * (t - window) / fade))
            : gt;
        drums[j] = drums[j] * keep + gg * w * out * k2[2 * t + ch];
        bass[j] *= keep;
      }
    }
    done.add(o);
  }
  return KickReplaceResult(
    done.length,
    good.length,
    best.name,
    bestSemis,
    done,
    use,
  );
}

/// A WAV file's audio (PCM 16/24/32-bit or float, mono or stereo) as
/// interleaved stereo float, or null when it is another format or not at
/// [sr] (the caller decodes those with ffmpeg).
Float32List? readWavStereo(Uint8List bytes, int sr) {
  if (bytes.length < 44) return null;
  final d = ByteData.sublistView(bytes);
  String tag(int o) => String.fromCharCodes(bytes.sublist(o, o + 4));
  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return null;
  var o = 12;
  int? fmt, ch, rate, bits;
  while (o + 8 <= bytes.length) {
    final id = tag(o);
    final size = d.getUint32(o + 4, Endian.little);
    final body = o + 8;
    if (id == 'fmt ' && body + 16 <= bytes.length) {
      fmt = d.getUint16(body, Endian.little);
      ch = d.getUint16(body + 2, Endian.little);
      rate = d.getUint32(body + 4, Endian.little);
      bits = d.getUint16(body + 14, Endian.little);
      if (fmt == 0xFFFE && body + 26 <= bytes.length) {
        fmt = d.getUint16(body + 24, Endian.little);
      }
    } else if (id == 'data') {
      if (fmt == null || ch == null || rate != sr || bits == null) return null;
      if (ch < 1 || ch > 2) return null;
      final bps = bits ~/ 8;
      final end = math.min(bytes.length, body + size);
      final frames = (end - body) ~/ (bps * ch);
      final out = Float32List(2 * frames);
      for (var i = 0; i < frames; i++) {
        for (var c = 0; c < 2; c++) {
          final p = body + (i * ch + (ch == 2 ? c : 0)) * bps;
          double v;
          if (fmt == 1 && bits == 16) {
            v = d.getInt16(p, Endian.little) / 32768;
          } else if (fmt == 1 && bits == 24) {
            final u = bytes[p] | bytes[p + 1] << 8 | bytes[p + 2] << 16;
            v = (u >= 0x800000 ? u - 0x1000000 : u) / 8388608;
          } else if (fmt == 1 && bits == 32) {
            v = d.getInt32(p, Endian.little) / 2147483648;
          } else if (fmt == 3 && bits == 32) {
            v = d.getFloat32(p, Endian.little);
          } else {
            return null;
          }
          out[2 * i + c] = v;
        }
      }
      return out;
    }
    o = body + size + (size & 1);
  }
  return null;
}

/// The hits of [tmpl] (a low end that starts [pre] frames before its
/// onset) along [lp]: normalised cross-correlation at an eighth of the
/// rate, peaks of 0.6 or more, at least 0.6 [beat]s (s) apart, where [lp]
/// rises (twice the energy of what precedes) and is not 30 dB under the
/// template's level; each placed to the sample
/// (within 2 ms). Returns the onsets (frames).
List<int> scanHits(
  Float32List lp,
  Float32List tmpl,
  int pre,
  int sr,
  double beat,
) {
  const dec = 8;
  final nd = lp.length ~/ dec;
  final x = Float32List(nd);
  for (var i = 0; i < nd; i++) {
    var s = 0.0;
    for (var j = 0; j < dec; j++) {
      s += lp[i * dec + j];
    }
    x[i] = s / dec;
  }
  final td = tmpl.length ~/ dec;
  final t = Float32List(td);
  for (var i = 0; i < td; i++) {
    var s = 0.0;
    for (var j = 0; j < dec; j++) {
      s += tmpl[i * dec + j];
    }
    t[i] = s / dec;
  }
  var tt = 0.0;
  for (final v in t) {
    tt += v * v;
  }
  if (tt <= 0 || nd <= td) return const [];
  // The template's level per sample (the hits are about as loud).
  final level = tt / td;
  final corr = Float32List(nd - td);
  var xx = 0.0;
  for (var i = 0; i < td; i++) {
    xx += x[i] * x[i];
  }
  for (var s0 = 0; s0 < nd - td; s0++) {
    if (s0 > 0) {
      xx += x[s0 + td - 1] * x[s0 + td - 1] - x[s0 - 1] * x[s0 - 1];
    }
    if (xx / td < level * 1e-3 || xx <= 0) continue;
    // A hit rises: the window holds at least twice what came before it.
    var before = 0.0;
    for (var i = math.max(0, s0 - td); i < s0; i++) {
      before += x[i] * x[i];
    }
    if (xx < 2 * before) continue;
    var xy = 0.0;
    for (var i = 0; i < td; i++) {
      xy += x[s0 + i] * t[i];
    }
    corr[s0] = xy / math.sqrt(xx * tt);
  }
  final gap = (0.6 * beat * sr / dec).round();
  final out = <int>[];
  var s0 = 0;
  while (s0 < corr.length) {
    if (corr[s0] < 0.6) {
      s0++;
      continue;
    }
    // The best within the next gap.
    var best = s0;
    for (var j = s0; j < math.min(corr.length, s0 + gap); j++) {
      if (corr[j] > corr[best]) best = j;
    }
    // A better one may follow within a gap of [best]: move on to it.
    var next = best;
    for (var j = best + 1; j < math.min(corr.length, best + gap); j++) {
      if (corr[j] > corr[next]) next = j;
    }
    if (next != best) {
      s0 = next;
      continue;
    }
    final at = best * dec + pre;
    final r = bestLag(lp, at - pre, tmpl, 2 * dec);
    out.add(at + r.lag);
    s0 = best + gap;
  }
  return out;
}

/// The low end (under 300 Hz, mono) that [allKickHits] reads: of the
/// drums and bass stems added ([both], interleaved stereo at [sr]).
Float32List kickLowMono(Float32List both, int sr) => _lowMono(both, sr, 300);

/// Every hit of the kick found at [onsets] (from findKicks, at [bpm]) on
/// [lp] ([kickLowMono]), also those the onset finder missed (an AI kick
/// that swells instead of hitting rises too slowly for it): the onsets
/// refined twice against their average low end, then that average
/// matched along the whole song ([scanHits]). Empty when there is no kick
/// to follow.
List<int> allKickHits(Float32List lp, int sr, List<int> onsets, double bpm) {
  final n = lp.length;
  if (onsets.length < 8 || bpm <= 0) return const [];
  final ms = sr / 1000;
  final pre = (5 * ms).round();
  final tLen = (35 * ms).round();
  // 1. Refine the onsets (twice).
  var hits = [...onsets];
  for (var pass = 0; pass < 2; pass++) {
    final t = Float32List(tLen);
    var c = 0;
    for (final o in hits) {
      if (o - pre < 0 || o - pre + tLen > n) continue;
      for (var i = 0; i < tLen; i++) {
        t[i] += lp[o - pre + i];
      }
      c++;
    }
    if (c == 0) return const [];
    hits = [
      for (final o in hits) o + bestLag(lp, o - pre, t, (6 * ms).round()).lag,
    ];
  }
  // Which hits are the kick: their low end matches the average.
  final tmplLow = Float32List(tLen);
  var tc = 0;
  for (final o in hits) {
    if (o - pre < 0 || o - pre + tLen > n) continue;
    tc++;
    for (var i = 0; i < tLen; i++) {
      tmplLow[i] += lp[o - pre + i];
    }
  }
  for (var i = 0; i < tLen; i++) {
    tmplLow[i] /= math.max(1, tc);
  }
  // The average hit's low end matched along the whole song (normalised
  // cross-correlation at an eighth of the rate), peaks of 0.6 or more at
  // least 0.6 beats apart, each then placed to the sample.
  return scanHits(lp, tmplLow, pre, sr, 60 / bpm);
}

/// The punch of an attack's octave bands (as `_bands` gives them, 40 Hz
/// up): the 640 Hz and 1.3 kHz octaves over the 40 and 80 Hz ones (dB).
double kickTok(List<double> bands) {
  double p(int i) => math.pow(10, bands[i] / 10).toDouble();
  return dbOf(p(4) + p(5)) - dbOf(p(0) + p(1));
}

/// [bands] (dB) over the power of their two lowest (40 and 80 Hz).
List<double> _overLows(List<double> bands) {
  final low = dbOf(
    math.pow(10, bands[0] / 10).toDouble() +
        math.pow(10, bands[1] / 10).toDouble(),
  );
  return [for (final b in bands) b - low];
}
