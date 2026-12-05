import 'dart:math' as math;

import 'package:viper4windows/models/viper_state.dart';

/// Filter types, same numbers as the driver (ParametricEQ.h).
abstract final class PeqType {
  static const peak = 0;
  static const lowShelf = 1;
  static const highShelf = 2;
  static const lowPass = 3; // high cut
  static const highPass = 4; // low cut
  static const notch = 5;

  static const names = {
    peak: 'Peak',
    lowShelf: 'Low shelf',
    highShelf: 'High shelf',
    lowPass: 'High cut',
    highPass: 'Low cut',
    notch: 'Notch',
  };

  /// Types where the gain matters.
  static bool hasGain(int t) => t == peak || t == lowShelf || t == highShelf;
}

/// What was read from an Equalizer APO config (or an AutoEq file).
class PeqImport {
  double preamp = 0;
  final List<PeqBand> bands = [];

  /// A "GraphicEQ:" line, if there was one (for the graphic EQ).
  String? graphicEq;

  /// Lines we understood but could not apply exactly, shown to the user.
  final List<String> notes = [];

  bool get isEmpty => bands.isEmpty && graphicEq == null && preamp == 0;
}

/// Reads Equalizer APO's config.txt syntax:
///   Preamp: -6.2 dB
///   Filter 1: ON PK Fc 105 Hz Gain 2.4 dB Q 0.70
///   Filter: ON LSC Fc 105 Hz Gain 5.0 dB Q 0.70
///   Filter: ON HP Fc 30 Hz
///   GraphicEQ: 20 -1.2; 21 -1.1; ...
PeqImport parseEqualizerApo(String text) {
  final out = PeqImport();
  final filterRe = RegExp(
    r'^Filter\s*\d*\s*:\s*(ON|OFF)\s+([A-Z]+)(?:\s+(\d+)\s*dB)?\s*(.*)$',
    caseSensitive: false,
  );
  double? num(String rest, String key) {
    final m = RegExp(
      '$key\\s+(-?[0-9]+(?:[.,][0-9]+)?)',
      caseSensitive: false,
    ).firstMatch(rest);
    return m == null ? null : double.tryParse(m.group(1)!.replaceAll(',', '.'));
  }

  var channelWarned = false;
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final lower = line.toLowerCase();

    if (lower.startsWith('preamp:')) {
      final m = RegExp(r'(-?[0-9]+(?:[.,][0-9]+)?)').firstMatch(line);
      if (m != null) {
        out.preamp += double.parse(m.group(1)!.replaceAll(',', '.'));
      }
      continue;
    }
    if (lower.startsWith('graphiceq:')) {
      out.graphicEq = line;
      continue;
    }
    if (lower.startsWith('channel:')) {
      if (!lower.contains('all') && !channelWarned) {
        channelWarned = true;
        out.notes.add(
          'The config has filters for single channels; they are applied to '
          'both channels.',
        );
      }
      continue;
    }

    final m = filterRe.firstMatch(line);
    if (m == null) continue;
    if (m.group(1)!.toUpperCase() == 'OFF') continue;
    final kind = m.group(2)!.toUpperCase();
    final rest = m.group(4) ?? '';
    final fc = num(rest, 'Fc');
    if (fc == null) continue;
    final gain = num(rest, 'Gain') ?? 0;
    final q = num(rest, 'Q');
    final bw = num(rest, 'BW Oct');

    int? type;
    double qv = q ?? 0.707;
    switch (kind) {
      case 'PK':
      case 'PEQ':
      case 'MODAL':
        type = PeqType.peak;
        if (q == null && bw != null) {
          // Bandwidth in octaves -> Q.
          final p = math.pow(2, bw).toDouble();
          qv = math.sqrt(p) / (p - 1);
        } else {
          qv = q ?? 1.0;
        }
      case 'LS':
      case 'LSC':
      case 'LSQ':
        type = PeqType.lowShelf;
        if (kind == 'LS') {
          out.notes.add(
            'A "LS" shelf (corner frequency) was imported as a centre-'
            'frequency shelf; the curve may be slightly shifted.',
          );
        }
      case 'HS':
      case 'HSC':
      case 'HSQ':
        type = PeqType.highShelf;
        if (kind == 'HS') {
          out.notes.add(
            'A "HS" shelf (corner frequency) was imported as a centre-'
            'frequency shelf; the curve may be slightly shifted.',
          );
        }
      case 'LP':
      case 'LPQ':
        type = PeqType.lowPass;
      case 'HP':
      case 'HPQ':
        type = PeqType.highPass;
      case 'NO':
        type = PeqType.notch;
        qv = q ?? 30;
      default:
        out.notes.add('Skipped unsupported filter type "$kind".');
    }
    if (type == null) continue;
    if (out.bands.length >= ParametricEqState.capacity) {
      out.notes.add(
        'Only the first ${ParametricEqState.capacity} filters were imported.',
      );
      break;
    }
    out.bands.add(
      PeqBand(
        type: type,
        freq: fc.clamp(10, 24000).toDouble(),
        q: qv.clamp(0.05, 50).toDouble(),
        gain: gain.clamp(-30, 30).toDouble(),
      ),
    );
  }
  out.preamp = out.preamp.clamp(-40, 20).toDouble();
  // Keep notes unique (the shelf note can repeat).
  final seen = <String>{};
  out.notes.retainWhere(seen.add);
  return out;
}

