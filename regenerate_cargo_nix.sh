#!/usr/bin/env bash

set -Eeuo pipefail

top="$(readlink -f "$(dirname "$0")")"

if [ -z "${IN_CRATE2NIX_SHELL:-}" ]; then
  exec nix-shell --extra-experimental-features flakes --pure "$top/shell.nix" --run "$(printf "%q " $0 "$@")"
fi

options=$(getopt -o '' --long offline,no-cargo-build -- "$@")
[ $? -eq 0 ] || {
    echo "Incorrect options provided. Available:"
    echo "   --offline Enable offline friendly operations with out substituters"
    echo "   --no-cargo-build     Skip local cargo build." >&2
    exit 1
}
eval set -- "$options"
NIX_OPTIONS="--option log-lines 100 --show-trace"
NO_CARGO_BUILD=""
while true; do
    case "$1" in
    --no-cargo-build)
        NO_CARGO_BUILD=1
        ;;
    --offline)
        NIX_OPTIONS="--option substitute false"
        ;;
    --)
        shift
        break
        ;;
    esac
    shift
done

# The checked-in Cargo.nix files don't embed crate2nix's Nix library, they
# import it from this checkout by default. Keep in sync with
# .github/workflows/dependabot-regenerate-cargo-nix.yml and
# crate2nix/tests/self_build_up_to_date.rs.
SELF_LIB_ARGS=(--no-embed-lib --crate2nix-lib-path ./templates/nix/crate2nix)
# For sample_projects/*/Cargo.nix.
SAMPLE_LIB_ARGS=(--no-embed-lib --crate2nix-lib-path ../../crate2nix/templates/nix/crate2nix)

echo "================ Regenerating ./Cargo.nix =================="

cd "${top}"

function noisily {
  set -x
  "$@"
  { set +x; } 2>/dev/null
  return $?
}

if [ -z "${NO_CARGO_BUILD}" ]; then
  (cd crate2nix; noisily ../cargo.sh run -- generate -n ../nix/nixpkgs.nix \
    -f ./Cargo.toml -o ./Cargo.nix "${SELF_LIB_ARGS[@]}")  ||\
      { echo "Bootstrap regeneration of ./Cargo.nix failed." >&2 ; exit 1; }
else
  echo "Skipping because of --no-cargo-build"
fi

noisily nix-build --extra-experimental-features flakes --arg release false $NIX_OPTIONS
crate2nix=$(nix-build --extra-experimental-features flakes --arg release false $NIX_OPTIONS)/bin/crate2nix
noisily "$crate2nix" generate -n ../nix/nixpkgs.nix \
  -f ./crate2nix/Cargo.toml -o ./crate2nix/Cargo.nix "${SELF_LIB_ARGS[@]}" || \
     { echo "Regeneration of ./Cargo.nix failed." >&2 ; exit 1; }
noisily "$crate2nix" generate --format json \
  -f ./crate2nix/Cargo.toml -o ./crate2nix/Cargo.json || \
     { echo "Regeneration of ./crate2nix/Cargo.json failed." >&2 ; exit 1; }

nix-instantiate --extra-experimental-features flakes tests.nix --eval --strict --json -A buildTestConfigs | \
 jq -r .[].pregeneratedBuild | \
 while read cargo_nix; do
   if [ "$cargo_nix" = "null" ]; then
     continue
   fi

   dir=$(dirname "$cargo_nix")

   echo "=============== Regenerating ${cargo_nix} ================"

   config_args=()
   if [ -r "$dir/crate2nix-generate.json" ]; then
     config_args=(-c "$dir/crate2nix-generate.json")
   elif [ -r "$dir/crate2nix.json" ]; then
     # The deprecated name of crate2nix-generate.json.
     config_args=(-c "$dir/crate2nix.json")
   fi

   # Without a Cargo.toml, only the out-of-tree sources of the config.
   cargo_toml_args=()
   if [ -r "$dir/Cargo.toml" ]; then
     cargo_toml_args=(-f "$dir/Cargo.toml")
   fi

   noisily "$crate2nix" generate "${cargo_toml_args[@]}" -o "$cargo_nix" "${config_args[@]}" "${SAMPLE_LIB_ARGS[@]}" ||\
     { echo "Regeneration of ${cargo_nix} failed." >&2 ; exit 1; }
 done

# Pre-resolved JSON (`--format json`) used by the JSON-mode tests in tests.nix.
for dir in sample_projects/sub_dir_crates sample_projects/bin_with_lib_git_dep \
  sample_projects/cargo_config/workspace sample_projects/integration_test sample_projects/nested_crates \
  sample_projects/examples_and_benches sample_projects/api_docs; do
  echo "=============== Regenerating ${dir}/Cargo.json ================"
  noisily "$crate2nix" generate --format json -f "$dir/Cargo.toml" -o "$dir/Cargo.json" \
    -h "$dir/crate-hashes.json" ||\
    { echo "Regeneration of ${dir}/Cargo.json failed." >&2 ; exit 1; }
done
