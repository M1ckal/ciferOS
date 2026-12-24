#!/usr/bin/env python3
"""Turns distribution packages into files Apple's hypervisor can boot.

Runs on a stock Mac (Python 3.9 from Apple's developer tools), needs no root and
no third-party package. It never executes anything it unpacks.

  osimage.py signed    linux.apk --base root.tar.gz --package linux-virt-7.3.11-r0       did Alpine sign it as that?
  osimage.py signed    APKINDEX.tar.gz --base root.tar.gz --newest linux-virt
  osimage.py kernel    linux.apk out/kernel
  osimage.py initramfs out/initrd --base root.tar.gz --modules linux.apk \
                       --load virtio_net,overlay --overlay dir [--overlay dir ...]
"""
import argparse
import gzip
import hashlib
import io
import os
import re
import stat
import struct
import subprocess
import sys
import tarfile
import tempfile
import zlib


def apk(path):
    """An .apk is three gzip streams (signature, control, data), each a tar."""
    with open(path, 'rb') as f:
        return tarfile.open(fileobj=io.BytesIO(gzip.decompress(f.read())), ignore_zeros=True)


def members(raw):
    """The gzip streams a file is made of, still packed."""
    out = []
    while raw.startswith(b'\x1f\x8b'):
        d = zlib.decompressobj(31)
        try:
            d.decompress(raw)
        except zlib.error:
            sys.exit('this is damaged')
        out.append(raw[:len(raw) - len(d.unused_data)])
        raw = d.unused_data
    return out


def inside(packed):
    try:
        return tarfile.open(fileobj=io.BytesIO(gzip.decompress(packed)), ignore_zeros=True)
    except (tarfile.TarError, OSError, EOFError, zlib.error):
        sys.exit('this is not a package')


def signed(args):
    """Is this from Alpine? The keys come from the base system, whose checksum is pinned.

    The first stream holds a signature over the second. In a package, the second names the checksum of the third."""
    with open(args.file, 'rb') as f:
        parts = members(f.read())
    if len(parts) < 2:
        sys.exit('%s: not signed' % args.file)
    with inside(parts[0]) as t:
        names = t.getnames()
        # Nothing but signatures may be in the stream that nobody signs.
        name = next((n for n in names if re.fullmatch(r'\.SIGN\.RSA(256)?\.[A-Za-z0-9@._-]+\.rsa\.pub', n)), None)
        if not name or not all(n.startswith('.SIGN.') for n in names):
            sys.exit('%s: not signed' % args.file)
        signature = t.extractfile(name).read()
    longer, key = re.fullmatch(r'\.SIGN\.RSA(256\.|\.)(.+)', name).groups()
    with tarfile.open(args.base) as t:
        owner = next((n for n in t.getnames() if n.endswith('etc/apk/keys/' + key)), None) or sys.exit('%s: signed by a stranger, %s' % (args.file, key))
        public = t.extractfile(owner).read()
    with tempfile.TemporaryDirectory(dir=os.path.dirname(os.path.abspath(args.file))) as d:
        for n, data in ('key', public), ('signature', signature), ('what', parts[1]):
            with open(os.path.join(d, n), 'wb') as f:
                f.write(data)
        if subprocess.run(['openssl', 'dgst', '-sha256' if longer == '256.' else '-sha1', '-verify', 'key', '-signature', 'signature', 'what'], cwd=d, capture_output=True).returncode:
            sys.exit('%s: the signature is wrong' % args.file)
    with inside(parts[1]) as t:
        if args.newest:
            for block in t.extractfile('APKINDEX').read().decode().split('\n\n'):
                fields = dict(l.split(':', 1) for l in block.split('\n') if ':' in l)
                if fields.get('P') == args.newest:
                    return print(fields['V'])
            sys.exit('%s: no %s in it' % (args.file, args.newest))
        info = t.extractfile('.PKGINFO').read().decode()
    said = dict(re.findall(r'^(pkgname|pkgver|datahash) = (\S+)$', info, re.M))
    if hashlib.sha256(b''.join(parts[2:])).hexdigest() != said.get('datahash'):
        sys.exit('%s: what is inside was changed' % args.file)
    # An old package with a known hole is signed as well. It must not pass for a new one.
    if '%s-%s' % (said.get('pkgname'), said.get('pkgver')) != args.package:
        sys.exit('%s: this is %s %s' % (args.file, said.get('pkgname'), said.get('pkgver')))


def unzboot(image):
    """Arm64 distributions ship a self-extracting EFI image. The hypervisor wants the raw one inside."""
    if image[4:8] != b'zimg':
        return image
    offset, size = struct.unpack('<II', image[8:16])
    kind = image[24:32].split(b'\0')[0]
    if kind != b'gzip':
        sys.exit('kernel payload is %r, expected gzip' % kind)
    return gzip.decompress(image[offset:offset + size])


def kernel(args):
    with apk(args.apk) as t:
        name = next(n for n in t.getnames() if n.startswith('boot/vmlinuz'))
        raw = unzboot(t.extractfile(name).read())
    if raw[56:60] != b'ARM\x64':
        sys.exit('not an arm64 kernel image')
    with open(args.out, 'wb') as f:
        f.write(raw)
    print('kernel     %5.1f MB' % (len(raw) / 1e6))


