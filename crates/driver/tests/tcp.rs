//! Native TCP clients run against a fresh loopback listener on a kernel-selected port.
use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{Ipv4Addr, Shutdown, TcpStream};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};

#[path = "tcp/ifetch.rs"]
mod ifetch;
#[path = "tcp/iserve.rs"]
mod iserve;

const LIMIT: Duration = Duration::from_secs(10);

// A signal can interrupt a timed socket read, including while the server
// process is exiting. Retry that case only. Preserve EOF and timeouts.
fn read_probe(socket: &mut TcpStream) -> std::io::Result<usize> {
    let start = Instant::now();
    loop {
        match socket.read(&mut [0]) {
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted && start.elapsed() < LIMIT => {}
            result => return result,
        }
    }
}

struct Binary(PathBuf);

impl Binary {
    fn build(source: &str, label: &str, fast: bool) -> Self {
        // A label may be used by several fixtures built in parallel.
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let dir = std::env::temp_dir().join(format!(
            "ingot-tcp-{}-{}-{label}-{fast}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&dir).unwrap();
        let exe = dir.join("server");
        let mut build = Command::new(env!("CARGO_BIN_EXE_ingot"));
        build.arg("build").env("INGOT_STD", root.join("std"));
        if fast {
            build.arg("--fast");
        }
        let result = build
            .arg(root.join(source))
            .arg("-o")
            .arg(&exe)
            .output()
            .unwrap();
        assert!(result.status.success(), "{result:?}");
        Self(exe)
    }

    fn start(&self, args: &[&str]) -> Server {
        let mut child = Command::new(&self.0)
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let stdout = child.stdout.take().unwrap();
        let (tx, lines) = std::sync::mpsc::channel();
        let mut server = Server {
            child: Some(child),
            port: 0,
            lines,
        };
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines() {
                if tx.send(line.unwrap()).is_err() {
                    break;
                }
            }
        });
        let Ok(line) = server.lines.recv_timeout(LIMIT) else {
            server.finish();
            panic!("server exited without announcing its port");
        };
        server.port = line.parse().expect("decimal listening port");
        assert_ne!(server.port, 0);
        server
    }
}

impl Drop for Binary {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(self.0.parent().unwrap());
    }
}

struct Server {
    child: Option<Child>,
    port: u16,
    lines: std::sync::mpsc::Receiver<String>,
}

impl Server {
    fn connect(&self) -> TcpStream {
        let addr = (Ipv4Addr::LOCALHOST, self.port).into();
        let socket = TcpStream::connect_timeout(&addr, LIMIT).unwrap();
        socket.set_read_timeout(Some(LIMIT)).unwrap();
        socket.set_write_timeout(Some(LIMIT)).unwrap();
        socket
    }

    fn finish(mut self) {
        let out = wait_for_exit(self.child.take().unwrap());
        assert!(out.status.success() && out.stderr.is_empty(), "{out:?}");
        assert_eq!(
            self.lines.recv_timeout(LIMIT),
            Err(std::sync::mpsc::RecvTimeoutError::Disconnected)
        );
    }
}

fn wait_for_exit(mut child: Child) -> std::process::Output {
    let start = Instant::now();
    while child.try_wait().unwrap().is_none() {
        if start.elapsed() >= LIMIT {
            let _ = child.kill();
            panic!("server did not stop: {:?}", child.wait_with_output());
        }
        std::thread::sleep(Duration::from_millis(5));
    }
    child.wait_with_output().unwrap()
}

