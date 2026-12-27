import 'dart:io';

import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../dil/dil.dart';
import 'indirme.dart';

/// Dosya köprünün makinesindedir; başka uygulamalar oraya erişemez. Önce
/// uygulamanın önbelleğine iner (inmişse yeniden inmez), sonra sistemin
/// "birlikte aç" ya da paylaş penceresiyle verilir.
Future<File> _indir(
  Uri Function() adres,
  String ad,
  String anahtar,
  int? boyut,
  String? zip,
) async => File(
  await Indirmeler.indir(
    Indirmeler.al(anahtar, ad, boyut: boyut, zip: zip),
    adres,
  ),
);

Future<void> baskaUygulamadaAc(
  Uri Function() adres,
  String ad, {
  required String anahtar,
  int? boyut,
  String? zip,
}) async {
  final f = await _indir(adres, ad, anahtar, boyut, zip);
  if (Platform.isWindows) {
    // open_filex'in Windows karşılığı yok: dosya varsayılan uygulamasıyla açılır
    if (!await launchUrl(Uri.file(f.path))) {
      throw Exception(tx('açacak uygulama bulunamadı'));
    }
    return;
  }
  final r = await OpenFilex.open(f.path);
  if (r.type != ResultType.done) {
    throw Exception(
      r.message.isEmpty ? tx('açacak uygulama bulunamadı') : r.message,
    );
  }
}

Future<void> paylas(
  Uri Function() adres,
  String ad, {
  required String anahtar,
  int? boyut,
  String? zip,
}) async {
  final f = await _indir(adres, ad, anahtar, boyut, zip);
  await SharePlus.instance.share(ShareParams(files: [XFile(f.path)]));
}

/// Sayfanın ürettiği bir dosyayı (diyagram videosu, resmi) geçici klasöre yazar ve paylaş penceresiyle verir.
Future<void> baytlariPaylas(List<int> bayt, String ad) async {
  final klasor = Directory('${(await getTemporaryDirectory()).path}/atolye');
  await klasor.create(recursive: true);
  final f = File(
    '${klasor.path}/${ad.replaceAll(RegExp(r'[^\w.\-ğüşıöçĞÜŞİÖÇ]'), '_')}',
  );
  await f.writeAsBytes(bayt, flush: true);
  if (Platform.isAndroid || Platform.isIOS) {
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path)]));
  } else if (!await launchUrl(Uri.file(f.path))) {
    throw Exception(tx('açacak uygulama bulunamadı'));
  }
}