class Cpio:
    """newc archive, every file owned by root, every date fixed so equal inputs give equal bytes."""

    def __init__(self):
        self.parts, self.dirs, self.ino = [], set(), 1

    def add(self, name, mode, data=b'', rdev=(0, 0)):
        name = name.strip('/')
        parent = os.path.dirname(name)
        if parent and parent not in self.dirs:
            self.add(parent, stat.S_IFDIR | 0o755)
        if stat.S_ISDIR(mode):
            if name in self.dirs:
                return
            self.dirs.add(name)
        raw = name.encode() + b'\0'
        self.ino += 1
        fields = (self.ino, mode, 0, 0, 1, 0, len(data), 0, 0, rdev[0], rdev[1], len(raw), 0)
        head = b'070701' + b''.join(b'%08X' % v for v in fields) + raw
        self.parts += [head, b'\0' * (-len(head) % 4), data, b'\0' * (-len(data) % 4)]

    def bytes(self):
        self.add('TRAILER!!!', 0)
        return b''.join(self.parts)


def add_tar(out, t):
    """In order of name, so it does not matter in which order they were packed."""
    for name, m in sorted((re.sub(r'^(\./|/)+', '', m.name), m) for m in t.getmembers() if m.name not in ('.', './')):
        if m.isdir():
            out.add(name, stat.S_IFDIR | m.mode)
        elif m.issym():
            out.add(name, stat.S_IFLNK | 0o777, m.linkname.encode())
        elif m.islnk():
            out.add(name, stat.S_IFREG | m.mode, t.extractfile(m).read())
        elif m.isreg():
            out.add(name, stat.S_IFREG | m.mode, t.extractfile(m).read())


def add_modules(out, path, wanted):
    """Only the drivers this machine needs, with their dependencies. Everything else stays out."""
    with apk(path) as t:
        files = {m.name: m for m in t.getmembers() if m.name.startswith('lib/modules/')}
        root = next(n for n in files if re.fullmatch(r'lib/modules/[^/]+', n))
        dep = {}
        for line in t.extractfile(root + '/modules.dep').read().decode().splitlines():
            head, _, rest = line.partition(':')
            dep[head] = rest.split()
        key = lambda p: os.path.basename(p).split('.')[0].replace('-', '_')
        by_name = {key(p): p for p in dep}
        builtin = {key(l) for l in t.extractfile(root + '/modules.builtin').read().decode().splitlines()}
        need, order = set(), []

        def visit(p):
            if p in need:
                return
            need.add(p)
            for d in dep[p]:
                visit(d)
            order.append(p)

        for name in wanted:
            name = name.replace('-', '_')
            if name in by_name:
                visit(by_name[name])
            elif name not in builtin:
                sys.exit('no kernel module named ' + name)
        plain = lambda p: re.sub(r'\.gz$', '', p)
        total = 0
        for p in order:
            data = t.extractfile(root + '/' + p).read()
            data = gzip.decompress(data) if p.endswith('.gz') else data
            total += len(data)
            out.add(root + '/' + plain(p), stat.S_IFREG | 0o644, data)
        text = ''.join('%s: %s\n' % (plain(p), ' '.join(map(plain, dep[p]))) for p in order)
        out.add(root + '/modules.dep', stat.S_IFREG | 0o644, text.encode())
        for extra in ('modules.builtin', 'modules.order'):
            out.add(root + '/' + extra, stat.S_IFREG | 0o644, t.extractfile(root + '/' + extra).read())
    print('modules    %5.1f MB in %d files' % (total / 1e6, len(order)))


def add_folder(out, folder):
    for base, dirs, names in os.walk(folder):
        dirs.sort()
        for n in sorted(names) + [d for d in dirs if os.path.islink(os.path.join(base, d))]:
            if n == '.DS_Store':
                continue
            full = os.path.join(base, n)
            name = os.path.relpath(full, folder)
            if os.path.islink(full):
                out.add(name, stat.S_IFLNK | 0o777, os.readlink(full).encode())
            else:
                with open(full, 'rb') as f:
                    out.add(name, stat.S_IFREG | (0o755 if os.access(full, os.X_OK) else 0o644), f.read())


def initramfs(args):
    out = Cpio()
    for node, major, minor in (('console', 5, 1), ('null', 1, 3)):
        out.add('dev/' + node, stat.S_IFCHR | 0o600, rdev=(major, minor))
    if args.base:
        with open(args.base, 'rb') as f, tarfile.open(fileobj=io.BytesIO(gzip.decompress(f.read()))) as t:
            add_tar(out, t)
    if args.modules:
        add_modules(out, args.modules, [m for m in args.load.split(',') if m])
    for folder in args.overlay or []:
        add_folder(out, folder)
    raw = out.bytes()
    with open(args.out, 'wb') as f:
        with gzip.GzipFile(fileobj=f, mode='wb', compresslevel=6, mtime=0, filename='') as z:
            z.write(raw)
    print('initramfs  %5.1f MB (%.1f MB unpacked)' % (os.path.getsize(args.out) / 1e6, len(raw) / 1e6))


def main():
    p = argparse.ArgumentParser()
    s = p.add_subparsers(dest='what', required=True)
    k = s.add_parser('kernel')
    k.add_argument('apk')
    k.add_argument('out')
    k.set_defaults(run=kernel)
    c = s.add_parser('signed')
    c.add_argument('file')
    c.add_argument('--base', required=True)
    n = c.add_mutually_exclusive_group(required=True)
    n.add_argument('--package')
    n.add_argument('--newest')
    c.set_defaults(run=signed)
    i = s.add_parser('initramfs')
    i.add_argument('out')
    i.add_argument('--base')
    i.add_argument('--modules')
    i.add_argument('--load', default='')
    i.add_argument('--overlay', action='append')
    i.set_defaults(run=initramfs)
    args = p.parse_args()
    args.run(args)


if __name__ == '__main__':
    main()
