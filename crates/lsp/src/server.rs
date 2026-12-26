//! The LSP server state: lifecycle, open documents as overlays, checks through
//! `ingot serve`, diagnostics, positions and code actions.

use crate::position::{self, Encoding};
use crate::uri;
use ingot_diag::json::Json;
use ingot_driver::{files, loader, query as driver_query, serve};
use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};

#[derive(Clone, Debug)]
struct Document {
    /// Normalised absolute path: the key that span paths are matched with.
    path: PathBuf,
    text: String,
}

#[derive(Clone, Debug)]
struct StoredEdit {
    file: PathBuf,
    start: usize,
    end: usize,
    text: String,
}

#[derive(Clone, Debug)]
struct StoredFix {
    message: String,
    edits: Vec<StoredEdit>,
}

#[derive(Clone, Debug)]
struct StoredDiagnostic {
    /// The published LSP diagnostic, returned in a code action's `diagnostics`.
    lsp: Json,
    start: usize,
    end: usize,
    fixes: Vec<StoredFix>,
}

#[derive(Clone, Debug)]
struct CheckTarget {
    /// The serve `path`: the package directory, or a file with no manifest.
    path: PathBuf,
    /// The package key used for state and published sets.
    key: PathBuf,
    /// The directory that span paths are relative to.
    root: PathBuf,
}

pub struct Server {
    initialized: bool,
    shutdown: bool,
    encoding: Encoding,
    open: BTreeMap<String, Document>,
    compiler: serve::Server,
    next_compiler_id: u64,
    outbox: Vec<Json>,
    /// Per package, the URIs that were published (so stale lists can be cleared).
    published: BTreeMap<PathBuf, BTreeSet<String>>,
    /// Per document URI, the diagnostics of its last publish, for code actions.
    last_diagnostics: BTreeMap<String, Vec<StoredDiagnostic>>,
    logged_not_implemented: BTreeMap<PathBuf, Vec<String>>,
    shown_errors: BTreeMap<PathBuf, BTreeSet<String>>,
    std_root: Option<PathBuf>,
    debug_checks: bool,
}

impl Server {
    pub fn new() -> Self {
        Server {
            initialized: false,
            shutdown: false,
            encoding: Encoding::Utf16,
            open: BTreeMap::new(),
            compiler: serve::Server::new(),
            next_compiler_id: 0,
            outbox: Vec::new(),
            published: BTreeMap::new(),
            last_diagnostics: BTreeMap::new(),
            logged_not_implemented: BTreeMap::new(),
            shown_errors: BTreeMap::new(),
            std_root: loader::std_root().map(|root| files::normalize(&root)),
            debug_checks: std::env::var_os("INGOT_LSP_DEBUG_CHECKS").is_some(),
        }
    }

    /// Messages produced since the last call, in order.
    pub fn take_outbox(&mut self) -> Vec<Json> {
        std::mem::take(&mut self.outbox)
    }

    /// A `window/logMessage` (type 1 = error, 4 = log).
    pub fn log(&mut self, kind: i64, message: &str) {
        self.outbox.push(notification(
            "window/logMessage",
            object(vec![("type", number(kind)), ("message", string(message))]),
        ));
    }

    /// Apply a batch: notifications in order, then one check per touched package, then
    /// the code-action requests. Returns an exit status when `exit` arrived.
    pub fn handle_batch(&mut self, messages: &[String]) -> Option<u8> {
        let mut touched = BTreeSet::new();
        let mut deferred: Vec<(String, Json, Json)> = Vec::new();
        for text in messages {
            let value = match ingot_diag::json::parse(text) {
                Ok(value) => value,
                Err(error) => {
                    self.log(1, &format!("invalid JSON message: {error}"));
                    continue;
                }
            };
            let Json::Object(members) = &value else {
                self.log(1, "a message is not a JSON object");
                continue;
            };
            let Some(method) = member(members, "method").and_then(Json::as_str) else {
                self.log(1, "a message has no `method`");
                continue;
            };
            let method = method.to_string();
            let params = member(members, "params").cloned().unwrap_or(Json::Null);
            let id = member(members, "id").cloned();
            if method == "exit" {
                return Some(if self.shutdown { 0 } else { 1 });
            }
            match id {
                Some(id) => self.handle_request(&method, id, &params, &mut deferred),
                None => self.handle_notification(&method, &params, &mut touched),
            }
        }
        // Install just the final text of each changed document. Checks see
        // the whole batch, including any dependency and std overlays.
        if !touched.is_empty() {
            let files = self.current_files();
            for path in &touched {
                self.send_overlay(path, files.overlays().get(path));
            }
            // Also validate other open roots. The compiler can reuse the
            // entire check when the loaded graph and std are unchanged.
            touched.extend(self.open.values().map(|d| d.path.clone()));
            let mut targets = BTreeMap::new();
            for path in touched {
                let target = check_target(&path, &files);
                targets.entry(target.key.clone()).or_insert(target);
            }
            for target in targets.values() {
                self.check(target);
            }
        }
        for (method, id, params) in deferred {
            match method.as_str() {
                "textDocument/codeAction" => self.code_action(id, &params),
                "textDocument/formatting" => self.formatting(id, &params),
                "textDocument/definition" => self.definition(id, &params),
                "textDocument/references" => self.references(id, &params, false),
                "textDocument/documentHighlight" => self.references(id, &params, true),
                "textDocument/prepareRename" => self.rename(id, &params, true),
                "textDocument/rename" => self.rename(id, &params, false),
                "textDocument/hover" => self.hover(id, &params),
                "textDocument/documentSymbol" => self.document_symbol(id, &params),
                "workspace/symbol" => self.workspace_symbol(id, &params),
                "textDocument/completion" => self.completion(id, &params),
                _ => {}
            }
        }
        None
    }

