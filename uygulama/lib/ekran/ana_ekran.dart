import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../arayuz/yazi_boyutu.dart';
import '../arayuz/baglanti_seridi.dart';
import '../arayuz/kilit_kapisi.dart';
import '../arayuz/kota_dugmesi.dart';
import '../servis/kilit.dart';
import '../arayuz/arka_onaylar.dart';
import '../arayuz/kamera.dart';
import '../arayuz/ortak.dart';
import '../arayuz/tema.dart';
import '../arayuz/pencere.dart' show ozelPencereCubugu;
import '../arayuz/yerlesim.dart';
import '../model/calisma.dart';
import '../model/sohbet.dart';
import '../servis/guncelleme.dart';
import 'calisma_alani.dart';
import 'canli_masaustu.dart';
import 'dosyalar.dart';
import 'canli_onizleme.dart';
import 'hafiza_sayfasi.dart';
import 'baslangic_ekrani.dart';
import 'dosya_paneli.dart';
import 'gecis_seridi.dart';
import 'onizleme.dart';
import 'oturum_listesi.dart';
import 'sohbet_gorunumu.dart';
import 'terminal_sayfasi.dart';
import '../dil/dil.dart';
import '../model/yol.dart';

/// Uygulamanın ana düzeni. Ekran boyuna ve katlanır telefonun menteşesine
/// göre değişir; durum ([Calisma]) değişmediği için katlayıp açınca sohbet
/// kaldığı yerden sürer.
///
///   dar (telefon)       : tek panel; oturumlar soldan, dosyalar sağdan
///                         çekmece; önizleme tam sayfa
///   orta (açık katlanır,
///         küçük tablet) : kenar çubuğu | sohbet; dosyalar sağ çekmecede
///   menteşeli katlanır  : sohbet | dosyalar ya da önizleme (menteşeye göre)
///   geniş (tablet)      : kenar çubuğu | sohbet | dosyalar ya da önizleme
class AnaEkran extends StatefulWidget {
  const AnaEkran({super.key, required this.calisma});

  final Calisma calisma;

  @override
  State<AnaEkran> createState() => _AnaEkranState();
}

class _AnaEkranState extends State<AnaEkran> {
  Calisma get calisma => widget.calisma;
  DateTime? _sonGeri;

