import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';

/// Projenin ortak hafızası (.atolye/hafiza.md): Claude, Codex ve Antigravity
/// paylaşır, yeni sohbetin ajanı başta okur. Burada okunur ve elle düzenlenir.
/// [oturum] verilmezse genel hafıza: her projede geçerli tercihler.
class HafizaSayfasi extends StatefulWidget {
  const HafizaSayfasi({super.key, required this.calisma, this.oturum});
  final Calisma calisma;
  final String? oturum;

  @override
  State<HafizaSayfasi> createState() => _HafizaSayfasiState();
}

class _HafizaSayfasiState extends State<HafizaSayfasi> {
  final _metin = TextEditingController();
  String _ilk = '';
  String _taban = ''; // genel hafıza: köprüdeki metin (boşsa şablon gösterilir)
  String? _yol;
  String? _hata;
  bool _yukleniyor = true;
  bool _kaydediliyor = false;

  @override
  void initState() {
    super.initState();
    _metin.addListener(() => setState(() {}));
    _yukle();
  }

  @override
  void dispose() {
    _metin.dispose();
    super.dispose();
  }

  bool get _genel => widget.oturum == null;

  Future<void> _yukle() async {
    try {
      if (_genel) {
        final r = await widget.calisma.istemci.iste('genel_hafiza');
        if (!mounted) return;
        _taban = r['metin'] as String? ?? '';
        _ilk = _taban.trim().isEmpty ? r['bos'] as String? ?? '' : _taban;
        _metin.text = _ilk;
        setState(() {
          _yol = r['yol'] as String?;
          _yukleniyor = false;
        });
        return;
      }
      final r = await widget.calisma.istemci.iste('hafiza_oku', {
        'oturum': widget.oturum,
      });
      if (!mounted) return;
      if (r['destek'] != true) {
        setState(() {
          _hata = tx(
            'Bu sohbetin proje hafızası yok (uzak sunucu ya da Yankı).',
          );
          _yukleniyor = false;
        });
        return;
      }
      _ilk = r['metin'] as String? ?? '';
      _metin.text = _ilk;
      setState(() {
        _yol = r['yol'] as String?;
        _yukleniyor = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _hata = '$e';
          _yukleniyor = false;
        });
      }
    }
  }

  Future<void> _kaydet() async {
    setState(() => _kaydediliyor = true);
    try {
      if (_genel) {
        final gonderilen = _metin.text;
        _taban = await widget.calisma.genelHafizaKaydet(gonderilen, _taban);
        _ilk = _taban;
        // Kaydederken yazmaya devam edildiyse yazılan silinmez.
        if (mounted && _metin.text == gonderilen) _metin.text = _taban;
      } else {
        await widget.calisma.istemci.iste('hafiza_kaydet', {
          'oturum': widget.oturum,
          'metin': _metin.text,
        });
        _ilk = _metin.text;
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(tx('Hafıza kaydedildi.'))));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Kaydedilemedi: {e}', {'e': e}))),
        );
      }
    } finally {
      if (mounted) setState(() => _kaydediliyor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final degisti = !_yukleniyor && _hata == null && _metin.text != _ilk;
    return PopScope(
      canPop: !degisti,
      onPopInvokedWithResult: (cikti, _) async {
        if (cikti) return;
        final at = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tx('Değişiklikler kaydedilmedi')),
            content: Text(tx('Kaydetmeden çıkılsın mı?')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tx('Vazgeç')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(tx('Kaydetmeden çık')),
              ),
            ],
          ),
        );
        if (at == true && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tx(_genel ? 'Genel hafıza' : 'Proje hafızası')),
          actions: [
            if (degisti)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilledButton(
                  onPressed: _kaydediliyor ? null : _kaydet,
                  child: Text(tx('Kaydet')),
                ),
              ),
          ],
        ),
        body: _yukleniyor
            ? const Center(child: CircularProgressIndicator())
            : _hata != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_hata!, textAlign: TextAlign.center),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text(
                      _genel
                          ? tx(
                              'Her projede geçerli tercihlerin. Her satıra bir '
                              'madde yaz, ör. "- Kısa ve Türkçe yaz". Bütün '
                              'sohbetlerin ajanı okur, süren sohbetlere sonraki '
                              'mesajınla gider. Öteki makinelerine bağlandıkça '
                              'kendiliğinden taşınır.',
                            )
                          : tx(
                              'Claude, Codex ve Antigravity bu projede aynı hafızayı '
                              'paylaşır: yeni sohbetin ajanı bunu başta okur. Ajanlar '
                              'kararları ve öğrendiklerini ekler, son çalışmaları '
                              'Atölye kendisi yazar. İstediğin satırı düzeltip '
                              'silebilirsin.',
                            ),
                      style: t.textTheme.bodySmall?.copyWith(
                        color: t.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (_yol != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: SelectableText(
                        _yol!,
                        style: t.textTheme.labelSmall?.copyWith(
                          fontFamily: 'monospace',
                          color: t.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: TextField(
                        controller: _metin,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 13,
                          height: 1.4,
                        ),
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
