import 'package:url_launcher/url_launcher.dart';

import 'indirme_durumu.dart';

/// Web: dosya köprünün adresinden yeni sekmede açılır.
Future<void> baskaUygulamadaAc(
  DosyaAdresi adres,
  String ad, {
  required String anahtar,
  int? boyut,
  String? zip,
}) async => launchUrl(await adres(), mode: LaunchMode.externalApplication);

Future<void> paylas(
  DosyaAdresi adres,
  String ad, {
  required String anahtar,
  int? boyut,
  String? zip,
}) async => launchUrl(await adres(), mode: LaunchMode.externalApplication);

/// Web'de gömülü önizleme yok; sayfa dosyayı kendisi indirir.
Future<void> baytlariPaylas(List<int> bayt, String ad) async {}
