#!/bin/sh
# Fetches what has to be there before the build machine: Alpine's base system and a Linux kernel, as build/pins says.
# Prints where the two are. A kernel that is here stays, unless build/pins or you ask for a newer one.
#   build/fetch.sh <folder for downloads> [newest]
set -eu
C=$(cd "$(dirname "$0")/.." && pwd); K=$1; WANT=${2:-any}
say() { printf '\033[1;38;5;202m%s\033[0m %s\n' "◐" "$*" >&2; }
die() { echo "build: $*" >&2; exit 1; }
sum() { shasum -a 256 "$1" 2>/dev/null | cut -c1-64; }
get() { curl -fL --proto '=https' --retry 3 -# -o "$1" "$2"; }
pin() { # what its name begins with. Says what it must be, its name, and where it comes from
    read -r MUST NAME FROM <<L
$(grep "^[^#]* $1" "$C/build/pins")
L
}
older() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" = "$1" ]; }

pin alpine-minirootfs; BASE=$K/$NAME
if [ "$(sum "$BASE")" != "$MUST" ]; then
    get "$BASE.part" "$FROM/$NAME" || die "could not fetch $NAME"
    [ "$(sum "$BASE.part")" = "$MUST" ] || die "$NAME is not what it should be"
    mv "$BASE.part" "$BASE"
fi

# Did Alpine sign this file, and is it the kernel its name says?
real() { python3 "$C/image/osimage.py" signed "$1" --base "$BASE" --package "$(basename "$1" | sed 's/\.apk.*//')"; }

pin linux-virt
HAVE=$(ls "$K" | grep '^linux-virt-.*\.apk$' | sort -V | tail -1)
if [ "$WANT" = newest ] || [ -z "$HAVE" ] || older "$HAVE" "$NAME" || ! real "$K/$HAVE"; then
    get "$K/index.part" "$FROM/APKINDEX.tar.gz" || die "could not reach Alpine"
    NEW=$(python3 "$C/image/osimage.py" signed "$K/index.part" --base "$BASE" --newest linux-virt) || die "Alpine's list is not signed by Alpine"
    NEW=linux-virt-$NEW.apk; rm -f "$K/index.part"
    for o in "$NAME" $HAVE; do ! older "$NEW" "$o" || die "the server offers $NEW, which is older than $o"; done
    if [ "$NEW" != "$HAVE" ] || ! real "$K/$HAVE"; then
        get "$K/$NEW.part" "$FROM/$NEW" || die "could not fetch $NEW"
        real "$K/$NEW.part" || die "$NEW is not what Alpine signed"
        mv "$K/$NEW.part" "$K/$NEW"
    fi
    say "Linux: ${NEW%.apk}"; HAVE=$NEW
fi
for f in "$K"/linux-virt-*.apk; do [ "$f" = "$K/$HAVE" ] || rm -f "$f"; done
echo "$BASE"; echo "$K/$HAVE"
