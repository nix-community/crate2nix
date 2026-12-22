use std::ffi::{c_char, CStr};

extern "C" {
    fn zlibVersion() -> *const c_char;
}

/// The version of the linked zlib.
pub fn version() -> String {
    // SAFETY: zlib returns a static, nul-terminated string.
    unsafe { CStr::from_ptr(zlibVersion()) }
        .to_string_lossy()
        .into_owned()
}
