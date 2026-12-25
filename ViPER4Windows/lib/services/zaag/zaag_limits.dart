// How far the number settings go, in one place: the normal range (what the
// simple page and the sliders offer) and a wide one for who wants to go past
// it. Saved settings are read back within the wide one.

/// The normal range of a number setting and the wide one around it.
class ZaagRange {
  final double min, max, wideMin, wideMax;
  const ZaagRange(this.min, this.max, {double? wideMin, double? wideMax})
    : wideMin = wideMin ?? min,
      wideMax = wideMax ?? max;

  /// [v] inside the range ([wide]: the wide one). Not a number: its middle.
  double clamp(double v, {bool wide = false}) {
    final lo = wide ? wideMin : min, hi = wide ? wideMax : max;
    return v.isNaN ? (lo + hi) / 2 : v.clamp(lo, hi).toDouble();
  }

  /// Whether [v] is one of the normal values.
  bool isNormal(double v) => v >= min && v <= max;
}

/// The kick tempo, BPM. (Past it the song is stretched less far than inside
/// it, see chooseTempo: a song that can't reach the tempo comes as near as
/// still sounds like it.)
const kKickBpmRange = ZaagRange(90, 240, wideMin: 60, wideMax: 300);

/// The kicks' level against the song, dB (ZaagOptions.kickDb).
const kKickDbRange = ZaagRange(-9, 6, wideMin: -20, wideMax: 15);

/// The lift of the singing, dB (ZaagOptions.vocalDb). Under 0 the voice goes
/// further back than it is in the song.
const kVocalDbRange = ZaagRange(0, 9, wideMin: -12, wideMax: 15);

/// How far the singing goes over the kicks, dB (ZaagOptions.vocalAhead).
const kVocalAheadRange = ZaagRange(0, 9, wideMax: 15);

/// The percussion's level, dB (ZaagOptions.percDb). Over the normal range its
/// body gets louder, not its peaks.
const kPercDbRange = ZaagRange(-12, 6, wideMin: -24, wideMax: 12);

/// How far the song ducks under each kick (ZaagOptions.sidechain). Over 1
/// it can't go deeper: it stays silent for longer.
const kDuckRange = ZaagRange(0, 1, wideMax: 1.5);
