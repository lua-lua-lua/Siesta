#!/bin/zsh
# Собирает Siesta.dmg для друзей: приложение, ярлык «Программы» и инструкция
set -e
cd "${0:A:h}"
./build.sh
V=$(plutil -extract CFBundleShortVersionString raw Siesta.app/Contents/Info.plist)
T=$(mktemp -d)
mkdir "$T/Siesta"
ditto Siesta.app "$T/Siesta/Siesta.app"
ln -s /Applications "$T/Siesta/Программы"
cp "Как установить.txt" "$T/Siesta/"
rm -f "Siesta-$V.dmg"
hdiutil create -volname "Siesta" -srcfolder "$T/Siesta" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "Siesta-$V.dmg" >/dev/null
rm -rf "$T" Siesta.app
echo "Готово: Siesta-$V.dmg"
