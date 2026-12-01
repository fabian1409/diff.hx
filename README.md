# diff.hx

diff.hx shows the git change at your cursor in a popup in [Helix](https://github.com/helix-editor/helix/). It's a GitHub-like unified diff. Like Helix's diff gutter, it compares `HEAD` with what's in the editor, including staged and unsaved edits. The popup is read-only.

---

## Installation

You need a [Rust toolchain](https://rustup.rs) to build the plugin's library. It's pinned to these versions, which must be compatible with your Helix build:

- Helix: [`d698f493`](https://github.com/fabian1409/helix/commit/d698f493bc651e4ec726f1d4a6a0efc7c317ef92)
- Steel: `24cd2159`, from that Helix version's `Cargo.lock`

After a Helix update, if the plugin stops loading or Helix's diff code has changed, update both versions in `Cargo.toml` and install it again.

**1. Install the plugin-enabled fork of Helix** by following the instructions [here](https://github.com/mattwparas/helix/blob/steel-event-system/STEEL.md).

**2. Install diff.hx via forge,** from this directory. This builds the library, which can take a minute or more the first time. `forge` can report success even if the build fails, so check its output for errors:

```sh
forge install
```

**3. Load the plugin and choose a key** by adding this to your `init.scm`:

```scheme
(require "diff/diff.scm")
(require (only-in "helix/keymaps.scm" keymap))

;; Use any free key
(keymap (global) (normal (space (H ":show-diff-change"))))
```

---

## Usage

Put the cursor on a change and run `:show-diff-change`. The popup doesn't update as you edit, so run the command again to refresh it.

The popup opens just below the cursor, lined up with the start of the file's text. Helix doesn't let plugins see the gutter settings, so this assumes the default gutters. If you've changed `editor.gutters`, the popup may be a few columns off.

| Key | Action |
|-----|--------|
| `↑` / `↓` / `j` / `k` | Scroll up or down |
| `Ctrl-d` / `Ctrl-u` | Scroll down or up half a page |
| `←` / `→` / `h` / `l` | Scroll long lines sideways |
| `q` / `Esc` | Close |

### Colours

Unchanged lines are syntax highlighted with your theme, like the editor. Added and removed lines use these text colours. Everything else uses your theme. The border matches Helix's own popups.

| Part | Colour |
|------|--------|
| Added lines (bold `+`) | `#98C379` |
| Removed lines (bold `-`) | `#E06C75` |

To use your own text colours for added and removed lines, add this to `init.scm`:

```scheme
(require "helix/components.scm")

(diff-configure #:added (Color/rgb 126 231 135)
                #:removed (Color/rgb 255 123 114))
```

Each call sets both colours. Any colour you leave out uses the built-in one.

---

## How it works

A small Rust library gets the `HEAD` version of the file and compares it with the text in the editor. It uses `helix-vcs`, the same code as Helix's diff gutter. Like the gutter, it can run filters from your own git config, such as Git LFS, when a file's `.gitattributes` selects them. Filters set in a repository's config never run. The library also highlights the unchanged lines with Helix's tree-sitter code, using the language Helix chose for the buffer and the grammars and queries in Helix's runtime folders. It parses the whole file each time the popup opens. `diff.scm` draws the popup.

## Known differences from the gutter

- Each popup shows one gutter change. Up to three unchanged lines are shown around it, stopping where a nearby change starts. The popup also opens when the cursor is on one of those unchanged lines. If two changes share them, it shows the one above.
- Filters set in a repository's config never run, even if you've trusted the repository in Helix. Diffs of files that need them may be misleading. Filters from your own git config run each time you open the popup, so a slow one makes Helix wait.
- Files in git submodules show an error, even if you've trusted the repository in Helix.
- Only UTF-8 text is supported.
- New files, files outside a git repository, files in submodules and failed filters all show the same error, because Helix doesn't say why it couldn't get the `HEAD` version.

Highlighting uses only the text colour of each theme scope, not bold, italics or backgrounds. Scopes outside Helix's documented list fall back to the nearest documented one, such as `keyword` for `keyword.custom`.

If line 1 ends in CRLF in only one version of the file, `␍` marks the lines that end in CRLF. Other line-ending changes are shown without a marker, so the removed and added lines can look the same.

---

## Tests

The Rust tests cover finding and highlighting changes, and need `git`. The highlighting tests are skipped if Helix's runtime folders have no Rust grammar. The Steel tests cover the popup and command. They need `steel`, `git` and a Unix-like shell, and run `diff.scm` and the real library with stand-ins for Helix's own modules:

```sh
cargo test
sh tests/run.sh
```
