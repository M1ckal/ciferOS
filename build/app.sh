#!/bin/sh
# Compiles ciferOS.app. "dev" adds the test hooks and never leaves this machine.
#   build/app.sh <folder with the machines, the fonts and the day they were fetched> <output folder> [dev]
set -eu
C=$(cd "$(dirname "$0")/.." && pwd); PARTS=$1; OUT=$2; KIND=${3:-release}
# No debug information: it says where the app was built, and so often by whom, and leaves notes in the Mac's temporary folder.
FLAGS="-debug-info-format none"; NAME=ciferOS; ID=network.cifer.os; WORK=$C/app/.build
[ "$KIND" = dev ] && { FLAGS="-Xswiftc -DCIFER_DEV"; ID=network.cifer.os.dev; WORK=$C/app/.build-dev; }
sh "$C/build/swift.sh" --scratch-path "$WORK" -c release --product ciferOS $FLAGS
# Made beside the old one and swapped in at the end. Written over it, macOS would end a ciferOS that is open.
NEW=$OUT/.new; A=$NEW/$NAME.app; rm -rf "$NEW"
mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources/Pictures" "$A/Contents/Resources/Fonts" "$A/Contents/Resources/System"
cp "$WORK/release/ciferOS" "$A/Contents/MacOS/ciferOS"
# Nor the names that only a debugger needs.
[ "$KIND" = dev ] || strip -x -S "$A/Contents/MacOS/ciferOS" 2>/dev/null
cp "$C"/assets/pictures/* "$A/Contents/Resources/Pictures/"; cp "$C"/assets/fonts/OFL.txt "$PARTS"/fonts/*.ttf "$A/Contents/Resources/Fonts/"
[ -f "$C/assets/ciferOS.icns" ] && cp "$C/assets/ciferOS.icns" "$A/Contents/Resources/"
[ -s "$PARTS/day" ] || { echo "missing day"; exit 1; }
for f in kernel gateway.img desktop.img debian.squashfs cifer.squashfs $( [ "$KIND" = dev ] && echo testnet.img ); do
    [ -e "$PARTS/$f" ] || { echo "missing $f"; exit 1; }
    # On the same disk a clone costs nothing.
    cp -cfL "$PARTS/$f" "$A/Contents/Resources/System/$f" 2>/dev/null || cp -fL "$PARTS/$f" "$A/Contents/Resources/System/$f"
done
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>ciferOS</string><key>CFBundleDisplayName</key><string>ciferOS</string>
<key>CFBundleIdentifier</key><string>$ID</string><key>CFBundleExecutable</key><string>ciferOS</string>
<key>CFBundleIconFile</key><string>ciferOS</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$(cat "$C/VERSION")</string><key>CFBundleVersion</key><string>1</string>
<key>CiferFetched</key><string>$(cat "$PARTS/day")</string>
<key>LSMinimumSystemVersion</key><string>26.0</string><key>LSArchitecturePriority</key><array><string>arm64</string></array>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/><key>NSSupportsAutomaticGraphicsSwitching</key><true/>
<key>NSFaceIDUsageDescription</key><string>Opens your sealed sessions.</string>
<key>NSHumanReadableCopyright</key><string>Your Mac forgets. Your Vault remembers.</string>
</dict></plist>
P
codesign -f -s "${CIFER_SIGN:--}" --options runtime --entitlements "$C/app/ciferOS.entitlements" "$A" 2>&1 | grep -v "replacing existing" || true
codesign --verify --strict "$A"
[ ! -e "$OUT/$NAME.app" ] || mv "$OUT/$NAME.app" "$NEW/old.app"
mv "$A" "$OUT/$NAME.app"; rm -rf "$NEW"
echo "$OUT/$NAME.app  $(du -shL "$OUT/$NAME.app" | cut -f1)"
if pgrep -f "$(basename "$OUT")/$NAME.app/Contents/MacOS/$NAME" >/dev/null; then echo "ciferOS is open. That one goes on as it is. Quit it and open it again for the new one."; fi
