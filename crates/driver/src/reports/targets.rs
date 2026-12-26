//! `ingot targets`: the recognized targets, which one is the host, and what a build for
//! each still needs (tools.md §4).

use crate::commands::Output;
use ingot_diag::json::Json;
use ingot_sema::target::{HOST, TARGETS};
use std::time::Instant;

pub fn targets(started: Instant) -> Output {
    let host = HOST.map(|t| t.name);
    let mut lines = Vec::new();
    let mut human = String::new();
    for name in TARGETS {
        let missing = ingot_codegen::llvm::missing_requirements(name);
        let build = missing.is_empty();
        let value = Json::Object(vec![
            ("type".to_string(), Json::String("target".to_string())),
            ("name".to_string(), Json::String(name.to_string())),
            ("host".to_string(), Json::Bool(host == Some(name))),
            ("build".to_string(), Json::Bool(build)),
            (
                "missing".to_string(),
                Json::Array(missing.into_iter().map(Json::String).collect()),
            ),
        ]);
        human.push_str(&format!(
            "{name}: {}{}\n",
            if build { "build" } else { "cannot build" },
            if host == Some(name) { ", host" } else { "" }
        ));
        lines.push(value.to_text());
    }
    lines.push(format!(
        "{{\"type\":\"summary\",\"command\":\"targets\",\"ok\":true,\"protocol\":1,\"ms\":{}}}",
        started.elapsed().as_millis()
    ));
    Output {
        lines,
        human,
        error: None,
        not_implemented: Vec::new(),
        exit: 0,
    }
}
