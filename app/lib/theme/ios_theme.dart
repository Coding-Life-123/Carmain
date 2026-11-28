import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Tokens de diseño inspirados en Apple HIG / iPhone (Light Grouped + Dark OLED).
///
/// Filosofía: ~90% superficies neutras limpias y ~10% color intencional.
/// El azul clásico de iPhone (`#007AFF` / `#0A84FF`) se reserva para acciones
/// interactivas, enlaces y controles activos, evitando inundar tarjetas o
/// cabeceras con bloques sólidos de color.
@immutable
class CarMainColors extends ThemeExtension<CarMainColors> {
  const CarMainColors({
    required this.background,
    required this.card,
    required this.secondarySurface,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.hairline,
    required this.accent,
    required this.accentTint,
    required this.statusOk,
    required this.statusProximo,
    required this.statusVencido,
    required this.statusDesconocido,
  });

  final Color background;
  final Color card;
  final Color secondarySurface;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color hairline;
  final Color accent;
  final Color accentTint;
  final Color statusOk;
  final Color statusProximo;
  final Color statusVencido;
  final Color statusDesconocido;

  static const light = CarMainColors(
    background: Color(0xFFF2F2F7),
    card: Color(0xFFFFFFFF),
    secondarySurface: Color(0xFFE9E9EE),
    textPrimary: Color(0xFF1C1C1E),
    textSecondary: Color(0xFF6C6C70),
    textTertiary: Color(0xFF8E8E93),
    hairline: Color(0x1A3C3C43),
    accent: Color(0xFF007AFF),
    accentTint: Color(0x14007AFF),
    statusOk: Color(0xFF248A3D),
    statusProximo: Color(0xFFC97A00),
    statusVencido: Color(0xFFFF3B30),
    statusDesconocido: Color(0xFF6E6E73),
  );

  static const dark = CarMainColors(
    background: Color(0xFF000000),
    card: Color(0xFF1C1C1E),
    secondarySurface: Color(0xFF2C2C2E),
    textPrimary: Color(0xFFF5F5F7),
    textSecondary: Color(0xFF98989F),
    textTertiary: Color(0xFF636366),
    hairline: Color(0x1FFFFFFF),
    accent: Color(0xFF0A84FF),
    accentTint: Color(0x240A84FF),
    statusOk: Color(0xFF30D158),
    statusProximo: Color(0xFFFF9F0A),
    statusVencido: Color(0xFFFF453A),
    statusDesconocido: Color(0xFF8E8E93),
  );

  @override
  CarMainColors copyWith({
    Color? background,
    Color? card,
    Color? secondarySurface,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? hairline,
    Color? accent,
    Color? accentTint,
    Color? statusOk,
    Color? statusProximo,
    Color? statusVencido,
    Color? statusDesconocido,
  }) {
    return CarMainColors(
      background: background ?? this.background,
      card: card ?? this.card,
      secondarySurface: secondarySurface ?? this.secondarySurface,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      hairline: hairline ?? this.hairline,
      accent: accent ?? this.accent,
      accentTint: accentTint ?? this.accentTint,
      statusOk: statusOk ?? this.statusOk,
      statusProximo: statusProximo ?? this.statusProximo,
      statusVencido: statusVencido ?? this.statusVencido,
      statusDesconocido: statusDesconocido ?? this.statusDesconocido,
    );
  }

  @override
  CarMainColors lerp(covariant ThemeExtension<CarMainColors>? other, double t) {
    if (other is! CarMainColors) return this;
    return CarMainColors(
      background: Color.lerp(background, other.background, t)!,
      card: Color.lerp(card, other.card, t)!,
      secondarySurface: Color.lerp(secondarySurface, other.secondarySurface, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentTint: Color.lerp(accentTint, other.accentTint, t)!,
      statusOk: Color.lerp(statusOk, other.statusOk, t)!,
      statusProximo: Color.lerp(statusProximo, other.statusProximo, t)!,
      statusVencido: Color.lerp(statusVencido, other.statusVencido, t)!,
      statusDesconocido: Color.lerp(statusDesconocido, other.statusDesconocido, t)!,
    );
  }
}

extension CarMainThemeX on BuildContext {
  CarMainColors get cmColors =>
      Theme.of(this).extension<CarMainColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? CarMainColors.dark
          : CarMainColors.light);
}

