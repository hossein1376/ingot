#!/usr/bin/env python3
"""Compare iserve modes on macOS, including a controlled storage stall."""

import argparse
import asyncio
import ctypes
import math
import os
import random
import select
import shutil
import socket
import struct
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
MIB = 1 << 20
DATA = random.Random(173).randbytes(8 * MIB)
MODES = ["sequential", "sync", "pooled"]
# Session count, file size in bytes. Probes use HEAD, other requests use GET.
CASES = {"single": (1, len(DATA)), "small": (128, 16384),
         "bulk": (16, 4 * MIB), "slow": (2, len(DATA)),
         "delayed": (2, 65536), "saturated": (32, 16384),
         "resets": (257, 65536), "shutdown": (1, 65536)}


def build(tmp, instrument):
    std = ROOT / "std"
    exe = tmp / ("instrumented" if instrument else "iserve")
    if instrument:
        # Isolate the two probes from both the production CLI and throughput runs.
        std = Path(shutil.copytree(std, tmp / "std"))
        os_src = std / "sys/posix.ingot"
        src = os_src.read_text()
        call = "let n = pread(fd, buf, count, offset);"
        if src.count(call) != 1:
            raise RuntimeError("could not instrument pread")
        os_src.write_text(src.replace(call, '''
            if offset == 0 {
                if (os_file_size(fd) catch _ => -1) == 16384 {
                    os_sleep_ns(10000000);
                } else {
                    _ = os_write_bytes(2, "R");
                    os_sleep_ns(80000000);
                }
            }
            ''' + call))
        rt = std / "sys/rt.ingot"
        src = rt.read_text()
        wake = "fn wake(event: Event, key: *u8) {"
        if src.count(wake) != 1:
            raise RuntimeError("could not instrument timer wake")
        rt.write_text(src.replace(wake, wake + '''
    if event == .select_wait { _ = os_write(2, "T".ptr, 1); }
'''))
    subprocess.run([INGOT, "build", ROOT / "examples/iserve", "-o", exe],
                   env={**os.environ, "INGOT_STD": str(std)}, check=True)
    return exe


def marker(proc, expected):
    if not select.select([proc.stderr], [], [], 5)[0] or proc.stderr.read(1) != expected:
        raise RuntimeError(f"missing marker {expected!r}")
    return time.perf_counter()


def fd_count(pid):
    # Darwin PROC_PIDLISTFDS, each proc_fdinfo is two 32-bit words.
    buf = ctypes.create_string_buffer(4096)
    used = ctypes.CDLL("/usr/lib/libproc.dylib").proc_pidinfo(pid, 1, 0, buf, len(buf))
    if used <= 0 or used >= len(buf) or used % 8:
        raise RuntimeError("failed to count server descriptors")
    return used // 8


async def request(port, body, head=False):
    reader, writer = await asyncio.open_connection("127.0.0.1", port)
    method = b"HEAD" if head else b"GET"
    writer.write(method + b" /file HTTP/1.1\r\nHost: localhost\r\n\r\n")
    await writer.drain()
    fields = (await reader.readuntil(b"\r\n\r\n")).lower().split(b"\r\n")
    if not fields[0].startswith(b"http/1.1 200 ") or f"content-length: {len(body)}".encode() not in fields:
        raise ValueError(f"incorrect response {fields!r}")
    return reader, writer


async def receive(pair, body):
    reader, writer = pair
    if await reader.readexactly(len(body)) != body or await reader.read(1):
        raise ValueError("wrong body or missing EOF")
    writer.close()
    await writer.wait_closed()


async def workload(proc, port, case, body, total, start):
    async def get(head=False):
        before = time.perf_counter()
        await receive(await request(port, body, head), b"" if head else body)
        return 1000 * (time.perf_counter() - before)

    if case in ("slow", "delayed"):
        peer = await request(port, body)
        if case == "delayed":
            marker(proc, b"R")

        async def finish():
            if case == "slow":
                await asyncio.sleep(0.1)
            await receive(peer, body)

        _, probe = await asyncio.gather(finish(), get(True))
        return [probe], 0

    if case == "shutdown":
        reader, writer = await request(port, body)
        marker(proc, b"R")
        timer = marker(proc, b"T")
        prefix = await reader.read()
        if not body.startswith(prefix):
            raise ValueError("corrupt body during shutdown")
        writer.close()
        await writer.wait_closed()
        return [1000 * (timer - start)], 0

    if case == "resets":
        samples = []
        counts = []
        for i in range(total - 1):
            before = time.perf_counter()
            _, writer = await request(port, body)
            if i in (15, total - 2):
                counts.append(fd_count(proc.pid))
            sock = writer.get_extra_info("socket")
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
            writer.transport.abort()
            samples.append(1000 * (time.perf_counter() - before))
        await get()
        return samples, counts
    return await asyncio.gather(*(get() for _ in range(total))), 0


