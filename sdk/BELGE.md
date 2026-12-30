# Atölye Bağlantı: uygulamanı Atölye'nin ajanlarına bağla

Uygulaman, kullanıcının kurup giriş yaptığı Claude Code, Codex ve öteki ajanlara Atölye üzerinden soru sorar.
API anahtarı gerekmez. Yeni bir uygulama için Atölye'de değişiklik gerekmez.

**Sözleşme sürümü: 1.** Yeni alan ve işlem eklenmesi sürümü artırmaz; bilmediğin alanları yok say.

## Kullanıcı ne görür

1. Uygulamanda "Atölye'ye bağla"ya basar.
2. Atölye izin sorar: uygulamanın adı, ne için kullandığı, hangi ajanları istediği.
3. İzin verirse uygulaman ona özel bir anahtar alır. Atölye › Ayarlar › Ajanlar › Bağlı uygulamalar'dan modelini
   seçer ya da izni kaldırır.

Uygulaman yalnız kendi sohbetlerini görür. Projeler, dosyalar, sunucular ve öteki sohbetler kapalıdır.

Ajan da kısıtlıdır: komut çalıştıramaz, dosya okuyup yazamaz; yalnız gönderdiğin metinle, web aramasıyla ve
uygulamanın kendi araçlarıyla (`mcp`) çalışır. Kullanıcı Bağlı uygulamalar'dan "Komut çalıştırabilsin, dosyalarıma
erişebilsin"i açarsa `mod` olarak `otomatik`, `duzenle`, `plan` da geçerli olur; kapalıyken her istek `sor` sayılır.

## Hazır istemciler

| Nerede | Paket |
|---|---|
| Flutter (Android, Linux, Windows, macOS) | [`atolye_baglanti`](atolye_baglanti) |
| Python (bilgisayar) | [`python/atolye_baglanti.py`](python/atolye_baglanti.py) |
| Başka diller | Aşağıdaki iletileri WebSocket ile gönder |

```yaml
dependencies:
  atolye_baglanti:
    git:
      url: https://github.com/07erkanoz/kodlama.git
      path: sdk/atolye_baglanti
```

Kullanımı: [`atolye_baglanti/example/main.dart`](atolye_baglanti/example/main.dart).

## İzin almak

### Android

`startActivityForResult` ile aç (başka türlü açılırsa reddedilir; uygulamayı Android tanıtır):

```kotlin
val niyet = Intent("tr.com.lifeos.atolye.KOPRU_BAGLAN").setPackage("tr.com.lifeos.atolye")
    .putExtra("aciklama", "Notlarını özetler")   // isteğe bağlı
    .putExtra("ajanlar", "claude,codex")          // isteğe bağlı
    .putExtra("model", "opus").putExtra("effort", "high") // öneri, isteğe bağlı
```

Manifest'e ekle: `<queries><package android:name="tr.com.lifeos.atolye"/></queries>`

- `RESULT_OK`: `port` (int), `token`, `surum`, `protokol` (int).
- `RESULT_CANCELED`: `hata` (kullanıcıya gösterilir), `kod`.
- Köprüye ulaşamıyorsan aynı ekranı `uyandir` = `true` ile aç: izin varsa sorulmaz, köprü başlatılır, güncel
  `port` ve `token` döner.

### Bilgisayar

Köprünün portu `~/.atolye/kopru.port` dosyasındadır (yoksa 8765). WebSocket aç, ilk ileti olarak gönder:

```json
{"no": 1, "op": "izin_iste", "ad": "Notlarım", "kimlik": "com.ornek.notlarim",
 "aciklama": "Notları özetler", "ajanlar": ["claude"], "model": "opus"}
```

İzin penceresi açık olan Atölye'de çıkar (telefondan bağlıysa telefonda). 120 saniye beklenir. Yanıt:
`{"no": 1, "sonuc": {"token": "…", "port": 8765, "protokol": 2}}`. Her yeni izinde anahtar değişir.

Web sayfaları bağlanamaz: `Origin` gönderen bağlantı reddedilir.

## Bağlanmak ve sormak

`ws://127.0.0.1:<port>`. Köprü kapalıyken portu başka bir program tutabilir; bu yüzden anahtar gönderilmez, iki taraf
da onu bildiğini kanıtlar (`protokol` 2, köprü 0.74+). `imza(x)` = `x`'in anahtarla HMAC-SHA256'sı, küçük harf onaltılık:

