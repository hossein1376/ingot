//! Native TCP clients run against a fresh loopback listener on a kernel-selected port.
use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{Ipv4Addr, Shutdown, TcpStream};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

const LIMIT: Duration = Duration::from_secs(10);

struct Binary(PathBuf);

impl Binary {
    fn build(source: &str, label: &str, fast: bool) -> Self {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let dir =
            std::env::temp_dir().join(format!("ingot-tcp-{}-{label}-{fast}", std::process::id()));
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
        let start = Instant::now();
        while self.child.as_mut().unwrap().try_wait().unwrap().is_none() {
            assert!(start.elapsed() < LIMIT, "server did not stop");
            std::thread::sleep(Duration::from_millis(5));
        }
        let out = self.child.take().unwrap().wait_with_output().unwrap();
        assert!(out.status.success() && out.stderr.is_empty(), "{out:?}");
        assert_eq!(
            self.lines.recv_timeout(LIMIT),
            Err(std::sync::mpsc::RecvTimeoutError::Disconnected)
        );
    }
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
    assert_eq!(socket.read(&mut [0]).unwrap(), 0, "expected EOF");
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
        let err = queued.read(&mut [0]).unwrap_err();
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
                assert_eq!(peer.read(&mut [0]).unwrap(), 0);
            }
            server.finish();
        }
    }
}
