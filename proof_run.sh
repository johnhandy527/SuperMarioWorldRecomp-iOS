#!/bin/sh
# Build the pinned iOS descriptor twice and show what each variant does per
# frame. Run from this directory.
set -e
CC=${CC:-cc}
$CC -std=c11 -Iinclude smw_ios_game_harness.c hoststub.c proof.c -o proof_real
$CC -std=c11 -Iinclude -DSETUP_HOST smw_ios_game_harness.c hoststub.c proof.c -o proof_setup
echo "=== ROM-backed build (what a locally generated app would link)"
./proof_real 2>/dev/null
echo "=== SNESRECOMP_SETUP_HOST build (what .github/workflows/ios-app-build.yml compiles)"
./proof_setup 2>/dev/null
rm -f proof_real proof_setup