  /// Android geri tuşu uygulamayı hemen kapatmasın: önce açık çekmece,
  /// sonra önizleme, sonra oturumdan başlangıca döner; başlangıçta iki kez
  /// basınca çıkar.
  void _geri(BuildContext context) {
    final rota = ModalRoute.of(context);
    if (rota != null && rota.willHandlePopInternally) {
      // Açık çekmece (oturumlar ya da dosyalar): onu kapat.
      Navigator.of(context).pop();
      return;
    }
    final c = calisma;
    if (c.onizlenen != null) {
      c.onizle(null);
      return;
    }
    if (c.secili != null) {
      c.baslangica();
      return;
    }
    final simdi = DateTime.now();
    if (_sonGeri != null &&
        simdi.difference(_sonGeri!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _sonGeri = simdi;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(tx('Çıkmak için bir kez daha geri bas')),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  void initState() {
    super.initState();
    _yasam;
    WidgetsBinding.instance.addPostFrameCallback((_) => _guncellemeyeBak());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final k = Kilit.ornek;
      if (k != null && mounted) unawaited(kilidiOner(context, k));
    });
  }

  /// Uygulama günlerce açık kalabilir: öne her gelişinde de bakılır.
  late final _yasam = AppLifecycleListener(onResume: _guncellemeyeBak);

  @override
  void dispose() {
    _yasam.dispose();
    super.dispose();
  }

  /// GitHub'da yeni sürüm var mı (en çok üç saatte bir); varsa söyle.
  Future<void> _guncellemeyeBak() async {
    final a = calisma.ayarlar;
    if (!guncellenebilir || !a.guncellemeDenetle) return;
    final simdi = DateTime.now().millisecondsSinceEpoch;
    if (simdi - a.sonGuncellemeDenetimi <
        const Duration(hours: 3).inMilliseconds) {
      return;
    }
    try {
      await guncellemeDenetle(); // bulunursa yeniSurum'a yazar; şerit onu dinler
      a.sonGuncellemeDenetimi = simdi;
    } catch (_) {
      // Ağ yoksa sessiz geç; Ayarlar'dan elle denetlenebilir.
    }
  }

  final _govde = GlobalKey();
  final _icerik = GlobalKey();

  /// Güncelleme şeridi bu açılışta kapatıldı mı ("Sonra").
  bool _seritKapali = false;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bitti, _) {
        if (!bitti) _geri(context);
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([yeniSurum, guncellemeIndirmesi]),
        builder: (context, _) {
          final yeni = yeniSurum.value;
          final ind = guncellemeIndirmesi.value;
          final serit =
              yeni != null &&
              (!_seritKapali || ind.calisiyor || ind.hata != null);
          final duzen = ListenableBuilder(
            listenable: calisma,
            builder: (context, _) => LayoutBuilder(
              builder: (context, kisit) {
                if (dikeyMentese(context) != null) {
                  return _Katlanir(calisma: calisma);
                }
                return switch (ekranSinifi(kisit.maxWidth)) {
                  EkranSinifi.dar => _Dar(calisma: calisma),
                  EkranSinifi.orta => _Orta(calisma: calisma),
                  // Üç sütun (oturumlar, sohbet, dosyalar) ancak çok geniş
                  // ekranda sığar; açık katlanır telefonun iç ekranında
                  // (~850-1000 dp) sohbet sıkışmasın: dosyalar çekmecede.
                  EkranSinifi.genis =>
                    kisit.maxWidth >= 1100
                        ? _Genis(calisma: calisma)
                        : _Orta(calisma: calisma),
                };
              },
            ),
          );
          // Şerit gelip gidince sohbet baştan kurulmasın: ağacın biçimi hep aynı.
          return Column(
            children: [
              if (serit)
                _GuncellemeSeridi(
                  surum: yeni,
                  durum: ind,
                  kapat: () => setState(() => _seritKapali = true),
                ),
              Expanded(
                key: _govde,
                child: serit
                    ? MediaQuery.removePadding(
                        context: context,
                        removeTop: true,
                        child: KeyedSubtree(key: _icerik, child: duzen),
                      )
                    : TamEkranUstu(
                        child: KeyedSubtree(key: _icerik, child: duzen),
                      ),
              ),
              GecisSeridi(calisma: calisma),
              BaglantiSeridi(calisma: calisma),
            ],
          );
        },
      ),
    );
  }
}

/// Sohbetin üst çubuğu: başlık, ajan ve proje; dosyalar ve menü.
PreferredSizeWidget _ustCubuk(
  BuildContext context,
  Calisma c, {
  bool menu = false,
  bool kenar = false,
  _DosyaDugmesi dosyalar = _DosyaDugmesi.yok,
}) {
  final s = c.secili;
  final t = Theme.of(context);
  final r = t.colorScheme;
  // Tam ekranda ön kamera deliğiyle çakışan düğmeler yana kaçar.
  return PreferredSize(
    preferredSize: const Size.fromHeight(56),
    child: KameradanKac(
      child: _ustCubukIci(
        context,
        c,
        s,
        t,
        r,
        menu: menu,
        kenar: kenar,
        dosyalar: dosyalar,
      ),
    ),
  );
}

