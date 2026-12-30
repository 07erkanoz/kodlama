import 'dart:async';
import 'dart:math' as math;

import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../servis/kopru_istemci.dart';
import 'bildirim_yoneticisi.dart';
import 'calisma.dart';
import 'sohbet.dart';
import 'kota_surdurme.dart';

/// Akış widget'ının gösterdiği sohbetler: her biri köprüden canlı izlenir ve
/// son adımları kısa satırlara çevrilir. Ana ekranda akış widget'ı yoksa
/// hiçbir sohbet yüklenmez.
///
/// [sayfa]: LifeOS Launcher'daki Atölye sayfası için. Yazılar kesilmeden gider;
/// sohbetler bu cihazdaki kayıttan açılır ve son bakılanlar bellekte kalır.
class WidgetAkisi {
  WidgetAkisi(this.c, this.degisti, {this.sayfa = false});

  final Calisma c;
  final bool sayfa;

  /// Satırlar değişti (sık çağrılır; gönderen birleştirir).
  final void Function() degisti;

  /// Gösterilenler, sayfada bir de son bakılanlar (en son bakılan sonda).
  final _izlenen = <String, Sohbet>{};
  Set<String> _onde = const {};
  KopruIstemci? _istemci;
  bool _bagliydi = false;

  /// Widget en çok bu kadar satır gösterir.
  static const enCok = 24;

  /// Sayfa kayar: daha çok adım gider.
  static const _sayfaEnCok = 60;

  /// Sayfadaki yazıların toplam sınırı (harf): akış Android'de uygulamalar
  /// arası tek iletiyle gider, büyüğü hiç ulaşmaz.
  static const _sayfaHarf = 60000, _yaziHarf = 20000;

  /// Sayfada son bakılan kaç sohbet bellekte kalır.
  static const _sicak = 4;

  /// Ana ekrandaki akış widget'ları: hangi sohbeti gösterdikleri (null:
  /// kendiliğinden, listenin başındaki).
  static Map<int, String?> secimler(List<Map<String, dynamic>> widgetlar) => {
    for (final w in widgetlar)
      if (w['tur'] == 'akis' && w['kimlik'] is int)
        w['kimlik'] as int: w['oturum'] as String?,
  };

  /// Widget'ın gösterdiği sohbet; AtolyeWidget.kt'deki seçimle aynı kural:
  /// seçilen duruyorsa o, yoksa ayarına uyan ilk sohbet.
  static String? gosterilen(
    String? secili,
    Map<String, dynamic>? ayar,
    List<Map<String, dynamic>> sirali,
    Set<String> bekleyen,
  ) {
    if (secili != null && sirali.any((o) => o['id'] == secili)) return secili;
    final proje = ayar?['proje'] as String? ?? '';
    final yalniz = ayar?['yalnizCalisan'] == true;
    return sirali
            .where(
              (o) =>
                  (proje.isEmpty || o['goreli'] == proje) &&
                  (!yalniz ||
                      bekleyen.contains(o['id']) ||
                      o['durum'] == 'calisiyor'),
            )
            .firstOrNull?['id']
        as String?;
  }

  /// İzlenecek sohbetleri kurar; artık gösterilmeyenleri bırakır.
  void izle(Set<String> istenen) {
    final bagli = c.baglanti == BaglantiDurumu.bagli;
    if (!identical(_istemci, c.istemci)) {
      // Başka köprüye geçildi: eskisinin sohbetleri onunla birlikte gider.
      _birak(_izlenen.keys.toList());
      _istemci = c.istemci;
      _bagliydi = false;
    }
    _gecir(istenen);
    if (!bagli) {
      _bagliydi = false;
      // Arada olanlar kaçıyor: bağlanınca gelen ilk olay boşluğu atlamasın.
      for (final s in _izlenen.values) {
        s.eskidi = true;
      }
      return;
    }
    // Bağlantı kopup geldi: arada kaçanlar yalnız fark olarak istenir.
    final yeniden = !_bagliydi;
    _bagliydi = true;
    if (yeniden) {
      for (final s in _izlenen.values) {
        s.eskidi = true;
      }
    }
    for (final id in istenen) {
      final ozet = c.oturumlar.where((o) => o['id'] == id).firstOrNull;
      if (ozet == null) continue;
      final var_ = _izlenen[id];
      if (var_ == null) {
        final s = _izlenen[id] = Sohbet(c.istemci, {
          ...ozet,
        }, onbellek: sayfa ? c.onbellek : null);
        s.addListener(degisti);
        unawaited(s.gecmisiYukle());
      } else if (yeniden) {
        unawaited(var_.gecmisiYukle());
      }
    }
  }