impl Drop for Server {
    fn drop(&mut self) {
        if let Some(child) = &mut self.child {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

fn echo(socket: &mut TcpStream, bytes: &[u8]) {
    socket.write_all(bytes).unwrap();
    let mut actual = vec![0; bytes.len()];
    socket.read_exact(&mut actual).unwrap();
    assert!(actual == bytes, "incorrect echo of {} bytes", bytes.len());
}

fn finish_echo(mut socket: TcpStream) {
    socket.shutdown(Shutdown::Write).unwrap();
    assert_eq!(read_probe(&mut socket).unwrap(), 0, "expected EOF");
}

#[test]
fn tcp_nonblocking_sequential_binary_echo() {
    let data = (0..=255).cycle().take(65537).collect::<Vec<_>>();
    for fast in [true, false] {
        let bin = Binary::build("crates/driver/tests/data/tcp_echo", "sequential", fast);
        let server = bin.start(&[]);
        let mut first = server.connect();
        echo(&mut first, b"\x00\xffhello");
        echo(&mut first, &data);
        finish_echo(first);
        finish_echo(server.connect());
        server.finish();
    }
}

#[test]
fn tcp_root_parks_without_a_spawn_and_resumes_after_backpressure() {
    for fast in [true, false] {
        let bin = Binary::build("crates/driver/tests/data/tcp_root.ingot", "root", fast);
        let ir = fs::read_to_string(bin.0.with_extension("ll")).unwrap();
        assert!(ir.contains("std.sys.rt.start_tasks"));
        let server = bin.start(&[]);
        let mut peer = server.connect();
        let mut tx = peer.try_clone().unwrap();
        // Drive more than a socket buffer in each direction. Delay the
        // reader until the server has had time to encounter a short write.
        let data = (0..=255).cycle().take((8 << 20) + 31).collect::<Vec<_>>();
        std::thread::scope(|s| {
            s.spawn(|| {
                tx.write_all(&data).unwrap();
                tx.shutdown(Shutdown::Write).unwrap();
            });
            std::thread::sleep(Duration::from_millis(50));
            let mut received = Vec::new();
            peer.read_to_end(&mut received).unwrap();
            assert!(received == data);
        });
        server.finish();
    }
}

#[test]
fn tcp_park_cancel_and_retry_with_timers_and_runnable_peers() {
    for fast in [true, false] {
        let bin = Binary::build("crates/driver/tests/data/tcp_park.ingot", "cancel", fast);
        let server = bin.start(&[]);
        for byte in [0, 255, 17] {
            let mut peer = server.connect();
            // No bytes are sent until the timer wakes the parent, the
            // canceled task releases its wait and the next read starts.
            assert_eq!(server.lines.recv_timeout(LIMIT).unwrap(), "send");
            echo(&mut peer, &[byte]);
            finish_echo(peer);
        }
        server.finish();
    }
}

#[test]
fn tcp_service_limits_admission_reuses_slots_and_cancels() {
    for fast in [true, false] {
        let bin = Binary::build("crates/driver/tests/data/tcp_service", "service", fast);
        let server = bin.start(&[]);
        let mut first = server.connect();
        echo(&mut first, b"first");
        let mut second = server.connect();
        echo(&mut second, b"second");
        let mut queued = server.connect();
        queued.write_all(b"x").unwrap();
        queued
            .set_read_timeout(Some(Duration::from_millis(100)))
            .unwrap();
        let err = read_probe(&mut queued).unwrap_err();
        assert!(matches!(
            err.kind(),
            std::io::ErrorKind::TimedOut | std::io::ErrorKind::WouldBlock
        ));

        // The oldest session stays idle. The next completion must let
        // the queued connection advance without waiting for a whole batch.
        finish_echo(second);
        queued.set_read_timeout(Some(LIMIT)).unwrap();
        let mut byte = [0];
        queued.read_exact(&mut byte).unwrap();
        assert_eq!(&byte, b"x");
        echo(&mut queued, &vec![0xff; 32769]);
        finish_echo(queued);
        let mut abandoned = server.connect();
        abandoned.write_all(&[42; 8192]).unwrap();
        drop(abandoned);
        let mut last = server.connect();
        echo(&mut last, b"still serving");
        finish_echo(last);
        echo(&mut first, b"draining");
        finish_echo(first);
        server.finish();

        // Cancel both while waiting on accept and while at capacity.
        for clients in [1, 2] {
            let server = bin.start(&["cancel"]);
            let port: u16 = server.lines.recv_timeout(LIMIT).unwrap().parse().unwrap();
            let mut peers = Vec::new();
            for _ in 0..clients {
                let mut socket = server.connect();
                echo(&mut socket, b"ready");
                peers.push(socket);
            }
            let _control =
                TcpStream::connect_timeout(&(Ipv4Addr::LOCALHOST, port).into(), LIMIT).unwrap();
            for mut peer in peers {
                assert_eq!(read_probe(&mut peer).unwrap(), 0);
            }
            server.finish();
        }
    }
}

#[test]
fn tcp_outbound_root_connects_to_iechod_and_handles_refusal() {
    for fast in [true, false] {
        let server_bin = Binary::build("examples/iechod", "accept", fast);
        let client = Binary::build(
            "crates/driver/tests/data/tcp_connect.ingot",
            "connect",
            fast,
        );
        let run = |port, refused| {
            let mut cmd = Command::new(&client.0);
            cmd.arg(format!("127.0.0.1:{port}"));
            if refused {
                cmd.arg("refused");
            }
            let child = cmd
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .spawn()
                .unwrap();
            let out = wait_for_exit(child);
            assert!(
                out.status.success() && out.stdout.is_empty() && out.stderr.is_empty(),
                "{out:?}"
            );
        };
        let server = server_bin.start(&["--listen", "127.0.0.1:0", "--connections", "8"]);
        let port = server.port;
        run(port, false);
        server.finish();
        run(port, true);
    }
}

#[test]
fn iechod_cli_drains_finite_sessions_and_cancels_on_deadline() {
    let data = (0..=255).cycle().take(16387).collect::<Vec<_>>();
    for fast in [true, false] {
        let bin = Binary::build("examples/iechod", "cli", fast);
        let local = "127.0.0.1:0";
        let server = bin.start(&[
            "--listen",
            local,
            "--connections",
            "2",
            "--yield-bytes",
            "257",
        ]);
        let mut first = server.connect();
        echo(&mut first, b"ready");
        let mut second = server.connect();
        echo(&mut second, &data);
        finish_echo(second);
        echo(&mut first, &data);
        finish_echo(first);
        server.finish();

        let server = bin.start(&[
            "--listen",
            local,
            "--mode",
            "sequential",
            "--connections",
            "2",
        ]);
        finish_echo(server.connect());
        let mut peer = server.connect();
        echo(&mut peer, &data);
        finish_echo(peer);
        server.finish();

        // A deadline must wake admission without a final client, even
        // when the last admitted session is parked on a silent peer.
        bin.start(&["--listen", local, "--duration-ms", "25"])
            .finish();
        for mode in ["sequential", "concurrent"] {
            let server = bin.start(&[
                "--listen",
                local,
                "--mode",
                mode,
                "--duration-ms",
                "300",
                "--max-clients",
                "1",
            ]);
            let mut peer = server.connect();
            echo(&mut peer, b"now idle");
            assert_eq!(read_probe(&mut peer).unwrap(), 0);
            server.finish();
        }
    }
}

#[test]
fn iechod_cli_reports_bad_options_bind_announcement_and_service_errors() {
    let occupied = std::net::TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let addr = occupied.local_addr().unwrap().to_string();
    for fast in [true, false] {
        let bin = Binary::build("examples/iechod", "errors", fast);
        let run = |address: &str, options: &[&str], stdout: Stdio| {
            let child = Command::new(&bin.0)
                .args(["--listen", address])
                .args(options)
                .stdout(stdout)
                .stderr(Stdio::piped())
                .spawn()
                .unwrap();
            wait_for_exit(child)
        };
        let local = "127.0.0.1:0";
        for args in [
            &["--max-clients", "0"][..],
            &["--connections", "1", "--duration-ms", "1"],
            &["--mode", "unknown"],
        ] {
            let out = run(local, args, Stdio::piped());
            assert_eq!(out.status.code(), Some(4), "{out:?}");
            assert!(out.stdout.is_empty() && out.stderr.starts_with(b"usage: iechod "));
        }
        let out = run(&addr, &[], Stdio::piped());
        assert_eq!(out.status.code(), Some(6), "{out:?}");
        assert!(out.stdout.is_empty());
        assert_eq!(out.stderr, b"iechod: address already in use\n");

        // A read-only file as stdout fails the port announcement.
        let out = run(local, &[], fs::File::open("/dev/null").unwrap().into());
        assert_eq!(out.status.code(), Some(5), "{out:?}");
        assert_eq!(out.stderr, b"iechod: failed to write stdout\n");

        // Oversized channel capacity is rejected before allocating. A
        // worker failure must reach the parent even in timed mode.
        let out = run(
            local,
            &[
                "--max-clients",
                "9223372036854775807",
                "--duration-ms",
                "500",
            ],
            Stdio::piped(),
        );
        assert_eq!(out.status.code(), Some(3), "{out:?}");
        assert_eq!(out.stderr, b"iechod: allocation failed\n");
    }
}
