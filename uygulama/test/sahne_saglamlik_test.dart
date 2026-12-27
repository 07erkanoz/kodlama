// Sahneler gerçek görünümün içinde: işler bir anda gidince, yöneten
// kaybolunca ve pencere çok küçülünce çökmez; yeni tur eskisini taşımaz.
import 'package:atolye/arayuz/sahne/sahne.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/is_durumu.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sahne_kare_test.dart' show tablolar;

void main() {
  for (final tur in SahneTuru.values) {
    testWidgets('${tur.name}: ani değişim ve küçük pencere', (t) async {
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final mock = tablolar['mock']!;
      Future<void> goster(IsTablosu x, {int kare = 3}) async {
        await t.pumpWidget(
          MaterialApp(
            home: SahneGorunumu(tur: tur, tablo: x, ustPay: 64, altPay: 170),
          ),
        );
        for (var i = 0; i < kare; i++) {
          await t.pump(const Duration(milliseconds: 90));
        }
        expect(t.takeException(), isNull);
      }

      for (final b in const [
        Size(884, 800),
        Size(854, 384),
        Size(300, 235),
        Size(120, 90),
        Size(60, 45),
        Size(20, 10),
        Size(800, 1280),
      ]) {
        t.view.physicalSize = b;
        await goster(mock);
        await t.runAsync(
          () => Future.delayed(const Duration(milliseconds: 250)),
        );
        await goster(mock, kare: 12);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        // Yöneten gider, işleri kalır; sonra tek iş, sonra hiçbiri.
        final sef = mock.sef!;
        await goster(
          IsTablosu([
            for (final x in mock.isler)
              if (x.kimlik != sef.kimlik) x,
          ]),
        );
        await goster(tablolar['tek']!);
        await goster(IsTablosu.bos, kare: 8);
        await goster(tablolar['bitti']!);
      }

      // Ekran gizliyken durur, dönünce sürer.
      await goster(mock);
      final d = t.binding;
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
        d.handleAppLifecycleStateChanged(s);
      }
      await t.pump(const Duration(seconds: 1));
      final o = t.state<SahneGorunumuState>(find.byType(SahneGorunumu)).oyun!;
      final once = o.zaman;
      await t.pump(const Duration(seconds: 1));
      expect(o.zaman, once);
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        d.handleAppLifecycleStateChanged(s);
      }
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 90));
      }
      expect(o.zaman, greaterThan(once));
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('yeni tur eski turun planını ve raporunu taşımaz', (t) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    Map<String, dynamic> o(String id, String durum, [String? ana]) => {
      'id': id,
      'baslik': id,
      'ajan': 'codex',
      'durum': durum,
      'cwd': '/p/x',
      'ana_oturum': ana,
    };
    c.oturumlar = [o('a', 'calisiyor'), o('b', 'calisiyor', 'a')];
    final d = IsDurumu(c), m = c.etkinMakine;
    Future<void> isle(Map<String, dynamic> e) async {
      d.olay(m, {'oturum': 'b', ...e});
      await t.pump(const Duration(milliseconds: 120));
    }

    AjanIsi b() => d.tablo.is_('$m/b')!;
    await isle({'ev': 'durum', 'durum': 'calisiyor'});
    await isle({
      'ev': 'arac',
      'ad': 'TodoWrite',
      'girdi': {
        'todos': [
          {'status': 'completed'},
        ],
      },
    });
    expect(b().plan, (1, 1));
    // Akarken gelen parçadan sonra tamamlanan metin rapor sayılır.
    await isle({'ev': 'parca', 'metin': 'Ol'});
    await isle({'ev': 'metin', 'metin': 'Oldu.'});
    c.oturumlar = [o('a', 'calisiyor'), o('b', 'bosta', 'a')];
    await isle({'ev': 'bitti'});
    expect(d.tablo.soz!.metin, 'Oldu.');
    c.oturumlar = [o('a', 'calisiyor'), o('b', 'calisiyor', 'a')];
    await isle({'ev': 'durum', 'durum': 'calisiyor'});
    expect((b().plan, b().eylem, b().adim), (null, '', 0));
    // Biten işin süresi yeni olay gelmese de dolar.
    c.oturumlar = [o('a', 'bosta'), o('b', 'bosta', 'a')];
    await isle({'ev': 'bitti'});
    expect(d.tablo.isler, isNotEmpty);
    d.dispose();
  });
}
