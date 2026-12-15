// Repetition Rebuild for the bass's notes: each note's pitch read, and the
// notes moved onto the song's grid, note by note.
//
// 1. Pitch: YIN (the cumulative mean normalised difference, de Cheveigné
//    and Kawahara 2002) on the bass stem, low-passed and decimated by 8
//    (to 5.5 kHz), 93 ms windows every 11.6 ms, 28-300 Hz, refined by a
//    parabola; a frame counts when its YIN dip is under 0.2.
// 2. Notes: runs of counted frames whose pitch stays within 40 cents of
//    the run's median, 70 ms or longer; a note's pitch is the median of
//    its second half (where it settles: a hard-dance bass note starts
//    high and falls, like a kick), its deviation the distance (cents) to
//    the nearest semitone of the grid.
// 3. Which move ([planBassShifts]): the bass as a whole decides. An AI
//    bass often sits off the rest of the song (Dream Club nightmares: its
//    notes 18 cents sharp of the synths' A440 for most of the song); then
//    every note off the grid moves onto it. A bass in tune (its median:
//    notes scattered around the grid are its playing) keeps its
//    slides and bends.
// 4. Moved: each moved note resampled at its shift, anchored at its
//    start (its attack stays to the sample), cross-faded back into the
//    original at its end ([shiftNotes]); everything else stays
//    bit-exact.

import 'dart:math' as math;
import 'dart:typed_data';

import 'clean_dsp.dart';
import 'clean_rebuild_events.dart' show RbFft, readVarying;

/// A note: its start and end (seconds), pitch (Hz) and deviation from the
/// A440 grid (cents, -50..50).
class RbNote {
  final double start, end, hz;
  double get midi => 69 + 12 * math.log(hz / 440) / math.ln2;
  double get cents => 100 * (midi - midi.roundToDouble());
  int get semitone => midi.round();

  /// The shift this note gets (cents; 0: none).
  double shift = 0;
  RbNote(this.start, this.end, this.hz);
}

