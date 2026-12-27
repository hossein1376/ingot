//! Command output shared by the one-shot CLI and `ingot serve` (tools.md §1 and §6).
//!
//! Nothing here prints: the caller writes the lines. Both entry points call the same
//! function, so their lines are byte-identical; `serve` only adds the request `id` and
//! the summary's `exit`.
//!
//! Human (non-`--json`) text is built here too, but the CLI decides when to write it.

use crate::files::{Files, Overlays};
use crate::pipeline::{self, Analysis};
use crate::session::Session;
use ingot_codegen::OptimizedKind;
use ingot_diag::diagnostic::{Diagnostic, json_string};
use ingot_diag::source::{Sources, Span};
use ingot_diag::timings::{Phase, Timings};
use ingot_sema::Target;
use std::fmt::Write as _;
use std::path::Path;
use std::time::Instant;

/// What a command produced: the JSON lines (summary last), the human text, and the
/// exit status. `error` is the message a failure would print on stderr without
/// `--json`.
#[derive(Clone, Debug, Default)]
pub struct Output {
    pub lines: Vec<String>,
    pub human: String,
    pub error: Option<String>,
    pub not_implemented: Vec<String>,
    pub exit: u8,
}

/// Optional fields at the end of an ordinary summary. Timings are never
/// printed as separate protocol records or associated with diagnostics.
pub fn timing_field(timings: &Timings) -> String {
    let mut out = String::new();
    let rows = timings.rows();
    let llvm = rows.iter().find(|r| r.0 == "llvm").map_or(0, |r| r.1);
    for (key, fields) in [("timings_ns", rows), ("llvm_ns", timings.llvm_rows(llvm))] {
        if fields.is_empty() {
            continue;
        }
        write!(out, ",\"{key}\":{{").unwrap();
        for (i, (name, ns)) in fields.iter().enumerate() {
            if i > 0 {
                out.push(',');
            }
            write!(out, "\"{name}\":{ns}").unwrap();
        }
        out.push('}');
    }
    if let Some(b) = timings.std_bodies() {
        write!(
            out,
            ",\"std_bodies\":{{\"typed\":{},\"lowered\":{},\"removal\":{},\"needed\":{}}}",
            b.typed, b.lowered, b.removal, b.needed
        )
        .unwrap();
    }
    out
}

pub fn add_timings(lines: &mut [String], timings: &Timings) {
    let field = timing_field(timings);
    if !field.is_empty() {
        let summary = lines.last_mut().expect("command summary");
        summary.insert_str(summary.len() - 1, &field);
    }
}

/// `ingot check PATH [--target T | --all-targets]` as lines and a status, with
/// overlays (tools.md §2).
pub fn check(path: &Path, target: Option<&str>, all_targets: bool, overlays: &Overlays) -> Output {
    check_timed(path, target, all_targets, overlays, &mut Timings::default())
}

pub fn check_timed(
    path: &Path,
    target: Option<&str>,
    all_targets: bool,
    overlays: &Overlays,
    timings: &mut Timings,
) -> Output {
    check_in(
        &mut Session::Once(None),
        path,
        target,
        all_targets,
        overlays,
        timings,
    )
}

