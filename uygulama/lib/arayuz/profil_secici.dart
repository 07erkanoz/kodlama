import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';

/// Hangi köprüye bağlı olunduğunu gösterir ve değiştirir: "Bu cihaz" ya da
/// bir köprü profili (başka makinedeki Atölye, SSH tüneliyle). Menü
/// [menuBaglami]'nın Navigator'ında açılır (pencere çubuğu Navigator'ın
/// dışında olduğu için oradan uygulamanın gezgini verilir).
class ProfilSecici extends StatelessWidget {
  const ProfilSecici({
    super.key,
    required this.calisma,
    required this.yonet,
    this.menuBaglami,
  });

  final Calisma calisma;

  /// "Köprü profilleri…": Ayarlar'da profillerin bölümünü açar.
  final VoidCallback yonet;
  final BuildContext? Function()? menuBaglami;

  static IconData simge(Map<String, dynamic>? profil) => profil != null
      ? Icons.dns_outlined
      : defaultTargetPlatform == TargetPlatform.android
      ? Icons.smartphone_outlined
      : Icons.computer_outlined;

  Future<void> _ac(BuildContext context) async {
    final c = calisma;
    final hedef = menuBaglami?.call() ?? context;
    final kutu = context.findRenderObject() as RenderBox?;
    final ust =
        Overlay.maybeOf(hedef)?.context.findRenderObject() as RenderBox?;
    if (kutu == null || ust == null) return;
    final sol = ust.globalToLocal(
      kutu.localToGlobal(Offset(0, kutu.size.height)),
    );
    final secim = await showMenu<String>(
      context: hedef,
      position: RelativeRect.fromLTRB(
        sol.dx,
        sol.dy < 0 ? 0 : sol.dy,
        ust.size.width - sol.dx - kutu.size.width,
        0,
      ),
      items: [
        if (c.yerelVar)
          CheckedPopupMenuItem(
            value: '__yerel',
            checked: c.profil == null,
            child: Text(c.buCihazAdi),
          ),
        for (final p in c.ayarlar.kopruProfilleri)
          CheckedPopupMenuItem(
            value: p['id'] as String,
            checked: c.profil?['id'] == p['id'],
            child: Text(
              p['makine'] != null && p['makine'] != p['ad']
                  ? '${p['ad']}  ·  ${p['makine']}'
                  : p['ad'] as String,
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: '__yonet',
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.add_link, size: 18),
            title: Text(tx('Başka makineye bağlan…')),
          ),
        ),
      ],
    );
    if (secim == null) return;
    if (secim == '__yonet') {
      yonet();
    } else {
      final id = secim == '__yerel' ? null : secim;
      if (id != c.ayarlar.etkinProfil) await c.profilSec(id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    return ListenableBuilder(
      listenable: calisma,
      builder: (context, _) {
        final hata = calisma.profilHatasi;
        return Tooltip(
          message: hata ?? tx('Bağlı köprü: {ad}', {'ad': calisma.profilAdi}),
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => _ac(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    hata != null ? Icons.error_outline : simge(calisma.profil),
                    size: 13,
                    color: hata != null ? r.error : r.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      calisma.profilAdi,
                      overflow: TextOverflow.ellipsis,
                      style: t.textTheme.labelSmall?.copyWith(
                        color: hata != null ? r.error : r.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.arrow_drop_down,
                    size: 16,
                    color: r.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
