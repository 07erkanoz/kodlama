import 'package:flutter/material.dart';

import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/pano.dart';

enum PanoKarari { kaydet, baslat, siradanCikar, sil }

/// Kartı açar: metni, projesi, ajanı ve önceliği; altta başlat ve sil.
/// Dönen [alanlar] yalnız değişenlerdir.
Future<({PanoKarari is_, Map<String, dynamic> alanlar})?> panoKartiDuzenle(
  BuildContext context, {
  required Calisma calisma,
  required PanoIsi is_,
  required List<PanoHedefi> hedefler,
}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 620),
  builder: (_) => _Duzenle(calisma: calisma, is_: is_, hedefler: hedefler),
);

class _Duzenle extends StatefulWidget {
  const _Duzenle({
    required this.calisma,
    required this.is_,
    required this.hedefler,
  });
  final Calisma calisma;
  final PanoIsi is_;
  final List<PanoHedefi> hedefler;

  @override
  State<_Duzenle> createState() => _DuzenleState();
}

class _DuzenleState extends State<_Duzenle> {
  PanoIsi get x => widget.is_;
  Map<String, dynamic> get g => x.kart!;
  late final _baslik = TextEditingController(
    text: g['baslik'] as String? ?? '',
  );
  late final _metin = TextEditingController(text: x.metin);
  late String _ajan = g['ajan'] as String? ?? 'claude';
  late bool _oncelik = x.oncelikli;

  /// Kartın kendi yeri; listedekiyle aynıysa o.
  late final PanoHedefi _asil = PanoHedefi(
    makine: x.makine,
    ad: x.proje,
    cwd: g['cwd'] as String?,
    sunucu: g['sunucu'] as String?,
    uzakKlasor: g['uzak_klasor'] as String?,
  );
  late String _hedef = _asil.anahtar;

  /// Kart makinesinde kalır: öteki makinenin projeleri listelenmez.
  late final List<PanoHedefi> _hedefler = [
    if (!widget.hedefler.any((h) => h.anahtar == _asil.anahtar)) _asil,
    for (final h in widget.hedefler)
      if (h.makine == x.makine) h,
  ];

  @override
  void dispose() {
    _baslik.dispose();
    _metin.dispose();
    super.dispose();
  }

  void _bitir(PanoKarari k) {
    if (_metin.text.trim().isEmpty && k != PanoKarari.sil) return;
    final h = _hedefler.firstWhere((h) => h.anahtar == _hedef);
    Navigator.pop(context, (
      is_: k,
      alanlar: <String, dynamic>{
        if (_metin.text.trim() != x.metin.trim()) 'metin': _metin.text.trim(),
        if (_baslik.text.trim() != (g['baslik'] as String? ?? ''))
          'baslik': _baslik.text.trim(),
        if (_ajan != g['ajan']) 'ajan': _ajan,
        if (_oncelik != x.oncelikli) 'oncelik': _oncelik,
        if (_hedef != _asil.anahtar) ...h.alanlar,
      },
    ));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), r = t.colorScheme;
    final sonuc = (g['sonuc'] as String? ?? '').trim();
    final bitti = x.hal == PanoHali.bitti;
    final ajanlar = {
      _ajan,
      ...widget.calisma.makineAjanlari(x.makine),
    }.toList();
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (bitti && sonuc.isNotEmpty) ...[
              SelectableText(
                sonuc,
                style: t.textTheme.bodyMedium?.copyWith(
                  color: x.hata ? r.error : null,
                ),
              ),
              const SizedBox(height: 16),
            ],
            TextField(
              controller: _baslik,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: tx('Kısa başlık (isteğe bağlı)'),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _metin,
              minLines: 3,
              maxLines: 10,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: tx('Yapılacak iş')),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _hedef,
              isExpanded: true,
              decoration: InputDecoration(labelText: tx('Proje')),
              items: [
                for (final h in _hedefler)
                  DropdownMenuItem(
                    value: h.anahtar,
                    child: Text(
                      h.sunucu == null ? h.ad : '${h.ad} · ${h.sunucu}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _hedef = v ?? _hedef),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _ajan,
              isExpanded: true,
              decoration: InputDecoration(labelText: tx('Ajan')),
              items: [
                for (final a in ajanlar)
                  DropdownMenuItem(
                    value: a,
                    child: Row(
                      children: [
                        AjanRozeti(ajan: a, boyut: 22),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            ajanKisaAdi(a),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _ajan = v ?? _ajan),
            ),
            if (!bitti)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _oncelik,
                onChanged: (v) => setState(() => _oncelik = v),
                title: Text(tx('Öncelikli')),
                subtitle: Text(tx('Sırada öne geçer.')),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                IconButton(
                  tooltip: tx('Sil'),
                  color: r.error,
                  onPressed: () => _bitir(PanoKarari.sil),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (x.bekliyor)
                        TextButton(
                          onPressed: () => _bitir(PanoKarari.siradanCikar),
                          child: Text(tx('Sıradan çıkar')),
                        ),
                      if (!bitti)
                        OutlinedButton(
                          onPressed: _metin.text.trim().isEmpty
                              ? null
                              : () => _bitir(PanoKarari.kaydet),
                          child: Text(tx('Kaydet')),
                        ),
                      FilledButton.icon(
                        onPressed: _metin.text.trim().isEmpty
                            ? null
                            : () => _bitir(PanoKarari.baslat),
                        icon: const Icon(Icons.play_arrow_rounded, size: 20),
                        label: Text(bitti ? tx('Yeniden yap') : tx('Başlat')),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
