import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';

/// Gemini API anahtarını sorar ve bağlı köprüye kaydeder. Kaydedildiyse
/// true: Gemini ajan listesinde ve model listesinde hemen kullanılabilir.
Future<bool> geminiAnahtariGir(BuildContext context, Calisma c) async {
  final alan = TextEditingController();
  final v = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tx('Gemini API anahtarı')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tx(
              'aistudio.google.com/apikey adresinden alırsın. Bu cihazın '
              'köprüsünde saklanır; telefona ya da Google dışında bir yere gitmez.',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: alan,
            autofocus: true,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(labelText: tx('Anahtar')),
            onSubmitted: (v) => Navigator.pop(context, v.trim()),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Vazgeç')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, alan.text.trim()),
          child: Text(tx('Kaydet')),
        ),
      ],
    ),
  );
  // Kapanma animasyonu alanı bir kare daha kullanır.
  Future<void>.delayed(const Duration(seconds: 1), alan.dispose);
  if (v == null || v.isEmpty) return false;
  try {
    await c.istemci.iste('kimlik_ayarla', {
      'anahtar': 'GEMINI_API_KEY',
      'deger': v,
    });
    await Future.wait([c.modelleriYukle('gemini', tazele: true), c.yenile()]);
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Kaydedilemedi: {e}', {'e': e}))),
      );
    }
    return false;
  }
}
