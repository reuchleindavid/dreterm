![DRETerm](docs/banner.png)

# DRETerm

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-8B5CF6)
![Swift](https://img.shields.io/badge/Swift-5.10-C084FC)
![Engine](https://img.shields.io/badge/Engine-SwiftTerm-6D3FD4)

I usually have ten terminal tabs open at once: client shops, servers, a few Claude Code sessions. Every one of them was called "zsh". So I built a Mac terminal that puts the sessions in a sidebar, each with its own name, color and icon, and shows which folder it's in and what's running there.

Apart from that it behaves like Terminal.app.

![DRETerm](docs/screenshot.png)

| Voice input | Command palette |
|---|---|
| ![Voice input](docs/voice.png) | ![Command palette](docs/palette.png) |

## Features

| | |
|---|---|
| **Sessions** | Rename by double-click, color, icon, pin, reorder by dragging, duplicate |
| **Live status** | Current folder and foreground process (`claude`, `npm`, `ssh` …) right in the sidebar |
| **Background activity** | Dot for new output, green check when a longer command finishes, bell |
| **Restore** | Sessions survive a restart: name, color, notes and last folder. Running Claude Code conversations are resumed automatically (`claude --resume <id>`) |
| **Voice input** | Mic button or ⌘⇧A: record with a live level meter, ↩ inserts the whole message (without sending), esc discards. Apple speech recognition, on-device when available |
| **Files** | Drop files into the terminal or paste them after ⌘C in Finder to get their escaped path. Drop a Finder folder on the sidebar to open a session there |
| **Quiet while working** | Selections survive streaming output, and the cursor doesn't flicker while programs like Claude Code redraw |
| **Command palette** | ⌘P searches sessions, snippets, themes and actions |
| **Snippets** | Saved commands, run with one click or just insert |
| **Notes** | Inspector (⌘I) with notes and details per session |
| **Look** | 6 themes, real window transparency with optional blur, any monospace font |

## How it works

- It's a real terminal: login shell, xterm-256color, truecolor. vim, htop, ssh and Claude Code work as usual.
- Folder and process come straight from the kernel (`proc_pidinfo`, `tcgetpgrp`). No shell integration, your `.zshrc` stays untouched.
- ⌥ stays ⌥ and is not used as Meta, so `@`, `[`, `]`, `|` and `{}` work on German keyboard layouts.

## Install

Requires macOS 14 and the Command Line Tools (`xcode-select --install`). Xcode is not needed.

```bash
git clone https://github.com/reuchleindavid/dreterm.git
cd dreterm
./build.sh             # builds dist/DRETerm.app
./build.sh --install   # optional: copies it to /Applications (quits a running DRETerm first)
```

The app UI is in German.

## Shortcuts

| Shortcut | Action |
|---|---|
| ⌘T | New session in the current folder |
| ⌘N | New session in the home folder |
| ⌘W | Close session |
| ⌘⇧R / double-click | Rename |
| ⌘1 … ⌘9 | Jump to session |
| ⌘⌥↑ / ⌘⌥↓ | Previous / next session |
| ⌘P | Command palette |
| ⌘I | Notes & details |
| ⌘F | Find |
| ⌘K | Clear screen |
| ⌘⇧A | Voice input (↩ insert, esc discard) |
| ⌘+ / ⌘- / ⌘0 | Font size |
| ⌘⌥+ / ⌘⌥- | More / less opaque |
| ⌘⇧O | Reveal folder in Finder |
| ⌘⇧C | Copy path |

## Good to know

- **Data:** sessions, snippets and settings live in `~/Library/Application Support/DRETerm/state.json`.
- **Running programs** don't survive an app restart. The session comes back with a fresh shell in its last folder. Claude Code is the exception: DRETerm tracks which conversation runs where (`resume.json`) and resumes it when you open the session.
- **Voice input** needs Dictation enabled (System Settings > Keyboard > Dictation). The app is ad-hoc signed, so macOS may ask for microphone and speech recognition access again after a rebuild.
- **SwiftTerm is pinned to 1.18.0.** Newer versions need Swift 6 and a newer toolchain.
- **The "DRE Violett" theme** uses the colors of [david-reuchlein.de](https://www.david-reuchlein.de/).

## Screenshots

The images in `docs/` come from a second instance with demo sessions, so no real projects end up in the repo.
`DRETERM_DATA_DIR` gives that instance its own data folder, `DRETERM_SNAPSHOT=<folder>` makes it capture its own
window (`main.png`, `palette.png`, `voice.png`) and quit. No screen recording permission needed.

## Layout

```
Sources/DRETerm/
  DRETermApp.swift        App, menus, shortcuts
  Store.swift             State, persistence, one terminal view per session, process poll
  DRETerminalView.swift   Terminal view, drag & drop, paste, cursor handling
  SpeechInput.swift       Voice input and level meter
  SnapshotMode.swift      README screenshots of the own window
  ProcInfo.swift          Folder and foreground process from the kernel
  Models.swift            Session, snippet, settings
  Theme.swift             Color schemes
  ContentView.swift       Window, terminal area, status bar
  SidebarView.swift       Session list, context menu, snippets
  PaletteView.swift       Command palette
  InspectorView.swift     Notes & details
  SettingsView.swift      Settings
Scripts/make_icon.swift   App icon from the logo
Scripts/make_banner.swift README banner
build.sh                  Bundles the .app without Xcode
```

## Planned

- Groups in the sidebar (e.g. per client)
- Split view for two sessions side by side
- macOS notification when a long command finishes
- SSH profiles with one-click connect

## License

MIT, see [LICENSE](LICENSE). Terminal engine: [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) by Miguel de Icaza (MIT).