pub(crate) fn check_in(
    session: &mut Session,
    path: &Path,
    target: Option<&str>,
    all_targets: bool,
    overlays: &Overlays,
    timings: &mut Timings,
) -> Output {
    let started = Instant::now();
    timings.enter(Phase::Load);
    let files = Files::new(overlays.clone());
    if !files.is_dir(path) && !files.exists(path) {
        return failure(
            "check",
            format!("{} does not exist", path.display()),
            started,
        );
    }
    if !all_targets {
        let mut options = pipeline::Options::default();
        options.load.overlays = overlays.clone();
        options.load.cache = crate::cache::default_cache();
        if let Some(name) = target {
            if Target::by_name(name).is_none() {
                return unknown_target(name, started);
            }
            options.target = name.to_string();
        }
        let analysis = match session.analyze_timed(path, &options, None, timings) {
            Ok(analysis) => analysis,
            Err(error) => return failure("check", error.to_string(), started),
        };
        return single_check_output(analysis, started);
    }
    let targets = match root_targets(path, overlays) {
        Ok(targets) => targets,
        Err(error) => return failure("check", error.to_string(), started),
    };
    let mut merged: Vec<(Diagnostic, Vec<String>)> = Vec::new();
    let mut all_sources = Sources::default();
    let mut files_count = 0usize;
    let mut not_implemented: Vec<String> = Vec::new();
    let mut accepted = true;
    let mut parses = (targets.len() > 1).then(pipeline::ParseCache::default);
    for name in &targets {
        let mut options = pipeline::Options::default();
        options.load.overlays = overlays.clone();
        options.load.cache = crate::cache::default_cache();
        options.target = name.clone();
        let analysis = match session.analyze_timed(path, &options, parses.as_mut(), timings) {
            Ok(analysis) => analysis,
            Err(error) => return failure("check", error.to_string(), started),
        };
        files_count = analysis.files;
        accepted &= analysis.accepted();
        for what in &analysis.not_implemented {
            if !not_implemented.contains(what) {
                not_implemented.push(what.clone());
            }
        }
        if all_sources.files.is_empty() {
            all_sources = analysis.sources.clone();
        }
        for diagnostic in &analysis.diagnostics {
            let key = format!("{diagnostic:?}");
            if let Some((_, names)) = merged.iter_mut().find(|(d, _)| format!("{d:?}") == key) {
                if !names.contains(name) {
                    names.push(name.clone());
                }
            } else {
                merged.push((diagnostic.clone(), vec![name.clone()]));
            }
        }
    }
    merged.sort_by(|(a, _), (b, _)| {
        (a.file.as_str(), a.span.start, a.span.end, a.code).cmp(&(
            b.file.as_str(),
            b.span.start,
            b.span.end,
            b.code,
        ))
    });
    let diagnostics: Vec<&Diagnostic> = merged.iter().map(|(d, _)| d).collect();
    let mut lines = Vec::new();
    for (diagnostic, names) in &merged {
        let names: Vec<&str> = names.iter().map(String::as_str).collect();
        lines.push(diagnostic.to_json_for_targets(&all_sources, &names));
    }
    let target_list: Vec<&str> = targets.iter().map(String::as_str).collect();
    let target_json = {
        let mut out = String::new();
        for (i, name) in target_list.iter().enumerate() {
            if i > 0 {
                out.push(',');
            }
            json_string(&mut out, name);
        }
        out
    };
    let not_implemented_json = if not_implemented.is_empty() {
        String::new()
    } else {
        let mut list = String::new();
        for (i, what) in not_implemented.iter().enumerate() {
            if i > 0 {
                list.push(',');
            }
            json_string(&mut list, what);
        }
        format!(",\"not_implemented\":[{list}]")
    };
    let ok = accepted && diagnostics.is_empty();
    lines.push(format!(
        "{{\"type\":\"summary\",\"command\":\"check\",\"ok\":{ok},\"protocol\":1,\"errors\":{},\"files\":{files_count},\"targets\":[{target_json}],\"ms\":{}{}}}",
        diagnostics.len(),
        started.elapsed().as_millis(),
        not_implemented_json
    ));
    let mut human = String::new();
    for diagnostic in &diagnostics {
        human.push_str(&diagnostic.to_human(&all_sources));
    }
    let exit = if !diagnostics.is_empty() {
        1
    } else if ok {
        0
    } else {
        2
    };
    Output {
        lines,
        human,
        error: None,
        not_implemented,
        exit,
    }
}

