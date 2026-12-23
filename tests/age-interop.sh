#!/bin/sh
# Runs inside the build machine: the real age tool against files made by ciferOS, both ways.
set -eu
apk add -q --no-progress --cache-dir /cache/apk age zstd
echo "age $(age --version)"
cd /out
age -d -i key.txt from-cifer.age | cmp - plain.bin && echo "  ok    age opens what ciferOS sealed"
age -R recipient.txt -o from-age.age plain.bin
[ "$(age -d -i key.txt session.age | zstd -dc | tar xOf - Vault/note.txt)" = "still here" ] && echo "  ok    a sealed session opens with age, zstd and tar"
