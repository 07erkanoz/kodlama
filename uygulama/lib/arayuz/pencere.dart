import 'dart:math' as math;
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter/services.dart';

import '../ekran/ayarlar_ekrani.dart';
import '../ekran/kullanim_ekrani.dart';
import '../ekran/oturum_arama.dart';
import '../ekran/oturum_listesi.dart' show BaglantiIsareti;
import '../model/calisma.dart';
import '../model/kota.dart';
import '../model/widget_yoneticisi.dart';
import '../servis/kopru_istemci.dart' show BaglantiDurumu;
import 'mica.dart';
import 'ortak.dart';
import 'profil_secici.dart';
import 'tema.dart';
import '../dil/dil.dart';

/// Linux masaüstünde pencerenin başlık çubuğunu uygulama çizer: GTK'nın
/// çubuğu kaldırıldı (linux/runner/my_application.cc), yerine temaya uyan
/// [PencereCubugu] gelir. Pencere işleri "atolye/pencere" kanalıyla yapılır.
bool get ozelPencereCubugu =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

const _kanal = MethodChannel('atolye/pencere');

/// Pencere büyütülmüş mü (çubuktaki simge için); GTK bildirir.
final pencereBuyuk = ValueNotifier<bool>(false);
bool _dinleniyor = false;
bool? _sonTema;

void _dinle() {
  if (_dinleniyor) return;
  _dinleniyor = true;
  _kanal.setMethodCallHandler((c) async {
    if (c.method == 'buyuk') pencereBuyuk.value = c.arguments == true;
  });
  _kanal
      .invokeMethod<bool>('buyuk')
      .then((v) => pencereBuyuk.value = v ?? false, onError: (_) => false);
}

const _tepsi = MethodChannel('atolye/tepsi');

/// Sistem tepsisi ve masaüstü bildirimleri: Linux (masaustu.cc) ve Windows
/// (windows/runner/masaustu.cpp).
bool get tepsiVar =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows);

/// Linux ve Windows: sistem tepsisi simgesini açar/kapatır; açıkken pencereyi
/// kapatmak onu gizler (uygulama arka planda sürer), tepsiden "Çık" kapatır.
void tepsiAyarla(bool acik) {
  if (!tepsiVar) return;
  _tepsideKal = acik;
  // Pencere kapatılınca Flutter uygulamaya sorar: tepside kalma açıksa çıkma,
  // pencereyi gizle (köprü olayları ve bildirimler sürer).
  _cikisDinleyici ??= AppLifecycleListener(
    onExitRequested: () async {
      if (!_tepsideKal) return AppExitResponse.exit;
      await _tepsi.invokeMethod<void>('gizle').catchError((_) {});
      return AppExitResponse.cancel;
    },
  );
  tepsiDiliniAyarla();
  _tepsi.invokeMethod<void>('kur', acik).catchError((_) {});
}

/// Tepsi menüsünün yazıları seçilen dilde (dil değişince de çağrılır).
void tepsiDiliniAyarla() {
  if (!tepsiVar) return;
  _tepsi
      .invokeMethod<void>('dil', {
        'ac': tx("Atölye'yi aç"),
        'yeni': tx('Yeni oturum'),
        'cik': tx('Çık'),
      })
      .catchError((_) {});
}

bool _tepsideKal = false;
AppLifecycleListener? _cikisDinleyici;

/// GTK'ya koyu tema tercihini bildirir (dosya seçici gibi GTK pencereleri
/// uygulamanın temasına uysun). Linux dışında bir şey yapmaz.
void pencereTemasi(bool koyu) {
  if (!ozelPencereCubugu || _sonTema == koyu) return;
  _sonTema = koyu;
  _kanal.invokeMethod<void>('tema', koyu).catchError((_) {});
}

void _yap(String islem, [Object? arg]) =>
    _kanal.invokeMethod<void>(islem, arg).catchError((_) {});

/// Pencerenin üstündeki çubuk (Linux masaüstü). Boş durmaz: solda Atölye ve
/// köprü bağlantısı, ortada oturum araması (Ctrl+K), sağda çalışan ajanlar,
/// bekleyen onaylar, kota özeti ve ayarlar; en sağda pencere düğmeleri.
/// Boş yerinden sürükleyince pencere taşınır, çift tıklayınca büyür.
class PencereCubugu extends StatelessWidget {
  const PencereCubugu({super.key, required this.calisma, required this.gezgin});

  final Calisma calisma;
  final GlobalKey<NavigatorState> gezgin;

