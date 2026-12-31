#!/data/data/com.termux/files/usr/bin/bash
# Atölye kurulumu — Termux içinde çalışır.
#
# İki aşama vardır:
#
#   onyukleme  Kullanıcının Termux'a tek satırla yapıştırdığı kısım: depoları günceller,
#              Python'u kurar, köprüyü indirip başlatır, uygulamanın Termux'a komut
#              gönderebilmesi için allow-external-apps'i açar ve Atölye'ye geri döner.
#              Birkaç dakika sürer.
#   paketler   Köprü başladıktan sonra uygulamanın köprü üzerinden çalıştırdığı kısım:
#              geliştirme araçları ve seçilen ajanlar. Çıktısı uygulamada canlı görünür;
#              kullanıcı Termux'u açmaz. Tekrar çalıştırmak güvenlidir.
#   hepsi      İkisi art arda (elle çalıştırma, eski uygulamalarla uyum).
#
# Uygulama betiği telefonun kendi içinden (127.0.0.1) sunar; ilk satır:
#   curl -fsS http://127.0.0.1:PORT/ANAHTAR | bash
# Hiçbir hesap bilgisi istenmez; giriş her CLI'ın kendi akışıyla, tarayıcıda yapılır.

set -euo pipefail

KAYNAK="${ATOLYE_KAYNAK:-}"
TOKEN=""
AJANLAR="claude"
ASAMA="hepsi"
while [ $# -gt 0 ]; do
  case "$1" in
    --token) TOKEN="$2"; shift 2 ;;
    --ajan) AJANLAR="$2"; shift 2 ;;
    --kaynak) KAYNAK="$2"; shift 2 ;;
    --asama) ASAMA="$2"; shift 2 ;;
    *) echo "bilinmeyen seçenek: $1" >&2; exit 2 ;;
  esac
done

adim() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
tamam() { printf '\033[1;32m✓ %s\033[0m\n' "$*"; }
uyar() { printf '\033[1;33m! %s\033[0m\n' "$*"; }

if [ -z "${PREFIX:-}" ] || [ ! -d "$PREFIX" ]; then
  echo "Bu script Termux içinde çalışmalı." >&2
  exit 1
fi

# Sorusuz apt: yükseltmede "yapılandırma dosyası değişti" sorusunda takılmasın.
export DEBIAN_FRONTEND=noninteractive
APT=(apt-get -y -o Dpkg::Options::=--force-confnew)
KOPRU_KLASORU="$HOME/.atolye/kopru"

# Uygulama arka plana düşünce kendi sunucusu uzun süre yanıt vermeyebilir: köprü
# ve rehber, uzun işlerden ÖNCE, ilk saniyelerde alınır.
dosyalari_al() {
  adim "Atölye köprüsü alınıyor"
  mkdir -p "$KOPRU_KLASORU" "$HOME/projeler"
  if [ -n "$KAYNAK" ]; then
    curl -fsS "$KAYNAK/atolye_kopru.py" -o "$KOPRU_KLASORU/atolye_kopru.py.yeni"
    mv -f "$KOPRU_KLASORU/atolye_kopru.py.yeni" "$KOPRU_KLASORU/atolye_kopru.py"
    # ajanlara verilen Termux rehberi (paket kurma, Termux'a özgü sorunlar)
    curl -fsS "$KAYNAK/termux_rehberi.md" -o "$KOPRU_KLASORU/termux_rehberi.md" || uyar "ajan rehberi indirilemedi"
  elif [ -f "$(dirname "$0")/atolye_kopru.py" ]; then
    cp "$(dirname "$0")/atolye_kopru.py" "$KOPRU_KLASORU/"
    cp "$(dirname "$0")/termux_rehberi.md" "$KOPRU_KLASORU/" 2>/dev/null || true
  else
    echo "köprü dosyası bulunamadı (--kaynak verilmedi)" >&2
    exit 1
  fi
  tamam "köprü dosyaları hazır"
}

dis_uygulamalara_izin() {
  adim "Uygulamanın Termux'a komut gönderme izni"
  mkdir -p "$HOME/.termux"
  local props="$HOME/.termux/termux.properties"
  touch "$props"
  if grep -q '^\s*allow-external-apps' "$props"; then
    sed -i 's/^\s*allow-external-apps.*/allow-external-apps = true/' "$props"
  else
    echo "allow-external-apps = true" >> "$props"
  fi
  command -v termux-reload-settings >/dev/null && termux-reload-settings || true
  tamam "allow-external-apps = true"
}

