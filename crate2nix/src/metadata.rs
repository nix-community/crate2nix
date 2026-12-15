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
    /// Merges the metadatas of several manifests.
    ///
    /// The invariants:
    ///
    /// * A manifest that resolves a workspace member of another manifest as a
    ///   dependency, e.g. `ws` with `ext` as a path dependency, is merged
    ///   before that other manifest (see [`consumers_first`]). Otherwise the
    ///   given order is kept.
    /// * Each package gets the node of the first manifest that resolves it,
    ///   so `ext` gets the dependencies and versions of `ws`'s resolve, and
    ///   so do the crates it depends on, unless a manifest merged before `ws`
    ///   resolves them too.
    /// * Its features are those of all manifests, as `resolvedDefaultFeatures`
    ///   are what featureUnification = "metadata" and JSON mode build with.
    /// * The dependencies of later nodes of the package on packages that the
    ///   first node lacks are added to it (see [`add_missing_deps`]): e.g.
    ///   `ext`'s dev-dependencies, which cargo only resolves in `ext`'s own
    ///   workspace, or optional dependencies that only the features of
    ///   another manifest enable.
    pub fn merge(metadatas: Vec<Metadata>) -> Result<MergedMetadata> {
        assert!(!metadatas.is_empty());
        // Take workspace_root from the first metadata (primary workspace).
        let workspace_root = metadatas.first().map(|m| m.workspace_root.to_string());

        let mut workspaces = Vec::new();
        for metadata in metadatas.into_iter() {
            let resolve = metadata
                .resolve
                .ok_or_else(|| format_err!("no resolve in metadata"))?;
            if let Some(root) = &resolve.root {
                if metadata.workspace_members != vec![root.clone()] {
                    // Usually, cargo metadata also puts the root into workspace_members.
                    // Therefore, I only saw this warning in unit tests.
                    eprintln!("WARNING: root missing from workspace_members.");
                }
            }
            workspaces.push(Workspace {
                members: metadata.workspace_members,
                packages: metadata.packages,
                nodes: resolve.nodes,
                workspace_root: metadata.workspace_root.to_string(),
            });
        }
        let order = consumers_first(&workspaces);
        let mut workspaces: Vec<Option<Workspace>> = workspaces.into_iter().map(Some).collect();
        let workspaces: Vec<Workspace> = order
            .into_iter()
            .map(|index| workspaces[index].take().unwrap())
            .collect();

        let mut workspace_members = Vec::new();
        let mut package_ids = HashSet::new();
        let mut packages = Vec::new();
        let mut graph = Graph::default();
        // The nodes of packages that an earlier workspace resolved already.
        let mut later_nodes: Vec<(&Node, usize)> = Vec::new();
        for (workspace_index, workspace) in workspaces.iter().enumerate() {
            workspace_members.extend(workspace.members.iter().cloned());
            packages.extend(
                workspace
                    .packages
                    .iter()
                    .filter(|p| package_ids.insert(p.id.clone()))
                    .cloned(),
            );
            for node in &workspace.nodes {
                match graph.index.get(&node.id) {
                    Some(&index) => {
                        let features = &mut graph.nodes[index].features;
                        for feature in &node.features {
                            if !features.contains(feature) {
                                features.push(feature.clone());
                            }
                        }
                        features.sort();
                        later_nodes.push((node, workspace_index));
                    }
                    None => graph.push(node.clone(), workspace_index),
                }
            }
        }

        let packages_by_id: HashMap<&PackageId, &Package> =
            packages.iter().map(|p| (&p.id, p)).collect();
        for (later, workspace_index) in later_nodes {
            let workspace = &workspaces[workspace_index];
            if workspace.members.contains(&later.id) {
                warn_about_other_versions(&graph, later, workspace, &packages_by_id);
            }
            add_missing_deps(
                &mut graph,
                later,
                workspace,
                workspace_index,
                &packages_by_id,
            );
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
            nodes: graph.nodes,
            workspace_root,
        })
    }
}

/// The metadata of one manifest.
struct Workspace {
    members: Vec<PackageId>,
    packages: Vec<Package>,
    nodes: Vec<Node>,
    workspace_root: String,
}

/// The merged nodes, with the index of the workspace each one is from.
#[derive(Default)]
struct Graph {
    nodes: Vec<Node>,
    workspaces: Vec<usize>,
    index: HashMap<PackageId, usize>,
}

impl Graph {
    fn push(&mut self, node: Node, workspace_index: usize) {
        self.index.insert(node.id.clone(), self.nodes.len());
        self.nodes.push(node);
        self.workspaces.push(workspace_index);
    }

