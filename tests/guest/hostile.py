#!/usr/bin/python3
"""Plays a desktop that has been taken over: it kills the honest helper, answers in its place, and tries to
break or fool the Mac on the other end of the wire. Tests only."""
import json
import os
import random
import socket
import subprocess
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
    lambda c: None, lambda c: None, lambda c: None,                                     # hangs up at once
]


def shout(c, seconds):
    end, lists = time.time() + seconds, [line({'event': 'windows', 'windows': [window(i + k) for i in range(40)]}) for k in range(2)]
    c.settimeout(1)
    while time.time() < end:
        c.sendall(lists[0] + lists[1])


n = 0
while True:
    c, who = s.accept()
    try:
        if n < len(tricks):
            tricks[n](c)
            time.sleep(0.2)
            c.close()
        elif n > len(tricks):                                                           # asked for the session to seal: sends for ever
            c.recv(4096)
            c.sendall(b'{"ok":true}\n')
            while True:
                c.sendall(bytes(1 << 20))
        else:                                                                           # says hello, shows its windows, then never answers again
            c.sendall(line({'event': 'windows', 'windows': [window(i) for i in range(5000)]}))
    except OSError as e:
        print(n, e, flush=True)
    n += 1
