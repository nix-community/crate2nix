{ lib, crate2nix }:
let
  overrides = crate2nix.searchCrateInOverriddenSrc {
    newSrc = attrs: { src = "/new"; };
    explicit = attrs: { src = "/new"; workspace_member = "."; };
    other = attrs: { buildInputs = [ ]; };
    nullItself = attrs: { src = "/new"; workspace_member = null; };
    unused = throw "an override of an unused crate is evaluated";
  };
  git = { workspace_member = "crates/foo"; };
in
{
  testNewSrcSearches = {
    expr = overrides.newSrc git;
    expected = { src = "/new"; workspace_member = null; };
  };
  testExplicitWorkspaceMemberWins = {
    expr = overrides.explicit git;
    expected = { src = "/new"; workspace_member = "."; };
  };
  testOtherOverridesUnchanged = {
    expr = overrides.other git;
    expected = { buildInputs = [ ]; };
  };
  testNotAGitCrate = {
    expr = overrides.newSrc { };
    expected = { src = "/new"; };
  };
  testNotRecordedStaysNull = {
    expr = overrides.newSrc { workspace_member = null; };
    expected = { src = "/new"; };
  };
  testOverrideReturnsNull = {
    expr = overrides.nullItself git;
    expected = { src = "/new"; workspace_member = null; };
  };
  # Lazy: the override of a crate that isn't built isn't evaluated.
  testLazy = {
    expr = builtins.attrNames overrides;
    expected = [ "explicit" "newSrc" "nullItself" "other" "unused" ];
  };
}
