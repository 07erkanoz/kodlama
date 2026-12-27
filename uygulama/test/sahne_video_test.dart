// Sahnelerin hareketli görüntüsü (emülatör gerekmez). VIDEO_DIZIN verilmezse atlanır.
//   VIDEO_DIZIN=/bir/klasor SAHNE=sehir flutter test test/sahne_video_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:atolye/arayuz/sahne/agac_sahnesi.dart';
import 'package:atolye/arayuz/sahne/foto_sahne.dart';
import 'package:atolye/arayuz/sahne/sahne.dart';
import 'package:atolye/model/is_durumu.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const kareHizi = 20;

/// Saniyesine göre işler: tek ajan → iki proje → orkestra → bitiş.
IsTablosu an(double t) {
  int adim(double bas, double hiz) => ((t - bas) * hiz).floor().clamp(0, 99);
  (int, int) plan(double bas, double sure) =>
      ((5 * (t - bas) / sure).floor().clamp(0, 5), 5);
  const eylemler = ['oku', 'ara', 'yaz', 'komut', 'yaz', 'web', 'yaz'];
  const neler = [
    'ayarlar.dart okuyor',
    'Arıyor: giriş',
    'giris.dart düzenliyor',
    'flutter test',
    'tema.dart düzenliyor',
    'Webde: renkler',
    'giris.dart düzenliyor',
  ];
  AjanIsi is_(
    String k,
    String ajan,
    double bas, {
    String proje = 'web-sitesi',
    String? ana,
    IsHali hal = IsHali.calisiyor,
    double sure = 16,
    int kay = 0,
  }) {
    final a = adim(bas, .9);
    return AjanIsi(
      kimlik: k,
      ajan: ajan,
      baslik: k,
      proje: proje,
      ana: ana,
      hal: hal,
      eylem: eylemler[(a + kay) % 7],
      ne: neler[(a + kay) % 7],
      dosya: const ['ayarlar.dart', 'giris.dart', 'tema.dart'][a % 3],
      adim: a + 1,
      plan: hal == IsHali.bitti ? (5, 5) : plan(bas, sure),
    );
  }

  if (t < 5) return IsTablosu([is_('Giriş ekranı', 'codex', 0)]);
  if (t < 9) {
    return IsTablosu([
      is_('Giriş ekranı', 'codex', 0),
      is_('Kira listesi', 'claude', 5, proje: 'kira', kay: 2),
    ]);
  }
  final bitis = t > 19;
  return IsTablosu([
    is_('Yeni sürüm', 'claude', 9),
    is_(
      'Giriş ekranı',
      'codex',
      0,
      ana: 'Yeni sürüm',
      sure: 18,
      hal: t > 17.5 ? IsHali.bitti : IsHali.calisiyor,
    ),
    is_(
      'Kira listesi',
      'claude',
      5,
      ana: 'Yeni sürüm',
      proje: 'kira',
      kay: 2,
      hal: bitis ? IsHali.bitti : IsHali.calisiyor,
    ),
    is_(
      'Testler',
      'agy',
      9.5,
      ana: 'Yeni sürüm',
      kay: 3,
      sure: 11,
      hal: bitis ? IsHali.bitti : IsHali.calisiyor,
    ),
    if (t > 11)
      is_(
        'Belgeler',
        'gemini',
        11,
        ana: 'Yeni sürüm',
        proje: 'kira',
        kay: 1,
        hal: t < 13 || bitis && t < 20.5 ? IsHali.dusunuyor : IsHali.calisiyor,
      ),
    if (t > 12.5)
      is_(
        'Yayın',
        'opencode',
        12.5,
        ana: 'Yeni sürüm',
        kay: 4,
        hal: t > 14 && t < 18.5
            ? IsHali.bekliyor
            : t > 21 && t < 26
            ? IsHali.hata
            : t > 31
            ? IsHali.bitti
            : IsHali.calisiyor,
      ),
  ]);
}

void main() {
  final dizin = Platform.environment['VIDEO_DIZIN'];
  final sure = double.parse(Platform.environment['SURE'] ?? '22');
  for (final tur in SahneTuru.values) {
    if (Platform.environment['SAHNE'] case final s? when s != tur.name) {
      continue;
    }
    testWidgets('${tur.name} videosu', (t) async {
      if (dizin == null) return;
      await t.runAsync(() async {
        final f = File('/usr/share/fonts/noto/NotoSans-Regular.ttf');
        await (FontLoader(
              'Noto',
            )..addFont(Future.value(ByteData.sublistView(f.readAsBytesSync()))))
            .load();
        sahneYazisi = 'Noto';
        const b = Size(1200, 800);
        final o = await tur.kur();
        final p = await Process.start('ffmpeg', [
          ...'-y -loglevel error -f rawvideo -pix_fmt rgba -s 1200x800 -r $kareHizi -i - '
                  '-c:v libx264 -preset fast -crf 19 -pix_fmt yuv420p'
              .split(' '),
          '$dizin/${tur.name}.mp4',
        ]);
        final sayac = Stopwatch();
        for (var i = 0; i < sure * kareHizi; i++) {
          if (i % 4 == 0) {
            o.ver(an(i / kareHizi));
            // Bir gün, bir videoda.
            AgacOyunu.sabitSaat = 7 + 14.6 * i / (sure * kareHizi);
          }
          final kayit = ui.PictureRecorder();
          final c = Canvas(kayit)..clipRect(Offset.zero & b);
          sayac.start();
          o
            ..ilerle(1 / kareHizi, b)
            ..ciz(c, b);
          if (o is FotoOyunu) {
            for (final y in o.yerler(b)) {
              etiketCiz(c, b, y.is_, y.etiket);
            }
          }
          sayac.stop();
          final r = kayit.endRecording();
          final g = await r.toImage(1200, 800);
          p.stdin.add((await g.toByteData())!.buffer.asUint8List());
          await p.stdin.flush();
          g.dispose();
          r.dispose();
        }
        await p.stdin.close();
        expect(await p.exitCode, 0);
        debugPrint(
          '${tur.name}: kare başına işlemci ${(sayac.elapsedMicroseconds / 1000 / (sure * kareHizi)).toStringAsFixed(2)} ms',
        );
        o.dispose();
      });
    }, timeout: const Timeout(Duration(minutes: 8)));
  }
}
