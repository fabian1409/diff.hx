//! Highlights context lines with Helix's own tree-sitter code, language config,
//! grammars and queries. `diff.scm` looks up the theme colour of each scope.

use crate::change::{Change, Kind, Line};
use helix_core::syntax::{Highlight, HighlightEvent, Loader, Syntax};
use helix_core::Rope;
use helix_loader::workspace_trust::WorkspaceTrust;
use std::sync::OnceLock;

/// Helix's documented syntax scopes. Each capture in a highlight query gets the
/// longest of these that it starts with, as Helix does with a theme's scopes.
const SCOPES: &[&str] = &[
    "attribute",
    "type",
    "type.builtin",
    "type.parameter",
    "type.enum",
    "type.enum.variant",
    "constructor",
    "constant",
    "constant.builtin",
    "constant.builtin.boolean",
    "constant.character",
    "constant.character.escape",
    "constant.numeric",
    "constant.numeric.integer",
    "constant.numeric.float",
    "string",
    "string.regexp",
    "string.special",
    "string.special.path",
    "string.special.url",
    "string.special.symbol",
    "comment",
    "comment.line",
    "comment.line.documentation",
    "comment.block",
    "comment.block.documentation",
    "comment.unused",
    "variable",
    "variable.builtin",
    "variable.parameter",
    "variable.other",
    "variable.other.member",
    "variable.other.member.private",
    "label",
    "punctuation",
    "punctuation.delimiter",
    "punctuation.bracket",
    "punctuation.special",
    "keyword",
    "keyword.control",
    "keyword.control.conditional",
    "keyword.control.repeat",
    "keyword.control.import",
    "keyword.control.return",
    "keyword.control.exception",
    "keyword.operator",
    "keyword.directive",
    "keyword.function",
    "keyword.storage",
    "keyword.storage.type",
    "keyword.storage.modifier",
    "operator",
    "function",
    "function.builtin",
    "function.method",
    "function.method.private",
    "function.macro",
    "function.special",
    "tag",
    "tag.builtin",
    "namespace",
    "special",
    "markup",
    "markup.heading",
    "markup.heading.marker",
    "markup.heading.1",
    "markup.heading.2",
    "markup.heading.3",
    "markup.heading.4",
    "markup.heading.5",
    "markup.heading.6",
    "markup.list",
    "markup.list.unnumbered",
    "markup.list.numbered",
    "markup.list.checked",
    "markup.list.unchecked",
    "markup.bold",
    "markup.italic",
    "markup.strikethrough",
    "markup.link",
    "markup.link.url",
    "markup.link.label",
    "markup.link.text",
    "markup.quote",
    "markup.raw",
    "markup.raw.inline",
    "markup.raw.block",
    "diff",
    "diff.plus",
    "diff.minus",
    "diff.delta",
    "diff.delta.moved",
    "diff.delta.conflict",
];

/// Part of a line, with the scopes on it from outermost to innermost
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Piece {
    pub text: String,
    pub scopes: Vec<&'static str>,
}

/// Built on first use and kept, like Helix's own loader. It reads the same
/// `languages.toml` files as Helix, and a workspace's own one only if you've
/// trusted the workspace.
fn loader() -> Option<&'static Loader> {
    static LOADER: OnceLock<Option<Loader>> = OnceLock::new();
    LOADER
        .get_or_init(|| {
            let loader = helix_core::config::user_lang_loader(&WorkspaceTrust::default())
                .ok()
                .or_else(|| Loader::new(helix_core::config::default_lang_config()).ok())?;
            loader.set_scopes(SCOPES.iter().map(|scope| scope.to_string()).collect());
            Some(loader)
        })
        .as_ref()
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Version {
    Base,
    Doc,
}

/// The version a line comes from and its 0-based number there
fn source(line: &Line) -> Option<(Version, usize)> {
    match line.kind {
        Kind::Context | Kind::Added => Some((Version::Doc, line.new? - 1)),
        Kind::Removed => Some((Version::Base, line.old? - 1)),
        Kind::Meta => None,
    }
}

/// Returns the pieces of each line in `change`. Removed lines are highlighted
/// in `base`, and the others in `doc`. The `\ No newline` lines have no pieces,
/// and every line is empty if `language` has no grammar or highlight query.
pub fn highlight_change(base: &Rope, doc: &Rope, change: &Change, language: &str) -> Vec<Vec<Piece>> {
    let numbers = |version: Version| -> Vec<usize> {
        change
            .lines
            .iter()
            .filter_map(source)
            .filter(|(from, _)| *from == version)
            .map(|(_, number)| number)
            .collect()
    };
    // highlight_lines parses nothing if it gets no lines
    let mut base_pieces = highlight_lines(base, language, &numbers(Version::Base))
        .unwrap_or_default()
        .into_iter();
    let mut doc_pieces = highlight_lines(doc, language, &numbers(Version::Doc))
        .unwrap_or_default()
        .into_iter();

    change
        .lines
        .iter()
        .map(|line| {
            let pieces = match source(line) {
                Some((Version::Base, _)) => base_pieces.next(),
                Some((Version::Doc, _)) => doc_pieces.next(),
                None => None,
            };
            with_rest(pieces.unwrap_or_default(), &line.text)
        })
        .collect()
}

