import 'package:atolye/ekran/kullanim_ekrani.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Kopru extends KopruIstemci {
  _Kopru(this.veri) : super(port: 1, token: 't');
  final Map<String, dynamic> veri;
  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> params = const {},
  ]) async => veri;
}

void main() {
  Future<void> ac(WidgetTester t, Map<String, dynamic> veri) async {
    t.view.physicalSize = const Size(1200, 6000);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle())..istemci = _Kopru(veri);
    await t.pumpWidget(MaterialApp(home: KullanimEkrani(calisma: c)));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  final d = DateTime.now();
  final gun =
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  testWidgets('bütün ajanlar görünür, bildirilmeyen jeton sıfır yazılmaz', (
    t,
  ) async {
    await ac(t, {
      'gunler': [
        {
          'gun': gun,
          'gemini': {
            'tur': 3,
            'jeton': 5000,
            'sure': 1000,
            'maliyet': 0,
            'bilinmeyen': 1,
            'roller': {'ana': 3000, 'ses': 2000},
          },
          'agy': {'tur': 2, 'jeton': 0, 'sure': 1000, 'bilinmeyen': 2},
        },
      ],
      'isler': [
        {
          'id': 'a',
          'baslik': 'Rapor',
          'ajanlar': ['gemini'],
          'jeton': 5000,
          'yeni': 700,
          'yineleme': 0,
          'bilinmeyen': 0,
          'maliyet': null,
          'turler': {
            'ana': {'tur': 1, 'jeton': 3000},
            'ses': {'tur': 1, 'jeton': 2000},
          },
        },
        {
          'id': '',
          'baslik': '',
          'ajanlar': ['agy'],
          'jeton': 0,
          'bilinmeyen': 2,
          'turler': {
            'ana': {'tur': 2, 'jeton': 0, 'bilinmeyen': 2},
          },
        },
      ],
    });
    expect(find.text('Gemini · 7 gün'), findsOneWidget);
    expect(find.text('Antigravity · 7 gün'), findsOneWidget);
    expect(find.textContaining('Claude Code'), findsNothing);
    expect(find.text('≥ 5.0B'), findsNWidgets(2));
    expect(find.text('bilinmiyor'), findsNWidgets(3)); // 7 gün, 30 gün, iş
    expect(
      find.text(
        'Gemini · Ana iş 3.0B · Sesli konuşma 2.0B · önbellek dışı 700',
      ),
      findsOneWidget,
    );
    expect(find.text('Silinen sohbetler'), findsOneWidget);
    expect(find.text('Gemini: Ana iş 3.0B · Sesli konuşma 2.0B'), findsOne);
  });

  testWidgets('eski köprünün yanıtıyla da açılır', (t) async {
    await ac(t, {'gunler': []});
    expect(find.text('Claude Code · 7 gün'), findsOneWidget);
    expect(find.textContaining('En çok harcayan'), findsNothing);
  });
}
