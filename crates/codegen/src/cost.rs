//! Measurements from the optimized native pipeline (§31).
use super::*;
mod width;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OptimizedCost {
    pub file: usize,
    pub span: Span,
    pub fn_name: String,
    pub kind: OptimizedKind,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum OptimizedKind {
    Frame {
        bytes: u64,
        symbol: String,
    },
    NotInlined {
        callee: String,
        reason: String,
    },
    Loop {
        vectorized: bool,
        bits: Option<u32>,
        reason: Option<String>,
    },
}

/// Compile the same module as a normal optimized build, without linking.
/// For a library, keep the concrete source roots alive through global DCE.
pub fn optimized_costs(
    program: Program<'_>,
    task_stack: Option<u64>,
) -> Result<Vec<OptimizedCost>, BuildError> {
    let mut cg = lower(program, task_stack, OutputKind::Report)?;
    let index = Index::new(&cg);
    if index.frames.is_empty() {
        return Ok(Vec::new());
    }
    retain_library(&mut cg, index.frames.values().map(|(symbol, _)| symbol));
    let clang = llvm::find().map_err(BuildError::Toolchain)?;
    let work = llvm::Work::new(&std::env::temp_dir())?;
    let target = cg.target;
    let ir = cg.finish()?;
    let dump = work.compile(&clang, ir.as_bytes(), false, target, true)?;
    let read = |name: &str| {
        std::fs::read_to_string(work.0.join(name))
            .map_err(|e| BuildError::Io(format!("reading LLVM's {name}: {e}")))
    };
    index.measure(&read("module.su")?, &read("module.opt.yaml")?, &dump)
}

pub(super) fn retain_library<'a>(cg: &mut Codegen<'_>, names: impl Iterator<Item = &'a String>) {
    if cg.main_symbol.is_none() && !cg.program.test_build {
        let roots = names
            .map(|symbol| format!("ptr {}", global_ref(symbol)))
            .collect::<Vec<_>>();
        cg.globals.push(format!(
            "@llvm.compiler.used = appending global [{} x ptr] [{}], section \"llvm.metadata\"",
            roots.len(),
            roots.join(", ")
        ));
    }
}

#[derive(Clone)]
struct Site {
    file: usize,
    span: Span,
    name: String,
    start: ingot_diag::source::Position,
}
impl Site {
    fn row(&self, kind: OptimizedKind) -> OptimizedCost {
        OptimizedCost {
            file: self.file,
            span: self.span,
            fn_name: self.name.clone(),
            kind,
        }
    }
}

#[derive(Default)]
struct Index {
    frames: BTreeMap<String, (String, Site)>,
    callees: BTreeMap<String, String>,
    calls: BTreeSet<(usize, usize)>,
    loops: BTreeMap<(usize, usize), Site>,
    points: BTreeMap<String, BTreeMap<(u32, u32), Site>>,
}

impl Index {
    fn new(cg: &Codegen<'_>) -> Self {
        let mut index = Self::default();
        let checked = cg
            .program
            .cfgs
            .iter()
            .map(|(_, cfg)| cfg.key)
            .collect::<BTreeSet<_>>();
        for (symbol, b) in &cg.bodies {
            let cfg = &b.cfg;
            // §31 reports only small callees. Count executable IR work
            // before inlining, independent of storage/lifetime annotations.
            let ops = cfg
                .blocks
                .iter()
                .map(|b| {
                    1 + b
                        .stmts
                        .iter()
                        .filter(|s| {
                            matches!(
                                s.kind,
                                StmtKind::Assign { .. } | StmtKind::Check(_) | StmtKind::Cancel(_)
                            )
                        })
                        .count()
                })
                .sum::<usize>();
            if ops <= 32 {
                index.callees.insert(symbol.clone(), cfg.name.clone());
            }
            if !checked.contains(&cfg.key) {
                continue;
            }
            let src = cg.program.sources.get(cfg.file);
            let site = |span: Span| Site {
                file: cfg.file,
                span,
                name: cfg.name.clone(),
                start: src.position(span.start),
            };
            let decl = site(b.decl_span(cg.program.sema));
            let points = index.points.entry(src.path.clone()).or_default();
            for &span in &cfg.loop_spans {
                index
                    .loops
                    .entry((cfg.file, span.start))
                    .or_insert_with(|| site(span));
            }
            let spans = cfg.blocks.iter().flat_map(|b| {
                let loc = debug::term_span(cfg, b);
                if matches!(b.term, Terminator::Call { .. }) {
                    index.calls.insert((cfg.file, loc.start));
                }
                b.stmts.iter().map(|s| s.span).chain([loc])
            });
            for span in spans
                .chain(cfg.loop_spans.iter().copied())
                .filter(|s| !s.is_empty())
            {
                let pos = src.position(span.start);
                points
                    .entry((pos.line, pos.col))
                    .or_insert_with(|| site(span));
            }
            let mut name = symbol.clone();
            if b.sig.mods.waitable && cg.program.decls.wait_types.contains_key(&b.sig.def) {
                name.push_str(".prepare");
            }
            let id = format!("{}:{}:{name}", src.path, decl.start.line);
            index.frames.insert(id, (name, decl));
        }
        index
    }

