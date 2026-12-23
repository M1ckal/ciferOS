#!/bin/sh
# Builds ciferOS.app from this folder, Alpine's and Debian's signed packages, and Apple's compiler. Nothing else.
#
#   ./build.sh            the app, in build/out (a few minutes the first time, seconds after that)
#   ./build.sh run        the same, then opens it
#   ./build.sh update     the newest Linux, Tor and browser, then the app. Worth doing every few weeks
#   ./build.sh test       the app with test hooks, a private Tor network, and the checks in tests/run.sh
#   ./build.sh dev        the app with test hooks, in build/work/dev
#
# It needs a Mac with Apple silicon, macOS 26 and Apple's developer tools. It asks for no password, installs
# nothing on the Mac, and only ever writes below build/ and app/.build*. The checks, and the app that is
# built for them, also use the Mac's temporary folder.
set -eu
cd "$(dirname "$0")"
C=$PWD; K=$C/build/cache; W=$C/build/work; P=$W/parts; U=$W/userland; T=$W/ciferctl; WHAT=${1:-app}
say() { printf '\033[1;38;5;202m%s\033[0m %s\n' "◐" "$*"; }
die() { echo "build: $*" >&2; exit 1; }
[ "$(uname -m)" = arm64 ] || die "this needs a Mac with Apple silicon"
xcode-select -p >/dev/null 2>&1 || die "Apple's developer tools are missing: xcode-select --install"
mkdir -p "$K" "$P" "$U" "$W/stamps" "$C/build/out"

# A step runs when what it is made from has changed since the last time.
due() { # name, what it is made from...
    N=$1; shift
    NOW=$(find "$@" -type f ! -name .DS_Store ! -name '*.pyc' \( -perm +111 -exec printf 'x %s\n' {} \; -o -true \) -exec shasum -a 256 {} \; | sort | shasum -a 256 | cut -c1-64)
    [ "$(cat "$W/stamps/$N" 2>/dev/null)" != "$NOW" ]
}
did() { echo "$NOW" > "$W/stamps/$N"; }

# The build machine: a small Linux in memory that reads recipes from image/ and leaves results in one folder.
machine() { # recipe, where results go, megabytes, more arguments...
    recipe=$1; to=$2; size=$3; shift 3; rm -f "$to/.status"; log=$W/$(echo "$recipe" | tr '/' '-').log
    "$T" vm --kernel "$P/kernel" --initrd "$W/builder.img" --cmdline "console=hvc0 quiet cifer.step=$recipe" --memory "$size" --cpus 8 --nat \
        --share "src=$C/image:ro" --share "out=$to" --share "cache=$K" "$@" > "$log" 2>&1 || true
    [ "$(cat "$to/.status" 2>/dev/null)" = 0 ] || { tail -25 "$log"; die "$recipe failed, the whole story is in $log"; }
}

