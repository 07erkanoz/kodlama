import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../ekran/giris_penceresi.dart';
import '../model/calisma.dart';
import '../model/inceleyen.dart';
import 'ortak.dart';

/// "Kime incelettirelim?": seçilen ajanı döndürür, vazgeçilirse null. Girişi
/// olmayan ajana dokununca giriş yapılır, olursa o seçilir. [hata] verilirse
/// [hataAjan]ın neden inceleyemediği söylenir. [ayarAc]: model, düşünme gücü
/// ve otomatik inceleme paneli.
Future<String?> inceleyenSor(
  BuildContext context, {
  required Calisma calisma,
  required String yazan,
  required String secili,
  String? sunucu,
  String? hataAjan,
  String? hata,
  VoidCallback? ayarAc,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Theme.of(context).colorScheme.surface,
  shape: RoundedRectangleBorder(
    borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
    side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
  ),
  builder: (_) => _Secici(
    calisma: calisma,
    yazan: yazan,
    secili: secili,
    sunucu: sunucu,
    hataAjan: hataAjan,
    hata: hata,
    ayarAc: ayarAc,
  ),
);

class _Secici extends StatefulWidget {
  const _Secici({
    required this.calisma,
    required this.yazan,
    required this.secili,
    this.sunucu,
    this.hataAjan,
    this.hata,
    this.ayarAc,
  });
  final Calisma calisma;
  final String yazan, secili;
  final String? sunucu, hataAjan, hata;
  final VoidCallback? ayarAc;

  @override
  State<_Secici> createState() => _SeciciState();
}

class _SeciciState extends State<_Secici> {
  bool _yukleniyor = false;

  Calisma get c => widget.calisma;

  @override
  void initState() {
    super.initState();
    if (widget.sunucu != null) _sunucuyaBak();
  }

  Future<void> _sunucuyaBak() async {
    setState(() => _yukleniyor = true);
    await c.sunucuAjanlariGetir(widget.sunucu!, yenile: true);
    if (mounted) setState(() => _yukleniyor = false);
  }

  /// Sunucuda ne olduğu daha bilinmiyor (bakılıyor ya da ulaşılamadı).
  bool _belirsiz(String ajan) =>
      widget.sunucu != null &&
      ajan != widget.yazan &&
      c.ajanlarBurada(widget.sunucu).isEmpty;

  Future<void> _sec(String ajan, InceleyenHali hal) async {
    if (hal != InceleyenHali.hazir) {
      await girisPenceresi(context, c, ajan, sunucu: widget.sunucu);
      if (!mounted) return;
      if (widget.sunucu != null) {
        await _sunucuyaBak();
      } else {
        await c.yenile();
      }
      if (!mounted) return;
      final yeni = inceleyenHali(
        c.ajanlarBurada(widget.sunucu),
        ajan,
        yazan: widget.yazan,
      );
      if (yeni != InceleyenHali.hazir) return;
    }
    if (mounted) Navigator.pop(context, ajan);
  }

  String _aciklama(String ajan, InceleyenHali hal) =>
      ajan == widget.hataAjan && hal == InceleyenHali.hazir
      ? tx('Az önce inceleyemedi')
      : ajan == widget.yazan
      ? tx('Bu sohbetin ajanı · ayrı, temiz bir oturumda')
      : _belirsiz(ajan)
      ? (_yukleniyor ? tx('Bakılıyor…') : tx('Durumu öğrenilemedi'))
      : switch (hal) {
          InceleyenHali.hazir => tx('Hazır'),
          InceleyenHali.girisYok => tx('Giriş yapılmamış'),
          InceleyenHali.girisYenile => tx('Yeniden giriş gerekiyor'),
          InceleyenHali.anahtarYok => tx('API anahtarı gerekli'),
          InceleyenHali.kuruluDegil => tx('Kurulu değil'),
        };

  Widget _satir(String ajan, InceleyenHali hal) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    // Önceki bakıştan bilinenler de değişmiş olabilir.
    final bekle = _yukleniyor && ajan != widget.yazan;
    return Opacity(
      opacity: hal == InceleyenHali.hazir && !bekle ? 1 : .45,
      child: InkWell(
        onTap: hal == InceleyenHali.kuruluDegil || bekle
            ? null
            : () => _sec(ajan, hal),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: r.outlineVariant)),
          ),
          child: Row(
            children: [
              AjanRozeti(ajan: ajan, boyut: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ajanKisaAdi(ajan),
                      style: t.textTheme.bodyLarge?.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      _aciklama(ajan, hal),
                      style: t.textTheme.bodySmall?.copyWith(
                        color: r.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              if (ajan == widget.secili && ajan != widget.hataAjan)
                Icon(Icons.check_rounded, color: r.primary),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final hataAjan = widget.hataAjan;
    final alt = t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .86,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(top: 15, bottom: 16),
              width: 32,
              height: 4,
              decoration: BoxDecoration(
                color: r.outline,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hataAjan == null
                      ? tx('Kime incelettirelim?')
                      : tx('{ajan} inceleyemedi', {
                          'ajan': ajanKisaAdi(hataAjan),
                        }),
                  style: t.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (widget.hata case final h? when h.trim().isNotEmpty)
                  Text(
                    h.trim(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: alt?.copyWith(color: r.error),
                  ),
                Text(
                  tx('Dokununca inceleme başlar, seçimin hatırlanır'),
                  style: alt,
                ),
              ],
            ),
          ),
          if (_yukleniyor)
            const LinearProgressIndicator(minHeight: 1)
          else
            Divider(height: 1, color: r.outlineVariant),
          Flexible(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                4,
                20,
                14 + MediaQuery.paddingOf(context).bottom,
              ),
              child: ListenableBuilder(
                listenable: c,
                builder: (context, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (ajan, hal) in inceleyenler(
                      c.ajanlarBurada(widget.sunucu),
                      yazan: widget.yazan,
                      gemini: widget.sunucu == null && c.yetenek('gemini_ajan'),
                    ))
                      _satir(ajan, hal),
                    if (widget.ayarAc case final ac?)
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () {
                          Navigator.pop(context);
                          ac();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Row(
                            children: [
                              Icon(
                                Icons.tune_rounded,
                                size: 18,
                                color: r.primary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  tx(
                                    'Model, düşünme gücü ve otomatik inceleme',
                                  ),
                                  style: t.textTheme.bodyMedium?.copyWith(
                                    color: r.primary,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: r.primary,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
