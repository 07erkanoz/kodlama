import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_recorder/flutter_recorder.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;
import 'package:url_launcher/url_launcher.dart';

import '../dil/dil.dart';
import '../servis/bildirim.dart';
import '../servis/kopru_istemci.dart';
import '../servis/ses_gunlugu.dart';
import '../servis/yankisiz_mikrofon.dart';
import 'soz_kesme.dart';

part 'gemini_ses.dart';

enum SesDurumu { kapali, baglaniyor, dinliyor, konusuyor, calisiyor }

/// Gemini sesinin ayarları. [genel]: köprü sesin kendi araçlarını biliyor;
/// [uzak]: köprü başka bir makinede; [dusunme]: '' (en hızlısı), 'low',
/// 'medium', 'high'; [hassas]: kısık ses de konuşma sayılır; [kesme]: Gemini
/// konuşurken de dinler, kendi sesi mikrofondan ayıklanır; [kulaklik]: ayıklama
/// gerekmez; [kazanc]: gelenden kaç kat yüksek çalınır.
class GeminiSesAyari {
  const GeminiSesAyari({
    this.genel = false,
    this.uzak = false,
    this.dusunme = '',
    this.hassas = false,
    this.kulaklik = false,
    this.kesme = false,
    this.kazanc = 1,
  });
  final bool genel, uzak, hassas, kulaklik, kesme;
  final String dusunme;
  final double kazanc;
}

/// Konuşmanın ekranda görünen bir satırı (kullanıcının dediği ya da sesin
/// cevabı); akarken uzar.
class SesSatiri {
  SesSatiri(this.kullanici, [this.metin = '']);
  final bool kullanici;
  String metin;
}

/// Codex ile sesli konuşma (Codex'in realtime sesi, WebRTC).
///
/// Ses doğrudan bu cihazla OpenAI arasında akar: köprü yalnızca bağlantı
/// teklifini (SDP) Codex'e iletir, yanıtını geri verir. Konuşma açık sohbetin
/// thread'ine bağlıdır: sesle istenen iş Codex'e devredilir, Codex aynı
/// projede çalışır; araçlar ve onaylar sohbette her zamanki gibi görünür.
/// Onaylar yalnızca dokunarak verilir.
class SesliKonusma extends ChangeNotifier {
  SesliKonusma(
    this.istemci,
    this.oturum, {
    required this.ajanCalisiyor,
    this.isVer,
    this.isiDurdur,
    this.bekleyenOnay,
    this.onayVer,
  }) {
    _abone = istemci.olaylar.listen((e) {
      if (e['oturum'] != oturum) return;
      if (e['ev'] == 'ses') {
        _olay(e);
      } else {
        _gemini?.oturumOlayi(e);
      }
    });
  }

  /// Gemini sesi için sohbetin kendisi: işi ajana ver, durdur, onayla.
  final Future<void> Function(String istek)? isVer;
  final Future<void> Function()? isiDurdur;
  final ({String rid})? Function()? bekleyenOnay;
  final Future<void> Function(String rid, String karar)? onayVer;

  /// Açık konuşmayı Gemini taşıyorsa (yoksa Codex).
  _GeminiSes? _gemini;
  bool get gemini => _gemini != null;

  /// Son Gemini oturumunun tutamağı, kapandığı an ve modeli: birazdan yeniden
  /// açılan konuşma onu sürdürür.
  (String, DateTime, String?)? _sonOturum;

  /// Araç sonucundan sonra bu kadar susan Gemini'den sürdürmesi istenir.
  @visibleForTesting
  static Duration oturumSessizligi = const Duration(seconds: 20);
  static Duration durtmeSuresi = const Duration(seconds: 6);

  void _bildir() => notifyListeners();

  final KopruIstemci istemci;
  final String oturum;

  /// Ajan şu an iş yapıyor mu (sessizlikte kapanmayı erteler).
  final bool Function() ajanCalisiyor;

  /// Bu kadar sessizlikten sonra (ajan çalışmıyorsa) konuşma kendiliğinden kapanır.
  static const sessizlikSiniri = Duration(seconds: 60);

  /// Codex'in yanıtı bazen yarım dakika gecikir; geç kalan bırakılıp bir kez
  /// daha istenir.
  static const yanitSabri = Duration(seconds: 25);