1. `{"no": 1, "op": "selam", "iz": imza("atolye-iz")'nin ilk 16 harfi, "n": rastgele 16 bayt (onaltılık)}`
2. Yanıt: `{"no": 1, "sonuc": {"n": "…", "kanit": "…"}}`. `kanit`, `imza("kopru|<senin n>|<köprünün n>")` değilse
   bağlantıyı kapat: karşıdaki Atölye değil.
3. `{"no": 2, "op": "hello", "kanit": imza("uygulama|<senin n>|<köprünün n>")}`

`ak1_` ile başlayan anahtarla hep böyle bağlan. Eski köprüler (`protokol` 1) yalnız
`{"no": 1, "op": "hello", "token": "…"}` bilir; yeni köprü bunu da kabul eder. `hello` yanıtında `protokol`, `ajanlar`
(`ad`, `kurulu`, `giris`), `kotalar` ve `yetenekler` gelir.

Her isteğe kendi `no`'nu ver. Yanıt aynı `no` ile `sonuc` ya da `hata` + `kod` taşır. `ev` alanı olan ileti olaydır.

| `op` | Alanlar | Yanıt |
|---|---|---|
| `tek_tur` | `ajan` (claude, codex), `metin`, `model?`, `effort?`, `sure?` (sn, en çok 600) | `{metin}`; araçsız, geçmişsiz |
| `tek_tur_durdur` | `hedef` (durdurulacak isteğin `no`'su) | |
| `oturum_ac` | `ajan`, `mod: "sor"`, `model?`, `effort?`, `baslik?`, `mcp?` | `{oturum: {id}}` |
| `gonder` | `oturum`, `metin` | yanıt olaylarla gelir |
| `onay` | `oturum`, `rid`, `karar` (`izin`, `hep`, `red`) | |
| `durdur`, `gecmis`, `oturum_sil` | `oturum` | |
| `oturumlar`, `modeller` (`ajan`), `durum` | | |

| `ev` | Anlamı |
|---|---|
| `parca` | `anahtar` bloğuna eklenecek `metin` |
| `metin` | `anahtar` bloğunun bütünü |
| `arac`, `arac_sonuc` | ajan bir araç kullandı |
| `onay` | ajan izin istiyor: `rid`, `arac`, `ozet`. **Kullanıcıya sor**, kendiliğinden onaylama |
| `bitti` | tur bitti; `hata` doluysa başarısız |
| `kota` | kullanım sınırları değişti |

Son `arac` olayından sonraki metin blokları yanıttır.

**Kendi araçların:** `oturum_ac`'a `mcp: "uygulamam"` verirsen ajan uygulamanın MCP araçlarını kullanır. İletiler `mcp`
olayıyla gelir (`no`, `mesaj`: JSON-RPC); yanıtını `mcp_yanit` (`oturum`, `no`, `mesaj`) ile 120 saniyede ver.
`no` burada köprünün numarasıdır; yalnız `ev`'i olmayan iletileri isteklerinle eşleştir.

## Hata kodları

Metin kullanıcının dilindedir ve değişebilir. Kararını `kod`'a göre ver.

| `kod` | Ne yapmalı |
|---|---|
| `izin_yok` | anahtarı unut, yeniden izin iste (bağlantı 4401 ile kapanabilir) |
| `izin_verilmedi` | kullanıcı reddetti; kendiliğinden yeniden sorma |
| `atolye_kapali`, `kopru_kapali` | Atölye'yi açmasını söyle |
| `kurulu_degil` | Atölye kurulmamış |
| `mesgul` | biraz sonra yeniden dene |
| `yetki_yok` | bu ajan yalnız kullanıcının komut ve dosya yetkisi verdiği uygulamaya açık; claude ya da codex kullan |
| `ajan_yok` | ajan bu cihazda yok; başka ajan seç |
| `oturum_yok` | sohbet silinmiş; yeni sohbet aç |
| `zaman_asimi`, `durduruldu` | tur bitmedi |
| `islem_kapali` | bu işlem uygulamalara kapalı |
| `android_izin_ekrani` | telefonda `izin_iste` yerine izin ekranını kullan |
| `gecersiz_istek`, `ajan_hatasi` | `hata` metnini göster |

Köprü 0.58.0'dan önce `kod` yoktur; yetkisiz bağlantıda `hata` tam olarak `yetkisiz`'dir.

## Model

Sıra: kullanıcının Atölye'de seçtiği model, isteğindeki `model`, bağlanırken önerdiğin model, ajanın varsayılanı.
Bu sıra Claude içindir; öteki ajanlarda isteğindeki `model` kullanılır.
