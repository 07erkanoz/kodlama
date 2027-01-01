import 'dart:async';

import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';

/// Bu cihazın adı (kurulum ekranları). Cihazın kendi adıyla dolu gelir, yazdıkça
/// kaydedilir; dokunmayan için yapılacak bir şey yoktur.
class CihazAdiAlani extends StatefulWidget {
  const CihazAdiAlani({super.key, required this.calisma});
  final Calisma calisma;

  @override
  State<CihazAdiAlani> createState() => _CihazAdiAlaniState();
}

class _CihazAdiAlaniState extends State<CihazAdiAlani> {
  final _ad = TextEditingController();
  Timer? _bekleyen;
  bool _dokunuldu = false;
  String? _hata;

  Calisma get c => widget.calisma;

  @override
  void initState() {
    super.initState();
    _doldur();
    c.addListener(_doldur);
  }

  @override
  void dispose() {
    c.removeListener(_doldur);
    // Yazar yazmaz ilerlendiyse son hâli de kaydedilsin.
    if (_bekleyen?.isActive ?? false) {
      _bekleyen!.cancel();
      c.makineyeAdVer('yerel', _ad.text).ignore();
    }
    _ad.dispose();
    super.dispose();
  }

  void _doldur() {
    if (_dokunuldu) return;
    final ad = c.ayarlar.cihazAdi ?? c.kopruMakineAdi ?? '';
    if (ad != _ad.text) _ad.text = ad;
  }

  void _yazildi(String _) {
    _dokunuldu = true;
    _bekleyen?.cancel();
    _bekleyen = Timer(const Duration(milliseconds: 600), _kaydet);
  }

  Future<void> _kaydet() async {
    String? hata;
    try {
      await c.makineyeAdVer('yerel', _ad.text);
    } catch (e) {
      hata = '$e';
    }
    if (mounted) setState(() => _hata = hata);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _ad,
    maxLength: 40,
    onChanged: _yazildi,
    decoration: InputDecoration(
      counterText: '',
      errorText: _hata,
      errorMaxLines: 3,
      helperMaxLines: 3,
      helperText: tx('Öteki cihazlarında bu adla görünür.'),
    ),
  );
}

/// [id] makinesine ('yerel': bu cihaz) ad sorar ve verir.
Future<void> makineAdiSor(
  BuildContext context,
  Calisma c,
  String id,
  String? simdiki,
) async {
  final alan = TextEditingController(text: simdiki);
  final ad = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tx('Makinenin adı')),
      content: TextField(
        controller: alan,
        autofocus: true,
        maxLength: 40,
        decoration: InputDecoration(
          counterText: '',
          hintText: tx('ör. Ofis bilgisayarı'),
          helperMaxLines: 3,
          helperText: tx('Boş bırakırsan kendi adına döner.'),
        ),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Vazgeç')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, alan.text),
          child: Text(tx('Kaydet')),
        ),
      ],
    ),
  );
  if (ad == null || ad.trim() == (simdiki ?? '') || !context.mounted) return;
  final mesaj = ScaffoldMessenger.of(context);
  try {
    await c.makineyeAdVer(id, ad);
  } catch (e) {
    mesaj.showSnackBar(SnackBar(content: Text('$e')));
  }
}
