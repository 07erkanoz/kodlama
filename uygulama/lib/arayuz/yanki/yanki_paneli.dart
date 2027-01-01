import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../dil/dil.dart';
import '../ortak.dart' show kendiModelVar;
import '../../model/calisma.dart';
import '../../model/sesli_konusma.dart';
import '../../model/yanki_secimi.dart';
import '../../servis/ses_gunlugu.dart';
import '../ajan_ayarlari.dart';
import '../ayar_paneli.dart';
import '../gemini_anahtari.dart';
import 'yanki_figur.dart';

export '../../model/yanki_secimi.dart';

/// Yazma kutusundaki tek Yankı çipi: dokununca bütün rollerin paneli açılır.
Widget yankiCipi({
  required Calisma calisma,
  required YankiSecimi Function() secim,
  required Future<void> Function(YankiSecimi yeni) degisti,
  Listenable? dinle,
  bool etkin = true,
  String? altBaslik,
}) => Builder(
  builder: (context) => AracDugmesi(
    ipucu: tx('Yankı: ses, ses ajanı, işi yapan, yazılı mesajlar'),
    onTap: etkin
        ? () => yankiPaneliAc(
            context,
            calisma: calisma,
            secim: secim,
            degisti: degisti,
            dinle: dinle,
            altBaslik:
                altBaslik ??
                tx('Bu sohbetin seçimleri; yeni oturumlar için de hatırlanır'),
          )
        : null,
    cocuklar: [
      const Icon(Icons.graphic_eq_rounded),
      const SizedBox(width: 6),
      Flexible(
        child: Text(secim().ozet(gemini: calisma.sesKaynagi == 'gemini')),
      ),
      const SizedBox(width: 3),
      Icon(
        Icons.expand_more,
        size: 16,
        color: Theme.of(context).colorScheme.outline,
      ),
    ],
  ),
);

Future<void> yankiPaneliAc(
  BuildContext context, {
  required Calisma calisma,
  required YankiSecimi Function() secim,
  required Future<void> Function(YankiSecimi yeni) degisti,
  Listenable? dinle,
  String? altBaslik,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  backgroundColor: Theme.of(context).colorScheme.surface,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
  ),
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .88,
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: YankiAyarlari(
        calisma: calisma,
        secim: secim,
        degisti: degisti,
        dinle: dinle,
        baslik: true,
        altBaslik: altBaslik,
      ),
    ),
  ),
);

/// Yankı ayarlarının gövdesi: alttan açılan panelde ve Ayarlar ekranında
/// aynısı. [secim] her değişiklikten sonra yeniden okunur.
class YankiAyarlari extends StatefulWidget {
  const YankiAyarlari({
    super.key,
    required this.calisma,
    required this.secim,
    required this.degisti,
    this.dinle,
    this.baslik = false,
    this.altBaslik,
  });

  final Calisma calisma;
  final YankiSecimi Function() secim;
  final Future<void> Function(YankiSecimi yeni) degisti;
  final Listenable? dinle;
  final bool baslik;
  final String? altBaslik;

  @override
  State<YankiAyarlari> createState() => _YankiAyarlariState();
}

class _YankiAyarlariState extends State<YankiAyarlari> {
  late final _sesModeli = TextEditingController(
    text: widget.calisma.ayarlar.sesModeli,
  );
  late final _geminiModeli = TextEditingController(
    text: widget.calisma.ayarlar.geminiModeli,
  );
  bool _yaziyor = false;

  /// Köprüde Gemini anahtarı kayıtlı mı (null: henüz bilinmiyor).
  bool? _geminiAnahtari;

  @override
  void initState() {
    super.initState();
    _geminiAnahtariniOku();
  }

  Future<void> _geminiAnahtariniOku() async {
    final c = widget.calisma;
    if (!c.yetenek('gemini_ses') || !c.yetenek('kimlik_kanali')) return;
    try {
      final r = await c.istemci.iste('kimlik_durum');
      if (!mounted) return;
      setState(
        () => _geminiAnahtari =
            r['gemini'] == true ||
            ((r['anahtarlar'] as List?) ?? const []).contains('GEMINI_API_KEY'),
      );
    } catch (_) {}
  }

  Future<void> _geminiAnahtariGir() async {
    if (await geminiAnahtariGir(context, widget.calisma)) {
      await _geminiAnahtariniOku();
      if (mounted) await _geminiyiDene();
    }
  }

