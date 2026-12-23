part of 'sesli_konusma.dart';

/// Gemini Live ile sesli konuşma: Codex sesinin ücretsiz katmanı olan seçeneği.
///
/// Mikrofon açıkken ses cihazda kalır; küçük bir model (Silero, 0,6 MB)
/// yalnız birinin konuşmaya başlayıp başlamadığını söyler. Konuşma duyulunca
/// köprüden bir kerelik jeton alınır, Gemini'ye bağlanılır ve hemen öncesi de
/// dahil ses gider. Sessizlik uzayınca bağlantı kapanır: Live her turda bütün
/// geçmişi yeniden sayar, kısa oturumlar ucuzdur.
///
/// Birkaç adımlık ekran işlerini Gemini köprünün ekran araçlarıyla hemen
/// yapar; ötekileri "ise_ver" ile sohbetin ajanına verir. Ajanın
/// turu bitince sonucu, onay beklerse ne beklediği Gemini'ye yazıyla
/// bildirilir ve o söyler (bağlantı kapandıysa yeniden açılır).
class _GeminiSes {
  _GeminiSes(this.k, {this.ses, this.dil, this.model, this.sesleOnay = false});

  final SesliKonusma k;
  final String? ses, dil, model;
  final bool sesleOnay;

  static const girisHizi = 16000, cikisHizi = 24000;

  /// Konuşma yokken bağlantı bu kadar sonra kapanır.
  static const oturumSessizligi = Duration(seconds: 20);

  WebSocket? _ws;
  Completer<void>? _hazir;
  bool _aciliyor = false;
  final _bekleyenSes = <Uint8List>[];
  final _bekleyenMetin = <String>[];

  StreamSubscription<AudioDataContainer>? _mik;
  final _hoparlor = _Hoparlor();
  _KonusmaKapisi? _kapi;
  bool _duyuyor = false;
  bool _akiyor = false;
  DateTime _sonKonusma = DateTime.now();

  /// Konuşma bittikten sonra bu kadar sessizlik daha gider.
  static const _kuyruk = Duration(milliseconds: 1500);

  Timer? _saat;
  DateTime _sonEtkinlik = DateTime.now();
  SesSatiri? _duyulan, _soylenen;

  /// Ajana verilmiş, sonucu beklenen iş var mı; ajan meşgulken gelenler sırada.
  bool _isBekleniyor = false;
  final _sira = <String>[];
  String _sonMetin = '';
  bool _kapandi = false;

  bool get _bagli => _ws != null && (_hazir?.isCompleted ?? false);