    fn handle_request(
        &mut self,
        method: &str,
        id: Json,
        params: &Json,
        deferred: &mut Vec<(String, Json, Json)>,
    ) {
        if self.shutdown {
            self.error(id, -32600, "the server has been shut down");
            return;
        }
        if method == "initialize" {
            self.initialize(id, params);
            return;
        }
        if !self.initialized {
            self.error(id, -32002, "the server is not initialized");
            return;
        }
        match method {
            "shutdown" => {
                self.shutdown = true;
                self.result(id, Json::Null);
            }
            "textDocument/codeAction"
            | "textDocument/formatting"
            | "textDocument/definition"
            | "textDocument/references"
            | "textDocument/documentHighlight"
            | "textDocument/prepareRename"
            | "textDocument/rename"
            | "textDocument/hover"
            | "textDocument/documentSymbol"
            | "workspace/symbol"
            | "textDocument/completion" => deferred.push((method.to_string(), id, params.clone())),
            other => self.error(id, -32601, &format!("unknown request `{other}`")),
        }
    }

    fn handle_notification(
        &mut self,
        method: &str,
        params: &Json,
        touched: &mut BTreeSet<PathBuf>,
    ) {
        if self.shutdown || !self.initialized {
            return;
        }
        match method {
            "textDocument/didOpen" => self.did_open(params, touched),
            "textDocument/didChange" => self.did_change(params, touched),
            "textDocument/didClose" => self.did_close(params, touched),
            // `initialized`, `$/cancelRequest` and everything unknown: nothing to do.
            _ => {}
        }
    }

    fn initialize(&mut self, id: Json, params: &Json) {
        if self.initialized {
            self.error(id, -32600, "the server is already initialized");
            return;
        }
        self.initialized = true;
        if client_offers_utf8(params) {
            self.encoding = Encoding::Utf8;
        }
        let capabilities = object(vec![
            (
                "textDocumentSync",
                object(vec![("openClose", Json::Bool(true)), ("change", number(2))]),
            ),
            (
                "codeActionProvider",
                object(vec![(
                    "codeActionKinds",
                    Json::Array(vec![string("quickfix")]),
                )]),
            ),
            ("positionEncoding", string(self.encoding.name())),
            ("definitionProvider", Json::Bool(true)),
            ("referencesProvider", Json::Bool(true)),
            ("documentHighlightProvider", Json::Bool(true)),
            (
                "renameProvider",
                object(vec![("prepareProvider", Json::Bool(true))]),
            ),
            ("documentFormattingProvider", Json::Bool(true)),
            ("hoverProvider", Json::Bool(true)),
            ("documentSymbolProvider", Json::Bool(true)),
            ("workspaceSymbolProvider", Json::Bool(true)),
            (
                "completionProvider",
                object(vec![(
                    "triggerCharacters",
                    Json::Array(vec![string("."), string("@")]),
                )]),
            ),
        ]);
        self.result(
            id,
            object(vec![
                ("capabilities", capabilities),
                (
                    "serverInfo",
                    object(vec![
                        ("name", string("ingot-lsp")),
                        ("version", string(env!("CARGO_PKG_VERSION"))),
                    ]),
                ),
            ]),
        );
    }

    fn did_open(&mut self, params: &Json, touched: &mut BTreeSet<PathBuf>) {
        let Some(document) = params.get("textDocument") else {
            return;
        };
        let Some(uri) = document.get("uri").and_then(Json::as_str) else {
            return;
        };
        let Some(text) = document.get("text").and_then(Json::as_str) else {
            return;
        };
        let Some(path) = uri::from_uri(uri) else {
            self.log(1, &format!("unsupported document URI `{uri}`"));
            return;
        };
        let path = files::normalize(&path);
        self.open.insert(
            uri.to_string(),
            Document {
                path: path.clone(),
                text: text.to_string(),
            },
        );
        touched.insert(path);
    }

    fn did_change(&mut self, params: &Json, touched: &mut BTreeSet<PathBuf>) {
        let Some(uri) = params
            .get("textDocument")
            .and_then(|document| document.get("uri"))
            .and_then(Json::as_str)
        else {
            return;
        };
        let Some(Json::Array(changes)) = params.get("contentChanges") else {
            return;
        };
        let Some(document) = self.open.get_mut(uri) else {
            self.log(
                1,
                &format!("didChange for a document that is not open: `{uri}`"),
            );
            return;
        };
        if changes.is_empty() {
            return;
        }
        let Some(text) = changed_text(&document.text, changes, self.encoding) else {
            self.log(
                1,
                &format!("invalid didChange for `{uri}`; keeping the previous text"),
            );
            return;
        };
        document.text = text;
        touched.insert(document.path.clone());
    }

    fn did_close(&mut self, params: &Json, touched: &mut BTreeSet<PathBuf>) {
        let Some(uri) = params
            .get("textDocument")
            .and_then(|document| document.get("uri"))
            .and_then(Json::as_str)
        else {
            return;
        };
        let Some(document) = self.open.remove(uri) else {
            return;
        };
        touched.insert(document.path);
    }

    fn send_overlay(&mut self, path: &Path, text: Option<&str>) {
        let file = path.to_string_lossy().into_owned();
        let text = match text {
            Some(text) => string(text),
            None => Json::Null,
        };
        let lines = self.compiler_request(
            "overlay",
            vec![
                ("file".to_string(), string(&file)),
                ("text".to_string(), text),
            ],
        );
        for line in lines {
            if line.get("type").and_then(Json::as_str) == Some("error") {
                let message = line
                    .get("message")
                    .and_then(Json::as_str)
                    .unwrap_or("overlay failed");
                self.log(1, message);
            }
        }
    }

    fn compiler_request(&mut self, command: &str, args: Vec<(String, Json)>) -> Vec<Json> {
        self.next_compiler_id += 1;
        let request = object(vec![
            ("id", number(self.next_compiler_id)),
            ("command", string(command)),
            ("args", Json::Object(args)),
        ]);
        self.compiler
            .handle(&request.to_text())
            .iter()
            .filter_map(|line| ingot_diag::json::parse(line).ok())
            .collect()
    }

    fn current_files(&self) -> files::Files {
        let mut overlays = files::Overlays::new();
        for document in self.open.values() {
            overlays.insert(&document.path, document.text.clone());
        }
        files::Files::new(overlays)
    }

    fn check(&mut self, target: &CheckTarget) {
        if self.debug_checks {
            self.log(4, &format!("check {}", target.path.display()));
        }
        let path = target.path.to_string_lossy().into_owned();
        let lines = self.compiler_request("check", vec![("path".to_string(), string(&path))]);
        self.publish(target, &lines);
    }

