import 'package:atolye_baglanti/atolye_baglanti.dart';
import 'package:flutter/material.dart';

final atolye = Atolye(
  tanitim: const AtolyeTanitim(
    ad: 'Örnek',
    kimlik: 'com.ornek.atolye',
    aciklama: 'Yazdığın soruyu ajana sorar',
    ajanlar: ['claude'],
  ),
);

void main() => runApp(const MaterialApp(home: Ornek()));

class Ornek extends StatefulWidget {
  const Ornek({super.key});
  @override
  State<Ornek> createState() => _OrnekState();
}

class _OrnekState extends State<Ornek> {
  String _yanit = '';

  Future<void> _sor(String soru) async {
    try {
      if (!await atolye.bagli) await atolye.baglan();
      final y = await atolye.sor(
        soru,
        parca: (m) => setState(() => _yanit = m),
        onay: (o) async =>
            await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: Text(o.arac),
                content: Text(o.ozet),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('Reddet'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('İzin ver'),
                  ),
                ],
              ),
            ) ??
            false,
      );
      setState(() => _yanit = y.metin);
    } on AtolyeHatasi catch (e) {
      setState(() => _yanit = '${e.mesaj} (${e.kod})');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Atölye örneği')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          onSubmitted: _sor,
          decoration: const InputDecoration(labelText: 'Sorun'),
        ),
        const SizedBox(height: 16),
        SelectableText(_yanit),
      ],
    ),
  );
}
