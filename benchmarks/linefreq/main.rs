use std::collections::HashMap;
use std::io::{self, BufRead, BufWriter, Write};
use std::rc::Rc;

fn main() -> io::Result<()> {
    let mut index = HashMap::<Rc<[u8]>, usize>::new();
    let mut rows = Vec::<(Rc<[u8]>, u64)>::new();
    let mut input = io::stdin().lock();
    let mut key = Vec::new();
    loop {
        key.clear();
        if input.read_until(b'\n', &mut key)? == 0 {
            break;
        }
        if key.last() == Some(&b'\n') {
            key.pop();
        }
        if let Some(&i) = index.get(key.as_slice()) {
            rows[i].1 = rows[i].1.checked_add(1).expect("count overflow");
        } else {
            let owned: Rc<[u8]> = key.as_slice().into();
            index.insert(owned.clone(), rows.len());
            rows.push((owned, 1));
        }
    }

    let mut out = BufWriter::with_capacity(65536, io::stdout().lock());
    for (key, count) in &rows {
        write!(out, "{count}\t")?;
        out.write_all(key)?;
        out.write_all(b"\n")?;
    }
    out.flush()
}
