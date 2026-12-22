# Nuzeva

A native Apple Silicon app for macOS 15 or later: notes, news, world events, markets, your day, an offline library and a local assistant, kept in sync between your own Macs.

- **Your data is files.** Notes stay Markdown in a folder you choose, on an internal or external drive. Everything else is JSON and SQLite beside them.
- **Adopt what you have.** Nuzeva opens an existing SecondBrain vault where it is and copies NuzeHub's data in. It never edits or removes the NuzeHub files.
- **One Primary, any number of clients.** Macs link with a 6-digit code over Thunderbolt, Ethernet or Wi-Fi. Traffic is TLS 1.3 and each Mac pins the other's certificate.
- **No web interface.** To use Nuzeva on another Mac, install it there.
- **No password.** Nothing uses sudo or asks for the Mac's password.

## Build

    scripts/build_dmg.sh          # dist/Nuzeva.app and dist/Nuzeva.dmg
    NUZEVA_WORKER=.build/release/NuzevaMLXWorker swift test -c release -j 2

The build is signed ad hoc. If you download the DMG in a browser, macOS marks it and asks you to approve it in System Settings. A copy made over SSH, or with `nuzeva push`, is not marked.

## Headless Primary

    N=~/Applications/Nuzeva.app/Contents/Helpers/nuzeva
    $N push you@mac --serve --login   # install and start on another Mac over SSH
    $N start --login                  # or start it here, now and at every login
    $N pair                           # code, port, names and fingerprint
    $N status
    $N stop

## Modules

| Module | Job |
| --- | --- |
| NuzevaCore | Paths, codecs, safe files, record types |
| NuzevaStore | Data folder, vault scan, desk records, snapshots, moving |
| NuzevaBrain | Notes, links, index, search |
| NuzevaAdopt | Opening existing SecondBrain and NuzeHub data |
| NuzevaLink | Identity, pairing, Primary service, client sync |
| NuzevaFeeds, NuzevaHazards, NuzevaMarkets | Outside data and ranking |
| NuzevaWorld, NuzevaGraph | Metal globe, map geometry, Metal brain graph |
| NuzevaLibrary | Transcripts and offline Wikipedia |
| NuzevaMLX, NuzevaMLXWorker | Client for, and the process that runs, MLX models |
| NuzevaUI, NuzevaApp | Engine, window, command line |

World map data and Earth images: see `Resources/World/CREDITS.md`.
