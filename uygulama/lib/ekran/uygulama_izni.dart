import 'dart:async';

import 'package:flutter/material.dart';

import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/bildirim.dart';
import '../servis/kopru_istemci.dart';

/// Ekranda hangi sayfa olursa olsun görünen, kapatılana dek duran uyarı.
void genelUyari(BuildContext context, String metin) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    content: Text(metin),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tx('Tamam')),
      ),
    ],
  ),
);

/// Bilgisayardaki bir uygulama Atölye'nin ajanlarını kullanmak isterse
/// (köprünün "uygulama_izni" olayı) izin penceresini açar. Telefondaki
/// uygulamalar için aynı işi Android'in KopruIzni ekranı yapar.
class UygulamaIzniDinleyici {
  UygulamaIzniDinleyici(this.c, this.gezgin) {
    _a = c.olaylar.listen((e) => _olay(e, null));
    _b = c.arkaOlaylar.listen((e) => _olay(e, e['makine'] as String?));
  }

  final Calisma c;
  final GlobalKey<NavigatorState> gezgin;
  late final StreamSubscription _a, _b;
  static const _bildirim = 91;

  /// Açık pencere: istek kimliği → rota.
  final _acik = <String, Route<bool>>{};

  void dispose() {
    _a.cancel();
    _b.cancel();
  }

  void _olay(Map<String, dynamic> e, String? makine) {
    // Bir sohbete bağlı olmayan uyarılar (yeni cihaz, dolu depolama…).
    final b = gezgin.currentContext;
    if (e['ev'] == 'uyari' && e['oturum'] == null && b != null && b.mounted) {
      if (e['cihaz'] == c.ayarlar.cihazKimligi) return; // eklenen bu cihaz
      genelUyari(b, '${e['metin']}');
      return;
    }
    final rid = e['rid'];
    if (rid is! String) return;
    if (e['ev'] == 'uygulama_izni') unawaited(_sor(rid, e, makine));
    if (e['ev'] == 'uygulama_izni_kapandi') {
      // Başka bir cihazdan yanıtlandı ya da süresi doldu.
      final r = _acik.remove(rid);
      if (r != null && r.isActive) gezgin.currentState?.removeRoute(r);
      unawaited(Bildirim.iptal(_bildirim));
    }
  }

  Future<void> _sor(String rid, Map<String, dynamic> e, String? makine) async {
    final gezici = gezgin.currentState;
    if (gezici == null || _acik.containsKey(rid)) return;
    final KopruIstemci? hedef = makine == null
        ? c.istemci
        : c.arkaMakineler[makine]?.istemci;
    final ad = '${e['ad']}';
    final yer = c.makineAdi(makine ?? c.etkinMakine);
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      unawaited(
        Bildirim.goster(
          kimlik: _bildirim,
          baslik: tx('{ad} Atölye\'ye bağlanmak istiyor', {'ad': ad}),
          metin: tx('İzin vermek için dokun.'),
          onemli: true,
        ),
      );
    }
    final rota = DialogRoute<bool>(
      context: gezici.context,
      barrierDismissible: false,
      builder: (context) => UygulamaIzniPenceresi(istek: e, makine: yer),
    );
    _acik[rid] = rota;
    final izin = await gezici.push(rota);
    // Pencere kendiliğinden kapandıysa (başka yerden yanıtlandı) yanıt yok.
    if (_acik.remove(rid) == null || izin == null) return;
    try {
      await hedef?.iste('uygulama_izni_yanit', {'rid': rid, 'izin': izin});
    } catch (_) {}
  }
}

class UygulamaIzniPenceresi extends StatelessWidget {
  const UygulamaIzniPenceresi({
    super.key,
    required this.istek,
    required this.makine,
  });
  final Map<String, dynamic> istek;
  final String makine;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final ajanlar = [
      for (final a in (istek['ajanlar'] as List?) ?? const ['claude', 'codex'])
        ajanAdi('$a'),
    ].join(', ');
    final soluk = t.textTheme.bodySmall?.copyWith(
      color: t.colorScheme.onSurfaceVariant,
    );
    return AlertDialog(
      icon: const Icon(Icons.apps_outlined),
      title: Text(tx('{ad} Atölye\'ye bağlanmak istiyor', {'ad': istek['ad']})),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (istek['aciklama'] case final String a) ...[
              Text('“$a”'),
              const SizedBox(height: 12),
            ],
            Text(
              tx(
                '{m} üzerindeki ajanlara ({ajanlar}) senin hesabınla soru sorabilecek. '
                'Yalnız kendi sohbetlerini görür; projelerin, sunucuların ve sohbetlerin '
                'ona kapalıdır. İzni Ayarlar › Ajanlar › Bağlı uygulamalar\'dan kaldırırsın.',
                {'m': makine, 'ajanlar': ajanlar},
              ),
            ),
            const SizedBox(height: 12),
            Text('${istek['kimlik']}', style: soluk),
            Text(
              istek['program'] is String
                  ? tx('İsteyen program: {p}', {'p': istek['program']})
                  : tx('İsteyen program belirlenemedi.'),
              style: soluk,
            ),
            const SizedBox(height: 8),
            Text(
              tx('Bu uygulamayı sen açmadıysan reddet.'),
              style: t.textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tx('Reddet')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tx('İzin ver')),
        ),
      ],
    );
  }
}
