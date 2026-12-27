<p align="center">
  <img src=".github/icon.png" width="128" height="128" alt="Boltty">
</p>

<h1 align="center">Boltty</h1>

<p align="center">
  The AI agents you already use, one key away anywhere on your Mac.
</p>

<p align="center">
  <a href="https://github.com/ruslan-enko/boltty/releases/latest"><img src="https://img.shields.io/github/v/release/ruslan-enko/boltty?label=release" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-black" alt="macOS 26+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT"></a>
</p>

---

Press ⌥Space anywhere, type or say what you want, and press Return. The agent
works in the background while you carry on, and Boltty tells you when it's done
or needs a yes from you.

It drives **Claude Code, Codex, OpenCode, Grok and Antigravity**, the ones
already on your Mac. It has no model or account of its own.

<p align="center">
  <img src=".github/readme/prompt.webp" width="100%" alt="The Boltty prompt, with a request typed in">
</p>

## What it does

- **Ask from anywhere.** Close the panel right away and the agent keeps working.
  ↓ shows your chats, Tab picks another agent. Over Finder it starts in the open
  folder with the selected files.
- **Ask about your screen.** Open the panel, drag across something and ask out
  loud. The answer comes in a small chat beside it, and the agent can point, draw
  and walk you through steps on the screen, or act, asking first as its own chats do.
- **Talk instead of typing.** Dictation works out of the box. Parakeet (25
  languages) and Supertonic (reads answers aloud in 31) run on your Mac if you
  download them.
- **See what's going on.** Each agent has its own face. While it works it stands
  by the notch in a ring that says how far it is, and the notch opens into a small card when it
  is done or needs you: allow a command or answer a short question right there. It
  steps aside when you go to the menu bar, and one switch turns it off. Boltty shows
  how much of each plan is left, too.
- **Have one agent check another.** When Claude Code has changed files, Codex can look
  the work over without touching it, and one press sends what it found back to be
  fixed.
- **You have the last word.** Boltty asks before a command or an edit, unless you
  choose a mode that doesn't.

<p align="center">
  <img src=".github/readme/ask-boltty.webp" width="100%" alt="A small chat beside the selected heading answers, and the agent's pointer stands on it">
</p>

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/ruslan-enko/Boltty/main/install.sh | sh
```

It downloads the latest release, checks it and puts Boltty in Applications. Or
download **[Boltty.dmg](https://github.com/ruslan-enko/boltty/releases/latest/download/Boltty.dmg)**;
it isn't notarized yet, so the first open needs **System Settings › Privacy &
Security › Open Anyway**.

You need **macOS 26 or later** and one of the agents signed in. Boltty can install
an agent for you, and tells you when a new version of itself is out.

## Keys

| | |
|---|---|
| Open or hide the panel | `⌥Space` |
| Ask about the screen | open the panel, drag an area, speak |
| Switch the agent | `Tab` |
| Recent chats / what you asked | `↓` / `↑` |
| Stop the agent | `⌘.` |
| Everything you can do here | `⌘K` |
| Walk the panel without the mouse | `⇧Tab` (`Tab` in a chat), arrows, `Return` |
| Add to what it's doing / queue | `⌘Return` / `Return` |

`⌘Q` puts Boltty away and keeps the agents running; **Quit Boltty** in the menu
bar really quits. Settings › Shortcuts lists everything.

## Privacy

Boltty has no server and collects nothing. Your prompts go to the agent you
picked, as from your terminal, and your chats stay on your Mac. Asking about the
screen sends that area and a picture where only its windows and the menu bar show.
On its own Boltty only asks GitHub once a day for updates. macOS asks for each
permission only when something needs it.

An agent started from Boltty can do what its CLI does in your terminal; Boltty
adds the approvals and the folder you choose. As with a terminal, macOS counts
the agent and the commands it runs as Boltty: what you allow Boltty (Screen
Recording, the microphone, Finder, your Documents folder) they can use too,
without asking again.

## Building from source

```bash
git clone https://github.com/ruslan-enko/boltty.git
cd boltty/apps/macos
open Boltty.xcodeproj   # then ⌘R
```

More in [CONTRIBUTING.md](CONTRIBUTING.md), [ARCHITECTURE.md](ARCHITECTURE.md)
and [CHANGELOG.md](CHANGELOG.md).

## Support

Boltty is free and I build it on my own. If it's useful to you, you can
[buy me a coffee on Ko-fi](https://ko-fi.com/enkowork).

## License

MIT, see [LICENSE](LICENSE). Security problems: [SECURITY.md](SECURITY.md).
