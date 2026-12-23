#!/bin/sh
# Files sealed here must open with the official age tool, and the other way round. The promise behind it:
# if ciferOS disappears, your twelve words and three ordinary programs still open everything.
#   tests/interop.sh <build/work>
set -eu
cd "$(dirname "$0")/.."; W=${1:?}; T=$W/ciferctl; I=$W/interop; mkdir -p "$I/s"
words="legal winner thank year wave sausage worth useful legal winner thank yellow"      # a published test phrase
echo "$words" | "$T" key > "$I/key.txt"; grep -o 'age1pq1.*' "$I/key.txt" > "$I/recipient.txt"
if [ "$(echo "$words" | python3 -I "${RECOVER:-tools/recover.py}")" = "$(grep '^AGE-SECRET-KEY' "$I/key.txt")" ]; then echo "  ok    twelve words give the same key without ciferOS"
else echo "  FAIL  tools/recover.py makes another key than ciferOS"; exit 1; fi
head -c 300000 /dev/urandom > "$I/plain.bin"; "$T" seal "$I/recipient.txt" < "$I/plain.bin" > "$I/from-cifer.age"
# A tar inside a zstd frame, written by hand: stored blocks need no compressor.
python3 - > "$I/in.tar.zst" <<'P'
import io, struct, sys, tarfile
b = io.BytesIO()
with tarfile.open(fileobj=b, mode='w') as t:
    i = tarfile.TarInfo('Vault/note.txt'); d = b'still here\n'; i.size = len(d); t.addfile(i, io.BytesIO(d))
raw = b.getvalue(); out = b'\x28\xb5\x2f\xfd\x00\x38'
for at in range(0, len(raw), 1 << 16):
    part = raw[at:at + (1 << 16)]
    out += struct.pack('<I', len(part) << 3 | (at + len(part) >= len(raw)))[:3] + part
sys.stdout.buffer.write(out)
P
id=$("$T" session "$I/recipient.txt" "$I/s" < "$I/in.tar.zst"); mv -f "$I/s/$id.age" "$I/session.age"
echo 1 > "$I/.status"
"$T" vm --kernel "$W/parts/kernel" --initrd "$W/builder.img" --cmdline "console=hvc0 quiet cifer.step=age-interop.sh" --memory 1024 --cpus 2 --nat \
    --share "src=$PWD/tests:ro" --share "out=$I" --share "cache=$PWD/build/cache"
[ "$(cat "$I/.status")" = 0 ]
echo "$words" | "$T" open "$I/from-age.age" | cmp - "$I/plain.bin" && echo "  ok    ciferOS opens what age sealed"
