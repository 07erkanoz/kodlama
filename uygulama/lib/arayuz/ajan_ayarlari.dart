import 'package:flutter/material.dart';

import '../dil/dil.dart';
import '../model/calisma.dart';
import '../model/inceleyen.dart';
import 'ayar_paneli.dart';
import 'mesaj_kutusu.dart';
import 'ortak.dart';

/// Köprü model listesini veremezse (eski köprü, bağlantı yok) kullanılan
/// yerleşik liste. Claude CLI takma adları her zaman en güncel modele gider.
Map<String, List<Map<String, dynamic>>> get _yedekModeller => {
  'claude': [
    {
      'id': 'opus',
      'ad': 'Opus',
      'aciklama': tx('En güçlü, karmaşık işler'),
      'effortlar': _claudeEffort,
    },
    {
      'id': 'sonnet',
      'ad': 'Sonnet',
      'aciklama': tx('Hızlı ve dengeli'),
      'effortlar': _claudeEffort,
    },
    {
      'id': 'fable',
      'ad': 'Fable',
      'aciklama': tx('Uzun ve derin işler'),
      'effortlar': _claudeEffort,
    },
    {
      'id': 'haiku',
      'ad': 'Haiku',
      'aciklama': tx('En hızlı, basit işler'),
      'effortlar': _claudeEffort,
    },
  ],
};
const _claudeEffort = ['low', 'medium', 'high', 'xhigh', 'max'];
const _yedekEffort = ['low', 'medium', 'high', 'xhigh'];
Map<String, String> get _effortAdlari => {
  'none': tx('Kapalı'),
  'on': Dil.ingilizce ? 'On' : 'Açık', // tx('Açık') açık temadır
  'minimal': tx('En az'),
  'low': tx('Düşük'),
  'medium': tx('Orta'),
  'high': tx('Yüksek'),
  'xhigh': tx('Çok yüksek'),
  'max': tx('En yüksek'),
  'ultra': 'Ultra',
};

/// Düşünme gücünün köprüden gelen adı; eski köprüde yerleşik ad.
String effortAdi(Calisma c, String e) =>
    c.effortAdlari[e] ?? _effortAdlari[e] ?? e;

/// Sohbetin modelinin görünen adı: liste yüklenmemişse kimliği, seçilmemişse
/// ajanın varsayılanı (bilinmiyorsa null).
String? ajanModelAdi(Calisma c, String ajan, Object? model) {
  final l = c.modeller[ajan] ?? const <Map<String, dynamic>>[];
  final m = l
      .where((x) => model == null ? x['varsayilan'] == true : x['id'] == model)
      .firstOrNull;
  return (m?['ad'] ?? model) as String?;
}

/// Bir ajanın o anki ayarları; panel her açılışta ve her seçimde güncel
/// değerleri okusun diye fonksiyon olarak verilir.
typedef AjanAyari = ({String ajan, String? model, String? effort, String mod});

