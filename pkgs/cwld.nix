# SPDX-License-Identifier: MIT OR Apache-2.0
# pkgs/cwld.nix: the workload runtime without the host drivers (`cwld ci serve` is the CI dispatcher), the released static binary of the cwld repository, fetched
# by version and checksum. Nothing is compiled here: the release is built once, when it is shipped (`ccid release` in corbet-infra/cwld), and this file only
# names it.
#
# TO MOVE TO A NEW RELEASE: change `version` and `hash` together. A hash is the release's SHA256SUMS line for the asset, as SRI:
# `nix hash convert --hash-algo sha256 --to sri <hex>`. The binary stays byte-identical to the release (static: nothing to patch).
{
  lib,
  stdenvNoCC,
  fetchurl,
}:
let
  version = "0.1.0";
in
stdenvNoCC.mkDerivation {
  pname = "cwld";
  inherit version;

  src = fetchurl {
    url = "https://git.corbet.ch/corbet-infra/cwld/releases/download/v${version}/cwld-v${version}-x86_64-unknown-linux-musl";
    hash = "sha256-GK3wB/gF5BL3gcwldD4tcEzNMh7/roHQVGjX8rk+qzc=";
  };

  dontUnpack = true;
  dontBuild = true;
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/cwld
    runHook postInstall
  '';

  meta = {
    description = "The workload runtime (cwld ci serve is the CI dispatcher)";
    homepage = "https://git.corbet.ch/corbet-infra/cwld";
    license = lib.licenses.lgpl3Only;
    mainProgram = "cwld";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
