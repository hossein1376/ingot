//! The language server only previews edits. Validate the complete edit set
//! in overlays, including unopened files, before returning or applying any.
use super::*;
use crate::commands::{self, Output};
use ingot_diag::diagnostic::Diagnostic;

pub fn rename(
    at: &str,
    new: Option<&str>,
    overlays: &Overlays,
    dry_run: bool,
    started: Instant,
) -> Output {
    rename_in(
        &mut Session::Once(None),
        at,
        new,
        overlays,
        dry_run,
        started,
    )
}

pub(crate) fn rename_in(
    session: &mut Session,
    at: &str,
    new: Option<&str>,
    overlays: &Overlays,
    dry_run: bool,
    started: Instant,
) -> Output {
    match plan(session, at, new, overlays, dry_run, started) {
        Ok(output) => output,
        Err(message) => commands::failure("rename", message, started),
    }
}

fn plan(
    session: &mut Session,
    at: &str,
    new: Option<&str>,
    overlays: &Overlays,
    dry_run: bool,
    started: Instant,
) -> Result<Output, String> {
    let (analysis, file, offset) = analyze_position(session, at, overlays, false)?;
    if !analysis.accepted() {
        return Err("Resolve package errors before renaming a symbol".into());
    }
    let sources = &analysis.sources;
    let source = sources.get(file);
    let token = token_at(&source.text, offset).ok_or("Select a declared identifier")?;
    let front = analysis.front_end.as_mut().ok_or("No checked package")?;
    let context = Context::new(sources, front);
    let occurrences = context.occurrences();
    let selected = occurrences
        .iter()
        .find(|r| r.file == file && r.span == token.span)
        .ok_or("Select a declared identifier")?;
    let target = selected.target;
    let old = editable_name(&context, target, source.text_of(token.span))?;
    let Some(new) = new else {
        let line = object(vec![
            ("type", Json::String("rename_range".into())),
            ("span", span_json(sources, &source.path, token.span)),
        ]);
        return Ok(success(vec![line.to_text()], String::new(), 0, 0, started));
    };

    let reject = |code, message: String| {
        let d = Diagnostic::new(code, message, source, token.span);
        Output {
            lines: vec![d.to_json(sources), summary(false, 0, 0, started)],
            human: format!("{} {}\n", d.code, d.message),
            error: None,
            not_implemented: vec![],
            exit: 1,
        }
    };
    let (tokens, errors) = lex(&Source::new("<name>", new));
    let valid = errors.is_empty()
        && tokens.len() == 2
        && new != "_"
        && matches!((&token.kind, &tokens[0].kind),
            (TokenKind::Ident(_), TokenKind::Ident(s)) | (TokenKind::TypeIdent(_), TokenKind::TypeIdent(s)) if s == new);
    if !valid {
        return Ok(reject(
            "E0104",
            format!("Expected a single identifier of the same class as `{old}`"),
        ));
    }
    if old == new {
        return Ok(success(vec![], String::new(), 0, 0, started));
    }

    let mut edits = collect_edits(&context, &occurrences, target, old, new)?;
    let mut revised = BTreeMap::new();
    for (i, span, text) in edits.iter().rev() {
        let updated = revised
            .entry(*i)
            .or_insert_with(|| sources.get(*i).text.clone());
        updated.replace_range(span.start..span.end, text);
    }
    if let Some((code, message)) = verify(sources, source, overlays, &revised, &occurrences)? {
        return Ok(reject(code, message));
    }
    if !dry_run {
        if !overlays.is_empty() {
            return Err("Cannot write a preview with unsaved documents".into());
        }
        apply(sources, source, &revised)?;
    }
    edits.sort_by_key(|(i, span, _)| (&sources.get(*i).path, span.start));
    let mut human = String::new();
    let lines = edits
        .iter()
        .map(|(i, span, text)| {
            let file = sources.get(*i);
            let pos = file.position(span.start);
            human.push_str(&format!(
                "{}:{}:{} {old} -> {text}\n",
                file.path, pos.line, pos.col
            ));
            object(vec![
                ("type", Json::String("edit".into())),
                ("span", span_json(sources, &sources.get(*i).path, *span)),
                ("text", Json::String(text.clone())),
            ])
            .to_text()
        })
        .collect();
    Ok(success(lines, human, edits.len(), revised.len(), started))
}

fn editable_name<'a>(
    context: &'a Context<'_>,
    target: Target,
    spelling: &str,
) -> Result<&'a str, String> {
    let old = match target {
        Target::Alias(_) => return Err("Select the original declaration or its import path".into()),
        Target::Local(id) => &context.checked_package().local(id).name,
        Target::Def(id) => {
            let def = context.sema.def(id);
            if context.sema.module(def.module).package != context.package_id
                || context.is_hidden(id)
            {
                return Err("Rename a dependency in its own package".into());
            }
            if !matches!(
                def.kind,
                DefKind::Fn
                    | DefKind::Struct
                    | DefKind::Enum
                    | DefKind::Field
                    | DefKind::Variant
                    | DefKind::Const
                    | DefKind::Static
                    | DefKind::TypeAlias
                    | DefKind::AssocType
                    | DefKind::GenericParam { .. }
                    | DefKind::Interface
            ) {
                return Err("This declaration cannot be renamed with text edits".into());
            }
            &def.name
        }
    };
    if old == "self" || old == "_" || spelling != old {
        return Err(
            "Select a declared identifier. Aliases and receivers have fixed spellings here.".into(),
        );
    }
    Ok(old)
}

