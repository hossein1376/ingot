//! Render a self-contained execution profile without loading a project.

use ingot_codegen::profile::{self, Point};
use ingot_diag::diagnostic::json_string;
use std::fs;
use std::io::{self, Read, Write};
use std::path::Path;
use std::time::Instant;

pub fn report(path: &Path, json: bool, out: &mut impl Write) -> Result<(), String> {
    let start = Instant::now();
    let data = read(path).map_err(|e| format!("cannot read profile {}: {e}", path.display()))?;
    let mut profile = profile::decode(&data)?;
    profile
        .sites
        .sort_unstable_by_key(|s| (std::cmp::Reverse(s.count), s.id));
    match render(out, json, profile, start) {
        Ok(()) => Ok(()),
        // A reader such as `head` can stop after the hottest sites.
        Err(e) if e.kind() == io::ErrorKind::BrokenPipe => Ok(()),
        Err(e) => Err(format!("cannot write profile report: {e}")),
    }
}

fn read(path: &Path) -> io::Result<Vec<u8>> {
    let info = fs::metadata(path)?;
    if !info.is_file() {
        return Err(io::Error::other("expected a regular file"));
    }
    if info.len() > profile::MAX_BYTES as u64 {
        return Err(io::Error::other("profile larger than 64 MiB"));
    }
    let mut data = Vec::new();
    fs::File::open(path)?
        .take(profile::MAX_BYTES as u64 + 1)
        .read_to_end(&mut data)?;
    Ok(data)
}

fn quoted(s: &str) -> String {
    let mut result = String::new();
    json_string(&mut result, s);
    result
}

fn point(p: Point) -> String {
    format!(
        "{{\"line\":{},\"col\":{},\"offset\":{}}}",
        p.line, p.col, p.offset
    )
}

fn render(
    out: &mut impl Write,
    json: bool,
    profile: profile::Profile<'_>,
    start: Instant,
) -> io::Result<()> {
    if !json {
        writeln!(
            out,
            "profile v{}  {}  {}  {} sites",
            profile::VERSION,
            profile.target.escape_debug(),
            profile.pipeline,
            profile.sites.len()
        )?;
    }
    for row in &profile.sites {
        if json {
            writeln!(
                out,
                "{{\"type\":\"profile\",\"kind\":\"{}\",\"id\":{},\"fn\":{},\"symbol\":{},\"span\":{{\"file\":{},\"start\":{},\"end\":{}}},\"count\":{}}}",
                row.event.name(),
                row.id,
                quoted(row.name),
                quoted(row.symbol),
                quoted(row.file),
                point(row.start),
                point(row.end),
                row.count
            )?;
        } else {
            writeln!(
                out,
                "{:>12} {}  #{}  {}  {}:{}:{}  {}",
                row.count,
                if row.event == profile::Event::Function {
                    "calls"
                } else {
                    row.event.name()
                },
                row.id,
                row.name.escape_debug(),
                row.file.escape_debug(),
                row.start.line,
                row.start.col,
                row.symbol.escape_debug()
            )?;
        }
    }
    if json {
        writeln!(
            out,
            "{{\"type\":\"summary\",\"command\":\"profile\",\"ok\":true,\"protocol\":1,\"errors\":0,\"version\":{},\"target\":{},\"pipeline\":\"{}\",\"sites\":{},\"ms\":{}}}",
            profile::VERSION,
            quoted(profile.target),
            profile.pipeline,
            profile.sites.len(),
            start.elapsed().as_millis()
        )?;
    }
    Ok(())
}
