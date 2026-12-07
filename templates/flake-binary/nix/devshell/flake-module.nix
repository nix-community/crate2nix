{ inputs, lib, ... }: {
  imports = [
    inputs.devshell.flakeModule
  ];

  config.perSystem =
    { pkgs
    , ...
    }: {
      config.devshells.default = {
        # We do not use devshell's language/c.nix: it does not set a usable
        # LIBRARY_PATH (older versions not at all, newer ones as
        # "-L$DEVSHELL_DIR/lib", which is not a search path), so linking
        # against libiconv fails on macOS. We set LIBRARY_PATH ourselves.
        packages = with pkgs; [
          clang
        ] ++ lib.optional pkgs.stdenv.hostPlatform.isDarwin (lib.getLib pkgs.libiconv);

        env = lib.optionals pkgs.stdenv.hostPlatform.isDarwin [
          {
            name = "LIBRARY_PATH";
            eval = "$DEVSHELL_DIR/lib";
          }
        ];

        commands = with pkgs; [
          { package = rust-toolchain; category = "rust"; }
        ];
      };
    };
}