  Future<void> baslat() async {
    k._ver(SesDurumu.baglaniyor);
    if (SesliKonusma.mikrofonsuz) {
      k._ver(SesDurumu.dinliyor);
      return;
    }
    // Mikrofon izni: flutter_recorder kendisi istemez. WebRTC'yle istenmez:
    // WebRTC Android'i görüşme kipine alır, Gemini'nin sesi ahizeden çıkar.
    if (defaultTargetPlatform == TargetPlatform.android &&
        !await Bildirim.mikrofonIzni()) {
      throw StateError('NotAllowed');
    }
    // Önceden açılmış bir Codex sesi Android'i görüşme kipinde bıraktıysa ses
    // yine ana hoparlörden (kulaklık/Bluetooth takılıysa ondan) çıksın.
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        await Helper.setSpeakerphoneOnButPreferBluetooth();
      } catch (_) {}
    }
    _kapi = await _KonusmaKapisi.ac();
    await _Hoparlor.hazirla();
    final kayit = Recorder.instance;
    await kayit.init(
      format: PCMFormat.s16le,
      sampleRate: girisHizi,
      channels: RecorderChannels.mono,
    );
    kayit.start();
    _mik = kayit.uint8ListStream.listen(
      (d) => _mikrofon(Uint8List.fromList(d.rawData)),
    );
    kayit.startStreamingData();
    _sonEtkinlik = DateTime.now();
    _saat = Timer.periodic(const Duration(seconds: 1), (_) => _tik());
    k._ver(SesDurumu.dinliyor);
  }

  Future<void> kapat() async {
    _kapandi = true;
    _saat?.cancel();
    _saat = null;
    await _mik?.cancel();
    _mik = null;
    try {
      final kayit = Recorder.instance;
      if (kayit.isDeviceInitialized()) {
        kayit.stopStreamingData();
        kayit.deinit();
      }
    } catch (_) {}
    await _hoparlor.sustur();
    _oturumuKapat();
    _kapi?.birak();
    _kapi = null;
  }

  // --- mikrofon

  void _mikrofon(Uint8List pcm) {
    if (_kapandi) return;
    // Gemini konuşurken mikrofon gitmez: hoparlörden çıkan ses kendisine
    // soru sanılmasın (yankı giderme her cihazda yok).
    if (k.sessiz || _hoparlor.caliyor) {
      if (k.durum != SesDurumu.konusuyor) k.seviye.value = 0;
      return;
    }
    if (k.durum == SesDurumu.dinliyor) {
      k.seviye.value = k.seviye.value * .4 + _pcmSeviye(pcm) * .6;
    }
    final kapi = _kapi;
    final baslayan = kapi?.al(pcm);
    _duyuyor = kapi?.duyuyor ?? true;
    if (_duyuyor) {
      _sonKonusma = _sonEtkinlik = DateTime.now();
    }
    if (_bagli) {
      // Yalnız konuşma (ve ardından Gemini'nin sözün bittiğini anlayacağı
      // kadar sessizlik) gider; susunca akış duraklatılır.
      if (baslayan != null) {
        baslayan.forEach(_sesGonder);
        _akiyor = true;
      } else if (_duyuyor || DateTime.now().difference(_sonKonusma) < _kuyruk) {
        _sesGonder(pcm);
        _akiyor = true;
      } else if (_akiyor) {
        _akiyor = false;
        _yolla({
          'realtimeInput': {'audioStreamEnd': true},
        });
      }
    } else if (_ws != null || _aciliyor) {
      _bekleyenSes.add(pcm);
    } else if (baslayan != null || kapi == null) {
      _bekleyenSes
        ..clear()
        ..addAll(baslayan ?? [pcm]);
      unawaited(_oturumAc());
    }
  }

  void _sesGonder(Uint8List pcm) => _yolla({
    'realtimeInput': {
      'audio': {
        'data': base64Encode(pcm),
        'mimeType': 'audio/pcm;rate=$girisHizi',
      },
    },
  });

  // --- Gemini bağlantısı

  Future<void> _oturumAc() async {
    if (_aciliyor || _ws != null || _kapandi) return;
    _aciliyor = true;
    final onceki = k.durum;
    k._ver(SesDurumu.baglaniyor);
    try {
      final r = await k.istemci.iste('gemini_jeton', {
        'oturum': k.oturum,
        'ses': ?ses,
        'dil': ?dil,
        'model': ?model,
        'sesle_onay': sesleOnay,
        'dogrudan': true,
      });
      final adres =
          '${r['adres']}?access_token='
          '${Uri.encodeQueryComponent('${r['jeton']}')}';
      final ws = await WebSocket.connect(adres);
      if (_kapandi) {
        await ws.close(1000);
        return;
      }
      _ws = ws;
      _hazir = Completer<void>();
      ws.listen(
        (m) => _gelen(m),
        onDone: () => _koptu(ws),
        onError: (_) => _koptu(ws),
        cancelOnError: true,
      );
      // Bütün ayar jetonda kilitli; ilk ileti yine de setup olmalı.
      _yolla({
        'setup': {'model': 'models/${r['model']}'},
      });
      await _hazir!.future.timeout(const Duration(seconds: 15));
      for (final p in _bekleyenSes) {
        _sesGonder(p);
      }
      _bekleyenSes.clear();
      _akiyor = true;
      for (final m in List.of(_bekleyenMetin)) {
        _metinYolla(m);
      }
      _bekleyenMetin.clear();
      _sonEtkinlik = DateTime.now();
      if (k.durum == SesDurumu.baglaniyor) {
        k._ver(
          onceki == SesDurumu.calisiyor
              ? SesDurumu.calisiyor
              : SesDurumu.dinliyor,
        );
      }
    } catch (e) {
      _bekleyenSes.clear();
      _oturumuKapat();
      k.hata = _acikla(e);
      k._ver(SesDurumu.dinliyor);
      k._bildir();
    } finally {
      _aciliyor = false;
    }
  }

  static String _acikla(Object e) {
    final s = '$e'.replaceFirst('Exception: ', '');
    if (e is TimeoutException) {
      return tx('Gemini zamanında cevap vermedi. Biraz sonra yeniden dene.');
    }
    return tx('Gemini sesi açılamadı: {e}', {'e': s});
  }

  void _koptu(WebSocket ws) {
    if (!identical(ws, _ws)) return;
    final kod = ws.closeCode;
    final neden = (ws.closeReason ?? '').trim();
    _ws = null;
    if (_hazir case final h? when !h.isCompleted) {
      h.completeError(
        StateError(
          neden.isEmpty ? tx('bağlantı kapandı ({k})', {'k': kod}) : neden,
        ),
      );
      h.future.ignore();
    }
    _hazir = null;
    unawaited(_hoparlor.bitir());
    _duyulan = _soylenen = null;
    if (!_kapandi && k.durum == SesDurumu.konusuyor) {
      k._ver(SesDurumu.dinliyor);
    }
    // 1000: biz kapattık; 1008/1011 gibi kodlar beklenmedik: ekranda görünsün.
    if (!_kapandi &&
        kod != null &&
        kod != 1000 &&
        kod != 1005 &&
        neden.isNotEmpty) {
      k.satirlar.add(SesSatiri(false, '(${tx('Gemini')}: $neden)'));
      k._bildir();
    }
  }

  void _oturumuKapat() {
    final ws = _ws;
    _ws = null;
    _hazir = null;
    if (ws != null) unawaited(ws.close(1000));
    _kapi?.sifirla();
  }

  void _yolla(Map<String, Object?> m) {
    try {
      _ws?.add(jsonEncode(m));
    } catch (_) {}
  }

  void _gelen(dynamic ham) {
    final Map<String, dynamic> m;
    try {
      m = (jsonDecode(
        ham is String ? ham : utf8.decode(ham as List<int>),
      ) as Map).cast<String, dynamic>();
    } catch (_) {
      return;
    }
    if (m.containsKey('setupComplete')) {
      if (_hazir case final h? when !h.isCompleted) h.complete();
      return;
    }
    if (m['serverContent'] case final Map sc) {
      _icerik(sc.cast<String, dynamic>());
    }
    if (m['toolCall'] case final Map tc) {
      for (final c in (tc['functionCalls'] as List? ?? const [])) {
        if (c is Map) unawaited(_arac(c.cast<String, dynamic>()));
      }
    }
    if (m.containsKey('goAway')) {
      // Bağlantı birazdan kapanacak: bu tur bitince kendimiz kapatırız.
      _sonEtkinlik = DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  void _icerik(Map<String, dynamic> sc) {
    _sonEtkinlik = DateTime.now();
    if (sc['inputTranscription'] case {'text': final String t}) {
      (_duyulan ??= k._satir(true)).metin += t;
      _soylenen = null;
      k._bildir();
    }
    if (sc['modelTurn'] case {'parts': final List parcalar}) {
      for (final p in parcalar) {
        if (p case {'inlineData': {'data': final String veri}}) {
          _hoparlor.yaz(base64Decode(veri));
          k.seviye.value = _hoparlor.seviye;
          if (k.durum != SesDurumu.konusuyor) k._ver(SesDurumu.konusuyor);
        }
      }
      _kullaniciSozuBitti();
    }
    if (sc['outputTranscription'] case {'text': final String t}) {
      _kullaniciSozuBitti();
      (_soylenen ??= k._satir(false)).metin += t;
      k._bildir();
    }
    if (sc['interrupted'] == true) {
      unawaited(_hoparlor.sustur());
    }
    if (sc['turnComplete'] == true) {
      _kullaniciSozuBitti();
      unawaited(_hoparlor.bitir());
      _soylenen = null;
      if (k.durum == SesDurumu.konusuyor) {
        k._ver(_ajanCalisiyor ? SesDurumu.calisiyor : SesDurumu.dinliyor);
      }
      k._bildir();
    }
  }

  /// Kullanıcının sözü bitti: "kapat", "yeter" gibiyse konuşma burada kapanır.
  void _kullaniciSozuBitti() {
    final d = _duyulan;
    if (d == null) return;
    _duyulan = null;
    d.metin = d.metin.trim();
    if (durdurmaSozu(d.metin)) unawaited(k.bitir());
  }

  bool get _ajanCalisiyor =>
      k.ajanCalisiyor() || _isBekleniyor || _dogrudan > 0;

  /// Süren doğrudan ekran aracı (uygulama aç, tıkla, yaz) sayısı.
  int _dogrudan = 0;

  /// Süren ekran aracı kullanıcının onayına takılınca tamamlanır.
  Completer<String>? _onayaTakildi;

  /// Kısa ekran işini köprüde hemen yapar: ajana gidip gelinmez. Pencere
  /// öğelerini vermiyorsa ekranın görüntüsü Gemini'ye de gider.
  Future<Map<String, Object?>> _ekranAraci(
    String ad,
    Map<String, dynamic> args,
  ) async {
    _dogrudan++;
    k._ver(SesDurumu.calisiyor);
    // Araç yanıtı beklenirken Gemini konuşamaz: onay gerekirse yanıt hemen
    // döner (onayı söylesin), işin sonucu sonra bildirilir.
    final takildi = _onayaTakildi = Completer<String>();
    final is_ = _ekranIsi(ad, args);
    final ilk = await Future.any<Object>([
      is_.then<Object>((r) => r, onError: (Object e) => (e,)),
      takildi.future,
    ]);
    if (ilk is String) {
      unawaited(
        is_.then(
          (r) => _soyle(
            tx('[Atölye] Onaydan sonra ekran işinin sonucu: {m}', {
              'm': _kisalt('${r['sonuc']}', 4000),
            }),
          ),
          onError: (Object e) => _soyle(
            tx('[Atölye] Ekran işi yapılamadı, kullanıcıya söyle: {e}', {
              'e': _kisalt('$e', 400),
            }),
          ),
        ),
      );
      return {
        'sonuc': tx(
          'Henüz yapılmadı: kullanıcının onayı bekleniyor ({o}). Kısaca söyle; '
          'sonuç ayrıca bildirilecek, aracı yeniden çağırma.',
          {'o': ilk},
        ),
      };
    }
    if (ilk case (final Object e,)) throw e;
    return ilk as Map<String, Object?>;
  }

  Future<Map<String, Object?>> _ekranIsi(
    String ad,
    Map<String, dynamic> args,
  ) async {
    try {
      final r = await k.istemci.iste('ses_araci', {
        'oturum': k.oturum,
        'ad': ad,
        'args': args,
      });
      if (r['veri'] case final String veri) {
        _yolla({
          'realtimeInput': {
            'video': {'data': veri, 'mimeType': r['tur'] ?? 'image/jpeg'},
          },
        });
      }
      return {'sonuc': r['metin'] ?? ''};
    } finally {
      _dogrudan--;
      _sonEtkinlik = DateTime.now();
      if (!_ajanCalisiyor && k.durum == SesDurumu.calisiyor) {
        k._ver(SesDurumu.dinliyor);
      }
    }
  }

  // --- araçlar

  Future<void> _arac(Map<String, dynamic> c) async {
    final ad = '${c['name']}';
    final args = (c['args'] as Map?)?.cast<String, dynamic>() ?? const {};
    Map<String, Object?> sonuc;
    var sessiz = true;
    try {
      switch (ad) {
        case 'ise_ver':
          final istek = '${args['istek'] ?? ''}'.trim();
          if (istek.isEmpty) throw StateError(tx('istek boş'));
          if (k.ajanCalisiyor() || _isBekleniyor) {
            _sira.add(istek);
            sonuc = {
              'sonuc': tx('Ajan önceki işi yapıyor; bu iş sıraya alındı.'),
            };
            sessiz = false;
          } else {
            await _isVer(istek);
            sonuc = {'sonuc': tx('İş ajana verildi; bitince bildirilecek.')};
          }
        case 'durdur':
          _sira.clear();
          await k.isiDurdur?.call();
          sonuc = {'sonuc': tx('Durduruldu.')};
        case 'onay_ver':
          final karar = '${args['karar'] ?? ''}';
          final o = k.bekleyenOnay?.call();
          if (o == null) {
            sonuc = {'hata': tx('Bekleyen onay yok.')};
            sessiz = false;
          } else if (!const {'izin', 'hep', 'red'}.contains(karar)) {
            sonuc = {'hata': tx('Karar izin, hep ya da red olmalı.')};
            sessiz = false;
          } else {
            await k.onayVer!(o.rid, karar);
            sonuc = {'sonuc': tx('Onay iletildi.')};
          }
        case 'uygulama_ac' || 'ekrana_bak' || 'ekran_adimlari':
          sonuc = await _ekranAraci(ad, args);
          sessiz = false; // sonuca göre sürdürsün ya da söylesin
        default:
          sonuc = {
            'hata': tx('bilinmeyen araç: {ad}', {'ad': ad}),
          };
          sessiz = false;
      }
    } catch (e) {
      final h = '$e'.replaceFirst('Exception: ', '');
      sonuc = {'hata': h};
      sessiz = false;
      // Gemini söylemese de neden yapılamadığı ekranda dursun.
      k.satirlar.add(
        SesSatiri(false, '(${tx('Yapılamadı: {e}', {'e': _kisalt(h, 300)})})'),
      );
      k._bildir();
    }
    _yolla({
      'toolResponse': {
        'functionResponses': [
          {
            'id': c['id'],
            'name': ad,
            'response': sonuc,
            'scheduling': sessiz ? 'SILENT' : 'WHEN_IDLE',
          },
        ],
      },
    });
  }

  Future<void> _isVer(String istek) async {
    final ver = k.isVer;
    if (ver == null) throw StateError(tx('Bu sohbete sesle iş verilemiyor.'));
    _sonMetin = '';
    _isBekleniyor = true;
    try {
      await ver(istek);
    } catch (_) {
      _isBekleniyor = false;
      rethrow;
    }
    k._ver(SesDurumu.calisiyor);
  }

  // --- sohbetin olayları

  void oturumOlayi(Map<String, dynamic> e) {
    switch (e['ev']) {
      case 'metin':
        final m = (e['metin'] as String? ?? '').trim();
        if (m.isNotEmpty) _sonMetin = m;
      case 'onay':
        if (!_ajanCalisiyor) return;
        if (_onayaTakildi case final t? when _dogrudan > 0 && !t.isCompleted) {
          t.complete(_kisalt('${e['ozet'] ?? ''}', 200));
          return;
        }
        _soyle(
          tx('[Atölye] Onay bekliyor: {a} — {o}. Kullanıcıya kısaca söyle.', {
            'a': e['arac'] ?? '?',
            'o': _kisalt('${e['ozet'] ?? ''}', 200),
          }),
        );
      case 'bitti':
        if (!_isBekleniyor) return;
        _isBekleniyor = false;
        final hata = (e['hata'] as String? ?? '').trim();
        _soyle(
          hata.isNotEmpty
              ? tx(
                  '[Atölye] İş TAMAMLANMADI, hatayla durdu. Kullanıcıya hatayı '
                  'söyle, yapıldı deme: {h}',
                  {'h': _kisalt(hata, 400)},
                )
              : tx(
                  '[Atölye] İş bitti. Ajanın son mesajı (kullanıcıya iki üç '
                  'cümleyle özetle): {m}',
                  {'m': _kisalt(_sonMetin.isEmpty ? '-' : _sonMetin, 2000)},
                ),
        );
        if (_sira.isNotEmpty) {
          final sonraki = _sira.removeAt(0);
          unawaited(
            Future<void>.delayed(const Duration(seconds: 1), () async {
              try {
                await _isVer(sonraki);
              } catch (e) {
                _soyle(tx('[Atölye] Sıradaki iş verilemedi: {e}', {'e': e}));
              }
            }),
          );
        } else if (k.durum == SesDurumu.calisiyor) {
          k._ver(SesDurumu.dinliyor);
        }
    }
  }

  /// Gemini'ye yazıyla bir şey bildir; o söyler. Bağlı değilse bağlanır.
  void _soyle(String metin) {
    _sonEtkinlik = DateTime.now();
    if (_bagli) {
      _metinYolla(metin);
    } else {
      _bekleyenMetin.add(metin);
      unawaited(_oturumAc());
    }
  }

  /// Kullanıcının yazdığı (sesli konuşma açıkken yazı kutusundan).
  void yaz(String metin) => _soyle(metin);

  void _metinYolla(String metin) => _yolla({
    'clientContent': {
      'turns': [
        {
          'role': 'user',
          'parts': [
            {'text': metin},
          ],
        },
      ],
      'turnComplete': true,
    },
  });

  static String _kisalt(String s, int n) =>
      s.length <= n ? s : '${s.substring(0, n)}…';

  // --- zaman

  void _tik() {
    if (_kapandi) return;
    final simdi = DateTime.now();
    final calisiyor = _ajanCalisiyor;
    if (calisiyor || _hoparlor.caliyor) _sonEtkinlik = simdi;
    // Konuşma yokken Gemini bağlantısı kapanır (mikrofon dinlemeyi sürdürür).
    if (_ws != null &&
        !_aciliyor &&
        !_hoparlor.caliyor &&
        simdi.difference(_sonKonusma) > oturumSessizligi &&
        simdi.difference(_sonEtkinlik) > oturumSessizligi) {
      _oturumuKapat();
    }
    if (!calisiyor &&
        _ws == null &&
        !_aciliyor &&
        simdi.difference(_sonKonusma) > SesliKonusma.sessizlikSiniri &&
        simdi.difference(_sonEtkinlik) > SesliKonusma.sessizlikSiniri) {
      k.satirlar.add(
        SesSatiri(false, tx('(Sessizlik uzadı, konuşma kapandı.)')),
      );
      unawaited(k.bitir());
      return;
    }
    if (k.durum == SesDurumu.baglaniyor) return;
    final yeni = _hoparlor.caliyor
        ? SesDurumu.konusuyor
        : calisiyor
        ? SesDurumu.calisiyor
        : SesDurumu.dinliyor;
    if (yeni != SesDurumu.konusuyor) k.seviye.value *= .5;
    k._ver(yeni);
  }
}

/// Gemini'nin sesi: tur başına bir arabellek akışı, parçalar geldikçe beslenir.
class _Hoparlor {
  AudioSource? _kaynak;
  SoundHandle? _tutamak;
  bool _bitti = false;
  double seviye = 0;

  static Future<void> hazirla() async {
    final s = SoLoud.instance;
    if (!s.isInitialized) await s.init(channels: Channels.mono);
  }

  bool get caliyor {
    final h = _tutamak;
    try {
      return h != null && SoLoud.instance.getIsValidVoiceHandle(h);
    } catch (_) {
      return false;
    }
  }

  void yaz(Uint8List pcm) {
    final s = SoLoud.instance;
    if (!s.isInitialized) return;
    if (_kaynak == null || _bitti) {
      _kaynak = s.setBufferStream(
        maxBufferSizeDuration: const Duration(minutes: 5),
        bufferingType: BufferingType.released,
        bufferingTimeNeeds: 0.3,
        sampleRate: _GeminiSes.cikisHizi,
        channels: Channels.mono,
        format: BufferType.s16le,
        autoDispose: true,
      );
      _bitti = false;
      _tutamak = s.play(_kaynak!);
    }
    s.addAudioDataStream(_kaynak!, pcm);
    seviye = _pcmSeviye(pcm);
  }

  /// Tur bitti: kalan çalınır, akış kapanır.
  Future<void> bitir() async {
    final k = _kaynak;
    if (k != null && !_bitti) {
      try {
        SoLoud.instance.setDataIsEnded(k);
      } catch (_) {}
      _bitti = true;
    }
    seviye = 0;
  }

  /// Söze girildi ya da konuşma kapandı: hemen sus.
  Future<void> sustur() async {
    final h = _tutamak, k = _kaynak;
    _tutamak = null;
    _kaynak = null;
    _bitti = false;
    seviye = 0;
    try {
      if (h != null) await SoLoud.instance.stop(h);
      if (k != null) await SoLoud.instance.disposeSource(k);
    } catch (_) {}
  }
}

/// Konuşma başladı mı: Silero (sherpa-onnx), olmazsa ses yüksekliği.
/// Konuşma fark edildiğinde hemen öncesindeki 1,5 saniye de verilir: ilk
/// heceler model emin olmadan gelir.
class _KonusmaKapisi {
  _KonusmaKapisi._(this._vad);

  static const _pencere = 512;
  static const _saklanan = 1500 * _GeminiSes.girisHizi * 2 ~/ 1000;

  final sherpa.VoiceActivityDetector? _vad;
  final _bekleyen = <double>[];
  final _sakli = <Uint8List>[];
  int _sakliBayt = 0;
  bool duyuyor = false;
  int _yuksekSure = 0;

  static Future<_KonusmaKapisi> ac() async {
    try {
      final ayrac = Platform.pathSeparator;
      final dizin = Directory(
        '${(await getApplicationSupportDirectory()).path}${ayrac}ses',
      );
      await dizin.create(recursive: true);
      final dosya = File('${dizin.path}${ayrac}silero_vad.onnx');
      if (!await dosya.exists()) {
        final veri = await rootBundle.load('assets/ses/silero_vad.onnx');
        final yarim = File('${dosya.path}.yarim');
        await yarim.writeAsBytes(veri.buffer.asUint8List(), flush: true);
        await yarim.rename(dosya.path);
      }
      sherpa.initBindings();
      return _KonusmaKapisi._(
        sherpa.VoiceActivityDetector(
          config: sherpa.VadModelConfig(
            sileroVad: sherpa.SileroVadModelConfig(
              model: dosya.path,
              // öksürük ya da kapı sesi soru değil
              minSpeechDuration: 0.25,
              minSilenceDuration: 0.5,
              threshold: 0.5,
              windowSize: _pencere,
            ),
            sampleRate: _GeminiSes.girisHizi,
            debug: false,
          ),
          bufferSizeInSeconds: 10,
        ),
      );
    } catch (e) {
      debugPrint('Silero açılamadı, ses yüksekliğine bakılacak: $e');
      return _KonusmaKapisi._(null);
    }
  }

  /// Mikrofonun bir parçası; konuşma o an başladıysa saklananlar (eskiden
  /// yeniye), yoksa null.
  List<Uint8List>? al(Uint8List pcm) {
    _sakli.add(pcm);
    _sakliBayt += pcm.length;
    while (_sakli.length > 1 && _sakliBayt - _sakli.first.length >= _saklanan) {
      _sakliBayt -= _sakli.removeAt(0).length;
    }
    final once = duyuyor;
    duyuyor = _duyuyorMu(pcm);
    if (!duyuyor || once) return null;
    final cikan = List.of(_sakli);
    _sakli.clear();
    _sakliBayt = 0;
    return cikan;
  }

  bool _duyuyorMu(Uint8List pcm) {
    final vad = _vad;
    if (vad == null) {
      // Silero yoksa: 0,2 sn boyunca belirgin ses.
      final ms = pcm.length * 1000 ~/ (_GeminiSes.girisHizi * 2);
      _yuksekSure = _pcmSeviye(pcm) > .12 ? _yuksekSure + ms : 0;
      return _yuksekSure >= 200;
    }
    _bekleyen.addAll(_pcmOndalik(pcm));
    while (_bekleyen.length >= _pencere) {
      vad.acceptWaveform(Float32List.fromList(_bekleyen.sublist(0, _pencere)));
      _bekleyen.removeRange(0, _pencere);
    }
    while (!vad.isEmpty()) {
      vad.pop();
    }
    return vad.isDetected();
  }

  void sifirla() {
    _bekleyen.clear();
    _sakli.clear();
    _sakliBayt = 0;
    duyuyor = false;
    _yuksekSure = 0;
    _vad?.reset();
  }

  void birak() => _vad?.free();
}

/// 16 bit PCM'in yüksekliği, 0–1 (karekök ortalama, göze göre büyütülmüş).
double _pcmSeviye(Uint8List pcm) {
  final n = pcm.length ~/ 2;
  if (n == 0) return 0;
  final d = ByteData.sublistView(pcm);
  var t = 0.0;
  for (var i = 0; i < n; i++) {
    final s = d.getInt16(i * 2, Endian.little) / 32768;
    t += s * s;
  }
  return math.min(1, math.sqrt(t / n) * 4);
}

Float32List _pcmOndalik(Uint8List pcm) {
  final n = pcm.length ~/ 2;
  final d = ByteData.sublistView(pcm);
  final f = Float32List(n);
  for (var i = 0; i < n; i++) {
    f[i] = d.getInt16(i * 2, Endian.little) / 32768;
  }
  return f;
}
