# SPDX-License-Identifier: MIT OR Apache-2.0
# Exact staged repository jobs, shared with the scheduler adapters.
{ config, lib, ... }:
let
  cfg = config.nixci.argo;
  inherit (lib)
    mkOption
    mkEnableOption
    mkIf
    types
    ;
  reporter = cfg.workflows.jobRunner.status;
  statusTemplate = name: state: {
    inherit name;
    container = {
      inherit (cfg.workflows.jobRunner) image volumeMounts;
      resources = {
        requests = {
          cpu = "50m";
          memory = "64Mi";
        };
        limits = {
          cpu = "1";
          memory = "256Mi";
        };
      };
      command = [
        cfg.workflows.jobRunner.shell
        "-ceu"
      ];
      args = [
        ''
          set -o pipefail
          printf '%s  %s\n' "$CFRG_STATUS_BINARY_SHA256" "$CFRG_STATUS_BINARY" | sha256sum --check --strict
          state=${state}
          if [ "$state" = terminal ]; then
            state=failure
            if [ "$WORKFLOW_STATUS" = Succeeded ]; then state=success; fi
          fi
          "$CFRG_STATUS_BINARY" status --commit "$(printf '%s' "$CCID_JOB_REQUEST" | jq -er .commit)" \
            --name "ccid/$(printf '%s' "$CCID_JOB_REQUEST" | jq -er .job)" \
            --url "$CFRG_STATUS_RUN_URL" --started "$(date -d "$WORKFLOW_CREATED" +%s)" --state "$state"
        ''
      ];
      env =
        lib.mapAttrsToList (name: value: { inherit name value; }) (
          config.nixci.toolchainRuntime.environment
          // cfg.workflows.jobRunner.environment
          // {
            CCID_JOB_REQUEST = "{{workflow.parameters.request}}";
            CFRG_STATUS_BINARY = reporter.binary;
            CFRG_STATUS_BINARY_SHA256 = reporter.sha256;
            CFRG_STATUS_CONFIG = reporter.configFile;
            CFRG_STATUS_STATE_DIR = reporter.stateDirectory;
            CFRG_STATUS_RUN_URL = reporter.runUrl;
            WORKFLOW_CREATED = "{{workflow.creationTimestamp}}";
            WORKFLOW_STATUS = if state == "terminal" then "{{workflow.status}}" else "";
          }
        )
        ++ lib.mapAttrsToList (name: ref: {
          inherit name;
          valueFrom.secretKeyRef = ref;
        }) reporter.tokenSecrets;
      securityContext = {
        allowPrivilegeEscalation = false;
        capabilities.drop = [ "ALL" ];
      };
    };
  };
  resourcesType = types.submodule {
    options = {
      requests = mkOption {
        type = types.attrsOf types.str;
        default = { };
      };
      limits = mkOption {
        type = types.attrsOf types.str;
        default = { };
      };
    };
  };
