part of 'sesli_konusma.dart';

/// Gemini Live ile sesli konuşma: Codex sesinin ücretsiz katmanı olan seçeneği.
///
/// Mikrofon açıkken ses cihazda kalır; küçük bir model (Silero, 0,6 MB)
/// yalnız birinin konuşmaya başlayıp başlamadığını söyler. Konuşma duyulunca
/// köprüden bir kerelik jeton alınır, Gemini'ye bağlanılır ve hemen öncesi de
/// dahil ses gider. Sessizlik uzayınca bağlantı kapanır: Live her turda bütün
/// geçmişi yeniden sayar, kısa oturumlar ucuzdur.
///
/// Kısa işleri (ekran, site, müzik, hava, ajanda…) Gemini köprünün
/// araçlarıyla hemen yapar; ötekileri "ise_ver" ile sohbetin ajanına verir.
/// Susunca kapanan bağlantının yerine açılan, Google'ın verdiği tutamakla kaldığı
/// yerden sürer (konuşulanları ve araçların bulduklarını bilir); olmazsa
/// konuşmanın son satırlarıyla başlar. İşin ortasında kopan bağlantı
/// kendiliğinden yenilenir, araç sonucundan sonra susan Gemini dürtülür. Ajanın
/// turu bitince sonucu, onay beklerse ne beklediği Gemini'ye yazıyla
/// bildirilir ve o söyler (bağlantı kapandıysa yeniden açılır).
class _GeminiSes {
  _GeminiSes(
    this.k, {
    this.ses,
    this.dil,
    this.model,
    this.sesleOnay = false,
    this.ayar = const GeminiSesAyari(),
  });

  final SesliKonusma k;
  final String? ses, dil, model;
  final bool sesleOnay;
  final GeminiSesAyari ayar;

  static const girisHizi = 16000, cikisHizi = 24000;

  /// Konuşma yokken bağlantı bu kadar sonra kapanır.

  WebSocket? _ws;
  Completer<void>? _hazir;
  bool _aciliyor = false;
  final _bekleyenSes = <Uint8List>[];
  final _bekleyenMetin = <String>[];

  StreamSubscription<AudioDataContainer>? _mik;
  late final _hoparlor = _Hoparlor(ayar.kazanc);

  /// Hoparlörden çıkan ses mikrofondan ayıklanıyor: Gemini konuşurken de
  /// kullanıcı duyulur ([SozKesme]).
  bool _yankisiz = false;
  YankisizMikrofon? _giderici;
  final _kesme = SozKesme();
  final _tutulan = <Uint8List>[];

  /// Hoparlörden ses çıkıyordu; odadaki yankısı bu ana kadar sürebilir.
  bool _kisikti = false;
  DateTime _yankiSonu = DateTime(0);
  _KonusmaKapisi? _kapi;
  bool _duyuyor = false;
  bool _akiyor = false;
  DateTime _sonKonusma = DateTime.now();
  DateTime _sonDuyulan = DateTime(0);

  /// Konuşma bittikten sonra bu kadar sessizlik daha gider.
  static const _kuyruk = Duration(milliseconds: 1500);

  Timer? _saat;
  DateTime _sonEtkinlik = DateTime.now();
  SesSatiri? _duyulan, _soylenen;

  /// Ajana verilmiş, sonucu beklenen iş var mı; ajan meşgulken gelenler sırada.
  bool _isBekleniyor = false;
  final _sira = <String>[];

  /// Ajanın şu an yaptığı, sesle verilmiş iş.
  String? _surenIs;
  String _sonMetin = '';
  bool _kapandi = false;

  /// Modelin tanımadığı ek ayarlar kademe kademe çıkarılır (köprü: sade).
  int _sade = 0;

  /// Bu model araç yanıtında ne zaman konuşacağını kabul ediyor mu.
  bool _zamanlama = true;

  /// Önceden alınmış jeton: konuşma başlayınca bağlantı onu beklemez.
  Future<Map<String, dynamic>>? _jeton;
  DateTime _jetonZamani = DateTime(0);
  int _jetonSatiri = 0;

