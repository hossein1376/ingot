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
        let mut data = &buf[..n];
        if n >= 4096 {
            // A 64 KiB block contributes at most 8,192 counts per bank.
            let mut banks = [[0u16; 256]; 8];
            let mut groups = data.chunks_exact(8);
            for group in &mut groups {
                for (bank, &b) in banks.iter_mut().zip(group) {
                    bank[b as usize] += 1;
                }
            }
            for (b, count) in block.iter_mut().enumerate() {
                for bank in &banks {
                    *count += u64::from(bank[b]);
                }
            }
            data = groups.remainder();
        }
        for &b in data {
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
