#!/usr/bin/env bash
# Run inside the disposable x86-64 VM populated by test_linux.sh.
set -euo pipefail

trap_case() {
    local case=$1 message=$2 status=0
    "bin/$case-$mode" >out 2>err || status=$?
    [[ $status == 101 && ! -s out && $(wc -l <err) == 1 ]]
    grep -Fx "$message" err
}

# Exercise accept, cancel, rearm the same descriptor, read, write and EOF
# while a peer keeps the scheduler runnable. The outer timeout bounds hangs.
check_tcp() {
    local port signal byte reply
    "bin/tcp_park-$mode" | {
        read -r port
        echo "$port" >port
        for byte in A B C; do
            exec 3<>"/dev/tcp/127.0.0.1/$port"
            read -r signal
            [[ $signal == send ]]
            printf %s "$byte" >&3
            read -r -N1 reply <&3
            [[ $reply == "$byte" ]]
            exec 3>&-
        done
    }
    "bin/tcp_connect-$mode" "127.0.0.1:$(cat port)" refused
}

for mode in fast opt; do
    for cpu in baseline znver4; do
        readelf -h "bin/$cpu-$mode" | grep -E "Type: +DYN "
        readelf -lW "bin/$cpu-$mode" >headers
        grep -Fq /lib64/ld-linux-x86-64.so.2 headers
        grep -Eq "GNU_STACK .* RW " headers
    done
    "bin/baseline-$mode"
    "bin/arena_list-$mode"
    INGOT_TASK_WORKERS=2 "bin/channel_waiters-$mode"
    INGOT_KERNEL_WORKERS=4 "bin/map_reduce_workers-$mode"
    trap_case overflow_traps "overflow_traps.ingot:7:12: trap T03: integer overflow in +"
    trap_case stack_exhausted "<runtime>:0:0: trap T11: stack exhausted"
    mkdir "tree-$mode"
    printf 'alpha\nbeta\n' >expected
    "bin/itee-$mode" "tree-$mode/file" <expected >out
    cmp expected out
    cmp expected "tree-$mode/file"
    "bin/igrep-$mode" -r beta "tree-$mode" >out
    printf 'tree-%s/file:beta\n' "$mode" | cmp - out
    check_tcp
    echo "Linux runtime passed ($mode)"
done

# Run each selected test in a new process with a fresh filesystem root.
printf ambient >outside
while read -r name count; do
    for ((i=0; i<count; i++)); do
        root=$(mktemp -d)
        if [[ $name == rooted && $i == 1 ]]; then
            mkdir "$root/sub"
            printf inside >"$root/sub/input"
            ln -s "$PWD/outside" "$root/leaf"
            ln -s "$PWD" "$root/via"
            ln -s sub/input "$root/alias"
        fi
        "bin/$name" "$i" "$root" 39 </dev/null || {
            echo "$name test $i failed" >&2
            exit 1
        }
        if [[ $name == rooted && $i == 1 ]]; then
            [[ $(cat "$root/sub/output") == rooted && $(cat outside) == ambient ]]
        fi
    done
    echo "$name passed ($count tests)"
done <bin/cases
