import 'package:material_ui/material_ui.dart';

/// Five-step confidence & geo-occurrence ramp tailored to Chehak Journal's
/// organic forest palette.
class ScoreColors extends ThemeExtension<ScoreColors> {
  final Color veryLow;
  final Color low;
  final Color mid;
  final Color high;
  final Color veryHigh;

  const ScoreColors({
    required this.veryLow,
    required this.low,
    required this.mid,
    required this.high,
    required this.veryHigh,
  });

  static const light = ScoreColors(
    veryLow: Color(0xFFB3261E),
    low: Color(0xFFC85A17),
    mid: Color(0xFFB37B00),
    high: Color(0xFF4C8C38),
    veryHigh: Color(0xFF1E7844),
  );

  static const dark = ScoreColors(
    veryLow: Color(0xFFF28B82),
    low: Color(0xFFFFAB70),
    mid: Color(0xFFFDD663),
    high: Color(0xFF81C995),
    veryHigh: Color(0xFF4ADE80),
  );

  Color forScore(double score) {
    if (score < 0.20) return veryLow;
    if (score < 0.40) return low;
    if (score < 0.60) return mid;
    if (score < 0.80) return high;
    return veryHigh;
  }

  @override
  ScoreColors copyWith({
    Color? veryLow,
    Color? low,
    Color? mid,
    Color? high,
    Color? veryHigh,
  }) {
    return ScoreColors(
      veryLow: veryLow ?? this.veryLow,
      low: low ?? this.low,
      mid: mid ?? this.mid,
      high: high ?? this.high,
      veryHigh: veryHigh ?? this.veryHigh,
    );
  }

  @override
  ScoreColors lerp(ThemeExtension<ScoreColors>? other, double t) {
    if (other is! ScoreColors) return this;
    return ScoreColors(
      veryLow: Color.lerp(veryLow, other.veryLow, t)!,
      low: Color.lerp(low, other.low, t)!,
      mid: Color.lerp(mid, other.mid, t)!,
      high: Color.lerp(high, other.high, t)!,
      veryHigh: Color.lerp(veryHigh, other.veryHigh, t)!,
    );
  }
}

/// Chehak Journal semantic surface tokens (--bg, --surface, --surface-tint, etc.).
class ChehakTokens extends ThemeExtension<ChehakTokens> {
  final Color bg;
  final Color surface;
  final Color surfaceTint;
  final Color text;
  final Color muted;
  final Color mutedSoft;
  final Color accent;
  final Color accentSoft;
  final Color accentText;
  final Color border;
  final Color borderStrong;
  final Color glassFill;
  final Color glassNavFill;
  final Color glassHighlight;
  final Color glassBorder;
  final Color ambientPrimary;
  final Color ambientSecondary;
  final Color warningBg;
  final Color warningFg;
  final Color warningIcon;
  final Color infoBg;
  final Color infoFg;
  final Color dangerBg;
  final Color dangerFg;

  const ChehakTokens({
    required this.bg,
    required this.surface,
    required this.surfaceTint,
    required this.text,
    required this.muted,
    required this.mutedSoft,
    required this.accent,
    required this.accentSoft,
    required this.accentText,
    required this.border,
    required this.borderStrong,
    required this.glassFill,
    required this.glassNavFill,
    required this.glassHighlight,
    required this.glassBorder,
    required this.ambientPrimary,
    required this.ambientSecondary,
    required this.warningBg,
    required this.warningFg,
    required this.warningIcon,
    required this.infoBg,
    required this.infoFg,
    required this.dangerBg,
    required this.dangerFg,
  });

