# nixci

`nixci` declares a continuous-integration platform as Nix options: the git forge that holds the
code, the CI server that decides what runs, the artifact cache that holds the results, the
controller that reconciles runner pools, the runners that execute pipeline steps, and scheduled
jobs. Every workload is classified as part of a **control plane** (credentials, no repository code)
or an **execution plane** (repository code, one narrow credential).

The cluster surface is a module for the [nixk3s](https://github.com/corbet-nix/nixk3s-corbet-ch)
app grammar: it defines into `nixk3s.apps` and renders no Kubernetes object itself. Additional
`nixidy` modules declare Argo Workflows and Argo Events, an isolated namespace for untrusted
contribution checks, and a host-backed toolchain environment. Host modules publish client package
lists (the catalogue is empty on purpose) and install them on NixOS, and a NixOS module schedules
bounded periodic `cfrg` forge reconciliation.

## Flake outputs

| Output | Contents |
|---|---|
| `nixidyModules.nixci`, `nixidyModules.default` | `modules/cluster.nix`: forges, servers, caches, controllers, runners and jobs. |
| `nixidyModules.repositoryPolicy` | `modules/repositories.nix`: the value-only `nixci.delivery` policy. |
| `nixidyModules.argo` | `modules/argo.nix`: Argo Workflows and Argo Events; imports the job-runner and toolchain-runtime modules. |
| `nixidyModules."untrusted-ci"` | `modules/untrusted-ci.nix`: the `nixci.untrustedCI` namespace. |
| `nixidyModules.toolchainRuntime` | `modules/toolchain-runtime.nix`: the standalone `nixci.toolchainRuntime` environment. |
| `nixosModules.nixci`, `nixosModules.default` | `modules/nixos.nix`: NixOS client backend. |
| `nixosModules.reconciliation` | `modules/reconciliation.nix`: periodic `cfrg` reconciliation. |
| `nixosModules.ciClass` | `modules/ci-class.nix`: the `ci` cwld class deployment hook. |
| `systemManagerModules.nixci`, `systemManagerModules.default` | `modules/clients.nix`: client policy and package-name lists, also the Arch backend. |
| `packages.<system>.cwld` | The `cwld` binary built from the pinned `cwld-src` input. |
| `packages.x86_64-linux.forgejo-runner-darwin`, `.forgejo-runner-freebsd`, `.git-lfs-darwin` | Go cross-builds of nixpkgs' `forgejo-runner` (macOS and FreeBSD guests) and `git-lfs` (macOS guest) for `amd64`, which a VM driver copies onto the build guest. Nothing runs on the build host. |
| `lib.clientsPolicy`, `lib.repositoryPolicy`, `lib.cluster`, `lib.argo`, `lib.systems`, `lib.clients` | Module and catalogue values for consumers that compose them directly. |
| `checks.<system>.<name>` | The checks listed under [Checks and tests](#checks-and-tests). |
| `formatter.<system>` | `nixfmt-rfc-style`. |

Systems are `x86_64-linux` and `aarch64-linux`.

## Family context

This repository is one of the `nix*` repositories that each own one concern of a NixOS fleet.

Flake inputs that are family repositories:

| Input | Use |
|---|---|
| `nixk3s` | The app grammar (`nixk3s.apps`, `nixk3s.addressing`, `lib.mkConsumerModule`) that the cluster module defines into. Checks-only. |
| `nixidy` | The renderer (`nixidy.lib.mkEnv`) used to render and check the cluster and Argo modules. Checks-only. |
| `cwld-src` | Non-flake source used to build `packages.<system>.cwld`. |

`nixpkgs` also follows through. No sibling `nix*` repository in the family currently lists `nixci`
as a flake input.

## Usage

The cluster module must be composed into a `nixidy` environment together with the nixk3s app
grammar. The grammar declares `nixk3s.apps`, so importing `nixci` alone fails with an unknown
option rather than rendering Kubernetes objects itself.

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixidy.url = "github:arnarg/nixidy";
    nixk3s.url = "git+https://git.corbet.ch/corbet-nix/nixk3s-corbet-ch.git";
    nixci.url = "git+https://git.corbet.ch/corbet-nix/nixci-corbet-ch.git";
  };

  outputs = { self, nixpkgs, nixidy, nixk3s, nixci }: {
    envs.example = nixidy.lib.mkEnv {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      modules = [
        nixk3s.nixidyModules.apps
        nixk3s.nixidyModules.addressing
        nixci.nixidyModules.nixci
        ./values.nix
      ];
    };
  };
}
```

A minimal `values.nix` with one forge, one CI server and one warm runner:

```nix
{
  nixidy.target.repository = "https://example.org/example-org/gitops.git";
  nixidy.target.branch = "main";

  nixci.platform = {
    controlNamespace = "ci-control";
    executionNamespace = "ci-runners";
    project = "ci";
  };

  nixci.forges.forge = {
    forge = "forgejo";
    version = "0.0.0";
    slot = 64;
    exposure = "public";
    createNamespace = true;
    state = {
      data.hostPath = "/srv/ci/forge/data";
      config.hostPath = "/srv/ci/forge/config";
      lfs.hostPath = "/srv/ci/forge/lfs";
    };
  };

  nixci.servers.server = {
    server = "crow";
    version = "0.0.0";
    slot = 65;
    exposure = "nb";
    forge = "forge";
    forgeUrl = "https://forge.example.org";
    state.data.hostPath = "/srv/ci/server";
    credentials = {
      forgeClient = { secret = "ci-control-secrets"; key = "forge-client"; };
      forgeSecret = { secret = "ci-control-secrets"; key = "forge-secret"; };
      agentSecret = { secret = "ci-control-secrets"; key = "agent-secret"; };
    };
  };

  nixci.runners.builder = {
    runner = "crow-agent";
    version = "0.0.0";
    serves = "server";
    createNamespace = true;
    state.workspaces.hostPath = "/srv/ci/workspaces";
    credentials.agentSecret = { secret = "ci-runner-secrets"; key = "agent-secret"; };
  };
}
```

On a NixOS host, import the client backend:

```nix
{
  imports = [ inputs.nixci.nixosModules.nixci ];
  nixci.clients = { };
}
```

## Options

All options live under `nixci`. In the cluster module, `<name>` is a declaration name chosen by the
consumer; the catalogue selector option (`forge`, `server`, `cache`, `controller`, `runner`)
chooses the software. The cluster roots are generated by `nixk3s.lib.mkConsumerModule`; the
options below are the ones this repository declares into it.

### `nixci.platform`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.platform.controlNamespace` | string | required | Namespace for every control-plane workload. |
| `nixci.platform.executionNamespace` | string | required | Namespace for every execution-plane workload; must differ when both planes are declared. |
| `nixci.platform.clusterDomain` | string | `"cluster.local"` | Internal DNS domain used to derive the server address runners dial. |
| `nixci.platform.project` | string | `"default"` | Default delivery project for workload Applications. |
| `nixci.platform.origin` | null or string | `null` | Origin name handed to the nixk3s band model for grammar-rendered slots; unset means no band-model checks. |

