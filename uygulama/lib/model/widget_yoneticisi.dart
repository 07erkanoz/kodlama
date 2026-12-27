import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../arayuz/gemini_anahtari.dart';
import '../arayuz/ortak.dart';
import '../arayuz/tema.dart';
import '../ekran/kullanim_ekrani.dart';
import '../ekran/oturum_arama.dart';
import '../ekran/canli_masaustu.dart';
import '../ekran/terminal_sayfasi.dart';
import 'kota.dart';
import '../servis/bildirim.dart';
import '../servis/kilit.dart';
import '../servis/kopru_istemci.dart';
import 'bildirim_yoneticisi.dart';
import 'calisma.dart';
import 'widget_akisi.dart';
import '../dil/dil.dart';

/// Ana ekran widget'ını besler: çalışan ajanlar, bekleyen onaylar, son
/// oturumlar ve kota. Durum değiştikçe (kısa bir bekleyişle) özet JSON'u
/// Android tarafına gönderir; widget onu saklayıp çizer (AtolyeWidget.kt).
/// Widget düğmelerinden gelen "yeni", "ara" ve "kullanim" da burada açılır.
class WidgetYoneticisi {
  WidgetYoneticisi(this.c, this.bildirim, this.gezgin) {
    ornek = this;
    c.addListener(guncelle);
    bildirim.onayDegisti.addListener(guncelle);
    bildirim.eylem = _eylem;
    bildirim.komut = komutGonder;
    unawaited(akisSecimi());
    unawaited(ayarlariAl(c));
    guncelle();
    unawaited(_acilistaEylem());
  }

  static WidgetYoneticisi? ornek;

  final Calisma c;
  final BildirimYoneticisi bildirim;
  final GlobalKey<NavigatorState> gezgin;
  Timer? _zaman;
  String _son = '', _sonAkis = '';
  late final akis = WidgetAkisi(c, _akisDegisti);
  Timer? _akisZamani;

  /// Akış değişti: açık duran ayar önizlemesi de yenilensin.
  final akisYenilendi = ValueNotifier(0);

  /// Ana ekrandaki akış widget'larının seçtiği sohbetler.
  Map<int, String?> _secimler = const {};

  /// En çok kaç oturum gönderilir (widget en çok 20 satır gösterir).
  static const _enCok = 20;

  /// Ayar ya da durum değişti: kısa süre içinde gelenler tek gönderimde birleşir.
  void guncelle() {
    if (!Bildirim.destekleniyor) return;
    _zaman?.cancel();
    _zaman = Timer(const Duration(milliseconds: 300), _gonder);
  }

  Future<void> _gonder() async {
    akis.izle(_gosterilenler());
    _akisDegisti();
    final json = jsonEncode(
      ozet(c, bildirim.onaylar, secili: _secimler.values.nonNulls.toSet()),
    );
    if (json == _son) return;
    _son = json;
    if (await Bildirim.widget(json)) {
      _deneme = 0;
    } else if (_son == json) {
      _son = ''; // ulaşmadı: gitti sayılmaz
      _yenidenDene();
    }
  }

  int _deneme = 0;
  Timer? _tekrar;

  /// Widget'a yazılamayan özet, araya yeni değişiklik girmese de yeniden gider
  /// (2, 4, 8… sn; en çok beş kez).
  void _yenidenDene() {
    if (_deneme >= 5) return;
    _tekrar?.cancel();
    _tekrar = Timer(Duration(seconds: 2 << _deneme++), () {
      _akisDegisti();
      guncelle();
    });
  }

  /// Widget'ın kendi penceresinde değişen ayarlar uygulamanınkine geçer.
  static Future<void> ayarlariAl(Calisma c) async {
    if (!Bildirim.destekleniyor) return;
    final yeni = await Bildirim.widgetAyarAl();
    if (yeni.isEmpty) return;
    c.ayarlar.widgetAyarlari = {...c.ayarlar.widgetAyarlari, ...yeni};
    ornek?.guncelle();
    ornek?.akisYenilendi.value++; // açık duran ayar sayfası da görsün
  }

