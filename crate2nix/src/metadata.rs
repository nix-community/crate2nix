//! Indexing cargo metadata.

use std::collections::{BTreeMap, HashMap, HashSet};

use anyhow::format_err;
use anyhow::{Error, Result};
use cargo_metadata::Node;
use cargo_metadata::Package;
use cargo_metadata::PackageId;
use cargo_metadata::{DepKindInfo, DependencyKind, FeatureName, Metadata, NodeDep};
use itertools::Itertools;
use serde::Deserialize;
use serde::Serialize;

/// The merged metadata of potentially multiple sources.
///
/// Metadata: Package Metadata from Cargo.lock files.
///
/// Why "merged" metadata: crate2nix can be used to generate
/// builds for multiple projects without combining them into a
/// workspace.
#[derive(Debug)]
pub struct MergedMetadata {
    workspace_members: Vec<PackageId>,
    pub(crate) packages: Vec<Package>,
    root: Option<PackageId>,
    nodes: Vec<Node>,
    /// The workspace root directory (from the first metadata).
    pub workspace_root: Option<String>,
}

impl MergedMetadata {
    pub fn merge(metadatas: Vec<Metadata>) -> Result<MergedMetadata> {
        assert!(!metadatas.is_empty());
        let mut workspace_members = Vec::new();
        let mut package_ids = HashSet::new();
        let mut packages = Vec::new();
        // The nodes of each package, in the order of first appearance.
        let mut node_index: HashMap<PackageId, usize> = HashMap::new();
        let mut resolved: Vec<ResolvedNodes> = Vec::new();
        // Take workspace_root from the first metadata (primary workspace).
        let workspace_root = metadatas.first().map(|m| m.workspace_root.to_string());

        for metadata in metadatas.into_iter() {
            let resolve = metadata
                .resolve
                .ok_or_else(|| format_err!("no resolve in metadata"))?;
            if let Some(root) = resolve.root {
                if metadata.workspace_members != vec![root.clone()] {
                    // Usually, cargo metadata also puts the root into workspace_members.
                    // Therefore, I only saw this warning in unit tests.
                    eprintln!("WARNING: root missing from workspace_members.");
                }
            }
            let members: HashSet<PackageId> = metadata.workspace_members.iter().cloned().collect();
            workspace_members.extend(metadata.workspace_members);
            packages.extend(
                metadata
                    .packages
                    .into_iter()
                    .filter(|p| package_ids.insert(p.id.clone())),
            );
            for node in resolve.nodes {
                let is_member = members.contains(&node.id);
                let index = *node_index.entry(node.id.clone()).or_insert_with(|| {
                    resolved.push(ResolvedNodes::default());
                    resolved.len() - 1
                });
                resolved[index].add(node, is_member);
            }
        }

        let packages_by_id: HashMap<&PackageId, &Package> =
            packages.iter().map(|p| (&p.id, p)).collect();
        let nodes = resolved
            .into_iter()
            .map(|nodes| nodes.merge(&packages_by_id))
            .collect();

        let root = if workspace_members.len() <= 1 {
            workspace_members.first().cloned()
        } else {
            None
        };

        Ok(MergedMetadata {
            packages,
            root,
            workspace_members: workspace_members.into_iter().unique().collect(),
            nodes,
            workspace_root,
        })
    }
}

/// The resolve nodes of one package in the merged metadatas.
#[derive(Default)]
struct ResolvedNodes {
    /// The node of the first metadata in which the package is not a
    /// workspace member, e.g. of a workspace that has it as a path
    /// dependency.
    consumer: Option<Node>,
    /// The node of the first metadata in which the package is a workspace
    /// member, the only one with its dev-dependencies.
    member: Option<Node>,
    /// The features of all nodes.
    features: Vec<FeatureName>,
    /// The number of nodes.
    count: usize,
}

impl ResolvedNodes {
    fn add(&mut self, node: Node, is_member: bool) {
        self.count += 1;
        for feature in &node.features {
            if !self.features.contains(feature) {
                self.features.push(feature.clone());
            }
        }
        let slot = if is_member {
            &mut self.member
        } else {
            &mut self.consumer
        };
        if slot.is_none() {
            *slot = Some(node);
        }
    }

