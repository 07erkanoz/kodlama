import 'dart:async';

import 'package:flutter/widgets.dart';

import '../arayuz/ortak.dart';
import '../servis/bildirim.dart';
import '../servis/kilit.dart';
import '../servis/kopru_istemci.dart';
import 'aktarim.dart';
import 'calisma.dart';
import 'sesli_konusma.dart';
import '../dil/dil.dart';
import 'kota_surdurme.dart';

/// Ajanların durumunu bildirimlere çevirir:
///
/// - Bir ajan (ya da kurulum) çalışırken kalıcı "çalışıyor" bildirimi ve ön plan
///   servisi açık kalır; telefon kilitlense ya da başka uygulamaya geçilse de
///   Atölye'nin süreci yaşar, köprüden gelen olaylar kaçmaz.
/// - Uygulama ekranda değilken ajan onay isterse ya da işi biterse bildirim
///   gelir; dokununca o oturum açılır.
class BildirimYoneticisi {
  /// [ekranda]: Atölye'nin ekranı var mı; motor launcher sayfası için ekransız
  /// da açılır, bildirimler o zaman da gelsin.
  BildirimYoneticisi(this.c, {bool ekranda = true})
    : _onde =
          ekranda ||
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed {
    _yasam = AppLifecycleListener(onStateChange: _yasamDegisti);
    c.addListener(_servisiGuncelle);
    c.kurulum.addListener(_servisiGuncelle);
    SesliKonusma.herhangiAcik.addListener(_servisiGuncelle);
    onayDegisti.addListener(_servisiGuncelle);
    c.aktarimlar.addListener(_servisiGuncelle);
    _aktarimAbone = c.aktarimlar.sonlanan.listen(_aktarimBitti);
    _abone = c.olaylar.listen(_olay);
    _arkaAbone = c.arkaOlaylar.listen(_arkaOlay);
    Bildirim.dinle(
      acildi: _oturumuAc,
      karar: _karar,
      ses: _ses,
      komut: (oturum, metin) async =>
          komut == null ? '' : await komut!(oturum, metin),
      eylem: (e) {
        // Linux tepsisindeki "Yeni oturum" (Android'de widget yöneticisi bağlar).
        if (eylem != null) {
          eylem!(e);
        } else if (e == 'yeni') {
          c.baslangica();
        }
      },
    );
    unawaited(_acilistaOturum());
  }

  final Calisma c;
  late final AppLifecycleListener _yasam;
  StreamSubscription? _abone;
  StreamSubscription? _arkaAbone;
  StreamSubscription? _aktarimAbone;
  bool _onde;
  bool _arkada = false;
  String _sonServis = '';
  final _gosterilen = <int>{};

  /// Oturum → bekleyen onaylar (sırayla); bildirimde ilki gösterilir.
  final _onaylar = <String, List<Map<String, dynamic>>>{};

  /// Bekleyen onaylar (widget da gösterir); değişince [onayDegisti] tetiklenir.
  Map<String, List<Map<String, dynamic>>> get onaylar => _onaylar;
  final onayDegisti = ValueNotifier<int>(0);

  /// Widget düğmeleri ('yeni', 'ara', 'widgetAyarDegisti', 'widgetYenile'); WidgetYoneticisi bağlar.
  void Function(String eylem)? eylem;

  /// Akış widget'ından gelen komut; WidgetYoneticisi bağlar.
  Future<String?> Function(String oturum, String? metin)? komut;

  /// Bildirim kimliği: widget'tan verilen onay da aynı bildirimi kaldırır.
  static int kimlik(String? oturum) => _kimlik(oturum);

  void dispose() {
    _yasam.dispose();
    c.removeListener(_servisiGuncelle);
    c.kurulum.removeListener(_servisiGuncelle);
    SesliKonusma.herhangiAcik.removeListener(_servisiGuncelle);
    _abone?.cancel();
    _arkaAbone?.cancel();
    c.aktarimlar.removeListener(_servisiGuncelle);
    _aktarimAbone?.cancel();
  }