  /// Yeni oturum jetonla iki dakika içinde açılmalı.
  static const _jetonOmru = Duration(seconds: 90);

  /// Açılamayan bağlantı konuşma sürerken durmadan yeniden denenmesin.
  DateTime _sonrakiDeneme = DateTime(0);

  /// Gemini'ye verilmiş, henüz üzerine konuşmadığı araç sonucu.
  DateTime? _yanitBekleniyor;
  int _yenidenBaglanma = 0;
  Timer? _durtme;

  /// Google'ın verdiği tutamak: yeni bağlantı bu oturumu sürdürür.
  String? _tutamak;
  bool _yenilenecek = false;

  /// Kullanıcının sözü ya da yazısı gitti, Gemini daha karşılık vermedi:
  /// düşünen model saniyelerce susabilir, bağlantı o sırada kapatılmaz.
  DateTime? _soruGitti;
  bool get _cevapBekleniyor => switch (_soruGitti) {
    final z? => DateTime.now().difference(z) < const Duration(minutes: 1),
    _ => false,
  };

  bool get _bagli => _ws != null && (_hazir?.isCompleted ?? false);

  Future<void> baslat() async {
    k._ver(SesDurumu.baglaniyor);
    // Biraz önce kapanan konuşma sürer: "az önce sorduğum" bilinir.
    if (k._sonOturum case (final t, final z, final m)
        when m == model &&
            DateTime.now().difference(z) < const Duration(minutes: 10)) {
      _tutamak = t;
    }
    _jetonHazirla();
    if (SesliKonusma.mikrofonsuz) return _basladi();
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
    final kesilir = ayar.kesme && !ayar.kulaklik;
    if (kesilir && Platform.isLinux) {
      _giderici = await YankisizMikrofon.ac(
        girisHizi,
        _mikrofon,
        koptu: () {
          _giderici = null;
          _yankisiz = false;
          SesGunlugu.yaz('yankı giderici kapandı, düz mikrofona geçildi');
          if (_kapandi) return;
          unawaited(
            _duzMikrofon()
                .then((_) => _kapandi ? _mikrofonuKapat() : null)
                .catchError((_) {}),
          );
        },
      );
    }
    if (_giderici == null) {
      final telefonunki =
          kesilir && _android && await Bildirim.yankiGidermeVar();
      await _duzMikrofon(yankisiz: telefonunki);
      _yankisiz = telefonunki;
    } else {
      _yankisiz = true;
    }
    if (_kapandi) return _mikrofonuKapat(); // açılırken kapatıldı
    SesGunlugu.yaz(
      'konuşma başladı · ${ayar.kulaklik
          ? 'kulaklık'
          : _yankisiz
          ? 'sözü kesilebilir'
          : 'konuşurken dinlemez'}',
    );
    _basladi();
  }

  void _basladi() {
    _sonEtkinlik = DateTime.now();
    _saat = Timer.periodic(const Duration(seconds: 1), (_) => _tik());
    k._ver(SesDurumu.dinliyor);
  }

  /// [yankisiz]: telefonun görüşmelerdeki yankı gidermesiyle.
  Future<void> _duzMikrofon({bool yankisiz = false}) async {
    final kayit = Recorder.instance;
    await kayit.init(
      format: PCMFormat.s16le,
      sampleRate: girisHizi,
      channels: RecorderChannels.mono,
      androidInputPreset: yankisiz
          ? AndroidInputPreset.voiceCommunication
          : null,
    );
    kayit.start();
    _mik = kayit.uint8ListStream.listen(
      (d) => _mikrofon(Uint8List.fromList(d.rawData)),
    );
    kayit.startStreamingData();
  }

  Future<void> kapat() async {
    _kapandi = true;
    _saat?.cancel();
    _saat = null;
    _durtme?.cancel();
    await _mikrofonuKapat();
    await _hoparlor.sustur();
    _oturumuKapat();
    final t = _tutamak;
    k._sonOturum = t == null ? null : (t, DateTime.now(), model);
    SesGunlugu.yaz('konuşma bitti');
    _kapi?.birak();
    _kapi = null;
  }

  Future<void> _mikrofonuKapat() async {
    final giderici = _giderici;
    _giderici = null;
    await giderici?.kapat();
    await _mik?.cancel();
    _mik = null;
    try {
      final kayit = Recorder.instance;
      if (kayit.isDeviceInitialized()) {
        kayit.stopStreamingData();
        kayit.deinit();
      }
    } catch (_) {}
  }

  // --- mikrofon

  void _mikrofon(Uint8List pcm) {
    if (_kapandi) return;
    if (k.sessiz) {
      _tutulan.clear();
      _kesme.sustu();
      _hoparlor.kis(false);
      if (k.durum != SesDurumu.konusuyor) k.seviye.value = 0;
      return;
    }
    if (!ayar.kulaklik) {
      final simdi = DateTime.now();
      if (_hoparlor.caliyor && _yankisiz && !_kesme.guvenilmez) {
        return _ustuneKonusma(pcm, simdi);
      }
      if (_tutulan.isNotEmpty) {
        // Karar beklerken Gemini sustu: söylenen kullanıcınındı.
        if (_duyuyor) _sozuGonder();
        _tutulan.clear();
      }
      _kesme.sustu();
      // Yankı giderme yoksa Gemini konuşurken mikrofon gitmez: hoparlörden
      // çıkan ses kendisine soru sanılmasın.
      if (_hoparlor.caliyor) {
        _akisiDuraklat();
        _kisikti = true;
        _yankiSonu = simdi.add(const Duration(milliseconds: 250));
        return;
      }
      if (simdi.isBefore(_yankiSonu)) return;
      if (_kisikti) {
        // Öncesinden kalan ses bu sözün başı değil.
        _kisikti = false;
        _kapi?.sifirla();
      }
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
      } else {
        _akisiDuraklat();
      }
    } else if (_ws != null || _aciliyor) {
      _bekleyenSes.add(pcm);
    } else if ((baslayan != null || _duyuyor) &&
        DateTime.now().isAfter(_sonrakiDeneme)) {
      _bekleyenSes
        ..clear()
        ..addAll(baslayan ?? [pcm]);
      unawaited(_oturumAc());
    }
  }

  void _akisiDuraklat() {
    if (!_akiyor) return;
    _akiyor = false;
    _yolla({
      'realtimeInput': {'audioStreamEnd': true},
    });
  }

  /// Gemini konuşurken mikrofonun bir parçası: ses kısılır, söz kullanıcının
  /// olduğu anlaşılınca (başıyla birlikte) gider; Gemini de o zaman susar.
  void _ustuneKonusma(Uint8List pcm, DateTime simdi) {
    final baslayan = _kapi?.al(pcm);
    _duyuyor = _kapi?.duyuyor ?? false;
    final karar = _kesme.al(
      duyuyor: _duyuyor,
      seviye: _pcmSeviye(pcm),
      sure: Duration(microseconds: pcm.length ~/ 2 * 1000000 ~/ girisHizi),
      simdi: simdi,
    );
    _hoparlor.kis(karar == SozKarari.bekle || karar == SozKarari.gonder);
    switch (karar) {
      case SozKarari.yok:
        _akisiDuraklat();
      case SozKarari.bekle:
        _tutulan.addAll(baslayan ?? [pcm]);
      case SozKarari.gonder:
        _tutulan.addAll(baslayan ?? [pcm]);
        _sonKonusma = _sonEtkinlik = simdi;
        _sozuGonder();
        _tutulan.clear();
      case SozKarari.yanki:
        _tutulan.clear();
        SesGunlugu.yaz(
          'kendi sesini duydu${_kesme.guvenilmez ? '; artık konuşurken dinlemiyor' : ''}',
        );
    }
  }

  void _sozuGonder() {
    if (!_bagli) {
      _bekleyenSes.addAll(_tutulan);
      if (_ws == null && DateTime.now().isAfter(_sonrakiDeneme)) {
        unawaited(_oturumAc());
      }
      return;
    }
    if (!_akiyor) SesGunlugu.yaz('söze girildi');
    _tutulan.forEach(_sesGonder);
    _akiyor = true;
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

  static bool get _android => defaultTargetPlatform == TargetPlatform.android;

  Future<Map<String, dynamic>> _jetonIste() => k.istemci.iste('gemini_jeton', {
    'oturum': k.oturum,
    'ses': ?ses,
    'dil': ?dil,
    'model': ?model,
    'sesle_onay': sesleOnay,
    'dogrudan': true,
    if (ayar.genel)
      'genel': {
        'uzak': ayar.uzak,
        'android': _android,
        'dusunme': ayar.dusunme,
        'kulak': ayar.hassas ? 'yuksek' : 'dusuk',
        'sade': _sade,
        'surdur': ?_tutamak,
        'gecmis': [
          for (final s in k.satirlar.reversed.take(12).toList().reversed)
            if (s.metin.trim().isNotEmpty && !s.metin.startsWith('('))
              {'k': s.kullanici, 'm': _kisalt(s.metin.trim(), 400)},
        ],
      },
  });

  void _jetonHazirla() {
    if (!ayar.genel || _kapandi) return;
    _jetonZamani = DateTime.now();
    _jetonSatiri = k.satirlar.length;
    _jeton = _jetonIste()..ignore();
  }

  /// Hazır jeton tazeyse ve konuşma o günden beri sürmediyse o, yoksa yenisi.
  Future<Map<String, dynamic>> _jetonAl() async {
    final hazir = _jeton;
    _jeton = null;
    if (hazir != null &&
        _jetonSatiri == k.satirlar.length &&
        DateTime.now().difference(_jetonZamani) < _jetonOmru) {
      try {
        return await hazir;
      } catch (_) {} // o an alınamadı: şimdi yeniden
    }
    return _jetonIste();
  }

  Future<void> _oturumAc() async {
    if (_aciliyor || _ws != null || _kapandi) return;
    _aciliyor = true;
    final onceki = k.durum;
    var surdu = false;
    k._ver(SesDurumu.baglaniyor);
    try {
      final r = await _jetonAl();
      _sade = (r['sade'] as int?) ?? _sade;
      _zamanlama = r['zamanlama'] != false;
      final adres =
          '${r['adres']}?access_token='
          '${Uri.encodeQueryComponent('${r['jeton']}')}';
      surdu = r['surdu'] == true;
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
      SesGunlugu.yaz(surdu ? 'bağlandı, kaldığı yerden' : 'bağlandı');
      for (final m in List.of(_bekleyenMetin)) {
        _metinYolla(m);
      }
      if (_bekleyenMetin.isNotEmpty) _surdurmesiniBekle();
      _bekleyenMetin.clear();
      k.hata = null;
      _sonEtkinlik = DateTime.now();
      if (k.durum == SesDurumu.baglaniyor) {
        k._ver(
          onceki == SesDurumu.calisiyor
              ? SesDurumu.calisiyor
              : SesDurumu.dinliyor,
        );
      }
    } catch (e) {
      final neden = '$e'.replaceAll(RegExp(r'access_token=[^ ]+'), '');
      SesGunlugu.yaz('bağlanamadı: ${_kisalt(neden, 200)}');
      if (surdu && !_kapandi) {
        // Sürdürülecek oturum eskimiş olabilir: söylenenler beklerken yenisi.
        final ws = _ws;
        _tutamak = _ws = null;
        _hazir = null;
        unawaited(ws?.close(1000));
        scheduleMicrotask(_oturumAc);
        return;
      }
      if (e is _AyarHatasi && ayar.genel && _sade < 2 && !_kapandi) {
        // Ek ayarlardan birini tanımadı: söylenenler beklerken sade ayarla.
        _sade++;
        _ws = null;
        _hazir = null;
        scheduleMicrotask(_oturumAc);
        return;
      }
      _bekleyenSes.clear();
      _sonrakiDeneme = DateTime.now().add(const Duration(seconds: 3));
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
      final ileti = neden.isEmpty
          ? tx('bağlantı kapandı ({k})', {'k': kod})
          : neden;
      h.completeError(kod == 1007 ? _AyarHatasi(ileti) : StateError(ileti));
      h.future.ignore();
      _hazir = null;
      return; // açılırken düştü: _oturumAc söyler
    }
    _hazir = null;
    _durtme?.cancel();
    SesGunlugu.yaz('bağlantı kapandı ($kod) ${_kisalt(neden, 200)}');
    // Sözü yanıtsız kaldı ya da yanıt yarıda kesildi.
    final yarim =
        _isSuruyor ||
        _duyulan != null ||
        _cevapBekleniyor ||
        k.durum == SesDurumu.konusuyor;
    _soruGitti = null;
    _hoparlor.seviye = 0;
    _duyulan = _soylenen = null;
    if (!_kapandi && k.durum == SesDurumu.konusuyor) {
      k._ver(SesDurumu.dinliyor);
    }
    if (!_kapandi && yarim && _yenidenBaglanma < 2) {
      // İşin ortasında koptu: yeni bağlantı kaldığı yerden sürdürür.
      _yenidenBaglanma++;
      _soyle(
        tx(
          '[Atölye] Bağlantı kesildi ve yenilendi. Son istek bitmediyse kaldığı '
          'yerden sürdür; yapılmış bir adımı yineleme, ekranda çalışıyorsan '
          'önce ekrana bak.',
        ),
      );
      return;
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
    _kullanimiBildir();
    if (ws != null) unawaited(ws.close(1000));
    _kapi?.sifirla();
    _yanitBekleniyor = _soruGitti = null;
    _yenilenecek = false;
    _durtme?.cancel();
    if (ws != null) _jetonHazirla();
  }

  /// Gemini'ye cevap ya da haber verildi; bazen üzerine ne konuşur ne de başka
  /// araç çağırır. Sürdürmesi en çok iki kez istenir.
  void _surdurmesiniBekle({int kacinci = 0}) {
    _yanitBekleniyor = DateTime.now();
    _durtme?.cancel();
    // Düşünen model daha geç konuşur.
    final sure = SesliKonusma.durtmeSuresi * (_zamanlama ? 1 : 2);
    _durtme = Timer(sure, () {
      if (_kapandi || !_bagli || _yanitBekleniyor == null) return;
      final mesgul =
          _dogrudan > 0 ||
          _hoparlor.caliyor ||
          DateTime.now().difference(_sonDuyulan) < const Duration(seconds: 2);
      if (mesgul) return _surdurmesiniBekle(kacinci: kacinci);
      SesGunlugu.yaz('sessiz kaldı, sürdürmesi istendi');
      _metinYolla(
        tx(
          '[Atölye] Cevap geldi ama konuşmadın. İş bitmediyse sonraki adımı at, '
          'bittiyse sonucu kısaca söyle.',
        ),
      );
      if (kacinci < 1) {
        _surdurmesiniBekle(kacinci: kacinci + 1);
      } else {
        _yanitBekleniyor = null;
      }
    });
  }

  /// Gemini sürdürdü: konuştu ya da yeni bir araç çağırdı.
  void _surdurdu() {
    _yanitBekleniyor = _soruGitti = null;
    _durtme?.cancel();
  }

  /// Süren doğrudan araç ya da Gemini'nin üzerine henüz konuşmadığı sonuç.
  bool get _isSuruyor =>
      _dogrudan > 0 ||
      (_yanitBekleniyor != null &&
          DateTime.now().difference(_yanitBekleniyor!) <
              const Duration(seconds: 25));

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
    if (m['sessionResumptionUpdate'] case final Map s) {
      final t = '${s['newHandle'] ?? ''}';
      _tutamak = s['resumable'] == true && t.isNotEmpty ? t : null;
    }
    if (m['usageMetadata'] case final Map u) _kullanim(u);
    if (m['serverContent'] case final Map sc) {
      _icerik(sc.cast<String, dynamic>());
    }
    if (m['toolCall'] case final Map tc) {
      _surdurdu();
      for (final c in (tc['functionCalls'] as List? ?? const [])) {
        if (c is Map) unawaited(_arac(c.cast<String, dynamic>()));
      }
    }
    if (m['toolCallCancellation'] case {'ids': final List ids}) {
      _birakilan.addAll(ids.map((x) => '$x'));
    }
    if (m.containsKey('goAway')) {
      // Bağlantı birazdan kapanacak: ilk sessizlikte kendimiz kapatırız, sonraki
      // söz kaldığı yerden sürer.
      _yenilenecek = true;
    }
  }

  // --- harcama: Gemini Live sayıları her turda birikerek gelir

  Map<String, int> _harcanan = const {};
  DateTime? _turBasi;

  void _kullanim(Map u) {
    int s(String a) => (u[a] as num?)?.toInt() ?? 0;
    _turBasi ??= DateTime.now();
    final giris = s('promptTokenCount') + s('toolUsePromptTokenCount');
    final onbellek = math.min(s('cachedContentTokenCount'), giris);
    final yeni = {
      'giris': giris - onbellek,
      'onbellek_okuma': onbellek,
      'cikis': s('responseTokenCount'),
      'akil': s('thoughtsTokenCount'),
    };
    int toplam(Map<String, int> m) => m.values.fold(0, (a, b) => a + b);
    if (toplam(yeni) >= toplam(_harcanan)) _harcanan = yeni;
  }

  void _kullanimiBildir() {
    final h = _harcanan, bas = _turBasi;
    _harcanan = const {};
    _turBasi = null;
    final toplam = h.values.fold(0, (a, b) => a + b);
    if (toplam == 0) return;
    unawaited(
      k.istemci
          .iste('ses_kullanim', {
            'oturum': k.oturum,
            'jeton': toplam,
            'sure': bas == null
                ? 0
                : DateTime.now().difference(bas).inMilliseconds,
            'jetonlar': h,
          })
          .then((_) {}, onError: (Object _) {}), // eski köprü bilmez
    );
  }

  void _icerik(Map<String, dynamic> sc) {
    _sonEtkinlik = DateTime.now();
    if (sc['inputTranscription'] case {'text': final String t}) {
      if (_duyulan == null) SesGunlugu.yaz('söz duyuldu');
      _sonDuyulan = _soruGitti = DateTime.now();
      (_duyulan ??= k._satir(true)).metin += t;
      _soylenen = null;
      k._bildir();
    }
    if (sc['modelTurn'] case {'parts': final List parcalar}) {
      for (final p in parcalar) {
        if (p case {'inlineData': {'data': final String veri}}) {
          _surdurdu();
          if (k.durum != SesDurumu.konusuyor) SesGunlugu.yaz('konuşuyor');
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
      SesGunlugu.yaz('sözü kesildi');
      unawaited(_hoparlor.sustur());
    }
    if (sc['turnComplete'] == true) {
      _kullanimiBildir();
      _yenidenBaglanma = 0;
      _soruGitti = null;
      _kullaniciSozuBitti();
      _hoparlor.seviye = 0;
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

  /// Süren araçlar; kullanıcının onayına takılınca tamamlanırlar.
  final _onayaTakilan = <Completer<String>>{};

  /// Kullanıcı araya girince Gemini'nin beklemeyi bıraktığı çağrılar.
  final _birakilan = <String>{};

  /// Süren doğrudan araçlar (onay bekleyenler de): aynı iş yeniden istenirse
  /// ikinci kez yapılmaz.
  final _suren = <String, Future<Map<String, Object?>>>{};

  static bool _ekranda(String ad) =>
      ad == 'uygulama_ac' || ad == 'ekrana_bak' || ad == 'ekran_adimlari';

  Future<Map<String, Object?>> _dogrudanArac(
    String ad,
    Map<String, dynamic> args,
  ) {
    final ne = '$ad ${jsonEncode(args)}';
    if (_suren[ne] case final suren?) return suren;
    final is_ = _kopruIsi(ad, args);
    final sonuc = _suren[ne] = _onayiBekletme(is_);
    is_.whenComplete(() {
      _suren.remove(ne);
    }).ignore();
    return sonuc;
  }

  /// Kısa işi köprüde hemen yapar: ajana gidip gelinmez. Pencere öğelerini
  /// vermiyorsa ekranın görüntüsü Gemini'ye de gider.
  Future<Map<String, Object?>> _onayiBekletme(
    Future<Map<String, Object?>> is_,
  ) async {
    // Araç yanıtı beklenirken Gemini konuşamaz: onay gerekirse yanıt hemen
    // döner (onayı söylesin), işin sonucu sonra bildirilir.
    final takildi = Completer<String>();
    _onayaTakilan.add(takildi);
    final ilk = await Future.any<Object>([
      is_.then<Object>((r) => r, onError: (Object e) => (e,)),
      takildi.future,
    ]);
    _onayaTakilan.remove(takildi);
    if (ilk is String) {
      unawaited(
        is_.then(
          (r) => _soyle(
            tx('[Atölye] Onaydan sonra işin sonucu: {m}', {
              'm': _kisalt('${r['sonuc']}', 4000),
            }),
          ),
          onError: (Object e) => _soyle(
            tx('[Atölye] İş yapılamadı, kullanıcıya söyle: {e}', {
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

  Future<Map<String, Object?>> _kopruIsi(
    String ad,
    Map<String, dynamic> args,
  ) async {
    _dogrudan++;
    k._ver(SesDurumu.calisiyor);
    try {
      final r = await k.istemci.iste('ses_araci', {
        'oturum': k.oturum,
        'ad': ad,
        'args': args,
        if (ayar.genel) ...{'uzak': ayar.uzak, 'android': _android},
      });
      // Site ve müzik kullanıcının elindeki cihazda açılır.
      if (r['ac'] case final String adres) {
        if (!await SesliKonusma.adresAc(adres)) {
          throw StateError(
            tx('Açılamadı: Atölye ekranda değilken Android izin vermiyor.'),
          );
        }
      }
      if (r['medya'] case final String komut) {
        await SesliKonusma.medyaTusu(komut);
      }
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
    final ws = _ws;
    final args = (c['args'] as Map?)?.cast<String, dynamic>() ?? const {};
    SesGunlugu.yaz('araç: $ad');
    Map<String, Object?> sonuc;
    var sessiz = true;
    try {
      switch (ad) {
        case 'ise_ver':
          final istek = '${args['istek'] ?? ''}'.trim();
          if (istek.isEmpty) throw StateError(tx('istek boş'));
          final iz = _istekIzi(istek);
          if ((_isBekleniyor && _surenIs == iz) ||
              _sira.any((s) => _istekIzi(s) == iz)) {
            // Gemini aynı işi ikinci kez verdi (söz kesildi, bağlantı yenilendi)
            sonuc = {
              'sonuc': tx('Bu iş zaten yapılıyor; bitince bildirilecek.'),
            };
          } else if (k.ajanCalisiyor() || _isBekleniyor) {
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
        default:
          sessiz = false; // sonuca göre sürdürsün ya da söylesin
          sonuc = await _dogrudanArac(ad, args);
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
    if (_kapandi) return;
    if (_birakilan.remove('${c['id']}') || !identical(ws, _ws)) {
      // Bu çağrıyı bekleyen kalmadı (araya söz girdi ya da bağlantı yenilendi).
      // Ekrandaki adım söylenmez: Gemini zaten yeniden bakar.
      if (!_ekranda(ad)) {
        _soyle(
          tx(
            '[Atölye] Beklemeyi bıraktığın {ad} işi bitti, yeniden çağırma. '
            'Kullanıcı vazgeçmediyse sonucu kısaca söyle: {m}',
            {'ad': ad, 'm': _kisalt(jsonEncode(sonuc), 3000)},
          ),
        );
      }
      return;
    }
    SesGunlugu.yaz('$ad ${sonuc.containsKey('hata') ? 'yapılamadı' : 'bitti'}');
    if (!sessiz) _surdurmesiniBekle();
    _yolla({
      'toolResponse': {
        'functionResponses': [
          {
            'id': c['id'],
            'name': ad,
            'response': sonuc,
            if (_zamanlama) 'scheduling': sessiz ? 'SILENT' : 'WHEN_IDLE',
          },
        ],
      },
    });
  }

  static String _istekIzi(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  Future<void> _isVer(String istek) async {
    final ver = k.isVer;
    if (ver == null) throw StateError(tx('Bu sohbete sesle iş verilemiyor.'));
    _sonMetin = '';
    _isBekleniyor = true;
    _surenIs = _istekIzi(istek);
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
        if (_onayaTakilan.isNotEmpty) {
          for (final t in _onayaTakilan) {
            t.complete(_kisalt('${e['ozet'] ?? ''}', 200));
          }
          _onayaTakilan.clear();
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
      _surdurmesiniBekle();
    } else {
      _bekleyenMetin.add(metin);
      unawaited(_oturumAc());
    }
  }

  /// Kullanıcının yazdığı (sesli konuşma açıkken yazı kutusundan).
  void yaz(String metin) => _soyle(metin);

  /// realtimeInput: clientContent o an söylenen sözü keserdi.
  void _metinYolla(String metin) {
    _soruGitti = DateTime.now();
    _yolla({
      'realtimeInput': {'text': metin},
    });
  }

  static String _kisalt(String s, int n) =>
      s.length <= n ? s : '${s.substring(0, n)}…';

  // --- zaman

  void _tik() {
    if (_kapandi) return;
    final simdi = DateTime.now();
    final calisiyor = _ajanCalisiyor;
    if (calisiyor || _hoparlor.caliyor) _sonEtkinlik = simdi;
    // Konuşma yokken Gemini bağlantısı kapanır (mikrofon dinlemeyi sürdürür).
    if (_yenilenecek &&
        _ws != null &&
        !_aciliyor &&
        !_hoparlor.caliyor &&
        !_isSuruyor &&
        !_cevapBekleniyor &&
        simdi.difference(_sonKonusma) > const Duration(seconds: 5)) {
      SesGunlugu.yaz('bağlantının süresi doldu, sonraki söz yenisinde');
      _oturumuKapat();
    }
    if (_ws != null &&
        !_aciliyor &&
        !_hoparlor.caliyor &&
        !_cevapBekleniyor &&
        simdi.difference(_sonKonusma) > SesliKonusma.oturumSessizligi &&
        simdi.difference(_sonEtkinlik) > SesliKonusma.oturumSessizligi) {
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

/// Google oturum ayarlarından birini tanımadı (kapanış kodu 1007).
class _AyarHatasi extends StateError {
  _AyarHatasi(super.message);
}

/// Gemini'nin sesi: bir arabellek akışı, parçalar geldikçe beslenir.
class _Hoparlor {
  _Hoparlor(this.kazanc);

  /// Gelenden bu kat yüksek çalınır.
  final double kazanc;
  bool _kisik = false;

  AudioSource? _kaynak;
  SoundHandle? _tutamak;
  bool _bitti = false;

  /// Yazılanın duyulup biteceği an; akış o zaman kapanır. Açık kalan akış
  /// susmuş olsa da "çalıyor" sayılır: araç çalışırken mikrofon kapalı kalır,
  /// "evet" ya da "dur" duyulmazdı.
  DateTime _duyulur = DateTime(0);
  Timer? _kapanis;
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
      _bitti = _kisik = false;
      _tutamak = s.play(_kaynak!, volume: kazanc);
    }
    s.addAudioDataStream(_kaynak!, pcm);
    seviye = _pcmSeviye(pcm);
    final simdi = DateTime.now();
    if (_duyulur.isBefore(simdi)) _duyulur = simdi;
    _duyulur = _duyulur.add(
      Duration(microseconds: pcm.length ~/ 2 * 1000000 ~/ _GeminiSes.cikisHizi),
    );
    _kapanis?.cancel();
    _kapanis = Timer(
      _duyulur.difference(simdi) + const Duration(milliseconds: 150),
      bitir,
    );
  }

  /// Üstüne konuşulurken kısılır; konuşan yoksa eski yüksekliğine döner.
  void kis(bool kisik) {
    final h = _tutamak;
    if (h == null || kisik == _kisik) return;
    _kisik = kisik;
    try {
      SoLoud.instance.fadeVolume(
        h,
        kisik ? kazanc * .2 : kazanc,
        Duration(milliseconds: kisik ? 60 : 300),
      );
    } catch (_) {}
  }

  /// Söylenen duyuldu: akış kapanır.
  void bitir() {
    _kapanis?.cancel();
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
    _kapanis?.cancel();
    _duyulur = DateTime(0);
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
