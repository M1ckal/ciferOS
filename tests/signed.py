#!/usr/bin/env python3
"""Can a changed or an old Alpine package pass for the right one?   tests/signed.py <build/cache>"""
import gzip
import hashlib
import io
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE + '/../image')
import osimage  # noqa: E402

CACHE = sys.argv[1]
BASE = next(CACHE + '/' + n for n in os.listdir(CACHE) if n.startswith('alpine-minirootfs'))
REAL = next(CACHE + '/' + n for n in sorted(os.listdir(CACHE)) if n.startswith('linux-virt') and n.endswith('.apk'))
NAME = os.path.basename(REAL)[:-4]
results = []


def say(what, ok, why=''):
    results.append(ok)
    print(('  ok    ' if ok else '  FAIL  ') + what + ('  (%s)' % why if why else ''))


def check(what, data, fine=False, name=NAME):
    with tempfile.NamedTemporaryFile() as f:
        f.write(data)
        f.flush()
        r = subprocess.run([sys.executable, HERE + '/../image/osimage.py', 'signed', f.name, '--base', BASE, '--package', name], capture_output=True, text=True)
    say(what, (r.returncode == 0) == fine and 'Traceback' not in r.stderr, '' if fine else r.stderr.strip().split(': ')[-1])


def tar(files):
    """The way Alpine writes them: no end mark, so the next stream can follow."""
    o = io.BytesIO()
    t = tarfile.open(fileobj=o, mode='w')
    for name, data in files:
        i = tarfile.TarInfo(name)
        i.size = len(data)
        t.addfile(i, io.BytesIO(data))
    return gzip.compress(o.getvalue())


def flip(x, at):
    x = bytearray(x)
    x[at] ^= 1
    return bytes(x)


print('Packages from Alpine')
with open(REAL, 'rb') as f:
    raw = f.read()
first, second, third = osimage.members(raw)
name = osimage.inside(first).getnames()[0]
mark = osimage.inside(first).extractfile(name).read()
control = osimage.inside(second)
notes = [(n, control.extractfile(n).read()) for n in control.getnames()]
evil = [('boot/vmlinuz-virt', b'evil')]
# The test's own hands first: what it packs can be read, and holds what it should.
assert osimage.inside(tar([(name, mark)] + evil)).getnames() == [name, evil[0][0]]

