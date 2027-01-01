import 'package:flutter/material.dart';

import '../model/calisma.dart';
import '../model/kota.dart';
import '../dil/dil.dart';
import 'kullanim.dart';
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
    final renk = kotaRengi(r, en);
    return IconButton(
      tooltip: sinir == null
          ? tx('Kullanım sınırları')
          : '${ajanAdi(sinir.ajan)} · ${sinir.pencere['ad']} · ${tx('%{n}', {'n': en})}',
      onPressed: () => kullanimAc(context, calisma),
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
}