/// The bass notes of [mono] at [sr] (see the top of this file).
List<RbNote> bassNotes(Float32List mono, int sr) {
  const dec = 8;
  final lp = filterMono(mono, [
    Biquad.lowpass(600, sr),
    Biquad.lowpass(600, sr),
    Biquad.lowpass(600, sr),
  ]);
  final m = lp.length ~/ dec;
  final y = Float64List(m);
  for (var i = 0; i < m; i++) {
    y[i] = lp[i * dec];
  }
  final dsr = sr / dec;
  const w = 512, hop = 64, fftN = 1024;
  final tauMin = (dsr / 300).floor(), tauMax = (dsr / 28).ceil();
  final fft = RbFft.of(fftN);
  final re = Float64List(fftN), im = Float64List(fftN);
  final frames = m > w + tauMax ? (m - w - tauMax) ~/ hop : 0;
  final f0 = Float64List(frames);
  // Energy floor: 40 dB under the loudest 2% of frames.
  final energy = Float64List(frames);
  for (var k = 0; k < frames; k++) {
    var e = 0.0;
    for (var i = k * hop; i < k * hop + w; i++) {
      e += y[i] * y[i];
    }
    energy[k] = e;
  }
  final top = frames > 0
      ? percentile([for (final e in energy) dbOf(e)], 0.98)
      : 0.0;
  final d = Float64List(tauMax + 1);
  for (var k = 0; k < frames; k++) {
    if (dbOf(energy[k]) < top - 40) continue;
    final s0 = k * hop;
    // r(tau) = sum x[i] x[i + tau], i < w: by FFT (the window and the
    // window plus tauMax).
    for (var i = 0; i < fftN; i++) {
      re[i] = i < w ? y[s0 + i] : 0;
      im[i] = i < w + tauMax ? y[s0 + i] : 0;
    }
    fft.run(re, im);
    // X = FFT(a), Y = FFT(b) from the one complex FFT; R = conj(X) Y.
    final cr = Float64List(fftN), ci = Float64List(fftN);
    for (var b = 0; b < fftN; b++) {
      final nb = (fftN - b) % fftN;
      final xr = 0.5 * (re[b] + re[nb]), xi = 0.5 * (im[b] - im[nb]);
      final yr = 0.5 * (im[b] + im[nb]), yi = 0.5 * (re[nb] - re[b]);
      cr[b] = xr * yr + xi * yi;
      ci[b] = xr * yi - xi * yr;
    }
    // Inverse FFT by conjugation.
    for (var b = 0; b < fftN; b++) {
      ci[b] = -ci[b];
    }
    fft.run(cr, ci);
    // d(tau) = e0 + e(tau) - 2 r(tau), e(tau): energy of the window at tau.
    var e0 = 0.0;
    for (var i = 0; i < w; i++) {
      e0 += y[s0 + i] * y[s0 + i];
    }
    var et = e0;
    d[0] = 0;
    var run = 0.0;
    var bestTau = -1;
    var bestV = 1.0;
    for (var tau = 1; tau <= tauMax; tau++) {
      et +=
          y[s0 + tau + w - 1] * y[s0 + tau + w - 1] -
          y[s0 + tau - 1] * y[s0 + tau - 1];
      final r = cr[tau] / fftN;
      d[tau] = e0 + et - 2 * r;
      run += d[tau];
      final cm = run > 0 ? d[tau] * tau / run : 1.0;
      d[tau] = cm;
    }
    // The first dip under 0.2 (then its bottom), else none.
    for (var tau = tauMin; tau < tauMax; tau++) {
      if (d[tau] < 0.2) {
        while (tau + 1 < tauMax && d[tau + 1] < d[tau]) {
          tau++;
        }
        bestTau = tau;
        bestV = d[tau];
        break;
      }
    }
    if (bestTau < 0 || bestV >= 0.2) continue;
    var t = bestTau.toDouble();
    final a = d[bestTau - 1], b = d[bestTau], c = d[bestTau + 1];
    final den = a - 2 * b + c;
    if (den > 0) t += (0.5 * (a - c) / den).clamp(-0.5, 0.5);
    f0[k] = dsr / t;
  }
  // 2. Notes.
  final notes = <RbNote>[];
  double cents(double hz) => 1200 * math.log(hz / 440) / math.ln2;
  var k = 0;
  final minFrames = (0.07 * dsr / hop).ceil();
  final frameSec = hop / dsr;
  final centre = w / 2 / dsr;
  while (k < frames) {
    if (f0[k] <= 0) {
      k++;
      continue;
    }
    final run = <double>[cents(f0[k])];
    var j = k + 1;
    while (j < frames && f0[j] > 0) {
      final c = cents(f0[j]);
      final med = percentile(run, 0.5);
      if ((c - med).abs() > 40) break;
      run.add(c);
      j++;
    }
    if (run.length >= minFrames) {
      // The note is where it settles: its second half (a hard-dance bass
      // note starts high and falls, like a kick).
      final med = percentile(run.sublist(run.length ~/ 2), 0.5);
      notes.add(
        RbNote(
          k * frameSec + centre - frameSec / 2,
          j * frameSec + centre - frameSec / 2,
          440 * math.pow(2, med / 1200).toDouble(),
        ),
      );
    }
    k = j;
  }
  return notes;
}

/// Which of [notes] to move onto the grid A440 + [ref] cents (sets their
/// [RbNote.shift]). The bass as a whole decides: when its notes' median
/// deviation is under [minCents] it is in tune and nothing moves (notes
/// scattered around a grid it sits on are the player's slides, bends and
/// vibrato: a chiptune or a pro bass reads that way; an AI bass's fault
/// is its whole sub sitting off). Otherwise every note 100 ms or longer
/// that is off by [minCents] or more moves onto the grid. Returns the
/// bass's median deviation (cents) and how many notes move.
///
/// [targetAt] (seconds to cents, optional): the grid at a note's middle
/// in place of [ref] (where the other parts play there: a section the
/// whole song bends in takes the bass along, not off it).
({double median, int moved}) planBassShifts(
  List<RbNote> notes, {
  double ref = 0,
  double minCents = 8,
  double Function(double sec)? targetAt,
}) {
  for (final n in notes) {
    n.shift = 0;
  }
  if (notes.length < 16) return (median: 0, moved: 0);
  final dev = [
    for (final n in notes)
      wrapCents(n.cents - (targetAt?.call((n.start + n.end) / 2) ?? ref)),
  ];
  final med = percentile(dev, 0.5);
  if (med.abs() < minCents) {
    return (median: med, moved: 0);
  }
  var moved = 0;
  for (var i = 0; i < notes.length; i++) {
    final n = notes[i];
    if (dev[i].abs() >= minCents && n.end - n.start >= 0.1) {
      n.shift = -dev[i];
      moved++;
    }
  }
  return (median: med, moved: moved);
}

