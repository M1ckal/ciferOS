#!/usr/bin/env python3
"""Can a changed Alpine package pass for a real one?   tests/signed.py <build/cache>"""
import gzip
import io
import os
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
results = []


def check(what, data, fine=False):
    with tempfile.NamedTemporaryFile() as f:
        f.write(data)
        f.flush()
        r = subprocess.run([sys.executable, HERE + '/../image/osimage.py', 'signed', f.name, '--base', BASE], capture_output=True, text=True)
    ok = (r.returncode == 0) == fine and 'Traceback' not in r.stderr
    results.append(ok)
    print(('  ok    ' if ok else '  FAIL  ') + what + ('' if fine else '  (%s)' % r.stderr.strip().split(': ')[-1]))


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
print('\n%d checks passed' % len(results) if all(results) else '\n%d of %d checks FAILED' % (results.count(False), len(results)))
sys.exit(0 if all(results) else 1)
