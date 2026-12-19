//! A dependency of `api_docs_lib`, with code that its build script
//! generates.
//!
//! Its own lints deny broken intra-doc links, but the docs of dependencies
//! are generated with `--cap-lints allow`: [NoSuchItem].
#![deny(rustdoc::broken_intra_doc_links)]

/// A type that `api_docs_lib` links to.
pub struct DepType;

/// Only with the feature `unified`.
#[cfg(feature = "unified")]
pub struct UnifiedItem;

include!(concat!(env!("OUT_DIR"), "/generated.rs"));
