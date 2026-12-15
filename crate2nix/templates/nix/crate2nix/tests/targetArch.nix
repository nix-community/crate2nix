{ lib, pkgs, crate2nix }:
let
  # `target_arch` as `rustc --print cfg --target <target>` prints it. (rustc has
  # no i486 or powerpcle targets; for those, the family name is assumed.)
  arch = system: (crate2nix.makeDefaultTarget (lib.systems.elaborate system)).arch;
in
{
  testArchI686 = {
    expr = arch "i686-linux";
    expected = "x86";
  };
  testArchI586 = {
    expr = arch { config = "i586-unknown-linux-gnu"; };
    expected = "x86";
  };
  testArchI686Windows = {
    expr = arch { config = "i686-w64-mingw32"; };
    expected = "x86";
  };
  testArchX86_64 = {
    expr = arch "x86_64-linux";
    expected = "x86_64";
  };
  testArchAarch64 = {
    expr = arch "aarch64-darwin";
    expected = "aarch64";
  };
  testArchAarch64BigEndian = {
    expr = arch { config = "aarch64_be-unknown-linux-gnu"; };
    expected = "aarch64";
  };
  testArchArmv7 = {
    expr = arch "armv7l-linux";
    expected = "arm";
  };
  testArchMips = {
    expr = arch "mips-linux";
    expected = "mips";
  };
  testArchMipsel = {
    expr = arch "mipsel-linux";
    expected = "mips";
  };
  testArchMips64el = {
    expr = arch "mips64el-linux";
    expected = "mips64";
  };
  testArchPowerpc64le = {
    expr = arch "powerpc64le-linux";
    expected = "powerpc64";
  };
  testArchPowerpcle = {
    expr = arch { config = "powerpcle-unknown-linux-gnu"; };
    expected = "powerpc";
  };
  testArchRiscv64 = {
    expr = arch "riscv64-linux";
    expected = "riscv64";
  };
  testArchWasm32 = {
    expr = arch "wasm32-wasi";
    expected = "wasm32";
  };

  # A custom target spec already uses rustc's names and is not remapped.
  testArchCustomTargetSpec = {
    expr = arch {
      config = "i686-unknown-linux-gnu";
      rust.platform = {
        arch = "x86_64";
        os = "linux";
        vendor = "unknown";
        target-family = [ "unix" ];
      };
      rust.rustcTarget = "i686-custom";
    };
    expected = "x86_64";
  };

  testArchOverride =
    let
      crate2nixOverride = pkgs.callPackage ./cargoNixInternal.nix { extraTargetFlags.arch = "custom"; };
    in
    {
      expr = (crate2nixOverride.makeDefaultTarget (lib.systems.elaborate "i686-linux")).arch;
      expected = "custom";
    };

  # As rendered for `[target.'cfg(target_arch = "x86")'.dependencies]`.
  testTargetArchX86Dependency =
    let
      deps = [
        {
          name = "dep";
          packageId = "dep";
          target = { target, features }: ("x86" == target."arch" or null);
        }
      ];
      enabled = system: map (d: d.name) (crate2nix.filterEnabledDependencies {
        dependencies = deps;
        features = [ ];
        target = crate2nix.makeDefaultTarget (lib.systems.elaborate system);
      });
    in
    {
      expr = [ (enabled "i686-linux") (enabled "x86_64-linux") ];
      expected = [ [ "dep" ] [ ] ];
    };
}