    /// The merged node of the package:
    ///
    /// * Its features are those of all workspaces, as `resolvedDefaultFeatures`
    ///   are what featureUnification = "metadata" and JSON mode build with.
    /// * Its normal and build dependencies are those of the first workspace
    ///   that consumes it, if any, or else of its own. There is only one
    ///   derivation of the package, and the consumer needs its versions and
    ///   the optional dependencies that its features enable. The package
    ///   compiles with them, as cargo resolved them for its requirements.
    /// * Its dev-dependencies are those of its own workspace, where its tests
    ///   run, as cargo doesn't resolve them in a consumer.
    fn merge(self, packages_by_id: &HashMap<&PackageId, &Package>) -> Node {
        let ResolvedNodes {
            consumer,
            member,
            features,
            count,
        } = self;
        let mut node = match (consumer, member) {
            (Some(mut consumer), Some(member)) => {
                add_dev_dependencies(&mut consumer, &member, packages_by_id);
                consumer
            }
            (Some(node), None) | (None, Some(node)) => node,
            (None, None) => unreachable!("a package without nodes"),
        };
        node.features = features;
        if count > 1 {
            node.features.sort();
        }
        node
    }
}

/// Adds the dev-dependencies of `member`, the node of a package in its own
/// workspace, to `node`, its node in a workspace that consumes it.
///
/// A dev-dependency that `node` already has, or a version of it that is
/// semver-compatible and from the same source, only gets the dev kinds: cargo
/// would also resolve both to one package, and two candidates would be
/// ambiguous for `ResolvedDependencies`.
fn add_dev_dependencies(
    node: &mut Node,
    member: &Node,
    packages_by_id: &HashMap<&PackageId, &Package>,
) {
    for member_dep in &member.deps {
        let dev_kinds: Vec<DepKindInfo> = member_dep
            .dep_kinds
            .iter()
            .filter(|kind| kind.kind == DependencyKind::Development)
            .cloned()
            .collect();
        if dev_kinds.is_empty() {
            continue;
        }

        let existing = node
            .deps
            .iter()
            .position(|dep| {
                dep.pkg == member_dep.pkg
                    || same_semver_compatible_package(packages_by_id, &dep.pkg, &member_dep.pkg)
            })
            .or_else(|| node.deps.iter().position(|dep| dep.name == member_dep.name));
        match existing {
            Some(index) => {
                let dep = &mut node.deps[index];
                for kind in dev_kinds {
                    if !dep.dep_kinds.contains(&kind) {
                        dep.dep_kinds.push(kind);
                    }
                }
            }
            None => {
                let mut dep = member_dep.clone();
                dep.dep_kinds = dev_kinds;
                if !node.dependencies.contains(&dep.pkg) {
                    node.dependencies.push(dep.pkg.clone());
                }
                node.deps.push(dep);
            }
        }
    }
}

/// Whether `a` and `b` are semver-compatible versions of the same package
/// from the same source, of which cargo uses only one in a resolve.
fn same_semver_compatible_package(
    packages_by_id: &HashMap<&PackageId, &Package>,
    a: &PackageId,
    b: &PackageId,
) -> bool {
    let (Some(a), Some(b)) = (packages_by_id.get(a), packages_by_id.get(b)) else {
        return false;
    };
    let (va, vb) = (&a.version, &b.version);
    a.name == b.name
        && a.source == b.source
        && va.major == vb.major
        && (va.major > 0 || va.minor == vb.minor)
        && (va.major > 0 || va.minor > 0 || va.patch == vb.patch)
}

/// The metadata with maps indexed by {{PackageId}} instead of flat lists.
#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct IndexedMetadata {
    pub root: Option<PackageId>,
    pub workspace_members: Vec<PackageId>,
    pub pkgs_by_id: BTreeMap<PackageId, Package>,
    pub nodes_by_id: BTreeMap<PackageId, Node>,
    pub id_shortener: PackageIdShortener,
    /// The workspace root directory path.
    pub workspace_root: Option<String>,
}

impl IndexedMetadata {
    pub fn new_from(metadata: Metadata) -> Result<IndexedMetadata, Error> {
        let merged = MergedMetadata::merge(vec![metadata])?;
        Self::new_from_merged(&merged)
    }

