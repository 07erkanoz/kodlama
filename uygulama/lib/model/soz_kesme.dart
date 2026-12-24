enum SozKarari {
  /// Konuşan yok.
  yok,

  /// Biri konuşuyor olabilir: hoparlör kısılır, söylenen bekletilir.
  bekle,

  /// Kullanıcı konuşuyor: bekletilen de gider.
  gonder,

  /// Duyulan, hoparlörün mikrofona sızan kendi sesiydi: bekletilen atılır.
  yanki,
}

/// Yankı konuşurken mikrofonda duyulan söz kullanıcının mı, hoparlörün ayıklama
/// sonrası kalan sızıntısı mı. Hoparlör kısılınca sızıntı susar, kullanıcı
/// susmaz; sızıntıdan belirgin yüksek ses hemen kullanıcınındır.
class SozKesme {
  /// Kısılan hoparlörün sesi odadan ve konuşma algısından bu sürede çıkar.
  static const karar = Duration(milliseconds: 1000);

  /// Bu kadar yanılınca bu cihazda ayıklama yetmiyordur: konuşma boyunca bırakılır.
  static const enCokYanilma = 3;

  double _sizinti = 0, _tepe = 0;
  Duration _dinlenen = Duration.zero;
  DateTime? _basladi;
  bool _kisi = false;
  int _yanilma = 0;

  bool get guvenilmez => _yanilma >= enCokYanilma;
  bool get bekliyor => _basladi != null;

  /// Mikrofonun bir parçası: [sure] uzunluğu, [seviye] yüksekliği.
  SozKarari al({
    required bool duyuyor,
    required double seviye,
    required Duration sure,
    required DateTime simdi,
  }) {
    if (_kisi) {
      if (!duyuyor) _kisi = false;
      return SozKarari.gonder;
    }
    final basladi = _basladi;
    if (basladi == null) {
      if (!duyuyor) {
        _dinlenen += sure;
        _sizinti = seviye > _sizinti ? seviye : _sizinti * .995;
        return SozKarari.yok;
      }
      _basladi = simdi;
      _tepe = 0;
    }
    if (seviye > _tepe) _tepe = seviye;
    final belirgin =
        _dinlenen >= const Duration(milliseconds: 800) &&
        _tepe > .08 &&
        _tepe >= _sizinti * 2.5;
    if (belirgin || (duyuyor && simdi.difference(_basladi!) >= karar)) {
      _basladi = null;
      _kisi = duyuyor;
      _yanilma = 0;
      return SozKarari.gonder;
    }
    if (duyuyor) return SozKarari.bekle;
    _basladi = null;
    _yanilma++;
    return SozKarari.yanki;
  }

  /// Yankı sustu: karar bekleyen söz kaldıysa artık yankı değildir.
  void sustu() {
    _basladi = null;
    _kisi = false;
  }
}
