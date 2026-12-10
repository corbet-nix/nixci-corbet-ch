# SPDX-License-Identifier: MIT OR Apache-2.0
# pkgs/git-lfs-darwin.nix
#
# git-lfs for a macOS build guest: nixpkgs' git-lfs cross-built for darwin/amd64 with the Go
# toolchain (pure Go, no cgo), like `forgejo-runner-darwin`. Apple's Command Line Tools git has no
# `git lfs`, and a job runner that checks out a repository whose .gitattributes has filter=lfs runs
# `git lfs install` and `git lfs pull`. `git` finds the binary as `git-lfs` on PATH. It is copied
# onto the guest by its driver and never executed on the build host: no man pages, no shell
# completions, no install check.
{ git-lfs }:
git-lfs.overrideAttrs (o: {
  pname = "git-lfs-darwin-amd64";
  env = (o.env or { }) // {
    GOOS = "darwin";
    GOARCH = "amd64";
    CGO_ENABLED = "0";
  };
  doCheck = false;
  doInstallCheck = false;
  dontStrip = true;
  dontFixup = true;
  postInstall = ''
    f=$(find $out/bin -type f -name 'git-lfs*' | head -1)
    mv "$f" $out/git-lfs
    rm -r $out/bin
    mkdir -p $out/bin
    mv $out/git-lfs $out/bin/git-lfs
    rm -rf $out/share
  '';
  postFixup = "";
  meta = o.meta // {
    platforms = [ "x86_64-linux" ];
    description = "git-lfs cross-built for macOS x86_64 (the build guest's tool)";
  };
})
