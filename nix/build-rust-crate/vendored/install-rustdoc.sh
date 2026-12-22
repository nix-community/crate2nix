# Installs what is needed to document the crate with rustdoc, like `cargo
# doc`, into `$out` (only with `rustdocOf`, instead of compiling the crate):
#
# - bin/run-rustdoc: documents the library and the binaries with rustdoc,
#   with the arguments of the library's build (dependencies, features, the
#   `--cfg`s of the build script, edition, crate version, the lints of rustc
#   and rustdoc), the environment variables that cargo sets for rustdoc
#   (CARGO_*, `cargo:rustc-env`, OUT_DIR) and the library of the build
#   (`rustdocOf`) for the binaries. Paths into the crate's source refer to
#   the copy below. Other environment variables of the build are not passed
#   on. Usage:
#
#     run-rustdoc --out-dir DIR [--lib] [--bins] [--cap-lints LEVEL] [--] [RUSTDOC_ARGS...]
#
#   documents the library (`--lib`) and/or the binaries (`--bins`; both
#   without either) into DIR, as `cargo doc` does into target/doc: several
#   crates documented into the same directory link to each other and share
#   the search index. A binary with the name of the library isn't
#   documented with the library, as with cargo. `--cap-lints` replaces the
#   crate's `capLints`. RUSTDOC_ARGS are passed to every rustdoc call, after
#   the others, e.g. `-Dwarnings`. rustdoc runs in the copy of the crate's
#   directory, like cargo runs it in the crate's directory.
# - src/: the sources (of the whole source of the crate, e.g. a git
#   repository with the crate in a subdirectory).
# - deps/: links to the libraries of the dependencies.
#
# Like the documentation tests (install-doctest.sh), the library's
# `extraRustcOpts` are not passed on, and neither are link flags: rustdoc
# doesn't link.
install_rustdoc() {
  local dir="$out"
  mkdir -p "$dir/bin" "$dir/deps" "$dir/src"
  cp -P target/deps/* "$dir/deps/" 2>/dev/null || true

  # The whole source, so that e.g. `include_str!("../README.md")` works in a
  # crate in a subdirectory, without the build's target/.
  local crate_dir="$PWD" top="$NIX_BUILD_TOP/${sourceRoot:-}" rel=""
  if [[ -n "${sourceRoot:-}" && ("$crate_dir" == "$top" || "$crate_dir" == "$top/"*) ]]; then
    rel="${crate_dir#"$top"}"
  else
    top="$crate_dir"
  fi
  (cd "$top" && tar -c --exclude="./${rel#/}${rel:+/}target" .) | tar -x -C "$dir/src"
  # Links into target/ that were not copied.
  find "$dir/src" -xtype l -delete
  chmod -R u+w "$dir/src"

  relocate() {
    local s="$1"
    s="${s//"$top/"/"$dir/src/"}"
    if [[ "$s" == *"$top" ]]; then
      s="${s%"$top"}$dir/src"
    fi
    printf '%s' "$s"
  }

  # The library of the build, for the binaries.
  local lib_file="" f
  if [[ -n "$RUSTDOC_LIB_SRC" ]]; then
    for f in "lib$CRATE_NAME-$RUSTDOC_METADATA.rlib" "lib$CRATE_NAME-$RUSTDOC_METADATA$LIB_EXT"; do
      if [[ -e "$RUSTDOC_LIB_DIR/$f" ]]; then
        lib_file="$RUSTDOC_LIB_DIR/$f"
        break
      fi
    done
  fi

  # The flags of the build that rustdoc gets.
  local -a words args=()
  local w last
  set -f
  words=($RUSTDOC_OPTS ${EXTRA_FEATURES:-})
  set +f
  for w in "${words[@]}"; do
    w="$(relocate "$w")"
    if [[ "$w" == *"$NIX_BUILD_TOP"* ]]; then
      # Also drop the option that this is the value of.
      last=""
      if [[ ${#args[@]} -gt 0 ]]; then
        last="${args[${#args[@]}-1]}"
      fi
      case "$last" in
        -L | -C | --cfg | --check-cfg | --extern | --edition | --target)
          unset 'args[${#args[@]}-1]'
          echo "install_rustdoc: dropping '$last $w', which refers to the build directory" >&2
          ;;
        *)
          echo "install_rustdoc: dropping '$w', which refers to the build directory" >&2
          ;;
      esac
    else
      args+=("$w")
    fi
  done
  local -a lib_args=()
  set -f
  lib_args=($RUSTDOC_LIB_OPTS)
  set +f

  # Prints `export NAME=VALUE` for an environment variable of the build.
  export_var() {
    local name="$1" value
    [[ -n "${!name+set}" ]] || return 0
    value="$(relocate "${!name}")"
    if [[ "$value" == *"$NIX_BUILD_TOP"* ]]; then
      echo "install_rustdoc: not passing $name, which refers to the build directory" >&2
      return 0
    fi
    printf 'export %s=%q\n' "$name" "$value"
  }

  local runner="$dir/bin/run-rustdoc" v name src bin_crate
  {
    echo "#!$RUSTDOC_SHELL"
    echo "# Documents $CRATE_NAME with rustdoc, like cargo doc:"
    echo "#   run-rustdoc --out-dir DIR [--lib] [--bins] [--cap-lints LEVEL] [--] [RUSTDOC_ARGS...]"
    echo "set -eu"
    printf 'cap_lints=%q\n' "$RUSTDOC_CAP_LINTS"
    cat <<'EOF'
out_dir="" lib="" bins=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out-dir) out_dir=$2; shift 2 ;;
    --lib) lib=1; shift ;;
    --bins) bins=1; shift ;;
    --cap-lints) cap_lints=$2; shift 2 ;;
    --) shift; break ;;
    *) break ;;
  esac
done
if [ -z "$lib$bins" ]; then
  lib=1
  bins=1
fi
if [ -z "$out_dir" ]; then
  echo "run-rustdoc: --out-dir is missing" >&2
  exit 1
fi
mkdir -p "$out_dir"
out_dir=$(cd "$out_dir" && pwd)
EOF
    # The environment of the build as cargo sets it for rustdoc: CARGO_*
    # (except the build script's CARGO_CFG_*) and the variables that the
    # build script sets with cargo:rustc-env.
    for v in "${!CARGO_@}"; do
      [[ "$v" != CARGO_CFG_* && "$v" != CARGO_MANIFEST_DIR ]] || continue
      [[ "$(declare -p "$v")" == "declare -x "* ]] || continue
      export_var "$v"
    done
    if [[ -e "target/build/$crateName.opt" ]]; then
      for v in $(sed -n "s/^cargo::\{0,1\}rustc-env=\([^=]*\)=.*/\1/p" "target/build/$crateName.opt"); do
        [[ "$v" != CARGO_* ]] || continue
        export_var "$v"
      done
    fi
    printf 'export CARGO_MANIFEST_DIR=%q\n' "$(relocate "$crate_dir")"
    # Only with a build script, like cargo: the OUT_DIR of the build.
    if [[ -d "${OUT_DIR:-}" && "$OUT_DIR" != *"$NIX_BUILD_TOP"* ]]; then
      printf 'export OUT_DIR=%q\n' "$OUT_DIR"
    fi
    printf 'cd %q\n' "$(relocate "$crate_dir")"
    printf 'args=('
    if [[ ${#args[@]} -gt 0 ]]; then
      printf ' %q' "${args[@]}"
    fi
    printf ' )\n'
    if [[ -n "$RUSTDOC_LIB_SRC" ]]; then
      printf 'if [ -n "$lib" ]; then\n'
      printf '  echo %q >&2\n' "run-rustdoc: documenting $CRATE_NAME ($RUSTDOC_LIB_SRC)"
      printf '  %q %q --crate-name %q -o "$out_dir" -L dependency=%q --cap-lints "$cap_lints"' \
        "$RUSTDOC" "$RUSTDOC_LIB_SRC" "$CRATE_NAME" "$dir/deps"
      if [[ ${#lib_args[@]} -gt 0 ]]; then
        printf ' %q' "${lib_args[@]}"
      fi
      printf ' "${args[@]}" "$@"\n'
      printf 'fi\n'
    fi
    local -a bin_names=()
    if [[ ${#RUSTDOC_BINS[@]} -gt 0 ]]; then
      mapfile -t bin_names < <(printf '%s\n' "${!RUSTDOC_BINS[@]}" | sort)
    fi
    for name in "${bin_names[@]}"; do
      src="${RUSTDOC_BINS[$name]}"
      bin_crate="${name//-/_}"
      printf 'if [ -n "$bins" ]'
      if [[ -n "$RUSTDOC_LIB_SRC" && "$bin_crate" == "$CRATE_NAME" ]]; then
        # Like cargo: the library's docs win.
        printf ' && [ -z "$lib" ]'
      fi
      printf '; then\n'
      printf '  echo %q >&2\n' "run-rustdoc: documenting $name ($src)"
      # Like cargo, which sets it per target (see setCargoCrateName in
      # build-crate.nix).
      printf '  CARGO_CRATE_NAME=%q \\\n' "${CRATE_NAME_OVERRIDE-$bin_crate}"
      printf '  %q %q --crate-name %q --crate-type bin -o "$out_dir" -L dependency=%q --cap-lints "$cap_lints"' \
        "$RUSTDOC" "$src" "$bin_crate" "$dir/deps"
      if [[ -n "$lib_file" ]]; then
        printf ' --extern %q' "$CRATE_NAME=$lib_file"
      fi
      printf ' "${args[@]}" "$@"\n'
      printf 'fi\n'
    done
  } > "$runner"
  chmod +x "$runner"
  unset -f relocate export_var
}
