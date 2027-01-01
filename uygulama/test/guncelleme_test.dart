import 'package:atolye/servis/guncelleme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _surum(
  String etiket, {
  bool apk = true,
  bool taslak = false,
}) => {
  'tag_name': etiket,
  'name': 'Atölye APK ${etiket.split('-').last}',
  'draft': taslak,
  'published_at': '2026-11-25T07:17:23Z',
  'body': 'arm64',
  'assets': [
    if (apk)
      {
        'name': 'atolye-arm64.apk',
        'size': 108166984,
        'digest': 'sha256:ABCDEF',
        'browser_download_url':
            'https://github.com/o/r/releases/download/$etiket/atolye-arm64.apk',
      },
  ],
};

void main() {
  testWidgets('Windows: çalışan iş bitmeden kurulmaz; istenirse hemen', (
    t,
  ) async {
    addTearDown(() {
      guncellemeMesgul = null;
      guncellemeIndirmesi.value = const IndirmeDurumu();
    });
    var mesgul = true, bitti = 0;
    guncellemeMesgul = () async => mesgul;
    guncellemeBekle().then((_) => bitti++);
    await t.pump(const Duration(seconds: 1));
    expect(guncellemeIndirmesi.value.bekliyor, isTrue);
    await t.pump(const Duration(seconds: 20));
    expect(bitti, 0);
    mesgul = false;
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(bitti, 1);

    mesgul = true;
    guncellemeBekle().then((_) => bitti++);
    await t.pump(const Duration(seconds: 1));
    guncellemeyiSimdiKur();
    await t.pump(const Duration(seconds: 1));
    expect(bitti, 2);

    // Bir anlık kopma beklemeyi bitirmez; köprü bir dakika yanıtsızsa kapalıdır.
    var kopuk = true;
    guncellemeMesgul = () async =>
        kopuk ? throw StateError('bağlı değil') : true;
    guncellemeBekle().then((_) => bitti++);
    Future<void> sn(int n) async {
      for (var i = 0; i < n * 2; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
    }

    await sn(20);
    kopuk = false;
    await sn(10);
    kopuk = true;
    await sn(50);
    expect(bitti, 2);
    await sn(20);
    expect(bitti, 3);
  });

  test('yalnız APK\'lı apk-N sürümleri, yeniden eskiye', () {
    final s = surumleriAyikla([
      _surum('apk-21'),
      _surum('apk-23'),
      _surum('v1.0'),
      _surum('apk-24', apk: false),
      _surum('apk-25', taslak: true),
      _surum('apk-22'),
    ]);
    expect(s.map((x) => x.numara), [23, 22, 21]);
    expect(s.first.kod, 123); // iş akışı: --build-number 100+N
    expect(s.first.sha256, 'abcdef');
    expect(s.first.ad, 'Atölye APK 23');
  });

  test('Windows yalnız kendi kurulum dosyası olan sürümleri görür', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final s23 = _surum('apk-23');
    s23['assets'] = [
      ...s23['assets'] as List,
      for (final ad in [
        'atolye-windows-x64.zip',
        'atolye-windows-x64-kurulum.exe',
      ])
        {
          'name': ad,
          'size': 42,
          'digest': 'sha256:AB',
          'browser_download_url': 'https://github.com/o/r/$ad',
        },
    ];
    final s = surumleriAyikla([_surum('apk-24'), s23]);
    expect(s.map((x) => x.numara), [23]);
    expect(s.single.apk.path, endsWith('kurulum.exe'));
    expect(s.single.boyut, 42);
  });

  test('kurulu sürümden yeni olan bulunur', () {
    final s = surumleriAyikla([_surum('apk-23'), _surum('apk-22')]);
    expect(yeniSurumuBul(s, 122)?.numara, 23);
    expect(yeniSurumuBul(s, 123), isNull);
    expect(yeniSurumuBul(s, 200), isNull);
  });
}
