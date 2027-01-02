# Termux'un içinde çalışır (bash -c, "termuxtan", port, anahtar): projeleri, sohbetleri ve girişleri bu cihazdaki Linux'a
# gönderir (termuxtan.py dinler). Termux'takiler olduğu gibi kalır.
cd "$HOME" || exit 1
exec 3>"/dev/tcp/127.0.0.1/$1" || exit 1
# Arşivlenirken hiçbir şey yazılmasın, zamanlanmış işler iki yerde birden çalışmasın diye buradaki köprü kapanır. Bir ajan
# çalışıyorsa kapatılmaz; Atölye "işi bitince yeniden dene" der.
kopru() { pgrep -f 'kopru/atolye_kopru\.py'; }
if [ -n "$(kopru)" ]; then
  if grep -q '"suruyor": true' .atolye/oturumlar.json 2>/dev/null; then printf '%s\nmesgul\n0\n' "$2" >&3; exit; fi
  kill $(kopru) 2>/dev/null
  for _ in $(seq 50); do [ -n "$(kopru)" ] || break; sleep 0.5; done
  [ -z "$(kopru)" ] || { printf '%s\nmesgul\n0\n' "$2" >&3; exit; }
fi
l=()
for f in projeler .atolye .claude.json .claude/{projects,skills,commands,agents,plugins,plans,CLAUDE.md,settings.json,.credentials.json,history.jsonl} \
  .codex/{sessions,archived_sessions,prompts,skills,memories,AGENTS.md,config.toml,auth.json} \
  .gemini .config/{opencode,gh,git} .local/share/opencode .ssh .gitconfig .git-credentials; do
  [ -e "$f" ] && l+=("$f")
done
[ ${#l[@]} -gt 0 ] || exit 1
# Yeniden üretilen klasörler gitmez: içlerindeki programlar Termux için derlenmiştir, Linux'ta çalışmaz.
atla=(); for a in node_modules __pycache__ .gradle .dart_tool .next; do atla+=(--exclude="projeler/*/$a"); done
# Köprünün bu cihaza ve Termux'a özgü dosyaları: yenisi kendininkileri kullanır.
for a in kopru venv bin token 'kopru.*' 'ts_*' 'adb*' 'telefon_*' 'komsu*' 'ekran*' '*.log' '*.kilit' '*.sock' '*.tmp' '*.yeni' cihazlar.json izlemeler.json \
  kanit tailscale arama izleme yukleme gonderim tarayici kur.sh; do atla+=(--exclude=".atolye/$a"); done
kb="$(du -skc --exclude=node_modules --exclude=.gradle --exclude=.dart_tool "${l[@]}" 2>/dev/null | tail -1 | cut -f1)"
printf '%s\n%s\n%s\n' "$2" "$HOME" "${kb:-0}" >&3
# Son satır yalnız arşiv sonuna kadar yazıldıysa gelir (tar: 1, okunurken değişen dosya oldu). Okunamayan dosya ötekileri
# durdurmaz ama adı bildirilir.
h="$(mktemp)" || exit 1
trap 'rm -f "$h"' EXIT
{ LC_ALL=C tar -c --anchored --wildcards --wildcards-match-slash --exclude-tag-all=pyvenv.cfg "${atla[@]}" --ignore-failed-read \
    "${l[@]}" 2>"$h"
  [ $? -le 1 ] && sed -nE 's/: Warning: Cannot/: Cannot/; s/^tar: (.*): Cannot (open|read|stat|readlink|savedir).*/ATOLYE-EKSIK \1/p' "$h" | head -n 2000 &&
    echo ATOLYE-SON; } | gzip -1 >&3
