{ lib, pkgs, mkCheck, ... }:
let
  nextest = import ./nextest.nix { inherit lib mkCheck; };
in
{
  # Two derivations: the tests in tests/db.rs, with a PostgreSQL server, and
  # all other ones, without it.
  crates.nextest-server.checks = nextest.groupChecks {
    db = {
      filter = "binary(db)";
      inputs = [ pkgs.postgresql pkgs.postgresqlTestHook ];
      env.PGDATABASE = "nextest_server";
    };
  };
}