  static const light = ChehakTokens(
    bg: Color(0xFFF3F6F0),
    surface: Color(0xFFFCFBF7),
    surfaceTint: Color(0xFFEEF4EF),
    text: Color(0xFF13261B),
    muted: Color(0xFF3D5144),
    mutedSoft: Color(0xFF66776C),
    accent: Color(0xFF1E7844),
    accentSoft: Color(0xFFD9EDE1),
    accentText: Color(0xFF124A29),
    border: Color(0xFFDFE4DC),
    borderStrong: Color(0xFFC4D0C6),
    glassFill: Color(0xB8FFFFFF),
    glassNavFill: Color(0x9EF8FBF8),
    glassHighlight: Color(0xE6FFFFFF),
    glassBorder: Color(0x99FFFFFF),
    ambientPrimary: Color(0x3639A968),
    ambientSecondary: Color(0x2EB6CCA2),
    warningBg: Color(0xFFFFF4DC),
    warningFg: Color(0xFF805A00),
    warningIcon: Color(0xFF9A6700),
    infoBg: Color(0xFFE3F2FD),
    infoFg: Color(0xFF1565C0),
    dangerBg: Color(0xFFFDECEA),
    dangerFg: Color(0xFFB3261E),
  );

  static const dark = ChehakTokens(
    bg: Color(0xFF0C1410),
    surface: Color(0xFF15201A),
    surfaceTint: Color(0xFF1B2B22),
    text: Color(0xFFEAF2EC),
    muted: Color(0xFFB1C4B8),
    mutedSoft: Color(0xFF7D9385),
    accent: Color(0xFF39A968),
    accentSoft: Color(0xFF173826),
    accentText: Color(0xFF9EE6BB),
    border: Color(0xFF25352C),
    borderStrong: Color(0xFF354B3E),
    glassFill: Color(0xA616241D),
    glassNavFill: Color(0x8E15241C),
    glassHighlight: Color(0x26FFFFFF),
    glassBorder: Color(0x30AEE8C5),
    ambientPrimary: Color(0x3D1E7844),
    ambientSecondary: Color(0x2E2E5940),
    warningBg: Color(0xFF3A2E12),
    warningFg: Color(0xFFFDD663),
    warningIcon: Color(0xFFF5B82E),
    infoBg: Color(0xFF132A3E),
    infoFg: Color(0xFF90CAF9),
    dangerBg: Color(0xFF3D1917),
    dangerFg: Color(0xFFF28B82),
  );

  /// Warm cream & golden marigold palette inspired by yellow Iris botanicals.
  static const iris = ChehakTokens(
    bg: Color(0xFFEDE2D0),
    surface: Color(0xFFFAF3E6),
    surfaceTint: Color(0xFFE6D7BE),
    text: Color(0xFF223328),
    muted: Color(0xFF4A5B4F),
    mutedSoft: Color(0xFF727C6F),
    accent: Color(0xFFD9952B),
    accentSoft: Color(0xFFF6E4BE),
    accentText: Color(0xFF8A5600),
    border: Color(0xFFDCCEB5),
    borderStrong: Color(0xFFC4B395),
    glassFill: Color(0xC9FAF3E6),
    glassNavFill: Color(0xCCF3E9D8),
    glassHighlight: Color(0xE6FFFBF2),
    glassBorder: Color(0xB3FFF9ED),
    ambientPrimary: Color(0x33DF9A36),
    ambientSecondary: Color(0x2E3B6B4C),
    warningBg: Color(0xFFFBF0D3),
    warningFg: Color(0xFF7A5200),
    warningIcon: Color(0xFFA06A00),
    infoBg: Color(0xFFE1ECE8),
    infoFg: Color(0xFF265C4B),
    dangerBg: Color(0xFFFBE9E5),
    dangerFg: Color(0xFFA83226),
  );

