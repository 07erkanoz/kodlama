import 'dart:async';

import 'package:flutter/material.dart';

import '../arayuz/ortak.dart';
import '../model/calisma.dart';
import '../model/sohbet.dart';
import '../servis/dosya_disari.dart';
import '../servis/indirme.dart';
import '../servis/indirme_iptali.dart';
import '../servis/termux.dart';
import '../dil/dil.dart';

/// Ajanın gönderdiği dosya: APK ise Android'de "Kur" (sohbet açıkken yeni
/// gelen APK'nın kurulumu kendiliğinden başlar), değilse "Aç" / "Paylaş".
/// Başka makineye gittiyse yalnız nereye gittiği yazar.
class TeslimKarti extends StatefulWidget {
  const TeslimKarti({
    super.key,
    required this.oge,
    required this.calisma,
    required this.ajan,
  });
  final TeslimOge oge;
  final Calisma calisma;
  final String ajan;

  @override
  State<TeslimKarti> createState() => _TeslimKartiState();
}

class _TeslimKartiState extends State<TeslimKarti> {
  bool _calisiyor = false;
  String? _hata;

  /// Kart değil uygulama tutar: sohbeti kaydırınca kart yeniden kurulsa da
  /// indirme sürer, kart ona kaldığı yerden bağlanır.
  late Indirme _inen;

  TeslimOge get o => widget.oge;
  bool get _kurulabilir => o.apk && o.yol != null && Termux.destekleniyor;

