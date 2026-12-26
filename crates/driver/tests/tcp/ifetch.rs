//! Serve a controlled response to each native Ingot client on loopback.
use super::{Binary, LIMIT, wait_for_exit};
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
            assert_eq!(socket.read(&mut [0]).unwrap(), 0);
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