/// Bir rolün (ör. Yankı'da ses ajanı, işi yapan, yazılı mesajlar) model ve
/// düşünme gücü çipi: sohbetteki model çipinin aynısı, onay biçimi olmadan.
/// [sec] her seçimde iki değeri birlikte verir.
Widget modelCipi({
  required Calisma calisma,
  required String ajan,
  required String? model,
  required String? effort,
  required void Function(String? model, String? effort) sec,
  String? altBaslik,
  bool rozet = true,
  bool etkin = true,
}) => Builder(
  builder: (context) {
    final b = _ajanBilgisi(calisma, ajan, model);
    final modelAdi = model == null
        ? (b.secili != null ? '${b.secili!['ad']}' : tx('Varsayılan'))
        : '${b.secili?['ad'] ?? model}';
    // Seçilmemişse ajanın kendi ayarındaki düzey (köprü bildirir).
    final etkinEffort = effort ?? b.secili?['varsayilan_effort'] as String?;
    final sira = etkinEffort == null ? 0 : b.effortlar.indexOf(etkinEffort) + 1;
    void ac() {
      var m = model, e = effort;
      ayarPaneliAc(
        context,
        baslik: ajanAdi(ajan),
        altBaslik: altBaslik,
        onde: AjanRozeti(ajan: ajan, boyut: 32),
        dinle: calisma,
        bolumler: () => [
          for (final bolum in ajanAyarBolumleri(
            calisma: calisma,
            ajan: ajan,
            model: m,
            effort: e,
            mod: 'otomatik',
            modelSec: (v) {
              m = v;
              e = uygunEffort(calisma, ajan, v, e);
              sec(m, e);
            },
            effortSec: (v) {
              e = v;
              sec(m, e);
            },
            modSec: (_) {},
          ))
            if (bolum.baslik != tx('Onay biçimi')) bolum,
        ],
      );
    }

    return AracDugmesi(
      ipucu: tx('{ajan}: model ve düşünme gücü', {'ajan': ajanAdi(ajan)}),
      onTap: etkin ? ac : null,
      cocuklar: [
        if (rozet) ...[
          AjanRozeti(ajan: ajan, boyut: 16),
          const SizedBox(width: 6),
        ],
        Flexible(child: SiganYazi(modelAdi)),
        const SizedBox(width: 7),
        EforCubugu(seviye: seviyeCubugu(sira, b.effortlar.length + 1)),
        const SizedBox(width: 3),
        Icon(
          Icons.expand_more,
          size: 16,
          color: Theme.of(context).colorScheme.outline,
        ),
      ],
    );
  },
);

/// Mesaj kutusunun araç satırındaki iki düğme: model + düşünme gücü
/// (`Sol ▂▄▆ ⌄`) ve onay biçimi (`Otomatik`). İkisi de aynı alt paneli açar.
({Widget model, Widget bicim}) ajanAraclari({
  required Calisma calisma,
  required AjanAyari Function() ayar,
  required void Function(String? model) modelSec,
  required void Function(String? effort) effortSec,
  required void Function(String mod) modSec,
  String? altBaslik,
  Listenable? dinle,
  bool etkin = true,
}) {
  final a = ayar();
  final b = _ajanBilgisi(calisma, a.ajan, a.model);
  final modelAdi = a.model == null
      ? (b.secili != null ? '${b.secili!['ad']}' : tx('Varsayılan model'))
      : '${b.secili?['ad'] ?? a.model}';
  final etkinEffort = a.effort ?? b.secili?['varsayilan_effort'] as String?;
  final sira = etkinEffort == null ? 0 : b.effortlar.indexOf(etkinEffort) + 1;
  final bc = bicim(a.mod);

  void ac(BuildContext context) => ayarPaneliAc(
    context,
    baslik: ajanAdi(ayar().ajan),
    altBaslik: altBaslik ?? tx('Bu oturumun ayarları'),
    onde: AjanRozeti(ajan: ayar().ajan, boyut: 32),
    dinle: Listenable.merge([calisma, ?dinle]),
    bolumler: () {
      final g = ayar();
      return ajanAyarBolumleri(
        calisma: calisma,
        ajan: g.ajan,
        model: g.model,
        effort: g.effort,
        mod: g.mod,
        modelSec: modelSec,
        effortSec: effortSec,
        modSec: modSec,
      );
    },
  );

  return (
    model: Builder(
      builder: (context) => AracDugmesi(
        ipucu: tx('Model ve düşünme gücü'),
        onTap: etkin ? () => ac(context) : null,
        cocuklar: [
          Flexible(child: SiganYazi(modelAdi)),
          const SizedBox(width: 7),
          EforCubugu(seviye: seviyeCubugu(sira, b.effortlar.length + 1)),
          const SizedBox(width: 3),
          Icon(
            Icons.expand_more,
            size: 16,
            color: Theme.of(context).colorScheme.outline,
          ),
        ],
      ),
    ),
    bicim: Builder(
      builder: (context) {
        final r = Theme.of(context).colorScheme;
        return AracDugmesi(
          ipucu: tx('Onay biçimi: {x}', {'x': bc.$2}),
          onTap: etkin ? () => ac(context) : null,
          renk: a.mod == 'serbest'
              ? (r.brightness == Brightness.dark
                    ? const Color(0xFFFBBF24)
                    : const Color(0xFFB45309))
              : r.onSurfaceVariant,
          // Telefonda yalnız simge: yazma kutusunun alt satırında model
          // çipine yer kalsın (iş sürerken Durdur düğmesi de eklenir).
          cocuklar: MediaQuery.sizeOf(context).width < 420
              ? [Icon(bc.$4)]
              : [Icon(bc.$4), const SizedBox(width: 6), Text(bc.$2)],
        );
      },
    ),
  );
}

