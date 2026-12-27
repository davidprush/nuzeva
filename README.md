# Nuzeva

Nuzeva is a native macOS app for Apple Silicon. It brings together notes, news, world events, markets, your day, an offline library, YouTube transcripts and a local assistant, and keeps them in sync between your own Macs. It is the native successor to NuzeHub (a web app) and the SecondBrain Markdown vault.

![Nuzeva HUD in the Dark look: situation summary, alerts, globe and brain graph previews, intel feed, hazards, markets and the day dock](docs/screenshots/hud-dark.png)

## Highlights

- **Your data is files.** Notes stay Markdown in a folder you choose, on an internal disk or an external drive. Everything else is JSON and SQLite beside them.
- **Adopt what you have.** Nuzeva opens an existing SecondBrain vault where it is, and copies NuzeHub's desk data in. It never edits or removes the NuzeHub files.
- **One Primary, any number of clients.** Macs link with a 6-digit code over Thunderbolt, Ethernet or Wi-Fi. The link uses TLS 1.3, and each Mac pins the other's certificate.
- **Headless Primary.** A Primary can be installed and run over SSH without opening a window. The pairing code, port and fingerprint are printed in the terminal.
- **Desktop only.** There is no web interface. To use Nuzeva on another Mac, install Nuzeva there; a remote Mac joins only as a local client.
- **No password.** Nothing uses `sudo` or asks for the Mac's password. macOS may still ask you to allow access to folders, external drives or the local network.

Current version: 1.1.1, build 29.

## Contents

