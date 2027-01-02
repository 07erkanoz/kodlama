# Roadmap

LifeOS Atölye started as a phone remote for coding agents. This page says which parts of the
original plan are done and what is still open. Nothing here has a date.

## Done

- **Undo for every turn.** The files an agent changed in a turn can be put back, without touching
  your branch, index or stash.
- **Background work.** A queue that survives restarts, scheduled tasks, notifications you can
  answer, and going on with another agent when a quota runs out.
- **Any agent.** Claude Code, Codex, Antigravity, OpenCode, Gemini and your own model, including
  several agents on one job.
- **Remote builds and live previews** over SSH tunnels.
- **Bridge profiles.** One app, many computers, connected through Tailscale or SSH.
- **Connected apps.** Other apps can ask for permission and use your agents.
- **Tests before every build.** The bridge and the app are tested on GitHub before a release.

## Open

- **Parallel tasks in git worktrees.** Two jobs in the same project, each in its own folder and
  branch, merged or thrown away separately.
- **A stable channel.** Today every build is published the same way; a slower, stable channel would
  suit people who do not want frequent updates.
- **The bridge as a package.** It is one large Python file. Splitting it into modules, with one
  shared description of the messages, would make contributing easier.
- **macOS.**

Want to help with one of these? See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
