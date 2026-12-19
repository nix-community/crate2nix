//! Utilities for calling `nix-prefetch` on packages.

use std::io::Write;
use std::process::Command;

use crate::metadata::PackageIdShortener;
use crate::resolve::{CrateDerivation, CratesIoSource, GitSource, RegistrySource, ResolvedSource};
use crate::GenerateConfig;
use anyhow::bail;
use anyhow::format_err;
use anyhow::Error;
use cargo_metadata::PackageId;
use serde::Deserialize;
use std::collections::{BTreeMap, HashMap};

/// Extracts `(name, version)` from a package ID string in either format:
/// - Old: `"name version (source)"` → split on spaces, take first two tokens
/// - New: `"source#name@version"` → split on `#`, then on `@`
///
/// Returns `None` for malformed IDs or new-format IDs without a name (e.g. `"source#version"`).
fn parse_package_id_components(repr: &str) -> Option<(String, String)> {
    if repr.contains(' ') {
        // Old format: "name version (source)" or "name version"
        let mut parts = repr.split_whitespace();
        let name = parts.next()?;
        let version = parts.next()?;
        Some((name.to_string(), version.to_string()))
    } else if let Some(fragment) = repr.split_once('#').map(|(_, f)| f) {
        // New format: "source#name@version"
        let (name, version) = fragment.split_once('@')?;
        Some((name.to_string(), version.to_string()))
    } else {
        None
    }
}

/// Whether the given package ID (in either format) refers to a git source.
fn is_git_package_id(repr: &str) -> bool {
    repr.starts_with("git+") || repr.contains(" (git+")
}

/// The keys under which the hash of a git package is stored in and looked up
/// from `crate-hashes.json`.
///
/// Cargo's package IDs for git dependencies only contain the commit if the
/// dependency is pinned with `rev = "..."`:
///
/// * `git+https://github.com/org/repo?rev=0123abc#name@1.0.0`, pinned
/// * `git+https://github.com/org/repo?branch=main#name@1.0.0`, not pinned
/// * `git+https://github.com/org/repo?tag=v1#name@1.0.0`, not pinned
/// * `git+https://github.com/org/repo#name@1.0.0`, not pinned
///
/// A hash cached under the package ID of a dependency that is not pinned goes
/// stale as soon as `cargo update` locks another commit (#439). So these are
/// stored under the legacy cargo package ID format instead, which ends with
/// the locked commit, e.g.
/// `name 1.0.0 (git+https://github.com/org/repo?branch=main#<commit>)`.
/// `tools.nix` computes the same key from `Cargo.lock`.
///
/// Returns the key to store the hash under and all keys under which an
/// existing hash for exactly this commit may be found.
fn git_cache_keys(
    package_id: &PackageId,
    crate_name: &str,
    version: &str,
    source: &GitSource,
) -> (PackageId, Vec<PackageId>) {
    let repr = &package_id.repr;
    if repr.contains(' ') {
        // Legacy format "name version (git+...#<commit>)": already contains
        // the locked commit.
        return (package_id.clone(), vec![package_id.clone()]);
    }

    let source_base = repr.split_once('#').map(|(base, _)| base).unwrap_or(repr);
    let with_commit = PackageId {
        repr: format!("{crate_name} {version} ({source_base}#{})", source.rev),
    };

    let pinned_to_rev = source_base
        .strip_prefix("git+")
        .and_then(|url| url::Url::parse(url).ok())
        .map(|url| url.query_pairs().any(|(k, _)| k == "rev"))
        .unwrap_or(false);

    // Cargo percent-encodes ref names in package IDs (`?branch=feat%2Fx`) but
    // `tools.nix` builds its keys from the `source` in `Cargo.lock`, which
    // older lock file versions write unencoded (`?branch=feat/x`). Accept
    // both spellings.
    let decoded = PackageId {
        repr: format!(
            "{crate_name} {version} ({}#{})",
            percent_decode(source_base),
            source.rev
        ),
    };

    let (key, mut lookup_keys) = if pinned_to_rev {
        // The package ID contains the commit: keep using it as the key but
        // also accept hashes stored in the legacy format.
        (package_id.clone(), vec![package_id.clone(), with_commit])
    } else {
        (with_commit.clone(), vec![with_commit])
    };
    if !lookup_keys.contains(&decoded) {
        lookup_keys.push(decoded);
    }
    (key, lookup_keys)
}

