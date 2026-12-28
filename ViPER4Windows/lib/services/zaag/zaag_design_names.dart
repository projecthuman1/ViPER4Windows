// Names for the kicks that luck and magic make: two plain words, so that one
// can be told from the next.

import 'dart:math' as math;

import 'zaag_design.dart' show cleanKickName, readyKicks;
import 'zaag_design_kick.dart' show baseKicks;

/// (None of them is the name of a style, a kick or a gallop of the app.)
const kickWordsFirst = [
  'Midnight', 'Rusty', 'Copper', 'Velvet', 'Stormy', 'Frozen', 'Lucky', //
  'Hungry', 'Grumpy', 'Golden', 'Silver', 'Dusty', 'Burning', 'Sleepy',
  'Crooked', 'Giant', 'Hollow', 'Smoky', 'Northern', 'Secret', 'Brave',
  'Stubborn', 'Muddy', 'Polar', 'Wooden', 'Purple', 'Crimson', 'Restless',
  'Clumsy', 'Proud', 'Foggy', 'Salty', 'Marble', 'Thirsty', 'Nervous', 'Jolly',
  'Sudden', 'Granite', 'Moonlit', 'Peppery',
];
const kickWordsSecond = [
  'Hammer', 'Boiler', 'Truck', 'Engine', 'Drum', 'Door', 'Bridge', 'Boulder', //
  'Bison', 'Barrel', 'Kettle', 'Furnace', 'Tractor', 'Piston', 'Tunnel',
  'Cellar', 'Rhino', 'Comet', 'Ladder', 'Freight', 'Harbour', 'Lantern',
  'Badger', 'Canyon', 'Turbine', 'Mammoth', 'Bucket', 'Gravel', 'Rocket',
  'Shovel', 'Walrus', 'Quarry', 'Factory', 'Thunder', 'Avalanche', 'Bulldozer',
  'Lighthouse', 'Meteor', 'Volcano', 'Wagon',
];

/// The names that kicks of the app have.
final _ofTheApp = {
  for (final k in readyKicks) k.name.toLowerCase(),
  for (final b in baseKicks) b.label.toLowerCase(),
};

/// A name that is none of [taken], nor one of the app's own kicks. The same
/// [random] gives the same one.
/// [first]: the first word, for kicks that belong together.
String newKickName(
  math.Random random, {
  Iterable<String> taken = const [],
  String? first,
}) {
  final gone = {..._ofTheApp, for (final t in taken) t.toLowerCase()};
  // (Short enough for the longest second word behind it.)
  final a = first == null
      ? kickWordsFirst[random.nextInt(kickWordsFirst.length)]
      : cleanKickName(first).split(' ').first;
  final head = a.length > 13 ? a.substring(0, 13) : a;
  final from = random.nextInt(kickWordsSecond.length);
  for (var i = 0; i < kickWordsSecond.length; i++) {
    final b = kickWordsSecond[(from + i) % kickWordsSecond.length];
    final name = '$head $b';
    if (b != head && !gone.contains(name.toLowerCase())) return name;
  }
  // (All of them are: the same again with a number.)
  final name = '$head ${kickWordsSecond[from]}';
  for (var n = 2; ; n++) {
    if (!gone.contains('$name $n'.toLowerCase())) return '$name $n';
  }
}