fn single_check_output(analysis: &Analysis, started: Instant) -> Output {
    let ok = analysis.accepted();
    let mut lines = Vec::new();
    for diagnostic in &analysis.diagnostics {
        lines.push(diagnostic.to_json_for(&analysis.sources, &analysis.target));
    }
    lines.push(check_summary(analysis, ok, started));
    let mut human = String::new();
    for diagnostic in &analysis.diagnostics {
        human.push_str(&diagnostic.to_human(&analysis.sources));
    }
    let exit = if !analysis.diagnostics.is_empty() {
        1
    } else if ok {
        0
    } else {
        2
    };
    Output {
        lines,
        human,
        error: None,
        not_implemented: analysis.not_implemented.clone(),
        exit,
    }
}

/// The root's `targets` list (`--all-targets`): its manifest's, or all recognized targets.
fn root_targets(path: &Path, overlays: &Overlays) -> std::io::Result<Vec<String>> {
    let mut load = crate::loader::LoadOptions {
        overlays: overlays.clone(),
        ..Default::default()
    };
    load.target = None;
    let graph = crate::loader::load_graph(path, load)?;
    let manifest = graph
        .root
        .and_then(|index| graph.packages[index].manifest.as_ref())
        .or(graph.root_manifest.as_ref());
    if let Some(manifest) = manifest
        && manifest.targets_written
    {
        return Ok(manifest.targets.clone());
    }
    Ok(ingot_sema::target::TARGETS
        .iter()
        .map(|name| (*name).to_string())
        .collect())
}

fn check_summary(analysis: &Analysis, ok: bool, started: Instant) -> String {
    let target = analysis.target.as_str();
    let not_implemented = if analysis.not_implemented.is_empty() {
        String::new()
    } else {
        let mut list = String::new();
        for (i, what) in analysis.not_implemented.iter().enumerate() {
            if i > 0 {
                list.push(',');
            }
            json_string(&mut list, what);
        }
        format!(",\"not_implemented\":[{list}]")
    };
    format!(
        "{{\"type\":\"summary\",\"command\":\"check\",\"ok\":{ok},\"protocol\":1,\"errors\":{},\"files\":{},\"targets\":[\"{target}\"],\"ms\":{}{not_implemented}}}",
        analysis.diagnostics.len(),
        analysis.files,
        started.elapsed().as_millis()
    )
}

/// E1702 for a `--target` that is not in the catalogue. The name has no file, so the
/// diagnostic points into the command line.
fn unknown_target(name: &str, started: Instant) -> Output {
    let text = format!("--target {name}");
    let source = pipeline::command_line_source(&text);
    let span = Span::new("--target ".len(), text.len());
    let diagnostic = Diagnostic::new(
        "E1702",
        format!(
            "`{name}` is not a target; the targets are {}",
            ingot_sema::target::TARGETS.join(", ")
        ),
        &source,
        span,
    );
    let mut sources = Sources::default();
    sources.add(source);
    let lines = vec![
        diagnostic.to_json(&sources),
        format!(
            "{{\"type\":\"summary\",\"command\":\"check\",\"ok\":false,\"protocol\":1,\"errors\":1,\"files\":0,\"targets\":[],\"ms\":{}}}",
            started.elapsed().as_millis()
        ),
    ];
    Output {
        lines,
        human: diagnostic.to_human(&sources),
        error: None,
        not_implemented: Vec::new(),
        exit: 1,
    }
}

/// A command that stopped before doing its work (tools.md §1 "Failures").
pub fn failure(command: &str, message: String, started: Instant) -> Output {
    let lines = failure_lines(command, &message, started);
    Output {
        lines,
        human: String::new(),
        error: Some(message),
        not_implemented: Vec::new(),
        exit: 2,
    }
}

/// The `error` line and the summary of a failure.
pub fn failure_lines(command: &str, message: &str, started: Instant) -> Vec<String> {
    vec![error_line(message), failure_summary(command, started)]
}

pub fn error_line(message: &str) -> String {
    let mut out = String::from("{\"type\":\"error\",\"message\":");
    json_string(&mut out, message);
    out.push('}');
    out
}

pub fn failure_summary(command: &str, started: Instant) -> String {
    let mut name = String::new();
    json_string(&mut name, command);
    format!(
        "{{\"type\":\"summary\",\"command\":{name},\"ok\":false,\"protocol\":1,\"ms\":{}}}",
        started.elapsed().as_millis()
    )
}

