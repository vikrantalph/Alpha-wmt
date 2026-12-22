import 'package:material_ui/material_ui.dart';

abstract final class AlphaColors {
  static const black = Color(0xFF000000);
  static const ink = Color(0xFF070707);
  static const panel = Color(0xFF0C0C0C);
  static const line = Color(0xFF2A2A2A);
  static const white = Color(0xFFFFFFFF);
  static const mist = Color(0xFFC8C8C8);
  static const mute = Color(0xFF8A8A8A);
  static const ghost = Color(0xFF3A3A3A);
  static const warning = Color(0xFFE10600);
  static const online = Color(0xFF22C55E);
}

abstract final class AlphaMotion {
  static const splash = Duration(milliseconds: 2800);
  static const fade = Duration(milliseconds: 420);
  static const press = Duration(milliseconds: 160);
  static const rise = Duration(milliseconds: 620);
}

abstract final class AlphaType {
  static TextStyle display(
    double size, {
    Color color = AlphaColors.white,
    double height = 0.98,
  }) {
    return TextStyle(
      fontFamily: 'Sinoreta',
      fontSize: size,
      height: height,
      color: color,
      decoration: TextDecoration.none,
    );
  }

  static TextStyle mark(
    double size, {
    Color color = AlphaColors.white,
    double tracking = 2.2,
  }) {
    return TextStyle(
      fontFamily: 'Manrope',
      fontSize: size,
      fontWeight: FontWeight.w700,
      letterSpacing: tracking,
      height: 1.15,
      color: color,
      decoration: TextDecoration.none,
    );
  }

  static TextStyle figures(double size, {Color color = AlphaColors.white}) {
    return TextStyle(
      fontFamily: 'Manrope',
      fontSize: size,
      fontWeight: FontWeight.w600,
      height: 1,
      letterSpacing: -0.4,
      color: color,
      decoration: TextDecoration.none,
    );
  }

  static TextStyle body(
    double size, {
    Color color = AlphaColors.white,
    FontWeight weight = FontWeight.w500,
    double height = 1.35,
    double tracking = 0,
  }) {
    return TextStyle(
      fontFamily: 'Manrope',
      fontSize: size,
      fontWeight: weight,
      height: height,
      letterSpacing: tracking,
      color: color,
      decoration: TextDecoration.none,
    );
  }
}

BoxDecoration alphaPanel({bool bright = false}) {
  return BoxDecoration(
    color: bright ? const Color(0xFF141414) : AlphaColors.panel,
    borderRadius: BorderRadius.circular(24),
    border: Border.all(color: bright ? AlphaColors.white : AlphaColors.line),
  );
}

ThemeData buildAlphaTheme() {
  const border = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(16)),
    borderSide: BorderSide(color: AlphaColors.line),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: AlphaColors.black,
    fontFamily: 'Manrope',
    splashFactory: NoSplash.splashFactory,
    highlightColor: const Color(0x14FFFFFF),
    colorScheme: const ColorScheme.dark(
      surface: AlphaColors.black,
      primary: AlphaColors.white,
      onPrimary: AlphaColors.black,
      secondary: AlphaColors.white,
      onSecondary: AlphaColors.black,
    ),
    iconTheme: const IconThemeData(color: AlphaColors.white),
    dividerColor: AlphaColors.line,
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: AlphaColors.white,
      selectionColor: Color(0x55FFFFFF),
      selectionHandleColor: AlphaColors.white,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AlphaColors.black,
      hintStyle: AlphaType.body(15, color: AlphaColors.mute),
      labelStyle: AlphaType.body(13, color: AlphaColors.mist),
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: AlphaColors.white),
      ),
    ),
  );
}
