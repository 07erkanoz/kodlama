<div align="center">

<a href="https://lifeos.com.tr/atolye?lang=en"><img src="docs/images/hero.webp" alt="LifeOS Atölye on a computer and a phone" width="100%"></a>

<h3>Run Claude Code, Codex, Antigravity, OpenCode, Gemini and your own models from one app.<br>On your phone, your tablet and your computers, all working together.</h3>

[![Download](https://img.shields.io/github/v/release/07erkanoz/kodlama?include_prereleases&label=download&color=6d5dfc)](https://github.com/07erkanoz/kodlama/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-2ea043)](LICENSE)
![Platforms](https://img.shields.io/badge/Android%20%C2%B7%20Linux%20%C2%B7%20Windows-16204a)
[![Stars](https://img.shields.io/github/stars/07erkanoz/kodlama?style=flat&color=ffb066)](https://github.com/07erkanoz/kodlama/stargazers)

[**Download**](https://github.com/07erkanoz/kodlama/releases) · [**Website and video**](https://lifeos.com.tr/atolye?lang=en) · [**Features**](#features) · [**Connect your app**](sdk/BELGE.md) · [**Develop**](docs/DEVELOPMENT.md)

</div>

---

**LifeOS Atölye** (Turkish for *workshop*) turns coding agents you already use into a team you can carry in your pocket.
Ask for a feature on the bus. One agent writes it on your office PC, another reviews it, a third tests it on Windows, and
the finished APK lands on your phone.

- 📱 **A whole workshop on a phone.** Agents run on Android itself, inside a small built-in Linux. No computer, no Termux, no root.
- 🤝 **Agents that work as a team.** Mix models, hand out subtasks, and let one model review another.
- 🖥️ **All your machines at once.** A chat on one device can give work to agents on your other computers.
- 🔑 **Your accounts, your machines.** Sign in with the subscriptions you already have. There is no Atölye account and no Atölye server in between.
- 🆓 **Free and open source.** MIT licensed, in English and Turkish.

<div align="center">
<img src="docs/images/demo.gif" alt="An agent reads the code, edits it, runs the tests and shows the result" width="820">
<br><sub>Ask for a change. The agent edits, runs the tests, tries the app and shows you the screens.</sub>
</div>

> If Atölye looks useful to you, a ⭐ helps other people find it.

## Install

| | Get it | Good to know |
|---|---|---|
| **Android** | `atolye-arm64.apk` from [Releases](https://github.com/07erkanoz/kodlama/releases) | Agents can run on the device with Android 10+ on a 64-bit ARM phone or tablet. Android may ask you to confirm, because the app is not from Google Play. |
| **Linux** | `atolye-linux-x64.tar.gz` | Unpack it and run `atolye/atolye`. Needs Python 3. It is also in the LifeOS store. |
| **Windows** | `atolye-windows-x64-kurulum.exe` | The installer contains everything Atölye itself needs. |

Then:

1. **Choose where agents run**: on this device, on your computers, or both.
2. **Pick your agents** and sign in on their own web pages.
3. **Open a project** and say what you want.

<img src="docs/images/setup.webp" alt="First setup on a phone" width="100%">

The place where agents run is called a **bridge**: a small program Atölye starts on your computer or inside your phone.
You can have as many as you like, and they find each other through Tailscale, a secure network between your own devices.
Atölye runs Tailscale itself, so there is no second app to install on your phone.

## Features

<table>
<tr>
<td valign="top" width="33%">

**Work with agents**
- [Chat and coding](#chat-and-coding)
- [A team of models](#a-team-of-models)
- [Automatic review rounds](#automatic-review-rounds)
- [Any model, and your quotas](#any-model-and-your-quotas)
- [Skills agents get](#skills-agents-get)

</td>
<td valign="top" width="33%">

**Your devices**
- [Computers working together](#computers-working-together)
- [Live tests on your phone](#live-tests-on-your-phone)
- [Voice control](#voice-control)
- [Remote desktop](#remote-desktop)
- [SSH, terminal and files](#ssh-terminal-and-files)

</td>
<td valign="top" width="33%">

**Your projects**
- [Task board](#task-board)
- [Git and releases](#git-and-releases)
- [Tool store](#tool-store)
- [Atölye inside your own app](#atölye-inside-your-own-app)
- [Live scenes and looks](#live-scenes-and-looks)

</td>
</tr>
</table>

### Chat and coding

<img src="docs/images/chat.webp" alt="A chat next to a preview of the app being built" width="100%">

- Answers in clean Markdown, tool steps folded into one line, edits as red and green diffs.
- **Write while it works**: your message joins the running task. Stop at any time, and undo the file changes of a whole turn.
- **Approvals you control**: allow once, for the session, or always in this project. Or let it run on its own.
- **Plans as cards**: read the plan, comment on it, then start it.
- **See what it made**: pictures, SVG, PDF, audio, video, Word, PowerPoint, Excel, CSV, HTML, Markdown and code open inside the app. A built-in editor lets you fix a line yourself.
- **Live web preview** of the development server the agent started, even when it runs on another computer.
- **Design previews** in phone, tablet and desktop frames. Tap a spot and leave a note; the agent reads it.
- **Animated diagrams** of your architecture, flows and timelines.
- Add photos, screenshots, files or clipboard images, or share them to Atölye from any other Android app.
- Carry on chats you started in Claude Code or the Claude desktop app.
- Search all chats, pin them, save your own prompts as `/commands`.

<img src="docs/images/viewer.webp" alt="Looking at a picture of the website next to the chat" width="100%">

### A team of models

<img src="docs/images/team.webp" alt="Claude splits the work between Codex and Antigravity" width="100%">

- **One chat, many models.** "Codex writes the tests, Antigravity does the design." Each gets its own session, and the results come back to the first chat.
- **Sub-agents** explore the code or do a small job on the side, without filling up the main chat.
- **Choose the model and effort** for each part: a strong model for the hard bit, a fast one for the rest.
- **Chats can talk to each other.** An agent can search, read and message your other chats, when you ask it to.
- **Shared memory.** What you teach one agent, every agent knows: general preferences and notes for each project.

### Automatic review rounds

<img src="docs/images/review.webp" alt="Codex reviews Claude's work, finds a bug and approves the fix" width="100%">

A second pair of eyes, without you carrying text between two windows.

1. An agent finishes a turn that changed files, whether or not it has committed them.
2. Another model reads the diff in a clean session and writes a report: what matters, what is only a note, file and line.
3. The findings go back to the author, who checks each one and fixes what is right.
4. The review runs again, **up to five rounds**, until it is approved.

Pick the reviewer, its model and effort. Prefer to decide yourself? Choose **report only**, or tap **Review with…** under any answer. Plans can be reviewed before any code is written.

### Any model, and your quotas

<img src="docs/images/models.webp" alt="Agents, your own model and switching when a quota is used up" width="100%">

| Agent | How you sign in |
|---|---|
| **Claude Code**, **Codex**, **Antigravity**, **OpenCode** | Your own account, on the provider's page |
| **Gemini** | Your API key |
| **Your own model** | Ollama, LM Studio, DeepSeek, OpenRouter or any OpenAI-compatible server |

- See how much of each quota is left, and when it resets.
- **Quota used up?** Hand the chat to another agent where it stopped, or let it continue by itself after the reset.
- **Don't waste quota**: queued work can run on the share that would expire unused.
- Usage statistics by agent and project.

### Skills agents get

<img src="docs/images/data.webp" alt="A database answer, scheduled tasks and memory" width="100%">

Every agent gets these from Atölye, whichever model it is:

| Skill | What it does |
|---|---|
| **Watch** | Waits for a long build or CI run without using quota, then carries on |
| **Schedule** | Runs a task daily, once or every few minutes; or only when a check fails |
| **Browser** | Opens the page it built in a real browser, clicks through it, takes screenshots |
| **Database** | Reads SQLite, PostgreSQL and MySQL, never writes |
| **Computer and phone control** | Sees the screen, clicks, types, scrolls and opens apps |
| **Deliver** | Sends you the finished APK or file; you install it with one tap |
| **Ask you to run** | Hands over commands that need your password, ready in your own terminal |
| **Diagrams, designs, board, memory** | Draws, shows previews, adds tasks, remembers |

### Computers working together

<img src="docs/images/machines.webp" alt="One chat runs tests on Linux, Windows and Android" width="100%">

- Your phone, home PC and office PC appear in one list, with their projects and chats.
- **A chat can give work to an agent on another machine**, with the model you choose, and wait for the result.
- **Test where it matters**: run the Linux tests in the office and the Windows tests on the gaming PC, at the same time.
- Agents on different machines can message each other, and you can send files between machines.
- Close the app on your phone and the work goes on. You get a notification when it is done or needs your answer.

### Live tests on your phone

<img src="docs/images/phone.webp" alt="The agent installs the app on the phone and tests it" width="100%">

- Pair your phone once over Wi-Fi. After that, agents on your computer can **install the APK straight onto it**.
- The agent opens your app, taps through it, looks at the screen and the logs, and **fixes what breaks**.
- No cable and no emulator.
- Agents running on the phone can also use its **camera, microphone, clipboard, calendar, contacts, location, sensors, NFC, torch, alarms and speech**, if you allow it. SMS and calls always ask first.
- Linked phones can be closed to agents again with one tap.

### Voice control

<img src="docs/images/voice.webp" alt="Yankı, the voice mode" width="100%">

"Open the site on the office PC and try the map on my phone." Then put the phone in your pocket.

- **Yankı** (Turkish for *echo*) is the voice mode: a natural, live conversation with Codex's realtime voice or Gemini Live.
- **Use your computer and your phone by talking**, or get a project built hands-free.
- **The voice and the work can be different models**: Codex talks while Claude writes the code.
- It tells you when something finishes or needs approval.
- Or just dictate into any message box.

### Remote desktop

<img src="docs/images/remote.webp" alt="The office computer on a tablet and on a phone" width="100%">

- The screen of your Linux or Windows PC, as live video that adapts to slow connections.
- Touch or mouse mode, full keyboard, copy and paste, and file transfer. On LifeOS also sound and choosing between monitors.
- Watch an agent use the computer, and take over whenever you like.

### SSH, terminal and files

<img src="docs/images/files.webp" alt="An SSH terminal, the file manager and servers" width="100%">

- **Terminal** on this device, your computers and your **SSH servers**, with the keys a phone keyboard lacks. It stays open when you leave.
- Creates an SSH key and adds it to GitHub or your server for you.
- **Run an agent on a server**: same chat, same approvals, same diffs.
- **File manager for your computers**: folders, disks, USB, trash and search.
- **Downloads and uploads that resume** when the connection drops. Edit files in place.

### Task board

<img src="docs/images/board.webp" alt="To do, working and done" width="100%">

- Write down what comes to mind, choose a project and an agent, and press play.
- **Run in order** and go to sleep. Set priorities, and give a fallback agent for when a quota runs out.
- Agents add what they notice along the way, such as "these images are too big".
- Answer approvals right on the card.

### Git and releases

<img src="docs/images/git.webp" alt="The Git panel" width="100%">

- Branch, diffs, commit, push, pull and pull requests. Or "ask the agent" to do it.
- Sign in to GitHub and clone a project in a few taps.
- **Build your APK in the cloud** with GitHub Actions: Atölye adds the workflow and a signing key, starts the build and installs the result on your phone.

### Tool store

<img src="docs/images/store.webp" alt="The tool store" width="100%">

About 60 tools, added to **all your agents at once** with one tap. Free, free-plan and paid ones are labelled.

| | |
|---|---|
| **Images and sound** | ElevenLabs, fal, Replicate, Recraft, Runway, Scenario, Hugging Face |
| **Games and 3D** | Godot, Three.js, Babylon.js, PlayCanvas, Poly Haven, ambientCG, KayKit + Kenney, Tripo 3D, Meshy |
| **Design** | Figma, Canva, Framer, Webflow, Miro, Excalidraw |
| **Notes and tasks** | Notion, Linear, Todoist, Jira, ClickUp, Airtable, monday.com |
| **Apps and errors** | Sentry, Crashlytics, Expo, Dart and Flutter, PostHog, Mixpanel, Grafana, BrowserStack |
| **Servers and data** | Supabase, Vercel, Cloudflare, Netlify, Neon, Railway, Appwrite, PlanetScale, Prisma |
| **Payments** | Stripe, Paddle, RevenueCat, Polar, PayPal, iyzico, PayTR, Shopier |
| **Docs and search** | Context7, DeepWiki, Microsoft Learn, Exa, Tavily, Firecrawl |

Something missing? Add any MCP server by its address or command.

### Atölye inside your own app

<img src="docs/images/apps.webp" alt="Connecting an app to Atölye" width="100%">

Building an app that needs AI? Let it use the agents your user already has.

- **No API key** in your app and no bill for you. The user picks the agent, the model and even the machine.
- **It works both ways**: agents can use your app too, through the actions you choose to offer.
- Each app asks for permission once and only sees its own chats.
- Use the **Flutter** or **Python** client, or plain WebSocket from Node.js or anything else.
- Or press **Connect your app**, and an agent adds the connection to your project for you.

```dart
final atolye = Atolye(tanitim: const AtolyeTanitim(ad: 'My Notes', kimlik: 'com.example.notes'));
if (!await atolye.bagli) await atolye.baglan();
final answer = await atolye.sor('Summarize this note: …');
print(answer.metin);
```

➡️ [**SDK guide**](sdk/BELGE.md)

### Live scenes and looks

<div align="center"><img src="docs/images/tree.gif" alt="The tree scene" width="720"></div>

Watch your agents at work in a living scene. In **Tree**, your project grows while agents fly around it as birds. There are also **Factory**, **Marbling**, **City** and **Workflow**.

<img src="docs/images/scenes.webp" alt="Tree, factory, marbling and workflow scenes" width="100%">

- Light and dark themes with a soft mica background in the colour you like.
- Layouts made for phones, **foldables**, tablets and desktops.
- Android home-screen widgets for running chats, tasks and quotas.
- App lock with your fingerprint.

<img src="docs/images/fold.webp" alt="Atölye on an unfolded phone" width="100%">

<img src="docs/images/look.webp" alt="New session, side menu and appearance settings" width="100%">

## How it works

```mermaid
flowchart LR
  subgraph phone["Phone or tablet"]
    A["Atölye app"] --- B1["Bridge in the built-in Linux"]
    B1 --- C1["Claude Code · Codex · …"]
  end
  subgraph pc["Your computers (Linux, Windows)"]
    B2["Bridge"] --- C2["Agents, projects, screen, files"]
  end
  A -- "Tailscale or SSH" --- B2
  B1 <-- "work and messages" --> B2
  X["Your own app"] -- SDK --- B2
```

Atölye drives the official command-line tools of each provider; it does not replace them. They sign in through their own pages, and keep their own credentials.

## Questions

<details><summary><b>Is it free?</b></summary><br>
Atölye is free and open source. The agents use your own subscription, API key or local model. OpenCode also offers free models.
</details>

<details><summary><b>Where does my code go?</b></summary><br>
Your projects and chats stay on your own machines. What an agent reads goes to the provider of that agent, exactly as it does in its own command line. With a local model such as Ollama, it stays with you.
</details>

<details><summary><b>Do I need a computer?</b></summary><br>
No. On Android 10 or later the built-in Linux runs the agents. On older Android versions Atölye connects to a computer instead. The APK needs a 64-bit ARM device.
</details>

<details><summary><b>Does it work on a Mac or an iPhone?</b></summary><br>
Not yet. Today Atölye runs on Android, Linux and Windows.
</details>

<details><summary><b>Does it work without Google services?</b></summary><br>
Yes, including on Huawei devices. Signing in works with any browser.
</details>

## Help and contribute

Found a bug or have an idea? [Open an issue](https://github.com/07erkanoz/kodlama/issues). To build Atölye yourself, see the [developer guide](docs/DEVELOPMENT.md). Pull requests are welcome.

**Enjoying Atölye? [Give it a star](https://github.com/07erkanoz/kodlama) ⭐ and tell a friend.**

## License

[MIT](LICENSE) © Erkan Öz · Part of [LifeOS](https://lifeos.com.tr)

The Linux runner on Android, [`proot/`](proot), is a separate program under GPL-3.0-or-later. The names and logos of agents and tools belong to their owners; Atölye is not affiliated with them. The app in the pictures is a made-up sample project.
