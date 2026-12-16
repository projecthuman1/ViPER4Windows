// Cleanify Studio's kick styles: on hard dance, the song's kick can be
// swapped for a fresh one synthesized for the song (the user's choice:
// "Clean classic" or "Hard / raw"; the default keeps the song's kick).
//
// The kick ([synthKick]) is built per hit, the way a hardstyle kick is
// made: a click, a punch whose pitch falls fast from a few hundred Hz onto
// the tail's note, and a long tonal tail on that note, all through a
// waveshaper that drives the head harder than the tail. Its "tok" (the
// knock of a hardstyle kick, around 600 Hz) is a band of the head lifted
// for its first tens of ms; its low mids (160-400 Hz) are scooped; the
// tail's highs are rolled off (a clean tail is a note, not a buzz). The
// voices ([KickVoice]) were fitted on the drums and bass stems of a pro
// classic hardstyle master (its kick read in a drop: a tok 8 dB under the
// sub, a tail that holds the note for most of the beat, its 160-400 Hz
// 11-15 dB under it); the raw voice drives the tail harder.
//
// The swap ([swapKicks]), on the drums and bass stems:
// 1. every hit's tail note: the original tail's pitch, read per hit,
//    moved to the nearest note of the song's scale (an AI kick's tail
//    often sits between notes: the tail is what keys the kick), then the
//    most common note of its neighbours (a bar keeps its note);
// 2. the old kick out, hit by hit, from its start to the next hit (a
//    spectral gain): under 120 Hz all of it (only the kick lives there in
//    hard dance), 120 Hz-2.5 kHz what the neighbouring hits have in
//    common at the same time after the hit (claps, hats and the rest
//    differ from hit to hit and stay);
// 3. the new kick at each hit's punch (where the old one starts on the
//    drums stem: an AI kick's punch is often a smear of up to 100 ms
//    before its tail; it goes from there, so nothing of it is left to
//    flam against the new one), its sweep landing on the note where the
//    old tail rose (at most 76 ms on), its level following the hit's (a
//    ghost or fill hit stays soft), its tail cut before the next.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_analysis.dart' show KickStyle;
import 'clean_dsp.dart';
import 'clean_spectral.dart' show stftSize, stftHop;
import 'clean_studio.dart' show stftPass, applyMidSide;

/// How a synthesized kick sounds (see the top of the file).
class KickVoice {
  final String name;

  /// The punch's pitch at its start over the tail's (Hz), and how fast it
  /// falls (ms, time constant); the click's start pitch and its fall.
  final double punchHz, punchMs, clickHz, clickMs;

  /// The waveshaper's drive over the head and over the tail; how long
  /// the head's drive lasts (ms); the asymmetry (even harmonics).
  final double headDrive, tailDrive, driveMs, asym;

  /// The tok: its band (Hz), lift (dB) and how long it lasts (ms).
  final double tokHz, tokDb, tokMs, tokQ;

  /// The low-mid scoop (dB at 250 Hz), the tail's low-pass (Hz, after the
  /// head), and the noise click's level (dB under the peak).
  final double scoopDb, tailLpHz, clickDb;

  /// The tail's level at the next hit (dB): it holds the note, easing.
  final double tailEndDb;

  /// The tail's slow glide onto its note: how far over it the tail starts
  /// (a share of its pitch) and when it lands (a share of the time to the
  /// next hit; a classic tail sinks a semitone or two over its first
  /// half, the "tooo-uu").
  final double glide, glideTo;

  const KickVoice({
    required this.name,
    required this.punchHz,
    required this.punchMs,
    required this.clickHz,
    required this.clickMs,
    required this.headDrive,
    required this.tailDrive,
    required this.driveMs,
    required this.asym,
    required this.tokHz,
    required this.tokDb,
    required this.tokMs,
    this.tokQ = 1.4,
    required this.scoopDb,
    required this.tailLpHz,
    required this.clickDb,
    required this.tailEndDb,
    this.glide = 0,
    this.glideTo = 0.55,
  });

