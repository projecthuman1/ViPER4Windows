// Zaagify "Remix parts": chops of the song's own voice (or whatever plays
// its main line) and new synth parts in its key, laid around the kicks the
// way a remix would.
//
// - The voice: there are no stems, so the main line is estimated from the
//   mix ([voiceEstimate]): what sits in the centre of the stereo picture
//   and holds its pitch, between 150 Hz and 8 kHz.
// - The chops ([findChops]): two syllables, one held vowel and one phrase,
//   cut from the four bars where that line is clearest; the same ones come
//   back all through the edit.
// - The plan ([planRemixParts]): a list of [RemixHit] on the song's beat
//   grid by the style's recipe ([remixRecipe]), from its own dice AFTER the
//   kicks are final (it reads the plan, never changes it).
// - The sound ([buildRemixTrack]): every hit summed, high-passed at 150 Hz
//   so nothing adds low end under the kicks. The track is added to the song
//   before the mix, so it sits in the song: ducked by the kicks, filtered
//   and silenced with it.
//
// No part slides in pitch: every note starts on its pitch and stays there.

import 'dart:math' as math;
import 'dart:typed_data';

import 'zaag_analysis.dart';
import 'zaag_key.dart';
import 'zaag_render.dart';

/// What a [RemixHit] plays.
enum RemixKind {
  /// A syllable of the song as it is.
  chop,

  /// The start of a syllable, repeated (a stutter, a roll into a drop).
  roll,

  /// A syllable an octave down, band-passed.
  deep,

  /// A syllable an octave up.
  high,

  /// The held vowel, played on a note of the bar's chord.
  melody,

  /// The end of the phrase backwards, in reverb, into a drop.
  swell,

  /// One echo of a delay throw.
  echo,

  /// Synth parts.
  lead,
  arp,
  stab,
  dembow,
  pad,
  bass;

  bool get synth => index >= lead.index;
}

/// One part hit: at [t] seconds for [len], playing [kind]. [slice]: which
/// chop (an index into [RemixParts.slices]; -1 for a synth part). [midi]:
/// the note (0: the chop plays as cut). [gain]: on top of the part's level.
/// [tone]: 0..1, how far a build's filter has opened.
class RemixHit {
  final double t, len;
  final RemixKind kind;
  final int slice;
  final int midi;
  final double gain;
  final double tone;
  final int bar;
  const RemixHit(
    this.t,
    this.len,
    this.kind, {
    this.slice = -1,
    this.midi = 0,
    this.gain = 1,
    this.tone = 1,
    this.bar = 0,
  });
}

/// A chop cut from the song: mono [pcm], and the note it holds in Hz (0: no
/// clear note; played only as it is).
class RemixSlice {
  final Float32List pcm;
  final double hz;
  const RemixSlice(this.pcm, [this.hz = 0]);
}

/// The chops of one song: [syllables] (up to two), the [vowel] and the
/// [phrase] (null where the song has none that is clear enough).
class RemixChops {
  final List<RemixSlice> syllables;
  final RemixSlice? vowel;
  final RemixSlice? phrase;
  const RemixChops({this.syllables = const [], this.vowel, this.phrase});

  List<RemixSlice> get all => [...syllables, ?vowel, ?phrase];
  int get vowelAt => vowel == null ? -1 : syllables.length;
  int get phraseAt =>
      phrase == null ? -1 : syllables.length + (vowel == null ? 0 : 1);
}

/// The planned parts of one edit.
class RemixParts {
  final List<RemixHit> hits;
  final List<RemixSlice> slices;

  /// The song's level the parts are set against (RMS, linear) and its
  /// tuning in cents (see [remixHz]).
  final double songRms;
  final double cents;
  const RemixParts(this.hits, this.slices, this.songRms, this.cents);
}

/// The frequency of MIDI note [midi] in a song tuned [cents] off A440.
double remixHz(int midi, double cents) =>
    440 * math.pow(2, (midi - 69) / 12 + cents / 1200).toDouble();

// ------------------------------------------------------------------ dice

double _unit(int seed, int i) {
  var h = (seed ^ (i * 0x9E3779B1)) & 0xffffffff;
  h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff;
  h = ((h ^ (h >> 16)) * 0x45d9f3b) & 0xffffffff;
  return ((h ^ (h >> 16)) & 0xffffff) / 0x1000000;
}

// --------------------------------------------------------------- filters

class _Bq {
  final double b0, b1, b2, a1, a2;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0;
  _Bq(double nb0, double nb1, double nb2, double a0, double na1, double na2)
    : b0 = nb0 / a0,
      b1 = nb1 / a0,
      b2 = nb2 / a0,
      a1 = na1 / a0,
      a2 = na2 / a0;

  static double _w(double f, int sr) =>
      2 * math.pi * f.clamp(10.0, 0.45 * sr) / sr;

