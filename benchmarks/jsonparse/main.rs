use serde_json::Value;
use std::io::{self, Read, Write};

fn mix(h: u64, n: u64) -> u64 {
    (h ^ n).wrapping_mul(1099511628211)
}

#[derive(Default)]
struct Summary {
    nodes: u64,
    bytes: u64,
}

impl Summary {
    fn text(&mut self, t: &str) -> u64 {
        self.bytes += t.len() as u64;
        t.bytes().fold(5, |h, b| mix(h, b.into()))
    }

    fn visit(&mut self, v: &Value) -> u64 {
        self.nodes += 1;
        match v {
            Value::Null => 1,
            Value::Bool(false) => 2,
            Value::Bool(true) => 3,
            Value::Number(n) => mix(4, n.as_i64().expect("expected integers") as u64),
            Value::String(t) => self.text(t),
            Value::Array(items) => items.iter().fold(6, |h, v| mix(h, self.visit(v))),
            Value::Object(items) => items.iter().fold(7u64, |h, (k, v)| {
                h.wrapping_add(mix(self.text(k), self.visit(v)))
            }),
        }
    }
}

fn main() -> io::Result<()> {
    let mut input = Vec::new();
    io::stdin().read_to_end(&mut input)?;
    let Ok(root) = serde_json::from_slice(&input) else {
        std::process::exit(1);
    };
    let mut s = Summary::default();
    let digest = s.visit(&root);
    writeln!(io::stdout().lock(), "{}\t{}\t{}", s.nodes, s.bytes, digest)
}