  /// Sayfada bırakılan sohbet hemen kapanmaz: canlı olayları almayı sürdürür
  /// (zaten geliyorlar), geri dönünce beklenmeden görünür.
  void _gecir(Set<String> istenen) {
    final onceki = _onde;
    _onde = istenen;
    for (final id in onceki.difference(istenen)) {
      final s = _izlenen.remove(id);
      if (s == null) continue;
      _izlenen[id] = s
        ..removeListener(degisti)
        ..arkayaGec();
    }
    final duran = {for (final o in c.oturumlar) o['id']};
    final eskiler = [
      for (final id in _izlenen.keys)
        if (!istenen.contains(id)) id,
    ];
    final fazla = eskiler.length - (sayfa ? _sicak : 0);
    _birak([
      for (final (i, id) in eskiler.indexed)
        if (i < fazla || !duran.contains(id)) id,
    ]);
    for (final id in istenen.difference(onceki)) {
      final s = _izlenen[id];
      final ozet = c.oturumlar.where((o) => o['id'] == id).firstOrNull;
      if (s == null || ozet == null) continue;
      s
        ..addListener(degisti)
        ..oneGec({...ozet});
    }
  }

  void _birak(List<String> kimlikler) {
    for (final id in kimlikler) {
      _izlenen.remove(id)
        ?..removeListener(degisti)
        ..dispose();
    }
  }

  void kapat() {
    _birak(_izlenen.keys.toList());
    _onde = const {};
  }

  static final _istendi = Expando<DateTime>();

  /// Geçmişte kısaltılmış gelen, gösterilen kullanıcı mesajının tamamı istenir;
  /// gelince sohbet değişir ve akış yeniden gönderilir.
  void _tamamla(KullaniciOge o) {
    final t = o.tamamla;
    if (t == null || c.baglanti != BaglantiDurumu.bagli) return;
    final simdi = DateTime.now();
    // Alınamadıysa yarım dakikada bir yeniden.
    if (_istendi[o]?.isAfter(simdi.subtract(const Duration(seconds: 30))) ??
        false) {
      return;
    }
    _istendi[o] = simdi;
    unawaited(t().catchError((_) {}));
  }

  /// Gösterilenler ve yüklenmeleri: değişince beklenmeden gönderilir.
  String get asama => [
    for (final id in _onde)
      if (_izlenen[id] case final s?)
        '$id ${s.ogeler.isEmpty} ${s.yukleniyor} ${s.tazeleniyor}',
  ].join();

  /// Widget'a giden akışlar: sohbet kimliği → satırlar, ne yaptığı, onayı.
  Map<String, dynamic> json(Map<String, List<Map<String, dynamic>>> onaylar) {
    return {
      for (final MapEntry(key: id, value: s) in _izlenen.entries)
        if (_onde.contains(id))
          id: {
            'satirlar': satirlar(
              s,
              tam: sayfa,
              gosterilen: sayfa ? _tamamla : null,
            ),
            'etkinlik': s.etkinlik?.metin,
            if (sayfa) 'simdi': simdi(s),
            'yukleniyor': s.yukleniyor && s.ogeler.isEmpty,
            if (s.yuklemeHatasi != null && s.ogeler.isEmpty) 'hata': true,
            if (onaylar[id]?.firstOrNull case final e?)
              'onay': {
                'rid': e['rid'],
                'kimlik': BildirimYoneticisi.kimlik(id),
                'sayi': onaylar[id]!.length,
                'arac': e['arac'] ?? '',
                'metin': sayfa
                    ? _kes('${e['ozet'] ?? ''}'.trim(), 4000)
                    : _kisa('${e['ozet'] ?? ''}', 200),
              },
          },
    };
  }

