use std::io::{self, BufRead, BufWriter, Write};

fn main() -> io::Result<()> {
    let mut rows = io::stdin()
        .lock()
        .split(b'\n')
        .collect::<io::Result<Vec<_>>>()?;
    rows.sort_unstable();
    let mut out = BufWriter::with_capacity(65536, io::stdout().lock());
    for row in rows {
        out.write_all(&row)?;
        out.write_all(b"\n")?;
    }
    out.flush()
}
