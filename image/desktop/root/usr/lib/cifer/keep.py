#!/usr/bin/python3 -I
"""What survives when the desktop is switched off, and nothing else.

A kept session is data, never startup code. The list below is applied twice: when the session
is packed, and again when a fresh desktop unpacks it. If an app was broken into, it cannot
hide a program, a setting, an extension or a trusted certificate in the session and wait
for the next start.
"""
import io
import json
import os
import pathlib
import re
import shutil
import sqlite3
import subprocess
import sys
import tarfile
import tempfile

HOME = pathlib.Path.home()
VAULT = HOME / 'Vault'
PROFILE = HOME / '.mozilla/firefox/cifer'
DRAFTS = HOME / '.local/share/org.gnome.TextEditor/drafts'
TABS = 'sessionstore.jsonlz4'
LIMIT = 4 << 30

BROWSER = {  # what the person can tick, and the Firefox files behind it
    'files': [],
    # Not the certificates (cert9.db) and not what sites were allowed to do (permissions.sqlite):
    # something planted there would come back every time.
    'signins': [r'cookies\.sqlite', r'webappsstore\.sqlite', r'key4\.db', r'logins\.json', r'storage/default/[^/]+/.+'],
    'bookmarks': [r'places\.sqlite'],
    'tabs': [re.escape(TABS)],
}
NEVER = re.compile(r'(^|/)(cache|\.\.?)(/|$)|^storage/default/(moz-extension|about|chrome|file|indexeddb)')


def allowed(name, what):
    """`name` is a path in the archive: Vault/... or browser/..."""
    if name.startswith('Vault/'):
        return 'files' in what and '..' not in name.split('/')
    if name.startswith('browser/'):
        rest = name[8:]
        return not NEVER.search(rest) and any(re.fullmatch(p, rest) for k in what for p in BROWSER.get(k, ()))
    return False


def browser_pids():
    found = []
    for p in pathlib.Path('/proc').glob('[0-9]*'):
        try:
            argv = (p / 'cmdline').read_bytes().split(b'\0')
        except OSError:
            continue
        if b'firefox-esr' in argv[0] and b'-contentproc' not in argv:
            found.append(int(p.name))
    return found


def fresh_profile():
    PROFILE.mkdir(parents=True, exist_ok=True, mode=0o700)
    (PROFILE / 'chrome').mkdir(exist_ok=True)
    for name in ('userChrome.css', 'userContent.css'):
        link = PROFILE / 'chrome' / name
        if not link.exists():
            link.symlink_to('/usr/share/cifer/browser/' + name)


def files():
    for base, dirs, names in os.walk(VAULT):
        dirs[:] = [d for d in dirs if not os.path.islink(os.path.join(base, d))]
        for n in names:
            p = pathlib.Path(base, n)
            if p.is_file() and not p.is_symlink():
                yield p


def loose():
    """Files a person can see outside the Vault folder: downloads, a password safe saved next to it."""
    for base, dirs, names in os.walk(HOME):
        dirs[:] = [d for d in dirs if d[0] != '.' and not os.path.islink(os.path.join(base, d)) and pathlib.Path(base, d) != VAULT]
        for n in names:
            p = pathlib.Path(base, n)
            if n[0] != '.' and not n.endswith('.part') and p.is_file() and not p.is_symlink():
                yield p


def notes():
    """Text that was typed and never saved. The editor writes it down every three seconds, so nobody has to lose it."""
    for p in sorted(DRAFTS.iterdir()) if DRAFTS.is_dir() else []:
        if p.is_symlink() or not p.is_file() or p.stat().st_size > 64 << 20:
            continue
        text = p.read_bytes()
        words = re.sub(r'[^\w ,-]+', ' ', text[:400].decode('utf-8', 'ignore').strip().split('\n')[0]).split()
        while len(' '.join(words)) > 48:
            words.pop()
        if text.strip():
            yield 'Unsaved notes/%s.txt' % (' '.join(words) or 'Note'), text, p.stat().st_mtime


def free(name, taken):
    """This name, or the same with a number when another file has it."""
    p, n, new = pathlib.PurePosixPath(name), 1, name
    while new in taken:
        n += 1
        new = str(p.with_name('%s %d%s' % (p.stem, n, p.suffix)))
    taken.add(new)
    return new


def offers():
    """What could be saved on the Mac: every file a person can see, the newest first. Each with its size."""
    seen = []
    for p in (*files(), *loose()):
        try:
            if not p.name.endswith('.part') and not any(part[0] == '.' for part in p.relative_to(HOME).parts):
                s = p.stat()
                seen.append((s.st_mtime, s.st_size, p))
        except OSError:  # gone since a moment ago
            pass
    return [(p, size) for _, size, p in sorted(seen, reverse=True)[:1000]]


