//! Runs Helix's own differ and turns its hunks into a unified diff.

use helix_core::Rope;
use helix_vcs::{DiffHandle, Hunk};
use std::ops::Range;

const CONTEXT: usize = 3;
const MAX_YIELDS: usize = 100;
const NO_NEWLINE: &str = "\\ No newline at end of file";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Context,
    Added,
    Removed,
    /// `\ No newline at end of file`
    Meta,
}

/// Line numbers are 1-based.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Line {
    pub kind: Kind,
    pub old: Option<usize>,
    pub new: Option<usize>,
    pub text: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Change {
    pub header: String,
    pub lines: Vec<Line>,
}

/// Compares the texts with Helix's differ, the one behind its diff gutter.
pub fn hunks(base: &Rope, doc: &Rope) -> Result<Vec<Hunk>, String> {
    let (thread_base, thread_doc) = (base.clone(), doc.clone());
    // A tokio runtime can't start inside another one, so use a new thread
    let hunks = std::thread::spawn(move || run_differ(thread_base, thread_doc))
        .join()
        .map_err(|_| "Helix's diff code crashed".to_string())??;

    // Helix gives up without an error on very large files
    if hunks.is_empty() && base != doc {
        return Err("This file is too large for Helix to diff".to_string());
    }
    Ok(hunks)
}

fn run_differ(base: Rope, doc: Rope) -> Result<Vec<Hunk>, String> {
    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_time()
        .build()
        .map_err(|err| format!("Couldn't start the diff: {err}"))?;

    runtime.block_on(async {
        let handle = DiffHandle::new(base.clone(), doc.clone());
        // The worker does its first diff before it waits for anything, then
        // stores both texts and the hunks together. One yield is normally enough.
        for _ in 0..MAX_YIELDS {
            {
                let diff = handle.load();
                if diff.diff_base() == &base && diff.doc() == &doc {
                    return Ok((0..diff.len()).map(|n| diff.nth_hunk(n)).collect());
                }
            }
            tokio::task::yield_now().await;
        }
        Err("Helix's diff didn't finish".to_string())
    })
}

/// One version of the file
struct Side<'a> {
    text: &'a Rope,
    /// Leaves out the empty line that Helix counts after a final newline
    line_count: usize,
    mark_crlf: bool,
}

impl<'a> Side<'a> {
    fn new(text: &'a Rope, mark_crlf: bool) -> Self {
        let lines = text.len_lines();
        let last_is_empty = text.line(lines - 1).len_chars() == 0;
        Side {
            text,
            line_count: if last_is_empty { lines - 1 } else { lines },
            mark_crlf,
        }
    }

    /// Limits a range to lines that are really in the file
    fn limit(&self, range: &Range<u32>) -> Range<usize> {
        (range.start as usize).min(self.line_count)..(range.end as usize).min(self.line_count)
    }

    /// Returns the line without its line ending, and whether it's the last
    /// line of a file with no final newline
    fn line(&self, index: usize) -> (String, bool) {
        let mut text = self.text.line(index).to_string();
        let has_newline = text.ends_with('\n');
        if has_newline {
            text.pop();
            if text.ends_with('\r') {
                text.pop();
                if self.mark_crlf {
                    text.push('␍');
                }
            }
        }
        (text, !has_newline && index + 1 == self.line_count)
    }
}

fn starts_with_crlf_line(text: &Rope) -> bool {
    text.line(0).to_string().ends_with("\r\n")
}

/// `start,count` as in a `@@` header. A count of 1 is left out, and an empty
/// range names the line before it.
fn header_range(range: &Range<usize>) -> String {
    match range.len() {
        0 => format!("{},0", range.start),
        1 => format!("{}", range.start + 1),
        count => format!("{},{count}", range.start + 1),
    }
}

/// Returns one of Helix's hunks as a unified hunk, like a change in its diff
/// gutter. It's the hunk on the 0-based `line`, or else the first one whose
/// context contains `line`.
pub fn change_at(base: &Rope, doc: &Rope, hunks: &[Hunk], line: usize) -> Option<Change> {
    let (old, new, edits) = sides(base, doc, hunks);
    let last_line = new.line_count.saturating_sub(1);
    let line = line.min(last_line);

    // As in the gutter, a removal is on the line after the removed lines
    let on_change = edits.iter().position(|(_, after)| {
        if after.is_empty() {
            line == after.start.min(last_line)
        } else {
            after.contains(&line)
        }
    });
    let index = on_change.or_else(|| {
        (0..edits.len()).find(|&index| with_context(&edits, index, &old, &new).1.contains(&line))
    })?;
    let (old_range, new_range) = with_context(&edits, index, &old, &new);
    Some(unified(
        std::slice::from_ref(&edits[index]),
        old_range,
        new_range,
        &old,
        &new,
    ))
}

