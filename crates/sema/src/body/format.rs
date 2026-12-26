//! Argument counts and type restrictions on @debug and @format (section 35).

use super::Checker;
use crate::format::{self, Conv, Error, Part, Spec};
use crate::hir::ExprKind;
use crate::ty::*;
use ingot_diag::source::Span;

impl Checker<'_, '_, '_> {
    /// Check a format string and its arguments. `fmt` is the string literal argument,
    /// `args` the values, and `what` the builtin's name for messages. Returns whether
    /// the literal and the argument count were usable.
    pub(crate) fn format_string(
        &mut self,
        fmt: crate::hir::ExprId,
        args: &[crate::hir::ExprId],
        what: &str,
    ) -> bool {
        let fmt = self.unparen(fmt);
        let (bytes, span) = match &self.hir.expr(fmt).kind {
            ExprKind::Str(bytes) => (bytes.as_slice(), self.span_of(fmt)),
            _ => {
                let at = self.span_of(fmt);
                self.err(
                    "E0422",
                    format!("the format string of `@{what}` must be a string literal"),
                    at,
                );
                return false;
            }
        };
        // An escape can make decoded offsets differ from source offsets.
        // Then point to the whole literal, including its quotes.
        let text = self.cx.sources.get(self.file).text_of(span);
        let exact = text.len() == bytes.len() + 2 && &text.as_bytes()[1..text.len() - 1] == bytes;
        let at = |range: std::ops::Range<usize>| {
            let base = span.start + 1;
            if exact {
                Span::new(base + range.start, base + range.end)
            } else {
                span
            }
        };
        let mut placeholders = Vec::new();
        let parts = match format::parse(bytes) {
            Ok(parts) => parts,
            Err(e) => {
                let (range, message) = match e {
                    Error::Malformed(r) => {
                        (r, format!("this is not a valid placeholder of `@{what}`"))
                    }
                    Error::WidthOverflow(r) => (
                        r,
                        format!("the field width of `@{what}` exceeds {}", i64::MAX),
                    ),
                    Error::PrecisionOverflow(r) => (
                        r,
                        format!("the precision of `@{what}` exceeds {}", i64::MAX),
                    ),
                };
                self.err("E0422", message, at(range));
                return false;
            }
        };
        for part in parts {
            if let Part::Field { range, spec } = part {
                placeholders.push((at(range), spec));
            }
        }
        if placeholders.len() < args.len() {
            let at = self.span_of(args[placeholders.len()]);
            self.err(
                "E0422",
                format!(
                    "`@{what}` has {} argument(s) but {} placeholder(s)",
                    args.len(),
                    placeholders.len()
                ),
                at,
            );
            return false;
        }
        if placeholders.len() > args.len() {
            for &(span, _) in &placeholders[args.len()..] {
                self.err("E0422", "this placeholder has no argument", span);
            }
            return false;
        }
        let mut ok = true;
        for ((span, spec), &arg) in placeholders.into_iter().zip(args) {
            let t = self.ty_of(arg);
            // Every argument is read, not consumed (section 35): phase 9 sees a
            // shared borrow, so it is not a move.
            if let Some(info) = self.out.exprs.get_mut(&arg) {
                info.shared_read = true;
            }
            if !self.format_spec_ok(spec, t, span) {
                ok = false;
            }
        }
        ok
    }

    fn format_spec_ok(&mut self, p: Spec, t: TypeId, span: Span) -> bool {
        if self.is_poison(t) || self.is_never(t) {
            return true;
        }
        let kind = self.kind(t);
        let int = matches!(kind, TyKind::Int(_))
            || matches!(kind, TyKind::Param(_) | TyKind::Projection(..))
                && self.poss(t).verdict((true, true, false)) == super::ops::Verdict::Ok;
        let float = matches!(kind, TyKind::Float(_))
            || matches!(kind, TyKind::Param(_) | TyKind::Projection(..))
                && self.poss(t).verdict((false, false, true)) == super::ops::Verdict::Ok;
        let bytes = matches!(
            kind,
            TyKind::Slice(_, el) if matches!(self.kind(el), TyKind::Int(IntTy::U8))
        );
        let mut bad = None;
        if p.zero && !(int || float) {
            bad = Some("zero padding");
        } else if p.precision.is_some() && !float {
            bad = Some("a precision");
        } else if let Some(c) = p.conv {
            let ok = match c {
                Conv::HexLower | Conv::HexUpper => int || bytes,
                Conv::Binary | Conv::Octal => int,
            };
            if !ok {
                bad = Some("this conversion");
            }
        }
        if let Some(part) = bad {
            let name = self.name(t);
            self.err(
                "E0422",
                format!("`{name}` does not support {part} in a format spec"),
                span,
            );
            return false;
        }
        true
    }
}
