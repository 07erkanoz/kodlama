import 'dart:async';

import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';
import '../servis/kopru_istemci.dart';

/// Bağlantı koptuysa her ekranda altta: neden ve "Yeniden dene". Kısa kopmalarda
/// (ağ değişti, köprü güncellendi) görünmez.
class BaglantiSeridi extends StatefulWidget {
  const BaglantiSeridi({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<BaglantiSeridi> createState() => _BaglantiSeridiState();
}

class _BaglantiSeridiState extends State<BaglantiSeridi> {
  Calisma get c => widget.calisma;
  Timer? _bekle;
  bool _goster = false;
  bool _deneniyor = false;

  @override
  void initState() {
    super.initState();
    c.addListener(_bak);
    _bak();
  }

  @override
  void dispose() {
    c.removeListener(_bak);
    _bekle?.cancel();
    super.dispose();
  }

  void _bak() {
    final kopuk = c.basladi && c.baglanti != BaglantiDurumu.bagli;
    if (!kopuk) {
      _bekle?.cancel();
      _bekle = null;
      if (_goster && mounted) setState(() => _goster = false);
    } else if (!_goster) {
      _bekle ??= Timer(const Duration(seconds: 6), () {
        _bekle = null;
        if (mounted) setState(() => _goster = true);
      });
    } else if (mounted) {
      setState(() {}); // neden değişmiş olabilir
    }
  }

  Future<void> _dene() async {
    setState(() => _deneniyor = true);
    try {
      await c.yenidenBaglan();
    } finally {
      if (mounted) setState(() => _deneniyor = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_goster) return const SizedBox.shrink();
    final r = Theme.of(context).colorScheme;
    return Material(
      color: r.errorContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(
            children: [
              Icon(Icons.cloud_off, size: 18, color: r.onErrorContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  c.profilHatasi ??
                      (c.baglanti == BaglantiDurumu.yetkisiz
                          ? tx(
                              '{m} bu cihazı tanımadı: Ayarlar\'dan yeniden bağlan.',
                              {'m': c.kopruEtiketi},
                            )
                          : c.istemci.yabanci
                          ? tx(
                              '{m} adresinde Atölye köprüsü değil başka bir program yanıt veriyor. Anahtar gönderilmedi, yeniden deneniyor.',
                              {'m': c.kopruEtiketi},
                            )
                          : tx(
                              '{m} ile bağlantı yok. Kendiliğinden yeniden deneniyor.',
                              {'m': c.kopruEtiketi},
                            )),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: r.onErrorContainer),
                ),
              ),
              TextButton(
                onPressed: _deneniyor ? null : _dene,
                child: Text(tx('Yeniden dene')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
