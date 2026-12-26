#!/usr/bin/env bash
# Exercise the x86-64 Linux compiler host locally with Apple's container CLI.
# Run "container system start" first. The tests run without a network.
set -euo pipefail
cd "$(dirname "$0")/.."

linux=(container run --rm --platform linux/amd64 --rosetta --network none)
if [[ $# == 1 && $1 == --native ]]; then
    image=${INGOT_LINUX_IMAGE:-localhost/ingot-linux:rust-1.100.1-llvm22-bookworm}
    if ! container image inspect "$image" >/dev/null 2>&1; then
        echo "Prepare the local LLVM image with scripts/prepare_linux.sh first." >&2
        exit 1
    fi
    COPYFILE_DISABLE=1 tar --no-xattrs --exclude=target -cf - \
        Cargo.toml Cargo.lock crates std conformance packages examples docs/impl/diagnostics.md \
        scripts/linux_native.sh |
        "${linux[@]}" -i --cpus 4 --memory 6G --entrypoint /bin/sh "$image" -ec '
            mkdir /ingot
            cd /ingot
            tar -xf -
            export CARGO_BUILD_JOBS=3 CARGO_PROFILE_RELEASE_LTO=off CARGO_PROFILE_RELEASE_CODEGEN_UNITS=8
            exec bash scripts/linux_native.sh
        '
    exit
elif [[ $# != 0 ]]; then
    echo "usage: $0 [--native]" >&2
    exit 2
fi

# Use the host's pinned LLVM to produce objects without a Linux sysroot.
# Include both a main with exports and an exports-only compilation unit.
cargo build --release --locked --offline -p ingot-driver --bin ingot
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
image=docker.io/library/rust:1.100.1-slim-bookworm
mkdir "$work/objects" "$work/bin" "$work/sysroot"
for cpu in baseline znver4; do
    for mode in fast opt; do
        flags=(--emit=obj --target "x86_64-linux-$cpu")
        if [[ $mode == fast ]]; then flags+=(--fast); fi
        for source in c_abi sysv; do
            target/release/ingot build "${flags[@]}" "crates/driver/tests/ir/$source.ingot" \
                -o "$work/objects/$cpu-$mode-$source.o"
        done
    done
done

# Copy only the glibc and GCC link inputs from the same image that will
# execute the programs. Dereference library symlinks inside the VM.
"${linux[@]}" "$image" sh -ec '
    lib=usr/lib/x86_64-linux-gnu
    gcc=usr/lib/gcc/x86_64-linux-gnu/12
    tar -chf - "$lib"/Scrt1.o "$lib"/crti.o "$lib"/crtn.o "$lib"/libc.so* \
        "$lib"/libc_nonshared.a "$lib"/libm.so* "$lib"/libmvec.so* "$lib"/libpthread.* \
        "$lib"/libgcc_s.so.1 "$lib"/ld-linux-x86-64.so.2 usr/lib64/ld-linux-x86-64.so.2 \
        "$gcc"/crtbegin*.o "$gcc"/crtend*.o "$gcc"/libgcc*
' | tar -xf - -C "$work/sysroot"
ln -s usr/lib "$work/sysroot/lib"
ln -s usr/lib64 "$work/sysroot/lib64"
export INGOT_LINUX_SYSROOT="$work/sysroot"
export INGOT_LINUX_LD="${INGOT_LINUX_LD:-/opt/homebrew/opt/lld@22/bin/ld.lld}"

for mode in fast opt; do
    flags=(build)
    if [[ $mode == fast ]]; then flags+=(--fast); fi
    for cpu in baseline znver4; do
        target/release/ingot "${flags[@]}" --target "x86_64-linux-$cpu" \
            conformance/concurrency/spawn_join.ingot -o "$work/bin/$cpu-$mode"
    done
    for source in conformance/concurrency/{stack_exhausted,channel_waiters,map_reduce_workers}.ingot \
        conformance/arith/overflow_traps.ingot conformance/programs/arena_list.ingot \
        crates/driver/tests/data/{tcp_park,tcp_connect}.ingot examples/{itee,igrep}; do
        target/release/ingot "${flags[@]}" --target x86_64-linux-baseline \
            "$source" -o "$work/bin/$(basename "$source" .ingot)-$mode"
    done
done

cargo run --release --locked --offline -p ingot-driver --example linux_tests -- \
    "$work/bin" >"$work/bin/cases"

# Send source files over stdin. Keep Cargo output in the disposable Linux VM,
# separate from the host's binaries. No host directory is mounted.
COPYFILE_DISABLE=1 tar --no-xattrs --exclude=target --exclude="*.ll" -cf - \
    Cargo.toml Cargo.lock crates std conformance docs/impl/diagnostics.md \
    scripts/linux_runtime.sh -C "$work" objects bin |
    "${linux[@]}" -i --cpus 4 --memory 4G "$image" sh -ec '
        mkdir /ingot
        cd /ingot
        tar -xf -
        rustc -vV | grep -Fx "host: x86_64-unknown-linux-gnu"
        test "$(getconf PAGESIZE)" = 4096

        # Require PIC, complete symbol resolution and a valid Linux link
        # for both profiles. Only the baseline is safe to run under Rosetta.
        for mode in fast opt; do
            level=-O2
            if [ "$mode" = fast ]; then level=-O0; fi
            for source in c_abi sysv; do
                gcc -std=gnu11 -Wall -Werror -fPIC "$level" -c \
                    "crates/driver/tests/ir/$source.c" -o "$source.o"
            done
            for cpu in baseline znver4; do
                set -- objects/"$cpu-$mode-"*.o
                test "$#" = 2
                for obj do
                    readelf -h "$obj" | grep -Eq "Type: +REL "
                    readelf -h "$obj" | grep -Eq "Machine: .*X86-64"
                    readelf -SW "$obj" > sections
                    grep -Fq " .eh_frame " sections
                    grep -Fq " .debug_line " sections
                    grep -Fq " .note.GNU-stack " sections
                done
                gcc -shared -Wl,-z,defs,-z,text "$@" c_abi.o sysv.o -o oracle.so
                gcc -pie -Wl,-z,text "$@" c_abi.o sysv.o -o oracle
                echo "Linked $cpu ($mode)"
                if [ "$cpu" = baseline ]; then
                    ./oracle
                    ./oracle bounds
                    echo "System V AMD64 interop passed ($mode)"
                fi
            done
        done

        timeout 60 bash scripts/linux_runtime.sh

        export CARGO_PROFILE_DEV_DEBUG=0 CARGO_INCREMENTAL=0 CARGO_BUILD_JOBS=2
        cargo test --locked --offline -p ingot-targets --lib
        cargo test --locked --offline -p ingot-codegen --lib -- c_abi:: llvm::tests llvm::linux::tests
        cargo test --locked --offline -p ingot-driver --test cli --test reports \
            --test packages --test runner_self_test -- \
            the_target_selects simd_aliases_and_scalar_target_fields an_unknown_target \
            all_targets unsupported_executables linux_elf targets_reports linux_target_selection \
            other_target_is_skipped
        target/debug/ingot targets
        target/debug/ingot check --json conformance/types/target_fields.ingot
    '
