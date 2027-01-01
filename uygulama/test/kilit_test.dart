import 'dart:io';

import 'package:atolye/arayuz/ayar_parcalari.dart';
import 'package:atolye/ekran/ayarlar_ekrani.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:atolye/arayuz/kilit_kapisi.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kilit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SahteArac extends KilitAraci {
  bool sonuc = true;
  final sorulan = <String>[];
  bool? parmakli;
  @override
  Future<bool> kullanilabilir() async => true;
  @override
  Future<bool> parmakIziSecilir() async => true;
  @override
  Future<bool> dogrula(String neden, {bool parmakIzi = true}) async {
    sorulan.add(neden);
    parmakli = parmakIzi;
    return sonuc;
  }
}

void main() {
  test('ekran görüntüsü ve son uygulamalar resmi hiçbir yerde kapatılmaz', () {
    final yasak = RegExp(
      'FLAG_SECURE|setRecentsScreenshotEnabled|setContentSensitivity',
    );
    for (final k in ['android/app/src/main', 'lib']) {
      for (final f in Directory(
        k,
      ).listSync(recursive: true).whereType<File>()) {
        if (!RegExp(r'\.(kt|java|xml|dart)$').hasMatch(f.path)) continue;
        expect(yasak.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
      }
    }
  });

  Future<(Kilit, SahteArac, Ayarlar)> kur({bool? acik}) async {
    SharedPreferences.setMockInitialValues({'uygulamaKilidi': ?acik});
    final a = await Ayarlar.yukle();
    final arac = SahteArac();
    return (Kilit(a, arac: arac), arac, a);
  }

  testWidgets(
    'kilitliyken arkası görünmez ve dokunulmaz; açılınca aynı yerde',
    (t) async {
      final (k, arac, _) = await kur(acik: true);
      arac.sonuc = false;
      var basildi = 0;
      final yazi = TextEditingController();
      await t.pumpWidget(
        MaterialApp(
          home: KilitKapisi(
            kilit: k,
            child: Scaffold(
              body: Column(
                children: [
                  TextField(controller: yazi),
                  TextButton(
                    onPressed: () => basildi++,
                    child: const Text('gizli'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pump();
      expect(
        arac.sorulan,
        hasLength(1),
        reason: 'açılışta kendiliğinden sorar',
      );
      expect(find.text('Atölye kilitli'), findsOneWidget);
      await t.tap(find.text('gizli'), warnIfMissed: false);
      expect(basildi, 0);
      arac.sonuc = true;
      await t.tap(find.text('Kilidi aç'));
      await t.pump();
      expect(find.text('Atölye kilitli'), findsNothing);
      await t.tap(find.text('gizli'));
      expect(basildi, 1);
      await t.enterText(find.byType(TextField), 'yarım');
      // Kısa ayrılış kilitlemez, uzunu kilitler; yazılan kalır.
      final s = DateTime(2026);
      k.yasam(AppLifecycleState.paused, simdi: s);
      k.yasam(
        AppLifecycleState.resumed,
        simdi: s.add(const Duration(minutes: 4)),
      );
      expect(k.kilitli, isFalse);
      arac.sonuc = false;
      k.yasam(AppLifecycleState.hidden, simdi: s);
      k.yasam(
        AppLifecycleState.paused,
        simdi: s.add(const Duration(minutes: 4)),
      );
      k.yasam(
        AppLifecycleState.resumed,
        simdi: s.add(const Duration(minutes: 5)),
      );
      await t.pump();
      expect(find.text('Atölye kilitli'), findsOneWidget);
      expect(yazi.text, 'yarım');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'önemli iş: kapalıyken sorulmaz, az önce doğrulandıysa yinelenmez',
    (t) async {
      final (k, arac, a) = await kur();
      expect(k.kilitli, isFalse);
      expect(await k.dogrula('x'), isTrue);
      expect(arac.sorulan, isEmpty);
      arac.sonuc = false;
      expect(await k.ayarla(true), isFalse);
      expect(a.uygulamaKilidi, isNull, reason: 'doğrulanmadan açılmaz');
      arac.sonuc = true;
      expect(await k.ayarla(true), isTrue);
      expect(a.uygulamaKilidi, isTrue);
      final n = arac.sorulan.length;
      expect(await k.dogrula('uzak'), isTrue);
      expect(arac.sorulan.length, n);
      arac.sonuc = false;
      expect(
        await k.ayarla(false),
        isFalse,
        reason: 'kapatmak da doğrulama ister',
      );
      expect(k.acik, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('bilgisayarda kilit yok', (t) async {
    final (k, arac, _) = await kur(acik: true);
    expect((k.acik, k.kilitli, arac.sorulan.length), (false, false, 0));
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'kilit ve parmak izi ayarların ana sayfasından ayrı ayrı kapatılır',
    (t) async {
      t.view.physicalSize = const Size(344, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final (k, arac, a) = await kur(acik: true);
      await k.ac();
      Kilit.ornek = k;
      addTearDown(() => Kilit.ornek = null);
      await t.pumpWidget(
        MaterialApp(home: AyarlarEkrani(calisma: SahteCalisma(a))),
      );
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Açık · parmak izi, yüz ya da PIN'), findsOneWidget);
      await t.tap(find.text('Kilit'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));

      // Vazgeçilirse olduğu gibi kalır.
      arac.sonuc = false;
      await t.tap(find.text('Parmak izi ve yüzle aç'));
      await t.pump();
      expect(a.kilitParmakIzi, isTrue);
      expect(arac.parmakli, isFalse, reason: 'PIN bilindiği doğrulanır');
      arac.sonuc = true;
      await t.tap(find.text('Parmak izi ve yüzle aç'));
      await t.pump();
      expect((a.kilitParmakIzi, k.acik), (false, true));
      await k.ac();
      expect(arac.parmakli, isFalse);

      await t.tap(find.text('Atölye\'yi kilitle'));
      await t.pump();
      expect(k.acik, isFalse);
      expect(find.text('Parmak izi ve yüzle aç'), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'ayarlarda kilit ve bağlı cihazlar dar ekranda taşmadan çizilir',
    (t) async {
      t.view.physicalSize = const Size(344, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final (k, _, a) = await kur(acik: true);
      Kilit.ornek = k;
      final c = SahteCalisma(a)..kopruYetenekleri = {'cihaz_anahtari'};
      await t.pumpWidget(
        MaterialApp(
          home: AyarlarEkrani(calisma: c, kategori: 'cihazlar'),
        ),
      );
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('Cihazların'), findsOneWidget);
      expect(
        find.text('Galaxy Z Fold8 Ultra'),
        findsNothing,
        reason: 'bu cihaz zaten ilk satırda',
      );
      Future<void> menu(String ad, String is_) async {
        final satir = find.ancestor(
          of: find.text(ad),
          matching: find.byType(AyarSatiri),
        );
        await t.tap(
          find.descendant(
            of: satir,
            matching: find.byIcon(Icons.more_vert_rounded),
          ),
        );
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.text(is_), findsOneWidget);
        await t.tapAt(const Offset(5, 2900));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
      }

      await menu('Eski telefon', 'Kaldır');
      await menu('Kayıp telefon', 'Yeniden izin ver');
      await t.pumpWidget(const SizedBox());
      Kilit.ornek = null;
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}

class SahteIstemci extends KopruIstemci {
  SahteIstemci() : super(port: 1, token: 't');
  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> params = const {},
  ]) async => op == 'cihaz_listesi'
      ? {
          'cihazlar': [
            {
              'kimlik': 'a',
              'ad': 'Galaxy Z Fold8 Ultra',
              'tur': 'android',
              'bu': true,
              'bagli': true,
            },
            {'kimlik': 'b', 'ad': 'Eski telefon', 'tur': 'android', 'son': 1},
          ],
          'engelli': [
            {'kimlik': 'c', 'ad': 'Kayıp telefon'},
          ],
        }
      : throw KopruHatasi('yok');
}

class SahteCalisma extends Calisma {
  SahteCalisma(super.ayarlar) {
    istemci = SahteIstemci();
  }
  @override
  Future<void> yenile() async {}
}
