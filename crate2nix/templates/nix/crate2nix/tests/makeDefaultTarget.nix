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
}
