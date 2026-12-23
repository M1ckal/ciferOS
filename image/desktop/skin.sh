#!/bin/sh
# Builds the second disk: everything ciferOS adds to Debian, and nothing else.
# Debian is mounted read-only underneath, so what ends up in this disk is exactly the difference.
set -eu
apk add -q --no-progress --cache-dir /cache/apk squashfs-tools py3-fonttools py3-brotli
mkdir -p /base /w; mount -t squashfs -o ro /dev/vda /base; mount -t tmpfs -o size=2g w /w
mkdir -p /w/up /w/work /w/all; mount -t overlay -o lowerdir=/base,upperdir=/w/up,workdir=/w/work,uuid=null all /w/all
D=/w/all
cp -a /src/desktop/root/. "$D/" && find "$D/home/cifer" -name .gitkeep -delete
chown -hR 0:0 /w/up

echo "skin: fonts"
mkdir -p "$D/usr/share/fonts/truetype/geist" /out/fonts
python3 - "$D/usr/share/fonts/truetype/geist" <<'P'
import shutil, sys
from fontTools.ttLib import TTFont
for name, out in (('geist', 'Geist'), ('geist-mono', 'GeistMono')):
    f = TTFont('/src/desktop/root/usr/share/cifer/start/%s.woff2' % name, recalcTimestamp=False)
    f.flavor = None
    f.save('%s/%s.ttf' % (sys.argv[1], out))
    shutil.copy('%s/%s.ttf' % (sys.argv[1], out), '/out/fonts/')
    print('  %s: %s, axes %s' % (out, f['name'].getDebugName(1), [(a.axisTag, a.minValue, a.maxValue) for a in f['fvar'].axes]))
P

echo "skin: people and machine"
echo 'cifer:x:1000:1000:Guest:/home/cifer:/bin/bash' >> "$D/etc/passwd"
echo 'cifer:x:1000:' >> "$D/etc/group"
echo 'cifer:!:19000:0:99999:7:::' >> "$D/etc/shadow"
chown -R 1000:1000 "$D/home/cifer"; chmod 700 "$D/home/cifer"
echo localhost > "$D/etc/hostname"
printf '127.0.0.1 localhost\n' > "$D/etc/hosts"
: > "$D/etc/resolv.conf"; : > "$D/etc/machine-id"
sed -i 's/^hosts:.*/hosts: files/' "$D/etc/nsswitch.conf"
ln -sf /usr/share/zoneinfo/UTC "$D/etc/localtime"

echo "skin: services"
for m in proc sys dev; do mount --bind /$m "$D/$m"; done
in_all() { chroot "$D" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root LC_ALL=C "$@"; }
in_all systemctl -q enable cifer-wires.service cifer-clock.service cifer-session.service
in_all systemctl -q set-default multi-user.target
in_all systemctl -q --global disable pulseaudio.service; in_all systemctl -q --global enable pulseaudio.socket      # started by the first sound
# Units that would wait for hardware we do not have, talk to a network we do not have,
# or write notes for a next start that will not come.
for u in getty@ serial-getty@ console-getty container-getty@ autovt@ systemd-firstboot apt-daily apt-daily-upgrade dpkg-db-backup \
         e2scrub_reap systemd-hwdb-update systemd-update-done systemd-journal-catalog-update ldconfig systemd-binfmt systemd-pstore \
         systemd-random-seed systemd-network-generator systemd-networkd systemd-resolved systemd-timesyncd systemd-hostnamed systemd-localed \
         systemd-timedated systemd-udev-settle systemd-boot-random-seed systemd-tpm2-setup systemd-tpm2-setup-early systemd-pcrmachine \
         systemd-pcrphase systemd-pcrphase-sysinit wtmpdb-update-boot keyboard-setup console-setup; do
    ln -sf /dev/null "$D/etc/systemd/system/$u.service"
done
for u in apt-daily.timer apt-daily-upgrade.timer dpkg-db-backup.timer e2scrub_all.timer fstrim.timer systemd-tmpfiles-clean.timer \
         sys-kernel-debug.mount sys-kernel-tracing.mount dev-hugepages.mount dev-mqueue.mount remote-fs.target remote-cryptsetup.target; do
    ln -sf /dev/null "$D/etc/systemd/system/$u"
done
mkdir -p "$D/etc/systemd/user" "$D/etc/systemd/system-generators"
# No file indexing, no key agents, no device watchers.
for u in localsearch-3.service localsearch-control-3.service localsearch-writeback-3.service tracker-extract-3.service tracker-miner-fs-3.service \
         tracker-miner-fs-control-3.service tracker-writeback-3.service tracker-xdg-portal-3.service tinysparql-xdg-portal-3.service \
         gvfs-goa-volume-monitor.service gvfs-gphoto2-volume-monitor.service gvfs-mtp-volume-monitor.service gvfs-afc-volume-monitor.service \
         gvfs-udisks2-volume-monitor.service ssh-agent.service ssh-agent.socket gpg-agent.socket gpg-agent-ssh.socket gpg-agent-extra.socket \
         gpg-agent-browser.socket keyboxd.socket dirmngr.socket xdg-document-portal.service xdg-desktop-portal.service systemd-tmpfiles-clean.timer; do
    ln -sf /dev/null "$D/etc/systemd/user/$u"
done
for g in systemd-getty-generator systemd-gpt-auto-generator systemd-ssh-generator; do ln -sf /dev/null "$D/etc/systemd/system-generators/$g"; done

# No program here may become root.
find "$D/usr" -xdev \( -perm -4000 -o -perm -2000 \) -type f | while read -r f; do chmod a-s "$f"; echo "  no longer setuid: ${f#"$D"}"; done
in_all glib-compile-schemas --strict /usr/share/glib-2.0/schemas
# Every date in this disk will be 0, and the font cache writes down the dates it has seen.
touch -d @0 "$D/usr/share/fonts/truetype/geist" "$D/usr/share/fonts/truetype"
in_all fc-cache -f >/dev/null 2>&1 || true
echo "  $(in_all fc-match 'Geist:bold')"
for m in dev sys proc; do umount "$D/$m"; done
rm -rf "${D:?}"/root/.cache "${D:?}"/var/log/* "${D:?}"/tmp/*

echo "skin: pack"
( cd /w/up && find . -type f -o -type l -o -type c | sort ) > /out/skin-files.txt
umount /w/all
mksquashfs /w/up /out/cifer.squashfs -comp zstd -Xcompression-level 19 -noappend -no-progress -quiet -all-time 0 -mkfs-time 0
ls -l /out/cifer.squashfs | awk '{print int($5/1e3) " KB, everything ciferOS adds"}'
