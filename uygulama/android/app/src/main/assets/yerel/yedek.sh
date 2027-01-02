#!/bin/bash
# Projelerin ve sohbetlerin yedeği: "degisti" (son yedekten beri değişen var mı), "al" (arşiv stdout'a), "geri" (arşiv stdin'den).
# Projelerin içindeki, yeniden üretilebilen klasörler yedeğe girmez; o adı taşıyan bir proje girer. Python ortamı adından
# değil içindeki pyvenv.cfg'den tanınır. "al tam" (Linux kaldırılmadan önce): hiçbir şey atlanmaz, okunamayan dosya hatadır. Çıkış 1: okunurken değişen dosya oldu, 2: okunamayan kaldı.
cd "$HOME" || exit 1
# Girişler (anahtarlar) yedeğe girmez: Belgeler klasörünü başka uygulamalar da okuyabilir. OpenCode'un veritabanında
# girişler de durur: onlarsız bir kopyası girer.
SOHBET=(.atolye/{oturumlar.json,oturumlar.yedek,kayit,hafiza.md,zamanlanmis.json} .claude/projects .codex/{sessions,archived_sessions}
)
ATLA=(node_modules __pycache__ .gradle .dart_tool .next)
case "$1" in
  degisti)
    yok=(); for a in "${ATLA[@]}"; do yok+=(-name "$a" -o); done
    yeni=(); [ -e /opt/atolye/son_yedek ] && yeni=(-newer /opt/atolye/son_yedek)
    mkdir -p projeler
    for a in "${SOHBET[@]:2}" .local/share/opencode/opencode.db{,-wal}; do # listenin kendisi her açılışta yazılır
      [ -e "$a" ] && find "$a" -type f "${yeni[@]}" -print -quit
    done
    find projeler -mindepth 1 \( -path 'projeler/*/*' \( "${yok[@]}" \
      \( -name venv -o -name .venv \) -exec test -e '{}/pyvenv.cfg' \; \) \) -prune -o "${yeni[@]}" -print -quit ;;
  al)
    mkdir -p projeler
    l=(projeler); for a in "${SOHBET[@]}"; do [ -e "$a" ] && [ ! -L "$a" ] && l+=("$a"); done
    if [ -f .local/share/opencode/opencode.db ]; then
      o="$(mktemp -d "$HOME/.yedek-XXXXXX")" || exit 2
      trap 'rm -rf "$o"' EXIT
      if python3 "${0%/*}/termuxtan.py" opencode "$o/.local/share/opencode/opencode.db" >&2; then l+=(-C "$o" .local/share/opencode/opencode.db)
      elif [ "$2" = tam ]; then exit 2; fi
    fi
    # Kullanıcının kendi dosyalarıdır: okuma izni kapalı olan yedekte eksik kalmasın (klasör açılınca içine de bakılır)
    for _ in 1 2 3 4 5; do
      [ -n "$(find projeler ! -type l ! -readable -print -quit 2>/dev/null)" ] || break
      find projeler ! -type l ! -readable -exec chmod u+rX {} + 2>/dev/null
    done
    if [ "$2" = tam ]; then tar -czf - "${l[@]}"; exit; fi
    yok=(); for a in "${ATLA[@]}"; do yok+=(--exclude="projeler/*/$a"); done
    tar -czf - --anchored --wildcards --wildcards-match-slash --exclude-tag-all=pyvenv.cfg "${yok[@]}" "${l[@]}" ;;
  geri)
    g="$(mktemp -d "$HOME/.geri-XXXXXX")" || exit 1
    adlar="$(mktemp)" || exit 1 # projenin yedekteki ve buradaki adı
    trap 'rm -rf "$g" "$adlar"' EXIT
    tar -xzf - -C "$g" || exit 3
    [ -d "$g/projeler" ] && [ ! -L "$g/projeler" ] || exit 3
    tarih="$(date +%F)"
    shopt -s dotglob nullglob
    mkdir -p projeler
    for p in "$g"/projeler/*; do
      ad="$(basename "$p")"; hedef="projeler/$ad"; n=1
      while :; do # olan projeye dokunulmaz, yedek yanına konur
        if [ ! -e "$hedef" ] && [ ! -L "$hedef" ]; then
          mv -nT "$p" "$hedef"
          [ -e "$p" ] || [ -L "$p" ] || break
          [ -e "$hedef" ] || [ -L "$hedef" ] || exit 1 # taşınamadı; ad o arada alındıysa sıradaki denenir
        fi
        hedef="projeler/$ad-$2-$tarih"; [ $n -gt 1 ] && hedef="$hedef-$n"; n=$((n + 1))
      done
      echo "@@geldi ${hedef#projeler/}"
      printf '%s\0%s\0' "$ad" "${hedef#projeler/}" >> "$adlar"
    done
    python3 "${0%/*}/termuxtan.py" yedek "$g" "$adlar" "$2" ;;
esac
