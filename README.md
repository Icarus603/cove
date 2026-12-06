<div align="center">

<img src="docs/images/banner.png" alt="Cove: one notch for the whole Mac" width="100%">

<br>

[![Latest release](https://img.shields.io/github/v/release/Icarus603/cove?style=flat-square&color=4A5EE8&label=release)](https://github.com/Icarus603/cove/releases/latest)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111?style=flat-square&logo=apple&logoColor=white)](#install)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-native-111?style=flat-square)](#install)
[![License](https://img.shields.io/badge/license-GPL--3.0-2ea44f?style=flat-square)](LICENSE)

**English** · [繁體中文](README.zh-Hant.md) · [简体中文](README.zh-Hans.md)

[Why Cove](#why-cove) · [Install](#install) · [Using Cove](#using-cove) · [Features](#features) · [Build](#build-from-source)

</div>

---

## Why Cove

The notch is the one piece of screen that is always there and never used. Cove turns it into a small, quiet dashboard: it
opens when you point at it and gets out of the way when you leave. Everything lives in tabs, so you only see what you reach
for.

Three rules shape it:

- **Your files stay where they are.** The player and photo libraries remember a file's location (and follow it if you move
  it). Nothing is copied, moved or locked into a private library, and removing something from a library never deletes the file.
- **Read-only where money is involved.** Markets shows prices and, with a read-only key, your balances. Cove never places an
  order and never asks for a key that could.
- **It looks like you chose it.** Every control follows your own accent colour, and the interface follows the system language.

## Install

<img src="docs/images/icon.png" width="112" align="right" alt="Cove app icon">

Requires **macOS 14 or later**. Built for Apple Silicon.

1. Download `Cove.dmg` from the [latest release](https://github.com/Icarus603/cove/releases/latest) and drag Cove to
   Applications.
2. Cove is not notarized by Apple, so the first time: right-click Cove → **Open**, or allow it in
   **System Settings → Privacy & Security**.
3. After that Cove updates itself through [Sparkle](https://sparkle-project.org): it checks at launch and every hour, and
   installs an update when it will not interrupt you (notch closed, settings closed, no agent waiting for you).
   **About → Check for Updates** forces a check.

## Using Cove

### The first minute

1. **Launch Cove.** A short welcome asks for the permissions the optional features need (calendar and
   reminders, accessibility, music). Grant only what you will use; everything else works without them.
2. **Open the notch.** Point at the notch and hold for a moment; it opens. Move away and it closes. (You can change this to
   a click in **Settings → General**.)
3. **Switch tabs** with the icons along the top: Home, Shelf, Player, Photos, Notes, Markets, Agents. **Bluetooth**, **System** and **Network** are the buttons to the right of the notch, next to the gear.
4. **Open Settings** with the gear in the open notch, or the Cove icon in the menu bar. **Settings → Modules** chooses which
   tabs you see, and the pages under **Features** set up each one.
5. **Make it yours.** **Settings → Advanced** has a custom accent colour; every sidebar, button and focus ring follows it.

### Keyboard shortcuts

Set the two global shortcuts in **Settings → Shortcuts**. Everything else works while the notch is open.

| Where | Keys | What it does |
| --- | --- | --- |
| Anywhere | **⌘⇧I** (changeable) | Open the notch and keep it open; press again to close |
| Anywhere | Quick Note (you pick the keys) | Open Notes with a new note, ready to type |
| Open notch | **Esc** | Close the notch |
| Open notch | **⌘1** – **⌘9**, **⌘0** | Jump to the 1st – 9th tab; ⌘0 is the 10th |
| Open notch | **⌘[** and **⌘]** | Previous and next tab |
| Player tab | **Space** | Play or pause |
| Player tab | **←** and **→** | Back or forward 5 seconds |
| Player tab | **↑** and **↓** | Volume up or down |
| Player tab | **M**, **F**, **N**, **P** | Mute, full screen, next, previous |

A notch opened with a shortcut, or one you have clicked inside, stays open until you press **Esc** or click outside it.
Keys are left alone while you are typing in a note or a search field.

### Play your own audio and video (Player)

1. Open the **Player** tab and press **＋ Add**. Choose files or whole folders (subfolders are included). Cove reads tags and
   cover art for you.
2. **Click** a title to play it. Use the **⋯** that appears on a row for Play next, Add to queue, Add to playlist,
   Show in Finder and more.
3. Filter with **All / Audio / Video**; your playlists follow in the same row, and the row slides sideways when there are many. Search at the top, sort with the ⇅ menu.
4. **Make a playlist.** Press **＋ Playlists** at the right of the row, name it, then press **＋** on what to put in. Or, in the
   Add dialog, pick **Also put in playlist** so new files go straight into one.
5. **Many at once** is for the library window (see 8): select there with a click, **Shift** for a range, **Command** for single
   rows. The list in the notch is for playing: one click plays.
6. **Put a playlist in order:** the ⇅ menu inside a playlist sorts it by file name, by title or backwards; the **⋯** on a
   row moves it up or down.
7. **Video** plays in the notch. Double-click it, press **F**, or use the button to go full screen; pop it out into its
   own window with the arrow button. Controls and the pointer fade when you stop moving.
8. **For bigger jobs,** open **⋯ → Manage Library…** for a full window: a table sorted by any column, select all, remove many
   at once, and every playlist in the sidebar.

> A file Cove cannot add (mkv, webm, or a video encoded as VP9 or AV1) is listed with the reason and how to convert it.
> A file you moved is found again automatically; one that is gone shows *file missing* with a **Locate…** button.

### Keep your photos in albums (Photos)

1. Open the **Photos** tab and press **＋ Add**. Choose photos or folders. In the dialog, **Also put in album** files them
   into an existing album, or a new one you name, as they come in.
2. The tab shows a quick-look strip. Press **Open Photos** for the large window.
3. **Your albums** are in the sidebar. Make one with **New Album**, or select photos and
   use **Add to album**. Press **Select** to choose photos (click each, **Shift** for a range, or **Select All**) and **Done** when finished; outside that mode a click opens the photo.
4. **Arrange an album by hand.** Inside an album, drag a photo in front of another, or select photos and choose
   **Arrange → Move to the start / earlier / later / to the end**. New photos go to the end. The ⇅ menu can switch to date, name
   or recently added instead.
5. **Click** a photo to open it as a plain big picture. Move the mouse to bring up the few controls. There is no close button,
   to keep the picture clean: press **Esc** to go back to the wall (if you have zoomed in, the first press zooms out).

| In the viewer | |
| --- | --- |
| ← / → | Previous / next photo |
| Double-click, **+** / **−**, pinch | Zoom; **0** fits, **1** actual size |
| **I** | Info (name, date, size, albums, folder) |
| **F** | Full screen |
| Esc | Zoom out, then close |

### Jot things down (Notes)

1. In the notch, open the **Notes** tab and press **New** to jot something down: click the page and write; the first line is the title.
   Press **Esc** or click anywhere else when you are done. It is saved as you type.
2. For anything longer, press the window icon (**Open in Window**). The window is an editor and nothing else: the note in a column of
   text, a few faint icons above it. **Show Notes** (the icon at the left, or **⌘L**) brings the list over the left edge, with search,
   your folders and the Trash in one menu; choosing a note puts it away again. **⌘N** starts a new note.
3. The editor shows **Markdown** as you type (headings, **bold**, *italic*, ~~strike~~, `code`, quotes, lists, links). The text itself is
   never changed. A `- [ ]` line is a checklist item: click its box to tick it. Return in a list carries the list on. **⌘F** finds in the note.
4. The **⋯** menu pins a note (pinned notes are listed first), moves it to a folder, exports it, or sends it to the **Trash**, where it
   stays for 30 days and can be restored.

> Notes are Markdown files, one per note, kept on this Mac in `~/Library/Application Support/Cove/Notes/` (a folder there is a folder of notes; deleted notes wait in `.trash`). You can open them in any editor, and notes you add to that folder from outside show up in Cove. Nothing is sent anywhere.

### Watch the markets (Markets)

1. Open the **Markets** tab. Add pairs with the search; they appear as live cards.
2. Click a card for the chart: scroll or pinch to zoom, drag through history, hover for the crosshair and details. Switch the
   interval, and turn on SMA, EMA, RSI, MACD or Bollinger bands.
3. **Settings → Markets** has the rising and falling colours, a *Hide balance* switch and an optional **read-only** Binance API
   key to show your balances. Cove cannot trade, and you should never give it a key that can.

### Check your connection (Network)

1. Press the **Network** button to the right of the notch. Cove checks the connection when the tab opens, and again a moment after your network changes while it is open.
2. The tab shows a verdict for **Claude** (*Suitable*, *Risky* or *Not suitable*) and six small cards: the exit address, security, how fast `claude.ai`, `api.anthropic.com` and `platform.claude.com` answer, leaks, consistency, and route and status. Each card has coloured pills for how it went.
3. **Details** opens a window with one page for each group of checks. Every check says what it does, why it matters, the result, the evidence behind it (timings, lookup answers, blocklist results) and what to do when it warns. **Copy report** puts the result on the pasteboard, with the address masked.
4. **Settings → Network** turns the automatic check off and lists every outside service the checks ask.

> The checks measure what Cove sees. A browser with its own proxy can see something else. Address types (data centre, proxy) are a third party's guess, not Anthropic's decision. Nothing is stored.

### Watch your coding agents (Agents)

1. Start Claude Code, Codex, Gemini CLI, Cursor or any of 30+ other agents in a terminal or editor as usual.
2. A mascot beside the closed notch shows what they are doing. Open the notch from it to land on the **Agents** tab: every
   session with its state, and any tool call or question waiting for you.
3. **Approve or deny** a tool call, or answer a question, right there.
4. **Settings → Agents → Connections** lists the tools Cove found on this Mac. Hooks are added for them after their configs are backed up,
   and you can switch any off.

### Move files through the Shelf

**Drag files onto the notch** to park them on the Shelf, then drag them out into another app, or send them with AirDrop. In
Cove, dropping always means the Shelf; the Player and Photos libraries use their **Add** buttons.

**Several at once:** drag across empty space on the Shelf to draw a selection box (or **Command**-click and **Shift**-click
items), then drag any selected item and the whole group comes out together.

## Features

| Tab | What it is |
| --- | --- |
| **Home** | Now-playing controls (the system's, or the Player's when it has a track loaded), calendar and system HUDs. |
| **Shelf** | A drag-and-drop shelf for files, with AirDrop. |
| **Player** | An audio and video library with playlists, a queue, a pop-out window and a mini player. |
| **Photos** | A reference-based photo library with your own albums, a large window and a quick-look strip. |
| **Notes** | Markdown notes as plain files: a minimal editor window, folders, pinning, a Trash, checklists and search, kept on this Mac. |
| **Markets** | Live Binance prices and candlestick charts, from 5 minutes to a month. |
| **Bluetooth** | Your paired Bluetooth devices, the connected ones first with their battery (each earbud and the case separately). |
| **System** | CPU, memory and cache, GPU, power draw and battery, free disk space and its traffic, and network speed, with the last minute charted. |
| **Network** | Checks whether this connection suits Claude: region, API access, speed, address type, leaks and reputation, with the evidence. |
| **Agents** | Live status of Claude Code, Codex, Gemini CLI, Cursor and 30+ other coding agents. |

### Player

- **Formats:** mp3, m4a, aac, flac, wav, aiff, caf, mp4, m4v and mov, played by the system's media engine.
- **Library:** files or whole folders; tags and cover art read for you; search, filter, sort; resumes where each file was left.
- **Playlists:** arrange by hand, by file name or by title; add straight into one from the Add dialog; select many in the library
  window. A gold **Last played** tag shows the episode a playlist stopped at, and opening it scrolls there.
- **Progress:** a thin gold bar under each row shows how far you got (live on the row that is playing, full once finished).
- **Playing:** shuffle, repeat, speed, volume, audio and subtitle tracks, an up-next queue.
- **Video:** in the notch, in a resizable pop-out window, or full screen, with controls that fade.
- **Mini player:** a small cover (or the live video) beside the closed notch while something plays.
- **Library window:** a full table for bulk work.

### Photos

- **Albums are yours.** No timeline, no folder guessing: create albums, add in bulk, and arrange each one by hand.
- **Formats:** JPEG, PNG, HEIC, TIFF, GIF (animated), WebP and BMP. RAW and design files are named and left alone.
- **Viewer:** zoom, pan, actual size, slideshow, info, full screen; an open photo shows only the picture.
- **Built for large libraries:** a SQLite database with thumbnails made on demand, so the list opens at once (a 3,000-photo
  import takes under a second in tests).
- Missing files (a drive that is not connected) are shown as missing, never dropped.

### Markets

- Live prices and candlestick charts from Binance, updated from the per-trade stream and a local order book, not polled.
- Zoomable, scrollable history with a crosshair and detail tooltip; SMA, EMA, RSI, MACD and Bollinger bands.
- A searchable watchlist; configurable rising and falling colours.
- Read-only. **Cove cannot trade.**

### Network

- One verdict for Claude, with the reasons: an unsupported country, an API that refuses the region, hosts that are slow or unreachable, a data-centre or proxy address, blocklists, DNS, IPv6 and UDP leaks, a time zone that does not fit, and Anthropic's own status page.
- Each Claude host is asked several times on fresh connections, with the lookup, handshake and first-byte times shown. The Cloudflare trace on `claude.ai` and `api.anthropic.com` shows whether the web and the API exit from the same address.
- Reads how this Mac routes its traffic (system proxies, tunnels, fake-IP proxies), which explains why a browser with its own proxy can see something else.
- DNS is read through the system resolver and DNS-over-HTTPS, so a fake-IP proxy does not hide a leak.
- No score and no history: every verdict comes with the checks behind it. Nothing runs in the background.

### Agents

From [CodeIsland](https://github.com/wxtsky/CodeIsland): live status for Claude Code, Codex, Gemini CLI, Cursor and 30+ other
coding agents; approve tool calls and answer questions from the notch; a mascot beside the closed notch; opening the notch
from it lands on this tab.

### Home and Shelf

Media controls, calendar, HUDs and the drag-and-drop shelf come from
[Boring.Notch](https://github.com/TheBoredTeam/boring.notch).

### Everywhere

- **Updates itself** (see [Install](#install)).
- **Your accent colour** is used by every sidebar, button and focus ring.
- **Languages:** English, 简体中文, 繁體中文 and more; it follows the system language.

## Build from source

You need Xcode.

```bash
xcodebuild -project boringNotch.xcodeproj -scheme boringNotch build
```

Each package has its own tests: `swift test` inside and `Packages/AgentHub`.
Headless checks for the Player and Photos logic live in `scripts/` (`test-player.sh`, `test-indicators.sh`) and in the
screenshot harness (`scripts/shots.sh`). `python3 scripts/make_banner.py` redraws the banner above.

### Layout

```
boringNotch/              the app (a fork of Boring.Notch)
  modules/                Player, Photos, Notes, Markets, Network and the other tabs
Packages/NotchKit         NotchModule and ModuleRegistry (the tab system), NetCheck (the network checks)
Packages/AgentHub         CodeIsland's engine, hook bridge and agent tab
Design/make_icons.swift   draws the app and menu bar icons
scripts/                  packaging, update feed, banner and test scripts
docs/                     README images
```

## Releasing

```bash
scripts/package.sh                 # Release build, signed, build/Cove.dmg
scripts/make-appcast.sh 1.0.0      # build/appcast.xml, signed with the Sparkle key in your Keychain
gh release create v1.0.0 build/Cove.dmg build/appcast.xml --title "Cove 1.0.0"
```

The update feed is `releases/latest/download/appcast.xml`, so every release uploads both files. Keep the Sparkle private key:
losing it means installed copies can no longer verify updates. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` before
each release.

## License

[GPL-3.0](LICENSE). Includes MIT-licensed code from CodeIsland; its notice is in `Packages/AgentHub/LICENSE-CodeIsland`.

## Credits

Cove is built on [Boring.Notch](https://github.com/TheBoredTeam/boring.notch) and
[CodeIsland](https://github.com/wxtsky/CodeIsland), and uses [Sparkle](https://sparkle-project.org) for updates. Thanks to
their authors.
