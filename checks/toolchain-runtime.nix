# SPDX-License-Identifier: MIT OR Apache-2.0
{
  pkgs,
  nixidy,
  argoModule,
}:
let
  inherit (pkgs) lib;
  evaluate =
    values:
    (lib.evalModules {
      modules = [
        ../modules/toolchain-runtime.nix
        { nixci.toolchainRuntime = values; }
      ];
    }).config.nixci.toolchainRuntime.environment;
  values = {
    enable = true;
    loader = "/example/profile/lib/ld.so";
    libraryPath = [
      "/example/profile/lib"
      "/example/extra/lib"
    ];
  };
  expected = {
    NIX_LD = values.loader;
    NIX_LD_LIBRARY_PATH = "/example/profile/lib:/example/extra/lib";
  };
  rejects =
    overrides: !(builtins.tryEval (builtins.deepSeq (evaluate (values // overrides)) true)).success;
  env = nixidy.lib.mkEnv {
    inherit pkgs;
    modules = [
      argoModule
      ../examples/argo/values.nix
      {
        nixci.toolchainRuntime = values;
        nixci.argo.workflows.jobRunner.environment.EXAMPLE = "preserved";
      }
    ];
  };
in
assert evaluate { } == { };
assert evaluate values == expected;
assert rejects { loader = "relative/ld.so"; };
assert rejects { libraryPath = [ ]; };
assert rejects { libraryPath = [ "/one:/two" ]; };
pkgs.runCommand "toolchain-runtime" { nativeBuildInputs = [ pkgs.yq-go ]; } ''
  template=${env.environmentPackage}/argo-workflows/WorkflowTemplate-ccid-job.yaml
  test "$(yq '.spec.templates[0].container.env[] | select(.name == "NIX_LD") | .value' "$template")" = '${expected.NIX_LD}'
  test "$(yq '.spec.templates[0].container.env[] | select(.name == "NIX_LD_LIBRARY_PATH") | .value' "$template")" = '${expected.NIX_LD_LIBRARY_PATH}'
  test "$(yq '.spec.templates[0].container.env[] | select(.name == "EXAMPLE") | .value' "$template")" = preserved
  test "$(yq '[.spec.templates[0].container.env[] | select(.name == "LD_LIBRARY_PATH")] | length' "$template")" = 0
  touch "$out"
''
