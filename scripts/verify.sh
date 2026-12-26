#!/usr/bin/env bash
# Gate for the Ingot compiler workspace. Run it from anywhere; it cds to the repo
# root. The last line is `== verify: PASS` or `== verify: FAIL`, and the exit status
# is 0 only for PASS.
#
# Gate 3 includes the conformance ratchet. It checks both native pipelines,
# the list of expected passes and the absence of skips in one pass.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
fail=0
gate() { if [ "$1" -ne 0 ]; then echo "   FAILED: $2"; fail=1; else echo "   ok"; fi; }

echo "== base $(git rev-parse --short HEAD 2>/dev/null || echo unknown)"

echo "== 1 fmt";        cargo fmt --all --check >/dev/null 2>&1; gate $? "cargo fmt --all --check"

echo "== 2 clippy";     cargo clippy --workspace --all-targets --release -q -- -D warnings 2>&1 | tail -30
                        gate "${PIPESTATUS[0]}" "clippy -D warnings"

echo "== 3 cargo test"; out=$(cargo test --workspace --release 2>&1); rc=$?
                        echo "$out" | grep -E '^test result|FAILED|panicked|^error' | sort | uniq -c
                        if [ $rc -ne 0 ]; then echo "$out" | tail -60; fi
                        gate $rc "cargo test --workspace"

echo "== 4 release build"
if ! cargo build --workspace --release --locked -q; then
  echo "   FAILED: cargo build --workspace --release"
  echo "== verify: FAIL"
  exit 1
fi

# 5: three runs of `ingot check --json` per conformance entry must be byte-identical.
# Rust's HashMap seeds differ per process, so any order leak shows up here.
# Timing fields ("ms") are zeroed first: tools.md §1 exempts them.
echo "== 5 determinism"
bad=0; n=0
for entry in conformance/*/*; do
  case "$entry" in *.fixed.ingot) continue;; *.ingot) ;; *) [ -d "$entry" ] || continue;; esac
  n=$((n+1))
  a=$(./target/release/ingot check --json "$entry" 2>&1 | sed -E 's/"ms":[0-9]+/"ms":0/g' | shasum)
  for _ in 1 2; do
    b=$(./target/release/ingot check --json "$entry" 2>&1 | sed -E 's/"ms":[0-9]+/"ms":0/g' | shasum)
    if [ "$a" != "$b" ]; then echo "   nondeterministic: $entry"; bad=1; break; fi
  done
done
echo "   $n entries checked"; gate $bad "determinism"

echo "== verify: $([ $fail -eq 0 ] && echo PASS || echo FAIL)"
exit $fail
