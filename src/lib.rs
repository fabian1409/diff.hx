//! The Rust half of diff.hx. It finds the change at the cursor with the same
//! code as Helix's diff gutter, and `diff.scm` shows it.

pub mod change;
pub mod highlight;
mod revision;

use abi_stable::std_types::{RString, RVec};
use change::{Change, Kind, Line};
use highlight::Piece;
use helix_core::Rope;
use helix_vcs::{DiffProviderRegistry, Hunk};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::Path;
use steel::steel_vm::ffi::{FFIModule, FFIValue, RegisterFFIFn};

steel::declare_module!(build_module);

// Helix doesn't say why it couldn't get the text
const NO_HEAD: &str = "Couldn't get this file from HEAD. It may be new, outside a git \
    repository or in a submodule, or one of your git filters may have failed";

pub fn build_module() -> FFIModule {
    let mut module = FFIModule::new("diff-hx");
    module.register_fn("diff-change", diff_change);
    module.register_fn("diff-file", diff_file);
    module
}

/// Compares `HEAD` with `text` and returns the change at the 0-based `line`.
pub fn find_change(path: &Path, text: &str, line: usize) -> Result<Option<Change>, String> {
    let doc = Rope::from(text);
    let base = base_text(path, None)?;
    let hunks = change::hunks(&base, &doc)?;
    Ok(change::change_at(&base, &doc, &hunks, line))
}

/// Compares the file at `rev`, or `HEAD` if it's `None`, with `text` and
/// returns the whole file with every change in place.
pub fn find_file_diff(
    path: &Path,
    text: &str,
    rev: Option<&str>,
) -> Result<Option<Change>, String> {
    let doc = Rope::from(text);
    let base = base_text(path, rev)?;
    let hunks = change::hunks(&base, &doc)?;
    Ok(change::whole_file(&base, &doc, &hunks))
}

/// The file at `rev`, or `HEAD` if it's `None`
fn base_text(path: &Path, rev: Option<&str>) -> Result<Rope, String> {
    let (bytes, name) = match rev {
        // Exactly as Helix's gutter gets it
        None => (head_bytes(path)?, "HEAD"),
        Some(rev) => (revision::text_at(path, rev)?, rev),
    };
    let text =
        std::str::from_utf8(&bytes).map_err(|_| format!("The {name} version isn't UTF-8 text"))?;

    // Helix doesn't include the byte order mark in the buffer's text
    Ok(Rope::from(text.strip_prefix('\u{FEFF}').unwrap_or(text)))
}

fn head_bytes(path: &Path) -> Result<Vec<u8>, String> {
    // Not trusting the repository stops filters in its own config from running.
    // Filters in the user's git config can still run, as for Helix's gutter.
    let trust_full = false;
    DiffProviderRegistry::default()
        .get_diff_base(path, trust_full)
        .ok_or_else(|| NO_HEAD.to_string())
}

/// Returns `("change" header lines)`, `("none")` or `("error" message)` for
/// the change at the 0-based `line`. Each line is `(kind text pieces old new)`.
/// `pieces` is empty, or the line's text split into `(text scopes)`, with the
/// theme scopes from outermost to innermost. `old` and `new` are the line's
/// 1-based numbers, or `#f`. Lines are highlighted as Helix's `language`.
fn diff_change(path: String, text: String, line: usize, language: String) -> FFIValue {
    diff_value(
        &path,
        &text,
        &language,
        None,
        "change",
        |base, doc, hunks| change::change_at(base, doc, hunks, line),
    )
}

/// Like `diff-change`, but returns `("file" header lines)` with every line of
/// the file. It compares the file at `rev`, a branch, tag or commit, or `HEAD`
/// if `rev` is empty.
fn diff_file(path: String, text: String, language: String, rev: String) -> FFIValue {
    let rev = Some(rev.as_str()).filter(|rev| !rev.is_empty());
    diff_value(&path, &text, &language, rev, "file", change::whole_file)
}

fn diff_value(
    path: &str,
    text: &str,
    language: &str,
    rev: Option<&str>,
    status: &str,
    pick: impl FnOnce(&Rope, &Rope, &[Hunk]) -> Option<Change>,
) -> FFIValue {
    // A panic must not reach Helix
    let result = catch_unwind(AssertUnwindSafe(|| -> Result<_, String> {
        let doc = Rope::from(text);
        let base = base_text(Path::new(path), rev)?;
        let hunks = change::hunks(&base, &doc)?;
        Ok(pick(&base, &doc, &hunks).map(|change| {
            let pieces = highlight::highlight_change(&base, &doc, &change, language);
            (change, pieces)
        }))
    }));
    match result {
        Ok(Ok(Some((change, pieces)))) => list([
            string(status),
            string(&change.header),
            list(change.lines.iter().zip(&pieces).map(line_value)),
        ]),
        Ok(Ok(None)) => list([string("none")]),
        Ok(Err(message)) => list([string("error"), string(&message)]),
        Err(_) => list([string("error"), string("The diff code crashed")]),
    }
}

fn line_value((line, pieces): (&Line, &Vec<Piece>)) -> FFIValue {
    let kind = match line.kind {
        Kind::Context => "context",
        Kind::Added => "add",
        Kind::Removed => "del",
        Kind::Meta => "meta",
    };
    list([
        string(kind),
        string(&line.text),
        list(pieces.iter().map(piece_value)),
        number(line.old),
        number(line.new),
    ])
}

/// A line number, or `#f`
fn number(n: Option<usize>) -> FFIValue {
    n.and_then(|n| isize::try_from(n).ok())
        .map_or(FFIValue::BoolV(false), FFIValue::IntV)
}

fn piece_value(piece: &Piece) -> FFIValue {
    list([
        string(&piece.text),
        list(piece.scopes.iter().map(|scope| string(scope))),
    ])
}

fn list(values: impl IntoIterator<Item = FFIValue>) -> FFIValue {
    FFIValue::Vector(values.into_iter().collect::<RVec<_>>())
}

fn string(text: &str) -> FFIValue {
    FFIValue::StringV(RString::from(text))
}
