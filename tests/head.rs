//! Tests with real repositories. Only the tests run the git command.

use diff_hx::change::{Change, Kind};
use diff_hx::{find_change, find_file_diff};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use tempfile::TempDir;

fn git(dir: &Path, args: &[&str]) -> String {
    let output = Command::new("git")
        .current_dir(dir)
        .env_remove("GIT_DIR")
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .args([
            "-c",
            "user.name=test",
            "-c",
            "user.email=test@example.invalid",
        ])
        .args([
            "-c",
            "commit.gpgsign=false",
            "-c",
            "protocol.file.allow=always",
        ])
        .args(args)
        .output()
        .unwrap();
    assert!(output.status.success(), "git {args:?}: {output:?}");
    String::from_utf8(output.stdout).unwrap()
}

fn numbers() -> String {
    (1..=30).map(|n| format!("{n}\n")).collect()
}

/// A repository in a folder with a space in its name
fn repo(files: &[(&str, &[u8])]) -> (TempDir, PathBuf) {
    let temp = TempDir::new().unwrap();
    let dir = temp.path().join("my repo");
    fs::create_dir(&dir).unwrap();
    git(&dir, &["init", "-q"]);
    for (name, contents) in files {
        let path = dir.join(name);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, contents).unwrap();
    }
    git(&dir, &["add", "."]);
    git(&dir, &["commit", "-qm", "init"]);
    (temp, dir)
}

fn has(change: &Option<Change>, kind: Kind, text: &str) -> bool {
    let change = change.as_ref().expect("no change at this line");
    change
        .lines
        .iter()
        .any(|line| line.kind == kind && line.text == text)
}

#[test]
fn staged_saved_and_unsaved_edits_without_touching_the_index() {
    let (_temp, dir) = repo(&[("a b.txt", numbers().as_bytes())]);
    let path = dir.join("a b.txt");
    let staged = numbers().replace("\n5\n", "\nstaged\n");
    fs::write(&path, &staged).unwrap();
    git(&dir, &["add", "."]);
    let saved = staged.replace("\n15\n", "\nsaved\n");
    fs::write(&path, &saved).unwrap();
    let live = saved.replace("\n25\n", "\n");
    git(&dir, &["status", "--porcelain"]);
    let index = fs::read(dir.join(".git/index")).unwrap();

    assert!(has(
        &find_change(&path, &live, 4).unwrap(),
        Kind::Added,
        "staged"
    ));
    assert!(has(
        &find_change(&path, &live, 14).unwrap(),
        Kind::Added,
        "saved"
    ));
    assert!(has(
        &find_change(&path, &live, 24).unwrap(),
        Kind::Removed,
        "25"
    ));
    assert_eq!(find_change(&path, &live, 9), Ok(None));
    assert_eq!(fs::read(dir.join(".git/index")).unwrap(), index);
    assert_eq!(fs::read_to_string(&path).unwrap(), saved);
}

#[test]
fn unchanged_file() {
    let (_temp, dir) = repo(&[("a.txt", b"a\n")]);
    assert_eq!(find_change(&dir.join("a.txt"), "a\n", 0), Ok(None));
}

#[cfg(unix)]
#[test]
fn symlink_shows_the_target_file() {
    let (_temp, dir) = repo(&[("a.txt", b"old\n")]);
    std::os::unix::fs::symlink("a.txt", dir.join("link")).unwrap();
    let change = find_change(&dir.join("link"), "new\n", 0).unwrap();
    assert!(has(&change, Kind::Removed, "old"));
}

#[test]
fn bom_is_not_a_change() {
    let (_temp, dir) = repo(&[("a.txt", b"\xEF\xBB\xBFx\n")]);
    assert_eq!(find_change(&dir.join("a.txt"), "x\n", 0), Ok(None));
}

#[test]
fn names_that_look_like_patterns() {
    let (_temp, dir) = repo(&[("[id].txt", b"old\n")]);
    let change = find_change(&dir.join("[id].txt"), "new\n", 0).unwrap();
    assert!(has(&change, Kind::Removed, "old"));

    fs::write(dir.join("[new].txt"), "x\n").unwrap();
    assert!(find_change(&dir.join("[new].txt"), "x\n", 0).is_err());
    assert!(find_change(&dir.join("[new].txt"), "", 0).is_err());
}

