import 'package:atolye/ekran/kullanim_ekrani.dart';
import 'package:atolye/ekran/oturum_listesi.dart';
import 'package:atolye/arayuz/kota_dugmesi.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/kota.dart';
import 'package:atolye/model/makine.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Kota her yerde aynı: üstteki halka, sol menünün özeti ve ayrıntılar.
void main() {
  final yarin = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 86400;
  Map w(String ad, int k, {int okundu = 100, String? hesap = 'h1'}) => {
    'ad': ad,
    'kullanim': k,
    'sifirlanma': yarin,
    'okundu': okundu,
    'hesap': hesap,
  };

  test('aynı hesabın en yeni okuması geçerli; başka hesap karışmaz', () {
    final benim = {
      'claude': [w('hafta', 78)],
    };
    expect(
      guncelKota(benim, [
        {
          'claude': [w('hafta', 80, okundu: 200)],
        },
      ])['claude']!.single['kullanim'],
      80,
    );
    expect(
      guncelKota(benim, [
        {
          'claude': [w('hafta', 5, okundu: 200, hesap: 'h2')],
        },
        {
          'claude': [w('hafta', 6, okundu: 300, hesap: null)],
        },
        {
          'claude': [w('hafta', 7, okundu: 50)],
        },
      ])['claude']!.single['kullanim'],
      78,
    );
    expect(
      farkliHesaplar(benim, {
        'claude': [w('hafta', 80)],
      }),
      isEmpty,
    );
    expect(
      farkliHesaplar(benim, {
        'claude': [w('hafta', 5, hesap: 'h2')],
      }),
      hasLength(1),
    );
  });

  testWidgets('halka, menü özeti ve ayrıntı aynı sayıyı gösterir', (t) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    c.kotalar = {
      'codex': [w('5 saat', 0), w('hafta', 29)],
      'claude': [w('5 saat', 11), w('hafta', 78)],
    };
    // Telefonun köprüsü aynı hesabı daha yeni okumuş.
    c.arkaMakineler['m'] =
        Makine(id: 'm', ad: 'm', tunel: () async => throw 'yok')
          ..kotalar = {
            'claude': [
              w('5 saat', 12, okundu: 200),
              w('hafta', 80, okundu: 200),
            ],
          };
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              KotaDugmesi(calisma: c),
              KotaPaneli(calisma: c),
              KotaSinirlari(calisma: c),
            ],
          ),
        ),
      ),
    );
    expect(find.text('80'), findsOneWidget); // halka
    expect(find.text('Claude %80 · Codex %29'), findsOneWidget); // menü
    expect(find.text('%80'), findsOneWidget); // ayrıntı
    expect(find.text('%78'), findsNothing);
    expect(find.byType(KullanimEkrani), findsNothing);
    c.arkaMakineler.clear();
  });
}
