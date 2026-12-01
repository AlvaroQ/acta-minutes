#!/usr/bin/env bash
# Builds the menu bar app into vendor/ActaBar.app and signs it with the local certificate
# (scripts/create-signing-cert.sh). The app runs this repository's bin/acta.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
identity="${ACTA_SIGN_IDENTITY:-acta local}"
package="$root/tools/ActaBar"
app="$root/vendor/ActaBar.app"

command -v swift >/dev/null || { echo "swift no encontrado: instala las Xcode Command Line Tools" >&2; exit 1; }
if [ "$identity" != "-" ] && ! security find-identity -v -p codesigning | grep -q "\"$identity\""; then
  echo "No está el certificado «${identity}». Créalo con: scripts/create-signing-cert.sh" >&2
  echo "(o firma ad hoc con ACTA_SIGN_IDENTITY=-, y tendrás que volver a dar los permisos tras cada compilación)" >&2
  exit 1
fi

swift build --package-path "$package" -c release
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build --package-path "$package" -c release --show-bin-path)/ActaBar" "$app/Contents/MacOS/ActaBar"

repo_xml="$(printf '%s' "$root" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.acta.menubar</string>
  <key>CFBundleName</key><string>acta</string>
  <key>CFBundleDisplayName</key><string>acta</string>
  <key>CFBundleExecutable</key><string>ActaBar</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.2</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>acta graba tu micrófono (pista «yo») para transcribir la reunión en este Mac.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>acta graba el audio de Teams (pista «otros») para transcribir la reunión en este Mac.</string>
  <key>ActaRepo</key><string>$repo_xml</string>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist" >/dev/null

codesign --force --sign "$identity" --identifier local.acta.menubar "$app"
codesign --verify --strict "$app"
echo "App lista: $app"
echo "Ábrela con: open \"$app\""