  void _yasamDegisti(AppLifecycleState s) {
    _onde = s == AppLifecycleState.resumed;
    // Bildirim perdesini indirmek de "inactive" yapar; yalnız gerçekten
    // arka plana geçince (hidden/paused) bir kez.
    final arkada =
        s == AppLifecycleState.hidden || s == AppLifecycleState.paused;
    if (arkada) c.aktarimlar.kaydet();
    if (arkada && !_arkada) {
      // Uygulamadan çıkıldı: sen içerdeyken gelmiş, hâlâ bekleyen onaylar da
      // bildirime düşsün (yoksa yalnız bundan sonra gelenler görünürdü).
      for (final o in _onaylar.keys.toList()) {
        _onayGoster(o);
      }
      for (final m in c.arkaMakineler.values) {
        for (final o in m.onaylar.keys.toList()) {
          _arkaOnayGoster(m.id, o);
        }
      }
    }
    _arkada = arkada || (_arkada && !_onde);
    if (_onde) {
      c.oneGeldi();
      // Kullanıcı uygulamaya döndü: bekleyen olay bildirimleri artık gereksiz.
      for (final k in _gosterilen) {
        Bildirim.iptal(k);
      }
      _gosterilen.clear();
    }
  }

  static int _kimlik(String? oturum) =>
      oturum == null ? 90 : 100 + (oturum.hashCode & 0x7fff);

  String _baslik(String? oturum) {
    final o = c.oturumlar.where((x) => x['id'] == oturum).firstOrNull;
    return (o?['baslik'] as String?)?.trim().isNotEmpty == true
        ? o!['baslik'] as String
        : tx('Oturum');
  }

  // --- kalıcı "çalışıyor" bildirimi ve ön plan servisi

  /// Servis yazılanla aynı görünse de yeniden bildirilir (konuşma açılamadı:
  /// mikrofonu bıraksın).
  void servisiYenile() {
    _sonServis = '';
    unawaited(_servisiGuncelle());
  }

