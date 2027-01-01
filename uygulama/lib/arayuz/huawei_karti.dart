import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/termux.dart';

/// Huawei ve Honor'da bir kez yapılan ayar: iki uygulama da "Uygulama
/// başlatma"da otomatik yönetimden çıkarılır, yoksa köprü arka planda kapanır.
class BaslatmaAyari extends StatelessWidget {
  const BaslatmaAyari({super.key, required this.marka});
  final String marka;

  static String adi(String marka) => marka == 'honor' ? 'Honor' : 'Huawei';

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.rocket_launch_outlined),
    title: Text(tx('{marka}: uygulama başlatma', {'marka': adi(marka)})),
    subtitle: Text(adimlar()),
    trailing: FilledButton.tonal(
      onPressed: () => ac(context),
      child: Text(tx('Aç')),
    ),
  );

  static String adimlar() => tx(
    'Atölye ve Termux için otomatik yönetimi kapat, çıkan üç seçeneği de aç. '
    'Yoksa köprü arka planda kapatılır.',
  );

  static Future<void> ac(BuildContext context) async {
    final mesaj = ScaffoldMessenger.of(context);
    if (await Termux.baslatmaAyari() == 'yonetim') return;
    mesaj.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 9),
        content: Text(
          tx(
            'Bu sürüm ekranı doğrudan açtırmıyor: cihazın Ayarlar\'ında '
            '"Uygulama başlatma" diye ara.',
          ),
        ),
      ),
    );
  }
}

/// Köprü başlatıldı ama açılmadı: Termux'u ekranda açan düğme ve Huawei'de
/// kalıcı çözüm.
class KopruUyanmadiKarti extends StatelessWidget {
  const KopruUyanmadiKarti({super.key, required this.calisma});
  final Calisma calisma;

  Future<void> _baslat(BuildContext context) async {
    final mesaj = ScaffoldMessenger.of(context);
    if (await calisma.kopruyuEkrandaBaslat()) return;
    mesaj.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 9),
        content: Text(
          tx(
            'Köprü açılmadı. Komut kopyalandı: Termux\'ta ekrana uzun bas, '
            'Yapıştır\'ı seç, Enter\'a bas.',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final marka = calisma.cihazMarkasi;
    const renk = Color(0xFFF59E0B);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: renk.withValues(alpha: .12),
        border: Border.all(color: renk.withValues(alpha: .5)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tx('Köprü arka planda açılamadı'),
            style: t.textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            marka.isEmpty
                ? tx(
                    'Atölye Termux\'u bir kez ekranda açıp köprüyü başlatır, '
                    'sonra buraya döner.',
                  )
                : tx(
                    '{marka}, Termux\'un arka planda açılmasını engelliyor '
                    'olabilir. Atölye Termux\'u bir kez ekranda açıp köprüyü '
                    'başlatır, sonra buraya döner.',
                    {'marka': BaslatmaAyari.adi(marka)},
                  ),
          ),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: calisma.kopruBaslatiliyor
                ? null
                : () => _baslat(context),
            child: calisma.kopruBaslatiliyor
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(tx('Köprüyü başlat')),
          ),
          if (marka.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              '${tx('Bir daha olmasın diye:')} ${BaslatmaAyari.adimlar()}',
              style: t.textTheme.bodySmall,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => BaslatmaAyari.ac(context),
                child: Text(tx('Uygulama başlatmayı aç')),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
