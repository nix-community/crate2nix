//! The `[lints]` table of local crates, which `cargo metadata` doesn't
//! report: read from their `Cargo.toml`, with `lints.workspace = true`
//! resolved from the manifest of their workspace.

use anyhow::{bail, Context, Error};
use std::path::{Path, PathBuf};

/// Returns the `[lints]` of the package with the manifest at
/// `manifest_path`, or `None` if it has none.
///
/// With `lints.workspace = true`, the lints are the `[workspace.lints]` of
/// the package's workspace: the manifest named by `package.workspace`, or
/// else the first manifest with a `[workspace]` table in the directories
/// above that doesn't exclude it (`workspace.exclude`), as cargo finds it.
///
/// Errors are warnings and give `None`: the lints apply only with
/// crate2nixConfig's `lints = "cargo"`, and generating mustn't fail for
/// projects that don't use them.
pub fn read_lints(manifest_path: &Path) -> Option<toml::Table> {
    try_read_lints(manifest_path).unwrap_or_else(|e| {
        eprintln!(
            "warning: ignoring the `[lints]` of {}: {:#}",
            manifest_path.display(),
            e
        );
        None
    })
}

fn try_read_lints(manifest_path: &Path) -> Result<Option<toml::Table>, Error> {
    // `cargo metadata` reports existing manifests only: this is for
    // metadata made up in tests.
    if !manifest_path.exists() {
        return Ok(None);
    }
    let manifest = read_manifest(manifest_path)?;
    lints_of_manifest(manifest_path, &manifest, |_| {
        find_workspace_manifest(manifest_path, &manifest)
    })
}

fn read_manifest(path: &Path) -> Result<toml::Table, Error> {
    let content = std::fs::read_to_string(path)
        .with_context(|| format!("while reading {}", path.display()))?;
    toml::from_str(&content).with_context(|| format!("while parsing {}", path.display()))
}

/// The `[lints]` of `manifest`, read from `manifest_path`, with
/// `workspace_manifest` giving the path and content of the workspace's
/// manifest for `lints.workspace = true`.
fn lints_of_manifest(
    manifest_path: &Path,
    manifest: &toml::Table,
    workspace_manifest: impl FnOnce(&Path) -> Result<(PathBuf, toml::Table), Error>,
) -> Result<Option<toml::Table>, Error> {
    let Some(lints) = manifest.get("lints") else {
        return Ok(None);
    };
    let Some(lints) = lints.as_table() else {
        bail!("`lints` is not a table in {}", manifest_path.display());
    };
    match lints.get("workspace") {
        None => Ok(Some(lints.clone())),
        Some(toml::Value::Boolean(true)) => {
            if lints.len() > 1 {
                bail!(
                    "`lints.workspace = true` with other lints in {}: cargo doesn't allow that",
                    manifest_path.display()
                );
            }
            let (path, workspace) = workspace_manifest(manifest_path)?;
            match workspace.get("workspace").and_then(|w| w.get("lints")) {
                Some(toml::Value::Table(lints)) => Ok(Some(lints.clone())),
                Some(_) => bail!("`workspace.lints` is not a table in {}", path.display()),
                None => bail!(
                    "{} has `lints.workspace = true`, but {} has no `[workspace.lints]`",
                    manifest_path.display(),
                    path.display()
                ),
            }
        }
        Some(_) => bail!(
            "`lints.workspace` must be `true` in {}",
            manifest_path.display()
        ),
    }
}

/// The path and content of the manifest of the workspace of the package
/// with `manifest` at `manifest_path`.
fn find_workspace_manifest(
    manifest_path: &Path,
    manifest: &toml::Table,
) -> Result<(PathBuf, toml::Table), Error> {
    if manifest.contains_key("workspace") {
        return Ok((manifest_path.to_path_buf(), manifest.clone()));
    }
    let package_dir = manifest_path.parent().unwrap_or(Path::new("."));
    if let Some(workspace) = manifest
        .get("package")
        .and_then(|p| p.get("workspace"))
        .and_then(|w| w.as_str())
    {
        let path = package_dir.join(workspace).join("Cargo.toml");
        let content = read_manifest(&path)?;
        return Ok((path, content));
    }
    for dir in package_dir.ancestors().skip(1) {
        let path = dir.join("Cargo.toml");
        if path.is_file() {
            let content = read_manifest(&path)?;
            if content.contains_key("workspace") && !excludes(dir, &content, package_dir) {
                return Ok((path, content));
            }
        }
    }
    bail!(
        "{} has `lints.workspace = true`, but no workspace manifest was found above it",
        manifest_path.display()
    )
}

