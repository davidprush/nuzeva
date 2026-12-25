# Changelog

All notable changes to Nuzeva are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

Nuzeva is at version 1.0.0. The build number is the number of commits in the build, so each build can be told apart.

## [1.0.0 build 23] - 2026-12-25

Prerelease. This is the build currently in the desk soak.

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

[1.0.0 build 22]: https://github.com/davidprush/nuzeva/releases/tag/v1.0.0-build.22
[1.0.0 build 19]: https://github.com/davidprush/nuzeva/releases/tag/v1.0.0-build.19