/// Returns the whole file as one unified hunk, with every change in place, or
/// `None` if nothing changed
pub fn whole_file(base: &Rope, doc: &Rope, hunks: &[Hunk]) -> Option<Change> {
    let (old, new, edits) = sides(base, doc, hunks);
    if edits.is_empty() {
        return None;
    }
    Some(unified(
        &edits,
        0..old.line_count,
        0..new.line_count,
        &old,
        &new,
    ))
}

type Edit = (Range<usize>, Range<usize>);

/// Both versions of the file, and Helix's hunks limited to their lines
fn sides<'a>(base: &'a Rope, doc: &'a Rope, hunks: &[Hunk]) -> (Side<'a>, Side<'a>, Vec<Edit>) {
    // Otherwise, lines that differ only in their endings would look the same
    let mark_crlf = starts_with_crlf_line(base) != starts_with_crlf_line(doc);
    let old = Side::new(base, mark_crlf);
    let new = Side::new(doc, mark_crlf);
    let edits = hunks
        .iter()
        .map(|hunk| (old.limit(&hunk.before), new.limit(&hunk.after)))
        .collect();
    (old, new, edits)
}

/// Adds up to `CONTEXT` unchanged lines on each side of an edit. The context
/// stops where the edit before or after it starts, so it never shows another
/// change.
fn with_context(edits: &[Edit], index: usize, old: &Side, new: &Side) -> Edit {
    let (old_edit, new_edit) = &edits[index];
    let previous_end = index.checked_sub(1).map_or(0, |previous| edits[previous].1.end);
    let next_start = edits
        .get(index + 1)
        .map_or(new.line_count, |(_, next)| next.start);
    let before = CONTEXT
        .min(old_edit.start)
        .min(new_edit.start.saturating_sub(previous_end));
    let after = CONTEXT
        .min(old.line_count - old_edit.end)
        .min(next_start.saturating_sub(new_edit.end));
    (
        old_edit.start - before..old_edit.end + after,
        new_edit.start - before..new_edit.end + after,
    )
}