/// `ingot cost [PATH] [--fn NAME] [--fast]` as lines and a status.
pub fn cost(path: &Path, function: Option<&str>, fast: bool, overlays: &Overlays) -> Output {
    let started = Instant::now();
    let files = Files::new(overlays.clone());
    if !files.is_dir(path) && !files.exists(path) {
        return failure(
            "cost",
            format!("{} does not exist", path.display()),
            started,
        );
    }
    let mut options = pipeline::Options::default();
    options.load.overlays = overlays.clone();
    options.load.cache = crate::cache::default_cache();
    if !fast {
        options.roots = ingot_cfg::instances::Roots::Cost;
    }
    let mut analysis = match pipeline::analyze_path_with(path, &options) {
        Ok(analysis) => analysis,
        Err(error) => return failure("cost", error.to_string(), started),
    };
    let can_measure = !fast && analysis.accepted() && analysis.front_end.is_some();
    // Native lowering requires an error-free program. Like check, the command
    // only displays source diagnostics from the requested file.
    if let Some(file) = &analysis.only_file {
        analysis
            .diagnostics
            .retain(|d| d.file == *file || !d.file.ends_with(".ingot"));
    }
    let optimized = if can_measure {
        match crate::build::optimized_costs(&mut analysis) {
            Ok(items) => items,
            Err(error) => return failure("cost", error.to_string(), started),
        }
    } else {
        Vec::new()
    };
    let mut lines = Vec::new();
    let mut human = String::new();
    for diagnostic in &analysis.diagnostics {
        lines.push(diagnostic.to_json_for(&analysis.sources, &analysis.target));
        human.push_str(&diagnostic.to_human(&analysis.sources));
    }
    let mut rows: Vec<_> = analysis
        .cost
        .iter()
        .map(CostRow::checked)
        .chain(optimized.iter().map(CostRow::optimized))
        .filter(|row| {
            function.is_none_or(|name| row.name == name)
                && analysis
                    .only_file
                    .as_ref()
                    .is_none_or(|only| analysis.sources.get(row.file).path == *only)
        })
        .collect();
    // The checked rows are already in CFG cost order. Stable sorting keeps
    // that order for equal spans while interleaving the optimizer's results.
    rows.sort_by_key(|row| (row.name, row.file, row.span.start, row.span.end));
    let shown = rows.len();
    for row in rows {
        lines.push(row.render(&analysis.sources, &mut human));
    }
    let mut not_implemented = analysis.not_implemented.clone();
    not_implemented.sort();
    not_implemented.dedup();
    let mut list = String::new();
    for (i, what) in not_implemented.iter().enumerate() {
        if i > 0 {
            list.push(',');
        }
        json_string(&mut list, what);
    }
    let ok = analysis.diagnostics.is_empty() && not_implemented.is_empty();
    lines.push(format!(
        "{{\"type\":\"summary\",\"command\":\"cost\",\"ok\":{ok},\"protocol\":1,\"errors\":{},\"checks\":{},\"not_implemented\":[{}],\"ms\":{}}}",
        analysis.diagnostics.len(),
        shown,
        list,
        started.elapsed().as_millis()
    ));
    let exit = if !analysis.diagnostics.is_empty() {
        1
    } else if ok {
        0
    } else {
        2
    };
    Output {
        lines,
        human,
        error: None,
        not_implemented,
        exit,
    }
}

/// The checked graph and native optimizer provide different details at the
/// same source positions. Both use the same filters and cost protocol.
struct CostRow<'a> {
    name: &'a str,
    file: usize,
    span: Span,
    kind: &'static str,
    detail: Detail<'a>,
}

