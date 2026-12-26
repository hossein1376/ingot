#!/usr/bin/env python3
"""Check and measure a single ifetch request against a two-source race on macOS."""

import argparse
import asyncio
import math
import os
import signal
import subprocess
import tempfile
import time
from pathlib import Path
from statistics import median

ROOT = Path(__file__).resolve().parents[1]
INGOT = ROOT / "target/release/ingot"
MIB = 1 << 20
DATA = bytes(range(256)) * (MIB // 256)
CASES = ["small", "bulk", "delayed", "truncated", "stalled"]


class Origin:
    def __init__(self, case, body, mirror):
        self.case = case
        self.body = body
        self.mirror = mirror
        self.sent = 0
        self.requests = []

    async def __aenter__(self):
        self.server = await asyncio.start_server(self.start, "127.0.0.1", 0)
        self.addr = f"127.0.0.1:{self.server.sockets[0].getsockname()[1]}"
        return self

    def start(self, reader, writer):
        self.requests.append(asyncio.create_task(self.respond(reader, writer)))

    async def __aexit__(self, *exc):
        self.server.close()
        await asyncio.wait_for(asyncio.gather(*self.requests), 3)
        await self.server.wait_closed()
        if len(self.requests) > 1:
            raise RuntimeError("repeated a request")

    async def respond(self, reader, writer):
        try:
            request = await reader.readuntil(b"\r\n\r\n")
            if not request.startswith(b"GET /data HTTP/1.1\r\n"):
                raise ValueError(f"unexpected request: {request[:100]!r}")
            head = f"HTTP/1.1 200 OK\r\nContent-Length: {len(self.body)}\r\n\r\n"
            writer.write(head.encode())
            half = len(self.body) // 2
            for offset in range(0, len(self.body), half):
                if offset == half and not self.mirror:
                    if self.case == "truncated":
                        return
                    if self.case == "stalled":
                        await reader.read()
                        return
                    if self.case == "delayed":
                        # Either the delay expires or the winner cancels us.
                        try:
                            await asyncio.wait_for(reader.read(), 0.05)
                            return
                        except asyncio.TimeoutError:
                            pass
                if self.mirror and offset == 0 and self.case in ("delayed", "truncated", "stalled"):
                    await asyncio.sleep(0.005)
                writer.write(self.body[offset:offset + half])
                await writer.drain()
                self.sent += half
            await reader.read()
        except (ConnectionError, asyncio.IncompleteReadError):
            # A canceled peer may close before the request or response completes.
            pass
        finally:
            writer.close()
            try:
                await writer.wait_closed()
            except ConnectionError:
                pass


async def invoke(cmd):
    with tempfile.TemporaryFile() as out, tempfile.TemporaryFile() as err:
        start = time.perf_counter()
        with subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=out, stderr=err) as proc:
            wait = asyncio.create_task(asyncio.to_thread(os.wait4, proc.pid, 0))
            try:
                _, status, usage = await asyncio.wait_for(asyncio.shield(wait), 5)
            except asyncio.TimeoutError:
                os.kill(proc.pid, signal.SIGKILL)
                _, status, _ = await wait
                proc.returncode = os.waitstatus_to_exitcode(status)
                raise TimeoutError(f"client failed to stop: {cmd}")
            elapsed = time.perf_counter() - start
            proc.returncode = os.waitstatus_to_exitcode(status)
        out.seek(0)
        err.seek(0)
        cpu = usage.ru_utime + usage.ru_stime
        return proc.returncode, out.read(), err.read(), elapsed, cpu, usage.ru_maxrss / MIB


async def run(exe, case, race):
    size = {"small": 8192, "bulk": MIB}.get(case, 65536)
    body = DATA[:size]
    async with Origin(case, body, False) as first, Origin(case, body, True) as second:
        args = [str(exe), "--timeout-ms", "200"]
        if race:
            args.extend(["--mirror", second.addr])
        args.extend([first.addr, "/data"])
        code, data, err, elapsed, cpu, rss = await invoke(args)
    failure = not race and case in ("truncated", "stalled")
    if failure:
        expected = (7, b"ifetch: timeout\n") if case == "stalled" else (2, b"ifetch: truncated response\n")
        if data or (code, err) != expected:
            raise RuntimeError(f"{case}: status {code}, {len(data)} bytes, stderr {err!r}")
    elif code or data != body or err:
        raise RuntimeError(f"{case}: status {code}, {len(data)} bytes, stderr {err!r}")
    return elapsed * 1000, cpu * 1000, rss, len(data) / MIB / elapsed, (first.sent + second.sent) / size


async def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=11, help="measured processes per case and mode")
    args = parser.parse_args()
    if args.rounds < 1 or not INGOT.is_file():
        parser.error("build target/release/ingot first and choose a positive round count")
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp).resolve() / "ifetch"
        subprocess.run([INGOT, "build", ROOT / "examples/ifetch", "-o", exe],
                       env={**os.environ, "INGOT_STD": str(ROOT / "std")}, check=True)
        print(f"Runs per case and mode after one warm-up: {args.rounds}. Times in ms.")
        print("Sent counts body bytes submitted by the servers relative to one full body.")
        print("case        mode   outcome       p50      p95    CPU  peak MiB     MiB/s    sent")
        for case in CASES:
            results = {False: [], True: []}
            for i in range(args.rounds + 1):
                for race in (False, True) if i % 2 == 0 else (True, False):
                    row = await run(exe, case, race)
                    if i:
                        results[race].append(row)
            for race, rows in results.items():
                ms, cpu, rss, rate, sent = map(median, zip(*rows))
                p95 = sorted(row[0] for row in rows)[math.ceil(args.rounds * 0.95) - 1]
                mode = "mirror" if race else "single"
                result = "ok" if rate else ("timeout" if case == "stalled" else "truncated")
                print(f"{case:11} {mode:6} {result:10} {ms:7.2f} {p95:8.2f} {cpu:6.2f} "
                      f"{rss:9.2f} {rate:9.2f} {sent:6.2f}x", flush=True)


if __name__ == "__main__":
    asyncio.run(main())
