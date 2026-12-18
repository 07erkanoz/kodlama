import 'package:atolye/arayuz/plan_karti.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/model/calisma.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:atolye/servis/ayarlar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() => Dil.ayarla('tr'));

  test('plan numaralı maddelerden adımlara bölünür', () {
    const plan = '''Amaç: giriş ekranı.

1. **Model**: `lib/giris.dart` içine durum ekle
   - alanlar: ad, parola
2) Ekranı çiz
   ayrıntı satırı
3. Testleri yaz

Riskler: yok.''';
    final a = planAdimlari(plan);
    expect(a.length, 3);
    expect(a[0], startsWith('**Model**'));
    expect(a[0], contains('alanlar'));
    expect(a[1], contains('ayrıntı satırı'));
    expect(a[2], 'Testleri yaz');
  });

  test('numara yoksa ara başlıklar, o da yoksa tek adım', () {
    const basliklar = '# Plan\n\n## Veri\nşema\n\n## Arayüz\nekran\n';
    expect(planAdimlari(basliklar), ['Veri\nşema', 'Arayüz\nekran']);
    expect(planAdimlari('Tek paragraf plan.'), ['Tek paragraf plan.']);
    expect(planAdimlari('   '), isEmpty);
  });

  Future<Sohbet> kur({String mod = 'plan'}) async {
    SharedPreferences.setMockInitialValues({});
    final c = Calisma(await Ayarlar.yukle());
    final s = Sohbet(c.istemci, {
      'id': 'o1',
      'ajan': 'claude',
      'baslik': 'deneme',
      'cwd': '/home/u/proje',
      'mod': mod,
    });
    s.isle({'ev': 'kullanici', 'metin': 'Giriş ekranını planla'});
    s.isle({'ev': 'parca', 'anahtar': 'a', 'metin': 'Plan hazır.'});
    s.isle({'ev': 'bitti'});
    s.isle({
      'ev': 'inceleme',
      'durum': 'basladi',
      'ajan': 'codex',
      'plan': true,
      'sayi': 1,
      'ust': 1,
    });
    s.isle({
      'ev': 'plan',
      'id': 'p1',
      'kaynak': 'arac',
      'metin': '1. Model\n2. Ekran\n3. Test',
    });
    return s;
  }

  test('plan olayı karta, plan incelemesi etiketli', () async {
    final s = await kur();
    final p = s.ogeler.whereType<PlanOge>().single;
    expect(p.planKaynagi, 'arac');
    expect(s.ogeler.whereType<IncelemeOge>().single.plan, isTrue);
    // aynı kimlik ikinci kez gelirse eklenmez (geçmiş yeniden yüklenince)
    s.isle({'ev': 'plan', 'id': 'p1', 'metin': 'x'});
    expect(s.ogeler.whereType<PlanOge>().length, 1);
  });

  for (final dil in ['tr', 'en']) {
    testWidgets('plan kartı çizilir ($dil)', (t) async {
      final s = await kur();
      Dil.ayarla(dil);
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PlanKarti(
                oge: s.ogeler.whereType<PlanOge>().single,
                sohbet: s,
                sonPlan: true,
                kuyrukVar: true,
              ),
            ),
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text(dil == 'tr' ? 'Uygula' : 'Apply'), findsOneWidget);
      expect(
        find.text(dil == 'tr' ? 'Kuyruğa böl' : 'Split into queue'),
        findsOneWidget,
      );
      expect(find.textContaining('Ekran'), findsWidgets);
    });
  }

  testWidgets('plan kipinde değilse Uygula kapalı', (t) async {
    final s = await kur(mod: 'otomatik');
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanKarti(
            oge: s.ogeler.whereType<PlanOge>().single,
            sohbet: s,
            sonPlan: true,
            kuyrukVar: false,
          ),
        ),
      ),
    );
    final d = t.widget<FilledButton>(find.byType(FilledButton));
    expect(d.onPressed, isNull);
    expect(find.text('Kuyruğa böl'), findsNothing);
  });
}
