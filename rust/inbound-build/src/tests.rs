use super::*;
use std::fs;

const SHA: &str = "0123456789abcdef0123456789abcdef01234567";

struct Repo(PathBuf);

impl Repo {
    fn new(name: &str) -> Self {
        let root = std::env::temp_dir().join(format!(
            "inbound git {name}-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir(&root).unwrap();
        let repo = Self(root);
        fs::create_dir_all(repo.0.join(".git/objects")).unwrap();
        fs::create_dir_all(repo.0.join(".git/refs/heads")).unwrap();
        fs::create_dir(repo.0.join("src-tauri")).unwrap();
        repo.write(".git/HEAD", "ref: refs/heads/main\n");
        repo
    }

    fn write(&self, path: &str, content: &str) {
        fs::write(self.0.join(path), content).unwrap();
    }

    fn assert_watches(&self, package: &str, expected: &[&str]) {
        let paths = git_watches(&self.0.join(package));
        let canonical = |path: &Path| path.canonicalize().unwrap();
        assert_eq!(
            paths.iter().map(|path| canonical(path)).collect::<Vec<_>>(),
            expected
                .iter()
                .map(|path| canonical(&self.0.join(path)))
                .collect::<Vec<_>>()
        );
    }
}

impl Drop for Repo {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.0).unwrap();
    }
}

#[test]
fn nested_package_tracks_only_the_current_branch() {
    let repo = Repo::new("nested");
    repo.write(".git/refs/heads/main", SHA);
    repo.write(".git/refs/heads/other", SHA);
    repo.assert_watches("src-tauri", &[".git/HEAD", ".git/refs/heads/main"]);
}

#[test]
fn worktree_uses_its_own_head_and_shared_branch() {
    let repo = Repo::new("linked");
    fs::create_dir_all(repo.0.join(".git/worktrees/linked")).unwrap();
    fs::create_dir_all(repo.0.join("linked/src-tauri")).unwrap();
    repo.write("linked/.git", "gitdir: ../.git/worktrees/linked\n");
    repo.write(".git/worktrees/linked/commondir", "../..\n");
    repo.write(".git/worktrees/linked/HEAD", "ref: refs/heads/feature\n");
    repo.write(".git/refs/heads/feature", SHA);
    repo.assert_watches(
        "linked/src-tauri",
        &[".git/worktrees/linked/HEAD", ".git/refs/heads/feature"],
    );
}

#[test]
fn detached_head_needs_no_branch_watch() {
    let repo = Repo::new("detached");
    repo.write(".git/HEAD", SHA);
    repo.assert_watches("src-tauri", &[".git/HEAD"]);
}

#[test]
fn packed_branch_tracks_transition_to_loose_ref() {
    let repo = Repo::new("packed");
    repo.write(".git/packed-refs", &format!("{SHA} refs/heads/main\n"));
    repo.assert_watches(
        "src-tauri",
        &[".git/HEAD", ".git/packed-refs", ".git/refs/heads"],
    );
    repo.write(".git/refs/heads/main", SHA);
    repo.assert_watches("src-tauri", &[".git/HEAD", ".git/refs/heads/main"]);
}

#[test]
fn missing_repository_has_no_git_watches() {
    let repo = Repo::new("missing");
    fs::rename(repo.0.join(".git"), repo.0.join("metadata")).unwrap();
    repo.assert_watches("src-tauri", &[]);
    assert!(git(&repo.0.join("src-tauri"), &["rev-parse", "--short", "HEAD"]).is_none());
}
