#!/bin/sh
# The checks, side by side. ./build.sh test runs all of them but one: nat, which has to be asked for by name.
#   tests/run.sh <build/work> [only these...]
# Nothing here touches the real Tor network or CIFER Vault: both are played by stand-ins on this Mac. It needs node.
# Whoever has more can put it to work: CIFER_SDK is a folder with CIFER's own SDK, CIFER_VAULT_SERVER a command that
# starts another server in place of tests/mock-vault.mjs, with the same options and the same first line.
set -u
cd "$(dirname "$0")/.."; C=$PWD; W=${1:?}; shift; P=$W/parts; L=$W/checks/$(date +%H%M%S); T=$W/ciferctl; ONLY="$*"
mkdir -p "$L"
# nat tries the real network card (tests/run.sh build/work nat). It makes one connection to 1.1.1.1.
run() { n=$1; shift; case " $ONLY " in "  "|*" $n "*) ;; *) return;; esac; ( "$@" > "$L/$n.log" 2>&1; echo $? > "$L/$n.code" ) & }
units() { H=$C/app/.build/home; swift test --package-path app --scratch-path app/.build-test --cache-path "$H" --config-path "$H" --security-path "$H"; }
sdk() { [ -f "${CIFER_SDK:-}/client.mjs" ] || { echo " : Test skipped - set CIFER_SDK to check the stand-in with CIFER's own SDK"; return 0; }; node --test tests/mock-vault.test.mjs; }

case " $ONLY " in *" nat "*) run nat "$T" attack-nat "$P";; esac
run units units; run sdk sdk; run plain sh tests/plain.sh "$C/build/out/ciferOS.app" "$W/dev/ciferOS.app"; run signed python3 tests/signed.py "$C/build/cache"; run update python3 tests/update.py; run age sh tests/interop.sh "$W"; run gateway "$T" attack-gateway "$P"; run bridge "$T" attack-bridge "$P"; run memory "$T" attack-memory "$P"
wait
run desktop "$T" attack-desktop "$P" tests/guest "${IDLE:-30}"; run life "$T" attack-life "$P" tests/guest; run hostile "$T" attack-hostile "$P" tests/guest; run office "$T" attack-office "$P" tests/guest
wait
run app python3 tests/app.py "$W"
wait

bad=0
for f in "$L"/*.code; do
    n=$(basename "$f" .code); ok=$(grep -c '^  ok ' "$L/$n.log"); [ "$n" = units ] && ok=$(sed -n 's/.*Executed \([0-9]*\) tests.*/\1/p' "$L/$n.log" | tail -1); [ "$n" = sdk ] && ok=$(sed -n 's/^[^a-z]*pass \([0-9]*\).*/\1/p' "$L/$n.log")
    skip=$(sed -n 's/.* : Test skipped - /        skipped: /p' "$L/$n.log" | sort | uniq)
    if [ "$(cat "$f")" = 0 ]; then printf '  ok    %-9s %s checks\n' "$n" "${ok:-0}"; [ -z "$skip" ] || echo "$skip"; else bad=1; printf '  FAIL  %-9s\n' "$n"; grep -E 'FAIL|error:|not ok' "$L/$n.log" | head -12; fi
done
if [ $bad = 0 ]; then echo "All of it passes. The details are in $L"; else echo "Something fails. The details are in $L"; exit 1; fi
