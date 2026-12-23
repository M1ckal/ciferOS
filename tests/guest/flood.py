#!/usr/bin/python3
"""Plays a program in the desktop that wants all the wires. Tests only.
   flood.py doors N         N connections at once through the doors every app uses, and holds them
   flood.py wires N         the same, straight to the Mac, around the doors
   flood.py churn-doors S   opens and drops as fast as it can for S seconds
   flood.py churn-wires S   the same, around the doors"""
import multiprocessing
import socket
import sys
import time

how, n = sys.argv[1], int(sys.argv[2])


def wire():
    s = socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM)
    s.settimeout(2)
    s.connect((2, 9150))
    return s


def door(i=0):
    s = socket.create_connection(('127.0.0.1', 9150 if i % 2 else 9050), 2)
    s.sendall(b'\x05\x01\x00')      # the first words of a SOCKS conversation: from here on it needs a wire
    return s


def churn(count, one):
    end, n_done = time.time() + n, 0
    while time.time() < end:
        try:
            one().close()
            n_done += 1
        except OSError:
            pass
    count.put(n_done)


if how.startswith('churn'):
    q = multiprocessing.Queue()
    for _ in range(6):
        multiprocessing.Process(target=churn, args=(q, door if how == 'churn-doors' else wire), daemon=True).start()
    print(sum(q.get() for _ in range(6)), flush=True)
else:
    held = []
    for i in range(n):
        try:
            held.append(wire() if how == 'wires' else door(i))
        except OSError:
            break
    print(len(held), flush=True)
    time.sleep(60)