/// Whether the workspace at `workspace_dir` with the manifest `workspace`
/// excludes the package in `package_dir` (`workspace.exclude`), so that
/// cargo looks further up for its workspace.
fn excludes(workspace_dir: &Path, workspace: &toml::Table, package_dir: &Path) -> bool {
    workspace
        .get("workspace")
        .and_then(|w| w.get("exclude"))
        .and_then(|e| e.as_array())
        .into_iter()
        .flatten()
        .filter_map(|e| e.as_str())
        .any(|excluded| package_dir.starts_with(workspace_dir.join(excluded)))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lints(manifest: &str, workspace: Option<&str>) -> Result<Option<toml::Table>, Error> {
        lints_of_manifest(
            Path::new("crate/Cargo.toml"),
            &toml::from_str(manifest).unwrap(),
            |_| match workspace {
                Some(w) => Ok((PathBuf::from("Cargo.toml"), toml::from_str(w).unwrap())),
                None => bail!("no workspace"),
            },
        )
    }

    #[test]
    fn no_lints() {
        assert_eq!(lints("[package]\nname = \"a\"", None).unwrap(), None);
    }

    #[test]
    fn own_lints() {
        let table = lints(
            "[lints.rust]\nunsafe_code = \"forbid\"\n\
             [lints.clippy]\nall = { level = \"warn\", priority = -1 }",
            None,
        )
        .unwrap()
        .unwrap();
        assert_eq!(table["rust"]["unsafe_code"].as_str(), Some("forbid"));
        assert_eq!(table["clippy"]["all"]["priority"].as_integer(), Some(-1));
    }

    #[test]
    fn workspace_lints() {
        let table = lints(
            "[lints]\nworkspace = true",
            Some("[workspace]\n[workspace.lints.rust]\nmissing_docs = \"deny\""),
        )
        .unwrap()
        .unwrap();
        assert_eq!(table["rust"]["missing_docs"].as_str(), Some("deny"));
        assert!(!table.contains_key("workspace"));
    }

    #[test]
    fn workspace_lints_missing() {
        assert!(lints("[lints]\nworkspace = true", Some("[workspace]")).is_err());
    }

    #[test]
    fn workspace_lints_with_others() {
        assert!(lints(
            "[lints]\nworkspace = true\n[lints.rust]\nunused = \"allow\"",
            Some("[workspace.lints.rust]\nmissing_docs = \"deny\"")
        )
        .is_err());
    }

    #[test]
    fn finds_workspace_above() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(
            dir.path().join("Cargo.toml"),
            "[workspace]\nmembers = [\"a\"]\n[workspace.lints.rust]\nunsafe_code = \"forbid\"",
        )
        .unwrap();
        std::fs::create_dir(dir.path().join("a")).unwrap();
        let manifest = dir.path().join("a/Cargo.toml");
        std::fs::write(
            &manifest,
            "[package]\nname = \"a\"\n[lints]\nworkspace = true",
        )
        .unwrap();
        let table = read_lints(&manifest).unwrap();
        assert_eq!(table["rust"]["unsafe_code"].as_str(), Some("forbid"));
    }

    #[test]
    fn skips_workspace_that_excludes_it() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(
            dir.path().join("Cargo.toml"),
            "[workspace]\n[workspace.lints.rust]\nunsafe_code = \"forbid\"",
        )
        .unwrap();
        std::fs::create_dir_all(dir.path().join("inner/a")).unwrap();
        std::fs::write(
            dir.path().join("inner/Cargo.toml"),
            "[workspace]\nexclude = [\"a\"]",
        )
        .unwrap();
        let manifest = dir.path().join("inner/a/Cargo.toml");
        std::fs::write(
            &manifest,
            "[package]\nname = \"a\"\n[lints]\nworkspace = true",
        )
        .unwrap();
        let table = read_lints(&manifest).unwrap();
        assert_eq!(table["rust"]["unsafe_code"].as_str(), Some("forbid"));
    }

    #[test]
    fn unresolvable_is_none() {
        let dir = tempfile::tempdir().unwrap();
        let manifest = dir.path().join("Cargo.toml");
        std::fs::write(
            &manifest,
            "[package]\nname = \"a\"\n[lints]\nworkspace = true",
        )
        .unwrap();
        assert_eq!(read_lints(&manifest), None);
    }
}
