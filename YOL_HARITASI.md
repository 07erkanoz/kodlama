# Atölye yol haritası: CLI kumandasından çalışma ortamına

Hedef: Atölye, ajan CLI'larını telefondan sürmekle kalmasın; ajanların yaptığı işi
geri alınabilir, paralel, arka planda süren ve izlenebilir hale getirsin.

Güvenlik işleri (Tailscale, köprüde TLS, cihaz başına token) bu planın dışında,
sonraya bırakıldı. Uzak bağlantının şifreli hub'ı 6. aşamada.

## Şu an elimizde olanlar

Plan bunların üstüne kurulur, sıfırdan yazılmaz:

- **Köprü:** `kopru/atolye_kopru.py`, yaklaşık 4000 satırlık tek dosya.
  - `Kopru`, `Oturum`, `ClaudeOturum`, `CodexOturum` ve `Terminal` sınıflarını içerir.
  - Ajanları `SURUCULER` sözlüğünden seçer.
  - Claude'u `claude -p --input-format stream-json --output-format stream-json` ile çalıştırır.
  - Codex'i `codex app-server` (JSON-RPC) ile çalıştırır.
  - Telefona `uygulama/assets/kurulum/atolye_kopru.py` kopyası olarak gider.
- **Mevcut özellikler:**
  - Olay sırası ve kaçan olayları yeniden gönderme.
  - Zamanlanmış işler (`EV/zamanlanmis.json`).
  - Bildirimden ve sesle onay.
  - Kota pencereleri (`kota_ver`).
  - Kullanım ekranı (tur, jeton, Claude maliyeti).
  - SSH ile uzak oturum ve atlama sunucusu.
  - Git paneli.
  - GitHub Actions ile "bulutta derleme" (`derleme_bolumu.dart`).
  - Yerel dev server önizlemesi (`canli_onizleme.dart`).
- **CI:** `apk.yml` yalnız `flutter analyze` ve `flutter test` çalıştırıyor. Köprü testleri CI'da yok.
- **Sürüm yayını:** her main gönderiminde `apk-N` sürümü açılıyor. Kanal ayrımı yok; imza secret varsa release, yoksa debug.

## Sıra ve bağımlılıklar

| Aşama | İş | Neden bu sırada | Boy |
|---|---|---|---|
| 0 | Temel: köprüyü bölmek, protokol şeması, CI testleri, hata günlüğü, sürüm kanalları | Sonraki her aşama köprüyü ağır biçimde değiştiriyor. Önce test ve modül düzeni gerekiyor. | B |
| 1 | Her tur için geri dönüş noktası | En küçük ve en çok güven kazandıran adım. Git yardımcıları 2. aşamaya da lazım. | O |
| 2 | Worktree'li paralel görevler | "Görev" kavramını getiriyor; 3. aşama bunun üstüne kuruluyor. | B |
| 3 | Arka plan iş kuyruğu, bildirim, kota uyarısı | Görevleri sıraya koyar; telefon kapalıyken sürmesi için sunucu köprüsü gerekiyor. | B |
| 4 | Uzaktan derleme ve önizleme | Bağımsız. SSH altyapısı hazır; 0'dan sonra herhangi bir anda yapılabilir. | O |
| 5 | Ajan katmanı: ACP istemcisi, Claude kontrol protokolü (SDK yerine), model yönlendirme ve maliyet | Sürücü yapısının modüler olması (0) gerekiyor. Görev başına maliyet de 2–3'ten yararlanıyor. | B |
| 6 | Uzak bağlantı için LifeOS hub (QR ile eşleşme, uçtan uca şifreli aktarım) | Profiller (SSH tüneli) çalışıyor; hub, SSH'ye ulaşılamayan ağlar için ikinci yol. 0'ın protokol şemasından yararlanır. | B |
| 7 | Bağlı uygulamaların araçları: Folio'nun MCP'si köprü üzerinden | Bağlı uygulama altyapısı (köprü 0.18.0) hazır; ajanın Folio'nun ajandasına, dosyalarına erişmesi için gerekiyor. | O |

Boy: K küçük (birkaç gün), O orta (yaklaşık bir hafta), B büyük (birkaç hafta).

Her aşama ayrı bir APK sürümü olarak çıkar. Köprü sürümü (`SURUM` ve
`gerekenKopruSurumu`) her aşamada yükselir.

---