kopruyu_baslat() {
  cat > "$PREFIX/bin/atolye-kopru" <<'SH'
#!/data/data/com.termux/files/usr/bin/bash
# Atölye köprüsünü başlatır; zaten çalışıyorsa bir şey yapmaz.
if curl -fsS -m 2 "http://127.0.0.1:${ATOLYE_PORT:-8765}/saglik" >/dev/null 2>&1; then
  exit 0
fi
command -v termux-wake-lock >/dev/null && termux-wake-lock
mkdir -p "$HOME/.atolye"
exec python "$HOME/.atolye/kopru/atolye_kopru.py" "$@" >>"$HOME/.atolye/kopru.log" 2>&1
SH
  chmod +x "$PREFIX/bin/atolye-kopru"

  if [ -n "$TOKEN" ]; then
    python "$KOPRU_KLASORU/atolye_kopru.py" --token "$TOKEN" --token-goster >/dev/null
  fi

  adim "Köprü başlatılıyor"
  nohup atolye-kopru >/dev/null 2>&1 &
  sleep 2
  if curl -fsS -m 3 "http://127.0.0.1:${ATOLYE_PORT:-8765}/saglik" >/dev/null; then
    tamam "köprü çalışıyor (127.0.0.1:${ATOLYE_PORT:-8765})"
  else
    uyar "köprü başlamadı: ~/.atolye/kopru.log dosyasına bakın"
    return 1
  fi
}

# Termux'tan Atölye'ye geri dön (bulunamazsa ya da izin verilmezse sessizce geç).
atolyeye_don() {
  command -v am >/dev/null 2>&1 || return 0
  am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER \
    -f 0x10200000 -n tr.com.lifeos.atolye/.MainActivity >/dev/null 2>&1 || true
}

# Paketler depodan gerçekten görünüyor mu? (kurulu olması yetmez, listesi inmiş olmalı)
depo_hazir() {
  local cikti
  cikti="$(apt-cache madison python 2>/dev/null)" || return 1
  [ -n "$cikti" ]
}

ayna_yaz() {
  local d="$PREFIX/etc/apt"
  if [ -f "$d/sources.list.d/main.sources" ]; then
    sed -i "s|^[[:space:]]*URIs:.*|URIs: $1|" "$d/sources.list.d/main.sources"
  else
    mkdir -p "$d"
    echo "deb $1 stable main" > "$d/sources.list"
  fi
}

# "apt update" listeyi indiremese de başarılı dönebilir (yalnız uyarı yazar); sonraki kurulum o zaman
# "Unable to locate package python" der. Liste gerçekten inene kadar resmi aynalar sırayla denenir; ikinci
# turda yalnız IPv4 kullanılır (bazı ağlarda IPv6 adresi var ama çalışmıyor).
depoyu_tazele() {
  if pkg update -y && depo_hazir; then return 0; fi
  # Termux'un başka bir dağıtımı (Play Store) kendi deposunu kullanır: ona bu aynalar yazılmaz.
  local kaynaklar
  kaynaklar="$(cat "$PREFIX/etc/apt/sources.list" "$PREFIX/etc/apt/sources.list.d/main.sources" 2>/dev/null \
    | grep -E '^[[:space:]]*(deb|URIs:)[[:space:]]' || true)"
  if [ -n "$kaynaklar" ] && [[ "$kaynaklar" != *termux-main* ]]; then
    uyar "bu Termux'un deposunda paketler bulunamadı. Play Store'daki Termux'u kaldırıp Atölye'nin önerdiği sürümü (GitHub ya da F-Droid) kur."
    return 1
  fi
  uyar "paket listesi inmedi; başka aynalar deneniyor"
  local ayna ipv4
  for ipv4 in false true; do
    for ayna in https://packages-cf.termux.dev/apt/termux-main https://packages.termux.dev/apt/termux-main \
      https://grimler.se/termux/termux-main; do
      echo "Deneniyor: $ayna"
      ayna_yaz "$ayna"
      "${APT[@]}" -o Acquire::ForceIPv4=$ipv4 -o Acquire::Retries=1 \
        -o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 update || true
      if depo_hazir; then
        if [ "$ipv4" = true ]; then
          mkdir -p "$PREFIX/etc/apt/apt.conf.d"
          echo 'Acquire::ForceIPv4 "true";' > "$PREFIX/etc/apt/apt.conf.d/98atolye-ipv4"
        fi
        tamam "paket listesi indi"
        return 0
      fi
    done
  done
  return 1
}