  // --- satırlar

  /// Sohbetin son adımları, eskiden yeniye: t (tür), m (metin), e (sağdaki
  /// kısa ek: değişen satır sayısı, "hata"). [tam]: yazılar paragraflarıyla,
  /// kesilmeden (Launcher sayfası); orada adımlar değil, yalnız mesajlar,
  /// düşünceler, hatalar ve dosyalar gider.
  static List<Map<String, dynamic>> satirlar(
    Sohbet s, {
    bool tam = false,
    void Function(KullaniciOge)? gosterilen,
  }) {
    final l = <Map<String, dynamic>>[];
    final sinir = tam ? _sayfaEnCok : enCok;
    var kalan = _sayfaHarf;
    String yazi(String m, {bool ham = false}) {
      if (!tam) return sade(m);
      final n = math.min(kalan, _yaziHarf);
      final t = ham ? _kes(m.trim(), n) : _sonu(m, n);
      kalan -= t.length;
      return t;
    }

    void ekle(String tur, String metin, [String? ek]) {
      if (metin.isEmpty) return;
      l.add({'t': tur, 'm': metin, 'e': ?ek});
    }

    for (final o in s.ogeler.reversed) {
      if (l.length >= sinir || kalan <= 0) break;
      switch (o) {
        case KullaniciOge(:final inceleme, :final metin, :final ekler):
          gosterilen?.call(o);
          ekle(
            'sen',
            inceleme != null
                ? tx('İnceleme bulguları iletildi')
                : metin.trim().isEmpty && ekler.isNotEmpty
                ? tx('{n} dosya gönderildi', {'n': ekler.length})
                : yazi(metin, ham: true),
          );
        case MetinOge(:final metin):
          // Akarken yeni yazılan görünsün diye son paragraf.
          ekle('metin', yazi(o.akiyor && !tam ? _sonParagraf(metin) : metin));
        case DusunceOge(:final metin) when tam:
          if (metin.trim().isNotEmpty) ekle('dusunce', yazi(metin));
        case DusunceOge(akiyor: true):
          ekle('dusunce', tx('Düşünüyor'));
        case AracOge() || PlanOge() || IncelemeOge() when tam:
          break; // ne yapıldığını `simdi` söyler
        case AracOge():
          final (tur, metin) = aracOzeti(o);
          ekle(tur, metin, o.hata ? tx('hata') : _degisen(o));
        case TeslimOge(:final ad):
          ekle('dosya', ad);
        case PlanOge():
          ekle('plan', tx('Plan hazır'));
        case IncelemeOge(:final durum, :final ajan):
          ekle(
            'inceleme',
            durum == 'basladi'
                ? tx('{ad} inceliyor', {'ad': ajanKisaAdi(ajan)})
                : tx('{ad} incelemesi', {'ad': ajanKisaAdi(ajan)}),
          );
        case BittiOge(kota: final kota?):
          ekle(
            'hata',
            tx('{ajanin} kotası doldu', {'ajanin': ajanin(kota.ajan)}),
          );
        case BittiOge(:final hata?):
          ekle('hata', yazi(hata));
        case UyariOge(bilgi: false, :final metin):
          ekle('hata', yazi(metin));
        default:
      }
    }
    return l.reversed.toList();
  }