## Aşama 0: Mühendislik temeli

### 0.1 Köprüyü modüllere bölmek

**Hedef:** Tek dosya yerine bir Python paketi:

```
kopru/atolye/
  __main__.py      # main(), argümanlar, token
  cekirdek.py      # Kopru: bağlantı, olay sırası, op yönlendirme
  protokol.py      # şemadan üretilen mesaj tipleri (0.2)
  oturum.py        # Oturum taban sınıfı, kayıt, yeniden gönderme
  ajanlar/
    claude.py      # ClaudeOturum, ClaudeYardimci
    codex.py       # CodexOturum
    acp.py         # (5. aşama)
  ssh.py           # ssh_hedef, atlama, uzak_bash, SshHatasi
  dosya.py         # belge okuma, uzak dosya, önbellek
  git.py           # git paneli, (1-2. aşama) checkpoint ve worktree
  terminal.py
  mcp.py
  zamanlayici.py   # zamanlanmış işler, (3. aşama) kuyruk
  kullanim.py      # kota, kullanım
  ses.py           # Yankı, sesli onay
```

**Yapılacaklar:**
- Davranış değiştirmeden taşınacak: önce testler (0.3) yazılır, sonra bölme yapılır. Her adımda testler geçmeli.
- **Dağıtım tek dosya olarak kalacak.** Telefona ve sunucuya yine tek bir dosya gider: derleme sırasında paket `zipapp` ile `atolye_kopru.pyz` haline getirilir.
- `kopru_guncelle` ve kurulum betiği (`kur.sh`) `.pyz` dosyasını kopyalar.
- Eski `atolye_kopru.py` adı bir süre küçük bir başlatıcı olarak kalır, böylece eski kurulumlar kırılmaz.
- Varlıktaki kopyanın kaynakla aynı olduğunu denetleyen mevcut test, "varlıktaki `.pyz` kaynaktan üretilmiş mi" testine dönüşür.

**Bitti sayılır:**
- Hiçbir modül yaklaşık 800 satırı geçmiyor.
- Bütün testler geçiyor.
- Telefonda eski köprüden yeni köprüye güncelleme çalışıyor.

**Risk:** Termux'ta `zipapp` içinden `importlib.resources` gibi kaynak okuyan yerler. Yol kullanan yerler taranmalı.

### 0.2 Ortak protokol şeması

**Hedef:** Op'lar (uygulamadan köprüye istekler) ve olaylar (`ev`) tek bir yerde tanımlansın. Dart ve Python tarafı bu tanımdan üretilsin.

**Yapılacaklar:**
- `protokol/sema.yaml` dosyası. Her op için ad, girdi alanları, yanıt alanları ve gerektirdiği yetenek; her olay için `ev` adı ve alanları.
- Üretici betik `protokol/uret.py`:
  - Python tarafı: `TypedDict` sınıfları ve op adlarının listesi.
  - Dart tarafı: `lib/protokol/` altında sınıflar ve `fromJson`/`toJson`.
- Elle yazılmış `kopru_istemci.dart` çağrıları adım adım üretilen tiplere geçer. Hepsi birden değil; önce yeni op'lar, sonra en çok kullanılanlar.
- **Sürüm uyumu:** mevcut `YETENEKLER` listesi korunur. Şemada her op'un bir yeteneği var; uygulama, köprüde olmayan bir yeteneğin düğmesini gizler.
- CI'da "üretilen dosyalar güncel mi" denetimi yapılır (`uret.py --denetle`).

**Bitti sayılır:**
- Şemadan bir alan silinince Dart derlemesi veya Python testi hata veriyor.
- Yeni op ekleme yolu belgelenmiş.

### 0.3 CI'da testler

**Yapılacaklar:**
- **Köprü birim testleri (`pytest`):**
  - olay sırası ve yeniden gönderme;
  - sunucu kaydetme, atlama döngüsü ve silme korumaları;
  - `ssh_hata_turu`, `uzak_bash`, `sunuculari_coz`;
  - zamanlayıcı;
  - kota ayrıştırma.
- **Sahte ajanlar** (`kopru/testler/sahte/`):
  - `sahte-claude`: girdiyi okuyup kayıtlı bir stream-json senaryosunu oynatan küçük bir betik (izin isteği, araç çağrısı, sonuç).
  - `sahte-codex`: aynısı, app-server JSON-RPC için.
  - Köprü bunları `PATH` ile bulur.
