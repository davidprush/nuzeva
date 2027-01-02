# Nuzeva

> **Nuzeva is a native macOS app for Apple Silicon that brings notes, news, world events, markets, your day, an offline library, YouTube transcripts and a local assistant together, keeps them as plain files, and syncs them between your own Macs.**

![Version](https://img.shields.io/github/v/release/davidprush/nuzeva?label=version)
![Platform](https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-000000)
![Swift](https://img.shields.io/badge/Swift-6%20%7C%20SwiftUI-F05138)
![License](https://img.shields.io/github/license/davidprush/nuzeva)

![Nuzeva HUD in the Dark look: situation summary, alerts, globe and brain graph previews, intel feed, hazards, markets and the day dock](docs/screenshots/v120-main-window-dark.png)

Current version: 1.2.0, build 37.

## At a Glance

| Field | Value |
| --- | --- |
| Current Release | `v1.2.0` (build `37`) |
| Platform | macOS 15+ (Apple Silicon / `arm64` only) |
| Stack | Swift 6.2, SwiftUI, Metal, MLX in a separate worker process, bundled yt-dlp helper (userland, no sudo) |
| CLI Helper | `nuzeva` (`Nuzeva.app/Contents/Helpers/nuzeva`: headless Primary, pairing, status, adopt, join, push) |
| Local Data | `~/Library/Application Support/Nuzeva/` plus the data folder chosen at setup (vault, desk records, versions, snapshots) |
| License | MIT (see [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md)) |

## Why Nuzeva

Nuzeva is the native successor to NuzeHub (a web app) and the SecondBrain Markdown vault. It gives one person a single desktop place for notes, feeds, world events, markets, tasks, an offline library and a local assistant, with the notes kept as Markdown files they own. It is desktop only: there is no web interface, no account and no cloud service, and a remote Mac joins only as a local client.

- **Your data is files.** Notes stay Markdown in a folder you choose, on an internal disk or an external drive. Everything else is JSON and SQLite beside them.
- **Adopt what you have.** Nuzeva opens an existing SecondBrain vault where it is, and copies NuzeHub's desk data in. It never edits or removes the NuzeHub files.
- **One Primary, any number of clients.** Macs link with a 6-digit code over Thunderbolt, Ethernet or Wi-Fi. The link uses TLS 1.3, and each Mac pins the other's certificate.
- **Headless Primary.** A Primary can be installed and run over SSH without opening a window. The pairing code, port and fingerprint are printed in the terminal.
- **Desktop only.** There is no web interface. To use Nuzeva on another Mac, install Nuzeva there; a remote Mac joins only as a local client.
- **No password.** Nothing uses `sudo` or asks for the Mac's password. macOS may still ask you to allow access to folders, external drives or the local network.

## Features

- **Vault & Mirrors (new in 1.2.0):** [Settings > Vault & Mirrors](#vault--mirrors) shows every Mac that holds the vault and SecondBrain data, adds mirrors with pairing codes that stay masked in Settings, and detaches Macs safely.

- **HUD:** a situation summary with stories, notes and tasks counts, alerts, the intel feed, hazards, a pulse of your notes, live previews of the globe and the brain graph, markets and the day dock. Panels can be moved, hidden and resized.
- **Globe and Map:** a Metal 3D globe and a 2D whole-world map with news, earthquakes, volcanoes, storms, country borders, day and night, and places named in your notes. The base map is bundled.
- **News:** ranked stories from your feeds, a reader, a morning brief and saved items. The brief can be saved to the vault, and your feedback on it (aspect chips, a note, thumbs up or down) is learned as preferences that gently adjust later ranking.
- **Markets:** a watchlist with sparklines, a chart with ranges from 5 days to 1 year, holdings and price alerts.
- **Day:** tasks with priority and due dates, week view, a focus timer, automations that run on this Mac, and a daily history.
- **Brain and Graph:** Markdown notes in PARA folders, backlinks, tags, word and meaning search, secret notes behind a passcode, and a 3D graph of the vault with a local view. Connection rules find related notes, transcripts, briefs and saved articles, and findings quote their sources word for word.
- **Library and YTT:** transcripts, the offline Wikipedia library with a full article reader, one-off and playlist YouTube grabs, followed channels and schedules, an inbox, advanced and saved searches, and Google Takeout import.
- **Assistant:** questions about your notes, saved chats and ideas, answered by a local model.
- **Systems and Settings:** Primary and client roles, linked Macs, 6-digit linking, install over SSH, storage and adoption, sources, models, appearance and acknowledgements.
- **Headless Primary:** the same program runs without a window, in the background or at login, and can be installed on another Mac over SSH with your own key.

## Screenshots

The screenshots are Retina renders of Nuzeva 1.2.0 with made-up demo data. The offscreen renders show a solid background in place of the app's blurred transparency.

| HUD (Light) | Vault & Mirrors on a client (Light) |
| --- | --- |
| ![HUD, Light](docs/screenshots/v120-main-window-light.png) | ![Vault & Mirrors on a client, Light: detaching other Macs is disabled](docs/screenshots/v120-vault-mirrors-client-light.png) |
| **Settings (Dark)** | **Vault & Mirrors on a client (Dark)** |
| ![Settings, Dark](docs/screenshots/v120-settings-dark.png) | ![Vault & Mirrors on a client, Dark: detaching other Macs is disabled](docs/screenshots/v120-vault-mirrors-client-dark.png) |

<p align="center">
  <a href="docs/screenshots/v120-settings-light.png"><img src="docs/screenshots/v120-settings-light.png" alt="Nuzeva 1.2.0 Settings, Light" width="100%"></a>
</p>

## Requirements & Installation

- An Apple Silicon Mac (arm64).
- macOS 15 or later.
- To build from source: Xcode with the Swift 6.2 toolchain or later (`Package.swift` uses swift-tools-version 6.2), and Git. Swift Package Manager downloads the dependencies on the first build.
- Optional: nothing else. The YouTube transcript helper, yt-dlp, is bundled. Local models are optional and are not bundled.

### Download the DMG (Recommended)

1. Download `Nuzeva-1.2.0.dmg` and `Nuzeva-1.2.0.dmg.sha256` from the [latest release](https://github.com/davidprush/nuzeva/releases/latest), and check the download:

   ```sh
   shasum -a 256 -c Nuzeva-1.2.0.dmg.sha256
   ```

2. Open the DMG and drag `Nuzeva.app` to `Applications`. For an install without administrator rights, use your own `~/Applications` folder instead.
3. Open Nuzeva and complete the first-run setup.

The app and the DMG are signed ad hoc, not notarized. If you download the DMG in a browser, macOS marks it as downloaded and asks you to approve it in System Settings > Privacy & Security. A copy made over SSH, or with `nuzeva push`, is not marked.

The command-line tool is the same program as the app:

    ~/Applications/Nuzeva.app/Contents/Helpers/nuzeva help

### Build from Source

    git clone https://github.com/davidprush/nuzeva.git nuzeva
    cd nuzeva
    scripts/build_dmg.sh          # builds dist/Nuzeva.app and dist/Nuzeva-VERSION.dmg, writes its .sha256, and keeps debug symbols outside the app

    swift build -c release -j 2
    NUZEVA_WORKER=.build/release/NuzevaMLXWorker swift test -c release -j 2

`scripts/build_dmg.sh` builds `NuzevaApp` and `NuzevaMLXWorker` in release mode with `-j 2`. It checks the SHA-256 of the bundled yt-dlp against the published checksum, copies yt-dlp and its license notices and corresponding source into the app, adds the MLX Metal library, the world data and the icon, writes `Info.plist`, signs everything ad hoc and creates the DMG. The build number is the number of commits. Use `-j 2` on machines with limited memory.

The DMG is large (about 268 MB for 1.2.0) because it carries the yt-dlp executable and the source archives of its components.

## Quick Start & Usage

### First run

The setup screen offers three ways to begin:

| Choice | What happens | Role |
| --- | --- | --- |
| Start fresh | Creates an empty vault with a few starter notes, and the starter feeds and topics. | This Mac becomes the Primary |
| Adopt my data | Uses your SecondBrain vault, transcripts and Wikipedia file where they are, and copies in your NuzeHub desk data. | This Mac becomes the Primary |
| Join a Primary | Links to a Mac that already runs Nuzeva, with its 6-digit code. This Mac keeps its own full copy. | This Mac becomes a client |

When you start fresh or adopt, you choose where the data folder lives: the internal disk, an external drive or another folder. It can be moved later from Settings with a verified copy.

Adoption starts with a read-only check (`nuzeva adopt --check` on the command line) that reports counts and writes nothing. The vault, transcripts and Wikipedia library stay where they are. Service keys saved by NuzeHub move to the login Keychain only if you ask.

### Check the installed version

```sh
/Applications/Nuzeva.app/Contents/Helpers/nuzeva version
```

Expected output:

```text
Nuzeva 1.2.0 (37)
```

### Roles: Primary and clients

- One Mac is the **Primary**. It holds the authoritative copy, fetches feeds, hazards and markets, and runs automations and YTT schedules while it is running.
- Every other linked Mac is a **client**. A client keeps a full copy of the notes, works while the Primary is away, and syncs when the Primary is reachable again. When both sides changed the same note, both copies are kept.
- Macs link with a 6-digit code. The code works once, and a wrong try replaces it. `nuzeva pair` shows the current code, the port, the Mac's names and its certificate fingerprint. `nuzeva pair --new` makes a new code.
- The default port is 48021, and the Bonjour service is `_nuzeva._tcp`.
- Any linked Mac can become the Primary. On the Systems tab, the Primary can hand over to a chosen Mac, or a client can use "Make this Mac the Primary". Every file is checked before the switch.

### Vault & Mirrors

Settings > Vault & Mirrors lists every Mac that holds the vault and SecondBrain data, with live note counts, total data sizes and preferred addresses (Tailscale MagicDNS when available, with a local network fallback).

**Multi-Mac Primary/client linking.** The Primary holds the authoritative copy, and each client keeps a full copy. Generate a one-time six-digit code on the Primary and use it to add another Mac as a mirror. Links use TLS 1.3, and each Mac pins the other's certificate. In Settings, pairing codes stay masked until you press **Reveal** and confirm. They hide again after 30 seconds or when the window loses focus. **Copy** puts the code on the pasteboard as a concealed item and clears it after 60 seconds.

**Secure detach.**

- Only the Primary detaches other Macs. The Primary refuses requests from a client to detach another Mac, and client Settings disable that action.
- Nothing is removed until every remaining Mac has been verified to hold a complete copy, checking SHA-256 hashes, byte sizes, note counts and SecondBrain records. The last remaining holder can never be detached.
- A Mac leaving the group freezes writes, finishes syncing in progress and checks the data again before finalizing. Its local folders move into a dated holding folder (`DetachedCopies/`), with a journal that allows the operation to resume or roll back. Adopted external vaults and separate offline Wikipedia libraries stay in place unless you choose otherwise.
- A Mac that the Primary detaches can rejoin without a pairing code within 30 minutes. The rejoin uses a single-use token generated by the Primary and bound to that Mac's pinned certificate. A client that leaves on its own needs a fresh six-digit code to rejoin, as does any Mac after the 30-minute window.

### Headless Primary and the command line

A headless Primary runs without a window, for example on a Mac you reach over SSH. It uses the same data as the app. Only one Nuzeva may own a Mac's data at a time, either the app or the headless service.

    N=~/Applications/Nuzeva.app/Contents/Helpers/nuzeva

    $N serve [--port N] [--data FOLDER] [--name NAME]    Run as a headless Primary in this terminal
    $N start [--login] [same options]                   Run in the background; --login also starts it at login
    $N stop                                             Stop the background Primary and its login item
    $N login [off]                                      Show or remove the login item
    $N pair [--new]                                     Show the 6-digit code, port, names and fingerprint
    $N status                                           Show role, notes, linked Macs and the data folder
    $N devices [--unlink ID]                            List or unlink Macs
    $N adopt [--vault F] [--nuzehub F] [--wiki F] [--data FOLDER] [--check]
    $N join ADDRESS --code N [--port N] [--data FOLDER] Link this Mac to a Primary as a client
    $N push USER@HOST [--serve] [--login] [--ssh-port N] [--identity FILE]
                                                        Install on another Mac over SSH with your own key
    $N version

Starting at login uses an optional per-user LaunchAgent (`com.nuzeva.primary`), so no administrator password is needed. `push` copies this app to `~/Applications` on the other Mac with SSH keys you already have. No password is asked for or stored.

To set up a headless Primary on another Mac from this one:

    $N push you@mac-mini.local --serve --login   # install and start there
    # then, on that Mac:
    $N pair                                      # read the code, port and fingerprint

Do not open the windowed app on a Mac that is running the headless service; the two cannot own the data at the same time.

### Moving to another Mac

Settings, Data & Backup, Export writes one .nuzevabundle file with the settings, desk records and notes you tick. Import on another Mac shows what would change before anything does, then merges or replaces. A backup is taken first, so one click undoes the import.

The file is a plain ZIP and is not encrypted. It never holds machine paths, Mac names, link identity, pairing, passcodes or Keychain keys. If a note or item you export contains a Mac name, your account name, a private file path or a key, the export stops, no file is written, and Nuzeva lists what to change. It never rewrites a note. Secret notes are left out unless you unlock and tick them. A Mac linked as a Client cannot import; import on its Primary.


### Troubleshooting

- **macOS blocks the first launch of a downloaded DMG.** The app is signed ad hoc and not notarized. Approve it in System Settings > Privacy & Security, or copy the app over SSH, which does not mark it as downloaded.
- **Another Mac does not appear, or a join stays silent.** Allow local network access for Nuzeva when macOS asks; if macOS kept the request silent, press Allow in System Settings > Privacy & Security > Local Network. Check that both Macs can reach each other on the link port, and use a new code with `nuzeva pair --new` if the code was used or mistyped.
- **The window says another Nuzeva owns the data.** Only one Nuzeva may own a Mac's data at a time. Stop the headless Primary with `nuzeva stop` before opening the windowed app, or quit the app before starting the service.
- **The vault shows as read-only.** The data folder is on an external drive that is not connected. Nuzeva shows the last copy read-only and never treats the vault as empty; reconnect the drive.
- **The Assistant or brief has no model.** Models are not bundled. Open Settings > Models and download one, or choose an installed model.
- **A YouTube grab fails.** The bundled yt-dlp does the download. The failure note in the YTT tab gives the reason; some videos have no captions or are unavailable.

## Architecture & Repository Layout

Nuzeva is a native Swift package with SwiftUI and Metal views. Each module is its own Swift target, and lower modules do not depend on the window. MLX runs only in the separate `NuzevaMLXWorker` process, so a bad model cannot crash the app. The YouTube helper yt-dlp is a separate bundled executable that Nuzeva runs as a helper process.

Each module is its own Swift target. Lower modules do not depend on the window.

| Module | Job | Depends on |
| --- | --- | --- |
| NuzevaCore | Paths, codecs, safe files, record types | none |
| NuzevaStore | Data folder, vault scan, note versions, desk records, snapshots, moving, drive loss | NuzevaCore |
| NuzevaBrain | Notes, Markdown, links, index, word and vector search | NuzevaCore, NuzevaStore |
| NuzevaAdopt | Opening existing SecondBrain and NuzeHub data, NuzeHub import | NuzevaCore, NuzevaStore, NuzevaBrain |
| NuzevaLink | Identity, 6-digit pairing, TLS 1.3 channel, Primary service, client sync, moving the Primary, Vault & Mirrors | NuzevaCore, NuzevaStore |
| NuzevaFeeds | RSS 2.0, RSS 1.0 and Atom feeds, and NuzeHub's story ranking | NuzevaCore |
| NuzevaHazards | Earthquakes, volcanoes and storms from public feeds | NuzevaCore |
| NuzevaMarkets | Quotes and charts from several sources | NuzevaCore |
| NuzevaWorld | Metal globe and map geometry | NuzevaCore |
| NuzevaGraph | Metal brain graph: layout, colors for every look, hubs, bridges, clusters and what lights up | NuzevaCore |
| NuzevaLibrary | Transcripts, caption formats and the offline Wikipedia library | NuzevaCore, NuzevaStore, NuzevaBrain |
| NuzevaBrief | Saving a brief as a note, recorded feedback, guidance for the next brief, export | NuzevaCore, NuzevaBrain |
| NuzevaConnect | Connection rules, candidate pairs, groups, findings with checked quotes | NuzevaCore, NuzevaBrain |
| NuzevaYTT | YouTube transcripts: grabs, followed channels, schedules, inbox, search, Takeout | NuzevaCore, NuzevaStore, NuzevaBrain, NuzevaLibrary |
| NuzevaMLX | Client side of the model worker. Links no MLX code, so a bad model cannot crash the app | NuzevaCore |
| NuzevaMLXWorker | The separate process that runs MLX models (the only target that links MLX) | NuzevaCore, NuzevaMLX, MLX packages |
| NuzevaUI | Engine, command line, window, the 13 tabs, System, Dark, Light, HUDdy and HUDdy Slate looks, setup | all modules above except NuzevaMLXWorker |
| NuzevaApp | App entry point; also the `nuzeva` command line | NuzevaCore, NuzevaStore, NuzevaLink, NuzevaUI |

The products are `NuzevaApp` and `NuzevaMLXWorker`.

```text
.
├── README.md                 This file
├── CONTRIBUTING.md           How to propose changes
├── GROK_CONTEXT.md           Orientation notes for AI coding agents
├── CHANGELOG.md              Release history
├── LICENSE                   MIT license for Nuzeva's own code
├── NOTICE, NOTICE.md         Third-party software, assets, licenses and attributions
├── LICENSES/                 License texts of the Swift packages and of MLX and its bundled components
├── Package.swift             Swift package: modules, products and dependencies
├── Package.resolved          Pinned dependency versions
├── docs/screenshots/         Screenshots used in this README
├── Resources/                App icon master and World/ (earth images, country shapes, CREDITS.md)
├── Sources/                  One folder per module (see the module table)
├── Tests/NuzevaTests/        Unit and engine tests
├── Vendor/                   Bundled yt-dlp, its published checksums, and license notices and source
└── scripts/                  Build, checks and fixtures
```

### Scripts

| Script | Purpose |
| --- | --- |
| `scripts/build_dmg.sh` | Builds `dist/Nuzeva.app` and `dist/Nuzeva-VERSION.dmg`, and archives debug symbols outside the app |
| `scripts/check_install.sh` | Installs from the DMG into a scratch folder and checks the headless Primary, a joining client, relaunch and an absent Primary, with made-up data |
| `scripts/check_ssh.sh` | Checks `nuzeva push` against a throwaway SSH server on 127.0.0.1 with its own keys. Changes no SSH settings |
| `scripts/capture.sh` | Opens the app on each tab and saves a picture of its real window |
| `scripts/window.swift` | Helper for `capture.sh`: prints the id of a process's largest window |
| `scripts/make_fixture.py` | Writes a made-up SecondBrain vault, NuzeHub folder and Wikipedia file for tests and screenshots |

## Configuration

Paths below are typical. You choose the data folder during setup.

| What | Where |
| --- | --- |
| This Mac's own state: identity, pairing, fleet list, search index, settings, logs, and the last-known copy used when a drive is missing | `~/Library/Application Support/Nuzeva` |
| Data folder | The folder chosen at setup. It holds `nuzeva-store.json`, `desk/` (records that are not notes), `versions/` (note history), `trash/` and `snapshots/` |
| Vault | `Vault/` inside the data folder for a fresh start, with the PARA folders `00 Inbox`, `10 Projects`, `20 Areas`, `30 Resources`, `40 Archives`, `Daily`, `Templates` and `Attachments`. An adopted SecondBrain vault stays in its own folder, which may be on an external drive |
| Wikipedia library | An adopted NuzeHub library file, read-only, plus Nuzeva's own small file for articles you add |
| Login item | `~/Library/LaunchAgents/com.nuzeva.primary.plist`, only if start at login is on |
| Models | Existing Hugging Face cache folders, such as `~/.cache/huggingface/hub`. Nothing is downloaded unless you press Download |
| Service keys | The login Keychain, only if you asked to move them there |

A folder on an external drive is remembered by the drive's identity as well as its path. If the drive is missing, Nuzeva shows the last copy read-only and never treats the vault as empty.

### Privacy and security notes

- Notes are plain Markdown files. Secret notes stay hidden until unlocked, and they are never indexed or sent to a model.
- The search index lives on this Mac only and can be rebuilt at any time.
- Linked Macs talk over TLS 1.3 with pinned certificates, after pairing with a 6-digit code.
- This Mac's certificate and key are kept in a private file (mode 600), so macOS never asks for a Keychain password for them.
- The base map is bundled, so no map service sees where you look. News, hazard and market data come from the public sources listed in the app.
- Models run locally in a separate worker process. Models are downloaded only when you ask.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for coding standards, test requirements, and privacy rules. Notes for AI coding agents are in [GROK_CONTEXT.md](GROK_CONTEXT.md).

## Roadmap & Acknowledgments

- **History:** see [CHANGELOG.md](CHANGELOG.md). Nuzeva 1.2.0 is build 37 and added Vault & Mirrors; 1.1.0 added export and import.
- **Background:** Nuzeva continues **NuzeHub**, the web app whose tabs and features it carries forward, and **SecondBrain**, the Markdown vault with PARA folders that Nuzeva reads and edits directly. The notes follow SecondBrain's front matter (id, tags and privacy tiers). Vault folders that Obsidian uses, such as `.obsidian`, are left alone.
- **Acknowledgments:** [NOTICE.md](NOTICE.md) lists every bundled or linked dependency and asset with its license: the Swift packages resolved by Swift Package Manager (MLX Swift, MLX Swift LM, Swift Hugging Face, Swift Transformers and their dependencies), with license texts in `LICENSES/`; the bundled yt-dlp executable (GPLv3+), whose notices and full corresponding source are in `Vendor/licenses/` and ship inside the app; and the base map images and country shapes, credited in [`Resources/World/CREDITS.md`](Resources/World/CREDITS.md).
- Created by David P. Rush.

## License

Nuzeva's own code is under the [MIT License](LICENSE). The third-party components keep their own licenses, listed in [NOTICE.md](NOTICE.md).

The bundled yt-dlp executable is a separate program under GPLv3+. Nuzeva runs it as a helper process and does not link against it, so it is distributed alongside Nuzeva as an aggregate and does not change the license of Nuzeva's own code.
