//! Gets a file's text at any revision. It works like Helix's `get_diff_base`,
//! which only reads `HEAD`.

use gix::filter::plumbing::driver::apply::Delay;
use gix::objs::tree::EntryKind;
use gix::sec::trust::DefaultForLevel;
use gix::Repository;
use std::io::Read;
use std::path::Path;

/// The file's text at `rev`, a branch, tag, commit or anything else git's
/// `rev-parse` takes, before its UTF-8 check
pub fn text_at(path: &Path, rev: &str) -> Result<Vec<u8>, String> {
    let file = gix::path::realpath(path).map_err(|err| format!("Couldn't find the file: {err}"))?;
    let dir = file.parent().ok_or("The file has no folder")?;
    let repo = open_repo(dir)?;
    let work_dir = repo.workdir().ok_or("The repository has no working tree")?;
    let relative = file
        .strip_prefix(work_dir)
        .map_err(|_| "The file isn't in the repository's working tree")?;

    let tree = repo
        .rev_parse_single(rev)
        .map_err(|err| format!("Couldn't find {rev}: {err}"))?
        .object()
        .map_err(|err| format!("Couldn't read {rev}: {err}"))?
        .peel_to_tree()
        .map_err(|err| format!("{rev} isn't a commit: {err}"))?;
    let entry = tree
        .lookup_entry_by_path(relative)
        .map_err(|err| format!("Couldn't read {rev}: {err}"))?
        .ok_or_else(|| format!("This file isn't in {rev}"))?;
    match entry.mode().kind() {
        EntryKind::Blob | EntryKind::BlobExecutable => {}
        EntryKind::Tree | EntryKind::Commit | EntryKind::Link => {
            return Err(format!("This file isn't a regular file in {rev}"));
        }
    }
    let data = repo
        .find_object(entry.object_id())
        .map_err(|err| format!("Couldn't read the file from {rev}: {err}"))?
        .detach()
        .data;
    to_worktree(&repo, &data, relative)
}

/// Converts the stored file as git would when checking it out, such as for
/// line endings
fn to_worktree(repo: &Repository, data: &[u8], relative: &Path) -> Result<Vec<u8>, String> {
    let failed = |err: &dyn std::fmt::Display| format!("A git filter failed: {err}");
    let relative = gix::path::try_into_bstr(relative).map_err(|err| failed(&err))?;
    let (mut pipeline, _) = repo.filter_pipeline(None).map_err(|err| failed(&err))?;
    let mut outcome = pipeline
        .convert_to_worktree(data, relative.as_ref(), Delay::Forbid)
        .map_err(|err| failed(&err))?;
    let mut text = Vec::with_capacity(data.len());
    outcome.read_to_end(&mut text).map_err(|err| failed(&err))?;
    Ok(text)
}

/// Opens the repository as Helix does for an untrusted workspace, so filters
/// in the repository's own config don't run. Like Helix, it finds the
/// repository itself, because gix's discovery would decide the trust level
/// from who owns `.git`.
fn open_repo(dir: &Path) -> Result<Repository, String> {
    let failed = |err: &dyn std::fmt::Display| format!("Couldn't open the git repository: {err}");
    let trust = gix::sec::Trust::Reduced;
    let permissions = gix::open::Permissions {
        config: gix::open::permissions::Config {
            system: true,
            git: true,
            user: true,
            env: true,
            includes: true,
            git_binary: cfg!(windows),
        },
        ..gix::open::Permissions::default_for_level(trust)
    };
    let discover = gix::discover::upwards::Options {
        dot_git_only: true,
        ..Default::default()
    };
    let (repo_path, _) = gix::discover::upwards_opts(dir, discover).map_err(|err| failed(&err))?;
    let (git_dir, _) = repo_path.into_repository_and_work_tree_directories();
    let options = gix::open::Options::default()
        .permissions(permissions)
        .open_path_as_is(true)
        .with(trust);
    gix::ThreadSafeRepository::open_opts(git_dir, options)
        .map(|repo| repo.to_thread_local())
        .map_err(|err| failed(&err))
}
