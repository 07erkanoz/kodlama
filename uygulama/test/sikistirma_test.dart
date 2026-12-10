import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Köprünün "sikistiriliyor" / "sikistirildi" olayları: süren göstergede
/// "Bağlam özetleniyor", bitince sohbette tek özet satırı (bitti satırı yok).
void main() {
  testWidgets('sıkıştırma satırı ve göstergesi', (t) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/tmp',
    });
    s.isle({'ev': 'kullanici', 'metin': 'Merhaba'});
    s.isle({'ev': 'parca', 'anahtar': 'a', 'metin': 'Selam'});
    s.isle({'ev': 'bitti'});
    s.isle({'ev': 'durum', 'durum': 'calisiyor'});
    s.isle({'ev': 'sikistiriliyor'});
    expect(s.etkinlik?.metin, 'Bağlam özetleniyor');
    s.isle({
      'ev': 'sikistirildi',
      'tetik': 'manual',
      'once': 49010,
      'sonra': 13242,
    });
    s.isle({'ev': 'bitti'});
    s.isle({'ev': 'durum', 'durum': 'bos'});
    expect(s.ogeler.whereType<BittiOge>().length, 1);
    t.view.physicalSize = const Size(800, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SohbetGorunumu(calisma: c, sohbet: s),
        ),
      ),
    );
    await t.pump();
    expect(
      find.textContaining('Bağlam özetlendi · 49 bin → 13 bin token'),
      findsOneWidget,
    );
    s.dispose();
  });
}
