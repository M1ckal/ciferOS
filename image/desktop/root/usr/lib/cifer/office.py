#!/usr/bin/python3 -I
"""Starts Writer and Calc in a box of their own.

A document from a stranger is read by a very large program. So that program gets the folders it needs and nothing else:
no way to Tor, no browser profile, no settings of other apps, no talk with them. A bad document can spoil the files in
the Vault folder and in Downloads. It cannot send them anywhere.

   office writer|calc [files]     what the dock and the file manager call
   office open [files]            the same, for whatever kind of document it is
"""
import array
import hashlib
import json
import os
import pathlib
import re
import select
import shutil
import socket
import stat
import struct
import subprocess
import sys
import time

HOME = pathlib.Path.home()
STATE = HOME / '.cache/office'                       # settings and scratch space, one folder for each box. Never kept
SHARED = [HOME / 'Vault', HOME / 'Downloads']
RUN = os.environ.get('XDG_RUNTIME_DIR', '/run/user/%d' % os.getuid())
PROGRAM = '/usr/lib/libreoffice/program/soffice'


def rules():
    """What the kernel refuses in there. A box without a network still has the wires to the Mac, which know nothing of
    networks, so every socket but the local kind is out. So is io_uring, which opens sockets without asking for them."""
    allow, refuse = 0x7fff0000, 0x00050000
    ins = lambda code, jt, jf, k: struct.pack('=HBBI', code, jt, jf, k)
    LOAD, SAME, END = 0x20, 0x15, 0x06
    out = [ins(LOAD, 0, 0, 4), ins(SAME, 1, 0, 0xC00000B7), ins(END, 0, 0, 0x80000000),      # another processor's calls: the end
           ins(LOAD, 0, 0, 0), ins(SAME, 0, 4, 198),                                         # socket(
           ins(LOAD, 0, 0, 16), ins(SAME, 0, 1, socket.AF_UNIX), ins(END, 0, 0, allow), ins(END, 0, 0, refuse | 97)]
    # io_uring, reading other programs' memory, the kernel's key store, its own programs, page faults in user space
    for call in (425, 426, 427, 117, 270, 271, 217, 218, 219, 280, 241, 282):
        out += [ins(SAME, 0, 1, call), ins(END, 0, 0, refuse | 1)]
    # fcntl with F_SETLEASE or F_SETDELEG: whoever holds a file that way makes everybody else wait for it, sealing too
    out += [ins(SAME, 0, 4, 25), ins(LOAD, 0, 0, 24), ins(SAME, 1, 0, 1024), ins(SAME, 0, 1, 1040), ins(END, 0, 0, refuse | 1)]
    return b''.join(out + [ins(END, 0, 0, allow)])


def screen(where):
    """A door to the screen for this box alone. Through the ordinary one a program may take pictures of every window and type
    into them. Whoever comes through this one can only show windows. It closes when the last holder of the answer is gone."""
    door = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    pathlib.Path(where).unlink(missing_ok=True)
    door.bind(str(where))
    door.listen(16)
    gone, held = os.pipe()
    way = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    way.settimeout(10)
    way.connect(os.path.join(RUN, os.environ.get('WAYLAND_DISPLAY', 'wayland-0')))
    text = lambda s: struct.pack('=I', len(s) + 1) + s + b'\0' * (4 - len(s) % 4)
    say = lambda target, op, body=b'': struct.pack('=II', target, (len(body) + 8) << 16 | op) + body
    way.sendall(say(1, 1, struct.pack('=I', 2)) + say(1, 0, struct.pack('=I', 3)))           # the list of what there is, then "done"
    got, manager = b'', None

    def until(done):
        nonlocal got, manager
        while True:
            while len(got) >= 8 and len(got) >= (size := struct.unpack('=I', got[4:8])[0] >> 16):
                target, op, body, got = struct.unpack('=I', got[:4])[0], struct.unpack('=H', got[4:6])[0], got[8:size], got[size:]
                if target == 1 and op == 0:
                    raise SystemExit('office: the screen refused the box')
                if target == 2 and op == 0 and body[8:8 + 31] == b'wp_security_context_manager_v1\0':
                    manager = struct.unpack('=I', body[:4])[0]
                if target == done:
                    return
            some = way.recv(1 << 16)
            if not some:
                raise SystemExit('office: the screen hung up')
            got += some
    until(3)
    if manager is None:
        raise SystemExit('office: this screen has no door for a box')
    way.sendall(say(2, 0, struct.pack('=I', manager) + text(b'wp_security_context_manager_v1') + struct.pack('=II', 1, 4)))
    way.sendmsg([say(4, 1, struct.pack('=I', 5))], [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array('i', [door.fileno(), gone]))])
    way.sendall(say(5, 1, text(b'cifer')) + say(5, 2, text(b'office')) + say(5, 4) + say(1, 0, struct.pack('=I', 6)))
    until(6)                                                                                 # only an answer means that it stands
    way.close()
    door.close()
    os.close(gone)
    return held


