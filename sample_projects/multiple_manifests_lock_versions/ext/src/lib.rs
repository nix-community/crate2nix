pub fn format(buffer: itoa::Buffer) -> String {
    bar::format(buffer)
}

#[cfg(test)]
mod tests {
    #[test]
    fn shares_itoa_with_dev_dependencies() {
        assert_eq!(devhelper::len(itoa::Buffer::new()), 1);
    }
}
