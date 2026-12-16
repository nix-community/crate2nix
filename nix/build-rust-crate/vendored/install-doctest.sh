# Installs what is needed to run the documentation tests of the library with
# `rustdoc --test` after the build into the `doctest` output (only built with
# `buildTests` and `buildDoctests`):
#
# - bin/run-doctests: runs `rustdoc --test` with the arguments of the
#   library's build (dependencies, features, `--cfg`s and link flags from the
#   build script except `-l`, edition), the environment variables that cargo
#   sets for rustdoc (CARGO_*, `cargo:rustc-env`) and the linker flags of the
#   C compiler wrapper (for the libraries in `buildInputs`). Paths into
#   OUT_DIR and the crate's directory refer to the copies below. Other
#   environment variables of the build are not passed on. Further arguments
#   are passed to rustdoc, e.g. `--test-args --skip=slow`. The tests run in
#   src/ (read-only), like cargo runs them in the crate's directory.
# - src/: the sources of the crate, the library's documentation comments
#   are read from there.
# - lib/: the library, linked into the tests.
# - deps/: links to the libraries of the dependencies.
# - out-dir/: the `OUT_DIR` of the build script.
#
# Like with cargo, rustdoc compiles and runs the tests, so running them needs
# the compiler and linker of the build. Crates without a library (or with one
# that can't be linked by Rust code, e.g. only a cdylib) get an empty output.
install_doctest() {
  local dir="$doctest"
  mkdir -p "$dir"
  [[ -n "${DOCTEST_LIB_SRC:-}" ]] || return 0

  mkdir -p "$dir/bin" "$dir/lib" "$dir/deps" "$dir/src"
  local libfile="" f
  for f in "target/lib/lib$CRATE_NAME-$metadata.rlib" "target/lib/lib$CRATE_NAME-$metadata$LIB_EXT"; do
    if [[ -e "$f" ]]; then
      cp "$f" "$dir/lib/"
      libfile="${libfile:-$dir/lib/$(basename "$f")}"
    fi
  done
  if [[ -z "$libfile" ]]; then
    echo "install_doctest: the library of $CRATE_NAME was not found" >&2
    return 1
  fi
  cp -P target/deps/* "$dir/deps/" 2>/dev/null || true
  tar -c --exclude=./target . | tar -x -C "$dir/src"
  # Links into target/ that were not copied.
  find "$dir/src" -xtype l -delete
  if [[ -d "${OUT_DIR:-}" ]]; then
    cp -r "$OUT_DIR" "$dir/out-dir"
  else
    mkdir -p "$dir/out-dir"
  fi


  # Paths into the build directory can't work later. Those into OUT_DIR and
  # the crate's directory refer to their copies instead; anything else that
  # still refers to the build directory is dropped below.
  local crate_dir="$PWD"
  relocate() {
    local s="$1"
    if [[ -n "${OUT_DIR:-}" ]]; then
      s="${s//"$OUT_DIR"/"$dir/out-dir"}"
    fi
    s="${s//"$crate_dir/"/"$dir/src/"}"
    if [[ "$s" == *"$crate_dir" ]]; then
      s="${s%"$crate_dir"}$dir/src"
    fi
    printf '%s' "$s"
  }

  # The flags of the build.
  local opts="$DOCTEST_RUSTDOC_OPTS ${LINK:-} ${EXTRA_BUILD:-} ${EXTRA_FEATURES:-} ${EXTRA_LINK_ARGS:-} ${EXTRA_LINK_ARGS_LIB:-} ${BUILD_OUT_DIR:-}"
  local -a words args=()
  set -f
  words=($opts)
  set +f
  local w last skip_value=""
  for w in "${words[@]}"; do
    # Unlike rustc, rustdoc has no `-l LIB` (or `-lLIB`). Like cargo, leave it
    # out: the library records the native libraries that it was built with, so
    # the tests link with them anyway, found with the `-L` flags.
    if [[ -n "$skip_value" ]]; then
      skip_value=""
      continue
    fi
    case "$w" in
      -l)
        skip_value=1
        continue
        ;;
      -l*) continue ;;
    esac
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
          echo "install_doctest: dropping '$last $w', which refers to the build directory" >&2
          ;;
        *)
          echo "install_doctest: dropping '$w', which refers to the build directory" >&2
          ;;
      esac
    else
      args+=("$w")
    fi
  done

  # Prints `export NAME=VALUE` for an environment variable of the build.
  export_var() {
    local name="$1" value
    [[ -n "${!name+set}" ]] || return 0
    value="$(relocate "${!name}")"
    if [[ "$value" == *"$NIX_BUILD_TOP"* ]]; then
      echo "install_doctest: not passing $name, which refers to the build directory" >&2
      return 0
    fi
    printf 'export %s=%q\n' "$name" "$value"
  }

  local runner="$dir/bin/run-doctests" v
  {
    echo "#!$DOCTEST_SHELL"
    echo "# Runs the documentation tests of $CRATE_NAME with rustdoc --test."
    echo "# Arguments are passed to rustdoc, e.g. --test-args --skip=slow."
    echo "set -eu"
    # The environment of the build as cargo sets it for rustdoc: CARGO_*
    # (except the build script's CARGO_CFG_*) and the variables that the
    # build script sets with cargo:rustc-env.
    for v in "${!CARGO_@}"; do
      [[ "$v" != CARGO_CFG_* ]] || continue
      [[ "$(declare -p "$v")" == "declare -x "* ]] || continue
      export_var "$v"
    done
    if [[ -e "target/build/$crateName.opt" ]]; then
      for v in $(sed -n "s/^cargo::\{0,1\}rustc-env=\([^=]*\)=.*/\1/p" "target/build/$crateName.opt"); do
        [[ "$v" != CARGO_* ]] || continue
        export_var "$v"
      done
    fi
    # The linker flags of the build's C compiler wrapper, e.g. the library
    # directories of `buildInputs`.
    for v in "${!NIX_LDFLAGS@}" "${!NIX_CFLAGS_LINK@}" "${!NIX_CC_WRAPPER_TARGET_@}" "${!NIX_BINTOOLS_WRAPPER_TARGET_@}"; do
      export_var "$v"
    done
    printf 'export CARGO_MANIFEST_DIR=%q\n' "$dir/src"
    # Only with a build script (which creates it), like cargo.
    if [[ -d "${OUT_DIR:-}" ]]; then
      printf 'export OUT_DIR=%q\n' "$dir/out-dir"
    fi
    # Like cargo, in the crate's directory, so that the tests are named
    # after the relative path of their file.
    printf 'cd %q\n' "$dir/src"
    printf 'exec %q --test %q --crate-name %q -L dependency=%q --extern %q' \
      "$DOCTEST_RUSTDOC" "$DOCTEST_LIB_SRC" "$CRATE_NAME" "$dir/deps" "$CRATE_NAME=$libfile"
    if [[ ${#args[@]} -gt 0 ]]; then
      printf ' %q' "${args[@]}"
    fi
    printf ' "$@"\n'
  } > "$runner"
  chmod +x "$runner"
  unset -f relocate export_var
}
