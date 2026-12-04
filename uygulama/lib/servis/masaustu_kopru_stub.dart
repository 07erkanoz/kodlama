/// Web'de köprü başlatılamaz.
class MasaustuKopru {
  static bool get destekleniyor => false;
  static int? sonPort;
  static Future<String?> baslat({required int port}) async => null;
  static Future<String?> yenidenBaslat({required int port}) async => null;
}