    fn publish(&mut self, target: &CheckTarget, lines: &[Json]) {
        let mut summary = None;
        let mut error = None;
        let mut grouped: BTreeMap<String, (Vec<Json>, Vec<StoredDiagnostic>)> = BTreeMap::new();
        for line in lines {
            match line.get("type").and_then(Json::as_str) {
                Some("diagnostic") => {
                    if let Some((uri, lsp, stored)) = self.lsp_diagnostic(line, target) {
                        let entry = grouped.entry(uri).or_default();
                        entry.0.push(lsp);
                        entry.1.push(stored);
                    }
                }
                Some("summary") => summary = Some(line.clone()),
                Some("error") => {
                    error = line
                        .get("message")
                        .and_then(Json::as_str)
                        .map(str::to_string);
                }
                _ => {}
            }
        }
        if let Some(message) = error {
            let shown = self.shown_errors.entry(target.key.clone()).or_default();
            if shown.insert(message.clone()) {
                self.show_message(&message);
            }
            return;
        }
        self.shown_errors.remove(&target.key);

        if let Some(summary) = summary {
            let list: Vec<String> = match summary.get("not_implemented") {
                Some(Json::Array(items)) => items
                    .iter()
                    .filter_map(Json::as_str)
                    .map(str::to_string)
                    .collect(),
                _ => Vec::new(),
            };
            let previous = self
                .logged_not_implemented
                .get(&target.key)
                .cloned()
                .unwrap_or_default();
            if list != previous {
                let message = if list.is_empty() {
                    "not implemented: none".to_string()
                } else {
                    format!("not implemented: {}", list.join("; "))
                };
                self.log(4, &message);
                self.logged_not_implemented.insert(target.key.clone(), list);
            }
        }

        let previous = self.published.get(&target.key).cloned().unwrap_or_default();
        let files = self.current_files();
        let mut open_uris = BTreeSet::new();
        for (uri, document) in &self.open {
            if check_target(&document.path, &files).key == target.key {
                open_uris.insert(uri.clone());
            }
        }
        let mut all: BTreeSet<String> = grouped.keys().cloned().collect();
        all.extend(previous);
        all.extend(open_uris);
        let mut published = BTreeSet::new();
        for uri in all {
            let (diagnostics, stored) = grouped.remove(&uri).unwrap_or_default();
            self.publish_uri(&uri, diagnostics);
            self.last_diagnostics.insert(uri.clone(), stored);
            published.insert(uri);
        }
        self.published.insert(target.key.clone(), published);
    }

    fn lsp_diagnostic(
        &mut self,
        diagnostic: &Json,
        target: &CheckTarget,
    ) -> Option<(String, Json, StoredDiagnostic)> {
        let span = diagnostic.get("span")?;
        let file = span.get("file").and_then(Json::as_str)?;
        let path = match self.place(file, target) {
            Some(path) => path,
            None => {
                self.log(1, &format!("cannot place a diagnostic in `{file}`"));
                return None;
            }
        };
        let Some(text) = self.text_for_path(&path) else {
            self.log(
                1,
                &format!("cannot read `{}` for a diagnostic", path.display()),
            );
            return None;
        };
        let Some((start, end)) = offsets(span) else {
            self.log(1, "a diagnostic has no byte offsets");
            return None;
        };
        let range = range_for(&text, start, end, self.encoding);
        let code = diagnostic.get("code").and_then(Json::as_str).unwrap_or("");
        let message = diagnostic
            .get("message")
            .and_then(Json::as_str)
            .unwrap_or("");
        let mut members = vec![
            ("range", range),
            ("severity", number(1)),
            ("code", string(code)),
            ("source", string("ingot")),
            ("message", string(message)),
        ];
        let mut related = Vec::new();
        if let Some(Json::Array(items)) = diagnostic.get("related") {
            for item in items {
                let role = item.get("role").and_then(Json::as_str).unwrap_or("");
                let Some(span) = item.get("span") else {
                    continue;
                };
                let Some(file) = span.get("file").and_then(Json::as_str) else {
                    continue;
                };
                let Some(path) = self.place(file, target) else {
                    self.log(1, &format!("cannot place related information in `{file}`"));
                    continue;
                };
                let Some(text) = self.text_for_path(&path) else {
                    continue;
                };
                let Some((start, end)) = offsets(span) else {
                    continue;
                };
                related.push(object(vec![
                    (
                        "location",
                        object(vec![
                            ("uri", string(&self.uri_for_path(&path))),
                            ("range", range_for(&text, start, end, self.encoding)),
                        ]),
                    ),
                    ("message", string(role)),
                ]));
            }
        }
        if !related.is_empty() {
            members.push(("relatedInformation", Json::Array(related)));
        }
        let lsp = object(members);
        let mut fixes = Vec::new();
        if let Some(Json::Array(items)) = diagnostic.get("fixes") {
            for fix in items {
                let message = fix
                    .get("message")
                    .and_then(Json::as_str)
                    .unwrap_or("fix")
                    .to_string();
                let Some(Json::Array(edits)) = fix.get("edits") else {
                    continue;
                };
                let mut stored = Vec::new();
                let mut usable = true;
                for edit in edits {
                    let Some(span) = edit.get("span") else {
                        usable = false;
                        break;
                    };
                    let Some(file) = span.get("file").and_then(Json::as_str) else {
                        usable = false;
                        break;
                    };
                    let Some(path) = self.place(file, target) else {
                        usable = false;
                        break;
                    };
                    let Some((start, end)) = offsets(span) else {
                        usable = false;
                        break;
                    };
                    stored.push(StoredEdit {
                        file: path,
                        start,
                        end,
                        text: edit
                            .get("text")
                            .and_then(Json::as_str)
                            .unwrap_or("")
                            .to_string(),
                    });
                }
                if usable {
                    fixes.push(StoredFix {
                        message,
                        edits: stored,
                    });
                }
            }
        }
        let stored = StoredDiagnostic {
            lsp: lsp.clone(),
            start,
            end,
            fixes,
        };
        Some((self.uri_for_path(&path), lsp, stored))
    }

