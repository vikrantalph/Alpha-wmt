import 'package:material_ui/material_ui.dart';

abstract final class AlphaColors {
  static const black = Color(0xFF000000);
  static const ink = Color(0xFF070707);
  static const panel = Color(0xFF0C0C0C);
  static const line = Color(0xFF4A4A4A);
  static const white = Color(0xFFFFFFFF);
  static const mist = Color(0xFFC8C8C8);
  static const mute = Color(0xFF8A8A8A);
  static const ghost = Color(0xFF5A5A5A);
  static const warning = Color(0xFFE10600);
  static const online = Color(0xFF22C55E);
  static const link = Color(0xFF4DA3FF);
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

  /// Sinoreta maps every digit to a “personal use” watermark. Letters stay in
  /// that face; numbers are drawn in Manrope.
  static List<({String text, bool digits})> displayRuns(String text) {
    return [
      for (final match in RegExp(r'\d+|\D+').allMatches(text))
        (
          text: match.group(0)!,
          digits: RegExp(r'^\d+$').hasMatch(match.group(0)!),
        ),
    ];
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

/// A display title that can contain numbers, such as a project or task name.
class AlphaDisplayText extends StatelessWidget {
  const AlphaDisplayText(
    this.text, {
    super.key,
    required this.size,
    this.color = AlphaColors.white,
    this.height = 0.98,
    this.maxLines,
    this.overflow,
    this.textAlign,
  });

  final String text;
  final double size;
  final Color color;
  final double height;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final display = AlphaType.display(size, color: color, height: height);
    final digits = display.copyWith(
      fontFamily: 'Manrope',
      fontWeight: FontWeight.w600,
      height: 1,
    );
    return Text.rich(
      TextSpan(
        style: display,
        children: [
          for (final run in AlphaType.displayRuns(text))
            TextSpan(text: run.text, style: run.digits ? digits : null),
        ],
      ),
      maxLines: maxLines,
      overflow: overflow ?? TextOverflow.clip,
      textAlign: textAlign,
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
    dividerTheme: const DividerThemeData(
      color: AlphaColors.line,
      thickness: 1,
      space: 1,
    ),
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