  // --- akış widget'ı

  /// Akış widget'ı eklendi, kaldırıldı ya da başka sohbete geçirildi.
  Future<void> akisSecimi() async {
    if (!Bildirim.destekleniyor) return;
    _secimler = WidgetAkisi.secimler(await Bildirim.widgetListe());
    guncelle();
  }

  Set<String> _gosterilenler() {
    if (_secimler.isEmpty) return const {};
    final bekleyen = _bekleyenler(bildirim.onaylar);
    final sirali = _sirala(c, bekleyen);
    final ayarlar = c.ayarlar.widgetAyarlari;
    return {
      for (final e in _secimler.entries)
        ?WidgetAkisi.gosterilen(
          e.value,
          ayarlar['${e.key}'] ?? ayarlar['genel'],
          sirali,
          bekleyen,
        ),
    };
  }

  /// Yazı akarken olaylar çok sık gelir: widget saniyede en çok bir kez çizilir.
  void _akisDegisti() {
    if (_secimler.isEmpty) return;
    _akisZamani ??= Timer(const Duration(seconds: 1), () async {
      _akisZamani = null;
      final json = jsonEncode(akis.json(bildirim.onaylar));
      if (json == _sonAkis) return;
      _sonAkis = json;
      akisYenilendi.value++;
      if (!await Bildirim.widgetAkis(json) && _sonAkis == json) {
        _sonAkis = '';
        _yenidenDene();
      }
    });
  }

  /// Widget'tan gelen komut ([metin] null: ajanı durdur). Ulaştıysa null,
  /// ulaşmadıysa nedeni.
  Future<String?> komutGonder(String oturum, String? metin) async {
    if (c.baglanti != BaglantiDurumu.bagli) {
      return tx('Köprüye bağlı değil');
    }
    try {
      if (metin == null) {
        await c.istemci.iste('durdur', {'oturum': oturum});
      } else {
        await c.istemci.mesajGonder({
          'oturum': oturum,
          'metin': metin,
          'ekler': const <String>[],
        });
      }
      return null;
    } catch (e) {
      return '$e';
    }
  }

