# SPDX-License-Identifier: MIT OR Apache-2.0
# pkgs/forgejo-runner-cross.nix
#
# The Forgejo runner for a non-Linux build guest (a macOS or FreeBSD clone): upstream publishes
# Linux builds only, so this is nixpkgs' `forgejo-runner` cross-built for `<goos>/amd64` with the
# Go toolchain (pure Go, no cgo, a build of seconds from the same vendored sources as the Linux
# runner, so the guest registers with the same version). The result is copied onto the guest by
# its driver and never executed on the build host. No strip, no wrapper, no install check: a
# Mach-O or a FreeBSD ELF cannot run here.
{
  forgejo-runner,
  goos,
  description,
}:
forgejo-runner.overrideAttrs (o: {
  pname = "forgejo-runner-${goos}-amd64";
  env = (o.env or { }) // {
    GOOS = goos;
    GOARCH = "amd64";
    CGO_ENABLED = "0";
  };
  doCheck = false;
  doInstallCheck = false;
  dontStrip = true;
  dontFixup = true;
  nativeBuildInputs = builtins.filter (
    x: (x.pname or "") != "makeWrapper" && (x.name or "") != "make-shell-wrapper-hook"
  ) (o.nativeBuildInputs or [ ]);
  postInstall = ''
    f=$(find $out/bin -type f -name runner | head -1)
    mv "$f" $out/forgejo-runner
    rm -r $out/bin
    mkdir -p $out/bin
    mv $out/forgejo-runner $out/bin/forgejo-runner
  '';
  postFixup = "";
  meta = o.meta // {
    platforms = [ "x86_64-linux" ];
    inherit description;
  };
})