def reap(proc):
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        pid, status, usage = os.wait4(proc.pid, os.WNOHANG)
        if pid:
            proc.returncode = os.waitstatus_to_exitcode(status)
            out, err = proc.stdout.read(), proc.stderr.read()
            if proc.returncode or out or err:
                raise RuntimeError(f"exit {proc.returncode}, stdout {out!r}, stderr {err!r}")
            return (usage.ru_utime + usage.ru_stime) * 1000, usage.ru_maxrss / MIB
        time.sleep(0.001)
    raise TimeoutError("server failed to drain")


async def run(exe, mode, case, path, workers):
    total, size = CASES[case]
    limit = 8 if case == "resets" else total
    args = [exe, "--bind", "127.0.0.1:0", "--mode", mode, "--file", path,
            "--max-clients", str(limit)]
    args.extend(["--duration-ms", "30"] if case == "shutdown" else ["--connections", str(total)])
    body = DATA[:size]
    with subprocess.Popen(args, env={**os.environ, "INGOT_IO_WORKERS": str(workers)},
                          stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, bufsize=0) as proc:
        try:
            if not select.select([proc.stdout], [], [], 5)[0]:
                raise TimeoutError("server startup")
            line = proc.stdout.readline()
            if not line.rstrip(b"\n").isdigit() or not 1 <= int(line) <= 65535:
                raise ValueError(f"unexpected port {line!r}")
            start = time.perf_counter()
            job = workload(proc, int(line), case, body, total, start)
            samples, counts = await asyncio.wait_for(job, 30)
            wall = time.perf_counter() - start
            cpu, rss = reap(proc)
        except Exception as exc:
            err = proc.stderr.read() if proc.poll() is not None else b""
            raise RuntimeError(f"{case}, {mode}, stderr {err!r}") from exc
        finally:
            if proc.returncode is None:
                proc.kill()
                proc.wait()
    p95 = sorted(samples)[math.ceil(0.95 * len(samples)) - 1]
    rate = total * size / MIB / wall if case in ("small", "single", "bulk", "saturated") else 0
    return wall * 1000, rate, median(samples), p95, cpu, rss, *(counts or [0, 0])


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--workers", type=int, default=4)
    args = parser.parse_args()
    if not INGOT.is_file() or args.rounds < 1 or not 1 <= args.workers <= 16:
        parser.error("build target/release/ingot first, choose positive rounds and 1..16 workers")
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp).resolve()
        native = build(tmp, False)
        instrumented = build(tmp, True)
        print(f"{args.rounds} rounds after one warm-up. Pooled reads use {args.workers} workers.")
        print("Medians across rounds, time in ms. Slow and delayed report HEAD latency.")
        print("Shutdown reports observed timer wake. Resets report header latency and fd samples.")
        print("case      mode           wall    MiB/s      p50      p95      CPU  peak MiB     fds")
        for case, (_, size) in CASES.items():
            path = tmp / "file"
            path.write_bytes(DATA[:size])
            exe = instrumented if case in ("delayed", "saturated", "shutdown") else native
            results = {mode: [] for mode in MODES}
            for i in range(args.rounds + 1):
                index = i % len(MODES)
                for mode in MODES[index:] + MODES[:index]:
                    row = await run(exe, mode, case, path, args.workers)
                    if i:
                        results[mode].append(row)
            for mode, rows in results.items():
                ms, rate, p50, p95, cpu, rss, before, after = map(median, zip(*rows))
                speed = f"{rate:8.2f}" if rate else "       -"
                fds = f"{before:g}/{after:g}" if before else "-"
                print(f"{case:9} {mode:10} {ms:8.2f} {speed} {p50:8.2f} {p95:8.2f} "
                      f"{cpu:8.2f} {rss:9.2f} {fds:>7}", flush=True)


if __name__ == "__main__":
    asyncio.run(main())
