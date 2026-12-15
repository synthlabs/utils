use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{SystemTime, UNIX_EPOCH};

pub const COMMANDS: &[&str] = &[
    "capabilities",
    "preview_system",
    "preview_build",
    "preview_log_tail",
    "preview_config",
    "preview_error",
    "captured_errors",
    "log_handled",
    "register_submission",
    "cancel_submission",
    "submit",
];

fn git(package: &Path, args: &[&str]) -> Option<String> {
    let output = Command::new("git")
        .current_dir(package)
        .args(args)
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let value = String::from_utf8(output.stdout).ok()?.trim().to_owned();
    (!value.is_empty()).then_some(value)
}

fn git_path(package: &Path, name: &str) -> Option<PathBuf> {
    git(
        package,
        &["rev-parse", "--path-format=absolute", "--git-path", name],
    )
    .map(PathBuf::from)
}

fn git_watches(package: &Path) -> Vec<PathBuf> {
    let Some(head) = git_path(package, "HEAD").filter(|path| path.is_file()) else {
        return Vec::new();
    };
    let mut paths = vec![head];
    let Some(branch) = git(package, &["symbolic-ref", "--quiet", "HEAD"]) else {
        return paths;
    };
    let Some(reference) = git_path(package, &branch) else {
        return paths;
    };
    if reference.is_file() {
        paths.push(reference);
    } else {
        if let Some(packed) = git_path(package, "packed-refs").filter(|path| path.is_file()) {
            paths.push(packed);
        }
        // The next commit can create a loose ref without touching packed-refs.
        if let Some(parent) = reference.ancestors().skip(1).find(|path| path.is_dir()) {
            paths.push(parent.to_owned());
        }
    }
    paths
}

pub fn stamp() {
    let package = Path::new(".");
    let sha =
        git(package, &["rev-parse", "--short", "HEAD"]).unwrap_or_else(|| "unknown".to_owned());
    let build_time = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_secs().to_string())
        .unwrap_or_else(|_| "unknown".to_owned());

    println!("cargo:rustc-env=INBOUND_GIT_SHA={sha}");
    println!("cargo:rustc-env=INBOUND_BUILD_TIME={build_time}");
    for path in git_watches(package) {
        println!("cargo:rerun-if-changed={}", path.display());
    }
}

#[cfg(test)]
mod tests;
