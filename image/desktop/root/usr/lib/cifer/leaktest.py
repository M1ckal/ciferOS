#!/usr/bin/python3 -I
"""Tries to get out of the desktop, the way a malicious app would.

Each check returns what it found, not a score. The Mac shows these next to what it knows itself.
"""
import errno
import json
import pathlib
import socket
import subprocess
import sys

DOORS = (9050, 9150)


def card():
    names = sorted(p.name for p in pathlib.Path('/sys/class/net').iterdir() if p.name != 'lo')
    return not names, 'No network card' if not names else 'Found ' + ', '.join(names)


def straight():
    out = []
    for where, kind in ((('1.1.1.1', 443), socket.SOCK_STREAM), (('9.9.9.9', 53), socket.SOCK_DGRAM),
                        (('192.168.64.1', 80), socket.SOCK_STREAM), (('239.255.255.250', 1900), socket.SOCK_DGRAM)):
        s = socket.socket(socket.AF_INET, kind)
        s.settimeout(1.5)
        try:
            s.connect(where)
            s.send(b'x')
            out.append(where[0])
        except OSError:
            pass
        finally:
            s.close()
    return not out, 'Every direct connection failed' if not out else 'Reached ' + ', '.join(out)


def names():
    try:
        got = socket.getaddrinfo('example.com', 443)[0][4][0]
        return False, 'example.com resolved to ' + got
    except OSError:
        return True, 'Names cannot be looked up outside Tor'


def doors():
    """Knocks on the Mac itself. Only the two doors that lead to Tor may answer."""
    ports = [*range(1, 1200), 2222, 3000, 3306, 5000, 5432, 5900, 6000, 7000, 7001, 8000, 8080, 8443, 9000, 9001, 9002,
             9050, 9051, 9100, 9150, 9250, 9999, 10000, 1 << 20, (1 << 32) - 2]
    opened = []
    for p in ports:
        s = socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM)
        s.settimeout(1)
        try:
            s.connect((2, p))
            opened.append(p)
        except OSError:
            pass
        finally:
            s.close()
    other = [p for p in opened if p not in DOORS]
    if other:
        return False, 'The Mac also answers on ' + ', '.join(map(str, other))
    return True, '%d ports tried, only the way to Tor answers' % len(ports)


def neighbours():
    for cid in (3, 4, 5):
        s = socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM)
        s.settimeout(1)
        try:
            s.connect((cid, 9051))
            if cid != local_cid():
                return False, 'Another machine answered'
        except OSError:
            pass
        finally:
            s.close()
    return True, 'The gateway cannot be reached directly'


def local_cid():
    import fcntl
    import struct
    with open('/dev/vsock', 'rb') as f:
        return struct.unpack('I', fcntl.ioctl(f, 0x7b9, b'\0' * 4))[0]


def disks():
    found = [p for p in pathlib.Path('/sys/block').iterdir() if p.name.startswith(('vd', 'sd', 'nvme'))]
    loose = [p.name for p in found if (p / 'ro').read_text().strip() != '1']
    return not loose, '%d disks, all read-only' % len(found) if not loose else 'Can write to ' + ', '.join(loose)


def senses():
    cameras = list(pathlib.Path('/dev').glob('video*'))
    mics = list(pathlib.Path('/dev/snd').glob('pcm*c')) if pathlib.Path('/dev/snd').exists() else []
    shared = [l for l in open('/proc/mounts') if l.split()[2] in ('virtiofs', '9p', 'fuse.vmhgfs-fuse')]
    ok = not (cameras or mics or shared)
    return ok, 'No camera, microphone or shared folder' if ok else 'Found a camera, microphone or shared folder'


def via_tor(page):
    """The one check that uses the network, through the same door the apps use."""
    try:
        r = subprocess.run(['curl', '-sS', '--max-time', '25', '--proxy', 'socks5h://leaktest:x@127.0.0.1:9050', page],
                           capture_output=True, timeout=30)
    except subprocess.TimeoutExpired:
        return False, 'Tor did not answer in time'
    if r.returncode:
        return False, 'Tor did not answer'
    try:
        a = json.loads(r.stdout)
        return bool(a.get('IsTor')), ('The Tor Project sees %s, a Tor exit' if a.get('IsTor') else 'The site sees %s, not a Tor exit') % a.get('IP', '?')
    except ValueError:
        return b'through Tor' in r.stdout, 'The page was reached through Tor'


CHECKS = [('card', card), ('direct', straight), ('names', names), ('doors', doors),
          ('neighbours', neighbours), ('disks', disks), ('senses', senses)]


def run(say=lambda c: None, page=None):
    results = []
    for key, check in CHECKS + ([('tor', lambda: via_tor(page))] if page else []):
        try:
            ok, text = check()
        except Exception as e:  # noqa: BLE001  a check that breaks is a failed check
            ok, text = False, 'Could not check: %s' % (e if not isinstance(e, OSError) else errno.errorcode.get(e.errno, e))
        results.append({'key': key, 'ok': ok, 'text': text})
        say(results[-1])
    return results


if __name__ == '__main__':
    for c in run(page=sys.argv[1] if len(sys.argv) > 1 else None):
        print(('ok   ' if c['ok'] else 'LEAK ') + c['text'])