Map<String, String> get _effortAciklamalari => {
  'none': tx('Düşünmeden, hemen yanıtlar.'),
  'on': tx('Yanıttan önce düşünür.'),
  'minimal': tx('En kısa düşünme.'),
  'low': tx('Hızlı yanıt, az düşünme.'),
  'medium': tx('Çoğu iş için dengeli.'),
  'high': tx('Zor hatalar ve tasarım işleri için.'),
  'xhigh': tx('Çok kapsamlı düşünme; yavaş.'),
  'max': tx('En derin düşünme; en yavaş ve en pahalı.'),
};

/// Model listesi. Kullanıcının kendi modelleri bağlandıkları yere göre
/// gruplanır ("Ollama · Ofis"); "varsayılan" satırı yoktur, seçilmemişse ilki
/// işaretlidir. [makine] köprünün makinesidir.
List<AyarBolumu> modelBolumleri({
  required String ajan,
  required List<Map<String, dynamic>> modeller,
  required String? model,
  required String varsayilan,
  required void Function(String? model) sec,
  String? makine,
  bool yukleniyor = false,
}) {
  (String, String, String?, bool) satir(Map<String, dynamic> m) => (
    m['id'] as String,
    '${m['ad']}',
    (m['aciklama'] as String?)?.isNotEmpty == true
        ? m['aciklama'] as String
        : null,
    true,
  );
  if (ajan == 'kendi' && modeller.isEmpty) {
    return [
      AyarBolumu(
        baslik: tx('Model'),
        secili: null,
        secenekler: [
          (
            '',
            yukleniyor ? tx('Modeller yükleniyor…') : tx('Bağlı model yok'),
            yukleniyor
                ? null
                : tx('Ayarlar › Ajanlar › Kendi modelin sayfasından ekle.'),
            false,
          ),
        ],
        secildi: (_) {},
      ),
    ];
  }
  if (ajan == 'kendi') {
    final gruplar = <String, List<Map<String, dynamic>>>{};
    for (final m in modeller) {
      (gruplar[[
                '${m['grup'] ?? tx('Model')}',
                if (m['yerel'] == true) ?makine,
              ].join(' · ')] ??=
              [])
          .add(m);
    }
    final secili =
        model ??
        modeller.where((m) => m['varsayilan'] == true).firstOrNull?['id'];
    return [
      for (final MapEntry(:key, :value) in gruplar.entries)
        AyarBolumu(
          baslik: key,
          secili: secili as String?,
          secenekler: [for (final m in value) satir(m)],
          secildi: sec,
        ),
    ];
  }
  return [
    AyarBolumu(
      baslik: tx('Model'),
      secili: model ?? '',
      rozetler: {
        for (final m in modeller)
          if (m['varsayilan'] == true) m['id'] as String: tx('varsayılan'),
      },
      secenekler: [
        ('', tx('Varsayılan'), varsayilan, true),
        for (final m in modeller) satir(m),
      ],
      secildi: (v) => sec(v.isEmpty ? null : v),
    ),
  ];
}

