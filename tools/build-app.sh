#!/bin/zsh
# Builds "build/Auto Rils.app" with its helpers inside, so another Mac needs no developer tools.
# Usage: tools/build-app.sh [version]
set -euo pipefail
ROOT="${0:A:h:h}"; cd "$ROOT"; VERSION="${1:-$(sed -n 's/^## \[\([0-9.]*\)\].*/\1/p' CHANGELOG.md | head -1)}"
[[ -x vendor/whisper-cli && -x vendor/whisper-vad-speech-segments ]] || tools/build-whisper.sh
[[ -d vendor/models ]] || tools/build-models.sh
[[ -x vendor/filmcraft-cli ]] || cp ~/.local/bin/filmcraft-cli vendor/filmcraft-cli
swift build -c release -j 4 --product AutoRilsApp
APP="build/Auto Rils.app"; rm -rf "$APP"; mkdir -p "$APP/Contents/"{MacOS,Resources/bin}
cp .build/release/AutoRilsApp "$APP/Contents/MacOS/Auto Rils"; strip -Sx "$APP/Contents/MacOS/Auto Rils"
lipo vendor/filmcraft-cli -thin arm64 -output "$APP/Contents/Resources/bin/filmcraft-cli"
cp vendor/whisper-cli vendor/whisper-vad-speech-segments vendor/ggml-silero-v6.2.0.bin "$APP/Contents/Resources/bin/"
cp -Rc vendor/models "$APP/Contents/Resources/"
cp tools/LICENSES.txt tools/filmcraft-layout.json install.sh "$APP/Contents/Resources/"
mkdir "$APP/Contents/Resources/tutorijal"; cp TUTORIJAL.md docs/tutorijal/*.png "$APP/Contents/Resources/tutorijal/"
T="$(mktemp -d)"; swift tools/icon.swift "$T/i.iconset"; iconutil -c icns "$T/i.iconset" -o "$APP/Contents/Resources/AppIcon.icns"; rm -rf "$T"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Auto Rils</string><key>CFBundleDisplayName</key><string>Auto Rils</string>
<key>CFBundleIdentifier</key><string>rs.auto-rils.app</string><key>CFBundleExecutable</key><string>Auto Rils</string>
<key>CFBundleIconFile</key><string>AppIcon</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string><key>CFBundleVersion</key><string>$VERSION</string>
<key>CFBundleDevelopmentRegion</key><string>sr-Latn</string><key>LSMinimumSystemVersion</key><string>13.3</string>
<key>LSApplicationCategoryType</key><string>public.app-category.video</string><key>NSHighResolutionCapable</key><true/>
<key>NSDesktopFolderUsageDescription</key><string>Auto Rils čita snimke iz foldera koji izabereš.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Auto Rils čita snimke iz foldera koji izabereš.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Auto Rils čita snimke iz foldera koji izabereš.</string>
<key>NSRemovableVolumesUsageDescription</key><string>Auto Rils čita snimke iz foldera koji izabereš.</string>
</dict></plist>
P
ID="${SIGN_ID:--}"
for b in "$APP/Contents/Resources/bin/"*(.x) "$APP"; do codesign --force --options runtime --timestamp=none -s "$ID" "$b"; done
codesign --verify --deep --strict "$APP"; du -sh "$APP"; echo "$VERSION"