fn unified(
    group: &[Edit],
    old_range: Range<usize>,
    new_range: Range<usize>,
    old: &Side,
    new: &Side,
) -> Change {
    let mut lines = Vec::new();
    let mut push = |kind, old_index: Option<usize>, new_index: Option<usize>| {
        let (text, no_newline) = match (old_index, new_index) {
            (_, Some(index)) => new.line(index),
            (Some(index), None) => old.line(index),
            (None, None) => return,
        };
        lines.push(Line {
            kind,
            old: old_index.map(|index| index + 1),
            new: new_index.map(|index| index + 1),
            text,
        });
        if no_newline {
            lines.push(Line {
                kind: Kind::Meta,
                old: None,
                new: None,
                text: NO_NEWLINE.to_string(),
            });
        }
    };

    let (mut old_pos, mut new_pos) = (old_range.start, new_range.start);
    for (removed, added) in group {
        for (o, n) in (old_pos..removed.start).zip(new_pos..added.start) {
            push(Kind::Context, Some(o), Some(n));
        }
        removed
            .clone()
            .for_each(|o| push(Kind::Removed, Some(o), None));
        added.clone().for_each(|n| push(Kind::Added, None, Some(n)));
        (old_pos, new_pos) = (removed.end, added.end);
    }
    for (o, n) in (old_pos..old_range.end).zip(new_pos..new_range.end) {
        push(Kind::Context, Some(o), Some(n));
    }

    Change {
        header: format!(
            "@@ -{} +{} @@",
            header_range(&old_range),
            header_range(&new_range)
        ),
        lines,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(base: &str, doc: &str, line: usize) -> Option<Change> {
        let (base, doc) = (Rope::from(base), Rope::from(doc));
        change_at(&base, &doc, &hunks(&base, &doc).unwrap(), line)
    }

    /// The header, then each line as "old new sign text"
    fn show(change: Option<Change>) -> Vec<String> {
        let change = change.expect("no change at this line");
        let number = |n: Option<usize>| n.map_or("-".to_string(), |n| n.to_string());
        let mut out = vec![change.header];
        out.extend(change.lines.iter().map(|line| {
            let sign = match line.kind {
                Kind::Context => "=",
                Kind::Added => "+",
                Kind::Removed => "-",
                Kind::Meta => "\\",
            };
            format!(
                "{} {} {sign} {}",
                number(line.old),
                number(line.new),
                line.text
            )
        }));
        out
    }

    fn numbers(range: std::ops::RangeInclusive<usize>) -> String {
        range.map(|n| format!("{n}\n")).collect()
    }

    const NO_NEWLINE: &str = "- - \\ \\ No newline at end of file";

    #[test]
    fn replaced_line_has_three_lines_of_context() {
        let doc = numbers(1..=10).replace("5\n", "five\n");
        assert_eq!(
            show(at(&numbers(1..=10), &doc, 4)),
            [
                "@@ -2,7 +2,7 @@",
                "2 2 = 2",
                "3 3 = 3",
                "4 4 = 4",
                "5 - - 5",
                "- 5 + five",
                "6 6 = 6",
                "7 7 = 7",
                "8 8 = 8",
            ]
        );
    }

    #[test]
    fn deleted_first_line() {
        assert_eq!(
            show(at(&numbers(1..=5), &numbers(2..=5), 0)),
            [
                "@@ -1,4 +1,3 @@",
                "1 - - 1",
                "2 1 = 2",
                "3 2 = 3",
                "4 3 = 4"
            ]
        );
    }

    #[test]
    fn deleted_last_line_from_the_last_line_or_after_the_final_newline() {
        let expected = [
            "@@ -2,4 +2,3 @@",
            "2 2 = 2",
            "3 3 = 3",
            "4 4 = 4",
            "5 - - 5",
        ];
        for line in [3, 4] {
            assert_eq!(show(at(&numbers(1..=5), &numbers(1..=4), line)), expected);
        }
    }

    #[test]
    fn emptied_and_new_files() {
        assert_eq!(
            show(at("a\nb\n", "", 0)),
            ["@@ -1,2 +0,0 @@", "1 - - a", "2 - - b"]
        );
        assert_eq!(show(at("", "a\n", 0)), ["@@ -0,0 +1 @@", "- 1 + a"]);
    }

    #[test]
    fn no_final_newline() {
        assert_eq!(
            show(at("a\nb\n", "a\nb", 1)),
            [
                "@@ -1,2 +1,2 @@",
                "1 1 = a",
                "2 - - b",
                "- 2 + b",
                NO_NEWLINE
            ]
        );
        assert_eq!(
            show(at("a\nb", "a\nb\n", 1)),
            [
                "@@ -1,2 +1,2 @@",
                "1 1 = a",
                "2 - - b",
                NO_NEWLINE,
                "- 2 + b"
            ]
        );
        // Both versions end without one, after an unchanged line
        assert_eq!(
            show(at("a\nb", "x\nb", 0)),
            [
                "@@ -1,2 +1,2 @@",
                "1 - - a",
                "- 1 + x",
                "2 2 = b",
                NO_NEWLINE
            ]
        );
    }

    #[test]
    fn line_endings_are_marked_only_when_they_differ() {
        assert_eq!(
            show(at("a\n", "a\r\n", 0)),
            ["@@ -1 +1 @@", "1 - - a", "- 1 + a␍"]
        );
        assert_eq!(
            show(at("a\r\n", "b\r\n", 0)),
            ["@@ -1 +1 @@", "1 - - a", "- 1 + b"]
        );
    }

    #[test]
    fn nearby_changes_are_shown_on_their_own() {
        let base = numbers(1..=20);
        let edit = |second: &str| base.replace("\n5\n", "\nA\n").replace(second, "\nB\n");
        // Lines 6-11 are unchanged
        let apart = edit("\n12\n");
        assert_eq!(show(at(&base, &apart, 4))[0], "@@ -2,7 +2,7 @@");
        assert_eq!(show(at(&base, &apart, 11))[0], "@@ -9,7 +9,7 @@");
    }

    #[test]
    fn context_stops_at_the_next_change() {
        let base = numbers(1..=20);
        // Only lines 6 and 7 are between the changes
        let doc = base.replace("\n5\n", "\nA\n").replace("\n8\n", "\nB\n");
        let first = [
            "@@ -2,6 +2,6 @@",
            "2 2 = 2",
            "3 3 = 3",
            "4 4 = 4",
            "5 - - 5",
            "- 5 + A",
            "6 6 = 6",
            "7 7 = 7",
        ];
        assert_eq!(show(at(&base, &doc, 4)), first);
        assert_eq!(
            show(at(&base, &doc, 7)),
            [
                "@@ -6,6 +6,6 @@",
                "6 6 = 6",
                "7 7 = 7",
                "8 - - 8",
                "- 8 + B",
                "9 9 = 9",
                "10 10 = 10",
                "11 11 = 11",
            ]
        );
        // Between them, the first change wins
        assert_eq!(show(at(&base, &doc, 6)), first);
    }

    #[test]
    fn removal_is_on_the_line_after_it() {
        let base = numbers(1..=20);
        let doc = base.replace("\n5\n", "\n").replace("\n7\n", "\nB\n");
        // Line 5 was removed, so line 6 is now the 5th line. It's the only
        // context between the removal and the change to line 7.
        assert_eq!(
            show(at(&base, &doc, 4)),
            [
                "@@ -2,5 +2,4 @@",
                "2 2 = 2",
                "3 3 = 3",
                "4 4 = 4",
                "5 - - 5",
                "6 5 = 6",
            ]
        );
        assert_eq!(show(at(&base, &doc, 5))[0], "@@ -6,5 +5,5 @@");
    }

    #[test]
    fn line_numbers_stay_correct_after_earlier_changes() {
        let doc = format!("0\n{}", numbers(1..=20).replace("\n15\n", "\nX\n"));
        let lines = show(at(&numbers(1..=20), &doc, 15));
        assert_eq!(lines[0], "@@ -12,7 +13,7 @@");
        assert_eq!(lines[1], "12 13 = 12");
        assert_eq!(lines[4..6], ["15 - - 15", "- 16 + X"]);
    }

    #[test]
    fn the_cursor_can_be_on_context_but_not_outside() {
        let base = numbers(1..=20);
        let doc = base.replace("\n10\n", "\nX\n");
        let found = |line| at(&base, &doc, line).is_some();
        assert_eq!([5, 6, 12, 13].map(found), [false, true, true, false]);
        assert_eq!(at(&base, &base, 3), None);
    }

    fn whole(base: &str, doc: &str) -> Option<Change> {
        let (base, doc) = (Rope::from(base), Rope::from(doc));
        whole_file(&base, &doc, &hunks(&base, &doc).unwrap())
    }

    #[test]
    fn whole_file_has_every_line_and_every_change() {
        let doc = numbers(1..=10)
            .replace("2\n", "two\n")
            .replace("\n9\n", "\n");
        assert_eq!(
            show(whole(&numbers(1..=10), &doc)),
            [
                "@@ -1,10 +1,9 @@",
                "1 1 = 1",
                "2 - - 2",
                "- 2 + two",
                "3 3 = 3",
                "4 4 = 4",
                "5 5 = 5",
                "6 6 = 6",
                "7 7 = 7",
                "8 8 = 8",
                "9 - - 9",
                "10 9 = 10",
            ]
        );
    }

    #[test]
    fn whole_file_deleted_first_line() {
        assert_eq!(
            show(whole(&numbers(1..=5), &numbers(2..=5))),
            [
                "@@ -1,5 +1,4 @@",
                "1 - - 1",
                "2 1 = 2",
                "3 2 = 3",
                "4 3 = 4",
                "5 4 = 5"
            ]
        );
    }

    #[test]
    fn whole_file_deleted_last_line() {
        assert_eq!(
            show(whole(&numbers(1..=5), &numbers(1..=4))),
            [
                "@@ -1,5 +1,4 @@",
                "1 1 = 1",
                "2 2 = 2",
                "3 3 = 3",
                "4 4 = 4",
                "5 - - 5"
            ]
        );
    }

    #[test]
    fn whole_file_of_emptied_and_new_files() {
        assert_eq!(
            show(whole("a\nb\n", "")),
            ["@@ -1,2 +0,0 @@", "1 - - a", "2 - - b"]
        );
        assert_eq!(show(whole("", "a\n")), ["@@ -0,0 +1 @@", "- 1 + a"]);
    }

    #[test]
    fn whole_file_no_final_newline() {
        assert_eq!(
            show(whole("a\nb\n", "a\nb")),
            [
                "@@ -1,2 +1,2 @@",
                "1 1 = a",
                "2 - - b",
                "- 2 + b",
                NO_NEWLINE
            ]
        );
    }

    #[test]
    fn whole_file_marks_crlf_like_change_at() {
        assert_eq!(
            show(whole("a\n", "a\r\n")),
            ["@@ -1 +1 @@", "1 - - a", "- 1 + a␍"]
        );
    }

    #[test]
    fn whole_file_of_unchanged_file_is_none() {
        assert_eq!(whole("a\nb\n", "a\nb\n"), None);
    }

    #[test]
    fn too_large_is_an_error() {
        let base = Rope::from("\n".repeat(4_300_000));
        let mut doc = base.clone();
        doc.insert(0, "x");
        assert!(hunks(&base, &doc).unwrap_err().contains("too large"));
    }

    #[test]
    fn works_inside_another_tokio_runtime() {
        let outer = tokio::runtime::Builder::new_current_thread()
            .build()
            .unwrap();
        let found = outer.block_on(async { hunks(&Rope::from("a\n"), &Rope::from("b\n")) });
        assert_eq!(found.unwrap().len(), 1);
    }
}
