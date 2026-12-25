# Bundled yt-dlp

`yt-dlp` is the official standalone macOS build `yt-dlp_macos` from the yt-dlp GitHub release 2026.12.12
(https://github.com/yt-dlp/yt-dlp/releases/tag/2026.12.12). It is a universal binary (x86_64 and arm64).

SHA-256: 1f5896e8d8f6a29c97ce1b9831923284cbe852d086a52b9d7286065e5bbed619

This matches the `yt-dlp_macos` line of the release's published `SHA2-256SUMS` (copied here as `yt-dlp-SHA2-256SUMS`).
`scripts/build_dmg.sh` checks the hash, copies it to `Nuzeva.app/Contents/Helpers/yt-dlp` and signs it with the app.
Nuzeva looks for yt-dlp in this order: `NUZEVA_YTDLP`, the bundled copy, then Homebrew and user install locations.

## License

yt-dlp's own source code is released under the Unlicense. The bundled file is not the source, though: it is a
PyInstaller standalone executable. yt-dlp's README (Licensing section, tag 2026.12.12) says: "the PyInstaller-bundled
executables include GPLv3+ licensed code, and as such the combined work is licensed under GPLv3+".
So the bundled `yt-dlp` executable is conveyed under the GNU General Public License version 3 or later (GPLv3+).
See https://github.com/yt-dlp/yt-dlp/blob/2026.12.12/README.md#licensing and https://www.gnu.org/licenses/gpl-3.0.html.

Nuzeva runs this executable as a separate helper process (it starts it with arguments and reads its output).
Nuzeva does not link against it, so Nuzeva and yt-dlp are separate programs distributed together (an aggregate).
Nuzeva's own license is therefore unchanged.

## Notices and corresponding source

`scripts/build_dmg.sh` copies `Vendor/licenses/` into `Nuzeva.app/Contents/Resources/Licenses/yt-dlp/`
and checks that every file arrived. The Settings tab shows an Acknowledgements panel that names yt-dlp 2026.12.12,
its license and this folder. Its "Licenses and source" sheet lists the notice files and every source archive
that is actually in the folder.

| File | Source | SHA-256 |
| --- | --- | --- |
| `licenses/GPL-3.0.txt` | https://www.gnu.org/licenses/gpl-3.0.txt | 3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986 |
| `licenses/yt-dlp-LICENSE-Unlicense.txt` | https://raw.githubusercontent.com/yt-dlp/yt-dlp/2026.12.12/LICENSE | 7e12e5df4bae12cb21581ba157ced20e1986a0508dd10d0e8a4ab9a4cf94e85c |
| `licenses/yt-dlp-THIRD_PARTY_LICENSES.txt` | https://raw.githubusercontent.com/yt-dlp/yt-dlp/2026.12.12/THIRD_PARTY_LICENSES.txt | 510233b06ab5222b087d3384ac82ee3f369fde9991fb71e08175d88b72383584 |

Corresponding source: `licenses/source/` holds the source of yt-dlp and of every other component bundled in the
executable, and it ships inside the app on the same disk image. `licenses/SOURCES.txt` lists each archive with its
version, SHA-256, upstream URL, and how that version was found in the unpacked executable.
`licenses/SOURCE-OFFER.txt` describes this. There is no separate written offer, because the source itself is included.

The yt-dlp source is the git tag archive
(https://github.com/yt-dlp/yt-dlp/archive/refs/tags/2026.12.12.tar.gz,
SHA-256 9f25064286484d81800b326fce0487eff004a2442fef15b353beb1bcdbcb4fec).
It contains the build scripts `bundle/pyinstaller.py`, `bundle/requirements/`, `.github/workflows/build.yml`
and `devscripts/`. The release file `yt-dlp.tar.gz` used in build 17 does not contain them, so it was replaced.
