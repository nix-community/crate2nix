// Stands for the dependencies that only the workspace-hack crate has: the
// builds in tests.nix must not compile it.
compile_error!("broken was built");
