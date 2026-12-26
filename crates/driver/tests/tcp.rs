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
        build.arg("build");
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
