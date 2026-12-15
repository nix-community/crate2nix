pub fn format(buffer: itoa::Buffer) -> String {
    bar::format(buffer)
}

pub fn find(haystack: &[u8]) -> Option<usize> {
    memchr::memchr(b'2', haystack)
}

#[cfg(test)]
mod tests {
    #[test]
    fn shares_itoa_with_dev_dependencies() {
        assert_eq!(devhelper::len(itoa::Buffer::new()), 1);
        assert_eq!(super::find(b"42"), Some(1));
    }
}
