# Connect your app to LifeOS Atölye

Your app can ask questions to the agents its user has already installed and signed in to (Claude Code, Codex, Antigravity,
OpenCode, Gemini) and to all of their models. If you like, agents can use your app too. No API key is needed.
**Don't write an agent or model name in your code:** the user picks it in Atölye, together with the computer it runs on.
Nothing has to change in Atölye for a new app.

**Protocol version: 2.** New fields and operations don't raise the version; ignore fields you don't know.

Field, operation and error names are Turkish. Use them exactly as written.

## What the user sees

1. They press "Connect to Atölye" in your app.
2. Atölye asks for permission and shows your app's name, what it is for and which model will answer.
3. If they agree, your app gets a key of its own. In Atölye › Settings › Connected apps they can change the agent, model
   and machine, switch the tools you offer on and off, or remove the permission.

On the same page, "Connect your app" lets the user have an agent do the work in this document.

Your app only sees its own chats. Projects, files, servers and other chats are closed to it.

The agent is limited too: it can't run commands or read and write files. It works only with the text you send, web search and
your app's own tools (`mcp`). If the user turns on "Can run commands and access my files" in Connected apps, the
`mod` values `otomatik`, `duzenle` and `plan` also work; while it is off, every request counts as `sor`.

## Ready-made clients

| Where | Package |
|---|---|
| Flutter (Android, Linux, Windows, macOS) | [`atolye_baglanti`](atolye_baglanti) |
| Python (computer) | [`python/atolye_baglanti.py`](python/atolye_baglanti.py) |
| Other languages | Send the messages below over WebSocket |

```yaml
dependencies:
  atolye_baglanti:
    git:
      url: https://github.com/07erkanoz/kodlama.git
      path: sdk/atolye_baglanti
```

Example: [`atolye_baglanti/example/main.dart`](atolye_baglanti/example/main.dart).

## Get permission

### Android

Open it with `startActivityForResult` (anything else is refused, because Android is what identifies your app):

```kotlin
val intent = Intent("tr.com.lifeos.atolye.KOPRU_BAGLAN").setPackage("tr.com.lifeos.atolye")
    .putExtra("aciklama", "Summarizes your notes")   // optional
```

You can also suggest `ajanlar` ("agy,claude"), `model` and `effort`; the user has the last word.

Add to your manifest: `<queries><package android:name="tr.com.lifeos.atolye"/></queries>`

- `RESULT_OK`: `port` (int), `token`, `surum` (version), `protokol` (int).
- `RESULT_CANCELED`: `hata` (text to show the user), `kod` (error code).
- If you can't reach the bridge, open the same screen with `uyandir` = `true`: with permission in place nothing is asked, the
  bridge is started and the current `port` and `token` come back. If the permission was removed, the window opens. When you
  retry by yourself in the background, add `sorma` = `true`: no window opens and you get `izin_yok`.

### Computer

The bridge's port is in `~/.atolye/kopru.port` (8765 if the file is missing). Open a WebSocket and send this first:

```json
{"no": 1, "op": "izin_iste", "ad": "My Notes", "kimlik": "com.example.notes",
 "aciklama": "Summarizes notes"}
```

`ad` is your app's name, `kimlik` its ID and `aciklama` what it does. You can add `ajanlar` (a list), `model` and `effort`
as suggestions, and `araclar` for the jobs you offer to agents (below).

The permission window appears in the Atölye that is open (on the phone, if the user is connected from there). It waits 120 seconds.
Answer: `{"no": 1, "sonuc": {"token": "…", "port": 8765, "protokol": 2}}`. Each new permission changes the key.

Web pages can't connect: a connection that sends `Origin` is refused.

## Connect and ask

`ws://127.0.0.1:<port>`. While the bridge is off another program may hold the port, so the key is never sent. Both sides
prove that they know it instead (`protokol` 2, bridge 0.74+). `sign(x)` = HMAC-SHA256 of `x` with the key, in lowercase hex:

1. `{"no": 1, "op": "selam", "iz": first 16 characters of sign("atolye-iz"), "n": 16 random bytes in hex}`
2. Answer: `{"no": 1, "sonuc": {"n": "…", "kanit": "…"}}`. If `kanit` is not `sign("kopru|<your n>|<the bridge's n>")`,
   close the connection: that is not Atölye.
3. `{"no": 2, "op": "hello", "kanit": sign("uygulama|<your n>|<the bridge's n>")}`

Always connect this way with a key that starts with `ak1_`. Older bridges (`protokol` 1) only know
`{"no": 1, "op": "hello", "token": "…"}`; newer ones accept it as well. The `hello` answer contains `protokol`, `ajanlar`
(agents: `ad` name, `kurulu` installed, `giris` signed in), `kotalar` (quotas) and `yetenekler` (capabilities).

Give each request your own `no`. The answer has the same `no` with `sonuc` (result), or `hata` + `kod`. A message with an
`ev` field is an event.

