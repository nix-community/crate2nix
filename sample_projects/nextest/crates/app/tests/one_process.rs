// `engine = "libtest"`: the tests wait for each other, in one process.
use std::sync::{Barrier, LazyLock};

static BOTH: LazyLock<Barrier> = LazyLock::new(|| Barrier::new(2));

#[test]
fn one() {
    BOTH.wait();
}

#[test]
fn two() {
    BOTH.wait();
}