  Future<void> _servisiGuncelle() async {
    final calisanlar = [
      for (final o in c.oturumlar)
        if (o['durum'] == 'calisiyor') o,
    ];
    var calisiyor = true;
    var ilerleme = true;
    final ses = SesliKonusma.herhangiAcik.value;
    String baslik, metin;
    String? oturum;
    final aktarim = _aktarimOzeti();
    if (ses) {
      oturum = c.secili?.id;
      baslik = tx('Sesli konuşma sürüyor');
      metin = calisanlar.isNotEmpty
          ? tx('{ajan} çalışıyor', {
              'ajan': ajanAdi(calisanlar.first['ajan'] as String? ?? ''),
            })
          : tx('Ekran kilitliyken de dinliyor');
    } else if (_onaylar.isNotEmpty) {
      // Ajan onay bekliyor: "çalışıyor" demek yanıltır, iş durmuş bekliyor.
      final n = _onaylar.values.fold(0, (t, l) => t + l.length);
      oturum = _onaylar.keys.first;
      ilerleme = false;
      baslik = n == 1 ? tx('Onay bekliyor') : tx('{n} onay bekliyor', {'n': n});
      metin = _onaylar.keys.map(_baslik).join(' · ');
    } else if (calisanlar.isNotEmpty) {
      final ilk = calisanlar.first;
      oturum = ilk['id'] as String?;
      baslik = calisanlar.length == 1
          ? tx('{ajan} çalışıyor', {
              'ajan': ajanAdi(ilk['ajan'] as String? ?? ''),
            })
          : tx('{n} ajan çalışıyor', {'n': calisanlar.length});
      metin = [
        ...calisanlar.map((o) => o['baslik'] as String? ?? ''),
        if (aktarim != null) '${aktarim.$1} ${aktarim.$2}',
      ].join(' · ');
    } else if (aktarim != null) {
      // Aktarım ekran kapalıyken de sürsün: servis ön planda kalır.
      (baslik, metin) = aktarim;
    } else if (c.kurulum.calisiyor) {
      baslik = tx('Kurulum sürüyor');
      metin = c.kurulum.adim;
    } else if (c.yerelMotor.durum.iss ?? c.kurulanAjan case final is_?) {
      // Atölye'nin içindeki Linux: servis açık kalmazsa iş yarıda kesilir.
      baslik = switch (is_) {
        'tasima' => tx('Termux\'takiler getiriliyor'),
        'yedek' => tx('Projeler yedekleniyor'),
        'geri' => tx('Yedek geri yükleniyor'),
        'guncelleme' => tx('Linux güncelleniyor'),
        'silme' => tx('Linux kaldırılıyor'),
        _ => tx('Kurulum sürüyor'),
      };
      metin = c.kurulanAjan == null ? tx('Bu cihaz') : ajanAdi(c.kurulanAjan!);
    } else if (c.yerelMotor.durum.calisan) {
      // Başka makineye geçildi ama bu cihazdaki ajan sürüyor.
      baslik = tx('Bu cihazda bir ajan çalışıyor');
      metin = c.buCihazAdi;
    } else if (c.kurulumAcik) {
      baslik = tx('Kurulum sürüyor');
      metin = tx('Termux köprüyü kuruyor');
    } else if (c.ayarlar.arkaPlandaAcik && c.baglanti == BaglantiDurumu.bagli) {
      // Boşta ama bağlı: küçük, sessiz bildirim; Atölye arka planda yaşar.
      ilerleme = false;
      baslik = tx('Atölye açık');
      final n = c.oturumlar.length;
      metin = n == 0
          ? tx('Köprüye bağlı')
          : n == 1
          ? tx('Köprüye bağlı · 1 oturum')
          : tx('Köprüye bağlı · {n} oturum', {'n': n});
    } else {
      calisiyor = false;
      baslik = metin = '';
    }
    final anahtar = '$calisiyor|$ses|$baslik|$metin';
    if (anahtar == _sonServis) return;
    final ilkKez = calisiyor && !_sonServis.startsWith('true');
    _sonServis = anahtar;
    // İlk kurulumda izin kendi adımında istenir.
    if (ilkKez && _onde && !c.kurulumAcik && !c.ayarlar.bildirimIzniSoruldu) {
      // İlk kez bir iş başladı (kullanıcı ekranda): bildirim iznini bir kez sor.
      c.ayarlar.bildirimIzniSoruldu = true;
      await Bildirim.izinIste();
    }
    await Bildirim.servis(
      calisiyor: calisiyor,
      baslik: baslik,
      metin: metin,
      oturum: oturum,
      ilerleme: ilerleme,
      ses: ses,
    );
  }

  /// Süren dosya aktarımları: başlık, yüzde ve ad.
  (String, String)? _aktarimOzeti() {
    final l = c.aktarimlar.surenler.toList();
    if (l.isEmpty) return null;
    final gonder = l.every((a) => a.gonder), al = l.every((a) => !a.gonder);
    var yapilan = 0, boyut = 0;
    for (final a in l) {
      yapilan += a.yapilan;
      boyut += a.boyut ?? a.yapilan;
    }
    final n = boyut == 0 ? 0 : yapilan * 100 ~/ boyut;
    return (
      gonder
          ? tx('Dosya gönderiliyor')
          : al
          ? tx('Dosya iniyor')
          : tx('Dosya aktarılıyor'),
      [
        l.every((a) => a.bekliyor)
            ? tx('Bağlantı bekleniyor')
            : Dil.ingilizce
            ? '$n%'
            : '%$n',
        l.length == 1 ? l.first.ad : tx('{n} aktarım', {'n': l.length}),
      ].join(' · '),
    );
  }