extension TabularTextStyleX on TextStyle {
  TextStyle get tabular => copyWith(
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}

/// Construye el [ThemeData] completo de CarMain con estética iOS limpia.
ThemeData buildCarMainTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final cm = isDark ? CarMainColors.dark : CarMainColors.light;

  final cs = ColorScheme(
    brightness: brightness,
    primary: cm.accent,
    onPrimary: Colors.white,
    primaryContainer: cm.accentTint,
    onPrimaryContainer: cm.accent,
    secondary: cm.accent,
    onSecondary: Colors.white,
    secondaryContainer: cm.secondarySurface,
    onSecondaryContainer: cm.textPrimary,
    tertiary: cm.statusOk,
    onTertiary: isDark ? Colors.black : Colors.white,
    tertiaryContainer: cm.statusOk.withValues(alpha: 0.14),
    onTertiaryContainer: cm.statusOk,
    error: cm.statusVencido,
    onError: Colors.white,
    errorContainer: cm.statusVencido.withValues(alpha: 0.14),
    onErrorContainer: cm.statusVencido,
    surface: cm.background,
    onSurface: cm.textPrimary,
    onSurfaceVariant: cm.textSecondary,
    surfaceContainerHighest: cm.secondarySurface,
    outline: cm.hairline,
    outlineVariant: cm.hairline,
  );

  final baseTheme = ThemeData(
    brightness: brightness,
    useMaterial3: true,
    colorScheme: cs,
  );

  final baseText = baseTheme.textTheme.apply(
    bodyColor: cm.textPrimary,
    displayColor: cm.textPrimary,
  );

  final textTheme = baseText.copyWith(
    headlineLarge: baseText.headlineLarge?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.6,
    ),
    headlineMedium: baseText.headlineMedium?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.5,
    ),
    headlineSmall: baseText.headlineSmall?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
    ),
    titleLarge: baseText.titleLarge?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.3,
    ),
    titleMedium: baseText.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
    ),
    titleSmall: baseText.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: -0.1,
    ),
    bodyMedium: baseText.bodyMedium?.copyWith(
      color: cm.textPrimary,
      height: 1.38,
    ),
    bodySmall: baseText.bodySmall?.copyWith(
      color: cm.textSecondary,
      height: 1.35,
    ),
  );

  final fieldRadius = BorderRadius.circular(12);
  OutlineInputBorder fieldBorder(Color color, [double width = 0.8]) =>
      OutlineInputBorder(
        borderRadius: fieldRadius,
        borderSide: BorderSide(color: color, width: width),
      );

  return baseTheme.copyWith(
    extensions: [cm],
    scaffoldBackgroundColor: cm.background,
    textTheme: textTheme,
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: brightness,
      primaryColor: cm.accent,
      scaffoldBackgroundColor: cm.background,
      barBackgroundColor: cm.card.withValues(alpha: 0.85),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: cm.background.withValues(alpha: 0.85),
      foregroundColor: cm.textPrimary,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      centerTitle: true,
      titleTextStyle: textTheme.titleMedium?.copyWith(
        color: cm.textPrimary,
        fontWeight: FontWeight.w600,
        fontSize: 17,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: cm.card,
      surfaceTintColor: Colors.transparent,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: cm.hairline, width: 0.6),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: cm.hairline,
      thickness: 0.6,
      space: 0.6,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: cm.secondarySurface.withValues(alpha: isDark ? 0.6 : 0.55),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      border: fieldBorder(Colors.transparent, 0),
      enabledBorder: fieldBorder(cm.hairline, 0.6),
      focusedBorder: fieldBorder(cm.accent, 1.5),
      errorBorder: fieldBorder(cm.statusVencido, 1),
      focusedErrorBorder: fieldBorder(cm.statusVencido, 1.5),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: cm.secondarySurface,
      selectedColor: cm.accentTint,
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      labelStyle: textTheme.bodySmall?.copyWith(
        color: cm.textPrimary,
        fontWeight: FontWeight.w500,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: cm.accent,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 48),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: cm.accent,
        minimumSize: const Size(0, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        side: BorderSide(color: cm.hairline, width: 0.8),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: cm.accent,
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.all(Colors.white),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return cm.statusOk;
        return cm.secondarySurface;
      }),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: isDark ? const Color(0xFF2C2C2E) : const Color(0xFF1C1C1E),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cm.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: cm.card,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      linearMinHeight: 5,
      color: cm.accent,
      borderRadius: BorderRadius.circular(3),
    ),
  );
}
