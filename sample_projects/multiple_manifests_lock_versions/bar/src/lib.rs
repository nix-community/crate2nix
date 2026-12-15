pub fn format(mut buffer: itoa::Buffer) -> String {
    buffer.format(42u8).to_string()
}