    fn formatting(&mut self, id: Json, params: &Json) {
        let mut edits = Vec::new();
        if let Some((_, path, text)) = self.document(params) {
            let lines = self.compiler_request(
                "fmt",
                vec![("path".into(), string(&path.to_string_lossy()))],
            );
            for line in lines {
                match line.get("type").and_then(Json::as_str) {
                    Some("formatted") => {
                        if let Some(new) = line.get("text").and_then(Json::as_str)
                            && new != text
                        {
                            edits.push(object(vec![
                                ("range", range_for(&text, 0, text.len(), self.encoding)),
                                ("newText", string(new)),
                            ]));
                        }
                    }
                    Some("error") => {
                        self.error(
                            id,
                            -32803,
                            line.get("message")
                                .and_then(Json::as_str)
                                .unwrap_or("Formatting failed"),
                        );
                        return;
                    }
                    _ => {}
                }
            }
        }
        self.result(id, Json::Array(edits));
    }

    fn code_action(&mut self, id: Json, params: &Json) {
        let mut actions = Vec::new();
        if let Some(uri) = params
            .get("textDocument")
            .and_then(|document| document.get("uri"))
            .and_then(Json::as_str)
        {
            let text = self
                .open
                .get(uri)
                .map(|document| document.text.clone())
                .or_else(|| uri::from_uri(uri).and_then(|path| std::fs::read_to_string(path).ok()));
            if let (Some(text), Some(range)) = (text, params.get("range")) {
                let start = point_offset(range.get("start"), &text, self.encoding);
                let end = point_offset(range.get("end"), &text, self.encoding);
                let stored = self.last_diagnostics.get(uri).cloned().unwrap_or_default();
                for diagnostic in stored {
                    if !intersects((diagnostic.start, diagnostic.end), (start, end)) {
                        continue;
                    }
                    for fix in &diagnostic.fixes {
                        let mut changes: BTreeMap<String, Vec<Json>> = BTreeMap::new();
                        let mut usable = true;
                        for edit in &fix.edits {
                            let Some(text) = self.text_for_path(&edit.file) else {
                                usable = false;
                                break;
                            };
                            let range = range_for(&text, edit.start, edit.end, self.encoding);
                            changes
                                .entry(self.uri_for_path(&edit.file))
                                .or_default()
                                .push(object(vec![
                                    ("range", range),
                                    ("newText", string(&edit.text)),
                                ]));
                        }
                        if !usable {
                            continue;
                        }
                        let changes = Json::Object(
                            changes
                                .into_iter()
                                .map(|(uri, edits)| (uri, Json::Array(edits)))
                                .collect(),
                        );
                        actions.push(object(vec![
                            ("title", string(&fix.message)),
                            ("kind", string("quickfix")),
                            ("diagnostics", Json::Array(vec![diagnostic.lsp.clone()])),
                            ("edit", object(vec![("changes", changes)])),
                        ]));
                    }
                }
            }
        }
        self.result(id, Json::Array(actions));
    }

    fn query_request(&mut self, kind: &str, args: Vec<(String, Json)>) -> Vec<Json> {
        let mut all = vec![("kind".to_string(), string(kind))];
        all.extend(args);
        let lines = self.compiler_request("query", all);
        if let Some(error) = lines
            .iter()
            .find(|line| line.get("type").and_then(Json::as_str) == Some("error"))
        {
            let message = error
                .get("message")
                .and_then(Json::as_str)
                .unwrap_or("query failed");
            // Logged, not shown: hover and definition run on every pointer move, and a
            // pop-up per failed query would be noise.
            let message = message.to_string();
            self.log(1, &message);
            return Vec::new();
        }
        lines
    }

    fn document(&self, params: &Json) -> Option<(String, PathBuf, String)> {
        let uri = params
            .get("textDocument")
            .and_then(|document| document.get("uri"))
            .and_then(Json::as_str)?;
        let path = uri::from_uri(uri)?;
        let path = files::normalize(&path);
        let text = self
            .open
            .get(uri)
            .map(|document| document.text.clone())
            .or_else(|| std::fs::read_to_string(&path).ok())?;
        Some((uri.to_string(), path, text))
    }

    fn query_position(
        &self,
        text: &str,
        path: &Path,
        params: &Json,
    ) -> Option<(String, Option<ingot_diag::source::Span>)> {
        let position = params.get("position")?;
        let line = position.get("line").and_then(Json::as_i64)?.max(0) as u32;
        let character = position.get("character").and_then(Json::as_i64)?.max(0) as u32;
        let offset = position::position_to_offset(text, line, character, self.encoding);
        let (query_line, byte_character) =
            position::offset_to_position(text, offset, Encoding::Utf8);
        Some((
            format!(
                "{}:{}:{}",
                path.display(),
                query_line + 1,
                byte_character + 1
            ),
            driver_query::token_span(text, offset),
        ))
    }

    fn target_for(&self, path: &Path) -> CheckTarget {
        let files = self.current_files();
        check_target(path, &files)
    }

    fn references(&mut self, id: Json, params: &Json, highlights: bool) {
        let mut result = Vec::new();
        if let Some((_, path, text)) = self.document(params)
            && let Some((at, _)) = self.query_position(&text, &path, params)
        {
            let files = self.current_files();
            let mut target = check_target(&path, &files);
            if let Ok(root) = loader::reference_root(&path, &files)
                && root != path
            {
                target.root = root;
            }
            let mut texts = BTreeMap::from([(path.clone(), text)]);
            let include = highlights
                || params
                    .get("context")
                    .and_then(|ctx| ctx.get("includeDeclaration"))
                    .and_then(Json::as_bool)
                    .unwrap_or(false);
            let mut paths = None;
            for line in self.query_request("refs", vec![("at".into(), string(&at))]) {
                let Some(role) = line.get("role").and_then(Json::as_str) else {
                    continue;
                };
                if !include && role == "definition" {
                    continue;
                }
                let Some(name) = line
                    .get("span")
                    .and_then(|s| s.get("file"))
                    .and_then(Json::as_str)
                else {
                    continue;
                };
                // External dependencies may have a package-name prefix
                // that differs from the actual directory on disk.
                let file = self
                    .place(name, &target)
                    .filter(|p| files.exists(p))
                    .or_else(|| {
                        paths
                            .get_or_insert_with(|| Self::reference_paths(&target.root, &files))
                            .get(name)
                            .cloned()
                    });
                let Some(file) = file else { continue };
                if highlights && file != path {
                    continue;
                }
                let Some(range) = self.edit_range(&line, &file, &mut texts) else {
                    continue;
                };
                if highlights {
                    let kind = match role {
                        "write" | "borrow_mut" | "definition" => 3,
                        "type" | "import" => 1,
                        _ => 2,
                    };
                    result.push(object(vec![("range", range), ("kind", number(kind))]));
                } else {
                    result.push(object(vec![
                        ("uri", string(&self.uri_for_path(&file))),
                        ("range", range),
                    ]));
                }
            }
        }
        self.result(id, Json::Array(result));
    }