  @override
  ChehakTokens copyWith({
    Color? bg,
    Color? surface,
    Color? surfaceTint,
    Color? text,
    Color? muted,
    Color? mutedSoft,
    Color? accent,
    Color? accentSoft,
    Color? accentText,
    Color? border,
    Color? borderStrong,
    Color? glassFill,
    Color? glassNavFill,
    Color? glassHighlight,
    Color? glassBorder,
    Color? ambientPrimary,
    Color? ambientSecondary,
    Color? warningBg,
    Color? warningFg,
    Color? warningIcon,
    Color? infoBg,
    Color? infoFg,
    Color? dangerBg,
    Color? dangerFg,
  }) {
    return ChehakTokens(
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surfaceTint: surfaceTint ?? this.surfaceTint,
      text: text ?? this.text,
      muted: muted ?? this.muted,
      mutedSoft: mutedSoft ?? this.mutedSoft,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      accentText: accentText ?? this.accentText,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      glassFill: glassFill ?? this.glassFill,
      glassNavFill: glassNavFill ?? this.glassNavFill,
      glassHighlight: glassHighlight ?? this.glassHighlight,
      glassBorder: glassBorder ?? this.glassBorder,
      ambientPrimary: ambientPrimary ?? this.ambientPrimary,
      ambientSecondary: ambientSecondary ?? this.ambientSecondary,
      warningBg: warningBg ?? this.warningBg,
      warningFg: warningFg ?? this.warningFg,
      warningIcon: warningIcon ?? this.warningIcon,
      infoBg: infoBg ?? this.infoBg,
      infoFg: infoFg ?? this.infoFg,
      dangerBg: dangerBg ?? this.dangerBg,
      dangerFg: dangerFg ?? this.dangerFg,
    );
  }

