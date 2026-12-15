//! Indexing cargo metadata.

use std::collections::{BTreeMap, HashMap, HashSet};

use anyhow::format_err;
use anyhow::{Error, Result};
use cargo_metadata::Node;
use cargo_metadata::Package;
use cargo_metadata::PackageId;
use cargo_metadata::{DepKindInfo, DependencyKind, Metadata, NodeDep};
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
    /// A manifest that resolves a workspace member of another manifest as a
    /// dependency, e.g. `ws` with `ext` as a path dependency, comes before
    /// that other manifest (see [`consumers_first`]). Each package then gets
    /// the node of the first manifest that resolves it, so the normal
    /// dependencies of `ext` and of everything it depends on come from one
    /// resolve: the first one that depends on `ext`. Their features are those
    /// of all manifests.
    ///
    /// Cargo resolves the dev-dependencies of `ext` only in its own
    /// workspace, so they are added from there, see [`add_member_dependencies`].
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
        let workspaces: Vec<Workspace> = {
            let order = consumers_first(&workspaces);
            let mut workspaces: Vec<Option<Workspace>> = workspaces.into_iter().map(Some).collect();
            order
                .into_iter()
                .map(|index| workspaces[index].take().unwrap())
                .collect()
        };

        let mut workspace_members = Vec::new();
        let mut package_ids = HashSet::new();
        let mut packages = Vec::new();
        // The index in `nodes` of each package's node.
        let mut node_index: HashMap<PackageId, usize> = HashMap::new();
        let mut nodes: Vec<Node> = Vec::new();
        // The index in `workspaces` of the workspace of each node in `nodes`.
        let mut node_workspace: Vec<usize> = Vec::new();
        // The members whose node is from a workspace that depends on them, with
        // their node in their own workspace and its index.
        let mut consumed_members: Vec<(Node, usize)> = Vec::new();

        for (workspace_index, workspace) in workspaces.iter().enumerate() {
            let members: HashSet<&PackageId> = workspace.members.iter().collect();
            workspace_members.extend(workspace.members.iter().cloned());
            packages.extend(
                workspace
                    .packages
                    .iter()
                    .filter(|p| package_ids.insert(p.id.clone()))
                    .cloned(),
            );
            // A package resolved in several workspaces gets the features of
            // all of them, as `resolvedDefaultFeatures` are what
            // featureUnification = "metadata" and JSON mode build with.
            for node in &workspace.nodes {
                match node_index.get(&node.id) {
                    Some(&index) => {
                        if members.contains(&node.id)
                            && !workspaces[node_workspace[index]].members.contains(&node.id)
                            && !consumed_members.iter().any(|(n, _)| n.id == node.id)
                        {
                            consumed_members.push((node.clone(), workspace_index));
                        }
                        let features = &mut nodes[index].features;
                        for feature in &node.features {
                            if !features.contains(feature) {
                                features.push(feature.clone());
                            }
                        }
                        features.sort();
                    }
                    None => {
                        node_index.insert(node.id.clone(), nodes.len());
                        nodes.push(node.clone());
                        node_workspace.push(workspace_index);
                    }
                }
            }
        }

        let packages_by_id: HashMap<&PackageId, &Package> =
            packages.iter().map(|p| (&p.id, p)).collect();
        for (member_node, workspace_index) in &consumed_members {
            add_member_dependencies(
                &mut nodes,
                &node_index,
                &node_workspace,
                &workspaces[*workspace_index],
                *workspace_index,
                member_node,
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
            nodes,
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

/// Adds to the node of `member`, a workspace member whose node is from a
/// workspace that depends on it (the consumer), the dependencies of its node
/// `member_node` in its own workspace, `workspace` at `workspace_index`, that
/// the consumer's resolve lacks:
///
/// * Its dev-dependencies, as cargo resolves them only in the member's own
///   workspace.
/// * Its normal and build dependencies on packages that the consumer's node
///   doesn't depend on at all: optional dependencies that only the member's
///   resolve enables, e.g. with its default features, which are part of the
///   merged features.
///
/// The packages that only these dependencies bring in, e.g. a dev-dependency
/// and its own dependencies, use the version that the consumer's resolve
/// uses for the member, if it is semver-compatible and satisfies their
/// requirement, as cargo would use only one version of it. Otherwise they keep
/// the version of the member's own resolve.
///
/// Warns if the member's normal dependencies have other versions in the
/// consumer's resolve than in its own.
fn add_member_dependencies(
    nodes: &mut [Node],
    node_index: &HashMap<PackageId, usize>,
    node_workspace: &[usize],
    workspace: &Workspace,
    workspace_index: usize,
    member_node: &Node,
    packages_by_id: &HashMap<&PackageId, &Package>,
) {
    let member_index = node_index[&member_node.id];
    let package = |id: &PackageId| packages_by_id.get(id).copied();
    let Some(member) = package(&member_node.id) else {
        return;
    };

    // The packages that the member is built with: the closure of its node.
    let consumer_closure: Vec<&Package> = {
        let mut seen: HashSet<&PackageId> = HashSet::new();
        let mut queue = vec![&nodes[member_index].id];
        while let Some(id) = queue.pop() {
            if seen.insert(id) {
                if let Some(&index) = node_index.get(id) {
                    queue.extend(nodes[index].deps.iter().map(|dep| &dep.pkg));
                }
            }
        }
        seen.into_iter().filter_map(package).collect()
    };
    // The package of `consumer_closure` to use instead of `id` as a
    // dependency of `dependent`, if any.
    let remap = |dependent: &Package, id: &PackageId| -> Option<PackageId> {
        let resolved = package(id)?;
        if consumer_closure.iter().any(|p| &p.id == id) {
            return None;
        }
        let reqs: Vec<&semver::VersionReq> = dependent
            .dependencies
            .iter()
            .filter(|d| resolved.name == d.name && d.req.matches(&resolved.version))
            .map(|d| &d.req)
            .collect();
        if reqs.is_empty() {
            return None;
        }
        consumer_closure
            .iter()
            .find(|candidate| {
                semver_compatible(candidate, resolved)
                    && reqs.iter().all(|req| req.matches(&candidate.version))
            })
            .map(|candidate| candidate.id.clone())
    };

    let mut differing = Vec::new();
    // The packages that the added dependencies bring in.
    let mut added: Vec<PackageId> = Vec::new();
    for member_dep in &member_node.deps {
        let Some(dep_package) = package(&member_dep.pkg) else {
            continue;
        };
        let node = &nodes[member_index];
        let same_name = node
            .deps
            .iter()
            .find(|dep| package(&dep.pkg).is_some_and(|p| p.name == dep_package.name));
        let is_normal = member_dep
            .dep_kinds
            .iter()
            .any(|kind| kind.kind != DependencyKind::Development);
        if is_normal {
            if let Some(dep) = same_name {
                if dep.pkg != member_dep.pkg {
                    if let Some(consumers) = package(&dep.pkg) {
                        differing.push(format!(
                            "{} {} (its own Cargo.lock: {})",
                            dep_package.name, consumers.version, dep_package.version
                        ));
                    }
                }
            } else {
                // Not in the consumer's resolve at all, e.g. an optional
                // dependency that only the member's resolve enables.
                let mut dep = member_dep.clone();
                if let Some(id) = remap(member, &dep.pkg) {
                    dep.pkg = id;
                }
                added.push(dep.pkg.clone());
                push_dep(&mut nodes[member_index], dep);
                continue;
            }
        }

        let dev_kinds: Vec<DepKindInfo> = member_dep
            .dep_kinds
            .iter()
            .filter(|kind| kind.kind == DependencyKind::Development)
            .cloned()
            .collect();
        if dev_kinds.is_empty() {
            continue;
        }
        // The kinds only matter for the fidelity of the node:
        // `ResolvedDependencies` matches the packages in `deps` by name,
        // version and source.
        let node = &mut nodes[member_index];
        let existing = node
            .deps
            .iter()
            .position(|dep| {
                dep.pkg == member_dep.pkg
                    || package(&dep.pkg).is_some_and(|p| semver_compatible(p, dep_package))
            })
            // A dependency with the same name but another package, e.g. from
            // a source that only one workspace `[patch]`es: the consumer's
            // package wins, and there is never a second candidate for the
            // name.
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
                if let Some(id) = remap(member, &dep.pkg) {
                    dep.pkg = id;
                }
                added.push(dep.pkg.clone());
                push_dep(node, dep);
            }
        }
    }

    if !differing.is_empty() {
        eprintln!(
            "WARNING: {} {} is a workspace member in {} and a dependency of another manifest, \
             whose Cargo.lock it is built with: {}.",
            member.name,
            member.version,
            workspace.workspace_root,
            differing.join(", ")
        );
    }

    // The packages that only the member's own workspace resolves, which the
    // added dependencies bring in, use the consumer's versions where they can.
    // Not those that the member's own workspace uses without them, e.g. for
    // another member.
    let native: HashSet<PackageId> = {
        let mut seen = HashSet::new();
        let mut queue: Vec<PackageId> = workspace
            .members
            .iter()
            .filter(|id| {
                node_index
                    .get(*id)
                    .is_some_and(|&i| node_workspace[i] == workspace_index)
            })
            .cloned()
            .collect();
        while let Some(id) = queue.pop() {
            if let Some(&index) = node_index.get(&id) {
                if node_workspace[index] == workspace_index && !seen.contains(&id) {
                    queue.extend(nodes[index].deps.iter().map(|dep| dep.pkg.clone()));
                }
            }
            seen.insert(id);
        }
        seen
    };
    let mut seen: HashSet<PackageId> = HashSet::new();
    while let Some(id) = added.pop() {
        let Some(&index) = node_index.get(&id) else {
            continue;
        };
        if node_workspace[index] != workspace_index
            || native.contains(&id)
            || !seen.insert(id.clone())
        {
            continue;
        }
        let Some(dependent) = package(&id) else {
            continue;
        };
        let mut remapped = nodes[index].clone();
        for dep in remapped.deps.iter_mut() {
            match remap(dependent, &dep.pkg) {
                Some(new_id) => {
                    remapped.dependencies.retain(|d| d != &dep.pkg);
                    if !remapped.dependencies.contains(&new_id) {
                        remapped.dependencies.push(new_id.clone());
                    }
                    dep.pkg = new_id;
                }
                None => added.push(dep.pkg.clone()),
            }
        }
        nodes[index] = remapped;
    }
}

fn push_dep(node: &mut Node, dep: NodeDep) {
    if !node.dependencies.contains(&dep.pkg) {
        node.dependencies.push(dep.pkg.clone());
    }
    node.deps.push(dep);
}

/// Whether `a` and `b` are semver-compatible versions of the same package
/// from the same source, of which cargo uses only one in a resolve.
fn semver_compatible(a: &Package, b: &Package) -> bool {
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
    /// `shared`, a member of neither, gets the node of `ws`.
    #[test]
    fn merge_adds_the_dependencies_of_members_to_the_consumers_node() {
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
            dep("itoa", &itoa_ws, &["Normal", "Development"]),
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
            assert!(node(&shared).deps.is_empty(), "{}", order);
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
