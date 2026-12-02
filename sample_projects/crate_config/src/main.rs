fn main() {
    println!(
        "crate_config_all: lib={} bin={}; crate_config_root: lib={} bin={};",
        crate_config_lib::all(),
        cfg!(crate_config_all),
        crate_config_lib::root(),
        cfg!(crate_config_root),
    );
}
