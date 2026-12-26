{
  lib,
  stdenv,
  echo_colored,
  noisily,
  mkRustcDepArgs,
  mkRustcFeatureArgs,
}:
{
  build,
  buildDependencies,
  codegenUnits,
  colors,
  completeBuildDeps,
  completeDeps,
  crateAuthors,
  crateDescription,
  crateFeatures,
  crateHomepage,
  crateLicense,
  crateLicenseFile,
  crateLinks,
  crateName,
  crateType,
  crateReadme,
  crateRenames,
  crateRepository,
  crateRustVersion,
  crateVersion,
  extraLinkFlags,
  extraRustcOpts,
  extraRustcOptsForBuildRs,
  targetCfgFromRustc,
  capLints,
  libName,
  libPath,
  release,
  verbose,
  workspace_member,
  rustdocOf ? null,
}:
let
  version_ = lib.splitString "-" crateVersion;
  versionPre = lib.optionalString (lib.tail version_ != [ ]) (lib.elemAt version_ 1);
  version = lib.splitVersion (lib.head version_);
  rustcOpts = lib.foldl' (opts: opt: opts + " " + opt) (
    if release then "-C opt-level=3" else "-C debuginfo=2"
  ) ([ "-C codegen-units=${toString codegenUnits}" ] ++ extraRustcOptsForBuildRs);
  libCrateName = lib.replaceStrings [ "-" ] [ "_" ] libName;
  buildDeps = mkRustcDepArgs buildDependencies crateRenames;
  authors = lib.concatStringsSep ":" crateAuthors;
  optLevel = if release then 3 else 0;
  completeDepsDir = lib.concatStringsSep " " completeDeps;
  completeBuildDepsDir = lib.concatStringsSep " " completeBuildDeps;
  envFeatures = lib.concatStringsSep " " (
    map (f: "CARGO_FEATURE_${lib.replaceStrings [ "-" ] [ "_" ] (lib.toUpper f)}=1") crateFeatures
  );
  # Like cargo: the values of `target_has_atomic` and `target_feature` in
  # `rustc --print cfg` for the target, with the flags of the crate, joined
  # with `,`. They replace values that a crate override exported; when rustc
  # reports none for a key, the variable is unset, as cargo sets it only for
  # the keys that rustc reports. `--print cfg=<file>` needs rustc 1.74 or
  # later. Appended to an existing line, so that the script doesn't change
  # without targetCfgFromRustc.
  targetCfgRustcOpts = lib.concatStringsSep " " (
    lib.optionals (stdenv.hostPlatform != stdenv.buildPlatform) [
      "--target"
      stdenv.hostPlatform.rust.rustcTargetSpec
    ]
    ++ extraRustcOpts
  );
  targetCfgScript = lib.optionalString targetCfgFromRustc (
    "\n"
    + ''
      noisily rustc --print cfg=target/target-cfg ${targetCfgRustcOpts}
      for cfg in target_has_atomic target_feature; do
        values=$(sed -n "s/^$cfg=\"\(.*\)\"$/\1/p" target/target-cfg | paste -sd , -)
        if [[ -n "$values" ]]; then
          export "CARGO_CFG_''${cfg^^}=$values"
        else
          unset "CARGO_CFG_''${cfg^^}"
        fi
      done''
  );
  # The build script's metadata (`cargo::metadata=KEY=VALUE`, `cargo:KEY=VALUE`)
  # reaches the build scripts of the dependents as DEP_<NAME>_<KEY>. Cargo
  # takes NAME from the `links` key; buildRustCrate also from the crate's name
  # without a `-sys` suffix (CRATENAME below), which is the same for most
  # crates. Keep depEnvCrateName in sync with CRATENAME.
  depEnvName = name: lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] name);
  depEnvCrateName = depEnvName (lib.removeSuffix "-sys" crateName);
  depEnvLinksName = depEnvName crateLinks;
  # Only names that give shell variable names: cargo would also pass e.g.
  # DEP_GLIB_2.0_* (`links = "glib-2.0"`) to the build script, but the
  # dependents source these variables with the shell.
  hasOwnDepEnvLinksName =
    crateLinks != ""
    && depEnvLinksName != depEnvCrateName
    && builtins.match "[A-Za-z0-9_]*" depEnvLinksName != null;
  # Like cargo, also named after the `links` key, with the whole value without
  # trailing (ASCII) whitespace, single-quoted for the shell; the last value
  # of a key wins. Keys that don't give a shell variable name are skipped.
  # Unlike these, the variables named after the crate are written in double
  # quotes without escaping, as in nixpkgs.
  #
  # A variable that is already set when the dependent sources target/env is
  # kept: one from the dependent's environment (e.g. a crate override that
  # sets it in preConfigure), or from a dependency sourced before, so that
  # the normal dependencies win over the build dependencies, which are sourced
  # after them, as with cargo, whose DEP_* variables come from the crates
  # built for the target. (The variables named after the crate are always
  # set, so there the last one sourced wins.)
  #
  # Appended to the line that writes target/env, so that the script of other
  # crates doesn't change.
  depEnvLinksScript = lib.optionalString hasOwnDepEnvLinksName (
    "\n"
    + ''
      grep -P "^cargo:(?!:?(rustc-|warning=|rerun-if-changed=|rerun-if-env-changed))" target/build/${crateName}.opt \
        | awk '{
            if (!sub(/^cargo::metadata=/, "")) sub(/^cargo::?/, "")
            i = index($0, "=")
            if (i == 0) next
            key = toupper(substr($0, 1, i - 1))
            gsub(/-/, "_", key)
            name = "DEP_${depEnvLinksName}_" key
            if (name !~ /^[A-Za-z_][A-Za-z0-9_]*$/) next
            value = substr($0, i + 1)
            sub(/[ \t\r\v\f]+$/, "", value)
            gsub(/\047/, "\047\\\047\047", value)
            if (!(name in values)) names[n++] = name
            values[name] = value
          }
          END {
            for (j = 0; j < n; j++)
              printf "[ -n \"''${%s+x}\" ] || export %s=\047%s\047\n", names[j], names[j], values[names[j]]
          }' >> target/env''
  );
  # rustdocOf: instead of compiling and running the build script, take its
  # output from the build `rustdocOf`, with OUT_DIR in that build's `lib`
  # output: paths into the OUT_DIR of that build (e.g. in `cargo:rustc-env`)
  # are rewritten to it. That build ran in a build directory of the same
  # layout, maybe under another $NIX_BUILD_TOP. Skips the lines from
  # compiling the build script to running it, so that the script doesn't
  # change without rustdocOf.
  reuseBuildScriptOutput = lib.optionalString (rustdocOf != null) (
    "\n"
    + ''
      # rustdocOf: the output of the build script of ${rustdocOf.name}.
      buildOutDirHere=$OUT_DIR
      export OUT_DIR=${rustdocOf.lib}/lib/${crateName}.out
      BUILD_OUT_DIR="-L $OUT_DIR"
      cp ${rustdocOf.lib}/lib/${crateName}.opt target/build/${crateName}.opt
      chmod u+w target/build/${crateName}.opt
      sed -i -e "s#[^[:space:]\"'=]*''${buildOutDirHere#"$NIX_BUILD_TOP"}#$OUT_DIR#g" target/build/${crateName}.opt
      if false; then''
  );
  reuseBuildScriptOutputEnd = lib.optionalString (rustdocOf != null) "\nfi";
