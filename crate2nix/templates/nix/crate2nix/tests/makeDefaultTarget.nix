{ lib, pkgs, crate2nix }:
let
  # rustc's `target_env` for each target, from `rustc --print cfg --target ...`.
  #
  # Values are the expected env, or `{ system; env; }` for systems that
  # `lib.systems.elaborate` needs as an attribute set.
  expectedEnvs = {
    "x86_64-unknown-linux-gnu" = "gnu";
    "aarch64-unknown-linux-gnu" = "gnu";
    "armv7l-unknown-linux-gnueabihf" = "gnu";
    "x86_64-w64-mingw32" = "gnu";
    "x86_64-unknown-linux-musl" = "musl";
    "aarch64-unknown-linux-musl" = "musl";
    "armv7l-unknown-linux-uclibceabihf" = "uclibc";
    "mips-unknown-linux-uclibc" = "uclibc";
    "wasm32-wasi" = "p1";
    "wasm32-wasip1-threads" = {
      system = {
        config = "wasm32-unknown-wasi";
        rust.rustcTarget = "wasm32-wasip1-threads";
      };
      env = "p1";
    };
    "aarch64-apple-darwin" = "";
    "x86_64-apple-darwin" = "";
    "aarch64-unknown-linux-android" = "";
    "x86_64-unknown-freebsd" = "";
    "wasm32-unknown-none" = "";
  };
  expectedEnv = _: v: v.env or v;
  elaborate = name: v: lib.systems.elaborate (v.system or name);

  # The platform as elaborated by nixpkgs without `rust.platform.env`, as
  # before https://github.com/NixOS/nixpkgs/pull/531986.
  withoutRustEnv = platform: platform // {
    rust = platform.rust // {
      platform = builtins.removeAttrs platform.rust.platform [ "env" ];
    };
  };

  # The JSON mode's copy of the helper.
  buildFromJson = import ../../../../../lib/build-from-json.nix {
    inherit pkgs lib;
    src = null;
    resolvedJson = null;
  };

  templateEnv = platform: (crate2nix.makeDefaultTarget platform).env;
  envs = getEnv: f: lib.mapAttrs (name: v: getEnv (f (elaborate name v))) expectedEnvs;

  target = system: crate2nix.makeDefaultTarget (lib.systems.elaborate system);
  # A platform with the given rust target, like a cross `crossSystem`.
  withRustTarget = config: rustcTarget: { inherit config; rust = { inherit rustcTarget; }; };

  # The `target_has_atomic` values of `rustc --print cfg --target <target>`.
  upTo32 = [ "8" "16" "32" "ptr" ];
  upTo64 = [ "8" "16" "32" "64" "ptr" ];
  upTo128 = [ "8" "16" "32" "64" "128" "ptr" ];
  hasAtomic = system: (target system).has_atomic;
  # The platform with `rust.platform.target-has-atomic` set, as by nixpkgs
  # since https://github.com/NixOS/nixpkgs/pull/604722.
  withRustHasAtomic = hasAtomic: system:
    let
      platform = lib.systems.elaborate system;
    in
    platform // {
      rust = platform.rust // {
        platform = platform.rust.platform // { target-has-atomic = hasAtomic; };
      };
    };