AppBar _ustCubukIci(
  BuildContext context,
  Calisma c,
  Sohbet? s,
  ThemeData t,
  ColorScheme r, {
  required bool menu,
  required bool kenar,
  required _DosyaDugmesi dosyalar,
}) {
  return AppBar(
    automaticallyImplyLeading: false,
    toolbarHeight: 56,
    titleSpacing: menu || kenar ? 0 : 20,
    leading: kenar
        ? IconButton(
            tooltip: c.kenarCubugu
                ? tx('Oturum listesini gizle')
                : tx('Oturum listesini göster'),
            onPressed: c.kenarCubuguDegistir,
            icon: Icon(
              c.kenarCubugu ? Icons.menu_open_rounded : Icons.menu_rounded,
            ),
          )
        : menu
        ? Builder(
            builder: (context) => IconButton(
              tooltip: tx('Oturumlar'),
              onPressed: () => Scaffold.of(context).openDrawer(),
              icon: const Icon(Icons.menu_rounded),
            ),
          )
        : null,
    title: KameradanKacanBaslik(
      child: s == null
          ? Text(
              tx('Yeni oturum'),
              style: t.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            )
          : Row(
              children: [
                AjanRozeti(ajan: s.ajan, boyut: 26, calisiyor: s.calisiyor),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        s.baslik,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${ajanAdi(s.ajan)} · ${s.cwd.yolAdi}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.textTheme.bodySmall?.copyWith(
                          color: r.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    ),
    actions: [
      // Yandaki menü açıkken kullanım orada yazar.
      if (!ozelPencereCubugu &&
          c.guncelKotalar.isNotEmpty &&
          !(kenar && c.kenarCubugu))
        KotaDugmesi(calisma: c),
      if (uzakMasaustuVar(c))
        IconButton(
          tooltip: tx('{m} masaüstünü kullan', {
            'm': uzakMasaustleri(c).first.$2,
          }),
          onPressed: () => uzakMasaustunuAc(context, c),
          icon: const Icon(Icons.desktop_windows_outlined),
        ),
      // Dar ekranda sohbet açıkken başlığa yer kalsın: orada ⋯ menüsünde.
      if ((s == null || MediaQuery.sizeOf(context).width >= 600) &&
          dosyalarVar(c))
        IconButton(
          tooltip: tx('Bilgisayarın dosyaları'),
          onPressed: () => dosyalariAc(context, c),
          icon: const Icon(Icons.drive_folder_upload_outlined),
        ),
      if ((s == null || MediaQuery.sizeOf(context).width >= 600) &&
          terminalMakineleri(c).isNotEmpty)
        IconButton(
          tooltip: s != null && s.sunucu == null
              ? tx('Bu projede terminal aç')
              : tx('Terminali aç'),
          onPressed: () => s != null && s.sunucu == null
              ? Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => TerminalSayfasi(calisma: c, cwd: s.cwd),
                  ),
                )
              : makineTerminaliniAc(context, c),
          icon: const Icon(Icons.terminal_rounded),
        ),
      if (s != null)
        IconButton(
          tooltip: tx('Çalışma alanı'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CalismaAlani(calisma: c, sohbet: s),
            ),
          ),
          icon: const Icon(Icons.smart_toy_outlined),
        ),
      if (s != null && dosyalar == _DosyaDugmesi.cekmece)
        Builder(
          builder: (context) => IconButton(
            tooltip: tx('Dosyalar'),
            onPressed: () => Scaffold.of(context).openEndDrawer(),
            icon: const Icon(Icons.folder_open_outlined),
          ),
        ),
      if (s != null && dosyalar == _DosyaDugmesi.panel)
        IconButton(
          tooltip: c.dosyaPaneli
              ? tx('Dosya panelini gizle')
              : tx('Dosya panelini göster'),
          isSelected: c.dosyaPaneli,
          onPressed: c.dosyaPaneliDegistir,
          icon: const Icon(Icons.view_sidebar_outlined),
          selectedIcon: Icon(Icons.view_sidebar, color: r.primary),
        ),
      if (s != null)
        PopupMenuButton<String>(
          tooltip: tx('Diğer'),
          icon: const Icon(Icons.more_horiz),
          onSelected: (v) async {
            if (v == 'yeni') return c.baslangica();
            if (v == 'yazi') return yaziBoyutuAc(context, c);
            if (v == 'dosyalar') return dosyalariAc(context, c);
            if (v == 'terminal') {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => TerminalSayfasi(calisma: c, cwd: s.cwd),
                ),
              );
            }
            if (v == 'hafiza') {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => HafizaSayfasi(calisma: c, oturum: s.id),
                ),
              );
            }
            if (v == 'onizle') {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => CanliOnizleme(calisma: c)),
              );
            }
            if (v == 'catal') {
              try {
                final r = await c.istemci.iste('oturum_catalla', {
                  'oturum': s.id,
                });
                final o = (r['oturum'] as Map).cast<String, dynamic>();
                await c.yenile();
                await c.sec(o);
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(tx('Çatallanamadı: {e}', {'e': e}))),
                  );
                }
              }
              return;
            }
            if (v == 'sil') {
              final evet = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(tx('Oturum silinsin mi?')),
                  content: Text(
                    tx(
                      'Atölye kaydından silinir; klasördeki dosyalara dokunulmaz.',
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(tx('Vazgeç')),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(tx('Sil')),
                    ),
                  ],
                ),
              );
              if (evet == true) await c.oturumSil(s.id);
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'yeni', child: Text(tx('Yeni oturum'))),
            if (s.sunucu == null && c.yetenek('terminal'))
              const PopupMenuItem(value: 'terminal', child: Text('Terminal')),
            if (dosyalarVar(c))
              PopupMenuItem(
                value: 'dosyalar',
                child: Text(tx('Bilgisayarın dosyaları')),
              ),
            if (s.sunucu == null && !s.yanki && c.yetenek('hafiza'))
              PopupMenuItem(value: 'hafiza', child: Text(tx('Proje hafızası'))),
            PopupMenuItem(
              value: 'onizle',
              child: Text(tx('Yerel sunucuyu önizle')),
            ),
            if (s.ajan == 'claude' && !s.yanki && c.yetenek('catal'))
              PopupMenuItem(
                value: 'catal',
                child: Text(tx('Buradan çatalla (kopya sohbet)')),
              ),
            PopupMenuItem(value: 'yazi', child: Text(tx('Yazı boyutu'))),
            PopupMenuItem(value: 'sil', child: Text(tx('Oturumu sil'))),
          ],
        ),
      const SizedBox(width: 6),
    ],
  );
}

