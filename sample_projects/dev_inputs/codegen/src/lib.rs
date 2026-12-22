/// Runs in the build script of `dev_inputs`.
pub fn generated() -> &'static str {
    env!("CODEGEN_TEMPLATE")
}
