import 'package:atolye/ekran/ayarlar_ekrani.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/telefon_adb.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SahteArac implements TelefonAdbAraci {
  ({bool wifi, bool izin, bool acik}) durum = (
    wifi: true,
    izin: true,
    acik: true,
  );
  final cagrilar = <String>[];
  @override
  Duration get bekleme => Duration.zero;
  @override
  void kodGelince(Future<void> Function(String kod, int? port) f) {}
  @override
  Future<bool> eslemeBasla() async {
    cagrilar.add('basla');
    return true;
  }

  @override
  Future<void> eslemeSonuc(bool tamam, String metin) async =>
      cagrilar.add('sonuc:$tamam');
  @override
  Future<void> eslemeVazgec() async => cagrilar.add('vazgec');
  @override
  Future<({bool wifi, bool izin, bool acik})> kablosuz({
    bool ac = false,
  }) async => durum;
}

/// Telefondaki köprünün yerine: adb'nin durumu bellekte.
class SahteCalisma extends Calisma {
  SahteCalisma(super.ayarlar);
  bool kurulu = true, esli = true, bagli = false, sunulan = false;
  int kapaliDeneme = 0;
  final istekler = <String>[];

  @override
  Future<({String host, int port, String token})> makineYolu(
    String id, {
    bool buyuk = false,
  }) async => (host: '127.0.0.1', port: 5000, token: 't');

  @override
  Future<Map<String, dynamic>> yereldeIste(
    String op, [
    Map<String, dynamic> arg = const {},
  ]) async {
    istekler.add(op);
    switch (op) {
      case 'adb_kur':
        kurulu = true;
      case 'adb_baglan':
        if (kapaliDeneme-- > 0) {
          throw KopruHatasi('kapalı', ayrinti: {'tur': 'adb_kapali'});
        }
        if (!esli) {
          throw KopruHatasi('eşleş', ayrinti: {'tur': 'adb_eslesme_gerek'});
        }
        bagli = true;
      case 'adb_esle':
        if (arg['kod'] != '123456') throw KopruHatasi('eşleşme olmadı');
        esli = bagli = true;
      case 'adb_paylas':
        sunulan = arg['acik'] == true;
    }
    return {
      'kurulu': kurulu,
      'cihazlar': [
        if (bagli)
          {'seri': '127.0.0.1:42001', 'durum': 'device', 'model': 'F976'},
      ],
      'paylasim': sunulan ? {'port': 15037} : null,
    };
  }
}

void main() {
  Future<(SahteCalisma, SahteArac, TelefonAdb)> kur() async {
    SharedPreferences.setMockInitialValues({});
    final ayar = await Ayarlar.yukle();
    ayar.kopruProfilleri = [
      {
        'id': 'p1',
        'ad': 'ofis',
        'token': 't',
        'ts_adres': '127.0.0.1',
        'ts_port': 1,
      },
    ];
    final c = SahteCalisma(ayar);
    final arac = SahteArac();
    return (c, arac, TelefonAdb(c, arac: arac));
  }

  test('ilk bağlantı: kurar, eşleştirme bekler, kod gelince açar', () async {
    final (c, arac, a) = await kur();
    c
      ..kurulu = false
      ..esli = false;
    await a.bagla('p1');
    expect(a.kodBekleniyor, isTrue);
    expect(arac.cagrilar, ['basla']);
    await a.kodGeldi('000000', 40001);
    expect((a.kodBekleniyor, a.hata), (true, 'eşleşme olmadı'));
    await a.kodGeldi('123456');
    expect((a.kodBekleniyor, a.bagli, a.acik), (false, true, true));
    expect(a.hata, isNull);
    expect(arac.cagrilar.last, 'sonuc:true');
    expect(a.hedef, 'p1');
    a.dispose();
  });

  test('eşleşmişse sormadan bağlanır; port gecikse de bekler', () async {
    final (c, arac, a) = await kur();
    c.kapaliDeneme = 2;
    await a.bagla('p1');
    expect((a.bagli, a.acik), (true, true));
    expect(arac.cagrilar, isEmpty);
    a.dispose();
  });

  test('kopunca kendisi geri kurar; Wi-Fi yoksa Ayarlar açılmaz', () async {
    final (c, arac, a) = await kur();
    await a.bagla('p1');
    c.bagli = c.sunulan = false; // telefon yeniden başladı
    arac.durum = (wifi: false, izin: true, acik: false);
    await a.denetle();
    expect((a.bagli, a.wifiYok), (false, true));
    arac.durum = (wifi: true, izin: true, acik: true);
    await a.denetle();
    expect((a.bagli, a.acik, a.hata), (true, true, null));
    expect(arac.cagrilar, isEmpty, reason: 'arka planda pencere açılmaz');
    await a.kapat();
    c.istekler.clear();
    await a.denetle();
    expect(c.istekler, isEmpty);
    a.dispose();
  });

  testWidgets('ayarlarda makine seçmek sohbetlerin makinesini değiştirmez', (
    t,
  ) async {
    t.view.physicalSize = const Size(900, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final (c, _, a) = await kur();
    a.dispose();
    await t.pumpWidget(MaterialApp(home: AyarlarEkrani(calisma: c)));
    expect(find.byIcon(Icons.unfold_more_rounded), findsOneWidget);
    // Bağlantı kurulmasın diye hedef çalışma başlatılmadan önce seçim denetlenir.
    expect(c.ayarHedefi, 'yerel');
    await t.tap(find.byIcon(Icons.unfold_more_rounded));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.runAsync(() async {
      await t.tap(find.text('ofis').last);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
    });
    expect(c.ayarHedefi, 'p1');
    expect(c.etkinMakine, 'yerel');
    final hedef = c.hedefCalismasi('p1');
    expect(hedef, isNot(same(c)));
    expect((hedef.profilAdi, hedef.ana), ('ofis', c));
    expect(c.profil, isNull);
    // Görünüm sayfası makineyle ilgisiz: telefonda seçici yok.
    t.view.physicalSize = const Size(400, 2400);
    await t.pumpWidget(const SizedBox());
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    expect(c.ayarHedefi, 'yerel', reason: 'ayarlardan çıkınca seçim biter');
    await t.pumpWidget(
      MaterialApp(
        home: AyarlarEkrani(calisma: c, kategori: 'gorunum'),
      ),
    );
    expect(find.text('Aydınlık'), findsOneWidget);
    expect(find.byIcon(Icons.unfold_more_rounded), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() => Future<void>.delayed(const Duration(seconds: 5)));
    await t.pump(const Duration(minutes: 3));
  });
}
