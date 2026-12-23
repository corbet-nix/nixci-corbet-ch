# SPDX-License-Identifier: MIT OR Apache-2.0
# pkgs/wild-cc.nix: the Rust link driver (Wild first, mold when Wild cannot link, rustc's own link last), the released script of the cidb repository, two files of
# the repository's ccmp release, fetched by version and checksum, and put together with the two linkers of the consumer's own nixpkgs. Nothing is compiled here.
#
# The C compiler driver is the one of the environment that runs the build (CC when it names a single compiler, else `cc` from PATH): the package embeds the two
# linkers, never a C toolchain. Wild and mold come from their UNWRAPPED packages (nixpkgs `wild` is a wrapper that writes a RUNPATH into every binary it
# links); each is exposed through a private directory under the name the C driver looks for, which the driver selects with `-B`.
#
# The installed script names its own store path, so every change of this derivation changes its bytes. A compiler cache that keys linked outputs on the link
# driver's content then builds those outputs again once: hosts that are to share them must install the same derivation.
#
# TO MOVE TO A NEW RELEASE: change `version` (the ccmp release's) and both hashes together. A hash is the release's SHA256SUMS line for the asset, as SRI:
# `nix hash convert --hash-algo sha256 --to sri <hex>`.
{
  lib,
  stdenv,
  fetchurl,
  wild-unwrapped,
  mold-unwrapped,
  rustc,
  lld,
  binutils,
  strace,
}:
let
  version = "0.1.1";
  release = "https://git.corbet.ch/corbet-forge/cidb/releases/download/v${version}";
  script = fetchurl {
    url = "${release}/wild-cc-v${version}";
    hash = "sha256-3XFt9Pke3olVzmIwzCACWa7EGz0GhkraJBLNvDHUk1Y=";
  };
  test = fetchurl {
    url = "${release}/test-wild-cc-v${version}.sh";
    hash = "sha256-gGQWJDZoPHo25IEPkv4Wcs4+8BuBg98vhHTdeOdK1eQ=";
  };
in
stdenv.mkDerivation {
  pname = "wild-cc";
  inherit version;

  dontUnpack = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/bin $out/libexec/wild-cc/wild $out/libexec/wild-cc/mold
    ln -s ${wild-unwrapped}/bin/wild $out/libexec/wild-cc/wild/ld
    ln -s ${mold-unwrapped}/bin/mold $out/libexec/wild-cc/mold/ld.mold
    substitute ${script} $out/bin/wild-cc \
      --replace-fail '@WILD_DIR@' "$out/libexec/wild-cc/wild" \
      --replace-fail '@MOLD_DIR@' "$out/libexec/wild-cc/mold"
    chmod 0555 $out/bin/wild-cc
    runHook postInstall
  '';

  # The release's real-link test, on the installed driver and these linkers. WILD_CC_GCCLD makes a rustc without a bundled lld link through the same
  # `-fuse-ld=lld -B <gcc-ld>` pair a rustc with one passes, so the last-resort case runs a real rust-lld link. strace counts the linker's threads.
  doInstallCheck = true;
  nativeInstallCheckInputs = [
    rustc
    lld
    binutils
    strace
  ];
  installCheckPhase = ''
    runHook preInstallCheck
    gccld=$TMPDIR/gcc-ld
    mkdir -p "$gccld"
    ln -s ${lld}/bin/ld.lld "$gccld/ld.lld"
    WILD_CC_GCCLD=$gccld WILD_CC=$out/bin/wild-cc bash ${test} 2>&1 | tee "$TMPDIR/wild-cc-test.log"
    if grep -q '^SKIP' "$TMPDIR/wild-cc-test.log"; then
      echo "a real-link step was skipped" >&2
      exit 1
    fi
    runHook postInstallCheck
  '';

  meta = {
    description = "Rust link driver: Wild, mold fallback, rustc's own link last (the environment's cc as the driver)";
    homepage = "https://git.corbet.ch/corbet-forge/cidb";
    license = lib.licenses.lgpl3Only;
    mainProgram = "wild-cc";
    platforms = lib.platforms.linux;
  };
}
