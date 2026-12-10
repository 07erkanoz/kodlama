/// Süren bir indirmeyi durdurmak için: [iptalEt] bağlantıyı keser, indirme
/// [IndirmeIptal] fırlatır.
class IndirmeIptali {
  bool iptal = false;
  void Function()? kapat;

  void iptalEt() {
    iptal = true;
    kapat?.call();
  }
}

class IndirmeIptal implements Exception {
  @override
  String toString() => 'indirme iptal edildi';
}
