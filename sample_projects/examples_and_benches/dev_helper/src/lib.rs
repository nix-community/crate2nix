/// Only a dev-dependency of `examples_and_benches`: available to its
/// examples and benchmarks, not to its library.
pub fn greeting() -> &'static str {
    "hello from dev_helper"
}
