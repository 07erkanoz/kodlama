import 'dart:convert';
import 'dart:io';

import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/hafiza_sayfasi.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'kopru_selami.dart';

/// Genel hafıza: uygulama metni ve o makineyle son eşitlenen hâlini (taban)
/// gönderir, köprünün birleştirdiği metni saklar; sayfadan düzenlenir.
void main() {
  setUp(() => Dil.ayarla('tr'));

  test('eşitleme: taban makine başına saklanır, olay üstüne yazmaz', () async {
    SharedPreferences.setMockInitialValues({'genelHafiza': '- evden\n'});
    final istekler = <Map>[];
    var kopruMetni = '- evden\n- ofisten\n';
    WebSocket? soket;
    final s = await HttpServer.bind('127.0.0.1', 0);
    s.listen((r) async {
      final ws = soket = await WebSocketTransformer.upgrade(r);
      ws.listen((h) {
        if (selamYaniti(h) case final y?) return ws.add(y);
        final m = jsonDecode('$h') as Map;
        if (m['op'] == 'genel_hafiza') istekler.add(m);
        ws.add(
          jsonEncode({
            'no': m['no'],
            'sonuc': m['op'] == 'genel_hafiza' ? {'metin': kopruMetni} : {},
          }),
        );
      });
    });
    final c = Calisma(await Ayarlar.yukle());
    c.istemci = KopruIstemci(port: s.port, token: 't');
    await c.istemci.baglan();
    c.olaylariDinle();
    await c.genelHafizaEsitle();
    expect(istekler.single['metin'], '- evden\n');
    expect(istekler.single.containsKey('taban'), isFalse);
    expect(c.ayarlar.genelHafiza, kopruMetni);
    expect(c.ayarlar.genelHafizaTabanlari, {'yerel': kopruMetni});

    Future<void> olay(String metin) async {
      soket!.add(jsonEncode({'ev': 'genel_hafiza', 'metin': metin}));
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }

    // ajan yazdı: fark yoksa doğrudan alınır
    await olay('- ajandan\n');
    expect(c.ayarlar.genelHafiza, '- ajandan\n');
    expect(istekler, hasLength(1));
    // başka makinede eklenen henüz buraya gitmediyse silinmez, birleştirilir
    c.ayarlar.genelHafiza = '- ajandan\n- başka makineden\n';
    kopruMetni = '- ajandan\n- yeni\n- başka makineden\n';
    await olay('- ajandan\n- yeni\n');
    expect(istekler.last['metin'], '- ajandan\n- başka makineden\n');
    expect(istekler.last['taban'], '- ajandan\n');
    expect(c.ayarlar.genelHafiza, kopruMetni);
    await c.istemci.kapat();
    await s.close(force: true);
  });

  testWidgets('sayfa: şablon görünür, düzenlenip kaydedilir', (t) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final ist = _Sahte();
    c.istemci = ist;
    t.view.physicalSize = const Size(380, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: HafizaSayfasi(calisma: c)));
    await t.pumpAndSettle();
    expect(find.text('Genel hafıza'), findsOneWidget);
    expect(find.textContaining('## Tercihler'), findsOneWidget);
    expect(find.text('Kaydet'), findsNothing);
    await t.enterText(find.byType(TextField), 'Kısa yaz');
    await t.pump();
    await t.tap(find.text('Kaydet'));
    await t.pumpAndSettle();
    expect(ist.gelen, {'metin': 'Kısa yaz', 'taban': ''});
    expect(find.textContaining('- Kısa yaz'), findsOneWidget);
    expect(find.text('Kaydet'), findsNothing);
    expect(c.ayarlar.genelHafiza, '## Tercihler\n- Kısa yaz\n');
    expect(t.takeException(), isNull);
  });
}

class _Sahte extends KopruIstemci {
  _Sahte() : super(port: 1, token: 't');
  Map<String, dynamic>? gelen;

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> alanlar = const {},
    Duration? sure,
  ]) async {
    if (alanlar.isEmpty) {
      return {
        'metin': '',
        'bos': '# Genel hafıza\n\n## Tercihler\n',
        'yol': '/e',
      };
    }
    gelen = alanlar;
    return {'metin': '## Tercihler\n- Kısa yaz\n'};
  }
}
