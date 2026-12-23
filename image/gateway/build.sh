#!/bin/sh
# Runs inside the build machine. Leaves out/gateway-root.tar.gz: Alpine's own packages,
# checked by Alpine's signing keys, with everything a gateway does not need removed.
set -eu
R=/gw
mkdir -p $R/etc/apk
cp -a /etc/apk/keys /etc/apk/repositories $R/etc/apk/
mkdir -p /cache/apk
apk add -q --no-progress --root $R --initdb --no-scripts --cache-dir /cache/apk \
    musl busybox nftables socat tor lyrebird ca-certificates-bundle
apk list -q -I --root $R 2>/dev/null | sed "s/ .*//" | sort > /out/gateway-packages.txt || true

printf 'root:x:0:0::/:/bin/sh\ntor:x:100:100::/var/lib/tor:/sbin/nologin\nwire:x:101:100::/:/sbin/nologin\nnobody:x:65534:65534::/:/sbin/nologin\n' > $R/etc/passwd
printf 'root:x:0:\ntor:x:100:wire\nnobody:x:65534:\n' > $R/etc/group
printf 'root:!::0:::::\ntor:!::0:::::\nwire:!::0:::::\nnobody:!::0:::::\n' > $R/etc/shadow; chmod 600 $R/etc/shadow

rm -rf $R/lib/apk $R/etc/apk $R/var/cache $R/var/log $R/usr/share/man $R/usr/share/doc $R/etc/tor $R/usr/share/tor/geoip6 \
       $R/usr/bin/tor-gencert $R/usr/bin/tor-print-ed-signing-cert $R/usr/bin/torify $R/usr/bin/tor-resolve \
       $R/usr/share/apk $R/usr/lib/apk $R/etc/init.d $R/etc/conf.d $R/etc/logrotate.d
mkdir -p $R/proc $R/sys $R/dev $R/run $R/tmp $R/var/lib/tor $R/root
tar -C $R -czf /out/gateway-root.tar.gz .
du -sh $R | sed 's/^/gateway userland: /'
cat /out/gateway-packages.txt | tr '\n' ' '; echo
