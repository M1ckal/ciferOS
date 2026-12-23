#!/bin/sh
# swift build without the noise. Shows errors and warnings once each, and fails when the build fails.
#   build/swift.sh <arguments for swift build>
A=$(cd "$(dirname "$0")/../app" && pwd); H=$A/.build/home      # what the compiler would otherwise leave in your Library
mkdir -p "$H/tmp"; export TMPDIR="$H/tmp"                       # and in the Mac's temporary folder
L=$(mktemp "$TMPDIR/log.XXXXXX"); trap 'rm -f "$L"' EXIT
if swift build --package-path "$A" --cache-path "$H" --config-path "$H" --security-path "$H" "$@" > "$L" 2>&1; then R=0; else R=1; fi
sed 's/\x1b\[[0-9;]*m//g; s/ \[#.*//; s/: FixIt(.*//' "$L" | grep -E "^(/.*(error|warning):|error:|warning:)" | grep -v "failed with a nonzero exit code" | sort -u | cut -c1-400 | head -24
exit $R
