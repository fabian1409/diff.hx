//! The Rust half of diff.hx. It finds the change at the cursor with the same
//! code as Helix's diff gutter, and `diff.scm` shows it.

pub mod change;

use abi_stable::std_types::{RString, RVec};
use change::{Change, Kind, Line};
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
    // Not trusting the repository stops filters in its own config from running.
    // Filters in the user's git config can still run, as for Helix's gutter.
    let trust_full = false;
    let head = DiffProviderRegistry::default()
        .get_diff_base(path, trust_full)
        .ok_or(NO_HEAD)?;
    let head = std::str::from_utf8(&head).map_err(|_| "The HEAD version isn't UTF-8 text")?;

    // Helix doesn't include the byte order mark in the buffer's text
    let base = Rope::from(head.strip_prefix('\u{FEFF}').unwrap_or(head));
    let doc = Rope::from(text);
    let hunks = change::hunks(&base, &doc)?;
    Ok(change::change_at(&base, &doc, &hunks, line))
}

/// Returns `("change" header lines)`, `("none")` or `("error" message)`. Each
/// line is `(kind text)`.
fn diff_change(path: String, text: String, line: usize) -> FFIValue {
    // A panic must not reach Helix
    let result = catch_unwind(AssertUnwindSafe(|| {
        find_change(Path::new(&path), &text, line)
    }));
    match result {
        Ok(Ok(Some(change))) => list([
            string("change"),
            string(&change.header),
            list(change.lines.iter().map(line_value)),
        ]),
        Ok(Ok(None)) => list([string("none")]),
        Ok(Err(message)) => list([string("error"), string(&message)]),
        Err(_) => list([string("error"), string("The diff code crashed")]),
    }
}

fn line_value(line: &Line) -> FFIValue {
    let kind = match line.kind {
        Kind::Context => "context",
        Kind::Added => "add",
        Kind::Removed => "del",
        Kind::Meta => "meta",
    };
    list([string(kind), string(&line.text)])
}

fn list(values: impl IntoIterator<Item = FFIValue>) -> FFIValue {
    FFIValue::Vector(values.into_iter().collect::<RVec<_>>())
}

fn string(text: &str) -> FFIValue {
    FFIValue::StringV(RString::from(text))
}
