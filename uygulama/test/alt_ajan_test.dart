// Claude'un alt ajanları: adımları sohbete karışmaz, alt ajan kartının altında
// toplanır; kart açılınca adımlar görünür.
import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<(Calisma, Sohbet)> _kur() async {
  SharedPreferences.setMockInitialValues({});
  final c = Calisma(await Ayarlar.yukle());
  final s = Sohbet(c.istemci, {
    'id': 'o1',
    'ajan': 'claude',
    'baslik': 'deneme',
    'cwd': '/p',
  });
  s.isle({'ev': 'kullanici', 'metin': 'incele'});
  s.isle({'ev': 'durum', 'durum': 'calisiyor'});
  s.isle({
    'ev': 'arac',
    'aid': 'T',
    'ad': 'Agent',
    'ozet': 'Katman haritası',
    'girdi':
        '{"description": "Katman haritası", "prompt": "lib/ klasörünü tara"}',
  });
  s.isle({'ev': 'alt_ajan', 'aid': 'T', 'durum': 'basladi'});
  s.isle({
    'ev': 'arac',
    'aid': 'R',
    'ad': 'Read',
    'alt': 'T',
    'ozet': '/p/lib/a.dart',
    'girdi': '{"file_path": "/p/lib/a.dart"}',
  });
  return (c, s);
}

void main() {
  test('alt ajanın adımı sohbete değil kartına girer', () async {
    final (_, s) = await _kur();
    final araclar = s.ogeler.whereType<AracOge>().toList();
    expect(araclar.map((a) => a.aid), ['T']);
    expect(araclar.single.altlar.map((a) => a.aid), ['R']);
    expect(s.etkinlik?.metin, 'Alt ajan · dosya okuyor');
    s.isle({'ev': 'arac_sonuc', 'aid': 'R', 'cikti': 'x'});
    expect(araclar.single.altlar.single.bitti, isTrue);
    s.isle({'ev': 'arac_sonuc', 'aid': 'T', 'cikti': 'Rapor: 3 katman'});
    s.isle({'ev': 'alt_ajan', 'aid': 'T', 'durum': 'bitti'});
    expect(araclar.single.altSuruyor, isFalse);
  });

  test('arka planda çalışan alt ajan, aracın sonucu gelse de sürer', () async {
    final (_, s) = await _kur();
    s.isle({'ev': 'alt_ajan', 'aid': 'T', 'durum': 'basladi', 'arka': true});
    s.isle({'ev': 'arac_sonuc', 'aid': 'T', 'cikti': 'Async agent launched'});
    final a = s.ogeler.whereType<AracOge>().single;
    expect(a.bitti, isTrue);
    expect(a.altSuruyor, isTrue);
    s.isle({'ev': 'alt_ajan', 'aid': 'T', 'durum': 'bitti'});
    expect(a.altSuruyor, isFalse);
  });

  testWidgets('kart açılınca alt ajanın adımları görünür', (t) async {
    final (c, s) = await _kur();
    t.view.physicalSize = const Size(800, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SohbetGorunumu(calisma: c, sohbet: s),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('1 adım'), findsNothing); // tur özeti kapalı
    // tur özeti: "Alt görev" satırı (durum satırı da "Alt ajan…" yazar)
    await t.tap(find.text('Alt görev', findRichText: true));
    await t.pump(const Duration(milliseconds: 300));
    // turun araç satırı: "Alt görev  Katman haritası"
    await t.tap(find.text('Alt görev  Katman haritası', findRichText: true));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('1 adım'), findsOneWidget);
    await t.tap(find.text('1 adım'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('lib/ klasörünü tara'), findsOneWidget);
    expect(find.textContaining('a.dart'), findsWidgets);
  });
}
