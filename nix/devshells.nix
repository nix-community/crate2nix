# The `crate2nix.addToDevshells` option of the flake-parts module
# (flake-module.nix, which declares it): adds the crates' `devInputs` to shells
# of devshell's flake-parts module, `devshells.<name>`
# (https://flake.parts/options/devshell.html). A `perSystem` module.
#
# devshell links the `packages` of a shell into one directory. It isn't based on
# stdenv, so it runs no setup hooks: with `devInputs` as `packages` only,
# pkg-config finds no library, the C compiler no header, and the variables of
# the crates are missing. dev-shell-env.nix runs the hooks in a build instead,
# and the shell loads what they set.
{ cargoNixExists }:
{ config, options, pkgs, lib, ... }:
let
  cfg = config.crate2nix;

  devEnv = import ./dev-shell-env.nix {
    inherit pkgs;
    devInputs = cfg.cargoNixResult.allWorkspaceMembersDevInputs or (throw
      "crate2nix: `crate2nix.addToDevshells` needs a Cargo.nix with `allWorkspaceMembersDevInputs`. Generate it again with the crate2nix of this flake input.");
  };

  shellModule = { config, ... }:
    let
      # The variables that the shell itself defines, which win. (devshell sets
      # them before it runs the `startup` steps.)
      namesOf = vars: lib.escapeShellArg (lib.concatMapStrings (var: " ${var.name}") vars + " ");
    in
    {
      config = lib.mkIf cargoNixExists {
        # Files of the user's packages win over those of the crates' inputs,
        # e.g. another `cargo`.
        packages = [ (lib.setPrio 100 devEnv) ];
        devshell.startup.crate2nix.text = ''
          _crate2nix_shell_vars=${namesOf config.env}
          _crate2nix_unset_vars=${namesOf (builtins.filter (var: var.unset) config.env)}
          source ${devEnv}/share/crate2nix/dev-shell-env.bash
        '';
      };
    };
in
{
  # The module system rejects definitions of options that aren't declared, even
  # with `mkIf false`, hence `optionalAttrs`.
  config =
    if options ? devshells then {
      devshells = lib.genAttrs cfg.addToDevshells (_: shellModule);
    } else
      lib.optionalAttrs (options ? devShells) {
        # Where the shells would be: `nix develop` and `nix flake check` fail.
        devShells = lib.mkIf (cfg.addToDevshells != [ ]) (throw ''
          crate2nix: `crate2nix.addToDevshells` adds to the shells of devshell's flake-parts module, which isn't imported. Add the input `devshell.url = "github:numtide/devshell"` and import `inputs.devshell.flakeModule`. For a shell with `mkShell`, use `inputsFrom` instead, see https://nix-community.github.io/crate2nix/30_building/60_dev_shell/'');
      };
}
