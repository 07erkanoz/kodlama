#!/usr/bin/env bash
# proot-rs yalnız telefonda çalışır. Bu deneme, hızlı yolun (src/fast/inside.rs) mantığını bu bilgisayar için
# derler, rastgele dosya işlemleri yaptırır ve her birini çekirdeğin düz bir klasörde yaptığıyla karşılaştırır.
set -euo pipefail
kok="$(cd "$(dirname "$0")/.." && pwd)"; d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
python3 -I - "$kok/src" "$d" <<'P'
import re, sys
src, d = sys.argv[1:]
s = open(src + "/fast/inside.rs").read()
s, a = re.subn(r"(?ms)^global_asm!\(\n.*?^\);\n", "", s)
s, b = re.subn(r'(?ms)^extern "C" \{\n.*?^\}\n', "use crate::{copy, copy_path};\n", s)
assert a == 1 and b == 1, (a, b)
s = s.replace("use core::arch::global_asm;\n", "").replace("unsafe extern \"C\" fn answer(", "pub unsafe extern \"C\" fn answer(")
s = s.replace("struct Frame {\n    x:", "pub struct Frame {\n    pub x:")
open(d + "/inside.rs", "w").write(s)
P
cp "$kok/src/fast/shared.rs" "$kok/src/ext/fake_id0/record.rs" "$kok/dene/ana.rs" "$d/"
rustc --edition 2021 -O -A warnings -o "$d/dene" "$d/ana.rs"
umask 0
# Kayıt oynatma: dene.sh KLASÖR KAYIT…
if [ -d "${1:-}" ]; then
  mkdir -p "$d/is/kok/ev"; cp -a "$1" "$d/is/kok/ev/proje"; shift
  for kayit in "$@"; do echo "— $(basename "$kayit")"; "$d/dene" "$d/is" 0 1 "$kayit"; rmdir "$d/is/kok/.proot.l2s"; done
  exit 0
fi
sonuc=0; isler=()
for dizi in 1 2 3 4; do "$d/dene" "$d/is$dizi" "${1:-40000}" "$dizi" >"$d/$dizi.txt" 2>&1 & isler+=($!); done
for i in "${!isler[@]}"; do wait "${isler[$i]}" || sonuc=1; echo "— dizi $((i + 1))"; cat "$d/$((i + 1)).txt"; done
exit $sonuc
