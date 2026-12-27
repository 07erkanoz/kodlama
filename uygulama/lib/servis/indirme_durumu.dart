import 'dart:async';

import 'package:flutter/foundation.dart';

import 'indirme_iptali.dart';

/// Dosyanın o anki adresi; her denemede yeniden sorulur.
typedef DosyaAdresi = FutureOr<Uri> Function();

enum IndirmeHali { yok, yarim, suruyor, indi }

/// Bir dosyanın indirilmesi. Kartın değil uygulamanın malıdır: kart ekrandan
/// çıkıp geri gelince aynı indirmeyi, aynı ilerlemeyle bulur.
class Indirme extends ChangeNotifier {
  Indirme(this.anahtar, this.ad, this.boyut, {this.zip});

  final String anahtar;
  final String ad;

  /// Biliniyorsa dosyanın boyutu: içeriği değişmeyen dosyalarda verilir, inmiş
  /// olan köprüye hiç sorulmadan açılır.
  final int? boyut;

  /// Doluysa inen bir zip'tir (GitHub Actions yapıtı); dosya onun içindeki bu
  /// yoldan çıkarılır, [boyut] çıkanın boyutudur.
  final String? zip;

  IndirmeHali _hal = IndirmeHali.yok;
  double? _oran;
  Future<String>? suren;
  IndirmeIptali? iptal;

  IndirmeHali get hal => _hal;
  double? get oran => _oran;

  void bildir(IndirmeHali hal, double? oran) {
    if (hal == _hal && oran == _oran) return;
    _hal = hal;
    _oran = oran;
    notifyListeners();
  }

  /// Durdurur; inen bölüm kalır, sonraki indirme oradan sürer.
  void durdur() => iptal?.iptalEt();
}

/// Cihazda yer kaplayan inmiş (ya da yarım kalmış) bir dosya.
class InenDosya {
  const InenDosya({
    required this.yol,
    required this.ad,
    required this.boyut,
    required this.zaman,
    this.yarim = false,
    this.suruyor = false,
  });

  /// Silinecek klasör ya da dosya.
  final String yol;

  /// Boşsa bilinmiyor (eski sürümde yarım kalmış).
  final String ad;
  final int boyut;

  /// Son kullanıldığı an.
  final DateTime zaman;
  final bool yarim, suruyor;
}
