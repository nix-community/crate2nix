use std::sync::atomic::{AtomicU32, Ordering};

static CALLS: AtomicU32 = AtomicU32::new(0);

/// How often it was called in this process.
///
/// ```
/// assert_eq!(my_app::call(), 1);
/// ```
pub fn call() -> u32 {
    CALLS.fetch_add(1, Ordering::SeqCst) + 1
}

pub fn answer() -> u32 {
    my_macros::answer!()
}

#[cfg(test)]
mod tests {
    use super::*;

    // Both only succeed with a process for each test.
    #[test]
    fn first_call() {
        assert_eq!(call(), 1);
    }

    #[test]
    fn also_the_first_call() {
        assert_eq!(call(), 1);
    }

    #[test]
    fn env_of_all_targets() {
        assert_eq!(std::env::var("LEVEL").as_deref(), Ok("all"));
        // Of `test.run.integration.cli`.
        assert_eq!(std::env::var("ONLY_CLI").ok(), None);
        assert_eq!(answer(), 42);
    }

    // Skipped with `flags = [ "--skip" "slow" ]`.
    #[test]
    fn slow() {
        panic!("skipped with --skip slow");
    }
}
