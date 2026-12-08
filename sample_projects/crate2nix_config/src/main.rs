fn main() {
    println!(
        "c2n_local: lib={} bin={}; c2n_root: lib={} bin={}; env={}; extra={};",
        crate2nix_config_lib::local(),
        cfg!(c2n_local),
        crate2nix_config_lib::root(),
        cfg!(c2n_root),
        crate2nix_config_lib::env(),
        cfg!(feature = "extra"),
    );
}
