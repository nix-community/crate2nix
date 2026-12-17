pub fn compiled_for_kani() -> bool {
    cfg!(kani)
}
