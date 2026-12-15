fn main() {
    let formatted = ext::format(itoa::Buffer::new());
    println!("ws: {} {:?}", formatted, ext::find(formatted.as_bytes()));
}