| `op` | Fields | Answer |
|---|---|---|
| `tek_tur` (one question) | `metin` (text), `ajan?`, `model?`, `effort?`, `sure?` (seconds, up to 600) | `{metin, ajan}`; no tools, no history |
| `tek_tur_durdur` (stop it) | `hedef` (the `no` of the request to stop) | |
| `oturum_ac` (open a chat) | `mod: "sor"`, `ajan?`, `model?`, `effort?`, `baslik?` (title), `mcp?` | `{oturum: {id, ajan}}` |
| `gonder` (send) | `oturum` (chat ID), `metin` | the reply arrives as events |
| `onay` (answer a permission request) | `oturum`, `rid`, `karar` (`izin` allow, `hep` always, `red` deny) | |
| `durdur` (stop), `gecmis` (history), `oturum_sil` (delete) | `oturum` | |
| `oturumlar` (chats), `modeller` (models; `ajan`), `durum` (status) | | |
| `arac_bildir` (offer tools) | `araclar` | the jobs you offer to agents (below) |
| `arac_yanit` (tool answer) | `cagri`, and `yanit` or `hata_metni` | |

| `ev` | Meaning |
|---|---|
| `parca` | `metin` to append to the block named `anahtar` |
| `metin` | the whole text of the block `anahtar` |
| `arac`, `arac_sonuc` | the agent used a tool |
| `onay` | the agent asks for permission: `rid`, `arac` (tool), `ozet` (summary). **Ask the user**; never approve by yourself |
| `bitti` | the turn is over; it failed if `hata` is filled |
| `kota` | usage limits changed |
| `arac_cagri` | an agent called one of your app's tools: `no`, `arac`, `girdi` (input) |

The text blocks after the last `arac` event are the answer.

**Your own tools:** pass `mcp: "myapp"` to `oturum_ac` and the agent can use your app's MCP tools. Messages arrive as `mcp`
events (`no`, `mesaj`: JSON-RPC); answer with `mcp_yanit` (`oturum`, `no`, `mesaj`) within 120 seconds.
This `no` is the bridge's own number, so match only messages without `ev` to your requests.

## Let agents use your app

The other direction: in the user's own Atölye chats, agents call jobs in your app ("find yesterday's meeting note").
Offer your tools in MCP form, in `araclar` of `izin_iste` or with `arac_bildir` after connecting:

```json
{"no": 3, "op": "arac_bildir", "araclar": [
  {"name": "search_notes", "title": "Search notes", "description": "Searches the text of notes.",
   "inputSchema": {"type": "object", "properties": {"q": {"type": "string"}}, "required": ["q"]},
   "annotations": {"readOnlyHint": true}}]}
```

- `name`: lowercase letters, digits and `_`. `title` is the name the user sees. Set `destructiveHint: true` on jobs that delete
  or can't be undone.
- Tools offered while asking for permission are switched on with it; those with `destructiveHint` start switched off. Tools added later
  (on Android, all of them) stay off until the user turns them on in Connected apps. A tool that is on is not asked about at each call.
- While the connection is open, calls arrive **on the connection that offered the tools**, as
  `{"ev": "arac_cagri", "no": 7, "arac": "search_notes", "girdi": {"q": "meeting"}}`. Answer within 120 seconds:
  `{"no": 4, "op": "arac_yanit", "cagri": 7, "yanit": …}` or `"hata_metni": "…"`.

In the ready-made clients: `AtolyeTanitim(araclar: [AtolyeAraci(…)])` and `atolye.dinle()` in Flutter, `a.arac(…)` and
`a.dinle()` in Python.

## Error codes

The text is in the user's language and may change. Decide by `kod`.

| `kod` | What to do |
|---|---|
| `izin_yok` | forget the key and ask for permission again (the connection may close with 4401) |
| `izin_verilmedi` | the user said no; don't ask again by yourself |
| `atolye_kapali`, `kopru_kapali` | tell the user to open Atölye |
| `kurulu_degil` | Atölye is not installed |
| `mesgul` | busy; try again shortly |
| `ajan_yok` | the agent is not installed or not signed in; if you didn't send `ajan`, show the `hata` text |
| `makine_yok` | the other computer the user picked can't be reached; show the `hata` text |
| `oturum_yok` | the chat was deleted; open a new one |
| `zaman_asimi`, `durduruldu` | the turn timed out or was stopped |
| `islem_kapali` | this operation is closed to apps |
| `android_izin_ekrani` | on a phone, use the permission screen instead of `izin_iste` |
| `gecersiz_istek`, `ajan_hatasi` | show the `hata` text |

Before bridge 0.58.0 there is no `kod`; for an unauthorized connection `hata` is exactly `yetkisiz`.

## Agent, model and machine

Order: what the user picked for this app in Atölye, `ajan`/`model` in your request, what you suggested when connecting, the default of
the first signed-in agent. Leaving all of them empty is enough.

The user can also have answers come from another of their computers (for example, the app on the phone and the model on the office computer).
Your app still connects only to the bridge on its own device, with the same messages. A chat stays on the machine where it was opened.

Before bridge 0.76.0 `ajan` is required and `tek_tur` only knows `claude` and `codex`: if `yetenekler` in the `hello` answer
has no `dis_ajan`, send `ajan`.