    fn node(&self, id: &PackageId) -> Option<&Node> {
        self.index.get(id).map(|&index| &self.nodes[index])
    }

    fn node_mut(&mut self, id: &PackageId) -> &mut Node {
        &mut self.nodes[self.index[id]]
    }

    fn workspace(&self, id: &PackageId) -> Option<usize> {
        self.index.get(id).map(|&index| self.workspaces[index])
    }

    /// The packages that `id` depends on, transitively, `id` included, in
    /// breadth-first order (nearer dependencies first), following only the
    /// dependencies of the packages for which `follow` holds.
    fn closure(&self, id: &PackageId, follow: impl Fn(&PackageId) -> bool) -> Vec<PackageId> {
        let mut closure = vec![id.clone()];
        let mut seen: HashSet<PackageId> = closure.iter().cloned().collect();
        let mut next = 0;
        while let Some(id) = closure.get(next).cloned() {
            next += 1;
            if !follow(&id) {
                continue;
            }
            for dep in self.node(&id).into_iter().flat_map(|node| &node.deps) {
                if seen.insert(dep.pkg.clone()) {
                    closure.push(dep.pkg.clone());
                }
            }
        }
        closure
    }
}

/// The order in which to merge the workspaces, as indices: a workspace that
/// resolves a member of another workspace as a dependency (a consumer of it)
/// comes before that workspace. Otherwise, and in cycles, the given order
/// is kept.
fn consumers_first(workspaces: &[Workspace]) -> Vec<usize> {
    let resolved: Vec<HashSet<&PackageId>> = workspaces
        .iter()
        .map(|w| w.nodes.iter().map(|n| &n.id).collect())
        .collect();
    // Whether workspace `a` must come before workspace `b`.
    let before = |a: usize, b: usize| {
        a != b
            && workspaces[b].members.iter().any(|member| {
                resolved[a].contains(member) && !workspaces[a].members.contains(member)
            })
    };
    let mut order = Vec::new();
    let mut remaining: Vec<usize> = (0..workspaces.len()).collect();
    while !remaining.is_empty() {
        let next = remaining
            .iter()
            .position(|&b| !remaining.iter().any(|&a| before(a, b)))
            // A cycle: keep the given order.
            .unwrap_or(0);
        order.push(remaining.remove(next));
    }
    order
}

/// Adds to the merged node of a package the dependencies of `later`, its node
/// in a later workspace, on packages that the merged node lacks.
///
/// E.g. `ext`'s node from `ws`'s resolve lacks `ext`'s dev-dependencies, and
/// `memchr`'s node from `ws`'s resolve lacks `log`, which only a feature that
/// `ext` enables brings in. A dependency counts as present if the merged node
/// has one with the same (extern) name, or on a semver-compatible version of
/// the package, also from another source, e.g. `[patch]`ed in only one
/// workspace: the merged node's package wins. So there is only one candidate
/// for each dependency, also for a requirement that spans semver-compatible
/// versions, e.g. `">=0.1.5, <2"`, resolved to `0.1.5` and `1.6.1`.
///
/// The added dependencies, and the packages that only they bring in from the
/// later workspace, are then remapped to the versions of the merged node's
/// closure where they can be (see [`remap_brought_in`]).
fn add_missing_deps(
    graph: &mut Graph,
    later: &Node,
    workspace: &Workspace,
    workspace_index: usize,
    packages_by_id: &HashMap<&PackageId, &Package>,
) {
    let package = |id: &PackageId| packages_by_id.get(id).copied();
    let node = graph.node(&later.id).expect("merged node");
    let present: Vec<&Package> = node
        .deps
        .iter()
        .filter_map(|dep| package(&dep.pkg))
        .collect();
    let missing: Vec<NodeDep> = later
        .deps
        .iter()
        .filter(|dep| !node.deps.iter().any(|present| present.name == dep.name))
        .filter(|dep| {
            package(&dep.pkg).is_some_and(|p| {
                !present
                    .iter()
                    .any(|q| p.name == q.name && same_version_bucket(&p.version, &q.version))
            })
        })
        .cloned()
        .collect();
    if missing.is_empty() {
        return;
    }
    let versions = graph.closure(&later.id, |_| true);
    let node = graph.node_mut(&later.id);
    for dep in missing {
        node.dependencies.push(dep.pkg.clone());
        node.deps.push(dep);
    }
    remap_brought_in(
        graph,
        &later.id,
        &versions,
        workspace,
        workspace_index,
        packages_by_id,
    );
}

