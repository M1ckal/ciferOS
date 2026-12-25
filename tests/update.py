#!/usr/bin/env python3
"""Does ./build.sh update bring everything, and does every step run when it has to?   tests/update.py [another build.sh]

The script is the real one. A folder plays GitHub, and small scripts play the compiler and the build machine. Whatever they
make is a line of text that says what it was made from, so the finished app can be read."""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = sys.argv[1] if len(sys.argv) > 1 else HERE + '/../build.sh'
results = []

FETCH = '''#!/bin/sh
echo "downloads${2:+, $2}" >> "$FOLDER/ran"; cp "$FOLDER/mirror/base" "$FOLDER/mirror/linux" "$1"; echo "$1/base"; echo "$1/linux"
'''
SWIFT = '''#!/bin/sh
mkdir -p app/.build/release; cp "$FOLDER/machine" app/.build/release/ciferctl
'''
APP = '''#!/bin/sh
A=$2/ciferOS.app; rm -rf "$A"; mkdir -p "$A"; cp "$1"/*.* "$1/kernel" "$1/day" itself "$A"
'''
IMAGE = '''import sys
a = sys.argv
to, of = (a[3], [a[2]]) if a[1] == 'kernel' else (a[2], [a[a.index('--base') + 1], a[a.index('--modules') + 1]])
print(' and '.join(open(p).read().strip() for p in of), file=open(to, 'w'))
'''
MACHINE = '''#!/bin/sh
for a; do case "$a" in *cifer.step=*) step=${a##*=};; out=*) out=${a#out=};; esac; last=$a; done
echo "$step" >> "$FOLDER/ran"
case "$step" in
gateway/build.sh) cp "$FOLDER/mirror/alpine" "$out/gateway-root.tar.gz";;
desktop/base.sh) cp "$FOLDER/mirror/debian" "$out/desktop-packages.txt"; cp "$FOLDER/mirror/debian" "$out/desktop-base.squashfs";;
desktop/skin.sh) mkdir -p "$out/fonts"; echo a > "$out/fonts/a.ttf"; echo "copies from $(cat "$last")" > "$out/cifer.squashfs";;
esac
echo 0 > "$out/.status"
'''
ALPINE, DEBIAN, SKIN = 'gateway/build.sh', 'desktop/base.sh', 'desktop/skin.sh'


def say(what, ok, why=''):
    results.append(ok)
    print(('  ok    ' if ok else '  FAIL  ') + what + ('  (%s)' % why if why else ''))


def put(path, text, program=False):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        f.write(text)
    if program:
        os.chmod(path, 0o755)


def read(path):
    with open(path) as f:
        return f.read()


