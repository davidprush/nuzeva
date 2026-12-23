# Changelog

All notable changes to Nuzeva are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

Nuzeva is at version 1.0.0. The build number is the number of commits in the build, so each build can be told apart.

## [1.0.0 build 19] - 2026-12-22

Prerelease. This is the build currently in the desk soak.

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

[1.0.0 build 19]: https://github.com/davidprush/nuzeva/releases/tag/v1.0.0-build.19