### Cluster workload selectors

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.forges.<name>.forge` | enum: `forgejo`, `gitea`, `github` | required | Catalogue forge entry. `github` is the reference entry. |
| `nixci.servers.<name>.server` | enum: `crow`, `woodpecker` | required | Catalogue CI server entry. |
| `nixci.caches.<name>.cache` | enum: `nar-http`, `attic` | required | Catalogue cache entry. |
| `nixci.controllers.<name>.controller` | enum: `arc` | required | Catalogue controller entry. |
| `nixci.runners.<name>.runner` | enum: `crow-agent`, `woodpecker-agent`, `gha-scale-set`, `container-agent` | required | Catalogue runner entry. |

### Shared workload options

These apply to `nixci.forges.<name>`, `nixci.servers.<name>`, `nixci.caches.<name>`,
`nixci.controllers.<name>`, `nixci.runners.<name>` and `nixci.jobs.<name>`.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `...<name>.enable` | bool | `true` | Whether to render the workload; declaring the attribute declares the workload. |
| `...<name>.project` | string | `config.nixci.platform.project` | Delivery project of the workload's Application. |
| `...<name>.createNamespace` | bool | `false` | Whether this workload anchors its plane's namespace. Refused on chart-delivered workloads. |
| `...<name>.version` | null or string | `null` | Image tag for image delivery; required for image delivery and refused for chart delivery. |
| `...<name>.image` | null or string | `null` | Whole image reference replacing catalogue repository plus `version`. |
| `...<name>.state` | attribute set of backing submodule | `{ }` | Backing for every directory the software cannot lose; all catalogue keys must be present. |
| `...<name>.caches` | attribute set of backing submodule | `{ }` | Backing for reconstructible cache directories; optional. |
| `...<name>.credentials` | attribute set of credential submodule | `{ }` | Credential role to existing Secret and key. |
| `...<name>.envFromSecrets` | list of string | `[ ]` | Existing Secrets loaded wholesale into the environment. |
| `...<name>.env` | attribute set of string | `{ }` | Extra plain environment merged over the catalogue's. |
| `...<name>.args` | list of string | `[ ]` | Extra entrypoint arguments appended to the catalogue's. |
| `...<name>.manifests` | list of string | `[ ]` | Whole YAML objects delivered under the workload's Application. |

Control-plane roots (`forges`, `servers`, `caches`, `controllers`, `jobs`) add:

| Option | Type | Default | Purpose |
|---|---|---|---|
| `...<name>.exposure` | enum: `internal`, `nb`, `public` | `"internal"` | Reachability class for grammar-rendered workloads. |
| `...<name>.slot` | null or unsigned integer | `null` | Fleet slot claimed by the workload. |

`nixci.runners.<name>` has neither `exposure` nor `slot`, and no `namespace` or `replicas`
option exists on any root. Writing one is an unknown-option error.

### Root-specific options

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.servers.<name>.forge` | string | required | Declared forge the server authenticates through. |
| `nixci.servers.<name>.forgeUrl` | null or string | `null` | Public URL of a self-hosted forge for the OAuth handshake. |
| `nixci.runners.<name>.serves` | null or string | `null` | Declared server or forge this runner connects to; `null` for an external control plane. |
| `nixci.runners.<name>.controller` | null or string | `null` | Declared control-plane controller that reconciles this pool. |
| `nixci.jobs.<name>.schedule` | string | required | When the scheduled job fires, in the notation of its delivered object. |