  SesDurumu durum = SesDurumu.kapali;
  String? hata;
  bool sessiz = false;
  final satirlar = <SesSatiri>[];

  StreamSubscription? _abone;
  RTCPeerConnection? _pc;
  RTCDataChannel? _kanal;
  MediaStream? _mikrofon;
  Completer<String>? _yanit;
  Timer? _saat;
  DateTime _sonEtkinlik = DateTime.now();
  SesSatiri? _duyulan, _soylenen;
  bool _kapaniyor = false;
  Timer? _olcer;
  bool _olcuyor = false;

  /// Duyulan sesin yüksekliği (0…1): konuşurken Codex'in, dinlerken
  /// kullanıcının. Görünümdeki figürü oynatır; WebRTC istatistiklerinden
  /// saniyede on kez okunur.
  final seviye = ValueNotifier<double>(0);

  bool get acik => durum != SesDurumu.kapali;

  /// Sesle istenen adresi bu cihazda açar. Android arka plandaki uygulamaya
  /// başka uygulama açtırmaz ama bunu söylemez: önce bakılır.
  static Future<bool> Function(String adres) adresAc = (adres) async {
    if (defaultTargetPlatform == TargetPlatform.android &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return false;
    }
    return launchUrl(Uri.parse(adres), mode: LaunchMode.externalApplication);
  };

  /// Çalan müziği yönetir (Android medya tuşları).
  static Future<void> Function(String komut) medyaTusu = Bildirim.medyaTusu;

  /// Denemeler: Gemini oturumu mikrofonsuz açılır, söz yazıyla verilir.
  @visibleForTesting
  static bool mikrofonsuz = false;

  @visibleForTesting
  void yaziylaSoyle(String metin) => _gemini?._soyle(metin);

  /// Herhangi bir sesli konuşma açık mı: arka plan servisi bunu izleyip
  /// mikrofon türüne geçer (ekran kilitlenince ses kesilmesin).
  static final herhangiAcik = ValueNotifier<bool>(false);

  @override
  void notifyListeners() {
    herhangiAcik.value = acik;
    super.notifyListeners();
  }

  void _ver(SesDurumu d) {
    if (durum == d) return;
    durum = d;
    notifyListeners();
  }

