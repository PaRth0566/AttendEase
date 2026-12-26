import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_colors.dart';
import 'app_dimens.dart';
import 'app_page_transition.dart';
import 'glass_button.dart';
import 'glass_surface.dart';
import 'haptic_splash.dart';

class AppTheme {
  static const Color primaryBlue = Color(0xFF2563EB);

  static const PageTransitionsTheme _pageTransitionsTheme =
      PageTransitionsTheme(
        builders: {
          TargetPlatform.android: AppPageTransitionsBuilder(),
          TargetPlatform.iOS: AppPageTransitionsBuilder(),
          TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
          TargetPlatform.linux: AppPageTransitionsBuilder(),
          TargetPlatform.macOS: AppPageTransitionsBuilder(),
          TargetPlatform.windows: AppPageTransitionsBuilder(),
        },
      );

  /// The app's text font, bundled in `assets/fonts/` and declared in
  /// `pubspec.yaml`.
  ///
  /// This MUST stay a bundled font rather than a runtime-fetched one. With no
  /// `fontFamily` set, Flutter falls back to Roboto — and the CanvasKit web
  /// renderer does not ship Roboto, it downloads it from fonts.gstatic.com on
  /// first paint. When that request was slow, blocked or offline the web build
  /// laid out every label at the right size and then painted no glyphs at all,
  /// so the site rendered as icons and empty boxes. Bundling removes the
  /// network from the text-rendering path entirely.
  static const String fontFamily = 'Inter';

  /// Stamps [fontFamily] onto a component-theme text style.
  ///
  /// `ThemeData.fontFamily` only reaches `textTheme`/`primaryTextTheme`. Every
  /// raw `TextStyle` handed to a *component* theme (appBarTheme, dialogTheme,
  /// snackBarTheme, chipTheme, button `textStyle`, ...) keeps `fontFamily: null`,
  /// which resolves to Roboto — a font CanvasKit fetches from fonts.gstatic.com
  /// rather than ships. When that fetch is slow or blocked the web build lays
  /// text out correctly and paints no glyphs, so buttons and dialogs render
  /// blank.
  ///
  /// Every `TextStyle` in this file goes through here, `textTheme` included.
  /// The `textTheme` entries are already covered by `ThemeData.fontFamily`, but
  /// routing them through anyway leaves the file with one uniform rule and no
  /// "which of these matter?" judgement call at the next edit.
  static TextStyle _f(TextStyle style) =>
      style.copyWith(fontFamily: fontFamily);

  /// Max width of a floating `SnackBar`.
  ///
  /// Floating snackbars have no intrinsic max width, so on a 1568 px desktop
  /// viewport the chip measured 1538 px — a band across the whole page, painted
  /// over the content it was meant to annotate. Phones use responsive insets;
  /// this cap keeps the same component compact on larger windows.
  static const double snackBarMaxWidth = 480;

  /// Floating snackbar spacing used on compact layouts. Desktop layouts use
  /// [snackBarMaxWidth] instead so messages stay readable without becoming a
  /// full-width band.
  static const EdgeInsets snackBarInsetPadding = EdgeInsets.fromLTRB(
    16,
    8,
    16,
    4,
  );

  /// Applies the one responsive overlay rule that a static [ThemeData] cannot
  /// express: phones need insets, while larger windows benefit from a capped
  /// snackbar chip. All other component styling remains the selected theme.
  static ThemeData withResponsiveOverlays(ThemeData theme, double width) {
    final bool compact = width < 600;
    return theme.copyWith(
      snackBarTheme: theme.snackBarTheme.copyWith(
        width: compact ? null : snackBarMaxWidth,
        insetPadding: compact ? snackBarInsetPadding : null,
      ),
    );
  }

  static const BorderRadius _capsule = BorderRadius.all(Radius.circular(100));
  static const BorderRadius _sheetCorners = BorderRadius.all(
    Radius.circular(30),
  );