    fn reference_paths(root: &Path, files: &files::Files) -> BTreeMap<String, PathBuf> {
        let options = loader::LoadOptions {
            overlays: files.overlays().clone(),
            cache: ingot_driver::cache::default_cache(),
            ..Default::default()
        };
        let Ok(graph) = loader::load_graph(root, options) else {
            return BTreeMap::new();
        };
        graph
            .packages
            .into_iter()
            .flat_map(|p| p.sources.files)
            .map(|s| (s.path, files::normalize(&s.absolute)))
            .collect()
    }

    fn edit_range(
        &self,
        line: &Json,
        path: &Path,
        texts: &mut BTreeMap<PathBuf, String>,
    ) -> Option<Json> {
        let span = line.get("span")?;
        let (start, end) = offsets(span)?;
        if !texts.contains_key(path) {
            texts.insert(path.to_path_buf(), self.text_for_path(path)?);
        }
        let text = texts.get(path)?;
        text.get(start..end)?;
        Some(range_for(text, start, end, self.encoding))
    }

    fn rename(&mut self, id: Json, params: &Json, prepare: bool) {
        let Some((_, path, text)) = self.document(params) else {
            self.error(id, -32602, "Missing document");
            return;
        };
        let Some((at, _)) = self.query_position(&text, &path, params) else {
            self.error(id, -32602, "Missing position");
            return;
        };
        let mut args = vec![
            ("at".into(), string(&at)),
            ("dry_run".into(), Json::Bool(true)),
        ];
        if prepare {
            args.push(("prepare".into(), Json::Bool(true)));
        } else if let Some(name) = params.get("newName").and_then(Json::as_str) {
            args.push(("new".into(), string(name)));
        } else {
            self.error(id, -32602, "Missing newName");
            return;
        }
        let target = self.target_for(&path);
        let mut texts = BTreeMap::from([(path, text)]);
        let mut changes: BTreeMap<String, Vec<Json>> = BTreeMap::new();
        for line in self.compiler_request("rename", args) {
            match line.get("type").and_then(Json::as_str) {
                Some("diagnostic" | "error") => {
                    if prepare {
                        self.result(id, Json::Null);
                    } else {
                        self.error(
                            id,
                            -32803,
                            line.get("message")
                                .and_then(Json::as_str)
                                .unwrap_or("Cannot rename this symbol"),
                        );
                    }
                    return;
                }
                Some("rename_range" | "edit") => {
                    let Some(file) = line
                        .get("span")
                        .and_then(|s| s.get("file"))
                        .and_then(Json::as_str)
                        .map(|name| target.root.join(name))
                    else {
                        self.error(id, -32803, "Missing rename file");
                        return;
                    };
                    let Some(range) = self.edit_range(&line, &file, &mut texts) else {
                        self.error(id, -32803, "Cannot locate every rename edit");
                        return;
                    };
                    if prepare {
                        self.result(id, range);
                        return;
                    }
                    let Some(replacement) = line.get("text").and_then(Json::as_str) else {
                        self.error(id, -32803, "Incomplete rename edit");
                        return;
                    };
                    changes
                        .entry(self.uri_for_path(&file))
                        .or_default()
                        .push(object(vec![
                            ("range", range),
                            ("newText", string(replacement)),
                        ]));
                }
                _ => {}
            }
        }
        let edits = Json::Object(
            changes
                .into_iter()
                .map(|(uri, edits)| (uri, Json::Array(edits)))
                .collect(),
        );
        self.result(id, object(vec![("changes", edits)]));
    }

    fn definition(&mut self, id: Json, params: &Json) {
        let mut locations = Vec::new();
        if let Some((_uri, path, text)) = self.document(params)
            && let Some((at, _token)) = self.query_position(&text, &path, params)
        {
            let target = self.target_for(&path);
            let lines = self.query_request("def", vec![("at".to_string(), string(&at))]);
            for line in &lines {
                if line.get("type").and_then(Json::as_str) != Some("definition") {
                    continue;
                }
                let Some(span) = line.get("span") else {
                    continue;
                };
                let Some(file) = span.get("file").and_then(Json::as_str) else {
                    continue;
                };
                let Some(path) = self.place(file, &target) else {
                    self.log(1, &format!("cannot place a definition in `{file}`"));
                    continue;
                };
                let Some(text) = self.text_for_path(&path) else {
                    continue;
                };
                let Some((start, end)) = offsets(span) else {
                    continue;
                };
                locations.push(object(vec![
                    ("uri", string(&self.uri_for_path(&path))),
                    ("range", range_for(&text, start, end, self.encoding)),
                ]));
            }
        }
        self.result(
            id,
            if locations.is_empty() {
                Json::Null
            } else {
                Json::Array(locations)
            },
        );
    }