  /// Uygulama ekranda değilken biten ya da olmayan aktarım haber verilir.
  void _aktarimBitti(Aktarim a) {
    if (_onde) return;
    final hata = a.hal == AktarimHali.hata;
    final kimlik = 60000 + (a.id.hashCode & 0xfff);
    _gosterilen.add(kimlik);
    unawaited(
      Bildirim.goster(
        kimlik: kimlik,
        baslik: hata
            ? tx('Aktarılamadı: {ad}', {'ad': a.ad})
            : a.gonder
            ? tx('Gönderildi: {ad}', {'ad': a.ad})
            : tx('İndi: {ad}', {'ad': a.ad}),
        metin: hata
            ? a.hata ?? ''
            : a.gonder
            ? [a.makineAdi, ?a.uyari].join(' · ')
            : [tx('İndirilenler klasörüne'), ?a.uyari].join(' · '),
      ),
    );
  }

  // --- olay bildirimleri (uygulama ekranda değilken)

  /// Köprünün bekleyen onay listesi: elimizdekinin yerine geçer.
  void _esitle(List onaylar) {
    final eski = {
      for (final l in _onaylar.values)
        for (final x in l) '${x['oturum']}|${x['rid']}',
    };
    final eskiOturumlar = _onaylar.keys.toSet();
    _onaylar.clear();
    for (final x in onaylar.whereType<Map>()) {
      final oturum = x['oturum'] as String?;
      if (oturum == null || x['rid'] == null) continue;
      (_onaylar[oturum] ??= []).add(x.cast<String, dynamic>());
    }
    onayDegisti.value++;
    if (_onde) return;
    for (final o in {...eskiOturumlar, ..._onaylar.keys}) {
      final ilk = _onaylar[o]?.firstOrNull;
      // Yeni çıkan ya da kapanan onayların bildirimi güncellenir.
      if (ilk == null || !eski.contains('$o|${ilk['rid']}')) _onayGoster(o);
    }
  }