  static const yukseklik = 44.0;

  void _ac(Widget Function() sayfa) {
    final n = gezgin.currentState;
    if (n == null) return;
    n.popUntil((r) => r.isFirst);
    n.push(MaterialPageRoute(builder: (_) => sayfa()));
  }

  void aramayiAc() {
    if (calisma.yetenek('ara')) _ac(() => OturumArama(calisma: calisma));
  }

  Future<void> _oturumaGit(String id) async {
    gezgin.currentState?.popUntil((r) => r.isFirst);
    await calisma.oturumuAc(id);
  }

  Widget _surukle({required Widget child}) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onPanStart: (_) => _yap('surukle'),
    onDoubleTap: () => _yap('buyut'),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    _dinle();
    final t = Theme.of(context);
    final r = t.colorScheme;
    final onaylar = WidgetYoneticisi.ornek?.bildirim;
    return Material(
      color: Zemin.of(context).kenar,
      child: SizedBox(
        height: yukseklik,
        child: LayoutBuilder(
          builder: (context, k) {
            final genis = k.maxWidth >= 860;
            return ListenableBuilder(
              listenable: Listenable.merge([calisma, ?onaylar?.onayDegisti]),
              builder: (context, _) {
                final c = calisma;
                final calisan = c.oturumlar
                    .where((o) => o['durum'] == 'calisiyor')
                    .toList();
                final bekleyen = onaylar?.onaylar ?? const {};
                final onaySayisi = bekleyen.values.fold(
                  0,
                  (n, l) => n + l.length,
                );
                return Row(
                  children: [
                    // Sol: Atölye ve bağlantı (yan panelin genişliğinde).
                    SizedBox(
                      width: genis ? 280 : 210,
                      child: _surukle(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 14, right: 8),
                          child: Row(
                            children: [
                              Image.asset(
                                'assets/ikon/ikon.png',
                                width: 25,
                                height: 25,
                                filterQuality: FilterQuality.medium,
                              ),
                              const SizedBox(width: 9),
                              // Yazı tipi geniş olsa da makine seçiciye yer kalır;
                              // bağlantı kesilince nedeni adın yerine yazılır.
                              if (c.baglanti != BaglantiDurumu.kapali &&
                                  c.baglanti != BaglantiDurumu.yetkisiz)
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: genis ? 130 : 100,
                                  ),
                                  child: Text(
                                    uygulamaAdi,
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              const SizedBox(width: 6),
                              // Yer daralınca önce bağlantının yazısı
                              // kısalır; makine seçici hep görünür.
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (context, yer) => Row(
                                    children: [
                                      Expanded(
                                        child: Align(
                                          alignment: Alignment.centerLeft,
                                          child: ProfilSecici(
                                            calisma: c,
                                            menuBaglami: () =>
                                                gezgin.currentContext,
                                            yonet: () => _ac(
                                              () => AyarlarEkrani(
                                                calisma: c,
                                                kategori: 'cihazlar',
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxWidth: math.max(
                                            34,
                                            yer.maxWidth - 50,
                                          ),
                                        ),
                                        child: BaglantiIsareti(
                                          durum: c.baglanti,
                                          dar: true,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Orta: arama.
                    Expanded(
                      child: _surukle(
                        child: Center(
                          child: c.yetenek('ara')
                              ? ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 460,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    child: _Arama(ac: aramayiAc),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ),
                    // Sağ: durum ve kısayollar.
                    if (calisan.isNotEmpty)
                      _Cip(
                        simge: Icons.bolt_rounded,
                        metin: calisan.length == 1
                            ? tx('{ajan} çalışıyor', {
                                'ajan': ajanAdi(
                                  calisan.first['ajan'] as String? ?? '',
                                ),
                              })
                            : tx('{n} ajan çalışıyor', {'n': calisan.length}),
                        renk: r.primary,
                        ipucu: calisan
                            .map((o) => o['baslik'] as String? ?? '')
                            .join('\n'),
                        bas: () => _oturumaGit(calisan.first['id'] as String),
                      ),
                    if (onaySayisi > 0)
                      _Cip(
                        simge: Icons.front_hand_outlined,
                        metin: onaySayisi == 1
                            ? tx('1 onay bekliyor')
                            : tx('{n} onay bekliyor', {'n': onaySayisi}),
                        renk: const Color(0xFFF59E0B),
                        ipucu: tx('Onay bekleyen oturumu aç'),
                        bas: () => _oturumaGit(bekleyen.keys.first),
                      ),
                    // Sol menü açıkken kullanım orada yazar.
                    if (genis && !c.kenarCubugu && c.guncelKotalar.isNotEmpty)
                      _KotaOzeti(
                        kotalar: c.guncelKotalar,
                        bas: c.yetenek('kullanim')
                            ? () => _ac(() => KullanimEkrani(calisma: c))
                            : null,
                      ),
                    IconButton(
                      tooltip: tx('Ayarlar'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _ac(() => AyarlarEkrani(calisma: c)),
                      icon: const Icon(Icons.settings_outlined, size: 19),
                    ),
                    const SizedBox(width: 6),
                    _Dugme(
                      ipucu: tx('Küçült'),
                      simge: Icons.remove_rounded,
                      bas: () => _yap('kucult'),
                    ),
                    ValueListenableBuilder<bool>(
                      valueListenable: pencereBuyuk,
                      builder: (context, buyuk, _) => _Dugme(
                        ipucu: buyuk
                            ? tx('Eski boyutuna getir')
                            : tx('Ekranı kapla'),
                        simge: buyuk
                            ? Icons.filter_none_rounded
                            : Icons.crop_square_rounded,
                        boyut: buyuk ? 14 : 16,
                        bas: () => _yap('buyut'),
                      ),
                    ),
                    _Dugme(
                      ipucu: tx('Kapat'),
                      simge: Icons.close_rounded,
                      kapat: true,
                      bas: () => _yap('kapat'),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _Arama extends StatelessWidget {
  const _Arama({required this.ac});
  final VoidCallback ac;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return Material(
      color: r.surfaceContainerHighest.withValues(alpha: .6),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: ac,
        child: SizedBox(
          height: 30,
          child: Row(
            children: [
              const SizedBox(width: 10),
              Icon(Icons.search, size: 17, color: r.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tx('Oturumlarda ara'),
                  overflow: TextOverflow.ellipsis,
                  style: t.textTheme.bodySmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
              ),
              Container(
                margin: const EdgeInsets.only(right: 6),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  border: Border.all(color: r.outlineVariant),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  'Ctrl K',
                  style: t.textTheme.labelSmall?.copyWith(
                    color: r.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Cip extends StatelessWidget {
  const _Cip({
    required this.simge,
    required this.metin,
    required this.renk,
    required this.ipucu,
    required this.bas,
  });
  final IconData simge;
  final String metin;
  final Color renk;
  final String ipucu;
  final VoidCallback bas;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Tooltip(
        message: ipucu,
        child: Material(
          color: renk.withValues(alpha: .14),
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: bas,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(simge, size: 15, color: renk),
                  const SizedBox(width: 5),
                  Text(
                    metin,
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(color: renk, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Her ajanın en dolu kota penceresi: "Claude %88 · Codex %35".
class _KotaOzeti extends StatelessWidget {
  const _KotaOzeti({required this.kotalar, this.bas});
  final Map<String, List<dynamic>> kotalar;
  final VoidCallback? bas;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final parcalar = <Widget>[];
    final ipucu = <String>[];
    for (final a in kotaSirasi(kotalar)) {
      final l = kotalar[a] ?? const [];
      var enCok = 0;
      for (final p in l.whereType<Map>()) {
        final k = kotaYuzdesi(p);
        if (k > enCok) enCok = k;
        ipucu.add('${ajanAdi(a)} · ${p['ad']}: ${tx('%{n}', {'n': k})}');
      }
      final renk = enCok >= 90
          ? r.error
          : enCok >= 70
          ? const Color(0xFFF59E0B)
          : r.onSurfaceVariant;
      if (parcalar.isNotEmpty) parcalar.add(const SizedBox(width: 10));
      parcalar.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              a == 'claude'
                  ? 'Claude'
                  : a == 'codex'
                  ? 'Codex'
                  : ajanAdi(a),
              style: t.textTheme.labelSmall?.copyWith(
                color: r.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 4),
            SizedBox(
              width: 34,
              height: 4,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: enCok / 100,
                  color: renk == r.onSurfaceVariant ? r.primary : renk,
                  backgroundColor: r.outlineVariant,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Text(
              tx('%{n}', {'n': enCok}),
              style: t.textTheme.labelSmall?.copyWith(
                color: renk,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }
    return Tooltip(
      message: ipucu.join('\n'),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: bas,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: parcalar),
        ),
      ),
    );
  }
}

/// Pencerenin tamamı: çubuk üstte, büyütülmemişken ince bir kenarlık ve
/// kenarlardan boyutlandırma. Çubuk Navigator'ın dışında olduğu için ipuçları
/// buradaki Overlay'de açılır.
class OzelPencere extends StatelessWidget {
  const OzelPencere({
    super.key,
    required this.calisma,
    required this.gezgin,
    required this.child,
  });
  final Calisma calisma;
  final GlobalKey<NavigatorState> gezgin;
  final Widget child;

  /// Köşe yarıçapı: 0. Flutter'ın Linux çizimi saydam köşeye izin vermiyor.
  static const kose = 0.0;

  @override
  Widget build(BuildContext context) {
    final cubuk = PencereCubugu(calisma: calisma, gezgin: gezgin);
    final r = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            cubuk.aramayiAc,
      },
      child: ValueListenableBuilder<bool>(
        valueListenable: pencereBuyuk,
        builder: (context, buyuk, _) {
          final yaricap = BorderRadius.circular(buyuk ? 0 : kose);
          final icerik = Container(
            foregroundDecoration: buyuk
                ? null
                : BoxDecoration(
                    borderRadius: yaricap,
                    border: Border.all(color: r.outlineVariant),
                  ),
            child: ClipRRect(
              borderRadius: yaricap,
              child: MicaZemin(
                child: Overlay(
                  initialEntries: [
                    OverlayEntry(
                      builder: (context) => Column(
                        children: [
                          cubuk,
                          Expanded(child: child),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          if (buyuk) return icerik;
          // Kenarlardan ve köşelerden boyutlandırma.
          const k = 5.0, kk = 12.0;
          Widget tut(String kenar, MouseCursor imlec) => MouseRegion(
            cursor: imlec,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => _yap('boyutla', kenar),
            ),
          );
          return Stack(
            children: [
              Positioned.fill(child: icerik),
              Positioned(
                left: kk,
                right: kk,
                top: 0,
                height: k,
                child: tut('u', SystemMouseCursors.resizeUpDown),
              ),
              Positioned(
                left: kk,
                right: kk,
                bottom: 0,
                height: k,
                child: tut('a', SystemMouseCursors.resizeUpDown),
              ),
              Positioned(
                top: kk,
                bottom: kk,
                left: 0,
                width: k,
                child: tut('s', SystemMouseCursors.resizeLeftRight),
              ),
              Positioned(
                top: kk,
                bottom: kk,
                right: 0,
                width: k,
                child: tut('g', SystemMouseCursors.resizeLeftRight),
              ),
              Positioned(
                left: 0,
                top: 0,
                width: kk,
                height: kk,
                child: tut('us', SystemMouseCursors.resizeUpLeftDownRight),
              ),
              Positioned(
                right: 0,
                top: 0,
                width: kk,
                height: kk,
                child: tut('ug', SystemMouseCursors.resizeUpRightDownLeft),
              ),
              Positioned(
                left: 0,
                bottom: 0,
                width: kk,
                height: kk,
                child: tut('as', SystemMouseCursors.resizeUpRightDownLeft),
              ),
              Positioned(
                right: 0,
                bottom: 0,
                width: kk,
                height: kk,
                child: tut('ag', SystemMouseCursors.resizeUpLeftDownRight),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Dugme extends StatefulWidget {
  const _Dugme({
    required this.ipucu,
    required this.simge,
    required this.bas,
    this.kapat = false,
    this.boyut = 17,
  });
  final String ipucu;
  final IconData simge;
  final VoidCallback bas;
  final bool kapat;
  final double boyut;

  @override
  State<_Dugme> createState() => _DugmeState();
}

class _DugmeState extends State<_Dugme> {
  bool _ustunde = false;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final zemin = !_ustunde
        ? Colors.transparent
        : widget.kapat
        ? const Color(0xFFE5484D)
        : r.onSurface.withValues(alpha: .08);
    final renk = _ustunde && widget.kapat ? Colors.white : r.onSurfaceVariant;
    return Tooltip(
      message: widget.ipucu,
      waitDuration: const Duration(milliseconds: 600),
      child: MouseRegion(
        onEnter: (_) => setState(() => _ustunde = true),
        onExit: (_) => setState(() => _ustunde = false),
        child: GestureDetector(
          onTap: widget.bas,
          child: Container(
            width: 46,
            height: PencereCubugu.yukseklik,
            color: zemin,
            child: Icon(widget.simge, size: widget.boyut, color: renk),
          ),
        ),
      ),
    );
  }
}