def place(path):
    """Which box a file belongs in, and what that box has to see. Nearly all are in one: the Vault folder and Downloads.
    A file anywhere else gets a box of its own, which also sees its folder, or only that file when it lies next to other
    apps' settings."""
    path = pathlib.Path(os.path.realpath(path))
    if any(path.is_relative_to(s) for s in SHARED):
        return 'main', []
    if path.is_relative_to(HOME) and len(path.relative_to(HOME).parts) > 1 and path.relative_to(HOME).parts[0][0] != '.':
        path = path.parent
    return hashlib.sha256(os.fsencode(path)).hexdigest()[:16], [path]


def box(argv, name='main', more=(), shown=True):
    """The command that runs `argv` in the box, and what it has to inherit."""
    state = STATE / name
    for d in ('settings', 'tmp'):
        (state / d).mkdir(parents=True, exist_ok=True, mode=0o700)
    for s in SHARED:
        s.mkdir(exist_ok=True)
    keep, wall = [], os.memfd_create('rules', 0)
    os.write(wall, rules())
    os.lseek(wall, 0, os.SEEK_SET)
    keep.append(wall)
    inside = {'HOME': HOME, 'USER': 'cifer', 'LOGNAME': 'cifer', 'PATH': '/usr/bin', 'XDG_RUNTIME_DIR': RUN, 'XDG_CACHE_HOME': '/tmp/cache',
              'WAYLAND_DISPLAY': 'wayland-0', 'XDG_SESSION_TYPE': 'wayland', 'GDK_BACKEND': 'wayland', 'SAL_USE_VCLPLUGIN': 'gtk3', 'GTK_USE_PORTAL': '0',
              'GSETTINGS_BACKEND': 'memory', 'NO_AT_BRIDGE': '1', **{k: os.environ[k] for k in ('LANG', 'TZ', 'XCURSOR_THEME', 'XCURSOR_SIZE') if k in os.environ}}
    # Not more processes than a desktop can bear, because sealing needs a few as well.
    out = ['prlimit', '--nproc=4000', 'bwrap', '--unshare-user', '--unshare-all', '--disable-userns', '--cap-drop', 'ALL', '--new-session', '--seccomp', str(wall), '--clearenv',
           '--ro-bind', '/usr', '/usr', '--symlink', 'usr/lib', '/lib', '--symlink', 'usr/bin', '/bin', '--symlink', 'usr/sbin', '/sbin', '--ro-bind', '/etc', '/etc',
           '--ro-bind-try', '/var/cache/fontconfig', '/var/cache/fontconfig', '--proc', '/proc', '--dev', '/dev', '--dir', RUN, '--tmpfs', str(HOME),
           *(x for f in ('gtk-3.0', 'user-dirs.dirs') for x in ('--ro-bind-try', str(HOME / '.config' / f), str(HOME / '.config' / f))), '--bind', str(state / 'settings'), str(HOME / '.config/libreoffice'), '--bind', str(state / 'tmp'), '/tmp']
    for p in (*SHARED, *more):
        out += ['--bind', str(p), str(p)]
    if not shown:
        out += ['--die-with-parent']            # whoever asks and gets no answer in time leaves nothing behind
    else:
        door = pathlib.Path(RUN, 'office-%d' % os.getpid())
        held = screen(door)
        keep.append(held)
        out += ['--sync-fd', str(held), '--bind', str(door), RUN + '/wayland-0']
    # Whatever is saved next to those folders would be gone without a word. So it cannot be saved there.
    out += ['--remount-ro', str(HOME), '--remount-ro', '/', '--chdir', str(SHARED[0])]
    for k, v in inside.items():
        out += ['--setenv', k, str(v)]
    return [*out, '--', *argv], keep


