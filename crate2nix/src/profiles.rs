//! Cargo profiles (`[profile.*]` in the workspace root's `Cargo.toml`).
//!
//! The profiles are resolved like cargo does, with `inherits` chains
//! followed, but without cargo's built-in default settings: every profile
//! contains only the settings that `Cargo.toml` sets for it or for a profile
//! it inherits from. The generated `Cargo.nix` knows cargo's built-in
//! defaults and adds them only with `cargoProfileDefaults = true`, so that
//! settings that `Cargo.toml` leaves unset can be left to `buildRustCrate`.

use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

use anyhow::{bail, format_err, Context, Error};

/// The settings of a profile, keyed like in `Cargo.toml` (e.g. `opt-level`).
pub type ProfileSettings = toml::Table;

/// The resolved profiles by name.
pub type Profiles = BTreeMap<String, ProfileSettings>;

/// The profiles that have no parent.
const ROOT_PROFILES: [&str; 2] = ["dev", "release"];

/// The parent of a built-in profile that is not a root profile.
fn builtin_parent(name: &str) -> Option<&'static str> {
    match name {
        "test" => Some("dev"),
        "bench" => Some("release"),
        _ => None,
    }
}

/// Reads the profiles of the workspace whose root manifest is
/// `<workspace_root>/Cargo.toml` and resolves them.
pub fn read_profiles(workspace_root: &Path) -> Result<Profiles, Error> {
    let manifest_path = workspace_root.join("Cargo.toml");
    let manifest: toml::Table = toml::from_str(
        &std::fs::read_to_string(&manifest_path)
            .with_context(|| format!("while reading {}", manifest_path.display()))?,
    )
    .with_context(|| format!("while parsing {}", manifest_path.display()))?;
    resolve_profiles(&manifest).with_context(|| {
        format!(
            "while resolving the profiles of {}",
            manifest_path.display()
        )
    })
}

/// Warns about `[profile.*]` sections in manifests other than the workspace
/// root's, which cargo ignores, too.
pub fn warn_about_ignored_profiles<'a>(
    workspace_root: &Path,
    member_manifests: impl Iterator<Item = &'a Path>,
) {
    let root_manifest = workspace_root.join("Cargo.toml");
    for manifest_path in member_manifests {
        if manifest_path == root_manifest {
            continue;
        }
        let has_profiles = std::fs::read_to_string(manifest_path)
            .ok()
            .and_then(|content| toml::from_str::<toml::Table>(&content).ok())
            .map(|manifest| manifest.contains_key("profile"))
            .unwrap_or(false);
        if has_profiles {
            eprintln!(
                "warning: profiles for the non root package will be ignored, \
                 specify profiles at the workspace root:\n\
                 package:   {}\n\
                 workspace: {}",
                manifest_path.display(),
                root_manifest.display()
            );
        }
    }
}

/// Resolves the profiles of the root manifest `manifest`.
///
/// The result contains `dev`, `release`, `test`, `bench` and every profile
/// of the manifest with the settings that the manifest sets for it, directly
/// or through `inherits` (not cargo's built-in defaults). Every profile
/// except `dev` and `release` gets `inherits` set to the root profile it is
/// derived from, which tells e.g. what `PROFILE` build scripts see.
pub fn resolve_profiles(manifest: &toml::Table) -> Result<Profiles, Error> {
    let declared: BTreeMap<String, ProfileSettings> = match manifest.get("profile") {
        None => BTreeMap::new(),
        Some(toml::Value::Table(profiles)) => profiles
            .iter()
            .map(|(name, settings)| match settings {
                toml::Value::Table(settings) => Ok((name.clone(), settings.clone())),
                _ => Err(format_err!("[profile.{}] must be a table", name)),
            })
            .collect::<Result<_, Error>>()?,
        Some(_) => bail!("[profile] must be a table"),
    };

    let names: BTreeSet<&str> = ROOT_PROFILES
        .iter()
        .copied()
        .chain(["test", "bench"])
        .chain(declared.keys().map(String::as_str))
        .collect();

    names
        .into_iter()
        .map(|name| {
            let mut visiting = Vec::new();
            resolve_profile(&declared, name, &mut visiting)
                .map(|(settings, _root)| (name.to_string(), settings))
        })
        .collect()
}

/// Returns the settings of `name` (without cargo's built-in defaults) and
/// the root profile it derives from.
fn resolve_profile(
    declared: &BTreeMap<String, ProfileSettings>,
    name: &str,
    visiting: &mut Vec<String>,
) -> Result<(ProfileSettings, String), Error> {
    if visiting.iter().any(|n| n == name) {
        bail!(
            "profile inheritance loop detected: {} -> {}",
            visiting.join(" -> "),
            name
        );
    }
    let own = declared.get(name);
    let inherits = match own.and_then(|settings| settings.get("inherits")) {
        None => None,
        Some(toml::Value::String(parent)) => Some(parent.as_str()),
        Some(_) => bail!("`inherits` of profile `{}` must be a string", name),
    };

    let (base, root) = if ROOT_PROFILES.contains(&name) {
        if inherits.is_some() {
            bail!(
                "`inherits` must not be specified in root profile `{}`",
                name
            );
        }
        (ProfileSettings::new(), name.to_string())
    } else {
        let parent = inherits.or_else(|| builtin_parent(name)).ok_or_else(|| {
            format_err!(
                "profile `{}` is missing an `inherits` directive \
                 (`inherits` is required for all profiles except `dev` or `release`)",
                name
            )
        })?;
        let is_builtin = ROOT_PROFILES.contains(&parent) || builtin_parent(parent).is_some();
        if !is_builtin && !declared.contains_key(parent) {
            bail!(
                "profile `{}` inherits from `{}`, but that profile is not defined",
                name,
                parent
            );
        }
        visiting.push(name.to_string());
        let resolved = resolve_profile(declared, parent, visiting)?;
        visiting.pop();
        resolved
    };

    let mut settings = base;
    if let Some(own) = own {
        merge_profile(&mut settings, own);
    }
    settings.remove("inherits");
    if !ROOT_PROFILES.contains(&name) {
        settings.insert("inherits".to_string(), toml::Value::String(root.clone()));
    }
    Ok((settings, root))
}

