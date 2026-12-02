{ lib, crate2nix }:
let
  # rustc's `target_env` for each target, from `rustc --print cfg --target ...`.
  expectedEnvs = {
    "x86_64-unknown-linux-gnu" = "gnu";
    "aarch64-unknown-linux-gnu" = "gnu";
    "armv7l-unknown-linux-gnueabihf" = "gnu";
    "x86_64-w64-mingw32" = "gnu";
    "x86_64-unknown-linux-musl" = "musl";
    "aarch64-unknown-linux-musl" = "musl";
    "wasm32-wasi" = "p1";
    "aarch64-apple-darwin" = "";
    "x86_64-apple-darwin" = "";
    "aarch64-unknown-linux-android" = "";
    "x86_64-unknown-freebsd" = "";
    "wasm32-unknown-none" = "";
  };
  # The platform as elaborated by nixpkgs without `rust.platform.env`, as
  # before https://github.com/NixOS/nixpkgs/pull/531986.
  withoutRustEnv = platform: platform // {
    rust = platform.rust // {
      platform = builtins.removeAttrs platform.rust.platform [ "env" ];
    };
  };
  envs = f: lib.mapAttrs (system: _: (crate2nix.makeDefaultTarget (f (lib.systems.elaborate system))).env) expectedEnvs;
in
{
  testEnvFromNixpkgs = {
    expr = envs lib.id;
    expected = expectedEnvs;
  };

  testEnvWithoutRustPlatformEnv = {
    expr = envs withoutRustEnv;
    expected = expectedEnvs;
  };

  testEnvMsvcWithoutRustPlatformEnv = {
    expr = (crate2nix.makeDefaultTarget (withoutRustEnv (lib.systems.elaborate {
      config = "x86_64-pc-windows-msvc";
      rust.rustcTarget = "x86_64-pc-windows-msvc";
    }))).env;
    expected = "msvc";
  };

  testEnvForRustPlatformEnv = {
    expr = (crate2nix.makeDefaultTarget (lib.systems.elaborate {
      config = "x86_64-unknown-linux-gnu";
      rust.platform = {
        arch = "x86_64";
        os = "linux";
        vendor = "custom";
        target-family = [ "unix" ];
        env = "custom_env";
      };
    })).env;
    expected = "custom_env";
  };
}
