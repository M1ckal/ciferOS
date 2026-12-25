#!/usr/bin/python3 -I
"""What survives when the desktop is switched off, and nothing else.

A kept session is data, never startup code. The list below is applied twice: when the session
is packed, and again when a fresh desktop unpacks it. If an app was broken into, it cannot
hide a program, a setting, an extension or a trusted certificate in the session and wait
for the next start.
"""
import errno
import io
import itertools
import json
import os
import pathlib
import re
import shutil
import sqlite3
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.parse

sys.path.insert(0, '/usr/lib/cifer')
import office  # noqa: E402  the box that Writer and Calc run in

HOME = pathlib.Path.home()
VAULT = HOME / 'Vault'
PROFILE = HOME / '.mozilla/firefox/cifer'
DRAFTS = HOME / '.local/share/org.gnome.TextEditor/drafts'
TABS = 'sessionstore.jsonlz4'
LIMIT = 4 << 30
SILENT = 3          # how this ends when something in Writer or Calc is not saved and cannot be copied
HUGE = 4            # and when no fresh desktop could take in what is kept
FULL = 5            # and when only this one cannot, because of what is in it already
LONG = 6            # and when a folder has a longer path than can be opened. Which one goes to the error output
FREE = b'\x50\x2a\x4d\x18\0\0\0\0'      # an empty frame that zstd skips. It says: whoever types can go on

BROWSER = {  # what the person can tick, and the Firefox files behind it
    'files': [],
    # Not the certificates (cert9.db) and not what sites were allowed to do (permissions.sqlite):
    # something planted there would come back every time.
    'signins': [r'cookies\.sqlite', r'webappsstore\.sqlite', r'key4\.db', r'logins\.json', r'storage/default/[^/]+/.+'],
    'bookmarks': [r'places\.sqlite'],
    'tabs': [re.escape(TABS)],
}
# Not what a database still had to write down either. frozen() puts that in, and a leftover next to it would be put in again.
NEVER = re.compile(r'(^|/)(cache|\.\.?)(/|$)|^storage/default/(moz-extension|about|chrome|file|indexeddb)|-(wal|shm|journal)$')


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


def fresh_profile(where=PROFILE):
    where.mkdir(parents=True, exist_ok=True, mode=0o700)
    (where / 'chrome').mkdir(exist_ok=True)
    for name in ('userChrome.css', 'userContent.css'):
        link = where / 'chrome' / name
        if not link.exists():
            link.symlink_to('/usr/share/cifer/browser/' + name)


def walk(top):
    """Every folder in there. One that is shut is opened first, because what lies in it would be left out without a word.
    An archive can bring such a folder along, and Writer and Calc could shut the Vault folder itself."""
    def ajar(folder):
        try:
            fd = os.open(folder, os.O_PATH | os.O_NOFOLLOW | os.O_DIRECTORY)
        except OSError:
            return
        if os.fstat(fd).st_mode & 0o700 != 0o700:
            os.chmod('/proc/self/fd/%d' % fd, 0o700)
        os.close(fd)

    def fail(e):
        if not isinstance(e, (FileNotFoundError, NotADirectoryError)):      # gone since a moment ago
            raise e
    ajar(top)
    for base, dirs, names in os.walk(top, onerror=fail):
        yield base, dirs, names
        for d in dirs:
            ajar(os.path.join(base, d))


def files():
    for base, dirs, names in walk(VAULT):
        dirs[:] = [d for d in dirs if not os.path.islink(os.path.join(base, d))]
        for n in names:
            p = pathlib.Path(base, n)
            if p.is_file() and not p.is_symlink():
                yield p


def held(path):
    """The file that was listed, open for reading. Writer and Calc can write into the Vault folder, and if they are broken into,
    a link to something they cannot see themselves may lie there by now, or a pipe that never ends."""
    try:
        fd = os.open(path, os.O_PATH | os.O_NOFOLLOW)
    except OSError as e:
        raise FileNotFoundError(path) from e
    try:
        me = '/proc/self/fd/%d' % fd
        mode = os.fstat(fd).st_mode
        if not stat.S_ISREG(mode) or os.readlink(os.fsencode(me)) != os.fsencode(path):
            raise FileNotFoundError(path)
        if not mode & stat.S_IRUSR:
            os.chmod(me, 0o600)
        return open(me, 'rb')
    finally:
        os.close(fd)


