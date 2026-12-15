import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../dil/dil.dart';
import 'termux_indir_io.dart' show AccumulatorSink;

/// Tailscale'in resmi paket sunucusundan (pkgs.tailscale.com) Android APK'sını
/// indirir ve yanında yayımlanan SHA-256 özetiyle doğrular. Kurulumu Android'in
/// yükleme ekranı yapar. Not: Play Store'dan kurulmuş sürümün üstüne kurulamaz
/// (imzalar farklı); o durumda güncellemeyi Play Store yapar.
class TailscaleIndirici {
  static const _sonSurum =
      'https://pkgs.tailscale.com/stable/tailscale-android-universal-latest.apk';

  final ilerleme = ValueNotifier<double?>(null);
  final durum = ValueNotifier<String>('');

  Future<String> indir() async {
    final h = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      durum.value = tx('Sürüm bilgisi alınıyor…');
      ilerleme.value = null;
      // "latest" adresi sürümlü dosyaya yönlendirir; özet dosyası yalnız onun yanında var.
      final bas = await h.headUrl(Uri.parse(_sonSurum));
      bas.followRedirects = false;
      bas.headers.set(HttpHeaders.userAgentHeader, 'Atolye');
      final y0 = await bas.close();
      await y0.drain<void>();
      final yer = y0.headers.value(HttpHeaders.locationHeader);
      final adres = yer == null
          ? Uri.parse(_sonSurum)
          : Uri.parse(_sonSurum).resolve(yer);
      final ad = adres.pathSegments.last;

      String? beklenen;
      if (yer != null) {
        final oi = await h.getUrl(Uri.parse('$adres.sha256'));
        oi.headers.set(HttpHeaders.userAgentHeader, 'Atolye');
        final oy = await oi.close();
        final metin = await oy.transform(const SystemEncoding().decoder).join();
        final m = RegExp(r'\b[0-9a-f]{64}\b').firstMatch(metin);
        if (oy.statusCode == 200 && m != null) beklenen = m.group(0);
      }

      final klasor = Directory(
        '${(await getTemporaryDirectory()).path}/tailscale',
      );
      await klasor.create(recursive: true);
      final hedef = File('${klasor.path}/$ad');

      final surum = RegExp(r'(\d+\.\d+\.\d+)').firstMatch(ad)?.group(1);
      durum.value = tx('{v} indiriliyor…', {'v': surum ?? 'Tailscale'});
      final istek = await h.getUrl(adres);
      istek.headers.set(HttpHeaders.userAgentHeader, 'Atolye');
      final yanit = await istek.close();
      if (yanit.statusCode != 200) {
        throw HttpException(tx('indirilemedi ({k})', {'k': yanit.statusCode}));
      }
      final toplam = yanit.contentLength;
      final yazici = hedef.openWrite();
      final ozetci = AccumulatorSink<Digest>();
      final sha = sha256.startChunkedConversion(ozetci);
      var gelen = 0;
      await for (final parca in yanit) {
        yazici.add(parca);
        sha.add(parca);
        gelen += parca.length;
        if (toplam > 0) ilerleme.value = gelen / toplam;
      }
      await yazici.close();
      sha.close();
      if (beklenen != null && ozetci.events.single.toString() != beklenen) {
        await hedef.delete();
        throw StateError(
          tx('indirilen dosya doğrulanamadı (SHA-256 eşleşmedi)'),
        );
      }
      durum.value = beklenen != null
          ? tx('İndirildi ve doğrulandı.')
          : tx('İndirildi.');
      ilerleme.value = 1;
      return hedef.path;
    } finally {
      h.close();
    }
  }
}