#[test]
fn failures_are_errors() {
    let (temp, dir) = repo(&[("a.txt", b"a\n"), ("invalid.txt", b"a\xFFb\n")]);
    fs::write(dir.join("untracked.txt"), "x\n").unwrap();
    fs::write(temp.path().join("outside.txt"), "x\n").unwrap();

    let message = |path: PathBuf| find_change(&path, "x\n", 0).unwrap_err();
    assert!(message(dir.join("untracked.txt")).contains("HEAD"));
    assert!(message(temp.path().join("outside.txt")).contains("HEAD"));
    assert!(message(dir.join("missing.txt")).contains("HEAD"));
    assert!(message(dir.join("invalid.txt")).contains("UTF-8"));
}

/// Runs this test again in a child process, so that GIT_DIR can't affect the
/// other tests.
#[test]
fn inherited_git_dir_is_ignored() {
    if let Some(dir) = std::env::var_os("DIFF_HX_TEST_REPO") {
        let path = Path::new(&dir).join("sub/a.txt");
        assert_eq!(find_change(&path, "sub\n", 0), Ok(None));
        return;
    }
    let (_temp, dir) = repo(&[("a.txt", b"root\n"), ("sub/a.txt", b"sub\n")]);
    let status = Command::new(std::env::current_exe().unwrap())
        .args(["--exact", "inherited_git_dir_is_ignored"])
        .env("DIFF_HX_TEST_REPO", &dir)
        .env("GIT_DIR", dir.join(".git"))
        .status()
        .unwrap();
    assert!(status.success());
}

#[cfg(unix)]
fn marker_script(dir: &Path) -> (PathBuf, PathBuf) {
    use std::os::unix::fs::PermissionsExt;
    let (script, marker) = (dir.join("script"), dir.join("marker"));
    fs::write(
        &script,
        format!("#!/bin/sh\ntouch '{}'\ncat\n", marker.display()),
    )
    .unwrap();
    fs::set_permissions(&script, fs::Permissions::from_mode(0o755)).unwrap();
    (script, marker)
}

#[cfg(unix)]
#[test]
fn partial_clone_runs_nothing() {
    let (temp, dir) = repo(&[("a.txt", b"a\n")]);
    git(&dir, &["config", "uploadpack.allowFilter", "true"]);
    let url = format!("file://{}", dir.display());
    git(
        temp.path(),
        &[
            "clone",
            "-q",
            "--filter=blob:none",
            "--no-checkout",
            &url,
            "partial",
        ],
    );
    let partial = temp.path().join("partial");
    let (script, marker) = marker_script(temp.path());
    git(
        &partial,
        &[
            "config",
            "remote.origin.uploadpack",
            script.to_str().unwrap(),
        ],
    );
    fs::write(partial.join("a.txt"), "x\n").unwrap();

    assert!(find_change(&partial.join("a.txt"), "x\n", 0).is_err());
    assert!(!marker.exists());
}

#[cfg(unix)]
#[test]
fn filters_from_the_repository_do_not_run() {
    let (temp, dir) = repo(&[
        ("a.txt", b"a\n"),
        (".gitattributes", b"*.txt filter=evil\n"),
    ]);
    let (script, marker) = marker_script(temp.path());
    let command = format!("'{}'", script.display());
    git(&dir, &["config", "filter.evil.smudge", &command]);
    git(&dir, &["config", "filter.evil.clean", &command]);

    let change = find_change(&dir.join("a.txt"), "x\n", 0).unwrap();
    assert!(has(&change, Kind::Removed, "a"));
    let file = find_file_diff(&dir.join("a.txt"), "x\n", Some("HEAD")).unwrap();
    assert!(has(&file, Kind::Removed, "a"));
    assert!(!marker.exists());
}

/// The file at the first commit, as a branch, a tag and a commit id, and at
/// HEAD
#[test]
fn file_diff_at_a_revision() {
    let (_temp, dir) = repo(&[("a.txt", b"first\n")]);
    let first = git(&dir, &["rev-parse", "HEAD"]);
    git(&dir, &["tag", "v1"]);
    git(&dir, &["branch", "old"]);
    fs::write(dir.join("a.txt"), "second\n").unwrap();
    git(&dir, &["commit", "-qam", "second"]);
    let path = dir.join("a.txt");

    for rev in ["old", "v1", first.trim(), &first[..8], "HEAD~1"] {
        let change = find_file_diff(&path, "live\n", Some(rev)).unwrap();
        assert!(has(&change, Kind::Removed, "first"), "{rev}");
        assert!(has(&change, Kind::Added, "live"), "{rev}");
    }
    for rev in [None, Some("HEAD")] {
        let change = find_file_diff(&path, "live\n", rev).unwrap();
        assert!(has(&change, Kind::Removed, "second"), "{rev:?}");
    }
    assert_eq!(find_file_diff(&path, "first\n", Some("v1")), Ok(None));
}