fn collect_edits(
    context: &Context<'_>,
    occurrences: &[Occurrence],
    target: Target,
    old: &str,
    new: &str,
) -> Result<Vec<(usize, Span, String)>, String> {
    // A shorthand field can stand for both the field and a local. Expand
    // it so the unselected binding keeps exactly its old meaning.
    let mut names = BTreeMap::new();
    for r in occurrences {
        names
            .entry((r.file, r.span.start, r.span.end))
            .or_insert_with(Vec::new)
            .push(r.target);
    }
    let mut edits = Vec::new();
    for ((i, start, end), targets) in names {
        if !targets.contains(&target) {
            continue;
        }
        let src = context.sources.get(i);
        if src.text.get(start..end) != Some(old) {
            return Err("Cannot isolate the name in this binding".into());
        }
        let replacement = if targets.iter().any(|t| *t != target) {
            match target {
                Target::Local(_) => format!("{old}: {new}"),
                Target::Def(id) if context.sema.def(id).kind == DefKind::Field => {
                    format!("{new}: {old}")
                }
                _ => return Err("Ambiguous binding".into()),
            }
        } else {
            new.to_string()
        };
        edits.push((i, Span::new(start, end), replacement));
    }
    if edits.is_empty() {
        return Err("No editable occurrences".into());
    }
    Ok(edits)
}

fn verify(
    sources: &Sources,
    source: &Source,
    overlays: &Overlays,
    revised: &BTreeMap<usize, String>,
    occurrences: &[Occurrence],
) -> Result<Option<(&'static str, String)>, String> {
    let mut preview = overlays.clone();
    for (&i, text) in revised {
        preview.insert(&sources.get(i).absolute, text.clone());
    }
    let root = crate::loader::manifest_dir(&source.absolute, &Files::new(preview.clone()))
        .unwrap_or_else(|| source.absolute.clone());
    let mut check = analyze_with_overlays(&root, preview).map_err(|e| e.to_string())?;
    if let Some(d) = check
        .diagnostics
        .iter()
        .find(|d| matches!(d.code, "E0308" | "E0309"))
    {
        return Ok(Some((d.code, d.message.clone())));
    }
    if !check.accepted() {
        return Err(check.diagnostics.first().map_or_else(
            || "Unable to verify the renamed package".into(),
            |d| format!("Rename would cause {} {}", d.code, d.message),
        ));
    }
    // Names do not change declaration order. Require every use to resolve
    // to the same declaration after the edit, including untouched uses.
    let after = Context::new(
        &check.sources,
        check.front_end.as_mut().ok_or("No checked package")?,
    )
    .occurrences();
    let identity = |r: &Occurrence| (r.file, r.owner, r.target);
    if !occurrences
        .iter()
        .map(identity)
        .eq(after.iter().map(identity))
    {
        return Ok(Some((
            "E0309",
            "Rename would change which declaration a name refers to".into(),
        )));
    }
    Ok(None)
}

// Preflight every target before modifying any file. Holding the descriptors
// avoids truncating a file when opening a later target fails.
fn apply(
    sources: &Sources,
    source: &Source,
    revised: &BTreeMap<usize, String>,
) -> Result<(), String> {
    use std::fs::OpenOptions;
    use std::io::{Read, Seek, Write};
    fn replace(file: &mut std::fs::File, text: &str) -> std::io::Result<()> {
        file.rewind()?;
        file.write_all(text.as_bytes())?;
        file.set_len(text.len() as u64)
    }
    let root = crate::loader::manifest_dir(&source.absolute, &Files::default())
        .or_else(|| source.absolute.parent().map(Path::to_path_buf))
        .ok_or("Missing package root")?
        .canonicalize()
        .map_err(|e| e.to_string())?;
    let mut paths = BTreeSet::new();
    let mut files = Vec::new();
    for (&i, text) in revised {
        let src = sources.get(i);
        let fail = |e| format!("{}: {e}", src.path);
        let path = src.absolute.canonicalize().map_err(fail)?;
        if !path.starts_with(&root) || !paths.insert(path.clone()) {
            return Err(format!(
                "{} is outside the package or aliases another edit",
                src.path
            ));
        }
        let mut file = OpenOptions::new()
            .read(true)
            .write(true)
            .open(path)
            .map_err(fail)?;
        let mut current = String::new();
        file.read_to_string(&mut current).map_err(fail)?;
        if current != src.text {
            return Err(format!("{} changed during rename", src.path));
        }
        files.push((src, file, text));
    }
    for i in 0..files.len() {
        let (src, file, text) = &mut files[i];
        if let Err(error) = replace(file, text) {
            let mut message = format!("{}: {error}", src.path);
            for (prev, file, _) in files[..=i].iter_mut().rev() {
                if let Err(e) = replace(file, &prev.text) {
                    message.push_str(&format!("\nCould not restore {}: {e}", prev.path));
                }
            }
            return Err(message);
        }
    }
    Ok(())
}

fn summary(ok: bool, edits: usize, files: usize, started: Instant) -> String {
    format!(
        r#"{{"type":"summary","command":"rename","ok":{ok},"protocol":1,"edits":{edits},"files":{files},"ms":{}}}"#,
        started.elapsed().as_millis()
    )
}

fn success(
    mut lines: Vec<String>,
    human: String,
    edits: usize,
    files: usize,
    started: Instant,
) -> Output {
    lines.push(summary(true, edits, files, started));
    Output {
        lines,
        human,
        error: None,
        not_implemented: vec![],
        exit: 0,
    }
}