enum Detail<'a> {
    Checked(&'a ingot_cfg::removal::CostItem),
    Native(&'a OptimizedKind),
}

impl<'a> CostRow<'a> {
    fn checked(item: &'a ingot_cfg::removal::CostItem) -> Self {
        Self {
            name: &item.fn_name,
            file: item.file,
            span: item.span,
            kind: item.kind.name(),
            detail: Detail::Checked(item),
        }
    }

    fn optimized(item: &'a ingot_codegen::OptimizedCost) -> Self {
        Self {
            name: &item.fn_name,
            file: item.file,
            span: item.span,
            kind: match item.kind {
                OptimizedKind::Frame { .. } => "frame",
                OptimizedKind::NotInlined { .. } => "not_inlined",
                OptimizedKind::Loop { .. } => "loop",
            },
            detail: Detail::Native(&item.kind),
        }
    }

    fn render(&self, sources: &Sources, human: &mut String) -> String {
        let source = sources.get(self.file);
        let pos = source.position(self.span.start);
        let mut line = String::from("{\"type\":\"cost\",\"kind\":");
        json_string(&mut line, self.kind);
        line.push_str(",\"fn\":");
        json_string(&mut line, self.name);
        line.push_str(",\"span\":");
        ingot_diag::diagnostic::write_span(&mut line, sources, &source.path, self.span);
        human.push_str(&format!(
            "{} {}:{}:{}",
            self.kind, source.path, pos.line, pos.col
        ));
        match self.detail {
            Detail::Checked(item) => {
                if let Some(through) = item.through {
                    line.push_str(",\"through\":");
                    json_string(&mut line, through);
                }
                if let Some(bytes) = item.bytes {
                    line.push_str(&format!(",\"bytes\":{bytes}"));
                }
                if let Some(allocator) = &item.allocator {
                    line.push_str(",\"allocator\":");
                    json_string(&mut line, allocator);
                }
                if let Some(reason) = item.worker {
                    line.push_str(",\"route\":");
                    json_string(&mut line, reason.route());
                    line.push_str(",\"reason\":");
                    json_string(&mut line, reason.name());
                    human.push_str(&format!(
                        " route={} reason={}",
                        reason.route(),
                        reason.name()
                    ));
                }
                if let Some(decision) = item.spawn {
                    line.push_str(",\"route\":");
                    json_string(&mut line, decision.route());
                    line.push_str(",\"reason\":");
                    json_string(&mut line, decision.reason.name());
                    line.push_str(&format!(
                        ",\"polls_cancellation\":{}",
                        decision.polls_cancellation
                    ));
                    human.push_str(&format!(
                        " route={} reason={} polls_cancellation={}",
                        decision.route(),
                        decision.reason.name(),
                        decision.polls_cancellation
                    ));
                }
                if let Some(symbol) = &item.worker_symbol {
                    line.push_str(",\"symbol\":");
                    json_string(&mut line, symbol);
                    human.push_str(&format!(" symbol={symbol}"));
                }
            }
            Detail::Native(OptimizedKind::Frame { bytes, symbol }) => {
                line.push_str(&format!(",\"bytes\":{bytes},\"symbol\":"));
                json_string(&mut line, symbol);
                human.push_str(&format!(" bytes={bytes} symbol={symbol}"));
            }
            Detail::Native(OptimizedKind::NotInlined { callee, reason }) => {
                line.push_str(",\"callee\":");
                json_string(&mut line, callee);
                line.push_str(",\"reason\":");
                json_string(&mut line, reason);
                human.push_str(&format!(" callee={callee} reason={reason}"));
            }
            Detail::Native(OptimizedKind::Loop {
                vectorized,
                bits,
                reason,
            }) => {
                line.push_str(&format!(",\"vectorized\":{vectorized}"));
                human.push_str(&format!(" vectorized={vectorized}"));
                if let Some(bits) = bits {
                    line.push_str(&format!(",\"bits\":{bits}"));
                    human.push_str(&format!(" bits={bits}"));
                }
                if let Some(reason) = reason {
                    line.push_str(",\"reason\":");
                    json_string(&mut line, reason);
                    human.push_str(&format!(" reason={reason}"));
                }
            }
        }
        line.push('}');
        human.push('\n');
        line
    }
}