class Whole:
    """As many bytes as were announced, also when the file gets shorter meanwhile."""
    def __init__(self, f):
        self.f = f

    def read(self, n):
        return self.f.read(n).ljust(n, b'\0')


def size(path):
    try:
        return path.stat().st_size
    except OSError:  # gone since a moment ago
        return 0


def pages(n):
    """The room that this many bytes take in memory."""
    return -(-n // 4096) * 4096


def loose():
    """Files a person can see outside the Vault folder: downloads, a password safe saved next to it."""
    for base, dirs, names in walk(HOME):
        dirs[:] = [d for d in dirs if d[0] != '.' and not os.path.islink(os.path.join(base, d)) and pathlib.Path(base, d) != VAULT]
        for n in names:
            p = pathlib.Path(base, n)
            if n[0] == '.' or n.endswith('.part') or not p.is_file() or p.is_symlink():
                continue
            # While Firefox loads film.mkv, that is empty, and the bytes are in film.x7Ki.mkv.part, or for other names x7Ki.mkv.part.
            if not size(p) and any(o.endswith(p.suffix + '.part') for o in names):
                continue
            yield p


def notes():
    """Text that was typed and never saved. The editor writes it down every three seconds, so nobody has to lose it."""
    for p in sorted(DRAFTS.iterdir()) if DRAFTS.is_dir() else []:
        if p.is_symlink() or not p.is_file() or p.stat().st_size > 64 << 20:
            continue
        text = p.read_bytes()
        if text.strip():
            yield 'Unsaved notes/%s.txt' % (called(text[:400].decode('utf-8', 'ignore')) or 'Note'), text, p.stat().st_mtime


def called(text):
    """A name for something that has none: how it begins."""
    words = re.sub(r'[^\w ,-]+', ' ', text.strip().split('\n')[0]).split()
    while len(' '.join(words)) > 48:
        words.pop()
    return ' '.join(words)


def documents(ready):
    """What is open in Writer and Calc and was not saved, or not since the last change. They write a copy of each, and go on."""
    for d, data in office.unsaved('keep', 40, ready):
        # The names come from a program that reads strangers' files.
        end = re.sub(r'[^.\w]', '', str(d['end']))[:12]
        name = re.sub(r'[/\0]', ' ', str(d['name'])).encode('utf-8', 'ignore')[:200].decode('utf-8', 'ignore').strip('. ')
        name = name or called(str(d['first'])[:400]) or ('Spreadsheet' if end in ('.xlsx', '.ods') else 'Document')
        yield 'Unsaved documents/' + name + end, data, time.time()


def open_documents():
    """How many of those there are. When nobody answers there is at least one, for all that is known."""
    try:
        return sum(office.unsaved('count', 8))
    except OSError:
        return 1


def free(name, taken):
    """This name, or the same with a number when another file has it."""
    p, n, new = pathlib.PurePosixPath(name), 1, name
    while new in taken:
        n += 1
        new = str(p.with_name('%s %d%s' % (p.stem, n, p.suffix)))
    taken.add(new)
    return new


def reachable(some):
    """As many of them as there are before a path that is too long. Whoever counts can do with that. Sealing cannot."""
    try:
        yield from some
    except OSError as e:
        if e.errno != errno.ENAMETOOLONG:
            raise


def offers():
    """What could be saved on the Mac: every file a person can see, the newest first. Each with its size."""
    seen = []
    for p in (*reachable(files()), *reachable(loose())):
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
    kept = [size(p) for p in reachable(files())]
    others = [size(p) for p in reachable(loose())]
    signins = 0
    db = PROFILE / 'cookies.sqlite'
    if db.exists():
        try:
            with sqlite3.connect('file:%s?mode=ro' % db, uri=True, timeout=1) as c:
                signins = c.execute('select count(distinct host) from moz_cookies').fetchone()[0]
        except sqlite3.Error:
            pass
    return {'files': len(kept), 'bytes': sum(kept), 'notes': sum(1 for _ in notes()), 'documents': open_documents(), 'loose': len(others), 'looseBytes': sum(others),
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


def still(path, there):
    """A database, open for reading, that nobody can change meanwhile or keep to themselves."""
    address = 'file:%s?mode=ro' % urllib.parse.quote(str(path))         # Firefox writes %28 into names, and SQLite reads it as (
    db = sqlite3.connect(address, uri=True, timeout=0.5)
    try:
        db.execute('begin')
        db.execute('select 1 from sqlite_master')
        return db
    except sqlite3.OperationalError:
        db.close()
    # Firefox locks what a web page stores for as long as the page works with it, and 10 seconds more. A mail page never stops.
    # So this takes the file and what is still to be written into it, both from the same moment.
    mine = pathlib.Path(there, 'still')
    for _ in range(50):
        before = path.stat()
        shutil.copyfile(path, mine)
        for end in ('-wal', '-journal'):
            try:
                shutil.copyfile(str(path) + end, str(mine) + end)
            except FileNotFoundError:
                pathlib.Path(str(mine) + end).unlink(missing_ok=True)
        after = path.stat()
        if (before.st_mtime_ns, before.st_size) == (after.st_mtime_ns, after.st_size):
            return sqlite3.connect(mine)
        time.sleep(0.05)
    raise RuntimeError('Firefox never lets go of %s' % path)


def frozen(path):
    """A database another program is using, copied at one moment in time."""
    with tempfile.TemporaryDirectory(dir='/tmp') as t:
        mine = pathlib.Path(t, 'frozen')
        a, b = still(path, t), sqlite3.connect(mine)
        try:
            a.backup(b)
            b.execute('pragma journal_mode=delete')
            if path.name == 'places.sqlite':
                forget_history(b)
        finally:
            a.close()
            b.close()
        return mine.read_bytes()


def listed(what):
    """The files to pack, and the folder that each name starts from."""
    try:
        return [(p, VAULT) for p in sorted(files())] + [(p, HOME) for p in sorted(loose()) if 'loose' in what] if 'files' in what else []
    except OSError as e:
        if e.errno != errno.ENAMETOOLONG:
            raise
        print('/'.join(pathlib.Path(e.filename).relative_to(HOME).parts[:3]), file=sys.stderr)
        sys.exit(LONG)


def pack(what, out):
    told = []

    def go_on():
        if not told:
            told.append(out.write(FREE))
            out.flush()
    try:
        late = list(documents(go_on)) if 'files' in what else []
    except (OSError, KeyError, TypeError, ValueError):
        sys.exit(SILENT)            # a session without them must not look like a whole one
    go_on()
    mine = listed(what)
    disk = os.statvfs(HOME)
    left = min(LIMIT, disk.f_blocks * disk.f_frsize - (128 << 20))          # with a little room to work in
    if sum(pages(size(p)) for p, _ in mine) + sum(pages(len(d)) for _, d, _ in late) > left:
        sys.exit(HUGE)              # a file with a hole in it takes no room here, but all of it when the session is opened
    z = subprocess.Popen(['zstd', '-q', '-6', '-T0', '-c'], stdin=subprocess.PIPE, stdout=out)
    with tarfile.open(fileobj=z.stdin, mode='w|', format=tarfile.PAX_FORMAT) as t:
        def fits(i):                # once more for what is really kept: a file can grow, and notes and the browser count as well
            nonlocal left
            left -= pages(i.size)
            if left < 0:
                sys.exit(HUGE)

        def add(name, data=None, file=None, mtime=0):
            i = tarfile.TarInfo(name)
            i.mode, i.mtime = 0o600, int(mtime)
            if file:
                with file:
                    s = os.fstat(file.fileno())
                    i.size, i.mtime = s.st_size, int(s.st_mtime)
                    fits(i)
                    t.addfile(i, Whole(file))
            else:
                i.size = len(data)
                fits(i)
                t.addfile(i, io.BytesIO(data))

        add('about.json', json.dumps({'session': 1, 'what': sorted(what)}).encode())
        if 'files' in what:
            taken = {'Unsaved notes', 'Unsaved documents'}      # a file of that name would stand in the way of the folder
            paths, packed = set(), set()
            for turn in range(4):       # what is moved or renamed meanwhile stood in the list under its old name
                for p, root in mine:
                    try:
                        f = held(p)
                    except FileNotFoundError:
                        continue
                    one = os.fstat(f.fileno())
                    if turn and (one.st_dev, one.st_ino) in packed:
                        f.close()
                        continue
                    paths.add(p)
                    packed.add((one.st_dev, one.st_ino))
                    add('Vault/' + free(str(p.relative_to(root)), taken), file=f)
                mine = [m for m in listed(what) if m[0] not in paths]
                if not mine:
                    break
            for name, text, when in (*notes(), *late):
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
                        add('browser/' + rest, file=held(p))
                except (sqlite3.Error, OSError):
                    pass
            # While Firefox runs, the tabs of a moment ago are in its recovery file. After a crash they are nowhere else.
            live, tabs = PROFILE / 'sessionstore-backups/recovery.jsonlz4', PROFILE / TABS
            running = live.exists() and (bool(browser_pids()) or not tabs.exists() or tabs.stat().st_mtime < live.stat().st_mtime)
            tabs = live if running else tabs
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


class Folder:
    """A folder in the Vault or the browser's profile, reached step by step and never through a link. A desktop that is already
    in use may have links in its Vault folder that somebody planted from inside the box, to write where they cannot."""
    fd = None

    def __init__(self, root, rest):
        self.fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        for d in filter(None, rest.split('/')):
            try:
                os.mkdir(d, 0o700, dir_fd=self.fd)
            except FileExistsError:
                pass
            down = os.open(d, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=self.fd)
            os.close(self.fd)
            self.fd = down

    def __del__(self):
        if self.fd is not None:
            os.close(self.fd)

    def put(self, name, data, mtime):
        f = open(os.open(name, os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600, dir_fd=self.fd), 'wb')
        try:
            if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
                raise FileExistsError(name)
            f.truncate()
            shutil.copyfileobj(data, f, 1 << 20)
            f.flush()
            os.fchmod(f.fileno(), 0o600)
            os.utime(f.fileno(), (min(mtime, 1 << 40),) * 2)        # some later dates stop everything
            f.close()
        except OSError as e:
            if e.errno == errno.ENOSPC:         # half a file must not look like a whole one
                os.unlink(name, dir_fd=self.fd)
            raise


def unpack(source):
    # The browser that is here stays until all of the other one has arrived.
    new = PROFILE.with_name('arriving')
    shutil.rmtree(new, ignore_errors=True)
    fresh_profile(new)
    try:
        answer = arrive(source, new)
        shutil.rmtree(PROFILE, ignore_errors=True)
        new.rename(PROFILE)
    finally:
        shutil.rmtree(new, ignore_errors=True)
    print(json.dumps(answer))


def arrive(source, profile):
    VAULT.mkdir(exist_ok=True)
    used = next(itertools.chain(reachable(files()), reachable(loose())), None)
    z = subprocess.Popen(['zstd', '-q', '-d', '-c'], stdin=source, stdout=subprocess.PIPE)
    count = total = refused = 0
    last = folder = None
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
            root, rest = (VAULT, i.name[6:]) if i.name.startswith('Vault/') else (profile, i.name[8:])
            where, _, name = rest.rpartition('/')
            try:
                try:
                    if last != (root, where):       # the next file is nearly always in the same
                        folder, last = Folder(root, where), (root, where)
                    folder.put(name, t.extractfile(i), i.mtime)
                except OSError as e:    # something else has its place, or the name is too long. That must not cost the rest
                    if e.errno == errno.ENOSPC:
                        raise
                    if root != VAULT:
                        refused += 1
                        continue
                    p = pathlib.PurePosixPath(rest)
                    Folder(VAULT, '').put('%s %s%s' % (p.stem[:50], os.urandom(3).hex(), p.suffix[:12]), t.extractfile(i), i.mtime)
            except OSError as e:
                sys.exit((FULL if used else HUGE) if e.errno == errno.ENOSPC else 1)
            count += 1
    if z.wait():
        sys.exit(1)
    tabs = (profile / TABS).exists()
    if tabs:
        (profile / 'reopen').touch()  # read by the browser's settings: open the tabs again
    return {'ok': True, 'files': count, 'bytes': total, 'refused': refused, 'tabs': tabs}


if __name__ == '__main__':
    if sys.argv[1:2] == ['pack']:
        pack({w for w in sys.argv[2:] if w in BROWSER or w == 'loose'}, sys.stdout.buffer)
    elif sys.argv[1:2] == ['unpack']:
        unpack(sys.stdin.buffer)