/// Ayar panelinin bölümleri: model, düşünme gücü ve onay biçimi.
/// Boş değer ('') CLI'ın kendi varsayılanı demektir.
List<AyarBolumu> ajanAyarBolumleri({
  required Calisma calisma,
  required String ajan,
  required String? model,
  required String? effort,
  required String mod,
  required void Function(String? model) modelSec,
  required void Function(String? effort) effortSec,
  required void Function(String mod) modSec,
}) {
  final b = _ajanBilgisi(calisma, ajan, model);
  final varsayilanEffort = b.secili?['varsayilan_effort'] as String?;
  return [
    ...modelBolumleri(
      ajan: ajan,
      modeller: b.modeller,
      model: model,
      makine: calisma.profil == null ? null : calisma.profilAdi,
      yukleniyor: !calisma.modeller.containsKey(ajan),
      varsayilan: switch (ajan) {
        'claude' => tx('Claude ayarlarındaki model'),
        'agy' => tx('Antigravity ayarlarındaki model'),
        'opencode' => tx('OpenCode ayarlarındaki model'),
        'gemini' => tx('En yeni Gemini Flash'),
        _ => tx('Codex ayarlarındaki model'),
      },
      sec: modelSec,
    ),
    if (b.effortlar.isNotEmpty)
      AyarBolumu(
        baslik: tx('Düşünme gücü'),
        bicim: AyarBicimi.seviye,
        secili: effort ?? '',
        secenekler: [
          (
            '',
            tx('Varsayılan'),
            varsayilanEffort != null
                ? tx('Modelin varsayılanı kullanılır: {x}.', {
                    'x': effortAdi(calisma, varsayilanEffort),
                  })
                : tx('Modelin varsayılanı kullanılır.'),
            true,
          ),
          for (final e in b.effortlar)
            (e, effortAdi(calisma, e), _effortAciklamalari[e], true),
        ],
        secildi: (v) => effortSec(v.isEmpty ? null : v),
      ),
    AyarBolumu(
      baslik: tx('Onay biçimi'),
      secili: mod,
      simgeler: {for (final c in calismaBicimleri) c.$1: c.$4},
      secenekler: [for (final c in calismaBicimleri) (c.$1, c.$2, c.$3, true)],
      secildi: modSec,
    ),
  ];
}

({
  List<Map<String, dynamic>> modeller,
  Map<String, dynamic>? secili,
  List<String> effortlar,
})
_ajanBilgisi(Calisma calisma, String ajan, String? model) {
  var modeller = calisma.modeller[ajan] ?? const <Map<String, dynamic>>[];
  if (modeller.isEmpty) {
    calisma.modelleriYukle(ajan);
    modeller = _yedekModeller[ajan] ?? const [];
  }
  // 0.63.0 Gemini modelini OpenCode biçiminde ("google/…") saklıyordu.
  if (ajan == 'gemini' && model != null && model.startsWith('google/')) {
    model = model.substring(7);
  }
  final secili =
      modeller.where((m) => m['id'] == model).firstOrNull ??
      (model == null
          ? modeller.where((m) => m['varsayilan'] == true).firstOrNull
          : null);
  final effortlar =
      ((secili ?? modeller.firstOrNull)?['effortlar'] as List?)
          ?.cast<String>() ??
      (ajan == 'kendi' ? const <String>[] : _yedekEffort);
  return (modeller: modeller, secili: secili, effortlar: effortlar);
}

/// Model değişince, yeni modelin desteklemediği effort sıfırlanır.
String? uygunEffort(Calisma c, String ajan, String? model, String? effort) {
  if (effort == null) return null;
  final m = (c.modeller[ajan] ?? const [])
      .where((x) => x['id'] == model)
      .firstOrNull;
  final destek = (m?['effortlar'] as List?)?.cast<String>();
  return destek == null || destek.contains(effort) ? effort : null;
}