/// Decodes `%XX` escapes. Invalid escapes are kept as they are.
fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let hex = |b: u8| (b as char).to_digit(16);
            if let (Some(hi), Some(lo)) = (hex(bytes[i + 1]), hex(bytes[i + 2])) {
                out.push((hi * 16 + lo) as u8);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// The key under which the hash of the given package is stored in
/// `crate-hashes.json`.
fn cache_key(package: &CrateDerivation, id_shortener: &PackageIdShortener) -> PackageId {
    let package_id = id_shortener.lengthen_ref(&package.package_id);
    match &package.source {
        ResolvedSource::Git(git_source) => {
            git_cache_keys(
                package_id,
                &package.crate_name,
                &package.version.to_string(),
                git_source,
            )
            .0
        }
        _ => package_id.clone(),
    }
}

/// Looks up a previously prefetched hash for the given package in the
/// contents of `crate-hashes.json`.
///
/// For git sources, only a hash that was stored for the same locked commit
/// is returned.
fn cached_hash<'a>(
    old_prefetched_hashes: &'a BTreeMap<PackageId, String>,
    hashes_by_name_version: &HashMap<(String, String), &'a String>,
    package: &CrateDerivation,
    id_shortener: &PackageIdShortener,
) -> Option<&'a String> {
    let package_id = id_shortener.lengthen_ref(&package.package_id);
    match &package.source {
        ResolvedSource::Git(git_source) => {
            let (_, lookup_keys) = git_cache_keys(
                package_id,
                &package.crate_name,
                &package.version.to_string(),
                git_source,
            );
            // No (name, version) fallback: the same version of a crate can
            // be found in many commits.
            lookup_keys
                .iter()
                .find_map(|key| old_prefetched_hashes.get(key))
        }
        _ => old_prefetched_hashes.get(package_id).or_else(|| {
            // Fallback: match by (name, version) when the package ID
            // format differs between the hashes file and cargo metadata.
            hashes_by_name_version
                .get(&(package.crate_name.clone(), package.version.to_string()))
                .copied()
        }),
    }
}

/// The source is important because we need to store only hashes for which we performed
/// a prefetch.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum HashSource {
    Prefetched,
    Existing,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct HashWithSource {
    sha256: String,
    source: HashSource,
}

/// A source with all the packages that depend on it and a potentially preexisting hash.
#[derive(Debug)]
struct SourcePrefetchBundle<'a> {
    source: &'a ResolvedSource,
    packages: &'a Vec<&'a CrateDerivation>,
    hash: Option<HashWithSource>,
}