def unsaved(verb, wait, ready=lambda: None):
    """What unsaved.py finds in every box: how many, or what they are and what is in them.
    A box that does not answer, or cannot copy something, is an error and not an empty one, because somebody's work is in
    there. The person is told. If they seal again soon after that, it goes without. `ready` is called once nobody reads what is
    being typed any more."""
    out, end, lost = [], time.monotonic() + wait, False
    room = int(re.search(r'MemAvailable:\s+(\d+)', pathlib.Path('/proc/meminfo').read_text()).group(1)) << 9      # half of what is free
    some = [s for s in sorted(STATE.iterdir()) if running(s) or crashed(s)] if STATE.is_dir() else []
    for state in some:
        # A new name each time, so that nothing left behind in there can stand in the way.
        copies, told, whole = state / 'tmp' / ('unsaved-' + os.urandom(8).hex()), told_at(state.name), False
        argv, keep = box(['/usr/lib/cifer/unsaved.py', verb, '/tmp/' + copies.name], state.name, shown=False)
        try:
            if verb == 'keep':
                copies.mkdir()
            said = json.loads(answer(argv, keep, max(5 if verb == 'keep' else 1, end - time.monotonic()), ready if state == some[-1] else lambda: None))
            whole = said['failed'] == 0
            if verb == 'keep' and len(said['found']) > 1000:
                raise ValueError('more than anyone has open')
            for about in said['found'] if verb == 'keep' else []:
                out.append((about, take(copies, str(about['file']), min(room, 512 << 20))))
                room -= len(out[-1][1])
            if verb == 'count':
                out.append(int(said['found']))
        except Exception:  # noqa: BLE001  whatever it is, it came from the box
            whole = False
        finally:
            for fd in keep:
                os.close(fd)
            shutil.rmtree(copies, ignore_errors=True)
        if verb == 'keep' and whole:
            told.unlink(missing_ok=True)
        elif verb == 'keep' and not (told.exists() and time.monotonic() - float(told.read_text()) < 600):
            told.write_text(str(time.monotonic()))
            lost = True                 # and on to the next box, so that the person hears it once
        elif verb == 'count' and not whole:
            raise OSError('Writer or Calc does not answer')
    if lost:
        raise OSError('something in Writer or Calc is not saved and cannot be copied')
    return out


def answer(argv, keep, wait, ready):
    """What a program in the box says, and `ready` at the end of its first line."""
    p, said, end = subprocess.Popen(argv, pass_fds=keep, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL), b'', time.monotonic() + wait
    try:
        while True:
            if not select.select([p.stdout], [], [], max(0, end - time.monotonic()))[0] or len(said) > 8 << 20:
                raise OSError('no answer in time, or no end of it')
            more = os.read(p.stdout.fileno(), 1 << 16)
            if not more:
                return said
            if b'\n' in more and b'\n' not in said:
                ready()
            said += more
    finally:
        p.kill()
        p.wait()
        p.stdout.close()


def told_at(name):
    """Where it says when the person was told. Not in the box's own folder, which can be full."""
    return pathlib.Path(RUN, 'office-told-' + name)


def take(folder, name, most):
    """What the box wrote, looked at like anything a stranger wrote: no link that leads out of it, no pipe, nothing that
    fills the memory."""
    there = os.open(folder, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fd = os.open(os.path.basename(name), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=there)
    finally:
        os.close(there)
    with open(fd, 'rb') as f:
        if not stat.S_ISREG(os.fstat(fd).st_mode) or os.fstat(fd).st_size > most:
            raise OSError('not a document')
        return f.read(most)


def running(state):
    """Whether somebody still listens in this box. A pipe left behind by a crash does not count, a program that hangs does."""
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
        s.settimeout(3)
        try:
            s.connect(str(state / 'tmp' / ('OSL_PIPE_%d_cifer' % os.getuid())))
            return True
        except (socket.timeout, BlockingIOError):
            return True
        except OSError:
            return False


def crashed(state):
    """Whether something may be left that LibreOffice wrote down before it crashed. unsaved.py takes a closer look."""
    try:
        return any(not f.endswith('.bak') for f in os.listdir(state / 'settings/4/user/backup'))
    except OSError:
        return False


def start(kind, files):
    boxes = {}
    for f in files:
        if not stat.S_ISREG(os.stat(f).st_mode):
            continue
        name, more = place(f)
        boxes.setdefault(name, (more, []))[1].append(os.path.realpath(f))
    for name, (more, mine) in (boxes or {'main': ([], [])}).items():
        if not running(STATE / name):
            told_at(name).unlink(missing_ok=True)
        # Asked twice, the second one hands its files to the first and leaves.
        argv = [PROGRAM, '--nologo', '--nofirststartwizard', *([] if kind == 'open' else ['--' + kind]), *mine]
        argv, keep = box(argv, name, more)
        subprocess.Popen(argv, pass_fds=keep, start_new_session=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for fd in keep:
            os.close(fd)


if __name__ == '__main__':
    kind, *files = sys.argv[1:] or ['writer']
    if kind not in ('writer', 'calc', 'open'):
        sys.exit(__doc__)
    start(kind, files)
