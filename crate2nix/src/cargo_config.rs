//! The directories that the generated `Cargo.nix` reads `.cargo/config.toml`
//! from with `dotCargoConfig = true`.
//!
//! The files themselves are read when evaluating `Cargo.nix`, see
//! `templates/nix/crate2nix/cargo-config.nix`.

use std::path::{Path, PathBuf};

use anyhow::Error;

use crate::resolve::ResolvedSource;
use crate::GenerateConfig;

/// The directories to read `.cargo/config.toml` from, innermost first, as
/// Nix paths relative to the generated `Cargo.nix`.
///
/// Like cargo, these are the workspace root and its parent directories, but
/// only as far as they are part of the source that `Cargo.nix` builds from:
/// up to the root of the git repository that contains the workspace, or
/// without one, up to the directory of `Cargo.nix` if it contains the
/// workspace. `$CARGO_HOME` is left out, since builds must not depend on
/// the machine that builds them.
pub(crate) fn nix_config_dirs(
    config: &GenerateConfig,
    workspace_root: &Path,
) -> Result<Vec<String>, Error> {
    let Ok(workspace_root) = workspace_root.canonicalize() else {
        return Ok(Vec::new());
    };
    let output_dir = match config.output.parent() {
        Some(dir) if dir.as_os_str().is_empty() => Path::new("."),
        Some(dir) => dir,
        None => Path::new("."),
    };
    let output_dir = output_dir.canonicalize().ok();
    config_dirs(
        &workspace_root,
        output_dir.as_deref(),
        cargo_home().as_deref(),
    )
    .into_iter()
    .map(|dir| {
        ResolvedSource::relative_directory(config, &dir)
            .map(|path| path.to_string_lossy().to_string())
    })
    .collect()
}

/// `$CARGO_HOME`, by default `~/.cargo`, if it exists.
fn cargo_home() -> Option<PathBuf> {
    let cargo_home = std::env::var_os("CARGO_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|home| Path::new(&home).join(".cargo")))?;
    cargo_home.canonicalize().ok()
}

/// The directories from the canonical `workspace_root` up to the boundary
/// described in `nix_config_dirs`, without the one whose `.cargo` is
/// `cargo_home`. None if that is the workspace root itself: `Cargo.nix`
/// takes the first directory for the workspace root.
fn config_dirs(
    workspace_root: &Path,
    output_dir: Option<&Path>,
    cargo_home: Option<&Path>,
) -> Vec<PathBuf> {
    let git_root = workspace_root
        .ancestors()
        .find(|dir| dir.join(".git").exists());
    let boundary = git_root
        .or_else(|| output_dir.filter(|dir| workspace_root.starts_with(dir)))
        .unwrap_or(workspace_root);
    let is_cargo_home = |dir: &Path| {
        cargo_home.is_some_and(|cargo_home| {
            dir.join(".cargo").canonicalize().ok().as_deref() == Some(cargo_home)
        })
    };
    if is_cargo_home(workspace_root) {
        return Vec::new();
    }
    workspace_root
        .ancestors()
        .take_while(|dir| dir.starts_with(boundary))
        .filter(|dir| !is_cargo_home(dir))
        .map(Path::to_path_buf)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn up_to_git_root() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let workspace = root.join("repo/rust/workspace");
        std::fs::create_dir_all(&workspace).unwrap();
        std::fs::create_dir(root.join("repo/.git")).unwrap();
        assert_eq!(
            config_dirs(&workspace, Some(&workspace), None),
            vec![workspace.clone(), root.join("repo/rust"), root.join("repo"),]
        );
    }

    #[test]
    fn without_git_up_to_output_dir() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let workspace = root.join("src/workspace");
        std::fs::create_dir_all(&workspace).unwrap();
        assert_eq!(
            config_dirs(&workspace, Some(&root.join("src")), None),
            vec![workspace.clone(), root.join("src")]
        );
        // Cargo.nix outside of the workspace: only the workspace root.
        let elsewhere = root.join("elsewhere");
        std::fs::create_dir_all(&elsewhere).unwrap();
        assert_eq!(
            config_dirs(&workspace, Some(&elsewhere), None),
            vec![workspace.clone()]
        );
    }

    #[test]
    fn without_cargo_home() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let workspace = root.join("home/workspace");
        std::fs::create_dir_all(root.join("home/.cargo")).unwrap();
        std::fs::create_dir_all(&workspace).unwrap();
        std::fs::create_dir(root.join("home/.git")).unwrap();
        assert_eq!(
            config_dirs(&workspace, None, Some(&root.join("home/.cargo"))),
            vec![workspace.clone()]
        );
    }

    // A workspace in the directory that contains `$CARGO_HOME` (e.g. `~`):
    // nothing, rather than its parents in the place of the workspace root.
    #[test]
    fn workspace_root_with_cargo_home() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        let workspace = root.join("home");
        std::fs::create_dir_all(workspace.join(".cargo")).unwrap();
        std::fs::create_dir(root.join(".git")).unwrap();
        assert_eq!(
            config_dirs(&workspace, None, Some(&workspace.join(".cargo"))),
            Vec::<PathBuf>::new()
        );
    }
}
