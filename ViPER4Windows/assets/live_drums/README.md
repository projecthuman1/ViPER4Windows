# Zaagify recorded drums

The Studio and Metal percussion kits play these 24 one-shots: 12 drums at
two strengths (medium and hard), 24-bit 48 kHz stereo, from the Big Rusty
WAV pack. Each is cut to its first 2 seconds, the most a hit plays (the
longer cymbals fade out over that time when they play); the format is left
as it is. The pack's soft layer plays nowhere, so it isn't included.

Big Rusty Drums by Karoryfer Samples (CC0 1.0), Audizer's Punchy mix.
https://audizer.com/free-drum-kits/big-rusty/
https://creativecommons.org/publicdomain/zero/1.0/

To install them again (from the Flutter project folder), then check them:

    dart tool/get_live_drums.dart [big-rusty-wav.zip]
    dart tool/check_live_drums.dart
    flutter test test/zaag_perc_kits_test.dart

Without an argument the tool downloads the pack; with one it uses that
ZIP. Either way it checks the pack's SHA-256 first, then writes the same
files byte for byte.