  /// Clean classic: a clear tok, a punchy body, a long clean tonal tail.
  static const classic = KickVoice(
    name: 'clean classic',
    punchHz: 105,
    punchMs: 7,
    clickHz: 580,
    clickMs: 0.6,
    headDrive: 30,
    tailDrive: 8.4,
    driveMs: 65,
    asym: 0.1,
    tokHz: 600,
    tokDb: 15.5,
    tokMs: 25,
    tokQ: 4,
    scoopDb: -6.7,
    tailLpHz: 8000,
    clickDb: -22,
    tailEndDb: -1,
    glide: 0.12,
    glideTo: 0.45,
  );

  /// Hard / raw: a harder, distorted kick (its tail driven into grit,
  /// its punch lower and longer).
  static const raw = KickVoice(
    name: 'hard raw',
    punchHz: 120,
    punchMs: 8,
    clickHz: 900,
    clickMs: 0.75,
    headDrive: 45,
    tailDrive: 18,
    driveMs: 70,
    asym: 0.3,
    tokHz: 520,
    tokDb: 12,
    tokMs: 45,
    tokQ: 2,
    scoopDb: -3,
    tailLpHz: 6000,
    clickDb: -20,
    tailEndDb: -2,
    glide: 0.06,
    glideTo: 0.4,
  );

  static KickVoice? of(KickStyle s) => switch (s) {
    KickStyle.auto => null,
    KickStyle.classic => classic,
    KickStyle.raw => raw,
  };
}

/// The note (Hz) a kick's tail plays for [pitchClass] (0 = C), in the
/// octave a hardstyle tail sits in (36.5-73 Hz), at [cents] off A440.
double tailHzOf(int pitchClass, [double cents = 0]) {
  // C1 = 32.70 Hz (MIDI 24).
  var midi = 24 + pitchClass + cents / 100;
  var hz = 440 * math.pow(2, (midi - 69) / 12).toDouble();
  while (hz < 36.5) {
    hz *= 2;
    midi += 12;
  }
  while (hz >= 73) {
    hz /= 2;
  }
  return hz;
}

