import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/sohbet.dart';
import '../model/yol.dart';
import '../servis/dosya_disari.dart';
import 'canli_onizleme.dart' show gomuluTarayiciVar;

/// Önizlemenin cihaz boyutları (mantıksal piksel, dikey).
class TasarimCihazi {
  const TasarimCihazi(this.kod, this.ad, this.en, this.boy, this.ikon);
  final String kod;
  final String ad;
  final double en;
  final double boy;
  final IconData ikon;
  bool get sigdir => en == 0;
}

const tasarimCihazlari = [
  TasarimCihazi('telefon', 'Telefon', 412, 915, Icons.smartphone),
  TasarimCihazi(
    'katlanir_dis',
    'Katlanır dış ekran',
    370,
    905,
    Icons.smartphone,
  ),
  TasarimCihazi(
    'katlanir_ic',
    'Katlanır iç ekran',
    710,
    825,
    Icons.tablet_android,
  ),
  TasarimCihazi('tablet', 'Tablet', 800, 1280, Icons.tablet),
  TasarimCihazi('masaustu', 'Masaüstü', 1440, 900, Icons.desktop_windows),
  TasarimCihazi('sigdir', 'Ekrana sığdır', 0, 0, Icons.fit_screen),
];

/// Sayfaya bırakılan not: hangi dosyada, sayfanın neresinde, hangi öğede.
class _Not {
  _Not(
    this.yol,
    this.x,
    this.y,
    this.gx,
    this.gy,
    this.oge,
    this.ogeMetni,
    this.metin,
    this.cihaz,
  );
  final String yol;
  final String
  cihaz; // notun bırakıldığı görünüm, ör. "Katlanır iç ekran 710×825"

  final double x, y; // sayfa koordinatı (işaret için)
  final int gx, gy; // görünen alanda yüzde
  final String oge;
  final String ogeMetni;
  final String metin;
}

/// Tasarımları (HTML mockup'lar, görseller) aç: önizleme kartından, sohbetteki
/// bir bağlantıdan ya da dosya panelinden. [kardesler]: tek dosya verildiyse
/// aynı klasördeki öteki tasarımlar da gezilsin.
Future<void> tasarimAc(
  BuildContext context,
  Calisma c,
  List<String> yollar, {
  int ilk = 0,
  String? cihaz,
  String baslik = '',
  Sohbet? sohbet,
  bool kardesler = false,
}) async {
  if (!gomuluTarayiciVar) {
    await launchUrl(
      c.istemci.sayfaAdresi(yollar[ilk.clamp(0, yollar.length - 1)]),
      mode: LaunchMode.externalApplication,
    );
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => TasarimOnizleme(
        calisma: c,
        yollar: yollar,
        ilk: ilk,
        cihaz: cihaz,
        baslik: baslik,
        sohbet: sohbet ?? c.secili,
        kardesler: kardesler,
      ),
    ),
  );
}

class TasarimOnizleme extends StatefulWidget {
  const TasarimOnizleme({
    super.key,
    required this.calisma,
    required this.yollar,
    this.ilk = 0,
    this.cihaz,
    this.baslik = '',
    this.sohbet,
    this.kardesler = false,
  });

  final Calisma calisma;
  final List<String> yollar;
  final int ilk;
  final String? cihaz;
  final String baslik;
  final Sohbet? sohbet;
  final bool kardesler;

  @override
  State<TasarimOnizleme> createState() => _TasarimOnizlemeState();
}

class _TasarimOnizlemeState extends State<TasarimOnizleme> {
  late List<String> _yollar = [...widget.yollar];
  late int _no = widget.ilk.clamp(0, widget.yollar.length - 1);
  late TasarimCihazi _cihaz = tasarimCihazlari.firstWhere(
    (c) => c.kod == widget.cihaz,
    orElse: () => tasarimCihazlari.first,
  );
  bool _yatay = false;
  bool _notKipi = false;
  final _notlar = <_Not>[];
  late final WebViewController _w;
  Timer? _izle;
  double? _damga;
  bool _yukleniyor = true;
  String? _hata;
  bool _gonderiliyor = false;

