import 'dart:io';

import 'package:atolye/ekran/ana_ekran.dart';
import 'package:atolye/ekran/terminal_sayfasi.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SahteCalisma extends Calisma {
  SahteCalisma(super.ayarlar);
  BaglantiDurumu durum = BaglantiDurumu.kapali;
  @override
  BaglantiDurumu get baglanti => durum;
  @override
  String get kopruEtiketi => 'erkan-ofis';
  @override
  Map<String, dynamic>? get profil => {'id': 'ofis', 'ad': 'erkan-ofis'};
}

/// Terminal, uzak masaüstünün yanında: başlangıçta kart, üst çubukta düğme.
void main() {
  testWidgets('bağlı makinenin terminali tek dokunuşla açılır', (t) async {
    if (Platform.environment['KARE_FONT'] case final f?) {
      for (final (ad, yol) in [
        ('Roboto', '$f/Roboto-Regular.ttf'),
        ('MaterialIcons', '$f/MaterialIcons-Regular.otf'),
      ]) {
        final b = File(yol).readAsBytesSync();
        await t.runAsync(
          () => (FontLoader(
            ad,
          )..addFont(Future.value(ByteData.sublistView(b)))).load(),
        );
      }
    }
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = const Size(746, 1700);
    SharedPreferences.setMockInitialValues({'kurulumBitti': true});
    final c = SahteCalisma(await Ayarlar.yukle());
    await t.pumpWidget(MaterialApp(home: AnaEkran(calisma: c)));
    await t.pump();
    // Bağlı değilken sunulmaz
    expect(find.byIcon(Icons.terminal_rounded), findsNothing);

    c
      ..durum = BaglantiDurumu.bagli
      ..kopruYetenekleri = {'terminal', 'canli_girdi'};
    c.notifyListeners();
    await t.pump();
    expect(find.byTooltip('Terminali aç'), findsOneWidget);
    final kart = find.text('erkan-ofis terminalini aç');
    expect(kart, findsOneWidget);
    expect(find.text('erkan-ofis masaüstünü kullan'), findsOneWidget);
    if (Platform.environment['KARE'] case final yol?) {
      await expectLater(find.byType(AnaEkran), matchesGoldenFile(yol));
    }
    await t.ensureVisible(kart);
    await t.tap(kart);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(TerminalSayfasi), findsOneWidget);
    expect(find.text('Terminal · erkan-ofis'), findsOneWidget);
    // Aynı makinede aynı kabuk: çıkıp dönünce kaldığı yerden
    expect(
      identical(
        c.makineTerminali(c.etkinMakine),
        c.makineTerminali(c.etkinMakine),
      ),
      isTrue,
    );
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