### Backing and credential submodules

| Option | Type | Default | Purpose |
|---|---|---|---|
| `<backing>.claim` | null or string | `null` | Name of an existing PersistentVolumeClaim. |
| `<backing>.hostPath` | null or string | `null` | Node path backing the directory. |
| `<backing>.hostPathType` | enum: `Directory`, `DirectoryOrCreate` | `"Directory"` | Whether a missing node path is an error or is created. |
| `<credential>.secret` | string | required | Name of an existing Secret. |
| `<credential>.key` | string | required | Key inside that Secret. |

### `nixci.delivery`

`nixci.delivery` is the value-only repository placement policy. It produces `policy` and `json`
for `cfrg` and does not create repositories or provide credentials.

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.delivery.admission.memoryReserveMiB` | null or positive integer | `null` | Optional `CI_MIN_AVAILABLE_MB` memory reserve for a worker. |
| `nixci.delivery.admission.ioFullAvg10` | null or number in `(0, 100]` | `null` | Optional `CI_MAX_IO_PSI_AVG10` ceiling for Linux full I/O PSI. |
| `nixci.delivery.admissionEnvironment` | attribute set of string | read-only | Runtime admission variables derived from the limits above. |
| `nixci.delivery.freeOnly` | bool | `true` | Refuse paid CI declarations. |
| `nixci.delivery.forges` | attribute set of forge submodule | `{ }` | Remote forge references. |
| `nixci.delivery.forges.<name>.kind` | string | required | Forge provider name, for example `github`, `forgejo`, `gitlab` or `bitbucket`. |
| `nixci.delivery.forges.<name>.url` | string | required | Canonical HTTPS base without a trailing slash. |
| `nixci.delivery.ci` | attribute set of CI submodule | `{ }` | Available CI declarations. |
| `nixci.delivery.ci.<name>.driver` | string | required | CI adapter name. |
| `nixci.delivery.ci.<name>.forge` | string | required | Declared forge that supplies the primary trigger. |
| `nixci.delivery.ci.<name>.execution` | enum: `owned`, `free-hosted`, `paid` | required | Execution cost boundary. |
| `nixci.delivery.ci.<name>.capabilities` | list of string | `[ ]` | Explicit coverage capabilities; validation requires a nonempty list. |
| `nixci.delivery.repositories` | attribute set of repository submodule | `{ }` | Logical repositories and their explicit placements. |
| `nixci.delivery.repositories.<name>.ci` | string | required | Primary CI declaration. |
| `nixci.delivery.repositories.<name>.visibility` | enum: `public`, `private`, `internal` | required | Repository visibility. |
| `nixci.delivery.repositories.<name>.sensitive` | bool | required | Whether public hosted execution is precluded. |
| `nixci.delivery.repositories.<name>.attributes` | attribute set of string | `{ }` | Declared attributes used by placement rules. |
| `nixci.delivery.repositories.<name>.locations` | attribute set of string | `{ }` | Forge declaration to repository path. |
| `nixci.delivery.repositories.<name>.cloneFallbacks` | list of string | `[ ]` | Ordered secondary forges for read fallback. |
| `nixci.delivery.repositories.<name>.executionFallbacks` | list of string | `[ ]` | Ordered CI declarations for execution fallback. |
| `nixci.delivery.repositories.<name>.promotion` | enum: `manual` | `"manual"` | Promotion of a primary is a declaration change. |
| `nixci.delivery.placementRules` | list of rule submodule | `[ ]` | Attribute-based placement constraints. |
| `nixci.delivery.placementRules.<n>.name` | string | required | Rule name used in diagnostics. |
| `nixci.delivery.placementRules.<n>.attributes` | attribute set of string | `{ }` | Attribute match; every pair must match. |
| `nixci.delivery.placementRules.<n>.require` | list of string | `[ ]` | Forges on which matching repositories must be placed. |
| `nixci.delivery.placementRules.<n>.forbid` | list of string | `[ ]` | Forges on which matching repositories may not be placed. |
| `nixci.delivery.policy` | attribute set | read-only | Validated schema-1 policy value. |
| `nixci.delivery.json` | string | read-only | Validated policy JSON, containing no credentials. |
| `nixci.delivery.primaryUrls` | attribute set of string | read-only | Repository to its CI-derived primary URL. |

### `nixci.argo`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.argo.project` | string | `"default"` | Argo CD AppProject for the applications. |
| `nixci.argo.createNamespaces` | bool | `true` | Whether the applications create their own namespaces. |
| `nixci.argo.workflowNamespace` | string | `"ci-argo"` | Namespace for workflows, event sources, sensors and the EventBus. |
| `nixci.argo.workflows.enable` | bool | `false` | Render Argo Workflows. |
| `nixci.argo.workflows.namespace` | string | `"argo-workflows"` | Namespace for the Workflows controller and server. |
| `nixci.argo.workflows.chartVersion` | string | `"2.0.11"` | argo-workflows chart version. |
| `nixci.argo.workflows.chartHash` | string | `"sha256-GXNb9Y33Cic5uE8C9qBDNz8n/fJmBF6MszBYq1FxHZo="` | Chart content hash. |
| `nixci.argo.workflows.serviceAccountName` | string | `"argo-workflow"` | ServiceAccount workflows run as. |
| `nixci.argo.workflows.server.enable` | bool | `true` | Run argo-server with ClusterIP and client authentication. |
| `nixci.argo.workflows.requeueSeconds` | positive integer | `2` | `DEFAULT_REQUEUE_TIME` for the workflow queue. |
| `nixci.argo.workflows.resources.controller` | submodule (`requests`, `limits`: attribute sets of string) | requests `{ cpu = "50m"; memory = "128Mi"; }`, limits `{ cpu = "500m"; memory = "512Mi"; }` | Controller resources. |
| `nixci.argo.workflows.resources.server` | submodule (`requests`, `limits`: attribute sets of string) | requests `{ cpu = "25m"; memory = "64Mi"; }`, limits `{ cpu = "250m"; memory = "256Mi"; }` | Server resources. |
| `nixci.argo.workflows.values` | attribute set | `{ }` | Extra chart values merged over the module's own. |
| `nixci.argo.events.enable` | bool | `false` | Render Argo Events. |
| `nixci.argo.events.namespace` | string | `"argo-events"` | Namespace for the Events controller. |
| `nixci.argo.events.chartVersion` | string | `"2.4.27"` | argo-events chart version. |
| `nixci.argo.events.chartHash` | string | `"sha256-Ukdoy13K2xDJ/iC2OlB4QJ1feqnpXp+Oxe0acKhGVAo="` | Chart content hash. |
| `nixci.argo.events.resources.controller` | submodule (`requests`, `limits`: attribute sets of string) | requests `{ cpu = "25m"; memory = "64Mi"; }`, limits `{ cpu = "250m"; memory = "256Mi"; }` | Controller resources. |
| `nixci.argo.events.sensorServiceAccountName` | string | `"argo-events-sensor"` | ServiceAccount for Sensors in the workflow namespace. |
| `nixci.argo.events.eventBus.enable` | bool | `true` | Render an EventBus named `default` in the workflow namespace. |
| `nixci.argo.events.eventBus.replicas` | positive integer | `1` | JetStream replicas. |
| `nixci.argo.events.eventBus.jetstreamVersion` | string | `"2.10.29"` | JetStream version. |
| `nixci.argo.events.values` | attribute set | `{ }` | Extra chart values merged over the module's own. |

