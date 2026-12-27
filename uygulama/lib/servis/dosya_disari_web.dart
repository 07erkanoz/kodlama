import 'package:url_launcher/url_launcher.dart';

/// Web: dosya köprünün adresinden yeni sekmede açılır.
Future<void> baskaUygulamadaAc(
  Uri Function() adres,
  String ad, {
  required String anahtar,
  int? boyut,
  String? zip,
}) => launchUrl(adres(), mode: LaunchMode.externalApplication);

Future<void> paylas(
  Uri Function() adres,
  String ad, {
  required String anahtar,
  int? boyut,
  String? zip,
}) => launchUrl(adres(), mode: LaunchMode.externalApplication);

/// Web'de gömülü önizleme yok; sayfa dosyayı kendisi indirir.
Future<void> baytlariPaylas(List<int> bayt, String ad) async {}