def room():
    """How big a file may still come in. Everything here lies in memory, and the apps need some of that too."""
    disk = os.statvfs(HOME)
    memory = int(re.search(r'MemAvailable:\s+(\d+)', pathlib.Path('/proc/meminfo').read_text()).group(1)) << 10
    return min(disk.f_bavail * disk.f_frsize, memory - (400 << 20))


def summary():
    kept = [p.stat().st_size for p in files()]
    others = [p.stat().st_size for p in loose()]
    signins = 0
    db = PROFILE / 'cookies.sqlite'
    if db.exists():
        try:
            with sqlite3.connect('file:%s?mode=ro' % db, uri=True, timeout=1) as c:
                signins = c.execute('select count(distinct host) from moz_cookies').fetchone()[0]
        except sqlite3.Error:
            pass
    return {'files': len(kept), 'bytes': sum(kept), 'notes': sum(1 for _ in notes()), 'loose': len(others), 'looseBytes': sum(others),
            'sites': signins, 'browser': bool(browser_pids())}


def forget_history(db):
    """Firefox keeps bookmarks and history in one file. Only the bookmarks were asked for."""
    have = {r[0] for r in db.execute("select name from sqlite_master where type='table'")}
    for t in ('moz_historyvisits', 'moz_inputhistory', 'moz_annos', 'moz_places_metadata', 'moz_places_metadata_search_queries',
              'moz_previews_tombstones', 'moz_bookmarks_deleted', 'moz_newtab_story_click', 'moz_newtab_story_impression'):
        if t in have:
            db.execute('delete from ' + t)
    db.execute('delete from moz_places where id not in (select fk from moz_bookmarks where fk is not null)')
    db.execute('update moz_places set visit_count = 0, last_visit_date = null, typed = 0, frecency = -1')
    if 'moz_origins' in have:
        db.execute('delete from moz_origins where id not in (select origin_id from moz_places where origin_id is not null)')
    db.commit()
    db.execute('vacuum')  # deleted rows stay in the file until it is written anew


def unpack_tabs(raw):
    """Firefox's tab file: a name, a length, then one LZ4 block."""
    if raw[:8] != b'mozLz40\0':
        raise ValueError('not a tab file')
    size, src, out, i = int.from_bytes(raw[8:12], 'little'), raw[12:], bytearray(), 0
    if size > 256 << 20:
        raise ValueError('too large')

    def length(n, i):
        if n == 15:
            while True:
                n += src[i]
                i += 1
                if src[i - 1] != 255:
                    break
        return n, i
    while i < len(src):
        token = src[i]
        n, i = length(token >> 4, i + 1)
        out += src[i:i + n]
        i += n
        if i >= len(src):
            break
        back = src[i] | src[i + 1] << 8
        n, i = length(token & 15, i + 2)
        at, end = len(out) - back, len(out) + n + 4
        if at < 0 or not back or end > size:
            raise ValueError('damaged tab file')
        while len(out) < end:  # a copy may overlap itself
            out += out[at:at + end - len(out)]
    if len(out) != size:
        raise ValueError('damaged tab file')
    return json.loads(out)


