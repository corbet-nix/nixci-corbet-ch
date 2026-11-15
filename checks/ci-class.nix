# SPDX-License-Identifier: MIT OR Apache-2.0
# Evaluates modules/ci-class.nix against stub host options and reads the resulting values.
{ pkgs, module }:
let
  lib = pkgs.lib;
  stub =
    { lib, ... }:
    {
      options = {
        assertions = lib.mkOption { type = lib.types.listOf lib.types.anything; default = [ ]; };
        environment.etc = lib.mkOption { type = lib.types.attrsOf lib.types.anything; default = { }; };
        environment.systemPackages = lib.mkOption { type = lib.types.listOf lib.types.anything; default = [ ]; };
      };
    };
  evalWith =
    extra:
    (lib.evalModules { modules = [ stub module extra ]; }).config;
  failing = c: lib.filter (a: !a.assertion) c.assertions;
  instance = {
    nixci.ciClass.instances.ci-linux-0 = { };
  };
  full = evalWith {
    nixci.ciClass = {
      enable = true;
      dispatcher.package = pkgs.hello;
      instances.ci-linux-0 = { };
      instances.ci-win-0 = { labels = [ "windows" ]; guestOs = "windows"; };
    };
  };
  decl = builtins.fromJSON full.environment.etc."nixci/ci-class.json".text;

  cases = {
    "off by default: nothing written, nothing asserted" =
      let c = evalWith { }; in c.environment.etc == { } && c.assertions == [ ];
    "enabled without the dispatcher is refused (placeholder)" =
      lib.any (a: lib.hasInfix "dispatcher" a.message) (failing (evalWith (lib.recursiveUpdate { nixci.ciClass.enable = true; } instance)));
    "enabled without an instance is refused" =
      failing (evalWith { nixci.ciClass = { enable = true; dispatcher.package = pkgs.hello; }; }) != [ ];
    "a complete declaration raises no assertion" = failing full == [ ];
    "the declaration names the ci class" = decl.class == "ci";
    "instances carry labels and guest os" =
      decl.instances.ci-linux-0 == { labels = [ "linux" ]; guest_os = "linux"; }
      && decl.instances.ci-win-0 == { labels = [ "windows" ]; guest_os = "windows"; };
    "the dispatcher is installed when set" = full.environment.systemPackages == [ pkgs.hello ];
  };
  failed = lib.attrNames (lib.filterAttrs (_: ok: !ok) cases);
in
pkgs.runCommand "nixci-ci-class-check" { } (
  if failed == [ ] then
    ''echo "${toString (lib.length (lib.attrNames cases))} ci-class checks passed" > $out''
  else
    ''
      echo "ci-class checks FAILED:" >&2
      ${lib.concatMapStringsSep "\n" (n: "echo ' - ${n}' >&2") failed}
      exit 1
    ''
)
