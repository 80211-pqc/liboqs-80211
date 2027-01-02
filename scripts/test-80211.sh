#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Build and test the parts of liboqs that 80211-PQC uses:
#   - ML-KEM-512 and ML-KEM-768 with the options of the OpenWrt package
#   - Kyber768 with the scalar matacc implementation. liboqs prefers the AVX2 and
#     AArch64 implementations over matacc, so they are turned off for this build.
#     The NEON code of matacc (-DNEON) has no basemul() and does not link yet.
#
# Usage: scripts/test-80211.sh [test|arm64|asan|ubsan|ct|bench]
#   test   build and test on this machine (default)
#   arm64  cross-compile for AArch64 and test under QEMU
#   asan   the same tests as "test" with AddressSanitizer
#   ubsan  the same tests as "test" with UndefinedBehaviorSanitizer
#   ct     constant-time test of ML-KEM with Valgrind
#   bench  speed and peak memory; the numbers never fail the run
#
# CC selects the compiler. BUILD_ROOT selects the build directory.

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
SRC=$PWD
MODE=${1:-test}
ROOT=${BUILD_ROOT:-$SRC/build-80211/$MODE}
MLKEM="ML-KEM-512 ML-KEM-768"

# The signature tests do not build without warnings when no signature is enabled.
TARGETS="test_kem kat_kem vectors_kem test_kem_mem speed_kem test_hash test_aes test_sha3"

# configure_and_build <name> <algorithms> [cmake option]...
configure_and_build() {
    local name=$1 dir=$ROOT/$1 algs=$2
    shift 2
    mkdir -p "$ROOT"
    if ! { cmake -GNinja -S "$SRC" -B "$dir" -DOQS_MINIMAL_BUILD="$algs" \
            -DOQS_STRICT_WARNINGS=ON -DBUILD_SHARED_LIBS=OFF "$@" &&
            ninja -C "$dir" $TARGETS; } > "$dir.log" 2>&1; then
        tail -n 60 "$dir.log" >&2
        exit 1
    fi
    echo "Built $name"
}

# A test that is skipped also exits with 0, so check what was built first.
require_enabled() {
    local header=$ROOT/$1/include/oqs/oqsconfig.h option
    shift
    for option in "$@"; do
        grep -q "^#define OQS_ENABLE_KEM_$option 1" "$header" || {
            echo "$option is not enabled in $header" >&2
            exit 1
        }
    done
}

# check_kem <name> <KEM> [emulator]...: round trips and known answers
check_kem() {
    local dir=$ROOT/$1 kem=$2 expected actual
    shift 2
    "$@" "$dir/tests/test_kem" "$kem" > "$dir/test_kem.log" 2>&1 || {
        cat "$dir/test_kem.log" >&2
        exit 1
    }
    expected=$(python3 -c 'import json, sys
print(json.load(open("tests/KATs/kem/kats.json"))[sys.argv[1]]["single"])' "$kem")
    actual=$("$@" "$dir/tests/kat_kem" "$kem" | sha256sum | cut -d' ' -f1)
    if [ "$expected" != "$actual" ]; then
        echo "$kem: known answers do not match in $dir" >&2
        exit 1
    fi
    echo "$kem ($(basename "$dir")): round trips and known answers match"
}

run_pytest() {
    local dir=$ROOT/$1
    shift
    mkdir -p tmp
    OQS_BUILD_DIR=$dir python3 -m pytest -q --numprocesses=auto \
        --algs="${MLKEM// /,}" "$@"
}

build_all() {
    configure_and_build mlkem "KEM_ml_kem_512;KEM_ml_kem_768" "$@"
    require_enabled mlkem ml_kem_512 ml_kem_768
    configure_and_build matacc "KEM_kyber_768" -DOQS_ENABLE_KEM_kyber_768_matacc=ON \
        -DOQS_ENABLE_KEM_kyber_768_avx2=OFF -DOQS_ENABLE_KEM_kyber_768_aarch64=OFF "$@"
    require_enabled matacc kyber_768 kyber_768_matacc
    if grep -qE '^#define OQS_ENABLE_KEM_kyber_768_(avx2|aarch64) 1' \
        "$ROOT/matacc/include/oqs/oqsconfig.h"; then
        echo "Another implementation is preferred over matacc" >&2
        exit 1
    fi
}

test_native() {
    local kem
    build_all -DOQS_USE_OPENSSL=ON "$@"
    for kem in $MLKEM; do
        check_kem mlkem "$kem"
    done
    check_kem matacc Kyber768
    # NIST ACVP and Wycheproof vectors are downloaded on the first run.
    run_pytest mlkem tests/test_acvp_vectors.py tests/test_wycheproof_vectors.py \
        tests/test_kat.py tests/test_cmdline.py::test_kem tests/test_hash.py
}

case $MODE in
test)
    test_native
    run_pytest mlkem tests/test_binary.py tests/test_mem.py tests/test_leaks.py
    ;;
arm64)
    build_all -DOQS_USE_OPENSSL=OFF \
        -DCMAKE_TOOLCHAIN_FILE="$SRC/.CMake/toolchain_arm64.cmake"
    for kem in $MLKEM; do
        check_kem mlkem "$kem" qemu-aarch64-static -L /usr/aarch64-linux-gnu
    done
    check_kem matacc Kyber768 qemu-aarch64-static -L /usr/aarch64-linux-gnu
    ;;
asan)
    CC=${CC:-clang} test_native -DCMAKE_BUILD_TYPE=Debug -DUSE_SANITIZER=Address
    ;;
ct)
    # Upstream's tool. It builds in build_valgrind_* and keeps logs in tests/ct_tooling.
    for target in generic haswell; do
        for kem in $MLKEM; do
            tests/ct_tooling/ct_test.sh valgrind "${CC:-gcc}" "$target" -O0 "$kem"
        done
    done
    ;;
ubsan)
    export UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1
    CC=${CC:-clang} test_native -DCMAKE_BUILD_TYPE=Debug -DUSE_SANITIZER=Undefined
    ;;
bench)
    build_all -DOQS_USE_OPENSSL=ON
    for kem in $MLKEM; do
        "$ROOT/mlkem/tests/speed_kem" -d 3 "$kem"
        for op in 0 1 2; do
            # 0: key generation, 1: encapsulation, 2: decapsulation
            valgrind --tool=massif --stacks=yes --massif-out-file="$ROOT/massif.out" \
                "$ROOT/mlkem/tests/test_kem_mem" "$kem" "$op" > /dev/null 2>&1
            echo "$kem operation $op: peak heap and stack (bytes):" \
                "$(awk -F= '/^mem_heap_B|^mem_stacks_B/ { v[$1] = $2 }
                    /^mem_stacks_B/ { s = v["mem_heap_B"] + $2; if (s > m) m = s }
                    END { print m }' "$ROOT/massif.out")"
        done
    done
    ninja -C "$ROOT/matacc" speed_kyber768_impls > /dev/null
    "$ROOT/matacc/tests/speed_kyber768_impls"
    ;;
*)
    sed -n '/^# Usage/,/^$/p' "$0" >&2
    exit 2
    ;;
esac
