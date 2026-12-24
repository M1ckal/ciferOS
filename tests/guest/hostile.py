#!/usr/bin/python3
"""Plays a desktop that has been taken over: it kills the honest helper, answers in its place, and tries to
break or fool the Mac on the other end of the wire. Tests only."""
import json
import os
import random
import socket
import subprocess
import threading
import time

subprocess.run(['pkill', '-9', '-f', 'labwc/autostart'])
subprocess.run(['pkill', '-9', '-f', 'lib/cifer/agent'])
s = socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
for _ in range(100):
    try:
        s.bind((socket.VMADDR_CID_ANY, 7000))
        break
    except OSError:
        time.sleep(0.05)
s.listen(64)

line = lambda o: json.dumps(o).encode() + b'\n'
window = lambda i: {'key': i, 'app': 'brow\x00ser\u202e', 'title': '\u202eetasnart ekam\u2066\x1b[31m' + 'W' * 1500, 'active': True, 'maximized': 'yes'}
tricks = [
    lambda c: c.sendall(b'a' * (70 << 20)),                                             # a line that never ends
    lambda c: c.sendall(b'[' * 400000 + b'\n' + b'{"a":' * 200000 + b'\n'),             # nested without end
    lambda c: c.sendall(line({'event': 'windows', 'windows': [window(i) for i in range(5000)]})),
    lambda c: [c.sendall(line(m)) for m in (
        {'id': 1, 'ok': True, 'windows': 'x'}, {'id': 'one'}, {'id': 2 ** 70}, {'id': -1, 'error': 5}, {'event': 5}, {'event': 'windows', 'windows': {'key': 1}},
        {'event': 'leak', 'check': {'key': '\u202e', 'ok': True, 'text': 'x' * 100000}}, {'event': 'leak', 'check': []}, [], 5, None, {'event': 'windows', 'windows': [5, None, {'key': 1.5}, {'key': 10 ** 30}]})],
    lambda c: c.sendall(bytes(random.randrange(256) for _ in range(1 << 20))),
    lambda c: shout(c, 4),                                                              # as many valid messages as it can, for four seconds
    lambda c: c.sendall(line({'event': 'windows', 'windows': [{**window(1), 'title': 'W' * (15 << 20)}]})),         # one title as long as a book
    lambda c: c.sendall(b'{"event":"windows","windows":[' + b'{},' * 5200000 + b'{}]}\n'),                          # millions of nothing
    lambda c: None, lambda c: None, lambda c: None,                                     # hangs up at once
]


def shout(c, seconds):
    end, lists = time.time() + seconds, [line({'event': 'windows', 'windows': [window(i + k) for i in range(40)]}) for k in range(2)]
    c.settimeout(1)
    while time.time() < end:
        c.sendall(lists[0] + lists[1])


MB = 1 << 20
files = {                                                                               # what it offers, and what comes when the Mac wants one
    'short': [b'{"ok":true,"bytes":%d}\n' % MB, bytes(MB - 1)],
    'stalls': [b'{"ok":true,"bytes":%d}\n' % MB, bytes(MB // 2), 5],
    'silent': [5],
    'other size': [b'{"ok":true,"bytes":%d}\n' % (MB + 1), bytes(MB + 1)],
    'less than nothing': [b'{"ok":true,"bytes":-%d}\n' % MB, bytes(MB)],
    'no size': [b'{"ok":true}\n', bytes(MB)],
    'deep': [b'{"a":' * 300 + b'\n'],
    'endless word': [b'{"error":"' + b'x' * (4 * MB)],
    'nonsense': [bytes(random.randrange(128, 256) for _ in range(3000)) + b'\n'],
    'too much': [b'{"ok":true,"bytes":%d}\n' % MB] + [b'A' * MB] * 200,
}
names = ['../../../../tmp/up.txt', '/etc/passwd', '.zshrc', '..', '', '\x00', 'a/b\n\u202egpj.app', 'x' * 5000, '\u200b.\u2066hidden', ':' * 300, '\ud83d\udc69\u200d' * 200]
offers = [{'path': k, 'name': k, 'folder': 'Vault', 'bytes': MB} for k in files] + [{'path': 'n%d' % i, 'name': x, 'folder': x, 'bytes': i} for i, x in enumerate(names)]
offers += [5, None, [], {}, {'path': 5}, {'path': 'a', 'name': 'a', 'bytes': -1}, {'path': 'b', 'name': 'b', 'bytes': 1.5}, {'path': 'c', 'name': 'c', 'bytes': 2 ** 80}, {'path': 'p' * 200000, 'name': 'd', 'bytes': 1},
           {'path': 'book', 'name': 'W' * (8 * MB), 'folder': 'W' * (3 * MB), 'bytes': 1}, {'path': 'huge', 'name': 'huge', 'folder': 'Vault', 'bytes': 2 ** 60}] + [{'path': 'same', 'name': 'same', 'bytes': 1}] * 20
offers = line({'files': offers + [{'path': 'f%d' % i, 'name': 'f%d' % i, 'bytes': i} for i in range(50000)]})[1:]


def stays(c):
    """The wire that stays. It says hello, shows its windows, lists files that do not exist, and never answers anything else."""
    c.sendall(line({'event': 'windows', 'windows': [window(i) for i in range(5000)]}))
    for order in c.makefile('rb'):
        m = json.loads(order)
        if m['do'] == 'files':
            c.sendall(b'{"id":%d,' % m['id'] + offers)


def asked(c):
    """A wire for one thing: the session to seal, a file for the Mac, or one from there."""
    m = json.loads(c.makefile('rb', 0).readline())
    if m['do'] == 'give':
        for part in files.get(m['path'], []):
            time.sleep(part) if isinstance(part, int) else c.sendall(part)
    elif m['do'] == 'take' and m['name'] == 'nobody reads':
        c.sendall(b'{"ok":true}\n')
        time.sleep(20)
    elif m['do'] == 'take':
        c.sendall(b'{"ok":true}\n')
        while m['bytes'] > 0:
            m['bytes'] -= len(c.recv(MB))
        c.sendall(line({'ok': True, 'name': '../../\u202e.evil'}))
    else:                                                                               # a session without an end
        c.sendall(b'{"ok":true}\n')
        while True:
            c.sendall(bytes(MB))
    c.close()


def alone(what, c, n):
    try:
        what(c)
    except (OSError, ValueError) as e:
        print(n, e, flush=True)


n = 0
while True:
    c, who = s.accept()
    if n < len(tricks):
        alone(tricks[n], c, n)
        time.sleep(0.2)
        c.close()
    else:
        threading.Thread(target=alone, args=(stays if n == len(tricks) else asked, c, n), daemon=True).start()
    n += 1