# Bütün paketleri yükseltir. İlk kurulumda "apt" paketi de yükselir ve --force-confnew yüzünden depo adresini
# (sources.list) kendi varsayılanıyla değiştirir: inmiş liste eski aynanın olduğundan hiçbir paket bulunamaz
# (23.12.2026: "Unable to locate package python"). Adres değiştiyse liste yeniden indirilir.
yukselt() {
  local sonuc=0
  "${APT[@]}" full-upgrade || sonuc=1
  if ! depo_hazir; then
    echo "Yükseltme depo adresini değiştirdi; paket listesi yeniden indiriliyor"
    depoyu_tazele || sonuc=1
  fi
  return $sonuc
}

# Termux yarım yükseltmeyi desteklemez: depo tazelenip yalnız bazı paketler kurulursa yenileri, yükseltilmeyen
# kütüphaneleri arar (22.12.2026: nodejs ve git yeni openssl'in libcrypto.so.4'ünü istedi, openssl eski kaldı;
# node, git ve Claude kurulumu çalışmaz oldu). Depo her tazelenişte paketlerin hepsi yükseltilir.
tazele() {
  depoyu_tazele || return 1
  local sonuc=0
  yukselt || { uyar "bazı paketler yükseltilemedi; onarılıyor"; onar || sonuc=1; }
  kopru_kitapligi
  return $sonuc
}

# Yükseltme Python'u yeni sürüme geçirdiyse köprünün kitaplığı eskisinde kalır: köprü bir sonraki açılışta başlamaz.
kopru_kitapligi() {
  python -c 'import websockets.asyncio.server' >/dev/null 2>&1 && return 0
  pip install --upgrade --quiet websockets || uyar "köprünün kitaplığı (websockets) kurulamadı"
}

# Kırık kurulumu (yarım yükseltme, yarım kalmış dpkg) onarır.
onar() {
  dpkg --configure -a || true
  "${APT[@]}" --fix-broken install || true
  local sonuc=0
  yukselt || sonuc=1
  kopru_kitapligi
  return $sonuc
}

# Program "CANNOT LINK" diyorsa (eksik kütüphane) önce onarılır, sonra yeniden denenir.
calisiyor_mu() {
  local cikti
  cikti="$("$@" 2>&1)" && return 0
  case "$cikti" in
    *"CANNOT LINK"*|*"not found: needed by"*)
      uyar "$1 eksik bir kütüphane istiyor (yarım yükseltme); paketler onarılıyor"
      onar && "$@" >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}

faz_onyukleme() {
  dosyalari_al
  dis_uygulamalara_izin

  adim "Termux depoları güncelleniyor (apt update)"
  if ! depoyu_tazele; then
    uyar "Termux'un paket listesi indirilemedi, bu yüzden Python kurulamıyor. İnternet bağlantısını kontrol et (VPN ya da özel DNS varsa kapat), sonra komutu yeniden yapıştır."
    exit 1
  fi

  adim "Paketler yükseltiliyor (apt upgrade)"
  yukselt || uyar "bazı paketler yükseltilemedi, devam ediliyor"

  # Ajanlar da paket kuracak: apt her zaman sorusuz çalışsın, kullanıcının
  # değiştirdiği yapılandırma dosyaları korunsun.
  mkdir -p "$PREFIX/etc/apt/apt.conf.d"
  cat > "$PREFIX/etc/apt/apt.conf.d/99atolye" <<'APT'
// Atölye: ajanların kurduğu paketler soru sormadan kurulsun.
APT::Get::Assume-Yes "true";
Dpkg::Options { "--force-confdef"; "--force-confold"; };
APT

  adim "Python kuruluyor"
  "${APT[@]}" install python curl
  pip install --upgrade --quiet websockets
  tamam "python $(python --version 2>&1 | cut -d' ' -f2)"

  kopruyu_baslat
}