  /// O anda yapılan işin türü (Launcher'daki animasyon): oku, yaz, komut, ara,
  /// web, plan, arac, metin (yanıt yazıyor), dusunce; çalışmıyorsa boş.
  static String simdi(Sohbet s) {
    if (!s.calisiyor) return '';
    for (final o in s.ogeler.reversed) {
      switch (o) {
        case MetinOge():
          return o.akiyor ? 'metin' : 'dusunce';
        case AracOge():
          final (tur, _) = aracOzeti(o);
          return tur == 'ajan' ? 'arac' : tur;
        case PlanOge():
          return 'plan';
        case IncelemeOge():
          return 'arac';
        case KullaniciOge() || DusunceOge():
          return 'dusunce';
        default:
      }
    }
    return 'dusunce';
  }

  /// Araç adımının türü ve kısa metni (komut, oku, yaz, ara, web, plan…).
  static (String, String) aracOzeti(AracOge o) {
    final ozet = _kisa(o.ozet.replaceFirst(_klasoreGec, ''), 160);
    final ad = o.ozet.trimRight().split(RegExp(r'[/\\]')).last;
    if (o.altAjan) return ('ajan', ozet.isEmpty ? tx('Alt ajan') : ozet);
    return switch (o.ad) {
      'Bash' || 'Komut' => ('komut', ozet.isEmpty ? tx('Komut') : ozet),
      'Read' => ('oku', _kisa(ad, 120)),
      'Write' ||
      'Edit' ||
      'MultiEdit' ||
      'Düzenle' ||
      'NotebookEdit' ||
      'Dosya değişikliği' => (
        'yaz',
        ad.isEmpty ? tx('Dosya düzenledi') : _kisa(ad, 120),
      ),
      'Glob' || 'Grep' => ('ara', ozet),
      'WebSearch' || 'webSearch' || 'WebFetch' => ('web', ozet),
      'TodoWrite' => ('plan', tx('Planı güncelledi')),
      _ => ('arac', ozet.isEmpty ? o.ad : ozet),
    };
  }

  /// "cd /uzun/yol && asıl komut": tek satıra asıl komut sığsın.
  static final _klasoreGec = RegExp(
    r'''^\s*(?:cd\s+(?:"[^"]*"|'[^']*'|[^\s;&|]+)\s*(?:&&|;)\s*)+(?=\S)''',
  );

  static final _farklar = Expando<String>();

  /// "+61 −12"; değişiklik değilse ya da içeriği kısaltılmış geldiyse null.
  static String? _degisen(AracOge o) {
    if (!o.bitti || o.tamamla != null || o.girdi.length > 60000) return null;
    final eski = _farklar[o];
    if (eski != null) return eski.isEmpty ? null : eski;
    var arti = 0, eksi = 0;
    for (final (_, satirlar)
        in girdidenFark(o.girdi) ?? const <(String, List<DiffSatiri>)>[]) {
      for (final x in satirlar) {
        if (x.tur == SatirTuru.eklendi) arti++;
        if (x.tur == SatirTuru.silindi) eksi++;
      }
    }
    final yazi = [if (arti > 0) '+$arti', if (eksi > 0) '−$eksi'].join(' ');
    _farklar[o] = yazi;
    return yazi.isEmpty ? null : yazi;
  }

  static String _sonParagraf(String m) => m
      .trimRight()
      .split(RegExp(r'\n\s*\n'))
      .lastWhere((p) => p.trim().isNotEmpty, orElse: () => '');

