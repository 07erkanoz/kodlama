// Masaüstünde tek köprü: systemd servisi varsa ikinci köprü açılmaz, yanında
// açılmış olan kapatılır, servis yeni sürümle yeniden başlatılır.
// Yalnız sahte HOME ve sahte systemctl ile çalışır (KOPRU_SANDBOX verilmezse atlanır).
import 'dart:io';

import 'package:atolye/servis/masaustu_kopru_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final kum = Platform.environment['KOPRU_SANDBOX'];
  testWidgets('servis varken uygulama onu kullanır', (t) async {
    if (kum == null) return;
    // testWidgets sahte HttpClient kurar (her istek 400): gerçek ağ gerekli.
    HttpOverrides.global = null;
    await t.runAsync(() async {
      Future<String?> saglik(int p) async {
        try {
          final c = HttpClient();
          final r = await (await c.get('127.0.0.1', p, '/saglik')).close();
          final g = await r.transform(const SystemEncoding().decoder).join();
          c.close(force: true);
          return g;
        } catch (_) {
          return null;
        }
      }

      await MasaustuKopru.baslat(port: 8816);
      expect(MasaustuKopru.sonPort, 8815);
      expect(await saglik(8815), contains('0.28.0'));
      expect(await saglik(8816), isNull); // ikinci köprü kapatıldı
    });
  }, timeout: const Timeout(Duration(minutes: 2)));
}