    pub fn new_from_merged(
        MergedMetadata {
            root,
            workspace_members,
            packages,
            nodes,
            workspace_root,
        }: &MergedMetadata,
    ) -> Result<IndexedMetadata, Error> {
        let id_shortener = PackageIdShortener::new(packages.iter());

        let pkgs_by_id: BTreeMap<PackageId, Package> = packages
            .iter()
            .map(|pkg| {
                (
                    id_shortener.shorten(&pkg.id),
                    id_shortener.shorten_in_package(pkg),
                )
            })
            .collect();

        let nodes_by_id: BTreeMap<PackageId, Node> = nodes
            .iter()
            .map(|node| {
                (
                    id_shortener.shorten(&node.id),
                    id_shortener.shorten_in_node(node),
                )
            })
            .collect();

        Ok(IndexedMetadata {
            root: root.as_ref().map(|id| id_shortener.shorten(id)),
            workspace_members: workspace_members
                .iter()
                .map(|id| id_shortener.shorten(id))
                .collect(),
            pkgs_by_id,
            nodes_by_id,
            id_shortener,
            workspace_root: workspace_root.clone(),
        })
    }

    #[cfg(test)]
    pub fn root_package(&self) -> Option<&Package> {
        let root = self.root.as_ref()?;
        self.pkgs_by_id.get(root)
    }
}

/// "Shortens" package IDs to potentially remove local paths from
/// the IDs. The local paths can make the build file generation
/// depend on the local systems path.
#[derive(Debug, Deserialize, Serialize, Clone)]
pub struct PackageIdShortener {
    substitution: HashMap<PackageId, PackageId>,
    reverse: HashMap<PackageId, PackageId>,
}

impl PackageIdShortener {
    /// Returns a substitution map for shorter package IDs. It falls back to the next
    /// longer option if it is not unique. The options in order:
    ///
    /// * Just the crate name.
    /// * The crate name and the version.
    ///
    /// If the shortening substitution wasn't successful, the package_id is not contained in
    /// the returned map.
    #[allow(clippy::needless_lifetimes)]
    fn new<'a>(all_packages: impl Iterator<Item = &'a Package>) -> PackageIdShortener {
        let mut substitution = HashMap::new();
        let mut reverse = HashMap::new();

        for (_crate_name, group) in &all_packages
            .sorted_by_key(|p| &p.name)
            .group_by(|p| p.name.clone())
        {
            let packages: Vec<_> = group.collect();

            enum UniqueComponent {
                Name,
                NameVersion,
                PackageId,
            }

            let unique_component = if packages.len() == 1 {
                UniqueComponent::Name
            } else if packages.iter().map(|p| &p.version).unique().count() == packages.len() {
                UniqueComponent::NameVersion
            } else {
                eprintln!(
                    "Using same version of crate from different sources: {:#?}",
                    packages.iter().map(|p| &p.id.repr).collect::<Vec<_>>()
                );
                UniqueComponent::PackageId
            };

            for p in &packages {
                let substitute = match unique_component {
                    UniqueComponent::Name => Some(p.name.to_string()),
                    UniqueComponent::NameVersion => Some(format!("{} {}", p.name, p.version)),
                    UniqueComponent::PackageId => None,
                };
                if let Some(repr) = substitute {
                    substitution.insert(p.id.clone(), PackageId { repr: repr.clone() });
                    reverse.insert(PackageId { repr }, p.id.clone());
                }
            }
        }

        PackageIdShortener {
            substitution,
            reverse,
        }
    }

    /// A shortener that leaves all package IDs unchanged.
    #[cfg(test)]
    pub fn identity() -> PackageIdShortener {
        PackageIdShortener {
            substitution: HashMap::new(),
            reverse: HashMap::new(),
        }
    }

    pub fn lengthen_ref<'a>(&'a self, package_id: &'a PackageId) -> &'a PackageId {
        self.reverse.get(package_id).unwrap_or(package_id)
    }

    pub fn shorten_ref<'a>(&'a self, package_id: &'a PackageId) -> &'a PackageId {
        self.substitution.get(package_id).unwrap_or(package_id)
    }

    pub fn shorten(&self, package_id: &PackageId) -> PackageId {
        self.substitution
            .get(package_id)
            .cloned()
            .unwrap_or_else(|| package_id.clone())
    }

    pub fn shorten_owned(&self, package_id: PackageId) -> PackageId {
        self.substitution
            .get(&package_id)
            .cloned()
            .unwrap_or(package_id)
    }

    fn shorten_in_package(&self, package: &Package) -> Package {
        let mut p = package.clone();
        p.id = self.shorten(&package.id);
        p
    }

    fn shorten_in_node(&self, node: &Node) -> Node {
        let mut n = node.clone();
        n.id = self.shorten_owned(n.id);
        n.dependencies = n
            .dependencies
            .into_iter()
            .map(|id| self.shorten_owned(id))
            .collect();
        n.deps = n
            .deps
            .iter()
            .map(|dep| self.shorten_in_node_dep(dep))
            .collect();
        n
    }

    fn shorten_in_node_dep(&self, nod_dep: &NodeDep) -> NodeDep {
        let mut n = nod_dep.clone();
        n.pkg = self.shorten_owned(n.pkg);
        n
    }
}