#[test]
fn file_diff_revision_errors() {
    let (_temp, dir) = repo(&[("a.txt", b"a\n")]);
    git(&dir, &["tag", "v1"]);
    fs::write(dir.join("b.txt"), "b\n").unwrap();
    git(&dir, &["add", "."]);
    git(&dir, &["commit", "-qm", "b"]);

    let error = |name: &str, rev: &str| {
        find_file_diff(&dir.join(name), "x\n", Some(rev)).unwrap_err()
    };
    assert!(error("a.txt", "no-such-branch").contains("Couldn't find no-such-branch"));
    assert!(error("b.txt", "v1").contains("This file isn't in v1"));
    let blob = git(&dir, &["rev-parse", "HEAD:a.txt"]);
    assert!(error("a.txt", blob.trim()).contains("isn't a commit"));
}

/// A linked worktree finds revisions from the main repository
#[test]
fn file_diff_in_linked_worktree() {
    let (temp, dir) = repo(&[("a.txt", b"main\n")]);
    let main_branch = git(&dir, &["branch", "--show-current"]);
    let linked = temp.path().join("linked");
    let linked_arg = linked.to_str().unwrap();
    git(&dir, &["worktree", "add", "-q", "-b", "other", linked_arg]);
    fs::write(linked.join("a.txt"), "other\n").unwrap();
    git(&linked, &["commit", "-qam", "other"]);

    let path = linked.join("a.txt");
    let change = find_file_diff(&path, "x\n", Some(main_branch.trim())).unwrap();
    assert!(has(&change, Kind::Removed, "main"));
}

/// Helix's gutter works this way too. Runs again in a child process with its
/// own global git config.
#[cfg(unix)]
#[test]
fn filters_from_the_users_config_run() {
    if let Some(dir) = std::env::var_os("DIFF_HX_FILTER_REPO") {
        find_change(&Path::new(&dir).join("a.txt"), "x\n", 0).unwrap();
        return;
    }
    let (temp, dir) = repo(&[
        ("a.txt", b"a\n"),
        (".gitattributes", b"*.txt filter=mine\n"),
    ]);
    let (script, marker) = marker_script(temp.path());
    let config = temp.path().join("gitconfig");
    let contents = format!("[filter \"mine\"]\n\tsmudge = \"'{}'\"\n", script.display());
    fs::write(&config, contents).unwrap();

    let status = Command::new(std::env::current_exe().unwrap())
        .args(["--exact", "filters_from_the_users_config_run"])
        .env("DIFF_HX_FILTER_REPO", &dir)
        .env("GIT_CONFIG_GLOBAL", &config)
        .status()
        .unwrap();
    assert!(status.success());
    assert!(marker.exists());
}

/// Helix can't read submodules unless the repository is trusted, which would
/// also let its filters run.
#[test]
fn submodule_error_mentions_submodules() {
    let (temp, inner) = repo(&[("a.txt", b"a\n")]);
    let outer = temp.path().join("outer");
    fs::create_dir(&outer).unwrap();
    git(&outer, &["init", "-q"]);
    let url = format!("file://{}", inner.display());
    git(&outer, &["submodule", "--quiet", "add", &url, "sub"]);

    let error = find_change(&outer.join("sub/a.txt"), "x\n", 0).unwrap_err();
    assert!(error.contains("submodule"), "{error}");
}

/// A linked worktree uses its own HEAD
#[test]
fn linked_worktree() {
    let (temp, dir) = repo(&[("a.txt", b"main\n")]);
    let linked = temp.path().join("linked");
    git(
        &dir,
        &[
            "worktree",
            "add",
            "-q",
            "-b",
            "other",
            linked.to_str().unwrap(),
        ],
    );
    fs::write(linked.join("a.txt"), "other\n").unwrap();
    git(&linked, &["commit", "-qam", "other"]);

    let change = find_change(&linked.join("a.txt"), "x\n", 0).unwrap();
    assert!(has(&change, Kind::Removed, "other"));
}
