// Zaagify's percussion layer: a dembow snare (and, with full percussion,
// rim, shaker and conga fills) between the kicks.
//
// STAND-IN (WP-S): only the option and the take's percussion script that
// the structure randomizer draws. The synthesis, the planner's hits and
// the render come with the percussion work package, which replaces this
// file.

/// The percussion layer of a style.
enum Percussion {
  off('Off'),
  dembow('Dembow snare between the kicks'),
  full('Dembow snare + rim, shaker and conga fills');

  final String label;
  const Percussion(this.label);
}

/// One part's percussion choices for a take (see [PartScript.perc]): how
/// many bars of snare lead into the first drop, a snare tease at the end
/// of the break before a later drop, and whether full percussion plays
/// its extras (rim, shaker, conga fills).
class PercScript {
  /// Bars of snare before the first drop: 0, 4 or 8.
  final int introBars;

  /// Bars of snare at the end of the break before the drop: 0, 1 or 2.
  final int breakTease;

  /// Full percussion: rim, shaker and conga fills on.
  final bool extras;

  const PercScript({
    this.introBars = 4,
    this.breakTease = 0,
    this.extras = false,
  });
  static const none = PercScript();
}