# Termux'ta Node "android" platformu görünür; npm'in ajan paketleri ise yalnız
# linux için derlenmiş program taşır. Bu yüzden:
#   Codex  : Termux paket deposundan kurulur
#   Claude : resmi linux paketi indirilir, Termux'un glibc deposuyla çalıştırılır
case "$(uname -m)" in
  aarch64) NPM_CPU=arm64; GLIBC_LD=ld-linux-aarch64.so.1 ;;
  x86_64) NPM_CPU=x64; GLIBC_LD=ld-linux-x86-64.so.2 ;;
  *) NPM_CPU=""; GLIBC_LD="" ;;
esac

# glibc ile çalışan programların ortak hazırlığı (Claude, OpenCode).
glibc_ortami() {
  # glibc'nin ad çözümü için (Android'de /etc/resolv.conf yok).
  mkdir -p "$PREFIX/glibc/etc" "$HOME/.atolye"
  [ -s "$PREFIX/glibc/etc/resolv.conf" ] || printf 'nameserver 8.8.8.8\nnameserver 1.1.1.1\n' > "$PREFIX/glibc/etc/resolv.conf"
  # Termux'un LD_PRELOAD'ı (bionic) glibc sürecine yüklenemez: program için
  # kaldırılır, programın açtığı kabuklara BASH_ENV ile geri verilir.
  cat > "$HOME/.atolye/termux-ortam.sh" <<'SH'
[ -n "$ATOLYE_LD_PRELOAD" ] && export LD_PRELOAD="$ATOLYE_LD_PRELOAD"
SH
}

# Hat ölünce curl sonsuza dek bekler: yarım dakika veri gelmezse bırakıp yeniden dener. Resmi kurulum betiklerinin
# kendi curl'leri de bu ayarı okur; kullanıcının curl ayarı (vekil gibi) korunur.
curl_ayarla() {
  local c
  # Geçici dosyaların hepsi burada (TMPDIR): iptalde de silinir; zorla kapatılandan kalan sonraki kurulumda.
  find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'atolye-kur.*' -user "$(id -u)" -mmin +120 -exec rm -rf {} + 2>/dev/null || true
  CURL_HOME_YENI="$(mktemp -d "${TMPDIR:-/tmp}/atolye-kur.XXXXXX")" && mkdir "$CURL_HOME_YENI/tmp" \
    || { echo "! geçici klasör açılamadı (disk dolu olabilir)"; exit 1; }
  trap 'rm -rf "$CURL_HOME_YENI"' EXIT
  for c in "${CURL_HOME:-}/.curlrc" "${XDG_CONFIG_HOME:-$HOME/.config}/curlrc" "$HOME/.curlrc"; do
    if [ -f "$c" ]; then cat "$c"; echo; break; fi
  done > "$CURL_HOME_YENI/.curlrc"
  printf '%s\n' 'connect-timeout = 20' 'speed-limit = 1000' 'speed-time = 30' 'retry = 3' 'retry-delay = 2' >> "$CURL_HOME_YENI/.curlrc"
  export CURL_HOME="$CURL_HOME_YENI" TMPDIR="$CURL_HOME_YENI/tmp" npm_config_fetch_timeout=60000 npm_config_fetch_retries=3
}

# Büyük dosya: indir ADRES DOSYA. Kesilirse kaldığı yerden sürer, inen miktar yazılır.
indir() {
  local i pid kod boy eski=0 son=$SECONDS yazilan=0
  rm -f "$2"
  for i in 1 2 3 4 5 6 7 8; do
    curl -fsSL --connect-timeout 20 --speed-limit 1000 --speed-time "${ATOLYE_BEKLE:-30}" --retry 0 -C - -w '%{http_code}' -o "$2" "$1" > "$2.kod" &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
      sleep 1
      boy="$(stat -c %s "$2" 2>/dev/null || echo 0)"
      if [ $((boy / 1048576)) -ge $((yazilan + 5)) ]; then yazilan=$((boy / 1048576)); echo "↓ $yazilan MB"
      elif [ "$boy" != "$eski" ] && [ $((SECONDS - son)) -ge 30 ]; then echo  # yavaş ama sürüyor: köprü durdurmasın
      else continue; fi
      eski="$boy"; son=$SECONDS
    done
    kod=0; wait "$pid" || kod=$?
    # 416: sunucu sürdürmeyi reddetti; curl bunu "zaten inmiş" sayıp yarım dosyayla 0 döner.
    case "$(cat "$2.kod")" in 416) kod=33 ;; esac
    rm -f "$2.kod"
    [ "$kod" = 0 ] && return 0
    case "$kod" in 22|33) rm -f "$2"; yazilan=0 ;; esac  # sunucu kaldığı yerden sürdürmüyor: baştan
    [ "$i" = 8 ] || echo "↻ bağlantı kesildi, sürdürülüyor ($i)"
    sleep $((i * 2))
  done
  return 1
}