sum() { shasum -a 256 "$1" 2>/dev/null | cut -c1-64; }
get() { curl -fL --proto '=https' --retry 3 -# -o "$1" "$2"; }
pinned() { sed -n "s/^[0-9a-f]* \($1[^ ]*\) .*/\1/p" build/pins; }
download() { # what its name begins with
    grep "^[0-9a-f]* $1" build/pins | while read -r want name from; do
        [ "$(sum "$K/$name")" = "$want" ] && continue
        get "$K/$name.part" "$from/$name" || die "could not fetch $name. If Alpine has replaced it by a newer one: ./build.sh update"
        [ "$(sum "$K/$name.part")" = "$want" ] || die "$name is not what it should be"
        mv "$K/$name.part" "$K/$name"
    done
}

say "Downloads"
download alpine-minirootfs; ROOT=$K/$(pinned alpine-minirootfs)
if [ "$WHAT" = update ]; then
    # The base system above never changes and holds Alpine's keys. They vouch for everything newer.
    old=$(pinned linux-virt); from=$(sed -n 's/.* linux-virt[^ ]* //p' build/pins)
    get "$K/index.part" "$from/APKINDEX.tar.gz" || die "could not reach Alpine"
    new=linux-virt-$(python3 image/osimage.py signed "$K/index.part" --base "$ROOT" --newest linux-virt).apk || die "Alpine's list is not signed by Alpine"
    rm -f "$K/index.part"
    if [ "$new" != "$old" ]; then
        [ "$(printf '%s\n%s\n' "$old" "$new" | sort -V | tail -1)" = "$new" ] || die "the mirror offers $new, which is older than $old"
        get "$K/$new.part" "$from/$new" || die "could not fetch $new"
        python3 image/osimage.py signed "$K/$new.part" --base "$ROOT" || die "$new is not signed by Alpine"
        mv "$K/$new.part" "$K/$new"; rm -f "$K/$old"
        sed "s|^[0-9a-f]* $old |$(sum "$K/$new") $new |" build/pins > "$W/pins"; cat "$W/pins" > build/pins
    fi
    say "Linux: $new"
    # And every package again, whatever is newest.
    rm -rf "$K/apk"; rm -f "$W/stamps/gateway-root" "$W/stamps/desktop-base" "$W/stamps/testnet-root"; WHAT=app
fi
download linux-virt; LINUX=$K/$(pinned linux-virt)

say "Tool"
sh build/swift.sh -c release --product ciferctl
cp app/.build/release/ciferctl "$T.new"; codesign -f -s - --entitlements app/ciferOS.entitlements "$T.new" 2>/dev/null; mv -f "$T.new" "$T"

if due kernel build/pins image/osimage.py; then say "Kernel"; python3 image/osimage.py kernel "$LINUX" "$P/kernel"; did; fi
if due builder build/pins image/osimage.py image/builder; then
    python3 image/osimage.py initramfs "$W/builder.img" --base "$ROOT" --modules "$LINUX" --load virtio_net,af_packet,virtiofs,virtio_rng,virtio_blk,squashfs,overlay --overlay image/builder/root; did
fi
if due gateway-root image/gateway/build.sh image/builder; then say "Gateway: Alpine packages"; machine gateway/build.sh "$U" 3072; did; fi
if due gateway build/pins image/osimage.py image/gateway "$U/gateway-root.tar.gz"; then
    say "Gateway"
    python3 image/osimage.py initramfs "$P/gateway.img.new" --base "$U/gateway-root.tar.gz" --modules "$LINUX" --load "$(paste -sd, image/gateway/root/etc/cifer/modules)" --overlay image/gateway/root
    mv -f "$P/gateway.img.new" "$P/gateway.img"; did
fi
if due desktop-base image/desktop/base.sh image/builder; then
    say "Desktop: Debian packages. This is the long one"
    machine desktop/base.sh "$U" 10240
    mv -f "$U/desktop-base.squashfs" "$P/debian.squashfs"; did
fi
if due skin image/desktop/skin.sh image/desktop/root "$W/stamps/desktop-base"; then
    say "Desktop: everything ciferOS adds"
    mkdir -p "$W/skin"; machine desktop/skin.sh "$W/skin" 4096 --disk "$P/debian.squashfs"
    # Moved, not overwritten: a desktop that is running keeps the disk it started with.
    mkdir -p "$P/fonts"; mv -f "$W/skin/cifer.squashfs" "$P/cifer.squashfs"; mv -f "$W"/skin/fonts/*.ttf "$P/fonts/"; did
fi
if due desktop build/pins image/osimage.py image/desktop/boot; then
    python3 image/osimage.py initramfs "$P/desktop.img.new" --base "$ROOT" --modules "$LINUX" --load "$(paste -sd, image/desktop/boot/modules)" --overlay image/desktop/boot
    mv -f "$P/desktop.img.new" "$P/desktop.img"; did
fi

case "$WHAT" in
app|run)
    say "ciferOS.app"
    sh build/app.sh "$P" "$C/build/out"
    [ "$WHAT" = app ] || open "$C/build/out/ciferOS.app";;
dev|test)
    if due testnet-root image/testnet/build.sh image/builder; then say "Private Tor network: Alpine packages"; machine testnet/build.sh "$U" 3072; did; fi
    if due testnet build/pins image/osimage.py image/testnet "$U/testnet-root.tar.gz"; then
        python3 image/osimage.py initramfs "$P/testnet.img.new" --base "$U/testnet-root.tar.gz" --modules "$LINUX" --load virtio_net,af_packet,virtio_rng,vsock,vmw_vsock_virtio_transport --overlay image/testnet/root
        mv -f "$P/testnet.img.new" "$P/testnet.img"; did
    fi
    say "ciferOS.app with test hooks"
    sh build/app.sh "$P" "$W/dev" dev
    [ "$WHAT" = dev ] || { say "ciferOS.app"; sh build/app.sh "$P" "$C/build/out"; sh tests/run.sh "$W"; };;
*) die "unknown: $WHAT (app, run, update, dev or test)";;
esac