    /// A remark can identify the failing instruction rather than the loop
    /// header. Group it with its innermost source loop and ignore generated
    /// loops (e.g. a formatter or SIMD dispatch) outside any source loop.
    fn enclosing(&self, site: &Site) -> Option<&Site> {
        self.loops
            .range((site.file, 0)..=(site.file, site.span.start))
            .rev()
            .map(|(_, item)| item)
            .find(|item| item.span.end > site.span.start)
    }

    fn measure(
        &self,
        stack: &str,
        remarks: &str,
        dump: &str,
    ) -> Result<Vec<OptimizedCost>, BuildError> {
        let mut rows = Vec::new();
        for line in stack.lines() {
            // path:line:linkage-name<TAB>bytes<TAB>static. Both path and
            // symbol can contain colons. Match the linkage name exactly.
            let mut cols = line.rsplitn(3, '\t');
            let Some(((_, bytes), head)) = cols.next().zip(cols.next()).zip(cols.next()) else {
                continue;
            };
            let Ok(bytes) = bytes.parse() else { continue };
            if let Some((symbol, site)) = self.frames.get(head) {
                rows.push(site.row(OptimizedKind::Frame {
                    bytes,
                    symbol: symbol.clone(),
                }));
            }
        }
        let widths = width::Widths::parse(dump);
        // Inlining can move a remark to another linkage symbol, or produce
        // several instances of the same source call/loop. DebugLoc carries
        // the original location; Function names the actual optimized body.
        let mut loops = BTreeMap::new();
        let mut calls = BTreeMap::new();
        let mut explanation = None;
        for record in remarks.split("--- !").skip(1) {
            let r = Remark::parse(record);
            let mut reason = None;
            if r.pass == "loop-vectorize" {
                if r.kind == "Analysis" {
                    if let Some(text) = r.message.strip_prefix("loop not vectorized: ") {
                        explanation = Some((r.function, text.to_owned()));
                    }
                    continue;
                }
                reason = explanation
                    .take()
                    .filter(|(f, _)| *f == r.function)
                    .map(|(_, why)| why);
            }
            let Some((path, line, col)) = r.loc else {
                continue;
            };
            let Some(site) = self
                .points
                .get(path.strip_prefix("./").unwrap_or(&path))
                .and_then(|p| p.get(&(line, col)))
            else {
                continue;
            };
            let key = (site.file, site.span.start);
            match (r.pass, r.kind) {
                ("inline", "Missed") if self.calls.contains(&key) => {
                    let Some(callee) = self.callees.get(r.callee) else {
                        continue;
                    };
                    let reason = if !r.reason.is_empty() {
                        r.reason.to_owned()
                    } else if let (Some(cost), Some(limit)) = (r.cost, r.threshold) {
                        format!("inline cost {cost}, threshold {limit}")
                    } else {
                        r.name.to_owned()
                    };
                    calls.insert(
                        (key, callee),
                        site.row(OptimizedKind::NotInlined {
                            callee: callee.clone(),
                            reason,
                        }),
                    );
                }
                ("loop-vectorize", "Passed") if r.name == "Vectorized" => {
                    let Some(site) = self.enclosing(site) else {
                        continue;
                    };
                    let key = (site.file, site.span.start);
                    let bits = r.vf.and_then(|vf| {
                        widths.bits(r.function, &path, line, col, vf).or_else(|| {
                            widths.bits(r.function, &path, site.start.line, site.start.col, vf)
                        })
                    });
                    if bits.is_none()
                        && loops.get(&key).is_some_and(|row: &OptimizedCost| {
                            matches!(row.kind, OptimizedKind::Loop { bits: Some(_), .. })
                        })
                    {
                        continue;
                    }
                    loops.insert(
                        key,
                        site.row(OptimizedKind::Loop {
                            vectorized: true,
                            bits,
                            reason: None,
                        }),
                    );
                }
                ("loop-vectorize", "Missed" | "Passed") => {
                    let Some(site) = self.enclosing(site) else {
                        continue;
                    };
                    let key = (site.file, site.span.start);
                    let why = if r.kind == "Passed" {
                        "interleaved without vectorization".to_owned()
                    } else {
                        reason.unwrap_or(r.message)
                    };
                    loops.entry(key).or_insert_with(|| {
                        site.row(OptimizedKind::Loop {
                            vectorized: false,
                            bits: None,
                            reason: Some(why),
                        })
                    });
                }
                _ => {}
            }
        }
        // Unrolled, deleted, or otherwise unexamined loops have no vectorizer
        // remark. Keep their source rows without claiming a specific cause.
        for (&key, site) in &self.loops {
            let row = loops.entry(key).or_insert_with(|| {
                site.row(OptimizedKind::Loop {
                    vectorized: false,
                    bits: None,
                    reason: Some(
                        "no loop-vectorize decision (loop may have been removed or fully unrolled)"
                            .to_owned(),
                    ),
                })
            });
            if matches!(
                row.kind,
                OptimizedKind::Loop {
                    vectorized: true,
                    bits: None,
                    ..
                }
            ) {
                return Err(BuildError::Toolchain(format!(
                    "unsupported LLVM optimization record: cannot measure vector width in {} at {}:{}",
                    site.name, site.start.line, site.start.col
                )));
            }
        }
        rows.extend(calls.into_values());
        rows.extend(loops.into_values());
        Ok(rows)
    }
}