class Mac:
    """A folder with GitHub, the package mirrors, and one copy of ciferOS."""
    def __init__(self, d):
        self.d, self.hub, self.copy = d, d + '/github', d + '/ciferOS'
        self.env = {'PATH': d + '/bin:' + os.environ['PATH'], 'HOME': d, 'FOLDER': d, 'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_NOSYSTEM': '1',
                    **{'GIT_%s_%s' % (a, b): 'test@test' for a in ('AUTHOR', 'COMMITTER') for b in ('NAME', 'EMAIL')}}
        put(d + '/bin/codesign', '#!/bin/sh\n', True)
        put(d + '/machine', MACHINE, True)
        for n in 'base', 'linux', 'alpine', 'debian':
            self.mirror(n, 1)
        for n, x in ('build/fetch.sh', FETCH), ('build/swift.sh', SWIFT), ('build/app.sh', APP), ('image/osimage.py', IMAGE), ('itself', 'ciferOS 1\n'), ('app/ciferOS.entitlements', ''):
            put(self.hub + '/' + n, x)
        for n in ('builder/root/init', 'gateway/build.sh', 'gateway/root/etc/cifer/modules', 'desktop/base.sh', 'desktop/skin.sh', 'desktop/boot/modules',
                  # The same inside, so they are sorted by name. Languages do not agree which of these comes first.
                  'desktop/root/max-active.svg', 'desktop/root/max_hover-active.svg'):
            put(self.hub + '/image/' + n, 'x\n')
        put(self.hub + '/.gitignore', read(HERE + '/../.gitignore'))
        shutil.copy(SCRIPT, self.hub + '/build.sh')
        self.git(self.hub, 'init', '-q', '-b', 'main')
        self.publish('The first one')
        self.git(d, 'clone', '-q', self.hub, self.copy)

    def git(self, where, *what):
        return subprocess.run(['git', '-C', where, *what], env=self.env, capture_output=True, text=True, check=True).stdout.strip()

    def publish(self, title, where=None, **files):
        for n, x in files.items():
            put((where or self.hub) + '/' + n, x)
        self.git(where or self.hub, 'add', '-A')
        self.git(where or self.hub, 'commit', '-q', '-m', title)

    def mirror(self, name, version):
        put(self.d + '/mirror/' + name, '%s %d\n' % (name, version))

    def build(self, *what, language='C'):
        """What it said, and which steps ran."""
        put(self.d + '/ran', '')
        r = subprocess.run(['sh', self.copy + '/build.sh', *what], env={**self.env, 'LC_ALL': language}, capture_output=True, text=True, cwd=self.d)
        self.code, self.said = r.returncode, r.stdout + r.stderr
        return read(self.d + '/ran').split('\n')[:-1]

    def has(self, part):
        return read(self.copy + '/build/out/ciferOS.app/' + part).strip()

    def state(self):
        """Every file of the copy, but not what git notes for itself."""
        return {p + '/' + n: read(p + '/' + n) for p, _, names in os.walk(self.copy) if '/.git' not in p for n in names}


def mac(test):
    before = len(results)
    d = tempfile.mkdtemp(prefix='ciferos-update-')
    try:
        m = Mac(os.path.realpath(d))
        test(m, m.build())
        if not all(results[before:]):
            print('        the last run said: ' + m.said.strip().replace('\n', '\n        '))
    finally:
        shutil.rmtree(d, ignore_errors=True)        # git may still be tidying up in there, and that is no reason to fail


def refuses(m, what, reason):
    """It has to stop before anything happens, and to say why and what still works."""
    before, head = m.state(), m.git(m.copy, 'rev-parse', 'HEAD') if os.path.exists(m.copy + '/.git') else ''
    ran = m.build('update')
    same = m.state() == before and (not head or m.git(m.copy, 'rev-parse', 'HEAD') == head)
    say(what, m.code != 0 and ran == [] and same and reason in m.said and './build.sh packages' in m.said.split('\n')[-2], '' if same else 'it changed something')


print('Which steps run')


def steps(m, first):
    say('a first build runs them all', m.code == 0 and first == ['downloads', ALPINE, DEBIAN, SKIN] and m.has('cifer.squashfs') == 'copies from debian 1', ', '.join(first))
    ran = m.build()
    say('the next one runs none', m.code == 0 and ran == ['downloads'], ', '.join(ran))
    ran = m.build(language='en_US.UTF-8')
    say('nor does one from a Terminal in another language', m.code == 0 and ran == ['downloads'], ', '.join(ran))


def newer(m, first):
    ran = m.build('update')
    say('an update with nothing new says so', m.code == 0 and 'nothing new' in m.said and m.has('itself') == 'ciferOS 1', ', '.join(ran))
    m.publish('Not asked for yet', itself='ciferOS 2\n')
    for n in 'alpine', 'debian':
        m.mirror(n, 2)
    ran = m.build()
    say('a plain build keeps what it has', m.code == 0 and (m.has('itself'), m.has('gateway.img'), m.has('debian.squashfs')) == ('ciferOS 1', 'alpine 1 and linux 1', 'debian 1'), ', '.join(ran))
    m.mirror('linux', 2)
    put(m.copy + '/build/work/parts/day', '2026-01-01\n')
    ran = m.build('update')
    say('an update brings the newest Linux, Tor and browser', m.code == 0 and ran[:3] == ['downloads, newest', ALPINE, DEBIAN]
        and (m.has('kernel'), m.has('gateway.img'), m.has('debian.squashfs')) == ('linux 2', 'alpine 2 and linux 2', 'debian 2'), ', '.join(ran))
    say('and makes the layer above Debian again, which holds copies of its programs', m.has('cifer.squashfs') == 'copies from debian 2', m.has('cifer.squashfs'))
    say('and the app counts its age from today', m.has('day') > '2026-01-01', m.has('day'))