/// Merges `overlay` into `settings` like cargo merges an inheriting profile
/// into its parent: `package` and `build-override` are merged setting by
/// setting, everything else is replaced.
fn merge_profile(settings: &mut ProfileSettings, overlay: &ProfileSettings) {
    for (key, value) in overlay {
        match (key.as_str(), settings.get_mut(key), value) {
            ("package", Some(toml::Value::Table(packages)), toml::Value::Table(overlay)) => {
                for (spec, value) in overlay {
                    match (packages.get_mut(spec), value) {
                        (Some(toml::Value::Table(package)), toml::Value::Table(overlay)) => {
                            package.extend(overlay.clone())
                        }
                        _ => {
                            packages.insert(spec.clone(), value.clone());
                        }
                    }
                }
            }
            (
                "build-override",
                Some(toml::Value::Table(build_override)),
                toml::Value::Table(overlay),
            ) => build_override.extend(overlay.clone()),
            _ => {
                settings.insert(key.clone(), value.clone());
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn resolve(manifest: &str) -> Profiles {
        resolve_profiles(&toml::from_str(manifest).unwrap()).unwrap()
    }

    fn table(toml: &str) -> ProfileSettings {
        toml::from_str(toml).unwrap()
    }

    #[test]
    fn builtin_profiles() {
        let profiles = resolve("[package]\nname = \"a\"");
        assert_eq!(
            profiles.keys().collect::<Vec<_>>(),
            vec!["bench", "dev", "release", "test"]
        );
        // Only explicit settings: cargo's built-in defaults are added by
        // Cargo.nix with `cargoProfileDefaults = true`.
        assert_eq!(profiles["release"], ProfileSettings::new());
        assert_eq!(profiles["dev"], ProfileSettings::new());
        assert_eq!(profiles["test"], table("inherits = \"dev\""));
        assert_eq!(profiles["bench"], table("inherits = \"release\""));
    }

    #[test]
    fn inherits_chain() {
        let profiles = resolve(
            r#"
            [profile.release]
            debug = "line-tables-only"
            lto = "thin"
            codegen-units = 16

            [profile.release.package.image]
            opt-level = 3

            [profile.release.package."*"]
            debug = false

            [profile.release.build-override]
            opt-level = 1

            [profile.release-small]
            inherits = "release"
            opt-level = "z"
            lto = true

            [profile.release-small.package.image]
            debug = 1

            [profile.release-tiny]
            inherits = "release-small"
            panic = "abort"

            [profile.release-tiny.build-override]
            debug = 0
            "#,
        );
        let tiny = &profiles["release-tiny"];
        assert_eq!(tiny["inherits"], toml::Value::String("release".into()));
        assert_eq!(tiny["opt-level"], toml::Value::String("z".into()));
        assert_eq!(tiny["lto"], toml::Value::Boolean(true));
        assert_eq!(tiny["panic"], toml::Value::String("abort".into()));
        assert_eq!(tiny["codegen-units"], toml::Value::Integer(16));
        assert_eq!(
            tiny["debug"],
            toml::Value::String("line-tables-only".into())
        );
        assert_eq!(
            tiny["package"],
            toml::Value::Table(table(
                r#"
                image = { opt-level = 3, debug = 1 }
                "*" = { debug = false }
                "#
            ))
        );
        assert_eq!(
            tiny["build-override"],
            toml::Value::Table(table("opt-level = 1\ndebug = 0"))
        );
        // The parent is not changed by its children.
        assert_eq!(
            profiles["release"]["package"]["image"],
            toml::Value::Table(table("opt-level = 3"))
        );
        assert_eq!(profiles["bench"]["lto"], toml::Value::String("thin".into()));
    }

    #[test]
    fn test_profile_with_settings() {
        let profiles = resolve(
            r#"
            [profile.dev]
            opt-level = 1
            [profile.test]
            debug = false
            "#,
        );
        assert_eq!(
            profiles["test"],
            table("inherits = \"dev\"\nopt-level = 1\ndebug = false")
        );
        assert_eq!(profiles["dev"], table("opt-level = 1"));
    }

    #[test]
    fn errors() {
        let error = |manifest: &str| {
            resolve_profiles(&toml::from_str(manifest).unwrap())
                .unwrap_err()
                .to_string()
        };
        assert!(error("[profile.custom]\nopt-level = 1").contains("missing an `inherits`"));
        assert!(error("[profile.custom]\ninherits = \"nope\"").contains("not defined"));
        assert!(error("[profile.dev]\ninherits = \"release\"").contains("root profile"));
        assert!(
            error("[profile.a]\ninherits = \"b\"\n[profile.b]\ninherits = \"a\"").contains("loop")
        );
    }

    #[test]
    fn reads_root_manifest() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(
            dir.path().join("Cargo.toml"),
            "[workspace]\nmembers = []\n[profile.release]\nopt-level = \"s\"",
        )
        .unwrap();
        let profiles = read_profiles(dir.path()).unwrap();
        assert_eq!(
            profiles["release"]["opt-level"],
            toml::Value::String("s".into())
        );
        assert_eq!(
            profiles["bench"]["opt-level"],
            toml::Value::String("s".into())
        );
        assert!(read_profiles(&dir.path().join("missing")).is_err());
    }
}
