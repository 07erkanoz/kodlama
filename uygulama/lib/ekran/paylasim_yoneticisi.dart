import 'dart:async';

import 'package:flutter/material.dart';

import '../arayuz/ortak.dart';
import '../model/calisma.dart';
import '../servis/kopru_istemci.dart';
import '../servis/paylasim.dart';
import '../dil/dil.dart';
import 'dosyalar.dart';

/// Paylaş menüsünden Atölye'ye gelen metin ya da dosyalar için hedef sorar:
/// açık oturum, son oturumlardan biri ya da yeni oturum. Seçilen yerin yazma
/// kutusuna alınır (dosyalar ek olur); gönderme yine kullanıcıdadır.
class PaylasimYoneticisi {
  PaylasimYoneticisi(this.c, this.gezgin) {
    unawaited(_basla());
  }

  final Calisma c;
  final GlobalKey<NavigatorState> gezgin;

  Future<void> _basla() async {
    final ilk = await Paylasim.dinle(_geldi);
    if (ilk != null) await _geldi(ilk);
  }

  Future<void> _geldi(Paylasim p) async {
    // Arayüz ve köprü bağlantısı hazır olsun.
    for (var i = 0; i < 40; i++) {
      if (gezgin.currentState != null && c.baglanti == BaglantiDurumu.bagli) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    final g = gezgin.currentState;
    if (g == null) return;
    g.popUntil((r) => r.isFirst);
    final baglam = g.overlay?.context;
    if (baglam == null || !baglam.mounted) return;
    final hedef = await showModalBottomSheet<String>(
      context: baglam,
      showDragHandle: true,
      isScrollControlled: true,
      // Öteki bilgisayarlar birazdan bağlanabilir.
      builder: (context) => ListenableBuilder(
        listenable: c,
        builder: (_, _) => _HedefSecici(c: c, p: p),
      ),
    );
    if (hedef == null) return;
    if (hedef.startsWith('klasor:')) {
      if (baglam.mounted) {
        await dosyalariAc(baglam, c, makine: hedef.substring(7), gelen: p);
      }
      return;
    }
    if (hedef.startsWith('makine:')) {
      return _bilgisayara(g, hedef.substring(7), p);
    }
    if (p.dosyalar.isNotEmpty) p = await p.klasorsuz();
    if (hedef == '') {
      c.baslangica();
    } else if (c.secili?.id != hedef) {
      await c.oturumuAc(hedef);
    }
    c.paylasim.value = p;
  }
}

/// Bilgisayarın İndirilenler klasörüne; gidişi bildirimde ve Dosyalar'da
/// görünür.
extension on PaylasimYoneticisi {
  Future<void> _bilgisayara(NavigatorState g, String makine, Paylasim p) async {
    final m = ScaffoldMessenger.maybeOf(g.context);
    final ad = c.makineAdi(makine);
    try {
      final r = await c.makineIste(makine, 'dosyalar_yerler');
      await c.aktarimlar.paylasilaniGonder(
        makine,
        ad,
        r['indirilenler'] as String,
        p,
      );
      m?.showSnackBar(
        SnackBar(
          persist: false,
          duration: const Duration(seconds: 6),
          content: Text(
            tx('{m} bilgisayarının İndirilenler klasörüne gidiyor.', {'m': ad}),
          ),
          action: SnackBarAction(
            label: tx('Göster'),
            onPressed: () => dosyalariAc(g.context, c, makine: makine),
          ),
        ),
      );
    } catch (e) {
      m?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }
}

class _HedefSecici extends StatelessWidget {
  const _HedefSecici({required this.c, required this.p});
  final Calisma c;
  final Paylasim p;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final secili = c.secili?.id;
    final oturumlar = [
      ...c.oturumlar.where((o) => o['id'] == secili),
      ...c.oturumlar.where((o) => o['id'] != secili).take(5),
    ];
    final ozet = [
      if (p.metin.trim().isNotEmpty) '"${kisalt(p.metin.trim(), 80)}"',
      if (p.dosyalar.isNotEmpty)
        p.dosyalar.length == 1
            ? p.dosyalar.single.ad
            : tx('{n} dosya', {'n': p.dosyalar.length}),
    ].join(' · ');
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .7,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(tx('Atölye\'ye gönder'), style: t.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              ozet,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            if (p.dosyalar.isNotEmpty)
              for (final (id, ad) in c.yetenekliMakineler('dosyalar'))
                if (id != 'yerel')
                  ListTile(
                    leading: const Icon(Icons.computer),
                    title: Text(tx('{m} bilgisayarına gönder', {'m': ad})),
                    subtitle: Text(tx('İndirilenler klasörüne')),
                    trailing: IconButton(
                      tooltip: tx('Başka klasör seç'),
                      onPressed: () => Navigator.pop(context, 'klasor:$id'),
                      icon: const Icon(Icons.folder_open),
                    ),
                    onTap: () => Navigator.pop(context, 'makine:$id'),
                  ),
            ListTile(
              leading: const Icon(Icons.add_circle_outline),
              title: Text(tx('Yeni oturum')),
              subtitle: Text(tx('Proje ve ajanı seçip başlat')),
              onTap: () => Navigator.pop(context, ''),
            ),
            if (oturumlar.isNotEmpty) const Divider(),
            for (final o in oturumlar)
              ListTile(
                leading: Icon(
                  o['id'] == secili
                      ? Icons.chat_bubble
                      : Icons.chat_bubble_outline,
                ),
                title: Text(
                  (o['baslik'] as String?) ?? tx('Oturum'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    ajanAdi(o['ajan'] as String? ?? ''),
                    (o['goreli'] as String?) ?? '',
                    if (o['id'] == secili) tx('açık'),
                  ].where((x) => x.isNotEmpty).join(' · '),
                ),
                onTap: () => Navigator.pop(context, o['id'] as String),
              ),
          ],
        ),
      ),
    );
  }
}

String kisalt(String s, int n) =>
    s.length <= n ? s : '${s.substring(0, n).trimRight()}…';
