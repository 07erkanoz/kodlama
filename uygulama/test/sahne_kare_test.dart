// Çalışma alanı sahnelerinin karelerini PNG'ye döker (görsel ayar için; emülatör gerekmez).
//   KARE_DIZIN=/bir/klasor [SAHNE=sehir] [KARE=mock] flutter test test/sahne_kare_test.dart
// KARE_DIZIN verilmezse yalnız sahnelerin açılıp hatasız çizildiği denenir.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:atolye/arayuz/sahne/agac_sahnesi.dart';
import 'package:atolye/arayuz/sahne/foto_sahne.dart';
import 'package:atolye/arayuz/sahne/sahne.dart';
import 'package:atolye/model/is_durumu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

AjanIsi is_(
  String k,
  String ajan, {
  IsHali hal = IsHali.calisiyor,
  String proje = 'web-sitesi',
  String? ana,
  String eylem = 'yaz',
  int adim = 12,
  (int, int)? plan,
  String ne = 'giris.dart düzenliyor',
}) => AjanIsi(
  kimlik: k,
  ajan: ajan,
  baslik: k,
  proje: proje,
  hal: hal,
  ana: ana,
  eylem: eylem,
  dosya: 'giris.dart',
  adim: adim,
  plan: plan,
  ne: ne,
);

final tablolar = <String, IsTablosu>{
  // Onaylanan örnek görsellerdeki dizilişin aynısı.
  'mock': IsTablosu([
    is_('Yeni sürüm', 'claude', plan: (2, 5)),
    is_('Giriş ekranı', 'agy', ana: 'Yeni sürüm', plan: (5, 5), eylem: 'yaz'),
    is_('Testler', 'codex', ana: 'Yeni sürüm', plan: (4, 5), eylem: 'komut'),
    is_('Ödeme', 'codex', ana: 'Yeni sürüm', hal: IsHali.bitti),
    is_(
      'Belgeler',
      'claude',
      ana: 'Yeni sürüm',
      proje: 'magaza',
      plan: (2, 5),
      eylem: 'oku',
    ),
    is_(
      'Araştırma',
      'gemini',
      ana: 'Yeni sürüm',
      proje: 'magaza',
      eylem: 'web',
      plan: (0, 4),
    ),
    is_(
      'Fiyat listesi',
      'opencode',
      ana: 'Yeni sürüm',
      proje: 'magaza',
      hal: IsHali.bekliyor,
      eylem: 'ara',
    ),
  ]),
  'tek': IsTablosu([is_('Giriş ekranı', 'codex', plan: (2, 5))]),
  'tek_bekliyor': IsTablosu([
    is_('Giriş ekranı', 'claude', hal: IsHali.bekliyor),
  ]),
  'iki_proje': IsTablosu([
    is_('Giriş ekranı', 'claude', plan: (1, 5)),
    is_('Kira listesi', 'codex', proje: 'kira', plan: (3, 5), eylem: 'komut'),
    is_('Belgeler', 'gemini', proje: 'kira', hal: IsHali.dusunuyor),
  ]),
  'bitti': IsTablosu([
    is_('Yeni sürüm', 'claude'),
    is_('Giriş ekranı', 'agy', ana: 'Yeni sürüm', hal: IsHali.bitti),
    is_('Testler', 'codex', ana: 'Yeni sürüm', hal: IsHali.bitti),
  ]),
  'yagmur': IsTablosu([
    is_('Testler', 'codex', plan: (3, 5), eylem: 'komut', ne: 'flutter test'),
    is_('Giriş ekranı', 'claude', plan: (4, 5), adim: 30),
  ]),
  'hata': IsTablosu([is_('Yayın', 'agy', hal: IsHali.hata, plan: (4, 5))]),
  'filiz': IsTablosu([is_('Yeni proje', 'claude', plan: (0, 5), adim: 1)]),
  'bos': IsTablosu.bos,
};

