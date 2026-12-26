#!/usr/bin/env bash
# Exercise the x86-64 Linux compiler host locally with Apple's container CLI.
# Run "container system start" first. Only the first image pull needs a network.
set -euo pipefail
cd "$(dirname "$0")/.."

# Send source files over stdin. Keep Cargo output in the disposable Linux VM,
# separate from the host's binaries. No host directory is mounted.
COPYFILE_DISABLE=1 tar --no-xattrs --exclude=target -cf - \
    Cargo.toml Cargo.lock crates std conformance docs/impl/diagnostics.md |
    container run --rm -i --platform linux/amd64 --rosetta --network none \
        --cpus 4 --memory 4G docker.io/library/rust:1.100.1-slim-bookworm sh -ec '
        mkdir /ingot
        cd /ingot
        tar -xf -
        rustc -vV | grep -Fx "host: x86_64-unknown-linux-gnu"
        test "$(getconf PAGESIZE)" = 4096
        export CARGO_PROFILE_DEV_DEBUG=0 CARGO_INCREMENTAL=0 CARGO_BUILD_JOBS=2
        cargo test --locked --offline -p ingot-targets --lib
        cargo test --locked --offline -p ingot-driver --test cli --test reports \
            --test packages --test runner_self_test -- \
            the_target_selects simd_aliases_and_scalar_target_fields an_unknown_target \
            all_targets check_only_targets targets_reports linux_target_selection \
            other_target_is_skipped
        target/debug/ingot targets
        target/debug/ingot check --json conformance/types/target_fields.ingot
    '