  Calisma get c => widget.calisma;
  String get _yol => _yollar[_no];
  bool get _canli => c.yetenek('tasarim_onizleme');

  static const _betik = r'''
(function(){
  if (window.__atolye) return;
  window.__atolye = {not: false};
  document.addEventListener('click', function(e){
    if (!window.__atolye.not) return;
    e.preventDefault(); e.stopPropagation();
    var el = e.target, yol = [], x = el;
    while (x && x.nodeType === 1 && x !== document.body && yol.length < 4) {
      var p = x.tagName.toLowerCase();
      if (x.id) p += '#' + x.id;
      else if (x.classList && x.classList.length) p += '.' + Array.prototype.slice.call(x.classList, 0, 2).join('.');
      yol.unshift(p); x = x.parentElement;
    }
    var etiketli = el.closest ? el.closest('[aria-label]') : null;  // SVG'de innerText yok (diyagram kutuları)
    var metin = ((el.innerText || el.getAttribute('alt') || el.getAttribute('aria-label') ||
        (etiketli && etiketli !== document.body ? etiketli.getAttribute('aria-label') : '') || el.textContent || '') + '')
      .replace(/\s+/g, ' ').trim().slice(0, 80);
    AtolyeNot.postMessage(JSON.stringify({x: e.pageX, y: e.pageY,
      gx: Math.round(100 * e.clientX / innerWidth), gy: Math.round(100 * e.clientY / innerHeight),
      oge: yol.join(' > '), metin: metin}));
  }, true);
  window.__atolyeIsaret = function(n, x, y){
    var d = document.createElement('div');
    d.className = '__atolye_isaret'; d.textContent = n;
    d.style.cssText = 'position:absolute;left:' + (x - 13) + 'px;top:' + (y - 13) + 'px;width:26px;height:26px;' +
      'border-radius:13px;background:#e5484d;color:#fff;font:bold 13px sans-serif;display:flex;' +
      'align-items:center;justify-content:center;z-index:2147483647;box-shadow:0 1px 5px rgba(0,0,0,.45);' +
      'pointer-events:none;border:2px solid #fff;box-sizing:border-box';
    document.body.appendChild(d);
  };
})();
''';