in
{
  testEnvFromNixpkgs = {
    expr = envs templateEnv lib.id;
    expected = lib.mapAttrs expectedEnv expectedEnvs;
  };

  testEnvWithoutRustPlatformEnv = {
    expr = envs templateEnv withoutRustEnv;
    expected = lib.mapAttrs expectedEnv expectedEnvs;
  };

  testJsonEnvFromNixpkgs = {
    expr = envs buildFromJson.rustTargetEnv lib.id;
    expected = lib.mapAttrs expectedEnv expectedEnvs;
  };

  testJsonEnvWithoutRustPlatformEnv = {
    expr = envs buildFromJson.rustTargetEnv withoutRustEnv;
    expected = lib.mapAttrs expectedEnv expectedEnvs;
  };

  testEnvMsvcWithoutRustPlatformEnv =
    let
      platform = withoutRustEnv (lib.systems.elaborate {
        config = "x86_64-pc-windows-msvc";
        rust.rustcTarget = "x86_64-pc-windows-msvc";
      });
    in
    {
      expr = [ (templateEnv platform) (buildFromJson.rustTargetEnv platform) ];
      expected = [ "msvc" "msvc" ];
    };

  testEnvForRustPlatformEnv =
    let
      platform = lib.systems.elaborate {
        config = "x86_64-unknown-linux-gnu";
        rust.platform = {
          arch = "x86_64";
          os = "linux";
          vendor = "custom";
          target-family = [ "unix" ];
          env = "custom_env";
        };
      };
    in
    {
      expr = [ (templateEnv platform) (buildFromJson.rustTargetEnv platform) ];
      expected = [ "custom_env" "custom_env" ];
    };

  testHasAtomicX86_64Linux = {
    expr = hasAtomic "x86_64-linux";
    expected = upTo64;
  };
  testHasAtomicX86_64Darwin = {
    expr = hasAtomic "x86_64-darwin";
    expected = upTo128;
  };
  testHasAtomicX86_64Windows = {
    expr = hasAtomic { config = "x86_64-w64-mingw32"; };
    expected = upTo128;
  };
  testHasAtomicAarch64Linux = {
    expr = hasAtomic "aarch64-linux";
    expected = upTo128;
  };
  testHasAtomicAarch64Darwin = {
    expr = hasAtomic "aarch64-darwin";
    expected = upTo128;
  };
  testHasAtomicI686Linux = {
    expr = hasAtomic "i686-linux";
    expected = upTo64;
  };
  testHasAtomicArmv6l = {
    expr = hasAtomic "armv6l-linux";
    expected = upTo64;
  };
  testHasAtomicArmv7l = {
    expr = hasAtomic "armv7l-linux";
    expected = upTo64;
  };
  testHasAtomicArmv5tel = {
    expr = hasAtomic "armv5tel-linux";
    expected = upTo32;
  };
  testHasAtomicArmv5teBareMetal = {
    expr = hasAtomic (withRustTarget "arm-none-eabi" "armv5te-none-eabi");
    expected = [ ];
  };
  testHasAtomicThumbv6m = {
    expr = hasAtomic (withRustTarget "arm-none-eabi" "thumbv6m-none-eabi");
    expected = [ ];
  };
  testHasAtomicThumbv7m = {
    expr = hasAtomic (withRustTarget "arm-none-eabi" "thumbv7m-none-eabi");
    expected = upTo32;
  };
  testHasAtomicThumbv8mMain = {
    expr = hasAtomic (withRustTarget "arm-none-eabihf" "thumbv8m.main-none-eabihf");
    expected = upTo32;
  };
  testHasAtomicRiscv32imc = {
    expr = hasAtomic (withRustTarget "riscv32-none-elf" "riscv32imc-unknown-none-elf");
    expected = [ ];
  };
  testHasAtomicRiscv32imac = {
    expr = hasAtomic (withRustTarget "riscv32-none-elf" "riscv32imac-unknown-none-elf");
    expected = upTo32;
  };
  testHasAtomicRiscv32Linux = {
    expr = hasAtomic "riscv32-linux";
    expected = upTo32;
  };
  testHasAtomicRiscv64Linux = {
    expr = hasAtomic "riscv64-linux";
    expected = upTo64;
  };
  testHasAtomicWasm32 = {
    expr = hasAtomic lib.systems.examples.wasi32;
    expected = upTo64;
  };
  testHasAtomicMips = {
    expr = hasAtomic "mips-linux";
    expected = upTo32;
  };
  testHasAtomicMipsel = {
    expr = hasAtomic "mipsel-linux";
    expected = upTo32;
  };
  testHasAtomicPowerpc64le = {
    expr = hasAtomic "powerpc64le-linux";
    expected = upTo64;
  };
  testHasAtomicS390x = {
    expr = hasAtomic "s390x-linux";
    expected = upTo128;
  };
  testHasAtomicLoongarch64 = {
    expr = hasAtomic "loongarch64-linux";
    expected = upTo64;
  };
  testHasAtomicAvr = {
    expr = hasAtomic lib.systems.examples.avr;
    expected = [ ];
  };

  # A custom target spec's atomic widths win over the approximation.
  testHasAtomicFromTargetSpec = {
    expr = hasAtomic {
      config = "x86_64-unknown-linux-gnu";
      rust.platform = {
        arch = "x86_64";
        os = "linux";
        vendor = "unknown";
        target-family = [ "unix" ];
        max-atomic-width = 32;
      };
    };
    expected = [ "8" "16" "32" ];
  };
  testHasAtomicTargetSpecWithoutCas = {
    expr = hasAtomic {
      config = "arm-none-eabi";
      rust.platform = {
        arch = "arm";
        os = "none";
        vendor = "unknown";
        target-family = [ ];
        max-atomic-width = 32;
        atomic-cas = false;
      };
    };
    expected = [ ];
  };
  # Without `max-atomic-width`, rustc uses the target's pointer width.
  testHasAtomicTargetSpecPointerWidth = {
    expr = hasAtomic {
      config = "arm-none-eabi";
      rust.platform = {
        arch = "arm";
        os = "none";
        vendor = "unknown";
        target-family = [ ];
        target-pointer-width = "32";
      };
    };
    expected = upTo32;
  };
  testHasAtomicTargetSpecWithoutCasOrWidth = {
    expr = hasAtomic {
      config = "arm-none-eabi";
      rust.platform = {
        arch = "arm";
        os = "none";
        vendor = "unknown";
        target-family = [ ];
        target-pointer-width = "32";
        atomic-cas = false;
      };
    };
    expected = [ ];
  };
  # m68k-unknown-linux-gnu has max-atomic-width 32.
  testHasAtomicM68k = {
    expr = hasAtomic "m68k-linux";
    expected = upTo32;
  };

  # nixpkgs' `rust.platform.target-has-atomic` (scraped from rustc) wins
  # over the approximation, which gives upTo64 for x86_64-linux.
  testHasAtomicFromNixpkgs = {
    expr = (crate2nix.makeDefaultTarget (withRustHasAtomic [ "8" "16" ] "x86_64-linux")).has_atomic;
    expected = [ "8" "16" ];
  };
  # extraTargetFlags still overrides nixpkgs' value.
  testHasAtomicOverrideNixpkgs = {
    expr = ((pkgs.callPackage ./cargoNixInternal.nix {
      extraTargetFlags.has_atomic = [ "8" ];
    }).makeDefaultTarget (withRustHasAtomic [ "8" "16" ] "x86_64-linux")).has_atomic;
    expected = [ "8" ];
  };

  # extraTargetFlags overrides it.
  testHasAtomicOverride = {
    expr = ((pkgs.callPackage ./cargoNixInternal.nix {
      extraTargetFlags.has_atomic = [ "8" ];
    }).makeDefaultTarget (lib.systems.elaborate "x86_64-linux")).has_atomic;
    expected = [ "8" ];
  };

  # As rendered for `[target.'cfg(target_has_atomic = "64")'.dependencies]`
  # (e.g. by arkworks 0.5).
  testTargetHasAtomicDependency = {
    expr = map
      (system: map (d: d.packageId) (crate2nix.filterEnabledDependencies {
        target = target system;
        features = [ ];
        dependencies = [
          {
            name = "dep";
            packageId = "dep";
            target = { target, features }: (builtins.elem "64" (target."has_atomic" or [ ]));
          }
        ];
      }))
      [ "x86_64-linux" "mips-linux" ];
    expected = [ [ "dep" ] [ ] ];
  };
}