- [Highlights](#highlights)
- [Features](#features)
- [Tab-by-tab guide](#tab-by-tab-guide)
- [Moving to another Mac](#moving-to-another-mac)
- [First run](#first-run)
- [Roles: Primary and clients](#roles-primary-and-clients)
- [Headless Primary and the command line](#headless-primary-and-the-command-line)
- [Where data lives](#where-data-lives)
- [Architecture](#architecture)
- [Requirements](#requirements)
- [Install from the DMG](#install-from-the-dmg)
- [Build from source](#build-from-source)
- [Testing](#testing)
- [Troubleshooting](#troubleshooting)
- [Repository layout](#repository-layout)
- [Scripts](#scripts)
- [Privacy and security notes](#privacy-and-security-notes)
- [Changelog](#changelog)
- [License](#license)
- [Third-party software and assets](#third-party-software-and-assets)
- [Credits and background](#credits-and-background)

## Features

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

## Tab-by-tab guide

The screenshots use made-up demo data. The HUD in Dark and Light was taken with build 21, just before build 22, with the Mac name in the header left blank; the HUDdy Slate and HUDdy pictures were taken with build 19 and show a demo name.

| Tab | What it holds |
| --- | --- |
| HUD | Situation summary, alerts, intel, watchlist, a pulse of your notes, the day dock, and live previews of the globe and graph |
| GLOBE | 3D globe with news, hazards and note places |
| MAP | 2D whole-world map with a country filter and a 24-hour timeline |
| NEWS | Stories, reader, brief with Save to Brain and preference learning, and saved items |
| MARKETS | Watchlist, chart, holdings and alerts |
| DAY | Today, week, automations and history |
| BRAIN | Notes in PARA folders, editor, backlinks, tags, search and the Connections panel |
| GRAPH | 3D graph of your notes: vivid colors, color by group, cluster, connections or recency, hubs, bridges, isolated notes, and clusters you can focus |
| LIBRARY | Transcripts, the offline Wikipedia library with its article reader, and files |
| YTT | YouTube transcripts: one-off and playlist grabs, followed channels and schedules, inbox, advanced and saved searches, and Google Takeout import |
| ASSISTANT | Questions about your notes, chat and ideas |
| SYSTEMS | Primary, clients, linked Macs, 6-digit linking and install over SSH |
| SETTINGS | Storage, adoption, sources, models, privacy, Second Brain connection rules, and the Acknowledgements panel |

The default look is System, which follows macOS light or dark. Dark, Light, HUDdy and HUDdy Slate can be chosen in Settings, Appearance. HUD panels can be moved, hidden and resized. In a small window, columns that do not fit move behind a switcher instead of being cut off.

### HUD

The HUD gathers the day on one screen: the situation summary and hazards on the left, alerts with the globe and graph previews and the pulse of your notes in the middle, and the intel feed and markets on the right.

| System, macOS in Dark | System, macOS in Light |
| --- | --- |
| ![HUD, Dark](docs/screenshots/hud-dark.png) | ![HUD, Light](docs/screenshots/hud-light.png) |

| HUDdy Slate | HUDdy |
| --- | --- |
| ![HUD, Slate](docs/screenshots/hud-slate.png) | ![HUD, HUDdy](docs/screenshots/hud-huddy.png) |

### Globe and Map

The Globe shows hazards and news places on a 3D earth, with layers, filters and an event list; selecting an event opens its details. The Map draws the same data on a flat world map with a country panel and a 24-hour timeline.

| Globe | Map |
| --- | --- |
| ![Globe: 3D earth with hazards, layers and event list](docs/screenshots/globe-slate.png) | ![Map: flat world map with country panel and timeline](docs/screenshots/map-slate.png) |

### News and Markets

News lists ranked stories with topic filters, opens the selected story in the reader, and builds a morning brief. Markets shows the watchlist, the chart of the selected symbol, holdings, price alerts and news about the symbol.

| News | Markets |
| --- | --- |
| ![News: stories, reader and morning brief](docs/screenshots/news-slate.png) | ![Markets: watchlist, chart, holdings and alerts](docs/screenshots/markets-slate.png) |

### Day and Brain

Day keeps tasks, the week calendar, automations and history. Brain is the notes library: PARA folders, the note list, the editor, backlinks, the local graph and suggested links.

| Day | Brain |
| --- | --- |
| ![Day: tasks, week calendar, automations and history](docs/screenshots/day-slate.png) | ![Brain: PARA folders, notes, editor and backlinks](docs/screenshots/brain-slate.png) |

### Graph and Library

The Graph draws the vault as a 3D graph with groups, filters and clusters. The Library holds saved transcripts with a reader, and searches the offline Wikipedia library.

| Graph | Library |
| --- | --- |
| ![Graph: 3D brain graph with groups and clusters](docs/screenshots/graph-slate.png) | ![Library: transcripts, reader and offline Wikipedia](docs/screenshots/library-slate.png) |

### YTT and Assistant

YTT grabs YouTube transcripts, follows channels, and keeps an inbox of new transcripts with a timestamped reader. The Assistant answers questions from your notes, keeps chats, and suggests ideas.

| YTT | Assistant |
| --- | --- |
| ![YTT: YouTube transcripts, channels and reader](docs/screenshots/ytt-slate.png) | ![Assistant: questions from your notes, chats and ideas](docs/screenshots/assistant-slate.png) |

### Systems and Settings

Systems lists the linked Macs, shows a 6-digit code for linking another Mac, and installs Nuzeva on another Mac over SSH. Settings shows where the data, vault and Wikipedia library live, what was adopted, the local models, sources, appearance and acknowledgements. Settings, Data & Backup, exports and imports a .nuzevabundle so settings, desk records and notes can move to another Mac. The Systems tab is described here without a screenshot.

| Settings |
| --- |
| ![Settings: data location, adoption, models, sources, appearance and acknowledgements](docs/screenshots/settings-slate.png) |

### Build 25: Wikipedia reader, News Brief and Brain Connections

Build 25 adds a full reader for the offline Wikipedia library, with find in article, Back, working links between articles, and Save article to Brain. The morning brief can be saved to the vault and learns from your feedback. The Brain gains a Connections panel driven by rules you can edit in Settings, under Second Brain connections. These pictures use made-up demo data and were taken with build 25.

| Wikipedia article, Dark | Wikipedia article, Light |
| --- | --- |
| ![Library: offline Wikipedia article reader, Dark](docs/screenshots/wiki-article-dark.png) | ![Library: offline Wikipedia article reader, Light](docs/screenshots/wiki-article-light.png) |

| Morning brief, Dark | Morning brief, Light |
| --- | --- |
| ![News: morning brief with Save to Brain and preference learning, Dark](docs/screenshots/brief-dark.png) | ![News: morning brief with Save to Brain and preference learning, Light](docs/screenshots/brief-light.png) |

| Brain Connections, Dark | Brain Connections, Light |
| --- | --- |
| ![Brain: Connections panel with checked findings, Dark](docs/screenshots/brain-connections-dark.png) | ![Brain: Connections panel with checked findings, Light](docs/screenshots/brain-connections-light.png) |

| Graph with rule connections, Dark | Graph with rule connections, Light |
| --- | --- |
| ![Graph: 3D brain graph with rule connections, Dark](docs/screenshots/graph-connections-dark.png) | ![Graph: 3D brain graph with rule connections, Light](docs/screenshots/graph-connections-light.png) |

| Connection rules in Settings, Dark | Connection rules in Settings, Light |
| --- | --- |
| ![Settings: Second Brain connection rules, Dark](docs/screenshots/settings-rules-dark.png) | ![Settings: Second Brain connection rules, Light](docs/screenshots/settings-rules-light.png) |

### Build 26: Graph colors and insights

Build 26 makes the Graph easier to read. Nodes and lines use brighter colors in Dark, Light, HUDdy and HUDdy Slate, and lines are colored by kind: direct links, transcript links, suggested links and rule connections. Nodes grow with how many links they have, and the busiest notes get a halo. Color by can switch between Group, Cluster, Connections and Recency. The Insights list shows top hubs, bridge notes and isolated notes, and a cluster can be focused on its own. Selecting a note with no direct links now says "No direct links" and offers notes it could connect to. These pictures use made-up demo data and were taken with build 26.

| Graph, Dark | Graph, Light |
| --- | --- |
| ![Graph: 3D brain graph with brighter colors, Dark](docs/screenshots/graph-insights-dark.png) | ![Graph: 3D brain graph with brighter colors, Light](docs/screenshots/graph-insights-light.png) |

| Note with no direct links, Dark |
| --- |
| ![Graph: a note with no direct links, showing No direct links and notes it could connect to, Dark](docs/screenshots/graph-zero-link-dark.png) |


## Moving to another Mac

Settings, Data & Backup, Export writes one .nuzevabundle file with the settings, desk records and notes you tick. Import on another Mac shows what would change before anything does, then merges or replaces. A backup is taken first, so one click undoes the import.

The file is a plain ZIP and is not encrypted. It never holds machine paths, Mac names, link identity, pairing, passcodes or Keychain keys. If a note or item you export contains a Mac name, your account name, a private file path or a key, the export stops, no file is written, and Nuzeva lists what to change. It never rewrites a note. Secret notes are left out unless you unlock and tick them. A Mac linked as a Client cannot import; import on its Primary.

These pictures use made-up demo data and were taken with 1.1.0.

| Data & Backup, Dark | Export, Light |
| --- | --- |
| ![Settings, Data & Backup, Dark](docs/screenshots/v110-data-backup-dark.png) | ![Export Nuzeva Data, Light](docs/screenshots/v110-export-sheet-light.png) |

| Import preview, Dark | Import preview, Light |
| --- | --- |
| ![Import preview, Dark](docs/screenshots/v110-import-preview-dark.png) | ![Import preview, Light](docs/screenshots/v110-import-preview-light.png) |

## First run

The setup screen offers three ways to begin:

| Choice | What happens | Role |
| --- | --- | --- |
| Start fresh | Creates an empty vault with a few starter notes, and the starter feeds and topics. | This Mac becomes the Primary |
| Adopt my data | Uses your SecondBrain vault, transcripts and Wikipedia file where they are, and copies in your NuzeHub desk data. | This Mac becomes the Primary |
| Join a Primary | Links to a Mac that already runs Nuzeva, with its 6-digit code. This Mac keeps its own full copy. | This Mac becomes a client |

When you start fresh or adopt, you choose where the data folder lives: the internal disk, an external drive or another folder. It can be moved later from Settings with a verified copy.

Adoption starts with a read-only check (`nuzeva adopt --check` on the command line) that reports counts and writes nothing. The vault, transcripts and Wikipedia library stay where they are. Service keys saved by NuzeHub move to the login Keychain only if you ask.

## Roles: Primary and clients

- One Mac is the **Primary**. It holds the authoritative copy, fetches feeds, hazards and markets, and runs automations and YTT schedules while it is running.
- Every other linked Mac is a **client**. A client keeps a full copy of the notes, works while the Primary is away, and syncs when the Primary is reachable again. When both sides changed the same note, both copies are kept.
- Macs link with a 6-digit code. The code works once, and a wrong try replaces it. `nuzeva pair` shows the current code, the port, the Mac's names and its certificate fingerprint. `nuzeva pair --new` makes a new code.
- The default port is 48021, and the Bonjour service is `_nuzeva._tcp`.
- Any linked Mac can become the Primary. On the Systems tab, the Primary can hand over to a chosen Mac, or a client can use "Make this Mac the Primary". Every file is checked before the switch.

## Headless Primary and the command line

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

## Where data lives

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

## Architecture

Nuzeva is a native Swift package with SwiftUI and Metal views. Each module is its own Swift target, and lower modules do not depend on the window. MLX runs only in the separate `NuzevaMLXWorker` process, so a bad model cannot crash the app. The YouTube helper yt-dlp is a separate bundled executable that Nuzeva runs as a helper process.

### Modules

Each module is its own Swift target. Lower modules do not depend on the window.

| Module | Job | Depends on |
| --- | --- | --- |
| NuzevaCore | Paths, codecs, safe files, record types | none |
| NuzevaStore | Data folder, vault scan, note versions, desk records, snapshots, moving, drive loss | NuzevaCore |
| NuzevaBrain | Notes, Markdown, links, index, word and vector search | NuzevaCore, NuzevaStore |
| NuzevaAdopt | Opening existing SecondBrain and NuzeHub data, NuzeHub import | NuzevaCore, NuzevaStore, NuzevaBrain |
| NuzevaLink | Identity, 6-digit pairing, TLS 1.3 channel, Primary service, client sync, moving the Primary | NuzevaCore, NuzevaStore |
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

## Requirements

- An Apple Silicon Mac (arm64).
- macOS 15 or later.
- To build from source: Xcode with the Swift 6.2 toolchain or later (`Package.swift` uses swift-tools-version 6.2), and Git. Swift Package Manager downloads the dependencies on the first build.
- Optional: nothing else. The YouTube transcript helper, yt-dlp, is bundled. Local models are optional and are not bundled.

## Install from the DMG

1. Open `Nuzeva.dmg` and drag `Nuzeva.app` to `Applications`. For an install without administrator rights, use your own `~/Applications` folder instead.
2. Open Nuzeva and complete the first-run setup.

The app and the DMG are signed ad hoc, not notarized. If you download the DMG in a browser, macOS marks it as downloaded and asks you to approve it in System Settings > Privacy & Security. A copy made over SSH, or with `nuzeva push`, is not marked.

The command-line tool is the same program as the app:

    ~/Applications/Nuzeva.app/Contents/Helpers/nuzeva help

## Build from source

    git clone https://github.com/davidprush/nuzeva.git nuzeva
    cd nuzeva
    scripts/build_dmg.sh          # builds dist/Nuzeva.app and dist/Nuzeva-VERSION.dmg, writes its .sha256, and keeps debug symbols outside the app

    swift build -c release -j 2
    NUZEVA_WORKER=.build/release/NuzevaMLXWorker swift test -c release -j 2

`scripts/build_dmg.sh` builds `NuzevaApp` and `NuzevaMLXWorker` in release mode with `-j 2`. It checks the SHA-256 of the bundled yt-dlp against the published checksum, copies yt-dlp and its license notices and corresponding source into the app, adds the MLX Metal library, the world data and the icon, writes `Info.plist`, signs everything ad hoc and creates the DMG. The build number is the number of commits. Use `-j 2` on machines with limited memory.

The DMG is large (about 267 MB for build 25) because it carries the yt-dlp executable and the source archives of its components.

## Testing

```sh
swift build -c release -j 2
NUZEVA_WORKER=.build/release/NuzevaMLXWorker swift test -c release -j 2
```

`Tests/NuzevaTests/` holds the unit and engine tests across the store, data, link, YTT, Wikipedia, brief, connections and engine suites. They use temporary folders and made-up data.

Two install checks use made-up data as well:

- `scripts/check_install.sh` installs from the DMG into a scratch folder and checks the headless Primary, a joining client, relaunch and an absent Primary.
- `scripts/check_ssh.sh` checks `nuzeva push` against a throwaway SSH server on 127.0.0.1 with its own keys, and changes no SSH settings.

`scripts/make_fixture.py` writes a made-up SecondBrain vault, NuzeHub folder and Wikipedia file, and `scripts/capture.sh` opens the app on each tab and saves a picture of its window.

## Troubleshooting

- **macOS blocks the first launch of a downloaded DMG.** The app is signed ad hoc and not notarized. Approve it in System Settings > Privacy & Security, or copy the app over SSH, which does not mark it as downloaded.
- **Another Mac does not appear, or a join stays silent.** Allow local network access for Nuzeva when macOS asks; if macOS kept the request silent, press Allow in System Settings > Privacy & Security > Local Network. Check that both Macs can reach each other on the link port, and use a new code with `nuzeva pair --new` if the code was used or mistyped.
- **The window says another Nuzeva owns the data.** Only one Nuzeva may own a Mac's data at a time. Stop the headless Primary with `nuzeva stop` before opening the windowed app, or quit the app before starting the service.
- **The vault shows as read-only.** The data folder is on an external drive that is not connected. Nuzeva shows the last copy read-only and never treats the vault as empty; reconnect the drive.
- **The Assistant or brief has no model.** Models are not bundled. Open Settings > Models and download one, or choose an installed model.
- **A YouTube grab fails.** The bundled yt-dlp does the download. The failure note in the YTT tab gives the reason; some videos have no captions or are unavailable.

## Repository layout

    .
    ├── README.md                 This file
    ├── CHANGELOG.md              Release history
    ├── LICENSE                   MIT license for Nuzeva's own code
    ├── NOTICE.md                 Third-party software, assets, licenses and attributions
    ├── LICENSES/                 License texts of the Swift packages and of MLX and its bundled components
    │   ├── swift/
    │   └── mlx/
    ├── Package.swift             Swift package: modules, products and dependencies
    ├── Package.resolved          Pinned dependency versions
    ├── docs/
    │   └── screenshots/          Screenshots used in this README
    ├── Resources/
    │   ├── icon-1024.png         App icon master
    │   └── World/                Earth images, country shapes and names, and CREDITS.md
    ├── Sources/
    │   ├── NuzevaCore/           Paths, codecs, safe files, record types
    │   ├── NuzevaStore/          Data folder, vault, versions, snapshots, drive safety
    │   ├── NuzevaBrain/          Notes, Markdown, links, index, search
    │   ├── NuzevaAdopt/          Adopting SecondBrain and NuzeHub data
    │   ├── NuzevaLink/           Identity, pairing, TLS, Primary service, client sync
    │   ├── NuzevaFeeds/          RSS and Atom feeds, story ranking
    │   ├── NuzevaHazards/        Earthquakes, volcanoes and storms
    │   ├── NuzevaMarkets/        Quotes and charts
    │   ├── NuzevaWorld/          Metal globe and map geometry
    │   ├── NuzevaGraph/          Metal brain graph
    │   ├── NuzevaLibrary/        Transcripts and the offline Wikipedia library
    │   ├── NuzevaBrief/          Brief notes, feedback and preference learning
    │   ├── NuzevaConnect/        Connection rules, groups and checked findings
    │   ├── NuzevaYTT/            YouTube transcript grabs, channels, schedules, search, Takeout
    │   ├── NuzevaMLX/            Client side of the model worker
    │   ├── NuzevaMLXWorker/      Separate process that runs MLX models
    │   ├── NuzevaUI/             Engine, command line, window, tabs, themes
    │   └── NuzevaApp/            App entry point
    ├── Tests/NuzevaTests/        Unit and engine tests
    ├── Vendor/
    │   ├── yt-dlp                Official yt-dlp_macos 2026.12.12 executable
    │   ├── yt-dlp-SHA2-256SUMS   The release's published checksums
    │   ├── README.md             What is bundled and why, with licenses
    │   └── licenses/             yt-dlp license notices and corresponding source archives
    └── scripts/                  Build, checks and fixtures

`LICENSE` is the MIT license for Nuzeva's own code. See [License](#license).

## Scripts

| Script | Purpose |
| --- | --- |
| `scripts/build_dmg.sh` | Builds `dist/Nuzeva.app` and `dist/Nuzeva-VERSION.dmg`, and archives debug symbols outside the app |
| `scripts/check_install.sh` | Installs from the DMG into a scratch folder and checks the headless Primary, a joining client, relaunch and an absent Primary, with made-up data |
| `scripts/check_ssh.sh` | Checks `nuzeva push` against a throwaway SSH server on 127.0.0.1 with its own keys. Changes no SSH settings |
| `scripts/capture.sh` | Opens the app on each tab and saves a picture of its real window |
| `scripts/window.swift` | Helper for `capture.sh`: prints the id of a process's largest window |
| `scripts/make_fixture.py` | Writes a made-up SecondBrain vault, NuzeHub folder and Wikipedia file for tests and screenshots |

## Privacy and security notes

- Notes are plain Markdown files. Secret notes stay hidden until unlocked, and they are never indexed or sent to a model.
- The search index lives on this Mac only and can be rebuilt at any time.
- Linked Macs talk over TLS 1.3 with pinned certificates, after pairing with a 6-digit code.
- This Mac's certificate and key are kept in a private file (mode 600), so macOS never asks for a Keychain password for them.
- The base map is bundled, so no map service sees where you look. News, hazard and market data come from the public sources listed in the app.
- Models run locally in a separate worker process. Models are downloaded only when you ask.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## License

Nuzeva's own code is under the MIT License. The full text is in [LICENSE](LICENSE). The third-party components keep their own licenses, listed in [NOTICE.md](NOTICE.md).

The bundled yt-dlp executable is a separate program under GPLv3+. Nuzeva runs it as a helper process and does not link against it, so it is distributed alongside Nuzeva as an aggregate and does not change the license of Nuzeva's own code.

## Third-party software and assets

[NOTICE.md](NOTICE.md) lists every bundled or linked dependency and asset with its license:

- Swift packages resolved by Swift Package Manager (MLX Swift, MLX Swift LM, Swift Hugging Face, Swift Transformers and their dependencies). Their license texts are in `LICENSES/`.
- The bundled yt-dlp executable (GPLv3+). Its notices and full corresponding source are in `Vendor/licenses/` and ship inside the app at `Nuzeva.app/Contents/Resources/LICENSES/yt-dlp/`. Settings > Acknowledgements > "Licenses and source" shows them in the app.
- Base map images and country shapes, credited in [`Resources/World/CREDITS.md`](Resources/World/CREDITS.md).

## Credits and background

- Nuzeva continues **NuzeHub**, the web app whose tabs and features it carries forward, and **SecondBrain**, the Markdown vault with PARA folders that Nuzeva reads and edits directly.
- The notes follow SecondBrain's front matter (id, tags and privacy tiers). Vault folders that Obsidian uses, such as `.obsidian`, are left alone.
- The window follows macOS light or dark, with HUDdy and HUDdy Slate as choices.
- Created by David P. Rush.
