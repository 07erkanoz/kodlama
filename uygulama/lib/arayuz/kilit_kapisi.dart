import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../servis/kilit.dart';

/// Kilitliyken bütün uygulamanın önünde durur; arkadaki ekranlar yaşamaya
/// devam eder ama görünmez, dokunulmaz ve ekran okuyucuya okunmaz.
class KilitKapisi extends StatefulWidget {
  const KilitKapisi({super.key, required this.kilit, required this.child});
  final Kilit kilit;
  final Widget child;

  @override
  State<KilitKapisi> createState() => _KilitKapisiState();
}

class _KilitKapisiState extends State<KilitKapisi> with WidgetsBindingObserver {
  Kilit get k => widget.kilit;
  bool _onceki = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    k.addListener(_degisti);
    WidgetsBinding.instance.addPostFrameCallback((_) => _degisti());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    k.removeListener(_degisti);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) => k.yasam(s);

  /// Android geri tuşu kilidin arkasındaki sayfaları kapatmasın.
  @override
  Future<bool> didPopRoute() async => k.kilitli;

  void _degisti() {
    if (!mounted) return;
    setState(() {});
    // Kilitlenince bir kez kendiliğinden sorulur; vazgeçilirse düğme kalır.
    if (k.kilitli && !_onceki) k.ac();
    _onceki = k.kilitli;
  }

  @override
  Widget build(BuildContext context) {
    final r = Theme.of(context).colorScheme;
    return Stack(
      children: [
        ExcludeSemantics(
          excluding: k.kilitli,
          child: ExcludeFocus(
            excluding: k.kilitli,
            child: IgnorePointer(ignoring: k.kilitli, child: widget.child),
          ),
        ),
        if (k.kilitli)
          Positioned.fill(
            child: Material(
              color: r.surface,
              child: SafeArea(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_outline, size: 48, color: r.primary),
                      const SizedBox(height: 16),
                      Text(
                        tx('Atölye kilitli'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 20),
                      FilledButton.icon(
                        onPressed: k.ac,
                        icon: Icon(
                          k.ayarlar.kilitParmakIzi
                              ? Icons.fingerprint
                              : Icons.lock_open_outlined,
                        ),
                        label: Text(tx('Kilidi aç')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Bir makineye bağlı telefonda bir kez sorulur: kilit açılsın mı.
Future<void> kilidiOner(BuildContext context, Kilit k) async {
  if (!Kilit.destekleniyor || k.ayarlar.uygulamaKilidi != null) return;
  if (k.ayarlar.kopruProfilleri.isEmpty || !await k.kullanilabilir()) return;
  if (!context.mounted) return;
  final evet = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.lock_outline),
      title: Text(tx('Atölye kilitlensin mi?')),
      content: Text(
        tx(
          'Bu telefon bilgisayarında komut çalıştırabiliyor. Kilidi açık telefonunu alan biri de '
          'yapabilir. Atölye açılırken telefonunun parmak izi, yüzü ya da PIN\'i sorulsun. '
          'Ayrı bir şifre yok.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tx('Şimdi değil')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tx('Kilitle')),
        ),
      ],
    ),
  );
  if (evet == true) {
    await k.ayarla(true);
  } else if (evet == false) {
    k.ayarlar.uygulamaKilidi = false;
  }
}
