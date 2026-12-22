{ pkgs, ... }:
{
  crates.dev_inputs.env.APP_GREETING = "hello from the config";
  crates.native_dep = {
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [ pkgs.zlib ];
  };
  crates.dev_dep = {
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [ pkgs.lz4 ];
  };
  crates.codegen.buildPlatform.env.CODEGEN_TEMPLATE = "it's $generated";
  crates.tool = {
    env.TOOL_MODE = "release";
    # Only in the shell.
    devInputs.env.TOOL_MODE = "development";
    devInputs.inputs = [ pkgs.hello ];
  };
}
