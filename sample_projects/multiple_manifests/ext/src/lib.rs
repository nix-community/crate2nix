pub fn greeting() -> &'static str {
    "Hello from ext!"
}

#[cfg(feature = "extra")]
pub fn extra() -> &'static str {
    opt::NAME
}

#[cfg(feature = "extra2")]
pub fn extra2() -> &'static str {
    opt2::NAME
}

#[cfg(test)]
mod tests {
    #[test]
    fn uses_dev_dependencies() {
        assert_eq!(devonly::NAME, "devonly");
        #[cfg(unix)]
        assert_eq!(tdev::NAME, "tdev");
        assert_eq!(super::extra2(), "opt2");
    }
}
