import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';

import 'arayuz/tarayici_secenekleri.dart';
import 'servis/tarayici.dart';
import 'arayuz/pencere.dart';
import 'dil/dil.dart';
import 'arayuz/tam_ekran.dart';
import 'arayuz/mica.dart';
import 'arayuz/tema.dart';
import 'arayuz/kilit_kapisi.dart';
import 'servis/guncelleme.dart';
import 'servis/kilit.dart';
import 'ekran/ana_ekran.dart';
import 'ekran/uygulama_izni.dart';
import 'ekran/giris_penceresi.dart';
import 'ekran/yerel_kurulum.dart';
import 'ekran/paylasim_yoneticisi.dart';
import 'model/bildirim_yoneticisi.dart';
import 'model/calisma.dart';
import 'model/launcher_yoneticisi.dart';
import 'model/widget_yoneticisi.dart';
import 'servis/ayarlar.dart';
import 'servis/bildirim.dart';
import 'servis/kanit.dart';
import 'servis/kopru_istemci.dart' show KopruIstemci;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final ayarlar = await Ayarlar.yukle();
  Dil.ayarla(ayarlar.dil);
  KopruIstemci.ulasmayaniSakla(
    ayarlar.ulasmayanMesajlar,
    (v) => ayarlar.ulasmayanMesajlar = v,
  );
  Kanit.sakla(ayarlar.kanitliKopruler, (v) => ayarlar.kanitliKopruler = v);
  tamEkranBaslat(ayarlar.tamEkran);
  tepsiAyarla(ayarlar.tepsideKal);
  final calisma = Calisma(ayarlar);
  final kilit = Kilit.ornek = Kilit(ayarlar);
  // Ajan çalışırken kalıcı bildirim, onay/sonuç bildirimleri; uygulama boyunca yaşar.
  final bildirim = BildirimYoneticisi(
    calisma,
    ekranda: await Bildirim.ekranVar(),
  );
  final gezgin = GlobalKey<NavigatorState>();
  // Ana ekran widget'ı: durumu gönderir, düğmelerini karşılar.
  final widgetlar = WidgetYoneticisi(calisma, bildirim, gezgin);
  // LifeOS Launcher'daki Atölye sayfası.
  LauncherYoneticisi(calisma, bildirim, widgetlar);
  // Paylaş menüsünden gelenler (kurulum bitmişse).
  if (ayarlar.kurulumBitti) PaylasimYoneticisi(calisma, gezgin);
  GirisYoneticisi(calisma, gezgin);
  // Windows'ta güncelleme köprüyü de kapatır: çalışan iş varken beklenir.
  guncellemeMesgul = () async =>
      (await calisma.yereldeIste('durum'))['kesilecek_is'] == true;
  Tarayici.kurdur = (adres) =>
      TarayiciKurPenceresi.goster(gezgin.currentState, adres);
  runApp(AtolyeUygulamasi(calisma: calisma, gezgin: gezgin, kilit: kilit));
}

class AtolyeUygulamasi extends StatefulWidget {
  const AtolyeUygulamasi({
    super.key,
    required this.calisma,
    required this.gezgin,
    this.kilit,
  });
  final Calisma calisma;
  final GlobalKey<NavigatorState> gezgin;
  final Kilit? kilit;

  @override
  State<AtolyeUygulamasi> createState() => _AtolyeUygulamasiState();
}

class _AtolyeUygulamasiState extends State<AtolyeUygulamasi>
    with WidgetsBindingObserver {
  late bool _kurulumBitti = widget.calisma.ayarlar.kurulumBitti;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_kurulumBitti) {
      widget.calisma.baslat();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (widget.gezgin.currentState case final g?) {
          unawaited(YerelKurulum.gecisiOner(g, widget.calisma));
        }
      });
    }
    _uygulamaIzni = UygulamaIzniDinleyici(widget.calisma, widget.gezgin);
  }

  late final UygulamaIzniDinleyici _uygulamaIzni;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _uygulamaIzni.dispose();
    super.dispose();
  }

  /// Öne gelince: duvar kâğıdı değiştiyse zemin de değişir.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(Mica.ornek.yenile());
  }

  /// Cihazın dili değişti: "sistem" seçiliyse uygulama da değişir.
  @override
  void didChangeLocales(List<Locale>? locales) {
    if (Dil.secim == 'sistem' && Dil.ayarla('sistem')) {
      widget.calisma.dilKopruyeBildir();
      setState(() {});
      Dil.hepsiniYenile();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.calisma,
      builder: (context, _) {
        final saydam = widget.calisma.zeminSaydamligi;
        final acildi = Tema.saydam == 0 && saydam > 0;
        Tema.saydam = saydam;
        Tema.ustPay = ozelPencereCubugu ? PencereCubugu.yukseklik : 0;
        Mica.ornek.renkSec(widget.calisma.ayarlar.micaRengi);
        if (acildi) unawaited(Mica.ornek.yenile());
        return _uygulama();
      },
    );
  }

  Widget _uygulama() => MaterialApp(
    title: uygulamaAdi,
    navigatorKey: widget.gezgin,
    debugShowCheckedModeBanner: false,
    locale: Locale(Dil.kod),
    supportedLocales: const [Locale('tr'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: Tema.acik(),
    darkTheme: Tema.koyu(),
    themeMode: switch (widget.calisma.tema) {
      ThemeModeSecimi.acik => ThemeMode.light,
      ThemeModeSecimi.koyu => ThemeMode.dark,
      ThemeModeSecimi.sistem => ThemeMode.system,
    },
    builder: (context, child) {
      // Linux'ta başlık çubuğunu uygulama çizer; GTK pencereleri de
      // açık/koyu temayı izler.
      final kilit = widget.kilit;
      // Motor launcher sayfası için ekransız açıldı: ekran gelene dek
      // çizecek yer yok.
      if (Bildirim.destekleniyor && MediaQuery.sizeOf(context).isEmpty) {
        return const SizedBox.shrink();
      }
      if (!ozelPencereCubugu) {
        return kilit == null || !Kilit.destekleniyor
            ? child!
            : KilitKapisi(kilit: kilit, child: child!);
      }
      pencereTemasi(Theme.of(context).brightness == Brightness.dark);
      return OzelPencere(
        calisma: widget.calisma,
        gezgin: widget.gezgin,
        child: child!,
      );
    },
    // Son makine de kaldırıldıysa nerede çalışılacağı yeniden sorulur.
    home: _kurulumBitti && !widget.calisma.makinesiz
        ? AnaEkran(calisma: widget.calisma)
        : IlkKurulum(
            calisma: widget.calisma,
            bitti: () {
              // Paylaş menüsü ilk kurulumdan hemen sonra da çalışsın.
              if (!_kurulumBitti) {
                PaylasimYoneticisi(widget.calisma, widget.gezgin);
              }
              setState(() => _kurulumBitti = true);
              widget.calisma.baslat();
            },
          ),
  );
}