/// Remaps the dependencies of `id`, and of the packages from the later
/// workspace at `workspace_index` that they bring in, to the nearest package
/// of `versions` with the same name and source, if it is semver-compatible
/// and meets the requirements of the dependent: cargo would use only one of
/// them in one resolve, and e.g. `ext`'s tests pass an `itoa::Buffer` of
/// `ws`'s version to a dev-dependency. If it doesn't meet them, or is from
/// another source, e.g. `[patch]`ed, crate2nix warns.
///
/// `versions` is the closure of `id` in the merged graph before the
/// dependencies were added, nearest first, so those are left as they are.
/// So are packages from another source, e.g. `[patch]`ed ones, and the
/// packages that the later workspace uses for its own members, whose nodes
/// are from it: e.g. the dependencies of `ext2`, another member of `ext`'s
/// workspace that no other manifest depends on, keep `ext/Cargo.lock`'s
/// versions.
fn remap_brought_in(
    graph: &mut Graph,
    id: &PackageId,
    versions: &[PackageId],
    workspace: &Workspace,
    workspace_index: usize,
    packages_by_id: &HashMap<&PackageId, &Package>,
) {
    let from_workspace = |graph: &Graph, p: &PackageId| graph.workspace(p) == Some(workspace_index);
    let own: HashSet<PackageId> = workspace
        .members
        .iter()
        .filter(|member| from_workspace(graph, member))
        .flat_map(|member| graph.closure(member, |p| from_workspace(graph, p)))
        .collect();
    let versions: Vec<&Package> = versions
        .iter()
        .filter_map(|v| packages_by_id.get(v).copied())
        .collect();

    let mut queue = vec![id.clone()];
    let mut next = 0;
    while let Some(dependent_id) = queue.get(next).cloned() {
        next += 1;
        let Some(dependent) = packages_by_id.get(&dependent_id) else {
            continue;
        };
        let node = graph.node_mut(&dependent_id);
        for dep in node.deps.iter_mut() {
            let Some(resolved) = packages_by_id.get(&dep.pkg) else {
                continue;
            };
            let Some(other) = versions.iter().find(|v| semver_compatible(v, resolved)) else {
                if let Some(other) = versions.iter().find(|v| {
                    v.name == resolved.name && same_version_bucket(&v.version, &resolved.version)
                }) {
                    eprintln!(
                        "WARNING: {} {} depends on {} {}, as {} {} is from another source.",
                        dependent.name,
                        dependent.version,
                        resolved.name,
                        resolved.version,
                        other.name,
                        other.version,
                    );
                }
                continue;
            };
            if other.id == resolved.id {
                continue;
            }
            let reqs: Vec<_> = dependent
                .dependencies
                .iter()
                .filter(|d| resolved.name == d.name && d.req.matches(&resolved.version))
                .collect();
            if !reqs.is_empty() && reqs.iter().all(|d| d.req.matches(&other.version)) {
                dep.pkg = other.id.clone();
            } else {
                eprintln!(
                    "WARNING: {} {} depends on {} {}, as {} doesn't meet its requirements.",
                    dependent.name,
                    dependent.version,
                    resolved.name,
                    resolved.version,
                    other.version,
                );
            }
        }
        node.dependencies = node
            .deps
            .iter()
            .map(|dep| dep.pkg.clone())
            .unique()
            .collect();
        let deps: Vec<PackageId> = node.dependencies.clone();
        for dep in deps {
            if from_workspace(graph, &dep) && !own.contains(&dep) && !queue.contains(&dep) {
                queue.push(dep);
            }
        }
    }
}

/// Warns if a member that an earlier workspace depends on, and which gets its
/// node, has other versions of its dependencies there than in `later`, its
/// node in its own workspace.
fn warn_about_other_versions(
    graph: &Graph,
    later: &Node,
    workspace: &Workspace,
    packages_by_id: &HashMap<&PackageId, &Package>,
) {
    let packages = |node: &Node| -> Vec<&Package> {
        node.deps
            .iter()
            .filter_map(|dep| packages_by_id.get(&dep.pkg).copied())
            .collect()
    };
    let used = packages(graph.node(&later.id).expect("merged node"));
    let differing: Vec<String> = packages(later)
        .into_iter()
        .filter_map(|own| {
            let used = used.iter().find(|p| {
                p.name == own.name
                    && p.id != own.id
                    && same_version_bucket(&p.version, &own.version)
            })?;
            Some(format!(
                "{} {} (its own Cargo.lock: {})",
                own.name, used.version, own.version
            ))
        })
        .collect();
    if let (false, Some(member)) = (differing.is_empty(), packages_by_id.get(&later.id)) {
        eprintln!(
            "WARNING: {} {} is a workspace member in {} and a dependency of another manifest, \
             whose Cargo.lock it is built with: {}.",
            member.name,
            member.version,
            workspace.workspace_root,
            differing.join(", ")
        );
    }
}