#[cfg(test)]
mod merge_tests {
    use super::*;
    use crate::test::MetadataEnv;
    use cargo_metadata::FeatureName;

    #[test]
    fn merge_unions_features_of_packages_in_several_workspaces() {
        let mut env = MetadataEnv::default();
        env.add_package_and_node("shared")
            .update_node(|node| node.features = vec![FeatureName::new("a".to_string())]);
        let first = env.metadata();
        let mut second = first.clone();
        second.resolve.as_mut().unwrap().nodes[0].features = vec![
            FeatureName::new("b".to_string()),
            FeatureName::new("a".to_string()),
        ];

        let merged = MergedMetadata::merge(vec![first, second]).unwrap();

        assert_eq!(merged.nodes.len(), 1);
        let features: Vec<String> = merged.nodes[0]
            .features
            .iter()
            .map(|feature| feature.to_string())
            .collect();
        assert_eq!(features, ["a", "b"]);
        env.close();
    }

    fn node_dep(name: &str, package: &Package, kinds: serde_json::Value) -> NodeDep {
        let mut dep = crate::test::node_dep(name, &package.id);
        dep.dep_kinds = serde_json::from_value(kinds).unwrap();
        dep
    }

    fn metadata(members: &[&Package], packages: &[&Package], nodes: Vec<Node>) -> Metadata {
        let mut metadata = crate::test::empty_metadata();
        metadata.workspace_members = members.iter().map(|p| p.id.clone()).collect();
        metadata.packages = packages.iter().map(|&p| p.clone()).collect();
        let mut resolve = crate::test::empty_resolve();
        resolve.root = members.first().map(|p| p.id.clone());
        resolve.nodes = nodes;
        metadata.resolve = Some(resolve);
        metadata
    }

    fn node(package: &Package, deps: Vec<NodeDep>, features: &[&str]) -> Node {
        let mut node = crate::test::node_with_deps(&package.id.repr, deps);
        node.features = features
            .iter()
            .map(|f| FeatureName::new(f.to_string()))
            .collect();
        node
    }

