#!/bin/bash
# Atölye'nin içindeki Arch Linux'u kullanıma hazırlar ve günceller (root olarak, uygulamanın içinde çalışır).
# "@@ad" satırları uygulamaya hangi adımda olunduğunu söyler. Yeniden çalıştırmak güvenlidir.
set -eo pipefail
exec 2>&1
umask 022
P=/opt/atolye-pacman

echo "@@anahtar"
# Hazır arşivdeki pacman anahtarını herkes bilir: bu cihaza özel yenisi üretilir.
if [ ! -f /etc/pacman.d/gnupg/.atolye ]; then
  rm -rf /etc/pacman.d/gnupg
  pacman-key --init
  pacman-key --populate archlinuxarm
  touch /etc/pacman.d/gnupg/.atolye
fi

# Depolar http ile iner; güvenliği paketlerin imzası sağlar, o yüzden SigLevel'e dokunulmaz. Uygulama boş yeri zaten
# denetledi (CheckSpace burada bağlama noktası bulamaz); pacman'ın kendi kum havuzu Android'de açılamaz.
c=/etc/pacman.conf
sed -i -E 's/^(CheckSpace|DownloadUser)/#\1/' $c
grep -q '^DisableSandbox' $c || sed -i '/^\[options\]/a DisableSandbox' $c
grep -q '^NoExtract' $c || sed -i '/^\[options\]/a NoExtract = usr/share/man/* usr/share/doc/* usr/share/gtk-doc/* usr/share/info/*' $c

# pacman kendini ve glibc'yi yükseltirken Android uygulamayı kapatırsa yarım kalan pacman bir daha açılmaz:
# iş bitene kadar kopyası kullanılır.
kopyala() { # ldd yükleyiciyi (ld-linux) de sayar; kopya ancak çalışıyorsa yerine konur
  rm -rf "$P" "$P.yarim"; mkdir -p "$P.yarim"
  cp -L /usr/bin/pacman $(ldd /usr/bin/pacman | awk '/=> \//{print $3}' | sort -u) "$P.yarim/"
  cp -Lf "$(ls /lib/ld-linux-*.so.* | head -1)" "$P.yarim/yukleyici"
  "$P.yarim/yukleyici" --library-path "$P.yarim" "$P.yarim/pacman" --version >/dev/null
  mv "$P.yarim" "$P"
}
[ -x "$P/yukleyici" ] || kopyala
pac() { "$P/yukleyici" --library-path "$P" "$P/pacman" --noconfirm "$@"; }

# Terminalde süren bir pacman varsa beklenir; yoksa kilit yarıda kesilmiş bir işten kalmıştır. Önce kilide bakılır:
# kilit dururken yeni bir pacman onu alamaz, yani silinen kilit sonradan başlayanın olamaz.
kilit() {
  for _ in $(seq 60); do
    [ -e /var/lib/pacman/db.lck ] || return 0
    grep -qsazE '(^|/)pacman$' /proc/[0-9]*/cmdline || { rm -f /var/lib/pacman/db.lck; return 0; }
    sleep 5
  done
  echo "@@mesgul"; exit 1
}

echo "@@paket"
kilit
# Yarım kalmış güncellemede sistemdeki pacman açılmayabilir: sorular da kopyayla
once="$(pac -Q | md5sum)"
tamam=0
for deneme in 1 2 3; do
  # -yy: liste "güncel" görünse de indirilir; eskiyse sunucuda artık olmayan sürümleri ister (404)
  if pac -Syyu --needed --overwrite '*' python python-websockets git github-cli openssh openssl nodejs npm ripgrep sudo \
      unzip which iproute2 ca-certificates tzdata; then tamam=1; break; fi
  echo "! paketler kurulamadı ($deneme. deneme)"
  sleep $((deneme * 5))
done
[ $tamam = 1 ] || exit 1
[ "$once" = "$(pac -Q | md5sum)" ] || echo "@@degisti"
rm -rf /var/cache/pacman/pkg/* $P

echo "@@kullanici"
id alarm >/dev/null 2>&1 && { userdel -r alarm || true; }
id atolye >/dev/null 2>&1 || useradd -m -s /bin/bash atolye
# Buradaki root yalnız bu Linux'un dosyalarına karşı root'tur; telefonda yetkisi yoktur. Parola sormak işe yaramaz.
mkdir -p /etc/sudoers.d
echo 'atolye ALL=(ALL:ALL) NOPASSWD: ALL' > /etc/sudoers.d/atolye
chmod 440 /etc/sudoers.d/atolye
install -d -o atolye -g atolye -m 755 /home/atolye /home/atolye/projeler /home/atolye/.local /home/atolye/.local/bin
install -d -o atolye -g atolye -m 700 /home/atolye/.atolye /home/atolye/.atolye/kopru
# Codex'in kum havuzu Linux ad alanlarını ister; Android'in uygulama yalıtımı zaten dışarıda duruyor.
if [ ! -f /home/atolye/.codex/config.toml ]; then
  install -d -o atolye -g atolye /home/atolye/.codex
  echo 'sandbox_mode = "danger-full-access"' > /home/atolye/.codex/config.toml
  chown atolye:atolye /home/atolye/.codex/config.toml
fi

echo "@@denetim"
python -c 'import websockets; print("websockets", websockets.__version__)'
python --version; git --version; echo "node $(node --version)"
echo "@@tamam"
