use std::io::{self, Write};

fn main() -> io::Result<()> {
    let mut args = std::env::args().skip(1).map(|s| s.parse::<i32>().unwrap());
    let (w, h, limit) = (
        args.next().unwrap(),
        args.next().unwrap(),
        args.next().unwrap(),
    );
    assert!((1..=4096).contains(&w) && (1..=4096).contains(&h) && (2..=65536).contains(&limit));
    let (dx, dy) = (3.0 / w as f32, 3.0 / h as f32);
    let mut counts = vec![0; (w * h) as usize];
    for (i, n) in counts.iter_mut().enumerate() {
        let x = -2.0 + ((i as i32 % w) as f32 + 0.5) * dx;
        let y = -1.5 + ((i as i32 / w) as f32 + 0.5) * dy;
        let (mut a, mut b) = (0.0f32, 0.0f32);
        while *n < limit {
            let (aa, bb) = (a * a, b * b);
            if aa + bb > 4.0 {
                break;
            }
            b = 2.0 * a * b + y;
            a = aa - bb + x;
            *n += 1;
        }
    }
    let mut out = io::stdout().lock();
    writeln!(out, "P5\n{w} {h}\n255")?;
    let mut buf = [0u8; 16384];
    for chunk in counts.chunks(buf.len()) {
        for (i, &n) in chunk.iter().enumerate() {
            buf[i] = (255 - (n - 1) * 255 / (limit - 1)) as u8;
        }
        out.write_all(&buf[..chunk.len()])?;
    }
    out.flush()
}