  @override
  void initState() {
    super.initState();
    _w = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'AtolyeNot',
        onMessageReceived: (m) => _notAl(m.message),
      )
      // Diyagram sayfası video ya da resim üretince parça parça (base64) buraya gönderir; paylaş penceresi açılır.
      ..addJavaScriptChannel(
        'AtolyeDosya',
        onMessageReceived: (m) => _dosyaParcasi(m.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _yukleniyor = true);
          },
          onPageFinished: (_) => _sayfaHazir(),
          onWebResourceError: (e) {
            if (e.isForMainFrame == false || !mounted) return;
            setState(() => _hata = tx('Açılamadı: {e}', {'e': e.description}));
          },
        ),
      );
    _yukle();
    if (_canli) {
      if (widget.kardesler) _kardesleriAl();
      _izle = Timer.periodic(
        const Duration(milliseconds: 1500),
        (_) => _degistiMi(),
      );
    }
  }

  @override
  void dispose() {
    _izle?.cancel();
    super.dispose();
  }

  Future<void> _kardesleriAl() async {
    try {
      final r = await c.istemci.iste('onizleme_bilgi', {'yol': _yol});
      final k = ((r['kardesler'] as List?) ?? const []).cast<String>();
      final simdiki = r['yol'] as String? ?? _yol;
      if (!mounted || k.length < 2) return;
      setState(() {
        _yollar = k;
        _no = math.max(0, k.indexOf(simdiki));
      });
    } catch (_) {}
  }

  void _yukle() {
    _hata = null;
    _damga = null;
    _w.loadRequest(c.istemci.sayfaAdresi(_yol));
  }

  /// Canlı yenileme: dosya ya da yanındakiler (css, resim) değişince sayfa
  /// yeniden yüklenir.
  Future<void> _degistiMi() async {
    if (!mounted || _yukleniyor) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return;
    final yol = _yol;
    try {
      final r = await c.istemci.iste('onizleme_bilgi', {'yol': yol});
      final d = (r['damga'] as num?)?.toDouble();
      if (!mounted || yol != _yol || d == null) return;
      if (_damga != null && d != _damga) {
        _damga = d;
        await _w.reload();
        return;
      }
      _damga = d;
    } catch (_) {}
  }

  Future<void> _sayfaHazir() async {
    if (!mounted) return;
    setState(() => _yukleniyor = false);
    try {
      await _w.runJavaScript(_betik);
      await _w.runJavaScript('window.__atolye.not = $_notKipi;');
      var i = 0;
      for (final n in _notlar) {
        i++;
        if (n.yol == _yol) {
          await _w.runJavaScript('window.__atolyeIsaret($i, ${n.x}, ${n.y});');
        }
      }
    } catch (_) {}
  }

  void _git(int no) {
    if (no < 0 || no >= _yollar.length || no == _no) return;
    setState(() {
      _no = no;
      _yukleniyor = true;
    });
    _yukle();
  }

  Future<void> _notKipiDegistir() async {
    setState(() => _notKipi = !_notKipi);
    try {
      await _w.runJavaScript(
        'window.__atolye && (window.__atolye.not = $_notKipi);',
      );
    } catch (_) {}
    if (_notKipi && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(tx('Not bırakmak istediğin yere dokun.')),
            duration: const Duration(seconds: 2),
          ),
        );
    }
  }

  final Map<String, List<String?>> _parcalar = {};

  Future<void> _dosyaParcasi(String ham) async {
    Map<String, dynamic> m;
    try {
      m = jsonDecode(ham) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final id = m['id'] as String? ?? '';
    final toplam = (m['toplam'] as num?)?.toInt() ?? 1;
    final no = (m['parca'] as num?)?.toInt() ?? 0;
    if (id.isEmpty || toplam < 1 || toplam > 400 || no < 0 || no >= toplam) return;
    final p = _parcalar.putIfAbsent(id, () => List<String?>.filled(toplam, null));
    if (p.length != toplam) return;
    p[no] = m['veri'] as String? ?? '';
    if (p.any((x) => x == null)) return;
    _parcalar.remove(id);
    final ad = (m['ad'] as String? ?? 'diyagram').split('/').last;
    try {
      await baytlariPaylas(base64Decode(p.join()), ad.isEmpty ? 'diyagram' : ad);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tx('Paylaşılamadı: {e}', {'e': e}))),
      );
    }
  }

  Future<void> _notAl(String ham) async {
    Map<String, dynamic> m;
    try {
      m = jsonDecode(ham) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final oge = m['oge'] as String? ?? '';
    final ogeMetni = m['metin'] as String? ?? '';
    final metin = await showDialog<String>(
      context: context,
      builder: (_) => _NotPenceresi(oge: oge, ogeMetni: ogeMetni),
    );
    if (metin == null || metin.isEmpty || !mounted) return;
    final n = _Not(
      _yol,
      (m['x'] as num?)?.toDouble() ?? 0,
      (m['y'] as num?)?.toDouble() ?? 0,
      (m['gx'] as num?)?.toInt() ?? 0,
      (m['gy'] as num?)?.toInt() ?? 0,
      oge,
      ogeMetni,
      metin,
      _gorunum(),
    );
    setState(() => _notlar.add(n));
    try {
      await _w.runJavaScript(
        'window.__atolyeIsaret(${_notlar.length}, ${n.x}, ${n.y});',
      );
    } catch (_) {}
  }

  String _goreli(String yol) {
    final cwd = widget.sohbet?.cwd;
    if (cwd == null || !yol.startsWith('$cwd/')) return yol;
    return yol.substring(cwd.length + 1);
  }

  /// Şu anki görünüm, nota yazılır: ör. "Katlanır iç ekran 710×825, yatay".
  String _gorunum() {
    if (_cihaz.sigdir) return _cihaz.ad;
    final en = (_yatay ? _cihaz.boy : _cihaz.en).round();
    final boy = (_yatay ? _cihaz.en : _cihaz.boy).round();
    return '${_cihaz.ad} $en×$boy${_yatay ? ', yatay' : ''}';
  }

  String _notMesaji() {
    final b = StringBuffer('[Önizleme notları]\n');
    String? dosya;
    var i = 0;
    for (final n in _notlar) {
      i++;
      if (n.yol != dosya) {
        dosya = n.yol;
        b.writeln('\n${_goreli(n.yol)}');
      }
      final yer = [
        if (n.ogeMetni.isNotEmpty) '"${n.ogeMetni}"',
        if (n.oge.isNotEmpty) n.oge,
        'görünen alanın %${n.gx} sağı, %${n.gy} aşağısı',
        n.cihaz,
      ].join(' · ');
      b.writeln('$i. ${n.metin}\n   ($yer)');
    }
    return b.toString().trimRight();
  }

  Future<void> _notlariGonder() async {
    final s = widget.sohbet;
    if (s == null || _notlar.isEmpty) return;
    setState(() => _gonderiliyor = true);
    final m = ScaffoldMessenger.of(context);
    try {
      await s.gonder(_notMesaji());
      if (!mounted) return;
      setState(() {
        _notlar.clear();
        _notKipi = false;
      });
      await _w.reload();
      m.showSnackBar(SnackBar(content: Text(tx('Notlar ajana gönderildi.'))));
    } catch (e) {
      m.showSnackBar(
        SnackBar(content: Text(tx('Gönderilemedi: {e}', {'e': e}))),
      );
    } finally {
      if (mounted) setState(() => _gonderiliyor = false);
    }
  }

  Future<void> _notlariGoster() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, yenile) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            for (final (i, n) in _notlar.indexed)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  radius: 13,
                  backgroundColor: const Color(0xFFE5484D),
                  child: Text(
                    '${i + 1}',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
                title: Text(n.metin),
                subtitle: Text(
                  [
                    n.yol.yolAdi,
                    if (n.ogeMetni.isNotEmpty) '"${n.ogeMetni}"',
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: tx('Sil'),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () {
                    setState(() => _notlar.removeAt(i));
                    yenile(() {});
                    _w.reload();
                    if (_notlar.isEmpty) Navigator.pop(ctx);
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final ad = _yol.yolAdi;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(ad, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              [
                if (widget.baslik.isNotEmpty) widget.baslik,
                if (_yollar.length > 1) '${_no + 1}/${_yollar.length}',
                if (_canli) tx('canlı'),
              ].join(' · '),
              style: t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant),
            ),
          ],
        ),
        actions: [
          PopupMenuButton<TasarimCihazi>(
            tooltip: tx('Cihaz'),
            icon: Icon(_cihaz.ikon),
            initialValue: _cihaz,
            onSelected: (c) => setState(() => _cihaz = c),
            itemBuilder: (_) => [
              for (final c in tasarimCihazlari)
                PopupMenuItem(
                  value: c,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(c.ikon),
                    title: Text(tx(c.ad)),
                    subtitle: c.sigdir
                        ? null
                        : Text('${c.en.round()}×${c.boy.round()}'),
                  ),
                ),
            ],
          ),
          if (!_cihaz.sigdir)
            IconButton(
              tooltip: tx('Döndür'),
              isSelected: _yatay,
              onPressed: () => setState(() => _yatay = !_yatay),
              icon: const Icon(Icons.screen_rotation_alt),
            ),
          if (widget.sohbet != null)
            IconButton(
              tooltip: tx('Not bırak'),
              isSelected: _notKipi,
              onPressed: _notKipiDegistir,
              icon: const Icon(Icons.add_comment_outlined),
              selectedIcon: const Icon(Icons.add_comment),
            ),
          PopupMenuButton<String>(
            onSelected: (k) {
              if (k == 'yenile') _w.reload();
              if (k == 'tarayici') {
                launchUrl(
                  c.istemci.sayfaAdresi(_yol),
                  mode: LaunchMode.externalApplication,
                );
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'yenile', child: Text(tx('Yenile'))),
              PopupMenuItem(
                value: 'tarayici',
                child: Text(tx('Tarayıcıda aç')),
              ),
            ],
          ),
        ],
        bottom: _yukleniyor
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: Column(
        children: [
          Expanded(
            child: ColoredBox(
              color: r.surfaceContainerLowest,
              child: _hata != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(_hata!, textAlign: TextAlign.center),
                      ),
                    )
                  : _cerceve(r),
            ),
          ),
          SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_yollar.length > 1) _seritler(r),
                if (_notlar.isNotEmpty) _notCubugu(t),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cerceve(ColorScheme r) {
    final gorunum = WebViewWidget(controller: _w);
    if (_cihaz.sigdir) return gorunum;
    final en = _yatay ? _cihaz.boy : _cihaz.en;
    final boy = _yatay ? _cihaz.en : _cihaz.boy;
    return LayoutBuilder(
      builder: (context, k) {
        const kenar = 10.0, bosluk = 12.0;
        final olcek = math.min(
          1.0,
          math.min(
            (k.maxWidth - 2 * (kenar + bosluk)) / en,
            (k.maxHeight - 2 * (kenar + bosluk)) / boy,
          ),
        );
        return Center(
          child: Container(
            padding: const EdgeInsets.all(kenar),
            decoration: BoxDecoration(
              color: const Color(0xFF111114),
              borderRadius: BorderRadius.circular(28),
              boxShadow: const [
                BoxShadow(blurRadius: 18, color: Color(0x40000000)),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                width: en * olcek,
                height: boy * olcek,
                child: FittedBox(
                  child: SizedBox(width: en, height: boy, child: gorunum),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _seritler(ColorScheme r) => SizedBox(
    height: 52,
    child: Row(
      children: [
        IconButton(
          tooltip: tx('Önceki'),
          onPressed: _no > 0 ? () => _git(_no - 1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: _yollar.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (_, i) {
              final notSayisi = _notlar
                  .where((n) => n.yol == _yollar[i])
                  .length;
              return ChoiceChip(
                selected: i == _no,
                onSelected: (_) => _git(i),
                label: Text(
                  _yollar[i].yolAdi.replaceFirst(RegExp(r'\.html?$'), '') +
                      (notSayisi > 0 ? ' · $notSayisi' : ''),
                ),
              );
            },
          ),
        ),
        IconButton(
          tooltip: tx('Sonraki'),
          onPressed: _no < _yollar.length - 1 ? () => _git(_no + 1) : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    ),
  );

  Widget _notCubugu(ThemeData t) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
    child: Row(
      children: [
        TextButton.icon(
          onPressed: _notlariGoster,
          icon: const Icon(Icons.sticky_note_2_outlined),
          label: Text(tx('{n} not', {'n': _notlar.length})),
        ),
        const Spacer(),
        FilledButton.icon(
          onPressed: _gonderiliyor ? null : _notlariGonder,
          icon: const Icon(Icons.send),
          label: Text(tx('Ajana gönder')),
        ),
      ],
    ),
  );
}

/// Not penceresi: yazı alanının denetleyicisi pencereyle birlikte yaşar
/// (kapanış animasyonu sürerken atılmasın).
class _NotPenceresi extends StatefulWidget {
  const _NotPenceresi({required this.oge, required this.ogeMetni});
  final String oge;
  final String ogeMetni;

  @override
  State<_NotPenceresi> createState() => _NotPenceresiState();
}

class _NotPenceresiState extends State<_NotPenceresi> {
  final _alan = TextEditingController();

  @override
  void dispose() {
    _alan.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final yer = [
      if (widget.ogeMetni.isNotEmpty) '"${widget.ogeMetni}"',
      if (widget.oge.isNotEmpty) widget.oge,
    ].join('\n');
    return AlertDialog(
      title: Text(tx('Not bırak')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (yer.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                yer,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          TextField(
            controller: _alan,
            autofocus: true,
            minLines: 2,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: tx('Ne değişsin? (ör. bunu büyüt, rengi koyulaştır)'),
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tx('Vazgeç')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _alan.text.trim()),
          child: Text(tx('Ekle')),
        ),
      ],
    );
  }
}