  /// [kaynak] 'gemini' ise Gemini Live ([geminiSes], [geminiModel]),
  /// yoksa Codex'in realtime sesi ([ses], [model]). [hazirla] sesten önce
  /// çalışır; döndürdüğü metin konuşmanın neden açılamadığıdır.
  Future<void> baslat({
    String? ses,
    String? dil,
    String? model,
    bool sesleOnay = false,
    String kaynak = 'codex',
    String? geminiSes,
    String? geminiModel,
    GeminiSesAyari Function()? geminiAyari,
    double kazanc = 1,
    Future<String?> Function()? hazirla,
  }) async {
    if (acik) return;
    hata = null;
    sessiz = false;
    satirlar.clear();
    _duyulan = _soylenen = null;
    _ver(SesDurumu.baglaniyor);
    if (hazirla != null) {
      String? engel;
      try {
        engel = await hazirla();
      } catch (e) {
        engel = '$e'.replaceFirst('Exception: ', '');
      }
      if (durum == SesDurumu.kapali) return; // bu arada kapatıldı
      if (engel != null) {
        hata = engel;
        await bitir();
        return;
      }
    }
    if (kaynak == 'gemini') {
      final g = _gemini = _GeminiSes(
        this,
        ses: geminiSes,
        dil: dil,
        model: geminiModel,
        sesleOnay: sesleOnay,
        ayar: geminiAyari?.call() ?? const GeminiSesAyari(),
      );
      try {
        await g.baslat();
      } catch (e) {
        final s = '$e';
        hata ??= s.contains('Permission') || s.contains('NotAllowed')
            ? tx('Mikrofon izni verilmedi.')
            : tx('Sesli konuşma açılamadı: {e}', {'e': s});
        await bitir();
      }
      return;
    }
    try {
      _mikrofon = await navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      });
      // WebRTC sesi telefon görüşmesi gibi ahizeye (kulaklık hoparlörü)
      // yönlendirir; Yankı telefon elde ya da masada konuşulduğu için ana
      // hoparlörden çalsın — kulaklık/Bluetooth takılıysa o tercih edilir.
      if (defaultTargetPlatform == TargetPlatform.android) {
        try {
          await Helper.setSpeakerphoneOnButPreferBluetooth();
        } catch (_) {}
      }
      for (var deneme = 1; ; deneme++) {
        final pc = _pc = await createPeerConnection({
          'sdpSemantics': 'unified-plan',
        });
        for (final t in _mikrofon!.getAudioTracks()) {
          await pc.addTrack(t, _mikrofon!);
        }
        if (kazanc != 1) {
          pc.onTrack = (e) {
            if (e.track.kind != 'audio') return;
            unawaited(Helper.setVolume(kazanc, e.track).catchError((_) {}));
          };
        }
        final kanal = _kanal = await pc.createDataChannel(
          'oai-events',
          RTCDataChannelInit(),
        );
        kanal.onMessage = _kanalOlayi;
        pc.onConnectionState = (c) {
          if (c == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
            _sonEtkinlik = DateTime.now();
            if (durum == SesDurumu.baglaniyor) _ver(SesDurumu.dinliyor);
          } else if (c == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
              c == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
            hata ??= tx('Ses bağlantısı koptu.');
            unawaited(bitir());
          }
        };
        final teklif = await pc.createOffer({'offerToReceiveAudio': true});
        await pc.setLocalDescription(teklif);
        _yanit = Completer<String>();
        await istemci.iste('ses_baslat', {
          'oturum': oturum,
          'sdp': teklif.sdp,
          'ses': ?ses,
          'dil': ?dil,
          'model': ?model,
          'sesle_onay': sesleOnay,
        });
        final String sdp;
        try {
          sdp = await _yanit!.future.timeout(
            deneme < 2 ? yanitSabri : const Duration(seconds: 60),
          );
        } on TimeoutException {
          if (deneme >= 2) rethrow;
          pc.onConnectionState = null;
          _pc = _kanal = null;
          unawaited(() async {
            try {
              await kanal.close();
              await pc.close();
            } catch (_) {}
          }());
          continue; // ses_baslat öncekini kendisi kapatır
        }
        await pc.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
        break;
      }
      _sonEtkinlik = DateTime.now();
      _saat = Timer.periodic(const Duration(seconds: 1), (_) => _tik());
      _olcer = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => unawaited(_olc()),
      );
    } catch (e) {
      hata ??= _acikla(e);
      await bitir();
    }
  }

  static String _acikla(Object e) {
    final s = '$e';
    if (e is TimeoutException) {
      return tx(
        'Codex sesi zamanında cevap vermedi. Biraz sonra yeniden dene.',
      );
    }
    if (s.contains('Permission') || s.contains('NotAllowed')) {
      return tx('Mikrofon izni verilmedi.');
    }
    if (s.contains('login') || s.contains('auth')) {
      return tx('Codex\'e giriş yapılmamış (Ayarlar › Ajanlar › Giriş yap).');
    }
    return tx('Sesli konuşma açılamadı: {e}', {'e': s});
  }

  void hatayiKapat() {
    hata = null;
    notifyListeners();
  }

  /// Mikrofonu kapat/aç (konuşma sürer, sen duyulmazsın).
  void sessizeAl() {
    sessiz = !sessiz;
    if (gemini) {
      notifyListeners();
      return;
    }
    for (final t in _mikrofon?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !sessiz;
    }
    notifyListeners();
  }

  /// Konuşmaya yazıyla bir şey ekle (ses okur, gerekirse işi devreder).
  Future<void> yaz(String metin) async {
    if (_gemini case final g?) return g.yaz(metin);
    await istemci.iste('ses_metin', {'oturum': oturum, 'metin': metin});
  }

  Future<void> bitir() async {
    if (_kapaniyor) return;
    _kapaniyor = true;
    if (_gemini case final g?) {
      _gemini = null;
      try {
        await g.kapat();
      } catch (_) {}
      seviye.value = 0;
      _kapaniyor = false;
      _ver(SesDurumu.kapali);
      notifyListeners();
      return;
    }
    final pc = _pc, kanal = _kanal, mik = _mikrofon;
    _pc = _kanal = null;
    _mikrofon = null;
    _saat?.cancel();
    _saat = null;
    _olcer?.cancel();
    _olcer = null;
    seviye.value = 0;
    pc?.onConnectionState = null;
    if (_yanit case final y? when !y.isCompleted) {
      y.completeError(StateError('durduruldu'));
      y.future.ignore();
    }
    try {
      await istemci.iste('ses_bitir', {'oturum': oturum});
    } catch (_) {}
    try {
      await kanal?.close();
      for (final t in mik?.getTracks() ?? const <MediaStreamTrack>[]) {
        await t.stop();
      }
      await mik?.dispose();
      await pc?.close();
    } catch (_) {}
    _duyulan = _soylenen = null;
    _kapaniyor = false;
    _ver(SesDurumu.kapali);
    notifyListeners();
  }

  Future<void> _olc() async {
    final pc = _pc;
    if (pc == null || _olcuyor) return;
    _olcuyor = true;
    try {
      double gelen = 0, giden = 0;
      for (final r in await pc.getStats()) {
        final v = r.values;
        if (v['kind'] != 'audio') continue;
        final l = (v['audioLevel'] as num?)?.toDouble();
        if (l == null) continue;
        if (r.type == 'inbound-rtp') gelen = l;
        if (r.type == 'media-source') giden = l;
      }
      final l = durum == SesDurumu.konusuyor
          ? gelen
          : (sessiz ? 0.0 : giden).clamp(0.0, 1.0).toDouble();
      // audioLevel doğrusal genlik; konuşma çoğunlukla .02-.3 arası.
      final hedef = (l <= 0 ? 0.0 : (math.sqrt(l) * 1.4)).clamp(0.0, 1.0);
      seviye.value = seviye.value * .4 + hedef * .6;
    } catch (_) {
      // bazı cihazlarda istatistik yok: figür yalnız durumla oynar
    } finally {
      _olcuyor = false;
    }
  }

  @override
  void dispose() {
    _abone?.cancel();
    herhangiAcik.value = false;
    unawaited(bitir());
    super.dispose();
  }

  void _tik() {
    if (_pc == null) return;
    final sessizlik = DateTime.now().difference(_sonEtkinlik);
    // Sonu gelmeyen bir satır birkaç saniye sonra söylenmiş sayılır.
    if (sessizlik > const Duration(seconds: 4)) _duyulan = _soylenen = null;
    final calisiyor = ajanCalisiyor();
    if (calisiyor) _sonEtkinlik = DateTime.now();
    if (!calisiyor && sessizlik > sessizlikSiniri) {
      satirlar.add(SesSatiri(false, tx('(Sessizlik uzadı, konuşma kapandı.)')));
      unawaited(bitir());
      return;
    }
    if (durum == SesDurumu.baglaniyor) return;
    _ver(
      calisiyor
          ? SesDurumu.calisiyor
          : _soylenen != null
          ? SesDurumu.konusuyor
          : SesDurumu.dinliyor,
    );
  }

  void _olay(Map<String, dynamic> e) {
    switch (e['tur']) {
      case 'sdp':
        if (_yanit case final y? when !y.isCompleted) {
          y.complete(e['sdp'] as String? ?? '');
        }
      case 'hata':
        hata = tx('Ses: {m}', {'m': e['metin'] ?? ''});
        if (_yanit case final y? when !y.isCompleted) {
          y.completeError(StateError(hata!));
        } else {
          notifyListeners();
        }
      case 'bilgi':
        satirlar.add(SesSatiri(false, '(${e['metin'] ?? ''})'));
        notifyListeners();
      case 'kapandi':
        // Biz kapatmadık (Codex ya da köprü kapattı): nedeni ekranda kalsın,
        // konuşma sessizce kaybolmasın.
        if (_pc != null && _yanit?.isCompleted != false) {
          final neden = (e['neden'] as String? ?? '').trim();
          hata ??= neden.isEmpty
              ? tx('Sesli konuşma karşı taraftan kapandı.')
              : tx('Sesli konuşma karşı taraftan kapandı ({neden}).', {
                  'neden': neden,
                });
          unawaited(bitir());
        }
      case 'parca':
        _sonEtkinlik = DateTime.now();
        final metin = e['metin'] as String? ?? '';
        if (e['rol'] == 'user') {
          (_duyulan ??= _satir(true)).metin += metin;
          _soylenen = null;
        } else {
          (_soylenen ??= _satir(false)).metin += metin;
          _duyulan = null;
          if (durum == SesDurumu.dinliyor) durum = SesDurumu.konusuyor;
        }
        notifyListeners();
      case 'bitti':
        _sonEtkinlik = DateTime.now();
        final metin = (e['metin'] as String? ?? '').trim();
        if (e['rol'] == 'user') {
          if (metin.isNotEmpty) (_duyulan ?? _satir(true)).metin = metin;
          _duyulan = null;
          if (durdurmaSozu(metin)) {
            unawaited(bitir());
            return;
          }
        } else {
          if (metin.isNotEmpty) (_soylenen ?? _satir(false)).metin = metin;
          _soylenen = null;
        }
        notifyListeners();
    }
  }

  SesSatiri _satir(bool kullanici) {
    final s = SesSatiri(kullanici);
    satirlar.add(s);
    if (satirlar.length > 40) satirlar.removeAt(0);
    return s;
  }

  void _kanalOlayi(RTCDataChannelMessage m) {
    // Kullanıcı söze girdi: ses susar, söylenen satır kapanır.
    if (m.text.contains('input_audio_buffer.speech_started')) {
      _soylenen = null;
      _sonEtkinlik = DateTime.now();
      notifyListeners();
    }
  }
}