  bool _deneniyor = false;

  /// Son denemenin sonucu ({tamam, model, sure, asama, hata}).
  Map<String, dynamic>? _deneme;

  /// Anahtar, model ve araç çağrısı gerçekten çalışıyor mu: küçük bir istekle
  /// denenir; takıldığı yer Google'ın söylediğiyle gösterilir.
  Future<void> _geminiyiDene() async {
    if (_deneniyor || !widget.calisma.yetenek('gemini_dene')) return;
    setState(() {
      _deneniyor = true;
      _deneme = null;
    });
    final s = widget.secim();
    Map<String, dynamic> r;
    try {
      r = await widget.calisma.geminiDene(
        s.isci == 'gemini' ? s.claudeModel : s.yaziliModel,
      );
    } catch (e) {
      r = {'tamam': false, 'hata': '$e'};
    }
    if (!mounted) return;
    setState(() {
      _deneniyor = false;
      _deneme = r;
    });
  }

  Future<void> _gunluguGoster() async {
    final metin = (await SesGunlugu.oku()).trimRight();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Ses günlüğü')),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            reverse: true, // en sonu görünsün
            child: SelectableText(
              metin.isEmpty ? tx('Henüz kayıt yok.') : metin,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
        actions: [
          if (metin.isNotEmpty)
            TextButton(
              onPressed: () {
                unawaited(Clipboard.setData(ClipboardData(text: metin)));
                Navigator.pop(context);
              },
              child: Text(tx('Kopyala')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Kapat')),
          ),
        ],
      ),
    );
  }

  String _denemeMetni(Map<String, dynamic> d) {
    if (d['tamam'] == true) {
      return tx('Çalışıyor: {m}, {s} sn', {
        'm': d['model'] ?? 'Gemini',
        's': d['sure'] ?? '?',
      });
    }
    final nerede = switch (d['asama']) {
      'anahtar' => tx('Anahtar kabul edilmedi'),
      'model' => tx('Model yanıt vermedi ({m})', {'m': d['model'] ?? '?'}),
      'arac' => tx('Model iş yapamadı ({m})', {'m': d['model'] ?? '?'}),
      _ => tx('Denenemedi'),
    };
    return '$nerede: ${d['hata'] ?? ''}';
  }