/// Magnitude response of the EQ in dB at [freq] (same filters as the driver).
double peqResponseDb(
  List<PeqBand> bands,
  double preamp,
  double freq, {
  double fs = 48000,
}) {
  var db = preamp;
  for (final b in bands) {
    db += _bandDb(b, freq, fs);
  }
  return db;
}

double _bandDb(PeqBand b, double freq, double fs) {
  if (PeqType.hasGain(b.type) && b.gain.abs() < 0.01) return 0;
  final f0 = b.freq.clamp(10, fs * 0.49);
  final q = b.q.clamp(0.05, 50);
  final a = math.pow(10, b.gain / 40).toDouble();
  final w0 = 2 * math.pi * f0 / fs;
  final cw = math.cos(w0), sw = math.sin(w0);
  final al = sw / (2 * q);
  double b0, b1, b2, a0, a1, a2;
  switch (b.type) {
    case PeqType.lowShelf:
      final sa = 2 * math.sqrt(a) * al;
      b0 = a * ((a + 1) - (a - 1) * cw + sa);
      b1 = 2 * a * ((a - 1) - (a + 1) * cw);
      b2 = a * ((a + 1) - (a - 1) * cw - sa);
      a0 = (a + 1) + (a - 1) * cw + sa;
      a1 = -2 * ((a - 1) + (a + 1) * cw);
      a2 = (a + 1) + (a - 1) * cw - sa;
    case PeqType.highShelf:
      final sa = 2 * math.sqrt(a) * al;
      b0 = a * ((a + 1) + (a - 1) * cw + sa);
      b1 = -2 * a * ((a - 1) + (a + 1) * cw);
      b2 = a * ((a + 1) + (a - 1) * cw - sa);
      a0 = (a + 1) - (a - 1) * cw + sa;
      a1 = 2 * ((a - 1) - (a + 1) * cw);
      a2 = (a + 1) - (a - 1) * cw - sa;
    case PeqType.lowPass:
      b0 = (1 - cw) / 2;
      b1 = 1 - cw;
      b2 = (1 - cw) / 2;
      a0 = 1 + al;
      a1 = -2 * cw;
      a2 = 1 - al;
    case PeqType.highPass:
      b0 = (1 + cw) / 2;
      b1 = -(1 + cw);
      b2 = (1 + cw) / 2;
      a0 = 1 + al;
      a1 = -2 * cw;
      a2 = 1 - al;
    case PeqType.notch:
      b0 = 1;
      b1 = -2 * cw;
      b2 = 1;
      a0 = 1 + al;
      a1 = -2 * cw;
      a2 = 1 - al;
    default:
      b0 = 1 + al * a;
      b1 = -2 * cw;
      b2 = 1 - al * a;
      a0 = 1 + al / a;
      a1 = -2 * cw;
      a2 = 1 - al / a;
  }
  // |H(e^jw)| at the requested frequency.
  final w = 2 * math.pi * freq / fs;
  final c1 = math.cos(w), s1 = math.sin(w);
  final c2 = math.cos(2 * w), s2 = math.sin(2 * w);
  final nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2);
  final dr = a0 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2);
  final mag2 = (nr * nr + ni * ni) / (dr * dr + di * di);
  return 10 * math.log(math.max(mag2, 1e-12)) / math.ln10;
}

/// Writes the EQ in Equalizer APO syntax (for export / sharing).
String toEqualizerApo(double preamp, List<PeqBand> bands) {
  const kinds = {
    PeqType.peak: 'PK',
    PeqType.lowShelf: 'LSC',
    PeqType.highShelf: 'HSC',
    PeqType.lowPass: 'LPQ',
    PeqType.highPass: 'HPQ',
    PeqType.notch: 'NO',
  };
  final sb = StringBuffer('Preamp: ${preamp.toStringAsFixed(1)} dB\n');
  for (var i = 0; i < bands.length; i++) {
    final b = bands[i];
    sb.write('Filter ${i + 1}: ON ${kinds[b.type]} Fc ${b.freq.round()} Hz');
    if (PeqType.hasGain(b.type)) {
      sb.write(' Gain ${b.gain.toStringAsFixed(1)} dB');
    }
    sb.write(' Q ${b.q.toStringAsFixed(2)}\n');
  }
  return sb.toString();
}