  /// Light through one of the website's coloured buttons. A disabled one is not
  /// lit.
  static Widget _litButton(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) {
    if (states.contains(WidgetState.disabled)) {
      return child ?? const SizedBox.shrink();
    }
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: Glass.sheen,
        borderRadius: _capsule,
      ),
      child: child,
    );
  }

  /// The full-size button: blue words on the [main] one, plain on the rest.
  static ButtonStyle _glassButton(Brightness brightness, {bool main = false}) =>
      GlassButtons.style(
        brightness,
        ink: main
            ? GlassButtons.main(brightness)
            : GlassButtons.plain(brightness),
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
        textStyle: _f(
          const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      );

  /// Cancel and OK under a date or time picker, which builds them itself.
  static ButtonStyle? _pickerButton(
    Brightness brightness, {
    bool main = false,
  }) => GlassButtons.enabled
      ? GlassButtons.small(
          brightness,
          ink: main ? GlassButtons.main(brightness) : null,
          height: 36,
          sides: 18,
          fontSize: 14,
          // Keeps them clear of the dialog's round corner.
        ).copyWith(tapTargetSize: MaterialTapTargetSize.padded)
      : null;

  static final ThemeData lightTheme = HapticSplashFactory.applyTo(_light);
  static final ThemeData darkTheme = HapticSplashFactory.applyTo(_dark);

  static final ThemeData _light = ThemeData(
    useMaterial3: true,
    fontFamily: fontFamily,
    brightness: Brightness.light,
    primaryColor: primaryBlue,
    pageTransitionsTheme: _pageTransitionsTheme,
    scaffoldBackgroundColor: Glass.pageLight,
    colorScheme: const ColorScheme.light(
      primary: primaryBlue,
      secondary: primaryBlue,
      surface: Colors.white,
      onSurface: Color(0xFF1E293B),
      outline: Color(0xFFE2E8F0),
    ),
    extensions: const [AppColors.light],
    appBarTheme: AppBarTheme(
      backgroundColor: Glass.pageLight,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        statusBarBrightness: Brightness.light,
        systemNavigationBarColor: Glass.pageLight,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      iconTheme: const IconThemeData(color: Color(0xFF1E293B)),
      titleTextStyle: _f(
        const TextStyle(
          color: Color(0xFF1E293B),
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
      ),
    ),
    cardColor: Glass.cardLight,
    dividerColor: Glass.lineLight,
    textTheme: TextTheme(
      displaySmall: _f(
        const TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.bold,
          color: Color(0xFF1E293B),
          letterSpacing: -0.5,
        ),
      ),
      headlineMedium: _f(
        const TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.bold,
          color: Color(0xFF1E293B),
        ),
      ),
      headlineSmall: _f(
        const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.bold,
          color: Color(0xFF1E293B),
        ),
      ),
      titleLarge: _f(
        const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: Color(0xFF1E293B),
        ),
      ),
      titleMedium: _f(
        const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: Color(0xFF1E293B),
        ),
      ),
      titleSmall: _f(
        const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: Color(0xFF1E293B),
        ),
      ),
      bodyLarge: _f(const TextStyle(fontSize: 16, color: Color(0xFF1E293B))),
      bodyMedium: _f(const TextStyle(fontSize: 14, color: Color(0xFF475569))),
      bodySmall: _f(const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
      labelLarge: _f(
        const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: Color(0xFF1E293B),
        ),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 3,
      shadowColor: const Color(0x4D1B2333),
      surfaceTintColor: Colors.transparent,
      color: Glass.cardLight,
      shape: const GlassBorder(
        borderRadius: AppDimens.brLg,
        brightness: Brightness.light,
      ),
      margin: EdgeInsets.zero,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: GlassButtons.enabled
          ? _glassButton(Brightness.light, main: true)
          : ElevatedButton.styleFrom(
            backgroundColor: primaryBlue,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
            shape: const GlassBorder(
              borderRadius: _capsule,
              brightness: Brightness.light,
              rim: GlassRim.accent,
            ),
            backgroundBuilder: _litButton,
            textStyle: _f(
              const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: GlassButtons.enabled
          ? GlassButtons.style(
              Brightness.light,
              ink: GlassButtons.main(Brightness.light),
            )
          : FilledButton.styleFrom(
            backgroundColor: primaryBlue,
            foregroundColor: Colors.white,
            shape: const GlassBorder(
              borderRadius: _capsule,
              brightness: Brightness.light,
              rim: GlassRim.accent,
            ),
            backgroundBuilder: _litButton,
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: GlassButtons.enabled
          ? _glassButton(Brightness.light)
          : OutlinedButton.styleFrom(
            foregroundColor: primaryBlue,
            backgroundColor: Glass.raised(Brightness.light),
            side: BorderSide.none,
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
            shape: const GlassBorder(
              borderRadius: _capsule,
              brightness: Brightness.light,
              rim: GlassRim.floating,
            ),
            textStyle: _f(
              const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: GlassButtons.enabled
          ? GlassButtons.icon(Brightness.light)
          : null,
    ),
    textButtonTheme: TextButtonThemeData(
      style: GlassButtons.wordsOnly(TextButton.styleFrom(
        foregroundColor: primaryBlue,
        textStyle: _f(
          const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      )),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Glass.sunken(Brightness.light),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: AppDimens.brMd,
        borderSide: const BorderSide(color: Color(0x141B2333)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: AppDimens.brMd,
        borderSide: const BorderSide(color: Color(0x141B2333)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: AppDimens.brMd,
        borderSide: const BorderSide(color: primaryBlue, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: AppDimens.brMd,
        borderSide: const BorderSide(color: Color(0xFFDC2626)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: AppDimens.brMd,
        borderSide: const BorderSide(color: Color(0xFFDC2626), width: 2),
      ),
      labelStyle: _f(const TextStyle(color: Color(0xFF64748B))),
      hintStyle: _f(const TextStyle(color: Color(0xFF94A3B8))),
    ),
    chipTheme: ChipThemeData(
      shape: const GlassBorder(
        borderRadius: _capsule,
        brightness: Brightness.light,
      ),
      side: BorderSide.none,
      backgroundColor: const Color(0xFFF6F7FA),
      selectedColor: const Color(0xFFDBEAFE),
      labelStyle: _f(
        const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: Color(0xFF1E293B),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Glass.floatLight,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: const GlassBorder(
        borderRadius: _sheetCorners,
        brightness: Brightness.light,
        rim: GlassRim.floating,
      ),
      titleTextStyle: _f(
        const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.bold,
          color: Color(0xFF1E293B),
        ),
      ),
      contentTextStyle: _f(
        const TextStyle(fontSize: 14, color: Color(0xFF475569)),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Glass.floatLight,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: GlassBorder(
        borderRadius: _sheetCorners,
        brightness: Brightness.light,
        rim: GlassRim.floating,
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: Glass.floatLight,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      headerBackgroundColor: Colors.transparent,
      headerForegroundColor: const Color(0xFF1E293B),
      dividerColor: Glass.lineLight,
      shape: const GlassBorder(
        borderRadius: _sheetCorners,
        brightness: Brightness.light,
        rim: GlassRim.floating,
      ),
      cancelButtonStyle: _pickerButton(Brightness.light),
      confirmButtonStyle: _pickerButton(Brightness.light, main: true),
    ),
    timePickerTheme: TimePickerThemeData(
      cancelButtonStyle: _pickerButton(Brightness.light),
      confirmButtonStyle: _pickerButton(Brightness.light, main: true),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: const GlassBorder(
        borderRadius: AppDimens.brLg,
        brightness: Brightness.light,
        rim: GlassRim.floating,
      ),
      backgroundColor: const Color(0xFFFDFDFE),
      actionTextColor: primaryBlue,
      contentTextStyle: _f(
        const TextStyle(color: Color(0xFF1E293B), fontSize: 14),
      ),
      insetPadding: snackBarInsetPadding,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Glass.floatLight,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const GlassBorder(
        borderRadius: AppDimens.brLg,
        brightness: Brightness.light,
        rim: GlassRim.floating,
      ),
      textStyle: _f(const TextStyle(color: Color(0xFF1E293B), fontSize: 14)),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      showDuration: const Duration(milliseconds: 1500),
      triggerMode: TooltipTriggerMode.longPress,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      textStyle: _f(const TextStyle(color: Color(0xFF1E293B), fontSize: 12)),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F3F5),
        borderRadius: AppDimens.brSm,
        border: Border.all(color: const Color(0xFFC7CCD4)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      elevation: 0,
      indicatorColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return _f(
            const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: primaryBlue,
            ),
          );
        }
        return _f(const TextStyle(fontSize: 12, color: Color(0xFF64748B)));
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const IconThemeData(color: primaryBlue);
        }
        return const IconThemeData(color: Color(0xFF64748B));
      }),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: primaryBlue,
      linearTrackColor: Color(0x141B2333),
      linearMinHeight: 6,
      borderRadius: _capsule,
    ),
    dividerTheme: const DividerThemeData(
      color: Glass.lineLight,
      thickness: 1,
    ),
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) =>
          const GlassCircle(child: Icon(Icons.arrow_back_rounded, size: 22)),
      closeButtonIconBuilder: (_) =>
          const GlassCircle(child: Icon(Icons.close_rounded, size: 22)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? primaryBlue
            : const Color(0xFFD3D7DF),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      thumbIcon: const WidgetStatePropertyAll(Icon(null)),
    ),
    sliderTheme: const SliderThemeData(
      trackHeight: 6,
      activeTrackColor: primaryBlue,
      inactiveTrackColor: Color(0x1F1B2333),
      thumbShape: GlassSliderThumb(),
      overlayShape: RoundSliderOverlayShape(overlayRadius: 24),
      overlayColor: Colors.transparent,
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    ),
  );

  static final ThemeData _dark = ThemeData(
    useMaterial3: true,
    fontFamily: fontFamily,
    brightness: Brightness.dark,
    primaryColor: primaryBlue,
    pageTransitionsTheme: _pageTransitionsTheme,
    scaffoldBackgroundColor: Glass.pageDark,
    colorScheme: const ColorScheme.dark(
      primary: Glass.accentDark,
      onPrimary: Colors.white,
      secondary: Glass.accentDark,
      onSecondary: Colors.white,
      surface: Color(0xFF121212),
      onSurface: Colors.white,
      outline: Color(0xFF2A2A2A),
    ),
    extensions: const [AppColors.dark],
    appBarTheme: AppBarTheme(
      backgroundColor: Glass.pageDark,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Glass.pageDark,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      iconTheme: const IconThemeData(color: Colors.white),
      titleTextStyle: _f(
        const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
      ),
    ),
    cardColor: Glass.cardDark,
    dividerColor: Glass.lineDark,
    textTheme: TextTheme(
      displaySmall: _f(
        const TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.bold,
          color: Colors.white,
          letterSpacing: -0.5,
        ),
      ),
      headlineMedium: _f(
        const TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.bold,
          color: Colors.white,
        ),
      ),
      headlineSmall: _f(
        const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.bold,
          color: Colors.white,
        ),
      ),
      titleLarge: _f(
        const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
      titleMedium: _f(
        const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
      titleSmall: _f(
        const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
      bodyLarge: _f(const TextStyle(fontSize: 16, color: Colors.white)),
      bodyMedium: _f(const TextStyle(fontSize: 14, color: Colors.white70)),
      bodySmall: _f(const TextStyle(fontSize: 12, color: Colors.white54)),
      labelLarge: _f(
        const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      shadowColor: const Color(0x00000000),
      surfaceTintColor: Colors.transparent,
      color: Glass.cardDark,
      shape: const GlassBorder(
        borderRadius: AppDimens.brLg,
        brightness: Brightness.dark,
      ),
      margin: EdgeInsets.zero,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: GlassButtons.enabled
          ? _glassButton(Brightness.dark, main: true)
          : ElevatedButton.styleFrom(
            backgroundColor: primaryBlue,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
            shape: const GlassBorder(
              borderRadius: _capsule,
              brightness: Brightness.dark,
              rim: GlassRim.accent,
            ),
            backgroundBuilder: _litButton,
            textStyle: _f(
              const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: GlassButtons.enabled
          ? GlassButtons.style(
              Brightness.dark,
              ink: GlassButtons.main(Brightness.dark),
            )
          : FilledButton.styleFrom(
            backgroundColor: primaryBlue,
            foregroundColor: Colors.white,
            shape: const GlassBorder(
              borderRadius: _capsule,
              brightness: Brightness.dark,
              rim: GlassRim.accent,
            ),
            backgroundBuilder: _litButton,
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: GlassButtons.enabled
          ? _glassButton(Brightness.dark)
          : OutlinedButton.styleFrom(
            foregroundColor: Glass.accentDark,
            backgroundColor: Glass.raised(Brightness.dark),
            side: BorderSide.none,
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 24),
            shape: const GlassBorder(
              borderRadius: _capsule,
              brightness: Brightness.dark,
              rim: GlassRim.floating,
            ),
            textStyle: _f(
              const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: GlassButtons.enabled
          ? GlassButtons.icon(Brightness.dark)
          : null,
    ),
    textButtonTheme: TextButtonThemeData(
      style: GlassButtons.wordsOnly(TextButton.styleFrom(
        foregroundColor: Glass.accentDark,
        textStyle: _f(
          const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      )),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Glass.sunken(Brightness.dark),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: AppDimens.brMd,
        borderSide: const BorderSide(color: Color(0x1FFFFFFF)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: AppDimens.brMd,
        borderSide: const BorderSide(color: Color(0x1FFFFFFF)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: AppDimens.brMd,
        borderSide: const BorderSide(color: primaryBlue, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: AppDimens.brMd,
        borderSide: const BorderSide(color: Color(0xFFF87171)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: AppDimens.brMd,
        borderSide: const BorderSide(color: Color(0xFFF87171), width: 2),
      ),
      labelStyle: _f(const TextStyle(color: Colors.white54)),
      hintStyle: _f(const TextStyle(color: Colors.white38)),
    ),
    chipTheme: ChipThemeData(
      shape: const GlassBorder(
        borderRadius: _capsule,
        brightness: Brightness.dark,
      ),
      side: BorderSide.none,
      backgroundColor: const Color(0xFF202125),
      selectedColor: const Color(0xFF1D3461),
      labelStyle: _f(
        const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: Colors.white,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Glass.floatDark,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shape: const GlassBorder(
        borderRadius: _sheetCorners,
        brightness: Brightness.dark,
        rim: GlassRim.floating,
      ),
      titleTextStyle: _f(
        const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.bold,
          color: Colors.white,
        ),
      ),
      contentTextStyle: _f(
        const TextStyle(fontSize: 14, color: Colors.white70),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Glass.floatDark,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: GlassBorder(
        borderRadius: _sheetCorners,
        brightness: Brightness.dark,
        rim: GlassRim.floating,
      ),
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: Glass.floatDark,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      headerBackgroundColor: Colors.transparent,
      headerForegroundColor: Colors.white,
      dividerColor: Glass.lineDark,
      shape: const GlassBorder(
        borderRadius: _sheetCorners,
        brightness: Brightness.dark,
        rim: GlassRim.floating,
      ),
      cancelButtonStyle: _pickerButton(Brightness.dark),
      confirmButtonStyle: _pickerButton(Brightness.dark, main: true),
    ),
    timePickerTheme: TimePickerThemeData(
      cancelButtonStyle: _pickerButton(Brightness.dark),
      confirmButtonStyle: _pickerButton(Brightness.dark, main: true),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: const GlassBorder(
        borderRadius: AppDimens.brLg,
        brightness: Brightness.dark,
        rim: GlassRim.floating,
      ),
      backgroundColor: const Color(0xFF2A2B30),
      actionTextColor: const Color(0xFF8CE0B2),
      contentTextStyle: _f(const TextStyle(color: Colors.white, fontSize: 14)),
      insetPadding: snackBarInsetPadding,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Glass.floatDark,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const GlassBorder(
        borderRadius: AppDimens.brLg,
        brightness: Brightness.dark,
        rim: GlassRim.floating,
      ),
      textStyle: _f(const TextStyle(color: Colors.white, fontSize: 14)),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      showDuration: const Duration(milliseconds: 1500),
      triggerMode: TooltipTriggerMode.longPress,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      textStyle: _f(const TextStyle(color: Colors.white, fontSize: 12)),
      decoration: BoxDecoration(
        color: const Color(0xFF202226),
        borderRadius: AppDimens.brSm,
        border: Border.all(color: const Color(0xFF484D55)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.black,
      elevation: 0,
      indicatorColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return _f(
            const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: primaryBlue,
            ),
          );
        }
        return _f(const TextStyle(fontSize: 12, color: Colors.white54));
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return const IconThemeData(color: primaryBlue);
        }
        return const IconThemeData(color: Colors.white54);
      }),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: primaryBlue,
      linearTrackColor: Color(0x1FFFFFFF),
      linearMinHeight: 6,
      borderRadius: _capsule,
    ),
    dividerTheme: const DividerThemeData(
      color: Glass.lineDark,
      thickness: 1,
    ),
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) =>
          const GlassCircle(child: Icon(Icons.arrow_back_rounded, size: 22)),
      closeButtonIconBuilder: (_) =>
          const GlassCircle(child: Icon(Icons.close_rounded, size: 22)),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Glass.accentDark
            : const Color(0xFF3A3B40),
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      thumbIcon: const WidgetStatePropertyAll(Icon(null)),
    ),
    sliderTheme: const SliderThemeData(
      trackHeight: 6,
      activeTrackColor: primaryBlue,
      inactiveTrackColor: Color(0x29FFFFFF),
      thumbShape: GlassSliderThumb(),
      overlayShape: RoundSliderOverlayShape(overlayRadius: 24),
      overlayColor: Colors.transparent,
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    ),
  );
}
