import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/sohbet_gorunumu.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Proje güveni sorusu: yalnız "Güvenme" ve "Güven" düğmeleri, iki dilde, dar
/// ve geniş ekranda taşmadan. KARE_DIZIN verilirse görüntüsü de yazılır.
void main() {
  tearDown(() => Dil.ayarla('tr'));
  final dizin = Platform.environment['KARE_DIZIN'];

  for (final (dil, en, guvenme, guven, baslik) in [
    ('tr', 360.0, 'Güvenme', 'Güven', 'Bu projeye güveniyor musun? 3dproje'),
    ('en', 884.0, "Don't trust", 'Trust', 'Do you trust this project? 3dproje'),
  ]) {
    testWidgets('güven kartı ($dil)', (t) async {
      if (dizin != null) {
        await t.runAsync(() async {
          for (final (aile, yol) in [
            ('Roboto', '/usr/share/fonts/TTF/Roboto-Regular.ttf'),
            ('monospace', '/usr/share/fonts/TTF/JetBrainsMono-Regular.ttf'),
            ('MaterialIcons', Platform.environment['IKON'] ?? ''),
          ]) {
            final f = File(yol);
            if (!f.existsSync()) continue;
            await (FontLoader(aile)..addFont(
                  Future.value(ByteData.sublistView(f.readAsBytesSync())),
                ))
                .load();
          }
        });
      }
      Dil.ayarla(dil);
      addTearDown(t.view.reset);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(en, 800);
      final kararlar = <String>[];
      final anahtar = GlobalKey();
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(platform: TargetPlatform.android),
          home: Scaffold(
            body: RepaintBoundary(
              key: anahtar,
              child: Material(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: BekleyenOnaylar(
                    onaylar: [
                      OnayOge(
                        'r',
                        'Proje güveni',
                        '3dproje',
                        '• .claude/settings.json\n  hooks.SessionStart: sh kur.sh\n'
                            '• .mcp.json\n  mcpServers.arac: node arac.js',
                        dil == 'en'
                            ? 'This project has settings that run commands by themselves when the agent starts, or that allow actions without asking you. Trust it if you know the project. If you don\'t, the agent still works; only these stay off.'
                            : 'Bu projede, ajan açılınca kendiliğinden çalışan ya da sana sormadan izin veren ayarlar var. Projeyi tanıyorsan güven. Güvenmezsen ajan yine çalışır, yalnız bunlar kapalı kalır.',
                        guven: true,
                      ),
                    ],
                    ajan: 'claude',
                    projede: true,
                    karar: (_, k) => kararlar.add(k),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      expect(find.text(baslik), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is ButtonStyleButton),
        findsNWidgets(2 + find.byType(TextButton).evaluate().length),
      );
      await t.ensureVisible(find.text(guvenme));
      await t.tap(find.text(guvenme));
      await t.tap(find.text(guven));
      expect(kararlar, ['red', 'izin']);
      if (dizin != null) {
        await t.runAsync(() async {
          final r =
              anahtar.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final b = await (await r.toImage(pixelRatio: 2))
              .toByteData(format: ui.ImageByteFormat.png);
          File('$dizin/guven_$dil.png')
              .writeAsBytesSync(b!.buffer.asUint8List());
        });
      }
    });
  }
}
