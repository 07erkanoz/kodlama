/// Kotası dolan ajanın işini kim, ne zaman sürdürür: metinler ve seçim.
library;

import 'package:flutter/foundation.dart';

import '../arayuz/ortak.dart' show ajanKisaAdi;
import '../dil/dil.dart';
import 'inceleyen.dart';
import 'kota.dart';

@visibleForTesting
DateTime Function() kotaSaati = DateTime.now;

DateTime get simdikiAn => kotaSaati();

/// "Claude'la", "Codex'le". İngilizcede ek yok: yalnız ad.
String ajanla(String ajan) => _ekli(ajan, {
  'claude': "'la",
  'codex': "'le",
  'agy': "'yle",
  'opencode': "'la",
  'gemini': "'yle",
  'kendi': 'le',
});

/// "Claude'un", "Codex'in".
String ajanin(String ajan) => _ekli(ajan, {
  'claude': "'un",
  'codex': "'in",
  'agy': "'nin",
  'opencode': "'un",
  'gemini': "'nin",
  'kendi': 'in',
});

String _ekli(String ajan, Map<String, String> ekler) =>
    ajanKisaAdi(ajan) + (Dil.ingilizce ? '' : ekler[ajan] ?? '');

/// Sayının okunuşundaki son sözcüğe göre ek (0–100).
String _sayiEki(int n, List<String> birler, List<String> onlar, String yuz) =>
    n == 100
    ? yuz
    : n % 10 != 0 || n == 0
    ? birler[n % 10]
    : onlar[n ~/ 10];

/// "19:40'ta", "yarın 04:10'da", "3 Ocak 12:30'da"; İngilizcede "at 19:40",
/// "tomorrow at 04:10", "on Jan 3 at 12:30".
String kotaVakti(DateTime v) {
  final an = simdikiAn;
  String iki(int n) => n.toString().padLeft(2, '0');
  final saat = '${iki(v.hour)}:${iki(v.minute)}';
  final gun = DateTime.utc(
    v.year,
    v.month,
    v.day,
  ).difference(DateTime.utc(an.year, an.month, an.day)).inDays;
  if (Dil.ingilizce) {
    const aylar = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return switch (gun) {
      <= 0 => 'at $saat',
      1 => 'tomorrow at $saat',
      _ => 'on ${aylar[v.month - 1]} ${v.day} at $saat',
    };
  }
  const aylar = [
    'Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', //
    'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık',
  ];
  // Tam saatlerde "19:00'da" (on dokuz) değil, okunan sayı saatin kendisidir.
  final ek = _sayiEki(
    v.minute == 0 ? v.hour : v.minute,
    const ['da', 'de', 'de', 'te', 'te', 'te', 'da', 'de', 'de', 'da'],
    const ['da', 'da', 'de', 'da', 'ta', 'de'],
    'de',
  );
  return switch (gun) {
    <= 0 => "$saat'$ek",
    1 => "yarın $saat'$ek",
    _ => "${v.day} ${aylar[v.month - 1]} $saat'$ek",
  };
}