# npm'in yayımladığı özet (sha512-…) inen dosyanınki mi
ozet_tamam() {
  node -e 'const [f, o] = process.argv.slice(1), i = o.indexOf("-"), h = require("crypto").createHash(o.slice(0, i));
require("fs").createReadStream(f).on("data", d => h.update(d)).on("end", () => process.exit(h.digest("base64") === o.slice(i + 1) ? 0 : 1))' \
    "$1" "$2" || { uyar "indirilen paket bozuk"; return 1; }
}

claude_kur() {
  if [ -z "$NPM_CPU" ]; then
    uyar "Claude Code bu işlemcide desteklenmiyor: $(uname -m)"
    return 1
  fi
  # Önceki denemeden kalan, Termux'ta çalışmayan npm kurulumunu kaldır.
  npm uninstall -g @anthropic-ai/claude-code >/dev/null 2>&1 || true

  echo "Termux glibc deposu ve araçları kuruluyor…"
  "${APT[@]}" install glibc-repo || return 1
  tazele || return 1
  "${APT[@]}" install glibc-runner patchelf || return 1
  local glibc="$PREFIX/glibc" ld="$PREFIX/glibc/lib/$GLIBC_LD"
  if [ ! -f "$ld" ]; then
    uyar "glibc yükleyicisi bulunamadı: $ld"
    return 1
  fi

  local surum paket bilgi gecici hedef="$HOME/.atolye/claude"
  surum="$(npm view @anthropic-ai/claude-code version)" || return 1
  paket="@anthropic-ai/claude-code-linux-$NPM_CPU@$surum"
  echo "İndiriliyor: $paket (yaklaşık 100 MB, açılınca 350 MB)…"
  bilgi="$(npm view "$paket" dist.tarball dist.integrity --json)" || return 1
  gecici="$(mktemp -d)"
  if ! { indir "$(node -p 'JSON.parse(process.argv[1])["dist.tarball"]' "$bilgi")" "$gecici/p.tgz" \
         && ozet_tamam "$gecici/p.tgz" "$(node -p 'JSON.parse(process.argv[1])["dist.integrity"]' "$bilgi")" \
         && tar xzf "$gecici/p.tgz" -C "$gecici"; }; then
    rm -rf "$gecici"
    return 1
  fi
  mkdir -p "$hedef"
  mv -f "$gecici/package/claude" "$hedef/claude.yeni"
  rm -rf "$gecici"
  # Programın yükleyicisini Termux'un glibc'sine yönlendir.
  patchelf --set-interpreter "$ld" --set-rpath "$glibc/lib" "$hedef/claude.yeni" || return 1
  chmod 755 "$hedef/claude.yeni"
  mv -f "$hedef/claude.yeni" "$hedef/claude"

  glibc_ortami
  cat > "$PREFIX/bin/claude" <<SH
#!$PREFIX/bin/sh
# Atölye: Claude Code'un resmi linux paketi, Termux glibc ile.
export ATOLYE_LD_PRELOAD="\${LD_PRELOAD:-}"
export BASH_ENV="\$HOME/.atolye/termux-ortam.sh"
export DISABLE_AUTOUPDATER=1
unset LD_PRELOAD
exec "\$HOME/.atolye/claude/claude" "\$@"
SH
  chmod 755 "$PREFIX/bin/claude"
  hash -r
  claude --version
}