    fn hover(&mut self, id: Json, params: &Json) {
        let Some((_uri, path, text)) = self.document(params) else {
            self.result(id, Json::Null);
            return;
        };
        let Some((at, token)) = self.query_position(&text, &path, params) else {
            self.result(id, Json::Null);
            return;
        };
        let target = self.target_for(&path);
        let definitions = self.query_request("def", vec![("at".to_string(), string(&at))]);
        let types = self.query_request("type", vec![("at".to_string(), string(&at))]);
        let definition = definitions
            .iter()
            .find(|line| line.get("type").and_then(Json::as_str) == Some("definition"));
        let type_line = types
            .iter()
            .find(|line| line.get("type").and_then(Json::as_str) == Some("type_at"));

        let mut range = token.map(|token| range_for(&text, token.start, token.end, self.encoding));
        if let Some(type_line) = type_line
            && let Some(span) = type_line.get("span")
            && let Some(file) = span.get("file").and_then(Json::as_str)
            && let Some(path) = self.place(file, &target)
            && let Some(text) = self.text_for_path(&path)
            && let Some((start, end)) = offsets(span)
        {
            range = Some(range_for(&text, start, end, self.encoding));
        }

        let item = definition
            .and_then(|line| line.get("item"))
            .and_then(Json::as_str)
            .unwrap_or("");
        let name = definition
            .and_then(|line| line.get("path"))
            .and_then(Json::as_str)
            .unwrap_or("");
        let signature = definition
            .and_then(|line| line.get("signature"))
            .and_then(Json::as_str);
        let doc = definition
            .and_then(|line| line.get("doc"))
            .and_then(Json::as_str);
        let of = type_line
            .and_then(|line| line.get("of"))
            .and_then(Json::as_str);
        let mut code = String::new();
        if matches!(item, "param" | "local") {
            if let Some(of) = of {
                code = format!("{name}: {of}");
            } else if !name.is_empty() {
                code = name.to_string();
            }
        } else if let Some(signature) = signature {
            code = signature.to_string();
        } else if !name.is_empty() {
            code = name.to_string();
        }
        if code.is_empty() && of.is_none() {
            self.result(id, Json::Null);
            return;
        }
        let mut value = String::new();
        if !code.is_empty() {
            code = code.replace("```", "` ` `");
            value.push_str("```ingot\n");
            value.push_str(&code);
            value.push_str("\n```");
        }
        if let Some(doc) = doc {
            if !value.is_empty() {
                value.push_str("\n\n");
            }
            value.push_str(doc);
        }
        let same_span = definition
            .zip(type_line)
            .is_some_and(|(a, b)| same_query_span(a.get("span"), b.get("span")));
        // A function's type is its signature again; locals and parameters show it in
        // the code block already.
        if let Some(of) = of
            && !matches!(item, "param" | "local" | "fn")
            && !same_span
        {
            if !value.is_empty() {
                value.push_str("\n\n");
            }
            value.push_str(&format!("type: {of}"));
        }
        let Some(range) = range else {
            self.result(id, Json::Null);
            return;
        };
        self.result(
            id,
            object(vec![
                (
                    "contents",
                    object(vec![
                        ("kind", string("markdown")),
                        ("value", string(&value)),
                    ]),
                ),
                ("range", range),
            ]),
        );
    }

    fn document_symbol(&mut self, id: Json, params: &Json) {
        let mut symbols = Vec::new();
        if let Some((_uri, path, _text)) = self.document(params) {
            let target = self.target_for(&path);
            let lines = self.query_request(
                "symbols",
                vec![("path".to_string(), string(&path.to_string_lossy()))],
            );
            symbols = self.symbols_from_lines(&lines, &target);
        }
        self.result(id, Json::Array(symbols));
    }

    fn workspace_symbol(&mut self, id: Json, params: &Json) {
        let filter = params.get("query").and_then(Json::as_str).unwrap_or("");
        let files = self.current_files();
        let mut packages: BTreeMap<PathBuf, CheckTarget> = BTreeMap::new();
        for document in self.open.values() {
            let target = check_target(&document.path, &files);
            packages.entry(target.key.clone()).or_insert(target);
        }
        let mut symbols = Vec::new();
        for target in packages.values() {
            let mut args = vec![("path".to_string(), string(&target.path.to_string_lossy()))];
            if !filter.is_empty() {
                args.push(("match".to_string(), string(filter)));
            }
            let lines = self.query_request("symbols", args);
            symbols.extend(self.symbols_from_lines(&lines, target));
        }
        self.result(id, Json::Array(symbols));
    }

    fn completion(&mut self, id: Json, params: &Json) {
        let mut raw = Vec::new();
        let mut text = String::new();
        let mut offset = 0usize;
        if let Some((_uri, path, document)) = self.document(params)
            && let Some(position) = params.get("position")
        {
            let line = position
                .get("line")
                .and_then(Json::as_i64)
                .unwrap_or(0)
                .max(0) as u32;
            let character = position
                .get("character")
                .and_then(Json::as_i64)
                .unwrap_or(0)
                .max(0) as u32;
            offset = position::position_to_offset(&document, line, character, self.encoding);
            let (query_line, byte) =
                position::offset_to_position(&document, offset, Encoding::Utf8);
            let at = format!("{}:{}:{}", path.display(), query_line + 1, byte + 1);
            raw = self.query_request("complete", vec![("at".to_string(), string(&at))]);
            text = document;
        }
        let value_member = completion_dot_base(&text, offset).is_some_and(|base| {
            if base.starts_with(|c: char| c.is_ascii_uppercase()) {
                return false;
            }
            // A module's items are all `<module path>.<name>`: if every path in
            // the list ends with the base name, the dot is on a module, not a value.
            let paths: Vec<&str> = raw
                .iter()
                .filter(|line| line.get("type").and_then(Json::as_str) == Some("completion"))
                .filter_map(|line| line.get("path").and_then(Json::as_str))
                .collect();
            if paths.is_empty() {
                return true;
            }
            !paths.iter().all(|path| {
                path.rsplit_once('.').is_some_and(|(prefix, _)| {
                    prefix == base || prefix.ends_with(&format!(".{base}"))
                })
            })
        });
        let mut items = Vec::new();
        for line in &raw {
            if line.get("type").and_then(Json::as_str) != Some("completion") {
                continue;
            }
            let Some(label) = line.get("name").and_then(Json::as_str) else {
                continue;
            };
            let item = line.get("item").and_then(Json::as_str).unwrap_or("local");
            let mut members = vec![
                ("label", string(label)),
                ("kind", number(completion_kind(item, value_member))),
            ];
            let detail = line
                .get("signature")
                .and_then(Json::as_str)
                .or_else(|| line.get("of").and_then(Json::as_str));
            if let Some(detail) = detail {
                members.push(("detail", string(detail)));
            }
            if let Some(doc) = line.get("doc").and_then(Json::as_str) {
                members.push((
                    "documentation",
                    object(vec![("kind", string("markdown")), ("value", string(doc))]),
                ));
            }
            items.push(object(members));
        }
        self.result(
            id,
            object(vec![
                ("isIncomplete", Json::Bool(false)),
                ("items", Json::Array(items)),
            ]),
        );
    }