- **Uçtan uca testler:** gerçek köprü sahte ajanlarla başlatılır. Dart tarafındaki `KopruIstemci` ona bağlanır ve şu akışlar sınanır: mesaj, onay, iptal, bağlantı kopup yeniden bağlanma (kaçan olaylar).
- **İş akışı:** `.github/workflows/test.yml`, PR'larda ve main gönderimlerinde çalışır. `apk.yml` test işi geçmeden derlemeye başlamaz.

**Bitti sayılır:**
- Köprüyü bozan bir değişiklik APK derlenmeden önce kırmızı oluyor.
- Uçtan uca testler 5 dakikanın altında bitiyor.

### 0.4 Hata raporlama ve oturum günlüğü

**Yapılacaklar:**
- **Uygulama:**
  - `FlutterError.onError` ve `PlatformDispatcher.onError` hataları dönen bir günlük dosyasına yazar (son yaklaşık 2 MB).
  - Köprü bağlantısının durum değişiklikleri de günlüğe girer.
- **Köprü:** `EV/gunluk/` altında dönen günlük tutulur: op'lar, ajan süreçlerinin başlangıcı ve bitişi, SSH hataları, beklenmeyen istisnalar.
- **Ayarlar > Tanı paketi:** uygulama ve köprü günlüklerini tek bir zip yapıp paylaşım ekranını açar.
  - Token'lar, anahtarlar ve sohbet içeriği maskelenir. Maskeleme testle güvenceye alınır.
- **Uzak raporlama isteğe bağlı ve varsayılanı kapalı:**
  - Sentry ya da kendi sunucunda GlitchTip (Sentry uyumlu).
  - Yalnız çökme yığınları gider, sohbet içeriği gitmez.

**Bitti sayılır:** Telefonda yaşanan bir hata, tanı paketinden sonradan adım adım izlenebiliyor.

### 0.5 Sürüm kanalları ve değişiklik notları

**Yapılacaklar:**
- **Deneme kanalı:** bugünkü `apk-N` akışı aynen sürer ama GitHub'da "prerelease" olarak işaretlenir.
- **Kararlı kanal:**
  - Elle başlatılan bir iş akışı (`workflow_dispatch` ile sürüm numarası girilir) ya da `v*` etiketi `vX.Y.Z` sürümü açar.
  - Bu kanal release imzası olmadan derlenmez (secret yoksa iş başarısız olur).
- **Değişiklik notları:**
  - Sürüm notu, son sürümden bu yana gelen commit başlıklarından üretilir.
  - Kararlı sürümde `CHANGELOG.md` içindeki ilgili bölüm kullanılır.
  - Uygulama güncelleme şeridinde notların ilk satırlarını gösterir.
- **Ayarlar'da kanal seçimi** (kararlı/deneme):
  - `surumleriAyikla` prerelease bilgisini okur ve kanala göre süzer.
  - Sürüm kodu çakışmasın diye kararlı sürümlerin kodu ayrı bir aralıktan verilir (örneğin `10000+`).

**Bitti sayılır:**
- Kararlı kanaldaki telefon yalnız kararlı sürümleri görüyor.
- Her sürümde okunabilir bir not var.

---

## Aşama 1: Her tur için geri dönüş noktası

**Hedef:** Ajanın her turundan önce çalışma klasörünün durumu saklanır. Kullanıcı tek dokunuşla bir turun öncesine dönebilir ve turun neyi değiştirdiğini görebilir.

**Nasıl:** Kullanıcının dalına, index'ine ve stash'ine dokunmadan, ayrı bir ref altında saklanır.
- Geçici bir index ile anlık görüntü alınır: `GIT_INDEX_FILE=<geçici> git add -A`, ardından `git write-tree` ve `git commit-tree`.
- Sonuç `refs/atolye/tur/<oturum>/<sıra>` ref'ine yazılır. İzlenmeyen dosyalar da dahil olur; `.gitignore` kurallarına uyulur.
- Tur bitince bir anlık görüntü daha alınır. Turun farkı bu iki görüntü arasındaki diff'tir (`diff_test.dart` altyapısı kullanılır).
- **Geri dönüş:**
  1. Önce mevcut durumun da bir görüntüsü alınır, böylece geri dönüş de geri alınabilir.
  2. Sonra seçilen ağaç çalışma klasörüne yazılır; sonradan eklenmiş dosyalar silinir.
  3. Onay penceresinde kaç dosyanın değişeceği gösterilir.
