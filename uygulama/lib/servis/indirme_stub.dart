import 'package:flutter/widgets.dart';

import '../dil/dil.dart';
import 'indirme_durumu.dart';

export 'indirme_durumu.dart';

/// Web: dosyaları tarayıcı indirir.
class Indirmeler {
  static Indirme al(String anahtar, String ad, {int? boyut, String? zip}) =>
      Indirme(anahtar, ad, boyut, zip: zip);

  static Future<String> indir(
    Indirme i,
    Uri Function() adres, {
    int deneme = 8,
  }) => throw UnsupportedError(tx('APK yalnızca Android\'de kurulabilir'));

  static Future<List<InenDosya>> liste() async => const [];
  static Future<int> sil(Iterable<InenDosya> dosyalar) async => 0;
}

ImageProvider kopruResmi(String anahtar, Uri Function() adres) =>
    NetworkImage(adres().toString());
