#!/usr/bin/env python3
"""Your twelve words, turned into an age key. For the day ciferOS no longer exists.

    python3 recover.py > key.txt
    age -d -i key.txt "ciferOS session 7F3A-9C2E.age" | zstd -dc | tar x

It needs nothing but Python, and shares no code with ciferOS. Do it on a computer you trust: whoever has
key.txt can open everything you sealed. A session in several parts is one file cut into pieces, so join
them first, in order:  cat "… part 1 of 3.age" "… part 2 of 3.age" "… part 3 of 3.age" > session.age
"""
import getpass
import hashlib
import sys

LETTERS = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l'


def bech32(name, data):
    """BIP 173, as age uses it: without the limit on length."""
    def check(values):
        c = 1
        for v in values:
            top, c = c >> 25, (c & 0x1ffffff) << 5 ^ v
            for i, g in enumerate((0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3)):
                c ^= g if top >> i & 1 else 0
        return c
    bits = ''.join('{:08b}'.format(b) for b in data)
    five = [int(bits[i:i + 5].ljust(5, '0'), 2) for i in range(0, len(bits), 5)]
    start = [ord(x) >> 5 for x in name] + [0] + [ord(x) & 31 for x in name]
    end = check(start + five + [0] * 6) ^ 1
    return name + '1' + ''.join(LETTERS[v] for v in five + [end >> 5 * (5 - i) & 31 for i in range(6)])


def key(words):
    """BIP 39: the words become a seed. Its first half is the age key."""
    seed = hashlib.pbkdf2_hmac('sha512', ' '.join(words).encode(), b'mnemonic', 2048)
    return bech32('age-secret-key-pq-', seed[:32]).upper()


if __name__ == '__main__':
    typed = getpass.getpass('Your twelve words: ', sys.stderr) if sys.stdin.isatty() else sys.stdin.readline()
    words = typed.lower().split()
    if len(words) != 12:
        sys.exit('There are twelve words, written out in full. You typed %d.' % len(words))
    print(key(words))
