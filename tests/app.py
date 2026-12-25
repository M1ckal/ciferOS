#!/usr/bin/env python3
"""Whole evenings with the real app: what it does, and whether the screen says the same.

   tests/app.py <build/work> [offline] [files] [vault] [office] [movers] [blocked] [liar] [update]

It drives the build with test hooks. The internet, Tor and CIFER Vault are stand-ins on this Mac."""
import base64
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
WORK = os.path.abspath(sys.argv[1])
BINARY = WORK + '/dev/ciferOS.app/Contents/MacOS/ciferOS'
MACHINE = 'com.apple.Virtualization.VirtualMachine'
SERVER = os.environ.get('CIFER_VAULT_SERVER')       # another program in place of the stand-in, for the evening with the Vault
results, told = [], threading.Lock()


def check(evening, what, ok, detail=''):
    with told:
        results.append(ok)
        print(('  ok    ' if ok else '  FAIL  ') + evening + ': ' + what + (f'  ({detail})' if detail else ''), flush=True)
    return ok


class App:
    """The app, its standard input and everything it says."""

    def __init__(self, home, binary=BINARY, **env):
        self.lines, self.news = [], threading.Condition()
        self.p = subprocess.Popen([binary], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, bufsize=1,
                                  env={**os.environ, 'CIFEROS_HOME': home, 'CIFEROS_KEYS': 'us,mac', **{k: str(v) for k, v in env.items()}})
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.p.stdout:
            with self.news:
                self.lines.append(line.rstrip('\n'))
                self.news.notify_all()

    def do(self, *orders):
        for o in orders:
            self.p.stdin.write(o + '\n')

    def ask(self, order, begins='', within=40):
        """Gives an order and waits for the line that answers it."""
        with self.news:
            at = len(self.lines)
            self.do(order)
            end = time.time() + within
            while time.time() < end:
                for line in self.lines[at:]:
                    if line.startswith(begins):
                        return line
                self.news.wait(0.2)
        return ''

    def until(self, test, within=60, order='state'):
        end, last = time.time() + within, ''
        while time.time() < end:
            last = self.ask(order, order + ' ', 5)
            if test(last):
                return last
            time.sleep(0.15)
        return None

    def sees(self, *screens, within=6):
        """Waits until exactly these screens are drawn."""
        want = 'seen ' + '+'.join(sorted(screens)) + '.'
        return self.until(lambda s: s.endswith(want), within) is not None

    def screens(self):
        return self.ask('state', 'state ').rsplit('seen ', 1)[-1].rstrip('.') or 'nothing'

    def run(self, command, within=40):
        """Runs a command in the desktop. One line of answer."""
        return self.ask('sh ' + command, within=within)

    def end(self):
        try:
            self.do('quit')
            self.p.wait(3)
        except Exception:
            self.p.kill()