def itself(m, first):
    m.publish('A door for files', itself='ciferOS 2\n', **{'build.sh': read(m.hub + '/build.sh') + '\necho "the new script did: $1"\n'})
    m.publish('A kinder goodbye', itself='ciferOS 3\n')
    m.build('update')
    say('an update brings the newest ciferOS', m.code == 0 and m.has('itself') == 'ciferOS 3' and m.git(m.copy, 'rev-parse', 'HEAD') == m.git(m.hub, 'rev-parse', 'HEAD'), m.has('itself'))
    say('and says what is new', 'new: A door for files' in m.said and 'new: A kinder goodbye' in m.said and 'The first one' not in m.said)
    say('and the new script does the rest, once', m.said.count('the new script did: packages') == 1)


def packages(m, first):
    m.publish('A door for files', itself='ciferOS 2\n')
    m.mirror('debian', 2)
    m.build('packages')
    say('packages renews the rest and leaves ciferOS itself alone', m.code == 0 and (m.has('itself'), m.has('debian.squashfs'), m.has('cifer.squashfs')) == ('ciferOS 1', 'debian 2', 'copies from debian 2'))


def mine(m, first):
    m.publish('A door for files', itself='ciferOS 2\n')
    put(m.copy + '/LICENSE', 'a file of my own\n')
    put(m.copy + '/image/desktop/root/max-active.svg', 'my own change\n')
    m.build('update')
    say('changes of your own that are not in the way stay', m.code == 0 and m.has('itself') == 'ciferOS 2' and read(m.copy + '/image/desktop/root/max-active.svg') == 'my own change\n' and os.path.exists(m.copy + '/LICENSE'))


for t in steps, newer, itself, packages, mine:
    mac(t)

print('When git cannot bring the newest ciferOS')


def changed(m, first):
    m.publish('A door for files', itself='ciferOS 2\n')
    put(m.copy + '/itself', 'my own change\n')
    refuses(m, 'you changed a file that is new as well', 'would be overwritten')
    m.mirror('debian', 2)
    m.build('packages')
    say('and what it names instead works', m.code == 0 and (m.has('itself'), m.has('debian.squashfs')) == ('my own change', 'debian 2'))


def apart(m, first):
    m.publish('A door for files', itself='ciferOS 2\n')
    m.publish('Mine', where=m.copy, mine='mine\n')
    refuses(m, 'you have commits of your own beside the new ones', 'fast-forward')


def gone(m, first):
    os.rename(m.hub, m.hub + '-gone')
    refuses(m, 'GitHub does not answer', 'github')


def nowhere(m, first):
    m.git(m.copy, 'checkout', '-q', '--detach')
    refuses(m, 'you are on no branch', 'branch')


def unpacked(m, first):
    # A copy that was downloaded as a ZIP file, inside a folder that git looks after. That one is somebody else's.
    shutil.rmtree(m.copy + '/.git')
    m.git(m.d, 'init', '-q', '-b', 'main')
    refuses(m, 'the folder was not made with git clone', 'git clone')


for t in changed, apart, gone, nowhere, unpacked:
    mac(t)

print('\n%d checks passed' % len(results) if all(results) else '\n%d of %d checks FAILED' % (results.count(False), len(results)))
sys.exit(0 if all(results) else 1)
