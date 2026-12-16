# Shared wrapper logic for the crate2nix binary.
# Takes the raw rootCrate derivation and wraps it with PATH, completions, etc.
{ pkgs ? (
    import (builtins.fetchTree (import ../nix/flakeInput.nix "nixpkgs")) { }
  )
, stdenv ? pkgs.stdenv
, lib ? pkgs.lib
, symlinkJoin ? pkgs.symlinkJoin
, makeWrapper ? pkgs.makeWrapper
, nix ? pkgs.nix
, cargo ? pkgs.cargo
, libsecret ? pkgs.libsecret
, nix-prefetch-git ? pkgs.nix-prefetch-git
, release ? true
  # The published commit that this is built from: `{ rev, narHash }`, e.g. the
  # flake's `self`. The wrapper passes it on, see `set_source`.
, sourceInfo ? null
  # The raw rootCrate.build derivation to wrap.
, rootCrate
}:
let
  crate2nix = rootCrate.overrideAttrs (attrs: {
    postInstall = lib.optionalString stdenv.hostPlatform.isLinux ''
      patchelf --add-needed ${libsecret}/lib/libsecret-1.so.0 $out/bin/crate2nix
    '';
  });
  set_templates = if release then "" else "--set TEMPLATES_DIR ${./templates}";
  # A Cargo.nix that doesn't embed crate2nix's library (`--no-embed-lib`)
  # fetches it from this commit by default. In the wrapper, so that a new
  # commit doesn't compile crate2nix again.
  set_source = lib.optionalString (sourceInfo != null)
    " --set CRATE2NIX_SOURCE_REV ${sourceInfo.rev} --set CRATE2NIX_SOURCE_NAR_HASH ${sourceInfo.narHash} ";
in
symlinkJoin {
  name = crate2nix.name;
  paths = [ crate2nix ];
  buildInputs = [ makeWrapper cargo ];
  meta = {
    description = "Nix build file generator for rust crates.";
    longDescription = ''
      Crate2nix generates nix files from Cargo.toml/lock files
      so that you can build every crate individually in a nix sandbox.
    '';
    homepage = "https://github.com/nix-community/crate2nix";
    license = lib.licenses.asl20;
    maintainers = [
      {
        github = "kolloch";
        githubId = 339354;
        name = "Peter Kolloch";
      }
      lib.maintainers.andir
      lib.maintainers.domenkozar
    ];
    mainProgram = "crate2nix";
    platforms = lib.platforms.all;
  };
  postBuild = ''
    # Fallback to built dependencies for cargo and nix-prefetch-url
    wrapProgram $out/bin/crate2nix ${set_templates}${set_source}\
      --suffix PATH ":" ${lib.makeBinPath [ cargo nix nix-prefetch-git ]}
    rm -rf $out/lib $out/bin/crate2nix.d
    mkdir -p \
      $out/share/bash-completion/completions \
      $out/share/zsh/vendor-completions
    $out/bin/crate2nix completions -s 'bash' -o $out/share/bash-completion/completions
    $out/bin/crate2nix completions -s 'zsh' -o $out/share/zsh/vendor-completions
  '';
}
