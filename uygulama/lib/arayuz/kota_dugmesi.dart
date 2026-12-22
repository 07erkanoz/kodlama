import 'package:flutter/material.dart';

import '../ekran/oturum_listesi.dart';
import '../model/calisma.dart';
import '../model/kota.dart';
import '../dil/dil.dart';
import 'ortak.dart';

/// Telefonun üst çubuğunda kullanım: en dolu sınırın yüzdesini gösteren küçük
/// bir halka. Dokununca bütün sınırlar alttan açılan bir panelde görünür; başka
/// bir makinede başka bir hesap varsa onunkiler de.
class KotaDugmesi extends StatelessWidget {
  const KotaDugmesi({super.key, required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    // Sol menüdeki özetle ve kullanım sayfasıyla aynı kural: en dolu sınır.
    final sinir = enDoluSinir(calisma.guncelKotalar);
    final en = sinir == null ? 0 : kotaYuzdesi(sinir.pencere);
    final renk = en >= 90
        ? r.error
        : en >= 70
        ? const Color(0xFFF59E0B)
        : r.primary;
    return IconButton(
      tooltip: sinir == null
          ? tx('Kullanım sınırları')
          : '${ajanAdi(sinir.ajan)} · ${sinir.pencere['ad']} · ${tx('%{n}', {'n': en})}',
      onPressed: () => _ac(context),
      icon: SizedBox.square(
        dimension: 26,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CircularProgressIndicator(
              value: en / 100,
              strokeWidth: 3,
              backgroundColor: r.surfaceContainerHighest,
              color: renk,
            ),
            Text(
              '$en',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: r.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _ac(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ListenableBuilder(
          listenable: calisma,
          builder: (context, _) {
            final t = Theme.of(context);
            final digerleri = [
              for (final m in calisma.arkaMakineler.values)
                if (farkliHesaplar(calisma.kotalar, m.kotalar) case final k
                    when k.isNotEmpty)
                  (ad: m.ad, kotalar: k),
            ];
            return SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (digerleri.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                      child: Text(
                        calisma.makineAdi(calisma.etkinMakine),
                        style: t.textTheme.titleSmall,
                      ),
                    ),
                  KotaPaneli(calisma: calisma),
                  for (final m in digerleri) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                      child: Text(m.ad, style: t.textTheme.titleSmall),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 6, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final ajan in kotaSirasi(m.kotalar))
                            for (final p in m.kotalar[ajan]!.whereType<Map>())
                              KotaSatiri(ajan: ajan, p: p),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
