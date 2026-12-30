use std::{
    env, fs,
    path::{Path, PathBuf},
    process::Command,
};

fn main() {
    if let Err(e) = built::write_built_file() {
        eprintln!("Failed to acquire build-time information: {e}");
        std::process::exit(1);
    }

    println!("cargo:rerun-if-changed=build.rs");
    let manifest_dir = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap_or_default());
    let version = env::var("CARGO_PKG_VERSION").unwrap_or_default();
    let (commit_hash, long_version) = if let Some(hash) = packaged_commit(&manifest_dir) {
        (Some(hash.clone()), format!("{version} ({hash:.9})"))
    } else if let Some((hash, date)) = checked_out_commit(&manifest_dir) {
        (Some(hash.clone()), format!("{version} ({hash:.9} {date})"))
    } else {
        (None, version)
    };

    if let Some(hash) = commit_hash {
        println!("cargo:rustc-env=EPAZOTE_GIT_COMMIT_HASH={hash}");
    }
    println!("cargo:rustc-env=EPAZOTE_LONG_VERSION={long_version}");
}

fn packaged_commit(manifest_dir: &Path) -> Option<String> {
    let path = manifest_dir.join(".cargo_vcs_info.json");
    let metadata = fs::read_to_string(&path).ok()?;
    watch(&path);
    let (_, value) = metadata.split_once("\"sha1\"")?;
    let (_, value) = value.split_once('"')?;
    let (hash, _) = value.split_once('"')?;
    is_commit_hash(hash).then(|| hash.to_owned())
}

fn checked_out_commit(manifest_dir: &Path) -> Option<(String, String)> {
    let root = git(manifest_dir, &["rev-parse", "--show-toplevel"])?;
    if fs::canonicalize(root).ok()? != fs::canonicalize(manifest_dir).ok()? {
        return None;
    }

    watch_head(manifest_dir);
    let line = git(
        manifest_dir,
        &[
            "log",
            "-1",
            "--no-show-signature",
            "--date=short",
            "--format=%H %cd",
            "HEAD",
        ],
    )?;
    let (hash, date) = line.split_once(' ')?;
    is_commit_hash(hash).then(|| (hash.to_owned(), date.to_owned()))
}

fn watch_head(manifest_dir: &Path) {
    let git_path = |name: &str| {
        git(manifest_dir, &["rev-parse", "--git-path", name]).map(|path| manifest_dir.join(path))
    };
    for name in ["HEAD", "packed-refs", "reftable/tables.list"] {
        if let Some(path) = git_path(name).filter(|path| path.exists()) {
            watch(&path);
        }
    }

    let Some(branch) = git(manifest_dir, &["symbolic-ref", "-q", "HEAD"]) else {
        return;
    };
    let (Some(reference), Some(refs)) = (git_path(&branch), git_path("refs")) else {
        return;
    };
    // Committing to a packed branch creates a loose ref. Watch its nearest
    // existing directory so Cargo picks up that commit too.
    for path in reference
        .ancestors()
        .take_while(|path| path.starts_with(&refs))
    {
        if path.exists() {
            watch(path);
            break;
        }
    }
}

fn watch(path: &Path) {
    println!("cargo:rerun-if-changed={}", path.display());
}

fn git(manifest_dir: &Path, args: &[&str]) -> Option<String> {
    let output = Command::new("git")
        .current_dir(manifest_dir)
        .args(args)
        .output()
        .ok()?;
    if !output.status.success() {
        return None;
    }
    let stdout = String::from_utf8(output.stdout).ok()?;
    let stdout = stdout.trim();
    (!stdout.is_empty()).then(|| stdout.to_owned())
}

fn is_commit_hash(hash: &str) -> bool {
    matches!(hash.len(), 40 | 64) && hash.bytes().all(|byte| byte.is_ascii_hexdigit())
}