    fn symbols_from_lines(&mut self, lines: &[Json], target: &CheckTarget) -> Vec<Json> {
        let mut out = Vec::new();
        for line in lines {
            if line.get("type").and_then(Json::as_str) != Some("symbol") {
                continue;
            }
            let Some(path) = line.get("path").and_then(Json::as_str) else {
                continue;
            };
            let item = line.get("item").and_then(Json::as_str).unwrap_or("");
            let Some(span) = line.get("span") else {
                continue;
            };
            let Some(file) = span.get("file").and_then(Json::as_str) else {
                continue;
            };
            let Some(file_path) = self.place(file, target) else {
                continue;
            };
            let Some(text) = self.text_for_path(&file_path) else {
                continue;
            };
            let Some((start, end)) = offsets(span) else {
                continue;
            };
            let name = path.rsplit('.').next().unwrap_or(path);
            let container = path.rsplit_once('.').map(|(left, _)| left);
            let mut members = vec![
                ("name", string(name)),
                ("kind", number(symbol_kind(item, path))),
                (
                    "location",
                    object(vec![
                        ("uri", string(&self.uri_for_path(&file_path))),
                        ("range", range_for(&text, start, end, self.encoding)),
                    ]),
                ),
            ];
            if let Some(container) = container {
                members.push(("containerName", string(container)));
            }
            out.push(object(members));
        }
        out
    }

    fn text_for_path(&self, path: &Path) -> Option<String> {
        if let Some(document) = self.open.values().find(|document| document.path == path) {
            return Some(document.text.clone());
        }
        std::fs::read_to_string(path).ok()
    }

    fn uri_for_path(&self, path: &Path) -> String {
        if let Some((uri, _)) = self.open.iter().find(|(_, document)| document.path == path) {
            return uri.clone();
        }
        uri::to_uri(path)
    }

    fn place(&self, file: &str, target: &CheckTarget) -> Option<PathBuf> {
        if file.starts_with('<') {
            return None;
        }
        if let Some(rest) = file.strip_prefix("std/") {
            let root = self.std_root.as_ref()?;
            if root == &target.root {
                return Some(target.root.join(rest));
            }
            return Some(root.join(rest));
        }
        Some(target.root.join(file))
    }

    fn show_message(&mut self, message: &str) {
        self.outbox.push(notification(
            "window/showMessage",
            object(vec![("type", number(1)), ("message", string(message))]),
        ));
    }

    fn result(&mut self, id: Json, result: Json) {
        self.outbox.push(response(id, result));
    }

    fn error(&mut self, id: Json, code: i64, message: &str) {
        self.outbox.push(object(vec![
            ("jsonrpc", string("2.0")),
            ("id", id),
            (
                "error",
                object(vec![("code", number(code)), ("message", string(message))]),
            ),
        ]));
    }

    fn publish_uri(&mut self, uri: &str, diagnostics: Vec<Json>) {
        self.outbox.push(notification(
            "textDocument/publishDiagnostics",
            object(vec![
                ("uri", string(uri)),
                ("diagnostics", Json::Array(diagnostics)),
            ]),
        ));
    }
}

impl Default for Server {
    fn default() -> Self {
        Server::new()
    }
}

fn same_query_span(a: Option<&Json>, b: Option<&Json>) -> bool {
    let (Some(a), Some(b)) = (a, b) else {
        return false;
    };
    a.get("file") == b.get("file") && offsets(a) == offsets(b)
}

/// LSP.md's completion kinds. A function after a dot on a value is a method.
fn completion_kind(item: &str, value_member: bool) -> i64 {
    match item {
        "fn" if value_member => 2,
        "fn" => 3,
        "field" => 5,
        "variant" => 20,
        "struct" => 22,
        "enum" => 13,
        "interface" => 8,
        "type" | "generic" => 25,
        "const" => 21,
        "static" => 6,
        "local" | "param" => 6,
        "module" => 9,
        "builtin" => 7,
        "builtin_fn" => 3,
        "keyword" => 14,
        _ => 1,
    }
}

/// The last identifier before the dot the cursor is after, if there is one.
fn completion_dot_base(text: &str, offset: usize) -> Option<String> {
    let bytes = text.as_bytes();
    let mut index = offset.min(bytes.len());
    while index > 0 && completion_ident(bytes[index - 1]) {
        index -= 1;
    }
    while index > 0 && bytes[index - 1].is_ascii_whitespace() {
        index -= 1;
    }
    if index == 0 || bytes[index - 1] != b'.' {
        return None;
    }
    index -= 1;
    while index > 0 && bytes[index - 1].is_ascii_whitespace() {
        index -= 1;
    }
    let end = index;
    while index > 0 && completion_ident(bytes[index - 1]) {
        index -= 1;
    }
    Some(text[index..end].to_string())
}

fn completion_ident(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || byte == b'_'
}

fn symbol_kind(item: &str, path: &str) -> i64 {
    match item {
        "fn" => {
            let method = path
                .rsplit_once('.')
                .and_then(|(container, _)| container.rsplit('.').next())
                .and_then(|container| container.chars().next())
                .is_some_and(char::is_uppercase);
            if method { 6 } else { 12 }
        }
        "struct" => 23,
        "enum" => 10,
        "variant" => 22,
        "field" => 8,
        "interface" => 11,
        "type" => 26,
        "const" => 14,
        "static" => 13,
        "test" => 12,
        _ => 12,
    }
}

fn check_target(path: &Path, files: &files::Files) -> CheckTarget {
    if let Some(dir) = loader::manifest_dir(path, files) {
        let root = files::normalize(&dir);
        CheckTarget {
            path: root.clone(),
            key: root.clone(),
            root,
        }
    } else {
        let path = files::normalize(path);
        let root = path
            .parent()
            .map(Path::to_path_buf)
            .unwrap_or_else(|| PathBuf::from("/"));
        CheckTarget {
            path: path.clone(),
            key: path,
            root,
        }
    }
}

fn client_offers_utf8(params: &Json) -> bool {
    params
        .get("capabilities")
        .and_then(|capabilities| capabilities.get("general"))
        .and_then(|general| general.get("positionEncodings"))
        .and_then(|encodings| match encodings {
            Json::Array(items) => Some(items.iter().any(|item| item.as_str() == Some("utf-8"))),
            _ => None,
        })
        .unwrap_or(false)
}