/// Uses `nix-prefetch` to get the hashes of the sources for the given packages if they come from crates.io.
///
/// Uses and updates the existing hashes in the `config.crate_hash_json` file.
pub fn prefetch(
    config: &GenerateConfig,
    from_lock_file: &HashMap<PackageId, String>,
    crate_derivations: &[CrateDerivation],
    id_shortener: &PackageIdShortener,
) -> Result<BTreeMap<PackageId, String>, Error> {
    let hashes_string: String = if config.read_crate_hashes {
        std::fs::read_to_string(&config.crate_hashes_json).unwrap_or_else(|_| "{}".to_string())
    } else {
        "{}".to_string()
    };

    let old_prefetched_hashes: BTreeMap<PackageId, String> = serde_json::from_str(&hashes_string)?;

    // Build a fallback index keyed by (name, version) so we can match hashes
    // even when the package ID format differs (old vs new cargo format).
    //
    // Git entries are left out: (name, version) does not identify a git
    // checkout, see `git_cache_keys`.
    let hashes_by_name_version: HashMap<(String, String), &String> = old_prefetched_hashes
        .iter()
        .filter(|(id, _)| !is_git_package_id(&id.repr))
        .filter_map(|(id, hash)| parse_package_id_components(&id.repr).map(|key| (key, hash)))
        .collect();

    // Hashes of prefetched sources by (long) package ID, returned to the caller.
    let mut hashes = BTreeMap::<PackageId, String>::new();
    // The new contents of `crate-hashes.json`. Only used hashes are copied over.
    let mut cache_entries = BTreeMap::<PackageId, String>::new();

    // Multiple packages might be fetched from the same source.
    //
    // Usually, a source is only used by one package but e.g. the same git source can be used
    // by multiple packages.
    let packages_by_source: HashMap<ResolvedSource, Vec<&CrateDerivation>> = {
        let mut index = HashMap::new();
        for package in crate_derivations {
            index
                .entry(package.source.without_sha256())
                .or_insert_with(Vec::new)
                .push(package);
        }
        index
    };

    // Associate prefetchable sources with existing hashes.
    let prefetchable_sources: Vec<SourcePrefetchBundle> = packages_by_source
        .iter()
        .filter(|(source, _)| source.needs_prefetch())
        .map(|(source, packages)| {
            // All the packages have the same source.
            // So is there any package for which we already know the hash?
            let hash = packages
                .iter()
                .filter_map(|p| {
                    from_lock_file
                        .get(&p.package_id)
                        .map(|hash| HashWithSource {
                            sha256: hash.clone(),
                            source: HashSource::Existing,
                        })
                        .or_else(|| {
                            cached_hash(
                                &old_prefetched_hashes,
                                &hashes_by_name_version,
                                p,
                                id_shortener,
                            )
                            .map(|hash| HashWithSource {
                                sha256: hash.clone(),
                                source: HashSource::Prefetched,
                            })
                        })
                        .or_else(|| {
                            // This happens e.g. if the sha256 comes from crate2nix.json.
                            packages
                                .iter()
                                .filter_map(|p| p.source.sha256())
                                .next()
                                .map(|hash| HashWithSource {
                                    sha256: hash.clone(),
                                    source: HashSource::Existing,
                                })
                        })
                })
                .next();

            SourcePrefetchBundle {
                source,
                packages,
                hash,
            }
        })
        .collect();

    let without_hash_num = prefetchable_sources
        .iter()
        .filter(|SourcePrefetchBundle { hash, .. }| hash.is_none())
        .count();

    let mut idx = 1;
    for SourcePrefetchBundle {
        source,
        packages,
        hash,
    } in prefetchable_sources
    {
        let (sha256, hash_source) = if let Some(HashWithSource { sha256, source }) = hash {
            (sha256.trim().to_string(), source)
        } else {
            eprintln!("Prefetching {:>4}/{}: {}", idx, without_hash_num, source);
            idx += 1;
            (source.prefetch()?, HashSource::Prefetched)
        };

        for package in packages {
            if hash_source == HashSource::Prefetched {
                hashes.insert(
                    id_shortener.lengthen_ref(&package.package_id).clone(),
                    sha256.clone(),
                );
                cache_entries.insert(cache_key(package, id_shortener), sha256.clone());
            }
        }
    }

    if cache_entries != old_prefetched_hashes {
        std::fs::write(
            &config.crate_hashes_json,
            serde_json::to_vec_pretty(&cache_entries)?,
        )
        .map_err(|e| {
            format_err!(
                "while writing hashes to {}: {}",
                config.crate_hashes_json.to_str().unwrap_or("<unknown>"),
                e
            )
        })?;
        eprintln!(
            "Wrote hashes to {}.",
            config.crate_hashes_json.to_string_lossy()
        );
    }

    Ok(hashes)
}

/// Prefetch the config.json file from all the derivation's private registries.
pub fn prefetch_registries(
    config: &GenerateConfig,
    crate_derivations: &[CrateDerivation],
) -> Result<BTreeMap<String, String>, Error> {
    let hashes_string: String = if config.read_crate_hashes {
        std::fs::read_to_string(&config.registry_hashes_json).unwrap_or_else(|_| "{}".to_string())
    } else {
        "{}".to_string()
    };

    let old_prefetched_hashes: BTreeMap<String, String> = serde_json::from_str(&hashes_string)?;

    let mut hashes = old_prefetched_hashes.clone();

    for package in crate_derivations {
        let registry =
            if let ResolvedSource::Registry(RegistrySource { ref registry, .. }) = package.source {
                registry
            } else {
                continue;
            };
        use std::collections::btree_map::Entry;
        if let Entry::Vacant(e) = hashes.entry(registry.to_string()) {
            eprintln!("Prefetching {} config", e.key());
            let out = get_command_output(
                "nix-prefetch-url",
                &[&format!(
                    "{}{}config.json",
                    e.key(),
                    if e.key().ends_with('/') { "" } else { "/" }
                )],
            )?;
            e.insert(out);
        }
    }

    if hashes != old_prefetched_hashes {
        std::fs::write(
            &config.registry_hashes_json,
            serde_json::to_vec_pretty(&hashes)?,
        )
        .map_err(|e| {
            format_err!(
                "while writing hashes to {}: {}",
                config.crate_hashes_json.to_str().unwrap_or("<unknown>"),
                e
            )
        })?;
        eprintln!(
            "Wrote hashes to {}.",
            config.registry_hashes_json.to_string_lossy()
        );
    }

    Ok(hashes)
}

