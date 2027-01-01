import 'package:atolye/ekran/zamanlanmis_isler.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'arac_magazasi_test.dart' show kur;

void main() {
  Future<Map<String, dynamic>? Function()> ac(
    WidgetTester t,
    Map<String, dynamic> is_,
  ) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(500, 1600);
    addTearDown(t.view.reset);
    final c = await kur()
      ..kopruYetenekleri = {'izleme'};
    Map<String, dynamic>? sonuc;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                sonuc = await zamanlanmisIsDuzenle(context, c, is_),
            child: const Text('aç'),
          ),
        ),
      ),
    );
    await t.tap(find.text('aç'));
    await t.pumpAndSettle();
    return () => sonuc;
  }

  final is_ = {
    'id': 'z',
    'ad': 'Nöbet',
    'metin': 'bak',
    'saat': '09:00',
    'gunler': [0, 1, 2, 3, 4, 5, 6],
    'ajan': 'claude',
    'mod': 'otomatik',
    'sunucu': 'depo',
    'uzak_klasor': '/srv/proje',
    'aralik': 30,
  };

  testWidgets('sohbetten kurulan uzak işin klasörü düzenlenince kalır', (
    t,
  ) async {
    final sonuc = await ac(t, is_);
    await t.tap(find.text('Kaydet'));
    await t.pumpAndSettle();
    expect(sonuc()!['uzak_klasor'], '/srv/proje');
    expect(sonuc()!['sunucu'], 'depo');
    expect(sonuc()!['aralik'], 30);
  });

  testWidgets('geçersiz aralık kaydedilmez', (t) async {
    final sonuc = await ac(t, is_);
    final alan = find.widgetWithText(TextField, 'Kaç dakikada bir');
    for (final kotu in ['', '0', '9']) {
      await t.enterText(alan, kotu);
      await t.pump();
      await t.tap(find.text('Kaydet'));
      await t.pumpAndSettle();
      expect(sonuc(), isNull, reason: kotu);
    }
    await t.enterText(alan, '15');
    await t.pump();
    await t.tap(find.text('Kaydet'));
    await t.pumpAndSettle();
    expect(sonuc()!['aralik'], 15);
  });
}
