# Third-party notices for Nuzeva

This file lists the software and assets that Nuzeva bundles, links or ships with, and the license of each. The license texts are in this repository, at the paths given below.

Nuzeva's own code is under the MIT License, in [LICENSE](LICENSE). The shorter notice that ships inside the app is `NOTICE`, and the license texts copied into the app are the flat files in `LICENSES/`. The licenses below apply only to the components they name, and each of those inherited licenses stays in force.

Versions of the Swift packages are those pinned in `Package.resolved`. Each license text was copied from the package checkout at that pinned revision.

## 1. Bundled helper: yt-dlp

| Component | Version | License | Where |
| --- | --- | --- | --- |
| yt-dlp standalone macOS executable (`yt-dlp_macos`) | 2026.12.12 | **GNU GPL version 3 or later (GPLv3+)** | `Vendor/yt-dlp`, installed as `Nuzeva.app/Contents/Helpers/yt-dlp` |
| yt-dlp's own source code | 2026.12.12 | Unlicense | `Vendor/licenses/yt-dlp-LICENSE-Unlicense.txt` |

yt-dlp's own source code is released under the Unlicense. The bundled file is a PyInstaller standalone executable, and yt-dlp's README (Licensing section, tag 2026.12.12) says that "the PyInstaller-bundled executables include GPLv3+ licensed code, and as such the combined work is licensed under GPLv3+". The full license text is `Vendor/licenses/GPL-3.0.txt`.

Nuzeva runs this executable as a separate helper process. It starts it with arguments and reads its output, and does not link against it. Nuzeva and yt-dlp are separate programs distributed together, an aggregate.

**Corresponding source.** The complete corresponding source for the executable is included in this repository, in `Vendor/licenses/source/`, and ships inside the app on the same disk image, at `Nuzeva.app/Contents/Resources/Licenses/yt-dlp/source/`. `Vendor/licenses/SOURCES.txt` lists every archive with its version, SHA-256, upstream URL and how the version was found. `Vendor/licenses/SOURCE-OFFER.txt` describes this. There is no separate written offer, because the source itself is included. `Vendor/README.md` gives the executable's SHA-256 and provenance. Details are in section 5.

## 2. Swift packages linked into Nuzeva

Only `NuzevaMLXWorker`, the separate model worker process, links the MLX and Hugging Face packages. The app itself links none of them.