/// Cümle başında: "Yarın 04:10'da".
String basBuyuk(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// "2 sa 15 dk"; bir günden uzunsa "3 g 4 sa".
String kotaKalani(DateTime v) {
  final sn = v.difference(simdikiAn).inSeconds;
  final dk = sn <= 60 ? 1 : (sn / 60).ceil();
  final s = dk >= 1440
      ? tx('{g} g {s} sa', {'g': dk ~/ 1440, 's': dk % 1440 ~/ 60})
      : dk >= 60
      ? tx('{s} sa {d} dk', {'s': dk ~/ 60, 'd': dk % 60})
      : tx('{d} dk', {'d': dk});
  return s.replaceAll(' ', '\u00a0');
}

/// "%62'si"; İngilizcede "62%".
String _yuzde(int n) => Dil.ingilizce
    ? '$n%'
    : "%$n'${_sayiEki(n, const ['ı', 'i', 'si', 'ü', 'ü', 'i', 'sı', 'si', 'i', 'u'], const ['', 'u', 'si', 'u', 'ı', 'si', 'ı', 'i', 'i', 'ı'], 'ü')}";

/// Turun kotadan durduğu bilgi (köprü 0.74+).
class KotaDurusu {
  const KotaDurusu(this.ajan, this.pencere, this.acilis);
  final String ajan;

  /// '5 saat', 'hafta' ya da bilinmiyor.
  final String? pencere;
  final DateTime? acilis;

  static KotaDurusu? json(Object? v) {
    if (v is! Map || v['ajan'] is! String) return null;
    return KotaDurusu(
      v['ajan'] as String,
      v['pencere'] as String?,
      _an(v['sifirlanma']),
    );
  }

  bool get acildi => acilis != null && !acilis!.isAfter(simdikiAn);
}

DateTime? _an(Object? sn) => sn is num && sn > 1
    ? DateTime.fromMillisecondsSinceEpoch((sn * 1000).round())
    : null;

/// [ajan]ın bilinen sınırı: boş yüzdesi ve doluysa açılacağı an. Tek bir
/// modelin sınırı ötekileri durdurmaz: Antigravity'de en boş model grubu,
/// ötekilerde ana sınırlar sayılır.
({int bos, DateTime? acilis})? kotaDurumu(Kotalar kotalar, String ajan) {
  final gruplar = <String, List<Map>>{};
  for (final p in (kotalar[ajan] ?? const []).whereType<Map>()) {
    final ad = '${p['ad'] ?? ''}';
    final i = ad.indexOf(' · ');
    if (i >= 0 && ajan != 'agy') continue;
    (gruplar[i < 0 ? '' : ad.substring(i)] ??= []).add(p);
  }
  ({int bos, DateTime? acilis})? en;
  for (final g in gruplar.values) {
    var dolu = 0;
    DateTime? acilis;
    for (final p in g) {
      final y = kotaYuzdesi(p);
      if (y > dolu) dolu = y;
      final a = _an(p['sifirlanma']);
      if (y >= 100 && a != null && (acilis == null || a.isAfter(acilis))) {
        acilis = a;
      }
    }
    final bos = (100 - dolu).clamp(0, 100);
    if (en == null || bos > en.bos) en = (bos: bos, acilis: acilis);
  }
  return en;
}

/// "Kiminle sürdürelim?" listesinin satırı.
class Surduren {
  const Surduren(
    this.ajan,
    this.hal, {
    this.bos,
    this.dolu = false,
    this.acilis,
  });
  final String ajan;
  final InceleyenHali hal;

  /// Kotasının boş yüzdesi; bilinmiyorsa null.
  final int? bos;
  final bool dolu;
  final DateTime? acilis;

  bool get hazir => hal == InceleyenHali.hazir && !dolu;

  String get aciklama => switch (hal) {
    InceleyenHali.girisYok => tx('Giriş yapılmamış'),
    InceleyenHali.girisYenile => tx('Yeniden giriş gerekiyor'),
    InceleyenHali.anahtarYok => tx('API anahtarı gerekli'),
    InceleyenHali.kuruluDegil => tx('Kurulu değil'),
    InceleyenHali.hazir when dolu =>
      acilis == null
          ? tx('Kotası dolu')
          : tx('Kotası {saatte} açılır', {'saatte': kotaVakti(acilis!)}),
    InceleyenHali.hazir when ajan == 'gemini' => tx(
      'Hazır · kullandıkça ücretli',
    ),
    InceleyenHali.hazir when bos != null => tx(
      'Hazır · kotasının {yuzde} boş',
      {'yuzde': _yuzde(bos!)},
    ),
    _ => tx('Hazır'),
  };
}

/// Hazırlar, giriş bekleyenler, kurulu olmayanlar, kotası dolular; en sonda
/// sohbetin [simdiki] ajanı ([durus] varsa). [kotalar] o makinenin hesabınınsa
/// verilir: sunucudaki hesap başka olabilir.
List<Surduren> surdurenler(
  List<Map<String, dynamic>> ajanlar, {
  required String simdiki,
  KotaDurusu? durus,
  Kotalar kotalar = const {},
  bool gemini = false,
}) {
  final l = <Surduren>[];
  for (final (ajan, hal) in inceleyenler(
    ajanlar,
    yazan: simdiki,
    gemini: gemini,
  )) {
    if (ajan == simdiki) continue;
    final k = anahtarliAjan(ajan) ? null : kotaDurumu(kotalar, ajan);
    l.add(
      Surduren(
        ajan,
        hal,
        bos: k?.bos,
        dolu: k != null && k.bos == 0,
        acilis: k?.acilis,
      ),
    );
  }
  bool dolu(Surduren x) => x.hal == InceleyenHali.hazir && x.dolu;
  return [
    ...l.where((x) => !dolu(x)),
    ...l.where(dolu),
    if (durus != null)
      Surduren(
        simdiki,
        InceleyenHali.hazir,
        dolu: !durus.acildi,
        acilis: durus.acilis,
      ),
  ];
}

/// Düğmede önerilen: önce sohbetin asıl ajanı ([asil], kotası açıldıysa),
/// sonra hazır ilk ajan. Anahtarla çalışanlar önerilmez (kullandıkça ücretli).
String? surdurenSec(
  List<Surduren> liste, {
  required String simdiki,
  KotaDurusu? asil,
}) {
  final hazir = [
    for (final x in liste)
      if (x.hazir &&
          x.ajan != simdiki &&
          !anahtarliAjan(x.ajan) &&
          (x.ajan != asil?.ajan || asil!.acildi))
        x.ajan,
  ];
  return hazir.where((a) => a == asil?.ajan).firstOrNull ?? hazir.firstOrNull;
}

/// "5 saatlik sınır 19:40'ta açılır · 2 sa 15 dk".
/// Süre bölünmez boşlukludur: dar ekranda "2 sa / 15 dk" diye ayrılmaz.
String kotaAciklamasi(KotaDurusu d) {
  final a = d.acilis;
  if (a == null) return tx('Ne zaman açılacağı bilinmiyor');
  final p = {'saatte': kotaVakti(a)};
  final ne = switch (d.pencere) {
    '5 saat' => tx('5 saatlik sınır {saatte} açılır', p),
    'hafta' => tx('Haftalık sınır {saatte} açılır', p),
    _ => tx('Sınır {saatte} açılır', p),
  };
  return '$ne · ${kotaKalani(a)}';
}
