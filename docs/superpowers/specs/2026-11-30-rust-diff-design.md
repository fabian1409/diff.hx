# diff.hx with Helix's diff code: short design

Status: approved 2026-11-30. This replaces how the plugin gets its diff in
`2026-11-30-diff-hx-design.md` ("Getting the diff", "Known differences from the
gutter" and the git parts of "Messages" and "Verification"). The popup, gitu
colours, keys, `:show-diff-change` and `diff-configure` don't change.

## Intent

The user tried the `git` version and found its reliance on `mktemp` and `env`
"cursed". They want to try the same Rust code that Helix uses. The `git`
version is kept on `feat/hunk-diff`.

## Approaches

| Approach | Trade-off |
|---|---|
| **Rust library in the plugin, using `helix-vcs` (picked by the user)** | Runs Helix's own diff code without a Helix patch or helper programs. Has a larger build, and pins Helix and Steel versions. |
| `git` command | No build, but needs `git`, `mktemp`, `env`, a temp file, diff parsing and several workarounds. |
| Binding in Helix | Uses the gutter's own hunks, but needs a patched Helix. |

## How it works

1. Steel calls `(diff-change path live-text cursor-line)` in the Rust library.
   The line is 0-based.
2. `DiffProviderRegistry::get_diff_base(path, false)` gets the `HEAD` text.
   `false` means the repository isn't trusted, so filters in its config don't
   run. Filters in the user's git config can, as for Helix's gutter.
   The text must be UTF-8, and a leading BOM is removed.
3. `DiffHandle` compares the two texts. This happens on a new thread with a
   single-threaded Tokio runtime, so it can't start inside Helix's runtime. The
   first diff runs before the worker waits for anything. Yield until the handle
   holds both texts. If that doesn't happen within 100 yields, return an error.
4. Build one unified hunk from Helix's hunks, with three lines of context. Join
   changes with six or fewer unchanged lines between them. Return the hunk
   whose new-side lines, including context, contain the cursor.

The result is a list: `("change" header lines)`, `("none")` or
`("error" message)`. Each line is `(kind text)`. `kind` is `context`, `add`,
`del` or `meta`.

- Helix counts the empty "line" after a final newline. Never show it.
- Keep the `\ No newline at end of file` rows. Headers have no function name.
- If one version starts with a CRLF line and the other doesn't, mark CRLF lines
  with `␍`. Otherwise, line-ending changes would look identical.
- If the texts differ but there are no hunks, the file is too large for Helix
  to diff. Return an error, not "none". A panic must also return an error.

## Versions

- Helix: `https://github.com/fabian1409/helix` at `d698f493`, like the user's `hx`
- Steel: `24cd215`, from that Helix version's lockfile

Update both after a Helix update if its diff code or Steel version changes.

## Known differences from the gutter

- Nearby changes are joined, and the popup also opens from context lines.
- Filters in a repository's config never run, even if it's trusted in Helix, so
  files that need them may show misleading diffs. Filters in the user's git
  config, such as Git LFS, run each time, so a slow one makes Helix wait.
- Files in submodules show an error. Helix can only read them if the repository
  is trusted, which would also let its filters run, and plugins can't see
  which repositories the user trusts.
- Only the first line decides whether CRLF lines are marked, so some
  line-ending changes can look the same.
- Only UTF-8 text is supported.
- Helix doesn't say why it can't get the `HEAD` text, so one message covers new
  files, files outside a repository, submodules and failed filters.

## Checked before this design

A throwaway library built from these versions ran `DiffHandle` 200 times on
20,000-line files. Every result was correct, after one yield and about 2 ms per
run. In the user's `hx`, it found staged, saved and unsaved edits together and
gave the same result when called repeatedly.

## Verification

Rust tests cover the diff and real repositories. Steel tests cover the popup
and command. Repeat the Helix checks with a temporary config, and try
`forge install` with a temporary Steel home.

## Popup changes requested after approval

The user asked for these on 2026-11-30. They replace the matching parts of
`2026-11-30-diff-hx-design.md`, including its sketch:

- Don't show line numbers. Rows start with a `+`, `-` or space.
- Don't show the `q/Esc close` hint. The keys still work.
- Don't show the file name on the border.
- Give the border the same colour as other Helix windows. Like Helix's popups,
  use the `ui.popup` style without the `ui.text` colour. If the style sets no
  text colour, the border uses the terminal's default.