enum _DosyaDugmesi { yok, cekmece, panel }

Widget _govde(Calisma c, {void Function(String)? dosyaAc}) {
  final s = c.secili;
  final icerik = s == null
      // Sohbetin makinesine bağlanılıyor: başlangıç ekranı görünüp kaybolmasın.
      ? c.acilan != null
            ? const Center(child: CircularProgressIndicator())
            : BaslangicEkrani(calisma: c)
      : SohbetYazisi(
          oran: c.ayarlar.sohbetYazisi,
          child: SohbetGorunumu(
            key: ValueKey(s.id),
            calisma: c,
            sohbet: s,
            dosyaAc: dosyaAc,
          ),
        );
  // Başka makinelerden gelen onaylar üstte (yalnız birden çok makine varken).
  if (c.makineListesi.length < 2) return icerik;
  return Column(
    children: [
      ArkaOnaylar(calisma: c),
      Expanded(child: icerik),
    ],
  );
}

/// Sağ panel: önizleme açıksa o, değilse dosyalar.
Widget _sagPanel(Calisma c) {
  final s = c.secili!;
  final yol = c.onizlenen;
  if (yol != null) {
    return OnizlemePaneli(calisma: c, yol: yol, kapat: () => c.onizle(null));
  }
  return DosyaPaneli(calisma: c, sohbet: s, ac: c.onizle);
}

void _tamSayfa(BuildContext context, Calisma c, String yol) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => OnizlemeSayfasi(calisma: c, yol: yol),
    ),
  );
}

Widget? _dosyaCekmecesi(BuildContext context, Calisma c, double genislik) {
  final s = c.secili;
  if (s == null) return null;
  return Drawer(
    width: genislik,
    child: Builder(
      builder: (context) => DosyaPaneli(
        calisma: c,
        sohbet: s,
        ac: (yol) {
          Navigator.of(context).pop();
          _tamSayfa(context, c, yol);
        },
      ),
    ),
  );
}

