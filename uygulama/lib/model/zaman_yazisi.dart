import '../arayuz/ortak.dart' show kisaTarih;
import '../dil/dil.dart';

List<String> get gunKisaAdlari => [
  tx('Pzt'),
  tx('Sal'),
  tx('Çar'),
  tx('Per'),
  tx('Cum'),
  tx('Cmt'),
  tx('Paz'),
];

/// Zamanlanmış işin ne zaman çalıştığı, kısaca: "Yarın 09:00 · bir kez",
/// "Her 60 dakikada · yalnız sorun olursa çalışır", "Hafta içi 09:00".
String zamanYazisi(Map is_, {DateTime? simdi}) {
  final saat = '${is_['saat'] ?? ''}';
  final gunler = ((is_['gunler'] as List?) ?? const []).cast<int>();
  final tarih = DateTime.tryParse('${is_['tarih'] ?? ''}');
  final hepsi = gunler.isEmpty || gunler.length == 7;
  final haftaIci =
      gunler.length == 5 && !gunler.contains(5) && !gunler.contains(6);
  final adlar = [for (final g in gunler) gunKisaAdlari[g]].join(', ');
  final String ne;
  if (tarih != null) {
    final b = simdi ?? DateTime.now();
    final fark = DateTime.utc(
      tarih.year,
      tarih.month,
      tarih.day,
    ).difference(DateTime.utc(b.year, b.month, b.day)).inDays;
    final gun = switch (fark) {
      0 => tx('Bugün'),
      1 => tx('Yarın'),
      _ => kisaTarih(tarih),
    };
    ne = '$gun $saat · ${tx('bir kez')}';
  } else if ((is_['aralik'] as num?)?.toInt() case final dk?) {
    ne = [
      tx('Her {n} dakikada', {'n': dk}),
      if (!hepsi) haftaIci ? tx('hafta içi') : adlar,
    ].join(' · ');
  } else {
    ne = hepsi
        ? tx('Her gün {saat}', {'saat': saat})
        : haftaIci
        ? tx('Hafta içi {saat}', {'saat': saat})
        : '$adlar $saat';
  }
  return [
    ne,
    if ((is_['kontrol'] as String? ?? '').isNotEmpty)
      tx('yalnız sorun olursa çalışır'),
  ].join(' · ');
}

/// Bir kez çalışacak işin günü geçti mi: artık değiştirilecek bir şey yok.
bool zamaniGecti(Map is_, {DateTime? simdi}) {
  final t = DateTime.tryParse('${is_['tarih'] ?? ''} ${is_['saat'] ?? ''}');
  return t != null && t.isBefore(simdi ?? DateTime.now());
}