check('the real one is accepted', raw, True)
check('and so is the same one packed by this test', tar([(name, mark)]) + second + third, True)
check('another kernel in its place', first + second + tar(evil))
check('another kernel behind it', raw + tar(evil))
check('another kernel in the part that nobody signs', tar([(name, mark)] + evil) + second + third)
check('other notes about what is inside', first + tar([(n, d + b'#' if n == '.PKGINFO' else d) for n, d in notes]) + third)
check('a changed signature', tar([(name, flip(mark, 20))]) + second + third)
check('a signature by a stranger', tar([('.SIGN.RSA.stranger.rsa.pub', mark)]) + second + third)
check('a key name that points elsewhere', tar([('.SIGN.RSA.../../x.rsa.pub', mark)]) + second + third)
check('no signature', second + third)
check('one changed bit in the kernel', first + second + flip(third, len(third) // 2))
check('cut short', raw[:len(raw) // 2])
check('no package at all', b'hello')
check('the real one under a newer name', raw, name='linux-virt-99.0.0-r0')

print('The kernel the build takes, from a server that this test plays')
KEYS = {}


def sign(data, who):
    """Puts a signature in front, the way Alpine does."""
    if who not in KEYS:
        KEYS[who] = subprocess.run(['openssl', 'genrsa', '2048'], capture_output=True, check=True).stdout
    with tempfile.NamedTemporaryFile() as k:
        k.write(KEYS[who])
        k.flush()
        mark = subprocess.run(['openssl', 'dgst', '-sha256', '-sign', k.name], input=data, capture_output=True, check=True).stdout
    return tar([('.SIGN.RSA256.alpine.rsa.pub', mark)]) + data


def linux(version, who='alpine'):
    inside = tar([('boot/vmlinuz-virt', version.encode() * 999)])
    return sign(tar([('.PKGINFO', b'pkgname = linux-virt\npkgver = %s\ndatahash = %s\n' % (version.encode(), hashlib.sha256(inside).hexdigest().encode()))]), who) + inside


def offers(version, who='alpine', **files):
    """A server whose list says that this is the newest, and the package itself."""
    names = {'APKINDEX.tar.gz': sign(tar([('APKINDEX', b'P:busybox\nV:1.0-r0\n\nP:linux-virt\nV:%s\n\n' % version.encode())]), who), 'linux-virt-%s.apk' % version: linux(version)}
    return {**names, **{('linux-virt-%s.apk' % version): v for v in files.values()}}


# Stands in for curl: what lies in the folder is on the server, and nothing else is. Everything has to be asked for with https.
CURL = '''#!/bin/sh
last=; safe=; for a; do case "$last" in -o) out=$a;; --proto) [ "$a" = =https ] && safe=yes;; esac; last=$a; done
echo "${last##*/}" >> "$FOLDER/asked"
case "$safe $last" in "yes https://"*) ;; *) exit 99;; esac
[ -f "$FOLDER/server/${last##*/}" ] || { echo "curl: (56) The requested URL returned error: 404" >&2; exit 56; }
cp "$FOLDER/server/${last##*/}" "$out"
'''


def takes(what, want, server, here=(), newest=False, floor='7.3.11-r0', asks=None, base=None):
    """Runs build/fetch.sh. `want` is the kernel it should end with, or None when it should refuse and leave everything as it was."""
    with tempfile.TemporaryDirectory() as d:
        for n in 'build', 'image', 'server', 'cache', 'bin':
            os.mkdir(d + '/' + n)
        shutil.copy(HERE + '/../build/fetch.sh', d + '/build')
        shutil.copy(HERE + '/../image/osimage.py', d + '/image')
        if 'alpine' not in KEYS:
            sign(b'', 'alpine')
        public = subprocess.run(['openssl', 'rsa', '-pubout'], input=KEYS['alpine'], capture_output=True, check=True).stdout
        root = tar([('etc/apk/keys/alpine.rsa.pub', public)])
        pins = '# base alpine-minirootfs\n%s alpine-minirootfs-1.tar.gz https://test/a\nnot-older-than linux-virt-%s.apk https://test/b\n' % (hashlib.sha256(root).hexdigest(), floor)
        for path, data in [('build/pins', pins.encode()), ('bin/curl', CURL.encode()), ('server/alpine-minirootfs-1.tar.gz', base or root), ('asked', b'')] \
                + [('server/' + n, v) for n, v in server.items()] + [('cache/linux-virt-%s.apk' % v, x) for v, x in here]:
            with open(d + '/' + path, 'wb') as f:
                f.write(data)
        if here:
            shutil.copy(d + '/server/alpine-minirootfs-1.tar.gz', d + '/cache')
        os.chmod(d + '/bin/curl', 0o755)
        r = subprocess.run(['sh', d + '/build/fetch.sh', d + '/cache'] + ['newest'] * newest, capture_output=True, text=True, env={**os.environ, 'PATH': d + '/bin:' + os.environ['PATH'], 'FOLDER': d})
        left = sorted(n for n in os.listdir(d + '/cache') if n.startswith('linux-virt') and n.endswith('.apk'))
        with open(d + '/cache/' + left[-1] if left else os.devnull, 'rb') as f:
            whole = f.read() in (server.get((left or [''])[-1]), twelve[1])
        with open(d + '/asked') as f:
            asked = f.read().split()
        with open(d + '/build/pins') as f:
            same = f.read() == pins
    said = r.stderr.strip().split('\n')[-1].replace('build: ', '')
    if want:
        ok = r.returncode == 0 and left == ['linux-virt-%s.apk' % want] and whole and r.stdout.split('\n')[1].endswith('/cache/' + left[0])
    else:
        ok = r.returncode != 0 and left == ['linux-virt-%s.apk' % v for v, _ in here] and said != ''
    ok = ok and same and 'Traceback' not in r.stderr and (asks is None or asked == asks)
    say(what, ok, (said if want is None else '') if ok else 'left %s, %s, asked for %s, said: %s' % (left, 'whole' if whole else 'not whole', asked, r.stderr.strip()))


twelve = ('7.3.12-r0', linux('7.3.12-r0'))
takes('a first build takes the newest', '7.3.12-r0', offers('7.3.12-r0'))
takes('the next one keeps it and asks nobody', '7.3.12-r0', offers('7.3.13-r0'), [twelve], asks=[])
takes('an update takes the newer one, and the old one goes', '7.3.13-r0', offers('7.3.13-r0'), [twelve], newest=True)
takes('it knows that ten comes after nine', '7.3.10-r0', offers('7.3.10-r0'), [('7.3.9-r0', linux('7.3.9-r0'))], newest=True, floor='7.3.8-r0')
takes('an update without anything newer fetches only the list', '7.3.12-r0', offers('7.3.12-r0'), [twelve], newest=True, asks=['APKINDEX.tar.gz'])
takes('when ciferOS asks for a newer one, a plain build gets it', '7.3.13-r0', offers('7.3.13-r0'), [twelve], floor='7.3.13-r0')
takes('a damaged one is fetched again', '7.3.12-r0', offers('7.3.12-r0'), [('7.3.12-r0', twelve[1][:-40])])
takes('one older than the one that is here', None, offers('7.3.11-r0'), [twelve], newest=True)
takes('one older than ciferOS asks for', None, offers('7.3.10-r0'))
takes('an old one under a new name', None, offers('7.3.13-r0', package=linux('7.3.9-r0')), [twelve], newest=True)
takes('a list signed by a stranger', None, offers('7.3.13-r0', 'stranger'), [twelve], newest=True)
takes('a kernel signed by a stranger', None, offers('7.3.13-r0', package=linux('7.3.13-r0', 'stranger')), [twelve], newest=True)
takes('no server at all, and the old one stays', None, {}, [twelve], newest=True)
takes('another base system', None, offers('7.3.12-r0'), base=tar([('etc/apk/keys/alpine.rsa.pub', b'mine')]))
print('\n%d checks passed' % len(results) if all(results) else '\n%d of %d checks FAILED' % (results.count(False), len(results)))
sys.exit(0 if all(results) else 1)
