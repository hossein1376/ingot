#!/usr/bin/env python3
"""Measure sequential and cooperative iechod with independent loopback clients on macOS."""

import argparse
import asyncio
import math
import os
import select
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
BLOCK = bytes(range(256)) * 64
SLOW = BLOCK * 512
MODES = ["sequential", "concurrent"]


async def connect(port):
    return await asyncio.open_connection("127.0.0.1", port)


async def exchange(peer, data):
    reader, writer = peer
    start = time.perf_counter()
    writer.write(data)
    await writer.drain()
    received = await reader.readexactly(len(data))
    elapsed = (time.perf_counter() - start) * 1000
    if received != data:
        raise ValueError("incorrect echo")
    return elapsed


async def finish(peer):
    reader, writer = peer
    writer.write_eof()
    if await reader.read(1):
        raise ValueError("unexpected bytes before EOF")
    writer.close()
    await writer.wait_closed()


async def workload(port, clients, churn):
    samples = []
    sessions = 32 if churn else 1
    requests = 1 if churn else 1024 // clients
    # The Darwin listen queue holds 128 pending handshakes. Bound the
    # number awaiting a first echo in both modes, even for a sequential
    # server that won't accept another peer until the current one closes.
    admission = asyncio.Semaphore(96)

    def payload(index, session, request):
        tag = struct.pack("!III", index, session, request)
        return tag if churn else tag + BLOCK[len(tag):]

    async def client(index):
        # Every fourth churn session resets *after* its verified echo, so
        # the server has already counted it even if the backlog is full.
        for n in range(sessions):
            async with admission:
                peer = await connect(port)
                samples.append(await exchange(peer, payload(index, n, 0)))
            for i in range(1, requests):
                samples.append(await exchange(peer, payload(index, n, i)))
            if churn and n % 4 == 0:
                sock = peer[1].get_extra_info("socket")
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
                peer[1].transport.abort()
            else:
                await finish(peer)

    await asyncio.gather(*(client(i) for i in range(clients)))
    return samples


async def overlap(port):
    # Separate from the timed comparison. A barrier like this would
    # deadlock a server that processes one whole session at a time.
    peers = []
    for i in range(256):
        peer = await connect(port)
        await exchange(peer, bytes([i]))
        peers.append(peer)
    probes = await asyncio.gather(*(exchange(p, bytes([i])) for i, p in enumerate(peers)))
    await asyncio.gather(*(finish(p) for p in peers))
    return probes


async def interference(port, slow):
    first = await connect(port)
    await exchange(first, b"ready")
    if slow:
        # Allow backpressure to build. Waiting for drain here before
        # reading the echo would deadlock on a full socket in each direction.
        first[1].write(SLOW)
        await asyncio.sleep(0.01)
    second = await connect(port)

    async def release():
        await asyncio.sleep(0.1)
        if slow and await first[0].readexactly(len(SLOW)) != SLOW:
            raise ValueError("incorrect delayed echo")
        await finish(first)

    _, probe = await asyncio.gather(release(), exchange(second, b"probe"))
    await finish(second)
    return [probe]


def reap(proc):
    end = time.monotonic() + 5
    while time.monotonic() < end:
        pid, status, usage = os.wait4(proc.pid, os.WNOHANG)
        if pid:
            proc.returncode = os.waitstatus_to_exitcode(status)
            out, err = proc.stdout.read(), proc.stderr.read()
            if proc.returncode or out or err:
                raise RuntimeError(f"server exit {proc.returncode}, stdout {out!r}, stderr {err!r}")
            return (usage.ru_utime + usage.ru_stime) * 1000, usage.ru_maxrss / MIB
        time.sleep(0.001)
    raise TimeoutError("server failed to drain")


async def run(exe, mode, case):
    churn = case == "churn"
    clients = {"idle": 2, "slow": 2, "churn": 16, "overlap": 256}.get(case, case)
    total = clients * (32 if churn else 1)
    args = [str(exe), "--listen", "127.0.0.1:0", "--mode", mode,
            "--max-clients", str(clients), "--connections", str(total)]
    if churn:
        # Limit only the server. A leaked descriptor per session would
        # exhaust this allowance long before the last wave of connections.
        args = ["/bin/sh", "-c", 'ulimit -n 64 && exec "$@"', "churn", *args]
    with subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE) as proc:
        try:
            if not select.select([proc.stdout], [], [], 5)[0]:
                raise TimeoutError("server failed to start")
            line = proc.stdout.readline()
            if not line.rstrip(b"\n").isdigit() or not 1 <= int(line) <= 65535:
                raise RuntimeError(f"invalid port {line!r}")
            port = int(line)
            if case == "overlap":
                job = overlap(port)
            elif case in ("idle", "slow"):
                job = interference(port, case == "slow")
            else:
                job = workload(port, clients, churn)
            start = time.perf_counter()
            samples = await asyncio.wait_for(job, 30)
            wall = time.perf_counter() - start
            cpu, rss = reap(proc)
        except Exception as exc:
            code = proc.poll()
            error = proc.stderr.read() if code is not None else b""
            raise RuntimeError(f"{mode}, case {case}: exit {code}, stderr {error!r}") from exc
        finally:
            if proc.returncode is None:
                proc.kill()
                proc.wait()
    if case == "overlap":
        return
    if case in ("idle", "slow"):
        return wall * 1000, samples[0], cpu, rss
    rate = len(samples) / wall
    if not churn:
        rate *= len(BLOCK) / MIB
    p99 = sorted(samples)[math.ceil(len(samples) * 0.99) - 1]
    return wall * 1000, rate, median(samples), p99, cpu, rss


async def measure(exe, case, rounds):
    results = {mode: [] for mode in MODES}
    for i in range(rounds + 1):
        for mode in (MODES if i % 2 == 0 else reversed(MODES)):
            stats = await run(exe, mode, case)
            if i:
                results[mode].append(stats)
    for mode, runs in results.items():
        stats = map(median, zip(*runs))
        if case in ("idle", "slow"):
            wall, probe, cpu, rss = stats
            latency = f"        probe {probe:9.3f} ms"
        else:
            wall, rate, p50, p99, cpu, rss = stats
            latency = f"{rate:8.2f} {p50:8.3f} {p99:8.3f}"
        print(f"{str(case):>7} {mode:12} {wall:8.2f} {latency} {cpu:8.2f} {rss:9.2f}", flush=True)


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=3, help="measured runs per case and mode")
    parser.add_argument("--quick", action="store_true", help="skip the 256-client burst")
    args = parser.parse_args()
    if args.rounds < 1 or not INGOT.is_file():
        parser.error("build target/release/ingot first and use a positive round count")
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp).resolve() / "iechod"
        subprocess.run(
            [INGOT, "build", ROOT / "examples/iechod", "-o", exe],
            env={**os.environ, "INGOT_STD": str(ROOT / "std")},
            check=True,
        )
        if not args.quick:
            await run(exe, "concurrent", "overlap")
            print("Verified 256 concurrent open sessions before timing.")
        print(f"Median of {args.rounds} runs after one warm-up per mode, latencies in ms.")
        print("Rate in payload MiB/s for 16 KiB requests and sessions/s for churn.")
        print("clients mode          wall ms     rate      p50      p99   CPU ms  peak MiB")
        for case in [1, 16, 256, "churn", "idle", "slow"]:
            if not (args.quick and case == 256):
                await measure(exe, case, args.rounds)


if __name__ == "__main__":
    asyncio.run(main())