  /// Uygulama widget komutuyla açıldı (kapalıydı ya da kilidi var): sohbet
  /// açılır, kilit açılıp köprü bağlanınca komut gider. Gidemezse yazma
  /// kutusunda durur.
  Future<void> _komutlaAcildi(String ham) async {
    final k = (jsonDecode(ham) as Map).cast<String, dynamic>();
    final oturum = k['oturum'] as String? ?? '';
    final metin = k['metin'] as String?;
    if (oturum.isEmpty) return;
    for (var i = 0; i < 160 && c.baglanti != BaglantiDurumu.bagli; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    unawaited(c.oturumuAc(oturum));
    if (Kilit.ornek case final kilit? when kilit.kilitli) {
      // Kilit ekranı zaten soruyor; açılana dek bekle.
      final acildi = Completer<void>();
      void bak() {
        if (!kilit.kilitli && !acildi.isCompleted) acildi.complete();
      }

      kilit.addListener(bak);
      await acildi.future.timeout(const Duration(minutes: 2), onTimeout: () {});
      kilit.removeListener(bak);
      if (kilit.kilitli) {
        if (metin != null) c.taslakYaz(oturum, metin);
        return;
      }
    }
    final hata = await komutGonder(oturum, metin);
    if (hata == null) return;
    if (metin != null) c.taslakYaz(oturum, metin);
    final g = gezgin.currentState;
    if (g == null || !g.mounted) return;
    ScaffoldMessenger.of(g.context).showSnackBar(
      SnackBar(content: Text(tx('Gönderilemedi: {hata}', {'hata': hata}))),
    );
  }

  static String _kisaAd(String ajan) =>
      ajan.isEmpty ? tx('Ajan') : ajanKisaAdi(ajan);

  static int _renk(String ajan) => Tema.ajanRengi(ajan).toARGB32();

  static String _baslik(Map o) {
    final b = (o['baslik'] as String?)?.trim() ?? '';
    return b.isNotEmpty ? b : (o['goreli'] as String?) ?? '';
  }

  static Set<String> _bekleyenler(
    Map<String, List<Map<String, dynamic>>> onaylar,
  ) => {
    for (final e in onaylar.entries)
      if (e.value.isNotEmpty) e.key,
  };

  static num _zamani(Map o) =>
      (o['guncelleme'] as num?) ?? (o['olusturma'] as num?) ?? 0;

  /// Sıra: onay bekleyenler, çalışanlar, sonra en son güncellenen.
  static List<Map<String, dynamic>> _sirala(Calisma c, Set<String> bekleyen) {
    int oncelik(Map o) => bekleyen.contains(o['id'])
        ? 0
        : o['durum'] == 'calisiyor'
        ? 1
        : 2;
    return [
      for (final o in c.oturumlar)
        if (o['asistan'] != true) o,
    ]..sort((a, b) {
      final p = oncelik(a).compareTo(oncelik(b));
      return p != 0 ? p : _zamani(b).compareTo(_zamani(a));
    });
  }

  /// Widget'ın gösterdiği her şey (test edilebilsin diye ayrı).
  static Map<String, dynamic> ozet(
    Calisma c,
    Map<String, List<Map<String, dynamic>>> onaylar, {
    Set<String> secili = const {},
    Map<String, dynamic>? akislar,
  }) {
    final bekleyen = _bekleyenler(onaylar);
    final oturumlar = _sirala(c, bekleyen);

    Map<String, dynamic>? onay;
    var onaySayisi = 0;
    for (final l in onaylar.values) {
      onaySayisi += l.length;
    }
    final ilkOturum = oturumlar
        .where((o) => bekleyen.contains(o['id']))
        .firstOrNull;
    final ilkId =
        (ilkOturum?['id'] as String?) ??
        onaylar.entries.where((e) => e.value.isNotEmpty).firstOrNull?.key;
    if (ilkId != null) {
      final e = onaylar[ilkId]!.first;
      final o = c.oturumlar.where((x) => x['id'] == ilkId).firstOrNull;
      onay = {
        'oturum': ilkId,
        'rid': e['rid'],
        'kimlik': BildirimYoneticisi.kimlik(ilkId),
        'ajanAdi': _kisaAd((o?['ajan'] as String?) ?? ''),
        'baslik': o == null ? tx('Oturum') : _baslik(o),
        'metin': [
          if ((e['arac'] as String?)?.isNotEmpty == true) e['arac'],
          if ((e['ozet'] as String?)?.isNotEmpty == true) e['ozet'],
        ].join(': '),
      };
    }

    final ayarlar = c.ayarlar.widgetAyarlari;
    // En üsttekiler ve bir widget'ın yalnız onları gösterdiği projelerinkiler.
    final projeler = {for (final a in ayarlar.values) a['proje']};
    final projeden = <Object?, int>{};
    final gonderilen = [
      for (final (i, o) in oturumlar.indexed)
        if (i < _enCok ||
            secili.contains(o['id']) ||
            (projeler.contains(o['goreli']) &&
                (projeden[o['goreli']] = (projeden[o['goreli']] ?? 0) + 1) <=
                    _enCok))
          o,
    ];

    return {
      'bagli': c.baglanti == BaglantiDurumu.bagli,
      'calisan': oturumlar.where((o) => o['durum'] == 'calisiyor').length,
      'onay': onay,
      'onaySayisi': onaySayisi,
      'oturumlar': [
        for (final o in gonderilen)
          {
            'id': o['id'],
            'ajan': o['ajan'],
            'ajanAdi': _kisaAd((o['ajan'] as String?) ?? ''),
            'renk': _renk((o['ajan'] as String?) ?? ''),
            'baslik': _baslik(o),
            'yer': o['goreli'],
            'durum': o['durum'],
            'zaman': _zamani(o),
            'onay': bekleyen.contains(o['id']),
          },
      ],
      'kota': [
        for (final a in kotaSirasi(c.guncelKotalar))
          {
            'ajan': a,
            'ajanAdi': _kisaAd(a),
            'renk': _renk(a),
            'pencereler': [
              for (final p in c.guncelKotalar[a]!.whereType<Map>())
                {
                  'ad': p['ad'],
                  'yuzde': kotaYuzdesi(p),
                  'sifirlanma': p['sifirlanma'],
                },
            ],
          },
      ],
      'akislar': ?akislar,
      'ayar': ayarlar['genel'],
      'ayarlar': ayarlar,
    };
  }

  // --- widget düğmeleri

  Future<void> _acilistaEylem() async {
    final e = await Bildirim.acilisEylem();
    if (e != null) _eylem(e);
  }

  Future<void> _eylem(String e) async {
    if (e == 'widgetYenile') {
      _son = '';
      _sonAkis = '';
      if (c.baglanti == BaglantiDurumu.bagli) {
        await c.yenile();
        unawaited(c.kotaYenile());
      } else {
        await c.yenidenBaglan();
      }
      guncelle();
      return;
    }
    if (e == 'akisSecimi') return akisSecimi();
    if (e == 'widgetAyarDegisti') return ayarlariAl(c);
    // Uygulama yeni açıldıysa gezgin hazır olana kadar bekle.
    for (var i = 0; i < 40 && gezgin.currentState == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final g = gezgin.currentState;
    if (g == null) return;
    if (e.startsWith('akisKomut:')) {
      return _komutlaAcildi(e.substring('akisKomut:'.length));
    }
    switch (e) {
      case 'kullanim':
        g.popUntil((r) => r.isFirst);
        unawaited(
          g.push(MaterialPageRoute(builder: (_) => KullanimEkrani(calisma: c))),
        );
      case 'yeni':
        // Başlangıç ekranı yeni oturumun yeri.
        g.popUntil((r) => r.isFirst);
        c.baslangica();
      case 'ara':
        g.popUntil((r) => r.isFirst);
        if (!c.yetenek('ara')) {
          for (var i = 0; i < 40 && c.baglanti != BaglantiDurumu.bagli; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 250));
          }
        }
        unawaited(
          g.push(MaterialPageRoute(builder: (_) => OturumArama(calisma: c))),
        );
      case 'gemini':
        // Launcher sayfasındaki "Gemini API anahtarı yok" satırı.
        for (var i = 0; i < 80 && c.baglanti != BaglantiDurumu.bagli; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        if (g.mounted) await geminiAnahtariGir(g.context, c);
      case 'masaustu':
        // Simgeye uzun basıp "Bilgisayarı kullan": bağlanınca doğrudan açılır.
        for (var i = 0; i < 80 && !uzakMasaustuVar(c); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        if (!g.mounted) return;
        if (uzakMasaustuVar(c)) {
          await uzakMasaustunuAc(g.context, c);
        } else {
          ScaffoldMessenger.of(g.context).showSnackBar(
            SnackBar(content: Text(tx('Bağlı bir bilgisayar bulunamadı.'))),
          );
        }
      case 'terminal':
        for (var i = 0; i < 80 && terminalMakineleri(c).isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        if (!g.mounted) return;
        if (terminalMakineleri(c).isNotEmpty) {
          await makineTerminaliniAc(g.context, c);
        } else {
          ScaffoldMessenger.of(g.context).showSnackBar(
            SnackBar(content: Text(tx('Bağlı bir bilgisayar bulunamadı.'))),
          );
        }
    }
  }
}