fn member<'a>(members: &'a [(String, Json)], name: &str) -> Option<&'a Json> {
    members
        .iter()
        .rev()
        .find(|(key, _)| key == name)
        .map(|(_, value)| value)
}

fn offsets(span: &Json) -> Option<(usize, usize)> {
    let start = span.get("start")?.get("offset")?.as_i64()?;
    let end = span.get("end")?.get("offset")?.as_i64()?;
    (start >= 0 && end >= 0).then_some((start as usize, end as usize))
}

fn range_for(text: &str, start: usize, end: usize, encoding: Encoding) -> Json {
    let (start_line, start_character) = position::offset_to_position(text, start, encoding);
    let (end_line, end_character) = position::offset_to_position(text, end, encoding);
    object(vec![
        (
            "start",
            object(vec![
                ("line", number(start_line)),
                ("character", number(start_character)),
            ]),
        ),
        (
            "end",
            object(vec![
                ("line", number(end_line)),
                ("character", number(end_character)),
            ]),
        ),
    ])
}

/// The range of each change refers to the result of all preceding changes.
/// Commit the notification only after every edit has been validated.
fn changed_text(original: &str, changes: &[Json], encoding: Encoding) -> Option<String> {
    let mut text = None;
    for change in changes {
        let replacement = change.get("text")?.as_str()?;
        let Some(range) = change.get("range") else {
            text = Some(replacement.to_owned());
            continue;
        };
        let current = text.get_or_insert_with(|| original.to_owned());
        let offset = |name| {
            let point = range.get(name)?;
            let line = u32::try_from(point.get("line")?.as_i64()?).ok()?;
            let column = u32::try_from(point.get("character")?.as_i64()?).ok()?;
            position::edit_offset(current, line, column, encoding)
        };
        let start = offset("start")?;
        let end = offset("end")?;
        if end < start {
            return None;
        }
        current.replace_range(start..end, replacement);
    }
    text
}

fn point_offset(point: Option<&Json>, text: &str, encoding: Encoding) -> usize {
    let Some(point) = point else {
        return 0;
    };
    let line = point.get("line").and_then(Json::as_i64).unwrap_or(0).max(0) as u32;
    let character = point
        .get("character")
        .and_then(Json::as_i64)
        .unwrap_or(0)
        .max(0) as u32;
    position::position_to_offset(text, line, character, encoding)
}

fn intersects(a: (usize, usize), b: (usize, usize)) -> bool {
    let (a_start, a_end) = a;
    let (b_start, b_end) = b;
    if a_start == a_end || b_start == b_end {
        a_start <= b_end && b_start <= a_end
    } else {
        a_start < b_end && b_start < a_end
    }
}

fn notification(method: &str, params: Json) -> Json {
    object(vec![
        ("jsonrpc", string("2.0")),
        ("method", string(method)),
        ("params", params),
    ])
}

fn response(id: Json, result: Json) -> Json {
    object(vec![
        ("jsonrpc", string("2.0")),
        ("id", id),
        ("result", result),
    ])
}

fn object(members: Vec<(&str, Json)>) -> Json {
    Json::Object(
        members
            .into_iter()
            .map(|(key, value)| (key.to_string(), value))
            .collect(),
    )
}

fn string(value: &str) -> Json {
    Json::String(value.to_string())
}

fn number(value: impl ToString) -> Json {
    Json::Number(value.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn request(id: i64, method: &str, params: Json) -> String {
        object(vec![
            ("jsonrpc", string("2.0")),
            ("id", number(id)),
            ("method", string(method)),
            ("params", params),
        ])
        .to_text()
    }

    fn notification_text(method: &str, params: Json) -> String {
        notification(method, params).to_text()
    }

    fn server() -> Server {
        let mut server = Server::new();
        let init = request(1, "initialize", object(vec![]));
        assert!(server.handle_batch(&[init]).is_none());
        let out = server.take_outbox();
        assert!(
            out.iter()
                .any(|m| m.get("id").and_then(Json::as_i64) == Some(1))
        );
        server
    }

    fn did_open(uri: &str, text: &str) -> String {
        notification_text(
            "textDocument/didOpen",
            object(vec![(
                "textDocument",
                object(vec![
                    ("uri", string(uri)),
                    ("languageId", string("ingot")),
                    ("version", number(1)),
                    ("text", string(text)),
                ]),
            )]),
        )
    }

    fn did_change(uri: &str, text: &str) -> String {
        notification_text(
            "textDocument/didChange",
            object(vec![
                (
                    "textDocument",
                    object(vec![("uri", string(uri)), ("version", number(2))]),
                ),
                (
                    "contentChanges",
                    Json::Array(vec![object(vec![("text", string(text))])]),
                ),
            ]),
        )
    }

    #[test]
    fn positions_and_intersections() {
        assert!(intersects((0, 5), (5, 5)));
        assert!(intersects((0, 5), (4, 9)));
        assert!(!intersects((0, 5), (6, 9)));
        assert!(!intersects((0, 5), (5, 9)));
    }

    #[test]
    fn a_batch_of_changes_runs_one_check() {
        let dir = std::env::temp_dir().join(format!("ingot-lsp-batch-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("ingot.toml"), "name = \"app\"\n").unwrap();
        std::fs::write(dir.join("main.ingot"), "// nothing\n").unwrap();
        let path = files::normalize(&dir.join("main.ingot"));
        let uri = uri::to_uri(&path);
        let mut server = server();
        server.debug_checks = true;
        server.handle_batch(&[
            did_open(&uri, "// nothing\n"),
            did_change(&uri, "// a\n"),
            did_change(&uri, "// b\n"),
            did_change(&uri, "// c\n"),
        ]);
        let out = server.take_outbox();
        let checks = out
            .iter()
            .filter(|message| {
                message.get("method").and_then(Json::as_str) == Some("window/logMessage")
                    && message
                        .get("params")
                        .and_then(|params| params.get("message"))
                        .and_then(Json::as_str)
                        .is_some_and(|message| message.starts_with("check "))
            })
            .count();
        assert_eq!(checks, 1, "{out:?}");
        // One overlay plus one check, even when four notifications arrived.
        assert_eq!(server.next_compiler_id, 2);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