/// [c] cents folded into -50..50.
double wrapCents(double c) {
  var v = c % 100;
  if (v > 50) v -= 100;
  if (v < -50) v += 100;
  return v;
}

/// [stereo] with each note of [notes] that has a shift moved by it, times
/// [amount]: the note read again at the rate of its shift (2^(cents/1200):
/// a resample, its formants move with it, under 3% for half a semitone),
/// anchored at its start so its attack stays where it was, to the sample;
/// it drifts by its length times the rate's difference from 1 (3 ms over
/// a 300 ms note at 18 cents), and is cross-faded back into the original
/// over 10 ms at its end. Each note starts afresh: nothing accumulates.
Float32List shiftNotes(
  Float32List stereo,
  int sr,
  List<RbNote> notes, {
  double amount = 1,
}) {
  if (amount <= 0) return stereo;
  final out = Float32List.fromList(stereo);
  final len = stereo.length ~/ 2;
  final fadeIn = (0.003 * sr).round(), fadeOut = (0.01 * sr).round();
  final sorted = [...notes]..sort((a, b) => a.start.compareTo(b.start));
  for (var q = 0; q < sorted.length; q++) {
    final nt = sorted[q];
    if (nt.shift == 0) continue;
    final rate = math.pow(2, amount * nt.shift / 1200).toDouble();
    // The pitch track places a note's start only to its window (some ms
    // off): the anchor is the attack found in the waveform around it.
    final s0 = attackBefore(stereo, sr, (nt.start * sr).round());
    final a = math.max(0, s0 - fadeIn);
    // Up to the note's end, not into the next note.
    var z = (nt.end * sr).round() + fadeOut;
    if (q + 1 < sorted.length) {
      z = math.min(z, (sorted[q + 1].start * sr).round() - fadeIn);
    }
    z = math.min(z, len);
    final l = z - a;
    if (l <= fadeIn + fadeOut) continue;
    final y = Float32List(2 * l);
    // Anchored at the attack: frame a + t reads s0 + (a + t - s0) x rate.
    readVarying(stereo, s0 + (a - s0) * rate, rate, l, y);
    for (var t = 0; t < l; t++) {
      var w = 1.0;
      if (t < fadeIn) w = 0.5 - 0.5 * math.cos(math.pi * t / fadeIn);
      final left = l - 1 - t;
      if (left < fadeOut) {
        w = math.min(w, 0.5 - 0.5 * math.cos(math.pi * left / fadeOut));
      }
      for (var ch = 0; ch < 2; ch++) {
        final j = 2 * (a + t) + ch;
        out[j] = stereo[j] + w * (y[2 * t + ch] - stereo[j]);
      }
    }
  }
  return out;
}

/// The attack of the note the pitch track starts at [at] (a frame of
/// interleaved [stereo]): of the 1 ms blocks from 60 ms before to 30 ms
/// after, the start of the one whose level jumps most over the 4 ms before
/// it; [at] when nothing jumps by 6 dB.
int attackBefore(Float32List stereo, int sr, int at) {
  final n = stereo.length ~/ 2;
  final blk = math.max(1, (0.001 * sr).round());
  final from = math.max(4 * blk, at - (0.06 * sr).round());
  final to = math.min(n - blk, at + (0.03 * sr).round());
  double level(int s) {
    var e = 1e-12;
    for (var i = s; i < s + blk; i++) {
      e +=
          stereo[2 * i] * stereo[2 * i] + stereo[2 * i + 1] * stereo[2 * i + 1];
    }
    return e;
  }

  var best = at;
  var bestJump = 4.0; // 6 dB in power
  for (var s = from; s < to; s += blk) {
    final before =
        (level(s - 4 * blk) +
            level(s - 3 * blk) +
            level(s - 2 * blk) +
            level(s - blk)) /
        4;
    final jump = level(s) / before;
    if (jump > bestJump) {
      bestJump = jump;
      best = s;
    }
  }
  return best;
}
