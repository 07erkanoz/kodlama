import 'dart:async';
import 'dart:convert';

import 'package:atolye/model/bildirim_yoneticisi.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/launcher_yoneticisi.dart';
import 'package:atolye/model/widget_yoneticisi.dart';
import 'package:atolye/model/yanki_secimi.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:atolye/servis/kopru_istemci.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// LifeOS Launcher'daki Atölye sayfası: Android tarafına giden veri ve oradan
/// gelen komutlar.
void main() {
  const kanal = MethodChannel('atolye/launcher');

  Future<Calisma> calisma([Map<String, Object> ayar = const {}]) async {
    SharedPreferences.setMockInitialValues({'kurulumBitti': true, ...ayar});
    final c = Calisma(await Ayarlar.yukle())
      ..kopruYetenekleri = {
        'gemini_ses',
        'isci_acp',
        'isci_gemini',
        'asistan',
        'ses',
        'kimlik_kanali',
      };
    c.modeller['claude'] = [
      {
        'id': 'opus',
        'ad': 'Opus 5.6',
        'varsayilan': true,
        'varsayilan_effort': 'high',
        'effortlar': ['low', 'high', 'max'],
      },
      {
        'id': 'haiku',
        'ad': 'Haiku 5.5',
        'effortlar': ['low', 'high'],
      },
    ];
    for (final a in ['codex', 'agy', 'gemini']) {
      c.modeller[a] = [
        {
          'id': '$a-1',
          'ad': a,
          'varsayilan': true,
          'effortlar': ['low', 'high'],
        },
      ];
    }
    return c;
  }

  testWidgets('sayfa açılınca beslenir, kapanınca susar; komutlar gider', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final c = await calisma();
    final k = _Kopru();
    c.istemci = k;
    k.durum.value = BaglantiDurumu.bagli;
    c.oturumlar = [
      for (final (i, id) in ['a', 'b'].indexed)
        {
          'id': id,
          'ajan': 'claude',
          'baslik': 'Sohbet $id',
          'model': 'opus',
          'durum': 'bos',
          'son_metin': '**Bitti:** $id',
          'guncelleme': 10 - i,
        },
    ];
    final giden = <String, List<Map>>{};
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(kanal, (m) async {
      if (m.method == 'hazir') return false;
      if (m.method == 'ver') {
        final a = m.arguments as Map;
        (giden['${a['ad']}'] ??= []).add(
          jsonDecode(a['json'] as String) as Map,
        );
      }
      return null;
    });
    Future<Object?> android(String ad, Object? veri) async {
      final yanit = Completer<ByteData?>();
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        kanal.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(ad, veri)),
        yanit.complete,
      );
      return const StandardMethodCodec().decodeEnvelope((await yanit.future)!);
    }

    Future<Object?> komut(Map<String, Object?> j) =>
        android('komut', jsonEncode(j));
    Future<void> gec() async {
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
    }

    final gezgin = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      MaterialApp(navigatorKey: gezgin, home: const Scaffold()),
    );
    final b = BildirimYoneticisi(c);
    LauncherYoneticisi(c, b, WidgetYoneticisi(c, b, gezgin));
    await gec();
    expect(giden, isEmpty, reason: 'sayfa görünmüyorken hesaplanmaz');

    await android('dinle', true);
    await gec();
    final d = giden['durum']!.last;
    expect((d['kurulum'], d['bagli'], d['secili']), (true, true, 'a'));
    expect((d['oturumlar'] as List).first, containsPair('model', 'Opus 5.6'));
    expect((d['oturumlar'] as List).first, containsPair('ne', 'Bitti: a'));
    expect(giden['akis']!.last['oturum'], 'a');
    expect(giden['akis']!.last['satirlar'], [
      {'t': 'sen', 'm': 'geçmiş a'},
    ]);
    expect(giden['ses']!.last['durum'], 'kapali');
    expect(giden['secenek']!.last['geminiAnahtari'], false);

    expect(await komut({'ad': 'sec', 'oturum': 'b'}), '');
    await gec();
    expect(giden['durum']!.last['secili'], 'b');
    expect(giden['akis']!.last['oturum'], 'b');

    expect(
      await komut({'ad': 'gonder', 'oturum': 'b', 'metin': ' Devam et '}),
      '',
    );
    expect(k.gelen.last.$1, 'gonder');
    expect(k.gelen.last.$2['metin'], 'Devam et');
    expect(
      await komut({'ad': 'onay', 'oturum': 'b', 'rid': 'r', 'karar': 'hep'}),
      '',
    );
    expect(k.gelen.last.$1, 'onay');
    expect(k.gelen.last.$2, {'oturum': 'b', 'rid': 'r', 'karar': 'hep'});
    expect(await komut({'ad': 'durdur', 'oturum': 'b'}), '');
    expect(k.gelen.last.$1, 'durdur');

    // Açılamayan konuşmanın nedeni sayfaya gider.
    c.kopruYetenekleri = {'gemini_ses'};
    expect(await komut({'ad': 'ses'}), contains('bilmiyor'));
    await gec();
    expect(giden['ses']!.last['hata'], contains('bilmiyor'));

    await android('dinle', false);
    final once = giden.values.fold(0, (n, l) => n + l.length);
    c.oturumlar = [];
    c.ayarDegisti();
    await gec();
    expect(giden.values.fold(0, (n, l) => n + l.length), once);

    debugDefaultTargetPlatformOverride = null;
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 1));
  });

  group('Yankı seçimleri', () {
    List<Object?> isciler(Map<String, dynamic> s) => [
      for (final x in s['isciler'] as List) x['id'],
    ];

    test('varsayılan: Codex konuşur, Codex yapar', () async {
      final s = LauncherYoneticisi.secenek(await calisma());
      expect((s['konusan'], s['isci']), ('codex', 'codex'));
      expect(isciler(s), ['claude', 'codex', 'agy']);
    });

    test('varsayılan model ilk sırada', () async {
      final c = await calisma();
      c.modeller['claude'] = [
        {'id': 'haiku', 'ad': 'Haiku 5.5'},
        {'id': 'opus', 'ad': 'Opus 5.6', 'varsayilan': true},
      ];
      final claude = (LauncherYoneticisi.secenek(c)['isciler'] as List).first;
      expect([for (final m in claude['modeller']) m['id']], ['opus', 'haiku']);
    });

    test('Gemini konuşurken işi o da yapabilir; Codex\'e dönünce iş Codex\'e '
        'geçer', () async {
      final c = await calisma();
      await LauncherYoneticisi.yankiSec(c, {'konusan': 'gemini'});
      expect(isciler(LauncherYoneticisi.secenek(c)), [
        'claude',
        'codex',
        'agy',
        'gemini',
      ]);
      await LauncherYoneticisi.yankiSec(c, {'isci': 'gemini'});
      expect(YankiSecimi.varsayilan(c.ayarlar).duzen, 'gemini');
      await LauncherYoneticisi.yankiSec(c, {'konusan': 'codex'});
      expect(YankiSecimi.varsayilan(c.ayarlar).duzen, 'codex');
    });

    test('model ve efor: her ajanın son seçimi hatırlanır', () async {
      final c = await calisma();
      Map<String, dynamic> s() => LauncherYoneticisi.secenek(c);
      await LauncherYoneticisi.yankiSec(c, {'isci': 'claude'});
      expect((s()['model'], s()['effort']), (null, null));
      await LauncherYoneticisi.yankiSec(c, {'model': 'opus', 'effort': 'max'});
      expect((s()['model'], s()['effort']), ('opus', 'max'));
      // Codex işi yaparken kendi modeli değişir.
      await LauncherYoneticisi.yankiSec(c, {'isci': 'codex'});
      await LauncherYoneticisi.yankiSec(c, {
        'model': 'codex-1',
        'effort': 'high',
      });
      expect(c.ayarlar.yankiCodexModel, 'codex-1');
      expect((s()['model'], s()['effort']), ('codex-1', 'high'));
      await LauncherYoneticisi.yankiSec(c, {'isci': 'claude'});
      expect((s()['model'], s()['effort']), ('opus', 'max'));
      // Yeni modelin bilmediği efor sıfırlanır.
      await LauncherYoneticisi.yankiSec(c, {'model': 'haiku'});
      expect((s()['model'], s()['effort']), ('haiku', null));
      expect(c.ayarlar.yankiCodexModel, 'codex-1');
    });
  });

  test('konuşulan işin resmi', () {
    String s(String m) => LauncherYoneticisi.konuSimgesi([m]);
    for (final (metin, ad) in [
      ('Fatura listesi açılırken donuyor', 'fatura'),
      ('Testleri çalıştırıyor flutter test', 'tup'),
      ('Yarın saat üçe alarm kur', 'saat'),
      ('Takvime randevu ekle', 'takvim'),
      ('Komut çalıştırıyor', 'kod'),
      ('İnternette araştır', 'web'),
      ('Bitti, hazır', 'tik'),
      ('Merhaba', ''),
      ('Adresi yazar mısın', ''),
    ]) {
      expect(s(metin), ad, reason: metin);
    }
    expect(LauncherYoneticisi.konuSimgesi(['merhaba', 'fatura']), 'fatura');
  });
}

class _Kopru extends KopruIstemci {
  _Kopru() : super(port: 1, token: 't');
  final olay = StreamController<Map<String, dynamic>>.broadcast(sync: true);
  final gelen = <(String, Map<String, dynamic>)>[];

  @override
  Stream<Map<String, dynamic>> get olaylar => olay.stream;

  @override
  Future<Map<String, dynamic>> iste(
    String op, [
    Map<String, dynamic> p = const {},
  ]) async {
    if (const {'gonder', 'durdur', 'onay'}.contains(op)) gelen.add((op, p));
    if (op == 'gecmis') {
      return {
        'oturum': {'id': p['oturum'], 'ajan': 'claude', 'durum': 'bos'},
        'olaylar': [
          {'ev': 'kullanici', 'metin': 'geçmiş ${p['oturum']}'},
        ],
      };
    }
    if (op == 'kimlik_durum') return {'gemini': false, 'anahtarlar': []};
    return {};
  }
}
