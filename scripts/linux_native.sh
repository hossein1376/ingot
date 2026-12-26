#!/usr/bin/env bash
# Run from a Linux checkout or the offline VM populated by test_linux.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
rustc -vV | grep -Fx 'host: x86_64-unknown-linux-gnu'
test "$(getconf PAGESIZE)" = 4096
clang=/usr/lib/llvm-22/bin/clang
if [[ ! -x $clang ]]; then clang=/usr/bin/clang-22; fi
"$clang" --version
cargo_args=(--locked --offline --release -p ingot-driver)
cargo test "${cargo_args[@]}" --test runner_self_test --test test_cmd --test cli --test codegen_ir \
    --test reports --test packages -- missing_linux_linker selecting_one_case linux_elf targets_reports \
    linux_target_selection execution_commands_reject performance:: optimized_cost_matches \
    c_abi_links_independent bulk_returns_stay_in_memory metadata_classifies \
    fs_uses_the_test_directory fs_reads_byte_paths itee_duplicates scheduler_workers:: \
    streams_lend_live_buffers positional_read_retains --test-threads=3
cargo test "${cargo_args[@]}" --test reproducible
cargo test "${cargo_args[@]}" --test conformance -- --nocapture

# The baseline runs everywhere. Inspect the same wide SIMD workload in both
# builds, but run Zen 4 code only on a matching processor with AVX-512 enabled.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$clang" -march=native -dM -E -x c /dev/null >"$work/features"
run_zen4=false
if grep -q '^#define __znver4__ ' "$work/features" &&
    grep -q '^#define __AVX512F__ ' "$work/features"; then
    run_zen4=true
fi
for mode in fast opt; do
    flags=(build)
    if [[ $mode == fast ]]; then flags+=(--fast); fi
    for cpu in baseline znver4; do
        exe="$work/$cpu-$mode"
        target/release/ingot "${flags[@]}" --target "x86_64-linux-$cpu" \
            conformance/simd/load_tail.ingot -o "$exe"
        objdump -d "$exe" >"$exe.s"
        if [[ $cpu == znver4 ]]; then
            grep -Eq '%zmm[0-9]' "$exe.s"
            if [[ $run_zen4 == false ]]; then
                echo "Zen 4 ($mode) inspected only. Execution requires a Zen 4 host."
                continue
            fi
        elif grep -Eq '%[yz]mm[0-9]' "$exe.s"; then
            echo "Unexpected wide registers in the SSE2 baseline" >&2
            exit 1
        fi
        "$exe"
        echo "Executed $cpu ($mode)"
    done
done
