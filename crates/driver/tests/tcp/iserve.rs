//! Request raw HTTP messages and verify the standalone Ingot client too.
use super::{Binary, Server, read_probe, wait_for_exit};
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
        assert_eq!(read_probe(&mut idle).unwrap(), 0);
        response(send(&server, HEAD), 200, 5, &[]);
        server.finish();
    }
}

#[test]
fn cli_serves_each_mode_and_drains_after_disconnects() {
    let data = vec![0xa5; (1 << 20) + 1];
    for fast in [true, false] {
        let bin = Binary::build("examples/iserve", "serve", fast);
        let path = bin.0.parent().unwrap().join("data");
        fs::write(&path, &data).unwrap();
        for mode in ["sequential", "sync", "pooled"] {
            let server = bin.start(&[
                "--bind",
                "127.0.0.1:0",
                "--file",
                path.to_str().unwrap(),
                "--mode",
                mode,
                "--max-clients",
                "3",
                "--connections",
                "6",
            ]);
            // Four abandoned peers should never exhaust the three admission slots.
            for _ in 0..4 {
                let mut client = send(&server, GET);
                let mut prefix = [0; 8];
                client.read_exact(&mut prefix).unwrap();
                assert_eq!(&prefix, b"HTTP/1.1");
            }
            response(send(&server, HEAD), 200, data.len(), &[]);
            response(send(&server, GET), 200, data.len(), &data);
            server.finish();
        }
        fs::write(&path, []).unwrap();
        let server = bin.start(&[
            "--file",
            path.to_str().unwrap(),
            "--bind",
            "127.0.0.1:0",
            "--connections",
            "1",
        ]);
        response(send(&server, GET), 200, 0, &[]);
        server.finish();
    }
}

#[test]
fn cli_cancels_partial_requests_at_shutdown_and_reports_startup_errors() {
    for fast in [true, false] {
        let bin = Binary::build("examples/iserve", "shutdown", fast);
        let dir = bin.0.parent().unwrap();
        let path = dir.join("file");
        let file = path.to_str().unwrap();
        fs::write(&path, b"hi").unwrap();
        let server = bin.start(&[
            "--bind",
            "127.0.0.1:0",
            "--file",
            file,
            "--max-clients",
            "2",
            "--duration-ms",
            "400",
        ]);
        let mut slow = send(&server, b"GE");
        response(send(&server, GET), 200, 2, b"hi");
        let mut next = send(&server, b"HEAD /");
        assert_eq!(read_probe(&mut slow).unwrap(), 0);
        assert_eq!(read_probe(&mut next).unwrap(), 0);
        server.finish();

        for args in [
            &[][..],
            &["--file", file, "--max-clients", "0"],
            &["--file", file, "--mode", "bad"],
        ] {
            let out = Command::new(&bin.0).args(args).output().unwrap();
            assert_eq!(out.status.code(), Some(4), "{out:?}");
            assert!(out.stdout.is_empty() && out.stderr.starts_with(b"usage: iserve "));
        }
        let missing = Command::new(&bin.0)
            .current_dir(dir)
            .args(["--file", "missing"])
            .output()
            .unwrap();
        assert_eq!(missing.status.code(), Some(2), "{missing:?}");
        assert!(missing.stdout.is_empty());
        assert_eq!(missing.stderr, b"iserve: failed to open file\n");
        let occupied = std::net::TcpListener::bind((std::net::Ipv4Addr::LOCALHOST, 0)).unwrap();
        let failed_bind = Command::new(&bin.0)
            .args([
                "--file",
                file,
                "--bind",
                &occupied.local_addr().unwrap().to_string(),
                "--duration-ms",
                "50",
            ])
            .output()
            .unwrap();
        assert_eq!(failed_bind.status.code(), Some(6), "{failed_bind:?}");
        assert!(failed_bind.stdout.is_empty());
        assert_eq!(failed_bind.stderr, b"iserve: address already in use\n");
        let stdout = Command::new(&bin.0)
            .args([
                "--file",
                file,
                "--bind",
                "127.0.0.1:0",
                "--connections",
                "1",
            ])
            .stdout(fs::File::open("/dev/null").unwrap())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let failed = wait_for_exit(stdout);
        assert_eq!(failed.status.code(), Some(5), "{failed:?}");
        assert_eq!(failed.stderr, b"iserve: failed to write stdout\n");
    }
}