/// One kick of [voice] (mono, peak 1) at [sr]: its tail on [tailHz], [len]
/// frames long (it fades out over its last 12 ms); its punch lands on the
/// note after [landMs] (at least the voice's own, 4 punch time
/// constants).
Float32List synthKick(
  int sr,
  double tailHz,
  int len,
  KickVoice voice, {
  double landMs = 0,
}) {
  final out = Float32List(math.max(0, len));
  if (len <= 0) return out;
  final v = voice;
  final ms = sr / 1000;
  // 1. The tone: a sine whose pitch falls from the click to the punch to
  // the tail's note, through the waveshaper.
  var phase = 0.0;
  final tc = v.clickMs * ms, td = v.driveMs * ms;
  final tp = math.max(v.punchMs, landMs / 4) * ms;
  final norm = _tanhNorm;
  // The tail eases to [tailEndDb] at its end (exponentially).
  final endGain = fromDb(v.tailEndDb);
  final decay = math.log(endGain) / math.max(1, len);
  // The sweeps reach the note exactly (at 4 time constants), so the tail
  // is on it from there on.
  double fall(int i, double t) {
    if (i >= 4 * t) return 0;
    const e4 = 0.018315638888734179; // exp(-4)
    return (math.exp(-i / t) - e4) / (1 - e4);
  }

  final tg = v.glideTo * len / 4;
  for (var i = 0; i < len; i++) {
    final f =
        tailHz * (1 + v.glide * fall(i, tg)) +
        v.punchHz * fall(i, tp) +
        (v.clickHz - v.punchHz) * fall(i, tc);
    phase += 2 * math.pi * f / sr;
    final drive = v.tailDrive + (v.headDrive - v.tailDrive) * math.exp(-i / td);
    final s = math.sin(phase);
    final y = norm(drive * (s + v.asym)) - norm(drive * v.asym);
    out[i] = y * math.exp(decay * i);
  }
  // 2. The tok: the head's band around [tokHz] lifted, fading out.
  final bp = filterMono(out, [Biquad.bandpass(v.tokHz, sr, v.tokQ)]);
  final tokA = fromDb(v.tokDb) - 1, tt = v.tokMs * ms;
  for (var i = 0; i < len; i++) {
    out[i] += tokA * math.exp(-i / tt) * bp[i];
  }
  // 3. The tail's highs rolled off after the head (a cross-fade from the
  // full band to the low-passed one over ~40 ms).
  final lp = filterMono(out, [
    Biquad.lowpass(v.tailLpHz, sr),
    Biquad.lowpass(v.tailLpHz, sr),
  ]);
  final th = 25 * ms;
  for (var i = 0; i < len; i++) {
    final w = math.exp(-i / th);
    out[i] = lp[i] + w * (out[i] - lp[i]);
  }
  // 4. The low-mid scoop and the infrasonic out (the asymmetry's DC).
  final y = filterMono(out, [
    Biquad.peaking(250, v.scoopDb, sr, 0.9),
    Biquad.highpass(28, sr),
    Biquad.highpass(28, sr),
  ]);
  // 5. The click: a short burst of high noise (a fixed seed: every hit the
  // same).
  final rnd = math.Random(7);
  final cl = Float32List(math.min(len, (4 * ms).round()));
  for (var i = 0; i < cl.length; i++) {
    cl[i] = (rnd.nextDouble() * 2 - 1) * math.exp(-i / (0.8 * ms));
  }
  final clh = filterMono(cl, [
    Biquad.highpass(3000, sr),
    Biquad.highpass(3000, sr),
  ]);
  var pk = 0.0;
  for (final s in y) {
    pk = math.max(pk, s.abs());
  }
  final ca = fromDb(v.clickDb) * pk / 0.5;
  for (var i = 0; i < clh.length; i++) {
    y[i] += ca * clh[i];
  }
  // 6. A 0.3 ms fade in, 12 ms out; peak 1.
  final fin = math.max(1, (0.3 * ms).round());
  final fout = math.min(len, (12 * ms).round());
  for (var i = 0; i < fin && i < len; i++) {
    y[i] *= i / fin;
  }
  for (var i = 0; i < fout; i++) {
    y[len - 1 - i] *= 0.5 - 0.5 * math.cos(math.pi * i / fout);
  }
  pk = 0;
  for (final s in y) {
    pk = math.max(pk, s.abs());
  }
  if (pk > 0) {
    // Peak 1, through a soft clipper (as a mastered kick is: its few head
    // peaks over the tail come down, so it sits as loud in a master).
    const c = 2.0;
    final tc = _tanhNorm(c);
    for (var i = 0; i < len; i++) {
      y[i] = _tanhNorm(c * y[i] / pk) / tc;
    }
  }
  return y;
}

double _tanhNorm(double x) {
  if (x > 20) return 1;
  if (x < -20) return -1;
  final e = math.exp(2 * x);
  return (e - 1) / (e + 1);
}

/// The pitch classes of the scale of [root] ([minor]: natural minor).
List<int> scaleOf(int root, bool minor) => [
  for (final s
      in minor ? const [0, 2, 3, 5, 7, 8, 10] : const [0, 2, 4, 5, 7, 9, 11])
    (root + s) % 12,
];

/// The note of [scale] nearest [midi] (a pitch, fractional MIDI), as a
/// pitch class.
int nearestInScale(double midi, List<int> scale) {
  var best = scale.first, bestD = double.infinity;
  for (var n = midi.floor() - 2; n <= midi.ceil() + 2; n++) {
    if (!scale.contains((n % 12 + 12) % 12)) continue;
    final d = (midi - n).abs();
    if (d < bestD) {
      bestD = d;
      best = (n % 12 + 12) % 12;
    }
  }
  return best;
}

