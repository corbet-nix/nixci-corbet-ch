# The released programs of the CI family, fetched by version and checksum from ../pins.json (moved by the dependency bot); nothing is compiled here.
{ lib, stdenvNoCC, runCommand, patchelfUnstable, glibc, stdenv }:
let
  pins = builtins.fromJSON (builtins.readFile ../pins.json);
  sri = name: builtins.convertHash { hash = pins.${name}.sha256; hashAlgo = "sha256"; toHashFormat = "sri"; };
  # The builtin fetcher reads the daemon's netrc-file, and a fixed-output file may refer to no store path.
  asset = name:
    let inherit (pins.${name}) url; in
    derivation {
      name = baseNameOf url;
      inherit url;
      urls = [ url ];
      builder = "builtin:fetchurl";
      system = "builtin";
      outputHashMode = "flat";
      outputHash = sri name;
      unpack = false;
      preferLocalBuild = true;
      impureEnvVars = [ "http_proxy" "https_proxy" "ftp_proxy" "all_proxy" "no_proxy" ];
    };
  bytes = name: builtins.fetchurl {
    name = "${baseNameOf pins.${name}.url}-bytes";
    inherit (pins.${name}) url sha256;
  };
  # A static program installed byte for byte.
  plain = { pname, version, mainProgram, programs, passthru ? { }, keep, note ? "" }:
    stdenvNoCC.mkDerivation ({
      inherit pname version passthru;
      dontUnpack = true;
      dontBuild = true;
      installPhase = ''
        runHook preInstall
      '' + lib.concatMapStrings (p: "install -Dm755 ${asset p} $out/bin/${p}\n") programs + note + ''
        runHook postInstall
      '';
      meta = {
        inherit mainProgram;
        platforms = [ "x86_64-linux" ];
        sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
      };
    } // keep);

  # Release binaries linked in a Nix shell name the build's loader and libraries: relinked to this package set.
  relinked = package:
    let inherit (pins.${package}) version; in
    runCommand "${package}-${version}" { nativeBuildInputs = [ patchelfUnstable ]; inherit version; passthru.version = version; meta.mainProgram = package; } ''
      install -D -m 0755 ${bytes package} $out/bin/${package}
      patchelf --set-interpreter ${glibc}/lib/ld-linux-x86-64.so.2 --set-rpath ${lib.makeLibraryPath [ glibc stdenv.cc.cc.lib ]} $out/bin/${package}
      chmod 0555 $out/bin/${package}
      # The program must LOAD here (loader, libgcc, glibc): a release built against a newer glibc than this package set's, or a relink that damaged the file, fails the build now,
      # not at the first use on a host or in an image. An exit above 2 is a loader or crash failure (127, 139, ...); 0 to 2 is the program itself (cfrg-serve answers a usage with 2).
      rc=0
      $out/bin/${package} --version > /dev/null 2>&1 || rc=$?
      if [ "$rc" -gt 2 ]; then echo "${package} ${version} does not run after the relink (exit $rc)" >&2; exit 1; fi
    '';
  # Programs for the macOS and FreeBSD build clones: installed as fetched, never run here.
  carried = name: program:
    runCommand (baseNameOf pins.${name}.url) { } ''
      install -D -m 0755 ${bytes name} $out/bin/${program}
    '';
  staticBinary = package:
    let inherit (pins.${package}) version; in
    runCommand "${package}-${version}" { inherit version; passthru.version = version; meta.mainProgram = package; } ''
      install -D -m 0555 ${bytes package} $out/bin/${package}
      # The program must LOAD here: an exit above 2 is a loader or crash failure (127, 139, ...); 0 to 2 is the program itself
      # (both answer a usage with 2 and --help with 0).
      rc=0
      $out/bin/${package} --help > /dev/null 2>&1 || rc=$?
      if [ "$rc" -gt 2 ]; then echo "${package} ${version} does not run (exit $rc)" >&2; exit 1; fi
    '';
  smoked = package: flags: run: note:
    let inherit (pins.${package}) version; in
    runCommand "${package}-${version}" { inherit version; passthru.version = version; meta.mainProgram = package; } ''
      install -D -m 0755 ${bytes package} $out/bin/${package}
      chmod 0555 $out/bin/${package}
      ${note}rc=0
      ${run "$out/bin/${package}"}${flags} > /dev/null 2>&1 || rc=$?
      if [ "$rc" -gt 2 ]; then echo "${package} ${version} does not run after the fetch (exit $rc)" >&2; exit 1; fi
    '';
in
{
  cidr = plain {
    pname = "cidr"; inherit (pins.cidr) version; mainProgram = "cidr"; programs = [ "cidr" ];
    keep = { dontStrip = true; dontPatchELF = true; };
    note = "# cidr runs `git` (the fetch unit, the build unit's checkout, the AUR push) and `ssh` (the AUR push) by name from PATH: each unit declares its own PATH\n";
  };
  cida = plain { pname = "cida"; inherit (pins.cida) version; mainProgram = "cida"; programs = [ "cida" ]; keep = { dontFixup = true; }; };
  cidv = plain {
    pname = "cidv"; version = "${pins.switchgate.version}-${pins.verifysig.version}"; mainProgram = "switchgate"; programs = [ "switchgate" "verifysig" ];
    keep = { dontFixup = true; };
  };
  cfrg = relinked "cfrg";
  cfrg-serve = relinked "cfrg-serve";
  forgejo-runner-darwin = carried "forgejo-runner-darwin" "forgejo-runner";
  forgejo-runner-freebsd = carried "forgejo-runner-freebsd" "forgejo-runner";
  git-lfs-darwin = carried "git-lfs-darwin" "git-lfs";
  cidg-hook = staticBinary "cidg-hook";
  cidg-flag-probe = staticBinary "cidg-flag-probe";
  cidp = smoked "cidp" " --version" (p: p) "# Smoke-run: the static binary must answer --version here (exit 0). An exit above 2 is a loader\n# or crash failure; 0 to 2 is the program itself. Fails the build now, not at the first Job run.\n";
  leak-scan = smoked "leak-scan" " --help" (p: p) "";
  cidx-guard = smoked "cidx-guard" "" (p: "env -i ${p}") "";
}
