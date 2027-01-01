/// Web'de yerel kapı dinlenemez; dönüş adresi yapıştırılır.
class DonusDinleyici {
  Future<bool> ac(
    int kapi,
    String yol,
    Future<void> Function(String adres) geldi, {
    required String sayfa,
  }) async => false;

  Future<void> kapat() async {}
}
