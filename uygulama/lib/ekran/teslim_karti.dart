import 'dart:async';

import 'package:flutter/material.dart';

import '../arayuz/ortak.dart';
import '../model/calisma.dart';
import '../model/sohbet.dart';
import '../servis/apk_indir.dart';
import '../servis/dosya_disari.dart';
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
  double? _ilerleme;
  String? _hata;

  TeslimOge get o => widget.oge;
  bool get _kurulabilir => o.apk && o.yol != null && Termux.destekleniyor;

  @override
  void initState() {
    super.initState();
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

  /// Süren indirmeler (köprüdeki yola göre): aynı APK için ikinci bir
  /// indirme başlamaz, sohbetteki ve paneldeki kart aynı indirmeyi izler.
  static final _surenler =
      <String, (Future<String>, ValueNotifier<double?>, IndirmeIptali)>{};

  void _iptal() => _surenler[o.yol]?.$3.iptalEt();

  Future<String> _indir() async {
    final yol = o.yol!;
    final suren = _surenler[yol];
    final (is_, oran, iptal) =
        suren ??
        (() {
          final oran = ValueNotifier<double?>(null);
          final iptal = IndirmeIptali();
          // Dosya adında teslim kimliği: inmiş olan yeniden inmez, aynı adlı
          // başka derlemeyle karışmaz.
          final is_ = apkIndir(
            widget.calisma.istemci.dosyaAdresi(yol),
            '${o.id}-${o.ad}',
            boyut: o.boyut,
            iptal: iptal,
            ilerleme: (x) => oran.value = x,
          );
          return (is_, oran, iptal);
        })();
    _surenler[yol] = (is_, oran, iptal);
    void dinle() {
      if (mounted) setState(() => _ilerleme = oran.value);
    }

    oran.addListener(dinle);
    try {
      return await is_;
    } finally {
      oran.removeListener(dinle);
      if (identical(_surenler[yol]?.$1, is_)) _surenler.remove(yol);
    }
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
      await Termux.apkKur(await _indir());
    } on IndirmeIptal {
      // kullanıcı durdurdu: hata yazılmaz
    } catch (e) {
      if (mounted) setState(() => _hata = tx('İndirilemedi: {e}', {'e': e}));
    } finally {
      if (mounted) {
        setState(() {
          _calisiyor = false;
          _ilerleme = null;
        });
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
        : widget.calisma.istemci.dosyaAdresi(o.yol!);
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
          if (_ilerleme != null || (_calisiyor && o.apk))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(value: _ilerleme),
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
                    onPressed: _calisiyor
                        ? null
                        : () => _dene(() => paylas(adres, o.ad)),
                    icon: const Icon(Icons.share_outlined, size: 16),
                    label: Text(
                      _kurulabilir ? tx('Kaydet / paylaş') : tx('Paylaş'),
                    ),
                  ),
                  if (_kurulabilir && _calisiyor)
                    OutlinedButton.icon(
                      onPressed: _iptal,
                      icon: const Icon(Icons.close, size: 16),
                      label: Text(
                        _ilerleme == null
                            ? tx('İptal')
                            : tx('İptal · %{n}', {
                                'n': (_ilerleme! * 100).round(),
                              }),
                      ),
                    )
                  else if (_kurulabilir)
                    FilledButton.icon(
                      onPressed: _calisiyor ? null : _kur,
                      icon: const Icon(Icons.install_mobile_outlined, size: 16),
                      label: Text(tx('Kur')),
                    )
                  else
                    FilledButton.icon(
                      onPressed: _calisiyor
                          ? null
                          : () => _dene(() => baskaUygulamadaAc(adres, o.ad)),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text(tx('Aç')),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
