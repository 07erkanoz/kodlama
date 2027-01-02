# Developer guide

Code comments and most names are in Turkish; feel free to open issues and pull requests in English.

## Layout

| Folder | What is in it |
|---|---|
| [`uygulama/`](../uygulama) | The app (Flutter): Android, Linux, Windows |
| `uygulama/lib/servis/` | Bridge client, platform channels, settings, updates |
| `uygulama/lib/model/` | `Calisma` (app state), `Sohbet` (one chat and its events), store, board |
| `uygulama/lib/ekran/`, `lib/arayuz/` | Screens and shared widgets |
| `uygulama/lib/dil/` | Translations. Turkish text is the key; English is in `dil/en/` |
| `uygulama/android/app/src/main/kotlin/` | Android side: the built-in Linux, phone tools, widgets |
| [`kopru/`](../kopru) | The bridge: one Python file, `atolye_kopru.py`, and its tests |
| [`proot/`](../proot) | Runs Linux on Android without root. A separate GPL-3.0-or-later program |
| [`sdk/`](../sdk) | Lets other apps use Atölye: [guide](../sdk/BELGE.md), Flutter and Python clients |

## How the parts talk

```mermaid
sequenceDiagram
  participant App
  participant Bridge
  participant Agent as Agent (claude, codex, …)
  App->>Bridge: WebSocket, JSON requests with a number
  Bridge->>Agent: the agent's own protocol
  Agent-->>Bridge: text, tool calls, permission requests
  Bridge-->>App: one shared set of events
  App->>Bridge: allow or deny
```

- **The bridge** runs the agents' official command-line programs, translates their output into one event format and stores it in `~/.atolye`. It listens on `127.0.0.1:8765` (8775 in the phone's built-in Linux). Both sides prove they know the key; the key itself is not sent. See [the handshake](../sdk/BELGE.md#connect-and-ask).
- **Claude Code**: `claude -p` with `stream-json` on both sides. Permissions arrive as `control_request`.
- **Codex**: `codex app-server` (JSON-RPC). A message written during a turn is sent with `turn/steer`.
- **Other agents** have their own drivers; your own model and Gemini run on the bridge's built-in agent.
- **Other machines** are reached through Tailscale or an SSH tunnel.
- New bridge features are announced in a list (`yetenekler`), so a new app works with an old bridge.

## Run it from source

You need the current stable Flutter and Python 3.

```bash
cd uygulama
flutter run -d linux
```

To run only the bridge:

```bash
python3 -m pip install websockets
python3 kopru/atolye_kopru.py
```

## Test

```bash
cd uygulama && flutter analyze && flutter test
```

```bash
python3 kopru/test/hepsi.py
```

The app carries a copy of the bridge. After changing anything in `kopru/`, update the copy (a test checks it):

```bash
uygulama/tool/esitle.sh
```

## Build

```bash
cd uygulama && flutter build apk --release --target-platform android-arm64 --build-number 1000
```

Android only installs an update with a higher build number. Release `apk-N` uses `100 + N`.

```bash
cd uygulama && flutter build linux --release
```

```powershell
cd uygulama; flutter build windows --release
```

- **Signing:** put your own key in `uygulama/android/key.properties` (never commit it). Without it, the APK is signed with the debug key and cannot update an official install.
- **The Linux runner** is included as a built library. `proot/derle.sh` builds it again from source.
- **Releases** are made by [GitHub Actions](../.github/workflows) when `uygulama/`, `kopru/` or the workflow changes on `main`, or when started by hand (`gh workflow run apk.yml`): tests and a signed APK first, then the Linux and Windows files as separate jobs.

## Good to know before a pull request

- Every visible text needs Turkish and English. Wrap it in `tx('…')` and add the English line in `lib/dil/en/`.
- Check phone, foldable and tablet widths. Layouts change at 600 and 840 pixels.
- A feature should work with every agent, not only one.
