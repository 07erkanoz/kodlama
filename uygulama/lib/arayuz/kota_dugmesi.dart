import 'package:flutter/material.dart';

import '../ekran/oturum_listesi.dart';
import '../model/calisma.dart';
import '../dil/dil.dart';
import 'ortak.dart';

/// Telefonun üst çubuğunda kullanım: en dolu sınırın yüzdesini gösteren küçük
/// bir halka. Dokununca bütün sınırlar (Claude, Codex; birden çok makine varsa
/// her makineninki) alttan açılan bir panelde görünür.
class KotaDugmesi extends StatelessWidget {
  const KotaDugmesi({super.key, required this.calisma});
  final Calisma calisma;

  /// Halkada 5 saatlik sınırların en dolusu; haftalık bir sınır %90'ı
  /// geçtiyse o (daha acil). Sıfırlanmış sınırlar 0 sayılır.
  static int _enCok(Map<String, List<dynamic>> kotalar) {
    var kisa = 0, uzun = 0;
    for (final l in kotalar.values) {
      for (final p in l.whereType<Map>()) {
        final k = kotaYuzdesi(p);
        if (kisaKota(p)) {
          if (k > kisa) kisa = k;
        } else if (k > uzun) {
          uzun = k;
        }
      }
    }
    return uzun >= 90 && uzun > kisa ? uzun : kisa;
  }

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    final en = _enCok(calisma.kotalar);
    final renk = en >= 90
        ? r.error
        : en >= 70
        ? const Color(0xFFF59E0B)
        : r.primary;
    return IconButton(
      tooltip: tx('Kullanım sınırları · 5 saatlik %{n}', {'n': en}),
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
                if (m.kotalar.isNotEmpty) m,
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
                          for (final ajan in [
                            for (final a in ['claude', 'codex'])
                              if (m.kotalar.containsKey(a)) a,
                          ])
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