  Future<void> _kopruyuGuncelle() async {
    final c = widget.calisma;
    final tamam = await c.kopruyuGuncelle();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          tamam
              ? tx('Köprü güncellendi.')
              : tx('Köprü güncellenemedi: {e}', {'e': c.hata ?? '-'}),
        ),
      ),
    );
    if (tamam) await _geminiAnahtariniOku();
  }

  /// Bağlı makinenin köprüsü Gemini'nin iş yapmasını bilmiyor: seçenek
  /// sessizce gizlenmez, nedeni ve tek dokunuşluk çözümü gösterilir.
  Widget _eskiKopruKarti(ThemeData t) {
    final c = widget.calisma;
    final r = t.colorScheme;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      color: r.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tx(
                '{m}: köprü eski ({v}). Gemini orada konuşur ama iş yapamaz.',
                {'m': c.profilAdi, 'v': c.kopruSurumu ?? '?'},
              ),
              style: t.textTheme.bodyMedium?.copyWith(
                color: r.onErrorContainer,
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: c.kopruGuncelleniyor ? null : _kopruyuGuncelle,
              icon: c.kopruGuncelleniyor
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.system_update_alt_rounded),
              label: Text(tx('Köprüyü güncelle')),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _sesModeli.dispose();
    _geminiModeli.dispose();
    super.dispose();
  }

  Future<void> _degis(YankiSecimi yeni) async {
    setState(() => _yaziyor = true);
    try {
      await widget.degisti(yeni);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tx('Değiştirilemedi: {e}', {'e': e}))),
        );
      }
    } finally {
      if (mounted) setState(() => _yaziyor = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.calisma, ?widget.dinle]),
    builder: (context, _) => _govde(context),
  );

  bool _gelismis = false;

  /// Gemini sesinin modeli, düşünmesi ve mikrofonu.
  List<Widget> _geminiAyarlari(TextStyle? kucuk) {
    final a = widget.calisma.ayarlar;
    final model = a.geminiModeli.isEmpty
        ? geminiSesModelleri.first.$1
        : a.geminiModeli;
    final genel = widget.calisma.yetenek('ses_genel');
    return [
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        key: ValueKey('gemini_modeli_$model'),
        initialValue: model,
        isExpanded: true,
        decoration: InputDecoration(labelText: tx('Konuşma modeli')),
        items: [
          for (final (i, m) in geminiSesModelleri.indexed)
            DropdownMenuItem(
              value: m.$1,
              child: Text(i == 0 ? tx('{m} · önerilen', {'m': m.$2}) : m.$2),
            ),
          if (!geminiSesModelleri.any((m) => m.$1 == model))
            DropdownMenuItem(value: model, child: Text(model)),
        ],
        onChanged: (v) => setState(() {
          a.geminiModeli = v == geminiSesModelleri.first.$1 ? '' : v ?? '';
          _geminiModeli.text = a.geminiModeli;
        }),
      ),
      if (genel) ...[
        // 3.8 Live düşünme düzeyi almaz.
        if (model != 'gemini-3.8-live') ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey('gemini_dusunme_$model'),
            initialValue: a.geminiDusunme,
            isExpanded: true,
            decoration: InputDecoration(labelText: tx('Konuşurken düşünme')),
            items: [
              DropdownMenuItem(value: '', child: Text(tx('En hızlı'))),
              DropdownMenuItem(value: 'low', child: Text(tx('Az'))),
              DropdownMenuItem(value: 'medium', child: Text(tx('Orta'))),
              DropdownMenuItem(
                value: 'high',
                child: Text(tx('Çok (geç cevap verir)')),
              ),
            ],
            onChanged: (v) => setState(() => a.geminiDusunme = v ?? ''),
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tx('Kısık sesi de duy')),
          subtitle: Text(
            tx('Uzaktan ya da alçak sesle konuşuyorsan aç.'),
            style: kucuk,
          ),
          value: a.geminiHassas,
          onChanged: (v) => setState(() => a.geminiHassas = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tx('Sözünü kesebileyim')),
          subtitle: Text(
            tx(
              'O konuşurken de seni dinler; söze girince susar. Durup dururken '
              'susuyorsa kapat.',
            ),
            style: kucuk,
          ),
          value: a.geminiKesme,
          onChanged: (v) => setState(() => a.geminiKesme = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tx('Kulaklıkla konuşuyorum')),
          subtitle: Text(
            tx('Mikrofon olduğu gibi dinlenir; hoparlörde açma.'),
            style: kucuk,
          ),
          value: a.geminiKulaklik,
          onChanged: (v) => setState(() => a.geminiKulaklik = v),
        ),
      ],
    ];
  }

  Widget _govde(BuildContext context) {
    final t = Theme.of(context);
    final r = t.colorScheme;
    final c = widget.calisma;
    final a = c.ayarlar;
    final s = widget.secim();
    final kucuk = t.textTheme.bodySmall?.copyWith(color: r.onSurfaceVariant);
    final etkin = !_yaziyor;

    final duzen = s.duzen;
    final geminiVar = c.yetenek('gemini_ses');
    final gemini = geminiVar && a.sesKaynagi == 'gemini';
    final acpVar = c.yetenek('isci_acp');
    // Köprü Gemini'yi işçi olarak tanıyor ve yazıyı her işçiye verebiliyor.
    final geminiIsci = c.yetenek('isci_gemini');
    final kendiVar =
        s.isci == 'kendi' || s.yazili == 'kendi' || kendiModelVar(c.ajanlar);
    final sesAdi = gemini ? 'Gemini' : 'Codex';
    // Sesi Gemini taşıyınca Codex yalnız kendisine iş ya da yazı düşerse çalışır.
    final codexVar = !gemini || s.isci == 'codex' || s.yazili == 'codex';
    final geminiAnahtariGerek =
        gemini || s.isci == 'gemini' || s.yazili == 'gemini';

    Widget baslik(String ad) => Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 8),
      child: Text(
        ad,
        style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      ),
    );

    Widget kart(
      String deger,
      IconData simge,
      String ad,
      String aciklama,
      VoidCallback sec,
    ) {
      final secili = duzen == deger;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: secili ? r.secondaryContainer : r.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: etkin ? sec : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              child: Row(
                children: [
                  Icon(
                    simge,
                    color: secili ? r.onSecondaryContainer : r.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ad,
                          style: t.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(aciklama, style: kucuk),
                      ],
                    ),
                  ),
                  Icon(
                    secili
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: secili ? r.primary : r.outline,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget modelSatiri(String ad, String ne, Widget cip) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(ad, style: t.textTheme.bodyLarge),
                Text(ne, style: kucuk),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Flexible(child: cip),
        ],
      ),
    );

    Widget secenekler(
      List<String> adlar,
      String deger,
      void Function(String) sec,
    ) => Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final i in adlar)
          ChoiceChip(
            label: Text(isciAdi(i)),
            selected: deger == i,
            onSelected: etkin && deger != i ? (_) => sec(i) : null,
          ),
      ],
    );

    // İşi yapanı değiştirince önceki ajanın modeli yenisine geçmesin.
    YankiSecimi isciyle(String v) =>
        s.kopya(isci: v, claudeModel: () => null, claudeEffort: () => null);

    /// Hem sesle hem yazıyla istenen işi [v] yapar.
    void hepsini(String v) {
      if (duzen == v) return;
      // Eski köprü yazıyı yalnız Codex'e ya da Claude'a verebilir.
      final yazili = geminiIsci || v == 'claude' ? v : 'codex';
      _degis(
        isciyle(v).kopya(
          yazili: yazili,
          yaziliModel: () => null,
          yaziliEffort: () => null,
        ),
      );
    }

    final isci = isciAdi(s.isci);
    final akis = duzen == 'karisik'
        ? tx('Sesle istenen işi {a}, yazdıklarını {b} yapar.', {
            'a': isci,
            'b': isciAdi(s.yazili),
          })
        : gemini && s.isci == 'gemini'
        ? tx('Sen konuşursun → Gemini dinler, işi yapar, söyler.')
        : !gemini && s.isci == 'codex'
        ? tx('Sen konuşursun → Codex dinler, işi yapar, söyler.')
        : tx('Sen konuşursun → {ses} dinler → {a} yapar → {ses} söyler.', {
                'ses': sesAdi,
                'a': isci,
              }) +
              (s.yazili == s.isci
                  ? ' ${tx('Yazdıklarını da {a} yapar.', {'a': isci})}'
                  : '');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.baslik) ...[
          Row(
            children: [
              const Icon(Icons.graphic_eq_rounded),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Yankı',
                  style: t.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (_yaziyor)
                const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          if (widget.altBaslik != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(widget.altBaslik!, style: kucuk),
            ),
        ],
        if (geminiVar) ...[
          baslik(tx('Sesi kim taşısın')),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: 'codex', label: Text(tx('Codex sesi'))),
              const ButtonSegment(value: 'gemini', label: Text('Gemini Live')),
            ],
            selected: {gemini ? 'gemini' : 'codex'},
            onSelectionChanged: (v) {
              a.sesKaynagi = v.first;
              c.ayarDegisti(); // yazma kutusundaki çip de yenilensin
              unawaited(_geminiAnahtariniOku());
            },
          ),
          const SizedBox(height: 6),
          Text(
            gemini
                ? tx(
                    'Gemini dinler ve konuşur. Ekran, site, müzik, hava, haber '
                    'gibi kısa işleri kendi yapar, büyük işi sohbetin ajanına '
                    'verip sonucu söyler. Sen susarken ses gönderilmez.',
                  )
                : tx(
                    'Codex\'in sesi ChatGPT aboneliğinden düşer; yalnız Codex '
                    'sohbetlerinde ve Yankı\'da çalışır.',
                  ),
            style: kucuk,
          ),
        ],
        if (geminiAnahtariGerek && !c.yetenek('gemini_ajan'))
          _eskiKopruKarti(t),
        baslik(tx('Kim ne yapsın')),
        // İlk sırada sesi taşıyanın kendisi: tek hesap, tek dokunuş.
        if (gemini && geminiIsci)
          kart(
            'gemini',
            Icons.auto_awesome_outlined,
            tx('Hepsi Gemini'),
            tx(
              'Gemini API hem konuşur hem işi yapar hem yazdıklarını yanıtlar. '
              'Codex ve Claude kotası harcanmaz.',
            ),
            () => hepsini('gemini'),
          ),
        kart(
          'codex',
          Icons.record_voice_over_outlined,
          gemini
              ? tx('{ses} konuşur, {a} çalışır', {'ses': sesAdi, 'a': 'Codex'})
              : tx('Hepsi Codex'),
          gemini
              ? tx('Sesle ve yazıyla istediğin işi {a} yapar.', {'a': 'Codex'})
              : tx('Codex hem konuşur hem işi yapar. En az kota.'),
          () => hepsini('codex'),
        ),
        kart(
          'claude',
          Icons.engineering_outlined,
          tx('{ses} konuşur, {a} çalışır', {'ses': sesAdi, 'a': 'Claude'}),
          tx('Sesle ve yazıyla istediğin işi {a} yapar.', {'a': 'Claude'}),
          () => hepsini('claude'),
        ),
        if (!gemini && geminiIsci)
          kart(
            'gemini',
            Icons.auto_awesome_outlined,
            tx('{ses} konuşur, {a} çalışır', {'ses': sesAdi, 'a': 'Gemini'}),
            tx('İşi Gemini API yapar; Gemini anahtarın kullanılır.'),
            () => hepsini('gemini'),
          ),
        if (acpVar)
          kart(
            'opencode',
            Icons.savings_outlined,
            tx('{ses} konuşur, {a} çalışır', {'ses': sesAdi, 'a': 'OpenCode'}),
            tx(
              'İşi OpenCode\'un seçtiğin modeli yapar; ücretsiz modeller de olur (ör. DeepSeek Flash).',
            ),
            () => hepsini('opencode'),
          ),
        if (kendiVar)
          kart(
            'kendi',
            Icons.code_rounded,
            tx('{ses} konuşur, {a} çalışır', {
              'ses': sesAdi,
              'a': isciAdi('kendi'),
            }),
            tx('İşi bağladığın model yapar: Ollama, DeepSeek ya da sunucun.'),
            () => hepsini('kendi'),
          ),
        if (duzen == 'karisik')
          kart(
            'karisik',
            Icons.tune_rounded,
            tx('Karışık'),
            tx('Ayrıntısı Gelişmiş\'te.'),
            () => setState(() => _gelismis = true),
          ),
        Text(akis, style: kucuk),
        if (geminiAnahtariGerek && c.yetenek('kimlik_kanali'))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              _geminiAnahtari == true
                  ? Icons.check_circle_outline
                  : Icons.key_outlined,
              color: _geminiAnahtari == true ? Colors.green : r.error,
            ),
            title: Text(tx('Gemini API anahtarı')),
            subtitle: Text(
              _geminiAnahtari == null
                  ? '…'
                  : _geminiAnahtari!
                  ? tx('Kayıtlı (bu cihazın köprüsünde)')
                  : tx('Yok: Gemini için gerekli'),
            ),
            trailing: TextButton(
              onPressed: _geminiAnahtariGir,
              child: Text(
                _geminiAnahtari == true ? tx('Değiştir') : tx('Ekle'),
              ),
            ),
          ),
        if (geminiAnahtariGerek &&
            _geminiAnahtari == true &&
            c.yetenek('gemini_dene'))
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _deneniyor ? null : _geminiyiDene,
                icon: _deneniyor
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow_rounded),
                label: Text(tx('Gemini\'yi dene')),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _deneniyor
                      ? tx('Deneniyor…')
                      : _deneme == null
                      ? ''
                      : _denemeMetni(_deneme!),
                  style: kucuk?.copyWith(
                    color: _deneme == null
                        ? null
                        : _deneme!['tamam'] == true
                        ? Colors.green
                        : r.error,
                  ),
                ),
              ),
            ],
          ),
        baslik(tx('Modeller')),
        if (codexVar)
          modelSatiri(
            'Codex',
            gemini
                ? (s.isci == 'codex'
                      ? tx('İşi yapar: düzenler, üretir, araştırır')
                      : tx('Yazdıklarını yanıtlar'))
                : s.isci == 'codex'
                ? tx('Dinler, konuşur ve işi yapar')
                : tx('Dinler ve işi {a} anlatır; düşük güç yeter', {
                    'a': switch (s.isci) {
                      'claude' => tx('Claude\'a'),
                      'kendi' => tx('kendi modeline'),
                      _ => tx('{a} ajanına', {'a': isci}),
                    },
                  }),
            modelCipi(
              calisma: c,
              ajan: 'codex',
              model: s.ajanModel,
              effort: s.ajanEffort,
              altBaslik: 'Yankı · Codex',
              etkin: etkin,
              sec: (m, e) =>
                  _degis(s.kopya(ajanModel: () => m, ajanEffort: () => e)),
            ),
          ),
        if (s.isci != 'codex')
          modelSatiri(
            isci,
            s.isci == 'claude'
                ? tx('İşi yapar: düzenler, üretir, araştırır')
                : tx(
                    'İşi yapar: düzenler, üretir, bilgisayarı ve telefonu kullanır',
                  ),
            modelCipi(
              calisma: c,
              ajan: s.isci,
              model: s.claudeModel ?? (s.isci == 'claude' ? 'opus' : null),
              effort: s.claudeEffort,
              altBaslik: 'Yankı · $isci',
              etkin: etkin,
              sec: (m, e) =>
                  _degis(s.kopya(claudeModel: () => m, claudeEffort: () => e)),
            ),
          ),
        baslik(tx('Ses ve görünüm')),
        if (gemini)
          DropdownButtonFormField<String>(
            key: const ValueKey('gemini_sesi'),
            initialValue: gecerliGeminiSesi(a.geminiSesi) ?? '',
            isExpanded: true,
            decoration: InputDecoration(labelText: tx('Ses')),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(tx('Gemini\'nin varsayılanı')),
              ),
              for (final v in geminiSesleri)
                DropdownMenuItem(
                  value: v.$1,
                  child: Text(v.$2.isEmpty ? v.$1 : '${v.$1} · ${tx(v.$2)}'),
                ),
            ],
            onChanged: (v) => setState(() => a.geminiSesi = v ?? ''),
          ),
        if (gemini) ..._geminiAyarlari(kucuk),
        if (!gemini)
          DropdownButtonFormField<String>(
            key: const ValueKey('codex_sesi'),
            initialValue: gecerliSes(a.sesSesi) ?? '',
            isExpanded: true,
            decoration: InputDecoration(labelText: tx('Ses')),
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(tx('Codex\'in varsayılanı')),
              ),
              for (final v in codexSesleri)
                DropdownMenuItem(
                  value: v.$1,
                  child: Text(v.$2.isEmpty ? v.$1 : '${v.$1} · ${tx(v.$2)}'),
                ),
            ],
            onChanged: (v) => setState(() => a.sesSesi = v ?? ''),
          ),
        const SizedBox(height: 12),
        DropdownButtonFormField<double>(
          key: const ValueKey('ses_kazanci'),
          initialValue: a.sesKazanci,
          isExpanded: true,
          decoration: InputDecoration(labelText: tx('Yankı\'nın ses düzeyi')),
          items: [
            DropdownMenuItem(value: 1, child: Text(tx('Normal'))),
            DropdownMenuItem(value: 2, child: Text(tx('Yüksek'))),
            DropdownMenuItem(value: 3, child: Text(tx('Çok yüksek'))),
          ],
          onChanged: (v) => setState(() => a.sesKazanci = v ?? 1),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: a.sesDili,
          isExpanded: true,
          decoration: InputDecoration(labelText: tx('Konuşma dili')),
          items: [
            DropdownMenuItem(value: 'tr', child: Text(tx('Türkçe'))),
            const DropdownMenuItem(value: 'en', child: Text('English')),
            DropdownMenuItem(
              value: '',
              child: Text(tx('Benim konuştuğum dil')),
            ),
          ],
          onChanged: (v) => setState(() => a.sesDili = v ?? 'tr'),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: a.sesGorunumu,
          isExpanded: true,
          decoration: InputDecoration(labelText: tx('Görünüm')),
          items: [
            for (final (d, ad, aciklama) in sesGorunumleri)
              DropdownMenuItem(value: d, child: Text('$ad · $aciklama')),
          ],
          onChanged: (v) => setState(() => a.sesGorunumu = v ?? 'kure'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tx('Sesle onay')),
          subtitle: Text(
            tx(
              'Onay bekleyen adımı "onayla", "hep onayla" ya da "reddet" diyerek '
              'ver. Kısa bir "evet" / "hayır" da sayılır.',
            ),
          ),
          value: a.sesleOnay,
          onChanged: (v) => setState(() => a.sesleOnay = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tx('Konuşmada tam ekran')),
          subtitle: Text(
            tx(
              'Mikrofona basınca Yankı ekranı açılır; saat ve gezinme çubukları gizlenir.',
            ),
          ),
          value: a.sesTamEkran,
          onChanged: a.sesGorunumu == 'sade'
              ? null
              : (v) => setState(() => a.sesTamEkran = v),
        ),
        const SizedBox(height: 8),
        Theme(
          data: t.copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: ValueKey(_gelismis),
            initiallyExpanded: _gelismis,
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 8),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            title: Text(tx('Gelişmiş')),
            subtitle: Text(
              tx('Rolleri ayrı ayrı seç, sese durum bildirimi, ses modeli'),
              style: kucuk,
            ),
            children: [
              if (gemini)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.receipt_long_outlined),
                  title: Text(tx('Ses günlüğü')),
                  subtitle: Text(
                    tx(
                      'Yankı duymadı ya da sustuysa nedenini gösterir. Bu '
                      'cihazda durur, söylediklerin yazılmaz.',
                    ),
                    style: kucuk,
                  ),
                  onTap: _gunluguGoster,
                ),
              const SizedBox(height: 4),
              Text(
                tx('Sesle istediğin işi kim yapsın'),
                style: t.textTheme.bodyMedium,
              ),
              const SizedBox(height: 6),
              secenekler(
                [
                  for (final i in yankiIscileri)
                    if (switch (i) {
                      'gemini' => geminiIsci,
                      'kendi' => kendiVar,
                      'codex' || 'claude' => true,
                      _ => acpVar,
                    })
                      i,
                ],
                s.isci,
                (v) => _degis(isciyle(v)),
              ),
              const SizedBox(height: 16),
              Text(
                tx('Yazdıklarını kim yanıtlasın'),
                style: t.textTheme.bodyMedium,
              ),
              const SizedBox(height: 6),
              secenekler(
                geminiIsci
                    ? [
                        for (final i in yankiIscileri)
                          if (i != 'kendi' || kendiVar) i,
                      ]
                    : const ['codex', 'claude'],
                s.yazili,
                (v) => _degis(
                  s.kopya(
                    yazili: v,
                    yaziliModel: () => null,
                    yaziliEffort: () => null,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              modelSatiri(
                tx('Yazılı mesaj modeli'),
                tx('Boş bırakırsan yukarıdaki {a} modeli', {
                  'a': isciAdi(s.yazili),
                }),
                modelCipi(
                  calisma: c,
                  ajan: s.yazili,
                  model: s.yaziliModel,
                  effort: s.yaziliEffort,
                  altBaslik: tx('Yankı · yazılı mesajlar'),
                  etkin: etkin,
                  sec: (m, e) => _degis(
                    s.kopya(yaziliModel: () => m, yaziliEffort: () => e),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tx('Ses açıkken işi yapanın durumunu söylesin'),
                style: t.textTheme.bodyMedium,
              ),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: 'kapali', label: Text(tx('Hayır'))),
                  ButtonSegment(
                    value: 'onemli',
                    label: Text(tx('Önemli anlar')),
                  ),
                  ButtonSegment(value: 'hepsi', label: Text(tx('Her adım'))),
                ],
                selected: {s.durumNotu},
                onSelectionChanged: etkin
                    ? (v) => _degis(s.kopya(durumNotu: v.first))
                    : null,
              ),
              const SizedBox(height: 4),
              Text(
                tx(
                  'Önemli anlar: onay beklerken ve yazılı iş bitince. Her adım konuşmayı bölebilir.',
                ),
                style: kucuk,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _sesModeli,
                decoration: InputDecoration(
                  labelText: tx('Ses modeli'),
                  hintText: tx('Boş: Codex\'in ayarı'),
                  helperText: tx('Yalnız ses için, ör. gpt-realtime.'),
                ),
                onChanged: (v) => a.sesModeli = v.trim(),
              ),
              if (geminiVar)
                TextField(
                  controller: _geminiModeli,
                  decoration: InputDecoration(
                    labelText: tx('Gemini Live modeli'),
                    hintText: tx('Boş: köprünün varsayılanı'),
                    helperText: tx('Ör. gemini-live-1.'),
                  ),
                  onChanged: (v) => setState(() => a.geminiModeli = v.trim()),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
