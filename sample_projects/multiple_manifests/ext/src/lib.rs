pub fn greeting() -> &'static str {
    "Hello from ext!"
}

#[cfg(feature = "extra")]
pub fn extra() -> &'static str {
    opt::NAME
}

#[cfg(test)]
mod tests {
    #[test]
    fn uses_dev_dependencies() {
        assert_eq!(devonly::NAME, "devonly");
        #[cfg(unix)]
        assert_eq!(tdev::NAME, "tdev");
    }
}
