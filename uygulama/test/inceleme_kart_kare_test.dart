// İnceleme kartının görüntüsü (KARE_DIZIN verilmezse atlanır).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/inceleme_kartlari.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _font(String aile, String yol) async {
  final f = File(yol);
  if (!f.existsSync()) return;
  await (FontLoader(
    aile,
  )..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
}

void main() {
  final dizin = Platform.environment['KARE_DIZIN'];
  testWidgets('inceleme kartı', (t) async {
    if (dizin == null) return;
    await t.runAsync(() async {
      await _font('Roboto', '/usr/share/fonts/TTF/Roboto-Regular.ttf');
      await _font('Roboto', '/usr/share/fonts/TTF/Roboto-Medium.ttf');
      await _font(
        'monospace',
        '/usr/share/fonts/TTF/JetBrainsMono-Regular.ttf',
      );
      await _font('MaterialIcons', Platform.environment['IKON']!);
    });
    const d = 'lifeos_store/kisisel_yedek.py';
    final o = IncelemeOge(ajan: 'codex', model: 'gpt-6.2-sol', sayi: 1, ust: 3)
      ..durum = 'rapor'
      ..karar = 'duzelt'
      ..ozet = 'Geri getirme hedefi güvenle denetlemiyor ve eksik yedek başarılı sayılıyor; birkaç veri kaybı yolu var.'
      ..metin = 'KARAR: DÜZELT'
      ..bulgular = const [
        Bulgu(
          onem: 'onemli',
          metin: '',
          dosya: d,
          satir: 714,
          baslik: 'Geri getirme var olan dosyanın üzerine yazabilir',
          ayrinti: 'Kontrol ile os.replace arasında aynı adla dosya oluşursa ezilir; bozuk sembolik bağlantıyı exists() görmez.',
        ),
        Bulgu(
          onem: 'onemli',
          metin: '',
          dosya: d,
          satir: 714,
          baslik: 'Farklı diske geri getirme EXDEV ile yarıda kalıyor',
          ayrinti: 'os.replace dosya sistemleri arasında çalışmaz.',
        ),
        Bulgu(
          onem: 'onemli',
          metin: '',
          dosya: d,
          satir: 463,
          baslik: 'restic çıkış 3 başarı sayılıyor',
          ayrinti: 'Okunamayan dosya varken eski anlıklar temizlenir.',
        ),
        Bulgu(
          onem: 'not',
          metin: '',
          dosya:
              'iso/airootfs/usr/lib/systemd/user/lifeos-yedek-kisisel.service',
          satir: 6,
          baslik: 'Servis XDG_CONFIG_HOME ayarını yok sayıyor',
          ayrinti: 'Özel yapılandırma dizininde servis başlamaz.',
        ),
      ];
    final anahtar = GlobalKey();
    t.view.physicalSize = const Size(900, 1400);
    t.view.devicePixelRatio = 2;
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: Scaffold(
          body: RepaintBoundary(
            key: anahtar,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: IncelemeKarti(oge: o, yazan: 'claude', ilet: () async {}),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('restic çıkış 3 başarı sayılıyor'));
    await t.pump();
    await t.runAsync(() async {
      final r =
          anahtar.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await r.toImage(pixelRatio: 2);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/inceleme_karti.png')
          .writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