- **Git olmayan klasörler:** "Git başlatılsın mı?" diye sorulur. Hayır denirse, turda değişen dosyaların (`tara()` ile bulunur) kopyası `EV/tur/` altında saklanır. Bu daha sınırlı bir yedektir.
- **Uzak oturumlar:** aynı komutlar `uzak_komut` üzerinden sunucuda çalışır.
- **Saklama süresi:** oturum başına son 50 tur ya da 14 gün. Eskiler budanır ve `git gc` çalıştırılır.
- **Sohbet tarafı (isteğe bağlı, ikinci adım):** Claude'da konuşmanın da o noktaya dönmesi, oturum çatallama (`--fork-session`) ile yapılır. İlk sürümde yalnız dosyalar geri alınır.

**Arayüz:**
- Sohbette her turun altında "Bu turun değişiklikleri (N dosya)" ve "Bu turdan önceye dön" düğmeleri.
- Git panelinde "Tur geçmişi" listesi.

**Bitti sayılır:**
- Ajan bir dosyayı silse ya da bozsa bile tek dokunuşla eski hali geliyor.
- Kullanıcının kendi commit'leri, stash'i ve dalı hiç değişmiyor (bunu bir test denetliyor).

---

## Aşama 2: Worktree'li paralel görevler

**Hedef:** Aynı projede birden çok iş aynı anda, birbirine karışmadan yürür. Her biri ayrı bir dalda ve ayrı bir klasörde durur.

**"Görev" kavramı:** bir görevin adı, istemi, ajanı ve modeli, temel dalı, kendi dalı, worktree klasörü, oturumu ve durumu vardır.

Durumlar: bekliyor → çalışıyor → onay bekliyor → bitti / hata → birleştirildi / atıldı.

**Yapılacaklar:**
- **Oluşturma:**
  - `git worktree add <proje>/../.atolye-isler/<proje>/<ad> -b atolye/<ad> <temel>` çalıştırılır.
  - Oturum bu klasörde açılır.
  - Uzak sunucuda aynısı `uzak_komut` ile yapılır.
- **Bitince görev kartında:**
  - temel dala göre diff;
  - testleri çalıştır (projenin test komutu ayarlardan);
  - birleştir (fast-forward ya da merge, çakışma varsa gösterilir);
  - PR aç (`gh pr create`);
  - at (worktree ve dal silinir, önce onay alınır).
- **Kurulum bilgisi:** worktree'ye `.env` benzeri, izlenmeyen yerel dosyalar kopyalanmaz. Projeye "worktree'ye kopyalanacak dosyalar" listesi eklenebilir.
- **Paralellik sınırı:** eş zamanlı görev sayısı ayarlanabilir (varsayılan 2). Telefonda pil ve bellek, sunucuda yük için.
- **Arayüz:** ana ekranda "Görevler" sekmesi. Kartlarda durum, son olay, diff özeti ve onay bekleyenler için rozet var. Mevcut oturum listesi aynen kalır; görevler oturumların üstünde bir katmandır.

**Bitti sayılır:** Aynı projede iki görev aynı anda çalışıyor ve sonuçları ayrı ayrı birleştirilebiliyor ya da atılabiliyor.

---

## Aşama 3: Arka plan iş kuyruğu, bildirim, kota uyarısı

**Hedef:** Görevi verip telefonu kapatırsın. İş sırayla ya da paralel sürer. Bitince, onay gerekince ya da kota dolunca haber gelir.

**Önemli bir mimari nokta:** Bugün köprü telefonda, Termux içinde çalışıyor. Uzak sunucudaki ajan da telefondan açılan bir SSH bağlantısının ucunda yaşıyor. Telefon uyuyunca ya da Termux öldürülünce SSH kopar ve uzaktaki ajan da durur. Gerçekten "telefonu kapat" diyebilmek için:
- **Sunucu köprüsü:**
  - Köprü sunucuda systemd kullanıcı servisi olarak (`systemctl --user`, `loginctl enable-linger`) sürekli çalışır.
  - Uygulama, bir SSH yerel tüneli (`ssh -N -L`, atlama desteğiyle) üzerinden ona bağlanır. Güvenlik aşamasında bu tünelin yerini Tailscale alacak.
  - Kurulum ekranına "Bu sunucuya köprü kur" seçeneği eklenir. `kur.sh` sunucu kipiyle çalışır ve servis dosyasını yazar.