/// Per hit, the pitch class its new tail plays: [read] (the original
/// tail's pitch class per hit, null where it did not ring) smoothed (the
/// most common of the hit and its two neighbours each side; a tie keeps
/// the hit's own), the gaps filled from the nearest hit read, all [root]
/// when none was.
List<int> tailNotes(List<int?> read, int root) {
  final n = read.length;
  final out = List<int>.filled(n, root);
  if (!read.any((p) => p != null)) return out;
  for (var q = 0; q < n; q++) {
    final count = List<int>.filled(12, 0);
    for (var j = math.max(0, q - 2); j <= math.min(n - 1, q + 2); j++) {
      final p = read[j];
      if (p != null) count[p]++;
    }
    var best = -1;
    for (var p = 0; p < 12; p++) {
      if (count[p] == 0) continue;
      if (best < 0 ||
          count[p] > count[best] ||
          (count[p] == count[best] && p == read[q])) {
        best = p;
      }
    }
    if (best >= 0) {
      out[q] = best;
      continue;
    }
    // None around: the nearest hit read.
    for (var d = 3; d < n; d++) {
      final a = q - d >= 0 ? read[q - d] : null;
      final b = q + d < n ? read[q + d] : null;
      if (a != null || b != null) {
        out[q] = (a ?? b)!;
        break;
      }
    }
  }
  return out;
}

/// What [swapKicks] did.
class KickSwapResult {
  /// Hits swapped, of [hits]; their starts (sample frames).
  final int swapped, hits;
  final List<int> onsets;

  /// Per swapped hit: the new tail's note (Hz).
  final List<double> tailHz;

  /// The tails' notes used (pitch classes, most used first).
  final List<int> notes;
  const KickSwapResult(
    this.swapped,
    this.hits,
    this.onsets,
    this.tailHz,
    this.notes,
  );
  static const none = KickSwapResult(0, 0, [], [], []);
}

