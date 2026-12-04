#!/usr/bin/env bash
#
# Regenerates build files and runs tests on them.
# Please use this to validate your pull requests!
#

set -Eeuo pipefail

top="$(dirname "$0")"
top="$(cd "$top"; pwd)"

if [ -z "${IN_CRATE2NIX_SHELL:-}" ] || [ "${IN_NIX_SHELL:-}" = "impure" ]; then
  export CACHIX
  CACHIX="$(which cachix 2>/dev/null || echo "")"
  echo -e "\e[1m=== Entering $top/shell.nix\e[0m" >&2
  # NIX_USER_CONF_FILES: cachix-action registers its post-build-hook there,
  # so CI pushes what is built here to the cache.
  exec nix-shell --keep CACHIX --keep NIX_USER_CONF_FILES \
    --pure "$top/shell.nix" --run "$(printf "%q " "$0" "$@")"
fi

echo -e "\e[1m=== Parsing opts for $top/run_tests.sh\e[0m" >&2
options=$(getopt -o '' --long offline,build-test-nixpkgs:,no-cargo-build  -- "$@") || {
    echo "" >&2
    echo "Available options:" >&2
    echo "   --offline            Enable offline friendly operations with out substituters" >&2
    echo "   --build-test-nixpkgs Path to nixpkgs used for the build tests." >&2
    echo "   --no-cargo-build     Skip local cargo build." >&2
    exit 1
}
eval set -- "$options"
NIX_OPTIONS=( --option log-lines 100 --show-trace )
REGENERATE_OPTIONS=()
NIX_TESTS_OPTIONS=( --out-link ./target/nix-result )
NO_CARGO_BUILD=""
while true; do
    case "$1" in
    --no-cargo-build)
        REGENERATE_OPTIONS+=( --no-cargo-build )
        NO_CARGO_BUILD="1"
        ;;
    --offline)
        NIX_OPTIONS+=( --option substitute false )
        REGENERATE_OPTIONS+=( --offline )
        CACHIX=""
        ;;
    --build-test-nixpkgs)
        shift
        NIX_TESTS_OPTIONS+=( --arg buildTestNixpkgs "$1" )
        ;;
    --)
        shift
        break
        ;;
    esac
    shift
done

# Add other files when we adopt nixpkgs-fmt for them.
cd "$top"
echo -e "\e[1m=== Reformatting nix code\e[0m" >&2
# Not crate2nix/Cargo.nix: generated, formatted like nixfmt (see below).
./nixpkgs-fmt.sh \
    $(ls ./{,nix/}{,*/}*.nix | grep -v "^./crate2nix/Cargo.nix$") \
    ./crate2nix/templates/nix/crate2nix/tests/*.nix \
    ./sample_projects/*/[[:lower:]]*.nix
# The files that are part of the generated Cargo.nix follow nixfmt (RFC 166),
# like the generated files.
./nixfmt.sh ./crate2nix/templates/nix/crate2nix/*.nix
cd "$top"/crate2nix
echo "=== Reformatting rust code" >&2
../cargo.sh fmt

cd "$top"/crate2nix
echo -e "\e[1m=== Running cargo clippy\e[0m" >&2
if [ -z "${NO_CARGO_BUILD}" ]; then
    ../cargo.sh clippy || {
        echo "==================" >&2
        echo "$top/cargo.sh clippy: FAILED" >&2
        exit 2
    }
else
    echo "Skipping because of --no-cargo-build"
fi

../regenerate_cargo_nix.sh "${REGENERATE_OPTIONS[@]}" || {
    echo "==================" >&2
    echo "$top/regenerate_cargo_nix.sh ${REGENERATE_OPTIONS[*]}: FAILED" >&2
    exit 3
}

echo -e "\e[1m=== Checking that the generated files are formatted with nixfmt\e[0m" >&2
../nixfmt.sh --check $(git -C "$top" ls-files --full-name "*Cargo.nix" | grep -v "^nix/build-rust-crate/vendored/" | sed "s|^|$top/|") || {
    echo "==================" >&2
    echo "Generated files are not formatted with nixfmt, fix crate2nix/templates." >&2
    exit 7
}

echo -e "\e[1m=== Running cargo test\e[0m" >&2
if [ -z "${NO_CARGO_BUILD}" ]; then
    ../cargo.sh test || {
        echo "==================" >&2
        echo "$top/cargo.sh test: FAILED" >&2
        exit 4
    }
else
    echo "Skipping because of --no-cargo-build"
fi

cd "$top"
echo -e "\e[1m=== Running 'nix flake check' (= Running Integration Tests)\e[0m" >&2
rm -rf target/nix-result*
nix flake check -L "${NIX_OPTIONS[@]}" || {
    echo "==================" >&2
    echo "cd $top" >&2
    echo "nix flake check -L \\" >&2
    echo "  ${NIX_OPTIONS[*]}" >&2
    echo "=> FAILED" >&2
    exit 5
}

echo -e "\e[1m=== Checking for uncomitted changes\e[0m" >&2
if test -n "$(git status --porcelain)"; then
    echo ""
    git --no-pager diff HEAD
    echo ""
    git --no-pager diff --stat HEAD
    echo ""
    git status --porcelain
    echo ""
    echo "!!! repository has uncomitted changes" >&2
    echo "Otherwise, things look good :)"
    exit 6
fi

# Crude hack: check if we have the right to push to the cache
cd "$top"
if test -n "${CACHIX:-}" && test -r ~/.config/cachix/cachix.dhall &&\
 grep -q '"eigenvalue"' ~/.config/cachix/cachix.dhall; then
    echo -e "\e[1m=== Pushing artifacts to eigenvalue.cachix.org \e[0m" >&2
    # we filter for "rust_" to exclude some things that are in the
    # nixos cache anyways
    nix-store -q -R --include-outputs "$(nix-store -q -d target/nix-result* | grep -v crates.io)" |\
     grep -e "-rust_" |\
     $CACHIX push eigenvalue
fi

echo -e "\e[1m=== SUCCESS (run_tests.sh) \e[0m" >&2
