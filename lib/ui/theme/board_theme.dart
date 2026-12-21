import 'dart:ui' as ui;

class BoardTheme {
  const BoardTheme._();

  // Canvas paper colors (Apple Freeform-inspired neutral light & deep dark).
  static const ui.Color lightCanvasBg = ui.Color(0xFFFBFBFD);
  static const ui.Color lightGridLine = ui.Color(0xFFD8DCE3);
  static const ui.Color lightGridMinor = ui.Color(0xFFE7EAEF);

  static const ui.Color darkCanvasBg = ui.Color(0xFF141518);
  static const ui.Color darkGridLine = ui.Color(0xFF2C2F36);
  static const ui.Color darkGridMinor = ui.Color(0xFF22252B);

  static const ui.Color accentBlue = ui.Color(0xFF0A84FF);
  static const ui.Color darkAccentBlue = ui.Color(0xFF409CFF);
  static const ui.Color dangerRed = ui.Color(0xFFFF3B30);

  static ui.Color canvasBg(bool dark) => dark ? darkCanvasBg : lightCanvasBg;
  static ui.Color gridColor(bool dark) => dark ? darkGridLine : lightGridLine;
  static ui.Color gridMinorColor(bool dark) =>
      dark ? darkGridMinor : lightGridMinor;

  static ui.Color chromeSurface(bool dark) => dark
      ? const ui.Color(0xCC1E2025)
      : const ui.Color(0xD9FFFFFF);

  static ui.Color chromeBorder(bool dark) => dark
      ? const ui.Color(0x28FFFFFF)
      : const ui.Color(0x18000000);

  static ui.Color chromeInk(bool dark) =>
      dark ? const ui.Color(0xFFF5F5F7) : const ui.Color(0xFF1C1C1E);

  static ui.Color chromeMutedInk(bool dark) =>
      dark ? const ui.Color(0xFF98989F) : const ui.Color(0xFF6E6E73);

  static ui.Color chromeHover(bool dark) => dark
      ? const ui.Color(0x1FFFFFFF)
      : const ui.Color(0x0E000000);

  static ui.Color accent(bool dark) => dark ? darkAccentBlue : accentBlue;
}
