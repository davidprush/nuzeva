# Bundled yt-dlp

`yt-dlp` is the official standalone macOS build `yt-dlp_macos` from the yt-dlp GitHub release 2026.12.12
(https://github.com/yt-dlp/yt-dlp/releases/tag/2026.12.12). It is a universal binary (x86_64 and arm64).

SHA-256: 1f5896e8d8f6a29c97ce1b9831923284cbe852d086a52b9d7286065e5bbed619

This matches the `yt-dlp_macos` line of the release's published `SHA2-256SUMS` (copied here as `yt-dlp-SHA2-256SUMS`).
`scripts/build_dmg.sh` checks the hash, copies it to `Nuzeva.app/Contents/Helpers/yt-dlp` and signs it with the app.
Nuzeva looks for yt-dlp in this order: `NUZEVA_YTDLP`, the bundled copy, then Homebrew and user install locations.

yt-dlp is released under the Unlicense. See https://github.com/yt-dlp/yt-dlp.
