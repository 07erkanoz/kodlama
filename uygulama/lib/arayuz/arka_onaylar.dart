import 'package:flutter/material.dart';

import '../model/calisma.dart';
import '../dil/dil.dart';

/// Etkin olmayan makinelerden (Ofis PC, sunucu…) gelen bekleyen onaylar: sohbet
/// alanının üstünde kart olarak. Düğmeler kararı doğrudan o makinenin köprüsüne
/// gönderir; "Aç" o makineye geçip sohbeti açar.
class ArkaOnaylar extends StatelessWidget {
  const ArkaOnaylar({super.key, required this.calisma});
  final Calisma calisma;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: calisma,
      builder: (context, _) {
        final bekleyen = [
          for (final m in calisma.arkaMakineler.values)
            for (final e in m.onaylar.entries)
              if (e.value.isNotEmpty) (m, e.key, e.value.first, e.value.length),
        ];
        if (bekleyen.isEmpty) return const SizedBox.shrink();
        final t = Theme.of(context);
        const turuncu = Color(0xFFF59E0B);
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Column(
            children: [
              for (final (m, oturum, onay, sayi) in bekleyen.take(3))
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 8),
                  decoration: BoxDecoration(
                    color: turuncu.withValues(alpha: .12),
                    border: Border.all(color: turuncu.withValues(alpha: .5)),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.notifications_active_outlined,
                            size: 18,
                            color: turuncu,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${m.ad} · ${m.baslik(oturum)}'
                              '${sayi > 1 ? ' (+${sayi - 1})' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t.textTheme.labelLarge,
                            ),
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(26, 4, 4, 6),
                        child: Text(
                          '${onay['arac'] ?? ''}: ${onay['ozet'] ?? ''}'.trim(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.textTheme.bodySmall,
                        ),
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final (karar, ad) in [
                            ('izin', tx('İzin ver')),
                            ('hep', tx('Hep')),
                            ('red', tx('Reddet')),
                          ])
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => _karar(
                                context,
                                oturum,
                                onay['rid'] as String,
                                karar,
                              ),
                              child: Text(ad),
                            ),
                          TextButton(
                            onPressed: () {
                              final ozet = m.oturumlar
                                  .where((o) => o['id'] == oturum)
                                  .firstOrNull;
                              if (ozet != null) calisma.makinedeAc(m.id, ozet);
                            },
                            child: Text(tx('Aç')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _karar(
    BuildContext context,
    String oturum,
    String rid,
    String karar,
  ) async {
    try {
      await calisma.onayVer(oturum, rid, karar);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Onay iletilemedi: {e}', {'e': e}))),
        );
      }
    }
  }
}