def pack_tabs(state):
    """The same format, uncompressed inside: one run of plain bytes. The whole session is compressed later."""
    data = json.dumps(state, separators=(',', ':')).encode()
    n, head = len(data), bytearray()
    if n < 15:
        head.append(n << 4)
    else:
        head.append(0xf0)
        n -= 15
        head += b'\xff' * (n // 255) + bytes([n % 255])
    return b'mozLz40\0' + len(data).to_bytes(4, 'little') + bytes(head) + data


def open_tabs(raw, what, running):
    """The tabs that are open, each with its way back, and the sign-ins that end with the browser: Firefox keeps both in one file.
    It also remembers what was closed. That is history, and stays behind. Without the sign-ins nothing goes along that signs
    anyone in: no cookies, no typed text, no page storage."""
    s = unpack_tabs(raw)
    windows = s.get('windows', []) if 'tabs' in what else []
    if running:  # a window that was closed last still stands among the open ones, in case the person is about to quit
        windows = [w for w in windows if 'closedAt' not in w]
    windows = s['windows'] = windows or [{'tabs': []}]
    s['selectedWindow'] = min(s.get('selectedWindow', 1), len(windows))
    for part, closed in [(s, ('_closedWindows', 'savedGroups'))] + [(w, ('_closedTabs', 'closedGroups')) for w in windows]:
        part.update({k: [] for k in closed if k in part})
    if 'signins' not in what:
        s.pop('cookies', None)
        for w in windows:
            w.pop('cookies', None)
            for t in w.get('tabs', []):
                for k in ('formdata', 'storage', 'userTypedValue'):
                    t.pop(k, None)
                for e in t.get('entries', []):
                    e.pop('postdata_b64', None)
    return pack_tabs(s)


def frozen(path):
    """A database another program is using, copied at one moment in time."""
    with tempfile.NamedTemporaryFile(dir='/tmp') as t:
        a = sqlite3.connect('file:%s?mode=ro' % path, uri=True, timeout=5)
        b = sqlite3.connect(t.name)
        try:
            a.backup(b)
            b.execute('pragma journal_mode=delete')
            if path.name == 'places.sqlite':
                forget_history(b)
        finally:
            a.close()
            b.close()
        return pathlib.Path(t.name).read_bytes()


def pack(what, out):
    z = subprocess.Popen(['zstd', '-q', '-6', '-T0', '-c'], stdin=subprocess.PIPE, stdout=out)
    with tarfile.open(fileobj=z.stdin, mode='w|', format=tarfile.PAX_FORMAT) as t:
        def add(name, data=None, path=None, mtime=0):
            i = tarfile.TarInfo(name)
            i.mode, i.mtime = 0o600, int(mtime)
            if path:
                with open(path, 'rb') as f:
                    i.size = os.fstat(f.fileno()).st_size
                    t.addfile(i, f)
            else:
                i.size = len(data)
                t.addfile(i, io.BytesIO(data))

        add('about.json', json.dumps({'session': 1, 'what': sorted(what)}).encode())
        if 'files' in what:
            taken = set()
            for p in sorted(files()):
                add('Vault/' + free(str(p.relative_to(VAULT)), taken), path=p, mtime=p.stat().st_mtime)
            for p in sorted(loose()) if 'loose' in what else []:
                add('Vault/' + free(str(p.relative_to(HOME)), taken), path=p, mtime=p.stat().st_mtime)
            for name, text, when in notes():
                add('Vault/' + free(name, taken), text, mtime=when)
        if PROFILE.exists():
            for p in sorted(PROFILE.rglob('*')):
                rest = str(p.relative_to(PROFILE))
                if rest == TABS or p.is_symlink() or not p.is_file() or not allowed('browser/' + rest, what):
                    continue
                try:
                    if p.suffix in ('.sqlite', '.db'):
                        add('browser/' + rest, frozen(p))
                    else:
                        add('browser/' + rest, path=p)
                except (sqlite3.Error, OSError):
                    pass
            # While Firefox runs, the tabs of a moment ago are in its recovery file.
            live = PROFILE / 'sessionstore-backups/recovery.jsonlz4'
            running = bool(browser_pids()) and live.exists()
            tabs = live if running else PROFILE / TABS
            if what & {'tabs', 'signins'} and tabs.exists():
                try:
                    few = open_tabs(tabs.read_bytes(), what, running)
                except Exception:  # noqa: BLE001  tabs that cannot be read must not cost the rest
                    pass
                else:
                    add('browser/' + TABS, few)
    z.stdin.close()
    if z.wait():
        sys.exit(1)


def unpack(source):
    z = subprocess.Popen(['zstd', '-q', '-d', '-c'], stdin=source, stdout=subprocess.PIPE)
    shutil.rmtree(PROFILE, ignore_errors=True)
    fresh_profile()
    count = total = refused = 0
    with tarfile.open(fileobj=z.stdout, mode='r|') as t:
        for i in t:
            if i.name == 'about.json':
                continue
            if not i.isreg() or i.name.startswith('/') or not allowed(i.name, BROWSER):
                refused += 1
                continue
            total += i.size
            if total > LIMIT:
                sys.exit('too large')
            root, rest = (VAULT, i.name[6:]) if i.name.startswith('Vault/') else (PROFILE, i.name[8:])
            to = root / rest
            to.parent.mkdir(parents=True, exist_ok=True)
            with open(to, 'wb') as f:
                shutil.copyfileobj(t.extractfile(i), f, 1 << 20)
            os.chmod(to, 0o600)
            os.utime(to, (i.mtime, i.mtime))
            count += 1
    if z.wait():
        sys.exit(1)
    tabs = (PROFILE / TABS).exists()
    if tabs:
        (PROFILE / 'reopen').touch()  # read by the browser's settings: open the tabs again
    print(json.dumps({'ok': True, 'files': count, 'bytes': total, 'refused': refused, 'tabs': tabs}))


if __name__ == '__main__':
    if sys.argv[1:2] == ['pack']:
        pack({w for w in sys.argv[2:] if w in BROWSER or w == 'loose'}, sys.stdout.buffer)
    elif sys.argv[1:2] == ['unpack']:
        unpack(sys.stdin.buffer)