| Package | Version | License | License text |
| --- | --- | --- | --- |
| [mlx-swift](https://github.com/ml-explore/mlx-swift) | 0.33.1 | MIT, Copyright (c) 2023 ml-explore | `LICENSES/swift/mlx-swift-LICENSE.txt` |
| [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm) | 3.33.0 | MIT, Copyright (c) 2024 ml-explore | `LICENSES/swift/mlx-swift-lm-LICENSE.txt` |
| [swift-huggingface](https://github.com/huggingface/swift-huggingface) | 0.13.0 | Apache License 2.0 | `LICENSES/swift/swift-huggingface-LICENSE.txt` |
| [swift-transformers](https://github.com/huggingface/swift-transformers) | 1.4.0 | Apache License 2.0 | `LICENSES/swift/swift-transformers-LICENSE.txt` |

### Components built into mlx-swift and mlx-swift-lm

| Component | License | License text |
| --- | --- | --- |
| [MLX](https://github.com/ml-explore/mlx) | MIT, Copyright © 2023 Apple Inc. | `LICENSES/mlx/mlx-LICENSE.txt` |
| [mlx-c](https://github.com/ml-explore/mlx-c) | MIT, Copyright (c) 2023 ml-explore | `LICENSES/mlx/mlx-c-LICENSE.txt` |
| [metal-cpp](https://github.com/apple/metal-cpp) | Apache License 2.0 | `LICENSES/mlx/metal-cpp-LICENSE.txt` |
| [{fmt}](https://github.com/fmtlib/fmt) | MIT, Copyright (c) 2012 - present, Victor Zverovich and {fmt} contributors, with an optional exception for embedded portions | `LICENSES/mlx/fmt-LICENSE.txt` |
| [JSON for Modern C++](https://github.com/nlohmann/json) | MIT, Copyright (c) 2013-2022 Niels Lohmann | `LICENSES/mlx/nlohmann-json-LICENSE.MIT` |
| [PocketFFT](https://github.com/mreineck/pocketfft) | BSD 3-Clause, Copyright (C) 2010-2018 Max-Planck-Society | `LICENSES/mlx/mlx-swift-ACKNOWLEDGMENTS.md` |
| gguf-tools | MIT, Copyright (c) 2022 Georgi Gerganov | `LICENSES/mlx/mlx-swift-ACKNOWLEDGMENTS.md` |
| [XGrammar](https://github.com/mlc-ai/xgrammar) v0.1.30, vendored in mlx-swift-lm | Apache License 2.0, Copyright (c) 2024 by XGrammar Contributors | `LICENSES/mlx/xgrammar-LICENSE.txt`, `LICENSES/mlx/xgrammar-NOTICE.txt` |
| picojson, vendored inside XGrammar | BSD 2-Clause, Copyright 2009-2010 Cybozu Labs, Inc., Copyright 2011-2014 Kazuho Oku | `LICENSES/mlx/picojson-LICENSE-from-header.txt` |
| [DLPack](https://github.com/dmlc/dlpack) v1.0, header vendored inside XGrammar | Apache License 2.0, Copyright (c) 2017 by Contributors. The vendored folder has only the header, and that header matches dmlc/dlpack v1.0 byte for byte. The Apache 2.0 text is the LICENSE published with that tag. See `LICENSES/mlx/dlpack-ATTRIBUTION.md`. | `LICENSES/mlx/dlpack-LICENSE.txt`, `LICENSES/mlx/dlpack-copyright-from-header.txt`, `LICENSES/mlx/dlpack-ATTRIBUTION.md` |

XGrammar is linked into the built `NuzevaMLXWorker`: its symbols are present in the build 19 binary. `mlx-swift-ACKNOWLEDGMENTS.md` is mlx-swift's own acknowledgements file and holds the PocketFFT and gguf-tools notices.

### Transitive Swift packages

| Package | Version | License | License text |
| --- | --- | --- | --- |
| [swift-crypto](https://github.com/apple/swift-crypto) | 4.5.2 | Apache License 2.0 | `LICENSES/swift/swift-crypto-LICENSE.txt`, `LICENSES/swift/swift-crypto-NOTICE.txt` |
| [swift-asn1](https://github.com/apple/swift-asn1) | 1.8.1 | Apache License 2.0 | `LICENSES/swift/swift-asn1-LICENSE.txt`, `LICENSES/swift/swift-asn1-NOTICE.txt` |
| [swift-collections](https://github.com/apple/swift-collections) | 1.7.8 | Apache License 2.0 | `LICENSES/swift/swift-collections-LICENSE.txt` |
| [swift-numerics](https://github.com/apple/swift-numerics) | 1.1.1 | Apache License 2.0 | `LICENSES/swift/swift-numerics-LICENSE.txt` |
| [swift-jinja](https://github.com/huggingface/swift-jinja) | 3.4.0 | Apache License 2.0 | `LICENSES/swift/swift-jinja-LICENSE.txt` |
| [EventSource](https://github.com/mattt/EventSource) | 1.6.1 | MIT, Copyright 2025 Mattt | `LICENSES/swift/EventSource-LICENSE.md` |
| [yyjson](https://github.com/ibireme/yyjson) | 0.13.0 | MIT, Copyright (c) 2020 YaoYuan | `LICENSES/swift/yyjson-LICENSE.txt` |
| [swift-syntax](https://github.com/swiftlang/swift-syntax) | 603.0.2 | Apache License 2.0 | `LICENSES/swift/swift-syntax-LICENSE.txt` |

swift-syntax is used by mlx-swift-lm's macro plugin at build time. It is listed because it is pinned in `Package.resolved`.

Not included: swift-huggingface declares an optional swift-xet dependency behind a trait that Nuzeva does not enable, and it is not in `Package.resolved`. EventSource's own manifest names async-http-client and swift-nio, but neither is resolved for Nuzeva.

The Apache License 2.0 components are used under that license. Their NOTICE files, where the project provides one, are copied beside the license text.

## 3. Apple system frameworks and libraries

Nuzeva uses macOS system frameworks, including SwiftUI, AppKit, Foundation, Network, CryptoKit, Security, Metal, MetalKit, Charts and UserNotifications, and the system SQLite library. They are part of macOS and are not redistributed.

## 4. Bundled assets

| Asset | Source and license |
| --- | --- |
| `Resources/World/earth-day.jpg`, `Resources/World/earth-night.jpg` | 4096x2048 copies from NuzeHub. They come from the example images in the `three-globe` package (MIT) and are derived from NASA Visible Earth / Blue Marble (public domain) |
| `Resources/World/countries.json` | Country shapes from Natural Earth 1:110m (public domain), by way of the `world-atlas` package (ISC) |
| `Resources/World/countries-info.json` | Country names, capitals and words, from NuzeHub's gazetteer |
| `Resources/icon-1024.png` | The Nuzeva app icon, made for Nuzeva |

See [`Resources/World/CREDITS.md`](Resources/World/CREDITS.md). The MIT license of `three-globe` is in `LICENSES/three-globe-MIT.txt`, and the ISC license of `world-atlas` is in `LICENSES/world-atlas-ISC.txt`.

Models are not bundled. The suggested models are MLX-format models from the `mlx-community` organization on Hugging Face, downloaded only when you press Download. Each model's own license applies.

## 5. Components inside the bundled yt-dlp executable

These are part of the separate yt-dlp executable, not of Nuzeva. Their licenses are collected in `Vendor/licenses/yt-dlp-THIRD_PARTY_LICENSES.txt`, and their source is in `Vendor/licenses/source/`. The list of what is inside the macOS executable follows `Vendor/licenses/SOURCES.txt`.

| Component | Version | License |
| --- | --- | --- |
| yt-dlp | 2026.12.12 | Unlicense (the combined executable is GPLv3+) |
| CPython | 3.15.2 | PSF-2.0 |
| mpdecimal (vendored in CPython) | 4.0.1 | BSD-2-Clause |
| Expat (vendored in CPython) | 2.9.0 | MIT |
| PyInstaller, including its bootloader | 6.22.3 | GPL-2.0-or-later with the PyInstaller bootloader exception |
| mutagen | 1.48.1 | GPL-2.0-or-later |
| curl_cffi | 0.17.0 | MIT |
| curl-impersonate | 2.3.1 | MIT |
| curl | 8.23.0 | curl license |
| BoringSSL | 156c7b75ae9b | Apache-2.0 |
| nghttp2 | 1.63.0 | MIT |
| ngtcp2 | 1.20.0 | MIT |
| nghttp3 | 1.15.0 | MIT |
| c-ares | 1.34.9 | MIT |
| zlib (in the curl_cffi wrapper) | 1.3.1 | zlib |
| brotli | 1.2.1 | MIT |
| OpenSSL | 3.5.9 | Apache-2.0 |
| zstd | 1.5.7 | BSD-3-Clause, or GPL-2.0 at your option (dual licensed upstream) |
| SQLite | 3.53.4 | Public domain |
| XZ Utils / liblzma | 5.2.3 | 0BSD |
| PyCryptodomex | 3.24.2 | Public domain and BSD-2-Clause |
| cffi | 2.1.1 | MIT-0 |
| pycparser | 3.12 | BSD-3-Clause |
| requests | 2.34.2 | Apache-2.0 |
| urllib3 | 2.8.0 | MIT |
| certifi | 2026.11.20 | MPL-2.0 |
| charset_normalizer | 3.5.3 | MIT |
| idna | 3.21 | BSD-3-Clause |
| websockets | 17.4 | BSD-3-Clause |
| typing_extensions | 4.16.0 | PSF-2.0 |
| yt-dlp-ejs | 0.9.0 | Unlicense, with bundled parts under MIT and ISC |

PyInstaller's license is in its source archive, `Vendor/licenses/source/pyinstaller-6.22.3.tar.gz` (`COPYING.txt`). yt-dlp-ejs's license is in `Vendor/licenses/source/yt_dlp_ejs-0.9.0.tar.gz`.

`SOURCES.txt` records that the macOS executable does not contain GNU Readline, ncurses, libintl, libidn2, libunistring, libuuid, libgcc or libstdc++, although yt-dlp's third-party license file lists some of them for PyInstaller builds in general. It links Apple's system libraries for bzip2, libffi, libedit, zlib and libc++ instead.
