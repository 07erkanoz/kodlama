import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'indirme_iptali.dart';
import '../dil/dil.dart';

/// Köprünün sunduğu APK'yı uygulamanın önbelleğine alır; yükleyiciye buradan
/// verilir (FileProvider "derleme/" yolu). Önce geçici dosyaya iner, boyutu
/// tutarsa yerine konur: yarım kalan indirme yükleyiciye bozuk dosya olarak
/// gitmez. Aynı adla ([ad] teslim kimliğini içerir) ve beklenen [boyut]ta
/// inmiş dosya varsa yeniden inmez. Bir günden eski indirilenler silinir.
Future<String> apkIndir(
  Uri adres,
  String ad, {
  void Function(double? oran)? ilerleme,
  int? boyut,
  IndirmeIptali? iptal,
}) async {
  final klasor = Directory('${(await getTemporaryDirectory()).path}/derleme');
  await klasor.create(recursive: true);
  final simdi = DateTime.now();
  await for (final f in klasor.list()) {
    try {
      if (f is File && simdi.difference(await f.lastModified()).inHours > 24) {
        await f.delete();
      }
    } catch (_) {}
  }
  final temiz = ad.replaceAll(RegExp(r'[^\w.\-]'), '_');
  final hedef = File('${klasor.path}/$temiz');
  final gecici = File(
    '${klasor.path}/.${simdi.microsecondsSinceEpoch}-$temiz.part',
  );
  if (boyut != null &&
      boyut > 0 &&
      await hedef.exists() &&
      await hedef.length() == boyut) {
    ilerleme?.call(1);
    return hedef.path;
  }
  final h = HttpClient()..idleTimeout = const Duration(seconds: 60);
  iptal?.kapat = () => h.close(force: true);
  try {
    if (iptal?.iptal ?? false) throw IndirmeIptal();
    final yanit = await (await h.getUrl(adres)).close();
    if (yanit.statusCode != 200) {
      throw HttpException(
        tx('APK alınamadı ({kod})', {'kod': yanit.statusCode}),
      );
    }
    final toplam = yanit.contentLength;
    final yazici = gecici.openWrite();
    var gelen = 0;
    try {
      await for (final parca in yanit.timeout(const Duration(seconds: 60))) {
        if (iptal?.iptal ?? false) throw IndirmeIptal();
        yazici.add(parca);
        gelen += parca.length;
        ilerleme?.call(toplam > 0 ? gelen / toplam : null);
      }
    } finally {
      await yazici.close();
    }
    if (iptal?.iptal ?? false) throw IndirmeIptal();
    if (toplam > 0 && gelen != toplam) {
      throw HttpException(
        tx(
          'indirme yarım kaldı ({gelen} / {toplam} MB); '
          'bağlantı koptu, yeniden dene',
          {'gelen': gelen ~/ 1048576, 'toplam': toplam ~/ 1048576},
        ),
      );
    }
    await gecici.rename(hedef.path);
    return hedef.path;
  } catch (_) {
    try {
      await gecici.delete();
    } catch (_) {}
    if (iptal?.iptal ?? false) throw IndirmeIptal();
    rethrow;
  } finally {
    iptal?.kapat = null;
    h.close();
  }
}
