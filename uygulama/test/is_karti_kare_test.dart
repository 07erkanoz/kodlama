// İş kartının görüntüsünü PNG'ye döker (KARE_DIZIN verilmezse atlanır).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/kod_sehri/is_karti.dart';
import 'package:atolye/arayuz/kod_sehri/sehir.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _font(String aile, String yol) async {
  final f = File(yol);
  if (!f.existsSync()) return;
  await (FontLoader(
    aile,
  )..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
}

void main() {
  final dizin = Platform.environment['KARE_DIZIN'];
  testWidgets('iş kartı görüntüleri', (t) async {
    if (dizin == null) return;
    await t.runAsync(() async {
      await _font('Roboto', '/usr/share/fonts/TTF/Roboto-Regular.ttf');
      await _font('Roboto', '/usr/share/fonts/TTF/Roboto-Bold.ttf');
      await _font(
        'monospace',
        '/usr/share/fonts/TTF/JetBrainsMono-Regular.ttf',
      );
      await _font('MaterialIcons', Platform.environment['IKON']!);
    });
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final dosyalar = [
      ('lib/model/sohbet.dart', 600),
      ('lib/ekran/a.dart', 300),
    ];
    (SehirOyunu, Sohbet) yeni() {
      final o = SehirOyunu(
        sehir: Sehir.kur(dosyalar),
        cwd: '/p',
        ajan: 'claude',
      );
      final s = Sohbet(c.istemci, {
        'id': 'x',
        'ajan': 'claude',
        'cwd': '/p',
        'baslik': 'b',
      });
      return (o, s);
    }

    void ikisi(SehirOyunu o, Sohbet s, Map<String, dynamic> e) {
      o.olay(e);
      s.isle(e);
    }

    void ilerle(SehirOyunu o, int n) {
      for (var i = 0; i < n; i++) {
        o.ilerle(1);
      }
    }

    final kartlar = <Widget>[];
    // düşünme
    {
      final (o, s) = yeni();
      ikisi(o, s, {'ev': 'durum', 'durum': 'calisiyor'});
      ikisi(o, s, {
        'ev': 'dusunce_parca',
        'anahtar': 'd',
        'metin': 'Kullanıcı yedekleme sayfasını istiyor.\nÖnce mevcut Yönetim taslaklarının yapısına bakmalıyım.\nSonra restic ile hangi komutların gerektiğini çıkarırım.',
      });
      ilerle(o, 30);
      kartlar.add(IsKarti(oyun: o, sohbet: s));
    }
    // okuma
    {
      final (o, s) = yeni();
      ikisi(o, s, {
        'ev': 'arac',
        'aid': 'a',
        'ad': 'Read',
        'ozet': '/p/lib/model/sohbet.dart',
        'girdi': '{"file_path":"/p/lib/model/sohbet.dart"}',
      });
      ikisi(o, s, {
        'ev': 'arac_sonuc',
        'aid': 'a',
        'cikti': [
          for (var i = 1; i < 30; i++) '    $i→  final satir$i = oku($i);',
        ].join('\n'),
      });
      ilerle(o, 160);
      kartlar.add(IsKarti(oyun: o, sohbet: s));
    }
    // yazma
    {
      final (o, s) = yeni();
      ikisi(o, s, {
        'ev': 'arac',
        'aid': 'b',
        'ad': 'Edit',
        'ozet': '/p/lib/ekran/a.dart',
        'girdi': '{"file_path":"/p/lib/ekran/a.dart","old_string":"final x = 1;\\nreturn x;","new_string":"final x = hesapla();\\nif (x > 0) kaydet(x);\\nreturn x;"}',
      });
      ilerle(o, 90);
      kartlar.add(IsKarti(oyun: o, sohbet: s));
    }
    // test
    {
      final (o, s) = yeni();
      ikisi(o, s, {
        'ev': 'arac',
        'aid': 'c',
        'ad': 'Bash',
        'ozet': 'flutter test',
        'girdi': '{"command":"flutter test"}',
      });
      ikisi(o, s, {
        'ev': 'arac_sonuc',
        'aid': 'c',
        'cikti': '00:01 +12: sohbet testleri\n00:02 +28: kaydırma\n00:02 +31: All tests passed!',
      });
      ilerle(o, 200);
      kartlar.add(IsKarti(oyun: o, sohbet: s));
    }
    // inceleme raporu
    {
      final (o, s) = yeni();
      o.olay({
        'ev': 'inceleme',
        'durum': 'basladi',
        'ajan': 'codex',
        'model': 'gpt-5.2',
        'sayi': 1,
        'ust': 3,
        'dosyalar': ['lib/ekran/a.dart'],
      });
      o.olay({
        'ev': 'inceleme',
        'durum': 'rapor',
        'karar': 'duzelt',
        'bulgular': [
          {
            'onem': 'onemli',
            'metin': 'lib/ekran/a.dart:12 — hesapla() null dönebilir, kaydet çağrısı korunmuyor',
          },
          {
            'onem': 'not',
            'metin': 'lib/ekran/a.dart:3 — değişken adı daha açık olabilir',
          },
        ],
      });
      ilerle(o, 20);
      kartlar.add(IsKarti(oyun: o, sohbet: s));
    }
    final anahtar = GlobalKey();
    t.view.physicalSize = const Size(900, 2000);
    t.view.devicePixelRatio = 2;
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: RepaintBoundary(
          key: anahtar,
          child: Material(
            color: Colors.transparent,
            child: Container(
              color: const Color(0xFF04060D),
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  for (final k in kartlar)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: k,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 400));
    await t.runAsync(() async {
      final r =
          anahtar.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await r.toImage(pixelRatio: 2);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/is_karti.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