/// "Kapat", "yeter", "görüşürüz" gibi kısa bir söz konuşmayı bitirir.
///
/// Sözün tamamı kapatma kelimeleri ve dolgu kelimelerinden oluşmalı: "iş
/// bitti mi", "sunucu durdu mu", "dosyayı kapat", "bir dakika dur" gibi
/// ajana söylenen sözler konuşmayı kapatmaz.
bool durdurmaSozu(String soz) {
  final kelimeler = soz
      .replaceAll('İ', 'i')
      .replaceAll('I', 'ı')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-zçğıöşü\s]'), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (kelimeler.isEmpty || kelimeler.length > 6) return false;
  const kapatma = {
    'kapat', 'kapa', 'kapatabilirsin', 'kapatalım', 'kapatır', //
    'sus', 'susabilirsin', 'yeter',
    'dur', 'bitir', 'bitirelim', 'bitirebilirsin', 'bitirir',
    'görüşürüz', 'görüşmek', 'hoşçakal', 'hoşça',
    // İngilizce
    'stop', 'bye', 'goodbye', 'enough', 'quit', 'hang',
  };
  const dolgu = {
    'tamam', 'artık', 'lütfen', 'şimdi', 'hadi', 'haydi', 'peki', 'ok', //
    'okey', 'evet', 'konuşmayı', 'sohbeti', 'sesi', 'bu', 'kadar', 've',
    'teşekkürler', 'teşekkür', 'ederim', 'sağol', 'sağ', 'ol', 'kal',
    'üzere', 'mısın', 'misin',
    // İngilizce
    'okay', 'please', 'now', 'thanks', 'thank', 'you', 'that', 's', 'is',
    'all', 'up', 'the', 'conversation', 'call', 'good', 'alright', 'for',
    'today', 'talking', 'can', 'could', 'we',
  };
  return kelimeler.any(kapatma.contains) &&
      kelimeler.every((k) => kapatma.contains(k) || dolgu.contains(k));
}