fn get_command_output(cmd: &str, args: &[&str]) -> Result<String, Error> {
    let output = Command::new(cmd)
        .args(args)
        .output()
        .map_err(|e| format_err!("While spawning '{} {}': {}", cmd, args.join(" "), e))?;

    if !output.status.success() {
        std::io::stdout().write_all(&output.stdout)?;
        std::io::stderr().write_all(&output.stderr)?;
        bail!(
            "{}\n=> exited with: {}",
            cmd,
            output.status.code().unwrap_or(-1)
        );
    }

    String::from_utf8(output.stdout)
        .map(|s| s.trim().to_string())
        .map_err(|_e| format_err!("output of '{} {}' is not UTF8!", cmd, args.join(" ")))
}

/// A crate source that potentially has a prefetchable hash.
pub trait PrefetchableSource: ToString {
    /// Returns whether we actually need a prefetch. `false` if
    /// e.g. we already have the hash.
    fn needs_prefetch(&self) -> bool;
    /// Prefetches the source and returns the hash.
    fn prefetch(&self) -> Result<String, Error>;
}

impl ResolvedSource {
    fn inner_prefetchable(&self) -> Option<&dyn PrefetchableSource> {
        match self {
            ResolvedSource::CratesIo(source) => Some(source),
            ResolvedSource::Registry(source) => Some(source),
            ResolvedSource::Git(source) => Some(source),
            _ => None,
        }
    }
}

impl PrefetchableSource for ResolvedSource {
    fn needs_prefetch(&self) -> bool {
        self.inner_prefetchable()
            .map(|s| s.needs_prefetch())
            .unwrap_or(false)
    }

    fn prefetch(&self) -> Result<String, Error> {
        self.inner_prefetchable()
            .map(|s| s.prefetch())
            .unwrap_or_else(|| Err(format_err!("source does not support prefetch: {:?}", self)))
    }
}

impl PrefetchableSource for CratesIoSource {
    fn needs_prefetch(&self) -> bool {
        self.sha256.is_none()
    }

    fn prefetch(&self) -> Result<String, Error> {
        let args = &[
            &self.url(),
            "--name",
            &format!("{}-{}", self.name, self.version),
        ];
        get_command_output("nix-prefetch-url", args)
    }
}

impl PrefetchableSource for RegistrySource {
    fn needs_prefetch(&self) -> bool {
        self.sha256.is_none()
    }

    fn prefetch(&self) -> Result<String, Error> {
        // This is done in two steps, currently only implemented in
        // the generated Nix.
        unimplemented!()
    }
}

impl PrefetchableSource for GitSource {
    fn needs_prefetch(&self) -> bool {
        self.sha256.is_none()
    }

