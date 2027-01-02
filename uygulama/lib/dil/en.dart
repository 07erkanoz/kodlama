import 'en/ayarlar.dart';
import 'en/cekirdek.dart';
import 'en/dosyalar.dart';
import 'en/kurulum.dart';
import 'en/sehir_gorev.dart';
import 'en/sohbet.dart';
import 'en/yerel.dart';

/// Türkçe asıl metin → İngilizce. Parçalar ekran gruplarına göre ayrı
/// dosyalarda durur.
final Map<String, String> ingilizceMetinler = {
  ...enAyarlar,
  ...enSohbet,
  ...enYerel,
  ...enKurulum,
  ...enSehirGorev,
  ...enDosyalar,
  ...enCekirdek,
};
