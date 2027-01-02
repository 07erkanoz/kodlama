#!/bin/bash
# Geliştirme araçları (root olarak): arac.sh web python … Her araç ayrı kurulur; biri düşerse ötekiler kalır.
# "@@arac x" başladı · "@@oldu x" kuruldu · "@@yok x" paketi depoda yok. Adlar ve boyutlar: lib/ekran/arac_secimi.dart
set -o pipefail
exec 2>&1
umask 022
declare -A P=(
  [web]="pnpm yarn typescript jq"
  [python]="python-pip python-virtualenv uv base-devel"
  [java]="jdk-openjdk gradle maven"
  [go]="go"
  [rust]="rust base-devel"
  [php]="php composer"
  [c]="base-devel cmake gdb"
  [veri]="sqlite postgresql mariadb-clients"
  [medya]="ffmpeg imagemagick python-pillow"
  [belge]="typst poppler"
)
sonuc=0
tazelendi= # liste eskiyse sistem bir kez yükseltilir: yarıda kesilmeye dayanıklı olan kur.sh ile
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
kilit
for a in "$@"; do
  [ -n "${P[$a]:-}" ] || continue
  echo "@@arac $a"
  kur() { # depoda olmayan paket atlanır
    paketler=()
    for p in ${P[$a]}; do
      if pacman -Si "$p" >/dev/null 2>&1; then paketler+=("$p"); else echo "! $p depoda yok"; fi
    done
    [ ${#paketler[@]} -gt 0 ] && pacman -S --needed --noconfirm "${paketler[@]}"
  }
  if kur || { [ -z "$tazelendi" ] && tazelendi=1 && /opt/atolye/kur.sh && kur; }; then
    echo "@@oldu $a"
  elif [ ${#paketler[@]} = 0 ]; then
    echo "@@yok $a"
  else
    sonuc=1
  fi
  rm -rf /var/cache/pacman/pkg/*
done
exit $sonuc
