//! Serve a controlled response to each native Ingot client on loopback.
use super::{Binary, LIMIT, read_probe, wait_for_exit};
use std::io::{Read, Write};
use std::net::{Ipv4Addr, Shutdown, TcpListener, TcpStream};
use std::process::{Child, Command, Output, Stdio};
use std::time::{Duration, Instant};

const PATH: &str = "/data%20file?name=one&n=2";

struct Origin(TcpListener);

impl Origin {
    fn bind() -> Self {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        listener.set_nonblocking(true).unwrap();
        Self(listener)
    }

    fn endpoint(&self) -> String {
        self.0.local_addr().unwrap().to_string()
    }

    fn accept_get(&self) -> TcpStream {
        let start = Instant::now();
        let mut stream = loop {
            match self.0.accept() {
                Ok((socket, _)) => break socket,
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                    assert!(start.elapsed() < LIMIT, "client did not connect");
                    std::thread::sleep(Duration::from_millis(2));
                }
                Err(e) => panic!("accept: {e}"),
            }
        };
        stream.set_nonblocking(false).unwrap();
        stream.set_read_timeout(Some(LIMIT)).unwrap();
        stream.set_write_timeout(Some(LIMIT)).unwrap();
        stream.set_nodelay(true).unwrap();
        let mut request = Vec::new();
        while !request.ends_with(b"\r\n\r\n") {
            assert!(request.len() < 4096);
            let mut byte = [0];
            stream.read_exact(&mut byte).unwrap();
            request.push(byte[0]);
        }
        let head = String::from_utf8(request).unwrap();
        let mut lines = head.split("\r\n");
        assert_eq!(lines.next().unwrap(), format!("GET {PATH} HTTP/1.1"));
        let fields = lines.map(str::to_ascii_lowercase).collect::<Vec<_>>();
        assert!(fields.contains(&format!("host: {}", self.endpoint())));
        assert!(fields.iter().any(|s| s == "connection: close"));
        assert!(fields.iter().any(|s| s == "accept-encoding: identity"));
        stream
    }
}

struct Client(Option<Child>);

impl Client {
    fn start(bin: &Binary, args: &[&str]) -> Self {
        Self(Some(
            Command::new(&bin.0)
                .args(args)
                .stdin(Stdio::null())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .spawn()
                .unwrap(),
        ))
    }

    fn finish(mut self) -> Output {
        wait_for_exit(self.0.take().unwrap())
    }
}

