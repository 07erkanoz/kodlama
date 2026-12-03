// Ayarlar › Ajanlar bölümünün görüntüsü (KARE_DIZIN verilmezse atlanır).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/ekran/ayarlar_ekrani.dart';
import 'package:atolye/model/calisma.dart';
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
  testWidgets('ajanlar bölümü', (t) async {
    if (dizin == null) return;
    await t.runAsync(() async {
      await _font('Roboto', '/usr/share/fonts/TTF/Roboto-Regular.ttf');
      await _font('Roboto', '/usr/share/fonts/TTF/Roboto-Medium.ttf');
      await _font('MaterialIcons', Platform.environment['IKON']!);
    });
    SharedPreferences.setMockInitialValues({
      'flutter.kopruProfilleri': '[{"id":"p1","ad":"ofis","sunucu":"ofis","port":8765,"token":"x","makine":"erkan-ofis"}]',
      'flutter.etkinProfil': 'p1',
    });
    final c = Calisma(await Ayarlar.yukle());
    c.ajanlar = [
      {
        'ad': 'claude',
        'kurulu': true,
        'surum': '2.4.1 (Claude Code)',
        'giris': true,
        'hesap': 'ornek@posta.com',
      },
      {
        'ad': 'codex',
        'kurulu': true,
        'surum': 'codex-cli 0.173.0',
        'giris': true,
        'hesap': 'ornek@posta.com',
        'giris_sorunu': 'Your access token could not be refreshed because your refresh token was revoked.',
      },
      {'ad': 'agy', 'kurulu': true, 'surum': 'agy 1.5.22', 'giris': false},
    ];
    final anahtar = GlobalKey();
    t.view.physicalSize = const Size(900, 1500);
    t.view.devicePixelRatio = 2;
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: RepaintBoundary(
          key: anahtar,
          child: AyarlarEkrani(calisma: c, kategori: 'ajanlar'),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.runAsync(() async {
      final r =
          anahtar.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await r.toImage(pixelRatio: 2);
      final png = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/ajanlar.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
