pub fn len(mut buffer: itoa::Buffer) -> usize {
    buffer.format(7u8).len()
}