class _Dar extends StatelessWidget {
  const _Dar({required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) {
    final c = calisma;
    return Scaffold(
      appBar: _ustCubuk(
        context,
        c,
        menu: true,
        dosyalar: _DosyaDugmesi.cekmece,
      ),
      drawer: Drawer(
        width: MediaQuery.sizeOf(context).width * .84,
        child: Builder(
          builder: (context) => OturumListesi(
            calisma: c,
            secildi: () => Navigator.of(context).maybePop(),
          ),
        ),
      ),
      endDrawer: _dosyaCekmecesi(
        context,
        c,
        MediaQuery.sizeOf(context).width * .88,
      ),
      body: _govde(c),
    );
  }
}

class _Orta extends StatelessWidget {
  const _Orta({required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) {
    final c = calisma;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: IkiPanel(
        solGenislik: 268,
        solAcik: c.kenarCubugu,
        sol: OturumListesi(calisma: c),
        sag: IcerikYuzeyi(
          kose: c.kenarCubugu || ozelPencereCubugu,
          child: Scaffold(
            // Dosya düğmesi en yakın Scaffold'un çekmecesini açar: çekmece burada
            // olmalı (dıştaki Scaffold'da olunca düğme hiçbir şey yapmıyordu).
            endDrawer: _dosyaCekmecesi(context, c, 380),
            appBar: _ustCubuk(
              context,
              c,
              kenar: true,
              dosyalar: _DosyaDugmesi.cekmece,
            ),
            body: _govde(c),
          ),
        ),
      ),
    );
  }
}

class _Katlanir extends StatelessWidget {
  const _Katlanir({required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) {
    final c = calisma;
    return Scaffold(
      backgroundColor: Colors.transparent,
      drawer: Drawer(
        child: Builder(
          builder: (context) => OturumListesi(
            calisma: c,
            secildi: () => Navigator.of(context).maybePop(),
          ),
        ),
      ),
      body: IkiPanel(
        sol: Scaffold(
          appBar: _ustCubuk(context, c, menu: true),
          body: _govde(c, dosyaAc: c.onizle),
        ),
        sag: c.secili == null
            ? OturumListesi(calisma: c)
            : ColoredBox(color: Zemin.of(context).icerik, child: _sagPanel(c)),
      ),
    );
  }
}

class _Genis extends StatelessWidget {
  const _Genis({required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) {
    final c = calisma;
    final ayrac = VerticalDivider(
      width: 1,
      color: Theme.of(context).colorScheme.outlineVariant,
    );
    final sagAcik = c.secili != null && (c.dosyaPaneli || c.onizlenen != null);
    final sagGenislik = c.onizlenen != null
        ? (MediaQuery.sizeOf(context).width * .38).clamp(380.0, 680.0)
        : 320.0;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Row(
        children: [
          Kayan(
            genislik: c.kenarCubugu ? 280 : 0,
            child: OturumListesi(calisma: c),
          ),
          Expanded(
            child: IcerikYuzeyi(
              kose: c.kenarCubugu || ozelPencereCubugu,
              child: Scaffold(
                appBar: _ustCubuk(
                  context,
                  c,
                  kenar: true,
                  dosyalar: _DosyaDugmesi.panel,
                ),
                body: _govde(c, dosyaAc: c.onizle),
              ),
            ),
          ),
          if (sagAcik) ayrac,
          Kayan(
            sagda: true,
            genislik: sagAcik ? sagGenislik : 0,
            child: c.secili == null
                ? const SizedBox.shrink()
                : ColoredBox(
                    color: Zemin.of(context).icerik,
                    child: _sagPanel(c),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Yeni sürüm var: ana ekranın üstünde, kapatılana dek duran şerit. "İndir ve
/// kur" Ayarlar'dakiyle aynı indirmeyi başlatır, ilerleme burada da görünür.
class _GuncellemeSeridi extends StatelessWidget {
  const _GuncellemeSeridi({
    required this.surum,
    required this.durum,
    required this.kapat,
  });

  final Surum surum;
  final IndirmeDurumu durum;
  final VoidCallback kapat;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final oran = durum.oran;
    return Material(
      color: r.primaryContainer,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.system_update_alt_rounded,
                    color: r.onPrimaryContainer,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          durum.bekliyor
                              ? tx('Güncelleme hazır')
                              : durum.calisiyor
                              ? tx('Güncelleme indiriliyor')
                              : tx('Yeni sürüm var: {ad}', {'ad': surum.ad}),
                          style: t.textTheme.titleSmall?.copyWith(
                            color: r.onPrimaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          durum.bekliyor
                              ? tx('Çalışan iş bitince kurulacak.')
                              : durum.calisiyor
                              ? [
                                  if (oran != null)
                                    tx('%{n}', {
                                      'n': (oran * 100).toStringAsFixed(0),
                                    }),
                                  if (surum.boyut > 0)
                                    '${(surum.boyut / 1e6).toStringAsFixed(0)} MB',
                                ].join(' · ')
                              : durum.hata ??
                                    [
                                      tx('yapı {kod}', {'kod': surum.kod}),
                                      if (surum.boyut > 0)
                                        '${(surum.boyut / 1e6).toStringAsFixed(0)} MB',
                                    ].join(' · '),
                          style: t.textTheme.bodySmall?.copyWith(
                            color: durum.hata != null && !durum.calisiyor
                                ? r.error
                                : r.onPrimaryContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (durum.bekliyor)
                    FilledButton(
                      onPressed: guncellemeyiSimdiKur,
                      child: Text(tx('Şimdi kur')),
                    ),
                  if (!durum.calisiyor) ...[
                    TextButton(onPressed: kapat, child: Text(tx('Sonra'))),
                    FilledButton(
                      onPressed: () => guncellemeyiBaslat(surum),
                      child: Text(
                        durum.hata != null
                            ? tx('Yeniden dene')
                            : tx('İndir ve kur'),
                      ),
                    ),
                  ],
                ],
              ),
              if (durum.calisiyor && !durum.bekliyor) ...[
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: LinearProgressIndicator(value: oran),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