/// The original kick in [drums] and [bass] (interleaved stereo at [sr],
/// changed in place) at [starts] (where each hit starts, see kickStarts;
/// at [bpm]) swapped for [voice]'s, its tails on the notes of the song's
/// scale ([keyRoot], [minor]) at [tuneCents] off A440. [depth]: the share
/// of the old kick taken out (0..1); [readTail] reads a hit's tail pitch
/// (Hz, null: none; given the drums and bass from the hit's start to the
/// next hit and the beat in s); [levelDb]: how much the new kick may sit
/// over the old one (its low end and its peak). See the top of the file.
KickSwapResult swapKicks(
  Float32List drums,
  Float32List bass,
  int sr,
  List<int> starts,
  double bpm,
  KickVoice voice, {
  required int keyRoot,
  required bool minor,
  required double? Function(Float32List seg, double beatSec) readTail,
  double tuneCents = 0,
  double depth = 0.95,
  double levelDb = 0,
  void Function(String)? log,
}) {
  final n = drums.length ~/ 2;
  if (starts.length < 8 || bpm <= 0 || n == 0) return KickSwapResult.none;
  final beat = 60 / bpm;
  final beatF = (beat * sr).round();
  final ms = sr / 1000;
  // The hits, in order, none closer than 0.4 beats to the one before.
  final lows = <int>[];
  for (final s in [...starts]..sort()) {
    if (s < 0 || s >= n) continue;
    if (lows.isNotEmpty && s - lows.last < 0.4 * beatF) continue;
    lows.add(s);
  }
  if (lows.length < 8) return KickSwapResult.none;
  // Each kick from its punch (on the drums stem, before its low end
  // rises: see [punchStarts]); the new kick's sweep lands on its note
  // where the old one's tail rose (the song's groove kept), at most
  // 76 ms on (a classic sweep: the pro reference's lands 74 ms after its
  // punch).
  final punch = punchStarts(drums, sr, lows, bpm);
  final hits = <int>[];
  final lead = <int>[];
  for (var q = 0; q < lows.length; q++) {
    final l = (lows[q] - punch[q]).clamp(0, (0.12 * sr).round());
    final p = lows[q] - l;
    if (p < 0 || (hits.isNotEmpty && p - hits.last < 0.4 * beatF)) continue;
    hits.add(p);
    lead.add(l);
  }
  if (hits.length < 8) return KickSwapResult.none;
  final h = hits.length;
  // Each hit's span: to the next hit (2 ms before it), at most a beat
  // and a quarter (a hit before a gap: a beat).
  final ends = <int>[
    for (var q = 0; q < h; q++)
      () {
        final next = q + 1 < h ? hits[q + 1] : n;
        final gap = next - hits[q];
        final most = gap > 1.5 * beatF ? beatF : (1.25 * beatF).round();
        return math.min<int>(
          n,
          hits[q] + math.min<int>(gap - (2 * ms).round(), most),
        );
      }(),
  ];
  final both = Float32List(drums.length);
  for (var i = 0; i < both.length; i++) {
    both[i] = drums[i] + bass[i];
  }
  // 1. The tails' notes.
  final scale = scaleOf(keyRoot, minor);
  final read = <int?>[
    for (var q = 0; q < h; q++)
      () {
        final t0 = hits[q];
        if (ends[q] - t0 < 0.2 * sr) return null;
        final hz = readTail(
          Float32List.sublistView(both, 2 * t0, 2 * ends[q]),
          beat,
        );
        if (hz == null || hz < 25 || hz > 200) return null;
        final midi = 69 + 12 * math.log(hz / 440) / math.ln2 - tuneCents / 100;
        return nearestInScale(midi, scale);
      }(),
  ];
  final notes = tailNotes(read, keyRoot);
  // 2. The level each hit gets: its low end (30-120 Hz) over the first
  // 120 ms of its tail, against its neighbours' (a hit may be as soft as it is, down
  // to a third of them, never louder than them).
  final low = filterMono(monoOf(both), [
    Biquad.highpass(30, sr),
    Biquad.lowpass(120, sr),
    Biquad.lowpass(120, sr),
  ]);
  final win = (0.12 * sr).round();
  final lvl = [
    for (var q = 0; q < h; q++)
      () {
        var s = 0.0;
        final a = hits[q] + lead[q];
        for (var i = a; i < math.min(n, a + win); i++) {
          s += low[i] * low[i];
        }
        return math.sqrt(s / win);
      }(),
  ];
  // Its peak (from its punch to 60 ms after its tail rose): the new kick
  // goes no higher than it by more than [levelDb] and 4 dB (its punch is a
  // sharp one where the old was a smear; any louder would only be limited
  // back by the master).
  final peakRoom = fromDb(4);
  final head = (0.06 * sr).round();
  final peak = [
    for (var q = 0; q < h; q++)
      () {
        var p = 0.0;
        final b = math.min(n, hits[q] + lead[q] + head);
        for (var i = 2 * hits[q]; i < 2 * b; i++) {
          p = math.max(p, both[i].abs());
        }
        return p;
      }(),
  ];
  // 3. The old kick out (see the top).
  final keep = 1 - depth;
  _removeKick(drums, sr, hits, ends, keep);
  _removeKick(bass, sr, hits, ends, keep);
  // 4. The new kicks.
  final cache = <String, ({Float32List k, double level, double peak})>{};
  final used = List<int>.filled(12, 0);
  final tails = <double>[];
  final gain = fromDb(levelDb);
  final capDb = <double>[];
  for (var q = 0; q < h; q++) {
    final len = ends[q] - hits[q];
    if (len < 0.05 * sr) continue;
    final hz = tailHzOf(notes[q], tuneCents);
    final land = (lead[q] / ms / 4).round().clamp(0, 19) * 4.0;
    final key = '${notes[q]}:${(len / 64).round()}:$land';
    final kk = cache.putIfAbsent(key, () {
      final k = synthKick(sr, hz, len, voice, landMs: land);
      final kl = filterMono(k, [
        Biquad.highpass(30, sr),
        Biquad.lowpass(120, sr),
        Biquad.lowpass(120, sr),
      ]);
      var s = 0.0;
      // Its low end from where it lands, its peak up to 60 ms on (as the
      // old one's are read from where its tail rose).
      final at = (land * ms).round();
      for (var i = at; i < math.min(at + win, kl.length); i++) {
        s += kl[i] * kl[i];
      }
      var pk = 0.0;
      for (var i = 0; i < math.min(at + head, k.length); i++) {
        pk = math.max(pk, k[i].abs());
      }
      return (k: k, level: math.sqrt(s / win), peak: pk);
    });
    final around = [
      for (var j = math.max(0, q - 4); j <= math.min(h - 1, q + 4); j++) lvl[j],
    ]..sort();
    final med = around[around.length ~/ 2];
    final target = med * (lvl[q] / math.max(1e-9, med)).clamp(0.33, 1.0);
    if (kk.level <= 0 || kk.peak <= 0 || target <= 0) continue;
    final g = gain * math.min(target / kk.level, peakRoom * peak[q] / kk.peak);
    capDb.add(
      20 *
          math.log(kk.level / target * peakRoom * peak[q] / kk.peak) /
          math.ln10,
    );
    final o = hits[q];
    for (var i = 0; i < kk.k.length && o + i < n; i++) {
      final v = g * kk.k[i];
      drums[2 * (o + i)] += v;
      drums[2 * (o + i) + 1] += v;
    }
    used[notes[q]]++;
    tails.add(hz);
  }
  final order = [
    for (var p = 0; p < 12; p++)
      if (used[p] > 0) p,
  ]..sort((a, b) => used[b].compareTo(used[a]));
  log?.call(
    'kick swap: ${tails.length}/$h hits, ${voice.name}, tails read on '
    '${read.where((r) => r != null).length}, notes $order, punch to tail '
    '${(([...lead]..sort())[lead.length ~/ 2] / ms).round()} ms, peak room '
    '${capDb.isEmpty ? 0 : (([...capDb]..sort())[capDb.length ~/ 2]).toStringAsFixed(1)} dB',
  );
  return KickSwapResult(tails.length, h, hits, tails, order);
}