/// Codex'in realtime v3 sesleri (Codex'in hata iletisinden; v3 dışındaki eski
/// sesler — coral, cedar, ash… — bu protokolde reddedilir). OpenAI bu yeni
/// seslerin cinsiyetini yayımlamadı; yalnız bilineni yazılı, gerisi denenerek
/// seçilmeli.
const codexSesleri = <(String, String)>[
  ('marin', 'kadın'),
  ('arbor', ''),
  ('aube', ''),
  ('breeze', ''),
  ('bubbie', ''),
  ('cove', ''),
  ('ember', ''),
  ('haetsal', ''),
  ('hanul', ''),
  ('himari', ''),
  ('juniper', ''),
  ('leher', ''),
  ('maple', ''),
  ('miko', ''),
  ('neer', ''),
  ('porto', ''),
  ('rindo', ''),
  ('rio', ''),
  ('rivage', ''),
  ('selva', ''),
  ('sol', ''),
  ('sonna', ''),
  ('spruce', ''),
  ('tinta', ''),
  ('vale', ''),
  ('viola', ''),
];

/// Kayıtlı ses bu listede yoksa (eski sürümden kalma) Codex'in varsayılanı.
String? gecerliSes(String ses) =>
    codexSesleri.any((v) => v.$1 == ses) ? ses : null;
