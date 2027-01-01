import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import 'mica.dart';

/// Pencerenin katmanları. Mica varken [kenar] ve [icerik] arkadaki zemini
/// geçirir; [cekmece] ve [kat] hep opaktır.
@immutable
class Zemin extends ThemeExtension<Zemin> {
  const Zemin({
    required this.kenar,
    required this.icerik,
    required this.cekmece,
    required this.kat,
  });

  /// Başlık çubuğu ve sol menü.
  final Color kenar;

  /// Sohbet ve sayfalar.
  final Color icerik;

  /// Dar ekranda açılan çekmece.
  final Color cekmece;

  /// Üstte açılanlar: pencere, menü, alttan açılan panel.
  final Color kat;

  static Zemin of(BuildContext context) =>
      Theme.of(context).extension<Zemin>() ??
      Tema._zemin(Theme.of(context).brightness == Brightness.dark, 0);

  @override
  Zemin copyWith() => this;

  @override
  Zemin lerp(Zemin? o, double t) => o == null
      ? this
      : Zemin(
          kenar: Color.lerp(kenar, o.kenar, t)!,
          icerik: Color.lerp(icerik, o.icerik, t)!,
          cekmece: Color.lerp(cekmece, o.cekmece, t)!,
          kat: Color.lerp(kat, o.kat, t)!,
        );
}

/// Atölye'nin teması: nötr gri yüzeyler, tek bir vurgu rengi (indigo).
/// Renk tohumundan üretilen pastel tonlar yerine elle seçilmiş renkler;
/// bir geliştirme aracında içerik öne çıksın, arayüz geri planda kalsın.
abstract final class Tema {
  /// Zeminin saydamlığı: 0 düz zemin, 1 en saydam ([Mica]).
  static double saydam = 0;

  /// Sayfaların üstünde kalan başlık çubuğunun boyu (Linux): mica çubukla
  /// sayfada aynı resmin devamı olsun.
  static double ustPay = 0;

