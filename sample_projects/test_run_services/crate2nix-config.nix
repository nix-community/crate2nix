# The example of "A test that needs a database" in
# docs/src/content/docs/30_building/36_crate2nix_config.md. Keep them in sync.
{ pkgs, lib, ... }:
{
  # The check that runs the tests.
  crates.my_server.checks.tests.enable = true;

  # Fixtures in the test source only: the tests are compiled from it and run
  # in a writable copy of it, and changing a fixture doesn't rebuild `build`.
  # `mkDefault`, as `test.build.src` would conflict with it otherwise. (`src`
  # replaces the crate's default source, without crate2nix's source filter.)
  crates.my_server.src = lib.mkDefault (lib.fileset.toSource {
    root = ./crates/my_server;
    fileset = lib.fileset.difference ./crates/my_server ./crates/my_server/tests/fixtures;
  });
  crates.my_server.test = {
    build.src = lib.fileset.toSource {
      root = ./crates/my_server;
      fileset = ./crates/my_server;
    };

    run."*".env.RUST_LOG = "debug";
    run.lib."*".flags = [ "--skip" "slow" ];

    # The integration test `tests/api.rs`, with a PostgreSQL server in the
    # sandbox. nixpkgs' postgresqlTestHook starts it before the tests, with
    # the database PGDATABASE, sets PGHOST and PGUSER, and stops it after
    # them.
    run.integration.api = {
      inputs = [ pkgs.postgresql pkgs.postgresqlTestHook ];
      env.PGDATABASE = "api_test";
      # Runs when the server is up.
      preRun = "psql -v ON_ERROR_STOP=1 -f tests/fixtures/schema.sql";
      flags = [ "--test-threads=1" ];
    };
  };
}
