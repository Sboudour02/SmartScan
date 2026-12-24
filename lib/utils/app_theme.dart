import 'package:flutter/material.dart';

/// Unified ScanView Pro identity: deep navy + sky blue, in both modes.
class AppTheme {
  static const Color navy = Color(0xFF0B1F3A);
  static const Color navyDeep = Color(0xFF071426);
  static const Color navySurface = Color(0xFF0E2338);
  static const Color sky = Color(0xFF38BDF8);
  static const Color skyDeep = Color(0xFF0284C7);

  // Kept names for any existing references.
  static const Color primaryColor = navy;
  static const Color secondaryColor = sky;
  static const Color backgroundLight = Color(0xFFF2F7FC);
  static const Color backgroundDark = navyDeep;
  static const Color surfaceLight = Colors.white;
  static const Color surfaceDark = navySurface;

  static ThemeData _base(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: isDark ? sky : navy,
      onPrimary: isDark ? navyDeep : Colors.white,
      primaryContainer:
          isDark ? const Color(0xFF12365C) : const Color(0xFFDCEEFF),
      onPrimaryContainer: isDark ? const Color(0xFFBFE6FF) : navy,
      secondary: isDark ? sky : skyDeep,
      onSecondary: Colors.white,
      secondaryContainer:
          isDark ? const Color(0xFF0C3A54) : const Color(0xFFE0F2FE),
      onSecondaryContainer:
          isDark ? const Color(0xFFBAE6FD) : const Color(0xFF075985),
      tertiary: sky,
      onTertiary: navyDeep,
      error: const Color(0xFFDC2626),
      onError: Colors.white,
      surface: isDark ? navySurface : surfaceLight,
      onSurface: isDark ? const Color(0xFFE6F2FB) : navy,
      surfaceContainerHighest:
          isDark ? const Color(0xFF16324F) : const Color(0xFFEAF3FB),
      onSurfaceVariant:
          isDark ? const Color(0xFFA9C6DD) : const Color(0xFF46617C),
      outline: isDark ? const Color(0xFF2C4E6E) : const Color(0xFFC7DCEC),
      outlineVariant:
          isDark ? const Color(0xFF1D3D5C) : const Color(0xFFDCEAF5),
    );

    return ThemeData(
      useMaterial3: true,
      fontFamily: 'Roboto',
      fontFamilyFallback: const ['NotoSansArabic'],
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark ? backgroundDark : backgroundLight,
      appBarTheme: AppBarTheme(
        backgroundColor: navy,
        foregroundColor: Colors.white,
        centerTitle: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        actionsIconTheme: const IconThemeData(color: Colors.white),
        titleTextStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontFamilyFallback: ['NotoSansArabic'],
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: isDark ? navySurface : Colors.white,
        indicatorColor:
            isDark ? sky.withValues(alpha: 0.22) : sky.withValues(alpha: 0.28),
        elevation: 3,
        shadowColor: navy.withValues(alpha: 0.18),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? (isDark ? sky : navy)
                : scheme.onSurfaceVariant,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
            color: states.contains(WidgetState.selected)
                ? (isDark ? sky : navy)
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 2,
        shadowColor: navy.withValues(alpha: isDark ? 0.35 : 0.10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? const Color(0xFF122C47) : Colors.white,
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixIconColor: scheme.onSurfaceVariant,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: isDark ? sky : skyDeep, width: 2),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: isDark ? sky : navy,
          foregroundColor: isDark ? navyDeep : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          elevation: 2,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: isDark ? sky : navy,
          foregroundColor: isDark ? navyDeep : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: isDark ? sky : navy,
          side: BorderSide(color: isDark ? sky : skyDeep),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: isDark ? sky : skyDeep,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: sky,
        foregroundColor: navyDeep,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainerHighest,
        selectedColor:
            isDark ? sky.withValues(alpha: 0.25) : sky.withValues(alpha: 0.30),
        labelStyle: TextStyle(fontFamily: 'Roboto', fontFamilyFallback: const ['NotoSansArabic'], color: scheme.onSurface),
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        showCheckmark: false,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? (isDark ? navyDeep : Colors.white)
              : scheme.onSurfaceVariant,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? sky
              : scheme.surfaceContainerHighest,
        ),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant),
      listTileTheme: ListTileThemeData(
        iconColor: isDark ? sky : navy,
        textColor: scheme.onSurface,
        titleTextStyle: TextStyle(
          fontFamily: 'Roboto',
          fontFamilyFallback: const ['NotoSansArabic'],
          fontSize: 16,
          color: scheme.onSurface,
        ),
        subtitleTextStyle: TextStyle(
          fontFamily: 'Roboto',
          fontFamilyFallback: const ['NotoSansArabic'],
          fontSize: 14,
          color: scheme.onSurfaceVariant,
        ),
        leadingAndTrailingTextStyle: TextStyle(
          fontFamily: 'Roboto',
          fontFamilyFallback: const ['NotoSansArabic'],
          fontSize: 14,
          color: scheme.onSurfaceVariant,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: isDark ? const Color(0xFF16324F) : navy,
        contentTextStyle: const TextStyle(color: Colors.white),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: isDark ? sky : skyDeep,
      ),
    );
  }

  static final ThemeData lightTheme = _base(Brightness.light);
  static final ThemeData darkTheme = _base(Brightness.dark);
}
