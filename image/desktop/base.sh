#!/bin/sh
# Runs inside the build machine. Leaves out/desktop-base.squashfs: Debian, signed by Debian,
# with only what the desktop uses. No setting of ours is in here; those are in the second disk.
set -eu
R=/deb; SUITE=trixie; MIRROR=https://deb.debian.org/debian
apk add -q --no-progress --cache-dir /cache/apk debootstrap debian-archive-keyring gpgv dpkg perl squashfs-tools
mkdir -p $R /cache/debs
[ -s /cache/debs.tar ] && mkdir -p $R/var/cache/apt/archives && tar -C $R/var/cache/apt/archives -xf /cache/debs.tar

echo "desktop: Debian $SUITE"
debootstrap --variant=minbase --arch=arm64 --keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
    --include=ca-certificates $SUITE $R $MIRROR >/tmp/debootstrap.log 2>&1 || { tail -20 /tmp/debootstrap.log; exit 1; }
mount -t proc proc $R/proc; mount -t sysfs sys $R/sys; mount --bind /dev $R/dev
cp /etc/resolv.conf $R/etc/resolv.conf
printf '#!/bin/sh\nexit 101\n' > $R/usr/sbin/policy-rc.d; chmod +x $R/usr/sbin/policy-rc.d
cat > $R/etc/apt/sources.list <<L
deb $MIRROR $SUITE main
deb $MIRROR $SUITE-updates main
deb https://security.debian.org/debian-security $SUITE-security main
L
cat > $R/etc/dpkg/dpkg.cfg.d/slim <<L
force-unsafe-io
path-exclude=/usr/share/man/*
path-exclude=/usr/share/doc/*
path-include=/usr/share/doc/*/copyright
path-exclude=/usr/share/info/*
path-exclude=/usr/share/help/*
path-exclude=/usr/share/gtk-doc/*
path-exclude=/usr/share/locale/*
path-exclude=/usr/share/lintian/*
L
in_deb() { chroot $R /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root DEBIAN_FRONTEND=noninteractive LC_ALL=C "$@"; }
in_deb apt-get -q=2 update
# debootstrap takes its packages from the release as it stands. What Debian has repaired since comes with this.
in_deb apt-get -q=2 -y --no-install-recommends dist-upgrade > /tmp/apt.log 2>&1 || { tail -30 /tmp/apt.log; exit 1; }
echo "desktop: packages"
in_deb apt-get -q=2 -y --no-install-recommends install \
    systemd-sysv dbus-user-session libpam-systemd udev \
    labwc swaybg wlr-randr wl-clipboard grim xkb-data \
    firefox-esr webext-ublock-origin-firefox libavcodec61 pulseaudio \
    nautilus gnome-text-editor loupe papers secrets obfuscate metadata-cleaner foot \
    libreoffice-writer libreoffice-calc libreoffice-gtk3 python3-uno bubblewrap \
    adwaita-icon-theme gsettings-desktop-schemas dconf-gsettings-backend gvfs librsvg2-common webp-pixbuf-loader \
    fonts-noto-core fonts-noto-color-emoji fonts-droid-fallback fonts-liberation fonts-crosextra-carlito fonts-crosextra-caladea \
    python3 socat curl torsocks openssh-client bash-completion less nano procps iproute2 zstd \
    > /tmp/apt.log 2>&1 || { tail -30 /tmp/apt.log; exit 1; }
in_deb dpkg-query -W -f '${Package} ${Version}\n' > /out/desktop-packages.txt
in_deb apt-get -s dist-upgrade > /tmp/left.log
! grep '^Inst' /tmp/left.log || { echo "desktop: Debian has something newer for these"; exit 1; }
in_deb apt-get -q=2 autoclean      # what newer versions have replaced
tar -C $R/var/cache/apt/archives -cf /cache/debs.tar.new --exclude=lock --exclude=partial . && mv /cache/debs.tar.new /cache/debs.tar

echo "desktop: trim"
# debootstrap leaves a /proc of its own under ours, so unmount until nothing is left.
for m in dev/pts dev sys proc; do while grep -q " $R/$m " /proc/mounts; do umount "$R/$m"; done; done
[ -z "$(ls -A $R/proc)" ] && [ -z "$(ls -A $R/sys)" ] || { echo "desktop: something is still mounted"; exit 1; }
# The same packages should give the same disk, byte for byte. So no dates: not of the accounts, not in caches.
sed -i 's/^\([^:]*:[^:]*\):[0-9]*:/\1:19000:/' $R/etc/shadow; rm -f "${R:?}"/etc/*-
rm -rf "${R:?}"/var/cache/fontconfig/* "${R:?}"/var/cache/ldconfig/*
rm -rf "${R:?}"/var/cache/apt/* "${R:?}"/var/lib/apt/lists/* "${R:?}"/var/log/* "${R:?}"/usr/sbin/policy-rc.d "${R:?}"/etc/resolv.conf \
       "${R:?}"/tmp/* "${R:?}"/var/tmp/* "${R:?}"/etc/machine-id "${R:?}"/var/lib/dbus/machine-id "${R:?}"/root/.??* \
       "${R:?}"/usr/share/doc-base "${R:?}"/var/cache/debconf/*-old "${R:?}"/var/lib/dpkg/*-old "${R:?}"/boot/*
# The screen is drawn in software and web pages get no WebGL, so the 3D stack is only attack
# surface. The kernel is ours and brings its own modules. Manuals and translations go too.
rm -rf "${R:?}"/usr/lib/aarch64-linux-gnu/libLLVM* "${R:?}"/usr/lib/aarch64-linux-gnu/libgallium* "${R:?}"/usr/lib/aarch64-linux-gnu/libz3* \
       "${R:?}"/usr/lib/aarch64-linux-gnu/dri "${R:?}"/usr/lib/aarch64-linux-gnu/gbm "${R:?}"/usr/lib/llvm* "${R:?}"/usr/lib/modules \
       "${R:?}"/usr/share/man "${R:?}"/usr/share/info "${R:?}"/usr/share/locale/* "${R:?}"/usr/share/lintian "${R:?}"/usr/share/osinfo
find $R/usr/share/doc -type f ! -name copyright -delete 2>/dev/null || true
du -sm $R | sed 's/\t.*/ MB unpacked/'
( cd $R && du -sm usr/lib/* usr/share/* usr/lib/aarch64-linux-gnu/* 2>/dev/null | sort -rn | head -40 ) > /out/desktop-sizes.txt
rm -f /out/desktop-base.squashfs
mksquashfs $R /out/desktop-base.squashfs -comp zstd -Xcompression-level "${LEVEL:-12}" -b 256K -noappend -no-progress -quiet -all-time 0 -mkfs-time 0
ls -l /out/desktop-base.squashfs | awk '{print int($5/1e6) " MB packed"}'