/// The old kick out of [x] (a stem, interleaved stereo at [sr], in place)
/// over each hit's span [hits[q], ends[q]): under 120 Hz down to [keep]
/// (all of it but that, tapered to 150 Hz), 150 Hz-2.5 kHz what the hit
/// shares with its neighbours (each bin's magnitude, frame by frame after
/// the hit: the median of the four hits each side and its own) taken off
/// its magnitude, down to [keep] at most; spans fade in over the 6 ms
/// before the hit.
void _removeKick(
  Float32List x,
  int sr,
  List<int> hits,
  List<int> ends,
  double keep,
) {
  final n = x.length ~/ 2;
  final binHz = sr / stftSize;
  final topBin = (2500 / binHz).ceil();
  final bins = stftSize ~/ 2 + 1;
  final h = hits.length;
  final pre = (0.006 * sr).round();
  // Frames per hit: where each frame's centre falls (frame k is centred
  // on k * hop).
  int firstFrame(int q) => ((hits[q] - pre) / stftHop).ceil();
  int lastFrame(int q) => ((ends[q] - 1) / stftHop).floor();
  final maxJ = [
    for (var q = 0; q < h; q++) math.max(0, lastFrame(q) - firstFrame(q) + 1),
  ].fold(0, math.max);
  if (maxJ == 0) return;
  // The magnitudes over the spans (bins under 2.5 kHz).
  final mag = List.generate(h, (_) => Float32List(maxJ * topBin));
  final stft = Stft(stftSize);
  final f = StftFrame(bins);
  for (var q = 0; q < h; q++) {
    final k0 = firstFrame(q), k1 = lastFrame(q);
    for (var k = k0; k <= k1; k++) {
      stft.analyse(x, k, f);
      final j = k - k0;
      for (var b = 0; b < topBin; b++) {
        mag[q][j * topBin + b] = math.sqrt(f.power(b));
      }
    }
  }
  // Which hit each frame belongs to.
  final frames = stft.frameCount(n);
  final owner = Int32List(frames + 1)..fillRange(0, frames + 1, -1);
  for (var q = 0; q < h; q++) {
    for (
      var k = math.max(0, firstFrame(q));
      k <= lastFrame(q) && k < frames;
      k++
    ) {
      owner[k] = q;
    }
  }
  final gain = Float64List(bins);
  final tmp = <double>[];
  final y = stftPass(x, 0, (k, fr, _) {
    final q = k >= 0 && k < frames ? owner[k] : -1;
    if (q < 0) return;
    final j = k - firstFrame(q);
    // A frame centred in the 6 ms before the hit: half way.
    final w = k * stftHop < hits[q] ? 0.5 : 1.0;
    for (var b = 0; b < bins; b++) {
      final hz = b * binHz;
      double g;
      if (hz < 120) {
        g = keep;
      } else if (hz < 150) {
        final t = (hz - 120) / 30;
        g = keep + (1 - keep) * t;
      } else {
        g = 1;
      }
      if (b < topBin && hz >= 120) {
        tmp.clear();
        for (var r = math.max(0, q - 4); r <= math.min(h - 1, q + 4); r++) {
          if (j < maxJ && firstFrame(r) + j <= lastFrame(r)) {
            tmp.add(mag[r][j * topBin + b]);
          }
        }
        if (tmp.length >= 3) {
          tmp.sort();
          final common = tmp[tmp.length ~/ 2];
          final m = mag[q][j * topBin + b];
          final sub = m > 0 ? math.max(keep, 1 - common / m) : 1.0;
          // Over 2 kHz the subtraction tapers out.
          final t = hz < 2000 ? 1.0 : (2500 - hz) / 500;
          g = math.min(g, 1 - t * (1 - sub));
        }
      }
      gain[b] = 1 - w * (1 - g);
    }
    applyMidSide(fr, gain, gain);
  });
  x.setAll(0, y);
}

