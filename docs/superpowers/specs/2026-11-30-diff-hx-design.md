# diff.hx: short design

Status: approved 2026-11-30

## Intent

Helix's gutter shows that lines changed, but not what they changed from. This
plugin adds a command that shows the hunk at the cursor in a popup: a
GitHub-like unified diff with red and green line backgrounds.

This is a first version, using only the `git` command, to see how it feels.
The user hasn't described their wider workflow. A read-only quick look is the
proposed scope.

## Goals

- `:show-diff-change` opens the hunk at the cursor, and can be bound to a key.
- Like the gutter, compare `HEAD` with the live buffer, including staged and
  unsaved edits.
- Follow the `file-tree.hx` layout: `cog.scm`, one main `diff.scm`, and
  `README.md` (plus `LICENSE` and `.gitattributes` if needed).

## Non-goals for this version

Helix changes, a Rust library, resetting or staging hunks, jumping between
hunks, syntax highlighting, word-level highlights, side-by-side view.

## Anti-goals

- Never change the buffer, its undo history, the index or the repository.
- Never show a diff of the saved file as if it were the live buffer.

## Approaches

| Approach | Trade-off |
|---|---|
| **`git` command (picked by the user)** | No Helix patch or Rust build, so it is the quickest to try. Needs a temp file and diff parsing. Hunks may differ from the gutter. |
| Rust library using `helix-vcs` and `imara-diff` | Matches more closely without a Helix patch, but has a heavy build and Steel/Helix version upkeep. |
| Binding in Helix | Uses the gutter's own hunks, but needs a patched build. |

The user picked `git` only for now. Keep getting the diff separate from
drawing the popup, so the source can be replaced later.

## Getting the diff (builder's calls)

1. Get the focused document's path, live text (`editor->text`, then
   `rope->string`) and cursor line. Convert the 0-based line to 1-based.
2. Read the `HEAD` text, running from the file's directory:
   `git -C <dir> show --no-textconv --no-ext-diff HEAD:./<name> --`
   The final `--` stops git from reading names like `[id].txt` as patterns.
   Start both git commands through `env`. Set `GIT_NO_LAZY_FETCH=1`, because
   fetching in a partial clone can run a program from its config. Unset
   `GIT_DIR` and other variables that could select a different repository.
3. Write it to a uniquely named temp file in `$XDG_RUNTIME_DIR`, or in
   `~/.cache` if that is unset. Delete it afterwards, including on errors.
4. Convert CRLF to LF in both texts. Git's `--ignore-cr-at-eol` isn't used,
   because it also hides a missing final newline. Then send the live text
   through stdin, running from the temp directory:
   `git -C <tmpdir> diff --no-index --no-color --no-ext-diff --no-textconv
   --diff-algorithm=histogram --indent-heuristic -U3
   -- <base> -`
   Exit 0 means no changes, 1 means changes, and anything else is an error.
5. Parse the `@@` headers, including omitted counts (`-5 +5`) and zero counts.
   Pick the hunk whose new-side range contains the cursor. Context lines
   count. For a zero-length range, use the closest valid line. Treat a cursor
   on the empty line after the final newline as being on the last line.

Pass arguments as lists and never build a shell command string. Commands run
synchronously when the user opens the popup, never while drawing it.

Checked on 2026-11-30 in a throwaway repository with git 2.56.1: step 4
reported staged, saved and unsaved edits together, returned 0 for identical
text, and ignored a CRLF-only difference. That check used
`--ignore-cr-at-eol`, which step 4 has since replaced. The installed `steel` completed a
stdin/stdout round trip with `cat`. The full flow has not been run in Helix.

## Popup

```text
╭ src/main.rs ─────────────────────────────╮
│ @@ -12,7 +12,8 @@                        │
│  14  14    let config = load();          │
│  15      - let port = 80;                │  red background
│      15  + let port = config.port;       │  green background
│      16  + log_port(port);               │  green background
│  16  17    serve(port);                  │
╰──────────────────────────── q/Esc close ─╯
```

User's requirements: a popup, a GitHub-like unified view, and red/green
backgrounds.

Builder's calls:

- Centre it and size it to the content, up to 90% of the screen. Recalculate
  the size and limit scrolling when the terminal is resized.
- Show old and new line numbers, the `+`/`-` sign, and the code. Colour the
  full row inside the border.
- Use the text colours from the user's gitu config, as the user asked on
  2026-11-30: file name `#61AFEF`, header `#E5C07B`, added lines `#98C379` and
  removed lines `#E06C75`, with bold signs. They are built in, so the plugin
  doesn't read gitu's config. As in gitu, rows have no background of their
  own. This replaces the red and green backgrounds requested earlier,
  including those in the intent, requirements and sketch in this document.
  Line numbers, context lines and the popup itself use theme colours.
  `diff-configure` can override the added and removed text colours.
- The popup takes all key presses, pastes and mouse events while open, so
  none of them reach the editor. `j`/`k` or the arrow keys scroll
  vertically, `Ctrl-d`/`Ctrl-u` scroll half a page, `h`/`l` or the left/right
  keys scroll long lines, and `q` or `Esc` closes it.
- Show tabs as spaces. Keep `\ No newline at end of file` as an unnumbered row.
- The popup is a snapshot. Run the command again to refresh it.

## Messages

Show a status message instead of a popup when the buffer has no file, there
is no change at the cursor, the file is outside a git repository or not in
`HEAD`, the diff is binary or unreadable, or `git` is missing or fails. Include
git's error when useful. A failure must never look like "no changes".

## Known differences from the gutter

- Git joins nearby changes that share context, so one popup may cover several
  gutter hunks. It also opens from a hunk's context lines.
- Git and Helix use different diff implementations, so boundaries can differ
  even with similar settings.
- Differences that are only CRLF vs. LF are ignored.
- `git show` returns the stored text without checkout filters. This avoids
  running filter programs set in a repo's config, but files that use Git LFS
  or other filters may show misleading diffs.
- Only UTF-8 text is supported.

## Verification

- Run the diff code against throwaway repositories. Cover staged, saved and
  unsaved edits; additions; deletions at the start and end of a file; an
  emptied file; multiple hunks; no final newline; CRLF; paths with spaces; and
  each error case. Confirm that temp files are removed.
- In the plugin-enabled Helix, check opening, colours in dark and light
  themes, scrolling, long and wide-character lines, resizing and closing.
  Confirm that the buffer, undo history and index are unchanged.

## Left to the builder

Function names, exact default colours, tab width, spacing and how to organise
the tests. The main plugin code stays in one file, like the example.
