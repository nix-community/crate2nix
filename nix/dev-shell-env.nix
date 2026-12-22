# The environment that `pkgs.mkShell { inputsFrom = [ devInputs ]; }` has, for
# shells that aren't based on stdenv and run no setup hooks:
#
# * `bin`: the programs that the inputs, also propagated ones, add to `PATH`,
# * `share/crate2nix/dev-shell-env.bash`: sets the variables that the setup
#   hooks of the inputs set.
#
# The hooks run in the build, in such a `mkShell`. All variables are taken over
# that aren't the same in a `mkShellNoCC` without inputs, instead of those on a
# list: any hook of any package can set any variable (e.g. `LIBCLANG_PATH`,
# `GI_TYPELIB_PATH`, `PROTOC`), as can the crates. Only exported variables are
# taken over, no shell functions, and none that refer to the build directory.
{ pkgs, devInputs }:
let
  inherit (pkgs) lib;

  # Bash code that runs `body` for the `name` of each exported variable.
  # (The bash of the builder has no `compgen`.)
  forEachVariable = body: ''
    for name in $(export -p | sed -nE 's/^declare -[a-zA-Z]*x[a-zA-Z]* ([A-Za-z_][A-Za-z0-9_]*).*/\1/p' | sort -u); do
      # Not a line of a value that looks like a declaration.
      if [[ -z "''${!name+x}" ]]; then continue; fi
      ${body}
    done
  '';

  # No `-rpath` for the output of this build in NIX_LDFLAGS.
  common.NIX_NO_SELF_RPATH = "1";

  baseline = pkgs.mkShellNoCC (common // {
    name = "crate2nix-dev-shell-baseline";
    buildPhase = forEachVariable ''
      printf 'baseline[%s]=%q\n' "$name" "''${!name}" >> $out
    '';
  });

  shell = pkgs.mkShell (common // {
    name = "crate2nix-dev-shell-env";
    inputsFrom = [ devInputs ];
  });

  # Variables of the build and not of the inputs.
  ignored = builtins.attrNames shell.drvAttrs
    ++ [ "HOST_PATH" "NIX_BUILD_CORES" "OLDPWD" "PATH" "PWD" "SHLVL" "_" "out" ];

  # nixpkgs' stdenv for macOS sets them without any inputs, so they don't
  # differ, but the compiler and linker need them.
  always = [
    "MACOSX_DEPLOYMENT_TARGET"
    "NIX_DONT_SET_RPATH"
    "NIX_DONT_SET_RPATH_FOR_BUILD"
    "NIX_IGNORE_LD_THROUGH_GCC"
  ];

  pattern = lib.concatStringsSep "|";

  # Lists, to which the values are added. Other variables are replaced.
  flagLists = [ "NIX_CFLAGS_*" "NIX_CXXSTDLIB_*" "NIX_LDFLAGS*" ];
  searchPaths = [
    "ACLOCAL_PATH"
    "CMAKE_*_PATH"
    "CPATH"
    "C_INCLUDE_PATH"
    "CPLUS_INCLUDE_PATH"
    "DYLD_*_PATH"
    "GETTEXTDATADIRS*"
    "GI_TYPELIB_PATH"
    "GSETTINGS_SCHEMAS_PATH"
    "GST_PLUGIN_*PATH*"
    "LD_LIBRARY_PATH"
    "LIBRARY_PATH"
    "NIXPKGS_CMAKE_PREFIX_PATH"
    "NODE_PATH"
    "PERL5LIB"
    "PKG_CONFIG_PATH*"
    "PYTHONPATH"
    "QT_PLUGIN_PATH"
    "XDG_*_DIRS"
  ];
in
shell.overrideAttrs {
  buildPhase = ''
    declare -A baseline
    source ${baseline}
    mkdir -p $out/bin $out/share/crate2nix

    # As in `PATH`, the first program with a name wins.
    IFS=: read -ra dirs <<< "$PATH"
    for dir in "''${dirs[@]}"; do
      # Not the tools that stdenv has without any inputs, unless an input is one
      # of them: then it is listed, or (if propagated) again later in `PATH`.
      if [[ ":''${baseline[PATH]}:" == *":$dir:"*
        && " $nativeBuildInputs $buildInputs " != *" ''${dir%/bin} "*
        && ":''${PATH#*"$dir"}:" != *":$dir:"* ]]; then
        continue
      fi
      for program in "$dir"/*; do
        if [[ -e "$program" && ! -e "$out/bin/''${program##*/}" ]]; then
          ln -s "$program" $out/bin/
        fi
      done
    done

    {
      cat ${./dev-shell-env.bash}
      ${forEachVariable ''
        value="''${!name}"
        case "$name" in
          ${pattern ignored}) continue ;;
          ${pattern always}) ;;
          *)
            if [[ -n "''${baseline[$name]+x}" && "''${baseline[$name]}" == "$value" ]]; then
              continue
            fi
            ;;
        esac
        # Lists: without the entries in the build directory.
        case "$name" in
          ${pattern flagLists})
            value=$(sed -E ":a; s@(^| )(-(I|L|F|B|isystem|idirafter|iquote|iframework|rpath|rpath-link) ?)?$NIX_BUILD_TOP(/[^ ]*)?( |\$)@ @; ta" <<< "$value")
            ;;
          ${pattern searchPaths})
            value=$(sed -E ":a; s@(^|:)$NIX_BUILD_TOP(/[^:]*)?(:|\$)@:@; ta; s@^:+@@; s@:+\$@@" <<< "$value")
            if [[ -z "$value" ]]; then continue; fi
            ;;
        esac
        # A path in it, but not e.g. `/nix/store/…/build` (it is often `/build`).
        if [[ "$value" =~ (^|[:=[:space:]])(-[A-Za-z]+)?"$NIX_BUILD_TOP"($|[/:[:space:]]) ]]; then
          echo "crate2nix: not taking over $name, which refers to the build directory: $value" >&2
          continue
        fi
        case "$name" in
          ${pattern flagLists})
            # stdenv's seed for this build.
            value=$(sed -E 's/(^| )-frandom-seed=[^ ]*//g; s/^ +//; s/ +$//' <<< "$value")
            if [[ -n "$value" ]]; then
              printf '_crate2nix_add %s %q %q\n' "$name" " " "$value"
            fi
            ;;
          ${pattern searchPaths}) printf '_crate2nix_add %s : %q\n' "$name" "$value" ;;
          *) printf '_crate2nix_set %s %q\n' "$name" "$value" ;;
        esac
      ''}
      echo 'unset -f _crate2nix_add _crate2nix_set'
      echo 'unset _crate2nix_shell_vars _crate2nix_unset_vars'
    } > $out/share/crate2nix/dev-shell-env.bash
  '';
}