  void _olay(Map<String, dynamic> e) {
    if (e['ev'] == 'onaylar_esitle') {
      _esitle(e['onaylar'] as List);
      return;
    }
    final oturum = e['oturum'] as String?;
    // Bekleyen onaylar uygulama öndeyken de izlenir: arka plana geçince
    // bildirimden verilebilsin.
    if (oturum != null) {
      if (e['ev'] == 'onay' && e['rid'] != null) {
        final liste = _onaylar[oturum] ??= [];
        // Eşitleme listesinde zaten varsa (kaçan olaylar yeniden gelirken) ekleme.
        if (liste.any((x) => x['rid'] == e['rid'])) return;
        liste.add(e);
        onayDegisti.value++;
      } else if (e['ev'] == 'onay_kapandi') {
        final liste = _onaylar[oturum];
        final ilkti = liste?.firstOrNull?['rid'] == e['rid'];
        liste?.removeWhere((x) => x['rid'] == e['rid']);
        if (liste != null && liste.isEmpty) _onaylar.remove(oturum);
        onayDegisti.value++;
        if (ilkti && !_onde) _onayGoster(oturum);
        return;
      } else if (e['ev'] == 'bitti') {
        if (_onaylar.remove(oturum) != null) onayDegisti.value++;
      }
    }
    if (_onde) return;
    switch (e['ev']) {
      case 'onay':
        if (_onaylar[oturum]?.firstOrNull == e) _onayGoster(oturum);
      case 'bitti':
        final hata = e['hata'] as String?;
        _goster(
          oturum,
          hata == null
              ? tx('Tamamlandı · {baslik}', {'baslik': _baslik(oturum)})
              : tx('Durdu · {baslik}', {'baslik': _baslik(oturum)}),
          _bitisMetni(e),
        );
      case 'kota_surdu':
        _goster(
          oturum,
          tx('Sürüyor · {baslik}', {'baslik': _baslik(oturum)}),
          _kotaMetni(e),
        );
      // Ajanın tarayıcı denemesi iş sürerken olur; bitince zaten haber verilir.
      case 'onizleme' when e['tur'] != 'tarayici':
        _goster(
          oturum,
          tx('Tasarımlar hazır · {baslik}', {'baslik': _baslik(oturum)}),
          tx('Önizlemek için dokun.'),
        );
      case 'teslim':
        final makine = e['makine'] as String?;
        _goster(
          oturum,
          makine != null
              ? tx('Dosya {makine} makinesine gitti · {baslik}', {
                  'makine': makine,
                  'baslik': _baslik(oturum),
                })
              : e['apk'] == true
              ? tx('APK hazır · {baslik}', {'baslik': _baslik(oturum)})
              : tx('Dosya hazır · {baslik}', {'baslik': _baslik(oturum)}),
          makine != null
              ? '${e['ad'] ?? ''} → ${e['hedef'] ?? '~/Atolye-gelen'}'
              : e['apk'] == true
              ? tx('{ad} — kurmak için dokun.', {'ad': e['ad'] ?? ''})
              : tx('{ad} — açmak için dokun.', {'ad': e['ad'] ?? ''}),
          onemli: makine == null,
        );
      case 'terminal_istek' when e['durum'] == 'bekliyor':
        _goster(
          oturum,
          tx('Terminalde seni bekliyor · {baslik}', {
            'baslik': _baslik(oturum),
          }),
          tx(
            '\$ {komut} — Enter\'a basman, gerekirse parolanı girmen gerekiyor.',
            {'komut': e['komut'] ?? ''},
          ),
          onemli: true,
        );
      case 'kurulum' when e['tur'] == 'bitti':
        final basarili = e['kod'] == 0;
        _goster(
          null,
          basarili ? tx('Kurulum tamamlandı') : tx('Kurulum tamamlanamadı'),
          basarili ? tx('Atölye hazır.') : tx('Ayrıntılar için Atölye\'yi aç.'),
        );
      case 'giris' when e['tur'] == 'bitti' && e['basarili'] == true:
        _goster(
          null,
          tx('{ad} girişi tamamlandı', {
            'ad': girisAdi(e['ajan'] as String? ?? ''),
          }),
          tx('Atölye\'ye dönebilirsin.'),
        );
    }
  }

  /// Oturumun sıradaki onayı, düğmeleriyle; kalmadıysa bildirim kalkar.
  void _onayGoster(String? oturum) {
    final liste = oturum == null ? null : _onaylar[oturum];
    final e = liste?.firstOrNull;
    if (e == null) {
      Bildirim.iptal(_kimlik(oturum));
      return;
    }
    final kalan = liste!.length > 1 ? ' (+${liste.length - 1})' : '';
    _goster(
      oturum,
      '${tx('Onay bekliyor')}$kalan · ${_baslik(oturum)}',
      '${e['arac'] ?? ''}: ${e['ozet'] ?? ''}'.trim(),
      onemli: true,
      rid: e['rid'] as String?,
    );
  }

  // --- arka plandaki makineler (Ofis PC, sunucu): onaylar ve bitenler de bildirilir

  void _arkaOlay(Map<String, dynamic> e) {
    final mid = e['makine'] as String?;
    final oturum = e['oturum'] as String?;
    if (mid == null || oturum == null) return;
    switch (e['ev']) {
      case 'onay':
        if (!_onde) _arkaOnayGoster(mid, oturum);
      case 'onay_kapandi':
        _arkaOnayGoster(mid, oturum);
      case 'bitti' when !_onde:
        final m = c.arkaMakineler[mid];
        final hata = e['hata'] as String?;
        _goster(
          oturum,
          '${hata == null ? tx('Tamamlandı') : tx('Durdu')} · ${c.makineAdi(mid)} · '
          '${m?.baslik(oturum) ?? tx('Oturum')}',
          _bitisMetni(e),
        );
      case 'kota_surdu' when !_onde:
        final m = c.arkaMakineler[mid];
        _goster(
          oturum,
          tx('Sürüyor · {baslik}', {
            'baslik':
                '${c.makineAdi(mid)} · ${m?.baslik(oturum) ?? tx('Oturum')}',
          }),
          _kotaMetni(e),
        );
    }
  }

