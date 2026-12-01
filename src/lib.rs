//! The Rust half of diff.hx. It finds the change at the cursor with the same
//! code as Helix's diff gutter, and `diff.scm` shows it.

pub mod change;
pub mod highlight;

use abi_stable::std_types::{RString, RVec};
use change::{Change, Kind, Line};
use highlight::Piece;
use helix_core::Rope;
use helix_vcs::DiffProviderRegistry;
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
    module
}

/// Compares `HEAD` with `text` and returns the change at the 0-based `line`.
pub fn find_change(path: &Path, text: &str, line: usize) -> Result<Option<Change>, String> {
    let doc = Rope::from(text);
    let base = head_text(path)?;
    let hunks = change::hunks(&base, &doc)?;
    Ok(change::change_at(&base, &doc, &hunks, line))
}

/// The `HEAD` version of the file
fn head_text(path: &Path) -> Result<Rope, String> {
    // Not trusting the repository stops filters in its own config from running.
    // Filters in the user's git config can still run, as for Helix's gutter.
    let trust_full = false;
    let head = DiffProviderRegistry::default()
        .get_diff_base(path, trust_full)
        .ok_or(NO_HEAD)?;
    let head = std::str::from_utf8(&head).map_err(|_| "The HEAD version isn't UTF-8 text")?;

    // Helix doesn't include the byte order mark in the buffer's text
    Ok(Rope::from(head.strip_prefix('\u{FEFF}').unwrap_or(head)))
}

/// Returns `("change" header lines)`, `("none")` or `("error" message)`. Each
/// line is `(kind text pieces)`. `pieces` is empty, or the line's text split
/// into `(text scopes)`, with the theme scopes from outermost to innermost.
/// Lines are highlighted as Helix's `language`.
fn diff_change(path: String, text: String, line: usize, language: String) -> FFIValue {
    // A panic must not reach Helix
    let result = catch_unwind(AssertUnwindSafe(|| -> Result<_, String> {
        let doc = Rope::from(text.as_str());
        let base = head_text(Path::new(&path))?;
        let hunks = change::hunks(&base, &doc)?;
        Ok(change::change_at(&base, &doc, &hunks, line).map(|change| {
            let pieces = highlight::highlight_change(&base, &doc, &change, &language);
            (change, pieces)
        }))
    }));
    match result {
        Ok(Ok(Some((change, pieces)))) => list([
            string("change"),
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
    ])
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
