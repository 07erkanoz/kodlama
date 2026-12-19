import 'dart:io';

import 'package:atolye/model/calisma.dart';
import 'package:flutter_test/flutter_test.dart';

/// Uygulama telefondaki köprüyü gerekenKopruSurumu'na göre günceller; uzak
/// köprüler de telefondakinden kopyalanır. Köprü yükseltilip bu sabit
/// unutulursa telefon ve ofis köprüsü eski sürümde kalır (0.48 → 0.51.1).
void main() {
  test('gerekenKopruSurumu uygulamayla gelen köprünün sürümü', () {
    final kaynak = File('assets/kurulum/atolye_kopru.py').readAsStringSync();
    final surum = RegExp(
      r'^SURUM = "([^"]+)"',
      multiLine: true,
    ).firstMatch(kaynak)?.group(1);
    expect(
      Calisma.gerekenKopruSurumu,
      surum,
      reason: 'köprü $surum: lib/model/calisma.dart gerekenKopruSurumu artır',
    );
  });
}
