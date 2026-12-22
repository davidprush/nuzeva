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

`scripts/build_dmg.sh` copies `Vendor/licenses/` into `Nuzeva.app/Contents/Resources/Licenses/yt-dlp/`.
The Settings tab shows an Acknowledgements panel that names yt-dlp 2026.12.12, its license and this folder,
and can open the folder in Finder.

| File | Source | SHA-256 |
| --- | --- | --- |
| `licenses/GPL-3.0.txt` | https://www.gnu.org/licenses/gpl-3.0.txt | 3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986 |
| `licenses/yt-dlp-LICENSE-Unlicense.txt` | https://raw.githubusercontent.com/yt-dlp/yt-dlp/2026.12.12/LICENSE | 7e12e5df4bae12cb21581ba157ced20e1986a0508dd10d0e8a4ab9a4cf94e85c |
| `licenses/yt-dlp-THIRD_PARTY_LICENSES.txt` | https://raw.githubusercontent.com/yt-dlp/yt-dlp/2026.12.12/THIRD_PARTY_LICENSES.txt | 510233b06ab5222b087d3384ac82ee3f369fde9991fb71e08175d88b72383584 |
| `licenses/source/yt-dlp-2026.12.12.tar.gz` | https://github.com/yt-dlp/yt-dlp/releases/download/2026.12.12/yt-dlp.tar.gz (matches the release `SHA2-256SUMS`) | 8376e3b29d340851a8e17fe1d061dc78c9e9ff137f0e3bc21581105039acec25 |
| `licenses/source/Python-3.15.2.tar.xz` | https://www.python.org/ftp/python/3.15.2/Python-3.15.2.tar.xz | 8b5536d280142ecf6cdfe15d12a21ba1c65e300bbf7b28a8d0cdb849575797de |
| `licenses/source/pyinstaller-6.22.3.tar.gz` | https://pypi.org/project/pyinstaller/6.22.3/#files (matches the hash pinned in yt-dlp's `bundle/requirements/pyinstaller.txt`) | 05eb2f5615503e72939a7224d68b4aff572c6b0438ee4a17d0a4b481f399362d |
| `licenses/source/mutagen-1.48.1.tar.gz` | https://pypi.org/project/mutagen/1.48.1/#files (matches the PyPI published SHA-256) | 8f95637ab9f6f305cec6bd1294e197debe207998e3e068596563c74f86b0a173 |

Corresponding source: the source archives above ship inside the app, on the same disk image as the executable.
They are the yt-dlp 2026.12.12 source release (which includes the `bundle/pyinstaller.py` build script and the
pinned requirement lists), the CPython 3.15.2 source (the bundled executable reports Python 3.15.2), the
PyInstaller 6.22.3 source (pinned by yt-dlp's macOS build requirements; it includes the bootloader source), and
the mutagen 1.48.1 source (GPLv2+, bundled). `licenses/SOURCE-OFFER.txt` lists these and the other bundled
third-party components, with upstream source locations, and offers the complete corresponding source.
