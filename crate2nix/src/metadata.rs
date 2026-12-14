//! Indexing cargo metadata.

use std::collections::{BTreeMap, HashMap, HashSet};

use anyhow::format_err;
use anyhow::{Error, Result};
use cargo_metadata::Node;
use cargo_metadata::Package;
use cargo_metadata::PackageId;
use cargo_metadata::{Metadata, NodeDep};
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
        // The index in `nodes` of each package's node.
        let mut node_index: HashMap<PackageId, usize> = HashMap::new();
        let mut nodes: Vec<Node> = Vec::new();
        // The packages whose node in `nodes` is from a metadata in which they
        // are a workspace member.
        let mut member_nodes: HashSet<PackageId> = HashSet::new();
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
            // A package resolved in several workspaces gets the features of
            // all of them, as `resolvedDefaultFeatures` are what
            // featureUnification = "metadata" and JSON mode build with.
            //
            // Its dependencies are those of the first workspace in which it
            // is a member, or else of the first one that resolves it: cargo
            // resolves the dev-dependencies of a package only in its own
            // workspace, where its tests run, and they would be missing if
            // it was a path dependency of an earlier workspace.
            for mut node in resolve.nodes {
                let is_member = members.contains(&node.id);
                match node_index.get(&node.id) {
                    Some(&index) => {
                        if is_member && member_nodes.insert(node.id.clone()) {
                            std::mem::swap(&mut nodes[index], &mut node);
                        }
                        let features = &mut nodes[index].features;
                        for feature in node.features {
                            if !features.contains(&feature) {
                                features.push(feature);
                            }
                        }
                        features.sort();
                    }
                    None => {
                        if is_member {
                            member_nodes.insert(node.id.clone());
                        }
                        node_index.insert(node.id.clone(), nodes.len());
                        nodes.push(node);
                    }
                }
            }
        }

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

    /// `ext` and `shared` are resolved in both workspaces, with an extra
    /// dependency in `ext`'s. `ext`, a member of its own workspace only, gets
    /// the dependencies of its node there in both orders and the features
    /// of both; `shared`, a member of neither, gets those of the first.
    #[test]
    fn merge_takes_the_nodes_of_members_from_their_workspace() {
        let feature = |name: &str| FeatureName::new(name.to_string());
        let dep_names =
            |node: &Node| -> Vec<String> { node.deps.iter().map(|dep| dep.name.clone()).collect() };

        let mut env = MetadataEnv::default();
        env.add_package_and_node("ws").make_root();
        env.add_package_and_node("ext")
            .update_node(|node| node.features = vec![feature("in_ws")]);
        env.add_package_and_node("shared");
        let ws = env.metadata();

        let mut ext = ws.clone();
        let package = |name: &str| {
            ws.packages
                .iter()
                .find(|p| p.name == name)
                .unwrap()
                .id
                .clone()
        };
        ext.workspace_members = vec![package("ext")];
        let resolve = ext.resolve.as_mut().unwrap();
        resolve.root = Some(package("ext"));
        resolve.nodes.retain(|node| node.id != package("ws"));
        for node in resolve.nodes.iter_mut() {
            node.features = vec![feature("in_ext")];
            node.deps
                .push(crate::test::node_dep("in_ext", &package("shared")));
        }

        for (metadatas, order) in [
            (vec![ws.clone(), ext.clone()], "ws, ext"),
            (vec![ext.clone(), ws.clone()], "ext, ws"),
        ] {
            let merged = MergedMetadata::merge(metadatas).unwrap();
            let node = |name: &str| {
                merged
                    .nodes
                    .iter()
                    .find(|node| node.id == package(name))
                    .unwrap()
            };
            assert_eq!(dep_names(node("ext")), ["in_ext"], "{}", order);
            let features: Vec<String> =
                node("ext").features.iter().map(|f| f.to_string()).collect();
            assert_eq!(features, ["in_ext", "in_ws"], "{}", order);
            let shared_deps: &[&str] = if order == "ws, ext" { &[] } else { &["in_ext"] };
            assert_eq!(dep_names(node("shared")), shared_deps, "{}", order);
        }
        env.close();
    }
}