/// The small LLVM 22 optimization-record schema selected by the two pass
/// filters. Only the top-level DebugLoc is the site; nested ones describe
/// the caller and callee declarations.
#[derive(Default)]
struct Remark<'a> {
    kind: &'a str,
    pass: &'a str,
    name: &'a str,
    function: &'a str,
    loc: Option<(String, u32, u32)>,
    callee: &'a str,
    reason: &'a str,
    message: String,
    cost: Option<i64>,
    threshold: Option<i64>,
    vf: Option<u32>,
}

impl<'a> Remark<'a> {
    fn parse(record: &'a str) -> Self {
        let mut lines = record.lines();
        let mut r = Self {
            kind: lines.next().unwrap_or(""),
            ..Self::default()
        };
        while let Some(line) = lines.next() {
            let Some((key, value)) = line.split_once(':') else {
                continue;
            };
            let text = value.trim();
            let v = text
                .strip_prefix('\'')
                .and_then(|s| s.strip_suffix('\''))
                .unwrap_or(text);
            match key {
                "Pass" => r.pass = v,
                "Name" => r.name = v,
                "Function" => r.function = v,
                "DebugLoc" => {
                    // LLVM wraps long YAML flow mappings after any field.
                    let mut loc = v.to_owned();
                    while !loc.ends_with(" }") {
                        let Some(next) = lines.next() else { break };
                        loc.truncate(loc.trim_end().len());
                        loc.push(' ');
                        loc.push_str(next.trim());
                    }
                    r.loc = location(&loc);
                }
                "  - Callee" => r.callee = v,
                "  - Reason" => r.reason = v,
                "  - String" => r.message.push_str(&v.replace("''", "'")),
                "  - VectorizationFactor" => r.vf = v.parse().ok(),
                "  - Cost" => r.cost = v.parse().ok(),
                "  - Threshold" => r.threshold = v.parse().ok(),
                _ => {}
            }
        }
        r
    }
}

fn location(v: &str) -> Option<(String, u32, u32)> {
    let (prefix, col) = v.strip_suffix(" }")?.rsplit_once(", Column: ")?;
    let (file, line) = prefix.rsplit_once(", Line: ")?;
    let file = file.strip_prefix("{ File: ")?;
    Some((
        file.strip_prefix('\'')
            .and_then(|s| s.strip_suffix('\''))
            .map(|s| s.replace("''", "'"))
            .unwrap_or_else(|| file.trim_matches('"').to_owned()),
        line.parse().ok()?,
        col.parse().ok()?,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn missing_vector_width_is_an_explicit_measurement_error() {
        let loop_site = Site {
            file: 0,
            span: Span::new(20, 90),
            name: "pkg.sum".into(),
            start: ingot_diag::source::Position { line: 3, col: 5 },
        };
        let mut index = Index::default();
        index.loops.insert((0, 20), loop_site.clone());
        index
            .points
            .entry("a.ingot".into())
            .or_default()
            .insert((3, 5), loop_site);
        let record = "--- !Passed
Pass:            loop-vectorize
Name:            Vectorized
DebugLoc:        { File: a.ingot, Line: 3, Column: 5 }
Function:        sum
Args:
  - VectorizationFactor: '4'
...";
        let err = index.measure("", record, "").unwrap_err();
        assert!(
            err.to_string()
                .contains("cannot measure vector width in pkg.sum at 3:5")
        );
    }

    #[test]
    fn wrapped_yaml_uses_call_location_not_callee() {
        let remark = Remark::parse(
            "Missed
Pass:            inline
Name:            NeverInline
DebugLoc:        { File: 'path/it''s a long file.ingot',
                   Line: 34, Column: 26 }
Function:        '_I3:pkg4:test'
Args:
  - Callee:          '_I3:pkg3:foo'
    DebugLoc:        { File: other.ingot, Line: 8, Column: 0 }
  - Reason:          noinline function attribute
...",
        );
        assert_eq!(
            remark.loc,
            Some(("path/it's a long file.ingot".into(), 34, 26))
        );
        assert_eq!(remark.function, "_I3:pkg4:test");
        assert_eq!(remark.callee, "_I3:pkg3:foo");
        assert_eq!(remark.reason, "noinline function attribute");
    }
}
