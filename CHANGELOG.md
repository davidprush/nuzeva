# Changelog

All notable changes to Nuzeva are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

Nuzeva 1.2.0 is build 37. Nuzeva 1.1.1 is build 29. Nuzeva 1.1.0 is build 28. Earlier releases were 1.0.0 prereleases, told apart by build number.

## [1.2.0] - 2027-01-02

Build 37.

### Added

- Settings > Vault & Mirrors shows every Mac holding the vault and SecondBrain data, with note counts, data sizes and preferred addresses.
- Other Macs can be added as mirrors of the Primary with a one-time six-digit code. Clients keep a full copy and link over TLS 1.3 with pinned certificates.
- Detaching a Mac verifies that every remaining Mac holds a complete copy. The leaving Mac keeps its local data in a dated holding folder, and an interrupted detach can resume or roll back.
- A Mac detached by the Primary can rejoin without a code for 30 minutes.

### Security

- Only the Primary can detach other Macs. Code-free rejoin requires a single-use, server-generated token bound to the detached Mac. A client that leaves on its own needs a new pairing code to rejoin.
- Pairing codes in Settings stay masked until Reveal is pressed and confirmed. They hide after 30 seconds or when the window loses focus, and copied codes are cleared from the pasteboard after 60 seconds.

### Fixed

- The linking service keeps its requested port when available and chooses a free port when that port is busy.
- A wrong pairing attempt always replaces the code with a different one.

## [1.1.1] - 2026-12-26

Build 29.

### Fixed

- Shared state stays consistent between threads while the data drive comes and goes, and desk writes are refused while the drive is away.
- Desk edits made during a sync are kept and sent on the next round.
- What is saved while the data folder is being moved is kept.
- An older scan no longer undoes a newer change, and scans do not overlap.
- Callers share one connection attempt, and an attempt from before a disconnect is not reused.

### Changed

- The core, store, brain and link modules are checked with the Swift 6 language rules.
- Each build archives its debug symbols outside the app, and the DMG is named `Nuzeva-VERSION.dmg`.

## [1.1.0] - 2026-12-26

Build 28.

### Added

- Export and import: Settings, Data & Backup writes one .nuzevabundle with the settings, desk records and notes you tick, in JSON, Markdown, OPML or the backup archive.
- Import shows what would change before anything does, then merges or replaces. A backup is taken first, so one click undoes the import.
- The bundle is a plain ZIP and is not encrypted. It never holds machine paths, Mac names, link identity, pairing, passcodes or Keychain keys.
- If a note or item you export contains a Mac name, an account name, a private file path or a key, the export stops, no file is written, and Nuzeva lists every item to change. It does not rewrite a note.

## [1.0.0 build 26] - 2026-12-26

Prerelease.

### Added

- Graph: brighter colors for Dark, Light, HUDdy and HUDdy Slate, with lines colored by kind (direct links, transcript links, suggested links and rule connections).
- Graph: nodes sized by how many links they have, halos on the busiest notes, and depth shading.
- Graph: Color by Group, Cluster, Connections or Recency.
- Graph: Insights for top hubs, bridge notes and isolated notes, an All / Linked / Isolated filter, and clusters that can be focused with Show all to return.

### Fixed

- Graph: selecting a note with no direct links shows "No direct links" instead of "Nothing selected", and offers notes it could connect to.

## [1.0.0 build 25] - 2026-12-25

Prerelease.

### Added

- Offline Wikipedia reader in the Library: the full article with find in article, Back, working links between articles, Save article to Brain, Save excerpt and Ask about it. Clients show the Primary's article count, with an error and Retry when it cannot be read.
- News Brief: Save to Brain for the whole brief or one section, preference learning from aspect chips, a free-text note and thumbs up or down, a capped ranking adjustment from those preferences, and an "Always keep in mind" line.
- Second Brain Connections: a Connections panel in the Brain, connection rules in Settings (built-in rules plus your own plain-language rules), and rule connections drawn in the Graph. Analysis runs only when you click Analyze, or in a Rules only mode. Findings are kept only when their quotes match the source notes word for word, and secret notes are never included.

### Fixed

- The offline Wikipedia library finds and opens articles on every Mac, including clients.

## [1.0.0 build 24] - 2026-12-25

Prerelease. Not published separately; included in build 25.

### Changed

- YouTube transcripts are rebuilt: native caption clients first, with the bundled yt-dlp as a fallback, truthful outcomes, and one paced queue on the Primary that survives a restart, with channel tests and retries.
- Nuzeva's MIT license, its notice and the license texts of the linked packages ship inside the app.

## [1.0.0 build 23] - 2026-12-25

Prerelease.

### Added

- YouTube Authentication, optional and off by default, in Settings and in YTT Channels: sign-in cookies from a browser you pick, or a cookies file you choose. Only yt-dlp on your Mac uses them.

### Changed

- When YouTube answers with its bot check and no authentication is set, transcript downloads retry without cookies using other player clients.
- The bot check is shown as a clear prompt instead of raw yt-dlp text.

### Known issues

- Transcript downloads can still fail when YouTube blocks or limits requests, most often on large channels.

## [1.0.0 build 22] - 2026-12-24

Prerelease.

### Added

- System is the default look and follows macOS light or dark, with new Dark and Light looks. Dark, Light, HUDdy and HUDdy Slate can be chosen in Settings, Appearance.

### Changed

- A saved HUDdy or HUDdy Slate look moves to System once on update. A later choice stays.

### Fixed

- A settings file that cannot be read is left unchanged, and later changes are not saved over it.

## [1.0.0 build 19] - 2026-12-22

Prerelease.

### Added

- Native macOS app with 13 tabs: HUD, Globe, Map, News, Markets, Day, Brain, Graph, Library, YTT, Assistant, Systems and Settings, in the Slate and HUDdy looks.
- Markdown notes in a vault you choose, with PARA folders, versions, trash, snapshots and search. An existing SecondBrain vault can be adopted where it is, and NuzeHub desk data can be copied in.
- One Primary and any number of clients, linked with a one-time 6-digit code over TLS 1.3 with pinned certificates. Any linked Mac can become the Primary.
- Headless Primary with a command line (`serve`, `start`, `stop`, `pair`, `status`, `devices`, `adopt`, `join`, `push`), an optional per-user login item, and install on another Mac over SSH.
- YTT tab: one-off and playlist YouTube transcript grabs, followed channels and schedules on the headless Primary, inbox, advanced and saved searches, and Google Takeout import. The official yt-dlp executable is bundled with its license notices and corresponding source.
- Settings Acknowledgements panel with the bundled licenses and source.
- Local MLX models in a separate worker process.

### Fixed

- The Licenses and source sheet shows all of its buttons, and the sheet fits the window height.
- The full channel failure note is shown at 900x600, and the YTT Inbox rails and fields are readable at that size.
- Scroll bars stay clear of buttons.

[1.0.0 build 25]: https://github.com/davidprush/nuzeva/releases/tag/v1.0.0-build.25
[1.0.0 build 23]: https://github.com/davidprush/nuzeva/releases/tag/v1.0.0-build.23
[1.0.0 build 22]: https://github.com/davidprush/nuzeva/releases/tag/v1.0.0-build.22
[1.0.0 build 19]: https://github.com/davidprush/nuzeva/releases/tag/v1.0.0-build.19
