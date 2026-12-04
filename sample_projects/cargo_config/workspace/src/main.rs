#![allow(unexpected_cfgs)]

fn main() {
    println!(
        "from_build={} outer_unix={} inner_unix={} windows_only={} quoted={} \
         plain={} forced={} kept={} relative={} outer={} build_rs={} debug_assertions={}",
        cfg!(from_build),
        cfg!(outer_unix),
        cfg!(inner_unix),
        cfg!(windows_only),
        cfg!(quoted = "va$l"),
        option_env!("PLAIN_VAR").unwrap_or("unset"),
        option_env!("FORCED_VAR").unwrap_or("unset"),
        option_env!("KEPT_VAR").unwrap_or("unset"),
        option_env!("RELATIVE_VAR").unwrap_or("unset"),
        option_env!("OUTER_VAR").unwrap_or("unset"),
        env!("BUILD_RS"),
        cfg!(debug_assertions),
    );
}