  static String _bitisMetni(Map<String, dynamic> e) {
    if (KotaDurusu.json(e['kota']) case final k?) {
      return tx('{ajanin} kotası doldu. Sürdürmek için dokun.', {
        'ajanin': ajanin(k.ajan),
      });
    }
    return e['hata'] as String? ??
        tx('Ajan işini bitirdi. Sonucu görmek için dokun.');
  }

  static String _kotaMetni(Map<String, dynamic> e) =>
      tx('{ajanin} kotası açıldı, iş kaldığı yerden sürüyor.', {
        'ajanin': ajanin(e['ajan'] as String? ?? ''),
      });

  void _arkaOnayGoster(String mid, String oturum) {
    final m = c.arkaMakineler[mid];
    final liste = m?.onaylar[oturum];
    final e = liste?.firstOrNull;
    if (m == null || e == null) {
      Bildirim.iptal(_kimlik(oturum));
      return;
    }
    if (_onde) return; // uygulama öndeyken üstteki onay kartı gösterir
    final kalan = liste!.length > 1 ? ' (+${liste.length - 1})' : '';
    _goster(
      oturum,
      '${tx('Onay bekliyor')}$kalan · ${c.makineAdi(mid)} · ${m.baslik(oturum)}',
      '${e['arac'] ?? ''}: ${e['ozet'] ?? ''}'.trim(),
      onemli: true,
      rid: e['rid'] as String?,
    );
  }

  /// Bildirimdeki düğme: kararı sohbetin bulunduğu makinenin köprüsüne ilet.
  Future<void> _karar(String oturum, String rid, String karar) async {
    try {
      await c.onayVer(oturum, rid, karar);
    } catch (_) {
      _goster(
        oturum,
        tx('Onay iletilemedi · {baslik}', {'baslik': _baslik(oturum)}),
        tx('Köprüye ulaşılamadı. Onaylamak için dokun.'),
        onemli: true,
      );
    }
  }

  void _goster(
    String? oturum,
    String baslik,
    String metin, {
    bool onemli = false,
    String? rid,
  }) {
    final kimlik = _kimlik(oturum);
    _gosterilen.add(kimlik);
    Bildirim.goster(
      kimlik: kimlik,
      baslik: baslik,
      metin: metin,
      oturum: oturum,
      onemli: onemli,
      rid: rid,
    );
  }

  // --- bildirime dokununca oturumu aç

  Future<void> _acilistaOturum() async {
    final oturum = await Bildirim.acilisOturumu();
    if (oturum != null) await _oturumuAc(oturum);
    if (await Bildirim.acilisSes()) _ses();
  }

  /// Kulaklık tuşu, "Konuş" kısayolu ya da bildirim düğmesi.
  Future<void> _ses() async {
    for (var i = 0; i < 40 && c.baglanti != BaglantiDurumu.bagli; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    // Kilitliyken bildirimden ya da kulaklıktan ses açılıp ajana iş yaptırılmasın.
    if (Kilit.ornek?.kilitli == true && !await Kilit.ornek!.ac()) return;
    try {
      await c.sesiAcKapat();
    } catch (_) {}
  }

  Future<void> _oturumuAc(String oturum) async {
    // Uygulama yeni açıldıysa köprüye bağlanmasını bekle.
    for (var i = 0; i < 40 && c.baglanti != BaglantiDurumu.bagli; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    await c.oturumuAc(oturum);
  }
}