### `nixci.argo.workflows.jobRunner`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.argo.workflows.jobRunner.enable` | bool | `false` | Render the `ccid` WorkflowTemplate. |
| `nixci.argo.workflows.jobRunner.name` | string | `"ccid-job"` | WorkflowTemplate name. |
| `nixci.argo.workflows.jobRunner.image` | string | required | Runner image. |
| `nixci.argo.workflows.jobRunner.shell` | string | `"bash"` | Shell used by the checksum-verifying launcher. |
| `nixci.argo.workflows.jobRunner.environment` | attribute set of string | `{ }` | Runner environment, without credentials. |
| `nixci.argo.workflows.jobRunner.volumes` | list of attribute sets | `[ ]` | Kubernetes volumes supplied by the deployment. |
| `nixci.argo.workflows.jobRunner.volumeMounts` | list of attribute sets | `[ ]` | Runner mounts for staged inputs, tools and caches. |
| `nixci.argo.workflows.jobRunner.securityContext` | attribute set | `{ }` | Pod security context. |
| `nixci.argo.workflows.jobRunner.resources` | submodule (`requests`, `limits`: attribute sets of string) | required | Explicit runner resources. |
| `nixci.argo.workflows.jobRunner.priorityClassName` | null or string | `null` | Optional existing pod priority class. |
| `nixci.argo.workflows.jobRunner.status.enable` | bool | `false` | Render separate native-status entry and exit containers. |
| `nixci.argo.workflows.jobRunner.status.binary` | string | `""` | Mounted `cfrg` binary. |
| `nixci.argo.workflows.jobRunner.status.sha256` | string | `""` | Verified reporter binary SHA-256. |
| `nixci.argo.workflows.jobRunner.status.configFile` | string | `""` | Mounted status target configuration. |
| `nixci.argo.workflows.jobRunner.status.stateDirectory` | string | `""` | Persistent reporter pacing and journal directory. |
| `nixci.argo.workflows.jobRunner.status.runUrl` | string | `""` | HTTPS run URL. |
| `nixci.argo.workflows.jobRunner.status.tokenSecrets` | attribute set of submodule | `{ }` | Reporter environment variables mapped to existing Secret keys. |
| `nixci.argo.workflows.jobRunner.status.tokenSecrets.<name>.name` | string | required | Secret name. |
| `nixci.argo.workflows.jobRunner.status.tokenSecrets.<name>.key` | string | required | Key inside that Secret. |

