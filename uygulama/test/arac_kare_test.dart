// Araç kartlarının ve mağazanın görüntüsü (KARE_DIZIN verilmezse atlanır).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/arac_kartlari.dart';
import 'package:atolye/arayuz/tema.dart';
import 'package:atolye/dil/dil.dart';
import 'package:atolye/ekran/araclar_ekrani.dart';
import 'package:atolye/model/arac_magazasi.dart';
import 'package:atolye/model/sohbet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'arac_magazasi_test.dart' show ekli, girisOlayi, kur;

Future<void> _font(String aile, String yol) async {
  final f = File(yol);
  if (!f.existsSync()) return;
  await (FontLoader(
    aile,
  )..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())))).load();
}

void main() {
  final dizin = Platform.environment['KARE_DIZIN'];

  Future<void> fontlar(WidgetTester t) => t.runAsync(() async {
    for (final k in ['Regular', 'Medium', 'Bold']) {
      await _font('Roboto', '/usr/share/fonts/TTF/Roboto-$k.ttf');
    }
    await _font('monospace', '/usr/share/fonts/TTF/JetBrainsMono-Regular.ttf');
    await _font('MaterialIcons', Platform.environment['IKON']!);
  });

  Future<void> cek(
    WidgetTester t,
    String ad,
    Widget w,
    Size boy,
    ThemeData tema,
  ) async {
    final anahtar = GlobalKey();
    t.view
      ..devicePixelRatio = 2
      ..physicalSize = boy * 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RepaintBoundary(
        key: anahtar,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: tema.copyWith(
            textTheme: tema.textTheme.apply(fontFamily: 'Roboto'),
            platform: TargetPlatform.android,
          ),
          home: w,
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await t.pump(const Duration(milliseconds: 150));
    }
    // Ailesi verilmeyen yazılar (düğmeler) testin blok yazı tipiyle çizilir.
    void duzelt(RenderObject o) {
      if (o is RenderParagraph && o.text is TextSpan) {
        final y = o.text as TextSpan;
        if (y.style?.fontFamily == null) {
          o.text = TextSpan(
            text: y.text,
            children: y.children,
            style: (y.style ?? const TextStyle()).copyWith(
              fontFamily: 'Roboto',
            ),
          );
        }
      }
      o.visitChildren(duzelt);
    }

    duzelt(anahtar.currentContext!.findRenderObject()!);
    await t.pump();
    await t.runAsync(() async {
      final r =
          anahtar.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final png = await (await r.toImage(pixelRatio: 1.5))
          .toByteData(format: ui.ImageByteFormat.png);
      File('$dizin/$ad.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
    await t.pumpWidget(const SizedBox());
  }

  tearDown(() => Dil.ayarla('tr'));

  testWidgets('sohbet kartları', (t) async {
    if (dizin == null) return;
    await fontlar(t);
    final c = await kur();
    final s = Sohbet(c.istemci, {
      'id': 'o',
      'ajan': 'claude',
      'baslik': '',
      'cwd': '/p',
    });
    Map<String, dynamic> iz(
      String id,
      String ad,
      String durum, [
      Map ek = const {},
    ]) => {
      'ev': 'izleme',
      'id': id,
      'ad': ad,
      'komut': 'gh run watch 812 --exit-status',
      'basladi': DateTime.now().millisecondsSinceEpoch / 1000 - 250,
      'durum': durum,
      ...ek,
    };
    final yarin = DateTime.now()
        .add(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);
    s
      ..isle(iz('1', 'APK derlemesi', 'suruyor'))
      ..isle(iz('2', 'APK derlemesi', 'bitti', {'kod': 0, 'sure': 420}))
      ..isle(iz('3', 'Testler', 'bitti', {'kod': 1, 'sure': 125, 'cikti': 'x'}))
      ..isle({
        'ev': 'zamanlama',
        'id': '4',
        'durum': 'acik',
        'is': {
          'ad': 'Site nöbeti',
          'saat': '09:00',
          'aralik': 60,
          'kontrol': 'curl -fsS https://site.com',
        },
      })
      ..isle({
        'ev': 'zamanlama',
        'id': '5',
        'durum': 'acik',
        'is': {'ad': 'Fiyat listesi', 'saat': '09:00', 'tarih': yarin},
      })
      ..isle({
        'ev': 'onizleme',
        'id': '6',
        'baslik': 'Sipariş ekranı denendi',
        'yollar': ['/a.png'],
        'tur': 'tarayici',
        'adim': 6,
        'sorun': 0,
      })
      ..isle({
        'ev': 'tablo',
        'id': '7',
        'baslik': 'En çok sipariş verenler',
        'sorgu': 'select',
        'kolonlar': ['ad', 'şehir', 'sipariş', 'son'],
        'satirlar': [
          ['Ayşe K.', 'İzmir', 14, '28 Ara'],
          ['Deniz T.', 'Ankara', 11, '30 Ara'],
          ['Mert A.', 'Bursa', 9, '27 Ara'],
          ['Elif S.', 'İstanbul', 8, '31 Ara'],
          ['Can Y.', 'Adana', 6, '24 Ara'],
        ],
      });
    final resim = MemoryImage(File('$dizin/site.png').readAsBytesSync());
    Widget kart(Oge o) => switch (o) {
      IzlemeOge() => IzlemeKarti(oge: o, durdur: () async {}),
      ZamanlamaOge() => ZamanlamaKarti(
        oge: o,
        duzenle: () async {},
        kaldir: () async {},
      ),
      OnizlemeOge() => TarayiciKarti(oge: o, resim: (_) => resim, ac: (_) {}),
      TabloOge() => TabloKarti(oge: o),
      _ => const SizedBox(),
    };
    Widget sayfa(List<Oge> l) => Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(children: [for (final o in l) kart(o)]),
      ),
    );
    await cek(
      t,
      'k1',
      sayfa(s.ogeler.sublist(0, 5)),
      const Size(386, 760),
      Tema.koyu(),
    );
    await cek(
      t,
      'k2',
      sayfa(s.ogeler.sublist(3, 5)),
      const Size(386, 760),
      Tema.acik(),
    );
    await cek(
      t,
      'k3',
      sayfa(s.ogeler.sublist(5, 6)),
      const Size(386, 760),
      Tema.koyu(),
    );
    await cek(
      t,
      'k4',
      sayfa(s.ogeler.sublist(6)),
      const Size(386, 760),
      Tema.acik(),
    );
    Dil.ayarla('en');
    await cek(
      t,
      'k5',
      sayfa(s.ogeler.sublist(0, 5)),
      const Size(330, 760),
      Tema.acik(),
    );
  });

  testWidgets('mağaza', (t) async {
    if (dizin == null) return;
    await fontlar(t);
    Future<Widget> sayfa(
      List<Map<String, dynamic>> araclar, {
      bool giris = false,
    }) async {
      final c = await kur();
      c.kopru.araclar = araclar;
      if (giris) c.kopru.isler = [girisOlayi('sentry', 'x', 5)..['toplam'] = 1];
      return AraclarEkrani(
        calisma: c,
        magaza: AracMagazasi(c, tarayici: (_) async {}),
      );
    }

    await cek(t, 'm1', await sayfa([]), const Size(386, 880), Tema.koyu());
    await cek(
      t,
      'm2',
      await sayfa([ekli('context7')], giris: true),
      const Size(386, 880),
      Tema.acik(),
    );
    await cek(
      t,
      'm3',
      await sayfa([ekli('context7'), ekli('sentry')]),
      const Size(766, 880),
      Tema.koyu(),
    );
    Dil.ayarla('en');
    await cek(
      t,
      'm4',
      await sayfa([ekli('context7')], giris: true),
      const Size(330, 880),
      Tema.koyu(),
    );
  });
}