/// The line's text can end with a mark for a CRLF line ending, which becomes a
/// piece with no scopes. If the pieces don't match the text, there are none.
fn with_rest(mut pieces: Vec<Piece>, text: &str) -> Vec<Piece> {
    let joined: String = pieces.iter().map(|piece| piece.text.as_str()).collect();
    match text.strip_prefix(&joined) {
        Some("") => pieces,
        Some(rest) if !pieces.is_empty() => {
            pieces.push(Piece {
                text: rest.to_string(),
                scopes: Vec::new(),
            });
            pieces
        }
        _ => Vec::new(),
    }
}

/// Splits the 0-based `lines` of `text`, in ascending order, into pieces.
/// Leaves out line endings. Parses the whole text, so that a line in the
/// middle of a multi-line string or comment is highlighted correctly.
pub fn highlight_lines(text: &Rope, language: &str, lines: &[usize]) -> Option<Vec<Vec<Piece>>> {
    let (Some(&first), Some(&last)) = (lines.first(), lines.last()) else {
        return Some(Vec::new());
    };
    let loader = loader()?;
    let language = loader.language_for_name(language.to_string())?;
    let syntax = Syntax::new(text.slice(..), language, loader).ok()?;

    let start = text.line_to_byte(first) as u32;
    let end = text.line_to_byte(last + 1) as u32;
    let segments = segments(&syntax, text, loader, start, end);
    Some(
        lines
            .iter()
            .map(|&line| line_pieces(text, &segments, line))
            .collect(),
    )
}

/// The highlights from `start` to `end`, as `(start, end, highlights)`
fn segments(
    syntax: &Syntax,
    text: &Rope,
    loader: &Loader,
    start: u32,
    end: u32,
) -> Vec<(u32, u32, Vec<Highlight>)> {
    let mut highlighter = syntax.highlighter(text.slice(..), loader, start..end);
    let mut active = Vec::new();
    let mut segments = Vec::new();
    let mut pos = start;
    loop {
        // Events can come before start, for highlights that began earlier
        let next = highlighter.next_event_offset().min(end);
        if next > pos {
            segments.push((pos, next, active.clone()));
            pos = next;
        }
        if next >= end {
            return segments;
        }
        let (event, highlights) = highlighter.advance();
        if event == HighlightEvent::Refresh {
            active.clear();
        }
        active.extend(highlights);
    }
}