in
{
  imports = [ ./toolchain-runtime.nix ];
  options.nixci.argo.workflows = {
    jobRunner = {
      enable = mkEnableOption "a ccid WorkflowTemplate for exact staged jobs";
      name = mkOption {
        type = types.str;
        default = "ccid-job";
        description = "WorkflowTemplate name.";
      };
      image = mkOption {
        type = types.str;
        description = "Runner image; required tools must already exist in it or in mounted paths.";
      };
      shell = mkOption {
        type = types.str;
        default = "bash";
        description = "Existing shell used by the checksum-verifying launcher.";
      };
      environment = mkOption {
        type = types.attrsOf types.str;
        default = { };
        description = "Runner environment, without credentials.";
      };
      volumes = mkOption {
        type = types.listOf types.attrs;
        default = [ ];
        description = "Kubernetes volumes supplied by the deployment.";
      };
      volumeMounts = mkOption {
        type = types.listOf types.attrs;
        default = [ ];
        description = "Runner mounts for staged inputs, tools and caches.";
      };
      securityContext = mkOption {
        type = types.attrs;
        default = { };
        description = "Pod security context.";
      };
      resources = mkOption {
        type = resourcesType;
        description = "Explicit runner resource requests and limits.";
      };
      priorityClassName = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Optional existing pod priority class.";
      };
      status = {
        enable = mkEnableOption "separate native-status entry and exit containers";
        binary = mkOption {
          type = types.str;
          default = "";
          description = "Trusted mounted cfrg binary (cfrg status).";
        };
        sha256 = mkOption {
          type = types.str;
          default = "";
          description = "Verified reporter binary SHA-256.";
        };
        configFile = mkOption {
          type = types.str;
          default = "";
          description = "Trusted mounted status target configuration.";
        };
        stateDirectory = mkOption {
          type = types.str;
          default = "";
          description = "Persistent shared reporter pacing/journal directory.";
        };
        runUrl = mkOption {
          type = types.str;
          default = "";
          description = "HTTPS run URL; may include workflow.name/namespace variables.";
        };
        tokenSecrets = mkOption {
          type = types.attrsOf (
            types.submodule {
              options = {
                name = mkOption { type = types.str; };
                key = mkOption { type = types.str; };
              };
            }
          );
          default = { };
          description = "Reporter-only environment variables mapped to existing Kubernetes secret keys.";
        };
      };
    };
  };
  config = mkIf (cfg.workflows.enable && cfg.workflows.jobRunner.enable) {
    nixci.argo.workflows.jobRunner.environment = config.nixci.toolchainRuntime.environment;
    applications.argo-workflows = {
      yamls = lib.optional cfg.workflows.jobRunner.enable (
        builtins.toJSON {
          apiVersion = "argoproj.io/v1alpha1";
          kind = "WorkflowTemplate";
          metadata = {
            name = cfg.workflows.jobRunner.name;
            namespace = cfg.workflowNamespace;
          };
          spec = {
            entrypoint = if reporter.enable then "reported-run" else "run";
            serviceAccountName = cfg.workflows.serviceAccountName;
            activeDeadlineSeconds = 1800;
            securityContext = cfg.workflows.jobRunner.securityContext;
            volumes = cfg.workflows.jobRunner.volumes;
            arguments.parameters = map (name: { inherit name; }) [
              "request"
              "binary"
              "binary-sha256"
            ];
            templates = [
              {
                name = "run";
                container = {
                  inherit (cfg.workflows.jobRunner) image resources volumeMounts;
                  command = [
                    cfg.workflows.jobRunner.shell
                    "-ceu"
                  ];
                  args = [
                    ''
                      set -o pipefail
                      printf '%s  %s\n' "$CCID_BINARY_SHA256" "$CCID_BINARY" | sha256sum --check --strict
                      request_file=$(mktemp)
                      trap 'rm -f -- "$request_file"' EXIT
                      printf '%s\n' "$CCID_JOB_REQUEST" > "$request_file"
                      "$CCID_BINARY" execute-job --request "$request_file"
                    ''
                  ];
                  env =
                    lib.mapAttrsToList (name: value: { inherit name value; }) cfg.workflows.jobRunner.environment
                    ++ [
                      {
                        name = "CCID_JOB_REQUEST";
                        value = "{{workflow.parameters.request}}";
                      }
                      {
                        name = "CCID_BINARY";
                        value = "{{workflow.parameters.binary}}";
                      }
                      {
                        name = "CCID_BINARY_SHA256";
                        value = "{{workflow.parameters.binary-sha256}}";
                      }
                    ];
                  securityContext = {
                    allowPrivilegeEscalation = false;
                    capabilities.drop = [ "ALL" ];
                  };
                };
              }
            ]
            ++ lib.optionals reporter.enable [
              {
                name = "reported-run";
                steps = [
                  [
                    {
                      name = "pending";
                      template = "status-pending";
                    }
                  ]
                  [
                    {
                      name = "execute";
                      template = "run";
                    }
                  ]
                ];
              }
              (statusTemplate "status-pending" "pending")
              (statusTemplate "status-complete" "terminal")
            ];
          }
          // lib.optionalAttrs reporter.enable {
            onExit = "status-complete";
          }
          // lib.optionalAttrs (cfg.workflows.jobRunner.priorityClassName != null) {
            podPriorityClassName = cfg.workflows.jobRunner.priorityClassName;
          };
        }
      );

    };
  };
}