  static ColorScheme _renkler(bool koyu, double s) {
    Color k(int renk, [double a = 1]) => Color(renk).withValues(alpha: a);
    final duz = s == 0;
    // Kartlar: saydamlık arttıkça arkadan renk alır, yazı hep okunur kalır.
    final kart = duz ? 1.0 : (koyu ? .62 - .22 * s : .78 - .2 * s);
    return koyu
        ? ColorScheme(
            brightness: Brightness.dark,
            primary: k(0xFFA5A3FF),
            onPrimary: k(0xFF0E0E12),
            primaryContainer: k(0xFF35336B),
            onPrimaryContainer: k(0xFFE4E3FF),
            secondary: k(0xFFA1A1AA),
            onSecondary: k(0xFF0E0E12),
            secondaryContainer: duz ? k(0xFF2A2C35) : k(0xFFFFFFFF, .12),
            onSecondaryContainer: k(0xFFF1F1F4),
            tertiary: k(0xFF5EEAD4),
            onTertiary: k(0xFF0E0E12),
            error: k(0xFFF87171),
            onError: k(0xFF0E0E12),
            errorContainer: k(0xFF3A1D1F),
            onErrorContainer: k(0xFFFECACA),
            surface: k(0xFF15161B),
            onSurface: k(0xFFF1F1F4),
            onSurfaceVariant: k(0xFFB4B6C2),
            surfaceContainerLowest: k(0xFF101116, duz ? 1 : .55),
            surfaceContainerLow: k(0xFF22242C, kart),
            surfaceContainer: k(0xFF282A33, kart),
            surfaceContainerHigh: k(0xFF2F323C, duz ? 1 : kart + .15),
            surfaceContainerHighest: k(0xFF3A3D49, duz ? 1 : kart + .15),
            outline: k(0xFF858895),
            outlineVariant: duz ? k(0xFF30323C) : k(0xFFFFFFFF, .10),
            inverseSurface: k(0xFFE6E6E9),
            onInverseSurface: k(0xFF16161A),
            inversePrimary: k(0xFF4B45D6),
            shadow: k(0xFF000000),
            scrim: k(0xFF000000),
            surfaceTint: Colors.transparent,
          )
        : ColorScheme(
            brightness: Brightness.light,
            primary: k(0xFF4B45D6),
            onPrimary: k(0xFFFFFFFF),
            primaryContainer: k(0xFFE2E1FF),
            onPrimaryContainer: k(0xFF241F78),
            secondary: k(0xFF52525B),
            onSecondary: k(0xFFFFFFFF),
            secondaryContainer: duz ? k(0xFFEAEBF2) : k(0xFFFFFFFF, .75),
            onSecondaryContainer: k(0xFF17181D),
            tertiary: k(0xFF0F766E),
            onTertiary: k(0xFFFFFFFF),
            error: k(0xFFDC2626),
            onError: k(0xFFFFFFFF),
            errorContainer: k(0xFFFEF2F2),
            onErrorContainer: k(0xFF7F1D1D),
            surface: k(0xFFFCFCFE),
            onSurface: k(0xFF17181D),
            onSurfaceVariant: k(0xFF50525E),
            surfaceContainerLowest: k(0xFFFFFFFF, duz ? 1 : .8),
            surfaceContainerLow: k(0xFFFFFFFF, kart),
            surfaceContainer: k(0xFFF3F3F8, kart),
            surfaceContainerHigh: k(0xFFEAEBF2, duz ? 1 : kart + .1),
            surfaceContainerHighest: k(0xFFE0E1EB, duz ? 1 : kart + .1),
            outline: k(0xFF7C7F8D),
            outlineVariant: duz ? k(0xFFE3E4EC) : k(0xFF1A1C2C, .10),
            inverseSurface: k(0xFF18181B),
            onInverseSurface: k(0xFFF7F7F8),
            inversePrimary: k(0xFFA5A3FF),
            shadow: k(0xFF000000),
            scrim: k(0xFF000000),
            surfaceTint: Colors.transparent,
          );
  }

  static Zemin _zemin(bool koyu, double s) => s == 0
      ? Zemin(
          kenar: koyu ? const Color(0xFF1B1C22) : const Color(0xFFF1F2F7),
          icerik: koyu ? const Color(0xFF15161B) : const Color(0xFFFCFCFE),
          cekmece: koyu ? const Color(0xFF1B1C22) : const Color(0xFFF1F2F7),
          kat: koyu ? const Color(0xFF22242C) : const Color(0xFFFFFFFF),
        )
      : Zemin(
          kenar: (koyu ? const Color(0xFF17181E) : const Color(0xFFF1F2F8))
              .withValues(alpha: (koyu ? .82 : .84) - .78 * s),
          icerik: (koyu ? const Color(0xFF15161B) : const Color(0xFFFDFDFF))
              .withValues(alpha: (koyu ? .94 : .93) - .62 * s),
          cekmece: koyu ? const Color(0xFF1E2635) : const Color(0xFFE6EDF8),
          kat: koyu ? const Color(0xFF2B2D37) : const Color(0xFFFFFFFF),
        );

  /// Tema her bildirimde yeniden istenir; aynı nesne verilmezse ekranın
  /// tamamı boşuna yeniden kurulurdu.
  static final _kurulu = <(bool, double), ThemeData>{};
  static ThemeData _al(bool koyu) {
    final a = (koyu, saydam);
    final t = _kurulu[a];
    if (t != null) return t;
    if (_kurulu.length > 8)
      _kurulu.clear(); // saydamlık kaydırılırken birikmesin
    return _kurulu[a] = _kur(_renkler(koyu, saydam), _zemin(koyu, saydam));
  }

  static ThemeData koyu() => _al(true);
  static ThemeData acik() => _al(false);

