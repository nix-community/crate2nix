fn main() {
    println!(
        "Hello from override_cargo_lock: {}",
        nix_base32::to_nix_base32(&[0xde, 0xad, 0xbe, 0xef])
    );
}
