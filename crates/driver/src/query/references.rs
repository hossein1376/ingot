//! Roles attach to resolved names, never to spelling matches. A place used
//! as a projection base is inspected without moving the whole place.
use super::*;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Role {
    Definition,
    Import,
    Read,
    Argument,
    Inspect,
    Value(TypeId),
    Write,
    Borrow,
    BorrowMut,
    Call(Option<ReceiverMode>),
    Type,
    Construct,
    Match,
}

impl Role {
    pub(super) fn projection(self) -> Self {
        match self {
            Self::Write | Self::Borrow | Self::BorrowMut => self,
            _ => Self::Inspect,
        }
    }

    fn name(self, context: &mut Context<'_>) -> &'static str {
        match self {
            Self::Definition => "definition",
            Self::Import => "import",
            Self::Write => "write",
            Self::Borrow => "borrow",
            Self::BorrowMut => "borrow_mut",
            Self::Call(_) => "call",
            Self::Type => "type",
            Self::Construct => "construct",
            Self::Match => "match",
            Self::Value(ty) if context.declarations.props(ty).copy == Tri::No => "move",
            Self::Value(_) | Self::Read | Self::Argument | Self::Inspect => "read",
        }
    }
}

pub(super) fn query(
    sources: &Sources,
    front: &mut FrontEnd,
    file: usize,
    span: Span,
    started: Instant,
) -> QueryOutcome {
    // The workspace is resolved once. DefIds are unique in this graph,
    // but each package has its own numbering for local bindings.
    let checked = front.checked_packages.clone();
    let mut context = Context::new(sources, front);
    let Some(selected) = checked.iter().copied().find(|&i| {
        context.packages[i]
            .modules
            .iter()
            .any(|m| context.sema.module(m.module).file == Some(file))
    }) else {
        return empty("refs", started);
    };
    context.select_package(selected);
    let mut occurrences = context.occurrences();
    let Some(cursor) = occurrences
        .iter()
        .find(|r| r.file == file && r.span == span)
    else {
        return empty("refs", started);
    };
    let target = context.canonical(cursor.target);
    if matches!(target, Target::Def(_)) {
        for i in checked {
            if i != selected {
                context.select_package(i);
                occurrences.extend(
                    context
                        .occurrences()
                        .into_iter()
                        .filter(|r| !matches!(r.target, Target::Local(_))),
                );
            }
        }
    }
    context.references(target, &occurrences, started)
}

impl Context<'_> {
    fn select_package(&mut self, i: usize) {
        self.checked = i;
        self.package_id = self.packages[i]
            .modules
            .first()
            .map(|m| self.sema.module(m.module).package)
            .unwrap_or(PackageId(u32::MAX));
    }

    fn canonical(&self, target: Target) -> Target {
        if let Target::Alias(def) = target {
            return Target::Def(def);
        }
        if let Target::Def(def) = target
            && matches!(self.sema.def(def).kind, DefKind::SelfTy)
            && let Some(parent) = self.self_target(def)
        {
            return Target::Def(parent);
        }
        target
    }

    fn references(
        &mut self,
        target: Target,
        occurrences: &[Occurrence],
        started: Instant,
    ) -> QueryOutcome {
        let mut uses = Vec::new();
        if let Target::Def(def) = target {
            if self.is_hidden(def) {
                // Builtin Iter.Item has no file-backed declaration, but
                // impl aliases and projections in source are still uses.
                if self.sema.def(def).kind != DefKind::AssocType {
                    return empty("refs", started);
                }
            } else if let Some(info) = self.infos.get(&def) {
                // Standard library declarations can be outside the checked bodies.
                uses.push(Occurrence {
                    file: info.file,
                    span: info.name,
                    target,
                    owner: Some(def),
                    role: Role::Definition,
                });
            } else {
                return empty("refs", started);
            }
        }
        uses.extend(
            occurrences
                .iter()
                .copied()
                .filter(|use_| self.canonical(use_.target) == target),
        );
        uses.sort_by_key(|r| (&self.sources.get(r.file).path, r.span.start, r.span.end));
        uses.dedup_by_key(|r| (r.file, r.span));
        let mut human = String::new();
        let mut lines = Vec::new();
        for r in uses {
            let file = self.sources.get(r.file);
            let role = r.role.name(self);
            let container = r
                .owner
                .and_then(|owner| self.def_path(owner))
                .or_else(|| {
                    self.module_of_file(r.file)
                        .map(|module| self.sema.module(module).path.clone())
                })
                .unwrap_or_default();
            let pos = file.position(r.span.start);
            human.push_str(&format!(
                "{}:{}:{} {role} {container}\n",
                file.path, pos.line, pos.col
            ));
            lines.push(
                object(vec![
                    ("type", Json::String("reference".into())),
                    ("span", span_json(self.sources, &file.path, r.span)),
                    ("role", Json::String(role.into())),
                    ("in", Json::String(container)),
                ])
                .to_text(),
            );
        }
        lines.push(summary("refs", true, started));
        QueryOutcome {
            lines,
            human,
            ..Default::default()
        }
    }
}