/// Çapraz inceleme seçimi: yazma kutusunun araç satırında, model çipinin
/// yanında. Kapalıyken yalnız simge; açıkken inceleyen ajan, model ve
/// düşünme gücü. Dokununca inceleme paneli açılır.
Widget incelemeCipi({
  required Calisma calisma,
  required Map<String, dynamic>? Function() ayar,
  required String yazan,
  required Future<void> Function(Map<String, dynamic>? yeni) degistir,
  Listenable? dinle,
  bool etkin = true,
}) => Builder(
  builder: (context) {
    final r = Theme.of(context).colorScheme;
    final a = ayar();
    void ac() => incelemePaneliAc(
      context,
      calisma: calisma,
      ayar: ayar,
      yazan: yazan,
      degistir: degistir,
      dinle: dinle,
    );
    if (a == null) {
      return AracDugmesi(
        ipucu: tx('Çapraz inceleme: kapalı'),
        onTap: etkin ? ac : null,
        renk: r.onSurfaceVariant,
        cocuklar: const [Icon(Icons.rate_review_outlined)],
      );
    }
    final ajan = a['ajan'] as String;
    final b = _ajanBilgisi(calisma, ajan, a['model'] as String?);
    final modelAdi = b.secili != null ? '${b.secili!['ad']}' : tx('Varsayılan');
    final effort =
        a['effort'] as String? ?? b.secili?['varsayilan_effort'] as String?;
    final sira = effort == null ? 0 : b.effortlar.indexOf(effort) + 1;
    final dar = MediaQuery.sizeOf(context).width < 420;
    return AracDugmesi(
      ipucu: a['bicim'] == 'rapor'
          ? tx('{ajan} inceliyor: {model} · yalnız rapor', {
              'ajan': ajanKisaAdi(ajan),
              'model': modelAdi,
            })
          : tx('{ajan} inceliyor: {model} · otomatik düzelt', {
              'ajan': ajanKisaAdi(ajan),
              'model': modelAdi,
            }),
      onTap: etkin ? ac : null,
      renk: r.primary,
      cocuklar: [
        const Icon(Icons.rate_review_outlined),
        const SizedBox(width: 6),
        AjanRozeti(ajan: ajan, boyut: 16),
        if (!dar) ...[
          const SizedBox(width: 6),
          Flexible(child: SiganYazi(modelAdi)),
        ],
        const SizedBox(width: 6),
        EforCubugu(seviye: seviyeCubugu(sira, b.effortlar.length + 1)),
      ],
    );
  },
);

/// [ajan]a yeni açılan incelemenin varsayılanı: diff okumak için bir alt sınıf
/// model (Claude'da Sonnet), orta düşünme, otomatik düzelt, 3 tur.
Map<String, dynamic> varsayilanInceleme(String ajan) => {
  'ajan': ajan,
  'model': ajan == 'claude' ? 'sonnet' : null,
  // Kendi modelinin düzeyi sunucusuna göre değişir.
  'effort': ajan == 'kendi' ? null : 'medium',
  'bicim': 'oto',
  'tur': 3,
};