fn line_pieces(text: &Rope, segments: &[(u32, u32, Vec<Highlight>)], line: usize) -> Vec<Piece> {
    let line_start = text.line_to_byte(line);
    let content = text.line(line).to_string();
    let content = content.trim_end_matches(['\n', '\r']);
    let line_end = line_start + content.len();

    // Segments are in order and don't overlap
    let first = segments.partition_point(|(_, end, _)| *end as usize <= line_start);
    let mut pieces: Vec<Piece> = Vec::new();
    for (start, end, highlights) in &segments[first..] {
        if *start as usize >= line_end {
            break;
        }
        let start = (*start as usize).max(line_start);
        let end = (*end as usize).min(line_end);
        if start >= end {
            continue;
        }
        let piece_text = &content[start - line_start..end - line_start];
        let scopes: Vec<_> = highlights
            .iter()
            .filter_map(|highlight| SCOPES.get(highlight.idx()).copied())
            .collect();
        match pieces.last_mut() {
            Some(last) if last.scopes == scopes => last.text.push_str(piece_text),
            _ => pieces.push(Piece {
                text: piece_text.to_string(),
                scopes,
            }),
        }
    }
    pieces
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The grammars and queries come from Helix's runtime folders. Skips the
    /// test, returning None, if there's no Rust grammar there.
    fn rust_lines(text: &str, lines: &[usize]) -> Option<Vec<Vec<Piece>>> {
        let result = highlight_lines(&Rope::from(text), "rust", lines);
        if result.is_none() {
            eprintln!("skipped: no Rust grammar in Helix's runtime folders");
        }
        result
    }

    fn scope_of<'a>(pieces: &'a [Piece], text: &str) -> Option<&'a str> {
        pieces
            .iter()
            .find(|piece| piece.text == text)
            .and_then(|piece| piece.scopes.last().copied())
    }

    #[test]
    fn splits_a_line_into_scoped_pieces() {
        let Some(lines) = rust_lines("fn main() {}\n", &[0]) else {
            return;
        };
        let pieces = &lines[0];
        let joined: String = pieces.iter().map(|piece| piece.text.as_str()).collect();
        assert_eq!(joined, "fn main() {}");
        assert!(scope_of(pieces, "fn").unwrap().starts_with("keyword"));
        assert!(scope_of(pieces, "main").unwrap().starts_with("function"));
    }

    #[test]
    fn a_line_inside_a_multi_line_string_is_a_string() {
        let text = "let s = \"\none two\n\";\nlet x = 1;\n";
        let Some(lines) = rust_lines(text, &[1, 3]) else {
            return;
        };
        assert_eq!(lines.len(), 2);
        assert_eq!(scope_of(&lines[0], "one two"), Some("string"));
        assert!(scope_of(&lines[1], "let").unwrap().starts_with("keyword"));
    }

    #[test]
    fn every_line_of_a_large_file_is_quick() {
        let text: String = (0..20_000)
            .map(|n| format!("let x{n} = foo(\"{n}\", {n});\n"))
            .collect();
        let lines: Vec<_> = (0..20_000).collect();
        let started = std::time::Instant::now();
        let Some(pieces) = rust_lines(&text, &lines) else {
            return;
        };
        assert_eq!(pieces.len(), 20_000);
        let joined: String = pieces[19_999].iter().map(|piece| piece.text.as_str()).collect();
        assert_eq!(joined, "let x19999 = foo(\"19999\", 19999);");
        assert!(
            started.elapsed() < std::time::Duration::from_secs(5),
            "took {:?}",
            started.elapsed()
        );
    }

    #[test]
    fn unknown_language_has_no_pieces() {
        assert_eq!(highlight_lines(&Rope::from("x\n"), "no-such-language", &[0]), None);
        assert_eq!(highlight_lines(&Rope::from("x\n"), "", &[0]), None);
    }

    #[test]
    fn removed_lines_come_from_the_base() {
        // The removed line opens a string that only the base has
        let base = Rope::from("fn a() {}\nlet s = \"\nfn c() {}\n\";\n");
        let doc = Rope::from("fn a() {}\nfn x() {}\nfn c() {}\n\";\n");
        let hunks = crate::change::hunks(&base, &doc).unwrap();
        let change = crate::change::change_at(&base, &doc, &hunks, 1).unwrap();
        if rust_lines("fn a() {}\n", &[0]).is_none() {
            return;
        }
        let pieces = highlight_change(&base, &doc, &change, "rust");
        let lines: Vec<_> = change
            .lines
            .iter()
            .zip(&pieces)
            .map(|(line, pieces)| {
                let joined: String = pieces.iter().map(|piece| piece.text.as_str()).collect();
                (line.kind, joined)
            })
            .collect();
        assert_eq!(
            lines,
            [
                (Kind::Context, "fn a() {}".to_string()),
                (Kind::Removed, "let s = \"".to_string()),
                (Kind::Added, "fn x() {}".to_string()),
                (Kind::Context, "fn c() {}".to_string()),
                (Kind::Context, "\";".to_string()),
            ]
        );
        assert!(scope_of(&pieces[1], "let").unwrap().starts_with("keyword"));
        assert!(scope_of(&pieces[2], "x").unwrap().starts_with("function"));
        // In the new version, the line after the change isn't in a string
        assert!(scope_of(&pieces[3], "c").unwrap().starts_with("function"));
    }

    #[test]
    fn crlf_mark_is_kept_as_a_plain_piece() {
        // The first lines differ in their endings, so CRLF endings are marked.
        // The second line is the same in both.
        let base = Rope::from("fn a() {}\nfn b() {}\r\nfn c() {}\n");
        let doc = Rope::from("fn a() {}\r\nfn b() {}\r\nfn x() {}\n");
        let hunks = crate::change::hunks(&base, &doc).unwrap();
        let change = crate::change::change_at(&base, &doc, &hunks, 1).unwrap();
        if rust_lines("fn a() {}\n", &[0]).is_none() {
            return;
        }
        let pieces = highlight_change(&base, &doc, &change, "rust");
        let context = change
            .lines
            .iter()
            .position(|line| line.kind == Kind::Context)
            .unwrap();
        let last = pieces[context].last().unwrap();
        assert_eq!((last.text.as_str(), last.scopes.is_empty()), ("␍", true));
    }
}
