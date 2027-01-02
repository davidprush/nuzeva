# GROK_CONTEXT.md — Nuzeva

Public-safe orientation notes for AI coding agents and future maintainers. Start with [README.md](README.md).

## What this is

Nuzeva is a native macOS app for Apple Silicon that brings notes, news, world events, markets, the day, an offline library, YouTube transcripts and a local assistant together, and syncs them between the user's own Macs. It is the native successor to NuzeHub and the SecondBrain Markdown vault. Current public release: `v1.2.0` (build `37`). Repository: https://github.com/davidprush/nuzeva

## Entrypoints

| Entrypoint | Path | Notes |
| --- | --- | --- |
| App and CLI | `Sources/NuzevaApp/` | Product `NuzevaApp`; the `nuzeva` command line is the same program, installed at `Contents/Helpers/nuzeva` |
| Vault & Mirrors | `Sources/NuzevaLink/VaultMirrors.swift`, `Sources/NuzevaStore/VaultInventory.swift`, `Sources/NuzevaUI/Settings/VaultMirrorsView.swift` | Per-Mac inventory, adding mirrors, verified detach and rejoin; tests in `Tests/NuzevaTests/VaultMirrorsTests.swift` |
| Model worker | `Sources/NuzevaMLXWorker/` | Separate process; the only target that links MLX |
| DMG | `scripts/build_dmg.sh` | Builds `dist/Nuzeva.app` and `dist/Nuzeva-VERSION.dmg` |
| Checks | `scripts/check_install.sh`, `scripts/check_ssh.sh` | Scratch install and loopback SSH checks with made-up data |
| Fixtures | `scripts/make_fixture.py`, `scripts/capture.sh` | Made-up data and window captures |

CLI verbs: `serve`, `start`, `stop`, `login`, `pair`, `status`, `devices`, `adopt`, `join`, `push`, `sync`, `version`, `help`.

## Module map

`NuzevaCore` → `NuzevaStore` → `NuzevaBrain`, plus `NuzevaAdopt`, `NuzevaLink`, `NuzevaFeeds`, `NuzevaHazards`, `NuzevaMarkets`, `NuzevaWorld`, `NuzevaGraph`, `NuzevaLibrary`, `NuzevaBrief`, `NuzevaConnect`, `NuzevaYTT`, `NuzevaMLX`, `NuzevaMLXWorker`, `NuzevaUI` (13 tabs) and `NuzevaApp`. Lower modules do not depend on the window. See the module table in the README.

## Build and test

```sh
swift build -c release -j 2
NUZEVA_WORKER=.build/release/NuzevaMLXWorker swift test -c release -j 2
scripts/build_dmg.sh
```

## Invariants

- Notes stay Markdown files in the vault. Adoption never edits or removes NuzeHub files.
- One Primary holds the authoritative copy; clients keep a full copy. Conflicting edits keep both copies.
- Only one Nuzeva may own a Mac's data at a time: the windowed app or the headless Primary.
- Links use TLS 1.3 with pinned certificates after 6-digit pairing.
- Settings pairing codes stay masked until Reveal is pressed and confirmed, and hide automatically.
- Detach requires every remaining Mac to hold a verified complete copy. The last remaining holder cannot be detached.
- Only the Primary can detach other Macs. Code-free rejoin is available for 30 minutes after a Primary-started detach, using a server-generated token bound to the detached Mac's pinned identity. A client that leaves on its own must pair again with a fresh code.
- A missing external drive shows the last copy read-only and is never treated as an empty vault.
- Secret notes are never indexed or sent to a model.
- MLX runs only in `NuzevaMLXWorker`. Models are downloaded only when asked.
- yt-dlp is a separate GPLv3+ helper process, not linked. Its notices and source must ship with the app.
- No sudo and no administrator password.

## Theme lock

The interface design, including blurred transparency, is established. Rearranging elements for logical flow is allowed. Do not change the color palette, which sections and elements are displayed, or the interface background. Looks: System (follows macOS), Dark, Light, HUDdy and HUDdy Slate.

## Local data

- `~/Library/Application Support/Nuzeva/` holds this Mac's identity, pairing, search index, settings and logs.
- The data folder chosen at setup holds `nuzeva-store.json`, `desk/`, `versions/`, `trash/`, `snapshots/` and `Vault/` (or an adopted vault that stays where it is).
- Optional login item: `~/Library/LaunchAgents/com.nuzeva.primary.plist`.

## Non-goals

- No web interface, cloud account or hosted service.
- No bundled models.
- No Intel support.

## Documentation rules

- README follows Unified Native macOS README Standard v2. Keep 5 to 7 curated Light/Dark screenshots and remove superseded PNGs from `docs/screenshots/`.
- Never publish private paths, account names, real hostnames, addresses, pairing codes, keys or tokens.
- Keep [LICENSE](LICENSE), [NOTICE](NOTICE), [NOTICE.md](NOTICE.md), [LICENSES/](LICENSES/) and `Vendor/licenses/` intact.