Future<void> incelemePaneliAc(
  BuildContext context, {
  required Calisma calisma,
  required Map<String, dynamic>? Function() ayar,
  required String yazan,
  required Future<void> Function(Map<String, dynamic>? yeni) degistir,
  Listenable? dinle,
}) {
  bool kurulu(String ajan) =>
      calisma.ajanlar.isEmpty ||
      calisma.ajanlar.any(
        (x) =>
            x['ad'] == ajan &&
            x['kurulu'] != false &&
            (x['api'] != true || x['giris'] == true),
      );
  void yaz(Map<String, dynamic>? yeni) => degistir(yeni);
  return ayarPaneliAc(
    context,
    baslik: tx('Çapraz inceleme'),
    altBaslik: tx('Dosya değişen her turu başka bir ajan inceler'),
    onde: const Icon(Icons.rate_review_outlined, size: 28),
    dinle: Listenable.merge([calisma, ?dinle]),
    bolumler: () {
      final a = ayar();
      final ajan = a?['ajan'] as String?;
      return [
        AyarBolumu(
          baslik: tx('İnceleyen'),
          secili: ajan ?? '',
          secenekler: [
            ('', tx('Kapalı'), tx('Turlar incelenmez.'), true),
            for (final x in [
              'claude',
              'codex',
              'agy',
              'opencode',
              if (calisma.yetenek('gemini_ajan')) 'gemini',
              if (ajan == 'kendi' || kendiModelVar(calisma.ajanlar)) 'kendi',
            ])
              (
                x,
                ajanKisaAdi(x),
                x == yazan
                    ? tx('Aynı ajan ama ayrı, temiz bir oturum.')
                    : !kurulu(x)
                    ? (x == 'gemini'
                          ? tx('Gemini API anahtarı gerekli')
                          : tx('Kurulu değil'))
                    : switch (inceleyenHali(calisma.ajanlar, x, yazan: yazan)) {
                        InceleyenHali.girisYok => tx('Giriş yapılmamış'),
                        InceleyenHali.girisYenile => tx(
                          'Yeniden giriş gerekiyor',
                        ),
                        _ => null,
                      },
                kurulu(x),
              ),
          ],
          secildi: (v) {
            if (v.isEmpty) return yaz(null);
            if (v == ajan) return;
            yaz({
              ...varsayilanInceleme(v),
              if (a != null) 'bicim': a['bicim'],
              if (a != null) 'tur': a['tur'],
              if (a?['plan'] == true) 'plan': true,
            });
          },
        ),
        if (a != null && ajan != null) ...[
          for (final bolum in ajanAyarBolumleri(
            calisma: calisma,
            ajan: ajan,
            model: a['model'] as String?,
            effort: a['effort'] as String?,
            mod: 'otomatik',
            modelSec: (v) => yaz({
              ...a,
              'model': v,
              'effort': uygunEffort(calisma, ajan, v, a['effort'] as String?),
            }),
            effortSec: (v) => yaz({...a, 'effort': v}),
            modSec: (_) {},
          ))
            if (bolum.baslik != tx('Onay biçimi')) bolum,
          AyarBolumu(
            baslik: tx('Biçim'),
            secili: a['bicim'] as String? ?? 'oto',
            simgeler: const {
              'oto': Icons.autorenew_rounded,
              'rapor': Icons.description_outlined,
            },
            secenekler: [
              (
                'oto',
                tx('Otomatik düzelt'),
                tx(
                  'Önemli bulgular yazana gider, düzeltilir, yeniden incelenir.',
                ),
                true,
              ),
              (
                'rapor',
                tx('Yalnız rapor'),
                tx(
                  'Bulgular sohbette kart olarak kalır; ne yapılacağına sen karar verirsin.',
                ),
                true,
              ),
            ],
            secildi: (v) => yaz({...a, 'bicim': v}),
          ),
          AyarBolumu(
            baslik: tx('En fazla inceleme'),
            bicim: AyarBicimi.seviye,
            secili: '${a['tur'] ?? 3}',
            secenekler: [
              (
                '1',
                '1',
                tx('Tek inceleme; düzeltme yeniden incelenmez.'),
                true,
              ),
              ('2', '2', null, true),
              ('3', '3', tx('Çoğu iş için yeterli.'), true),
              ('5', '5', tx('Uzun işler; kota daha çok harcanır.'), true),
            ],
            secildi: (v) => yaz({...a, 'tur': int.parse(v)}),
          ),
          // Plan akışı açıksa: plan kipinde biten plan da (tek tur) eleştirilsin mi.
          if (calisma.yetenek('plan_akisi') && calisma.planAkisi)
            AyarBolumu(
              baslik: tx('Planlar'),
              secili: a['plan'] == true ? 'acik' : 'kapali',
              simgeler: const {
                'kapali': Icons.remove_circle_outline,
                'acik': Icons.fact_check_outlined,
              },
              secenekler: [
                (
                  'kapali',
                  tx('İncelenmez'),
                  tx('Yalnız dosya değişen turlar incelenir.'),
                  true,
                ),
                (
                  'acik',
                  tx('Planlar da incelenir'),
                  tx(
                    'Plan kipinde biten plan, uygulanmadan önce bir kez eleştirilir: '
                    'en çok 5 dayanaklı itiraz; yazan planı günceller.',
                  ),
                  true,
                ),
              ],
              secildi: (v) => yaz({...a, 'plan': v == 'acik'}),
            ),
        ],
      ];
    },
  );
}