### `nixci.toolchainRuntime`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.toolchainRuntime.enable` | bool | `false` | Provide `NIX_LD` and `NIX_LD_LIBRARY_PATH` for downloaded toolchains. |
| `nixci.toolchainRuntime.loader` | absolute path string | required | Real glibc loader reachable inside each worker. |
| `nixci.toolchainRuntime.libraryPath` | nonempty list of absolute path strings | required | Worker-visible library directories. |
| `nixci.toolchainRuntime.environment` | attribute set of string | read-only | Computed environment shared by local agents and workflow containers. |

### `nixci.untrustedCI`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.untrustedCI.enable` | bool | `false` | Render the isolated untrusted-contribution namespace. |
| `nixci.untrustedCI.namespace` | string matching `ccid-untrusted-[a-z0-9-]+` | required | Dedicated namespace, never shared with trusted CI. |
| `nixci.untrustedCI.project` | string | required | Existing Argo CD project. |

### `nixci.ciClass`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.ciClass.enable` | bool | `false` | Enable the `ci` cwld class deployment. |
| `nixci.ciClass.dispatcher.package` | null or package | `null` | `cwld` package providing `cwld ci serve`; enabling without it is refused. |
| `nixci.ciClass.dispatcher.service.enable` | bool | `false` | Render the `cwld-ci` unit and its configuration. |
| `nixci.ciClass.dispatcher.stateDir` | path | `"/var/lib/cwld-ci"` | Job directories and runner caches. |
| `nixci.ciClass.dispatcher.account` | string | `"cwld-ci"` | Unprivileged account created for the dispatcher. |
| `nixci.ciClass.dispatcher.slice` | string | `"system.slice"` | Slice for job units. |
| `nixci.ciClass.dispatcher.runnerStateDirectory` | string | `"forgejo-runner"` | Runner account's state directory below `/var/lib`. |
| `nixci.ciClass.dispatcher.mintCredential` | null or string | `null` | Runtime path of the read-scope forge credential. |
| `nixci.ciClass.dispatcher.forge.api` | string | required | Forge REST base. |
| `nixci.ciClass.dispatcher.forge.runnerUrl` | string | required | Forge root runners connect to. |
| `nixci.ciClass.dispatcher.forge.runnerVersion` | string | `"v${pkgs.forgejo-runner.version}"` | Version reported by the runner protocol. |
| `nixci.ciClass.dispatcher.pools` | attribute set of pool submodule | `{ }` | Pools served, by label. |
| `nixci.ciClass.dispatcher.pools.<label>.kind` | enum: `host`, `vm` | `"host"` | Transient host unit per job, or a CI-class VM instance. |
| `nixci.ciClass.dispatcher.pools.<label>.aliases` | list of string | `[ ]` | Additional labels this pool serves. |
| `nixci.ciClass.dispatcher.pools.<label>.claimMib` | positive integer | `2048` | RAM one job claims at admission. |
| `nixci.ciClass.dispatcher.pools.<label>.pickupSeconds` | positive integer | `20` | Seconds without a task before the registration is kept. |
| `nixci.ciClass.dispatcher.pools.<label>.runner` | null or path | `null` | `forgejo-runner` binary for host pools. |
| `nixci.ciClass.dispatcher.pools.<label>.template` | null or path | `null` | Runner configuration JSON for host pools. |
| `nixci.ciClass.dispatcher.pools.<label>.runAs` | null or string | `null` | Static account the job runner process runs as. |
| `nixci.ciClass.dispatcher.pools.<label>.properties` | list of string or attribute set | `[ ]` | Unit properties of every job unit. |
| `nixci.ciClass.dispatcher.pools.<label>.vm` | null or attribute set | `null` | VM transport and lifecycle settings for `kind = "vm"`. |
| `nixci.ciClass.dispatcher.pools.<label>.pre` | list of string | `[ ]` | Command run before the runner starts. |
| `nixci.ciClass.dispatcher.pools.<label>.post` | list of string | `[ ]` | Command run after the job ends. |
| `nixci.ciClass.dispatcher.pools.<label>.environment` | attribute set of string | `{ }` | Job environment for every slot. |
| `nixci.ciClass.dispatcher.pools.<label>.slots` | attribute set of slot submodule | `{ }` | Slots by id. |
| `nixci.ciClass.dispatcher.pools.<label>.slots.<id>.name` | string | required | Runner name the slot registers under. |
| `nixci.ciClass.dispatcher.pools.<label>.slots.<id>.environment` | attribute set of string | `{ }` | Job environment of this slot only. |
| `nixci.ciClass.instances` | attribute set of instance submodule | `{ }` | The `ci` instances. |
| `nixci.ciClass.instances.<name>.labels` | nonempty list of string | `[ "linux" ]` | Runner labels the instance's Forgejo runner registers with. |
| `nixci.ciClass.instances.<name>.guestOs` | enum: `linux`, `macos`, `windows` | `"linux"` | Guest operating system. |
| `nixci.ciClass.declarationFile` | path | `"/etc/nixci/ci-class.json"` | Where the rendered declaration is installed; read-only. |

