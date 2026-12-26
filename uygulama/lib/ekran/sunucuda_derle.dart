import 'dart:async';

import 'package:flutter/material.dart';

import '../arayuz/ortak.dart';
import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/indirme.dart';
import '../servis/termux.dart';
import '../model/yol.dart';

/// Uzak oturumda "Sunucuda derle": proje sunucuda derlenir (Flutter ya da
/// Gradle; komut değiştirilebilir), günlük canlı akar, APK köprüye çekilir ve
/// Android'de kurulum ekranı açılır.
class SunucudaDerle extends StatefulWidget {
  const SunucudaDerle({
    super.key,
    required this.calisma,
    required this.sunucu,
    required this.klasor,
  });
  final Calisma calisma;
  final String sunucu;
  final String klasor;

  @override
  State<SunucudaDerle> createState() => _SunucudaDerleState();
}

class _SunucudaDerleState extends State<SunucudaDerle> {
  Calisma get c => widget.calisma;
  StreamSubscription? _abone;
  final _gunluk = <String>[];
  String? _durum; // basladi, bitti, hata
  String? _hata;
  String? _apk;
  double? _ilerleme;
  bool _kuruluyor = false;

  @override
  void initState() {
    super.initState();
    _abone = c.istemci.olaylar.listen((e) {
      if (e['ev'] != 'uzak_derleme' ||
          e['sunucu'] != widget.sunucu ||
          e['klasor'] != widget.klasor ||
          !mounted) {
        return;
      }
      setState(() {
        switch (e['tur']) {
          case 'basladi':
            _durum = 'basladi';
            _gunluk
              ..clear()
              ..add('\$ ${e['komut']}');
          case 'satir':
            _gunluk.addAll(
              ((e['satirlar'] as List?) ?? const []).cast<String>(),
            );
            if (_gunluk.length > 400) {
              _gunluk.removeRange(0, _gunluk.length - 400);
            }
          case 'bitti':
            _durum = 'bitti';
            _apk = e['apk'] as String?;
          case 'hata':
            _durum = 'hata';
            _hata = e['hata'] as String?;
        }
      });
      if (e['tur'] == 'bitti' && e['apk'] is String) _kur(e['apk'] as String);
    });
  }

  @override
  void dispose() {
    _abone?.cancel();
    super.dispose();
  }

  Future<void> _baslat() async {
    final komut = await _komutSor();
    if (komut == null) return;
    setState(() {
      _durum = 'basladi';
      _hata = null;
      _apk = null;
      _gunluk.clear();
    });
    try {
      await c.istemci.iste('uzak_derle', {
        'sunucu': widget.sunucu,
        'klasor': widget.klasor,
        if (komut.isNotEmpty) 'komut': komut,
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _durum = 'hata';
          _hata = '$e';
        });
      }
    }
  }

  Future<String?> _komutSor() {
    final kutu = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('{s} sunucusunda derle', {'s': widget.sunucu})),
        content: TextField(
          controller: kutu,
          decoration: InputDecoration(
            labelText: tx('Derleme komutu (boşsa otomatik)'),
            helperText: 'Flutter: flutter build apk --release · Gradle: ./gradlew assembleRelease',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Vazgeç')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, kutu.text.trim()),
            child: Text(tx('Derle')),
          ),
        ],
      ),
    );
  }

  Future<void> _kur(String apk) async {
    final m = ScaffoldMessenger.of(context);
    if (!Termux.destekleniyor) {
      m.showSnackBar(
        SnackBar(content: Text(tx('APK hazır: {apk}', {'apk': apk}))),
      );
      return;
    }
    if (!await Termux.kurulumIzniVar()) {
      m.showSnackBar(
        SnackBar(
          content: Text(
            tx('Önce Atölye\'ye "bilinmeyen uygulamaları yükle" izni ver.'),
          ),
        ),
      );
      await Termux.kurulumIzniAc();
      return;
    }
    setState(() => _kuruluyor = true);
    try {
      final inen = Indirmeler.al(c.dosyaAnahtari(apk), apk.yolAdi);
      void dinle() {
        if (mounted) setState(() => _ilerleme = inen.oran);
      }

      inen.addListener(dinle);
      final String yerel;
      try {
        yerel = await Indirmeler.indir(inen, c.dosyaAdresi(apk));
      } finally {
        inen.removeListener(dinle);
      }
      await Termux.apkKur(yerel);
    } catch (e) {
      m.showSnackBar(
        SnackBar(content: Text(tx('İndirilemedi: {e}', {'e': e}))),
      );
    } finally {
      if (mounted) {
        setState(() {
          _kuruluyor = false;
          _ilerleme = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final suruyor = _durum == 'basladi';
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.dns_outlined, size: 16, color: r.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  tx('Sunucuda derleme'),
                  style: t.textTheme.titleSmall,
                ),
              ),
              if (suruyor || _kuruluyor)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: _ilerleme,
                  ),
                )
              else
                TextButton.icon(
                  onPressed: _baslat,
                  icon: const Icon(Icons.build_outlined, size: 16),
                  label: Text(
                    _durum == null ? tx('Sunucuda derle') : tx('Yeniden derle'),
                  ),
                ),
            ],
          ),
          if (_durum == 'hata')
            Text(
              _hata ?? tx('Derleme başarısız'),
              style: TextStyle(color: r.error),
            )
          else if (_durum == 'bitti')
            Text(
              _kuruluyor
                  ? tx('APK indiriliyor…')
                  : tx('Derlendi: {ad}', {'ad': _apk?.yolAdi ?? ''}),
              style: t.textTheme.bodySmall,
            ),
          if (_gunluk.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.all(8),
              constraints: const BoxConstraints(maxHeight: 180),
              decoration: BoxDecoration(
                color: const Color(0xFF0F1117),
                borderRadius: BorderRadius.circular(8),
              ),
              child: SingleChildScrollView(
                reverse: true,
                child: Text(
                  _gunluk.join('\n'),
                  style: monospace.copyWith(
                    fontSize: 11,
                    color: const Color(0xFFE5E7EB),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
