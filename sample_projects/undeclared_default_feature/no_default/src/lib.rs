// This crate declares no `default` feature, so cargo never sets it, even if
// it is depended on with default features.
#[cfg(feature = "default")]
compile_error!("no_default declares no `default` feature");

pub fn name() -> &'static str {
    "no_default"
}