class Vault:
    """The stand-in for CIFER Vault, or another program in its place, with its name and a certificate the test trusts."""

    def __init__(self, folder, *options, server=None):
        self.certs = folder + '/certs'
        os.makedirs(self.certs)
        subprocess.run(['sh', HERE + '/certs.sh', self.certs], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.p = subprocess.Popen([*(['sh', '-c', f'exec {server} "$@"', 'sh'] if server else ['node', HERE + '/mock-vault.mjs']), '--cert', self.certs + '/server.pem', '--key', self.certs + '/server.key',
                                   '--origin', 'https://app.vault.cifer.network', '--approve', '2', *options], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        ports = json.loads(self.p.stdout.readline())
        self.port, self.person = ports['port'], ports['person']
        self.env = {'CIFEROS_TESTNET': 1, 'CIFEROS_VAULT': self.port, 'CIFEROS_CA': self.certs + '/ca.der'}

    def files(self):
        said = subprocess.run(['curl', '-s', '-m', '5', f'http://127.0.0.1:{self.person}/files'], capture_output=True, text=True).stdout
        return json.loads(said)['rooms'][0]['files']

    def end(self):
        self.p.terminate()


def link(app):
    """Connects to the Vault and picks the first room, as a person would. If they shared only one, there is nothing to pick."""
    app.do('connect')
    if 'link rooms' in (app.until(lambda s: 'link rooms' in s or 'link ready' in s, 30, 'keeper') or ''):
        app.do('room 0')
    return app.until(lambda s: 'link ready' in s, 20, 'keeper') is not None


def tool(*args, given=''):
    return subprocess.run([WORK + '/ciferctl', *args], input=given.encode(), capture_output=True)


def machines():
    return set(subprocess.run(['pgrep', '-f', MACHINE], capture_output=True, text=True).stdout.split())


FILL = 'mkdir -p ~/Vault/Plans; echo "the plan" > ~/Vault/Plans/plan.txt; head -c 2500000 /dev/urandom > ~/Vault/scan.pdf; sha256sum ~/Vault/scan.pdf | cut -c1-64'
TYPED = 's4 34 5 4 49 13 0 17 14 15 47 49 s0 1 40 49 s37 14 45 0 47'      # the keys of "High water. Ask Lena."
LOOK = 'echo $(cat ~/Vault/Plans/plan.txt) $(sha256sum ~/Vault/scan.pdf | cut -c1-64)'


def offline(folder):
    """No network at all. Mostly: does the screen follow what happens? And a keyboard nobody has heard of."""
    say = lambda *a: check('offline', *a)
    app = App(folder + '/odd', CIFEROS_KEYS='xx,nothing', CIFEROS_SCALE=2)
    app.do('size 1360x880', 'route offline', 'start')
    say('an unknown keyboard does not cost the desktop', app.sees('desk', within=40), app.screens())      # on a busy Mac this first start takes a while
    # The bar takes 40 points of the window, and a Retina screen has two pixels per point.
    size = lambda: app.run("sleep 0.6; wlr-randr | sed -n 's/^ *\\([0-9x]*\\) px.*current.*/\\1/p; s/.*Scale: \\([0-9]\\).*/\\1/p' | xargs echo")
    first = size()
    app.do('size 1500x960')
    time.sleep(0.6)
    say('on a Retina screen the desktop fills the window, and follows it', (first, size()) == ('2720x1680 2', '3000x1840 2'), f'{first}, then {size()}')
    # Whoever works on this Mac from elsewhere sees a picture of its screen, and has to find ciferOS in it.
    seen = [app.ask('sharing', 'sharing ')]
    app.do('hide')
    seen.append(app.ask('sharing', 'sharing '))
    app.end()
    app = App(folder + '/odd')
    seen.append(app.ask('sharing', 'sharing '))
    say('screen sharing shows the window until you hide it, and that is remembered', [s[8:] for s in seen] == ['shown', 'hidden', 'hidden'], ', '.join(s[8:] for s in seen))
    app.end()
    app = App(folder + '/home')
    try:
        say('it opens on the first screen', app.sees('launch', within=8), app.screens())
        app.do('route offline', 'start')
        up = app.until(lambda s: s.startswith('state on'), 15)
        say('a desktop opens', bool(up) and app.sees('desk'), re.search(r'desktop ([\d.]{4})', up or 'desktop 0000').group(1) + ' s')

        # With the mouse and the keyboard, the way they really arrive: through the window and past the menu bar.
        app.do('click 150 300', 'typed 125 125 36')
        time.sleep(1)
        say('a click on the wallpaper is only a click', app.sees('desk'), app.screens())
        app.do('open notes')
        app.until(lambda s: '"notes"' in s, 10)
        time.sleep(1.5)
        app.do('typed 8 s123 c8 124 c9 c9 c40')
        time.sleep(2)
        app.do('typed 53')
        time.sleep(0.6)
        app.do('typed 8')
        time.sleep(0.6)
        said = app.run('sleep 4; cat ~/.local/share/org.gnome.TextEditor/drafts/*; echo')
        say('copy and paste stay in the desktop, and Command K leaves no key held down', said == 'cccc', said)

        app.do('leave')
        say('leaving asks first', app.sees('desk', 'leave'), app.screens())
        app.do('stay')
        say('staying goes back to the desktop', app.sees('desk'), app.screens())
        app.do('ways')
        a = app.sees('desk', 'ways')
        app.do('ways')
        say('the choice of route comes and goes', a and app.sees('desk'), app.screens())
        app.do('leave', 'forget')
        say('forgetting ends on the goodbye, and nothing is left', app.sees('gone', 'nothing', within=10), app.screens())
        app.do('again')
        say('and from there to a new start', app.sees('launch'), app.screens())

        app.do('start')
        app.until(lambda s: s.startswith('state on'), 15)
        old = app.run('ls ~/Vault | wc -l')
        app.do('ways', 'palette', 'losedesktop')
        say('a desktop that dies is said to be gone, whatever was open', old == '0' and app.sees('broken', within=10), app.screens())
        app.do('start')
        say('and a new one opens', app.sees('desk', within=15), app.screens())

        sum_ = app.run(FILL)
        # What people forget: a note nobody saved, a download, a password safe next to the Vault folder.
        app.do('open notes')
        app.until(lambda s: '"notes"' in s, 10)
        time.sleep(1.5)
        app.do('keys ' + TYPED)
        app.run('echo ticket > ~/Downloads/ticket.pdf; echo half > ~/Downloads/film.mkv.part; echo safe > ~/safe.kdbx; ln -s /etc/passwd ~/link')
        seen = app.until(lambda s: s.endswith('notes 1 documents 0 loose 2'), 8, 'keepable')
        say('it sees what was not put in the Vault folder', seen, seen or app.ask('keepable', 'keepable '))
        app.do('name Only here', 'place mac', 'keys 49 s45 31 13 47')       # and " Now." in the very last second
        time.sleep(0.5)
        app.do('leave')
        app.sees('desk', 'leave')
        app.do('sealleave')
        say('sealing on this Mac ends on the goodbye, which asks for the twelve words', app.sees('gone', 'sealed', 'unwritten', within=20), app.screens())
        kept = [f for f in os.listdir(folder + '/home/Sealed') if f.endswith('.age')]
        say('one locked file is kept', len(kept) == 1, ', '.join(kept))
        app.do('again', 'unlock')
        app.until(lambda s: 'unlocked true' in s, 10, 'keeper')
        app.do('restore last')
        app.sees('desk', within=20)
        say('everything is back, byte for byte', app.run(LOOK) == 'the plan ' + sum_)
        back = app.run('cd ~/Vault; (cat "Unsaved notes"/*.txt; echo; cat Downloads/* safe.kdbx; ls "Unsaved notes" ~) | tr "\\n" "|"')
        say('and so are the note, the download and the safe', back.startswith('High water. Ask Lena. Now.|') and '|ticket|safe|' in back and 'High water Ask Lena Now.txt' in back and 'film' not in back and 'link' not in back, back)

        # Sealed in the middle of an evening, and the rest forgotten.
        app.run('echo one > ~/Vault/first.txt')
        app.do('name Halfway', 'seal')
        app.until(lambda s: '“Halfway”' in s and 'work nil' in s, 20, 'keeper')
        app.run('echo two > ~/Vault/second.txt')
        app.do('leave', 'forget')
        said, drawn = app.sees('gone', 'earlier', 'unwritten', within=10), app.screens()
        app.do('again', 'unlock')
        app.until(lambda s: 'unlocked true' in s, 10, 'keeper')
        app.do('restore last')
        app.sees('desk', within=20)
        there = app.run('cd ~/Vault; ls | grep -E "first|second" | xargs echo')
        say('after "Seal now" the goodbye says that the session is still there, and it is', said and there == 'first.txt', f'{drawn}, {there}')

        before = machines()
        app.do('vanish')
        t = time.time()
        while app.p.poll() is None and time.time() - t < 5:
            time.sleep(0.01)
        gone, t0 = app.p.poll() is not None, time.time() - t
        while len(machines()) >= len(before) and time.time() - t < 5:
            time.sleep(0.02)
        say('the panic key ends everything', gone and t0 < 1, f'{t0:.2f} s, its machine after {time.time() - t:.2f} s')
    finally:
        app.end()


def files(folder):
    """One file comes in from the Mac, another goes out. The hand of the person, and their answer to macOS's own panel, are played."""
    say = lambda *a: check('files', *a)
    sums = lambda *paths: ' '.join(hashlib.sha256(open(p, 'rb').read()).hexdigest() for p in paths)
    mac, out, kept = folder + '/mac', folder + '/out', os.path.expanduser('~/Library/Preferences/network.cifer.os.dev.plist')
    for d in (mac, mac + '/folder', mac + '/again', out):
        os.mkdir(d)
    name = '.Plan f\u00fcr Le\u0301na: \u201cfinal\u201d.pdf'         # hidden, with an accent in two parts and a colon
    for p in (mac + '/' + name, mac + '/again/' + name):
        with open(p, 'wb') as f:
            f.write(os.urandom(3000001))
    for p, size in ((mac + '/long.bin', 700 << 20), (mac + '/endless.bin', 40 << 30)):       # they take no room on the disk
        with open(p, 'wb') as f:
            f.truncate(size)
    app = App(folder + '/home')
    now = lambda test, within=10: app.until(test, within, 'crossing') is not None
    noted = lambda: os.path.exists(kept) and b'LastRootDirectory' in open(kept, 'rb').read()

    def soon(test, within):
        end = time.time() + within
        while not test() and time.time() < end:
            time.sleep(0.05)
        return test()
    try:
        app.do('route offline', 'start')
        app.until(lambda s: s.startswith('state on'), 15)
        turned = [(app.ask('drag ' + what, 'drag '), app.sees('desk', 'drop'), app.ask('drop', 'drop ')) for what in (mac + '/folder', f'{mac}/{name}|{mac}/long.bin')]
        say('a folder is turned away, and so are two files at once', turned == [('drag refused', True, 'drop refused')] * 2 and app.sees('desk') and app.run('ls -A ~/Vault | wc -l') == '0', turned)
        app.ask(f'drag {mac}/{name}', 'drag ')
        app.sees('desk', 'drop')
        app.do('dragaway')
        away = app.sees('desk') and app.run('ls -A ~/Vault | wc -l') == '0'
        for d in ('', '/again'):
            app.ask(f'drag {mac}{d}/{name}', 'drag welcome')
            app.ask('drop', 'drop taken')
            now(lambda s: 'moving none' in s and 'is in the Vault folder.' in s)
        said = app.run('cd ~/Vault; ls -A | tr "\\n" "|"; sha256sum "Plan f\u00fcr L\u00e9na- \u201cfinal\u201d.pdf" *2.pdf | cut -c1-64 | xargs echo')
        want = 'Plan f\u00fcr L\u00e9na- \u201cfinal\u201d 2.pdf|Plan f\u00fcr L\u00e9na- \u201cfinal\u201d.pdf|' + sums(mac + '/' + name, mac + '/again/' + name)
        say('a file comes in when it is dropped, byte for byte, and replaces no other', away and said == want, said[:60])
        app.ask(f'drag {mac}/endless.bin', 'drag welcome')
        app.ask('drop', 'drop taken')
        full = now(lambda s: 'note There is not enough room for it in this desktop.' in s)
        app.ask(f'drag {mac}/long.bin', 'drag welcome')
        app.ask('drop', 'drop taken')
        going = now(lambda s: 'moving long.bin in' in s)
        app.do('leave')
        stays = now(lambda s: 'note One moment.' in s) and app.sees('desk')
        app.do('stopfile')
        stopped = now(lambda s: 'moving none' in s and 'note Not brought in.' in s)
        time.sleep(0.5)
        left = app.run('ls -A ~ ~/Vault | grep -c -e arriving -e bin')
        say('one that is too big is refused, and one that is stopped halfway leaves nothing', full and going and stays and stopped and left == '0', f'{full} {going} {stays} {stopped} {left}')

        app.run('mkdir -p ~/Downloads ~/Vault/.git; printf odd > ~/Vault/$\'caf\\xe9.txt\'; sleep 0.1; head -c 2500000 /dev/urandom > ~/Downloads/scan.pdf; echo half | tee ~/Downloads/film.mkv.part ~/Downloads/.secret ~/Vault/.git/config')
        app.do('save')
        listed = now(lambda s: 'sheet choose | files scan.pdf/caf\ufffd.txt/Plan f\u00fcr L\u00e9na- \u201cfinal\u201d 2.pdf/Plan f\u00fcr L\u00e9na- \u201cfinal\u201d.pdf |' in s and 'keyboard ciferOS' in s) and app.sees('desk', 'save')
        app.do(f'saveto {out}/early.pdf')
        time.sleep(0.5)
        say('it lists what a person can see, the newest first, and saves nothing yet', listed and os.listdir(out) == [], app.ask('crossing', 'crossing ')[:120])
        app.do('typed 53')
        say('Esc closes the list, and the desktop has the keyboard again', app.sees('desk') and now(lambda s: 'sheet none' in s and 'keyboard desktop' in s))
        app.do('save')
        now(lambda s: 'files scan.pdf/' in s)
        app.do('pick caf\ufffd.txt', f'saveto {out}/odd.txt')
        there, counted = now(lambda s: 'note odd.txt is on your Mac.' in s), app.ask('keepable', 'keepable ')
        say('a name that is no text is counted, listed and saved like any other', there and open(out + '/odd.txt').read() == 'odd' and 'files 4 ' in counted, counted)
        os.remove(out + '/odd.txt')
        app.do('save')
        now(lambda s: 'files scan.pdf/' in s)
        app.do('pick scan.pdf')
        warned = now(lambda s: 'sheet warn scan.pdf in Downloads 2500000 ' in s)
        app.do('where')
        asked = now(lambda s: 'panel scan.pdf Downloads sheet true' in s)
        app.do('nowhere')
        say('then it warns, then macOS asks where to, and Cancel saves nothing', warned and asked and now(lambda s: 'sheet warn' in s and 'panel none' in s) and os.listdir(out) == [], f'{warned} {asked}')
        app.do(f'saveto {out}/scan.pdf')
        there = now(lambda s: 'sheet none' in s and 'note scan.pdf is on your Mac.' in s)
        say('the file goes out byte for byte', there and app.run('sha256sum ~/Downloads/scan.pdf | cut -c1-64') == sums(out + '/scan.pdf'))
        mark = subprocess.run(['xattr', '-p', 'com.apple.quarantine', out + '/scan.pdf'], capture_output=True, text=True).stdout.strip()
        say('macOS will treat it like a download, and not as a program', mark == '0081;00000000;;' and os.stat(out + '/scan.pdf').st_mode & 0o777 == 0o644, mark)

        def begin():
            app.do('save')
            now(lambda s: 'files long.bin/' in s)
            app.do('pick long.bin', f'saveto {out}/long.bin')
            return now(lambda s: 'moving long.bin out' in s)
        app.run('head -c 700000000 /dev/zero > ~/Vault/long.bin; echo made')
        going = begin()
        app.do('leave')
        stays = app.sees('desk', 'save')
        app.do('stopfile')
        say('it can be stopped halfway, and then there is no file', going and stays and now(lambda s: 'moving none' in s and 'sheet warn' in s) and os.listdir(out) == ['scan.pdf'], os.listdir(out))
        say('there is still no folder that both can see', 'shared folders 0' in app.ask('crossing', 'crossing '))
        app.do('where')
        asked = now(lambda s: 'panel long.bin Downloads sheet true' in s)
        app.do('losedesktop')
        say('a desktop that dies takes the question with it', asked and app.sees('broken', within=10) and now(lambda s: 'sheet none' in s and 'panel none' in s), app.screens())
        time.sleep(1.5)
        say('macOS keeps no note of where somebody saved something', not noted() and soon(lambda: not os.path.exists(kept), 12))
        app.do('start')
        app.sees('desk', within=15)
        app.run('echo small > ~/small.txt; echo made')
        app.do('save')
        now(lambda s: 'files small.txt |' in s)
        app.do('pick small.txt', f'saveto {out}/small.txt')
        there = now(lambda s: 'note small.txt is on your Mac.' in s and 'saved true' in s)
        app.do('leave', 'forget')
        told = app.sees('gone', 'unlocked', within=10)
        app.do('again')
        app.sees('launch')
        app.do('start')
        say('the goodbye says that what was saved is not locked, and the next desktop starts without it', there and told and app.sees('desk', within=15) and now(lambda s: 'saved false' in s), app.screens())
        os.remove(out + '/small.txt')
        app.run('head -c 700000000 /dev/zero > ~/Vault/long.bin; echo made')

        def panic():
            app.do('typed v51')
            t = time.time()
            while app.p.poll() is None and time.time() - t < 5:
                time.sleep(0.01)
            return time.time() - t
        going = begin()
        first = panic()
        say('the panic key waits for no file, and leaves no half of it', going and first < 1 and os.listdir(out) == ['scan.pdf'], f'{first:.2f} s')
        app = App(folder + '/home')
        app.do('start')
        app.sees('desk', within=15)
        app.run('echo small > ~/small.txt; echo made')
        app.do('save')
        now(lambda s: 'files small.txt |' in s)
        app.do('pick small.txt', 'where')
        asked = now(lambda s: 'panel small.txt Downloads sheet true' in s)
        app.do('save')
        same = 'sheet warn small.txt' in app.ask('crossing', 'crossing ')
        second = panic()
        time.sleep(1.5)
        say('nor for the question where to put one, and leaves no note of that either', asked and same and second < 1 and not noted(), f'{second:.2f} s')
    finally:
        app.end()


def office(folder):
    """A letter and a table that were typed and never saved, with the real keyboard, and what is left of them the next day."""
    say = lambda *a: check('office', *a)
    app = App(folder + '/home')
    try:
        app.do('size 1080x720', 'route offline', 'start')
        app.until(lambda s: s.startswith('state on'), 15)
        app.do('open documents')
        app.until(lambda s: '"documents"' in s, 20)
        time.sleep(3)
        app.do('keys ' + TYPED)
        time.sleep(3)
        app.do('open sheets')
        app.until(lambda s: '"sheets"' in s, 20)
        time.sleep(3)
        app.do('keys 21 19')                    # 42, without Enter, so the table itself does not know about it yet
        time.sleep(1)
        seen = app.ask('keepable', 'keepable ')
        say('a letter and a table that nobody saved are counted', 'documents 2 ' in seen, seen)
        app.do('keys 36 21', 'name Typed', 'place mac', 'seal')      # Enter, 4, and now it is sealed in the middle of a number
        say('it can be sealed in the middle of a number', app.until(lambda s: '“Typed”' in s and 'work nil' in s, 20, 'keeper') is not None)
        app.do('keys 21 36')
        for _ in range(3):                      # 123456789 and Enter, typed fast while it seals. The desktop copies in the middle of that
            time.sleep(1)
            app.do('seal', 'keys 18 19 20 21 23 22 26 28 25 36')
            time.sleep(2.5)
            app.until(lambda s: 'work nil' in s, 20, 'keeper')
        app.do('keys s125 s125 26 36 28')       # three cells marked, 7, Enter, 8, sealed in the second of them, and 9
        time.sleep(1)
        app.do('seal')
        time.sleep(2.5)
        app.until(lambda s: 'work nil' in s, 20, 'keeper')
        app.do('keys 25')                       # and no Enter after that, because that is how people leave
        time.sleep(1)
        app.do('leave')
        app.sees('desk', 'leave')
        app.do('sealleave')
        say('they are sealed when you leave', app.sees('gone', 'sealed', 'unwritten', within=30), app.screens())
        app.do('again', 'unlock')
        app.until(lambda s: 'unlocked true' in s, 10, 'keeper')
        app.do('restore last')
        app.sees('desk', within=20)
        back = app.run('cd ~/Vault/"Unsaved documents"; python3 -c "import glob, re, zipfile; print(*[f + chr(58) + chr(32).join(re.findall(r\'<(?:w:t|v)(?: [^>]*)?>([^<]*)\', zipfile.ZipFile(f).read(p).decode())) for f, p in zip(sorted(glob.glob(chr(42))), (\'word/document.xml\', \'xl/worksheets/sheet1.xml\'))], sep=chr(124))"')
        say('and back the next time, down to the last key', back.startswith('High water Ask Lena.docx:High water. Ask Lena.|Spreadsheet.xlsx:42 44 ') and back.endswith(' 7 89'), back)
        say('no key is lost or in the wrong place when somebody types on while it seals', ' 44 123456789 123456789 123456789 7 ' in back, back.rpartition(':')[2])
        app.run('gio open ~/Vault/"Unsaved documents"/High*')
        say('the letter opens again', app.until(lambda s: '"documents"' in s, 20) is not None)
        time.sleep(3)
        app.do('leave')
        app.sees('desk', 'leave')
        heard = app.ask('typed 45', 'typed 45')
        app.do('stay')
        app.sees('desk')
        say('what is typed on the screen that asks what to keep does not go into the letter behind it', 'not for the desktop' in heard, heard)
        # Writer hangs for three seconds in the middle of the sealing, so 36 letters have to wait. Q is down when that begins. It
        # repeats until then, as it should, and not for all of that time.
        app.do('open terminal')
        app.until(lambda s: '"terminal"' in s, 20)
        time.sleep(1.5)
        app.do('keys 8 0 17 49 s47 49 44 17 46 35 44 40 36')        # cat > /tmp/k
        time.sleep(1)
        app.run('(until pgrep -f "[k]eep.py pack"; do :; done; pkill -STOP soffice.bin; sleep 3; pkill -CONT soffice.bin) > /dev/null 2>&1 &')
        app.do('keys d12', 'seal')
        time.sleep(1.8)
        app.do('keys 0 1 2 u12 ' + '3 5 4 38 40 37 0 1 2 ' * 3 + '3 5 4 38 40 37', 'keys 36')
        time.sleep(3.5)
        app.until(lambda s: 'work nil' in s, 20, 'keeper')
        line = app.run('cat /tmp/k')
        say('a program that hangs costs no key, and none comes twice', re.fullmatch('q{1,25}' + 'asdfghjkl' * 4, line) is not None, line)
        app.do('keys c8')
        app.do('open documents')
        time.sleep(1.5)
        app.do('typed c45')                     # a new one, a few words, Command-S, a name, Enter
        time.sleep(2.5)
        app.do('keys ' + TYPED)
        time.sleep(1.5)
        app.do('typed c1')
        time.sleep(2.5)
        app.do('keys 35 37 0 45 36')
        time.sleep(1.5)
        there = app.run('ls ~/Vault | xargs echo')
        say('a new one is saved in Vault without looking for a place', 'plan.docx' in there, there)
        app.do('vanish')
    finally:
        app.end()


def vault(folder):
    """The evening the whole thing is about, and the morning after on another Mac."""
    say = lambda *a: check('vault', *a)
    v = Vault(folder, server=SERVER)
    app = App(folder + '/home', **v.env)
    try:
        app.do('route tor', 'start')
        up = app.until(lambda s: 'state on connected' in s, 70)
        say('Tor connects', bool(up))
        app.do('panel proof', 'leaktest')
        say('the leak test passes', app.until(lambda s: 'checks 8/8' in s, 60) is not None, re.search(r'checks \S+', app.ask('state', 'state ')).group(0))
        sum_ = app.run(FILL)
        app.do('size 1080x700', 'place vault', 'leave', 'connect')
        code = app.until(lambda s: 'link code' in s, 30, 'keeper')
        time.sleep(1)
        low = app.ask('shot ' + folder + '/low.png', 'shot ').rsplit('.png ', 1)[-1]
        say('with a code on the screen, leaving still fits the smallest window', code is not None and low == '1080 700', low)
        app.do('stay', 'cancel', 'size 1360x880')
        say('CIFER Vault connects through Tor', link(app), 'CIFER_VAULT_SERVER' if SERVER else 'the stand-in')
        app.do('place vault', 'name Research on tides', 'leave')
        app.sees('desk', 'leave')
        app.do('sealleave')
        say('sealing to the Vault ends on the goodbye', app.sees('gone', 'sealed', 'unwritten', within=60), app.screens())
        files = v.files()
        head = files[0]['head'] if files else ''
        say('the Vault holds one file', len(files) == 1 and re.fullmatch(r'ciferOS session [0-9A-F]{4}-[0-9A-F]{4}\.age', files[0]['name']) is not None, files[0]['name'] if files else 'nothing')
        say('and all it can read there is that it is locked', head.startswith('age-encryption.org/v1\n-> mlkem768x25519 ') and 'tides' not in json.dumps(files), head.split('\n')[0])
        say('only its label stays on this Mac, and that is locked too', [f for f in os.listdir(folder + '/home/Sealed') if not f.endswith('.card')] == []
            and all(open(folder + '/home/Sealed/' + f, 'rb').read(21) == b'age-encryption.org/v1' for f in os.listdir(folder + '/home/Sealed')))
        words = app.ask('tellwords', 'words ')[6:]
        app.do('again', 'unlock')
        app.until(lambda s: 'unlocked true' in s and 'cards []' not in s, 10, 'keeper')
        app.do('restore last')
        say('the next evening it opens where it was left', app.until(lambda s: 'state on connected' in s, 90) is not None and app.sees('desk') and app.run(LOOK) == 'the plan ' + sum_)
        app.end()

        app = App(folder + '/another-mac', **v.env)
        app.do('route tor', 'usewords ' + words, 'start')
        app.until(lambda s: 'state on connected' in s, 70)
        app.do('panel vault')
        ok = link(app)
        app.until(lambda s: 'remote []' not in s, 20, 'keeper')
        app.do('here remote')
        end = time.time() + 30
        while time.time() < end and app.run(LOOK) != 'the plan ' + sum_:
            time.sleep(0.5)
        say('another Mac opens it with twelve words and nothing else', ok and app.run(LOOK) == 'the plan ' + sum_)
        app.do('leave', 'forget')
        say('forgetting an opened session leaves it in the Vault, and the goodbye says so', app.sees('gone', 'earlier', within=10) and len(v.files()) == 1, app.screens())
    finally:
        app.end()
        v.end()


def blocked(folder):
    """A network that blocks Tor. The way around it is a bridge."""
    say = lambda *a: check('blocked', *a)
    app = App(folder + '/home', CIFEROS_TESTNET=1, CIFEROS_BLOCKED=1)
    try:
        app.do('route tor', 'start')
        app.until(lambda s: s.startswith('state on'), 20)
        t = time.time()
        said = app.until(lambda s: 'trouble Optional' in s, 60)
        say('it says that Tor is not getting through', said is not None and 'blocked' in said, f'after {time.time() - t:.0f} s')
        say('the desktop works meanwhile', app.run('echo $((6 * 7))') == '42')
        line = app.ask('bridgeline', 'bridgeline ')[11:]
        app.do('bridges ' + line, 'route bridge', 'reconnect')
        say('with an obfs4 bridge it connects', app.until(lambda s: 'state on connected' in s, 60) is not None, line[:44] + '…')
        app.do('leaktest')
        say('and the leak test passes', app.until(lambda s: 'checks 8/8' in s, 60) is not None, re.search(r'checks \S+', app.ask('state', 'state ')).group(0))
        app.do('order killtor')
        say('Tor dies and it says so', app.until(lambda s: 'failed("Tor stopped' in s, 15) is not None)
        dark = app.run('curl -s -m 5 --socks5-hostname 127.0.0.1:9050 http://web.test/ -o /dev/null; echo $?')
        say('nothing gets out', dark != '0', 'curl ' + dark)
        app.do('reconnect')
        say('one click later it is back', app.until(lambda s: 'state on connected' in s, 60) is not None)
    finally:
        app.end()


def liar(folder):
    """A Vault that says it stored something else."""
    say = lambda *a: check('liar', *a)
    v = Vault(folder, '--lie', 'receipt')
    app = App(folder + '/home', **v.env)
    try:
        app.do('route tor', 'start')
        app.until(lambda s: 'state on connected' in s, 70)
        app.run('echo x > ~/Vault/a.txt')
        link(app)
        app.do('place vault', 'panel vault', 'seal')
        said = app.until(lambda s: 'problem Your session' in s, 30, 'keeper')
        say('a wrong receipt is noticed', said is not None and 'The receipt does not match what was sent.' in said)
        say('and the session is kept on this Mac', said is not None and 'keeper shelf 1 ' in said)
        app.do('leave')
        app.sees('desk', 'leave')
        app.do('sealleave')
        time.sleep(4)
        say('the desktop is not thrown away', app.sees('desk', 'leave') and app.run('cat ~/Vault/a.txt') == 'x', app.screens())
        app.do('forget')
        say('and if you do, the goodbye says that the session is still there', app.sees('gone', 'earlier', 'unwritten', within=10), app.screens())
    finally:
        app.end()
        v.end()


def movers(folder):
    """Someone with two Macs, and someone whose new Mac got its files from the old one."""
    say = lambda *a: check('movers', *a)
    v = Vault(folder)
    old, new = App(folder + '/old', **v.env), App(folder + '/new', **v.env)
    try:
        # Both have sealed before they ever met, so each has a key of its own.
        for app, text in (old, 'from the old Mac'), (new, 'from the new Mac'):
            app.do('route tor', 'start')
        for app, text in (old, 'from the old Mac'), (new, 'from the new Mac'):
            app.until(lambda s: 'state on connected' in s, 90)
            app.run(f'echo "{text}" > ~/Vault/note.txt')
        new.do('place mac', 'name New', 'seal')
        new.until(lambda s: '“New”' in s and 'work nil' in s, 20, 'keeper')
        link(old)
        old.do('place vault', 'name Old', 'seal')
        old.until(lambda s: '“Old”' in s and 'work nil' in s, 30, 'keeper')
        words = old.ask('tellwords', 'words ')[6:]
        link(new)
        new.do('panel vault')
        new.until(lambda s: 'remote []' not in s, 20, 'keeper')
        new.do('here remote')
        far = v.files()[0]['name'][16:25].replace('-', '')
        say('a session with other words asks for them', new.until(lambda s: 'wanted ' + far in s, 30, 'keeper') is not None and new.sees('desk', 'words'), new.screens())
        said = new.ask('usewords ' + new.ask('tellwords', 'words ')[6:], 'usewords')
        say('its own words are not the answer', 'has these words already' in said, said)
        new.do('usewords ' + words)
        end = time.time() + 20
        while time.time() < end and new.run('cat ~/Vault/note.txt') != 'from the old Mac':
            time.sleep(0.3)
        say('with them it opens at once', new.run('cat ~/Vault/note.txt') == 'from the old Mac' and new.sees('desk'))
        own = re.search(r'([0-9A-F]{8}) “New”', new.ask('keeper', 'keeper '))
        new.do('here ' + (own.group(1) if own else 'last'))
        end = time.time() + 20
        while time.time() < end and new.run('cat ~/Vault/note.txt') != 'from the new Mac':
            time.sleep(0.3)
        say('and what it sealed before still opens', new.run('cat ~/Vault/note.txt') == 'from the new Mac')
        new.do('place both', 'name Since', 'seal')
        done = new.until(lambda s: '“Since”' in s and 'work nil' in s, 30, 'keeper') or ''
        since = re.search(r'([0-9A-F]{8}) “Since”', done)
        plain = tool('open', folder + f'/new/Sealed/{since.group(1) if since else "none"}.age', given=words)
        say('from then on it seals with the words on paper', plain.returncode == 0 and len(plain.stdout) > 4096)
        old.end()
        new.end()

        # Migration Assistant copies the files. The key inside the old Enclave stays behind.
        shutil.copytree(folder + '/new', folder + '/moved')
        with open(folder + '/moved/key') as f:
            key = json.load(f)
        box = json.loads(base64.b64decode(key['box']))
        raw = bytearray(base64.b64decode(box['key']))
        raw[len(raw) // 2] ^= 1
        box['key'] = base64.b64encode(raw).decode()
        key['box'] = base64.b64encode(json.dumps(box).encode()).decode()
        with open(folder + '/moved/key', 'w') as f:
            json.dump(key, f)
        strange = tool('words').stdout.decode().strip()
        with open(folder + '/recipient', 'wb') as f:        # and one session sealed with words nobody has mentioned yet
            f.write(re.search(rb'age1pq\w+', tool('key', given=strange).stdout).group(0))
        tool('session', folder + '/recipient', folder + '/moved/Sealed', given='anything')
        shutil.copytree(folder + '/moved', folder + '/lost')

        new = App(folder + '/moved')
        say('a key that stayed on another Mac is noticed', 'foreign true' in new.ask('keeper', 'keeper '))
        new.do('route offline', 'start')
        new.until(lambda s: s.startswith('state on'), 15)
        new.run('echo x > ~/Vault/a.txt')
        before = sorted(os.listdir(folder + '/moved/Sealed'))
        new.do('place mac', 'seal')
        say('nothing is sealed that could not be opened again', new.until(lambda s: 'cannot open its key' in s, 10, 'keeper') is not None and sorted(os.listdir(folder + '/moved/Sealed')) == before)
        said = new.ask('usewords ' + strange, 'usewords')
        say('other words do not fit', 'not the words of the key' in said, said)
        said = new.ask('usewords ' + words, 'usewords')
        state = new.ask('keeper', 'keeper ')
        say('the right ones open it again', 'foreign false' in state and '“Since”' in state and 'strangers 1' in state, re.search(r'foreign.*wanted', state).group(0)[:-7])
        new.ask('usewords ' + strange, 'usewords')
        state = new.ask('keeper', 'keeper ')
        say('and more words can always be added', 'strangers 0 phrases 2' in state and 'From the command line' in state)
        new.end()

        new = App(folder + '/lost')
        new.do('startover')
        new.do('route offline', 'start')
        new.until(lambda s: s.startswith('state on'), 15)
        new.run('echo x > ~/Vault/a.txt')
        new.do('place mac', 'name Fresh', 'seal')
        fresh = new.until(lambda s: '“Fresh”' in s and 'work nil' in s, 20, 'keeper')
        say('without the words a new key starts, and nothing is deleted', fresh is not None and sorted(os.listdir(folder + '/lost/Sealed with an older key')) == before)
    finally:
        old.end()
        new.end()
        v.end()


def update(folder):
    """A ciferOS of five weeks says so. Somebody builds a new one while it is open, and the evening must not end with that."""
    say = lambda *a: check('update', *a)
    mine, parts = folder + '/app', folder + '/parts'
    os.mkdir(mine)
    subprocess.run(['cp', '-cR', WORK + '/parts', parts], check=True)

    def build(fetched):
        with open(parts + '/day', 'w') as f:
            f.write(time.strftime('%Y-%m-%d', time.gmtime(time.time() - fetched * 86400)))
        return subprocess.run(['sh', HERE + '/../build/app.sh', parts, mine, 'dev'], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)

    old = build(36)
    binary = mine + '/ciferOS.app/Contents/MacOS/ciferOS'
    app, new = App(folder + '/home', binary), None
    reminds = lambda a: a.sees('launch', within=8) and 'reminder shown' in a.ask('state', 'state ')
    try:
        say('after five weeks the first screen says that it is time', old.returncode == 0 and reminds(app), old.stdout if old.returncode else app.screens())
        app.do('route offline', 'start')
        app.sees('desk', within=15)
        app.run('echo unsealed > ~/Vault/evening')
        built = build(0)
        say('a new build says that the old one is open', built.returncode == 0 and 'is open' in built.stdout, '' if built.returncode == 0 else built.stdout)
        time.sleep(1)
        alive = app.p.poll() is None
        say('the open one goes on, with all that is in it', alive and app.run('cat ~/Vault/evening', 5) == 'unsealed', '' if alive else 'macOS ended it')
        if alive:
            app.do('name Evening', 'place mac', 'leave')
            app.sees('desk', 'leave')
            app.do('sealleave')
            say('it still seals', app.sees('gone', 'sealed', 'unwritten', within=20), app.screens())
            app.do('again', 'start')
            say('and starts another desktop', app.sees('desk', within=15), app.screens())
        new = App(folder + '/other', binary)
        say('the new one has nothing to say about its age', new.sees('launch', within=8) and not reminds(new), new.screens())
        new.do('route offline', 'start')
        say('the new one opens', new.sees('desk', within=15), new.screens())
    finally:
        app.end()
        if new:
            new.end()


EVENINGS = {'offline': offline, 'files': files, 'vault': vault, 'office': office, 'movers': movers, 'blocked': blocked, 'liar': liar, 'update': update}


def spend(name):
    folder = tempfile.mkdtemp(prefix='ciferos-evening-')
    try:
        EVENINGS[name](folder)
    except Exception as e:
        check(name, 'the test itself', False, repr(e))
    finally:
        shutil.rmtree(folder, ignore_errors=True)


print('Evenings with the app')
threads = [threading.Thread(target=spend, args=(n,)) for n in (sys.argv[2:] or EVENINGS)]
for t in threads:
    t.start()
for t in threads:
    t.join()
print(f'\n{len(results)} checks passed' if all(results) else f'\n{results.count(False)} of {len(results)} checks FAILED')
sys.exit(0 if all(results) and results else 1)