  static ThemeData _kur(ColorScheme r, Zemin z) {
    final yuvarlak = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    return ThemeData(
      colorScheme: r,
      extensions: [z],
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: MicaGecisi(
            PredictiveBackPageTransitionsBuilder(),
          ),
          TargetPlatform.linux: MicaGecisi(ZoomPageTransitionsBuilder()),
          TargetPlatform.windows: MicaGecisi(ZoomPageTransitionsBuilder()),
          TargetPlatform.macOS: MicaGecisi(CupertinoPageTransitionsBuilder()),
          TargetPlatform.iOS: MicaGecisi(CupertinoPageTransitionsBuilder()),
        },
      ),
      // Sayfanın içerik katmanı: mica varken arkasındaki zemini geçirir.
      scaffoldBackgroundColor: z.icerik,
      canvasColor: z.kat,
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
      dividerTheme: DividerThemeData(color: r.outlineVariant, space: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: r.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        shape: Border(bottom: BorderSide(color: r.outlineVariant)),
        titleTextStyle: TextStyle(
          fontSize: 15.5,
          fontWeight: FontWeight.w600,
          color: r.onSurface,
        ),
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: z.cekmece,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(),
        endShape: const RoundedRectangleBorder(),
      ),
      cardTheme: CardThemeData(
        color: r.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: r.outlineVariant),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: z.kat,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: r.outlineVariant),
        ),
      ),
      // Başka bir şeyin üstünde açılanlar saydam olmaz: alttaki yazı karışmasın.
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: z.kat,
        modalBackgroundColor: z.kat,
        surfaceTintColor: Colors.transparent,
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(z.kat),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        ),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: z.kat,
        surfaceTintColor: Colors.transparent,
      ),
      timePickerTheme: TimePickerThemeData(backgroundColor: z.kat),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: r.primary,
        foregroundColor: r.onPrimary,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: z.kat,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: r.outlineVariant),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: yuvarlak,
          minimumSize: const Size(0, 42),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: yuvarlak,
          minimumSize: const Size(0, 42),
          foregroundColor: r.onSurface,
          side: BorderSide(color: r.outlineVariant),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(shape: yuvarlak),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: r.onSurfaceVariant),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: r.surfaceContainer,
        side: BorderSide(color: r.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        // Yazı tipi temadan gelmezse çip başka tiple çizilir.
        labelStyle: Typography.material2021(platform: defaultTargetPlatform)
            .black
            .labelLarge
            ?.copyWith(
              fontSize: 12.5,
              letterSpacing: 0,
              fontWeight: FontWeight.w400,
              color: r.onSurface,
            ),
        iconTheme: IconThemeData(color: r.onSurfaceVariant, size: 16),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: r.surfaceContainer,
        isDense: true,
        hintStyle: TextStyle(color: r.onSurfaceVariant),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: r.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: r.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: r.primary, width: 1.4),
        ),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        selectedTileColor: r.surfaceContainerHigh,
        selectedColor: r.onSurface,
        iconColor: r.onSurfaceVariant,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: r.onSurface,
        unselectedLabelColor: r.onSurfaceVariant,
        indicatorColor: r.primary,
        dividerColor: r.outlineVariant,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: r.primaryContainer,
          selectedForegroundColor: r.onPrimaryContainer,
          side: BorderSide(color: r.outlineVariant),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: r.inverseSurface,
        contentTextStyle: TextStyle(color: r.onInverseSurface),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: r.primary),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: r.inverseSurface,
          borderRadius: BorderRadius.circular(6),
        ),
        textStyle: TextStyle(color: r.onInverseSurface, fontSize: 12),
      ),
    );
  }

  /// Ajanların küçük kimlik renkleri (yalnız rozet harfinde).
  static Color ajanRengi(String ajan) => switch (ajan) {
    'claude' => const Color(0xFFD97757),
    'agy' => const Color(0xFF5B8DEF),
    'opencode' => const Color(0xFFB8BCC6),
    'gemini' => const Color(0xFF8E75F0),
    'kendi' => const Color(0xFF8B8B99),
    _ => const Color(0xFF10A37F),
  };
}
