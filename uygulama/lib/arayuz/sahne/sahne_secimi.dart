import 'package:flutter/material.dart';

import '../../dil/dil.dart';
import '../../model/calisma.dart';
import 'sahne.dart';

/// Animasyonun üstündeki seçim: her biri bir simge; seçilinin adı da yazar.
class SahneSecici extends StatelessWidget {
  const SahneSecici({super.key, required this.calisma, this.genis = false});
  final Calisma calisma;

  /// Yer varsa bütün adlar görünür.
  final bool genis;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: calisma,
    builder: (context, _) {
      final secili = SahneTuru.bul(calisma.ayarlar.sahne);
      return DecoratedBox(
        decoration: camKutu(24),
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final x in SahneTuru.values)
                Semantics(
                  button: true,
                  selected: x == secili,
                  label: x.ad,
                  excludeSemantics: true,
                  child: Tooltip(
                    message: x.aciklama,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(21),
                      onTap: () => calisma.sahneDegistir(x.name),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        height: 40,
                        constraints: const BoxConstraints(minWidth: 42),
                        padding: const EdgeInsets.symmetric(horizontal: 11),
                        decoration: BoxDecoration(
                          color: x == secili
                              ? Colors.white.withValues(alpha: .18)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(21),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              x.simge,
                              size: 19,
                              color: x == secili
                                  ? Colors.white
                                  : Colors.white70,
                            ),
                            if (genis || x == secili) ...[
                              const SizedBox(width: 7),
                              Text(
                                x.ad,
                                style: TextStyle(
                                  color: x == secili
                                      ? Colors.white
                                      : Colors.white70,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

/// Sahnenin üstünde duran koyu, yarı saydam kutu.
BoxDecoration camKutu(double yari, {Color? cizgi}) => BoxDecoration(
  color: const Color(0xC2101114),
  borderRadius: BorderRadius.circular(yari),
  border: Border.all(color: cizgi ?? const Color(0x2EFFFFFF)),
);

/// Ayarlar'daki seçim: sahnelerin küçük resimleriyle.
class SahneAyari extends StatelessWidget {
  const SahneAyari({super.key, required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: calisma,
    builder: (context, _) {
      final t = Theme.of(context), r = t.colorScheme;
      final secili = SahneTuru.bul(calisma.ayarlar.sahne);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(tx('Çalışma alanı animasyonu'), style: t.textTheme.bodyLarge),
          const SizedBox(height: 2),
          Text(
            tx(
              'Ajanların çalışırken nasıl görüneceği. Animasyonun üstünden de değiştirebilirsin.',
            ),
            style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, k) {
              final sutun = k.maxWidth >= 760
                  ? SahneTuru.values.length
                  : k.maxWidth >= 480
                  ? 3
                  : 2;
              final en = (k.maxWidth - 10 * (sutun - 1)) / sutun;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final x in SahneTuru.values)
                    SizedBox(
                      width: en,
                      child: Semantics(
                        button: true,
                        selected: x == secili,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => calisma.sahneDegistir(x.name),
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                width: 2,
                                color: x == secili
                                    ? r.primary
                                    : r.outlineVariant,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                AspectRatio(
                                  aspectRatio: 1.5,
                                  child: Image.asset(
                                    x.resim,
                                    fit: BoxFit.cover,
                                    cacheWidth: 480,
                                    excludeFromSemantics: true,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    10,
                                    8,
                                    8,
                                    9,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          x.ad,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: t.textTheme.labelLarge,
                                        ),
                                      ),
                                      if (x == secili)
                                        Icon(
                                          Icons.check_circle_rounded,
                                          size: 18,
                                          color: r.primary,
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      );
    },
  );
}