- **Telefon köprüsü için:** yerel işler sürerken `termux-wake-lock` alınır, iş bitince bırakılır.

**Kuyruk:**
- `EV/kuyruk.json` dosyası, köprü yeniden başlasa da kaybolmaz.
- Görevler (2. aşama) bekliyor → çalışıyor olarak ilerler. Paralellik sınırına uyulur; öncelik ve sıra değiştirilebilir.
- Zamanlanmış işler aynı kuyruğa görev olarak düşer. İki ayrı mekanizma tek mekanizmaya iner.
- Bir görev sınırlı süre onay bekler (ayarlanabilir); süre dolunca "bekletildi" durumuna geçer ve sıradaki göreve geçilir.

**Bildirim:**
- **Uygulama açıksa ya da arka planda canlıysa:** mevcut bildirim altyapısı kullanılır (`bildirim_yoneticisi.dart`, bildirimden onay).
- **Uygulama kapalıysa:** köprü **ntfy** ile push gönderir. ntfy kendi sunucuna kurulabilir ya da ntfy.sh kullanılır; konu adı uzun ve rastgele üretilir. Bildirim yalnız bir özet içerir, kod ve sohbet içeriği içermez.
  - İlk sürümde bildirimlere ntfy uygulaması abone olur.
  - Sonra Atölye kendi aboneliğini yapar; bu bir arka plan servisi gerektirir ve ayrıca değerlendirilecek.
- **Olay türleri:** görev bitti, onay gerekiyor, hata, kota uyarısı.

**Kota uyarısı:**
- Mevcut `kota_ver` pencereleri kullanılır.
- Bir pencere %80'i geçince uyarı verilir.
- Kota dolunca kuyruk o ajan için durur ve pencerenin sıfırlanma saati gösterilir. Sıfırlanınca kendiliğinden sürer.
- İsteğe bağlı: kota dolunca görev başka ajana ya da modele devredilir (5.3).

**Bitti sayılır:**
- Akşam üç görev verilip telefon kapatılıyor. Sabah sonuçlar hazır ve bildirimler gelmiş.

---

## Aşama 4: Uzaktan derleme ve önizleme

### 4.1 Uzaktan derleme

**Hedef:** Var olan "bulutta derleme" (GitHub Actions) seçeneğine bir de "sunucuda derleme" eklenir.

**Yapılacaklar:**
- **Kaynak:** uzak oturumda proje zaten sunucudadır. Yerel projede kod sunucuya `rsync` (yoksa `git push`) ile gönderilir. Hedef klasör ayarlanabilir.
- **Derleme:** projenin derleme komutu çalıştırılır. Flutter için `flutter build apk`, Gradle için `./gradlew assembleRelease`; komut ayarlardan değiştirilebilir. Günlük canlı olarak akar.
- **APK'yı alma:** çıktı `scp` ile telefona çekilir. Ardından mevcut `Termux.apkKur` akışı çalışır.
- **Ön denetim:** sunucuda SDK ve Flutter var mı bakılır. Yoksa ne kurulacağı gösterilir.
- **Kuyruk:** derleme de bir görev türü olarak kuyruğa (3. aşama) girebilir.

**Bitti sayılır:** Telefondan "sunucuda derle"ye basınca birkaç dakika içinde APK'nın kurulum ekranı açılıyor.

### 4.2 Önizleme için SSH tüneli

**Yapılacaklar:**
- **Port bulma:** köprü uzak sunucuda dinleyen portları bulur (`ss -ltnp`; yerelde `port_tara` zaten var).
- **Tünel:** seçilen port için `ssh -N -L <yerel>:localhost:<uzak>` tüneli açılır (`ssh_hedef` ile, atlama dahil).
- **Gösterme:** `canli_onizleme.dart` tüneli yerel adres gibi açar.
- **Yaşam döngüsü:** tünel oturumla birlikte kapanır; bağlantı koparsa yeniden kurulur.
- **Uyarı:** dev server yalnız `0.0.0.0` adresinde dinliyorsa da tünel çalışır. Yalnız başka bir arayüzde dinliyorsa kullanıcıya uyarı gösterilir.

