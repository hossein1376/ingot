//! Shared by ordinary package parsing and the build-time library prefix.

use ingot_diag::diagnostic::Diagnostic;
use ingot_diag::source::Source;
use ingot_sema::ParsedModule;
use ingot_syntax::lexer::lex;
use ingot_syntax::parser::check_operator_mixing;

#[derive(Clone)]
pub(super) struct ParsedFile {
    pub(super) ast: Option<ParsedModule>,
    pub(super) diagnostics: Vec<Diagnostic>,
}

pub(super) fn parse_file(source: &Source) -> ParsedFile {
    let (tokens, mut diagnostics) = lex(source);
    let (ast, parse_diags) = ParsedModule::parse(source, tokens);
    diagnostics.extend(parse_diags);
    diagnostics.extend(check_operator_mixing(ast.tree(), source));
    ParsedFile {
        ast: diagnostics.is_empty().then_some(ast),
        diagnostics,
    }
}
