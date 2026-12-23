#!/bin/sh
# Runs inside the build machine. Leaves out/testnet-root.tar.gz: a whole Tor network for tests.
# It is never part of the app.
set -eu
R=/net
mkdir -p $R/etc/apk /cache/apk
cp -a /etc/apk/keys /etc/apk/repositories $R/etc/apk/
apk add -q --no-progress --root $R --initdb --no-scripts --cache-dir /cache/apk musl busybox busybox-extras socat tor lyrebird dnsmasq
printf 'root:x:0:0::/:/bin/sh\ntor:x:100:100::/var/lib/tor:/bin/sh\ndnsmasq:x:102:102::/:/bin/sh\nnobody:x:65534:65534::/:/bin/sh\n' > $R/etc/passwd
printf 'root:x:0:\ntor:x:100:\ndnsmasq:x:102:\nnobody:x:65534:\n' > $R/etc/group
rm -rf $R/lib/apk $R/var/log $R/usr/share/man $R/usr/share/tor
mkdir -p $R/proc $R/sys $R/dev $R/run $R/tmp $R/var/lib/tor $R/var/lib/misc
tar -C $R -czf /out/testnet-root.tar.gz .
