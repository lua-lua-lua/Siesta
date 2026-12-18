#!/bin/zsh
set -e
cd "${0:A:h}"
A="Siesta.app"
mkdir -p "$A/Contents/MacOS"
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.safari-sleep</string>
<key>CFBundleName</key><string>Siesta</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleExecutable</key><string>siesta</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleShortVersionString</key><string>1.1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHumanReadableCopyright</key><string>Siesta</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Чтобы усыплять и будить неактивные вкладки Safari.</string>
</dict></plist>
P
# Универсальная сборка: Apple Silicon и Intel, macOS 13 и новее
SRC=(main.swift ui.swift apps.swift icon.swift)
swiftc -O -target arm64-apple-macos13.0 "${SRC[@]}" -o siesta-arm64
swiftc -O -target x86_64-apple-macos13.0 "${SRC[@]}" -o siesta-x86_64
lipo -create siesta-arm64 siesta-x86_64 -output siesta && rm siesta-arm64 siesta-x86_64
cp siesta "$A/Contents/MacOS/siesta"
mkdir -p "$A/Contents/Resources" Siesta.iconset
./siesta --iconset Siesta.iconset
iconutil -c icns Siesta.iconset -o "$A/Contents/Resources/AppIcon.icns"
rm -rf Siesta.iconset
mkdir -p "$A/Contents/Resources/fonts"
cp sleep.html whitelist.txt apps-whitelist.txt agents.txt "$A/Contents/Resources/"
cp fonts/*.ttf fonts/OFL.txt "$A/Contents/Resources/fonts/"
codesign --force --sign - "$A"
# ./build.sh install — поставить в «Программы» и перезапустить
if [ "$1" = install ]; then
  osascript -e 'tell application id "local.safari-sleep" to quit' 2>/dev/null || true
  for i in 1 2 3 4 5; do pgrep -f 'MacOS/siesta' >/dev/null || break; sleep 1; done
  rm -rf /Applications/Siesta.app && ditto "$A" /Applications/Siesta.app && rm -rf "$A"
  open /Applications/Siesta.app
fi