void main() {
  final dizin = Platform.environment['KARE_DIZIN'];
  final yalniz = Platform.environment['SAHNE'];
  final kare = Platform.environment['KARE'];
  final adim = int.tryParse(Platform.environment['ADIM'] ?? '');

  Future<void> cek(SahneOyunu o, Size b, String ad) async {
    final kayit = ui.PictureRecorder();
    final c = Canvas(kayit)..clipRect(Offset.zero & b);
    o.ciz(c, b);
    if (o is FotoOyunu) {
      for (final y in o.yerler(b)) {
        etiketCiz(c, b, y.is_, y.etiket);
      }
    }
    final p = kayit.endRecording();
    final i = await p.toImage(b.width.round(), b.height.round());
    final d = await i.toByteData(format: ui.ImageByteFormat.png);
    if (dizin != null) {
      File('$dizin/$ad.png').writeAsBytesSync(d!.buffer.asUint8List());
    }
    i.dispose();
    p.dispose();
  }

  for (final tur in SahneTuru.values) {
    if (yalniz != null && yalniz != tur.name) continue;
    testWidgets('${tur.name} sahnesi açılır ve çizilir', (t) async {
      await t.runAsync(() async {
        final f = File('/usr/share/fonts/noto/NotoSans-Regular.ttf');
        if (dizin != null && f.existsSync()) {
          await (FontLoader('Noto')..addFont(
                Future.value(ByteData.sublistView(f.readAsBytesSync())),
              ))
              .load();
        }
        if (dizin != null) sahneYazisi = 'Noto';
        AgacOyunu.sabitSaat = double.parse(
          Platform.environment['SAAT'] ?? '18.4',
        );
        final o = await tur.kur();
        for (final MapEntry(:key, :value) in tablolar.entries) {
          if (kare != null && !kare.split(',').contains(key)) continue;
          for (final (ek, b) in const [
            ('', Size(1200, 800)),
            ('_dik', Size(412, 480)),
            ('_kat', Size(884, 800)),
            ('_tablet', Size(800, 1280)),
          ]) {
            o.ver(value);
            for (var i = 0; i < (adim ?? 400); i++) {
              o.ilerle(.05, b);
            }
            await cek(
              o,
              b,
              '${Platform.environment['ON'] ?? ''}${tur.name}_$key$ek',
            );
          }
          expect(
            {for (final y in o.yerler(const Size(412, 820))) y.is_.kimlik}
                .length,
            value.isler.length > 6 && tur == SahneTuru.sehir
                ? lessThanOrEqualTo(6)
                : value.isler.length,
          );
        }
        o.dispose();
      });
    });
  }

  // Gerçek kullanımın hoyratı: işler gelir, biter, yeniden başlar, kaybolur;
  // ekran katlanır, izin kartı açılır.
  for (final tur in SahneTuru.values) {
    if (yalniz != null && yalniz != tur.name) continue;
    testWidgets('${tur.name}: işler gelip gider', (t) async {
      await t.runAsync(() async {
        final o = await tur.kur();
        final r = math.Random(4);
        const ajanlar = [
          'claude',
          'codex',
          'agy',
          'gemini',
          'opencode',
          'yeni',
        ];
        const boylar = [
          Size(1200, 800),
          Size(412, 480),
          Size(884, 800),
          Size(320, 280),
          Size(800, 1280),
          Size(2000, 900),
        ];
        final isler = <String, AjanIsi>{};
        var kareler = 0, enUzun = 0;
        for (var i = 0; i < 700; i++) {
          final b = boylar[(i ~/ 120) % boylar.length];
          if (i % 6 == 0) {
            final k = 'iş ${r.nextInt(14)}';
            final x = isler[k];
            if (x != null && r.nextInt(4) == 0) {
              isler.remove(k);
            } else {
              final adim = (x?.adim ?? 0) + 1 + r.nextInt(9);
              isler[k] = is_(
                k,
                ajanlar[r.nextInt(6)],
                proje: 'proje ${k.hashCode % 5}',
                ana: i ~/ 200 == 1 && k != 'iş 0' ? 'iş 0' : null,
                hal: IsHali.values[r.nextInt(IsHali.values.length)],
                eylem: const [
                  'yaz',
                  'komut',
                  'web',
                  'oku',
                  'ara',
                ][r.nextInt(5)],
                adim: adim,
                plan: r.nextBool() ? (r.nextInt(6), 5) : null,
                ne: r.nextBool() ? 'giris.dart düzenliyor' : 'flutter test',
              );
            }
            if (i > 640) isler.clear();
            o.ver(IsTablosu([...isler.values]));
          }
          o
            ..ustPay = 60
            ..altPay = i % 90 > 60 ? 172 : 0
            ..secili = i % 80 > 50 ? isler.keys.firstOrNull : null;
          final kayit = ui.PictureRecorder();
          final an = Stopwatch()..start();
          o
            ..ilerle(.033, b)
            ..ciz(Canvas(kayit), b);
          enUzun = math.max(enUzun, an.elapsedMicroseconds);
          kareler += an.elapsedMicroseconds;
          final p = kayit.endRecording();
          if (i % 100 == 0) (await p.toImage(60, 40)).dispose();
          p.dispose();
          for (final y in o.yerler(b)) {
            expect(y.alan.isFinite, isTrue);
          }
        }
        debugPrint(
          '${tur.name}: kare ortalaması ${(kareler / 700000).toStringAsFixed(2)} ms, '
          'en uzunu ${(enUzun / 1000).toStringAsFixed(1)} ms',
        );
        o.dispose();
      });
    });
  }
}