**Bitti sayılır:** t100'de çalışan bir `npm run dev`, telefonda Atölye'nin önizlemesinde açılıyor.

---

## Aşama 5: Ajan katmanı

### 5.1 Genel ACP istemcisi

**Hedef:** Agent Client Protocol konuşan her ajan tek bir sürücüyle eklenebilsin.

**Yapılacaklar:**
- `ajanlar/acp.py` içinde `AcpOturum(Oturum)`: stdio üzerinden JSON-RPC.
  - Akış: `initialize` → `session/new` (ya da `session/load`) → `session/prompt`.
  - `session/update` akışı mevcut olaylara çevrilir: metin, araç çağrısı, plan, diff.
  - `session/request_permission` mevcut onay olayına bağlanır. Böylece bildirimden onay, sesle onay ve widget kendiliğinden çalışır.
  - İstemci yetenekleri: dosya okuma/yazma ve terminal. Köprünün mevcut dosya ve terminal katmanı kullanılır.
- **Ajan tanımları ayar dosyasından gelir:** ad, komut, argümanlar, giriş komutu. `SURUCULER` sözlüğüne kodu değiştirmeden ajan eklenebilir.
- **İlk hedefler:**
  - agy (`agy acp`);
  - Gemini CLI (ACP kipi);
  - WrongStack;
  - Claude için ACP bağdaştırıcısı (karşılaştırma amaçlı).
  - Komut adları uygulama sırasında her aracın güncel belgesinden doğrulanacak.
- **Uzak oturum:** sürücü, komutu `uzak_komut` üzerinden sunucuda başlatır. Bu, mevcut ajanlarla aynı yol.

**Bitti sayılır:**
- agy'ye ofis PC'sinde ve t100'de iş verilebiliyor.
- Onay istekleri telefona düşüyor.
- Yeni bir ACP ajanı yalnız ayar satırıyla eklenebiliyor.

### 5.2 Claude sürücüsünü kontrol protokolüyle güçlendirmek (SDK yerine)

**Karar (2026-11-29):** Claude Agent SDK kullanılmayacak. Araştırmanın sonucu:
- Python paketi (`claude-agent-sdk` 0.2.189) yalnız glibc/macOS/Windows için wheel yayımlıyor. İçine gömülü Claude Code ikilisi glibc istiyor, Android'de çalışmıyor.
- Termux'ta kaynaktan kurmak `pydantic-core` için Rust derlemesi gerektiriyor; sonucunda yine çalışan bir `claude` ikilisi gerekiyor.
- Claude Code 2.1.113'ten beri npm'de yalnız yerel ikili olarak geliyor ve Android'i desteklemiyor ([anthropics/claude-code#50270](https://github.com/anthropics/claude-code/issues/50270)).
- SDK, köprünün zaten konuştuğu stream-json kontrol protokolünün üstünde ince bir katman. Yeni bir yetenek getirmiyor; aynı istekleri köprü doğrudan gönderebilir.

