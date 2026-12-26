//! Request raw HTTP messages and verify the standalone Ingot client too.
use super::{Binary, Server, wait_for_exit};
use std::fs;
use std::io::{Read, Write};
use std::net::TcpStream;
use std::process::{Command, Stdio};

const FIXTURE: &str = "crates/driver/tests/data/http_serve";
const GET: &[u8] = b"GET /file HTTP/1.1\r\nHost: localhost\r\n\r\n";
const HEAD: &[u8] = b"HEAD /file HTTP/1.1\r\nHost: example.test:8080\r\n\r\n";

fn send(server: &Server, request: &[u8]) -> TcpStream {
    let mut peer = server.connect();
    peer.write_all(request).unwrap();
    peer
}

fn response(mut peer: TcpStream, status: u16, length: usize, body: &[u8]) {
    // No shutdown of the request side. The server must delimit the request
    // itself and close after exactly one response, even on HEAD or error.
    let mut data = Vec::new();
    peer.read_to_end(&mut data).unwrap();
    let end = data
        .windows(4)
        .position(|x| x == b"\r\n\r\n")
        .expect("header end");
    let header = std::str::from_utf8(&data[..end])
        .unwrap()
        .to_ascii_lowercase();
    assert!(
        header.starts_with(&format!("http/1.1 {status} ")),
        "{header}"
    );
    let fields: Vec<_> = header.split("\r\n").skip(1).collect();
    let lengths: Vec<_> = fields
        .iter()
        .filter_map(|line| line.strip_prefix("content-length: "))
        .collect();
    assert_eq!(lengths, [length.to_string()]);
    assert!(fields.contains(&"connection: close"));
    if status == 405 {
        assert!(fields.contains(&"allow: get, head"));
    }
    let received = &data[end + 4..];
    assert!(
        body == received,
        "expected {} bytes, received {}",
        body.len(),
        received.len()
    );
}

#[test]
fn library_handles_fragmented_and_invalid_requests_while_another_client_streams() {
    let mut oversized = b"GET /file HTTP/1.1\r\nHost: a\r\nX: ".to_vec();
    oversized.resize(8192, b'x');
    let errors: &[(&[u8], u16)] = &[
        (&oversized, 431),
        (b"GET /file HTTP/1.1\r\n\r\n", 400),
        (b"GET /file HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n", 400),
        (
            b"GET /file HTTP/1.1\r\nHost: a\r\nContent-Length: 2\r\n\r\n",
            400,
        ),
        (
            b"HEAD /file HTTP/1.1\r\nHost: a\r\nTransfer-Encoding: chunked\r\n\r\n",
            400,
        ),
        (b"GET /other HTTP/1.1\r\nHost: a\r\n\r\n", 404),
        (b"GET /file?query HTTP/1.1\r\nHost: a\r\n\r\n", 404),
        (b"POST /file HTTP/1.1\r\nHost: a\r\n\r\n", 405),
    ];
    // Position-dependent bytes catch skipped or duplicated blocks as well as short writes.
    let data: Vec<u8> = (0..)
        .flat_map(u32::to_le_bytes)
        .take((2 << 20) + 37)
        .collect();
    for fast in [true, false] {
        let bin = Binary::build(FIXTURE, "http", fast);
        let fetch = Binary::build("examples/ifetch", "download", fast);
        let tmp = bin.0.parent().unwrap();
        let input = tmp.join("data");
        fs::write(&input, &data).unwrap();
        let count = (errors.len() + 3).to_string();
        let server = bin.start(&[input.to_str().unwrap(), &count, "8000"]);
        let mut slow = send(&server, b"HEAD /fi");
        response(send(&server, GET), 200, data.len(), &data);
        slow.write_all(b"le HTTP/1.1\r\nHost: a\r\n\r\n").unwrap();
        response(slow, 200, data.len(), &[]);
        for &(wire, status) in errors {
            response(send(&server, wire), status, 0, &[]);
        }

        let dst = tmp.join("download");
        let child = Command::new(&fetch.0)
            .args([
                "--timeout-ms",
                "5000",
                &format!("127.0.0.1:{}", server.port),
                "/file",
            ])
            .stdout(fs::File::create(&dst).unwrap())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let out = wait_for_exit(child);
        assert!(out.status.success() && out.stderr.is_empty(), "{out:?}");
        assert!(fs::read(dst).unwrap() == data);
        server.finish();
    }
}

#[test]
fn library_bounds_the_response_and_reclaims_slots_after_timeout() {
    for fast in [true, false] {
        let bin = Binary::build(FIXTURE, "truncate", fast);
        let input = bin.0.parent().unwrap().join("data");
        fs::write(&input, b"12345").unwrap();
        let server = bin.start(&[input.to_str().unwrap(), "5", "250"]);
        response(send(&server, HEAD), 200, 5, &[]);
        fs::write(&input, b"123456789").unwrap();
        response(send(&server, GET), 200, 5, b"12345");
        fs::write(&input, b"12").unwrap();
        // After headers, early EOF must close the peer without adding an error body.
        response(send(&server, GET), 200, 5, b"12");
        let mut idle = send(&server, b"GET /file HT");
        assert_eq!(idle.read(&mut [0]).unwrap(), 0);
        response(send(&server, HEAD), 200, 5, &[]);
        server.finish();
    }
}
