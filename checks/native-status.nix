# SPDX-License-Identifier: MIT OR Apache-2.0
{
  pkgs,
  nixidy,
  argoModule,
  untrustedModule,
}:
let
  env = nixidy.lib.mkEnv {
    inherit pkgs;
    modules = [
      argoModule
      untrustedModule
      ../examples/argo/values.nix
      {
        nixci.argo.workflows.jobRunner.status = {
          enable = true;
          binary = "/operator/cfrg";
          sha256 = builtins.concatStringsSep "" (builtins.genList (_: "a") 64);
          configFile = "/operator/status.toml";
          stateDirectory = "/state/status";
          runUrl = "https://ci.example/workflows/{{workflow.namespace}}/{{workflow.name}}";
          tokenSecrets.CFRG_STATUS_FORGEJO_TOKEN = {
            name = "status-token";
            key = "forgejo";
          };
        };
        nixci.untrustedCI = {
          enable = true;
          namespace = "ccid-untrusted-example";
          project = "default";
        };
      }
    ];
  };
in
pkgs.runCommand "native-status" { nativeBuildInputs = [ pkgs.yq-go ]; } ''
  template=${env.environmentPackage}/argo-workflows/WorkflowTemplate-ccid-job.yaml
  test "$(yq '.spec.entrypoint' "$template")" = reported-run
  test "$(yq '.spec.onExit' "$template")" = status-complete
  test "$(yq '.spec.templates[] | select(.name == "status-pending") | .container.args[] | contains("status --commit")' "$template")" = true
  test "$(yq '[.spec.templates[] | select(.name == "run") | .container.env[] | select(.valueFrom.secretKeyRef)] | length' "$template")" = 0
  test "$(yq '[.spec.templates[] | select(.name == "status-complete") | .container.env[] | select(.valueFrom.secretKeyRef)] | length' "$template")" = 1
  namespace=${env.environmentPackage}/ccid-untrusted/Namespace-ccid-untrusted-example.yaml
  test "$(yq '.metadata.labels."pod-security.kubernetes.io/enforce"' "$namespace")" = restricted
  network=${env.environmentPackage}/ccid-untrusted/NetworkPolicy-deny-network.yaml
  test "$(yq '.spec.egress | length' "$network")" = 0
  test "$(yq '.spec.ingress | length' "$network")" = 0
  quota=${env.environmentPackage}/ccid-untrusted/ResourceQuota-ccid-untrusted.yaml
  test "$(yq '.spec.hard.secrets' "$quota")" = 0
  touch "$out"
''