in
''
  ${echo_colored colors}
  ${noisily colors verbose}
  source ${./lib.sh}

  ${lib.optionalString (workspace_member != null) ''
    noisily cd "${workspace_member}"
  ''}
  ${lib.optionalString (workspace_member == null) ''
    echo_colored "Searching for matching Cargo.toml (${crateName})"
    local cargo_toml_dir=$(matching_cargo_toml_dir "${crateName}")
    if [ -z "$cargo_toml_dir" ]; then
      echo_error "ERROR configuring ${crateName}: No matching Cargo.toml in $(pwd) found." >&2
      exit 23
    fi
    noisily cd "$cargo_toml_dir"
  ''}

  runHook preConfigure

  link_dependencies() {
    # $1 is the target path for the libraries
    # $2 is the file to which the linker flags are appended
    # The other arguments are the nix-store paths of the dependencies
    #
    # Large crates have hundreds of dependencies, so this starts a few
    # processes in total instead of some for each dependency.
    #
    # The sourced `env` files see the local variables, hence their names.
    local _link_target=$1 _link_flags=$2 _link_file
    shift 2
    # The libraries by file name: if two have the same name, the last one wins.
    # `ln` refuses to link two files of the same name in one call.
    local -A _link_libraries=()
    local _link_flag_files=()
    for i in "$@"; do
      for _link_file in $i/lib/*.rlib $i/lib/*.so $i/lib/*.dylib; do #*/
        # Without `nullglob`, a pattern without matches stays as it is.
        if [ -e "$_link_file" ]; then
          _link_libraries["''${_link_file##*/}"]=$_link_file
        fi
      done
      if [ -e "$i/lib/link" ]; then
        _link_flag_files+=("$i/lib/link")
      fi
      if [ -e $i/env ]; then
          source $i/env
      fi
    done
    # With `xargs`, since the paths could exceed the size limit for arguments.
    if (( ''${#_link_libraries[@]} )); then
      printf '%s\0' "''${_link_libraries[@]}" | xargs -0 ln -s -f -t "$_link_target"
    fi
    if (( ''${#_link_flag_files[@]} )); then
      printf '%s\0' "''${_link_flag_files[@]}" | xargs -0 cat >> "$_link_flags"
    fi
  }

  # The following steps set up the dependencies of the crate. Two
  # kinds of dependencies are distinguished: build dependencies
  # (used by the build script) and crate dependencies. For each
  # dependency we have to:
  #
  # - Make its Rust library available to rustc. This is done by
  #   symlinking all library dependencies into a directory that
  #   can be provided to rustc.
  # - Accumulate linking flags. These flags are largely used for
  #   linking native libraries.
  #
  # The crate link flags are added to the `link` and `link.final`
  # files. The `link` file is used for linkage in the current
  # crate. The `link.final` file will be copied to the output and can
  # be used by downstream crates to get the linker flags of this
  # crate.

  mkdir -p target/{deps,lib,build,buildDeps}
  chmod uga+w target -R
  echo ${extraLinkFlags} > target/link

  # Prepare crate dependencies
  link_dependencies target/deps target/link ${completeDepsDir}
  cp target/link target/link.final

  # Prepare crate build dependencies that are used for the build script.
  link_dependencies target/buildDeps target/link.build ${completeBuildDepsDir}

  # Remove duplicate linker flags from the build dependencies.
  if [[ -e target/link.build ]]; then
    sort -uo target/link.build target/link.build
  fi

  # Remove duplicate linker flags from the dependencies.
  sort -uo target/link target/link
  tr '\n' ' ' < target/link > target/link_

  # Remove duplicate linker flags from the that are written
  # to the derivation's output.
  sort -uo target/link.final target/link.final

  EXTRA_BUILD=""
  BUILD_OUT_DIR=""

  # Set up Cargo Environment variables: https://doc.rust-lang.org/cargo/reference/environment-variables.html
  export CARGO_PKG_NAME=${crateName}
  export CARGO_PKG_VERSION=${crateVersion}
  export CARGO_PKG_AUTHORS="${authors}"
  export CARGO_PKG_DESCRIPTION="${crateDescription}"

  export CARGO_CFG_TARGET_ARCH=${stdenv.hostPlatform.rust.platform.arch}
  export CARGO_CFG_TARGET_OS=${stdenv.hostPlatform.rust.platform.os}
  export CARGO_CFG_TARGET_FAMILY="unix"
  export CARGO_CFG_UNIX=1
  export CARGO_CFG_TARGET_ENV=${stdenv.hostPlatform.rust.platform.env}
  export CARGO_CFG_TARGET_ENDIAN=${
    if stdenv.hostPlatform.parsed.cpu.significantByte.name == "littleEndian" then "little" else "big"
  }
  export CARGO_CFG_TARGET_POINTER_WIDTH=${
    with stdenv.hostPlatform; toString (if isILP32 then 32 else parsed.cpu.bits)
  }
  export CARGO_CFG_TARGET_VENDOR=${stdenv.hostPlatform.parsed.vendor.name}

  export CARGO_MANIFEST_DIR=$(pwd)
  export CARGO_MANIFEST_LINKS=${crateLinks}
  export DEBUG="${toString (!release)}"
  export OPT_LEVEL="${toString optLevel}"
  export TARGET="${stdenv.hostPlatform.rust.rustcTargetSpec}"
  export HOST="${stdenv.buildPlatform.rust.rustcTargetSpec}"
  export PROFILE=${if release then "release" else "debug"}
  export OUT_DIR=$(pwd)/target/build/${crateName}.out
  export CARGO_PKG_VERSION_MAJOR=${lib.elemAt version 0}
  export CARGO_PKG_VERSION_MINOR=${lib.elemAt version 1}
  export CARGO_PKG_VERSION_PATCH=${lib.elemAt version 2}
  export CARGO_PKG_VERSION_PRE="${versionPre}"
  export CARGO_PKG_HOMEPAGE="${crateHomepage}"
  export CARGO_PKG_LICENSE="${crateLicense}"
  export CARGO_PKG_LICENSE_FILE="${crateLicenseFile}"
  export CARGO_PKG_README="${crateReadme}"
  export CARGO_PKG_REPOSITORY="${crateRepository}"
  export CARGO_PKG_RUST_VERSION="${crateRustVersion}"
  export NUM_JOBS=$NIX_BUILD_CORES
  export RUSTC="rustc"
  export RUSTDOC="rustdoc"

  BUILD=""
  if [[ ! -z "${build}" ]] ; then
     BUILD=${build}
  elif [[ -e "build.rs" ]]; then
     BUILD="build.rs"
  fi

  # Compile and run the build script, when available.
  if [[ ! -z "$BUILD" ]] ; then
     echo_build_heading "$BUILD" ${libName}${reuseBuildScriptOutput}
     mkdir -p target/build/${crateName}
     EXTRA_BUILD_FLAGS=""
     if [ -e target/link.build ]; then
       EXTRA_BUILD_FLAGS="$EXTRA_BUILD_FLAGS $(tr '\n' ' ' < target/link.build)"
     fi
     # Like cargo, unless CARGO_CRATE_NAME was set explicitly, i.e. to another
     # value than the library's name (see setCargoCrateName in build-crate.nix).
     build_script_crate_name=build_script_build
     if [[ "''${CARGO_CRATE_NAME-${libCrateName}}" != "${libCrateName}" ]]; then
       build_script_crate_name="$CARGO_CRATE_NAME"
     fi
     CARGO_CRATE_NAME="$build_script_crate_name" noisily rustc --crate-name build_script_build $BUILD --crate-type bin ${rustcOpts} \
       ${mkRustcFeatureArgs crateFeatures} --out-dir target/build/${crateName} --emit=dep-info,link \
       -L dependency=target/buildDeps ${buildDeps} --cap-lints ${capLints} $EXTRA_BUILD_FLAGS --color ${colors}

     mkdir -p target/build/${crateName}.out
     export RUST_BACKTRACE=1
     BUILD_OUT_DIR="-L $OUT_DIR"
     mkdir -p $OUT_DIR${targetCfgScript}

     (
       # Features should be set as environment variable for build scripts:
       # https://doc.rust-lang.org/cargo/reference/environment-variables.html#environment-variables-cargo-sets-for-build-scripts
       #
       # We use `env` instead of `export` because it's possible for a Cargo feature name to contain a character that Bash does
       # not support for variables.
       env ${envFeatures} target/build/${crateName}/build_script_build | tee target/build/${crateName}.opt
     )
     # Both the output and OUT_DIR are installed. For reproducible builds, keep
     # only the lines of the output that are used below; the build log has all.
     # Others often have temporary paths and times, as does the log of autoconf's
     # configure. That is emptied, not deleted, in case something refers to it.
     sed -i '/^cargo:/!d' target/build/${crateName}.opt
     find "$OUT_DIR" -type f -name config.log \
       -exec grep -q "This file contains any messages produced by compilers while" {} \; \
       -exec chmod u+w {} \; -exec truncate -s 0 {} \; || true${reuseBuildScriptOutputEnd}

     set +e
     # We want to support the new prefix invocation syntax which uses two colons
     # See https://doc.rust-lang.org/cargo/reference/build-scripts.html#outputs-of-the-build-script

     EXTRA_BUILD=$(sed -n "s/^cargo::\{0,1\}rustc-flags=\(.*\)/\1/p" target/build/${crateName}.opt | tr '\n' ' ' | sort -u)
     EXTRA_FEATURES=$(sed -n "s/^cargo::\{0,1\}rustc-cfg=\(.*\)/--cfg \1/p" target/build/${crateName}.opt | tr '\n' ' ')
     EXTRA_LINK_ARGS=$(sed -n "s/^cargo::\{0,1\}rustc-link-arg=\(.*\)/-C link-arg=\1/p" target/build/${crateName}.opt | tr '\n' ' ')
     EXTRA_LINK_ARGS_BINS=$(sed -n "s/^cargo::\{0,1\}rustc-link-arg-bins=\(.*\)/-C link-arg=\1/p" target/build/${crateName}.opt | tr '\n' ' ')
     EXTRA_LINK_ARGS_LIB=$(sed -n "s/^cargo::\{0,1\}rustc-link-arg-lib=\(.*\)/-C link-arg=\1/p" target/build/${crateName}.opt | tr '\n' ' ')
     EXTRA_LINK_LIBS=$(sed -n "s/^cargo::\{0,1\}rustc-link-lib=\(.*\)/\1/p" target/build/${crateName}.opt | tr '\n' ' ')
     EXTRA_LINK_SEARCH=$(sed -n "s/^cargo::\{0,1\}rustc-link-search=\(.*\)/\1/p" target/build/${crateName}.opt | tr '\n' ' ' | sort -u)

     ${lib.optionalString (lib.elem "cdylib" crateType) ''
       CRATE_TYPE_IS_CDYLIB="true"
       EXTRA_CDYLIB_LINK_ARGS=$(sed -n "s/^cargo::\{0,1\}rustc-cdylib-link-arg=\(.*\)/-C link-arg=\1/p" target/build/${crateName}.opt | tr '\n' ' ')
     ''}

     # We want to read part of every line that has cargo:rustc-env= prefix and
     # export it as environment variables. This turns out tricky if the lines
     # have spaces: we can't wrap the command in double quotes as that captures
     # all the lines in single output. We can't use while read loop because
     # exporting from inside of it doesn't make it to the outside scope. We
     # can't use xargs as export is a built-in and does not work from it. As a
     # last resort then, we change the IFS so that the for loop does not split
     # on spaces and reset it after we are done. See ticket #199298.
     #
     _OLDIFS="$IFS"
     IFS=$'\n'
     for env in $(sed -n "s/^cargo::\{0,1\}rustc-env=\(.*\)/\1/p" target/build/${crateName}.opt); do
       export "$env"
     done
     IFS="$_OLDIFS"

     CRATENAME=$(echo ${crateName} | sed -e "s/\(.*\)-sys$/\U\1/" -e "s/-/_/g")
     # SemVer allows version numbers to contain alphanumeric characters and `.+-`
     # which aren't legal bash identifiers.
     # https://semver.org/#backusnaur-form-grammar-for-valid-semver-versions
     CRATEVERSION=$(echo ${crateVersion} | sed -e "s/[\.\+-]/_/g")
     grep -P "^cargo:(?!:?(rustc-|warning=|rerun-if-changed=|rerun-if-env-changed))" target/build/${crateName}.opt \
       | awk -F= "/^cargo::metadata=/ {  gsub(/-/, \"_\", \$2); print \"export \" toupper(\"DEP_$(echo $CRATENAME)_\" \$2) \"=\" \"\\\"\"\$3\"\\\"\"; next }
                  /^cargo:/ { sub(/^cargo::?/, \"\", \$1); gsub(/-/, \"_\", \$1); print \"export \" toupper(\"DEP_$(echo $CRATENAME)_\" \$1) \"=\" \"\\\"\"\$2\"\\\"\"; print \"export \" toupper(\"DEP_$(echo $CRATENAME)_$(echo $CRATEVERSION)_\" \$1) \"=\" \"\\\"\"\$2\"\\\"\"; next }" > target/env${depEnvLinksScript}
     set -e
  fi
  runHook postConfigure
''
