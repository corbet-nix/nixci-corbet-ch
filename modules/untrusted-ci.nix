# SPDX-License-Identifier: MIT OR Apache-2.0
# A separate, credential-free execution namespace. No trusted worker mounts.
{ config, lib, ... }:
let
  cfg = config.nixci.untrustedCI;
  object =
    kind: name: extra:
    builtins.toJSON (
      {
        apiVersion = "v1";
        inherit kind;
        metadata = {
          inherit name;
          namespace = cfg.namespace;
        };
      }
      // extra
    );
in
{
  options.nixci.untrustedCI = {
    enable = lib.mkEnableOption "an isolated namespace for approved contribution checks";
    namespace = lib.mkOption {
      type = lib.types.strMatching "ccid-untrusted-[a-z0-9-]+";
      description = "Dedicated namespace, never shared with trusted CI.";
    };
    project = lib.mkOption {
      type = lib.types.str;
      description = "Existing Argo CD project.";
    };
  };
  config = lib.mkIf cfg.enable {
    applications.ccid-untrusted = {
      inherit (cfg) namespace project;
      createNamespace = false;
      yamls = [
        (builtins.toJSON {
          apiVersion = "v1";
          kind = "Namespace";
          metadata = {
            name = cfg.namespace;
            labels = {
              "pod-security.kubernetes.io/enforce" = "restricted";
              "pod-security.kubernetes.io/audit" = "restricted";
              "pod-security.kubernetes.io/warn" = "restricted";
            };
          };
        })
        (object "ServiceAccount" "ccid-untrusted" { automountServiceAccountToken = false; })
        (object "ResourceQuota" "ccid-untrusted" {
          spec.hard = {
            pods = "1";
            "requests.cpu" = "2";
            "requests.memory" = "2Gi";
            "limits.cpu" = "2";
            "limits.memory" = "2Gi";
            "limits.ephemeral-storage" = "4Gi";
            secrets = "0";
            persistentvolumeclaims = "0";
            services = "0";
          };
        })
        (object "NetworkPolicy" "deny-network" {
          apiVersion = "networking.k8s.io/v1";
          spec = {
            podSelector = { };
            policyTypes = [
              "Ingress"
              "Egress"
            ];
            ingress = [ ];
            egress = [ ];
          };
        })
      ];
    };
  };
}
