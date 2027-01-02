#!/bin/bash
# Atölye köprüsünü başlatır ("atolye" kullanıcısı olarak). Uygulama ATOLYE_PORT ve ATOLYE_ANAHTAR verir.
set -e
K="$HOME/.atolye/kopru"
mkdir -p "$K" "$HOME/projeler"
surum() { sed -n 's/^SURUM = "\(.*\)"/\1/p' "$1" 2>/dev/null | head -1; }
# Köprü kendini güncellemiş olabilir: uygulamadaki eskiyse konmaz. Sürümü aynı, içeriği farklıysa uygulamadaki geçerlidir.
paket=/opt/atolye/atolye_kopru.py; kurulu="$K/atolye_kopru.py"
if [ ! -s "$kurulu" ] || { ! cmp -s "$paket" "$kurulu" && \
    [ "$(printf '%s\n%s\n' "$(surum $paket)" "$(surum "$kurulu")" | sort -V | tail -1)" = "$(surum $paket)" ]; }; then
  cp "$paket" "$kurulu.yeni" && mv -f "$kurulu.yeni" "$kurulu"
fi
cp /opt/atolye/telefon_rehberi.md "$K/telefon_rehberi.md"
anahtar="$ATOLYE_ANAHTAR"; unset ATOLYE_ANAHTAR
python "$kurulu" --token "$anahtar" --token-goster >/dev/null
rm -f /tmp/atolye-calisiyor
echo $$ > /tmp/atolye-kopru.pid
exec python "$kurulu" --port "$ATOLYE_PORT"