  @override
  void initState() {
    super.initState();
    _bagla();
    final yeni =
        o.zaman != null &&
        DateTime.now().millisecondsSinceEpoch / 1000 - o.zaman! < 120;
    // Her teslim için bir kez (kalıcı): uygulama yeniden açılınca ya da
    // sohbete yeniden girilince indirme yeniden başlamaz.
    final ayar = widget.calisma.ayarlar;
    final kurulanlar = ayar.kendiligindenKurulanlar;
    if (_kurulabilir && yeni && !kurulanlar.contains(o.id)) {
      ayar.kendiligindenKurulanlar = {...kurulanlar, o.id};
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          unawaited(_kur());
        }
      });
    }
  }

  void _bagla() {
    _inen = Indirmeler.al(o.anahtar, o.ad, boyut: o.boyut, zip: o.zip)
      ..addListener(_degisti);
  }

  void _degisti() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(TeslimKarti eski) {
    super.didUpdateWidget(eski);
    if (eski.oge.id == o.id) return;
    _inen.removeListener(_degisti);
    _bagla();
  }

  @override
  void dispose() {
    _inen.removeListener(_degisti);
    super.dispose();
  }

  Future<void> _kur() async {
    if (_calisiyor) return;
    if (!await Termux.kurulumIzniVar()) {
      setState(
        () => _hata = tx(
          'Önce Atölye\'ye "bilinmeyen uygulamaları yükle" izni ver, '
          'sonra yeniden Kur\'a bas.',
        ),
      );
      await Termux.kurulumIzniAc();
      return;
    }
    setState(() {
      _calisiyor = true;
      _hata = null;
    });
    try {
      await Termux.apkKur(
        await Indirmeler.indir(
          _inen,
          widget.calisma.dosyaAdresi(o.yol!, boyut: o.boyut),
        ),
      );
    } on IndirmeIptal {
      // kullanıcı durdurdu: hata yazılmaz
    } catch (e) {
      if (mounted) setState(() => _hata = tx('İndirilemedi: {e}', {'e': e}));
    } finally {
      if (mounted) {
        setState(() => _calisiyor = false);
      }
    }
  }

  Future<void> _dene(Future<void> Function() is_) async {
    setState(() {
      _calisiyor = true;
      _hata = null;
    });
    try {
      await is_();
    } on IndirmeIptal {
      // kullanıcı durdurdu: hata yazılmaz
    } catch (e) {
      if (mounted) setState(() => _hata = '$e');
    } finally {
      if (mounted) setState(() => _calisiyor = false);
    }
  }

  String _boyut(int b) => b < 1024
      ? '$b B'
      : b < 1024 * 1024
      ? '${(b / 1024).toStringAsFixed(0)} KB'
      : '${(b / 1024 / 1024).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final adres = o.yol == null
        ? null
        : widget.calisma.dosyaAdresi(o.yol!, boyut: o.boyut);
    final suruyor = _inen.hal == IndirmeHali.suruyor;
    final yarim = _inen.hal == IndirmeHali.yarim;
    final mesgul = _calisiyor || suruyor;
    final yuzde = _inen.oran == null ? null : (_inen.oran! * 100).floor();
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: r.primary.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: r.primary.withValues(alpha: .4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                o.apk
                    ? Icons.android_rounded
                    : Icons.insert_drive_file_outlined,
                size: 20,
                color: r.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      o.ad,
                      style: t.textTheme.titleSmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      o.makine != null
                          ? tx(
                              '{ajan} {makine} makinesine gönderdi · {boyut}',
                              {
                                'ajan': ajanKisaAdi(widget.ajan),
                                'makine': o.makine,
                                'boyut': _boyut(o.boyut),
                              },
                            )
                          : o.cikis == 'dosya'
                          ? tx('APK · telefona indirilip kurulur')
                          : o.cikis == 'derleme'
                          ? tx('Derlendi · {yol} · {boyut}', {
                              'yol': o.goreli ?? o.ad,
                              'boyut': _boyut(o.boyut),
                            })
                          : o.github
                          ? tx('GitHub\'dan iner · {boyut}', {
                              'boyut': _boyut(o.boyut),
                            })
                          : tx('{ajan} sana gönderdi · {boyut}', {
                              'ajan': ajanKisaAdi(widget.ajan),
                              'boyut': _boyut(o.boyut),
                            }),
                      style: t.textTheme.bodySmall?.copyWith(
                        color: r.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (o.aciklama.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(o.aciklama, style: t.textTheme.bodySmall),
            ),
          if (o.makine != null && o.hedef != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SelectableText(
                o.hedef!,
                style: monospace.copyWith(fontSize: 12),
              ),
            ),
          if (suruyor || yarim)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(
                value: _inen.oran ?? (yarim ? 0 : null),
              ),
            ),
          if (_hata != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _hata!,
                style: t.textTheme.bodySmall?.copyWith(color: r.error),
              ),
            ),
          if (adres != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: mesgul
                        ? null
                        : () => _dene(
                            () => paylas(
                              adres,
                              o.ad,
                              anahtar: o.anahtar,
                              boyut: o.boyut,
                              zip: o.zip,
                            ),
                          ),
                    icon: const Icon(Icons.share_outlined, size: 16),
                    label: Text(
                      _kurulabilir ? tx('Kaydet / paylaş') : tx('Paylaş'),
                    ),
                  ),
                  if (suruyor)
                    OutlinedButton.icon(
                      onPressed: _inen.durdur,
                      icon: const Icon(Icons.pause_rounded, size: 16),
                      label: Text(
                        yuzde == null
                            ? tx('Durdur')
                            : tx('Durdur · %{n}', {'n': yuzde}),
                      ),
                    )
                  else
                    FilledButton.icon(
                      onPressed: mesgul
                          ? null
                          : _kurulabilir
                          ? _kur
                          : () => _dene(
                              () => baskaUygulamadaAc(
                                adres,
                                o.ad,
                                anahtar: o.anahtar,
                                boyut: o.boyut,
                                zip: o.zip,
                              ),
                            ),
                      icon: Icon(
                        yarim
                            ? Icons.play_arrow_rounded
                            : _kurulabilir
                            ? Icons.install_mobile_outlined
                            : Icons.open_in_new_rounded,
                        size: 16,
                      ),
                      label: Text(
                        yarim
                            ? (yuzde == null
                                  ? tx('Devam et')
                                  : tx('Devam et · %{n}', {'n': yuzde}))
                            : _kurulabilir
                            ? tx('Kur')
                            : tx('Aç'),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
