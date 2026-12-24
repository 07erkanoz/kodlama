import 'dart:async';

import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../servis/kopru_istemci.dart';
import 'bildirim_yoneticisi.dart';
import 'calisma.dart';
import 'sohbet.dart';

/// Akış widget'ının gösterdiği sohbetler: her biri köprüden canlı izlenir ve
/// son adımları kısa satırlara çevrilir. Ana ekranda akış widget'ı yoksa
/// hiçbir sohbet yüklenmez.
class WidgetAkisi {
  WidgetAkisi(this.c, this.degisti);

  final Calisma c;

  /// Satırlar değişti (sık çağrılır; gönderen birleştirir).
  final void Function() degisti;

  final _izlenen = <String, Sohbet>{};
  KopruIstemci? _istemci;
  bool _bagliydi = false;

  /// Widget en çok bu kadar satır gösterir.
  static const enCok = 24;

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
    _birak([
      for (final id in _izlenen.keys)
        if (!istenen.contains(id)) id,
    ]);
    if (!bagli) {
      _bagliydi = false;
      return;
    }
    // Bağlantı kopup geldi: arada kaçanlar yalnız fark olarak istenir.
    final yeniden = !_bagliydi;
    _bagliydi = true;
    for (final id in istenen) {
      final ozet = c.oturumlar.where((o) => o['id'] == id).firstOrNull;
      if (ozet == null) continue;
      final var_ = _izlenen[id];
      if (var_ == null) {
        final s = _izlenen[id] = Sohbet(c.istemci, {...ozet});
        s.addListener(degisti);
        unawaited(s.gecmisiYukle());
      } else if (yeniden) {
        var_.eskidi = true;
        unawaited(var_.gecmisiYukle());
      }
    }
  }

  void _birak(List<String> kimlikler) {
    for (final id in kimlikler) {
      _izlenen.remove(id)
        ?..removeListener(degisti)
        ..dispose();
    }
  }

  void kapat() => _birak(_izlenen.keys.toList());

  /// Widget'a giden akışlar: sohbet kimliği → satırlar, ne yaptığı, onayı.
  Map<String, dynamic> json(Map<String, List<Map<String, dynamic>>> onaylar) =>
      {
        for (final MapEntry(key: id, value: s) in _izlenen.entries)
          id: {
            'satirlar': satirlar(s),
            'etkinlik': s.etkinlik?.metin,
            'yukleniyor': s.yukleniyor && s.ogeler.isEmpty,
            if (s.yuklemeHatasi != null && s.ogeler.isEmpty) 'hata': true,
            if (onaylar[id]?.firstOrNull case final e?)
              'onay': {
                'rid': e['rid'],
                'kimlik': BildirimYoneticisi.kimlik(id),
                'sayi': onaylar[id]!.length,
                'arac': e['arac'] ?? '',
                'metin': _kisa('${e['ozet'] ?? ''}', 200),
              },
          },
      };

  // --- satırlar

  /// Sohbetin son adımları, eskiden yeniye: t (tür), m (metin), e (sağdaki
  /// kısa ek: değişen satır sayısı, "hata").
  static List<Map<String, dynamic>> satirlar(Sohbet s, [int enCok = enCok]) {
    final l = <Map<String, dynamic>>[];
    void ekle(String tur, String metin, [String? ek]) {
      if (metin.isEmpty) return;
      l.add({'t': tur, 'm': metin, 'e': ?ek});
    }

    for (final o in s.ogeler.reversed) {
      if (l.length >= enCok) break;
      switch (o) {
        case KullaniciOge(:final inceleme, :final metin, :final ekler):
          ekle(
            'sen',
            inceleme != null
                ? tx('İnceleme bulguları iletildi')
                : metin.trim().isEmpty && ekler.isNotEmpty
                ? tx('{n} dosya gönderildi', {'n': ekler.length})
                : sade(metin),
          );
        case MetinOge(:final metin):
          // Akarken yeni yazılan görünsün diye son paragraf.
          ekle('metin', o.akiyor ? sade(_sonParagraf(metin)) : sade(metin));
        case DusunceOge(akiyor: true):
          ekle('dusunce', tx('Düşünüyor'));
        case AracOge():
          final (tur, metin) = _arac(o);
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
        case BittiOge(:final hata?):
          ekle('hata', sade(hata));
        case UyariOge(bilgi: false, :final metin):
          ekle('hata', sade(metin));
        default:
      }
    }
    return l.reversed.toList();
  }

  static (String, String) _arac(AracOge o) {
    final ozet = _kisa(o.ozet, 160);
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

  /// Markdown işaretleri olmadan tek satır düz yazı.
  static String sade(String m) => _kisa(
    (m.length > 4000 ? m.substring(0, 4000) : m)
        .replaceAll(RegExp(r'^\s*```.*$', multiLine: true), '')
        .replaceAll(RegExp(r'^\s*\|?[\s:|-]{3,}$', multiLine: true), '')
        .replaceAll(RegExp(r'^\s{0,3}(#{1,6}|>|[-*+])\s+', multiLine: true), '')
        .replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (x) => x[1]!)
        .replaceAll(RegExp(r'\*\*|__|`'), ''),
    400,
  );
}