    fn prefetch(&self) -> Result<String, Error> {
        /// A struct used to contain the output returned by `nix-prefetch-git`.
        ///
        /// Additional fields are available (e.g., `name`), but we only call `nix-prefetch-git` to obtain
        /// the nix sha256 for use in calls to `pkgs.fetchgit` in generated `Cargo.nix` files so there's no
        /// reason to declare the fields here until they are needed.
        #[derive(Deserialize)]
        struct NixPrefetchGitInfo {
            sha256: String,
        }

        let mut args = vec![
            "--url",
            self.url.as_str(),
            "--fetch-submodules",
            "--rev",
            &self.rev,
        ];

        // TODO: --branch-name isn't documented in nix-prefetch-git --help
        // TODO: Consider the case when ref *isn't* a branch. You have to pass
        // that to `--rev` instead. This seems like limitation of nix-prefetch-git.
        if let Some(r#ref) = self.r#ref.as_ref() {
            args.extend_from_slice(&["--branch-name", r#ref]);
        }

        let json = get_command_output("nix-prefetch-git", &args)?;
        let prefetch_info: NixPrefetchGitInfo = serde_json::from_str(&json)?;
        Ok(prefetch_info.sha256)
    }
}

#[cfg(test)]
mod tests {
    use super::{
        cache_key, cached_hash, git_cache_keys, parse_package_id_components, percent_decode,
        prefetch,
    };
    use crate::metadata::PackageIdShortener;
    use crate::resolve::{CrateDerivation, CratesIoSource, GitSource, ResolvedSource};
    use cargo_metadata::PackageId;
    use semver::Version;
    use std::collections::{BTreeMap, HashMap};

    const OLD_COMMIT: &str = "0000000000000000000000000000000000000000";
    const NEW_COMMIT: &str = "1111111111111111111111111111111111111111";

    fn id(repr: &str) -> PackageId {
        PackageId {
            repr: repr.to_string(),
        }
    }

    fn crate_derivation(
        package_id: &str,
        name: &str,
        version: &str,
        source: ResolvedSource,
    ) -> CrateDerivation {
        CrateDerivation {
            package_id: id(package_id),
            crate_name: name.to_string(),
            edition: "2021".to_string(),
            authors: vec![],
            description: None,
            license: None,
            repository: None,
            homepage: None,
            version: Version::parse(version).unwrap(),
            links: None,
            readme: None,
            source,
            git_subdirectory: None,
            lib_crate_types: vec![],
            dependencies: vec![],
            build_dependencies: vec![],
            dev_dependencies: vec![],
            features: BTreeMap::new(),
            resolved_default_features: vec![],
            build: None,
            lib: None,
            binaries: vec![],
            test_targets: vec![],
            source_roots: vec![],
            has_lib: None,
            integration_test_names: vec![],
            examples: vec![],
            benches: vec![],
            proc_macro: false,
            is_root_or_workspace_member: false,
            lints: None,
        }
    }

    /// A package from the git repository `https://github.com/example/repo`,
    /// resolved like `ResolvedSource::git_or_local_directory` does.
    fn git_derivation(package_id: &str, name: &str, version: &str, rev: &str) -> CrateDerivation {
        let branch = package_id
            .split_once("?branch=")
            .map(|(_, rest)| rest.split('#').next().unwrap().to_string());
        crate_derivation(
            package_id,
            name,
            version,
            ResolvedSource::Git(GitSource {
                url: url::Url::parse("https://github.com/example/repo").unwrap(),
                rev: rev.to_string(),
                r#ref: branch,
                sha256: None,
            }),
        )
    }

    fn crates_io_derivation(name: &str, version: &str) -> CrateDerivation {
        crate_derivation(
            &format!("registry+https://github.com/rust-lang/crates.io-index#{name}@{version}"),
            name,
            version,
            ResolvedSource::CratesIo(CratesIoSource {
                name: name.to_string(),
                version: Version::parse(version).unwrap(),
                sha256: None,
            }),
        )
    }

    fn hashes(entries: &[(&str, &str)]) -> BTreeMap<PackageId, String> {
        entries
            .iter()
            .map(|(k, v)| (id(k), v.to_string()))
            .collect()
    }

    /// Calls `cached_hash` with the same fallback index that `prefetch` builds.
    fn lookup(old: &BTreeMap<PackageId, String>, package: &CrateDerivation) -> Option<String> {
        let by_name_version: HashMap<(String, String), &String> = old
            .iter()
            .filter(|(id, _)| !super::is_git_package_id(&id.repr))
            .filter_map(|(id, hash)| parse_package_id_components(&id.repr).map(|k| (k, hash)))
            .collect();
        cached_hash(
            old,
            &by_name_version,
            package,
            &PackageIdShortener::identity(),
        )
        .cloned()
    }

    fn git_keys(package: &CrateDerivation) -> (PackageId, Vec<PackageId>) {
        let ResolvedSource::Git(ref source) = package.source else {
            panic!("not a git source");
        };
        git_cache_keys(
            &package.package_id,
            &package.crate_name,
            &package.version.to_string(),
            source,
        )
    }

    #[test]
    fn git_cache_key_of_branch_dep_contains_commit() {
        let p = git_derivation(
            "git+https://github.com/example/repo?branch=main#mypkg@1.0.0",
            "mypkg",
            "1.0.0",
            NEW_COMMIT,
        );
        let expected = id(&format!(
            "mypkg 1.0.0 (git+https://github.com/example/repo?branch=main#{NEW_COMMIT})"
        ));
        assert_eq!(git_keys(&p), (expected.clone(), vec![expected]));
    }

    #[test]
    fn git_cache_key_of_encoded_branch_also_accepts_decoded_key() {
        // The package ID percent-encodes the branch name, Cargo.lock v3 (and
        // so tools.nix) does not.
        let p = git_derivation(
            "git+https://github.com/example/repo?branch=feat%2Fx%2By#mypkg@1.0.0",
            "mypkg",
            "1.0.0",
            NEW_COMMIT,
        );
        let encoded = id(&format!(
            "mypkg 1.0.0 (git+https://github.com/example/repo?branch=feat%2Fx%2By#{NEW_COMMIT})"
        ));
        let decoded = id(&format!(
            "mypkg 1.0.0 (git+https://github.com/example/repo?branch=feat/x+y#{NEW_COMMIT})"
        ));
        assert_eq!(git_keys(&p), (encoded.clone(), vec![encoded, decoded]));
    }

    #[test]
    fn percent_decode_keeps_invalid_escapes() {
        assert_eq!(percent_decode("a%2Fb%zz%4"), "a/b%zz%4");
        assert_eq!(percent_decode("%C3%A4ö%"), "äö%");
    }

    #[test]
    fn git_cache_key_of_single_crate_repo_contains_commit() {
        // Cargo leaves out the name if it matches the last URL path segment.
        let p = git_derivation(
            "git+https://github.com/example/repo?tag=v1#1.0.0",
            "repo",
            "1.0.0",
            NEW_COMMIT,
        );
        let expected = id(&format!(
            "repo 1.0.0 (git+https://github.com/example/repo?tag=v1#{NEW_COMMIT})"
        ));
        assert_eq!(git_keys(&p), (expected.clone(), vec![expected]));
    }

    #[test]
    fn git_cache_key_of_default_branch_dep_contains_commit() {
        let p = git_derivation(
            "git+https://github.com/example/repo#mypkg@1.0.0",
            "mypkg",
            "1.0.0",
            NEW_COMMIT,
        );
        let expected = id(&format!(
            "mypkg 1.0.0 (git+https://github.com/example/repo#{NEW_COMMIT})"
        ));
        assert_eq!(git_keys(&p), (expected.clone(), vec![expected]));
    }

    #[test]
    fn git_cache_key_of_rev_dep_is_package_id() {
        let package_id =
            format!("git+https://github.com/example/repo?rev={NEW_COMMIT}#mypkg@1.0.0");
        let p = git_derivation(&package_id, "mypkg", "1.0.0", NEW_COMMIT);
        let legacy = id(&format!(
            "mypkg 1.0.0 (git+https://github.com/example/repo?rev={NEW_COMMIT}#{NEW_COMMIT})"
        ));
        assert_eq!(
            git_keys(&p),
            (id(&package_id), vec![id(&package_id), legacy])
        );
    }

    #[test]
    fn git_cache_key_of_legacy_package_id_is_package_id() {
        let package_id =
            format!("mypkg 1.0.0 (git+https://github.com/example/repo?branch=main#{NEW_COMMIT})");
        let p = git_derivation(&package_id, "mypkg", "1.0.0", NEW_COMMIT);
        assert_eq!(git_keys(&p), (id(&package_id), vec![id(&package_id)]));
    }

    // The following `stale_*` tests are based on the tests that Ross Gardiner
    // wrote for #439 (rossng/crate2nix@6769636).

    /// A hash stored by an older crate2nix under the package ID of a branch
    /// dependency must not be reused: we do not know which commit it is for.
    #[test]
    fn stale_hash_of_branch_dep_is_not_reused() {
        let package_id = "git+https://github.com/example/repo?branch=main#mypkg@1.0.0";
        let old = hashes(&[(package_id, "stale-hash")]);
        let p = git_derivation(package_id, "mypkg", "1.0.0", NEW_COMMIT);
        assert_eq!(lookup(&old, &p), None);
    }

    #[test]
    fn stale_hash_of_branch_dep_in_single_crate_repo_is_not_reused() {
        let package_id = "git+https://github.com/example/repo?branch=main#1.0.0";
        let old = hashes(&[(package_id, "stale-hash")]);
        let p = git_derivation(package_id, "repo", "1.0.0", NEW_COMMIT);
        assert_eq!(lookup(&old, &p), None);
    }

    /// The (name, version) fallback must not match a hash for another commit.
    #[test]
    fn stale_hash_via_name_version_fallback_is_not_reused() {
        let old = hashes(&[(
            &format!("mypkg 1.0.0 (git+https://github.com/example/repo?branch=main#{OLD_COMMIT})"),
            "stale-hash",
        )]);
        for package_id in [
            "git+https://github.com/example/repo?branch=main#mypkg@1.0.0",
            "git+https://github.com/example/repo?branch=main#1.0.0",
        ] {
            let p = git_derivation(package_id, "mypkg", "1.0.0", NEW_COMMIT);
            assert_eq!(lookup(&old, &p), None, "{package_id}");
        }
    }

    /// When a tag dependency is bumped to a tag whose crate has the same
    /// version, the hash for the old tag must not be reused.
    #[test]
    fn stale_hash_of_other_tag_is_not_reused() {
        let old = hashes(&[
            (
                "git+https://github.com/example/repo?tag=v1#mypkg@1.0.0",
                "v1-hash",
            ),
            (
                &format!("mypkg 1.0.0 (git+https://github.com/example/repo?tag=v1#{OLD_COMMIT})"),
                "v1-hash",
            ),
        ]);
        let p = git_derivation(
            "git+https://github.com/example/repo?tag=v2#mypkg@1.0.0",
            "mypkg",
            "1.0.0",
            NEW_COMMIT,
        );
        assert_eq!(lookup(&old, &p), None);
    }

    #[test]
    fn hash_of_same_commit_is_reused() {
        let old = hashes(&[(
            &format!("mypkg 1.0.0 (git+https://github.com/example/repo?branch=main#{NEW_COMMIT})"),
            "good-hash",
        )]);
        let p = git_derivation(
            "git+https://github.com/example/repo?branch=main#mypkg@1.0.0",
            "mypkg",
            "1.0.0",
            NEW_COMMIT,
        );
        assert_eq!(lookup(&old, &p).as_deref(), Some("good-hash"));
    }

    #[test]
    fn hash_of_rev_dep_is_reused() {
        let package_id =
            format!("git+https://github.com/example/repo?rev={NEW_COMMIT}#mypkg@1.0.0");
        let p = git_derivation(&package_id, "mypkg", "1.0.0", NEW_COMMIT);

        let old = hashes(&[(&package_id, "good-hash")]);
        assert_eq!(lookup(&old, &p).as_deref(), Some("good-hash"));

        // As stored by crate2nix with cargo < 1.77.
        let old = hashes(&[(
            &format!(
                "mypkg 1.0.0 (git+https://github.com/example/repo?rev={NEW_COMMIT}#{NEW_COMMIT})"
            ),
            "legacy-hash",
        )]);
        assert_eq!(lookup(&old, &p).as_deref(), Some("legacy-hash"));
    }

    #[test]
    fn crates_io_hash_found_by_name_version() {
        let old = hashes(&[(
            "serde 1.0.160 (registry+https://github.com/rust-lang/crates.io-index)",
            "serde-hash",
        )]);
        let p = crates_io_derivation("serde", "1.0.160");
        assert_eq!(lookup(&old, &p).as_deref(), Some("serde-hash"));
    }

    #[test]
    fn crates_io_hash_not_taken_from_git_entry() {
        let old = hashes(&[(
            "git+https://github.com/example/serde?branch=main#serde@1.0.160",
            "git-hash",
        )]);
        let p = crates_io_derivation("serde", "1.0.160");
        assert_eq!(lookup(&old, &p), None);
    }

    #[test]
    fn cache_key_of_crates_io_dep_is_package_id() {
        let p = crates_io_derivation("serde", "1.0.160");
        assert_eq!(cache_key(&p, &PackageIdShortener::identity()), p.package_id);
    }

    /// End to end: a cached hash for the locked commit is used without
    /// prefetching and an entry in the old format is rewritten.
    #[test]
    fn prefetch_uses_and_rewrites_cache() {
        let dir = tempfile::tempdir().unwrap();
        let hashes_path = dir.path().join("crate-hashes.json");

        let branch_id = "git+https://github.com/example/repo?branch=main#mypkg@1.0.0";
        let branch_key =
            format!("mypkg 1.0.0 (git+https://github.com/example/repo?branch=main#{NEW_COMMIT})");
        let rev_id = format!("git+https://github.com/example/repo?rev={OLD_COMMIT}#other@2.0.0");
        let rev_legacy_key = format!(
            "other 2.0.0 (git+https://github.com/example/repo?rev={OLD_COMMIT}#{OLD_COMMIT})"
        );
        std::fs::write(
            &hashes_path,
            serde_json::to_vec_pretty(&hashes(&[
                (&branch_key, "branch-hash"),
                (&rev_legacy_key, "rev-hash"),
                ("unused 0.1.0 (registry+https://example.com/index)", "x"),
            ]))
            .unwrap(),
        )
        .unwrap();

        let config = crate::GenerateConfig {
            cargo_toml: vec!["Cargo.toml".into()],
            crate_hashes_json: hashes_path.clone(),
            registry_hashes_json: dir.path().join("registry-hashes.json"),
            nixpkgs_path: "<nixpkgs>".into(),
            other_metadata_options: vec![],
            output: "Cargo.nix".into(),
            use_cargo_lock_checksums: true,
            read_crate_hashes: true,
            crate_metadata: false,
            generate_json: None,
            embed_lib: true,
            crate2nix_lib_default: true,
            crate2nix_lib_path: None,
            locked: true,
        };
        let crates = [
            git_derivation(branch_id, "mypkg", "1.0.0", NEW_COMMIT),
            git_derivation(&rev_id, "other", "2.0.0", OLD_COMMIT),
        ];

        let result = prefetch(
            &config,
            &HashMap::new(),
            &crates,
            &PackageIdShortener::identity(),
        )
        .unwrap();

        assert_eq!(
            result,
            hashes(&[(branch_id, "branch-hash"), (&rev_id, "rev-hash")])
        );
        let written: BTreeMap<PackageId, String> =
            serde_json::from_str(&std::fs::read_to_string(&hashes_path).unwrap()).unwrap();
        assert_eq!(
            written,
            hashes(&[(&branch_key, "branch-hash"), (&rev_id, "rev-hash")])
        );
    }

    #[test]
    fn old_format_crates_io() {
        let id = "serde 1.0.160 (registry+https://github.com/rust-lang/crates.io-index)";
        assert_eq!(
            parse_package_id_components(id),
            Some(("serde".to_string(), "1.0.160".to_string()))
        );
    }

    #[test]
    fn old_format_git() {
        let id = "pkg-config 0.3.33 (git+https://github.com/rust-lang/pkg-config-rs?branch=main#abcdef1)";
        assert_eq!(
            parse_package_id_components(id),
            Some(("pkg-config".to_string(), "0.3.33".to_string()))
        );
    }

    #[test]
    fn new_format_with_name() {
        let id = "git+https://github.com/example/repo#pkg-config@0.3.33";
        assert_eq!(
            parse_package_id_components(id),
            Some(("pkg-config".to_string(), "0.3.33".to_string()))
        );
    }

    #[test]
    fn new_format_registry() {
        let id = "registry+https://github.com/rust-lang/crates.io-index#serde@1.0.160";
        assert_eq!(
            parse_package_id_components(id),
            Some(("serde".to_string(), "1.0.160".to_string()))
        );
    }

    #[test]
    fn new_format_without_name() {
        // "source#version" with no @ means no name — should return None
        let id = "git+https://github.com/example/repo#0.3.33";
        assert_eq!(parse_package_id_components(id), None);
    }

    #[test]
    fn old_format_short_no_source() {
        let id = "serde 1.0.160";
        assert_eq!(
            parse_package_id_components(id),
            Some(("serde".to_string(), "1.0.160".to_string()))
        );
    }

    #[test]
    fn single_token_returns_none() {
        let id = "serde";
        assert_eq!(parse_package_id_components(id), None);
    }

    #[test]
    fn new_format_version_with_build_metadata() {
        let id =
            "registry+https://github.com/rust-lang/crates.io-index#libsqlite3-sys@0.15.0+8.9.1";
        assert_eq!(
            parse_package_id_components(id),
            Some(("libsqlite3-sys".to_string(), "0.15.0+8.9.1".to_string()))
        );
    }
}
