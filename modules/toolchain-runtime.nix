# SPDX-License-Identifier: MIT OR Apache-2.0
# Environment for vendor toolchains whose ELF interpreter is nix-ld.
{ config, lib, ... }:
let
  cfg = config.nixci.toolchainRuntime;
  absolutePath = lib.types.strMatching "/[^:[:space:]]+";
in
{
  options.nixci.toolchainRuntime = {
    enable = lib.mkEnableOption "host-backed nix-ld support for downloaded toolchains";
    loader = lib.mkOption {
      type = absolutePath;
      description = "Real glibc loader reachable inside each worker; not the nix-ld shim.";
    };
    libraryPath = lib.mkOption {
      type = lib.types.addCheck (lib.types.listOf absolutePath) (paths: paths != [ ]);
      description = "Worker-visible library directories, including the C++ and GCC runtimes.";
    };
    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      readOnly = true;
      description = "Environment shared by local CI agents and workflow containers. Mount the host store, loader shim and profiles separately, read-only. This does not set LD_LIBRARY_PATH, which would affect native Nix and musl programs.";
    };
  };
  config.nixci.toolchainRuntime.environment = lib.optionalAttrs cfg.enable {
    NIX_LD = cfg.loader;
    NIX_LD_LIBRARY_PATH = lib.concatStringsSep ":" cfg.libraryPath;
  };
}