  factory _Bq.highpass(double f, int sr, [double q = 0.707]) {
    final w = _w(f, sr), c = math.cos(w), al = math.sin(w) / (2 * q);
    return _Bq((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + al, -2 * c, 1 - al);
  }

  factory _Bq.lowpass(double f, int sr, [double q = 0.707]) {
    final w = _w(f, sr), c = math.cos(w), al = math.sin(w) / (2 * q);
    return _Bq((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al);
  }

  double run(double x) {
    final y = b0 * x + b1 * _x1 + b2 * _x2 - a1 * _y1 - a2 * _y2;
    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    _y1 = y;
    return y;
  }
}

void _filter(Float32List x, List<_Bq> chain) {
  for (final f in chain) {
    for (var i = 0; i < x.length; i++) {
      x[i] = f.run(x[i]);
    }
  }
}

/// [x] played [ratio] times faster (and higher), [frames] long at most.
Float32List _repitch(Float32List x, double ratio, int frames) {
  final n = math.min(frames, ((x.length - 3) / ratio).floor());
  final out = Float32List(math.max(0, n));
  for (var i = 0; i < out.length; i++) {
    final p = i * ratio;
    final j = p.floor();
    final f = p - j;
    final a = x[math.max(0, j - 1)], b = x[j], c = x[j + 1], d = x[j + 2];
    // (Four-point Hermite.)
    final c1 = 0.5 * (c - a);
    final c2 = a - 2.5 * b + 2 * c - 0.5 * d;
    final c3 = 0.5 * (d - a) + 1.5 * (b - c);
    out[i] = ((c3 * f + c2) * f + c1) * f + b;
  }
  return out;
}

double _rms(Float32List x, [int from = 0, int? to]) {
  final b = math.min(to ?? x.length, x.length);
  if (b <= from) return 0;
  var s = 0.0;
  for (var i = from; i < b; i++) {
    s += x[i] * x[i];
  }
  return math.sqrt(s / (b - from));
}

// ------------------------------------------------------------- the voice

/// How much of the song's 150 Hz-8 kHz band sits in the centre of the
/// stereo picture, per [hop] frames of [stereo] (0..1), and that band's
/// level per hop (linear power).
({Float32List share, Float32List power, int hop}) centreShare(
  Float32List stereo,
  int sr,
) {
  const n = 2048;
  final frames = stereo.length ~/ 2;
  final count = frames ~/ n;
  final share = Float32List(count), power = Float32List(count);
  final fft = Fft(n);
  final hann = Float64List(n);
  for (var i = 0; i < n; i++) {
    hann[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  }
  final lr = Float64List(n), li = Float64List(n);
  final rr = Float64List(n), ri = Float64List(n);
  final lo = (150 * n / sr).ceil(), hi = (8000 * n / sr).floor();
  for (var f = 0; f < count; f++) {
    final o = f * n;
    for (var i = 0; i < n; i++) {
      lr[i] = stereo[2 * (o + i)] * hann[i];
      rr[i] = stereo[2 * (o + i) + 1] * hann[i];
      li[i] = 0;
      ri[i] = 0;
    }
    fft.run(lr, li);
    fft.run(rr, ri);
    var num = 0.0, den = 0.0;
    for (var k = lo; k <= hi; k++) {
      final mr = 0.5 * (lr[k] + rr[k]), mi = 0.5 * (li[k] + ri[k]);
      final sr2 = 0.5 * (lr[k] - rr[k]), si = 0.5 * (li[k] - ri[k]);
      final m2 = mr * mr + mi * mi;
      final m = math.sqrt(m2), s = math.sqrt(sr2 * sr2 + si * si);
      final c = (1 - s / (m + 1e-9)).clamp(0.0, 1.0);
      num += m2 * c * c * c * c;
      den += m2;
    }
    share[f] = den > 0 ? num / den : 0;
    power[f] = den / (hi - lo + 1);
  }
  return (share: share, power: power, hop: n);
}

/// The song's main line between [from] and [to] (frames) of [stereo], mono:
/// the mid signal with, per bin, a centre mask (what the sides don't have)
/// times a harmonic mask (what holds its pitch over 17 frames against what
/// spreads over 17 bins), kept between 150 Hz and 8 kHz.
Float32List voiceEstimate(Float32List stereo, int sr, int from, int to) {
  const n = 2048, hop = 512;
  final total = stereo.length ~/ 2;
  from = from.clamp(0, total);
  to = to.clamp(from, total);
  final len = to - from;
  final out = Float32List(len);
  if (len < n) return out;
  final count = (len - n) ~/ hop + 1;
  final fft = Fft(n);
  final hann = Float64List(n);
  for (var i = 0; i < n; i++) {
    hann[i] = 0.5 - 0.5 * math.cos(2 * math.pi * i / n);
  }
  final lo = (150 * n / sr).ceil(), hi = (8000 * n / sr).floor();
  final bins = hi - lo + 1;
  final mRe = [for (var f = 0; f < count; f++) Float32List(bins)];
  final mIm = [for (var f = 0; f < count; f++) Float32List(bins)];
  final mag = [for (var f = 0; f < count; f++) Float32List(bins)];
  final centre = [for (var f = 0; f < count; f++) Float32List(bins)];
  final lr = Float64List(n), li = Float64List(n);
  final rr = Float64List(n), ri = Float64List(n);
  for (var f = 0; f < count; f++) {
    final o = from + f * hop;
    for (var i = 0; i < n; i++) {
      lr[i] = stereo[2 * (o + i)] * hann[i];
      rr[i] = stereo[2 * (o + i) + 1] * hann[i];
      li[i] = 0;
      ri[i] = 0;
    }
    fft.run(lr, li);
    fft.run(rr, ri);
    for (var k = 0; k < bins; k++) {
      final b = lo + k;
      final mr = 0.5 * (lr[b] + rr[b]), mi = 0.5 * (li[b] + ri[b]);
      final sr2 = 0.5 * (lr[b] - rr[b]), si = 0.5 * (li[b] - ri[b]);
      final m = math.sqrt(mr * mr + mi * mi);
      final s = math.sqrt(sr2 * sr2 + si * si);
      final c = (1 - s / (m + 1e-9)).clamp(0.0, 1.0);
      mRe[f][k] = mr;
      mIm[f][k] = mi;
      mag[f][k] = m;
      centre[f][k] = c * c;
    }
  }
  // The medians: over time per bin (what holds), over the bins per frame
  // (what hits).
  const span = 17, half = span ~/ 2;
  final buf = Float32List(span);
  double median(int count) {
    for (var i = 1; i < count; i++) {
      final v = buf[i];
      var j = i - 1;
      while (j >= 0 && buf[j] > v) {
        buf[j + 1] = buf[j];
        j--;
      }
      buf[j + 1] = v;
    }
    return buf[count ~/ 2];
  }

  final re = Float64List(n), im = Float64List(n);
  final acc = Float64List(len);
  for (var f = 0; f < count; f++) {
    for (var i = 0; i < n; i++) {
      re[i] = 0;
      im[i] = 0;
    }
    for (var k = 0; k < bins; k++) {
      var c = 0;
      for (
        var g = math.max(0, f - half);
        g <= math.min(count - 1, f + half);
        g++
      ) {
        buf[c++] = mag[g][k];
      }
      final h = median(c);
      c = 0;
      for (
        var j = math.max(0, k - half);
        j <= math.min(bins - 1, k + half);
        j++
      ) {
        buf[c++] = mag[f][j];
      }
      final p = median(c);
      final hm = h * h / (h * h + p * p + 1e-12);
      // (A short taper at the band's ends.)
      final edge = math.min(1.0, math.min(k + 1, bins - k) / 4);
      final g = centre[f][k] * hm * edge;
      final b = lo + k;
      // Inverse transform by the swap of real and imaginary parts.
      re[b] = mIm[f][k] * g;
      im[b] = mRe[f][k] * g;
      re[n - b] = -mIm[f][k] * g;
      im[n - b] = mRe[f][k] * g;
    }
    fft.run(re, im);
    final o = f * hop;
    for (var i = 0; i < n; i++) {
      // (Hann at a quarter-window hop sums to 2.)
      acc[o + i] += im[i] / n * 0.5;
    }
  }
  for (var i = 0; i < len; i++) {
    out[i] = acc[i];
  }
  return out;
}

/// The note [x] holds per 512-frame hop, in Hz (0: none clear), read from
/// 2048-frame windows by their autocorrelation (80-800 Hz).
Float32List framePitch(Float32List x, int sr) {
  const n = 2048, hop = 512, size = 4096;
  final count = x.length < n ? 0 : (x.length - n) ~/ hop + 1;
  final out = Float32List(count);
  final fft = Fft(size);
  final re = Float64List(size), im = Float64List(size);
  final minLag = (sr / 800).floor(), maxLag = (sr / 80).ceil();
  for (var f = 0; f < count; f++) {
    final o = f * hop;
    for (var i = 0; i < size; i++) {
      re[i] = i < n ? x[o + i] : 0;
      im[i] = 0;
    }
    fft.run(re, im);
    for (var i = 0; i < size; i++) {
      final p = re[i] * re[i] + im[i] * im[i];
      // (The transform of a real, even power spectrum: forward = inverse.)
      re[i] = p;
      im[i] = 0;
    }
    fft.run(re, im);
    final r0 = re[0];
    if (r0 <= 1e-9) continue;
    var top = 0.0;
    for (var l = minLag; l <= maxLag; l++) {
      // (The window's own fall-off with the lag.)
      final v = re[l] / r0 * n / (n - l);
      if (v > top && re[l] > re[l - 1] && re[l] >= re[l + 1]) top = v;
    }
    if (top < 0.6) continue;
    for (var l = minLag; l <= maxLag; l++) {
      final v = re[l] / r0 * n / (n - l);
      if (v >= 0.9 * top && re[l] > re[l - 1] && re[l] >= re[l + 1]) {
        final a = re[l - 1], b = re[l], c = re[l + 1];
        final den = a - 2 * b + c;
        final d = den < 0 ? 0.5 * (a - c) / den : 0.0;
        out[f] = sr / (l + d);
        break;
      }
    }
  }
  return out;
}

Float32List _faded(Float32List x, int a, int b, int sr) {
  final out = Float32List.sublistView(x, a, b);
  final y = Float32List.fromList(out);
  final fin = math.min(y.length ~/ 2, (0.002 * sr).round());
  final fout = math.min(y.length ~/ 2, (0.008 * sr).round());
  for (var i = 0; i < fin; i++) {
    y[i] *= i / fin;
  }
  for (var i = 0; i < fout; i++) {
    y[y.length - 1 - i] *= i / fout;
  }
  return y;
}

/// The chops of a song from its main line [voice] (see [voiceEstimate]):
/// syllables (60-250 ms between two onsets), a vowel (120 ms or more on one
/// note within 40 cents) and a phrase (a bar, [barFrames] long, from the
/// strongest onset's bar start; [barStarts] in frames of [voice]). The
/// dice ([seed]) pick among the three best of each kind.
RemixChops findChops(
  Float32List voice,
  int sr, {
  required int seed,
  List<int> barStarts = const [],
  int barFrames = 0,
}) {
  const hop = 512, n = 2048;
  final count = voice.length < n ? 0 : (voice.length - n) ~/ hop + 1;
  if (count < 16) return const RemixChops();
  // Level per hop, and its rise (the onsets).
  final level = Float32List(count);
  for (var f = 0; f < count; f++) {
    level[f] = _rms(voice, f * hop, f * hop + hop);
  }
  final whole = _rms(voice);
  if (whole < 1e-5) return const RemixChops();
  final flux = Float32List(count);
  for (var f = 1; f < count; f++) {
    flux[f] = math.max(0, level[f] - level[f - 1]);
  }
  var mean = 0.0;
  for (final v in flux) {
    mean += v / count;
  }
  final minGap = (0.06 * sr / hop).ceil();
  final onsets = <int>[];
  for (var f = 1; f + 1 < count; f++) {
    if (flux[f] < 2 * mean || flux[f] < flux[f - 1] || flux[f] < flux[f + 1]) {
      continue;
    }
    if (onsets.isNotEmpty && f - onsets.last < minGap) {
      if (flux[f] > flux[onsets.last]) onsets[onsets.length - 1] = f;
      continue;
    }
    onsets.add(f);
  }
  // (An onset's cut: the hop before its rise, where the level is lowest.)
  int cut(int f) => math.max(0, f - 1) * hop;

  final syll = <(double, int, int)>[];
  for (var i = 0; i + 1 < onsets.length; i++) {
    final a = cut(onsets[i]), b = cut(onsets[i + 1]);
    final ms = 1000 * (b - a) / sr;
    if (ms < 60 || ms > 250) continue;
    final r = _rms(voice, a, b);
    if (r < 0.5 * whole) continue;
    syll.add((r, a, b));
  }
  syll.sort((x, y) => y.$1.compareTo(x.$1));
  final picked = <RemixSlice>[];
  final pool = syll.take(3).toList();
  for (var k = 0; k < 2 && pool.isNotEmpty; k++) {
    final s = pool.removeAt(
      (_unit(seed, 11 + k) * pool.length).floor().clamp(0, pool.length - 1),
    );
    picked.add(RemixSlice(_faded(voice, s.$2, s.$3, sr)));
  }

  // The vowel: the longest run of hops on one note.
  final pitch = framePitch(voice, sr);
  final vowels = <(double, int, int, double)>[];
  var f = 0;
  while (f < pitch.length) {
    if (pitch[f] <= 0 || level[f] < 0.5 * whole) {
      f++;
      continue;
    }
    var g = f + 1;
    final run = <double>[pitch[f]];
    while (g < pitch.length && pitch[g] > 0) {
      final s = [...run]..sort();
      final med = s[s.length ~/ 2];
      if ((1200 * math.log(pitch[g] / med) / math.ln2).abs() > 40) break;
      run.add(pitch[g]);
      g++;
    }
    final ms = 1000 * (g - f) * hop / sr;
    if (ms >= 120) {
      final s = [...run]..sort();
      final a = f * hop;
      final b = math.min(voice.length, a + (0.4 * sr).round());
      vowels.add((
        math.min(ms, 400) * _rms(voice, a, math.min(b, g * hop + n ~/ 2)),
        a,
        math.min(b, g * hop + n ~/ 2),
        s[s.length ~/ 2],
      ));
    }
    f = g;
  }
  vowels.sort((x, y) => y.$1.compareTo(x.$1));
  RemixSlice? vowel;
  if (vowels.isNotEmpty) {
    final top = vowels.take(3).toList();
    final v =
        top[(_unit(seed, 21) * top.length).floor().clamp(0, top.length - 1)];
    vowel = RemixSlice(_faded(voice, v.$2, v.$3, sr), v.$4);
  }

  // The phrase: the loudest bar.
  RemixSlice? phrase;
  if (barFrames > 0 && barStarts.isNotEmpty) {
    final bars = <(double, int)>[
      for (final a in barStarts)
        if (a >= 0 && a + barFrames <= voice.length)
          (_rms(voice, a, a + barFrames), a),
    ]..sort((x, y) => y.$1.compareTo(x.$1));
    if (bars.isNotEmpty && bars.first.$1 >= 0.5 * whole) {
      final top = bars.take(3).toList();
      final b =
          top[(_unit(seed, 31) * top.length).floor().clamp(0, top.length - 1)];
      phrase = RemixSlice(_faded(voice, b.$2, b.$2 + barFrames, sr));
    }
  }
  return RemixChops(syllables: picked, vowel: vowel, phrase: phrase);
}

// ------------------------------------------------------------ the recipes

/// The chop a style plays in its drops.
enum RemixDrop {
  none,

  /// A syllable on the last 8th of every second bar.
  answer,

  /// A syllable an octave up on beat 4 of every second bar.
  highBeat4,

  /// A syllable an octave up on the last 8th of every second bar.
  highSkip,

  /// A syllable an octave down on beat 1 of every fourth bar.
  deepBar1,

  /// A syllable an octave down on the last beat of every eighth bar.
  deepEnd,

  /// A stutter over the last beat of every fourth bar.
  stutterEnd,

  /// A syllable on beat 4 of every eighth bar.
  beat4Bar8,

  /// Syllables on the 3-3-2 steps of every fourth bar.
  dembow,

  /// A syllable on the and of 2 of every second bar.
  andOf2,
}

/// What a style's breaks play.
enum RemixBreak { none, melody4, melody8, melodyAlt, throws }

/// The parts of one style: its drops' chop and whether a delay throw ends
/// their phrases, the synths in its drops, what its builds play, and its
/// breaks.
class RemixRecipe {
  final RemixDrop drop;
  final bool throws;
  final Set<RemixKind> synths;
  final bool roll, arp, swell;
  final RemixBreak brk;
  final bool pad;
  const RemixRecipe({
    this.drop = RemixDrop.none,
    this.throws = false,
    this.synths = const {},
    this.roll = false,
    this.arp = false,
    this.swell = false,
    this.brk = RemixBreak.none,
    this.pad = false,
  });
}

/// The recipe of [style] (a style without one of its own takes Uptempo's).
RemixRecipe remixRecipe(String style) => switch (style) {
  'Zaagphoric' => const RemixRecipe(
    drop: RemixDrop.highBeat4,
    synths: {RemixKind.lead},
    arp: true,
    roll: true,
    brk: RemixBreak.melody4,
    pad: true,
  ),
  'Hard' || 'Raw uptempo' || 'Terror' => const RemixRecipe(
    drop: RemixDrop.deepBar1,
    roll: true,
    brk: RemixBreak.throws,
  ),
  'Long zaag' => const RemixRecipe(
    drop: RemixDrop.deepBar1,
    throws: true,
    swell: true,
  ),
  'Frenchcore' => const RemixRecipe(
    drop: RemixDrop.stutterEnd,
    synths: {RemixKind.stab},
    roll: true,
    brk: RemixBreak.melody8,
  ),
  'Hardstyle' => const RemixRecipe(
    drop: RemixDrop.beat4Bar8,
    synths: {RemixKind.bass},
    arp: true,
    brk: RemixBreak.melody4,
  ),
  'Euphoric hardstyle' => const RemixRecipe(
    synths: {RemixKind.lead, RemixKind.bass},
    arp: true,
    swell: true,
    brk: RemixBreak.melody4,
    pad: true,
  ),
  'Rawstyle' => const RemixRecipe(
    drop: RemixDrop.deepEnd,
    roll: true,
    brk: RemixBreak.throws,
  ),
  'Hardtekk' || 'Tekk bounce' => const RemixRecipe(
    drop: RemixDrop.highSkip,
    synths: {RemixKind.bass},
    roll: true,
    brk: RemixBreak.melody8,
  ),
  'Oldschool hardcore' => const RemixRecipe(
    drop: RemixDrop.deepBar1,
    synths: {RemixKind.stab},
    roll: true,
    brk: RemixBreak.throws,
  ),
  'Happy hardcore' || 'Sped up' => const RemixRecipe(
    drop: RemixDrop.highBeat4,
    synths: {RemixKind.stab, RemixKind.bass},
    arp: true,
    roll: true,
    brk: RemixBreak.melodyAlt,
  ),
  'Slowtempo' || 'Zaag bounce' => const RemixRecipe(
    drop: RemixDrop.dembow,
    synths: {RemixKind.dembow},
    swell: true,
    brk: RemixBreak.melody8,
  ),
  'Zaagahton' => const RemixRecipe(
    drop: RemixDrop.andOf2,
    synths: {RemixKind.dembow},
    swell: true,
    brk: RemixBreak.melody4,
  ),
  'Latin zaag' => const RemixRecipe(
    drop: RemixDrop.dembow,
    synths: {RemixKind.dembow},
    roll: true,
    brk: RemixBreak.throws,
  ),
  'Downtempo' => const RemixRecipe(throws: true, swell: true, pad: true),
  _ => const RemixRecipe(
    drop: RemixDrop.answer,
    throws: true,
    roll: true,
    swell: true,
    brk: RemixBreak.melody4,
  ),
};

// --------------------------------------------------------------- the plan

/// The remix parts of an edit of [music] (interleaved stereo at [sr], the
/// song as the edit plays it) by [plan] in [style], or null when there is
/// nothing to plan (no bars). [cents]: the song's tuning off A440 as the
/// edit plays it. Chops are left out of a song without a clear main line;
/// the synth parts still play.
RemixParts? planRemixParts(
  Float32List music,
  int sr,
  Analysis a,
  ZaagPlan plan,
  String style, {
  required int seed,
  double cents = 0,
  RemixChops? chops,
}) {
  final bars = a.bars;
  final frames = music.length ~/ 2;
  if (bars < 4 || a.beats.length < a.downbeat + 5) return null;
  final recipe = remixRecipe(style);
  seed ^= 0x52454d58;

  // The grid: the time of beat [x] of the song (a fraction falls between
  // two beats; past the last beat the grid runs on at its last step).
  double beatTime(double x) {
    final last = a.beats.length - 1;
    if (x >= last) {
      return a.beats[last] + (x - last) * (a.beats[last] - a.beats[last - 1]);
    }
    if (x <= 0) return a.beats[0] + x * (a.beats[1] - a.beats[0]);
    final i = x.floor();
    return a.beats[i] + (x - i) * (a.beats[i + 1] - a.beats[i]);
  }

  double at(int bar, double beat) => beatTime(a.downbeat + 4.0 * bar + beat);
  final beatSec = a.beatSec;

  // The song's parts by bar: 2 a drop, 1 a build, 3 a break, 0 the rest.
  final part = Uint8List(bars);
  final dropBar = List<int>.filled(bars, -1); // bar of its drop
  final dropNo = List<int>.filled(bars, -1);
  for (var d = 0; d < plan.kickSections.length; d++) {
    final s = plan.kickSections[d];
    var k = 0;
    for (var b = 0; b < bars; b++) {
      final t = at(b, 0);
      if (t >= s.start - 0.05 && t < s.end - 0.05) {
        part[b] = 2;
        dropBar[b] = k++;
        dropNo[b] = d;
      }
    }
  }
  for (final s in plan.builds) {
    for (var b = 0; b < bars; b++) {
      final t = at(b, 0);
      if (part[b] == 0 && t >= s.start - 0.05 && t < s.end - 0.05) part[b] = 1;
    }
  }
  final sortedDb = [...a.barDb]..sort();
  final loud = sortedDb[(sortedDb.length * 3) ~/ 4];
  if (plan.kickSections.isNotEmpty) {
    final first = plan.kickSections.first.start;
    final last = plan.kickSections.last.end;
    for (var b = 0; b < bars; b++) {
      final t = at(b, 0);
      if (part[b] == 0 && t > first && t < last && a.barDb[b] > loud - 18) {
        part[b] = 3;
      }
    }
  }

  // Where the song's own voice sings.
  final cs = centreShare(music, sr);
  final sortedShare = [...cs.share]..sort();
  double q(double p) => sortedShare.isEmpty
      ? 0
      : sortedShare[((sortedShare.length - 1) * p).round()];
  // (A song that is nearly mono has everything in its centre: there the
  // share says nothing, and no part waits for the voice.)
  final knows = q(0.9) - q(0.1) > 0.1;
  final sortedPower = [...cs.power]..sort();
  final midPower = sortedPower.isEmpty
      ? 0.0
      : sortedPower[sortedPower.length ~/ 2];
  double voiceShare(double t0, double t1) {
    if (!knows) return 0;
    final f0 = (t0 * sr / cs.hop).floor().clamp(0, cs.share.length);
    final f1 = (t1 * sr / cs.hop).ceil().clamp(f0, cs.share.length);
    if (f1 <= f0) return 0;
    var s = 0.0;
    for (var f = f0; f < f1; f++) {
      // (A quiet stretch holds no voice, whatever its share.)
      if (cs.power[f] >= 0.05 * midPower) s += cs.share[f];
    }
    return s / (f1 - f0);
  }

  bool sings(double t0, double t1) => voiceShare(t0, t1) >= 0.5;

  // The chops: from the four bars in a row where the main line is clearest
  // (a high centre share, more so where the song's low end is out).
  if (chops == null) {
    final lows = [...a.barLowDb]..sort();
    final lowMid = lows.isEmpty ? 0.0 : lows[lows.length ~/ 2];
    double score(int b) {
      if (a.barDb[b] < loud - 15) return 0;
      final t0 = at(b, 0), t1 = at(b + 1, 0);
      final f0 = (t0 * sr / cs.hop).floor().clamp(0, cs.share.length);
      final f1 = (t1 * sr / cs.hop).ceil().clamp(f0, cs.share.length);
      if (f1 <= f0) return 0;
      var s = 0.0;
      for (var f = f0; f < f1; f++) {
        s += cs.share[f];
      }
      final exposed = b < a.barLowDb.length && a.barLowDb[b] <= lowMid - 6;
      return s / (f1 - f0) * (exposed ? 1.5 : 1);
    }

    var best = -1, top = 0.0;
    for (var b = 0; b + 4 <= bars; b++) {
      if (at(b + 4, 0) * sr >= frames) break;
      final v = score(b) + score(b + 1) + score(b + 2) + score(b + 3);
      if (v > top) {
        top = v;
        best = b;
      }
    }
    if (best >= 0 && top > 0.4) {
      final from = (at(best, 0) * sr).round();
      final to = (at(best + 4, 0) * sr).round();
      final voice = voiceEstimate(music, sr, from, to);
      chops = findChops(
        voice,
        sr,
        seed: seed,
        barStarts: [
          for (var k = 0; k < 4; k++) (at(best + k, 0) * sr).round() - from,
        ],
        barFrames: (4 * beatSec * sr).round(),
      );
    } else {
      chops = const RemixChops();
    }
  }
  final slices = chops.all;
  final nSyll = chops.syllables.length;
  final hits = <RemixHit>[];

  // The notes of a bar's chord from its root: the third and the fifth the
  // bar's scale has (a song whose key is unsure: root and octave only).
  int rootPc(int b) => plan.barNotes.isEmpty
      ? a.key.root
      : plan.barNotes[b.clamp(0, plan.barNotes.length - 1)];
  List<int> scaleOf(int b) {
    final k = a.keyAt(b);
    return [
      for (final s in k.minor ? minorSteps : majorSteps) (k.root + s) % 12,
    ];
  }

  /// Semitones over the root: root, third, fifth, octave.
  List<int> tones(int b) {
    if (a.keyUnsure) return const [0, 12, 0, 12];
    final r = rootPc(b), sc = scaleOf(b);
    final third = sc.contains((r + 3) % 12)
        ? 3
        : sc.contains((r + 4) % 12)
        ? 4
        : 0;
    final fifth = sc.contains((r + 7) % 12) ? 7 : 0;
    return [0, third, fifth, 12];
  }

  /// The MIDI note of [pc] in the octave from [low] up.
  int inOctave(int pc, int low) => low + ((pc - low) % 12 + 12) % 12;

  var chopCount = 0;
  // One chop move in a drop per two bars at most.
  final moved = <int>{};
  bool free(int b) => moved.add(dropNo[b] * 100000 + dropBar[b] ~/ 2);
  void chop(
    int b,
    double beat,
    double beats,
    RemixKind kind,
    int slice, {
    double gain = 1,
    int midi = 0,
    double tone = 1,
  }) {
    if (slice < 0 || slice >= slices.length) return;
    final t = at(b, beat);
    if (t < 0 || t * sr >= frames) return;
    hits.add(
      RemixHit(
        t,
        beats * beatSec,
        kind,
        slice: slice,
        gain: gain,
        midi: midi,
        tone: tone,
        bar: b,
      ),
    );
  }

  int syllable() => nSyll == 0 ? -1 : (chopCount++) % nSyll;
  // A delay throw: the chop, then four echoes a dotted 8th apart.
  void throwAt(int b, double beat) {
    final s = syllable();
    if (s < 0) return;
    chop(b, beat, 0.5, RemixKind.chop, s);
    var g = 1.0;
    for (var k = 1; k <= 4; k++) {
      g *= 0.4;
      chop(b, beat + 0.75 * k, 0.5, RemixKind.echo, s, gain: g);
    }
  }

  final fast = a.bpm > 170;
  final slow = a.bpm < 125;
  for (var b = 0; b < bars; b++) {
    final k = dropBar[b];
    if (part[b] == 2 && nSyll > 0) {
      // --- the drops' chops ---
      final end = b + 1 >= bars || part[b + 1] != 2;
      if (recipe.throws && k % 8 == 7 && !end) {
        if (!sings(at(b, 3), at(b + 1, 2)) && free(b)) throwAt(b, 3);
        continue;
      }
      void play(double beat, double beats, RemixKind kind) {
        if (sings(at(b, beat), at(b, beat + beats))) return;
        if (!free(b)) return;
        chop(b, beat, beats, kind, syllable());
      }

      switch (recipe.drop) {
        case RemixDrop.none:
          break;
        case RemixDrop.answer:
          if (k % 2 == 1) play(3.5, 0.5, RemixKind.chop);
        case RemixDrop.highBeat4:
          if (k % 2 == 1) play(3, 0.5, RemixKind.high);
        case RemixDrop.highSkip:
          if (k % 2 == 1) play(3.5, 0.5, RemixKind.high);
        case RemixDrop.deepBar1:
          if (k % 4 == 0 && k > 0) play(0, 1, RemixKind.deep);
        case RemixDrop.deepEnd:
          if (k % 8 == 7) play(3, 1, RemixKind.deep);
        case RemixDrop.beat4Bar8:
          if (k % 8 == 7) play(3, 0.5, RemixKind.chop);
        case RemixDrop.andOf2:
          if (k % 2 == 1) play(1.5, 0.5, RemixKind.chop);
        case RemixDrop.stutterEnd:
          if (k % 4 == 3 && !sings(at(b, 3), at(b, 4)) && free(b)) {
            final s = syllable();
            final step = slow ? 0.5 : 0.25;
            for (var x = 3.0; x < 4 - 1e-6; x += step) {
              chop(b, x, 0.85 * step, RemixKind.roll, s);
            }
          }
        case RemixDrop.dembow:
          if (k % 4 == 3 && !sings(at(b, 0), at(b, 4)) && free(b)) {
            final s = syllable();
            for (final x in const [0.0, 1.5, 3.0]) {
              chop(b, x, 0.5, RemixKind.chop, s);
            }
          }
      }
    }
    if (part[b] == 3) {
      // --- the breaks ---
      final r = rootPc(b), tn = tones(b);
      final vowel = chops.vowel;
      if (recipe.brk == RemixBreak.throws) {
        if (b % 4 == 3 && nSyll > 0 && !sings(at(b, 2), at(b, 4))) {
          throwAt(b, 2);
        }
      } else if (recipe.brk != RemixBreak.none && vowel != null && b.isOdd) {
        // The vowel on the chord's notes, answering every other bar.
        final step = recipe.brk == RemixBreak.melody8 ? 0.5 : 1.0;
        final own = 69 + 12 * math.log(vowel.hz / 440) / math.ln2 - cents / 100;
        var i = 0;
        for (var x = 0.0; x < 4 - 1e-6; x += step, i++) {
          if (sings(at(b, x), at(b, x + step))) continue;
          final pick = (_unit(seed, 400 + (b % 8) * 16 + i) * 4).floor() % 4;
          // The chord note nearest the vowel's own, 5 down to 7 up.
          var midi = inOctave((r + tn[pick]) % 12, own.round() - 5);
          if (recipe.brk == RemixBreak.melodyAlt && i.isOdd) midi += 12;
          chop(b, x, 0.85 * step, RemixKind.melody, chops.vowelAt, midi: midi);
        }
      }
      if (recipe.pad) {
        final t = at(b, 0);
        hits.add(
          RemixHit(t, at(b + 1, 0) - t, RemixKind.pad, midi: 48 + r, bar: b),
        );
        for (final s in {tn[1], tn[2]}) {
          if (s == 0) continue;
          hits.add(
            RemixHit(
              t,
              at(b + 1, 0) - t,
              RemixKind.pad,
              midi: inOctave((r + s) % 12, 55),
              bar: b,
            ),
          );
        }
      }
    }
    if (part[b] == 2) {
      // --- the drops' synths ---
      final r = rootPc(b), tn = tones(b);
      // (The lead and the stabs wait for a drop's second half or a later
      // drop: the first bars belong to the kicks.)
      final late = dropNo[b] > 0 || k >= 8;
      if (recipe.synths.contains(RemixKind.lead) && late) {
        for (var i = 0; i < 8; i++) {
          final x = i * 0.5;
          if (voiceShare(at(b, x), at(b, x + 0.5)) >= 0.3) continue;
          final pick = (_unit(seed, 700 + (k % 2) * 8 + i) * 4).floor() % 4;
          hits.add(
            RemixHit(
              at(b, x),
              0.45 * beatSec,
              RemixKind.lead,
              midi: 60 + r + tn[pick],
              bar: b,
            ),
          );
        }
      }
      if (recipe.synths.contains(RemixKind.stab) && late && (k ~/ 4).isOdd) {
        for (final x in const [0.5, 1.5, 2.5, 3.5]) {
          for (final s in {0, tn[1], tn[2]}) {
            hits.add(
              RemixHit(
                at(b, x),
                0.4 * beatSec,
                RemixKind.stab,
                midi: inOctave((r + s) % 12, 57),
                bar: b,
              ),
            );
          }
        }
      }
      if (recipe.synths.contains(RemixKind.dembow)) {
        var i = 0;
        for (final x in const [0.0, 0.75, 1.5, 2.0, 2.75, 3.5]) {
          if (k.isEven && i.isOdd) {
            i++;
            continue;
          }
          hits.add(
            RemixHit(
              at(b, x),
              0.4 * beatSec,
              RemixKind.dembow,
              midi: 60 + r + tn[(i + k) % 3],
              bar: b,
            ),
          );
          i++;
        }
      }
      if (recipe.synths.contains(RemixKind.bass)) {
        for (final x in const [0.5, 1.5, 2.5, 3.5]) {
          hits.add(
            RemixHit(
              at(b, x),
              0.7 * 0.5 * beatSec,
              RemixKind.bass,
              // (From E3 up: over the low cut the song gets in a drop.)
              midi: inOctave(r, 52),
              bar: b,
            ),
          );
        }
      }
    }
  }

  // --- the builds: the last bars before each drop ---
  for (final drop in plan.dropTimes) {
    var b1 = -1;
    for (var b = 0; b < bars; b++) {
      if ((at(b, 0) - drop).abs() < 0.3 * beatSec) b1 = b;
    }
    if (b1 < 1) continue;
    var b0 = b1;
    while (b0 > 0 && b1 - b0 < 4 && part[b0 - 1] != 2) {
      b0--;
    }
    final span = b1 - b0;
    if (span < 1) continue;
    final beats = 4.0 * span;
    if (recipe.roll && nSyll > 0) {
      // 8ths, then 16ths for a bar, then 32nds for the last beat; over at
      // most three bars.
      final s = syllable();
      final from = math.max(0.0, beats - 12);
      var x = from;
      while (x < beats - 1e-6) {
        final left = beats - x;
        final step = left <= 1 + 1e-6
            ? 0.125
            : left <= 5 + 1e-6
            ? 0.25
            : 0.5;
        final p = (x - from) / (beats - from);
        chop(
          b0,
          x,
          0.85 * step,
          RemixKind.roll,
          s,
          gain: 0.5 + 0.5 * p,
          tone: p,
        );
        x += step;
      }
    }
    if (recipe.arp) {
      const order = [0, 2, 3, 1];
      final from = math.max(0.0, beats - 16);
      var i = 0;
      for (var x = from; x < beats - 1e-6; x += 0.25, i++) {
        final b = b0 + (x / 4).floor();
        final r = rootPc(b), tn = tones(b);
        hits.add(
          RemixHit(
            at(b0, x),
            0.2 * beatSec,
            RemixKind.arp,
            midi: inOctave(r, 55) + tn[order[i % 4]],
            tone: (x - from) / (beats - from),
            bar: b,
          ),
        );
      }
    }
    if (recipe.swell && chops.phrase != null) {
      final len = fast ? 2.0 : 1.0;
      chop(b0, beats - len, len, RemixKind.swell, chops.phraseAt);
    }
  }

  // The song's level in the drops (or all of it).
  var sum = 0.0, n = 0;
  final spans = plan.kickSections.isEmpty
      ? [Section(0, frames / sr)]
      : plan.kickSections;
  for (final s in spans) {
    final f0 = (s.start * sr).round().clamp(0, frames);
    final f1 = (s.end * sr).round().clamp(f0, frames);
    for (var i = f0; i < f1; i += 4) {
      final m = 0.5 * (music[2 * i] + music[2 * i + 1]);
      sum += m * m;
      n++;
    }
  }
  hits.sort((x, y) => x.t.compareTo(y.t));
  return RemixParts(hits, slices, n == 0 ? 0 : math.sqrt(sum / n), cents);
}

// -------------------------------------------------------------- the sound

/// A band-limited saw step ("polyBLEP") for phase [p] 0..1 at [dp] per frame.
double _blep(double p, double dp) {
  if (p < dp) {
    final t = p / dp;
    return t + t - t * t - 1;
  }
  if (p > 1 - dp) {
    final t = (p - 1) / dp;
    return t * t + t + t + 1;
  }
  return 0;
}

double _saw(double p, double dp) => 2 * p - 1 - _blep(p, dp);

/// One synth note of [kind] on [hz], [len] seconds long (mono, its own
/// level; the caller sets it). [tone]: 0..1, a build's filter opening.
Float32List remixSynth(
  RemixKind kind,
  double hz,
  double len,
  int sr, {
  double tone = 1,
}) {
  final hold = (len * sr).round();
  switch (kind) {
    case RemixKind.lead:
      // Seven saws spread 18 cents either way, low-passed at 6 kHz.
      final n = hold + (0.12 * sr).round();
      final out = Float32List(n);
      const spread = [-18.0, -11.0, -5.0, 0.0, 5.0, 11.0, 18.0];
      for (var v = 0; v < 7; v++) {
        final dp = hz * math.pow(2, spread[v] / 1200) / sr;
        var p = (v * 0.37) % 1.0;
        for (var i = 0; i < n; i++) {
          out[i] += _saw(p, dp) / 7;
          p += dp;
          if (p >= 1) p -= 1;
        }
      }
      _filter(out, [_Bq.lowpass(6000, sr)]);
      final att = (0.004 * sr).round();
      for (var i = 0; i < n; i++) {
        final e = i < att
            ? i / att
            : i < hold
            ? 1.0
            : 1 - (i - hold) / (n - hold);
        out[i] *= e;
      }
      return out;
    case RemixKind.arp:
      // A saw pluck, 80 ms decay, its low-pass opening over the build.
      final n = math.max(hold, (0.2 * sr).round());
      final out = Float32List(n);
      final dp = hz / sr;
      var p = 0.0;
      for (var i = 0; i < n; i++) {
        out[i] = _saw(p, dp) * math.exp(-i / (0.08 * sr));
        p += dp;
        if (p >= 1) p -= 1;
      }
      _filter(out, [_Bq.lowpass(800 * math.pow(10, tone).toDouble(), sr)]);
      return out;
    case RemixKind.stab:
      // Three saws a little apart and a sine, 250 ms decay.
      final n = math.max(hold, (0.5 * sr).round());
      final out = Float32List(n);
      for (final c in const [-7.0, 0.0, 7.0]) {
        final dp = hz * math.pow(2, c / 1200) / sr;
        var p = c == 0 ? 0.0 : 0.3;
        for (var i = 0; i < n; i++) {
          out[i] += _saw(p, dp) / 4;
          p += dp;
          if (p >= 1) p -= 1;
        }
      }
      for (var i = 0; i < n; i++) {
        out[i] =
            (out[i] + 0.4 * math.sin(2 * math.pi * hz * i / sr)) *
            math.exp(-i / (0.25 * sr / 3)) *
            math.min(1.0, i / (0.002 * sr));
      }
      _filter(out, [_Bq.highpass(200, sr), _Bq.lowpass(5000, sr)]);
      return out;
    case RemixKind.dembow:
      // A marimba-like pair of sines (the note and two octaves up).
      final n = math.max(hold, (0.4 * sr).round());
      final out = Float32List(n);
      for (var i = 0; i < n; i++) {
        final t = i / sr;
        out[i] =
            (math.sin(2 * math.pi * hz * t) * math.exp(-t / 0.05) +
                0.3 *
                    math.sin(2 * math.pi * 4 * hz * t) *
                    math.exp(-t / 0.02)) *
            math.min(1.0, i / (0.001 * sr));
      }
      return out;
    case RemixKind.pad:
      // Four saws, low-passed at 2.5 kHz, swelling in and out.
      final n = hold + (0.4 * sr).round();
      final out = Float32List(n);
      const spread = [-9.0, -3.0, 4.0, 10.0];
      for (var v = 0; v < 4; v++) {
        final dp = hz * math.pow(2, spread[v] / 1200) / sr;
        var p = (v * 0.29) % 1.0;
        for (var i = 0; i < n; i++) {
          out[i] += _saw(p, dp) / 4;
          p += dp;
          if (p >= 1) p -= 1;
        }
      }
      _filter(out, [_Bq.lowpass(2500, sr), _Bq.lowpass(2500, sr)]);
      final att = (0.25 * sr).round();
      for (var i = 0; i < n; i++) {
        final e = i < att
            ? i / att
            : i < hold
            ? 1.0
            : 1 - (i - hold) / (n - hold);
        out[i] *= e;
      }
      return out;
    case RemixKind.bass:
      // A saw swelling up to its end (the reverse bass shape), low-passed.
      final n = hold + (0.02 * sr).round();
      final out = Float32List(n);
      final dp = hz / sr;
      var p = 0.0;
      for (var i = 0; i < n; i++) {
        final e = i < hold
            ? 0.25 + 0.75 * i / hold
            : 1 - (i - hold) / (n - hold);
        out[i] =
            (_saw(p, dp) + 0.7 * math.sin(2 * math.pi * p)) *
            e *
            math.min(1.0, i / (0.003 * sr));
        p += dp;
        if (p >= 1) p -= 1;
      }
      _filter(out, [_Bq.lowpass(900, sr)]);
      return out;
    default:
      return Float32List(0);
  }
}

/// How loud each part plays against the song's level in the drops, dB.
double remixPartDb(RemixKind k) => switch (k) {
  RemixKind.chop || RemixKind.echo => -2,
  RemixKind.roll => -3,
  RemixKind.deep => -2,
  RemixKind.high => -4,
  RemixKind.melody => -4,
  RemixKind.swell => -3,
  RemixKind.lead => -9,
  RemixKind.arp => -9,
  RemixKind.stab => -12,
  RemixKind.dembow => -8,
  RemixKind.pad => -16,
  RemixKind.bass => -8,
};

/// How much of a part goes to the reverb (0..1), and how much of it stays
/// dry.
(double, double) _send(RemixKind k) => switch (k) {
  RemixKind.swell => (1.0, 0.0),
  RemixKind.pad => (0.6, 0.7),
  RemixKind.lead => (0.25, 1.0),
  RemixKind.melody => (0.15, 1.0),
  _ => (0.0, 1.0),
};

/// A plain room: eight damped combs and four all-passes on [x] (mono, in
/// place from [from] on), ringing about [seconds]; [shift] frames longer
/// for the other ear.
void _reverb(Float32List x, int from, int sr, double seconds, int shift) {
  const combs = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617];
  const passes = [556, 441, 341, 225];
  final scale = sr / 44100;
  final lens = [for (final c in combs) ((c + shift) * scale).round()];
  final bufs = [for (final l in lens) Float32List(l)];
  final pos = List<int>.filled(8, 0);
  final lows = Float64List(8);
  final gains = [
    for (final l in lens) math.pow(10, -3 * l / (sr * seconds)).toDouble(),
  ];
  final plens = [for (final c in passes) ((c + shift) * scale).round()];
  final pbufs = [for (final l in plens) Float32List(l)];
  final ppos = List<int>.filled(4, 0);
  for (var i = from; i < x.length; i++) {
    final dry = x[i];
    var y = 0.0;
    for (var c = 0; c < 8; c++) {
      final b = bufs[c];
      final o = b[pos[c]];
      lows[c] = o * 0.75 + lows[c] * 0.25;
      b[pos[c]] = dry + lows[c] * gains[c];
      if (++pos[c] == b.length) pos[c] = 0;
      y += o;
    }
    y *= 0.125;
    for (var p = 0; p < 4; p++) {
      final b = pbufs[p];
      final o = b[ppos[p]];
      b[ppos[p]] = y + o * 0.5;
      if (++ppos[p] == b.length) ppos[p] = 0;
      y = o - y * 0.5;
    }
    x[i] = y;
  }
}

/// The remix track of [parts] (interleaved stereo, [frames] long): every
/// hit at its part's level against the song's ([remixPartDb]), the chops
/// with a 2 ms fade in and 8 ms out, the reverb's share on top, all of it
/// high-passed at 150 Hz (24 dB per octave).
Float32List buildRemixTrack(RemixParts parts, int frames, int sr) {
  final track = Float32List(2 * frames);
  if (parts.hits.isEmpty || parts.songRms <= 0) return track;
  final bus = Float32List(frames);
  var busFrom = frames;
  // A synth's own level, measured once per kind on a middle note.
  final own = <RemixKind, double>{};
  double ownRms(RemixKind k) => own[k] ??= () {
    final x = remixSynth(k, 330, 0.25, sr);
    return math.max(1e-6, _rms(x, 0, math.min(x.length, (0.25 * sr).round())));
  }();
  final sliceRms = [for (final s in parts.slices) math.max(1e-6, _rms(s.pcm))];
  final fin = (0.002 * sr).round(), fout = (0.008 * sr).round();
  for (final h in parts.hits) {
    final s0 = (h.t * sr).round();
    if (s0 >= frames || s0 < 0) continue;
    final level =
        parts.songRms * math.pow(10, remixPartDb(h.kind) / 20) * h.gain;
    final Float32List x;
    final double g;
    if (h.kind.synth) {
      x = remixSynth(
        h.kind,
        remixHz(h.midi, parts.cents),
        h.len,
        sr,
        tone: h.tone,
      );
      g = level / ownRms(h.kind);
    } else {
      final slice = parts.slices[h.slice];
      final want = (h.len * sr).round();
      Float32List y;
      switch (h.kind) {
        case RemixKind.deep:
          y = _repitch(slice.pcm, 0.5, want);
          _filter(y, [_Bq.highpass(200, sr), _Bq.lowpass(4000, sr)]);
        case RemixKind.high:
          y = _repitch(slice.pcm, 2, want);
        case RemixKind.melody:
          final ratio = slice.hz > 0 && h.midi > 0
              ? remixHz(h.midi, parts.cents) / slice.hz
              : 1.0;
          y = _repitch(slice.pcm, ratio, want);
        case RemixKind.swell:
          // The phrase's end, backwards.
          final n = math.min(want, slice.pcm.length);
          y = Float32List(n);
          for (var i = 0; i < n; i++) {
            y[i] = slice.pcm[slice.pcm.length - n + (n - 1 - i)] * (i / n);
          }
        case RemixKind.roll:
          y = Float32List.fromList(
            Float32List.sublistView(
              slice.pcm,
              0,
              math.min(want, slice.pcm.length),
            ),
          );
          // (A build's roll thins out as it speeds up: a high-pass from
          // 200 Hz up to 1200 Hz, set per hit.)
          if (h.tone < 1) {
            _filter(y, [
              _Bq.highpass(200 * math.pow(6, h.tone).toDouble(), sr),
            ]);
          }
        default:
          y = Float32List.fromList(
            Float32List.sublistView(
              slice.pcm,
              0,
              math.min(want, slice.pcm.length),
            ),
          );
          if (h.kind == RemixKind.echo) {
            _filter(y, [_Bq.highpass(300, sr), _Bq.lowpass(5000, sr)]);
          }
      }
      final a = math.min(fin, y.length ~/ 2), b = math.min(fout, y.length ~/ 2);
      for (var i = 0; i < a; i++) {
        y[i] *= i / a;
      }
      for (var i = 0; i < b; i++) {
        y[y.length - 1 - i] *= i / b;
      }
      x = y;
      g = level / sliceRms[h.slice];
    }
    final (wet, dry) = _send(h.kind);
    for (var i = 0; i < x.length; i++) {
      final j = s0 + i;
      if (j >= frames) break;
      final v = x[i] * g;
      if (dry > 0) {
        track[2 * j] += v * dry;
        track[2 * j + 1] += v * dry;
      }
      if (wet > 0) bus[j] += v * wet;
    }
    if (wet > 0 && s0 < busFrom) busFrom = s0;
  }
  if (busFrom < frames) {
    final right = Float32List.fromList(bus);
    _reverb(bus, busFrom, sr, 2.2, 0);
    _reverb(right, busFrom, sr, 2.2, 23);
    for (var i = busFrom; i < frames; i++) {
      track[2 * i] += bus[i];
      track[2 * i + 1] += right[i];
    }
  }
  for (var c = 0; c < 2; c++) {
    final h1 = _Bq.highpass(150, sr, 0.54), h2 = _Bq.highpass(150, sr, 1.31);
    for (var i = 0; i < frames; i++) {
      track[2 * i + c] = h2.run(h1.run(track[2 * i + c]));
    }
  }
  return track;
}

/// Plans and builds the remix parts of an edit and adds them to [music]
/// (see [planRemixParts], [buildRemixTrack]); returns how many hits play.
int addRemixParts(
  Float32List music,
  int sr,
  Analysis a,
  ZaagPlan plan,
  String style, {
  required int seed,
  double cents = 0,
}) {
  final parts = planRemixParts(
    music,
    sr,
    a,
    plan,
    style,
    seed: seed,
    cents: cents,
  );
  if (parts == null || parts.hits.isEmpty) return 0;
  final track = buildRemixTrack(parts, music.length ~/ 2, sr);
  for (var i = 0; i < music.length; i++) {
    music[i] += track[i];
  }
  return parts.hits.length;
}