/// Whether `a` and `b` are semver-compatible versions of the same package
/// from the same source, of which cargo uses only one in a resolve.
fn semver_compatible(a: &Package, b: &Package) -> bool {
    a.name == b.name && a.source == b.source && same_version_bucket(&a.version, &b.version)
}

/// Whether `a` and `b` are semver-compatible: the same major version, or minor
/// version for 0.x, or patch version for 0.0.x.
fn same_version_bucket(a: &semver::Version, b: &semver::Version) -> bool {
    a.major == b.major
        && (a.major > 0 || a.minor == b.minor)
        && (a.major > 0 || a.minor > 0 || a.patch == b.patch)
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

    fn depend_on(dependent: &mut Package, dependency: &Package, req: &str) {
        let mut dep = crate::test::dependency_from_package(dependency);
        dep.req = semver::VersionReq::parse(req).unwrap();
        dependent.dependencies.push(dep);
    }

    /// `ext` is a path dependency of `ws` and its own workspace. In both
    /// orders, `ws` is merged first, and `ext` gets:
    ///
    /// * the normal dependencies of `ws`'s resolve: the version of `itoa`
    ///   that `ws/Cargo.lock` locks, and the optional `opt`, which only `ws`
    ///   enables;
    /// * the optional `opt2`, which only its own resolve enables;
    /// * the dev-dependencies of its own resolve, a target-specific one too;
    ///   `itoa`, also a dev-dependency, stays the version of `ws`. The
    ///   dev-dependency `devhelper` uses `ws`'s `itoa` too, while `pinned`,
    ///   which requires `=1.0.11`, keeps its own;
    /// * the features of both.
    ///
    /// `shared`, a member of neither, gets the node of `ws`, and its
    /// dependency `devonly` from `ext`'s resolve, e.g. an optional dependency
    /// that a feature only `ext` enables brings in.
    #[test]
    fn merge_adds_later_dependencies_to_the_first_node() {
        let package = |name: &str, version: &str| crate::test::package(name, version);
        let (ws, ext, opt, opt2, shared) = (
            package("ws", "0.1.0"),
            package("ext", "0.1.0"),
            package("opt", "0.1.0"),
            package("opt2", "0.1.0"),
            package("shared", "0.1.0"),
        );
        let (itoa_ws, itoa_ext) = (package("itoa", "1.0.10"), package("itoa", "1.0.11"));
        let (devonly, tdev) = (package("devonly", "0.1.0"), package("tdev", "0.1.0"));
        let (mut devhelper, mut pinned) =
            (package("devhelper", "0.1.0"), package("pinned", "0.1.0"));
        depend_on(&mut devhelper, &itoa_ext, "1");
        depend_on(&mut pinned, &itoa_ext, "=1.0.11");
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
            &[
                &ext, &shared, &itoa_ext, &devonly, &tdev, &opt2, &devhelper, &pinned,
            ],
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
                        node_dep("opt2", &opt2, normal.clone()),
                        node_dep(
                            "tdev",
                            &tdev,
                            serde_json::json!([{ "kind": "dev", "target": "cfg(unix)" }]),
                        ),
                        node_dep("devhelper", &devhelper, dev.clone()),
                        node_dep("pinned", &pinned, dev.clone()),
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
                node(&opt2, vec![], &[]),
                node(
                    &devhelper,
                    vec![node_dep("itoa", &itoa_ext, normal.clone())],
                    &[],
                ),
                node(
                    &pinned,
                    vec![node_dep("itoa", &itoa_ext, normal.clone())],
                    &[],
                ),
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
        let dep = |name: &str, package: &Package, kinds: &[&str]| {
            (
                name.to_string(),
                package.id.repr.clone(),
                kinds.iter().map(|k| k.to_string()).collect::<Vec<_>>(),
            )
        };
        let expected_ext_deps = vec![
            dep("itoa", &itoa_ws, &["Normal"]),
            dep("opt", &opt, &["Normal"]),
            dep("devonly", &devonly, &["Development"]),
            dep("opt2", &opt2, &["Normal"]),
            dep("tdev", &tdev, &["Development cfg(unix)"]),
            dep("devhelper", &devhelper, &["Development"]),
            dep("pinned", &pinned, &["Development"]),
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
                [&itoa_ws, &opt, &devonly, &opt2, &tdev, &devhelper, &pinned].map(|p| p.id.clone()),
                "{}",
                order
            );
            let features: Vec<String> = ext_node.features.iter().map(|f| f.to_string()).collect();
            assert_eq!(features, ["default", "extra"], "{}", order);

            assert_eq!(
                deps(&node(&devhelper)),
                [dep("itoa", &itoa_ws, &["Normal"])],
                "{}",
                order
            );
            assert_eq!(
                node(&devhelper).dependencies,
                std::slice::from_ref(&itoa_ws.id),
                "{}",
                order
            );
            assert_eq!(
                deps(&node(&pinned)),
                [dep("itoa", &itoa_ext, &["Normal"])],
                "{}",
                order
            );
            assert_eq!(
                deps(&node(&shared)),
                [dep("devonly", &devonly, &["Normal"])],
                "{}",
                order
            );
            assert_eq!(
                merged.workspace_members,
                [ws.id.clone(), ext.id.clone()],
                "{}",
                order
            );
        }

        for package in [
            ws, ext, opt, opt2, shared, itoa_ws, itoa_ext, devonly, tdev, devhelper, pinned,
        ] {
            package.close().unwrap();
        }
    }

    /// `router` requires `bytestring = ">=0.1.5, <2"`, which `u` resolves to
    /// `0.1.5` and `w` to `1.6.1`: it keeps the first one, as a second one
    /// would be ambiguous for `ResolvedDependencies`.
    #[test]
    fn merge_adds_no_second_package_for_a_dependency() {
        let package = |name: &str, version: &str| crate::test::package(name, version);
        let (u, w, mut router) = (
            package("u", "0.1.0"),
            package("w", "0.1.0"),
            package("router", "0.5.2"),
        );
        let (old, new) = (
            package("bytestring", "0.1.5"),
            package("bytestring", "1.6.1"),
        );
        depend_on(&mut router, &old, ">=0.1.5, <2");
        let normal = serde_json::json!([{ "kind": null, "target": null }]);
        let workspace = |member: &Package, bytestring: &Package| {
            metadata(
                &[member],
                &[member, &router, bytestring],
                vec![
                    node(
                        member,
                        vec![node_dep("router", &router, normal.clone())],
                        &[],
                    ),
                    node(
                        &router,
                        vec![node_dep("bytestring", bytestring, normal.clone())],
                        &[],
                    ),
                    node(bytestring, vec![], &[]),
                ],
            )
        };
        for (metadatas, first) in [
            (vec![workspace(&u, &old), workspace(&w, &new)], &old),
            (vec![workspace(&w, &new), workspace(&u, &old)], &new),
        ] {
            let merged = MergedMetadata::merge(metadatas).unwrap();
            let router_node = merged.nodes.iter().find(|n| n.id == router.id).unwrap();
            let deps: Vec<&PackageId> = router_node.deps.iter().map(|dep| &dep.pkg).collect();
            assert_eq!(deps, [&first.id]);
            assert_eq!(router_node.dependencies, std::slice::from_ref(&first.id));
        }
        for package in [u, w, router, old, new] {
            package.close().unwrap();
        }
    }

    /// A workspace that resolves a member of another one as a dependency comes
    /// first; otherwise, and in a cycle, the given order is kept.
    #[test]
    fn consumers_come_first() {
        let workspace = |members: &[&str], resolved: &[&str]| Workspace {
            members: members
                .iter()
                .map(|m| PackageId {
                    repr: m.to_string(),
                })
                .collect(),
            packages: vec![],
            nodes: members
                .iter()
                .chain(resolved)
                .map(|id| crate::test::node(id))
                .collect(),
            workspace_root: String::new(),
        };
        // `c` depends on `b`'s member, `b` on `a`'s; `d` is unrelated.
        let workspaces = [
            workspace(&["a"], &[]),
            workspace(&["d"], &[]),
            workspace(&["b"], &["a"]),
            workspace(&["c"], &["b", "a"]),
        ];
        assert_eq!(consumers_first(&workspaces), [1, 3, 2, 0]);
        // `x` and `y` depend on each other's members.
        let workspaces = [
            workspace(&["x"], &["y"]),
            workspace(&["y"], &["x"]),
            workspace(&["z"], &["y"]),
        ];
        assert_eq!(consumers_first(&workspaces), [2, 0, 1]);
    }
}
