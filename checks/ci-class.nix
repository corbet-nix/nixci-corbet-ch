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
        users.users = lib.mkOption { type = lib.types.attrsOf lib.types.anything; default = { }; };
        users.groups = lib.mkOption { type = lib.types.attrsOf lib.types.anything; default = { }; };
        security.polkit.extraConfig = lib.mkOption { type = lib.types.lines; default = ""; };
        systemd.services = lib.mkOption { type = lib.types.attrsOf lib.types.anything; default = { }; };
      };
    };
  evalWith =
    extra:
    (lib.evalModules { specialArgs = { inherit pkgs; }; modules = [ stub module extra ]; }).config;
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

  service = evalWith {
    nixci.ciClass = {
      enable = true;
      dispatcher = {
        package = pkgs.hello;
        service.enable = true;
        mintCredential = "/run/secrets/forgejo-runner-mint";
        forge = { api = "https://forge.example/api/v1"; runnerUrl = "https://forge.example/"; };
        pools.linux = {
          claimMib = 2048;
          runner = "/run/current-system/sw/bin/forgejo-runner";
          template = "/etc/forgejo-runner/slot-config.json";
          runAs = "forgejo-runner";
          properties = { Delegate = true; ProtectProc = "invisible"; MemoryMax = "infinity"; RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" ]; };
          environment.HOME = "/var/lib/forgejo-runner";
          pre = [ "/bin/systemctl" "start" "wake-clone" ];
          post = [ "/bin/systemctl" "start" "roll-back-clone" ];
          slots."0" = { name = "runner-0"; environment.SCCACHE_SERVER_PORT = "4230"; };
          slots."1" = { name = "runner-1"; environment.SCCACHE_SERVER_PORT = "4231"; };
        };
      };
    };
  };
  svc = service.systemd.services.cwld-ci;
  toml = builtins.fromTOML (builtins.readFile service.environment.etc."nixci/cwld-ci.toml".source);
  vmPool = evalWith { nixci.ciClass = { enable = true; dispatcher = { package = pkgs.hello; service.enable = true; mintCredential = "/m"; forge = { api = "https://f/api/v1"; runnerUrl = "https://f/"; }; pools.macos = { kind = "vm"; runAs = "forgejo-runner"; template = "/t"; slots."mac-0".name = "srv-mac-0"; vm = { transport = [ "/bin/vm-dev" "{slot}" "pipe" "--" ]; wake = [ "/bin/vm-dev" "{slot}" "wake" ]; reset = [ "/bin/vm-dev" "{slot}" "reset" ]; }; }; }; }; };
  vmToml = builtins.fromTOML (builtins.readFile vmPool.environment.etc."nixci/cwld-ci.toml".source);
  hostPoolOnly = evalWith { nixci.ciClass = { enable = true; dispatcher.package = pkgs.hello; dispatcher.pools.linux = { runner = "/r"; template = "/t"; }; }; };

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
    "a host pool alone needs no ci instance" = failing hostPoolOnly == [ ];
    "the service is off unless asked: no unit, no config file" =
      full.systemd.services == { } && !(full.environment.etc ? "nixci/cwld-ci.toml");
    "the service is complete and raises no assertion" = failing service == [ ];
    "the unit is not wanted by multi-user.target and a switch never restarts it" =
      svc.wantedBy == [ ] && svc.restartIfChanged == false && svc.stopIfChanged == false;
    "the mint credential is a unit credential, not an argument" =
      svc.serviceConfig.LoadCredential == [ "mint:/run/secrets/forgejo-runner-mint" ]
      && !lib.hasInfix "mint" svc.serviceConfig.ExecStart;
    "the dispatcher is an unprivileged account with no capabilities" =
      svc.serviceConfig.User == "cwld-ci" && svc.serviceConfig.CapabilityBoundingSet == ""
      && service.users.users.cwld-ci.isSystemUser;
    "polkit lets that account manage cwld-ci units only" =
      lib.hasInfix "subject.user == \"cwld-ci\"" service.security.polkit.extraConfig
      && lib.hasInfix "cwld-ci-" service.security.polkit.extraConfig
      && full.security.polkit.extraConfig == "";
    "the runner state directory reaches the toml" = toml.state_directory == "forgejo-runner";
    "a drain waits for the jobs" = svc.serviceConfig.KillMode == "mixed" && svc.serviceConfig.TimeoutStopSec == "3h10min";
    "the toml names the keys cwld reads" = toml.state_dir == "/var/lib/cwld-ci" && toml.forge.runner_url == "https://forge.example/";
    "the pool reaches the toml with the runner properties" =
      (builtins.head toml.pool).label == "linux"
      && (builtins.head toml.pool).run_as == "forgejo-runner"
      && lib.elem "Delegate=yes" (builtins.head toml.pool).properties
      && lib.elem "RestrictAddressFamilies=AF_UNIX AF_INET" (builtins.head toml.pool).properties
      && lib.elem "MemoryMax=infinity" (builtins.head toml.pool).properties;
    "pre and post commands reach the toml" =
      (builtins.head toml.pool).pre == [ "/bin/systemctl" "start" "wake-clone" ]
      && (builtins.head toml.pool).post == [ "/bin/systemctl" "start" "roll-back-clone" ];
    "a vm pool reaches the toml with its commands" =
      (builtins.head vmToml.pool).vm.wake == [ "/bin/vm-dev" "{slot}" "wake" ] && !((builtins.head toml.pool) ? vm);
    "slots carry their own environment" =
      (builtins.head (builtins.head toml.pool).slots) == { id = "0"; name = "runner-0"; environment.SCCACHE_SERVER_PORT = "4230"; };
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
