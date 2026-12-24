#!/bin/sh
# Is the app people use really without test hooks? Every question is asked of the test build as well.
# There the answer must be the opposite, or the question is a bad one.
#   tests/plain.sh <ciferOS.app> <the same with test hooks>
set -u
R=$1 D=$2; B=Contents/MacOS/ciferOS; S=Contents/Resources/System; bad=0
say() { if [ "$2" = "$3" ]; then echo "  ok    $1"; else echo "  FAIL  $1  ($2, expected $3)"; bad=1; fi; }
C=$(cd "$(dirname "$0")/.." && pwd)
words() { /usr/bin/grep -a -c -e 'not for the desktop' -e ', the keyboard belongs to ' -e 'CIFEROS_' -e 'web\.test' "$1/$B" | sed 's/^[1-9].*/some/'; }
calls() { xcrun dyld_info -imports "$1/$B" | /usr/bin/grep -c -E "$2" | sed 's/^[1-9].*/some/'; }

say "it does not know the tests' orders, settings and pages" "$(words "$R") $(words "$D")" "0 some"
say "it does not say where it was built" "$(/usr/bin/grep -a -c "$C" "$R/$B") $(/usr/bin/grep -a -c "$C" "$D/$B" | sed 's/^[1-9].*/some/')" "0 some"
say "it cannot take a picture of a screen" "$(calls "$R" 'SCStream|SCScreenshot|SCShareable') $(calls "$D" 'SCStream|SCScreenshot|SCShareable')" "0 some"
say "it takes no orders from a program that starts it" "$(calls "$R" 'readLine|standardInput') $(calls "$D" 'readLine|standardInput')" "0 some"
say "the private Tor network is not in it" "$(ls "$R/$S" | grep -c testnet) $(ls "$D/$S" | grep -c testnet)" "0 1"
same=yes; for f in kernel gateway.img desktop.img debian.squashfs cifer.squashfs; do cmp -s "$R/$S/$f" "$D/$S/$f" || same="$f differs"; done
say "its machines are the ones that were tested" "$same" yes
say "it knows the day its Linux, browser and Tor were fetched" "$(plutil -extract CiferFetched raw "$R/Contents/Info.plist")" "$(cat "$(dirname "$D")/../parts/day")"
say "it may run machines and nothing else" "$(codesign -d --entitlements - --xml "$R" 2>/dev/null | plutil -convert json -o - -)" '{"com.apple.security.virtualization":true}'
say "its signature holds, with the hardened runtime" "$(codesign --verify --strict "$R" 2>&1 && codesign -dv "$R" 2>&1 | grep -c 'runtime')" 1
exit $bad
