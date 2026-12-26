#!/usr/bin/env bash
# Exercise the x86-64 Linux compiler host locally with Apple's container CLI.
# Run "container system start" first. Only the first image pull needs a network.
set -euo pipefail
cd "$(dirname "$0")/.."

# Use the host's pinned LLVM to produce objects without a Linux sysroot.
# Include both a main with exports and an exports-only compilation unit.
cargo build --release --locked --offline -p ingot-driver --bin ingot
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/objects"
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

# Send source files over stdin. Keep Cargo output in the disposable Linux VM,
# separate from the host's binaries. No host directory is mounted.
COPYFILE_DISABLE=1 tar --no-xattrs --exclude=target -cf - \
    Cargo.toml Cargo.lock crates std conformance docs/impl/diagnostics.md \
    -C "$work" objects |
    container run --rm -i --platform linux/amd64 --rosetta --network none \
        --cpus 4 --memory 4G docker.io/library/rust:1.100.1-slim-bookworm sh -ec '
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

        export CARGO_PROFILE_DEV_DEBUG=0 CARGO_INCREMENTAL=0 CARGO_BUILD_JOBS=2
        cargo test --locked --offline -p ingot-targets --lib
        cargo test --locked --offline -p ingot-codegen --lib -- c_abi:: llvm::tests
        cargo test --locked --offline -p ingot-driver --test cli --test reports \
            --test packages --test runner_self_test -- \
            the_target_selects simd_aliases_and_scalar_target_fields an_unknown_target \
            all_targets unsupported_executables linux_elf targets_reports linux_target_selection \
            other_target_is_skipped
        target/debug/ingot targets
        target/debug/ingot check --json conformance/types/target_fields.ingot
    '
