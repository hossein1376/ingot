use std::io::{self, BufWriter, Read, Write};

fn main() -> io::Result<()> {
    let mut input = io::stdin().lock();
    let mut buf = [0u8; 65536];
    let mut total = [0u64; 256];
    loop {
        let n = input.read(&mut buf)?;
        if n == 0 {
            break;
        }
        let mut block = [0u64; 256];
        for &b in &buf[..n] {
            block[b as usize] += 1;
        }
        for i in 0..256 {
            total[i] = total[i].checked_add(block[i]).expect("count overflow");
        }
    }
    let mut out = BufWriter::new(io::stdout().lock());
    for (i, n) in total.iter().enumerate() {
        writeln!(out, "{i}\t{n}")?;
    }
    out.flush()
}
