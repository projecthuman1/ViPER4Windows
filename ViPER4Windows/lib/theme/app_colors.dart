import 'package:fluent_ui/fluent_ui.dart';

abstract final class AppColors {
  static const accent = Color(0xFFD29BFF);
  static const cardBackground = Color(0xFF231750);
  static const cardBorder = Color(0xFF4A3A86);
  static const subtitleText = Color(0xFFC9C1E8);
  static const disabledText = Color(0xFF9388BD);
  static const enabledText = Color(0xFFF5F1FF);

  /// Cards are glass over the page's lights.
  static const cardGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xC8372470), Color(0xC81B1245)],
  );

  static const background = [Color(0xFF1E0F45), Color(0xFF0C0824)];
  static const titleGradient = [Color(0xFFFF8BE0), Color(0xFFA9A2FF)];
  static const actionGradient = [Color(0xFFFF3D9A), Color(0xFF8A3DFF)];
  static const goGradient = [Color(0xFFFF8A1F), Color(0xFFFF2E7E)];

  static const _violet = Color(0xFF8A3DFF);
  static const _pink = Color(0xFFFF3D9A);
  static const _blue = Color(0xFF2E6BFF);
  static const _cyan = Color(0xFF14C8E8);
  static const _orange = Color(0xFFFF7A2E);
  static const _green = Color(0xFF12C98A);

  /// Each page's three background lights, in menu order.
  static const pageLights = [
    [_violet, _pink, _blue], // Home
    [_blue, _violet, _cyan], // Output
    [_cyan, _violet, _pink], // Equalizer
    [_pink, _violet, _orange], // Tone
    [_blue, _cyan, _violet], // Spatial
    [_green, _blue, _violet], // Dynamics
    [_cyan, _blue, _pink], // Mixer
    [_pink, _blue, _violet], // Voice
    [_cyan, _green, _blue], // Text to speech
    [_violet, _orange, _pink], // Soundboard
    [_violet, _cyan, _pink], // Remaster & Cleanify
    [_orange, _pink, _violet], // Zaagify
    [_blue, _pink, _cyan], // Devices
    [_violet, _blue, _pink], // Presets
    [_green, _cyan, _blue], // Driver status
    [_blue, _violet, _pink], // Shortcuts & Backups
    [_cyan, _blue, _violet], // Updates
  ];
}

const _shape12 = BorderRadius.all(Radius.circular(12));

ButtonStyle _solid(Color normal, Color over, Color down) => ButtonStyle(
  backgroundColor: WidgetStateProperty.resolveWith(
    (s) => s.isDisabled
        ? const Color(0x22FFFFFF)
        : s.isPressed
        ? down
        : s.isHovered
        ? over
        : normal,
  ),
  foregroundColor: WidgetStateProperty.resolveWith(
    (s) => s.isDisabled ? AppColors.disabledText : const Color(0xFFFFFFFF),
  ),
  // (A clear edge: every button is as tall as the ones with a border.)
  shape: const WidgetStatePropertyAll(
    RoundedRectangleBorder(
      borderRadius: _shape12,
      side: BorderSide(color: Color(0x00000000)),
    ),
  ),
  padding: const WidgetStatePropertyAll(
    EdgeInsets.symmetric(horizontal: 13, vertical: 6),
  ),
);

final _glass =
    _solid(
      const Color(0x24FFFFFF),
      const Color(0x40FFFFFF),
      const Color(0x18FFFFFF),
    ).copyWith(
      shape: WidgetStateProperty.resolveWith(
        (s) => RoundedRectangleBorder(
          borderRadius: _shape12,
          side: BorderSide(
            color: s.isHovered
                ? const Color(0x99D29BFF)
                : const Color(0x33FFFFFF),
          ),
        ),
      ),
    );

final _filled = _solid(
  const Color(0xFF9A3DFF),
  const Color(0xFFB05CFF),
  const Color(0xFF7F25E0),
);

/// The app's theme; [fontFamily] is bundled.
FluentThemeData appTheme() => FluentThemeData(
  brightness: Brightness.dark,
  fontFamily: 'Inter',
  accentColor: AccentColor.swatch(const {
    'darkest': Color(0xFF4A109C),
    'darker': Color(0xFF6A1FD0),
    'dark': Color(0xFF8A3DFF),
    'normal': Color(0xFFA34DFF),
    'light': Color(0xFFB871FF),
    'lighter': Color(0xFFC98FFF),
    'lightest': Color(0xFFE0BEFF),
  }),
  // The moving background shows through the pages.
  scaffoldBackgroundColor: const Color(0x00000000),
  menuColor: const Color(0xFF2B1D62),
  resources: const ResourceDictionary.dark(
    solidBackgroundFillColorBase: Color(0xFF1F1349),
    solidBackgroundFillColorSecondary: Color(0xFF1A103D),
    solidBackgroundFillColorTertiary: Color(0xFF281A5C),
    solidBackgroundFillColorQuarternary: Color(0xFF2E1F68),
    controlFillColorDefault: Color(0x1CFFFFFF),
    controlFillColorSecondary: Color(0x2CFFFFFF),
    textFillColorPrimary: AppColors.enabledText,
    textFillColorSecondary: AppColors.subtitleText,
  ),
  navigationPaneTheme: NavigationPaneThemeData(
    backgroundColor: const Color(0x00000000),
    highlightColor: const Color(0xFFFF5CB8),
    selectedTextStyle: const WidgetStatePropertyAll(
      TextStyle(
        color: Color(0xFFFFFFFF),
        fontFamily: 'Inter',
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
    ),
    tileColor: WidgetStateProperty.resolveWith(
      (s) => s.isPressed
          ? const Color(0x33FFFFFF)
          : s.isHovered
          ? const Color(0x24FFFFFF)
          : const Color(0x00000000),
    ),
  ),
  buttonTheme: ButtonThemeData(
    defaultButtonStyle: _glass,
    filledButtonStyle: _filled,
  ),
  toggleButtonTheme: ToggleButtonThemeData(
    checkedButtonStyle: _filled,
    uncheckedButtonStyle: _glass,
  ),
);