    /// `ext` is a path dependency of `ws` and its own workspace. In both
    /// orders, it gets:
    ///
    /// * the normal dependencies of `ws`'s resolve: the version of `itoa`
    ///   that `ws/Cargo.lock` locks, and the optional `opt`, which only `ws`
    ///   enables;
    /// * the dev-dependencies of its own resolve, a target-specific one too;
    ///   `itoa`, also a dev-dependency, stays the version of `ws`;
    /// * the features of both.
    ///
    /// `shared`, a member of neither, gets the node of the first workspace.
    #[test]
    fn merge_adds_the_dev_dependencies_of_members_to_the_consumers_node() {
        let package = |name: &str, version: &str| crate::test::package(name, version);
        let (ws, ext, opt, shared) = (
            package("ws", "0.1.0"),
            package("ext", "0.1.0"),
            package("opt", "0.1.0"),
            package("shared", "0.1.0"),
        );
        let (itoa_ws, itoa_ext) = (package("itoa", "1.0.10"), package("itoa", "1.0.11"));
        let (devonly, tdev) = (package("devonly", "0.1.0"), package("tdev", "0.1.0"));
        let normal = serde_json::json!([{ "kind": null, "target": null }]);
        let dev = serde_json::json!([{ "kind": "dev", "target": null }]);

        let ws_metadata = metadata(
            &[&ws],
            &[&ws, &ext, &opt, &shared, &itoa_ws],
            vec![
                node(
                    &ws,
                    vec![
                        node_dep("ext", &ext, normal.clone()),
                        node_dep("itoa", &itoa_ws, normal.clone()),
                    ],
                    &[],
                ),
                node(
                    &ext,
                    vec![
                        node_dep("itoa", &itoa_ws, normal.clone()),
                        node_dep("opt", &opt, normal.clone()),
                    ],
                    &["extra"],
                ),
                node(&opt, vec![], &[]),
                node(&shared, vec![], &[]),
                node(&itoa_ws, vec![], &[]),
            ],
        );
        let ext_metadata = metadata(
            &[&ext],
            &[&ext, &shared, &itoa_ext, &devonly, &tdev],
            vec![
                node(
                    &ext,
                    vec![
                        node_dep("devonly", &devonly, dev.clone()),
                        node_dep(
                            "itoa",
                            &itoa_ext,
                            serde_json::json!([
                                { "kind": null, "target": null },
                                { "kind": "dev", "target": null },
                            ]),
                        ),
                        node_dep(
                            "tdev",
                            &tdev,
                            serde_json::json!([{ "kind": "dev", "target": "cfg(unix)" }]),
                        ),
                    ],
                    &["default"],
                ),
                node(
                    &shared,
                    vec![node_dep("devonly", &devonly, normal.clone())],
                    &[],
                ),
                node(&itoa_ext, vec![], &[]),
                node(&devonly, vec![], &[]),
                node(&tdev, vec![], &[]),
            ],
        );

        let deps = |node: &Node| -> Vec<(String, String, Vec<String>)> {
            node.deps
                .iter()
                .map(|dep| {
                    (
                        dep.name.clone(),
                        dep.pkg.repr.clone(),
                        dep.dep_kinds
                            .iter()
                            .map(|kind| match &kind.target {
                                Some(target) => format!("{:?} {}", kind.kind, target),
                                None => format!("{:?}", kind.kind),
                            })
                            .collect(),
                    )
                })
                .collect()
        };
        let expected_ext_deps = vec![
            (
                "itoa".to_string(),
                itoa_ws.id.repr.clone(),
                vec!["Normal".to_string(), "Development".to_string()],
            ),
            (
                "opt".to_string(),
                opt.id.repr.clone(),
                vec!["Normal".to_string()],
            ),
            (
                "devonly".to_string(),
                devonly.id.repr.clone(),
                vec!["Development".to_string()],
            ),
            (
                "tdev".to_string(),
                tdev.id.repr.clone(),
                vec!["Development cfg(unix)".to_string()],
            ),
        ];

        for (metadatas, order) in [
            (vec![ws_metadata.clone(), ext_metadata.clone()], "ws, ext"),
            (vec![ext_metadata.clone(), ws_metadata.clone()], "ext, ws"),
        ] {
            let merged = MergedMetadata::merge(metadatas).unwrap();
            let node = |package: &Package| {
                merged
                    .nodes
                    .iter()
                    .find(|node| node.id == package.id)
                    .unwrap()
                    .clone()
            };

            let ext_node = node(&ext);
            assert_eq!(deps(&ext_node), expected_ext_deps, "{}", order);
            assert_eq!(
                ext_node.dependencies,
                [&itoa_ws, &opt, &devonly, &tdev].map(|p| p.id.clone()),
                "{}",
                order
            );
            let features: Vec<String> = ext_node.features.iter().map(|f| f.to_string()).collect();
            assert_eq!(features, ["default", "extra"], "{}", order);

            let shared_deps: Vec<String> = node(&shared)
                .deps
                .iter()
                .map(|dep| dep.name.clone())
                .collect();
            let expected_shared_deps: &[&str] = if order == "ws, ext" {
                &[]
            } else {
                &["devonly"]
            };
            assert_eq!(shared_deps, expected_shared_deps, "{}", order);
        }

        for package in [ws, ext, opt, shared, itoa_ws, itoa_ext, devonly, tdev] {
            package.close().unwrap();
        }
    }
}
