import 'dart:convert';
import 'dart:typed_data';

import 'package:atolye/ekran/widget_ayarlari.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // 1×1 saydam PNG
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
  );
  late Calisma c;
  late List<Map> cizilen, eklenen, cevrilen;
  late List<Map> widgetlar;
  Map<String, dynamic>? bekleyen;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'widgetTema': 'acik'});
    c = Calisma(await Ayarlar.yukle());
    cizilen = [];
    eklenen = [];
    cevrilen = [];
    bekleyen = null;
    widgetlar = [
      {'kimlik': 5, 'tur': 'buyuk', 'gen': 340.0, 'yuk': 300.0},
      {'kimlik': 9, 'tur': 'kota', 'gen': 230.0, 'yuk': 150.0},
    ];
  });

  Future<void> ac(WidgetTester t, {int? kimlik}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view
      ..physicalSize = const Size(420, 2600)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('atolye/bildirim'),
      (m) async {
        switch (m.method) {
          case 'widgetListe':
            return widgetlar;
          case 'widgetOnizle':
            cizilen.add(m.arguments as Map);
            return Uint8List.fromList(png);
          case 'widgetAyarAl':
            final b = bekleyen;
            bekleyen = null;
            return b == null ? null : jsonEncode(b);
          case 'widgetTur':
            final a = m.arguments as Map;
            cevrilen.add(a);
            widgetlar = [
              for (final w in widgetlar)
                w['kimlik'] == a['kimlik'] ? {...w, 'tur': a['tur']} : w,
            ];
            return null;
          case 'widgetEkle':
            eklenen.add(m.arguments as Map);
            return true;
        }
        return null;
      },
    );
    await t.pumpWidget(
      MaterialApp(
        home: WidgetAyarlari(calisma: c, kimlik: kimlik),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> bas(WidgetTester t, String yazi) async {
    await t.ensureVisible(find.text(yazi).last);
    await t.tap(find.text(yazi).last);
    await t.pumpAndSettle();
  }

  void bitir() => debugDefaultTargetPlatformOverride = null;

  testWidgets('bir widget ayrı ayarlanır, ortak ayar değişmez', (t) async {
    await ac(t, kimlik: 5);
    expect(cizilen.last['kimlik'], 5);
    expect(cizilen.last['gen'], 340.0);
    await bas(t, 'Gece mavisi');
    final a = c.ayarlar.widgetAyarlari;
    expect(a['5']!['tema'], 'gece');
    expect(a['genel']!['tema'], 'acik');
    // Önizleme yeni ayarla yeniden çizildi.
    final json = jsonDecode(cizilen.last['json'] as String) as Map;
    expect(((json['ayarlar'] as Map)['5'] as Map)['tema'], 'gece');
    await t.drag(find.byType(ListView).first, const Offset(0, 2000));
    await t.pumpAndSettle();
    await bas(t, 'Ortak ayara dön');
    expect(c.ayarlar.widgetAyarlari.containsKey('5'), isFalse);
    bitir();
  });

  testWidgets('bölüm kapatılır, ortak ayar bütün widget\'lara gider', (
    t,
  ) async {
    await ac(t);
    expect(cizilen.map((x) => x['tur']).toSet(), {'buyuk', 'kucuk'});
    final satir = find.ancestor(
      of: find.text('Kullanım sınırları').first,
      matching: find.byType(ListTile),
    );
    await t.ensureVisible(satir);
    await t.tap(find.descendant(of: satir, matching: find.byType(Switch)));
    await t.pumpAndSettle();
    expect(c.ayarlar.widgetAyarlari['genel']!['bolumler'], [
      'onay',
      'liste',
      'dugmeler',
    ]);
    bitir();
  });

  testWidgets(
    'kullanım widget\'ı ortak içeriği almaz; kaldırılanın ayarı gider',
    (t) async {
      c.ayarlar.widgetAyarlari = {
        'genel': {
          'tema': 'siyah',
          'bolumler': ['liste'],
        },
        '77': {'tema': 'gece'},
      };
      await ac(t, kimlik: 9);
      expect(c.ayarlar.widgetAyarlari.containsKey('77'), isFalse);
      expect(find.text('Hangi proje'), findsNothing);
      await bas(t, 'Çubuk');
      expect(c.ayarlar.widgetAyarlari['9'], {
        'tema': 'siyah',
        'kotaBicim': 'cubuk',
      });
      await bas(t, 'Kısayollar');
      expect(eklenen.single['tur'], 'dugme');
      bitir();
    },
  );

  testWidgets('akış widget\'ı: yazı tipi ve hızlı komutlar ayarlanır', (
    t,
  ) async {
    widgetlar.add({
      'kimlik': 12,
      'tur': 'akis',
      'gen': 340.0,
      'yuk': 180.0,
      'oturum': 'x',
    });
    await ac(t, kimlik: 12);
    expect(find.text('Bölümler'), findsNothing);
    await bas(t, 'Eş aralıklı');
    expect(c.ayarlar.widgetAyarlari['12']!['yaziTipi'], 'mono');
    await bas(t, 'Komut ekle');
    await t.enterText(find.byType(TextField).last, 'Commit at');
    await bas(t, 'Kaydet');
    expect(c.ayarlar.widgetAyarlari['12']!['komutlar'], [
      'Devam et',
      'Testleri çalıştır',
      'Özetle',
      'Commit at',
    ]);
    await bas(t, 'Sistem');
    expect(c.ayarlar.widgetAyarlari['12']!.containsKey('yaziTipi'), isFalse);
    expect(t.takeException(), isNull);
    bitir();
  });

  testWidgets('ayrıntılı widget yerinde akışa çevrilir, geri dönülür', (
    t,
  ) async {
    c.ayarlar.widgetAyarlari = {
      'genel': {'tema': 'acik'},
      '5': {
        'tema': 'gece',
        'bolumler': ['liste'],
      },
    };
    await ac(t);
    // "Hepsi" açıkken en üstte tanıtılır.
    expect(find.text('Yeni: Akış widget\'ı'), findsOneWidget);
    // İçerik ayarını Android ayırır; yenisi oradan alınır.
    bekleyen = {
      '5': {'tema': 'gece', 'icerik_buyuk': <String, dynamic>{}},
    };
    await bas(t, 'Ayrıntılı → Akış yap');
    expect(cevrilen.single, {'kimlik': 5, 'tur': 'akis'});
    expect(find.text('Yeni: Akış widget\'ı'), findsNothing);
    expect(find.text('Hızlı komutlar'), findsOneWidget);
    expect(cizilen.last['tur'], 'akis');
    expect(c.ayarlar.widgetAyarlari['5']!.containsKey('bolumler'), isFalse);
    expect(c.ayarlar.widgetAyarlari['genel'], {'tema': 'acik'});
    await t.ensureVisible(find.text('Tür'));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.ancestor(of: find.text('Tür'), matching: find.byType(Card)),
        matching: find.text('Ayrıntılı'),
      ),
    );
    await t.pumpAndSettle();
    expect(cevrilen.last, {'kimlik': 5, 'tur': 'buyuk'});
    bitir();
  });

  testWidgets('hiç widget yokken akış tek dokunuşla eklenir', (t) async {
    widgetlar = [];
    await ac(t);
    await bas(t, 'Akış widget\'ı ekle');
    expect(eklenen.single['tur'], 'akis');
    bitir();
  });
}