### `nixci.reconciliation`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.reconciliation.enable` | bool | `false` | Schedule bounded periodic `cfrg` reconciliation. |
| `nixci.reconciliation.binary` | absolute path string | required | Pinned `cfrg` executable or verifying wrapper. |
| `nixci.reconciliation.binarySha256` | 64-character lowercase hex string | required | Required executable digest. |
| `nixci.reconciliation.toolRevision` | 40- or 64-character lowercase hex string | required | Expected `cfrg` source revision. |
| `nixci.reconciliation.user` | systemd-safe name | required | Existing account that owns reports and reads credentials. |
| `nixci.reconciliation.stateDirectory` | systemd-safe name | `"ccid-forge-reconcile"` | State directory name below `/var/lib`. |
| `nixci.reconciliation.environmentFile` | null or absolute path string | `null` | Optional runtime environment file. |
| `nixci.reconciliation.gitAskpass` | null or absolute path string | `null` | Optional existing Git askpass executable. |
| `nixci.reconciliation.credentials` | attribute set of credential submodule | `{ }` | Askpass rules keyed by exact HTTPS origin. |
| `nixci.reconciliation.credentials.<origin>.username` | string | required | Username for that origin. |
| `nixci.reconciliation.credentials.<origin>.passwordCommand` | list of string | required | External argv returning one password. |
| `nixci.reconciliation.tickSeconds` | positive integer | `60` | Delay between completed scheduler passes. |
| `nixci.reconciliation.memoryMax` | string | `"1G"` | Memory bound shared by the scheduler and Git processes. |
| `nixci.reconciliation.scratchSize` | size string matching `[1-9][0-9]*[KMGT]?` | `"1G"` | Private tmpfs limit for disposable objects. |
| `nixci.reconciliation.repositories` | attribute set of repository submodule | `{ }` | Allowlisted logical repositories. |
| `nixci.reconciliation.repositories.<id>.policyFile` | absolute path string | required | `cfrg` policy JSON path. |
| `nixci.reconciliation.repositories.<id>.destinations` | list of systemd-safe names | required | Explicit allowed secondary forge identifiers. |
| `nixci.reconciliation.repositories.<id>.intervalSeconds` | positive integer | required | Minimum interval between attempts. |
| `nixci.reconciliation.repositories.<id>.timeoutSeconds` | positive integer | required | Total reconciliation deadline. |
| `nixci.reconciliation.repositories.<id>.pauseSeconds` | unsigned integer | required | Pacing delay after an attempt. |

