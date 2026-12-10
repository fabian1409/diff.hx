#!/bin/sh
# Builds the Rust library, then runs the Steel tests against the real diff.scm
# and library in plain steel. Run the Rust tests with: cargo test
# Usage: sh tests/run.sh [layout|popup ...]
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

if [ $# -eq 0 ]; then
  for name in layout popup file; do
    if [ -f "$root/tests/$name.scm" ]; then
      set -- "$@" "$name"
    fi
  done
fi

cargo build --quiet --release --manifest-path "$root/Cargo.toml"
release="${CARGO_TARGET_DIR:-$root/target}/release"

status=0
for name in "$@"; do
  dir="$tmp/$name"
  mkdir -p "$dir/home/cogs" "$dir/home/native" "$dir/work"
  cp -R "$root/tests/stubs/helix" "$dir/home/cogs/helix"
  for lib in "$release/libdiff_hx.so" "$release/libdiff_hx.dylib"; do
    if [ -f "$lib" ]; then
      cp "$lib" "$dir/home/native/"
    fi
  done

  {
    # Plain steel doesn't have Helix's text module. The tests use strings as ropes.
    sed 's|^(require-builtin helix/core/text as text\.)$|(define (text.rope->string x) x)|' \
      "$root/diff.scm"
    cat <<'SCHEME'
(define (text.rope-len-lines x)
  (+ 1 (length (filter (lambda (ch) (equal? ch #\newline)) (string->list x)))))
SCHEME
    cat <<'SCHEME'

;; Also compares the printed values, because equal? in steel 0.8.2 can call
;; nested lists equal when they aren't
(define (check-equal? name actual expected)
  (if (and (equal? actual expected)
           (equal? (to-string actual) (to-string expected)))
      (displayln (string-append "PASS " name))
      (error (string-append "FAIL " name
                            "\n  actual:   " (to-string actual)
                            "\n  expected: " (to-string expected)))))
SCHEME
    cat "$root/tests/helpers.scm" "$root/tests/$name.scm"
  } > "$dir/test.scm"

  STEEL_HOME="$dir/home" DIFF_TEST_DIR="$dir/work" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
    steel "$dir/test.scm" || status=1
done
exit "$status"