  @override
  ChehakTokens lerp(ThemeExtension<ChehakTokens>? other, double t) {
    if (other is! ChehakTokens) return this;
    return ChehakTokens(
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceTint: Color.lerp(surfaceTint, other.surfaceTint, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      mutedSoft: Color.lerp(mutedSoft, other.mutedSoft, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      glassFill: Color.lerp(glassFill, other.glassFill, t)!,
      glassNavFill: Color.lerp(glassNavFill, other.glassNavFill, t)!,
      glassHighlight: Color.lerp(glassHighlight, other.glassHighlight, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      ambientPrimary: Color.lerp(ambientPrimary, other.ambientPrimary, t)!,
      ambientSecondary: Color.lerp(
        ambientSecondary,
        other.ambientSecondary,
        t,
      )!,
      warningBg: Color.lerp(warningBg, other.warningBg, t)!,
      warningFg: Color.lerp(warningFg, other.warningFg, t)!,
      warningIcon: Color.lerp(warningIcon, other.warningIcon, t)!,
      infoBg: Color.lerp(infoBg, other.infoBg, t)!,
      infoFg: Color.lerp(infoFg, other.infoFg, t)!,
      dangerBg: Color.lerp(dangerBg, other.dangerBg, t)!,
      dangerFg: Color.lerp(dangerFg, other.dangerFg, t)!,
    );
  }
}

abstract final class AppTheme {
  static const String serifFont = 'Georgia';

  static ThemeData light() {
    const t = ChehakTokens.light;
    final colorScheme = ColorScheme.light(
      primary: t.accent,
      onPrimary: Colors.white,
      primaryContainer: t.accentSoft,
      onPrimaryContainer: t.accentText,
      secondary: t.muted,
      onSecondary: Colors.white,
      secondaryContainer: t.surfaceTint,
      onSecondaryContainer: t.text,
      tertiary: const Color(0xFFB37B00),
      onTertiary: Colors.white,
      tertiaryContainer: const Color(0xFFF6E7C1),
      onTertiaryContainer: const Color(0xFF473000),
      error: const Color(0xFFB3261E),
      onError: Colors.white,
      surface: t.surface,
      onSurface: t.text,
      surfaceContainerHighest: t.surfaceTint,
      onSurfaceVariant: t.muted,
      outline: t.borderStrong,
      outlineVariant: t.border,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: t.bg,
      cardTheme: CardThemeData(
        color: t.glassFill,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        shadowColor: Colors.black.withValues(alpha: 0.10),
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: t.glassBorder, width: 1.1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: t.surface.withValues(alpha: 0.90),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: t.glassBorder, width: 1.1),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: t.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: t.surface,
        indicatorColor: t.accentSoft,
        surfaceTintColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? t.accentText : t.mutedSoft,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(color: selected ? t.accentText : t.mutedSoft);
        }),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: t.surface,
        selectedColor: t.accentSoft,
        side: BorderSide(color: t.border),
        shape: const StadiumBorder(),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: t.accent,
          foregroundColor: Colors.white,
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: t.accentText,
          side: BorderSide(color: t.borderStrong),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      dividerTheme: DividerThemeData(color: t.border, space: 1),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      extensions: const [ScoreColors.light, ChehakTokens.light],
    );
  }

  static ThemeData iris() {
    const t = ChehakTokens.iris;
    const onPrimary = Color(0xFF261A05);
    final colorScheme = ColorScheme.light(
      primary: t.accent,
      onPrimary: onPrimary,
      primaryContainer: t.accentSoft,
      onPrimaryContainer: t.accentText,
      secondary: t.muted,
      onSecondary: Colors.white,
      secondaryContainer: t.surfaceTint,
      onSecondaryContainer: t.text,
      tertiary: const Color(0xFF3E6B4F),
      onTertiary: Colors.white,
      tertiaryContainer: const Color(0xFFDCE9DF),
      onTertiaryContainer: const Color(0xFF1E3A28),
      error: t.dangerFg,
      onError: Colors.white,
      surface: t.surface,
      onSurface: t.text,
      surfaceContainerHighest: t.surfaceTint,
      onSurfaceVariant: t.muted,
      outline: t.borderStrong,
      outlineVariant: t.border,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: t.bg,
      cardTheme: CardThemeData(
        color: t.glassFill,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        shadowColor: const Color(0xFF4A3818).withValues(alpha: 0.10),
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: t.glassBorder, width: 1.1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: t.surface.withValues(alpha: 0.94),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: t.glassBorder, width: 1.1),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: t.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: t.surface,
        indicatorColor: t.accentSoft,
        surfaceTintColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? t.accentText : t.mutedSoft,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(color: selected ? t.accentText : t.mutedSoft);
        }),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: t.surface,
        selectedColor: t.accentSoft,
        side: BorderSide(color: t.border),
        shape: const StadiumBorder(),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: t.accent,
          foregroundColor: onPrimary,
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: t.accentText,
          side: BorderSide(color: t.borderStrong),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      dividerTheme: DividerThemeData(color: t.border, space: 1),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      extensions: const [ScoreColors.light, ChehakTokens.iris],
    );
  }

  static ThemeData dark() {
    const t = ChehakTokens.dark;
    final colorScheme = ColorScheme.dark(
      primary: t.accent,
      onPrimary: const Color(0xFF072312),
      primaryContainer: t.accentSoft,
      onPrimaryContainer: t.accentText,
      secondary: t.muted,
      onSecondary: const Color(0xFF102017),
      secondaryContainer: t.surfaceTint,
      onSecondaryContainer: t.text,
      tertiary: const Color(0xFFFDD663),
      onTertiary: const Color(0xFF3E2D00),
      tertiaryContainer: const Color(0xFF47370A),
      onTertiaryContainer: const Color(0xFFFFECB3),
      error: const Color(0xFFF28B82),
      onError: const Color(0xFF4A0A08),
      surface: t.surface,
      onSurface: t.text,
      surfaceContainerHighest: t.surfaceTint,
      onSurfaceVariant: t.muted,
      outline: t.borderStrong,
      outlineVariant: t.border,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: t.bg,
      cardTheme: CardThemeData(
        color: t.glassFill,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        shadowColor: Colors.black.withValues(alpha: 0.10),
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: t.glassBorder, width: 1.1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: t.surface.withValues(alpha: 0.90),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: t.glassBorder, width: 1.1),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: t.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: t.surface,
        indicatorColor: t.accentSoft,
        surfaceTintColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? t.accentText : t.mutedSoft,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(color: selected ? t.accentText : t.mutedSoft);
        }),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: t.surface,
        selectedColor: t.accentSoft,
        side: BorderSide(color: t.border),
        shape: const StadiumBorder(),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: t.accent,
          foregroundColor: const Color(0xFF072312),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: t.accentText,
          side: BorderSide(color: t.borderStrong),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      dividerTheme: DividerThemeData(color: t.border, space: 1),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      extensions: const [ScoreColors.dark, ChehakTokens.dark],
    );
  }
}