# Antigravity: Google'ın resmi kurulum betiği Termux'u tanır ve Android (Bionic) derlemesini
# ~/.local/bin/agy'ye kurar; köprü PATH'e ~/.local/bin'i ekler, yine de $PREFIX/bin'e bağ konur.
agy_kur() {
  "${APT[@]}" install curl || return 1
  if [ -x "$HOME/.local/bin/agy" ]; then
    echo "Antigravity kurulu; güncelleniyor…"
    "$HOME/.local/bin/agy" update || true
  else
    indir https://antigravity.google/cli/install.sh "$TMPDIR/agy.sh" && bash "$TMPDIR/agy.sh" || return 1
  fi
  [ -x "$HOME/.local/bin/agy" ] || { uyar "agy kurulamadı: $HOME/.local/bin/agy yok"; return 1; }
  ln -sf "$HOME/.local/bin/agy" "$PREFIX/bin/agy"
  hash -r
  agy --version
}

# OpenCode: Android derlemesi yok. Resmi linux paketi (Bun ile derlenmiş tek dosya)
# Termux'un glibc'siyle çalışır. Yükleyici yolu yerinde yamalanır: patchelf
# bölümleri kaydırıp bu tür programları bozuyor. Yolun kendisi programın içinde
# kaldığı için OpenCode'un kendini yeniden açtığı arka plan sunucusu da çalışır.
opencode_kur() {
  if [ -z "$NPM_CPU" ]; then
    uyar "OpenCode bu işlemcide desteklenmiyor: $(uname -m)"
    return 1
  fi
  echo "Termux glibc deposu ve araçları kuruluyor…"
  "${APT[@]}" install glibc-repo || return 1
  tazele || return 1
  "${APT[@]}" install glibc-runner python curl ripgrep || return 1
  local ld="$PREFIX/glibc/lib/$GLIBC_LD" hedef="$HOME/.atolye/opencode" gecici bilgi ad url ozet
  if [ ! -f "$ld" ]; then
    uyar "glibc yükleyicisi bulunamadı: $ld"
    return 1
  fi
  ad="opencode-linux-$NPM_CPU.tar.gz"
  bilgi="$(curl -fsSL https://api.github.com/repos/anomalyco/opencode/releases/latest)" || return 1
  read -r url ozet < <(printf '%s' "$bilgi" | python -c '
import json, sys
d = json.load(sys.stdin)
a = next(x for x in d["assets"] if x["name"] == sys.argv[1])
print(a["browser_download_url"], (a.get("digest") or "").removeprefix("sha256:"))
' "$ad") || { uyar "OpenCode sürümü bulunamadı"; return 1; }
  echo "İndiriliyor: $ad (yaklaşık 130 MB, açılınca 270 MB)…"
  gecici="$(mktemp -d)"
  if ! indir "$url" "$gecici/$ad"; then
    rm -rf "$gecici"; return 1
  fi
  if [ -n "$ozet" ] && ! echo "$ozet  $gecici/$ad" | sha256sum -c --status; then
    uyar "İndirilen OpenCode doğrulanamadı (SHA-256 eşleşmedi)"
    rm -rf "$gecici"; return 1
  fi
  tar xzf "$gecici/$ad" -C "$gecici" opencode || { rm -rf "$gecici"; return 1; }
  python - "$gecici/opencode" "$ld" <<'PY' || { rm -rf "$gecici"; return 1; }
# ELF64 programının yükleyicisini (PT_INTERP) yerinde değiştirir: hiçbir bayt kaydırılmaz.
# Yeni yol, ilk PT_LOAD bölümünün sonundaki hizalama boşluğuna yazılır; PT_INTERP oraya
# yönlendirilir. patchelf bölümleri kaydırıp tek dosyalık Bun programlarını bozuyor.
import struct, sys
yol, yeni = sys.argv[1], sys.argv[2].encode() + b"\0"
with open(yol, "r+b") as f:
    v = bytearray(f.read())
    if v[:4] != b"\x7fELF" or v[4] != 2 or v[5] != 1:
        sys.exit("64 bit küçük sonlu ELF değil")
    phoff, = struct.unpack_from("<Q", v, 0x20)
    phsize, phnum = struct.unpack_from("<HH", v, 0x36)
    bolumler = []
    for i in range(phnum):
        o = phoff + i * phsize
        bolumler.append((o,) + struct.unpack_from("<IIQQQQQQ", v, o))
    interp = next((b for b in bolumler if b[1] == 3), None)
    yuk = sorted((b for b in bolumler if b[1] == 1), key=lambda b: b[3])
    if not interp or not yuk:
        sys.exit("PT_INTERP ya da PT_LOAD yok")
    eski = bytes(v[interp[3]:interp[3] + interp[6]])
    if eski == yeni:
        print("zaten yamalı"); sys.exit(0)
    if len(yeni) <= interp[6]:  # sığıyorsa olduğu yere
        v[interp[3]:interp[3] + interp[6]] = yeni.ljust(interp[6], b"\0")
        struct.pack_into("<QQ", v, interp[0] + 32, len(yeni), len(yeni))
    else:
        o, tip, bay, off, va, pa, fs, ms, hiza = yuk[0]
        son = off + fs
        sonraki = min([b[3] for b in bolumler if b[3] >= son and b[6] > 0 and b is not yuk[0]] + [len(v)])
        sonraki_va = min([b[4] for b in yuk[1:] if b[4] > va] + [1 << 63])
        if fs != ms or son + len(yeni) > sonraki or va + fs + len(yeni) > sonraki_va \
                or any(v[son:son + len(yeni)]):
            sys.exit("ilk PT_LOAD'ın sonunda yer yok")
        v[son:son + len(yeni)] = yeni
        struct.pack_into("<QQQQ", v, interp[0] + 8, son, va + fs, va + fs, len(yeni))
        struct.pack_into("<Q", v, interp[0] + 40, len(yeni))  # p_memsz
        struct.pack_into("<QQ", v, o + 32, fs + len(yeni), ms + len(yeni))  # PT_LOAD büyür
    f.seek(0); f.write(v)
print("yamalandı:", sys.argv[2])
PY
  mkdir -p "$hedef"
  chmod 755 "$gecici/opencode"
  mv -f "$gecici/opencode" "$hedef/opencode"
  rm -rf "$gecici"
  glibc_ortami
  cat > "$PREFIX/bin/opencode" <<SH
#!$PREFIX/bin/sh
# Atölye: OpenCode'un resmi linux paketi, Termux glibc ile.
export ATOLYE_LD_PRELOAD="\${LD_PRELOAD:-}"
export BASH_ENV="\$HOME/.atolye/termux-ortam.sh"
unset LD_PRELOAD
exec "\$HOME/.atolye/opencode/opencode" "\$@"
SH
  chmod 755 "$PREFIX/bin/opencode"
  hash -r
  # --version açılışta biten bir komut; Bun'un çalışma zamanı ancak gerçek işte
  # çöker. Model listesi sunucuyu açar: çalıştığını o gösterir.
  opencode --version && timeout 120 opencode models >/dev/null
}

codex_kur() {
  # Eski npm kurulumu aynı komut yolunu kullanır.
  if [ -L "$PREFIX/bin/codex" ]; then
    local hedef
    hedef="$(readlink "$PREFIX/bin/codex")" || return 1
    case "$hedef" in
      */node_modules/@openai/codex/*) npm uninstall -g @openai/codex || return 1 ;;
    esac
  fi
  "${APT[@]}" install codex || return 1
  hash -r
  "$PREFIX/bin/codex" --version || return 1

  # Android uygulamaları zaten yalıtılmıştır; Codex'in kum aracı bubblewrap
  # burada çalışmaz (Linux namespace izni yok). Komutlar kumsuz çalışsın;
  # onaylar yine onay politikasına göre sorulur.
  local ayar="$HOME/.codex/config.toml"
  mkdir -p "$HOME/.codex"
  touch "$ayar"
  if ! grep -q '^[[:space:]]*sandbox_mode' "$ayar"; then
    # üst düzey anahtar, ilk [tablo]dan önce gelmeli: dosyanın başına yaz
    { printf '# Atölye: Android/Termux, bubblewrap kullanılamaz\nsandbox_mode = "danger-full-access"\n\n'; cat "$ayar"; } > "$ayar.yeni"
    mv -f "$ayar.yeni" "$ayar"
  fi

  # Etkileşimli codex arka plan sunucusu (daemon) açmaya çalışır; o da
  # bubblewrap ister. Termux'ta etkileşimli kullanım --no-daemon ile.
  local rc="$HOME/.bashrc"
  touch "$rc"
  if ! grep -q 'atolye-codex' "$rc"; then
    cat >> "$rc" <<'RC'

# atolye-codex: Android'de Codex'in arka plan sunucusu çalışmaz
codex() {
  case "${1:-}" in
    exec|e|review|login|logout|mcp|mcp-server|app-server|remote-control|completion|update|doctor|sandbox|debug|apply|a|cloud|features|help|plugin|--version|-V|--help|-h)
      command codex "$@" ;;
    resume|fork)
      local alt="$1"; shift; command codex "$alt" --no-daemon "$@" ;;
    *)
      command codex --no-daemon "$@" ;;
  esac
}
RC
  fi
}

faz_paketler() {
  curl_ayarla
  adim "Depo tazeleniyor, paketler yükseltiliyor"
  tazele || uyar "paketlerin hepsi yükseltilemedi, devam ediliyor"

  adim "Geliştirme araçları kuruluyor (Node.js, Git, GitHub CLI, OpenSSH)"
  "${APT[@]}" install nodejs-lts git gh openssh
  if ! calisiyor_mu node --version || ! calisiyor_mu git --version; then
    uyar "Node.js ya da Git çalışmıyor; Termux'ta 'pkg upgrade' çalıştırıp yeniden dene."
    exit 1
  fi
  tamam "node $(node --version), $(git --version | cut -d' ' -f3)"
  # Bulutta APK derlemesinin imza anahtarı için openssl komutu (paket adı sürüme göre değişti).
  command -v openssl >/dev/null 2>&1 || "${APT[@]}" install openssl-tool 2>/dev/null \
    || "${APT[@]}" install openssl 2>/dev/null || uyar "openssl kurulamadı (APK imzası için gerekir)"

  IFS=',' read -ra SECILEN <<< "$AJANLAR"
  BASARISIZ=()
  for ajan in "${SECILEN[@]}"; do
    case "$ajan" in
      "") ;;
      claude)
        adim "Claude Code kuruluyor (resmi linux paketi + Termux glibc)"
        if claude_kur; then
          tamam "Claude Code kuruldu"
        else
          uyar "Claude Code kurulamadı; yukarıdaki hataya bak. Komutu yeniden çalıştırmak güvenlidir."
          BASARISIZ+=("claude")
        fi
        ;;
      codex)
        adim "Codex kuruluyor (Termux paketi)"
        if codex_kur; then
          tamam "Codex kuruldu"
        else
          uyar "Codex kurulamadı; yukarıdaki hataya bak. Komutu yeniden çalıştırmak güvenlidir."
          BASARISIZ+=("codex")
        fi
        ;;
      agy)
        adim "Antigravity kuruluyor (resmi kurulum, Android derlemesi)"
        if agy_kur; then
          tamam "Antigravity kuruldu"
        else
          uyar "Antigravity kurulamadı; yukarıdaki hataya bak. Komutu yeniden çalıştırmak güvenlidir."
          BASARISIZ+=("agy")
        fi
        ;;
      opencode)
        adim "OpenCode kuruluyor (resmi linux paketi + Termux glibc)"
        if opencode_kur; then
          tamam "OpenCode kuruldu"
        else
          uyar "OpenCode kurulamadı; yukarıdaki hataya bak. Komutu yeniden çalıştırmak güvenlidir."
          BASARISIZ+=("opencode")
        fi
        ;;
      *) uyar "bilinmeyen ajan: $ajan" ;;
    esac
  done
  if [ ${#BASARISIZ[@]} -gt 0 ]; then
    uyar "kurulamayanlar: ${BASARISIZ[*]}"
    return 3
  fi
}

case "$ASAMA" in
  onyukleme) faz_onyukleme; atolyeye_don ;;
  paketler) faz_paketler ;;
  hepsi) faz_onyukleme; faz_paketler || SONUC=$?; atolyeye_don; exit "${SONUC:-0}" ;;
  *) echo "bilinmeyen aşama: $ASAMA" >&2; exit 2 ;;
esac

printf '\n\033[1;32mKurulum bitti.\033[0m Atölye uygulamasına dönebilirsiniz.\n'
