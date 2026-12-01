{ inputs, lib, ... }: {
  imports = [
    inputs.devshell.flakeModule
  ];

  config.perSystem =
    { pkgs
    , ...
    }: {
      config.devshells.default = {
        # We do not use devshell's language/c.nix: it sets LIBRARY_PATH to
        # "-L$DEVSHELL_DIR/lib", which is not a search path, so linking against
        # libiconv fails on macOS.
        packages = with pkgs; [
          clang
        ] ++ lib.optional pkgs.stdenv.isDarwin (lib.getLib pkgs.libiconv);

        env = lib.optionals pkgs.stdenv.isDarwin [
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