  static String _kisa(String m, int n) {
    final t = m.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length <= n) return t;
    // Emojiyi ortadan bölmesin.
    final k = t.codeUnitAt(n - 1) & 0xFC00 == 0xD800 ? n - 1 : n;
    return '${t.substring(0, k)}…';
  }

  static String _kes(String m, int n) {
    if (m.length <= n) return m;
    if (n < 2) return '…';
    final k = m.codeUnitAt(n - 2) & 0xFC00 == 0xD800 ? n - 2 : n - 1;
    return '${m.substring(0, k)}…';
  }

  /// Biçimlenmiş yazı; [n] harfe sığmıyorsa sonu (en yeni yazılan, sonuç).
  /// Kesme biçimlemeden önce: çok uzun yazı her gönderimde baştan taranmasın.
  static String _sonu(String m, int n) {
    if (n < 3) return '…';
    var i = m.length <= n ? 0 : m.length - n + 2;
    if (i > 0) {
      // Satır başından başlasın; satır çok uzunsa olduğu yerden.
      final satir = m.indexOf('\n', i - 1);
      if (satir >= 0 && satir < i + n ~/ 4) i = satir + 1;
      i = _harfBasi(m, i);
    }
    // Satırın ortasından başlayan parça satır başı işareti sanılmasın.
    final ortada = i > 0 && m[i - 1] != '\n';
    final t = bicimli(
      '${ortada ? '…' : ''}${m.substring(i)}',
      kod: m
          .substring(0, i)
          .split('\n')
          .where(_kodSiniri.hasMatch)
          .length
          .isOdd,
    );
    if ((i == 0 || ortada) && t.length <= n) return t;
    final fazla = math.max(0, t.length - n + 2);
    return '…\n${t.substring(_harfBasi(t, fazla))}';
  }

  /// Emojinin ortasına denk gelen yerin sonrası.
  static int _harfBasi(String m, int i) =>
      i > 0 && i < m.length && m.codeUnitAt(i) & 0xFC00 == 0xDC00 ? i + 1 : i;

  static final _kodSiniri = RegExp(r'^\s*(?:```|~~~)');
  static final _cizgi = RegExp(r'^[\s:|-]*$');
  static final _baslik = RegExp(r'^\s{0,3}#{1,6}\s+(.+?)\s*#*$');
  static final _madde = RegExp(r'^(\s*)[-*+]\s+');
  static final _alinti = RegExp(r'^\s{0,3}>\s?');
  static final _tablo = RegExp(r'^\s*\|(.+)\|\s*$');
  // Yazı "[" içermez ve adres sınırlıdır: kapanmamış ayraçlarla dolu uzun bir
  // satır (kesik JSON) baştan sona defalarca taranmasın.
  static final _baglanti = RegExp(r'!?\[([^\[\]]*)\]\([^)]{0,2000}\)');

  /// Paragrafları ve maddeleriyle okunur yazı. **kalın** ve `kod` işaretleri
  /// durur (sayfa bunları çizer), öbür Markdown işaretleri kalkar.
  static String bicimli(String m, {bool kod = false}) {
    final l = <String>[];
    for (final x in m.split('\n')) {
      if (_kodSiniri.hasMatch(x)) {
        kod = !kod;
      } else if (kod) {
        l.add(x.trimRight());
      } else if (!x.contains('---') || !_cizgi.hasMatch(x)) {
        var y = x
            .trimRight()
            .replaceFirst(_alinti, '')
            .replaceAllMapped(_baglanti, (b) => b[1]!);
        if (_baslik.firstMatch(y) case final b?) {
          y = '**${b[1]!.replaceAll('**', '')}**';
        } else if (_tablo.firstMatch(y) case final t?) {
          y = t[1]!.split('|').map((h) => h.trim()).join(' · ');
        }
        l.add(y.replaceFirstMapped(_madde, (b) => '${b[1]}• '));
      }
    }
    return l.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
  }

  /// Markdown işaretleri olmadan tek satır düz yazı.
  static String sade(String m) => _kisa(
    (m.length > 4000 ? m.substring(0, 4000) : m)
        .replaceAll(RegExp(r'^\s*```.*$', multiLine: true), '')
        .replaceAll(RegExp(r'^\s*\|?[\s:|-]{3,}$', multiLine: true), '')
        .replaceAll(RegExp(r'^\s{0,3}(#{1,6}|>|[-*+])\s+', multiLine: true), '')
        .replaceAllMapped(_baglanti, (x) => x[1]!)
        .replaceAll(RegExp(r'\*\*|__|`'), ''),
    400,
  );
}