/// Where each kick really starts: its punch on [drums] (interleaved
/// stereo at [sr]), before each of [hits] (from kickStarts, where the low
/// end rises: on a hard-dance kick that is its tail, which the stem model
/// puts in the bass stem, 50-110 ms after the punch it puts in the drums
/// stem). The drums' 50 Hz-2 kHz energy (2 ms windows, 0.5 ms steps)
/// averaged over the hits from 0.45 beats (at most 180 ms) before them to
/// 20 ms after: where it first rises a quarter of the way from its least
/// before its peak to the peak is the punch's offset; each hit then where
/// its own energy rises the same way within 8 ms of it.
List<int> punchStarts(Float32List drums, int sr, List<int> hits, double bpm) {
  if (hits.isEmpty || bpm <= 0) return [...hits];
  final m = filterMono(monoOf(drums), [
    Biquad.highpass(50, sr),
    Biquad.lowpass(2000, sr),
  ]);
  final n = m.length;
  final cum = Float64List(n + 1);
  for (var i = 0; i < n; i++) {
    cum[i + 1] = cum[i] + m[i] * m[i];
  }
  final half = (0.001 * sr).round();
  double e(int c) {
    final a = (c - half).clamp(0, n), b = (c + half).clamp(0, n);
    return cum[b] - cum[a];
  }

  final step = math.max(1, (0.0005 * sr).round());
  final before = math.min(0.45 * 60 / bpm, 0.18);
  final from = -(before * sr).round(), to = (0.02 * sr).round();
  final steps = (to - from) ~/ step;
  final avg = Float64List(steps);
  for (final h in hits) {
    for (var s = 0; s < steps; s++) {
      avg[s] += e(h + from + s * step);
    }
  }
  int rise(List<double> env, int lo, int hi) {
    var pi = lo;
    for (var i = lo; i < hi; i++) {
      if (env[i] > env[pi]) pi = i;
    }
    var mn = env[pi], mi = lo;
    for (var i = lo; i < pi; i++) {
      if (env[i] < mn) {
        mn = env[i];
        mi = i;
      }
    }
    for (var i = mi; i <= pi; i++) {
      if (env[i] >= mn + 0.25 * (env[pi] - mn)) return i;
    }
    return pi;
  }

  final g = from + rise(avg, 0, steps) * step;
  final w = (0.008 * sr).round();
  return [
    for (final h in hits)
      () {
        // This hit's own rise, within 8 ms of the average's (searched
        // from 12 ms before to 8 ms after it, the peak within that).
        final env = <double>[
          for (
            var c = h + g - w - (0.004 * sr).round();
            c <= h + g + w;
            c += step
          )
            e(c),
        ];
        final r = rise(env, 0, env.length);
        return h + g - w - (0.004 * sr).round() + r * step;
      }(),
  ];
}