### `nixci.clients`

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.clients.forge` | list of enum over the `forge` catalogue | `[ ]` | Selected forge clients. The catalogue is empty, so only `[ ]` is accepted. |
| `nixci.clients.ci` | list of enum over the `ci` catalogue | `[ ]` | Selected CI clients. The catalogue is empty. |
| `nixci.clients.cache` | list of enum over the `cache` catalogue | `[ ]` | Selected cache clients. The catalogue is empty. |
| `nixci.clients.selected` | list of attribute sets | read-only, internal | Resolved catalogue entries for every selection. |
| `nixci.clients.archPackages` | list of string | read-only | Selections from an official Arch repository, as pacman names. |
| `nixci.clients.aurPackages` | list of string | read-only | Selections that must be built from the AUR. |
| `nixci.clients.nixosPackages` | list of string | read-only | Selections as nixpkgs attribute paths. |
| `nixci.clients.unavailableOnNixos` | list of string | read-only | Selected names with no nixpkgs derivation. |
| `nixci.clients.binaries` | attribute set of string | read-only | Catalogue name to the command actually installed. |

### Report options

| Option | Type | Default | Purpose |
|---|---|---|---|
| `nixci.controlPlane` | list of string | read-only | Workloads in the control plane. |
| `nixci.executionPlane` | list of string | read-only | Workloads in the execution plane. |
| `nixci.controlSecrets` | list of string | read-only | Secret names referenced by control-plane workloads. |
| `nixci.executionSecrets` | list of string | read-only | Secret names referenced by execution-plane workloads. |
| `nixci.crossPlaneBindings` | attribute set of attribute set of string | read-only | Runner pool to derived controller coordinates. |
| `nixci.charts` | attribute set of attribute set of string | read-only | Workload to upstream chart coordinates. |
| `nixci.chartCredentials` | attribute set of attribute set of string | read-only | Chart workload credential role to Secret name. |
| `nixci.schedules` | attribute set of string | read-only | Scheduled job to when it fires. |
| `nixci.slots` | attribute set of unsigned integer | read-only | Control-plane workload to claimed slot. |
| `nixci.renderedByGrammar` | list of string | read-only | Workloads rendered through `nixk3s.apps`. |
| `nixci.renderedDirectly` | list of string | read-only | Workloads rendered under `applications.<name>`. |
| `nixci.notRendered` | list of string | read-only | Reference workloads that render no object. |
| `nixci.clusterSlots` | attribute set of unsigned integer | read-only | Slot report used by the cluster checks. |

## Behaviour

### Control and execution planes

A workload's plane is read from its catalogue entry and cannot be declared. Namespaces come only
from `nixci.platform.controlNamespace` and `nixci.platform.executionNamespace`; when workloads are
declared on both planes, the two values must differ. Execution-plane workloads have no `exposure`
or `slot` option, and every execution-plane catalogue entry declares no ports, so the app grammar
renders no Service for one.

A Secret name may not appear on both planes: evaluation fails and names the Secret and the
workloads on each side. A runner that dials a CI server gets its server address derived from the
server's declaration name, the control namespace, `nixci.platform.clusterDomain` and the port the
server's catalogue entry says agents dial. It is not a value the consumer supplies.

### Rendering routes

- `delivery = "image"` workloads are defined into `nixk3s.apps`; the grammar renders their
  Application, Namespace, Deployment and, when ports exist, Service.
- `delivery = "chart"` workloads with `manifests` are delivered as whole YAML under
  `applications.<name>`, with server-side apply and server-side diff.
- `delivery = "reference"` workloads render no object at all; the declaration exists for the
  interlocks and is listed in `nixci.notRendered`.
- Scheduled jobs have no catalogue entry and must supply `manifests`.

### `state` and `caches`

Every catalogue `state` key must be backed or evaluation fails; `caches` keys are optional. A
cache's environment variables are emitted only when that cache is backed. There is no `readOnly`
option on a backing: the catalogue decides whether the software may write a directory.

### Interlocks

Evaluation fails, rather than warning, when:

- a server names an undeclared forge, a forge kind it does not speak, or a self-hosted forge
  without `forgeUrl`;
- a runner names an undeclared server or forge, an external runner names anything in `serves`, or
  a controller is missing or cannot reconcile the runner system;
- a forge and the server that authenticates through it are declared in the wrong slot order;
- a reference carries manifests, state, caches, credentials, environment, arguments, an image, a
  version, `createNamespace` or a slot;
- an image delivery has neither `version` nor `image`, a chart delivery names `version` or `image`,
  or an image delivery supplies `manifests`;
- a state directory is unbacked, a cache key is not in the catalogue, or a backing has neither or
  both of `claim` and `hostPath`;
- a credential role is unknown or a required role is missing;
- two workloads claim one slot, two workloads create one namespace, or a chart-delivered workload
  sets `createNamespace`;
- a scheduled job supplies no `manifests`.

## Checks and tests

`nix flake check` builds the following `checks.<system>` outputs on `x86_64-linux` and
`aarch64-linux`:

| Check | What it verifies |
|---|---|
| `clients-eval` | Evaluates `modules/clients.nix` with `lib.evalModules`: an empty selection resolves to empty lists on every published plane, each empty client group refuses a name, and a tripwire fails if the catalogue ever claims a package. Also checks the cluster catalogue's integrity: planes, delivery routes, ports, state and cache shapes, credential variables, server-forge relationships, controller/runner relationships and the reference entry. |
| `ci-class` | Evaluates `modules/ci-class.nix` against stub host options: default-off behaviour, the assertions, the rendered `/etc/nixci/ci-class.json`, the `cwld-ci` unit and its TOML, pool and VM configuration, slots and polkit rule. |
| `repository-policy` | Evaluates `modules/repositories.nix` with a four-forge fixture and rejects invalid cost, forge, location, visibility, fallback, promotion, duplicate-location and placement-rule inputs. Also checks admission variables. |
| `reconciliation` | Evaluates `modules/reconciliation.nix` through `eval-config.nix` and checks service, timer, resource bounds, refusals and credential exclusivity. Runs the offline Python fixtures in `checks/reconciliation_test.py` for locking, report durability, executable verification, pacing and askpass boundaries. |
| `toolchain-runtime` | Checks the disabled and enabled environment, rejects relative paths, empty library lists and colon-joined paths, and inspects the rendered Argo `ccid-job` template with `yq`. |
| `native-status` | Renders the Argo job template with status containers and the `untrustedCI` namespace; asserts the reported-run entrypoint, exit hook, reporter Secret use, restricted Pod Security labels, deny-all network policy and quota. |
| `argo-render` | Builds the `nixidy` environment package from `modules/argo.nix` and `examples/argo/values.nix`, forcing the pinned chart fetches and the complete manifest tree. |
| `cluster-eval` | Renders the cluster module through `nixk3s` and `nixidy`, then checks the empty floor, a complete two-plane control, the report values, the derived server address, the cache wiring, and every refusal in both directions, including the plane crossings that are unknown options. |
| `cluster-render` | Reads the rendered manifests with `yq` and asserts namespaces, read-only cache mounts, backed versus unbacked caches, the derived server address, chart and schedule pass-through, server-side apply/diff, the absence of any Service in the execution namespace, and the absence of control-plane Secret names from execution-plane manifests. |

The checks are selected in `.ci/ccid.toml` for the shared `ccid` runner, with `native`, `eval`,
`list`, `all-systems` and per-check selectors. `.github/workflows/ci.yml` runs `nix flake check` on
an `aarch64-linux` runner for pushes and pull requests, and adds an `x86_64-linux` runner for manual,
release and tag runs. The `.forgejo/workflows/` files are generated adapters. Two command jobs are
also declared in `.ci/ccid.toml`: `policy` runs `.ci/validate-policy.sh`, which validates the
generated policy JSON with the `cfrg` binary, and `toolchain-smoke` runs `.ci/toolchain-smoke.sh`
on an already provisioned worker.

To run the checks directly:

```sh
nix flake check
nix build .#checks.x86_64-linux.cluster-render
nix fmt
```

`experiments/verify-upstream-coordinates.sh` is a separate, hand-run network check of every image
and chart coordinate in `lib/systems.nix`; it is not part of `nix flake check`.

`checks/reconciliation_test.py` uses offline Python fixtures and does not access the network.

## Repository layout

| Path | Purpose |
|---|---|
| `flake.nix` | Flake outputs: modules, packages, lib, checks and formatter. |
| `lib/systems.nix` | Cluster catalogue: forges, servers, caches, controllers and runners. |
| `lib/clients.nix` | Client catalogue: `forge`, `ci` and `cache`, all empty. |
| `modules/cluster.nix` | Cluster surface; defines into `nixk3s.apps` and declares the plane rules. |
| `modules/repositories.nix` | `nixci.delivery` placement policy. |
| `modules/argo.nix` | Argo Workflows and Argo Events nixidy applications. |
| `modules/argo-jobs.nix` | `ccid` WorkflowTemplate and native status reporters. |
| `modules/toolchain-runtime.nix` | `NIX_LD` and `NIX_LD_LIBRARY_PATH` environment. |
| `modules/untrusted-ci.nix` | Isolated untrusted-contribution namespace. |
| `modules/clients.nix` | Client policy and published package lists; also the Arch backend. |
| `modules/nixos.nix` | NixOS client backend. |
| `modules/reconciliation.nix` | Periodic `cfrg` reconciliation service and timer. |
| `modules/ci-class.nix` | `ci` cwld class deployment hook. |
| `pkgs/` | The guest runner and git-lfs cross-builds (`forgejo-runner-cross.nix`, `git-lfs-darwin.nix`). |
| `checks/` | The nine checks above and the Python reconciliation fixtures. |
| `examples/all/values.nix` | Placeholder values for the cluster render check. |
| `examples/argo/values.nix` | Placeholder values for the Argo render check. |
| `scripts/` | `reconcile.py` and `askpass.py` used by `nixci.reconciliation`. |
| `docs/reconciliation.md` | Reconciliation timers, reports, pacing and credentials. |
| `.ci/` | ccid check selection and helper scripts. |
| `experiments/` | Hand-run upstream coordinate verification. |
| `studies/` | Written-up findings behind design decisions. |

## Status

The cluster catalogue is populated and the cluster, Argo, toolchain-runtime and untrusted-CI
modules are implemented. The client catalogue is declared and empty: the option surface and both
host backends exist, and no package is claimed. `nixci.ciClass` is off by default and cannot be
enabled without `nixci.ciClass.dispatcher.package`. `nixci.reconciliation`, `nixci.untrustedCI`,
`nixci.argo.workflows.enable` and `nixci.argo.events.enable` are off by default.

## Related projects

- [nixk3s](https://github.com/corbet-nix/nixk3s-corbet-ch) — the app grammar this repository
  defines into, and the band model its slots answer to.
- [nixidy](https://github.com/arnarg/nixidy) — the renderer used to evaluate and check the
  modules.

## Licence

Outbound licence is `MIT OR Apache-2.0`. See `LICENSE-MIT` and `LICENSE-APACHE`; every source file carries `SPDX-License-Identifier: MIT OR Apache-2.0`.