impl Drop for Client {
    fn drop(&mut self) {
        if let Some(child) = &mut self.0 {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

fn expect(out: Output, code: i32, bytes: &[u8]) {
    assert_eq!(out.status.code(), Some(code), "{out:?}");
    assert!(out.stderr.is_empty(), "{out:?}");
    assert_eq!(out.stdout, bytes);
}

#[test]
fn library_reads_fragmented_http_and_obeys_framing() {
    for fast in [true, false] {
        let bin = Binary::build("crates/driver/tests/data/http_fetch", "http", fast);
        let origin = Origin::bind();
        let endpoint = origin.endpoint();
        for (response, body, eof) in [
            (&b"HTTP/1.1 200 OK\r\ncOnTent-LenGth: 5\r\n\r\nA\x00B\xffZ"[..], &b"A\x00B\xffZ"[..], false),
            (b"HTTP/1.1 200 OK\r\nTransfer-Encoding: Chunked\r\n\r\n2\r\nab\r\n3\r\nc\0d\r\n0\r\nX-End: yes\r\n\r\n", b"abc\0d", false),
            (b"HTTP/1.0 200 OK\r\n\r\n\xff\0abc", b"\xff\0abc", true),
            (b"HTTP/1.1 204 No Content\r\n\r\n", b"", false),
        ] {
            let client = Client::start(&bin, &[&endpoint, PATH]);
            let mut socket = origin.accept_get();
            for chunk in response.chunks(3) {
                socket.write_all(chunk).unwrap();
            }
            if eof {
                socket.shutdown(Shutdown::Write).unwrap();
            }
            // For a self-delimited response the peer deliberately stays
            // open until after the client has returned the complete body.
            expect(client.finish(), 0, body);
            assert_eq!(read_probe(&mut socket).unwrap(), 0);
        }

        for (response, code) in [
            (&b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\n\r\nbad"[..], 4),
            (b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n4\r\nabc", 4),
            (b"HTTP/1.1 200 OK\r\nContent-Length: 1\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n", 3),
            (b"HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\n\r\n", 8),
            (b"HTTP/1.1 206 Partial Content\r\nContent-Length: 1\r\n\r\nx", 8),
            (b"HTTP/1.1 200 OK\r\nContent-Length: 8193\r\n\r\n", 6),
            (b"HTTP/1.1 503 Busy\r\nContent-Length: 3\r\n\r\nbad", 7),
        ] {
            let client = Client::start(&bin, &[&endpoint, PATH]);
            let mut socket = origin.accept_get();
            socket.write_all(response).unwrap();
            if code == 4 {
                socket.shutdown(Shutdown::Write).unwrap();
            }
            expect(client.finish(), code, b"");
        }

        // The exact limit crosses the internal read-buffer boundary
        // because the response head precedes the first body byte.
        let payload = (0..=255).cycle().take(8192).collect::<Vec<u8>>();
        let client = Client::start(&bin, &[&endpoint, PATH]);
        let mut socket = origin.accept_get();
        socket
            .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 8192\r\n\r\n")
            .unwrap();
        socket.write_all(&payload).unwrap();
        expect(client.finish(), 0, &payload);

        let client = Client::start(&bin, &[&endpoint, PATH]);
        let mut socket = origin.accept_get();
        socket.write_all(b"HTTP/1.1 200 OK\r\nX: ").unwrap();
        socket.write_all(&[b'a'; 256]).unwrap();
        expect(client.finish(), 5, b"");

        // Reject the target before making a connection or writing anything.
        expect(
            Client::start(&bin, &[&endpoint, "/a\r\nX: y"]).finish(),
            2,
            b"",
        );
        assert_eq!(
            origin.0.accept().unwrap_err().kind(),
            std::io::ErrorKind::WouldBlock
        );
    }
}

fn failure(out: Output, code: i32, message: &str) {
    assert_eq!(out.status.code(), Some(code), "{out:?}");
    assert!(out.stdout.is_empty(), "partial output: {out:?}");
    assert_eq!(out.stderr, format!("ifetch: {message}\n").as_bytes());
}

fn race(bin: &Binary, timeout: &str) -> (Client, TcpStream, TcpStream) {
    let primary = Origin::bind();
    let mirror = Origin::bind();
    let client = Client::start(
        bin,
        &[
            "--timeout-ms",
            timeout,
            "--mirror",
            &mirror.endpoint(),
            &primary.endpoint(),
            PATH,
        ],
    );
    // Both requests must be in flight before we send either response.
    let first = primary.accept_get();
    let second = mirror.accept_get();
    (client, first, second)
}

fn closed(mut peer: TcpStream) {
    match read_probe(&mut peer) {
        Ok(0) => {}
        Err(e) if e.kind() == std::io::ErrorKind::ConnectionReset => {}
        other => panic!("expected closed peer, got {other:?}"),
    }
}

const BINARY: &[u8] = b"HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nA\0\xffB";
const PARTIAL: &[u8] = b"HTTP/1.1 200 OK\r\nContent-Length: 12\r\n\r\nprefix";
const BUSY: &[u8] = b"HTTP/1.1 503 Busy\r\nContent-Length: 0\r\n\r\n";

#[test]
fn cli_races_complete_bodies_and_releases_both_connections() {
    for fast in [true, false] {
        let bin = Binary::build("examples/ifetch", "race", fast);
        for mirror_wins in [true, false] {
            let (client, primary, mirror) = race(&bin, "3000");
            let (mut winner, mut loser) = if mirror_wins {
                (mirror, primary)
            } else {
                (primary, mirror)
            };
            loser.write_all(PARTIAL).unwrap();
            // The first source has produced some bytes but has not
            // finished. Neither a pending body nor a header is a win.
            winner.write_all(BINARY).unwrap();
            expect(client.finish(), 0, b"A\0\xffB");
            closed(loser);
            closed(winner);
        }

        for mirror_fails in [true, false] {
            let (client, primary, mirror) = race(&bin, "3000");
            let (mut loser, mut winner) = if mirror_fails {
                (mirror, primary)
            } else {
                (primary, mirror)
            };
            loser.write_all(BUSY).unwrap();
            closed(loser);
            winner
                .write_all(
                    b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nok\r\n0\r\n\r\n",
                )
                .unwrap();
            expect(client.finish(), 0, b"ok");
            closed(winner);
        }

        // Mirror fails first. The primary's eventual error determines
        // the diagnostic, even though it already read a body prefix.
        let (client, mut primary, mut mirror) = race(&bin, "3000");
        mirror.write_all(BUSY).unwrap();
        closed(mirror);
        primary.write_all(PARTIAL).unwrap();
        primary.shutdown(Shutdown::Write).unwrap();
        failure(client.finish(), 2, "truncated response");

        let (client, mut primary, mut mirror) = race(&bin, "300");
        primary.write_all(PARTIAL).unwrap();
        mirror.write_all(b"HTTP/1.1 200 OK\r\nContent-Len").unwrap();
        failure(client.finish(), 7, "timeout");
        closed(primary);
        closed(mirror);
    }
}

#[test]
fn cli_limits_usage_deadline_and_output_errors() {
    for fast in [true, false] {
        let bin = Binary::build("examples/ifetch", "limits", fast);
        let origin = Origin::bind();
        let addr = origin.endpoint();
        for options in [
            &["--timeout-ms", "0"][..],
            &["--mirror", &addr, "--mirror", &addr],
            &["--max-header-bytes", "0"],
        ] {
            let mut args = options.to_vec();
            args.extend([&addr, PATH]);
            let out = Client::start(&bin, &args).finish();
            assert_eq!(out.status.code(), Some(4));
            assert!(out.stdout.is_empty() && out.stderr.starts_with(b"usage: ifetch "));
        }

        for (flag, value, message) in [
            ("--max-body-bytes", "3", "body too large"),
            ("--max-header-bytes", "16", "header too large"),
        ] {
            let client = Client::start(&bin, &[flag, value, &addr, PATH]);
            origin.accept_get().write_all(BINARY).unwrap();
            failure(client.finish(), 2, message);
        }
        let client = Client::start(&bin, &["--max-body-bytes", "0", &addr, PATH]);
        origin
            .accept_get()
            .write_all(b"HTTP/1.1 204 No Content\r\n\r\n")
            .unwrap();
        expect(client.finish(), 0, b"");

        let client = Client::start(&bin, &["--timeout-ms", "300", &addr, PATH]);
        let socket = origin.accept_get();
        failure(client.finish(), 7, "timeout");
        closed(socket);

        let cmd = Command::new(&bin.0)
            .args([addr.as_str(), PATH])
            .stdout(std::fs::File::open("/dev/null").unwrap())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let client = Client(Some(cmd));
        origin.accept_get().write_all(BINARY).unwrap();
        failure(client.finish(), 5, "failed to write stdout");
    }
}