**Yapılacaklar** (`ClaudeOturum`'a, SDK'sız):
- **`initialize` isteği:** kancalar (hooks) bununla kaydedilir. 1. aşamadaki tur başı ve tur sonu anlık görüntüsü kancalarla tetiklenir.
- **Çalışırken değiştirme:** `set_permission_mode` ve `set_model`. Kip ya da model değişince süreç yeniden başlatılmaz, böylece tur yarıda kesilmez.
- **`rewind_files`:** 1. aşamanın geri dönüşü için Claude'un kendi dosya geri alma yeteneği (git'siz klasörlerde yedek yol).
- **Ek istekler:** `mcp_status`, `get_context_usage` (bağlam doluluğu göstergesi), `mcp_reconnect`.
- **Bilinmeyen istekler:** desteklenmeyen kontrol isteğine bugünkü gibi hata dönülür, ama bu durum günlüğe yazılır. CLI'ın protokolü değişince fark edilir.
- **Telefondaki Claude Code:** kurulum ekranı iki yolu açıklar:
  - JS sürümü `@anthropic-ai/claude-code@2.1.112`'ye sabitlemek (eski; kendini güncellemesi kapatılmalı);
  - topluluk yamalı yolu ([claude-code-termux](https://github.com/gtbuchanan/claude-code-termux)).

  Köprü hangi sürümün kurulu olduğunu gösterir.
- **Sunucularda SDK isteğe bağlı kalır:** ileride süreç içi MCP araçları gerekirse yalnız glibc sunucu köprüsünde değerlendirilir.

**Bitti sayılır:**
- Kip ve model değişikliği oturumu yeniden başlatmadan uygulanıyor.
- Kancalar tur başı ve tur sonunda çalışıyor.
- Bağlam doluluğu sohbette görünüyor.

### 5.3 Model yönlendirme ve maliyet takibi

**Yapılacaklar:**
- **Rol başına model:** plan ve zor iş için güçlü model, uygulama için orta model. Özet, commit mesajı, görev adı ve sınıflandırma için ucuz model. Proje ve görev başına ayarlanabilir.
- **Otomatik yönlendirme (isteğe bağlı, varsayılanı kapalı):**
  - Görev başlamadan önce ucuz bir model istemi "basit / orta / zor" diye sınıflandırır ve model buna göre seçilir.
  - Kullanıcı her zaman elle değiştirebilir. Seçimin nedeni görev kartında yazar.
- **Yedeğe geçiş:** kota dolunca (3. aşama) görev ayarlanan yedek ajana ya da modele geçer. Örneğin Claude → Codex, ya da ACP üzerinden başka bir sağlayıcı.
- **Maliyet ve jeton takibi:**
  - Kullanım ekranı görev, proje, ajan ve model bazında kırılım gösterir.
  - Claude'un `total_cost_usd` değeri zaten geliyor. Codex ve ACP ajanları için jeton sayıları kaydedilir; maliyet, bilinen fiyat tablosundan tahmin edilir ve "tahmini" diye işaretlenir.
- **Bütçe:** görev başına jeton ya da dolar sınırı konabilir. Sınıra yaklaşınca uyarı verilir, aşılınca görev durdurulur ve kullanıcıya sorulur.

**Bitti sayılır:**
- Bir haftalık kullanım hangi görev ve modelin ne kadar harcadığını gösteriyor.
- Kota dolunca kuyruk yedek ajanla sürüyor.

---

## Aşama 6: Uzak bağlantı için LifeOS hub

**Sorun:** Köprü profilleri başka makinedeki Atölye'ye SSH tüneliyle bağlanıyor. Bu, iki cihaz
birbirine SSH ile ulaşabildiğinde iyi çalışıyor. Telefon mobil veride, bilgisayar evde modem
arkasındayken ise port açmak ya da VPN kurmak gerekiyor. Eşleşme de SSH anahtarı ve sunucu
kaydı istiyor.

**Çözüm:** İki taraf da dışarıdaki tek bir aracıya (hub) giden bağlantı kurar; hub iki ucu
birbirine bağlar. Hub trafiği görmez: içerik iki cihaz arasında uçtan uca şifrelenir.

**Kapsam dışı:** Sunuculardaki işler (uzak oturum, `makineler` aracı, uzak köprü kurulumu)
SSH ile kalır. Hub yalnız "bir cihazdaki Atölye'den başka bir cihazın köprüsüne bağlanmak"
içindir. SSH tüneli seçeneği de olduğu gibi kalır.

**Yapılacaklar:**
- **Hub sunucusu (LifeOS sunucusunda):**
  - WebSocket aktarıcı: her cihaz kendi kimliğiyle bağlanır, eşleşmiş iki cihazın çerçevelerini
    birbirine iletir. İçeriği açmaz, saklamaz.
  - Kimlik: cihaz başına anahtar çifti; hub yalnız açık anahtarları ve eşleşmeleri bilir.
  - Sınırlar: cihaz başına bağlantı ve bant genişliği sınırı, boşta kalan bağlantıyı kapatma.
  - Folio'nun canlı paylaşım aracısının (`canli.lifeos.com.tr`) altyapısı incelenir; ortak
    kullanılabiliyorsa aynı servis genişletilir.
- **Eşleşme:**
  - Köprünün olduğu cihaz (bilgisayar) bir QR kodu gösterir: hub adresi, cihaz kimliği,
    tek kullanımlık eşleşme kodu ve açık anahtar.
  - Telefon tarar, kendi açık anahtarını gönderir. İki taraf kısa bir doğrulama kodu gösterir
    (aynı mı?), kullanıcı onaylar.
  - Eşleşme köprü profillerine "hub" türünde bir profil olarak eklenir. Ayarlar › Köprü
    profilleri'nden kaldırılabilir; kaldırınca hub'daki eşleşme de silinir.
- **Uçtan uca şifreleme:** Eşleşmede iki cihaz arasında ortak anahtar çıkarılır (X25519),
  çerçeveler ChaCha20-Poly1305 ile şifrelenir, sıra numarasıyla tekrar oynatma engellenir.
  Hub ele geçse bile ne içeriği okuyabilir ne de komut sokabilir.
- **Köprü tarafı:** Köprü hub'a giden bağlantıyı açık tutar (koparsa yeniden bağlanır).
  Hub'dan gelen, şifresi çözülmüş çerçeveyi yerel bir WebSocket istemcisi gibi işler. Var olan
  protokol ve olay akışı (kaçan olaylar dahil) aynen kullanılır.
- **Uygulama tarafı:** `KopruIstemci`'nin altına bir aktarım katmanı: doğrudan WebSocket ya da
  hub. Profil türüne göre seçilir; geri kalan uygulama farkı bilmez.
- **Bağlantı sırası:** Aynı ağda ya da SSH tüneli kurulabiliyorsa doğrudan bağlanılır; olmazsa
  hub'a düşülür. Pencere çubuğunda hangi yolun kullanıldığı görünür.
- **Dosyalar:** `/dosya` ve `/s/` (resim, PDF, HTML önizleme) de hub üzerinden, aynı
  şifreleme ile taşınır; büyük dosyalar parçalanır.

**Bitti sayılır:**
- Telefon mobil verideyken, bilgisayar evde port açılmamışken QR ile eşleşip bilgisayardaki
  oturumlara bağlanılıyor; onaylar ve bildirimler geliyor.
- Hub'ın kaydında yalnız cihaz kimlikleri ve şifreli çerçevelerin boyutu var.
- Eşleşme kaldırılınca o cihaz hub üzerinden bir daha bağlanamıyor.

---

## Aşama 7: Bağlı uygulamaların araçları (Folio'nun MCP'si)

**Durum:** Köprü 0.18.0'dan beri Folio, Atölye'nin izin ekranından aldığı ayrı anahtarla
köprüye bağlanıp Claude ve Codex'e soru sorabiliyor. Ama ajanın Folio'nun araçları (ajanda,
duruşmalar, dosyalar, mevzuat) yok: "bu hafta duruşmalarım neler?" sorusuna cevap veremiyor.
Masaüstünde Folio bunu kendi MCP sunucusunu CLI'a vererek yapıyor; telefonda Termux'taki CLI,
Folio'yu süreç olarak başlatamaz.

**Yapıldı (köprü 0.18.1):** HTTP sunucusu yerine köprü üzerinden aktarım seçildi; Folio'nun
araçları telefonda Folio sürecinin içinde kalır.
- Bağlı uygulama `oturum_ac`'a `mcp: "folio"` verir. Köprü ajana `--istemci-mcp` aktarıcısını
  MCP sunucusu olarak ekler (Claude'a `--mcp-config`, Codex'e `mcp_servers.folio`).
- Aktarıcı ajanın her JSON-RPC mesajını köprüye iletir; köprü onu uygulamaya
  `{"ev":"mcp","oturum","no","mesaj"}` olayı olarak gönderir. Uygulama
  `{"op":"mcp_yanit","oturum","no","mesaj"}` ile cevaplar. Uygulama bağlı değilse ya da
  120 saniyede cevap gelmezse ajana JSON-RPC hatası (-32000) döner.
- Bu sunucunun araç çağrıları köprüde onaylatılmaz; değiştiren araçlar Folio'da kendi onayına düşer.
- Yetenek adı `dis_mcp`; `hello` ve `durum` yanıtlarında `yetenekler` var.

**Bitti sayılır:**
- Folio'da Claude (Atölye) seçiliyken "bu hafta duruşmalarım neler?" sorusu Folio'nun
  ajandasından cevaplanıyor.
- MCP adresi 127.0.0.1 dışını gösteren bir istek köprüde reddediliyor.

---

## Bilerek ertelenenler

- Güvenlik: Tailscale/WireGuard, köprüde TLS, cihaz başına iptal edilebilir token.
- Telefondaki Atölye'nin ntfy yerine kendi push aboneliği (arka plan servisi).
- Konuşmanın da tur noktasına dönmesi (1. aşamanın ikinci adımı, 5.2'ye bağlı).
