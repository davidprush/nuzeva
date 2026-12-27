#!/bin/zsh
# Builds dist/Nuzeva.app and dist/Nuzeva-VERSION.dmg, and keeps the debug symbols of the build outside the app, in
# ${NUZEVA_DSYM_DIR:-~/nuzeva-dsyms}/VERSION-BUILD, so a crash report can be read later. No sudo, no password, no network once
# packages are resolved. An existing DMG of the same version is not replaced unless NUZEVA_REPLACE_DMG=1.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
DIST="$ROOT/dist"; APP="$DIST/Nuzeva.app"; STAGE="$DIST/stage"
VERSION="$(sed -nE 's/.*static let version = "([^"]+)".*/\1/p' Sources/NuzevaCore/Core.swift | head -1)"; BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
[ -n "$VERSION" ] || { echo "no version found" >&2; exit 1; }
DMG="$DIST/Nuzeva-$VERSION.dmg"; JOBS="${NUZEVA_JOBS:-4}"
[ ! -e "$DMG" ] || [ "${NUZEVA_REPLACE_DMG:-}" = 1 ] || { echo "$DMG exists. Raise the version, or set NUZEVA_REPLACE_DMG=1." >&2; exit 1; }

swift build -c release -j "$JOBS" --product NuzevaApp
swift build -c release -j "$JOBS" --product NuzevaMLXWorker
BIN="$(swift build -c release --show-bin-path)"
rm -rf "$APP" "$STAGE" "$DMG" "$DMG.sha256"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN/NuzevaApp" "$APP/Contents/MacOS/Nuzeva"
cp "$BIN/NuzevaMLXWorker" "$APP/Contents/MacOS/NuzevaMLXWorker"
strip -Sx "$APP/Contents/MacOS/Nuzeva" "$APP/Contents/MacOS/NuzevaMLXWorker"

# Debug symbols. The UUID in the symbols, the unstripped program and the stripped one in the app must be the same.
uuid() { dwarfdump --uuid "$1" | awk '{print $2}' | sort | tr '\n' ' '; }
WANTED="$(uuid "$APP/Contents/MacOS/Nuzeva")"; [ -n "$WANTED" ] || { echo "The app has no UUID" >&2; exit 1; }
KEEP="${NUZEVA_DSYM_DIR:-$HOME/nuzeva-dsyms}/$VERSION-$BUILD"; NEW="$KEEP.making"
case "$KEEP" in "$APP"/*) echo "The symbols must stay outside the app" >&2; exit 1;; esac
rm -rf "$NEW"; mkdir -p "$NEW"
if [ -d "$BIN/NuzevaApp.dSYM" ] && [ "$(uuid "$BIN/NuzevaApp.dSYM")" = "$WANTED" ]; then ditto "$BIN/NuzevaApp.dSYM" "$NEW/NuzevaApp.dSYM"
else dsymutil "$BIN/NuzevaApp" -o "$NEW/NuzevaApp.dSYM"; fi
cp -p "$BIN/NuzevaApp" "$NEW/NuzevaApp"
for f in "$NEW/NuzevaApp.dSYM" "$NEW/NuzevaApp"; do [ "$(uuid "$f")" = "$WANTED" ] || { echo "$(basename "$f") does not match the app: $(uuid "$f")against $WANTED" >&2; exit 1; }; done
dwarfdump --debug-line "$NEW/NuzevaApp.dSYM" | grep "NodeLink.swift" >/dev/null || { echo "The symbols have no source lines" >&2; exit 1; }
# Symbols of an earlier, different build with the same number are kept under their own UUID.
if [ -e "$KEEP" ]; then OLD="$(uuid "$KEEP/NuzevaApp.dSYM" 2>/dev/null | tr -d ' ')"; if [ "$OLD" = "${WANTED% }" ]; then rm -rf "$KEEP"; else mv "$KEEP" "$KEEP-${OLD:-unknown}-$(date +%H%M%S)"; fi; fi
mv "$NEW" "$KEEP"; echo "Symbols: $KEEP ($WANTED)"
ln -s ../MacOS/Nuzeva "$APP/Contents/Helpers/nuzeva"
# The bundled yt-dlp (official yt-dlp_macos). The hash must match the release's published SHA2-256SUMS.
YTDLP="$ROOT/Vendor/yt-dlp"
[ -x "$YTDLP" ] || { echo "Vendor/yt-dlp is missing" >&2; exit 1; }
WANT="$(awk '$2 == "yt-dlp_macos" {print $1}' "$ROOT/Vendor/yt-dlp-SHA2-256SUMS")"; GOT="$(shasum -a 256 "$YTDLP" | awk '{print $1}')"
[ -n "$WANT" ] && [ "$WANT" = "$GOT" ] || { echo "Vendor/yt-dlp does not match the published checksum" >&2; exit 1; }
cp "$YTDLP" "$APP/Contents/Helpers/yt-dlp"; chmod 755 "$APP/Contents/Helpers/yt-dlp"
# License notices and corresponding source for the bundled yt-dlp executable (GPLv3+). See Vendor/README.md.
LIC="$ROOT/Vendor/licenses"; DST="$APP/Contents/Resources/LICENSES/yt-dlp"
for f in GPL-3.0.txt yt-dlp-LICENSE-Unlicense.txt yt-dlp-THIRD_PARTY_LICENSES.txt SOURCE-OFFER.txt SOURCES.txt $(cd "$LIC" && ls source/* | tr '\n' ' '); do
  [ -s "$LIC/$f" ] || { echo "Vendor/licenses/$f is missing" >&2; exit 1; }
done
rm -rf "$APP/Contents/Resources/Licenses"; mkdir -p "$DST/source"; cp "$LIC/GPL-3.0.txt" "$LIC/yt-dlp-LICENSE-Unlicense.txt" "$LIC/yt-dlp-THIRD_PARTY_LICENSES.txt" "$LIC/SOURCE-OFFER.txt" "$LIC/SOURCES.txt" "$DST/"; cp "$LIC/source/"* "$DST/source/"
# Every source archive named in SOURCES.txt must be in the app.
for f in "$LIC/source/"*; do cmp -s "$f" "$DST/source/$(basename "$f")" || { echo "License source $(basename "$f") was not copied" >&2; exit 1; }; done
# Nuzeva's own license, the notice and the license of every linked package. The folder is spelled LICENSES, as in the repo.
RES="$APP/Contents/Resources"
for f in LICENSE NOTICE; do [ -s "$ROOT/$f" ] || { echo "$f is missing" >&2; exit 1; }; cp "$ROOT/$f" "$RES/$f"; done
cp "$ROOT/LICENSES/"* "$RES/LICENSES/"
ls "$RES" | grep -qx LICENSES || { echo "The license folder is not spelled LICENSES" >&2; exit 1; }
for f in LICENSE NOTICE $(cd "$ROOT" && ls LICENSES/*); do cmp -s "$ROOT/$f" "$RES/$f" || { echo "$f in the app differs from the repo" >&2; exit 1; }; done

LIB="$BIN/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
[ -s "$LIB" ] || LIB="$(find "$BIN/" -name '*.metallib' -type f | head -1)"
[ -s "$LIB" ] || { echo "The MLX Metal library is missing" >&2; exit 1; }
cp "$LIB" "$APP/Contents/Resources/mlx.metallib"; ln -s ../Resources/mlx.metallib "$APP/Contents/MacOS/mlx.metallib"

cp -R Resources/World "$APP/Contents/Resources/World"
cp Resources/icon-1024.png "$APP/Contents/Resources/icon-1024.png"
SET="$DIST/AppIcon.iconset"; rm -rf "$SET"; mkdir -p "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/icon-1024.png --out "$SET/icon_$s""x$s.png" >/dev/null
  sips -z $((s*2)) $((s*2)) Resources/icon-1024.png --out "$SET/icon_$s""x$s@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns"; rm -rf "$SET"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>Nuzeva</string>
  <key>CFBundleExecutable</key><string>Nuzeva</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>com.nuzeva.app</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>Nuzeva</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Nuzeva finds and links your own Macs over Thunderbolt, Ethernet or Wi-Fi.</string>
  <key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>Nuzeva Bundle</string><key>CFBundleTypeRole</key><string>Viewer</string><key>LSHandlerRank</key><string>Owner</string><key>LSItemContentTypes</key><array><string>com.nuzeva.bundle</string></array></dict></array>
  <key>UTExportedTypeDeclarations</key><array><dict><key>UTTypeIdentifier</key><string>com.nuzeva.bundle</string><key>UTTypeDescription</key><string>Nuzeva Bundle</string><key>UTTypeConformsTo</key><array><string>public.zip-archive</string></array><key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>nuzevabundle</string></array></dict></dict></array>
  <key>NSBonjourServices</key><array><string>_nuzeva._tcp</string></array>
</dict></plist>
PLIST
plutil -lint "$APP/Contents/Info.plist"

codesign --force --sign - --identifier com.nuzeva.ytdlp "$APP/Contents/Helpers/yt-dlp"
codesign --force --sign - --identifier com.nuzeva.worker "$APP/Contents/MacOS/NuzevaMLXWorker"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

mkdir -p "$STAGE"; cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
hdiutil create -volname Nuzeva -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
codesign --force --sign - "$DMG"; codesign --verify "$DMG"
rm -rf "$STAGE"
(cd "$DIST" && shasum -a 256 "Nuzeva-$VERSION.dmg" | tee "Nuzeva-$VERSION.dmg.sha256"); chmod 755 "$DIST"; chmod 644 "$DMG" "$DMG.sha256"; ls -l "$DMG"; du -sh "$APP"
# No debug symbols may ship inside the app.
[ -z "$(find "$APP" -name '*.dSYM')" ] || { echo "Symbols ended up in the app" >&2; exit 1; }
