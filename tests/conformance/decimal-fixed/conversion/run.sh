#!/usr/bin/env sh
set -eu

# Explicit Decimal <-> Fixed[S] conversion (#1251, RFC-0015).
#
# `Decimal.from_fixed(value)` is the exact, canonicalizing back conversion;
# `Decimal.format(fixed, S)` observes the Fixed carrier at its static scale so
# the trailing zeroes Decimal identity erases become visible again. The
# positive corpus pins every rounding mode, both signs, and canonical
# observation after back-conversion. Refusals must exit 1, write no C, and
# match their golden. Both halves of the pair must agree on outcome, emitted C,
# checkpoints and scope HIR.

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
CASES="$ROOT/tests/conformance/decimal-fixed/conversion"
CC=${CC:-cc}
WORK=${KOFUN_DECIMAL_FIXED_CONVERSION_WORK:-"$ROOT/build/decimal-fixed-conversion"}
. "$ROOT/bootstrap/stage2/build.sh"

fail() {
    printf '%s\n' "FAIL: $*" >&2
    exit 1
}

command -v "$CC" >/dev/null 2>&1 || fail 'a C11 compiler is required'
command -v node >/dev/null 2>&1 || fail 'node is required for the pair check'
case $WORK in
    */decimal-fixed-conversion|*/decimal-fixed-conversion.*) ;;
    *) fail "work directory must end in decimal-fixed-conversion[.suffix]: $WORK" ;;
esac
rm -rf "$WORK"
mkdir -p "$WORK"

COMPILER="$WORK/kofun-stage2"
kofun_stage2_build "$ROOT" "$COMPILER"

for source in "$CASES"/*.kofun; do
    stem=$(basename "${source%.kofun}")
    output="$WORK/$stem.c"
    set +e
    "$COMPILER" --compile-outcome "$source" "$output" \
        "$WORK/$stem.ir" "$WORK/$stem.tokens" >"$WORK/$stem.actual" 2>"$WORK/$stem.internal"
    status=$?
    set -e
    test ! -s "$WORK/$stem.internal" || fail "$stem wrote internal stderr"
    if test -f "$CASES/$stem.stderr"; then
        test "$status" -eq 1 || fail "$stem exited $status instead of 1"
        test ! -e "$output" || fail "$stem emitted C"
        cmp "$CASES/$stem.stderr" "$WORK/$stem.actual" ||
            fail "$stem diagnostic differs from its golden"
        printf '%s\n' "PASS: refusal $stem"
        continue
    fi
    test -f "$CASES/$stem.stdout" || fail "$stem has neither a .stdout nor a .stderr golden"
    test "$status" -eq 0 || fail "$stem exited $status instead of 0"
    test -s "$output" || fail "$stem emitted no C"

    "$CC" -std=c11 -O2 -Wall -Wextra -Werror -pedantic \
        -I"$ROOT/bootstrap/stage2" "$output" -o "$WORK/$stem"
    "$WORK/$stem" >"$WORK/$stem.stdout"
    cmp "$CASES/$stem.stdout" "$WORK/$stem.stdout" ||
        fail "the positive $stem observation changed"
    printf '%s\n' "PASS: positive $stem (strict C11)"

    "$CC" -std=c11 -O1 -g -fno-omit-frame-pointer \
        -fsanitize=address,undefined -fno-sanitize-recover=all \
        -I"$ROOT/bootstrap/stage2" "$output" -o "$WORK/$stem.sanitized"
    ASAN_OPTIONS=detect_leaks=1 "$WORK/$stem.sanitized" \
        >"$WORK/$stem.sanitized.stdout"
    cmp "$CASES/$stem.stdout" "$WORK/$stem.sanitized.stdout" ||
        fail "the sanitized positive $stem observation changed"
    printf '%s\n' "PASS: positive $stem (ASan/UBSan, no leaks)"
done

node "$ROOT/tests/conformance/decimal-fixed/carrier/pair.mjs" \
    "$COMPILER" "$WORK/pair" "$CASES"/*.kofun

printf '%s\n' \
    'PASS: explicit Decimal/Fixed conversion, rounding, formatting, and refusals'
